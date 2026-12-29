extends TestHarness

func run() -> void:
	game.play_solo()
	var p := game.me()
	check(game.phase == Game.Phase.PLAY and p != null, "solo run starts")
	var worth := game.loot.values().filter(func(l: Loot) -> bool: return l.value > 0 and not l.is_weapon)
	check(worth.size() == 13 and game.monsters.size() == 2, "floor 1 has 13 valuables and 2 creatures")
	check(game.loot.values().filter(func(l: Loot) -> bool: return l.is_weapon).size() == 2, "and 2 weapons")
	await ticks(240)
	var intact := 0
	var sunk := 0
	for l: Loot in game.loot.values():
		intact += int(l.is_weapon or l.value == l.full_value)
		sunk += int(l.global_position.y < 0.0)
	check(intact == game.loot.size() and sunk == 0, "loot settles undamaged (%d of %d)" % [intact, game.loot.size()])
	clear_monsters()
	clear_loot()

	# Walking and walls
	p.place(Vector3(0, 0.1, 0))
	Input.action_press("forward")
	await ticks(60)
	check(p.global_position.z < -2.4, "walks forward (%.2f)" % p.global_position.z)
	p.place(Vector3(3.0, 0.1, 3.0))
	p.yaw = -PI / 2
	await ticks(120)
	check(p.global_position.x < 4.7, "a wall stops the diver (%.2f)" % p.global_position.x)
	Input.action_release("forward")

	# Real grab through input, raycast and tether
	p.place(Vector3(0, 0.1, 0))
	var vase := add_loot("Tide vase", Vector3(0, 0.45, -1.8))
	await ticks(30)
	face(p, vase.global_position)
	Input.action_press("grab")
	await ticks(3)
	check(p.grab_id == vase.id, "left button tethers the vase")
	p.pitch = 0.1
	await ticks(90)
	check(vase.global_position.y > 1.2 and vase.value == vase.full_value, "vase lifts undamaged (y %.2f)" % vase.global_position.y)
	p.pitch = 0.9
	await ticks(60)
	Input.action_release("grab")
	await ticks(90)
	check(vase == null or not is_instance_valid(vase) or vase.value < vase.full_value, "dropping it from height costs value")
	clear_loot()

	# Weight
	var walrus := add_loot("Bronze walrus", Vector3(0, 0.5, -2.0))
	await ticks(40)
	face(p, walrus.global_position)
	Input.action_press("grab")
	await ticks(3)
	p.pitch = 0.3
	await ticks(90)
	check(walrus.global_position.y < 0.9, "one diver cannot lift the walrus (y %.2f)" % walrus.global_position.y)
	var start := walrus.global_position
	p.pitch = -0.35
	Input.action_press("back")
	await ticks(150)
	check(walrus.global_position.distance_to(start) > 0.8, "but can drag it (%.2f m)" % walrus.global_position.distance_to(start))
	Input.action_release("back")
	Input.action_release("grab")
	await ticks(5)
	clear_loot()
	var walrus2 := add_loot("Bronze walrus", Vector3(0, 0.5, -2.0))
	await ticks(40)
	p.place(Vector3(0, 0.1, 0))
	p.grab_local = Vector3.ZERO
	var helper := Player.new()
	helper.setup(game, 99)
	game.players[99] = helper
	game.add_child(helper)
	helper.place(Vector3(0, 0.1, -4.0))
	helper.yaw = PI
	for d: Player in [p, helper]:
		d.pitch = 0.0
		d.grab_dist = 2.0
	p.yaw = 0.0
	Input.action_press("grab")
	for i in 100:
		p.grab_id = walrus2.id
		helper.grab_id = walrus2.id
		await physics_frame
	check(walrus2.global_position.y > 0.9, "two divers can lift it (y %.2f)" % walrus2.global_position.y)
	Input.action_release("grab")
	game.net_player_out(99)
	clear_loot()

	# Tide buoyancy
	var clock_loot := add_loot("Lobby clock", Vector3(0, 0.95, -2.0))
	await ticks(60)
	game.clock = 480.0
	p.grab_local = Vector3.ZERO
	p.yaw = 0.0
	p.pitch = 0.0
	p.grab_dist = 2.0
	Input.action_press("grab")
	for i in 100:
		p.grab_id = clock_loot.id
		await physics_frame
	check(clock_loot.global_position.y > 1.1, "at high tide one diver lifts the clock (y %.2f)" % clock_loot.global_position.y)
	Input.action_release("grab")
	game.clock = 0.0
	await ticks(5)
	clear_loot()

	# Sled: load it and pull it a room away with real movement
	var cell: Vector2i = game.level.links[Vector2i.ZERO][0]
	var dir := Vector3(cell.x, 0, cell.y)
	p.place(Vector3(0, 0.1, 0) - dir * 2.6)
	p.yaw = atan2(-dir.x, -dir.z)
	p.pitch = -0.4
	game.sled.global_position = Vector3(0, 0.45, 0)
	game.sled.rotation.y = p.yaw
	var cargo: Array[Loot] = []
	for k: String in ["Tide vase", "Soda siphon", "Pearl tin"]:
		cargo.append(add_loot(k, game.sled.to_global(Vector3(0.0, 0.4, -0.55 + cargo.size() * 0.55))))
	await ticks(60)
	var before := game.sled.contents_value()
	check(before == 610 + 180 + 260, "sled counts its cargo ($%d)" % before)
	p.grab_local = Vector3.ZERO
	Input.action_press("grab")
	Input.action_press("forward")
	p.grab_id = 0
	for i in 170:
		await physics_frame
	Input.action_release("forward")
	await ticks(40)
	Input.action_release("grab")
	check(game.sled.global_position.dot(dir) > 6.0, "sled goes through the doorway (%.1f m)" % game.sled.global_position.dot(dir))
	check(game.sled.contents_value() >= before * 0.8, "cargo rides along ($%d of $%d)" % [game.sled.contents_value(), before])

	# Throw
	clear_loot()
	p.place(Vector3(0, 0.1, 2.0))
	p.yaw = 0.0
	p.pitch = 0.0
	var tin := add_loot("Pearl tin", Vector3(0, 1.6, 0.4))
	p.grab_local = Vector3.ZERO
	p.grab_dist = 1.6
	p.grab_id = tin.id
	Input.action_press("grab")
	await ticks(10)
	Input.action_press("throw")
	await ticks(4)
	Input.action_release("throw")
	Input.action_release("grab")
	check(tin.linear_velocity.length() > 4.0 and p.grab_id == -1, "right button throws (%.1f m/s)" % tin.linear_velocity.length())
	clear_loot()

	# Winch, bell, shop
	var w := game.level.winches[0].position
	p.place(Vector3.ZERO)
	game.req_use()
	check(game.phase == Game.Phase.PLAY, "bell refuses to leave before the quota")
	p.place(w + Vector3(0.8, 0.1, 0.8))
	var small := add_loot("Pearl tin", w + Vector3(0, 0.3, 0))
	small.value = 10
	await ticks(10)
	game.req_use()
	check(game.loot.has(small.id) and game.quota > 0, "winch refuses a short load")
	for i in 5:
		add_loot("Bronze walrus", w + Vector3(-1.1 + (i % 2) * 1.2, 0.5 + (i >> 1) * 0.9, -0.9 + (i % 2) * 0.8))
	await ticks(5)
	var on_pad := game.pad_value()
	game.req_use()
	check(game.delivered == on_pad and game.quota_met(), "winch hauls $%d and the quota is met" % on_pad)
	game.req_use()
	check(game.phase == Game.Phase.PLAY, "cannot leave from outside the bell")
	p.place(Vector3(0, 0.1, 0))
	game.req_use()
	check(game.phase == Game.Phase.SHOP and game.money > 0, "bell leaves for the shop with $%d" % game.money)
	game.money = 5000
	game.req_buy("reel")
	check(game.level_of("reel") == 1 and game.money == 4300 and is_equal_approx(game.strength(), 281.25), "upgrade is bought and applied")
	game.req_buy("nonsense")
	check(game.money == 4300, "unknown purchases are ignored")
	game.req_next()
	check(game.phase == Game.Phase.PLAY and game.depth == 2 and game.level.winches.size() == 2, "floor 2 starts with 2 winches")

	# A large early delivery must count toward later winches
	game.delivered = game._quota_total
	game._advance_winch()
	check(game.quota_met(), "surplus carries over to later winches")

	# Pause, drowning, defeat, restart
	game.hud._pause()
	var c := game.clock
	await create_timer(0.2).timeout
	check(game.clock == c, "solo pause stops the tide")
	game.hud._resume()
	clear_monsters()
	game.me().place(Level.center(game.level.links[Vector2i.ZERO][0]) + Vector3(0, 0.1, 0))
	game.clock = 700.0
	await ticks(150)
	check(game.me().hp < 100, "divers drown under the high tide (hp %d)" % game.me().hp)
	game.hurt_player(game.me(), 500)
	check(game.phase == Game.Phase.OVER, "solo death ends the run")
	game.req_next()
	check(game.phase == Game.Phase.PLAY and game.depth == 1 and game.money == 0 and game.upgrades.is_empty(), "restart resets the run")
	game.to_menu()
	check(game.phase == Game.Phase.MENU and game.level == null, "back to the menu")
	await ticks(5)
