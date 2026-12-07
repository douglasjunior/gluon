include ../native.mk

# build-steam.sh sets BUILD_DIR inside the lsteamclient object directory it wipes, and the Wine paths of the variant.
BUILD_DIR ?= $(ROOT)/build/lsteamclient-compat
WINE_SRC ?= $(ROOT)/third_party/wine-cx
WINE_BUILD ?= $(ROOT)/build/wine-cx

ARCH_FLAGS := -arch x86_64 -mmacosx-version-min=$(MIN_MACOS) -fPIC -O2
STATUS_FLAGS := $(ARCH_FLAGS) $(WARNINGS) -I$(ROOT)/components/shared
COMPAT_FLAGS := $(ARCH_FLAGS) -I$(WINE_BUILD)/include -I$(WINE_SRC)/include -D__WINESRC__ -DWINE_UNIX_LIB

.PHONY: all tidy clean

all: $(BUILD_DIR)/gluon_compat.o $(BUILD_DIR)/gluon_status_report.o

$(BUILD_DIR)/gluon_compat.o: compat.c $(MAKE_DEPS)
	mkdir -p $(BUILD_DIR)
	clang $(COMPAT_FLAGS) -c -o $@ compat.c

$(BUILD_DIR)/gluon_status_report.o: status_report.c $(SHARED_HEADERS) $(MAKE_DEPS)
	mkdir -p $(BUILD_DIR)
	clang $(STATUS_FLAGS) -c -o $@ status_report.c

# compat.c is a few Wine-header wrappers; only status_report.c has logic worth checking.
tidy:
	$(call tidy,status_report.c,$(STATUS_FLAGS))

clean:
	rm -rf $(BUILD_DIR)
