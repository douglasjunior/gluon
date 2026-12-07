include ../native.mk

OUT ?= $(ROOT)/dist/gluon/lib
BUILD_DIR ?= $(ROOT)/build/overlay-glfix

CFLAGS := -mmacosx-version-min=$(MIN_MACOS) -O2 $(WARNINGS)
DYLIB_FLAGS := $(CFLAGS) -dynamiclib -fvisibility=hidden -Wl,-exported_symbols_list,/dev/null \
	-install_name @rpath/libgluon_overlay_glfix.dylib

.PHONY: all tidy clean

all: $(OUT)/libgluon_overlay_glfix.dylib

$(BUILD_DIR)/%.dylib: overlay_glfix.c $(MAKE_DEPS)
	mkdir -p $(BUILD_DIR)
	clang -arch $* $(DYLIB_FLAGS) -o $@ overlay_glfix.c

$(OUT)/libgluon_overlay_glfix.dylib: $(BUILD_DIR)/arm64.dylib $(BUILD_DIR)/x86_64.dylib
	mkdir -p $(OUT)
	lipo -create $^ -output $@
	codesign -f -s - $@ >/dev/null 2>&1

tidy:
	$(call tidy,overlay_glfix.c,$(CFLAGS))

clean:
	rm -rf $(BUILD_DIR)
