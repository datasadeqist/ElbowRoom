# ElbowRoom build. Needs macOS 26 and the Xcode command line tools (xcode-select --install).
APP      := build/ElbowRoom.app
DEST     := $(HOME)/Applications/ElbowRoom.app
MIN      := 26.0
# Ad-hoc signing ("-") is fine for an app you build yourself. To keep the permissions macOS
# remembers across rebuilds, sign with your own certificate: make install SIGN="Apple Development: Name (TEAMID)"
# Use a certificate that is still valid: macOS blocks apps signed with a revoked one as malware.
SIGN     ?= -
SWIFT    := -parse-as-library Sources/ElbowRoom.swift Sources/Smart.swift

.PHONY: build test install uninstall clean

# Universal app: Apple silicon and Intel.
build:
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources build/obj
	swiftc -O -target arm64-apple-macos$(MIN) $(SWIFT) -o build/obj/ElbowRoom-arm64
	swiftc -O -target x86_64-apple-macos$(MIN) $(SWIFT) -o build/obj/ElbowRoom-x86_64
	lipo -create build/obj/ElbowRoom-arm64 build/obj/ElbowRoom-x86_64 -output $(APP)/Contents/MacOS/ElbowRoom
	cp Sources/Info.plist $(APP)/Contents/
	cp Sources/*.sh $(APP)/Contents/Resources/
	chmod +x $(APP)/Contents/Resources/*.sh
	codesign --force --sign "$(SIGN)" $(APP)

# Both only touch a temporary folder.
test:
	mkdir -p build/obj
	swiftc Sources/Smart.swift Tests/main.swift -o build/obj/tests && build/obj/tests
	bash Tests/scripts.sh

install: build
	-pkill -x ElbowRoom
	rm -rf $(DEST) && mkdir -p $(HOME)/Applications && cp -R $(APP) $(DEST)
	open $(DEST)

# Turn off "Open at login" in Options first, or remove ElbowRoom from System Settings > General > Login Items.
uninstall:
	-pkill -x ElbowRoom
	rm -rf $(DEST)
	-defaults delete io.github.datasadeqist.elbowroom 2>/dev/null

clean:
	rm -rf build
