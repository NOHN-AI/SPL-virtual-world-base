extends Node3D
## P1 骨架：场景全部代码装配（环境 / 地面 / 玩家 / HUD / 只读桥接）。
##
## 验收：
##   Godot_v4.7.2-stable_win64_console.exe --path Enlil Continent/godot-world \
##       -- --shot=C:/Users/q3265/Documents/github/second-reality/logs/verify_3d_p1.png
## 可选参数（写在 `--` 之后）：
##   --shot=<png 路径>      渲染 N 帧（或 N 秒）后截图并退出
##   --shot-frames=<N>      截图前的帧数（默认 90）
##   --shot-seconds=<S>     改按墙钟秒数触发截图（帧率不受控时用这个）
##   --selftest             第 20 帧起按住 W，截图前打印位移，用来验证移动与相机跟随
##   --player-gender=female 使用金发女版玩家模型（默认 male）
##   --npcs=<N>             最多生成 N 个 NPC 模型（0=不限），用来做性能二分
##   --assets=0             关掉 P4 手搓资产，退回 P3 的 3-anchor 纯地形基线（A/B 用）
##   --props=<N>            道具（树/灌木/石头）数量，默认 120
##   --perf                 每 2 秒打印 fps / draw call / 图元数（截图模式下默认开）
## 环境变量：
##   SR_WORLD_WS            覆盖桥接地址（默认 ws://127.0.0.1:8766）

const RM := preload("res://shared/rank_mana.gd")
const CHAR := preload("res://scripts/character.gd")
const TW := preload("res://scripts/terrain_world.gd")
const AF := preload("res://scripts/asset_factory.gd")

## P3 建筑位（世界米制，地形在 ±120 m 上）。bake 的道路会主动连到这些点。
## 仿真坐标只覆盖中心 ±60 m，所以居民永远落在平原/广场区，山脉留给玩家探索。
const ANCHORS := [Vector2(-14.0, -10.0), Vector2(12.0, -16.0), Vector2(4.0, 14.0)]

## P4 手搓建筑。前三个直接坐在 ANCHORS 上（保持 P3 已验收的路网不变形），
## 后两个是新增点，会一并进 bake 的 anchors，所以道路应该接到它们门口。
## at 用世界米制 (x,z)。
## 这张表现在**只当兜底**：连上桥之后建筑表由服务端下发（见 _sync_buildings）。
## 原先这里的 rot / foot 两列已经是死数据 —— 朝向统一由网格坐标推（保证同一栋
## 楼永远同向），占地统一从 AF.foot_for 读，所以删掉了。
const BUILDINGS := [
	{"kind": "house"}, {"kind": "market"}, {"kind": "library"},
	{"kind": "workshop"}, {"kind": "garden"},
]

## 兜底表五个点（世界米制），顺序与 BUILDINGS 的 kind 一一对应。
const FALLBACK_AT := [
	Vector2(-14.0, -10.0), Vector2(12.0, -16.0), Vector2(4.0, 14.0),
	Vector2(-22.0, 6.0), Vector2(20.0, 4.0),
]

## 道具占地。故意**不写进占用图层** —— 树和石头若都挡人，会把可行走格切碎，
## 而 NPC 游走和减速判定都建立在连续草地之上。这条是取舍，不是遗漏。
const PROP_KINDS := ["pine", "oak", "bush", "rock"]
const PROP_MIN_SURFACE := ["grass", "dirt"]     # 只落草地和土路
const LOW_POLY_PROP_PATH := "res://assets/props/gen_%s.glb"

## --cc0=1 时道具改用现成 CC0 模型（Quaternius Medieval Village MegaKit Standard）。
## 23 件全部按**实测 AABB + 面数**分类（数据来自 `tools/probe_cc0.gd`，不靠文件名猜）：
##
##   scatter  5 件  块状体，可随机散布
##   line     3 件  约 2 m 长、0.84 m 高、0.11~0.12 m 厚的薄片 —— 必须沿锚点成排
##   landmark 1 件  1672 三角的马车，只放 1 个
##   skip    14 件  本轮不用，理由见下面每一项后面
##
## 上一版给薄片体随机 yaw，正射下退化成画面上一条划痕（logs/p9_cc0_t44.png 实测）。
## 这条分类就是把那个教训固化成数据。
const CC0_SCATTER := [
	"Prop_Crate",                                  # 1.08³ m, 230
	"Prop_Brick1", "Prop_Brick2", "Prop_Brick3", "Prop_Brick4",   # 0.26~0.40 m, 94~126
]
const CC0_LINE := [
	"Prop_WoodenFence_Single",                     # 2.06 x 0.84 x 0.12, 40
	"Prop_WoodenFence_Extension1",                 # 2.05 x 0.84 x 0.11, 32
	"Prop_WoodenFence_Extension2",                 # 2.03 x 0.84 x 0.11, 28
]
const CC0_LANDMARK := ["Prop_Wagon"]              # 1.95 x 1.53 x 4.02, 1672 —— 只放 1 个
## 本轮不用的 14 件，每件都有实测理由，不是"没来得及"：
##   Prop_MetalFence_Simple 2744 / Ornament 3988 三角 —— 是木栅栏的 69~100 倍，
##     进高频散布会把面数打爆；要做也得先减面。
##   Prop_Chimney / Chimney2 高 3.0~3.18 m —— 烟囱要长在屋顶上，缺"贴屋顶"挂载系统。
##   Prop_Vine1/2/4 厚 0.15~0.22 m 的藤牌，Vine5/6/9 宽到 2.3~4.14 m 的藤丛 ——
##     都是贴墙件，立在地上读作一块绿色薄板；同样缺挂载系统。
##     注意这 6 件的底面比原点低 0.63~2.12 m（探针 SUNK 标记），抬底边这步对它们是必需的。
##   Prop_Support 0.20 x 1.71 x 2.04、底 y=+1.21 —— 是个悬空支架，要挂到屋檐下。
##   Prop_ExteriorBorder_Corner/Straight1/Straight2 高只有 0.13 m 的地面压条，
##     脱离台基摆在地上看不见。
const CC0_SKIP := [
	"Prop_MetalFence_Simple", "Prop_MetalFence_Ornament",
	"Prop_Chimney", "Prop_Chimney2",
	"Prop_Vine1", "Prop_Vine2", "Prop_Vine4", "Prop_Vine5", "Prop_Vine6", "Prop_Vine9",
	"Prop_Support",
	"Prop_ExteriorBorder_Corner", "Prop_ExteriorBorder_Straight1",
	"Prop_ExteriorBorder_Straight2",
]
const FENCE_STEP := 2.15      # 栅栏长 2.06 m + 0.09 缝，接缝不重叠

## --gen=<N>：把**图生 3D 的产物**（`assets/props/gen_*.glb`）当少量地标摆 N 个。
## 这两个文件实测过（`tools/probe_cc0.gd`）：各 **40,000 三角**、高 1.99 m、
## 底面在原点下 1.00 m、**glb 里不带任何材质/贴图**（Hunyuan3D 的 shape 通道只出几何）。
## 40k 是手搓 pine(126) 的 **317 倍**，所以绝不能进高频散布 —— 120 个就是 480 万面。
## 走法：先用 `_cc0_instance()` 复用"抬底边 + 覆盖材质"两步（它对无材质件是必需的），
## 之后再用 `tools/make_game_ready.py` 那条 Blender 管线减面，才谈铺量。
const GEN_GLB := [
	"res://assets/props/gen_tree1.glb",
	"res://assets/props/gen_guard.glb",
]


## 把资产名拼成 glTF 路径
static func _cc0_path(nm: String) -> String:
	return "res://assets/props/%s.gltf" % nm

## 卡通化工具：和图生 3D 件共用同一套 toon 配方，避免两边各写一份「卡通」。
const TOON := preload("res://scripts/toon.gd")

## 玩家模型以 assets-2d/art 下的男女金发立绘为准，见 tools/make_toon_players.py。
const PLAYER_MODELS := {
	"male": preload("res://assets/chars/player_male_gold.glb"),
	"female": preload("res://assets/chars/player_female_gold.glb"),
}
## NPC 延用现有的 12,000 三角 LOD。
const CHAR_L1 := [
	preload("res://assets/chars/npc_male_lod1.glb"),
	preload("res://assets/chars/npc_female_lod1.glb"),
]
## 职业专属模型（图生 3D + 立绘烘贴，12k 三角，与 CHAR_L1 同面数）。
## 这些模型没有骨骼与动画（shape 通道只给水密网格），所以只能做静态立牌 ——
## 而 NPC 本来就只播 idle（仿真里位置是年级变化的），静态可接受。
## 职业 → 模型的口径与 Python 侧 demo/virtual_world.py 的 VOCATION_SKIN 对齐。
const CHAR_ROLE := {
	"warrior": preload("res://assets/chars/npc_smith.glb"),
	"merchant": preload("res://assets/chars/npc_merchant.glb"),
	"mage": preload("res://assets/chars/npc_farmer.glb"),
	"noble": preload("res://assets/chars/npc_boy.glb"),
}
## 仿真侧职阶 → 外观分组。分组名沿用 Python 侧 VOCATION_SKIN 的 skin key，
## 这样两侧口径一致，改职阶表时两边一起改。
## 未收录的职阶走通用 CHAR_L1（哈希分配性别），不硬套职业模型。
## 其中 guard / scholar / elder / villager 四组没有 glb，走 AF.make_npc 手搓网格。
const VOCATION_GROUP := {
	"剑士": "warrior", "弓手": "warrior", "猎户": "warrior", "守林人": "warrior", "探界者": "warrior",
	"骑士": "warrior", "教堂杂役": "warrior", "教区祭司": "warrior",
	"战士": "warrior", "铁匠": "warrior", "农民": "warrior", "矿工": "warrior",
	"樵夫": "warrior", "渔夫": "warrior",
	"商人": "merchant", "行商": "merchant", "大商人": "merchant", "酒保": "merchant",
	"信使": "merchant", "御风船员": "merchant",
	"见习法师": "mage", "法师": "mage", "宫廷法师": "mage", "冰晶技师": "mage",
	"符文匠": "mage", "魔工师": "mage", "魔药师": "mage", "医者": "mage", "学徒": "mage",
	"教授": "mage", "宫廷学士": "mage", "书记官": "mage", "贤者": "mage", "圣者": "mage",
	"魔法帝": "mage", "解构者": "mage",
	"吟游诗人": "noble",
	# 手搓全身原型（AF.make_npc）承接此前未收录、原本掉进通用 LOD 的职阶。
	"枪兵": "guard", "刺客": "guard", "巡夜人": "guard", "游侠队长": "guard",
	"城卫长": "guard", "圣殿骑士": "guard", "剑术大师": "guard", "剑尊": "guard",
	"剑帝": "guard", "勇者": "guard",
	"抄写员": "scholar", "战地医官": "scholar", "营造师": "scholar", "毒药师": "scholar",
	"教区主教": "elder", "大主教": "elder", "慈悲者": "elder", "光辉": "elder",
	"牧人": "villager", "厨师": "villager", "裁缝": "villager", "木匠": "villager",
	"车夫": "villager", "码头工": "villager", "向导": "villager", "药圃工": "villager",
	"织匠": "villager", "陶工": "villager", "驯兽师": "villager", "拾荒者": "villager",
	"行会商人": "merchant",
}
## 调色只做很轻的偏移：整张 albedo 一起乘，皮肤也会跟着变，所以幅度必须小。
## 真正的换装/换发要等 B 路线的模块化体型，这里不假装能做到。
const TINTS := [
	Color(1.0, 1.0, 1.0), Color(0.95, 0.98, 1.05),
	Color(1.05, 0.97, 0.91), Color(0.96, 1.03, 0.97),
]

const WORLD_SIZE := 60.0      # 桥接默认 --world-size 60（仿真坐标 0..60）
const UNIT := 2.0             # 仿真 1 单位 = 2 米
const SHOT_FRAMES := 90

var client: Node
var player: CharacterBody3D
var hud: Label
var terrain = null
var _terrain_stats := {}
var _assets_on := true           # --assets=0 回到 P3 的纯地形基线，做 A/B 用
var _prop_count := 120           # --props=<N>
var _cc0_on := false             # --cc0=1 道具改用现成 CC0 模型
var _gen_count := 0              # --gen=<N> 摆 N 个图生 3D 地标（gen_*.glb）
var _asset_stats := {}
var _bld_root: Node3D = null
var _prop_root: Node3D = null
var _scn_root: Node3D = null      # 景观地标（教堂/水井/桥/墓碑），客户端侧
## 可动地标节点（风车帆叶）。纯客户端视觉，不碰仿真、不进 state_hash。
var _spinners: Array = []
var _spin_on := true              # --spin=0 关掉，做 A/B 截图用
var _spin_rpm := 4.2              # 每分钟转数（老式风车的典型值）
var _bld_sig := ""               # 建筑表指纹；变了才重建，避免每 tick 抖动
var _bld_src := "兜底"           # "服务端" / "兜底"，给 HUD 和排查用
var _bld_list: Array = []        # 本轮实际建出来的楼（位置/占地/朝向），栅栏按它摆
var _tp := Vector2.ZERO
var _tp_set := false

var _agents := {}
var _agent_root: Node3D
var _hand_npc_meshes := {}       # role → ArrayMesh 缓存（同类 NPC 共用一张网格）
var _npc_tris := 0
var _npc_cap := 0
var _annex_force := -1      # --annex=<0-3> 强制户型附件做验收/对比；-1 走坐标 hash（正式口径）
var _perf_on := false
var _perf_t := 0.0
## P2 渲染：倒角描边材质 + 可调参数（用来把变量真正跑出来对比）
var _toon_outline: Material = null
var _toon_mode := 1              # 0=原样 1=toon 漫反射 2=不受光（当前贴图下会过曝，别用）
var _want_outline := true
var _outline_width := 0.03       # 0.02 在 7 m 取景几乎看不见，0.05 偏粗，0.03 是实测折中
var _fog_density := 0.004        # --fog= 覆盖；0.004 在 240 m 世界上会把远景糊成一整片
var _topdown_m := 0.0            # --topdown=<米> 正射俯视边长，定位画面问题用
var _topdown_at := Vector2.ZERO  # --topdown-at=x,z 把俯视中心挪到指定世界坐标
## --eye=x,z,tx,tz  街面视角：把相机放到 (x,z) 眼高 1.6 m，朝 (tx,tz) 看。
## 为什么要它：正射俯视**量不出薄片体在街面长什么样**（0.12 m 厚的栅栏从上面看
## 必然是一条线，这既不是缺陷也不是过关证据）。要证"像不像围栏"只能平着拍。
var _eye_on := false
var _eye_from := Vector2.ZERO
var _eye_to := Vector2.ZERO
var _shadow_on := true           # --shadow=0 关太阳阴影，用来二分"白斑是阴影还是着色"
var _cam_len := 7.0
var _player_gender := "male"
var _player_body = null
var _status := "启动中"
var _snap: Dictionary = {}
var _shot_path := ""
var _shot_frames := SHOT_FRAMES
var _shot_seconds := 0.0
var _shot_done := false
var _elapsed := 0.0
var _frame := 0
var _selftest := false
var _selftest_printed := false
var _first_snap_logged := false
var _pos_start := Vector3.ZERO


func _ready() -> void:
	_parse_args()
	_build_env()
	_build_ground()
	_build_player()
	if _tp_set:
		player.position = Vector3(_tp.x, float(terrain.ground_y(_tp)), _tp.y)
		print("[tp] 玩家放到 (%.1f, %.1f) 地面高 %.2f m" % [_tp.x, _tp.y, player.position.y])
	_build_hud()
	if _topdown_m > 0.0:
		# 正射俯视：定位"画面哪块不对"时用，比沿射线瞎采样快得多
		# 自动命名的节点取不到（get_node("SpringArm3D") 实测报 Node not found），按名字递归找
		var pc := player.find_child("Camera3D", true, false)
		if pc is Camera3D:
			(pc as Camera3D).enabled = false
		var cam := Camera3D.new()
		cam.name = "TopDownCam"
		cam.projection = Camera3D.PROJECTION_ORTHOGONAL
		cam.size = _topdown_m
		cam.position = Vector3(_topdown_at.x,
			float(terrain.ground_y(_topdown_at)) + _topdown_m * 1.4, _topdown_at.y)
		cam.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
		cam.current = true
		add_child(cam)
		print("[topdown] 正射俯视 %.0f m @ (%.1f, %.1f) 高 %.1f" % [
			_topdown_m, _topdown_at.x, _topdown_at.y, cam.position.y])
	if _eye_on:
		# 街面平视：关掉玩家相机，用一个固定相机水平看向目标点。
		# 这是唯一能判断"薄片体在人的高度读作什么"的机位。
		var pc2 := player.find_child("Camera3D", true, false)
		if pc2 is Camera3D:
			(pc2 as Camera3D).enabled = false
		var ec := Camera3D.new()
		ec.name = "EyeCam"
		ec.fov = 60.0
		ec.position = Vector3(_eye_from.x,
			float(terrain.ground_y(_eye_from)) + 1.6, _eye_from.y)
		ec.current = true
		# **必须先 add_child 再 look_at**：`Node3D.look_at()` 要求节点已在树里，
		# 否则只报 `!is_inside_tree()` 并静默不改朝向 —— 第一版就栽在这儿，
		# 相机一直是默认朝 -Z，拍出来的"街面图"里栅栏根本不在画面内。
		# 同一个坑本轮在 tools/probe_cc0.gd 也踩过一次。
		add_child(ec)
		ec.look_at(Vector3(_eye_to.x,
			float(terrain.ground_y(_eye_to)) + 0.9, _eye_to.y), Vector3.UP)
		print("[eye] 街面相机 (%.1f, %.1f) 高 %.2f → 看 (%.1f, %.1f) 高 %.2f 朝 %.0f deg" % [
			_eye_from.x, _eye_from.y, ec.position.y,
			_eye_to.x, _eye_to.y, float(terrain.ground_y(_eye_to)) + 0.9,
			ec.rotation_degrees.y])
	_agent_root = Node3D.new()
	_agent_root.name = "Agents"
	add_child(_agent_root)
	client = preload("res://scripts/world_client.gd").new()
	client.name = "WorldClient"
	client.snapshot_ready.connect(_on_snapshot)
	client.status_changed.connect(_on_status)
	add_child(client)


func _parse_args() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--shot="):
			_shot_path = arg.substr(7)
		elif arg.begins_with("--player-gender="):
			var gender := arg.get_slice("=", 1)
			if PLAYER_MODELS.has(gender):
				_player_gender = gender
			else:
				push_warning("--player-gender must be male or female")
		elif arg.begins_with("--shot-frames="):
			_shot_frames = int(arg.substr(14))
		elif arg.begins_with("--shot-seconds="):
			_shot_seconds = float(arg.substr(15))
			# 给了秒数就必须关掉帧触发，否则默认的 90 帧会先命中。
			# 实测后果有两个：[perf] 要累计 2 秒 delta 才打印，永远出不来；
			# 而 HUD 里的 FPS 是在第 90 帧读的，计数器还没稳定，会报成 1。
			_shot_frames = 0
		elif arg.begins_with("--shadow="):
			_shadow_on = arg.substr(9) != "0"
		elif arg.begins_with("--topdown="):
			_topdown_m = float(arg.substr(10))
		elif arg.begins_with("--topdown-at="):
			# --topdown-at=x,z  把正射俯视的中心挪到指定世界坐标（默认锁在原点，
			# 边缘建筑就拍不进画面，定位单体几何问题时必须能挪）
			var pa := arg.substr(13).split(",")
			if pa.size() == 2:
				_topdown_at = Vector2(float(pa[0]), float(pa[1]))
		elif arg.begins_with("--eye="):
			# --eye=x,z,tx,tz  街面视角：相机放在 (x,z) 眼高 1.6 m，看向 (tx,tz)
			var e := arg.substr(6).split(",")
			if e.size() == 4:
				_eye_from = Vector2(float(e[0]), float(e[1]))
				_eye_to = Vector2(float(e[2]), float(e[3]))
				_eye_on = true
		elif arg.begins_with("--fog="):
			_fog_density = float(arg.substr(6))
		elif arg.begins_with("--tp="):
			# --tp=x,z  把玩家瞬移到世界坐标（验证地形用，不参与仿真）
			var parts := arg.substr(5).split(",")
			if parts.size() == 2:
				_tp = Vector2(float(parts[0]), float(parts[1]))
				_tp_set = true
		elif arg.begins_with("--npcs="):
			_npc_cap = int(arg.substr(7))
		elif arg.begins_with("--annex="):
			# 强制户型附件（调试用）：1=边棚 2=台阶花箱 3=木柴堆。默认 -1 走 hash。
			_annex_force = int(arg.substr(8))
		elif arg.begins_with("--assets="):
			_assets_on = arg.substr(9) != "0"
		elif arg.begins_with("--props="):
			_prop_count = int(arg.substr(8))
		elif arg.begins_with("--cc0="):
			_cc0_on = arg.substr(6) != "0"
		elif arg.begins_with("--gen="):
			_gen_count = int(arg.substr(6))
		elif arg.begins_with("--spin="):
			_spin_on = arg.substr(7) != "0"
		elif arg == "--perf":
			_perf_on = true
		elif arg.begins_with("--toon="):
			_toon_mode = int(arg.substr(7))
		elif arg.begins_with("--outline-width="):
			_outline_width = float(arg.substr(16))
		elif arg.begins_with("--cam="):
			_cam_len = float(arg.substr(6))
		elif arg.begins_with("--outline="):
			_want_outline = arg.substr(10) != "0"
		elif arg == "--selftest":
			_selftest = true


func _build_env() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.33, 0.55, 0.90)
	sky_mat.sky_horizon_color = Color(0.78, 0.87, 0.96)
	sky_mat.ground_bottom_color = Color(0.24, 0.27, 0.23)
	sky_mat.ground_horizon_color = Color(0.78, 0.87, 0.96)
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.55
	# P2 口径：线性色调映射保住平涂色，不叠 AO/glow（写实味全来自这两项），
	# 只留一层薄雾对齐概念图 01 的山谷晨光
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.tonemap_exposure = 1.0
	env.glow_enabled = false
	env.ssao_enabled = false
	env.fog_enabled = true
	env.fog_light_color = Color(0.80, 0.86, 0.93)
	env.fog_light_energy = 1.0
	env.fog_density = _fog_density
	var we := WorldEnvironment.new()
	we.name = "WorldEnvironment"
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-46.0, -35.0, 0.0)
	sun.light_energy = 0.9
	sun.light_color = Color(1.0, 0.97, 0.92)
	sun.shadow_enabled = _shadow_on
	add_child(sun)

	_toon_outline = ShaderMaterial.new()
	_toon_outline.shader = preload("res://assets/toon_outline.gdshader")
	_toon_outline.set_shader_parameter("outline_width", _outline_width)
	_toon_outline.set_shader_parameter("outline_color", Color(0.045, 0.045, 0.07, 1.0))


func _build_ground() -> void:
	# P3：平地换成 terrain.gd 的高度场网格。建筑位同时当 bake 的 anchors，
	# 让道路真的连到房子门口，而不是各画各的。
	# P4：anchors 从 3 个扩到 5 个（新增 workshop / garden 两点），所以地形统计会动；
	# --assets=0 退回 P3 那 3 个 anchor 的基线，便于 A/B 对比。
	var anchors := ANCHORS.duplicate()
	if _assets_on:
		for at in FALLBACK_AT:
			if not anchors.has(at):
				anchors.append(at)
	terrain = TW.new()
	terrain.name = "Terrain"
	add_child(terrain)
	terrain.build(anchors, "res://assets/terrain3d.gdshader")
	_terrain_stats = terrain.stats
	print("[terrain] anchors=%d %s" % [anchors.size(), JSON.stringify(_terrain_stats)])

	if _assets_on:
		_build_assets()


func _build_assets() -> void:
	## 建筑根节点和道具根节点分开，因为建筑表会被服务端下发、增删，
	## 而道具是本地按占用图层拒绝采样铺的 —— 建筑一变，道具就得重铺（否则会压进墙里）。
	_bld_root = Node3D.new()
	_bld_root.name = "Buildings"
	add_child(_bld_root)
	_prop_root = Node3D.new()
	_prop_root.name = "Props"
	add_child(_prop_root)
	_scn_root = Node3D.new()
	_scn_root.name = "Scenery"
	add_child(_scn_root)
	# 先用兜底表起一帧，保证 bridge 还没连上时画面不是空的。
	_sync_buildings(true)


## 权威建筑表 → 场景。服务端 b 字段格式：[[type, gx, gy, owner], ...]
## 只在指纹变化时重建，否则每个 tick 都会重铺 120 个道具。
func _sync_buildings(force := false) -> void:
	if not _assets_on or _bld_root == null:
		return
	var list: Array = []
	var src := "桥接"
	var raw: Variant = _snap.get("b", null)
	if _snap.get("_fake", false):
		src = "离线"          # world_client 的降级快照，字段形状与桥一致，画面不空
	if typeof(raw) == TYPE_ARRAY:
		list = raw
	else:
		# 兜底：老版桥没发 b 字段。把硬编码表换算成**同一种数据结构**再走同一条建造代码。
		# 之前这里是一条独立分支，两边产出的东西不一样，改一处漏一处。
		src = "兜底"
		for i in BUILDINGS.size():
			var at: Vector2 = FALLBACK_AT[i]
			list.append([String(BUILDINGS[i].kind), at.x / UNIT + WORLD_SIZE * 0.5,
						at.y / UNIT + WORLD_SIZE * 0.5, -1.0])

	var positions := PackedStringArray()
	for e in list:
		var row: Array = e
		positions.append(JSON.stringify([String(row[0]), float(row[1]), float(row[2])]))
	positions.sort()
	var sig := ";".join(positions)
	if not force and sig == _bld_sig:
		# 几何没变就不重建，但**数据源**该记还是记 —— 离线兜底表和硬编码表算出来的
		# 指纹完全相同（实测 sig 相等），不更新这里的话 HUD 会一直停在"兜底"。
		_bld_src = src
		return
	_bld_sig = sig
	_bld_src = src

	for c in _bld_root.get_children():
		c.queue_free()
	terrain.call("clear_occupancy")

	var tri := 0
	var glb_hits := 0
	var annexes := 0
	var cells := 0
	var built := 0
	var worst_seat := 0.0
	_bld_list = []
	for e in list:
		var row: Array = e
		var kind := String(row[0])
		if not AF.STYLE.has(kind):
			continue          # 服务端以后可能加新类型，认不出就跳过，不让整个快照崩掉
		var gx := float(row[1])
		var gy := float(row[2])
		var pos := _to_world(gx, gy)
		# 服务端不发朝向。用网格坐标推一个稳定角 —— 同一栋房子永远同一个朝向，
		# 不会因为重连或换 tick 而转圈。
		var yaw := float(_salt(int(gx) * 97 + int(gy) * 31) % 360)
		var th := deg_to_rad(yaw)
		var cs := cos(th)
		var sn := sin(th)

		# 选址体检 + 地形拟合共用同一组角点：**必须按旋转后**的 footprint 取，
		# 上一版采的是轴对齐四角，和实际朝向不符，所以那个 16.96 m 本身就带误差。
		# 选址体检 + 地形拟合 + 占用标记共用**同一个半宽**：裙板半宽（FOOT×SKIRT_INFLATE/2）。
		# 上一版这里用 FOOT/2，而 `AF.make()` 铺出去的裙板是 FOOT×1.15 ——
		# 于是地基外圈那 0.075×FOOT 从没被量过，坡上仍会露缝；占用矩形也小了一圈，
		# 变成"看得见的地基、撞不到的边界"。三处必须同一个口径，来源只有 SKIRT_INFLATE。
		# glb 与程序化的占地是**两套口径**：glb 实测 4 m 见方，FOOT 表是给程序化兜底填的，
		# library 差到 62%。台基、采样、占用三者共用这一个半宽，所以只在这里选表。
		var glb := "res://assets/buildings/%s.glb" % kind
		var has_glb := ResourceLoader.exists(glb)
		var f := (AF.foot_imported(kind) if has_glb else AF.foot_for(kind)) \
			* float(AF.SKIRT_INFLATE) * 0.5
		var hmax := -INF
		var hmin := INF
		# 5×5 二十五格高度全部留下：台基要按格分别填，不能只留 hmax/hmin。
		# 上一版只留两个极值，台基四面都撑到最低角 —— 高侧也长出一堵墙，
		# 实测 `logs/p34_base_eave.png` 里 4.6 m 的体积一点没减少。
		# 3×3 改 5×5 是第二步：3 格的台阶跨度 1.5 m，街面读作"墙塌了一块"（`p35_tiled_eave.png`）。
		var gn := BASE_GRID
		var hts := PackedFloat32Array()
		hts.resize(gn * gn)
		var qi := 0
		for iz in gn:
			for ix in gn:
				var sx := -1.0 + 2.0 * float(ix) / float(gn - 1)
				var sz := -1.0 + 2.0 * float(iz) / float(gn - 1)
				var lx: float = float(sx) * f.x
				var lz: float = float(sz) * f.y
				# Godot 绕 Y 轴：x' = x·cos + z·sin，z' = -x·sin + z·cos
				var gx_w: float = pos.x + lx * cs + lz * sn
				var gz_w: float = pos.z - lx * sn + lz * cs
				var hh := float(terrain.ground_y(Vector2(gx_w, gz_w)))
				hts[qi] = hh
				qi += 1
				hmax = maxf(hmax, hh)
				hmin = minf(hmin, hh)
		var spread := hmax - hmin
		worst_seat = maxf(worst_seat, spread)
		if spread >= 1.0:
			print("[seat] %s @ (%.0f,%.0f) yaw=%.0f 占地高差 %.1f m 面=%s" % [
				kind, pos.x, pos.z, yaw, spread, String(terrain.surface(Vector2(pos.x, pos.z)))])

		# 楼体下沉：把高差的一部分吃掉，让台基矮下来。
		# 4 m 高差的房子原本要 4.6 m 台基，从坡下看就是一堵墙（`logs/p36_tiled_eave.png`，
		# 五版几何微调都只是"把墙切得更细"）。根因是高差本身，不是几何形状。
		# 下沉不改占用与选址口径（两者都只按 XZ 算），只把楼按下 30% 高差、最多 1.2 m；
		# 代价是上坡侧墙脚埋进地形、一楼窗台矮一截 —— 真实的坡地建筑本来就是这么盖的。
		var sink := minf(spread * SINK_RATIO, SINK_MAX)
		var skirt := spread + 0.6 - sink
		# 0.6 m 是入土余量：裙板底边必须确实在地面之下，否则等于悬空换了个地方。
		var seat_y := hmax - sink
		var node := MeshInstance3D.new()
		node.name = "%s_%d_%d" % [kind, int(gx), int(gy)]
		node.position = Vector3(pos.x, seat_y, pos.z)
		node.rotation_degrees.y = yaw
		_bld_root.add_child(node)
		var glb_path := glb
		if has_glb:
			var scene := load(glb_path) as PackedScene
			var inst: Node = scene.instantiate() if scene != null else null
			if inst is Node3D:
				node.add_child(inst)
				# 全项目统一 3D 卡通：**保留烘焙贴图**，只把渲染模式切成 toon。
				# 依据：玩家走 gold（手绘贴图）路线，建筑不能反过来退成纯色。
				TOON.apply_tree(inst, _toon_outline, _toon_mode, _want_outline)
				# 尺寸微调三档（-6% / 原样 / +6%）：同型楼也拉开一点大小差。
				# 6% 在 SKIRT_INFLATE 的余量里，FOOT_GLB 口径不用跟着动。
				var sc_i := _salt(int(gx) * 71 + int(gy) * 13) % 3
				var sc_tab := [0.94, 1.0, 1.06]
				var sc_v: float = float(sc_tab[sc_i])
				if absf(sc_v - 1.0) > 0.001:
					(inst as Node3D).scale = Vector3.ONE * sc_v
				_seat_imported_building(node, inst, f, skirt, hts, seat_y)
				# 户型附件（P34）：4 选 1（无 / 边棚 / 台阶花箱 / 木柴堆）。
				# 和朝向、尺寸用**不同的盐**，避免"转得最多的楼恰好附件也最多"这类耦合。
				# 附件不写占用 —— 与道具同口径，写占用会把可行走格切碎。
				var annex_i := _annex_force if _annex_force >= 0 else _salt(int(gx) * 53 + int(gy) * 17) % 4
				if annex_i > 0:
					var kinds := ["", "shed", "steps", "firewood"]
					var ak: String = kinds[annex_i]
					var am := AF.make_annex(ak, _toon_mode)
					if am != null:
						var an := MeshInstance3D.new()
						an.name = "annex_" + ak
						an.mesh = am
						var fh2 := AF.foot_imported(kind)
						var off := Vector3.ZERO
						match ak:
							"shed":
								off = Vector3(fh2.x * 0.5 + 1.05, 0.02, -fh2.y * 0.3)
							"steps":
								off = Vector3(0.0, 0.02, fh2.y * 0.5 + 0.42)
							"firewood":
								off = Vector3(-fh2.x * 0.5 + 0.75, 0.02, fh2.y * 0.42)
						# 附件 y 贴地形。附件中心偏移常超出台基（棚到 3.07 m，台基半宽只有
						# 2.32 m），挂死在台基顶的话，附件落在下坡侧就会悬空。
						# 取附件中心的地形高度与台基顶谁低用谁：上坡侧地形高 → 附件保持
						# 台基顶（埋进土里读作贴坡）；下坡侧低 → 落到坡面（独立小棚贴墙）。
						var ax_w: float = node.position.x + off.x * cs + off.z * sn
						var az_w: float = node.position.z - off.x * sn + off.z * cs
						var gy_a := float(terrain.ground_y(Vector2(ax_w, az_w)))
						off.y = minf(0.02, gy_a - node.position.y + 0.02)
						an.position = off
						node.add_child(an)
						annexes += 1
				glb_hits += 1
			elif inst != null:
				inst.free()
		if node.get_child_count() == 0:
			node.mesh = AF.make(kind, 1.0, _toon_mode, skirt)
		tri += _tris_of(node)
		# 占用按旋转后的包围盒标 —— 裙板比 FOOT 大一圈，不跟着放大就会新造一个
		# "看得到、撞不到"：人能走进地基里。代价是挡人格数比按 FOOT 时多。
		var ax := absf(cs) * f.x + absf(sn) * f.y
		var az := absf(sn) * f.x + absf(cs) * f.y
		cells += int(terrain.call("mark_blocked_rect",
			Vector2(pos.x, pos.z), Vector2(ax * 2.0, az * 2.0)))
		_bld_list.append({"name": str(node.name), "pos": pos, "foot": _foot(kind),
			"yaw": yaw, "blocked_half": Vector2(ax, az) + Vector2.ONE * TW.OCCUPANCY_PAD})
		built += 1

	_asset_stats = {
		"buildings": built, "bld_src": src, "glb_hits": glb_hits, "annexes": annexes,
		"props_placed": 0, "props_tried": 0, "asset_tris": tri, "bld_tris": tri,
		"blocked_cells": cells, "occ_cells": int(terrain.occ_cells),
		"seat_spread_max": snappedf(worst_seat, 0.01),
	}
	_place_scenery()
	_place_props()
	_place_fences()
	_place_landmarks()
	_place_generated()
	if player != null and not _tp_set and terrain.blocked(Vector2(player.position.x, player.position.z)):
		_place_player_at_plaza()
	# 占用图层会被景观件继续改写（教堂/风车/瞭望塔/界标柱脚都标了格子），
	# 而 _asset_stats 是在那之前写的 —— 不回填的话 HUD 上的"挡人 N 格"是旧值。
	_asset_stats["occ_cells"] = int(terrain.occ_cells)
	# 装配链到这里才全部结束，日志只有在这个位置打才是真数。
	print("[assets] %s" % JSON.stringify(_asset_stats))


## Imported models can have a centered pivot and a flat base. Align their
## actual underside, then fill the gap to the sampled low point of the lot.
func _seat_imported_building(node: MeshInstance3D, model: Node3D, half: Vector2, skirt: float,
		hts := PackedFloat32Array(), base_y := 0.0) -> void:
	var meshes := model.find_children("*", "MeshInstance3D", true, false)
	if model is MeshInstance3D:
		meshes.push_front(model)
	var to_local := node.global_transform.affine_inverse()
	var floor_y := INF
	for child in meshes:
		var mesh := child as MeshInstance3D
		if mesh.mesh != null:
			var bounds: AABB = (to_local * mesh.global_transform) * mesh.get_aabb()
			floor_y = minf(floor_y, bounds.position.y)
	if is_finite(floor_y):
		model.position.y -= floor_y
	if hts.size() == BASE_GRID * BASE_GRID:
		_build_base_tiled(node, half, hts, base_y)
	else:
		# 没有 25 格高度时退回逐级内收台基（程序化兜底路径走不到这里，但保住接口）。
		var base := AF.Parts.new()
		base.scale = TW.PALETTE_SCALE
		AF.add_base(base, Vector2(half.x * 2.0, half.y * 2.0), skirt)
		node.mesh = base.to_mesh(_toon_mode)


## 25 格分级台基（5×5）：**每格按自己的地形高度填**，高侧几乎不露，低侧才起挡土墙。
##
## 这是"贴合坡面"的关键。旧实现（单块 box，或四面等高的分层版）都把台基撑到
## 最低角的高度 —— 一栋 4 m 高差的房子四面都是 4.6 m 的墙，俯视还多出一整圈灰台，
## 地图因此读作"灰台子上摆模型"（`logs/p33_buildings_top.png` / `p34_base_eave.png`）。
##
## 分格后每格只填自己那一格的落差：上坡格 fill 只剩 0.6 m 入土余量，读作贴地；
## 下坡格才是完整挡土墙。相邻格高差处自然露出竖直面，那正是台地的层理。
## 占用矩形不受影响（仍按 `SKIRT_INFLATE` 全宽标），所以"看得到、撞不到"没有新开口。
const BASE_GRID := 5
const BASE_MIN_FILL := 0.6      # 入土余量：任何一格都不能悬空
## 楼体下沉：吃掉高差的这个比例，且不超过 SINK_MAX 米。
## 系数是保守取的 —— 再大就会把一楼窗台整排埋掉，房子读作"半地下室"。
const SINK_RATIO := 0.30
const SINK_MAX := 1.2

func _build_base_tiled(node: MeshInstance3D, half: Vector2, hts: PackedFloat32Array, base_y: float) -> void:
	var p := AF.Parts.new()
	p.scale = TW.PALETTE_SCALE
	var n := BASE_GRID
	var cw := half.x * 2.0 / float(n)
	var cd := half.y * 2.0 / float(n)
	for iz in n:
		for ix in n:
			var h: float = hts[iz * n + ix]
			var fill: float = maxf(base_y - h + BASE_MIN_FILL, BASE_MIN_FILL * 0.5)
			var cx := -half.x + cw * (float(ix) + 0.5)
			var cz := -half.y + cd * (float(iz) + 0.5)
			# 土石渐变：填得多的低侧是石砌挡土墙，填得少的高侧是土坡。
			# 旧版整块用 STONE_DARK（灰），和薄荷绿地形对比最强，是"灰台子"观感的主因之一。
			var col := AF.DIRT.lerp(AF.STONE_DARK, clampf(fill / 3.0, 0.0, 1.0))
			# +0.02 让相邻格轻微咬合，避免共面闪烁
			p.box(Vector3(cw + 0.02, fill, cd + 0.02),
				Vector3(cx, 0.02 - fill * 0.5, cz), col)
	node.mesh = p.to_mesh(_toon_mode)


func _foot(kind: String) -> Vector2:
	## 唯一来源在 `asset_factory.gd` 的 FOOT 表（builders 自己也从它读 w/d）。
	## 这里不再抄第二份 —— 之前两份靠人肉对齐，改一处就会漏另一处。
	return AF.foot_for(kind)


## 景观地标：教堂 / 水井 / 石拱桥 / 墓碑组。
## 这四个类型**服务端不认识**（`AF.STYLE_SCENERY` 的注释写了原因），所以它们是
## 客户端地标，和马车同一类。教堂带"任务点"语义，最终应该进服务端类型表 ——
## 但那会改变初始建筑 `rng.choice` 的结果分布，也就是改 `state_hash()`，
## 属世界语义变更，要单独决策，不能顺手加。
const SCENERY := ["church", "well", "bridge", "grave",
	"windmill", "watchtower", "millstone", "archway"]


## 找一段**路**，返回中心点和路的走向（单位向量）。
## 判据：中心是 dirt，沿某个轴向 ±2 m 也是 dirt（路在延伸），
## 而垂直向 ±2.5 m 不是 dirt（路有边界，不是广场）。广场不满足第二条，所以不会误选。
func _find_on_road() -> Dictionary:
	var z := -50.0
	while z <= 50.0:
		var x := -50.0
		while x <= 50.0:
			var c := Vector2(x, z)
			if bool(terrain.inside(c)) and String(terrain.surface(c)) == "dirt":
				for axis in [0, 1]:
					var d := Vector2(1.0, 0.0) if axis == 0 else Vector2(0.0, 1.0)
					var n := Vector2(d.y, d.x)
					var along_ok := true
					var across_ok := true
					for k in [-2.0, 2.0]:
						var q: Vector2 = c + d * float(k)
						if not bool(terrain.inside(q)) or String(terrain.surface(q)) != "dirt":
							along_ok = false
					for k2 in [-2.5, 2.5]:
						var q2: Vector2 = c + n * float(k2)
						if not bool(terrain.inside(q2)) or String(terrain.surface(q2)) != "dirt":
							continue
						across_ok = false
					if along_ok and across_ok:
						# 还要**这块地干净**：路是接到家门口的，只验 dirt 会把界标压到房子上
						# （实测第一版 archway 就落在 house 的锚点 (-14,-10) 上）。
						# 判据和 _find_spot 同一个 _area_free，尺寸按裙板算。
						# 界标的通道方向是局部 Z（柱脚在局部 ±X），所以 yaw 要让局部 X
						# 落到垂直于路的方向上。
						var yaw3 := rad_to_deg(atan2(d.x, d.y))
						var half := _skirt_half("archway")
						if (_area_free(c, half.x, half.y, yaw3)
								and not terrain.street_within(c + n * half.x * 0.58, 1.1)
								and not terrain.street_within(c - n * half.x * 0.58, 1.1)):
							return {"ok": true, "at": c, "dir": d, "d": c.length(), "yaw": yaw3}
			x += 2.0
		z += 2.0
	return {"ok": false, "at": Vector2.ZERO, "dir": Vector2.RIGHT, "d": INF}


## 一个 yaw 朝向、半宽 hx/hz 的矩形，是否"能放东西"：在界内、不被挡、不是水。
## **这是唯一的干净性判据** —— _find_spot 和 _find_on_road 都走它。
##
## 采样点是 **3x3 九点**（四角 + 四边中点 + 中心），不是只测四角。
## 只测四角会被抓到的原因（本轮实测）：宽 7.6 m、深 1.8 m 的界标横着盖在房子上时，
## 四角可以全在房子 AABB 之外、中心却在里面 —— **角点测试不等于重叠测试**。
## 九点仍然不是完备的矩形相交判定（极端细长的矩形仍可能漏），但它把最常见的
## "横跨一个障碍"覆盖了，代价是 9 次查询，比再做一次 AABB 相交便宜且好读。
##
## 调用方传的半宽必须是 **裙板半宽**（FOOT×SKIRT_INFLATE/2），不是 FOOT/2：
## 实测过按 FOOT/2 检查会让风车/瞭望塔的地基边缘压到水上（p28_windmill_eye.png 右下）。
func _area_free(center: Vector2, hx: float, hz: float, yaw: float) -> bool:
	var th := deg_to_rad(yaw)
	var cs := cos(th)
	var sn := sin(th)
	for sx in [-1.0, 0.0, 1.0]:
		for sz in [-1.0, 0.0, 1.0]:
			var lx: float = float(sx) * hx
			var lz: float = float(sz) * hz
			var q := Vector2(center.x + lx * cs + lz * sn, center.y - lx * sn + lz * cs)
			if not bool(terrain.inside(q)) or bool(terrain.blocked(q)):
				return false
			if String(terrain.surface(q)) == "water":
				return false
	return true


## 裙板半宽（FOOT×1.15 的一半）。和 asset_factory 里裙板的 1.15 是同一个口径，
## 所以这个系数只在 AF.SKIRT_INFLATE 一处定义。
func _skirt_half(kind: String) -> Vector2:
	return AF.foot_for(kind) * float(AF.SKIRT_INFLATE) * 0.5


## 按半径环带 + 等分角度找一个能放下**该 kind 裙板**的点。
## 扫描顺序固定，不吃随机 —— 和仿真那边"抽签次数/顺序不能变"同一纪律。
func _find_spot(kind: String, r0: float, r1: float, off: int) -> Dictionary:
	var half := _skirt_half(kind)
	var r := r0
	while r <= r1:
		var n := maxi(16, int(r * 2.2))
		for k in n:
			var a := TAU * float((k + off) % n) / float(n)
			var c := Vector2(cos(a), sin(a)) * r
			var yaw := float(_salt(int(r * 10.0) * 31 + k) % 360)
			if _area_free(c, half.x, half.y, yaw):
				return {"ok": true, "at": c, "r": r, "yaw": yaw}
		r += 2.0
	return {"ok": false, "at": Vector2.ZERO, "r": 0.0, "yaw": 0.0}


## 找一段**真的能跨过去**的水。
## 第一版只验"中心是水 + 两侧 4.5 m 是陆地"，结果出两个问题（都实测过）：
##   1. 水带不对称 —— 桥心 (-6,-54) 处水只在中心的一侧，于是桥一半压在岸上；
##   2. 扫描按 z 从 -54 升序，第一个命中永远在地图边上，村子旁边的河口永远轮不到。
## 现在要求：沿轴 ±1.5/±3 m 都是水、±4.5 m 都是陆地，然后**取离广场最近的一个**。
func _find_bridge() -> Dictionary:
	var best := {"ok": false, "at": Vector2.ZERO, "axis": 0, "d": INF}
	var z := -54.0
	while z <= 54.0:
		var x := -54.0
		while x <= 54.0:
			var c := Vector2(x, z)
			if bool(terrain.inside(c)) and String(terrain.surface(c)) == "water":
				for axis in [0, 1]:
					var d := Vector2(1.5, 0.0) if axis == 0 else Vector2(0.0, 1.5)
					var span_ok := true
					for k in [-2, -1, 1, 2]:          # ±3 m 内必须都是水
						var q := c + d * float(k)
						if not bool(terrain.inside(q)) or String(terrain.surface(q)) != "water":
							span_ok = false
					if not span_ok:
						continue
					var a := c + d * 3.0               # ±4.5 m 必须靠岸
					var b := c - d * 3.0
					if not bool(terrain.inside(a)) or not bool(terrain.inside(b)):
						continue
					if String(terrain.surface(a)) == "water" or String(terrain.surface(b)) == "water":
						continue
					var dd := c.length()
					if dd < best.d:
						best = {"ok": true, "at": c, "axis": axis, "d": dd}
			x += 2.0
		z += 2.0
	return best


## 放一个景观件。fit=true 时按旋转后的四角做地形拟合（和建筑同一套算法、
## 同一个裙板公式），否则坡上会悬空 —— 上一轮已经证明这不可接受。
## block: 0=不挡人  1=整个 foot 挡人  2=只挡两根柱脚（界标必须能走过去）
func _put_scenery(kind: String, at: Vector2, yaw: float, block: int, fit: bool) -> int:
	var f := AF.foot_for(kind)
	var th := deg_to_rad(yaw)
	var cs := cos(th)
	var sn := sin(th)
	var y := float(terrain.ground_y(at))
	var skirt := 0.0
	if fit:
		var hmax := -INF
		var hmin := INF
		for sx in [-1.0, 1.0]:
			for sz in [-1.0, 1.0]:
				var lx: float = float(sx) * f.x * 0.5
				var lz: float = float(sz) * f.y * 0.5
				var q := Vector2(at.x + lx * cs + lz * sn, at.y - lx * sn + lz * cs)
				var hh := float(terrain.ground_y(q))
				hmax = maxf(hmax, hh)
				hmin = minf(hmin, hh)
		y = hmax
		skirt = (hmax - hmin) + 0.6
	var mi := MeshInstance3D.new()
	mi.name = kind
	mi.mesh = AF.make(kind, 1.0, _toon_mode, skirt)
	if mi.mesh == null:
		return 0
	var out := int(mi.mesh.surface_get_array_index_len(0) / 3)
	mi.position = Vector3(at.x, y, at.y)
	mi.rotation_degrees.y = yaw
	_scn_root.add_child(mi)
	if block == 1:
		terrain.call("mark_blocked_rect", at, f)
	elif block == 2:
		# 界标：柱脚在局部 ±X，绕 Y 之后是世界的 (cos, -sin) 方向。
		# 中间的门洞**不标**，否则村口被自己家的界标堵死。
		var th2 := deg_to_rad(yaw)
		var px := Vector2(cos(th2), -sin(th2))
		for sx in [-1.0, 1.0]:
			terrain.call("mark_blocked_rect", at + px * (sx * f.x * 0.5 * 0.67), Vector2(1.3, 1.3))
	# 可动部分：帆叶是第二个 mesh，挂在塔身节点下、放在轴心的局部位置。
	# 几何代码只有一份（AF._windmill_sails），body 和 sails 不会各改一半。
	if AF.has_sails(kind):
		var sails := MeshInstance3D.new()
		sails.name = kind + "_sails"
		sails.mesh = AF.make_sails(kind, 1.0, _toon_mode)
		if sails.mesh != null:
			sails.position = AF.sails_offset(kind)
			mi.add_child(sails)
			_spinners.append(sails)
			out += int(sails.mesh.surface_get_array_index_len(0) / 3)
	return out


func _place_scenery() -> void:
	if not _assets_on or _scn_root == null:
		return
	for c in _scn_root.get_children():
		c.queue_free()
	_spinners = []      # 上一批的帆叶节点已经没了，注册表必须一起清，否则 _process 转的是死对象
	var tri := 0
	var got := {}
	# 教堂：离广场 20~34 m，正面朝广场（覆盖掉扫描给的随机朝向）
	var sp := _find_spot("church", 20.0, 34.0, 3)
	if sp.ok:
		var yaw := rad_to_deg(atan2(-sp.at.x, -sp.at.y))
		tri += _put_scenery("church", sp.at, yaw, 1, true)
		got["church"] = sp.at
	# 水井：广场边上 10~18 m，不挡人（要能围着打水）
	sp = _find_spot("well", 10.0, 18.0, 11)
	if sp.ok:
		tri += _put_scenery("well", sp.at, sp.yaw, 0, true)
		got["well"] = sp.at
	# 石磨：紧贴广场外圈 8~14 m
	sp = _find_spot("millstone", 8.0, 14.0, 23)
	if sp.ok:
		tri += _put_scenery("millstone", sp.at, sp.yaw, 1, true)
		got["millstone"] = sp.at
	# 桥：只有找得到真的能跨的水才放。桥不套裙板（拱脚落在两岸土里），
	# 所以它不受这次的半径口径修正影响。
	var br := _find_bridge()
	if br.ok:
		var y2 := 0.0 if int(br.axis) == 0 else 90.0
		tri += _put_scenery("bridge", br.at, y2, 0, false)
		got["bridge"] = br.at
	# 风车：外围 34~52 m。帆叶扫出 11.6 m 远超裙板 5.75 m —— 这是故意的：
	# 叶片在头顶扫过不该挡路，所以只挡塔身。
	sp = _find_spot("windmill", 34.0, 52.0, 41)
	if sp.ok:
		tri += _put_scenery("windmill", sp.at, sp.yaw, 1, true)
		got["windmill"] = sp.at
	# 瞭望塔：最外圈 42~58 m
	sp = _find_spot("watchtower", 42.0, 58.0, 57)
	if sp.ok:
		tri += _put_scenery("watchtower", sp.at, sp.yaw, 1, true)
		got["watchtower"] = sp.at
	# 墓碑组：外围 30~46 m 草地，不挡人
	sp = _find_spot("grave", 30.0, 46.0, 29)
	if sp.ok:
		tri += _put_scenery("grave", sp.at, sp.yaw, 0, true)
		got["grave"] = sp.at
	# 路线共用已落地的建筑、景观占位。界标最后压路，两侧柱脚避开路面。
	var routes: Dictionary = terrain.rebuild_village_roads(_bld_list)
	_asset_stats["village"] = routes
	var rd := _find_on_road()
	if rd.ok:
		tri += _put_scenery("archway", rd.at, rd.yaw, 2, true)
		got["archway"] = rd.at
	_asset_stats["scenery"] = got.size()
	_asset_stats["scenery_tris"] = tri
	_asset_stats["scenery_list"] = got.keys()
	var where: Array = []
	for kk in got:
		where.append("%s(%.1f,%.1f)" % [kk, (got[kk] as Vector2).x, (got[kk] as Vector2).y])
	print("[scenery] %d/%d 件 tris=%d 桥=%s 路=%s" % [
		got.size(), SCENERY.size(), tri,
		"有" if br.ok else "没找到可跨的水面",
		"有" if rd.ok else "没找到能压的路"])
	print("[scenery] 位置 " + " ".join(where))


func _place_props() -> void:
	## 确定性拒绝采样。判据全走 terrain 的查询口，不另起一套 RNG ——
	## blocked() 此刻已含建筑占用，所以"不压房子"这条是白送的。
	if _prop_root == null:
		return
	for c in _prop_root.get_children():
		c.queue_free()
	## 只从 bld_tris + scenery_tris 起算，不读 asset_tris —— 后者是"建筑+景观+道具"的和，
	## 万一被二次调用就会把上一批道具的面数也累进来。
	var tri := int(_asset_stats.get("bld_tris", 0)) + int(_asset_stats.get("scenery_tris", 0))
	var placed := 0
	var glb_placed := 0
	var tries := 0
	var cap := maxi(_prop_count * 30, 300)
	while placed < _prop_count and tries < cap:
		tries += 1
		var s1 := _salt(tries * 7919 + 13)
		var s2 := _salt(tries * 104729 + 7)
		var p := Vector2(-58.0 + float(s1 % 1000) / 1000.0 * 116.0,
						-58.0 + float(s2 % 1000) / 1000.0 * 116.0)
		if not bool(terrain.inside(p)) or bool(terrain.blocked(p)):
			continue
		if not PROP_MIN_SURFACE.has(String(terrain.surface(p))):
			continue
		if terrain.street_within(p, 1.35):
			continue
		# 先在村路边落一部分模型，再铺到外圈。候选不足时进入常规散布。
		if not _cc0_on and placed < mini(32, floori(_prop_count / 3.0)) and tries < cap / 3:
			if not terrain.street_within(p, 5.0):
				continue
		var scale_factor := 0.8 + float(s2 % 50) / 100.0
		if _cc0_on:
			## 现成 CC0 件：按名字轮换三件，尺寸就是它自己的米制尺寸，不缩放。
			## 面数用 _tris_of 事后统计，避免和 gltf 内部结构耦合。
			var nm: String = CC0_SCATTER[(s1 + placed) % CC0_SCATTER.size()]
			var node := _cc0_instance(_cc0_path(nm), placed)
			if node == null:
				continue
			node.position = Vector3(p.x, float(terrain.ground_y(p)), p.y)
			node.rotation_degrees.y = float(s1 % 360)
			tri += _tris_of(node)
			if _cc0_on and placed < 10:
				print("[cc0] %s @ (%.1f, %.1f) 地面 %.2f yaw=%.0f" % [
					node.name, p.x, p.y, float(terrain.ground_y(p)), float(s1 % 360)])
			placed += 1
			continue
		var kind: String = PROP_KINDS[s1 % PROP_KINDS.size()]
		var asset_path := LOW_POLY_PROP_PATH % kind
		if ResourceLoader.exists(asset_path):
			var prop := _cc0_instance(asset_path, placed, false)
			if prop != null:
				prop.name = "prop%d_%s" % [placed, kind]
				prop.scale = Vector3.ONE * scale_factor
				prop.position = Vector3(p.x, float(terrain.ground_y(p)), p.y)
				prop.rotation_degrees.y = float(s1 % 360)
				tri += _tris_of(prop)
				placed += 1
				glb_placed += 1
				continue
		var mi := MeshInstance3D.new()
		mi.name = "prop%d_%s" % [placed, kind]
		mi.mesh = AF.make(kind, scale_factor, _toon_mode)
		if mi.mesh == null:
			continue
		tri += int(mi.mesh.surface_get_array_index_len(0) / 3)
		mi.position = Vector3(p.x, float(terrain.ground_y(p)), p.y)
		mi.rotation_degrees.y = float(s1 % 360)
		_prop_root.add_child(mi)
		placed += 1
	_asset_stats["props_placed"] = placed
	_asset_stats["props_tried"] = tries
	_asset_stats["prop_glb"] = glb_placed
	_asset_stats["prop_src"] = "CC0" if _cc0_on else ("GLB" if glb_placed > 0 else "程序化")
	_asset_stats["asset_tris"] = tri
	# 打印不在这里 —— _place_props 只是装配链的中间一步，此时景观件还没标占用，
	# 在这里 print 出来的 occ_cells 一定是小值（这个坑踩过三次）。
	# 统一由 _sync_buildings 末尾在全部回填之后打一次。


## 实例化一个现成 CC0 件：抬底边 + 换材质（方案 C）。
## 必须先把节点挂进树里才能量到全局 AABB —— 在 SceneTree._init 里做这件事会报
## !is_inside_tree()（实测踩过，见 tools/probe_cc0.gd 文件头）。
##
## 名字里带 placed 序号，因为同名节点挂进同一个父节点时 Godot 会把重复的改名成
## `@Node3D@2`（实测踩过）—— 那种名字没法用来查色，所以来源名另外存进 meta。
func _cc0_instance(path: String, tag: int, stylize := true) -> Node3D:
	if not ResourceLoader.exists(path):
		push_warning("CC0 资产缺失：%s（先跑 --headless --import）" % path)
		return null
	var scene: PackedScene = load(path)
	if scene == null:
		return null
	var base := path.get_file().get_basename()
	var h := Node3D.new()
	h.name = "cc0%d_%s" % [tag, base]
	h.set_meta("src", base)
	var inst: Node = scene.instantiate()
	if inst == null:
		return null
	h.add_child(inst)
	_prop_root.add_child(h)
	var ab := AABB()
	var got := false
	var stack: Array = [inst]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			var mi: MeshInstance3D = n
			if mi.mesh != null and mi.is_inside_tree():
				var ga: AABB = mi.global_transform * mi.mesh.get_aabb()
				ab = ga if not got else ab.merge(ga)
				got = true
		for c in n.get_children():
			stack.append(c)
	if got:
		inst.position.y -= ab.position.y
	if stylize:
		## CC0 件沿用 P2「只留几何」结论：换纯色 toon 配方。
		_cc0_stylize(h)
	else:
		## 图生 3D 件自带手绘贴图：保留贴图，只改渲染模式。
		TOON.apply_tree(h, _toon_outline, _toon_mode, _want_outline)
	return h


## 方案 C：只留几何，贴图全丢，换成和手搓件**同一份 toon 配方 + 同一源色板**。
## 依据：P2 已得出"贴图就是风格天花板"；而 2048 写实木纹和我们平涂色带不在同一
## 细节层级 —— `logs/p7_cc0_close.png` 实测就是"从别的游戏掉进来的物件"。
##
## 别把这里当成"省了贴图内存"：`material_override` 只换**绘制用的材质**，
## 导入的 PackedScene 仍带着原 StandardMaterial3D 和它引用的 2048 贴图，
## 那 14.5 MB PNG 也还在 `assets/props/` 里、照样进 `.godot/imported`、照样进导出包。
## 真要省，得把贴图从资产包里剔掉，不是在这儿覆盖材质。
func _cc0_stylize(h: Node3D) -> void:
	var source := String(h.get_meta("src"))
	var col: Color = (AF.LEAF if source == "gen_bush" else AF.cc0_color(source)) * float(TW.PALETTE_SCALE)
	var stack: Array = [h]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			var mi: MeshInstance3D = n
			var mat: StandardMaterial3D = AF.Parts.base_material(_toon_mode)
			mat.albedo_color = col
			mi.material_override = mat
		for c in n.get_children():
			stack.append(c)


## 栅栏按建筑锚点成排摆：贴着楼的前侧（局部 +Z）沿局部 X 排开，中间留一个门洞，
## 朝向跟建筑本身一致。上一版给它随机 yaw，2.06 x 0.12 m 的薄片在正射下就退化成
## 画面上一条划痕 —— 缺陷在 `logs/p9_cc0_t44.png` 里看得很清楚。
## 和其余道具一样**不写占用图层**（否则栅栏会把可行走格切碎），这是既有取舍。
func _place_fences() -> void:
	if not _cc0_on or _prop_root == null:
		return
	var n := 0
	var tri := int(_asset_stats.get("asset_tris", 0))
	for b in _bld_list:
		var pos: Vector3 = b["pos"]
		var f: Vector2 = b["foot"]
		var yaw: float = b["yaw"]
		var th := deg_to_rad(yaw)
		# Godot 绕 Y：局部 X 轴 → 世界 (cos, -sin)，局部 Z 轴 → 世界 (sin, cos)
		var dirX := Vector2(cos(th), -sin(th))
		var dirZ := Vector2(sin(th), cos(th))
		# 第一版 offZ=1.35 / halfX=f.x*0.5+1.0 只排出 9 段（5 栋楼平均 1.8 段），
		# 读起来还是散板而不是围栏。两个原因：排得太短；而且 P6 把占用改成旋转包围盒
		# 之后，楼角附近那几格被自己家占了，候选点被 blocked() 吃掉一半。
		# 往外挪、加长，让一条排能跨过包围盒的角。
		var offZ := f.y * 0.5 + 2.2
		var halfX := f.x * 0.5 + 3.2
		var lx := -halfX
		while lx <= halfX:
			if absf(lx) < 1.05:          # 门洞，约 2.1 m 宽
				lx += FENCE_STEP
				continue
			var p := Vector2(pos.x, pos.z) + dirX * lx + dirZ * offZ
			if terrain.inside(p) and not terrain.blocked(p) and not terrain.street_within(p, 1.15):
				var nm: String = CC0_LINE[n % CC0_LINE.size()]
				var node := _cc0_instance(_cc0_path(nm), 1000 + n)
				if node == null:
					break
				node.position = Vector3(p.x, float(terrain.ground_y(p)), p.y)
				node.rotation_degrees.y = yaw
				tri += _tris_of(node)
				if n < 8:
					print("[fence] %s @ (%.1f, %.1f) yaw=%.0f 地面 %.2f" % [
						nm, p.x, p.y, yaw, float(terrain.ground_y(p))])
				n += 1
			lx += FENCE_STEP
	_asset_stats["fences"] = n
	_asset_stats["asset_tris"] = tri
	print("[fence] %d 段栅栏（%d 种线状件轮换），沿 %d 栋楼前侧摆放" % [
		n, CC0_LINE.size(), _bld_list.size()])


## 低频地标：马车 1672 三角（实测，本轮第二重的一件），一个村子只放 1 个。
## 位置取"离广场最近的可站格"：从半径 4 m 开始一圈一圈往外找，找到就停 ——
## 不用随机，因为地标要稳定出现在路网边上。
func _place_landmarks() -> void:
	if not _cc0_on or _prop_root == null:
		return
	var tri := int(_asset_stats.get("asset_tris", 0))
	var placed := 0
	var found := false
	var best := Vector2.ZERO
	var r := 4.0
	while r <= 26.0 and not found:
		for k in range(24):
			var a := TAU * float(k) / 24.0
			var p := Vector2(cos(a), sin(a)) * r
			if not bool(terrain.inside(p)) or bool(terrain.blocked(p)):
				continue
			if not PROP_MIN_SURFACE.has(String(terrain.surface(p))):
				continue
			if terrain.street_within(p, 1.5):
				continue
			best = p
			found = true
			break
		r += 2.0
	if found:
		var node := _cc0_instance(_cc0_path(CC0_LANDMARK[0]), 2000)
		if node != null:
			node.position = Vector3(best.x, float(terrain.ground_y(best)), best.y)
			node.rotation_degrees.y = 24.0
			tri += _tris_of(node)
			placed = 1
			print("[landmark] %s @ (%.1f, %.1f) 离广场 %.1f m 面=%s" % [
				CC0_LANDMARK[0], best.x, best.y, best.length(),
				String(terrain.surface(best))])
	_asset_stats["landmarks"] = placed
	_asset_stats["asset_tris"] = tri


## 图生 3D 产物（gen_*.glb）的接入点。数量由 --gen=<N> 控制，默认 0。
## 摆放：绕广场一圈均分角度，跳过不可站格；确定性，不吃随机。
## 每个件走 _cc0_instance() —— 它对"无材质 + 底面在原点下"的白模是必需的：
## 实测这两个 glb 里 materials/images 都是空数组，不覆盖材质就走引擎默认材质。
func _place_generated() -> void:
	if _gen_count <= 0 or _prop_root == null:
		return
	var tri := int(_asset_stats.get("asset_tris", 0))
	var placed := 0
	var step := TAU / maxf(float(_gen_count), 1.0)
	for i in _gen_count:
		var a := step * float(i) + 0.35
		var p := Vector2(cos(a), sin(a)) * (7.0 + float(i % 3) * 2.0)
		var node := _cc0_instance(GEN_GLB[i % GEN_GLB.size()], 3000 + i)
		if node == null:
			continue
		# 白模底面在原点下 1.00 m，_cc0_instance 已经把底边抬到 y=0，这里只补地形高度
		node.position = Vector3(p.x, float(terrain.ground_y(p)), p.y)
		node.rotation_degrees.y = float(_salt(i * 613 + 7) % 360)
		tri += _tris_of(node)
		print("[gen] %s @ (%.1f, %.1f) 面=%s tris=%d" % [
			node.name, p.x, p.y, String(terrain.surface(p)), _tris_of(node)])
		placed += 1
	_asset_stats["generated"] = placed
	_asset_stats["asset_tris"] = tri


func _build_player() -> void:
	player = CharacterBody3D.new()
	player.name = "Player"
	player.set_script(preload("res://scripts/player.gd"))
	player.set("arm_len", _cam_len)
	player.set("terrain", terrain)

	var cap := CapsuleShape3D.new()
	cap.radius = 0.4
	cap.height = 1.8
	var pcs := CollisionShape3D.new()
	pcs.shape = cap
	pcs.position = Vector3(0.0, 0.9, 0.0)
	player.add_child(pcs)

	# 玩家网格沿用胶囊碰撞。细描边保留脸和装备的小轮廓。
	var body = CHAR.new()
	body.name = "Body"
	body.scene = PLAYER_MODELS[_player_gender]
	body.want_state = ""          # 由 player.gd 按速度切换
	var outline := _toon_outline.duplicate() as ShaderMaterial
	outline.set_shader_parameter("outline_width", _outline_width * 0.22)
	body.outline = outline
	body.toon_mode = _toon_mode
	body.want_outline = _want_outline
	player.add_child(body)
	player.set("body_visual", body)
	_player_body = body

	_place_player_at_plaza()
	add_child(player)
	# 源骨架面向 +Z，玩家移动方向以 -Z 为前。
	body.instance.rotate_y(PI)
	for state in ["idle", "walk", "run"]:
		var animation: Animation = body.anim.get_animation(body.anim_names[state])
		animation.loop_mode = Animation.LOOP_LINEAR


func _place_player_at_plaza() -> void:
	var village: Dictionary = _asset_stats.get("village", {})
	var spawn: Vector2 = village.get("spawn", Vector2.ZERO)
	player.position = Vector3(spawn.x, float(terrain.ground_y(spawn)), spawn.y)


func _build_hud() -> void:
	var layer := CanvasLayer.new()
	layer.name = "HUD"
	add_child(layer)
	hud = Label.new()
	hud.position = Vector2(16.0, 12.0)
	hud.add_theme_font_size_override("font_size", 18)
	hud.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.9))
	hud.add_theme_constant_override("outline_size", 4)
	layer.add_child(hud)
	_refresh_hud()


func _to_world(x: float, y: float) -> Vector3:
	var wx := (x - WORLD_SIZE * 0.5) * UNIT
	var wz := (y - WORLD_SIZE * 0.5) * UNIT
	var wy := 0.0
	if terrain != null:
		wy = float(terrain.ground_y(Vector2(wx, wz)))
	return Vector3(wx, wy, wz)


func _salt(i: int) -> int:
	## 纯外观分配用的稳定散列，与仿真无关（同一个 id 永远同一副长相）
	var h := i * 2654435761
	h = h ^ int(h >> 13)
	return absi(h)


func _hand_npc_mesh(role: String) -> Mesh:
	if not _hand_npc_meshes.has(role):
		var mesh: ArrayMesh = AF.make_npc(role, _toon_mode)
		if mesh != null and _want_outline and _toon_outline != null:
			var base := mesh.surface_get_material(0)
			if base is StandardMaterial3D:
				var mat: StandardMaterial3D = base.duplicate()
				mat.next_pass = _toon_outline
				mesh.surface_set_material(0, mat)
		_hand_npc_meshes[role] = mesh
	return _hand_npc_meshes[role]


func _make_agent(id: int, vocation: String = ""):
	var h = CHAR.new()
	var s := _salt(id)
	# 优先用职业专属模型（图生 3D 烘贴版）；没有匹配职业再用手搓全身原型，
	# 最后才退回通用男女 LOD。专属/手搓模型没有骨骼，play("idle") 不生效
	# （character.gd 里 anim_names 为空时 play() 直接 return），表现是静态立牌 ——
	# NPC 本来也只播 idle，可接受。
	var group: String = VOCATION_GROUP.get(vocation, "")
	var glb_role := group != "" and CHAR_ROLE.has(group)
	var hand_role := group != "" and AF.HAND_NPC_ROLES.has(group)
	if glb_role:
		h.scene = CHAR_ROLE[group]
		h.want_state = ""          # 无动画可用，显式不请求
	elif hand_role:
		h.hand_mesh = _hand_npc_mesh(group)
		h.want_state = ""
	else:
		h.scene = CHAR_L1[s % CHAR_L1.size()]
		h.want_state = "idle"
	h.tint = TINTS[int(s / CHAR_L1.size()) % TINTS.size()]
	h.outline = _toon_outline
	h.toon_mode = _toon_mode
	h.want_outline = _want_outline
	h.rotation.y = TAU * float(s % 1000) / 1000.0
	h.name = "NPC%d" % id
	# 职业专属/手搓模型已带对应造型，不再叠随机配件。
	# 只有通用男女 LOD 需要手搓配件补足 8 类原型的辨识度。
	var role := group
	if not glb_role and not hand_role:
		# 走 7 这个互质步长单独取位，避免和 scene/tint 的取模同周期导致
		# "同样的角色永远配同样的性别和色调"。
		role = AF.NPC_ROLES[int(s / 7) % AF.NPC_ROLES.size()]
		var acc: ArrayMesh = AF.npc_accessory(role)
		if acc != null:
			var mi := MeshInstance3D.new()
			mi.name = "Acc_%s" % role
			mi.mesh = acc
			h.add_child(mi)
	h.set_meta("role", role)
	h.set_meta("vocation", vocation)
	return h


func _on_snapshot(snap: Dictionary) -> void:
	if not _first_snap_logged:
		_first_snap_logged = true
		print("[first-snap] %.2f s after start, tick=%s, agents=%d" % [
			_elapsed, _num(snap.get("tick", "-")), (snap.get("agents", []) as Array).size()])
	_snap = snap
	var agents: Array = snap.get("agents", [])
	var seen := {}
	for item in agents:
		var a: Dictionary = item
		var id := int(a.get("id", -1))
		seen[id] = true
		var node: Node3D = _agents.get(id)
		if node == null:
			if _npc_cap > 0 and _agents.size() >= _npc_cap:
				continue
			# v 是仿真推来的职阶（bridge_server.py 的 snapshot 带 "v" 字段）。
			# 有职业就用职业专属模型，没有才退回通用男女 LOD。
			node = _make_agent(id, String(a.get("v", "")))
			_agents[id] = node
			_agent_root.add_child(node)
			_npc_tris += _tris_of(node)
		node.position = _to_world(float(a.get("x", 0.0)), float(a.get("y", 0.0)))
	for id in _agents.keys():
		if not seen.has(id):
			var stale: Node3D = _agents[id]
			_npc_tris -= _tris_of(stale)
			stale.queue_free()
			_agents.erase(id)
	_sync_buildings()
	_refresh_hud()


func _on_status(text: String) -> void:
	_status = text
	_refresh_hud()


func _num(v: Variant) -> String:
	## JSON 数字到 GDScript 一律是 float，整数项显示时去掉 .0
	if typeof(v) == TYPE_FLOAT and is_equal_approx(v, roundf(v)):
		return str(int(v))
	return str(v)


func _tris_of(root: Node) -> int:
	## 统计一棵子树的三角数，用来看面数预算是否爆
	var total := 0
	var stack: Array = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			var mi: MeshInstance3D = n
			if mi.mesh != null:
				for s in mi.mesh.get_surface_count():
					## 索引网格要按索引数算三角，array_len 是顶点数，会低估
					var idx: int = mi.mesh.surface_get_array_index_len(s)
					var span: int = idx if idx > 0 else mi.mesh.surface_get_array_len(s)
					total += int(span / 3)
		for c in n.get_children():
			stack.append(c)
	return total


func _refresh_hud() -> void:
	if hud == null:
		return
	var p: Dictionary = _snap.get("player", {})
	var stats: Dictionary = _snap.get("stats", {})
	hud.text = "%s\n桥接：%s\ntick %s · 存活 %s · 画面 NPC %d（%.1f 万三角）\n资产：建筑 %s[%s] · 景观 %s · 道具 %s[%s] · 栅栏 %s · 地标 %s · 生成 %s · %.1f 万三角 · 挡人 %s 格\nFPS %d · WASD 走 · Shift 跑 · 空格跳 · Q/E 或按住右键转视角\n渲染：漫反射 %s · 描边 %s（%.3f m）· 线性色调映射 · 薄雾\n%s" % [
		RM.hud_line(p),
		_status,
		_num(_snap.get("tick", "-")),
		_num(stats.get("alive", "-")),
		_agents.size(),
		float(_npc_tris) / 10000.0,
		_num(_asset_stats.get("buildings", "-")),
		_bld_src,
		_num(_asset_stats.get("scenery", "-")),
		_num(_asset_stats.get("props_placed", "-")),
		String(_asset_stats.get("prop_src", "手搓")),
		_num(_asset_stats.get("fences", "-")),
		_num(_asset_stats.get("landmarks", "-")),
		_num(_asset_stats.get("generated", "-")),
		float(int(_asset_stats.get("asset_tris", 0))) / 10000.0,
		_num(_asset_stats.get("occ_cells", "-")),
		int(Engine.get_frames_per_second()),
		["原样", "toon", "不受光"][clampi(_toon_mode, 0, 2)],
		"开" if _want_outline else "关",
		_outline_width,
		player.call("state_line") if player != null else "地形未就绪",
	]


func _process(delta: float) -> void:
	_frame += 1
	if _spin_on and not _spinners.is_empty():
		var w := TAU * _spin_rpm / 60.0 * delta
		for n in _spinners:
			if is_instance_valid(n):
				(n as Node3D).rotation.z += w
	_elapsed += delta
	_perf_t += delta
	if (_perf_on or _shot_path != "") and _perf_t >= 2.0:
		_perf_t = 0.0
		print("[perf] t=%.1f fps=%d draws=%d prims=%s cpu_frame=%.1fms npc=%d tris=%d" % [
			_elapsed,
			int(Engine.get_frames_per_second()),
			int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
			str(int(float(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)))),
			1000.0 * float(Performance.get_monitor(Performance.TIME_PROCESS)),
			_agents.size(), _npc_tris])
	if _selftest and _frame == 20:
		_pos_start = player.global_position
		var ev := InputEventKey.new()
		ev.physical_keycode = KEY_W
		ev.keycode = KEY_W
		ev.pressed = true
		Input.parse_input_event(ev)
	if _selftest and not _selftest_printed:
		var due := (_shot_frames > 0 and _frame >= _shot_frames - 5) \
			or (_shot_seconds > 0.0 and _elapsed >= _shot_seconds - 0.5)
		if due:
			_selftest_printed = true
			var now := player.global_position
			var arm: Node3D = player.get("arm")
			print("[selftest] start=%s now=%s moved=%.2f m grounded=%s cam=%s" % [
				_pos_start, now, now.distance_to(_pos_start), player.get("grounded"),
				arm.global_position if arm != null else Vector3.ZERO])
			print("[selftest] terrain %s" % player.call("state_line"))
			if _player_body != null:
				print("[selftest] body %s npc_tris=%d" % [
					_player_body.debug_line(), _npc_tris])
	var by_frames := _shot_frames > 0 and _frame >= _shot_frames
	var by_clock := _shot_seconds > 0.0 and _elapsed >= _shot_seconds
	if _shot_path != "" and not _shot_done and (by_frames or by_clock):
		_shot_done = true
		# 不要 await RenderingServer.frame_post_draw：窗口失焦时那个信号不触发，
		# 而 _shot_done 已置位，截图就永远等不到（实测踩过，跑到 28 s 也没出图）。
		# _process 里直接取上一帧的视口纹理即可。
		var img := get_viewport().get_texture().get_image()
		var out_path := _shot_path
		if not out_path.is_absolute_path():
			out_path = ProjectSettings.globalize_path("res://").path_join(out_path)
		var err := img.save_png(out_path)
		print("[shot] %s err=%d %s" % [out_path, err, "OK" if err == OK else "FAILED"])
		get_tree().quit()
