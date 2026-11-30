#include "pairing.h"

#include <string.h>

#include "driver/gpio.h"
#include "esp_log.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
#include "freertos/task.h"
#include "nvs.h"

#include "cb_crypto.h"
#include "pairing_core.h"

static const char *TAG = "pairing";

/* XIAO ESP32-S3: BOOT button on GPIO0 (active low), user LED on GPIO21 (active low). */
#define BUTTON_GPIO GPIO_NUM_0
#define LED_GPIO    GPIO_NUM_21
#define POLL_MS     20

#define NVS_NAMESPACE   "cbpair"
#define NVS_DEV_PRIV    "dev_priv"
#define NVS_PAIRING     "pairing"  /* peer_pub || Nd || Na, one blob so it's never half-written */
#define NVS_OLD_PEER    "peer_pub" /* pairing from before per-pairing keys; ignored */
#define NVS_COUNTER     "counter"  /* counter reservation, not the last value */
#define NVS_OUT_COUNTER "out_counter" /* dongle -> app reservation; never reset */

#define PAIRING_BLOB_LEN (CBC_KEY_LEN + 2 * CBC_NONCE_LEN)

/* The decisions live in pairing_core.c (host-testable); this adds the lock, NVS, GPIO and task. */
static SemaphoreHandle_t s_lock;
static pairing_callbacks_t s_cb;
static nvs_handle_t s_nvs;
static pairing_core_t s_core;

static uint32_t now_ms(void) { return (uint32_t)(esp_timer_get_time() / 1000); }

/* ---------- NVS-backed store ---------- */

static bool save_pairing(void *ctx, const uint8_t peer_pub[CBC_KEY_LEN],
                         const uint8_t nd[CBC_NONCE_LEN], const uint8_t na[CBC_NONCE_LEN])
{
    uint8_t blob[PAIRING_BLOB_LEN];
    memcpy(blob, peer_pub, CBC_KEY_LEN);
    memcpy(blob + CBC_KEY_LEN, nd, CBC_NONCE_LEN);
    memcpy(blob + CBC_KEY_LEN + CBC_NONCE_LEN, na, CBC_NONCE_LEN);
    /* The blob first: if power fails before the counter reset, the old (higher) reservation stays. */
    if (nvs_set_blob(s_nvs, NVS_PAIRING, blob, sizeof(blob)) != ESP_OK) {
        return false;
    }
    nvs_set_u64(s_nvs, NVS_COUNTER, 0);
    nvs_erase_key(s_nvs, NVS_OLD_PEER);
    return nvs_commit(s_nvs) == ESP_OK;
}

static bool save_reservation(void *ctx, uint64_t reserved)
{
    return nvs_set_u64(s_nvs, NVS_COUNTER, reserved) == ESP_OK && nvs_commit(s_nvs) == ESP_OK;
}

static bool save_out_reservation(void *ctx, uint64_t reserved)
{
    return nvs_set_u64(s_nvs, NVS_OUT_COUNTER, reserved) == ESP_OK && nvs_commit(s_nvs) == ESP_OK;
}

static void random_bytes(void *ctx, uint8_t *out, size_t len) { cbc_random(out, len); }

static const pairing_store_t s_store = {
    .save_pairing = save_pairing,
    .save_reservation = save_reservation,
    .save_out_reservation = save_out_reservation,
    .random = random_bytes,
};

/* ---------- Public API (locked wrappers) ---------- */

void pairing_get_status(uint8_t out[CB_PAIR_STATUS_LEN])
{
    xSemaphoreTake(s_lock, portMAX_DELAY);
    pairing_core_status(&s_core, out);
    xSemaphoreGive(s_lock);
}

uint64_t pairing_counter(void)
{
    xSemaphoreTake(s_lock, portMAX_DELAY);
    uint64_t c = s_core.counter;
    xSemaphoreGive(s_lock);
    return c;
}

/* Call without s_lock held: callbacks go out to BLE notify. */
static void emit_status(void)
{
    uint8_t status[CB_PAIR_STATUS_LEN];
    pairing_get_status(status);
    if (s_cb.on_status) {
        s_cb.on_status(status);
    }
}

size_t pairing_kx_read(uint8_t out[CB_KX_MAX_LEN])
{
    xSemaphoreTake(s_lock, portMAX_DELAY);
    size_t len = pairing_core_kx_read(&s_core, out);
    xSemaphoreGive(s_lock);
    return len;
}

int pairing_kx_write(const uint8_t *data, size_t len)
{
    bool have_code = false;
    uint32_t code = 0;
    uint8_t host = CB_HOST_UNKNOWN;

    xSemaphoreTake(s_lock, portMAX_DELAY);
    int rc =
        pairing_core_kx_write(&s_core, &s_store, data, len, now_ms(), &have_code, &code, &host);
    xSemaphoreGive(s_lock);

    if (rc == 0) {
        emit_status();
    }
    if (have_code && s_cb.show_code) {
        s_cb.show_code(code, host);
    }
    return rc;
}

int pairing_encrypt(const uint8_t *plain, size_t len, uint8_t *out, size_t *out_len)
{
    xSemaphoreTake(s_lock, portMAX_DELAY);
    int rc = pairing_core_encrypt(&s_core, &s_store, plain, len, out, out_len);
    xSemaphoreGive(s_lock);
    return rc;
}

int pairing_decrypt(const uint8_t *msg, size_t len, uint8_t *out, size_t *out_len)
{
    uint64_t counter = 0;
    xSemaphoreTake(s_lock, portMAX_DELAY);
    int rc = pairing_core_decrypt(&s_core, &s_store, msg, len, out, out_len, &counter);
    xSemaphoreGive(s_lock);

    if (rc == 0 && s_cb.on_counter) {
        s_cb.on_counter(counter);
    }
    return rc;
}

/* ---------- Button, LED, timeouts ---------- */

static void set_led(bool on) { gpio_set_level(LED_GPIO, on ? 0 : 1); }

static void button_task(void *arg)
{
    for (;;) {
        vTaskDelay(pdMS_TO_TICKS(POLL_MS));
        bool down = gpio_get_level(BUTTON_GPIO) == 0;
        uint32_t now = now_ms();

        xSemaphoreTake(s_lock, portMAX_DELAY);
        bool changed = pairing_core_tick(&s_core, &s_store, down, now);
        set_led(pairing_core_led(&s_core, now));
        xSemaphoreGive(s_lock);

        if (changed) {
            emit_status();
            if (s_cb.on_counter) {
                s_cb.on_counter(pairing_counter());
            }
        }
    }
}

/* ---------- Init ---------- */

static void load_or_create_device_key(uint8_t priv[CBC_KEY_LEN])
{
    size_t len = CBC_KEY_LEN;
    if (nvs_get_blob(s_nvs, NVS_DEV_PRIV, priv, &len) == ESP_OK && len == CBC_KEY_LEN) {
        return;
    }
    ESP_LOGI(TAG, "generating device key pair");
    uint8_t pub[CBC_KEY_LEN];
    ESP_ERROR_CHECK(cbc_x25519_keygen(priv, pub) == 0 ? ESP_OK : ESP_FAIL);
    ESP_ERROR_CHECK(nvs_set_blob(s_nvs, NVS_DEV_PRIV, priv, CBC_KEY_LEN));
    ESP_ERROR_CHECK(nvs_commit(s_nvs));
}

static void load_pairing(void)
{
    uint8_t blob[PAIRING_BLOB_LEN];
    size_t len = sizeof(blob);
    if (nvs_get_blob(s_nvs, NVS_PAIRING, blob, &len) != ESP_OK || len != sizeof(blob)) {
        size_t old_len = 0;
        if (nvs_get_blob(s_nvs, NVS_OLD_PEER, NULL, &old_len) == ESP_OK) {
            ESP_LOGW(TAG, "pairing from older firmware can't be used; pair again");
        }
        ESP_LOGI(TAG, "not paired; the pairing window stays open until a phone pairs");
        return;
    }
    const uint8_t *peer_pub = blob;
    uint64_t reserved = 0;
    nvs_get_u64(s_nvs, NVS_COUNTER, &reserved);
    uint64_t out_reserved = 0;
    nvs_get_u64(s_nvs, NVS_OUT_COUNTER, &out_reserved);
    pairing_core_restore_outbound(&s_core, out_reserved);
    if (!pairing_core_restore(&s_core, peer_pub, blob + CBC_KEY_LEN,
                              blob + CBC_KEY_LEN + CBC_NONCE_LEN, reserved)) {
        ESP_LOGE(TAG, "failed to derive session key");
        return;
    }
    uint8_t fp[CBC_FINGERPRINT_LEN];
    cbc_fingerprint(peer_pub, fp);
    ESP_LOGI(TAG, "paired with app %02x%02x%02x%02x..., counter %llu", fp[0], fp[1], fp[2], fp[3],
             (unsigned long long)s_core.counter);
}

void pairing_init(const pairing_callbacks_t *cb)
{
    s_cb = *cb;
    s_lock = xSemaphoreCreateMutex();
    assert(s_lock);

    ESP_ERROR_CHECK(nvs_open(NVS_NAMESPACE, NVS_READWRITE, &s_nvs));
    uint8_t priv[CBC_KEY_LEN];
    load_or_create_device_key(priv);
    ESP_ERROR_CHECK(pairing_core_init(&s_core, priv) ? ESP_OK : ESP_FAIL);
    s_core.open_when_unpaired = true;
    memset(priv, 0, sizeof(priv));
    load_pairing();

    gpio_config_t btn = {
        .pin_bit_mask = 1ULL << BUTTON_GPIO,
        .mode = GPIO_MODE_INPUT,
        .pull_up_en = GPIO_PULLUP_ENABLE,
    };
    ESP_ERROR_CHECK(gpio_config(&btn));
    gpio_config_t led = {
        .pin_bit_mask = 1ULL << LED_GPIO,
        .mode = GPIO_MODE_OUTPUT,
    };
    ESP_ERROR_CHECK(gpio_config(&led));
    set_led(false);

    xTaskCreatePinnedToCore(button_task, "pair_btn", 4096, NULL, 3, NULL, 0);
}
