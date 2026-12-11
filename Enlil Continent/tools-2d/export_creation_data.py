# -*- coding: utf-8 -*-
"""把 demo/vocations.py 与 demo/virtual_world.py 的开局数据导出成 Godot 可读的 JSON。

唯一权威源仍是 demo/vocations.py（职阶 / 魔力特性）与
demo/virtual_world.py 的 EraCalendar.ERAS（纪元）。
本脚本只做搬运，不新增、不改写任何数值；重跑即可同步。

    python tools/export_creation_data.py
"""

import ast
import importlib.util
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
DEMO2D = os.path.dirname(HERE)
REPO = os.path.dirname(DEMO2D)


def load_module(path, name):
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    sys.modules[name] = mod
    spec.loader.exec_module(mod)
    return mod


def read_eras(vw_path):
    """从 virtual_world.py 里静态取出 EraCalendar.ERAS，避免 import pygame。"""
    tree = ast.parse(open(vw_path, encoding="utf-8").read())
    for node in ast.walk(tree):
        if isinstance(node, ast.ClassDef) and node.name == "EraCalendar":
            for sub in node.body:
                if isinstance(sub, ast.Assign) and any(
                        getattr(t, "id", None) == "ERAS" for t in sub.targets):
                    return ast.literal_eval(sub.value)
    raise RuntimeError("EraCalendar.ERAS 未找到")


def main():
    voc = load_module(os.path.join(REPO, "demo", "vocations.py"), "sr_vocations")
    eras = read_eras(os.path.join(REPO, "demo", "virtual_world.py"))

    data = {
        "_source": "demo/vocations.py + demo/virtual_world.py EraCalendar.ERAS",
        "rarity_names": {str(k): v for k, v in voc.RARITY_NAMES.items()},
        "rarity_stars": {str(k): v for k, v in voc.RARITY_STARS.items()},
        "rarity_colors": {str(k): list(v) for k, v in voc.RARITY_COLORS.items()},
        "awaken_rate": voc.AWAKEN_RATE,
        "affinity_element": voc.AFFINITY_ELEMENT,
        "vocations": [
            {
                "name": e["name"],
                "tier": e["tier"],
                "w": e["w"],
                "effects": e["effects"],
                "text": e["text"],
            }
            for e in voc.VOCATION_POOL
        ],
        "affinities": [
            {
                "name": e["name"],
                "w": e["w"],
                "effects": e["effects"],
                "text": e["text"],
            }
            for e in voc.AFFINITY_POOL
        ],
        "eras": eras,
        "magic_titles": {str(k): v for k, v in
                         {1: "学徒", 2: "术士", 3: "术士", 4: "术师", 5: "术师",
                          6: "术师", 7: "贤者", 8: "圣者", 9: "魔法帝", 10: "半神"}.items()},
        "sword_titles": {str(k): v for k, v in
                         {1: "剑士", 2: "剑士", 3: "剑士", 4: "剑士", 5: "剑士",
                          6: "大师", 7: "剑尊", 8: "剑圣", 9: "剑帝", 10: "半神"}.items()},
    }

    out_dir = os.path.join(DEMO2D, "data")
    os.makedirs(out_dir, exist_ok=True)
    out = os.path.join(out_dir, "creation.json")
    with open(out, "w", encoding="utf-8") as fh:
        json.dump(data, fh, ensure_ascii=False, indent=1)

    print("职阶 %d 条 / 魔力特性 %d 条 / 纪元 %d 个"
          % (len(data["vocations"]), len(data["affinities"]), len(data["eras"])))
    print("权重和：职阶 %d / 特性 %d"
          % (sum(v["w"] for v in data["vocations"]),
             sum(a["w"] for a in data["affinities"])))
    print("觉醒率 %.4f（≈ %.1f%%）" % (data["awaken_rate"], data["awaken_rate"] * 100))
    print("→", out)


if __name__ == "__main__":
    main()
