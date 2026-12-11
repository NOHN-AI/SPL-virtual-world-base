"""把金色头发换成蓝 / 银，立绘和行走帧共用一套规则。

用法：python recolor_hair.py <源 png> <目标 png> <blue|silver>

判定：HSV 色相落在金色窗口 [0.100, 0.160]、饱和度 > 0.38、明度 > 0.45，
且位于画面上部 30%（人物头部高度），再向外膨胀 2px 做成软边，
避免发梢和黄边留下原色。
"""
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageFilter

SRC = Path(sys.argv[1])
DST = Path(sys.argv[2])
COLOR = sys.argv[3] if len(sys.argv) > 3 else "blue"

PRESET = {
    # 目标色相, 饱和度系数, 明度系数, 饱和度上限
    "blue": (0.600, 1.30, 0.98, 0.78),
    "silver": (0.600, 0.10, 1.06, 0.20),
}


def to_hsv(rgb: np.ndarray):
    r, g, b = rgb[..., 0], rgb[..., 1], rgb[..., 2]
    mx = rgb.max(2)
    mn = rgb.min(2)
    d = mx - mn
    h = np.zeros_like(mx)
    m = d > 1e-6
    i = (mx == r) & m
    h[i] = ((g[i] - b[i]) / d[i]) % 6
    i = (mx == g) & m
    h[i] = ((b[i] - r[i]) / d[i]) + 2
    i = (mx == b) & m
    h[i] = ((r[i] - g[i]) / d[i]) + 4
    s = np.where(mx > 0, d / np.maximum(mx, 1e-6), 0)
    return h / 6.0, s, mx


def from_hsv(h, s, v):
    i = np.floor(h * 6.0).astype(np.int32) % 6
    f = h * 6.0 - np.floor(h * 6.0)
    p = v * (1 - s)
    q = v * (1 - f * s)
    t = v * (1 - (1 - f) * s)
    r = np.select([i == 0, i == 1, i == 2, i == 3, i == 4, i == 5], [v, q, p, p, t, v])
    g = np.select([i == 0, i == 1, i == 2, i == 3, i == 4, i == 5], [t, v, v, q, p, p])
    b = np.select([i == 0, i == 1, i == 2, i == 3, i == 4, i == 5], [p, p, t, v, v, q])
    return np.stack([r, g, b], axis=-1)


def main() -> None:
    im = Image.open(SRC).convert("RGBA")
    arr = np.array(im)
    rgb = arr[..., :3].astype(np.float32) / 255.0
    alpha = arr[..., 3]
    h, s, v = to_hsv(rgb)

    mask = (h > 0.100) & (h < 0.160) & (s > 0.38) & (v > 0.45) & (alpha > 128)
    mask[int(arr.shape[0] * 0.30):, :] = False

    # 膨胀 + 羽化，避免发梢残留金黄色
    m = Image.fromarray((mask * 255).astype(np.uint8), "L")
    m = m.filter(ImageFilter.MaxFilter(5)).filter(ImageFilter.GaussianBlur(1.0))
    w = (np.array(m).astype(np.float32) / 255.0)[..., None]

    th, ks, kv, slim = PRESET[COLOR]
    h2 = np.full_like(h, th)
    s2 = np.clip(s * ks, 0.0, slim)
    v2 = np.clip(v * kv, 0.0, 1.0)
    new_rgb = from_hsv(h2, s2, v2)

    out_rgb = rgb * (1 - w) + new_rgb * w
    out = np.concatenate([np.clip(out_rgb * 255.0, 0, 255), alpha[..., None]], axis=-1).astype(np.uint8)
    DST.parent.mkdir(parents=True, exist_ok=True)
    Image.fromarray(out).save(DST)
    print(f"{DST.name} <- {SRC.name} [{COLOR}] px={int(mask.sum())}")


if __name__ == "__main__":
    main()
