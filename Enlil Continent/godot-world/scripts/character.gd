extends Node3D
## 角色实例控制器：自己实例化一个 glb（或手搓网格），负责
##   · 找 AnimationPlayer，把 Hyper3D 的 human_0000xx 动作名映射成 idle/walk/run/happy
##   · 脚底贴地（glb 原点在身体中心，不在脚底）
##   · 每实例调色（albedo_mix）
## 用法：`var h := CHAR.new(); h.scene = ...; h.tint = ...; add_child(h)`
## 手搓静态模型走 `hand_mesh`：材质/描边由 main 在建网格时配好，这里只负责实例化与贴地。
## NPC 只播 idle —— 仿真里 NPC 的位置是年级变化的，让他们走来走去是假动作。

const ANIM_TOKENS := {
	"idle": ["000090", "idle"],
	"walk": ["000069", "walk"],
	"run": ["000049", "run"],
	"happy": ["000025", "happy"],
}

const TOON := preload("res://scripts/toon.gd")

var scene: PackedScene
## 程序化手搓网格（AF.make_npc）。非空时优先于 scene，且不播动画。
var hand_mesh: Mesh = null
var tint := Color(1.0, 1.0, 1.0)
var want_state := "idle"
## P2 渲染开关，由 main.gd 在 add_child 之前写入
## toon_mode：0=不改（按导入材质原样）、1=toon 漫反射、2=完全不受光（只显 albedo）
var outline: Material = null
var toon_mode := 1
var want_outline := true

var anim: AnimationPlayer
var instance: Node
var anim_names := {}
var state := ""
var ground_offset := 0.0
var toon_surfaces := 0


func _ready() -> void:
	if hand_mesh != null:
		var mi := MeshInstance3D.new()
		mi.name = "HandMesh"
		mi.mesh = hand_mesh
		instance = mi
		add_child(mi)
		_fit_ground(mi)
		toon_surfaces = 1
		return
	if scene == null:
		return
	instance = scene.instantiate()
	add_child(instance)
	anim = _find_anim(instance)
	_collect_names()
	_fit_ground(instance)
	_apply_tint(instance)
	toon_surfaces = TOON.apply_tree(instance, outline, toon_mode, want_outline)
	if want_state != "":
		play(want_state)


func _find_anim(n: Node) -> AnimationPlayer:
	if n is AnimationPlayer:
		return n
	for c in n.get_children():
		var r := _find_anim(c)
		if r != null:
			return r
	return null


func _first_mesh(n: Node) -> MeshInstance3D:
	if n is MeshInstance3D:
		return n
	for c in n.get_children():
		var r := _first_mesh(c)
		if r != null:
			return r
	return null


func _collect_names() -> void:
	if anim == null:
		return
	var got: Array = []
	for k in anim.get_animation_list():
		got.append(String(k))
	anim_names.clear()
	for st in ANIM_TOKENS.keys():
		for tok in ANIM_TOKENS[st]:
			for k in got:
				if String(k).find(tok) >= 0:
					anim_names[st] = k
					break
			if anim_names.has(st):
				break


func _fit_ground(n: Node) -> void:
	var mi := _first_mesh(n)
	if mi == null:
		return
	## 4.7 实测：MeshInstance3D 只有 get_aabb()（局部空间），没有 aabb/global_aabb/
	## get_transformed_aabb（tools/probe_aabb.gd 向引擎查过方法清单）。
	## 男性网格 AABB = 底 -0.9468、高 1.8916，所以脚底偏移直接取局部值。
	## 前提：holder 不缩放（A 阶段确实不缩），否则要除以 holder 的缩放。
	var a: AABB = mi.get_aabb()
	if a.size.y <= 0.001:
		return
	## 偏移量挂在 instance 上，holder 的 position 留给 main 按快照坐标写
	ground_offset = -a.position.y
	instance.position.y = ground_offset


func _apply_tint(n: Node) -> void:
	var mi := _first_mesh(n)
	if mi == null:
		return
	mi.set_instance_shader_parameter("albedo_mix", tint)


func play(st: String) -> void:
	if st == state or anim == null or not anim_names.has(st):
		return
	state = st
	anim.play(anim_names[st])


func debug_line() -> String:
	return "anim=%s state=%s ground=%.3f" % [str(anim_names.keys()), state, ground_offset]
