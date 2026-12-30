SHELL := /bin/bash
APP := Build Trim.app
DEST := $(HOME)/Applications
PACKAGE := .build/$(APP)
SIGN_IDENTITY ?= -
ARTWORK := Resources/AppIcon.icon Resources/Assets.xcassets

.PHONY: app install run clean

app: .build/assets/Assets.car
	swift build -c release
	mkdir -p "$(PACKAGE)/Contents/MacOS" "$(PACKAGE)/Contents/Resources"
	cp Resources/Info.plist "$(PACKAGE)/Contents/"
	cp .build/assets/Assets.car .build/assets/AppIcon.icns "$(PACKAGE)/Contents/Resources/"
	xcrun vtool -set-build-version macos 15.0 "$$(xcrun --show-sdk-version)" -replace \
		-output "$(PACKAGE)/Contents/MacOS/BuildTrim" "$$(swift build -c release --show-bin-path)/BuildTrim"
	codesign --force --timestamp=none --sign "$(SIGN_IDENTITY)" "$(PACKAGE)"
	codesign --verify --strict "$(PACKAGE)"

.build/assets/Assets.car: $(shell find $(ARTWORK) -type f) Makefile
	mkdir -p .build/assets
	xcrun actool $(ARTWORK) --compile .build/assets --app-icon AppIcon --accent-color AccentColor \
		--platform macosx --minimum-deployment-target 15.0 \
		--output-partial-info-plist .build/assets/partial.plist --output-format human-readable-text >/dev/null
	touch "$@"

install: app
	mkdir -p "$(DEST)"
	ditto "$(PACKAGE)" "$(DEST)/$(APP)"
	codesign --verify --strict "$(DEST)/$(APP)"

run: install
	open "$(DEST)/$(APP)"

clean:
	rm -rf .build
