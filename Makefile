TARGET := iphone:clang:latest:15.0
ARCHS = arm64

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = Clean808
Clean808_FILES = Tweak.x
Clean808_FRAMEWORKS = AudioToolbox CoreAudio AVFoundation UIKit
Clean808_CFLAGS = -fobjc-arc -Wno-deprecated-declarations
Clean808_LDFLAGS = -fuse-ld=lld

include $(THEOS_MAKE_PATH)/tweak.mk
