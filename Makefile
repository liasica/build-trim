SHELL := /bin/bash
APP := Build Trim.app
DEST := $(HOME)/Applications
PACKAGE := .build/$(APP)
SIGN_IDENTITY ?= -
ARCHS ?=
VERSION := $(shell /usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)
ARCHIVE := .build/Build-Trim-$(VERSION).zip
ARTWORK := Resources/AppIcon.icon Resources/Assets.xcassets

.PHONY: app install run archive release clean

app: .build/assets/Assets.car
	swift build -c release $(ARCHS)
	mkdir -p "$(PACKAGE)/Contents/MacOS" "$(PACKAGE)/Contents/Resources"
	cp Resources/Info.plist "$(PACKAGE)/Contents/"
	cp .build/assets/Assets.car .build/assets/AppIcon.icns "$(PACKAGE)/Contents/Resources/"
	xcrun vtool -set-build-version macos 15.0 "$$(xcrun --show-sdk-version)" -replace \
		-output "$(PACKAGE)/Contents/MacOS/BuildTrim" "$$(swift build -c release $(ARCHS) --show-bin-path)/BuildTrim"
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

# 打包供应用内更新下载的文件，须用固定的证书签名
archive:
	@test "$(SIGN_IDENTITY)" != "-" || { echo '请用 SIGN_IDENTITY 指定签名证书'; exit 1; }
	$(MAKE) app ARCHS='--arch arm64 --arch x86_64'
	ditto -c -k --keepParent "$(PACKAGE)" "$(ARCHIVE)"

# 以 Info.plist 中的版本号发布到 GitHub，更新内容取自上个版本以来的提交
release:
	@test -z "$$(git status --porcelain)" || { echo '有未提交的改动'; exit 1; }
	$(MAKE) archive
	git push
	previous="$$(git describe --tags --abbrev=0 2>/dev/null)"; \
	git log --format=%s $${previous:+$$previous..}HEAD | sed -nE 's/^(feat|fix|perf)(\([^)]*\))?!?: /- /p' > .build/notes.md
	gh release create "v$(VERSION)" "$(ARCHIVE)" --target "$$(git rev-parse HEAD)" --title "Build Trim $(VERSION)" --notes-file .build/notes.md

clean:
	rm -rf .build
