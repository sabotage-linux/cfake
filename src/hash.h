#ifndef CFAKE_HASH_H
#define CFAKE_HASH_H
#include <stddef.h>

/* One-shot digests. algo is lower case: md5, sha1, sha224, sha256,
   sha384, sha512. out must hold at least 64 bytes. */
void cfake_hash(const char *algo, const unsigned char *data, size_t len,
                unsigned char *out, size_t *out_len);
void cfake_md5(const unsigned char *data, size_t len, unsigned char out[16]);
#endif
