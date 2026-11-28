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
# ## 版本号怎么算
#
# 基准 = max(`app/pubspec.yaml` 的 `X.Y.Z`, 最近一个 `v*` tag 的 `X.Y.Z`)。
#
#   - `vX.Y.Z` 这个 tag **还不存在** → 直接发 `X.Y.Z`
#     （本仓第一次发这条版本线时会这样：pubspec 已是 2.0.0、还没有 v2.0.0，
#      于是第一个 tag 就是 `v2.0.0`，不是 `v2.0.1`。）
#   - tag 已存在 → 按级别抬位：patch 2.0.0→2.0.1、minor 2.0.1→2.1.0、major 2.1.0→3.0.0
#
# 构建号（`+N`，Android 的 versionCode）**每次发版都 +1**；首次发这条版本线时
# 保留 pubspec 里现有的值（否则 2.0.0 会顶着 1.0.x 的 versionCode 发出去）。
#
# 一起改三处，保证「tag == versionName」：
#   1. `app/pubspec.yaml` 的 `version: X.Y.Z+N`（`release.yml` 的核对依据）
#   2. `app/ohos/AppScope/app.json5` 的 `versionCode` / `versionName`（HAP 的「关于」页）
#   3. git tag `vX.Y.Z`
#
# ## 三个安全闸（`--dry-run` 只看不写，不算闸）
#
#   - 工作区有 tracked 改动 → 拒绝（`ALLOW_DIRTY=1` 才放行，会打印清单）
#   - tag 已存在 → 拒绝（重发同一版请手动删 tag：`git tag -d vX` + `git push origin :refs/tags/vX`）
#   - 当前分支不是 `main` → 拒绝（`BRANCH=<名字>` 覆盖）
#
# 用法：
#   bash scripts/bump-release.sh            # patch +1，提交 + 打 tag + 只推 tag（默认）
#   bash scripts/bump-release.sh minor      # 次版本 +1
#   bash scripts/bump-release.sh major      # 主版本 +1
#   bash scripts/bump-release.sh --dry-run  # 只算、只打印，不动任何文件、不推
set -euo pipefail
cd "$(dirname "$0")/.."

PUB="app/pubspec.yaml"
JSON5="app/ohos/AppScope/app.json5"
BRANCH="${BRANCH:-main}"

LEVEL="patch"
DRY_RUN=0

say() { printf '\033[36m%s\033[0m\n' "$*"; }
die() { printf '\033[31m✗ %s\033[0m\n' "$*" >&2; exit 1; }
warn() { printf '\033[33m! %s\033[0m\n' "$*" >&2; }

for arg in "$@"; do
  case "$arg" in
    major|minor|patch) LEVEL="$arg" ;;
    --dry-run) DRY_RUN=1 ;;
    -h|--help) sed -n '2,42p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "不认识的参数：$arg（只接 major|minor|patch、--dry-run）" ;;
  esac
done

[ -f "$PUB" ] || die "找不到 $PUB（请在仓根跑，或让脚本自己在仓根）"

# ── 1. 现状 ────────────────────────────────────────────────────────────
CUR="$(grep -E '^version: ' "$PUB" | head -n1 | sed -E 's/^version: *//' | tr -d '\r')"
[ -n "$CUR" ] || die "$PUB 里没有 version: 行"
CUR_VER="${CUR%%+*}"
CUR_BUILD="${CUR##*+}"
[ "$CUR_BUILD" = "$CUR_VER" ] && CUR_BUILD=0   # 没有 +N 时 ${CUR##*+} 会等于原串
case "$CUR_VER" in
  [0-9]*.[0-9]*.[0-9]*) ;;
  *) die "pubspec 里的版本不是 X.Y.Z：$CUR_VER" ;;
esac

LAST_TAG="$(git tag --list 'v[0-9]*' --sort=-v:refname | head -n1 || true)"
LAST_VER="${LAST_TAG#v}"
[ -z "$LAST_TAG" ] && LAST_VER="0.0.0"

# 取两个 X.Y.Z 里大的那个。不用 `sort -V`：macOS 自带 sort 没 -V（BSD），
# Git Bash 有也是 GNU 才有 —— 这类「本机能跑、别人机器报错」的脚本最坑人。
max_ver() {
  awk -v a="$1" -v b="$2" 'BEGIN{
    split(a, A, "."); split(b, B, ".");
    for (i = 1; i <= 3; i++) {
      if (A[i] + 0 != B[i] + 0) { print (A[i] + 0 > B[i] + 0 ? a : b); exit }
    }
    print a
  }'
}

BASE="$(max_ver "$CUR_VER" "$LAST_VER")"

bump() { # $1=X.Y.Z $2=级别
  local M m p
  IFS=. read -r M m p <<<"$1"
  case "$2" in
    major) echo "$((M + 1)).0.0" ;;
    minor) echo "$M.$((m + 1)).0" ;;
    patch) echo "$M.$m.$((p + 1))" ;;
  esac
}

if git rev-parse -q --verify "refs/tags/v$BASE" >/dev/null; then
  NEW_VER="$(bump "$BASE" "$LEVEL")"
  NEW_BUILD=$((CUR_BUILD + 1))
  REASON="v$BASE 已存在，$LEVEL +1"
else
  NEW_VER="$BASE"
  NEW_BUILD="$CUR_BUILD"
  REASON="v$BASE 还没出现过，首个 tag 就用它"
fi
NEW_TAG="v$NEW_VER"
NEW_LINE="version: $NEW_VER+$NEW_BUILD"

say "当前：pubspec $CUR（$CUR_VER+$CUR_BUILD）｜最近 tag：${LAST_TAG:-无}"
say "基准：$BASE（$REASON）"
say "目标：$NEW_LINE ｜ tag $NEW_TAG ｜ 分支 $BRANCH"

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
  replace_line "$JSON5" '"versionName"' "    \"versionName\": \"$NEW_VER\","
  say "写入 $JSON5：versionCode $NEW_BUILD / versionName $NEW_VER"
else
  warn "没有 $JSON5，跳过鸿蒙侧版本号"
fi

# 自查：tag 将来要与 versionName 严格相等（release.yml 会核对，不等就红）
grep -q "version: $NEW_VER+$NEW_BUILD" "$PUB" || die "写回后 pubspec 不是 $NEW_VER+$NEW_BUILD"

# ── 4. 提交 + 打 tag ────────────────────────────────────────────────────
git add "$PUB"
[ -f "$JSON5" ] && git add "$JSON5"

# 没有变化就别造空提交。两种「没变化」走不同的路：
#   a) 版本号本来就已经是目标值、只是 tag 还没打（比如手工把 pubspec 改成了 2.0.0）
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
