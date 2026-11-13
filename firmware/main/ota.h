#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/*
 * Firmware updates over the encrypted BLE session (docs/protocol.md#firmware-update).
 * The protocol logic lives in ota_core.c (host-testable); this adds the esp_ota_*
 * partition writes, the stored security version, the reboot, and the boot-time
 * self-check that keeps or rolls back a new image.
 */

/* `notify` sends a Transfer Control notification. */
void ota_init(void (*notify)(const uint8_t *data, size_t len));

/*
 * One decrypted x-cb/ota payload, from any task. Runs on the update task (ECDSA
 * needs more stack than the BLE host task has) and waits for it. Returns 0 or a
 * CB_ATT_ERR_* code. After a successful FINISH the dongle reboots in a moment.
 */
int ota_handle(const uint8_t *msg, size_t len);

/*
 * Call once at boot, after the self-checks. A new image is kept only if `selftest_ok`
 * and `ble_ready` turns true within 30 s; otherwise it's marked invalid and the
 * dongle reboots into the previous image. `ble_ready` may be NULL if BLE never started.
 */
void ota_confirm_boot(bool selftest_ok, bool (*ble_ready)(void));
