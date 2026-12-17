/* Static, freestanding test with a LOAD segment that has no file data and
 * starts mid-page (like Android binaries linked by lld). Exits with 3 when
 * the bss is zeroed and writable. */
static char big[20000];
static volatile int data_var = 7;
static long sys(long n, long a) {
  register long x8 __asm__("x8") = n;
  register long x0 __asm__("x0") = a;
  __asm__ volatile("svc #0" : "+r"(x0) : "r"(x8) : "memory");
  return x0;
}
void _start(void) {
  int ok = data_var == 7;
  for (int i = 0; i < (int)sizeof(big); i++) ok &= big[i] == 0;
  big[sizeof(big) - 1] = 1;
  sys(94, ok ? 3 : 1); /* exit_group */
}
