#include "cb_crypto.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "cb_log.h"
#ifdef ESP_PLATFORM
#include "esp_random.h"
#endif
#include "mbedtls/ecdh.h"
#include "mbedtls/ecp.h"
#include "mbedtls/gcm.h"
#include "mbedtls/hkdf.h"
#include "mbedtls/md.h"
#include "mbedtls/sha256.h"

static const char *TAG = "crypto";

static const char COMMIT_LABEL[] = "ClipBridge commit v1";
static const char CODE_LABEL[] = "ClipBridge pair v1";
static const char SESSION_SALT[] = "ClipBridge session v2";
static const char PAIRING_ID_LABEL[] = "ClipBridge pairing id v1";

#define MSG_VERSION 2
static const uint8_t NONCE_PREFIX_APP_TO_DEV[4] = { 0, 0, 0, 1 };
static const uint8_t NONCE_PREFIX_DEV_TO_APP[4] = { 0, 0, 0, 2 };

/* ---------- Helpers ---------- */

void cbc_random(uint8_t *out, size_t len)
{
#ifdef ESP_PLATFORM
    esp_fill_random(out, len); /* hardware RNG; true random while the radio is on */
#else
    arc4random_buf(out, len); /* host builds (unit tests): the OS CSPRNG */
#endif
}

static int rng(void *ctx, unsigned char *buf, size_t len)
{
    cbc_random(buf, len);
    return 0;
}

typedef struct {
    const void *data;
    size_t len;
} part_t;

static void sha256_parts(const part_t *parts, size_t n, uint8_t out[CBC_HASH_LEN])
{
    mbedtls_sha256_context ctx;
    mbedtls_sha256_init(&ctx);
    mbedtls_sha256_starts(&ctx, 0);
    for (size_t i = 0; i < n; i++) {
        mbedtls_sha256_update(&ctx, parts[i].data, parts[i].len);
    }
    mbedtls_sha256_finish(&ctx, out);
    mbedtls_sha256_free(&ctx);
}

static uint64_t read_u64_be(const uint8_t *p)
{
    uint64_t v = 0;
    for (int i = 0; i < 8; i++) {
        v = (v << 8) | p[i];
    }
    return v;
}

/* ---------- X25519 ---------- */

static int load_keypair(mbedtls_ecp_keypair *kp, const uint8_t priv[CBC_KEY_LEN])
{
    int rc = mbedtls_ecp_read_key(MBEDTLS_ECP_DP_CURVE25519, kp, priv, CBC_KEY_LEN);
    if (rc == 0) {
        rc = mbedtls_ecp_keypair_calc_public(kp, rng, NULL);
    }
    return rc;
}

int cbc_x25519_public(const uint8_t priv[CBC_KEY_LEN], uint8_t pub[CBC_KEY_LEN])
{
    mbedtls_ecp_keypair kp;
    mbedtls_ecp_keypair_init(&kp);
    size_t olen = 0;
    int rc = load_keypair(&kp, priv);
    if (rc == 0) {
        /* Montgomery curves ignore the format and write the raw 32-byte u-coordinate. */
        rc =
            mbedtls_ecp_write_public_key(&kp, MBEDTLS_ECP_PF_UNCOMPRESSED, &olen, pub, CBC_KEY_LEN);
    }
    mbedtls_ecp_keypair_free(&kp);
    return (rc == 0 && olen == CBC_KEY_LEN) ? 0 : -1;
}

int cbc_x25519_keygen(uint8_t priv[CBC_KEY_LEN], uint8_t pub[CBC_KEY_LEN])
{
    /* Any 32 random bytes are a valid X25519 private key (clamped on use). */
    cbc_random(priv, CBC_KEY_LEN);
    return cbc_x25519_public(priv, pub);
}

int cbc_x25519_shared(const uint8_t priv[CBC_KEY_LEN], const uint8_t peer_pub[CBC_KEY_LEN],
                      uint8_t shared[CBC_KEY_LEN])
{
    mbedtls_ecp_keypair kp;
    mbedtls_ecp_group grp;
    mbedtls_mpi d, z;
    mbedtls_ecp_point q, peer;
    mbedtls_ecp_keypair_init(&kp);
    mbedtls_ecp_group_init(&grp);
    mbedtls_mpi_init(&d);
    mbedtls_mpi_init(&z);
    mbedtls_ecp_point_init(&q);
    mbedtls_ecp_point_init(&peer);

    int rc = mbedtls_ecp_read_key(MBEDTLS_ECP_DP_CURVE25519, &kp, priv, CBC_KEY_LEN);
    if (rc == 0)
        rc = mbedtls_ecp_export(&kp, &grp, &d, &q);
    if (rc == 0)
        rc = mbedtls_ecp_point_read_binary(&grp, &peer, peer_pub, CBC_KEY_LEN);
    if (rc == 0)
        rc = mbedtls_ecdh_compute_shared(&grp, &z, &peer, &d, rng, NULL);
    if (rc == 0)
        rc = mbedtls_mpi_write_binary_le(&z, shared, CBC_KEY_LEN);

    mbedtls_ecp_point_free(&peer);
    mbedtls_ecp_point_free(&q);
    mbedtls_mpi_free(&z);
    mbedtls_mpi_free(&d);
    mbedtls_ecp_group_free(&grp);
    mbedtls_ecp_keypair_free(&kp);
    return rc == 0 ? 0 : -1;
}

/* ---------- Pairing ---------- */

void cbc_commitment(const uint8_t dev_pub[CBC_KEY_LEN], const uint8_t app_pub[CBC_KEY_LEN],
                    const uint8_t nd[CBC_NONCE_LEN], uint8_t out[CBC_HASH_LEN])
{
    const part_t parts[] = {
        { COMMIT_LABEL, sizeof(COMMIT_LABEL) - 1 },
        { dev_pub, CBC_KEY_LEN },
        { app_pub, CBC_KEY_LEN },
        { nd, CBC_NONCE_LEN },
    };
    sha256_parts(parts, 4, out);
}

uint32_t cbc_pair_code(const uint8_t dev_pub[CBC_KEY_LEN], const uint8_t app_pub[CBC_KEY_LEN],
                       const uint8_t nd[CBC_NONCE_LEN], const uint8_t na[CBC_NONCE_LEN])
{
    const part_t parts[] = {
        { CODE_LABEL, sizeof(CODE_LABEL) - 1 },
        { dev_pub, CBC_KEY_LEN },
        { app_pub, CBC_KEY_LEN },
        { nd, CBC_NONCE_LEN },
        { na, CBC_NONCE_LEN },
    };
    uint8_t h[CBC_HASH_LEN];
    sha256_parts(parts, 5, h);
    uint32_t v = ((uint32_t)h[0] << 24) | ((uint32_t)h[1] << 16) | ((uint32_t)h[2] << 8) | h[3];
    return v % 1000000;
}

int cbc_session_key(const uint8_t shared[CBC_KEY_LEN], const uint8_t dev_pub[CBC_KEY_LEN],
                    const uint8_t app_pub[CBC_KEY_LEN], const uint8_t nd[CBC_NONCE_LEN],
                    const uint8_t na[CBC_NONCE_LEN], uint8_t key[CBC_KEY_LEN])
{
    uint8_t info[2 * CBC_KEY_LEN + 2 * CBC_NONCE_LEN];
    memcpy(info, dev_pub, CBC_KEY_LEN);
    memcpy(info + CBC_KEY_LEN, app_pub, CBC_KEY_LEN);
    memcpy(info + 2 * CBC_KEY_LEN, nd, CBC_NONCE_LEN);
    memcpy(info + 2 * CBC_KEY_LEN + CBC_NONCE_LEN, na, CBC_NONCE_LEN);
    int rc = mbedtls_hkdf(mbedtls_md_info_from_type(MBEDTLS_MD_SHA256),
                          (const uint8_t *)SESSION_SALT, sizeof(SESSION_SALT) - 1, shared,
                          CBC_KEY_LEN, info, sizeof(info), key, CBC_KEY_LEN);
    return rc == 0 ? 0 : -1;
}

void cbc_pairing_id(const uint8_t nd[CBC_NONCE_LEN], const uint8_t na[CBC_NONCE_LEN],
                    uint8_t out[CBC_PAIRING_ID_LEN])
{
    const part_t parts[] = {
        { PAIRING_ID_LABEL, sizeof(PAIRING_ID_LABEL) - 1 },
        { nd, CBC_NONCE_LEN },
        { na, CBC_NONCE_LEN },
    };
    uint8_t h[CBC_HASH_LEN];
    sha256_parts(parts, 3, h);
    memcpy(out, h, CBC_PAIRING_ID_LEN);
}

void cbc_fingerprint(const uint8_t pub[CBC_KEY_LEN], uint8_t out[CBC_FINGERPRINT_LEN])
{
    uint8_t h[CBC_HASH_LEN];
    mbedtls_sha256(pub, CBC_KEY_LEN, h, 0);
    memcpy(out, h, CBC_FINGERPRINT_LEN);
}

/* ---------- Messages ---------- */

cbc_err_t cbc_message_counter(const uint8_t *msg, size_t len, uint64_t *counter)
{
    if (len < CBC_MSG_OVERHEAD || msg[0] != MSG_VERSION) {
        return CBC_ERR_FORMAT;
    }
    *counter = read_u64_be(msg + 1);
    return CBC_OK;
}

cbc_err_t cbc_decrypt(const uint8_t key[CBC_KEY_LEN], const uint8_t *msg, size_t len, uint8_t *out,
                      size_t *out_len, uint64_t *counter)
{
    cbc_err_t err = cbc_message_counter(msg, len, counter);
    if (err != CBC_OK) {
        return err;
    }

    uint8_t nonce[12];
    memcpy(nonce, NONCE_PREFIX_APP_TO_DEV, 4);
    memcpy(nonce + 4, msg + 1, 8);

    size_t ct_len = len - CBC_MSG_OVERHEAD;
    const uint8_t *ct = msg + CBC_HEADER_LEN;
    const uint8_t *tag = ct + ct_len;

    mbedtls_gcm_context gcm;
    mbedtls_gcm_init(&gcm);
    int rc = mbedtls_gcm_setkey(&gcm, MBEDTLS_CIPHER_ID_AES, key, CBC_KEY_LEN * 8);
    if (rc == 0) {
        rc = mbedtls_gcm_auth_decrypt(&gcm, ct_len, nonce, sizeof(nonce), msg, CBC_HEADER_LEN, tag,
                                      CBC_TAG_LEN, ct, out);
    }
    mbedtls_gcm_free(&gcm);

    if (rc == MBEDTLS_ERR_GCM_AUTH_FAILED) {
        memset(out, 0, ct_len);
        return CBC_ERR_AUTH;
    }
    if (rc != 0) {
        return CBC_ERR_INTERNAL;
    }
    *out_len = ct_len;
    return CBC_OK;
}

cbc_err_t cbc_encrypt_to_app(const uint8_t key[CBC_KEY_LEN], uint64_t counter, const uint8_t *plain,
                             size_t len, uint8_t *out)
{
    out[0] = MSG_VERSION;
    for (int i = 0; i < 8; i++) {
        out[1 + i] = (uint8_t)(counter >> (56 - 8 * i));
    }
    uint8_t nonce[12];
    memcpy(nonce, NONCE_PREFIX_DEV_TO_APP, 4);
    memcpy(nonce + 4, out + 1, 8);

    mbedtls_gcm_context gcm;
    mbedtls_gcm_init(&gcm);
    int rc = mbedtls_gcm_setkey(&gcm, MBEDTLS_CIPHER_ID_AES, key, CBC_KEY_LEN * 8);
    if (rc == 0) {
        rc = mbedtls_gcm_crypt_and_tag(&gcm, MBEDTLS_GCM_ENCRYPT, len, nonce, sizeof(nonce), out,
                                       CBC_HEADER_LEN, plain, out + CBC_HEADER_LEN, CBC_TAG_LEN,
                                       out + CBC_HEADER_LEN + len);
    }
    mbedtls_gcm_free(&gcm);
    return rc == 0 ? CBC_OK : CBC_ERR_INTERNAL;
}

/* ---------- Self-test (vectors from tools/test_vectors.json) ---------- */

static void hex(const char *s, uint8_t *out, size_t len)
{
    for (size_t i = 0; i < len; i++) {
        unsigned v;
        sscanf(s + 2 * i, "%2x", &v);
        out[i] = (uint8_t)v;
    }
}

#define CHECK(cond, what)                                \
    do {                                                 \
        if (!(cond)) {                                   \
            ESP_LOGE(TAG, "self-test failed: %s", what); \
            return false;                                \
        }                                                \
    } while (0)

bool cbc_selftest(void)
{
    uint8_t dev_priv[32], app_priv[32], dev_pub[32], app_pub[32], nd[16], na[16];
    uint8_t exp_shared[32], exp_commit[32], exp_key[32], exp_id[8], exp_fp[8], msg[53];
    hex("77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a", dev_priv, 32);
    hex("5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb", app_priv, 32);
    hex("4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742", exp_shared, 32);
    hex("101112131415161718191a1b1c1d1e1f", nd, 16);
    hex("a0a1a2a3a4a5a6a7a8a9aaabacadaeaf", na, 16);
    hex("83cbd9e6a44954582411db5ea2fd7b6bc326a9606a75b4ee9af04c4b1441bcfe", exp_commit, 32);
    hex("6c7c3878335668ecb68fb0308c8941a1f8ab8ad7d1ead8e0d7ff263838ba2459", exp_key, 32);
    hex("4d97296c1b4cbf4f", exp_id, 8);
    hex("f35e5616160a30bf", exp_fp, 8);
    hex("02000000000000000788ce9be5a6981ba8f55b00f8b031c86da00194690aedfd12f408794e1a035546eec1936d1fffc4413639b533",
        msg, sizeof(msg));

    uint8_t exp_dev_pub[32], exp_app_pub[32];
    hex("8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a", exp_dev_pub, 32);
    hex("de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f", exp_app_pub, 32);

    CHECK(cbc_x25519_public(dev_priv, dev_pub) == 0 && memcmp(dev_pub, exp_dev_pub, 32) == 0,
          "dev pub");
    CHECK(cbc_x25519_public(app_priv, app_pub) == 0 && memcmp(app_pub, exp_app_pub, 32) == 0,
          "app pub");

    uint8_t shared[32], key[32], commit[32], id[8], fp[8];
    CHECK(cbc_x25519_shared(dev_priv, app_pub, shared) == 0 && memcmp(shared, exp_shared, 32) == 0,
          "shared");
    cbc_commitment(dev_pub, app_pub, nd, commit);
    CHECK(memcmp(commit, exp_commit, 32) == 0, "commitment");
    CHECK(cbc_pair_code(dev_pub, app_pub, nd, na) == 664806, "pair code");
    CHECK(cbc_session_key(shared, dev_pub, app_pub, nd, na, key) == 0 &&
              memcmp(key, exp_key, 32) == 0,
          "session key");
    cbc_pairing_id(nd, na, id);
    CHECK(memcmp(id, exp_id, 8) == 0, "pairing id");
    cbc_fingerprint(app_pub, fp);
    CHECK(memcmp(fp, exp_fp, 8) == 0, "fingerprint");

    uint8_t pt[sizeof(msg)];
    size_t pt_len = 0;
    uint64_t counter = 0;
    CHECK(cbc_decrypt(key, msg, sizeof(msg), pt, &pt_len, &counter) == CBC_OK, "decrypt");
    CHECK(counter == 7 && pt_len == 28 && memcmp(pt, "\x0atext/plainhello, ClipBridge", 28) == 0,
          "plaintext");

    msg[sizeof(msg) - 1] ^= 1;
    CHECK(cbc_decrypt(key, msg, sizeof(msg), pt, &pt_len, &counter) == CBC_ERR_AUTH,
          "tamper detect");

    /* Dongle -> app (computer -> phone reply): [request id][mime length][mime][data]. */
    uint8_t reply_plain[8 + 28], reply[sizeof(reply_plain) + CBC_MSG_OVERHEAD];
    uint8_t exp_reply[sizeof(reply)];
    hex("c0c1c2c3c4c5c6c7", reply_plain, 8);
    memcpy(reply_plain + 8, "\x0atext/plainfrom the computer", 28);
    hex("020000000000000003ce705e9fe486a7eddef66474362428e05ba237a0b2589b"
        "5e7f4478c6dfbc1aabca52312846f80082c89c4592a041b35046529226",
        exp_reply, sizeof(exp_reply));
    CHECK(cbc_encrypt_to_app(key, 3, reply_plain, sizeof(reply_plain), reply) == CBC_OK &&
              memcmp(reply, exp_reply, sizeof(reply)) == 0,
          "encrypt to app");

    ESP_LOGI(TAG, "self-test passed");
    return true;
}
