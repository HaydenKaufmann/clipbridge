# Host-side unit tests for the firmware's hardware-free modules.
#
#   cmake -S firmware/host_test -B build/host_test && cmake --build build/host_test
#   ctest --test-dir build/host_test --output-on-failure
#
# Builds router.c, hid_order.c, transfer_core.c, pairing_core.c, ota_core.c, version_info.c and cb_crypto.c with the
# host compiler against the same mbedTLS version ESP-IDF 5.5.1 ships (3.6.4),
# with AddressSanitizer and UndefinedBehaviorSanitizer on by default.
cmake_minimum_required(VERSION 3.20)
project(clipbridge_host_tests C)

set(CMAKE_C_STANDARD 11)
set(CMAKE_C_EXTENSIONS ON) # gnu11: arc4random_buf on glibc

option(CB_SANITIZE "Build tests with ASan + UBSan" ON)

include(FetchContent)

FetchContent_Declare(mbedtls
    URL https://github.com/Mbed-TLS/mbedtls/releases/download/mbedtls-3.6.4/mbedtls-3.6.4.tar.bz2
    URL_HASH SHA256=ec35b18a6c593cf98c3e30db8b98ff93e8940a8c4e690e66b41dfc011d678110
    DOWNLOAD_EXTRACT_TIMESTAMP TRUE)
set(ENABLE_TESTING OFF CACHE BOOL "" FORCE)
set(ENABLE_PROGRAMS OFF CACHE BOOL "" FORCE)
set(GEN_FILES OFF CACHE BOOL "" FORCE)
set(MBEDTLS_FATAL_WARNINGS OFF CACHE BOOL "" FORCE)

FetchContent_Declare(unity
    URL https://github.com/ThrowTheSwitch/Unity/archive/refs/tags/v2.6.1.tar.gz
    URL_HASH SHA256=b41a66d45a6b99758fb3202ace6178177014d52fc524bf1f72687d93e9867292
    DOWNLOAD_EXTRACT_TIMESTAMP TRUE)

FetchContent_MakeAvailable(mbedtls unity)

set(MAIN_DIR ${CMAKE_CURRENT_SOURCE_DIR}/../main)
set(SANITIZE_FLAGS -fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer)

# The firmware modules under test, compiled exactly as they are for the ESP32
# minus ESP_PLATFORM.
add_library(cb_core STATIC
    ${MAIN_DIR}/router.c
    ${MAIN_DIR}/hid_order.c
    ${MAIN_DIR}/transfer_core.c
    ${MAIN_DIR}/pairing_core.c
    ${MAIN_DIR}/ota_core.c
    ${MAIN_DIR}/ota_key.c
    ${MAIN_DIR}/version_info.c
    ${MAIN_DIR}/cb_crypto.c)
target_include_directories(cb_core PUBLIC ${MAIN_DIR})
target_link_libraries(cb_core PUBLIC mbedcrypto)
target_compile_options(cb_core PRIVATE -Wall -Wextra -Werror -Wno-unused-parameter)

add_library(test_support STATIC test_support.c)
target_link_libraries(test_support PUBLIC cb_core unity)
target_compile_definitions(test_support PRIVATE
    VECTORS_PATH="${CMAKE_CURRENT_SOURCE_DIR}/../../tools/test_vectors.json")
target_compile_options(test_support PRIVATE -Wall -Wextra -Werror)

if(CB_SANITIZE)
    foreach(t cb_core test_support)
        target_compile_options(${t} PRIVATE ${SANITIZE_FLAGS})
    endforeach()
endif()

enable_testing()
foreach(name test_crypto test_router test_transfer test_pairing test_ota test_version test_hid_order)
    add_executable(${name} ${name}.c)
    target_link_libraries(${name} PRIVATE test_support)
    target_compile_options(${name} PRIVATE -Wall -Wextra -Werror -Wno-unused-parameter)
    if(CB_SANITIZE)
        target_compile_options(${name} PRIVATE ${SANITIZE_FLAGS})
        target_link_options(${name} PRIVATE ${SANITIZE_FLAGS})
    endif()
    add_test(NAME ${name} COMMAND ${name})
endforeach()
