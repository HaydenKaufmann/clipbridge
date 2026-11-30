#include "usb_keyboard.h"

#include "cb_protocol.h"
#include "hid_order.h"

#include "esp_log.h"
#include "esp_system.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/queue.h"
#include "freertos/stream_buffer.h"
#include "freertos/task.h"
#include "soc/rtc_cntl_reg.h"
#include "tinyusb.h"
#include "tinyusb_cdc_acm.h"
#include "tinyusb_console.h"
#include "tinyusb_default_config.h"

static const char *TAG = "usb";

#define TYPE_QUEUE_SIZE   8192
#define EVENT_QUEUE_LEN   64
#define CHARS_PER_TURN    8 /* typed between checks for mouse events */
#define TYPER_TASK_CORE   1
#define HID_READY_TIMEOUT pdMS_TO_TICKS(100)
#define BOOTLOADER_BAUD   1200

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

#define EP_HID_IN    0x81
#define EP_CDC_NOTIF 0x82
#define EP_CDC_OUT   0x03
#define EP_CDC_IN    0x83

#define CONFIG_TOTAL_LEN (TUD_CONFIG_DESC_LEN + TUD_HID_DESC_LEN + TUD_CDC_DESC_LEN)

enum {
    REPORT_ID_KEYBOARD = 1,
    REPORT_ID_MOUSE,
    REPORT_ID_CONSUMER,
};

/* Keyboard, mouse and media keys share one HID interface via report IDs, which saves a USB
   endpoint (the S3 has few) at the cost of BIOS boot-protocol support. */
static const uint8_t s_hid_report_desc[] = {
    TUD_HID_REPORT_DESC_KEYBOARD(HID_REPORT_ID(REPORT_ID_KEYBOARD)),
    TUD_HID_REPORT_DESC_MOUSE(HID_REPORT_ID(REPORT_ID_MOUSE)),
    TUD_HID_REPORT_DESC_CONSUMER(HID_REPORT_ID(REPORT_ID_CONSUMER)),
};

static const uint8_t s_config_desc[] = {
    TUD_CONFIG_DESCRIPTOR(1, ITF_NUM_TOTAL, 0, CONFIG_TOTAL_LEN, 0, 100),
    TUD_HID_DESCRIPTOR(ITF_NUM_HID, STR_HID, HID_ITF_PROTOCOL_NONE, sizeof(s_hid_report_desc),
                       EP_HID_IN, 16, 1),
    TUD_CDC_DESCRIPTOR(ITF_NUM_CDC, STR_CDC, EP_CDC_NOTIF, 8, EP_CDC_OUT, EP_CDC_IN, 64),
};

static const char *s_strings[] = {
    [STR_LANGID] = (const char[]){ 0x09, 0x04 },
    [STR_MANUFACTURER] = "ClipBridge",
    [STR_PRODUCT] = "ClipBridge Dongle",
    [STR_SERIAL] = NULL, /* filled from the chip MAC by esp_tinyusb */
    [STR_HID] = "ClipBridge Keyboard, Mouse and Media Keys",
    [STR_CDC] = "ClipBridge Serial",
};

/* ---------- TinyUSB HID callbacks ---------- */

uint8_t const *tud_hid_descriptor_report_cb(uint8_t instance) { return s_hid_report_desc; }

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

typedef enum { EV_KEY, EV_CHAR, EV_MOUSE, EV_CONSUMER, EV_RELEASE_ALL } event_type_t;

typedef struct {
    uint8_t type;
    uint8_t mods;
    uint8_t code; /* HID keycode (EV_KEY) or ASCII (EV_CHAR) */
    uint8_t buttons;
    int16_t dx, dy;
    int8_t wheel, pan;
    uint16_t usage; /* EV_CONSUMER */
    uint32_t mark;  /* EV_KEY / EV_CHAR / EV_CONSUMER: text bytes queued before it (hid_order.h) */
} hid_event_t;

/* Text to type, and the keys that must wait their turn behind it. Mouse events
   don't wait: the pointer stays responsive while long text is typed. */
static StreamBufferHandle_t s_queue;
static QueueHandle_t s_keys;
static QueueHandle_t s_events;
static uint32_t s_text_queued; /* bytes accepted into s_queue; written by any task */
static uint32_t s_text_typed;  /* bytes taken out of s_queue; HID task only */
static TaskHandle_t s_hid_task;
static volatile bool s_mounted;
static usb_keyboard_state_cb_t s_on_state;
static usb_console_open_cb_t s_on_console_open;
static usb_cdc_rx_cb_t s_on_cdc_rx;
static esp_timer_handle_t s_bootloader_timer;
static esp_timer_handle_t s_console_timer;

bool usb_keyboard_mounted(void) { return s_mounted; }

size_t usb_keyboard_type(const uint8_t *utf8, size_t len)
{
    size_t n = xStreamBufferSend(s_queue, utf8, len, 0);
    __atomic_fetch_add(&s_text_queued, (uint32_t)n, __ATOMIC_SEQ_CST);
    xTaskNotifyGive(s_hid_task);
    return n;
}

static bool post(QueueHandle_t queue, const hid_event_t *ev)
{
    if (!s_mounted || xQueueSend(queue, ev, 0) != pdTRUE) {
        return false;
    }
    xTaskNotifyGive(s_hid_task);
    return true;
}

/* Keys are pressed after the text queued before them (hid_order.h). */
static bool post_key(uint8_t type, uint8_t mods, uint8_t code)
{
    uint32_t mark = __atomic_load_n(&s_text_queued, __ATOMIC_SEQ_CST);
    return post(s_keys, &(hid_event_t){ .type = type, .mods = mods, .code = code, .mark = mark });
}

bool usb_hid_key(uint8_t mods, uint8_t keycode) { return post_key(EV_KEY, mods, keycode); }

bool usb_hid_char(uint8_t mods, char c) { return post_key(EV_CHAR, mods, (uint8_t)c); }

bool usb_hid_mouse(uint8_t buttons, int16_t dx, int16_t dy, int8_t wheel, int8_t pan)
{
    hid_event_t ev = {
        .type = EV_MOUSE, .buttons = buttons, .dx = dx, .dy = dy, .wheel = wheel, .pan = pan
    };
    return post(s_events, &ev);
}

/* Media keys are macro steps too: they wait behind earlier text like other keys. */
bool usb_hid_consumer(uint16_t usage)
{
    uint32_t mark = __atomic_load_n(&s_text_queued, __ATOMIC_SEQ_CST);
    return post(s_keys, &(hid_event_t){ .type = EV_CONSUMER, .usage = usage, .mark = mark });
}

void usb_hid_release_all(void) { post(s_events, &(hid_event_t){ .type = EV_RELEASE_ALL }); }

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

/* ---------- HID output ---------- */

static const uint8_t s_ascii_to_hid[128][2] = { HID_ASCII_TO_KEYCODE };

static bool wait_ready(void)
{
    TickType_t start = xTaskGetTickCount();
    while (!tud_hid_ready()) {
        if (!s_mounted || xTaskGetTickCount() - start > HID_READY_TIMEOUT) {
            return false;
        }
        vTaskDelay(1);
    }
    return true;
}

static bool key_report(uint8_t modifier, uint8_t keycode)
{
    uint8_t keys[6] = { keycode, 0, 0, 0, 0, 0 };
    return wait_ready() && tud_hid_keyboard_report(REPORT_ID_KEYBOARD, modifier, keys);
}

static bool tap_key(uint8_t modifier, uint8_t keycode)
{
    return key_report(modifier, keycode) && key_report(0, 0);
}

/* ASCII via the US layout table; `extra` adds modifiers, e.g. GUI for Cmd+C. */
static bool tap_char(uint8_t extra, uint8_t c)
{
    if (c >= 128) {
        c = '?';
    }
    uint8_t keycode = s_ascii_to_hid[c][1];
    if (keycode == 0) {
        return true; /* unmapped control character: skip */
    }
    uint8_t modifier = extra | (s_ascii_to_hid[c][0] ? KEYBOARD_MODIFIER_LEFTSHIFT : 0);
    return tap_key(modifier, keycode);
}

static bool consumer_report(uint16_t usage)
{
    /* The report is one little-endian 16-bit usage; 0 means nothing pressed. */
    uint8_t report[2] = { usage & 0xFF, usage >> 8 };
    return wait_ready() && tud_hid_report(REPORT_ID_CONSUMER, report, sizeof(report));
}

static bool tap_consumer(uint16_t usage) { return consumer_report(usage) && consumer_report(0); }

/* Relative moves are int8 per report; split bigger ones. */
static bool mouse_move(uint8_t buttons, int dx, int dy, int8_t wheel, int8_t pan)
{
    do {
        int8_t sx = dx > 127 ? 127 : dx < -127 ? -127 : dx;
        int8_t sy = dy > 127 ? 127 : dy < -127 ? -127 : dy;
        if (!wait_ready() || !tud_hid_mouse_report(REPORT_ID_MOUSE, buttons, sx, sy, wheel, pan)) {
            return false;
        }
        dx -= sx;
        dy -= sy;
        wheel = pan = 0;
    } while (dx != 0 || dy != 0);
    return true;
}

static void handle_event(const hid_event_t *ev)
{
    switch (ev->type) {
    case EV_KEY: tap_key(ev->mods, ev->code); break;
    case EV_CHAR: tap_char(ev->mods, ev->code); break;
    case EV_MOUSE: mouse_move(ev->buttons, ev->dx, ev->dy, ev->wheel, ev->pan); break;
    case EV_CONSUMER: tap_consumer(ev->usage); break;
    case EV_RELEASE_ALL:
        /* e.g. the phone disconnected mid-drag: don't leave a button held down */
        key_report(0, 0);
        mouse_move(0, 0, 0, 0, 0);
        consumer_report(0);
        break;
    }
}

/* Text was thrown away: nothing is left for waiting keys to wait for. */
static void drop_text(void)
{
    xStreamBufferReset(s_queue);
    s_text_typed = __atomic_load_n(&s_text_queued, __ATOMIC_SEQ_CST);
}

static void hid_task(void *arg)
{
    hid_event_t ev = { 0 };
    uint8_t buf[CHARS_PER_TURN];

    for (;;) {
        ulTaskNotifyTake(pdTRUE, portMAX_DELAY);

        bool more;
        do {
            /* Pointer events first, so the mouse stays responsive while long
               text is being typed. */
            while (xQueueReceive(s_events, &ev, 0) == pdTRUE) {
                if (s_mounted) {
                    handle_event(&ev);
                }
            }

            /* Keys whose text has been typed. An empty text queue means that
               text was typed or dropped, so the key needn't wait. */
            while (xQueuePeek(s_keys, &ev, 0) == pdTRUE &&
                   (hid_order_key_due(s_text_typed, ev.mark) || xStreamBufferIsEmpty(s_queue))) {
                xQueueReceive(s_keys, &ev, 0);
                if (s_mounted) {
                    handle_event(&ev);
                }
            }

            /* A few characters, stopping where the next key was sent. */
            bool key_waiting = xQueuePeek(s_keys, &ev, 0) == pdTRUE;
            size_t want = hid_order_chars_now(s_text_typed, key_waiting, ev.mark, sizeof(buf));
            size_t n = want > 0 ? xStreamBufferReceive(s_queue, buf, want, 0) : 0;
            s_text_typed += (uint32_t)n;
            if (n > 0 && !s_mounted) {
                /* Don't save text up to type later into whatever window is focused then. */
                drop_text();
                ESP_LOGW(TAG, "not attached to a host, dropping queued text");
                n = 0;
            }
            for (size_t i = 0; i < n; i++) {
                uint8_t c = buf[i];
                if (c == '\r' || (c & 0xC0) == 0x80) {
                    continue; /* CRLF -> one Enter; UTF-8 continuation bytes: lead byte typed '?' */
                }
                if (!tap_char(0, c)) {
                    ESP_LOGW(TAG, "HID report failed, dropping rest of queue");
                    drop_text();
                    break;
                }
            }
            more = uxQueueMessagesWaiting(s_events) > 0 || uxQueueMessagesWaiting(s_keys) > 0 ||
                   !xStreamBufferIsEmpty(s_queue);
        } while (more);
    }
}

bool usb_keyboard_open_search(uint8_t host)
{
    switch (host) {
    case CB_HOST_MACOS: return usb_hid_key(KEYBOARD_MODIFIER_LEFTGUI, HID_KEY_SPACE);
    case CB_HOST_WINDOWS:
    case CB_HOST_LINUX: return usb_hid_key(KEYBOARD_MODIFIER_LEFTGUI, 0);
    default: return false;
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
    s_keys = xQueueCreate(EVENT_QUEUE_LEN, sizeof(hid_event_t));
    s_events = xQueueCreate(EVENT_QUEUE_LEN, sizeof(hid_event_t));
    assert(s_queue && s_keys && s_events);
    xTaskCreatePinnedToCore(hid_task, "hid", 4096, NULL, 5, &s_hid_task, TYPER_TASK_CORE);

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

    ESP_LOGI(TAG, "USB HID keyboard/mouse/media + CDC console ready");
}
