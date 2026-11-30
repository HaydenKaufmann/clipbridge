#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/*
 * USB composite device: HID keyboard + mouse + consumer control (interface 0,
 * report IDs 1/2/3) and
 * CDC ACM (interfaces 1-2).
 *
 * The CDC port carries the ESP log console. Opening it at 1200 baud reboots
 * the chip into the ROM bootloader so it can be reflashed without the BOOT button.
 *
 * Text is typed with a US keyboard layout. Non-ASCII characters become '?'.
 */

typedef void (*usb_keyboard_state_cb_t)(bool mounted);

/* Called when a terminal opens the CDC log port (DTR set). */
typedef void (*usb_console_open_cb_t)(void);

/* Bytes received on the CDC port. Runs in the TinyUSB task: must not block or log. */
typedef void (*usb_cdc_rx_cb_t)(const uint8_t *data, size_t len);

void usb_keyboard_init(usb_keyboard_state_cb_t on_state, usb_console_open_cb_t on_console_open,
                       usb_cdc_rx_cb_t on_cdc_rx);

bool usb_keyboard_mounted(void);

/*
 * Queue UTF-8 text for typing. Safe to call from any task; does not block.
 * Returns the number of bytes accepted (less than len if the queue is full).
 */
size_t usb_keyboard_type(const uint8_t *utf8, size_t len);

/*
 * Remote-control input. All queue to the HID task and return false if the
 * queue is full or no host is attached. Safe from any task.
 */

/* Press and release a HID keycode with modifiers (KEYBOARD_MODIFIER_*). */
bool usb_hid_key(uint8_t mods, uint8_t keycode);

/* Press and release the key for an ASCII character, plus extra modifiers (e.g. GUI + 'c'). */
bool usb_hid_char(uint8_t mods, char c);

/* Relative pointer move with button state (bit 0 left, 1 right, 2 middle) and scroll. */
bool usb_hid_mouse(uint8_t buttons, int16_t dx, int16_t dy, int8_t wheel, int8_t pan);

/* Press and release a consumer-control usage (HID page 0x0C), e.g. 0xCD play/pause. */
bool usb_hid_consumer(uint16_t usage);

/*
 * Open the computer's search box, for a host type from cb_protocol.h: Cmd+Space
 * (Spotlight) on CB_HOST_MACOS, a lone Windows/Super key tap on CB_HOST_WINDOWS and
 * CB_HOST_LINUX. Returns false for CB_HOST_UNKNOWN or if the key can't be queued.
 * The box takes a moment to open: wait before typing into it.
 */
bool usb_keyboard_open_search(uint8_t host);

/* Release all keys, mouse buttons and media keys. */
void usb_hid_release_all(void);
