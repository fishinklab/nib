#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
bundle=${NIB_BUNDLE_ID:-dev.fishink.nib}
[[ "$bundle" =~ ^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$ ]] || { echo 'Bundle ID 无效' >&2; exit 2; }
app="${NIB_APP_DIR:-$HOME/Applications}/Nib.app"
if [[ -f "$app/Contents/Info.plist" ]] && [[ $(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist") != "$bundle" ]]; then
  echo '目标已有不同标识的应用，请设置 NIB_APP_DIR' >&2
  exit 1
fi
identity=${NIB_SIGN_IDENTITY:--}
if [[ "$identity" == auto ]]; then
  identity=$(security find-identity -v -p codesigning | awk '/"Apple Development:/ && !id {id=$2} END{print id}' || true)
  identity=${identity:--}
fi
swift build -c release
bin=$(swift build -c release --show-bin-path)
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Helpers"
install -m 755 "$bin/NibApp" "$contents/MacOS/Nib"
install -m 755 "$bin/NibHost" "$contents/Helpers/NibHost"
cat >"$contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$bundle</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleExecutable</key><string>Nib</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>zh-Hans</string></array>
<key>LSHasLocalizedDisplayName</key><true/>
<key>CFBundleDisplayName</key><string>Nib</string>
<key>CFBundleName</key><string>Nib</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>15</string>
<key>CFBundleShortVersionString</key><string>1.1.4</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSUIElement</key><true/>
<key>NSAppleEventsUsageDescription</key><string>记录当前浏览器标签页的链接与标题</string>
<key>NSMicrophoneUsageDescription</key><string>录制语音速记</string>
<key>NSSpeechRecognitionUsageDescription</key><string>将语音速记转为文字</string>
</dict></plist>
PLIST
plutil -lint "$contents/Info.plist"
write_display_name() {
  local dir="$contents/Resources/$1.lproj"
  mkdir -p "$dir"
  cat >"$dir/InfoPlist.strings" <<STRINGS
"CFBundleDisplayName" = "$2";
"CFBundleName" = "$2";
STRINGS
  plutil -lint "$dir/InfoPlist.strings"
}
write_display_name en Nib
install -m 644 Resources/AppIcon.icns "$contents/Resources/AppIcon.icns"
write_display_name zh-Hans 落笔
codesign --force --sign "$identity" "$contents/Helpers/NibHost"
codesign --force --sign "$identity" "$app"
codesign --verify --deep --strict --verbose=2 "$app"
if [[ "$app" == "$HOME/Applications/Nib.app" ]]; then
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$app"
fi
