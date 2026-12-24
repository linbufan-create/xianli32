/* Freestanding i386 I/O. The ROM leaves COM1 configured, 8N1. */
#ifndef TN20_H
#define TN20_H
#include <stdint.h>

static inline uint8_t tn20_in(uint16_t port) {
  uint8_t value;
  __asm__ volatile ("inb %w1,%0" : "=a"(value) : "d"(port));
  return value;
}

static inline void tn20_out(uint16_t port, uint8_t value) {
  __asm__ volatile ("outb %0,%w1" : : "a"(value), "d"(port));
}

static inline void tn20_putc(char c) {
  while (!(tn20_in(0x3fd) & 0x20)) {}
  tn20_out(0x3f8, (uint8_t)c);
}

static inline void tn20_puts(const char *s) {
  while (*s) tn20_putc(*s++);
}

static inline int tn20_getc(void) {
  while (!(tn20_in(0x3fd) & 1)) {}
  return tn20_in(0x3f8);
}
#endif
