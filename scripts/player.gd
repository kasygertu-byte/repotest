class_name Player
extends CharacterBody3D
## A diver. Its owner simulates movement; everyone else follows the owner's reports.

const WALK := 3.3
const SPRINT := 5.3
const CROUCH := 1.7
const LINE_PARTS := 18
const COLOURS := ["e5604d", "3f9c94", "d9a441", "8f79c9", "6fa84f", "d98bb0"]

var game: Game
var peer := 1
var local := false
var hp := 100
var dead := false
var yaw := 0.0
var pitch := 0.0
var lamp_on := true
var crouching := false
var sprinting := false
var stamina := 100.0
var grab_id := -1
var grab_local := Vector3.ZERO
var grab_dist := 2.0
var speed_now := 0.0
var net_pos := Vector3.ZERO
var spectate := 0

var camera: Camera3D
var lamp: SpotLight3D
var model: Node3D
var legs: Array[MeshInstance3D] = []
var tether: MultiMeshInstance3D
var tag: Label3D
var _shape: CapsuleShape3D
var _collider: CollisionShape3D
var _prev := Vector3.ZERO
var _last := Vector3.ZERO
var _stride := 0.0
var _phase := 0.0
var _send := 0.0
var _eye_h := 1.6
var _shake := 0.0
var _tired := false

const TUMBLE_COST := 20.0
var tumbling := false
var tumble_rot := Quaternion.IDENTITY
var motion := Vector3.ZERO # measured velocity, valid on every peer
var _ball: RigidBody3D
var _tumble_lock := 0.0


func setup(g: Game, id: int) -> void:
	game = g
	peer = id
	local = id == g.my_id()
	name = "Diver%d" % id
	collision_layer = 2
	collision_mask = 1 | 16
	_shape = CapsuleShape3D.new()
	_shape.radius = 0.32
	_shape.height = 1.7
	_collider = CollisionShape3D.new()
	_collider.shape = _shape
	_collider.position.y = 0.85
	add_child(_collider)
	_build_model()
	lamp = SpotLight3D.new()
	lamp.spot_range = 17.0
	lamp.spot_angle = 34.0
	lamp.spot_attenuation = 0.8
	lamp.light_energy = 4.2
	lamp.light_color = Color("fff0cf")
	lamp.shadow_enabled = local
	lamp.shadow_bias = 0.12
	lamp.shadow_normal_bias = 2.5
	add_child(lamp)
	lamp.top_level = true
	tether = MultiMeshInstance3D.new()
	var c := CylinderMesh.new()
	c.top_radius = 0.007
	c.bottom_radius = 0.007
	c.height = 1.0
	c.radial_segments = 6
	c.rings = 0
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = c
	mm.instance_count = LINE_PARTS
	tether.multimesh = mm
	tether.custom_aabb = AABB(Vector3.ONE * -500.0, Vector3.ONE * 1000.0)
	tether.material_override = Art.mat(Color("ffcf7a"), 0.5, 0.0, 0.8)
	tether.top_level = true
	tether.visible = false
	add_child(tether)
	if local:
		model.visible = false
		camera = Camera3D.new()
		camera.fov = 78.0
		camera.near = 0.06
		camera.far = 70.0
		add_child(camera)
		camera.top_level = true
		camera.make_current()
	else:
		tag = Label3D.new()
		tag.text = "Diver %d" % (g.players.size() + 1)
		tag.position.y = 2.15
		tag.pixel_size = 0.0025
		tag.font_size = 64
		tag.outline_size = 10
		tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		tag.font = g.hud.body_font
		add_child(tag)


func _build_model() -> void:
	model = Node3D.new()
	add_child(model)
	var suit := Art.mat(Color(COLOURS[game.players.size() % COLOURS.size()]), 0.85)
	var brass := Art.brass()
	var b := Art.Batch.new()
	b.ball(0.33, Vector3(0, 0.82, 0), suit, Vector3(1, 1.15, 0.85))
	b.ring(0.2, 0.34, Vector3(0, 1.17, 0), brass)
	b.ball(0.3, Vector3(0, 1.45, 0), brass)
	b.cyl(0.18, 0.18, 0.1, Vector3(0, 1.46, -0.27), Art.mat(Color("c9fff0"), 0.2, 0.0, 0.8), Vector3(PI / 2, 0, 0))
	for s: float in [-1.0, 1.0]:
		b.cyl(0.09, 0.09, 0.06, Vector3(s * 0.29, 1.46, 0), Art.mat(Art.INK, 0.2), Vector3(0, 0, PI / 2))
		b.cyl(0.09, 0.08, 0.5, Vector3(s * 0.38, 0.86, -0.08), suit, Vector3(0.35, 0, s * 0.3))
		b.ball(0.1, Vector3(s * 0.45, 0.62, -0.16), brass)
		b.cyl(0.11, 0.11, 0.55, Vector3(s * 0.12, 0.85, 0.32), brass)
	b.cyl(0.07, 0.07, 0.12, Vector3(0.18, 1.72, -0.12), brass, Vector3(PI / 2, 0, 0))
	b.done(model)
	for s: float in [-1.0, 1.0]:
		var leg := Art.Batch.new()
		leg.cyl(0.12, 0.13, 0.42, Vector3(0, -0.18, 0), suit)
		leg.box(Vector3(0.24, 0.12, 0.38), Vector3(0, -0.42, -0.05), brass)
		var m := leg.done(model)
		m.position = Vector3(s * 0.16, 0.5, 0)
		legs.append(m)


func eye() -> Vector3:
	return global_position + Vector3(0, _eye_h, 0)


func look() -> Vector3:
	return Basis.from_euler(Vector3(pitch, yaw, 0)) * Vector3.FORWARD


func place(pos: Vector3) -> void:
	_end_tumble()
	global_position = pos
	net_pos = pos
	_prev = pos
	_last = pos
	velocity = Vector3.ZERO


func turn(rel: Vector2) -> void:
	yaw = wrapf(yaw - rel.x, -PI, PI)
	pitch = clampf(pitch - rel.y, -1.5, 1.5)


func set_dead(d: bool) -> void:
	dead = d
	grab_id = -1
	_end_tumble()
	model.visible = not d and not local
	if tag:
		tag.visible = not d
	_collider.set_deferred("disabled", d)


## Where a weapon sits: lower right of the diver's view.
func hand() -> Transform3D:
	var view := camera.global_transform if local else Transform3D(Basis.from_euler(Vector3(pitch, yaw, 0)), eye())
	return view * Transform3D(Basis.IDENTITY, Vector3(0.34, -0.3, -0.62))


## Throws the diver into a physics roll. The owner simulates it, like all diver movement.
func start_tumble(impulse: Vector3, lock := 0.45) -> void:
	if not local or dead:
		return
	if tumbling:
		_ball.linear_velocity += impulse
		_tumble_lock = maxf(_tumble_lock, lock)
		return
	tumbling = true
	grab_id = -1
	_tumble_lock = lock
	_ball = RigidBody3D.new()
	_ball.mass = 60.0
	_ball.collision_layer = 0
	_ball.collision_mask = 1 | 16
	_ball.continuous_cd = true
	_ball.angular_damp = 0.6
	_ball.physics_material_override = PhysicsMaterial.new()
	_ball.physics_material_override.bounce = 0.4
	_ball.physics_material_override.friction = 0.6
	var shape := CapsuleShape3D.new()
	shape.radius = 0.3
	shape.height = 0.95
	var cs := CollisionShape3D.new()
	cs.shape = shape
	_ball.add_child(cs)
	add_child(_ball)
	_ball.top_level = true
	_ball.global_position = global_position + Vector3(0, 0.65, 0)
	_ball.linear_velocity = velocity + impulse
	_ball.angular_velocity = Vector3.UP.cross(_ball.linear_velocity).normalized() * 7.0 + Vector3(0, randf_range(-2, 2), 0)
	_collider.set_deferred("disabled", true)
	game.sfx.at("throw", global_position)


func _end_tumble() -> void:
	if not tumbling:
		return
	tumbling = false
	if _ball:
		_ball.queue_free()
		_ball = null
	_collider.set_deferred("disabled", dead)


func _tumble(delta: float) -> void:
	_tumble_lock -= delta
	velocity = _ball.linear_velocity
	tumble_rot = _ball.quaternion
	global_position = _ball.global_position - Vector3(0, 0.35, 0)
	stamina = minf(stamina + 10.0 * delta, game.max_stamina())
	if global_position.y < -3.0:
		place(Vector3(0, 0.2, 0))
		return
	if not game.controls_active():
		return
	var keys := Input.get_vector("look_left", "look_right", "look_up", "look_down")
	turn(keys * 2.2 * delta)
	var wish := Input.get_vector("left", "right", "forward", "back")
	_ball.apply_central_force(Basis(Vector3.UP, yaw) * Vector3(wish.x, 0, wish.y) * 220.0)
	if _tumble_lock <= 0.0 and (Input.is_action_just_pressed("tumble") or Input.is_action_just_pressed("jump")):
		_stand_up()


func _stand_up() -> void:
	var from := _ball.global_position
	var hit := get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 1.2, 1 | 16))
	var keep := _ball.linear_velocity * 0.4
	_end_tumble()
	global_position = hit.position + Vector3(0, 0.03, 0) if hit else from - Vector3(0, 0.3, 0)
	velocity = keep


func shake(amount: float) -> void:
	_shake = maxf(_shake, amount)


func _physics_process(delta: float) -> void:
	_prev = global_position
	if local:
		if not dead and game.phase == Game.Phase.PLAY:
			if tumbling:
				_tumble(delta)
			else:
				_move(delta)
				_grab_logic()
		_send -= delta
		if _send <= 0.0 and game.online():
			_send = 0.05
			game.rx_player.rpc(global_position, yaw, pitch, int(lamp_on) | int(crouching) << 1 | int(sprinting) << 2 | int(tumbling) << 3,
				grab_id, grab_local, grab_dist, tumble_rot)
	else:
		var k := 1.0 - exp(-16.0 * delta)
		global_position = net_pos if global_position.distance_to(net_pos) > 4.0 else global_position.lerp(net_pos, k)
	_eye_h = move_toward(_eye_h, 0.45 if tumbling else (1.0 if crouching else 1.6), 5.0 * delta)
	speed_now = lerpf(speed_now, Vector2(global_position.x - _last.x, global_position.z - _last.z).length() / delta, 0.3)
	motion = motion.lerp((global_position - _last) / delta, 0.4)
	_last = global_position
	if not dead and not tumbling:
		_steps(delta)


func _move(delta: float) -> void:
	var can := game.controls_active()
	var wish := Input.get_vector("left", "right", "forward", "back") if can else Vector2.ZERO
	var keys := Input.get_vector("look_left", "look_right", "look_up", "look_down") if can else Vector2.ZERO
	turn(keys * 2.2 * delta)
	if can and Input.is_action_just_pressed("tumble"):
		var flat := Basis(Vector3.UP, yaw) * Vector3.FORWARD
		var strong := stamina >= TUMBLE_COST
		stamina = maxf(0.0, stamina - TUMBLE_COST)
		start_tumble(flat * 5.0 + Vector3.UP * 2.8 if strong else flat + Vector3.UP)
		return
	if game.debug.get("fly", false):
		var up := Input.get_axis("crouch", "jump") if can else 0.0
		velocity = Basis.from_euler(Vector3(pitch, yaw, 0)) * Vector3(wish.x, 0, wish.y) * 9.0 + Vector3.UP * up * 6.0
		global_position += velocity * delta
		crouching = false
		return
	crouching = can and Input.is_action_pressed("crouch")
	_shape.height = 1.05 if crouching else 1.7
	_collider.position.y = _shape.height / 2.0
	var moving := wish.length() > 0.1
	sprinting = can and Input.is_action_pressed("sprint") and moving and not crouching and not _tired
	var top := game.max_stamina()
	if sprinting:
		stamina -= 19.0 * delta
		if stamina <= 0.0:
			_tired = true
	else:
		stamina += (20.0 if not moving else 13.0) * delta
	if stamina > top * 0.25:
		_tired = false
	stamina = top if game.debug.get("stamina", false) else clampf(stamina, 0.0, top)
	var speed := CROUCH if crouching else (SPRINT if sprinting else WALK)
	speed *= 1.0 + 0.07 * game.level_of("fins")
	var held: Loot = game.loot.get(grab_id)
	if held:
		speed *= clampf(1.1 - held.mass * 0.012, 0.6, 1.0)
	speed *= 1.0 - 0.35 * clampf((game.tide - global_position.y) / 1.2, 0.0, 1.0)
	var dir := Basis(Vector3.UP, yaw) * Vector3(wish.x, 0, wish.y)
	var target := dir * speed
	var grip := 28.0 if is_on_floor() else 8.0
	velocity.x = move_toward(velocity.x, target.x, grip * delta)
	velocity.z = move_toward(velocity.z, target.z, grip * delta)
	if is_on_floor():
		if can and Input.is_action_just_pressed("jump") and stamina > 8.0:
			velocity.y = 4.3
			stamina -= 8.0
	else:
		velocity.y -= 12.0 * delta
	move_and_slide()
	if global_position.y < -3.0:
		place(Vector3(0, 0.2, 0))


func aim() -> Dictionary:
	var from := eye()
	var q := PhysicsRayQueryParameters3D.create(from, from + look() * game.reach(), 1 | 4)
	return get_world_3d().direct_space_state.intersect_ray(q)


func _grab_logic() -> void:
	var held: Loot = game.loot.get(grab_id)
	if grab_id >= 0:
		if held is Weapon: # stays in hand; a second click drops it
			if game.controls_active() and Input.is_action_just_pressed("grab"):
				grab_id = -1
				return
		elif held == null or not Input.is_action_pressed("grab") or not game.controls_active():
			grab_id = -1
		elif held.global_position.distance_to(eye()) > game.reach() + 2.2:
			grab_id = -1 # the line snaps
			game.sfx.ui("click")
	elif game.controls_active() and Input.is_action_just_pressed("grab"):
		var hit := aim()
		if hit and hit.collider is Loot:
			held = hit.collider
			grab_id = held.id
			grab_local = held.to_local(hit.position)
			grab_dist = clampf(eye().distance_to(hit.position), 1.3, game.reach())
			game.sfx.at("grab", hit.position)
	if grab_id >= 0 and Input.is_action_just_pressed("throw"):
		var id := grab_id
		if held is Weapon:
			if game.controls_active():
				game.to_server(game.req_attack, [id, look()])
				if held.stat(0) == Weapon.Mode.MINE:
					grab_id = -1
			return
		grab_id = -1
		game.to_server(game.req_throw, [id, look()])


func scroll(step: float) -> void:
	if grab_id >= 0:
		grab_dist = clampf(grab_dist + step, 1.3, game.reach())


func _steps(delta: float) -> void:
	if speed_now < 0.5:
		return
	_stride += speed_now * delta
	_phase += speed_now * delta * 3.2
	if _stride > 1.9:
		_stride = 0.0
		var wet := game.tide > 0.12
		var vol := -20.0 if crouching else (-4.0 if sprinting else -11.0)
		game.sfx.at("splash" if wet else "step", global_position, vol - (5.0 if wet else 0.0))
		if game.is_server() and not crouching:
			game.make_noise(global_position, 12.0 if sprinting else 5.0)


func _process(delta: float) -> void:
	_shake = move_toward(_shake, 0.0, delta * 1.6)
	var pos := _prev.lerp(global_position, Engine.get_physics_interpolation_fraction())
	var head := pos + Vector3(0, _eye_h, 0)
	var basis_now := Basis.from_euler(Vector3(pitch, yaw, 0))
	if local:
		if dead:
			_spectate()
		else:
			var bob := Vector3(cos(_phase) * 0.018, absf(sin(_phase)) * 0.035, 0) * clampf(speed_now / 3.0, 0, 1)
			var jolt := Vector3(randf_range(-1, 1), randf_range(-1, 1), 0) * _shake * 0.05
			if tumbling and _ball: # lean the view with the body, without spinning it
				var bb := _ball.global_basis
				basis_now = basis_now * Basis.from_euler(Vector3(bb.z.y * 0.25, 0, bb.x.y * 0.5))
			camera.global_transform = Transform3D(basis_now, head + basis_now * (bob + jolt))
	else:
		if tumbling:
			model.transform = Transform3D(Basis(tumble_rot), Vector3(0, 0.35, 0)) * Transform3D(Basis.IDENTITY, Vector3(0, -0.85, 0))
		else:
			model.transform = Transform3D(Basis(Vector3.UP, yaw), Vector3.ZERO)
			model.scale.y = clampf(lerpf(0.7, 1.0, (_eye_h - 1.0) / 0.6), 0.5, 1.0)
		var swing := sin(_phase) * clampf(speed_now / 3.0, 0, 1) * 0.7
		legs[0].rotation.x = swing
		legs[1].rotation.x = -swing
	lamp.visible = lamp_on and not dead
	lamp.global_transform = Transform3D(basis_now, head + basis_now * Vector3(0.16, 0.14, -0.05))
	_draw_tether(head, basis_now)


## The line leaves the hand along the diver's aim and bends over to the object.
## Height difference and weight both raise the arch.
func _draw_tether(head: Vector3, b: Basis) -> void:
	var held: Loot = game.loot.get(grab_id)
	tether.visible = held != null and not dead and not held.is_sled and not held.is_weapon
	if not tether.visible:
		return
	var from := head + b * Vector3(0.24, -0.26, -0.35)
	var to := held.global_transform * grab_local
	var bend := tether_bend(from, to, head + b * Vector3.FORWARD * grab_dist, held.mass)
	var last := from
	for i in LINE_PARTS:
		var t := (i + 1.0) / LINE_PARTS
		var next := from.lerp(bend, t).lerp(bend.lerp(to, t), t)
		var dir := next - last
		var length := maxf(dir.length(), 0.001)
		var y := dir / length
		var x := y.cross(Vector3.UP if absf(y.y) < 0.95 else Vector3.RIGHT).normalized()
		tether.multimesh.set_instance_transform(i, Transform3D(Basis(x, y * length * 1.05, x.cross(y)), (last + next) * 0.5))
		last = next


func tether_bend(from: Vector3, to: Vector3, aim_point: Vector3, weight: float) -> Vector3:
	var mid := (from + to) * 0.5
	var sag := aim_point - to # how far the object trails behind the aim
	var arch := 0.15 + 0.35 * absf(to.y - from.y) + 0.5 * minf(1.0, weight * 9.8 / game.strength())
	var out := mid + sag.limit_length(1.5) * 0.6 + Vector3.UP * arch
	out.y = minf(out.y, Level.HEIGHT - 0.2)
	return out


func _spectate() -> void:
	var alive := game.living()
	if alive.is_empty():
		return
	var who: Player = alive[posmod(spectate, alive.size())]
	var b := Basis.from_euler(Vector3(clampf(pitch, -1.0, 0.4), yaw, 0))
	var from := who.eye()
	var to := from + b * Vector3(0, 0.3, 2.4)
	var hit := get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, 1))
	if hit:
		to = hit.position + (from - to).normalized() * 0.2
	camera.global_transform = Transform3D(b, to)
