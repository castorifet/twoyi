#!/usr/bin/env python3
"""Builds the twoyi Android 12 rootfs from prebuilt images.

    assemble-rootfs.py --gsi GSI.zip --emulator EMU.zip --mods MODS_DIR \
        --vbinder DIR --overlay rom/vendor --out ROOTFS_DIR

* system: the stock arm64 GSI (Android 12L), APEXes flattened, 32-bit code
  and phone/radio apps removed.
* vendor: the arm64 Android 12L emulator vendor partition, trimmed to the
  HALs that work without hardware, with the twoyi graphics stack.
* the few twoyi-modified binaries (rom/mods/install.txt) replace the stock
  ones; libvbinder/libvhwbinder come from the official twoyi release.

Needs: debugfs (e2fsprogs), simg2img (android-sdk-libsparse-utils), unzip.
"""

import argparse
import io
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import zipfile
import xml.etree.ElementTree as ET

ROM_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def log(msg):
    print("\033[1;35m[twoyi]\033[0m " + msg, file=sys.stderr, flush=True)


def run(*cmd, **kw):
    subprocess.run(cmd, check=True, **kw)


# --------------------------------------------------------------------------
# ext4 images
# --------------------------------------------------------------------------

def unsparse(img, tmp):
    with open(img, "rb") as f:
        magic = f.read(4)
    if magic == b"\x3a\xff\x26\xed":  # Android sparse image
        raw = os.path.join(tmp, os.path.basename(img) + ".raw")
        run("simg2img", img, raw)
        return raw
    return img


def ext4_extract(img, dest):
    """Copies the whole ext4 image into dest, keeping symlinks as they are."""
    os.makedirs(dest, exist_ok=True)
    out = subprocess.run(["debugfs", "-R", "ls -p /", img], check=True,
                         capture_output=True, text=True).stdout
    for line in out.splitlines():
        # "/inode/mode/uid/gid/name/size/" (size is empty for directories)
        parts = line.strip().strip("/").split("/")
        if len(parts) < 5:
            continue
        name = parts[4]
        if name in ("", ".", "..", "lost+found"):
            continue
        subprocess.run(["debugfs", "-R", "rdump /%s %s" % (name, dest), img],
                       check=True, capture_output=True)


def gpt_first_partition(disk, tmp):
    """The emulator's vendor.img is a GPT disk with one ext4 partition."""
    with open(disk, "rb") as f:
        f.seek(512)
        hdr = f.read(92)
        if hdr[:8] != b"EFI PART":
            return disk
        entries_lba, n_entries, entry_size = struct.unpack_from("<QII", hdr, 72)
        f.seek(entries_lba * 512)
        entry = f.read(entry_size)
        first_lba, last_lba = struct.unpack_from("<QQ", entry, 32)
        part = os.path.join(tmp, "vendor.ext4")
        with open(part, "wb") as out:
            f.seek(first_lba * 512)
            left = (last_lba - first_lba + 1) * 512
            while left:
                chunk = f.read(min(left, 1 << 20))
                if not chunk:
                    break
                out.write(chunk)
                left -= len(chunk)
    return part


# --------------------------------------------------------------------------
# APEXes
# --------------------------------------------------------------------------

def varint(b, i):
    v = shift = 0
    while True:
        c = b[i]
        i += 1
        v |= (c & 0x7F) << shift
        shift += 7
        if not c & 0x80:
            return v, i


def apex_manifest(pb):
    """name and version from apex_manifest.pb (1=name, 2=version)."""
    i, name, version = 0, None, 0
    while i < len(pb):
        key, i = varint(pb, i)
        field, wire = key >> 3, key & 7
        if wire == 0:
            v, i = varint(pb, i)
            if field == 2:
                version = v
        elif wire == 2:
            n, i = varint(pb, i)
            if field == 1:
                name = pb[i:i + n].decode()
            i += n
        elif wire == 5:
            i += 4
        elif wire == 1:
            i += 8
        else:
            break
    return name, version


def flatten_apexes(root, tmp):
    count = 0
    for part in ("system", "system/system_ext", "system/product", "vendor"):
        d = os.path.join(root, part, "apex")
        if not os.path.isdir(d):
            continue
        for fn in sorted(os.listdir(d)):
            path = os.path.join(d, fn)
            if not fn.endswith((".apex", ".capex")):
                continue
            data = open(path, "rb").read()
            z = zipfile.ZipFile(io.BytesIO(data))
            if fn.endswith(".capex"):
                z = zipfile.ZipFile(io.BytesIO(z.read("original_apex")))
            name, _ = apex_manifest(z.read("apex_manifest.pb"))
            name = name or fn.rsplit(".", 1)[0]
            payload = os.path.join(tmp, "apex_payload.img")
            with open(payload, "wb") as f:
                f.write(z.read("apex_payload.img"))
            dest = os.path.join(d, name)
            shutil.rmtree(dest, ignore_errors=True)
            ext4_extract(payload, dest)
            os.unlink(payload)
            os.unlink(path)
            count += 1
    log("flattened %d APEXes" % count)


# --------------------------------------------------------------------------
# Trimming
# --------------------------------------------------------------------------

# Apps that make no sense in the container (phone, radio, camera...) or are
# pure extras. Removing them does not break the framework.
REMOVE_APPS = """
BasicDreams Bluetooth BluetoothMidiService BookmarkProvider BuiltInPrintService
Calendar Camera2 CarrierDefaultApp CellBroadcastLegacyApp CompanionDeviceManager
Contacts CtsShimPrebuilt CtsShimPrivPrebuilt DeskClock Dialer DisplayCutoutEmulation
DynamicSystemInstallationService EasterEgg EmergencyInfo Gallery2 ImsServiceEntitlement
LiveWallpapersPicker ManagedProvisioning MmsService MtpService Music MusicFX NfcNci
OneTimeInitializer PacProcessor PhotoTable PrintRecommendationService QuickSearchBox
SecureElement SimAppDialog Stk Tag TeleService Traceur WallpaperBackup messaging
CarrierConfig CarrierSetup EmergencyInfo SharedStorageBackup Telecom StorageManager
StatementService WallpaperPicker SettingsIntelligence PrintSpooler CameraExtensionsProxy
CallLogBackup ProxyHandler
""".split()

# Removed unless --keep-webview: ~160 MB unpacked, ~75 MB in rootfs.7z. The
# system runs without it; apps that embed a WebView do not.
WEBVIEW_APPS = ["webview", "WebViewGoogle"]

# APEXes without boot classpath jars that the container does not need.
REMOVE_APEXES = ["com.android.cellbroadcast", "com.android.apex.cts.shim"]

# Emulator vendor HAL services kept (by binary name). Everything else in
# /vendor/bin/hw goes, with its init script and VINTF entries.
KEEP_VENDOR_HALS = """
android.hardware.graphics.composer@2.4-service
android.hardware.health@2.1-service
android.hardware.gatekeeper@1.0-service.software
android.hardware.keymaster@4.1-service
android.hardware.power-service.example
android.hardware.audio.service
android.hardware.lights-service.example
android.hardware.vibrator-service.example
android.hardware.drm@1.0-service
android.hardware.drm@1.4-service.clearkey
android.hardware.cas@1.2-service
android.hardware.identity-service.example
android.hardware.thermal@2.0-service.mock
android.hardware.power.stats@1.0-service.mock
""".split()

# HAL names (VINTF) that must disappear with the removed services.
REMOVE_VINTF_HALS = """
android.hardware.atrace android.hardware.authsecret android.hardware.biometrics.face
android.hardware.biometrics.fingerprint android.hardware.bluetooth
android.hardware.bluetooth.audio android.hardware.camera.provider
android.hardware.contexthub android.hardware.dumpstate android.hardware.gnss
android.hardware.health.storage android.hardware.input.classifier
android.hardware.media.c2 android.hardware.neuralnetworks android.hardware.radio
android.hardware.radio.config android.hardware.rebootescrow android.hardware.sensors
android.hardware.soundtrigger android.hardware.usb android.hardware.wifi
android.hardware.wifi.hostapd android.hardware.wifi.supplicant
""".split()


def rm(path):
    if os.path.islink(path) or os.path.isfile(path):
        os.unlink(path)
    elif os.path.isdir(path):
        shutil.rmtree(path)


def drop_old_vndk(root):
    """VNDK snapshots for older vendors: our vendor uses the current VNDK."""
    sysd = os.path.join(root, "system")
    for d in ("system_ext/apex", "apex"):
        p = os.path.join(sysd, d)
        if os.path.isdir(p):
            for fn in os.listdir(p):
                if re.match(r"com\.android\.vndk\.v\d+", fn):
                    rm(os.path.join(p, fn))


def build_props(sysd):
    props = {}
    for rel in ("build.prop", "product/etc/build.prop", "product/build.prop",
                "system_ext/etc/build.prop"):
        p = os.path.join(sysd, rel)
        if os.path.isfile(p):
            for line in open(p, errors="replace"):
                if "=" in line and not line.startswith("#"):
                    k, v = line.rstrip("\n").split("=", 1)
                    props[k.strip()] = v.strip()
    return props


def trim_sounds(sysd):
    """Keeps only the default ringtone, notification and alarm sounds."""
    props = build_props(sysd)
    keep = {props.get(k) for k in ("ro.config.ringtone", "ro.config.notification_sound",
                                   "ro.config.alarm_alert")} - {None}
    removed = 0
    for part in ("product/media/audio", "media/audio"):
        for kind in ("ringtones", "notifications", "alarms"):
            d = os.path.join(sysd, part, kind)
            if not os.path.isdir(d):
                continue
            files = sorted(os.listdir(d))
            # Always leave one sound of each kind (some have no default prop).
            fallback = set() if keep & set(files) else set(files[:1])
            for fn in files:
                if fn not in keep and fn not in fallback:
                    rm(os.path.join(d, fn))
                    removed += 1
    log("removed %d optional sounds (kept %s)" % (removed, ", ".join(sorted(keep))))


def trim_system(root, keep_webview):
    sysd = os.path.join(root, "system")
    for apex in REMOVE_APEXES:
        rm(os.path.join(sysd, "apex", apex))
    remove_apps = set(REMOVE_APPS) | (set() if keep_webview else set(WEBVIEW_APPS))
    # 64-bit only: the twoyi bionic is LP64 only.
    rm(os.path.join(sysd, "lib"))
    for b in ("linker", "linker_asan", "crash_dump32"):
        rm(os.path.join(sysd, "apex", "com.android.runtime", "bin", b))
    for b in ("app_process32", "linker", "linker_asan", "bootstrap/linker",
              "bootstrap/linker_asan", "linker_hwasan", "crash_dump32"):
        rm(os.path.join(sysd, "bin", b))
    for dirpath, dirnames, _ in os.walk(root):
        for dn in list(dirnames):
            full = os.path.join(dirpath, dn)
            # APEX "lib" dirs and app "lib/arm" dirs hold 32-bit code.
            if (dn == "lib" and "/apex/" in full) or (dn == "arm" and dirpath.endswith("/lib")):
                rm(full)
                dirnames.remove(dn)
    # The GSI also carries a flattened copy of every APEX in system_ext/apex
    # (for vendors without apexd); we use the system/apex one.
    if os.path.isdir(os.path.join(sysd, "apex", "com.android.runtime")):
        rm(os.path.join(sysd, "system_ext", "apex"))
    # GSI safety net for vendors without BOARD_VNDK_VERSION (reboots to the
    # bootloader); our vendor declares ro.vndk.version=32.
    rm(os.path.join(sysd, "system_ext", "etc", "init", "init.vndk-nodef.rc"))
    # 32-bit boot image and odex files.
    for dirpath, dirnames, _ in os.walk(sysd):
        for dn in list(dirnames):
            if dn == "arm" and os.path.basename(dirpath) in ("framework", "javalib", "oat"):
                rm(os.path.join(dirpath, dn))
                dirnames.remove(dn)
    # Fonts: Roboto, monospace, CJK (Sans), emoji and symbols. Missing
    # families are skipped by the framework (SystemFonts.java).
    fonts = os.path.join(sysd, "fonts")
    keep = re.compile(r"^(Roboto|DroidSansMono|NotoSansCJK|NotoColorEmoji|NotoSansSymbols)")
    if os.path.isdir(fonts):
        for fn in os.listdir(fonts):
            if not keep.match(fn):
                rm(os.path.join(fonts, fn))
    trim_sounds(sysd)
    removed = 0
    for part in ("", "system_ext", "product"):
        for kind in ("app", "priv-app"):
            d = os.path.join(sysd, part, kind)
            if not os.path.isdir(d):
                continue
            for app in os.listdir(d):
                if app in remove_apps:
                    rm(os.path.join(d, app))
                    removed += 1
    log("removed %d apps and all 32-bit code" % removed)


def vintf_hal_names(path):
    try:
        tree = ET.parse(path)
    except ET.ParseError:
        return set()
    return {h.findtext("name") for h in tree.getroot().iter("hal")}


def elf_needed(path):
    """DT_NEEDED entries of an ELF file (empty for non-ELF files)."""
    try:
        with open(path, "rb") as f:
            if f.read(4) != b"\x7fELF":
                return None
    except OSError:
        return None
    out = subprocess.run(["readelf", "-d", path], capture_output=True, text=True).stdout
    return re.findall(r"\(NEEDED\)\s+Shared library: \[([^\]]+)\]", out)


def prune_vendor_libs(vend):
    """Removes /vendor/lib64/*.so that nothing left in /vendor links to.

    Roots are every ELF file outside the top level of /vendor/lib64 (HAL
    binaries, hw/, egl/, soundfx/... modules, which are dlopen()ed)."""
    lib64 = os.path.join(vend, "lib64")
    top = {fn for fn in os.listdir(lib64) if fn.endswith(".so")
           and os.path.isfile(os.path.join(lib64, fn))}
    needed = set()
    queue = []
    for dirpath, _, files in os.walk(vend):
        for fn in files:
            full = os.path.join(dirpath, fn)
            if dirpath == lib64 and fn in top:
                continue
            deps = elf_needed(full)
            if deps:
                queue.extend(deps)
    while queue:
        lib = queue.pop()
        if lib in needed:
            continue
        needed.add(lib)
        if lib in top:
            queue.extend(elf_needed(os.path.join(lib64, lib)) or [])
    removed = sorted(top - needed)
    for fn in removed:
        rm(os.path.join(lib64, fn))
    log("removed %d unused vendor libraries" % len(removed))


def trim_vendor(root):
    vend = os.path.join(root, "vendor")
    hw = os.path.join(vend, "bin", "hw")
    removed_bins = set()
    for b in os.listdir(hw):
        if b not in KEEP_VENDOR_HALS:
            removed_bins.add("/vendor/bin/hw/" + b)
            rm(os.path.join(hw, b))
    # Non-HAL vendor daemons of the emulator (qemu props, radio, wifi...).
    for b in ("qemu-props", "qemu-device-state", "qemu-adb-keys", "bt_vhci_forwarder",
              "dhcpclient", "init.ranchu-core.sh", "init.ranchu-net.sh", "mac80211_create_radios",
              "boringssl_self_test64", "boringssl_self_test32", "install-recovery.sh"):
        p = os.path.join(vend, "bin", b)
        if os.path.exists(p):
            removed_bins.add("/vendor/bin/" + b)
            rm(p)
    # Init scripts whose services are gone.
    for d in (os.path.join(vend, "etc", "init"), os.path.join(vend, "etc", "init", "hw")):
        if not os.path.isdir(d):
            continue
        for fn in os.listdir(d):
            p = os.path.join(d, fn)
            if not fn.endswith(".rc") or not os.path.isfile(p):
                continue
            text = open(p, errors="replace").read()
            execs = set(re.findall(r"^service\s+\S+\s+(\S+)", text, re.M))
            if fn.startswith("init.ranchu") or (execs and execs <= removed_bins | {"/system/bin/logcat"}):
                rm(p)
    # Address-space based graphics of the emulator: replaced by twoyi's.
    for p in ("lib64/hw/android.hardware.graphics.mapper@3.0-impl-ranchu.so",
              "lib64/hw/vulkan.ranchu.so",
              "etc/init/android.hardware.graphics.allocator@3.0-service.rc"):
        rm(os.path.join(vend, p))
    # HAL modules of removed services, and ANGLE (we use the emulation EGL).
    hwlib = os.path.join(vend, "lib64", "hw")
    for fn in os.listdir(hwlib):
        if re.match(r"(camera|fingerprint|vulkan|android\.hardware\.(camera|sensors|soundtrigger|bluetooth|gnss))", fn):
            rm(os.path.join(hwlib, fn))
    egl = os.path.join(vend, "lib64", "egl")
    for fn in os.listdir(egl):
        if "angle" in fn:
            rm(os.path.join(egl, fn))

    # VINTF: drop removed HALs and the allocator/mapper 3.0 entries.
    vintf = os.path.join(vend, "etc", "vintf")
    frag_dir = os.path.join(vintf, "manifest")
    if os.path.isdir(frag_dir):
        for fn in os.listdir(frag_dir):
            p = os.path.join(frag_dir, fn)
            if vintf_hal_names(p) & set(REMOVE_VINTF_HALS):
                rm(p)
    main = os.path.join(vintf, "manifest.xml")
    if os.path.exists(main):
        tree = ET.parse(main)
        rootel = tree.getroot()
        for hal in list(rootel.findall("hal")):
            name = hal.findtext("name")
            version = hal.findtext("version") or ""
            if name in REMOVE_VINTF_HALS or (
                    name in ("android.hardware.graphics.allocator",
                             "android.hardware.graphics.mapper") and version.startswith("3.")):
                rootel.remove(hal)
        tree.write(main, encoding="utf-8", xml_declaration=False)
    log("vendor trimmed to %d HAL services" % len(os.listdir(hw)))


# --------------------------------------------------------------------------
# Installing the twoyi parts
# --------------------------------------------------------------------------

def install_mods(root, mods):
    n = 0
    for line in open(os.path.join(ROM_DIR, "mods", "install.txt")):
        rel = line.strip()
        if not rel or rel.startswith("#"):
            continue
        src = os.path.join(mods, rel)
        if not os.path.isfile(src):
            sys.exit("missing mod: %s" % src)
        dst = os.path.join(root, rel)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        if os.path.islink(dst):
            os.unlink(dst)
        shutil.copy2(src, dst)
        n += 1
    log("installed %d twoyi modules" % n)


def install_overlay(root, overlay, vbinder):
    for lib in ("libvbinder.so", "libvhwbinder.so"):
        src = os.path.join(vbinder, lib)
        if not os.path.isfile(src):
            sys.exit("missing %s (run fetch-base.sh)" % src)
        shutil.copy2(src, os.path.join(root, "system", "lib64", lib))
    vend = os.path.join(root, "vendor")
    for dirpath, _, files in os.walk(os.path.join(overlay, "etc")):
        for fn in files:
            src = os.path.join(dirpath, fn)
            dst = os.path.join(vend, os.path.relpath(src, overlay))
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            shutil.copy2(src, dst)
    with open(os.path.join(vend, "build.prop"), "a") as f:
        f.write(open(os.path.join(overlay, "twoyi.prop")).read())


def check_links(root):
    """Warns about vendor ELF files whose libraries are nowhere to be found."""
    search = [os.path.join(root, p) for p in (
        "vendor/lib64", "vendor/lib64/hw", "system/lib64",
        "system/apex/com.android.vndk.v32/lib64", "system/apex/com.android.runtime/lib64/bionic")]
    have = set()
    for d in search:
        if os.path.isdir(d):
            have.update(os.listdir(d))
    missing = {}
    for dirpath, _, files in os.walk(os.path.join(root, "vendor")):
        for fn in files:
            for dep in elf_needed(os.path.join(dirpath, fn)) or []:
                if dep not in have:
                    missing.setdefault(dep, []).append(os.path.relpath(os.path.join(dirpath, fn), root))
    for dep, users in sorted(missing.items()):
        log("warning: %s (needed by %s) is missing" % (dep, ", ".join(users[:3])))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--gsi", required=True)
    ap.add_argument("--emulator", required=True)
    ap.add_argument("--mods", required=True)
    ap.add_argument("--vbinder", required=True)
    ap.add_argument("--overlay", default=os.path.join(ROM_DIR, "vendor"))
    ap.add_argument("--out", required=True)
    ap.add_argument("--keep-webview", action="store_true",
                    help="keep the WebView (rootfs.7z grows by ~75 MB)")
    a = ap.parse_args()

    if os.path.exists(a.out):
        shutil.rmtree(a.out)
    os.makedirs(a.out)
    with tempfile.TemporaryDirectory(dir=os.path.dirname(os.path.abspath(a.out))) as tmp:
        log("extracting the GSI")
        with zipfile.ZipFile(a.gsi) as z:
            z.extract("system.img", tmp)
        ext4_extract(unsparse(os.path.join(tmp, "system.img"), tmp), a.out)
        rm(os.path.join(tmp, "system.img"))

        log("extracting the emulator vendor partition")
        with zipfile.ZipFile(a.emulator) as z:
            name = next(n for n in z.namelist() if n.endswith("/vendor.img"))
            with z.open(name) as src, open(os.path.join(tmp, "vendor.img"), "wb") as dst:
                shutil.copyfileobj(src, dst)
        vimg = gpt_first_partition(unsparse(os.path.join(tmp, "vendor.img"), tmp), tmp)
        rm(os.path.join(a.out, "vendor"))
        ext4_extract(vimg, os.path.join(a.out, "vendor"))

        drop_old_vndk(a.out)
        log("flattening APEXes")
        flatten_apexes(a.out, tmp)
        trim_system(a.out, a.keep_webview)
        trim_vendor(a.out)
        install_mods(a.out, a.mods)
        install_overlay(a.out, a.overlay, a.vbinder)
        prune_vendor_libs(os.path.join(a.out, "vendor"))
        check_links(a.out)
    log("rootfs assembled in %s" % a.out)


if __name__ == "__main__":
    main()
