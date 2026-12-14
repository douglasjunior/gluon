include ../native.mk

OUT ?= $(ROOT)/dist/runtimes/cx/lib
BUILD_DIR ?= $(ROOT)/build/overlay-loader

SRCS := overlay_loader_entry.c overlay_loader.c $(GLUON_LOG_SRC)
CFLAGS := -mmacosx-version-min=$(MIN_MACOS) -O2 $(WARNINGS) -I$(SHARED_DIR)
DYLIB_FLAGS := $(CFLAGS) -dynamiclib -fvisibility=hidden -Wl,-exported_symbols_list,/dev/null \
	-install_name @rpath/libgluon_overlay_loader.dylib

.PHONY: all test standins tidy clean

all: $(OUT)/libgluon_overlay_loader.dylib

$(BUILD_DIR)/%.dylib: $(SRCS) overlay_loader.h $(SHARED_HEADERS) $(MAKE_DEPS)
	mkdir -p $(BUILD_DIR)
	clang -arch $* $(DYLIB_FLAGS) -o $@ $(SRCS)

$(OUT)/libgluon_overlay_loader.dylib: $(BUILD_DIR)/arm64.dylib $(BUILD_DIR)/x86_64.dylib
	mkdir -p $(OUT)
	lipo -create $^ -output $@
	codesign -f -s - $@ >/dev/null 2>&1

# Stand-ins for Valve's overlay and Gluon's shim, for tests and scripts/smoke.sh. ARCH is the architecture they are
# built for (default: this machine's; smoke.sh passes x86_64 because Wine runs under Rosetta).
ARCH ?= $(HOST_ARCH)
standins: $(BUILD_DIR)/standin_overlay.dylib $(BUILD_DIR)/standin_shim.dylib

$(BUILD_DIR)/standin_overlay.dylib: tests/standin_overlay.c $(MAKE_DEPS)
	mkdir -p $(BUILD_DIR)
	clang -arch $(ARCH) $(CFLAGS) -dynamiclib -o $@ tests/standin_overlay.c

$(BUILD_DIR)/standin_shim.dylib: tests/standin_overlay.c $(MAKE_DEPS)
	mkdir -p $(BUILD_DIR)
	clang -arch $(ARCH) $(CFLAGS) -DSTANDIN_SHIM -dynamiclib -o $@ tests/standin_overlay.c

HOST_DYLIB := $(BUILD_DIR)/$(HOST_ARCH).dylib

# The test inserts the dylib built for this machine, never the one in dist/, into a sample process.
test: standins $(BUILD_DIR)/overlay_loader_test $(BUILD_DIR)/sample_process $(HOST_DYLIB)
	$(BUILD_DIR)/overlay_loader_test $(BUILD_DIR)/standin_overlay.dylib $(BUILD_DIR)/standin_shim.dylib \
		$(HOST_DYLIB) $(BUILD_DIR)/sample_process

$(BUILD_DIR)/sample_process: tests/sample_process.c $(MAKE_DEPS)
	mkdir -p $(BUILD_DIR)
	clang -arch $(HOST_ARCH) $(CFLAGS) -o $@ tests/sample_process.c

TEST_SRCS := overlay_loader.c $(GLUON_LOG_SRC) tests/overlay_loader_test.c

$(BUILD_DIR)/overlay_loader_test: $(TEST_SRCS) overlay_loader.h $(SHARED_HEADERS) $(MAKE_DEPS)
	mkdir -p $(BUILD_DIR)
	clang -arch $(HOST_ARCH) $(CFLAGS) -o $@ $(TEST_SRCS)

tidy:
	$(call tidy,$(SRCS),$(CFLAGS))

clean:
	rm -rf $(BUILD_DIR)
