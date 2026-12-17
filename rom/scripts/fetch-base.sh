#!/usr/bin/env bash
# Downloads the base images (GSI, emulator vendor, official twoyi release)
# into $TWOYI_OUT/base and extracts the userspace binder driver.
set -euo pipefail
. "$(dirname "$0")/env.sh"

mkdir -p "$TWOYI_BASE_DIR"
fetch() { # url sha256 file
  local url=$1 sum=$2 out="$TWOYI_BASE_DIR/$3"
  if [ -f "$out" ] && echo "$sum  $out" | sha256sum -c --quiet - 2>/dev/null; then
    log "have $3"
    return
  fi
  log "downloading $3"
  curl -fL --retry 4 -o "$out.part" "$url"
  echo "$sum  $out.part" | sha256sum -c --quiet - || die "checksum mismatch for $url"
  mv "$out.part" "$out"
}
fetch "$GSI_URL" "$GSI_SHA256" gsi.zip
fetch "$EMULATOR_URL" "$EMULATOR_SHA256" emulator.zip
fetch "$TWOYI_RELEASE_APK_URL" "$TWOYI_RELEASE_APK_SHA256" twoyi-0.5.4.apk

vb="$TWOYI_BASE_DIR/vbinder"
if [ ! -f "$vb/libvbinder.so" ] || [ ! -f "$vb/libvhwbinder.so" ]; then
  command -v 7z >/dev/null || die "7z is not installed (p7zip-full)"
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
  unzip -q -o "$TWOYI_BASE_DIR/twoyi-0.5.4.apk" assets/rootfs.7z -d "$work"
  7z x -y -o"$work/x" "$work/assets/rootfs.7z" \
    rootfs/system/lib64/libvbinder.so rootfs/system/lib64/libvhwbinder.so >/dev/null
  mkdir -p "$vb"
  install -m 0644 "$work/x/rootfs/system/lib64/libvbinder.so" "$work/x/rootfs/system/lib64/libvhwbinder.so" "$vb/"
fi
log "base images ready in $TWOYI_BASE_DIR"
