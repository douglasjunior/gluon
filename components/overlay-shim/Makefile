include ../native.mk

OUT ?= $(ROOT)/dist/gluon/lib
BUILD_DIR ?= $(ROOT)/build/overlay-shim

C_SRCS := $(wildcard *.c) $(MACHO_REBIND_SRC)
M_SRCS := $(wildcard *.m)
HEADERS := $(wildcard *.h) $(SHARED_HEADERS)
INPUTS := $(C_SRCS) $(M_SRCS) $(HEADERS) $(MAKE_DEPS)

CFLAGS := -mmacosx-version-min=$(MIN_MACOS) -Werror=unguarded-availability-new -O2 $(WARNINGS) \
	-I. -I$(SHARED_DIR)
OBJCFLAGS := $(CFLAGS) -fobjc-arc
FRAMEWORKS := -framework Metal -framework QuartzCore -framework AppKit -framework OpenGL \
	-framework CoreGraphics -framework CoreFoundation -framework Foundation
DYLIB_FLAGS := $(OBJCFLAGS) -dynamiclib -fvisibility=hidden \
	-Wl,-exported_symbol,_gluon_overlay_shim_install \
	-Wl,-exported_symbol,_gluon_overlay_shim_set_active \
	-install_name @rpath/libgluon_overlay_shim.dylib $(FRAMEWORKS)

POLICY_TEST_SRCS := overlay_policy.m metal3_trigger_state.c $(MACHO_REBIND_SRC) tests/overlay_policy_test.m
OBJC_TEST_SRCS := objc_hook.m metal3_trigger.m metal3_trigger_state.c metal4_bridge.m \
	overlay_policy.m opengl_present.m overlay_log.c interpose.c $(MACHO_REBIND_SRC) tests/overlay_objc_test.m
HOST_DYLIB := $(BUILD_DIR)/$(HOST_ARCH).dylib

.PHONY: all test tidy clean

all: $(OUT)/libgluon_overlay_shim.dylib

$(BUILD_DIR)/%.dylib: $(INPUTS)
	mkdir -p $(BUILD_DIR)
	clang -arch $* $(DYLIB_FLAGS) -o $@ $(C_SRCS) $(M_SRCS)

$(OUT)/libgluon_overlay_shim.dylib: $(BUILD_DIR)/arm64.dylib $(BUILD_DIR)/x86_64.dylib
	mkdir -p $(OUT)
	lipo -create $^ -output $@
	codesign -f -s - $@ >/dev/null 2>&1

# The load test opens the dylib built for this machine's architecture, never the one in dist/.
test: $(BUILD_DIR)/overlay_policy_test $(BUILD_DIR)/overlay_objc_test $(BUILD_DIR)/overlay_rtld_test $(HOST_DYLIB)
	$(BUILD_DIR)/overlay_policy_test
	$(BUILD_DIR)/overlay_objc_test
	$(BUILD_DIR)/overlay_rtld_test $(HOST_DYLIB)

$(BUILD_DIR)/overlay_policy_test: $(POLICY_TEST_SRCS) $(INPUTS)
	mkdir -p $(BUILD_DIR)
	clang -arch $(HOST_ARCH) $(OBJCFLAGS) $(FRAMEWORKS) -o $@ $(POLICY_TEST_SRCS)

$(BUILD_DIR)/overlay_objc_test: $(OBJC_TEST_SRCS) $(INPUTS)
	mkdir -p $(BUILD_DIR)
	clang -arch $(HOST_ARCH) $(OBJCFLAGS) $(FRAMEWORKS) -o $@ $(OBJC_TEST_SRCS)

$(BUILD_DIR)/overlay_rtld_test: tests/overlay_rtld_test.c $(INPUTS)
	mkdir -p $(BUILD_DIR)
	clang -arch $(HOST_ARCH) $(CFLAGS) -o $@ tests/overlay_rtld_test.c

tidy:
	$(call tidy,$(C_SRCS),$(CFLAGS))
	$(call tidy,$(M_SRCS),$(OBJCFLAGS))

clean:
	rm -rf $(BUILD_DIR)
