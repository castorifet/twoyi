#!/usr/bin/env bash
# Finishes a rootfs assembled by assemble-rootfs.py and packs rootfs.7z.
#
#   scripts/pack-rootfs.sh [rootfs dir]      (default: $TWOYI_OUT/rootfs)
#
# Produces in $TWOYI_OUT (default rom/out):
#   rootfs.7z          what goes into app/src/main/assets/
#   rom.ini            ROM metadata (also inside rootfs/)
#   size-report.txt    sizes of the biggest parts and the totals
set -euo pipefail
. "$(dirname "$0")/env.sh"

rootfs=${1:-$TWOYI_OUT/rootfs}
[ -d "$rootfs/system" ] || die "no rootfs in $rootfs (run assemble-rootfs.py)"
command -v 7z >/dev/null || die "7z is not installed (p7zip-full)"
rootfs=$(cd "$rootfs" && pwd)
[ "$(basename "$rootfs")" = rootfs ] || die "the rootfs directory must be called 'rootfs' (the app extracts rootfs/)"
mkdir -p "$TWOYI_OUT"

# The app starts /system/bin/init through the loader; a /init entry would
# make it take the Android 8.1 path.
rm -f "$rootfs/init"

log "creating the root layout"
# No dev/__properties__: init creates it. If it exists before the property
# area files, libc parses property_contexts with malloc() before Scudo is set
# up (which breaks on MTE-capable CPUs).
for d in acct apex config data data/local/tmp debug_ramdisk dev dev/socket dev/input dev/vid dev/vbinder dev/binderfs/vndbinder dev/binderfs/hwbinder \
         linkerconfig metadata mnt mnt/user mnt/runtime oem proc \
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
import os, shutil, sys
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
for part in ("system", "system/system_ext", "system/product", "vendor"):
    d = os.path.join(root, part, "apex")
    if not os.path.isdir(d):
        continue
    for dirname in sorted(os.listdir(d)):
        src = os.path.join(d, dirname)
        pb = os.path.join(src, "apex_manifest.pb")
        if os.path.islink(src) or not os.path.isdir(src) or not os.path.exists(pb):
            continue
        name, version = manifest(pb)
        name = name or dirname
        # apexd would bind-mount the APEX on /apex/<name>; tools such as
        # linkerconfig only accept real directories there. Move the payload
        # to /apex/<name> and leave a symlink at its old place.
        dest = os.path.join(root, "apex", name)
        if os.path.lexists(dest):
            if os.path.islink(dest) or os.path.isfile(dest):
                os.unlink(dest)
            else:
                shutil.rmtree(dest)
        shutil.move(src, dest)
        os.symlink(os.path.relpath(dest, d), src)
        versioned = os.path.join(root, "apex", "%s@%d" % (name, version))
        if not os.path.lexists(versioned):
            os.symlink(name, versioned)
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

if [ -n "${TWOYI_NO_7Z:-}" ]; then
  log "TWOYI_NO_7Z set: rootfs left unpacked in $rootfs"
  exit 0
fi
log "compressing rootfs.7z"
rm -f "$TWOYI_OUT/rootfs.7z"
(cd "$(dirname "$rootfs")" && 7z a -t7z -m0=lzma2 -mx=9 -md=64m -mfb=273 -ms=on -mmt=on -snl \
  "$TWOYI_OUT/rootfs.7z" rootfs >/dev/null)

"$TWOYI_ROM_DIR/scripts/size-report.sh" "$rootfs" "$TWOYI_OUT/rootfs.7z" | tee "$TWOYI_OUT/size-report.txt"
log "done: $TWOYI_OUT/rootfs.7z"
