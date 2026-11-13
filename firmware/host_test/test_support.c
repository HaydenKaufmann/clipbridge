#include "test_support.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "mbedtls/gcm.h"
#include "unity.h"

size_t hex_decode(const char *hex, uint8_t *out, size_t max)
{
    size_t n = strlen(hex) / 2;
    TEST_ASSERT_TRUE_MESSAGE(n <= max, "hex value too long for buffer");
    for (size_t i = 0; i < n; i++) {
        unsigned v;
        TEST_ASSERT_EQUAL_INT(1, sscanf(hex + 2 * i, "%2x", &v));
        out[i] = (uint8_t)v;
    }
    return n;
}

/* The vectors file is flat {"key": "value" | number}, so a key lookup is enough. */
static const char *field(const char *json, const char *key, char *buf, size_t max)
{
    char pattern[64];
    snprintf(pattern, sizeof(pattern), "\"%s\":", key);
    const char *p = strstr(json, pattern);
    TEST_ASSERT_NOT_NULL_MESSAGE(p, key);
    p += strlen(pattern);
    while (*p == ' ') {
        p++;
    }
    size_t n = 0;
    if (*p == '"') {
        p++;
        while (p[n] && p[n] != '"') {
            n++;
        }
    } else {
        while (p[n] && p[n] != ',' && p[n] != '\n' && p[n] != '}') {
            n++;
        }
    }
    TEST_ASSERT_TRUE_MESSAGE(n < max, key);
    memcpy(buf, p, n);
    buf[n] = '\0';
    return buf;
}

const vectors_t *vectors(void)
{
    static vectors_t v;
    static int loaded;
    if (loaded) {
        return &v;
    }

    FILE *f = fopen(VECTORS_PATH, "rb");
    TEST_ASSERT_NOT_NULL_MESSAGE(f, "can't open " VECTORS_PATH);
    static char json[16384];
    size_t n = fread(json, 1, sizeof(json) - 1, f);
    fclose(f);
    json[n] = '\0';

    char buf[600];
#define HEX(name) hex_decode(field(json, #name, buf, sizeof(buf)), v.name, sizeof(v.name))
    HEX(dev_priv);
    HEX(app_priv);
    HEX(dev_pub);
    HEX(app_pub);
    HEX(shared);
    HEX(nd);
    HEX(na);
    HEX(commitment);
    HEX(session_key);
    HEX(pairing_id);
    HEX(app_fingerprint);
    v.message_len = HEX(message);
    HEX(reply_request_id);
    v.reply_message_len = HEX(reply_message);
    HEX(ota_priv);
    HEX(ota_pub);
    v.ota_image_len = HEX(ota_image);
    v.ota_file_len = HEX(ota_file);
    v.ota_security_version =
        (uint32_t)strtoul(field(json, "ota_security_version", buf, sizeof(buf)), NULL, 10);
    field(json, "ota_version", v.ota_version, sizeof(v.ota_version));
    v.reply_counter = strtoull(field(json, "reply_counter", buf, sizeof(buf)), NULL, 10);
    field(json, "reply_content", v.reply_content, sizeof(v.reply_content));
#undef HEX
    v.code = (uint32_t)strtoul(field(json, "code", buf, sizeof(buf)), NULL, 10);
    v.counter = strtoull(field(json, "counter", buf, sizeof(buf)), NULL, 10);
    field(json, "mime", v.mime, sizeof(v.mime));
    field(json, "content", v.content, sizeof(v.content));
    loaded = 1;
    return &v;
}

size_t encode_payload(const char *mime, const uint8_t *data, size_t len, uint8_t *out)
{
    size_t m = strlen(mime);
    out[0] = (uint8_t)m;
    memcpy(out + 1, mime, m);
    memcpy(out + 1 + m, data, len);
    return 1 + m + len;
}

size_t encrypt_message(const uint8_t key[32], uint64_t counter, const uint8_t *payload, size_t len,
                       uint8_t *out)
{
    uint8_t nonce[12] = { 0, 0, 0, 1 };
    out[0] = 0x02;
    for (int i = 0; i < 8; i++) {
        out[1 + i] = (uint8_t)(counter >> (56 - 8 * i));
        nonce[4 + i] = out[1 + i];
    }
    mbedtls_gcm_context gcm;
    mbedtls_gcm_init(&gcm);
    TEST_ASSERT_EQUAL_INT(0, mbedtls_gcm_setkey(&gcm, MBEDTLS_CIPHER_ID_AES, key, 256));
    TEST_ASSERT_EQUAL_INT(0, mbedtls_gcm_crypt_and_tag(&gcm, MBEDTLS_GCM_ENCRYPT, len, nonce,
                                                       sizeof(nonce), out, 9, payload, out + 9, 16,
                                                       out + 9 + len));
    mbedtls_gcm_free(&gcm);
    return 9 + len + 16;
}
