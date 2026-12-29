class_name Hud
extends CanvasLayer
## All 2D: menu, in-game readouts, shop, pause, end screen.

var game: Game
var shop_pay := 0
var map_open := false
var debug_panel: DebugPanel
var belt: Label
var paused := false

var root: Control
var play: Control
var panel: PanelContainer
var panel_box: VBoxContainer
var backdrop: ColorRect
var title_font: Font
var body_font: Font
var theme: Theme
var objective: Label
var purse: Label
var status: Label
var hint: Label
var item_label: Label
var toast_label: Label
var hp_bar: ProgressBar
var st_bar: ProgressBar
var tide_bar: ProgressBar
var tide_label: Label
var cross: Label
var flash: ColorRect
var map_view: MapView
var _toast_time := 0.0
var _captured_once := false
var _address := "localhost"


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	title_font = load("res://fonts/Limelight-Regular.ttf")
	var f := FontVariation.new()
	f.base_font = load("res://fonts/JosefinSans.ttf")
	f.variation_opentype = {TextServerManager.get_primary_interface().name_to_tag("wght"): 600}
	body_font = f
	_make_theme()
	root = Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.theme = theme
	add_child(root)
	_build_play()
	backdrop = ColorRect.new()
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(backdrop)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	backdrop.add_child(center)
	panel = PanelContainer.new()
	center.add_child(panel)
	panel_box = VBoxContainer.new()
	panel_box.add_theme_constant_override("separation", 12)
	panel.add_child(panel_box)
	toast_label = _label(root, 22, Art.FOAM)
	toast_label.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	toast_label.offset_top = 96
	toast_label.offset_left = -420
	toast_label.offset_right = 420
	toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	toast_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	show_phase()


func _box(color: Color, border := Color.TRANSPARENT, pad := 12, radius := 4) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = color
	s.set_corner_radius_all(radius)
	s.set_content_margin_all(pad)
	if border.a > 0.0:
		s.border_color = border
		s.set_border_width_all(2)
	return s


func _make_theme() -> void:
	theme = Theme.new()
	theme.default_font = body_font
	theme.default_font_size = 19
	theme.set_stylebox("panel", "PanelContainer", _box(Color("0d3438"), Art.BRASS, 34, 6))
	theme.set_stylebox("normal", "Button", _box(Color("17585a")))
	theme.set_stylebox("hover", "Button", _box(Color("217a78")))
	theme.set_stylebox("pressed", "Button", _box(Art.CORAL))
	theme.set_stylebox("disabled", "Button", _box(Color("123f43")))
	theme.set_stylebox("focus", "Button", _box(Color.TRANSPARENT, Art.FOAM))
	theme.set_color("font_color", "Button", Art.FOAM)
	theme.set_color("font_disabled_color", "Button", Color("6f9a97"))
	theme.set_color("font_color", "Label", Art.FOAM)
	theme.set_stylebox("normal", "LineEdit", _box(Art.INK, Color("2b7a78"), 10))
	theme.set_stylebox("background", "ProgressBar", _box(Color(0.03, 0.1, 0.12, 0.75), Color.TRANSPARENT, 0, 3))


func _label(parent: Control, size: int, colour: Color, text := "") -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", colour)
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.6))
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l


func _bar(colour: Color, at: Vector2, size: Vector2) -> ProgressBar:
	var b := ProgressBar.new()
	b.show_percentage = false
	b.add_theme_stylebox_override("fill", _box(colour, Color.TRANSPARENT, 0, 3))
	b.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	b.offset_left = at.x
	b.offset_top = -at.y
	b.offset_right = at.x + size.x
	b.offset_bottom = -at.y + size.y
	b.mouse_filter = Control.MOUSE_FILTER_IGNORE
	play.add_child(b)
	return b


func _build_play() -> void:
	play = Control.new()
	play.set_anchors_preset(Control.PRESET_FULL_RECT)
	play.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(play)
	flash = ColorRect.new()
	flash.set_anchors_preset(Control.PRESET_FULL_RECT)
	flash.color = Color(Art.CORAL, 0.0)
	flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	play.add_child(flash)
	cross = _label(play, 26, Art.FOAM, "+")
	cross.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	cross.offset_left = -20
	cross.offset_right = 20
	cross.offset_top = -20
	cross.offset_bottom = 20
	cross.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	cross.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	item_label = _label(play, 20, Art.FOAM)
	item_label.set_anchors_preset(Control.PRESET_CENTER)
	item_label.offset_left = -260
	item_label.offset_right = 260
	item_label.offset_top = 34
	item_label.offset_bottom = 90
	item_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	objective = _label(play, 22, Art.FOAM)
	objective.position = Vector2(28, 24)
	purse = _label(play, 26, Art.BRASS)
	purse.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	purse.offset_left = -330
	purse.offset_right = -28
	purse.offset_top = 22
	purse.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	hp_bar = _bar(Art.CORAL, Vector2(28, 62), Vector2(260, 16))
	st_bar = _bar(Art.BRASS, Vector2(28, 40), Vector2(260, 8))
	status = _label(play, 18, Art.FOAM)
	status.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	status.offset_left = 28
	status.offset_top = -94
	hint = _label(play, 16, Color("a8cfc8"))
	hint.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	hint.offset_left = -640
	hint.offset_right = -28
	hint.offset_top = -48
	hint.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	hint.text = "LMB tether   Wheel reel   RMB throw   E use   F lamp   G flare   Q tumble   1-3 belt   Tab map"
	belt = _label(play, 17, Art.BRASS)
	belt.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	belt.offset_left = -360
	belt.offset_right = 360
	belt.offset_top = -84
	belt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	tide_bar = _bar(Color("4fb3ae"), Vector2.ZERO, Vector2.ONE)
	tide_bar.fill_mode = ProgressBar.FILL_BOTTOM_TO_TOP
	tide_bar.set_anchors_preset(Control.PRESET_CENTER_RIGHT)
	tide_bar.offset_left = -44
	tide_bar.offset_right = -28
	tide_bar.offset_top = -110
	tide_bar.offset_bottom = 110
	tide_label = _label(play, 16, Art.FOAM)
	tide_label.set_anchors_preset(Control.PRESET_CENTER_RIGHT)
	tide_label.offset_left = -170
	tide_label.offset_right = -28
	tide_label.offset_top = 118
	tide_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	map_view = MapView.new()
	map_view.game = game
	map_view.set_anchors_preset(Control.PRESET_FULL_RECT)
	map_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	map_view.visible = false
	play.add_child(map_view)


# --- Panels ---------------------------------------------------------------

func blocking() -> bool:
	return backdrop.visible or debug_open()


func debug_open() -> bool:
	return debug_panel != null and debug_panel.visible


func toggle_debug() -> void:
	if not game.is_server():
		toast("Only the host can use the debug panel.")
		return
	if debug_panel == null:
		debug_panel = DebugPanel.new()
		debug_panel.game = game
		debug_panel.visible = false
		root.add_child(debug_panel)
	debug_panel.visible = not debug_panel.visible
	_captured_once = false
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if debug_panel.visible else Input.MOUSE_MODE_CAPTURED


func reset_debug() -> void:
	if debug_panel:
		debug_panel.queue_free()
		debug_panel = null


func show_phase() -> void:
	get_tree().paused = false
	paused = false
	map_open = false
	map_view.seen.clear()
	play.visible = game.phase == Game.Phase.PLAY
	match game.phase:
		Game.Phase.MENU: _menu()
		Game.Phase.PLAY: _resume()
		Game.Phase.SHOP: _shop()
		Game.Phase.OVER: _over()


func refresh() -> void:
	if game.phase == Game.Phase.SHOP:
		_shop()


func _open(tint: Color) -> void:
	for c in panel_box.get_children():
		panel_box.remove_child(c)
		c.queue_free()
	backdrop.color = tint
	backdrop.visible = true
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _title(text: String, size := 44) -> void:
	var l := _label(panel_box, size, Art.BRASS, text)
	l.add_theme_font_override("font", title_font)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER


func _text(text: String, size := 18, colour := Art.FOAM) -> Label:
	var l := _label(panel_box, size, colour, text)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = 620
	return l


func _button(parent: Control, text: String, action: Callable, on := true) -> Button:
	var b := Button.new()
	b.text = text
	b.disabled = not on
	b.custom_minimum_size = Vector2(0, 46)
	b.pressed.connect(func() -> void:
		game.sfx.ui("click")
		action.call())
	parent.add_child(b)
	return b


func _menu() -> void:
	_open(Color("071a1e"))
	_title("Slackwater", 78)
	_text("The Hotel Meridian surfaces for one night. Haul its valuables to the winch, meet the quota, and get back to the bell before the tide does.", 20) \
		.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_button(panel_box, "Dive alone", game.play_solo).grab_focus()
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	panel_box.add_child(row)
	var field := LineEdit.new()
	field.text = _address
	field.placeholder_text = "Crew server address"
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(field)
	_button(row, "Join a crew", func() -> void:
		_address = field.text
		var err := game.join(field.text)
		toast("Connecting…" if err == OK else "That address does not work."))
	if not OS.has_feature("web"): # a browser page cannot accept connections
		_button(row, "Host a crew", func() -> void:
			if game.host() != OK:
				toast("Port %d is already in use." % Game.PORT))
	_controls()


func _controls() -> void:
	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 22)
	grid.add_theme_constant_override("v_separation", 6)
	panel_box.add_child(grid)
	for pair: Array in [["WASD", "Move"], ["Mouse or arrows", "Look"], ["Left button", "Tether loot or sled"], ["Right button", "Throw"],
			["Wheel", "Reel in or out"], ["E", "Winch and bell"], ["Shift", "Sprint (loud)"], ["C", "Crouch (silent)"],
			["F", "Lamp"], ["G", "Flare"], ["Q", "Tumble, stand up"], ["1, 2, 3", "Weapon belt"],
			["Right button", "Attack (armed)"], ["B", "Debug panel"], ["Tab or M", "Map"], ["Esc or P", "Pause"]]:
		_label(grid, 16, Art.BRASS, pair[0])
		_label(grid, 16, Art.FOAM, pair[1]).custom_minimum_size.x = 170


func _resume() -> void:
	backdrop.visible = false
	paused = false
	get_tree().paused = false
	_captured_once = false
	if DisplayServer.get_name() != "headless" and not game.dedicated:
		get_viewport().gui_release_focus()
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _pause() -> void:
	paused = true
	get_tree().paused = not game.online() # a crew cannot stop the tide
	_open(Color(0.02, 0.08, 0.1, 0.75))
	_title("Paused" if not game.online() else "Menu")
	_button(panel_box, "Back to the dive", _resume).grab_focus()
	var row := HBoxContainer.new()
	panel_box.add_child(row)
	_label(row, 18, Art.FOAM, "Look speed").custom_minimum_size.x = 130
	_slider(row, 0.0008, 0.006, game.sensitivity, func(v: float) -> void: game.sensitivity = v)
	row = HBoxContainer.new()
	panel_box.add_child(row)
	_label(row, 18, Art.FOAM, "Volume").custom_minimum_size.x = 130
	_slider(row, 0.0, 1.0, db_to_linear(AudioServer.get_bus_volume_db(0)), func(v: float) -> void:
		AudioServer.set_bus_volume_db(0, linear_to_db(maxf(v, 0.0001))))
	_controls()
	_button(panel_box, "Abandon the run", func() -> void: game.to_menu())


func _slider(parent: Control, lo: float, hi: float, now: float, action: Callable) -> void:
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = (hi - lo) / 100.0
	s.value = now
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	s.value_changed.connect(action)
	parent.add_child(s)


func _shop() -> void:
	_open(Color("071a1e"))
	_title("Dockside chandlery")
	var line2 := ""
	if not game.armory.is_empty():
		line2 = "\nWaiting by the bell: " + ", ".join(game.armory.map(func(a: Array) -> String: return a[0])) + "."
	_text(("Your share was $%d. The purse holds $%d and %d flare%s. Everything here is for the whole crew." \
		% [shop_pay, game.money, game.flares, "" if game.flares == 1 else "s"]) + line2)
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 12)
	grid.add_theme_constant_override("v_separation", 10)
	panel_box.add_child(grid)
	for u: String in Game.UPGRADES:
		var d: Array = Game.UPGRADES[u]
		var consumable := u in ["flare", "medkit"]
		var maxed: bool = not consumable and game.level_of(u) >= d[3]
		var line := "%s%s  $%d\n%s" % [d[0], "" if consumable else " (%d)" % game.level_of(u), game.price(u), d[1]]
		if maxed:
			line = "%s\nFully fitted" % d[0]
		var b := _button(grid, line, func() -> void: game.to_server(game.req_buy, [u]), not maxed and game.money >= game.price(u))
		b.custom_minimum_size = Vector2(300, 60)
	for w: String in Weapon.ARMS:
		var a: Array = Weapon.ARMS[w]
		var b := _button(grid, "%s  $%d\n%s" % [w, a[5], a[8]], func() -> void: game.to_server(game.req_buy, [w]), game.money >= int(a[5]))
		b.custom_minimum_size = Vector2(300, 60)
	_button(panel_box, "Dive to floor %d" % game.depth, func() -> void: game.to_server(game.req_next, [])).grab_focus()


func _over() -> void:
	_open(Color(0.12, 0.03, 0.05, 0.86))
	_title("Lost with all hands")
	_text(game.over_text, 20).horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_button(panel_box, "Dive again", func() -> void: game.to_server(game.req_next, [])).grab_focus()
	_button(panel_box, "Main menu", func() -> void: game.to_menu())


# --- Feedback -------------------------------------------------------------

func toast(text: String) -> void:
	toast_label.text = text
	_toast_time = 4.5


func hurt_flash() -> void:
	flash.color.a = 0.45


func popup(text: String, pos: Vector3, colour := Color("ff8d7a")) -> void:
	var l := Label3D.new()
	l.text = text
	l.position = pos + Vector3(0, 0.4, 0)
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	l.pixel_size = 0.004
	l.font = body_font
	l.font_size = 48
	l.modulate = colour
	game.add_child(l)
	var t := game.create_tween()
	t.tween_property(l, "position:y", pos.y + 1.1, 0.9)
	t.parallel().tween_property(l, "modulate:a", 0.0, 0.9).set_ease(Tween.EASE_IN)
	t.tween_callback(l.queue_free)


func _input(event: InputEvent) -> void:
	if game.phase != Game.Phase.PLAY:
		return
	if event.is_action_pressed("debug") and not paused:
		toggle_debug()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("pause") and debug_open():
		toggle_debug()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("pause"):
		if paused:
			_resume()
		else:
			_pause()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("map") and not paused:
		map_open = not map_open
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed and not paused and not debug_open() \
			and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED and DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED # retried from a real click, as browsers require


func _process(delta: float) -> void:
	_toast_time -= delta
	toast_label.modulate.a = clampf(_toast_time, 0.0, 1.0)
	flash.color.a = move_toward(flash.color.a, 0.0, delta)
	if game.phase != Game.Phase.PLAY or game.level == null:
		return
	# Esc in a browser frees the mouse without telling the game: treat that as pause.
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_captured_once = true
	elif _captured_once and not paused and not debug_open():
		_pause()
	map_view.visible = map_open and not paused
	_update_play()


func _update_play() -> void:
	var p := game.me()
	if p == null:
		return
	hp_bar.max_value = game.max_hp()
	hp_bar.value = p.hp
	st_bar.max_value = game.max_stamina()
	st_bar.value = p.stamina
	status.text = "Health %d    Flares %d%s" % [p.hp, game.flares, "" if p.lamp_on else "    Lamp off"]
	purse.text = "Hauled $%d\nPurse $%d" % [game.delivered, game.money]
	var slots: Array = game.belts.get(p.peer, [[], [], []])
	var names := PackedStringArray()
	for i in 3:
		names.append("%d  %s" % [i + 1, "%s (%d)" % slots[i] if not slots[i].is_empty() else "empty"])
	belt.text = "      ".join(names)
	tide_bar.max_value = 2.4
	tide_bar.value = game.tide
	tide_label.text = "Tide %.1f m" % game.tide
	tide_label.modulate = Art.CORAL if game.tide > 1.0 else Color.WHITE
	var winches := game.level.winches.size()
	if game.quota_met():
		objective.text = "Floor %d: quota met\nReturn to the diving bell and press E" % game.depth
	else:
		objective.text = "Floor %d: winch %d of %d\nOn the pad: $%d of $%d" % [game.depth, game.winch_index + 1, winches, game.pad_value(), game.quota]
	for i in winches:
		var l: Label3D = game.level.winch_labels[i]
		if i < game.winch_index:
			l.text = "SPENT"
			l.modulate = Color("6f9a97")
		elif i == game.winch_index:
			l.text = "$%d / $%d" % [game.pad_value(), game.quota] if game.quota > 0 else "EXTRA $%d" % game.pad_value()
		else:
			l.text = "NOT YET"
	if p.dead:
		item_label.text = "Your helmet can still be carried to the winch or bell.\nClick to follow another diver."
		return
	var l: Loot = game.loot.get(p.grab_id)
	if l == null:
		var hit := p.aim()
		if hit and hit.collider is Loot:
			l = hit.collider
	cross.modulate = Art.BRASS if l else Color(1, 1, 1, 0.6)
	if l == null:
		item_label.text = _use_hint(p)
	elif l.is_weapon:
		var uses := "%s, %d left" % [l.kind, l.full_value]
		item_label.text = uses + ("\nRight button attacks, left button drops" if p.grab_id == l.id else "\nLeft button picks it up")
	elif l.kind in Loot.CLUTTER:
		item_label.text = "%s\nWorthless. Good for hitting things" % l.kind
	elif l.is_sled:
		item_label.text = "Salvage sled\n$%d aboard" % game.sled.contents_value()
	elif l.owner_peer:
		item_label.text = "Diver helmet\nCarry it to the winch or bell"
	else:
		item_label.text = "%s  $%d\n%s" % [l.kind, l.value, _weight(l.mass)]


func _weight(m: float) -> String:
	var lift := game.strength() / 9.8
	return "Light" if m < lift * 0.35 else ("Heavy" if m < lift * 0.85 else "Too heavy to lift alone: drag it")


func _use_hint(p: Player) -> String:
	if p.global_position.distance_to(Vector3(1.75, 0, 1.45)) < 2.4:
		return "E  Raise the bell" if game.quota_met() else ""
	if game.winch_index < game.level.winches.size() \
			and p.global_position.distance_to(game.level.winches[game.winch_index].position + Vector3(1.75, 0, 1.45)) < 2.4:
		return "E  Run the winch"
	return ""


class MapView extends Control:
	var game: Game
	var seen := {}

	func _process(_d: float) -> void:
		var p := game.me()
		if p and game.level:
			var c := Level.cell_of(p.global_position)
			if game.level.rooms.has(c):
				seen[c] = true
		if visible:
			queue_redraw()

	func _draw() -> void:
		if game.level == null:
			return
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.02, 0.09, 0.1, 0.82))
		var s := 62.0
		var lo := Vector2.INF
		var hi := -Vector2.INF
		for c: Vector2i in game.level.rooms:
			lo = lo.min(Vector2(c))
			hi = hi.max(Vector2(c))
		s = minf(s, minf(size.x * 0.8 / (hi.x - lo.x + 1), size.y * 0.74 / (hi.y - lo.y + 1)))
		var o := size * 0.5 - (lo + hi) * 0.5 * s
		for c: Vector2i in seen:
			for n: Vector2i in game.level.links[c]:
				draw_line(o + Vector2(c) * s, o + (Vector2(c) + Vector2(n - c) * 0.6) * s, Color("2f8a86"), s * 0.28)
		for c: Vector2i in seen:
			var kind: String = game.level.rooms[c]
			var col := Color("2f8a86")
			if kind == "bell":
				col = Art.BRASS
			elif kind == "winch":
				col = Art.CORAL
			draw_rect(Rect2(o + Vector2(c) * s - Vector2.ONE * s * 0.42, Vector2.ONE * s * 0.84), col)
			draw_string(ThemeDB.fallback_font, o + Vector2(c) * s + Vector2(-s * 0.36, s * 0.34), kind, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Art.INK)
		var sp := game.sled.global_position
		if seen.has(Level.cell_of(sp)):
			draw_rect(Rect2(o + Vector2(sp.x, sp.z) / Level.CELL * s - Vector2(4, 5), Vector2(8, 10)), Art.INK)
		for p: Player in game.players.values():
			if p.dead:
				continue
			var at := o + Vector2(p.global_position.x, p.global_position.z) / Level.CELL * s
			draw_circle(at, 6.0, Color.WHITE if p.local else Color("ffc9a8"))
			draw_line(at, at + Vector2(-sin(p.yaw), -cos(p.yaw)) * 14.0, Color.WHITE, 3.0)
		draw_string(ThemeDB.fallback_font, Vector2(28, size.y - 28), "Gold: bell   Coral: winch   Dark box: sled   Tab closes the map", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Art.FOAM)
