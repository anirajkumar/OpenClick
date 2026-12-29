APP_NAME ?= OpenClick
BUNDLE_ID ?= com.openclick.app
BUILD_DIR = build
APP_BUNDLE = $(BUILD_DIR)/$(APP_NAME).app
CODESIGN_IDENTITY ?= OpenClick Dev
CONTENTS = $(APP_BUNDLE)/Contents
MACOS_DIR = $(CONTENTS)/MacOS
empty :=
space := $(empty) $(empty)
APP_EXECUTABLE = $(MACOS_DIR)/$(APP_NAME)
APP_EXECUTABLE_TARGET := $(subst $(space),\ ,$(APP_EXECUTABLE))

SOURCES = $(shell find Sources -name '*.swift' -type f | LC_ALL=C sort)
TEST_RUNNER = $(BUILD_DIR)/OpenClickTests
TEST_PRODUCTION_SOURCES = \
	Sources/Agent/ComputerUseProtocol.swift \
	Sources/Agent/AIProvider.swift \
	Sources/Agent/Memory.swift \
	Sources/Agent/Diagram.swift \
	Sources/Agent/ScreenTour.swift \
	Sources/Agent/Steering.swift \
	Sources/Agent/AppMatch.swift \
	Sources/Agent/BargeIn.swift \
	Sources/Agent/ClipboardPaste.swift \
	Sources/Agent/Gaze.swift \
	Sources/Agent/DiagramLibrary.swift \
	Sources/Agent/CameraRequest.swift \
	Sources/Agent/SystemCommand.swift \
	Sources/Agent/Usage.swift \
	Sources/Agent/Tutorial.swift \
	Sources/Agent/Agenda.swift \
	Sources/Agent/Wellbeing.swift \
	Sources/Agent/DayAhead.swift \
	Sources/Agent/HUDModel.swift \
	Sources/Agent/EmailControl.swift \
	Sources/Agent/Guard.swift \
	Sources/Agent/AppLog.swift \
	Sources/Agent/VoiceMatch.swift \
	Sources/Agent/LocalVoice.swift \
	Sources/Agent/MicUse.swift \
	Sources/AppName.swift \
	Sources/KeychainStorage.swift
TEST_SOURCES = $(shell find Tests -name '*.swift' -type f | LC_ALL=C sort)
SHELL_SCRIPTS = $(shell find .github -name '*.sh' -type f | LC_ALL=C sort)
YAML_FILES = $(shell find .github -type f \( -name '*.yml' -o -name '*.yaml' \) | LC_ALL=C sort)
RESOURCES = $(CONTENTS)/Resources
ARCH ?= $(shell uname -m)

ICON_SOURCE = Resources/AppIcon-Source.png
ICON_ICNS = Resources/AppIcon.icns
VOICE_MODEL = Resources/wespeaker_v2.mlmodelc

# The offline voice (Apple chips only; on Intel the app uses the system voice).
SHERPA = Vendor/sherpa-onnx
VOICE_LIBS = $(SHERPA)/libsherpa-onnx-c-api.dylib $(SHERPA)/libonnxruntime.dylib
VOICE_HELPER = $(BUILD_DIR)/openclick-voice
BUNDLED_VOICE = $(if $(filter arm64 universal,$(ARCH)),$(VOICE_HELPER))

.PHONY: all check clean run icon test typecheck validate

all: $(APP_EXECUTABLE_TARGET)

$(VOICE_HELPER): Helper/VoiceHelper.swift $(SHERPA)/c-api.h $(SHERPA)/module.modulemap $(VOICE_LIBS)
	@mkdir -p "$(BUILD_DIR)"
	swiftc -O -parse-as-library -warnings-as-errors \
		-o "$@" \
		-sdk $(shell xcrun --show-sdk-path) \
		-target arm64-apple-macosx13.0 \
		-I $(SHERPA) -L $(SHERPA) -lsherpa-onnx-c-api -lonnxruntime \
		-Xlinker -rpath -Xlinker @executable_path/../Frameworks \
		Helper/VoiceHelper.swift

$(APP_EXECUTABLE_TARGET): $(SOURCES) Info.plist $(ICON_ICNS) $(VOICE_MODEL)/weights/weight.bin $(BUNDLED_VOICE)
	@mkdir -p "$(MACOS_DIR)" "$(RESOURCES)"
ifeq ($(ARCH),universal)
	swiftc -O -whole-module-optimization \
		-parse-as-library \
		-o "$(MACOS_DIR)/$(APP_NAME)-arm64" \
		-sdk $(shell xcrun --show-sdk-path) \
		-target arm64-apple-macosx13.0 \
		$(SOURCES)
	swiftc -O -whole-module-optimization \
		-parse-as-library \
		-o "$(MACOS_DIR)/$(APP_NAME)-x86_64" \
		-sdk $(shell xcrun --show-sdk-path) \
		-target x86_64-apple-macosx13.0 \
		$(SOURCES)
	lipo -create -output "$(MACOS_DIR)/$(APP_NAME)" \
		"$(MACOS_DIR)/$(APP_NAME)-arm64" \
		"$(MACOS_DIR)/$(APP_NAME)-x86_64"
	@rm "$(MACOS_DIR)/$(APP_NAME)-arm64" "$(MACOS_DIR)/$(APP_NAME)-x86_64"
else
	swiftc -O -whole-module-optimization \
		-parse-as-library \
		-o "$(MACOS_DIR)/$(APP_NAME)" \
		-sdk $(shell xcrun --show-sdk-path) \
		-target $(ARCH)-apple-macosx13.0 \
		$(SOURCES)
endif
	@cp Info.plist "$(CONTENTS)/"
	@plutil -replace CFBundleName -string "$(APP_NAME)" "$(CONTENTS)/Info.plist"
	@plutil -replace CFBundleDisplayName -string "$(APP_NAME)" "$(CONTENTS)/Info.plist"
	@plutil -replace CFBundleExecutable -string "$(APP_NAME)" "$(CONTENTS)/Info.plist"
	@plutil -replace CFBundleIdentifier -string "$(BUNDLE_ID)" "$(CONTENTS)/Info.plist"
	@cp $(ICON_ICNS) "$(RESOURCES)/AppIcon.icns"
	@rm -rf "$(RESOURCES)/wespeaker_v2.mlmodelc" && cp -R $(VOICE_MODEL) "$(RESOURCES)/"
	@cp Resources/Supertonic-LICENSE.txt THIRD-PARTY.md $(SHERPA)/LICENSE-sherpa-onnx.txt "$(RESOURCES)/"
	@rm -rf "$(CONTENTS)/Helpers" "$(CONTENTS)/Frameworks"
ifneq ($(BUNDLED_VOICE),)
	@mkdir -p "$(CONTENTS)/Helpers" "$(CONTENTS)/Frameworks"
	@cp $(VOICE_HELPER) "$(CONTENTS)/Helpers/"
	@cp $(VOICE_LIBS) "$(CONTENTS)/Frameworks/"
	@codesign --force --sign "$(CODESIGN_IDENTITY)" "$(CONTENTS)/Frameworks/"*.dylib
# Without a Team ID the hardened runtime refuses these libraries, so only this helper goes without it.
# ponytail: add --options runtime here once there is a Developer ID; notarising needs it.
	@codesign --force --sign "$(CODESIGN_IDENTITY)" "$(CONTENTS)/Helpers/openclick-voice"
endif
	@codesign --force --options runtime --sign "$(CODESIGN_IDENTITY)" --entitlements OpenClick.entitlements "$(APP_BUNDLE)"
	@echo "Built $(APP_BUNDLE)"

check: typecheck test validate

typecheck:
	swiftc \
		-parse-as-library \
		-typecheck \
		-warnings-as-errors \
		-sdk $(shell xcrun --show-sdk-path) \
		-target $(ARCH)-apple-macosx13.0 \
		$(SOURCES)

test:
	@mkdir -p "$(BUILD_DIR)"
	swiftc \
		-parse-as-library \
		-warnings-as-errors \
		-o "$(TEST_RUNNER)" \
		-sdk $(shell xcrun --show-sdk-path) \
		-target $(ARCH)-apple-macosx13.0 \
		$(TEST_PRODUCTION_SOURCES) \
		$(TEST_SOURCES)
	@$(TEST_RUNNER)

validate:
	plutil -lint Info.plist OpenClick.entitlements
	@set -e; for script in $(SHELL_SCRIPTS); do bash -n "$$script"; done
	@ruby -e 'require "yaml"; ARGV.each { |file| YAML.load_file(file) }' $(YAML_FILES)

icon: $(ICON_ICNS)

$(ICON_ICNS): $(ICON_SOURCE)
	@mkdir -p $(BUILD_DIR)/AppIcon.iconset
	@sips -z 16 16 $< --out $(BUILD_DIR)/AppIcon.iconset/icon_16x16.png > /dev/null
	@sips -z 32 32 $< --out $(BUILD_DIR)/AppIcon.iconset/icon_16x16@2x.png > /dev/null
	@sips -z 32 32 $< --out $(BUILD_DIR)/AppIcon.iconset/icon_32x32.png > /dev/null
	@sips -z 64 64 $< --out $(BUILD_DIR)/AppIcon.iconset/icon_32x32@2x.png > /dev/null
	@sips -z 128 128 $< --out $(BUILD_DIR)/AppIcon.iconset/icon_128x128.png > /dev/null
	@sips -z 256 256 $< --out $(BUILD_DIR)/AppIcon.iconset/icon_128x128@2x.png > /dev/null
	@sips -z 256 256 $< --out $(BUILD_DIR)/AppIcon.iconset/icon_256x256.png > /dev/null
	@sips -z 512 512 $< --out $(BUILD_DIR)/AppIcon.iconset/icon_256x256@2x.png > /dev/null
	@sips -z 512 512 $< --out $(BUILD_DIR)/AppIcon.iconset/icon_512x512.png > /dev/null
	@sips -z 1024 1024 $< --out $(BUILD_DIR)/AppIcon.iconset/icon_512x512@2x.png > /dev/null
	@iconutil -c icns -o $@ $(BUILD_DIR)/AppIcon.iconset
	@rm -rf $(BUILD_DIR)/AppIcon.iconset
	@echo "Generated $@"

clean:
	rm -rf $(BUILD_DIR)

run: all
	open "$(APP_BUNDLE)"
