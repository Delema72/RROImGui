ARCHS = arm64 arm64e
TARGET = iphone:clang:latest:15.0
INSTALL_TARGET_PROCESSES = RRO

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = RROImGui
IMGUI_FILES = src/imgui/imgui.cpp \
    src/imgui/imgui_draw.cpp \
    src/imgui/imgui_tables.cpp \
    src/imgui/imgui_widgets.cpp \
    src/imgui/backends/imgui_impl_metal.mm
RROImGui_FILES = $(shell find src -name '*.mm' -o -name '*.m' -o -name '*.cpp' ! -path 'src/imgui/misc/freetype/*')
RROImGui_CFLAGS = -fobjc-arc -std=c++17 -O2 -Wno-deprecated-declarations -Wno-nullability-completeness -Isrc -Isrc/imgui -Isrc/imgui/backends
RROImGui_FRAMEWORKS = UIKit Metal MetalKit QuartzCore Foundation
RROImGui_LIBRARIES = substrate

include $(THEOS_MAKE_PATH)/tweak.mk