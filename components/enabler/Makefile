ROOT ?= $(abspath ../..)
MIN_MACOS ?= 15.0
DIST ?= $(ROOT)/dist/gluon
OUT ?= $(DIST)/lib
BUILD_DIR ?= $(ROOT)/build/enabler
DOBBY_LIB ?= $(ROOT)/build/dobby-arm64/libdobby.a

COMMON_FLAGS := -arch arm64 -mmacosx-version-min=$(MIN_MACOS) -std=c11 -O2 -Wall -Wextra -Werror \
	-I. -I$(ROOT)/components/shared
DYLIB_FLAGS := $(COMMON_FLAGS) -dynamiclib -fvisibility=hidden -Wl,-exported_symbols_list,/dev/null \
	-install_name @rpath/libgluon_enabler.dylib -I$(ROOT)/third_party/dobby/include

PURE_SRCS := \
	core/enabler_config.c \
	core/enabler_io.c \
	core/enabler_process.c \
	core/enabler_status.c \
	locator/anchor_db.c \
	locator/macho_scan.c \
	locator/steamclient_locate.c \
	features/compat_proto.c \
	features/env_filter.c \
	features/terminate_policy.c \
	features/webpatch_rules.c \
	features/webpatch_verify.c

RUNTIME_SRCS := \
	core/enabler_feature.c \
	core/enabler_hooks.c \
	core/enabler_init.c \
	core/enabler_log.c \
	features/feat_compat_enable.c \
	features/feat_compat_webui.c \
	features/feat_oslist_override.c \
	features/feat_spawn_filter.c \
	features/feat_terminate.c \
	features/feat_webpatch.c

HDRS := $(wildcard core/*.h locator/*.h features/*.h) $(wildcard $(ROOT)/components/shared/*.h)

.PHONY: all probe test clean

all: $(OUT)/libgluon_enabler.dylib
	mkdir -p $(DIST)/share/gluon/anchors
	cp -f anchors/*.json $(DIST)/share/gluon/anchors/

$(OUT)/libgluon_enabler.dylib: $(PURE_SRCS) $(RUNTIME_SRCS) $(HDRS) $(DOBBY_LIB)
	mkdir -p $(OUT)
	clang $(DYLIB_FLAGS) -o $@ $(PURE_SRCS) $(RUNTIME_SRCS) $(DOBBY_LIB) -lc++
	codesign -f -s - $@ >/dev/null 2>&1

probe: $(BUILD_DIR)/anchor_probe

$(BUILD_DIR)/anchor_probe: tools/anchor_probe.c $(PURE_SRCS) $(HDRS)
	mkdir -p $(BUILD_DIR)
	clang $(COMMON_FLAGS) -o $@ tools/anchor_probe.c $(PURE_SRCS)

test: $(BUILD_DIR)/enabler_test
	cd $(ROOT) && $(BUILD_DIR)/enabler_test

$(BUILD_DIR)/enabler_test: tests/enabler_test.c $(PURE_SRCS) $(HDRS) tests/fixtures/arm64_snippets.h
	mkdir -p $(BUILD_DIR) $(ROOT)/build
	clang $(COMMON_FLAGS) -o $@ tests/enabler_test.c $(PURE_SRCS)

clean:
	rm -rf $(BUILD_DIR)
