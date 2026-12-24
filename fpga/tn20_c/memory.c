/* Byte loops for the compact core. The target has a flat address space. */
#include "string.h"
#include <stdint.h>

void *memcpy(void *dest, const void *src, size_t n) {
  unsigned char *d = dest;
  const unsigned char *s = src;
  for (size_t i = 0; i < n; ++i) d[i] = s[i];
  return dest;
}

void *memmove(void *dest, const void *src, size_t n) {
  if ((uintptr_t)dest <= (uintptr_t)src) return memcpy(dest, src, n);
  unsigned char *d = dest;
  const unsigned char *s = src;
  while (n) {
    --n;
    d[n] = s[n];
  }
  return dest;
}

void *memset(void *dest, int value, size_t n) {
  unsigned char *d = dest;
  for (size_t i = 0; i < n; ++i) d[i] = (unsigned char)value;
  return dest;
}

int memcmp(const void *a, const void *b, size_t n) {
  const unsigned char *p = a, *q = b;
  for (size_t i = 0; i < n; ++i)
    if (p[i] != q[i]) return (int)p[i] - (int)q[i];
  return 0;
}
