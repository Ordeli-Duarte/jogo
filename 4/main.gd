extends Node3D
## Playable test: generated world (mainland + islands), zones, cities, houses,
## tall grass encounters, sea trips between docks.
## PC:    WASD move, SPACE jump, mouse look, ESC release mouse.
## Phone: left circle moves, drag on right side looks, round button jumps.

const SPEED := 6.0
const JUMP_VELOCITY := 7.0
const GRAVITY := 20.0
const MOUSE_SENS := 0.003
const TOUCH_LOOK_SENS := 0.006
const CAMERA_DISTANCE := 4.0
const ENCOUNTER_RATE := 0.3  # chance per second while walking in grass
const ENCOUNTER_COOLDOWN := 3.0
const SEA_TRIP_TIME := 1.5
const JOY_RADIUS := 110.0
const JUMP_RADIUS := 70.0
const MAP_PATH := "res://data/world/world_01.json"
const INTERIOR_ORIGIN := Vector3(500, 0, 500)  # house interiors sit far from the map

const TYPE_COLORS := {
	"normal": Color(0.66, 0.65, 0.48), "fire": Color(0.93, 0.5, 0.19),
	"water": Color(0.39, 0.56, 0.94), "electric": Color(0.97, 0.82, 0.18),
	"grass": Color(0.47, 0.78, 0.3), "ice": Color(0.6, 0.85, 0.85),
	"fighting": Color(0.76, 0.18, 0.16), "poison": Color(0.64, 0.24, 0.63),
	"ground": Color(0.88, 0.75, 0.4), "flying": Color(0.66, 0.56, 0.94),
	"psychic": Color(0.97, 0.35, 0.6), "bug": Color(0.66, 0.73, 0.1),
	"rock": Color(0.71, 0.63, 0.21), "ghost": Color(0.45, 0.34, 0.59),
	"dragon": Color(0.44, 0.21, 0.99), "dark": Color(0.44, 0.34, 0.28),
	"steel": Color(0.72, 0.72, 0.81), "fairy": Color(0.84, 0.52, 0.68),
	"stellar": Color(0.5, 0.9, 0.9),
}

var player: CharacterBody3D
var pivot: Node3D
var hud: Control
var message_label: Label
var yaw := 0.0
var pitch := -0.35
var rng := RandomNumberGenerator.new()

# world
var zones: Array = []
var ports: Dictionary = {}
var world_w := 0
var world_h := 0
var current_zone := ""

# encounters
var species: Array = []  # loaded from res://data/pokemon.json if present
var grass_count := 0     # how many grass tiles the player is standing on
var encounter_cooldown := 0.0

# houses and sea trips
var return_pos := Vector3.ZERO  # where the player comes back out of a house
var traveling := false
var port_lock := false          # true right after a sea trip, until the player leaves the dock

# touch state
var touch_move := Vector2.ZERO  # -1..1 per axis, from the joystick
var touch_jump := false
var _move_finger := -1
var _jump_finger := -1
var _look_finger := -1


func _ready() -> void:
	rng.seed = 42
	if not OS.has_feature("mobile"):
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_load_species()
	var map := _load_map()
	var info := WorldBuilder.build(self, map, {
		"grass_enter": Callable(self, "_on_grass_enter"),
		"grass_exit": Callable(self, "_on_grass_exit"),
		"door": Callable(self, "_on_door"),
		"port": Callable(self, "_on_port"),
		"port_exit": Callable(self, "_on_port_exit"),
	})
	world_w = int(info["width"])
	world_h = int(info["height"])
	ports = info["ports"]
	zones = map.get("zones", [])
	_build_player(info["spawn"])
	_build_interior()
	_build_hud()


# ---------- data ----------

func _load_species() -> void:
	var path := "res://data/pokemon.json"
	if not FileAccess.file_exists(path):
		return  # no data yet, encounters use a placeholder
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	if parsed is Array:
		species = parsed


func _load_map() -> Dictionary:
	if FileAccess.file_exists(MAP_PATH):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(MAP_PATH))
		if parsed is Dictionary:
			return parsed
	push_warning("map not found, using a tiny fallback")
	return {"rows": ["..........S.........."], "heights": [], "zones": [], "ports": []}


# ---------- player and camera ----------

func _build_player(spawn: Vector3) -> void:
	player = CharacterBody3D.new()
	player.position = spawn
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


# ---------- zones ----------

func _update_zone() -> void:
	var col := int(floor(player.global_position.x / WorldBuilder.TILE + world_w / 2.0))
	var row := int(floor(player.global_position.z / WorldBuilder.TILE + world_h / 2.0))
	var found := ""
	for zone in zones:
		var inside: bool = col >= zone["col"] and col < zone["col"] + zone["w"] \
			and row >= zone["row"] and row < zone["row"] + zone["h"]
		if not inside:
			continue
		if zone["kind"] == "city":
			found = zone["name"]
			break  # cities are listed after regions, so they win
		if found == "":
			found = zone["name"]
	if found != current_zone:
		current_zone = found
		if found != "":
			_show_message(found)


# ---------- houses ----------

func _on_door(body: Node3D, door_pos: Vector3) -> void:
	if body != player:
		return
	return_pos = door_pos + Vector3(0, 0, WorldBuilder.TILE * 1.5)
	_teleport(INTERIOR_ORIGIN + Vector3(0, 1.0, 0))
	_show_message("Entrou na casa.")


func _build_interior() -> void:
	# one shared room, reused by every house
	var o := INTERIOR_ORIGIN
	_add_box(o + Vector3(0, -0.1, 0), Vector3(10, 0.2, 10), Color(0.6, 0.45, 0.3))
	_add_box(o + Vector3(0, 1.5, -5), Vector3(10, 3, 0.4), Color(0.9, 0.85, 0.72))
	_add_box(o + Vector3(-5, 1.5, 0), Vector3(0.4, 3, 10), Color(0.9, 0.85, 0.72))
	_add_box(o + Vector3(5, 1.5, 0), Vector3(0.4, 3, 10), Color(0.9, 0.85, 0.72))
	_add_box(o + Vector3(0, 1.5, 5), Vector3(10, 3, 0.4), Color(0.9, 0.85, 0.72))

	# exit: walk to the front of the room
	var exit_area := Area3D.new()
	exit_area.position = o + Vector3(0, 1.0, 3.5)
	var shape := BoxShape3D.new()
	shape.size = Vector3(2.0, 2.0, 1.0)
	var col := CollisionShape3D.new()
	col.shape = shape
	exit_area.add_child(col)
	exit_area.body_entered.connect(_on_interior_exit)
	add_child(exit_area)


func _on_interior_exit(body: Node3D) -> void:
	if body != player:
		return
	_teleport(return_pos)
	_show_message("Saiu da casa.")


# ---------- sea trips ----------

func _on_port(body: Node3D, port_id: String) -> void:
	if body != player or port_lock or traveling:
		return
	var port: Dictionary = ports[port_id]
	var dest: Dictionary = ports.get(port["to"], {})
	if dest.is_empty():
		return
	traveling = true
	_show_message(port["label"])
	get_tree().create_timer(SEA_TRIP_TIME).timeout.connect(_arrive.bind(dest["pos"]))


func _arrive(dock_pos: Vector3) -> void:
	traveling = false
	port_lock = true  # stops the arrival dock from sending the player straight back
	_teleport(dock_pos + Vector3(0, 1.0, 0))
	_show_message("Chegou ao porto.")


func _on_port_exit(body: Node3D) -> void:
	if body == player:
		port_lock = false


# ---------- encounters ----------

func _on_grass_enter(body: Node3D) -> void:
	if body == player:
		grass_count += 1


func _on_grass_exit(body: Node3D) -> void:
	if body == player:
		grass_count -= 1


func _update_encounters(delta: float) -> void:
	if encounter_cooldown > 0.0:
		encounter_cooldown -= delta
		return
	var moving := Vector2(player.velocity.x, player.velocity.z).length() > 0.5
	if grass_count > 0 and moving and rng.randf() < ENCOUNTER_RATE * delta:
		_start_encounter()


func _start_encounter() -> void:
	var entry: Dictionary = {"name": "???", "types": ["normal"]}
	if species.size() > 0:
		entry = species.pick_random()

	var types: Array = entry.get("types", ["normal"])
	var type_name: String = types[0] if types.size() > 0 else "normal"

	# placeholder monster: a sphere in the type's color, 3 m in front of the player
	var monster := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.5
	sphere.height = 1.0
	monster.mesh = sphere
	monster.material_override = _material(TYPE_COLORS.get(type_name, Color.WHITE))
	add_child(monster)
	monster.global_position = player.global_position - player.global_transform.basis.z * 3.0 + Vector3(0, 0.5, 0)
	get_tree().create_timer(4.0).timeout.connect(monster.queue_free)

	var display_name: String = str(entry.get("name", "???")).capitalize()
	_show_message("Wild %s appeared!" % display_name)
	encounter_cooldown = ENCOUNTER_COOLDOWN


# ---------- teleport and messages ----------

func _teleport(pos: Vector3) -> void:
	player.global_position = pos
	player.velocity = Vector3.ZERO


func _show_message(text: String) -> void:
	message_label.text = text
	get_tree().create_timer(2.5).timeout.connect(func():
		if message_label.text == text:
			message_label.text = ""
	)


# ---------- hud (touch buttons, messages) ----------

func _build_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)

	hud = Control.new()
	hud.set_anchors_preset(Control.PRESET_FULL_RECT)
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(hud)
	hud.draw.connect(_draw_hud)

	message_label = Label.new()
	message_label.position = Vector2(20, 20)
	message_label.add_theme_font_size_override("font_size", 28)
	layer.add_child(message_label)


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

	_update_encounters(delta)


func _process(_delta: float) -> void:
	pivot.global_position = pivot.global_position.lerp(
		player.global_position + Vector3(0, 1.4, 0), 0.2
	)
	pivot.rotation = Vector3(pitch, yaw, 0)
	_update_zone()
	hud.queue_redraw()


# ---------- helpers ----------

func _add_box(pos: Vector3, size: Vector3, color: Color) -> void:
	var body := StaticBody3D.new()
	body.position = pos
	add_child(body)

	var mesh := MeshInstance3D.new()
	mesh.mesh = WorldBuilder._box_mesh(size)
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
