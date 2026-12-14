# 调查报告：AGC 最新上架（v2.0.0 正式通道）审核未通过原因

- 调查时间：2026-12-14 17:26（Asia/Shanghai）
- 对象：`com.dsh.dshchat`（appId `6917621941315827320`），正式通道版本 v2.0.0 / versionCode 66 / versionId `2084830903183352064`
- 结论来源：AGC 开放 API `GET /api/publish/v3/app-info`（releaseType=1）返回的 `auditInfo.auditOpinion`

## 1. 当前版本状态快照

| 通道 | 版本 | versionId | 状态 | 最后更新（北京时间） |
|---|---|---|---|---|
| 正式（releaseType=1） | 2.0.0（code 66） | 2084830903183352064 | `releaseState=1`，已出审核意见（未通过） | 2026-12-14 17:21 |
| 公开测试（releaseType=6） | 2.0.0（code 66） | 2104697913128000064 | `releaseState=4`，`reviewState=2`（已通过，测试中） | 2026-12-13 22:35 |
| 公开测试（releaseType=6） | 1.0.64（code 65） | 2104364120223558400 | `releaseState=11`，`reviewState=1`（测试通道不返回审核意见） | 2026-12-13 22:34 |

即：**公开测试通道 v2.0.0 已放行，正式上架通道 v2.0.0 今天 17:21 被驳回**。

时间口径提醒：`app-info.updateTime` 是 UTC 字符串（显示 `09:21:00` 即北京 17:21），`version/brief-info/list.updateTime` 是毫秒时间戳。

## 2. 审核意见原文（4 条）

1. **AI 生成内容标识材料未提交**（不符合法规要求）
   - 建议：补充提交人工智能生成合成内容标识相关材料——应用内已添加内容显式标识截图。
   - 参考：https://developer.huawei.com/consumer/cn/doc/app/50111-10
2. **缺少 AI 文本生成的资质证明文件**
   - 建议：(1) AI 文本生成模块补充《安全评估报告》＋该报告在全国互联网安全服务管理平台的提交结果截图，且现场检查结果为"通过"或审核状态"审核通过"；
   - (2) 若应用内已无相关模块，在开发者中心「分发 > 版本信息 > 应用审核信息 > 备注栏」备注说明；
   - 版权资质上传路径：「分发 > 版本信息 > 版权信息」。
3. **APP 核准（APP 备案）校验未通过**
   - 建议：(1) 完成 APP 备案，且备案主体信息、应用名称、包名须与在架应用一致并保持有效；(2) 若应用为单机或服务器不在中国大陆，在「分发 > 版本信息 > 备案信息」正确勾选核准（备案）信息。
4. **审核员配对失败，无法验证功能**
   - 原文测试步骤：连接地址和令牌提示配对失败；环境 Wi-Fi、HarmonyOS 7.0.0（Mate 80 Pro）、API 26、中文。
   - 建议：需账号才能使用时，在「应用审核信息」提交有效可用的账号与登录信息。

## 3. 逐条处置建议（对照本地已有材料）

- 第 1 条：`agc/materials/01–06、09` 与 `agc/store/AI标识-*.png` 已备好（首启书面告知、输入条免责、回复 AI 角标、生成中提示、整流程录屏）。缺的是**在 AGC 上把这些作为"AI 标识材料"随版本提交**——公开测试时没走这个入口，正式通道要在「应用审核信息」补附件/备注。
- 第 2 条：`agc/store/DSH-Chat-安全评估报告平台审核通过截图.png` 已有平台审核通过截图，但**没有走「版权信息」上传**；同时 2.0.0 备注里只写了"局域网单机、不运营服务器"，没有明确"AI 生成能力不对外提供"的资质说明路径，需要按意见补上传或按 (2) 在备注栏说明。
- 第 3 条：本地 API 查不到备案状态（appInfo 无备案字段），要在控制台「备案信息」核对：备案主体/应用名/包名是否与 `com.dsh.dshchat`、`DSH Chat` 一致；若判定为单机/服务器不在大陆，勾选对应选项即可。
- 第 4 条：审核员拿到的配对信息失效（隧道冷启动超时或令牌过期）。公开测试用的是 `DSH1:` 配置码；正式提审要在「应用审核信息」给**当次有效**的配置码/令牌，并写清"若首次提示探不通，再点一次导入并连接"的操作说明（与 `agc/materials/说明.md` 口径一致）。

## 4. 复查命令

```sh
cd /media/wangke/OFFICE/workspace        # 凭证 .env 与 SA json 在此
SK=/home/wangke/.dsh/skills/hmos-connect-api-cli-skill/scripts/connect-api-cli.js
node $SK publish app-info -a 6917621941315827320 -r 1 -v 2084830903183352064   # 含 auditInfo.auditOpinion
node /media/wangke/OFFICE/workspace/dsh-Chat/agc/tmp/agc-http.js POST \
  '/api/publish/v3/version/brief-info/list' '{"releaseType":6,"currentPage":1,"pageSize":10}' \
  '{"appId":"6917621941315827320"}'                                            # 测试通道版本列表
```

注：`publish app-info -r 1` 不加 `-v` 也会带出同一条 `auditInfo`；测试通道（-r 6）不返回 `auditOpinion`，只有 `releaseState/reviewState`。

## 5. 本次已执行的处置（2026-12-14 17:41）

1. `agc/store/DSH-Chat-安全评估报告平台审核通过截图.png` 已替换为用户提供的全国互联网安全管理服务平台
   「我的申请」截图（主体/新增 APP/安全评估三项均"审核通过"，正宁县网安大队），旧图留
   `DSH-Chat-安全评估报告平台审核通过截图.old.png`。
2. 正式通道（releaseType=1，versionId `2084830903183352064`）「应用审核信息」已通过
   `PUT /api/publish/v3/app-info` 覆盖写入：
   - `testUserName`：请点击“会和服务中”点击”Gitee 令牌“ 粘贴
   - `testUserPassword`：`1b02****ba9b`（完整值在 AGC 侧与 `agc/submission/`，不入库）
   - `appRemark`：配对操作说明 + `[应用名称DSH Chat 已通过企业微信申诉通过]`
     `[网络权限仅用于局域网内与服务端通信，不涉及公网数据交互]` `[版权软著为非必须提供]`
3. 回读结果：`code 0`，`releaseState` 1 → **7（可编辑待提交）**，`updateTime` 2026-12-14 17:41:54。
   **改完必须重新提审**，否则不会进入审核队列。
4. 仍待人工完成（API 无对应写入口）：版权信息上传《安全评估报告》+ 本平台审核通过截图 + AI 标识截图；
   备案信息核对（备案主体/应用名/包名一致或勾选单机/服务器不在大陆）。
5. 2026-12-14 17:5x 在鸿蒙真机（HUAWEI Mate X6，hdc 192.168.1.211:33039、应用 2.0.0+66）重拍材料到
   `agc/materials/v2.0.0/`（9 张），路径实测：撤回同意清数据 → 首启同意页 → 令牌 → 发现 3 台服务端 →
   选 Def-4C8G11700 连接成功 → 切回 wangke-PC。复审「显式标识」与「配对」两项用这套图。
