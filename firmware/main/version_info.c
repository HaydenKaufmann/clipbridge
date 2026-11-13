#include "version_info.h"

#include <string.h>

size_t version_info_encode(const char *fw, uint8_t out[CB_VERSION_MAX_LEN])
{
    size_t n = fw ? strnlen(fw, CB_FW_VERSION_MAX + 1) : 0;
    if (n > CB_FW_VERSION_MAX) {
        n = CB_FW_VERSION_MAX;
        /* Back up to the start of the character that doesn't fit whole. */
        while (n > 0 && ((uint8_t)fw[n] & 0xC0) == 0x80) {
            n--;
        }
    }
    out[0] = CB_PROTOCOL_VERSION;
    out[1] = CB_MIN_APP_PROTOCOL;
    out[2] = (uint8_t)n;
    if (n > 0) {
        memcpy(out + CB_VERSION_HEADER_LEN, fw, n);
    }
    return CB_VERSION_HEADER_LEN + n;
}
