#!/usr/bin/env bash
# Build, flash, and open the log console for the XIAO ESP32-S3.
#
#   ./flash.sh            build + flash + monitor
#   ./flash.sh monitor    just open the log console
#
# The build dir lives outside this folder because ESP-IDF breaks on the space
# in "ESP Clipboard". Flashes at 115200: the S3's native USB drops out when
# esptool switches to 460800.
#
# Once the ClipBridge firmware is running, the USB port is HID + CDC, not the
# ROM's USB-Serial/JTAG. Opening the CDC port at 1200 baud makes the firmware
# reboot into the bootloader, so no BOOT button is needed. If the board is
# wedged, hold BOOT while plugging it in and run this again.
set -euo pipefail
cd "$(dirname "$0")"
. ~/esp/esp-idf/export.sh >/dev/null

BUILD_DIR=~/esp/builds/clipbridge
ESPRESSIF_VID=0x303a
JTAG_PID=0x1001        # ROM bootloader / USB-Serial/JTAG
APP_PID=0x4005         # ClipBridge firmware: HID + CDC (esp_tinyusb default PID)

find_port() {  # $1 = USB product id
    python - "$1" <<'EOF'
import sys
from serial.tools import list_ports
pid = int(sys.argv[1], 16)
for p in list_ports.comports():
    if p.vid == 0x303a and p.pid == pid:
        print(p.device)
        break
EOF
}

wait_for_port() {  # $1 = USB product id
    for _ in $(seq 1 50); do
        port=$(find_port "$1")
        if [ -n "$port" ]; then echo "$port"; return 0; fi
        sleep 0.2
    done
    return 1
}

if [ "${1:-}" != "monitor" ]; then
    # An sdkconfig from before OTA updates keeps the single-app partition layout, because
    # sdkconfig.defaults only fills in options sdkconfig doesn't have yet. Start it afresh.
    if [ -f sdkconfig ] && ! grep -q '^CONFIG_BOOTLOADER_APP_ROLLBACK_ENABLE=y' sdkconfig; then
        echo "sdkconfig predates OTA updates; moving it to sdkconfig.pre-ota"
        mv sdkconfig sdkconfig.pre-ota
    fi
    idf.py -B "$BUILD_DIR" build

    port=$(find_port $JTAG_PID)
    if [ -z "$port" ]; then
        app_port=$(find_port $APP_PID)
        if [ -z "$app_port" ]; then
            echo "No ESP32-S3 found. Plug it in (hold BOOT if it's stuck) and retry." >&2
            exit 1
        fi
        echo "Rebooting $app_port into the bootloader (1200 baud touch)..."
        python -c "import serial; serial.Serial('$app_port', 1200).close()" || true
        port=$(wait_for_port $JTAG_PID) || {
            echo "Bootloader port didn't appear. Hold BOOT while plugging in, then retry." >&2
            exit 1
        }
    fi

    echo "Flashing via $port"
    (cd "$BUILD_DIR" && python -m esptool --chip esp32s3 -p "$port" -b 115200 \
        --before default_reset --after hard_reset write_flash @flash_args)
fi

port=$(wait_for_port $APP_PID) || { echo "ClipBridge CDC port not found." >&2; exit 1; }
echo "Opening log console on $port (Ctrl+] to exit)"
idf.py -B "$BUILD_DIR" -p "$port" monitor --no-reset
