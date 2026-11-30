#pragma once

/* Wire-level constants shared by the BLE, pairing and app sides. See docs/protocol.md. */

/* ATT application error codes returned from characteristic writes. */
#define CB_ATT_ERR_NOT_PAIRED        0x80
#define CB_ATT_ERR_AUTH_FAILED       0x81
#define CB_ATT_ERR_REPLAY            0x82
#define CB_ATT_ERR_BAD_FORMAT        0x83
#define CB_ATT_ERR_USB_NOT_CONNECTED 0x84
#define CB_ATT_ERR_QUEUE_FULL        0x85
#define CB_ATT_ERR_PAIRING_NOT_OPEN  0x86
#define CB_ATT_ERR_PAIRING_SEQUENCE  0x87
#define CB_ATT_ERR_NEEDS_AGENT       0x88 /* content type can't be typed */
#define CB_ATT_ERR_TOO_LONG_TO_TYPE  0x89
#define CB_ATT_ERR_TOO_LARGE         0x8A
#define CB_ATT_ERR_TRANSFER_FAILED   0x8B /* missing/out-of-order chunks or unknown transfer */
#define CB_ATT_ERR_CLIP_EMPTY      0x8C /* computer clipboard empty, or nothing the app can take */
#define CB_ATT_ERR_BAD_SIGNATURE   0x8D /* firmware update not signed with the right key */
#define CB_ATT_ERR_DOWNGRADE       0x8E /* firmware update below the stored security version */
#define CB_ATT_ERR_UPDATE_SEQUENCE 0x8F /* no update in progress, or a block at the wrong offset */
#define CB_ATT_ERR_FLASH           0x90 /* writing the update to flash failed */

/* Pairing Status characteristic: [state][fingerprint 8][pairing id 8] */
typedef enum {
    CB_PAIR_UNPAIRED = 0,
    CB_PAIR_WINDOW_OPEN = 1,
    CB_PAIR_EXCHANGING = 2,
    CB_PAIR_AWAITING_CONFIRM = 3,
    CB_PAIR_PAIRED = 4,
} cb_pair_state_t;

#define CB_PAIR_STATUS_LEN 17

/* Key Exchange message types (first byte) */
#define CB_KX_DEVICE_KEY 0x00 /* read:  [0x00][dev_pub 32] */
#define CB_KX_APP_KEY    0x01 /* write: [0x01][app_pub 32]   read: [0x01][dev_pub 32][Cd 32] */
#define CB_KX_NONCE      0x02 /* write: [0x02][Na 16][host?] read: [0x02][Nd 16] */

/* Optional last byte of the nonce write (protocol 4): where the dongle shows the code. */
#define CB_HOST_UNKNOWN 0 /* type it into whatever has focus */
#define CB_HOST_MACOS   1 /* open Spotlight (Cmd+Space) and type it there */
#define CB_HOST_WINDOWS 2 /* open Start search (Windows key) and type it there */
#define CB_HOST_LINUX   3 /* open the desktop's search (Super) and type it there */
#define CB_HOST_MAX     3

#define CB_KX_MAX_LEN 65

/*
 * Clipboard Write frames, by first byte:
 *   0x02  a complete encrypted message (write with response)
 *   0xC0  chunk of a large transfer: [0xC0][id u16][offset u32][bytes] (write without response)
 */
#define CB_FRAME_MESSAGE    0x02
#define CB_FRAME_CHUNK      0xC0
#define CB_CHUNK_HEADER_LEN 7

/*
 * Transfer Control (0x0002). All integers big-endian.
 *   write  [0x01][id u16][total u32]  START
 *   write  [0x03][id u16]             END: reassemble, decrypt, deliver
 *   write  [0x04][id u16]             CANCEL
 *   write  [0x05]                     PING -> notify [0xAC][0x05]
 *   notify [0x81][id u16][status]     START result (0 or CB_ATT_ERR_*)
 *   notify [0x82][id u16][received u32]  progress
 *   notify [0x83][id u16][status]     END result
 *   notify [0x84][status][next u32]   firmware update reply (see CB_MIME_OTA)
 */
#define CB_CTRL_START      0x01
#define CB_CTRL_END        0x03
#define CB_CTRL_CANCEL     0x04
#define CB_CTRL_PING       0x05
#define CB_CTRL_STARTED    0x81
#define CB_CTRL_PROGRESS   0x82
#define CB_CTRL_RESULT     0x83
#define CB_CTRL_OTA_STATUS 0x84

/* Payload inside the encryption: [mime length][mime][data] */
#define CB_MIME_MAX 63

/*
 * Remote-control input: payload of content type CB_MIME_INPUT is a list of ops.
 * Always sent to USB HID, even while the desktop agent is running.
 *   [0x01][mods][keycode]                          KEY: tap a HID keycode
 *   [0x02][mods][ascii]                            CHAR: tap an ASCII key (+ extra mods)
 *   [0x03][buttons][dx i16][dy i16][wheel i8][pan i8]  MOUSE (BE)
 *   [0x04][len u16][utf8...]                       TEXT: type a string
 *   [0x05][usage u16]                              CONSUMER: tap a media key (BE, protocol 5+)
 *
 * Consumer usages (HID Consumer page 0x0C) fit in 10 bits; larger ones are rejected.
 * Common ones: play/pause 0xCD, next 0xB5, previous 0xB6, volume up 0xE9,
 * volume down 0xEA, mute 0xE2.
 */
#define CB_MIME_INPUT         "x-cb/input"
#define CB_OP_KEY             0x01
#define CB_OP_CHAR            0x02
#define CB_OP_MOUSE           0x03
#define CB_OP_TEXT            0x04
#define CB_OP_CONSUMER        0x05
#define CB_CONSUMER_USAGE_MAX 0x03FF

/*
 * Dongle name: payload of content type CB_MIME_NAME is the new BLE name, UTF-8,
 * 1..CB_NAME_MAX bytes, no control characters. Stored and advertised; needs no
 * computer. It arrives encrypted, so only the paired phone can rename the dongle.
 */
#define CB_MIME_NAME "x-cb/name"
#define CB_NAME_MAX  20

/*
 * Computer -> phone: content type CB_MIME_GET asks for the computer's clipboard; its
 * payload is a request id (CB_REQ_ID_LEN random bytes). Needs the desktop agent. The
 * reply is notified on Clipboard Read (0x0004):
 *   [0xD0][offset u32][bytes]    part of the encrypted reply (more follows)
 *   [0xD1][offset u32][bytes]    last part
 *   [0xDE][request id 8][error]  no reply (CB_ATT_ERR_*), not encrypted
 * The reply is one dongle -> app message (nonce prefix 2) whose plaintext is
 * [request id][mime length][mime][data].
 */
#define CB_MIME_GET "x-cb/get"
/*
 * CB_MIME_PING checks the agent is there: same request id payload and reply path as
 * CB_MIME_GET. The reply's content type is CB_MIME_PONG and its data the agent's
 * identity, e.g. "clipbridge-agent/0.2.0 macos/aarch64".
 */
#define CB_MIME_PING "x-cb/ping"
#define CB_MIME_PONG "x-cb/pong"
/*
 * CB_MIME_RUN asks the agent to run or read a command job (docs/app-commands.md): its
 * payload is [request id][request JSON], at most CB_RUN_REQ_MAX bytes of JSON. Same reply
 * path as CB_MIME_GET; the reply's content type is CB_MIME_RUNOUT, its data the agent's
 * reply JSON.
 */
#define CB_MIME_RUN        "x-cb/run"
#define CB_MIME_RUNOUT     "x-cb/runout"
#define CB_RUN_REQ_MAX     8192
#define CB_REQ_ID_LEN      8
#define CB_REPLY_MAX       (64 * 1024) /* clipboard bytes the dongle relays */
#define CB_READ_PART       0xD0
#define CB_READ_LAST       0xD1
#define CB_READ_ERROR      0xDE
#define CB_READ_HEADER_LEN 5

/*
 * Firmware update: payload of content type CB_MIME_OTA is one op (ota_core.h).
 * Each is answered with a Transfer Control notification [0x84][status][next offset u32].
 *   [0x01][manifest 80][signature 64]  BEGIN, or resume the same image where it stopped
 *   [0x02][offset u32][bytes]          DATA, in order
 *   [0x03]                             FINISH: check the hash, boot the new image
 *   [0x04]                             ABORT
 */
#define CB_MIME_OTA   "x-cb/ota"
#define CB_OTA_BEGIN  0x01
#define CB_OTA_DATA   0x02
#define CB_OTA_FINISH 0x03
#define CB_OTA_ABORT  0x04

/*
 * Version (0x0005, read, needs no pairing): [protocol][min app protocol][fw len][fw utf8].
 * Later fields are only ever appended, so readers ignore extra bytes. Firmware without
 * this characteristic counts as protocol 1. Bump CB_PROTOCOL_VERSION for any change
 * an older app can't handle, and CB_MIN_APP_PROTOCOL when this firmware stops
 * understanding older apps.
 *   1  session key from the two public keys only
 *   2  per-pairing session keys ("ClipBridge session v2")
 *   3  firmware updates over BLE (x-cb/ota)
 *   4  easier pairing: window opens by itself when unpaired, host byte on the nonce write
 *   5  media keys (CB_OP_CONSUMER input op)
 */
#define CB_PROTOCOL_VERSION   5
#define CB_MIN_APP_PROTOCOL   2
#define CB_FW_VERSION_MAX     31 /* esp_app_desc_t.version holds 31 chars + NUL */
#define CB_VERSION_HEADER_LEN 3
#define CB_VERSION_MAX_LEN    (CB_VERSION_HEADER_LEN + CB_FW_VERSION_MAX)
