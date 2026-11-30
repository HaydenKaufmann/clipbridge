#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/*
 * Line protocol to the desktop agent over the CDC port, which it shares with
 * the log console. Agent lines start with "#CB1 "; everything else is log
 * output the agent ignores. See docs/protocol.md.
 *
 *   agent -> dongle   #CB1 HELLO <agent version> [capabilities]   every 2 s while running
 *                     capabilities: "paircode" = it can show the pairing code
 *   dongle -> agent   #CB1 READY <firmware version>   reply to each HELLO
 *   dongle -> agent   #CB1 CLIP <id> <mime> <base64>  set the clipboard
 *   agent -> dongle   #CB1 ACK <id> | #CB1 NAK <id> <reason>
 *   dongle -> agent   #CB1 GET <request id hex>       send me your clipboard
 *   agent -> dongle   #CB1 CLIPBOARD <request id hex> <mime> <base64>
 *                   | #CB1 NONE <request id hex> <reason>   (empty, unsupported, too big)
 *   dongle -> agent   #CB1 PING <request id hex>      are you there?
 *   agent -> dongle   #CB1 PONG <request id hex> <agent identity>
 *   dongle -> agent   #CB1 PAIRCODE <6 digits>        show the pairing code
 *   dongle -> agent   #CB1 PAIRDONE                   pairing ended; close it
 *
 * The agent counts as present for 5 s after its last HELLO. CLIP lines can be
 * megabytes long (images); they're streamed, not buffered. CLIPBOARD replies are
 * at most CB_REPLY_MAX bytes before base64 and are buffered (in PSRAM).
 */

#include "cb_protocol.h"

typedef void (*agent_presence_cb_t)(bool present);

/*
 * The answer to agent_link_request_clip(): status 0 with the clipboard, or a
 * CB_ATT_ERR_* code (no reply in time, empty, too big). `data` is heap memory the
 * callback owns and must free (NULL when status != 0). Called on the agent task.
 */
typedef void (*agent_clip_reply_cb_t)(const uint8_t id[CB_REQ_ID_LEN], int status, const char *mime,
                                      uint8_t *data, size_t len);

void agent_link_init(agent_presence_cb_t on_presence, agent_clip_reply_cb_t on_reply);

/* Feed bytes received on the CDC port. Non-blocking; safe from the USB task. */
void agent_link_rx(const uint8_t *data, size_t len);

bool agent_link_present(void);

/*
 * Ask the agent to show the pairing code in a window. Returns false if no agent is
 * present or it's too old to show one, so the caller types the code instead.
 */
bool agent_link_show_pair_code(uint32_t code);

/* Tell the agent pairing ended (confirmed or timed out), so it closes the code window. */
void agent_link_pair_done(void);

/* Send clipboard content to the agent. Returns false if no agent is present. */
bool agent_link_send_clip(const char *mime, const uint8_t *data, size_t len);

/*
 * Ask the agent for its clipboard; the answer comes to the reply callback. A new
 * request replaces one still waiting. Returns false if no agent is present.
 */
bool agent_link_request_clip(const uint8_t id[CB_REQ_ID_LEN]);

/*
 * Ask the agent to answer; the answer comes to the reply callback with content type
 * CB_MIME_PONG. Shares the one pending request with agent_link_request_clip().
 * Returns false if no agent is present.
 */
bool agent_link_request_ping(const uint8_t id[CB_REQ_ID_LEN]);

/*
 * Pass a command request (JSON) to the agent:
 *   dongle -> agent   #CB1 RUN <request id hex> <base64 json>
 *   agent -> dongle   #CB1 RUNOUT <request id hex> <base64 reply json>
 * The answer comes to the reply callback with content type CB_MIME_RUNOUT. Shares the
 * one pending request with agent_link_request_clip(). Returns false if no agent is present.
 */
bool agent_link_request_run(const uint8_t id[CB_REQ_ID_LEN], const uint8_t *json, size_t len);
