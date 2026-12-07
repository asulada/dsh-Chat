#!/usr/bin/env python3
"""生成 DSH Chat 品牌标记相关位图（启动闪屏标记、应用图标）。

标记几何的唯一来源是 ``mark_mask()``；Flutter 侧 ``app/lib/ui/brand_mark.dart``
用同样的归一化坐标重绘（改比例时两边一起改）。用法：

    python3 scripts/brand-icons.py [--preview]
"""
from __future__ import annotations

import argparse
import json
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / "app"
RES = APP / "android/app/src/main/res"
IOS = APP / "ios/Runner/Assets.xcassets/AppIcon.appiconset"
OHOS = APP / "ohos/entry/src/main/resources/base/media/icon.png"

TEAL = "#12B8A6"
INK = "#0B1220"
WHITE = "#FFFFFF"

S = 4  # 超采样倍数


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


def mark_mask(size: int) -> Image.Image:
    """品牌标记的 alpha 蒙版：对话气泡（尾巴在左下）+ 镂空闪电。"""
    w = h = size * S
    mask = Image.new("L", (w, h), 0)
    d = ImageDraw.Draw(mask)
    # 归一化坐标：气泡 0.07..0.93 / 0.05..0.75，左下尾巴到 0.99。
    rounded(
        d,
        (0.07 * w, 0.05 * h, 0.93 * w, 0.75 * h),
        0.24 * w,
        255,
    )
    d.polygon(
        [
            (0.25 * w, 0.67 * h),
            (0.19 * w, 0.94 * h),
            (0.50 * w, 0.71 * h),
        ],
        fill=255,
    )
    # 闪电负形。
    d.polygon(
        [
            (0.56 * w, 0.16 * h),
            (0.33 * w, 0.50 * h),
            (0.47 * w, 0.50 * h),
            (0.41 * w, 0.69 * h),
            (0.65 * w, 0.34 * h),
            (0.51 * w, 0.34 * h),
        ],
        fill=0,
    )
    return mask.resize((size, size), Image.LANCZOS)


def colored(size: int, color: str) -> Image.Image:
    """纯色标记（透明底）。"""
    im = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    im.putalpha(mark_mask(size))
    solid = Image.new("RGBA", (size, size), color)
    im = Image.composite(solid, Image.new("RGBA", (size, size), (0, 0, 0, 0)),
                         im.getchannel("A"))
    return im


def icon(size: int, bg: str = TEAL, fg: str = WHITE, inset: float = 0.18,
         corner: float = 0.0) -> Image.Image:
    """方形应用图标：纯色底 + 居中标记；corner>0 时给底图倒圆角（遗留图标）。"""
    im = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    box = (0, 0, size - 1, size - 1)
    rad = int(corner * size)
    if rad:
        rounded(d, box, rad, bg)
    else:
        d.rectangle(box, fill=bg)
    inner = int(size * (1 - 2 * inset))
    m = colored(inner, fg)
    off = (size - inner) // 2
    im.alpha_composite(m, (off, off))
    return im


def splash_logo(size: int, color: str = WHITE) -> Image.Image:
    """启动闪屏标记：宽:高 = 160:122，标记等比居中。"""
    h = int(size * 122 / 160)
    im = Image.new("RGBA", (size, h), (0, 0, 0, 0))
    side = min(size, h)
    m = colored(side, color)
    im.alpha_composite(m, ((size - side) // 2, (h - side) // 2))
    return im


def save(im: Image.Image, path: Path):
    path.parent.mkdir(parents=True, exist_ok=True)
    im.save(path, optimize=True)
    print(f"  {path.relative_to(ROOT)}  {im.width}x{im.height}")


def android_splash():
    for dens, px in {"mdpi": 160, "hdpi": 240, "xhdpi": 320,
                     "xxhdpi": 480, "xxxhdpi": 640}.items():
        save(splash_logo(px, TEAL), RES / f"drawable-{dens}/splash_logo.png")


def android_icons():
    # 遗留图标（mdpi 48dp 起）与自适应图标前景（108dp 画布）。
    for dens, px in {"mdpi": 48, "hdpi": 72, "xhdpi": 96,
                     "xxhdpi": 144, "xxxhdpi": 192}.items():
        save(icon(px, TEAL, WHITE, inset=0.20, corner=0.22),
             RES / f"mipmap-{dens}/ic_launcher.png")
    for dens, px in {"mdpi": 108, "hdpi": 162, "xhdpi": 216,
                     "xxhdpi": 324, "xxxhdpi": 432}.items():
        # 自适应前景：满画布透明底 + 标记居中占 62%（108dp 的安全区）。
        im = Image.new("RGBA", (px, px), (0, 0, 0, 0))
        side = int(px * 0.62)
        im.alpha_composite(colored(side, WHITE), ((px - side) // 2, (px - side) // 2))
        save(im, RES / f"mipmap-{dens}/ic_launcher_foreground.png")


def android_adaptive():
    ANY = RES / "mipmap-anydpi-v26"
    xml = """<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background"/>
    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>
    <monochrome android:drawable="@mipmap/ic_launcher_foreground"/>
</adaptive-icon>
"""
    for name in ("ic_launcher.xml", "ic_launcher_round.xml"):
        p = ANY / name
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(xml, encoding="utf-8")
        print(f"  {p.relative_to(ROOT)}")


def ios_icons():
    contents = json.loads((IOS / "Contents.json").read_text(encoding="utf-8"))
    for entry in contents["images"]:
        if "filename" not in entry:
            continue
        size = float(entry["size"].split("x")[0])
        scale = int(entry["scale"].rstrip("x"))
        px = int(round(size * scale))
        # App Store 校验拒收带 alpha 的图标：存 RGB。
        path = IOS / entry["filename"]
        path.parent.mkdir(parents=True, exist_ok=True)
        icon(px, TEAL, WHITE, inset=0.18).convert("RGB").save(path, optimize=True)
        print(f"  {path.relative_to(ROOT)}  {px}x{px}")


def ios_launch():
    """iOS 启动图：LaunchScreen.storyboard 用墨色底 + 居中标记。"""
    launch = APP / "ios/Runner/Assets.xcassets/LaunchImage.imageset"
    for scale, px in (("", 120), ("@2x", 240), ("@3x", 360)):
        save(splash_logo(px, TEAL), launch / f"LaunchImage{scale}.png")


def ohos_icon():
    save(icon(1024, TEAL, WHITE, inset=0.18), OHOS)
    # 鸿蒙启动窗口图标：透明底，落在 startWindowBackground 的墨色上。
    save(colored(512, TEAL), OHOS.parent / "start_icon.png")


def preview():
    out = APP / "build/screens"
    out.mkdir(parents=True, exist_ok=True)
    for name, bg, fg in (
        ("mark-light", WHITE, TEAL),
        ("mark-dark", INK, WHITE),
        ("mark-ink", INK, TEAL),
        ("icon-teal", TEAL, WHITE),
    ):
        im = Image.new("RGBA", (800, 400), bg)
        im.alpha_composite(colored(320, fg), (240, 40))
        save(im, out / f"{name}.png")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--preview", action="store_true")
    args = ap.parse_args()
    if args.preview:
        preview()
        return
    print("splash:")
    android_splash()
    print("android icons:")
    android_icons()
    android_adaptive()
    print("ios icons:")
    ios_icons()
    print("ios launch:")
    ios_launch()
    print("ohos icons:")
    ohos_icon()


if __name__ == "__main__":
    main()
