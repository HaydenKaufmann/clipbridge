idf_component_register(SRCS "main.c" "ble_clipboard.c" "usb_keyboard.c" "cb_crypto.c" "pairing.c" "agent_link.c" "transfer.c" "transfer_core.c" "pairing_core.c" "router.c" "version_info.c" "hid_order.c"
                       "ota.c" "ota_core.c" "ota_key.c"
                       INCLUDE_DIRS "."
                       REQUIRES bt nvs_flash esp_timer mbedtls esp_driver_gpio esp_app_format app_update)

# Our code builds warning-free; keep it that way (ESP-IDF's own code isn't affected).
target_compile_options(${COMPONENT_LIB} PRIVATE -Werror -Wextra -Wno-unused-parameter)
