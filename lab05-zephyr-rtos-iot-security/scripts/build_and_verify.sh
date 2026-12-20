#!/usr/bin/env bash
set -euo pipefail

# Lab 05: Minimal Zephyr setup (v4.1.0, narrowed modules, arm-zephyr-eabi ONLY),
# build for mps2/an385 (ARM Cortex-M3), run in QEMU, and save verification.log.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LAB_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
ZROOT="${ZROOT:-$HOME/zephyrproject}"
ZEPHYR_TAG="${ZEPHYR_TAG:-v4.1.0}"
SDK_VER="${SDK_VER:-0.17.0}"
SDK_DIR="$HOME/zephyr-sdk-$SDK_VER"
LOG_FILE="$LAB_DIR/verification.log"

mkdir -p "$ZROOT"

# 1. Python venv + west
if [ ! -x "$ZROOT/.venv/bin/west" ]; then
    echo "[zephyr] Creating Python venv and installing west..."
    python3 -m venv "$ZROOT/.venv"
    "$ZROOT/.venv/bin/pip" install -q --upgrade pip west
fi
# shellcheck disable=SC1091
source "$ZROOT/.venv/bin/activate"

# 2. Initialize Zephyr (minimal modules only via manifest.project-filter)
if [ ! -d "$ZROOT/zephyr/.git" ]; then
    echo "[zephyr] Initializing Zephyr $ZEPHYR_TAG (shallow)..."
    west init -m https://github.com/zephyrproject-rtos/zephyr --mr "$ZEPHYR_TAG" "$ZROOT" --clone-opt=--depth=1
    cd "$ZROOT"
    west config manifest.project-filter -- +cmsis,+mbedtls,+picolibc,+hal_arm,+cmsis_6
    echo "[zephyr] Fetching minimal modules (cmsis, mbedtls, picolibc)..."
    west update --narrow -o=--depth=1
    west zephyr-export
    pip install -q -r "$ZROOT/zephyr/scripts/requirements-base.txt"
fi

# 3. Minimal Zephyr SDK (arm-zephyr-eabi ONLY)
if [ ! -d "$SDK_DIR/arm-zephyr-eabi" ]; then
    echo "[zephyr] Downloading minimal Zephyr SDK $SDK_VER..."
    cd "$HOME"
    SDK_TAR="zephyr-sdk-${SDK_VER}_linux-x86_64_minimal.tar.xz"
    wget -q "https://github.com/zephyrproject-rtos/sdk-ng/releases/download/v${SDK_VER}/${SDK_TAR}"
    tar -xf "$SDK_TAR"
    rm -f "$SDK_TAR"
    "$SDK_DIR/setup.sh" -t arm-zephyr-eabi -h -c
fi

export ZEPHYR_BASE="$ZROOT/zephyr"
export ZEPHYR_TOOLCHAIN_VARIANT=zephyr
export ZEPHYR_SDK_INSTALL_DIR="$SDK_DIR"

# 4. Build for QEMU ARM Cortex-M3 (mps2/an385) and execute
{
    echo "========================================================================"
    echo "LAB 05 VERIFICATION LOG - Zephyr RTOS Secure IoT Telemetry"
    echo "Timestamp (UTC): $(date -u '+%Y-%m-%d %H:%M:%S UTC')"
    echo "Host OS: $(grep PRETTY_NAME /etc/os-release | cut -d= -f2- | tr -d '\"')"
    echo "Zephyr Tag: $ZEPHYR_TAG | SDK: $SDK_VER (arm-zephyr-eabi minimal)"
    echo "Target Board: mps2/an385 (ARM Cortex-M3 QEMU)"
    echo "========================================================================"
    echo ""
    echo "--- BUILD: west build -p always -b mps2/an385 app ---"
    cd "$LAB_DIR"
    west build -p always -b mps2/an385 -d "$LAB_DIR/build" "$LAB_DIR/app"
    echo ""
    echo "--- RUN: qemu-system-arm (mps2-an385 Cortex-M3) ---"
    timeout 30 qemu-system-arm \
        -cpu cortex-m3 \
        -machine mps2-an385 \
        -nographic \
        -no-reboot \
        -kernel "$LAB_DIR/build/zephyr/zephyr.elf"
    echo ""
    echo "--- DISK USAGE SUMMARY ---"
    du -sh "$LAB_DIR/build/zephyr/zephyr.elf" "$SDK_DIR" "$ZROOT/modules" 2>/dev/null || true
} 2>&1 | tee "$LOG_FILE"

grep -q "\[LAB05\] ALL ZEPHYR VERIFICATION TESTS PASSED" "$LOG_FILE" \
    || { echo "ERROR: Lab 05 verification did not pass!" >&2; exit 1; }
echo "[zephyr] SUCCESS - All Lab 05 tests verified."
