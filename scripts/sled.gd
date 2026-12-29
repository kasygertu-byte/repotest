class_name Sled
extends Loot
## A padded tray on runners. Whatever rides in it takes far less damage.

const TRAY := Vector3(1.3, 0.9, 1.9)


func setup_sled(g: Game) -> void:
	game = g
	id = 0
	is_sled = true
	kind = "Salvage sled"
	mass = 30.0
	fragility = 0.0
	size = Vector3(1.4, 0.7, 2.0)
	var b := Art.Batch.new()
	var teal := Art.mat(Color("2b8a86"), 0.5)
	for part: Array in [
		[Vector3(1.4, 0.1, 2.0), Vector3(0, -0.15, 0)],
		[Vector3(0.08, 0.5, 2.0), Vector3(0.66, 0.12, 0)],
		[Vector3(0.08, 0.5, 2.0), Vector3(-0.66, 0.12, 0)],
		[Vector3(1.4, 0.5, 0.08), Vector3(0, 0.12, 0.96)],
		[Vector3(1.4, 0.5, 0.08), Vector3(0, 0.12, -0.96)],
	]:
		b.box(part[0], part[1], teal)
		var shape := BoxShape3D.new()
		shape.size = part[0]
		var cs := CollisionShape3D.new()
		cs.shape = shape
		cs.position = part[1]
		add_child(cs)
	b.box(Vector3(1.2, 0.03, 1.8), Vector3(0, -0.09, 0), Art.mat(Art.CORAL, 0.95))
	for s: float in [-1.0, 1.0]:
		b.box(Vector3(0.08, 0.12, 2.3), Vector3(s * 0.5, -0.27, 0), Art.brass())
		b.cyl(0.03, 0.03, 0.75, Vector3(s * 0.55, 0.55, 1.12), Art.brass(), Vector3(0.35, 0, 0))
	b.cyl(0.04, 0.04, 1.15, Vector3(0, 0.9, 1.25), Art.brass(), Vector3(0, 0, PI / 2))
	b.done(self)
	var runner := BoxShape3D.new()
	runner.size = Vector3(1.1, 0.14, 1.9)
	var rs := CollisionShape3D.new()
	rs.shape = runner
	rs.position = Vector3(0, -0.26, 0)
	add_child(rs)
	_physics_setup()
	axis_lock_angular_x = true
	axis_lock_angular_z = true
	can_sleep = false


func holds(l: Loot) -> bool:
	var p := to_local(l.global_position)
	return absf(p.x) < TRAY.x * 0.5 and absf(p.z) < TRAY.z * 0.5 and p.y > -0.2 and p.y < 1.3


func contents_value() -> int:
	var sum := 0
	for l: Loot in game.loot.values():
		if l != self and holds(l):
			sum += l.value
	return sum


func _physics_process(delta: float) -> void:
	super(delta)
	if not game.is_server():
		return
	if not is_held():
		linear_velocity.x = move_toward(linear_velocity.x, 0.0, 10.0 * delta)
		linear_velocity.z = move_toward(linear_velocity.z, 0.0, 10.0 * delta)
		angular_velocity.y = move_toward(angular_velocity.y, 0.0, 8.0 * delta)
	for l: Loot in game.loot.values(): # cargo travels with the tray
		if l != self and not l.is_held() and holds(l):
			var spin := angular_velocity.cross(l.global_position - global_position)
			var v := linear_velocity + spin
			l.linear_velocity.x = lerpf(l.linear_velocity.x, v.x, 0.25)
			l.linear_velocity.z = lerpf(l.linear_velocity.z, v.z, 0.25)


func pull(p: Player, delta: float) -> void:
	var fwd := Vector3(-sin(p.yaw), 0, -cos(p.yaw))
	var target := p.global_position + fwd * 2.1
	var want := (target - global_position) * 7.0
	want.y = 0.0
	want = want.limit_length(5.5)
	linear_velocity.x = move_toward(linear_velocity.x, want.x, 30.0 * delta)
	linear_velocity.z = move_toward(linear_velocity.z, want.z, 30.0 * delta)
	# The handle is on the tray's +Z side, facing the diver.
	angular_velocity.y = clampf(angle_difference(rotation.y, p.yaw) * 6.0, -3.0, 3.0)


func throw(_dir: Vector3) -> void:
	pass
