#!/usr/bin/env bash
# 一条命令发版：抬版本号 → 提交 → 打 tag → **只推 tag**。分支（main）由你自己推，脚本不碰：
# 顺序是「你先 push 分支 → 等 ci.yml 绿 → 再跑本脚本」，脚本只把发版这一步推出去。
# tag 推上去之后 GitHub Actions 干活：tag 那趟打 APK 并建 Release（release.yml）。
#
# ## 为什么不复用 scripts/release.sh
#
# 那份是**上游**的两阶段发版：本机用 Flutter-OH 打 APK/HAP，再发 Gitee 主站 +
# AtomGit 备站（坐标全是 `westanke/*`）。本仓是 fork：没有 Gitee/AtomGit 远端，
# 也没有那套本机工具链。打包交给 GitHub Actions，这里只负责把版本号抬对、tag 打对。
#
# ## 版本号怎么算（2026-11-28 改：贴上游 + semver 预发布后缀）
#
# 版本号 = `<上游版本>-<后缀>.<N>`，例如 `1.0.38-asulada.3`。
#
#   - **上游版本**（`X.Y.Z`）取上游 `westanke/host-Chat` 的最新 pubspec
#     （读本地已 fetch 的 `westanke/main`；没这个 ref 就让用户 `git fetch westanke`，
#      或用 `--base X.Y.Z` / `UPSTREAM_BASE=` 显式给）。
#     本仓跟着上游的版本线走：上游到 2.17.5，这边就是 `2.17.5-asulada.N`。
#   - **后缀**默认 `asulada`（`SUFFIX=` 可换），**N 在同一基线上 +1、换基线归 1**：
#     1.0.38-asulada.1 → .2 → … ；上游抬到 1.0.39 后重新从 `.1` 开始。
#   - N 的来源取 max(pubspec 现有 N, 已有 `v<基线>-<后缀>.*` tag 的 N) + 1，
#     所以本地删了 tag 或改了 pubspec 也不会撞号。
#
# semver 合法性（这条是硬要求，`release_check.dart` 按 semver §11 比较）：
# `<基线>-asulada.N` 是合法的 pre-release，`1.0.38-asulada.2 > 1.0.38-asulada.1`，
# 且 `< 1.0.38`（同基座的正式版更"新"）。
#
# 构建号（`+N`，Android 的 versionCode）**每次发版 +1**，永不回退——Android 只认
# 它判"能不能覆盖安装"。
#
# 一起改三处，保证「tag == versionName」：
#   1. `app/pubspec.yaml` 的 `version: X.Y.Z-asulada.N+BUILD`（`release.yml` 的核对依据）
#   2. `app/ohos/AppScope/app.json5` 的 `versionCode`（= BUILD）与 `versionName`
#      （**只写纯数字基座 `X.Y.Z`**：鸿蒙与 iOS 的版本串都不许带后缀）
#   3. git tag `vX.Y.Z-asulada.N`
#
# ## 三个安全闸（`--dry-run` 只看不写，不算闸）
#
#   - 工作区有 tracked 改动 → 拒绝（`ALLOW_DIRTY=1` 才放行，会打印清单）
#   - tag 已存在 → 拒绝（重发同一版请手动删 tag：`git tag -d vX` + `git push origin :refs/tags/vX`）
#   - 当前分支不是 `main` → 拒绝（`BRANCH=<名字>` 覆盖）
#
# 用法：
#   bash scripts/bump-release.sh              # 基线取上游、N +1，提交 + 打 tag + 只推 tag
#   bash scripts/bump-release.sh --dry-run    # 只算、只打印，不动任何文件、不推
#   bash scripts/bump-release.sh --base 2.17.5  # 上游没 fetch 时手动指定基线
#   SUFFIX=xxx bash scripts/bump-release.sh  # 换后缀（默认 asulada）
# 注：抬位参数（major/minor/patch）2026-11-28 已下线——基线由上游定，不由本仓决定。
set -euo pipefail
cd "$(dirname "$0")/.."

PUB="app/pubspec.yaml"
JSON5="app/ohos/AppScope/app.json5"
BRANCH="${BRANCH:-main}"

SUFFIX="${SUFFIX:-asulada}"                     # 后缀前缀；变的是后面的 N
UPSTREAM_REF="${UPSTREAM_REF:-westanke/main}"   # 上游 pubspec 从哪个 ref 读
BASE_ARG="${UPSTREAM_BASE:-}"                   # --base / UPSTREAM_BASE 显式指定基线
DRY_RUN=0

say() { printf '\033[36m%s\033[0m\n' "$*"; }
die() { printf '\033[31m✗ %s\033[0m\n' "$*" >&2; exit 1; }
warn() { printf '\033[33m! %s\033[0m\n' "$*" >&2; }

while [ $# -gt 0 ]; do
  case "$1" in
    --base)
      shift
      [ $# -gt 0 ] || die "--base 后面要跟基线版本，如 --base 2.17.5"
      BASE_ARG="$1"
      ;;
    --base=*) BASE_ARG="${1#--base=}" ;;
    --dry-run) DRY_RUN=1 ;;
    -h|--help) awk 'NR > 1 && /^set -euo/ { exit } NR > 1 { sub(/^# ?/, ""); print }' "$0"; exit 0 ;;
    major|minor|patch)
      die "抬位参数 $1 已下线：基线跟上游走，要指定基线用 --base X.Y.Z"
      ;;
    *) die "不认识的参数：$1（只接 --base X.Y.Z、--dry-run）" ;;
  esac
  shift
done

[ -f "$PUB" ] || die "找不到 $PUB（请在仓根跑，或让脚本自己在仓根）"

# ── 1. 基线（上游版本）、现状、后缀计数 ───────────────────────────────
BASE="$BASE_ARG"
if [ -z "$BASE" ]; then
  UP_LINE="$(git show "$UPSTREAM_REF:app/pubspec.yaml" 2>/dev/null \
    | grep -E '^version: ' | head -n1 | sed -E 's/^version: *//' | tr -d '\r' || true)"
  [ -n "$UP_LINE" ] || die "读不到上游版本（$UPSTREAM_REF:app/pubspec.yaml）。先 git fetch westanke，或用 --base X.Y.Z 指定。"
  BASE="${UP_LINE%%+*}"
  BASE="${BASE%%-*}"
  SRC="$UPSTREAM_REF:app/pubspec.yaml"
else
  SRC="显式指定（--base / UPSTREAM_BASE）"
fi
case "$BASE" in
  [0-9]*.[0-9]*.[0-9]*) ;;
  *) die "基线不是 X.Y.Z：$BASE" ;;
esac

CUR="$(grep -E '^version: ' "$PUB" | head -n1 | sed -E 's/^version: *//' | tr -d '\r')"
[ -n "$CUR" ] || die "$PUB 里没有 version: 行"
CUR_VER="${CUR%%+*}"   # 形如 1.0.38-asulada.3
CUR_BUILD="${CUR##*+}"
case "$CUR_BUILD" in ''|*[!0-9]*) CUR_BUILD=0 ;; esac   # 没有 +N 时归 0

LAST_TAG="$(git tag --list 'v[0-9]*' --sort=-v:refname | head -n1 || true)"

# N 只跟「同一条基线 + 同一个后缀」有关：上游抬了基线，这边自然从 .1 重新数。
MAXN=0
for t in $(git tag --list "v${BASE}-${SUFFIX}.*"); do
  n="${t##*.}"
  case "$n" in ''|*[!0-9]*) continue ;; esac
  if [ "$n" -gt "$MAXN" ]; then MAXN="$n"; fi
done
case "$CUR_VER" in   # pubspec 的 N 可能已领先（tag 还没建、或 tag 被删过）
  "${BASE}-${SUFFIX}."*)
    n="${CUR_VER##*.}"
    case "$n" in
      ''|*[!0-9]*) ;;
      *) if [ "$n" -gt "$MAXN" ]; then MAXN="$n"; fi ;;
    esac
    ;;
esac

NEW_N=$((MAXN + 1))
NEW_BUILD=$((CUR_BUILD + 1))   # versionCode 只增不减：Android 靠它判能不能覆盖安装
NEW_VER="${BASE}-${SUFFIX}.${NEW_N}"
NEW_TAG="v${NEW_VER}"
NEW_LINE="version: ${NEW_VER}+${NEW_BUILD}"

say "基线：$BASE（来源 $SRC）"
say "当前：pubspec $CUR ｜ 最近 tag：${LAST_TAG:-无}"
say "后缀计数：${BASE}-${SUFFIX}.${MAXN} → .${NEW_N}"
say "目标：$NEW_LINE ｜ tag $NEW_TAG ｜ 构建号 $CUR_BUILD → $NEW_BUILD ｜ 分支 $BRANCH"

if [ "$DRY_RUN" = 1 ]; then
  say "DRY_RUN=1：到此为止，没有改动任何文件、没有推送。"
  exit 0
fi

# ── 2. 安全闸 ──────────────────────────────────────────────────────────
DIRTY="$(git status --porcelain --untracked-files=no | grep -vE "^ M ($PUB|$JSON5)$" || true)"
if [ -n "$DIRTY" ]; then
  if [ "${ALLOW_DIRTY:-0}" = "1" ]; then
    warn "工作区有未提交的 tracked 改动，ALLOW_DIRTY=1 放行（它们不会进这次提交）："
    printf '%s\n' "$DIRTY" >&2
  else
    printf '%s\n' "$DIRTY" >&2
    die "工作区不干净。先提交/暂存，或用 ALLOW_DIRTY=1 明确放行。"
  fi
fi

CUR_BRANCH="$(git rev-parse --abbrev-ref HEAD)"
[ "$CUR_BRANCH" = "$BRANCH" ] || die "当前在 $CUR_BRANCH，不是 $BRANCH（用 BRANCH=$CUR_BRANCH 覆盖）"

if git rev-parse -q --verify "refs/tags/$NEW_TAG" >/dev/null; then
  die "tag $NEW_TAG 已存在。重发同一版请先 git tag -d $NEW_TAG && git push origin :refs/tags/$NEW_TAG"
fi

# ── 3. 写回版本号（保留原文件行尾：这两个文件是 CRLF，sed 会把 \r 吃掉）──────
replace_line() { # $1=文件 $2=匹配用的 ERE $3=新行内容（不含行尾）
  local file="$1" pat="$2" new="$3" cr="" tmp
  if grep -q $'\r' "$file" 2>/dev/null; then cr=$'\r'; fi
  tmp="$(mktemp)"
  awk -v pat="$pat" -v new="$new" -v cr="$cr" \
    '$0 ~ pat { print new cr; next } { print }' "$file" >"$tmp"
  cat "$tmp" >"$file"   # 不用 mv：mv 换 inode，会丢权限位与硬链接
  rm -f "$tmp"
}

replace_line "$PUB" '^version: ' "$NEW_LINE"
say "写入 $PUB：$NEW_LINE"

if [ -f "$JSON5" ]; then
  replace_line "$JSON5" '"versionCode"' "    \"versionCode\": $NEW_BUILD,"
  # versionName 只写纯数字基座：鸿蒙/iOS 的版本串不许带预发布后缀
  replace_line "$JSON5" '"versionName"' "    \"versionName\": \"$BASE\","
  say "写入 $JSON5：versionCode $NEW_BUILD / versionName $BASE（纯数字，不带后缀）"
else
  warn "没有 $JSON5，跳过鸿蒙侧版本号"
fi

# 自查：tag 将来要与 pubspec 的 versionName 严格相等（release.yml 会核对，不等就红）
grep -q "version: $NEW_VER+$NEW_BUILD" "$PUB" || die "写回后 pubspec 不是 $NEW_VER+$NEW_BUILD"
if [ -f "$JSON5" ]; then
  grep -q "\"versionName\": \"$BASE\"" "$JSON5" || die "写回后 $JSON5 的 versionName 不是 $BASE"
fi

# ── 4. 提交 + 打 tag ────────────────────────────────────────────────────
git add "$PUB"
if [ -f "$JSON5" ]; then git add "$JSON5"; fi

# 没有变化就别造空提交。两种「没变化」走不同的路：
#   a) 版本号本来就已经是目标值、只是 tag 还没打（比如手工把 pubspec 改成了 1.0.38-asulada.2）
#      → 直接在 HEAD 上补 tag；
#   b) 连 tag 都是这一版了 → 拒绝，并说清怎么出下一版。
if git diff --cached --quiet; then
  warn "版本号已经是 $NEW_VER+$NEW_BUILD，没有要提交的改动；直接在 HEAD 上打 tag $NEW_TAG"
  git tag -a "$NEW_TAG" -m "$NEW_TAG" "$(git rev-parse HEAD)"
  say "已打 tag：$NEW_TAG"
else
  git commit --quiet -m "chore(release): $NEW_TAG+$NEW_BUILD"
  say "已提交：chore(release): $NEW_TAG+$NEW_BUILD"
  git tag -a "$NEW_TAG" -m "$NEW_TAG" "$(git rev-parse HEAD)"
  say "已打 tag：$NEW_TAG"
fi

# ── 5. 只推 tag（分支由你自己推）────────────────────────────────────────
say "推 tag $NEW_TAG …（release.yml 会打 APK 并建 Release）"
git push origin "$NEW_TAG"

REMOTE_URL="$(git remote get-url origin 2>/dev/null || echo '')"
SLUG="$(printf '%s' "$REMOTE_URL" | sed -E 's#.*[:/]([^/:]+/[^/:]+?)(\.git)?$#\1#')"

# 分支落后就明说：tag 已经指到这个提交上了，但 origin 的 main 还没走到它。
if git rev-parse --verify --quiet "origin/$BRANCH" >/dev/null 2>&1; then
  AHEAD="$(git rev-list --count "origin/$BRANCH..HEAD" 2>/dev/null || echo 0)"
  if [ "${AHEAD:-0}" -gt 0 ]; then
    warn "origin/$BRANCH 比本地少 $AHEAD 个提交（含这次版本号提交）；本脚本不推分支，记得自己 git push origin $BRANCH"
  fi
fi

say "tag 推完了。看进度：https://github.com/${SLUG}/actions"
say "Release 会落在：https://github.com/${SLUG}/releases/tag/${NEW_TAG}"
say "分工：分支那趟跑门禁（ci.yml，你自己推触发），tag 那趟打包 + 发版。"
