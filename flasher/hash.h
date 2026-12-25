#pragma once

#include <stdbool.h>
#include <stdint.h>

#define HASH_MD5_LENGTH 16
#define HASH_SHA256_LENGTH 32

void hash_md5(const uint8_t *data, uint32_t length, uint8_t hash[HASH_MD5_LENGTH]);
void hash_sha256(const uint8_t *data, uint32_t length, uint8_t hash[HASH_SHA256_LENGTH]);
