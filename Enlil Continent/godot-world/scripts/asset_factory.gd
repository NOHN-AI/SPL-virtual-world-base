extends RefCounted
## 程序化地图资产：建筑与道具，全部由基本几何体拼装，单一 ArrayMesh、单 draw call。
##
## 为什么先手搓：图生 3D 通道当时被三件事同时卡着（AWS GPU 配额停在 CASE_OPENED、
## Vultr 账号月度限额低于 A40 的 $1,250 投影价、scnet 智能体的控件在跨源 iframe 里
## 且浏览器面板未开）。地图不能跟着停摆。
##
## 四条设计约束：
## 1. **绕序不推演**。`Parts.add()` 把 `PrimitiveMesh.surface_get_arrays(0)` 的索引数组
##    原样复制、只做偏移，基本体自带的正确绕序不会被手算破坏。
##    （`PrimitiveMesh.create_arrays()` 在 4.7.2 实测**不存在**，但不渲染直接
##     `surface_get_arrays(0)` 就能拿到非空数组。）
## 2. **色板与高度不写第二份**。逐类型取自 `demo/virtual_world.py` 的 `BUILDING_STYLE`
##    （权威表）。第一版这里只有一套 ROOF/PLASTER 给 5 种建筑共用，于是俯视里
##    五栋全是同一种灰粉、彼此分不清 —— 而 2D 侧 library 是紫、garden 是绿、
##    workshop 是深棕。漂移检查见 `tools/check_building_style.py`。
## 3. **PALETTE_SCALE 从 terrain_world.gd 读**，不在这里重抄。
## 4. **GLB 优先**。main.gd 先找 `res://assets/buildings/<kind>.glb`，找到就用它，
##    找不到才回落本文件。图生 3D 通道打通后直接丢文件替换，代码不用改。

## 与 terrain_world.gd 同一决策的同一个常量（单一来源）
const _TW := preload("res://scripts/terrain_world.gd")

## 逐类型外观。**数值必须与 demo/virtual_world.py 的 BUILDING_STYLE 逐项相等**，
## 存成 0-255 整数数组就是为了两边能被脚本直接比对，而不是靠人肉对齐。
const STYLE := {
	"house":    {"h_px": 34, "top": [216, 118, 106], "wall": [226, 170, 132]},
	"market":   {"h_px": 26, "top": [218, 150,  78], "wall": [240, 198, 142]},
	"workshop": {"h_px": 26, "top": [180, 142, 110], "wall": [152, 120,  94]},
	"garden":   {"h_px": 18, "top": [130, 198, 112], "wall": [152, 192, 132]},
	"library":  {"h_px": 32, "top": [140, 120, 202], "wall": [122, 104, 178]},
}

## 2D 的 h 是像素，3D 要米。这条换算和 terrain 的 HEIGHT_SCALE 同性质：
## **纯视觉标尺，权威的是比例关系**（house 最高、garden 最矮），不是绝对值。
const H_SCALE := 0.09

## 景观件外观表。**这张表里的类型服务端不认识** —— `virtual_world.py` 的
## `BUILDING_STYLE` 只有 house/market/workshop/garden/library 五类，
## 初始建筑的 `rng.choice` 也只在那五类里选。所以：
##   · church / well / bridge / grave 目前是**客户端地标**（和马车 landmark 同一类）；
##   · 教堂有"任务点"语义，最终应该进服务端类型表 —— 但那会改变 rng.choice 的结果分布，
##     也就是**改 state_hash()**，属世界语义变更，要单独决策，不能顺手加。
## 数值格式与 STYLE 一致（0-255 整数数组），将来登记进服务端时可以直接被
## check_building_style.py 校验。
const STYLE_SCENERY := {
	"church": {"h_px": 46, "top": [104, 112, 150], "wall": [206, 198, 178]},
	"well":   {"h_px": 14, "top": [150, 120,  90], "wall": [156, 154, 150]},
	"bridge": {"h_px": 12, "top": [140, 138, 134], "wall": [168, 166, 160]},
	"grave":  {"h_px": 10, "top": [132, 130, 128], "wall": [176, 174, 170]},
	"windmill":   {"h_px": 58, "top": [120, 100,  86], "wall": [198, 186, 164]},
	"watchtower": {"h_px": 66, "top": [112, 116, 132], "wall": [172, 170, 164]},
	"millstone":  {"h_px": 16, "top": [150, 120,  90], "wall": [150, 148, 144]},
	# 你要的是"牌坊"。但这个世界的美术口径是**西欧村落**（你先前点名要西欧式房屋与教堂），
	# 中式牌楼放进去就是两套传统混一层。所以这里做的是它的对应物：**石拱门界标**
	# （双柱 + 楣梁 + 中央额坊 + 两侧望柱），语义一样（村口标识），形制属于同一套。
	# 额坊上**不放任何文字** —— 实测过文字会被图生 3D 烤进模型，而我们这里是几何，
	# 但同理：一旦加了字形就有第二套"标识"口径。
	"archway":    {"h_px": 44, "top": [146, 142, 136], "wall": [192, 188, 180]},
}

## glb 建筑**实测**占地（含 glTF 节点上的缩放）。与上面的 `FOOT` 分开，原因：
##
## `FOOT` 是给**程序化兜底**填的，程序化 builder 按它建模，自洽；
## 但 `assets/buildings/*.glb` 换上来之后，实测尺寸和它对不上，最离谱的是 library ——
## glb 实际 3.94 × 5.00，而 FOOT 写 6.4 × 5.0（宽 62%）。
## 台基按 FOOT×1.15 铺，就是用 7.4 m 的台托 3.9 m 的楼，俯视必然是一片灰台
## （`logs/p33_buildings_top.png`）。占用、找位半径也跟着虚胖，村落被撑稀。
##
## 数据来源：解析 glb 的 POSITION accessor 极值 × node.scale，逐个量出来的：
##   house 4.04×4.00 高3.07 / market 4.43×3.80 高3.38 / library 3.94×5.00 高4.55
##   workshop 4.11×4.20 高3.16 / garden 4.56×4.60 高3.41
## 换新 glb 时必须重量 —— 这份表和模型不同步，就会重演同一种虚胖。
const FOOT_GLB := {
	"house": Vector2(4.04, 4.00),
	"market": Vector2(4.43, 3.80),
	"library": Vector2(3.94, 5.00),
	"workshop": Vector2(4.11, 4.20),
	"garden": Vector2(4.56, 4.60),
}

static func foot_imported(kind: String) -> Vector2:
	return FOOT_GLB.get(kind, foot_for(kind))


## 建筑占地（米）。**这张表是唯一来源**：`_house/_market/...` 里的 w/d 从这里读，
## `main.gd` 的占用矩形和地形拟合裙板也从这里读（AF.foot_for）。
## 之前 main.gd 自己有一份同名 FOOT，两边数值靠人肉对齐 —— 和 `ground.gdshader`
## 文件头点名的"水塘参数两边各写一份"是同一类隐患。
const FOOT := {
	"house": Vector2(5.0, 4.0),
	"market": Vector2(5.4, 3.8),
	"library": Vector2(6.4, 5.0),
	"workshop": Vector2(5.2, 4.2),
	"garden": Vector2(4.6, 4.6),
	# 景观件。bridge 的 foot 是**桥面投影**，拱脚落在两岸，所以 X 给到 9 m。
	"church": Vector2(9.0, 6.0),
	"well": Vector2(2.2, 2.2),
	"bridge": Vector2(9.0, 3.0),
	"grave": Vector2(3.2, 2.4),
	"windmill": Vector2(5.0, 5.0),
	"watchtower": Vector2(4.4, 4.4),
	"millstone": Vector2(2.4, 2.4),
	# archway 的 foot 是**整体投影**，但它故意不写占用 —— 门洞必须能走过去，
	# 占位由 main.gd 按两根柱脚分别标（见 SCENERY_PIER）。
	"archway": Vector2(6.6, 1.6),
}


static func foot_for(kind: String) -> Vector2:
	return FOOT.get(kind, Vector2(5.0, 5.0))


## 裙板比楼体大一圈的系数。**只在这里定义一次**：
## `make()` 用它算裙板尺寸，`main.gd` 用它算"这块地能不能放"的检查半径。
## 两边各写一个 1.15 的话，改一边就会让"检查的范围"和"实际占的范围"分家 ——
## 正是本项目反复踩的那类 bug。
const SKIRT_INFLATE := 1.15

## 建筑共用的次要构件色。这些不随类型变，所以不进 STYLE 表。
const STONE := Color(0.62, 0.60, 0.56)
const STONE_DARK := Color(0.50, 0.48, 0.45)
const TIMBER := Color(0.45, 0.31, 0.20)
const DOOR := Color(0.42, 0.28, 0.17)
const WINDOW := Color(0.98, 0.83, 0.45)
const BARK := Color(0.40, 0.30, 0.22)
const LEAF := Color(0.42, 0.72, 0.36)
const LEAF_DARK := Color(0.28, 0.58, 0.30)
const ROCK_G := Color(0.60, 0.60, 0.63)
const METAL := Color(0.55, 0.57, 0.62)
const EMBER := Color(0.95, 0.45, 0.18)
const DIRT := Color(0.72, 0.60, 0.44)
## 井水/池水的面。故意不做折射 —— 世界里的水权威是 terrain 的水体格，
## 这里只是一块深色圆片，表示"井里有水"，不是第二个水体系统。
const WATER := Color(0.18, 0.34, 0.46)
const LEAD := Color(0.42, 0.44, 0.50)
const CANVAS := Color(0.86, 0.80, 0.66)

const KINDS := ["house", "market", "library", "workshop", "garden",
	"pine", "oak", "bush", "rock",
	"church", "well", "bridge", "grave",
	"windmill", "watchtower", "millstone", "archway"]


## 解析后的单类型外观
class Style extends RefCounted:
	var roof := Color(0.8, 0.4, 0.3)
	var wall := Color(0.9, 0.86, 0.74)
	var h := 2.6


static func style_for(kind: String) -> Style:
	var s := Style.new()
	var d: Dictionary = STYLE.get(kind, {})
	if d.is_empty():
		# 景观件（教堂/水井/桥/墓碑）**不在服务端权威表里**，所以单独一张表。
		# 故意不塞进 STYLE：那样 tools/check_building_style.py 会报
		# "[EXTRA] 3D 侧多出类型"，而那个报错是有意义的 —— 它守的就是"两边不漂移"。
		# 把没在服务端登记过的类型混进 STYLE，等于为了跑绿而把警报器拆掉。
		d = STYLE_SCENERY.get(kind, {})
	if d.is_empty():
		return s
	var t: Array = d["top"]
	var w: Array = d["wall"]
	s.roof = Color(t[0] / 255.0, t[1] / 255.0, t[2] / 255.0)
	s.wall = Color(w[0] / 255.0, w[1] / 255.0, w[2] / 255.0)
	s.h = float(d["h_px"]) * H_SCALE
	return s


## 部件累加器。索引只做偏移，不改顺序 —— 这是绕序安全的唯一保证。
class Parts extends RefCounted:
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	var idx := PackedInt32Array()
	var scale := 1.0

	func _c(col: Color) -> Color:
		return Color(col.r * scale, col.g * scale, col.b * scale, 1.0)

	func add(mesh: Mesh, xf: Transform3D, col: Color) -> void:
		var arr: Array = mesh.surface_get_arrays(0)
		var av: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var an: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
		var ai: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		var base := verts.size()
		for k in av.size():
			verts.append(xf * av[k])
			norms.append((xf.basis * an[k]).normalized())
			cols.append(_c(col))
		if ai.size() > 0:
			for k in ai.size():
				idx.append(base + ai[k])
		else:
			for k in av.size():
				idx.append(base + k)

	func box(size: Vector3, pos: Vector3, col: Color, rot: Vector3 = Vector3.ZERO) -> void:
		var m := BoxMesh.new()
		m.size = size
		add(m, Transform3D(Basis.from_euler(rot), pos), col)

	func cyl(r: float, h: float, pos: Vector3, col: Color, radial := 6, rot := Vector3.ZERO) -> void:
		var m := CylinderMesh.new()
		m.top_radius = r
		m.bottom_radius = r
		m.height = h
		m.radial_segments = radial
		m.rings = 1
		add(m, Transform3D(Basis.from_euler(rot), pos), col)

	## 上下不同半径的台体。风车塔、瞭望塔必须是这个，用等高圆柱堆出来读成水管。
	func taper(r_bot: float, r_top: float, h: float, pos: Vector3, col: Color, radial := 10) -> void:
		var m := CylinderMesh.new()
		m.top_radius = r_top
		m.bottom_radius = r_bot
		m.height = h
		m.radial_segments = radial
		m.rings = 1
		add(m, Transform3D(Basis.IDENTITY, pos), col)

	func cone(r: float, h: float, pos: Vector3, col: Color, radial := 6) -> void:
		var m := CylinderMesh.new()
		m.top_radius = 0.0
		m.bottom_radius = r
		m.height = h
		m.radial_segments = radial
		m.rings = 1
		add(m, Transform3D(Basis.IDENTITY, pos), col)

	func blob(rx: float, ry: float, rz: float, pos: Vector3, col: Color, seg := 6, rings := 4) -> void:
		var m := SphereMesh.new()
		m.radius = 1.0
		m.height = 2.0
		m.radial_segments = seg
		m.rings = rings
		var b := Basis.IDENTITY.scaled(Vector3(rx, ry, rz))
		add(m, Transform3D(b, pos), col)

	func bounds_xz() -> Vector4:
		## 已累加顶点在本地 XZ 上的包围盒 (min_x, min_z, max_x, max_z)。
		## 地基裙板按它取范围，不按 main.gd 的 FOOT —— market 的前伸摊位、
		## library 的台阶和门廊立柱都伸到 FOOT 之外，只铺 FOOT 会留下悬空柱子。
		var lo := Vector2(INF, INF)
		var hi := Vector2(-INF, -INF)
		for v in verts:
			lo.x = minf(lo.x, v.x)
			lo.y = minf(lo.y, v.z)
			hi.x = maxf(hi.x, v.x)
			hi.y = maxf(hi.y, v.z)
		return Vector4(lo.x, lo.y, hi.x, hi.y)

	## toon 配方**只写这一份**：手搓件（下面的 to_mesh）和外部 CC0 件
	## （main.gd 走 AF.Parts.base_material）都从这里取，否则两边会各自漂移成两种"卡通"。
	## 它是 Parts 的静态方法而不是模块级函数 —— GDScript 的内嵌类**看不到**外层脚本的
	## 函数名，写成模块级会在 to_mesh 里报"函数找不到"。
	static func base_material(toon_mode: int) -> StandardMaterial3D:
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
		if toon_mode == 1:
			mat.diffuse_mode = BaseMaterial3D.DIFFUSE_TOON
			mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
			mat.roughness = 0.95
		elif toon_mode == 2:
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED if toon_mode == 2 else BaseMaterial3D.CULL_BACK
		return mat

	func to_mesh(toon_mode: int) -> ArrayMesh:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = norms
		arrays[Mesh.ARRAY_COLOR] = cols
		arrays[Mesh.ARRAY_INDEX] = idx
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var mat := base_material(toon_mode)
		mat.vertex_color_use_as_albedo = true
		mesh.surface_set_material(0, mat)
		return mesh


## ---------------------------------------------------------------- NPC 配件
## 图生 3D 路线对 NPC 作废：清单 4.1 已判定 8 张立绘全部不合格
## （7 张贴边 15~56%，npc_guard 还带手持长枪 + 枪尖裁切 + 披风拖地）。
## 这里改为手搓「标志性配件」，挂到现有 npc_male/npc_female 上 ——
## 那两套带 52 骨骼 + 4 组动画，不能为了换外观把动画丢掉。
## 每个原型只给 1~2 件高辨识度标志物，控制在 50~150 面，
## 24 NPC 同屏时配件总量仍在千面级。
## 坐标基准：角色高 1.88 m、脚底在 y=0（character.gd 的 _fit_ground 保证）。
const CLOTH_DARK := Color(0.30, 0.28, 0.34)
const CLOTH_RED := Color(0.66, 0.28, 0.26)
const CLOTH_BLUE := Color(0.32, 0.40, 0.58)
const CLOTH_CREAM := Color(0.86, 0.80, 0.66)
const LEATHER := Color(0.46, 0.34, 0.24)
const PAPER := Color(0.90, 0.88, 0.80)
const HAIR_WHITE := Color(0.88, 0.88, 0.86)

## 8 个 NPC 原型（顺序与清单 03_npc 一致）
const NPC_ROLES := [
	"boy", "elder", "farmer", "guard",
	"merchant", "scholar", "smith", "villager",
]

## 返回该原型的配件网格；无配件返回 null。
## 全部基于 Parts 原语，颜色乘 PALETTE_SCALE，与手搓件同一套卡通色。
static func npc_accessory(role: String) -> ArrayMesh:
	var p := Parts.new()
	p.scale = _TW.PALETTE_SCALE
	match role:
		"boy":
			# 少年：一顶紧贴的深色短发帽（模型本身是成人比例，靠帽子压出年幼感）
			p.blob(0.155, 0.085, 0.155, Vector3(0, 1.822, -0.005), CLOTH_DARK, 8, 5)
		"elder":
			# 长者：木拐杖（右手侧）+ 白须
			p.cyl(0.024, 1.02, Vector3(0.27, 0.51, 0.06), BARK, 6)
			p.blob(0.105, 0.115, 0.055, Vector3(0, 1.585, 0.108), HAIR_WHITE, 7, 4)
		"farmer":
			# 农妇：布围裙 + 菜篮
			p.box(Vector3(0.30, 0.52, 0.03), Vector3(0, 0.74, 0.155), CLOTH_CREAM)
			p.taper(0.115, 0.145, 0.17, Vector3(0.30, 0.80, 0.05), DIRT, 8)
		"guard":
			# 卫兵：头盔（帽碗 + 帽檐）+ 双肩甲。清单 4.1 说武器会与身体融合，
			# 这里索性不碰武器，只做护甲 —— 识别度已经够了。
			p.blob(0.148, 0.108, 0.148, Vector3(0, 1.812, 0), METAL, 8, 5)
			p.cyl(0.190, 0.028, Vector3(0, 1.748, 0.012), METAL, 10)
			p.blob(0.105, 0.070, 0.115, Vector3(0.245, 1.435, 0), METAL, 7, 4)
			p.blob(0.105, 0.070, 0.115, Vector3(-0.245, 1.435, 0), METAL, 7, 4)
		"merchant":
			# 商人：宽檐帽 + 腰侧钱袋
			p.cyl(0.218, 0.022, Vector3(0, 1.766, 0), CLOTH_BLUE, 10)
			p.cyl(0.108, 0.118, Vector3(0, 1.838, 0), CLOTH_BLUE, 8)
			p.blob(0.095, 0.105, 0.075, Vector3(-0.265, 0.86, 0.02), LEATHER, 7, 4)
		"scholar":
			# 学者：方巾帽（平板）+ 腋下夹书
			p.box(Vector3(0.30, 0.035, 0.30), Vector3(0, 1.828, 0), CLOTH_DARK)
			p.box(Vector3(0.175, 0.235, 0.045), Vector3(0.275, 0.885, 0.03), PAPER)
		"smith":
			# 铁匠：深色皮围裙 + 手锤
			p.box(Vector3(0.32, 0.56, 0.03), Vector3(0, 0.71, 0.155), LEATHER)
			p.cyl(0.020, 0.42, Vector3(0.30, 0.72, 0.04), BARK, 6)
			p.box(Vector3(0.13, 0.075, 0.075), Vector3(0.30, 0.945, 0.04), METAL)
		"villager":
			# 村民：素布头巾
			p.blob(0.163, 0.072, 0.163, Vector3(0, 1.815, 0), CLOTH_CREAM, 8, 4)
	if p.verts.is_empty():
		return null
	return p.to_mesh(1)


# ---------------------------------------------------------------- 手搓 NPC 全身模型
## 手搓的 4 个原型（elder / guard / scholar / villager）。
## 图生 3D 只产出了 smith / merchant / farmer / boy 四个职业模型；剩余原型原来只有
## 挂在通用 LOD 上的小配件。这里直接拿 Parts 原语搭全身：不依赖外部 glb/贴图，
## 面数在几百级，和建筑/道具共用同一套 toon 材质。
## 坐标口径与 npc_accessory 一致：脚底 y=0、正面朝 +Z、身高约 1.7~1.9 m。
const HAND_NPC_ROLES := ["elder", "guard", "scholar", "villager"]
const SKIN_TONE := Color(0.90, 0.72, 0.58)
const HAIR_BROWN := Color(0.38, 0.27, 0.18)
const ROBE_GREY := Color(0.48, 0.50, 0.58)
const ROBE_BLUE := Color(0.28, 0.36, 0.60)
const VEST_GREEN := Color(0.34, 0.48, 0.32)
const STRAW := Color(0.74, 0.60, 0.34)
const GOLD := Color(0.82, 0.66, 0.30)

static func _npc_legs(p: Parts, pants: Color, boots: Color) -> void:
	p.box(Vector3(0.165, 0.62, 0.175), Vector3(-0.105, 0.37, 0.0), pants)
	p.box(Vector3(0.165, 0.62, 0.175), Vector3(0.105, 0.37, 0.0), pants)
	p.box(Vector3(0.18, 0.16, 0.27), Vector3(-0.105, 0.08, 0.035), boots)
	p.box(Vector3(0.18, 0.16, 0.27), Vector3(0.105, 0.08, 0.035), boots)

static func _npc_arms(p: Parts, sleeve: Color, hand: Color = SKIN_TONE) -> void:
	var rot_r := Vector3(0.0, 0.0, deg_to_rad(7.0))
	var rot_l := Vector3(0.0, 0.0, deg_to_rad(-7.0))
	p.cyl(0.062, 0.56, Vector3(-0.275, 0.975, 0.0), sleeve, 6, rot_l)
	p.cyl(0.062, 0.56, Vector3(0.275, 0.975, 0.0), sleeve, 6, rot_r)
	p.blob(0.060, 0.075, 0.060, Vector3(-0.31, 0.69, 0.01), hand, 6, 3)
	p.blob(0.060, 0.075, 0.060, Vector3(0.31, 0.69, 0.01), hand, 6, 3)

static func _npc_head(p: Parts, eye_y: float = 1.52) -> void:
	p.cyl(0.060, 0.12, Vector3(0, 1.31, 0), SKIN_TONE, 6)
	p.blob(0.145, 0.16, 0.145, Vector3(0, 1.50, 0), SKIN_TONE, 8, 5)
	p.blob(0.018, 0.024, 0.012, Vector3(-0.055, eye_y, 0.135), CLOTH_DARK, 6, 3)
	p.blob(0.018, 0.024, 0.012, Vector3(0.055, eye_y, 0.135), CLOTH_DARK, 6, 3)

static func _npc_elder(p: Parts) -> void:
	# 长者：灰袍白须 + 木杖，脚底只露鞋尖
	p.box(Vector3(0.17, 0.12, 0.25), Vector3(-0.105, 0.06, 0.04), LEATHER)
	p.box(Vector3(0.17, 0.12, 0.25), Vector3(0.105, 0.06, 0.04), LEATHER)
	p.taper(0.31, 0.225, 0.90, Vector3(0, 0.51, 0), ROBE_GREY, 10)
	p.cyl(0.315, 0.05, Vector3(0, 0.085, 0), CLOTH_CREAM, 10)
	p.taper(0.225, 0.235, 0.40, Vector3(0, 1.07, 0), ROBE_GREY, 8)
	p.cyl(0.245, 0.075, Vector3(0, 0.95, 0), GOLD.darkened(0.35), 8)
	p.box(Vector3(0.46, 0.10, 0.28), Vector3(0, 1.255, -0.02), Color(0.36, 0.38, 0.46))
	_npc_arms(p, ROBE_GREY)
	_npc_head(p)
	p.blob(0.15, 0.085, 0.15, Vector3(0, 1.615, -0.015), HAIR_WHITE, 8, 4)
	p.blob(0.10, 0.115, 0.055, Vector3(0, 1.405, 0.13), HAIR_WHITE, 7, 4)
	p.box(Vector3(0.14, 0.032, 0.045), Vector3(0, 1.465, 0.132), HAIR_WHITE)
	p.cyl(0.025, 1.58, Vector3(0.34, 0.79, 0.06), BARK, 6)
	p.blob(0.055, 0.06, 0.055, Vector3(0.34, 1.60, 0.06), GOLD, 7, 4)

static func _npc_guard(p: Parts) -> void:
	# 卫兵：胸甲红罩袍 + 红缨盔 + 圆盾长矛
	_npc_legs(p, CLOTH_DARK, LEATHER)
	p.box(Vector3(0.15, 0.30, 0.05), Vector3(-0.105, 0.42, 0.095), METAL)
	p.box(Vector3(0.15, 0.30, 0.05), Vector3(0.105, 0.42, 0.095), METAL)
	p.taper(0.215, 0.24, 0.62, Vector3(0, 0.97, 0), METAL, 10)
	p.box(Vector3(0.18, 0.46, 0.035), Vector3(0, 0.98, 0.235), CLOTH_RED)
	p.box(Vector3(0.20, 0.22, 0.035), Vector3(0, 0.70, 0.215), CLOTH_RED)
	p.cyl(0.25, 0.075, Vector3(0, 0.90, 0), LEATHER, 10)
	p.box(Vector3(0.11, 0.09, 0.04), Vector3(0, 0.90, 0.245), GOLD)
	p.blob(0.135, 0.09, 0.14, Vector3(-0.29, 1.23, 0), METAL, 8, 4)
	p.blob(0.135, 0.09, 0.14, Vector3(0.29, 1.23, 0), METAL, 8, 4)
	_npc_arms(p, Color(0.44, 0.46, 0.50))
	p.cyl(0.068, 0.16, Vector3(-0.30, 0.78, 0), METAL, 6, Vector3(0.0, 0.0, deg_to_rad(-7.0)))
	p.cyl(0.068, 0.16, Vector3(0.30, 0.78, 0), METAL, 6, Vector3(0.0, 0.0, deg_to_rad(7.0)))
	_npc_head(p, 1.49)
	p.blob(0.16, 0.10, 0.16, Vector3(0, 1.625, 0), METAL, 10, 5)
	p.cyl(0.19, 0.035, Vector3(0, 1.555, 0.005), METAL, 12)
	p.box(Vector3(0.04, 0.12, 0.035), Vector3(0, 1.47, 0.15), METAL)
	p.box(Vector3(0.055, 0.15, 0.28), Vector3(0, 1.73, -0.02), CLOTH_RED)
	p.cyl(0.26, 0.035, Vector3(-0.36, 0.95, 0.17), METAL, 10, Vector3(PI * 0.5, 0.0, 0.0))
	p.cyl(0.22, 0.055, Vector3(-0.36, 0.95, 0.185), CLOTH_RED, 10, Vector3(PI * 0.5, 0.0, 0.0))
	p.blob(0.065, 0.065, 0.04, Vector3(-0.36, 0.95, 0.225), GOLD, 7, 3)
	p.cyl(0.018, 1.78, Vector3(0.36, 0.89, 0.05), TIMBER, 6)
	p.taper(0.052, 0.006, 0.20, Vector3(0.36, 1.88, 0.05), METAL, 6)

static func _npc_scholar(p: Parts) -> void:
	# 学者：蓝袍 + 方巾帽 + 夹书
	p.box(Vector3(0.17, 0.12, 0.25), Vector3(-0.105, 0.06, 0.04), CLOTH_DARK)
	p.box(Vector3(0.17, 0.12, 0.25), Vector3(0.105, 0.06, 0.04), CLOTH_DARK)
	p.taper(0.30, 0.22, 0.92, Vector3(0, 0.52, 0), ROBE_BLUE, 10)
	p.cyl(0.305, 0.045, Vector3(0, 0.085, 0), CLOTH_CREAM, 10)
	p.taper(0.22, 0.235, 0.40, Vector3(0, 1.07, 0), ROBE_BLUE, 8)
	p.cyl(0.24, 0.07, Vector3(0, 0.94, 0), CLOTH_DARK, 8)
	p.box(Vector3(0.16, 0.32, 0.03), Vector3(0, 1.10, 0.25), CLOTH_CREAM)
	_npc_arms(p, ROBE_BLUE)
	p.cyl(0.07, 0.09, Vector3(-0.305, 0.73, 0), CLOTH_CREAM, 6, Vector3(0.0, 0.0, deg_to_rad(-7.0)))
	p.cyl(0.07, 0.09, Vector3(0.305, 0.73, 0), CLOTH_CREAM, 6, Vector3(0.0, 0.0, deg_to_rad(7.0)))
	_npc_head(p)
	p.blob(0.152, 0.10, 0.15, Vector3(0, 1.59, -0.02), HAIR_BROWN, 8, 4)
	p.cyl(0.15, 0.11, Vector3(0, 1.66, 0), CLOTH_DARK, 10)
	p.box(Vector3(0.38, 0.035, 0.38), Vector3(0, 1.715, 0), CLOTH_DARK)
	p.cyl(0.012, 0.16, Vector3(0.19, 1.63, 0.0), GOLD, 5)
	p.blob(0.025, 0.035, 0.025, Vector3(0.19, 1.55, 0.0), GOLD, 6, 3)
	p.box(Vector3(0.22, 0.29, 0.065), Vector3(-0.29, 0.88, 0.12), Color(0.42, 0.22, 0.20))
	p.box(Vector3(0.17, 0.24, 0.02), Vector3(-0.29, 0.88, 0.155), PAPER)

static func _npc_villager(p: Parts) -> void:
	# 村民：绿马甲 + 草帽 + 斜挎包
	_npc_legs(p, Color(0.38, 0.32, 0.24), LEATHER)
	p.taper(0.215, 0.235, 0.62, Vector3(0, 0.97, 0), VEST_GREEN, 8)
	p.cyl(0.245, 0.065, Vector3(0, 0.90, 0), LEATHER, 8)
	p.box(Vector3(0.14, 0.14, 0.03), Vector3(0, 1.16, 0.23), CLOTH_CREAM)
	_npc_arms(p, CLOTH_CREAM)
	p.box(Vector3(0.04, 0.62, 0.03), Vector3(0.0, 1.02, 0.245), LEATHER, Vector3(0.0, 0.0, deg_to_rad(-28.0)))
	p.blob(0.12, 0.14, 0.075, Vector3(-0.30, 0.84, 0.04), LEATHER, 7, 4)
	p.box(Vector3(0.18, 0.05, 0.12), Vector3(-0.30, 0.91, 0.05), DIRT)
	_npc_head(p)
	p.blob(0.15, 0.095, 0.15, Vector3(0, 1.57, -0.02), HAIR_BROWN, 8, 4)
	p.cyl(0.275, 0.035, Vector3(0, 1.655, 0), STRAW, 12)
	p.taper(0.15, 0.11, 0.14, Vector3(0, 1.74, 0), STRAW, 10)
	p.cyl(0.155, 0.035, Vector3(0, 1.675, 0), CLOTH_RED, 10)

## 返回手搓原型的全身网格；未知角色返回 null。
static func make_npc(role: String, toon_mode := 1) -> ArrayMesh:
	var p := Parts.new()
	p.scale = _TW.PALETTE_SCALE
	match role:
		"elder": _npc_elder(p)
		"guard": _npc_guard(p)
		"scholar": _npc_scholar(p)
		"villager": _npc_villager(p)
		_: return null
	return p.to_mesh(toon_mode)


## 外部 CC0 件的颜色按文件名关键词给。这批件在 Python 侧没有对应权威表
## （`BUILDING_STYLE` 只管建筑五类），所以这里的色**只取本文件已有的共用色**，
## 不新造一套。
##
## 两条实测教训：
## 1. **判定顺序**：`Prop_WoodenFence_Single` 里同时有 "wood" 和 "fence"。上一版把
##    wood 放在最前，于是栅栏永远命中 wood 分支，`fence` 那条是**死代码**。
##    现在具体名（fence）在前，泛名（wood）在后。
## 2. **明度**：上一版木件用 BARK(0.40,0.30,0.22)，再乘 PALETTE_SCALE=0.62 只剩
##    (0.25,0.19,0.14) —— `logs/p8_cc01_close.png` 里就是两块黑斑。木件改用 DIRT。
static func cc0_color(nm: String) -> Color:
	var low := nm.to_lower()
	# 图生 3D 的白模（gen_tree1 等）**glb 里不带任何材质**，实测 materials/images
	# 都是空数组 —— 不显式给色就吃引擎默认材质。树这类整体给一个 LEAF，
	# 枝叶不分色是妥协：几何是单一 surface，没有可分派的第二材质。
	if low.find("tree") >= 0 or low.find("pine") >= 0 or low.find("oak") >= 0:
		return LEAF
	if low.find("metal") >= 0:
		return METAL
	if low.find("fence") >= 0 or low.find("rail") >= 0:
		return DIRT
	if low.find("crate") >= 0 or low.find("wagon") >= 0 or low.find("wood") >= 0:
		return DIRT.lightened(0.06)
	if low.find("chimney") >= 0 or low.find("soot") >= 0:
		return STONE_DARK
	if low.find("brick") >= 0 or low.find("stone") >= 0 or low.find("rock") >= 0:
		return STONE
	if low.find("vine") >= 0 or low.find("leaf") >= 0 or low.find("grass") >= 0:
		return LEAF
	return STONE


# ---------------------------------------------------------------- 建筑
# 约定：s.wall 上在主体墙面，s.roof 上在屋顶/顶面。次要构件用共用色，
# 这样"一眼认出是哪类建筑"靠的是权威色，不是我另起一套。

static func _house(p: Parts, s: Style) -> void:
	var ft := foot_for("house")
	var w := ft.x
	var d := ft.y
	var wall_h := s.h
	p.box(Vector3(w + 0.3, 0.45, d + 0.3), Vector3(0, 0.22, 0), STONE)
	p.box(Vector3(w, wall_h, d), Vector3(0, wall_h * 0.5 + 0.4, 0), s.wall)
	for sx in [-1.0, 1.0]:
		p.box(Vector3(0.22, wall_h, 0.22), Vector3(sx * (w * 0.5 - 0.1), wall_h * 0.5 + 0.4, d * 0.5 - 0.1), TIMBER)
		p.box(Vector3(0.22, wall_h, 0.22), Vector3(sx * (w * 0.5 - 0.1), wall_h * 0.5 + 0.4, -(d * 0.5 - 0.1)), TIMBER)
	p.box(Vector3(w, 0.18, 0.18), Vector3(0, wall_h * 0.55 + 0.4, d * 0.5), TIMBER)
	p.box(Vector3(w, 0.18, 0.18), Vector3(0, wall_h + 0.32, d * 0.5), TIMBER)
	# 双坡屋顶。出檐必须算出来：第一版板长写 2.35、中心放 ±w*0.25，
	# 水平投影只有 4.42 m 而墙宽 5.0 m，两侧各露 0.29 m 墙顶（截图实测）。
	var pitch := 0.50
	var eave := w * 0.5 + 0.45
	var rise := eave * tan(pitch)
	var top_y := wall_h + 0.4
	p.box(Vector3(sqrt(eave * eave + rise * rise) + 0.18, 0.16, d + 1.0),
		Vector3(eave * 0.5, top_y + rise * 0.5, 0), s.roof, Vector3(0, 0, -pitch))
	p.box(Vector3(sqrt(eave * eave + rise * rise) + 0.18, 0.16, d + 1.0),
		Vector3(-eave * 0.5, top_y + rise * 0.5, 0), s.roof, Vector3(0, 0, pitch))
	p.box(Vector3(0.40, 0.24, d + 0.8), Vector3(0, top_y + rise + 0.08, 0), s.roof.darkened(0.12))
	p.box(Vector3(1.0, 1.5, 0.14), Vector3(-0.9, 1.15, d * 0.5 + 0.06), DOOR)
	p.box(Vector3(0.8, 0.8, 0.12), Vector3(1.1, wall_h * 0.78 + 0.4, d * 0.5 + 0.06), WINDOW)
	p.box(Vector3(0.7, 0.7, 0.12), Vector3(0, wall_h * 0.8 + 0.4, -(d * 0.5 + 0.06)), WINDOW)
	p.box(Vector3(0.55, 1.5, 0.55), Vector3(-w * 0.32, top_y + rise * 0.6, -d * 0.25), STONE_DARK)
	p.blob(0.26, 0.3, 0.26, Vector3(-0.1, 0.75, d * 0.5 + 0.55), STONE)
	p.blob(0.34, 0.42, 0.34, Vector3(-0.1, 1.2, d * 0.5 + 0.55), LEAF)


static func _market(p: Parts, s: Style) -> void:
	var ft := foot_for("market")
	var w := ft.x
	var d := ft.y
	var h := s.h
	p.box(Vector3(w, h, d), Vector3(0, h * 0.5, 0), s.wall)
	p.box(Vector3(w + 0.2, 0.3, d + 0.2), Vector3(0, 0.15, 0), STONE)
	# 主体坡屋顶。第一版整块漏写，主体就是个平顶白盒（截图实测出来的）。
	p.box(Vector3(w + 0.9, 0.16, d + 0.8), Vector3(0, h + 0.34, 0.1), s.roof, Vector3(0.17, 0, 0))
	# 前开敞摊位：斜顶棚 + 四根柱子。第一版注释写"四根"、代码只放了两根。
	p.box(Vector3(w + 1.6, 0.14, 2.9), Vector3(0, h + 0.85, d * 0.5 + 1.2), s.roof, Vector3(0.26, 0, 0))
	for sx in [-1.0, 1.0]:
		p.cyl(0.1, 2.9, Vector3(sx * (w * 0.5 + 0.5), 1.45, d * 0.5 + 2.45), TIMBER)
		p.cyl(0.1, 2.9, Vector3(sx * (w * 0.5 + 0.5), 1.45, d * 0.5 + 0.2), TIMBER)
	p.box(Vector3(w + 1.4, 0.16, 0.16), Vector3(0, h + 0.76, d * 0.5 + 2.5), TIMBER)
	p.box(Vector3(1.2, 0.9, 1.0), Vector3(-1.5, 0.45, d * 0.5 + 1.1), BARK)
	p.box(Vector3(1.0, 0.8, 0.9), Vector3(-0.2, 0.4, d * 0.5 + 1.2), BARK)
	p.box(Vector3(2.6, 0.14, 0.9), Vector3(0.9, 1.05, d * 0.5 + 1.1), s.wall.lightened(0.10))
	p.blob(0.30, 0.26, 0.30, Vector3(0.4, 1.28, d * 0.5 + 1.1), EMBER)
	p.blob(0.26, 0.24, 0.26, Vector3(1.2, 1.26, d * 0.5 + 1.0), LEAF)
	p.box(Vector3(1.1, 1.1, 0.12), Vector3(1.6, h * 0.7, -(d * 0.5 + 0.06)), DOOR)


static func _library(p: Parts, s: Style) -> void:
	var ft := foot_for("library")
	var w := ft.x
	var d := ft.y
	var h := s.h
	p.box(Vector3(w + 0.6, 0.5, d + 0.6), Vector3(0, 0.25, 0), STONE)
	p.box(Vector3(w, h, d), Vector3(0, h * 0.5 + 0.5, 0), s.wall)
	# 三级台阶：越靠外越低（第一版写成 0.18*(2-i)*0.0，恒等于 0，三级齐平）
	for i in 3:
		p.box(Vector3(w * 0.62, 0.18, 0.45), Vector3(0, 0.5 - i * 0.16, d * 0.5 + 0.75 + i * 0.45), STONE_DARK)
	# 门廊四根立柱：沿正面等距排开（第一版套了个 for oz 但 zz 与 oz 无关，是死循环）
	for cx in [-1.0, -0.36, 0.36, 1.0]:
		p.cyl(0.24, h - 0.3, Vector3(cx * (w * 0.5 - 0.7), (h - 0.3) * 0.5 + 0.5, d * 0.5 + 0.5), s.wall.lightened(0.16))
	p.box(Vector3(w + 0.5, 0.35, 1.0), Vector3(0, h + 0.6, d * 0.5 + 0.3), s.roof.lightened(0.12))
	p.box(Vector3(w * 0.52, 0.9, 0.16), Vector3(0, h + 1.25, d * 0.5 + 0.36), s.roof.lightened(0.22))
	p.box(Vector3(w + 0.4, 0.28, d + 0.4), Vector3(0, h + 0.55, 0), s.roof)
	p.box(Vector3(1.3, 2.1, 0.14), Vector3(0, 1.55, d * 0.5 + 0.42), DOOR)
	for sx in [-1.0, 1.0]:
		p.box(Vector3(0.7, 1.0, 0.12), Vector3(sx * 2.3, h * 0.65 + 0.5, -(d * 0.5 + 0.06)), WINDOW)


static func _workshop(p: Parts, s: Style) -> void:
	var ft := foot_for("workshop")
	var w := ft.x
	var d := ft.y
	var h := s.h
	p.box(Vector3(w, h, d), Vector3(0, h * 0.5 + 0.3, 0), s.wall)
	p.box(Vector3(w + 0.3, 0.3, d + 0.3), Vector3(0, 0.15, 0), STONE)
	p.box(Vector3(w + 1.2, 0.15, d + 1.0), Vector3(0, h + 0.75, 0), s.roof, Vector3(0.30, 0, 0))
	p.box(Vector3(0.7, 2.0, 0.7), Vector3(-w * 0.3, h + 1.0, -d * 0.28), STONE_DARK)
	p.cyl(0.75, 1.1, Vector3(w * 0.34, 0.85, d * 0.5 + 0.8), METAL, 8)
	p.blob(0.42, 0.20, 0.42, Vector3(w * 0.34, 1.48, d * 0.5 + 0.8), EMBER)
	p.box(Vector3(0.9, 0.34, 0.42), Vector3(-0.6, 1.15, d * 0.5 + 1.3), METAL)
	p.box(Vector3(0.3, 0.8, 0.3), Vector3(-0.6, 0.70, d * 0.5 + 1.3), BARK)
	p.box(Vector3(1.1, 1.5, 0.14), Vector3(0.8, 1.10, d * 0.5 + 0.06), DOOR)


static func _garden(p: Parts, s: Style) -> void:
	var ft := foot_for("garden")
	var w := ft.x
	var d := ft.y
	p.box(Vector3(w, 0.16, d), Vector3(0, 0.08, 0), DIRT)
	p.box(Vector3(w * 0.86, 0.22, d * 0.30), Vector3(0, 0.19, 0), s.wall)
	for i in 2:
		var zz := (i * 2 - 1) * d * 0.5
		p.box(Vector3(w, 0.10, 0.10), Vector3(0, 0.55, zz), BARK)
		p.box(Vector3(0.10, 0.10, d), Vector3((i * 2 - 1) * w * 0.5, 0.55, 0), BARK)
	for sx in [-1.0, 0.0, 1.0]:
		for sz in [-1.0, 1.0]:
			p.box(Vector3(0.14, 1.0, 0.14), Vector3(sx * w * 0.5, 0.5, sz * d * 0.5), TIMBER)
	for i in 3:
		p.blob(0.34, 0.30, 0.34, Vector3(-1.2 + i * 1.2, 0.40, -1.2), s.roof)
		p.blob(0.30, 0.28, 0.30, Vector3(-1.0 + i * 1.0, 0.38, 1.3), s.wall.darkened(0.10))


# ---------------------------------------------------------------- 景观件
# 这四个类型服务端不认识（见 STYLE_SCENERY 的说明）。几何全部走 Parts 累加器，
# 索引原样复制只做偏移 —— 绕序不推演这条约束对景观件同样成立。

## 小教堂：中殿 + 半圆后殿 + 西立面钟楼 + 四片扶壁 + 尖顶 + 玫瑰窗。
## 尖顶用 4 段圆锥 = 四棱锥，底径按对角线推：hypot(w,d)/2 才能盖住塔身。
static func _church(p: Parts, s: Style) -> void:
	var w := 7.0          # 中殿长（X）
	var d := 4.6          # 中殿宽（Z）
	var wall_h := s.h     # 46px * 0.09 = 4.14 m
	p.box(Vector3(w + 0.4, 0.5, d + 0.4), Vector3(0, 0.25, 0), STONE)
	p.box(Vector3(w, wall_h, d), Vector3(0, wall_h * 0.5 + 0.4, 0), s.wall)
	# 双坡屋顶，出檐反解同 _house（那边踩过 0.29 m 墙顶露白的坑）
	var pitch := 0.55
	var eave := d * 0.5 + 0.45
	var rise := eave * tan(pitch)
	var top_y := wall_h + 0.4
	for sz in [-1.0, 1.0]:
		p.box(Vector3(w + 0.9, 0.16, sqrt(eave * eave + rise * rise) + 0.18),
			Vector3(0, top_y + rise * 0.5, sz * eave * 0.5), s.roof,
			Vector3(sz * pitch, 0, 0))
	p.box(Vector3(w + 0.9, 0.24, 0.30), Vector3(0, top_y + rise + 0.10, 0), s.roof.darkened(0.12))
	# 后殿：半圆柱 + 半圆锥顶，放在 -X 端
	p.cyl(d * 0.5, wall_h, Vector3(-w * 0.5, wall_h * 0.5 + 0.4, 0), s.wall, 10)
	p.cone(d * 0.5 + 0.4, rise * 0.9, Vector3(-w * 0.5, top_y + rise * 0.45, 0), s.roof, 10)
	# 扶壁：中殿两侧各两片
	for sx in [-0.28, 0.30]:
		for sz in [-1.0, 1.0]:
			p.box(Vector3(0.55, wall_h + 0.7, 0.55),
				Vector3(sx * w, (wall_h + 0.7) * 0.5 + 0.4, sz * (d * 0.5 + 0.1)), STONE_DARK)
	# 钟楼：西端偏南，塔身 + 四棱尖顶 + 小尖塔
	var tw := 2.6
	var td := 2.6
	var th := s.h * 1.75
	var tx := -w * 0.5 - 0.2
	p.box(Vector3(tw + 0.3, 0.5, td + 0.3), Vector3(tx, 0.25, 0), STONE)
	p.box(Vector3(tw, th, td), Vector3(tx, th * 0.5 + 0.4, 0), s.wall)
	var spire_r := sqrt(tw * tw + td * td) * 0.5 + 0.28
	p.cone(spire_r, spire_r * 1.25, Vector3(tx, th + 0.4 + spire_r * 0.625, 0), LEAD, 4)
	p.cyl(0.07, 0.9, Vector3(tx, th + 0.4 + spire_r * 1.25 + 0.45, 0), METAL, 5)
	p.box(Vector3(0.42, 0.10, 0.10), Vector3(tx, th + 0.4 + spire_r * 1.25 + 0.80, 0), METAL)
	# 钟楼开口（钟窗）+ 西立面玫瑰窗
	for sz in [-1.0, 1.0]:
		p.box(Vector3(0.12, 1.15, 0.62), Vector3(tx + tw * 0.5 + 0.02, th - 0.55, sz * 0.62), DOOR)
	p.box(Vector3(0.12, 1.15, 1.30), Vector3(tx - tw * 0.5 - 0.02, th - 0.55, 0), DOOR)
	p.cyl(0.62, 0.10, Vector3(tx - tw * 0.5 - 0.08, th + 0.35, 0), WINDOW, 10)
	p.cyl(0.10, 1.05, Vector3(tx - tw * 0.5 - 0.12, th + 0.35, 0), STONE_DARK, 5)
	# 中殿侧窗 3 对 + 正门
	for i in 3:
		for sz in [-1.0, 1.0]:
			p.box(Vector3(0.12, 1.35, 0.52),
				Vector3(-w * 0.22 + float(i) * w * 0.30, wall_h * 0.62 + 0.4, sz * (d * 0.5 + 0.06)), WINDOW)
	p.box(Vector3(1.25, 2.3, 0.16), Vector3(w * 0.5 + 0.06, 1.55, 0), DOOR)
	p.box(Vector3(0.16, 0.24, 1.5), Vector3(w * 0.5 + 0.12, 2.85, 0), STONE_DARK)


## 石砌水井：12 块石头围成圆环 + 井水圆片 + 两根立柱 + 横梁 + 吊绳 + 木桶。
## 井圈用 12 个小 box 绕一圈而不是一个圆柱：圆柱外壁是光滑的，读起来像花盆；
## 分块才读得出"砌石"。
static func _well(p: Parts, s: Style) -> void:
	var r := 0.95
	for i in 12:
		var a := TAU * float(i) / 12.0
		p.box(Vector3(0.34, 0.68, 0.24),
			Vector3(cos(a) * r, 0.34, sin(a) * r), STONE, Vector3(0.0, -a, 0.0))
	p.cyl(r - 0.16, 0.05, Vector3(0, 0.30, 0), WATER, 12)
	p.cyl(r + 0.06, 0.10, Vector3(0, 0.70, 0), STONE_DARK, 12)
	for sx in [-1.0, 1.0]:
		p.box(Vector3(0.16, 1.45, 0.16), Vector3(sx * 0.86, 0.72, 0), TIMBER)
	p.cyl(0.09, 1.9, Vector3(0, 1.48, 0), TIMBER, 6)
	p.box(Vector3(0.10, 0.10, 0.10), Vector3(0, 1.44, 0), METAL)
	p.cyl(0.022, 0.62, Vector3(0, 1.13, 0), BARK, 4)
	p.cyl(0.20, 0.26, Vector3(0, 0.72, 0), TIMBER, 8)
	p.box(Vector3(0.5, 0.06, 0.5), Vector3(-0.05, 0.03, 0.95), DIRT)


## 单孔石拱桥：7 段桥面沿圆弧抬起来 + 拱肋 + 两侧栏板 + 桥头望柱。
## 拱用 11 块小 box 沿半圆排开 —— 和井圈同一个道理，光滑圆面读不出砌石。
static func _bridge(p: Parts, s: Style) -> void:
	var span := 9.0
	var deck_w := 2.6
	var arc := 1.15          # 拱高
	var seg := 7
	for i in seg:
		var t0 := float(i) / float(seg)
		var x := -span * 0.5 + span * (t0 + 0.5 / float(seg))
		var u := (t0 + 0.5 / float(seg)) * 2.0 - 1.0
		var y := arc * (1.0 - u * u)
		var slope := atan(2.0 * arc * (-u) / (span / float(seg)))
		p.box(Vector3(span / float(seg) + 0.06, 0.26, deck_w),
			Vector3(x, y + 0.13, 0), STONE, Vector3(0.0, 0.0, -slope))
		# 栏板：每段两侧一块，跟着坡度转
		for sz in [-1.0, 1.0]:
			p.box(Vector3(span / float(seg) + 0.04, 0.52, 0.16),
				Vector3(x, y + 0.52, sz * (deck_w * 0.5 - 0.08)), STONE_DARK,
				Vector3(0.0, 0.0, -slope))
	# 拱肋：11 块沿半圆从桥台跨到桥台
	for i in 11:
		var a := PI * float(i) / 10.0
		var rx := cos(a) * (span * 0.5 - 0.35)
		var ry := sin(a) * (arc + 0.42)
		p.box(Vector3(0.62, 0.30, 0.34), Vector3(rx, ry - 0.02, 0), STONE,
			Vector3(0.0, 0.0, a - PI * 0.5))
		for sz in [-1.0, 1.0]:
			p.box(Vector3(0.62, 0.30, 0.20), Vector3(rx, ry - 0.02, sz * 0.95), STONE_DARK,
				Vector3(0.0, 0.0, a - PI * 0.5))
	# 桥台 + 桥头望柱
	for sx in [-1.0, 1.0]:
		p.box(Vector3(0.9, 1.5, deck_w + 0.5), Vector3(sx * (span * 0.5 + 0.3), 0.55, 0), STONE)
		for sz in [-1.0, 1.0]:
			p.box(Vector3(0.26, 0.9, 0.26), Vector3(sx * (span * 0.5 - 0.1), 1.25, sz * (deck_w * 0.5 - 0.1)), STONE_DARK)
			p.blob(0.14, 0.12, 0.14, Vector3(sx * (span * 0.5 - 0.1), 1.78, sz * (deck_w * 0.5 - 0.1)), STONE)


## 墓碑组：3 块碑（两块圆顶、一块十字）+ 一个土冢 + 一块倒地的碑。
static func _grave(p: Parts, s: Style) -> void:
	var spots := [
		{"x": -1.05, "z": -0.35, "h": 0.95, "w": 0.62, "rot": 4.0, "round": true},
		{"x": 0.15, "z": 0.45, "h": 1.20, "w": 0.70, "rot": -7.0, "round": true},
		{"x": 1.15, "z": -0.55, "h": 0.80, "w": 0.55, "rot": 12.0, "round": false},
	]
	for sp in spots:
		var h := float(sp.h)
		var wd := float(sp.w)
		var rz := deg_to_rad(float(sp.rot))
		var base := Vector3(float(sp.x), h * 0.5, float(sp.z))
		var slab := Vector3(0.16, h, wd)
		p.box(slab, base, STONE, Vector3(0.0, 0.0, rz))
		if bool(sp.round):
			p.cyl(wd * 0.5, 0.16, Vector3(base.x + sin(rz) * h * 0.5, base.y + cos(rz) * h * 0.5, base.z),
				STONE, 8)
		p.box(Vector3(wd * 1.25, 0.14, 0.34),
			Vector3(base.x, 0.07, base.z + 0.28), STONE_DARK, Vector3(0.0, 0.0, rz))
	# 十字架碑
	p.box(Vector3(0.14, 1.05, 0.14), Vector3(0.55, 0.55, -0.75), STONE_DARK)
	p.box(Vector3(0.14, 0.42, 0.14), Vector3(0.55, 0.86, -0.75), STONE_DARK)
	# 土冢 + 一块歪倒的碑
	p.blob(0.95, 0.30, 0.62, Vector3(-0.75, 0.16, 0.85), DIRT)
	p.box(Vector3(0.14, 0.70, 0.50), Vector3(-1.35, 0.10, -0.85), STONE, Vector3(0.0, 0.35, 1.32))


## 风车轴心在**塔身局部坐标**里的位置。body 和 sails 两边都用它算，
## 不然拆成两个 mesh 之后轴心和叶片会错开。
static func _windmill_hub(s: Style) -> Vector3:
	return Vector3(0, s.h + 0.45 + 0.30, -1.15)


## 帆叶安装点：sails 网格是以轴心为原点建的，所以父节点要放到这个局部位置。
static func sails_offset(kind: String) -> Vector3:
	return _windmill_hub(style_for(kind)) if kind == "windmill" else Vector3.ZERO


## 哪些类型需要把可动部分拆成第二个 mesh。
static func has_sails(kind: String) -> bool:
	return kind == "windmill"


## 风车的**静止部分**：台基、塔身、环廊、帽、主轴、门、窗。
static func _windmill_body(p: Parts, s: Style) -> void:
	var h := s.h                     # 58px * 0.09 = 5.22 m 塔高
	p.cyl(2.05, 0.5, Vector3(0, 0.25, 0), STONE, 12)
	p.taper(1.62, 1.12, h, Vector3(0, h * 0.5 + 0.45, 0), s.wall, 12)
	# 环廊：12 块木栏杆绕一圈，装在塔高 62% 处
	var gal := h * 0.62 + 0.45
	for i in 12:
		var a := TAU * float(i) / 12.0
		p.box(Vector3(0.30, 0.12, 0.12),
			Vector3(cos(a) * 1.52, gal, sin(a) * 1.52), TIMBER, Vector3(0.0, -a, 0.0))
		p.box(Vector3(0.12, 0.62, 0.12),
			Vector3(cos(a) * 1.52, gal + 0.35, sin(a) * 1.52), TIMBER, Vector3(0.0, -a, 0.0))
	p.taper(1.30, 1.22, 0.30, Vector3(0, gal + 0.16, 0), STONE_DARK, 12)
	# 帽：朝 -Z 的锥台
	var cap_y := h + 0.45
	p.cone(1.30, 1.15, Vector3(0, cap_y + 0.575, 0), s.roof, 12)
	# 主轴：从帽里伸到轴心
	var hub := _windmill_hub(s)
	p.cyl(0.16, 1.5, Vector3(0, hub.y, -0.55), TIMBER, 6)
	# 门 + 两个小窗
	p.box(Vector3(0.9, 1.7, 0.16), Vector3(0, 1.30, 1.58), DOOR)
	for sz in [-1.0, 1.0]:
		p.box(Vector3(0.5, 0.6, 0.12), Vector3(sz * 1.05, h * 0.42 + 0.45, 1.28), WINDOW)


## 风车的**可动部分**：四片帆叶 + 轴心铁块。
## 坐标原点是轴心（不是塔底），这样 main.gd 把父节点放到 sails_offset() 上、
## 每帧只转它的 local Z 就行。
## 叶片起始角偏 0.61 rad，不是正好十字 —— 四片正十字时从某些角度看会像"一个加号"。
static func _windmill_sails(p: Parts, s: Style) -> void:
	for i in 4:
		var a := TAU * float(i) / 4.0 + 0.61
		var dir := Vector3(cos(a), sin(a), 0.0)
		var per := Vector3(-sin(a), cos(a), 0.0)
		p.box(Vector3(0.20, 7.0, 0.20), dir * 3.5, BARK, Vector3(0.0, 0.0, a - PI * 0.5))
		p.box(Vector3(0.30, 0.30, 0.30), Vector3.ZERO, METAL, Vector3(0.0, 0.0, a - PI * 0.5))
		for k in 3:
			var off := 1.75 + float(k) * 1.85
			p.box(Vector3(0.66, 1.60, 0.07),
				dir * off + per * 0.42, CANVAS, Vector3(0.0, 0.0, a - PI * 0.5))


## 单独导出帆叶网格（不带裙板 —— 裙板是地基，属于静止部分）。
static func make_sails(kind: String, sc: float, toon_mode := 1) -> ArrayMesh:
	if not has_sails(kind):
		return null
	var p := Parts.new()
	p.scale = _TW.PALETTE_SCALE * sc
	var s := style_for(kind)
	_windmill_sails(p, s)
	return p.to_mesh(toon_mode)


## 瞭望塔：石台 + 收分塔身 + 走道 + 10 个齿墙 + 四棱铅顶 + 旗杆 + 箭窗。
static func _watchtower(p: Parts, s: Style) -> void:
	var h := s.h                     # 66px * 0.09 = 5.94 m
	p.box(Vector3(4.2, 0.7, 4.2), Vector3(0, 0.35, 0), STONE)
	p.taper(1.95, 1.55, h, Vector3(0, h * 0.5 + 0.68, 0), s.wall, 10)
	var deck := h + 0.68
	p.cyl(2.05, 0.32, Vector3(0, deck + 0.16, 0), STONE_DARK, 10)
	for i in 10:
		var a := TAU * float(i) / 10.0
		p.box(Vector3(0.46, 0.70, 0.30),
			Vector3(cos(a) * 1.86, deck + 0.67, sin(a) * 1.86), STONE, Vector3(0.0, -a, 0.0))
	# 铅顶落在齿墙中间，比齿墙高
	p.cone(1.62, 2.10, Vector3(0, deck + 1.55, 0), LEAD, 8)
	p.cyl(0.07, 1.15, Vector3(0, deck + 3.18, 0), METAL, 5)
	p.box(Vector3(0.72, 0.42, 0.05), Vector3(0.40, deck + 3.42, 0), s.roof)
	# 门 + 箭窗（竖条）
	p.box(Vector3(1.0, 1.9, 0.16), Vector3(0, 1.63, 1.72), DOOR)
	for i in 3:
		var a := TAU * float(i) / 3.0 + 1.05
		p.box(Vector3(0.22, 1.05, 0.12),
			Vector3(cos(a) * 1.72, h * 0.55 + 0.68, sin(a) * 1.72), DOOR, Vector3(0.0, -a, 0.0))
	# 塔基四角的斜撑石
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			p.box(Vector3(0.5, 0.5, 0.5), Vector3(sx * 1.85, 0.25, sz * 1.85), STONE_DARK)


## 石磨：石台 + 10 块围槽 + 下扇 + 上扇（偏心）+ 推杆 + 磨棍 + 一堆粉。
static func _millstone(p: Parts, s: Style) -> void:
	p.box(Vector3(2.0, 0.55, 2.0), Vector3(0, 0.275, 0), STONE)
	p.box(Vector3(2.3, 0.14, 0.42), Vector3(0, 0.62, 0), STONE_DARK)
	for i in 10:
		var a := TAU * float(i) / 10.0
		p.box(Vector3(0.30, 0.52, 0.22),
			Vector3(cos(a) * 1.02, 0.86, sin(a) * 1.02), STONE, Vector3(0.0, -a, 0.0))
	p.cyl(0.88, 0.24, Vector3(0, 1.24, 0), ROCK_G, 12)
	p.cyl(0.80, 0.30, Vector3(0.06, 1.51, -0.04), ROCK_G.darkened(0.06), 12)
	p.cyl(0.14, 0.20, Vector3(0.06, 1.76, -0.04), STONE_DARK, 8)
	# 推杆：从磨心伸到槽外，配一根立式磨棍
	p.box(Vector3(1.75, 0.14, 0.14), Vector3(0.80, 1.66, 0.30), TIMBER, Vector3(0.0, -0.32, 0.0))
	p.cyl(0.11, 1.30, Vector3(1.52, 0.95, 0.62), BARK, 6)
	p.box(Vector3(0.34, 0.22, 0.34), Vector3(1.52, 1.68, 0.62), STONE_DARK)
	# 进料斗 + 洒出的粉
	p.box(Vector3(0.46, 0.46, 0.46), Vector3(-0.62, 1.92, 0.58), TIMBER, Vector3(0.0, 0.4, 0.0))
	p.blob(0.42, 0.14, 0.30, Vector3(0.92, 0.70, 0.92), s.wall.lightened(0.10))


## 石拱门界标（村口标识）：双柱 + 柱础柱冠 + 7 块浅拱 + 楣梁 + 中央额坊 + 顶盖
## + 两侧矮望柱。**门洞不写占用** —— 挡在村口正中间是错的。
static func _archway(p: Parts, s: Style) -> void:
	var ph := 4.4                    # 柱高
	for sx in [-1.0, 1.0]:
		p.box(Vector3(1.15, 0.42, 1.15), Vector3(sx * 2.2, 0.21, 0), STONE)
		p.box(Vector3(0.80, ph, 0.80), Vector3(sx * 2.2, ph * 0.5 + 0.40, 0), s.wall)
		p.box(Vector3(1.02, 0.24, 1.02), Vector3(sx * 2.2, ph + 0.52, 0), STONE_DARK)
		# 柱身凹槽：每柱两条浅沟，纯几何，为了近看不是光板
		for k in [-1.0, 1.0]:
			p.box(Vector3(0.10, ph - 0.55, 0.86),
				Vector3(sx * 2.2 + k * 0.30, (ph - 0.55) * 0.5 + 0.62, 0), s.wall.darkened(0.07))
	# 浅拱：7 块沿半圆从柱内侧跨到柱内侧（和桥同一套做法，跨度 4.4、拱高 0.7）
	for i in 7:
		var a := PI * float(i) / 6.0
		var rx := cos(a) * 2.0
		var ry := sin(a) * 0.70
		p.box(Vector3(0.52, 0.26, 0.72), Vector3(rx, ph - 0.30 + ry, 0), STONE,
			Vector3(0.0, 0.0, a - PI * 0.5))
	# 楣梁 + 额坊 + 顶盖
	p.box(Vector3(5.8, 0.55, 1.0), Vector3(0, ph + 0.72, 0), s.wall)
	p.box(Vector3(2.4, 0.90, 1.18), Vector3(0, ph + 1.44, 0), s.wall.lightened(0.06))
	p.box(Vector3(2.9, 0.20, 1.34), Vector3(0, ph + 1.99, 0), STONE_DARK)
	var eave := 1.45
	p.box(Vector3(3.2, 0.14, eave * 0.62), Vector3(0, ph + 2.28, eave * 0.28), s.roof,
		Vector3(0.30, 0.0, 0.0))
	p.box(Vector3(3.2, 0.14, eave * 0.62), Vector3(0, ph + 2.28, -eave * 0.28), s.roof,
		Vector3(-0.30, 0.0, 0.0))
	p.box(Vector3(3.3, 0.18, 0.18), Vector3(0, ph + 2.52, 0), s.roof.darkened(0.12))
	# 两侧矮望柱
	for sx in [-1.0, 1.0]:
		p.box(Vector3(0.46, 2.2, 0.46), Vector3(sx * 3.05, 1.10 + 0.40, 0), s.wall)
		p.box(Vector3(0.62, 0.20, 0.62), Vector3(sx * 3.05, 2.70, 0), STONE_DARK)
		p.blob(0.20, 0.18, 0.20, Vector3(sx * 3.05, 2.95, 0), STONE)


# ---------------------------------------------------------------- 道具
# 道具没有 BUILDING_STYLE 那样的权威表（Python 侧 terrain_props 只管密度不管色），
# 所以这里的颜色是我定的，**不假装它有权威来源**。

static func _pine(p: Parts) -> void:
	p.cyl(0.17, 1.1, Vector3(0, 0.55, 0), BARK)
	p.cone(1.05, 1.7, Vector3(0, 1.75, 0), LEAF_DARK)
	p.cone(0.82, 1.5, Vector3(0, 2.60, 0), LEAF)
	p.cone(0.55, 1.3, Vector3(0, 3.40, 0), LEAF)


static func _oak(p: Parts) -> void:
	p.cyl(0.24, 1.5, Vector3(0, 0.75, 0), BARK)
	p.blob(1.25, 1.00, 1.25, Vector3(0, 2.20, 0), LEAF)
	p.blob(0.85, 0.75, 0.85, Vector3(0.95, 1.85, 0.35), LEAF_DARK)
	p.blob(0.75, 0.70, 0.75, Vector3(-0.80, 2.00, -0.50), LEAF)


static func _bush(p: Parts) -> void:
	p.blob(0.72, 0.55, 0.68, Vector3(0, 0.50, 0), LEAF)
	p.blob(0.42, 0.36, 0.40, Vector3(0.50, 0.34, 0.28), LEAF_DARK)


static func _rock(p: Parts) -> void:
	p.blob(0.85, 0.60, 0.72, Vector3(0, 0.50, 0), ROCK_G, 5, 3)
	p.blob(0.40, 0.30, 0.36, Vector3(0.72, 0.24, -0.30), STONE_DARK, 5, 3)


# ---------------------------------------------------------------- 入口

## 台基每级最大高度（m）：4 m 高差 → 4 级，1 m 高差 → 1 级。
const BASE_TIER_STEP := 1.0
## 顶层 / 底层宽度比 = 1.02 / 1.15。顶层回到 1.02×FOOT，给楼体留一圈台沿；
## 底层仍是 1.15×FOOT，所以 `main.gd` 的占用矩形与 `_find_spot` 的找位半径都不用改。
const BASE_TOP_RATIO := 0.887


static func base_tiers(skirt: float) -> int:
	if skirt <= 0.35:
		return 1
	return clampi(int(ceil(skirt / BASE_TIER_STEP)), 1, 4)


## 台基：从楼基向下**逐级内收**的台地，最多 4 级。
##
## 为什么不是一整块 box：P6 为修"悬空"用了单个 box，在 4 m 高差下它就是一根灰白方柱。
## 实测 `logs/p32_roof_eave.png` 里它挡住半幅画面；`logs/p33_buildings_top.png` 的俯视里，
## 台基面积是楼体投影的 2–3 倍 —— 地图读作"灰台子上摆模型"。
## 分层内收把"柱"读成"石砌挡土墙"：每级露出一圈台阶面，明暗分明，外轮廓有层理。
##
## `bottom` 是**底层的全宽**（调用方传 `foot_for(kind) * SKIRT_INFLATE`）。
## 顶层顶面抬到 +0.02 咬进楼体底板，与旧实现同一个口径，避免与建筑自带底板共面。
static func add_base(p: Parts, bottom: Vector2, skirt: float) -> void:
	if skirt <= 0.0:
		return
	var n := base_tiers(skirt)
	var h := skirt / float(n)
	var reps := maxf(1.0, float(n - 1))
	for i in n:
		var t := 0.0 if n == 1 else float(i) / reps
		var wr := lerpf(1.0, BASE_TOP_RATIO, t)
		# i=0 是最底层，i=n-1 是顶层；顶层顶面 = +0.02，底层底面 = 0.02 - skirt
		var y := 0.02 - h * (float(i) + 0.5)
		var col := STONE_DARK.lerp(STONE, t * 0.85)
		p.box(Vector3(bottom.x * wr, h, bottom.y * wr), Vector3(0.0, y, 0.0), col)


## 户型附件（P34）：同一 glb 楼体靠不同附件读作不同户型。
##
## 为什么走"附件"而不是"多套模型"：5 个 glb 是整体件，贴图烘死，改不了几何；
## 现有管线（Parts）做程序化小件是零成本的，而边棚 / 台阶花箱 / 木柴堆这类
## "贴着房子长出来的东西"对户型的辨识度最高。附件**不写占用** —— 和道具同一个
## 口径（写占用会把可行走格切碎，NPC 游走建立在连续草地上）。
static func make_annex(kind: String, toon_mode := 1) -> ArrayMesh:
	var p := Parts.new()
	p.scale = _TW.PALETTE_SCALE
	match kind:
		"shed":
			## 边棚：石基 + 木身 + 单坡顶。贴主楼侧墙。
			p.box(Vector3(2.2, 0.35, 1.9), Vector3(0.0, 0.18, 0.0), STONE)
			p.box(Vector3(2.2, 1.1, 1.9), Vector3(0.0, 0.9, 0.0), TIMBER)
			p.box(Vector3(0.7, 0.85, 0.06), Vector3(-0.6, 1.2, 0.94), Color(0.36, 0.25, 0.16))
			p.box(Vector3(0.7, 0.85, 0.06), Vector3(0.6, 1.2, 0.94), Color(0.36, 0.25, 0.16))
			# 单坡顶绕 Z 轴倾 11°，出檐盖住木身
			p.box(Vector3(2.5, 0.1, 2.35), Vector3(0.0, 1.62, 0.08),
				Color(0.60, 0.33, 0.26), Vector3(0.0, 0.0, deg_to_rad(11.0)))
		"steps":
			## 门前两级台阶 + 花箱。
			p.box(Vector3(1.9, 0.22, 0.75), Vector3(0.0, 0.11, 0.32), STONE)
			p.box(Vector3(1.5, 0.22, 0.42), Vector3(0.0, 0.33, 0.0), STONE_DARK)
			p.box(Vector3(0.85, 0.26, 0.34), Vector3(1.0, 0.26, 0.72), TIMBER)
			p.box(Vector3(0.75, 0.18, 0.28), Vector3(1.0, 0.48, 0.72), LEAF)
		"firewood":
			## 木柴堆：两排躺倒圆木，上下错位。绕 Z 转 90° 把圆柱放平。
			var WOOD := Color(0.50, 0.36, 0.24)
			var WOOD_D := Color(0.38, 0.27, 0.18)
			for i in 5:
				p.cyl(0.16, 0.9, Vector3(-0.44 + 0.22 * float(i), 0.16, 0.0), WOOD, 6,
					Vector3(0.0, 0.0, PI * 0.5))
			for i2 in 4:
				p.cyl(0.16, 0.9, Vector3(-0.33 + 0.22 * float(i2), 0.43, 0.0), WOOD_D, 6,
					Vector3(0.0, 0.0, PI * 0.5))
		_:
			return null
	return p.to_mesh(toon_mode)


static func make(kind: String, sc: float, toon_mode := 1, skirt := 0.0) -> ArrayMesh:
	var p := Parts.new()
	p.scale = _TW.PALETTE_SCALE * sc
	var s := style_for(kind)
	match kind:
		"house": _house(p, s)
		"market": _market(p, s)
		"library": _library(p, s)
		"workshop": _workshop(p, s)
		"garden": _garden(p, s)
		"church": _church(p, s)
		"well": _well(p, s)
		"bridge": _bridge(p, s)
		"grave": _grave(p, s)
		"windmill": _windmill_body(p, s)
		"watchtower": _watchtower(p, s)
		"millstone": _millstone(p, s)
		"archway": _archway(p, s)
		"pine": _pine(p)
		"oak": _oak(p)
		"bush": _bush(p)
		"rock": _rock(p)
		_:
			push_warning("AssetFactory: 未知资产类型 %s" % kind)
			return null
	if skirt > 0.0 and p.verts.size() > 0:
		## 地形拟合：楼按四角最高点立起来，低角那一侧靠这块石基补到地面以下。
		## 顶面故意抬 0.02 m 咬进底座，避免与建筑自带的底板共面。
		##
		## 范围改成 **FOOT × 1.15**，不再用顶点 AABB。原因（`logs/p11_fence_t10.png`）：
		## AABB 会把屋顶出檐、library 的三级台阶和门廊立柱（伸到 d/2+1.65）全算进去，
		## 于是 library 裙板变成约 7.4 × 7.35 m，比 6.4 × 5.0 的楼体大出一整圈，
		## 读起来像石板广场而不是地基。
		## 代价（要认）：market 前摊（局部 +Z 到 2.45 m 外）和 library 台阶这一段
		## 不再被撑住，坡度大时这两处会露缝。它们自身只有 0.18~0.9 m 高，先接受。
		add_base(p, foot_for(kind) * SKIRT_INFLATE, skirt)
	return p.to_mesh(toon_mode)


static func building_meters(kind: String) -> float:
	return style_for(kind).h
