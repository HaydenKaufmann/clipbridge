/* version_info.c: the Version characteristic's encoding. */
#include <string.h>

#include "unity.h"
#include "version_info.h"

void setUp(void) {}
void tearDown(void) {}

static void test_layout(void)
{
    uint8_t out[CB_VERSION_MAX_LEN];
    size_t n = version_info_encode("v0.3.0-2-gabc1234", out);
    TEST_ASSERT_EQUAL_size_t(3 + 17, n);
    TEST_ASSERT_EQUAL_UINT8(CB_PROTOCOL_VERSION, out[0]);
    TEST_ASSERT_EQUAL_UINT8(CB_MIN_APP_PROTOCOL, out[1]);
    TEST_ASSERT_EQUAL_UINT8(17, out[2]);
    TEST_ASSERT_EQUAL_MEMORY("v0.3.0-2-gabc1234", out + 3, 17);
}

/* The app depends on these exact values: protocol 4 adds the easier pairing flow,
 * protocol 5 media keys (CB_OP_CONSUMER). */
static void test_current_versions(void)
{
    TEST_ASSERT_EQUAL_INT(5, CB_PROTOCOL_VERSION);
    TEST_ASSERT_EQUAL_INT(2, CB_MIN_APP_PROTOCOL);
    TEST_ASSERT_LESS_OR_EQUAL_INT(CB_PROTOCOL_VERSION, CB_MIN_APP_PROTOCOL);
}

static void test_empty_and_null_version(void)
{
    uint8_t out[CB_VERSION_MAX_LEN];
    TEST_ASSERT_EQUAL_size_t(3, version_info_encode("", out));
    TEST_ASSERT_EQUAL_UINT8(0, out[2]);
    TEST_ASSERT_EQUAL_size_t(3, version_info_encode(NULL, out));
    TEST_ASSERT_EQUAL_UINT8(0, out[2]);
}

static void test_longest_version_fits(void)
{
    char fw[CB_FW_VERSION_MAX + 1];
    memset(fw, 'a', CB_FW_VERSION_MAX);
    fw[CB_FW_VERSION_MAX] = '\0';
    uint8_t out[CB_VERSION_MAX_LEN];
    TEST_ASSERT_EQUAL_size_t(CB_VERSION_MAX_LEN, version_info_encode(fw, out));
    TEST_ASSERT_EQUAL_UINT8(CB_FW_VERSION_MAX, out[2]);
    TEST_ASSERT_EQUAL_MEMORY(fw, out + 3, CB_FW_VERSION_MAX);
}

static void test_long_version_is_cut(void)
{
    const char *fw = "v10.20.30-1234-g0123456789abcdef-dirty"; /* 38 bytes */
    uint8_t out[CB_VERSION_MAX_LEN + 8];
    memset(out, 0xEE, sizeof(out));
    TEST_ASSERT_EQUAL_size_t(CB_VERSION_MAX_LEN, version_info_encode(fw, out));
    TEST_ASSERT_EQUAL_UINT8(CB_FW_VERSION_MAX, out[2]);
    TEST_ASSERT_EQUAL_MEMORY(fw, out + 3, CB_FW_VERSION_MAX);
    TEST_ASSERT_EQUAL_HEX8(0xEE, out[CB_VERSION_MAX_LEN]); /* nothing written past the end */
}

static void test_cut_never_splits_a_character(void)
{
    /* 30 ASCII bytes, then "é" (2 bytes) straddling the 31-byte limit. */
    char fw[64];
    memset(fw, 'x', 30);
    strcpy(fw + 30, "\xC3\xA9yz");
    uint8_t out[CB_VERSION_MAX_LEN];
    TEST_ASSERT_EQUAL_size_t(3 + 30, version_info_encode(fw, out));
    TEST_ASSERT_EQUAL_UINT8(30, out[2]);

    /* A 3-byte character ending exactly at the limit is kept whole. */
    memset(fw, 'x', 28);
    strcpy(fw + 28, "\xE2\x82\xAC"
                    "more");
    TEST_ASSERT_EQUAL_size_t(3 + 31, version_info_encode(fw, out));
    TEST_ASSERT_EQUAL_MEMORY("\xE2\x82\xAC", out + 3 + 28, 3);
}

int main(void)
{
    UNITY_BEGIN();
    RUN_TEST(test_layout);
    RUN_TEST(test_current_versions);
    RUN_TEST(test_empty_and_null_version);
    RUN_TEST(test_longest_version_fits);
    RUN_TEST(test_long_version_is_cut);
    RUN_TEST(test_cut_never_splits_a_character);
    return UNITY_END();
}
