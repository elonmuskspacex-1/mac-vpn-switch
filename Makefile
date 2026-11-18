APP_NAME := 换线
BIN := .build/huanxian
APP := dist/$(APP_NAME).app
INSTALL := $(HOME)/Applications/$(APP_NAME).app

.PHONY: build app install test detect open

build:
	mkdir -p .build
	swiftc -parse-as-library -O -o $(BIN) Sources/Huanxian/main.swift
	codesign --force --sign - $(BIN)

app: build
	rm -rf "$(APP)"
	mkdir -p "$(APP)/Contents/MacOS"
	cp $(BIN) "$(APP)/Contents/MacOS/huanxian"
	cp Info.plist "$(APP)/Contents/Info.plist"
	codesign --force --deep --sign - "$(APP)"

install: app
	mkdir -p "$(HOME)/Applications"
	rm -rf "$(INSTALL)"
	cp -R "$(APP)" "$(INSTALL)"
	xattr -cr "$(INSTALL)" || true
	codesign --force --deep --sign - "$(INSTALL)"

test: build
	$(BIN) self-test

detect: build
	$(BIN) detect

open: install
	open "$(INSTALL)"
