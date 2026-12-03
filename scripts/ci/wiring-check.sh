#!/usr/bin/env bash
# 接线机检：bridge/ 写了协议、UI 里没人用 = 功能在 app 里看不见。
# 判定逻辑与豁免名单见 wiring-check.py 头注释。
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
exec python3 scripts/ci/wiring-check.py
