#!/bin/bash
# Builds VoiceRelay.app and packs it into a distributable DMG.
#
#   ./scripts/package-dmg.sh            # uses VERSION=1.0.0
#   VERSION=1.1.0 ./scripts/package-dmg.sh
#
# The first available codesigning identity is used automatically (for local
# builds that is usually Apple Development), so TCC grants for Accessibility
# and Screen Recording survive rebuilds. With no identity it falls back to
# ad-hoc; set CODESIGN_IDENTITY=- to force ad-hoc explicitly.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-1.0.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
if [ -z "${CODESIGN_IDENTITY:-}" ]; then
  CODESIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(.*\)"/\1/p' | head -1)"
  CODESIGN_IDENTITY="${CODESIGN_IDENTITY:--}"
fi
export VERSION BUILD_NUMBER CODESIGN_IDENTITY

./scripts/build-app.sh release

APP="build/VoiceRelay.app"
STAGE="build/dmg"
ARCH="$(uname -m)"
if [ "$ARCH" = "arm64" ]; then
  DMG="build/VoiceRelay-${VERSION}-macos-arm64.dmg"
else
  DMG="build/VoiceRelay-${VERSION}.dmg"
fi

rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/VoiceRelay.app"
ln -s /Applications "$STAGE/Applications"

cat > "$STAGE/首次打开说明.txt" <<'TXT'
VoiceRelay 安装说明
==================

1. 把 VoiceRelay.app 拖进 Applications 文件夹。

2. 首次打开如果提示“无法验证开发者”：
   在 Finder 里右键 VoiceRelay → 打开 → 再点“打开”；
   或到 系统设置 › 隐私与安全性，点“仍要打开”。

3. 按 App 内的引导：
   - 授予“辅助功能”权限（必须，用于把文字写进当前输入框）；
   - 下载语音模型（约 155 MB，只需一次）；
   - 手机安装 VoiceRelay APK 或 iOS 版源码构建，扫码配对。

注意：本安装包未做 Apple 公证，所以首次打开需要手动确认。
TXT

echo "==> hdiutil"
hdiutil create \
  -volname "VoiceRelay ${VERSION}" \
  -srcfolder "$STAGE" \
  -ov -format UDZO \
  "$DMG"

echo "==> $DMG"
shasum -a 256 "$DMG"
