extends SceneTree
## 探测：手搓 NPC 全身原型的网格/材质/包围盒，以及 character.gd 的 hand_mesh 分支。
## 运行： Godot --headless --path . --script res://tools/probe_hand_npcs.gd

const AF := preload("res://scripts/asset_factory.gd")
const CHAR := preload("res://scripts/character.gd")


func _initialize() -> void:
	for role in AF.HAND_NPC_ROLES:
		var mesh: ArrayMesh = AF.make_npc(role, 1)
		if mesh == null:
			print("HANDNPC %s NULL" % role)
			continue
		var a: AABB = mesh.get_aabb()
		var tris := 0
		for s in mesh.get_surface_count():
			var idx: int = mesh.surface_get_array_index_len(s)
			var span: int = idx if idx > 0 else mesh.surface_get_array_len(s)
			tris += int(span / 3)
		var mat: Material = mesh.surface_get_material(0)
		var ok_mat: bool = mat is StandardMaterial3D
		print("HANDNPC %s tris=%d min=(%.2f,%.2f,%.2f) size=(%.2f,%.2f,%.2f) mat=%s vcol=%s" % [
			role, tris, a.position.x, a.position.y, a.position.z,
			a.size.x, a.size.y, a.size.z, str(ok_mat),
			str((mat as StandardMaterial3D).vertex_color_use_as_albedo) if ok_mat else "-"])
	# character.gd 的 hand_mesh 分支（不依赖场景树帧）
	var h = CHAR.new()
	h.hand_mesh = AF.make_npc("guard", 1)
	h.want_state = ""
	root.add_child(h)
	await process_frame
	print("CHAR hand_mesh=%s surfaces=%d instance=%s ground=%.3f" % [
		str(h.hand_mesh != null), h.toon_surfaces, str(h.instance != null), h.ground_offset])
	quit()
