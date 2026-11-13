#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "mbedtls/sha256.h"

#include "cb_protocol.h"

/*
 * Firmware update state machine (docs/protocol.md#firmware-update), free of
 * FreeRTOS and ESP-IDF so it can be unit-tested on a host. ota.c wraps it with
 * the esp_ota_* partition writes, NVS and the reboot.
 *
 * The app sends the update as x-cb/ota messages over the encrypted session:
 * BEGIN with the signed header, DATA blocks in order, then FINISH. Nothing is
 * written to flash before the header's signature verifies against
 * ota_signing_pubkey, and nothing is booted unless the image matches the
 * signed SHA-256.
 */

/*
 * Bump when a release fixes a security bug: dongles then refuse images with a lower
 * number, so a signed but vulnerable old image can't be installed again.
 * tools/ota_sign.py reads it from here.
 */
#define CB_SECURITY_VERSION 1

#define OTA_PUBKEY_LEN   65 /* uncompressed P-256 point */
#define OTA_MANIFEST_LEN 80
#define OTA_SIG_LEN      64 /* ECDSA r || s */
#define OTA_HEADER_LEN   (OTA_MANIFEST_LEN + OTA_SIG_LEN)
#define OTA_VERSION_LEN  32
#define OTA_FORMAT       1

extern const uint8_t ota_signing_pubkey[OTA_PUBKEY_LEN];

typedef struct {
    uint32_t image_len;
    uint32_t security_version;
    uint8_t sha256[32];
    char version[OTA_VERSION_LEN + 1];
} ota_manifest_t;

/*
 * Checks a header (manifest || signature): format, then the signature against `pubkey`.
 * Returns 0, CB_ATT_ERR_BAD_FORMAT or CB_ATT_ERR_BAD_SIGNATURE.
 */
int ota_parse_header(const uint8_t *hdr, size_t len, const uint8_t pubkey[OTA_PUBKEY_LEN],
                     ota_manifest_t *out);

/* True if `sig` (r || s) is a valid ECDSA P-256 / SHA-256 signature of `msg` by `pubkey`. */
bool ota_verify_signature(const uint8_t pubkey[OTA_PUBKEY_LEN], const uint8_t *msg, size_t len,
                          const uint8_t sig[OTA_SIG_LEN]);

typedef struct {
    const uint8_t *pubkey;
    size_t max_image_len; /* size of the partition the update goes to */
    /* Lowest security version this dongle accepts. */
    uint32_t (*min_security_version)(void);
    /* Open the update partition for `len` bytes, written in order from 0. */
    bool (*begin)(size_t len);
    bool (*write)(const uint8_t *data, size_t len);
    /* Close the partition, check the image and make it the next boot. */
    bool (*finish)(void);
    /* Discard a partly written image. */
    void (*abort)(void);
    /* Send a Transfer Control notification. */
    void (*notify)(const uint8_t *data, size_t len);
} ota_env_t;

typedef struct {
    bool active;
    bool done; /* waiting for the reboot into the new image */
    uint8_t header[OTA_HEADER_LEN];
    ota_manifest_t manifest;
    size_t next; /* bytes written so far: where the next DATA block starts */
    mbedtls_sha256_context sha;
} ota_state_t;

/*
 * One decrypted x-cb/ota payload. Notifies [0x84][status][next offset u32] and
 * returns 0 or a CB_ATT_ERR_* code. On success FINISH leaves the state `done`;
 * the caller reboots.
 */
int ota_core_handle(ota_state_t *s, const ota_env_t *env, const uint8_t *msg, size_t len);

/* Abandon any update in progress. */
void ota_core_reset(ota_state_t *s, const ota_env_t *env);
