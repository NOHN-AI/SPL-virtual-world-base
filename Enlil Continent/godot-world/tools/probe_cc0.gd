extends SceneTree
## 探测：CC0 现成模型（Quaternius Medieval Village MegaKit Standard）进 Godot 4.7 之后
## 到底还剩什么 —— 面数、**真实尺寸（米）**、材质与贴图有没有掉。
##
## 为什么要单独测尺寸：我们的世界口径是 1 单位 = 1 米。`asset_factory` 手搓的 house
## 是 5.0 x 4.0 米。外部模型若按别的习惯导出，直接丢进场景就是一栋比人还小的房子。
## 这个数只能实测，不能猜。
##
## 两条 4.7 实测踩到的坑（都写在这儿，免得下次再猜）：
##   1. `MeshInstance3D` **没有** `get_material_count()`（那是 Godot 3 的名字）。
##      4.x 用 `get_surface_override_material_count()`，或直接按网格表面号取
##      `get_active_material(s)`。
##   2. 在 `SceneTree._init()` 里 `root.add_child()` 之后读 `global_transform` 会报
##      `!is_inside_tree()` —— `_init` 跑得太早。工作要放到 `_initialize()` 里做。
##
## 跑法（先 import 再探）：
##   Godot_console.exe --headless --path Enlil Continent/godot-world --import
##   Godot_console.exe --headless --path Enlil Continent/godot-world --script res://tools/probe_cc0.gd


## 全部 23 个 Prop **以及 gen_* 前缀的图生 3D 产物**都测：尺寸和面数一起出，
## 因为"块状体 / 薄片体"这个分类**必须由实测 AABB 决定**，不能靠文件名猜
## （Prop_Support 听起来是根柱子，实际尺寸要量了才知道能不能随机转）。
## gen_* 是 Hunyuan3D 之类的输出，量它主要是看**面数和有没有材质** —— 白模不带材质，
## 直接进管线会走默认材质，必须显式覆盖。
func _list_props() -> Array:
	var out: Array = []
	var d := DirAccess.open("res://assets/props")
	if d == null:
		return out
	d.list_dir_begin()
	var f := d.get_next()
	while f != "":
		if not d.current_is_dir():
			if (f.begins_with("Prop_") and f.ends_with(".gltf")) \
			or (f.begins_with("gen_") and f.ends_with(".glb")):
				out.append(f)
		f = d.get_next()
	d.list_dir_end()
	out.sort()
	return out


func _initialize() -> void:
	var files := _list_props()
	print("[probe] res://assets/props 下 %d 个件（Prop_*.gltf + gen_*.glb）" % files.size())
	var thin := 0
	var heavy := 0
	for fn in files:
		var p: String = "res://assets/props/" + fn
		if not ResourceLoader.exists(p):
			print("MISS  %s  （资源不存在，多半是没跑 --import）" % p)
			continue
		var res: Resource = load(p)
		if res == null:
			print("NULL  %s  load() 返回空" % fn)
			continue
		var scene: PackedScene = res as PackedScene
		if scene == null:
			print("TYPE  %s 导入结果不是 PackedScene，而是 %s" % [fn, res.get_class()])
			continue
		var inst: Node = scene.instantiate()
		root.add_child(inst)
		var tris := 0
		var surf := 0
		var g := AABB()
		var has_g := false
		var nmat := 0
		var stack: Array = [inst]
		while not stack.is_empty():
			var n: Node = stack.pop_back()
			if n is MeshInstance3D:
				var mi: MeshInstance3D = n
				var xf := Transform3D.IDENTITY
				if mi.is_inside_tree():
					xf = mi.global_transform
				var m: Mesh = mi.mesh
				if m != null:
					for s in m.get_surface_count():
						var idx: int = m.surface_get_array_index_len(s)
						var span: int = idx if idx > 0 else m.surface_get_array_len(s)
						tris += int(span / 3)
						surf += 1
						var ga: AABB = xf * m.get_aabb()
						g = ga if not has_g else g.merge(ga)
						has_g = true
						if mi.get_active_material(s) != null:
							nmat += 1
			for c in n.get_children():
				stack.append(c)
		var tag := ""
		if has_g:
			# 薄片体判据：最长边 / 最短边 >= 4，且最短边 < 0.35 m。
			# 这种件随机 yaw 之后正射下退化成一条线（栅栏踩过，见 main.gd _place_fences）。
			var mx := maxf(g.size.x, maxf(g.size.y, g.size.z))
			var mn := minf(g.size.x, minf(g.size.y, g.size.z))
			if mn < 0.35 and mx / maxf(mn, 0.001) >= 4.0:
				tag += " THIN"
				thin += 1
			if tris >= 1000:
				tag += " HEAVY"
				heavy += 1
			if g.position.y < -0.05:
				tag += " SUNK"
		print("%-34s tris=%5d surf=%d mat=%d  %.2f x %.2f x %.2f m  底y=%+.2f%s" % [
			fn.get_basename(), tris, surf, nmat, g.size.x, g.size.y, g.size.z,
			g.position.y, tag])
		root.remove_child(inst)
		inst.free()
	# GDScript **没有元组字面量**：`"..." % (a, b)` 会在解析期报
	# "Expected closing ) after grouping expression"。多参数一律用数组。
	print("[probe] 薄片体 %d 个，超重(>=1000 三角) %d 个" % [thin, heavy])
	quit()
