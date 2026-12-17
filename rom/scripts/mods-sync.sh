#!/usr/bin/env bash
# Checks out the slim part of AOSP needed to build the twoyi-modified modules
# (rom/mods/projects.txt, ~25 GB) and applies rom/patches.
set -euo pipefail
. "$(dirname "$0")/env.sh"

command -v repo >/dev/null || die "repo is not installed (https://source.android.com/setup/develop#installing-repo)"
mkdir -p "$AOSP_DIR"
cd "$AOSP_DIR"
if [ ! -d .repo ]; then
  log "repo init $AOSP_TAG"
  repo init -q -u "$AOSP_MANIFEST_URL" -b "$AOSP_TAG" --depth=1 -g default,-darwin,-mips --no-clone-bundle
fi
mapfile -t projects < <(grep -v '^#' "$TWOYI_ROM_DIR/mods/projects.txt" | sed '/^$/d')
log "repo sync of ${#projects[@]} projects"
repo sync -q -c -j"${SYNC_JOBS:-8}" --no-tags --no-clone-bundle --force-sync "${projects[@]}" \
  || repo sync -q -c -j2 --no-tags --no-clone-bundle --force-sync "${projects[@]}"

log "applying twoyi patches"
cd "$TWOYI_ROM_DIR/patches"
find . -name '*.patch' | sed 's|^\./||; s|/[^/]*$||' | sort -u | while read -r project; do
  for patch in "$TWOYI_ROM_DIR/patches/$project"/*.patch; do
    subject=$(sed -n 's/^Subject: \[PATCH\] //p' "$patch" | head -1)
    if git -C "$AOSP_DIR/$project" log --format=%s -n 20 | grep -Fxq "$subject"; then
      log "already applied: $project"
      continue
    fi
    git -C "$AOSP_DIR/$project" -c user.name=twoyi -c user.email=twoyi@localhost am -q --3way "$patch" \
      || { git -C "$AOSP_DIR/$project" am --abort || true; die "patch failed: $patch"; }
  done
done

log "adding the twoyi mods product and stubs"
rm -rf "$AOSP_DIR/device/twoyi"
mkdir -p "$AOSP_DIR/device/twoyi"
cp -a "$TWOYI_ROM_DIR/mods/device/twoyi/twoyi_mods" "$AOSP_DIR/device/twoyi/"
cp -a "$TWOYI_ROM_DIR/mods/stubs" "$AOSP_DIR/device/twoyi/stubs"
(cd "$AOSP_DIR" && "$TWOYI_ROM_DIR/mods/prune.sh")
log "slim tree ready: $AOSP_DIR"
