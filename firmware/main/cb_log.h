#pragma once

/*
 * Logging for modules that also build on a host for unit tests
 * (firmware/host_test). On the ESP32 this is ESP-IDF's logging; on a host the
 * macros compile away unless CB_HOST_LOG is defined.
 */

#ifdef ESP_PLATFORM
#include "esp_log.h"
#else
#ifdef CB_HOST_LOG
#include <stdio.h>
#define CB_HOST_PRINT(level, tag, fmt, ...) \
    fprintf(stderr, level " %s: " fmt "\n", tag, ##__VA_ARGS__)
#else
#define CB_HOST_PRINT(level, tag, fmt, ...) ((void)(tag))
#endif
#define ESP_LOGE(tag, fmt, ...) CB_HOST_PRINT("E", tag, fmt, ##__VA_ARGS__)
#define ESP_LOGW(tag, fmt, ...) CB_HOST_PRINT("W", tag, fmt, ##__VA_ARGS__)
#define ESP_LOGI(tag, fmt, ...) CB_HOST_PRINT("I", tag, fmt, ##__VA_ARGS__)
#endif
