#!/usr/bin/env python3
"""Generate the WristAI app icon (chat-first) and every slot iOS/watchOS needs.

The artwork is a blue→indigo gradient with a white speech bubble, three text
lines, and a small mic badge — "typed conversation first, voice optional".
Run from the repo root: python3 scripts/make_icons.py
"""
from __future__ import annotations

import json
import pathlib

from PIL import Image, ImageDraw

ROOT = pathlib.Path(__file__).resolve().parent.parent
SIZE = 1024

# iOS slots: (idiom, size_pt, scale, pixels)
IOS_SLOTS = [
    ("iphone", "20x20", "2x", 40),
    ("iphone", "20x20", "3x", 60),
    ("iphone", "29x29", "2x", 58),
    ("iphone", "29x29", "3x", 87),
    ("iphone", "40x40", "2x", 80),
    ("iphone", "40x40", "3x", 120),
    ("iphone", "60x60", "2x", 120),
    ("iphone", "60x60", "3x", 180),
    ("ipad", "20x20", "1x", 20),
    ("ipad", "20x20", "2x", 40),
    ("ipad", "29x29", "1x", 29),
    ("ipad", "29x29", "2x", 58),
    ("ipad", "40x40", "1x", 40),
    ("ipad", "40x40", "2x", 80),
    ("ipad", "76x76", "1x", 76),
    ("ipad", "76x76", "2x", 152),
    ("ipad", "83.5x83.5", "2x", 167),
    ("ios-marketing", "1024x1024", "1x", 1024),
]

# watchOS slots
WATCH_SLOTS = [
    ("watch", "24x24", "2x", 48),
    ("watch", "27.5x27.5", "2x", 55),
    ("watch", "29x29", "2x", 58),
    ("watch", "29x29", "3x", 87),
    ("watch", "33x33", "2x", 66),
    ("watch", "40x40", "2x", 80),
    ("watch", "44x44", "2x", 88),
    ("watch", "46x46", "2x", 92),
    ("watch", "50x50", "2x", 100),
    ("watch", "51x51", "2x", 102),
    ("watch", "86x86", "2x", 172),
    ("watch", "98x98", "2x", 196),
    ("watch", "108x108", "2x", 216),
    ("watch", "117x117", "2x", 234),
    ("watch-marketing", "1024x1024", "1x", 1024),
]


def gradient(size: int) -> Image.Image:
    img = Image.new("RGB", (size, size))
    px = img.load()
    top = (47, 107, 255)      # #2F6BFF
    bottom = (108, 59, 255)   # #6C3BFF
    for y in range(size):
        t = y / (size - 1)
        # add a slight diagonal tint so the flat gradient reads less dull
        r = int(top[0] + (bottom[0] - top[0]) * t)
        g = int(top[1] + (bottom[1] - top[1]) * t)
        b = int(top[2] + (bottom[2] - top[2]) * t)
        for x in range(size):
            d = int((x / (size - 1)) * 14)
            px[x, y] = (min(255, r + d), min(255, g + d // 2), min(255, b))
    return img


def draw_icon(size: int = SIZE) -> Image.Image:
    img = gradient(size).convert("RGBA")
    d = ImageDraw.Draw(img)
    s = size / 1024  # scale factor for every coordinate below

    def r(*v: float) -> list[float]:
        return [x * s for x in v]

    # speech bubble
    bx0, by0, bx1, by1 = 176, 214, 848, 690
    radius = 96
    d.rounded_rectangle(r(bx0, by0, bx1, by1), radius=radius * s, fill=(255, 255, 255, 255))
    # bubble tail (bottom-left)
    d.polygon([tuple(r(300, 660)), tuple(r(300, 800)), tuple(r(430, 668))], fill=(255, 255, 255, 255))

    # three "text" lines inside the bubble
    line_color = (47, 107, 255, 255)
    widths = [430, 360, 250]
    y = 320
    for w in widths:
        d.rounded_rectangle(r(280, y, 280 + w, y + 62), radius=31 * s, fill=line_color)
        y += 104

    # mic badge, bottom-right of the bubble: white circle + blue mic
    cx, cy, cr = 800, 700, 132
    d.ellipse(r(cx - cr, cy - cr, cx + cr, cy + cr), fill=(255, 255, 255, 255))
    # capsule
    d.rounded_rectangle(r(cx - 30, cy - 62, cx + 30, cy + 22), radius=30 * s, fill=(47, 107, 255, 255))
    # stand: arc + stem + base
    d.arc(r(cx - 62, cy - 40, cx + 62, cy + 66), start=20, end=160, fill=(47, 107, 255, 255), width=int(14 * s))
    d.rounded_rectangle(r(cx - 7, cy + 52, cx + 7, cy + 92), radius=7 * s, fill=(47, 107, 255, 255))
    d.rounded_rectangle(r(cx - 44, cy + 88, cx + 44, cy + 106), radius=9 * s, fill=(47, 107, 255, 255))
    return img


def write_set(folder: pathlib.Path, slots: list[tuple[str, str, str, int]], master: Image.Image) -> None:
    folder.mkdir(parents=True, exist_ok=True)
    for old in folder.glob("*.png"):
        old.unlink()
    images = []
    seen: dict[int, str] = {}
    for idiom, size_pt, scale, pixels in slots:
        name = f"Icon-{pixels}.png"
        if pixels not in seen:
            master.resize((pixels, pixels), Image.LANCZOS).save(folder / name)
            seen[pixels] = name
        images.append({"filename": name, "idiom": idiom, "scale": scale, "size": size_pt})
    (folder / "Contents.json").write_text(
        json.dumps({"images": images, "info": {"author": "xcode", "version": 1}}, indent=2) + "\n",
        encoding="utf-8",
    )
    print(f"{folder}: {len(images)} 个槽位 / {len(seen)} 个文件")


def main() -> None:
    master = draw_icon()
    master.save(ROOT / "scripts" / "icon-preview.png")
    write_set(ROOT / "iOS/Resources/Assets.xcassets/AppIcon.appiconset", IOS_SLOTS, master)
    write_set(ROOT / "WatchOS/Resources/Assets.xcassets/AppIcon.appiconset", WATCH_SLOTS, master)
    print("预览图：scripts/icon-preview.png")


if __name__ == "__main__":
    main()
