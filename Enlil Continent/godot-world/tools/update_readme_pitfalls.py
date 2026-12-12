# -*- coding: utf-8 -*-
"""更新 godot-world/README.md 的 A2 章节：补上「颜色不对」那轮定位到的坑。

用法：python update_readme_pitfalls.py <godot-world目录>
"""
import io
import os
import sys

OLD = """**踩过的坑（别重复）**：

1. `tools/make_game_ready.py` **不能用** —— 它会删掉所有无材质网格（第 50-59 行
   `no_mat` 判定），而 shape 通道产物天生无材质，跑它等于全被丢掉。
2. Blender 4.x 的 `uv_layer.data` 是**按 loop（角）索引**，不是按顶点。按顶点写
   会让 UV 全落在错误的角上，贴图碎成三角噪点。
3. glTF 导出时会把 Blender 的 Z 向上转成 Y 向上。高度归一化与 UV 必须在
   Blender 的 Z 轴上算，且导出前要把正面转到与现有 NPC 一致（绕 Z 转 180°），
   否则包围盒变成 y=±4、衣服颜色糊到脸上。"""

NEW = """**踩过的坑（别重复）**：

1. `tools/make_game_ready.py` **不能用** —— 它会删掉所有无材质网格（第 50-59 行
   `no_mat` 判定），而 shape 通道产物天生无材质，跑它等于全被丢掉。
2. Blender 4.x 的 `uv_layer.data` 是**按 loop（角）索引**，不是按顶点。按顶点写
   会让 UV 全落在错误的角上，贴图碎成三角噪点。
3. glTF 导出时会把 Blender 的 Z 向上转成 Y 向上。高度归一化与 UV 必须在
   Blender 的 Z 轴上算，且导出前要把正面转到与现有 NPC 一致（绕 Z 转 180°），
   否则包围盒变成 y=±4、衣服颜色糊到脸上。
4. **写 UV 前必须删掉导入文件自带的旧 UV 层**（`bake_npc.py` 里先
   `remove()` 全部再建新的）。沿用旧层时，weld/decimate 已把它的数据重新插值过，
   再写进去会与顶点顺序错位 —— 导出后表现为「u 退化成 x 的线性函数」
   （实测相关系数 -0.99）。
5. **u 用宽度轴 x 做参数化，不要用 atan2 角度**。立绘是正面平视图，横轴就是人物
   左右；角度参数化一旦猜错"前后轴"（Blender 里取决于导入约定），atan2 就退化，
   u 全被钳到 0/1 两端（实测：u 只有 `[0,0.1)` 与 `[0.9,1.0)` 两段，中间全空）。
6. **v 不要额外取反**。探针实测（`models-3d/tools/probe_uv_export.py`）：
   Blender 的 UV 是 V 向上，导出器会翻转成 glTF 的 V 向下。所以按 Blender 语义写
   （脚=v0、头=v1）即可，导出后自动符合 glTF 约定；多取反一次就上下颠倒。
7. **材质要走 emissive 通道**，与现有 NPC 一致（`baseColorFactor=[0,0,0]` +
   `emissiveTexture`）。走标准 `baseColorTexture` 会被场景光乘暗并被 toon 分带，
   与同场景里的现有 NPC 亮度对不上。
8. **不要用 Mapping 节点做 UV 变换**。Blender 导出时会转成
   `KHR_texture_transform` 扩展，而 **Godot 4.7 的 glTF 导入器不支持它** ——
   贴图 UV 会完全错位。所有 UV 变换必须烘进 UV 本身。

**核验手段**：本机没有 Godot，视觉核验靠 `models-3d/tools/glb_preview2.py`
（纯标准库 GLB 解析 + 软件光栅化，支持读 emissive 通道并按 Godot 的
「不受光」口径着色）。它与 Godot 的行为差异只有光照一项，其余（UV、贴图、
通道、几何）都一致。**Godot 侧仍需实机截图确认。**"""


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 1
    path = os.path.join(sys.argv[1], "README.md")
    with io.open(path, "r", encoding="utf-8", newline="") as f:
        text = f.read()
    nl = "\r\n" if "\r\n" in text else "\n"

    old = OLD.replace("\n", nl)
    if old not in text:
        print("FAIL anchor not found")
        return 1
    text = text.replace(old, NEW.replace("\n", nl), 1)
    with io.open(path, "w", encoding="utf-8", newline="") as f:
        f.write(text)
    print("OK README A2 pitfalls updated (%s)" % ("CRLF" if nl == "\r\n" else "LF"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
