APP := build/Recordline.app
BIN := $(APP)/Contents/MacOS/Recordline
ICON := $(APP)/Contents/Resources/Recordline.icns
ICONSET := build/Recordline.iconset
FLAGS := -swift-version 5 -O -target $(shell uname -m)-apple-macosx15.0
NATIVE := build/native/libRecordlineAEC.dylib
FRAMEWORKS := $(APP)/Contents/Frameworks
BRIDGE := -import-objc-header Native/AEC3.h -Lbuild/native -lRecordlineAEC
SPEECH_SDK := build/deps/FluidAudio-0.18.5
SPEECH := build/speech-package/release/RecordlineSpeech

.PHONY: app open check release
app: $(BIN)

$(NATIVE): Native/AEC3.cpp Native/AEC3.h Native/meson.build Native/build.sh
	sh Native/build.sh

$(SPEECH_SDK)/.recordline-ready:
	mkdir -p build/deps
	curl --fail --silent --show-error --location https://codeload.github.com/FluidInference/FluidAudio/tar.gz/refs/tags/v0.18.5 -o build/deps/FluidAudio-0.18.5.tgz
	echo '3bd5979aac6d31f1fe35a4fc513f0f901d1ddcd7308ea7c2d42780b069738f16  build/deps/FluidAudio-0.18.5.tgz' | shasum -a 256 --check --status
	tar xzf build/deps/FluidAudio-0.18.5.tgz -C build/deps
	touch $@

$(SPEECH): Package.swift Speech/*.swift Shared/*.swift $(SPEECH_SDK)/.recordline-ready
	swift build --scratch-path build/speech-package -c release --product RecordlineSpeech

$(BIN): Sources/*.swift Shared/*.swift Info.plist Makefile $(ICON) $(NATIVE) $(SPEECH) ModelCredits.txt
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Helpers $(FRAMEWORKS) $(APP)/Contents/Resources/Licenses
	xcrun swiftc $(FLAGS) $(BRIDGE) -Xlinker -rpath -Xlinker @executable_path/../Frameworks Sources/*.swift Shared/*.swift -o $(BIN)
	cp $(SPEECH) $(APP)/Contents/Helpers/
	codesign --force --sign - $(APP)/Contents/Helpers/RecordlineSpeech
	cp $(SPEECH_SDK)/LICENSE $(APP)/Contents/Resources/Licenses/FluidAudio
	cp ModelCredits.txt $(APP)/Contents/Resources/Licenses/
	cp $(NATIVE) $(FRAMEWORKS)/
	cp build/deps/source/subprojects/webrtc-audio-processing/COPYING $(APP)/Contents/Resources/Licenses/WebRTC
	cp build/deps/source/subprojects/abseil-cpp-20230125.1/LICENSE $(APP)/Contents/Resources/Licenses/Abseil
	for license in third_party/pffft/LICENSE third_party/rnnoise/COPYING modules/third_party/fft/LICENSE common_audio/third_party/spl_sqrt_floor/LICENSE common_audio/third_party/ooura/LICENSE; do \
		cp build/deps/source/subprojects/webrtc-audio-processing/webrtc/$$license $(APP)/Contents/Resources/Licenses/$$(basename $$(dirname $$license)); \
	done
	codesign --force --sign - $(FRAMEWORKS)/libRecordlineAEC.dylib
	cp Info.plist $(APP)/Contents/Info.plist
	codesign --force --sign - --identifier local.recordline.app $(APP)
	touch $(APP)

$(ICON): Recordline-icon.png Makefile
	mkdir -p $(ICONSET) $(@D)
	set -e; for size in 16 32 128 256 512; do \
		sips -z $$size $$size $< --out $(ICONSET)/icon_$${size}x$${size}.png >/dev/null; \
		double=$$((size * 2)); \
		sips -z $$double $$double $< --out $(ICONSET)/icon_$${size}x$${size}@2x.png >/dev/null; \
	done
	iconutil -c icns $(ICONSET) -o $@

open: app
	open $(APP)

check: app
	xcrun swiftc $(FLAGS) $(BRIDGE) -Xlinker -rpath -Xlinker @executable_path/native Sources/Take.swift Sources/Levels.swift Sources/VoiceMicrophone.swift Sources/WebRTCEcho.swift Tests/TakeCheck.swift Tests/EchoCheck.swift -o build/take-check
	build/take-check

release: app
	rm -rf build/release && mkdir -p build/release
	ditto $(APP) build/release/Recordline.app
	strip -S -x build/release/Recordline.app/Contents/MacOS/Recordline build/release/Recordline.app/Contents/Helpers/RecordlineSpeech
	codesign --force --sign - build/release/Recordline.app/Contents/Helpers/RecordlineSpeech
	codesign --force --sign - --identifier local.recordline.app build/release/Recordline.app
	ditto -c -k --norsrc --noextattr --noqtn --keepParent build/release/Recordline.app build/release/Recordline.zip
