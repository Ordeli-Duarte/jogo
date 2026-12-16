extends Node3D
## Playable test: flat map, box obstacles, third-person player.
## PC:    WASD move, SPACE jump, mouse look, ESC release mouse.
## Phone: left circle moves, drag on right side looks, round button jumps.

const SPEED := 6.0
const JUMP_VELOCITY := 7.0
const GRAVITY := 20.0
const MOUSE_SENS := 0.003
const TOUCH_LOOK_SENS := 0.006
const CAMERA_DISTANCE := 4.0
const WORLD_SIZE := 120.0
const OBSTACLE_COUNT := 40
const JOY_RADIUS := 110.0
const JUMP_RADIUS := 70.0

var player: CharacterBody3D
var pivot: Node3D
var hud: Control
var yaw := 0.0
var pitch := -0.35
var rng := RandomNumberGenerator.new()

# touch state
var touch_move := Vector2.ZERO  # -1..1 per axis, from the joystick
var touch_jump := false
var _move_finger := -1
var _jump_finger := -1
var _look_finger := -1


func _ready() -> void:
	rng.seed = 42  # same map every run, easier to test
	if not OS.has_feature("mobile"):
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_build_world()
	_build_player()
	_build_hud()


# ---------- world ----------

func _build_world() -> void:
	_add_box(Vector3(0, -0.5, 0), Vector3(WORLD_SIZE, 1, WORLD_SIZE), Color(0.35, 0.6, 0.3))

	for i in OBSTACLE_COUNT:
		var x := rng.randf_range(-WORLD_SIZE * 0.4, WORLD_SIZE * 0.4)
		var z := rng.randf_range(-WORLD_SIZE * 0.4, WORLD_SIZE * 0.4)
		var h := rng.randf_range(1.0, 4.0)
		var w := rng.randf_range(1.0, 3.0)
		var col := Color.from_hsv(rng.randf(), 0.5, 0.8)
		_add_box(Vector3(x, h * 0.5, z), Vector3(w, h, w), col)


func _build_player() -> void:
	player = CharacterBody3D.new()
	player.position = Vector3(0, 1.0, 0)
	add_child(player)

	var shape := CapsuleShape3D.new()
	shape.radius = 0.4
	shape.height = 1.8
	var col := CollisionShape3D.new()
	col.shape = shape
	player.add_child(col)

	var mesh := CapsuleMesh.new()
	mesh.radius = 0.4
	mesh.height = 1.8
	var body := MeshInstance3D.new()
	body.mesh = mesh
	body.material_override = _material(Color(0.9, 0.3, 0.2))
	player.add_child(body)

	# camera rig is not a child of the player, so facing and view stay independent
	pivot = Node3D.new()
	add_child(pivot)
	var camera := Camera3D.new()
	camera.position = Vector3(0, 0, CAMERA_DISTANCE)
	camera.current = true
	pivot.add_child(camera)


func _add_box(pos: Vector3, size: Vector3, color: Color) -> void:
	var body := StaticBody3D.new()
	body.position = pos
	add_child(body)

	var box := BoxMesh.new()
	box.size = size
	var mesh := MeshInstance3D.new()
	mesh.mesh = box
	mesh.material_override = _material(color)
	body.add_child(mesh)

	var shape := BoxShape3D.new()
	shape.size = size
	var col := CollisionShape3D.new()
	col.shape = shape
	body.add_child(col)


func _material(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	return mat


# ---------- hud (touch buttons) ----------

func _build_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	hud = Control.new()
	hud.set_anchors_preset(Control.PRESET_FULL_RECT)
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(hud)
	hud.draw.connect(_draw_hud)


func _draw_hud() -> void:
	var s := hud.get_viewport_rect().size
	var joy := _joy_center(s)
	hud.draw_circle(joy, JOY_RADIUS, Color(1, 1, 1, 0.12))
	hud.draw_arc(joy, JOY_RADIUS, 0.0, TAU, 48, Color(1, 1, 1, 0.4), 3.0)
	hud.draw_circle(joy + touch_move * JOY_RADIUS, 40.0, Color(1, 1, 1, 0.5))

	var jump_alpha := 0.5 if touch_jump else 0.25
	hud.draw_circle(_jump_center(s), JUMP_RADIUS, Color(1, 1, 1, jump_alpha))


func _joy_center(s: Vector2) -> Vector2:
	return Vector2(s.x * 0.16, s.y * 0.74)


func _jump_center(s: Vector2) -> Vector2:
	return Vector2(s.x * 0.86, s.y * 0.74)


# ---------- input ----------

func _input(event: InputEvent) -> void:
	var s := get_viewport().get_visible_rect().size
	if event is InputEventScreenTouch:
		if event.pressed:
			_on_touch_down(event.index, event.position, s)
		else:
			_on_touch_up(event.index)
	elif event is InputEventScreenDrag:
		_on_touch_drag(event, s)


func _on_touch_down(index: int, pos: Vector2, s: Vector2) -> void:
	if _move_finger == -1 and pos.distance_to(_joy_center(s)) < JOY_RADIUS * 1.4:
		_move_finger = index
		_update_joy(pos, s)
	elif _jump_finger == -1 and pos.distance_to(_jump_center(s)) < JUMP_RADIUS * 1.3:
		_jump_finger = index
		touch_jump = true
	elif _look_finger == -1 and pos.x > s.x * 0.4:
		_look_finger = index


func _on_touch_up(index: int) -> void:
	if index == _move_finger:
		_move_finger = -1
		touch_move = Vector2.ZERO
	if index == _jump_finger:
		_jump_finger = -1
		touch_jump = false
	if index == _look_finger:
		_look_finger = -1


func _on_touch_drag(event: InputEventScreenDrag, s: Vector2) -> void:
	if event.index == _move_finger:
		_update_joy(event.position, s)
	elif event.index == _look_finger:
		yaw -= event.relative.x * TOUCH_LOOK_SENS
		pitch = clamp(pitch - event.relative.y * TOUCH_LOOK_SENS, -1.2, 0.3)


func _update_joy(pos: Vector2, s: Vector2) -> void:
	var offset := pos - _joy_center(s)
	touch_move = (offset / JOY_RADIUS).limit_length(1.0)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		yaw -= event.relative.x * MOUSE_SENS
		pitch = clamp(pitch - event.relative.y * MOUSE_SENS, -1.2, 0.3)
	elif event is InputEventKey and event.pressed and event.physical_keycode == KEY_ESCAPE:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event is InputEventMouseButton and event.pressed and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE and not OS.has_feature("mobile"):
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


# ---------- game loop ----------

func _physics_process(delta: float) -> void:
	var x := float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A)) + touch_move.x
	var z := float(Input.is_physical_key_pressed(KEY_S)) - float(Input.is_physical_key_pressed(KEY_W)) + touch_move.y
	x = clamp(x, -1.0, 1.0)
	z = clamp(z, -1.0, 1.0)

	# input relative to camera yaw
	var forward := Vector3(-sin(yaw), 0, -cos(yaw))
	var right := Vector3(cos(yaw), 0, -sin(yaw))
	var dir := right * x - forward * z
	if dir.length() > 1.0:
		dir = dir.normalized()

	if player.is_on_floor():
		if Input.is_physical_key_pressed(KEY_SPACE) or touch_jump:
			player.velocity.y = JUMP_VELOCITY
	else:
		player.velocity.y -= GRAVITY * delta

	player.velocity.x = dir.x * SPEED
	player.velocity.z = dir.z * SPEED
	player.move_and_slide()

	if dir.length() > 0.01:
		player.rotation.y = atan2(-dir.x, -dir.z)


func _process(_delta: float) -> void:
	pivot.global_position = pivot.global_position.lerp(
		player.global_position + Vector3(0, 1.4, 0), 0.2
	)
	pivot.rotation = Vector3(pitch, yaw, 0)
	hud.queue_redraw()
