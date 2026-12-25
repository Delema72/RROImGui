
ARCHS = arm64 arm64e
TARGET = iphone:clang:latest:15.0
INSTALL_TARGET_PROCESSES = RRO

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = RROImGui

RROImGui_FILES = $(shell find src -path 'src/imgui' -prune -o \( -name '*.mm' -o -name '*.m' -o -name '*.cpp' \) -print)

RROImGui_FILES += src/imgui/imgui.cpp
RROImGui_FILES += src/imgui/imgui_draw.cpp
RROImGui_FILES += src/imgui/imgui_tables.cpp
RROImGui_FILES += src/imgui/imgui_widgets.cpp
RROImGui_FILES += src/imgui/backends/imgui_impl_metal.mm

RROImGui_CFLAGS = -O2 \
    -Wno-deprecated-declarations \
    -Wno-nullability-completeness \
    -Isrc \
    -Isrc/imgui \
    -Isrc/imgui/backends

RROImGui_OBJCFLAGS = -fobjc-arc
RROImGui_CCFLAGS = -std=c++17 -Wno-error=nontrivial-memcall

RROImGui_FRAMEWORKS = UIKit Metal MetalKit QuartzCore Foundation
RROImGui_LIBRARIES = substrate

include $(THEOS_MAKE_PATH)/tweak.mk
