#include "usb_keyboard.h"

#include "esp_log.h"
#include "esp_system.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/stream_buffer.h"
#include "freertos/task.h"
#include "soc/rtc_cntl_reg.h"
#include "tinyusb.h"
#include "tinyusb_cdc_acm.h"
#include "tinyusb_console.h"
#include "tinyusb_default_config.h"

static const char *TAG = "usb";

#define TYPE_QUEUE_SIZE     8192
#define TYPER_TASK_CORE     1
#define HID_READY_TIMEOUT   pdMS_TO_TICKS(100)
#define BOOTLOADER_BAUD     1200

/* ---------- Descriptors ---------- */

enum {
    ITF_NUM_HID = 0,
    ITF_NUM_CDC,
    ITF_NUM_CDC_DATA,
    ITF_NUM_TOTAL,
};

enum {
    STR_LANGID = 0,
    STR_MANUFACTURER,
    STR_PRODUCT,
    STR_SERIAL,
    STR_HID,
    STR_CDC,
};

#define EP_HID_IN       0x81
#define EP_CDC_NOTIF    0x82
#define EP_CDC_OUT      0x03
#define EP_CDC_IN       0x83

#define CONFIG_TOTAL_LEN (TUD_CONFIG_DESC_LEN + TUD_HID_DESC_LEN + TUD_CDC_DESC_LEN)

static const uint8_t s_hid_report_desc[] = {
    TUD_HID_REPORT_DESC_KEYBOARD(),
};

static const uint8_t s_config_desc[] = {
    TUD_CONFIG_DESCRIPTOR(1, ITF_NUM_TOTAL, 0, CONFIG_TOTAL_LEN, 0, 100),
    TUD_HID_DESCRIPTOR(ITF_NUM_HID, STR_HID, HID_ITF_PROTOCOL_KEYBOARD,
                       sizeof(s_hid_report_desc), EP_HID_IN, 8, 1),
    TUD_CDC_DESCRIPTOR(ITF_NUM_CDC, STR_CDC, EP_CDC_NOTIF, 8, EP_CDC_OUT, EP_CDC_IN, 64),
};

static const char *s_strings[] = {
    [STR_LANGID]       = (const char[]){ 0x09, 0x04 },
    [STR_MANUFACTURER] = "ClipBridge",
    [STR_PRODUCT]      = "ClipBridge Dongle",
    [STR_SERIAL]       = NULL, /* filled from the chip MAC by esp_tinyusb */
    [STR_HID]          = "ClipBridge Keyboard",
    [STR_CDC]          = "ClipBridge Serial",
};

/* ---------- TinyUSB HID callbacks ---------- */

uint8_t const *tud_hid_descriptor_report_cb(uint8_t instance)
{
    return s_hid_report_desc;
}

uint16_t tud_hid_get_report_cb(uint8_t instance, uint8_t report_id, hid_report_type_t report_type,
                               uint8_t *buffer, uint16_t reqlen)
{
    return 0;
}

void tud_hid_set_report_cb(uint8_t instance, uint8_t report_id, hid_report_type_t report_type,
                           uint8_t const *buffer, uint16_t bufsize)
{
    /* LED state (caps lock etc.) arrives here; not used. */
}

/* ---------- State ---------- */

static StreamBufferHandle_t s_queue;
static volatile bool s_mounted;
static usb_keyboard_state_cb_t s_on_state;
static usb_console_open_cb_t s_on_console_open;
static usb_cdc_rx_cb_t s_on_cdc_rx;
static esp_timer_handle_t s_bootloader_timer;
static esp_timer_handle_t s_console_timer;

bool usb_keyboard_mounted(void)
{
    return s_mounted;
}

size_t usb_keyboard_type(const uint8_t *utf8, size_t len)
{
    return xStreamBufferSend(s_queue, utf8, len, 0);
}

static void usb_event(tinyusb_event_t *event, void *arg)
{
    bool mounted;
    switch (event->id) {
    case TINYUSB_EVENT_ATTACHED: mounted = true; break;
    case TINYUSB_EVENT_DETACHED: mounted = false; break;
    default: return;
    }
    s_mounted = mounted;
    ESP_LOGI(TAG, "host %s", mounted ? "attached" : "detached");
    if (s_on_state) {
        s_on_state(mounted);
    }
}

/* ---------- Bootloader entry (1200 baud touch) ---------- */

static void enter_bootloader(void *arg)
{
    /* Hand the USB PHY back to USB-Serial/JTAG so esptool sees the ROM loader. */
    CLEAR_PERI_REG_MASK(RTC_CNTL_USB_CONF_REG, RTC_CNTL_SW_HW_USB_PHY_SEL);
    REG_WRITE(RTC_CNTL_OPTION1_REG, RTC_CNTL_FORCE_DOWNLOAD_BOOT);
    esp_restart();
}

static void cdc_line_coding_changed(int itf, cdcacm_event_t *event)
{
    uint32_t baud = event->line_coding_changed_data.p_line_coding->bit_rate;
    if (baud == BOOTLOADER_BAUD) {
        /* Can't restart from inside the TinyUSB task; defer to the timer task. */
        esp_timer_start_once(s_bootloader_timer, 100 * 1000);
    }
}

static void console_opened(void *arg)
{
    if (s_on_console_open) {
        s_on_console_open();
    }
}

static void cdc_line_state_changed(int itf, cdcacm_event_t *event)
{
    /* Boot logs are gone by the time a terminal attaches; let the app print a summary.
       Deferred so the log write doesn't run inside the TinyUSB task. */
    if (event->line_state_changed_data.dtr) {
        esp_timer_start_once(s_console_timer, 200 * 1000);
    }
}

static void cdc_rx(int itf, cdcacm_event_t *event)
{
    uint8_t buf[64];
    size_t n = 0;
    while (tinyusb_cdcacm_read(itf, buf, sizeof(buf), &n) == ESP_OK && n > 0) {
        if (s_on_cdc_rx) {
            s_on_cdc_rx(buf, n);
        }
    }
}

/* ---------- Typing ---------- */

static const uint8_t s_ascii_to_hid[128][2] = { HID_ASCII_TO_KEYCODE };

static bool send_report(uint8_t modifier, uint8_t keycode)
{
    TickType_t start = xTaskGetTickCount();
    while (!tud_hid_ready()) {
        if (!s_mounted || xTaskGetTickCount() - start > HID_READY_TIMEOUT) {
            return false;
        }
        vTaskDelay(1);
    }
    uint8_t keys[6] = { keycode, 0, 0, 0, 0, 0 };
    return tud_hid_keyboard_report(0, modifier, keys);
}

static bool type_char(uint8_t c)
{
    if (c >= 128) {
        c = '?';
    }
    uint8_t shift = s_ascii_to_hid[c][0];
    uint8_t keycode = s_ascii_to_hid[c][1];
    if (keycode == 0) {
        return true; /* unmapped control character: skip */
    }
    uint8_t modifier = shift ? KEYBOARD_MODIFIER_LEFTSHIFT : 0;
    return send_report(modifier, keycode) && send_report(0, 0);
}

static void typer_task(void *arg)
{
    uint8_t buf[64];
    for (;;) {
        size_t n = xStreamBufferReceive(s_queue, buf, sizeof(buf), portMAX_DELAY);
        if (!s_mounted) {
            /* Don't save text up to type later into whatever window is focused then. */
            ESP_LOGW(TAG, "not attached to a host, dropping %u bytes", (unsigned)n);
            continue;
        }
        for (size_t i = 0; i < n; i++) {
            uint8_t c = buf[i];
            if (c == '\r') {
                continue; /* '\n' alone produces Enter; avoid a double newline on CRLF */
            }
            if ((c & 0xC0) == 0x80) {
                continue; /* UTF-8 continuation byte: its lead byte already typed '?' */
            }
            if (!type_char(c)) {
                ESP_LOGW(TAG, "HID report failed, dropping rest of queue");
                xStreamBufferReset(s_queue);
                break;
            }
        }
    }
}

/* ---------- Init ---------- */

void usb_keyboard_init(usb_keyboard_state_cb_t on_state, usb_console_open_cb_t on_console_open,
                       usb_cdc_rx_cb_t on_cdc_rx)
{
    s_on_state = on_state;
    s_on_console_open = on_console_open;
    s_on_cdc_rx = on_cdc_rx;
    s_queue = xStreamBufferCreate(TYPE_QUEUE_SIZE, 1);
    assert(s_queue);

    const esp_timer_create_args_t timer_args = {
        .callback = enter_bootloader,
        .name = "bootloader",
    };
    ESP_ERROR_CHECK(esp_timer_create(&timer_args, &s_bootloader_timer));
    const esp_timer_create_args_t console_args = {
        .callback = console_opened,
        .name = "console",
    };
    ESP_ERROR_CHECK(esp_timer_create(&console_args, &s_console_timer));

    tinyusb_config_t cfg = TINYUSB_DEFAULT_CONFIG(usb_event);
    cfg.descriptor.string = s_strings;
    cfg.descriptor.string_count = sizeof(s_strings) / sizeof(s_strings[0]);
    cfg.descriptor.full_speed_config = s_config_desc;
    ESP_ERROR_CHECK(tinyusb_driver_install(&cfg));

    const tinyusb_config_cdcacm_t cdc_cfg = {
        .cdc_port = TINYUSB_CDC_ACM_0,
        .callback_rx = cdc_rx,
        .callback_line_state_changed = cdc_line_state_changed,
        .callback_line_coding_changed = cdc_line_coding_changed,
    };
    ESP_ERROR_CHECK(tinyusb_cdcacm_init(&cdc_cfg));
    ESP_ERROR_CHECK(tinyusb_console_init(TINYUSB_CDC_ACM_0));

    xTaskCreatePinnedToCore(typer_task, "typer", 4096, NULL, 4, NULL, TYPER_TASK_CORE);
    ESP_LOGI(TAG, "USB HID keyboard + CDC console ready");
}
