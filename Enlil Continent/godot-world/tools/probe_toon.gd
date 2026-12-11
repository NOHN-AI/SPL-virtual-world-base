extends SceneTree
## 一次性探针：把 StandardMaterial3D 里与赛璐璐相关的属性名 + 枚举取值打出来。
## 枚举值直接从属性表的 hint_string 读，不靠 ClassDB（4.7 没有 class_get_enum_values）。
## 运行： Godot --headless --path . --script res://tools/probe_toon.gd

func _initialize() -> void:
	var m := StandardMaterial3D.new()
	var want := ["shading_mode", "diffuse_mode", "diffuse_toon_level", "diffuse_toon_expand",
		"specular_mode", "specular_toon_band", "specular_albedo_texture_scale",
		"roughness", "metallic", "next_pass", "albedo_mix", "vertex_color_use_as_albedo",
		"cull_mode", "transparency", "ambient_light_color"]
	var got := {}
	for p in m.get_property_list():
		var n: String = String(p.name)
		if n in want:
			got[n] = String(p.hint_string)
	for k in want:
		if got.has(k):
			print("PROP %s | hint=%s" % [k, got[k]])
		else:
			print("PROP %s | ABSENT" % k)
	var toon_like: Array = []
	for p in m.get_property_list():
		var n: String = String(p.name)
		if n.find("toon") >= 0:
			toon_like.append("%s(%s)" % [n, String(p.hint_string)])
	toon_like.sort()
	print("TOON_ALL ", toon_like)
	quit()
