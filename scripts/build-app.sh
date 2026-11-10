#!/bin/zsh
# 编译并打包成 小克额度栏.app，默认本机自签名（ad-hoc）
# 用法：./scripts/build-app.sh [--install]
#      SIGN_ID="Developer ID Application: …" ./scripts/build-app.sh   用开发者证书签名（强化运行时，可公证）
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="1.3.0"
APP="dist/小克额度栏.app"
swift build -c release --arch arm64
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Logos"
cp .build/release/XiaokeBar "$APP/Contents/MacOS/XiaokeBar"
cp Resources/Logos/*.pdf "$APP/Contents/Resources/Logos/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>小克额度栏</string>
  <key>CFBundleDisplayName</key><string>小克额度栏</string>
  <key>CFBundleIdentifier</key><string>com.zjp73.xiaokebar</string>
  <key>CFBundleExecutable</key><string>XiaokeBar</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSLocalNetworkUsageDescription</key><string>小克快传：在同一个 Wi-Fi 下找到你的其他设备，直接传文字、图片、文件和搬家数据。</string>
  <key>NSBonjourServices</key><array><string>_xiaoke-drop._tcp</string></array>
  <key>NSAppleEventsUsageDescription</key><string>点桌面宠物的气泡时，切到这个会话所在的终端标签页。</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>CFBundleDevelopmentRegion</key><string>zh-Hans</string>
  <key>CFBundleLocalizations</key><array><string>zh-Hans</string><string>zh-Hant</string><string>en</string><string>ja</string><string>ko</string><string>de</string><string>fr</string><string>es</string><string>it</string><string>pt-BR</string></array>
</dict></plist>
PLIST
# 本机有开发者证书就自动用它签：签名固定后「录屏」等系统权限只要授权一次，
# 不然每次编译签名都变，截图功能每次更新都要重新授权。SIGN_ID=- 可强制本机自签名
if [[ -z "${SIGN_ID:-}" ]]; then
  SIGN_ID=$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)
fi
[[ "${SIGN_ID:-}" == "-" ]] && SIGN_ID=""
if [[ -n "${SIGN_ID:-}" ]]; then
  codesign --force --options runtime --timestamp --entitlements Resources/XiaokeBar.entitlements -s "$SIGN_ID" "$APP"
  codesign --verify --strict --verbose=2 "$APP"
else
  codesign --force --deep -s - "$APP"
fi
if [[ "${1:-}" == "--install" ]]; then
  mkdir -p ~/Applications
  rm -rf ~/Applications/小克额度栏.app
  cp -R "$APP" ~/Applications/
  # 装好后删掉编译目录里的那份，免得聚焦搜索/启动台里出现两个小克，点错了开出第二个
  rm -rf "$APP"
  echo "已安装到 ~/Applications/小克额度栏.app"
fi
if [[ -d "$APP" ]]; then echo "打包完成：$APP"; fi
