# Lab 02 — Linux Kernel Module & Character Device Driver

**Objective:** Develop an **out-of-tree Linux Kernel Module (LKM)** and **Character Device Driver (`/dev/iot_sec_sensor`)** in C featuring `ioctl`, `sysfs` attributes, and `mutex` synchronization, paired with a multi-threaded userspace test suite and **ARM64 cross-compilation**.  
**Estimated Disk Usage:** ~2–3 GB  
**Key Technologies:** `Linux Kernel Module (LKM)`, `Character Device Driver`, `ioctl`, `sysfs`, `Mutex Synchronization`, `ARM64 Cross-Compilation`, `CONFIG_LOCKDEP`

---

## 1. Prerequisites

```bash
# For native testing and ARM64 cross-compilation in QEMU
sudo apt update && sudo apt install -y \
  linux-headers-$(uname -r) gcc-aarch64-linux-gnu qemu-system-arm
```

---

## 2. Repository Structure

* `.gitignore` — Excludes build artifacts, `.ko`/`.o`, cloned kernel trees, and compiled binaries.
* `src/iot_sec_ioctl.h` — Shared `ioctl` command definitions (`_IOR`, `_IOW`, `_IO`, and bounds constants) between kernel and userspace.
* `src/iot_sec_sensor.c` — Character device driver emulating a security sensor:
  * Registers `/dev/iot_sec_sensor` (dynamic `alloc_chrdev_region`, `cdev`, `class_create` with version guard `>= 6.4`, `device_create_with_groups`).
  * Supports `read()`, `write()`, and `unlocked_ioctl()` with strict validation (`-EINVAL`, `-ENOTTY`, `-EFAULT`).
  * Exposes `sysfs` attributes under `/sys/class/iot_sec/iot_sec_sensor/` (`sample_count`, `tamper_alert`, `rate_limit`, `threshold`) using `sysfs_emit()`.
  * Protects shared state with `mutex_lock_interruptible()` and clean `goto` error-handling paths.
* `src/Makefile` — Supports both native builds (`all`/`module`/`user`) and ARM64 cross-compilation (`arm64-module`/`user-arm64`).
* `src/test_sensor.c` — Userspace verification suite (5 test groups including multi-threaded stress test: 8 writers × 250 = 2,000 concurrent writes + 2 concurrent readers).
* `src/run_qemu_arm64.sh` — Builds a minimal ARM64 Linux `v6.12` kernel (`CONFIG_LOCKDEP=y`), cross-compiles `iot_sec_sensor.ko`, and runs tests in `qemu-system-aarch64`.
* `src/verify_all.sh` — Runs Part A (Native x86_64), Part B (ARM64 QEMU + LOCKDEP), and Part C (`checkpatch.pl`).
* `verification.log` — Captured results from both Native Ubuntu 26.04 (`7.0.0-30-generic`) and ARM64 QEMU (`6.12.0` + `LOCKDEP`).

---

## 3. Workflow Overview

1. Implement the driver (`iot_sec_sensor.c`), shared header (`iot_sec_ioctl.h`), and `Makefile`.
2. Build and verify inside an isolated VM/QEMU environment (recommended over loading experimental modules on a workstation kernel).
3. Run multi-threaded `read`/`write`/`ioctl` stress tests and inspect `dmesg` for warnings, memory leaks, or LOCKDEP splats.
4. Cross-compile with `ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-` for reuse in embedded images such as Lab 03 (Buildroot).
5. Run `checkpatch.pl` to validate Linux kernel coding style.

---

## 4. Done Criteria

- [x] Clean `insmod` and `rmmod` with zero warnings, errors, or LOCKDEP splats in `dmesg`
- [x] Userspace test suite (`test_sensor`) passes `read/write`, `ioctl`, `sysfs`, negative bounds (`ENOTTY`/`EINVAL`), and concurrent stress test (`sample_count=2000`, `0 failures`)
- [x] Cross-compiled ARM64 `.ko` (GCC `15.2.0`) passes in QEMU AArch64 (`10.2.1`, Linux `6.12.0`, `CONFIG_LOCKDEP=y`)
- [x] `checkpatch.pl` reports `0 errors, 2 warnings` (both from the `LINUX_VERSION_CODE >= KERNEL_VERSION(6, 4, 0)` compatibility guard)
- [x] Results recorded in `verification.log` and marked `[x]` in root `README.md`

---

## 5. Verification Results (2026-12-19, Cloud VM 4 vCPU / 8 GB RAM, Ubuntu 26.04 LTS)

| Part | Target | Result | Key Evidence (`verification.log`) |
| :--- | :--- | :---: | :--- |
| **Part A** | Native x86_64 (`Ubuntu 26.04 LTS`, Linux `7.0.0-30-generic`) | **PASS** | `ALL TESTS PASSED (0 failures)`, `sample_count=2000 (expected=2000)`, clean `insmod`/`rmmod` |
| **Part B** | ARM64 Cross-Compile + `qemu-system-aarch64` (`Linux 6.12.0` + `LOCKDEP`) | **PASS** | `[LAB02-ARM64] ALL QEMU TESTS PASSED`, `insmod rc=0`, `test_sensor rc=0`, `rmmod rc=0`, ZERO LOCKDEP warnings |
| **Part C** | `checkpatch.pl --no-tree --terse` | **PASS** | `total: 0 errors, 2 warnings, 409 lines checked` |
