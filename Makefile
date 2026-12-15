.PHONY: build release dist run clean test lint

PROJECT := PrettyNotch.xcodeproj
SCHEME := PrettyNotch
VERSION := 1.7.5
DEBUG_BUILD := build
RELEASE_BUILD := build-release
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
	rm -f "dist/PrettyNotch-$(VERSION)-macOS.zip"
	ditto -c -k --sequesterRsrc --keepParent \
		"$(RELEASE_BUILD)/Build/Products/Release/PrettyNotch.app" \
		"dist/PrettyNotch-$(VERSION)-macOS.zip"

run: build
	open "$(DEBUG_BUILD)/Build/Products/Debug/PrettyNotch.app"

clean:
	rm -rf $(DEBUG_BUILD) $(RELEASE_BUILD) dist

lint:
	xcrun swift-format lint --strict --configuration .swift-format --recursive Sources
