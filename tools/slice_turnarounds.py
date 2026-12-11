#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""把三视图设定图切成前/侧/背单图。

不按"宽度三等分"切：实测模型画的三个人像间距不均，三等分会切进身体。
这里按背景色差做列投影，找连续的非背景列段，取最长的三段（按 x 排序），
再各自收掉上下空白，输出 <短名>_front/_side/_back.png。

用法：
  python tools/slice_turnarounds.py                    # 切 turnaround 下所有 *_sheet.png
  python tools/slice_turnarounds.py --only guard smith
"""
import argparse
import glob
import os
import sys

import numpy as np
from PIL import Image


def segments(mask_cols, min_width=60, gap=8):
    """把「该列有没有内容」的布尔序列合并成 (start, end) 段"""
    segs = []
    start = None
    blank = 0
    for i, has in enumerate(mask_cols):
        if has:
            if start is None:
                start = i
            blank = 0
        elif start is not None:
            blank += 1
            if blank > gap:
                if i - blank - start >= min_width:
                    segs.append((start, i - blank))
                start = None
                blank = 0
    if start is not None and len(mask_cols) - start >= min_width:
        segs.append((start, len(mask_cols)))
    return segs


def slice_one(path, outdir):
    im = Image.open(path).convert("RGB")
    a = np.asarray(im).astype(np.int16)
    h, w, _ = a.shape
    # 背景色取四角中位数
    corners = np.concatenate([a[:12, :12].reshape(-1, 3), a[:12, -12:].reshape(-1, 3),
                              a[-12:, :12].reshape(-1, 3), a[-12:, -12:].reshape(-1, 3)])
    bg = np.median(corners, axis=0)
    diff = np.abs(a - bg).max(axis=2)
    row_has = (diff > 24).sum(axis=1) > 6          # 该行有内容
    col_has = (diff > 24).sum(axis=0) > 6          # 该列有内容
    segs = segments(col_has)
    base = os.path.basename(path).replace("_sheet.png", "")
    names = ["front", "side", "back"]

    ys = np.nonzero(row_has)[0]
    if ys.size == 0:
        print("SKIP %s：整张都是背景" % base)
        return []
    y0, y1 = int(ys[0]), int(ys[-1]) + 1

    if len(segs) == 3:
        boxes = [(s, e) for s, e in segs]
        how = "投影"
    else:
        # 实测：披风、长枪、法杖会让人像横向连成 1~2 段，投影不可靠。
        # 生成时构图就是水平三等分，所以退回等分切，只在上下按内容收边。
        boxes = [(int(w * i / 3), int(w * (i + 1) / 3)) for i in range(3)]
        how = "等分（投影只找到 %d 段）" % len(segs)
    out = []
    for i, (x0, x1) in enumerate(boxes[:3]):
        pad = 8
        if len(segs) == 3:
            cx0, cx1 = max(0, x0 - pad), min(w, x1 + pad)
        else:
            # 等分切不加左右 pad，否则会把邻像的袖子/枪杆拽进来
            cx0, cx1 = x0, x1
        crop = im.crop((cx0, max(0, y0 - pad), cx1, min(h, y1 + pad)))
        p = os.path.join(outdir, "%s_%s.png" % (base, names[i]))
        crop.save(p)
        out.append((p, crop.size))
        print("SLICED[%s] %s %dx%d" % (how, p, crop.size[0], crop.size[1]))
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dir", default="Enlil Continent/assets-src/turnaround")
    ap.add_argument("--only", nargs="*", default=[])
    args = ap.parse_args()
    files = sorted(glob.glob(os.path.join(args.dir, "*_sheet.png")))
    files = [f for f in files if not os.path.basename(f).startswith("_")]
    if args.only:
        files = [f for f in files if any(os.path.basename(f).startswith(o + "_") for o in args.only)]
    if not files:
        print("没有 *_sheet.png 可切")
        sys.exit(2)
    total = 0
    for f in files:
        total += len(slice_one(f, args.dir))
    print("TOTAL %d 张单视角" % total)


if __name__ == "__main__":
    main()
