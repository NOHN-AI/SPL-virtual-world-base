extends SceneTree
## 探测：4.7.2 的 PrimitiveMesh 能否在不渲染的情况下拿到数组
## 注意 create_arrays() 返回 Variant，不能用 := 推断（实测报 Parse Error）
func _init() -> void:
	var out := []
	for cls in ["BoxMesh", "CylinderMesh", "PrismMesh", "SphereMesh", "CapsuleMesh"]:
		var m: PrimitiveMesh = ClassDB.instantiate(cls)
		var direct_empty := true
		if m.get_surface_count() > 0:
			var a: Array = m.surface_get_arrays(0)
			direct_empty = (a.size() < 1) or (a[Mesh.ARRAY_VERTEX] == null) or (a[Mesh.ARRAY_VERTEX].size() == 0)
		out.append({"cls": cls, "create_arrays": m.has_method("create_arrays"), "direct_empty": direct_empty})
	print("PROBE " + JSON.stringify(out))
	var b := BoxMesh.new()
	if b.has_method("create_arrays"):
		var arr: Array = b.create_arrays()
		print("BOX n=%s v=%s idx=%s" % [arr.size(),
			arr[Mesh.ARRAY_VERTEX].size(),
			arr[Mesh.ARRAY_INDEX].size()])
		var p := PrismMesh.new()
		var pa: Array = p.create_arrays()
		print("PRISM v=%s idx=%s" % [pa[Mesh.ARRAY_VERTEX].size(), pa[Mesh.ARRAY_INDEX].size()])
		var s := SphereMesh.new()
		s.radial_segments = 6
		s.rings = 4
		var sa: Array = s.create_arrays()
		print("SPHERE6x4 v=%s idx=%s" % [sa[Mesh.ARRAY_VERTEX].size(), sa[Mesh.ARRAY_INDEX].size()])
		var c := CylinderMesh.new()
		c.top_radius = 0.0
		c.radial_segments = 6
		c.rings = 1
		var ca: Array = c.create_arrays()
		print("CONE6 v=%s idx=%s" % [ca[Mesh.ARRAY_VERTEX].size(), ca[Mesh.ARRAY_INDEX].size()])
	quit()
