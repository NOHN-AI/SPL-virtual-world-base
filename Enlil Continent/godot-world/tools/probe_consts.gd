extends SceneTree
## 探针：确认 P2 要用的枚举常量名在 4.7 里真实存在（能编译即存在）。
## 运行： Godot --headless --path . --script res://tools/probe_consts.gd

func _initialize() -> void:
	print("C DIFFUSE_TOON=", StandardMaterial3D.DIFFUSE_TOON)
	print("C SPECULAR_TOON=", StandardMaterial3D.SPECULAR_TOON)
	print("C SPECULAR_DISABLED=", StandardMaterial3D.SPECULAR_DISABLED)
	print("C SHADING_MODE_PER_PIXEL=", StandardMaterial3D.SHADING_MODE_PER_PIXEL)
	print("C CULL_BACK=", StandardMaterial3D.CULL_BACK)
	print("C ENV_TONE_LINEAR=", Environment.TONE_MAPPER_LINEAR)
	print("C ENV_TONE_FILMIC=", Environment.TONE_MAPPER_FILMIC)
	print("C ENV_TONE_AGX=", Environment.TONE_MAPPER_ACES)
	var env := Environment.new()
	for p in env.get_property_list():
		var n: String = String(p.name)
		if n.find("fog") >= 0 or n.find("tonemap") >= 0 or n.find("ssao") >= 0 or n.find("glow") >= 0:
			print("ENVPROP ", n)
	quit()
