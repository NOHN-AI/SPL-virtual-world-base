extends SceneTree
## 探测：地形拟合裙板改成 FOOT × 1.15 之后，占地到底缩了多少。
##
## 为什么要单独量：`logs/p14_eye_side.png` 里那堵灰色楔子在街面非常抢眼，
## 光看截图说不出"缩了多少"，只能量。旧版按**顶点 AABB** 铺，会把屋顶出檐、
## library 的三级台阶和门廊立柱全算进去；新版按 FOOT × 1.15。
##
## 跑法：Godot_console.exe --headless --path Enlil Continent/godot-world \
##          --script res://tools/probe_skirt.gd

const AF := preload("res://scripts/asset_factory.gd")


func _initialize() -> void:
	print("%-10s %-18s %-18s %s" % ["kind", "FOOT x1.15 (裙板)", "整件 AABB(含屋顶)", "面数/裙板高"])
	for k in ["house", "market", "library", "workshop", "garden",
			"church", "well", "bridge", "grave",
			"windmill", "watchtower", "millstone", "archway"]:
		var ft: Vector2 = AF.foot_for(k) * AF.SKIRT_INFLATE
		var m: ArrayMesh = AF.make(k, 1.0, 1, 3.0)
		if m == null:
			print("%-10s load 失败" % k)
			continue
		var ab: AABB = m.get_aabb()
		var tris: int = int(m.surface_get_array_index_len(0) / 3)
		# 拆成可动件之后 AF.make() 只出**静止部分**，帆叶要单独量。
		# 不加这一行的话 windmill 会被读成 648 面，而实际进场景的是 648+240=888。
		var extra := 0
		if AF.has_sails(k):
			var sm: ArrayMesh = AF.make_sails(k, 1.0, 1)
			if sm != null:
				extra = int(sm.surface_get_array_index_len(0) / 3)
				var sab: AABB = sm.get_aabb()
				ab = ab.merge(AABB(sab.position + AF.sails_offset(k), sab.size))
		print("%-10s %6.2f x %6.2f m      %6.2f x %6.2f x %6.2f m  tris=%6d+%d  y %.2f~%.2f" % [
			k, ft.x, ft.y, ab.size.x, ab.size.y, ab.size.z, tris, extra,
			ab.position.y, ab.position.y + ab.size.y])
	quit()
