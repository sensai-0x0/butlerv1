.PHONY: build test app clean

APP_NAME := Butler.app
BUILD_DIR := .build/release
APP_DIR := .build/$(APP_NAME)
ASSETS := Resources/Assets.xcassets

build:
	swift build

test:
	swift test

app:
	swift build -c release
	rm -rf $(APP_DIR)
	mkdir -p $(APP_DIR)/Contents/MacOS
	mkdir -p $(APP_DIR)/Contents/Helpers
	mkdir -p $(APP_DIR)/Contents/Resources
	xcrun actool $(ASSETS) --compile $(APP_DIR)/Contents/Resources --platform macosx \
		--minimum-deployment-target 14.0 --app-icon AppIcon \
		--output-partial-info-plist .build/assetcatalog-info.plist --output-format human-readable-text --notices --warnings
	sed 's/$$(EXECUTABLE_NAME)/ButlerMacHost/' Resources/Info.plist > $(APP_DIR)/Contents/Info.plist
	cp $(BUILD_DIR)/ButlerMacHost $(APP_DIR)/Contents/MacOS/ButlerMacHost
	cp $(BUILD_DIR)/butler-bridge-host $(APP_DIR)/Contents/Helpers/butler-bridge-host
	codesign --force --sign - --options runtime --entitlements Resources/Butler.entitlements $(APP_DIR)/Contents/Helpers/butler-bridge-host
	codesign --force --sign - --options runtime --entitlements Resources/Butler.entitlements $(APP_DIR)

clean:
	swift package clean
	rm -rf $(APP_DIR)
