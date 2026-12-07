ROOT ?= $(abspath ../..)
OUT ?= $(ROOT)/dist/gluon/lib/wine/x86_64-windows
BUILD_DIR ?= $(ROOT)/build/steam-shim
MINGW_CC ?= x86_64-w64-mingw32-gcc

CFLAGS := -O2 -Wall -Wextra -Werror -municode -mwindows

.PHONY: all test clean

all: $(OUT)/gluon_bridge.exe

$(OUT)/gluon_bridge.exe: gluon_bridge.c
	mkdir -p $(OUT)
	$(MINGW_CC) $(CFLAGS) -o $@ gluon_bridge.c -ladvapi32

test:
	@if command -v $(MINGW_CC) >/dev/null 2>&1; then \
		mkdir -p $(BUILD_DIR); \
		$(MINGW_CC) $(CFLAGS) -o $(BUILD_DIR)/gluon_bridge.exe gluon_bridge.c -ladvapi32; \
	else \
		echo "SKIP steam-shim ($(MINGW_CC) not installed)"; \
	fi

clean:
	rm -rf $(BUILD_DIR)
