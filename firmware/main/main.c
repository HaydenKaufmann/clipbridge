#include <stdio.h>
#include <string.h>

#include "esp_log.h"
#include "nvs_flash.h"

#include "agent_link.h"
#include "ble_clipboard.h"
#include "cb_crypto.h"
#include "pairing.h"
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
    default:                           return CB_ERR_AUTH_FAILED;
    }
}

/*
 * Encrypted BLE payload in -> computer's clipboard (agent running) or
 * keystrokes (no agent).
 */
static int on_clipboard(const uint8_t *data, size_t len)
{
    static uint8_t plain[512];
    size_t plain_len = 0;
    bool via_agent = false;

    int rc = pairing_decrypt(data, len, plain, &plain_len);
    if (rc == 0 && !usb_keyboard_mounted()) {
        rc = CB_ATT_ERR_USB_NOT_CONNECTED;
    }
    if (rc == 0) {
        via_agent = agent_link_send_clip("text/plain", plain, plain_len);
        if (!via_agent && usb_keyboard_type(plain, plain_len) < plain_len) {
            rc = CB_ATT_ERR_QUEUE_FULL;
        }
    }
    memset(plain, 0, plain_len);

    if (rc != 0) {
        ESP_LOGW(TAG, "clipboard write rejected (0x%02x)", rc);
        set_error(status_error_for(rc));
        return rc;
    }
    ESP_LOGI(TAG, "%s %u bytes", via_agent ? "sent to agent:" : "typing", (unsigned)plain_len);
    set_error(CB_ERR_NONE);
    return 0;
}

static void on_agent_presence(bool present)
{
    s_status.mode = present ? CB_MODE_CDC : CB_MODE_HID;
    ble_clipboard_set_status(&s_status);
}

/* Phase 1 placeholder: ack every control write by echoing [0xAC, first byte]. */
static void on_control(const uint8_t *data, size_t len)
{
    ESP_LOG_BUFFER_HEX_LEVEL(TAG, data, len, ESP_LOG_INFO);
    uint8_t ack[2] = { 0xAC, len ? data[0] : 0 };
    ble_clipboard_notify_control(ack, sizeof(ack));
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
             "app %02x%02x%02x%02x, counter %llu",
             s_crypto_ok ? "passed" : "FAILED",
             usb_keyboard_mounted() ? "attached" : "detached",
             agent_link_present() ? "present" : "absent", ps[0], ps[1], ps[2], ps[3], ps[4],
             s_crypto_ok ? (unsigned long long)pairing_counter() : 0ULL);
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

    const cb_ble_callbacks_t ble_cb = {
        .on_clipboard = on_clipboard,
        .on_control   = on_control,
        .on_key_read  = pairing_kx_read,
        .on_key_write = pairing_kx_write,
    };
    ble_clipboard_init(&ble_cb);
}
