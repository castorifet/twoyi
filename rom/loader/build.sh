#!/bin/sh
# Builds the twoyi loader (arm64, freestanding static-pie).
#   build.sh <output> [clang] [extra target triple]
# Uses $ANDROID_NDK_HOME's clang when present, otherwise "clang".
set -eu
out=${1:?output path}
here=$(cd "$(dirname "$0")" && pwd)
cc=${2:-}
if [ -z "$cc" ]; then
  for ndk in "${ANDROID_NDK_HOME:-}" "${ANDROID_NDK_ROOT:-}"; do
    for c in "$ndk"/toolchains/llvm/prebuilt/*/bin/clang; do
      [ -x "$c" ] && cc=$c && break 2
    done
  done
  [ -n "$cc" ] || cc=clang
fi
target=${3:-aarch64-linux-android21}
"$cc" --target="$target" -O2 -Wall -Wextra -Werror \
  -ffreestanding -fno-builtin -fno-stack-protector -fno-jump-tables \
  -fPIE -nostdlib -static-pie -Wl,--no-dynamic-linker -Wl,-e,_start \
  -Wl,-z,noexecstack -Wl,--build-id=none -fuse-ld=lld \
  -o "$out" "$here/twoyi_loader.c"
# The loader runs before anything could apply relocations.
if command -v llvm-readelf >/dev/null 2>&1; then
  if llvm-readelf -r "$out" | grep -q "R_AARCH64"; then
    echo "error: $out has dynamic relocations" >&2
    exit 1
  fi
fi
echo "built $out"
