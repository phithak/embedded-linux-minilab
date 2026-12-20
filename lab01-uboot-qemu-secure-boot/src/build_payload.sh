#!/usr/bin/env bash
set -euo pipefail

# Lab 01: Prepare AArch64 Linux kernel (Image.gz), minimal BusyBox initramfs,
# and matching QEMU virt Flattened Device Tree (virt-kernel.dtb).

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LAB_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
BUILD_DIR="$LAB_DIR/build"
DL_DIR="$BUILD_DIR/downloads"
ROOTFS="$BUILD_DIR/initramfs-root"
PORTS_BASE="http://ports.ubuntu.com/ubuntu-ports"

mkdir -p "$DL_DIR"

# 1. Fetch official Ubuntu 24.04 (noble) arm64 kernel image package
echo "[build_payload] Querying Ubuntu noble arm64 main Packages.gz..."
curl -fsSL "$PORTS_BASE/dists/noble/main/binary-arm64/Packages.gz" -o "$DL_DIR/main-Packages.gz"

KERNEL_DEB_PATH="$(zcat "$DL_DIR/main-Packages.gz" | awk '
    /^Package: linux-image-6\.8\.[0-9]+-[0-9]+-generic$/ { in_pkg=1; next }
    /^Package: / { in_pkg=0 }
    in_pkg && /^Filename: / && !found { found=$2 }
    END { if (found) print found }
')"
if [ -z "$KERNEL_DEB_PATH" ]; then
    # Fallback to any linux-image-*-generic package
    KERNEL_DEB_PATH="$(zcat "$DL_DIR/main-Packages.gz" | awk '
        /^Package: linux-image-[0-9].*-generic$/ { in_pkg=1; next }
        /^Package: / { in_pkg=0 }
        in_pkg && /^Filename: / && !found { found=$2 }
        END { if (found) print found }
    ')"
fi
test -n "$KERNEL_DEB_PATH" || { echo "Failed to locate arm64 kernel .deb" >&2; exit 1; }
echo "[build_payload] Downloading $PORTS_BASE/$KERNEL_DEB_PATH"
curl -fsSL "$PORTS_BASE/$KERNEL_DEB_PATH" -o "$DL_DIR/linux-image.deb"

rm -rf "$BUILD_DIR/kernel-extract"
mkdir -p "$BUILD_DIR/kernel-extract"
dpkg-deb -x "$DL_DIR/linux-image.deb" "$BUILD_DIR/kernel-extract"

VMLINUZ="$(find "$BUILD_DIR/kernel-extract/boot" -maxdepth 1 -name 'vmlinuz-*' | head -n 1)"
test -f "$VMLINUZ" || { echo "vmlinuz not found inside extracted kernel .deb" >&2; exit 1; }
echo "[build_payload] Extracted kernel: $(file "$VMLINUZ")"

if file "$VMLINUZ" | grep -qi "gzip compressed"; then
    cp -f "$VMLINUZ" "$BUILD_DIR/Image.gz"
else
    gzip -9 -c "$VMLINUZ" > "$BUILD_DIR/Image.gz"
fi
echo "[build_payload] Prepared $BUILD_DIR/Image.gz ($(du -h "$BUILD_DIR/Image.gz" | cut -f1))"

# 2. Fetch official Ubuntu 24.04 (noble) arm64 busybox-static
BUSYBOX_DEB_PATH="$(zcat "$DL_DIR/main-Packages.gz" | awk '
    /^Package: busybox-static$/ { in_pkg=1; next }
    /^Package: / { in_pkg=0 }
    in_pkg && /^Filename: / && !found { found=$2 }
    END { if (found) print found }
')"
if [ -z "$BUSYBOX_DEB_PATH" ]; then
    echo "[build_payload] Querying Ubuntu noble arm64 universe Packages.gz for busybox-static..."
    curl -fsSL "$PORTS_BASE/dists/noble/universe/binary-arm64/Packages.gz" -o "$DL_DIR/universe-Packages.gz"
    BUSYBOX_DEB_PATH="$(zcat "$DL_DIR/universe-Packages.gz" | awk '
        /^Package: busybox-static$/ { in_pkg=1; next }
        /^Package: / { in_pkg=0 }
        in_pkg && /^Filename: / && !found { found=$2 }
        END { if (found) print found }
    ')"
fi
test -n "$BUSYBOX_DEB_PATH" || { echo "Failed to locate arm64 busybox-static .deb" >&2; exit 1; }
echo "[build_payload] Downloading $PORTS_BASE/$BUSYBOX_DEB_PATH"
curl -fsSL "$PORTS_BASE/$BUSYBOX_DEB_PATH" -o "$DL_DIR/busybox-static.deb"

rm -rf "$BUILD_DIR/bb-extract" "$ROOTFS"
mkdir -p "$BUILD_DIR/bb-extract" "$ROOTFS/bin" "$ROOTFS/proc" "$ROOTFS/sys" "$ROOTFS/dev"
dpkg-deb -x "$DL_DIR/busybox-static.deb" "$BUILD_DIR/bb-extract"

BB_BIN="$(find "$BUILD_DIR/bb-extract" -type f -name busybox | head -n 1)"
test -n "$BB_BIN" || { echo "busybox binary not found inside busybox-static .deb" >&2; exit 1; }
cp -f "$BB_BIN" "$ROOTFS/bin/busybox"
chmod 755 "$ROOTFS/bin/busybox"
echo "[build_payload] BusyBox binary: $(file "$ROOTFS/bin/busybox")"
ln -sf busybox "$ROOTFS/bin/sh"

cat > "$ROOTFS/init" <<'INIT_EOF'
#!/bin/sh
/bin/busybox mount -t proc none /proc
/bin/busybox mount -t sysfs none /sys
/bin/busybox mount -t devtmpfs none /dev 2>/dev/null || true

echo ""
echo "============================================================"
echo "[LAB01] VERIFIED BOOT SUCCESSFUL - LINUX KERNEL + INITRAMFS"
echo "Kernel:  $(/bin/busybox uname -a)"
echo "Cmdline: $(/bin/busybox cat /proc/cmdline)"
echo "Uptime:  $(/bin/busybox cat /proc/uptime)"
echo "============================================================"
echo ""

if /bin/busybox grep -q "lab01_autoshutdown=1" /proc/cmdline; then
    echo "[LAB01] Auto-shutdown requested; powering off cleanly..."
    /bin/busybox poweroff -f
fi

exec /bin/sh
INIT_EOF
chmod 755 "$ROOTFS/init"

(cd "$ROOTFS" && find . -print0 | cpio --null -ov --format=newc 2>/dev/null | gzip -9) > "$BUILD_DIR/initramfs.cpio.gz"
echo "[build_payload] Prepared $BUILD_DIR/initramfs.cpio.gz ($(du -h "$BUILD_DIR/initramfs.cpio.gz" | cut -f1))"

# 3. Dump matching QEMU virt Device Tree Blob
# IMPORTANT: Pass -bios build/u-boot.bin so QEMU emits the exact same hardware DTB
# (without -bios, QEMU adds pl061@9030000 / gpio-keys which are absent under -bios,
# causing Linux amba_read_periphid() to hit a synchronous external abort!).
BIOS_ARG=()
if [ -f "$BUILD_DIR/u-boot.bin" ]; then
    BIOS_ARG=("-bios" "$BUILD_DIR/u-boot.bin")
fi
DUMMY_DISK="$BUILD_DIR/dummy-dump.img"
truncate -s 1M "$DUMMY_DISK"
qemu-system-aarch64 \
    -M virt,dumpdtb="$BUILD_DIR/virt-kernel.dtb" \
    -cpu cortex-a57 -smp 2 -m 1024M -nographic \
    "${BIOS_ARG[@]}" \
    -drive if=none,file="$DUMMY_DISK",format=raw,id=hd0 \
    -device virtio-blk-device,drive=hd0
rm -f "$DUMMY_DISK"

echo "[build_payload] Dumped $BUILD_DIR/virt-kernel.dtb ($(du -h "$BUILD_DIR/virt-kernel.dtb" | cut -f1))"
dtc -I dtb -O dts "$BUILD_DIR/virt-kernel.dtb" 2>/dev/null | sed -n '1,30p'
