class_name Terrain
## 地形内核 —— 高山、丘陵、溪流、水潭、道路的**唯一权威源**
## =============================================================================
## 为什么要这一层：原来地貌全写在 `ground.gdshader` 里（解析式 fbm），
## 而碰撞/减速用的水塘参数 `POND_C/POND_R` 又单独写在 `main.gd` 里，
## 两边靠人肉对齐——数值一改，就会出现"看到的山和撞到的山不是同一座"。
##
## 现在：本文件一次性烘出三张场（高程 / 水体 / 路面），
##   · shader 采样同一张纹理来画地；
##   · 碰撞、减速、脚步材质、NPC 游走目标 全部查同一份数组。
##
## 与渲染层解耦：本文件只产数据，2D 用纹理、3D 可以直接拿 height_at 建网格。
##
## 确定性：整数哈希 + 固定分级，无 randf、无时间参与，同参数必得同地形。
## 类型纪律：全场用 PackedFloat32Array / PackedVector2Array，不用 Array of Array
## （后者取值是 Variant，Godot 4 的 `:=` 推断会直接编译失败）。

const WORLD_M := 240.0        # 世界边长（米）：±120 m，四周由环形山脉收边
const GRID := 192             # 场分辨率：1 cell = 1.25 m
const CELL := WORLD_M / float(GRID)

const MTN_RING := 0.62        # 距中心超过这个比例开始抬升成山（替代原来的硬切边界）
const SLOPE_BLOCK := 0.115    # 相邻格高差超过此值 = 陡壁，走不上去
const DEEP_WATER := 0.55      # 水体场超过此值 = 深水（阻挡；浅滩只减速）

var h: PackedFloat32Array = PackedFloat32Array()    # 高程 0..1（行优先）
var w: PackedFloat32Array = PackedFloat32Array()    # 水体 0..1
var r: PackedFloat32Array = PackedFloat32Array()    # 路面 0..1（>0.85 石板，>0.25 土路）

var _stream: PackedVector2Array = PackedVector2Array()
var _road_pairs: PackedVector2Array = PackedVector2Array()   # 展平的线段端点对
var _pond_c: PackedVector2Array = PackedVector2Array()
var _pond_r: PackedFloat32Array = PackedFloat32Array()
var _plaza_r := 7.1
var _ready_ok := false


# ---------------------------------------------------------------- 噪声

static func _hash2(ix: int, iy: int, seed: int) -> float:
	var n := ix * 374761393 + iy * 668265263 + seed * 1442695041
	n = (n ^ (n >> 13)) * 1274126177
	n = n ^ (n >> 16)
	return float(n & 0x7fffffff) / 1073741823.0


static func _vnoise(p: Vector2, seed: int) -> float:
	var x0 := int(floor(p.x)); var y0 := int(floor(p.y))
	var fx := p.x - float(x0);  var fy := p.y - float(y0)
	var ux := fx * fx * (3.0 - 2.0 * fx)
	var uy := fy * fy * (3.0 - 2.0 * fy)
	var a := _hash2(x0, y0, seed)
	var b := _hash2(x0 + 1, y0, seed)
	var c := _hash2(x0, y0 + 1, seed)
	var d := _hash2(x0 + 1, y0 + 1, seed)
	return lerp(lerp(a, b, ux), lerp(c, d, ux), uy)


static func _fbm(p: Vector2, oct: int, seed: int) -> float:
	var v := 0.0; var amp := 0.5; var f := 1.0; var norm := 0.0
	for i in oct:
		v += amp * _vnoise(p * f, seed + i * 7)
		norm += amp
		amp *= 0.5
		f *= 2.0
	return v / norm


static func _ridged(p: Vector2, oct: int, seed: int) -> float:
	var v := 0.0; var amp := 0.5; var f := 1.0; var norm := 0.0
	for i in oct:
		var n := absf(_vnoise(p * f, seed + i * 11) * 2.0 - 1.0)
		v += amp * (1.0 - n)
		norm += amp
		amp *= 0.5
		f *= 2.1
	return v / norm


# ---------------------------------------------------------------- 几何

static func _dist_seg(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var l2 := ab.length_squared()
	if l2 < 0.0001:
		return p.distance_to(a)
	var t := clampf((p - a).dot(ab) / l2, 0.0, 1.0)
	return p.distance_to(a + ab * t)


static func _pairs(pts: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in range(pts.size() - 1):
		out.append(pts[i]); out.append(pts[i + 1])
	return out


# ---------------------------------------------------------------- 烘焙

## anchors：建筑点位（米制），道路主动连过去
func bake(anchors: Array, seed: int = 20261205, plaza_r: float = 7.1) -> void:
	_plaza_r = plaza_r

	# ---- 溪流：从北山出发，蛇行穿镇，注入南界 ----
	_stream = PackedVector2Array()
	var steps := 26
	for i in steps:
		var t := float(i) / float(steps - 1)
		var y := -112.0 + t * 226.0
		var x := sin(t * TAU * 1.35) * 26.0 + (0.5 - _vnoise(Vector2(t * 4.0, 3.7), seed)) * 22.0
		_stream.append(Vector2(x, y))
	var stream_pairs := _pairs(_stream)

	# ---- 水潭：镇东一个（沿用旧 POND 位置，手感不跳变）+ 溪尾一个 ----
	_pond_c = PackedVector2Array([Vector2(6.5, -7.5), _stream[steps - 1] + Vector2(6.0, 8.0)])
	_pond_r = PackedFloat32Array([3.6, 6.2])

	# ---- 道路：放射到每栋房 + 两条主街 ----
	var pts := PackedVector2Array()
	for i in anchors.size():
		var a: Vector2 = anchors[i]
		pts.append(Vector2.ZERO); pts.append(a)
	pts.append(Vector2(-16.0, -9.0)); pts.append(Vector2(16.0, -4.0))
	pts.append(Vector2(14.0, -2.0));  pts.append(Vector2(13.0, 12.0))
	_road_pairs = pts

	var n := GRID * GRID
	h.resize(n); w.resize(n); r.resize(n)
	for gy in GRID:
		for gx in GRID:
			var wp := Vector2(-WORLD_M * 0.5 + (float(gx) + 0.5) * CELL,
				-WORLD_M * 0.5 + (float(gy) + 0.5) * CELL)
			var idx := gy * GRID + gx
			h[idx] = _height_at_world(wp, seed)
			w[idx] = _water_at_world(wp, stream_pairs)
			r[idx] = _road_at_world(wp)
	_ready_ok = true


func _height_at_world(p: Vector2, seed: int) -> float:
	var q := p / 26.0
	var base := _fbm(q, 4, seed) * 0.34
	var massif := pow(maxf(0.0, _ridged(q * 0.55, 4, seed + 91) - 0.42) / 0.58, 1.6) * 0.55
	var d := p.length() / (WORLD_M * 0.5)
	var ring := smoothstep(MTN_RING, 0.98, d)
	var ring_m := ring * (0.55 + 0.45 * _ridged(q * 0.8, 3, seed + 33))
	return clampf(0.10 + base + massif + ring_m, 0.0, 1.0)


func _water_at_world(p: Vector2, stream_pairs: PackedVector2Array) -> float:
	var best := 1e9
	var proj_t := 0.0
	for i in range(0, stream_pairs.size() - 1, 2):
		var a: Vector2 = stream_pairs[i]
		var b: Vector2 = stream_pairs[i + 1]
		var dd := _dist_seg(p, a, b)
		if dd < best:
			best = dd
			var ab := b - a
			proj_t = clampf((p - a).dot(ab) / maxf(ab.length_squared(), 0.0001), 0.0, 1.0)
	var width := 0.85 + 2.35 * proj_t          # 上游窄、下游宽
	var stream := 1.0 - smoothstep(width * 0.55, width, best)
	var pond := 0.0
	for k in _pond_c.size():
		var dc := p.distance_to(_pond_c[k])
		pond = maxf(pond, 1.0 - smoothstep(_pond_r[k] * 0.80, _pond_r[k], dc))
	return clampf(maxf(stream, pond), 0.0, 1.0)


func _road_at_world(p: Vector2) -> float:
	# 编码：石板广场 = 1.0，土路 = 0.6，其余 0（shader 与 surface() 共用这两个档）
	var plaza := 1.0 - smoothstep(_plaza_r, _plaza_r + 1.1, p.length())
	var best := 1e9
	for i in range(0, _road_pairs.size() - 1, 2):
		best = minf(best, _dist_seg(p, _road_pairs[i], _road_pairs[i + 1]))
	var road := (1.0 - smoothstep(0.9, 1.7, best)) * 0.6
	return clampf(maxf(plaza, road), 0.0, 1.0)


## Bake the routed streets into the same field used by rendering and surface queries.
## The caller supplies the final walkable cells after placing buildings and landmarks.
func paint_village_roads(route: PackedByteArray, walkable: PackedByteArray) -> void:
	r.fill(0.0)
	for i in r.size():
		if walkable[i] == 0:
			continue
		var x := i % GRID
		var z := floori(float(i) / GRID)
		var p := (Vector2(x, z) + Vector2(0.5, 0.5)) * CELL - Vector2.ONE * WORLD_M * 0.5
		var plaza := 1.0 - smoothstep(_plaza_r, _plaza_r + 1.1, p.length())
		var road := 0.0
		if route[i] != 0:
			road = 0.6
		elif ((x > 0 and route[i - 1] != 0) or (x + 1 < GRID and route[i + 1] != 0)
				or (z > 0 and route[i - GRID] != 0) or (z + 1 < GRID and route[i + GRID] != 0)):
			road = 0.3
		r[i] = maxf(plaza, road)


# ---------------------------------------------------------------- 查询

func _index(p: Vector2) -> int:
	var gx := clampi(int(floor((p.x + WORLD_M * 0.5) / CELL)), 0, GRID - 1)
	var gy := clampi(int(floor((p.y + WORLD_M * 0.5) / CELL)), 0, GRID - 1)
	return gy * GRID + gx


func height_at(p: Vector2) -> float:
	return h[_index(p)] if _ready_ok else 0.0


func water_at(p: Vector2) -> float:
	return w[_index(p)] if _ready_ok else 0.0


func road_at(p: Vector2) -> float:
	return r[_index(p)] if _ready_ok else 0.0


## 最大邻格高差——判陡壁
func slope_at(p: Vector2) -> float:
	if not _ready_ok:
		return 0.0
	var gx := clampi(int(floor((p.x + WORLD_M * 0.5) / CELL)), 0, GRID - 1)
	var gy := clampi(int(floor((p.y + WORLD_M * 0.5) / CELL)), 0, GRID - 1)
	var v0 := float(h[gy * GRID + gx])
	var m := 0.0
	for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		var nx: int = gx + d.x
		var ny: int = gy + d.y
		if nx < 0 or ny < 0 or nx >= GRID or ny >= GRID:
			continue
		m = maxf(m, absf(float(h[ny * GRID + nx]) - v0))
	return m


func is_blocked(p: Vector2) -> bool:
	return slope_at(p) > SLOPE_BLOCK or water_at(p) > DEEP_WATER


## 脚步材质 / 减速判定：水 > 石板 > 土路 > 岩坡 > 草
func surface(p: Vector2) -> String:
	if water_at(p) > 0.30:
		return "water"
	var rv := road_at(p)
	if rv > 0.85:
		return "stone"
	if rv > 0.25:
		return "dirt"
	if height_at(p) > 0.58:
		return "rock"
	return "grass"


func in_world(p: Vector2) -> bool:
	return absf(p.x) < WORLD_M * 0.5 - 1.0 and absf(p.y) < WORLD_M * 0.5 - 1.0


func bounds() -> Rect2:
	return Rect2(-WORLD_M * 0.5, -WORLD_M * 0.5, WORLD_M, WORLD_M)


func stream_points() -> PackedVector2Array:
	return _stream


## 给 2D shader 用：R=高程 G=水体 B=路面 A=岩雪线
## （3D 侧不走这张图，直接查 height_at 建网格）
func build_texture() -> ImageTexture:
	var img := Image.create(GRID, GRID, false, Image.FORMAT_RGBA8)
	for gy in GRID:
		for gx in GRID:
			var idx := gy * GRID + gx
			var hv := float(h[idx])
			var rock := smoothstep(0.52, 0.80, hv)
			img.set_pixel(gx, gy, Color(hv, float(w[idx]), float(r[idx]), rock))
	return ImageTexture.create_from_image(img)
