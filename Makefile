.PHONY: build release dist run clean test lint

PROJECT := PrettyNotch.xcodeproj
SCHEME := PrettyNotch
VERSION := 1.7.7
DEBUG_BUILD := build
RELEASE_BUILD := build-release
# Staging tree for the dmg; kept next to the app so `make clean` removes it.
DMG_STAGE := $(RELEASE_BUILD)/dmg
# Local self-signed identity keeps the Accessibility grant across rebuilds; a
# machine without it falls back to ad-hoc and builds just fine.
SIGN_IDENTITY ?= $(shell security find-identity -v -p codesigning | grep -q "PrettyNotch Dev" && echo "PrettyNotch Dev" || echo "-")

build:
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration Debug \
		-derivedDataPath $(DEBUG_BUILD) CODE_SIGN_IDENTITY="$(SIGN_IDENTITY)" build

release:
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration Release \
		-derivedDataPath $(RELEASE_BUILD) CODE_SIGN_IDENTITY="$(SIGN_IDENTITY)" build

dist: release
	mkdir -p dist
	rm -f "dist/PrettyNotch-$(VERSION)-macOS.zip" "dist/PrettyNotch-$(VERSION)-macOS.dmg"
	ditto -c -k --sequesterRsrc --keepParent \
		"$(RELEASE_BUILD)/Build/Products/Release/PrettyNotch.app" \
		"dist/PrettyNotch-$(VERSION)-macOS.zip"
	rm -rf "$(DMG_STAGE)"
	mkdir -p "$(DMG_STAGE)"
	ditto "$(RELEASE_BUILD)/Build/Products/Release/PrettyNotch.app" "$(DMG_STAGE)/PrettyNotch.app"
	ln -s /Applications "$(DMG_STAGE)/Applications"
	hdiutil create -quiet -volname "PrettyNotch $(VERSION)" -srcfolder "$(DMG_STAGE)" \
		-ov -format UDZO "dist/PrettyNotch-$(VERSION)-macOS.dmg"
	rm -rf "$(DMG_STAGE)"

run: build
	open "$(DEBUG_BUILD)/Build/Products/Debug/PrettyNotch.app"

clean:
	rm -rf $(DEBUG_BUILD) $(RELEASE_BUILD) dist

test:
	xcrun swift test

lint:
	xcrun swift-format lint --strict --configuration .swift-format --recursive Sources Tests Package.swift
