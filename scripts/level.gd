class_name Level
extends Node3D
## Builds a hotel floor from a seed. Every peer builds the same floor from the same seed.

const CELL := 10.0
const HEIGHT := 4.0
const DOOR_W := 3.0
const DOOR_H := 2.8
const WALL := 0.3
const NAV := 0.5
const DIRS: Array[Vector2i] = [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1)]
const THEMES := ["suite", "bar", "library", "kitchen", "ballroom", "hall", "baths"]

var rng := RandomNumberGenerator.new()
var rooms := {} # Vector2i -> theme
var links := {} # Vector2i -> Array[Vector2i] of connected neighbours
var spots: Array[Vector3] = [] # places loot can sit
var winches: Array[Node3D] = []
var winch_labels: Array[Label3D] = []
var nav := AStarGrid2D.new()
var body: StaticBody3D
var water: MeshInstance3D
var flickers: Array[OmniLight3D] = []


func build(level_seed: int, depth: int) -> void:
	rng.seed = level_seed
	_plan(mini(6 + depth * 2, 18), 1 + int(depth >= 2) + int(depth >= 4))
	body = StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	add_child(body)
	_init_nav()
	for cell: Vector2i in rooms:
		_build_room(cell)
	_build_water()


static func center(cell: Vector2i) -> Vector3:
	return Vector3(cell.x * CELL, 0, cell.y * CELL)


static func cell_of(pos: Vector3) -> Vector2i:
	return Vector2i(roundi(pos.x / CELL), roundi(pos.z / CELL))


# --- Layout ---------------------------------------------------------------

func _plan(count: int, winch_count: int) -> void:
	rooms[Vector2i.ZERO] = "bell"
	links[Vector2i.ZERO] = [] as Array[Vector2i]
	var order: Array[Vector2i] = [Vector2i.ZERO]
	while order.size() < count:
		# Prefer recent rooms, which gives longer and less blobby floors.
		var from := order[maxi(0, order.size() - 1 - rng.randi_range(0, 4))]
		var to := from + DIRS[rng.randi_range(0, 3)]
		if rooms.has(to):
			continue
		rooms[to] = THEMES[rng.randi_range(0, THEMES.size() - 1)]
		links[to] = [] as Array[Vector2i]
		_link(from, to)
		order.append(to)
	for cell in order: # a few loops, so there is usually a second way out
		for d in DIRS:
			var n := cell + d
			if rooms.has(n) and not links[cell].has(n) and rng.randf() < 0.3:
				_link(cell, n)
	# Winches go in rooms spread over the build order, never next to the start.
	for i in winch_count:
		var idx := clampi(roundi((i + 1.0) * (count - 1) / winch_count), 2, count - 1)
		rooms[order[idx]] = "winch"


func _link(a: Vector2i, b: Vector2i) -> void:
	links[a].append(b)
	links[b].append(a)


func distances_from_start() -> Dictionary:
	var dist := {Vector2i.ZERO: 0}
	var queue: Array[Vector2i] = [Vector2i.ZERO]
	while not queue.is_empty():
		var c: Vector2i = queue.pop_front()
		for n: Vector2i in links[c]:
			if not dist.has(n):
				dist[n] = dist[c] + 1
				queue.append(n)
	return dist


# --- Navigation -----------------------------------------------------------

func _init_nav() -> void:
	var lo := Vector2i.ZERO
	var hi := Vector2i.ZERO
	for c: Vector2i in rooms:
		lo = lo.min(c)
		hi = hi.max(c)
	var per := int(CELL / NAV)
	@warning_ignore("integer_division")
	var half := per / 2
	nav.region = Rect2i(lo * per - Vector2i(half, half), (hi - lo + Vector2i.ONE) * per + Vector2i.ONE)
	nav.cell_size = Vector2(NAV, NAV)
	nav.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	nav.update()
	nav.fill_solid_region(nav.region, true)
	for c: Vector2i in rooms:
		nav.fill_solid_region(Rect2i(c * per - Vector2i(half - 1, half - 1), Vector2i(per - 1, per - 1)), false)
	for c: Vector2i in rooms:
		for n: Vector2i in links[c]:
			var mid := (c + n) * half
			var side := Vector2i(absi(n.y - c.y), absi(n.x - c.x))
			for k in range(-2, 3):
				nav.set_point_solid(mid + side * k, false)


func nav_id(pos: Vector3) -> Vector2i:
	var id := Vector2i(roundi(pos.x / NAV), roundi(pos.z / NAV))
	return id.clamp(nav.region.position, nav.region.end - Vector2i.ONE)


func open_id(pos: Vector3) -> Vector2i:
	var id := nav_id(pos)
	for r in 6:
		var best := id
		var best_d := INF
		for x in range(-r, r + 1):
			for y in range(-r, r + 1):
				var q := id + Vector2i(x, y)
				if nav.is_in_boundsv(q) and not nav.is_point_solid(q):
					var d := Vector2(x, y).length()
					if d < best_d:
						best_d = d
						best = q
		if best_d < INF:
			return best
	return id


func path(from: Vector3, to: Vector3) -> PackedVector3Array:
	var out := PackedVector3Array()
	for id in nav.get_id_path(open_id(from), open_id(to), true):
		out.append(Vector3(id.x * NAV, 0, id.y * NAV))
	return out


# --- Geometry -------------------------------------------------------------

func _solid(size: Vector3, pos: Vector3, base := Transform3D.IDENTITY, block := true) -> void:
	var shape := BoxShape3D.new()
	shape.size = size
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.transform = base * Transform3D(Basis.IDENTITY, pos)
	body.add_child(cs)
	if not block:
		return
	# All furniture is turned by quarter turns, so its footprint stays a rectangle.
	var c := base * pos
	var e := (base.basis * size).abs() * 0.5 + Vector3.ONE * 0.35
	for x in range(ceili((c.x - e.x) / NAV), floori((c.x + e.x) / NAV) + 1):
		for z in range(ceili((c.z - e.z) / NAV), floori((c.z + e.z) / NAV) + 1):
			var id := Vector2i(x, z)
			if nav.is_in_boundsv(id):
				nav.set_point_solid(id, true)


func _build_room(cell: Vector2i) -> void:
	var theme: String = rooms[cell]
	var o := center(cell)
	var b := Art.Batch.new()
	var paper: StandardMaterial3D
	var floor_mat: StandardMaterial3D
	match theme:
		"suite":
			paper = Art.surface("paper", Color("7a3b45"), Color("a8645a"))
			floor_mat = Art.surface("carpet", Color("243f4d"), Color("b98a3f"))
		"bar":
			paper = Art.surface("paper", Color("1d4b4a"), Color("b98a3f"))
			floor_mat = Art.surface("plank", Color("6b442c"), Color("33201a"))
		"library":
			paper = Art.surface("paper", Color("3c4a2e"), Color("77803f"))
			floor_mat = Art.surface("carpet", Color("6e2f2b"), Color("c79a4e"))
		"kitchen", "baths":
			paper = Art.surface("tile", Color("a9c4b6"), Color("5f9490"), 1.4)
			floor_mat = Art.surface("tile", Color("c9d2c4"), Color("2c4a4c"), 3.0)
		"ballroom":
			paper = Art.surface("paper", Color("8c6a3a"), Color("d6b264"))
			floor_mat = Art.surface("tile", Color("d8c9a4"), Color("5e2430"), 4.0)
		_:
			paper = Art.surface("paper", Color("1b4f5a"), Color("3f8080"))
			floor_mat = Art.surface("carpet", Color("7c2f33"), Color("d0a04a"))
	b.box(Vector3(CELL, 0.3, CELL), o + Vector3(0, -0.15, 0), floor_mat)
	_solid(Vector3(CELL, 1.0, CELL), o + Vector3(0, -0.5, 0), Transform3D.IDENTITY, false)
	b.box(Vector3(CELL, 0.3, CELL), o + Vector3(0, HEIGHT + 0.15, 0), Art.surface("plaster", Color("5d6b66"), Color.WHITE))
	_solid(Vector3(CELL, 0.3, CELL), o + Vector3(0, HEIGHT + 0.15, 0), Transform3D.IDENTITY, false)
	for i in 4:
		var n := cell + DIRS[i]
		if rooms.has(n) and i >= 2:
			continue # the neighbour builds the shared wall
		var x := Transform3D(Basis(Vector3.UP, -i * PI / 2), o)
		_wall(b, x, links[cell].has(n), paper)
	_furnish(b, theme, o)
	if theme != "bell" and theme != "winch":
		var light_colour := Color("ffd59a") if theme != "baths" and theme != "kitchen" else Color("b9ffe9")
		if rng.randf() < 0.65:
			_lamp(b, o, light_colour, 1.5, rng.randf() < 0.35)
	b.done(self)


## Wall on the +X side of the room frame `x`.
func _wall(b: Art.Batch, x: Transform3D, door: bool, paper: Material) -> void:
	var h := CELL / 2.0
	var wood := Art.wood()
	b.base = x
	var segments: Array[Vector2] = [Vector2(0, CELL)] # centre, length along Z
	if door:
		var seg := (CELL - DOOR_W) / 2.0
		segments = [Vector2(-(DOOR_W + seg) / 2.0, seg), Vector2((DOOR_W + seg) / 2.0, seg)]
		b.box(Vector3(WALL, HEIGHT - DOOR_H, DOOR_W), Vector3(h, (HEIGHT + DOOR_H) / 2.0, 0), paper)
		_solid(Vector3(WALL, HEIGHT - DOOR_H, DOOR_W), Vector3(h, (HEIGHT + DOOR_H) / 2.0, 0), x, false)
		for s: float in [-1.0, 1.0]:
			b.box(Vector3(0.44, DOOR_H, 0.16), Vector3(h, DOOR_H / 2.0, s * (DOOR_W / 2.0 + 0.02)), wood)
		b.box(Vector3(0.46, 0.18, DOOR_W + 0.5), Vector3(h, DOOR_H + 0.05, 0), wood)
		b.cyl(0.42, 0.42, 0.4, Vector3(h, DOOR_H + 0.14, 0), Art.brass(), Vector3(0, 0, PI / 2), 20)
	for s in segments:
		b.box(Vector3(WALL, HEIGHT, s.y), Vector3(h, HEIGHT / 2.0, s.x), paper)
		b.box(Vector3(WALL + 0.08, 0.95, s.y), Vector3(h, 0.475, s.x), wood)
		b.box(Vector3(WALL + 0.14, 0.05, s.y), Vector3(h, 0.97, s.x), Art.brass())
		b.box(Vector3(WALL + 0.12, 0.14, s.y), Vector3(h, HEIGHT - 0.07, s.x), Art.brass())
		_solid(Vector3(WALL + 0.08, HEIGHT, s.y), Vector3(h, HEIGHT / 2.0, s.x), x, false)
	b.base = Transform3D.IDENTITY


func _lamp(b: Art.Batch, o: Vector3, colour: Color, energy: float, flicker: bool) -> void:
	b.cyl(0.03, 0.03, 0.5, o + Vector3(0, HEIGHT - 0.25, 0), Art.brass())
	b.cyl(0.18, 0.42, 0.22, o + Vector3(0, HEIGHT - 0.58, 0), Art.brass())
	b.ball(0.2, o + Vector3(0, HEIGHT - 0.7, 0), Art.mat(colour, 0.4, 0.0, 2.5))
	var l := OmniLight3D.new()
	l.position = o + Vector3(0, HEIGHT - 1.0, 0)
	l.light_color = colour
	l.light_energy = energy
	l.omni_range = 7.5
	l.set_meta("energy", energy)
	add_child(l)
	if flicker:
		flickers.append(l)


func _furnish(b: Art.Batch, theme: String, o: Vector3) -> void:
	if theme == "bell":
		_bell(b, o)
		return
	if theme == "winch":
		_winch(b, o)
		return
	if theme == "hall":
		for i in 4: # solid corner blocks leave a cross of narrow corridors
			var x := Transform3D(Basis(Vector3.UP, i * PI / 2), o)
			b.base = x
			b.box(Vector3(3.1, HEIGHT, 3.1), Vector3(3.4, HEIGHT / 2, 3.4), Art.surface("paper", Color("1b4f5a"), Color("3f8080")))
			b.box(Vector3(3.2, 0.95, 3.2), Vector3(3.4, 0.475, 3.4), Art.wood())
			b.box(Vector3(3.26, 0.05, 3.26), Vector3(3.4, 0.97, 3.4), Art.brass())
			b.base = Transform3D.IDENTITY
			_solid(Vector3(3.2, HEIGHT, 3.2), Vector3(3.4, HEIGHT / 2, 3.4), x)
			if rng.randf() < 0.5:
				spots.append(x * Vector3(1.35, 0.1, 4.0))
		return
	var sets := {
		"suite": ["bed", "wardrobe", "table", "sofa"],
		"bar": ["counter", "table", "table", "crates"],
		"library": ["shelf", "shelf", "table", "sofa"],
		"kitchen": ["counter", "stove", "crates", "shelf"],
		"ballroom": ["pillar", "pillar", "pillar", "table"],
		"baths": ["tub", "tub", "wardrobe", "counter"],
	}
	var set_list: Array = sets[theme]
	var turn := rng.randi_range(0, 3)
	for i in 4:
		var x := Transform3D(Basis(Vector3.UP, (i + turn) * PI / 2), o) * Transform3D(Basis.IDENTITY, Vector3(3.6, 0, 3.6))
		b.base = x
		call("_f_" + str(set_list[i]), b, x)
		b.base = Transform3D.IDENTITY
	for i in 2: # and some things simply lie on the floor
		var a := rng.randf() * TAU
		spots.append(o + Vector3(cos(a), 0, sin(a)) * rng.randf_range(0.8, 1.7) + Vector3(0, 0.1, 0))


func _spot(x: Transform3D, p: Vector3) -> void:
	spots.append(x * p)


# Furniture lives in a 2.2 m square around its origin, backed into the +X/+Z corner.

func _f_table(b: Art.Batch, x: Transform3D) -> void:
	b.cyl(0.85, 0.85, 0.08, Vector3(0, 0.78, 0), Art.wood(), Vector3.ZERO, 24)
	b.cyl(0.08, 0.35, 0.74, Vector3(0, 0.37, 0), Art.brass())
	_solid(Vector3(1.4, 0.82, 1.4), Vector3(0, 0.41, 0), x)
	for s: float in [-1.0, 1.0]:
		b.cyl(0.26, 0.22, 0.42, Vector3(s * 0.8, 0.21, -s * 0.8), Art.mat(Color("a33f3a"), 0.9))
	_spot(x, Vector3(0, 0.88, 0))


func _f_bed(b: Art.Batch, x: Transform3D) -> void:
	b.box(Vector3(1.9, 0.35, 2.1), Vector3(0, 0.25, 0), Art.wood())
	b.box(Vector3(1.8, 0.22, 1.95), Vector3(0, 0.52, 0), Art.mat(Color("cfc6ad"), 0.95))
	b.box(Vector3(1.86, 0.1, 1.2), Vector3(0, 0.62, -0.4), Art.mat(Color("8d3a40"), 0.95))
	b.box(Vector3(1.9, 1.3, 0.12), Vector3(0, 0.65, 1.02), Art.wood())
	for s: float in [-1.0, 1.0]:
		b.box(Vector3(0.7, 0.16, 0.42), Vector3(s * 0.42, 0.7, 0.68), Art.mat(Color("e8e2cf"), 0.95))
	_solid(Vector3(1.9, 0.66, 2.1), Vector3(0, 0.33, 0), x)
	_solid(Vector3(1.9, 1.3, 0.12), Vector3(0, 0.65, 1.02), x)
	_spot(x, Vector3(0, 0.75, -0.4))


func _f_wardrobe(b: Art.Batch, x: Transform3D) -> void:
	b.box(Vector3(1.8, 2.3, 0.8), Vector3(0, 1.15, 0.65), Art.wood())
	for s: float in [-1.0, 1.0]:
		b.box(Vector3(0.8, 2.0, 0.04), Vector3(s * 0.43, 1.18, 0.24), Art.mat(Color("7a4a30"), 0.55))
		b.ball(0.045, Vector3(s * 0.1, 1.15, 0.2), Art.brass())
	_solid(Vector3(1.8, 2.3, 0.8), Vector3(0, 1.15, 0.65), x)
	_spot(x, Vector3(0, 0.1, -0.5))


func _f_sofa(b: Art.Batch, x: Transform3D) -> void:
	var c := Art.mat(Color("2f6a63"), 0.95)
	b.box(Vector3(2.0, 0.45, 0.95), Vector3(0, 0.28, 0.5), c)
	b.box(Vector3(2.0, 0.6, 0.25), Vector3(0, 0.75, 0.88), c)
	for s: float in [-1.0, 1.0]:
		b.cyl(0.17, 0.17, 0.95, Vector3(s * 0.95, 0.55, 0.5), c, Vector3(PI / 2, 0, 0))
	_solid(Vector3(2.1, 0.5, 0.95), Vector3(0, 0.25, 0.5), x)
	_solid(Vector3(2.1, 1.05, 0.25), Vector3(0, 0.52, 0.88), x)
	_spot(x, Vector3(0, 0.6, 0.4))


func _f_shelf(b: Art.Batch, x: Transform3D) -> void:
	b.box(Vector3(2.1, 2.6, 0.08), Vector3(0, 1.3, 1.0), Art.wood())
	for s: float in [-1.0, 1.0]:
		b.box(Vector3(0.08, 2.6, 0.5), Vector3(s * 1.03, 1.3, 0.75), Art.wood())
	var covers := [Color("8d3a40"), Color("2f6a63"), Color("b98a3f"), Color("33445c")]
	for r in 5:
		var y := 0.08 + r * 0.6
		b.box(Vector3(2.0, 0.06, 0.5), Vector3(0, y, 0.75), Art.wood())
		if r == 1 or r == 4:
			continue
		var px := -0.9
		while px < 0.85:
			var w := rng.randf_range(0.06, 0.16)
			var h := rng.randf_range(0.28, 0.46)
			if rng.randf() < 0.85:
				b.box(Vector3(w * 0.92, h, 0.3), Vector3(px + w / 2, y + 0.03 + h / 2, 0.8), Art.mat(covers[rng.randi_range(0, 3)], 0.9))
			px += w
	_solid(Vector3(2.1, 2.6, 0.55), Vector3(0, 1.3, 0.75), x)
	_spot(x, Vector3(0, 0.1, -0.4))


func _f_counter(b: Art.Batch, x: Transform3D) -> void:
	b.box(Vector3(2.1, 0.95, 0.7), Vector3(0, 0.475, 0.65), Art.mat(Color("234f50"), 0.6))
	b.box(Vector3(2.2, 0.08, 0.85), Vector3(0, 0.99, 0.65), Art.mat(Color("d8d2bd"), 0.2))
	for i in 5:
		b.box(Vector3(0.03, 0.8, 0.03), Vector3(-0.8 + i * 0.4, 0.48, 0.29), Art.brass())
	_solid(Vector3(2.2, 1.03, 0.85), Vector3(0, 0.515, 0.65), x)
	_spot(x, Vector3(-0.5, 1.1, 0.65))
	_spot(x, Vector3(0.55, 1.1, 0.65))


func _f_stove(b: Art.Batch, x: Transform3D) -> void:
	var iron := Art.mat(Color("30383a"), 0.5, 0.4)
	b.box(Vector3(1.5, 0.95, 0.8), Vector3(0, 0.475, 0.65), iron)
	b.cyl(0.14, 0.14, 3.0, Vector3(0.45, 2.4, 0.85), iron)
	for i in 2:
		b.cyl(0.2, 0.2, 0.04, Vector3(-0.45 + i * 0.5, 0.97, 0.55), Art.mat(Color("14191a"), 0.8))
		b.box(Vector3(0.55, 0.45, 0.03), Vector3(-0.36 + i * 0.72, 0.5, 0.24), Art.brass())
	_solid(Vector3(1.5, 0.98, 0.8), Vector3(0, 0.49, 0.65), x)
	_spot(x, Vector3(-0.3, 1.08, 0.6))


func _f_crates(b: Art.Batch, x: Transform3D) -> void:
	var c := Art.surface("plank", Color("8b6a42"), Color("4a3524"), 1.0)
	b.box(Vector3(1.0, 1.0, 1.0), Vector3(0.4, 0.5, 0.4), c)
	b.box(Vector3(0.8, 0.7, 0.8), Vector3(-0.6, 0.35, 0.5), c)
	_solid(Vector3(1.0, 1.0, 1.0), Vector3(0.4, 0.5, 0.4), x)
	_solid(Vector3(0.8, 0.7, 0.8), Vector3(-0.6, 0.35, 0.5), x)
	_spot(x, Vector3(0.4, 1.1, 0.4))


func _f_tub(b: Art.Batch, x: Transform3D) -> void:
	var c := Art.mat(Color("e4e6da"), 0.2)
	b.box(Vector3(1.9, 0.5, 0.95), Vector3(0, 0.4, 0.5), c)
	b.cyl(0.475, 0.475, 0.5, Vector3(-0.95, 0.4, 0.5), c)
	b.cyl(0.475, 0.475, 0.5, Vector3(0.95, 0.4, 0.5), c)
	b.box(Vector3(1.9, 0.02, 0.7), Vector3(0, 0.655, 0.5), Art.mat(Color("2a6f70"), 0.1))
	b.cyl(0.04, 0.04, 0.5, Vector3(0, 0.85, 0.95), Art.brass())
	_solid(Vector3(2.6, 0.66, 0.95), Vector3(0, 0.33, 0.5), x)
	_spot(x, Vector3(0, 0.1, -0.6))


func _f_pillar(b: Art.Batch, x: Transform3D) -> void:
	b.cyl(0.4, 0.4, HEIGHT, Vector3(0, HEIGHT / 2, 0), Art.mat(Color("cdbf9b"), 0.4), Vector3.ZERO, 12)
	for y: float in [0.15, HEIGHT - 0.3]:
		b.cyl(0.58, 0.58, 0.3, Vector3(0, y, 0), Art.brass(), Vector3.ZERO, 12)
	_solid(Vector3(0.9, HEIGHT, 0.9), Vector3(0, HEIGHT / 2, 0), x)
	if rng.randf() < 0.5:
		_spot(x, Vector3(0.3, 0.1, -1.0))


# --- Set pieces -----------------------------------------------------------

func _frame(b: Art.Batch, o: Vector3, m: Material) -> void:
	for i in 4:
		var p := o + Vector3(1.75 if i % 2 else -1.75, 0, 1.75 if i > 1 else -1.75)
		b.cyl(0.09, 0.12, 3.2, p + Vector3(0, 1.6, 0), m)
		_solid(Vector3(0.24, 3.2, 0.24), p + Vector3(0, 1.6, 0), Transform3D.IDENTITY, true)


func _bell(b: Art.Batch, o: Vector3) -> void:
	_frame(b, o, Art.brass())
	b.cyl(1.9, 1.9, 0.03, o + Vector3(0, 0.015, 0), Art.mat(Color("8b7440"), 0.5, 0.4), Vector3.ZERO, 28)
	b.cyl(0.5, 2.55, 0.8, o + Vector3(0, 3.5, 0), Art.brass(), Vector3.ZERO, 24)
	b.ring(2.35, 2.65, o + Vector3(0, 3.1, 0), Art.mat(Art.CORAL, 0.5))
	b.box(Vector3(0.3, 0.4, 0.3), o + Vector3(1.75, 1.2, 1.45), Art.mat(Art.CORAL, 0.5))
	b.cyl(0.03, 0.03, 0.4, o + Vector3(1.7, 1.5, 1.4), Art.brass(), Vector3(0.5, 0, 0))
	b.ball(0.07, o + Vector3(1.7, 1.68, 1.5), Art.mat(Art.FOAM, 0.4, 0.0, 1.0))
	var l := OmniLight3D.new()
	l.position = o + Vector3(0, 2.7, 0)
	l.light_color = Color("ffe0a8")
	l.light_energy = 2.0
	l.omni_range = 8.0
	add_child(l)
	_sign(o + Vector3(0, 2.65, 0), "DIVING BELL", Art.FOAM)


func _winch(b: Art.Batch, o: Vector3) -> void:
	var red := Art.mat(Art.CORAL, 0.5, 0.2)
	_frame(b, o, red)
	b.box(Vector3(3.3, 0.04, 3.3), o + Vector3(0, 0.02, 0), Art.surface("tile", Color("d9a441"), Color("20292b"), 1.6))
	for s: float in [-1.0, 1.0]:
		b.box(Vector3(3.7, 0.16, 0.16), o + Vector3(0, 3.2, s * 1.75), red)
		b.box(Vector3(0.16, 0.16, 3.7), o + Vector3(s * 1.75, 3.2, 0), red)
	b.box(Vector3(0.2, 0.2, 3.5), o + Vector3(0, 3.3, 0), red)
	b.cyl(0.32, 0.32, 0.7, o + Vector3(0, 3.35, 0), Art.brass(), Vector3(PI / 2, 0, 0))
	b.cyl(0.02, 0.02, 0.7, o + Vector3(0, 2.8, 0), Art.mat(Color("cccccc"), 0.4, 0.5))
	b.ring(0.1, 0.17, o + Vector3(0, 2.35, 0), Art.brass(), Vector3(PI / 2, 0, 0))
	b.box(Vector3(0.36, 0.5, 0.3), o + Vector3(1.75, 1.2, 1.45), Art.brass())
	b.cyl(0.09, 0.09, 0.08, o + Vector3(1.75, 1.25, 1.28), Art.mat(Art.CORAL, 0.4, 0.0, 1.5), Vector3(PI / 2, 0, 0))
	var marker := Node3D.new()
	marker.position = o
	add_child(marker)
	winches.append(marker)
	winch_labels.append(_sign(o + Vector3(0, 2.0, 0), "WINCH", Art.BRASS))
	var l := OmniLight3D.new()
	l.position = o + Vector3(0, 2.9, 0)
	l.light_color = Color("ff9c80")
	l.light_energy = 1.6
	l.omni_range = 7.5
	add_child(l)


func _sign(pos: Vector3, text: String, colour: Color) -> Label3D:
	var l := Label3D.new()
	l.text = text
	l.position = pos
	l.font = load("res://fonts/Limelight-Regular.ttf")
	l.font_size = 64
	l.pixel_size = 0.004
	l.modulate = colour
	l.outline_modulate = Art.INK
	l.billboard = BaseMaterial3D.BILLBOARD_FIXED_Y
	add_child(l)
	return l


func _build_water() -> void:
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode cull_disabled, depth_draw_never;
varying vec3 wp;
void vertex() { wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec2 p = wp.xz;
	float a = sin(p.x * 1.7 + TIME * 0.9 + sin(p.y * 1.3 + TIME * 0.6) * 1.4);
	float b = sin(p.y * 2.1 - TIME * 0.7 + sin(p.x * 1.1 - TIME * 0.5) * 1.6);
	float c = pow(max(0.0, 1.0 - abs(a + b) * 0.7), 6.0);
	ALBEDO = mix(vec3(0.02, 0.14, 0.15), vec3(0.35, 0.62, 0.56), c * 0.6);
	ROUGHNESS = 0.08;
	SPECULAR = 0.7;
	NORMAL = normalize((VIEW_MATRIX * vec4(a * 0.06, 1.0, b * 0.06, 0.0)).xyz);
	ALPHA = 0.42 + c * 0.2;
}
"""
	var m := ShaderMaterial.new()
	m.shader = sh
	var plane := PlaneMesh.new()
	plane.size = Vector2(nav.region.size) * NAV
	water = MeshInstance3D.new()
	water.mesh = plane
	water.material_override = m
	var mid := (Vector2(nav.region.position) + Vector2(nav.region.size) * 0.5) * NAV
	water.position = Vector3(mid.x, 0.04, mid.y)
	add_child(water)


func _process(_d: float) -> void:
	var t := Time.get_ticks_msec() * 0.001
	for i in flickers.size():
		var l := flickers[i]
		var k := sin(t * 11.0 + i * 5.0) + sin(t * 27.0 + i) + sin(t * 2.3 + i * 3.0) * 1.5
		l.light_energy = float(l.get_meta("energy")) * (0.12 if k > 1.7 else 1.0)
