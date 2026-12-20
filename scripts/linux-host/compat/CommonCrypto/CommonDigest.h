// Linux shim: CommonCrypto digests on top of OpenSSL (host tests only).
#pragma once
#include <openssl/sha.h>
#include <openssl/md5.h>
#include <stdint.h>
typedef uint32_t CC_LONG;
#define CC_SHA256_DIGEST_LENGTH SHA256_DIGEST_LENGTH
#define CC_SHA1_DIGEST_LENGTH SHA_DIGEST_LENGTH
#define CC_MD5_DIGEST_LENGTH MD5_DIGEST_LENGTH
static inline unsigned char *CC_SHA256(const void *d, CC_LONG n, unsigned char *md) { return SHA256((const unsigned char *)d, n, md); }
static inline unsigned char *CC_SHA1(const void *d, CC_LONG n, unsigned char *md) { return SHA1((const unsigned char *)d, n, md); }
