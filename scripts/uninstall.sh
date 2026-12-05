#!/bin/bash
# Snowkyo 지우기: ./scripts/uninstall.sh
#   --all  빌드 결과물(.build, build)까지 지운다
set -euo pipefail
cd "$(dirname "$0")/.."

LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
APP="/Applications/Snowkyo.app"   # build.sh --install 이 설치하는 곳
BUNDLE_ID="io.github.kyoe-23.snowkyo"

pkill -x Snowkyo 2>/dev/null && echo "Snowkyo를 종료했습니다" || true
sleep 0.5

if [ -d "$APP" ]; then
    "$LSREGISTER" -u "$APP" 2>/dev/null || true
    rm -rf "$APP"
    echo "앱을 지웠습니다: $APP"
fi

if defaults read "$BUNDLE_ID" >/dev/null 2>&1; then
    defaults delete "$BUNDLE_ID"
    echo "설정을 지웠습니다"
fi

if [ "${1:-}" = "--all" ]; then
    rm -rf .build build
    echo "빌드 결과물을 지웠습니다"
fi

echo "로그인 시 열기를 켜 두었다면 시스템 설정 → 일반 → 로그인 항목에서 Snowkyo를 빼 주세요."
