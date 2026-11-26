SDK ?= $(shell xcrun --show-sdk-path)
CC_KEXT ?= $(shell clang -print-resource-dir)/lib/darwin/libclang_rt.cc_kext.a

KEXT_NAME := AcerBatteryLimit
BUILD_DIR := ../build
KEXT_DIR := $(BUILD_DIR)/$(KEXT_NAME).kext
KEXT_BIN := $(KEXT_DIR)/Contents/MacOS/$(KEXT_NAME)

COMMON_FLAGS := \
	-arch x86_64 \
	-mmacosx-version-min=15.0 \
	-isysroot $(SDK) \
	-mkernel \
	-fno-builtin \
	-fno-common \
	-DKERNEL -DKERNEL_PRIVATE -DDRIVER_PRIVATE -DAPPLE -DNeXT \
	-I$(SDK)/System/Library/Frameworks/Kernel.framework/Headers \
	-I$(SDK)/System/Library/Frameworks/Kernel.framework/PrivateHeaders \
	-I../shared \
	-Wall -Wextra -O2

CXXFLAGS := $(COMMON_FLAGS) -std=c++17 -fapple-kext -fno-exceptions -fno-rtti -fno-threadsafe-statics
CFLAGS   := $(COMMON_FLAGS) -std=c11

LDFLAGS := \
	-arch x86_64 \
	-mmacosx-version-min=15.0 \
	-isysroot $(SDK) \
	-Xlinker -kext \
	-nostdlib \
	-lkmodc++ -lkmod \
	$(CC_KEXT)

.PHONY: all clean

all: $(KEXT_BIN)

$(BUILD_DIR)/obj:
	mkdir -p $(BUILD_DIR)/obj

$(BUILD_DIR)/obj/AcerBatteryLimit.o: AcerBatteryLimit.cpp AcerBatteryLimit.hpp ../shared/AcerBatteryProtocol.h | $(BUILD_DIR)/obj
	clang++ $(CXXFLAGS) -c AcerBatteryLimit.cpp -o $@

$(BUILD_DIR)/obj/AcerBatteryLimit_info.o: AcerBatteryLimit_info.c | $(BUILD_DIR)/obj
	clang $(CFLAGS) -c AcerBatteryLimit_info.c -o $@

$(KEXT_BIN): $(BUILD_DIR)/obj/AcerBatteryLimit.o $(BUILD_DIR)/obj/AcerBatteryLimit_info.o Info.plist
	mkdir -p $(KEXT_DIR)/Contents/MacOS
	clang++ $(LDFLAGS) $(BUILD_DIR)/obj/AcerBatteryLimit.o $(BUILD_DIR)/obj/AcerBatteryLimit_info.o -o $(KEXT_BIN)
	cp Info.plist $(KEXT_DIR)/Contents/Info.plist

clean:
	rm -rf $(BUILD_DIR)/obj $(KEXT_DIR)
