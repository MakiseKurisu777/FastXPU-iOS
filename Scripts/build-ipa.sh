#!/usr/bin/env bash
# FastXPU 未签名 IPA 出包脚本（参考 mediakit-ios/Scripts/build-ipa.sh 改造）
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
/bin/sh Scripts/check-release-config.sh FastXPU/Core/Secrets.swift

read_set() { grep -E "^$1[[:space:]]*=" BuildSettings.xcconfig | sed -E 's/.*=[[:space:]]*//' | tr -d '\r' | head -1; }
MARKETING_VERSION="$(read_set MARKETING_VERSION)"
CURRENT_PROJECT_VERSION="$(read_set CURRENT_PROJECT_VERSION)"
if [ -z "$MARKETING_VERSION" ] || [ -z "$CURRENT_PROJECT_VERSION" ]; then
  echo "版本号读取失败，检查 BuildSettings.xcconfig" >&2; exit 1
fi
echo "版本 $MARKETING_VERSION (build $CURRENT_PROJECT_VERSION)"

BUILD_DIR="$ROOT/Build"
rm -rf "$BUILD_DIR/Release-iphoneos" "$BUILD_DIR/Payload"
mkdir -p "$BUILD_DIR"

xcodebuild -project FastXPU.xcodeproj -target FastXPU -configuration Release \
  -sdk iphoneos SYMROOT="$BUILD_DIR" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  CODE_SIGN_ENTITLEMENTS="" ENABLE_BITCODE=NO build | tail -20

APP="$BUILD_DIR/Release-iphoneos/FastXPU.app"
[ -d "$APP" ] || { echo "没找到 $APP" >&2; exit 1; }

mkdir -p "$BUILD_DIR/Payload"
ditto "$APP" "$BUILD_DIR/Payload/FastXPU.app"
IPA="$BUILD_DIR/FastXPU-$MARKETING_VERSION-build$CURRENT_PROJECT_VERSION-unsigned.ipa"
rm -f "$IPA"
(cd "$BUILD_DIR" && ditto -c -k --sequesterRsrc --keepParent Payload "$(basename "$IPA")")
unzip -tq "$IPA"

# 出包后自动丢进桌面共享目录（ReimsShare），方便从虚拟机取到 Windows 再装手机
# 真实共享目录是挂载点 ReimsShareMount；桌面 ReimsShare 只是指向它的快捷方式
SHARE="/Users/reims/ReimsShareMount"
[ -d "$SHARE" ] || SHARE="/Users/reims/Desktop/ReimsShare/ReimsShareMount"
if [ -d "$SHARE" ]; then
  cp -f "$IPA" "$SHARE/" && echo "已复制到共享目录: $SHARE/$(basename "$IPA")"
else
  echo "共享目录不存在，包留在 $BUILD_DIR" >&2
fi

echo "---- 自检 ----"
lipo -archs "$APP/FastXPU"
/usr/libexec/PlistBuddy -c 'Print :UIDeviceFamily' "$APP/Info.plist" | tr '\n' ' '; echo
/usr/libexec/PlistBuddy -c 'Print :MinimumOSVersion' "$APP/Info.plist"
/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist"
/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Info.plist"
/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Info.plist"

# 桌面不可写时（例如虚拟机里 Desktop 属主是 root）就留在 Build/ 下
OUT="$HOME/Desktop/构建应用工作区/构建成果"
if [ -w "$HOME/Desktop" ]; then
  mkdir -p "$OUT"
  cp "$IPA" "$OUT/"
  echo "IPA: $OUT/$(basename "$IPA")"
else
  echo "IPA: $IPA"
fi
