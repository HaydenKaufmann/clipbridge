#include "pairing_core.h"

#include <string.h>

#include "cb_log.h"

static const char *TAG = "pairing";

/* Wrap-safe "a is later than b" for millisecond timestamps. */
static bool after(uint32_t a, uint32_t b) { return (int32_t)(a - b) > 0; }

bool pairing_core_init(pairing_core_t *p, const uint8_t dev_priv[CBC_KEY_LEN])
{
    memset(p, 0, sizeof(*p));
    memcpy(p->dev_priv, dev_priv, CBC_KEY_LEN);
    return cbc_x25519_public(p->dev_priv, p->dev_pub) == 0;
}

static bool derive_session_key(const pairing_core_t *p, const uint8_t peer_pub[CBC_KEY_LEN],
                               const uint8_t nd[CBC_NONCE_LEN], const uint8_t na[CBC_NONCE_LEN],
                               uint8_t key[CBC_KEY_LEN])
{
    uint8_t shared[CBC_KEY_LEN];
    bool ok = cbc_x25519_shared(p->dev_priv, peer_pub, shared) == 0 &&
              cbc_session_key(shared, p->dev_pub, peer_pub, nd, na, key) == 0;
    memset(shared, 0, sizeof(shared));
    return ok;
}

bool pairing_core_restore(pairing_core_t *p, const uint8_t peer_pub[CBC_KEY_LEN],
                          const uint8_t nd[CBC_NONCE_LEN], const uint8_t na[CBC_NONCE_LEN],
                          uint64_t reserved)
{
    if (!derive_session_key(p, peer_pub, nd, na, p->session_key)) {
        return false;
    }
    memcpy(p->peer_pub, peer_pub, CBC_KEY_LEN);
    cbc_pairing_id(nd, na, p->pairing_id);
    /* Treat the whole reserved block as used: some of it may have been accepted. */
    p->reserved = reserved;
    p->counter = reserved;
    p->paired = true;
    return true;
}

void pairing_core_restore_outbound(pairing_core_t *p, uint64_t out_reserved)
{
    p->out_reserved = out_reserved;
    p->out_counter = out_reserved;
}

void pairing_core_status(const pairing_core_t *p, uint8_t out[CB_PAIR_STATUS_LEN])
{
    switch (p->phase) {
    case PAIRING_PHASE_WINDOW: out[0] = CB_PAIR_WINDOW_OPEN; break;
    case PAIRING_PHASE_COMMITTED: out[0] = CB_PAIR_EXCHANGING; break;
    case PAIRING_PHASE_AWAITING_CONFIRM: out[0] = CB_PAIR_AWAITING_CONFIRM; break;
    default: out[0] = p->paired ? CB_PAIR_PAIRED : CB_PAIR_UNPAIRED; break;
    }
    if (p->paired) {
        cbc_fingerprint(p->peer_pub, out + 1);
        memcpy(out + 1 + CBC_FINGERPRINT_LEN, p->pairing_id, CBC_PAIRING_ID_LEN);
    } else {
        memset(out + 1, 0, CBC_FINGERPRINT_LEN + CBC_PAIRING_ID_LEN);
    }
}

static void set_phase(pairing_core_t *p, pairing_phase_t phase, uint32_t now_ms)
{
    p->phase = phase;
    p->deadline_ms = now_ms + PAIRING_WINDOW_MS;
    if (phase == PAIRING_PHASE_IDLE) {
        memset(p->pending_app_pub, 0, sizeof(p->pending_app_pub));
        memset(p->nd, 0, sizeof(p->nd));
        memset(p->na, 0, sizeof(p->na));
        memset(p->commit, 0, sizeof(p->commit));
    }
}

static bool commit_pairing(pairing_core_t *p, const pairing_store_t *store)
{
    uint8_t key[CBC_KEY_LEN];
    if (!derive_session_key(p, p->pending_app_pub, p->nd, p->na, key)) {
        ESP_LOGE(TAG, "key derivation failed");
        return false;
    }
    if (!store->save_pairing(store->ctx, p->pending_app_pub, p->nd, p->na)) {
        ESP_LOGE(TAG, "failed to save pairing");
        memset(key, 0, sizeof(key));
        return false;
    }
    memcpy(p->peer_pub, p->pending_app_pub, CBC_KEY_LEN);
    cbc_pairing_id(p->nd, p->na, p->pairing_id);
    memcpy(p->session_key, key, CBC_KEY_LEN);
    memset(key, 0, sizeof(key));
    /* A new key, so counters start over without repeating a (key, nonce) pair. */
    p->counter = 0;
    p->reserved = 0;
    p->paired = true;
    return true;
}

size_t pairing_core_kx_read(const pairing_core_t *p, uint8_t out[CB_KX_MAX_LEN])
{
    switch (p->phase) {
    case PAIRING_PHASE_COMMITTED:
        out[0] = CB_KX_APP_KEY;
        memcpy(out + 1, p->dev_pub, CBC_KEY_LEN);
        memcpy(out + 1 + CBC_KEY_LEN, p->commit, CBC_HASH_LEN);
        return 1 + CBC_KEY_LEN + CBC_HASH_LEN;
    case PAIRING_PHASE_AWAITING_CONFIRM:
        out[0] = CB_KX_NONCE;
        memcpy(out + 1, p->nd, CBC_NONCE_LEN);
        return 1 + CBC_NONCE_LEN;
    default:
        out[0] = CB_KX_DEVICE_KEY;
        memcpy(out + 1, p->dev_pub, CBC_KEY_LEN);
        return 1 + CBC_KEY_LEN;
    }
}

int pairing_core_kx_write(pairing_core_t *p, const pairing_store_t *store, const uint8_t *data,
                          size_t len, uint32_t now_ms, bool *have_code, uint32_t *code,
                          uint8_t *host)
{
    *have_code = false;
    *host = CB_HOST_UNKNOWN;
    if (len < 1) {
        return CB_ATT_ERR_BAD_FORMAT;
    }
    if (data[0] == CB_KX_APP_KEY && len == 1 + CBC_KEY_LEN) {
        /*
         * Restarting from COMMITTED is allowed, e.g. after an app-side retry. Once a
         * code is shown only the same app key may restart (the phone retrying after
         * a dropped connection): anyone else could swap in their own exchange just
         * before the user presses BOOT. A restart with the same key binds nothing an
         * attacker can use, since the session key needs that app's private key.
         */
        bool same_app = p->phase == PAIRING_PHASE_AWAITING_CONFIRM &&
                        memcmp(p->pending_app_pub, data + 1, CBC_KEY_LEN) == 0;
        if (p->phase != PAIRING_PHASE_WINDOW && p->phase != PAIRING_PHASE_COMMITTED && !same_app) {
            return CB_ATT_ERR_PAIRING_NOT_OPEN;
        }
        memcpy(p->pending_app_pub, data + 1, CBC_KEY_LEN);
        store->random(store->ctx, p->nd, CBC_NONCE_LEN);
        cbc_commitment(p->dev_pub, p->pending_app_pub, p->nd, p->commit);
        set_phase(p, PAIRING_PHASE_COMMITTED, now_ms);
        ESP_LOGI(TAG, "app key received, commitment ready");
        return 0;
    }
    /* An optional last byte says what computer the dongle is in (CB_HOST_*), so it can
       show the code where it will be seen. Unauthenticated: it only picks where to type. */
    if (data[0] == CB_KX_NONCE && (len == 1 + CBC_NONCE_LEN || len == 2 + CBC_NONCE_LEN)) {
        if (p->phase != PAIRING_PHASE_COMMITTED) {
            return CB_ATT_ERR_PAIRING_SEQUENCE;
        }
        memcpy(p->na, data + 1, CBC_NONCE_LEN);
        *code = cbc_pair_code(p->dev_pub, p->pending_app_pub, p->nd, p->na);
        *have_code = true;
        if (len == 2 + CBC_NONCE_LEN && data[1 + CBC_NONCE_LEN] <= CB_HOST_MAX) {
            *host = data[1 + CBC_NONCE_LEN];
        }
        set_phase(p, PAIRING_PHASE_AWAITING_CONFIRM, now_ms);
        ESP_LOGI(TAG, "pairing code %06lu; short-press BOOT to confirm", (unsigned long)*code);
        return 0;
    }
    return CB_ATT_ERR_BAD_FORMAT;
}

int pairing_core_decrypt(pairing_core_t *p, const pairing_store_t *store, const uint8_t *msg,
                         size_t len, uint8_t *out, size_t *out_len, uint64_t *counter)
{
    *counter = 0;
    if (!p->paired) {
        return CB_ATT_ERR_NOT_PAIRED;
    }
    if (cbc_message_counter(msg, len, counter) != CBC_OK) {
        return CB_ATT_ERR_BAD_FORMAT;
    }
    if (*counter <= p->counter) {
        return CB_ATT_ERR_REPLAY;
    }
    switch (cbc_decrypt(p->session_key, msg, len, out, out_len, counter)) {
    case CBC_OK: break;
    case CBC_ERR_AUTH: return CB_ATT_ERR_AUTH_FAILED;
    default: return CB_ATT_ERR_BAD_FORMAT;
    }

    /* Only advance after authentication, so forged headers can't burn counters. */
    p->counter = *counter;
    if (*counter > p->reserved) {
        /* Saturate rather than wrap: a counter near 2^64 would otherwise reserve less than it used. */
        uint64_t next = *counter > UINT64_MAX - PAIRING_COUNTER_BLOCK
                            ? UINT64_MAX
                            : *counter + PAIRING_COUNTER_BLOCK;
        if (store->save_reservation(store->ctx, next)) {
            p->reserved = next;
        } else {
            ESP_LOGW(TAG, "couldn't persist counter reservation");
        }
    }
    return 0;
}

int pairing_core_encrypt(pairing_core_t *p, const pairing_store_t *store, const uint8_t *plain,
                         size_t len, uint8_t *out, size_t *out_len)
{
    if (!p->paired) {
        return CB_ATT_ERR_NOT_PAIRED;
    }
    if (p->out_counter == UINT64_MAX) {
        return CB_ATT_ERR_TRANSFER_FAILED;
    }
    uint64_t next = p->out_counter + 1;
    if (next > p->out_reserved) {
        uint64_t reserve = next > UINT64_MAX - PAIRING_OUT_COUNTER_BLOCK
                               ? UINT64_MAX
                               : next + PAIRING_OUT_COUNTER_BLOCK;
        /* Reserve before use: after a reboot the counter resumes past the reservation. */
        if (!store->save_out_reservation(store->ctx, reserve)) {
            ESP_LOGW(TAG, "couldn't persist outbound counter; not sending");
            return CB_ATT_ERR_TRANSFER_FAILED;
        }
        p->out_reserved = reserve;
    }
    if (cbc_encrypt_to_app(p->session_key, next, plain, len, out) != CBC_OK) {
        return CB_ATT_ERR_TRANSFER_FAILED;
    }
    p->out_counter = next;
    *out_len = len + CBC_MSG_OVERHEAD;
    return 0;
}

bool pairing_core_tick(pairing_core_t *p, const pairing_store_t *store, bool down, uint32_t now_ms)
{
    bool changed = false;

    if (down && !p->btn_down) {
        p->pressed_at_ms = now_ms;
        p->long_fired = false;
    } else if (down && !p->long_fired && now_ms - p->pressed_at_ms >= PAIRING_LONG_PRESS_MS) {
        p->long_fired = true;
        if (p->phase == PAIRING_PHASE_IDLE || p->phase == PAIRING_PHASE_WINDOW) {
            set_phase(p, PAIRING_PHASE_WINDOW, now_ms);
            ESP_LOGI(TAG, "pairing window open for %d s", PAIRING_WINDOW_MS / 1000);
            changed = true;
        }
    } else if (!down && p->btn_down && !p->long_fired &&
               now_ms - p->pressed_at_ms <= PAIRING_SHORT_PRESS_MAX_MS &&
               p->phase == PAIRING_PHASE_AWAITING_CONFIRM) {
        if (commit_pairing(p, store)) {
            ESP_LOGI(TAG, "paired");
        }
        set_phase(p, PAIRING_PHASE_IDLE, now_ms);
        changed = true;
    }
    p->btn_down = down;

    /* A dongle waiting for its first phone keeps its window open without a deadline. */
    bool open_ended = p->open_when_unpaired && !p->paired && p->phase == PAIRING_PHASE_WINDOW;
    if (p->phase != PAIRING_PHASE_IDLE && !open_ended && after(now_ms, p->deadline_ms)) {
        ESP_LOGW(TAG, "pairing timed out");
        set_phase(p, PAIRING_PHASE_IDLE, now_ms);
        changed = true;
    }
    if (p->open_when_unpaired && !p->paired && p->phase == PAIRING_PHASE_IDLE) {
        set_phase(p, PAIRING_PHASE_WINDOW, now_ms);
        ESP_LOGI(TAG, "not paired: pairing window open");
        changed = true;
    }
    return changed;
}

bool pairing_core_led(const pairing_core_t *p, uint32_t now_ms)
{
    switch (p->phase) {
    case PAIRING_PHASE_WINDOW: return (now_ms / 500) % 2;
    case PAIRING_PHASE_COMMITTED: return (now_ms / 100) % 2;
    case PAIRING_PHASE_AWAITING_CONFIRM: return true;
    default: return false;
    }
}
