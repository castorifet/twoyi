#!/usr/bin/env bash
# Trims the slim checkout so Soong only sees what the twoyi mods need.
# Run from the top of the AOSP tree after syncing mods/projects.txt.
set -euo pipefail

# art's SDK snapshot module wants all of libcore & friends.
rm -f art/build/sdk/Android.bp

# frameworks/base is only here for vold's AIDL include path and
# libincremental_aidl: keep core/java/Android.bp and the license module.
if [ -d frameworks/base ]; then
  find frameworks/base \( -name Android.bp -o -name Android.mk \) \
    ! -path frameworks/base/core/java/Android.bp -delete
  cat > frameworks/base/Android.bp <<'BP'
package {
    default_applicable_licenses: ["frameworks_base_license"],
}

license {
    name: "frameworks_base_license",
    visibility: [":__subpackages__"],
    license_kinds: ["SPDX-license-identifier-Apache-2.0"],
    license_text: ["NOTICE"],
}
BP
fi
