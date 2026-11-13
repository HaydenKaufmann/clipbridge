#include "ota_core.h"

#include <string.h>

#include "mbedtls/ecdsa.h"
#include "mbedtls/ecp.h"

#include "cb_log.h"

static const char *TAG = "ota";

static const uint8_t MAGIC[4] = { 'C', 'B', 'F', 'W' };

static uint32_t be32(const uint8_t *p)
{
    return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3];
}

bool ota_verify_signature(const uint8_t pubkey[OTA_PUBKEY_LEN], const uint8_t *msg, size_t len,
                          const uint8_t sig[OTA_SIG_LEN])
{
    uint8_t hash[32];
    mbedtls_ecp_group grp;
    mbedtls_ecp_point q;
    mbedtls_mpi r, s;
    mbedtls_ecp_group_init(&grp);
    mbedtls_ecp_point_init(&q);
    mbedtls_mpi_init(&r);
    mbedtls_mpi_init(&s);

    int rc = mbedtls_sha256(msg, len, hash, 0);
    if (rc == 0) {
        rc = mbedtls_ecp_group_load(&grp, MBEDTLS_ECP_DP_SECP256R1);
    }
    if (rc == 0) {
        rc = mbedtls_ecp_point_read_binary(&grp, &q, pubkey, OTA_PUBKEY_LEN);
    }
    if (rc == 0) {
        rc = mbedtls_ecp_check_pubkey(&grp, &q);
    }
    if (rc == 0) {
        rc = mbedtls_mpi_read_binary(&r, sig, OTA_SIG_LEN / 2);
    }
    if (rc == 0) {
        rc = mbedtls_mpi_read_binary(&s, sig + OTA_SIG_LEN / 2, OTA_SIG_LEN / 2);
    }
    if (rc == 0) {
        rc = mbedtls_ecdsa_verify(&grp, hash, sizeof(hash), &q, &r, &s);
    }

    mbedtls_mpi_free(&s);
    mbedtls_mpi_free(&r);
    mbedtls_ecp_point_free(&q);
    mbedtls_ecp_group_free(&grp);
    return rc == 0;
}

int ota_parse_header(const uint8_t *hdr, size_t len, const uint8_t pubkey[OTA_PUBKEY_LEN],
                     ota_manifest_t *out)
{
    if (len != OTA_HEADER_LEN || memcmp(hdr, MAGIC, sizeof(MAGIC)) != 0 || hdr[4] != OTA_FORMAT) {
        return CB_ATT_ERR_BAD_FORMAT;
    }
    if (!ota_verify_signature(pubkey, hdr, OTA_MANIFEST_LEN, hdr + OTA_MANIFEST_LEN)) {
        return CB_ATT_ERR_BAD_SIGNATURE;
    }
    /* Signed, so trusted from here on; the version string is only for display. */
    memset(out, 0, sizeof(*out));
    out->image_len = be32(hdr + 8);
    out->security_version = be32(hdr + 12);
    memcpy(out->sha256, hdr + 16, sizeof(out->sha256));
    memcpy(out->version, hdr + 48, OTA_VERSION_LEN);
    out->version[OTA_VERSION_LEN] = '\0';
    return 0;
}

static int reply(const ota_state_t *s, const ota_env_t *env, int status)
{
    uint32_t next = (uint32_t)s->next;
    uint8_t msg[6] = { CB_CTRL_OTA_STATUS,    (uint8_t)status,      (uint8_t)(next >> 24),
                       (uint8_t)(next >> 16), (uint8_t)(next >> 8), (uint8_t)next };
    env->notify(msg, sizeof(msg));
    return status;
}

void ota_core_reset(ota_state_t *s, const ota_env_t *env)
{
    if (s->active) {
        ESP_LOGW(TAG, "update abandoned at %u/%u bytes", (unsigned)s->next,
                 (unsigned)s->manifest.image_len);
        env->abort();
        mbedtls_sha256_free(&s->sha);
    }
    s->active = false;
    s->next = 0;
}

static int begin(ota_state_t *s, const ota_env_t *env, const uint8_t *hdr, size_t len)
{
    ota_manifest_t m;
    int rc = ota_parse_header(hdr, len, env->pubkey, &m);
    if (rc != 0) {
        ESP_LOGW(TAG, "update header rejected (0x%02x)", rc);
        return rc;
    }
    if (m.security_version < env->min_security_version()) {
        ESP_LOGW(TAG, "refusing %s: security version %u is below %u", m.version,
                 (unsigned)m.security_version, (unsigned)env->min_security_version());
        return CB_ATT_ERR_DOWNGRADE;
    }
    if (m.image_len == 0 || m.image_len > env->max_image_len) {
        return CB_ATT_ERR_TOO_LARGE;
    }
    /* The same image again (e.g. after a dropped connection): carry on where it stopped. */
    if (s->active && memcmp(s->header, hdr, OTA_HEADER_LEN) == 0) {
        ESP_LOGI(TAG, "resuming %s at %u/%u bytes", m.version, (unsigned)s->next,
                 (unsigned)m.image_len);
        return 0;
    }
    ota_core_reset(s, env);
    if (!env->begin(m.image_len)) {
        return CB_ATT_ERR_FLASH;
    }
    memcpy(s->header, hdr, OTA_HEADER_LEN);
    s->manifest = m;
    s->next = 0;
    mbedtls_sha256_init(&s->sha);
    mbedtls_sha256_starts(&s->sha, 0);
    s->active = true;
    ESP_LOGI(TAG, "receiving %s, %u bytes", m.version, (unsigned)m.image_len);
    return 0;
}

static int data(ota_state_t *s, const ota_env_t *env, const uint8_t *p, size_t len)
{
    if (!s->active || len < 4) {
        return s->active ? CB_ATT_ERR_BAD_FORMAT : CB_ATT_ERR_UPDATE_SEQUENCE;
    }
    size_t offset = be32(p);
    const uint8_t *bytes = p + 4;
    size_t n = len - 4;
    if (n == 0 || offset > s->manifest.image_len || n > s->manifest.image_len - offset) {
        return CB_ATT_ERR_BAD_FORMAT;
    }
    if (offset + n <= s->next) {
        return 0; /* already written: a resend after a lost reply */
    }
    if (offset != s->next) {
        return CB_ATT_ERR_UPDATE_SEQUENCE; /* the reply says where to continue */
    }
    if (!env->write(bytes, n)) {
        ota_core_reset(s, env);
        return CB_ATT_ERR_FLASH;
    }
    mbedtls_sha256_update(&s->sha, bytes, n);
    s->next += n;
    return 0;
}

static int finish(ota_state_t *s, const ota_env_t *env)
{
    if (!s->active || s->next != s->manifest.image_len) {
        return CB_ATT_ERR_UPDATE_SEQUENCE;
    }
    uint8_t hash[32];
    mbedtls_sha256_finish(&s->sha, hash);
    if (memcmp(hash, s->manifest.sha256, sizeof(hash)) != 0) {
        ESP_LOGW(TAG, "image doesn't match the signed hash");
        ota_core_reset(s, env);
        return CB_ATT_ERR_BAD_SIGNATURE;
    }
    if (!env->finish()) {
        ota_core_reset(s, env);
        return CB_ATT_ERR_FLASH;
    }
    mbedtls_sha256_free(&s->sha);
    s->active = false;
    s->done = true;
    ESP_LOGI(TAG, "%s verified and set to boot", s->manifest.version);
    return 0;
}

int ota_core_handle(ota_state_t *s, const ota_env_t *env, const uint8_t *msg, size_t len)
{
    int rc;
    if (len == 0) {
        rc = CB_ATT_ERR_BAD_FORMAT;
    } else if (s->done) {
        rc = CB_ATT_ERR_UPDATE_SEQUENCE; /* rebooting into the new image */
    } else if (msg[0] == CB_OTA_BEGIN) {
        rc = begin(s, env, msg + 1, len - 1);
    } else if (msg[0] == CB_OTA_DATA) {
        rc = data(s, env, msg + 1, len - 1);
    } else if (msg[0] == CB_OTA_FINISH && len == 1) {
        rc = finish(s, env);
    } else if (msg[0] == CB_OTA_ABORT && len == 1) {
        ota_core_reset(s, env);
        rc = 0;
    } else {
        rc = CB_ATT_ERR_BAD_FORMAT;
    }
    return reply(s, env, rc);
}
