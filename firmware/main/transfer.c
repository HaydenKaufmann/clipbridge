#include "transfer.h"

#include <string.h>

#include "esp_heap_caps.h"
#include "esp_log.h"
#include "freertos/FreeRTOS.h"
#include "freertos/queue.h"
#include "freertos/task.h"

#include "transfer_core.h"

static const char *TAG = "transfer";

typedef struct {
    uint16_t id;
    uint8_t *buf;
    size_t len;
} job_t;

static transfer_callbacks_t s_cb;
static QueueHandle_t s_jobs;

/*
 * Only touched from the NimBLE host task (control, chunk and disconnect
 * callbacks all run there); the worker owns a buffer once it's queued.
 */
static transfer_state_t s_state;

static void *psram_alloc(size_t len)
{
    return heap_caps_malloc(len, MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT);
}

static void notify(const uint8_t *data, size_t len) { s_cb.notify(data, len); }

static bool submit(uint16_t id, uint8_t *buf, size_t len)
{
    job_t job = { .id = id, .buf = buf, .len = len };
    return xQueueSend(s_jobs, &job, 0) == pdTRUE;
}

static const transfer_env_t s_env = {
    .alloc = psram_alloc,
    .free = heap_caps_free,
    .notify = notify,
    .submit = submit,
};

void transfer_on_control(const uint8_t *data, size_t len)
{
    transfer_core_on_control(&s_state, &s_env, data, len);
}

void transfer_on_chunk(const uint8_t *data, size_t len)
{
    transfer_core_on_chunk(&s_state, &s_env, data, len);
}

void transfer_reset(void) { transfer_core_reset(&s_state, &s_env); }

static void worker(void *arg)
{
    job_t job;
    for (;;) {
        xQueueReceive(s_jobs, &job, portMAX_DELAY);
        int rc = s_cb.deliver(job.buf, job.len);
        memset(job.buf, 0, job.len); /* may hold decrypted content now */
        heap_caps_free(job.buf);
        ESP_LOGI(TAG, "transfer %u done (0x%02x)", job.id, rc);
        uint8_t msg[4] = { CB_CTRL_RESULT, (uint8_t)(job.id >> 8), (uint8_t)(job.id & 0xff),
                           (uint8_t)rc };
        s_cb.notify(msg, sizeof(msg));
    }
}

void transfer_init(const transfer_callbacks_t *cb)
{
    s_cb = *cb;
    s_jobs = xQueueCreate(1, sizeof(job_t));
    assert(s_jobs);
    xTaskCreatePinnedToCore(worker, "transfer", 6144, NULL, 4, NULL, 0);
}
