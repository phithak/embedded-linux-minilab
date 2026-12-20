#!/usr/bin/env bash
set -euo pipefail

# Lab 02: Full verification suite
#   Part A: Native x86_64 build, insmod, /dev & sysfs check, test_sensor, rmmod, dmesg
#   Part B: ARM64 cross-compile + QEMU AArch64 test (minimal kernel with CONFIG_LOCKDEP=y)
#   Part C: Linux kernel checkpatch.pl style audit

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LAB_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
LOG_FILE="$LAB_DIR/verification.log"

{
    echo "========================================================================"
    echo "LAB 02 VERIFICATION LOG - Linux Kernel Character Device Driver"
    echo "Timestamp (UTC): $(date -u '+%Y-%m-%d %H:%M:%S UTC')"
    echo "Host OS: $(grep PRETTY_NAME /etc/os-release | cut -d= -f2- | tr -d '\"')"
    echo "Host Kernel: $(uname -a)"
    echo "========================================================================"

    echo ""
    echo "--- PART A: Native Build & Runtime Verification (x86_64) ---"
    cd "$SCRIPT_DIR"
    make clean >/dev/null 2>&1 || true
    make all
    file iot_sec_sensor.ko
    file test_sensor

    sudo rmmod iot_sec_sensor 2>/dev/null || true
    DMESG_MARK="$(date '+%s')"
    sudo dmesg -C 2>/dev/null || true

    sudo insmod iot_sec_sensor.ko
    ls -l /dev/iot_sec_sensor
    ls -l /sys/class/iot_sec/iot_sec_sensor/
    sudo ./test_sensor
    echo "cat /dev/iot_sec_sensor:"
    sudo cat /dev/iot_sec_sensor
    echo "sysfs attributes:"
    for a in sample_count tamper_alert rate_limit threshold; do
        printf "  %s = %s\n" "$a" "$(cat /sys/class/iot_sec/iot_sec_sensor/$a)"
    done
    sudo rmmod iot_sec_sensor
    echo "dmesg (native):"
    sudo dmesg | grep -E "iot_sec|BUG|WARNING|Oops|Call Trace" || true
    echo "[PASS] PART A - Native x86_64"

    echo ""
    echo "--- PART B: Cross-Compiled ARM64 & QEMU AArch64 (LOCKDEP) ---"
    bash "$SCRIPT_DIR/run_qemu_arm64.sh"
    echo "[PASS] PART B - ARM64 QEMU (LOCKDEP)"

    echo ""
    echo "--- PART C: checkpatch.pl Style Audit ---"
    CHECKPATCH="$LAB_DIR/build/linux/scripts/checkpatch.pl"
    if [ -x "$CHECKPATCH" ]; then
        "$CHECKPATCH" --no-tree --terse -f "$SCRIPT_DIR/iot_sec_ioctl.h" "$SCRIPT_DIR/iot_sec_sensor.c" || true
    else
        echo "checkpatch.pl not found at $CHECKPATCH"
    fi

    echo ""
    echo "========================================================================"
    echo "OVERALL RESULT: LAB 02 VERIFICATION COMPLETED"
    echo "========================================================================"
} 2>&1 | tee "$LOG_FILE"
