extends RefCounted
## P2 卡通化材质工具
##
## 4.7 的现实（probe_toon.gd 实测，别再按 Godot 3 的记性写）：
##   · shading_mode 只剩 Unshaded / Per-Pixel / Per-Vertex，**没有 Toon 档**；
##   · 赛璐璐感只能靠 diffuse_mode = Toon（值 3）与 specular_mode = Toon（值 1）；
##   · `diffuse_toon_level` / `diffuse_toon_expand` / `specular_toon_band` **全部不存在**，
##     也就是说分段位置是引擎写死的，调不了。想要可控的 2/3 阶色阶必须走自定义 shader。
##   · 描边没有内置，用 inverted-hull：next_pass 挂 assets/toon_outline.gdshader。

static func apply(mi: MeshInstance3D, outline: Material, toon_mode: int, want_outline: bool) -> bool:
	var base: Material = mi.get_active_material(0)
	if base == null or not (base is StandardMaterial3D):
		return false
	var m: StandardMaterial3D = base.duplicate()
	if toon_mode == 1:
		m.diffuse_mode = BaseMaterial3D.DIFFUSE_TOON
		m.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
		m.roughness = 0.95
		m.metallic = 0.0
	elif toon_mode == 2:
		# 角色贴图是 Hyper3D 的 shaded 档（光照已烤进 albedo），再打一次光就是二次光照。
		# 这档把材质设成完全不受光，只显 albedo —— 更接近"会动的插画"。
		# 实测：只改 shading_mode 会得到黑色剪影（见 logs/p2_matrix.png 的 D），
		# 这里同时把 albedo 乘数与顶点色通道钉死，验证是不是顶点色在乘黑。
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.albedo_color = Color(1.0, 1.0, 1.0, 1.0)
		m.vertex_color_use_as_albedo = false
		m.roughness = 1.0
		m.metallic = 0.0
	if want_outline and outline != null:
		m.next_pass = outline
	mi.material_override = m
	return true


static func apply_tree(root: Node, outline: Material, toon_mode: int, want_outline: bool) -> int:
	var n := 0
	var stack: Array = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node is MeshInstance3D:
			if apply(node, outline, toon_mode, want_outline):
				n += 1
		for c in node.get_children():
			stack.append(c)
	return n
