#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
echo "项目 $(pwd)"
git branch --show-current
git log -1 --format='%h %s'
git -c core.quotepath=false status --short | awk '{a[substr($0,1,2)]++} END{for(k in a)print "工作区",k,a[k]}'
cd desktop
sw_vers -productVersion
swiftc --version | head -1
for name in python3 node claude; do command -v "$name" || echo "未在 PATH 找到 $name"; done
grep -E 'CFBundle(ShortVersionString|Version)' build.sh
for app in "$HOME/Applications/智驾AI.app" "$PWD/dist/智驾AI.app"; do
  echo "$app"
  if [[ -f "$app/Contents/Info.plist" ]]; then
    /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist"
    codesign --verify --strict "$app" && echo 签名校验通过 || echo 签名待核对
    shasum -a 256 "$app/Contents/MacOS/Zhijia"
  else echo 尚无应用包; fi
done
ps -eo pid,lstart,comm | grep '/MacOS/Zhijia$' || true
for name in idle maintenance evolution; do
  echo "$name"
  launchctl print "gui/$(id -u)/studio.zhijia.yun.$name" 2>/dev/null | grep -E '^[[:space:]]*(state|runs|last exit code|run interval) =' |head -5 || echo 服务未加载
done
for path in '导演工程/工程.sqlite3' '拍摄经验/experience.sqlite3'; do
  if [[ -f "$HOME/Movies/智驾作品/$path" ]];then echo "已找到 $path";else echo "未找到 $path";fi
done
echo "检查结束。没有检查云端实时状态，也没有调用生成服务。"
