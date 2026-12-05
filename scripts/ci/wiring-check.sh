#!/usr/bin/env bash
# 接线机检：bridge/ 写了协议、UI 里没人用 = 功能在 app 里看不见。
# 判定逻辑与豁免名单见 wiring-check.py 头注释。
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1

# Windows 上 `python3` 常是 Microsoft Store 的占位程序（能 command -v 到、
# 但一跑就 exit 49 且没有输出），所以逐个试到能真正执行为止。
for py in "${PYTHON:-}" python3 python py; do
  [ -n "$py" ] || continue
  command -v "$py" >/dev/null 2>&1 || continue
  if "$py" -c 'import sys' >/dev/null 2>&1; then
    exec "$py" scripts/ci/wiring-check.py
  fi
done

echo "❌ 找不到可用的 Python（试过 \$PYTHON / python3 / python / py）" >&2
echo "   Ubuntu CI 自带 python3；Windows 本机可设 PYTHON=<python.exe 的绝对路径>" >&2
exit 2
