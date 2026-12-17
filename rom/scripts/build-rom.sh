#!/usr/bin/env bash
# Whole pipeline: base images + slim mods build + assembly + rootfs.7z.
#   scripts/build-rom.sh [--keep-webview]
set -euo pipefail
. "$(dirname "$0")/env.sh"
"$TWOYI_ROM_DIR/scripts/fetch-base.sh"
"$TWOYI_ROM_DIR/scripts/mods-sync.sh"
"$TWOYI_ROM_DIR/scripts/mods-build.sh"
python3 "$TWOYI_ROM_DIR/scripts/assemble-rootfs.py" \
  --gsi "$TWOYI_BASE_DIR/gsi.zip" --emulator "$TWOYI_BASE_DIR/emulator.zip" \
  --mods "$TWOYI_MODS_OUT" --vbinder "$TWOYI_BASE_DIR/vbinder" \
  --out "$TWOYI_OUT/rootfs" "$@"
"$TWOYI_ROM_DIR/scripts/pack-rootfs.sh" "$TWOYI_OUT/rootfs"
