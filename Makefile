APP       := SkydiveWake
BUNDLE_ID := com.sahajjain.skydive-wake
BUILD     := build/$(APP).app
PREFIX    ?= $(HOME)/Applications

# Signing with an "Apple Development" certificate keeps macOS permissions across rebuilds.
# Without one the app is signed ad-hoc, and macOS asks for permissions again after each rebuild.
# Override with: make install SIGN_IDENTITY="Your Identity" (or SIGN_IDENTITY=- for ad-hoc).
SIGN_IDENTITY ?= $(shell security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development/{print $$2; exit}')

.PHONY: build install uninstall clean

build: $(BUILD)

SOURCES   := $(wildcard Sources/*.swift)

$(BUILD): $(SOURCES) Resources/Info.plist
	rm -rf $@
	mkdir -p $@/Contents/MacOS
	cp Resources/Info.plist $@/Contents/Info.plist
	swiftc -O -swift-version 5 -module-name $(APP) -o $@/Contents/MacOS/$(APP) $(SOURCES)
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
