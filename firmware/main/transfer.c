#include "transfer.h"

#include <string.h>

#include "esp_heap_caps.h"
#include "esp_log.h"
#include "freertos/FreeRTOS.h"
#include "freertos/queue.h"
#include "freertos/task.h"

static const char *TAG = "transfer";

#define PROGRESS_EVERY  (16 * 1024)

typedef struct {
    uint16_t id;
    uint8_t *buf;
    size_t len;
} job_t;

static transfer_callbacks_t s_cb;
static QueueHandle_t s_jobs;

/*
 * Transfer state. Only touched from the NimBLE host task (control, chunk and
 * disconnect callbacks all run there); the worker owns a buffer once queued.
 */
static bool     s_active;
static uint16_t s_id;
static uint8_t *s_buf;
static size_t   s_total;
static size_t   s_received;
static size_t   s_last_progress;
static bool     s_broken;   /* a chunk arrived out of order */

static uint16_t be16(const uint8_t *p) { return (uint16_t)(p[0] << 8 | p[1]); }

static uint32_t be32(const uint8_t *p)
{
    return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3];
}

static void notify_status(uint8_t op, uint16_t id, uint8_t status)
{
    uint8_t msg[4] = { op, id >> 8, id & 0xff, status };
    s_cb.notify(msg, sizeof(msg));
}

static void notify_progress(void)
{
    uint8_t msg[7] = { CB_CTRL_PROGRESS, s_id >> 8, s_id & 0xff,
                       s_received >> 24, s_received >> 16, s_received >> 8, s_received };
    s_cb.notify(msg, sizeof(msg));
    s_last_progress = s_received;
}

static void drop(void)
{
    if (s_buf) {
        /* The buffer holds ciphertext only, but don't leave it lying around. */
        memset(s_buf, 0, s_total);
        heap_caps_free(s_buf);
    }
    s_buf = NULL;
    s_active = false;
}

void transfer_reset(void)
{
    if (s_active) {
        ESP_LOGW(TAG, "transfer %u abandoned at %u/%u bytes", s_id, (unsigned)s_received,
                 (unsigned)s_total);
    }
    drop();
}

static void start(uint16_t id, uint32_t total)
{
    transfer_reset();  /* a new START replaces any unfinished transfer */

    if (total == 0 || total > TRANSFER_MAX_BYTES) {
        notify_status(CB_CTRL_STARTED, id, CB_ATT_ERR_TOO_LARGE);
        return;
    }
    s_buf = heap_caps_malloc(total, MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT);
    if (!s_buf) {
        ESP_LOGE(TAG, "no memory for %u bytes", (unsigned)total);
        notify_status(CB_CTRL_STARTED, id, CB_ATT_ERR_TOO_LARGE);
        return;
    }
    s_active = true;
    s_id = id;
    s_total = total;
    s_received = 0;
    s_last_progress = 0;
    s_broken = false;
    ESP_LOGI(TAG, "transfer %u started, %u bytes", id, (unsigned)total);
    notify_status(CB_CTRL_STARTED, id, 0);
}

static void end(uint16_t id)
{
    if (!s_active || id != s_id || s_broken || s_received != s_total) {
        ESP_LOGW(TAG, "transfer %u incomplete (%u/%u bytes%s)", id, (unsigned)s_received,
                 (unsigned)s_total, s_broken ? ", out of order" : "");
        transfer_reset();
        notify_status(CB_CTRL_RESULT, id, CB_ATT_ERR_TRANSFER_FAILED);
        return;
    }
    job_t job = { .id = id, .buf = s_buf, .len = s_total };
    s_buf = NULL;     /* the worker owns it now */
    s_active = false;
    if (xQueueSend(s_jobs, &job, 0) != pdTRUE) {
        heap_caps_free(job.buf);
        notify_status(CB_CTRL_RESULT, id, CB_ATT_ERR_QUEUE_FULL);
    }
}

void transfer_on_control(const uint8_t *data, size_t len)
{
    if (len >= 7 && data[0] == CB_CTRL_START) {
        start(be16(data + 1), be32(data + 3));
    } else if (len >= 3 && data[0] == CB_CTRL_END) {
        end(be16(data + 1));
    } else if (len >= 3 && data[0] == CB_CTRL_CANCEL) {
        if (s_active && be16(data + 1) == s_id) {
            ESP_LOGI(TAG, "transfer %u cancelled", s_id);
            drop();
        }
    }
}

void transfer_on_chunk(const uint8_t *data, size_t len)
{
    if (len < CB_CHUNK_HEADER_LEN || !s_active || be16(data + 1) != s_id) {
        return;  /* stale chunk from a cancelled transfer */
    }
    uint32_t offset = be32(data + 3);
    size_t n = len - CB_CHUNK_HEADER_LEN;

    /* BLE delivers in order, so anything else means a dropped chunk: fail at END. */
    if (offset != s_received || offset + n > s_total) {
        s_broken = true;
        return;
    }
    memcpy(s_buf + offset, data + CB_CHUNK_HEADER_LEN, n);
    s_received += n;
    if (s_received == s_total || s_received - s_last_progress >= PROGRESS_EVERY) {
        notify_progress();
    }
}

static void worker(void *arg)
{
    job_t job;
    for (;;) {
        xQueueReceive(s_jobs, &job, portMAX_DELAY);
        int rc = s_cb.deliver(job.buf, job.len);
        memset(job.buf, 0, job.len);  /* may hold decrypted content now */
        heap_caps_free(job.buf);
        ESP_LOGI(TAG, "transfer %u done (0x%02x)", job.id, rc);
        notify_status(CB_CTRL_RESULT, job.id, (uint8_t)rc);
    }
}

void transfer_init(const transfer_callbacks_t *cb)
{
    s_cb = *cb;
    s_jobs = xQueueCreate(1, sizeof(job_t));
    assert(s_jobs);
    xTaskCreatePinnedToCore(worker, "transfer", 6144, NULL, 4, NULL, 0);
}
