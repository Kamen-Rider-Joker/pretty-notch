.PHONY: build release dist run clean test lint

PROJECT := PrettyNotch.xcodeproj
SCHEME := PrettyNotch
VERSION := 1.0
DEBUG_BUILD := build
RELEASE_BUILD := build-release

build:
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration Debug \
		-derivedDataPath $(DEBUG_BUILD) CODE_SIGNING_ALLOWED=NO build

release:
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration Release \
		-derivedDataPath $(RELEASE_BUILD) build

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
	xcrun swift-format lint --strict --configuration .swift-format --recursive PrettyNotch
