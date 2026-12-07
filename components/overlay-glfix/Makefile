ROOT ?= $(abspath ../..)
MIN_MACOS ?= 15.0
OUT ?= $(ROOT)/dist/gluon/lib
BUILD_DIR ?= $(ROOT)/build/overlay-glfix
HOST_ARCH := $(shell uname -m)

DYLIB_FLAGS := -mmacosx-version-min=$(MIN_MACOS) -dynamiclib -O2 -Wall -Wextra -Werror \
	-fvisibility=hidden -Wl,-exported_symbols_list,/dev/null \
	-install_name @rpath/libgluon_overlay_glfix.dylib

.PHONY: all test clean

all: $(OUT)/libgluon_overlay_glfix.dylib

$(BUILD_DIR)/%.dylib: overlay_glfix.c
	mkdir -p $(BUILD_DIR)
	clang -arch $* $(DYLIB_FLAGS) -o $@ overlay_glfix.c

$(OUT)/libgluon_overlay_glfix.dylib: $(BUILD_DIR)/arm64.dylib $(BUILD_DIR)/x86_64.dylib
	mkdir -p $(OUT)
	lipo -create $^ -output $@
	codesign -f -s - $@ >/dev/null 2>&1

test: $(BUILD_DIR)/$(HOST_ARCH).dylib

clean:
	rm -rf $(BUILD_DIR)
