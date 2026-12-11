# -*- coding: utf-8 -*-
"""Blender headless：把 Hyper3D 导出的 50 万面白模压成可用的 game-ready glb。

用法：
  blender.exe -b -P tools/make_game_ready.py -- <输入glb> <输出glb> <目标三角数>

做的事：
  1. 删掉无材质/尺寸异常的网格。注意：`Icosphere` 是 Blender 的 glTF **导入器**
     为带骨架文件生成的显示对象，源文件里只有一个 mesh（`meshes: ['model']`，
     2026-12-05 解析 glb JSON 核实），Godot 不会看到它；这一步只是防御性清理，
     顺带保证导出文件干净。
  2. Decimate（collapse）到目标三角数，保留 UV、顶点组（蒙皮权重）与贴图；
  3. 导出 GLB（含蒙皮 + 全部 action 动画）；
  4. 打印前后统计，方便核对。
"""
import bpy
import json
import sys

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
SRC = argv[0]
DST = argv[1]
TARGET_TRIS = int(argv[2]) if len(argv) > 2 else 24000


def tri_count(obj):
    obj.data.calc_loop_triangles()
    return len(obj.data.loop_triangles)


def report(tag):
    rows = []
    for o in bpy.data.objects:
        if o.type == 'MESH':
            rows.append({
                "tag": tag, "obj": o.name, "tris": tri_count(o),
                "verts": len(o.data.vertices),
                "uv": len(o.data.uv_layers),
                "vgroups": len(o.vertex_groups),
                "mats": [m.name for m in o.data.materials if m],
            })
    for r in rows:
        print("STAT " + json.dumps(r, ensure_ascii=False))


bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=SRC)
report("import")

# ---- 1. 删杂散网格：无材质，或明显不是人体尺寸 ----
for o in list(bpy.data.objects):
    if o.type != 'MESH':
        continue
    no_mat = all(m is None for m in o.data.materials)
    dims = [d for d in o.bound_box]
    size_x = (max(v[0] for v in dims) - min(v[0] for v in dims)) * o.scale.x
    if no_mat or size_x > 1.6:
        print("DROP %s (no_mat=%s size_x=%.2f tris=%d)" % (o.name, no_mat, size_x, tri_count(o)))
        bpy.data.objects.remove(o, do_unlink=True)

# ---- 2. 减面 ----
meshes = [o for o in bpy.data.objects if o.type == 'MESH']
total = sum(tri_count(o) for o in meshes)
for o in meshes:
    cur = tri_count(o)
    ratio = min(1.0, TARGET_TRIS * (cur / float(max(1, total))) / cur)
    mod = o.modifiers.new("game_decimate", 'DECIMATE')
    mod.ratio = ratio
    mod.use_collapse_triangulate = True
    bpy.context.view_layer.objects.active = o
    for m in list(o.modifiers):
        bpy.ops.object.modifier_apply(modifier=m.name)
    print("DECIMATED %s %d -> %d (ratio %.4f)" % (o.name, cur, tri_count(o), ratio))
report("decimated")

# ---- 3. 材质检查（Godot 侧要知道是不是 base color 贴图）----
for mat in bpy.data.materials:
    nodes = [n.bl_idname for n in mat.node_tree.nodes] if mat.node_tree else []
    imgs = [(n.image.name if n.image else None, tuple(n.image.size) if n.image else None)
            for n in (mat.node_tree.nodes if mat.node_tree else []) if n.bl_idname == 'ShaderNodeTexImage']
    print("MAT %s nodes=%s images=%s" % (mat.name, nodes[:8], imgs))

# ---- 4. 导出 ----
bpy.ops.export_scene.gltf(
    filepath=DST,
    export_format='GLB',
    export_animations=True,
    export_skins=True,
    export_yup=True,
    export_apply=True,
    export_image_format='AUTO',
)
print("EXPORTED " + DST)
