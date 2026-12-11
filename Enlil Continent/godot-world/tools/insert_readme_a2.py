# -*- coding: utf-8 -*-
"""在 godot-world/README.md 的 A 阶段章节后插入 A2 阶段说明。

用脚本插入而不是 edit 工具，是因为该 README 用 CRLF 行尾，工具的
old_string 匹配在 CRLF/LF 混排时容易失配。

用法：python insert_readme_a2.py <godot-world目录>
"""
import io
import os
import sys

ANCHOR = "- 源 glb 与 `models-3d/` 都在 `.gitignore` 里，产物不入库，删了只能重跑上面的命令。"

BLOCK = """
### A2 阶段：职业专属 NPC（图生 3D + 立绘烘贴）

`assets/chars/` 里另有 4 个**职业专属**模型，是图生 3D（混元 shape 通道）产出后
用 Blender 管线补 UV、补贴图、减面到 12k 得到的：

| 模型 | 角色 | 源图 | 面数 |
|---|---|---|---|
| `npc_smith.glb` | 铁匠（战士组） | `assets-src/turnaround/smith_front.png` | 12,000 |
| `npc_merchant.glb` | 商人 | `assets-src/turnaround/merchant_front.png` | 12,000 |
| `npc_farmer.glb` | 农妇（法师组复用） | `assets-src/turnaround/farmer_front.png` | 12,000 |
| `npc_boy.glb` | 少年（贵族组复用） | `assets-src/turnaround/boy_front.png` | 12,000 |

**和 A 阶段（Hyper3D 减面）的本质区别**：

| | A 阶段 `npc_male_lod1` | A2 阶段这 4 个 |
|---|---|---|
| 骨骼 / 动画 | 52 骨 + 4 段动作 | **无**（shape 通道只给水密网格） |
| 贴图 | Hyper3D 的 shaded 档 | 立绘正面烘上去（**只有正面**） |
| 面数 | 12,000 | 12,000（同样） |
| 用途 | 通用 NPC（哈希分配性别） | 有职业辨识度的 NPC |

**已知不足**：

- **没有动画**。这 4 个是静态立牌。NPC 本来也只播 idle，所以观感损失有限；
  但若将来要让 NPC 走动，必须换回带骨骼的通道（rig 通道）或单独绑骨。
- **只有正面贴图**。柱面投影把整张立绘铺在模型正面 ±90°，侧面与背面取边缘像素 ——
  侧背面的颜色是**拉伸近似**，近景特写会露馅。真正的解法是多视图重投影（B 路线）。
- **农妇/少年是"借用"**：农妇穿围裙菜篮不像法师、少年也不像贵族，
  只是按 `main.gd` 的 `VOCATION_GROUP` 分配表在缺模型时暂时顶位。

**怎么接进游戏**：仿真侧 `demo/virtual_world.py` 的 `VOCATION_SKIN` 已经把职阶分成
sword/knight/mage/warrior/merchant/noble 六组，bridge 的快照带 `v`（职阶）字段；
`main.gd` 的 `VOCATION_GROUP` 把职阶映射到这 4 个模型（其余职阶仍走通用男女 LOD）。
两侧口径要一致时**两边一起改**。

**管线可重跑**（`models-3d/` 在 `.gitignore` 里，产物不入库）：

```
# 1. 裁立绘（去掉灰底留人物有效区，柱面投影才对得齐）
python models-3d/tools/crop_figure.py models-3d/cropped \\
    "Enlil Continent/assets-src/turnaround/"*_front.png

# 2. Blender：weld -> 减面 -> 柱面 UV -> 贴图 -> 导出
tools/blender/blender-4.5.17-windows-x64/blender.exe -b \\
    -P "Enlil Continent/models-3d/tools/bake_npc.py" -- \\
    "Enlil Continent/models-3d/game_ready" \\
    "Enlil Continent/assets-src/turnaround" 12000

# 3. 拷进 Godot 工程
cp "Enlil Continent/models-3d/game_ready/"npc_*.glb \\
   "Enlil Continent/godot-world/assets/chars/"
```

**踩过的坑（别重复）**：

1. `tools/make_game_ready.py` **不能用** —— 它会删掉所有无材质网格（第 50-59 行
   `no_mat` 判定），而 shape 通道产物天生无材质，跑它等于全被丢掉。
2. Blender 4.x 的 `uv_layer.data` 是**按 loop（角）索引**，不是按顶点。按顶点写
   会让 UV 全落在错误的角上，贴图碎成三角噪点。
3. glTF 导出时会把 Blender 的 Z 向上转成 Y 向上。高度归一化与 UV 必须在
   Blender 的 Z 轴上算，且导出前要把正面转到与现有 NPC 一致（绕 Z 转 180°），
   否则包围盒变成 y=±4、衣服颜色糊到脸上。
"""


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 1
    path = os.path.join(sys.argv[1], "README.md")
    with io.open(path, "r", encoding="utf-8", newline="") as f:
        text = f.read()

    if "A2 阶段：职业专属 NPC" in text:
        print("SKIP already inserted")
        return 0

    nl = "\r\n" if "\r\n" in text else "\n"
    anchor = ANCHOR.replace("\n", nl)
    if anchor not in text:
        print("FAIL anchor not found")
        return 1
    block = BLOCK.replace("\n", nl)
    text = text.replace(anchor, anchor + nl + block, 1)
    with io.open(path, "w", encoding="utf-8", newline="") as f:
        f.write(text)
    print("INSERTED A2 block into %s (newline=%r)" % (path, "CRLF" if nl == "\r\n" else "LF"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
