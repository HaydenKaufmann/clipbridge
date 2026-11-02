/* pairing_core.c: the pairing state machine, BOOT button timing and replay protection. */
#include <stdint.h>
#include <string.h>

#include "pairing_core.h"
#include "test_support.h"
#include "unity.h"

/* ---------- Fake store ---------- */

static struct {
    bool fail_pairing, fail_reservation, fail_out_reservation;
    int pairing_saves, reservation_saves, out_reservation_saves;
    uint8_t saved_peer[CBC_KEY_LEN];
    uint64_t saved_reserved, saved_out_reserved;
} st;

static bool save_pairing(void *ctx, const uint8_t peer[CBC_KEY_LEN])
{
    st.pairing_saves++;
    if (st.fail_pairing) {
        return false;
    }
    memcpy(st.saved_peer, peer, CBC_KEY_LEN);
    st.saved_reserved = 0;
    return true;
}

static bool save_reservation(void *ctx, uint64_t reserved)
{
    st.reservation_saves++;
    if (st.fail_reservation) {
        return false;
    }
    st.saved_reserved = reserved;
    return true;
}

static bool save_out_reservation(void *ctx, uint64_t reserved)
{
    st.out_reservation_saves++;
    if (st.fail_out_reservation) {
        return false;
    }
    st.saved_out_reserved = reserved;
    return true;
}

/* Deterministic Nd: the vectors' nonce, so commitment and code match the reference. */
static void vector_random(void *ctx, uint8_t *out, size_t len) { memcpy(out, vectors()->nd, len); }

static const pairing_store_t store = {
    .save_pairing = save_pairing,
    .save_reservation = save_reservation,
    .save_out_reservation = save_out_reservation,
    .random = vector_random,
};

static pairing_core_t p;
static uint32_t now;

void setUp(void)
{
    memset(&st, 0, sizeof(st));
    now = 1000;
    TEST_ASSERT_TRUE(pairing_core_init(&p, vectors()->dev_priv));
}
void tearDown(void) {}

/* ---------- Helpers ---------- */

static bool tick(bool down, uint32_t at)
{
    now = at;
    return pairing_core_tick(&p, &store, down, now);
}

static void long_press(void)
{
    uint32_t t0 = now;
    tick(true, t0);
    TEST_ASSERT_TRUE(tick(true, t0 + PAIRING_LONG_PRESS_MS));
    tick(false, t0 + PAIRING_LONG_PRESS_MS + 100);
}

static bool short_press(void)
{
    tick(true, now + 20);
    return tick(false, now + 100);
}

static int kx(const uint8_t *data, size_t len, bool *have_code, uint32_t *code)
{
    return pairing_core_kx_write(&p, &store, data, len, now, have_code, code);
}

/* Runs the whole exchange up to "code shown"; returns the code. */
static uint32_t exchange(void)
{
    const vectors_t *v = vectors();
    bool have = false;
    uint32_t code = 0;
    uint8_t m1[1 + 32] = { CB_KX_APP_KEY };
    memcpy(m1 + 1, v->app_pub, 32);
    TEST_ASSERT_EQUAL_INT(0, kx(m1, sizeof(m1), &have, &code));
    TEST_ASSERT_FALSE(have);
    uint8_t m2[1 + 16] = { CB_KX_NONCE };
    memcpy(m2 + 1, v->na, 16);
    TEST_ASSERT_EQUAL_INT(0, kx(m2, sizeof(m2), &have, &code));
    TEST_ASSERT_TRUE(have);
    return code;
}

static void pair(void)
{
    long_press();
    exchange();
    TEST_ASSERT_TRUE(short_press());
    TEST_ASSERT_TRUE(p.paired);
}

static uint8_t status0(void)
{
    uint8_t s[CB_PAIR_STATUS_LEN];
    pairing_core_status(&p, s);
    return s[0];
}

static int decrypt_counter(uint64_t counter)
{
    uint8_t payload[64], msg[128], out[128];
    size_t plen = encode_payload("text/plain", (const uint8_t *)"hi", 2, payload);
    size_t mlen = encrypt_message(vectors()->session_key, counter, payload, plen, msg);
    size_t out_len = 0;
    uint64_t c = 0;
    return pairing_core_decrypt(&p, &store, msg, mlen, out, &out_len, &c);
}

/* ---------- Initial state ---------- */

static void test_init_derives_public_key_and_is_unpaired(void)
{
    const vectors_t *v = vectors();
    TEST_ASSERT_EQUAL_HEX8_ARRAY(v->dev_pub, p.dev_pub, 32);
    uint8_t s[CB_PAIR_STATUS_LEN];
    uint8_t zeros[CBC_FINGERPRINT_LEN] = { 0 };
    pairing_core_status(&p, s);
    TEST_ASSERT_EQUAL_HEX8(CB_PAIR_UNPAIRED, s[0]);
    TEST_ASSERT_EQUAL_HEX8_ARRAY(zeros, s + 1, CBC_FINGERPRINT_LEN);

    uint8_t out[CB_KX_MAX_LEN];
    TEST_ASSERT_EQUAL_size_t(33, pairing_core_kx_read(&p, out));
    TEST_ASSERT_EQUAL_HEX8(CB_KX_DEVICE_KEY, out[0]);
    TEST_ASSERT_EQUAL_HEX8_ARRAY(v->dev_pub, out + 1, 32);
}

/* ---------- Full pairing against the reference vectors ---------- */

static void test_full_pairing_matches_reference(void)
{
    const vectors_t *v = vectors();
    long_press();
    TEST_ASSERT_EQUAL_HEX8(CB_PAIR_WINDOW_OPEN, status0());

    bool have = false;
    uint32_t code = 0;
    uint8_t m1[1 + 32] = { CB_KX_APP_KEY };
    memcpy(m1 + 1, v->app_pub, 32);
    TEST_ASSERT_EQUAL_INT(0, kx(m1, sizeof(m1), &have, &code));
    TEST_ASSERT_EQUAL_HEX8(CB_PAIR_EXCHANGING, status0());

    uint8_t out[CB_KX_MAX_LEN];
    TEST_ASSERT_EQUAL_size_t(65, pairing_core_kx_read(&p, out));
    TEST_ASSERT_EQUAL_HEX8(CB_KX_APP_KEY, out[0]);
    TEST_ASSERT_EQUAL_HEX8_ARRAY(v->dev_pub, out + 1, 32);
    TEST_ASSERT_EQUAL_HEX8_ARRAY(v->commitment, out + 33, 32);

    uint8_t m2[1 + 16] = { CB_KX_NONCE };
    memcpy(m2 + 1, v->na, 16);
    TEST_ASSERT_EQUAL_INT(0, kx(m2, sizeof(m2), &have, &code));
    TEST_ASSERT_TRUE(have);
    TEST_ASSERT_EQUAL_UINT32(v->code, code);
    TEST_ASSERT_EQUAL_HEX8(CB_PAIR_AWAITING_CONFIRM, status0());

    TEST_ASSERT_EQUAL_size_t(17, pairing_core_kx_read(&p, out));
    TEST_ASSERT_EQUAL_HEX8(CB_KX_NONCE, out[0]);
    TEST_ASSERT_EQUAL_HEX8_ARRAY(v->nd, out + 1, 16);

    TEST_ASSERT_TRUE(short_press());
    TEST_ASSERT_TRUE(p.paired);
    TEST_ASSERT_EQUAL_INT(1, st.pairing_saves);
    TEST_ASSERT_EQUAL_HEX8_ARRAY(v->app_pub, st.saved_peer, 32);
    TEST_ASSERT_EQUAL_HEX8_ARRAY(v->session_key, p.session_key, 32);

    uint8_t s[CB_PAIR_STATUS_LEN];
    pairing_core_status(&p, s);
    TEST_ASSERT_EQUAL_HEX8(CB_PAIR_PAIRED, s[0]);
    TEST_ASSERT_EQUAL_HEX8_ARRAY(v->app_fingerprint, s + 1, CBC_FINGERPRINT_LEN);

    /* Back to idle: reads expose only the device key again, never the old nonce. */
    TEST_ASSERT_EQUAL_size_t(33, pairing_core_kx_read(&p, out));
}

/* ---------- Key exchange errors ---------- */

static void test_app_key_refused_without_window(void)
{
    bool have;
    uint32_t code;
    uint8_t m1[33] = { CB_KX_APP_KEY };
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_PAIRING_NOT_OPEN, kx(m1, sizeof(m1), &have, &code));
    TEST_ASSERT_EQUAL_HEX8(CB_PAIR_UNPAIRED, status0());
}

static void test_nonce_before_app_key_is_out_of_sequence(void)
{
    bool have;
    uint32_t code;
    uint8_t m2[17] = { CB_KX_NONCE };
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_PAIRING_SEQUENCE, kx(m2, sizeof(m2), &have, &code));
    long_press();
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_PAIRING_SEQUENCE, kx(m2, sizeof(m2), &have, &code));
    TEST_ASSERT_FALSE(have);
}

static void test_malformed_key_exchange_writes(void)
{
    bool have;
    uint32_t code;
    long_press();
    uint8_t buf[64] = { 0 };
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT, kx(buf, 0, &have, &code));
    buf[0] = CB_KX_APP_KEY;
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT, kx(buf, 32, &have, &code)); /* 31-byte key */
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT, kx(buf, 34, &have, &code)); /* 33-byte key */
    buf[0] = 0x7F;
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT, kx(buf, 33, &have, &code));
    TEST_ASSERT_EQUAL_HEX8(CB_PAIR_WINDOW_OPEN, status0());
}

static void test_app_key_can_be_resent_after_commitment(void)
{
    bool have;
    uint32_t code;
    long_press();
    uint8_t m1[33] = { CB_KX_APP_KEY };
    TEST_ASSERT_EQUAL_INT(0, kx(m1, sizeof(m1), &have, &code));
    memcpy(m1 + 1, vectors()->app_pub, 32);
    TEST_ASSERT_EQUAL_INT(0, kx(m1, sizeof(m1), &have, &code));
    TEST_ASSERT_EQUAL_HEX8_ARRAY(vectors()->app_pub, p.pending_app_pub, 32);
}

static void test_app_key_refused_while_awaiting_confirm(void)
{
    bool have;
    uint32_t code;
    long_press();
    exchange();
    uint8_t m1[33] = { CB_KX_APP_KEY };
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_PAIRING_NOT_OPEN, kx(m1, sizeof(m1), &have, &code));
}

/* ---------- Button timing ---------- */

static void test_long_press_needs_two_full_seconds(void)
{
    tick(true, 5000);
    TEST_ASSERT_FALSE(tick(true, 5000 + PAIRING_LONG_PRESS_MS - 1));
    TEST_ASSERT_EQUAL_HEX8(CB_PAIR_UNPAIRED, status0());
    TEST_ASSERT_TRUE(tick(true, 5000 + PAIRING_LONG_PRESS_MS));
    TEST_ASSERT_EQUAL_HEX8(CB_PAIR_WINDOW_OPEN, status0());
    TEST_ASSERT_FALSE(tick(true, 5000 + 3 * PAIRING_LONG_PRESS_MS)); /* fires once per press */
}

static void test_slow_release_does_not_confirm(void)
{
    long_press();
    exchange();
    tick(true, now + 10);
    tick(false, now + PAIRING_SHORT_PRESS_MAX_MS + 1);
    TEST_ASSERT_FALSE(p.paired);
    TEST_ASSERT_EQUAL_HEX8(CB_PAIR_AWAITING_CONFIRM, status0());
}

static void test_long_press_while_awaiting_does_not_confirm_or_reset(void)
{
    long_press();
    exchange();
    uint32_t t0 = now;
    tick(true, t0);
    TEST_ASSERT_FALSE(tick(true, t0 + PAIRING_LONG_PRESS_MS)); /* no state change */
    TEST_ASSERT_FALSE(tick(false, t0 + PAIRING_LONG_PRESS_MS + 100));
    TEST_ASSERT_FALSE(p.paired);
    TEST_ASSERT_EQUAL_HEX8(CB_PAIR_AWAITING_CONFIRM, status0());
}

static void test_short_press_outside_confirm_does_nothing(void)
{
    TEST_ASSERT_FALSE(short_press());
    long_press();
    TEST_ASSERT_FALSE(short_press());
    TEST_ASSERT_EQUAL_HEX8(CB_PAIR_WINDOW_OPEN, status0());
    TEST_ASSERT_EQUAL_INT(0, st.pairing_saves);
}

/* ---------- Timeouts ---------- */

static void test_window_times_out_after_60_s(void)
{
    uint32_t t0 = now;
    long_press(); /* the window opens when the 2 s hold completes, not on release */
    TEST_ASSERT_EQUAL_UINT32(t0 + PAIRING_LONG_PRESS_MS + PAIRING_WINDOW_MS, p.deadline_ms);
    TEST_ASSERT_FALSE(tick(false, p.deadline_ms));
    TEST_ASSERT_EQUAL_HEX8(CB_PAIR_WINDOW_OPEN, status0());
    TEST_ASSERT_TRUE(tick(false, p.deadline_ms + 1));
    TEST_ASSERT_EQUAL_HEX8(CB_PAIR_UNPAIRED, status0());
}

static void test_each_step_restarts_the_timeout(void)
{
    long_press();
    tick(false, p.deadline_ms - 10);
    exchange(); /* 10 ms before the window would have closed */
    TEST_ASSERT_FALSE(tick(false, now + PAIRING_WINDOW_MS - 10));
    TEST_ASSERT_EQUAL_HEX8(CB_PAIR_AWAITING_CONFIRM, status0());
}

static void test_timeout_works_across_clock_wrap(void)
{
    now = UINT32_MAX - 1000;
    long_press(); /* deadline wraps past 0 */
    TEST_ASSERT_FALSE(tick(false, 5000));
    TEST_ASSERT_EQUAL_HEX8(CB_PAIR_WINDOW_OPEN, status0());
    TEST_ASSERT_TRUE(tick(false, p.deadline_ms + 1));
    TEST_ASSERT_EQUAL_HEX8(CB_PAIR_UNPAIRED, status0());
}

static void test_timed_out_exchange_forgets_nonces(void)
{
    long_press();
    exchange();
    tick(false, p.deadline_ms + 1);
    uint8_t zeros[16] = { 0 };
    TEST_ASSERT_EQUAL_HEX8_ARRAY(zeros, p.nd, 16);
    TEST_ASSERT_FALSE(p.paired);
}

/* ---------- Commit failures and re-pairing ---------- */

static void test_storage_failure_leaves_device_unpaired(void)
{
    st.fail_pairing = true;
    long_press();
    exchange();
    TEST_ASSERT_TRUE(short_press());
    TEST_ASSERT_FALSE(p.paired);
    TEST_ASSERT_EQUAL_HEX8(CB_PAIR_UNPAIRED, status0());
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_NOT_PAIRED, decrypt_counter(1));
}

static void test_repairing_replaces_old_pairing_and_resets_counter(void)
{
    pair();
    TEST_ASSERT_EQUAL_INT(0, decrypt_counter(500));
    long_press();
    /* While re-pairing, the old pairing stays in force and its fingerprint is shown. */
    uint8_t s[CB_PAIR_STATUS_LEN];
    pairing_core_status(&p, s);
    TEST_ASSERT_EQUAL_HEX8(CB_PAIR_WINDOW_OPEN, s[0]);
    TEST_ASSERT_EQUAL_HEX8_ARRAY(vectors()->app_fingerprint, s + 1, CBC_FINGERPRINT_LEN);
    exchange();
    short_press();
    TEST_ASSERT_EQUAL_UINT64(0, p.counter);
    TEST_ASSERT_EQUAL_INT(0, decrypt_counter(1));
}

/* ---------- Messages and replay protection ---------- */

static void test_decrypt_requires_pairing(void)
{
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_NOT_PAIRED, decrypt_counter(1));
}

static void test_reference_message_decrypts(void)
{
    const vectors_t *v = vectors();
    pair();
    uint8_t out[256];
    size_t out_len = 0;
    uint64_t c = 0;
    TEST_ASSERT_EQUAL_INT(
        0, pairing_core_decrypt(&p, &store, v->message, v->message_len, out, &out_len, &c));
    TEST_ASSERT_EQUAL_UINT64(v->counter, c);
    uint8_t expected[128];
    size_t elen =
        encode_payload(v->mime, (const uint8_t *)v->content, strlen(v->content), expected);
    TEST_ASSERT_EQUAL_size_t(elen, out_len);
    TEST_ASSERT_EQUAL_HEX8_ARRAY(expected, out, elen);
}

static void test_replays_and_old_counters_are_rejected(void)
{
    pair();
    TEST_ASSERT_EQUAL_INT(0, decrypt_counter(5));
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_REPLAY, decrypt_counter(5));
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_REPLAY, decrypt_counter(4));
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_REPLAY, decrypt_counter(0));
    TEST_ASSERT_EQUAL_INT(0, decrypt_counter(6));
    TEST_ASSERT_EQUAL_INT(0, decrypt_counter(1000)); /* gaps are fine */
}

static void test_forged_header_does_not_burn_counter(void)
{
    pair();
    /* A message claiming counter 2^63 with a bad tag must not advance the counter. */
    uint8_t payload[16], msg[64], out[64];
    size_t plen = encode_payload("text/plain", (const uint8_t *)"x", 1, payload);
    size_t mlen = encrypt_message(vectors()->session_key, (uint64_t)1 << 63, payload, plen, msg);
    msg[mlen - 1] ^= 1;
    size_t out_len;
    uint64_t c;
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_AUTH_FAILED,
                          pairing_core_decrypt(&p, &store, msg, mlen, out, &out_len, &c));
    TEST_ASSERT_EQUAL_UINT64(0, p.counter);
    TEST_ASSERT_EQUAL_INT(0, st.reservation_saves);
    TEST_ASSERT_EQUAL_INT(0, decrypt_counter(1));
}

static void test_bad_format_messages(void)
{
    pair();
    uint8_t out[64];
    size_t out_len;
    uint64_t c;
    uint8_t tiny[5] = { 0x02 };
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_BAD_FORMAT,
                          pairing_core_decrypt(&p, &store, tiny, sizeof(tiny), out, &out_len, &c));
}

static void test_counter_reservation_is_written_in_blocks(void)
{
    pair();
    TEST_ASSERT_EQUAL_INT(0, decrypt_counter(1));
    TEST_ASSERT_EQUAL_INT(1, st.reservation_saves);
    TEST_ASSERT_EQUAL_UINT64(1 + PAIRING_COUNTER_BLOCK, st.saved_reserved);

    for (uint64_t c = 2; c <= 1 + PAIRING_COUNTER_BLOCK; c++) {
        TEST_ASSERT_EQUAL_INT(0, decrypt_counter(c));
    }
    TEST_ASSERT_EQUAL_INT_MESSAGE(1, st.reservation_saves, "flash written inside the block");

    TEST_ASSERT_EQUAL_INT(0, decrypt_counter(2 + PAIRING_COUNTER_BLOCK));
    TEST_ASSERT_EQUAL_INT(2, st.reservation_saves);
    TEST_ASSERT_EQUAL_UINT64(2 + 2 * PAIRING_COUNTER_BLOCK, st.saved_reserved);
}

static void test_reboot_treats_reserved_block_as_used(void)
{
    pair();
    TEST_ASSERT_EQUAL_INT(0, decrypt_counter(10)); /* reserves 1010 */
    uint64_t reserved = st.saved_reserved;

    /* Simulated reboot: new core, restored from what was stored. */
    TEST_ASSERT_TRUE(pairing_core_init(&p, vectors()->dev_priv));
    TEST_ASSERT_TRUE(pairing_core_restore(&p, st.saved_peer, reserved));
    TEST_ASSERT_EQUAL_HEX8(CB_PAIR_PAIRED, status0());
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_REPLAY, decrypt_counter(11));
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_REPLAY, decrypt_counter(reserved));
    TEST_ASSERT_EQUAL_INT(0, decrypt_counter(reserved + 1));
}

static void test_failed_reservation_save_is_retried(void)
{
    pair();
    st.fail_reservation = true;
    TEST_ASSERT_EQUAL_INT(0, decrypt_counter(1));
    TEST_ASSERT_EQUAL_UINT64(0, p.reserved); /* not believed saved */
    st.fail_reservation = false;
    TEST_ASSERT_EQUAL_INT(0, decrypt_counter(2));
    TEST_ASSERT_EQUAL_INT(2, st.reservation_saves);
    TEST_ASSERT_EQUAL_UINT64(2 + PAIRING_COUNTER_BLOCK, p.reserved);
}

static void test_reservation_saturates_instead_of_wrapping(void)
{
    TEST_ASSERT_TRUE(pairing_core_restore(&p, vectors()->app_pub, UINT64_MAX - 10));
    TEST_ASSERT_EQUAL_INT(0, decrypt_counter(UINT64_MAX - 5));
    TEST_ASSERT_EQUAL_UINT64(UINT64_MAX, st.saved_reserved);
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_REPLAY, decrypt_counter(UINT64_MAX - 6));
}

/* ---------- LED ---------- */

static void test_led_patterns(void)
{
    TEST_ASSERT_FALSE(pairing_core_led(&p, 0));
    long_press(); /* window: 500 ms on/off */
    TEST_ASSERT_NOT_EQUAL(pairing_core_led(&p, 0), pairing_core_led(&p, 500));
    TEST_ASSERT_EQUAL(pairing_core_led(&p, 0), pairing_core_led(&p, 499));
    bool have;
    uint32_t code;
    uint8_t m1[33] = { CB_KX_APP_KEY };
    kx(m1, sizeof(m1), &have, &code); /* exchanging: 100 ms */
    TEST_ASSERT_NOT_EQUAL(pairing_core_led(&p, 0), pairing_core_led(&p, 100));
    uint8_t m2[17] = { CB_KX_NONCE };
    kx(m2, sizeof(m2), &have, &code); /* confirm: solid */
    TEST_ASSERT_TRUE(pairing_core_led(&p, 0));
    TEST_ASSERT_TRUE(pairing_core_led(&p, 12345));
}

/* ---------- Dongle -> app counter ---------- */

static uint64_t encrypt_once(void)
{
    uint8_t plain[] = "x", msg[sizeof(plain) + CBC_MSG_OVERHEAD];
    size_t len = 0;
    TEST_ASSERT_EQUAL_INT(0, pairing_core_encrypt(&p, &store, plain, sizeof(plain), msg, &len));
    TEST_ASSERT_EQUAL_size_t(sizeof(msg), len);
    uint64_t c = 0;
    TEST_ASSERT_EQUAL_INT(CBC_OK, cbc_message_counter(msg, len, &c));
    return c;
}

static void test_encrypt_needs_a_pairing(void)
{
    uint8_t plain[1] = { 0 }, msg[1 + CBC_MSG_OVERHEAD];
    size_t len = 0;
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_NOT_PAIRED,
                          pairing_core_encrypt(&p, &store, plain, 1, msg, &len));
}

static void test_outbound_counter_is_reserved_before_use(void)
{
    TEST_ASSERT_TRUE(pairing_core_restore(&p, vectors()->app_pub, 0));
    TEST_ASSERT_EQUAL_UINT64(1, encrypt_once());
    TEST_ASSERT_EQUAL_UINT64(1 + PAIRING_OUT_COUNTER_BLOCK, st.saved_out_reserved);
    for (uint64_t i = 2; i <= 1 + PAIRING_OUT_COUNTER_BLOCK; i++) {
        TEST_ASSERT_EQUAL_UINT64(i, encrypt_once());
    }
    TEST_ASSERT_EQUAL_INT(1, st.out_reservation_saves);
    TEST_ASSERT_EQUAL_UINT64(2 + PAIRING_OUT_COUNTER_BLOCK, encrypt_once());
    TEST_ASSERT_EQUAL_INT(2, st.out_reservation_saves);
}

static void test_outbound_counter_resumes_past_the_reservation_after_reboot(void)
{
    TEST_ASSERT_TRUE(pairing_core_restore(&p, vectors()->app_pub, 0));
    encrypt_once();
    encrypt_once();
    uint64_t reserved = st.saved_out_reserved;

    TEST_ASSERT_TRUE(pairing_core_init(&p, vectors()->dev_priv));
    TEST_ASSERT_TRUE(pairing_core_restore(&p, vectors()->app_pub, 0));
    pairing_core_restore_outbound(&p, reserved);
    TEST_ASSERT_EQUAL_UINT64(reserved + 1, encrypt_once());
}

static void test_failed_outbound_reservation_refuses_to_encrypt(void)
{
    TEST_ASSERT_TRUE(pairing_core_restore(&p, vectors()->app_pub, 0));
    st.fail_out_reservation = true;
    uint8_t plain[1] = { 0 }, msg[1 + CBC_MSG_OVERHEAD];
    size_t len = 0;
    TEST_ASSERT_EQUAL_INT(CB_ATT_ERR_TRANSFER_FAILED,
                          pairing_core_encrypt(&p, &store, plain, 1, msg, &len));
    st.fail_out_reservation = false;
    TEST_ASSERT_EQUAL_UINT64(1, encrypt_once()); /* nothing was used up */
}

static void test_pairing_again_keeps_the_outbound_counter(void)
{
    /* Same phone, same keys, same session key: counters must keep climbing. */
    TEST_ASSERT_TRUE(pairing_core_restore(&p, vectors()->app_pub, 0));
    pairing_core_restore_outbound(&p, 500);
    pair();
    TEST_ASSERT_EQUAL_UINT64(501, encrypt_once());
}

int main(void)
{
    UNITY_BEGIN();
    RUN_TEST(test_init_derives_public_key_and_is_unpaired);
    RUN_TEST(test_full_pairing_matches_reference);
    RUN_TEST(test_app_key_refused_without_window);
    RUN_TEST(test_nonce_before_app_key_is_out_of_sequence);
    RUN_TEST(test_malformed_key_exchange_writes);
    RUN_TEST(test_app_key_can_be_resent_after_commitment);
    RUN_TEST(test_app_key_refused_while_awaiting_confirm);
    RUN_TEST(test_long_press_needs_two_full_seconds);
    RUN_TEST(test_slow_release_does_not_confirm);
    RUN_TEST(test_long_press_while_awaiting_does_not_confirm_or_reset);
    RUN_TEST(test_short_press_outside_confirm_does_nothing);
    RUN_TEST(test_window_times_out_after_60_s);
    RUN_TEST(test_each_step_restarts_the_timeout);
    RUN_TEST(test_timeout_works_across_clock_wrap);
    RUN_TEST(test_timed_out_exchange_forgets_nonces);
    RUN_TEST(test_storage_failure_leaves_device_unpaired);
    RUN_TEST(test_repairing_replaces_old_pairing_and_resets_counter);
    RUN_TEST(test_decrypt_requires_pairing);
    RUN_TEST(test_reference_message_decrypts);
    RUN_TEST(test_replays_and_old_counters_are_rejected);
    RUN_TEST(test_forged_header_does_not_burn_counter);
    RUN_TEST(test_bad_format_messages);
    RUN_TEST(test_counter_reservation_is_written_in_blocks);
    RUN_TEST(test_reboot_treats_reserved_block_as_used);
    RUN_TEST(test_encrypt_needs_a_pairing);
    RUN_TEST(test_outbound_counter_is_reserved_before_use);
    RUN_TEST(test_outbound_counter_resumes_past_the_reservation_after_reboot);
    RUN_TEST(test_failed_outbound_reservation_refuses_to_encrypt);
    RUN_TEST(test_pairing_again_keeps_the_outbound_counter);
    RUN_TEST(test_failed_reservation_save_is_retried);
    RUN_TEST(test_reservation_saturates_instead_of_wrapping);
    RUN_TEST(test_led_patterns);
    return UNITY_END();
}
