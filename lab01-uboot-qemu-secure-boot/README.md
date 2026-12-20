# Lab 01 — U-Boot Bootloader, Device Tree & Verified Boot (QEMU AArch64)

**Objective:** Build and verify a secure boot **Chain of Trust (Verified Boot)** using **U-Boot + signed FIT Image (RSA-2048 / SHA-256) + Device Tree (DTB)** on **QEMU AArch64 (`virt`)**.  
**Estimated Disk Usage:** ~2–3 GB  
**Key Technologies:** `U-Boot`, `Verified Boot`, `FIT Image`, `Device Tree (DTB)`, `RSA-2048`, `SHA-256`, `Chain of Trust`, `QEMU AArch64`

---

## 1. Prerequisites

```bash
# Example for Ubuntu/Debian (adjust package names for your distro)
sudo apt update && sudo apt install -y \
  qemu-system-arm gcc-aarch64-linux-gnu u-boot-tools \
  bison flex libssl-dev device-tree-compiler bc \
  git make python3
```

---

## 2. Repository Structure

* `.gitignore` — Excludes build artifacts, cloned U-Boot tree, images, and private signing keys (`keys/`, `*.key`, `*.crt`, `*.pem`).
* `src/fit-image.its` — FIT Image Tree Source bundling Kernel (`Image.gz`), DTB (`virt-kernel.dtb`), and Initramfs (`initramfs.cpio.gz`) with `signature-1` (`sha256,rsa2048`, `sign-images = "fdt", "kernel", "ramdisk"`).
* `src/fit-image-unsigned.its` — Unsigned FIT image source used for Negative Test 2C.
* `src/build_uboot.sh` — Builds U-Boot (`v2025.01`, `qemu_arm64_defconfig`) with `CONFIG_FIT`, `CONFIG_FIT_SIGNATURE`, `CONFIG_RSA`, `CONFIG_SHA256` enabled, `CONFIG_LEGACY_IMAGE_FORMAT` disabled, and `CONFIG_SYS_BOOTM_LEN=0x4000000`.
* `src/build_payload.sh` — Prepares the Ubuntu 24.04 ARM64 Linux kernel (`6.8.0-31-generic`), minimal `busybox-static` initramfs, and dumps the QEMU DTB with `-bios build/u-boot.bin` (prevents `pl061@9030000` mismatch).
* `src/sign_and_boot.sh` — Generates an RSA-2048 test keypair (`keys/`), embeds the public key (`required = "conf"`) into `virt-verified.dtb`, signs the FIT image, creates a FAT32 disk image, and boots QEMU.
* `src/tamper_test.sh` — Automated test runner (Python + `pexpect`) executing Check 0, Positive Boot, and 3 negative tamper tests (1-bit kernel flip, 1-bit RSA signature flip, unsigned FIT).
* `verification.log` — Captured QEMU AArch64 output (`5/5 PASS`).

---

## 3. Workflow Overview

1. Shallow-clone U-Boot (`--depth 1`) and configure `qemu_arm64_defconfig` with `CONFIG_FIT`, `CONFIG_FIT_SIGNATURE`, and `CONFIG_RSA`.
2. Dump the Device Tree from QEMU (`qemu-system-aarch64 -M virt,dumpdtb=virt.dtb ...`) to inspect its structure and embed the verification public key.
3. Generate an RSA-2048 keypair (`openssl genrsa`) inside `keys/` (gitignored).
4. Prepare the AArch64 kernel image and minimal BusyBox initramfs, then generate a signed FIT image using `mkimage -f fit-image.its -K virt.dtb -k keys -r fitImage`.
5. Boot QEMU with U-Boot (`-bios u-boot.bin -dtb virt.dtb`) and load `fitImage`.
6. Execute the **Positive Test** (successful boot) and **Negative Tamper Tests** (tampered kernel, tampered signature, unsigned FIT — U-Boot rejects all three and refuses to boot).

---

## 4. Done Criteria

- [x] Boot custom U-Boot (`v2025.01`) on QEMU AArch64 (`virt`)
- [x] Boot signed FIT image (`Linux 6.8.0-31-generic` + DTB + BusyBox initramfs) verified with RSA-2048/SHA-256 (`sha256,rsa2048:dev+ OK`, `[LAB01] VERIFIED BOOT SUCCESSFUL`)
- [x] All 3 negative tamper tests (1-bit kernel flip, 1-bit RSA signature flip, unsigned FIT) blocked by U-Boot (`ERROR -2: can't get kernel image!`) and recorded in `verification.log`
- [x] `.gitignore` excludes build artifacts and private keys (committed lab size `92K`)
- [x] Marked `[x]` in root `README.md`

---

## 5. Verification Results (2026-12-19, Cloud VM 4 vCPU / 8 GB RAM, Ubuntu 24.04 LTS)

| Test | Result | Key Evidence (`verification.log`) |
| :--- | :---: | :--- |
| Check 0 — Control FDT `/signature/key-dev` | **PASS** | `required = "conf"`, `algo = "sha256,rsa2048"` at `$fdtcontroladdr` |
| Test 1 — Positive Verified Boot (`fitImage`) | **PASS** | `sha256,rsa2048:dev+ OK` (kernel/ramdisk/fdt), `[LAB01] VERIFIED BOOT SUCCESSFUL` |
| Test 2A — 1-bit Kernel Payload Flip | **PASS (REJECTED)** | `sha256 error! Bad hash value for 'hash-1' hash node in 'kernel-1' image node` |
| Test 2B — 1-bit RSA-2048 Signature Flip | **PASS (REJECTED)** | `sha256,rsa2048:dev- error! Failed to verify required signature 'key-dev'` |
| Test 2C — Unsigned FIT Image | **PASS (REJECTED)** | `No 'signature' subnode found ... Failed to verify required signature 'key-dev'` |

> **Engineering Note (QEMU 8.2 `-M virt`):** Dump `virt-kernel.dtb` with `-bios build/u-boot.bin` so the DTB matches the hardware exposed in firmware mode. Without `-bios`, QEMU emits `pl061@9030000` / `gpio-keys` nodes that do not exist when booting via U-Boot, causing a kernel abort in `amba_read_periphid()`. When U-Boot uses `CONFIG_OF_BOARD=y`, always pass `-dtb build/virt-verified.dtb`.
