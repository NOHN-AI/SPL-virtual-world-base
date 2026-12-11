extends SceneTree
## 一次性诊断：把指定区域的场值与算出来的地表色打出来，
## 用来判断"画面发白"到底是哪一层色带在触发，而不是靠看图猜。
## 运行： Godot --headless --path . --script res://tools/probe_surface.gd

const TW := preload("res://scripts/terrain_world.gd")


func _initialize() -> void:
	var tw = TW.new()
	tw.build([Vector2(-14.0, -10.0), Vector2(12.0, -16.0), Vector2(4.0, 14.0)],
		"res://assets/terrain3d.gdshader")
	var f = tw.field
	var grid: int = f.GRID
	var cell: float = f.CELL
	var half: float = f.WORLD_M * 0.5

	print("STATS %s" % JSON.stringify(tw.stats))
	for spot in [Vector2(0, 0), Vector2(6, -14), Vector2(0, -40), Vector2(0, -84), Vector2(60, 0)]:
		var gx := clampi(int(floor((spot.x + half) / cell)), 0, grid - 1)
		var gy := clampi(int(floor((spot.y + half) / cell)), 0, grid - 1)
		var i := gy * grid + gx
		var hv := float(f.h[i])
		var wv := float(f.w[i])
		var rv := float(f.r[i])
		var rockf := smoothstep(0.52, 0.80, hv)
		var snow := smoothstep(0.78, 0.93, hv) * smoothstep(0.30, 0.62, rockf)
		var rock := smoothstep(0.10, 0.55, rockf)
		var c: Color = tw._color_for(hv, wv, rv, float((gx + gy) % 2),
			sqrt(spot.x * spot.x + spot.y * spot.y) / half)
		print("SPOT (%.0f,%.0f) h=%.3f w=%.3f r=%.3f | rock=%.2f snow=%.2f | 色=(%.2f,%.2f,%.2f) 面=%s 阻挡=%s" % [
			spot.x, spot.y, hv, wv, rv, rock, snow, c.r, c.g, c.b,
			f.surface(spot), f.is_blocked(spot)])

	# 附近 5x5 采样，看白斑是不是局部高程鼓包
	var spot := Vector2(6, -14)
	var bx := clampi(int(floor((spot.x + half) / cell)), 0, grid - 1)
	var by := clampi(int(floor((spot.y + half) / cell)), 0, grid - 1)
	print("--- 沿视线 x=6 从 z=-14 往北每 4 m 一点 ---")
	for k in range(20):
		var p := Vector2(6.0, -14.0 - 4.0 * float(k))
		var gxx := clampi(int(floor((p.x + half) / cell)), 0, grid - 1)
		var gyy := clampi(int(floor((p.y + half) / cell)), 0, grid - 1)
		var ii := gyy * grid + gxx
		var hh := float(f.h[ii])
		var ww := float(f.w[ii])
		var rr := float(f.r[ii])
		var rf := smoothstep(0.52, 0.80, hh)
		var sn := smoothstep(0.78, 0.93, hh) * smoothstep(0.30, 0.62, rf)
		var cc: Color = tw._color_for(hh, ww, rr, float((gxx + gyy) % 2),
			sqrt(p.x * p.x + p.y * p.y) / half)
		print("RAY z=%6.1f h=%.3f rockf=%.2f snow=%.2f col=(%.2f,%.2f,%.2f) 面=%s 挡=%s" % [
			p.y, hh, rf, sn, cc.r, cc.g, cc.b, f.surface(p), f.is_blocked(p)])
	print("--- 按半径分带的岩/雪占比 ---")
	for ring in [10, 20, 30, 40, 50, 60, 74, 90, 110]:
		var tot := 0
		var rocky := 0
		var snowy := 0
		for gy3 in grid:
			for gx3 in grid:
				var px := -half + (float(gx3) + 0.5) * cell
				var pz := -half + (float(gy3) + 0.5) * cell
				var rr2 := sqrt(px * px + pz * pz)
				if rr2 > float(ring):
					continue
				tot += 1
				var hv3 := float(f.h[gy3 * grid + gx3])
				# 雪必须和 terrain_world._color_for 用同一条公式（含半径条件），
				# 否则这里的百分比会和画面上看到的对不上
				var rf3 := smoothstep(0.52, 0.80, hv3)
				var rn3 := rr2 / half
				if hv3 >= 0.78 and smoothstep(0.30, 0.62, rf3) * smoothstep(0.50, 0.80, rn3) > 0.5:
					snowy += 1
				elif hv3 >= 0.52:
					rocky += 1
		if tot > 0:
			print("RING r<=%3d m  格数=%5d  岩=%.1f%%  雪=%.1f%%  绿=%.1f%%" % [
				ring, tot, 100.0 * rocky / tot, 100.0 * snowy / tot,
				100.0 * float(tot - rocky - snowy) / float(tot)])
	quit()
