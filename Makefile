PROJECT := s3explorer.xcodeproj
SCHEME := s3explorer
CONFIGURATION ?= Release
VOLUME_NAME := S3 Explorer
DIST_DIR := dist
STAGING_DIR := $(DIST_DIR)/dmg-staging

BUILD_SETTINGS = xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration $(CONFIGURATION) -showBuildSettings
BUILT_PRODUCTS_DIR = $(shell $(BUILD_SETTINGS) 2>/dev/null | awk -F'= ' '/ BUILT_PRODUCTS_DIR = / { print $$2; exit }')
MARKETING_VERSION = $(shell $(BUILD_SETTINGS) 2>/dev/null | awk -F'= ' '/ MARKETING_VERSION = / { print $$2; exit }')
PRODUCT_NAME = $(shell $(BUILD_SETTINGS) 2>/dev/null | awk -F'= ' '/ PRODUCT_NAME = / { print $$2; exit }')
APP_PATH := $(BUILT_PRODUCTS_DIR)/$(PRODUCT_NAME).app
DMG_PATH := $(DIST_DIR)/S3Explorer-$(MARKETING_VERSION).dmg

.PHONY: help debug release dmg verify-dmg clean-dist print-settings

help:
	@echo "Targets:"
	@echo "  make debug        Build Debug app"
	@echo "  make release      Build Release app"
	@echo "  make dmg          Build Release app and create $(DMG_PATH)"
	@echo "  make verify-dmg   Verify DMG checksum and app signature"
	@echo "  make clean-dist   Remove generated DMG artifacts"
	@echo "  make print-settings"

debug:
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration Debug build

release:
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration Release build

dmg: release
	rm -rf "$(STAGING_DIR)" "$(DMG_PATH)"
	mkdir -p "$(STAGING_DIR)"
	ditto "$(APP_PATH)" "$(STAGING_DIR)/$(PRODUCT_NAME).app"
	ln -s /Applications "$(STAGING_DIR)/Applications"
	hdiutil create -volname "$(VOLUME_NAME)" -srcfolder "$(STAGING_DIR)" -ov -format UDZO "$(DMG_PATH)"
	rm -rf "$(STAGING_DIR)"
	@echo "Created $(DMG_PATH)"

verify-dmg:
	hdiutil verify "$(DMG_PATH)"
	codesign --verify --deep --strict --verbose=2 "$(APP_PATH)"
	shasum -a 256 "$(DMG_PATH)"

clean-dist:
	rm -rf "$(DIST_DIR)"

print-settings:
	@echo "PROJECT=$(PROJECT)"
	@echo "SCHEME=$(SCHEME)"
	@echo "CONFIGURATION=$(CONFIGURATION)"
	@echo "BUILT_PRODUCTS_DIR=$(BUILT_PRODUCTS_DIR)"
	@echo "MARKETING_VERSION=$(MARKETING_VERSION)"
	@echo "PRODUCT_NAME=$(PRODUCT_NAME)"
	@echo "APP_PATH=$(APP_PATH)"
	@echo "DMG_PATH=$(DMG_PATH)"
