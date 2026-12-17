#!/usr/bin/env bash
# Prints the size of the packed rootfs and checks it against the targets.
#   size-report.sh <rootfs dir> <rootfs.7z> [apk]
# Targets (from the project brief): rootfs.7z 175-225 MB, APK 250-300 MB.
set -euo pipefail
rootfs=${1:?rootfs directory}
archive=${2:?rootfs.7z}
apk=${3:-}
mb() { awk -v b="$1" 'BEGIN { printf "%.1f", b / 1048576 }'; }
check() { # name bytes min max
  local v; v=$(mb "$2")
  if awk -v v="$v" -v lo="$3" -v hi="$4" 'BEGIN { exit !(v >= lo && v <= hi) }'; then
    echo "  $1: $v MB (target $3-$4 MB) OK"
  else
    echo "  $1: $v MB (target $3-$4 MB) OUTSIDE TARGET"
  fi
}
echo "twoyi Android 12 ROM size report"
echo "  rootfs (uncompressed): $(mb "$(du -sb "$rootfs" | cut -f1)") MB"
for part in system vendor apex; do
  [ -d "$rootfs/$part" ] && echo "    $part: $(mb "$(du -sb "$rootfs/$part" | cut -f1)") MB"
done
check "rootfs.7z" "$(stat -c %s "$archive")" 175 225
[ -n "$apk" ] && [ -f "$apk" ] && check "APK" "$(stat -c %s "$apk")" 250 300
echo "  largest directories:"
(cd "$rootfs" && du -b --max-depth=3 system vendor 2>/dev/null | sort -rn | head -15 |
  awk '{ printf "    %8.1f MB  %s\n", $1 / 1048576, $2 }')
