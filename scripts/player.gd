class_name Player
extends CharacterBody3D
## A diver. Its owner simulates movement; everyone else follows the owner's reports.

const WALK := 3.3
const SPRINT := 5.3
const CROUCH := 1.7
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
var tether: MeshInstance3D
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
	tether = MeshInstance3D.new()
	var c := CylinderMesh.new()
	c.top_radius = 0.006
	c.bottom_radius = 0.006
	c.height = 1.0
	c.radial_segments = 6
	tether.mesh = c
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
		tag.font = load("res://fonts/JosefinSans.ttf")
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
	model.visible = not d and not local
	if tag:
		tag.visible = not d
	_collider.set_deferred("disabled", d)


func shake(amount: float) -> void:
	_shake = maxf(_shake, amount)


func _physics_process(delta: float) -> void:
	_prev = global_position
	if local:
		if not dead and game.phase == Game.Phase.PLAY:
			_move(delta)
			_grab_logic()
		_send -= delta
		if _send <= 0.0 and game.online():
			_send = 0.05
			game.rx_player.rpc(global_position, yaw, pitch, int(lamp_on) | int(crouching) << 1 | int(sprinting) << 2,
				grab_id, grab_local, grab_dist)
	else:
		var k := 1.0 - exp(-16.0 * delta)
		global_position = net_pos if global_position.distance_to(net_pos) > 4.0 else global_position.lerp(net_pos, k)
	_eye_h = move_toward(_eye_h, 1.0 if crouching else 1.6, 4.0 * delta)
	speed_now = lerpf(speed_now, Vector2(global_position.x - _last.x, global_position.z - _last.z).length() / delta, 0.3)
	_last = global_position
	if not dead:
		_steps(delta)


func _move(delta: float) -> void:
	var can := game.controls_active()
	var wish := Input.get_vector("left", "right", "forward", "back") if can else Vector2.ZERO
	var keys := Input.get_vector("look_left", "look_right", "look_up", "look_down") if can else Vector2.ZERO
	turn(keys * 2.2 * delta)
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
	stamina = clampf(stamina, 0.0, top)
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
		if held == null or not Input.is_action_pressed("grab") or not game.controls_active():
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
			camera.global_transform = Transform3D(basis_now, head + basis_now * (bob + jolt))
	else:
		model.rotation.y = yaw
		model.scale.y = lerpf(0.7, 1.0, (_eye_h - 1.0) / 0.6)
		var swing := sin(_phase) * clampf(speed_now / 3.0, 0, 1) * 0.7
		legs[0].rotation.x = swing
		legs[1].rotation.x = -swing
	lamp.visible = lamp_on and not dead
	lamp.global_transform = Transform3D(basis_now, head + basis_now * Vector3(0.16, 0.14, -0.05))
	_draw_tether(head, basis_now)


func _draw_tether(head: Vector3, b: Basis) -> void:
	var held: Loot = game.loot.get(grab_id)
	tether.visible = held != null and not dead and not held.is_sled
	if not tether.visible:
		return
	var from := head + b * Vector3(0.24, -0.26, -0.35)
	var to := held.global_transform * grab_local
	var dir := to - from
	var length := maxf(dir.length(), 0.05)
	var y := dir / length
	var x := y.cross(Vector3.UP if absf(y.y) < 0.95 else Vector3.RIGHT).normalized()
	tether.global_transform = Transform3D(Basis(x, y * length, x.cross(y)), from + dir * 0.5)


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
