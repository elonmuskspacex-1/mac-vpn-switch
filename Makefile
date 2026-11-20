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
	mkdir -p "$(APP)/Contents/MacOS"
	cp $(BIN) "$(APP)/Contents/MacOS/huanxian"
	cp Info.plist "$(APP)/Contents/Info.plist"
	if [ "$$(uname)" = "Darwin" ]; then codesign --force --deep --sign - "$(APP)"; fi

install: app
	mkdir -p "$(HOME)/Applications"
	rm -rf "$(INSTALL)"
	cp -R "$(APP)" "$(INSTALL)"
	if [ "$$(uname)" = "Darwin" ]; then xattr -cr "$(INSTALL)" || true; codesign --force --deep --sign - "$(INSTALL)"; fi

# swift test does not run vpn_ctl.sh switch. HUANXIAN_FORBID_SWITCH is a second latch.
test:
	HUANXIAN_FORBID_SWITCH=1 swift test
	if [ "$$(uname)" = "Darwin" ]; then $(MAKE) build; fi

detect: build
	HUANXIAN_FORBID_SWITCH=1 $(BIN) detect

open: install
	open "$(INSTALL)"
