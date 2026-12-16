extends Node3D
## Playable test: generated world, cities (Pokémon Center, shop, gym), residents,
## real battles (wild by region, gym trainers), party, captures, save file.
## PC:    WASD move, SPACE jump, mouse look, E talk, M or ESC menu.
## Phone: left circle moves, drag right side looks, jump button, Falar / Menu buttons.

const SPEED := 6.0
const JUMP_VELOCITY := 7.0
const GRAVITY := 20.0
const MOUSE_SENS := 0.003
const TOUCH_LOOK_SENS := 0.006
const CAMERA_DISTANCE := 4.0
const ENCOUNTER_RATE := 0.3  # chance per second while walking in grass
const ENCOUNTER_COOLDOWN := 3.0
const SEA_TRIP_TIME := 1.5
const TALK_RANGE := 2.6
const JOY_RADIUS := 110.0
const JUMP_RADIUS := 70.0
const MAP_PATH := "res://data/world/world_01.json"
const SHOPS_PATH := "res://data/shops.json"
const GYMS_PATH := "res://data/gyms.json"
const ITEMS_PATH := "res://data/items.json"
const SPECIES_PATH := "res://data/pokemon.json"
const MOVES_PATH := "res://data/moves.json"
const TYPES_PATH := "res://data/types.json"
const NATURES_PATH := "res://data/natures.json"
const SAVE_PATH := "user://save.json"
const START_MONEY := 1000
const FOG_COLOR := Color(0.72, 0.82, 0.9)
const STARTERS := ["bulbasaur", "charmander", "squirtle"]
const STARTER_LEVEL := 5
const MAX_SPECIES_ID := 1025

# each building kind has its own room, far from the map
const ROOM_ORIGINS := {
	"house": Vector3(400, 0, 500),
	"center": Vector3(500, 0, 500),
	"shop": Vector3(600, 0, 500),
	"gym": Vector3(700, 0, 500),
}
const BUILDING_NAMES := {"house": "Casa", "center": "Centro Pokémon", "shop": "Loja", "gym": "Ginásio"}

# which types wild Pokémon can have in each region theme
const THEME_TYPES := {
	"forest": ["grass", "bug", "normal", "poison"],
	"mountain": ["rock", "ground", "flying", "normal"],
	"coast": ["water", "normal"],
	"desert": ["ground", "fire", "rock"],
	"snow": ["ice", "water", "normal"],
	"tropical": ["grass", "water", "flying", "bug"],
	"volcanic": ["fire", "rock", "dark"],
}

var player: CharacterBody3D
var pivot: Node3D
var ui: GameUI
var touch_hud: Control
var rng := RandomNumberGenerator.new()

# data
var shops: Dictionary = {}
var gyms: Dictionary = {}
var items: Dictionary = {}
var species_list: Array = []

# player state (saved)
var money := START_MONEY
var badges: Array = []
var inventory: Dictionary = {}
var party: Array = []  # creatures, max Rules.MAX_PARTY
var box: Array = []    # creatures sent to storage when the party is full

# world
var zones: Array = []
var ports: Dictionary = {}
var world_w := 0
var world_h := 0
var spawn_pos := Vector3.ZERO
var current_zone := ""
var region_theme := ""
var region_era := 1

# encounters
var grass_count := 0
var encounter_cooldown := 0.0

# buildings
var return_pos := Vector3.ZERO
var current_kind := ""     # building kind while inside, "" when outside
var current_region := ""   # region of the building you are in
var room_npcs: Array = []
var pending_gym_id := ""

# sea trips
var traveling := false
var port_lock := false

# talk
var near_npc: Node = null

# camera and touch
var yaw := 0.0
var pitch := -0.35
var touch_move := Vector2.ZERO
var touch_jump := false
var _move_finger := -1
var _jump_finger := -1
var _look_finger := -1


func _ready() -> void:
	rng.randomize()
	if not OS.has_feature("mobile"):
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

	species_list = _load_array(SPECIES_PATH)
	Rules.setup(_load_json(TYPES_PATH), _load_array(NATURES_PATH), _load_json(MOVES_PATH))
	shops = _load_json(SHOPS_PATH)
	gyms = _load_json(GYMS_PATH)
	items = _load_json(ITEMS_PATH)
	_load_save()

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
	spawn_pos = info["spawn"]
	_build_player(spawn_pos)
	_build_rooms()
	_setup_rendering()

	ui = GameUI.new()
	add_child(ui)
	ui.set_prompt_callback(Callable(self, "_on_talk_pressed"))
	ui.menu_requested.connect(_open_menu)
	ui.battle.finished.connect(_on_battle_finished)
	ui.set_money(money)
	_build_touch_hud()

	if party.is_empty():
		_offer_starter()


# ---------- data ----------

func _load_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		push_warning("missing " + path)
		return {}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}


func _load_array(path: String) -> Array:
	if not FileAccess.file_exists(path):
		push_warning("missing " + path)
		return []
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Array else []


func _load_map() -> Dictionary:
	if FileAccess.file_exists(MAP_PATH):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(MAP_PATH))
		if parsed is Dictionary:
			return parsed
	push_warning("map not found, using a tiny fallback")
	return {"rows": ["..........S.........."], "heights": [], "zones": [], "ports": []}


## Used when pokemon.json is missing, so the game still runs with a stand-in.
func _placeholder_species(name: String = "placeholder") -> Dictionary:
	return {
		"id": 0, "name": name, "types": ["normal"],
		"stats": {"hp": 45, "attack": 49, "defense": 49, "special-attack": 45, "special-defense": 45, "speed": 45},
		"base_experience": 60, "capture_rate": 45,
		"moves": [{"name": "tackle", "level": 1}],
	}


func _species_named(name: String) -> Dictionary:
	for s in species_list:
		if s.get("name", "") == name:
			return s
	return _placeholder_species(name)


func _species_by_id(id: int) -> Dictionary:
	for s in species_list:
		if int(s.get("id", -1)) == id:
			return s
	return _placeholder_species()


# ---------- save ----------

func _save() -> void:
	var file := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify({
			"money": money,
			"badges": badges,
			"inventory": inventory,
			"party": party.map(func(c): return Rules.save_form(c)),
			"box": box.map(func(c): return Rules.save_form(c)),
		}))


func _load_save() -> void:
	if not FileAccess.file_exists(SAVE_PATH):
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(SAVE_PATH))
	if not parsed is Dictionary:
		return
	money = int(parsed.get("money", START_MONEY))
	badges = parsed.get("badges", [])
	inventory = parsed.get("inventory", {})
	party = []
	for form in parsed.get("party", []):
		party.append(_creature_from_form(form))
	box = []
	for form in parsed.get("box", []):
		box.append(_creature_from_form(form))


func _creature_from_form(form: Dictionary) -> Dictionary:
	var c: Dictionary = form.duplicate(true)
	Rules.rehydrate(c, _species_by_id(int(form.get("id", 0))))
	return c


# ---------- starter ----------

func _offer_starter() -> void:
	var entries: Array = []
	for name in STARTERS:
		var sp := _species_named(name)
		entries.append({"id": name, "label": "%s  (Nv %d)" % [str(sp["name"]).capitalize(), STARTER_LEVEL], "disabled": false})
	ui.show_shop("Escolha seu primeiro Pokémon", entries, Callable(self, "_pick_starter"), Callable(self, "_starter_closed"))


func _pick_starter(name: String) -> void:
	var c := Rules.make_creature(_species_named(name), STARTER_LEVEL, rng)
	party.append(c)
	ui.close_shop()
	_save()
	ui.show_dialog(["Você escolheu %s!" % str(c["name"]).capitalize(), "Agora sua aventura começa."], Callable())


func _starter_closed() -> void:
	if party.is_empty():
		_offer_starter()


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

	pivot = Node3D.new()
	add_child(pivot)
	var camera := Camera3D.new()
	camera.position = Vector3(0, 0, CAMERA_DISTANCE)
	camera.current = true
	camera.far = WorldBuilder.VIEW_DISTANCE + 40.0
	pivot.add_child(camera)


# ---------- rendering ----------

func _setup_rendering() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = FOG_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.8, 0.85, 0.9)
	env.ambient_light_energy = 0.6
	env.fog_enabled = true
	env.fog_light_color = FOG_COLOR
	env.fog_density = 0.005
	env.fog_sky_affect = 0.0
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, 35, 0)
	sun.shadow_enabled = false
	add_child(sun)

	if OS.has_feature("mobile"):
		get_viewport().scaling_3d_scale = 0.75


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
		if zone["kind"] == "region":
			region_theme = str(zone.get("theme", ""))
			region_era = int(zone.get("era", 1))
		if zone["kind"] == "city":
			found = zone["name"]
			break  # cities are listed after regions, so they win
		if found == "":
			found = zone["name"]
	if found != current_zone:
		current_zone = found
		if found != "":
			ui.show_message(found)


# ---------- buildings ----------

func _build_rooms() -> void:
	# each kind gets a floor, four walls and an exit. The people inside are spawned on entry.
	for kind in ROOM_ORIGINS:
		var o: Vector3 = ROOM_ORIGINS[kind]
		_add_box(o + Vector3(0, -0.1, 0), Vector3(10, 0.2, 10), Color(0.6, 0.45, 0.3))
		_add_box(o + Vector3(0, 1.5, -5), Vector3(10, 3, 0.4), Color(0.9, 0.85, 0.72))
		_add_box(o + Vector3(-5, 1.5, 0), Vector3(0.4, 3, 10), Color(0.9, 0.85, 0.72))
		_add_box(o + Vector3(5, 1.5, 0), Vector3(0.4, 3, 10), Color(0.9, 0.85, 0.72))
		_add_box(o + Vector3(0, 1.5, 5), Vector3(10, 3, 0.4), Color(0.9, 0.85, 0.72))
		var exit_area := Area3D.new()
		exit_area.position = o + Vector3(0, 1.0, 3.5)
		var shape := BoxShape3D.new()
		shape.size = Vector3(2.0, 2.0, 1.0)
		var col := CollisionShape3D.new()
		col.shape = shape
		exit_area.add_child(col)
		exit_area.body_entered.connect(_on_interior_exit)
		add_child(exit_area)


func _on_door(body: Node3D, info: Dictionary) -> void:
	if body != player or current_kind != "":
		return
	var kind: String = info["kind"]
	current_kind = kind
	current_region = info["region"]
	return_pos = info["pos"] + Vector3(0, 0, WorldBuilder.TILE * 1.5)
	_spawn_room_npcs(kind)
	_teleport(ROOM_ORIGINS[kind] + Vector3(0, 1.0, 0))
	ui.show_message("Entrou: %s" % BUILDING_NAMES.get(kind, "prédio"))


func _on_interior_exit(body: Node3D) -> void:
	if body != player or current_kind == "":
		return
	_clear_room_npcs()
	_teleport(return_pos)
	ui.show_message("Saiu.")
	current_kind = ""


func _spawn_room_npcs(kind: String) -> void:
	_clear_room_npcs()
	var origin: Vector3 = ROOM_ORIGINS[kind]
	for entry in _room_people(kind):
		room_npcs.append(WorldBuilder.make_npc(self, origin + entry["offset"], entry["data"]))


func _clear_room_npcs() -> void:
	for npc in room_npcs:
		if is_instance_valid(npc):
			npc.queue_free()
	room_npcs.clear()


func _room_people(kind: String) -> Array:
	match kind:
		"center":
			return [{"offset": Vector3(0, 0, -3), "data": {
				"name": "Enfermeira Lia", "action": "heal",
				"lines": ["Bem-vindo ao Centro Pokémon!", "Vou curar seus Pokémon agora."],
			}}]
		"shop":
			var shop: Dictionary = shops.get(current_region, {})
			return [{"offset": Vector3(0, 0, -3), "data": {
				"name": shop.get("clerk", "Atendente"), "action": "shop",
				"lines": ["Bem-vindo à loja!", "Veja o que tenho hoje."],
			}}]
		"gym":
			var gym: Dictionary = gyms.get(current_region, {})
			return [{"offset": Vector3(0, 0, -3), "data": {
				"name": gym.get("leader", "Líder"), "action": "gym",
				"lines": gym.get("lines", ["Mostre sua força!"]),
			}}]
	return [{"offset": Vector3(0, 0, -3), "data": {
		"name": "Morador", "action": "talk", "lines": ["Esta é uma casa tranquila."],
	}}]


# ---------- talking and actions ----------

func _find_near_npc() -> Node:
	var best: Node = null
	var best_d := TALK_RANGE
	for n in get_tree().get_nodes_in_group("npcs"):
		var npc := n as Node3D
		if npc == null:
			continue
		var d: float = player.global_position.distance_to(npc.global_position)
		if d < best_d:
			best_d = d
			best = npc
	return best


func _on_talk_pressed() -> void:
	if near_npc == null or ui.is_open():
		return
	_interact(near_npc.get_meta("npc"))


func _interact(npc: Dictionary) -> void:
	match npc.get("action", "talk"):
		"heal":
			ui.show_dialog(npc["lines"], Callable(self, "_heal"))
		"shop":
			ui.show_dialog(npc["lines"], Callable(self, "_open_shop"))
		"gym":
			_challenge_gym(npc)
		_:
			ui.show_dialog(npc.get("lines", []), Callable())


func _heal() -> void:
	for c in party:
		c["hp"] = c["max_hp"]
		c["status"] = ""
		c["sleep_turns"] = 0
	_save()
	ui.show_message("Seus Pokémon estão curados. Jogo salvo.")


func _open_shop() -> void:
	var shop: Dictionary = shops.get(current_region, {})
	var entries: Array = []
	for item in shop.get("items", []):
		var unlock: String = item.get("unlock", "")
		var locked := unlock != "" and not badges.has(unlock)
		var label: String
		if locked:
			label = "%s  (requer %s)" % [item["name"], _gym_name(unlock)]
		else:
			label = "%s  -  %d" % [item["name"], int(item["price"])]
		entries.append({"id": item["id"], "label": label, "disabled": locked or money < int(item["price"])})
	ui.show_shop(shop.get("clerk", "Loja"), entries, Callable(self, "_buy"), Callable(self, "_on_shop_closed"))


func _buy(item_id: String) -> void:
	var shop: Dictionary = shops.get(current_region, {})
	for item in shop.get("items", []):
		if item["id"] != item_id:
			continue
		var price := int(item["price"])
		if money < price:
			ui.show_message("Dinheiro insuficiente.")
			return
		money -= price
		inventory[item_id] = int(inventory.get(item_id, 0)) + 1
		ui.set_money(money)
		_save()
		ui.show_message("Comprou: %s." % item["name"])
		_open_shop()
		return


func _on_shop_closed() -> void:
	ui.show_message("Até a próxima.")


func _gym_name(gym_id: String) -> String:
	for region in gyms:
		if gyms[region].get("id", "") == gym_id:
			return "o ginásio de %s" % region
	return gym_id


func _challenge_gym(npc: Dictionary) -> void:
	var gym: Dictionary = gyms.get(current_region, {})
	if gym.is_empty():
		ui.show_dialog(["Este ginásio ainda está fechado."], Callable())
		return
	var gym_id: String = gym["id"]
	if badges.has(gym_id):
		ui.show_dialog(["Você já venceu aqui. Continue sua jornada!"], Callable())
		return
	var requires = gym.get("requires")
	if requires != null and not badges.has(requires):
		ui.show_dialog(["Você ainda não pode desafiar este ginásio.", "Vença %s antes." % _gym_name(requires)], Callable())
		return
	pending_gym_id = gym_id
	ui.show_dialog(npc["lines"], Callable(self, "_start_gym_battle"))


func _start_gym_battle() -> void:
	var gym: Dictionary = gyms.get(current_region, {})
	var foes: Array = []
	var top_level := 1
	for entry in gym.get("team", []):
		var level := int(entry.get("level", 5))
		top_level = max(top_level, level)
		foes.append(Rules.make_creature(_species_named(entry.get("species", "")), level, rng))
	if foes.is_empty():
		pending_gym_id = ""
		return
	_start_battle(foes, gym.get("leader", "Líder"), 500 + 100 * top_level, false)


# ---------- battles ----------

func _has_fit() -> bool:
	for c in party:
		if int(c["hp"]) > 0:
			return true
	return false


func _start_battle(foes: Array, trainer_name: String, prize: int, can_flee: bool) -> void:
	if not _has_fit():
		ui.show_message("Seus Pokémon estão fracos. Vá ao Centro Pokémon.")
		pending_gym_id = ""
		return
	ui.battle.start(party, inventory, items, foes, trainer_name, prize, can_flee, rng)


func _start_wild() -> void:
	var sp := _pick_wild_species()
	var level := 3 + region_era * 3 + rng.randi_range(0, 3)
	var foe := Rules.make_creature(sp, level, rng)
	_start_battle([foe], "", 0, true)


func _pick_wild_species() -> Dictionary:
	var allowed: Array = THEME_TYPES.get(region_theme, [])
	var pool: Array = []
	for s in species_list:
		if int(s.get("id", 0)) > MAX_SPECIES_ID:
			continue
		var fits := allowed.is_empty()
		for t in s.get("types", []):
			if allowed.has(t):
				fits = true
		if fits:
			pool.append(s)
	if pool.is_empty():
		return _placeholder_species("Selvagem")
	return pool[rng.randi() % pool.size()]


func _on_battle_finished(result: Dictionary) -> void:
	match result["outcome"]:
		"win":
			money += int(result["prize"])
			ui.set_money(money)
			if pending_gym_id != "" and not badges.has(pending_gym_id):
				badges.append(pending_gym_id)
				var gym: Dictionary = gyms.get(current_region, {})
				ui.show_dialog(["Você ganhou a insígnia de %s!" % gym.get("leader", "líder")], Callable())
		"caught":
			_add_caught(result["caught"])
		"lose":
			_blackout()
		"fled":
			ui.show_message("Você fugiu.")
	if result["outcome"] != "lose":
		pending_gym_id = ""
	encounter_cooldown = ENCOUNTER_COOLDOWN
	_save()


func _add_caught(c: Dictionary) -> void:
	if party.size() < Rules.MAX_PARTY:
		party.append(c)
		ui.show_dialog(["%s entrou para o seu grupo!" % str(c["name"]).capitalize()], Callable())
	else:
		box.append(c)
		ui.show_dialog(["Seu grupo está cheio. %s foi para o PC." % str(c["name"]).capitalize()], Callable())


func _blackout() -> void:
	pending_gym_id = ""
	money = int(money / 2)
	ui.set_money(money)
	for c in party:
		c["hp"] = c["max_hp"]
		c["status"] = ""
		c["sleep_turns"] = 0
	_teleport(spawn_pos)
	ui.show_dialog(["Seus Pokémon desmaiaram e você voltou ao início.", "Você perdeu metade do dinheiro."], Callable())


# ---------- sea trips ----------

func _on_port(body: Node3D, port_id: String) -> void:
	if body != player or port_lock or traveling or current_kind != "":
		return
	var port: Dictionary = ports[port_id]
	var dest: Dictionary = ports.get(port["to"], {})
	if dest.is_empty():
		return
	traveling = true
	ui.show_message(port["label"])
	get_tree().create_timer(SEA_TRIP_TIME).timeout.connect(_arrive.bind(dest["pos"]))


func _arrive(dock_pos: Vector3) -> void:
	traveling = false
	port_lock = true  # stops the arrival dock from sending the player straight back
	_teleport(dock_pos + Vector3(0, 1.0, 0))
	ui.show_message("Chegou ao porto.")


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
		_start_wild()


# ---------- teleport ----------

func _teleport(pos: Vector3) -> void:
	player.global_position = pos
	player.velocity = Vector3.ZERO


# ---------- menu ----------

func _open_menu() -> void:
	if ui.is_open():
		return
	ui.open_menu(_menu_state(), Callable(self, "_save_from_menu"))


func _save_from_menu() -> void:
	_save()
	ui.show_message("Jogo salvo.")


func _menu_state() -> Dictionary:
	var labels: Array = []
	for region in gyms:
		var gym: Dictionary = gyms[region]
		if badges.has(gym.get("id", "")):
			labels.append("%s (%s)" % [gym.get("leader", "Líder"), region])
	return {
		"money": money,
		"badges": badges,
		"badge_labels": labels,
		"badges_total": gyms.size(),
		"inventory": inventory,
		"items": items,
		"party": party,
	}


# ---------- input ----------

func _input(event: InputEvent) -> void:
	if ui.is_open():
		return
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
	elif _look_finger == -1 and pos.x > s.x * 0.4 and pos.y < s.y * 0.6:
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
	if event is InputEventKey and event.pressed and not event.echo \
			and (event.physical_keycode == KEY_M or event.physical_keycode == KEY_ESCAPE):
		if ui.menu_open():
			ui.close_menu()
		else:
			_open_menu()
		return
	if ui.is_open():
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		yaw -= event.relative.x * MOUSE_SENS
		pitch = clamp(pitch - event.relative.y * MOUSE_SENS, -1.2, 0.3)
	elif event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_E:
		_on_talk_pressed()


# ---------- game loop ----------

func _physics_process(delta: float) -> void:
	var x := 0.0
	var z := 0.0
	if not ui.is_open():
		x = float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A)) + touch_move.x
		z = float(Input.is_physical_key_pressed(KEY_S)) - float(Input.is_physical_key_pressed(KEY_W)) + touch_move.y
	x = clamp(x, -1.0, 1.0)
	z = clamp(z, -1.0, 1.0)

	var forward := Vector3(-sin(yaw), 0, -cos(yaw))
	var right := Vector3(cos(yaw), 0, -sin(yaw))
	var dir := right * x - forward * z
	if dir.length() > 1.0:
		dir = dir.normalized()

	if player.is_on_floor():
		if not ui.is_open() and (Input.is_physical_key_pressed(KEY_SPACE) or touch_jump):
			player.velocity.y = JUMP_VELOCITY
	else:
		player.velocity.y -= GRAVITY * delta

	player.velocity.x = dir.x * SPEED
	player.velocity.z = dir.z * SPEED
	player.move_and_slide()

	if dir.length() > 0.01:
		player.rotation.y = atan2(-dir.x, -dir.z)

	if current_kind == "" and not traveling:
		_update_encounters(delta)


func _process(_delta: float) -> void:
	pivot.global_position = pivot.global_position.lerp(
		player.global_position + Vector3(0, 1.4, 0), 0.2
	)
	pivot.rotation = Vector3(pitch, yaw, 0)

	if ui.is_open():
		_move_finger = -1
		_jump_finger = -1
		_look_finger = -1
		touch_move = Vector2.ZERO
		touch_jump = false
		if not OS.has_feature("mobile"):
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif not OS.has_feature("mobile"):
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

	if current_kind == "":
		_update_zone()
	near_npc = _find_near_npc()
	ui.set_prompt(near_npc != null)
	if touch_hud:
		touch_hud.queue_redraw()


# ---------- touch hud ----------

func _build_touch_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	touch_hud = Control.new()
	touch_hud.set_anchors_preset(Control.PRESET_FULL_RECT)
	touch_hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(touch_hud)
	touch_hud.draw.connect(_draw_touch_hud)


func _draw_touch_hud() -> void:
	var s := touch_hud.get_viewport_rect().size
	var joy := _joy_center(s)
	touch_hud.draw_circle(joy, JOY_RADIUS, Color(1, 1, 1, 0.12))
	touch_hud.draw_arc(joy, JOY_RADIUS, 0.0, TAU, 48, Color(1, 1, 1, 0.4), 3.0)
	touch_hud.draw_circle(joy + touch_move * JOY_RADIUS, 40.0, Color(1, 1, 1, 0.5))
	var jump_alpha := 0.5 if touch_jump else 0.25
	touch_hud.draw_circle(_jump_center(s), JUMP_RADIUS, Color(1, 1, 1, jump_alpha))


func _joy_center(s: Vector2) -> Vector2:
	return Vector2(s.x * 0.16, s.y * 0.74)


func _jump_center(s: Vector2) -> Vector2:
	return Vector2(s.x * 0.86, s.y * 0.74)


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
