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
		game.req_flare.rpc_id(1)
		await ticks(120)
		check(game.flares == 0, "a's flare is shared by the crew")
	else:
		var moved := 0.0
		for i in 320:
			await physics_frame
			for o: Player in game.players.values():
				if not o.local:
					moved = maxf(moved, o.global_position.distance_to(Vector3(0, 0, 1.0)))
		check(moved > 0.5, "b sees a move (%.2f)" % moved)
		check(game.sled.global_position.distance_to(Vector3(0, 0.45, 3.2)) > 0.3, "b sees the sled move")
		check(game.flares == 0, "b sees the flare spent")
