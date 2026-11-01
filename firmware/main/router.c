#include "router.h"

#include <string.h>

int router_handle_input(const router_outputs_t *out, const uint8_t *p, size_t len)
{
    size_t i = 0;
    bool dropped = false;
    while (i < len) {
        uint8_t op = p[i];
        if (op == CB_OP_KEY && i + 3 <= len) {
            dropped |= !out->hid_key(p[i + 1], p[i + 2]);
            i += 3;
        } else if (op == CB_OP_CHAR && i + 3 <= len) {
            dropped |= !out->hid_char(p[i + 1], (char)p[i + 2]);
            i += 3;
        } else if (op == CB_OP_MOUSE && i + 8 <= len) {
            int16_t dx = (int16_t)(p[i + 2] << 8 | p[i + 3]);
            int16_t dy = (int16_t)(p[i + 4] << 8 | p[i + 5]);
            dropped |= !out->hid_mouse(p[i + 1], dx, dy, (int8_t)p[i + 6], (int8_t)p[i + 7]);
            i += 8;
        } else if (op == CB_OP_TEXT && i + 3 <= len) {
            size_t n = (size_t)(p[i + 1] << 8 | p[i + 2]);
            if (n > len - i - 3) {
                return CB_ATT_ERR_BAD_FORMAT;
            }
            dropped |= out->type_text(p + i + 3, n) < n;
            i += 3 + n;
        } else {
            return CB_ATT_ERR_BAD_FORMAT;
        }
    }
    return dropped ? CB_ATT_ERR_QUEUE_FULL : 0;
}

static int route(const router_outputs_t *out, const char *mime, const uint8_t *data, size_t len,
                 bool *via_agent)
{
    if (!out->usb_mounted()) {
        return CB_ATT_ERR_USB_NOT_CONNECTED;
    }
    if (strcmp(mime, CB_MIME_INPUT) == 0) {
        return router_handle_input(out, data, len);
    }
    *via_agent = out->agent_send(mime, data, len);
    if (*via_agent) {
        return 0;
    }
    if (strcmp(mime, "text/plain") != 0) {
        return CB_ATT_ERR_NEEDS_AGENT;
    }
    if (len > ROUTER_TYPE_LIMIT_BYTES) {
        return CB_ATT_ERR_TOO_LONG_TO_TYPE;
    }
    return out->type_text(data, len) < len ? CB_ATT_ERR_QUEUE_FULL : 0;
}

int router_deliver(const router_outputs_t *out, const uint8_t *payload, size_t len,
                   router_result_t *result)
{
    router_result_t local;
    router_result_t *r = result ? result : &local;
    memset(r, 0, sizeof(*r));

    size_t mime_len = len ? payload[0] : 0;
    if (mime_len == 0 || mime_len > CB_MIME_MAX || mime_len > len - 1) {
        return CB_ATT_ERR_BAD_FORMAT;
    }
    memcpy(r->mime, payload + 1, mime_len);
    r->mime[mime_len] = '\0';
    /* A NUL inside the type would make strcmp see a different type than the sender meant. */
    if (strlen(r->mime) != mime_len) {
        r->mime[0] = '\0';
        return CB_ATT_ERR_BAD_FORMAT;
    }
    r->data_len = len - 1 - mime_len;
    return route(out, r->mime, payload + 1 + mime_len, r->data_len, &r->via_agent);
}
