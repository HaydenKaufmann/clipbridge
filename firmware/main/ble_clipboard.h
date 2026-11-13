#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "cb_protocol.h"

/*
 * ClipBridge BLE GATT services. See docs/protocol.md.
 *
 * All UUIDs share the 128-bit base 7a1cXXXX-5e2b-4c6d-9f3a-1b2c3d4e5f60,
 * where XXXX is the short id from the requirements sheet:
 *
 *   0x1000  Clipboard Service
 *   0x0001  Clipboard Write   (write, write-no-rsp) - encrypted message or transfer chunk
 *   0x0002  Transfer Control  (write / notify) - opcodes, acks
 *   0x0003  Device Status     (read / notify)  - USB state, mode, error
 *   0x0004  Clipboard Read    (notify)         - the computer's clipboard, on request
 *   0x0005  Version           (read)           - protocol versions + firmware version
 *
 *   0x1001  Crypto Service
 *   0x0010  Key Exchange      (read / write)   - pairing messages
 *   0x0011  Session Nonce     (read / notify)  - last accepted counter
 *   0x0012  Pairing Status    (read / notify)  - state + paired app fingerprint
 */

#define CB_STATUS_PROTO_VERSION 1

typedef enum {
    CB_USB_DISCONNECTED = 0,
    CB_USB_CONNECTED = 1,
} cb_usb_state_t;

typedef enum {
    CB_MODE_HID = 0,
    CB_MODE_CDC = 1,
} cb_mode_t;

typedef enum {
    CB_ERR_NONE = 0,
    CB_ERR_USB_NOT_CONNECTED = 1, /* text arrived while no host was attached */
    CB_ERR_QUEUE_FULL = 2,        /* typing queue overflowed, text truncated */
    CB_ERR_NOT_PAIRED = 3,
    CB_ERR_AUTH_FAILED = 4, /* message failed decryption */
    CB_ERR_REPLAY = 5,      /* message counter not newer than the last one */
    CB_ERR_NEEDS_AGENT = 6, /* e.g. an image arrived but only typing is available */
    CB_ERR_TOO_LONG_TO_TYPE = 7,
    CB_ERR_TRANSFER_FAILED = 8,
    CB_ERR_UPDATE_FAILED = 9, /* a firmware update was rejected or couldn't be written */
} cb_error_t;

typedef struct {
    uint8_t version;
    uint8_t usb_state;
    uint8_t mode;
    uint8_t error;
} __attribute__((packed)) cb_status_t;

/*
 * All callbacks run in the NimBLE host task. Write callbacks return 0 to
 * accept or a CB_ATT_ERR_* code, which the app sees as a failed write.
 */
typedef struct {
    int (*on_clipboard)(const uint8_t *data, size_t len);
    void (*on_control)(const uint8_t *data, size_t len);
    size_t (*on_key_read)(uint8_t out[CB_KX_MAX_LEN]);
    int (*on_key_write)(const uint8_t *data, size_t len);
    void (*on_disconnect)(void);
} cb_ble_callbacks_t;

void ble_clipboard_init(const cb_ble_callbacks_t *callbacks);

/* Update the status characteristic and notify the subscribed central, if any. */
void ble_clipboard_set_status(const cb_status_t *status);

/* Send a notification on Transfer Control. No-op if nobody is subscribed. */
void ble_clipboard_notify_control(const uint8_t *data, size_t len);

/* Update Session Nonce / Pairing Status values and notify. */
void ble_clipboard_set_counter(uint64_t counter);
void ble_clipboard_set_pairing_status(const uint8_t status[CB_PAIR_STATUS_LEN]);

/* Sets the advertised name (<= CB_NAME_MAX bytes). Call before init for the initial name;
 * later calls take effect at once if advertising, else at the next advertisement. */
void ble_clipboard_set_name(const char *name);

/* The name being advertised. */
const char *ble_clipboard_name(void);

/* True once the BLE host is up and advertising has started (the boot self-check). */
bool ble_clipboard_ready(void);

/*
 * Notifies an encrypted reply on Clipboard Read, split into parts that fit the MTU
 * (cb_protocol.h). Blocks while the stack is short of buffers; returns false if the
 * phone disconnects or isn't subscribed.
 */
bool ble_clipboard_send_reply(const uint8_t *msg, size_t len);

/* Notifies that a clipboard request has no reply: [0xDE][request id][CB_ATT_ERR_*]. */
void ble_clipboard_send_reply_error(const uint8_t id[CB_REQ_ID_LEN], uint8_t err);
