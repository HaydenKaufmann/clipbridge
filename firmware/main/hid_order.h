#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/*
 * Keeps key presses in order with text the HID task is still typing.
 *
 * Typed text and key presses arrive on different queues: text in a stream
 * buffer, typed a few characters at a time; keys as events. Without care, a
 * key sent right after some text (a macro's ENTER after a STRING) is pressed
 * after only the first few characters.
 *
 * So both sides count text bytes: `queued` counts every byte accepted for
 * typing, `typed` every byte the HID task has taken out. A key is stamped with
 * `queued` when it arrives (its mark) and pressed once `typed` reaches it.
 * The counters are free-running uint32_t and may wrap.
 */

/* True when all the text queued before the key with this mark has been typed. */
bool hid_order_key_due(uint32_t typed, uint32_t mark);

/*
 * How many queued characters to take now: at most `max`, and none past the
 * place of the next waiting key (if `key_waiting`), so it's pressed exactly
 * where it was sent.
 */
size_t hid_order_chars_now(uint32_t typed, bool key_waiting, uint32_t key_mark, size_t max);
