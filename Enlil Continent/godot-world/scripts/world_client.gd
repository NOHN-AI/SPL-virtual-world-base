extends Node
## 只读快照客户端 —— 连 bridge_server.py（默认 ws://127.0.0.1:8766）。
## 协议约定：绝不回写世界状态，客户端是纯观察者。
##
## 状态机自己管（不裸靠 WebSocketPeer 的 state，避免"连不上但一直挂在 CONNECTING"）：
##   DIALING →（OPEN）→ LIVE
##   DIALING →（CLOSED 或超过 CONNECT_TIMEOUT）→ 记一次失败 → BACKOFF → DIALING
##   失败满 MAX_RETRY 次 → FAKE（本地假数据，画面不能空），每 REPROBE_SECONDS 静默重探
##
## 2026-12-05 实测修正：初版把状态更新放在 add_child 之后才连信号，首条状态被丢掉；
## 且对拒绝连接的端口不做超时处理，导致降级路径永不触发。两处都已改。

signal snapshot_ready(snap: Dictionary)
signal status_changed(text: String)

enum Phase { DIALING, LIVE, BACKOFF, FAKE }

const DEFAULT_URL := "ws://127.0.0.1:8766"
const MAX_RETRY := 5
const BACKOFF_BASE := 0.5
const BACKOFF_CAP := 8.0
const CONNECT_TIMEOUT := 2.0
const REPROBE_SECONDS := 30.0

var url := DEFAULT_URL
var offline := true
var attempts := 0
var snap: Dictionary = {}

var _ws: WebSocketPeer
var _phase := Phase.DIALING
var _wait := 0.0
var _dial_t := 0.0
var _reprobe := 0.0
var _fake_t := 0.0
var _fake_phase := 0.0
var _status := ""


func _ready() -> void:
	var env := OS.get_environment("SR_WORLD_WS")
	if env != "":
		url = env
	_ws = WebSocketPeer.new()
	_dial(false)


func _dial(quiet: bool) -> void:
	_phase = Phase.DIALING
	_dial_t = 0.0
	var err := _ws.connect_to_url(url)
	if err != OK:
		if not quiet:
			_set_status("连接发起失败 err=%d（%d/%d）" % [err, attempts + 1, MAX_RETRY])
		_on_dial_failed()
	elif not quiet:
		_set_status("连接中 %s（%d/%d）" % [url, attempts + 1, MAX_RETRY])


func _on_dial_failed() -> void:
	attempts += 1
	if attempts >= MAX_RETRY:
		_phase = Phase.FAKE
		_reprobe = REPROBE_SECONDS
		_set_status("离线假数据（桥接不可达：%s）" % url)
	else:
		_phase = Phase.BACKOFF
		_wait = minf(BACKOFF_CAP, BACKOFF_BASE * pow(2.0, float(attempts - 1)))
		_set_status("未连接，%.1fs 后重连（%d/%d）" % [_wait, attempts, MAX_RETRY])


func _process(delta: float) -> void:
	match _phase:
		Phase.DIALING:
			_ws.poll()
			_dial_t += delta
			var st := _ws.get_ready_state()
			if st == WebSocketPeer.STATE_OPEN:
				_phase = Phase.LIVE
				offline = false
				attempts = 0
				_set_status("已连接 " + url)
			elif st == WebSocketPeer.STATE_CLOSED or _dial_t > CONNECT_TIMEOUT:
				if st != WebSocketPeer.STATE_CLOSED:
					_ws.close()
				_on_dial_failed()
		Phase.LIVE:
			_ws.poll()
			if _ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
				attempts = 0
				_ws = WebSocketPeer.new()
				_phase = Phase.BACKOFF
				_wait = BACKOFF_BASE
				_set_status("连接断开，%.1fs 后重连" % _wait)
			else:
				while _ws.get_available_packet_count() > 0:
					_on_packet(_ws.get_packet().get_string_from_utf8())
		Phase.BACKOFF:
			_wait -= delta
			if _wait <= 0.0:
				_wait = 0.0
				_dial(false)
		Phase.FAKE:
			_fake(delta)
			_reprobe -= delta
			if _reprobe <= 0.0:
				_reprobe = REPROBE_SECONDS
				_ws = WebSocketPeer.new()
				_dial(true)


func _on_packet(text: String) -> void:
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	snap = parsed
	snapshot_ready.emit(snap)


func _fake(delta: float) -> void:
	## 降级数据：字段名与 bridge 的短字段一致（id/n/x/y/s/hp/v/e/w/g + player 段）
	_fake_t += delta
	if _fake_t < 0.5:
		return
	_fake_t = 0.0
	_fake_phase += 0.2
	var agents: Array = []
	for i in range(8):
		var a := float(i) * 0.7853982 + _fake_phase
		agents.append({
			"id": 9000 + i,
			"n": "离线替身%d" % (i + 1),
			"x": 30.0 + 12.0 * cos(a),
			"y": 30.0 + 12.0 * sin(a),
			"s": "idle", "hp": 100.0, "v": "", "e": "", "w": 0.0, "g": 1,
		})
	snap = {
		"tick": -1, "wt": 0.0, "ts": 2.0,
		# 自证身份：main.gd 靠这个标记区分「桥上真数据 / 本地假数据 / 老桥没发 b」。
		# 不靠 client.offline —— 实测那个变量在 LIVE→断线→BACKOFF 之后不会被重置回 true，
		# 拿它判源会把断线后的兜底误报成桥接数据。
		"_fake": true,
		"agents": agents,
		"stats": {"alive": agents.size()},
		# 离线也要有建筑，否则一断线房子全消失。这 5 条的网格坐标换算成世界米制
		# 后正好等于 main.gd 里那组兜底位置：world = (sim - 30) * 2。
		"b": [
			["house", 23, 25, -1],      # → (-14, -10)
			["market", 36, 22, -1],     # → ( 12, -16)
			["library", 32, 37, -1],    # → (  4,  14)
			["workshop", 19, 33, -1],   # → (-22,   6)
			["garden", 40, 32, -1],     # → ( 20,   4)
		],
		"player": {
			"magic_rank": 1, "sword_rank": 1, "body_rank": 1,
			"mana": 100.0, "mana_max": 100.0, "mana_label": "魔力",
			"aoneng": false, "sword_prof": 0.0,
		},
	}
	snapshot_ready.emit(snap)


func _set_status(text: String) -> void:
	if text == _status:
		return
	_status = text
	status_changed.emit(text)
