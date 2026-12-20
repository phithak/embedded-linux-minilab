/* SPDX-License-Identifier: Apache-2.0 */
/*
 * crypto_util.c - Mbed TLS AES-256-GCM AEAD wrapper for Zephyr RTOS
 */

#include "crypto_util.h"

#include <mbedtls/gcm.h>

int iot_crypto_encrypt_gcm(const uint8_t key[IOT_AES256_KEY_LEN],
			   const uint8_t nonce[IOT_GCM_NONCE_LEN],
			   const uint8_t *aad, size_t aad_len,
			   const uint8_t *plaintext, size_t len,
			   uint8_t *ciphertext,
			   uint8_t tag[IOT_GCM_TAG_LEN])
{
	mbedtls_gcm_context ctx;
	int ret;

	mbedtls_gcm_init(&ctx);

	ret = mbedtls_gcm_setkey(&ctx, MBEDTLS_CIPHER_ID_AES, key,
				 IOT_AES256_KEY_LEN * 8);
	if (ret != 0) {
		goto out;
	}

	ret = mbedtls_gcm_crypt_and_tag(&ctx, MBEDTLS_GCM_ENCRYPT,
					len, nonce, IOT_GCM_NONCE_LEN,
					aad, aad_len,
					plaintext, ciphertext,
					IOT_GCM_TAG_LEN, tag);

out:
	mbedtls_gcm_free(&ctx);
	return ret;
}

int iot_crypto_decrypt_verify_gcm(const uint8_t key[IOT_AES256_KEY_LEN],
				  const uint8_t nonce[IOT_GCM_NONCE_LEN],
				  const uint8_t *aad, size_t aad_len,
				  const uint8_t *ciphertext, size_t len,
				  const uint8_t tag[IOT_GCM_TAG_LEN],
				  uint8_t *plaintext)
{
	mbedtls_gcm_context ctx;
	int ret;

	mbedtls_gcm_init(&ctx);

	ret = mbedtls_gcm_setkey(&ctx, MBEDTLS_CIPHER_ID_AES, key,
				 IOT_AES256_KEY_LEN * 8);
	if (ret != 0) {
		goto out;
	}

	ret = mbedtls_gcm_auth_decrypt(&ctx, len,
				       nonce, IOT_GCM_NONCE_LEN,
				       aad, aad_len,
				       tag, IOT_GCM_TAG_LEN,
				       ciphertext, plaintext);

out:
	mbedtls_gcm_free(&ctx);
	return ret;
}
