include ../native.mk

OUT ?= $(ROOT)/dist/runtimes/cx/lib/wine/x86_64-windows
BUILD_DIR ?= $(ROOT)/build/steam-shim
MINGW_CC ?= x86_64-w64-mingw32-gcc

SRCS := gluon_bridge.c command_line.c
MINGW_FLAGS := -O2 $(WARNINGS) -municode -mwindows -I$(SHARED_DIR)
# command_line.c is plain C, so its test runs on the build machine.
TEST_FLAGS := -arch $(HOST_ARCH) $(WARNINGS) -I$(SHARED_DIR)

.PHONY: all test tidy

all: $(OUT)/gluon_bridge.exe

$(OUT)/gluon_bridge.exe: $(SRCS) command_line.h $(SHARED_HEADERS) $(MAKE_DEPS)
	mkdir -p $(OUT)
	$(MINGW_CC) $(MINGW_FLAGS) -o $@ $(SRCS) -ladvapi32 -lntdll

test: $(BUILD_DIR)/command_line_test
	$(BUILD_DIR)/command_line_test

$(BUILD_DIR)/command_line_test: command_line.c command_line.h tests/command_line_test.c $(SHARED_HEADERS) $(MAKE_DEPS)
	mkdir -p $(BUILD_DIR)
	clang $(TEST_FLAGS) -o $@ command_line.c tests/command_line_test.c

tidy:
	$(call tidy,command_line.c,$(WARNINGS))
