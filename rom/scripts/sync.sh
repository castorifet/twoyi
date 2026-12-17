#!/usr/bin/env bash
# Downloads the AOSP source tree (shallow) for the twoyi Android 12 ROM.
#   scripts/sync.sh            # uses $AOSP_DIR, default ~/aosp-twoyi
set -euo pipefail
. "$(dirname "$0")/env.sh"

command -v repo >/dev/null || die "repo is not installed (https://source.android.com/setup/develop#installing-repo)"
mkdir -p "$AOSP_DIR"
cd "$AOSP_DIR"

if [ ! -d .repo ]; then
  log "repo init $AOSP_TAG"
  repo init -u "$AOSP_MANIFEST_URL" -b "$AOSP_TAG" --depth=1 \
    -g default,-darwin,-mips --no-clone-bundle
fi
mkdir -p .repo/local_manifests
cp "$TWOYI_ROM_DIR/manifests/twoyi.xml" .repo/local_manifests/twoyi.xml

log "repo sync (this downloads ~40 GB)"
repo sync -c -j"${SYNC_JOBS:-8}" --no-tags --no-clone-bundle --optimized-fetch --force-sync \
  || repo sync -c -j2 --no-tags --no-clone-bundle --force-sync
log "sync done: $AOSP_DIR"
