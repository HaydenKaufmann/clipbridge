#pragma once

#include <stddef.h>
#include <stdint.h>

/*
 * Shared helpers for the host tests: the protocol test vectors (read from
 * tools/test_vectors.json, the same file the app's tests and the firmware
 * self-test are checked against) and the app side of message encryption,
 * which the firmware itself never needs.
 */

typedef struct {
    uint8_t dev_priv[32], app_priv[32], dev_pub[32], app_pub[32], shared[32];
    uint8_t nd[16], na[16], commitment[32], session_key[32], pairing_id[8], app_fingerprint[8];
    uint32_t code;
    uint64_t counter;
    char mime[64];
    char content[64];
    uint8_t message[256];
    size_t message_len;
    uint64_t reply_counter;
    uint8_t reply_request_id[8];
    char reply_content[64];
    uint8_t reply_message[256];
    size_t reply_message_len;
    uint8_t ota_priv[32], ota_pub[65];
    uint8_t ota_image[128];
    size_t ota_image_len;
    uint8_t ota_file[512]; /* header || image, as tools/ota_sign.py writes it */
    size_t ota_file_len;
    uint32_t ota_security_version;
    char ota_version[33];
} vectors_t;

/* Loads tools/test_vectors.json once; fails the current test if it can't. */
const vectors_t *vectors(void);

/* Decodes hex into out; returns the number of bytes. */
size_t hex_decode(const char *hex, uint8_t *out, size_t max);

/* [mime length][mime][data]; returns the payload length. */
size_t encode_payload(const char *mime, const uint8_t *data, size_t len, uint8_t *out);

/*
 * App -> dongle message, as the app builds it: [0x02][counter BE] || GCM(payload) || tag.
 * `out` must hold len + 25 bytes. Returns the message length.
 */
size_t encrypt_message(const uint8_t key[32], uint64_t counter, const uint8_t *payload, size_t len,
                       uint8_t *out);
