#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "cb_crypto.h"
#include "cb_protocol.h"

/*
 * Pairing and session state machine (docs/protocol.md#pairing), free of
 * FreeRTOS, NVS and GPIO so it can be unit-tested and fuzzed on a host.
 * pairing.c wraps it with a lock, NVS storage, the BOOT button, the LED and a
 * polling task. Time is passed in as milliseconds; storage and randomness are
 * injected.
 */

#define PAIRING_LONG_PRESS_MS      2000
#define PAIRING_SHORT_PRESS_MAX_MS 1000
#define PAIRING_WINDOW_MS          60000

/*
 * The replay counter is persisted in blocks: storage is only written when the
 * accepted counter passes the stored reservation, which then jumps ahead by
 * this much. After a reboot everything up to the reservation counts as used,
 * so old messages still can't be replayed. Keeps 60 Hz mouse input from
 * wearing out the flash.
 */
#define PAIRING_COUNTER_BLOCK 1000

/*
 * Dongle -> app messages use their own counter, reserved the same way but strictly
 * before use: a counter must never repeat under the same key, and the key only
 * depends on the two long-term key pairs, so this counter never goes back to 0,
 * not even when the same phone pairs again.
 */
#define PAIRING_OUT_COUNTER_BLOCK 100

typedef enum {
    PAIRING_PHASE_IDLE,
    PAIRING_PHASE_WINDOW,           /* waiting for the app's public key */
    PAIRING_PHASE_COMMITTED,        /* sent Cd, waiting for Na */
    PAIRING_PHASE_AWAITING_CONFIRM, /* code shown, waiting for a BOOT press */
} pairing_phase_t;

typedef struct {
    /*
     * Persist a new pairing (the peer key and both nonces, which the session key
     * is derived from) and reset the counter reservation to 0. The reset is safe
     * only because every pairing has a fresh key.
     */
    bool (*save_pairing)(void *ctx, const uint8_t peer_pub[CBC_KEY_LEN],
                         const uint8_t nd[CBC_NONCE_LEN], const uint8_t na[CBC_NONCE_LEN]);
    bool (*save_reservation)(void *ctx, uint64_t reserved);
    /* Persist the dongle -> app counter reservation. */
    bool (*save_out_reservation)(void *ctx, uint64_t reserved);
    void (*random)(void *ctx, uint8_t *out, size_t len);
    void *ctx;
} pairing_store_t;

typedef struct {
    /* Long-term */
    uint8_t dev_priv[CBC_KEY_LEN];
    uint8_t dev_pub[CBC_KEY_LEN];
    bool paired;
    uint8_t peer_pub[CBC_KEY_LEN];
    uint8_t pairing_id[CBC_PAIRING_ID_LEN];
    uint8_t session_key[CBC_KEY_LEN];
    uint64_t counter;      /* last accepted */
    uint64_t reserved;     /* persisted upper bound; counter <= reserved */
    uint64_t out_counter;  /* last used for dongle -> app */
    uint64_t out_reserved; /* persisted; out_counter <= out_reserved */

    /* In-progress pairing */
    pairing_phase_t phase;
    uint32_t deadline_ms;
    uint8_t pending_app_pub[CBC_KEY_LEN];
    uint8_t nd[CBC_NONCE_LEN];
    uint8_t na[CBC_NONCE_LEN];
    uint8_t commit[CBC_HASH_LEN];

    /*
     * Config: while unpaired, keep the pairing window open by itself (no BOOT hold,
     * no deadline), so a new dongle pairs with one BOOT press. Off in a zeroed core.
     */
    bool open_when_unpaired;

    /* BOOT button edge tracking */
    bool btn_down;
    bool long_fired;
    uint32_t pressed_at_ms;
} pairing_core_t;

/* Set up with the device's private key; computes the public key. Returns false on crypto failure. */
bool pairing_core_init(pairing_core_t *p, const uint8_t dev_priv[CBC_KEY_LEN]);

/* Restore a stored pairing at boot. The whole reserved block counts as used. */
bool pairing_core_restore(pairing_core_t *p, const uint8_t peer_pub[CBC_KEY_LEN],
                          const uint8_t nd[CBC_NONCE_LEN], const uint8_t na[CBC_NONCE_LEN],
                          uint64_t reserved);

/* Restore the dongle -> app counter reservation at boot; the whole block counts as used. */
void pairing_core_restore_outbound(pairing_core_t *p, uint64_t out_reserved);

void pairing_core_status(const pairing_core_t *p, uint8_t out[CB_PAIR_STATUS_LEN]);

/* Key Exchange characteristic. */
size_t pairing_core_kx_read(const pairing_core_t *p, uint8_t out[CB_KX_MAX_LEN]);

/*
 * Returns 0 or a CB_ATT_ERR_* code. When the exchange produces the code to show
 * the user, sets *have_code and *code, and *host to the computer the app says the
 * dongle is in (CB_HOST_*, CB_HOST_UNKNOWN if it didn't say).
 */
int pairing_core_kx_write(pairing_core_t *p, const pairing_store_t *store, const uint8_t *data,
                          size_t len, uint32_t now_ms, bool *have_code, uint32_t *code,
                          uint8_t *host);

/*
 * Authenticate, replay-check and decrypt a message. `out` must hold len bytes.
 * Returns 0 or a CB_ATT_ERR_* code; on success *counter is the message's counter.
 */
int pairing_core_decrypt(pairing_core_t *p, const pairing_store_t *store, const uint8_t *msg,
                         size_t len, uint8_t *out, size_t *out_len, uint64_t *counter);

/*
 * Encrypt a dongle -> app message with the next outbound counter. `out` must hold
 * len + CBC_MSG_OVERHEAD bytes. Returns 0 or a CB_ATT_ERR_* code; refuses
 * (CB_ATT_ERR_TRANSFER_FAILED) if the counter can't be reserved in storage first.
 */
int pairing_core_encrypt(pairing_core_t *p, const pairing_store_t *store, const uint8_t *plain,
                         size_t len, uint8_t *out, size_t *out_len);

/*
 * Feed the BOOT button state (sampled periodically) and the time. Handles long
 * press (open window), short press (confirm), timeouts and, with
 * open_when_unpaired, opening the window by itself. Returns true if the
 * pairing status changed.
 */
bool pairing_core_tick(pairing_core_t *p, const pairing_store_t *store, bool button_down,
                       uint32_t now_ms);

/* LED pattern: slow blink = window open, fast blink = exchanging, solid = confirm. */
bool pairing_core_led(const pairing_core_t *p, uint32_t now_ms);
