APP_NAME := 换线
BIN := .build/huanxian
APP := dist/$(APP_NAME).app
INSTALL := $(HOME)/Applications/$(APP_NAME).app

.PHONY: build app install test detect open

build:
	swift build -c release --product huanxian
	mkdir -p .build
	cp .build/release/huanxian $(BIN)
	if [ "$$(uname)" = "Darwin" ]; then codesign --force --sign - $(BIN); fi

app: build
	rm -rf "$(APP)"
	mkdir -p "$(APP)/Contents/MacOS" "$(APP)/Contents/Resources"
	cp $(BIN) "$(APP)/Contents/MacOS/huanxian"
	cp Info.plist "$(APP)/Contents/Info.plist"
	python3 scripts/stamp-version.py "$(APP)/Contents/Info.plist"
	cp Resources/AppIcon.icns "$(APP)/Contents/Resources/AppIcon.icns"
	if [ "$$(uname)" = "Darwin" ]; then codesign --force --deep --sign - "$(APP)"; fi

install: app
	mkdir -p "$(HOME)/Applications"
	rm -rf "$(INSTALL)"
	cp -R "$(APP)" "$(INSTALL)"
	if [ "$$(uname)" = "Darwin" ]; then xattr -cr "$(INSTALL)" || true; codesign --force --deep --sign - "$(INSTALL)"; fi

# swift test does not run switch or activate.
# Both variables are required. The app ignores FORBID unless TEST_HARNESS is also set.
test:
	HUANXIAN_FORBID_SWITCH=1 HUANXIAN_TEST_HARNESS=1 swift test
	if [ "$$(uname)" = "Darwin" ]; then env -u HUANXIAN_FORBID_SWITCH -u HUANXIAN_TEST_HARNESS $(MAKE) build; fi

detect: build
	HUANXIAN_FORBID_SWITCH=1 HUANXIAN_TEST_HARNESS=1 $(BIN) detect

open: install
	open "$(INSTALL)"
