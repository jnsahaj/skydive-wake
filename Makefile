APP       := SkydiveWake
BUNDLE_ID := com.sahajjain.skydive-wake
BUILD     := build/$(APP).app
PREFIX    ?= $(HOME)/Applications

# Signing with an "Apple Development" certificate keeps macOS permissions across rebuilds.
# Without one the app is signed ad-hoc, and macOS asks for permissions again after each rebuild.
# Override with: make install SIGN_IDENTITY="Your Identity" (or SIGN_IDENTITY=- for ad-hoc).
SIGN_IDENTITY ?= $(shell security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development/{print $$2; exit}')

.PHONY: build test install uninstall clean

build: $(BUILD)

SOURCES   := $(wildcard Sources/*.swift)
STRINGS   := $(wildcard Resources/*.lproj/*.strings)

$(BUILD): $(SOURCES) Resources/Info.plist $(STRINGS) Makefile
	rm -rf $@
	mkdir -p $@/Contents/MacOS $@/Contents/Resources
	cp -R Resources/*.lproj $@/Contents/Resources/
	cp Resources/Info.plist $@/Contents/Info.plist
	swiftc -O -target $(shell uname -m)-apple-macosx26.0 -swift-version 5 -module-name $(APP) -o $@/Contents/MacOS/$(APP) $(SOURCES)
	codesign --force --sign "$(or $(SIGN_IDENTITY),-)" --identifier $(BUNDLE_ID) $@

install: build
	-pkill -x $(APP) && sleep 1
	mkdir -p "$(PREFIX)"
	rm -rf "$(PREFIX)/$(APP).app"
	cp -R $(BUILD) "$(PREFIX)/"
	open "$(PREFIX)/$(APP).app"
	@echo "Installed $(PREFIX)/$(APP).app; look for the mic icon in the menu bar."

uninstall:
	-"$(PREFIX)/$(APP).app/Contents/MacOS/$(APP)" --unregister
	-pkill -x $(APP) && sleep 1
	@# Reset permissions before deleting the app: tccutil can't resolve the bundle ID afterwards.
	-tccutil reset All $(BUNDLE_ID)
	rm -rf "$(PREFIX)/$(APP).app"
	-defaults delete $(BUNDLE_ID)
	@echo "Uninstalled. Logs, if you want them gone too: ~/Library/Logs/skydive-wake.log"

clean:
	rm -rf build

# A test bundle lets macOS resolve -AppleLanguages without changing system preferences.
TEST_APP := build/Tests.app/Contents

test: build
	plutil -lint $(STRINGS) Resources/Info.plist
	rm -rf $(TEST_APP)
	mkdir -p $(TEST_APP)/MacOS
	cp -R $(BUILD)/Contents/Resources $(BUILD)/Contents/Info.plist $(TEST_APP)/
	plutil -remove CFBundleURLTypes $(TEST_APP)/Info.plist
	plutil -replace CFBundleIdentifier -string $(BUNDLE_ID).tests $(TEST_APP)/Info.plist
	plutil -replace CFBundleExecutable -string Tests $(TEST_APP)/Info.plist
	swiftc -swift-version 5 Sources/Language.swift Sources/WakePhrase.swift Sources/WakeRecognition.swift Tests/main.swift -o $(TEST_APP)/MacOS/Tests
	$(TEST_APP)/MacOS/Tests -AppleLanguages '(zh-CN)' zh-Hans
	$(TEST_APP)/MacOS/Tests -AppleLanguages '(zh-TW)' zh-Hant
	$(TEST_APP)/MacOS/Tests -AppleLanguages '(fr-CA)' fr
	$(TEST_APP)/MacOS/Tests -AppleLanguages '(es-MX)' es
	$(TEST_APP)/MacOS/Tests -AppleLanguages '(de-AT)' de
	$(TEST_APP)/MacOS/Tests -AppleLanguages '(ja-JP)' ja
	$(TEST_APP)/MacOS/Tests -AppleLanguages '(en-US)' en
	$(TEST_APP)/MacOS/Tests -AppleLanguages '(zz)' en
