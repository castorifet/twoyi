#!/usr/bin/env bash
# Extracts the twoyi userspace binder driver (libvbinder.so, libvhwbinder.so)
# from the official twoyi release into the device tree. They are closed
# source and are not committed to this repository.
set -euo pipefail
. "$(dirname "$0")/env.sh"

dest="$TWOYI_ROM_DIR/device/twoyi/twoyi_arm64/prebuilt"
if [ -f "$dest/libvbinder.so" ] && [ -f "$dest/libvhwbinder.so" ]; then
  log "prebuilts already present"
  exit 0
fi
command -v 7z >/dev/null || die "7z is not installed (p7zip-full)"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
log "downloading $TWOYI_RELEASE_APK_URL"
curl -fL --retry 4 -o "$work/twoyi.apk" "$TWOYI_RELEASE_APK_URL"
if [ -n "$TWOYI_RELEASE_APK_SHA256" ]; then
  echo "$TWOYI_RELEASE_APK_SHA256  $work/twoyi.apk" | sha256sum -c -
fi
unzip -q -o "$work/twoyi.apk" assets/rootfs.7z -d "$work"
7z x -y -o"$work/x" "$work/assets/rootfs.7z" \
  rootfs/system/lib64/libvbinder.so rootfs/system/lib64/libvhwbinder.so >/dev/null
install -m 0644 "$work/x/rootfs/system/lib64/libvbinder.so" "$dest/libvbinder.so"
install -m 0644 "$work/x/rootfs/system/lib64/libvhwbinder.so" "$dest/libvhwbinder.so"
log "installed libvbinder.so and libvhwbinder.so into $dest"
