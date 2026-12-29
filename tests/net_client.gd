extends TestHarness
## One client of the network test. Args after --: role (a or b)

func run() -> void:
	var role := OS.get_cmdline_user_args()[0]
	if role == "b":
		await create_timer(2.5).timeout # joins mid-run
	check(game.join("localhost") == OK, role + " joins")
	for i in 300:
		await physics_frame
		if game.players.size() == 2:
			break
	check(game.players.size() == 2 and game.me() != null, role + " sees both divers")
	if game.me() == null:
		return
	check(not game.is_server() and game.loot.size() > 10 and game.monsters.size() == 2, role + " received loot and creatures")
	print("STATE %s seed=%d loot=%d" % [role, game.level_seed, game.loot.size()])
	var p := game.me()
	if role == "a":
		p.place(Vector3(0, 0.1, 1.0))
		await ticks(20)
		face(p, game.sled.global_position + Vector3(0, 0.1, 0))
		await ticks(5)
		Input.action_press("grab")
		await ticks(20)
		check(p.grab_id == 0, "a tethers the sled")
		Input.action_press("forward")
		await ticks(80)
		Input.action_release("forward")
		await ticks(30)
		Input.action_release("grab")
		check(game.sled.global_position.distance_to(Vector3(0, 0.45, 3.2)) > 0.3, "a's pull moves the server's sled")
		var arm: Weapon = null
		for l: Loot in game.loot.values():
			if l.is_weapon and l.global_position.distance_to(Vector3(-3.9, 0, -3.6)) < 1.5:
				arm = l
		check(arm != null, "a finds the boathook by the bell")
		if arm:
			p.grab_id = arm.id
			await ticks(20)
			check(arm.global_position.distance_to(p.eye()) < 1.5, "a holds it in hand")
			game.req_attack.rpc_id(1, arm.id, p.look())
			await ticks(5)
			check(arm._swing < 1.0, "a's swing comes back from the server")
			await ticks(40)
			game.req_slot.rpc_id(1, 1)
			await ticks(20)
			check(game.belts[p.peer][1] == ["Boathook", 25], "a stows it on the belt")
			game.req_slot.rpc_id(1, 1)
			await ticks(20)
			check(game.loot.get(p.grab_id) is Weapon, "a draws it again")
		p.start_tumble(Vector3(0, 3, 0))
		await ticks(70)
		check(p.tumbling and p.grab_id == -1, "a tumbles")
		game.hud.toggle_debug()
		check(not game.hud.debug_open(), "a client cannot open the debug panel")
		game.req_flare.rpc_id(1)
		await ticks(120)
		check(game.flares == 0, "a's flare is shared by the crew")
	else:
		var moved := 0.0
		var rolled := false
		for i in 420:
			await physics_frame
			for o: Player in game.players.values():
				if not o.local:
					rolled = rolled or o.tumbling
					moved = maxf(moved, o.global_position.distance_to(Vector3(0, 0, 1.0)))
		check(moved > 0.5, "b sees a move (%.2f)" % moved)
		check(game.sled.global_position.distance_to(Vector3(0, 0.45, 3.2)) > 0.3, "b sees the sled move")
		check(rolled, "b sees a tumble")
		check(game.flares == 0, "b sees the flare spent")
