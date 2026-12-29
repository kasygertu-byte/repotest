class_name Loot
extends RigidBody3D
## A valuable. The server simulates it; other peers only follow snapshots.

const KINDS := {
	# name: [value, mass kg, fragility, size]
	"Pearl tin": [260, 1.0, 0.4, Vector3(0.3, 0.22, 0.3)],
	"Soda siphon": [180, 1.5, 1.0, Vector3(0.22, 0.46, 0.22)],
	"Storm barometer": [340, 2.5, 0.9, Vector3(0.36, 0.5, 0.2)],
	"Bottled schooner": [520, 2.0, 1.5, Vector3(0.62, 0.3, 0.28)],
	"Tide vase": [610, 4.0, 1.6, Vector3(0.4, 0.75, 0.4)],
	"Wireless set": [430, 6.0, 0.7, Vector3(0.6, 0.5, 0.35)],
	"Cash register": [560, 11.0, 0.4, Vector3(0.55, 0.5, 0.5)],
	"Stuffed marlin": [720, 9.0, 0.8, Vector3(1.5, 0.45, 0.3)],
	"Conch phonograph": [840, 8.0, 1.2, Vector3(0.55, 0.85, 0.55)],
	"Lobby aquarium": [1150, 18.0, 1.7, Vector3(0.95, 0.65, 0.5)],
	"Lobby clock": [1300, 26.0, 0.8, Vector3(0.55, 1.75, 0.45)],
	"Bronze walrus": [1650, 40.0, 0.15, Vector3(1.0, 0.8, 0.65)],
	# Not placed by the level generator:
	"Black pearl": [900, 1.5, 0.3, Vector3(0.34, 0.34, 0.34)],
	"Diver helmet": [0, 5.0, 0.0, Vector3(0.5, 0.5, 0.5)],
	# Worthless clutter, there to be swung and thrown:
	"Bar stool": [0, 5.0, 0.0, Vector3(0.42, 0.75, 0.42)],
	"Fire bucket": [0, 3.0, 0.0, Vector3(0.36, 0.36, 0.36)],
	"Broken oar": [0, 3.5, 0.0, Vector3(0.22, 0.1, 1.5)],
}
const CLUTTER := ["Bar stool", "Fire bucket", "Broken oar"]
const IMPACT := 2.6 # m/s of sudden velocity change a valuable shrugs off

var game: Game
var id := 0
var kind := ""
var value := 0
var full_value := 0
var fragility := 1.0
var size := Vector3.ONE
var owner_peer := 0 # diver helmets remember whose they are
var is_sled := false
var is_weapon := false
var carrier: Monster
var net_pos := Vector3.ZERO
var net_rot := Quaternion.IDENTITY
var _prev_v := Vector3.ZERO
var _grace := 2.0


func setup(g: Game, new_id: int, new_kind: String, new_value: int) -> void:
	game = g
	id = new_id
	kind = new_kind
	value = new_value
	full_value = new_value
	var d: Array = KINDS[kind]
	mass = d[1]
	fragility = d[2]
	size = d[3]
	var shape := BoxShape3D.new()
	shape.size = size
	var cs := CollisionShape3D.new()
	cs.shape = shape
	add_child(cs)
	var b := Art.Batch.new()
	_model(b)
	b.done(self)
	_physics_setup()


func _physics_setup() -> void:
	collision_layer = 4 | (16 if mass > 15.0 else 0)
	collision_mask = 1 | 4
	contact_monitor = true
	max_contacts_reported = 4
	continuous_cd = mass < 5.0
	physics_material_override = PhysicsMaterial.new()
	physics_material_override.friction = 0.4
	physics_material_override.bounce = 0.05
	angular_damp = 1.0
	if not game.is_server():
		freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		freeze = true


func is_held() -> bool:
	for p: Player in game.players.values():
		if p.grab_id == id and not p.dead:
			return true
	return false


func _physics_process(delta: float) -> void:
	if not game.is_server():
		var k := 1.0 - exp(-14.0 * delta)
		global_position = net_pos if global_position.distance_to(net_pos) > 4.0 else global_position.lerp(net_pos, k)
		quaternion = quaternion.slerp(net_rot, k).normalized()
		return
	var held := is_held()
	if mass > 15.0: # heavy things block divers until somebody takes hold of them
		set_collision_layer_value(5, not held)
	angular_damp = 5.0 if held else 1.0
	# The tide floats heavy loot: up to 65% of the weight.
	var depth := clampf((game.tide - (global_position.y - size.y * 0.5)) / size.y, 0.0, 1.0)
	linear_damp = depth * 1.2
	if depth > 0.0 and not sleeping:
		apply_central_force(Vector3.UP * mass * 9.8 * 0.65 * depth)
	if global_position.y < -3.0: # safety net: never lose loot under the floor
		global_position = Vector3(Level.center(Level.cell_of(global_position))) + Vector3(0, 1.0, 0)
		linear_velocity = Vector3.ZERO
		_grace = 1.0
	_check_impact(delta)


func _check_impact(delta: float) -> void:
	var dv := (linear_velocity - _prev_v).length()
	_prev_v = linear_velocity
	_grace -= delta
	if _grace > 0.0 or dv < IMPACT or get_contact_count() == 0 or is_sled:
		return
	var on_sled := game.sled != null and game.sled.holds(self)
	game.make_noise(global_position, clampf(dv * (0.5 + mass * 0.08), 2.0, 16.0))
	if fragility == 0.0 or carrier != null:
		return
	var loss := (dv - IMPACT) * fragility * 0.09 * (0.3 if on_sled else 1.0)
	damage(maxi(1, int(full_value * loss)))


func damage(amount: int) -> void:
	_grace = 0.12
	value -= amount
	if value < full_value * 0.12:
		game.break_loot(self)
	else:
		game.set_loot_value(self, amount)


## One diver pulling. Several divers add up, which is how the heavy pieces move.
func pull(p: Player, delta: float) -> void:
	sleeping = false
	carrier = null
	var point := global_transform * p.grab_local
	var offset := point - global_position
	var target := p.eye() + p.look() * p.grab_dist
	var accel := (target - point) * 55.0 - linear_velocity * 11.0 + Vector3.UP * 9.8
	var f := accel.limit_length(60.0) * mass
	apply_force(f.limit_length(game.strength()), offset * 0.3)
	_grace = maxf(_grace, delta)


## Called when this object strikes a creature. It rebounds, and valuables chip.
func struck_creature(from: Vector3, speed: float) -> void:
	var away := global_position - from
	away.y = 0.2
	linear_velocity = away.normalized() * minf(speed, 5.0) * 0.45
	_grace = 0.1
	if fragility > 0.0:
		damage(maxi(1, int(full_value * fragility * speed * 0.008)))


func throw(dir: Vector3) -> void:
	apply_central_impulse(dir * minf(mass * 9.0, 55.0 + 12.0 * game.level_of("reel")))
	_grace = 0.15


func _model(b: Art.Batch) -> void:
	var brass := Art.brass()
	var wood := Art.wood()
	var glass := Art.mat(Color(0.6, 0.9, 0.85, 0.35), 0.05)
	var cream := Art.mat(Color("ece3c8"), 0.5)
	var coral := Art.mat(Art.CORAL, 0.5)
	var teal := Art.mat(Color("2b8a86"), 0.3)
	match kind:
		"Pearl tin":
			b.cyl(0.15, 0.15, 0.16, Vector3(0, -0.03, 0), teal)
			b.cyl(0.155, 0.155, 0.05, Vector3(0, 0.05, 0), brass)
			b.ball(0.045, Vector3(0, 0.08, 0), cream)
		"Soda siphon":
			b.cyl(0.1, 0.11, 0.3, Vector3(0, -0.08, 0), teal)
			b.cyl(0.04, 0.09, 0.08, Vector3(0, 0.11, 0), brass)
			b.box(Vector3(0.05, 0.05, 0.18), Vector3(0, 0.18, 0.03), brass)
		"Storm barometer":
			b.box(Vector3(0.34, 0.12, 0.2), Vector3(0, -0.19, 0), wood)
			b.cyl(0.18, 0.18, 0.12, Vector3(0, 0.05, 0), brass, Vector3(PI / 2, 0, 0), 20)
			b.cyl(0.15, 0.15, 0.13, Vector3(0, 0.05, 0), cream, Vector3(PI / 2, 0, 0), 20)
			b.box(Vector3(0.02, 0.13, 0.01), Vector3(0.03, 0.08, 0.07), coral, Vector3(0, 0, -0.6))
		"Bottled schooner":
			b.box(Vector3(0.4, 0.04, 0.24), Vector3(0, -0.13, 0), wood)
			b.box(Vector3(0.26, 0.05, 0.07), Vector3(-0.03, -0.03, 0), coral)
			for i in 2:
				b.box(Vector3(0.09, 0.12, 0.01), Vector3(-0.09 + i * 0.12, 0.05, 0), cream)
			b.cyl(0.13, 0.13, 0.42, Vector3(-0.05, 0.01, 0), glass, Vector3(0, 0, PI / 2))
			b.cyl(0.04, 0.04, 0.14, Vector3(0.23, 0.01, 0), wood, Vector3(0, 0, PI / 2))
		"Tide vase":
			b.cyl(0.19, 0.11, 0.4, Vector3(0, -0.16, 0), teal)
			b.cyl(0.08, 0.19, 0.18, Vector3(0, 0.13, 0), teal)
			b.cyl(0.15, 0.08, 0.14, Vector3(0, 0.29, 0), cream)
			b.ring(0.17, 0.21, Vector3(0, 0.04, 0), brass)
		"Wireless set":
			b.box(Vector3(0.58, 0.48, 0.32), Vector3.ZERO, wood)
			b.cyl(0.14, 0.14, 0.02, Vector3(-0.1, 0.04, 0.165), cream, Vector3(PI / 2, 0, 0))
			for i in 3:
				b.cyl(0.03, 0.03, 0.04, Vector3(0.18, 0.12 - i * 0.12, 0.17), brass, Vector3(PI / 2, 0, 0))
		"Cash register":
			b.box(Vector3(0.54, 0.2, 0.5), Vector3(0, -0.15, 0), brass)
			b.box(Vector3(0.5, 0.28, 0.24), Vector3(0, 0.08, -0.1), brass)
			b.box(Vector3(0.4, 0.09, 0.02), Vector3(0, 0.16, 0.03), cream)
			for i in 8:
				b.cyl(0.025, 0.025, 0.05, Vector3(-0.16 + (i % 4) * 0.105, -0.02, 0.1 + (i >> 2) * 0.1), coral)
		"Stuffed marlin":
			b.ball(0.18, Vector3(0, 0, 0), Art.mat(Color("2d5d86"), 0.3), Vector3(2.7, 1, 0.7))
			b.cyl(0.0, 0.05, 0.4, Vector3(0.6, 0.02, 0), cream, Vector3(0, 0, -PI / 2))
			b.box(Vector3(0.5, 0.2, 0.02), Vector3(0, 0.17, 0), teal, Vector3(0, 0, 0.12))
			b.box(Vector3(0.12, 0.42, 0.03), Vector3(-0.56, 0, 0), teal, Vector3(0, 0, 0.25))
			b.ball(0.025, Vector3(0.36, 0.05, 0.09), cream)
		"Conch phonograph":
			b.box(Vector3(0.5, 0.24, 0.5), Vector3(0, -0.3, 0), wood)
			b.cyl(0.21, 0.21, 0.03, Vector3(0, -0.165, 0), Art.mat(Art.INK, 0.3))
			for i in 4:
				b.cyl(0.24 - i * 0.055, 0.17 - i * 0.045, 0.14, Vector3(0.05 - i * 0.03, 0.31 - i * 0.12, 0.05 - i * 0.03), Art.mat(Color("e99a86"), 0.4), Vector3(0.35, 0, -0.2))
		"Lobby aquarium":
			b.box(Vector3(0.95, 0.08, 0.5), Vector3(0, -0.28, 0), brass)
			b.box(Vector3(0.9, 0.08, 0.45), Vector3(0, -0.2, 0), Art.mat(Color("d6c08a"), 0.9))
			for i in 3:
				b.ball(0.05, Vector3(-0.25 + i * 0.25, -0.02 + 0.07 * i, 0), coral, Vector3(1.6, 1, 0.5))
			b.box(Vector3(0.92, 0.5, 0.47), Vector3(0, 0.02, 0), Art.mat(Color(0.3, 0.75, 0.75, 0.4), 0.05))
			b.box(Vector3(0.95, 0.05, 0.5), Vector3(0, 0.3, 0), brass)
		"Lobby clock":
			b.box(Vector3(0.55, 0.25, 0.45), Vector3(0, -0.75, 0), wood)
			b.box(Vector3(0.4, 1.0, 0.34), Vector3(0, -0.15, 0), wood)
			b.box(Vector3(0.24, 0.75, 0.02), Vector3(0, -0.15, 0.175), Art.mat(Art.INK, 0.2))
			b.cyl(0.08, 0.08, 0.02, Vector3(0.03, -0.35, 0.19), brass, Vector3(PI / 2, 0, 0))
			b.box(Vector3(0.52, 0.48, 0.42), Vector3(0, 0.58, 0), wood)
			b.cyl(0.19, 0.19, 0.02, Vector3(0, 0.58, 0.215), cream, Vector3(PI / 2, 0, 0), 20)
			b.box(Vector3(0.02, 0.15, 0.01), Vector3(0, 0.64, 0.23), Art.mat(Art.INK))
			b.box(Vector3(0.11, 0.02, 0.01), Vector3(0.05, 0.58, 0.23), Art.mat(Art.INK))
		"Bronze walrus":
			var br := Art.mat(Color("8a5a34"), 0.35, 0.6)
			b.box(Vector3(1.0, 0.1, 0.62), Vector3(0, -0.35, 0), Art.mat(Color("2a3436"), 0.3))
			b.ball(0.29, Vector3(-0.08, -0.06, 0), br, Vector3(1.4, 0.95, 0.95))
			b.ball(0.2, Vector3(0.27, 0.16, 0), br)
			b.ball(0.1, Vector3(0.43, 0.1, 0), br, Vector3(0.8, 0.8, 1.5))
			for s: float in [-1.0, 1.0]:
				b.cyl(0.03, 0.01, 0.24, Vector3(0.45, -0.06, s * 0.08), cream)
				b.box(Vector3(0.3, 0.05, 0.16), Vector3(0.12, -0.27, s * 0.24), br, Vector3(0, s * 0.5, 0))
		"Black pearl":
			b.ball(0.16, Vector3.ZERO, Art.mat(Color("3a2b55"), 0.08, 0.6, 0.25))
			b.ring(0.15, 0.2, Vector3.ZERO, brass)
		"Bar stool":
			b.cyl(0.2, 0.2, 0.08, Vector3(0, 0.33, 0), Art.mat(Color("a33f3a"), 0.9))
			for i in 4:
				var a := i * TAU / 4 + 0.78
				b.cyl(0.02, 0.025, 0.68, Vector3(cos(a) * 0.14, -0.03, sin(a) * 0.14), wood)
			b.ring(0.13, 0.165, Vector3(0, -0.15, 0), brass)
		"Fire bucket":
			b.cyl(0.18, 0.13, 0.32, Vector3.ZERO, Art.mat(Color("b8322c"), 0.5))
			b.cyl(0.165, 0.165, 0.02, Vector3(0, 0.155, 0), Art.mat(Color("c9ae74"), 0.95))
			b.ring(0.165, 0.19, Vector3(0, 0.16, 0), brass)
		"Broken oar":
			b.cyl(0.03, 0.03, 1.0, Vector3(0, 0, 0.22), wood, Vector3(PI / 2, 0, 0))
			b.box(Vector3(0.2, 0.03, 0.5), Vector3(0, 0, -0.5), teal)
		"Diver helmet":
			b.ball(0.24, Vector3.ZERO, brass)
			b.cyl(0.13, 0.13, 0.08, Vector3(0, 0.02, 0.21), Art.mat(Art.CORAL, 0.3, 0.0, 1.5), Vector3(PI / 2, 0, 0))
			b.ring(0.18, 0.26, Vector3(0, -0.2, 0), brass)
