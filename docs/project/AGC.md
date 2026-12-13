# AGC 上架与公开测试：素材目录 + API 流程

> 本文只写**口径与命令**，不放任何证件号、主体材料、签名口令。
> 素材与 `.app` 的实际文件在仓库目录 `agc/` 下，**已在 `.gitignore` 拉黑**（`/agc/`），不入库。

## 1. 素材归集（本地，不入库）

用户 2026-12-13 口径：「把 AGC 发版用到的都存到本地仓库目录下，不上传 git」。

```
dsh-Chat/agc/
  README.md       ← 本目录的一句话索引（也在 .gitignore 内）
  materials/      ← 审核素材：安全评估说明、AI 标识说明、01–09 演示截图与录屏、说明.md
  store/          ← 商店素材：store-*.png（1080×1920）、AI标识-*.png、raw-*.png、compose.py
  dist/           ← 待上传的 .app（release 签名；商店/公开测试只收 .app，不收 .hap）
  submission/     ← 各版提交用的 body JSON 与回执（versionId / pkgId / 时间窗 / objectId）
  tmp/            ← 临时查询结果，可随手删
```

- 素材来源：`…/workspace/审核报告/材料/`（资质与演示材料，**仓库外**保管）与 `app/build/agc2026/`（截图与合图脚本）。
- `.app` 来源：`scripts/harmony-release.sh` 的 `assembleApp` 产物，落在 `artifacts/dsh-Chat-<ver>-harmony.app`。
- 换机器时整目录拷走即可，不必再满盘找素材；**证件号只走环境变量** `HARMONY_REG_ID_NUMBER`，不落文件。

## 2. 工具与身份

```sh
cd /media/wangke/OFFICE/workspace          # 凭证 .env 与 SA json 在 workspace 根，必须在这个目录下跑
export CONNECT_API_CLI="node /home/wangke/.dsh/skills/hmos-connect-api-cli-skill/scripts/connect-api-cli.js"
$CONNECT_API_CLI account status            # 确认 auth mode: service_account
```

- appId：`6917621941315827320`（`com.dsh.dshchat`）。
- 应用已在架（`releaseState=4`）→ **正式通道不能换包**（`204144743`），只能走**公开测试**。

## 3. 公开测试（一次完整流程，2026-12-13 v1.0.64 实跑）

```sh
APP=6917621941315827320
HAP_APP=/media/wangke/OFFICE/workspace/dsh-Chat/agc/dist/dsh-Chat-v1.0.64-harmony.app

# ① 只传 OBS（-r 6 = 鸿蒙测试通道）
$CONNECT_API_CLI upload file -a $APP -f "$HAP_APP" -r 6      # → objectId
# ② 建测试版本（**主办单位两项必须在这一步一起给**，见 §4）
$CONNECT_API_CLI test version-create -a $APP --test-type 4 --test-desc "v1.0.64 公开测试"   # → versionId
# ③ 绑包
$CONNECT_API_CLI test pkg-add -a $APP --file-name dsh-Chat-v1.0.64-harmony.app --object-id <objectId>  # → pkgId
# ④ 写时间窗/配额/实名/备注（body 见下）
$CONNECT_API_CLI test version-update -a $APP --body agc/submission/body.json
# ⑤ 提审
$CONNECT_API_CLI test version-submit -a $APP -v <versionId>
```

`version-update` 的 body（公开测试必填项一次给全）：

```json
{
  "versionId": "<versionId>",
  "pkgId": "<pkgId>",
  "testUserName": "测试账号（写明两步操作路径）",
  "testUserPassword": "<测试口令>",
  "extInfo": {
    "registeredIdType": 2,
    "registeredIdNumber": "<HARMONY_REG_ID_NUMBER>",
    "appRemark": "应用名称相似问题已通过企微申诉通过"
  },
  "openTestInfo": {
    "startTime": 1765000000000, "endTime": 1766700000000, "expiredTimeLength": 7,
    "testDesc": "v1.0.64 公开测试",
    "testUserName": "测试账号（同上）", "testUserPassword": "<同 extInfo>",
    "testTaskInfo": {
      "groupInfos": [], "needShareLink": 1, "displayArea": "1",
      "needNotify": 1, "publicTestInstallLimit": 100
    }
  }
}
```

- **备注每次都写**：`应用名称相似问题已通过企微申诉通过`（用户 2026-12-13 口径，申诉已通过）。
- 实名口径：`registeredIdType` 1=企业（统一社会信用代码）/ **2=个人（身份证）** / 3=机构；本账号固定 2。

## 4. 字段落点（2026-12-13 API 实测结论）

| 字段 | 写在哪 | 能否经 API 写入 |
|---|---|---|
| `registeredIdType` / `registeredIdNumber` | 测试版本 `appInfo`（来自 `extInfo`） | ✅ `version-update` 的 `extInfo` |
| `appRemark`（提审备注） | 同上 | ✅ `extInfo.appRemark` |
| `publicTestInstallLimit` / `displayArea` / 时间窗 | `openTestInfo` | ✅ `version-update` / `test version-opentest` |
| `testUserName` / `testUserPassword`（测试账号） | 测试版本 app meta | ✅ 根、`extInfo`、`openTestInfo` 都试过，实测三处一起给最稳 |
| `registeredEntity` / `registeredEntityName`（主办单位） | 测试版本 app meta | ⚠️ 只能**创建版本时**给（见下） |

- 回读命令：`$CONNECT_API_CLI publish app-info -a $APP -r 6 -v <versionId>`
  （等价 `GET /api/publish/v3/app-info?appId=&releaseType=6&versionId=`）。
- 已实测无效的尝试（别重复踩）：把两项放进 `appInfo` 根 / `openTestInfo` / `version-create` body 的平铺或嵌套 `appInfo` / `submit` body；
  `PUT /api/publish/v3/app-info?releaseType=6` 直接回 `203489281 updateAppInfo.releaseType: Invalid enum value`；
  `releaseType=1/3` 返回 success 但**不写**这两项（服务端只读）。
- 现象：`version-submit` 报
  `[AppGalleryConnectAppMetaInfoService]registeredEntity and registeredEntityName can not be empty.`
  应用级 `publish app-info`（正式通道）里这两项是有值的（`registeredEntity=1`、`registeredEntityName=王轲`），
  **但不会下沉到测试版本记录**。
- **正确做法（2026-12-13 v1.0.64 实跑通了）**：`test version-create` 时把主办单位放进**嵌套的 `appInfo`**：
  ```json
  {"releaseType":6,"testType":4,"testDesc":"...",
   "appInfo":{"registeredEntity":1,"registeredEntityName":"<开发者主体名>",
              "registeredIdType":2,"registeredIdNumber":"<证件号>"}}
  ```
  建完立刻回读可能还是空（服务端异步补写），**等绑包/更新之后再看就有值**；
  值齐了 `version-submit` 直接 `code 0`。v1.0.64 的测试版本 `2104364120223558400` 就是这样提交成功的（`releaseState` 7→12 审核中）。
- 早先「控制台补一次」的说法已作废：**不需要点控制台**，只需要把主办单位放进 `version-create` 的 `appInfo`。
- 注意：走 `test version-create` 建 A 版时若用「平铺」字段（不放 `appInfo` 里），这两项会一直空、submit 必被
  `204144692 ... registeredEntity and registeredEntityName can not be empty` 挡住。

## 5. 直连调试工具（可选）

`agc/tmp/agc-call.js` 是几十行的直连脚本（复用 `~/.connect-api-cli-token.json`，不打印任何凭据）：

```sh
node agc/tmp/agc-call.js GET  '/api/publish/v3/app-info?appId=<appId>&releaseType=6&versionId=<versionId>'
node agc/tmp/agc-call.js PUT  '/api/publish/v2/test/version/open-test?appId=<appId>' "$(cat body.json)"
```

请求头必须是 `Authorization: Bearer <accessToken>` + `client_id: <clientId>`（用 `x-Auth-Token` 会 401）。
