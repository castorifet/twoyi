#!/usr/bin/env bash
# Turns the AOSP build output into the twoyi rootfs and rootfs.7z.
#
#   scripts/pack-rootfs.sh [product out dir]
#
# Produces in $TWOYI_OUT (default rom/out):
#   rootfs/            the guest root directory, as the app extracts it
#   rootfs.7z          what goes into app/src/main/assets/
#   rom.ini            ROM metadata (also inside rootfs/)
#   size-report.txt    sizes of the biggest parts and the totals
set -euo pipefail
. "$(dirname "$0")/env.sh"

product_out=${1:-$TWOYI_PRODUCT_OUT}
[ -d "$product_out/system" ] || die "no build output in $product_out (run scripts/build.sh)"
command -v 7z >/dev/null || die "7z is not installed (p7zip-full)"

rootfs="$TWOYI_OUT/rootfs"
mkdir -p "$TWOYI_OUT"
rm -rf "${rootfs:?}"
mkdir -p "$rootfs"

log "copying partitions"
cp -a "$product_out/system" "$rootfs/system"
for part in vendor product system_ext odm; do
  if [ -d "$product_out/$part" ] && [ ! -L "$product_out/$part" ] && [ -n "$(ls -A "$product_out/$part")" ]; then
    rm -rf "${rootfs:?}/$part"
    cp -a "$product_out/$part" "$rootfs/$part"
  fi
done
# Root directory files (init.environ.rc, ...). The first stage /init is not
# used: the app starts /system/bin/init through the loader.
if [ -d "$product_out/root" ]; then
  (cd "$product_out/root" && find . -maxdepth 1 -type f ! -name init -exec cp -a {} "$rootfs/" \;)
fi
rm -f "$rootfs/init"
if [ ! -f "$rootfs/init.environ.rc" ]; then
  env_rc=$(find "$product_out" -maxdepth 4 -name init.environ.rc -print -quit)
  [ -n "$env_rc" ] || die "init.environ.rc not found in $product_out"
  cp "$env_rc" "$rootfs/init.environ.rc"
fi

log "creating the root layout"
for d in acct apex config data data/local/tmp debug_ramdisk dev dev/socket dev/input dev/vid \
         dev/__properties__ linkerconfig metadata mnt mnt/user mnt/runtime oem proc \
         second_stage_resources storage sys; do
  mkdir -p "$rootfs/$d"
done
: > "$rootfs/dev/kmsg"
link() { [ -e "$rootfs/$2" ] || [ -L "$rootfs/$2" ] || ln -s "$1" "$rootfs/$2"; }
link system/bin bin
link system/etc etc
link storage/self/primary sdcard
link sys/kernel/debug d
link data/user_de/0/com.android.shell/files/bugreports bugreports
for part in product system_ext; do
  [ -d "$rootfs/$part" ] || link "system/$part" "$part"
done
[ -d "$rootfs/vendor" ] || link system/vendor vendor
[ -d "$rootfs/odm" ] || mkdir -p "$rootfs/odm"

# Boot parameters: bionic serves /proc/cmdline and /proc/bootconfig from
# the rootfs so the host phone's androidboot.* values do not leak in.
printf 'androidboot.hardware=twoyi androidboot.selinux=permissive androidboot.twoyi=1\n' > "$rootfs/proc/cmdline"
: > "$rootfs/proc/bootconfig"

log "linking flattened APEXes into /apex"
python3 - "$rootfs" <<'PY'
import os, sys
root = sys.argv[1]

def varint(b, i):
    v = shift = 0
    while True:
        c = b[i]; i += 1
        v |= (c & 0x7f) << shift; shift += 7
        if not c & 0x80:
            return v, i

def manifest(path):
    """name and version from apex_manifest.pb (ApexManifest proto: 1=name, 2=version)."""
    b = open(path, "rb").read()
    i, name, version = 0, None, 0
    while i < len(b):
        key, i = varint(b, i)
        field, wire = key >> 3, key & 7
        if wire == 0:
            v, i = varint(b, i)
            if field == 2: version = v
        elif wire == 2:
            n, i = varint(b, i)
            if field == 1: name = b[i:i + n].decode()
            i += n
        elif wire == 5: i += 4
        elif wire == 1: i += 8
        else: break
    return name, version

entries = []
for part in ("system", "system_ext", "product", "vendor"):
    d = os.path.join(root, part, "apex")
    if not os.path.isdir(d) or os.path.islink(os.path.join(root, part)):
        continue
    for dirname in sorted(os.listdir(d)):
        src = os.path.join(d, dirname)
        pb = os.path.join(src, "apex_manifest.pb")
        if not os.path.isdir(src) or not os.path.exists(pb):
            continue
        name, version = manifest(pb)
        name = name or dirname
        rel = os.path.relpath(src, os.path.join(root, "apex"))
        for link in (name, "%s@%d" % (name, version)):
            p = os.path.join(root, "apex", link)
            if not os.path.lexists(p):
                os.symlink(rel, p)
        entries.append((name, "/%s/apex/%s" % (part, dirname), version))

with open(os.path.join(root, "apex", "apex-info-list.xml"), "w") as f:
    f.write('<?xml version="1.0" encoding="utf-8"?>\n<apex-info-list>\n')
    for name, path, version in entries:
        f.write('    <apex-info moduleName="%s" modulePath="%s" preinstalledModulePath="%s" '
                'versionCode="%d" versionName="" isFactory="true" isActive="true" '
                'lastUpdateMillis="0" provideSharedApexLibs="false"/>\n' % (name, path, path, version))
    f.write('</apex-info-list>\n')
print("%d APEXes" % len(entries))
PY

log "making absolute symlinks relative"
python3 - "$rootfs" <<'PY'
# The host kernel resolves symlinks, so an absolute target would point into
# the host's root. Rewrite them relative to the rootfs.
import os, sys
root = os.path.abspath(sys.argv[1])
n = 0
for dirpath, dirnames, filenames in os.walk(root):
    for name in dirnames + filenames:
        p = os.path.join(dirpath, name)
        if not os.path.islink(p):
            continue
        t = os.readlink(p)
        if not t.startswith("/"):
            continue
        rel = os.path.relpath(root + t, dirpath)
        os.unlink(p)
        os.symlink(rel, p)
        n += 1
print("%d symlinks rewritten" % n)
PY

log "trimming files the container never uses"
# Everything here is optional at runtime (documentation, hyphenation,
# speech recognition data, licence dumps, test/benchmark leftovers).
trim=(
  system/etc/NOTICE.xml.gz
  system/etc/NOTICE.html.gz
  system/usr/hyphen-data
  system/usr/srec
  system/usr/share/zoneinfo
  system/etc/init/perfetto.rc
  system/etc/init/traced_perf.rc
  system/etc/init/iorapd.rc
  system/etc/init/heapprofd.rc
  system/etc/init/gsid.rc
  system/etc/init/snapuserd.rc
  system/etc/init/llkd.rc
  system/etc/init/storaged.rc
  vendor/etc/NOTICE.xml.gz
)
for t in "${trim[@]}"; do rm -rf "${rootfs:?}/$t"; done
find "$rootfs" -name '*.debug' -delete
find "$rootfs" \( -path '*/nativetest*' -o -path '*/benchmarktest*' \) -prune -exec rm -rf {} +

log "writing rom.ini"
code=$(date -u +%Y%m%d%H%M%S)
build_id=$(sed -n 's/^ro.build.id=//p' "$rootfs/system/build.prop" | head -1)
cat > "$TWOYI_OUT/rom.ini" <<INI
author=twoyi-android12
code=$code
version=12.1.0-$code
android=12
loader=twoyi
build=${build_id:-unknown}
md5=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
INI
cp "$TWOYI_OUT/rom.ini" "$rootfs/rom.ini"

log "compressing rootfs.7z"
rm -f "$TWOYI_OUT/rootfs.7z"
(cd "$TWOYI_OUT" && 7z a -t7z -m0=lzma2 -mx=9 -md=64m -mfb=273 -ms=on -mmt=on -snl rootfs.7z rootfs >/dev/null)

"$TWOYI_ROM_DIR/scripts/size-report.sh" "$TWOYI_OUT" | tee "$TWOYI_OUT/size-report.txt"
log "done: $TWOYI_OUT/rootfs.7z"
