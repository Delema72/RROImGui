ARCHS = arm64 arm64e
TARGET = iphone:clang:latest:15.0
INSTALL_TARGET_PROCESSES = RRO

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = RROImGui
RROImGui_FILES = $(shell find src -name '*.mm' -o -name '*.cpp' -o -name '*.m')
RROImGui_CFLAGS = -fobjc-arc -std=c++17 -O2 -Wno-deprecated-declarations -Wno-nullability-completeness -Isrc -Isrc/imgui -Isrc/imgui/backends
RROImGui_FRAMEWORKS = UIKit Metal MetalKit QuartzCore Foundation
RROImGui_LIBRARIES = substrate

include $(THEOS_MAKE_PATH)/tweak.mk