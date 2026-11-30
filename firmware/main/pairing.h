#pragma once

#include <stddef.h>
#include <stdint.h>

#include "cb_protocol.h"

/*
 * Pairing and session state: device key pair, paired app key, session key and
 * replay counter (all in NVS), the BOOT-button pairing flow and the status LED.
 *
 *   not paired yet  -> pairing window is open by itself, no deadline (LED blinks)
 *   hold BOOT 2 s   -> pairing window opens for 60 s, to pair again (LED blinks)
 *   app exchanges keys and nonces over the Key Exchange characteristic
 *   code shown      -> LED solid; short-press BOOT to confirm (60 s)
 */

typedef struct {
    /* Pairing Status value changed. */
    void (*on_status)(const uint8_t status[CB_PAIR_STATUS_LEN]);
    /* Last accepted message counter changed. */
    void (*on_counter)(uint64_t counter);
    /* Show the 6-digit pairing code to the user; host is CB_HOST_*, from the app. */
    void (*show_code)(uint32_t code, uint8_t host);
} pairing_callbacks_t;

void pairing_init(const pairing_callbacks_t *cb);

void pairing_get_status(uint8_t out[CB_PAIR_STATUS_LEN]);
uint64_t pairing_counter(void);

/* Key Exchange characteristic. Write returns 0 or a CB_ATT_ERR_* code. */
size_t pairing_kx_read(uint8_t out[CB_KX_MAX_LEN]);
int pairing_kx_write(const uint8_t *data, size_t len);

/*
 * Encrypt a dongle -> app message. `out` must hold len + CBC_MSG_OVERHEAD bytes.
 * Returns 0 or a CB_ATT_ERR_* code.
 */
int pairing_encrypt(const uint8_t *plain, size_t len, uint8_t *out, size_t *out_len);

/*
 * Authenticate, replay-check and decrypt a Clipboard Write message.
 * `out` must hold len bytes. Returns 0 or a CB_ATT_ERR_* code.
 */
int pairing_decrypt(const uint8_t *msg, size_t len, uint8_t *out, size_t *out_len);
