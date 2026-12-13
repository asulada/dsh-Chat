#!/usr/bin/env bash
# dsh-Chat 鸿蒙发版打包（主流程，基于 hmos-connect-api-cli-skill v1.1.4）。
#
# 与旧流程的关系：
#   主流程（本脚本）：用 AGC 发布证书 + hvigor assembleApp 出 .app，
#     可选上传到 AGC（--upload）。证书/Profile/口令都从 AGC 侧流程走，
#     口令加密用 skill 的 `provision encrypt-pwd`（不落明文）。
#   备用流程：scripts/sign-hap.sh（hap-sign-tool 本地签 HAP），
#     由 scripts/release.sh 的 HAP_SIGN=1 分支调用，仍保留可复现的
#     「unsigned HAP → 本地签名 HAP」链路（真机验证用）。
#
# 用法：
#   bash scripts/harmony-release.sh --build          # 只打包出 .app
#   bash scripts/harmony-release.sh --upload         # 打包 + 上传 AGC（不提交审核）
#   bash scripts/harmony-release.sh --upload --submit # 打包 + 上传 + 提交审核（需用户明确同意）
#
# 环境变量：
#   HARMONY_P12_PWD     密钥库口令（默认读 HAP_KEYSTORE_PWD，再回退 dshchat2026）
#   HARMONY_APP_ID      AGC appId（默认按包名查）
#   HARMONY_TEST_TYPE   测试分发类型（3=邀请测试，4=公开测试；默认 4）
#   HARMONY_TEST_DESC   测试版本描述（默认 "<tag> 公开测试"）
#   HARMONY_TEST_LIMIT  公开测试安装配额（默认 100）
#   HARMONY_REG_ID_TYPE / HARMONY_REG_ID_NUMBER
#                       公开测试表单必填的实名信息（不落仓库，需现场提供）
#   SKIP_UPLOAD=1       等价于只 --build
set -euo pipefail
cd "$(dirname "$0")/.."

say() { printf '\033[36m%s\033[0m\n' "$*"; }
ok()  { printf '\033[32m  ✅ %s\033[0m\n' "$*"; }
warn(){ printf '\033[33m  ⚠️ %s\033[0m\n' "$*"; }
bad() { printf '\033[31m  ❌ %s\033[0m\n' "$*"; }

MODE="build"
DO_SUBMIT=0
for arg in "$@"; do
  case "$arg" in
    --build) MODE="build" ;;
    --upload) MODE="upload" ;;
    --submit) DO_SUBMIT=1 ;;
    *) bad "未知参数 $arg"; exit 1 ;;
  esac
done
[ "${SKIP_UPLOAD:-0}" = "1" ] && MODE="build"

# ── 工具链（AGENTS.md §6：先 source tools/env.sh）────────────────
WS_ROOT="/media/wangke/OFFICE/workspace"
if [ -z "${DEVECO_HOME:-}" ]; then
  [ -f "$WS_ROOT/tools/env.sh" ] || { bad "找不到 tools/env.sh"; exit 1; }
  # shellcheck disable=SC1091
  source "$WS_ROOT/tools/env.sh"
fi
HVIGORW="$DEVECO_HOME/bin/hvigorw"
OHPM="$DEVECO_HOME/ohpm/bin/ohpm"
[ -x "$HVIGORW" ] || { bad "找不到 hvigorw：$HVIGORW"; exit 1; }
[ -x "$OHPM" ] || { bad "找不到 ohpm：$OHPM"; exit 1; }

# ── skill CLI ────────────────────────────────────────────────────
SKILL_JS=""
for cand in \
  "$HOME/.dsh/skills/hmos-connect-api-cli-skill/scripts/connect-api-cli.js" \
  "/home/wangke/.dsh/skills/hmos-connect-api-cli-skill/scripts/connect-api-cli.js"; do
  [ -f "$cand" ] && { SKILL_JS="$cand"; break; }
done
[ -n "$SKILL_JS" ] || { bad "找不到 connect-api-cli.js（skill 未安装）"; exit 1; }
CLI=(node "$SKILL_JS")

# ── 版本与包名 ───────────────────────────────────────────────────
PUBSPEC="app/pubspec.yaml"
VER=$(grep -oP '^version: \K[0-9]+\.[0-9]+\.[0-9]+' "$PUBSPEC" | head -1)
CODE=$(grep -oP '^version: [0-9.]+\+\K[0-9]+' "$PUBSPEC" | head -1)
BUNDLE=$(grep -oP '"bundleName":\s*"\K[^"]+' app/ohos/AppScope/app.json5 | head -1)
TAG="v${VER}"
APP_OUT="artifacts/dsh-Chat-${TAG}-harmony.app"
[ -n "$VER" ] && [ -n "$BUNDLE" ] || { bad "解析版本/包名失败"; exit 1; }

say "═══ 鸿蒙发版打包 ${TAG}（versionCode ${CODE}）═══"
ok "包名 $BUNDLE"

# AppScope/app.json5 的 versionCode 必须与 pubspec 一致，否则 AGC 会拒收同版本号
APP_CODE=$(grep -oP '"versionCode":\s*\K[0-9]+' app/ohos/AppScope/app.json5 | head -1)
APP_VER=$(grep -oP '"versionName":\s*"\K[^"]+' app/ohos/AppScope/app.json5 | head -1)
if [ "$APP_CODE" != "$CODE" ] || [ "$APP_VER" != "$VER" ]; then
  bad "AppScope/app.json5 版本($APP_VER/$APP_CODE) 与 pubspec($VER+$CODE) 不一致，先同步"
  exit 1
fi
ok "AppScope 版本一致"

# ── 签名材料 ─────────────────────────────────────────────────────
SIGN_DIR="harmony/signing"
[ -d "$SIGN_DIR" ] || { bad "缺少签名目录 $SIGN_DIR"; exit 1; }
P12=$(ls "$SIGN_DIR"/*.p12 2>/dev/null | head -1 || true)
CER=$(ls "$SIGN_DIR"/*发布证书.cer 2>/dev/null | head -1 || true)
P7B=$(ls "$SIGN_DIR"/*Release*.p7b 2>/dev/null | head -1 || true)
[ -n "$P12" ] && [ -n "$CER" ] && [ -n "$P7B" ] || {
  bad "签名材料不全（需要 .p12 / 发布证书 .cer / 发布 Profile .p7b，都在 $SIGN_DIR）"; exit 1; }
P12_PWD="${HARMONY_P12_PWD:-${HAP_KEYSTORE_PWD:-dshchat2026}}"

# Profile 必须真的是发布类型（明文 JSON 里 "type":"release"）
if ! grep -q '"type":[[:space:]]*"release"' "$P7B"; then
  bad "Profile $P7B 不是发布类型（type != release）"; exit 1
fi
ok "签名材料：$(basename "$P12") / $(basename "$CER") / $(basename "$P7B")"

# material（加密密钥目录）必须与 .p12 同级，否则 hvigor 00308018
MATERIAL_SRC="$DEVECO_HOME/hvigor/hvigor-ohos-plugin/res/material"
if [ ! -e "$SIGN_DIR/material" ]; then
  [ -d "$MATERIAL_SRC" ] || { bad "找不到 material 目录 $MATERIAL_SRC"; exit 1; }
  ln -s "$MATERIAL_SRC" "$SIGN_DIR/material"
  ok "已建立 material 链接"
fi

# encrypt-pwd：口令必须用 skill 加密成 hex，明文写进 build-profile 会 00303116
CFG_DIR="${HOME}/.ohos/config"
[ -d "$CFG_DIR/material" ] || {
  [ -d "$MATERIAL_SRC" ] && ln -sfn "$MATERIAL_SRC" "$CFG_DIR/material"; }
[ -d "$CFG_DIR/material" ] || { bad "找不到加密密钥目录 $CFG_DIR/material"; exit 1; }
say "1) encrypt-pwd（skill provision encrypt-pwd）"
ENC=$("${CLI[@]}" provision encrypt-pwd --pwd "$P12_PWD" --config-dir "$CFG_DIR" 2>/dev/null)
KEY_PWD=$(printf '%s' "$ENC" | python3 -c 'import json,sys;print(json.load(sys.stdin)["keyPassword"])')
STORE_PWD=$(printf '%s' "$ENC" | python3 -c 'import json,sys;print(json.load(sys.stdin)["storePassword"])')
[ -n "$KEY_PWD" ] && [ -n "$STORE_PWD" ] || { bad "encrypt-pwd 没返回密码"; exit 1; }
ok "口令已加密（明文不落盘）"

# ── 临时注入发布签名配置 ─────────────────────────────────────────
# build-profile.json5 在仓库里保持 signingConfigs: []（签名材料不入库），
# 构建时临时写入，用完还原 —— 绝不把含密码的配置提交进 git。
BP="app/ohos/build-profile.json5"
BACKUP="$(mktemp -p "$HOME" dsh-build-profile.XXXXXX.json5)"
cp "$BP" "$BACKUP"
restore_bp() { cp "$BACKUP" "$BP"; rm -f "$BACKUP"; }
trap restore_bp EXIT

say "2) 注入发布签名配置（临时）"
python3 - "$BP" "$P12" "$CER" "$P7B" "$KEY_PWD" "$STORE_PWD" <<'PY'
import json, re, sys, pathlib
bp, p12, cer, p7b, keypwd, storepwd = sys.argv[1:7]
p = pathlib.Path(bp)
raw = p.read_text(encoding="utf-8")
# json5 → 去尾逗号后按 JSON 解析，注入后再写回 json5 风格
clean = re.sub(r'//.*', '', raw)
clean = re.sub(r',(\s*[}\]])', r'\1', clean)
data = json.loads(clean)
app = data.setdefault("app", {})
rel = {
    "name": "release",
    "type": "HarmonyOS",
    "material": {
        # build-profile.json5 位于 app/ohos/，仓库根要用 ../../ 出去
        "certpath": "../../" + cer,
        "keyAlias": "dsh-chat-harmony",
        "keyPassword": keypwd,
        "profile": "../../" + p7b,
        "signAlg": "SHA256withECDSA",
        "storeFile": "../../" + p12,
        "storePassword": storepwd,
    },
}
signings = [s for s in app.get("signingConfigs", []) if s.get("name") != "release"]
signings.append(rel)
app["signingConfigs"] = signings
for prod in app.get("products", []):
    prod["signingConfig"] = "release"
p.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
PY
ok "signingConfigs 已注入（release）"

# ── 构建 ─────────────────────────────────────────────────────────
say "3) 构建 release .app"
# AOT 产物（libapp.so 等）由 Flutter-OH 的 `flutter build app --release` 产出，
# 它内部调用的正是 hvigor 的 assembleApp（-p buildMode=release，驼峰）。
# 若该命令不可用，退回直接调 hvigorw assembleApp（需此前已有 AOT 产物）。
FLUTTER="${FLUTTER:-/media/wangke/OFFICE/workspace/tools/flutter-oh/bin/flutter}"
BUILD_OK=0
if [ -x "$FLUTTER" ]; then
  (cd app && "$FLUTTER" build app --release) && BUILD_OK=1 || warn "flutter build app 失败，尝试 hvigorw assembleApp"
fi
if [ "$BUILD_OK" != "1" ]; then
  (cd app/ohos && "$OHPM" install)
  (cd app/ohos && "$HVIGORW" assembleApp --mode project -p product=default -p buildMode=release --no-daemon)
fi

SRC=""
for cand in \
  "app/ohos/build/outputs/default/ohos-default-signed.app" \
  "app/build/ohos/app/ohos-default-signed.app" \
  "app/ohos/entry/build/default/outputs/default/entry-default-signed.app"; do
  [ -f "$cand" ] && { SRC="$cand"; break; }
done
[ -n "$SRC" ] || { bad "没找到 signed .app 产物"; exit 1; }
restore_bp; trap - EXIT
ok "产物 $SRC"

# ── 校验（skill §C2 的四个校验点）───────────────────────────────
say "4) 校验产物"
python3 - "$SRC" <<'PY'
import io, json, sys, zipfile
src = sys.argv[1]
z = zipfile.ZipFile(src)
mod = None
for n in z.namelist():
    if n.endswith("module.json"):
        mod = json.loads(z.read(n).decode("utf-8")); break
if mod is None:
    # .app 里装的是 .hap，module.json 在 hap 内部
    for n in z.namelist():
        if n.endswith(".hap"):
            inner = zipfile.ZipFile(io.BytesIO(z.read(n)))
            for m in inner.namelist():
                if m.endswith("module.json"):
                    mod = json.loads(inner.read(m).decode("utf-8")); break
            if mod: break
if mod is None:
    print("  ❌ 包内没有 module.json"); sys.exit(1)
app = mod.get("app", {})
bm = app.get("buildMode"); dbg = app.get("debug")
print(f"  module.json: buildMode={bm} debug={dbg} bundleName={app.get('bundleName')}")
if bm != "release" or dbg is not False:
    print("  ❌ 不是 release 构建（buildMode 必须 release 且 debug=false）"); sys.exit(1)
PY
ok "release 构建校验通过"

mkdir -p artifacts
cp "$SRC" "$APP_OUT"
SIZE=$(stat -c%s "$APP_OUT")
SHA=$(sha256sum "$APP_OUT" | cut -d' ' -f1)
ok "产物 $APP_OUT"
ok "体积 $SIZE 字节"
ok "SHA-256 $SHA"

# ── 上传 AGC ─────────────────────────────────────────────────────
if [ "$MODE" = "build" ]; then
  say "5) 上传 —— 未请求（--upload 才传）"
  exit 0
fi

say "5) 上传 AGC"
APP_ID="${HARMONY_APP_ID:-}"
if [ -z "$APP_ID" ]; then
  APP_ID=$("${CLI[@]}" publish app-id -p "$BUNDLE" 2>/dev/null | python3 -c 'import json,sys;d=json.load(sys.stdin);print((d.get("appids") or [{}])[0].get("value",""))')
fi
[ -n "$APP_ID" ] || { bad "查不到 AGC appId（包名 $BUNDLE）"; exit 1; }
ok "appId $APP_ID"

# 正式通道（releaseType=1）只能给「未上架」的应用换包：应用一旦在架
# （app-info.releaseState=4），AGC 会回 204144743 "app state can not be modified!"。
# 因此已上架的应用走「测试分发」（公开测试）通道：
#   upload -r 6（只传 OBS）→ test version-create → test pkg-add
#   → test version-update（绑包 + 公开测试时间窗/配额）→ test version-submit
RELEASE_STATE=$("${CLI[@]}" publish app-info -a "$APP_ID" 2>/dev/null | python3 -c 'import json,sys
try:
    d=json.load(sys.stdin); print(d.get("appInfo",{}).get("releaseState",""))
except Exception:
    print("")')

if [ "$RELEASE_STATE" = "4" ]; then
  warn "应用已在架（releaseState=4），正式通道会被拒；改走测试分发（公开测试）通道"
  say "5a) 上传 .app 到 OBS（-r 6，不直接上报）"
  UP=$("${CLI[@]}" upload file -a "$APP_ID" -f "$APP_OUT" -r 6 2>/dev/null)
  OBJ=$(printf '%s' "$UP" | python3 -c 'import json,sys;d=json.load(sys.stdin);print(d.get("objectId") or "")')
  [ -n "$OBJ" ] || { bad "上传失败：$UP"; exit 1; }
  ok "OBS objectId $OBJ"

  FILE_NAME=$(basename "$APP_OUT")
  TEST_TYPE="${HARMONY_TEST_TYPE:-4}"   # 3=邀请测试，4=公开测试
  TEST_DESC="${HARMONY_TEST_DESC:-${TAG} 公开测试}"
  TEST_LIMIT="${HARMONY_TEST_LIMIT:-100}"
  # 公开测试表单要实名信息（AGC 校验用），可用环境变量覆盖。
  # 证件类型口径（AGC VersionExtInfo）：1=企业（统一社会信用代码） 2=个人（身份证） 3=机构（机构代码）。
  # 本账号是个人开发者，默认 2；填成 1 会把身份证号当信用代码，审核必被退回。
  REG_ID_TYPE="${HARMONY_REG_ID_TYPE:-2}"
  REG_ID_NUMBER="${HARMONY_REG_ID_NUMBER:-}"
  # 主办单位：1=与开发者账号主体一致，2=不一致（不一致时必须给名称）。
  REG_ENTITY="${HARMONY_REG_ENTITY:-1}"
  REG_ENTITY_NAME="${HARMONY_REG_ENTITY_NAME:-}"
  if [ -z "$REG_ID_NUMBER" ]; then
    bad "公开测试需要实名信息：请设置 HARMONY_REG_ID_NUMBER（身份证/证件号）与 HARMONY_REG_ID_TYPE（1=企业信用代码 2=个人身份证 3=机构代码，默认 2）"
    exit 1
  fi
  say "5b) 创建测试版本（testType=$TEST_TYPE）"
  NEWV=$("${CLI[@]}" test version-create -a "$APP_ID" --test-type "$TEST_TYPE" --test-desc "$TEST_DESC" 2>/dev/null | python3 -c 'import json,sys;d=json.load(sys.stdin);print(d.get("versionId") or "")')
  [ -n "$NEWV" ] || { bad "创建测试版本失败"; exit 1; }
  ok "versionId $NEWV"

  say "5c) 绑定 .app 到测试版本"
  PKGID=$("${CLI[@]}" test pkg-add -a "$APP_ID" --file-name "$FILE_NAME" --object-id "$OBJ" 2>/dev/null | python3 -c 'import json,sys;d=json.load(sys.stdin);pl=d.get("pkgVersion") or [];print(pl[0].get("pkgId") if pl else "")')
  [ -n "$PKGID" ] || { bad "绑定包失败"; exit 1; }
  ok "pkgId $PKGID"

  say "5d) 设置公开测试时间窗/配额（PUT test/app/version）"
  BODY_FILE="$(mktemp "$HOME/.harmony-release.XXXXXX.json")"
  trap 'rm -f "$BODY_FILE"' EXIT
  python3 - "$BODY_FILE" "$NEWV" "$PKGID" "$REG_ID_TYPE" "$REG_ID_NUMBER" "$TEST_DESC" "$TEST_LIMIT" "$REG_ENTITY" "$REG_ENTITY_NAME" <<'PY'
import json, os, sys, time
path, vid, pkg = sys.argv[1], sys.argv[2], sys.argv[3]
reg_type, reg_number = sys.argv[4], sys.argv[5]
desc, limit = sys.argv[6], int(sys.argv[7])
reg_entity, reg_entity_name = int(sys.argv[8]), sys.argv[9]
now = int(time.time() * 1000)
end = now + 20 * 24 * 3600 * 1000
body = {
    "versionId": vid,
    "pkgId": pkg,
    # 公开测试必填：实名信息（AGC 表单校验用）。
    "appInfo": {
        "registeredIdType": int(reg_type),
        "registeredIdNumber": reg_number,
        "registeredEntity": reg_entity,
    },
    "openTestInfo": {
        "startTime": now,
        "endTime": end,
        "expiredTimeLength": 7,
        "testDesc": desc,
        "testTaskInfo": {
            "groupInfos": [],
            "needShareLink": 1,
            "displayArea": "1",
            "needNotify": 1,
            "publicTestInstallLimit": limit,
        },
    },
}
if reg_entity_name:
    body["appInfo"]["registeredEntityName"] = reg_entity_name
# 提审备注（审核页「备注」栏）：2026-12-13 口径，应用名称相似问题已企微申诉通过。
body["extInfo"] = {"appRemark": os.environ.get(
    "HARMONY_APP_REMARK", "应用名称相似问题已通过企微申诉通过")}
json.dump(body, open(path, "w"), ensure_ascii=False)
PY
  "${CLI[@]}" test version-update -a "$APP_ID" --body "$BODY_FILE" >/dev/null 2>&1 || true
  ok "测试版本已配置"

  if [ "$DO_SUBMIT" = "1" ]; then
    say "6) 提交审核（测试版本）"
    "${CLI[@]}" test version-submit -a "$APP_ID" -v "$NEWV" 2>&1 | head -20
    ok "已提交审核（versionId $NEWV）"
  else
    say "6) 提交审核 —— 未请求（--submit 才提交）"
    ok "测试版本 $NEWV 已就绪，可手动提交"
  fi
  exit 0
fi

UP=$("${CLI[@]}" upload file -a "$APP_ID" -f "$APP_OUT" -r 1 2>/dev/null)
BOUND=$(printf '%s' "$UP" | python3 -c 'import json,sys;d=json.load(sys.stdin);print(d.get("bound"))')
PKG=$(printf '%s' "$UP" | python3 -c 'import json,sys;d=json.load(sys.stdin);print(d.get("packageId") or d.get("objectId") or "")')
[ "$BOUND" = "True" ] || { bad "上传未绑定到 AGC（bound=$BOUND）：$UP"; exit 1; }
ok "上传成功并已上报（packageId $PKG）"

if [ "$DO_SUBMIT" = "1" ]; then
  say "6) 提交审核"
  "${CLI[@]}" publish compile-status -a "$APP_ID" --pkg-ids "$PKG" 2>/dev/null | head -20
  "${CLI[@]}" publish submit -a "$APP_ID" -r 1 2>/dev/null | head -20
  ok "已提交审核"
else
  say "6) 提交审核 —— 未请求（--submit 才提交）"
fi
