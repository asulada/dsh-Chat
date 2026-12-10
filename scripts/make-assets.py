#!/usr/bin/env python3
"""生成 README 介绍图与 16:9 宣传合成图。

用法（原始真机截图 1080x2400）：
    python3 scripts/make-assets.py shot-chat.png shot-sessions.png shot-settings.png

产出：
    assets/screenshots/{chat,sessions,settings}.png   540x1200（README 三宫格）
    assets/promo-16x9.png / assets/promo-16x9.en.png  1600x900 合成图
"""
from __future__ import annotations

import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
SHOTS = ROOT / "assets/screenshots"
ASSETS = ROOT / "assets"
VERSION = "1.0.50"

BG = (243, 237, 224)
INK = (26, 26, 24)
MUTED = (96, 92, 84)
ACCENT = (180, 69, 31)
PHONE_W = 278
BEZEL = 7
GAP = 22

SERIF = "/usr/share/fonts/opentype/source-han-cjk/SourceHanSerifSC-Medium.otf"
SANS = "/usr/share/fonts/opentype/source-han-cjk/SourceHanSansSC-Medium.otf"
SANS_BOLD = "/usr/share/fonts/opentype/source-han-cjk/SourceHanSansSC-Medium.otf"
MONO = "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf"


def font(path: str, size: int) -> ImageFont.FreeTypeFont:
    return ImageFont.truetype(path, size)


def rounded(d, box, radius, fill):
    """Pillow 5.x 没有 rounded_rectangle：矩形 + 四角圆拼出圆角矩形。"""
    x0, y0, x1, y1 = box
    r = radius
    d.rectangle((x0 + r, y0, x1 - r, y1), fill=fill)
    d.rectangle((x0, y0 + r, x1, y1 - r), fill=fill)
    d.ellipse((x0, y0, x0 + 2 * r, y0 + 2 * r), fill=fill)
    d.ellipse((x1 - 2 * r, y0, x1, y0 + 2 * r), fill=fill)
    d.ellipse((x0, y1 - 2 * r, x0 + 2 * r, y1), fill=fill)
    d.ellipse((x1 - 2 * r, y1 - 2 * r, x1, y1), fill=fill)


def phone(shot: Image.Image) -> Image.Image:
    h = round(PHONE_W * shot.height / shot.width)
    frame = Image.new("RGBA", (PHONE_W, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(frame)
    rounded(d, (0, 0, PHONE_W - 1, h - 1), 26, (255, 255, 255, 255))
    inner = shot.resize((PHONE_W - 2 * BEZEL, h - 2 * BEZEL), Image.LANCZOS)
    mask = Image.new("L", inner.size, 0)
    rounded(ImageDraw.Draw(mask), (0, 0, inner.width - 1, inner.height - 1), 20, 255)
    frame.paste(inner, (BEZEL, BEZEL), mask)
    return frame


def shadowed(frame: Image.Image) -> Image.Image:
    pad = 26
    canvas = Image.new("RGBA", (frame.width + 2 * pad, frame.height + 2 * pad), (0, 0, 0, 0))
    alpha = Image.new("L", canvas.size, 0)
    a = ImageDraw.Draw(alpha)
    rounded(a, (pad, pad + 8, pad + frame.width, pad + frame.height + 8), 30, 70)
    alpha = alpha.filter(ImageFilter.GaussianBlur(14))
    canvas.paste(Image.new("RGBA", canvas.size, (60, 45, 30, 255)), (0, 0), alpha)
    canvas.alpha_composite(frame, (pad, pad))
    return canvas


def render(lang: str, shots: list[Image.Image], out: Path):
    im = Image.new("RGB", (1600, 900), BG)
    d = ImageDraw.Draw(im)
    L = 100

    top = ("DSH-CHAT    ·    SELF-HOSTED    ·    v" + VERSION
           if lang == "en" else
           "DSH-CHAT  ·  自托管  ·  v" + VERSION)
    top_font = font(MONO, 21) if lang == "en" else font(SANS, 21)
    d.text((L, 92), top, font=top_font, fill=ACCENT)
    d.rectangle((L, 172, L + 52, 178), fill=ACCENT)

    if lang == "en":
        title_f, sub_f, body_f = font(SERIF, 62), font(SANS_BOLD, 25), font(SANS, 23)
        title = ["Your agent.", "Your machine."]
        sub = "Native chat for Android · iOS · HarmonyOS"
        body = ["Point it at your own DSH Bridge — LAN,",
                "Cloudflare tunnel or IPv6, no relay.",
                "Chats, tool calls and sessions stay home."]
        meta = ["Markdown · Tools · Schedules · Voice · Probing",
                "AGPL-3.0 · Self-hosted · No relay"]
        labels = ["01  Chat", "02  Sessions", "03  Settings"]
    else:
        title_f, sub_f, body_f = font(SERIF, 52), font(SANS_BOLD, 24), font(SANS, 22)
        title = ["一套代码，三端可用", "对话留在自己机器上"]
        sub = "Android · iOS · HarmonyOS 原生聊天"
        body = ["连上你自己的 DSH Bridge——局域网、",
                "Cloudflare 隧道或 IPv6 直连。",
                "对话、工具调用与会话都留在本机。"]
        meta = ["Markdown · 工具调用 · 定时任务 · 语音 · 多地址探活",
                "AGPL-3.0 · 无中间服务器 · 不需要账号"]
        labels = ["01  会话", "02  会话抽屉", "03  设置"]

    y = 205
    for line in title:
        d.text((L, y), line, font=title_f, fill=INK)
        y += round(title_f.size * 1.26)
    # 副标题自动缩到左侧栏宽度以内，避免压到手机。
    while sub_f.size > 18 and d.textsize(sub, font=sub_f)[0] > 470:
        sub_f = font(sub_f.path if hasattr(sub_f, "path") else SANS_BOLD, sub_f.size - 1)
    d.text((L, 402), sub, font=sub_f, fill=INK)
    y = 466
    for line in body:
        d.text((L, y), line, font=body_f, fill=MUTED)
        y += round(body_f.size * 1.55)

    d.rectangle((L, 792, 578, 794), fill=(190, 180, 162))
    d.text((L, 818), meta[0], font=font(SANS, 19), fill=MUTED)
    d.text((L, 852), meta[1], font=font(SANS, 19), fill=ACCENT)

    x = 622
    for shot, label in zip(shots, labels):
        frame = shadowed(phone(shot))
        im.paste(frame, (x - 26, 168 - 26), frame)
        tw = d.textsize(label, font=font(SANS, 21))[0]
        d.text((x + (PHONE_W - tw) / 2, 806), label, font=font(SANS, 21), fill=MUTED)
        x += PHONE_W + GAP

    out.parent.mkdir(parents=True, exist_ok=True)
    im.save(out, optimize=True)
    print(f"  {out.relative_to(ROOT)}  {im.width}x{im.height}")


def main():
    if len(sys.argv) != 4:
        sys.exit("用法: make-assets.py chat.png sessions.png settings.png")
    raw = [Image.open(p).convert("RGB") for p in sys.argv[1:]]
    SHOTS.mkdir(parents=True, exist_ok=True)
    names = ("chat", "sessions", "settings")
    shots = []
    for name, im in zip(names, raw):
        im = im.resize((540, 1200), Image.LANCZOS)
        path = SHOTS / f"{name}.png"
        im.save(path, optimize=True)
        print(f"  {path.relative_to(ROOT)}  540x1200")
        shots.append(im)
    render("zh", shots, ASSETS / "promo-16x9.png")
    render("en", shots, ASSETS / "promo-16x9.en.png")


if __name__ == "__main__":
    main()
