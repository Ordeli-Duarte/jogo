class_name WorldBuilder
extends RefCounted
## Builds the world from data/world/world_01.json.
##
## Rendering is split into chunks (CHUNK x CHUNK tiles). Each chunk has its own
## meshes with a visibility range. Far chunks are not drawn (no GPU cost), but
## their collision and triggers still exist, so the world is never "removed".
##
## Ground: smooth heightfield. One collision shape for the whole map.
## Sea: one water plane, plus walls along the coast.

const TILE := 2.0
const CHUNK := 24           # tiles per chunk side
const VIEW_DISTANCE := 120.0  # meters; chunks farther than this are not drawn
const SEA_LEVEL := -0.3

const COL_GRASS := Color(0.32, 0.6, 0.3)
const COL_TALL := Color(0.2, 0.48, 0.2)
const COL_PATH := Color(0.8, 0.7, 0.5)
const COL_SEABED := Color(0.55, 0.5, 0.35)
const COL_WATER := Color(0.2, 0.45, 0.8, 0.8)
const COL_TRUNK := Color(0.42, 0.27, 0.14)
const COL_CROWN := Color(0.16, 0.5, 0.2)
const COL_ROCK := Color(0.6, 0.58, 0.55)
const COL_TUFT := Color(0.3, 0.7, 0.25)
const COL_WALL := Color(0.9, 0.85, 0.72)
const COL_ROOF := Color(0.7, 0.25, 0.2)
const COL_DOOR := Color(0.45, 0.28, 0.12)
const COL_DOCK := Color(0.5, 0.35, 0.2)


## Returns {spawn: Vector3, ports: {id: {pos, to, label}}, width: int, height: int}
static func build(root: Node3D, map: Dictionary, cb: Dictionary) -> Dictionary:
	var rows: Array = map.get("rows", [])
	var heights: Array = map.get("heights", [])
	var gh := rows.size()
	var gw := 0
	for row in rows:
		gw = max(gw, str(row).length())
	var vw := gw + 1
	var vh_count := gh + 1

	var chars: Array = []
	for r in gh:
		var line := str(rows[r])
		while line.length() < gw:
			line += "~"
		chars.append(line)

	# corner heights: average of the tiles touching each corner (smooth hills)
	var corner := PackedFloat32Array()
	corner.resize(vw * vh_count)
	for vy in vh_count:
		for vx in vw:
			var sum := 0.0
			var n := 0
			for ty in [vy - 1, vy]:
				for tx in [vx - 1, vx]:
					if tx >= 0 and ty >= 0 and tx < gw and ty < gh:
						sum += _tile_h(heights, tx, ty)
						n += 1
			corner[vy * vw + vx] = sum / max(n, 1)

	_build_ground(root, chars, corner, gw, gh, vw, vh_count)
	_build_sea(root, gw, gh)

	# props are collected per chunk: layers[chunk][layer_name] = Array of Transform3D
	var layers := {}
	var solids := StaticBody3D.new()
	root.add_child(solids)
	var spawn := Vector3(0, 1.0, 0)

	for r in gh:
		for c in gw:
			var ch: String = chars[r].substr(c, 1)
			var base := _tile_center(c, r, gw, gh, corner, vw)
			var chunk := _chunk_of(c, r)
			match ch:
				"S":
					spawn = base + Vector3(0, 1.0, 0)
				"T":
					_push(layers, chunk, "trunk", base + Vector3(0, 0.8, 0))
					_push(layers, chunk, "crown", base + Vector3(0, 2.4, 0))
					_solid(solids, base + Vector3(0, 1.5, 0), Vector3(TILE * 0.8, 3.0, TILE * 0.8))
				"R":
					_push(layers, chunk, "rock", base + Vector3(0, 0.5, 0))
					_solid(solids, base + Vector3(0, 0.5, 0), Vector3(TILE * 0.8, 1.0, TILE * 0.8))
				"G":
					_push(layers, chunk, "tuft", base + Vector3(0, 0.3, 0))
					var grass := _trigger(root, base + Vector3(0, 1.0, 0))
					grass.body_entered.connect(cb["grass_enter"])
					grass.body_exited.connect(cb["grass_exit"])
				"H":
					_push(layers, chunk, "wall", base + Vector3(0, 1.5, 0))
					_push(layers, chunk, "roof", base + Vector3(0, 3.3, 0))
					_solid(solids, base + Vector3(0, 1.5, 0), Vector3(TILE, 3.0, TILE))
				"D":
					_push(layers, chunk, "door", base + Vector3(0, 0.75, 0))
				"~":
					# sea tile next to land: a wall so the player cannot walk out to sea
					if _touches_land(chars, c, r, gw, gh):
						_solid(solids, Vector3(base.x, 0.0, base.z), Vector3(TILE, 1.2, TILE))

	# ports: docks with a trigger; the trigger starts a sea trip to the linked port
	var ports := {}
	for p in map.get("ports", []):
		var pc := int(p["col"])
		var pr := int(p["row"])
		var pos := _tile_center(pc, pr, gw, gh, corner, vw)
		_push(layers, _chunk_of(pc, pr), "dock", pos + Vector3(0, 0.05, 0))
		var port_id: String = p["id"]
		ports[port_id] = {"pos": pos, "to": p["to"], "label": p["label"]}
		var area := _trigger(root, pos + Vector3(0, 1.0, 0))
		area.body_entered.connect(cb["port"].bind(port_id))
		area.body_exited.connect(cb["port_exit"])

	# doors: each one opens a building. The info dict carries kind and region to the game.
	for d in map.get("doors", []):
		var dc := int(d["col"])
		var dr := int(d["row"])
		var door_base := _tile_center(dc, dr, gw, gh, corner, vw)
		var door_pos := door_base + Vector3(0, 1.0, 0)
		var info: Dictionary = d.duplicate()
		info["pos"] = door_pos
		var door := _trigger(root, door_pos)
		door.body_entered.connect(cb["door"].bind(info))

	# residents: a body you can talk to (group "npcs", data in meta "npc")
	for n in map.get("npcs", []):
		var npc_base := _tile_center(int(n["col"]), int(n["row"]), gw, gh, corner, vw)
		make_npc(root, npc_base, n)

	# one MultiMesh per layer and chunk, with a visibility range
	for chunk in layers:
		for key in layers[chunk]:
			_multimesh(root, _mesh_for(key), layers[chunk][key], _color_for(key))

	return {"spawn": spawn, "ports": ports, "width": gw, "height": gh}


## Creates a person you can talk to. data is a dictionary: name, lines, action, etc.
static func make_npc(root: Node3D, pos: Vector3, data: Dictionary) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.position = pos
	body.add_to_group("npcs")
	body.set_meta("npc", data)
	root.add_child(body)

	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.4
	capsule.height = 1.8
	var col := CollisionShape3D.new()
	col.shape = capsule
	col.position = Vector3(0, 0.9, 0)
	body.add_child(col)

	var mesh := CapsuleMesh.new()
	mesh.radius = 0.4
	mesh.height = 1.8
	var visual := MeshInstance3D.new()
	visual.mesh = mesh
	visual.position = Vector3(0, 0.9, 0)
	visual.material_override = _material(Color(0.3, 0.4, 0.9))
	body.add_child(visual)
	return body


# ---------- ground and sea ----------

static func _build_ground(root: Node3D, chars: Array, corner: PackedFloat32Array, gw: int, gh: int, vw: int, vh_count: int) -> void:
	# visual: one mesh per chunk, each one hidden when far away
	var chunks_x := int(ceil(float(gw) / CHUNK))
	var chunks_y := int(ceil(float(gh) / CHUNK))
	for cy in chunks_y:
		for cx in chunks_x:
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			for r in range(cy * CHUNK, min(gh, (cy + 1) * CHUNK)):
				for c in range(cx * CHUNK, min(gw, (cx + 1) * CHUNK)):
					var ch: String = chars[r].substr(c, 1)
					var col := COL_GRASS
					match ch:
						"=", "S", "D", "P":
							col = COL_PATH
						"~":
							col = COL_SEABED
						"G":
							col = COL_TALL
					var p00 := _corner_pos(c, r, gw, gh, corner, vw)
					var p10 := _corner_pos(c + 1, r, gw, gh, corner, vw)
					var p01 := _corner_pos(c, r + 1, gw, gh, corner, vw)
					var p11 := _corner_pos(c + 1, r + 1, gw, gh, corner, vw)
					st.set_color(col)
					st.add_vertex(p00)
					st.add_vertex(p01)
					st.add_vertex(p11)
					st.set_color(col)
					st.add_vertex(p00)
					st.add_vertex(p11)
					st.add_vertex(p10)
			st.generate_normals()
			var mesh := MeshInstance3D.new()
			mesh.mesh = st.commit()
			mesh.material_override = _vertex_material()
			_set_range(mesh)
			root.add_child(mesh)

	# collision: one heightfield for the whole map (always present)
	var ground := StaticBody3D.new()
	root.add_child(ground)
	var hm := HeightMapShape3D.new()
	hm.map_width = vw
	hm.map_depth = vh_count
	hm.map_data = corner
	var col_node := CollisionShape3D.new()
	col_node.shape = hm
	col_node.scale = Vector3(TILE, 1.0, TILE)  # heightmap spacing is 1, we want TILE
	ground.add_child(col_node)


static func _build_sea(root: Node3D, gw: int, gh: int) -> void:
	var plane := BoxMesh.new()
	plane.size = Vector3(gw * TILE, 0.1, gh * TILE)
	var sea := MeshInstance3D.new()
	sea.mesh = plane
	sea.position = Vector3(0, SEA_LEVEL, 0)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = COL_WATER
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	sea.material_override = mat
	root.add_child(sea)


# ---------- chunks ----------

static func _chunk_of(c: int, r: int) -> Vector2i:
	return Vector2i(c / CHUNK, r / CHUNK)


static func _set_range(node: GeometryInstance3D) -> void:
	# drawn only within VIEW_DISTANCE; beyond it the node costs nothing on the GPU
	node.visibility_range_begin = 0.0
	node.visibility_range_end = VIEW_DISTANCE


static func _push(layers: Dictionary, chunk: Vector2i, key: String, pos: Vector3) -> void:
	if not layers.has(chunk):
		layers[chunk] = {}
	var by_key: Dictionary = layers[chunk]
	if not by_key.has(key):
		by_key[key] = []
	by_key[key].append(Transform3D(Basis(), pos))


# ---------- tile math ----------

static func _tile_h(heights: Array, x: int, y: int) -> float:
	if y < heights.size() and x < heights[y].size():
		return float(heights[y][x])
	return 0.0


static func _corner_pos(vx: int, vy: int, gw: int, gh: int, corner: PackedFloat32Array, vw: int) -> Vector3:
	return Vector3((vx - gw / 2.0) * TILE, corner[vy * vw + vx], (vy - gh / 2.0) * TILE)


static func _tile_center(c: int, r: int, gw: int, gh: int, corner: PackedFloat32Array, vw: int) -> Vector3:
	var y := (corner[r * vw + c] + corner[r * vw + c + 1]
		+ corner[(r + 1) * vw + c] + corner[(r + 1) * vw + c + 1]) / 4.0
	return Vector3((c + 0.5 - gw / 2.0) * TILE, y, (r + 0.5 - gh / 2.0) * TILE)


static func _touches_land(chars: Array, c: int, r: int, gw: int, gh: int) -> bool:
	for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		var nx: int = c + d.x
		var ny: int = r + d.y
		if nx >= 0 and ny >= 0 and nx < gw and ny < gh:
			if chars[ny].substr(nx, 1) != "~":
				return true
	return false


# ---------- meshes and materials ----------

static func _mesh_for(key: String) -> Mesh:
	match key:
		"trunk":
			var cyl := CylinderMesh.new()
			cyl.top_radius = 0.3
			cyl.bottom_radius = 0.3
			cyl.height = 1.6
			return cyl
		"crown":
			var sphere := SphereMesh.new()
			sphere.radius = 1.2
			sphere.height = 2.4
			return sphere
		"rock":
			return _box_mesh(Vector3(TILE * 0.8, 1.0, TILE * 0.8))
		"tuft":
			return _box_mesh(Vector3(TILE * 0.9, 0.6, TILE * 0.9))
		"wall":
			return _box_mesh(Vector3(TILE, 3.0, TILE))
		"roof":
			return _box_mesh(Vector3(TILE * 1.1, 0.6, TILE * 1.1))
		"door":
			return _box_mesh(Vector3(TILE * 0.5, 1.5, 0.1))
		"dock":
			return _box_mesh(Vector3(TILE * 0.9, 0.1, TILE * 0.9))
	return _box_mesh(Vector3.ONE)


static func _color_for(key: String) -> Color:
	match key:
		"trunk":
			return COL_TRUNK
		"crown":
			return COL_CROWN
		"rock":
			return COL_ROCK
		"tuft":
			return COL_TUFT
		"wall":
			return COL_WALL
		"roof":
			return COL_ROOF
		"door":
			return COL_DOOR
		"dock":
			return COL_DOCK
	return Color.WHITE


static func _box_mesh(size: Vector3) -> BoxMesh:
	var box := BoxMesh.new()
	box.size = size
	return box


static func _vertex_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	return mat


static func _material(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	return mat


static func _multimesh(root: Node3D, mesh: Mesh, transforms: Array, color: Color) -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = transforms.size()
	for i in transforms.size():
		mm.set_instance_transform(i, transforms[i])
	var inst := MultiMeshInstance3D.new()
	inst.multimesh = mm
	inst.material_override = _material(color)
	_set_range(inst)
	root.add_child(inst)


static func _solid(body: StaticBody3D, pos: Vector3, size: Vector3) -> void:
	var shape := BoxShape3D.new()
	shape.size = size
	var col := CollisionShape3D.new()
	col.shape = shape
	col.position = pos
	body.add_child(col)


static func _trigger(root: Node3D, pos: Vector3) -> Area3D:
	var area := Area3D.new()
	area.position = pos
	var shape := BoxShape3D.new()
	shape.size = Vector3(TILE, 2.0, TILE)
	var col := CollisionShape3D.new()
	col.shape = shape
	area.add_child(col)
	root.add_child(area)
	return area
