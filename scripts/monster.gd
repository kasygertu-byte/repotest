class_name Monster
extends Node3D
## Hotel residents. The server thinks for them; other peers follow snapshots.

enum Kind {PORTER, WICK, PINCHER, GUEST}
enum State {ROAM, CHASE, SEARCH, STRIKE, STUN, CARRY}

const STATS := {
	# hp, roam speed, chase speed, damage, reach
	Kind.PORTER: [100, 1.5, 4.5, 35, 1.7],
	Kind.WICK: [70, 1.3, 3.7, 20, 1.6],
	Kind.PINCHER: [30, 2.2, 4.2, 0, 0.9],
	Kind.GUEST: [220, 5.0, 5.0, 45, 1.3],
}
const NAMES := ["The Porter", "The Wick", "A Pincher", "The Guest"]

var game: Game
var id := 0
var kind := Kind.PORTER
var state := State.ROAM
var hp := 100
var net_pos := Vector3.ZERO
var net_yaw := 0.0
var target: Player
var prey: Loot
var route := PackedVector3Array()
var goal := Vector3.ZERO
var timer := 0.0
var _think := 0.0
var _repath := 0.0
var _cooldown := 0.0
var _lost := 0.0
var _hit_grace := 0.0
var _moved := 0.0
var _stuck := 0.0
var _last := Vector3.ZERO
var body: Node3D
var limbs: Array[Node3D] = []
var glow: OmniLight3D
var _shove := Vector3.ZERO
var _label: Label3D


func setup(g: Game, new_id: int, k: Kind, pos: Vector3) -> void:
	game = g
	id = new_id
	kind = k
	hp = STATS[k][0]
	position = pos
	net_pos = pos
	goal = pos
	_last = pos
	body = Node3D.new()
	add_child(body)
	_build()


func stat(i: int) -> float:
	return STATS[kind][i]


func hear(pos: Vector3, radius: float) -> void:
	if kind != Kind.PORTER or state in [State.STRIKE, State.STUN] or position.distance_to(pos) > radius:
		return
	if state != State.CHASE:
		game.fx.rpc("alert", position + Vector3.UP, id)
	state = State.CHASE
	goal = pos
	timer = 6.0
	_repath = 0.0


func stun(seconds: float) -> void:
	_drop()
	state = State.STUN
	timer = seconds


func hurt(amount: int, from: Vector3) -> void:
	if _hit_grace > 0.0:
		return
	_hit_grace = 0.5
	hp -= amount
	game.fx.rpc("hit", position + Vector3.UP, id)
	game.net_popup.rpc(str(amount), chest())
	game.net_monster_hp.rpc(id, hp)
	if hp <= 0:
		_drop()
		game.kill_monster(self)
	elif amount >= 18 or kind == Kind.PINCHER:
		stun(1.6)
	elif kind != Kind.PINCHER:
		goal = from


func chest() -> Vector3:
	return position + Vector3(0, 0.4 if kind == Kind.PINCHER else 1.3, 0)


## Knockback. It never pushes a creature off the walkable floor.
func push(v: Vector3) -> void:
	_shove = Vector3(v.x, 0, v.z)


func _apply_push(delta: float) -> void:
	if _shove.length() < 0.2:
		return
	var next := position + _shove * delta
	_shove = _shove.move_toward(Vector3.ZERO, 14.0 * delta)
	if game.level.nav.is_point_solid(game.level.nav_id(next)):
		_shove = Vector3.ZERO
		return
	position = next
	route.clear()


func _drop() -> void:
	if prey and is_instance_valid(prey):
		prey.carrier = null
	prey = null


func _physics_process(delta: float) -> void:
	if not game.is_server():
		var k := 1.0 - exp(-12.0 * delta)
		position = net_pos if position.distance_to(net_pos) > 4.0 else position.lerp(net_pos, k)
		rotation.y = lerp_angle(rotation.y, net_yaw, k)
		return
	if game.phase != Game.Phase.PLAY:
		return
	_cooldown -= delta
	_hit_grace -= delta
	timer -= delta
	_think -= delta
	_repath -= delta
	_check_thrown()
	if hp <= 0:
		return
	_apply_push(delta)
	if game.debug.get("freeze", false):
		return
	if state == State.STUN:
		if timer <= 0.0:
			_calm()
		return
	if state == State.STRIKE:
		if timer <= 0.0:
			_land_strike()
		return
	match kind:
		Kind.PORTER: _porter(delta)
		Kind.WICK: _wick(delta)
		Kind.PINCHER: _pincher(delta)
		Kind.GUEST: _guest(delta)


func _calm() -> void:
	state = State.ROAM
	target = null
	route.clear()


## Any loose object hurts: thrown, swung on a tether, or rammed with the sled.
func _check_thrown() -> void:
	if _hit_grace > 0.0:
		return
	for l: Loot in game.loot.values():
		if l == prey or l.freeze:
			continue
		var d := l.global_position - position
		var girth := 0.4 + maxf(l.size.x, maxf(l.size.y, l.size.z)) * 0.5
		if absf(d.x) > girth or absf(d.z) > girth or d.y < -0.4 or d.y > 2.7 or Vector2(d.x, d.z).length() > girth:
			continue
		var v := l.linear_velocity
		var speed := v.length()
		var need := 4.0
		if l.is_sled:
			need = 3.0
		else:
			for p: Player in game.players.values():
				if p.grab_id == l.id: # swinging counts, just walking up to it does not
					speed = (v - p.motion).length()
					need = 2.4
		if speed < need:
			continue
		hurt(12 if l.is_sled else int(6.0 + speed * (1.5 + l.mass * 0.6)), l.global_position)
		push(v.normalized() * clampf(l.mass * speed * 0.12, 1.5, 6.0))
		if not l.is_sled:
			l.struck_creature(position, speed)
		return


# --- Movement -------------------------------------------------------------

func _go(to: Vector3, speed: float, delta: float) -> bool:
	if _repath <= 0.0 or route.is_empty():
		_repath = 0.45
		route = game.level.path(position, to)
		if route.size() > 1:
			route.remove_at(0)
	while not route.is_empty() and Vector2(route[0].x - position.x, route[0].z - position.z).length() < 0.2:
		route.remove_at(0)
	if route.is_empty():
		return true
	var d := route[0] - position
	d.y = 0
	var wade := 1.0 - 0.12 * clampf(game.tide / 1.2, 0.0, 1.0)
	position = position.move_toward(Vector3(route[0].x, 0, route[0].z), speed * wade * delta)
	rotation.y = lerp_angle(rotation.y, atan2(-d.x, -d.z), 1.0 - exp(-9.0 * delta))
	return false


func _roam(delta: float) -> void:
	if _go(goal, stat(1), delta):
		if timer <= 0.0:
			goal = game.random_floor_point(self)
			timer = randf_range(1.0, 3.5)
			_repath = 0.0


func _sees(p: Player) -> bool:
	var q := PhysicsRayQueryParameters3D.create(position + Vector3(0, 1.4, 0), p.eye() - Vector3(0, 0.2, 0), 1)
	return get_world_3d().direct_space_state.intersect_ray(q).is_empty()


func _nearest(range_m: float, need_sight := true, need_lamp := false) -> Player:
	var best: Player = null
	var best_d := range_m
	for p in game.living():
		if game.is_safe(p):
			continue
		var d := position.distance_to(p.global_position)
		if d < best_d and (not need_lamp or p.lamp_on or d < 2.6) and (not need_sight or _sees(p)):
			best = p
			best_d = d
	return best


func _start_strike(p: Player) -> void:
	target = p
	state = State.STRIKE
	timer = 0.45
	game.fx.rpc("growl", position + Vector3.UP, id)


func _land_strike() -> void:
	state = State.CHASE
	timer = 4.0
	_cooldown = 1.3
	if target and is_instance_valid(target) and not target.dead and not game.is_safe(target) \
			and position.distance_to(target.global_position) < stat(4) + 0.45 and _sees(target):
		var away := target.global_position - position
		away.y = 0.0
		game.hurt_player(target, int(stat(3)))
		if stat(3) >= 20:
			game.net_knock.rpc(target.peer, away.normalized() * 5.0 + Vector3.UP * 3.0)
	if kind == Kind.GUEST:
		_calm()


# --- Behaviour ------------------------------------------------------------

## Blind. Follows noise: running, dropped loot, thrown loot.
func _porter(delta: float) -> void:
	var close := _nearest(stat(4))
	if close and _cooldown <= 0.0 and (state == State.CHASE or not close.crouching):
		_start_strike(close)
		return
	if state == State.CHASE:
		if _go(goal, stat(2), delta) or timer <= 0.0:
			state = State.SEARCH
			timer = 3.5
	elif state == State.SEARCH:
		rotation.y += sin(timer * 3.0) * 1.8 * delta
		if timer <= 0.0:
			_calm()
	else:
		_roam(delta)


## Hunts lamplight. Turn the lamp off and slip away.
func _wick(delta: float) -> void:
	if _think <= 0.0:
		_think = 0.2
		var seen := _nearest(15.0, true, true)
		if seen:
			if state != State.CHASE:
				game.fx.rpc("alert", position + Vector3.UP, id)
			target = seen
			state = State.CHASE
			_lost = 0.0
			goal = seen.global_position
		elif state == State.CHASE:
			_lost += 0.2
			if _lost > 2.5:
				state = State.SEARCH
				timer = 2.0
	if state == State.CHASE:
		if target and position.distance_to(target.global_position) < stat(4) and _cooldown <= 0.0 and _lost == 0.0:
			_start_strike(target)
			return
		_go(goal, stat(2), delta)
	elif state == State.SEARCH:
		if timer <= 0.0:
			_calm()
	else:
		_roam(delta)


## Steals light valuables. Take the piece back or hit it.
func _pincher(delta: float) -> void:
	if state == State.CARRY:
		if prey == null or not is_instance_valid(prey) or prey.carrier != self:
			prey = null
			stun(1.2)
			return
		prey.sleeping = false
		var hold := global_transform * Vector3(0, 0.75, -0.35)
		prey.linear_velocity = ((hold - prey.global_position) * 12.0).limit_length(9.0)
		prey.angular_velocity *= 0.8
		if _go(goal, 3.0, delta):
			if timer <= 0.0:
				_drop()
				_calm()
				_cooldown = 14.0
		return
	if _think <= 0.0 and _cooldown <= 0.0:
		_think = 0.5
		prey = _pick_prey()
	if prey and is_instance_valid(prey) and not prey.is_held() and prey.carrier == null:
		state = State.CHASE
		var flat := prey.global_position - position
		flat.y = 0
		if flat.length() < 1.5:
			prey.carrier = self
			state = State.CARRY
			timer = 7.0
			goal = game.random_floor_point(self)
			_repath = 0.0
			game.fx.rpc("alert", position, id)
		elif _go(prey.global_position, stat(2), delta):
			prey = null
			_cooldown = 5.0
			_calm()
	else:
		prey = null
		_roam(delta)


func _pick_prey() -> Loot:
	var best: Loot = null
	var best_d := 13.0
	for l: Loot in game.loot.values():
		if l.is_sled or l.mass > 9.5 or l.value <= 0 or l.is_held() or l.carrier or game.in_bell(l.global_position):
			continue
		var d := position.distance_to(l.global_position)
		if d < best_d:
			best_d = d
			best = l
	return best


## Only moves while nobody is looking at it.
func _guest(delta: float) -> void:
	if _watched():
		route.clear()
		return
	if _think <= 0.0:
		_think = 0.3
		target = _nearest(26.0, false)
	if target and is_instance_valid(target) and not target.dead:
		if position.distance_to(target.global_position) < stat(4) and _cooldown <= 0.0 and _sees(target):
			_start_strike(target)
			return
		_go(target.global_position, stat(2) * 0.85, delta)
	else:
		_go(goal, 1.2, delta)


func _watched() -> bool:
	for p in game.living():
		var to := position + Vector3(0, 1.2, 0) - p.eye()
		if to.length() < 24.0 and p.look().dot(to.normalized()) > 0.62 and _sees(p):
			return true
	return false


# --- Looks ----------------------------------------------------------------

func _build() -> void:
	var b := Art.Batch.new()
	var brass := Art.brass()
	match kind:
		Kind.PORTER: # a tall uniform with a suitcase for a head
			var coat := Art.mat(Color("5e1f2a"), 0.9)
			b.cyl(0.24, 0.42, 1.2, Vector3(0, 1.3, 0), coat)
			for i in 4:
				for s: float in [-1.0, 1.0]:
					b.ball(0.04, Vector3(s * 0.1, 0.95 + i * 0.22, -0.36 + i * 0.045), brass)
			b.cyl(0.07, 0.07, 0.25, Vector3(0, 2.0, 0), Art.mat(Color("9db5a7")))
			b.box(Vector3(0.85, 0.3, 0.32), Vector3(0, 2.2, 0), Art.wood())
			b.box(Vector3(0.85, 0.26, 0.32), Vector3(0, 2.54, 0.07), Art.wood(), Vector3(0.4, 0, 0))
			b.box(Vector3(0.75, 0.1, 0.22), Vector3(0, 2.37, -0.02), Art.mat(Color("b3203a"), 0.4, 0.0, 0.6))
			for i in 7:
				b.cyl(0.0, 0.035, 0.12, Vector3(-0.3 + i * 0.1, 2.4, -0.15), Art.mat(Color("ece3c8")))
			b.done(body)
			for s: float in [-1.0, 1.0]:
				limbs.append(_limb(Vector3(s * 0.32, 1.8, 0), 1.25, 0.07, coat, Color("9db5a7")))
				limbs.append(_limb(Vector3(s * 0.17, 0.85, 0), 0.8, 0.09, Art.mat(Color("1c2b30")), Art.INK))
		Kind.WICK: # a melting candle-thing with a lure
			var wax := Art.mat(Color("a89c74"), 0.45)
			b.cyl(0.2, 0.55, 1.5, Vector3(0, 0.75, 0), wax)
			b.ball(0.28, Vector3(0, 1.6, 0), wax, Vector3(1, 1.25, 1))
			for i in 7:
				var a := i * TAU / 7
				b.ball(0.13, Vector3(cos(a) * 0.45, 0.2 + 0.1 * (i % 3), sin(a) * 0.45), wax, Vector3(1, 1.8, 1))
			for s: float in [-1.0, 1.0]:
				b.ball(0.07, Vector3(s * 0.11, 1.65, -0.24), Art.mat(Art.INK, 0.1))
			b.ball(0.1, Vector3(0, 1.42, -0.24), Art.mat(Art.INK, 0.1), Vector3(0.8, 1.7, 0.5))
			b.cyl(0.015, 0.025, 0.7, Vector3(0, 2.15, -0.2), Art.mat(Color("2a2320")), Vector3(-0.7, 0, 0))
			b.ball(0.1, Vector3(0, 2.4, -0.45), Art.mat(Color("ffb25e"), 0.3, 0.0, 4.0))
			b.done(body)
			for s: float in [-1.0, 1.0]:
				limbs.append(_limb(Vector3(s * 0.25, 1.3, 0), 0.9, 0.06, wax, Color("d9cfa8")))
			glow = OmniLight3D.new()
			glow.position = Vector3(0, 2.3, -0.5)
			glow.light_color = Color("ffb25e")
			glow.light_energy = 1.4
			glow.omni_range = 5.0
			body.add_child(glow)
		Kind.PINCHER: # a crab living in a hotel service bell
			var shell := Art.mat(Color("d8743f"), 0.45)
			b.ball(0.36, Vector3(0, 0.36, 0), brass, Vector3(1.15, 0.85, 1))
			b.cyl(0.42, 0.42, 0.05, Vector3(0, 0.22, 0), Art.mat(Art.INK))
			b.ball(0.06, Vector3(0, 0.7, 0), brass)
			for s: float in [-1.0, 1.0]:
				b.cyl(0.015, 0.015, 0.2, Vector3(s * 0.1, 0.35, -0.42), shell, Vector3(-0.5, 0, 0))
				b.ball(0.05, Vector3(s * 0.1, 0.45, -0.47), Art.mat(Color("f3f0dc"), 0.2, 0.0, 0.5))
			b.done(body)
			for s: float in [-1.0, 1.0]:
				var claw := Art.Batch.new()
				claw.ball(0.12, Vector3(0, 0, -0.35), shell, Vector3(0.8, 0.8, 1.4))
				claw.cyl(0.0, 0.06, 0.2, Vector3(s * -0.05, 0, -0.55), shell, Vector3(-PI / 2, 0, 0))
				claw.cyl(0.04, 0.04, 0.3, Vector3(0, 0, -0.12), shell, Vector3(PI / 2, 0, 0))
				var m := claw.done(body)
				m.position = Vector3(s * 0.34, 0.3, -0.1)
				limbs.append(m)
				for i in 3:
					limbs.append(_limb(Vector3(s * 0.36, 0.28, -0.15 + i * 0.2), 0.32, 0.03, shell, Color("d8743f")))
		Kind.GUEST: # a coral-crusted figure in evening dress
			var stone := Art.mat(Color("7f7d70"), 0.95)
			var growth := Art.mat(Color("c4506a"), 0.8)
			b.cyl(0.2, 0.5, 1.15, Vector3(0, 0.58, 0), stone)
			b.cyl(0.26, 0.18, 0.5, Vector3(0, 1.35, 0), stone)
			b.ball(0.17, Vector3(0, 1.8, 0), stone, Vector3(1, 1.25, 1))
			for i in 9:
				var a := i * 2.4
				b.cyl(0.01, 0.05, 0.3, Vector3(cos(a) * 0.14, 1.95 + 0.03 * (i % 3), sin(a) * 0.14 + 0.03), growth, Vector3(sin(a) * 0.7, 0, -cos(a) * 0.7))
				b.ball(0.07, Vector3(cos(a) * 0.32, 0.3 + i * 0.09, sin(a) * 0.3), growth)
			for s: float in [-1.0, 1.0]:
				b.cyl(0.06, 0.05, 0.75, Vector3(s * 0.26, 1.4, -0.3), stone, Vector3(-1.2, s * 0.25, 0))
				b.ball(0.035, Vector3(s * 0.06, 1.83, -0.15), Art.mat(Color("ff5a4a"), 0.3, 0.0, 3.0))
			b.done(body)


func _limb(pos: Vector3, length: float, r: float, m: Material, tip: Color) -> Node3D:
	var b := Art.Batch.new()
	b.cyl(r, r * 0.8, length, Vector3(0, -length / 2, 0), m)
	b.ball(r * 1.5, Vector3(0, -length, 0), Art.mat(tip, 0.7))
	var mi := b.done(body)
	mi.position = pos
	return mi


func _process(delta: float) -> void:
	if game.debug.get("labels", false):
		if _label == null:
			_label = Label3D.new()
			_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
			_label.no_depth_test = true
			_label.position.y = 2.9
			_label.pixel_size = 0.004
			add_child(_label)
		_label.text = "%s\n%s  %d hp" % [NAMES[kind], State.keys()[state].to_lower(), hp]
	elif _label:
		_label.queue_free()
		_label = null
	var step := position.distance_to(_last)
	_last = position
	_moved += step * 3.0
	var t := Time.get_ticks_msec() * 0.001
	if kind == Kind.GUEST:
		return
	body.position.y = absf(sin(_moved)) * 0.06
	body.rotation.z = sin(t * 30.0) * 0.12 if state == State.STUN else sin(_moved) * 0.05
	body.rotation.x = lerpf(body.rotation.x, -0.35 if state in [State.CHASE, State.STRIKE] and kind != Kind.PINCHER else 0.0, delta * 8.0)
	for i in limbs.size():
		var swing := sin(_moved + (PI if i % 2 else 0.0)) * 0.55
		if state == State.STRIKE and kind != Kind.PINCHER and limbs[i].position.y > 1.0:
			swing = 2.2
		elif state == State.CARRY and i % 4 == 0:
			swing = 0.9
		limbs[i].rotation.x = lerpf(limbs[i].rotation.x, swing, minf(1.0, delta * 14.0))
