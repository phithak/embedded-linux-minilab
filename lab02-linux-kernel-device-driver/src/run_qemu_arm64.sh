#!/usr/bin/env bash
set -euo pipefail

# Lab 02: Build minimal ARM64 Linux kernel (with CONFIG_LOCKDEP=y), cross-compile
# iot_sec_sensor.ko + static test_sensor_arm64, pack into BusyBox initramfs, and
# verify end-to-end inside qemu-system-aarch64.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LAB_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
BUILD_DIR="$LAB_DIR/build"
LINUX_DIR="$BUILD_DIR/linux"
LINUX_TAG="${LINUX_TAG:-v6.12}"
ROOTFS="$BUILD_DIR/initramfs-root"
PORTS_BASE="http://ports.ubuntu.com/ubuntu-ports"

mkdir -p "$BUILD_DIR"

# 1. Shallow clone minimal upstream Linux kernel
if [ ! -d "$LINUX_DIR/.git" ]; then
    echo "[arm64] Shallow cloning Linux ($LINUX_TAG)..."
    git clone --depth 1 --branch "$LINUX_TAG" https://github.com/torvalds/linux.git "$LINUX_DIR"
else
    echo "[arm64] Reusing existing Linux tree at $LINUX_DIR"
fi

# 2. Configure & build minimal QEMU virt ARM64 kernel with LOCKDEP enabled
cd "$LINUX_DIR"
export ARCH=arm64
export CROSS_COMPILE=aarch64-linux-gnu-

if [ ! -f arch/arm64/boot/Image ]; then
    echo "[arm64] Configuring minimal QEMU virt kernel (with LOCKDEP)..."
    make allnoconfig
    ./scripts/config \
        --enable 64BIT \
        --enable SMP \
        --enable MMU \
        --enable PRINTK \
        --enable BUG \
        --enable KALLSYMS \
        --enable MULTIUSER \
        --enable FUTEX \
        --enable EPOLL \
        --enable SIGNALFD \
        --enable TIMERFD \
        --enable EVENTFD \
        --enable BINFMT_ELF \
        --enable BINFMT_SCRIPT \
        --enable PROC_FS \
        --enable SYSFS \
        --enable TMPFS \
        --enable DEVTMPFS \
        --enable DEVTMPFS_MOUNT \
        --enable BLK_DEV_INITRD \
        --enable RD_GZIP \
        --enable TTY \
        --enable UNIX98_PTYS \
        --enable SERIAL_AMBA_PL011 \
        --enable SERIAL_AMBA_PL011_CONSOLE \
        --enable ARM_AMBA \
        --enable COMMON_CLK \
        --enable OF \
        --enable ARM_GIC \
        --enable ARM_GIC_V3 \
        --enable ARM_ARCH_TIMER \
        --enable ARM_PSCI_FW \
        --enable ARCH_VEXPRESS \
        --enable MODULES \
        --enable MODULE_UNLOAD \
        --enable DEBUG_KERNEL \
        --enable DEBUG_INFO_NONE \
        --enable PROVE_LOCKING \
        --enable LOCKDEP \
        --disable CC_OPTIMIZE_FOR_PERFORMANCE \
        --enable CC_OPTIMIZE_FOR_SIZE
    make olddefconfig
    echo "[arm64] Building Image + modules (generates Module.symvers, -j$(nproc))..."
    make -j"$(nproc)" Image modules
elif [ ! -f Module.symvers ]; then
    echo "[arm64] Generating Module.symvers..."
    make -j"$(nproc)" modules
fi

# 3. Cross-compile iot_sec_sensor.ko and static test_sensor_arm64
echo "[arm64] Cross-compiling iot_sec_sensor.ko and test_sensor_arm64..."
cd "$SCRIPT_DIR"
rm -f iot_sec_sensor.ko iot_sec_sensor.o iot_sec_sensor.mod* modules.order Module.symvers
make arm64-module KDIR="$LINUX_DIR"
make user-arm64
cp -f iot_sec_sensor.ko "$BUILD_DIR/iot_sec_sensor_arm64.ko"
file "$BUILD_DIR/iot_sec_sensor_arm64.ko"
file "$SCRIPT_DIR/test_sensor_arm64"

# 4. Download Ubuntu arm64 busybox-static
mkdir -p "$BUILD_DIR/downloads" "$BUILD_DIR/bb-extract"
if [ ! -f "$BUILD_DIR/downloads/busybox-static.deb" ]; then
    echo "[arm64] Downloading Ubuntu noble arm64 busybox-static..."
    curl -fsSL "$PORTS_BASE/dists/noble/main/binary-arm64/Packages.gz" -o "$BUILD_DIR/downloads/main-Packages.gz"
    BB_PATH="$(zcat "$BUILD_DIR/downloads/main-Packages.gz" | awk '
        /^Package: busybox-static$/ { in_pkg=1; next }
        /^Package: / { in_pkg=0 }
        in_pkg && /^Filename: / && !found { found=$2 }
        END { if (found) print found }
    ')"
    test -n "$BB_PATH" || { echo "Failed to locate arm64 busybox-static .deb" >&2; exit 1; }
    curl -fsSL "$PORTS_BASE/$BB_PATH" -o "$BUILD_DIR/downloads/busybox-static.deb"
fi

rm -rf "$ROOTFS"
mkdir -p "$ROOTFS/bin" "$ROOTFS/proc" "$ROOTFS/sys" "$ROOTFS/dev" "$ROOTFS/lib/modules"
dpkg-deb -x "$BUILD_DIR/downloads/busybox-static.deb" "$BUILD_DIR/bb-extract"
BB_BIN="$(find "$BUILD_DIR/bb-extract" -type f -name busybox | head -n 1)"
cp -f "$BB_BIN" "$ROOTFS/bin/busybox"
chmod 755 "$ROOTFS/bin/busybox"
ln -sf busybox "$ROOTFS/bin/sh"
cp -f "$BUILD_DIR/iot_sec_sensor_arm64.ko" "$ROOTFS/lib/modules/iot_sec_sensor.ko"
cp -f "$SCRIPT_DIR/test_sensor_arm64" "$ROOTFS/bin/test_sensor"
chmod 755 "$ROOTFS/bin/test_sensor"

cat > "$ROOTFS/init" <<'INIT_EOF'
#!/bin/sh
/bin/busybox mount -t proc none /proc
/bin/busybox mount -t sysfs none /sys
/bin/busybox mount -t devtmpfs none /dev 2>/dev/null || true

echo ""
echo "============================================================"
echo "[LAB02-ARM64] Kernel: $(/bin/busybox uname -a)"
echo "============================================================"

/bin/busybox insmod /lib/modules/iot_sec_sensor.ko
RC_INS=$?
echo "[LAB02-ARM64] insmod rc=$RC_INS"
/bin/busybox ls -l /dev/iot_sec_sensor
/bin/busybox ls -l /sys/class/iot_sec/iot_sec_sensor/

/bin/test_sensor
RC_TEST=$?
echo "[LAB02-ARM64] test_sensor rc=$RC_TEST"

echo "[LAB02-ARM64] cat /dev/iot_sec_sensor:"
/bin/busybox cat /dev/iot_sec_sensor

/bin/busybox rmmod iot_sec_sensor
RC_RM=$?
echo "[LAB02-ARM64] rmmod rc=$RC_RM"

echo "[LAB02-ARM64] dmesg (iot_sec / alerts / lockdep):"
/bin/busybox dmesg | /bin/busybox grep -E "iot_sec|BUG|WARNING|LOCKDEP|possible circular|Oops|Call trace" || true

if [ "$RC_INS" -eq 0 ] && [ "$RC_TEST" -eq 0 ] && [ "$RC_RM" -eq 0 ]; then
    echo "[LAB02-ARM64] ALL QEMU TESTS PASSED"
else
    echo "[LAB02-ARM64] TEST FAILURE (ins=$RC_INS test=$RC_TEST rm=$RC_RM)"
fi

/bin/busybox poweroff -f
INIT_EOF
chmod 755 "$ROOTFS/init"

(cd "$ROOTFS" && find . -print0 | cpio --null -ov --format=newc 2>/dev/null | gzip -9) > "$BUILD_DIR/initramfs.cpio.gz"

# 5. Boot QEMU AArch64 and verify results
echo "[arm64] Booting qemu-system-aarch64..."
QEMU_LOG="$BUILD_DIR/qemu_arm64.log"
timeout 120 qemu-system-aarch64 \
    -M virt -cpu cortex-a57 -smp 2 -m 512M -nographic \
    -kernel "$LINUX_DIR/arch/arm64/boot/Image" \
    -initrd "$BUILD_DIR/initramfs.cpio.gz" \
    -append "console=ttyAMA0 rdinit=/init" \
    | tee "$QEMU_LOG"

grep -q "\[LAB02-ARM64\] ALL QEMU TESTS PASSED" "$QEMU_LOG" \
    || { echo "ERROR: ARM64 QEMU verification failed!" >&2; exit 1; }
if grep -qE "BUG:|WARNING:|possible circular locking dependency|Oops:" "$QEMU_LOG"; then
    echo "ERROR: Kernel warning/BUG/LOCKDEP splat detected in QEMU log!" >&2
    exit 1
fi
echo "[arm64] Verified cleanly inside QEMU AArch64."
