#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""跨语言漂移检查：3D 建筑外观表 vs 2D 正文章节权威表。

背景（这一轮真实踩到的）：`asset_factory.gd` 第一版给 5 种建筑共用一套 ROOF/PLASTER，
于是 3D 俯视里 house/market/library/workshop/garden 全是同一种灰粉，彼此分不清；
而 2D 侧 library 是紫、garden 是绿、workshop 是深棕。两条渲染线共用同一个世界，
外观口径却各写一份 —— 这和 `ground.gdshader` 文件头点名的"水塘参数两边各写一份"
是同一类 bug。

本脚本不导入 `virtual_world.py`（它 import pygame，且是 6900 行的仿真内核），
只用正则 + ast.literal_eval 把两张表**当文本抽出来**逐字段比对，所以它跑得起、跑得快，
适合挂进提交前检查。

用法：
    python Enlil Continent/godot-world/tools/check_building_style.py
退出码：0 = 一致；1 = 有漂移；2 = 抽不到表（结构变了，脚本本身要改）。
"""
import ast
import re
import sys
from pathlib import Path

# Windows 控制台默认 GBK，输出中文/箭头会 UnicodeEncodeError 把结论吞掉。
# 实测踩过：比对全过，最后一行 print 崩，退出码还是 0 —— 比"没跑"更坏。
try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
except Exception:
    pass

HERE = Path(__file__).resolve()
GODOT_DIR = HERE.parents[1]                    # .../godot-world
REPO_ROOT = HERE.parents[3]                    # .../second-reality
PY_SRC = REPO_ROOT / "demo" / "virtual_world.py"
GD_SRC = GODOT_DIR / "scripts" / "asset_factory.gd"

# GDScript 的键名带下划线（h_px），Python 侧就叫 h。只在这两个"字段名"上不同。
KEY_MAP = {"h_px": "h"}


def _grab(text: str, pattern: str):
    m = re.search(pattern, text, re.S | re.M)
    return m.group(1) if m else None


def py_style():
    """BUILDING_STYLE={"house":{"h":34,"top":(216,118,106),...},...}
    注意收尾是 `...178)}}` —— 闭括号不同行，所以匹配到第一个 `}}` 而不是 `\\n}`。
    """
    if not PY_SRC.exists():
        return None
    body = _grab(PY_SRC.read_text(encoding="utf-8"),
                 r"^BUILDING_STYLE=(\{.*?\}\})")
    if body is None:
        return None
    return ast.literal_eval(body)


def gd_style():
    """const STYLE := { "house": {"h_px": 34, "top": [216, 118, 106], ...} }"""
    if not GD_SRC.exists():
        return None
    body = _grab(GD_SRC.read_text(encoding="utf-8"),
                 r"^const STYLE := (\{.*?\n\})")
    if body is None:
        return None
    # GDScript 的 {"k": v} 与 Python 的 dict 字面量在这张表上同形（数组 [] 照抄即可），
    # 唯一坑是 GDScript 允许行首对齐的多余空格 —— ast 不在乎。
    raw = ast.literal_eval(body)
    out = {}
    for kind, v in raw.items():
        out[kind] = {KEY_MAP.get(k, k): tuple(val) if isinstance(val, list) else val
                     for k, val in v.items()}
    return out


def main() -> int:
    py = py_style()
    gd = gd_style()
    if py is None or gd is None:
        print("[FAIL] 抽不到表：BUILDING_STYLE=%s STYLE=%s（两张表的字面量结构变了，"
              "需要更新本脚本的正则）" % (py is not None, gd is not None))
        print("       py 源：%s" % PY_SRC)
        print("       gd 源：%s" % GD_SRC)
        return 2

    bad = 0
    only_py = sorted(set(py) - set(gd))
    only_gd = sorted(set(gd) - set(py))
    for k in only_py:
        print("[MISS] 3D 侧缺建筑类型 %r" % k)
        bad += 1
    for k in only_gd:
        print("[EXTRA] 3D 侧多出类型 %r（2D 权威表没有）" % k)
        bad += 1

    for k in sorted(set(py) & set(gd)):
        for field in ("h", "top", "wall"):
            a, b = py[k].get(field), gd[k].get(field)
            if field in ("top", "wall"):
                a = tuple(int(x) for x in a) if a is not None else None
                b = tuple(int(x) for x in b) if b is not None else None
            else:
                a = int(a) if a is not None else None
                b = int(b) if b is not None else None
            mark = "ok " if a == b else "DRIFT"
            if a != b:
                bad += 1
                print("[%s] %-9s %-5s 2D=%s 3D=%s" % (mark, k, field, a, b))
            else:
                print("[%s] %-9s %-5s %s" % (mark, k, field, a))

    if bad:
        print("\n[RESULT] 漂移 %d 处 —— 权威源是 demo/virtual_world.py 的 BUILDING_STYLE，"
              "改 3D 侧去对齐它。" % bad)
        return 1
    print("\n[RESULT] %d 种建筑 x 3 字段全等（%s == %s）"
          % (len(py), PY_SRC.name, GD_SRC.name))
    return 0


if __name__ == "__main__":
    sys.exit(main())
