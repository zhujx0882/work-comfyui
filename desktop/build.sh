#!/bin/bash
set -eu
cd "$(dirname "$0")"
out="$PWD/dist/智驾AI.app"
mkdir -p "$out/Contents/MacOS" "$out/Contents/Resources" dist/Studio.iconset
export MACOSX_DEPLOYMENT_TARGET=15.0
swiftc -parse-as-library Engine.swift Tunnel.swift Cloud.swift Idle.swift Automation.swift Studio.swift PowerPanel.swift App.swift -o "$out/Contents/MacOS/Zhijia" -framework SwiftUI -framework AVFoundation -framework Security
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" Assets/Studio.png --out "dist/Studio.iconset/icon_${size}x${size}.png" >/dev/null
  sips -z "$((size*2))" "$((size*2))" Assets/Studio.png --out "dist/Studio.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
cp dist/Studio.iconset/icon_128x128.png "$out/Contents/Resources/StudioMark.png"
if [[ -f "$out/Contents/Resources/Studio.icns" ]]; then mv "$out/Contents/Resources/Studio.icns" "dist/old-icon-$$.icns"; fi
iconutil -c icns dist/Studio.iconset -o "$out/Contents/Resources/StudioPlay.icns"
cat > "$out/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
<key>CFBundleIdentifier</key><string>studio.zhijia.yun</string>
<key>CFBundleName</key><string>智驾AI</string>
<key>CFBundleDisplayName</key><string>智驾AI</string>
<key>CFBundleExecutable</key><string>Zhijia</string>
<key>CFBundleIconFile</key><string>StudioPlay</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.5.0</string>
<key>CFBundleVersion</key><string>8</string>
<key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict>
</plist>
PLIST
codesign --force --sign - "$out"
codesign --verify --strict "$out"
plutil -lint "$out/Contents/Info.plist"
if [[ "${1:-}" = "--install" ]]; then
  dest="$HOME/Applications/智驾AI.app"
  link="$HOME/Desktop/智驾AI.app"
  if [[ -e "$dest" ]] && [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$dest/Contents/Info.plist")" != studio.zhijia.yun ]]; then echo '同名应用已存在'; exit 1; fi
  mkdir -p "$HOME/Applications"
  if [[ -f "$dest/Contents/Resources/Studio.icns" ]]; then mv "$dest/Contents/Resources/Studio.icns" "dist/previous-icon-$$.icns"; fi
  ditto "$out" "$dest"
  codesign --verify --strict "$dest"
  if [[ ! -e "$link" && ! -L "$link" ]]; then ln -s "$dest" "$link"; fi
  touch "$dest"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$dest"
  if [[ -L "$link" && "$(readlink "$link")" = "$dest" ]]; then
    ln -s "$dest" "$link.new.$$"
    mv -fh "$link.new.$$" "$link"
    touch -h "$link"
  fi
  echo "已安装 $dest"
fi
