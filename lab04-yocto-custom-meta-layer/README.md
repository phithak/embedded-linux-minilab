# Lab 04 — Yocto Project (Scarthgap LTS) Custom Meta-Layer

**Objective:** Design and build a custom **Yocto Project (Scarthgap 5.0 LTS)** meta-layer (`meta-iot-sec`) with BitBake recipes (`.bb`/`.bbappend`), a kernel hardening config fragment, and a sandboxed `systemd` image targeting **`qemuarm64`**.  
**Key Technologies:** `Yocto Project (Scarthgap LTS)`, `BitBake`, `Custom Meta-Layer`, `.bb / .bbappend`, `systemd Hardening`, `qemuarm64`

> [!NOTE]
> **Build Resource Requirements:**  
> Full Yocto `bitbake` builds require **`≥ 100–120 GB`** of free disk space and **`16–32 GB` RAM** (with swap recommended on 16 GB hosts to avoid OOM kills). Authoring and inspecting the `meta-iot-sec/` layer metadata alone requires **`< 100 MB`**.

---

## 1. Two-Mode Workflow

* **Mode A — Lightweight Authoring (< 100 MB):**
  * Create and edit the `meta-iot-sec/` meta-layer (`layer.conf`, `.bb` recipes, `.bbappend`, kernel fragment `.cfg`, hardened `systemd` unit, and image recipe).
  * Validate shell, C, and metadata syntax with lightweight local checks.
* **Mode B — Full `bitbake` Build (Linux Build Host / Cloud VM):**
  * Recommended: Ubuntu 24.04 LTS, `≥ 120 GB` free disk, `8–16 vCPU`, and `16–32 GB RAM` (add an 8 GB swapfile on 16 GB hosts).
  * Add these settings to `conf/local.conf` to reduce peak disk usage and tune build parallelism:
    ```bitbake
    INHERIT += "rm_work"
    BB_NUMBER_THREADS = "8"
    PARALLEL_MAKE = "-j 8"
    ```
    *(Scale thread counts to match the build host vCPU count.)*

---

## 2. Repository Structure

```text
.
├── .gitignore
├── meta-iot-sec/
│   ├── COPYING.MIT
│   ├── README.md                              # Dependencies, maintainer, and patch notes
│   ├── conf/
│   │   └── layer.conf                         # core, openembedded-layer, networking-layer (scarthgap)
│   ├── recipes-apps/iot-telemetry/
│   │   ├── iot-telemetry_1.0.bb               # DEPENDS="mbedtls", inherit systemd useradd
│   │   └── files/
│   │       ├── iot_telemetryd.c               # C/Mbed TLS AES-256-GCM daemon + --self-test
│   │       └── iot-telemetry.service          # Sandboxed systemd unit (2.1 OK exposure!)
│   ├── recipes-kernel/linux/
│   │   ├── linux-yocto_%.bbappend             # Gated on DISTRO_FEATURES="iot-sec-hardening"
│   │   └── files/
│   │       └── iot-hardening.cfg              # 9 kernel hardening flags verified in /proc/config.gz
│   └── recipes-core/images/
│       └── core-image-iot-sec.bb              # core-image-minimal + iot-telemetry + systemd-analyze
├── scripts/
│   └── build_and_verify.sh                    # Clone poky/meta-oe, check-layer, bitbake, QEMU audit
└── verification.log                           # Captured build & audit log (5,416/5,416 tasks, 6/6 PASS)
```

---

## 3. Workflow Overview

1. **(Mode A)** Author `meta-iot-sec/` including `README.md` documenting layer dependencies (`core`, `openembedded-layer`, `networking-layer` from `meta-openembedded` for `mbedtls`).
2. **(Mode B)** Clone `poky` (branch `scarthgap`) and `meta-openembedded` (branch `scarthgap`).
3. Run `source oe-init-build-env`, add the layer via `bitbake-layers add-layer`, and validate with `yocto-check-layer`.
4. Run `bitbake core-image-iot-sec` (with `INHERIT += "rm_work"`) and boot via `runqemu qemuarm64 nographic`.
5. Capture boot output, `systemctl status iot-telemetry`, and `systemd-analyze security iot-telemetry` into `verification.log`.

---

## 4. Done Criteria

- [x] Complete `meta-iot-sec/` layer with `layer.conf`, `COPYING.MIT`, `README.md`, `.bb`, `.bbappend`, `.cfg`, and hardened `systemd` unit
- [x] Verified via `bitbake-layers show-layers` and `yocto-check-layer` (`layerseries_compat`, `parse`, `show_environment`, `world`, `world_inherit_class` **OK**; `test_readme` Maintainer fixed)
- [x] Built `core-image-iot-sec` (`5,416/5,416 tasks`, **0 errors**) and booted `qemuarm64` (including `440K` SPDX SBOM)
- [x] Recorded `systemd-analyze security` (**`2.1 OK :-)`**) and `/proc/config.gz` hardening flags in `verification.log`; marked `[x]` in root `README.md`

---

## 5. Verification Results (2026-12-19, Cloud VM 16 vCPU / 32 GB RAM, Ubuntu 24.04.4 LTS)

* **Build Footprint:** `core-image-iot-sec-qemuarm64.rootfs.ext4` (`124M`, compressed `.tar.bz2` `25M`) | Kernel `linux-yocto 6.6.162` (`23M`) | SPDX SBOM (`440K`) | Disk: `downloads` `11G`, `sstate-cache` `4.1G`, `tmp` `12G`
* **Runtime & Security Audit (`6/6 PASS`):**

  | Check | Result | Evidence |
  | :--- | :---: | :--- |
  | `iot-telemetry.service` active under `systemd` | **PASS** | `active (running)` |
  | Non-root user (`iotsec`) | **PASS** | `uid=995(iotsec) gid=993(iotsec)` |
  | Live AES-256-GCM frames | **PASS** | `verified=1`, **`Mbed TLS 3.6.8`** |
  | `--self-test` (pos + 2 neg tamper) | **PASS** | `rc=-18` (`MBEDTLS_ERR_GCM_AUTH_FAILED`) |
  | `systemd-analyze security` | **PASS** | **`Overall exposure level: 2.1 OK :-)`** |
  | Kernel hardening fragment (`/proc/config.gz`) | **PASS** | `HARDENED_USERCOPY=y`, `FORTIFY_SOURCE=y`, `STRICT_KERNEL_RWX=y`, `STRICT_MODULE_RWX=y`, `SLAB_FREELIST_HARDENED=y`, `SLAB_FREELIST_RANDOM=y`, `INIT_ON_ALLOC_DEFAULT_ON=y`, `SYN_COOKIES=y`, `SECURITY_YAMA=y` |

> **Note on `yocto-check-layer`:** `test_layerseries_compat`, `test_parse`, `test_show_environment`, `test_world`, and `test_world_inherit_class` all passed. `test_readme` initially failed for missing `Maintainer` (fixed in `meta-iot-sec/README.md`). `test_signatures` flagged `linux-yocto_%.bbappend` appending `SRC_URI` conditionally on `DISTRO_FEATURES{iot-sec-hardening}` — expected behavior when a software layer ships an opt-in kernel hardening fragment (to achieve 100% strict Yocto Project Compatible status, isolate `.bbappend` into a separate distro/BSP layer).
