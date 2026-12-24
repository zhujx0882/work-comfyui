#!/bin/bash
# 智驾 AI 接管只读检查。
# 只读取本机文件与进程/服务状态；不访问云端、不调用生成服务、不打印密钥。
set -uo pipefail
cd "$(dirname "$0")/../.."
root="$PWD"
ok(){ printf '  ✓ %s\n' "$*"; }
warn(){ printf '  ! %s\n' "$*"; }
section(){ printf '\n== %s ==\n' "$*"; }

section "仓库"
echo "路径 ${root}"
echo "分支 $(git branch --show-current) · HEAD $(git log -1 --format='%h %s')"
modified=$(git -c core.quotepath=false status --short | awk 'substr($0,1,2)!="??"' | wc -l | tr -d ' ')
untracked=$(git -c core.quotepath=false status --short | awk 'substr($0,1,2)=="??"' | wc -l | tr -d ' ')
echo "工作区：已修改 ${modified} 项 · 未跟踪 ${untracked} 项（保留，不清理）"
git -c core.quotepath=false diff --stat | tail -1 | sed 's/^/  /'

section "系统与工具"
echo "macOS $(sw_vers -productVersion) · $(uname -m)"
echo "$(swiftc --version 2>/dev/null | head -1)"
for name in python3 node claude; do
  found=$(command -v "${name}" 2>/dev/null || true)
  if [[ -n "${found}" ]]; then ok "${name} ${found}"; else warn "未找到 ${name}（完整 test.sh 的网页测试需要）"; fi
done

section "源码清单"
cd "${root}/desktop"
build_list=$(sed -n 's/^sources=(\(.*\))$/\1/p' build.sh | tr ' ' '\n' | grep '\.swift$' | sort)
test_list=$(grep '^swiftc ' test.sh | tr ' ' '\n' | grep '\.swift$' | sort)
disk_list=$(find . -maxdepth 1 -name '*.swift' -exec basename {} \; | sort)
test_only=$(comm -13 <(printf '%s\n' "${build_list}") <(printf '%s\n' "${test_list}"))
missing_from_build=$(comm -13 <( { printf '%s\n' "${build_list}"; printf '%s\n' "${test_only}"; } | grep . | sort -u ) <(printf '%s\n' "${disk_list}") || true)
missing_from_test=$(comm -13 <(printf '%s\n' "${test_list}") <(printf '%s\n' "${build_list}") || true)
if [[ -z "${missing_from_build}" ]]; then
  ok "磁盘 $(printf '%s\n' "${disk_list}" | grep -c .) 个 Swift 文件：生产 $(printf '%s\n' "${build_list}" | grep -c .) 个，测试 $(printf '%s\n' "${test_only}" | grep -c .) 个"
else warn "既不在 build.sh 也不在 test.sh：${missing_from_build}"; fi
[[ -z "${missing_from_test}" ]] && ok "build.sh 源均在 test.sh" || warn "未列入 test.sh：${missing_from_test}"
if grep -q -- '-DTESTING' <(grep '^swiftc ' test.sh) && ! grep -q -- '-DTESTING' build.sh; then ok "测试入口与生产入口分离"; else warn "TESTING 标志检查异常"; fi

section "应用包"
script_ver=$(grep 'CFBundleShortVersionString' build.sh | grep -o '[0-9][0-9.]*' | head -1)
echo "build.sh 版本 ${script_ver}"
declare -a hashes=()
for app in "${HOME}/Applications/智驾AI.app" "${root}/desktop/dist/智驾AI.app"; do
  echo "  ${app}"
  if [[ -f "${app}/Contents/Info.plist" ]]; then
    ver=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${app}/Contents/Info.plist" 2>/dev/null)
    num=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "${app}/Contents/Info.plist" 2>/dev/null)
    echo "    版本 ${ver}（${num}）"
    if codesign --verify --strict "${app}" 2>/dev/null; then ok "签名校验通过"; else warn "签名待核对"; fi
    h=$(shasum -a 256 "${app}/Contents/MacOS/Zhijia" 2>/dev/null | cut -d' ' -f1)
    echo "    可执行摘要 $(printf %s "${h}" | cut -c1-16)…"
    hashes+=("${h}")
  else warn "尚无应用包"; fi
done
if [[ ${#hashes[@]} -eq 2 && -n "${hashes[0]}" && "${hashes[0]}" == "${hashes[1]}" ]]; then ok "安装版与构建版可执行文件一致"; else warn "安装版与构建版不一致或缺失"; fi
[[ -L "${HOME}/Desktop/智驾AI.app" ]] && ok "桌面链接 -> $(readlink "${HOME}/Desktop/智驾AI.app")" || warn "桌面链接缺失"

section "运行进程"
procs=$(ps -eo pid,lstart,comm | awk -v bin="${HOME}/Applications/智驾AI.app/Contents/MacOS/Zhijia" '$NF==bin')
if [[ -n "${procs}" ]]; then echo "${procs}" | sed 's/^/  /'; else echo "  未发现智驾进程"; fi

section "后台服务"
for name in idle maintenance evolution; do
  plist="${HOME}/Library/LaunchAgents/studio.zhijia.yun.${name}.plist"
  [[ -f "${plist}" ]] && installed="plist 已登记" || installed="plist 未登记"
  info=$(launchctl print "gui/$(id -u)/studio.zhijia.yun.${name}" 2>/dev/null | awk -F' = ' '/^[[:space:]]*(state|runs|last exit code|run interval) =/{gsub(/^[[:space:]]+/,"",$1); printf "%s=%s ",$1,$2}')
  if [[ -n "${info}" ]]; then ok "${name} · ${installed} · ${info}"; else warn "${name} · ${installed} · 服务未加载"; fi
done

section "作品数据"
for path in '导演工程/工程.sqlite3' '拍摄经验/experience.sqlite3'; do
  file="${HOME}/Movies/智驾作品/${path}"
  if [[ -f "${file}" ]]; then
    size=$(du -h "${file}" | cut -f1)
    wal=$([[ -f "${file}-wal" ]] && echo " · WAL 存在" || echo "")
    ok "${path}（${size}${wal}）"
  else warn "未找到 ${path}"; fi
done

printf '\n检查结束。只读，未访问云端，未调用生成服务。\n'
