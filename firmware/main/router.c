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
        } else if (op == CB_OP_CONSUMER && i + 3 <= len) {
            uint16_t usage = (uint16_t)(p[i + 1] << 8 | p[i + 2]);
            if (usage == 0 || usage > CB_CONSUMER_USAGE_MAX) {
                return CB_ATT_ERR_BAD_FORMAT;
            }
            dropped |= !out->hid_consumer(usage);
            i += 3;
        } else {
            return CB_ATT_ERR_BAD_FORMAT;
        }
    }
    return dropped ? CB_ATT_ERR_QUEUE_FULL : 0;
}

bool router_name_valid(const uint8_t *s, size_t len)
{
    if (len == 0 || len > CB_NAME_MAX) {
        return false;
    }
    size_t i = 0;
    while (i < len) {
        uint8_t c = s[i];
        size_t extra;
        if (c < 0x20 || c == 0x7F) {
            return false;
        } else if (c < 0x80) {
            extra = 0;
        } else if ((c & 0xE0) == 0xC0 && c >= 0xC2) {
            extra = 1;
        } else if ((c & 0xF0) == 0xE0) {
            extra = 2;
        } else if ((c & 0xF8) == 0xF0 && c <= 0xF4) {
            extra = 3;
        } else {
            return false;
        }
        if (extra > len - i - 1) {
            return false;
        }
        for (size_t k = 1; k <= extra; k++) {
            if ((s[i + k] & 0xC0) != 0x80) {
                return false;
            }
        }
        i += 1 + extra;
    }
    return true;
}

static int set_name(const router_outputs_t *out, const uint8_t *data, size_t len)
{
    if (!router_name_valid(data, len)) {
        return CB_ATT_ERR_BAD_FORMAT;
    }
    char name[CB_NAME_MAX + 1];
    memcpy(name, data, len);
    name[len] = '\0';
    out->set_name(name);
    return 0;
}

static int route(const router_outputs_t *out, const char *mime, const uint8_t *data, size_t len,
                 bool *via_agent)
{
    if (strcmp(mime, CB_MIME_NAME) == 0) {
        return set_name(out, data, len);
    }
    if (strcmp(mime, CB_MIME_OTA) == 0) {
        return out->ota(data, len);
    }
    if (!out->usb_mounted()) {
        return CB_ATT_ERR_USB_NOT_CONNECTED;
    }
    if (strcmp(mime, CB_MIME_INPUT) == 0) {
        return router_handle_input(out, data, len);
    }
    if (strcmp(mime, CB_MIME_RUN) == 0) {
        if (len <= CB_REQ_ID_LEN || len > CB_REQ_ID_LEN + CB_RUN_REQ_MAX) {
            return CB_ATT_ERR_BAD_FORMAT;
        }
        return out->request_run(data, data + CB_REQ_ID_LEN, len - CB_REQ_ID_LEN)
                   ? 0
                   : CB_ATT_ERR_NEEDS_AGENT;
    }
    if (strcmp(mime, CB_MIME_GET) == 0 || strcmp(mime, CB_MIME_PING) == 0) {
        if (len != CB_REQ_ID_LEN) {
            return CB_ATT_ERR_BAD_FORMAT;
        }
        bool asked =
            strcmp(mime, CB_MIME_GET) == 0 ? out->request_clipboard(data) : out->request_ping(data);
        return asked ? 0 : CB_ATT_ERR_NEEDS_AGENT;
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
