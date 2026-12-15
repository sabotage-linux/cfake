#include "hash.h"
#include <stdint.h>
#include <string.h>

/* MD5 (RFC 1321), SHA-1 (FIPS 180-1), SHA-2 family (FIPS 180-4):
   SHA-224/256, SHA-384/512. Written for cfake: no external crypto
   dependency, no subprocess. All length inputs are in bytes. */

static uint32_t rol32(uint32_t x, unsigned n) { return (x << n) | (x >> (32 - n)); }
static uint64_t rol64(uint64_t x, unsigned n) { return (x << n) | (x >> (64 - n)); }
static uint32_t ror32(uint32_t x, unsigned n) { return (x >> n) | (x << (32 - n)); }
static uint64_t ror64(uint64_t x, unsigned n) { return (x >> n) | (x << (64 - n)); }

static uint32_t ld32be(const unsigned char *p) {
  return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}
static uint64_t ld64be(const unsigned char *p) {
  return ((uint64_t)ld32be(p) << 32) | (uint64_t)ld32be(p + 4);
}
static void st32be(unsigned char *p, uint32_t v) {
  p[0] = (unsigned char)(v >> 24); p[1] = (unsigned char)(v >> 16);
  p[2] = (unsigned char)(v >> 8); p[3] = (unsigned char)v;
}
static void st64be(unsigned char *p, uint64_t v) {
  st32be(p, (uint32_t)(v >> 32)); st32be(p + 4, (uint32_t)v);
}
static uint32_t ld32le(const unsigned char *p) {
  return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}
static void st32le(unsigned char *p, uint32_t v) {
  p[0] = (unsigned char)v; p[1] = (unsigned char)(v >> 8);
  p[2] = (unsigned char)(v >> 16); p[3] = (unsigned char)(v >> 24);
}

/* ---------------- MD5 ---------------- */
static const uint32_t md5_K[64] = {
  0xd76aa478,0xe8c7b756,0x242070db,0xc1bdceee,0xf57c0faf,0x4787c62a,0xa8304613,0xfd469501,
  0x698098d8,0x8b44f7af,0xffff5bb1,0x895cd7be,0x6b901122,0xfd987193,0xa679438e,0x49b40821,
  0xf61e2562,0xc040b340,0x265e5a51,0xe9b6c7aa,0xd62f105d,0x02441453,0xd8a1e681,0xe7d3fbc8,
  0x21e1cde6,0xc33707d6,0xf4d50d87,0x455a14ed,0xa9e3e905,0xfcefa3f8,0x676f02d9,0x8d2a4c8a,
  0xfffa3942,0x8771f681,0x6d9d6122,0xfde5380c,0xa4beea44,0x4bdecfa9,0xf6bb4b60,0xbebfbc70,
  0x289b7ec6,0xeaa127fa,0xd4ef3085,0x04881d05,0xd9d4d039,0xe6db99e5,0x1fa27cf8,0xc4ac5665,
  0xf4292244,0x432aff97,0xab9423a7,0xfc93a039,0x655b59c3,0x8f0ccc92,0xffeff47d,0x85845dd1,
  0x6fa87e4f,0xfe2ce6e0,0xa3014314,0x4e0811a1,0xf7537e82,0xbd3af235,0x2ad7d2bb,0xeb86d391
};
static const unsigned md5_s[64] = {
  7,12,17,22,7,12,17,22,7,12,17,22,7,12,17,22,
  5,9,14,20,5,9,14,20,5,9,14,20,5,9,14,20,
  4,11,16,23,4,11,16,23,4,11,16,23,4,11,16,23,
  6,10,15,21,6,10,15,21,6,10,15,21,6,10,15,21
};
static void md5_block(uint32_t st[4], const unsigned char *p) {
  uint32_t m[16], a = st[0], b = st[1], c = st[2], d = st[3];
  int i;
  for (i = 0; i < 16; i++) m[i] = ld32le(p + 4 * i);
  for (i = 0; i < 64; i++) {
    uint32_t f; int g;
    if (i < 16) { f = (b & c) | (~b & d); g = i; }
    else if (i < 32) { f = (d & b) | (~d & c); g = (5 * i + 1) & 15; }
    else if (i < 48) { f = b ^ c ^ d; g = (3 * i + 5) & 15; }
    else { f = c ^ (b | ~d); g = (7 * i) & 15; }
    { uint32_t t = d; d = c; c = b;
      b += rol32(a + f + md5_K[i] + m[g], md5_s[i]); a = t; }
  }
  st[0] += a; st[1] += b; st[2] += c; st[3] += d;
}
void cfake_md5(const unsigned char *data, size_t len, unsigned char out[16]) {
  uint32_t st[4] = {0x67452301u, 0xefcdab89u, 0x98badcfeu, 0x10325476u};
  unsigned char tail[128];
  size_t full = len & ~(size_t)63;
  size_t rem = len - full, i;
  for (i = 0; i < full; i += 64) md5_block(st, data + i);
  memcpy(tail, data + full, rem);
  tail[rem++] = 0x80;
  if (rem > 56) { memset(tail + rem, 0, 64 - rem); md5_block(st, tail); rem = 0; }
  memset(tail + rem, 0, 56 - rem);
  st32le(tail + 56, (uint32_t)(len << 3));
  st32le(tail + 60, (uint32_t)(len >> 29));
  md5_block(st, tail);
  for (i = 0; i < 4; i++) st32le(out + 4 * i, st[i]);
}

/* ---------------- SHA-1 ---------------- */
static void sha1_block(uint32_t st[5], const unsigned char *p) {
  uint32_t w[80], a, b, c, d, e, f, k;
  int i;
  for (i = 0; i < 16; i++) w[i] = ld32be(p + 4 * i);
  for (i = 16; i < 80; i++) w[i] = rol32(w[i-3] ^ w[i-8] ^ w[i-14] ^ w[i-16], 1);
  a = st[0]; b = st[1]; c = st[2]; d = st[3]; e = st[4];
  for (i = 0; i < 80; i++) {
    if (i < 20) { f = (b & c) | (~b & d); k = 0x5a827999u; }
    else if (i < 40) { f = b ^ c ^ d; k = 0x6ed9eba1u; }
    else if (i < 60) { f = (b & c) | (b & d) | (c & d); k = 0x8f1bbcdcu; }
    else { f = b ^ c ^ d; k = 0xca62c1d6u; }
    { uint32_t t = rol32(a, 5) + f + e + k + w[i]; e = d; d = c; c = rol32(b, 30); b = a; a = t; }
  }
  st[0] += a; st[1] += b; st[2] += c; st[3] += d; st[4] += e;
}
static void sha1_final(const unsigned char *data, size_t len, unsigned char out[20]) {
  uint32_t st[5] = {0x67452301u, 0xefcdab89u, 0x98badcfeu, 0x10325476u, 0xc3d2e1f0u};
  unsigned char tail[128];
  size_t full = len & ~(size_t)63, rem = len - full, i;
  for (i = 0; i < full; i += 64) sha1_block(st, data + i);
  memcpy(tail, data + full, rem);
  tail[rem++] = 0x80;
  if (rem > 56) { memset(tail + rem, 0, 64 - rem); sha1_block(st, tail); rem = 0; }
  memset(tail + rem, 0, 56 - rem);
  st64be(tail + 56, (uint64_t)len << 3);
  sha1_block(st, tail);
  for (i = 0; i < 5; i++) st32be(out + 4 * i, st[i]);
}

/* ---------------- SHA-2 ---------------- */
static const uint32_t sha256_K[64] = {
  0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
  0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
  0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
  0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
  0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
  0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
  0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
  0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2
};
static void sha256_block(uint32_t st[8], const unsigned char *p) {
  uint32_t w[64], a, b, c, d, e, f, g, h;
  int i;
  for (i = 0; i < 16; i++) w[i] = ld32be(p + 4 * i);
  for (i = 16; i < 64; i++) {
    uint32_t s0 = ror32(w[i-15],7) ^ ror32(w[i-15],18) ^ (w[i-15] >> 3);
    uint32_t s1 = ror32(w[i-2],17) ^ ror32(w[i-2],19) ^ (w[i-2] >> 10);
    w[i] = w[i-16] + s0 + w[i-7] + s1;
  }
  a=st[0]; b=st[1]; c=st[2]; d=st[3]; e=st[4]; f=st[5]; g=st[6]; h=st[7];
  for (i = 0; i < 64; i++) {
    uint32_t S1 = ror32(e,6) ^ ror32(e,11) ^ ror32(e,25);
    uint32_t ch = (e & f) ^ (~e & g);
    uint32_t t1 = h + S1 + ch + sha256_K[i] + w[i];
    uint32_t S0 = ror32(a,2) ^ ror32(a,13) ^ ror32(a,22);
    uint32_t mj = (a & b) ^ (a & c) ^ (b & c);
    uint32_t t2 = S0 + mj;
    h=g; g=f; f=e; e=d+t1; d=c; c=b; b=a; a=t1+t2;
  }
  st[0]+=a; st[1]+=b; st[2]+=c; st[3]+=d; st[4]+=e; st[5]+=f; st[6]+=g; st[7]+=h;
}
static const uint64_t sha512_K[80] = {
  0x428a2f98d728ae22ULL,0x7137449123ef65cdULL,0xb5c0fbcfec4d3b2fULL,0xe9b5dba58189dbbcULL,
  0x3956c25bf348b538ULL,0x59f111f1b605d019ULL,0x923f82a4af194f9bULL,0xab1c5ed5da6d8118ULL,
  0xd807aa98a3030242ULL,0x12835b0145706fbeULL,0x243185be4ee4b28cULL,0x550c7dc3d5ffb4e2ULL,
  0x72be5d74f27b896fULL,0x80deb1fe3b1696b1ULL,0x9bdc06a725c71235ULL,0xc19bf174cf692694ULL,
  0xe49b69c19ef14ad2ULL,0xefbe4786384f25e3ULL,0x0fc19dc68b8cd5b5ULL,0x240ca1cc77ac9c65ULL,
  0x2de92c6f592b0275ULL,0x4a7484aa6ea6e483ULL,0x5cb0a9dcbd41fbd4ULL,0x76f988da831153b5ULL,
  0x983e5152ee66dfabULL,0xa831c66d2db43210ULL,0xb00327c898fb213fULL,0xbf597fc7beef0ee4ULL,
  0xc6e00bf33da88fc2ULL,0xd5a79147930aa725ULL,0x06ca6351e003826fULL,0x142929670a0e6e70ULL,
  0x27b70a8546d22ffcULL,0x2e1b21385c26c926ULL,0x4d2c6dfc5ac42aedULL,0x53380d139d95b3dfULL,
  0x650a73548baf63deULL,0x766a0abb3c77b2a8ULL,0x81c2c92e47edaee6ULL,0x92722c851482353bULL,
  0xa2bfe8a14cf10364ULL,0xa81a664bbc423001ULL,0xc24b8b70d0f89791ULL,0xc76c51a30654be30ULL,
  0xd192e819d6ef5218ULL,0xd69906245565a910ULL,0xf40e35855771202aULL,0x106aa07032bbd1b8ULL,
  0x19a4c116b8d2d0c8ULL,0x1e376c085141ab53ULL,0x2748774cdf8eeb99ULL,0x34b0bcb5e19b48a8ULL,
  0x391c0cb3c5c95a63ULL,0x4ed8aa4ae3418acbULL,0x5b9cca4f7763e373ULL,0x682e6ff3d6b2b8a3ULL,
  0x748f82ee5defb2fcULL,0x78a5636f43172f60ULL,0x84c87814a1f0ab72ULL,0x8cc702081a6439ecULL,
  0x90befffa23631e28ULL,0xa4506cebde82bde9ULL,0xbef9a3f7b2c67915ULL,0xc67178f2e372532bULL,
  0xca273eceea26619cULL,0xd186b8c721c0c207ULL,0xeada7dd6cde0eb1eULL,0xf57d4f7fee6ed178ULL,
  0x06f067aa72176fbaULL,0x0a637dc5a2c898a6ULL,0x113f9804bef90daeULL,0x1b710b35131c471bULL,
  0x28db77f523047d84ULL,0x32caab7b40c72493ULL,0x3c9ebe0a15c9bebcULL,0x431d67c49c100d4cULL,
  0x4cc5d4becb3e42b6ULL,0x597f299cfc657e2aULL,0x5fcb6fab3ad6faecULL,0x6c44198c4a475817ULL
};
static void sha512_block(uint64_t st[8], const unsigned char *p) {
  uint64_t w[80], a, b, c, d, e, f, g, h;
  int i;
  for (i = 0; i < 16; i++) w[i] = ld64be(p + 8 * i);
  for (i = 16; i < 80; i++) {
    uint64_t s0 = ror64(w[i-15],1) ^ ror64(w[i-15],8) ^ (w[i-15] >> 7);
    uint64_t s1 = ror64(w[i-2],19) ^ ror64(w[i-2],61) ^ (w[i-2] >> 6);
    w[i] = w[i-16] + s0 + w[i-7] + s1;
  }
  a=st[0]; b=st[1]; c=st[2]; d=st[3]; e=st[4]; f=st[5]; g=st[6]; h=st[7];
  for (i = 0; i < 80; i++) {
    uint64_t S1 = ror64(e,14) ^ ror64(e,18) ^ ror64(e,41);
    uint64_t ch = (e & f) ^ (~e & g);
    uint64_t t1 = h + S1 + ch + sha512_K[i] + w[i];
    uint64_t S0 = ror64(a,28) ^ ror64(a,34) ^ ror64(a,39);
    uint64_t mj = (a & b) ^ (a & c) ^ (b & c);
    uint64_t t2 = S0 + mj;
    h=g; g=f; f=e; e=d+t1; d=c; c=b; b=a; a=t1+t2;
  }
  st[0]+=a; st[1]+=b; st[2]+=c; st[3]+=d; st[4]+=e; st[5]+=f; st[6]+=g; st[7]+=h;
}

void cfake_hash(const char *algo, const unsigned char *data, size_t len,
                unsigned char *out, size_t *out_len) {
  if (!strcmp(algo, "md5")) {
    cfake_md5(data, len, out); *out_len = 16; return;
  }
  if (!strcmp(algo, "sha1")) {
    sha1_final(data, len, out); *out_len = 20; return;
  }
  if (!strcmp(algo, "sha224") || !strcmp(algo, "sha256")) {
    uint32_t st[8];
    unsigned char tail[128];
    size_t full = len & ~(size_t)63, rem = len - full, i;
    size_t keep = !strcmp(algo, "sha224") ? 28 : 32;
    if (keep == 28) {
      static const uint32_t iv[8] = {0xc1059ed8,0x367cd507,0x3070dd17,0xf70e5939,0xffc00b31,0x68581511,0x64f98fa7,0xbefa4fa4};
      memcpy(st, iv, sizeof st);
    } else {
      static const uint32_t iv[8] = {0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19};
      memcpy(st, iv, sizeof st);
    }
    for (i = 0; i < full; i += 64) sha256_block(st, data + i);
    memcpy(tail, data + full, rem);
    tail[rem++] = 0x80;
    if (rem > 56) { memset(tail + rem, 0, 64 - rem); sha256_block(st, tail); rem = 0; }
    memset(tail + rem, 0, 56 - rem);
    st64be(tail + 56, (uint64_t)len << 3);
    sha256_block(st, tail);
    for (i = 0; i < keep / 4; i++) st32be(out + 4 * i, st[i]);
    *out_len = keep; return;
  }
  /* sha384 / sha512 */
  {
    uint64_t st[8];
    unsigned char tail[256];
    size_t full = len & ~(size_t)127, rem = len - full, i;
    int keep384 = !strcmp(algo, "sha384");
    if (keep384) {
      static const uint64_t iv[8] = {0xcbbb9d5dc1059ed8ULL,0x629a292a367cd507ULL,0x9159015a3070dd17ULL,0x152fecd8f70e5939ULL,0x67332667ffc00b31ULL,0x8eb44a8768581511ULL,0xdb0c2e0d64f98fa7ULL,0x47b5481dbefa4fa4ULL};
      memcpy(st, iv, sizeof st);
    } else {
      static const uint64_t iv[8] = {0x6a09e667f3bcc908ULL,0xbb67ae8584caa73bULL,0x3c6ef372fe94f82bULL,0xa54ff53a5f1d36f1ULL,0x510e527fade682d1ULL,0x9b05688c2b3e6c1fULL,0x1f83d9abfb41bd6bULL,0x5be0cd19137e2179ULL};
      memcpy(st, iv, sizeof st);
    }
    for (i = 0; i < full; i += 128) sha512_block(st, data + i);
    memcpy(tail, data + full, rem);
    tail[rem++] = 0x80;
    if (rem > 112) { memset(tail + rem, 0, 128 - rem); sha512_block(st, tail); rem = 0; }
    memset(tail + rem, 0, 112 - rem);
    memset(tail + 112, 0, 8);
    st64be(tail + 120, (uint64_t)len << 3);
    sha512_block(st, tail);
    if (keep384) {
      for (i = 0; i < 6; i++) st64be(out + 8 * i, st[i]);
      *out_len = 48;
    } else {
      for (i = 0; i < 8; i++) st64be(out + 8 * i, st[i]);
      *out_len = 64;
    }
  }
}
