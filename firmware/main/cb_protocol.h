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

/* Pairing Status characteristic: [state][fingerprint 8] */
typedef enum {
    CB_PAIR_UNPAIRED         = 0,
    CB_PAIR_WINDOW_OPEN      = 1,
    CB_PAIR_EXCHANGING       = 2,
    CB_PAIR_AWAITING_CONFIRM = 3,
    CB_PAIR_PAIRED           = 4,
} cb_pair_state_t;

#define CB_PAIR_STATUS_LEN 9

/* Key Exchange message types (first byte) */
#define CB_KX_DEVICE_KEY  0x00  /* read:  [0x00][dev_pub 32] */
#define CB_KX_APP_KEY     0x01  /* write: [0x01][app_pub 32]   read: [0x01][dev_pub 32][Cd 32] */
#define CB_KX_NONCE       0x02  /* write: [0x02][Na 16]        read: [0x02][Nd 16] */

#define CB_KX_MAX_LEN     65
