#!/usr/bin/env bash
set -euo pipefail

# Lab 01: Automated Verified Boot & Negative Tamper Verification Suite on QEMU AArch64
#
# Tests:
#   Check 0: U-Boot control FDT contains /signature/key-dev (RSA-2048, required = "conf")
#   Test  1: Positive Boot  - Signed fitImage passes verification & boots Linux + initramfs
#   Test 2A: Negative Test  - 1-byte flip in kernel payload MUST be rejected
#   Test 2B: Negative Test  - 1-byte flip in RSA-2048 signature MUST be rejected
#   Test 2C: Negative Test  - Unsigned fitImage MUST be rejected
#
# Captures full QEMU serial console output into verification.log.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LAB_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
BUILD_DIR="$LAB_DIR/build"
DISK_IMG="$BUILD_DIR/fitdisk.img"
LOG_FILE="$LAB_DIR/verification.log"

for req in "$BUILD_DIR/fitImage" "$BUILD_DIR/fitImage.unsigned" "$BUILD_DIR/virt-verified.dtb"; do
    test -f "$req" || { echo "Missing required artifact: $req (run sign_and_boot.sh --no-boot first)" >&2; exit 1; }
done

# 1. Create tampered FIT images with exact single-bit flips (logged for reproducibility)
echo "[tamper_test] Creating tampered FIT image fixtures..."
python3 - "$BUILD_DIR" <<'PYEOF'
import os, struct, subprocess, sys

build_dir = sys.argv[1]
src_path = os.path.join(build_dir, "fitImage")
raw = bytearray(open(src_path, "rb").read())

def fdt_struct_offsets(blob):
    magic, totalsize, off_dt_struct, off_dt_strings = struct.unpack(">IIII", blob[:16])
    assert magic == 0xd00dfeed, f"Bad FDT magic: {hex(magic)}"
    pos = off_dt_struct
    path = []
    props = {}
    while True:
        token = struct.unpack(">I", blob[pos:pos+4])[0]
        pos += 4
        if token == 1:  # FDT_BEGIN_NODE
            end = blob.index(b"\x00", pos)
            name = blob[pos:end].decode("ascii")
            path.append(name)
            pos = (end + 4) & ~3
        elif token == 2:  # FDT_END_NODE
            path.pop()
        elif token == 3:  # FDT_PROP
            length, nameoff = struct.unpack(">II", blob[pos:pos+8])
            pos += 8
            send = blob.index(b"\x00", off_dt_strings + nameoff)
            pname = blob[off_dt_strings + nameoff:send].decode("ascii")
            full = "/".join(p for p in path if p) + "/" + pname
            props[full] = (pos, length)
            pos = (pos + length + 3) & ~3
        elif token == 4:  # FDT_NOP
            continue
        elif token == 9:  # FDT_END
            break
        else:
            raise ValueError(f"Unknown FDT token {token} at {pos-4}")
    return props

props = fdt_struct_offsets(raw)

# Tamper A: flip 1 bit in the middle of images/kernel-1/data
k_off, k_len = props["images/kernel-1/data"]
k_flip = k_off + (k_len // 2)
tampered_k = bytearray(raw)
old_k = tampered_k[k_flip]
tampered_k[k_flip] ^= 0x01
open(os.path.join(build_dir, "fitImage.tampered_kernel"), "wb").write(tampered_k)
print(f"TAMPER_KERNEL: offset=0x{k_flip:x} (kernel data 0x{k_off:x} len={k_len}) byte 0x{old_k:02x} -> 0x{tampered_k[k_flip]:02x}")

# Tamper B: flip 1 bit in the middle of configurations/conf-1/signature-1/value
s_off, s_len = props["configurations/conf-1/signature-1/value"]
s_flip = s_off + (s_len // 2)
tampered_s = bytearray(raw)
old_s = tampered_s[s_flip]
tampered_s[s_flip] ^= 0x01
open(os.path.join(build_dir, "fitImage.tampered_sig"), "wb").write(tampered_s)
print(f"TAMPER_SIG:    offset=0x{s_flip:x} (sig value 0x{s_off:x} len={s_len}) byte 0x{old_s:02x} -> 0x{tampered_s[s_flip]:02x}")
PYEOF

# 2. Rebuild FAT32 disk image with all 4 FIT images
dd if=/dev/zero of="$DISK_IMG" bs=1M count=192 status=none
mkfs.vfat -F 32 -n FITBOOT "$DISK_IMG" >/dev/null
mcopy -i "$DISK_IMG" "$BUILD_DIR/fitImage" "::/fitImage"
mcopy -i "$DISK_IMG" "$BUILD_DIR/fitImage.tampered_kernel" "::/fitImage.tampered_kernel"
mcopy -i "$DISK_IMG" "$BUILD_DIR/fitImage.tampered_sig" "::/fitImage.tampered_sig"
mcopy -i "$DISK_IMG" "$BUILD_DIR/fitImage.unsigned" "::/fitImage.unsigned"

# 3. Choose BIOS image (fused u-boot-verified.bin if CONFIG_OF_SEPARATE mode was used)
if [ -f "$BUILD_DIR/u-boot-verified.bin" ]; then
    QEMU_BIOS="$BUILD_DIR/u-boot-verified.bin"
    QEMU_DTB=""
else
    QEMU_BIOS="$BUILD_DIR/u-boot.bin"
    QEMU_DTB="$BUILD_DIR/virt-verified.dtb"
fi

# 4. Run real QEMU AArch64 verification suite using pexpect
python3 - "$QEMU_BIOS" "$QEMU_DTB" "$DISK_IMG" "$LOG_FILE" <<'PYEOF'
import datetime, os, pexpect, shlex, sys

bios, dtb, disk_img, log_path = sys.argv[1:5]

def qemu_cmd():
    cmd = [
        "qemu-system-aarch64",
        "-M", "virt",
        "-cpu", "cortex-a57",
        "-smp", "2",
        "-m", "1024M",
        "-nographic",
        "-bios", bios,
    ]
    if dtb:
        cmd += ["-dtb", dtb]
    cmd += [
        "-drive", f"if=none,file={disk_img},format=raw,id=hd0",
        "-device", "virtio-blk-device,drive=hd0",
    ]
    return " ".join(shlex.quote(c) for c in cmd)

def spawn_uboot():
    child = pexpect.spawn(qemu_cmd(), encoding="utf-8", codec_errors="replace", timeout=30)
    buf = []
    # Interrupt autoboot as soon as banner/countdown appears
    idx = child.expect(["Hit any key to stop autoboot", "=> "], timeout=25)
    buf.append(child.before + (child.after if isinstance(child.after, str) else ""))
    if idx == 0:
        child.send("\r")
        child.expect("=> ", timeout=15)
        buf.append(child.before + "=> ")
    return child, "".join(buf)

def run_cmd(child, cmd, timeout=30):
    child.sendline(cmd)
    child.expect("=> ", timeout=timeout)
    return child.before + "=> "

def quit_qemu(child):
    try:
        child.send("\x01x")
        child.expect(pexpect.EOF, timeout=10)
    except Exception:
        child.terminate(force=True)

sections = []
summary = []

header = (
    "========================================================================\n"
    "LAB 01 VERIFICATION LOG - U-Boot FIT Verified Boot (QEMU AArch64 virt)\n"
    f"Timestamp (UTC): {datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%d %H:%M:%S UTC')}\n"
    f"BIOS: {os.path.basename(bios)} | External DTB arg: {os.path.basename(dtb) if dtb else 'embedded (CONFIG_OF_SEPARATE=y)'}\n"
    "========================================================================\n"
)
sections.append(header)

# --- Check 0: Control FDT public key inspection ---
print("[RUN] Check 0: U-Boot version & /signature control FDT inspection...", flush=True)
child, out = spawn_uboot()
out += run_cmd(child, "version")
out += run_cmd(child, "fdt addr $fdtcontroladdr")
sig_out = run_cmd(child, "fdt print /signature")
out += sig_out
quit_qemu(child)
ok0 = ("key-dev" in sig_out and "rsa2048" in sig_out and 'required = "conf"' in sig_out)
summary.append(("CHECK 0 - Control FDT /signature/key-dev", ok0))
sections.append(f"\n--- CHECK 0: Control FDT /signature Inspection [{'PASS' if ok0 else 'FAIL'}] ---\n{out}\n")

# --- Test 1: Positive Verified Boot ---
print("[RUN] Test 1: Positive Verified Boot (signed fitImage)...", flush=True)
child, out = spawn_uboot()
out += run_cmd(child, 'setenv bootargs "console=ttyAMA0 earlycon=pl011,0x09000000 rdinit=/init lab01_autoshutdown=1"')
out += run_cmd(child, "virtio scan")
out += run_cmd(child, "fatload virtio 0 0x50000000 fitImage", timeout=60)
child.sendline("bootm 0x50000000")
pos_buf = []
ok_sig = False
ok_kernel = False
ok_init = False
try:
    child.expect(pexpect.EOF, timeout=90)
    pos_text = child.before
except pexpect.TIMEOUT:
    pos_text = child.before
    child.terminate(force=True)
out += pos_text
ok_sig = ("sha256,rsa2048:dev+" in pos_text and "OK" in pos_text)
ok_kernel = ("Starting kernel" in pos_text and "Booting Linux" in pos_text)
ok_init = ("[LAB01] VERIFIED BOOT SUCCESSFUL" in pos_text)
ok1 = ok_sig and ok_kernel and ok_init
summary.append(("TEST 1  - Positive Verified Boot (fitImage)", ok1))
sections.append(
    f"\n--- TEST 1: Positive Verified Boot (Signed fitImage) [{'PASS' if ok1 else 'FAIL'}] ---\n"
    f"Assertions: sig_ok={ok_sig}, kernel_booted={ok_kernel}, init_marker={ok_init}\n"
    f"{out}\n"
)

# --- Negative Tests 2A, 2B, 2C ---
neg_cases = [
    ("TEST 2A - Negative Kernel Tamper (1-bit flip)", "fitImage.tampered_kernel",
     ["error!", "Bad Data Hash", "Verification failed", "ERROR:"]),
    ("TEST 2B - Negative RSA Signature Tamper (1-bit flip)", "fitImage.tampered_sig",
     ["dev-", "Verification failed", "Bad Data Hash", "ERROR:"]),
    ("TEST 2C - Negative Unsigned FIT Image", "fitImage.unsigned",
     ["Failed to verify required signature", "Bad Data Hash", "ERROR:", "Can't get"]),
]

for title, fname, markers in neg_cases:
    print(f"[RUN] {title} ({fname})...", flush=True)
    child, out = spawn_uboot()
    out += run_cmd(child, "virtio scan")
    out += run_cmd(child, f"fatload virtio 0 0x50000000 {fname}", timeout=60)
    boot_out = run_cmd(child, "bootm 0x50000000", timeout=60)
    out += boot_out
    quit_qemu(child)
    rejected = ("Starting kernel" not in boot_out) and any(m in boot_out for m in markers)
    summary.append((title, rejected))
    sections.append(
        f"\n--- {title} ({fname}) [{'PASS (REJECTED)' if rejected else 'FAIL'}] ---\n"
        f"{out}\n"
    )

# --- Summary ---
summary_lines = ["\n========================================================================", "VERIFICATION SUMMARY", "========================================================================"]
all_ok = True
for name, passed in summary:
    status = "PASS" if passed else "FAIL"
    if not passed:
        all_ok = False
    summary_lines.append(f"[{status}] {name}")
summary_lines.append(f"OVERALL RESULT: {'ALL TESTS PASSED' if all_ok else 'ONE OR MORE TESTS FAILED'}")
summary_lines.append("========================================================================")
summary_text = "\n".join(summary_lines) + "\n"
sections.append(summary_text)

with open(log_path, "w", encoding="utf-8") as f:
    f.write("".join(sections))

print(summary_text)
sys.exit(0 if all_ok else 1)
PYEOF
