SHELL := /bin/bash

.PHONY: build test check install uninstall doctor demo codex-check window-check focus-check
build:
	swift build -c release

test:
	swift test

check: build test
	.build/release/divetap demo
	bash scripts/check_install.sh

install: build
	bash scripts/setup.sh install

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
