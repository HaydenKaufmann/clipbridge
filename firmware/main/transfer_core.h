#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "cb_protocol.h"

/*
 * Chunked-transfer state machine (docs/protocol.md#chunked-transfers), free of
 * FreeRTOS and ESP-IDF so it can be unit-tested and fuzzed on a host.
 * transfer.c wraps it with PSRAM allocation and a worker task.
 */

#define TRANSFER_MAX_BYTES      (4 * 1024 * 1024)
#define TRANSFER_PROGRESS_EVERY (16 * 1024)

typedef struct {
    bool active;
    uint16_t id;
    uint8_t *buf;
    size_t total;
    size_t received;
    size_t last_progress;
    bool broken; /* a chunk arrived out of order or past the end */
} transfer_state_t;

typedef struct {
    void *(*alloc)(size_t len); /* NULL on failure */
    void (*free)(void *buf);
    /* Send a Transfer Control notification. */
    void (*notify)(const uint8_t *data, size_t len);
    /* Hand a complete message to the deliverer, which takes ownership of `buf`
       and sends the RESULT notification. Returns false if it can't accept it. */
    bool (*submit)(uint16_t id, uint8_t *buf, size_t len);
} transfer_env_t;

/* Transfer Control writes with a START/END/CANCEL opcode; others are ignored. */
void transfer_core_on_control(transfer_state_t *t, const transfer_env_t *env, const uint8_t *data,
                              size_t len);

/* A CB_FRAME_CHUNK frame from Clipboard Write. */
void transfer_core_on_chunk(transfer_state_t *t, const transfer_env_t *env, const uint8_t *data,
                            size_t len);

/* Drop any transfer in progress (e.g. on disconnect). */
void transfer_core_reset(transfer_state_t *t, const transfer_env_t *env);
