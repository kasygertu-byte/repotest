class_name DebugPanel
extends PanelContainer
## Test tools, opened with B. Only the solo player or the host can use them,
## because they change state that the server owns.

var game: Game
var box: VBoxContainer
var info: Label
var tide_slider: HSlider


func _ready() -> void:
	set_anchors_preset(Control.PRESET_RIGHT_WIDE)
	offset_left = -470
	offset_right = -12
	offset_top = 12
	offset_bottom = -12
	var skin := StyleBoxFlat.new()
	skin.bg_color = Color(0.03, 0.11, 0.13, 0.94)
	skin.set_border_width_all(2)
	skin.border_color = Art.CORAL
	skin.set_content_margin_all(14)
	add_theme_stylebox_override("panel", skin)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	box = VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 6)
	scroll.add_child(box)
	_head("Debug (B closes)")
	info = Label.new()
	info.add_theme_font_size_override("font_size", 15)
	box.add_child(info)

	_head("Switches")
	var g := _grid(2)
	_switch(g, "God mode", "god")
	_switch(g, "Endless stamina", "stamina")
	_switch(g, "Fly through walls", "fly")
	_switch(g, "Freeze creatures", "freeze")
	_switch(g, "Hold the tide", "tide")
	_switch(g, "Creature labels", "labels")
	_switch(g, "Full light", "bright")

	_head("Diver and crew")
	g = _grid(3)
	_act(g, "Heal", func() -> void: game.net_heal.rpc(game.my_id(), game.max_hp()))
	_act(g, "Hurt 25", func() -> void: game.hurt_player(game.me(), 25))
	_act(g, "Tumble", func() -> void: game.me().start_tumble(game.me().look() * 5.0 + Vector3.UP * 3.0))
	_act(g, "+$1000", func() -> void:
		game.money += 1000
		game._push_stats())
	_act(g, "+5 flares", func() -> void:
		game.flares += 5
		game._push_stats())
	_act(g, "Reveal map", func() -> void:
		for c: Vector2i in game.level.rooms:
			game.hud.map_view.seen[c] = true)

	_head("Go to")
	g = _grid(3)
	_act(g, "Bell", func() -> void: game.me().place(Vector3(0, 0.1, 0)))
	_act(g, "Winch", func() -> void: game.me().place(game.level.winches[game.winch_index].position + Vector3(0, 0.1, 0)))
	_act(g, "Sled", func() -> void: game.me().place(game.sled.global_position + game.sled.global_basis.z * 1.8))

	_head("Floor")
	g = _grid(3)
	_act(g, "Meet quota", func() -> void:
		game.delivered = maxi(game.delivered, game._quota_total)
		game._advance_winch()
		game._push_stats())
	_act(g, "Next floor", func() -> void:
		game.depth += 1
		game.start_floor(game._crew_ids()))
	_act(g, "New layout", func() -> void: game.start_floor(game._crew_ids()))

	_head("Spawn in front of you")
	_spawner("Creature", Monster.NAMES, func(i: int) -> void: game._new_monster(i, _front(4.0) * Vector3(1, 0, 1)))
	var arms: Array = Weapon.ARMS.keys()
	_spawner("Weapon", arms, func(i: int) -> void: game._new_loot(arms[i], 0, _front(1.5)))
	var things: Array = Loot.KINDS.keys().filter(func(k: String) -> bool: return k != "Diver helmet")
	_spawner("Item", things, func(i: int) -> void: game._new_loot(things[i], Loot.KINDS[things[i]][0], _front(1.8)))
	g = _grid(2)
	_act(g, "Kill creatures", func() -> void:
		for m: Monster in game.monsters.values():
			game.kill_monster(m))
	_act(g, "Remove creatures", func() -> void:
		for id: int in game.monsters.keys():
			game.net_monster_out.rpc(id))

	_head("Time")
	tide_slider = _slider("Tide clock", 0.0, 800.0, 0.0, func(v: float) -> void: game.clock = v)
	_slider("Game speed", 0.1, 3.0, 1.0, func(v: float) -> void: Engine.time_scale = v)


func _process(_d: float) -> void:
	if not visible or game.me() == null or game.level == null:
		return
	var p := game.me()
	tide_slider.set_value_no_signal(game.clock)
	info.text = "%d fps   seed %d\nposition %.1f, %.1f, %.1f   room %s\ncreatures %d   objects %d   clock %d s   speed x%.1f" % [
		Engine.get_frames_per_second(), game.level_seed, p.global_position.x, p.global_position.y, p.global_position.z,
		game.level.rooms.get(Level.cell_of(p.global_position), "none"), game.monsters.size(), game.loot.size(), int(game.clock), Engine.time_scale]


## A point ahead of the diver, stopped short of walls.
func _front(distance: float) -> Vector3:
	var p := game.me()
	var dir := Vector3(-sin(p.yaw), 0, -cos(p.yaw))
	var from := p.eye()
	var hit := p.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + dir * (distance + 0.6), 1))
	if hit:
		distance = maxf(0.0, from.distance_to(hit.position) - 0.6)
	return from + dir * distance


func _head(text: String) -> void:
	var l := Label.new()
	l.text = text
	l.add_theme_color_override("font_color", Art.BRASS)
	box.add_child(l)


func _grid(columns: int) -> GridContainer:
	var g := GridContainer.new()
	g.columns = columns
	box.add_child(g)
	return g


func _act(parent: Control, text: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_theme_font_size_override("font_size", 15)
	b.pressed.connect(func() -> void:
		if game.phase == Game.Phase.PLAY and game.me():
			action.call())
	parent.add_child(b)
	return b


func _switch(parent: Control, text: String, key: String) -> void:
	var c := CheckBox.new()
	c.text = text
	c.focus_mode = Control.FOCUS_NONE
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.add_theme_font_size_override("font_size", 15)
	c.button_pressed = game.debug.get(key, false)
	c.toggled.connect(func(on: bool) -> void: game.set_debug(key, on))
	parent.add_child(c)


func _spawner(title: String, names: Array, action: Callable) -> void:
	var row := HBoxContainer.new()
	box.add_child(row)
	var pick := OptionButton.new()
	pick.focus_mode = Control.FOCUS_NONE
	pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pick.add_theme_font_size_override("font_size", 15)
	for n: String in names:
		pick.add_item(n)
	row.add_child(pick)
	_act(row, "Spawn " + title.to_lower(), func() -> void: action.call(pick.selected)).size_flags_horizontal = Control.SIZE_SHRINK_END


func _slider(text: String, lo: float, hi: float, now: float, action: Callable) -> HSlider:
	var row := HBoxContainer.new()
	box.add_child(row)
	var l := Label.new()
	l.text = text
	l.custom_minimum_size.x = 110
	l.add_theme_font_size_override("font_size", 15)
	row.add_child(l)
	var s := HSlider.new()
	s.focus_mode = Control.FOCUS_NONE
	s.min_value = lo
	s.max_value = hi
	s.step = 0.1
	s.value = now
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	s.value_changed.connect(action)
	row.add_child(s)
	return s
