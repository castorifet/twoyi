#!/usr/bin/env bash
# Tests the twoyi loader under qemu-aarch64 with a tiny arm64 glibc "rootfs".
# Needs: clang + lld, qemu-user, gcc-aarch64-linux-gnu (Debian/Ubuntu).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

"$here/build.sh" "$work/loader" "${CC_FOR_LOADER:-clang}" aarch64-linux-gnu >/dev/null

root="$work/root"
mkdir -p "$root/lib" "$root/bin"
sysroot=${AARCH64_SYSROOT:-/usr/aarch64-linux-gnu}
cp "$sysroot/lib/ld-linux-aarch64.so.1" "$sysroot/lib/libc.so.6" "$root/lib/"
cat > "$work/hello.c" <<'C'
#include <stdio.h>
#include <stdlib.h>
#include <sys/auxv.h>
int main(int argc, char** argv) {
  for (int i = 0; i < argc; i++) printf("argv[%d]=%s\n", i, argv[i]);
  printf("execfn=%s\n", (char*)getauxval(AT_EXECFN));
  printf("env=%s\n", getenv("TWOYI_TEST"));
  static int bss[100000];
  bss[99999] = 7;
  printf("bss=%d\n", bss[99999]);
  return 3;
}
C
aarch64-linux-gnu-gcc -O1 -o "$root/bin/hello" "$work/hello.c"
aarch64-linux-gnu-gcc -O1 -static -o "$root/bin/hello_static" "$work/hello.c"
aarch64-linux-gnu-gcc -O1 -static-pie -o "$root/bin/hello_spie" "$work/hello.c"
printf '#!/bin/hello -x\n' > "$root/bin/script.sh"
chmod +x "$root/bin/script.sh"

fail=0
run() { # expected-output-file args...
  local expect=$1; shift
  local out rc=0
  out=$(TWOYI_ROOTFS="$root" TWOYI_TEST=yes LD_LIBRARY_PATH="$root/lib" qemu-aarch64 "$work/loader" "$@" 2>&1) || rc=$?
  if [ "$out" != "$expect" ] || [ $rc -ne 3 ]; then
    echo "FAIL: $*"; echo "  got (rc=$rc):"; echo "$out" | sed 's/^/    /'; fail=1
  else
    echo "ok: $*"
  fi
}
run $'argv[0]=myname\nargv[1]=a b\nexecfn=/bin/hello\nenv=yes\nbss=7' -T "$root/bin/hello" /bin/hello myname "a b"
run $'argv[0]=st\nexecfn=/bin/hello_static\nenv=yes\nbss=7' -T "$root/bin/hello_static" /bin/hello_static st
run $'argv[0]=spie\nexecfn=/bin/hello_spie\nenv=yes\nbss=7' -T "$root/bin/hello_spie" /bin/hello_spie spie
run $'argv[0]=/bin/hello\nargv[1]=-x\nargv[2]=/bin/script.sh\nargv[3]=arg\nexecfn=/bin/hello\nenv=yes\nbss=7' \
  -T "$root/bin/script.sh" /bin/script.sh script.sh arg

# LOAD segments without file data that start mid-page, on a fresh page or in
# the previous segment's last page (Android binaries linked by lld have them).
for gap in "0x1000 + 0x123" "0x100"; do
  sed "s/GAP/$gap/" "$here/tests/bssonly.ld.in" > "$work/bssonly.ld"
  clang --target=aarch64-linux-gnu -O1 -ffreestanding -fno-builtin -nostdlib -static -fno-pic \
    -fuse-ld=lld -Wl,-T,"$work/bssonly.ld" -Wl,-e,_start -o "$work/bssonly" "$here/tests/bssonly.c"
  rc=0
  qemu-aarch64 "$work/loader" -T "$work/bssonly" /bssonly bssonly || rc=$?
  if [ $rc -eq 3 ]; then echo "ok: bss-only segment (gap $gap)"; else echo "FAIL: bss-only segment (gap $gap): rc=$rc"; fail=1; fi
done
exit $fail
