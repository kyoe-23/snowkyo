#!/bin/bash
# Snowkyo.app 만들기: ./scripts/build.sh  (끝나면 build/Snowkyo.app)
#   --install  만든 앱을 /Applications (Finder의 '응용 프로그램')로 옮기고 실행
set -euo pipefail
cd "$(dirname "$0")/.."

LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

swift build -c release

APP="build/Snowkyo.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Snowkyo "$APP/Contents/MacOS/Snowkyo"
cp Resources/Info.plist "$APP/Contents/Info.plist"

if [ ! -f build/AppIcon.icns ]; then
    ICONSET="build/AppIcon.iconset"
    rm -rf "$ICONSET"
    swift scripts/make-icon.swift "$ICONSET"
    iconutil -c icns "$ICONSET" -o build/AppIcon.icns
    rm -rf "$ICONSET"
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

codesign --force --sign - "$APP"
echo "만들었습니다: $APP"

if [ "${1:-}" = "--install" ]; then
    DEST="/Applications/Snowkyo.app"
    pkill -x Snowkyo 2>/dev/null || true
    sleep 0.5
    # 예전에 ~/Applications 에 설치한 것이 있으면 정리한다
    OLD="$HOME/Applications/Snowkyo.app"
    if [ -d "$OLD" ]; then
        "$LSREGISTER" -u "$OLD" 2>/dev/null || true
        rm -rf "$OLD"
    fi
    rm -rf "$DEST"
    # 복사하지 않고 옮겨서, 앱 목록에 Snowkyo가 두 개 뜨지 않게 한다
    "$LSREGISTER" -u "$PWD/$APP" 2>/dev/null || true
    mv "$APP" "$DEST"
    "$LSREGISTER" -f "$DEST" 2>/dev/null || true
    open "$DEST"
    echo "설치하고 실행했습니다: $DEST"
fi
