class_name BattleScreen
extends Control
## Turn-based battle. Wild Pokémon or trainer (gym). Fills the screen while open.
## Messages show one at a time with "Continuar". finished(result) fires at the end.

signal finished(result: Dictionary)

const FLEE_CHANCE := 0.6
const TRAINER_EXP_BONUS := 1.5
const HEAL_ITEMS := {"potion": 20, "super_potion": 50}

var party: Array = []         # the player's creatures, changed in place
var inventory: Dictionary = {}
var item_db: Dictionary = {}
var foes: Array = []          # enemy creatures, in order
var foe_index := 0
var trainer_name := ""        # empty for wild battles
var prize := 0
var can_flee := true
var rng: RandomNumberGenerator
var active := 0
var caught: Dictionary = {}
var pending_end := ""         # "win", "lose", "fled" or "caught" once decided
var forced_switch := false

var _queue: Array = []
var _then: Callable

var _foe_label: Label
var _foe_bar: ProgressBar
var _me_label: Label
var _me_bar: ProgressBar
var _log: Label
var _log_button: Button
var _menu: VBoxContainer


func _ready() -> void:
	_build()
	visible = false


# ---------- public ----------

func start(p_party: Array, p_inventory: Dictionary, p_items: Dictionary, p_foes: Array,
		p_trainer_name: String, p_prize: int, p_can_flee: bool, p_rng: RandomNumberGenerator) -> void:
	party = p_party
	inventory = p_inventory
	item_db = p_items
	foes = p_foes
	foe_index = 0
	trainer_name = p_trainer_name
	prize = p_prize
	can_flee = p_can_flee
	rng = p_rng
	caught = {}
	pending_end = ""
	forced_switch = false
	active = _first_alive()
	visible = true

	if trainer_name != "":
		_say("%s quer lutar!" % trainer_name)
		_say("%s enviou %s!" % [trainer_name, _cap(foes[0]["name"])])
	else:
		_say("Um %s selvagem apareceu!" % _cap(foes[0]["name"]))
	_say("Vai, %s!" % _cap(party[active]["name"]))
	_flush(Callable(self, "_show_main_menu"))


# ---------- layout ----------

func _build() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var bg := ColorRect.new()
	bg.color = Color(0.08, 0.12, 0.18, 0.95)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var root := VBoxContainer.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.offset_left = 30
	root.offset_right = -30
	root.offset_top = 30
	root.offset_bottom = -30
	add_child(root)

	var foe_box := _creature_box()
	_foe_label = foe_box[0]
	_foe_bar = foe_box[1]
	root.add_child(foe_box[2])

	var log_panel := PanelContainer.new()
	log_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(log_panel)
	var log_box := VBoxContainer.new()
	log_panel.add_child(log_box)
	_log = Label.new()
	_log.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_log.add_theme_font_size_override("font_size", 26)
	_log.size_flags_vertical = Control.SIZE_EXPAND_FILL
	log_box.add_child(_log)
	_log_button = Button.new()
	_log_button.text = "Continuar"
	_log_button.custom_minimum_size = Vector2(0, 56)
	_log_button.pressed.connect(_advance)
	log_box.add_child(_log_button)

	var me_box := _creature_box()
	_me_label = me_box[0]
	_me_bar = me_box[1]
	root.add_child(me_box[2])

	_menu = VBoxContainer.new()
	root.add_child(_menu)


func _creature_box() -> Array:
	var box := VBoxContainer.new()
	var label := Label.new()
	label.add_theme_font_size_override("font_size", 22)
	box.add_child(label)
	var bar := ProgressBar.new()
	bar.max_value = 100
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(0, 22)
	box.add_child(bar)
	return [label, bar, box]


# ---------- message queue ----------

func _say(text: String) -> void:
	_queue.append(text)


## Shows queued messages one by one, then calls then.
func _flush(then: Callable) -> void:
	_then = then
	_advance()


func _advance() -> void:
	if _queue.is_empty():
		var cb := _then
		_then = Callable()
		if cb.is_valid():
			cb.call()
		return
	_log.text = str(_queue.pop_front())
	_set_menu(false)
	_refresh()


func _set_menu(show_menu: bool) -> void:
	_menu.visible = show_menu
	_log_button.visible = not show_menu


# ---------- screens ----------

func _show_main_menu() -> void:
	_refresh()
	_set_menu(true)
	_clear_menu()
	if forced_switch:
		_show_switch()
		return
	_menu_button("Lutar", _show_moves)
	_menu_button("Mochila", _show_bag)
	_menu_button("Pokémon", _show_switch)
	if can_flee and trainer_name == "":
		_menu_button("Fugir", func(): _turn({"type": "flee"}))


func _show_moves() -> void:
	_clear_menu()
	var me: Dictionary = party[active]
	for mv in me["moves"]:
		var move: Dictionary = Rules.moves.get(mv, {})
		var label := "%s  (%s)" % [_cap(move.get("name", mv)), move.get("type", "?")]
		_menu_button(label, func(): _turn({"type": "move", "move": mv}))
	_menu_button("Voltar", _show_main_menu)


func _show_bag() -> void:
	_clear_menu()
	var any := false
	for item_id in inventory:
		var qty := int(inventory[item_id])
		if qty <= 0:
			continue
		var item: Dictionary = item_db.get(item_id, {})
		var category: String = item.get("category", "misc")
		var usable := category == "ball" or HEAL_ITEMS.has(item_id) or item_id == "antidote"
		if not usable:
			continue
		if category == "ball" and trainer_name != "":
			continue  # no catching another trainer's Pokémon
		any = true
		_menu_button("%s  x%d" % [item.get("name", item_id), qty], func(): _turn({"type": "item", "id": item_id}))
	if not any:
		_add_text("Nada útil agora.")
	_menu_button("Voltar", _show_main_menu)


func _show_switch() -> void:
	_clear_menu()
	for i in party.size():
		var c: Dictionary = party[i]
		if i == active or int(c["hp"]) <= 0:
			continue
		_menu_button("%s   Nv %d   HP %d/%d" % [_cap(c["name"]), c["level"], c["hp"], c["max_hp"]],
			func(): _turn({"type": "switch", "index": i}))
	if not forced_switch:
		_menu_button("Voltar", _show_main_menu)


# ---------- turn ----------

func _turn(action: Dictionary) -> void:
	_set_menu(false)
	var me: Dictionary = party[active]
	var foe: Dictionary = foes[foe_index]
	var foe_move := _ai_move(foe)

	match action["type"]:
		"move":
			var me_first := Rules.effective_speed(me) >= Rules.effective_speed(foe)
			if me_first:
				_attack(me, foe, action["move"])
				if int(foe["hp"]) > 0:
					_attack(foe, me, foe_move)
			else:
				_attack(foe, me, foe_move)
				if int(me["hp"]) > 0:
					_attack(me, foe, action["move"])
		"item":
			if _use_item_now(action["id"]):
				pending_end = "caught"
			else:
				_attack(foe, me, foe_move)
		"switch":
			_say("Volta, %s!" % _cap(me["name"]))
			active = int(action["index"])
			_say("Vai, %s!" % _cap(party[active]["name"]))
			_attack(foe, party[active], foe_move)
		"flee":
			if rng.randf() < FLEE_CHANCE:
				_say("Você fugiu!")
				pending_end = "fled"
			else:
				_say("Não conseguiu fugir!")
				_attack(foe, me, foe_move)

	if pending_end == "":
		_residual(party[active])
		_residual(foes[foe_index])
	_flush(Callable(self, "_after_turn"))


func _residual(c: Dictionary) -> void:
	if int(c["hp"]) <= 0:
		return
	var r := Rules.residual(c)
	if int(r["damage"]) > 0:
		c["hp"] = max(0, int(c["hp"]) - int(r["damage"]))
		_say(str(r["msg"]) % _cap(c["name"]))
		if int(c["hp"]) == 0:
			_say("%s desmaiou!" % _cap(c["name"]))


func _attack(attacker: Dictionary, defender: Dictionary, move_name: String) -> void:
	var gate := Rules.can_act(attacker, rng)
	if str(gate["msg"]) != "":
		_say(str(gate["msg"]) % _cap(attacker["name"]))
	if not gate["ok"]:
		return
	if move_name == "":
		_say("%s não tem golpes!" % _cap(attacker["name"]))
		return
	var move: Dictionary = Rules.moves.get(move_name, {})
	_say("%s usou %s!" % [_cap(attacker["name"]), _cap(move.get("name", move_name))])
	var accuracy = move.get("accuracy")
	if accuracy != null and rng.randf() * 100.0 > float(accuracy):
		_say("Mas errou!")
		return
	if move.get("damage_class", "status") == "status" or move.get("power") == null:
		var status: String = Rules.STATUS_MOVES.get(move_name, "")
		if status == "":
			_say("(Este golpe ainda não tem efeito.)")
		elif Rules.apply_status(defender, status):
			_say("%s ficou %s!" % [_cap(defender["name"]), Rules.STATUS_NAMES[status]])
		else:
			_say("Mas não funcionou.")
		return
	var r := Rules.calc_damage(attacker, defender, move, rng)
	if r["effect"] == 0.0:
		_say("Não afetou %s." % _cap(defender["name"]))
		return
	defender["hp"] = max(0, int(defender["hp"]) - int(r["damage"]))
	if r["crit"]:
		_say("Acerto crítico!")
	if r["effect"] > 1.0:
		_say("É super efetivo!")
	elif r["effect"] < 1.0:
		_say("Não é muito efetivo...")
	if Rules.SECONDARY.has(move_name) and int(defender["hp"]) > 0:
		var sec: Array = Rules.SECONDARY[move_name]
		if rng.randf() * 100.0 < float(sec[1]) and Rules.apply_status(defender, str(sec[0])):
			_say("%s ficou %s!" % [_cap(defender["name"]), Rules.STATUS_NAMES[sec[0]]])
	if int(defender["hp"]) == 0:
		_say("%s desmaiou!" % _cap(defender["name"]))


## Returns true if the ball caught the foe (battle ends).
func _use_item_now(id: String) -> bool:
	if int(inventory.get(id, 0)) <= 0:
		_say("Você não tem mais isso.")
		return false
	var item: Dictionary = item_db.get(id, {})
	var item_name: String = item.get("name", id)

	if Rules.BALL_MULT.has(id):
		inventory[id] = int(inventory[id]) - 1
		_say("Você jogou %s!" % item_name)
		var foe: Dictionary = foes[foe_index]
		if rng.randf() < Rules.catch_chance(foe, Rules.BALL_MULT[id]):
			caught = foe
			_say("Pronto! %s foi capturado!" % _cap(foe["name"]))
			return true
		_say("Ah, não! %s escapou!" % _cap(foe["name"]))
		return false

	if HEAL_ITEMS.has(id):
		var me: Dictionary = party[active]
		if int(me["hp"]) <= 0:
			_say("Não dá para curar um Pokémon desmaiado.")
			return false
		inventory[id] = int(inventory[id]) - 1
		me["hp"] = min(int(me["max_hp"]), int(me["hp"]) + int(HEAL_ITEMS[id]))
		_say("%s recuperou HP!" % _cap(me["name"]))
		return false

	if id == "antidote":
		var patient: Dictionary = party[active]
		if str(patient["status"]) != "poison" and str(patient["status"]) != "burn":
			_say("Não tem efeito nele.")
			return false
		inventory[id] = int(inventory[id]) - 1
		patient["status"] = ""
		_say("%s foi curado!" % _cap(patient["name"]))
		return false

	_say("%s não tem efeito agora." % item_name)
	return false


func _ai_move(foe: Dictionary) -> String:
	var options: Array = []
	for mv in foe["moves"]:
		var move: Dictionary = Rules.moves.get(mv, {})
		if move.get("power") != null:
			options.append(mv)
	if options.is_empty():
		return ""
	return options[rng.randi() % options.size()]


func _after_turn() -> void:
	var me: Dictionary = party[active]
	var foe: Dictionary = foes[foe_index]

	if pending_end != "":
		_flush(Callable(self, "_decide"))
		return

	if int(foe["hp"]) == 0 and int(me["hp"]) > 0:
		var gained := Rules.exp_from(foe)
		if trainer_name != "":
			gained = int(gained * TRAINER_EXP_BONUS)
		_say("%s ganhou %d de experiência!" % [_cap(me["name"]), gained])
		for msg in Rules.gain_exp(me, gained):
			_say(msg)
		foe_index += 1
		if foe_index < foes.size():
			_say("%s enviou %s!" % [trainer_name if trainer_name != "" else "Você", _cap(foes[foe_index]["name"])])
		else:
			if trainer_name != "":
				_say("Você derrotou %s!" % trainer_name)
				if prize > 0:
					_say("Você ganhou %d moedas!" % prize)
			pending_end = "win"

	if int(me["hp"]) == 0:
		if _first_alive() == -1 or _no_alive():
			_say("Todos os seus Pokémon desmaiaram...")
			pending_end = "lose"
		else:
			forced_switch = true

	_flush(Callable(self, "_decide"))


func _decide() -> void:
	if pending_end != "":
		_finish(pending_end)
		return
	_show_main_menu()


func _finish(outcome: String) -> void:
	_set_menu(false)
	visible = false
	_log_button.visible = false
	finished.emit({
		"outcome": outcome,
		"caught": caught,
		"prize": prize if outcome == "win" else 0,
	})


# ---------- helpers ----------

func _first_alive() -> int:
	for i in party.size():
		if int(party[i]["hp"]) > 0:
			return i
	return -1


func _no_alive() -> bool:
	return _first_alive() == -1


func _refresh() -> void:
	if party.is_empty() or foes.is_empty():
		return
	var me: Dictionary = party[active]
	var foe: Dictionary = foes[foe_index]
	_me_label.text = "%s  Nv %d   HP %d/%d%s" % [_cap(me["name"]), me["level"], me["hp"], me["max_hp"], Rules.status_tag(me)]
	_me_bar.value = 100.0 * float(me["hp"]) / max(1, int(me["max_hp"]))
	_foe_label.text = "%s  Nv %d%s" % [_cap(foe["name"]), foe["level"], Rules.status_tag(foe)]
	_foe_bar.value = 100.0 * float(foe["hp"]) / max(1, int(foe["max_hp"]))


func _clear_menu() -> void:
	for child in _menu.get_children():
		_menu.remove_child(child)
		child.queue_free()


func _menu_button(text: String, action: Callable) -> void:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 52)
	b.pressed.connect(action)
	_menu.add_child(b)


func _add_text(text: String) -> void:
	var label := Label.new()
	label.text = text
	_menu.add_child(label)


func _cap(text) -> String:
	return str(text).capitalize()
