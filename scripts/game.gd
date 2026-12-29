class_name Game
extends Node3D
## Hub: phases, rules, networking. The server (or the solo player) owns all rules;
## clients send requests and receive state.

enum Phase {MENU, PLAY, SHOP, OVER}

const PORT := 8910
const MAX_PLAYERS := 6
const BELL_AIR := 780.0 # seconds until even the bell runs out of air
const UPGRADES := {
	# id: [name, effect, base price, max level]
	"reel": ["Reel motor", "Tether pulls 25% harder", 700, 6],
	"line": ["Longer line", "Reach +0.6 m", 450, 4],
	"fins": ["Weighted boots", "Move 7% faster", 600, 4],
	"lungs": ["Bigger tanks", "Stamina +25", 450, 5],
	"suit": ["Suit plating", "Max health +20", 600, 5],
	"flare": ["Flare pair", "Two flares that stun creatures", 350, 99],
	"medkit": ["Ship's medic", "Heals the whole crew", 400, 99],
}

var phase := Phase.MENU
var depth := 1
var money := 0
var upgrades := {}
var flares := 1
var quota := 0 # what the active winch still asks for
var winch_index := 0
var delivered := 0
var tide := 0.04
var clock := 0.0
var level_seed := 0
var over_text := ""
var debug := {} # switches of the debug panel; only ever set on the server
var env: Environment
var belts := {} # peer -> 3 slots, each [] or [weapon, uses]
var armory: Array = [] # weapons laid out by the bell on the next floor
var hp_kept := {} # peer -> hp between floors

var level: Level
var loot := {}
var monsters := {}
var players := {}
var sled: Sled
var sfx: Sfx
var hud: Hud
var dedicated := false
var sensitivity := 0.0025
var _next_id := 1
var _snap := 0.0
var _respawns: Array[Array] = [] # [time, kind]
var _air := {}


func _ready() -> void:
	_setup_input()
	_setup_world()
	sfx = Sfx.new()
	add_child(sfx)
	hud = Hud.new()
	hud.game = self
	add_child(hud)
	multiplayer.peer_connected.connect(_peer_in)
	multiplayer.peer_disconnected.connect(_peer_out)
	multiplayer.connected_to_server.connect(func() -> void: hud.toast("Connected. Waiting for the crew."))
	multiplayer.connection_failed.connect(func() -> void: to_menu("Could not reach that server."))
	multiplayer.server_disconnected.connect(func() -> void: to_menu("The server closed the connection."))
	if "--server" in OS.get_cmdline_user_args():
		dedicated = true
		var err := host()
		print("Slackwater server on port %d: %s" % [PORT, error_string(err)])
		if err != OK:
			get_tree().quit(1)


func _setup_input() -> void:
	var keys := {
		"forward": [KEY_W], "back": [KEY_S], "left": [KEY_A], "right": [KEY_D],
		"look_left": [KEY_LEFT], "look_right": [KEY_RIGHT], "look_up": [KEY_UP], "look_down": [KEY_DOWN],
		"jump": [KEY_SPACE], "sprint": [KEY_SHIFT], "crouch": [KEY_C], "tumble": [KEY_Q], "debug": [KEY_B], "slot1": [KEY_1], "slot2": [KEY_2], "slot3": [KEY_3],
		"use": [KEY_E], "lamp": [KEY_F],
		"flare": [KEY_G], "map": [KEY_TAB, KEY_M], "pause": [KEY_ESCAPE, KEY_P],
	}
	if not OS.has_feature("web"):
		keys["crouch"].append(KEY_CTRL) # in a browser, Ctrl+W would close the tab
	for action: String in keys:
		InputMap.add_action(action)
		for k: Key in keys[action]:
			var e := InputEventKey.new()
			e.physical_keycode = k
			InputMap.action_add_event(action, e)
	var buttons := {"grab": MOUSE_BUTTON_LEFT, "throw": MOUSE_BUTTON_RIGHT}
	for action: String in buttons:
		InputMap.add_action(action)
		var e := InputEventMouseButton.new()
		e.button_index = buttons[action]
		InputMap.action_add_event(action, e)


func _setup_world() -> void:
	env = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("04110f")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("5f9a98")
	env.ambient_light_energy = 0.42
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.fog_enabled = true
	env.fog_light_color = Color("0b2f30")
	env.fog_density = 0.035
	env.glow_enabled = true
	env.glow_intensity = 0.5
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)


# --- Small helpers --------------------------------------------------------

func online() -> bool:
	return multiplayer.multiplayer_peer != null and not multiplayer.multiplayer_peer is OfflineMultiplayerPeer \
		and multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED


func is_server() -> bool:
	return multiplayer.multiplayer_peer == null or multiplayer.multiplayer_peer is OfflineMultiplayerPeer \
		or multiplayer.multiplayer_peer.get_unique_id() == 1


func my_id() -> int:
	return multiplayer.get_unique_id() if multiplayer.multiplayer_peer else 1


func me() -> Player:
	return players.get(my_id())


func living() -> Array[Player]:
	var out: Array[Player] = []
	for p: Player in players.values():
		if not p.dead:
			out.append(p)
	return out


func level_of(u: String) -> int:
	return upgrades.get(u, 0)


func strength() -> float:
	return 225.0 * (1.0 + 0.25 * level_of("reel"))


func reach() -> float:
	return 3.6 + 0.6 * level_of("line")


func max_stamina() -> float:
	return 100.0 + 25.0 * level_of("lungs")


func max_hp() -> int:
	return 100 + 20 * level_of("suit")


func price(u: String) -> int:
	if u in ["flare", "medkit"]:
		return UPGRADES[u][2]
	return int(UPGRADES[u][2] * pow(1.4, level_of(u)) / 10.0) * 10


func in_bell(pos: Vector3) -> bool:
	return Vector2(pos.x, pos.z).length() < 2.2


func in_winch(pos: Vector3) -> bool:
	if level == null or winch_index >= level.winches.size():
		return false
	var d := pos - level.winches[winch_index].position
	return absf(d.x) < 1.75 and absf(d.z) < 1.75


## Creatures will not attack inside the lit bell.
func is_safe(p: Player) -> bool:
	return in_bell(p.global_position)


func controls_active() -> bool:
	return phase == Phase.PLAY and hud != null and not hud.blocking()


func to_server(method: Callable, args: Array) -> void:
	if is_server():
		method.callv(args)
	else:
		method.rpc_id.callv([1] + args)


func sender() -> int:
	var s := multiplayer.get_remote_sender_id()
	return s if s != 0 else my_id()


func random_floor_point(near: Node3D = null) -> Vector3:
	var cells: Array = level.rooms.keys()
	cells.erase(Vector2i.ZERO)
	if near: # roam nearby rooms more often than far ones
		var here := near.position
		cells.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
			return Level.center(a).distance_squared_to(here) < Level.center(b).distance_squared_to(here))
		cells = cells.slice(0, 6)
	var c: Vector2i = cells.pick_random()
	return Level.center(c) + Vector3(randf_range(-1.4, 1.4), 0, randf_range(-1.4, 1.4))


func set_debug(key: String, on: bool) -> void:
	debug[key] = on
	if key == "bright":
		env.ambient_light_energy = 1.6 if on else 0.42
		env.fog_enabled = not on


func _reset_debug() -> void:
	debug = {}
	set_debug("bright", false)
	Engine.time_scale = 1.0
	hud.reset_debug()


# --- Connecting -----------------------------------------------------------

func play_solo() -> void:
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	new_run()


func host() -> Error:
	var peer := WebSocketMultiplayerPeer.new()
	var err := peer.create_server(PORT)
	if err == OK:
		multiplayer.multiplayer_peer = peer
		if not dedicated:
			new_run()
	return err


func join(address: String) -> Error:
	var url := address.strip_edges()
	if not url.begins_with("ws://") and not url.begins_with("wss://"):
		url = "ws://" + url
		if url.count(":") < 2:
			url += ":%d" % PORT
	var peer := WebSocketMultiplayerPeer.new()
	var err := peer.create_client(url)
	if err == OK:
		multiplayer.multiplayer_peer = peer
	return err


func to_menu(message := "") -> void:
	if multiplayer.multiplayer_peer and not multiplayer.multiplayer_peer is OfflineMultiplayerPeer:
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	_clear()
	_reset_debug()
	phase = Phase.MENU
	hud.show_phase()
	if message:
		hud.toast(message)


func _peer_in(id: int) -> void:
	if not is_server():
		return
	if players.size() >= MAX_PLAYERS:
		multiplayer.multiplayer_peer.disconnect_peer(id)
		return
	if phase == Phase.MENU or (phase == Phase.OVER and players.is_empty()): # first diver on a dedicated server
		new_run([id])
		return
	# Joining mid-run: build the same floor, then receive everything that changed.
	hp_kept[id] = max_hp()
	if phase == Phase.PLAY:
		net_begin.rpc_id(id, _floor_info([]))
		for pid: int in players:
			net_player_in.rpc_id(id, pid, players[pid].hp, players[pid].dead)
		for l: Loot in loot.values():
			if not l.is_sled:
				net_loot_in.rpc_id(id, l.id, l.kind, l.value, l.full_value, l.global_position, l.owner_peer)
		for m: Monster in monsters.values():
			net_monster_in.rpc_id(id, m.id, m.kind, m.position)
		net_player_in.rpc(id, max_hp(), false)
	else:
		_pending.append(id)
	_push_stats()


var _pending: Array[int] = []


func _peer_out(id: int) -> void:
	_pending.erase(id)
	if not is_server():
		return
	net_player_out.rpc(id)
	hp_kept.erase(id)
	if dedicated and players.is_empty():
		_clear()
		phase = Phase.MENU
	elif phase == Phase.PLAY:
		_check_wipe()


# --- Run and floor flow (server) ------------------------------------------

func new_run(ids: Array = []) -> void:
	depth = 1
	money = 0
	upgrades = {}
	flares = 1
	hp_kept.clear()
	belts = {}
	armory = [["Boathook", 25]]
	start_floor(ids if not ids.is_empty() else _crew_ids())


func _crew_ids() -> Array:
	var ids: Array = []
	if not dedicated:
		ids.append(1)
	if online():
		ids.append_array(multiplayer.get_peers())
	return ids


func _floor_info(ids: Array) -> Dictionary:
	return {"seed": level_seed, "depth": depth, "ids": ids, "hp": hp_kept.duplicate()}


func start_floor(ids: Array) -> void:
	_pending.clear()
	level_seed = randi()
	for id: int in ids:
		hp_kept[id] = mini(hp_kept.get(id, max_hp()), max_hp())
	net_begin.rpc(_floor_info(ids))
	winch_index = 0
	delivered = 0
	clock = 0.0
	_respawns.clear()
	_air.clear()
	_fill_floor()
	_push_stats()


func _fill_floor() -> void:
	var spots := level.spots.duplicate()
	seed(level_seed)
	spots.shuffle()
	randomize()
	var names: Array = Loot.KINDS.keys().slice(0, 12)
	var total := 0
	var count := mini(spots.size(), 10 + depth * 3)
	for i in count:
		# Deeper floors hold more of the large pieces at the end of the list.
		var pick := clampi(int(randf() * (7.5 + depth * 0.9)), 0, names.size() - 1)
		if i == 0:
			pick = 9 # always something worth a struggle
		var kind_name: String = names[pick]
		var v := int(Loot.KINDS[kind_name][0] * randf_range(0.8, 1.25) * (1.0 + 0.12 * (depth - 1)))
		var size: Vector3 = Loot.KINDS[kind_name][3]
		total += v
		_new_loot(kind_name, v, spots[i] + Vector3(0, size.y * 0.5, 0))
	for i in 5 + depth: # clutter shares the leftover spots and the open floor
		var at: Vector3 = spots[count + i] if count + i < spots.size() else random_floor_point()
		_new_loot(Loot.CLUTTER.pick_random(), 0, at + Vector3(0, 0.5, 0))
	_new_loot(Weapon.ARMS.keys().pick_random(), 0, random_floor_point() + Vector3(0, 0.4, 0))
	for i in armory.size():
		@warning_ignore("integer_division")
		var at := Vector3(-3.9 + (i % 4) * 0.6, 0.4 + (i / 4) * 0.4, -3.6)
		_new_loot(armory[i][0], 0, at, 0, armory[i][1])
	armory = []
	_quota_total = int(total * minf(0.4 + depth * 0.03, 0.62))
	_advance_winch()
	var dist := level.distances_from_start()
	var far: Array = level.rooms.keys().filter(func(c: Vector2i) -> bool: return dist[c] >= 2)
	var kinds := _monster_list()
	for i in kinds.size():
		far.shuffle()
		_new_monster(kinds[i], Level.center(far[0]))


var _quota_total := 0


## Surplus carries over, so sending too much early can never make a later quota impossible.
func _advance_winch() -> void:
	var n := level.winches.size()
	while true:
		quota = maxi(0, int(_quota_total * (winch_index + 1.0) / n) - delivered)
		if quota > 0 or winch_index >= n - 1:
			return
		winch_index += 1


func _monster_list() -> Array:
	var out := [Monster.Kind.PORTER, Monster.Kind.PINCHER]
	if depth >= 2:
		out.append(Monster.Kind.WICK)
	if depth >= 3:
		out.append(Monster.Kind.GUEST)
	for i in maxi(0, depth - 3):
		out.append([Monster.Kind.PORTER, Monster.Kind.WICK, Monster.Kind.PINCHER, Monster.Kind.GUEST][i % 4])
	return out.slice(0, 9)


func _new_loot(kind: String, value: int, pos: Vector3, owner_id := 0, uses := 0) -> int:
	var id := _next_id
	_next_id += 1
	if Weapon.ARMS.has(kind):
		value = uses if uses > 0 else int(Weapon.ARMS[kind][2])
	net_loot_in.rpc(id, kind, value, value, pos, owner_id)
	return id


func _new_monster(kind: int, pos: Vector3) -> void:
	var id := _next_id
	_next_id += 1
	net_monster_in.rpc(id, kind, pos)


func _physics_process(delta: float) -> void:
	if phase != Phase.PLAY or level == null:
		return
	if not debug.get("tide", false):
		clock += delta
	tide = tide_at(clock)
	level.water.position.y = tide
	if not is_server():
		return
	for p: Player in players.values():
		if p.grab_id < 0 or p.dead:
			continue
		var l: Loot = loot.get(p.grab_id)
		if l and l.global_position.distance_to(p.eye()) < reach() + 3.0:
			l.pull(p, delta)
	_tumble_hits()
	_drown(delta)
	_deliver_helmets()
	for r in _respawns.duplicate():
		if clock >= r[0]:
			_respawns.erase(r)
			_new_monster(r[1], random_floor_point())
	_snap -= delta
	if _snap <= 0.0 and online():
		_snap = 1.0 / 15.0
		_send_snapshot()


## Metres of water at `t` seconds: dry start, waist deep near 8 min, over your head by 11.
func tide_at(t: float) -> float:
	if t < 90.0:
		return 0.04
	if t < 480.0:
		return lerpf(0.04, 1.1, (t - 90.0) / 390.0)
	return minf(lerpf(1.1, 2.4, (t - 480.0) / 180.0), 2.6)


func _drown(delta: float) -> void:
	for p in living():
		if tide > p.eye().y + 0.05 and (not is_safe(p) or clock > BELL_AIR):
			_air[p.peer] = _air.get(p.peer, 0.0) + delta
			if _air[p.peer] > 1.0:
				_air[p.peer] = 0.0
				hurt_player(p, 6)


## A diver rolling at speed bowls creatures over.
func _tumble_hits() -> void:
	for p in living():
		if not p.tumbling or p.motion.length() < 3.0:
			continue
		for m: Monster in monsters.values():
			var d := m.position - p.global_position
			if Vector2(d.x, d.z).length() < 0.95 and absf(d.y) < 1.6 and m._hit_grace <= 0.0:
				m.hurt(15, p.global_position)
				if monsters.has(m.id):
					m.stun(1.5)
					m.push(p.motion.normalized() * 5.0)


## First creature along a ray, or the point where the ray ends.
func ray_monster(from: Vector3, dir: Vector3, length: float) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, from + dir * length, 1)
	var wall := get_world_3d().direct_space_state.intersect_ray(q)
	var best := from.distance_to(wall.position) if wall else length
	var found: Monster = null
	for m: Monster in monsters.values():
		var top := 0.9 if m.kind == Monster.Kind.PINCHER else 2.5
		var ends := Geometry3D.get_closest_points_between_segments(from, from + dir * length,
			m.position + Vector3(0, 0.25, 0), m.position + Vector3(0, top - 0.25, 0))
		var t := from.distance_to(ends[0])
		if ends[0].distance_to(ends[1]) < 0.45 and t < best:
			best = t
			found = m
	return {"monster": found, "point": from + dir * best}


func explode(w: Weapon) -> void:
	var pos := w.global_position
	var radius: float = w.stat(4)
	net_loot_out.rpc(w.id)
	fx.rpc("boom", pos, -1)
	make_noise(pos, 30.0)
	for m: Monster in monsters.values():
		var d := m.chest().distance_to(pos)
		if d < radius:
			m.hurt(int(float(w.stat(1)) * (1.0 - 0.6 * d / radius)), pos)
			m.push((m.position - pos).normalized() * 6.0)
	for p in living():
		var away := p.global_position + Vector3(0, 0.8, 0) - pos
		if away.length() < radius:
			var k := 1.0 - away.length() / radius
			hurt_player(p, int(60.0 * k))
			net_knock.rpc(p.peer, away.normalized() * 7.0 * k + Vector3.UP * 3.0)
	for l: Loot in loot.values():
		var away := l.global_position - pos
		if away.length() < radius and not l.is_sled and not l.freeze:
			var k := 1.0 - away.length() / radius
			l.apply_central_impulse((away.normalized() + Vector3.UP * 0.5) * k * 7.0 * l.mass)
			if l.fragility > 0.0:
				l.damage(maxi(1, int(l.full_value * l.fragility * k * 0.5)))


func make_noise(pos: Vector3, radius: float) -> void:
	for m: Monster in monsters.values():
		m.hear(pos, radius)


func hurt_player(p: Player, amount: int) -> void:
	if debug.get("god", false) and p.local:
		return
	if amount <= 0 or p.dead or phase != Phase.PLAY:
		return
	var hp := maxi(0, p.hp - amount)
	net_hp.rpc(p.peer, hp, hp == 0)
	if hp == 0:
		_new_loot("Diver helmet", 0, p.global_position + Vector3(0, 0.6, 0), p.peer)
		for slot: Array in belts.get(p.peer, []):
			if not slot.is_empty():
				_new_loot(slot[0], 0, p.global_position + Vector3(randf_range(-0.4, 0.4), 0.9, randf_range(-0.4, 0.4)), 0, slot[1])
		belts.erase(p.peer)
		_push_stats()
		_check_wipe()


func _check_wipe() -> void:
	if players.is_empty() or not living().is_empty():
		return
	net_over.rpc("The tide keeps the crew of floor %d. Final purse: $%d." % [depth, money])


func _deliver_helmets() -> void:
	for l: Loot in loot.values():
		if l.owner_peer == 0 or not (in_bell(l.global_position) or in_winch(l.global_position)):
			continue
		var p: Player = players.get(l.owner_peer)
		var pos := l.global_position
		net_loot_out.rpc(l.id)
		if p and p.dead:
			net_revive.rpc(p.peer, 40, Vector3(pos.x, 0.1, pos.z))


func break_loot(l: Loot) -> void:
	fx.rpc("crash", l.global_position, -1)
	net_loot_out.rpc(l.id)


func set_loot_value(l: Loot, lost: int) -> void:
	net_loot_value.rpc(l.id, l.value, lost)


func kill_monster(m: Monster) -> void:
	_new_loot("Black pearl", int(randf_range(500, 1000)), m.position + Vector3(0, 0.8, 0))
	_respawns.append([clock + 100.0, m.kind])
	net_monster_out.rpc(m.id)


func pad_loot() -> Array[Loot]:
	var out: Array[Loot] = []
	for l: Loot in loot.values():
		if not l.is_sled and l.value > 0 and in_winch(l.global_position):
			out.append(l)
	return out


func pad_value() -> int:
	var sum := 0
	for l in pad_loot():
		sum += l.value
	return sum


# --- Requests from divers -------------------------------------------------

@rpc("any_peer", "call_remote", "reliable")
func req_use() -> void:
	var p: Player = players.get(sender())
	if not is_server() or p == null or p.dead or phase != Phase.PLAY:
		return
	var pos := p.global_position
	if pos.distance_to(Vector3(1.75, 0, 1.45)) < 2.4:
		_try_leave()
		return
	if winch_index < level.winches.size() and pos.distance_to(level.winches[winch_index].position + Vector3(1.75, 0, 1.45)) < 2.4:
		_run_winch()


func _run_winch() -> void:
	var pad := pad_loot()
	var sum := pad_value()
	if sum == 0 or sum < quota:
		say.rpc("The winch wants $%d. Only $%d is on the pad." % [maxi(quota, 1), sum])
		return
	var pos := level.winches[winch_index].position
	for l in pad:
		net_loot_out.rpc(l.id)
	delivered += sum
	fx.rpc("winch", pos + Vector3.UP, -1)
	make_noise(pos, 22.0)
	var first := quota > 0
	_advance_winch()
	if quota > 0:
		say.rpc("$%d hauled up. Find the next winch." % sum)
	else:
		say.rpc("$%d hauled up. %s" % [sum, "Quota met: return to the bell, or keep hauling." if first else "Extra goes straight to your purse."])
	_push_stats()


func quota_met() -> bool:
	return level != null and winch_index >= level.winches.size() - 1 and quota == 0


func _try_leave() -> void:
	if not quota_met():
		say.rpc("The bell stays down until every winch quota is met.")
		return
	for p in living():
		if not in_bell(p.global_position):
			say.rpc("Someone is still outside the bell.")
			return
	# The company takes 60% of the quota. The rest is the crew's.
	var pay := delivered - int(_quota_total * 0.6)
	money += pay
	for p: Player in players.values():
		hp_kept[p.peer] = maxi(p.hp, 40)
	for id in _pending:
		hp_kept[id] = max_hp()
	for l: Loot in loot.values(): # weapons left outside the bell are lost
		if l.is_weapon and in_bell(l.global_position):
			armory.append([l.kind, l.full_value])
	depth += 1
	net_shop.rpc(pay)
	_push_stats()


@rpc("any_peer", "call_remote", "reliable")
func req_throw(id: int, dir: Vector3) -> void:
	var l: Loot = loot.get(id)
	var p: Player = players.get(sender())
	if is_server() and l and p and not p.dead and dir.is_finite() and l.global_position.distance_to(p.eye()) < reach() + 3.0:
		p.grab_id = -1
		l.throw(dir.normalized())
		fx.rpc("throw", l.global_position, -1)


@rpc("any_peer", "call_remote", "reliable")
func req_attack(id: int, dir: Vector3) -> void:
	var p: Player = players.get(sender())
	var w := loot.get(id) as Weapon
	if is_server() and phase == Phase.PLAY and w and p and not p.dead and p.grab_id == id and dir.is_finite():
		w.attack(p, dir.normalized())


## Belt slot: puts the held weapon away, draws the stored one, or swaps them.
@rpc("any_peer", "call_remote", "reliable")
func req_slot(slot: int) -> void:
	var p: Player = players.get(sender())
	if not is_server() or phase != Phase.PLAY or p == null or p.dead or p.tumbling or slot < 0 or slot > 2:
		return
	if not belts.has(p.peer):
		belts[p.peer] = [[], [], []]
	var stored: Array = belts[p.peer][slot]
	var held := loot.get(p.grab_id) as Weapon
	if held == null and stored.is_empty():
		return
	belts[p.peer][slot] = [held.kind, held.full_value] if held else []
	if held:
		net_loot_out.rpc(held.id)
		p.grab_id = -1
	if not stored.is_empty():
		var id := _new_loot(stored[0], 0, p.eye() + p.look() * 0.6, 0, stored[1])
		p.grab_id = id
		if p.peer != my_id():
			net_give.rpc_id(p.peer, id)
	_push_stats()


@rpc("any_peer", "call_remote", "reliable")
func req_flare() -> void:
	var p: Player = players.get(sender())
	if not is_server() or p == null or p.dead or flares <= 0 or phase != Phase.PLAY:
		return
	flares -= 1
	fx.rpc("flare", p.eye(), -1)
	for m: Monster in monsters.values():
		if m.position.distance_to(p.global_position) < 8.0:
			m.stun(6.0)
	_push_stats()


@rpc("any_peer", "call_remote", "reliable")
func req_buy(u: String) -> void:
	if is_server() and phase == Phase.SHOP and Weapon.ARMS.has(u) and money >= int(Weapon.ARMS[u][5]):
		money -= int(Weapon.ARMS[u][5])
		armory.append([u, Weapon.ARMS[u][2]])
		fx.rpc("cash", Vector3.ZERO, -2)
		_push_stats()
		return
	if not is_server() or phase != Phase.SHOP or not UPGRADES.has(u) or money < price(u):
		return
	if u not in ["flare", "medkit"] and level_of(u) >= UPGRADES[u][3]:
		return
	money -= price(u)
	match u:
		"flare": flares += 2
		"medkit":
			for id: int in hp_kept:
				hp_kept[id] = max_hp()
		_:
			upgrades[u] = level_of(u) + 1
			if u == "suit":
				for id: int in hp_kept:
					hp_kept[id] += 20
	fx.rpc("cash", Vector3.ZERO, -2)
	_push_stats()


@rpc("any_peer", "call_remote", "reliable")
func req_next() -> void:
	if not is_server():
		return
	if phase == Phase.SHOP:
		start_floor(_crew_ids())
	elif phase == Phase.OVER:
		new_run()


# --- State from the server ------------------------------------------------

func _push_stats() -> void:
	net_stats.rpc({"money": money, "upgrades": upgrades, "flares": flares, "quota": quota, "winch": winch_index,
		"delivered": delivered, "depth": depth, "clock": clock, "hp": hp_kept, "belts": belts, "armory": armory})


@rpc("authority", "call_local", "reliable")
func net_stats(s: Dictionary) -> void:
	money = s.money
	upgrades = s.upgrades
	flares = s.flares
	quota = s.quota
	winch_index = s.winch
	delivered = s.delivered
	depth = s.depth
	clock = s.clock
	hp_kept = s.hp
	belts = s.belts
	armory = s.armory
	hud.refresh()


func _clear() -> void:
	for p: Player in players.values():
		p.queue_free()
	for l: Loot in loot.values():
		l.queue_free()
	for m: Monster in monsters.values():
		m.queue_free()
	players = {}
	loot = {}
	monsters = {}
	sled = null
	if level:
		level.queue_free()
		level = null


@rpc("authority", "call_local", "reliable")
func net_begin(info: Dictionary) -> void:
	_clear()
	depth = info.depth
	level_seed = info.seed
	clock = 0.0
	tide = 0.04
	level = Level.new()
	add_child(level)
	level.build(info.seed, info.depth)
	sled = Sled.new()
	sled.setup_sled(self)
	sled.position = Vector3(0, 0.45, 3.2)
	sled.net_pos = sled.position
	add_child(sled)
	loot[0] = sled
	phase = Phase.PLAY
	for id: int in info.ids:
		net_player_in(id, info.hp.get(id, 100), false)
	hud.show_phase()
	if not dedicated:
		sfx.start_ambient()


@rpc("authority", "call_local", "reliable")
func net_player_in(id: int, hp: int, dead: bool) -> void:
	if players.has(id) or level == null:
		return
	var p := Player.new()
	p.setup(self, id)
	p.hp = hp
	var a := players.size() * TAU / MAX_PLAYERS
	players[id] = p
	add_child(p)
	p.place(Vector3(sin(a) * 1.0, 0.1, cos(a) * 1.0))
	if dead:
		p.set_dead(true)


@rpc("authority", "call_local", "reliable")
func net_player_out(id: int) -> void:
	var p: Player = players.get(id)
	if p:
		players.erase(id)
		p.queue_free()


@rpc("authority", "call_local", "reliable")
func net_loot_in(id: int, kind: String, value: int, full: int, pos: Vector3, owner_id: int) -> void:
	if loot.has(id) or level == null:
		return
	var l: Loot = Weapon.new() if Weapon.ARMS.has(kind) else Loot.new()
	l.setup(self, id, kind, value)
	l.full_value = full
	l.owner_peer = owner_id
	l.position = pos
	l.net_pos = pos
	loot[id] = l
	add_child(l)


@rpc("authority", "call_local", "reliable")
func net_loot_out(id: int) -> void:
	var l: Loot = loot.get(id)
	if l:
		loot.erase(id)
		l.queue_free()


@rpc("authority", "call_local", "reliable")
func net_loot_value(id: int, value: int, lost: int) -> void:
	var l: Loot = loot.get(id)
	if l:
		l.value = value
		sfx.at("thud", l.global_position)
		hud.popup("-$%d" % lost, l.global_position)


@rpc("authority", "call_local", "reliable")
func net_monster_in(id: int, kind: int, pos: Vector3) -> void:
	if monsters.has(id) or level == null:
		return
	var m := Monster.new()
	m.setup(self, id, kind as Monster.Kind, pos)
	monsters[id] = m
	add_child(m)


@rpc("authority", "call_local", "reliable")
func net_monster_out(id: int) -> void:
	var m: Monster = monsters.get(id)
	if m:
		monsters.erase(id)
		m.queue_free()


@rpc("authority", "call_local", "reliable")
func net_hp(id: int, hp: int, dead: bool) -> void:
	var p: Player = players.get(id)
	if p == null:
		return
	p.hp = hp
	sfx.at("hit", p.global_position, 3.0)
	if p.local:
		p.shake(1.0)
		hud.hurt_flash()
	if dead:
		p.set_dead(true)


@rpc("authority", "call_local", "reliable")
func net_heal(id: int, hp: int) -> void:
	var p: Player = players.get(id)
	if p and not p.dead:
		p.hp = hp


@rpc("authority", "call_local", "reliable")
func net_knock(id: int, impulse: Vector3) -> void:
	var p: Player = players.get(id)
	if p and p.local and not p.dead:
		p.start_tumble(impulse, 0.9)


@rpc("authority", "call_remote", "reliable")
func net_give(id: int) -> void:
	if me():
		me().grab_id = id


@rpc("authority", "call_local", "reliable")
func net_charge(id: int, uses: int) -> void:
	var l: Loot = loot.get(id)
	if l:
		l.full_value = uses


@rpc("authority", "call_local", "reliable")
func net_monster_hp(id: int, hp: int) -> void:
	var m: Monster = monsters.get(id)
	if m:
		m.hp = hp


@rpc("authority", "call_local", "reliable")
func net_popup(text: String, pos: Vector3) -> void:
	hud.popup(text, pos, Color("ffe08a"))


@rpc("authority", "call_local", "reliable")
func net_swing(id: int) -> void:
	var w := loot.get(id) as Weapon
	if w:
		w._swing = 0.0
		sfx.at("swing", w.global_position)


@rpc("authority", "call_local", "reliable")
func net_shot(from: Vector3, to: Vector3) -> void:
	var length := from.distance_to(to)
	if length < 0.2:
		return
	var streak := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.012, 0.012, length)
	mesh.material = Art.mat(Color("ffdf9a"), 0.5, 0.0, 2.0)
	streak.mesh = mesh
	add_child(streak)
	var up := Vector3.UP if absf((to - from).normalized().y) < 0.98 else Vector3.RIGHT
	streak.look_at_from_position((from + to) * 0.5, to, up)
	get_tree().create_timer(0.07).timeout.connect(streak.queue_free)


@rpc("authority", "call_local", "reliable")
func net_revive(id: int, hp: int, pos: Vector3) -> void:
	var p: Player = players.get(id)
	if p:
		p.hp = hp
		p.place(pos)
		p.set_dead(false)
		hud.toast("%s back on their feet." % ("You are" if p.local else "A diver is"))


@rpc("authority", "call_local", "reliable")
func net_shop(pay: int) -> void:
	_clear()
	phase = Phase.SHOP
	hud.shop_pay = pay
	hud.show_phase()


@rpc("authority", "call_local", "reliable")
func net_over(text: String) -> void:
	phase = Phase.OVER
	over_text = text
	hud.show_phase()


@rpc("authority", "call_local", "reliable")
func say(text: String) -> void:
	hud.toast(text)


@rpc("authority", "call_local", "reliable")
func fx(kind: String, pos: Vector3, _id: int) -> void:
	match kind:
		"cash":
			sfx.ui("cash")
			return
		"winch":
			sfx.at("cash", pos, 4.0)
			sfx.at("winch", pos, 6.0)
		"flare":
			sfx.at("flare", pos, 6.0)
			_flash(pos)
		"boom":
			sfx.at("boom", pos, 8.0)
			_flash(pos)
			_shards(pos)
			if me():
				me().shake(clampf(2.0 - me().global_position.distance_to(pos) * 0.15, 0.0, 1.5))
		_:
			sfx.at(kind, pos, 4.0)
	if kind == "crash":
		_shards(pos)


func _flash(pos: Vector3) -> void:
	var l := OmniLight3D.new()
	l.position = pos
	l.light_color = Color("ff8a6a")
	l.light_energy = 12.0
	l.omni_range = 11.0
	add_child(l)
	var t := create_tween()
	t.tween_property(l, "light_energy", 0.0, 2.5)
	t.tween_callback(l.queue_free)


func _shards(pos: Vector3) -> void:
	var p := CPUParticles3D.new()
	var bit := BoxMesh.new()
	bit.size = Vector3(0.07, 0.02, 0.05)
	bit.material = Art.mat(Art.FOAM, 0.2)
	p.mesh = bit
	p.amount = 26
	p.one_shot = true
	p.explosiveness = 1.0
	p.spread = 180.0
	p.initial_velocity_min = 1.0
	p.initial_velocity_max = 3.5
	p.position = pos
	p.emitting = true
	add_child(p)
	p.finished.connect(p.queue_free)


func _send_snapshot() -> void:
	var things := []
	for l: Loot in loot.values():
		if not l.sleeping or l.freeze:
			things.append([l.id, l.global_position, l.quaternion])
	# Sleeping loot is repeated now and then, for divers who joined late.
	if Engine.get_physics_frames() % 60 < 4:
		for l: Loot in loot.values():
			if l.sleeping:
				things.append([l.id, l.global_position, l.quaternion])
	var beasts := []
	for m: Monster in monsters.values():
		beasts.append([m.id, m.position, m.rotation.y, m.state])
	net_snap.rpc(things, beasts, clock)


@rpc("authority", "call_remote", "unreliable_ordered")
func net_snap(things: Array, beasts: Array, t: float) -> void:
	clock = t
	for s: Array in things:
		var l: Loot = loot.get(s[0])
		if l:
			l.net_pos = s[1]
			l.net_rot = s[2]
	for s: Array in beasts:
		var m: Monster = monsters.get(s[0])
		if m:
			m.net_pos = s[1]
			m.net_yaw = s[2]
			m.state = s[3]


@rpc("any_peer", "call_remote", "unreliable_ordered")
func rx_player(pos: Vector3, yaw: float, pitch: float, flags: int, grab: int, grab_local: Vector3, dist: float, roll: Quaternion) -> void:
	var p: Player = players.get(sender())
	if p == null or p.local or not pos.is_finite() or not grab_local.is_finite():
		return
	p.net_pos = pos
	p.yaw = yaw
	p.pitch = pitch
	p.lamp_on = flags & 1
	p.crouching = flags & 2
	p.sprinting = flags & 4
	p.tumbling = flags & 8
	if roll.is_finite() and roll.length_squared() > 0.5:
		p.tumble_rot = roll.normalized()
	p.grab_id = grab
	p.grab_local = grab_local
	p.grab_dist = clampf(dist, 1.0, reach())


# --- Local input ----------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	var p := me()
	if phase != Phase.PLAY or p == null or not controls_active():
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		p.turn(event.relative * sensitivity)
	elif event is InputEventMouseButton and event.pressed:
		if p.dead and event.button_index == MOUSE_BUTTON_LEFT:
			p.spectate += 1
		elif event.button_index == MOUSE_BUTTON_WHEEL_UP:
			p.scroll(0.25)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			p.scroll(-0.25)
	elif event.is_action_pressed("use"):
		sfx.at("lever", p.global_position)
		to_server(req_use, [])
	elif event.is_action_pressed("lamp") and not p.dead:
		p.lamp_on = not p.lamp_on
		sfx.ui("click")
	elif event.is_action_pressed("slot1"):
		to_server(req_slot, [0])
	elif event.is_action_pressed("slot2"):
		to_server(req_slot, [1])
	elif event.is_action_pressed("slot3"):
		to_server(req_slot, [2])
	elif event.is_action_pressed("flare") and not p.dead:
		to_server(req_flare, [])
