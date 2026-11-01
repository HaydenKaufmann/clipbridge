#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/*
 * Line protocol to the desktop agent over the CDC port, which it shares with
 * the log console. Agent lines start with "#CB1 "; everything else is log
 * output the agent ignores. See docs/protocol.md.
 *
 *   agent -> dongle   #CB1 HELLO <agent version>      every 2 s while running
 *   dongle -> agent   #CB1 READY <firmware version>   reply to each HELLO
 *   dongle -> agent   #CB1 CLIP <id> <mime> <base64>  set the clipboard
 *   agent -> dongle   #CB1 ACK <id> | #CB1 NAK <id> <reason>
 *
 * The agent counts as present for 5 s after its last HELLO. CLIP lines can be
 * megabytes long (images); they're streamed, not buffered.
 */

typedef void (*agent_presence_cb_t)(bool present);

void agent_link_init(agent_presence_cb_t on_presence);

/* Feed bytes received on the CDC port. Non-blocking; safe from the USB task. */
void agent_link_rx(const uint8_t *data, size_t len);

bool agent_link_present(void);

/* Send clipboard content to the agent. Returns false if no agent is present. */
bool agent_link_send_clip(const char *mime, const uint8_t *data, size_t len);
