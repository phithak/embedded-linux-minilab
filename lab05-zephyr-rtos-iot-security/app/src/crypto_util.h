/* SPDX-License-Identifier: Apache-2.0 */
/*
 * crypto_util.h - Mbed TLS AES-256-GCM AEAD wrapper for Zephyr RTOS
 */
#ifndef CRYPTO_UTIL_H
#define CRYPTO_UTIL_H

#include <stddef.h>
#include <stdint.h>

#define IOT_AES256_KEY_LEN	32
#define IOT_GCM_NONCE_LEN	12
#define IOT_GCM_TAG_LEN		16

/**
 * Encrypt plaintext and generate a 128-bit GCM authentication tag.
 *
 * @return 0 on success, negative Mbed TLS error code on failure.
 */
int iot_crypto_encrypt_gcm(const uint8_t key[IOT_AES256_KEY_LEN],
			   const uint8_t nonce[IOT_GCM_NONCE_LEN],
			   const uint8_t *aad, size_t aad_len,
			   const uint8_t *plaintext, size_t len,
			   uint8_t *ciphertext,
			   uint8_t tag[IOT_GCM_TAG_LEN]);

/**
 * Verify the 128-bit GCM authentication tag and decrypt ciphertext.
 *
 * @return 0 if authentic, MBEDTLS_ERR_GCM_AUTH_FAILED (-0x0012) if tampered,
 *         or other negative Mbed TLS error code on failure.
 */
int iot_crypto_decrypt_verify_gcm(const uint8_t key[IOT_AES256_KEY_LEN],
				  const uint8_t nonce[IOT_GCM_NONCE_LEN],
				  const uint8_t *aad, size_t aad_len,
				  const uint8_t *ciphertext, size_t len,
				  const uint8_t tag[IOT_GCM_TAG_LEN],
				  uint8_t *plaintext);

#endif /* CRYPTO_UTIL_H */
