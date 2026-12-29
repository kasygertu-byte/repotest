extends SceneTree
## Every generated floor must be connected, and every valuable reachable.

func _init() -> void:
	var bad := 0
	var floors := 0
	for depth in range(1, 9):
		for s in 25:
			floors += 1
			var l := Level.new()
			l.build(s * 7919 + depth, depth)
			var want := mini(6 + depth * 2, 18)
			if l.rooms.size() != want or l.distances_from_start().size() != want:
				bad += _fail("depth %d seed %d: rooms not connected" % [depth, s])
			if l.winches.size() != 1 + int(depth >= 2) + int(depth >= 4):
				bad += _fail("depth %d seed %d: %d winches" % [depth, s, l.winches.size()])
			if l.spots.size() < 10 + depth * 3:
				bad += _fail("depth %d seed %d: only %d loot spots" % [depth, s, l.spots.size()])
			var targets: Array[Vector3] = l.spots.duplicate()
			for w in l.winches:
				targets.append(w.position)
			for c: Vector2i in l.rooms:
				targets.append(Level.center(c))
			for t in targets:
				var id := l.open_id(t)
				var gap := Vector2(id.x * Level.NAV - t.x, id.y * Level.NAV - t.z).length()
				if gap > 2.2 or l.nav.get_id_path(l.open_id(Vector3.ZERO), id).is_empty():
					bad += _fail("depth %d seed %d: cannot reach %s" % [depth, s, t])
			var twin := Level.new()
			twin.build(s * 7919 + depth, depth)
			if twin.rooms != l.rooms or twin.spots != l.spots:
				bad += _fail("depth %d seed %d: not deterministic" % [depth, s])
			twin.free()
			l.free()
	print("test_level: %d floors, %d failures" % [floors, bad])
	quit(1 if bad else 0)


func _fail(text: String) -> int:
	print("FAIL ", text)
	return 1
