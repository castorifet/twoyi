# Product used only to compile the twoyi-modified modules (see
# rom/scripts/build-mods.sh). It installs nothing by itself.
$(call inherit-product, $(SRC_TARGET_DIR)/product/core_64_bit_only.mk)
PRODUCT_NAME := twoyi_mods
PRODUCT_DEVICE := twoyi_mods
PRODUCT_BRAND := Android
PRODUCT_MODEL := twoyi
PRODUCT_SHIPPING_API_LEVEL := 31
PRODUCT_SOONG_NAMESPACES += device/generic/goldfish-opengl
