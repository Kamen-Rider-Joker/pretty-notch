.PHONY: build release run clean test lint

PROJECT := PrettyNotch.xcodeproj
SCHEME := PrettyNotch
DEBUG_BUILD := build
RELEASE_BUILD := build-release

build:
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration Debug \
		-derivedDataPath $(DEBUG_BUILD) CODE_SIGNING_ALLOWED=NO build

release:
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration Release \
		-derivedDataPath $(RELEASE_BUILD) build

run: build
	open "$(DEBUG_BUILD)/Build/Products/Debug/PrettyNotch.app"

clean:
	rm -rf $(DEBUG_BUILD) $(RELEASE_BUILD)

lint:
	xcrun swift-format lint --configuration .swift-format --recursive PrettyNotch
