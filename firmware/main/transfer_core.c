#include "transfer_core.h"

#include <string.h>

#include "cb_log.h"

static const char *TAG = "transfer";

static uint16_t be16(const uint8_t *p) { return (uint16_t)(p[0] << 8 | p[1]); }

static uint32_t be32(const uint8_t *p)
{
    return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3];
}

static void notify_status(const transfer_env_t *env, uint8_t op, uint16_t id, uint8_t status)
{
    uint8_t msg[4] = { op, (uint8_t)(id >> 8), (uint8_t)(id & 0xff), status };
    env->notify(msg, sizeof(msg));
}

static void notify_progress(transfer_state_t *t, const transfer_env_t *env)
{
    uint32_t r = (uint32_t)t->received;
    uint8_t msg[7] = { CB_CTRL_PROGRESS,   (uint8_t)(t->id >> 8), (uint8_t)(t->id & 0xff),
                       (uint8_t)(r >> 24), (uint8_t)(r >> 16),    (uint8_t)(r >> 8),
                       (uint8_t)r };
    env->notify(msg, sizeof(msg));
    t->last_progress = t->received;
}

static void drop(transfer_state_t *t, const transfer_env_t *env)
{
    if (t->buf) {
        /* The buffer holds ciphertext only, but don't leave it lying around. */
        memset(t->buf, 0, t->total);
        env->free(t->buf);
    }
    t->buf = NULL;
    t->active = false;
}

void transfer_core_reset(transfer_state_t *t, const transfer_env_t *env)
{
    if (t->active) {
        ESP_LOGW(TAG, "transfer %u abandoned at %u/%u bytes", t->id, (unsigned)t->received,
                 (unsigned)t->total);
    }
    drop(t, env);
}

static void start(transfer_state_t *t, const transfer_env_t *env, uint16_t id, uint32_t total)
{
    transfer_core_reset(t, env); /* a new START replaces any unfinished transfer */

    if (total == 0 || total > TRANSFER_MAX_BYTES) {
        notify_status(env, CB_CTRL_STARTED, id, CB_ATT_ERR_TOO_LARGE);
        return;
    }
    t->buf = env->alloc(total);
    if (!t->buf) {
        ESP_LOGE(TAG, "no memory for %u bytes", (unsigned)total);
        notify_status(env, CB_CTRL_STARTED, id, CB_ATT_ERR_TOO_LARGE);
        return;
    }
    t->active = true;
    t->id = id;
    t->total = total;
    t->received = 0;
    t->last_progress = 0;
    t->broken = false;
    ESP_LOGI(TAG, "transfer %u started, %u bytes", id, (unsigned)total);
    notify_status(env, CB_CTRL_STARTED, id, 0);
}

static void end(transfer_state_t *t, const transfer_env_t *env, uint16_t id)
{
    if (!t->active || id != t->id || t->broken || t->received != t->total) {
        ESP_LOGW(TAG, "transfer %u incomplete (%u/%u bytes%s)", id, (unsigned)t->received,
                 (unsigned)t->total, t->broken ? ", out of order" : "");
        /* END for some other transfer doesn't cancel the one in progress. */
        if (t->active && id == t->id) {
            transfer_core_reset(t, env);
        }
        notify_status(env, CB_CTRL_RESULT, id, CB_ATT_ERR_TRANSFER_FAILED);
        return;
    }
    uint8_t *buf = t->buf;
    size_t len = t->total;
    t->buf = NULL; /* the deliverer owns it now */
    t->active = false;
    if (!env->submit(id, buf, len)) {
        memset(buf, 0, len);
        env->free(buf);
        notify_status(env, CB_CTRL_RESULT, id, CB_ATT_ERR_QUEUE_FULL);
    }
}

void transfer_core_on_control(transfer_state_t *t, const transfer_env_t *env, const uint8_t *data,
                              size_t len)
{
    if (len >= 7 && data[0] == CB_CTRL_START) {
        start(t, env, be16(data + 1), be32(data + 3));
    } else if (len >= 3 && data[0] == CB_CTRL_END) {
        end(t, env, be16(data + 1));
    } else if (len >= 3 && data[0] == CB_CTRL_CANCEL) {
        if (t->active && be16(data + 1) == t->id) {
            ESP_LOGI(TAG, "transfer %u cancelled", t->id);
            drop(t, env);
        }
    }
}

void transfer_core_on_chunk(transfer_state_t *t, const transfer_env_t *env, const uint8_t *data,
                            size_t len)
{
    if (len < CB_CHUNK_HEADER_LEN || !t->active || be16(data + 1) != t->id) {
        return; /* stale chunk from a cancelled transfer */
    }
    uint32_t offset = be32(data + 3);
    size_t n = len - CB_CHUNK_HEADER_LEN;

    /* BLE delivers in order, so anything else means a dropped chunk: fail at END. */
    if (offset != t->received || n > t->total - t->received) {
        t->broken = true;
        return;
    }
    memcpy(t->buf + offset, data + CB_CHUNK_HEADER_LEN, n);
    t->received += n;
    if (t->received == t->total || t->received - t->last_progress >= TRANSFER_PROGRESS_EVERY) {
        notify_progress(t, env);
    }
}
