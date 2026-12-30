#!/bin/bash
# Builds VicoZero.app. Works offline once ./setup.sh has run.
set -euo pipefail
cd "$(dirname "$0")"
[[ -f vendor/models/en-ru-uk.tzf ]] || { echo "Run ./setup.sh first."; exit 1; }
APP=VicoZero.app
identity() { codesign -d -r- "$APP" 2>/dev/null || true; }
OLD_ID=$(identity)
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/models"
swiftc -O -swift-version 5 -target arm64-apple-macosx13.0 main.swift Window.swift TalkKey.swift \
  -import-objc-header vendor/tinyasr/include/tinyasr.h \
  vendor/tinyasr/target/release/libtinyasr.a -Xlinker -dead_strip -o "$APP/Contents/MacOS/VicoZero"
cp Info.plist "$APP/Contents/"
cp icon/AppIcon.icns "$APP/Contents/Resources/"
cp vendor/models/* "$APP/Contents/Resources/models/"
cp LICENSE NOTICE "$APP/Contents/Resources/"
# To sign with another certificate, such as an Apple Developer ID, put its name in a file called .signing
SIGN_AS=$(cat .signing 2>/dev/null || echo "VicoZero Local") # The default is from ./make-cert.sh
security find-certificate -c "$SIGN_AS" >/dev/null 2>&1 || SIGN_AS=-
codesign --force --sign "$SIGN_AS" "$APP"
# macOS ties the Accessibility permission to the app's identity. If that changed, clear the old record, or its
# switch in System Settings looks on but does nothing.
if [[ "$OLD_ID" != "$(identity)" ]]; then
  tccutil reset Accessibility io.github.venkatesh188.vicozero >/dev/null 2>&1 || true
  echo "Allow Accessibility again when you open this build."
fi
echo "Built $APP ($(du -sh "$APP" | cut -f1))"
