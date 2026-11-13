/* ota_core.c: update header signatures, then BEGIN / DATA / FINISH, resume and every failure. */
#include <stdlib.h>
#include <string.h>

#include "mbedtls/ecdsa.h"
#include "mbedtls/sha256.h"
#include "ota_core.h"
#include "test_support.h"
#include "unity.h"

/* ---------- Fake partition ---------- */

static struct {
    uint32_t min_secver;
    bool fail_begin, fail_write, fail_finish;
    uint8_t flash[4096];
    size_t written;
    size_t begun_len;
    int begins, writes, finishes, aborts;
    uint8_t note[6];
    int notes;
} f;

static ota_state_t s;

static uint32_t fake_min_secver(void) { return f.min_secver; }

static bool fake_begin(size_t len)
{
    f.begins++;
    f.begun_len = len;
    f.written = 0;
    return !f.fail_begin;
}

static bool fake_write(const uint8_t *data, size_t len)
{
    f.writes++;
    if (f.fail_write) {
        return false;
    }
    TEST_ASSERT_LESS_OR_EQUAL_size_t(sizeof(f.flash) - f.written, len);
    memcpy(f.flash + f.written, data, len);
    f.written += len;
    return true;
}

static bool fake_finish(void)
{
    f.finishes++;
    return !f.fail_finish;
}

static void fake_abort(void) { f.aborts++; }

static void fake_notify(const uint8_t *data, size_t len)
{
    TEST_ASSERT_EQUAL_size_t(sizeof(f.note), len);
    memcpy(f.note, data, len);
    f.notes++;
}

static ota_env_t env = {
    .max_image_len = 4096,
    .min_security_version = fake_min_secver,
    .begin = fake_begin,
    .write = fake_write,
    .finish = fake_finish,
    .abort = fake_abort,
    .notify = fake_notify,
};

void setUp(void)
{
    memset(&f, 0, sizeof(f));
    memset(&s, 0, sizeof(s));
    env.pubkey = vectors()->ota_pub;
    env.max_image_len = 4096;
}

void tearDown(void) { ota_core_reset(&s, &env); /* frees the hash context */ }

/* ---------- Helpers ---------- */

static const uint8_t *header(void) { return vectors()->ota_file; }
static const uint8_t *image(void) { return vectors()->ota_file + OTA_HEADER_LEN; }
static size_t image_len(void) { return vectors()->ota_image_len; }

static uint32_t note_offset(void)
{
    return (uint32_t)f.note[2] << 24 | (uint32_t)f.note[3] << 16 | (uint32_t)f.note[4] << 8 |
           f.note[5];
}

static int op_begin(const uint8_t *hdr)
{
    uint8_t msg[1 + OTA_HEADER_LEN] = { CB_OTA_BEGIN };
    memcpy(msg + 1, hdr, OTA_HEADER_LEN);
    return ota_core_handle(&s, &env, msg, sizeof(msg));
}

static int op_data(uint32_t offset, const uint8_t *bytes, size_t n)
{
    uint8_t msg[5 + 4096] = { CB_OTA_DATA, (uint8_t)(offset >> 24), (uint8_t)(offset >> 16),
                              (uint8_t)(offset >> 8), (uint8_t)offset };
    memcpy(msg + 5, bytes, n);
    return ota_core_handle(&s, &env, msg, 5 + n);
}

static int op(uint8_t code) { return ota_core_handle(&s, &env, &code, 1); }

static int rng(void *ctx, unsigned char *out, size_t len)
{
    static uint8_t counter;
    for (size_t i = 0; i < len; i++) {
        out[i] = counter++;
    }
    return 0;
}

/* Signs `manifest` with the test key into a header, as tools/ota_sign.py would. */
static void sign_header(const uint8_t manifest[OTA_MANIFEST_LEN], uint8_t out[OTA_HEADER_LEN])
{
    uint8_t hash[32];
    mbedtls_ecp_group grp;
    mbedtls_mpi d, r, sig_s;
    mbedtls_ecp_group_init(&grp);
    mbedtls_mpi_init(&d);
    mbedtls_mpi_init(&r);
    mbedtls_mpi_init(&sig_s);
    TEST_ASSERT_EQUAL_INT(0, mbedtls_sha256(manifest, OTA_MANIFEST_LEN, hash, 0));
    TEST_ASSERT_EQUAL_INT(0, mbedtls_ecp_group_load(&grp, MBEDTLS_ECP_DP_SECP256R1));
    TEST_ASSERT_EQUAL_INT(0, mbedtls_mpi_read_binary(&d, vectors()->ota_priv, 32));
    TEST_ASSERT_EQUAL_INT(0, mbedtls_ecdsa_sign_det_ext(&grp, &r, &sig_s, &d, hash, sizeof(hash),
                                                        MBEDTLS_MD_SHA256, rng, NULL));
    memcpy(out, manifest, OTA_MANIFEST_LEN);
    TEST_ASSERT_EQUAL_INT(0, mbedtls_mpi_write_binary(&r, out + OTA_MANIFEST_LEN, 32));
    TEST_ASSERT_EQUAL_INT(0, mbedtls_mpi_write_binary(&sig_s, out + OTA_MANIFEST_LEN + 32, 32));
    mbedtls_mpi_free(&sig_s);
    mbedtls_mpi_free(&r);
    mbedtls_mpi_free(&d);
    mbedtls_ecp_group_free(&grp);
}

/* A validly signed header for `img`. */
static void make_header(const uint8_t *img, size_t len, uint32_t secver,
                        uint8_t out[OTA_HEADER_LEN])
{
    uint8_t m[OTA_MANIFEST_LEN] = { 'C', 'B', 'F', 'W', OTA_FORMAT };
    m[8] = (uint8_t)(len >> 24);
    m[9] = (uint8_t)(len >> 16);
    m[10] = (uint8_t)(len >> 8);
    m[11] = (uint8_t)len;
    m[12] = (uint8_t)(secver >> 24);
    m[13] = (uint8_t)(secver >> 16);
    m[14] = (uint8_t)(secver >> 8);
    m[15] = (uint8_t)secver;
    TEST_ASSERT_EQUAL_INT(0, mbedtls_sha256(img, len, m + 16, 0));
    memcpy(m + 48, "v9.9.9", 6);
    sign_header(m, out);
}

/* ---------- Header verification ---------- */

static void test_header_signed_by_the_python_tool_verifies(void)
{
    const vectors_t *v = vectors();
    ota_manifest_t m;
    TEST_ASSERT_EQUAL_INT(0, ota_parse_header(header(), OTA_HEADER_LEN, v->ota_pub, &m));
    TEST_ASSERT_EQUAL_UINT32(v->ota_image_len, m.image_len);
    TEST_ASSERT_EQUAL_UINT32(v->ota_security_version, m.security_version);
    TEST_ASSERT_EQUAL_STRING(v->ota_version, m.version);
    uint8_t hash[32];
    mbedtls_sha256(v->ota_image, v->ota_image_len, hash, 0);
    TEST_ASSERT_EQUAL_HEX8_ARRAY(hash, m.sha256, 32);
}

static void test_any_flipped_bit_breaks_the_signature(void)
{
    uint8_t hdr[OTA_HEADER_LEN];
    ota_manifest_t m;
    /* Every manifest byte after the format byte, and both halves of the signature. */
    for (size_t i = 5; i < OTA_HEADER_LEN; i++) {
        memcpy(hdr, header(), OTA_HEADER_LEN);
        hdr[i] ^= 0x01;
        TEST_ASSERT_EQUAL_HEX8_MESSAGE(CB_ATT_ERR_BAD_SIGNATURE,
                                       ota_parse_header(hdr, sizeof(hdr), vectors()->ota_pub, &m),
                                       "a modified header verified");
    }
}

static void test_other_keys_are_refused(void)
{
    ota_manifest_t m;
    /* The real release key didn't sign the test vector. */
    TEST_ASSERT_EQUAL_HEX8(CB_ATT_ERR_BAD_SIGNATURE,
                           ota_parse_header(header(), OTA_HEADER_LEN, ota_signing_pubkey, &m));
    /* Nor is a point that isn't on the curve a key. */
    uint8_t bogus[OTA_PUBKEY_LEN];
    memcpy(bogus, vectors()->ota_pub, sizeof(bogus));
    bogus[64] ^= 0x01;
    TEST_ASSERT_EQUAL_HEX8(CB_ATT_ERR_BAD_SIGNATURE,
                           ota_parse_header(header(), OTA_HEADER_LEN, bogus, &m));
}

static void test_malformed_headers_are_refused(void)
{
    uint8_t hdr[OTA_HEADER_LEN];
    ota_manifest_t m;
    const uint8_t *key = vectors()->ota_pub;
    TEST_ASSERT_EQUAL_HEX8(CB_ATT_ERR_BAD_FORMAT,
                           ota_parse_header(header(), OTA_HEADER_LEN - 1, key, &m));
    memcpy(hdr, header(), sizeof(hdr));
    hdr[0] = 'X';
    TEST_ASSERT_EQUAL_HEX8(CB_ATT_ERR_BAD_FORMAT, ota_parse_header(hdr, sizeof(hdr), key, &m));
    memcpy(hdr, header(), sizeof(hdr));
    hdr[4] = OTA_FORMAT + 1;
    TEST_ASSERT_EQUAL_HEX8(CB_ATT_ERR_BAD_FORMAT, ota_parse_header(hdr, sizeof(hdr), key, &m));
}

static void test_all_zero_signature_is_refused(void)
{
    uint8_t hdr[OTA_HEADER_LEN];
    ota_manifest_t m;
    memcpy(hdr, header(), sizeof(hdr));
    memset(hdr + OTA_MANIFEST_LEN, 0, OTA_SIG_LEN);
    TEST_ASSERT_EQUAL_HEX8(CB_ATT_ERR_BAD_SIGNATURE,
                           ota_parse_header(hdr, sizeof(hdr), vectors()->ota_pub, &m));
}

/* ---------- Update flow ---------- */

static void test_full_update_in_blocks(void)
{
    TEST_ASSERT_EQUAL_INT(0, op_begin(header()));
    TEST_ASSERT_EQUAL_INT(1, f.begins);
    TEST_ASSERT_EQUAL_size_t(image_len(), f.begun_len);
    TEST_ASSERT_EQUAL_HEX8(CB_CTRL_OTA_STATUS, f.note[0]);
    TEST_ASSERT_EQUAL_HEX8(0, f.note[1]);
    TEST_ASSERT_EQUAL_UINT32(0, note_offset());

    for (size_t off = 0; off < image_len(); off += 30) {
        size_t n = image_len() - off < 30 ? image_len() - off : 30;
        TEST_ASSERT_EQUAL_INT(0, op_data((uint32_t)off, image() + off, n));
        TEST_ASSERT_EQUAL_UINT32(off + n, note_offset());
    }
    TEST_ASSERT_EQUAL_INT(0, op(CB_OTA_FINISH));
    TEST_ASSERT_TRUE(s.done);
    TEST_ASSERT_EQUAL_INT(1, f.finishes);
    TEST_ASSERT_EQUAL_INT(0, f.aborts);
    TEST_ASSERT_EQUAL_size_t(image_len(), f.written);
    TEST_ASSERT_EQUAL_HEX8_ARRAY(vectors()->ota_image, f.flash, image_len());
}

static void test_nothing_is_written_for_a_bad_signature(void)
{
    uint8_t hdr[OTA_HEADER_LEN];
    memcpy(hdr, header(), sizeof(hdr));
    hdr[20] ^= 0xFF; /* inside the image hash */
    TEST_ASSERT_EQUAL_HEX8(CB_ATT_ERR_BAD_SIGNATURE, op_begin(hdr));
    TEST_ASSERT_EQUAL_HEX8(CB_ATT_ERR_BAD_SIGNATURE, f.note[1]);
    TEST_ASSERT_EQUAL_INT(0, f.begins);
    TEST_ASSERT_EQUAL_HEX8(CB_ATT_ERR_UPDATE_SEQUENCE, op_data(0, image(), 10));
    TEST_ASSERT_EQUAL_INT(0, f.writes);
}

static void test_downgrades_are_refused(void)
{
    f.min_secver = vectors()->ota_security_version + 1;
    TEST_ASSERT_EQUAL_HEX8(CB_ATT_ERR_DOWNGRADE, op_begin(header()));
    TEST_ASSERT_EQUAL_INT(0, f.begins);

    /* The same security version is fine: reinstalling, or a release with no security fix. */
    f.min_secver = vectors()->ota_security_version;
    TEST_ASSERT_EQUAL_INT(0, op_begin(header()));
}

static void test_images_bigger_than_the_partition_are_refused(void)
{
    env.max_image_len = image_len() - 1;
    TEST_ASSERT_EQUAL_HEX8(CB_ATT_ERR_TOO_LARGE, op_begin(header()));
    TEST_ASSERT_EQUAL_INT(0, f.begins);
}

static void test_wrong_offset_reports_where_to_continue(void)
{
    TEST_ASSERT_EQUAL_INT(0, op_begin(header()));
    TEST_ASSERT_EQUAL_INT(0, op_data(0, image(), 40));
    /* A gap: block 40..60 was lost. */
    TEST_ASSERT_EQUAL_HEX8(CB_ATT_ERR_UPDATE_SEQUENCE, op_data(60, image() + 60, 20));
    TEST_ASSERT_EQUAL_HEX8(CB_ATT_ERR_UPDATE_SEQUENCE, f.note[1]);
    TEST_ASSERT_EQUAL_UINT32(40, note_offset());
    TEST_ASSERT_EQUAL_size_t(40, f.written);
    /* Carry on from there and it all works out. */
    TEST_ASSERT_EQUAL_INT(0, op_data(40, image() + 40, image_len() - 40));
    TEST_ASSERT_EQUAL_INT(0, op(CB_OTA_FINISH));
}

static void test_resent_block_is_acknowledged_not_rewritten(void)
{
    TEST_ASSERT_EQUAL_INT(0, op_begin(header()));
    TEST_ASSERT_EQUAL_INT(0, op_data(0, image(), 40));
    TEST_ASSERT_EQUAL_INT(0, op_data(0, image(), 40)); /* its reply got lost */
    TEST_ASSERT_EQUAL_INT(1, f.writes);
    TEST_ASSERT_EQUAL_UINT32(40, note_offset());
    /* A block straddling what's written isn't guessed at either. */
    TEST_ASSERT_EQUAL_HEX8(CB_ATT_ERR_UPDATE_SEQUENCE, op_data(20, image() + 20, 40));
    TEST_ASSERT_EQUAL_INT(1, f.writes);
}

static void test_same_header_again_resumes(void)
{
    TEST_ASSERT_EQUAL_INT(0, op_begin(header()));
    TEST_ASSERT_EQUAL_INT(0, op_data(0, image(), 40));

    /* The phone reconnects and starts over with the same file. */
    TEST_ASSERT_EQUAL_INT(0, op_begin(header()));
    TEST_ASSERT_EQUAL_INT(1, f.begins);
    TEST_ASSERT_EQUAL_INT(0, f.aborts);
    TEST_ASSERT_EQUAL_UINT32(40, note_offset());

    TEST_ASSERT_EQUAL_INT(0, op_data(40, image() + 40, image_len() - 40));
    TEST_ASSERT_EQUAL_INT(0, op(CB_OTA_FINISH));
    TEST_ASSERT_EQUAL_HEX8_ARRAY(vectors()->ota_image, f.flash, image_len());
}

static void test_different_image_starts_over(void)
{
    static const uint8_t other[64] = { 1, 2, 3 };
    uint8_t hdr[OTA_HEADER_LEN];
    make_header(other, sizeof(other), vectors()->ota_security_version, hdr);

    TEST_ASSERT_EQUAL_INT(0, op_begin(header()));
    TEST_ASSERT_EQUAL_INT(0, op_data(0, image(), 40));
    TEST_ASSERT_EQUAL_INT(0, op_begin(hdr));
    TEST_ASSERT_EQUAL_INT(1, f.aborts);
    TEST_ASSERT_EQUAL_INT(2, f.begins);
    TEST_ASSERT_EQUAL_UINT32(0, note_offset());
    TEST_ASSERT_EQUAL_INT(0, op_data(0, other, sizeof(other)));
    TEST_ASSERT_EQUAL_INT(0, op(CB_OTA_FINISH));
    TEST_ASSERT_EQUAL_HEX8_ARRAY(other, f.flash, sizeof(other));
}

static void test_tampered_image_is_not_booted(void)
{
    uint8_t img[128];
    memcpy(img, image(), image_len());
    img[50] ^= 0x80;
    TEST_ASSERT_EQUAL_INT(0, op_begin(header()));
    TEST_ASSERT_EQUAL_INT(0, op_data(0, img, image_len()));
    TEST_ASSERT_EQUAL_HEX8(CB_ATT_ERR_BAD_SIGNATURE, op(CB_OTA_FINISH));
    TEST_ASSERT_EQUAL_INT(0, f.finishes);
    TEST_ASSERT_EQUAL_INT(1, f.aborts);
    TEST_ASSERT_FALSE(s.done);
    /* It has to start over from BEGIN. */
    TEST_ASSERT_EQUAL_HEX8(CB_ATT_ERR_UPDATE_SEQUENCE, op_data(0, image(), 10));
}

static void test_finish_before_the_end_is_refused(void)
{
    TEST_ASSERT_EQUAL_HEX8(CB_ATT_ERR_UPDATE_SEQUENCE, op(CB_OTA_FINISH));
    TEST_ASSERT_EQUAL_INT(0, op_begin(header()));
    TEST_ASSERT_EQUAL_INT(0, op_data(0, image(), image_len() - 1));
    TEST_ASSERT_EQUAL_HEX8(CB_ATT_ERR_UPDATE_SEQUENCE, op(CB_OTA_FINISH));
    TEST_ASSERT_EQUAL_INT(0, f.finishes);
    /* Still in progress: the last byte completes it. */
    TEST_ASSERT_EQUAL_INT(0, op_data((uint32_t)image_len() - 1, image() + image_len() - 1, 1));
    TEST_ASSERT_EQUAL_INT(0, op(CB_OTA_FINISH));
}

static void test_data_past_the_end_is_refused(void)
{
    uint8_t big[128] = { 0 };
    TEST_ASSERT_EQUAL_INT(0, op_begin(header()));
    TEST_ASSERT_EQUAL_HEX8(CB_ATT_ERR_BAD_FORMAT, op_data(0, big, image_len() + 1));
    TEST_ASSERT_EQUAL_HEX8(CB_ATT_ERR_BAD_FORMAT, op_data(0xFFFFFFF0u, big, 20));
    TEST_ASSERT_EQUAL_HEX8(CB_ATT_ERR_BAD_FORMAT, op_data(0, big, 0));
    uint8_t short_msg[3] = { CB_OTA_DATA, 0, 0 };
    TEST_ASSERT_EQUAL_HEX8(CB_ATT_ERR_BAD_FORMAT, ota_core_handle(&s, &env, short_msg, 3));
    TEST_ASSERT_EQUAL_INT(0, f.writes);
}

static void test_flash_failures_end_the_update(void)
{
    f.fail_begin = true;
    TEST_ASSERT_EQUAL_HEX8(CB_ATT_ERR_FLASH, op_begin(header()));
    TEST_ASSERT_FALSE(s.active);

    f.fail_begin = false;
    f.fail_write = true;
    TEST_ASSERT_EQUAL_INT(0, op_begin(header()));
    TEST_ASSERT_EQUAL_HEX8(CB_ATT_ERR_FLASH, op_data(0, image(), 10));
    TEST_ASSERT_EQUAL_INT(1, f.aborts);
    TEST_ASSERT_FALSE(s.active);

    f.fail_write = false;
    f.fail_finish = true;
    TEST_ASSERT_EQUAL_INT(0, op_begin(header()));
    TEST_ASSERT_EQUAL_INT(0, op_data(0, image(), image_len()));
    TEST_ASSERT_EQUAL_HEX8(CB_ATT_ERR_FLASH, op(CB_OTA_FINISH));
    TEST_ASSERT_EQUAL_INT(2, f.aborts);
    TEST_ASSERT_FALSE(s.done);
}

static void test_abort_discards_the_partial_image(void)
{
    TEST_ASSERT_EQUAL_INT(0, op_begin(header()));
    TEST_ASSERT_EQUAL_INT(0, op_data(0, image(), 40));
    TEST_ASSERT_EQUAL_INT(0, op(CB_OTA_ABORT));
    TEST_ASSERT_EQUAL_INT(1, f.aborts);
    TEST_ASSERT_EQUAL_UINT32(0, note_offset());
    TEST_ASSERT_EQUAL_HEX8(CB_ATT_ERR_UPDATE_SEQUENCE, op_data(40, image() + 40, 10));
    /* Aborting with nothing in progress is harmless. */
    TEST_ASSERT_EQUAL_INT(0, op(CB_OTA_ABORT));
    TEST_ASSERT_EQUAL_INT(1, f.aborts);
}

static void test_nothing_is_accepted_after_finishing(void)
{
    TEST_ASSERT_EQUAL_INT(0, op_begin(header()));
    TEST_ASSERT_EQUAL_INT(0, op_data(0, image(), image_len()));
    TEST_ASSERT_EQUAL_INT(0, op(CB_OTA_FINISH));
    TEST_ASSERT_EQUAL_HEX8(CB_ATT_ERR_UPDATE_SEQUENCE, op_begin(header()));
    TEST_ASSERT_EQUAL_HEX8(CB_ATT_ERR_UPDATE_SEQUENCE, op(CB_OTA_ABORT));
    TEST_ASSERT_EQUAL_INT(1, f.begins);
    TEST_ASSERT_EQUAL_INT(0, f.aborts);
}

static void test_unknown_and_malformed_ops(void)
{
    TEST_ASSERT_EQUAL_HEX8(CB_ATT_ERR_BAD_FORMAT, ota_core_handle(&s, &env, NULL, 0));
    TEST_ASSERT_EQUAL_HEX8(CB_ATT_ERR_BAD_FORMAT, op(0x7F));
    uint8_t finish_extra[2] = { CB_OTA_FINISH, 0 };
    TEST_ASSERT_EQUAL_HEX8(CB_ATT_ERR_BAD_FORMAT, ota_core_handle(&s, &env, finish_extra, 2));
    uint8_t short_begin[10] = { CB_OTA_BEGIN };
    TEST_ASSERT_EQUAL_HEX8(CB_ATT_ERR_BAD_FORMAT, ota_core_handle(&s, &env, short_begin, 10));
    TEST_ASSERT_EQUAL_INT(4, f.notes); /* every op is answered */
}

int main(void)
{
    UNITY_BEGIN();
    RUN_TEST(test_header_signed_by_the_python_tool_verifies);
    RUN_TEST(test_any_flipped_bit_breaks_the_signature);
    RUN_TEST(test_other_keys_are_refused);
    RUN_TEST(test_malformed_headers_are_refused);
    RUN_TEST(test_all_zero_signature_is_refused);
    RUN_TEST(test_full_update_in_blocks);
    RUN_TEST(test_nothing_is_written_for_a_bad_signature);
    RUN_TEST(test_downgrades_are_refused);
    RUN_TEST(test_images_bigger_than_the_partition_are_refused);
    RUN_TEST(test_wrong_offset_reports_where_to_continue);
    RUN_TEST(test_resent_block_is_acknowledged_not_rewritten);
    RUN_TEST(test_same_header_again_resumes);
    RUN_TEST(test_different_image_starts_over);
    RUN_TEST(test_tampered_image_is_not_booted);
    RUN_TEST(test_finish_before_the_end_is_refused);
    RUN_TEST(test_data_past_the_end_is_refused);
    RUN_TEST(test_flash_failures_end_the_update);
    RUN_TEST(test_abort_discards_the_partial_image);
    RUN_TEST(test_nothing_is_accepted_after_finishing);
    RUN_TEST(test_unknown_and_malformed_ops);
    return UNITY_END();
}
