SHELL := /bin/bash
APP := Build Trim.app
DEST := $(HOME)/Applications
PACKAGE := .build/$(APP)
SIGN_IDENTITY ?= -

.PHONY: app install run clean

app: .build/AppIcon.icns
	swift build -c release
	mkdir -p "$(PACKAGE)/Contents/MacOS" "$(PACKAGE)/Contents/Resources"
	cp Resources/Info.plist "$(PACKAGE)/Contents/"
	cp .build/AppIcon.icns "$(PACKAGE)/Contents/Resources/"
	cp "$$(swift build -c release --show-bin-path)/BuildTrim" "$(PACKAGE)/Contents/MacOS/"
	codesign --force --timestamp=none --sign "$(SIGN_IDENTITY)" "$(PACKAGE)"
	codesign --verify --strict "$(PACKAGE)"

.build/AppIcon.icns: Resources/AppIcon.svg Makefile
	mkdir -p .build/AppIcon.iconset
	rsvg-convert "$<" -o .build/AppIcon.iconset/icon_512x512@2x.png
	set -e; cd .build/AppIcon.iconset; \
	for size in 16 32 128 256 512; do \
		sips -Z "$$size" icon_512x512@2x.png --out "icon_$${size}x$$size.png" >/dev/null; \
		if (( size < 512 )); then \
			sips -Z "$$((size * 2))" icon_512x512@2x.png --out "icon_$${size}x$$size@2x.png" >/dev/null; \
		fi; \
	done
	iconutil -c icns .build/AppIcon.iconset -o "$@"

install: app
	mkdir -p "$(DEST)"
	ditto "$(PACKAGE)" "$(DEST)/$(APP)"
	codesign --verify --strict "$(DEST)/$(APP)"

run: install
	open "$(DEST)/$(APP)"

clean:
	rm -rf .build
