# Board hardware config for Xiaomi Redmi 9 (lancelot)
# DRAFT: the HakiOS kernel has no MediaTek platform yet (docs/ROADMAP.md, phase 3).
include device/common/HakiOSConfig.mk

TARGET_BOARD_PLATFORM := mt6768
TARGET_BOOTLOADER_BOARD_NAME := lancelot
TARGET_SOC := mt6768
TARGET_SOC_VENDOR := mediatek
TARGET_DEVICE_DIR := device/xiaomi/lancelot
TARGET_DEFAULT_DEFCONFIG := phone_first

BOARD_BOOTIMG_HEADER_VERSION := 2
BOARD_KERNEL_PAGESIZE := 2048
# BOARD_FRAMEBUFFER_BASE: unknown until the loader runs on the phone (docs/ROADMAP.md, phase 2)
BOARD_DISPLAY_WIDTH := 1080
BOARD_DISPLAY_HEIGHT := 2340
# Mali-G52: the Arcturus engine is Adreno-only, so Darwin draws in software (gpu=0)
BOARD_USES_ARCTURUS_ENGINE := false
