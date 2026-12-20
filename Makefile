APP_NAME  := RedOS
BUNDLE_ID ?= dev.redos.RedOS
SIGN_ID   ?= RedOS Development
# Releases: Developer ID with the hardened runtime, then notarized (scripts/notarize.sh, docs/RELEASE.md).
RELEASE_SIGN_ID ?= Developer ID Application
HARDENED  ?= 0
ENTITLEMENTS := Resources/RedOS.entitlements
CONFIG    ?= release
SYSTEM_ONE_MODEL ?= gemma4:e4b-it-qat
EXTRACTION_MODEL ?= gemma4:e2b-it-qat
VERSION   := $(shell cat VERSION)
BUILD     := $(shell git rev-list --count HEAD 2>/dev/null || echo 0)

BIN_DIR    = $(shell swift build -c $(CONFIG) --show-bin-path)
APP       := build/$(APP_NAME).app
CONTENTS  := $(APP)/Contents
PLIST     := $(CONTENTS)/Info.plist

# Without Xcode, Swift Testing and SourceKit live in the Command Line Tools (whose _Testing_Foundation overlay is empty).
DEV_DIR       := $(shell xcode-select -p)
TOOLCHAIN_DIR := $(if $(findstring CommandLineTools,$(DEV_DIR)),$(DEV_DIR),$(DEV_DIR)/Toolchains/XcodeDefault.xctoolchain)
TESTING_FW    := $(DEV_DIR)/Library/Developer/Frameworks
TESTING_PLUGINS := $(DEV_DIR)/usr/lib/swift/host/plugins/testing
TEST_FLAGS    := $(if $(findstring CommandLineTools,$(DEV_DIR)),-Xswiftc -F -Xswiftc $(TESTING_FW) -Xlinker -F -Xlinker $(TESTING_FW) -Xlinker -rpath -Xlinker $(TESTING_FW) -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays $(if $(wildcard $(TESTING_PLUGINS)),-Xswiftc -plugin-path -Xswiftc $(TESTING_PLUGINS)))
# The Command Line Tools' macOS 27 SDK has no SwiftUI macro plugin (@State is a macro there): build against the
# newest macOS 26 SDK, the deployment target, when one is installed. SDKROOT=... overrides it.
ifneq ($(findstring CommandLineTools,$(DEV_DIR)),)
CLT_SDK := $(lastword $(sort $(wildcard $(DEV_DIR)/SDKs/MacOSX26.*.sdk)))
ifneq ($(CLT_SDK),)
export SDKROOT ?= $(CLT_SDK)
endif
endif

.PHONY: all build app sign run install release publish test test-live test-live-copilot test-live-claude eval eval-jev lint format clean cert models ollama-tune doctor run-macos14

all: app

build:
	swift build -c $(CONFIG)

app: build
	rm -rf "$(APP)"
	mkdir -p "$(CONTENTS)/MacOS" "$(CONTENTS)/Resources" "$(CONTENTS)/Frameworks"
	cp "$(BIN_DIR)/$(APP_NAME)" "$(CONTENTS)/MacOS/"
	install_name_tool -add_rpath @executable_path/../Frameworks "$(CONTENTS)/MacOS/$(APP_NAME)" 2>/dev/null
	ditto "$(BIN_DIR)/Sparkle.framework" "$(CONTENTS)/Frameworks/Sparkle.framework"
	# Not sandboxed: Sparkle's XPC services are unused.
	rm -rf "$(CONTENTS)/Frameworks/Sparkle.framework/XPCServices" \
		"$(CONTENTS)/Frameworks/Sparkle.framework/Versions/B/XPCServices"
	cp Resources/Info.plist "$(PLIST)"
	plutil -replace CFBundleIdentifier -string "$(BUNDLE_ID)" "$(PLIST)"
	plutil -replace CFBundleShortVersionString -string "$(VERSION)" "$(PLIST)"
	plutil -replace CFBundleVersion -string "$(BUILD)" "$(PLIST)"
	cp -R Resources/Localization/*.lproj "$(CONTENTS)/Resources/"
	cp -R Resources/Mermaid "$(CONTENTS)/Resources/"
	cp -R Resources/WakeWord "$(CONTENTS)/Resources/"
	@$(MAKE) --no-print-directory sign

# A stable identity keeps macOS privacy permissions across rebuilds; ad-hoc resets them.
# Sparkle's helpers are signed inside out with the same identity. Local builds (self-signed, `make run`) have no
# hardened runtime: self-signed certificates have no Team ID, so library validation would reject the framework.
# Releases (HARDENED=1, Developer ID) add the hardened runtime, a secure timestamp and the app's entitlements.
sign:
	@ID="$(SIGN_ID)"; \
	if [ "$$ID" = "-" ]; then \
		if [ "$(HARDENED)" = 1 ]; then echo "error: releases cannot be signed ad-hoc"; exit 1; fi; \
	elif ! security find-identity -p codesigning | grep -qF -- "$(SIGN_ID)"; then \
		if [ "$(HARDENED)" = 1 ]; then echo "error: identity '$(SIGN_ID)' not found"; exit 1; fi; \
		echo "warning: identity '$(SIGN_ID)' not found, using ad-hoc signature (run 'make cert')"; ID=-; \
	fi; \
	OPTS=""; [ "$(HARDENED)" = 1 ] && OPTS="--options runtime --timestamp"; \
	FW="$(CONTENTS)/Frameworks/Sparkle.framework"; \
	codesign --force $$OPTS --sign "$$ID" "$$FW/Versions/B/Autoupdate" && \
	codesign --force $$OPTS --sign "$$ID" "$$FW/Versions/B/Updater.app" && \
	codesign --force $$OPTS --sign "$$ID" "$$FW" && \
	if [ "$(HARDENED)" = 1 ]; then \
		codesign --force $$OPTS --entitlements "$(ENTITLEMENTS)" --sign "$$ID" "$(APP)"; \
	else \
		codesign --force --sign "$$ID" "$(APP)"; \
	fi

# `open` while the old instance is still quitting would only activate it: wait until it is gone.
QUIT_APP = pkill -x $(APP_NAME); while pgrep -x $(APP_NAME) >/dev/null; do sleep 0.2; done

run: app
	@$(QUIT_APP)
	open "$(APP)"

# The macOS 14 paths on this Mac: the legacy App (windows closed by AppDelegate) and SFSpeechRecognizer.
run-macos14: app
	@$(QUIT_APP)
	open --env REDOS_LEGACY_APP=1 --env REDOS_SPEECH_BACKEND=recognizer "$(APP)"

install: app
	@$(QUIT_APP)
	rm -rf "/Applications/$(APP_NAME).app"
	cp -R "$(APP)" /Applications/
	open "/Applications/$(APP_NAME).app"

# Release: `make release` (Developer ID + hardened runtime, notarized and stapled zip + dmg, EdDSA signature,
# appcast item), then `make publish` (GitHub release + appcast push). CHANNEL=beta for pre-releases.
# Notarization needs NOTARY_KEY_FILE, NOTARY_KEY_ID and NOTARY_ISSUER (App Store Connect API key, docs/RELEASE.md);
# NOTARIZE=0 skips it for a local trial (such a build must not be published).
CHANNEL ?=
NOTARIZE ?= 1
release:
	@git diff --quiet HEAD || { echo "error: commit your changes first"; exit 1; }
	@security find-identity -p codesigning | grep -q "$(RELEASE_SIGN_ID)" || \
		{ echo "error: '$(RELEASE_SIGN_ID)' is required (docs/RELEASE.md)"; exit 1; }
	@$(MAKE) --no-print-directory app CONFIG=release SIGN_ID="$(RELEASE_SIGN_ID)" HARDENED=1
	NOTARIZE=$(NOTARIZE) SIGN_ID="$(RELEASE_SIGN_ID)" scripts/release.sh "$(VERSION)" "$(BUILD)" "$(CHANNEL)"

publish:
	scripts/publish.sh "$(VERSION)" "$(CHANNEL)"

test:
	swift test $(TEST_FLAGS)

# Needs a running Ollama with $(SYSTEM_ONE_MODEL).
test-live:
	REDOS_LIVE_MODEL=$(SYSTEM_ONE_MODEL) swift test $(TEST_FLAGS) --filter LiveSystemOneTests

# System Two through GitHub Copilot CLI (uses your Copilot subscription).
COPILOT_MODEL ?= claude-haiku-5.5
test-live-copilot:
	REDOS_COPILOT_PATH="$$(zsh -ilc 'command -v copilot' 2>/dev/null | tail -1)" REDOS_COPILOT_MODEL=$(COPILOT_MODEL) \
		swift test $(TEST_FLAGS) --filter LiveCopilotTests

# System Two through the Claude Code CLI (uses your claude.ai subscription).
CLAUDE_MODEL ?= haiku
test-live-claude:
	REDOS_CLAUDE_PATH="$$(zsh -ilc 'command -v claude' 2>/dev/null | tail -1)" REDOS_CLAUDE_MODEL=$(CLAUDE_MODEL) \
		swift test $(TEST_FLAGS) --filter LiveClaudeCodeTests

models:
	ollama pull $(SYSTEM_ONE_MODEL)
	ollama pull $(EXTRACTION_MODEL)

# Two cache slots per model: System One and System Two prompts stop evicting each other (~1.8 s -> ~0.15 s).
# `brew services restart ollama` regenerates the plist: run this again afterwards.
OLLAMA_PLIST := $(HOME)/Library/LaunchAgents/sh.brew.ollama.plist
ollama-tune:
	/usr/libexec/PlistBuddy -c "Delete :EnvironmentVariables:OLLAMA_NUM_PARALLEL" "$(OLLAMA_PLIST)" 2>/dev/null || true
	/usr/libexec/PlistBuddy -c "Add :EnvironmentVariables:OLLAMA_NUM_PARALLEL string 2" "$(OLLAMA_PLIST)"
	launchctl bootout gui/$$(id -u)/sh.brew.ollama 2>/dev/null || true
	sleep 2
	launchctl bootstrap gui/$$(id -u) "$(OLLAMA_PLIST)"

# System One accuracy, safety and latency on eval/commands.jsonl; EVAL_FLAGS e.g. --no-chain.
eval:
	swift run -c release RedOSEval --model $(SYSTEM_ONE_MODEL) --extract-model $(EXTRACTION_MODEL) \
		--out eval/runs/$$(date +%Y%m%d-%H%M%S)-$(subst :,_,$(SYSTEM_ONE_MODEL)).jsonl $(EVAL_FLAGS)

# Jev (Codiv OpenJev by default): request kinds, then actions. Key from JEV_API_KEY or the RedOS Keychain.
JEV_URL ?= https://api.codiv.ai
JEV_MODEL ?= openjev-latest
eval-jev:
	swift run -c release RedOSEval --jev-url $(JEV_URL) --jev-model $(JEV_MODEL) --jev-intents \
		--dataset eval/intents.jsonl
	swift run -c release RedOSEval --jev-url $(JEV_URL) --jev-model $(JEV_MODEL) --jev-intents \
		--extract-model $(EXTRACTION_MODEL) --out eval/runs/$$(date +%Y%m%d-%H%M%S)-jev.jsonl $(EVAL_FLAGS)
	swift run -c release RedOSEval --jev-url $(JEV_URL) --jev-model $(JEV_MODEL) --agent

# What RedOS is missing (permissions, assistant key, models, shortcuts), from the readiness.json it writes.
doctor:
	@scripts/doctor.sh || true

lint:
	TOOLCHAIN_DIR=$(TOOLCHAIN_DIR) swiftlint --strict

format:
	swift format --in-place --recursive Sources Tests Package.swift

cert:
	scripts/create-dev-cert.sh "$(SIGN_ID)"

clean:
	rm -rf .build build
