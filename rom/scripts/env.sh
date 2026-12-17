# Shared settings for the twoyi Android 12 ROM scripts. Source it.

# AOSP release matching the GSI below (SQ3A.220705.003.A1 = android-12.1.0_r11).
: "${AOSP_TAG:=android-12.1.0_r11}"
: "${AOSP_MANIFEST_URL:=https://android.googlesource.com/platform/manifest}"
# Slim AOSP checkout used to build the twoyi-modified modules (~30 GB with out/).
: "${AOSP_DIR:=$HOME/aosp-twoyi-mods}"

# Base images, all published by Google / the twoyi project.
#  - Android 12L arm64 GSI (system)
: "${GSI_URL:=https://dl.google.com/developers/android/sc/images/gsi/aosp_arm64-exp-SQ3A.220705.003.A1-8672226-6554a6c4.zip}"
: "${GSI_SHA256:=6554a6c462618c770648ff210500f50e48e735bdcbec57f809d95a40559f5580}"
#  - Android 12L arm64 emulator system image (only its vendor partition is used)
: "${EMULATOR_URL:=https://dl.google.com/android/repository/sys-img/android/arm64-v8a-32_r02.zip}"
: "${EMULATOR_SHA256:=cee6aab64d859bb9a0b93628638c46e36d5e1c8364410f53a5e74f197b9fa9e6}"
#  - official twoyi 0.5.4 release: libvbinder.so / libvhwbinder.so (closed
#    source userspace binder driver) come from its Android 8.1 rootfs
: "${TWOYI_RELEASE_APK_URL:=https://github.com/twoyi/twoyi/releases/download/0.5.4/twoyi_0.5.4-03211927-release.apk}"
: "${TWOYI_RELEASE_APK_SHA256:=ca5e25b3d1852c3b9df8f776f5798269de3c3c40fbf4b92c3768f483ee1a71b5}"

TWOYI_ROM_DIR=$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." && pwd)
TWOYI_REPO_DIR=$(cd "$TWOYI_ROM_DIR/.." && pwd)
: "${TWOYI_OUT:=$TWOYI_ROM_DIR/out}"
TWOYI_BASE_DIR="$TWOYI_OUT/base"
TWOYI_MODS_OUT="$AOSP_DIR/out/target/product/twoyi_mods"

log() { printf '\033[1;35m[twoyi]\033[0m %s\n' "$*" >&2; }
die() { log "error: $*"; exit 1; }
