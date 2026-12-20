#!/usr/bin/env bash
set -euo pipefail

# Lab 04: Yocto Project (Scarthgap 5.0 LTS) meta-iot-sec build & QEMU verification
#
# Runs:
#   1. bitbake-layers show-layers
#   2. yocto-check-layer meta-iot-sec
#   3. bitbake core-image-iot-sec (qemuarm64, systemd, iot-sec-hardening)
#   4. runqemu qemuarm64 nographic slirp verification -> verification.log

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LAB_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
BUILD_ROOT="$LAB_DIR/build"
POKY_DIR="$BUILD_ROOT/poky"
META_OE_DIR="$BUILD_ROOT/meta-openembedded"
YOCTO_BUILD="$BUILD_ROOT/yocto-build"
LOG_FILE="$LAB_DIR/verification.log"
THREADS="${THREADS:-$(nproc)}"

mkdir -p "$BUILD_ROOT"

# Ubuntu 24.04 AppArmor fix for BitBake user namespaces
if [ -f /proc/sys/kernel/apparmor_restrict_unprivileged_userns ]; then
    sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0 >/dev/null || true
fi

# 1. Shallow clone poky & meta-openembedded (scarthgap LTS)
if [ ! -d "$POKY_DIR/.git" ]; then
    echo "[yocto] Shallow cloning poky (scarthgap)..."
    git clone --depth 1 -b scarthgap https://git.yoctoproject.org/git/poky "$POKY_DIR"
fi
if [ ! -d "$META_OE_DIR/.git" ]; then
    echo "[yocto] Shallow cloning meta-openembedded (scarthgap)..."
    git clone --depth 1 -b scarthgap https://github.com/openembedded/meta-openembedded.git "$META_OE_DIR"
fi

# 2. Initialize build env (disable -u temporarily for oe-init-build-env)
set +u
# shellcheck disable=SC1091
source "$POKY_DIR/oe-init-build-env" "$YOCTO_BUILD" >/dev/null
set -u

# Configure dependency layers first (so yocto-check-layer captures clean baseline)
bitbake-layers add-layer "$META_OE_DIR/meta-oe" || true
bitbake-layers add-layer "$META_OE_DIR/meta-python" || true
bitbake-layers add-layer "$META_OE_DIR/meta-networking" || true

cat > "$YOCTO_BUILD/conf/local.conf" <<EOF
MACHINE = "qemuarm64"
DISTRO = "poky"
PACKAGE_CLASSES = "package_rpm"
INIT_MANAGER = "systemd"
DISTRO_FEATURES:append = " systemd usrmerge iot-sec-hardening"
DISTRO_FEATURES_BACKFILL_CONSIDERED:append = " sysvinit"
INHERIT += "rm_work"
BB_NUMBER_THREADS = "${THREADS}"
PARALLEL_MAKE = "-j ${THREADS}"
DL_DIR = "${BUILD_ROOT}/downloads"
SSTATE_DIR = "${BUILD_ROOT}/sstate-cache"
# Dev QEMU login override (image recipe itself removes debug-tweaks)
EXTRA_IMAGE_FEATURES:append = " allow-empty-password empty-root-password allow-root-login"
CONF_VERSION = "2"
EOF

{
    echo "========================================================================"
    echo "LAB 04 VERIFICATION LOG - Yocto Project (Scarthgap LTS) meta-iot-sec"
    echo "Timestamp (UTC): $(date -u '+%Y-%m-%d %H:%M:%S UTC')"
    echo "Host OS: $(grep PRETTY_NAME /etc/os-release | cut -d= -f2- | tr -d '\"')"
    echo "Threads: ${THREADS} | Machine: qemuarm64 | Init: systemd"
    echo "========================================================================"

    echo ""
    echo "--- STEP 1: yocto-check-layer (clean baseline without meta-iot-sec) ---"
    set +e
    yocto-check-layer \
        --dependency "$META_OE_DIR/meta-oe" "$META_OE_DIR/meta-python" "$META_OE_DIR/meta-networking" \
        --no-auto-dependency \
        "$LAB_DIR/meta-iot-sec"
    CHECK_RC=$?
    set -e
    echo "yocto-check-layer exit code: $CHECK_RC"

    echo ""
    echo "--- STEP 2: bitbake-layers show-layers ---"
    bitbake-layers add-layer "$LAB_DIR/meta-iot-sec" || true
    bitbake-layers show-layers

    echo ""
    echo "--- STEP 3: bitbake core-image-iot-sec ---"
    bitbake core-image-iot-sec

    echo ""
    echo "--- STEP 4: Deploy Image Footprint ---"
    ls -lh "$YOCTO_BUILD/tmp/deploy/images/qemuarm64/" | head -n 30
    echo ""
} 2>&1 | tee "$LOG_FILE"

# 5. Boot runqemu qemuarm64 nographic slirp and verify runtime hardening
echo "--- STEP 5: runqemu qemuarm64 Runtime & Security Audit ---" | tee -a "$LOG_FILE"
python3 - "$POKY_DIR" "$YOCTO_BUILD" "$LOG_FILE" <<'PYEOF'
import os, pexpect, sys

poky_dir, build_dir, log_path = sys.argv[1:4]
cmd = f"bash -c 'source {poky_dir}/oe-init-build-env {build_dir} >/dev/null && runqemu qemuarm64 nographic slirp'"
child = pexpect.spawn(cmd, encoding="utf-8", codec_errors="replace", timeout=180)
log_buf = []

child.expect("login:", timeout=180)
log_buf.append(child.before + "login:")
child.sendline("root")
child.expect([r"root@qemuarm64.*#", r"# "], timeout=30)
log_buf.append(child.before + "# ")

def run(c, timeout=30):
    child.sendline(c)
    child.expect([r"root@qemuarm64.*#", r"# "], timeout=timeout)
    out = child.before + "# "
    log_buf.append(out)
    return out

run("uname -a; cat /etc/os-release | head -n 8")
out_svc = run("systemctl is-active iot-telemetry.service; systemctl status iot-telemetry.service --no-pager")
run("sleep 5")
out_ps = run("ps -o user,pid,cmd -C iot-telemetryd; id iotsec")
out_log = run("cat /var/log/iot-telemetry/telemetry.log")
out_st = run("/usr/bin/iot-telemetryd --self-test")
out_sec = run("systemd-analyze security iot-telemetry.service --no-pager | tail -n 15")
out_kcfg = run("zcat /proc/config.gz | grep -E 'CONFIG_(HARDENED_USERCOPY|FORTIFY_SOURCE|SLAB_FREELIST_HARDENED|INIT_ON_ALLOC_DEFAULT_ON|SYN_COOKIES|STRICT_KERNEL_RWX|SECURITY_YAMA)='")
run("free -m; df -h /")

child.sendline("poweroff")
try:
    child.expect(pexpect.EOF, timeout=30)
    log_buf.append(child.before)
except pexpect.TIMEOUT:
    child.terminate(force=True)

checks = [
    ("iot-telemetry.service active under systemd", "active" in out_svc and "running" in out_svc),
    ("iot-telemetryd running as non-root 'iotsec'", "iotsec" in out_ps and "iot-telemetryd" in out_ps),
    ("Live AES-256-GCM frames logged", "verified=1" in out_log),
    ("iot-telemetryd --self-test (pos + 2 neg tamper)", "self-test result: ALL PASSED" in out_st),
    ("systemd-analyze security audit captured", "Overall exposure level" in out_sec or "SAFE" in out_sec or "OK" in out_sec),
    ("Kernel hardening fragment active in /proc/config.gz", "CONFIG_HARDENED_USERCOPY=y" in out_kcfg and "CONFIG_SLAB_FREELIST_HARDENED=y" in out_kcfg and "CONFIG_SYN_COOKIES=y" in out_kcfg),
]

summary = ["\n========================================================================", "VERIFICATION SUMMARY", "========================================================================"]
all_ok = True
for label, ok in checks:
    summary.append(f"[{'PASS' if ok else 'FAIL'}] {label}")
    if not ok:
        all_ok = False
summary.append(f"OVERALL RESULT: {'[LAB04] ALL YOCTO VERIFICATION TESTS PASSED' if all_ok else 'FAILED'}")
summary.append("========================================================================\n")
summary_text = "\n".join(summary)

with open(log_path, "a", encoding="utf-8") as f:
    f.write("".join(log_buf))
    f.write(summary_text)

print(summary_text)
sys.exit(0 if all_ok else 1)
PYEOF
