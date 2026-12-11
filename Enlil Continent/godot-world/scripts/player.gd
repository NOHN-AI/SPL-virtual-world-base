extends CharacterBody3D
## 玩家角色：WASD 相对相机朝向移动，Shift 跑，空格跳，Q/E 或按住鼠标右键转相机。
##
## 两种落地模式（terrain 是否注入决定）：
##   · terrain == null → 老路径，靠 CharacterBody3D 撞平地碰撞体；
##   · terrain != null → **高度场跟随**：XZ 由 terrain 的 is_blocked()/in_world() 裁决，
##     Y 直接取 height_at()。物理不再负责地形阻挡（口径见 terrain_world.gd 文件头）。

const SPEED := 6.0
const SPEED_RUN := 10.0
const JUMP := 5.0
const GRAVITY := 14.0
const TURN_SPEED := 1.8
const MOUSE_SENS := 0.004

var yaw := 0.0
var pitch := -0.35
var arm_len := 7.0          # 由 main.gd 的 --cam=<米> 覆盖，近距离取景看描边用
var terrain = null
var grounded := true
var _airborne := false

var arm: SpringArm3D
var body_visual = null


func _ready() -> void:
	arm = SpringArm3D.new()
	arm.spring_length = arm_len
	arm.position = Vector3(0.0, 1.5, 0.0)
	add_child(arm)
	var cam := Camera3D.new()
	cam.fov = 60.0
	cam.current = true
	arm.add_child(cam)
	_apply_arm()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		var mm: InputEventMouseMotion = event
		yaw -= mm.relative.x * MOUSE_SENS
		pitch = clampf(pitch - mm.relative.y * MOUSE_SENS, -1.2, 0.3)
		_apply_arm()


func _apply_arm() -> void:
	arm.rotation = Vector3(pitch, yaw, 0.0)


func _physics_process(delta: float) -> void:
	if Input.is_physical_key_pressed(KEY_Q):
		yaw += TURN_SPEED * delta
		_apply_arm()
	if Input.is_physical_key_pressed(KEY_E):
		yaw -= TURN_SPEED * delta
		_apply_arm()

	var dir := Vector3.ZERO
	if Input.is_physical_key_pressed(KEY_W):
		dir.z -= 1.0
	if Input.is_physical_key_pressed(KEY_S):
		dir.z += 1.0
	if Input.is_physical_key_pressed(KEY_A):
		dir.x -= 1.0
	if Input.is_physical_key_pressed(KEY_D):
		dir.x += 1.0
	dir = dir.rotated(Vector3.UP, yaw)
	dir.y = 0.0
	var moving := dir.length() > 0.001
	if moving:
		dir = dir.normalized()

	var running := moving and Input.is_physical_key_pressed(KEY_SHIFT)
	var speed := SPEED_RUN if running else SPEED

	if terrain == null:
		_physics_flat(delta, dir, speed)
	else:
		_physics_terrain(delta, dir, speed)

	if body_visual != null:
		if moving:
			body_visual.rotation.y = atan2(-dir.x, -dir.z)
			body_visual.play("run" if running else "walk")
		else:
			body_visual.play("idle")


func _physics_flat(delta: float, dir: Vector3, speed: float) -> void:
	velocity.x = dir.x * speed
	velocity.z = dir.z * speed
	if is_on_floor():
		grounded = true
		if Input.is_physical_key_pressed(KEY_SPACE):
			velocity.y = JUMP
	else:
		grounded = false
		velocity.y -= GRAVITY * delta
	move_and_slide()


func _physics_terrain(delta: float, dir: Vector3, speed: float) -> void:
	# 逐轴试走：被陡壁或深水挡住的那一轴退回，另一轴照常生效（能贴着山脚滑行）
	var nx := position.x + dir.x * speed * delta
	var nz := position.z + dir.z * speed * delta
	var tx := Vector2(nx, position.z)
	var tz := Vector2(position.x, nz)
	if terrain.inside(tx) and not terrain.blocked(tx):
		position.x = nx
	if terrain.inside(tz) and not terrain.blocked(tz):
		position.z = nz

	var gy := float(terrain.ground_y(Vector2(position.x, position.z)))
	if _airborne:
		velocity.y -= GRAVITY * delta
		position.y += velocity.y * delta
		if position.y <= gy:
			position.y = gy
			velocity.y = 0.0
			_airborne = false
			grounded = true
	else:
		position.y = gy
		grounded = true
		if Input.is_physical_key_pressed(KEY_SPACE):
			_airborne = true
			velocity.y = JUMP
			grounded = false


func state_line() -> String:
	if terrain == null:
		return "平地物理 is_on_floor=%s" % is_on_floor()
	var p := Vector2(position.x, position.z)
	return "高度场 地面=%.1f m 所在=%.1f m 面=%s 阻挡=%s 界内=%s" % [
		float(terrain.ground_y(p)), position.y, terrain.surface(p),
		terrain.blocked(p), terrain.inside(p)]
