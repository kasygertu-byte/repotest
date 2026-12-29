extends TestHarness

var p: Player
var a: Vector3 # an empty arena: the winch room
var side: Vector3


func spawn(k: Monster.Kind, pos: Vector3) -> Monster:
	clear_monsters()
	var id := game._next_id
	game._new_monster(k, pos)
	return game.monsters[id]


func run() -> void:
	game.play_solo()
	clear_loot()
	p = game.me()
	a = game.level.winches[0].position

	var m := spawn(Monster.Kind.PORTER, a + Vector3(-1, 0, 0))
	p.place(a + Vector3(3.5, 0.1, 0))
	p.lamp_on = true
	await ticks(60)
	check(m.state == Monster.State.ROAM, "the Porter ignores a silent, lit diver")
	game.make_noise(p.global_position, 12.0)
	check(m.state == Monster.State.CHASE, "the Porter hears noise")
	await ticks(200)
	check(p.hp < 100, "and hits the diver (hp %d)" % p.hp)

	p.hp = 100
	p.lamp_on = false
	p.place(a + Vector3(3.8, 0.1, 0))
	m = spawn(Monster.Kind.WICK, a + Vector3(-1.2, 0, 0))
	m.goal = m.position
	m.timer = 9.0
	await ticks(60)
	check(m.state == Monster.State.ROAM, "the Wick misses a dark diver")
	p.lamp_on = true
	await ticks(20)
	check(m.state == Monster.State.CHASE, "the Wick hunts a lit lamp")
	await ticks(180)
	check(p.hp < 100, "and hits the diver (hp %d)" % p.hp)
	p.lamp_on = false
	p.place(Vector3(0, 0.1, 0))
	await ticks(300)
	check(m.state != Monster.State.CHASE, "and loses a dark diver")

	p.hp = 100
	m = spawn(Monster.Kind.PINCHER, a + Vector3(-1.2, 0, 0))
	var tin := add_loot("Pearl tin", a + Vector3(1.0, 0.3, 0))
	await ticks(150)
	check(tin.carrier == m, "the Pincher steals a tin")
	await ticks(60)
	check(tin.global_position.distance_to(m.position) < 1.8, "and carries it (%.2f m)" % tin.global_position.distance_to(m.position))
	var full := tin.value
	m.stun(1.0)
	check(tin.carrier == null and full == tin.full_value, "a stun makes it let go, tin undamaged")
	clear_loot()

	m = spawn(Monster.Kind.GUEST, a + Vector3(-1.0, 0, 0))
	p.place(a + Vector3(3.8, 0.1, 0))
	face(p, m.position + Vector3(0, 1.2, 0))
	await ticks(3)
	var at := m.position
	await ticks(60)
	check(m.position.is_equal_approx(at), "the Guest stands still while watched")
	p.yaw += PI
	await ticks(110)
	check(p.hp < 100, "and strikes when unwatched (hp %d)" % p.hp)

	m = spawn(Monster.Kind.PORTER, p.global_position + Vector3(-1.4, 0, 0))
	game.flares = 1
	game.req_flare()
	check(m.state == Monster.State.STUN and game.flares == 0, "a flare stuns and is used up")
	for i in 12:
		if not game.monsters.has(m.id):
			break
		m._hit_grace = 0.0
		m.hurt(25, p.global_position)
	var pearls := game.loot.values().filter(func(l: Loot) -> bool: return l.kind == "Black pearl")
	check(game.monsters.is_empty() and pearls.size() == 1 and game._respawns.size() == 1, "a dead creature leaves a pearl and will return")

	m = spawn(Monster.Kind.PORTER, a + Vector3(-1.0, 0, 0))
	var brick := add_loot("Cash register", a + Vector3(1.5, 1.2, 0))
	brick.linear_velocity = Vector3(-7, 1.5, 0)
	await ticks(40)
	check(m.hp < 100, "thrown loot hurts (hp %d)" % m.hp)

	# Soak: all creatures together on a deep floor must stay inside the building
	game.depth = 7
	game.start_floor([1])
	game.me().place(Vector3(0, 0.1, 0))
	Engine.time_scale = 4.0
	Engine.physics_ticks_per_second = 240
	Engine.max_physics_steps_per_frame = 32
	var outside := 0
	for i in 60 * 40:
		await physics_frame
		if i % 20 == 0:
			for b: Monster in game.monsters.values():
				if not b.position.is_finite() or not game.level.rooms.has(Level.cell_of(b.position)):
					outside += 1
	check(game.monsters.size() > 5 and outside == 0, "%d creatures stay inside for 40 s" % game.monsters.size())
	var lost := 0
	for l: Loot in game.loot.values():
		if not game.level.rooms.has(Level.cell_of(l.global_position)) or l.global_position.y < -0.5:
			lost += 1
	check(lost == 0, "no loot leaves the building")
