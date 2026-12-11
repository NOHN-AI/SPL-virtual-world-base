"""把角色精灵表切成 4 帧行走序列，并做统一描边处理。"""
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

RAW = Path(sys.argv[1])
OUT = Path(sys.argv[2])
PREFIX = sys.argv[3] if len(sys.argv) > 3 else "player_walk"
TARGET_H = 704          # 显示尺寸 352 的 2 倍
OUTLINE = (26, 22, 30)
PAD = 12


def white_to_alpha(im: Image.Image) -> Image.Image:
    """从四角和底边泛洪，只抠掉与画面边缘连通的白底，保住法袍内部的白色。"""
    rgba = im.convert("RGBA")
    w, h = rgba.size
    mask = Image.new("L", (w, h), 0)
    probe = rgba.convert("L").point(lambda v: 255 if v > 238 else 0)
    ImageDraw.floodfill(probe, (0, 0), 128, thresh=18)
    ImageDraw.floodfill(probe, (w - 1, 0), 128, thresh=18)
    ImageDraw.floodfill(probe, (0, h - 1), 128, thresh=18)
    ImageDraw.floodfill(probe, (w - 1, h - 1), 128, thresh=18)
    arr = np.array(probe)
    mask_arr = np.where(arr == 128, 0, 255).astype(np.uint8)

    # 边缘羽化一点，避免锯齿
    alpha = Image.fromarray(mask_arr, "L").filter(ImageFilter.MinFilter(3))
    out = rgba.copy()
    out.putalpha(alpha)
    return out


def split_columns(im: Image.Image, count: int):
    a = np.array(im.getchannel("A"))
    cols = (a > 20).sum(axis=0)
    occupied = cols > 2
    spans, start = [], None
    for x, on in enumerate(occupied):
        if on and start is None:
            start = x
        elif not on and start is not None:
            if x - start > 40:
                spans.append((start, x))
            start = None
    if start is not None:
        spans.append((start, len(occupied)))
    # 两个姿势贴得很近时，中间会被极淡的抗锯齿像素连成一段：
    # 段数不足就把最宽的段在「列覆盖率最低处」劈开，而不是直接报错退出。
    while len(spans) < count:
        spans.sort(key=lambda s: s[1] - s[0], reverse=True)
        merged = spans[0]
        lo = merged[0] + int((merged[1] - merged[0]) * 0.28)
        hi = merged[0] + int((merged[1] - merged[0]) * 0.72)
        if hi - lo < 8:
            break
        cut = lo + int(np.argmin(cols[lo:hi]))
        spans = spans[1:] + [(merged[0], cut), (cut, merged[1])]
    spans.sort(key=lambda s: s[1] - s[0], reverse=True)
    spans = sorted(spans[:count])
    return spans


def stylize(frame: Image.Image, canvas_w: int) -> Image.Image:
    bbox = frame.getbbox()
    if bbox:
        frame = frame.crop(bbox)
    w, h = frame.size
    scale = TARGET_H / h
    nw = max(1, int(round(w * scale)))
    frame = frame.resize((nw, TARGET_H), Image.LANCZOS)

    # 清掉几乎透明的边角，避免线性过滤时泛白
    a = np.array(frame.getchannel("A"))
    a[a < 38] = 0
    frame.putalpha(Image.fromarray(a, "L"))

    rgb = frame.convert("RGB").filter(ImageFilter.UnsharpMask(radius=1.2, percent=110, threshold=2))
    frame = Image.merge("RGBA", (*rgb.split(), frame.getchannel("A")))

    # 以“上半身重心”为水平锚点，统一定位到画布中心。
    # 用脚点会因跨步前后摆动达 60px，播放时整张图左右抖。
    top = max(1, int(TARGET_H * 0.30))
    head_a = np.array(frame.getchannel("A"))[:top]
    ys, xs = np.nonzero(head_a > 20)
    anchor_x = float(xs.mean()) if len(xs) else nw * 0.5

    canvas = Image.new("RGBA", (canvas_w, TARGET_H + PAD * 2), (0, 0, 0, 0))
    paste_x = int(round(canvas_w * 0.5 - anchor_x))
    canvas.paste(frame, (paste_x, PAD), frame)
    return canvas


def outline(canvas: Image.Image) -> Image.Image:
    alpha = canvas.getchannel("A")
    grown = alpha.filter(ImageFilter.MaxFilter(5))
    edge = Image.new("RGBA", canvas.size, OUTLINE + (0,))
    edge.putalpha(grown)
    return Image.alpha_composite(edge, canvas)


def main() -> None:
    sheet = Image.open(RAW)
    clean = white_to_alpha(sheet)
    spans = split_columns(clean, 4)
    if len(spans) != 4:
        raise SystemExit(f"期望 4 段，实际 {len(spans)}: {spans}")
    OUT.mkdir(parents=True, exist_ok=True)
    cells = []
    for i, (x0, x1) in enumerate(spans, start=1):
        cell = clean.crop((max(0, x0 - 2), 0, min(clean.width, x1 + 2), clean.height))
        bbox = cell.getbbox()
        if bbox:
            cell = cell.crop(bbox)
        scale = TARGET_H / cell.height
        cells.append((cell, max(1, int(round(cell.width * scale)))))

    canvas_w = max(c[1] for c in cells) + PAD * 2
    for i, (cell, _) in enumerate(cells, start=1):
        out = outline(stylize(cell, canvas_w))
        path = OUT / f"{PREFIX}_{i}.png"
        out.save(path)
        print(f"{path.name} {out.size}")


if __name__ == "__main__":
    main()
