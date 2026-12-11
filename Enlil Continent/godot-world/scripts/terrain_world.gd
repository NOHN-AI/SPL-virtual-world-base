extends Node3D
## 地形运行时层：把 shared/terrain.gd 的高度场变成 3D 网格，并对外提供移动查询。
##
## 一个必须先讲清的口径决定：
##   **移动权威 = 地形数据，不是物理碰撞。**
##   terrain.gd 的 SLOPE_BLOCK=0.115 / DEEP_WATER=0.55 是按"每格 1.25 m 的高差"
##   设计的（2D 俯视时代谢出来的规则）。如果 3D 里改成让角色去撞高度场网格，
##   陡度就同时取决于 HEIGHT_SCALE 这个纯视觉参数 —— 看到的山和撞到的山又分家了，
##   正是 terrain.gd 文件头点名要消灭的那个 bug。
##   所以这里：XZ 由 is_blocked()/in_world() 裁决，Y 直接跟 height_at()。
##   物理只负责跳跃的重力，不负责地形阻挡。

const T_SRC := "res://shared/terrain.gd"

## 视觉高度缩放（米）。只影响观感与相机，不影响能不能走 —— 见上面口径说明。
const HEIGHT_SCALE := 60.0
const VILLAGE_RADIUS := 72.0
const OCCUPANCY_PAD := 0.45
const GRID_STEPS := [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1)]

var field                # Terrain 实例（不写 : Object，避免解析期查不到自定义方法）
var grid := 192
var cell := 1.25
var world_m := 240.0
var ground: MeshInstance3D
var water: MeshInstance3D
var stats := {}
var _shader_path := ""

## 建筑占用图层：grid*grid 的 0/1 标记。
## P4 的手搓建筑必须能挡人，但**不能写进 shared/terrain.gd 的权威场** ——
## 那条规矩在本文件头的口径说明和 _color_for 上方注释里都写着。
## 所以这是 3D 侧独立的一层，blocked() 同时查权威场和它。
var occupancy := PackedByteArray()
var occ_cells := 0


func _script_const(name: String) -> Variant:
	return load(T_SRC).get(name)


func build(anchors: Array, shader_path: String) -> void:
	_shader_path = shader_path
	grid = int(_script_const("GRID"))
	cell = float(_script_const("CELL"))
	world_m = float(_script_const("WORLD_M"))
	occupancy.resize(grid * grid)
	occ_cells = 0

	field = load(T_SRC).new()
	var t0 := Time.get_ticks_msec()
	field.bake(anchors)
	var bake_ms := Time.get_ticks_msec() - t0

	ground = MeshInstance3D.new()
	ground.name = "TerrainMesh"
	ground.mesh = _build_mesh(shader_path)
	add_child(ground)

	stats = _measure(bake_ms)
	stats["terrain_tris"] = int(ground.mesh.surface_get_array_index_len(0) / 3)
	stats["terrain_verts"] = ground.mesh.surface_get_array_len(0)


## 高度场 → 索引网格。
## 颜色按**顶点色**烘进去，不采样纹理：build_texture() 的像素行序与 3D UV 原点
## 之间有个方向歧义，从截图判不可靠；直接用 h/w/r 数组算色，数据源只有一个。
## COLOR.a 腾出来当"水量"，给 shader 做水流闪烁。
# 配色与阈值**逐条对齐 shared/ground.gdshader**（2D 客户端已验收的同一份地貌映射），
# 不在这里自创第二套。差别只有：2D 里的 fbm 细节噪声（草簇/岩面纹/接缝）没搬过来，
# 3D 侧先用平色带，细节留给 P4 的贴图与顶点噪声。
const GRASS_DARK := Color(0.416, 0.706, 0.353)
const GRASS_MID := Color(0.573, 0.843, 0.463)
const GRASS_LIGHT := Color(0.714, 0.918, 0.573)
const DIRT_DARK := Color(0.714, 0.596, 0.435)
const DIRT_LIGHT := Color(0.855, 0.749, 0.573)
const WATER_COL := Color(0.310, 0.643, 0.788)
const WATER_EDGE := Color(0.541, 0.816, 0.898)
const ROCK_DARK := Color(0.380, 0.372, 0.412)
const ROCK_LIGHT := Color(0.618, 0.608, 0.648)
const SNOW_COL := Color(0.930, 0.948, 1.000)
const STONE_COL := Color(0.800, 0.780, 0.720)
const STONE_ALT := Color(0.680, 0.660, 0.610)

## 2D 那份色板是"无光照直接显示"的值；3D 里它还要再乘一次光照（环境+太阳最高 ~1.4），
## 向阳坡会直接顶到 1.0 被削成白色（实测：草地 (0.58,0.85,0.47) 在 cam=12 机位整片发白，
## 而场值采样显示那里 rock/snow 都是 0）。所以进 3D 前先把色板压到光照预算内。
const PALETTE_SCALE := 0.62


## rn：到世界中心的归一化半径（0=中心，1=边）。雪线在 3D 侧加了一道半径条件——
## 2D 的公式只看过高程，内陆高鼓包也会过线（实测 r≤30 m 内绿 84.5% 但零星冒白）。
## 这是 3D 侧的视觉决定，**没有改 shared/terrain.gd 的权威场**。
func _color_for(hv: float, wv: float, rv: float, flag: float, rn: float = 0.0) -> Color:
	# 草：2D 用 patch 噪声分深浅，这里先用高程近似同一梯度
	var col := GRASS_DARK.lerp(GRASS_MID, smoothstep(0.28, 0.70, hv * 1.35))
	col = col.lerp(GRASS_LIGHT, smoothstep(0.60, 0.94, hv * 1.35) * 0.60)

	# 岩：rockf 是权威源 build_texture 写进 A 通道的那条线
	var rockf := smoothstep(0.52, 0.80, hv)
	var rk := ROCK_DARK.lerp(ROCK_LIGHT, 0.5)
	col = col.lerp(rk, smoothstep(0.10, 0.55, rockf) * 0.92)

	# 雪：必须同时过高程线和岩层线（2D 就是这么写的，单看高程会满山白）
	var snow := smoothstep(0.78, 0.93, hv) * smoothstep(0.30, 0.62, rockf) * smoothstep(0.50, 0.80, rn)
	col = col.lerp(SNOW_COL, snow)

	# 水：浅水偏亮、深水偏暗
	var wmask := smoothstep(0.28, 0.42, wv)
	var wcol := WATER_EDGE.lerp(WATER_COL, smoothstep(0.35, 0.75, wv))
	col = col.lerp(wcol, wmask)

	# 土路（2D：smoothstep(0.25,0.45,r) 且未到石板档）
	var dirt := smoothstep(0.25, 0.45, rv) * (1.0 - smoothstep(0.80, 0.92, rv))
	col = col.lerp(DIRT_DARK.lerp(DIRT_LIGHT, 0.45), dirt * 0.94)

	# 石板广场 + 路遇水成桥：用交替色读成人工铺装
	if rv > 0.85 or (rv > 0.25 and wv > 0.28):
		col = STONE_COL.lerp(STONE_ALT, flag)
	# alpha 装的是水量通道，不参与缩放
	return Color(col.r * PALETTE_SCALE, col.g * PALETTE_SCALE, col.b * PALETTE_SCALE, wv)


func _build_mesh(shader_path: String) -> ArrayMesh:
	var h: PackedFloat32Array = field.h
	var w: PackedFloat32Array = field.w
	var r: PackedFloat32Array = field.r
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	verts.resize(grid * grid)
	norms.resize(grid * grid)
	cols.resize(grid * grid)
	var half := world_m * 0.5
	for gy in grid:
		for gx in grid:
			var i := gy * grid + gx
			var x := -half + (float(gx) + 0.5) * cell
			var z := -half + (float(gy) + 0.5) * cell
			var hv := float(h[i])
			verts[i] = Vector3(x, hv * HEIGHT_SCALE, z)
			# 解析法线：用左右/上下格高差，避免依赖 SurfaceTool 再算一遍
			var hl := float(h[i - 1]) if gx > 0 else hv
			var hr := float(h[i + 1]) if gx < grid - 1 else hv
			var hu := float(h[i - grid]) if gy > 0 else hv
			var hd := float(h[i + grid]) if gy < grid - 1 else hv
			var k := HEIGHT_SCALE / (2.0 * cell)
			norms[i] = Vector3(-(hr - hl) * k, 1.0, -(hd - hu) * k).normalized()
			var rn := sqrt(x * x + z * z) / half
			var c := _color_for(hv, float(w[i]), float(r[i]), float((gx + gy) % 2), rn)
			c.a = float(w[i])          # 水量塞进 alpha 给 shader
			cols[i] = c

	var idx := PackedInt32Array()
	for gy in range(grid - 1):
		for gx in range(grid - 1):
			var a := gy * grid + gx
			var b := a + 1          # 东邻（+x）
			var c := a + grid       # 南邻（+z）
			var d := c + 1
			# 绕序靠实验定，不靠推演：(a,c,b) 实测出来是"只剩掠射窄带、近处地面整片不见"，
			# 即背面被剔；换成 (a,b,c) 才是正面朝上。Godot 4.7 的前面判定与这里的手算
			# 右手定则不一致，以截图为准。
			idx.append(a); idx.append(b); idx.append(c)
			idx.append(b); idx.append(d); idx.append(c)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_INDEX] = idx

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	var mat := ShaderMaterial.new()
	mat.shader = load(shader_path)
	mesh.surface_set_material(0, mat)
	return mesh


## 数值体检：这些数字直接决定"能不能走"，出问题先看这里
func _measure(bake_ms: int) -> Dictionary:
	var h: PackedFloat32Array = field.h
	var w: PackedFloat32Array = field.w
	var n := h.size()
	var hmin := 1e9
	var hmax := -1e9
	var water_cells := 0
	var deep := 0
	for i in n:
		var hv := float(h[i])
		hmin = minf(hmin, hv)
		hmax = maxf(hmax, hv)
		var wv := float(w[i])
		if wv > 0.30:
			water_cells += 1
		if wv > float(_script_const("DEEP_WATER")):
			deep += 1
	var blocked := 0
	var probe := 0
	var step := maxi(1, int(sqrt(float(n))) / 40)   # 抽样几百个点就够看比例
	var half := world_m * 0.5
	for gy in range(0, grid, step):
		for gx in range(0, grid, step):
			probe += 1
			var p := Vector2(-half + (float(gx) + 0.5) * cell, -half + (float(gy) + 0.5) * cell)
			if field.is_blocked(p):
				blocked += 1

	# 高程分位数 + 各色彩带的实际占比：配色阈值必须按这个定，不能凭手感
	# （4.7 的 PackedFloat32Array 没有 to_array()，用 duplicate+sort，且不能原地排 —— 会打乱场数据）
	var sorted := h.duplicate()
	sorted.sort()
	var pct := func(q: float) -> float:
		return float(sorted[int(clampf(q, 0.0, 0.999) * float(n - 1))])
	var bands := {"grass": 0, "rock": 0, "snow": 0}
	var plaza_cells := 0
	var dirt_cells := 0
	var r: PackedFloat32Array = field.r
	for i in n:
		var hv := float(h[i])
		if hv >= 0.80:
			bands.snow += 1
		elif hv >= 0.46:
			bands.rock += 1
		else:
			bands.grass += 1
		var rv := float(r[i])
		if rv > 0.85:
			plaza_cells += 1
		elif rv > 0.25:
			dirt_cells += 1
	return {
		"bake_ms": bake_ms,
		"cells": n,
		"h_min": hmin, "h_max": hmax,
		"h_p05": pct.call(0.05), "h_p25": pct.call(0.25), "h_p50": pct.call(0.50),
		"h_p75": pct.call(0.75), "h_p90": pct.call(0.90), "h_p99": pct.call(0.99),
		"rise_m": (hmax - hmin) * HEIGHT_SCALE,
		"band_grass_pct": 100.0 * float(bands.grass) / float(n),
		"band_rock_pct": 100.0 * float(bands.rock) / float(n),
		"band_snow_pct": 100.0 * float(bands.snow) / float(n),
		"plaza_pct": 100.0 * float(plaza_cells) / float(n),
		"dirt_pct": 100.0 * float(dirt_cells) / float(n),
		"water_pct": 100.0 * float(water_cells) / float(n),
		"deep_pct": 100.0 * float(deep) / float(n),
		"blocked_pct": 100.0 * float(blocked) / float(maxi(probe, 1)),
		"probe": probe,
	}


# ---------------------------------------------------------------- 查询转发

func ground_y(p: Vector2) -> float:
	return float(field.height_at(p)) * HEIGHT_SCALE


func blocked(p: Vector2) -> bool:
	if bool(field.is_blocked(p)):
		return true
	return _occ_at(p)


func _cell_of(p: Vector2) -> int:
	var half := world_m * 0.5
	var gx := int(floor((p.x + half) / cell))
	var gy := int(floor((p.y + half) / cell))
	if gx < 0 or gy < 0 or gx >= grid or gy >= grid:
		return -1
	return gy * grid + gx


func _occ_at(p: Vector2) -> bool:
	var i := _cell_of(p)
	return i >= 0 and i < occupancy.size() and occupancy[i] != 0


func _cell_center(x: int, z: int) -> Vector2:
	return (Vector2(x, z) + Vector2(0.5, 0.5)) * cell - Vector2.ONE * world_m * 0.5


## A single flood from the plaza gives every reachable building a deterministic route.
## The bounded grid covers the simulation settlement plus a margin for approaches.
func rebuild_village_roads(buildings: Array) -> Dictionary:
	var lo := maxi(0, floori((world_m * 0.5 - VILLAGE_RADIUS) / cell))
	var hi := mini(grid, ceili((world_m * 0.5 + VILLAGE_RADIUS) / cell))
	var walkable := PackedByteArray()
	walkable.resize(grid * grid)
	var origin := -1
	var nearest := INF
	for z in range(lo, hi):
		for x in range(lo, hi):
			var p := _cell_center(x, z)
			if not inside(p) or blocked(p):
				continue
			var i := z * grid + x
			walkable[i] = 1
			var d := p.length_squared()
			if d < nearest:
				nearest = d
				origin = i

	var parents := PackedInt32Array()
	parents.resize(grid * grid)
	parents.fill(-1)
	if origin >= 0:
		var pending := PackedInt32Array([origin])
		var cursor := 0
		parents[origin] = origin
		while cursor < pending.size():
			var i := pending[cursor]
			cursor += 1
			var x := i % grid
			var z := floori(float(i) / grid)
			for step: Vector2i in GRID_STEPS:
				var nx := x + step.x
				var nz := z + step.y
				if nx < lo or nx >= hi or nz < lo or nz >= hi:
					continue
				var next := nz * grid + nx
				if walkable[next] != 0 and parents[next] < 0:
					parents[next] = i
					pending.append(next)

	var route := PackedByteArray()
	route.resize(grid * grid)
	var road_cells := 0
	var reached: Array[String] = []
	var unreachable: Array[String] = []
	for building: Dictionary in buildings:
		var entrance := _approach_cell(building, parents)
		if entrance < 0:
			unreachable.append(String(building["name"]))
			continue
		reached.append(String(building["name"]))
		var cursor := entrance
		while route[cursor] == 0:
			route[cursor] = 1
			road_cells += 1
			if cursor == origin:
				break
			cursor = parents[cursor]

	field.paint_village_roads(route, walkable)
	ground.mesh = _build_mesh(_shader_path)
	var spawn := Vector2.ZERO
	if origin >= 0:
		spawn = _cell_center(origin % grid, floori(float(origin) / grid))
	return {"spawn": spawn, "spawn_found": origin >= 0, "road_cells": road_cells,
		"reached": reached, "unreachable": unreachable}


## Look for a reachable cell just outside the same footprint used for collision.
func _approach_cell(building: Dictionary, parents: PackedInt32Array) -> int:
	var source: Vector3 = building["pos"]
	var center := Vector2(source.x, source.z)
	var half: Vector2 = building["blocked_half"]
	var search := half + Vector2.ONE * cell * 2.0
	var edge := world_m * 0.5
	var x0 := maxi(0, floori((center.x - search.x + edge) / cell))
	var z0 := maxi(0, floori((center.y - search.y + edge) / cell))
	var x1 := mini(grid - 1, floori((center.x + search.x + edge) / cell))
	var z1 := mini(grid - 1, floori((center.y + search.y + edge) / cell))
	var chosen := -1
	var nearest := INF
	for z in range(z0, z1 + 1):
		for x in range(x0, x1 + 1):
			var i := z * grid + x
			if parents[i] < 0:
				continue
			var p := _cell_center(x, z)
			var gap := ((p - center).abs() - half).max(Vector2.ZERO)
			if gap.length_squared() > cell * cell * 4.0:
				continue
			var score := gap.length_squared() + p.length_squared() * 0.001
			if score < nearest:
				nearest = score
				chosen = i
	return chosen


func street_within(p: Vector2, radius: float) -> bool:
	var edge := world_m * 0.5
	var x0 := maxi(0, floori((p.x - radius + edge) / cell))
	var z0 := maxi(0, floori((p.y - radius + edge) / cell))
	var x1 := mini(grid - 1, floori((p.x + radius + edge) / cell))
	var z1 := mini(grid - 1, floori((p.y + radius + edge) / cell))
	for z in range(z0, z1 + 1):
		for x in range(x0, x1 + 1):
			if field.r[z * grid + x] > 0.25:
				return true
	return false


## 把一块矩形标成不可通行。center 是世界米制 (x,z)，wh 是 (宽, 深)。
## 返回**新增**格数，方便上层核对"这栋房子到底挡了几格"。
## pad 是给墙体外沿留的余量：不留的话玩家胶囊半径 0.4 m 会贴进几何体里。
func mark_blocked_rect(center: Vector2, wh: Vector2, pad := OCCUPANCY_PAD) -> int:
	if occupancy.size() != grid * grid:
		return 0
	var half := world_m * 0.5
	var gx0 := maxi(0, int(floor((center.x - wh.x * 0.5 - pad + half) / cell)))
	var gx1 := mini(grid - 1, int(floor((center.x + wh.x * 0.5 + pad + half) / cell)))
	var gy0 := maxi(0, int(floor((center.y - wh.y * 0.5 - pad + half) / cell)))
	var gy1 := mini(grid - 1, int(floor((center.y + wh.y * 0.5 + pad + half) / cell)))
	var added := 0
	for gy in range(gy0, gy1 + 1):
		for gx in range(gx0, gx1 + 1):
			var i := gy * grid + gx
			if occupancy[i] == 0:
				occupancy[i] = 1
				added += 1
	occ_cells += added
	return added


## 清空占用图层。建筑表由服务端权威下发、会增删，所以 mark 只能加、
## 重建前必须能归零 —— 否则拆掉的房子会留下一片永久不可走的格子。
func clear_occupancy() -> void:
	occupancy.fill(0)
	occ_cells = 0


func inside(p: Vector2) -> bool:
	return bool(field.in_world(p))


func surface(p: Vector2) -> String:
	return String(field.surface(p))
