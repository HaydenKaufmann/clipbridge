#pragma once

#include <stddef.h>
#include <stdint.h>

#include "cb_protocol.h"

/*
 * Encodes the Version characteristic (cb_protocol.h) for firmware version string
 * `fw` (e.g. esp_app_get_description()->version). A version longer than
 * CB_FW_VERSION_MAX bytes is cut short without splitting a UTF-8 character.
 * Returns the value's length.
 */
size_t version_info_encode(const char *fw, uint8_t out[CB_VERSION_MAX_LEN]);
