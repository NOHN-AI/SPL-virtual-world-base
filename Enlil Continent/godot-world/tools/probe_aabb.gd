extends SceneTree
## 一次性探针：把 glb 实例里 MeshInstance3D 的 AABB 相关 API 打出来，
## 免得再靠猜。运行：
##   Godot --headless --path . --script res://tools/probe_aabb.gd

func _first_mesh(n: Node) -> MeshInstance3D:
	if n is MeshInstance3D:
		return n
	for c in n.get_children():
		var r := _first_mesh(c)
		if r != null:
			return r
	return null


func _initialize() -> void:
	var scn: PackedScene = load("res://assets/chars/npc_male.glb")
	var inst := scn.instantiate()
	root.add_child(inst)
	var mi := _first_mesh(inst)
	if mi == null:
		print("PROBE no mesh")
		quit()
		return
	var hit_m: Array = []
	for m in mi.get_method_list():
		var nm: String = String(m.name)
		if nm.find("aabb") >= 0 or nm.find("bound") >= 0:
			hit_m.append(nm)
	var hit_p: Array = []
	for p in mi.get_property_list():
		var pn: String = String(p.name)
		if pn.find("aabb") >= 0 or pn.find("bound") >= 0:
			hit_p.append(pn)
	print("PROBE mi_methods=", hit_m)
	print("PROBE mi_props=", hit_p)
	print("PROBE mesh_aabb=", mi.mesh.get_aabb())
	## 走 Variant 引用，避免解析期因为方法不存在而直接报错
	var u = mi
	for cand in ["get_aabb", "get_transformed_aabb", "get_bounds", "get_global_aabb"]:
		if u.has_method(cand):
			print("PROBE %s=%s" % [cand, u.call(cand)])
		else:
			print("PROBE %s=ABSENT" % cand)
	for cand in ["aabb", "global_aabb", "effective_aabb", "custom_aabb"]:
		var v = u.get(cand)
		print("PROBE prop %s=%s" % [cand, "ABSENT" if v == null else str(v)])
	quit()
