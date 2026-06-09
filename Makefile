APP_NAME := Glyph
SWIFT_EXECUTABLE := LocalScribe
CONFIGURATION ?= release
BUILD_DIR := build
APP_DIR := $(BUILD_DIR)/$(APP_NAME).app
EXECUTABLE := .build/$(CONFIGURATION)/$(SWIFT_EXECUTABLE)

.PHONY: build app open clean

build:
	swift build -c $(CONFIGURATION)

app: build
	rm -rf "$(APP_DIR)"
	mkdir -p "$(APP_DIR)/Contents/MacOS" "$(APP_DIR)/Contents/Resources/Scripts"
	cp "$(EXECUTABLE)" "$(APP_DIR)/Contents/MacOS/$(APP_NAME)"
	cp Resources/Info.plist "$(APP_DIR)/Contents/Info.plist"
	cp Resources/AppIcon.icns "$(APP_DIR)/Contents/Resources/AppIcon.icns"
	cp Scripts/*.py "$(APP_DIR)/Contents/Resources/Scripts/"
	chmod +x "$(APP_DIR)/Contents/MacOS/$(APP_NAME)" "$(APP_DIR)/Contents/Resources/Scripts/"*.py
	codesign --force --deep --sign - "$(APP_DIR)" >/dev/null 2>&1 || true
	@echo "$(APP_DIR)"

open: app
	open "$(APP_DIR)"

clean:
	rm -rf .build "$(BUILD_DIR)"
