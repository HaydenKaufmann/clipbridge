#include "ota.h"

#include "esp_log.h"
#include "esp_ota_ops.h"
#include "esp_system.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/queue.h"
#include "freertos/semphr.h"
#include "freertos/task.h"
#include "nvs.h"
#include "sdkconfig.h"

#include "ota_core.h"

/* An sdkconfig made before OTA support keeps the old single-app layout; sdkconfig.defaults
   only fills in options that sdkconfig doesn't already have. */
#if !CONFIG_BOOTLOADER_APP_ROLLBACK_ENABLE || !CONFIG_PARTITION_TABLE_CUSTOM
// cppcheck-suppress preprocessorErrorDirective ; cppcheck runs without sdkconfig.h
#error "firmware/sdkconfig predates OTA updates: delete it and build again"
#endif

static const char *TAG = "ota";

#define NVS_NAMESPACE     "cbota"
#define NVS_KEY_SECVER    "secver"
#define REBOOT_DELAY_US   (1500 * 1000) /* lets the RESULT notification go out first */
#define BLE_READY_TIMEOUT pdMS_TO_TICKS(30 * 1000)
#define BLE_READY_POLL    pdMS_TO_TICKS(100)

typedef struct {
    const uint8_t *msg;
    size_t len;
    int rc;
} request_t;

static void (*s_notify)(const uint8_t *data, size_t len);
static QueueHandle_t s_requests;
static SemaphoreHandle_t s_done;
static SemaphoreHandle_t s_lock;

/* Only touched on the update task. */
static ota_state_t s_state;
static const esp_partition_t *s_part;
static esp_ota_handle_t s_handle;

static uint32_t stored_security_version(void)
{
    uint32_t v = 0;
    nvs_handle_t h;
    if (nvs_open(NVS_NAMESPACE, NVS_READONLY, &h) == ESP_OK) {
        nvs_get_u32(h, NVS_KEY_SECVER, &v);
        nvs_close(h);
    }
    return v;
}

static uint32_t min_security_version(void)
{
    uint32_t stored = stored_security_version();
    return stored > CB_SECURITY_VERSION ? stored : CB_SECURITY_VERSION;
}

/* Raise the stored floor to this image's security version once it has proven itself. */
static void store_security_version(void)
{
    if (stored_security_version() >= CB_SECURITY_VERSION) {
        return;
    }
    nvs_handle_t h;
    if (nvs_open(NVS_NAMESPACE, NVS_READWRITE, &h) == ESP_OK) {
        if (nvs_set_u32(h, NVS_KEY_SECVER, CB_SECURITY_VERSION) != ESP_OK ||
            nvs_commit(h) != ESP_OK) {
            ESP_LOGW(TAG, "couldn't store the security version");
        }
        nvs_close(h);
    }
}

static bool part_begin(size_t len)
{
    s_part = esp_ota_get_next_update_partition(NULL);
    /* Sequential: erase sector by sector as data arrives, not all at once. */
    esp_err_t err =
        s_part ? esp_ota_begin(s_part, OTA_WITH_SEQUENTIAL_WRITES, &s_handle) : ESP_ERR_NOT_FOUND;
    if (err != ESP_OK) {
        ESP_LOGE(TAG, "esp_ota_begin: %s", esp_err_to_name(err));
    }
    return err == ESP_OK;
}

static bool part_write(const uint8_t *data, size_t len)
{
    esp_err_t err = esp_ota_write(s_handle, data, len);
    if (err != ESP_OK) {
        ESP_LOGE(TAG, "esp_ota_write: %s", esp_err_to_name(err));
    }
    return err == ESP_OK;
}

static bool part_finish(void)
{
    /* esp_ota_end also checks the image's own format and checksum. */
    esp_err_t err = esp_ota_end(s_handle);
    if (err == ESP_OK) {
        err = esp_ota_set_boot_partition(s_part);
    }
    if (err != ESP_OK) {
        ESP_LOGE(TAG, "finishing the update: %s", esp_err_to_name(err));
    }
    return err == ESP_OK;
}

static void part_abort(void) { esp_ota_abort(s_handle); }

static void notify(const uint8_t *data, size_t len) { s_notify(data, len); }

static ota_env_t s_env = {
    .pubkey = ota_signing_pubkey,
    .min_security_version = min_security_version,
    .begin = part_begin,
    .write = part_write,
    .finish = part_finish,
    .abort = part_abort,
    .notify = notify,
};

static void reboot(void *arg)
{
    ESP_LOGI(TAG, "rebooting into the new firmware");
    esp_restart();
}

static void update_task(void *arg)
{
    for (;;) {
        request_t *req;
        xQueueReceive(s_requests, &req, portMAX_DELAY);
        req->rc = ota_core_handle(&s_state, &s_env, req->msg, req->len);
        if (req->rc == 0 && s_state.done) {
            const esp_timer_create_args_t args = { .callback = reboot, .name = "ota_reboot" };
            esp_timer_handle_t t;
            if (esp_timer_create(&args, &t) != ESP_OK ||
                esp_timer_start_once(t, REBOOT_DELAY_US) != ESP_OK) {
                esp_restart();
            }
        }
        xSemaphoreGive(s_done);
    }
}

int ota_handle(const uint8_t *msg, size_t len)
{
    request_t req = { .msg = msg, .len = len };
    request_t *p = &req;
    xSemaphoreTake(s_lock, portMAX_DELAY);
    xQueueSend(s_requests, &p, portMAX_DELAY);
    xSemaphoreTake(s_done, portMAX_DELAY);
    xSemaphoreGive(s_lock);
    return req.rc;
}

void ota_init(void (*notify_cb)(const uint8_t *data, size_t len))
{
    s_notify = notify_cb;
    const esp_partition_t *next = esp_ota_get_next_update_partition(NULL);
    s_env.max_image_len = next ? next->size : 0;
    s_requests = xQueueCreate(1, sizeof(request_t *));
    s_done = xSemaphoreCreateBinary();
    s_lock = xSemaphoreCreateMutex();
    assert(s_requests && s_done && s_lock);
    xTaskCreatePinnedToCore(update_task, "ota", 8192, NULL, 4, NULL, 0);
}

void ota_confirm_boot(bool selftest_ok, bool (*ble_ready)(void))
{
    const esp_partition_t *running = esp_ota_get_running_partition();
    esp_ota_img_states_t state;
    bool pending = esp_ota_get_state_partition(running, &state) == ESP_OK &&
                   state == ESP_OTA_IMG_PENDING_VERIFY;

    bool ok = selftest_ok && ble_ready;
    for (TickType_t waited = 0; ok && !ble_ready() && waited < BLE_READY_TIMEOUT;
         waited += BLE_READY_POLL) {
        vTaskDelay(BLE_READY_POLL);
    }
    ok = ok && ble_ready();

    if (!ok) {
        if (pending) {
            ESP_LOGE(TAG, "new firmware failed its self-check; rolling back");
            esp_ota_mark_app_invalid_rollback_and_reboot();
        }
        return;
    }
    if (pending) {
        esp_ota_mark_app_valid_cancel_rollback();
        ESP_LOGI(TAG, "new firmware passed its self-check and is kept");
    }
    store_security_version();
}
