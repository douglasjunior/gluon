ROOT := $(abspath ../..)
OUT ?= $(ROOT)/dist/gluon/lib/wine/x86_64-windows
MINGW_CC ?= x86_64-w64-mingw32-gcc

CFLAGS := -O2 -Wall -Wextra -Werror -municode -mwindows

.PHONY: all

all: $(OUT)/gluon_bridge.exe

$(OUT)/gluon_bridge.exe: gluon_bridge.c Makefile
	mkdir -p $(OUT)
	$(MINGW_CC) $(CFLAGS) -o $@ gluon_bridge.c -ladvapi32
