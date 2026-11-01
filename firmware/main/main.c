#include <stdio.h>
#include <string.h>

#include "esp_heap_caps.h"
#include "esp_log.h"
#include "nvs_flash.h"

#include "agent_link.h"
#include "ble_clipboard.h"
#include "cb_crypto.h"
#include "pairing.h"
#include "transfer.h"
#include "usb_keyboard.h"

static const char *TAG = "main";

static cb_status_t s_status = {
    .usb_state = CB_USB_DISCONNECTED,
    .mode      = CB_MODE_HID,
    .error     = CB_ERR_NONE,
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
    case CB_ATT_ERR_NOT_PAIRED:        return CB_ERR_NOT_PAIRED;
    case CB_ATT_ERR_REPLAY:            return CB_ERR_REPLAY;
    case CB_ATT_ERR_USB_NOT_CONNECTED: return CB_ERR_USB_NOT_CONNECTED;
    case CB_ATT_ERR_QUEUE_FULL:        return CB_ERR_QUEUE_FULL;
    case CB_ATT_ERR_NEEDS_AGENT:       return CB_ERR_NEEDS_AGENT;
    case CB_ATT_ERR_TOO_LONG_TO_TYPE:  return CB_ERR_TOO_LONG_TO_TYPE;
    case CB_ATT_ERR_TOO_LARGE:
    case CB_ATT_ERR_TRANSFER_FAILED:   return CB_ERR_TRANSFER_FAILED;
    default:                           return CB_ERR_AUTH_FAILED;
    }
}

/* Typing runs at ~500 characters/s; beyond this, use the agent. */
#define TYPE_LIMIT_BYTES 8000

/* Runs a list of remote-control ops (cb_protocol.h). Input never goes to the agent. */
static int handle_input(const uint8_t *p, size_t len)
{
    size_t i = 0;
    bool dropped = false;
    while (i < len) {
        uint8_t op = p[i];
        if (op == CB_OP_KEY && i + 3 <= len) {
            dropped |= !usb_hid_key(p[i + 1], p[i + 2]);
            i += 3;
        } else if (op == CB_OP_CHAR && i + 3 <= len) {
            dropped |= !usb_hid_char(p[i + 1], (char)p[i + 2]);
            i += 3;
        } else if (op == CB_OP_MOUSE && i + 8 <= len) {
            int16_t dx = (int16_t)(p[i + 2] << 8 | p[i + 3]);
            int16_t dy = (int16_t)(p[i + 4] << 8 | p[i + 5]);
            dropped |= !usb_hid_mouse(p[i + 1], dx, dy, (int8_t)p[i + 6], (int8_t)p[i + 7]);
            i += 8;
        } else if (op == CB_OP_TEXT && i + 3 <= len) {
            size_t n = (size_t)(p[i + 1] << 8 | p[i + 2]);
            if (i + 3 + n > len) {
                return CB_ATT_ERR_BAD_FORMAT;
            }
            dropped |= usb_keyboard_type(p + i + 3, n) < n;
            i += 3 + n;
        } else {
            return CB_ATT_ERR_BAD_FORMAT;
        }
    }
    return dropped ? CB_ATT_ERR_QUEUE_FULL : 0;
}

/* Sends decrypted content to the agent if it's running, otherwise types it. */
static int route(const char *mime, const uint8_t *data, size_t len, bool *via_agent)
{
    if (!usb_keyboard_mounted()) {
        return CB_ATT_ERR_USB_NOT_CONNECTED;
    }
    if (strcmp(mime, CB_MIME_INPUT) == 0) {
        return handle_input(data, len);
    }
    *via_agent = agent_link_send_clip(mime, data, len);
    if (*via_agent) {
        return 0;
    }
    if (strcmp(mime, "text/plain") != 0) {
        return CB_ATT_ERR_NEEDS_AGENT;
    }
    if (len > TYPE_LIMIT_BYTES) {
        return CB_ATT_ERR_TOO_LONG_TO_TYPE;
    }
    return usb_keyboard_type(data, len) < len ? CB_ATT_ERR_QUEUE_FULL : 0;
}

/*
 * Decrypts a complete message in place and delivers it. Used for single-write
 * messages (NimBLE task) and reassembled transfers (transfer worker task).
 * Plaintext is [mime length][mime][data].
 */
static int deliver_message(uint8_t *msg, size_t len)
{
    uint8_t *plain = msg + CBC_HEADER_LEN;  /* GCM decrypts in place */
    size_t plain_len = 0;
    bool via_agent = false;
    char mime[CB_MIME_MAX + 1] = "";

    int rc = pairing_decrypt(msg, len, plain, &plain_len);
    if (rc == 0) {
        size_t mime_len = plain_len ? plain[0] : 0;
        if (plain_len == 0 || mime_len == 0 || mime_len > CB_MIME_MAX || 1 + mime_len > plain_len) {
            rc = CB_ATT_ERR_BAD_FORMAT;
        } else {
            memcpy(mime, plain + 1, mime_len);
            mime[mime_len] = '\0';
            rc = route(mime, plain + 1 + mime_len, plain_len - 1 - mime_len, &via_agent);
        }
    }
    if (plain_len) {
        memset(plain, 0, plain_len);
    }

    if (rc != 0) {
        ESP_LOGW(TAG, "message rejected (0x%02x)", rc);
        set_error(status_error_for(rc));
        return rc;
    }
    if (strcmp(mime, CB_MIME_INPUT) != 0) {
        ESP_LOGI(TAG, "%s %s, %u bytes", via_agent ? "sent to agent:" : "typing", mime,
                 (unsigned)plain_len);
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

/* The dongle has no display, so it types the pairing code on the computer. */
static void show_code(uint32_t code)
{
    char text[48];
    int n = snprintf(text, sizeof(text), "ClipBridge pairing code: %06lu ", (unsigned long)code);
    if (usb_keyboard_mounted()) {
        usb_keyboard_type((const uint8_t *)text, n);
    } else {
        ESP_LOGW(TAG, "no USB host to show the pairing code on");
    }
}

static bool s_crypto_ok;

static void on_console_open(void)
{
    uint8_t ps[CB_PAIR_STATUS_LEN] = { 0 };
    if (s_crypto_ok) {
        pairing_get_status(ps);
    }
    ESP_LOGI(TAG, "ClipBridge: crypto self-test %s, USB %s, agent %s, pairing state %d, "
             "app %02x%02x%02x%02x, counter %llu, PSRAM free %u KB",
             s_crypto_ok ? "passed" : "FAILED",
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
    agent_link_init(on_agent_presence);
    usb_keyboard_init(on_usb_state, on_console_open, agent_link_rx);

    /* Refuse to run with broken crypto rather than accept forged messages. */
    s_crypto_ok = cbc_selftest();
    if (!s_crypto_ok) {
        ESP_LOGE(TAG, "crypto self-test failed; BLE disabled");
        return;
    }

    const pairing_callbacks_t pairing_cb = {
        .on_status  = ble_clipboard_set_pairing_status,
        .on_counter = ble_clipboard_set_counter,
        .show_code  = show_code,
    };
    pairing_init(&pairing_cb);

    uint8_t pair_status[CB_PAIR_STATUS_LEN];
    pairing_get_status(pair_status);
    ble_clipboard_set_pairing_status(pair_status);
    ble_clipboard_set_counter(pairing_counter());

    const transfer_callbacks_t transfer_cb = {
        .notify  = ble_clipboard_notify_control,
        .deliver = deliver_message,
    };
    transfer_init(&transfer_cb);

    const cb_ble_callbacks_t ble_cb = {
        .on_clipboard = on_clipboard,
        .on_control   = on_control,
        .on_key_read  = pairing_kx_read,
        .on_key_write = pairing_kx_write,
        .on_disconnect = on_disconnect,
    };
    ble_clipboard_init(&ble_cb);
}
