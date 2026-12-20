#!/usr/bin/env bash
set -euo pipefail

# Lab 01: Build custom U-Boot for QEMU AArch64 (virt) with FIT Verified Boot
#
# Usage:
#   ./src/build_uboot.sh                  # Standard qemu_arm64_defconfig build
#   ./src/build_uboot.sh --of-separate    # Embed EXT_DTB via CONFIG_OF_SEPARATE=y
#
# Env vars:
#   UBOOT_TAG   Upstream git tag (default: v2025.01)
#   EXT_DTB     Optional external DTB to bundle into u-boot.bin (with --of-separate)

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LAB_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
BUILD_DIR="$LAB_DIR/build"
UBOOT_DIR="$BUILD_DIR/u-boot"
UBOOT_TAG="${UBOOT_TAG:-v2025.01}"
OF_SEPARATE=0

for arg in "$@"; do
    case "$arg" in
        --of-separate) OF_SEPARATE=1 ;;
        *) echo "Unknown argument: $arg" >&2; exit 1 ;;
    esac
done

mkdir -p "$BUILD_DIR"

if [ ! -d "$UBOOT_DIR/.git" ]; then
    echo "[build_uboot] Cloning U-Boot ($UBOOT_TAG)..."
    git clone --depth 1 --branch "$UBOOT_TAG" https://github.com/u-boot/u-boot.git "$UBOOT_DIR"
else
    echo "[build_uboot] Reusing existing U-Boot checkout at $UBOOT_DIR"
fi

cd "$UBOOT_DIR"
export CROSS_COMPILE=aarch64-linux-gnu-
export ARCH=arm64

make qemu_arm64_defconfig

# Enable Verified Boot (FIT + RSA-2048 + SHA-256) and VirtIO/FAT boot support
./scripts/config --enable FIT
./scripts/config --enable FIT_SIGNATURE
./scripts/config --enable FIT_VERBOSE
./scripts/config --enable RSA
./scripts/config --enable SHA256
./scripts/config --enable CMD_FDT
./scripts/config --enable CMD_VIRTIO
./scripts/config --enable VIRTIO_BLK
./scripts/config --enable CMD_FAT
./scripts/config --enable FS_FAT
# Hardening: block unsigned legacy uImage format bypass
./scripts/config --disable LEGACY_IMAGE_FORMAT
# Increase bootm buffer for uncompressed ARM64 Linux Image (64 MiB)
./scripts/config --set-val SYS_BOOTM_LEN 0x4000000

if [ "$OF_SEPARATE" -eq 1 ]; then
    echo "[build_uboot] Configuring CONFIG_OF_SEPARATE=y (fused firmware control FDT)"
    ./scripts/config --disable OF_BOARD
    ./scripts/config --disable OF_HAS_PRIOR_STAGE
    ./scripts/config --enable OF_SEPARATE
    ./scripts/config --set-str DEFAULT_DEVICE_TREE "qemu-arm64"
fi

make olddefconfig

MAKE_ARGS=("-j$(nproc)")
if [ -n "${EXT_DTB:-}" ]; then
    EXT_DTB_ABS="$(realpath "$EXT_DTB")"
    echo "[build_uboot] Embedding EXT_DTB=$EXT_DTB_ABS"
    MAKE_ARGS+=("EXT_DTB=$EXT_DTB_ABS")
fi

make "${MAKE_ARGS[@]}"

cp -f u-boot.bin "$BUILD_DIR/u-boot.bin"
if [ -f u-boot-nodtb.bin ]; then
    cp -f u-boot-nodtb.bin "$BUILD_DIR/u-boot-nodtb.bin"
fi
if [ -f tools/mkimage ]; then
    cp -f tools/mkimage "$BUILD_DIR/mkimage"
    chmod +x "$BUILD_DIR/mkimage"
fi

if [ "$OF_SEPARATE" -eq 1 ] && [ -n "${EXT_DTB:-}" ]; then
    cat "$BUILD_DIR/u-boot-nodtb.bin" "$(realpath "$EXT_DTB")" > "$BUILD_DIR/u-boot-verified.bin"
    echo "[build_uboot] Wrote fused verified U-Boot: $BUILD_DIR/u-boot-verified.bin"
fi

echo "[build_uboot] Done:"
ls -lh "$BUILD_DIR/u-boot.bin" "$BUILD_DIR/mkimage"
