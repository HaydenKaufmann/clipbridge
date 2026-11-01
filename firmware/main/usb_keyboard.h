#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/*
 * USB composite device: HID boot keyboard (interface 0) + CDC ACM (interfaces 1-2).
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
