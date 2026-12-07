ROOT ?= $(abspath ../..)
MIN_MACOS ?= 15.0
BUILD_DIR ?= $(ROOT)/build/lsteamclient-compat
WINE_SRC ?= $(ROOT)/third_party/wine-cx
WINE_BUILD ?= $(ROOT)/build/wine-cx

STATUS_FLAGS := -arch x86_64 -mmacosx-version-min=$(MIN_MACOS) -I$(ROOT)/components/shared -Wall -Wextra -Werror -fPIC -O2
COMPAT_FLAGS := -arch x86_64 -mmacosx-version-min=$(MIN_MACOS) -I$(WINE_BUILD)/include -I$(WINE_SRC)/include \
	-D__WINESRC__ -DWINE_UNIX_LIB -fPIC -O2

.PHONY: all test clean

all: $(BUILD_DIR)/gluon_compat.o $(BUILD_DIR)/gluon_status_report.o

$(BUILD_DIR)/gluon_compat.o: compat.c
	mkdir -p $(BUILD_DIR)
	clang $(COMPAT_FLAGS) -c -o $@ compat.c

$(BUILD_DIR)/gluon_status_report.o: status_report.c
	mkdir -p $(BUILD_DIR)
	clang $(STATUS_FLAGS) -c -o $@ status_report.c

test: $(BUILD_DIR)/gluon_status_report.o

clean:
	rm -rf $(BUILD_DIR)
