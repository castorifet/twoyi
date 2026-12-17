# twoyi Android 12 guest ROM (arm64 only).
PRODUCT_MAKEFILES := \
    $(LOCAL_DIR)/twoyi_arm64.mk

COMMON_LUNCH_CHOICES := \
    twoyi_arm64-user \
    twoyi_arm64-userdebug
