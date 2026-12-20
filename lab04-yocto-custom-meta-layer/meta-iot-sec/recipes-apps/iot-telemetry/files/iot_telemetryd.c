/* SPDX-License-Identifier: Apache-2.0 */
/*
 * iot_telemetryd.c - Minimal C/Mbed TLS AES-256-GCM telemetry daemon for
 * Yocto Project (Scarthgap LTS) meta-iot-sec (Lab 04).
 *
 * Modes:
 *   --self-test                  Run positive + 2 negative GCM tamper tests
 *   --interval <sec> --log <p>   Run as daemon logging authenticated frames
 */

#include <errno.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include <mbedtls/gcm.h>
#include <mbedtls/version.h>

#define KEY_LEN		32
#define NONCE_LEN	12
#define TAG_LEN		16
#define MAX_PAYLOAD	192

static volatile sig_atomic_t g_running = 1;

/* Demo-only static AES-256 key (production must provision per-device via TEE/TPM) */
static const uint8_t g_key[KEY_LEN] = {
	0x60, 0x3d, 0xeb, 0x10, 0x15, 0xca, 0x71, 0xbe,
	0x2b, 0x73, 0xae, 0xf0, 0x85, 0x7d, 0x77, 0x81,
	0x1f, 0x35, 0x2c, 0x07, 0x3b, 0x61, 0x08, 0xd7,
	0x2d, 0x98, 0x10, 0xa3, 0x09, 0x14, 0xdf, 0xf4,
};

static void handle_signal(int sig)
{
	(void)sig;
	g_running = 0;
}

static void build_nonce(uint8_t nonce[NONCE_LEN], uint32_t device_id, uint32_t seq)
{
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

static int gcm_encrypt(const uint8_t nonce[NONCE_LEN],
		       const uint8_t *aad, size_t aad_len,
		       const uint8_t *pt, size_t len,
		       uint8_t *ct, uint8_t tag[TAG_LEN])
{
	mbedtls_gcm_context ctx;
	int ret;

	mbedtls_gcm_init(&ctx);
	ret = mbedtls_gcm_setkey(&ctx, MBEDTLS_CIPHER_ID_AES, g_key, KEY_LEN * 8);
	if (ret == 0) {
		ret = mbedtls_gcm_crypt_and_tag(&ctx, MBEDTLS_GCM_ENCRYPT, len,
						nonce, NONCE_LEN,
						aad, aad_len,
						pt, ct, TAG_LEN, tag);
	}
	mbedtls_gcm_free(&ctx);
	return ret;
}

static int gcm_decrypt_verify(const uint8_t nonce[NONCE_LEN],
			      const uint8_t *aad, size_t aad_len,
			      const uint8_t *ct, size_t len,
			      const uint8_t tag[TAG_LEN], uint8_t *pt)
{
	mbedtls_gcm_context ctx;
	int ret;

	mbedtls_gcm_init(&ctx);
	ret = mbedtls_gcm_setkey(&ctx, MBEDTLS_CIPHER_ID_AES, g_key, KEY_LEN * 8);
	if (ret == 0) {
		ret = mbedtls_gcm_auth_decrypt(&ctx, len, nonce, NONCE_LEN,
					       aad, aad_len, tag, TAG_LEN,
					       ct, pt);
	}
	mbedtls_gcm_free(&ctx);
	return ret;
}

static void hex_encode(const uint8_t *src, size_t len, char *dst)
{
	static const char hex[] = "0123456789abcdef";

	for (size_t i = 0; i < len; i++) {
		dst[i * 2] = hex[(src[i] >> 4) & 0x0f];
		dst[i * 2 + 1] = hex[src[i] & 0x0f];
	}
	dst[len * 2] = '\0';
}

static int read_first_token(const char *path, char *buf, size_t buflen)
{
	FILE *fp = fopen(path, "r");

	if (!fp) {
		snprintf(buf, buflen, "0.00");
		return -1;
	}
	if (fscanf(fp, "%63s", buf) != 1) {
		snprintf(buf, buflen, "0.00");
	}
	fclose(fp);
	return 0;
}

static int run_self_test(void)
{
	char ver[32] = {0};
	const char *msg = "{\"dev\":\"iot-sec-yocto\",\"seq\":1,\"status\":\"ok\"}";
	const char *aad = "IOT-SEC-YOCTO-V1";
	size_t len = strlen(msg);
	uint8_t nonce[NONCE_LEN];
	uint8_t ct[MAX_PAYLOAD], bad_ct[MAX_PAYLOAD], pt[MAX_PAYLOAD];
	uint8_t tag[TAG_LEN], bad_tag[TAG_LEN];
	int rc, fail = 0;

	mbedtls_version_get_string_full(ver);
	printf("=== iot-telemetryd self-test (%s) ===\n", ver);

	build_nonce(nonce, 0x594F4354U, 1);

	rc = gcm_encrypt(nonce, (const uint8_t *)aad, strlen(aad),
			 (const uint8_t *)msg, len, ct, tag);
	if (rc == 0) {
		printf("[PASS] AES-256-GCM encrypt (%zu bytes)\n", len);
	} else {
		printf("[FAIL] AES-256-GCM encrypt rc=%d\n", rc);
		return 1;
	}

	rc = gcm_decrypt_verify(nonce, (const uint8_t *)aad, strlen(aad),
				ct, len, tag, pt);
	if (rc == 0 && memcmp(pt, msg, len) == 0) {
		printf("[PASS] AES-256-GCM positive decrypt & tag verify\n");
	} else {
		printf("[FAIL] positive decrypt rc=%d\n", rc);
		fail++;
	}

	memcpy(bad_ct, ct, len);
	bad_ct[len / 2] ^= 0x01U;
	rc = gcm_decrypt_verify(nonce, (const uint8_t *)aad, strlen(aad),
				bad_ct, len, tag, pt);
	if (rc == MBEDTLS_ERR_GCM_AUTH_FAILED) {
		printf("[PASS] NEG 1: 1-bit ciphertext tamper rejected (rc=%d)\n", rc);
	} else {
		printf("[FAIL] NEG 1: expected %d got %d\n", MBEDTLS_ERR_GCM_AUTH_FAILED, rc);
		fail++;
	}

	memcpy(bad_tag, tag, TAG_LEN);
	bad_tag[0] ^= 0x80U;
	rc = gcm_decrypt_verify(nonce, (const uint8_t *)aad, strlen(aad),
				ct, len, bad_tag, pt);
	if (rc == MBEDTLS_ERR_GCM_AUTH_FAILED) {
		printf("[PASS] NEG 2: 1-bit auth-tag tamper rejected (rc=%d)\n", rc);
	} else {
		printf("[FAIL] NEG 2: expected %d got %d\n", MBEDTLS_ERR_GCM_AUTH_FAILED, rc);
		fail++;
	}

	printf("self-test result: %s\n", fail == 0 ? "ALL PASSED" : "FAILED");
	return fail == 0 ? 0 : 1;
}

int main(int argc, char **argv)
{
	const char *log_path = "/var/log/iot-telemetry/telemetry.log";
	int interval = 2;
	uint32_t seq = 0;
	char ver[32] = {0};
	FILE *logfp;

	for (int i = 1; i < argc; i++) {
		if (strcmp(argv[i], "--self-test") == 0) {
			return run_self_test();
		} else if (strcmp(argv[i], "--interval") == 0 && i + 1 < argc) {
			interval = atoi(argv[++i]);
			if (interval < 1) {
				interval = 1;
			}
		} else if (strcmp(argv[i], "--log") == 0 && i + 1 < argc) {
			log_path = argv[++i];
		}
	}

	signal(SIGTERM, handle_signal);
	signal(SIGINT, handle_signal);

	logfp = fopen(log_path, "a");
	if (!logfp) {
		fprintf(stderr, "iot-telemetryd: cannot open %s: %s\n",
			log_path, strerror(errno));
		return 1;
	}

	mbedtls_version_get_string_full(ver);
	fprintf(logfp, "iot-telemetryd started (uid=%u euid=%u %s)\n",
		(unsigned int)getuid(), (unsigned int)geteuid(), ver);
	fflush(logfp);

	while (g_running) {
		char uptime[64], loadavg[64], payload[MAX_PAYLOAD], aad[48];
		char tag_hex[TAG_LEN * 2 + 1], ct_hex[33];
		uint8_t nonce[NONCE_LEN], ct[MAX_PAYLOAD], dec[MAX_PAYLOAD], tag[TAG_LEN];
		size_t plen;
		int rc;

		seq++;
		read_first_token("/proc/uptime", uptime, sizeof(uptime));
		read_first_token("/proc/loadavg", loadavg, sizeof(loadavg));

		plen = (size_t)snprintf(payload, sizeof(payload),
					"{\"seq\":%u,\"uptime\":%s,\"load1\":%s,\"uid\":%u}",
					seq, uptime, loadavg, (unsigned int)getuid());
		snprintf(aad, sizeof(aad), "IOT-SEC-YOCTO:%u", seq);
		build_nonce(nonce, 0x594F4354U, seq);

		rc = gcm_encrypt(nonce, (const uint8_t *)aad, strlen(aad),
				 (const uint8_t *)payload, plen, ct, tag);
		if (rc == 0) {
			rc = gcm_decrypt_verify(nonce, (const uint8_t *)aad, strlen(aad),
						ct, plen, tag, dec);
		}
		if (rc == 0 && memcmp(payload, dec, plen) == 0) {
			hex_encode(ct, plen < 16 ? plen : 16, ct_hex);
			hex_encode(tag, TAG_LEN, tag_hex);
			fprintf(logfp, "seq=%u uptime=%s load1=%s verified=1 ct_head=%s tag=%s\n",
				seq, uptime, loadavg, ct_hex, tag_hex);
		} else {
			fprintf(logfp, "seq=%u ERROR gcm rc=%d\n", seq, rc);
		}
		fflush(logfp);

		for (int s = 0; s < interval && g_running; s++) {
			sleep(1);
		}
	}

	fprintf(logfp, "iot-telemetryd stopped cleanly (frames=%u)\n", seq);
	fclose(logfp);
	return 0;
}
