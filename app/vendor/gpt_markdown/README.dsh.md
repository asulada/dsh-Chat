# 本目录是 gpt_markdown 的本地副本（vendor），不是本项目源码。

# 原因
#   gpt_markdown 1.4.1 的 lib/shared_render.dart 里有一个穷尽 switch
#   （switch (Theme.of(context).platform)），缺 TargetPlatform.ohos 分支，
#   在 HarmonyOS 目标上编译报：
#     Error: The type 'TargetPlatform' is not exhaustively matched by the
#     switch cases since it doesn't match 'TargetPlatform.ohos'.
#   上游尚未提供 ohos 支持，故本地保留一份打了一行补丁的副本。

# 改动（两处，补丁都可 upstream）
#   1) lib/shared_render.dart：在 `case TargetPlatform.fuchsia:` 之后增加
#      `case TargetPlatform.ohos:`，让鸿蒙与 Android/iOS/fuchsia 同属
#      「触摸设备 → 表格不画横向滚动条」这一分支。（见上「原因」）
#   2) lib/plusparse/{definitions,inline_parser}.dart（2026-12-02）：链接/图片
#      目标的转义口径。CommonMark 会把 `\.` 之类的反斜杠转义吃掉，而 Windows
#      路径里 `\` 就是分隔符，`data\.tmp` 被解析成 `data.tmp` → 客户端拿一个
#      不存在的路径去取字节，桥回 404，界面报「文件不在授权目录内」（真机案例：
#      D:\Programs\Toonflow-app\data\.tmp\h3test\out\cmp3.png）。
#      改法：新增 `looksLikeWindowsPath()` / `unescapeDestination()`，目标串
#      整条像 Windows 绝对路径（`C:\…`、`C:/…`、UNC `\\server\…`）时原样保留，
#      其余仍按 CommonMark 反转义；`inline_parser.dart` 的两处 URL 解码与
#      `definitions.dart` 的 `_decode`（链接定义）都改走 `unescapeDestination`。
#      回归：app/test/md_destination_test.dart。

# 版本
#   上游 gpt_markdown 1.4.1（pub.dev），BSD 风格许可证见本目录 LICENSE
#   （Copyright (c) 2025-2026 Plusfinity AI, Inc. and gpt_markdown contributors）。
#   升级上游版本时：重新解包 → 重打上面两处补丁 → 保留本说明。

example/
test/
CHANGELOG.md
CONTRIBUTING.md
MIGRATION.md
README.md
analysis_options.yaml
