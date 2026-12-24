SHELL := /bin/bash

.PHONY: reload refresh-check build test check reconnect-check install uninstall doctor demo codex-check window-check focus-check browser-check
build:
	swift build -c release

test:
	swift test

check: build test
	.build/release/divetap demo
	python3 -B scripts/check_context.py .build/release/divetap --require-pass
	bash scripts/check_install.sh

install: build
	bash scripts/setup.sh install

reload:
	/usr/bin/python3 -I -B scripts/refresh_mcp.py

refresh-check: build
	python3 -B scripts/check_refresh.py
	python3 -B scripts/check_stdio_update.py

uninstall:
	bash scripts/setup.sh uninstall

doctor: build
	.build/release/divetap doctor

demo: build
	.build/release/divetap demo

codex-check: build
	python3 scripts/check_codex.py

window-check: build
	DIVETAP_TEST_EXECUTABLE="$(CURDIR)/.build/release/divetap" swift test --filter WindowTests

focus-check: build
	DIVETAP_TEST_FOCUS=1 DIVETAP_TEST_EXECUTABLE="$(CURDIR)/.build/release/divetap" swift test --filter WindowTests

.build/browser-fixture: $(filter-out Sources/DiveTap/main.swift,$(wildcard Sources/DiveTap/*.swift)) scripts/browser_fixture.swift
	mkdir -p .build
	xcrun swiftc -parse-as-library -swift-version 5 -O $^ -o $@

browser-check: .build/browser-fixture
	python3 -B scripts/check_browser.py

.build/reconnect-fixture: $(filter-out Sources/DiveTap/main.swift,$(wildcard Sources/DiveTap/*.swift)) scripts/reconnect_fixture.swift
	mkdir -p .build
	xcrun swiftc -parse-as-library -swift-version 5 $^ -o $@

reconnect-check: .build/reconnect-fixture
	python3 -B scripts/check_reconnect.py
