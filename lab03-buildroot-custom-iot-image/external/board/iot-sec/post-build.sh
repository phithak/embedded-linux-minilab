#!/usr/bin/env bash
set -euo pipefail

TARGET_DIR="$1"

mkdir -p "$TARGET_DIR/var/log" "$TARGET_DIR/var/run" "$TARGET_DIR/var/tmp" "$TARGET_DIR/run" "$TARGET_DIR/tmp"
chmod 1777 "$TARGET_DIR/tmp" "$TARGET_DIR/var/tmp"

for f in \
    "$TARGET_DIR/etc/init.d/S15hardening" \
    "$TARGET_DIR/etc/init.d/S90iot-telemetry"; do
    if [ -f "$f" ]; then
        chmod 0755 "$f"
    fi
done

cat > "$TARGET_DIR/etc/iot-sec-release" <<EOF
BSP_NAME=IOT_SEC_BR2
LAB=Lab03-Buildroot-BR2_EXTERNAL
BUILD_UTC=$(date -u '+%Y-%m-%dT%H:%M:%SZ')
ROOTFS_MODE=read-only
EOF
