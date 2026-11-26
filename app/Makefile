SDK ?= $(shell xcrun --show-sdk-path)
APP_NAME := AcerBatteryLimit
BUILD_DIR := ../build
APP_DIR := $(BUILD_DIR)/$(APP_NAME).app
APP_BIN := $(APP_DIR)/Contents/MacOS/$(APP_NAME)

.PHONY: all clean

all: $(APP_BIN)

$(APP_BIN): main.swift AcerBatteryClient.swift BridgingHeader.h ../shared/AcerBatteryProtocol.h Info.plist
	mkdir -p $(APP_DIR)/Contents/MacOS $(APP_DIR)/Contents/Resources
	swiftc \
		-O \
		-target x86_64-apple-macosx13.0 \
		-sdk $(SDK) \
		-import-objc-header BridgingHeader.h \
		-framework AppKit \
		-framework SwiftUI \
		-framework IOKit \
		-parse-as-library \
		AcerBatteryClient.swift main.swift \
		-o $(APP_BIN)
	cp Info.plist $(APP_DIR)/Contents/Info.plist
	codesign --force --deep --sign - $(APP_DIR)

clean:
	rm -rf $(APP_DIR)
