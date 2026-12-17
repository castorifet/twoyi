#!/usr/bin/env bash
# Builds the twoyi Android 12 guest system.
#   scripts/build.sh [extra make targets...]
set -euo pipefail
. "$(dirname "$0")/env.sh"

cd "$AOSP_DIR"
export ALLOW_MISSING_DEPENDENCIES=${ALLOW_MISSING_DEPENDENCIES:-false}
export USE_CCACHE=${USE_CCACHE:-1}
export CCACHE_EXEC=${CCACHE_EXEC:-$(command -v ccache || true)}
set +u
. build/envsetup.sh
lunch "$TWOYI_LUNCH"
set -u

jobs=${BUILD_JOBS:-$(nproc)}
log "building $TWOYI_LUNCH with -j$jobs"
m -j"$jobs" "$@"
log "build done: $TWOYI_PRODUCT_OUT"
