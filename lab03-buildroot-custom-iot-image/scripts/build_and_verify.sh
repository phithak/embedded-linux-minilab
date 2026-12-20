#!/usr/bin/env bash
set -euo pipefail

# Lab 03: Reproducible Buildroot BR2_EXTERNAL build + QEMU AArch64 verification
#
# Single-command reproducible build:
#   make -C build/buildroot O=build/output BR2_EXTERNAL=$PWD/external qemu_aarch64_iot_sec_defconfig
#   make -C build/buildroot O=build/output BR2_EXTERNAL=$PWD/external -j$(nproc)

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LAB_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
BUILD_DIR="$LAB_DIR/build"
BR_DIR="$BUILD_DIR/buildroot"
OUT_DIR="$BUILD_DIR/output"
BR_TAG="${BR_TAG:-2026.02}"
LOG_FILE="$LAB_DIR/verification.log"

mkdir -p "$BUILD_DIR"

# 1. Shallow clone Buildroot LTS (2026.02 recommended for Ubuntu 26.04 / GCC 15)
if [ ! -d "$BR_DIR/.git" ]; then
    echo "[buildroot] Cloning Buildroot ($BR_TAG)..."
    if ! git clone --depth 1 --branch "$BR_TAG" https://github.com/buildroot/buildroot.git "$BR_DIR"; then
        echo "[buildroot] Tag $BR_TAG unavailable; trying 2025.02.x..."
        git clone --depth 1 --branch 2025.02.x https://github.com/buildroot/buildroot.git "$BR_DIR"
    fi
else
    echo "[buildroot] Reusing existing Buildroot tree at $BR_DIR"
fi

# Ensure scripts are executable
chmod +x "$LAB_DIR/external/board/iot-sec/post-build.sh" \
         "$LAB_DIR/external/board/iot-sec/rootfs-overlay/etc/init.d/"*

# 2. Configure & build reproducible BSP
{
    echo "========================================================================"
    echo "LAB 03 VERIFICATION LOG - Buildroot Custom IoT BSP (BR2_EXTERNAL)"
    echo "Timestamp (UTC): $(date -u '+%Y-%m-%d %H:%M:%S UTC')"
    echo "Host OS: $(grep PRETTY_NAME /etc/os-release | cut -d= -f2- | tr -d '\"')"
    echo "Buildroot Version: $(cat "$BR_DIR/Makefile" | awk -F':= ' '/^export BR2_VERSION :=/{print $2}')"
    echo "Target: QEMU AArch64 virt (Read-Only RootFS + Mbed TLS + Hardening)"
    echo "========================================================================"
    echo ""
    echo "--- STEP 1: Defconfig & Build ---"
    make -C "$BR_DIR" O="$OUT_DIR" BR2_EXTERNAL="$LAB_DIR/external" qemu_aarch64_iot_sec_defconfig
    make -C "$BR_DIR" O="$OUT_DIR" BR2_EXTERNAL="$LAB_DIR/external" -j"$(nproc)"

    echo ""
    echo "--- STEP 2: Artifact Footprint & Binary Hardening ---"
    ls -lh "$OUT_DIR/images/Image" "$OUT_DIR/images/rootfs.ext4"
    du -sh "$OUT_DIR/target" "$OUT_DIR/target/usr/bin/iot-telemetryd"
    echo "iot-telemetryd ELF hardening headers (RELRO / BIND_NOW / NX):"
    readelf -lW "$OUT_DIR/target/usr/bin/iot-telemetryd" | grep -E "GNU_RELRO|GNU_STACK" || true
    readelf -dW "$OUT_DIR/target/usr/bin/iot-telemetryd" | grep -E "BIND_NOW|FLAGS|mbedcrypto" || true
    echo ""
} 2>&1 | tee "$LOG_FILE"

# 3. Boot QEMU AArch64 and run comprehensive runtime verification via pexpect
echo "--- STEP 3: QEMU AArch64 Runtime & Security Verification ---" | tee -a "$LOG_FILE"
python3 - "$OUT_DIR/images/Image" "$OUT_DIR/images/rootfs.ext4" "$LOG_FILE" <<'PYEOF'
import pexpect, shlex, sys

kernel, rootfs, log_path = sys.argv[1:4]
cmd = " ".join(shlex.quote(x) for x in [
    "qemu-system-aarch64",
    "-M", "virt",
    "-cpu", "cortex-a57",
    "-smp", "2",
    "-m", "512M",
    "-nographic",
    "-kernel", kernel,
    "-drive", f"file={rootfs},if=none,format=raw,id=hd0",
    "-device", "virtio-blk-device,drive=hd0",
    "-append", "rootwait root=/dev/vda ro console=ttyAMA0",
])

child = pexpect.spawn(cmd, encoding="utf-8", codec_errors="replace", timeout=90)
log_buf = []

child.expect("login:", timeout=90)
log_buf.append(child.before + "login:")
child.sendline("root")
child.expect([r"# ", r"~# "], timeout=20)
log_buf.append(child.before + "# ")

def run(cmd_str, timeout=25):
    child.sendline(cmd_str)
    child.expect([r"# ", r"~# "], timeout=timeout)
    out = child.before + "# "
    log_buf.append(out)
    return out

out_uname = run("uname -a; cat /etc/iot-sec-release")
out_ro = run("mount | grep ' / '; touch /etc/ro_fail_test 2>&1 || echo RO_ENFORCED_OK; touch /tmp/rw_ok && rm /tmp/rw_ok && echo TMP_RW_OK")
run("sleep 5")
out_ps = run("ps | grep '[i]ot-telemetryd'; id iotsec")
out_log = run("cat /var/log/iot-telemetry.log")
out_st = run("/usr/bin/iot-telemetryd --self-test")
out_sysctl = run("sysctl kernel.kptr_restrict kernel.dmesg_restrict kernel.randomize_va_space net.ipv4.conf.all.rp_filter net.ipv4.conf.all.accept_redirects fs.protected_symlinks fs.protected_hardlinks")
out_mem = run("free -m; df -h / /tmp /var/log")

child.sendline("poweroff")
try:
    child.expect(pexpect.EOF, timeout=20)
    log_buf.append(child.before)
except pexpect.TIMEOUT:
    child.terminate(force=True)

checks = [
    ("Read-Only RootFS enforced (/etc write blocked)", "RO_ENFORCED_OK" in out_ro and "ro," in out_ro),
    ("tmpfs /tmp writable", "TMP_RW_OK" in out_ro),
    ("iot-telemetryd running as non-root 'iotsec'", "iotsec" in out_ps and "iot-telemetryd" in out_ps),
    ("Live authenticated AES-256-GCM frames logged", "verified=1" in out_log and "uid=" in out_log),
    ("iot-telemetryd --self-test (pos + 2 neg tamper)", "self-test result: ALL PASSED" in out_st),
    ("Kernel hardening sysctl active", "kptr_restrict = 2" in out_sysctl and "dmesg_restrict = 1" in out_sysctl and "randomize_va_space = 2" in out_sysctl and "protected_symlinks = 1" in out_sysctl),
]

summary = ["\n========================================================================", "VERIFICATION SUMMARY", "========================================================================"]
all_ok = True
for label, ok in checks:
    summary.append(f"[{'PASS' if ok else 'FAIL'}] {label}")
    if not ok:
        all_ok = False
summary.append(f"OVERALL RESULT: {'[LAB03] ALL BUILDROOT VERIFICATION TESTS PASSED' if all_ok else 'FAILED'}")
summary.append("========================================================================\n")
summary_text = "\n".join(summary)

with open(log_path, "a", encoding="utf-8") as f:
    f.write("".join(log_buf))
    f.write(summary_text)

print(summary_text)
sys.exit(0 if all_ok else 1)
PYEOF
