#include "agent_link.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "esp_app_desc.h"
#include "esp_heap_caps.h"
#include "esp_log.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
#include "freertos/stream_buffer.h"
#include "freertos/task.h"
#include "mbedtls/base64.h"

static const char *TAG = "agent";

#define PREFIX         "#CB1 "
#define PRESENCE_MS    5000
#define RX_BUFFER_SIZE 16384 /* room for CLIPBOARD replies arriving at USB speed */
/* Longest agent -> dongle line: a CLIPBOARD reply of CB_REPLY_MAX bytes in base64. */
#define MAX_LINE       (4 * (CB_REPLY_MAX / 3 + 1) + 128)
#define CLIP_SLICE     768 /* bytes encoded per base64 step; multiple of 3 */
#define GET_TIMEOUT_MS 3000

static StreamBufferHandle_t s_rx;
static agent_presence_cb_t s_on_presence;
static volatile TickType_t s_last_hello;
static volatile bool s_present;
static volatile bool s_shows_pair_code; /* the agent's HELLO listed "paircode" */
static uint32_t s_next_id = 1;
static SemaphoreHandle_t s_send_lock;
static agent_clip_reply_cb_t s_on_reply;

/* The clipboard request waiting for an answer (agent task and NimBLE task). */
static portMUX_TYPE s_pending_lock = portMUX_INITIALIZER_UNLOCKED;
static bool s_pending;
static uint8_t s_pending_id[CB_REQ_ID_LEN];
static TickType_t s_pending_since;

bool agent_link_present(void) { return s_present; }

static void write_line(const char *line, size_t len);

bool agent_link_show_pair_code(uint32_t code)
{
    if (!s_present || !s_shows_pair_code) {
        return false;
    }
    char line[32];
    int n = snprintf(line, sizeof(line), PREFIX "PAIRCODE %06lu\n", (unsigned long)code);
    xSemaphoreTake(s_send_lock, portMAX_DELAY);
    write_line(line, n);
    xSemaphoreGive(s_send_lock);
    return true;
}

void agent_link_pair_done(void)
{
    if (!s_present || !s_shows_pair_code) {
        return;
    }
    xSemaphoreTake(s_send_lock, portMAX_DELAY);
    write_line(PREFIX "PAIRDONE\n", strlen(PREFIX "PAIRDONE\n"));
    xSemaphoreGive(s_send_lock);
}

void agent_link_rx(const uint8_t *data, size_t len)
{
    /* Drops bytes if the task falls behind; HELLO repeats, so nothing is lost for good. */
    xStreamBufferSend(s_rx, data, len, 0);
}

/* One whole line per fwrite: stdout's lock keeps it from interleaving with log lines. */
static void write_line(const char *line, size_t len)
{
    fwrite(line, 1, len, stdout);
    fflush(stdout);
}

bool agent_link_send_clip(const char *mime, const uint8_t *data, size_t len)
{
    if (!s_present) {
        return false;
    }
    /* Encode in slices that are a multiple of 3 bytes, so there's no padding mid-line. */
    static char b64[4 * (CLIP_SLICE / 3) + 1];

    xSemaphoreTake(s_send_lock, portMAX_DELAY);
    uint32_t id = s_next_id++;
    bool ok = true;

    /* Hold stdout for the whole line so log output can't land in the middle of it. */
    flockfile(stdout);
    fprintf(stdout, PREFIX "CLIP %lu %s ", (unsigned long)id, mime);
    for (size_t off = 0; off < len && ok; off += CLIP_SLICE) {
        size_t n = len - off < CLIP_SLICE ? len - off : CLIP_SLICE;
        size_t olen = 0;
        ok = mbedtls_base64_encode((unsigned char *)b64, sizeof(b64), &olen, data + off, n) == 0;
        if (ok) {
            fwrite(b64, 1, olen, stdout);
        }
    }
    fputc('\n', stdout);
    fflush(stdout);
    funlockfile(stdout);

    memset(b64, 0, sizeof(b64));
    xSemaphoreGive(s_send_lock);

    if (!ok) {
        ESP_LOGE(TAG, "base64 encode failed");
        return false;
    }
    ESP_LOGI(TAG, "sent clip %lu (%s, %u bytes) to agent", (unsigned long)id, mime, (unsigned)len);
    return true;
}

/* Sends "<verb> <request id hex>[ <base64 body>]" and makes it the pending request. */
static bool send_request_with(const char *verb, const uint8_t id[CB_REQ_ID_LEN],
                              const uint8_t *body, size_t body_len)
{
    if (!s_present) {
        return false;
    }
    size_t cap = 64 + (body ? 4 * (body_len / 3 + 1) + 2 : 0);
    char *line = malloc(cap);
    if (!line) {
        return false;
    }
    int n = snprintf(line, cap, PREFIX "%s ", verb);
    for (int i = 0; i < CB_REQ_ID_LEN; i++) {
        n += snprintf(line + n, cap - n, "%02x", id[i]);
    }
    if (body) {
        size_t olen = 0;
        line[n++] = ' ';
        if (mbedtls_base64_encode((unsigned char *)line + n, cap - n, &olen, body, body_len) != 0) {
            free(line);
            return false;
        }
        n += (int)olen;
    }
    line[n++] = '\n';

    portENTER_CRITICAL(&s_pending_lock);
    memcpy(s_pending_id, id, CB_REQ_ID_LEN);
    s_pending_since = xTaskGetTickCount();
    s_pending = true;
    portEXIT_CRITICAL(&s_pending_lock);

    xSemaphoreTake(s_send_lock, portMAX_DELAY);
    write_line(line, n);
    xSemaphoreGive(s_send_lock);
    free(line);
    ESP_LOGI(TAG, "sent %s to the agent", verb);
    return true;
}

static bool send_request(const char *verb, const uint8_t id[CB_REQ_ID_LEN])
{
    return send_request_with(verb, id, NULL, 0);
}

bool agent_link_request_clip(const uint8_t id[CB_REQ_ID_LEN]) { return send_request("GET", id); }

bool agent_link_request_ping(const uint8_t id[CB_REQ_ID_LEN]) { return send_request("PING", id); }

bool agent_link_request_run(const uint8_t id[CB_REQ_ID_LEN], const uint8_t *json, size_t len)
{
    return send_request_with("RUN", id, json, len);
}

/* Takes the pending request if `id` (hex) is the one waiting. */
static bool take_pending(const char *hex, uint8_t id[CB_REQ_ID_LEN])
{
    if (strlen(hex) != 2 * CB_REQ_ID_LEN) {
        return false;
    }
    for (int i = 0; i < CB_REQ_ID_LEN; i++) {
        unsigned v;
        if (sscanf(hex + 2 * i, "%2x", &v) != 1) {
            return false;
        }
        id[i] = (uint8_t)v;
    }
    bool match = false;
    portENTER_CRITICAL(&s_pending_lock);
    if (s_pending && memcmp(id, s_pending_id, CB_REQ_ID_LEN) == 0) {
        s_pending = false;
        match = true;
    }
    portEXIT_CRITICAL(&s_pending_lock);
    return match;
}

/* Decodes a reply's base64 data and passes it on as `mime`. */
static void reply_with(const uint8_t id[CB_REQ_ID_LEN], const char *mime, const char *b64);

/* RUNOUT <id> <base64 json> */
static void handle_runout(char *args)
{
    char *save = NULL;
    const char *id_hex = strtok_r(args, " ", &save);
    const char *b64 = strtok_r(NULL, " ", &save);
    uint8_t id[CB_REQ_ID_LEN];
    if (!id_hex || !take_pending(id_hex, id)) {
        ESP_LOGW(TAG, "ignored a run reply nobody asked for");
        return;
    }
    reply_with(id, CB_MIME_RUNOUT, b64);
}

/* CLIPBOARD <id> <mime> <base64> */
static void handle_clipboard(char *args)
{
    char *save = NULL;
    const char *id_hex = strtok_r(args, " ", &save);
    const char *mime = strtok_r(NULL, " ", &save);
    const char *b64 = strtok_r(NULL, " ", &save);
    uint8_t id[CB_REQ_ID_LEN];
    if (!id_hex || !mime || !take_pending(id_hex, id)) {
        ESP_LOGW(TAG, "ignored a clipboard reply nobody asked for");
        return;
    }
    reply_with(id, mime, b64);
}

static void reply_with(const uint8_t id[CB_REQ_ID_LEN], const char *mime, const char *b64)
{
    if (strlen(mime) > CB_MIME_MAX) {
        s_on_reply(id, CB_ATT_ERR_BAD_FORMAT, NULL, NULL, 0);
        return;
    }
    size_t b64_len = b64 ? strlen(b64) : 0;
    uint8_t *data = heap_caps_malloc(CB_REPLY_MAX, MALLOC_CAP_SPIRAM);
    size_t len = 0;
    int rc =
        data ? mbedtls_base64_decode(data, CB_REPLY_MAX, &len, (const unsigned char *)b64, b64_len)
             : -1;
    if (rc != 0) {
        heap_caps_free(data);
        s_on_reply(id,
                   rc == MBEDTLS_ERR_BASE64_BUFFER_TOO_SMALL ? CB_ATT_ERR_TOO_LARGE
                                                             : CB_ATT_ERR_BAD_FORMAT,
                   NULL, NULL, 0);
        return;
    }
    ESP_LOGI(TAG, "agent replied (%s, %u bytes)", mime, (unsigned)len);
    s_on_reply(id, 0, mime, data, len);
}

/* NONE <id> <reason> */
static void handle_none(char *args)
{
    char *save = NULL;
    const char *id_hex = strtok_r(args, " ", &save);
    const char *reason = strtok_r(NULL, "", &save);
    uint8_t id[CB_REQ_ID_LEN];
    if (id_hex && take_pending(id_hex, id)) {
        ESP_LOGI(TAG, "agent has nothing to send (%s)", reason ? reason : "no reason");
        s_on_reply(id, CB_ATT_ERR_CLIP_EMPTY, NULL, NULL, 0);
    }
}

/* PONG <id> <identity> */
static void handle_pong(char *args)
{
    char *save = NULL;
    const char *id_hex = strtok_r(args, " ", &save);
    const char *identity = strtok_r(NULL, "", &save);
    uint8_t id[CB_REQ_ID_LEN];
    if (!id_hex || !take_pending(id_hex, id)) {
        ESP_LOGW(TAG, "ignored a pong nobody asked for");
        return;
    }
    size_t len = identity ? strnlen(identity, 128) : 0;
    uint8_t *data = malloc(len ? len : 1);
    if (!data) {
        s_on_reply(id, CB_ATT_ERR_TRANSFER_FAILED, NULL, NULL, 0);
        return;
    }
    memcpy(data, identity ? identity : "", len);
    ESP_LOGI(TAG, "agent answered the ping");
    s_on_reply(id, 0, CB_MIME_PONG, data, len);
}

static void check_timeout(void)
{
    uint8_t id[CB_REQ_ID_LEN];
    bool expired = false;
    portENTER_CRITICAL(&s_pending_lock);
    if (s_pending && xTaskGetTickCount() - s_pending_since > pdMS_TO_TICKS(GET_TIMEOUT_MS)) {
        s_pending = false;
        memcpy(id, s_pending_id, CB_REQ_ID_LEN);
        expired = true;
    }
    portEXIT_CRITICAL(&s_pending_lock);
    if (expired) {
        ESP_LOGW(TAG, "agent didn't send its clipboard in time");
        s_on_reply(id, CB_ATT_ERR_TRANSFER_FAILED, NULL, NULL, 0);
    }
}

static void handle_line(char *line)
{
    if (strncmp(line, PREFIX, strlen(PREFIX)) != 0) {
        return; /* e.g. a terminal user typing into the console */
    }
    char *cmd = line + strlen(PREFIX);

    if (strncmp(cmd, "HELLO", 5) == 0) {
        s_last_hello = xTaskGetTickCount();
        /* HELLO <version> [capability ...]; older agents send just the version. */
        bool shows = false;
        for (const char *w = strchr(cmd, ' '); w; w = strchr(w + 1, ' ')) {
            if (strncmp(w + 1, "paircode", 8) == 0 && (w[9] == ' ' || w[9] == '\0')) {
                shows = true;
            }
        }
        s_shows_pair_code = shows;
        if (!s_present) {
            ESP_LOGI(TAG, "agent connected (%s)", cmd[5] == ' ' ? cmd + 6 : "unknown version");
        }
        char reply[64];
        int n =
            snprintf(reply, sizeof(reply), PREFIX "READY %s\n", esp_app_get_description()->version);
        write_line(reply, n);
    } else if (strncmp(cmd, "ACK ", 4) == 0) {
        ESP_LOGI(TAG, "agent set clipboard for clip %s", cmd + 4);
    } else if (strncmp(cmd, "NAK ", 4) == 0) {
        ESP_LOGW(TAG, "agent failed clip %s", cmd + 4);
    } else if (strncmp(cmd, "CLIPBOARD ", 10) == 0) {
        handle_clipboard(cmd + 10);
    } else if (strncmp(cmd, "NONE ", 5) == 0) {
        handle_none(cmd + 5);
    } else if (strncmp(cmd, "PONG ", 5) == 0) {
        handle_pong(cmd + 5);
    } else if (strncmp(cmd, "RUNOUT ", 7) == 0) {
        handle_runout(cmd + 7);
    }
}

static void set_present(bool present)
{
    if (present == s_present) {
        return;
    }
    s_present = present;
    if (!present) {
        ESP_LOGI(TAG, "agent gone, back to typing");
    }
    if (s_on_presence) {
        s_on_presence(present);
    }
}

static void agent_task(void *arg)
{
    char *line = heap_caps_malloc(MAX_LINE, MALLOC_CAP_SPIRAM);
    assert(line);
    size_t len = 0;
    bool overflow = false;
    uint8_t buf[512];

    for (;;) {
        size_t n = xStreamBufferReceive(s_rx, buf, sizeof(buf), pdMS_TO_TICKS(200));
        for (size_t i = 0; i < n; i++) {
            char c = (char)buf[i];
            if (c == '\n' || c == '\r') {
                if (len > 0 && !overflow) {
                    line[len] = '\0';
                    handle_line(line);
                }
                len = 0;
                overflow = false;
            } else if (len < MAX_LINE - 1) {
                line[len++] = c;
            } else {
                overflow = true;
            }
        }

        bool fresh =
            s_last_hello != 0 && xTaskGetTickCount() - s_last_hello < pdMS_TO_TICKS(PRESENCE_MS);
        set_present(fresh);
        check_timeout();
    }
}

void agent_link_init(agent_presence_cb_t on_presence, agent_clip_reply_cb_t on_reply)
{
    s_on_presence = on_presence;
    s_on_reply = on_reply;
    s_rx = xStreamBufferCreate(RX_BUFFER_SIZE, 1);
    s_send_lock = xSemaphoreCreateMutex();
    assert(s_rx && s_send_lock);
    xTaskCreatePinnedToCore(agent_task, "agent", 4096, NULL, 4, NULL, 1);
}
