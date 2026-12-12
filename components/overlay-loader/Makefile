include ../native.mk

OUT ?= $(ROOT)/dist/gluon/lib
BUILD_DIR ?= $(ROOT)/build/overlay-loader

SRCS := overlay_loader_entry.c overlay_loader.c
CFLAGS := -mmacosx-version-min=$(MIN_MACOS) -O2 $(WARNINGS) -I$(SHARED_DIR)
DYLIB_FLAGS := $(CFLAGS) -dynamiclib -fvisibility=hidden -Wl,-exported_symbols_list,/dev/null \
	-install_name @rpath/libgluon_overlay_loader.dylib

.PHONY: all test standins tidy clean

all: $(OUT)/libgluon_overlay_loader.dylib

$(BUILD_DIR)/%.dylib: $(SRCS) overlay_loader.h $(MAKE_DEPS)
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

# The second run inserts the real dylib into a process the way Gluon does and expects the stand-ins to load in it, and not in a process that runs one of Wine's own programs.
test: standins $(BUILD_DIR)/overlay_loader_test $(BUILD_DIR)/sample_process $(HOST_DYLIB)
	$(BUILD_DIR)/overlay_loader_test $(BUILD_DIR)/standin_overlay.dylib $(BUILD_DIR)/standin_shim.dylib
	rm -f $(BUILD_DIR)/inserted.marker
	GLUON_STANDIN_MARKER=$(BUILD_DIR)/inserted.marker DYLD_INSERT_LIBRARIES=$(HOST_DYLIB) \
		STEAM_DYLD_INSERT_LIBRARIES=$(BUILD_DIR)/standin_overlay.dylib GLUON_OVERLAY_SHIM=$(BUILD_DIR)/standin_shim.dylib \
		$(BUILD_DIR)/sample_process
	grep -c 'sample_process' $(BUILD_DIR)/inserted.marker | grep -qx 3
	grep -q '^shim installed ' $(BUILD_DIR)/inserted.marker
	rm -f $(BUILD_DIR)/helper.marker
	GLUON_STANDIN_MARKER=$(BUILD_DIR)/helper.marker DYLD_INSERT_LIBRARIES=$(HOST_DYLIB) \
		STEAM_DYLD_INSERT_LIBRARIES=$(BUILD_DIR)/standin_overlay.dylib GLUON_OVERLAY_SHIM=$(BUILD_DIR)/standin_shim.dylib \
		$(BUILD_DIR)/sample_process 'C:\windows\system32\explorer.exe'
	test ! -e $(BUILD_DIR)/helper.marker

$(BUILD_DIR)/sample_process: tests/sample_process.c $(MAKE_DEPS)
	mkdir -p $(BUILD_DIR)
	clang -arch $(HOST_ARCH) $(CFLAGS) -o $@ tests/sample_process.c

$(BUILD_DIR)/overlay_loader_test: overlay_loader.c overlay_loader.h tests/overlay_loader_test.c $(SHARED_HEADERS) $(MAKE_DEPS)
	mkdir -p $(BUILD_DIR)
	clang -arch $(HOST_ARCH) $(CFLAGS) -o $@ overlay_loader.c tests/overlay_loader_test.c

tidy:
	$(call tidy,$(SRCS),$(CFLAGS))

clean:
	rm -rf $(BUILD_DIR)
