#!/usr/bin/env bash
set -euo pipefail

# Lab 01: Generate RSA-2048 signing keypair, embed public key into U-Boot DTB,
# sign FIT image (SHA-256 + RSA-2048), build FAT32 disk image, and optionally boot QEMU.
#
# Usage:
#   ./src/sign_and_boot.sh                 # Sign, create disk, and boot QEMU interactively
#   ./src/sign_and_boot.sh --no-boot       # Sign and create disk image only
#   ./src/sign_and_boot.sh --image <name>  # Boot a specific FIT filename from fitdisk.img

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LAB_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
BUILD_DIR="$LAB_DIR/build"
KEYS_DIR="$LAB_DIR/keys"
MKIMAGE="$BUILD_DIR/mkimage"
NO_BOOT=0
BOOT_IMAGE="fitImage"

while [ $# -gt 0 ]; do
    case "$1" in
        --no-boot) NO_BOOT=1; shift ;;
        --image) BOOT_IMAGE="$2"; shift 2 ;;
        *) echo "Unknown argument: $1" >&2; exit 1 ;;
    esac
done

mkdir -p "$KEYS_DIR"

# 1. Generate ephemeral RSA-2048 keypair (keys/ is in .gitignore!)
if [ ! -f "$KEYS_DIR/dev.key" ] || [ ! -f "$KEYS_DIR/dev.crt" ]; then
    echo "[sign_and_boot] Generating RSA-2048 signing keypair in $KEYS_DIR/ ..."
    openssl genrsa -out "$KEYS_DIR/dev.key" 2048
    chmod 600 "$KEYS_DIR/dev.key"
    openssl req -batch -new -x509 \
        -key "$KEYS_DIR/dev.key" \
        -out "$KEYS_DIR/dev.crt" \
        -subj "/CN=Lab01 U-Boot Verified Boot Dev Key/" \
        -days 365
else
    echo "[sign_and_boot] Reusing existing RSA-2048 keypair in $KEYS_DIR/"
fi

# 2. Copy base QEMU virt DTB and sign FIT image (embedding public key with required = "conf")
cp -f "$BUILD_DIR/virt-kernel.dtb" "$BUILD_DIR/virt-verified.dtb"

echo "[sign_and_boot] Signing FIT image with RSA-2048 / SHA-256..."
"$MKIMAGE" -f "$SCRIPT_DIR/fit-image.its" \
    -K "$BUILD_DIR/virt-verified.dtb" \
    -k "$KEYS_DIR" \
    -r "$BUILD_DIR/fitImage"

echo "[sign_and_boot] Building unsigned FIT image (negative test fixture)..."
"$MKIMAGE" -f "$SCRIPT_DIR/fit-image-unsigned.its" \
    "$BUILD_DIR/fitImage.unsigned"

# 3. Verify embedded public key node exists in control DTB with required = "conf"
echo "[sign_and_boot] Verifying /signature/key-dev in virt-verified.dtb..."
dtc -I dtb -O dts "$BUILD_DIR/virt-verified.dtb" 2>/dev/null \
    | awk '/signature \{/,/^\t\};/' \
    | tee "$BUILD_DIR/signature-node.dts"

grep -q 'required = "conf";' "$BUILD_DIR/signature-node.dts" \
    || { echo "ERROR: required = \"conf\" not found in virt-verified.dtb!" >&2; exit 1; }

# Only build a fused u-boot-verified.bin when CONFIG_OF_BOARD is disabled
# (with CONFIG_OF_BOARD=y, QEMU's -dtb argument supplies the control FDT).
if [ -f "$BUILD_DIR/u-boot/.config" ] \
    && grep -q '^CONFIG_OF_SEPARATE=y' "$BUILD_DIR/u-boot/.config" \
    && ! grep -q '^CONFIG_OF_BOARD=y' "$BUILD_DIR/u-boot/.config" \
    && [ -f "$BUILD_DIR/u-boot-nodtb.bin" ]; then
    cat "$BUILD_DIR/u-boot-nodtb.bin" "$BUILD_DIR/virt-verified.dtb" > "$BUILD_DIR/u-boot-verified.bin"
    echo "[sign_and_boot] Updated fused firmware image (OF_SEPARATE, !OF_BOARD): $BUILD_DIR/u-boot-verified.bin"
else
    rm -f "$BUILD_DIR/u-boot-verified.bin"
fi

# 4. Build FAT32 disk image containing FIT images
DISK_IMG="$BUILD_DIR/fitdisk.img"
echo "[sign_and_boot] Creating 128 MiB FAT32 VirtIO disk image: $DISK_IMG"
dd if=/dev/zero of="$DISK_IMG" bs=1M count=128 status=none
mkfs.vfat -F 32 -n FITBOOT "$DISK_IMG" >/dev/null
mcopy -i "$DISK_IMG" "$BUILD_DIR/fitImage" "::/fitImage"
mcopy -i "$DISK_IMG" "$BUILD_DIR/fitImage.unsigned" "::/fitImage.unsigned"
mdir -i "$DISK_IMG" ::/

if [ "$NO_BOOT" -eq 1 ]; then
    echo "[sign_and_boot] --no-boot specified; artifacts ready."
    exit 0
fi

# 5. Interactive QEMU boot (prefers fused u-boot-verified.bin when present)
if [ -f "$BUILD_DIR/u-boot-verified.bin" ]; then
    QEMU_BIOS="$BUILD_DIR/u-boot-verified.bin"
    DTB_ARGS=()
else
    QEMU_BIOS="$BUILD_DIR/u-boot.bin"
    DTB_ARGS=("-dtb" "$BUILD_DIR/virt-verified.dtb")
fi

echo "[sign_and_boot] Launching QEMU (BIOS=$QEMU_BIOS, image=$BOOT_IMAGE)"
echo "[sign_and_boot] At U-Boot prompt run:"
echo "  setenv bootargs \"console=ttyAMA0 earlycon=pl011,0x09000000 rdinit=/init\""
echo "  virtio scan; fatload virtio 0 0x50000000 $BOOT_IMAGE; bootm 0x50000000"
exec qemu-system-aarch64 \
    -M virt -cpu cortex-a57 -smp 2 -m 1024M -nographic \
    -bios "$QEMU_BIOS" "${DTB_ARGS[@]}" \
    -drive if=none,file="$DISK_IMG",format=raw,id=hd0 \
    -device virtio-blk-device,drive=hd0
