#pragma once

#include <stddef.h>
#include <stdint.h>

#include "cb_protocol.h"

/*
 * Reassembly of large encrypted messages sent as chunks (docs/protocol.md).
 * The app sends START on Transfer Control, chunk frames on Clipboard Write,
 * then END. The whole ciphertext is buffered in PSRAM and handed to
 * `deliver` on a worker task, whose result goes back as a RESULT notification.
 */

/* The protocol logic lives in transfer_core.c (host-testable); this adds PSRAM and the worker. */

typedef struct {
    /* Send a Transfer Control notification. */
    void (*notify)(const uint8_t *data, size_t len);
    /* Decrypt and deliver a complete message; may modify it in place.
       Returns 0 or a CB_ATT_ERR_* code. Runs on the transfer worker task. */
    int (*deliver)(uint8_t *msg, size_t len);
} transfer_callbacks_t;

void transfer_init(const transfer_callbacks_t *cb);

/* Transfer Control writes with a START/END/CANCEL opcode. */
void transfer_on_control(const uint8_t *data, size_t len);

/* A CB_FRAME_CHUNK frame from Clipboard Write. */
void transfer_on_chunk(const uint8_t *data, size_t len);

/* Drop any transfer in progress (e.g. on disconnect). */
void transfer_reset(void);
