#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "cb_protocol.h"

/*
 * Where decrypted content goes. Hardware-free so it can be unit-tested on a host
 * (firmware/host_test); the outputs are injected.
 *
 *   x-cb/name           -> renames the dongle (works without a computer)
 *   x-cb/ota            -> firmware update (works without a computer)
 *   x-cb/get            -> asks the agent for the computer's clipboard
 *   x-cb/ping           -> asks the agent to answer (is it running, which version)
 *   x-cb/run            -> a command request for the agent (docs/app-commands.md)
 *   x-cb/input          -> USB HID ops, always
 *   agent present       -> desktop agent (any content type)
 *   text/plain <= 8 KB  -> typed via USB HID
 *   anything else       -> CB_ATT_ERR_NEEDS_AGENT / CB_ATT_ERR_TOO_LONG_TO_TYPE
 */

/* Typing runs at ~500 characters/s; beyond this, use the agent. */
#define ROUTER_TYPE_LIMIT_BYTES 8000

typedef struct {
    bool (*usb_mounted)(void);
    /* Returns false if no agent is present. */
    bool (*agent_send)(const char *mime, const uint8_t *data, size_t len);
    /* Returns the number of bytes queued. */
    size_t (*type_text)(const uint8_t *utf8, size_t len);
    bool (*hid_key)(uint8_t mods, uint8_t keycode);
    bool (*hid_char)(uint8_t mods, char c);
    bool (*hid_mouse)(uint8_t buttons, int16_t dx, int16_t dy, int8_t wheel, int8_t pan);
    /* Press and release a consumer-control (media key) usage. */
    bool (*hid_consumer)(uint16_t usage);
    /* Stores and advertises a validated name (NUL-terminated, <= CB_NAME_MAX bytes). */
    void (*set_name)(const char *name);
    /* Asks the agent for its clipboard. Returns false if no agent is present. */
    bool (*request_clipboard)(const uint8_t id[CB_REQ_ID_LEN]);
    /* Asks the agent to answer a ping. Returns false if no agent is present. */
    bool (*request_ping)(const uint8_t id[CB_REQ_ID_LEN]);
    /* Asks the agent to handle a command request (JSON). Returns false if no agent is present. */
    bool (*request_run)(const uint8_t id[CB_REQ_ID_LEN], const uint8_t *json, size_t len);
    /* One firmware update op (ota_core.h). Returns 0 or a CB_ATT_ERR_* code. */
    int (*ota)(const uint8_t *msg, size_t len);
} router_outputs_t;

typedef struct {
    char mime[CB_MIME_MAX + 1]; /* "" if the payload couldn't be parsed */
    size_t data_len;
    bool via_agent;
} router_result_t;

/*
 * Parses a decrypted payload ([mime length][mime][data]) and routes it.
 * Returns 0 or a CB_ATT_ERR_* code. `result` may be NULL.
 */
int router_deliver(const router_outputs_t *out, const uint8_t *payload, size_t len,
                   router_result_t *result);

/* True if `name` is 1..CB_NAME_MAX bytes of well-formed UTF-8 with no control characters. */
bool router_name_valid(const uint8_t *name, size_t len);

/* Runs a list of remote-control ops (cb_protocol.h). Returns 0 or a CB_ATT_ERR_* code. */
int router_handle_input(const router_outputs_t *out, const uint8_t *ops, size_t len);
