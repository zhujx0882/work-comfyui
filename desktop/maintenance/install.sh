#!/bin/bash
# Run as the desktop user. No login keys or account identifiers are copied.
set -euo pipefail
umask 077
cd "$(dirname "$0")"
label=studio.zhijia.yun.maintenance
domain="gui/$(id -u)"
root="$HOME/Library/Application Support/studio.zhijia.yun"
jobs="$HOME/Library/LaunchAgents"
plist="$jobs/$label.plist"
if [ "$(id -u)" = 0 ]; then echo "请在智驾所在的 Mac 用户下安装。"; exit 1; fi
if [ ! -s "$root/maintenance.target" ] || [ ! -s "$root/maintenance.json" ]; then
    echo "请先核实智驾巡检的实例绑定。"; exit 1
fi
if /bin/launchctl print "$domain/$label" >/dev/null 2>&1; then
    echo "服务已加载，保留当前计划和运行中的检查。"; exit 0
fi
mkdir -p "$jobs"
tmp=$(mktemp -d "$root/.agent.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
/usr/bin/swiftc -parse-as-library MaintenanceAgent.swift -o "$tmp/maintenance-agent"
/usr/bin/codesign --force --sign - "$tmp/maintenance-agent"
/usr/bin/codesign --verify --strict "$tmp/maintenance-agent"
/usr/bin/install -m 700 ../maintenance.sh "$tmp/maintenance.sh"
cfg="$tmp/$label.plist"
p=/usr/bin/plutil
$p -create xml1 "$cfg"
$p -insert Label -string "$label" "$cfg"
$p -insert ProgramArguments -array "$cfg"
$p -insert ProgramArguments.0 -string "$root/maintenance-agent" "$cfg"
$p -insert ProgramArguments.1 -string tick "$cfg"
$p -insert RunAtLoad -bool true "$cfg"
$p -insert ProcessType -string Background "$cfg"
$p -insert StartCalendarInterval -array "$cfg"
# Calendar wake events coalesce on wake. Only due checks access the network.
for ((i=0; i<12; i++)); do
    $p -insert "StartCalendarInterval.$i" -dictionary "$cfg"
    $p -insert "StartCalendarInterval.$i.Minute" -integer "$((i*5))" "$cfg"
done
$p -lint "$cfg"
mv -f "$tmp/maintenance-agent" "$root/maintenance-agent"
mv -f "$tmp/maintenance.sh" "$root/maintenance.sh"
mv -f "$cfg" "$plist"
/bin/launchctl enable "$domain/$label"
/bin/launchctl bootstrap "$domain" "$plist"
/bin/launchctl print "$domain/$label" >/dev/null
echo "已加载 $label"

