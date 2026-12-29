class_name Weapon
extends Loot
## A held tool for fighting. It rides in the holder's hand instead of on the tether.
## `full_value` doubles as the number of uses left, so late joiners receive it for free.

enum Mode {MELEE, GUN, SPREAD, MINE}

const ARMS := {
	# name: [mode, damage, uses, cooldown s, range m, price, mass, size, shop text]
	"Boathook": [Mode.MELEE, 35, 25, 0.6, 2.6, 500, 3.0, Vector3(0.12, 0.12, 1.5), "Quick swing, 25 hits"],
	"Anchor maul": [Mode.MELEE, 85, 15, 1.3, 2.4, 1100, 9.0, Vector3(0.5, 0.14, 1.2), "Slow and brutal, 15 hits"],
	"Rivet pistol": [Mode.GUN, 45, 8, 0.45, 24.0, 900, 2.0, Vector3(0.1, 0.24, 0.45), "Accurate, 8 rivets"],
	"Brine scattergun": [Mode.SPREAD, 90, 5, 1.0, 9.0, 1300, 5.0, Vector3(0.14, 0.2, 1.0), "Strong up close, 5 shells"],
	"Depth mine": [Mode.MINE, 130, 1, 0.5, 4.5, 450, 4.0, Vector3(0.34, 0.34, 0.34), "Thrown, bursts after 2.5 s"],
}

var fuse := -1.0
var _held := false
var _swing := 1.0 # 0 to 1 through the attack animation
var _cooldown := 0.0


func setup(g: Game, new_id: int, new_kind: String, _value: int) -> void:
	game = g
	id = new_id
	kind = new_kind
	is_weapon = true
	fragility = 0.0
	mass = stat(6)
	size = stat(7)
	full_value = stat(2)
	var shape := BoxShape3D.new()
	shape.size = size
	var cs := CollisionShape3D.new()
	cs.shape = shape
	add_child(cs)
	var b := Art.Batch.new()
	_arm_model(b)
	b.done(self)
	_physics_setup()
	freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	process_priority = 1 # after the camera has moved


func stat(i: int) -> Variant:
	return ARMS[kind][i]


func holder() -> Player:
	for p: Player in game.players.values():
		if p.grab_id == id and not p.dead:
			return p
	return null


func _physics_process(delta: float) -> void:
	_cooldown -= delta
	if fuse > 0.0 and game.is_server():
		fuse -= delta
		if fuse <= 0.0:
			game.explode(self)
			return
	var h := holder()
	if h:
		if not _held:
			_held = true
			collision_layer = 0
			collision_mask = 0
			freeze = true
		_follow(h)
		net_pos = global_position
		net_rot = quaternion
		return
	if _held:
		_held = false
		collision_layer = 4
		collision_mask = 1 | 4
		freeze = not game.is_server()
		_grace = 0.3
	super(delta)


func _process(delta: float) -> void:
	_swing = minf(1.0, _swing + delta / minf(0.45, stat(3)))
	var h := holder()
	if h:
		_follow(h)


func _follow(h: Player) -> void:
	var k := sin(_swing * PI) if _swing < 1.0 else 0.0
	var pose: Transform3D
	if stat(0) == Mode.MELEE:
		# Rests raised, then chops down and across.
		pose = Transform3D(Basis.from_euler(Vector3(0.95 - k * 1.5, 0.15 + k * 0.5, 0)), Vector3(-k * 0.15, 0.05, -k * 0.35))
	else:
		pose = Transform3D(Basis.from_euler(Vector3(k * 0.3, 0, 0)), Vector3(0, 0, k * 0.12))
	global_transform = h.hand() * pose


func pull(_p: Player, _delta: float) -> void:
	pass # the hand carries it


## Server only.
func attack(p: Player, dir: Vector3) -> void:
	if _cooldown > 0.0 or fuse > 0.0:
		return
	_cooldown = stat(3)
	game.net_swing.rpc(id)
	match stat(0):
		Mode.MELEE:
			await get_tree().create_timer(0.14, false).timeout
			if is_inside_tree() and game.phase == Game.Phase.PLAY and is_instance_valid(p) and not p.dead:
				_melee(p)
		Mode.GUN:
			_shoot(p, dir, 1)
		Mode.SPREAD:
			_shoot(p, dir, 7)
		Mode.MINE:
			p.grab_id = -1
			fuse = 2.5
			global_position = p.eye() + dir * 0.6
			freeze = false
			linear_velocity = dir * 8.0 + Vector3.UP * 2.0


func _melee(p: Player) -> void:
	var struck := false
	for m: Monster in game.monsters.values():
		var to := m.chest() - p.eye()
		var flat := Vector3(to.x, 0, to.z)
		if flat.length() > float(stat(4)) or not m._sees(p):
			continue
		var facing := Vector3(-sin(p.yaw), 0, -cos(p.yaw))
		if flat.length() > 0.5 and facing.dot(flat.normalized()) < 0.55:
			continue
		m.hurt(stat(1), p.global_position)
		m.push(facing * (5.0 if stat(1) > 50 else 2.5))
		struck = true
	if struck:
		_spend()


func _shoot(p: Player, dir: Vector3, pellets: int) -> void:
	var tally := {}
	var from := p.eye()
	for i in pellets:
		var d := dir
		if pellets > 1:
			d = (dir + Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1)) * 0.09).normalized()
		var hit := game.ray_monster(from, d, stat(4))
		if hit.monster:
			tally[hit.monster] = tally.get(hit.monster, 0) + ceili(float(stat(1)) / pellets)
		game.net_shot.rpc(global_position, hit.point)
	for m: Monster in tally:
		m.hurt(tally[m], from)
		m.push(dir * (5.0 if pellets > 1 else 2.0))
	game.fx.rpc("shot", from, -1)
	game.make_noise(from, 24.0)
	_spend()


func _spend() -> void:
	if full_value <= 1:
		game.say.rpc("%s is spent." % kind)
		game.break_loot(self)
	else:
		game.net_charge.rpc(id, full_value - 1)


func _arm_model(b: Art.Batch) -> void:
	var brass := Art.brass()
	var iron := Art.mat(Color("3c474a"), 0.45, 0.5)
	var wood := Art.wood()
	var coral := Art.mat(Art.CORAL, 0.5)
	var along := Vector3(PI / 2, 0, 0)
	match kind:
		"Boathook":
			b.cyl(0.022, 0.026, 1.35, Vector3(0, 0, 0.05), wood, along)
			b.cyl(0.035, 0.035, 0.14, Vector3(0, 0, -0.6), brass, along)
			b.cyl(0.03, 0.0, 0.22, Vector3(0, 0, -0.76), iron, along)
			b.ring(0.05, 0.085, Vector3(0, -0.07, -0.63), iron, Vector3(0, 0, PI / 2))
			b.cyl(0.032, 0.032, 0.2, Vector3(0, 0, 0.55), coral, along)
		"Anchor maul":
			b.cyl(0.035, 0.035, 1.0, Vector3(0, 0, 0.05), iron, along)
			b.box(Vector3(0.5, 0.1, 0.12), Vector3(0, 0, -0.5), iron)
			for s: float in [-1.0, 1.0]:
				b.box(Vector3(0.1, 0.12, 0.24), Vector3(s * 0.23, 0, -0.41), iron, Vector3(0, s * 0.5, 0))
			b.ring(0.05, 0.09, Vector3(0, 0, 0.58), brass)
			b.cyl(0.045, 0.045, 0.24, Vector3(0, 0, 0.35), coral, along)
		"Rivet pistol":
			b.cyl(0.035, 0.035, 0.3, Vector3(0, 0.04, -0.08), brass, along)
			b.cyl(0.06, 0.06, 0.12, Vector3(0, 0.03, 0.08), iron, along)
			b.box(Vector3(0.05, 0.17, 0.07), Vector3(0, -0.07, 0.12), wood, Vector3(-0.3, 0, 0))
			b.cyl(0.03, 0.03, 0.12, Vector3(0, 0.12, 0.06), Art.mat(Color("2b8a86"), 0.3))
		"Brine scattergun":
			for s: float in [-1.0, 1.0]:
				b.cyl(0.032, 0.032, 0.6, Vector3(s * 0.035, 0.03, -0.2), iron, along)
			b.cyl(0.085, 0.05, 0.1, Vector3(0, 0.03, -0.48), brass, Vector3(-PI / 2, 0, 0))
			b.box(Vector3(0.09, 0.1, 0.2), Vector3(0, 0.0, 0.14), brass)
			b.box(Vector3(0.06, 0.12, 0.3), Vector3(0, -0.04, 0.36), wood, Vector3(0.2, 0, 0))
		"Depth mine":
			b.ball(0.15, Vector3.ZERO, iron)
			b.ring(0.13, 0.18, Vector3.ZERO, brass)
			for i in 6:
				var a := i * TAU / 6
				b.cyl(0.014, 0.024, 0.07, Vector3(cos(a), 0, sin(a)) * 0.18, coral, Vector3(sin(a) * PI / 2, 0, -cos(a) * PI / 2))
			b.ball(0.04, Vector3(0, 0.15, 0), Art.mat(Art.CORAL, 0.3, 0.0, 2.0))
