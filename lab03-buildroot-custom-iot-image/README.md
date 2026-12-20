# Lab 03 — Buildroot Custom Embedded Linux BSP (`BR2_EXTERNAL`)

**Objective:** Build a minimal, hardened **Embedded Linux** image (**read-only RootFS**) with **Buildroot (`BR2_EXTERNAL`)** for **QEMU AArch64**, packaging a custom **C / Mbed TLS AES-256-GCM telemetry daemon**.  
**Estimated Disk Usage:** ~4–6 GB  
**Key Technologies:** `Buildroot`, `BR2_EXTERNAL`, `BSP Customization`, `Hardened RootFS`, `Read-Only RootFS`, `Mbed TLS`, `Embedded Linux`

---

## 1. Prerequisites

```bash
sudo apt update && sudo apt install -y \
  build-essential bc cpio unzip rsync file wget qemu-system-arm
```

---

## 2. Repository Structure

```text
.
├── .gitignore
├── external/                          # BR2_EXTERNAL (name: IOT_SEC_BR2)
│   ├── external.desc
│   ├── external.mk
│   ├── Config.in
│   ├── configs/
│   │   └── qemu_aarch64_iot_sec_defconfig
│   ├── package/
│   │   └── iot-telemetry/             # Custom C daemon + Mbed TLS 3.6.5 AES-256-GCM
│   │       ├── Config.in
│   │       ├── iot-telemetry.mk
│   │       └── src/
│   │           ├── Makefile
│   │           └── iot_telemetryd.c
│   └── board/iot-sec/
│       ├── users_table.txt            # non-root service user 'iotsec'
│       ├── post-build.sh              # /etc/iot-sec-release + permissions
│       └── rootfs-overlay/etc/
│           ├── fstab                  # ro / + tmpfs (/tmp, /run, /var/log, /var/tmp)
│           ├── sysctl.d/99-iot-sec-hardening.conf
│           └── init.d/{S15hardening,S90iot-telemetry}
├── scripts/
│   └── build_and_verify.sh            # Clone Buildroot 2026.02, build, QEMU verify
└── verification.log                   # Captured verification log (6/6 PASS)
```

*(Only `BR2_EXTERNAL`, scripts, and `verification.log` are committed — `build/`, `buildroot/`, and `output/` are gitignored.)*

---

## 3. Workflow Overview

1. Shallow-clone Buildroot `2026.02` (`--depth 1`) outside the `external/` tree.
2. Create the `BR2_EXTERNAL` layout based on `qemu_aarch64_virt_defconfig`.
3. Implement the `iot-telemetry` package in C linked against `BR2_PACKAGE_MBEDTLS` (`AES-256-GCM`).
4. Harden the root filesystem:
   * Strip unnecessary packages for a minimal footprint.
   * Configure a read-only RootFS with `tmpfs` mounts for `/tmp`, `/run`, `/var/log`, and `/var/tmp`.
   * Apply `sysctl` hardening rules and run the daemon as non-root user `iotsec`.
   * Optional: bundle the ARM64 `.ko` kernel driver from **Lab 02** into the image.
5. Boot with `qemu-system-aarch64`, verify `iot-telemetryd` runtime behavior and tamper detection, and measure image/RAM footprint.

---

## 4. Done Criteria

- [x] Reproducible build via Buildroot `2026.02` + `BR2_EXTERNAL` (`qemu_aarch64_iot_sec_defconfig`) using the Bootlin external AArch64 toolchain
- [x] Boot QEMU AArch64 (Linux `6.19.5`) with `iot-telemetryd` running as non-root user **`iotsec` (`uid=100`)** using **Mbed TLS `3.6.5` AES-256-GCM**
- [x] Record image/RAM footprint and security checks (Read-only RootFS, `RELRO/BIND_NOW/PIE/NX`, `sysctl`, positive + 2 negative GCM tamper tests) in `verification.log` (`6/6 PASS`)
- [x] Marked `[x]` in root `README.md`

---

## 5. Verification Results (2026-12-19, Cloud VM 8 vCPU / 8 GB RAM, Ubuntu 26.04 LTS)

* **Build Footprint:** Kernel `Image` **`13 MB`** | Target RootFS **`8.0 MB`** (ext4 used **`7.7 MB`**) | RAM used **`14 MiB`**
* **Binary Hardening (`iot-telemetryd`):** `GNU_RELRO`, `BIND_NOW`, `PIE`, `GNU_STACK RW` (NX), dynamically linked to `libmbedcrypto.so.16`
* **Runtime Checks (`6/6 PASS`):**

  | Check | Result | Evidence |
  | :--- | :---: | :--- |
  | Read-Only RootFS (`/etc` write blocked) | **PASS** | `/dev/root on / type ext4 (ro,relatime)`, `Read-only file system` |
  | `tmpfs` `/tmp` writable | **PASS** | `TMP_RW_OK` |
  | Non-root daemon (`iotsec`) | **PASS** | `uid=100(iotsec) gid=101(iotsec)` |
  | Live AES-256-GCM frames logged | **PASS** | `verified=1`, `Mbed TLS 3.6.5` |
  | `--self-test` (pos + 2 neg tamper) | **PASS** | `rc=-18` (`MBEDTLS_ERR_GCM_AUTH_FAILED`) |
  | Hardening `sysctl` active | **PASS** | `kptr_restrict=2`, `dmesg_restrict=1`, `randomize_va_space=2`, `protected_symlinks=1`, `protected_hardlinks=1` |
