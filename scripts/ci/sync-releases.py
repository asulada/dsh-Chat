#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""CI 专用（.github/workflows/mirror-sync.yml）：把 Gitee 上的 Release 回填到 GitHub。

设计（与 dsh-remote-bridge / dsh-companion 同制度，按本仓产物形态裁剪）：
- 源固定为 Gitee（Release 的权威来源）；AtomGit 只参与代码镜像，不承担 Release。
- 只搬发布产物与说明：`.apk` / `.hap` / `.app` / `.txt`(SHA256SUMS) / `.md`（发布说明）。
  `.zip` / `.tar.gz` 不搬 —— 那是 Gitee 给每个 tag 自动生成的源码包，GitHub 侧
  同 tag 同 commit 也会自动生成，搬过去是重复资产。
- 资产名**原样上传**（本仓资产名全 ASCII），唯一例外是 `.app`：GitHub Release
  资产的扩展名白名单不收 `.app`（实测 uploads.github.com 直接回
  `422 name has a file extension that is not allowed`），故只改名成 `.app.zip`
  上传，**字节不动**（`.app` 本身就是 zip 容器，不二次打包），并在 Release 正文
  里注明「改名不改内容」，SHA256SUMS.txt 里的校验值照旧对得上。
- 幂等：Release 已存在则只补缺的资产；同名资产跳过。可安全反复跑。
- 单个 Release/资产失败不中止全局，最后以退出码汇总。

环境变量：
  GH_TOKEN / GITHUB_TOKEN  必需（优先 GH_TOKEN）—— GitHub token，需 contents: write
  GITHUB_REPOSITORY        必需，owner/repo（Actions runner 自动注入）
  GITEE_REPO               可选，默认 westanke/dsh-Chat
  DRY_RUN=1                只打印不写
"""
import json
import os
import sys
import tempfile
import urllib.parse
import urllib.request

GITEE_REPO = os.environ.get("GITEE_REPO", "westanke/dsh-Chat")
# 只搬「用户要下载的产物」与校验/说明文件；源码包（.zip/.tar.gz）交给 GitHub 自动生成
ALLOWED_SUFFIX = (".apk", ".hap", ".app", ".txt", ".md")
MAX_ASSET_BYTES = 2 * 1024 * 1024 * 1024  # GitHub 单文件上限 2 GiB

TOKEN = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN", "")
REPO = os.environ.get("GITHUB_REPOSITORY", "")
DRY_RUN = os.environ.get("DRY_RUN") == "1"

if not TOKEN or not REPO:
    sys.exit("需要 GITHUB_TOKEN 与 GITHUB_REPOSITORY")


def http(method, url, body=None, headers=None, raw=False):
    req = urllib.request.Request(url, method=method)
    req.add_header("Authorization", "token " + TOKEN)
    req.add_header("Accept", "application/vnd.github+json")
    req.add_header("User-Agent", "dsh-mirror-sync")
    data = None
    if body is not None:
        if raw:
            data = body
        else:
            data = json.dumps(body).encode("utf-8")
            req.add_header("Content-Type", "application/json")
    if headers:
        for k, v in headers.items():
            req.add_header(k, v)
    if data is not None:
        req.data = data
    with urllib.request.urlopen(req, timeout=120) as resp:
        raw_resp = resp.read()
    if raw:
        return raw_resp
    return json.loads(raw_resp.decode("utf-8")) if raw_resp else {}


def gitee_releases():
    out, page = [], 1
    while True:
        url = ("https://gitee.com/api/v5/repos/%s/releases?per_page=100&page=%d"
               % (GITEE_REPO, page))
        with urllib.request.urlopen(url, timeout=60) as resp:
            batch = json.loads(resp.read().decode("utf-8"))
        if not batch:
            break
        out.extend(batch)
        page += 1
    return out


def gh_release_by_tag(tag):
    url = "https://api.github.com/repos/%s/releases/tags/%s" % (
        REPO, urllib.parse.quote(tag, safe=""))
    try:
        return http("GET", url)
    except urllib.error.HTTPError as e:
        if e.code == 404:
            return None
        raise


def wanted_assets(release):
    """(资产名, 下载地址) —— 只取白名单后缀，且拒绝非 ASCII 名。

    GitHub uploads 会吃掉非 ASCII 字符（实测百分号编码被整段丢弃、raw UTF-8 报 400），
    本仓产物名全 ASCII，遇到非 ASCII 直接跳过并告警，而不是传上去变成残名。
    """
    result = []
    for a in release.get("assets", []):
        name = a.get("name", "")
        url = a.get("browser_download_url", "")
        if not url or not name.lower().endswith(ALLOWED_SUFFIX):
            continue
        if not name.isascii():
            print("    ::warning::资产名非 ASCII，跳过：%s" % name)
            continue
        result.append((name, url))
    return result


def ascii_asset_name(name):
    """Gitee 资产名 → GitHub 资产名。

    唯一改写：`.app` 收尾改成 `.app.zip`。GitHub Release 的资产扩展名白名单把
    `.app` 判为不允许（实测 422 validation failed, field name），只改名不改字节
    —— `.app` 本身就是 zip 容器。
    """
    if name.lower().endswith(".app"):
        return name + ".zip"
    return name


def download(url):
    """下载资产，失败重试 3 次（大文件走 Gitee CDN 偶发 IncompleteRead）。"""
    last = None
    for attempt in range(1, 4):
        try:
            with urllib.request.urlopen(url, timeout=300) as dl:
                return dl.read()
        except Exception as e:
            last = e
            print("      ! 下载失败（第 %d 次）：%r" % (attempt, e))
    raise last


def app_rename_note(rel):
    """正文补一句 .app 改名说明（仅当本 Release 带 .app 资产）。"""
    if not any(n.lower().endswith(".app") for n, _ in wanted_assets(rel)):
        return ""
    return ("\n\n> GitHub 侧资产扩展名白名单不收 `.app`，故把上架包原名加 `.zip` 后缀上传"
            "（仅改名，字节未动）。`SHA256SUMS.txt` 里的哈希是对未改名文件的，"
            "下载后把名字还原即可直接校验。")


def main():
    failures = 0
    releases = gitee_releases()
    print("Gitee 共 %d 个 Release（源 %s）" % (len(releases), GITEE_REPO))

    with tempfile.TemporaryDirectory(prefix="gitee-asset-") as tmp:
        for rel in releases:
            tag = rel["tag_name"]
            name = rel.get("name") or tag
            body = rel.get("body") or ""
            body_gh = body + app_rename_note(rel)
            prerelease = bool(rel.get("prerelease"))
            try:
                gh = gh_release_by_tag(tag)
                if gh is None:
                    print("＋ 创建 Release %s" % tag)
                    if not DRY_RUN:
                        gh = http("POST",
                                  "https://api.github.com/repos/%s/releases" % REPO,
                                  {"tag_name": tag, "name": name, "body": body_gh,
                                   "draft": False, "prerelease": prerelease})
                    else:
                        gh = {"id": 0, "assets": []}
                else:
                    print("＝ Release %s 已存在（id=%s）" % (tag, gh["id"]))

                existing = {a["name"] for a in gh.get("assets", [])}
                for asset_name, dl_url in wanted_assets(rel):
                    gh_name = ascii_asset_name(asset_name)
                    if gh_name in existing:
                        print("    · 资产已存在：%s" % gh_name)
                        continue
                    print("    ↓ 下载：%s" % asset_name)
                    blob = download(dl_url)
                    if len(blob) > MAX_ASSET_BYTES:
                        print("    ::warning::超过 2GiB，跳过：%s" % asset_name)
                        continue
                    if not DRY_RUN:
                        dest = os.path.join(tmp, gh_name)
                        with open(dest, "wb") as f:
                            f.write(blob)
                        with open(dest, "rb") as f:
                            payload = f.read()
                        up = ("https://uploads.github.com/repos/%s/releases/%s/assets?name=%s"
                              % (REPO, gh["id"], urllib.parse.quote(gh_name)))
                        http("POST", up, body=payload, raw=True,
                             headers={"Content-Type": "application/octet-stream"})
                    print("    ↑ 已上传：%s（%d 字节）" % (gh_name, len(blob)))
            except Exception as e:  # 单个失败不拖垮其余
                failures += 1
                print("::error::%s 同步失败：%r" % (tag, e))
                continue
            # 正文自愈：老 Release 的正文是本脚本早期版本写的，缺 .app 改名说明则补上
            if (not DRY_RUN and app_rename_note(rel)
                    and ".app.zip" not in (gh.get("body") or "")):
                try:
                    http("PATCH",
                         "https://api.github.com/repos/%s/releases/%s" % (REPO, gh["id"]),
                         {"body": body_gh})
                    print("    ✎ 已补正文改名说明")
                except Exception as e:
                    failures += 1
                    print("::error::%s 补正文失败：%r" % (tag, e))

    if failures:
        sys.exit("有 %d 个 Release 同步失败" % failures)
    print("✅ Release 回填完成（DRY_RUN=%s）" % DRY_RUN)


if __name__ == "__main__":
    main()
