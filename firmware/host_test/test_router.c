/* router.c: payload parsing, routing rules and remote-control input ops. */
#include <string.h>

#include "router.h"
#include "test_support.h"
#include "unity.h"

/* ---------- Fake outputs that record every call ---------- */

typedef struct {
    char kind; /* 'k' key, 'c' char, 'm' mouse, 'u' consumer usage */
    uint8_t a, b;
    int16_t dx, dy;
    int8_t wheel, pan;
    uint16_t usage;
} hid_call_t;

static struct {
    bool mounted;
    bool agent_present;
    bool hid_ok;
    size_t type_capacity; /* bytes the typing queue accepts per call */
    hid_call_t hid[64];
    int hid_n;
    char agent_mime[64];
    size_t agent_len;
    int agent_calls;
    uint8_t typed[ROUTER_TYPE_LIMIT_BYTES + 64];
    size_t typed_len;
    int type_calls;
    char name[CB_NAME_MAX + 1];
    int name_calls;
    uint8_t get_id[CB_REQ_ID_LEN];
    int get_calls;
    uint8_t ping_id[CB_REQ_ID_LEN];
    int ping_calls;
    uint8_t run_id[CB_REQ_ID_LEN];
    char run_json[64];
    size_t run_len;
    int run_calls;
    uint8_t ota_msg[8];
    size_t ota_len;
    int ota_calls;
} f;

static bool fake_mounted(void) { return f.mounted; }

static bool fake_agent(const char *mime, const uint8_t *data, size_t len)
{
    if (!f.agent_present) {
        return false;
    }
    f.agent_calls++;
    snprintf(f.agent_mime, sizeof(f.agent_mime), "%s", mime);
    f.agent_len = len;
    return true;
}

static size_t fake_type(const uint8_t *data, size_t len)
{
    f.type_calls++;
    size_t n = len < f.type_capacity ? len : f.type_capacity;
    memcpy(f.typed + f.typed_len, data, n);
    f.typed_len += n;
    return n;
}

static bool record(hid_call_t c)
{
    TEST_ASSERT_LESS_THAN_INT(64, f.hid_n);
    f.hid[f.hid_n++] = c;
    return f.hid_ok;
}

static bool fake_key(uint8_t mods, uint8_t code)
{
    return record((hid_call_t){ .kind = 'k', .a = mods, .b = code });
}
static bool fake_char(uint8_t mods, char c)
{
    return record((hid_call_t){ .kind = 'c', .a = mods, .b = (uint8_t)c });
}
static bool fake_mouse(uint8_t buttons, int16_t dx, int16_t dy, int8_t wheel, int8_t pan)
{
    return record(
        (hid_call_t){ .kind = 'm', .a = buttons, .dx = dx, .dy = dy, .wheel = wheel, .pan = pan });
}

static bool fake_consumer(uint16_t usage)
{
    return record((hid_call_t){ .kind = 'u', .usage = usage });
}

static void fake_set_name(const char *name)
{
    f.name_calls++;
    snprintf(f.name, sizeof(f.name), "%s", name);
}

static bool fake_request(const uint8_t id[CB_REQ_ID_LEN])
{
    if (!f.agent_present) {
        return false;
    }
    f.get_calls++;
    memcpy(f.get_id, id, CB_REQ_ID_LEN);
    return true;
}

static bool fake_ping(const uint8_t id[CB_REQ_ID_LEN])
{
    if (!f.agent_present) {
        return false;
    }
    f.ping_calls++;
    memcpy(f.ping_id, id, CB_REQ_ID_LEN);
    return true;
}

static bool fake_run(const uint8_t id[CB_REQ_ID_LEN], const uint8_t *json, size_t len)
{
    if (!f.agent_present) {
        return false;
    }
    f.run_calls++;
    memcpy(f.run_id, id, CB_REQ_ID_LEN);
    f.run_len = len;
    memcpy(f.run_json, json, len < sizeof(f.run_json) - 1 ? len : sizeof(f.run_json) - 1);
    return true;
}

static int fake_ota(const uint8_t *msg, size_t len)
{
    f.ota_calls++;
    f.ota_len = len;
    memcpy(f.ota_msg, msg, len < sizeof(f.ota_msg) ? len : sizeof(f.ota_msg));
    return CB_ATT_ERR_DOWNGRADE; /* whatever the update code says goes back to the app */
}

static const router_outputs_t out = {
    .usb_mounted = fake_mounted,
    .agent_send = fake_agent,
    .type_text = fake_type,
    .hid_key = fake_key,
    .hid_char = fake_char,
    .hid_mouse = fake_mouse,
    .hid_consumer = fake_consumer,
    .set_name = fake_set_name,
    .request_clipboard = fake_request,
    .request_ping = fake_ping,
    .request_run = fake_run,
    .ota = fake_ota,
};

void setUp(void)
{
    memset(&f, 0, sizeof(f));
    f.mounted = true;
    f.hid_ok = true;
    f.type_capacity = sizeof(f.typed);
}
void tearDown(void) {}

static int deliver(const char *mime, const void *data, size_t len, router_result_t *r)
{
    static uint8_t payload[ROUTER_TYPE_LIMIT_BYTES + CB_RUN_REQ_MAX + 128];
    size_t plen = encode_payload(mime, data, len, payload);
    return router_deliver(&out, payload, plen, r);
}

/* ---------- Payload parsing ---------- */

static void test_rejects_malformed_payloads(void)
{
    uint8_t empty[1] = { 0 };
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT, router_deliver(&out, empty, 0, NULL));

    uint8_t zero_mime[] = { 0, 'x' };
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT, router_deliver(&out, zero_mime, 2, NULL));

    uint8_t too_long[1 + 64];
    too_long[0] = 64; /* CB_MIME_MAX is 63 */
    memset(too_long + 1, 'a', 64);
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT, router_deliver(&out, too_long, 65, NULL));

    uint8_t short_mime[] = { 10, 't', 'e', 'x', 't' }; /* claims 10, has 4 */
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT,
                          router_deliver(&out, short_mime, sizeof(short_mime), NULL));
    TEST_ASSERT_EQUAL_INT(0, f.type_calls + f.agent_calls + f.hid_n);
}

static void test_rejects_nul_inside_content_type(void)
{
    /* "text/plain\0x" must not be treated as text/plain. */
    uint8_t p[] = { 12, 't', 'e', 'x', 't', '/', 'p', 'l', 'a', 'i', 'n', 0, 'x', 'h', 'i' };
    router_result_t r;
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT, router_deliver(&out, p, sizeof(p), &r));
    TEST_ASSERT_EQUAL_STRING("", r.mime);
    TEST_ASSERT_EQUAL_INT(0, f.type_calls);
}

static void test_longest_content_type_is_accepted(void)
{
    char mime[64];
    memset(mime, 'a', 63);
    mime[63] = '\0';
    f.agent_present = true;
    router_result_t r;
    TEST_ASSERT_EQUAL_INT(0, deliver(mime, "x", 1, &r));
    TEST_ASSERT_EQUAL_STRING(mime, f.agent_mime);
    TEST_ASSERT_EQUAL_size_t(1, r.data_len);
}

/* ---------- Routing rules ---------- */

static void test_no_usb_host_rejects_everything(void)
{
    f.mounted = false;
    f.agent_present = true;
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_USB_NOT_CONNECTED, deliver("text/plain", "hi", 2, NULL));
    uint8_t ops[] = { CB_OP_KEY, 0, 0x28 };
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_USB_NOT_CONNECTED,
                          deliver(CB_MIME_INPUT, ops, sizeof(ops), NULL));
    TEST_ASSERT_EQUAL_INT(0, f.type_calls + f.agent_calls + f.hid_n);
}

static void test_text_goes_to_agent_when_present(void)
{
    f.agent_present = true;
    router_result_t r;
    TEST_ASSERT_EQUAL_INT(0, deliver("text/plain", "hello", 5, &r));
    TEST_ASSERT_TRUE(r.via_agent);
    TEST_ASSERT_EQUAL_STRING("text/plain", f.agent_mime);
    TEST_ASSERT_EQUAL_size_t(5, f.agent_len);
    TEST_ASSERT_EQUAL_INT(0, f.type_calls);
}

static void test_text_is_typed_without_agent(void)
{
    router_result_t r;
    TEST_ASSERT_EQUAL_INT(0, deliver("text/plain", "hello", 5, &r));
    TEST_ASSERT_FALSE(r.via_agent);
    TEST_ASSERT_EQUAL_size_t(5, f.typed_len);
    TEST_ASSERT_EQUAL_MEMORY("hello", f.typed, 5);
}

static void test_typing_limit_boundary(void)
{
    static uint8_t text[ROUTER_TYPE_LIMIT_BYTES + 1];
    memset(text, 'a', sizeof(text));
    TEST_ASSERT_EQUAL_INT(0, deliver("text/plain", text, ROUTER_TYPE_LIMIT_BYTES, NULL));
    TEST_ASSERT_EQUAL_size_t(ROUTER_TYPE_LIMIT_BYTES, f.typed_len);

    setUp();
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_TOO_LONG_TO_TYPE,
                          deliver("text/plain", text, ROUTER_TYPE_LIMIT_BYTES + 1, NULL));
    TEST_ASSERT_EQUAL_INT(0, f.type_calls);
}

static void test_long_text_is_fine_with_agent(void)
{
    static uint8_t text[ROUTER_TYPE_LIMIT_BYTES + 1];
    memset(text, 'a', sizeof(text));
    f.agent_present = true;
    TEST_ASSERT_EQUAL_INT(0, deliver("text/plain", text, sizeof(text), NULL));
    TEST_ASSERT_EQUAL_size_t(sizeof(text), f.agent_len);
}

static void test_images_need_the_agent(void)
{
    uint8_t png[] = { 0x89, 'P', 'N', 'G' };
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_NEEDS_AGENT, deliver("image/png", png, sizeof(png), NULL));
    f.agent_present = true;
    TEST_ASSERT_EQUAL_INT(0, deliver("image/png", png, sizeof(png), NULL));
    TEST_ASSERT_EQUAL_STRING("image/png", f.agent_mime);
}

static void test_full_typing_queue_is_reported(void)
{
    f.type_capacity = 3;
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_QUEUE_FULL, deliver("text/plain", "hello", 5, NULL));
}

static void test_input_never_goes_to_the_agent(void)
{
    f.agent_present = true;
    uint8_t ops[] = { CB_OP_KEY, 0, 0x28 };
    TEST_ASSERT_EQUAL_INT(0, deliver(CB_MIME_INPUT, ops, sizeof(ops), NULL));
    TEST_ASSERT_EQUAL_INT(0, f.agent_calls);
    TEST_ASSERT_EQUAL_INT(1, f.hid_n);
}

/* ---------- Input ops ---------- */

static void test_parses_every_op(void)
{
    uint8_t ops[] = {
        CB_OP_KEY,   0x08, 0x28, /* Cmd+Enter */
        CB_OP_CHAR,  0x08, 'c',  /* Cmd+C */
        CB_OP_MOUSE, 0x01, 0xFF, 0xFE, 0x01,
        0x2C,        0xFF, 0x02, /* left, dx -2, dy 300, wheel -1, pan 2 */
        CB_OP_TEXT,  0x00, 0x02, 'h',  'i',
    };
    TEST_ASSERT_EQUAL_INT(0, router_handle_input(&out, ops, sizeof(ops)));
    TEST_ASSERT_EQUAL_INT(3, f.hid_n);
    TEST_ASSERT_EQUAL_CHAR('k', f.hid[0].kind);
    TEST_ASSERT_EQUAL_HEX8(0x08, f.hid[0].a);
    TEST_ASSERT_EQUAL_HEX8(0x28, f.hid[0].b);
    TEST_ASSERT_EQUAL_CHAR('c', f.hid[1].kind);
    TEST_ASSERT_EQUAL_HEX8('c', f.hid[1].b);
    TEST_ASSERT_EQUAL_CHAR('m', f.hid[2].kind);
    TEST_ASSERT_EQUAL_HEX8(0x01, f.hid[2].a);
    TEST_ASSERT_EQUAL_INT16(-2, f.hid[2].dx);
    TEST_ASSERT_EQUAL_INT16(300, f.hid[2].dy);
    TEST_ASSERT_EQUAL_INT8(-1, f.hid[2].wheel);
    TEST_ASSERT_EQUAL_INT8(2, f.hid[2].pan);
    TEST_ASSERT_EQUAL_size_t(2, f.typed_len);
    TEST_ASSERT_EQUAL_MEMORY("hi", f.typed, 2);
}

static void test_mouse_extremes(void)
{
    uint8_t ops[] = { CB_OP_MOUSE, 0x07, 0x80, 0x00, 0x7F, 0xFF, 0x80, 0x7F };
    TEST_ASSERT_EQUAL_INT(0, router_handle_input(&out, ops, sizeof(ops)));
    TEST_ASSERT_EQUAL_INT16(-32768, f.hid[0].dx);
    TEST_ASSERT_EQUAL_INT16(32767, f.hid[0].dy);
    TEST_ASSERT_EQUAL_INT8(-128, f.hid[0].wheel);
    TEST_ASSERT_EQUAL_INT8(127, f.hid[0].pan);
}

static void test_empty_op_list_is_a_no_op(void)
{
    TEST_ASSERT_EQUAL_INT(0, router_handle_input(&out, NULL, 0));
    TEST_ASSERT_EQUAL_INT(0, f.hid_n);
}

static void test_truncated_ops_are_rejected(void)
{
    uint8_t key[] = { CB_OP_KEY, 0 };
    uint8_t chr[] = { CB_OP_CHAR, 0 };
    uint8_t mouse[] = { CB_OP_MOUSE, 0, 0, 0, 0, 0, 0 };
    uint8_t text_hdr[] = { CB_OP_TEXT, 0 };
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT, router_handle_input(&out, key, sizeof(key)));
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT, router_handle_input(&out, chr, sizeof(chr)));
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT, router_handle_input(&out, mouse, sizeof(mouse)));
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT,
                          router_handle_input(&out, text_hdr, sizeof(text_hdr)));
    TEST_ASSERT_EQUAL_INT(0, f.hid_n);
}

static void test_text_length_past_end_is_rejected(void)
{
    uint8_t ops[] = { CB_OP_TEXT, 0x00, 0x05, 'h', 'i' }; /* claims 5, has 2 */
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT, router_handle_input(&out, ops, sizeof(ops)));
    TEST_ASSERT_EQUAL_INT(0, f.type_calls);

    uint8_t huge[] = { CB_OP_TEXT, 0xFF, 0xFF, 'x' };
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT, router_handle_input(&out, huge, sizeof(huge)));
}

static void test_empty_text_op_is_fine(void)
{
    uint8_t ops[] = { CB_OP_TEXT, 0x00, 0x00 };
    TEST_ASSERT_EQUAL_INT(0, router_handle_input(&out, ops, sizeof(ops)));
}

static void test_unknown_op_stops_processing(void)
{
    /* Ops before the bad one have already run; the batch reports the error. */
    uint8_t ops[] = { CB_OP_KEY, 0, 0x28, 0x99, CB_OP_KEY, 0, 0x29 };
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT, router_handle_input(&out, ops, sizeof(ops)));
    TEST_ASSERT_EQUAL_INT(1, f.hid_n);
}

static void test_dropped_events_are_reported_but_rest_still_run(void)
{
    f.hid_ok = false;
    uint8_t ops[] = { CB_OP_KEY, 0, 0x28, CB_OP_KEY, 0, 0x29 };
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_QUEUE_FULL, router_handle_input(&out, ops, sizeof(ops)));
    TEST_ASSERT_EQUAL_INT(2, f.hid_n);
}

static void test_consumer_op_taps_a_media_key(void)
{
    uint8_t ops[] = { CB_OP_CONSUMER, 0x00, 0xCD, CB_OP_KEY, 0, 0x28, CB_OP_CONSUMER, 0x03, 0xFF };
    TEST_ASSERT_EQUAL_INT(0, router_handle_input(&out, ops, sizeof(ops)));
    TEST_ASSERT_EQUAL_INT(3, f.hid_n);
    TEST_ASSERT_EQUAL_CHAR('u', f.hid[0].kind);
    TEST_ASSERT_EQUAL_HEX16(0x00CD, f.hid[0].usage);
    TEST_ASSERT_EQUAL_CHAR('k', f.hid[1].kind);
    TEST_ASSERT_EQUAL_HEX16(CB_CONSUMER_USAGE_MAX, f.hid[2].usage);
}

static void test_consumer_op_rejects_bad_usages(void)
{
    uint8_t zero[] = { CB_OP_CONSUMER, 0x00, 0x00 };
    uint8_t big[] = { CB_OP_CONSUMER, 0x04, 0x00 };
    uint8_t truncated[] = { CB_OP_CONSUMER, 0x00 };
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT, router_handle_input(&out, zero, sizeof(zero)));
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT, router_handle_input(&out, big, sizeof(big)));
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT,
                          router_handle_input(&out, truncated, sizeof(truncated)));
    TEST_ASSERT_EQUAL_INT(0, f.hid_n);
}

static void test_consumer_op_reports_a_full_queue(void)
{
    f.hid_ok = false;
    uint8_t ops[] = { CB_OP_CONSUMER, 0x00, 0xE9 };
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_QUEUE_FULL, router_handle_input(&out, ops, sizeof(ops)));
}

/* ---------- Dongle name ---------- */

static void test_name_is_set_even_without_a_computer(void)
{
    f.mounted = false;
    f.agent_present = true;
    TEST_ASSERT_EQUAL_INT(0, deliver(CB_MIME_NAME, "Work Mac", 8, NULL));
    TEST_ASSERT_EQUAL_STRING("Work Mac", f.name);
    TEST_ASSERT_EQUAL_INT(0, f.agent_calls + f.type_calls + f.hid_n);
}

static void test_update_goes_to_ota_even_without_a_computer(void)
{
    f.mounted = false;
    f.agent_present = true;
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_DOWNGRADE, deliver(CB_MIME_OTA, "\x03", 1, NULL));
    TEST_ASSERT_EQUAL_INT(1, f.ota_calls);
    TEST_ASSERT_EQUAL_size_t(1, f.ota_len);
    TEST_ASSERT_EQUAL_HEX8(CB_OTA_FINISH, f.ota_msg[0]);
    TEST_ASSERT_EQUAL_INT(0, f.agent_calls + f.type_calls + f.hid_n);
}

static void test_name_accepts_utf8_up_to_the_limit(void)
{
    /* "Café ☕" is 9 bytes; 20 ASCII bytes is the most allowed. */
    TEST_ASSERT_EQUAL_INT(0, deliver(CB_MIME_NAME, "Caf\xC3\xA9 \xE2\x98\x95", 9, NULL));
    TEST_ASSERT_EQUAL_STRING("Caf\xC3\xA9 \xE2\x98\x95", f.name);
    TEST_ASSERT_EQUAL_INT(0, deliver(CB_MIME_NAME, "abcdefghijklmnopqrst", 20, NULL));
    TEST_ASSERT_EQUAL_INT(2, f.name_calls);
}

static void test_bad_names_are_rejected(void)
{
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT, deliver(CB_MIME_NAME, "", 0, NULL));
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT,
                          deliver(CB_MIME_NAME, "abcdefghijklmnopqrstu", 21, NULL));
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT, deliver(CB_MIME_NAME, "a\nb", 3, NULL));
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT, deliver(CB_MIME_NAME, "a\0b", 3, NULL));
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT, deliver(CB_MIME_NAME, "a\x7F", 2, NULL));
    /* Malformed UTF-8: lone continuation, truncated sequence, overlong, beyond U+10FFFF. */
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT, deliver(CB_MIME_NAME, "\x80", 1, NULL));
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT, deliver(CB_MIME_NAME, "ab\xE2\x98", 4, NULL));
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT, deliver(CB_MIME_NAME, "\xC0\xAF", 2, NULL));
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT,
                          deliver(CB_MIME_NAME, "\xF5\x80\x80\x80", 4, NULL));
    TEST_ASSERT_EQUAL_INT(0, f.name_calls);
}

/* ---------- Computer -> phone ---------- */

static void test_get_asks_the_agent_with_the_request_id(void)
{
    f.agent_present = true;
    const uint8_t id[CB_REQ_ID_LEN] = { 1, 2, 3, 4, 5, 6, 7, 8 };
    TEST_ASSERT_EQUAL_INT(0, deliver(CB_MIME_GET, id, sizeof(id), NULL));
    TEST_ASSERT_EQUAL_INT(1, f.get_calls);
    TEST_ASSERT_EQUAL_HEX8_ARRAY(id, f.get_id, CB_REQ_ID_LEN);
    TEST_ASSERT_EQUAL_INT(0, f.agent_calls + f.type_calls); /* not forwarded as a clip */
}

static void test_get_needs_the_agent(void)
{
    const uint8_t id[CB_REQ_ID_LEN] = { 0 };
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_NEEDS_AGENT, deliver(CB_MIME_GET, id, sizeof(id), NULL));
    f.mounted = false;
    f.agent_present = true;
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_USB_NOT_CONNECTED, deliver(CB_MIME_GET, id, sizeof(id), NULL));
}

static void test_get_needs_an_eight_byte_id(void)
{
    f.agent_present = true;
    const uint8_t id[CB_REQ_ID_LEN + 1] = { 0 };
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT, deliver(CB_MIME_GET, id, 7, NULL));
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT, deliver(CB_MIME_GET, id, 9, NULL));
    TEST_ASSERT_EQUAL_INT(0, f.get_calls);
}

static void test_ping_asks_the_agent_and_nothing_else(void)
{
    f.agent_present = true;
    const uint8_t id[CB_REQ_ID_LEN] = { 9, 8, 7, 6, 5, 4, 3, 2 };
    TEST_ASSERT_EQUAL_INT(0, deliver(CB_MIME_PING, id, sizeof(id), NULL));
    TEST_ASSERT_EQUAL_INT(1, f.ping_calls);
    TEST_ASSERT_EQUAL_HEX8_ARRAY(id, f.ping_id, CB_REQ_ID_LEN);
    TEST_ASSERT_EQUAL_INT(0, f.get_calls + f.agent_calls + f.type_calls);
}

static void test_ping_needs_the_agent_and_an_eight_byte_id(void)
{
    const uint8_t id[CB_REQ_ID_LEN + 1] = { 0 };
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_NEEDS_AGENT, deliver(CB_MIME_PING, id, CB_REQ_ID_LEN, NULL));
    f.agent_present = true;
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT, deliver(CB_MIME_PING, id, 9, NULL));
    TEST_ASSERT_EQUAL_INT(0, f.ping_calls);
}

static void test_run_passes_the_request_to_the_agent(void)
{
    f.agent_present = true;
    uint8_t msg[CB_REQ_ID_LEN + 15] = { 1, 2, 3, 4, 5, 6, 7, 8 };
    memcpy(msg + CB_REQ_ID_LEN, "{\"op\":\"status\"}", 15);
    TEST_ASSERT_EQUAL_INT(0, deliver(CB_MIME_RUN, msg, sizeof(msg), NULL));
    TEST_ASSERT_EQUAL_INT(1, f.run_calls);
    TEST_ASSERT_EQUAL_HEX8_ARRAY(msg, f.run_id, CB_REQ_ID_LEN);
    TEST_ASSERT_EQUAL_STRING("{\"op\":\"status\"}", f.run_json);
    TEST_ASSERT_EQUAL_INT(0, f.get_calls + f.ping_calls + f.agent_calls + f.type_calls);
}

static void test_run_needs_the_agent_an_id_and_a_bounded_request(void)
{
    static uint8_t msg[CB_REQ_ID_LEN + CB_RUN_REQ_MAX + 1];
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_NEEDS_AGENT, deliver(CB_MIME_RUN, msg, 12, NULL));
    f.agent_present = true;
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT, deliver(CB_MIME_RUN, msg, CB_REQ_ID_LEN, NULL));
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT, deliver(CB_MIME_RUN, msg, sizeof(msg), NULL));
    TEST_ASSERT_EQUAL_INT(0, deliver(CB_MIME_RUN, msg, sizeof(msg) - 1, NULL));
    TEST_ASSERT_EQUAL_INT(1, f.run_calls);
}

int main(void)
{
    UNITY_BEGIN();
    RUN_TEST(test_rejects_malformed_payloads);
    RUN_TEST(test_rejects_nul_inside_content_type);
    RUN_TEST(test_longest_content_type_is_accepted);
    RUN_TEST(test_no_usb_host_rejects_everything);
    RUN_TEST(test_text_goes_to_agent_when_present);
    RUN_TEST(test_text_is_typed_without_agent);
    RUN_TEST(test_typing_limit_boundary);
    RUN_TEST(test_long_text_is_fine_with_agent);
    RUN_TEST(test_images_need_the_agent);
    RUN_TEST(test_full_typing_queue_is_reported);
    RUN_TEST(test_input_never_goes_to_the_agent);
    RUN_TEST(test_parses_every_op);
    RUN_TEST(test_mouse_extremes);
    RUN_TEST(test_empty_op_list_is_a_no_op);
    RUN_TEST(test_truncated_ops_are_rejected);
    RUN_TEST(test_text_length_past_end_is_rejected);
    RUN_TEST(test_empty_text_op_is_fine);
    RUN_TEST(test_unknown_op_stops_processing);
    RUN_TEST(test_dropped_events_are_reported_but_rest_still_run);
    RUN_TEST(test_consumer_op_taps_a_media_key);
    RUN_TEST(test_consumer_op_rejects_bad_usages);
    RUN_TEST(test_consumer_op_reports_a_full_queue);
    RUN_TEST(test_name_is_set_even_without_a_computer);
    RUN_TEST(test_update_goes_to_ota_even_without_a_computer);
    RUN_TEST(test_name_accepts_utf8_up_to_the_limit);
    RUN_TEST(test_bad_names_are_rejected);
    RUN_TEST(test_get_asks_the_agent_with_the_request_id);
    RUN_TEST(test_get_needs_the_agent);
    RUN_TEST(test_get_needs_an_eight_byte_id);
    RUN_TEST(test_ping_asks_the_agent_and_nothing_else);
    RUN_TEST(test_ping_needs_the_agent_and_an_eight_byte_id);
    RUN_TEST(test_run_passes_the_request_to_the_agent);
    RUN_TEST(test_run_needs_the_agent_an_id_and_a_bounded_request);
    return UNITY_END();
}
