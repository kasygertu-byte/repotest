extends TestHarness

var p: Player
var a: Vector3


func spawn(k: Monster.Kind, pos: Vector3) -> Monster:
	clear_monsters()
	var id := game._next_id
	game._new_monster(k, pos)
	var m: Monster = game.monsters[id]
	m.timer = 99.0
	return m


func tap(action: String) -> void:
	Input.action_press(action)
	await ticks(2)
	Input.action_release(action)
	await ticks(1)


func arm(kind: String) -> Weapon:
	clear_loot()
	p.grab_id = -1
	p.place(a + Vector3(0, 0.1, 1.2))
	p.yaw = 0.0
	p.pitch = -0.1
	var w: Weapon = game.loot[game._new_loot(kind, 0, p.eye() + Vector3(0, -0.2, -1.2))]
	await ticks(2)
	face(p, w.global_position)
	await tap("grab")
	p.pitch = -0.1
	p.yaw = 0.0
	return w


func run() -> void:
	game.play_solo()
	clear_loot()
	p = game.me()
	a = game.level.winches[0].position
	game.set_debug("freeze", true)

	# Tumble
	clear_monsters()
	p.place(Level.center(Level.cell_of(a)) + Vector3(0, 0.1, 3.0))
	p.yaw = 0.0
	var from := p.global_position
	await tap("tumble")
	check(p.tumbling and p._ball != null and p.stamina < 85.0, "Q starts a tumble and costs stamina")
	await ticks(35)
	check(p.global_position.distance_to(from) > 1.2, "it carries the diver forward (%.1f m)" % p.global_position.distance_to(from))
	check(p.tumble_rot.angle_to(Quaternion.IDENTITY) > 0.2, "and the body rolls")
	await ticks(60)
	await tap("tumble")
	await ticks(20)
	check(not p.tumbling and p.is_on_floor() and p.global_position.y < 0.3, "Q again stands up on the floor (y %.2f)" % p.global_position.y)
	p.place(a + Vector3(0, 0.1, 1.6))
	p.stamina = 100.0
	p.yaw = 0.0
	var m := spawn(Monster.Kind.PORTER, a + Vector3(0, 0, -0.2))
	await tap("tumble")
	await ticks(40)
	check(m.hp < 100 and m.state == Monster.State.STUN, "tumbling into a creature hurts and stuns it (hp %d)" % m.hp)
	p.place(a + Vector3(0, 0.1, 0))
	game.net_knock(1, Vector3(4, 3, 0))
	check(p.tumbling, "a heavy blow forces a tumble")
	p.place(a)
	for i in 12: # rolling into walls and corners must never leave the building
		p.start_tumble(Vector3(12, 4, 0).rotated(Vector3.UP, i * 0.6))
		await ticks(30)
		p._stand_up()
		await ticks(4)
	check(game.level.rooms.has(Level.cell_of(p.global_position)) and p.global_position.y > -0.2, "hard tumbles stay inside")

	# Arched tether
	var from_hand := Vector3(0, 1.4, 0)
	var flat := p.tether_bend(from_hand, Vector3(0, 1.4, -2), Vector3(0, 1.4, -2), 1.0)
	var low := p.tether_bend(from_hand, Vector3(0, 0.2, -2), Vector3(0, 1.4, -2), 1.0)
	var heavy := p.tether_bend(from_hand, Vector3(0, 1.4, -2), Vector3(0, 1.4, -2), 20.0)
	check(flat.y > 1.4, "the line arches")
	check(low.y - 0.8 > flat.y - 1.4 + 0.3, "a height difference arches it more")
	check(heavy.y > flat.y + 0.2, "a heavier object arches it more")

	# Weapons, through real input
	var hook := await arm("Boathook")
	check(p.grab_id == hook.id, "a click picks the boathook up")
	await ticks(10)
	check(p.grab_id == hook.id and hook.global_position.distance_to(p.eye()) < 1.2, "it stays in hand after release")
	m = spawn(Monster.Kind.PORTER, a + Vector3(0, 0, -0.6))
	await tap("throw")
	await ticks(25)
	check(m.hp == 65 and hook.full_value == 24, "a swing hits for 35 and wears the hook (hp %d, uses %d)" % [m.hp, hook.full_value])
	p.yaw = PI
	await ticks(40)
	await tap("throw")
	await ticks(25)
	check(m.hp == 65, "a swing the other way misses")
	hook.full_value = 1
	var hook_id := hook.id
	p.yaw = 0.0
	await ticks(20)
	await tap("throw")
	await ticks(25)
	check(not game.loot.has(hook_id) and p.grab_id == -1, "the last use breaks it")

	for test: Array in [["Anchor maul", 80, 100], ["Rivet pistol", 45, 45], ["Brine scattergun", 40, 100]]:
		var w := await arm(test[0])
		m = spawn(Monster.Kind.PORTER, a + Vector3(0, 0, -0.5))
		var uses := w.full_value
		await tap("throw")
		await ticks(25)
		var dealt := 100 - m.hp
		check(dealt >= test[1] and dealt <= test[2] and w.full_value == uses - 1, "%s deals %d" % [test[0], dealt])
	var gun := await arm("Rivet pistol")
	var wall := game.ray_monster(p.eye(), Vector3.RIGHT, 24.0)
	check(wall.point.x < p.eye().x + 24.0, "shots stop at walls")
	await tap("grab")
	await ticks(40)
	check(p.grab_id == -1 and gun.global_position.y < 0.5 and gun.global_position.y > 0.0, "a second click drops the pistol to the floor")

	var mine := await arm("Depth mine")
	m = spawn(Monster.Kind.PORTER, a + Vector3(0, 0, -1.0))
	p.pitch = -0.5
	await tap("throw")
	check(p.grab_id == -1 and mine.fuse > 0.0, "the mine leaves the hand armed")
	var victim := m.id
	p.place(a + Vector3(3.8, 0.1, 3.8))
	await ticks(170)
	check(not is_instance_valid(mine) and (not game.monsters.has(victim) or m.hp < 100), "and its blast reaches the creature")

	# Belt
	var maul := await arm("Anchor maul")
	maul.full_value = 9
	game.req_slot(0)
	await ticks(2)
	check(game.belts[1][0] == ["Anchor maul", 9] and p.grab_id == -1, "slot 1 stows the maul")
	game.req_slot(0)
	await ticks(3)
	var drawn := game.loot.get(p.grab_id) as Weapon
	check(drawn != null and drawn.full_value == 9 and game.belts[1][0].is_empty(), "slot 1 draws it with the same wear")

	# Hitting with ordinary objects swung on the tether
	clear_loot()
	p.place(a + Vector3(0, 0.1, 1.4))
	p.yaw = 1.1
	p.pitch = 0.0
	var stool := add_loot("Bar stool", p.eye() + p.look() * 1.8)
	p.grab_local = Vector3.ZERO
	p.grab_dist = 1.8
	Input.action_press("grab")
	p.grab_id = stool.id
	await ticks(50)
	m = spawn(Monster.Kind.PORTER, a + Vector3(0, 0, -0.35))
	await ticks(20)
	check(m.hp == 100, "holding a stool near a creature does nothing")
	for i in 16:
		p.turn(Vector2(0.14, 0))
		await physics_frame
	await ticks(10)
	Input.action_release("grab")
	check(m.hp < 100, "swinging the stool into it hurts (hp %d)" % m.hp)
	clear_loot()
	var vase := add_loot("Tide vase", a + Vector3(1.6, 1.2, -0.35))
	m = spawn(Monster.Kind.PORTER, a + Vector3(0, 0, -0.35))
	vase.linear_velocity = Vector3(-7, 1, 0)
	await ticks(20)
	check(m.hp < 100 and (not is_instance_valid(vase) or vase.value < vase.full_value), "a valuable hurts it too, and chips")
	m = spawn(Monster.Kind.PORTER, a + Vector3(0, 0, -0.35))
	game.sled.global_position = a + Vector3(1.9, 0.4, -0.35)
	game.sled.linear_velocity = Vector3(-7, 0, 0)
	await ticks(20)
	check(m.hp < 100, "so does the sled (hp %d)" % m.hp)

	# Debug panel: press every button once
	game.set_debug("freeze", false)
	var key := InputEventAction.new()
	key.action = "debug"
	key.pressed = true
	game.hud._input(key)
	check(game.hud.debug_open() and not game.controls_active(), "B opens the panel and frees the controls")
	var panel := game.hud.debug_panel
	for c: Node in panel.find_children("*", "CheckBox", true, false):
		(c as CheckBox).button_pressed = true
	check(game.debug.size() >= 7, "all 7 switches work")
	var hp := p.hp
	game.hurt_player(p, 50)
	check(p.hp == hp, "god mode blocks damage")
	var t := game.clock
	await ticks(20)
	check(game.clock == t, "the tide can be held")
	var pressed := 0
	for b: Node in panel.find_children("*", "Button", true, false):
		if not b is CheckBox and not b is OptionButton:
			(b as Button).pressed.emit()
			pressed += 1
			await ticks(2)
	check(pressed == 17 and game.phase == Game.Phase.PLAY, "all %d buttons run" % pressed)
	check(game.depth == 2 and game.money == 1000 and game.flares == 6, "and change the run")
	var pick: OptionButton = panel.find_children("*", "OptionButton", true, false)[1]
	for i in pick.item_count:
		pick.select(i)
		(pick.get_parent().get_child(1) as Button).pressed.emit()
	game.hud._input(key)
	check(not game.hud.debug_open(), "B closes it")
	p = game.me()
	game.set_debug("fly", true)
	Input.action_press("jump")
	await ticks(90)
	Input.action_release("jump")
	check(p.global_position.y > 4.5, "flying passes through the ceiling")
	game.to_menu()
	check(game.debug.get("god", false) == false and Engine.time_scale == 1.0, "leaving resets the switches")

	# Shop sells weapons, and they carry over
	game.play_solo()
	game.net_shop(0)
	game.armory = []
	game.money = 1000
	game.req_buy("Rivet pistol")
	check(game.money == 100 and game.armory.size() == 1, "the shop sells weapons")
	game.req_buy("Anchor maul")
	check(game.money == 100, "but not on credit")
	game.belts[1] = [["Boathook", 7], [], []]
	game.req_next()
	await ticks(60)
	var near := game.loot.values().filter(func(l: Loot) -> bool: return l.kind == "Rivet pistol" and l.global_position.distance_to(Vector3(-3.9, 0, -3.6)) < 1.5)
	check(near.size() == 1 and game.belts[1][0] == ["Boathook", 7], "the purchase waits by the bell and the belt is kept")
