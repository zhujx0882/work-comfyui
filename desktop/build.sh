#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out="$PWD/dist/智驾AI.app"
mkdir -p "$out/Contents/MacOS" "$out/Contents/Resources" dist/Studio.iconset
export MACOSX_DEPLOYMENT_TARGET=15.0
sources=(Engine.swift ScreenReplay.swift ScienceKit.swift Science.swift SciencePlay.swift Evolution.swift EvolutionLab.swift LabReport.swift EvolutionView.swift H3Writing.swift H3Acceleration.swift DirectNetwork.swift NetworkMeter.swift Production.swift Quality.swift StillFeedback.swift PictureAcceptance.swift ImageReview.swift PortraitStyle.swift PortraitSet.swift RepairStages.swift ShotRouting.swift SmartDispatch.swift StillCandidates.swift DirectorRouting.swift ReferenceStudio.swift ReferencePanel.swift ShotEnd.swift ActionEvidence.swift ActionRehearsal.swift MotionRepair.swift Wardrobe.swift MaskPainter.swift Tone.swift TaskCenter.swift ShotProgress.swift ProjectResources.swift AutoFilm.swift ShotDoctor.swift Recovery.swift FilmWriting.swift ContinuityPlan.swift JoinReview.swift PromptInspector.swift PromptDelivery.swift CloudMirror.swift SceneEdit.swift Cinema.swift Looks.swift Workspace.swift FilmTools.swift Voices.swift VoiceLibrary.swift Series.swift DirectorView.swift CaptionGuard.swift EditingRoom.swift Mix.swift ShotEditor.swift WorkflowInfo.swift Creation.swift Publishing.swift PostStatus.swift Imitation.swift WriterModels.swift Tunnel.swift Storage.swift CloudArchive.swift Cloud.swift Maintenance.swift IdleGuard.swift Idle.swift Automation.swift Studio.swift PowerPanel.swift FilmPanel.swift PostBrowser.swift PostCenter.swift Gallery.swift GalleryShots.swift AssetPreview.swift GalleryEdit.swift PipelineAudit.swift ShotPlanning.swift RepairLadder.swift ShotGraph.swift DeliveryGate.swift LearningLoop.swift App.swift)
# Keep the same signed executable for repeat installs, including local ad hoc builds.
# 优先使用环境变量 ZHJ_SIGN_IDENTITY，其次读取 desktop/signing-identity（本机 40 位指纹，不是私钥）。
identity="${ZHJ_SIGN_IDENTITY:-}"
if [[ -z "$identity" && -f "$PWD/signing-identity" ]]; then
  identity="$(tr -d '[:space:]' < "$PWD/signing-identity")"
fi
identity="${identity:--}"
if [[ "$identity" != "-" && ! "$identity" =~ ^[[:xdigit:]]{40}$ ]]; then
  echo "ZHJ_SIGN_IDENTITY 或 signing-identity 需填写代码签名证书的 40 位指纹" >&2
  exit 1
fi
stamp=dist/desktop-build.sha256
fingerprint=$(
  { printf '%s\n' "$identity" "$MACOSX_DEPLOYMENT_TARGET" "$(uname -m)"
    swiftc --version
    shasum -a 256 build.sh network_meter.py science_epub.py cloud_storage.py Assets/Studio.png Assets/Qwen/*.wav "${sources[@]}"
  } | shasum -a 256 | cut -d' ' -f1
)
if [[ -f "$stamp" && "$(cat "$stamp")" == "$fingerprint" ]] &&
   codesign --verify --strict "$out" 2>/dev/null; then
  echo "构建输入未变，复用已签名应用"
else
rm -f "$stamp"
swiftc -parse-as-library "${sources[@]}" -o "$out/Contents/MacOS/Zhijia" -framework SwiftUI -framework AVKit -framework AVFoundation -framework Security
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" Assets/Studio.png --out "dist/Studio.iconset/icon_${size}x${size}.png" >/dev/null
  sips -z "$((size*2))" "$((size*2))" Assets/Studio.png --out "dist/Studio.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
rm -f "$out/Contents/Resources/h3_models.py"
cp network_meter.py science_epub.py cloud_storage.py "$out/Contents/Resources/"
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
<key>CFBundleShortVersionString</key><string>4.50.98</string>
<key>CFBundleVersion</key><string>276</string>
<key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict>
</plist>
PLIST
mkdir -p "$out/Contents/Resources/Qwen"
rm -f "$out/Contents/Resources/Qwen/"*.wav
cp Assets/Qwen/{Serena,Uncle_Fu,Vivian}.wav "$out/Contents/Resources/Qwen/"
codesign --force --sign "$identity" "$out"
codesign --verify --strict "$out"
printf '%s\n' "$fingerprint" > "$stamp"
fi
plutil -lint "$out/Contents/Info.plist"
if [[ "${1:-}" = "--install" ]]; then
  dest="$HOME/Applications/智驾AI.app"
  link="$HOME/Desktop/智驾AI.app"
  if [[ -e "$dest" ]] && [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$dest/Contents/Info.plist")" != studio.zhijia.yun ]]; then echo '同名应用已存在'; exit 1; fi
  if [[ -d "$dest" && "$identity" == "-" ]] && codesign -dv "$dest" 2>&1 | grep '^Authority=' >/dev/null; then
    echo "已安装版使用证书签名，请指定原 ZHJ_SIGN_IDENTITY 后安装" >&2
    exit 1
  fi
  mkdir -p "$HOME/Applications"
  if [[ -f "$dest/Contents/Resources/Studio.icns" ]]; then mv "$dest/Contents/Resources/Studio.icns" "dist/previous-icon-$$.icns"; fi
  rm -f "$dest/Contents/Resources/h3_models.py"
  rm -f "$dest/Contents/Resources/Qwen/"{Dylan,Eric,Aiden,Ono_Anna,Sohee,Ryan}.wav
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
