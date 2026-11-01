idf_component_register(SRCS "main.c" "ble_clipboard.c" "usb_keyboard.c" "cb_crypto.c" "pairing.c"
                       INCLUDE_DIRS "."
                       REQUIRES bt nvs_flash esp_timer mbedtls esp_driver_gpio)
