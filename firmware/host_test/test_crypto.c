/* cb_crypto.c on a host: the boot self-test, plus the rejection paths it doesn't cover. */
#include <string.h>

#include "cb_crypto.h"
#include "test_support.h"
#include "unity.h"

void setUp(void) {}
void tearDown(void) {}

static void test_boot_self_test_passes(void) { TEST_ASSERT_TRUE(cbc_selftest()); }

/* The helper the other suites use to build messages must match the reference exactly. */
static void test_encrypt_helper_matches_vector(void)
{
    const vectors_t *v = vectors();
    uint8_t payload[128], msg[256];
    size_t plen = encode_payload(v->mime, (const uint8_t *)v->content, strlen(v->content), payload);
    size_t mlen = encrypt_message(v->session_key, v->counter, payload, plen, msg);
    TEST_ASSERT_EQUAL_size_t(v->message_len, mlen);
    TEST_ASSERT_EQUAL_HEX8_ARRAY(v->message, msg, mlen);
}

static void test_public_key_and_shared_secret(void)
{
    const vectors_t *v = vectors();
    uint8_t pub[32], shared_dev[32], shared_app[32];
    TEST_ASSERT_EQUAL_INT(0, cbc_x25519_public(v->dev_priv, pub));
    TEST_ASSERT_EQUAL_HEX8_ARRAY(v->dev_pub, pub, 32);
    TEST_ASSERT_EQUAL_INT(0, cbc_x25519_shared(v->dev_priv, v->app_pub, shared_dev));
    TEST_ASSERT_EQUAL_INT(0, cbc_x25519_shared(v->app_priv, v->dev_pub, shared_app));
    TEST_ASSERT_EQUAL_HEX8_ARRAY(v->shared, shared_dev, 32);
    TEST_ASSERT_EQUAL_HEX8_ARRAY(shared_dev, shared_app, 32);
}

static void test_keygen_produces_distinct_working_keys(void)
{
    uint8_t a_priv[32], a_pub[32], b_priv[32], b_pub[32], s1[32], s2[32];
    TEST_ASSERT_EQUAL_INT(0, cbc_x25519_keygen(a_priv, a_pub));
    TEST_ASSERT_EQUAL_INT(0, cbc_x25519_keygen(b_priv, b_pub));
    TEST_ASSERT_FALSE(memcmp(a_priv, b_priv, 32) == 0);
    TEST_ASSERT_EQUAL_INT(0, cbc_x25519_shared(a_priv, b_pub, s1));
    TEST_ASSERT_EQUAL_INT(0, cbc_x25519_shared(b_priv, a_pub, s2));
    TEST_ASSERT_EQUAL_HEX8_ARRAY(s1, s2, 32);
}

static void test_message_counter_parsing(void)
{
    const vectors_t *v = vectors();
    uint64_t c = 0;
    TEST_ASSERT_EQUAL_INT(CBC_OK, cbc_message_counter(v->message, v->message_len, &c));
    TEST_ASSERT_EQUAL_UINT64(v->counter, c);

    uint8_t short_msg[CBC_MSG_OVERHEAD - 1] = { 0x02 };
    TEST_ASSERT_EQUAL_INT(CBC_ERR_FORMAT, cbc_message_counter(short_msg, sizeof(short_msg), &c));
}

static void test_decrypt_accepts_empty_plaintext(void)
{
    const vectors_t *v = vectors();
    uint8_t msg[64], out[64];
    size_t mlen = encrypt_message(v->session_key, 1, NULL, 0, msg);
    TEST_ASSERT_EQUAL_size_t(CBC_MSG_OVERHEAD, mlen);
    size_t out_len = 99;
    uint64_t c = 0;
    TEST_ASSERT_EQUAL_INT(CBC_OK, cbc_decrypt(v->session_key, msg, mlen, out, &out_len, &c));
    TEST_ASSERT_EQUAL_size_t(0, out_len);
}

static void test_decrypt_rejects_wrong_version(void)
{
    const vectors_t *v = vectors();
    uint8_t msg[256], out[256];
    memcpy(msg, v->message, v->message_len);
    msg[0] = 0x01; /* the pre-Phase-7 format */
    size_t out_len;
    uint64_t c;
    TEST_ASSERT_EQUAL_INT(CBC_ERR_FORMAT,
                          cbc_decrypt(v->session_key, msg, v->message_len, out, &out_len, &c));
}

static void test_decrypt_detects_tampering_anywhere(void)
{
    const vectors_t *v = vectors();
    uint8_t msg[256], out[256];
    /* Flip one bit in each position past the version byte: counter (AAD and nonce),
       ciphertext and tag must all be covered by authentication. */
    for (size_t i = 1; i < v->message_len; i++) {
        memcpy(msg, v->message, v->message_len);
        msg[i] ^= 0x01;
        size_t out_len;
        uint64_t c;
        int rc = cbc_decrypt(v->session_key, msg, v->message_len, out, &out_len, &c);
        TEST_ASSERT_EQUAL_INT_MESSAGE(CBC_ERR_AUTH, rc, "tampered byte was accepted");
    }
}

static void test_decrypt_rejects_wrong_key(void)
{
    const vectors_t *v = vectors();
    uint8_t key[32], out[256];
    memcpy(key, v->session_key, 32);
    key[31] ^= 0x80;
    size_t out_len;
    uint64_t c;
    TEST_ASSERT_EQUAL_INT(CBC_ERR_AUTH,
                          cbc_decrypt(key, v->message, v->message_len, out, &out_len, &c));
}

static void test_decrypt_rejects_truncated_messages(void)
{
    const vectors_t *v = vectors();
    uint8_t out[256];
    for (size_t len = 0; len < v->message_len; len++) {
        size_t out_len;
        uint64_t c;
        int rc = cbc_decrypt(v->session_key, v->message, len, out, &out_len, &c);
        TEST_ASSERT_NOT_EQUAL_INT(CBC_OK, rc);
    }
}

static void test_pairing_code_is_six_digits(void)
{
    const vectors_t *v = vectors();
    uint8_t na[16];
    for (int i = 0; i < 200; i++) {
        memset(na, i, sizeof(na));
        TEST_ASSERT_LESS_THAN_UINT32(1000000, cbc_pair_code(v->dev_pub, v->app_pub, v->nd, na));
    }
    TEST_ASSERT_EQUAL_UINT32(v->code, cbc_pair_code(v->dev_pub, v->app_pub, v->nd, v->na));
}

/* ---------- Dongle -> app ---------- */

static void test_encrypt_to_app_matches_vector(void)
{
    const vectors_t *v = vectors();
    uint8_t plain[128];
    memcpy(plain, v->reply_request_id, 8);
    size_t plen = 8 + encode_payload(v->mime, (const uint8_t *)v->reply_content,
                                     strlen(v->reply_content), plain + 8);
    uint8_t msg[128 + CBC_MSG_OVERHEAD];
    TEST_ASSERT_EQUAL_INT(CBC_OK,
                          cbc_encrypt_to_app(v->session_key, v->reply_counter, plain, plen, msg));
    TEST_ASSERT_EQUAL_size_t(v->reply_message_len, plen + CBC_MSG_OVERHEAD);
    TEST_ASSERT_EQUAL_HEX8_ARRAY(v->reply_message, msg, v->reply_message_len);
}

static void test_directions_dont_share_nonces(void)
{
    /* The same counter and plaintext in the other direction must not decrypt as app -> dongle. */
    const vectors_t *v = vectors();
    uint8_t plain[] = "\x0atext/plainhi";
    uint8_t msg[sizeof(plain) + CBC_MSG_OVERHEAD], out[sizeof(msg)];
    TEST_ASSERT_EQUAL_INT(CBC_OK, cbc_encrypt_to_app(v->session_key, 9, plain, sizeof(plain), msg));
    size_t out_len = 0;
    uint64_t c = 0;
    TEST_ASSERT_EQUAL_INT(CBC_ERR_AUTH,
                          cbc_decrypt(v->session_key, msg, sizeof(msg), out, &out_len, &c));
}

int main(void)
{
    UNITY_BEGIN();
    RUN_TEST(test_boot_self_test_passes);
    RUN_TEST(test_encrypt_helper_matches_vector);
    RUN_TEST(test_encrypt_to_app_matches_vector);
    RUN_TEST(test_directions_dont_share_nonces);
    RUN_TEST(test_public_key_and_shared_secret);
    RUN_TEST(test_keygen_produces_distinct_working_keys);
    RUN_TEST(test_message_counter_parsing);
    RUN_TEST(test_decrypt_accepts_empty_plaintext);
    RUN_TEST(test_decrypt_rejects_wrong_version);
    RUN_TEST(test_decrypt_detects_tampering_anywhere);
    RUN_TEST(test_decrypt_rejects_wrong_key);
    RUN_TEST(test_decrypt_rejects_truncated_messages);
    RUN_TEST(test_pairing_code_is_six_digits);
    return UNITY_END();
}
