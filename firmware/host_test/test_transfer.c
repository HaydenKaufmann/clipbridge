/* transfer_core.c: START / chunk / END / CANCEL, reassembly and every failure path. */
#include <stdlib.h>
#include <string.h>

#include "test_support.h"
#include "transfer_core.h"
#include "unity.h"

/* ---------- Fake environment ---------- */

typedef struct {
    uint8_t data[8];
    size_t len;
} note_t;

static struct {
    int allocs, frees;
    bool fail_alloc;
    bool refuse_submit;
    note_t notes[256];
    int n_notes;
    uint16_t submitted_id;
    uint8_t *submitted;
    size_t submitted_len;
    int submits;
} f;

static transfer_state_t t;

static void *fake_alloc(size_t len)
{
    if (f.fail_alloc) {
        return NULL;
    }
    f.allocs++;
    return malloc(len);
}

static void fake_free(void *p)
{
    f.frees++;
    free(p);
}

static void fake_notify(const uint8_t *data, size_t len)
{
    TEST_ASSERT_LESS_THAN_INT(256, f.n_notes);
    TEST_ASSERT_LESS_OR_EQUAL_size_t(sizeof(f.notes[0].data), len);
    memcpy(f.notes[f.n_notes].data, data, len);
    f.notes[f.n_notes].len = len;
    f.n_notes++;
}

static bool fake_submit(uint16_t id, uint8_t *buf, size_t len)
{
    f.submits++;
    if (f.refuse_submit) {
        return false;
    }
    f.submitted_id = id;
    f.submitted = buf; /* the test now owns it */
    f.submitted_len = len;
    return true;
}

static const transfer_env_t env = {
    .alloc = fake_alloc,
    .free = fake_free,
    .notify = fake_notify,
    .submit = fake_submit,
};

void setUp(void)
{
    memset(&f, 0, sizeof(f));
    memset(&t, 0, sizeof(t));
}

void tearDown(void)
{
    transfer_core_reset(&t, &env);
    if (f.submitted) {
        fake_free(f.submitted);
    }
    TEST_ASSERT_EQUAL_INT_MESSAGE(f.allocs, f.frees, "transfer buffer leaked");
}

/* ---------- Frame builders ---------- */

static void ctrl_start(uint16_t id, uint32_t total)
{
    uint8_t m[7] = { CB_CTRL_START,          (uint8_t)(id >> 8),     (uint8_t)id,
                     (uint8_t)(total >> 24), (uint8_t)(total >> 16), (uint8_t)(total >> 8),
                     (uint8_t)total };
    transfer_core_on_control(&t, &env, m, sizeof(m));
}

static void ctrl(uint8_t op, uint16_t id)
{
    uint8_t m[3] = { op, (uint8_t)(id >> 8), (uint8_t)id };
    transfer_core_on_control(&t, &env, m, sizeof(m));
}

static void chunk(uint16_t id, uint32_t offset, const uint8_t *data, size_t n)
{
    static uint8_t frame[CB_CHUNK_HEADER_LEN + 600];
    TEST_ASSERT_LESS_OR_EQUAL_size_t(600, n);
    frame[0] = CB_FRAME_CHUNK;
    frame[1] = (uint8_t)(id >> 8);
    frame[2] = (uint8_t)id;
    frame[3] = (uint8_t)(offset >> 24);
    frame[4] = (uint8_t)(offset >> 16);
    frame[5] = (uint8_t)(offset >> 8);
    frame[6] = (uint8_t)offset;
    if (n > 0) { /* memcpy from NULL is undefined even for 0 bytes */
        memcpy(frame + CB_CHUNK_HEADER_LEN, data, n);
    }
    transfer_core_on_chunk(&t, &env, frame, CB_CHUNK_HEADER_LEN + n);
}

/* Sends `total` bytes of a recognisable pattern in `size`-byte chunks. */
static void send_all(uint16_t id, size_t total, size_t size)
{
    uint8_t buf[600];
    for (size_t off = 0; off < total; off += size) {
        size_t n = total - off < size ? total - off : size;
        for (size_t i = 0; i < n; i++) {
            buf[i] = (uint8_t)((off + i) * 7);
        }
        chunk(id, (uint32_t)off, buf, n);
    }
}

static const note_t *last_note(void)
{
    TEST_ASSERT_GREATER_THAN_INT(0, f.n_notes);
    return &f.notes[f.n_notes - 1];
}

static void assert_status_note(const note_t *n, uint8_t op, uint16_t id, uint8_t status)
{
    TEST_ASSERT_EQUAL_size_t(4, n->len);
    TEST_ASSERT_EQUAL_HEX8(op, n->data[0]);
    TEST_ASSERT_EQUAL_HEX16(id, (uint16_t)(n->data[1] << 8 | n->data[2]));
    TEST_ASSERT_EQUAL_HEX8(status, n->data[3]);
}

/* ---------- Happy path ---------- */

static void test_reassembles_and_submits_exact_bytes(void)
{
    ctrl_start(0x1234, 1000);
    assert_status_note(last_note(), CB_CTRL_STARTED, 0x1234, 0);
    send_all(0x1234, 1000, 244);
    ctrl(CB_CTRL_END, 0x1234);

    TEST_ASSERT_EQUAL_INT(1, f.submits);
    TEST_ASSERT_EQUAL_HEX16(0x1234, f.submitted_id);
    TEST_ASSERT_EQUAL_size_t(1000, f.submitted_len);
    for (size_t i = 0; i < 1000; i++) {
        TEST_ASSERT_EQUAL_HEX8((uint8_t)(i * 7), f.submitted[i]);
    }
    TEST_ASSERT_FALSE(t.active);
}

static void test_progress_every_16k_and_at_the_end(void)
{
    size_t total = 3 * TRANSFER_PROGRESS_EVERY + 100;
    ctrl_start(7, (uint32_t)total);
    f.n_notes = 0;
    send_all(7, total, 500);

    /* Each update comes once 16 KB has arrived since the previous one; the last
       is at completion. With 500-byte chunks: 16500, 33000, then 49252. */
    TEST_ASSERT_EQUAL_INT(3, f.n_notes);
    uint32_t prev = 0;
    for (int i = 0; i < f.n_notes; i++) {
        const note_t *n = &f.notes[i];
        TEST_ASSERT_EQUAL_size_t(7, n->len);
        TEST_ASSERT_EQUAL_HEX8(CB_CTRL_PROGRESS, n->data[0]);
        uint32_t received = (uint32_t)n->data[3] << 24 | (uint32_t)n->data[4] << 16 |
                            (uint32_t)n->data[5] << 8 | n->data[6];
        if (i < f.n_notes - 1) {
            TEST_ASSERT_GREATER_OR_EQUAL_UINT32(prev + TRANSFER_PROGRESS_EVERY, received);
            TEST_ASSERT_LESS_THAN_UINT32(prev + TRANSFER_PROGRESS_EVERY + 500, received);
        }
        prev = received;
    }
    TEST_ASSERT_EQUAL_UINT32(total, prev);
}

static void test_one_byte_transfer(void)
{
    ctrl_start(1, 1);
    uint8_t b = 0xAB;
    chunk(1, 0, &b, 1);
    ctrl(CB_CTRL_END, 1);
    TEST_ASSERT_EQUAL_size_t(1, f.submitted_len);
    TEST_ASSERT_EQUAL_HEX8(0xAB, f.submitted[0]);
}

static void test_maximum_size_is_accepted(void)
{
    ctrl_start(9, TRANSFER_MAX_BYTES);
    assert_status_note(last_note(), CB_CTRL_STARTED, 9, 0);
    TEST_ASSERT_TRUE(t.active);
}

/* ---------- START failures ---------- */

static void test_zero_and_oversized_totals_are_refused(void)
{
    ctrl_start(1, 0);
    assert_status_note(last_note(), CB_CTRL_STARTED, 1, CB_ATT_ERR_TOO_LARGE);
    ctrl_start(2, TRANSFER_MAX_BYTES + 1);
    assert_status_note(last_note(), CB_CTRL_STARTED, 2, CB_ATT_ERR_TOO_LARGE);
    ctrl_start(3, 0xFFFFFFFF);
    assert_status_note(last_note(), CB_CTRL_STARTED, 3, CB_ATT_ERR_TOO_LARGE);
    TEST_ASSERT_FALSE(t.active);
    TEST_ASSERT_EQUAL_INT(0, f.allocs);
}

static void test_out_of_memory_is_reported(void)
{
    f.fail_alloc = true;
    ctrl_start(4, 100);
    assert_status_note(last_note(), CB_CTRL_STARTED, 4, CB_ATT_ERR_TOO_LARGE);
    TEST_ASSERT_FALSE(t.active);
}

static void test_short_control_frames_are_ignored(void)
{
    uint8_t start[6] = { CB_CTRL_START, 0, 1, 0, 0, 10 };
    uint8_t end[2] = { CB_CTRL_END, 0 };
    transfer_core_on_control(&t, &env, start, sizeof(start));
    transfer_core_on_control(&t, &env, end, sizeof(end));
    transfer_core_on_control(&t, &env, NULL, 0);
    TEST_ASSERT_EQUAL_INT(0, f.n_notes);
    TEST_ASSERT_FALSE(t.active);
}

/* ---------- Chunk failures ---------- */

static void test_gap_fails_the_transfer(void)
{
    uint8_t d[100] = { 0 };
    ctrl_start(5, 300);
    chunk(5, 0, d, 100);
    chunk(5, 200, d, 100); /* skipped 100..199 */
    chunk(5, 100, d, 100);
    ctrl(CB_CTRL_END, 5);
    assert_status_note(last_note(), CB_CTRL_RESULT, 5, CB_ATT_ERR_TRANSFER_FAILED);
    TEST_ASSERT_EQUAL_INT(0, f.submits);
    TEST_ASSERT_FALSE(t.active);
}

static void test_duplicate_chunk_fails_the_transfer(void)
{
    uint8_t d[100] = { 0 };
    ctrl_start(5, 200);
    chunk(5, 0, d, 100);
    chunk(5, 0, d, 100);
    chunk(5, 100, d, 100);
    ctrl(CB_CTRL_END, 5);
    assert_status_note(last_note(), CB_CTRL_RESULT, 5, CB_ATT_ERR_TRANSFER_FAILED);
}

static void test_chunk_past_the_end_is_not_written(void)
{
    uint8_t d[100];
    memset(d, 0xEE, sizeof(d));
    ctrl_start(6, 150);
    chunk(6, 0, d, 100);
    chunk(6, 100, d, 100); /* 50 bytes too many: ASan would catch an overflow */
    TEST_ASSERT_TRUE(t.broken);
    TEST_ASSERT_EQUAL_size_t(100, t.received);
    ctrl(CB_CTRL_END, 6);
    assert_status_note(last_note(), CB_CTRL_RESULT, 6, CB_ATT_ERR_TRANSFER_FAILED);
}

static void test_huge_offset_does_not_wrap(void)
{
    uint8_t d[10] = { 0 };
    ctrl_start(6, 100);
    chunk(6, 0xFFFFFFF8, d, 10); /* offset + n wraps a 32-bit size */
    TEST_ASSERT_TRUE(t.broken);
    TEST_ASSERT_EQUAL_size_t(0, t.received);
}

static void test_chunks_for_other_transfers_are_ignored(void)
{
    uint8_t d[50] = { 1 };
    ctrl_start(10, 50);
    chunk(11, 0, d, 50); /* stale id */
    TEST_ASSERT_EQUAL_size_t(0, t.received);
    TEST_ASSERT_FALSE(t.broken);
    chunk(10, 0, d, 50);
    ctrl(CB_CTRL_END, 10);
    TEST_ASSERT_EQUAL_INT(1, f.submits);
}

static void test_chunks_without_a_transfer_are_ignored(void)
{
    uint8_t d[10] = { 0 };
    chunk(1, 0, d, 10);
    uint8_t header_only[3] = { CB_FRAME_CHUNK, 0, 1 };
    transfer_core_on_chunk(&t, &env, header_only, sizeof(header_only));
    TEST_ASSERT_EQUAL_INT(0, f.n_notes);
    TEST_ASSERT_EQUAL_INT(0, f.allocs);
}

static void test_empty_chunk_is_harmless(void)
{
    ctrl_start(2, 10);
    chunk(2, 0, NULL, 0);
    TEST_ASSERT_FALSE(t.broken);
    TEST_ASSERT_EQUAL_size_t(0, t.received);
}

/* ---------- END / CANCEL / replacement ---------- */

static void test_end_before_all_data_fails(void)
{
    uint8_t d[10] = { 0 };
    ctrl_start(3, 20);
    chunk(3, 0, d, 10);
    ctrl(CB_CTRL_END, 3);
    assert_status_note(last_note(), CB_CTRL_RESULT, 3, CB_ATT_ERR_TRANSFER_FAILED);
    TEST_ASSERT_FALSE(t.active);
}

static void test_end_for_another_id_leaves_transfer_running(void)
{
    ctrl_start(3, 20);
    send_all(3, 20, 20);
    ctrl(CB_CTRL_END, 99);
    assert_status_note(last_note(), CB_CTRL_RESULT, 99, CB_ATT_ERR_TRANSFER_FAILED);
    TEST_ASSERT_TRUE(t.active);
    ctrl(CB_CTRL_END, 3);
    TEST_ASSERT_EQUAL_INT(1, f.submits);
}

static void test_end_without_transfer_fails(void)
{
    ctrl(CB_CTRL_END, 1);
    assert_status_note(last_note(), CB_CTRL_RESULT, 1, CB_ATT_ERR_TRANSFER_FAILED);
}

static void test_new_start_replaces_unfinished_transfer(void)
{
    uint8_t d[10] = { 0 };
    ctrl_start(1, 100);
    chunk(1, 0, d, 10);
    ctrl_start(2, 10);
    TEST_ASSERT_EQUAL_HEX16(2, t.id);
    TEST_ASSERT_EQUAL_size_t(0, t.received);
    TEST_ASSERT_EQUAL_INT(1, f.frees); /* the first buffer */
    chunk(1, 10, d, 10);               /* late chunk for the old id */
    chunk(2, 0, d, 10);
    ctrl(CB_CTRL_END, 2);
    TEST_ASSERT_EQUAL_INT(1, f.submits);
}

static void test_cancel(void)
{
    ctrl_start(4, 100);
    ctrl(CB_CTRL_CANCEL, 5); /* other id: ignored */
    TEST_ASSERT_TRUE(t.active);
    ctrl(CB_CTRL_CANCEL, 4);
    TEST_ASSERT_FALSE(t.active);
    TEST_ASSERT_EQUAL_INT(1, f.frees);
}

static void test_refused_submit_reports_queue_full(void)
{
    f.refuse_submit = true;
    ctrl_start(8, 10);
    send_all(8, 10, 10);
    ctrl(CB_CTRL_END, 8);
    assert_status_note(last_note(), CB_CTRL_RESULT, 8, CB_ATT_ERR_QUEUE_FULL);
    TEST_ASSERT_EQUAL_INT(1, f.frees);
}

static void test_reset_mid_transfer_frees_buffer(void)
{
    ctrl_start(4, 100);
    transfer_core_reset(&t, &env);
    TEST_ASSERT_FALSE(t.active);
    TEST_ASSERT_NULL(t.buf);
    transfer_core_reset(&t, &env); /* idempotent */
}

int main(void)
{
    UNITY_BEGIN();
    RUN_TEST(test_reassembles_and_submits_exact_bytes);
    RUN_TEST(test_progress_every_16k_and_at_the_end);
    RUN_TEST(test_one_byte_transfer);
    RUN_TEST(test_maximum_size_is_accepted);
    RUN_TEST(test_zero_and_oversized_totals_are_refused);
    RUN_TEST(test_out_of_memory_is_reported);
    RUN_TEST(test_short_control_frames_are_ignored);
    RUN_TEST(test_gap_fails_the_transfer);
    RUN_TEST(test_duplicate_chunk_fails_the_transfer);
    RUN_TEST(test_chunk_past_the_end_is_not_written);
    RUN_TEST(test_huge_offset_does_not_wrap);
    RUN_TEST(test_chunks_for_other_transfers_are_ignored);
    RUN_TEST(test_chunks_without_a_transfer_are_ignored);
    RUN_TEST(test_empty_chunk_is_harmless);
    RUN_TEST(test_end_before_all_data_fails);
    RUN_TEST(test_end_for_another_id_leaves_transfer_running);
    RUN_TEST(test_end_without_transfer_fails);
    RUN_TEST(test_new_start_replaces_unfinished_transfer);
    RUN_TEST(test_cancel);
    RUN_TEST(test_refused_submit_reports_queue_full);
    RUN_TEST(test_reset_mid_transfer_frees_buffer);
    return UNITY_END();
}
