# Settings shared by the native components (enabler, overlay-shim, overlay-glfix, overlay-loader, lsteamclient, steam-shim).
# Each component Makefile includes this file first, so the deployment target, warnings and clang-tidy invocation
# are defined once.

ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))..)
# Gluon's minimum macOS (ADR 0035): DXMT's prebuilt winemetal.so needs 15.0. Everything built here targets it, and
# the overlay builds with -Werror=unguarded-availability-new, so a newer API used without a check fails the build.
MIN_MACOS := 15.0
WARNINGS := -Wall -Wextra -Werror
HOST_ARCH := $(shell uname -m)
SHARED_DIR := $(ROOT)/components/shared
SHARED_HEADERS := $(wildcard $(SHARED_DIR)/*.h)
# Shared C code a component compiles in itself.
MACHO_REBIND_SRC := $(SHARED_DIR)/macho_rebind.c
GLUON_LOG_SRC := $(SHARED_DIR)/gluon_log.c

# Rebuild everything a component produces when its Makefile or these shared settings change.
MAKE_DEPS := Makefile $(ROOT)/components/native.mk

CLANG_TIDY ?= clang-tidy
# The pinned clang-tidy is not Xcode's clang, so it is told where the macOS SDK is.
# Usage in a component: $(call tidy,<sources>,<compiler flags>)
tidy = $(CLANG_TIDY) --quiet --header-filter='^$(ROOT)/components/' $(1) -- $(2) -isysroot $(shell xcrun --show-sdk-path)

# `make -s print-MIN_MACOS` lets shell scripts read a value instead of repeating it.
print-%:
	@echo $($*)
