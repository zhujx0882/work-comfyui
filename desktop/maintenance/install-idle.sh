#!/bin/bash
# Install the per-login watcher. The same signed desktop executable provides the
# headless entry point and handles all Keychain, cloud and SSH operations.
set -euo pipefail
umask 077
label=studio.zhijia.yun.idle
domain="gui/$(id -u)"
root="$HOME/Library/Application Support/studio.zhijia.yun"
app="$HOME/Applications/智驾AI.app"
bin="$app/Contents/MacOS/Zhijia"
jobs="$HOME/Library/LaunchAgents"
plist="$jobs/$label.plist"
if [[ "$(id -u)" = 0 || ! -s "$root/maintenance.json" ]];then
    echo "请先核对当前用户的优云巡检目标。";exit 1
fi
/usr/bin/codesign --verify --strict "$app"
grep -a -q -e '--idle-guard' "$bin" || { echo "请先更新智驾。";exit 1; }
mkdir -p "$jobs"
if /bin/launchctl print "$domain/$label" >/dev/null 2>&1;then
    echo "监控已在运行，保留当前计时。";exit 0
fi
tmp="$(mktemp -d "$root/.guard.XXXXXXXX")"
trap 'rm -rf "$tmp"' EXIT
cfg="$tmp/$label.plist"
p=/usr/bin/plutil
$p -create xml1 "$cfg"
$p -insert Label -string "$label" "$cfg"
$p -insert ProgramArguments -array "$cfg"
$p -insert ProgramArguments.0 -string "$bin" "$cfg"
$p -insert ProgramArguments.1 -string "--idle-guard" "$cfg"
$p -insert RunAtLoad -bool true "$cfg"
$p -insert KeepAlive -bool true "$cfg"
$p -insert ThrottleInterval -integer 20 "$cfg"
$p -insert ProcessType -string Background "$cfg"
$p -insert StandardOutPath -string "$root/idle-service.log" "$cfg"
$p -insert StandardErrorPath -string "$root/idle-service-error.log" "$cfg"
$p -lint "$cfg"
mv -f "$cfg" "$plist"
/bin/launchctl enable "$domain/$label"
/bin/launchctl bootstrap "$domain" "$plist"
/bin/launchctl print "$domain/$label" >/dev/null
echo "已加载 $label"

