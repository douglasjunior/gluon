include ../native.mk

DIST ?= $(ROOT)/dist/tool
OUT ?= $(DIST)/lib
BUILD_DIR ?= $(ROOT)/build/enabler
DOBBY_LIB ?= $(ROOT)/build/dobby-arm64/libdobby.a

CFLAGS := -arch arm64 -mmacosx-version-min=$(MIN_MACOS) -std=c11 -O2 $(WARNINGS) \
	-I. -I$(ROOT)/components/shared -I$(ROOT)/third_party/dobby/include
DYLIB_FLAGS := $(CFLAGS) -dynamiclib -fvisibility=hidden -Wl,-exported_symbols_list,/dev/null \
	-install_name @rpath/libgluon_enabler.dylib
TEST_FLAGS := $(CFLAGS) -DGLUON_ENABLER_DIR='"$(CURDIR)"' -DGLUON_TEST_TMP='"$(BUILD_DIR)"'

# Side-effect-free code: linked into the dylib, the probe tool and the unit tests.
PURE_SRCS := \
	core/enabler_config.c \
	core/enabler_io.c \
	core/enabler_process.c \
	core/enabler_status.c \
	locator/anchor_db.c \
	locator/arm64_paths.c \
	locator/arm64_values.c \
	locator/macho_identity.c \
	locator/macho_scan.c \
	locator/steamclient_locate.c \
	locator/steamservice_locate.c \
	features/ceg_guids.c \
	features/ceg_servicecall.c \
	features/compat_proto.c \
	features/env_filter.c \
	features/native_build_policy.c \
	features/terminate_policy.c \
	features/compat_webui_layout.c \
	features/webpatch_rules.c

# Code with effects that the unit tests still run (logging, spawning steamservice.exe through a fake launcher).
EFFECT_SRCS := \
	core/crash_guard.c \
	core/enabler_log.c \
	features/ceg_run.c

# Hooks and process-level wiring: only in the dylib.
RUNTIME_SRCS := \
	core/enabler_report.c \
	core/enabler_hooks.c \
	core/enabler_init.c \
	features/feat_ceg_extract.c \
	features/feat_ceg_servicecall.c \
	features/feat_compat_enable.c \
	features/feat_compat_webui.c \
	features/feat_native_build_check.c \
	features/feat_oslist_override.c \
	features/feat_spawn_filter.c \
	features/feat_terminate.c \
	features/feat_webpatch.c \
	features/steamclient_features.c

HEADERS := $(wildcard core/*.h locator/*.h features/*.h) $(SHARED_HEADERS)
PURE_INPUTS := $(PURE_SRCS) $(HEADERS) $(MAKE_DEPS)

.PHONY: all probe test tidy clean

all: $(OUT)/libgluon_enabler.dylib
	mkdir -p $(DIST)/share/gluon/anchors
	cp -f anchors/*.json $(DIST)/share/gluon/anchors/

$(OUT)/libgluon_enabler.dylib: $(PURE_INPUTS) $(EFFECT_SRCS) $(RUNTIME_SRCS) $(DOBBY_LIB)
	mkdir -p $(OUT)
	clang $(DYLIB_FLAGS) -o $@ $(PURE_SRCS) $(EFFECT_SRCS) $(RUNTIME_SRCS) $(DOBBY_LIB) -lc++
	codesign -f -s - $@ >/dev/null 2>&1

# Mach-O reading only anchor_probe needs, on a file from disk: the unit tests run it, the dylib leaves it out.
TOOL_SRCS := tools/macho_stubs.c tools/steamui_check.c

probe: $(BUILD_DIR)/anchor_probe

$(BUILD_DIR)/anchor_probe: tools/anchor_probe.c $(TOOL_SRCS) $(wildcard tools/*.h) $(PURE_INPUTS)
	mkdir -p $(BUILD_DIR)
	clang $(CFLAGS) -o $@ tools/anchor_probe.c $(TOOL_SRCS) $(PURE_SRCS)

test: $(BUILD_DIR)/enabler_test $(BUILD_DIR)/steamui_check_test $(BUILD_DIR)/load/enabler_load_test
	$(BUILD_DIR)/enabler_test
	$(BUILD_DIR)/steamui_check_test
	$(BUILD_DIR)/load/enabler_load_test

# The whole enabler, with tests/load/dobby_stub.c in Dobby's place, loaded into stand-ins for Steam's processes. The
# stand-in for steamclient.dylib has no tested build's UUID.
LOAD_MACOS := $(BUILD_DIR)/load/Steam.AppBundle/Steam/Contents/MacOS

$(BUILD_DIR)/load-enabler.dylib: $(PURE_INPUTS) $(EFFECT_SRCS) $(RUNTIME_SRCS) tests/load/dobby_stub.c
	mkdir -p $(BUILD_DIR)
	clang $(DYLIB_FLAGS) -o $@ $(PURE_SRCS) $(EFFECT_SRCS) $(RUNTIME_SRCS) tests/load/dobby_stub.c

$(BUILD_DIR)/load/enabler_load_test: tests/load/enabler_load_test.c tests/load/steam_stub.c \
		tests/load/steamclient_stub.c $(BUILD_DIR)/load-enabler.dylib $(PURE_INPUTS)
	mkdir -p "$(LOAD_MACOS)"
	clang $(CFLAGS) -o $(LOAD_MACOS)/steam_osx tests/load/steam_stub.c
	cp $(LOAD_MACOS)/steam_osx "$(LOAD_MACOS)/Steam Helper"
	clang $(CFLAGS) -dynamiclib -o $(LOAD_MACOS)/steamclient.dylib tests/load/steamclient_stub.c
	clang $(TEST_FLAGS) -o $@ tests/load/enabler_load_test.c $(PURE_SRCS)

$(BUILD_DIR)/steamui_check_test: tools/steamui_check_test.c $(TOOL_SRCS) $(wildcard tools/*.h) $(PURE_INPUTS)
	mkdir -p $(BUILD_DIR)
	clang $(TEST_FLAGS) -o $@ tools/steamui_check_test.c $(TOOL_SRCS) $(PURE_SRCS)

$(BUILD_DIR)/enabler_test: tests/enabler_test.c $(wildcard tests/fixtures/*) $(TOOL_SRCS) $(wildcard tools/*.h) \
		$(PURE_INPUTS) $(EFFECT_SRCS)
	mkdir -p $(BUILD_DIR)
	clang $(TEST_FLAGS) -o $@ tests/enabler_test.c $(TOOL_SRCS) $(PURE_SRCS) $(EFFECT_SRCS)

tidy:
	$(call tidy,$(PURE_SRCS) $(EFFECT_SRCS) $(RUNTIME_SRCS) $(TOOL_SRCS) tools/anchor_probe.c,$(CFLAGS))

clean:
	rm -rf $(BUILD_DIR)
