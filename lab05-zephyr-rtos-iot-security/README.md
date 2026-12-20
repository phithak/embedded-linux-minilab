# Lab 05 — Zephyr RTOS Secure IoT Telemetry (QEMU ARM Cortex-M3)

**Objective:** Build a multi-threaded **Zephyr RTOS** application targeting **ARM Cortex-M3** (QEMU `mps2/an385`) using `k_msgq`, timer-based watchdog supervision, and **Mbed TLS AES-256-GCM** for authenticated encryption of IoT sensor telemetry.  
**Estimated Disk Usage:** ~1–2 GB *(minimal `arm-zephyr-eabi` SDK toolchain only)*  
**Key Technologies:** `Zephyr RTOS`, `ARM Cortex-M3`, `west`, `Multi-threading`, `k_msgq`, `Watchdog`, `Mbed TLS`, `AES-256-GCM`

---

## 1. Prerequisites (Minimal Footprint)

```bash
sudo apt update && sudo apt install -y \
  qemu-system-arm gperf ccache dfu-util python3-venv python3-dev

# Create an isolated Python virtual environment for west
python3 -m venv ~/zephyrproject/.venv
source ~/zephyrproject/.venv/bin/activate
pip install west

# Install only the arm-zephyr-eabi toolchain from the minimal Zephyr SDK
# to avoid downloading unused architecture toolchains (pass -t arm-zephyr-eabi)
```

---

## 2. Repository Structure

```text
.
├── .gitignore
├── app/
│   ├── CMakeLists.txt      # Zephyr build (-Wall -Wextra -Werror)
│   ├── prj.conf            # CONFIG_MBEDTLS, AES-256-GCM, console, reboot, assert
│   └── src/
│       ├── crypto_util.h   # AES-256-GCM AEAD wrapper header
│       ├── crypto_util.c   # Mbed TLS encrypt / decrypt+verify implementation
│       └── main.c          # producer -> k_msgq -> crypto/tx + WDT k_timer + 4 neg tests
├── scripts/
│   └── build_and_verify.sh # Minimal Zephyr v4.1.0 + SDK 0.17.0 (arm-zephyr-eabi) + QEMU
└── verification.log        # Captured QEMU mps2-an385 log (pass=9 fail=0)
```

---

## 3. Workflow Overview

1. Initialize `zephyrproject` with `west init` and run `west update --narrow` (fetching only required modules such as `cmsis` and `mbedtls` to keep disk usage minimal).
2. Implement `app/`:
   * **Thread 1 (Sensor Producer):** Generates simulated sensor payloads with a monotonic sequence counter for replay protection and pushes them into `k_msgq`.
   * **Thread 2 (Crypto & TX):** Consumes from `k_msgq`, encrypts and authenticates payloads using **AES-256-GCM** (Mbed TLS), logs frames over console, and runs verify/tamper checks.
   * **Timer (Health/Watchdog Supervisor):** Monitors heartbeats from both worker threads via `k_timer`.
3. Build and run on QEMU:
   ```bash
   west build -b mps2/an385 app
   west build -t run
   ```
4. Execute negative tests (1-bit flips in ciphertext, authentication tag, and AAD header, plus replay injection) and confirm all return authentication/replay errors.
5. Capture QEMU console output to `verification.log`.

---

## 4. Done Criteria

- [x] `west build -b mps2/an385 app` compiles cleanly with `-Wall -Wextra -Werror` (`FLASH: 33140 B`, `RAM: 39032 B`)
- [x] QEMU `mps2-an385` verifies multi-threading (`k_msgq`), watchdog supervision (`wdt_checks=2 wdt_faults=0`), and AES-256-GCM round-trip across all 5 frames
- [x] All 4 negative tamper & replay tests (1-bit ciphertext flip, 1-bit auth-tag flip, 1-bit AAD header flip, replay `seq=5`) are detected and rejected (`rc=-18` = `MBEDTLS_ERR_GCM_AUTH_FAILED`)
- [x] Results recorded in `verification.log` and marked `[x]` in root `README.md`

---

## 5. Verification Results (2026-12-19, Cloud VM 4 vCPU / 8 GB RAM, Ubuntu 26.04 LTS)

| Test | Result | Key Evidence (`verification.log`) |
| :--- | :---: | :--- |
| Build (`west build -b mps2/an385`) | **PASS** | Zephyr `v4.1.0`, SDK `0.17.0` (`arm-zephyr-eabi`), `FLASH: 33140 B (0.79%)`, `RAM: 39032 B (0.93%)` |
| Positive Flow (`seq=1..5`) | **PASS** | Producer → `k_msgq` → Crypto/TX thread, 5/5 AES-256-GCM round-trip verified |
| Watchdog Supervisor (`k_timer`) | **PASS** | `wdt_checks=2 wdt_faults=0` (`delta=2` heartbeats per interval) |
| NEG 1 — 1-bit Ciphertext Flip | **PASS (REJECTED)** | `rc=-18 (expected -18)` (`MBEDTLS_ERR_GCM_AUTH_FAILED`) |
| NEG 2 — 1-bit Auth-Tag Flip | **PASS (REJECTED)** | `rc=-18 (expected -18)` (`MBEDTLS_ERR_GCM_AUTH_FAILED`) |
| NEG 3 — 1-bit AAD Header Flip | **PASS (REJECTED)** | `rc=-18 (expected -18)` (`MBEDTLS_ERR_GCM_AUTH_FAILED`) |
| NEG 4 — Replay Attack (`seq=5`) | **PASS (REJECTED)** | `replay seq=5 last_rx_seq=5 rejected=1` |
| Overall | **PASS** | `SUMMARY: pass=9 fail=0 wdt_checks=2 wdt_faults=0` |
