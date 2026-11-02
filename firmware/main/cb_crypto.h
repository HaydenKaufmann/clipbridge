#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/*
 * Stateless crypto primitives for pairing and messages. See docs/protocol.md.
 * All functions return 0 on success.
 */

#define CBC_KEY_LEN         32
#define CBC_NONCE_LEN       16 /* pairing nonces Nd / Na */
#define CBC_HASH_LEN        32
#define CBC_FINGERPRINT_LEN 8
#define CBC_PAIRING_ID_LEN  8
#define CBC_TAG_LEN         16
#define CBC_HEADER_LEN      9 /* [version][counter u64 BE] */
#define CBC_MSG_OVERHEAD    (CBC_HEADER_LEN + CBC_TAG_LEN)

typedef enum {
    CBC_OK = 0,
    CBC_ERR_FORMAT,
    CBC_ERR_AUTH,
    CBC_ERR_INTERNAL,
} cbc_err_t;

void cbc_random(uint8_t *out, size_t len);

int cbc_x25519_keygen(uint8_t priv[CBC_KEY_LEN], uint8_t pub[CBC_KEY_LEN]);
int cbc_x25519_public(const uint8_t priv[CBC_KEY_LEN], uint8_t pub[CBC_KEY_LEN]);
int cbc_x25519_shared(const uint8_t priv[CBC_KEY_LEN], const uint8_t peer_pub[CBC_KEY_LEN],
                      uint8_t shared[CBC_KEY_LEN]);

void cbc_commitment(const uint8_t dev_pub[CBC_KEY_LEN], const uint8_t app_pub[CBC_KEY_LEN],
                    const uint8_t nd[CBC_NONCE_LEN], uint8_t out[CBC_HASH_LEN]);

uint32_t cbc_pair_code(const uint8_t dev_pub[CBC_KEY_LEN], const uint8_t app_pub[CBC_KEY_LEN],
                       const uint8_t nd[CBC_NONCE_LEN], const uint8_t na[CBC_NONCE_LEN]);

/*
 * Per-pairing session key: the pairing nonces make it fresh every time the same
 * two keys pair again, so a reset message counter never repeats a GCM nonce.
 */
int cbc_session_key(const uint8_t shared[CBC_KEY_LEN], const uint8_t dev_pub[CBC_KEY_LEN],
                    const uint8_t app_pub[CBC_KEY_LEN], const uint8_t nd[CBC_NONCE_LEN],
                    const uint8_t na[CBC_NONCE_LEN], uint8_t key[CBC_KEY_LEN]);

/* Public id of one pairing, shown in Pairing Status so the app can tell pairings apart. */
void cbc_pairing_id(const uint8_t nd[CBC_NONCE_LEN], const uint8_t na[CBC_NONCE_LEN],
                    uint8_t out[CBC_PAIRING_ID_LEN]);

void cbc_fingerprint(const uint8_t pub[CBC_KEY_LEN], uint8_t out[CBC_FINGERPRINT_LEN]);

/* Reads the counter from a message header without authenticating it. */
cbc_err_t cbc_message_counter(const uint8_t *msg, size_t len, uint64_t *counter);

/*
 * Authenticates and decrypts an app→dongle message. `out` must hold
 * len - CBC_MSG_OVERHEAD bytes. Replay checks are the caller's job.
 */
cbc_err_t cbc_decrypt(const uint8_t key[CBC_KEY_LEN], const uint8_t *msg, size_t len, uint8_t *out,
                      size_t *out_len, uint64_t *counter);

/*
 * Encrypts a dongle→app message (nonce prefix 2). `out` must hold len + CBC_MSG_OVERHEAD
 * bytes. The caller must never reuse a counter with the same key.
 */
cbc_err_t cbc_encrypt_to_app(const uint8_t key[CBC_KEY_LEN], uint64_t counter, const uint8_t *plain,
                             size_t len, uint8_t *out);

/* Checks every primitive against tools/test_vectors.json. */
bool cbc_selftest(void);
