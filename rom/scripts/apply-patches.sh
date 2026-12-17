#!/usr/bin/env bash
# Puts the twoyi device tree into the AOSP tree and applies rom/patches.
# Safe to re-run: projects that already have a patch are skipped.
set -euo pipefail
. "$(dirname "$0")/env.sh"

[ -d "$AOSP_DIR/build/make" ] || die "no AOSP tree at $AOSP_DIR (run scripts/sync.sh)"

log "installing device/twoyi"
mkdir -p "$AOSP_DIR/device/twoyi"
rm -rf "${AOSP_DIR:?}/device/twoyi/twoyi_arm64"
cp -a "$TWOYI_ROM_DIR/device/twoyi/twoyi_arm64" "$AOSP_DIR/device/twoyi/"

cd "$TWOYI_ROM_DIR/patches"
find . -name '*.patch' | sed 's|^\./||; s|/[^/]*$||' | sort -u | while read -r project; do
  repo_dir="$AOSP_DIR/$project"
  [ -d "$repo_dir" ] || die "missing project $project"
  for patch in "$TWOYI_ROM_DIR/patches/$project"/*.patch; do
    subject=$(sed -n 's/^Subject: \[PATCH\] //p' "$patch" | head -1)
    if git -C "$repo_dir" log --format=%s -n 50 | grep -Fxq "$subject"; then
      log "already applied: $project: $subject"
      continue
    fi
    log "applying $project: $subject"
    git -C "$repo_dir" -c user.name=twoyi -c user.email=twoyi@localhost am -q --3way "$patch" \
      || { git -C "$repo_dir" am --abort || true; die "patch failed: $patch"; }
  done
done
log "patches applied"
