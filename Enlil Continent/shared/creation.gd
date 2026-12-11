extends Control
# ---------------------------------------------------------------------------
# 开局建档：标题 → 性别 → 纪元 → 降生抽签 → 修炼路线 → 进入世界
#
# 全代码构建，不依赖 .tscn 里的节点树（与 main.gd 同一风格）。
# 键盘：← → 选择，Enter 确认，Esc 回退；鼠标可直接点卡片。
#
# 调试环境变量：
#   SR2D_CREATE_STEP=title|gender|era|draw|route   直接落到某一屏
#   SR2D_CREATE_SHOT=<绝对路径.png>                截该屏后退出
#   SR2D_CREATE_SEED=<int>                         固定抽签种子
# 若只设了 SR2D_SHOT / SR2D_GIF_DIR（旧的游戏截图脚本），本场景会自动跳过建档。
# ---------------------------------------------------------------------------

const TITLE := 0
const GENDER := 1
const ERA := 2
const DRAW := 3
const ROUTE := 4

const STEP_NAMES := ["title", "gender", "era", "draw", "route"]
const ROMAN := ["I", "II", "III", "IV", "V", "VI", "VII"]

const GOLD := Color(0.91, 0.78, 0.48)
const PALE := Color(0.90, 0.91, 0.94)
const DIM := Color(0.62, 0.66, 0.76)
const PANEL_BG := Color(0.055, 0.075, 0.13, 0.90)

var step := TITLE
var sel_gender := 0
var sel_era := 6
var sel_route := 0
var ui: Control
var lock_input := false
var t := 0.0
var draw_entered_at := 0.0


func _ready() -> void:
	if _should_skip():
		Profile.draw_all(20261205)
		Profile.route = "magic"
		get_tree().call_deferred("change_scene_to_file", "res://main.tscn")
		return

	_build_backdrop()
	step = _step_from_env()
	if step == DRAW:
		_enter_draw()
	_rebuild()
	if OS.get_environment("SR2D_CREATE_AUTOPLAY") != "":
		_run_autoplay()
	else:
		_schedule_shot()


# 集成测试用：自动把五屏走完，验证状态机与 _finish 的换场
func _run_autoplay() -> void:
	for _i in 5:
		await get_tree().create_timer(0.45).timeout
		_confirm()


func _should_skip() -> bool:
	if OS.get_environment("SR2D_CREATE_STEP") != "":
		return false
	return OS.get_environment("SR2D_SHOT") != "" or OS.get_environment("SR2D_GIF_DIR") != ""


func _step_from_env() -> int:
	var key := OS.get_environment("SR2D_CREATE_STEP").to_lower()
	if key == "":
		return TITLE
	var i := STEP_NAMES.find(key)
	return i if i >= 0 else TITLE


func _process(delta: float) -> void:
	t += delta


# ---------------------------------------------------------------- 背景

func _build_backdrop() -> void:
	var g := Gradient.new()
	g.set_color(0, Color(0.035, 0.055, 0.115))
	g.set_color(1, Color(0.72, 0.62, 0.44))
	g.add_point(0.42, Color(0.085, 0.125, 0.245))
	g.add_point(0.72, Color(0.36, 0.39, 0.46))

	var gt := GradientTexture2D.new()
	gt.gradient = g
	gt.fill = GradientTexture2D.FILL_LINEAR
	gt.fill_from = Vector2(0, 0)
	gt.fill_to = Vector2(0, 1)
	gt.width = 8
	gt.height = 256

	var bg := TextureRect.new()
	bg.texture = gt
	bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bg.stretch_mode = TextureRect.STRETCH_SCALE
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)

	var stars := Control.new()
	stars.set_script(load("res://stardust.gd"))
	stars.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(stars)

	# 底部暖色地平线，避免整屏发冷。用 alpha 渐变，否则会出现一条硬边。
	var hz := Gradient.new()
	hz.set_color(0, Color(0.85, 0.72, 0.50, 0.0))
	hz.set_color(1, Color(0.85, 0.72, 0.50, 0.22))
	hz.add_point(0.55, Color(0.85, 0.72, 0.50, 0.12))
	var ht := GradientTexture2D.new()
	ht.gradient = hz
	ht.fill = GradientTexture2D.FILL_LINEAR
	ht.fill_from = Vector2(0, 0)
	ht.fill_to = Vector2(0, 1)
	ht.width = 8
	ht.height = 128

	var haze := TextureRect.new()
	haze.texture = ht
	haze.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	haze.stretch_mode = TextureRect.STRETCH_SCALE
	haze.position = Vector2(0, 520)
	haze.size = Vector2(1280, 200)
	haze.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(haze)


# ---------------------------------------------------------------- 组件

func _cjk() -> Font:
	var f := SystemFont.new()
	f.font_names = PackedStringArray(["Microsoft YaHei", "SimHei", "Noto Sans CJK SC"])
	f.antialiasing = TextServer.FONT_ANTIALIASING_GRAY
	return f


func _mk(parent: Control, text: String, fsize: int, pos: Vector2, col: Color,
		width: float = 0.0, align: int = HORIZONTAL_ALIGNMENT_LEFT) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", _cjk())
	l.add_theme_font_size_override("font_size", fsize)
	l.add_theme_color_override("font_color", col)
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.55))
	l.add_theme_constant_override("shadow_offset_x", 1)
	l.add_theme_constant_override("shadow_offset_y", 1)
	l.position = pos
	l.horizontal_alignment = align
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if width > 0.0:
		l.size = Vector2(width, 0)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(l)
	return l


func _panel(parent: Control, rect: Rect2, border: Color, border_w: int = 2,
		bg: Color = PANEL_BG) -> Panel:
	var p := Panel.new()
	p.position = rect.position
	p.size = rect.size
	p.mouse_filter = Control.MOUSE_FILTER_STOP
	p.add_theme_stylebox_override("panel", _style(bg, border, border_w))
	parent.add_child(p)
	return p


func _style(bg: Color, border: Color, border_w: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_w)
	sb.set_corner_radius_all(10)
	sb.shadow_color = Color(0, 0, 0, 0.42)
	sb.shadow_size = 9
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 12
	sb.content_margin_bottom = 12
	return sb


func _on_click(p: Panel, cb: Callable) -> void:
	p.gui_input.connect(func(e: InputEvent) -> void:
		if e is InputEventMouseButton and e.pressed and (e as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			if not lock_input:
				cb.call())


func _set_border(p: Panel, col: Color, w: int = 2) -> void:
	var sb := StyleBoxFlat.new()
	sb = p.get_theme_stylebox("panel").duplicate()
	sb.border_color = col
	sb.set_border_width_all(w)
	p.add_theme_stylebox_override("panel", sb)


func _hint(text: String, y: float = 668.0) -> void:
	var l := _mk(ui, text, 14, Vector2(0, y), Color(0.72, 0.74, 0.80), 1280.0,
		HORIZONTAL_ALIGNMENT_CENTER)
	var tw := create_tween().bind_node(l).set_loops()
	tw.tween_property(l, "modulate:a", 0.42, 1.1).set_trans(Tween.TRANS_SINE)
	tw.tween_property(l, "modulate:a", 1.0, 1.1).set_trans(Tween.TRANS_SINE)


func _title(text: String, sub: String = "") -> void:
	_mk(ui, text, 34, Vector2(0, 44), GOLD, 1280.0, HORIZONTAL_ALIGNMENT_CENTER)
	if sub != "":
		_mk(ui, sub, 14, Vector2(0, 92), DIM, 1280.0, HORIZONTAL_ALIGNMENT_CENTER)


# ---------------------------------------------------------------- 每屏重建

func _rebuild() -> void:
	if ui:
		ui.queue_free()
	ui = Control.new()
	ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(ui)
	match step:
		TITLE:
			_build_title()
		GENDER:
			_build_gender()
		ERA:
			_build_era()
		DRAW:
			_build_draw()
		ROUTE:
			_build_route()


func _build_title() -> void:
	_mk(ui, "第 二 现 实", 62, Vector2(0, 236), GOLD, 1280.0, HORIZONTAL_ALIGNMENT_CENTER)
	var line := ColorRect.new()
	line.color = Color(GOLD.r, GOLD.g, GOLD.b, 0.55)
	line.position = Vector2(470, 318)
	line.size = Vector2(340, 1)
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.add_child(line)

	_mk(ui, "S E C O N D   R E A L I T Y", 15, Vector2(0, 330), Color(0.76, 0.78, 0.86),
		1280.0, HORIZONTAL_ALIGNMENT_CENTER)
	_mk(ui, "恩利尔大陆 · 阿尔法纪 · 一个自己在运转的世界", 15,
		Vector2(0, 366), DIM, 1280.0, HORIZONTAL_ALIGNMENT_CENTER)

	_mk(ui, "按 Enter 降生", 20, Vector2(0, 468), PALE, 1280.0, HORIZONTAL_ALIGNMENT_CENTER)
	var sub := _mk(ui, "这不是选一个职业开始冒险，而是被生下来。", 14,
		Vector2(0, 506), Color(0.66, 0.68, 0.74), 1280.0, HORIZONTAL_ALIGNMENT_CENTER)
	sub.modulate.a = 0.85

	var box := _mk(ui, "世界在线：24 名常住居民 · 律法引擎持续推演", 13,
		Vector2(0, 596), Color(0.70, 0.71, 0.76), 1280.0, HORIZONTAL_ALIGNMENT_CENTER)
	box.modulate.a = 0.85


func _build_gender() -> void:
	_title("选择性别与外观", "立绘、发色与称谓随之改变；属性与抽签不受影响")

	var opts := [
		["男", Profile.portrait_path("male")],
		["女", Profile.portrait_path("female")],
	]
	for i in 2:
		var on := (i == sel_gender)
		var card := _panel(ui, Rect2(190 + i * 480, 112, 420, 452),
			GOLD if on else Color(0.32, 0.38, 0.52), 3 if on else 2)
		_on_click(card, func() -> void:
			sel_gender = i
			Profile.gender = "male" if sel_gender == 0 else "female"
			_rebuild())

		var art: String = opts[i][1]
		if ResourceLoader.exists(art):
			var frame := ColorRect.new()
			frame.color = Color(0.082, 0.082, 0.082, 1.0)
			frame.position = Vector2(60, 16)
			frame.size = Vector2(300, 368)
			frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
			card.add_child(frame)

			var tr := TextureRect.new()
			tr.texture = load(art)
			tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			tr.position = Vector2(60, 16)
			tr.size = Vector2(300, 368)
			tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
			card.add_child(tr)
		else:
			_mk(card, "立绘待绘制", 16, Vector2(60, 190), DIM, 300.0,
				HORIZONTAL_ALIGNMENT_CENTER)

		# 只留名字，不加任何形容词
		_mk(card, opts[i][0], 28, Vector2(0, 400), GOLD if on else PALE, 420.0,
			HORIZONTAL_ALIGNMENT_CENTER)

	# 发色：金色（初始）/ 蓝色 / 银色
	_build_hair_row(Vector2(0, 580))

	_hint("← → 选择性别　1 / 2 / 3 换发色　Enter 确认")


func _build_hair_row(pos: Vector2) -> void:
	var hair := [
		["gold", "金色", Color(0.94, 0.76, 0.33)],
		["blue", "蓝色", Color(0.34, 0.56, 0.92)],
		["silver", "银色", Color(0.80, 0.83, 0.88)],
	]
	var label := _mk(ui, "发色", 14, pos + Vector2(430, 8), DIM, 60.0)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	for i in hair.size():
		var key: String = hair[i][0]
		var on := Profile.hair_color == key
		var chip := Panel.new()
		chip.position = pos + Vector2(506 + i * 62, 0)
		chip.size = Vector2(40, 40)
		chip.mouse_filter = Control.MOUSE_FILTER_STOP
		var sb := StyleBoxFlat.new()
		sb.bg_color = hair[i][2]
		sb.set_corner_radius_all(20)
		sb.border_color = GOLD if on else Color(0.30, 0.34, 0.44)
		sb.set_border_width_all(3 if on else 2)
		chip.add_theme_stylebox_override("panel", sb)
		ui.add_child(chip)
		chip.gui_input.connect(func(e: InputEvent) -> void:
			if e is InputEventMouseButton and e.pressed \
					and (e as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
				Profile.hair_color = key
				_rebuild())
		_mk(ui, hair[i][1], 12, pos + Vector2(500 + i * 62, 44), DIM, 52.0,
			HORIZONTAL_ALIGNMENT_CENTER)


func _build_era() -> void:
	_title("选择纪元", "从任一历史节点切入；世界会先预演到那一刻，再把你还原进去")

	var eras: Array = Profile.eras()
	var cw := 132.0
	var gap := 8.0
	var x0 := (1280.0 - (cw * eras.size() + gap * (eras.size() - 1))) * 0.5

	for i in eras.size():
		var e: Dictionary = eras[i]
		var on := (i == sel_era)
		var card := _panel(ui, Rect2(x0 + i * (cw + gap), 128, cw, 250),
			GOLD if on else Color(0.30, 0.36, 0.50), 3 if on else 1,
			Color(0.05, 0.07, 0.13, 0.9 if on else 0.72))
		_on_click(card, func() -> void:
			sel_era = i
			_rebuild())
		_mk(card, ROMAN[i], 14, Vector2(0, 14), GOLD if on else DIM, cw - 28,
			HORIZONTAL_ALIGNMENT_CENTER)
		var nm := _mk(card, String(e.get("name", "")), 16, Vector2(0, 96),
			PALE if on else Color(0.72, 0.75, 0.82), cw - 16, HORIZONTAL_ALIGNMENT_CENTER)
		nm.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		var ago := int(e.get("alpha_years_ago", 0))
		var ago_txt := "当下" if ago == 0 else ("距今 %d 亿年" % int(ago / 100000000.0 * 10.0) if ago >= 100000000 else "距今 %d 万年" % int(ago / 10000.0))
		_mk(card, ago_txt, 11, Vector2(0, 214), Color(0.52, 0.56, 0.64), cw - 16,
			HORIZONTAL_ALIGNMENT_CENTER)

	var e2: Dictionary = eras[sel_era] if sel_era < eras.size() else {}
	var box := _panel(ui, Rect2(100, 400, 1080, 196), Color(0.42, 0.48, 0.62), 1,
		Color(0.04, 0.06, 0.11, 0.86))
	_mk(box, String(e2.get("name", "")), 32, Vector2(36, 20), GOLD, 980.0)
	var bar := ColorRect.new()
	bar.color = Color(GOLD.r, GOLD.g, GOLD.b, 0.5)
	bar.position = Vector2(38, 66)
	bar.size = Vector2(70, 2)
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(bar)
	_mk(box, String(e2.get("desc", "")), 16, Vector2(36, 84), Color(0.82, 0.84, 0.88), 1000.0)
	_mk(box, "起始 tick %d · 世界先以同一套律法推演到这里，再把玩家还原进去" % int(e2.get("start_tick", 0)),
		13, Vector2(36, 138), Color(0.58, 0.62, 0.70), 1000.0)

	_hint("← → 选择　Enter 进入该纪元")


func _enter_draw() -> void:
	var s := OS.get_environment("SR2D_CREATE_SEED")
	var seed_v := 0
	if s != "":
		seed_v = int(s)
	else:
		seed_v = int(Time.get_unix_time_from_system() * 1000.0) % 1000000
	Profile.draw_all(seed_v)
	draw_entered_at = t


func _build_draw() -> void:
	_title("降生抽签", "抽两样：职阶 · 魔力特性（元素亲和随其中同得）")

	# 左：立绘
	var pc := _panel(ui, Rect2(64, 150, 288, 492), Color(0.44, 0.38, 0.24), 2,
		Color(0.045, 0.06, 0.11, 0.9))
	var portrait := Profile.portrait_path(Profile.gender)
	if ResourceLoader.exists(portrait):
		var pframe := ColorRect.new()
		pframe.color = Color(0.082, 0.082, 0.082, 1.0)
		pframe.position = Vector2(14, 14)
		pframe.size = Vector2(260, 464)
		pframe.mouse_filter = Control.MOUSE_FILTER_IGNORE
		pc.add_child(pframe)

		var tr := TextureRect.new()
		tr.texture = load(portrait)
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tr.position = Vector2(14, 14)
		tr.size = Vector2(260, 464)
		tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		pc.add_child(tr)

	# 右上：职阶
	var ca := _panel(ui, Rect2(384, 150, 832, 178), Profile.rarity_color(), 2)
	_mk(ca, "降生结果 · %s" % Profile.rarity_name(), 13, Vector2(20, 14), Color(0.60, 0.66, 0.78), 780.0)
	_mk(ca, "%s  %s" % [Profile.vocation, Profile.rarity_stars()], 30,
		Vector2(20, 40), Profile.rarity_color(), 780.0)
	var lines := Profile.effect_lines()
	_mk(ca, "　".join(lines) if lines.size() > 0 else "无加成", 15,
		Vector2(20, 92), Color(0.84, 0.86, 0.90), 780.0)
	_mk(ca, Profile.vocation_text, 13, Vector2(20, 128), Color(0.58, 0.62, 0.70), 780.0)

	# 右中：魔力特性
	var cb := _panel(ui, Rect2(384, 344, 832, 166),
		Color(0.62, 0.46, 0.86) if Profile.affinity != "" else Color(0.30, 0.36, 0.50), 2)
	if Profile.affinity != "":
		_mk(cb, "魔力特性：%s" % Profile.affinity, 24, Vector2(20, 18),
			Color(0.78, 0.66, 0.98), 780.0)
		_mk(cb, Profile.affinity_text, 14, Vector2(20, 62), Color(0.80, 0.82, 0.88), 780.0)
		if Profile.affinity_element != "":
			_mk(cb, "元素亲和：%s" % Profile.affinity_element, 13,
				Vector2(20, 132), Color(0.62, 0.68, 0.80), 780.0)
	else:
		_mk(cb, "魔力特性：未觉醒", 24, Vector2(20, 18), Color(0.66, 0.70, 0.80), 780.0)
		_mk(cb, "十分之一者才有 —— 本次你不在其中", 14, Vector2(20, 62),
			Color(0.56, 0.60, 0.68), 780.0)

	# 右下：魔力亲和度
	var cc := _panel(ui, Rect2(384, 526, 832, 78), Color(0.30, 0.36, 0.50), 1)
	_mk(cc, "魔力亲和度 %d" % Profile.mana_affinity, 15, Vector2(20, 12),
		Color(0.84, 0.86, 0.90), 780.0)
	_mk(cc, "冥想吸收效率 ×%.2f" % Profile.absorption_factor(), 12,
		Vector2(20, 38), Color(0.56, 0.60, 0.68), 780.0)
	var tray := ColorRect.new()
	tray.color = Color(0.12, 0.14, 0.20, 0.9)
	tray.position = Vector2(20, 62)
	tray.size = Vector2(600, 6)
	tray.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cc.add_child(tray)
	var fill := ColorRect.new()
	fill.color = Color(0.42, 0.62, 0.94)
	fill.position = Vector2(20, 62)
	fill.size = Vector2(600.0 * float(Profile.mana_affinity) / 100.0, 6)
	fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cc.add_child(fill)

	# 逐张浮现，制造「抽」的过程感
	var cards := [pc, ca, cb, cc]
	for i in cards.size():
		var c: Panel = cards[i]
		c.modulate.a = 0.0
		var tw := create_tween()
		tw.tween_interval(0.18 * float(i))
		tw.tween_property(c, "modulate:a", 1.0, 0.32).set_trans(Tween.TRANS_SINE)

	_hint("Enter 继续", 662.0)


func _build_route() -> void:
	_title("选择修炼路线", "三线开局全开，路线只决定起手侧重")

	var opts := [
		["法师", "冥想法 · 蕴养魔核", "魔核 +10 · 魔力池回复 +25%", "开局偏重魔力吸收"],
		["剑士", "呼吸法 · 蕴养心脏", "体能 +10 · 移速 +5%", "开局偏重体能积累"],
	]
	for i in 2:
		var on := (i == sel_route)
		var card := _panel(ui, Rect2(180, 146 + i * 218, 920, 190),
			GOLD if on else Color(0.30, 0.36, 0.50), 3 if on else 1)
		_on_click(card, func() -> void:
			sel_route = i
			_rebuild())
		_mk(card, opts[i][0], 28, Vector2(28, 18), GOLD if on else PALE, 840.0)
		_mk(card, opts[i][1], 15, Vector2(28, 68), Color(0.78, 0.80, 0.86), 840.0)
		_mk(card, opts[i][2], 16, Vector2(28, 100), Color(0.86, 0.82, 0.62), 840.0)
		_mk(card, opts[i][3], 13, Vector2(28, 140), DIM, 840.0)

	_hint("← → 选择　Enter 降生")


# ---------------------------------------------------------------- 输入

func _input(event: InputEvent) -> void:
	if lock_input or not (event is InputEventKey):
		return
	var k := event as InputEventKey
	if not k.pressed or k.echo:
		return
	match k.keycode:
		KEY_ENTER, KEY_KP_ENTER:
			_confirm()
		KEY_ESCAPE:
			_back()
		KEY_LEFT, KEY_UP:
			_move(-1)
		KEY_RIGHT, KEY_DOWN:
			_move(1)
		KEY_1, KEY_2, KEY_3:
			if step == GENDER:
				var idx := [KEY_1, KEY_2, KEY_3].find(k.keycode)
				Profile.hair_color = Profile.HAIR_COLORS[idx]
				_rebuild()
			else:
				return
		_:
			return
	get_viewport().set_input_as_handled()


func _move(d: int) -> void:
	match step:
		GENDER:
			sel_gender = clampf(sel_gender + d, 0, 1)
		ERA:
			sel_era = clampi(sel_era + d, 0, Profile.eras().size() - 1)
		ROUTE:
			sel_route = clampf(sel_route + d, 0, 1)
		_:
			return
	_rebuild()


func _confirm() -> void:
	match step:
		TITLE:
			step = GENDER
			_rebuild()
		GENDER:
			Profile.gender = "male" if sel_gender == 0 else "female"
			step = ERA
			_rebuild()
		ERA:
			var eras: Array = Profile.eras()
			if sel_era < eras.size():
				var e: Dictionary = eras[sel_era]
				Profile.era_key = String(e.get("key", "alpha"))
				Profile.era_name = String(e.get("name", "阿尔法纪元"))
				Profile.era_desc = String(e.get("desc", ""))
				Profile.start_tick = int(e.get("start_tick", 0))
			step = DRAW
			# 降生只抽一次：从路线屏回退再进来不应重抽
			if not Profile.drawn:
				_enter_draw()
			_rebuild()
		DRAW:
			step = ROUTE
			_rebuild()
		ROUTE:
			Profile.route = "magic" if sel_route == 0 else "sword"
			_finish()


func _back() -> void:
	match step:
		TITLE:
			get_tree().quit()
		GENDER:
			step = TITLE
			_rebuild()
		ERA:
			step = GENDER
			_rebuild()
		DRAW:
			step = ERA
			_rebuild()
		ROUTE:
			step = DRAW
			_rebuild()


func _finish() -> void:
	lock_input = true
	var layer := CanvasLayer.new()
	layer.layer = 20
	add_child(layer)
	var black := ColorRect.new()
	black.color = Color(0.02, 0.03, 0.05, 0.0)
	black.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	black.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(black)
	var tw := create_tween()
	tw.tween_property(black, "color:a", 1.0, 0.55)
	tw.tween_callback(func() -> void:
		get_tree().change_scene_to_file("res://main.tscn"))


# ---------------------------------------------------------------- 截图

func _schedule_shot() -> void:
	var path := OS.get_environment("SR2D_CREATE_SHOT")
	if path == "":
		return
	await get_tree().create_timer(1.1).timeout
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(path)
	get_tree().quit()
