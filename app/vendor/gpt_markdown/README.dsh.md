# 本目录是 gpt_markdown 的本地副本（vendor），不是本项目源码。

# 原因
#   gpt_markdown 1.4.1 的 lib/shared_render.dart 里有一个穷尽 switch
#   （switch (Theme.of(context).platform)），缺 TargetPlatform.ohos 分支，
#   在 HarmonyOS 目标上编译报：
#     Error: The type 'TargetPlatform' is not exhaustively matched by the
#     switch cases since it doesn't match 'TargetPlatform.ohos'.
#   上游尚未提供 ohos 支持，故本地保留一份打了一行补丁的副本。

# 改动（共三处，补丁可 upstream）
#   1) lib/shared_render.dart：在 `case TargetPlatform.fuchsia:` 之后增加
#      `case TargetPlatform.ohos:`，让鸿蒙与 Android/iOS/fuchsia 同属
#      「触摸设备 → 表格不画横向滚动条」这一分支。
#
#   2) lib/plusparse/{definitions,inline_parser}.dart（2026-12-02 真机）：
#      链接/图片目标串走 CommonMark 反斜杠反转义，会把 Windows 路径里的
#      `\.` 吃掉 —— `D:\…\data\.tmp\out\cmp3.png` 变成 `D:\…\data.tmp\out\cmp3.png`，
#      客户端拿一个不存在的路径去 roots/resolve，界面报「不在授权目录内」，
#      看着像权限问题。修法：目标串若像 Windows 路径（`C:\`/`C:/` 盘符或
#      `\\server` UNC）就**不**做反斜杠反转义；其余目标串照旧按 CommonMark 处理
#      （`[a](https://e.com/a\*b)` 仍要变成 `a*b`）。
#      实现在 definitions.dart 的 `looksLikeWindowsPath` / `unescapeDestination`，
#      inline_parser.dart 的 inline link 与 link reference 两处解码改走它；
#      链接 title 不经过这一层。回归：app/test/md_destination_test.dart。
#
#   3) lib/plusparse/autolink_scan.dart + lib/custom_widgets/markdown_config.dart
#      + lib/gpt_markdown.dart（2026-12-10）：正文里的**裸工作区路径**也能点。
#      上游只把 http/https/mailto/xmpp 当链接，`D:/ai/x/shot.png` 是纯文字，
#      用户得先复制路径再去找文件面板。这里加一个开关 `autolinkPaths`
#      （GptMarkdown / GptMarkdownConfig 同名参数，默认 false）：
#      · 只认三种绝对形式 —— 盘符 `D:/` `D:\`、UNC `\\server\share`、
#        POSIX `/abs/x.md`；末段必须带扩展名，`and/or`、`C:/setup` 不会变蓝。
#      · 链接地址就是**路径原文**（反斜杠归一成 `/`），不加 `file://` ——
#        POSIX 运行时 `toFilePath()` 会把它变成 `/D:/x/y.png`。
#      · App 侧只在结算后打开（`md_view.dart` 传 `autolinkPaths: !streaming`）：
#        流式期半截路径会先成链再重排，肉眼看到一次抖。
#      回归：app/test/md_path_link_test.dart。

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
