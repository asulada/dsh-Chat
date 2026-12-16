# AGENTS.md — dsh-Chat 工程宪法

> 本文件是每次会话**必然读到**的那份约定。本工程由 AI 自主开发，规矩写在前面，
> 谁（包括未来的 AI 会话）动手前先读完这条。与 `dsh-remote-bridge` / `dsh-companion`
> 的宪法同源同制度，按客户端特色裁剪——**各边职责不同，不要互相照抄**。
> 本仓现含两个客户端形态：`app/`（Flutter 一套代码，Android + iOS + **鸿蒙**，Android 已发版）
> 与 `app/ohos/`（Flutter-OH 鸿蒙宿主工程，2026-11-25 起步）。
> 旧 ArkUI 原生版 `harmony/` 已于 2026-11-27 移除，只保留本机签名材料 `harmony/signing/`（不入库）。

---

## 0. 一分钟上手

| 我想… | 先读 |
|---|---|
| 知道设计基准（颜色/字号/布局怎么来的） | `docs/design-tokens.md` |
| 知道协议怎么接 | `dsh-remote-bridge/docs/api/openapi.yaml` + `asyncapi.yaml` + `docs/project/API.md` |
| 知道某目录干什么 | 本文件 §3 + `docs/STRUCTURE.md` |
| 复刻得像不像 | `ref/md-shot-*.png`（官方 6 屏基准）、`ref/official-*.png`（空态/深色/抽屉）与装机截图对比 |
| 离屏看渲染（不装机） | `flutter test test/render_md_test.dart` / `render_mark_test.dart` |
| 踩过的坑 / 排障触发词 | `docs/project/PITFALLS.md` |

## 1. 本项目是什么（边界）

- **一句话**：本仓承载 DSH Chat 客户端——`app/`（Flutter 一套代码，Android + iOS + 鸿蒙），
  复刻官方 DeepSeek App 的**界面**，
  对话内容由本机的 `dsh-remote-bridge`（REST `/api/v1` + WS `/ws/mobile`）提供。
- **上游依赖**：`dsh-remote-bridge` ≥ 2.10.0（协议 v3）。本仓**只消费协议**，不改协议。
- **不是什么**：不是官方客户端的分支；不接官方服务器；不逆向官方 APK 的代码/资源。

## 2. 法律红线（用户 2026-11-02 定，起步就不得违犯）

1. **产物标识符零 DeepSeek**：applicationId / bundle id / bundleName / 类名 / 资源名 /
   应用显示名 / About 文案，一律不含 `deepseek`（不区分大小写）。当前注册名：
   `com.dsh.dshchat`，显示名 `DSH Chat`（Android applicationId、鸿蒙 bundleName
   —— `app/android` 与 `app/ohos/AppScope/app.json5` —— 同名同源，改包名两平台一起改，
   先改本条再动 `app/android`、`app/ohos/AppScope/app.json5` 与 `app/ios`）。
2. **不复用官方资产**：官方 APK 里的图标、字体、so、混淆资源一个都不拷贝；
   图标自绘或用开源图标集（Material Symbols / 自绘 path）。
3. **仿界面不冒品牌**：布局、间距、配色对齐官方是工程要求；但启动页 logo、
   关于页、客服/官网链接等品牌触点必须用本工程自己的。
4. 本仓原名 `dsh-flutter-deepseek`（改名纪律：旧名仅此行留档），2026-11-03 已整体改名为
   **`dsh-Chat`**（目录、文档、测试路径、设备 ID 前缀全部同步，`ref/daemon-stack.txt` 等历史快照除外）。
   现在**仓库名、目录名、产物标识符里都没有 `deepseek`**，可以公开源码。
   改名纪律：任何新增文件/文档不得再出现旧名（`scripts/ci/docs-check.sh` 会拦住）。

## 3. 目录与嵌套

```
dsh-Chat/
  AGENTS.md            ← 本文件（工程根 = 宪法所在）
  docs/                ← design-tokens.md / STRUCTURE.md（平铺）
  docs/project/         ← README（索引）/ RELEASE（发版手册）/ PITFALLS（坑位台账）
  ref/                 ← 官方基准材料（css/apk/截图），只读，不参与构建
  app/                 ← flutter 工程根（Android+iOS+鸿蒙，Android 已发版）
    lib/
      design/          ← tokens.dart（设计 token 单一来源）
      bridge/          ← gateway.dart（WS）/ models.dart（协议模型）/ credentials.dart / device.dart / dlog.dart
      ui/              ← chat_page / chat_state / composer / connect_page / md_view /
                         md_code_block / md_table / message_actions / process_group /
                         sessions_drawer / brand_mark
    android/ ios/      ← 平台壳（改动要在提交说明里点名）
    ohos/              ← 鸿蒙宿主工程（Flutter-OH 生成，2026-11-25 起）
      AppScope/        ← 应用级配置 app.json5（bundleName=com.dsh.dshchat）
      entry/src/main/  ← ets 插件源码（entryability/pages/plugins）+ module.json5 + 资源
      hvigor/          ← hvigor 工程配置（json5/ts）
    vendor/            ← 本仓打补丁的第三方包（gpt_markdown，见 README.dsh.md）
  harmony/signing/     ← 仅本机保留的鸿蒙签名材料（.gitignore 已拉黑，不入库；2026-11-27 起）
  reports/             ← 客户端调查报告集中目录（.gitignore 已拉黑，不入库；2026-12-14 起）
```

铁律：
- **目录嵌套 ≤ 3 层**（用户长期规矩）；`lib/` 下子目录只许 `design/`、`bridge/`、`ui/` 三个。
- **平台豁免（用户已批，2026-11-25）**：`app/ohos/` 的 ArkTS 工程结构由 DevEco/hvigor 约定死，豁免嵌套限制
  （`AppScope/`、`entry/src/main/ets/{entryability,pages,plugins,platform}`、`hvigor/`）。
- 严禁 `/tmp`（用户长期规矩）；临时文件进 `app/build/` 或用户家目录。
- **调查报告统一放 `reports/`**（2026-12-14 用户口径）：新写的审核/排查/复盘报告不散落仓库根目录，整目录不入库。
- `ref/` 只进参考材料，**绝不**被 `app/` 的 Dart/gradle 或 `app/ohos/` 的 ets/hvigor 引用。

## 4. 设计 token 纪律（「严格对称」怎么落地）

- 单一来源：`docs/design-tokens.md`（由 `ref/main.pretty.css` 官方 Web token +
  真机 6 屏像素实测合成）。**改样式先改 token 文档，再改 `lib/design/tokens.dart`，再改 UI**。
- UI 代码里禁止出现裸颜色/裸字号（`Color(0xFF3964FE)`、`fontSize: 24` 这类）；
  一律引用 `DsColors` / `DsTypography` / `DsSpacing`。review 时 grep `Color(0x` 兜底。
- 官方 Web 与 App 实测不一致时，**以 App 实测为准**（我们复刻的是 App）。

## 5. 协议纪律

- bridge 协议的事实来源是 bridge 仓 `docs/api/`（openapi/asyncapi）与 `docs/project/API.md`；
  kotlin-sdk `MobileGatewayClient.kt` 是参考实现。
- 发现协议文档与 bridge 实际行为不符：**去 bridge 仓开 issue**，本仓不许私自兼容魔改。
- 关键常量（子协议 `dsh-mobile-v1`、hello.protocol=3、close 4001=鉴权失败）
  只写在 `lib/bridge/gateway.dart` 一处，加注释指向 bridge 文档锚点。
- 推送流（`chat.message.delta`/`committed`/`resyncRequired`）必须处理背压与重连；
  重连退避 1s→2s→4s→8s→16s 封顶 30s（与 kotlin-sdk 一致）。

## 6. 命令（本地唯一可信口径）

```sh
# 工具链一次性引入（2026-11-25 起，tools/ 统一口径）
source /media/wangke/OFFICE/workspace/tools/env.sh

cd app
flutter pub get          # 依赖变更后必跑
flutter analyze          # 提交前必绿
flutter test             # 有测试后提交前必绿
flutter build apk --debug          # Android 真机验证前
flutter build hap --debug --no-codesign   # 鸿蒙 HAP（本机无签名，走 unsigned）
flutter build apk --release --target-platform android-arm64   # 发版 APK（只 arm64）
flutter build hap --release --no-codesign  # 发版 HAP（AOT；需先补 product 版 patched SDK，见 `docs/project/PITFALLS.md`）
```

文档与 Git 门禁（仓库根执行）：

```sh
bash scripts/ci/docs-check.sh   # STRUCTURE.md 契约机检（CI 第一道闸门）
# 推送（须用户同意，见 §10）：本仓只有 origin 一个目标
git push origin main            # 分支
git push origin <tag>           # tag 逐个推，不用 --tags
```

- **工具链根目录（2026-11-25 起，AGENTS.md §7 用户要求「正式使用的非源码类工具统一放 tools/」）**：
  `/media/wangke/OFFICE/workspace/tools/`
  - `env.sh` —— 唯一入口，先 `source` 它再跑任何构建命令。里面设了
    `FLUTTER_ROOT=$DSH_TOOLS/flutter-oh`（**Flutter-OH 3.50.0+ohos-1.4.3，三端统一 SDK**）、
    `JAVA_HOME=$DSH_TOOLS/jdk17`、`ANDROID_HOME=$DSH_TOOLS/sdk`、
    `GRADLE_USER_HOME=$DSH_TOOLS/gradle-home`、`DEVECO_SDK_HOME=$DSH_TOOLS/ohos-sdk/sdk`、
    `HOS_SDK_HOME`、`HDC_HOME`、`DEVECO_HOME`、`DEVECO_NODE_HOME`、
    `FLUTTER_OHOS_STORAGE_BASE_URL=https://flutter-ohos.obs.cn-south-1.myhuaweicloud.com`，
    并把 ohos-sdk 的 bin/ohpm/hvigor/tool/node 与 hdc 加进 PATH。
  - `flutter-oh/` —— Flutter-OH SDK（atomgit.com/oh-flutter/flutter_flutter，tag `3.50.0+ohos-1.4.3`）。
    **只能用这一个 SDK 跑三端**：material_ui/cupertino_ui 已切 CPF ohos fork（见 `docs/project/PITFALLS.md` 的 material_ui 穷尽 switch），
    上游 Flutter 编译不过 `case TargetPlatform.ohos:`。
  - `ohos-sdk/` —— HarmonyOS SDK **API 26**（26.0.0.105）。**API 18 不够**，OH-Flutter 1.4.3 要求 26。
  - `sdk/`（Android）、`jdk17/`、`gradle-home/`、`npm-cache/`、`dsh-home/`。
  - gradle 依赖走国内镜像（腾讯 gradle wrapper 镜像），pub 走 flutter-io.cn。
  - ⚠️ **不 source `tools/env.sh` 就构建会踩**：用系统 `/usr/lib/android-sdk` 报
    `LicenceNotAcceptedException: Failed to install the following Android SDK packages ... ndk;28.2.13676358`。
- 真机：vivo V2080A（serial 9540718532001JR），`adb` 在
  `…/tools/sdk/platform-tools/adb`。vivo 装机拦截页需勾风险确认再点继续安装。

**Windows 侧（当前主力机，2026-12-03 起实跑验过）**：工具链集中在 `D:\env\`，
Flutter-OH 在 **`D:\env\flutter-oh`**（`3.50.0+ohos-1.3.3`，`bin/cache/dart-sdk` 是 Windows 原生 exe），
因此**这台机器能跑 `analyze`／`test`**（Linux 那台的工具链仍在 `/media/wangke/OFFICE/workspace/tools/`）：

```sh
cd /d/ai/dsh-Chat/app
PUB_CACHE=D:/pc /d/env/flutter-oh/bin/flutter pub get      # PUB_CACHE 必须换短路径，见 §11
PUB_CACHE=D:/pc /d/env/flutter-oh/bin/flutter analyze --no-pub
PUB_CACHE=D:/pc /d/env/flutter-oh/bin/flutter test --no-pub
```

`flutter analyze`／`flutter test` 的输出**要重定向到文件再看**（直接管道只剩 stderr，看起来像没输出）；
末尾提示的 `[!] No Hmos SDK found. Try setting the HOS_SDK_HOME` 只影响 HAP 构建，不影响这两道门禁。

**鸿蒙（`app/ohos/`，2026-11-25 起口径，全部实跑验证过）**：

```sh
source /media/wangke/OFFICE/workspace/tools/env.sh   # 含 hvigorw/ohpm/hdc/node
cd app
flutter build hap --debug --no-codesign    # 产物 app/build/ohos/hap/entry-default-unsigned.hap（不入库）
```

- 鸿蒙签名与 AGC 上架材料保留在本机 `harmony/signing/`（**绝不入库**，.gitignore 已拉黑）；
  旧的 `harmony/docs/RELEASE.md` 已随 ArkTS 工程移除，签名步骤见 `docs/project/RELEASE.md`。
- `app/ohos/local.properties` 由本机路径生成（hwsdk.dir / flutter.sdk），**不入库**；
  换机器要重跑 `flutter create --platforms ohos` 或手改这两行。
- 真机：HarmonyOS 6.0 手机（API 26）。2026-11-25 起步时 `hdc list targets` 为空、尚未装机；
  之后 Flutter-OH 版已完成真机验证（配对、聊天、会话、分享、TTS、选图、通知与点击回跳，
  截图见 README「实际效果」）。release HAP 仍需 AGC 正式签名。

## 7. 代码纪律

- **单文件 ≤ 500 行**（Dart 心智负担高于 TS？低于 Kotlin，折中取 500）。超了拆文件，不许 `// ignore` 糊弄。
- 禁 `print`（用 `debugPrint`）；禁 `dynamic` 满天飞（协议模型必须显式 `fromJson`/`toJson`，字段可空性如实声明）。
- 每个 bridge 帧模型要有 JSON round-trip 单元测试（构造 → toJson → fromJson → 字段相等）。
- 样式值必须有 token 依据（§4）；新 UI 元素先在 `design-tokens.md` 登记。
- `flutter analyze` 的 warning 不许积压；info 级要注释理由才能留着。

**ArkTS（`app/ohos/` 插件）追加条目**：

- 单文件 ≤ 500 行；禁 `any`/`unknown` 满天飞，协议与通道数据结构显式定义 class + `fromJson`。
- ArkTS 不是 TypeScript：禁结构化破坏性赋值、禁运行时改对象 shape、禁对象 interface 联合 type 判别；
  import 不带 `type` 修饰符。
- 日志统一走插件里的 Dlog/AppLog 封装，不直调 `hilog`；插件只做通道转发，业务状态机放 `app/lib/`。

## 8. 文档同步（同提交）

| 改动 | 同一提交内必须同步 |
|---|---|
| 新增/移动/删除 `lib/` 下文件 | `docs/STRUCTURE.md` 的清单表 |
| 新增/修改设计 token | `docs/design-tokens.md` + `lib/design/tokens.dart` 一起 |
| 协议用法变更（新增帧/字段） | 在 `docs/STRUCTURE.md` 的 bridge 章节登记引用的协议版本 |
| 依赖变更 | pubspec 注释说明用途；新增重量级依赖（>10 传递依赖）先在本文件登记 |

门禁靠人肉 + grep：提交前自查「文档改了吗」；AI 会话开场先读本文件。

## 9. 对外表述纪律（同源三仓共守）

- 「仿官方界面」表述只用于工程内部沟通；对外（README、release notes）写
  「DSH Chat — client for dsh-remote-bridge（Android / iOS / HarmonyOS）」，
  不写「DeepSeek 克隆」。
- 未装机验证过的功能不许写「已完成」；真机截图是验收证据。
- 推送/发布类远端动作未经用户明确同意不做（同源规矩）。

## 10. Git 渠道与推送纪律（纪律与姊妹仓同源，远端拓扑按本仓 fork 实况）

**两远端拓扑**（2026-12-04 按 fork 实况改写）：

| remote | 平台 | 地址 | 角色 |
|---|---|---|---|
| `origin` | GitHub | `git@github.com:asulada/dsh-Chat.git` | **主站**，日常唯一推送目标；源码、Issue、Release、CI 都在这儿 |
| `westanke` | GitHub | `https://github.com/westanke/dsh-Chat.git` | **上游**（只 fetch，不推），版本基线见 `docs/project/RELEASE.md` §0.1 |

- 本仓是 `asulada/dsh-Chat`，**没有 Gitee / AtomGit 远端**。下列工具属于**上游线**
  （`westanke/*` → Gitee 主站 + AtomGit 备站），本仓不用：
  `scripts/setup-remotes.sh`、`scripts/push-all.sh`、`scripts/ci/mirror-push.sh`、
  `scripts/sync-gitee-release.sh`、`scripts/release.sh --publish`、
  `.gitcode/workflows/release-android.yml`。
- **Gitee → GitHub 的镜像与 Release 回填已删除**（2026-12-05 用户要求「去掉从 gitee 同步包的逻辑」：
  删掉 `.github/workflows/mirror-sync.yml` 与 `scripts/ci/sync-releases.py`）。本仓与 Gitee 之间
  不再有任何自动通路：包只由 `release.yml` 在 GitHub 上出，Release 也只建在 GitHub。
- 本仓的发布只走 GitHub：打 tag → `release.yml` 出 APK / 未签名 IPA 并建 Release；
  应用内更新检查查的也是 `asulada/dsh-Chat`（`app/lib/bridge/release_check.dart` 的 `_repo`），
  配套桥的版本检查查 `asulada/dsh-remote-bridge`（`app/lib/bridge/bridge_version.dart`）。
- 两远端一律走 **SSH**（`~/.ssh/id_ed25519_github`），本机没有
  PAT（`~/.config/dsh-git/tokens.conf` 为空），不要改成 HTTPS —— 那会要求 token。
- 首次配远端：`git remote add origin git@github.com:asulada/dsh-Chat.git`、
  `git remote add westanke https://github.com/westanke/dsh-Chat.git`
  （**别跑 `scripts/setup-remotes.sh`**，它配的是上游那三个远端）。

**版本号口径（2026-12-13 用户口径：学桥的 semver，认 major/minor 就够）**：

- `major` = 不兼容（协议主版本跳号、对外契约改语义、本地存储/分享格式不可迁移）；
  `minor` = 向后兼容的新能力（新页面/新设置/消费新能力位/读新字段）；`patch` = 修 bug、文案、重构。
- 唯一真源 `app/pubspec.yaml` 的 `version: <name>+<code>`；同提交同步 `app/ohos/AppScope/app.json5`
  的 `versionName`/`versionCode`，`versionCode` 必须比上个 Release 大。详见 `docs/project/RELEASE.md` §2.5。

**推送纪律（铁律）**：

- **禁止**：推送（push / release / tag / 上传产物）未经用户**明确同意**。
  本地 commit、构建、测试、清理、写文档可直接做。
- 推送目标只有 `origin`（`asulada/dsh-Chat`）：分支 `git push origin main`，
  tag **逐个** `git push origin <tag>`（不用 `git push --tags` —— 远端有任意同名旧 tag 会整条被拒）。
- 历史分叉时确认内容一致才可用 `--force-with-lease`，**绝不允许**裸 `--force`。

**提交纪律**：

- 提交信息用 `<type>(<scope>): <中文摘要>`，如 `feat(bridge): 心跳 25s 可配`。
- 一次提交只做一件事；改了 `lib/` 就必须同提交改 `docs/STRUCTURE.md`（§8），
  `bash scripts/ci/docs-check.sh` 是这条的机检。
- 不提交构建产物：`app/build/`、`app/.dart_tool/`、`ref/apk-extract/`、
  `ref/deepseek.apk`、`ref/apk-resources.txt` 已在 `.gitignore`（§3 的 ref/ 例外）。
- **绝不提交凭证**：`ref/probe-token.json`、`ref/pairing.json`、`ref/math-session.txt`
  含真实 token/配对码/会话 id，已在 `.gitignore` 拉黑。往 git 历史里塞一次就得改写历史。
- **绝不提交上架资质与主体材料**：《安全评估报告》、`DSH-CHAT自评估.pdf`、标识说明函、
  `审核报告/` 等含**主体实名**与资质办理细节的材料，只在仓库外保管（`.gitignore` 已拉黑）。
  这类文件一旦入库，光 `git rm` 治不了远端历史 —— 按 `docs/project/PITFALLS.md` 的「隐私文件进过库」清理。

**CI 口径**（`.github/workflows/ci.yml`，三道闸门）：

| 闸门 | 命令 | 说明 |
|---|---|---|
| 文档 | `bash scripts/ci/docs-check.sh` | STRUCTURE.md 覆盖全部 lib/、app/ohos ets/ts 文件、无死链、无旧仓名 |
| 代码（Android/iOS/鸿蒙） | `flutter analyze` → `flutter test` | 在 `app/` 下跑；**用 Flutter-OH SDK**（`3.50.0+ohos-1.4.3`，CI 里 clone 自 atomgit；CI 与 release.yml 都用 `scripts/ci/setup-flutter-oh.sh` 引导，Linux x64 会覆盖成 CPF 工件，见 `docs/project/PITFALLS.md`）。**不能用上游 stable**：material_ui/cupertino_ui 的 ohos fork 里 `TargetPlatform.ohos` 有 89 处引用，上游 SDK 直接报 `undefined_enum_constant` |

刻意不跑 `flutter build apk` 与 `hvigorw assembleHap`：产物不入库，验收在本机真机，
CI 构建没人用（理由见 ci.yml 头注释）；鸿蒙构建需 DevEco 工具链，runner 上没有
（发版口径见 `docs/project/RELEASE.md`）。

**发版全流程（上游线历史口径，本仓不用）**：本仓（`asulada/dsh-Chat` fork）的版本线与发布方式
只看 `docs/project/RELEASE.md` §0.1 / §1 —— 只走 GitHub，`release.yml` 在 tag 上出包并建 Release。
下面这套两段式与其中的 Gitee / AtomGit 坐标是**上游线**（`westanke/*`）的记录，改上游拓扑时才参考：

- 阶段 A（本机 APK）：版本 bump（pubspec versionName+versionCode，版本号构建期注入）
  → analyze/test/docs-check 全绿 → `SKIP_CHECK=1 bash scripts/release.sh`
  （产出 `artifacts/dsh-Chat-v<ver>.apk` + README/SHA256SUMS 回填 + commit）。
- 阶段 B（双站 Release）：`SKIP_CHECK=1 bash scripts/release.sh --publish`
  （PUSH_TAGS=1 推分支+tag；建 Gitee Release 传 APK/SHA256SUMS；AtomGit 由
  `.gitcode/workflows/release-android.yml` 在 tag 上自动出 APK 并建 Release/传附件，
  本机脚本兜底建 Release 并用「tag 维度 upload_url + PUT」补传，幂等；回读验证 SHA 一致，
  AtomGit 附件缺失只提示不失败。详见 `docs/project/RELEASE.md` §3.5）。**推送须用户明确同意**（见上）。
- 阶段 C（iOS IPA，两段式：本机 Linux 打不了 iOS，产物只在 GitHub Actions macOS）：
  1. 推 tag 到 `origin`（本仓不经任何镜像，GitHub 就是源站）。
  2. `release.yml`（on: push tags v*）自动跑：ubuntu 用 `scripts/ci/setup-flutter-oh.sh` 装
     Flutter-OH 后打 APK；macos-15（arm64）用同一脚本打未签名 IPA；HAP 是可选 job
     （`vars.BUILD_HAP=true` + self-hosted `[linux, harmonyos]` runner）→ workflow artifact。
  3. 上游线要把 IPA 传上 Gitee Release 时用 `bash scripts/sync-gitee-release.sh v<ver> <run-id> ios-ipa`；
     本仓没有 Gitee 远端，不需要这一步。
- 阶段 D（GitHub Release + CI 绿检查）：`release.yml` 的 `release` job 在 tag 上自动建 Release 并挂附件
  （幂等：已存在只覆盖同名附件）。**上游线那套「Gitee 建 Release → mirror-sync 回填 GitHub」已从本仓删除**
  （2026-12-05 删 `mirror-sync.yml` 与 `sync-releases.py`），本仓不再有任何 Gitee 同步步骤。
  ⚠️ GitHub Release 资产的扩展名白名单**不收 `.app`**：上架包以 `…-harmony.app.zip` 名上传
  （**只改名不改字节**，脚本已在正文注明），`SHA256SUMS.txt` 的哈希是对未改名文件的。
  最后查 Actions 全绿（ci.yml 门禁 + release.yml 的 Android / iOS job；HAP job 启用时也要绿）。
  release.yml Android job 曾因 runner 走阿里云 maven 镜像超时失败——gradle 仓库段已改为
  `GITHUB_ACTIONS=true`（GitHub 自动注入）时跳过国内镜像直连官方源；本机与 AtomGit 国内
  runner 仍走阿里云镜像（settings.gradle.kts / build.gradle.kts）。
- token 口径：GitHub API 用 `~/.git-credentials` 里的 token（`tokens.conf` 的 github 行已 401 失效勿用）；
  Gitee/AtomGit 用 `~/.config/dsh-git/tokens.conf`。api.github.com 可达，github.com:443 被阻断。
- 错位 tag 修法：`DELETE /git/refs/tags/<tag>` 后再 `POST /git/refs`（annotated tag 的
  object.sha 是 tag 对象非 commit，核对时看 workflow head_sha）。

---

## 11. 坑位索引

**上游 2026-12 新增红线（同源三仓，务必遵守）**：

1. **行上不许挂 GlobalKey** —— 聊天页正文是两段 `SliverList`，`jumpTo` 会把行搬进另一段，GlobalKey 一跨 sliver 就 `Duplicate GlobalKey` → release 画成灰块。量行高走「回调报高度」/`_mountedRows()` 遍历，不用 GlobalKey。
2. **派生行必须 key 唯一** —— `deriveRows` 末尾过 `_dedupe()`；新行类型别拿可能重复的锚点拼 key。
3. **带 `data.requestId` 的帧要结算在途请求** —— 否则 `gateway.request()` 等到超时（发附件会一直失败）。
4. **`DsTranslateBlock` 的子项槽位恒定**（5 槽，空位用 `SizedBox.shrink()`），不许按状态改 `Column` 长度。
5. **长文本一律 `DsClampedText`**，卡片里禁止内嵌竖直滚动（会把外层列表的手势吃掉）。
6. **`keyboardUp` 必须在 Scaffold 之上算** `MediaQuery.viewInsetsOf(context).bottom > 0`（body 里被抹成 0）。
7. **翻译别照抄 `auto` 往下发**（Bing `?to=auto` 直接 400），且要按宿主 `maxTextChars` 分段。
8. **AGENTS.md 有 65,536 B 的工作区指令预算**，超了会被截尾；加条目前先 `wc -c`。

- `vivo 装机拦截` —— 安装后出现 PackageInterceptActivity：先点 checkbox「已了解应用的风险检测结果」再点「继续安装」。
- `剪贴板注入` —— vivo 拒绝后台读剪贴板，中文输入走 ADBKeyboard 或输入法直发；自动化测试用 ASCII。
- `官方 flutter_markdown 已废弃` —— 用 `gpt_markdown`；它的 API 是位置参数 `GptMarkdown(text, onLinkTap:)` 不是 `data:`。
- `FLUTTERTELEMETRY` —— 首跑 `flutter --version` 输出被遥测提示盖住，先 `--disable-analytics`。
- `nohup 会被会话回收` —— 长任务别指望 nohup 跨轮次存活，要么当轮等完，要么 job 系统。
- `gradle wrapper 下载慢` —— distributionUrl 用 `mirrors.cloud.tencent.com/gradle/`。
- `空快照树` —— Flutter 自绘界面 uiautomator 树可能没文字：`adb_ui` 自动 OCR 兜底，或 `adb_ocr`。
- `adb install 互相卡死` —— 多个 `adb install` 并存会全部挂住（设备 `mCurrentFocus=null`、应用装不上也起不来）：`ps -ef | grep "adb .*install" | awk '{print $2}' | xargs kill` 后 `adb kill-server && adb start-server`。
- `RenderRepaintBoundary 导出图` —— 要 `import 'package:flutter/rendering.dart'` 与 `import 'dart:typed_data'`，否则编译报 "isn't a type"。
- `gpt_markdown 任务列表溢出` —— 1.4.0 把 Material Checkbox 塞进 WidgetSpan，中文行高算出 ~10 万像素宽 → RenderFlex 溢出（debug 红底黄黑斜纹）：必须传 `checkboxBuilder` 自绘。
- `gpt_markdown 任务列表圆点` —— 源码 `- [x] foo` 会先被 listMarker 吃掉成无序列表项：渲染前用 `normalizeTaskLists()` 去掉列表符号。
- `外部写入不刷新` —— bridge 只在 `chat.session.event` 推 eventType（无事件体），且 `committed role=user` 分支容易漏：所有 session event 都要防抖重拉 history。
- `markdown 吃掉 Windows 路径的反斜杠` —— CommonMark 会把 `\` 当转义符，`D:\…\data\.tmp\…png` 解析成 `data.tmp`，客户端拿不存在的路径去取字节、桥回 404、界面报「不在授权目录内」——看着像授权问题。已在 vendor 的 `plusparse` 打补丁（`looksLikeWindowsPath()` / `unescapeDestination()`，见 `vendor/gpt_markdown/README.dsh.md` 第 2 条），回归 `test/md_destination_test.dart`；改 `plusparse` 后要顺手确认这条用例仍绿。
  **同一个坑的第二层（2026-12-04 真机）**：解析层把路径原样留住了，**渲染层**又按「以 `/` 开头 = 绝对路径」判，于是 `D:\Programs\…\plus4_f0.png` 落进「相对路径」分支、被会话 cwd 前缀拼成 `D:/proj/D:\Programs\…` 的垃圾路径，卡片只显示「取图失败」（`md_image.dart` 只把 `FILE_404` 译成「不在授权目录内」，其余异常一律这句，所以**光看文案会以为是网络问题**）。修法：`workspaceImagePathOf()`（`app/lib/ui/md_image.dart`）与 `workspacePathOf()`（`app/lib/ui/workspace_link.dart`）先 `replaceAll('\\','/')` 再判绝对路径，并补 `^[A-Za-z]:/`（盘符）当绝对路径。回归 `test/md_image_test.dart` 两条 + `test/workspace_link_test.dart` 两条（顺带解掉了原先 Windows 下 skip 的 `file://` 用例）。教训：**路径判据只能有一处口径**——反斜杠归一和「什么算绝对路径」散在两个函数里，就会修了上面忘下面。
- `选项文字被裁掉半句` —— 提问卡的选项是**整句话**（官方 AskQuestion 的 label 本来就是句子），用 `FilterChip` 装会把标签压成单行、右边缘裁在字形中间（2026-12-04 真机截图：三条选项各被切掉一半）。选项一律用整行的 `_OptionRow`（`app/lib/ui/question_card.dart`）：整行铺满、标签不设 `maxLines`，选中态换底色 + 右侧对勾；宁可把行撑高也不藏字。回归 `app/test/hitl_test.dart` 的「长选项整句折行显示」（断言 `didExceedMaxLines == false` 且高度 ≥ 两行）。
- `输入框被输入条盖住` —— 列表里的输入框（提问卡的自定义回答框）拿到焦点时，Flutter 的 `EditableText.showOnScreen` 只把光标「勉强塞进视口底边」，可正文视口底边本来就在输入条上沿之下 6dp（`chatListOverlap`）+ 14dp 渐隐羽化，塞进去的那一行照样看不见（2026-12-04 真机「输入框被下面的思考栏遮挡」）。别想着加大 `bottomPad` 或改 `chatListOverlap`（那会动到「滚到底时最后一条消息停在渐隐带之上」的几何）：`ChatList` 监听 `FocusManager`，焦点落进子树的 `EditableText` 就滚到底。回归 `app/test/chat_list_focus_bottom_test.dart`。
  **同一个坑的第二层（2026-12-08，抓到真凶）**：光「自己滚到底」不够——框架那一趟隐式滚动**发生在你之后**。`EditableText` 在焦点/键盘/每次光标变化时调 `RenderEditable.showOnScreen(rect:)` → `RenderViewportBase.showInViewport` → `viewport.getOffsetToReveal(descendant, …)`，而这套 reveal 计算是为普通单段滚动写的，在 `CustomScrollView(center:, anchor:)` 上会**算反方向**：实测输入框完整落在视口里（526..574，视口 60..666），却给出 `lead=263` / `trailing=-255`，把正文往下推 127dp，输入框正好塞进输入条底下。所以别去调 `bottomPad`/`chatListOverlap`/anchor，也别指望再补一次贴底：在输入框和 viewport 之间插 `ListRevealSink`（`app/lib/ui/chat_list_reveal.dart`，`RenderProxyBox` 只覆盖 `showOnScreen` 且不 super 上抛），收到请求就换成「贴底」（`ChatList._revealInnerEditable`，受设置「输入时自动滚到底部」管）。回归 `app/test/question_custom_field_visible_test.dart` 两例（含「去掉这层拦截就红」的反向核验）。
- `会话在桌面端落「未分类」` —— 手机端把会话显示在某个工作区组里，DSH 桌面端却把它算进「未分类」：因为两端分组依据不同。手机端的组名是桥按会话绝对 `cwd` 反查工作区得出的（`dsh-remote-bridge` `src/host/chat/sessions.ts:136` 的 `workspaceByLocation`），而桌面端看会话在核心里登记的 `workspaceId`；`session-create` 只带 `rootId + cwd` 时桥调 `chat/sessions.ts:254 createSession`、只把 `cwd` 交给内核，**没有工作区绑定**。口径：新会话一律走 `GatewayClient.createSessionAtLocation()`（`app/lib/bridge/gateway_api.dart`）——先按 `(rootId, cwd)` 找工作区、没有就 `REST POST /chat/workspaces` 登记（幂等），再带 `workspaceId` 建会话；`rootId` 为空时不猜根，直接退回 `rootId + cwd`。回归 `app/test/session_location_test.dart` 两例。bridge 官方口径见 `docs/project/API.md:316`（「新客户端应优先使用 workspaceId」）。
- `纯图气泡多出一条「[图片]」` —— 发图后本地先上屏一条文本为 `[图片]` 的气泡（`kImageOnlyPlaceholder`，`ChatState.send` 没有正文时的占位），服务端回显同一条是「空正文 + images」；`mergeRefreshedHistory` 原来只按 `m.text == p.text` 认领本地气泡，纯图永远配不上，会话结束（重拉历史）后本地那条就留下，变成列表尾部第二条「[图片]」（2026-12-04 真机）。口径：配对走 `_sameUserMessage()`（占位 ↔ 空正文 + images），并且用「一条回显只认领一条本地」的多重集，否则连发两张图会互相配掉。回归 `app/test/history_merge_test.dart` 两例。
- `底部条挤矮视口` —— 输入条上方那一列（排队条/思考中条/免责声明）一冒出来，正文视口就矮一截（`chat_shell.dart` 先量 composer 再定 body），而 `ScrollPosition.pixels` 不变，原本贴底的最后一行被推到新条下面——表现是「排队任务把自定义输入框遮住了」，和键盘弹起是同一件事（2026-12-05 真机）。焦点监听只覆盖「输入框刚拿到焦点」那一次，覆盖不了「焦点已在、底部条才出现」。口径：`ChatList` 监听 `ScrollMetricsNotification`（`_onScrollMetrics`），视口变矮且 `_wantsBottom` 为真、距底超 `kAtBottomTolerance` 就补一次贴底；**别**去加大 `bottomPad` 或改 `chatListOverlap`（那是「滚到底时最后一条停在渐隐带之上」的几何）。回归 `app/test/chat_list_focus_bottom_test.dart`「底部条把视口挤矮」。**上半段判据（2026-12-05 加）**：`_onScrollMetrics` 只在「变矮之前就贴着底」（`prevExtent - pos.pixels <= kAtBottomTolerance`）时才补滚——否则用户往上翻着读、在输入框里打字（草稿换行把输入条撑高）也会被拽回最底部；想彻底关掉用设置「输入时自动滚到底部」（`AppSettings.inputJumpToBottom`，默认开）。
- `排队项取消不了` —— 队列条的内容来自桥的 `projections.values.inbox`，里面**可能有引擎自己塞的项**（`sourceKind != 'user'`），它们不在内核队列里，撤回/改插话一律回 `queued item is no longer pending`（内核英文原话透传）；另外桥重新 splice inbox 会换 id，旧的本地 id 也会失效（2026-12-05 真机：条目挂在条上，点撤回弹红字，怎么点都取消不掉）。口径：`_queueWrite` 遇失配错误先 `loadChatQueue` 对齐快照，同文本同 slot/mode 的项还在就按新 id 重试一次，否则给中文说明；管理面板里非 `user` 的项不给菜单（显示「自动 · 引擎自动排入」）。回归 `app/test/queue_test.dart`「撤销已失配的排队项」两例。
- `候选目录都叫根目录` —— `locationLabel(cwd)` 对「会话就建在授权根上」一律返回「根目录」，而用户的几个授权根本身就是项目目录，于是「最近使用」四条候选长得一模一样，选不出是哪个（2026-12-05 真机）。口径：`locationTitle(cwd, {rootId, rootLabels})`（`app/lib/bridge/models.dart`）在 cwd 为空时用 `roots` 帧的根名，拿不到才退回「根目录」；sheet 的候选、`newChat()` 的沿用项、浏览器「在此目录新建会话」三处都用它。回归 `app/test/session_location_test.dart`「locationTitle」四例。
- `钉顶标题叠成一摞` —— 抽屉根分组标题用 `SliverPersistentHeader(pinned: true)` 后，若把标题直接挂在 `CustomScrollView` 的 `slivers` 根下，**钉顶没有边界**：滚过一个根目录它就永远留在顶上，三组就是三个标题同时在 15/54/194 叠着（2026-12-10 真机：「标题没有打开也停在顶部，且每个都在顶部累加，导致对话都没有空间打开了」）。口径：每个分组各自包一层 `SliverMainAxisGroup(slivers: [...])`（`app/lib/ui/drawer_org.dart` 的 `_groupSlivers` / `_archivedSlivers` / 置顶块），pinned 只在组内生效、本组滚出视口标题跟着走；折叠组（3 行）压根不钉（`pinned: collapsible && expanded`）。回归 `app/test/drawer_sticky_header_test.dart` 第三例（全折叠滚到底顶端零标题、两组摊开时同一刻只有一个标题在顶上、滚过第一组组尾后换上第二组标题）——去掉外层 `SliverMainAxisGroup` 就红。
- `展开思考后正文全灰` —— release 包里点「展开」再上下滑，正文顶部整块纯灰、怎么滑都不恢复（2026-12-12 真机）。**灰不是我们的 token**：Flutter `ErrorWidget` 在 release 下就是实心 `Color(0xF0C0C0C0)`（`packages/flutter/lib/src/rendering/error.dart:112-120`，debug 才是深红），所以灰块 = 某个 widget build 抛错被顶掉、每次重建再抛。三条纪律：① 先把错变成可读——`app/lib/main.dart` 的 `_installErrorHooks()` 已把 `FlutterError.onError` 链到 `DshLog`（写 `flutter error: …`）并把 `ErrorWidget.builder` 换成带字的 `_ErrorPanel`（`DsPalette.c75`/`caption`，见 `docs/design-tokens.md` §4.29）；厂商过滤 logcat 时没有这层就只剩一块灰。② **布局期与锁树期禁 setState**：`ScrollStartNotification` 是 `RenderViewport.performLayout` 里 `applyNewDimensions` 派发的，在它的回调里 `setState` 会报 `Build scheduled during frame`，要判 `SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks` 转 `addPostFrameCallback`（`chat_list.dart` 的 `_markScrolling()`）；`dispose` 里的 `ChangeNotifier.notifyListeners` 会报 `setState() or markNeedsBuild() called when widget tree was locked`，同法转 post-frame（`chat_sticky_collapse.dart` 的 `unregisterStickyBlock`）。③ 回归 `app/test/thinking_expand_scroll_test.dart` 按真机顺序「展开 → 边流边追加 → 上拖 → 下拖」逐段断言 `tester.takeException()` 为空；**写这类用例必须做反向核验**（还原修复要红），否则框架错误被 tester 吞掉、用例永远绿。
- `收尾思考另起一条` —— 一轮的工具过程之后、正文之前常还有一段思考；装配层若把它挂在「有正文的 assistant/message」上（`ChatMessage.reasoning`），`MessageItem` 就会在正文上方单独画一条「思考」折叠条，视觉上和上面的工具卡断成两块（2026-12-12 真机：「回答后，最后一条思考没有并入上面已调用工具，导致两个是分离的」）。口径：`HistoryPage.fromEvents` 的 assistant 分支在**收口前**调 `addThought()`（`callId="thought-<seq>"`、`name="thinking"`）把这段思考并入当前过程组，正文自己不再带 reasoning；**只有本轮没有过程组时**才留在正文上方。别在 UI 层缝（跨行读状态会破坏单行渲染约定、折叠轮错位）。回归 `app/test/models_test.dart`「收尾正文前的最后一段思考并入上面的过程组」，把合并条件改成 false 即红。
- `切后台再回来一直「连接中」` —— 用户看到「切到后台再回来，总是显示重新连接，后台没有保持网络吗」（2026-12-12 真机）。原因是后台 socket 被冻结后既没 `onDone` 也没心跳，等回前台第一帧写入触发 `onError` 才 `_onDown` 排重连，而退避早已爬到 8/16/30s——那几十秒就是在等定时器；反过来在后台排的重连也基本不会按时跑（系统晾着后台定时器）。口径：`GatewayClient.suspendForBackground()`（`app/lib/bridge/gateway.dart`）置 `_backgrounded` + 掐 `_reconnectTimer`（`_ws` 为空且状态 `connecting` 时改回 `closed`，别让界面挂「连接中」），`wakeFromBackground()` 清闸门 + `_backoffIndex=0`：活连接只补 ping（`_live.isStaleAt` 对「从没收到帧」返回 false，刚连上就切走不会误断），静默超限置 `_wakeAfterTeardown` 走 `_onDown`，没连接直接 `_attemptReconnect()` 零延迟连；`main.dart` 的 `_AppRootState` 实现 `WidgetsBindingObserver`（`resumed` 唤醒、`paused`/`hidden`/`detached` 挂起、**`inactive` 不动**）。回归 `app/test/gateway_background_test.dart` 四例，把 `if (_backgrounded && !wake)` 改成 false 即红。**第二层（同轮真机追加）**：光「回前台立刻连」还不够，顶栏在过渡期按老状态机写红色「已断开」，用户读作故障（「切换回来要重新连接，看着让人心急」）——`GatewayClient.isResuming`（真去重建连接时置真：静默超限走 `_onDown`、没连接直接 `_attemptReconnect`；活连接补 ping 不置）落 `ready`/`authFailed` 或开始等退避即撤，`chatHeaderStatus(..., resuming:)` 在 `closed`/`connecting`/`idle` 三态换成 idle 语气的「恢复连接…」，鉴权失败仍红。回归 `app/test/chat_header_status_test.dart` 三例 + `gateway_background_test` 第四例。
- `dart format 全仓会炸出 195 个文件` —— 本仓不是 formatter-clean 的（历史代码按 80 列手排，`dart format` 会重排大量无关行）。**只格式化自己改的文件**，改完 `git diff --numstat` 核一遍，发现整段无关改动就 `git checkout --` 掉重做，别把格式化噪声混进功能提交。
- `长按正文菜单一弹就没` —— 流式生成时列表每个 delta 都贴底滚一次，而选区菜单（`AdaptiveTextSelectionToolbar`）是跟着选区锚点定位的浮层，**滚动一起它就收**（2026-12-05 真机：「模型在思考的时候，正文长按，功能框刚弹出来就没了」）。探针实测：文本一字不改、只把列表滚一下，菜单同样消失；只追加文本不滚动，菜单留着——所以触发条件是滚动，不是正文变化。口径：`ChatList` 记 `_selectionHeld`（`SelectionArea.onSelectionChanged` 拿到非空选区即真），`_followBottom()` 与 `_onScrollMetrics()` 在它为真时直接返回，选区收起时补一次跟随；`_wantsBottom` 不动（用户自己滚回底部的语义不受影响）。回归 `app/test/chat_list_focus_bottom_test.dart`「长按选中后不自动贴底」。**写这类用例必须让 `streaming` 为真、且内容高度真的变化**（只追加 `streamText` 时 flutter_tester 里 markdown 的 `maxScrollExtent` 纹丝不动，用例不鉴别）。
- `正文出来又被收回去` —— 一轮可连续提交多条带正文的 `assistant/message`（工具前一句、工具后一句），`hasReplyContent` 为真时**不许当帧清 `streamText`**：接替它的 `reloadHistory` 是一次网络往返（真机实测空窗 11.4s），失败/裁剪/归档 404 时正文永远接不回来。口径是「攥住（`holdStreamText` 按段记 seq）→ 历史真含该 seq 才摘前缀；轮结束没接住就固化成 `localEcho` 消息」。回归用例 `app/test/stream_settle_test.dart`。
- `鸿蒙发版版本未同步` —— `scripts/harmony-release.sh` 把 `AppScope/app.json5` 的 `versionCode`/`versionName` 与 `pubspec` 的一致性当**硬闸门**（AGC 会拒收同版本号），版本 bump 后忘了同步会直接报「AppScope/app.json5 版本(…) 与 pubspec(…) 不一致，先同步」并中止 `.app` 打包。**发版阶段 A 之前先同步 `app/ohos/AppScope/app.json5`**（上一个版本也是在发版提交里同步的）；跑 `scripts/release.sh` 前必须 `source tools/env.sh`，否则走系统 `/usr/lib/android-sdk` 报 `LicenceNotAcceptedException: ndk;28.2.13676358`。

- `图片一直显示取图中` —— 正文里的工作区图片（`app/lib/ui/md_image.dart` 的 `DsMarkdownImage`）
  取字节失败时若抛的是 `Error`（JSON 强转的 `TypeError`、大文件 `Uint8List.fromList` 的
  `OutOfMemoryError` 都是 Error，不是 Exception），而 `_load()` 原来只写 `on Exception catch`，
  于是 `_loading` 永远停在 `true`：卡片一直停在「取图中…」、日志一片空白；而且旧代码只给
  「失败 / 未定位」开点击，卡在加载中的这张**点都点不动**，没有任何反馈出口（2026-12-06 真机报障）。
  口径：`on Object catch` 连 Error 一起收；`loader(path).timeout(60s)` 再兜一层（桥的
  `/roots/resolve` 与 `/roots/{id}/content` 各自 30s）；`_gen` 代号让过期的在途结果作废（别让慢请求
  把新图覆盖成旧图）；卡片在「在途 / 失败 / 未定位」三种状态都可点、点按 `_retry()`
  强制重取；日志写 `md image failed: <path> (<code|异常>)` + 栈前三帧。回归
  `app/test/md_image_test.dart` 三条（Error 落卡 / 不回应超时落卡 / 点按重取出图）。
  **同一个坑的第二层（2026-12-06 追加，抓到真凶）**：卡片改成显示异常类型后，真机文案是
  `取图失败（_TypeError）` —— 抛的正是 `type 'double' is not a subtype of type 'int?'`。
  病根在 `app/lib/bridge/gateway_rest.dart` 的 `gatewayResolvePath`：openapi 把
  `ResolvedPath.modifiedAt` / `size` 声明成 `integer`（`docs/api/openapi.yaml:1959-1960`），
  而桥发的是 Node 的 `stat.mtimeMs`（**带小数的毫秒**，实测 `1796516878223.6611`，
  源码 `dsh-remote-bridge/src/host/root-resolver.ts:227` `modifiedAt: info.mtimeMs`），
  客户端旧代码 `j['modifiedAt'] as int?` 于是每次都抛 —— 所以是**所有**正文工作区图片一起坏，
  不是某一条路径的事。口径：应答数字字段一律收 `num` 再截断（`ResolvedFile.fromJson` + 私有
  `_intOrNull` / `_strOrEmpty`），**协议层不许出现裸 `as int?`**；回归
  `app/test/gateway_resolve_test.dart` 两例。教训：openapi 的 `integer` 不等于线上是整数，
  Node 发出去的 float 到了 Dart 侧就是 `double`；桥侧要不要按 schema 取整，另行对 bridge 提。
  **同一个坑的第三层（2026-12-07 诊断日志）**：卡片改可读之后再报的是
  `md image failed: /d:/Programs/Toonflow-app/docs/…/ff_provider_ref.jpg (FILE_404 文件不存在或不在授权目录内)`
  —— 正文里的 Windows 路径被写成了 `/D:/Programs/…`（`file:///D:/…` 摘掉 `file:` 后会得到
  `\\D:\\…` 再归一成 `/D:/…`；模型自己拼路径时也常带这个前导斜杠）。桥把它当「当前盘根下的
  `d:` 目录」（Node `path.win32.resolve('/d:/x')` → `<cwd 盘>:\d:\x`），于是永远 404，
  界面上却读作「不在授权目录内」，又像权限问题。口径：`stripDriveSlash()`
  （`app/lib/ui/md_image.dart`，在反斜杠归一之后调用，`^/[A-Za-z]:/` → 去掉首个斜杠）由
  `workspaceImagePathOf()` 与 `workspacePathOf()` 共用 —— 依旧遵守「路径判据只能有一处口径」，
  别在两个函数里各写一份正则。回归 `app/test/md_image_test.dart` 与
  `app/test/workspace_link_test.dart` 各「盘符前多一个斜杠」一例（同时断言真 POSIX
  `/srv/…` 与无冒号的 `/d/…` 不被误伤）。
- `路径解析失败（HTTP 429）` —— 正文工作区图片一进屏几十张、每张 `roots/resolve` + `roots/{id}/content`
  两趟请求，而桥按**每个对端地址 120 次/60 秒**限流、每条鉴权请求都扣配额
  （bridge `src/host/auth.ts:265,316`、`src/host/rate-limit.ts:23`）——**429 是常态不是故障**。
  旧口径把 429 原样抛给卡片、每张图还各自立刻重试一遍，界面读作「路径解析失败（HTTP_429）」，
  看着又像路径问题（2026-12-07 真机）。口径：`withRateLimitRetry()`
  （`app/lib/bridge/gateway_retry.dart`）**只对 429 退避**（优先服务端 `Retry-After` /
  `details.retryAfterMs`，否则 1s→2s→4s、单次封顶 8s、最多 3 次），`gatewayResolvePath` 与
  `gatewayHttpBytes` 都包它，404 仍是 `FILE_404` 不改语义；渲染侧三道护栏
  `app/lib/ui/image_load_limiter.dart`：`ImageLoadLimiter`（4 并发 FIFO，靠上的先出图）、
  `FailureCooldown`（429 的路径 10s 内不再打桥，点卡片 `force` 绕过并在卡上写「请求太频繁，稍后再试」）、
  `LruByteCache`（48 MiB，替掉原先无上限的 Map）。回归 `app/test/gateway_retry_test.dart`、
  `app/test/image_load_limiter_test.dart`、`app/test/md_image_test.dart`「429 之后进冷却」。
  教训：**限流要客户端错峰，不是让每张图各自重试**。
- `发完消息会话不挪到最上面` —— 抽屉顺序只认 `DshSession.updatedAt`
  （`app/lib/ui/session_groups.dart` 的 `_compareRows`），而桥的会话清单是 **3 秒缓存**
  （`dsh-remote-bridge/src/host/chat/session-cache.ts:34` 的 `SESSIONS_TTL_MS`），
  发消息又**不在** `invalidateSessions` 的那批动作里（只有建会话/改名/归档/置顶等失效），
  客户端原先也只在「打开抽屉、建会话、重连」时重拉（`chat_page.dart` 的 `_openDrawer`、
  `chat_state.dart` 的 `_onGatewayState`）——于是「选一条历史会话发条消息」之后，
  这一行要等一会儿才跳到最上面（2026-12-07 真机反馈）。口径：`ChatState.send()` 发出即
  `_touchSessionRow()` 把本机这一行的 `updatedAt` 顶到 now（`DshSession.withUpdatedAt`，
  只改本地、不发请求），再 `_scheduleSessionsRefresh()` **等过 3.5s 缓存窗口**拉一趟真值对齐。
  **别**在发送当下就 `loadSessions()`：桥那份还是缓存里的旧快照，拉回来会把乐观值改回旧值、
  行又跳回去。回归 `app/test/session_order_test.dart` 两例。
- `资源文件磁盘缓存的落点` —— 用户口径（2026-12-08）是「缓存写手机本地盘、桥不动，做个开关，默认打开」。我当时把「切帧 / etag / pread / 不用在桥里算 sha256」读出了「要改桥」的味道，反过去问了一句，被反问「为什么要改桥侧」——教训：请求的两端，桥**本来就是其中一端**，「0 请求 0 字节」只可能发生在客户端；桥那边再怎么缓存，对桥而言仍是一次请求、一批字节。实现见 `app/lib/bridge/asset_cache.dart`：键 = 绝对路径 + **客户端自算**的弱 etag（`W/"<size base36>-<mtime base36>"`，与桥 `etagFromStat()` 同算法，bridge `src/host/file-service.ts:414-421`），新鲜窗口 10 分钟直接读盘不走网、过窗口先 `roots/resolve` 比 etag、变了才取内容落盘；桥的 openapi 没有 etag 字段，这里不许因此去改协议。开关「设置 → 通用 → 图片磁盘缓存」默认开，旁边「清理图片缓存」。回归 `app/test/asset_cache_test.dart`。
- `analyze 报一堆未定义名字` —— 合并冲突「两边都留」很容易漏掉某个方法的闭合 `}`，之后整个文件的成员被解析进上一个方法体，下游表现却是**别处**报几十上百条 `Undefined name 'xxx'` + `Missing concrete implementation of 'State.build'`（实测 `app/lib/design/app_settings.dart` 少一个 `}` → `app/lib/ui/chat_list.dart` 一次报 123 条）。看到这种「成片未定义」，先 `flutter analyze <单个文件>` 拿到最上游那条 `Expected to find '}'`，别顺着下游名字去找定义。
- `iOS CI 编不过 video_player_avfoundation` —— release.yml 的 ios job 报
  `Extra argument 'isolation' in call`（AVFactory.swift:120）+
  `Extraneous argument label 'isolation:'`（VideoPlayer.swift:565）。两层原因：
  ① CI 没设 `PUB_HOSTED_URL`，而 `pubspec.lock` 里的 url 全是 `pub.flutter-io.cn`，
  pub 判定「源不同」就把整份 lock 作废、按 pub.dev 最新版重解析 —— 于是 2026-12-03
  刚发的 2.12.6 进了构建（本地 lock 还是 2.12.5）；② 2.12.6 把 `AVAsset` 的异步读取
  换成 `load(_:isolation:)`，那是 iOS 26 SDK / Swift 6.2 才有的签名，而 `macos-15`
  镜像自带 Xcode 16.x。修法：两个 workflow 顶层都设 `PUB_HOSTED_URL: https://pub.flutter-io.cn`
  让 lock 生效，并在 `pubspec.yaml` 的 `dependency_overrides` 里钉 `video_player_avfoundation: 2.12.5`
  兜底。哪天 iOS job 换到 `macos-26`（Xcode 26）再拆掉这条 override。
- `PUB_CACHE 长路径` —— Windows 上 pub 的 git checkout 会落进 `C:\Users\<name>\AppData\Local\Pub\Cache\git\…\darwin\…\include\…`，超长被截断后 `pub get` 报 `Directory listing failed, path = '…' (OS Error: 系统找不到指定的路径。, errno = 3)` 并 `Failed to update packages`。解法：把缓存挪到短路径 —— `PUB_CACHE=D:/pc flutter pub get`（之后每条 flutter 命令都带上）。
- `历史里的隐私文件` —— 含真名/资质的材料一旦进过库，`git rm` 只治 HEAD 不治历史，
  而 GitHub 从站的 `push --mirror` 会把老 ref 原样搬过去。清理口径：仓库外备份（文件 + `git bundle --all`）
  → `git filter-branch --prune-empty --tag-name-filter cat --index-filter 'git rm --cached --ignore-unmatch -q -- <路径>' -- --all`
  → `rm -rf .git/refs/original` → `git reflog expire --expire=now --all` → `git gc --prune=now`
  → 三个远端逐个 `--force-with-lease=<ref>:<远端旧SHA>` 强推（**改写会重写 tag 对象，不用裸 `--force`**）。
  坑：`filter-branch` 前工作区必须干净（有 unstaged 改动会直接拒跑）；`git stash` 出来的改动要记得取回。
  跑完用 `git log --all --find-object=<旧blob>` 与 `git cat-file -e <旧blob>` 双查是否真的没了；
  fork 网络里旧对象仍可能被他人 fork 保留，只能删掉自仓引用、无法回收别人的。

**Flutter-OH 构建坑位（`app/ohos/`，2026-11-25 实跑踩出，全部已修）**：

- `ohos SDK 必须 API 26` —— API 18 编不过；本机装 `tools/ohos-sdk`（HarmonyOS 26.0.0.105）。
  社区包布局是 `ohos-sdk/{bin,ohpm,hvigor,tool/node,sdk}`，**不是**官方文档写的 `tools/ohpm/bin`。
- `OH-Flutter 没有 linux-x64 定制 Dart SDK` —— `bin/internal/dart-sdk-url.ohos` 只发 darwin-arm64 /
  windows-x64 / linux-arm64；官方 Release 上 `dart-sdk-linux-x64-ohos.zip` 全 404。本机 x86_64 Linux 的
  解法：把该文件里 `dart-sdk-linux-x64.zip` 条目改指 CPF engine 路径
  `https://flutter-ohos.obs.cn-south-1.myhuaweicloud.com/flutter_infra_release/flutter/d55dc4bdf08dd31de6cb88fd8e56c8bccea7656b/dart-sdk-linux-x64.zip`
  （含 `Abi.ohosArm*`，否则编译 flutter_tools 报 `Error: Member not found: 'ohosArm'`）。
- `cp -a 进已存在目录会嵌套` —— 换 dart-sdk 前先 `rm -rf`，否则变成 `dart-sdk/dart-sdk`，bootstrap 仍报
  `Member not found: 'ohosArm'`。
- `dart-sdk-ohos 是 macOS 二进制` —— `bin/cache/dart-sdk-ohos/bin/dartaotruntime` 是 Mach-O arm64，
  在 Linux 上当脚本执行报 `Syntax error: Unterminated quoted string` → `Target kernel_snapshot_program failed`。
  解法：把 `bin/cache/dart-sdk/bin/dartaotruntime`（Linux x64 ELF）拷过去覆盖。
  `bin/cache/dart-sdk-ohos/bin/snapshots/frontend_server_aot.dart.snapshot` 同理（macOS 版报
  `Architecture mismatch`），也要从 `bin/cache/dart-sdk/bin/snapshots/` 拷 Linux 版。
- `release 要补 product 版 patched SDK` —— AOT 构建要 `artifacts/engine/common/flutter_patched_sdk_product/`
  （含 `platform_strong.dill`），缺了报一串次生错（`dart:async is not available`、`Type 'Color' not found`）。
  下载 URL **不带 `common/` 这一层**（带 404、不带 206）。
- `HAP 构建默认要签名` —— `flutter build hap` 会卡在「Auto-signing: AGC login required」。
  验证一律加 `--no-codesign`（产物 unsigned，不上架）；本地签名用
  `scripts/sign-hap.sh`（备用流程，材料在 `harmony/signing/`）。
- `上架用 .app 不是 .hap` —— 上架包是 `.app`。**主流程**：`scripts/harmony-release.sh`
  （skill `hmos-connect-api-cli-skill` v1.1.4 + hvigor `assembleApp`，出发布证书签名的 .app，
  可 `--upload` 上传 AGC、`--submit` 提交审核）；旧 `scripts/sign-hap.sh` 降为备用。
  坑：`build-profile.json5` 口令必须用 skill 的 `provision encrypt-pwd` 换 hex
  （明文 → `00303116 ... less than 32`）；`harmony/signing/material` 缺失 → `00308018 ENOENT`；
  skill CLI 要在**工作区根** `/media/wangke/OFFICE/workspace` 下跑（凭证在那儿）；
  `-p buildMode` 必须**驼峰** `release`。
- `AGC 在架应用不能换包` —— 应用已上架（`app-info.releaseState == 4`）后，正式通道
  `upload file -r 1` 会回 `204144743 app state can not be modified!`；只能走**测试分发
  （公开测试）**：`upload -r 6`（只传 OBS）→ `test version-create --test-type 4`
  → `test pkg-add` → `test version-update`（绑 `pkgId` + `appInfo.{registeredIdType,
  registeredIdNumber}` 实名 + `openTestInfo.{startTime,endTime,testTaskInfo.publicTestInstallLimit}`）
  → `test version-submit`。少给实名或配额会被 `204144692` 挡下（错误文案见
  `docs/project/RELEASE.md` §5 的对照表）。
- `上游 Flutter 编不过 ohos fork` —— `TargetPlatform.ohos` 只在 Flutter-OH SDK 里有；
  用上游 SDK 编 material_ui 的 ohos fork 会挂在 `case TargetPlatform.ohos:` → **三端必须统一用 `tools/flutter-oh`**。
- `material_ui 穷尽 switch` —— pub.dev 的 material_ui 1.11.1 / cupertino_ui 1.1.7 有 62/90 处穷尽
  `switch (platform)` 缺 `TargetPlatform.ohos` → 鸿蒙端编译失败。已切 CPF ohos fork
  （`gitcode.com/CPF-Flutter/flutter_packages.git` ref `oh-3.47.7-dev`，走 `dependency_overrides`）。
  gpt_markdown 也有一处穷尽 switch，已 vendor 打补丁（`app/vendor/gpt_markdown/README.dsh.md` 记了原因）。
- `输入框长文被截断` —— 输入条可见行数原来卡在 `clamp(2, 6)`，写过长文以后框不再长高、后面的字只能在框里滚，用户看到的就是「文字被截断」（2026-12-05 真机）；长文出口还只有一个 18px 无字图标，写满一段话的人根本找不到。口径：`_maxLines()` 上限 9（`0.4 * 可用高度 / 行高` 的比例不动，矮屏与大字号照旧自动降行）、`_field()` 补 `scrollPadding` 让光标不贴上下边缘切半行、长文出口用带字的 `_ExpandEditorKey`（「展开编辑」，在 `composer_widgets.dart`）。回归 `app/test/composer_expand_test.dart`「长文本先把输入框撑到 9 行」。
- `视频打不开` —— 内嵌播放器（`app/lib/ui/media_player.dart` 的 `DsVideoTile`）失败时只把一句「视频打不开」上屏：原生异常原先被 `catch (_)` 吞掉，日志里零痕迹（vivo/ColorOS 又滤 logcat），真机上根本查不出是 404、不可解码还是没连上（2026-12-05）。口径：失败一律 `DshLog.w('video open failed: <name> <code | message | details> uri=<url>')`（地址不含 token），界面文案补「点按重试」；`file_open.dart` 的打开/分享补了同样的日志与「正在打开 <文件名>…」提示——读字节要一整趟网络往返（`gatewayHttpBytes` 超时 30s），不给提示就是「点了没反应」。
- `大文本该转成附件` —— 桥对 `sessions.message` 的正文没有长度限制，一段几千行日志会被整段塞进 prompt、每轮重读；WS 单帧上限又只有 1 MiB（`gateway.dart` 的 `defaultMaxFrameBytes`）。协议本来就支持 `{type:'file', receiptId}`（bridge `chat-contracts.ts` 的 promptPartSchema），上传三步的客户端实现（`bridge/gateway_upload.dart` 的 `uploadAttachmentWs`）也早就在，缺的只是界面入口。口径（2026-12-05 用户拍板）：**粘贴**进来的一次性文本，UTF-8 ≥ 8 KB 或行数 ≥ 200 就自动转成 `粘贴-yyyyMMdd-HHmm.txt` 附件（`app/lib/ui/composer_paste.dart` 的 `shouldPasteAsFile` / `insertedPaste` / `_absorbBigPaste`），文字从输入框摘走、弹一条说明，点附件条的叉可撤回；发送时 `ChatState.send` 先按会话上传换 receiptId 再追加 `PromptPart.file(receiptId)`。边打字边变长不转（那是用户自己在写）；纯附件消息的本地回声用 `kAttachmentOnlyPlaceholder`（`[附件]`，`bridge/history_page.dart`），靠 `mergeRefreshedHistory` 的多重集配对，别让它变成第二条占位气泡。回归 `app/test/composer_paste_test.dart`。
