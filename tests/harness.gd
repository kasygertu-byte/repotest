class_name TestHarness
extends SceneTree
## Shared helpers for tests that drive the real main scene.

var game: Game
var bad := 0


func _initialize() -> void:
	Engine.time_scale = 1.0
	game = load("res://scenes/main.tscn").instantiate()
	root.add_child(game)
	_go.call_deferred()


func _go() -> void:
	await process_frame
	await run()
	print("%s: %d failures" % [get_script().resource_path.get_file(), bad])
	quit(1 if bad else 0)


func run() -> void:
	pass


func check(ok: bool, text: String) -> void:
	print("ok   " if ok else "FAIL ", text)
	if not ok:
		bad += 1


func ticks(n: int) -> void:
	for i in n:
		await physics_frame


func add_loot(kind: String, pos: Vector3) -> Loot:
	var id := game._next_id
	game._new_loot(kind, Loot.KINDS[kind][0], pos)
	return game.loot[id]


func clear_monsters() -> void:
	for id: int in game.monsters.keys():
		game.net_monster_out(id)


func clear_loot() -> void:
	for id: int in game.loot.keys():
		if id != 0:
			game.net_loot_out(id)


func face(p: Player, at: Vector3) -> void:
	var d := at - p.eye()
	p.yaw = atan2(-d.x, -d.z)
	p.pitch = atan2(d.y, Vector2(d.x, d.z).length())
