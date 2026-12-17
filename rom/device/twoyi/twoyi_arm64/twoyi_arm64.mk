#
# twoyi Android 12 guest ROM.
#
# A deliberately small handheld system: framework + SystemUI + Settings +
# launcher + keyboard + WebView, without telephony, Bluetooth, Wi-Fi, NFC,
# camera, printing or Google-less filler apps. Target size (packed rootfs.7z)
# is roughly 175-225 MB; see rom/README.md.
#

$(call inherit-product, $(SRC_TARGET_DIR)/product/core_64_bit_only.mk)
$(call inherit-product, device/twoyi/twoyi_arm64/twoyi_base_system.mk)
$(call inherit-product, $(SRC_TARGET_DIR)/product/base_system_ext.mk)
$(call inherit-product, $(SRC_TARGET_DIR)/product/base_vendor.mk)
$(call inherit-product, $(SRC_TARGET_DIR)/product/base_product.mk)
$(call inherit-product, $(SRC_TARGET_DIR)/product/emulated_storage.mk)
$(call inherit-product, $(SRC_TARGET_DIR)/product/languages_default.mk)
$(call inherit-product-if-exists, frameworks/native/build/phone-xhdpi-2048-dalvik-heap.mk)

# Fonts: framework defaults + Roboto, plus CJK (zh-TW/zh-CN/ja/ko) and
# emoji. The remaining Noto scripts are left out to save ~40 MB.
$(call inherit-product-if-exists, frameworks/base/data/fonts/fonts.mk)
$(call inherit-product-if-exists, external/roboto-fonts/fonts.mk)
PRODUCT_PACKAGES += \
    NotoSansCJK-Regular.ttc \
    NotoColorEmoji.ttf \
    NotoSansSymbols-Regular-Subsetted.ttf \
    NotoSansSymbols-Regular-Subsetted2.ttf

PRODUCT_NAME := twoyi_arm64
PRODUCT_DEVICE := twoyi_arm64
PRODUCT_BRAND := Android
PRODUCT_MODEL := Twoyi
PRODUCT_MANUFACTURER := twoyi

# Old enough that the passthrough gralloc 2.0 HALs are still allowed.
PRODUCT_SHIPPING_API_LEVEL := 28
PRODUCT_USE_DYNAMIC_PARTITIONS := false
PRODUCT_BUILD_RECOVERY_IMAGE := false
PRODUCT_BUILD_BOOT_IMAGE := false
PRODUCT_BUILD_VENDOR_BOOT_IMAGE := false
PRODUCT_BUILD_SUPER_PARTITION := false
PRODUCT_BUILD_USERDATA_IMAGE := false
PRODUCT_BUILD_CACHE_IMAGE := false
PRODUCT_BUILD_RAMDISK_IMAGE := false

PRODUCT_SOONG_NAMESPACES += \
    device/generic/goldfish-opengl

PRODUCT_AAPT_CONFIG := normal
PRODUCT_AAPT_PREF_CONFIG := xhdpi
PRODUCT_CHARACTERISTICS := default

# ---------------------------------------------------------------------------
# Apps: the smallest set that still makes a usable phone UI.
# ---------------------------------------------------------------------------
PRODUCT_PACKAGES += \
    Launcher3QuickStep \
    SystemUI \
    Settings \
    SettingsIntelligence \
    LatinIME \
    DocumentsUI \
    ExternalStorageProvider \
    DownloadProviderUi \
    UserDictionaryProvider \
    BlockedNumberProvider \
    KeyChain \
    CertInstaller \
    InputDevices \
    FusedLocation \
    VpnDialogs \
    PrintSpooler \
    StorageManager \
    webview \
    librs_jni \
    cameraserver \
    clatd \
    screenrecord

# Allow the launcher, Settings and friends their privileged permissions.
PRODUCT_PACKAGES += \
    privapp_whitelist_com.android.launcher3 \
    privapp_whitelist_com.android.settings

# ---------------------------------------------------------------------------
# Vendor: graphics (goldfish-opengl over the twoyi socket) and software HALs.
# ---------------------------------------------------------------------------
PRODUCT_PACKAGES += \
    libEGL_emulation \
    libGLESv1_CM_emulation \
    libGLESv2_emulation \
    libGLESv1_enc \
    libGLESv2_enc \
    lib_renderControl_enc \
    libOpenglCodecCommon \
    libOpenglSystemCommon \
    gralloc.twoyi \
    hwcomposer.ranchu \
    android.hardware.graphics.allocator@2.0-impl \
    android.hardware.graphics.allocator@2.0-service \
    android.hardware.graphics.mapper@2.0-impl-2.1 \
    android.hardware.graphics.composer@2.4-service \
    android.hardware.health@2.1-impl \
    android.hardware.health@2.1-service \
    android.hardware.power-service.example \
    android.hardware.security.keymint-service \
    android.hardware.gatekeeper@1.0-service.software \
    android.hardware.audio.service \
    android.hardware.audio@7.0-impl \
    android.hardware.audio.effect@7.0-impl \
    audio.primary.default \
    audio.r_submix.default \
    android.hardware.media.omx@1.0-service \
    twoyi_prebuilt_vbinder \
    twoyi_prebuilt_vhwbinder

PRODUCT_COPY_FILES += \
    device/twoyi/twoyi_arm64/init/init.twoyi.rc:$(TARGET_COPY_OUT_VENDOR)/etc/init/hw/init.twoyi.rc \
    device/twoyi/twoyi_arm64/init/ueventd.twoyi.rc:$(TARGET_COPY_OUT_VENDOR)/etc/ueventd.rc \
    device/twoyi/twoyi_arm64/init/fstab.twoyi:$(TARGET_COPY_OUT_VENDOR)/etc/fstab.twoyi \
    device/twoyi/twoyi_arm64/audio/audio_policy_configuration.xml:$(TARGET_COPY_OUT_VENDOR)/etc/audio_policy_configuration.xml \
    frameworks/av/services/audiopolicy/config/r_submix_audio_policy_configuration.xml:$(TARGET_COPY_OUT_VENDOR)/etc/r_submix_audio_policy_configuration.xml \
    frameworks/av/services/audiopolicy/config/audio_policy_volumes.xml:$(TARGET_COPY_OUT_VENDOR)/etc/audio_policy_volumes.xml \
    frameworks/av/services/audiopolicy/config/default_volume_tables.xml:$(TARGET_COPY_OUT_VENDOR)/etc/default_volume_tables.xml \
    frameworks/av/media/libeffects/data/audio_effects.xml:$(TARGET_COPY_OUT_VENDOR)/etc/audio_effects.xml \
    frameworks/native/data/etc/android.hardware.touchscreen.multitouch.jazzhand.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.touchscreen.multitouch.jazzhand.xml \
    frameworks/native/data/etc/android.software.app_widgets.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.software.app_widgets.xml \
    frameworks/native/data/etc/android.software.webview.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.software.webview.xml \
    frameworks/native/data/etc/handheld_core_hardware.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/handheld_core_hardware.xml

DEVICE_PACKAGE_OVERLAYS += device/twoyi/twoyi_arm64/overlay

# ---------------------------------------------------------------------------
# Properties.
# ---------------------------------------------------------------------------
PRODUCT_VENDOR_PROPERTIES += \
    ro.hardware.egl=emulation \
    ro.hardware.gralloc=twoyi \
    ro.hardware.hwcomposer=ranchu \
    ro.boot.qemu.gltransport=twoyi \
    ro.opengles.version=196608 \
    debug.hwui.renderer=opengl \
    debug.sf.nobootanimation=1 \
    ro.zygote=zygote64 \
    ro.twoyi.version=12 \
    ro.twoyi.skip_services=ueventd,apexd,apexd-bootstrap,apexd-snapshotde,odsign,update_verifier,update_verifier_nonencrypted,boringssl_self_test*,bootstat,console,watchdogd,charger,adbd,llkd*,storaged,iorapd,traced,traced_probes,traced_perf,heapprofd,perfetto_*,gsid,snapuserd,wificond,mdnsd,mtpd,racoon,usbd,bpfloader,update_engine,lpdumpd \
    persist.sys.fuse=false \
    persist.sys.zram_enabled=0 \
    ro.config.low_ram=false \
    ro.lmk.use_psi=false \
    ro.sf.lcd_density=320 \
    ro.setupwizard.mode=DISABLED \
    ro.lockscreen.disable.default=true \
    ro.apex.updatable=false \
    ro.twoyi.nowait_props=apexd.status,odsign.key.done,odsign.verification.done \
    ro.logd.size=1M \
    ro.crypto.state=unsupported \
    persist.traced.enable=0

PRODUCT_SYSTEM_PROPERTIES += \
    dalvik.vm.dex2oat-threads=2 \
    dalvik.vm.image-dex2oat-threads=2 \
    dalvik.vm.usejit=true \
    pm.dexopt.first-boot=verify \
    pm.dexopt.boot-after-ota=verify \
    pm.dexopt.install=verify \
    ro.boot.hardware=twoyi \
    ro.kernel.qemu=0 \
    net.dns1=8.8.8.8 \
    net.dns2=1.1.1.1

PRODUCT_MINIMIZE_JAVA_DEBUG_INFO := true
PRODUCT_ART_TARGET_INCLUDE_DEBUG_BUILD := false
