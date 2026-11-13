#include "ble_clipboard.h"

#include <stdio.h>
#include <string.h>

#include "esp_app_desc.h"
#include "esp_log.h"
#include "freertos/FreeRTOS.h"
#include "host/ble_hs.h"
#include "host/util/util.h"
#include "nimble/nimble_port.h"
#include "nimble/nimble_port_freertos.h"
#include "services/gap/ble_svc_gap.h"
#include "services/gatt/ble_svc_gatt.h"
#include "version_info.h"

static const char *TAG = "ble";

/* Base 7a1cXXXX-5e2b-4c6d-9f3a-1b2c3d4e5f60, stored little-endian. */
#define CB_UUID(short_id)                                                                    \
    BLE_UUID128_INIT(0x60, 0x5f, 0x4e, 0x3d, 0x2c, 0x1b, 0x3a, 0x9f, 0x6d, 0x4c, 0x2b, 0x5e, \
                     ((short_id) & 0xff), (((short_id) >> 8) & 0xff), 0x1c, 0x7a)

static const ble_uuid128_t s_svc_uuid = CB_UUID(0x1000);
static const ble_uuid128_t s_clip_uuid = CB_UUID(0x0001);
static const ble_uuid128_t s_control_uuid = CB_UUID(0x0002);
static const ble_uuid128_t s_status_uuid = CB_UUID(0x0003);
static const ble_uuid128_t s_read_uuid = CB_UUID(0x0004);
static const ble_uuid128_t s_version_uuid = CB_UUID(0x0005);
static const ble_uuid128_t s_crypto_svc_uuid = CB_UUID(0x1001);
static const ble_uuid128_t s_kx_uuid = CB_UUID(0x0010);
static const ble_uuid128_t s_nonce_uuid = CB_UUID(0x0011);
static const ble_uuid128_t s_pair_uuid = CB_UUID(0x0012);

#define CB_MAX_WRITE 512

static uint8_t s_own_addr_type;
static char s_name[CB_NAME_MAX + 1] = "ClipBridge";
static bool s_gap_ready;
static volatile bool s_advertised; /* advertising has started at least once */
static uint16_t s_conn_handle = BLE_HS_CONN_HANDLE_NONE;
static uint16_t s_control_val_handle;
static uint16_t s_status_val_handle;
static uint16_t s_read_val_handle;
static volatile bool s_read_subscribed;
static uint16_t s_nonce_val_handle;
static uint16_t s_pair_val_handle;
static bool s_control_subscribed;
static bool s_status_subscribed;
static bool s_nonce_subscribed;
static bool s_pair_subscribed;

/* Characteristic values; set from other tasks, read from the host task. */
static portMUX_TYPE s_value_lock = portMUX_INITIALIZER_UNLOCKED;
static cb_status_t s_status = {
    .version = CB_STATUS_PROTO_VERSION,
    .usb_state = CB_USB_DISCONNECTED,
    .mode = CB_MODE_HID,
    .error = 0,
};
static uint8_t s_counter_be[8];
static uint8_t s_pair_status[CB_PAIR_STATUS_LEN];
/* Set once in ble_clipboard_init(), before the host task starts; read-only after. */
static uint8_t s_version[CB_VERSION_MAX_LEN];
static size_t s_version_len;

static cb_ble_callbacks_t s_cb;

static void start_advertising(void);

/* Ask for a fast link: big packets, 2M PHY, short connection interval. All
   best-effort; the phone has the final say. */
static void request_fast_link(uint16_t conn)
{
    ble_hs_hci_util_set_data_len(conn, 251, 2120);
    ble_gap_set_prefered_le_phy(conn, BLE_GAP_LE_PHY_2M_MASK, BLE_GAP_LE_PHY_2M_MASK, 0);
    const struct ble_gap_upd_params params = {
        .itvl_min = 12, /* 15 ms (1.25 ms units), iOS minimum */
        .itvl_max = 24, /* 30 ms */
        .latency = 0,
        .supervision_timeout = 400, /* 4 s (10 ms units) */
    };
    int rc = ble_gap_update_params(conn, &params);
    if (rc != 0) {
        ESP_LOGW(TAG, "conn param update rc=%d", rc);
    }
}

static int read_write_flat(struct ble_gatt_access_ctxt *ctxt, uint8_t *buf, uint16_t *len)
{
    uint16_t om_len = OS_MBUF_PKTLEN(ctxt->om);
    if (om_len > CB_MAX_WRITE) {
        return BLE_ATT_ERR_INVALID_ATTR_VALUE_LEN;
    }
    if (ble_hs_mbuf_to_flat(ctxt->om, buf, CB_MAX_WRITE, len) != 0) {
        return BLE_ATT_ERR_UNLIKELY;
    }
    return 0;
}

/* Largest value served by append_locked(); every one must fit. */
#define VALUE_COPY_MAX 32
_Static_assert(sizeof(cb_status_t) <= VALUE_COPY_MAX, "status too big to copy");
_Static_assert(CB_PAIR_STATUS_LEN <= VALUE_COPY_MAX, "pairing status too big to copy");

static int append_locked(struct ble_gatt_access_ctxt *ctxt, const void *value, size_t len)
{
    uint8_t copy[VALUE_COPY_MAX];
    assert(len <= sizeof(copy));
    portENTER_CRITICAL(&s_value_lock);
    memcpy(copy, value, len);
    portEXIT_CRITICAL(&s_value_lock);
    return os_mbuf_append(ctxt->om, copy, len) == 0 ? 0 : BLE_ATT_ERR_INSUFFICIENT_RES;
}

static int gatt_access(uint16_t conn_handle, uint16_t attr_handle,
                       struct ble_gatt_access_ctxt *ctxt, void *arg)
{
    static uint8_t buf[CB_MAX_WRITE];
    uint16_t len = 0;
    int rc;

    const ble_uuid_t *uuid = ctxt->chr->uuid;
    bool is_write = ctxt->op == BLE_GATT_ACCESS_OP_WRITE_CHR;
    bool is_read = ctxt->op == BLE_GATT_ACCESS_OP_READ_CHR;

    if (ble_uuid_cmp(uuid, &s_clip_uuid.u) == 0 && is_write) {
        if ((rc = read_write_flat(ctxt, buf, &len)) != 0) {
            return rc;
        }
        return s_cb.on_clipboard ? s_cb.on_clipboard(buf, len) : 0;
    }

    if (ble_uuid_cmp(uuid, &s_control_uuid.u) == 0 && is_write) {
        if ((rc = read_write_flat(ctxt, buf, &len)) != 0) {
            return rc;
        }
        if (s_cb.on_control) {
            s_cb.on_control(buf, len);
        }
        return 0;
    }

    if (ble_uuid_cmp(uuid, &s_status_uuid.u) == 0 && is_read) {
        return append_locked(ctxt, &s_status, sizeof(s_status));
    }

    if (ble_uuid_cmp(uuid, &s_version_uuid.u) == 0 && is_read) {
        return os_mbuf_append(ctxt->om, s_version, s_version_len) == 0
                   ? 0
                   : BLE_ATT_ERR_INSUFFICIENT_RES;
    }

    if (ble_uuid_cmp(uuid, &s_kx_uuid.u) == 0) {
        if (is_read) {
            uint8_t out[CB_KX_MAX_LEN];
            size_t n = s_cb.on_key_read ? s_cb.on_key_read(out) : 0;
            return os_mbuf_append(ctxt->om, out, n) == 0 ? 0 : BLE_ATT_ERR_INSUFFICIENT_RES;
        }
        if (is_write) {
            if ((rc = read_write_flat(ctxt, buf, &len)) != 0) {
                return rc;
            }
            return s_cb.on_key_write ? s_cb.on_key_write(buf, len) : BLE_ATT_ERR_UNLIKELY;
        }
    }

    if (ble_uuid_cmp(uuid, &s_nonce_uuid.u) == 0 && is_read) {
        return append_locked(ctxt, s_counter_be, sizeof(s_counter_be));
    }

    if (ble_uuid_cmp(uuid, &s_pair_uuid.u) == 0 && is_read) {
        return append_locked(ctxt, s_pair_status, sizeof(s_pair_status));
    }

    return BLE_ATT_ERR_UNLIKELY;
}

static const struct ble_gatt_svc_def s_gatt_svcs[] = {
    {
        .type = BLE_GATT_SVC_TYPE_PRIMARY,
        .uuid = &s_svc_uuid.u,
        .characteristics =
            (struct ble_gatt_chr_def[]){
                {
                    .uuid = &s_clip_uuid.u,
                    .access_cb = gatt_access,
                    /* Whole messages use write-with-response to get error codes back;
                   transfer chunks use write-without-response for throughput. */
                    .flags = BLE_GATT_CHR_F_WRITE | BLE_GATT_CHR_F_WRITE_NO_RSP,
                },
                {
                    .uuid = &s_control_uuid.u,
                    .access_cb = gatt_access,
                    .flags = BLE_GATT_CHR_F_WRITE | BLE_GATT_CHR_F_NOTIFY,
                    .val_handle = &s_control_val_handle,
                },
                {
                    .uuid = &s_status_uuid.u,
                    .access_cb = gatt_access,
                    .flags = BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_NOTIFY,
                    .val_handle = &s_status_val_handle,
                },
                {
                    .uuid = &s_read_uuid.u,
                    .access_cb = gatt_access,
                    .flags = BLE_GATT_CHR_F_NOTIFY,
                    .val_handle = &s_read_val_handle,
                },
                {
                    /* Readable before pairing so the app can spot a version mismatch first. */
                    .uuid = &s_version_uuid.u,
                    .access_cb = gatt_access,
                    .flags = BLE_GATT_CHR_F_READ,
                },
                { 0 },
            },
    },
    {
        .type = BLE_GATT_SVC_TYPE_PRIMARY,
        .uuid = &s_crypto_svc_uuid.u,
        .characteristics =
            (struct ble_gatt_chr_def[]){
                {
                    .uuid = &s_kx_uuid.u,
                    .access_cb = gatt_access,
                    .flags = BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_WRITE,
                },
                {
                    .uuid = &s_nonce_uuid.u,
                    .access_cb = gatt_access,
                    .flags = BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_NOTIFY,
                    .val_handle = &s_nonce_val_handle,
                },
                {
                    .uuid = &s_pair_uuid.u,
                    .access_cb = gatt_access,
                    .flags = BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_NOTIFY,
                    .val_handle = &s_pair_val_handle,
                },
                { 0 },
            },
    },
    { 0 },
};

static void notify(uint16_t val_handle, bool subscribed, const void *data, size_t len)
{
    if (s_conn_handle == BLE_HS_CONN_HANDLE_NONE || !subscribed) {
        return;
    }
    struct os_mbuf *om = ble_hs_mbuf_from_flat(data, len);
    if (!om) {
        ESP_LOGW(TAG, "notify: out of mbufs");
        return;
    }
    int rc = ble_gatts_notify_custom(s_conn_handle, val_handle, om);
    if (rc != 0) {
        ESP_LOGW(TAG, "notify failed rc=%d", rc);
    }
}

bool ble_clipboard_send_reply(const uint8_t *msg, size_t len)
{
    uint8_t frame[CB_READ_HEADER_LEN + 512];
    size_t off = 0;
    while (off < len) {
        uint16_t conn = s_conn_handle;
        if (conn == BLE_HS_CONN_HANDLE_NONE || !s_read_subscribed) {
            return false;
        }
        size_t room = ble_att_mtu(conn) - 3 - CB_READ_HEADER_LEN;
        if (room > sizeof(frame) - CB_READ_HEADER_LEN) {
            room = sizeof(frame) - CB_READ_HEADER_LEN;
        }
        size_t n = len - off < room ? len - off : room;
        frame[0] = off + n == len ? CB_READ_LAST : CB_READ_PART;
        for (int i = 0; i < 4; i++) {
            frame[1 + i] = (uint8_t)(off >> (24 - 8 * i));
        }
        memcpy(frame + CB_READ_HEADER_LEN, msg + off, n);

        /* Out of buffers means the link is busy: wait for notifications to drain. */
        struct os_mbuf *om = ble_hs_mbuf_from_flat(frame, CB_READ_HEADER_LEN + n);
        int rc = om ? ble_gatts_notify_custom(conn, s_read_val_handle, om) : BLE_HS_ENOMEM;
        if (rc == BLE_HS_ENOMEM) {
            vTaskDelay(pdMS_TO_TICKS(10));
            continue;
        }
        if (rc != 0) {
            ESP_LOGW(TAG, "reply notify failed rc=%d", rc);
            return false;
        }
        off += n;
    }
    return true;
}

void ble_clipboard_send_reply_error(const uint8_t id[CB_REQ_ID_LEN], uint8_t err)
{
    uint8_t frame[1 + CB_REQ_ID_LEN + 1];
    frame[0] = CB_READ_ERROR;
    memcpy(frame + 1, id, CB_REQ_ID_LEN);
    frame[1 + CB_REQ_ID_LEN] = err;
    notify(s_read_val_handle, s_read_subscribed, frame, sizeof(frame));
}

void ble_clipboard_set_status(const cb_status_t *status)
{
    cb_status_t copy = *status;
    copy.version = CB_STATUS_PROTO_VERSION;
    portENTER_CRITICAL(&s_value_lock);
    s_status = copy;
    portEXIT_CRITICAL(&s_value_lock);
    notify(s_status_val_handle, s_status_subscribed, &copy, sizeof(copy));
}

void ble_clipboard_notify_control(const uint8_t *data, size_t len)
{
    notify(s_control_val_handle, s_control_subscribed, data, len);
}

void ble_clipboard_set_counter(uint64_t counter)
{
    uint8_t be[8];
    for (int i = 0; i < 8; i++) {
        be[i] = (uint8_t)(counter >> (56 - 8 * i));
    }
    portENTER_CRITICAL(&s_value_lock);
    memcpy(s_counter_be, be, sizeof(be));
    portEXIT_CRITICAL(&s_value_lock);
    notify(s_nonce_val_handle, s_nonce_subscribed, be, sizeof(be));
}

void ble_clipboard_set_pairing_status(const uint8_t status[CB_PAIR_STATUS_LEN])
{
    portENTER_CRITICAL(&s_value_lock);
    memcpy(s_pair_status, status, CB_PAIR_STATUS_LEN);
    portEXIT_CRITICAL(&s_value_lock);
    notify(s_pair_val_handle, s_pair_subscribed, status, CB_PAIR_STATUS_LEN);
}

static int gap_event(struct ble_gap_event *event, void *arg)
{
    switch (event->type) {
    case BLE_GAP_EVENT_CONNECT:
        if (event->connect.status == 0) {
            s_conn_handle = event->connect.conn_handle;
            ESP_LOGI(TAG, "connected, handle=%d", s_conn_handle);
            request_fast_link(s_conn_handle);
        } else {
            ESP_LOGW(TAG, "connect failed status=%d", event->connect.status);
            start_advertising();
        }
        break;

    case BLE_GAP_EVENT_DISCONNECT:
        ESP_LOGI(TAG, "disconnected, reason=0x%x", event->disconnect.reason);
        s_conn_handle = BLE_HS_CONN_HANDLE_NONE;
        s_control_subscribed = false;
        s_status_subscribed = false;
        s_nonce_subscribed = false;
        s_pair_subscribed = false;
        s_read_subscribed = false;
        if (s_cb.on_disconnect) {
            s_cb.on_disconnect();
        }
        start_advertising();
        break;

    case BLE_GAP_EVENT_ADV_COMPLETE: start_advertising(); break;

    case BLE_GAP_EVENT_SUBSCRIBE: {
        uint16_t h = event->subscribe.attr_handle;
        bool on = event->subscribe.cur_notify;
        if (h == s_control_val_handle) {
            s_control_subscribed = on;
        } else if (h == s_status_val_handle) {
            s_status_subscribed = on;
        } else if (h == s_nonce_val_handle) {
            s_nonce_subscribed = on;
        } else if (h == s_read_val_handle) {
            s_read_subscribed = on;
        } else if (h == s_pair_val_handle) {
            s_pair_subscribed = on;
        }
        ESP_LOGI(TAG, "subscribe handle=%d notify=%d", h, on);
        break;
    }

    case BLE_GAP_EVENT_CONN_UPDATE: {
        struct ble_gap_conn_desc desc;
        if (ble_gap_conn_find(event->conn_update.conn_handle, &desc) == 0) {
            ESP_LOGI(TAG, "conn interval %.2f ms", desc.conn_itvl * 1.25);
        }
        break;
    }

    case BLE_GAP_EVENT_MTU: ESP_LOGI(TAG, "mtu=%d", event->mtu.value); break;

    default: break;
    }
    return 0;
}

static void start_advertising(void)
{
    /* Primary packet: flags + 128-bit service UUID (21 of 31 bytes). */
    struct ble_hs_adv_fields fields = { 0 };
    fields.flags = BLE_HS_ADV_F_DISC_GEN | BLE_HS_ADV_F_BREDR_UNSUP;
    fields.uuids128 = &s_svc_uuid;
    fields.num_uuids128 = 1;
    fields.uuids128_is_complete = 1;

    int rc = ble_gap_adv_set_fields(&fields);
    if (rc != 0) {
        ESP_LOGE(TAG, "adv_set_fields rc=%d", rc);
        return;
    }

    /* Scan response: device name. */
    struct ble_hs_adv_fields rsp = { 0 };
    const char *name = ble_svc_gap_device_name();
    rsp.name = (const uint8_t *)name;
    rsp.name_len = strlen(name);
    rsp.name_is_complete = 1;

    rc = ble_gap_adv_rsp_set_fields(&rsp);
    if (rc != 0) {
        ESP_LOGE(TAG, "adv_rsp_set_fields rc=%d", rc);
        return;
    }

    struct ble_gap_adv_params params = { 0 };
    params.conn_mode = BLE_GAP_CONN_MODE_UND;
    params.disc_mode = BLE_GAP_DISC_MODE_GEN;

    rc = ble_gap_adv_start(s_own_addr_type, NULL, BLE_HS_FOREVER, &params, gap_event, NULL);
    if (rc != 0 && rc != BLE_HS_EALREADY) {
        ESP_LOGE(TAG, "adv_start rc=%d", rc);
        return;
    }
    s_advertised = true;
    ESP_LOGI(TAG, "advertising as \"%s\"", name);
}

void ble_clipboard_set_name(const char *name)
{
    snprintf(s_name, sizeof(s_name), "%s", name);
    if (!s_gap_ready) {
        return;
    }
    ble_svc_gap_device_name_set(s_name);
    if (ble_gap_adv_active()) {
        ble_gap_adv_stop();
        start_advertising();
    }
}

const char *ble_clipboard_name(void) { return s_name; }

bool ble_clipboard_ready(void) { return s_advertised; }

static void on_sync(void)
{
    int rc = ble_hs_util_ensure_addr(0);
    assert(rc == 0);
    rc = ble_hs_id_infer_auto(0, &s_own_addr_type);
    assert(rc == 0);

    uint8_t addr[6] = { 0 };
    ble_hs_id_copy_addr(s_own_addr_type, addr, NULL);
    ESP_LOGI(TAG, "address %02x:%02x:%02x:%02x:%02x:%02x", addr[5], addr[4], addr[3], addr[2],
             addr[1], addr[0]);

    start_advertising();
}

static void on_reset(int reason) { ESP_LOGE(TAG, "host reset, reason=%d", reason); }

static void host_task(void *param)
{
    nimble_port_run();
    nimble_port_freertos_deinit();
}

void ble_clipboard_init(const cb_ble_callbacks_t *callbacks)
{
    s_cb = *callbacks;
    s_version_len = version_info_encode(esp_app_get_description()->version, s_version);

    ESP_ERROR_CHECK(nimble_port_init());

    ble_hs_cfg.sync_cb = on_sync;
    ble_hs_cfg.reset_cb = on_reset;

    ble_svc_gap_init();
    ble_svc_gap_device_name_set(s_name);
    s_gap_ready = true;
    ble_svc_gatt_init();

    int rc = ble_gatts_count_cfg(s_gatt_svcs);
    assert(rc == 0);
    rc = ble_gatts_add_svcs(s_gatt_svcs);
    assert(rc == 0);

    nimble_port_freertos_init(host_task);
}
