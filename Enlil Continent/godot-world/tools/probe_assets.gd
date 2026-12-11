extends SceneTree
## 孤立验证 asset_factory：9 种资产能否生成、面数/顶点数、占用图层能否挡人
const AF := preload("res://scripts/asset_factory.gd")
const TW := preload("res://scripts/terrain_world.gd")

func _init() -> void:
	var rows := []
	for k in AF.KINDS:
		var m: ArrayMesh = AF.make(k, 1.0, 1)
		if m == null:
			rows.append({"kind": k, "err": "null"})
			continue
		var idx: int = m.surface_get_array_index_len(0)
		var v: int = m.surface_get_array_len(0)
		rows.append({"kind": k, "tris": int(idx / 3), "verts": v, "surfaces": m.get_surface_count()})
	print("ASSETS " + JSON.stringify(rows))

	# 占用图层单测：标一块 6x5 的矩形，查中心/边缘/外侧三点的判定
	var t = TW.new()
	t.build([Vector2(-14, -10), Vector2(12, -16), Vector2(4, 14)], "res://assets/terrain3d.gdshader")
	var at := Vector2(-14.0, -10.0)
	var added: int = t.mark_blocked_rect(at, Vector2(6.0, 5.0))
	var probe_center := t.blocked(at)
	var probe_far := t.blocked(at + Vector2(60.0, 60.0))
	print("OCC added=%d occ_cells=%d center_blocked=%s far_blocked=%s" % [added, t.occ_cells, probe_center, probe_far])
	# 重复标记必须幂等（第二次不该再加格）
	var again: int = t.mark_blocked_rect(at, Vector2(6.0, 5.0))
	print("OCC idempotent second_added=%d (应为 0)" % again)
	quit()
