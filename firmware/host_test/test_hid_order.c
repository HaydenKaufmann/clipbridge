#include "hid_order.h"
#include "unity.h"

void setUp(void) {}
void tearDown(void) {}

static void test_key_due_once_its_text_is_typed(void)
{
    TEST_ASSERT_FALSE(hid_order_key_due(0, 3));
    TEST_ASSERT_FALSE(hid_order_key_due(2, 3));
    TEST_ASSERT_TRUE(hid_order_key_due(3, 3));
    TEST_ASSERT_TRUE(hid_order_key_due(10, 3));
}

static void test_key_with_no_text_before_it_is_due_at_once(void)
{
    TEST_ASSERT_TRUE(hid_order_key_due(0, 0));
    TEST_ASSERT_TRUE(hid_order_key_due(500, 500));
}

static void test_key_due_across_counter_wraparound(void)
{
    uint32_t mark = 4; /* queued wrapped past UINT32_MAX */
    TEST_ASSERT_FALSE(hid_order_key_due(UINT32_MAX - 2, mark));
    TEST_ASSERT_FALSE(hid_order_key_due(3, mark));
    TEST_ASSERT_TRUE(hid_order_key_due(4, mark));
}

static void test_types_a_full_turn_with_no_key_waiting(void)
{
    TEST_ASSERT_EQUAL_size_t(8, hid_order_chars_now(0, false, 0, 8));
    TEST_ASSERT_EQUAL_size_t(8, hid_order_chars_now(1000, false, 3, 8));
}

/* The bug this fixes: "curl -fsSL …" then Return pressed after "curl -fs". */
static void test_stops_typing_where_the_key_was_sent(void)
{
    uint32_t mark = 75; /* Return sent after a 75-byte command */
    TEST_ASSERT_EQUAL_size_t(8, hid_order_chars_now(0, true, mark, 8));
    TEST_ASSERT_EQUAL_size_t(8, hid_order_chars_now(64, true, mark, 8));
    TEST_ASSERT_EQUAL_size_t(3, hid_order_chars_now(72, true, mark, 8));
    TEST_ASSERT_EQUAL_size_t(0, hid_order_chars_now(75, true, mark, 8));
}

static void test_waits_for_a_due_key_before_more_text(void)
{
    TEST_ASSERT_EQUAL_size_t(0, hid_order_chars_now(10, true, 10, 8));
    TEST_ASSERT_EQUAL_size_t(0, hid_order_chars_now(12, true, 10, 8));
}

static void test_chars_now_across_wraparound(void)
{
    uint32_t typed = UINT32_MAX - 1; /* two bytes before the wrap */
    uint32_t mark = 3;               /* five bytes later */
    TEST_ASSERT_EQUAL_size_t(5, hid_order_chars_now(typed, true, mark, 8));
}

int main(void)
{
    UNITY_BEGIN();
    RUN_TEST(test_key_due_once_its_text_is_typed);
    RUN_TEST(test_key_with_no_text_before_it_is_due_at_once);
    RUN_TEST(test_key_due_across_counter_wraparound);
    RUN_TEST(test_types_a_full_turn_with_no_key_waiting);
    RUN_TEST(test_stops_typing_where_the_key_was_sent);
    RUN_TEST(test_waits_for_a_due_key_before_more_text);
    RUN_TEST(test_chars_now_across_wraparound);
    return UNITY_END();
}
