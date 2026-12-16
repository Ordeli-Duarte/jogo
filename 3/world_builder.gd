class_name WorldBuilder
extends RefCounted
## Builds the map from a tile grid (data/world/*.json). See the "legend" in the json.
## Visuals use MultiMesh per layer (few draw calls, light on phones).
## Collision: one StaticBody with a box per solid tile.

const TILE := 2.0

const LAYER_COLORS := {
	"path": Color(0.78, 0.68, 0.45),
	"water": Color(0.22, 0.48, 0.82),
	"tall_grass": Color(0.2, 0.58, 0.2),
	"trunk": Color(0.42, 0.27, 0.14),
	"crown": Color(0.16, 0.5, 0.2),
	"mountain": Color(0.5, 0.48, 0.46),
	"rock": Color(0.6, 0.58, 0.55),
	"wall": Color(0.9, 0.85, 0.72),
	"roof": Color(0.7, 0.25, 0.2),
	"door": Color(0.45, 0.28, 0.12),
}


static func build(root: Node3D, map: Dictionary, on_grass_enter: Callable, on_grass_exit: Callable, on_door: Callable) -> Vector3:
	var rows: Array = map.get("rows", [])
	var grid_h := rows.size()
	var grid_w := 1
	for row in rows:
		grid_w = max(grid_w, str(row).length())

	var layers := {}  # layer name -> Array of Transform3D
	var solids := StaticBody3D.new()
	root.add_child(solids)
	var spawn := Vector3(0, 1.0, 0)

	# ground under the whole map
	var ground_size := Vector3(grid_w * TILE, 1.0, grid_h * TILE)
	_visual_box(root, Vector3(0, -0.5, 0), ground_size, Color(0.3, 0.56, 0.28))
	_solid(solids, Vector3(0, -0.5, 0), ground_size)

	for r in grid_h:
		var line := str(rows[r])
		while line.length() < grid_w:
			line += "."
		for c in grid_w:
			var ch := line.substr(c, 1)
			var base := _tile_pos(c, r, grid_w, grid_h)
			match ch:
				"S":
					spawn = base + Vector3(0, 1.0, 0)
					_push(layers, "path", base + Vector3(0, 0.03, 0))
				"=":
					_push(layers, "path", base + Vector3(0, 0.03, 0))
				"G":
					_push(layers, "tall_grass", base + Vector3(0, 0.25, 0))
					var grass := _trigger(root, base + Vector3(0, 1.0, 0))
					grass.body_entered.connect(on_grass_enter)
					grass.body_exited.connect(on_grass_exit)
				"T":
					_push(layers, "trunk", base + Vector3(0, 0.8, 0))
					_push(layers, "crown", base + Vector3(0, 2.4, 0))
					_solid(solids, base + Vector3(0, 1.5, 0), Vector3(TILE, 3.0, TILE))
				"M":
					_push(layers, "mountain", base + Vector3(0, 3.0, 0))
					_solid(solids, base + Vector3(0, 3.0, 0), Vector3(TILE, 6.0, TILE))
				"R":
					_push(layers, "rock", base + Vector3(0, 0.6, 0))
					_solid(solids, base + Vector3(0, 0.6, 0), Vector3(TILE, 1.2, TILE))
				"~":
					_push(layers, "water", base + Vector3(0, 0.02, 0))
					_solid(solids, base + Vector3(0, 0.2, 0), Vector3(TILE, 0.4, TILE))
				"H":
					_push(layers, "wall", base + Vector3(0, 1.5, 0))
					_push(layers, "roof", base + Vector3(0, 3.3, 0))
					_solid(solids, base + Vector3(0, 1.5, 0), Vector3(TILE, 3.0, TILE))
				"D":
					_push(layers, "door", base + Vector3(0, 0.75, 0))
					var door_pos := base + Vector3(0, 1.0, 0)
					var door := _trigger(root, door_pos)
					door.body_entered.connect(on_door.bind(door_pos))

	for key in layers:
		_multimesh(root, _mesh_for(key), layers[key], LAYER_COLORS[key])

	return spawn


# ---------- helpers ----------

static func _tile_pos(c: int, r: int, w: int, h: int) -> Vector3:
	# map is centered on the origin
	return Vector3((c - (w - 1) / 2.0) * TILE, 0.0, (r - (h - 1) / 2.0) * TILE)


static func _push(layers: Dictionary, key: String, pos: Vector3) -> void:
	if not layers.has(key):
		layers[key] = []
	layers[key].append(Transform3D(Basis(), pos))


static func _mesh_for(key: String) -> Mesh:
	match key:
		"path":
			return _box_mesh(Vector3(TILE, 0.06, TILE))
		"water":
			return _box_mesh(Vector3(TILE, 0.04, TILE))
		"tall_grass":
			return _box_mesh(Vector3(TILE * 0.9, 0.5, TILE * 0.9))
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
		"mountain":
			return _box_mesh(Vector3(TILE, 6.0, TILE))
		"rock":
			return _box_mesh(Vector3(TILE * 0.8, 1.2, TILE * 0.8))
		"wall":
			return _box_mesh(Vector3(TILE, 3.0, TILE))
		"roof":
			return _box_mesh(Vector3(TILE * 1.1, 0.6, TILE * 1.1))
		"door":
			return _box_mesh(Vector3(TILE * 0.5, 1.5, 0.1))
	return _box_mesh(Vector3.ONE)


static func _box_mesh(size: Vector3) -> BoxMesh:
	var box := BoxMesh.new()
	box.size = size
	return box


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
	root.add_child(inst)


static func _visual_box(root: Node3D, pos: Vector3, size: Vector3, color: Color) -> void:
	var mesh := MeshInstance3D.new()
	mesh.mesh = _box_mesh(size)
	mesh.material_override = _material(color)
	mesh.position = pos
	root.add_child(mesh)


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
