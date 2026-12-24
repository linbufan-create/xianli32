/* Run twice to check that startup clears the previous program's BSS. */
#include "tn20.h"

static volatile uint32_t values[16];
static volatile uint32_t seed = 7;

__attribute__((noinline)) static uint32_t sum(uint32_t count) {
  uint32_t total = 0;
  for (uint32_t i = 0; i < count; ++i) total += values[i];
  return total;
}

int main(void) {
  if (seed != 7 || values[15] != 0) return 1;
  for (uint32_t i = 0; i < 16; ++i) values[i] = seed + i;
  uint32_t result = sum(16);
  if (result != 232) return 2;
  tn20_puts("Xianli C sum=0x");
  for (int shift = 4; shift >= 0; shift -= 4)
    tn20_putc("0123456789ABCDEF"[(result >> shift) & 15]);
  tn20_puts("\r\n");
  return 0;
}
