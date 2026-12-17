#!/usr/bin/env bash
# Builds the twoyi-modified modules listed in rom/mods/targets.txt.
set -euo pipefail
. "$(dirname "$0")/env.sh"

cd "$AOSP_DIR"
# The slim checkout leaves many modules without their dependencies; Soong
# only fails if one of those is actually needed by our targets.
export ALLOW_MISSING_DEPENDENCIES=true
export USE_CCACHE=${USE_CCACHE:-1}
export CCACHE_EXEC=${CCACHE_EXEC:-$(command -v ccache || true)}
mapfile -t targets < <(grep -v '^#' "$TWOYI_ROM_DIR/mods/targets.txt" | sed '/^$/d')
# envsetup.sh and m use unset variables: no "set -u" from here on.
set +u
. build/envsetup.sh >/dev/null
lunch twoyi_mods-userdebug >/dev/null || die "lunch failed"
log "building ${#targets[@]} modules"
m -j"${BUILD_JOBS:-$(nproc)}" "${targets[@]}" || die "build failed"
missing=0
while read -r rel; do
  case "$rel" in ''|'#'*) continue ;; esac
  [ -f "$TWOYI_MODS_OUT/$rel" ] || { log "missing output: $rel"; missing=1; }
done < "$TWOYI_ROM_DIR/mods/install.txt"
[ $missing -eq 0 ] || die "some modules were not built"
log "mods built in $TWOYI_MODS_OUT"
