#!/bin/bash
# Each scheduled run is pinned to the originally selected desktop configuration.
# Only Zhijia reads Keychain items or communicates with the provider.
set -euo pipefail
cd "$(dirname "$0")"
bin="$HOME/Applications/智驾AI.app/Contents/MacOS/Zhijia"
case "${1:-}" in
  check|bind|run|resume) ;;
  *) echo "用法 maintenance.sh check | bind | run | resume" >&2; exit 2 ;;
esac
[ -x "$bin" ] && [ -s maintenance.target ] || { echo "智驾未安装或巡检目标未登记。"; exit 1; }
actual=$(for k in managedID managedProject hostKey sshCommand; do
    /usr/bin/defaults read studio.zhijia.yun "$k" || exit 1
done | /usr/bin/shasum -a 256 | /usr/bin/cut -d ' ' -f1)
if [ "$actual" != "$(<maintenance.target)" ]; then
    echo "优云绑定已变更，请重新确认巡检对象。未操作。"; exit 1
fi
/usr/bin/codesign --verify --strict "$HOME/Applications/智驾AI.app"
/usr/bin/grep -a -q -e '--maintenance-run' "$bin" || { echo "当前智驾版本不支持维护巡检。"; exit 1; }
if [ "$1" = run ] && [ ! -e maintenance.json ]; then
    "$bin" --maintenance-bind
fi
exec "$bin" "--maintenance-$1"
