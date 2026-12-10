APP_NAME = SimpleDisplay
CLI_NAME = simpledisplayctl
CLI_INSTALL_DIR ?= /usr/local/bin
BUILD_DIR = .build/apple/Products/Release
OUT_DIR = .build
APP_BUNDLE = $(OUT_DIR)/$(APP_NAME).app
BINARY = $(BUILD_DIR)/$(APP_NAME)
CLI_BINARY = $(BUILD_DIR)/$(CLI_NAME)
CONTENTS = $(APP_BUNDLE)/Contents
MACOS_DIR = $(CONTENTS)/MacOS
RESOURCES_DIR = $(CONTENTS)/Resources
INFO_PLIST = Info.plist
DMG_NAME = $(OUT_DIR)/$(APP_NAME).dmg
DMG_STAGING = $(OUT_DIR)/dmg-staging
VERSION ?= $(shell git describe --tags --abbrev=0 2>/dev/null | sed 's/^v//' || echo "1.0.0")
CLI_VERSION_FILE = Sources/simpledisplayctl/Version.swift

# Code signing. On a Mac with the personal team's certificate (see scripts/sign-identity.sh)
# this is "Developer ID Application: ..." and `make notarize`/`make release` produce a
# notarized DMG that Gatekeeper opens without prompts. Anywhere else (CI included) it
# falls back to ad-hoc signing, which still gets the Hardened Runtime.
SIGN_ID ?= $(shell scripts/sign-identity.sh 2>/dev/null || echo -)
TIMESTAMP = $(if $(filter -,$(SIGN_ID)),,--timestamp)

# The CLI version file is committed with "dev" so plain `swift build` works.
# Release builds stamp $(VERSION) before compiling and restore "dev" after,
# so the git tag is the single source of truth for shipped binaries.
STAMP_VERSION = printf 'enum CLIVersion {\n    static let string = "$(VERSION)"\n}\n' > $(CLI_VERSION_FILE)
STAMP_DEV = printf 'enum CLIVersion {\n    // Overwritten by Make with $$(VERSION) during release builds, then restored.\n    static let string = "dev"\n}\n' > $(CLI_VERSION_FILE)

.PHONY: all build bundle run clean debug sign dmg dmg-only notarize release cli cli-install test

all: bundle

debug:
	swift build
	@rm -rf $(OUT_DIR)/$(APP_NAME)-debug.app
	@mkdir -p $(OUT_DIR)/$(APP_NAME)-debug.app/Contents/MacOS $(OUT_DIR)/$(APP_NAME)-debug.app/Contents/Resources
	@cp .build/debug/$(APP_NAME) $(OUT_DIR)/$(APP_NAME)-debug.app/Contents/MacOS/$(APP_NAME)
	@cp $(INFO_PLIST) $(OUT_DIR)/$(APP_NAME)-debug.app/Contents/Info.plist
	@/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $(VERSION)" $(OUT_DIR)/$(APP_NAME)-debug.app/Contents/Info.plist
	@/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $(VERSION)" $(OUT_DIR)/$(APP_NAME)-debug.app/Contents/Info.plist
	@cp branding/assets/AppIcon.icns $(OUT_DIR)/$(APP_NAME)-debug.app/Contents/Resources/AppIcon.icns
	@# Without the SwiftPM resource bundle the app crashes at launch ("unable to find
	@# bundle named SimpleDisplay_SimpleDisplay"), so a missing one fails the build.
	@cp -R .build/debug/$(APP_NAME)_$(APP_NAME).bundle $(OUT_DIR)/$(APP_NAME)-debug.app/Contents/Resources/
	@echo "Built $(OUT_DIR)/$(APP_NAME)-debug.app ($(VERSION))"

build:
	@$(STAMP_VERSION)
	@swift build -c release --arch arm64 --arch x86_64; RC=$$?; $(STAMP_DEV); exit $$RC

test:
	swift test

cli:
	@$(STAMP_VERSION)
	@swift build -c release --arch arm64 --arch x86_64 --product $(CLI_NAME); RC=$$?; $(STAMP_DEV); exit $$RC
	@echo "Built $(CLI_BINARY) ($(VERSION))"

cli-install: cli
	@mkdir -p $(CLI_INSTALL_DIR)
	@cp $(CLI_BINARY) $(CLI_INSTALL_DIR)/$(CLI_NAME)
	@chmod 0755 $(CLI_INSTALL_DIR)/$(CLI_NAME)
	@echo "Installed $(CLI_INSTALL_DIR)/$(CLI_NAME)"

bundle: build
	@rm -rf $(APP_BUNDLE)
	@mkdir -p $(MACOS_DIR) $(RESOURCES_DIR)
	@cp $(BINARY) $(MACOS_DIR)/$(APP_NAME)
	@cp $(INFO_PLIST) $(CONTENTS)/Info.plist
	@/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $(VERSION)" $(CONTENTS)/Info.plist
	@/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $(VERSION)" $(CONTENTS)/Info.plist
	@cp branding/assets/AppIcon.icns $(RESOURCES_DIR)/AppIcon.icns
	@-cp -R $(BUILD_DIR)/SimpleDisplay_SimpleDisplay.bundle $(RESOURCES_DIR)/ 2>/dev/null || true
	@echo "Built $(APP_BUNDLE) ($(VERSION))"

run: debug
	@open $(OUT_DIR)/$(APP_NAME)-debug.app

run-release: bundle
	@open $(APP_BUNDLE)

sign: bundle
	@scripts/unlock-signing-keychain.sh
	@codesign --sign "$(SIGN_ID)" $(TIMESTAMP) \
		--options runtime \
		--entitlements Entitlements.plist \
		--force \
		$(APP_BUNDLE)
	@codesign --verify --deep --strict $(APP_BUNDLE)
	@echo "Signed $(APP_BUNDLE) (Hardened Runtime, $(if $(filter -,$(SIGN_ID)),ad hoc,$(SIGN_ID)))"

dmg: sign dmg-only

# Packages the already signed (and, via `notarize`, stapled) bundle. Kept apart from
# `sign` because re-signing a stapled bundle would discard its notarization ticket.
dmg-only:
	@rm -f $(DMG_NAME)
	@mkdir -p $(DMG_STAGING)
	@cp -R $(APP_BUNDLE) $(DMG_STAGING)/
	@ln -s /Applications $(DMG_STAGING)/Applications
	@mkdir -p $(DMG_STAGING)/.background
	@cp branding/assets/dmg-background.png $(DMG_STAGING)/.background/background.png
	@hdiutil create -volname "$(APP_NAME)" \
		-srcfolder $(DMG_STAGING) \
		-ov -format UDRW \
		/tmp/$(APP_NAME)_rw.dmg
	@# Mount under /Volumes (not a custom mountpoint): Finder only resolves items, and so
	@# the background picture, on volumes it browses. The volume name may get a suffix
	@# if another "$(APP_NAME)" volume is mounted, hence the lookup.
	@# The Finder layout is skipped in CI: that DMG is only a build artifact (the one users
	@# get is rebuilt by `make release` on a Mac with Finder), and Finder holding the volume can
	@# keep it busy at detach time.
	@MNT=$$(hdiutil attach /tmp/$(APP_NAME)_rw.dmg -noverify | grep -o '/Volumes/.*' | head -1); \
	cp branding/assets/AppIcon.icns "$$MNT/.VolumeIcon.icns"; SetFile -a C "$$MNT" 2>/dev/null || true; \
	if [ -z "$$CI" ]; then osascript \
		-e 'tell application "Finder"' \
		-e "tell disk \"$$(basename "$$MNT")\"" \
		-e 'open' \
		-e 'delay 1' \
		-e 'set current view of container window to icon view' \
		-e 'set toolbar visible of container window to false' \
		-e 'set statusbar visible of container window to false' \
		-e 'set bounds of container window to {200, 120, 860, 520}' \
		-e 'set opts to icon view options of container window' \
		-e 'set icon size of opts to 80' \
		-e 'set arrangement of opts to not arranged' \
		-e 'set background picture of opts to file ".background:background.png"' \
		-e 'set position of item "$(APP_NAME).app" of container window to {165, 168}' \
		-e 'set position of item "Applications" of container window to {495, 168}' \
		-e 'close' \
		-e 'open' \
		-e 'delay 1' \
		-e 'close' \
		-e 'end tell' \
		-e 'end tell' || echo "dmg: Finder layout not applied (no GUI session?)"; \
	else echo "dmg: CI, Finder layout skipped"; fi; \
	sync; sleep 1; \
	for i in 1 2 3 4 5; do hdiutil detach "$$MNT" -quiet && break; \
		echo "dmg: $$MNT busy, retrying detach ($$i/5)"; sleep 2; done; \
	if [ -d "$$MNT" ]; then hdiutil detach "$$MNT" -force -quiet; fi
	@hdiutil convert /tmp/$(APP_NAME)_rw.dmg -format UDZO -o $(DMG_NAME)
	@rm -f /tmp/$(APP_NAME)_rw.dmg
	@rm -rf $(DMG_STAGING)
	@echo "Created $(DMG_NAME)"

# Notarized, stapled DMG: sign, notarize + staple the app, package it, then sign,
# notarize + staple the image itself so Gatekeeper accepts it offline too.
notarize: sign
	@test "$(SIGN_ID)" != "-" || { echo "notarize: no Developer ID identity (scripts/sign-identity.sh)"; exit 1; }
	@scripts/notarize.sh app $(APP_BUNDLE)
	@$(MAKE) dmg-only SIGN_ID="$(SIGN_ID)"
	@scripts/notarize.sh dmg $(DMG_NAME) "$(SIGN_ID)"

# Replace the DMG that the Release workflow attached (ad hoc) with the notarized one.
release: notarize
	@gh release view v$(VERSION) >/dev/null 2>&1 || { echo "release: no GitHub release v$(VERSION) yet (push the tag first)"; exit 1; }
	@gh release upload v$(VERSION) $(DMG_NAME) --clobber
	@echo "Uploaded notarized $(DMG_NAME) to release v$(VERSION)"

clean:
	@rm -rf .build
