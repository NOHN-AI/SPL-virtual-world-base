extends Node
# ---------------------------------------------------------------------------
# 开局建档的全局状态（autoload 名：Profile）
#
# 数据源：res://data/creation.json，由 tools/export_creation_data.py
# 从 demo/vocations.py + demo/virtual_world.py 的 EraCalendar.ERAS 导出。
# 抽签顺序与 demo/virtual_world.py 的 PlayerAgent.birth_draw 一致：
#   职阶 → 魔力亲和度 → 魔力特性
#
# 注意：本文件的随机数是 Godot 的 PCG64，不是 Python 的 Mersenne Twister。
# 同一个 seed 在 Godot 内可复现，但与 Python 侧同 seed 的结果不同。
# 要跨端同抽签，得把抽签结果（而不是 seed）传给 Python。
# ---------------------------------------------------------------------------

const DATA_PATH := "res://data/creation.json"

# 效果键 → 中文名，与 demo/virtual_world.py 的 _EFFECT_NAMES 对齐
const EFFECT_NAMES := {
	"gather_bonus": "采集", "herb_bonus": "草药", "regen_bonus": "进食回复",
	"energy_cost": "精力消耗", "build_bonus": "建造", "trade_bonus": "交易",
	"trade_radius": "交互半径", "give_bonus": "赠予", "magic_xp": "魔力吸收",
	"body_xp": "体能积累", "sword_power": "剑法威力", "spell_power": "法术威力",
	"all": "全属性", "growth": "成长", "speed_bonus": "移速",
	"needs_resist": "需求抗性", "rest_bonus": "休息回复",
	"wealth_start": "初始财富", "deadline_bonus": "目标期限",
	"blood_drain": "生命汲取", "affinity_bonus": "元素亲和", "cleanse_bonus": "净化",
}
# 这些键的数值是「减少」，显示成负号才符合语义
const NEG_KEYS := ["energy_cost", "needs_resist"]

var data: Dictionary = {}
var data_ok := false

var gender := "male"
var era_key := "alpha"
var era_name := "阿尔法纪元"
var era_desc := ""
var start_tick := 5000

var vocation := "农民"
var vocation_tier := 0
var vocation_text := ""
var effects: Dictionary = {}

var affinity := ""
var affinity_text := ""
var affinity_element := ""
var mana_affinity := 50

var route := "magic"
var rng_seed := 0
var drawn := false

# 发色：gold / blue / silver。立绘与行走帧都按这个选资源，
# 缺对应变体时回落到金色（初始发色）。
const HAIR_COLORS := ["gold", "blue", "silver"]
const HAIR_NAMES := {"gold": "金", "blue": "蓝", "silver": "银"}
var hair_color := "gold"


func _ready() -> void:
	# 调试用：SR2D_HAIR=blue 可直接以指定发色进游戏截图
	var h := OS.get_environment("SR2D_HAIR")
	if HAIR_COLORS.has(h):
		hair_color = h
	var g := OS.get_environment("SR2D_GENDER")
	if g == "male" or g == "female":
		gender = g
	data_ok = _load_data()


func _load_data() -> bool:
	if not FileAccess.file_exists(DATA_PATH):
		push_warning("creation.json 缺失，请先跑 tools/export_creation_data.py")
		return false
	var f := FileAccess.open(DATA_PATH, FileAccess.READ)
	if f == null:
		return false
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		return false
	data = parsed
	return true


func vocations() -> Array:
	return data.get("vocations", [])


func affinities() -> Array:
	return data.get("affinities", [])


func eras() -> Array:
	return data.get("eras", [])


# ---------------------------------------------------------------- 抽签

func _weighted(pool: Array, rng: RandomNumberGenerator) -> Dictionary:
	var total := 0.0
	for e in pool:
		total += float(e.get("w", 0.0))
	if total <= 0.0:
		return pool[0]
	var r := rng.randf() * total
	var acc := 0.0
	for e in pool:
		acc += float(e.get("w", 0.0))
		if r < acc:
			return e
	return pool[pool.size() - 1]


func draw_all(p_seed: int) -> void:
	if data.is_empty():
		return
	rng_seed = p_seed
	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed

	var pool: Array = vocations()
	if pool.is_empty():
		return
	var v := _weighted(pool, rng)
	vocation = String(v.get("name", ""))
	vocation_tier = int(v.get("tier", 0))
	vocation_text = String(v.get("text", ""))
	effects = (v.get("effects", {}) as Dictionary).duplicate()

	# 魔力亲和度：0~100，越高越罕见（100 × u^2.2，口径 2026-11-29）
	mana_affinity = int(round(100.0 * pow(rng.randf(), 2.2)))

	affinity = ""
	affinity_text = ""
	affinity_element = ""
	if rng.randf() < float(data.get("awaken_rate", 0.02)):
		var a := _weighted(affinities(), rng)
		affinity = String(a.get("name", ""))
		affinity_text = String(a.get("text", ""))
		var emap: Dictionary = data.get("affinity_element", {})
		affinity_element = String(emap.get(affinity, ""))
		var ae: Dictionary = a.get("effects", {})
		for k in ae:
			effects[k] = float(effects.get(k, 0.0)) + float(ae[k])

	drawn = true


# ---------------------------------------------------------------- 派生显示

func rarity_name() -> String:
	var m: Dictionary = data.get("rarity_names", {})
	return String(m.get(str(vocation_tier), ""))


func rarity_stars() -> String:
	var m: Dictionary = data.get("rarity_stars", {})
	return String(m.get(str(vocation_tier), "★"))


func rarity_color() -> Color:
	var m: Dictionary = data.get("rarity_colors", {})
	var v: Variant = m.get(str(vocation_tier), [198, 204, 216])
	if v is Array and (v as Array).size() >= 3:
		return Color(float(v[0]) / 255.0, float(v[1]) / 255.0, float(v[2]) / 255.0)
	return Color(0.78, 0.80, 0.85)


func effect_lines() -> PackedStringArray:
	var out := PackedStringArray()
	var keys: Array = effects.keys()
	keys.sort()
	for k in keys:
		var pct := int(round(absf(float(effects[k])) * 100.0))
		var sign_txt := "-" if NEG_KEYS.has(String(k)) else "+"
		out.append("%s %s%d%%" % [String(EFFECT_NAMES.get(String(k), String(k))), sign_txt, pct])
	return out


func route_title() -> String:
	return "法师" if route == "magic" else "剑士"


func mana_regen_scale() -> float:
	return 1.25 if route == "magic" else 1.0


func speed_scale() -> float:
	return 1.0 + float(effects.get("speed_bonus", 0.0))


func absorption_factor() -> float:
	return 0.5 + float(mana_affinity) / 100.0


func portrait_path(for_gender: String) -> String:
	var base := "res://assets/art/player_portrait_%s.png" % for_gender
	if hair_color != "gold":
		var v := "res://assets/art/player_portrait_%s_%s.png" % [for_gender, hair_color]
		if ResourceLoader.exists(v):
			return v
	return base


# 行走帧前缀：player_ / player_f_，非金色发色插 _blue / _silver
func walk_prefix(for_gender: String) -> String:
	var p := "player_" if for_gender == "male" else "player_f_"
	if hair_color == "gold":
		return p
	var alt := "%s%s_" % [p, hair_color]
	# 该发色的行走帧是否存在，看默认朝向那 4 张
	if ResourceLoader.exists("res://assets/art/%swalk_1.png" % alt):
		return alt
	return p


func hud_line() -> String:
	var aff := affinity if affinity != "" else "未觉醒"
	return "%s · 魔力亲和 %d · %s" % [route_title(), mana_affinity, aff]
