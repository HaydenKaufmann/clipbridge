#include "pairing.h"

#include <string.h>

#include "driver/gpio.h"
#include "esp_log.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
#include "freertos/task.h"
#include "nvs.h"

#include "cb_crypto.h"

static const char *TAG = "pairing";

/* XIAO ESP32-S3: BOOT button on GPIO0 (active low), user LED on GPIO21 (active low). */
#define BUTTON_GPIO         GPIO_NUM_0
#define LED_GPIO            GPIO_NUM_21

#define POLL_MS             20
#define LONG_PRESS_MS       2000
#define SHORT_PRESS_MAX_MS  1000
#define WINDOW_MS           60000

#define NVS_NAMESPACE       "cbpair"
#define NVS_DEV_PRIV        "dev_priv"
#define NVS_PEER_PUB        "peer_pub"
#define NVS_COUNTER         "counter"   /* counter reservation, not the last value */

/*
 * The replay counter is persisted in blocks: flash only gets written when the
 * accepted counter passes the stored reservation, which then jumps ahead by
 * this much. After a reboot everything up to the reservation counts as used,
 * so old messages still can't be replayed. Keeps 60 Hz mouse input from
 * wearing out the flash.
 */
#define COUNTER_BLOCK       1000

typedef enum {
    PHASE_IDLE,
    PHASE_WINDOW,           /* waiting for the app's public key */
    PHASE_COMMITTED,        /* sent Cd, waiting for Na */
    PHASE_AWAITING_CONFIRM, /* code shown, waiting for a BOOT press */
} phase_t;

static SemaphoreHandle_t s_lock;
static pairing_callbacks_t s_cb;
static nvs_handle_t s_nvs;

/* Long-term state */
static uint8_t  s_dev_priv[CBC_KEY_LEN];
static uint8_t  s_dev_pub[CBC_KEY_LEN];
static bool     s_paired;
static uint8_t  s_peer_pub[CBC_KEY_LEN];
static uint8_t  s_session_key[CBC_KEY_LEN];
static uint64_t s_counter;   /* last accepted */
static uint64_t s_reserved;  /* persisted upper bound; s_counter <= s_reserved */

/* In-progress pairing */
static phase_t    s_phase = PHASE_IDLE;
static TickType_t s_deadline;
static uint8_t    s_pending_app_pub[CBC_KEY_LEN];
static uint8_t    s_nd[CBC_NONCE_LEN];
static uint8_t    s_commit[CBC_HASH_LEN];

/* ---------- Status ---------- */

/* Caller holds s_lock. */
static void build_status(uint8_t out[CB_PAIR_STATUS_LEN])
{
    switch (s_phase) {
    case PHASE_WINDOW:           out[0] = CB_PAIR_WINDOW_OPEN; break;
    case PHASE_COMMITTED:        out[0] = CB_PAIR_EXCHANGING; break;
    case PHASE_AWAITING_CONFIRM: out[0] = CB_PAIR_AWAITING_CONFIRM; break;
    default:                     out[0] = s_paired ? CB_PAIR_PAIRED : CB_PAIR_UNPAIRED; break;
    }
    if (s_paired) {
        cbc_fingerprint(s_peer_pub, out + 1);
    } else {
        memset(out + 1, 0, CBC_FINGERPRINT_LEN);
    }
}

void pairing_get_status(uint8_t out[CB_PAIR_STATUS_LEN])
{
    xSemaphoreTake(s_lock, portMAX_DELAY);
    build_status(out);
    xSemaphoreGive(s_lock);
}

uint64_t pairing_counter(void)
{
    xSemaphoreTake(s_lock, portMAX_DELAY);
    uint64_t c = s_counter;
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

/* ---------- Phase transitions (caller holds s_lock) ---------- */

static void set_phase(phase_t phase)
{
    s_phase = phase;
    s_deadline = xTaskGetTickCount() + pdMS_TO_TICKS(WINDOW_MS);
    if (phase == PHASE_IDLE) {
        memset(s_pending_app_pub, 0, sizeof(s_pending_app_pub));
        memset(s_nd, 0, sizeof(s_nd));
    }
}

static bool commit_pairing(void)
{
    uint8_t shared[CBC_KEY_LEN], key[CBC_KEY_LEN];
    if (cbc_x25519_shared(s_dev_priv, s_pending_app_pub, shared) != 0 ||
        cbc_session_key(shared, s_dev_pub, s_pending_app_pub, key) != 0) {
        ESP_LOGE(TAG, "key derivation failed");
        return false;
    }
    memset(shared, 0, sizeof(shared));

    nvs_set_blob(s_nvs, NVS_PEER_PUB, s_pending_app_pub, CBC_KEY_LEN);
    nvs_set_u64(s_nvs, NVS_COUNTER, 0);
    if (nvs_commit(s_nvs) != ESP_OK) {
        ESP_LOGE(TAG, "failed to save pairing");
        return false;
    }

    memcpy(s_peer_pub, s_pending_app_pub, CBC_KEY_LEN);
    memcpy(s_session_key, key, CBC_KEY_LEN);
    memset(key, 0, sizeof(key));
    s_counter = 0;
    s_reserved = 0;
    s_paired = true;
    return true;
}

/* ---------- Key Exchange characteristic ---------- */

size_t pairing_kx_read(uint8_t out[CB_KX_MAX_LEN])
{
    size_t len;
    xSemaphoreTake(s_lock, portMAX_DELAY);
    switch (s_phase) {
    case PHASE_COMMITTED:
        out[0] = CB_KX_APP_KEY;
        memcpy(out + 1, s_dev_pub, CBC_KEY_LEN);
        memcpy(out + 1 + CBC_KEY_LEN, s_commit, CBC_HASH_LEN);
        len = 1 + CBC_KEY_LEN + CBC_HASH_LEN;
        break;
    case PHASE_AWAITING_CONFIRM:
        out[0] = CB_KX_NONCE;
        memcpy(out + 1, s_nd, CBC_NONCE_LEN);
        len = 1 + CBC_NONCE_LEN;
        break;
    default:
        out[0] = CB_KX_DEVICE_KEY;
        memcpy(out + 1, s_dev_pub, CBC_KEY_LEN);
        len = 1 + CBC_KEY_LEN;
        break;
    }
    xSemaphoreGive(s_lock);
    return len;
}

int pairing_kx_write(const uint8_t *data, size_t len)
{
    int rc = 0;
    bool have_code = false;
    uint32_t code = 0;

    if (len < 1) {
        return CB_ATT_ERR_BAD_FORMAT;
    }

    xSemaphoreTake(s_lock, portMAX_DELAY);
    if (data[0] == CB_KX_APP_KEY && len == 1 + CBC_KEY_LEN) {
        /* Restarting from COMMITTED is allowed, e.g. after an app-side retry. */
        if (s_phase != PHASE_WINDOW && s_phase != PHASE_COMMITTED) {
            rc = CB_ATT_ERR_PAIRING_NOT_OPEN;
        } else {
            memcpy(s_pending_app_pub, data + 1, CBC_KEY_LEN);
            cbc_random(s_nd, CBC_NONCE_LEN);
            cbc_commitment(s_dev_pub, s_pending_app_pub, s_nd, s_commit);
            set_phase(PHASE_COMMITTED);
            ESP_LOGI(TAG, "app key received, commitment ready");
        }
    } else if (data[0] == CB_KX_NONCE && len == 1 + CBC_NONCE_LEN) {
        if (s_phase != PHASE_COMMITTED) {
            rc = CB_ATT_ERR_PAIRING_SEQUENCE;
        } else {
            code = cbc_pair_code(s_dev_pub, s_pending_app_pub, s_nd, data + 1);
            have_code = true;
            set_phase(PHASE_AWAITING_CONFIRM);
            ESP_LOGI(TAG, "pairing code %06lu; short-press BOOT to confirm", (unsigned long)code);
        }
    } else {
        rc = CB_ATT_ERR_BAD_FORMAT;
    }
    xSemaphoreGive(s_lock);

    if (rc == 0) {
        emit_status();
    }
    if (have_code && s_cb.show_code) {
        s_cb.show_code(code);
    }
    return rc;
}

/* ---------- Messages ---------- */

int pairing_decrypt(const uint8_t *msg, size_t len, uint8_t *out, size_t *out_len)
{
    int rc = 0;
    uint64_t counter = 0;

    xSemaphoreTake(s_lock, portMAX_DELAY);
    if (!s_paired) {
        rc = CB_ATT_ERR_NOT_PAIRED;
    } else if (cbc_message_counter(msg, len, &counter) != CBC_OK) {
        rc = CB_ATT_ERR_BAD_FORMAT;
    } else if (counter <= s_counter) {
        rc = CB_ATT_ERR_REPLAY;
    } else {
        switch (cbc_decrypt(s_session_key, msg, len, out, out_len, &counter)) {
        case CBC_OK:
            /* Only advance after authentication, so forged headers can't burn counters. */
            s_counter = counter;
            if (counter > s_reserved) {
                s_reserved = counter + COUNTER_BLOCK;
                nvs_set_u64(s_nvs, NVS_COUNTER, s_reserved);
                nvs_commit(s_nvs);
            }
            break;
        case CBC_ERR_AUTH:   rc = CB_ATT_ERR_AUTH_FAILED; break;
        case CBC_ERR_FORMAT: rc = CB_ATT_ERR_BAD_FORMAT; break;
        default:             rc = CB_ATT_ERR_BAD_FORMAT; break;
        }
    }
    xSemaphoreGive(s_lock);

    if (rc == 0 && s_cb.on_counter) {
        s_cb.on_counter(counter);
    }
    return rc;
}

/* ---------- Button, LED, timeouts ---------- */

static void set_led(bool on)
{
    gpio_set_level(LED_GPIO, on ? 0 : 1);
}

static void button_task(void *arg)
{
    TickType_t pressed_at = 0;
    bool was_down = false;
    bool long_fired = false;
    uint32_t tick = 0;

    for (;;) {
        vTaskDelay(pdMS_TO_TICKS(POLL_MS));
        tick++;

        bool down = gpio_get_level(BUTTON_GPIO) == 0;
        TickType_t now = xTaskGetTickCount();
        bool changed = false;

        xSemaphoreTake(s_lock, portMAX_DELAY);

        if (down && !was_down) {
            pressed_at = now;
            long_fired = false;
        } else if (down && !long_fired && now - pressed_at >= pdMS_TO_TICKS(LONG_PRESS_MS)) {
            long_fired = true;
            if (s_phase == PHASE_IDLE || s_phase == PHASE_WINDOW) {
                set_phase(PHASE_WINDOW);
                ESP_LOGI(TAG, "pairing window open for %d s", WINDOW_MS / 1000);
                changed = true;
            }
        } else if (!down && was_down && !long_fired &&
                   now - pressed_at <= pdMS_TO_TICKS(SHORT_PRESS_MAX_MS) &&
                   s_phase == PHASE_AWAITING_CONFIRM) {
            if (commit_pairing()) {
                ESP_LOGI(TAG, "paired");
            }
            set_phase(PHASE_IDLE);
            changed = true;
        }
        was_down = down;

        if (s_phase != PHASE_IDLE && (int32_t)(now - s_deadline) > 0) {
            ESP_LOGW(TAG, "pairing timed out");
            set_phase(PHASE_IDLE);
            changed = true;
        }

        /* LED: slow blink = window open, fast blink = exchanging, solid = confirm. */
        switch (s_phase) {
        case PHASE_WINDOW:           set_led((tick / 25) % 2); break;
        case PHASE_COMMITTED:        set_led((tick / 5) % 2); break;
        case PHASE_AWAITING_CONFIRM: set_led(true); break;
        default:                     set_led(false); break;
        }

        uint64_t counter = s_counter;
        xSemaphoreGive(s_lock);

        if (changed) {
            emit_status();
            if (s_cb.on_counter) {
                s_cb.on_counter(counter);
            }
        }
    }
}

/* ---------- Init ---------- */

static void load_or_create_device_key(void)
{
    size_t len = CBC_KEY_LEN;
    if (nvs_get_blob(s_nvs, NVS_DEV_PRIV, s_dev_priv, &len) == ESP_OK && len == CBC_KEY_LEN) {
        ESP_ERROR_CHECK(cbc_x25519_public(s_dev_priv, s_dev_pub) == 0 ? ESP_OK : ESP_FAIL);
        return;
    }
    ESP_LOGI(TAG, "generating device key pair");
    ESP_ERROR_CHECK(cbc_x25519_keygen(s_dev_priv, s_dev_pub) == 0 ? ESP_OK : ESP_FAIL);
    ESP_ERROR_CHECK(nvs_set_blob(s_nvs, NVS_DEV_PRIV, s_dev_priv, CBC_KEY_LEN));
    ESP_ERROR_CHECK(nvs_commit(s_nvs));
}

static void load_pairing(void)
{
    size_t len = CBC_KEY_LEN;
    if (nvs_get_blob(s_nvs, NVS_PEER_PUB, s_peer_pub, &len) != ESP_OK || len != CBC_KEY_LEN) {
        ESP_LOGI(TAG, "not paired; hold BOOT for 2 s to pair");
        return;
    }
    uint8_t shared[CBC_KEY_LEN];
    if (cbc_x25519_shared(s_dev_priv, s_peer_pub, shared) != 0 ||
        cbc_session_key(shared, s_dev_pub, s_peer_pub, s_session_key) != 0) {
        ESP_LOGE(TAG, "failed to derive session key");
        return;
    }
    memset(shared, 0, sizeof(shared));
    /* Treat the whole reserved block as used: some of it may have been accepted. */
    nvs_get_u64(s_nvs, NVS_COUNTER, &s_reserved);
    s_counter = s_reserved;
    s_paired = true;

    uint8_t fp[CBC_FINGERPRINT_LEN];
    cbc_fingerprint(s_peer_pub, fp);
    ESP_LOGI(TAG, "paired with app %02x%02x%02x%02x..., counter %llu",
             fp[0], fp[1], fp[2], fp[3], (unsigned long long)s_counter);
}

void pairing_init(const pairing_callbacks_t *cb)
{
    s_cb = *cb;
    s_lock = xSemaphoreCreateMutex();
    assert(s_lock);

    ESP_ERROR_CHECK(nvs_open(NVS_NAMESPACE, NVS_READWRITE, &s_nvs));
    load_or_create_device_key();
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
