class_name Rules
extends RefCounted
## Core rules: stats, damage, type chart, catching, experience.
## Based on main-series formulas (Gen 3 onward), simplified where noted:
## no abilities, no held items, no status conditions, no weather, no stat stages.

const STATS := ["hp", "attack", "defense", "special-attack", "special-defense", "speed"]
const BALL_MULT := {
	"ball": 1.0, "great_ball": 1.5, "ultra_ball": 2.0,
	"dive_ball": 1.5, "net_ball": 1.5, "solar_ball": 1.5,
}
const MAX_PARTY := 6
const MAX_MOVES := 4

static var type_chart: Dictionary = {}  # attacking type -> {double, half, none}
static var natures: Dictionary = {}     # nature name -> {increased_stat, decreased_stat}
static var moves: Dictionary = {}       # move name -> {name, type, power, accuracy, pp, damage_class}


static func setup(types: Dictionary, nature_list: Array, move_db: Dictionary) -> void:
	type_chart = types
	natures = {}
	for n in nature_list:
		natures[n["name"]] = n
	moves = move_db
	if not moves.has("tackle"):
		moves["tackle"] = {"name": "tackle", "type": "normal", "power": 40, "accuracy": 100, "pp": 35, "damage_class": "physical"}


# ---------- creatures ----------

## A new wild or trainer creature at a given level, with random IVs and nature.
static func make_creature(species: Dictionary, level: int, rng: RandomNumberGenerator) -> Dictionary:
	var ivs := {}
	var evs := {}
	for s in STATS:
		ivs[s] = rng.randi_range(0, 31)
		evs[s] = 0
	var nature_names := natures.keys()
	var nature := "hardy"
	if not nature_names.is_empty():
		nature = nature_names[rng.randi() % nature_names.size()]
	var c := {
		"id": species.get("id", 0),
		"name": species.get("name", "???"),
		"level": level,
		"exp": level * level * level,
		"nature": nature,
		"ivs": ivs,
		"evs": evs,
		"moves": [],
		"hp": 0,
		"max_hp": 0,
		"stats": {},
	}
	rehydrate(c, species)
	c["hp"] = c["max_hp"]
	c["moves"] = _initial_moves(c, species)
	return c


## Fills in the species data (types, base stats, learnset) and recalculates stats.
## Used for new creatures and for creatures loaded from the save file.
static func rehydrate(c: Dictionary, species: Dictionary) -> void:
	c["types"] = species.get("types", ["normal"])
	c["base"] = species.get("stats", {})
	c["base_exp"] = int(species.get("base_experience", 50))
	c["capture_rate"] = int(species.get("capture_rate", 45))
	c["learnset"] = species.get("moves", [])
	c["level"] = int(c.get("level", 1))
	c["exp"] = int(c.get("exp", 0))
	c["hp"] = int(c.get("hp", 0))
	c["status"] = str(c.get("status", ""))
	c["sleep_turns"] = int(c.get("sleep_turns", 0))
	recalc(c)


## The part of a creature that goes in the save file (species data is looked up again on load).
static func save_form(c: Dictionary) -> Dictionary:
	return {
		"id": c["id"], "name": c["name"], "level": c["level"], "exp": c["exp"],
		"nature": c["nature"], "ivs": c["ivs"], "evs": c["evs"],
		"moves": c["moves"], "hp": c["hp"],
		"status": c["status"], "sleep_turns": c["sleep_turns"],
	}


static func recalc(c: Dictionary) -> void:
	var level: int = c["level"]
	var stats := {}
	for s in STATS:
		var base := int(c["base"].get(s, 50))
		var iv := int(c["ivs"][s])
		var ev := int(c["evs"][s]) / 4
		var core := int(floor((2 * base + iv + ev) * level / 100.0))
		if s == "hp":
			stats[s] = core + level + 10
		else:
			stats[s] = int(floor((core + 5) * _nature_mult(c["nature"], s)))
	c["stats"] = stats
	c["max_hp"] = stats["hp"]
	c["hp"] = min(int(c["hp"]), int(c["max_hp"]))


static func _nature_mult(nature: String, stat: String) -> float:
	var n: Dictionary = natures.get(nature, {})
	if n.get("increased_stat") == stat:
		return 1.1
	if n.get("decreased_stat") == stat:
		return 0.9
	return 1.0


static func _initial_moves(c: Dictionary, species: Dictionary) -> Array:
	var known: Array = []
	for m in species.get("moves", []):
		if int(m.get("level", 0)) <= int(c["level"]) and moves.has(m["name"]):
			known.erase(m["name"])
			known.append(m["name"])
	while known.size() > MAX_MOVES:
		known.pop_front()
	if known.is_empty() and moves.has("tackle"):
		known.append("tackle")
	return known


static func _learned_at(c: Dictionary, level: int) -> Array:
	var out: Array = []
	for m in c.get("learnset", []):
		if int(m.get("level", 0)) == level and moves.has(m["name"]):
			out.append(m["name"])
	return out


# ---------- experience ----------

static func exp_for_level(level: int) -> int:
	return level * level * level  # medium-fast curve


## Experience a wild creature gives when defeated (main-series formula, no Exp. Share).
static func exp_from(defeated: Dictionary) -> int:
	return int(floor(float(defeated["base_exp"]) * int(defeated["level"]) / 7.0))


## Adds experience, levels up, learns moves. Returns messages to show the player.
static func gain_exp(c: Dictionary, amount: int) -> Array:
	var msgs: Array = []
	c["exp"] = int(c["exp"]) + amount
	while int(c["level"]) < 100 and int(c["exp"]) >= exp_for_level(int(c["level"]) + 1):
		c["level"] = int(c["level"]) + 1
		recalc(c)
		msgs.append("%s subiu para o nível %d!" % [c["name"], c["level"]])
		for mv in _learned_at(c, int(c["level"])):
			if c["moves"].has(mv):
				continue
			if c["moves"].size() >= MAX_MOVES:
				c["moves"].pop_front()  # forget the oldest move
			c["moves"].append(mv)
			msgs.append("%s aprendeu %s!" % [c["name"], str(moves[mv].get("name", mv)).capitalize()])
	return msgs


# ---------- battle math ----------

static func effectiveness(move_type: String, target_types: Array) -> float:
	var eff := 1.0
	var row: Dictionary = type_chart.get(move_type, {})
	for t in target_types:
		if row.get("none", []).has(t):
			return 0.0
		if row.get("double", []).has(t):
			eff *= 2.0
		elif row.get("half", []).has(t):
			eff *= 0.5
	return eff


## Returns {damage, effect, crit}. effect is 0, 0.25, 0.5, 1, 2 or 4.
static func calc_damage(attacker: Dictionary, defender: Dictionary, move: Dictionary, rng: RandomNumberGenerator) -> Dictionary:
	var out := {"damage": 0, "effect": 1.0, "crit": false}
	var physical: bool = move.get("damage_class", "") == "physical"
	var atk_key := "attack" if physical else "special-attack"
	var def_key := "defense" if physical else "special-defense"
	var power := float(move.get("power", 0))
	var eff := effectiveness(str(move.get("type", "normal")), defender["types"])
	out["effect"] = eff
	if eff == 0.0 or power <= 0.0:
		return out
	var a := float(attacker["stats"][atk_key])
	if physical and attacker.get("status", "") == "burn":
		a *= 0.5
	var d := float(defender["stats"][def_key])
	var level := float(attacker["level"])
	var base := floor(floor(2.0 * level / 5.0 + 2.0) * power * a / d / 50.0) + 2.0
	var stab := 1.5 if attacker["types"].has(move.get("type")) else 1.0
	var crit := rng.randf() < 1.0 / 24.0
	var random_factor := rng.randf_range(0.85, 1.0)
	var dmg := floor(base * stab * eff * (1.5 if crit else 1.0) * random_factor)
	out["damage"] = max(1, int(dmg))
	out["crit"] = crit
	return out


## Chance to catch (simplified from the main-series formula). Lower HP and better balls help.
static func catch_chance(c: Dictionary, ball_mult: float) -> float:
	var hp := float(c["hp"])
	var mx := float(c["max_hp"])
	var a := ((3.0 * mx - 2.0 * hp) * float(c["capture_rate"]) * ball_mult) / (3.0 * mx)
	return clamp(a / 255.0, 0.03, 1.0)


# ---------- status conditions ----------
# Simplified: one status at a time, no status stages. Sleep lasts 1-3 turns.

const STATUS_NAMES := {"burn": "queimado", "poison": "envenenado", "paralysis": "paralisado",
	"sleep": "dormindo", "freeze": "congelado"}
const STATUS_TAGS := {"burn": "Queim", "poison": "Env", "paralysis": "Par",
	"sleep": "Sono", "freeze": "Cong"}
## Status moves: move name -> status it inflicts on the target.
const STATUS_MOVES := {
	"thunder-wave": "paralysis", "stun-spore": "paralysis", "will-o-wisp": "burn",
	"toxic": "poison", "poison-powder": "poison", "sleep-powder": "sleep", "hypnosis": "sleep",
}
## Damaging moves that can inflict a status: move name -> [status, chance in percent].
const SECONDARY := {
	"ember": ["burn", 10], "flamethrower": ["burn", 10],
	"thunderbolt": ["paralysis", 10], "thunder-shock": ["paralysis", 10],
	"ice-beam": ["freeze", 10], "poison-sting": ["poison", 30], "sludge-bomb": ["poison", 30],
}


static func immune(target: Dictionary, status: String) -> bool:
	var t: Array = target["types"]
	match status:
		"burn":
			return t.has("fire")
		"paralysis":
			return t.has("electric")
		"freeze":
			return t.has("ice")
		"poison":
			return t.has("poison") or t.has("steel")
	return false


## Returns true if the status was applied.
static func apply_status(target: Dictionary, status: String) -> bool:
	if str(target["status"]) != "" or immune(target, status):
		return false
	target["status"] = status
	if status == "sleep":
		target["sleep_turns"] = randi_range(1, 3)
	return true


static func status_tag(c: Dictionary) -> String:
	var s := str(c.get("status", ""))
	if s == "":
		return ""
	return "  [%s]" % STATUS_TAGS.get(s, s)


static func effective_speed(c: Dictionary) -> float:
	var s := float(c["stats"]["speed"])
	if str(c["status"]) == "paralysis":
		s *= 0.5
	return s


## Checks if the creature can act this turn. msg uses one %s for the name (may be empty).
static func can_act(c: Dictionary, rng: RandomNumberGenerator) -> Dictionary:
	match str(c["status"]):
		"sleep":
			c["sleep_turns"] = int(c["sleep_turns"]) - 1
			if int(c["sleep_turns"]) <= 0:
				c["status"] = ""
				return {"ok": true, "msg": "%s acordou!"}
			return {"ok": false, "msg": "%s está dormindo."}
		"freeze":
			if rng.randf() < 0.2:
				c["status"] = ""
				return {"ok": true, "msg": "%s descongelou!"}
			return {"ok": false, "msg": "%s está congelado!"}
		"paralysis":
			if rng.randf() < 0.25:
				return {"ok": false, "msg": "%s está paralisado e não consegue se mover!"}
	return {"ok": true, "msg": ""}


## Damage taken at the end of a turn (burn and poison). Returns {damage, msg}.
static func residual(c: Dictionary) -> Dictionary:
	match str(c["status"]):
		"burn":
			return {"damage": max(1, int(c["max_hp"]) / 16), "msg": "%s sofre com a queimadura!"}
		"poison":
			return {"damage": max(1, int(c["max_hp"]) / 8), "msg": "%s sofre com o veneno!"}
	return {"damage": 0, "msg": ""}
