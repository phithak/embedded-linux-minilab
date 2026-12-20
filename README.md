# Embedded Linux & Firmware Security Mini-Lab

A hands-on, **100% QEMU-reproducible** engineering portfolio covering the full embedded security stack — from **Verified Boot** and **Linux Kernel Drivers** through **hardened Buildroot/Yocto Linux images** to **authenticated Zephyr RTOS firmware on ARM Cortex-M3**.

**Author:** Phithak Thaenkaew (`dev@phithak.com`)  
**License:** [MIT](LICENSE)

---

## Verified Lab Portfolio & Results

Every lab is built from scratch, verified end-to-end inside **QEMU** (no physical hardware required), and ships with reproducible build/test scripts plus captured runtime logs (`verification.log`).

| Status | Lab | Focus & Technologies | Verified Metrics & Security Evidence | Docs & Logs |
| :---: | :--- | :--- | :--- | :--- |
| `[x]` | **Lab 01** | **U-Boot Verified Boot (QEMU AArch64)**<br>`U-Boot 2025.01`, `FIT Image`, `DTB`, `RSA-2048`, `SHA-256` | Signed FIT boots Linux 6.8 cleanly; **3/3 negative tamper tests rejected** (1-bit kernel flip, 1-bit RSA signature flip, unsigned FIT) | [README](lab01-uboot-qemu-secure-boot/README.md) · [verification.log](lab01-uboot-qemu-secure-boot/verification.log) |
| `[x]` | **Lab 02** | **Linux Kernel Character Device Driver**<br>`LKM`, `/dev/iot_sec_sensor`, `ioctl`, `sysfs`, `mutex`, `ARM64` | Passed **native x86_64 (Linux 7.0)** and **ARM64 QEMU (Linux 6.12 + `CONFIG_LOCKDEP`)**; concurrent stress **2000/2000**, `0` lockdep issues; `checkpatch.pl`: **0 errors** | [README](lab02-linux-kernel-device-driver/README.md) · [verification.log](lab02-linux-kernel-device-driver/verification.log) |
| `[x]` | **Lab 03** | **Buildroot Custom Hardened BSP**<br>`Buildroot 2026.02`, `BR2_EXTERNAL`, `Mbed TLS 3.6.5`, `Read-Only RootFS` | **7.7 MB** read-only rootfs, **13 MB RAM** at runtime; `iot-telemetryd` compiled with **Full RELRO + BIND_NOW + PIE + NX**, runs as non-root `iotsec`, hardened `sysctl`, AES-256-GCM pos + 2 neg tamper tests passed | [README](lab03-buildroot-custom-iot-image/README.md) · [verification.log](lab03-buildroot-custom-iot-image/verification.log) |
| `[x]` | **Lab 04** | **Yocto Project Custom Meta-Layer**<br>`Scarthgap 5.0.22 LTS`, `BitBake`, `.bb`/`.bbappend`, `systemd`, `SPDX SBOM` | **5,416/5,416 tasks** succeeded (`qemuarm64`, `linux-yocto 6.6.162`); **`systemd-analyze security`: `2.1 OK :-)`**; 9 kernel hardening flags verified in `/proc/config.gz`; Mbed TLS 3.6.8 AEAD self-test passed | [README](lab04-yocto-custom-meta-layer/README.md) · [verification.log](lab04-yocto-custom-meta-layer/verification.log) |
| `[x]` | **Lab 05** | **Zephyr RTOS Secure IoT Telemetry**<br>`Zephyr v4.1.0`, `ARM Cortex-M3`, `k_msgq`, `Watchdog`, `AES-256-GCM` | Built 224/224 targets (**FLASH 33 KB / 0.79%**, **RAM 39 KB / 0.93%**); multi-threaded producer/crypto IPC, watchdog (`0 faults`), **9/9 tests passed** incl. 4 negative tests (ciphertext, tag, AAD flips & replay rejection) | [README](lab05-zephyr-rtos-iot-security/README.md) · [verification.log](lab05-zephyr-rtos-iot-security/verification.log) |

---

## Repository Layout

```text
embedded-linux-minilab/
├── LICENSE
├── README.md
├── .gitignore
├── lab01-uboot-qemu-secure-boot/
│   ├── README.md
│   ├── src/
│   │   ├── build_payload.sh
│   │   ├── build_uboot.sh
│   │   ├── fit-image.its
│   │   ├── fit-image-unsigned.its
│   │   ├── sign_and_boot.sh
│   │   └── tamper_test.sh
│   └── verification.log
├── lab02-linux-kernel-device-driver/
│   ├── README.md
│   ├── src/
│   │   ├── Makefile
│   │   ├── iot_sec_ioctl.h
│   │   ├── iot_sec_sensor.c
│   │   ├── test_sensor.c
│   │   ├── run_qemu_arm64.sh
│   │   └── verify_all.sh
│   └── verification.log
├── lab03-buildroot-custom-iot-image/
│   ├── README.md
│   ├── external/                       # BR2_EXTERNAL tree (IOT_SEC_BR2)
│   ├── scripts/build_and_verify.sh
│   └── verification.log
├── lab04-yocto-custom-meta-layer/
│   ├── README.md
│   ├── meta-iot-sec/                   # Yocto Scarthgap LTS layer (recipes + kernel fragment)
│   ├── scripts/build_and_verify.sh
│   └── verification.log
└── lab05-zephyr-rtos-iot-security/
    ├── README.md
    ├── app/                            # Zephyr C application (CMakeLists.txt, prj.conf, src/)
    ├── scripts/build_and_verify.sh
    └── verification.log
```

---

## Architecture & Security Highlights

* **Chain of Trust (Lab 01):** RSA-2048/SHA-256 public key embedded in U-Boot control FDT enforces FIT signature verification before handing off to Linux.
* **Safe Kernel/User Boundary (Lab 02):** Dynamic chardev, mutex-protected shared state, strict `ioctl`/`sysfs` input validation (`ENOTTY`/`EINVAL`), verified under `CONFIG_LOCKDEP`.
* **Defense-in-Depth Embedded Linux (Labs 03–04):** Read-only rootfs (Buildroot), non-root `iotsec` daemon, ELF hardening (`RELRO`, `BIND_NOW`, `PIE`, `NX`), `systemd` sandboxing (`2.1 OK`), kernel hardening (`HARDENED_USERCOPY`, `FORTIFY_SOURCE`, `STRICT_KERNEL_RWX`, `SLAB_FREELIST_HARDENED`, `INIT_ON_ALLOC_DEFAULT_ON`, `SECURITY_YAMA`), and SPDX SBOM generation.
* **Constrained MCU Security (Lab 05):** Deterministic RTOS IPC (`k_msgq`), thread heartbeat supervision, authenticated encryption (`AES-256-GCM` with AAD), and monotonic sequence replay protection.

---

## Reproducibility Notes

* **Labs 01, 02, 03, 05** can be built and verified on a modest Linux VM (`4 vCPU`, `8 GB RAM`, `40–60 GB` disk, Ubuntu 24.04/26.04 LTS).
* **Lab 04 (Yocto Scarthgap LTS)** requires **`80–120 GB` free disk** and **`16–32 GB` RAM (or swap)** with `INHERIT += "rm_work"` enabled.
* All build artifacts, downloaded tarballs, SDKs, `sstate-cache`, and temporary signing keys are excluded via `.gitignore`.
* See each lab's individual `README.md` for step-by-step instructions, scripts, and detailed verification summaries.

---

## License

This project is licensed under the [MIT License](LICENSE).
