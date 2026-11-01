#include "agent_link.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "esp_app_desc.h"
#include "esp_log.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
#include "freertos/stream_buffer.h"
#include "freertos/task.h"
#include "mbedtls/base64.h"

static const char *TAG = "agent";

#define PREFIX            "#CB1 "
#define PRESENCE_MS       5000
#define RX_BUFFER_SIZE    1024
#define MAX_LINE          128   /* agent -> dongle lines are short */
#define CLIP_SLICE        768   /* bytes encoded per base64 step; multiple of 3 */

static StreamBufferHandle_t s_rx;
static agent_presence_cb_t s_on_presence;
static volatile TickType_t s_last_hello;
static volatile bool s_present;
static uint32_t s_next_id = 1;
static SemaphoreHandle_t s_send_lock;

bool agent_link_present(void)
{
    return s_present;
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

static void handle_line(char *line)
{
    if (strncmp(line, PREFIX, strlen(PREFIX)) != 0) {
        return; /* e.g. a terminal user typing into the console */
    }
    char *cmd = line + strlen(PREFIX);

    if (strncmp(cmd, "HELLO", 5) == 0) {
        s_last_hello = xTaskGetTickCount();
        if (!s_present) {
            ESP_LOGI(TAG, "agent connected (%s)", cmd[5] == ' ' ? cmd + 6 : "unknown version");
        }
        char reply[64];
        int n = snprintf(reply, sizeof(reply), PREFIX "READY %s\n",
                         esp_app_get_description()->version);
        write_line(reply, n);
    } else if (strncmp(cmd, "ACK ", 4) == 0) {
        ESP_LOGI(TAG, "agent set clipboard for clip %s", cmd + 4);
    } else if (strncmp(cmd, "NAK ", 4) == 0) {
        ESP_LOGW(TAG, "agent failed clip %s", cmd + 4);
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
    char line[MAX_LINE];
    size_t len = 0;
    bool overflow = false;
    uint8_t buf[64];

    for (;;) {
        size_t n = xStreamBufferReceive(s_rx, buf, sizeof(buf), pdMS_TO_TICKS(500));
        for (size_t i = 0; i < n; i++) {
            char c = (char)buf[i];
            if (c == '\n' || c == '\r') {
                if (len > 0 && !overflow) {
                    line[len] = '\0';
                    handle_line(line);
                }
                len = 0;
                overflow = false;
            } else if (len < sizeof(line) - 1) {
                line[len++] = c;
            } else {
                overflow = true;
            }
        }

        bool fresh = s_last_hello != 0 &&
                     xTaskGetTickCount() - s_last_hello < pdMS_TO_TICKS(PRESENCE_MS);
        set_present(fresh);
    }
}

void agent_link_init(agent_presence_cb_t on_presence)
{
    s_on_presence = on_presence;
    s_rx = xStreamBufferCreate(RX_BUFFER_SIZE, 1);
    s_send_lock = xSemaphoreCreateMutex();
    assert(s_rx && s_send_lock);
    xTaskCreatePinnedToCore(agent_task, "agent", 4096, NULL, 4, NULL, 1);
}
