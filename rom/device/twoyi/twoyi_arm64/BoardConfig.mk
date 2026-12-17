# twoyi Android 12 guest: runs as an app on an arm64 Android host, so there is
# no kernel, bootloader, recovery or real partition here. The build output
# directories (system/, vendor/) are packed into rootfs.7z by
# rom/scripts/pack-rootfs.sh.

TARGET_ARCH := arm64
TARGET_ARCH_VARIANT := armv8-a
TARGET_CPU_VARIANT := generic
TARGET_CPU_ABI := arm64-v8a
# 64-bit only: no 32-bit userspace at all (smaller, and the twoyi bionic
# support is LP64 only).
TARGET_SUPPORTS_64_BIT_APPS := true

TARGET_BOARD_PLATFORM := twoyi
TARGET_BOOTLOADER_BOARD_NAME := twoyi
TARGET_NO_BOOTLOADER := true
TARGET_NO_KERNEL := true
TARGET_NO_RECOVERY := true
BOARD_USES_RECOVERY_AS_BOOT :=
BOARD_BUILD_SYSTEM_ROOT_IMAGE := false
TARGET_SKIP_OTA_PACKAGE := true

# Images are only a by-product; let the build size them automatically.
TARGET_USERIMAGES_USE_EXT4 := true
BOARD_SYSTEMIMAGE_FILE_SYSTEM_TYPE := ext4
BOARD_VENDORIMAGE_FILE_SYSTEM_TYPE := ext4
TARGET_COPY_OUT_VENDOR := vendor
BOARD_FLASH_BLOCK_SIZE := 512

# No apexd in the sandbox (it needs mount): ship flattened APEXes, linked
# into /apex by pack-rootfs.sh.
TARGET_FLATTEN_APEX := true

BOARD_VNDK_VERSION := current

# Graphics: goldfish-opengl guest drivers talking to the host-side
# libOpenglRender.so of the twoyi app over the /opengles unix socket.
BUILD_EMULATOR_OPENGL := true
BUILD_EMULATOR_OPENGL_DRIVER := true
USE_OPENGL_RENDERER := true
TARGET_USES_HWC2 := true
NUM_FRAMEBUFFER_SURFACE_BUFFERS := 3

# SELinux is not enforced in the container (the host's policy applies to the
# whole app), but the build still needs a policy for file_contexts &
# friends.
BOARD_SEPOLICY_DIRS += device/twoyi/twoyi_arm64/sepolicy
SELINUX_IGNORE_NEVERALLOWS := true

DEVICE_MANIFEST_FILE := device/twoyi/twoyi_arm64/manifest.xml

# Smaller system: only the boot image and system server are compiled ahead
# of time; apps are verified/JIT-compiled on the device.
WITH_DEXPREOPT := true
WITH_DEXPREOPT_BOOT_IMG_AND_SYSTEM_SERVER_ONLY := true
DONT_DEXPREOPT_PREBUILTS := true

# The guest does not do audio routing, Bluetooth, Wi-Fi, telephony or NFC.
BOARD_HAVE_BLUETOOTH := false
BOARD_WLAN_DEVICE :=
WPA_SUPPLICANT_VERSION :=

BUILD_BROKEN_DUP_RULES := true
BUILD_BROKEN_ELF_PREBUILT_PRODUCT_COPY_FILES := true
