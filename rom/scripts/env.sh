# Shared settings for the twoyi Android 12 ROM scripts. Source it.

# AOSP release the patches in rom/patches are made against.
: "${AOSP_TAG:=android-12.1.0_r27}"
: "${AOSP_MANIFEST_URL:=https://android.googlesource.com/platform/manifest}"
# Where the AOSP tree lives (needs ~150 GB once built).
: "${AOSP_DIR:=$HOME/aosp-twoyi}"
# lunch target: twoyi_arm64-user (release) or twoyi_arm64-userdebug.
: "${TWOYI_LUNCH:=twoyi_arm64-user}"
# Official twoyi release; only libvbinder.so / libvhwbinder.so are taken
# from its Android 8.1 rootfs (the userspace binder driver is closed source).
: "${TWOYI_RELEASE_APK_URL:=https://github.com/twoyi/twoyi/releases/download/0.5.4/twoyi_0.5.4-03211927-release.apk}"
: "${TWOYI_RELEASE_APK_SHA256:=}"

TWOYI_ROM_DIR=$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." && pwd)
TWOYI_REPO_DIR=$(cd "$TWOYI_ROM_DIR/.." && pwd)
TWOYI_PRODUCT_OUT="$AOSP_DIR/out/target/product/twoyi_arm64"
: "${TWOYI_OUT:=$TWOYI_ROM_DIR/out}"

log() { printf '\033[1;35m[twoyi]\033[0m %s\n' "$*" >&2; }
die() { log "error: $*"; exit 1; }
