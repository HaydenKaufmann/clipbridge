#include "hid_order.h"

bool hid_order_key_due(uint32_t typed, uint32_t mark)
{
    /* Wraparound-safe "typed >= mark" for marks within 2^31 bytes. */
    return (int32_t)(typed - mark) >= 0;
}

size_t hid_order_chars_now(uint32_t typed, bool key_waiting, uint32_t key_mark, size_t max)
{
    if (!key_waiting) {
        return max;
    }
    if (hid_order_key_due(typed, key_mark)) {
        return 0; /* press the key first */
    }
    uint32_t gap = key_mark - typed;
    return gap < max ? gap : max;
}
