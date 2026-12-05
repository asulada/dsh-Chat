#!/usr/bin/env python3
"""接线机检：bridge/ 下写了协议、UI 里却没人用的文件。

为什么要有这一条：CLIENT-GAP-INVENTORY 的「全量完成」是按帧/能力位对账的，
协议层写全了、analyze 绿、docs-check 绿，但**没有调用点**——功能在 app 里
根本看不见。2026-12-03 审计出 7 个这样的文件（3872 行），所以固化成闸门。

判定：从 app/lib/ui/ 出发做一次 import 可达性 BFS；bridge 下的文件若不可达
且不在 ALLOW（传输层/内部实现/有意走 REST 的）里，就需要接线。
退出码 1 = 有 MUST_WIRE 里的文件仍不可达。
"""
from __future__ import annotations

import re
import sys
from collections import deque
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
LIB = ROOT / "app" / "lib"
BRIDGE = LIB / "bridge"
UI = LIB / "ui"

# Windows 控制台默认 GBK，脚本里的 ✅/❌ 会抛 UnicodeEncodeError（退出码跟着变成 1，
# 看着像「接线缺失」）。改成 UTF-8 输出，别的平台无副作用。
if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")

# 必须有调用点：写完整了却没人用，等于没做。
MUST_WIRE = {
    "files_frames.dart",
    "files_transfer.dart",
    "command_frames.dart",
    "workspace_changes.dart",
    "team_frames.dart",
    "plugin_frames.dart",
    "capability_gate.dart",
    "device_tools_binder.dart",
}

# 传输层/内部实现/有意走 REST：允许没有 UI 直接引用。
ALLOW = {
    "gateway.dart",
    "gateway_api.dart",
    "gateway_rest.dart",
    "gateway_kernel.dart",
    "gateway_schedule.dart",
    "gateway_events.dart",
    "gateway_binary.dart",
    "binary_frames.dart",
    "mobile_channel.dart",
    "models.dart",
    "credentials.dart",
    "device.dart",
    "dlog.dart",
    "capabilities.dart",
    "history_page.dart",
    "projections.dart",
    "tool_call.dart",
    "goal.dart",
    "bridge_version.dart",
    "workspace_manage.dart",
    # 图片二进制：协议就绪，但内核 prompt 只认 text/image(内联)/file(receiptId)，
    # 没有「按 receiptId 引用图片」的形态，所以发送仍走内联 base64；
    # 这条属于被内核契约卡住，不是客户端没接（见 CLIENT-GAP-INVENTORY 3.4 的结论）。
    "image_transfer.dart",
    "device_tools.dart",
    "device_tools_controller.dart",
    "device_tool_outcome.dart",
    "device_tools_native.dart",
    "plugin_models.dart",
    "plugin_catalog.dart",
    "plugin_progress.dart",
    "files_models.dart",
    "command_frames.dart.bak",
}

IMPORT_RE = re.compile(r"""^\s*(?:import|export)\s+['"]([^'"]+)['"]""", re.M)


def imports_of(path: Path) -> list[Path]:
    try:
        text = path.read_text(encoding="utf-8")
    except OSError:
        return []
    out: list[Path] = []
    for spec in IMPORT_RE.findall(text):
        if spec.startswith("package:dshchat/"):
            target = LIB / spec[len("package:dshchat/"):]
        elif spec.startswith(("dart:", "package:")):
            continue
        else:
            target = (path.parent / spec).resolve()
        if target.suffix != ".dart":
            continue
        if target.is_file():
            out.append(target)
    return out


def main() -> int:
    if not UI.is_dir() or not BRIDGE.is_dir():
        print("::error::找不到 app/lib/ui 或 app/lib/bridge")
        return 1

    seen: set[Path] = set()
    queue: deque[Path] = deque(p for p in UI.rglob("*.dart"))
    while queue:
        cur = queue.popleft()
        cur = cur.resolve()
        if cur in seen:
            continue
        seen.add(cur)
        queue.extend(imports_of(cur))

    orphans = []
    for f in sorted(BRIDGE.glob("*.dart")):
        if f.name.startswith(".") or f.name.endswith(".g.dart"):
            continue
        text = f.read_text(encoding="utf-8", errors="ignore")
        if text.lstrip().startswith("part of") or "\npart of " in text[:200]:
            continue
        if f.resolve() in seen:
            continue
        if f.name in ALLOW:
            continue
        orphans.append(f)

    missing = [f for f in orphans if f.name in MUST_WIRE]
    if orphans:
        print("接线自检：bridge/ 下没有 UI 调用点的文件")
        for f in orphans:
            lines = len(f.read_text(encoding="utf-8", errors="ignore").splitlines())
            mark = "❌ 必须有调用点" if f.name in MUST_WIRE else "· 允许（未列入 MUST_WIRE）"
            print(f"  {mark}  bridge/{f.name}  （{lines} 行）")
    else:
        print("接线自检：bridge/ 下所有协议文件都有 UI 调用点 ✅")

    if missing:
        print(f"❌ 接线机检失败：{len(missing)} 个文件写了协议但没人调用")
        return 1
    print("✅ 接线机检通过")
    return 0


if __name__ == "__main__":
    sys.exit(main())
