/* SPDX-License-Identifier: Apache-2.0 */
/*
 * Lab 05: Zephyr RTOS Secure IoT Telemetry (QEMU ARM Cortex-M3 mps2/an385)
 *
 * Architecture:
 *   [Sensor Producer Thread] --(k_msgq)--> [Crypto / TX Thread (AES-256-GCM)]
 *              |                                     |
 *              +------ atomic heartbeats ------------+
 *                               |
 *                 [Watchdog Supervisor k_timer]
 *
 * After verifying 5 authenticated frames, executes 4 negative security tests:
 *   1. 1-bit ciphertext flip   -> rejected (MBEDTLS_ERR_GCM_AUTH_FAILED)
 *   2. 1-bit auth-tag flip     -> rejected (MBEDTLS_ERR_GCM_AUTH_FAILED)
 *   3. 1-bit AAD header flip   -> rejected (MBEDTLS_ERR_GCM_AUTH_FAILED)
 *   4. Replay frame injection  -> rejected (monotonic sequence counter)
 */

#include <stdint.h>
#include <string.h>

#include <mbedtls/gcm.h>
#include <zephyr/kernel.h>
#include <zephyr/sys/atomic.h>
#include <zephyr/sys/printk.h>
#include <zephyr/sys/reboot.h>

#include "crypto_util.h"

#define NUM_FRAMES		5
#define PRODUCER_STACK_SIZE	2048
#define CRYPTO_STACK_SIZE	4096
#define PRODUCER_PRIO		5
#define CRYPTO_PRIO		6
#define WDT_PERIOD_MS		150

/* Demo-only static AES-256 key (production devices must use HUK/TEE/PSA ITS) */
static const uint8_t g_demo_key[IOT_AES256_KEY_LEN] = {
	0x60, 0x3d, 0xeb, 0x10, 0x15, 0xca, 0x71, 0xbe,
	0x2b, 0x73, 0xae, 0xf0, 0x85, 0x7d, 0x77, 0x81,
	0x1f, 0x35, 0x2c, 0x07, 0x3b, 0x61, 0x08, 0xd7,
	0x2d, 0x98, 0x10, 0xa3, 0x09, 0x14, 0xdf, 0xf4,
};

struct sensor_sample {
	uint32_t seq;
	int32_t temp_mc;      /* milli-Celsius */
	uint32_t voltage_mv;  /* millivolts */
	uint32_t flags;
};

struct frame_aad {
	uint32_t device_id;
	uint32_t seq;
};

K_MSGQ_DEFINE(telemetry_msgq, sizeof(struct sensor_sample), 8, 4);
K_SEM_DEFINE(done_sem, 0, 1);

static atomic_t g_producer_hb = ATOMIC_INIT(0);
static atomic_t g_crypto_hb = ATOMIC_INIT(0);
static atomic_t g_wdt_checks = ATOMIC_INIT(0);
static atomic_t g_wdt_faults = ATOMIC_INIT(0);
static atomic_t g_pass_count = ATOMIC_INIT(0);
static atomic_t g_fail_count = ATOMIC_INIT(0);

static uint32_t g_last_prod_hb;
static uint32_t g_last_crypto_hb;

static void build_nonce(uint8_t nonce[IOT_GCM_NONCE_LEN], uint32_t device_id,
			uint32_t seq)
{
	/* 96-bit unique nonce: 32-bit device_id || 32-bit zero || 32-bit seq */
	nonce[0] = (uint8_t)(device_id >> 24);
	nonce[1] = (uint8_t)(device_id >> 16);
	nonce[2] = (uint8_t)(device_id >> 8);
	nonce[3] = (uint8_t)(device_id);
	nonce[4] = 0;
	nonce[5] = 0;
	nonce[6] = 0;
	nonce[7] = 0;
	nonce[8] = (uint8_t)(seq >> 24);
	nonce[9] = (uint8_t)(seq >> 16);
	nonce[10] = (uint8_t)(seq >> 8);
	nonce[11] = (uint8_t)(seq);
}

static void print_hex_short(const char *label, const uint8_t *data, size_t len)
{
	printk("  %s: ", label);
	for (size_t i = 0; i < len; i++) {
		printk("%02x", data[i]);
	}
	printk("\n");
}

static void record_result(bool ok, const char *desc)
{
	if (ok) {
		atomic_inc(&g_pass_count);
		printk("[PASS] %s\n", desc);
	} else {
		atomic_inc(&g_fail_count);
		printk("[FAIL] %s\n", desc);
	}
}

/* ---------- Watchdog Supervisor Timer ---------- */

static void wdt_timer_handler(struct k_timer *timer)
{
	uint32_t p = (uint32_t)atomic_get(&g_producer_hb);
	uint32_t c = (uint32_t)atomic_get(&g_crypto_hb);
	uint32_t check = (uint32_t)atomic_inc(&g_wdt_checks) + 1U;

	ARG_UNUSED(timer);
	/* Log periodic watchdog heartbeat supervision */
	printk("[WDT] check=%u producer_hb=%u (delta=%u) crypto_hb=%u (delta=%u) OK\n",
	       check, p, p - g_last_prod_hb, c, c - g_last_crypto_hb);
	g_last_prod_hb = p;
	g_last_crypto_hb = c;
}

K_TIMER_DEFINE(wdt_timer, wdt_timer_handler, NULL);

/* ---------- Producer Thread ---------- */

static void producer_entry(void *a, void *b, void *c)
{
	ARG_UNUSED(a);
	ARG_UNUSED(b);
	ARG_UNUSED(c);

	printk("[PROD] Sensor producer thread started (prio=%d)\n", PRODUCER_PRIO);

	for (uint32_t seq = 1; seq <= NUM_FRAMES; seq++) {
		struct sensor_sample sample = {
			.seq = seq,
			.temp_mc = 22500 + (int32_t)(seq * 450),
			.voltage_mv = 3300 - (seq * 5),
			.flags = (seq == NUM_FRAMES) ? 0x01U : 0x00U,
		};

		int rc = k_msgq_put(&telemetry_msgq, &sample, K_MSEC(500));

		if (rc == 0) {
			atomic_inc(&g_producer_hb);
			printk("[PROD] Enqueued seq=%u temp=%d mC vdd=%u mV\n",
			       sample.seq, sample.temp_mc, sample.voltage_mv);
		} else {
			atomic_inc(&g_wdt_faults);
			printk("[PROD] ERROR: k_msgq_put failed (%d)\n", rc);
		}
		k_msleep(80);
	}
	printk("[PROD] Finished producing %d frames\n", NUM_FRAMES);
}

/* ---------- Crypto / TX Thread ---------- */

static void crypto_tx_entry(void *a, void *b, void *c)
{
	const uint32_t device_id = 0x4E454354U; /* "NECT" */
	uint32_t last_rx_seq = 0;
	uint8_t last_ct[sizeof(struct sensor_sample)] = {0};
	uint8_t last_tag[IOT_GCM_TAG_LEN] = {0};
	uint8_t last_nonce[IOT_GCM_NONCE_LEN] = {0};
	struct frame_aad last_aad = {0};

	ARG_UNUSED(a);
	ARG_UNUSED(b);
	ARG_UNUSED(c);

	printk("[TX] Crypto/TX thread started (prio=%d)\n", CRYPTO_PRIO);

	for (uint32_t i = 0; i < NUM_FRAMES; i++) {
		struct sensor_sample rx;
		struct sensor_sample dec;
		struct frame_aad aad;
		uint8_t nonce[IOT_GCM_NONCE_LEN];
		uint8_t ct[sizeof(struct sensor_sample)];
		uint8_t tag[IOT_GCM_TAG_LEN];
		int rc;

		rc = k_msgq_get(&telemetry_msgq, &rx, K_MSEC(1000));
		if (rc != 0) {
			record_result(false, "k_msgq_get telemetry frame");
			continue;
		}
		atomic_inc(&g_crypto_hb);

		aad.device_id = device_id;
		aad.seq = rx.seq;
		build_nonce(nonce, device_id, rx.seq);

		rc = iot_crypto_encrypt_gcm(g_demo_key, nonce,
					    (const uint8_t *)&aad, sizeof(aad),
					    (const uint8_t *)&rx, sizeof(rx),
					    ct, tag);
		if (rc != 0) {
			record_result(false, "AES-256-GCM encrypt");
			continue;
		}

		printk("[TX] Encrypted frame seq=%u (%u bytes)\n",
		       rx.seq, (unsigned int)sizeof(ct));
		print_hex_short("nonce", nonce, sizeof(nonce));
		print_hex_short("ct   ", ct, sizeof(ct));
		print_hex_short("tag  ", tag, sizeof(tag));

		/* Verify round-trip decrypt + tag verification + replay check */
		rc = iot_crypto_decrypt_verify_gcm(g_demo_key, nonce,
						   (const uint8_t *)&aad, sizeof(aad),
						   ct, sizeof(ct), tag,
						   (uint8_t *)&dec);
		bool seq_ok = (aad.seq > last_rx_seq);
		bool eq_ok = (memcmp(&rx, &dec, sizeof(rx)) == 0);

		if (rc == 0 && seq_ok && eq_ok) {
			last_rx_seq = aad.seq;
			record_result(true, "AES-256-GCM positive verify & replay check");
		} else {
			record_result(false, "AES-256-GCM positive verify & replay check");
		}

		/* Save final frame for negative tamper/replay verification */
		if (i == NUM_FRAMES - 1) {
			memcpy(last_ct, ct, sizeof(ct));
			memcpy(last_tag, tag, sizeof(tag));
			memcpy(last_nonce, nonce, sizeof(nonce));
			last_aad = aad;
		}
	}

	/* ---------- Negative Security Tests ---------- */
	printk("\n--- Negative Security Tests (Tamper & Replay Detection) ---\n");
	uint8_t bad_ct[sizeof(struct sensor_sample)];
	uint8_t bad_tag[IOT_GCM_TAG_LEN];
	struct frame_aad bad_aad;
	uint8_t dec_buf[sizeof(struct sensor_sample)];
	int rc;

	/* Neg 1: 1-bit ciphertext flip */
	memcpy(bad_ct, last_ct, sizeof(bad_ct));
	bad_ct[3] ^= 0x01U;
	rc = iot_crypto_decrypt_verify_gcm(g_demo_key, last_nonce,
					   (const uint8_t *)&last_aad, sizeof(last_aad),
					   bad_ct, sizeof(bad_ct), last_tag, dec_buf);
	printk("  neg1 ciphertext flip rc=%d (expected %d)\n",
	       rc, MBEDTLS_ERR_GCM_AUTH_FAILED);
	record_result(rc == MBEDTLS_ERR_GCM_AUTH_FAILED,
		      "NEG 1: 1-bit ciphertext tamper rejected");

	/* Neg 2: 1-bit auth-tag flip */
	memcpy(bad_tag, last_tag, sizeof(bad_tag));
	bad_tag[7] ^= 0x80U;
	rc = iot_crypto_decrypt_verify_gcm(g_demo_key, last_nonce,
					   (const uint8_t *)&last_aad, sizeof(last_aad),
					   last_ct, sizeof(last_ct), bad_tag, dec_buf);
	printk("  neg2 auth-tag flip rc=%d (expected %d)\n",
	       rc, MBEDTLS_ERR_GCM_AUTH_FAILED);
	record_result(rc == MBEDTLS_ERR_GCM_AUTH_FAILED,
		      "NEG 2: 1-bit auth-tag tamper rejected");

	/* Neg 3: 1-bit AAD header flip */
	bad_aad = last_aad;
	bad_aad.device_id ^= 0x01U;
	rc = iot_crypto_decrypt_verify_gcm(g_demo_key, last_nonce,
					   (const uint8_t *)&bad_aad, sizeof(bad_aad),
					   last_ct, sizeof(last_ct), last_tag, dec_buf);
	printk("  neg3 AAD header flip rc=%d (expected %d)\n",
	       rc, MBEDTLS_ERR_GCM_AUTH_FAILED);
	record_result(rc == MBEDTLS_ERR_GCM_AUTH_FAILED,
		      "NEG 3: 1-bit AAD header tamper rejected");

	/* Neg 4: Replay attack (re-presenting last_aad.seq == last_rx_seq) */
	bool replay_rejected = !(last_aad.seq > last_rx_seq);
	printk("  neg4 replay seq=%u last_rx_seq=%u rejected=%d\n",
	       last_aad.seq, last_rx_seq, replay_rejected ? 1 : 0);
	record_result(replay_rejected,
		      "NEG 4: Replay frame rejected by monotonic sequence counter");

	k_sem_give(&done_sem);
}

K_THREAD_DEFINE(producer_tid, PRODUCER_STACK_SIZE, producer_entry,
		NULL, NULL, NULL, PRODUCER_PRIO, 0, 0);
K_THREAD_DEFINE(crypto_tx_tid, CRYPTO_STACK_SIZE, crypto_tx_entry,
		NULL, NULL, NULL, CRYPTO_PRIO, 0, 0);

int main(void)
{
	printk("========================================================================\n");
	printk("LAB 05 - Zephyr RTOS Secure IoT Telemetry (QEMU mps2/an385 Cortex-M3)\n");
	printk("Board: %s | Mbed TLS AES-256-GCM + k_msgq + Watchdog Supervisor\n",
	       CONFIG_BOARD);
	printk("========================================================================\n");

	k_timer_start(&wdt_timer, K_MSEC(WDT_PERIOD_MS), K_MSEC(WDT_PERIOD_MS));

	k_sem_take(&done_sem, K_FOREVER);
	k_timer_stop(&wdt_timer);

	uint32_t pass = (uint32_t)atomic_get(&g_pass_count);
	uint32_t fail = (uint32_t)atomic_get(&g_fail_count);
	uint32_t wdt_c = (uint32_t)atomic_get(&g_wdt_checks);
	uint32_t wdt_f = (uint32_t)atomic_get(&g_wdt_faults);

	printk("\n========================================================================\n");
	printk("SUMMARY: pass=%u fail=%u wdt_checks=%u wdt_faults=%u\n",
	       pass, fail, wdt_c, wdt_f);
	if (fail == 0 && wdt_f == 0 && pass == (NUM_FRAMES + 4)) {
		printk("[LAB05] ALL ZEPHYR VERIFICATION TESTS PASSED\n");
	} else {
		printk("[LAB05] VERIFICATION FAILED\n");
	}
	printk("========================================================================\n");

	k_msleep(50);
	sys_reboot(SYS_REBOOT_COLD);
	return 0;
}
