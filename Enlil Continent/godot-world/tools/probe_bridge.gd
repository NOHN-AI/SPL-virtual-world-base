extends SceneTree
## 探测：桥被摆在了"看起来不是水"的地方 —— 到底是 _find_bridge 找错点，
## 还是 terrain 的 surface() 判定和 ground shader 画出来的水**不是同一个口径**。
## 后者是本项目点名要消灭的那类 bug（看到的山和撞到的山不是同一座）。

const TW := preload("res://scripts/terrain_world.gd")


func _initialize() -> void:
	var t = TW.new()
	t.build([Vector2(-14, -10), Vector2(12, -16), Vector2(4, 14)], "res://assets/terrain3d.gdshader")
	var c := Vector2(-6.0, -54.0)
	print("[probe] 桥心 %s  surface=%s  h=%.3f  blocked=%s" % [c, t.surface(c), t.ground_y(c), t.blocked(c)])
	print("[probe] 沿 X 每 1.5 m 采一次（桥跨 ±4.5）")
	var x := -9.0
	while x <= 9.0:
		var p := Vector2(c.x + x, c.y)
		print("   x=%+5.1f  surface=%-6s h=%.3f" % [x, t.surface(p), t.ground_y(p)])
		x += 1.5
	print("[probe] 沿 Z 每 2 m 采一次（找真正的水带在哪）")
	var z := -12.0
	while z <= 12.0:
		var p2 := Vector2(c.x, c.y + z)
		print("   z=%+5.1f  surface=%-6s h=%.3f" % [z, t.surface(p2), t.ground_y(p2)])
		z += 2.0
	quit()
