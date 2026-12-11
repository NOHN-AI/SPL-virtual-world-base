# -*- coding: utf-8 -*-
"""Blender headless：程序化建模低模道具（松树/橡树/岩石）→ 正交前视渲染透明底静帧。
零外部模型依赖：几何+材质全部 bpy 生成；输出高度按现有道具贴图比例。"""
import bpy, math, os, sys

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
OUT = os.path.abspath(argv[0])

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
scene.render.engine = "CYCLES"
scene.cycles.device = "CPU"
scene.cycles.samples = 32
scene.render.film_transparent = True
scene.render.image_settings.file_format = "PNG"
scene.render.image_settings.color_mode = "RGBA"

def mat(name, rgb, rough=0.7):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*rgb, 1.0)
    b.inputs["Roughness"].default_value = rough
    return m

def link(ob):
    scene.collection.objects.link(ob); return ob

def cone(name, r, h, loc, m):
    bpy.ops.mesh.primitive_cone_add(vertices=8, radius1=r, depth=h, location=loc)
    ob = bpy.context.object; ob.name = name; ob.data.materials.append(m)
    return ob                                        # ops 已自动入集合，勿重复 link

def cyl(name, r, h, loc, m):
    bpy.ops.mesh.primitive_cylinder_add(vertices=8, radius=r, depth=h, location=loc)
    ob = bpy.context.object; ob.name = name; ob.data.materials.append(m)
    return ob

def uv_sphere(name, r, loc, m, squash=1.0):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=12, ring_count=8, radius=r, location=loc)
    ob = bpy.context.object; ob.name = name; ob.scale = (1.0, 1.0, squash)
    ob.data.materials.append(m)
    return ob

PROPS = {}

# —— 松树：三层锥冠 + 树干（暗绿）——
trunk_m = mat("trunk", (0.30, 0.20, 0.12))
pine_m  = mat("pine",  (0.13, 0.30, 0.18))
def build_pine():
    cyl("pine_trunk", 0.10, 0.7, (0, 0, 0.35), trunk_m)
    cone("p1", 0.55, 0.8, (0, 0, 1.0),  pine_m)
    cone("p2", 0.42, 0.7, (0, 0, 1.5),  pine_m)
    cone("p3", 0.28, 0.6, (0, 0, 1.95), pine_m)
PROPS["pine"] = build_pine

# —— 橡树：粗干 + 团状冠（亮绿偏黄）——
oak_m  = mat("oak",  (0.22, 0.38, 0.16))
def build_oak():
    cyl("oak_trunk", 0.13, 0.9, (0, 0, 0.45), trunk_m)
    uv_sphere("oak_c1", 0.55, (0, 0, 1.35), oak_m, squash=0.85)
    uv_sphere("oak_c2", 0.38, (0.30, 0.05, 1.55), oak_m, squash=0.8)
    uv_sphere("oak_c3", 0.34, (-0.32, -0.05, 1.5), oak_m, squash=0.8)
PROPS["oak"] = build_oak

# —— 岩石：压扁碎面球（灰）——
rock_m = mat("rock", (0.42, 0.41, 0.40), rough=0.95)
def build_rock():
    uv_sphere("rock1", 0.42, (0, 0, 0.22), rock_m, squash=0.62)
    uv_sphere("rock2", 0.24, (0.34, 0.06, 0.16), rock_m, squash=0.6)
PROPS["rock"] = build_rock

cam_data = bpy.data.cameras.new("cam"); cam_data.type = "ORTHO"
cam = link(bpy.data.objects.new("cam", cam_data))
cam.rotation_euler = (math.radians(90), 0.0, 0.0)   # 俯视→正视：水平朝 +Y
scene.camera = cam
sun = link(bpy.data.objects.new("sun", bpy.data.lights.new("sun", "SUN")))
sun.data.energy = 3.5; sun.data.angle = math.radians(25)
sun.rotation_euler = (math.radians(40), math.radians(10), math.radians(20))

for name, builder in PROPS.items():
    for ob in list(scene.objects):
        if ob.type in ("MESH", "ARMATURE"):
            bpy.data.objects.remove(ob, do_unlink=True)
    builder()
    import mathutils
    bb_min = mathutils.Vector((1e9,)*3); bb_max = mathutils.Vector((-1e9,)*3)
    for ob in scene.objects:
        if ob.type == "MESH":
            for c in ob.bound_box:
                w = ob.matrix_world @ mathutils.Vector(c)
                bb_min.x=min(bb_min.x,w.x); bb_max.x=max(bb_max.x,w.x)
                bb_min.z=min(bb_min.z,w.z); bb_max.z=max(bb_max.z,w.z)
    _h = bb_max.z - bb_min.z; _w = bb_max.x - bb_min.x
    cam_data.ortho_scale = max(1.6, _h*1.15, _w*1.35)
    cam.location = ((bb_min.x+bb_max.x)/2, -6.0, (bb_min.z+bb_max.z)/2)
    scene.render.resolution_x = 384; scene.render.resolution_y = 512
    scene.render.filepath = os.path.join(OUT, name + ".png")
    bpy.ops.render.render(write_still=True)
    print("[prop3d] %s rendered (%.2f x %.2f)" % (name, _w, _h))
