extends RefCounted
## Accessibility (#37): minimum font size, text scale, colorblind palettes with a
## non-color bid/ask cue, gamepad remapping with conflict handling, and settings
## persistence. Every test restores the global InputMap / Palette / locale it
## touches and writes only under a temp directory, never the real user://.

const TMP_ROOT := "user://test_tmp"
var _counter: int = 0


func _store() -> SaveStore:
	_counter += 1
	return SaveStore.new("%s/a11y_%d_%d" % [TMP_ROOT, Time.get_ticks_usec(), _counter])


func _cleanup(store: SaveStore) -> void:
	load("res://tests/test_save_load.gd")._rm_rf(store.dir)
	DirAccess.remove_absolute(TMP_ROOT)


func _reset_globals() -> void:
	InputRemap.apply(InputRemap.defaults())
	Palette.set_current(Palette.DEFAULT)
	Loc.set_locale(Loc.LOCALE_EN)


func _scene(scale: float = 1.0) -> Node:
	var scene = load("res://scenes/main.tscn").instantiate()
	scene.initialize_systems(RunController.new(null, 84))
	scene._resolve_child_nodes()
	scene._build_readouts()
	scene.settings.text_scale = scale
	scene.apply_text_scale()
	return scene


func _labels(node: Node) -> Array:
	var out: Array = []
	if node is Label:
		out.append(node)
	for c in node.get_children():
		out.append_array(_labels(c))
	return out


func _btn(index: int) -> InputEventJoypadButton:
	var e := InputEventJoypadButton.new()
	e.button_index = index
	e.pressed = true
	return e


func _key(code: int) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = code
	e.pressed = true
	return e


func _act(name: String) -> InputEventAction:
	var e := InputEventAction.new()
	e.action = name
	e.pressed = true
	return e


# --- Minimum text size ---

func test_no_label_is_smaller_than_the_deck_verified_minimum() -> String:
	var bad: Array = []
	var seen := 0
	for scale in AccessibilitySettings.TEXT_SCALES:
		var scene := _scene(scale)
		for l in _labels(scene.hud_container):
			seen += 1
			var fs: int = l.get_theme_font_size("font_size")
			if fs < AccessibilitySettings.MIN_FONT_SIZE:
				bad.append("%s at %.2fx: %d px" % [l.get_path(), scale, fs])
		for px in [scene.scaled_size(MainScene.MAP_FONT_SIZE)]:
			if px < AccessibilitySettings.MIN_FONT_SIZE:
				bad.append("drawn text %d px at %.2fx" % [px, scale])
		scene.free()
	if seen < 30:
		return "audit saw only %d labels" % seen
	return "ok" if bad.is_empty() else "text below %d px: %s" % [AccessibilitySettings.MIN_FONT_SIZE, str(bad)]


func test_no_font_size_literal_below_the_minimum_in_source() -> String:
	var re := RegEx.create_from_string("(?:font_size\"\\s*,\\s*|kit\\.label\\([^\\n]*?ROLE_\\w+,\\s*|_make_label\\([^\\n]*,\\s*|draw_string\\([^\\n]*,\\s*-1,\\s*|FONT_SIZE\\s*:\\s*int\\s*=\\s*)(\\d+)")
	var bad: Array = []
	var matches := 0
	for d in ["res://ui", "res://scenes"]:
		for f in DirAccess.open(d).get_files():
			if not f.ends_with(".gd"):
				continue
			for m in re.search_all(FileAccess.get_file_as_string(d.path_join(f))):
				matches += 1
				if int(m.get_string(1)) < AccessibilitySettings.MIN_FONT_SIZE:
					bad.append("%s: %s" % [f, m.get_string(0)])
	if matches < 8:
		return "source scan found only %d font sizes; the regex is stale" % matches
	return "ok" if bad.is_empty() else str(bad)


func test_text_scale_multiplies_every_label_and_keeps_100_percent_geometry() -> String:
	var scene := _scene(1.0)
	var base_sizes: Array = []
	for l in scene.text_labels():
		base_sizes.append(l.get_theme_font_size("font_size"))
	var title_y: float = scene._ticket["title"].position.y
	scene.settings.text_scale = 1.3
	scene.apply_text_scale()
	var i := 0
	var err := ""
	for l in scene.text_labels():
		var want: int = int(round(float(base_sizes[i]) * 1.3))
		if l.get_theme_font_size("font_size") != want:
			err = "%s: %d, wanted %d" % [l.get_path(), l.get_theme_font_size("font_size"), want]
		i += 1
	scene.settings.text_scale = 1.0
	scene.apply_text_scale()
	var back_ok: bool = is_equal_approx(scene._ticket["title"].position.y, title_y) and scene.wordmark_label.get_theme_font_size("font_size") == 22
	scene.free()
	if err != "":
		return err
	return "ok" if back_ok else "100% did not restore the original layout"


func test_labels_fit_at_every_text_scale() -> String:
	var fit = load("res://tests/test_i18n_fit.gd").new()
	var report: Array = []
	for scale in AccessibilitySettings.TEXT_SCALES:
		Loc.set_locale(Loc.LOCALE_EN)
		var scene := _scene(scale)
		var f: Array = fit.findings(scene)
		scene.free()
		if not f.is_empty():
			report.append("%.2fx: %s" % [scale, "\n  ".join(PackedStringArray(f))])
	return "ok" if report.is_empty() else "overflow at larger text: %s" % "\n".join(PackedStringArray(report))


func test_settings_screen_text_fits_at_every_text_scale() -> String:
	var fit = load("res://tests/test_i18n_fit.gd").new()
	var report: Array = []
	for scale in AccessibilitySettings.TEXT_SCALES:
		var scene := _scene(scale)
		var menu: SettingsMenu = scene.settings_menu
		menu.open()
		# Walk the cursor over every row; each page must fit the modal.
		for i in menu.rows().size():
			menu.cursor = i
			scene._refresh_readouts()
			for l in _labels(scene.settings_view):
				if l.visible:
					report.append_array(fit.overflow_of("settings[row %d @%.2f] %s" % [i, scale, l.name], l, l.text, l.size, scene.settings_view.size))
		scene.free()
	return "ok" if report.is_empty() else str(report.slice(0, 6))


# --- Palettes ---

func test_palette_switch_changes_the_ladder_colors() -> String:
	var scene := _scene()
	scene.loop.set_tab(M0Loop.Tab.MARKET)
	scene._refresh_readouts()
	var seen: Dictionary = {}
	for id in Palette.CHOICES:
		scene.settings.set_palette(id)
		scene._refresh_readouts()
		var swatches: Array = []
		for row in scene._ladder["rows"]:
			if row["tag"].visible:
				swatches.append(row["tag"].fill)
		if swatches.size() < 2:
			scene.free()
			_reset_globals()
			return "no ladder swatches under %s" % id
		var ask: Color = swatches[0]
		var bid: Color = swatches[swatches.size() - 1]
		if ask != Palette.ask_color(id) or bid != Palette.bid_color(id):
			scene.free()
			_reset_globals()
			return "%s swatches %s/%s do not match the palette" % [id, ask, bid]
		seen[id] = [ask, bid]
	scene.free()
	_reset_globals()
	for id in [Palette.DEUTERANOPIA, Palette.PROTANOPIA]:
		if seen[id][0] == seen[Palette.DEFAULT][0] or seen[id][1] == seen[Palette.DEFAULT][1]:
			return "%s did not change a ladder color" % id
	return "ok"


func test_every_palette_separates_bid_from_ask_by_hue_or_lightness() -> String:
	for id in Palette.CHOICES:
		var a: Color = Palette.ask_color(id)
		var b: Color = Palette.bid_color(id)
		var dist: float = Vector3(a.r - b.r, a.g - b.g, a.b - b.b).length()
		if dist < 0.4:
			return "%s bid/ask only %.2f apart" % [id, dist]
	# The colorblind sets must not rely on a red/green split: bid is blue, ask is not green or red-dominant.
	for id in [Palette.DEUTERANOPIA, Palette.PROTANOPIA]:
		var b: Color = Palette.bid_color(id)
		if not (b.b > b.r and b.b > b.g * 0.9):
			return "%s bid is not blue" % id
	return "ok"


func test_bid_and_ask_keep_a_non_color_cue_in_every_palette() -> String:
	var scene := _scene()
	scene.loop.set_tab(M0Loop.Tab.MARKET)
	var err := ""
	for id in Palette.CHOICES:
		scene.settings.set_palette(id)
		scene._refresh_readouts()
		var side: String = scene.panel_text(scene.sidebar_panel)
		var board: String = scene.panel_text(scene.market_modal)
		var asks := 0
		var bids := 0
		for line in side.split("\n"):
			var t: String = line.strip_edges().trim_prefix(">").strip_edges()
			if t.contains("ASK"):
				asks += 1
				if not t.begins_with(Palette.ASK_GLYPH + " ASK"):
					err = "%s: ask row has no glyph: '%s'" % [id, line]
			if t.contains("BID"):
				bids += 1
				if not t.begins_with(Palette.BID_GLYPH + " BID"):
					err = "%s: bid row has no glyph: '%s'" % [id, line]
		if asks == 0 or bids == 0:
			err = "%s: ladder lacks ask or bid rows" % id
		if not board.contains(Palette.BID_GLYPH + " BID") or not board.contains(Palette.ASK_GLYPH + " ASK"):
			err = "%s: market board lacks the bid/ask glyphs" % id
	scene.free()
	_reset_globals()
	return "ok" if err == "" else err


# --- Remapping ---

func test_rebinding_changes_the_input_map() -> String:
	var s := AccessibilitySettings.new()
	var r: Dictionary = s.rebind("m0_speed", _btn(15))
	var pads: Array = []
	for ev in InputMap.action_get_events("m0_speed"):
		if ev is InputEventJoypadButton:
			pads.append(ev.button_index)
	var key_r: Dictionary = s.rebind("m0_speed", _key(KEY_T))
	var keys: Array = []
	for ev in InputMap.action_get_events("m0_speed"):
		if ev is InputEventKey:
			keys.append(ev.physical_keycode)
	_reset_globals()
	if not bool(r["ok"]) or pads != [15]:
		return "pad rebind failed: %s %s" % [str(r), str(pads)]
	if not bool(key_r["ok"]) or keys != [KEY_T]:
		return "key rebind failed: %s" % str(keys)
	return "ok"


func test_a_rebound_action_fires_from_its_new_button_only() -> String:
	var s := AccessibilitySettings.new()
	s.rebind("m0_speed", _btn(15))
	var new_ev := _btn(15)
	var old_ev := _btn(JOY_BUTTON_Y)
	var fires_new: bool = new_ev.is_action("m0_speed")
	var fires_old: bool = old_ev.is_action("m0_speed")
	_reset_globals()
	return "ok" if fires_new and not fires_old else "new %s, old %s" % [fires_new, fires_old]


func test_rebinding_leaves_stick_axes_alone() -> String:
	var before := 0
	for ev in InputMap.action_get_events("m0_up"):
		before += 1 if ev is InputEventJoypadMotion else 0
	var s := AccessibilitySettings.new()
	s.rebind("m0_up", _btn(15))
	var after := 0
	for ev in InputMap.action_get_events("m0_up"):
		after += 1 if ev is InputEventJoypadMotion else 0
	_reset_globals()
	return "ok" if before == after else "stick events %d -> %d" % [before, after]


func test_conflict_swaps_the_two_actions() -> String:
	var s := AccessibilitySettings.new()
	var speed_btn: int = int(s.bindings["m0_speed"]["joy"][0])
	var pause_btn: int = int(s.bindings["m0_pause"]["joy"][0])
	var r: Dictionary = s.rebind("m0_speed", _btn(pause_btn))
	var err := ""
	if not bool(r["ok"]) or str(r["swapped_with"]) != "m0_pause":
		err = "no swap: %s" % str(r)
	elif s.bindings["m0_speed"]["joy"] != [pause_btn] or s.bindings["m0_pause"]["joy"] != [speed_btn]:
		err = "swap wrong: speed %s pause %s" % [str(s.bindings["m0_speed"]["joy"]), str(s.bindings["m0_pause"]["joy"])]
	elif not _btn(speed_btn).is_action("m0_pause") or _btn(speed_btn).is_action("m0_speed"):
		err = "InputMap not swapped"
	elif InputMap.action_has_event("m0_speed", _btn(pause_btn)) == false:
		err = "speed lost its button"
	_reset_globals()
	return "ok" if err == "" else err


func test_no_input_is_ever_bound_to_two_actions_after_rebinds() -> String:
	var s := AccessibilitySettings.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for i in 60:
		var a: String = InputRemap.actions()[rng.randi() % InputRemap.actions().size()]
		if rng.randi() % 2 == 0:
			s.rebind(a, _btn(rng.randi_range(0, 3) + (9 if rng.randi() % 2 == 0 else 0)))
		else:
			s.rebind(a, _key(KEY_A + rng.randi() % 8))
	var owners: Dictionary = {}
	var err := ""
	for a in InputRemap.actions():
		for slot in ["joy", "key"]:
			var seen_here: Array = []
			for c in s.bindings[a][slot]:
				var k: String = "%s:%d" % [slot, c]
				if seen_here.has(k):
					err = "%s has %s twice" % [a, k]
				seen_here.append(k)
				if owners.has(k) and owners[k] != a:
					err = "%s bound to %s and %s" % [k, owners[k], a]
				owners[k] = a
	var live := InputRemap.capture()
	_reset_globals()
	if err == "" and live != s.bindings:
		err = "InputMap and settings disagree"
	return "ok" if err == "" else err


func test_refuses_when_a_swap_would_leave_the_other_action_bare() -> String:
	var s := AccessibilitySettings.new()
	# Strip m0_speed's key so it has nothing to give, then try to take m0_pause's key.
	s.bindings["m0_speed"]["key"] = []
	var pause_key: int = int(s.bindings["m0_pause"]["key"][0])
	var before: Dictionary = s.bindings.duplicate(true)
	var r: Dictionary = s.rebind("m0_speed", _key(pause_key))
	var same: bool = s.bindings == before
	_reset_globals()
	if bool(r["ok"]) or not same:
		return "should have refused without changing anything: %s" % str(r)
	return "ok" if str(r["message"][0]) == "SET_MSG_REFUSED" else "no refusal message: %s" % str(r["message"])


func test_reserved_inputs_cannot_be_bound() -> String:
	var s := AccessibilitySettings.new()
	for ev in [_btn(JOY_BUTTON_BACK), _key(KEY_ESCAPE), _key(KEY_F1)]:
		var r: Dictionary = s.rebind("m0_speed", ev)
		if bool(r["ok"]) or str(r["message"][0]) != "SET_MSG_RESERVED":
			_reset_globals()
			return "reserved input accepted: %s" % InputRemap.describe(ev)
	var r2: Dictionary = s.rebind("m0_speed", InputEventMouseButton.new())
	_reset_globals()
	return "ok" if not bool(r2["ok"]) else "mouse button accepted"


func test_reset_restores_defaults() -> String:
	var s := AccessibilitySettings.new()
	var shipped: Dictionary = InputRemap.defaults()
	s.rebind("m0_speed", _btn(15))
	s.rebind("m0_pause", _key(KEY_T))
	s.set_text_scale(1.3)
	s.set_palette(Palette.PROTANOPIA)
	s.reset_defaults()
	var live := InputRemap.capture()
	var err := ""
	if s.bindings != shipped or live != shipped:
		err = "bindings not restored"
	elif s.text_scale != 1.0 or s.palette != Palette.DEFAULT or Palette.current() != Palette.DEFAULT:
		err = "scale or palette not restored"
	_reset_globals()
	return "ok" if err == "" else err


# --- Persistence ---

func test_settings_round_trip_through_settings_json() -> String:
	var store := _store()
	var s := AccessibilitySettings.new()
	s.rebind("m0_speed", _btn(15))
	s.rebind("m0_tab_next", _key(KEY_T))
	s.set_text_scale(1.15)
	s.set_palette(Palette.DEUTERANOPIA)
	s.set_crt_filter(true)
	# LOCALE_PSEUDO is QA-only (excluded from release Loc.CHOICES); saving it sanitizes to LOCALE_EN on load.
	s.set_locale(Loc.LOCALE_PSEUDO)
	var err: Error = s.save(store)
	_reset_globals()  # as if the game restarted
	var err_msg := ""
	if err != OK or not FileAccess.file_exists(store.dir.path_join("settings.json")):
		err_msg = "settings.json not written (%d)" % err
	else:
		var loaded := AccessibilitySettings.load_from(store)
		loaded.apply_all()
		var speed_pads: Array = []
		for ev in InputMap.action_get_events("m0_speed"):
			if ev is InputEventJoypadButton:
				speed_pads.append(ev.button_index)
		if loaded.text_scale != 1.15 or loaded.palette != Palette.DEUTERANOPIA or not loaded.crt_filter or loaded.locale != Loc.LOCALE_EN:
			err_msg = "scalars lost: %s" % str(loaded.to_dict())
		elif loaded.bindings != s.bindings:
			err_msg = "bindings lost"
		elif speed_pads != [15] or Palette.current() != Palette.DEUTERANOPIA or Loc.current() != Loc.LOCALE_EN:
			err_msg = "load did not reach InputMap/Palette/Loc: %s" % str(speed_pads)
		elif not InputMap.action_has_event("m0_tab_next", _key(KEY_T)):
			err_msg = "key binding not live"
	_reset_globals()
	_cleanup(store)
	return "ok" if err_msg == "" else err_msg


func test_settings_load_survives_missing_corrupt_and_hostile_files() -> String:
	var store := _store()
	var plain := AccessibilitySettings.load_from(store)
	if plain.text_scale != 1.0 or plain.bindings != InputRemap.defaults():
		return "missing file should give defaults"
	var hostile := {"text_scale": 9.0, "palette": "neon", "locale": "xx",
		"bindings": {"m0_speed": {"joy": ["a", 3.0, null], "key": "oops"}, "not_an_action": {"joy": [1]}, "m0_up": 5}}
	store.save_settings(hostile)
	var s := AccessibilitySettings.load_from(store)
	var err := ""
	if s.text_scale != 1.0 or s.palette != Palette.DEFAULT or s.locale != Loc.LOCALE_EN:
		err = "bad scalars not defaulted: %s" % str(s.to_dict())
	elif s.bindings["m0_speed"]["joy"] != [3] or s.bindings["m0_speed"]["key"] != []:
		err = "bad binding entries not cleaned: %s" % str(s.bindings["m0_speed"])
	elif s.bindings.has("not_an_action") or s.bindings["m0_up"] != InputRemap.defaults()["m0_up"]:
		err = "unknown action kept or bad entry not defaulted"
	var f := FileAccess.open(store.settings_path(), FileAccess.WRITE)
	f.store_string("{ not json")
	f.close()
	if err == "" and AccessibilitySettings.load_from(store).text_scale != 1.0:
		err = "corrupt file should give defaults"
	_cleanup(store)
	return "ok" if err == "" else err


func test_settings_write_is_atomic_and_stays_in_the_given_directory() -> String:
	var store := _store()
	var s := AccessibilitySettings.new()
	s.set_text_scale(1.3)
	s.save(store)
	store.simulate_write_failure = true
	s.set_text_scale(1.0)
	var fail: Error = s.save(store)
	store.simulate_write_failure = false
	var kept := AccessibilitySettings.load_from(store).text_scale
	var tmp_left := FileAccess.file_exists(store.settings_path() + SaveStore.TMP_SUFFIX)
	var in_dir: bool = store.settings_path().begins_with(store.dir) and not store.dir.begins_with("user://saves")
	_cleanup(store)
	if fail == OK or kept != 1.3 or tmp_left:
		return "failed write damaged the file (err %d, kept %s, tmp %s)" % [fail, kept, tmp_left]
	return "ok" if in_dir else "test store not isolated from user://saves"


func test_main_saves_settings_changes_and_reloads_them() -> String:
	var store := _store()
	var scene := _scene()
	scene.enable_persistence(store)
	scene.settings.set_text_scale(1.3)
	scene.settings.set_palette(Palette.PROTANOPIA)
	scene.settings.rebind("m0_speed", _btn(15))
	_reset_globals()
	var scene2 := _scene()
	scene2.enable_persistence(store)
	var err := ""
	if scene2.settings.text_scale != 1.3 or Palette.current() != Palette.PROTANOPIA:
		err = "scale/palette not reloaded"
	elif scene2.wordmark_label.get_theme_font_size("font_size") != 29:
		err = "scale not applied on load: %d" % scene2.wordmark_label.get_theme_font_size("font_size")
	elif not InputMap.action_has_event("m0_speed", _btn(15)):
		err = "binding not reloaded into the InputMap"
	scene.free()
	scene2.free()
	_reset_globals()
	_cleanup(store)
	return "ok" if err == "" else err


# --- Settings screen ---

func test_settings_screen_opens_with_view_and_is_fully_gamepad_navigable() -> String:
	var scene := _scene()
	if not scene.handle_input(_btn(JOY_BUTTON_BACK)) or not scene.settings_menu.is_open:
		scene.free()
		return "View did not open the settings screen"
	var menu: SettingsMenu = scene.settings_menu
	var n: int = menu.rows().size()
	# D-pad down walks every row and wraps.
	for i in n:
		scene.handle_input(_act("ui_down"))
	var wrapped: bool = menu.cursor == 0
	# Left/right on the first row steps the text scale.
	scene.handle_input(_act("ui_right"))
	var stepped: bool = scene.settings.text_scale == 1.15
	# Down to Colors, A cycles it.
	scene.handle_input(_act("ui_down"))
	scene.handle_input(_act("ui_accept"))
	var cycled: bool = scene.settings.palette == Palette.DEUTERANOPIA
	# The left stick works too, once per push.
	var stick := InputEventJoypadMotion.new()
	stick.axis = JOY_AXIS_LEFT_Y
	stick.axis_value = 1.0
	scene.handle_input(stick)
	scene.handle_input(stick)
	var stick_moved: bool = menu.cursor == 2
	var release := InputEventJoypadMotion.new()
	release.axis = JOY_AXIS_LEFT_Y
	release.axis_value = 0.0
	scene.handle_input(release)
	# B closes.
	scene.handle_input(_act("ui_cancel"))
	var closed: bool = not menu.is_open
	scene.free()
	_reset_globals()
	if not wrapped:
		return "cursor did not wrap over %d rows" % n
	if not stepped or not cycled:
		return "left/right or A did not change values (scale %s, palette %s)" % [stepped, cycled]
	if not stick_moved:
		return "stick did not move the cursor once per push (cursor %d)" % menu.cursor
	return "ok" if closed else "B did not close the screen"


func test_rebinding_from_the_screen_with_a_pad_button() -> String:
	var scene := _scene()
	scene.handle_input(_btn(JOY_BUTTON_BACK))
	var menu: SettingsMenu = scene.settings_menu
	var row := -1
	for i in menu.rows().size():
		if menu.rows()[i].get("action", "") == "m0_speed":
			row = i
	menu.cursor = row
	scene.handle_input(_act("ui_accept"))
	var listening: bool = menu.listening_action == "m0_speed"
	var text_listening: String = menu.text()
	# The press arrives while listening: it is captured, not treated as navigation.
	scene.handle_input(_btn(15))
	var done: bool = menu.listening_action == "" and scene.settings.bindings["m0_speed"]["joy"] == [15]
	# Listen again; View cancels without changing anything.
	scene.handle_input(_act("ui_accept"))
	scene.handle_input(_btn(JOY_BUTTON_BACK))
	var cancelled: bool = menu.listening_action == "" and menu.is_open and scene.settings.bindings["m0_speed"]["joy"] == [15]
	# A key works as well.
	scene.handle_input(_act("ui_accept"))
	scene.handle_input(_key(KEY_T))
	var keyed: bool = scene.settings.bindings["m0_speed"]["key"] == [KEY_T]
	scene.free()
	_reset_globals()
	if not listening or not text_listening.contains(Loc.t("SET_LISTENING")):
		return "A did not start listening"
	if not done:
		return "button not captured"
	if not cancelled:
		return "View did not cancel the rebind"
	return "ok" if keyed else "key not captured"


func test_settings_screen_freezes_the_sim_and_swallows_game_input() -> String:
	var scene := _scene()
	var before: int = scene.controller.sim_clock.total_ticks
	scene.handle_input(_btn(JOY_BUTTON_BACK))
	var tab_before: int = scene.loop.tab
	var swallowed: bool = scene.handle_input(_btn(JOY_BUTTON_RIGHT_SHOULDER))
	scene._process(1.0)
	var frozen: bool = scene.controller.sim_clock.total_ticks == before
	var same_tab: bool = scene.loop.tab == tab_before
	scene.free()
	_reset_globals()
	if not swallowed or not same_tab:
		return "game input leaked through the open settings screen"
	return "ok" if frozen else "sim advanced behind the settings screen"


func test_every_remappable_action_has_a_row_and_a_translated_name() -> String:
	var rows: Dictionary = load("res://tests/test_localization.gd").csv_rows()
	var menu := SettingsMenu.new()
	var listed: Array = []
	for r in menu.rows():
		if r["kind"] == SettingsMenu.Row.ACTION:
			listed.append(r["action"])
	if listed != M0Loop.ALL_ACTIONS:
		return "rows %s do not match the m0 actions" % str(listed)
	for a in listed:
		if not rows.has("SET_ACT_" + a.trim_prefix("m0_").to_upper()):
			return "no name for %s" % a
	return "ok"


func test_sidebar_scrolls_instead_of_truncating_when_larger_text_overflows_it() -> String:
	var scene := _scene(1.3)
	var deck: CrisisDeck = scene.loop.crisis_deck
	var actives: Array = []
	var uid := 900
	for def in deck.data["crises"]:
		var fx: Dictionary = def["effects"].duplicate()
		if str(def["kind"]) == "audit":
			fx = {"trade_cap_qty": int(fx["trade_cap_qty"]), "fee_bps": int(fx["fee_max_bps"])}
		if str(def["kind"]) == "collapse":
			fx["margin_call_bps"] = int(fx.get("margin_call_bps", 150))
		actives.append({"uid": uid, "id": str(def["id"]), "kind": str(def["kind"]), "tier": str(def["tier"]), "name": str(def["name"]), "text": str(def["headline"]),
			"band": "high", "station": "mars", "commodity": "MACHINERY", "started_round": 1, "expires_round": 9, "rounds": 5, "effects": fx})
		uid += 1
	deck.active = actives
	scene._refresh_readouts()
	var notes: Dictionary = scene._card["notes"]["view"]
	var overflow: float = scene.scroll_overflow(notes)
	var starts: float = MainScene.marquee_offset(0.0, overflow)
	var ends: float = MainScene.marquee_offset(1000.0 * 0.0 + MainScene.SIDEBAR_DWELL_TOP + overflow / MainScene.SIDEBAR_SCROLL_SPEED + 0.5, overflow)
	scene._scroll_t = MainScene.SIDEBAR_DWELL_TOP + overflow / MainScene.SIDEBAR_SCROLL_SPEED + 0.5
	scene._refresh_readouts()
	# The notes step by whole entries, so the last step is the first entry top at or past the
	# overflow (every line below it in view), not the raw overflow.
	var end_y: float = -(notes["content"] as Control).position.y
	var reaches_end: bool = end_y >= overflow - 0.01 and end_y < overflow + 40.0
	scene.free()
	_reset_globals()
	if overflow <= 0.0:
		return "five crises at 130%% should overflow the desk notes view, got %.0f" % overflow
	if starts != 0.0 or not is_equal_approx(ends, overflow) or not reaches_end:
		return "marquee does not run from the top (%.1f) to the last line (%.1f of %.1f)" % [starts, ends, overflow]
	return "ok"


func test_nothing_scrolls_at_100_percent() -> String:
	var scene := _scene(1.0)
	scene._refresh_readouts()
	var notes: Dictionary = scene._card["notes"]["view"]
	var none: bool = scene.scroll_overflow(notes) == 0.0 and (notes["content"] as Control).position.y == 0.0
	scene.free()
	return "ok" if none else "sidebar scrolls at 100%"


func test_modal_art_clip_map_label_visibility_and_ticket_130_clearance() -> String:
	var scene := _scene(1.3)
	var art_tex: TextureRect = scene._res["art_tex"]
	if not art_tex.clip_contents or art_tex.texture_filter != CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS:
		scene.free()
		return "ModalArtTexture must set clip_contents=true and TEXTURE_FILTER_LINEAR_WITH_MIPMAPS"
	# Verify map_label hides on Market and Fleet tabs so BoardPanel/FleetPanel never collide.
	scene.loop.set_tab(M0Loop.Tab.MAP)
	scene._refresh_readouts()
	var vis_map: bool = scene.map_label.visible
	scene.loop.set_tab(M0Loop.Tab.MARKET)
	scene._refresh_readouts()
	var vis_mkt: bool = scene.map_label.visible
	scene.loop.set_tab(M0Loop.Tab.FLEET)
	scene._refresh_readouts()
	var vis_flt: bool = scene.map_label.visible
	if not vis_map or vis_mkt or vis_flt:
		scene.free()
		return "map_label visibility wrong: map=%s market=%s fleet=%s" % [str(vis_map), str(vis_mkt), str(vis_flt)]
	# Verify TicketStockValue/TicketHoldValue stay above bottom pad prompts and inside 264px at 130%.
	scene.loop.set_tab(M0Loop.Tab.MARKET)
	Loc.set_locale(Loc.LOCALE_PSEUDO)
	scene._refresh_readouts()
	var stock_v: Label = scene._ticket["stock_v"]
	var hold_v: Label = scene._ticket["hold_v"]
	var prompts_arr: Array = scene._ticket["prompts"]
	var min_prompt_y: float = scene.ticket_panel.size.y
	for pr_node in prompts_arr:
		var ctrl := pr_node as Control
		if ctrl.visible:
			min_prompt_y = minf(min_prompt_y, ctrl.position.y)
	var stock_bottom: float = stock_v.position.y + stock_v.size.y
	var hold_bottom: float = hold_v.position.y + hold_v.size.y
	var panel_h: float = scene.ticket_panel.size.y
	Loc.set_locale(Loc.LOCALE_EN)
	scene.free()
	if not is_equal_approx(panel_h, 264.0):
		return "TicketPanel height changed from 264.0 to %.1f" % panel_h
	if stock_bottom > min_prompt_y or hold_bottom > min_prompt_y:
		return "Ticket stock/hold (%.1f / %.1f) collide with bottom prompts (%.1f)" % [stock_bottom, hold_bottom, min_prompt_y]
	return "ok"


func test_rebind_swap_never_leaks_reserved_escape_to_other_action() -> String:
	var s := AccessibilitySettings.new()
	var ch11_key: int = int(s.bindings["m0_chapter11"]["key"][0])
	var r: Dictionary = s.rebind("m0_cancel", _key(ch11_key))
	var ch11_keys_after: Array = s.bindings["m0_chapter11"]["key"].duplicate()
	var cancel_keys_after: Array = s.bindings["m0_cancel"]["key"].duplicate()
	var ch11_has_esc_in_map: bool = InputMap.action_has_event("m0_chapter11", _key(KEY_ESCAPE))

	# If m0_cancel only held KEY_ESCAPE, swapping onto a bound key must be refused.
	var only_esc: Dictionary = InputRemap.defaults()
	only_esc["m0_cancel"]["key"] = [KEY_ESCAPE]
	var r_refused: Dictionary = InputRemap.rebind(only_esc, "m0_cancel", _key(KEY_X))
	var refused_unchanged: bool = r_refused["bindings"] == only_esc
	_reset_globals()

	if not bool(r["ok"]) or str(r["swapped_with"]) != "m0_chapter11":
		return "expected swap with m0_chapter11, got %s" % str(r)
	if ch11_keys_after.has(KEY_ESCAPE) or ch11_has_esc_in_map:
		return "KEY_ESCAPE leaked onto m0_chapter11: %s (in InputMap: %s)" % [str(ch11_keys_after), str(ch11_has_esc_in_map)]
	if cancel_keys_after != [ch11_key] or not ch11_keys_after.has(KEY_BACKSPACE):
		return "unexpected swap result: cancel=%s ch11=%s" % [str(cancel_keys_after), str(ch11_keys_after)]
	if bool(r_refused["ok"]) or str(r_refused["message"][0]) != "SET_MSG_REFUSED" or not refused_unchanged:
		return "escape-only swap should have been refused without changes: %s" % str(r_refused)
	return "ok"


func test_sanitize_strips_leaked_reserved_codes_from_non_settings_actions() -> String:
	var raw := {
		"m0_chapter11": {"joy": [JOY_BUTTON_BACK, JOY_BUTTON_X], "key": [KEY_ESCAPE, KEY_F1, KEY_X]},
		"m0_cancel": {"joy": [JOY_BUTTON_BACK, JOY_BUTTON_B], "key": [KEY_ESCAPE, KEY_F1, KEY_BACKSPACE]},
	}
	var clean: Dictionary = InputRemap.sanitize(raw)
	if clean["m0_chapter11"]["joy"] != [JOY_BUTTON_X] or clean["m0_chapter11"]["key"] != [KEY_X]:
		return "m0_chapter11 kept leaked reserved codes: %s" % str(clean["m0_chapter11"])
	if clean["m0_cancel"]["joy"] != [JOY_BUTTON_B] or clean["m0_cancel"]["key"] != [KEY_ESCAPE, KEY_BACKSPACE]:
		return "m0_cancel sanitized wrong: %s" % str(clean["m0_cancel"])
	return "ok"


func test_project_action_has_readable_joy_name() -> String:
	if not InputRemap.JOY_NAMES.has(16):
		return "InputRemap.JOY_NAMES missing button 16 (m0_project)"
	var label: String = InputRemap.code_label(InputRemap.SLOT_JOY, 16)
	var txt: String = InputRemap.binding_text(InputRemap.defaults()[M0Loop.ACT_PROJECT], M0Loop.ACT_PROJECT)
	if label == "Btn16" or txt.contains("Btn16") or not txt.contains(label):
		return "m0_project joy name not readable: label='%s' text='%s'" % [label, txt]
	return "ok"


func test_ux_prompts_tags_crisis_summary_and_modal_mouse() -> String:
	var scene := _scene(1.0)
	var rc: RunController = scene.controller
	var lp: M0Loop = scene.loop
	# 1. On Tab.MAP with active_station == docked_at: no Depart, no Back.
	lp.set_tab(M0Loop.Tab.MAP)
	scene.hud.set_station(rc.docked_at)
	var map_same: Array = scene.prompts()
	for p in map_same:
		if str(p[1]) == scene.tr("HUD_PROMPT_DEPART") or str(p[1]) == scene.tr("HUD_PROMPT_BACK"):
			scene.free()
			return "lying MAP prompt when docked at active station: %s" % str(map_same)
	# Picking another station shows Depart, still no Back.
	scene.hud.set_station("ceres")
	var map_other: Array = scene.prompts()
	var has_depart: bool = false
	for p in map_other:
		if str(p[1]) == scene.tr("HUD_PROMPT_DEPART"):
			has_depart = true
		if str(p[1]) == scene.tr("HUD_PROMPT_BACK"):
			scene.free()
			return "Back prompt leaked on Tab.MAP: %s" % str(map_other)
	if not has_depart:
		scene.free()
		return "Depart prompt missing on Tab.MAP when another station is selected: %s" % str(map_other)
	# 2. On Tab.FLEET: (A) Fit lives in FleetPanel footer rather than Order Ticket.
	lp.set_tab(M0Loop.Tab.FLEET)
	rc.cr = 100000
	lp.upgrade_cursor = 0
	var fleet_fit: Array = scene.prompts()
	for p in fleet_fit:
		if str(p[0]) == "A":
			scene.free()
			return "Tab.FLEET (A) prompt should live in FleetPanel footer, not Order Ticket: %s" % str(fleet_fit)
	var fp_info: Array = FleetPanelView.footer_prompt(rc, lp)
	if fp_info.size() < 2 or str(fp_info[1]) != "Fit":
		scene.free()
		return "expected (A) Fit in FleetPanel footer when affordable, got %s" % str(fp_info)
	# 3. Crisis PROFITEER tag shows +25% PRICE instead of Acknowledge.
	var deck: CrisisDeck = lp.crisis_deck
	var shortage_def: Dictionary = {}
	for d in deck.data["crises"]:
		if str(d["id"]) == "localized_shortage":
			shortage_def = d
			break
	deck.active = [{"uid": 10, "id": "localized_shortage", "kind": "shortage", "tier": "early", "name": "Localized Shortage", "text": "Shortage", "band": "low", "station": "mars", "commodity": "MACHINERY", "started_round": 1, "expires_round": 5, "rounds": 4, "effects": shortage_def["effects"].duplicate()}]
	deck.awaiting_ack = [10]
	lp.overlay_state = M0Loop.OVERLAY_CRISIS
	var cm: Dictionary = scene._crisis_model()
	var prof_tag: String = ""
	for r in cm["rows"]:
		if str(r.get("name", "")) == scene.tr("CRISIS_ACT_PROFITEER"):
			prof_tag = str(r.get("tag", ""))
	if prof_tag != "+25% PRICE":
		scene.free()
		return "expected PROFITEER tag '+25%% PRICE', got '%s'" % prof_tag
	# 4. SUM_SEV_FILINGS omitted when filings == 0.
	lp.overlay_state = M0Loop.OVERLAY_COLLAPSED
	lp.collapse_phase = M0Loop.PHASE_SUMMARY
	var sm: Dictionary = scene._summary_model()
	for r in sm["rows"]:
		if str(r.get("kind", "")) == "kv" and str(r.get("key", "")).begins_with("FILINGS"):
			scene.free()
			return "SUM_SEV_FILINGS row leaked with 0 filings: %s" % str(sm["rows"])
	# 5. DeskNotes stays populated behind Chapter 11 modal.
	lp.overlay_state = M0Loop.OVERLAY_CHAPTER_11
	var ch11_notes: Array = scene._card_notes()
	if ch11_notes.is_empty():
		scene.free()
		return "DeskNotes empty behind Chapter 11 modal"
	# 6. Favorable board tag PIPELINE (YOURS) / AUCTION / NEEDED is not colored RUST_DARK.
	lp.overlay_state = M0Loop.OVERLAY_NONE
	deck.active = []
	deck.awaiting_ack = []
	rc.world = Barons.for_new_run()
	lp.market.set_world(rc.world)
	rc.world.state("ares_heavy").holder = Takeover.PLAYER
	rc.docked_at = "mars"
	scene.hud.set_station("mars")
	lp.set_tab(M0Loop.Tab.MARKET)
	scene._refresh_readouts()
	var found_yours_good: bool = false
	for row in scene._board["rows"]:
		var chip: HudKit.Plate = row["chip"]
		var lbl: Label = chip.get_meta("text")
		if chip.visible and lbl.text == scene.tr("TAG_PIPELINE_YOURS"):
			if chip.fill == HudTheme.RUST_DARK:
				scene.free()
				return "favorable tag PIPELINE (YOURS) colored RUST_DARK"
			found_yours_good = true
	if not found_yours_good:
		scene.free()
		return "did not find PIPELINE (YOURS) chip on Mars board"
	# 7. Header PadView stays visible at 1.3x pseudo.
	Loc.set_locale(Loc.LOCALE_PSEUDO)
	scene.settings.text_scale = 1.3
	scene.apply_text_scale()
	var pv_vis: bool = (scene._hdr["view"] as CanvasItem).visible
	Loc.set_locale(Loc.LOCALE_EN)
	# 8. ResolutionPanel footer mouse click advances modal.
	scene.settings.text_scale = 1.0
	scene.apply_text_scale()
	lp.overlay_state = M0Loop.OVERLAY_COLLAPSED
	lp.collapse_phase = M0Loop.PHASE_SUMMARY
	scene._refresh_readouts()
	var clicked_footer: bool = false
	for entry in scene._res_action_rects:
		if str(entry["action"]) == M0Loop.ACT_SUBMIT:
			clicked_footer = scene.handle_resolution_mouse_click((entry["rect"] as Rect2).get_center())
			break
	var moved_to_perks: bool = clicked_footer and lp.collapse_phase == M0Loop.PHASE_PERKS
	scene.free()
	if not pv_vis:
		return "PadView menu prompt hidden at 1.3x pseudo"
	if not moved_to_perks:
		return "clicking ResolutionPanel footer Submit did not advance to PHASE_PERKS"
	return "ok"


func test_salvage_overlay_shows_resolution_focus_bar() -> String:
	var scene := _scene(1.0)
	var lp: M0Loop = scene.loop
	lp.pending_salvage = {"station": "mars", "round": 3, "key": "mars:3"}
	lp.overlay_state = M0Loop.OVERLAY_SALVAGE
	lp.salvage_cursor = 0
	scene._refresh_readouts()
	var vis0: bool = scene.resolution_modal.visible and scene.resolution_focus_bar.visible
	lp.salvage_cursor = 1
	scene._refresh_readouts()
	var vis1: bool = scene.resolution_focus_bar.visible
	scene.free()
	if not vis0:
		return "resolution_focus_bar must be visible on OVERLAY_SALVAGE cursor=0"
	if not vis1:
		return "resolution_focus_bar must stay visible on OVERLAY_SALVAGE cursor=1"
	return "ok"


func test_input_mode_switching_and_dynamic_prompt_labels() -> String:
	InputRemap.active_mode = InputRemap.InputMode.GAMEPAD
	var bad: Array[String] = []

	# Noise events must not flip mode.
	var tiny_move := InputEventMouseMotion.new()
	tiny_move.relative = Vector2(3.0, 4.0)  # len=5 <= 6
	if InputRemap.note_event(tiny_move) or InputRemap.active_mode != InputRemap.InputMode.GAMEPAD:
		bad.append("mouse motion <=6px should not flip to KB+M")
	var tiny_axis := InputEventJoypadMotion.new()
	tiny_axis.axis = JOY_AXIS_LEFT_X
	tiny_axis.axis_value = 0.25
	if InputRemap.note_event(tiny_axis) or InputRemap.active_mode != InputRemap.InputMode.GAMEPAD:
		bad.append("joy axis <=0.35 should not flip")

	# Real mouse motion >6px flips to KB+M; repeating returns false.
	var big_move := InputEventMouseMotion.new()
	big_move.relative = Vector2(7.0, 0.0)
	if not InputRemap.note_event(big_move) or InputRemap.active_mode != InputRemap.InputMode.KEYBOARD_MOUSE:
		bad.append("mouse motion >6px should flip to KB+M")
	if InputRemap.note_event(big_move):
		bad.append("duplicate KB+M event should return false")

	# Big joy axis >0.35 flips back to GAMEPAD.
	var big_axis := InputEventJoypadMotion.new()
	big_axis.axis = JOY_AXIS_RIGHT_X
	big_axis.axis_value = -0.5
	if not InputRemap.note_event(big_axis) or InputRemap.active_mode != InputRemap.InputMode.GAMEPAD:
		bad.append("joy axis >0.35 should flip back to GAMEPAD")

	# Key press flips to KB+M; joy button flips back to GAMEPAD.
	if not InputRemap.note_event(_key(KEY_Q)) or InputRemap.active_mode != InputRemap.InputMode.KEYBOARD_MOUSE:
		bad.append("key press should flip to KB+M")
	if not InputRemap.note_event(_btn(JOY_BUTTON_A)) or InputRemap.active_mode != InputRemap.InputMode.GAMEPAD:
		bad.append("joy button should flip back to GAMEPAD")

	# Prompt labels per mode.
	var want_gp := {
		M0Loop.ACT_TAB_PREV: "LB",
		M0Loop.ACT_TAB_NEXT: "RB",
		InputRemap.ACT_SETTINGS: "VIEW",
		M0Loop.ACT_PAUSE: "Start",
		M0Loop.ACT_SUBMIT: "A",
		M0Loop.ACT_CANCEL: "B",
		M0Loop.ACT_STATION_PREV: "LT",
		M0Loop.ACT_STATION_NEXT: "RT",
		"commodity": "R-STICK",
		"dpad": "D-PAD",
	}
	var want_kb := {
		M0Loop.ACT_TAB_PREV: "Q",
		M0Loop.ACT_TAB_NEXT: "E",
		InputRemap.ACT_SETTINGS: "Esc",
		M0Loop.ACT_PAUSE: "Space",
		M0Loop.ACT_SUBMIT: "Enter",
		M0Loop.ACT_CANCEL: "Esc",
		M0Loop.ACT_STATION_PREV: "[",
		M0Loop.ACT_STATION_NEXT: "]",
		M0Loop.ACT_COMMODITY_PREV: ",",
		M0Loop.ACT_COMMODITY_NEXT: ".",
		"commodity": ",/.",
		"dpad": "Arrows",
		M0Loop.ACT_LOCALE: "Alt+L",
	}
	for a in want_gp:
		var got: String = InputRemap.prompt_label(a, InputRemap.InputMode.GAMEPAD)
		if got != str(want_gp[a]):
			bad.append("GP %s='%s' want '%s'" % [a, got, want_gp[a]])
	for a in want_kb:
		var got: String = InputRemap.prompt_label(a, InputRemap.InputMode.KEYBOARD_MOUSE)
		if got != str(want_kb[a]):
			bad.append("KB %s='%s' want '%s'" % [a, got, want_kb[a]])

	# Verify dynamic HUD/Modal/Settings/Onboarding refresh on mode flip.
	var scene := _scene(1.0)
	scene.enable_onboarding()
	scene.loop.set_tab(M0Loop.Tab.MARKET)
	scene.onboarding._active = "tabs"
	scene._onb_hold = "tabs"
	InputRemap.active_mode = InputRemap.InputMode.KEYBOARD_MOUSE
	scene._on_input_mode_changed()
	if (scene._hdr["lb"] as Label).text != "Q" or (scene._hdr["rb"] as Label).text != "E":
		bad.append("header tabs did not switch to Q/E")
	var view_btn_lbl: Label = (scene._hdr["view"] as Control).get_meta("btn")
	if view_btn_lbl.text != "Esc":
		bad.append("header view glyph did not switch to Esc: '%s'" % view_btn_lbl.text)
	var lt_lbl: Label = (scene._ticket["lt"] as Control).get_meta("btn")
	var rt_lbl: Label = (scene._ticket["rt"] as Control).get_meta("btn")
	if lt_lbl.text != "[" or rt_lbl.text != "]":
		bad.append("ticket LT/RT did not switch to [/]: '%s'/'%s'" % [lt_lbl.text, rt_lbl.text])
	if (scene._ladder["hint"] as Label).text != "‹ ,/. ›":
		bad.append("ladder hint did not switch to '‹ ,/. ›': '%s'" % (scene._ladder["hint"] as Label).text)
	if (scene._board["hint"] as Label).text != "‹ ,/. ›":
		bad.append("board hint did not switch to '‹ ,/. ›': '%s'" % (scene._board["hint"] as Label).text)
	if not (scene._board["foot"] as Label).text.contains("Arrows") or not (scene._board["foot"] as Label).text.contains("Esc"):
		bad.append("board footer did not switch to KB+M: '%s'" % (scene._board["foot"] as Label).text)
	if not scene.settings_menu.footer_text().contains("Arrows") or not scene.settings_menu.footer_text().contains("Enter"):
		bad.append("settings footer did not switch to KB+M: '%s'" % scene.settings_menu.footer_text())
	var kb_notes: Array = scene._onb_notes()
	if kb_notes.size() < 2 or not str(kb_notes[1]["text"]).begins_with("Enter:") or not str(kb_notes[kb_notes.size() - 1]["text"]).begins_with("Esc:"):
		bad.append("onboarding notes did not switch to Enter/Esc: %s" % str(kb_notes))
	var kb_prompts: Array = scene.prompts()
	if kb_prompts.is_empty() or str(kb_prompts[0][0]) != "Enter":
		bad.append("ticket prompts did not switch to Enter: %s" % str(kb_prompts))
	if ModalController.action_for_pad_glyph("Enter") != M0Loop.ACT_SUBMIT or ModalController.action_for_pad_glyph("Esc") != M0Loop.ACT_CANCEL:
		bad.append("action_for_pad_glyph failed for KB+M labels")
	scene.loop.sleep_pause_active = true
	scene.controller.sim_clock.pause()
	scene._refresh_sleep()
	if not scene.sleep_label.text.contains("Space"):
		bad.append("sleep banner did not switch to Space: '%s'" % scene.sleep_label.text)
	scene.free()

	InputRemap.active_mode = InputRemap.InputMode.GAMEPAD
	return "ok" if bad.is_empty() else "; ".join(PackedStringArray(bad))


func test_sleep_modal_mouse_click_and_paused_speed_chip_wcag() -> String:
	Loc.set_locale(Loc.LOCALE_EN)
	InputRemap.active_mode = InputRemap.InputMode.KEYBOARD_MOUSE
	var scene := _scene(1.0)
	var bad: Array[String] = []

	scene.controller.sim_clock.resume()
	scene.loop.handle_wake("system_suspend")
	scene._refresh_readouts()
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = scene.sleep_modal.position + scene.sleep_modal.size * 0.5
	if not scene.handle_input(click) or scene.controller.sim_clock.paused:
		bad.append("clicking sleep_modal did not resume via ACT_PAUSE")

	# Verify paused SPEED chip remains readable and single-line at 1.3x pseudo.
	Loc.set_locale(Loc.LOCALE_PSEUDO)
	scene.settings.text_scale = 1.3
	scene.apply_text_scale()
	scene.controller.sim_clock.set_paused(true)
	scene._refresh_readouts()
	for c in (scene.chrome_view.hdr["chips"] as Array):
		if str(c["key"]) == "SPEED":
			var plate: HudKit.Plate = c["plate"]
			var cap: Label = c["label"]
			var val: Label = c["value"]
			var r_cap: float = HudTheme.contrast(cap.get_theme_color("font_color"), plate.fill)
			var r_val: float = HudTheme.contrast(val.get_theme_color("font_color"), plate.fill)
			if plate.fill != HudTheme.OCHRE or r_cap < HudTheme.MIN_TEXT_CONTRAST or r_val < HudTheme.MIN_TEXT_CONTRAST:
				bad.append("paused SPEED chip WCAG failed (fill=%s cap=%.2f val=%.2f)" % [str(plate.fill), r_cap, r_val])
			if cap.autowrap_mode != TextServer.AUTOWRAP_OFF:
				bad.append("paused SPEED label wrapped unexpectedly at 1.3x pseudo")
			break

	Loc.set_locale(Loc.LOCALE_EN)
	InputRemap.active_mode = InputRemap.InputMode.GAMEPAD
	scene.free()
	return "ok" if bad.is_empty() else "; ".join(PackedStringArray(bad))


func test_rebound_m0_action_is_not_hijacked_by_hardcoded_shortcuts() -> String:
	var scene := _scene(1.0)
	var rc: RunController = scene.controller
	var lp: M0Loop = scene.loop
	rc.cr = 30000
	rc.cargo = {"MACHINERY": 20, "FUEL": 20}
	var desk := Piracy.new(true)
	desk.record_fenced_lot("t-rebind-fence", "FOOD", 5, 1, "surrender", "mars", "ceres")
	rc.fenced_lots = desk.export_fenced_lots()
	var bad: Array[String] = []

	# 1. Default KEY_R (m0_speed) on Tab.FLEET cycles speed instead of triggering ACT_REPAIR_HULL.
	lp.set_tab(M0Loop.Tab.FLEET)
	rc.ships[0]["hull_pct"] = 80
	var speed0: int = rc.sim_clock.speed
	var ok_r: bool = lp.handle_input(_key(KEY_R))
	if not ok_r or rc.sim_clock.speed == speed0 or int(rc.ships[0]["hull_pct"]) != 80:
		bad.append("default KEY_R on FLEET hijacked m0_speed (ok=%s speed=%d->%d hp=%d)" % [str(ok_r), speed0, rc.sim_clock.speed, int(rc.ships[0]["hull_pct"])])

	# 2. Rebinding m0_speed onto hardcoded shortcut keys wins over the fallbacks.
	var s := AccessibilitySettings.new()
	for entry in [
		[KEY_I, M0Loop.Tab.MAP, "mars"],
		[KEY_N, M0Loop.Tab.FLEET, "mars"],
		[KEY_M, M0Loop.Tab.FLEET, "mars"],
		[KEY_K, M0Loop.Tab.MAP, "ceres"],
		[KEY_O, M0Loop.Tab.MAP, "mars"],
		[KEY_V, M0Loop.Tab.MAP, "mars"],
		[KEY_T, M0Loop.Tab.MAP, "mars"],
		[KEY_U, M0Loop.Tab.MAP, "mars"],
	]:
		var kcode: int = int(entry[0])
		var tgt_tab: int = int(entry[1])
		var dock_st: String = str(entry[2])
		InputRemap.apply(InputRemap.defaults())
		s.bindings = InputRemap.defaults()
		var rebind_res: Dictionary = s.rebind(M0Loop.ACT_SPEED, _key(kcode))
		if not bool(rebind_res.get("ok", false)):
			bad.append("rebind m0_speed to key %d failed: %s" % [kcode, str(rebind_res)])
			continue
		lp.dock_at(dock_st)
		lp.set_tab(tgt_tab as M0Loop.Tab)
		lp.insurance_enabled = false
		lp.escort_enabled = false
		var before_spd: int = rc.sim_clock.speed
		var wingmen_before: int = rc.wingman_count()
		var food_before: int = int(rc.cargo.get("FOOD", 0))
		var ok_k: bool = lp.handle_input(_key(kcode))
		if not ok_k or rc.sim_clock.speed == before_spd:
			bad.append("rebound m0_speed on key %d did not cycle speed (ok=%s spd=%d->%d)" % [kcode, str(ok_k), before_spd, rc.sim_clock.speed])
		if lp.insurance_enabled or lp.escort_enabled or rc.wingman_count() != wingmen_before or int(rc.cargo.get("FOOD", 0)) != food_before:
			bad.append("hardcoded shortcut leaked on rebound key %d" % kcode)

	# 3. Rebinding m0_escort (MAP-only) to KEY_N must not fall through to ACT_BUY_WINGMAN on FLEET.
	InputRemap.apply(InputRemap.defaults())
	s.bindings = InputRemap.defaults()
	s.rebind(M0Loop.ACT_TOGGLE_ESCORT, _key(KEY_N))
	lp.dock_at("mars")
	lp.set_tab(M0Loop.Tab.FLEET)
	var wm0: int = rc.wingman_count()
	var ok_esc_n: bool = lp.handle_input(_key(KEY_N))
	if ok_esc_n or rc.wingman_count() != wm0:
		bad.append("MAP-only m0_escort rebound to KEY_N leaked into ACT_BUY_WINGMAN on FLEET")

	# 4. Unbound hardcoded shortcut returns false (does not swallow) when refused.
	InputRemap.apply(InputRemap.defaults())
	lp.set_tab(M0Loop.Tab.FLEET)
	rc.cr = 0
	var ok_refused: bool = lp.handle_input(_key(KEY_N))
	if ok_refused:
		bad.append("refused hardcoded KEY_N returned true instead of false")

	_reset_globals()
	scene.free()
	return "ok" if bad.is_empty() else "; ".join(PackedStringArray(bad))


func test_crt_colorblind_palette_forces_neutral_phosphor_tint() -> String:
	var scene := _scene(1.0)
	var bad: Array[String] = []
	var mat: ShaderMaterial = scene._crt_material
	scene.set_crt_enabled(true)
	scene.set_crt_preset(MainScene.CRT_PRESET_AMBER_P1)
	var amber_tint: Color = mat.get_shader_parameter("phosphor_tint")
	if not amber_tint.is_equal_approx(MainScene.CRT_PRESET_TINTS[MainScene.CRT_PRESET_AMBER_P1]):
		bad.append("DEFAULT palette AMBER_P1 tint mismatch: %s" % str(amber_tint))

	scene.settings.set_palette(Palette.DEUTERANOPIA)
	var d_tint: Color = mat.get_shader_parameter("phosphor_tint")
	if not d_tint.is_equal_approx(Color(1.0, 1.0, 1.0, 1.0)):
		bad.append("DEUTERANOPIA tint expected white, got %s" % str(d_tint))

	scene.set_crt_preset(MainScene.CRT_PRESET_GREEN_P31)
	var preset_cb_tint: Color = mat.get_shader_parameter("phosphor_tint")
	if not preset_cb_tint.is_equal_approx(Color(1.0, 1.0, 1.0, 1.0)):
		bad.append("set_crt_preset while DEUTERANOPIA leaked tint: %s" % str(preset_cb_tint))

	scene.settings.set_palette(Palette.PROTANOPIA)
	scene.set_crt_enabled(true)
	var p_tint: Color = mat.get_shader_parameter("phosphor_tint")
	if not p_tint.is_equal_approx(Color(1.0, 1.0, 1.0, 1.0)):
		bad.append("PROTANOPIA tint expected white, got %s" % str(p_tint))

	scene.settings.set_palette(Palette.DEFAULT)
	var restored_tint: Color = mat.get_shader_parameter("phosphor_tint")
	if not restored_tint.is_equal_approx(MainScene.CRT_PRESET_TINTS[MainScene.CRT_PRESET_GREEN_P31]):
		bad.append("exiting colorblind palette did not restore GREEN_P31 tint: %s" % str(restored_tint))

	_reset_globals()
	scene.free()
	return "ok" if bad.is_empty() else "; ".join(PackedStringArray(bad))
