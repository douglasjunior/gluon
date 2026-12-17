include ../native.mk

# lsteamclient.so: the Unix side of Proton's lsteamclient at the pinned commit with Gluon's patches (copied into the
# Wine source by scripts/prepare-lsteamclient.sh, with the list of its C++ sources), plus Gluon's two files here.
# The PE side is built by Wine's own makefiles. build-steam.sh passes the paths of the Wine variant it builds.
WINE_SRC ?= $(ROOT)/third_party/wine-cx
WINE_BUILD ?= $(ROOT)/build/wine-cx
OUT ?= $(ROOT)/dist/runtimes/cx/lib/wine/x86_64-unix
BUILD_DIR ?= $(ROOT)/build/lsteamclient-unix-$(notdir $(WINE_BUILD))

LSC_SRC := $(WINE_SRC)/dlls/lsteamclient
CPP_LIST := $(LSC_SRC)/.gluon-cpp-sources.txt
CPP_SRCS := $(shell cat $(CPP_LIST) 2>/dev/null)
CPP_OBJS := $(addprefix $(BUILD_DIR)/,$(CPP_SRCS:=.o))
GLUON_OBJS := $(BUILD_DIR)/gluon_compat.o $(BUILD_DIR)/gluon_status_report.o

# The Mach-O architecture of the variant's Unix side (x86_64 for cx, arm64 for arm64).
MAC_ARCH ?= x86_64
TARGET_FLAGS := -arch $(MAC_ARCH) -mmacosx-version-min=$(MIN_MACOS)
ARCH_FLAGS := $(TARGET_FLAGS) -fPIC -O2
WINE_FLAGS := -I$(WINE_BUILD)/include -I$(WINE_SRC)/include -D__WINESRC__ -DWINE_UNIX_LIB
# Proton's flags for its generated wrappers, which reach into private members of the Steamworks classes.
CXXFLAGS := $(ARCH_FLAGS) $(WINE_FLAGS) -I$(WINE_BUILD)/dlls/lsteamclient -I$(LSC_SRC) -DSTEAM_API_EXPORTS \
	-Dprivate=public -Dprotected=public -DWINE_NO_INLINE_STRING -Wno-pragma-pack -fasynchronous-unwind-tables
STATUS_FLAGS := $(ARCH_FLAGS) $(WARNINGS) -I$(SHARED_DIR)

.PHONY: all tidy clean

all: $(OUT)/lsteamclient.so

$(OUT)/lsteamclient.so: $(CPP_LIST) $(CPP_OBJS) $(GLUON_OBJS)
	mkdir -p $(OUT)
	clang++ $(TARGET_FLAGS) -dynamiclib -install_name @rpath/lsteamclient.so \
		-Wl,-rpath,@loader_path/ -o $@ $(CPP_OBJS) $(GLUON_OBJS) $(WINE_BUILD)/dlls/ntdll/ntdll.so -Wl,-undefined,dynamic_lookup

# Without the list the link would succeed with Gluon's files alone.
$(CPP_LIST):
	@echo "$@ is missing: run scripts/prepare-lsteamclient.sh" >&2; exit 1

$(BUILD_DIR)/%.cpp.o: $(LSC_SRC)/%.cpp $(MAKE_DEPS)
	@mkdir -p $(BUILD_DIR)
	clang++ $(CXXFLAGS) -MMD -c -o $@ $<

$(BUILD_DIR)/gluon_compat.o: compat.c $(MAKE_DEPS)
	@mkdir -p $(BUILD_DIR)
	clang $(ARCH_FLAGS) $(WINE_FLAGS) -MMD -c -o $@ compat.c

$(BUILD_DIR)/gluon_status_report.o: status_report.c $(MAKE_DEPS)
	@mkdir -p $(BUILD_DIR)
	clang $(STATUS_FLAGS) -MMD -c -o $@ status_report.c

-include $(CPP_OBJS:.o=.d) $(GLUON_OBJS:.o=.d)

# compat.c is a few Wine-header wrappers; only status_report.c has logic worth checking.
tidy:
	$(call tidy,status_report.c,$(STATUS_FLAGS))

clean:
	rm -rf $(BUILD_DIR) $(OUT)/lsteamclient.so
