ROOT ?= $(abspath ../..)
MIN_MACOS ?= 15.0
OUT ?= $(ROOT)/dist/gluon/lib
BUILD_DIR ?= $(ROOT)/build/overlay-shim
HOST_ARCH := $(shell uname -m)
DYLIB ?= $(BUILD_DIR)/$(HOST_ARCH).dylib

C_SRCS := $(wildcard *.c)
M_SRCS := $(wildcard *.m)
HDRS := $(wildcard *.h) $(wildcard $(ROOT)/components/shared/*.h)

COMMON_FLAGS := -mmacosx-version-min=$(MIN_MACOS) -Werror=unguarded-availability-new -O2 \
	-Wall -Wextra -Werror -I. -I$(ROOT)/components/shared
OBJC_FLAGS := $(COMMON_FLAGS) -fobjc-arc
FRAMEWORKS := -framework Metal -framework QuartzCore -framework AppKit -framework OpenGL \
	-framework CoreGraphics -framework CoreFoundation -framework Foundation
DYLIB_FLAGS := $(OBJC_FLAGS) -dynamiclib -fvisibility=hidden \
	-Wl,-exported_symbol,_gluon_overlay_shim_install \
	-Wl,-exported_symbol,_gluon_overlay_shim_set_active \
	-install_name @rpath/libgluon_overlay_shim.dylib $(FRAMEWORKS)

POLICY_TEST_SRCS := overlay_policy.c metal3_trigger_state.c interpose.c overlay_log.c tests/overlay_policy_test.c
OBJC_TEST_SRCS := objc_hook.m metal3_trigger.m metal3_trigger_state.c metal4_bridge.m \
	overlay_policy.c opengl_present.m overlay_log.c interpose.c tests/overlay_objc_test.m

.PHONY: all test clean

all: $(OUT)/libgluon_overlay_shim.dylib

$(BUILD_DIR)/%.dylib: $(C_SRCS) $(M_SRCS) $(HDRS)
	mkdir -p $(BUILD_DIR)
	clang -arch $* $(DYLIB_FLAGS) -o $@ $(C_SRCS) $(M_SRCS)

$(OUT)/libgluon_overlay_shim.dylib: $(BUILD_DIR)/arm64.dylib $(BUILD_DIR)/x86_64.dylib
	mkdir -p $(OUT)
	lipo -create $^ -output $@
	codesign -f -s - $@ >/dev/null 2>&1

test: $(BUILD_DIR)/overlay_policy_test $(BUILD_DIR)/overlay_objc_test $(BUILD_DIR)/overlay_rtld_test $(DYLIB)
	$(BUILD_DIR)/overlay_policy_test
	$(BUILD_DIR)/overlay_objc_test
	$(BUILD_DIR)/overlay_rtld_test $(DYLIB)

$(BUILD_DIR)/overlay_policy_test: $(POLICY_TEST_SRCS) $(HDRS)
	mkdir -p $(BUILD_DIR)
	clang -arch $(HOST_ARCH) $(COMMON_FLAGS) -o $@ $(POLICY_TEST_SRCS)

$(BUILD_DIR)/overlay_objc_test: $(OBJC_TEST_SRCS) $(HDRS)
	mkdir -p $(BUILD_DIR)
	clang -arch $(HOST_ARCH) $(OBJC_FLAGS) $(FRAMEWORKS) -o $@ $(OBJC_TEST_SRCS)

$(BUILD_DIR)/overlay_rtld_test: tests/overlay_rtld_test.c $(HDRS)
	mkdir -p $(BUILD_DIR)
	clang -arch $(HOST_ARCH) $(COMMON_FLAGS) -o $@ tests/overlay_rtld_test.c

clean:
	rm -rf $(BUILD_DIR)
