#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=13.0
swift build -c release
BIN="$(swift build -c release --show-bin-path)"
APP="$PWD/dist/Tucklet.app"
CONTENTS="$APP/Contents"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources" .build
install -m 755 "$BIN/Tucklet" "$CONTENTS/MacOS/Tucklet"
strip -x "$CONTENTS/MacOS/Tucklet"
cp Resources/Info.plist "$CONTENTS/"
cp LICENSE NOTICE.md "$CONTENTS/Resources/"
swift Scripts/Icon.swift "$PWD/.build/AppIcon.iconset"
iconutil -c icns .build/AppIcon.iconset -o "$CONTENTS/Resources/AppIcon.icns"
plutil -lint "$CONTENTS/Info.plist"
codesign --force --sign "${SIGN_IDENTITY:--}" --options runtime --timestamp=none "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$PWD/dist/Tucklet-macOS-$(uname -m).zip"
du -sh "$APP"
