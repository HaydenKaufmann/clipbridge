#include <stdio.h>
#include <string.h>

#include "esp_app_desc.h"
#include "esp_heap_caps.h"
#include "esp_ota_ops.h"
#include "freertos/FreeRTOS.h"
#include "freertos/queue.h"
#include "freertos/task.h"
#include "esp_log.h"
#include "esp_mac.h"
#include "nvs.h"
#include "nvs_flash.h"

#include "agent_link.h"
#include "ble_clipboard.h"
#include "cb_crypto.h"
#include "ota.h"
#include "pairing.h"
#include "router.h"
#include "transfer.h"
#include "usb_keyboard.h"

static const char *TAG = "main";

static cb_status_t s_status = {
    .usb_state = CB_USB_DISCONNECTED,
    .mode = CB_MODE_HID,
    .error = CB_ERR_NONE,
};

static void set_error(cb_error_t err)
{
    if (s_status.error != err) {
        s_status.error = err;
        ble_clipboard_set_status(&s_status);
    }
}

static cb_error_t status_error_for(int att_err)
{
    switch (att_err) {
    case CB_ATT_ERR_NOT_PAIRED: return CB_ERR_NOT_PAIRED;
    case CB_ATT_ERR_REPLAY: return CB_ERR_REPLAY;
    case CB_ATT_ERR_USB_NOT_CONNECTED: return CB_ERR_USB_NOT_CONNECTED;
    case CB_ATT_ERR_QUEUE_FULL: return CB_ERR_QUEUE_FULL;
    case CB_ATT_ERR_NEEDS_AGENT: return CB_ERR_NEEDS_AGENT;
    case CB_ATT_ERR_TOO_LONG_TO_TYPE: return CB_ERR_TOO_LONG_TO_TYPE;
    case CB_ATT_ERR_TOO_LARGE:
    case CB_ATT_ERR_TRANSFER_FAILED: return CB_ERR_TRANSFER_FAILED;
    case CB_ATT_ERR_BAD_SIGNATURE:
    case CB_ATT_ERR_DOWNGRADE:
    case CB_ATT_ERR_UPDATE_SEQUENCE:
    case CB_ATT_ERR_FLASH: return CB_ERR_UPDATE_FAILED;
    default: return CB_ERR_AUTH_FAILED;
    }
}

#define NAME_NVS_NAMESPACE "cbname"
#define NAME_NVS_KEY       "name"

/* The BLE name: whatever the paired phone last set, else "ClipBridge-XXXX" from the MAC
 * so two new dongles can be told apart. */
static void load_name(char out[CB_NAME_MAX + 1])
{
    nvs_handle_t h;
    size_t len = CB_NAME_MAX + 1;
    if (nvs_open(NAME_NVS_NAMESPACE, NVS_READONLY, &h) == ESP_OK) {
        esp_err_t err = nvs_get_str(h, NAME_NVS_KEY, out, &len);
        nvs_close(h);
        if (err == ESP_OK && router_name_valid((const uint8_t *)out, strlen(out))) {
            return;
        }
    }
    uint8_t mac[6] = { 0 };
    esp_read_mac(mac, ESP_MAC_BT);
    snprintf(out, CB_NAME_MAX + 1, "ClipBridge-%02X%02X", mac[4], mac[5]);
}

static void store_name(const char *name)
{
    nvs_handle_t h;
    if (nvs_open(NAME_NVS_NAMESPACE, NVS_READWRITE, &h) == ESP_OK) {
        if (nvs_set_str(h, NAME_NVS_KEY, name) != ESP_OK || nvs_commit(h) != ESP_OK) {
            ESP_LOGW(TAG, "couldn't save the name; it lasts until restart");
        }
        nvs_close(h);
    }
    ble_clipboard_set_name(name);
    ESP_LOGI(TAG, "renamed to \"%s\"", name);
}

static const router_outputs_t s_router_out = {
    .usb_mounted = usb_keyboard_mounted,
    .agent_send = agent_link_send_clip,
    .type_text = usb_keyboard_type,
    .hid_key = usb_hid_key,
    .hid_char = usb_hid_char,
    .hid_mouse = usb_hid_mouse,
    .hid_consumer = usb_hid_consumer,
    .set_name = store_name,
    .request_clipboard = agent_link_request_clip,
    .request_ping = agent_link_request_ping,
    .request_run = agent_link_request_run,
    .ota = ota_handle,
};

/* ---------- Computer -> phone: the agent's clipboard, encrypted to the app ---------- */

typedef struct {
    uint8_t id[CB_REQ_ID_LEN];
    int status;
    char mime[CB_MIME_MAX + 1];
    uint8_t *data; /* heap; owned by the job */
    size_t len;
} reply_job_t;

static QueueHandle_t s_replies;

/* Agent task: hand the answer to the reply task, which may block while notifying. */
static void on_clip_reply(const uint8_t id[CB_REQ_ID_LEN], int status, const char *mime,
                          uint8_t *data, size_t len)
{
    reply_job_t job = { .status = status, .data = data, .len = len };
    memcpy(job.id, id, CB_REQ_ID_LEN);
    snprintf(job.mime, sizeof(job.mime), "%s", mime ? mime : "");
    if (xQueueSend(s_replies, &job, 0) != pdTRUE) {
        heap_caps_free(data);
        ESP_LOGW(TAG, "reply queue full; dropped a clipboard reply");
    }
}

/* Builds [request id][mime length][mime][data], encrypts it and notifies it in parts. */
static int send_reply(const reply_job_t *job)
{
    size_t mime_len = strlen(job->mime);
    size_t plain_len = CB_REQ_ID_LEN + 1 + mime_len + job->len;
    uint8_t *plain = heap_caps_malloc(plain_len, MALLOC_CAP_SPIRAM);
    uint8_t *msg = heap_caps_malloc(plain_len + CBC_MSG_OVERHEAD, MALLOC_CAP_SPIRAM);
    int rc = CB_ATT_ERR_TOO_LARGE;
    if (plain && msg) {
        memcpy(plain, job->id, CB_REQ_ID_LEN);
        plain[CB_REQ_ID_LEN] = (uint8_t)mime_len;
        memcpy(plain + CB_REQ_ID_LEN + 1, job->mime, mime_len);
        memcpy(plain + CB_REQ_ID_LEN + 1 + mime_len, job->data, job->len);
        size_t msg_len = 0;
        rc = pairing_encrypt(plain, plain_len, msg, &msg_len);
        memset(plain, 0, plain_len);
        if (rc == 0 && !ble_clipboard_send_reply(msg, msg_len)) {
            rc = CB_ATT_ERR_TRANSFER_FAILED;
        }
    }
    heap_caps_free(plain);
    heap_caps_free(msg);
    return rc;
}

static void reply_task(void *arg)
{
    reply_job_t job;
    for (;;) {
        xQueueReceive(s_replies, &job, portMAX_DELAY);
        int rc = job.status;
        if (rc == 0) {
            rc = send_reply(&job);
            if (rc == 0) {
                ESP_LOGI(TAG, "sent the computer's clipboard to the phone (%u bytes)",
                         (unsigned)job.len);
            }
        }
        if (job.data) {
            memset(job.data, 0, job.len);
            heap_caps_free(job.data);
        }
        if (rc != 0) {
            ble_clipboard_send_reply_error(job.id, (uint8_t)rc);
        }
    }
}

/*
 * Decrypts a complete message in place and delivers it. Used for single-write
 * messages (NimBLE task) and reassembled transfers (transfer worker task).
 */
static int deliver_message(uint8_t *msg, size_t len)
{
    uint8_t *plain = msg + CBC_HEADER_LEN; /* GCM decrypts in place */
    size_t plain_len = 0;
    router_result_t r = { 0 };

    int rc = pairing_decrypt(msg, len, plain, &plain_len);
    if (rc == 0) {
        rc = router_deliver(&s_router_out, plain, plain_len, &r);
    }
    if (plain_len) {
        memset(plain, 0, plain_len);
    }

    if (rc != 0) {
        ESP_LOGW(TAG, "message rejected (0x%02x)", rc);
        set_error(status_error_for(rc));
        return rc;
    }
    if (strcmp(r.mime, CB_MIME_INPUT) != 0 && strcmp(r.mime, CB_MIME_NAME) != 0 &&
        strcmp(r.mime, CB_MIME_GET) != 0 && strcmp(r.mime, CB_MIME_OTA) != 0) {
        ESP_LOGI(TAG, "%s %s, %u bytes", r.via_agent ? "sent to agent:" : "typing", r.mime,
                 (unsigned)r.data_len);
    }
    set_error(CB_ERR_NONE);
    return 0;
}

/* Clipboard Write: a whole message, or one chunk of a large transfer. */
static int on_clipboard(const uint8_t *data, size_t len)
{
    static uint8_t msg[512];

    if (len > 0 && data[0] == CB_FRAME_CHUNK) {
        transfer_on_chunk(data, len);
        return 0;
    }
    if (len == 0 || data[0] != CB_FRAME_MESSAGE || len > sizeof(msg)) {
        return CB_ATT_ERR_BAD_FORMAT;
    }
    memcpy(msg, data, len);
    int rc = deliver_message(msg, len);
    memset(msg, 0, len);
    return rc;
}

static void on_disconnect(void)
{
    transfer_reset();
    usb_hid_release_all();
}

static void on_agent_presence(bool present)
{
    s_status.mode = present ? CB_MODE_CDC : CB_MODE_HID;
    ble_clipboard_set_status(&s_status);
}

static void on_control(const uint8_t *data, size_t len)
{
    if (len == 1 && data[0] == CB_CTRL_PING) {
        uint8_t ack[2] = { 0xAC, CB_CTRL_PING };
        ble_clipboard_notify_control(ack, sizeof(ack));
        return;
    }
    transfer_on_control(data, len);
}

static void on_usb_state(bool mounted)
{
    s_status.usb_state = mounted ? CB_USB_CONNECTED : CB_USB_DISCONNECTED;
    if (mounted && s_status.error == CB_ERR_USB_NOT_CONNECTED) {
        s_status.error = CB_ERR_NONE;
    }
    ble_clipboard_set_status(&s_status);
}

/* How long a search box takes to open before typing into it. */
#define SEARCH_OPEN_MS 700

/*
 * The dongle has no display. The agent shows the code in a window if it can;
 * otherwise the dongle opens the computer's search box (Spotlight, Start) and types
 * the code there, so nothing needs to be focused first. For a computer the app
 * didn't name, it types wherever the cursor is. A task of its own: the pause for
 * the search box mustn't hold up the Bluetooth write that produced the code.
 */
static void show_code_task(void *arg)
{
    uint32_t packed = (uint32_t)(uintptr_t)arg;
    uint32_t code = packed & 0xFFFFFF;

    if (agent_link_show_pair_code(code)) {
        ESP_LOGI(TAG, "pairing code sent to the agent");
    } else if (!usb_keyboard_mounted()) {
        ESP_LOGW(TAG, "no USB host to show the pairing code on");
    } else {
        uint8_t host = packed >> 24;
        if (usb_keyboard_open_search(host)) {
            vTaskDelay(pdMS_TO_TICKS(SEARCH_OPEN_MS));
        }
        char text[48];
        int n = snprintf(text, sizeof(text), "ClipBridge pairing code %06lu", (unsigned long)code);
        usb_keyboard_type((const uint8_t *)text, n);
    }
    vTaskDelete(NULL);
}

static void show_code(uint32_t code, uint8_t host)
{
    void *arg = (void *)(uintptr_t)((code & 0xFFFFFF) | ((uint32_t)host << 24));
    if (xTaskCreatePinnedToCore(show_code_task, "pair_code", 3072, arg, 3, NULL, 1) != pdPASS) {
        ESP_LOGE(TAG, "couldn't start the pairing code task");
    }
}

/* Closes the agent's code window once pairing is confirmed or gives up. */
static void on_pairing_status(const uint8_t status[CB_PAIR_STATUS_LEN])
{
    static uint8_t last = CB_PAIR_UNPAIRED;
    if (last == CB_PAIR_AWAITING_CONFIRM && status[0] != CB_PAIR_AWAITING_CONFIRM) {
        agent_link_pair_done();
    }
    last = status[0];
    ble_clipboard_set_pairing_status(status);
}

static bool s_crypto_ok;

static void on_console_open(void)
{
    uint8_t ps[CB_PAIR_STATUS_LEN] = { 0 };
    if (s_crypto_ok) {
        pairing_get_status(ps);
    }
    ESP_LOGI(TAG,
             "%s: firmware %s (%s), crypto self-test %s, USB %s, agent %s, pairing state %d, "
             "app %02x%02x%02x%02x, counter %llu, PSRAM free %u KB",
             ble_clipboard_name(), esp_app_get_description()->version,
             esp_ota_get_running_partition()->label, s_crypto_ok ? "passed" : "FAILED",
             usb_keyboard_mounted() ? "attached" : "detached",
             agent_link_present() ? "present" : "absent", ps[0], ps[1], ps[2], ps[3], ps[4],
             s_crypto_ok ? (unsigned long long)pairing_counter() : 0ULL,
             (unsigned)(heap_caps_get_free_size(MALLOC_CAP_SPIRAM) / 1024));
}

void app_main(void)
{
    esp_err_t err = nvs_flash_init();
    if (err == ESP_ERR_NVS_NO_FREE_PAGES || err == ESP_ERR_NVS_NEW_VERSION_FOUND) {
        ESP_ERROR_CHECK(nvs_flash_erase());
        err = nvs_flash_init();
    }
    ESP_ERROR_CHECK(err);

    ESP_LOGI(TAG, "ClipBridge firmware starting");
    s_replies = xQueueCreate(2, sizeof(reply_job_t));
    assert(s_replies);
    xTaskCreatePinnedToCore(reply_task, "reply", 4096, NULL, 3, NULL, 1);
    agent_link_init(on_agent_presence, on_clip_reply);
    usb_keyboard_init(on_usb_state, on_console_open, agent_link_rx);

    /* Refuse to run with broken crypto rather than accept forged messages. */
    s_crypto_ok = cbc_selftest();
    if (!s_crypto_ok) {
        ESP_LOGE(TAG, "crypto self-test failed; BLE disabled");
        ota_confirm_boot(false, NULL); /* a freshly updated image rolls back */
        return;
    }

    const pairing_callbacks_t pairing_cb = {
        .on_status = on_pairing_status,
        .on_counter = ble_clipboard_set_counter,
        .show_code = show_code,
    };
    pairing_init(&pairing_cb);

    uint8_t pair_status[CB_PAIR_STATUS_LEN];
    pairing_get_status(pair_status);
    ble_clipboard_set_pairing_status(pair_status);
    ble_clipboard_set_counter(pairing_counter());

    const transfer_callbacks_t transfer_cb = {
        .notify = ble_clipboard_notify_control,
        .deliver = deliver_message,
    };
    transfer_init(&transfer_cb);
    ota_init(ble_clipboard_notify_control);

    char name[CB_NAME_MAX + 1];
    load_name(name);
    ble_clipboard_set_name(name);

    const cb_ble_callbacks_t ble_cb = {
        .on_clipboard = on_clipboard,
        .on_control = on_control,
        .on_key_read = pairing_kx_read,
        .on_key_write = pairing_kx_write,
        .on_disconnect = on_disconnect,
    };
    ble_clipboard_init(&ble_cb);

    /* Keeps a just-updated image only if it got this far and BLE came up. */
    ota_confirm_boot(true, ble_clipboard_ready);
}
