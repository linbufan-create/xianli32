/* Exercise all four runtime functions, including both overlap directions. */
#include <string.h>
#include "tn20.h"

int main(void) {
  char buf[12];
  memset(buf, '.', sizeof buf);
  memcpy(buf, "12345", 5);
  memmove(buf + 2, buf, 5);
  if (memcmp(buf, "1212345.....", sizeof buf)) return 1;
  memmove(buf, buf + 2, 5);
  if (memcmp(buf, "1234545.....", sizeof buf)) return 2;
  if (memcmp("\xff", "\x01", 1) <= 0) return 3;
  tn20_puts("C memory OK\r\n");
  return 0;
}
