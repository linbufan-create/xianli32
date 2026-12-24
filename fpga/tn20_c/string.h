/* Minimal freestanding memory functions, no hosted C library. */
#ifndef TN20_STRING_H
#define TN20_STRING_H
#include <stddef.h>

void *memcpy(void *dest, const void *src, size_t n);
void *memmove(void *dest, const void *src, size_t n);
void *memset(void *dest, int value, size_t n);
int memcmp(const void *a, const void *b, size_t n);
#endif
