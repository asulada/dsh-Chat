# 发版流程 — dsh-Chat（三端：Android / iOS / 鸿蒙）

> 回答：版本号怎么定、包怎么出、怎么发、发完回读什么。
> 工程宪法在 [`AGENTS.md`](../../AGENTS.md) §10（推送纪律）与 §6（命令口径）。
> 本文件是**操作手册**；踩坑细节看 `AGENTS.md` §11 的坑位索引。
>
> **铁律**（`AGENTS.md` §10）：未经用户明确同意，不 push / release / tag / 上传产物。
> 本地 commit、构建、测试、写文档可以直接做。

---

## 0. 三端现状一览

| 平台 | 产物 | 怎么出 | 能不能上架 | 当前状态 |
|---|---|---|---|---|
| Android | `.apk` | `flutter build apk --release --target-platform android-arm64` | 能（APK 直传 Gitee Release） | **已发版**（v1.0.62），已装机验证（vivo V2080A） |
| 鸿蒙 | `.app`（上架，主流程）/ `.hap`（真机直装，备用） | `scripts/harmony-release.sh`（skill + hvigor assembleApp）/ `scripts/sign-hap.sh` | 本机可出**发布证书签名的 .app** 并上传 AGC | **已真机验证**（HUAWEI Mate X6 / API 26，debug 签名安装 1.0.62；AGC 上架暂停，见 §5） |
| iOS | `.ipa` | 本机 Linux **打不了** → GitHub Actions macOS（`release.yml` 已改用 Flutter-OH）打未签名 IPA | 需 Apple 开发者证书 | **2026-11-25 已在 `macos-15` runner 实跑成功**（未签名 IPA 12,128,741 字节，run 45613676673）；未真机；iOS 原生桥已补齐通知/TTS/分享/选图/打开文件，安装走 App Store |

三端**共用一份 Dart 代码**（`app/lib/`）。平台差异全在两处：

- `app/ohos/entry/src/main/ets/` —— 鸿蒙宿主工程 + 三个自研 MethodChannel 插件；
- `app/android/`、`app/ios/` —— 各自的平台壳。

### 0.1 版本线：贴上游版本号 + `-asulada.N` 预发布后缀

本仓是 `asulada/dsh-Chat`（上游 `westanke/dsh-Chat` 的 fork）。两条发布线的
**applicationId 相同**，同一台手机上装谁就覆盖谁，所以版本号必须既区分来源、
又能判新旧。2026-11-28 起口径改成：

| 项 | 本仓 | 上游 |
|---|---|---|
| 版本串 | **`<上游版本>-asulada.<N>`**，如 `1.0.38-asulada.1`（`app/pubspec.yaml` 的 `version: 1.0.38-asulada.1+40`） | `1.0.38+39` |
| tag | `v1.0.38-asulada.1` | `v1.0.38` |
| Release 落在哪 | 本仓的 GitHub Release（`release.yml` 的 `release` job） | Gitee 主站 + AtomGit 备站 |
| 应用内更新检查查哪 | 本仓（`app/lib/bridge/release_check.dart` 的 `_repo = 'asulada/dsh-Chat'`） | — |

三条纪律：

1. **基线跟上游走，不自己抬位。** 上游 pubspec 是 1.0.38，本仓就是 `1.0.38-asulada.N`；
   上游到 2.17.5，本仓自动变 `2.17.5-asulada.N`。上游合进来的功能与版本号是同一条线，
   不存在「本仓自己涨 major」这回事（`bump-release.sh` 的 major/minor/patch 参数已下线）。
2. **后缀是合法的 semver 预发布，不是装饰。** `release_check.dart` 的
   `compareVersions` 按 semver §11 比：`asulada.2 > asulada.1`、同基座内 `asulada.10 > asulada.9`、
   而 `1.0.38-asulada.X < 1.0.38`（同基座的正式版更新）。**iOS / 鸿蒙的版本串不带后缀**
   ——`CFBundleShortVersionString` 与鸿蒙 `versionName` 只吃纯数字基座，后缀只出现在
   tag、pubspec、Android versionName 与产物文件名里。
3. **tag 必须等于 `pubspec` 的 versionName。** `release.yml` 的 android / ios job 都会核对
   `tag#v == version 去掉 +BUILD`，不等就 `::error::` 退出 —— 这条是故意的：发错号的包
   比不发更糟（用户装了「1.0.38-asulada.2」，里面却是上一版的代码）。

⚠️ 已知副作用：早先装过 `2.0.0` 那条独立版本线的机器，语义上 `2.0.0 > 1.0.38-asulada.N`，
应用内**不会**弹升级提示。versionCode 仍单调递增（`+39` → `+40`），覆盖安装没问题；
想接回这条线手工装一次即可，之后上游版本一旦越过 2.0.0 就自动不再有落差。

---

### 0.2 一条命令发版：`scripts/bump-release.sh`

```sh
bash scripts/bump-release.sh                # 基线取上游、N+1 → 改版本号 → 提交 → 打 tag → **只推 tag**
bash scripts/bump-release.sh --dry-run      # 只算、只打印，不动任何文件
bash scripts/bump-release.sh --base 2.17.5  # 本地没 fetch 上游（或想临时换基线）时手动指定
SUFFIX=xxx bash scripts/bump-release.sh     # 换后缀（默认 asulada）
```

**脚本只推 tag，不推分支。** `main` 是你的，发版时机也是你的。推荐顺序：

1. 你自己 push 分支，等 `ci.yml` 绿（它只认分支 push 与 PR，**不认 tag**）；
2. 再跑 `scripts/bump-release.sh`：它提交版本号、打 tag，**只把 tag 推上去**；
3. 脚本末尾会念一句「origin/main 比本地少 N 个提交（含这次版本号提交）」——
   等你想让 `main` 也看见这次版本号提交时，自己 `git push origin main` 补上。

这样分支上不会出现「推上去但没人验过」的版本号提交；远端唯一可能红的是 tag 那趟。

tag 推上去之后 CI 自己接手：**tag 那趟打 APK 并存成 Release**（`release.yml`）。
注意 `release.yml` **不跑 `flutter analyze` / `flutter test`** —— 测试只在分支那趟
（`ci.yml`）跑，所以第 1 步等绿不是形式主义，那是唯一的门禁。

不需要别的参数。版本号也不用你填：

| 环节 | 行为 |
|---|---|
| 基线 | 上游 `westanke/main` 的 `app/pubspec.yaml` 的 `X.Y.Z`；读不到就停下并提示 `git fetch westanke`（或用 `--base` / `UPSTREAM_BASE=` 指定） |
| 后缀计数 N | **同一基线上 +1，换基线归 1**。取值 = max(pubspec 现有 N, 已有 `v<基线>-asulada.*` tag 的 N) + 1 |
| 构建号 | `+N`（Android 的 versionCode）每次发版 +1，**只增不减**（Android 靠它判能否覆盖安装） |
| 一起改 | `app/pubspec.yaml` 的 `version: X.Y.Z-asulada.N+BUILD`；`app/ohos/AppScope/app.json5` 的 `versionCode`(=BUILD) 与 `versionName`(**纯数字 `X.Y.Z`**)；git tag `vX.Y.Z-asulada.N` |

写完会自查 `pubspec` 里确实是 `X.Y.Z-asulada.N+BUILD`、`app.json5` 的 versionName 确实是
纯数字基座 —— tag 与 versionName 不等的话 `release.yml` 会 `::error::` 红掉，没必要等 CI
才发现。若目标版本号本来就已是当前值、只是 tag 还没打（比如手工把 `pubspec` 改成了
`1.0.38-asulada.2+41`），脚本**不会造空提交**，直接在 HEAD 上打 tag。

**三道拒绝**（都是「停下来」而不是「绕过去」）：

1. 工作区有 tracked 改动 → 拒绝（只有上面两个版本文件算「脚本自己会改」，其余一律要求干净；
   确需放行用 `ALLOW_DIRTY=1`，它会打印被放行的清单，那些改动**不会**进这次提交）；
2. tag 已存在 → 拒绝（重发同一版：`git tag -d vX` + `git push origin :refs/tags/vX`）；
3. 当前分支不是 `main` → 拒绝（`BRANCH=<名字>` 覆盖）。

**为什么不直接用 `scripts/release.sh`**：那份是上游的两阶段发版（本机 Flutter-OH 打
APK/HAP，再发 Gitee 主站 + AtomGit 备站，`sync-gitee-release.sh` / `push-all.sh` 的坐标
全是 `westanke/*`）。本仓是 fork：没有那两个远端，也没有那套本机工具链。
打包交给 GitHub Actions，脚本只需要把版本号抬对、tag 打对。

## 1. 工具链（出包前必须先 source）

```sh
source /media/wangke/OFFICE/workspace/tools/env.sh
```

`env.sh` 是**唯一入口**，它设了：

| 变量 | 值 | 为什么 |
|---|---|---|
| `FLUTTER_ROOT` | `tools/flutter-oh` | **Flutter-OH `3.50.0+ohos-1.4.3`**。三端必须统一用它——上游 Flutter 的 `TargetPlatform` 没有 `ohos` 常量，编不过 ohos fork 的 material_ui（`AGENTS.md` §11 `上游 Flutter 编不过 ohos fork`） |
| `JAVA_HOME` | `tools/jdk17` | Android 构建 |
| `ANDROID_HOME` | `tools/sdk` | Android SDK；adb 在 `tools/sdk/platform-tools/adb` |
| `GRADLE_USER_HOME` | `tools/gradle-home` | gradle 缓存（走腾讯 wrapper 镜像） |
| `DEVECO_SDK_HOME` / `HOS_SDK_HOME` | `tools/ohos-sdk/sdk` | HarmonyOS SDK **API 26**（26.0.0.105）。API 18 编不过 |
| `HDC_HOME` / `DEVECO_HOME` / `DEVECO_NODE_HOME` | `tools/ohos-sdk/…` | hdc / ohpm / hvigorw / node |
| `PUB_HOSTED_URL` / `FLUTTER_STORAGE_BASE_URL` | flutter-io.cn | 国内镜像 |

> CI 的 Android / iOS job 不装完整 HarmonyOS SDK：`scripts/ci/setup-flutter-oh.sh`
> 在 `HOS_SDK_HOME` / `DEVECO_SDK_HOME` 都未设置时，会在 Flutter-OH 根目录建
> `.hos-sdk-stub/{hmscore,openharmony}` 空骨架，仅满足 Flutter-OH 写
> `ohos/local.properties` 时的 SDK 探测；真正构建 HAP 的 self-hosted job
> 必须提供完整 SDK，脚本不会覆盖已有的 `HOS_SDK_HOME` / `DEVECO_SDK_HOME`。

> ⚠️ 不 source 就构建会用系统 `/usr/lib/android-sdk`，报
> `LicenceNotAcceptedException: Failed to install the following Android SDK packages ... ndk;28.2.13676358`。

---

## 2. 本机自测（不涉及任何远端动作，可随时做）

```sh
source /media/wangke/OFFICE/workspace/tools/env.sh
cd app

flutter pub get                                  # 依赖变更后必跑
flutter analyze                                  # 提交前必绿
flutter test                                     # 1381 例

# Android 调试包（装机验证用）
flutter build apk --debug
# 产物：app/build/app/outputs/flutter-apk/app-debug.apk

# 鸿蒙调试包（本机无签名，必须 --no-codesign）
flutter build hap --debug --no-codesign
# 产物：app/build/ohos/hap/entry-default-unsigned.hap
```

真机装机：

```sh
# Android
tools/sdk/platform-tools/adb install -r app/build/app/outputs/flutter-apk/app-debug.apk
# vivo 会弹风险拦截页：勾「已了解应用的风险检测结果」再点继续安装

# 鸿蒙（需要先 hdc 连接设备）
hdc list targets
hdc install app/build/ohos/hap/entry-default-unsigned.hap
```

---

## 2.5 版本号怎么升（semver，2026-12-13 用户口径）

口径与桥仓 `dsh-remote-bridge/docs/project/RELEASE.md` §0 一致，识别 **major / minor** 两个就够：

| 段 | 什么时候升 | 客户端的具体判据 |
|---|---|---|
| **major** | 不兼容变更 | 打断对旧客户端的兼容：协议主版本（`hello.protocol`）跳号、`Accept-Language`/`X-DSH-Client` 等对外契约改语义、本地存储（`flutter_shared_preferences` 的键、缓存布局）需要无法自动迁移的改动、分享/深链格式不兼容 |
| **minor** | 向后兼容的新能力 | 新页面/新交互/新设置项、消费桥的新能力位（如 `media-blocks-v1`、`translation-v1`）、新增协议字段的读取 |
| **patch** | 修 bug、文案、内部重构 | 崩溃/错位/卡顿修复、性能优化、文档与注释、依赖小版本跟进 |

- 版本号**唯一真源**是 `app/pubspec.yaml` 的 `version: <name>+<code>`；每次发版必须同步
  `app/ohos/AppScope/app.json5` 的 `versionName` / `versionCode`（`scripts/harmony-release.sh` 把一致性当闸门），
  且 `versionCode` **必须比上一个 Release 大**（应用市场拒收同号/降号）。
- 客户端目前不分叉自己的版本线（Android / iOS / 鸿蒙同一个 `versionName`），三端一起发同一号。
- 判定拿不准时按「对旧客户端有没有破坏」降级判断：不破坏 → minor/patch；破坏 → major。

## 3. 发版：四阶段

v1.0.17 以来实测定稿，照做不出错。阶段 A/B 由 `scripts/release.sh` 承担，阶段 C（iOS IPA）与
阶段 D（GitHub Release）由 GitHub Actions 承担。

### 阶段 A · 本机构包 + 回填文档（不推送）

```sh
cd /media/wangke/OFFICE/workspace/dsh-Chat
source /media/wangke/OFFICE/workspace/tools/env.sh

# 1) 先 bump 版本：app/pubspec.yaml 的 version: <name>+<code>
#    versionName <ver> / versionCode <code>（比上一个 Release 大）
#    versionCode 必须比上一个 Release 大，否则应用市场拒收

# 2) 跑发版脚本（阶段 A）
bash scripts/release.sh
```

阶段 A 做的事：

1. **门禁**：`scripts/ci/docs-check.sh` → `flutter analyze` → `flutter test`；
2. **Android 打包**：`flutter build apk --release --target-platform android-arm64`
   （只 arm64 单 ABI：三 ABI 全打约 74 MB，只打 arm64 约 26.5 MB）；
3. **鸿蒙打包**：`flutter build hap --release --no-codesign`
   （AOT 产物约 34 MB；默认 unsigned 用于本机验证。要出本地签名包用
   `HAP_SIGN=1 bash scripts/release.sh`，口令走环境变量，见下）；
4. **回填**：`scripts/backfill-release.py` 把版本号、字节数、SHA-256 写进
   `README.md` 的「当前状态」与「下载安装」两处，并写 `artifacts/SHA256SUMS.txt`；
5. 自检 README 徽章版本唯一性。

脚本的环境开关：

| 变量 | 作用 |
|---|---|
| `DRY_RUN=1` | 只打印计划，不动文件 |
| `SKIP_CHECK=1` | 跳过门禁（已在别处跑过） |
| `BUILD_APP=0` | 不构建鸿蒙 `.app`（只发 Android 时） |
| `BUILD_HAP=0` | 不构建鸿蒙 HAP（备用产物；只发 Android 时） |
| `HAP_SIGN=1` | 构建后用 `scripts/sign-hap.sh` 签 HAP；默认只出 unsigned |
| `HAP_KEYSTORE_PWD` / `HAP_KEY_PWD` | 签名口令（`HAP_SIGN=1` 时必填；`HAP_KEY_PWD` 默认同 store） |
| `HAP_KEY_ALIAS` | 默认 `dsh-chat-harmony` |
| `FLUTTER=…` | 覆盖 SDK 路径（默认 `tools/flutter-oh/bin/flutter`） |

签名 HAP（不经过完整发版脚本，单独签也可）：

```sh
# 先把 harmony/signing/README.txt 里的 store/key 口令读进环境变量（不要写进命令历史/仓库）
export HAP_KEYSTORE_PWD=...
export HAP_KEY_PWD=...
bash scripts/sign-hap.sh \
  app/build/ohos/hap/entry-default-unsigned.hap \
  artifacts/dsh-Chat-v<ver>-harmony.hap
# 脚本内部用 verify-app 验签；默认 release 材料（发布证书 + 发布 p7b）
```

阶段 A 结束后**人工**做：

```sh
git add -A && git commit -m "release: v<ver>+<code> 产物与文档"
```

> 为什么要先提交：tag 必须指向「文档与产物一致」的提交，否则 tag 里是旧文档，
> 变成「文档描述一个不存在的状态」。阶段 B 会校验 tag 内的
> `artifacts/SHA256SUMS.txt` 与本地一致，不一致直接中止。

### 阶段 B · 双站 Release（**须用户明确同意**）

```sh
bash scripts/release.sh --publish
```

依次做：

1. 前置检查：工作区必须干净、`artifacts/` 产物存在、README 里的 SHA 与产物一致；
2. 打 annotated tag（tag=v<versionName>），校验 tag 内 `SHA256SUMS.txt` 与本地 `cmp` 一致；
3. `PUSH_TAGS=1 bash scripts/push-all.sh` —— 推 Gitee 主站 + AtomGit 备站
   （分支先推、tag 再**逐个**推，不用 `git push --tags`）；
4. 建 **Gitee Release**（API v5）：`access_token` 必须挂 query 不进 JSON body
   （挂 body 会报 40001）；附件上传 APK + HAP + SHA256SUMS.txt；
5. 建 **AtomGit Release**（API v5）：推 tag 后 AtomGit 的
   `.gitcode/workflows/release-android.yml` 会自动构建 APK 并建 Release/传附件；
   本机脚本也会兜底建 Release（不存在时）并用「tag 维度 `upload_url` + `PUT`」补传
   APK / SHA256SUMS /（可选）HAP（见 §3.5）。两条路都幂等：附件同名就跳过。
   旧文档写的「该站不支持附件」已于 2026-11-28 实测纠正。
   该接口按创建时间**升序**返回，要在整个 `per_page=100` 里找本 tag，不能取首项；
6. **回读**：Gitee 的 APK / HAP 下载链接 HTTP 200、下载回来的字节 SHA 与本地一致、
   两站 tag 都在；AtomGit 附件是**尽力而为**（CI 排队或令牌没配时可能暂缺），
   缺了只提示不算失败，以 Gitee 为准。

   ⚠️ **Gitee 仓库附件总配额 1 GB**（2026-12-04 v1.0.48 实测撞满）：配额满了之后
   `attach_files` 回 **HTTP 400 + `{"message":"验证失败：文件大小已超出仓库附件配额：1 GB"}`**，
   而老脚本把响应 `>/dev/null` 丢掉、照样打 ✅，直到第 6 步回读才发现下载 404。
   脚本已改成读响应码、非 201 立刻 `❌` 并报出 message。
   腾空间的办法：删掉最老几个版本的 Release（正文先备份），**用同样的 tag / name / body
   重建只留正文的 Release** —— tag 与说明都还在，只是那几个旧版本的二进制不再提供下载。
   `curl -X DELETE …/releases/<id>` 是 204；重建要带 `target_commitish`（不带会 400
   `target_commitish is missing`）。

### 阶段 C · iOS IPA（两段式，本机打不了）

1. 推 tag 到 `origin`（本仓不经任何镜像，GitHub 就是源站）。
2. `release.yml`（`on: push tags v*`）自动跑：
   ubuntu 用 `scripts/ci/setup-flutter-oh.sh` 装 Flutter-OH 后打 APK；
   macos-15（arm64）用同一脚本打未签名 iOS IPA；
   HAP 是可选 job：仓库变量 `BUILD_HAP=true` 且接好 `[self-hosted, linux, harmonyos]` runner 才跑；
3. 上游线要把 IPA 传上 Gitee Release 时用 `bash scripts/sync-gitee-release.sh v<ver> <run-id> ios-ipa`；
   本仓没有 Gitee 远端，不需要这一步。

### 阶段 D · GitHub Release（CI 自动）

tag 一旦在 GitHub 上出现，`release.yml` 里的 `release` job 就会自动建 Release 并挂附件，
不再需要手工 `curl`：

| 环节 | 行为 |
|---|---|
| 触发条件 | `github.ref_type == 'tag'` **且** `needs.android.result == 'success'`；`workflow_dispatch` 不建 Release（产物只留 Actions 页） |
| 收集产物 | `actions/download-artifact@v4` 把 `android-apk` / `ios-ipa` / `harmony-hap` 摊平进 `dist/`；一个安装包都没有就 `::error::` 拒绝建空 Release |
| 正文 | 有 `docs/releases/<tag>.md` 就用它（`--notes-file`），否则 `--generate-notes` 让 GitHub 按提交/PR 生成 |
| 签名标记 | secrets 里没有 `KEYSTORE_BASE64` 时 APK 是 debug 签名，Release 自动标 **pre-release**（日志里同时有 `::warning::`）；**2026-11-30 起 gradle 会在 assembleRelease 执行期直接失败**，所以这条只会出现在显式 `DSHCHAT_ALLOW_DEBUG_SIGNING=true` 的构建里 |
| 幂等 | Release 已存在时只 `gh release upload --clobber` 覆盖同名附件，不重建也不改正文 |
| 回读 | 最后一步 `gh release view --json isPrerelease,assets` 打印每个附件的字节数——打印出来才算发完 |

iOS job 允许失败：它要拉 iOS 引擎工件（约 226 MB），偶发超时；失败时 Release 里只有 APK。
HAP 仍是可选 job（`vars.BUILD_HAP=true` + 自建 runner）。

最后查 Actions 全绿：`ci.yml` 三道闸门 + `release.yml` 的 `android` / `ios` / `release`。

> 上游（`westanke/dsh-Chat`）是 Gitee 主站 + AtomGit 备站，Release 建在那两站，GitHub 只做镜像；
> 阶段 B 的 `scripts/release.sh --publish` 与 `sync-gitee-release.sh` 里的坐标都属于那套拓扑。
> **本仓克隆只连了 GitHub 一个远端**，走上面的自动 Release 即可。

**Gitee → GitHub 的同步已删除**（2026-12-05）：`.github/workflows/mirror-sync.yml` 与
`scripts/ci/sync-releases.py` 都已移除，本仓不再有「从 Gitee 拉 Release/资产回填 GitHub」这条通路，
也不再有每 3 小时的镜像 cron。上游线要那条通路时从上游仓取回即可。

⚠️ GitHub Release 资产的扩展名白名单**不收 `.app`**（`uploads.github.com` 回
`422 name has a file extension that is not allowed`）——上架包以
`dsh-Chat-v<ver>-harmony.app.zip` 上传，**只改名、字节未动**（`.app` 本身就是 zip 容器），
并在 Release 正文补一句说明；`SHA256SUMS.txt` 的哈希是对未改名文件的，下载后把名字还原即可校验。

---

## 3.5 AtomGit Actions 自动构建（可选，2026-11-28 接入）

`.gitcode/workflows/release-android.yml` 让 **AtomGit 备站自己出 APK**，本机只当兜底。

- **触发**：`push.tags: ["v*"]`（发版推 tag 即自动跑）或 Actions 页 `workflow_dispatch`（可传 tag）；
- **演练**：tag 名以 `-ci` 结尾 → `TESTONLY=1`，只构建、不建 Release
  （例：`v<ver>-ci` 是演练 tag，验完可删）；
- **产物**：`artifacts/dsh-Chat-<tag>.apk` + `SHA256SUMS.txt`，同时进 Actions artifact 与 Release 附件；
- **前提**：项目设置 → 基础设置 →「Actions 权限控制」已开启；代码化流水线需 AtomGit
  **内测名额**（名额有限，找客服申请）；要让它建 Release/传附件，再在
  「项目设置 → Action 密钥与变量」配 `ATOMGIT_TOKEN`（仓库读写令牌）；
- **环境**：托管 runner 用 `[ubuntu-latest, x64, medium]`（4c16G），预装 Java 17 / Node 20 / Python 3，
  **没有 Android SDK**——工作流从腾讯云镜像铺 platform-tools / platforms;android-36 /
  build-tools;36.0.0 / cmdline-tools；纯 Dart+Java 工程不依赖 NDK，所以**不装 NDK**（省约 700MB）；
- **Flutter**：走 `scripts/ci/setup-flutter-oh.sh`（从 AtomGit 的 `oh-flutter/flutter_flutter` clone，
  国内可达），并同时写 `GITHUB_ENV|ATOMGIT_ENV` 与 `GITHUB_PATH|ATOMGIT_PATH`；
- **失败不影响发版**：本机 `release.sh` 仍是权威出口（Gitee 必传、AtomGit 兜底），
  AtomGit 流水线只当「备站自己出包」的加速项；某次没跑成就照旧看 Gitee 的包；
- **排查**：平台没有公开的运行查询 API（`actions/runs` / `pipelines` / `check-runs` 全 404），
  只能看网页 Actions 页；工作流最后一步会往 Issue #1 发一条收尾评论（`if: always()`、
  任何失败都 `exit 0`，不阻塞构建），没有评论通常意味着 Job 没启动（入口/内测/权限没开）。

---

## 4. 凭据与远端口径

| 站 | 用途 | 凭据位置 |
|---|---|---|
| GitHub | **本仓唯一的站**：源码、Issue、Release、CI 都在这儿；打 tag 后 `release.yml` 出包并建 Release | `~/.ssh/id_ed25519_github`（SSH）；API 用 `~/.git-credentials` 里的 token |
| Gitee / AtomGit | **上游线（`westanke/*`）的拓扑**，本仓没有这两个远端，也没有任何同步通路（`mirror-sync.yml` 与 `sync-releases.py` 已于 2026-12-05 删除） | 需要时从上游仓取回那套脚本 |

- 本机到 `github.com:443` 长期被阻断，`api.github.com` 可达；
- `tokens.conf` 可能读不到（构建期 `HOME` 常被覆盖到 `tools/dsh-home`），
  `scripts/release.sh` 已做 `/home/wangke` 绝对路径兜底；
- 三远端走 **SSH**（`~/.ssh/id_ed25519_{gitee,atomgit,github}`），本机没有 PAT，
  不要改成 HTTPS。

### 4.1 Android 发布签名（四个 Secrets 从哪来）

仓库里**没有**任何现成 keystore（`app/android/key.properties`、`*.jks` 都被 `.gitignore` 拉黑）：
钥匙得自己造一把，再造不出来就只能一直用 debug 钥匙——而 debug 钥匙是每台机器随机的，
签出来的包跟已装的包签名不一致、覆盖安装会被系统拒绝。

| GitHub Secret | 内容 | 工作流怎么用 |
|---|---|---|
| `KEYSTORE_BASE64` | 整个 `.jks` 的 base64 文本 | `base64 -d > app/android/dshchat-release.jks` |
| `KEYSTORE_PASSWORD` | storePassword | 写进 `key.properties` |
| `KEY_ALIAS` | 别名，本仓约定 `dshchat` | 同上 |
| `KEY_PASSWORD` | keyPassword | 同上 |

造钥匙（本机无 `keytool` 在 PATH，可用 IDE 自带的 jbr）：

```powershell
& 'D:\Program\IntelliJ IDEA 2024.1.7\jbr\bin\keytool.exe' -genkeypair -v `
  -keystore "$HOME\dshchat-release.jks" -storetype JKS `
  -alias dshchat -keyalg RSA -keysize 2048 -validity 36500
# 转 base64（剪贴板内容就是 KEYSTORE_BASE64）
[Convert]::ToBase64String([IO.File]::ReadAllBytes("$HOME\dshchat-release.jks")) | Set-Clipboard
```

- **Secrets 名逐字照抄**：GitHub 按名字查表，查不到就替换成空串、**不报错** → 又变成「没配 keystore」。
  值贴进 Secret 框时别带换行和引号。
- **这把钥匙丢了就永远不能再更新已发布的 App**（签名必须一致），`$HOME\dshchat-release.jks`
  与两个密码要备份两处。
- 换签名后第一次升级：老装机都是 debug 签名，**必须先卸载再装**，之后才能正常覆盖升级。
- 本机发版同理：把 `storeFile=dshchat-release.jks` 等四项写进 `app/android/key.properties`（不入库）。
- **2026-11-30 起 gradle 不再静默回落 debug 签名**：缺证书时 `assembleRelease` 执行期直接失败；
  只想本地试 release 构建，用 `DSHCHAT_ALLOW_DEBUG_SIGNING=true flutter build apk --release` 显式放开。

---

## 5. 鸿蒙发版与上架（主流程：hmos-connect-api-cli-skill）

**主流程**：`scripts/harmony-release.sh` —— 用 skill `hmos-connect-api-cli-skill` v1.1.4
（`provision encrypt-pwd` + `upload file` + `publish submit`）+ hvigor `assembleApp`
出**发布证书签名的 `.app`**（上架包）。旧流程（`scripts/sign-hap.sh` 本地签 HAP）
降为**备用**，仅用于真机直装验证。

```sh
bash scripts/harmony-release.sh --build            # 只打包出 .app
bash scripts/harmony-release.sh --upload           # 打包 + 上传 AGC（不提交审核）
bash scripts/harmony-release.sh --upload --submit   # 打包 + 上传 + 提交审核
```

`scripts/release.sh` 阶段 A 会自动调 `--build`，产出 `artifacts/dsh-Chat-v<ver>-harmony.app`，
并把 `.app` 一起写进 README 下载表、`artifacts/SHA256SUMS.txt` 与两站 Release 附件。

主流程要点（每一步都有脚本内的断言兜底）：

1. **版本一致**：`app/pubspec.yaml` 的 `version` 与 `app/ohos/AppScope/app.json5` 的
   `versionCode`/`versionName` 必须一致，否则 AGC 会拒收同版本号；脚本不匹配直接退出。
2. **签名材料**：只用 `harmony/signing/` 里的 `.p12` + **发布**证书 `.cer` + 发布 Profile
   `.p7b`（脚本会检查 p7b 明文里的 `"type": "release"`）。材料**绝不入库**。
3. **material 目录**：`harmony/signing/material` 必须存在（hvigor 用它解密密钥），
   脚本自动链到 `$DEVECO_HOME/hvigor/hvigor-ohos-plugin/res/material`；缺它会报
   `00308018 ENOENT ... /harmony/signing/material`。
4. **口令必须加密**：`build-profile.json5` 里写明文口令 → hvigor 报
   `00303116 ... storePassword or keyPassword ... less than 32`。脚本用 skill 的
   `provision encrypt-pwd --pwd <口令> --config-dir ~/.ohos/config` 拿 hex 口令，
   **明文不落盘**，且只在构建期间临时注入 `build-profile.json5`，构建后立刻还原
   （仓库里的 `build-profile.json5` 始终保持 `signingConfigs: []`）。
5. **构建**：`flutter build app --release`（内部即 hvigor `assembleApp -p buildMode=release`，
   注意 `buildMode` 必须**驼峰**），失败则退回 `$OHPM install` + `$HVIGORW assembleApp
   --mode project -p product=default -p buildMode=release --no-daemon`。
6. **校验**：解包 `.app`（内层是 `.hap`，`module.json` 在 hap 里）断言 `app.buildMode == "release"`
   且 `app.debug == false`。
7. **上传**：分两条通道，由脚本按应用是否在架自动选：
   - **未上架**（`app-info.releaseState != 4`）：正式通道
     `upload file -a <appId> -f <file>.app -r 1`（要求 `bound == true`）
     → `publish compile-status` → `publish submit`。
   - **已在架**（`releaseState == 4`）：正式通道会被 AGC 拒（`204144743 app state can not be
     modified!`），脚本自动改走**测试分发（公开测试）**通道：
     `upload file -r 6`（只传 OBS）→ `test version-create --test-type 4`
     → `test pkg-add` → `test version-update`（绑包 + 时间窗 + 配额 + 实名信息）
     → `test version-submit`（提交审核需用户明确同意）。
     公开测试必填的实名信息（`HARMONY_REG_ID_TYPE` / `HARMONY_REG_ID_NUMBER`）从环境变量传入，
     **不落仓库**。

技能 CLI 必须在**工作区根** `/media/wangke/OFFICE/workspace` 下运行才有凭证
（`.env` 与 `agc-sa-dev-120040937.json` 都在那里；在仓库目录里跑会报「Missing AGC credentials」）。

公开测试提交成功的必要条件（少一个都会被 AGC 表单校验挡下，错误码 204144692）：

| AGC 报错 | 缺什么 | 放哪个字段 |
|---|---|---|
| `appInfo is null or package list is empty` | 包没绑到版本 | `version-update` 的 `pkgId`（来自 `test pkg-add` 返回的 `pkgVersion[0].pkgId`） |
| `open test time not exist!` | 测试时间窗 | `openTestInfo.startTime` / `endTime`（毫秒；跨度 ≤30 天） |
| `publicTestInstallLimit is necessary for public test` | 安装配额 | `openTestInfo.testTaskInfo.publicTestInstallLimit` |
| `registeredIdType and registeredIdNumber can not be null` | 实名信息 | `appInfo.registeredIdType` / `appInfo.registeredIdNumber`（**与 `publicTestInstallLimit` 一起给才过**） |
| `displayArea is necessary for invite test` | 分组可见范围 | `openTestInfo.testTaskInfo.displayArea`（公开测试填 `"1"`） |

即：`version-update` 的 body 至少要同时给 `versionId`、`pkgId`、
`appInfo.{registeredIdType,registeredIdNumber}` 与
`openTestInfo.{startTime,endTime,testTaskInfo.publicTestInstallLimit}`，
否则会依次撞上上面这些报错。

**提审备注（2026-12-13 用户口径，每次提审都要写）**：`extInfo.appRemark` 就是审核页的「备注」栏。
应用名称相似问题的申诉已通过企微走通，所以公开测试与正式提审的备注一律写
**「应用名称相似问题已通过企微申诉通过」**（脚本默认值，可用 `HARMONY_APP_REMARK` 覆盖）。

证件类型口径（`VersionExtInfo`）：**1=企业（统一社会信用代码） 2=个人（身份证） 3=机构（机构代码）**。
本账号是个人开发者，默认取 `2`；填成 `1` 等于把身份证号当信用代码报上去，审核必退。

**已知阻塞（2026-12-13 实测，待解决）**：公开测试 `version-submit` 还会校验
`registeredEntity` / `registeredEntityName`，但这两个字段：

- 不在测试版本的 `VersionExtInfo`（官方数据模型里只有 `registeredIdType/Number`、`appRemark` 等）；
- 挂到 `version-update` 的 `appInfo` / 顶层 / `extInfo` 都不生效（接口回 0，submit 仍报空）；
- 应用级 `publish app-info-update`（v3 与 v2 回读都确认已存 `registeredEntity=1`、
  `registeredEntityName=王轲`、`registeredDclType=0`）也不被 submit 采纳。

所以这一步目前只能在 AGC 控制台点「提交」（版本已建好、包已绑、时间窗/配额/实名/备注都配好），
或等 AGC 开放对应的版本级字段。报错原文：
`[AppGalleryConnectAppMetaInfoService]registeredEntity and registeredEntityName can not be empty.`

AGC 上架注意：

- 上架用 **`.app` 不是 `.hap`**；
- AGC 上架审核会拒收非 **1024×1024** 的应用图标；
- 换新版本前建议先更新 AGC 上的应用描述（`languages[].newFeatures`），
  否则会沿用上一版的「更新说明」文案；
- 鸿蒙应用**只能 AppGallery 分发、不允许自更新** —— 应用内更新逻辑已按此口径写
  （`app/lib/bridge/platform.dart` 的 `supportsInAppUpdate` 只在 Android 为真，
  鸿蒙/iOS 会提示「请到应用市场搜索升级」）。

## 6. 排障速查

| 现象 | 原因与解法 |
|---|---|
| `LicenceNotAcceptedException ... ndk;28.2.13676358` | 没 source `tools/env.sh`，用到了系统 Android SDK |
| `Error: There's no constant named 'ohos' in 'TargetPlatform'` | 用了上游 Flutter SDK；必须 `tools/flutter-oh`（CI 也要跟着改） |
| `Auto-signing: AGC login required` | HAP 构建默认要签名；本机一律 `--no-codesign`，要签名用 `scripts/sign-hap.sh` |
| `00303116 ... storePassword or keyPassword ... less than 32` | `build-profile.json5` 里写了明文口令；用 skill 的 `provision encrypt-pwd` 换 hex（见 §5） |
| `00308018 ENOENT ... /harmony/signing/material` | 缺 material 目录；`harmony/signing/material` 要链到 `$DEVECO_HOME/hvigor/hvigor-ohos-plugin/res/material` |
| `204144743 app state can not be modified!` | 应用已在架，正式通道不能换包；走测试分发（公开测试）通道，见 §5 |
| `204144692 ... publicTestInstallLimit is necessary for public test` | `version-update` 少字段；见 §5 的「公开测试提交成功的必要条件」表 |
| `204144692 ... registeredIdType and registeredIdNumber can not be null` | 公开测试要实名信息；`appInfo` 里一起给实名与配额 |
| skill CLI 报 `Missing AGC credentials` | 在工作区根 `/media/wangke/OFFICE/workspace` 下运行（`.env` 与 SA 凭据在那儿） |
| `Invalid kernel binary format version (expected 130, found 141)` | `gen_snapshot` 与 patched SDK 的 Dart 版本不配；1.4.3 起 SDK 自带 linux-x64 AOT gen_snapshot（Dart 3.14.0），干净环境重跑 `scripts/ci/setup-flutter-oh.sh` 即可；1.3.x 才需要 CPF 覆盖 |
| `dartaotruntime: Syntax error: Unterminated quoted string` | 1.3.x 历史坑：`bin/cache/dart-sdk-ohos/bin/dartaotruntime` 是 macOS Mach-O；1.4.3 起 Linux x64 运行时随 Release 发布，删掉 `bin/cache/dart-sdk-ohos` 重新引导即可 |
| `dart:async is not available on this platform` / `Type 'Color' not found` | release 构建缺 `flutter_patched_sdk_product`；下载 URL **不带 `common/` 这一层** |
| `Member not found: 'ohosArm'` | SDK 缓存里的 Dart SDK 不是 ohos 定制版；换 SDK 前先 `rm -rf` 旧目录（`cp -a` 进已存在目录会嵌套） |
| Gitee Release 建出来 40001 | `access_token` 放进了 JSON body；必须挂 query |
| AtomGit Release 明明发了却查不到 | 该接口按创建时间**升序**返回，别取首项 |
| Gitee 附件传不上去 | `attach_files` 用 `-F file=@<路径>`，不是 `-F file=<base64>` |

更多坑见 `AGENTS.md` §11。
