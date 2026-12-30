extends RefCounted
## The settings screen as HudKit cards (#193): the SettingsMenu row model the view draws
## (row_parts, footer_text) and the SettingsView layout over it. Headless: the view is
## built on a HudKit with no scene, and its nodes are measured where they sit.


func _menu() -> SettingsMenu:
	var m := SettingsMenu.new(AccessibilitySettings.new())
	m.open()
	return m


func _row_of(m: SettingsMenu, kind: int) -> int:
	for i in m.rows().size():
		if int(m.rows()[i]["kind"]) == kind:
			return i
	return -1


func _view(m: SettingsMenu, p_size: Vector2 = Vector2(840.0, 460.0)) -> SettingsView:
	var v := SettingsView.new()
	v.setup(m, HudKit.new(), p_size)
	return v


func _prefs_count(m: SettingsMenu) -> int:
	var n: int = 0
	for i in m.rows().size():
		if str(m.row_parts(i)["section"]) == "prefs":
			n += 1
	return n


func test_row_parts_kind_per_row() -> String:
	var m := _menu()
	var expect: Dictionary = {
		SettingsMenu.Row.SCALE: "choice",
		SettingsMenu.Row.PALETTE: "choice",
		SettingsMenu.Row.LANGUAGE: "choice",
		SettingsMenu.Row.CRT: "toggle",
		SettingsMenu.Row.ALERT_VOLUME: "slider",
		SettingsMenu.Row.ALERT_MUTE: "toggle",
		SettingsMenu.Row.REDUCED_MOTION: "toggle",
		SettingsMenu.Row.TUTORIAL: "toggle",
		SettingsMenu.Row.ACTION: "binding",
		SettingsMenu.Row.RESET: "button",
		SettingsMenu.Row.CLOSE: "button",
	}
	var seen: Dictionary = {}
	for i in m.rows().size():
		var kind: int = int(m.rows()[i]["kind"])
		var part: Dictionary = m.row_parts(i)
		seen[kind] = true
		if str(part["kind"]) != str(expect[kind]):
			return "row %d (kind %d) is %s, expected %s" % [i, kind, part["kind"], expect[kind]]
		var section: String = "prefs" if kind <= SettingsMenu.Row.TUTORIAL else ("controls" if kind == SettingsMenu.Row.ACTION else "footer")
		if str(part["section"]) != section:
			return "row %d section %s, expected %s" % [i, part["section"], section]
	if seen.size() != expect.size():
		return "not every Row kind was covered"
	return "ok"


func test_text_size_is_a_three_step_choice() -> String:
	var m := _menu()
	var scale_row: int = _row_of(m, SettingsMenu.Row.SCALE)
	m.cursor = scale_row
	var before: Dictionary = m.row_parts(scale_row)
	if str(before["kind"]) != "choice" or str(before["value"]) != "100%":
		return "text size starts as %s %s, expected choice 100%%" % [before["kind"], before["value"]]
	m._change(1)
	if str(m.row_parts(scale_row)["value"]) != "115%":
		return "text size after one step is %s, expected 115%%" % m.row_parts(scale_row)["value"]
	m._change(1)
	m._change(1)
	if str(m.row_parts(scale_row)["value"]) != "130%":
		return "text size at the top is %s, expected 130%%" % m.row_parts(scale_row)["value"]
	return "ok"


func test_alert_volume_slider_fraction_in_range_and_moves() -> String:
	var m := _menu()
	var vol_row: int = _row_of(m, SettingsMenu.Row.ALERT_VOLUME)
	m.cursor = vol_row
	m._change(-1)
	var part: Dictionary = m.row_parts(vol_row)
	var vol: float = float(part["fraction"])
	if str(part["kind"]) != "slider" or absf(vol - 0.9) > 0.001 or str(part["value"]) != "90%":
		return "alert volume row shows %s %s at %f" % [part["kind"], part["value"], vol]
	return "ok"


func test_close_row_uses_close_key() -> String:
	var m := _menu()
	var close_row: int = m.rows().size() - 1
	if str(m.row_parts(close_row)["label"]) != Loc.t("SET_CLOSE") or not m.text().contains(Loc.t("SET_CLOSE")):
		return "default close row is not Back to game"
	m.close_key = "SET_CLOSE_TITLE"
	if str(m.row_parts(close_row)["label"]) != Loc.t("SET_CLOSE_TITLE") or not m.text().contains(Loc.t("SET_CLOSE_TITLE")):
		return "close_key is not used by row_parts and text"
	return "ok"


func test_toggle_on_flips() -> String:
	var m := _menu()
	var crt: int = _row_of(m, SettingsMenu.Row.CRT)
	m.cursor = crt
	var before: bool = bool(m.row_parts(crt)["on"])
	m._activate()
	var after: bool = bool(m.row_parts(crt)["on"])
	if before == after:
		return "CRT toggle did not flip"
	if str(m.row_parts(crt)["value"]) != Loc.t("SET_ON"):
		return "CRT toggle value is %s, expected On" % m.row_parts(crt)["value"]
	return "ok"


func test_listening_action_shows_listen_prompt() -> String:
	var m := _menu()
	var act: int = _row_of(m, SettingsMenu.Row.ACTION)
	m.cursor = act
	m._activate()
	var part: Dictionary = m.row_parts(act)
	if str(part["value"]) != Loc.t("SET_LISTENING"):
		return "listening binding shows %s" % part["value"]
	if str(part["section"]) != "controls":
		return "action row is not in the controls section"
	return "ok"


func test_footer_text_is_the_last_line_of_text() -> String:
	var m := _menu()
	var last: String = m.text().split("\n")[-1]
	if m.footer_text() != last:
		return "idle footer %s != text last line %s" % [m.footer_text(), last]
	m.cursor = _row_of(m, SettingsMenu.Row.ACTION)
	m._activate()
	last = m.text().split("\n")[-1]
	if m.footer_text() != last or m.footer_text() != Loc.t("SET_LISTEN_HINT"):
		return "listening footer does not match text()"
	m.handle_event(_key_escape())
	m.cursor = _row_of(m, SettingsMenu.Row.RESET)
	m._activate()
	last = m.text().split("\n")[-1]
	if m.footer_text() != last or m.footer_text() == Loc.t("SET_HINT"):
		return "result footer does not match text()"
	return "ok"


func _key_escape() -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = KEY_ESCAPE
	e.physical_keycode = KEY_ESCAPE
	e.pressed = true
	return e


func test_view_has_one_row_node_per_prefs_row() -> String:
	var m := _menu()
	var v := _view(m)
	var hosts: Array = v.row_hosts(true)
	var expect: int = _prefs_count(m)
	if hosts.size() != expect or expect != 8:
		v.free()
		return "%d prefs row nodes for %d prefs rows" % [hosts.size(), expect]
	v.free()
	return "ok"


func test_focus_bar_follows_the_cursor() -> String:
	var m := _menu()
	var v := _view(m)
	m.move(1)
	v.refresh()
	var r: Rect2 = v.row_rect(m.cursor)
	var ok: bool = v.focus_visible() and r.size.y > 0.0 and v.focus_rect().position.is_equal_approx(r.position)
	var first_prefs: Rect2 = v.row_rect(0)
	var below: bool = r.position.y > first_prefs.position.y
	v.free()
	if not ok:
		return "focus bar is not on the cursor row (cursor %d)" % m.cursor
	if not below:
		return "cursor row 1 is not below row 0"
	return "ok"


func test_controls_window_keeps_the_last_action_visible() -> String:
	var m := _menu()
	var v := _view(m)
	var last_action: int = _row_of(m, SettingsMenu.Row.RESET) - 1
	m.cursor = last_action
	v.refresh()
	var win: Vector2i = v.control_window()
	var r: Rect2 = v.row_rect(last_action)
	var ok: bool = v.focus_visible() and r.size.y > 0.0 and r.position.x > v.size.x * 0.5
	var first_action: int = _row_of(m, SettingsMenu.Row.ACTION)
	var in_window: bool = win.x + win.y - 1 == last_action - first_action
	v.free()
	if win.y < 1:
		return "controls window shows no rows"
	if not ok:
		return "the last action row is not on screen (window %s)" % str(win)
	if not in_window:
		return "window %s does not end at the last action" % str(win)
	return "ok"


func test_view_footer_and_buttons_on_screen() -> String:
	var m := _menu()
	var v := _view(m)
	var reset: Rect2 = v.row_rect(_row_of(m, SettingsMenu.Row.RESET))
	var close: Rect2 = v.row_rect(_row_of(m, SettingsMenu.Row.CLOSE))
	var bottom: float = v.size.y
	v.free()
	if reset.size.x <= 0.0 or close.size.x <= 0.0:
		return "RESET or CLOSE is not laid out"
	if reset.end.x > close.position.x or close.end.y > bottom:
		return "buttons overlap or fall off the view"
	return "ok"


func test_controls_show_readable_axis_labels_for_triggers_and_rstick() -> String:
	var m := _menu()
	var want: Dictionary = {
		"m0_station_prev": "LT",
		"m0_station_next": "RT",
		"m0_commodity_prev": "R-Stick L",
		"m0_commodity_next": "R-Stick R",
	}
	var rows: Array = m.rows()
	var found: Dictionary = {}
	for i in rows.size():
		if int(rows[i]["kind"]) != SettingsMenu.Row.ACTION:
			continue
		var a: String = str(rows[i]["action"])
		var val: String = str(m.row_parts(i)["value"])
		if want.has(a):
			found[a] = val
			var pad_prefix: String = "%s %s" % [Loc.t("SET_PAD"), want[a]]
			if not val.begins_with(pad_prefix):
				return "%s rendered as '%s', expected prefix '%s'" % [a, val, pad_prefix]
			if val.contains("%s -" % Loc.t("SET_PAD")):
				return "%s fell back to 'Pad -': '%s'" % [a, val]
		elif a == "m0_locale":
			if not val.begins_with("%s -" % Loc.t("SET_PAD")):
				return "m0_locale should have no pad binding, got '%s'" % val
	if found.size() != want.size():
		return "missing axis actions: %s" % str(found)
	var lt_ev := InputEventJoypadMotion.new()
	lt_ev.axis = JOY_AXIS_TRIGGER_LEFT
	lt_ev.axis_value = 1.0
	var rx_ev := InputEventJoypadMotion.new()
	rx_ev.axis = JOY_AXIS_RIGHT_X
	rx_ev.axis_value = -1.0
	if InputRemap.describe(lt_ev) != "LT" or InputRemap.describe(rx_ev) != "R-Stick L":
		return "InputRemap.describe returned '%s' / '%s'" % [InputRemap.describe(lt_ev), InputRemap.describe(rx_ev)]
	# A rebound joypad button overrides the axis fallback text.
	var rebound: String = InputRemap.binding_text({"joy": [JOY_BUTTON_LEFT_SHOULDER], "key": [KEY_1]}, "m0_station_prev")
	if not rebound.begins_with("%s LB" % Loc.t("SET_PAD")):
		return "rebound joy button should override axis fallback, got '%s'" % rebound
	return "ok"


func _m0_act(action: String) -> InputEventAction:
	var e := InputEventAction.new()
	e.action = action
	e.pressed = true
	return e


func test_settings_menu_accepts_m0_actions_and_stick_flick_hysteresis() -> String:
	var m := _menu()
	m.handle_event(_m0_act(M0Loop.ACT_DOWN))
	if m.cursor != 1:
		return "M0Loop.ACT_DOWN did not move cursor to 1, got %d" % m.cursor
	m.handle_event(_m0_act(M0Loop.ACT_UP))
	if m.cursor != 0:
		return "M0Loop.ACT_UP did not move cursor to 0, got %d" % m.cursor
	m.handle_event(_m0_act(M0Loop.ACT_RIGHT))
	if absf(m.settings.text_scale - 1.15) > 0.001:
		return "M0Loop.ACT_RIGHT did not step text_scale to 1.15, got %f" % m.settings.text_scale
	m.handle_event(_m0_act(M0Loop.ACT_LEFT))
	if absf(m.settings.text_scale - 1.0) > 0.001:
		return "M0Loop.ACT_LEFT did not step text_scale back to 1.0, got %f" % m.settings.text_scale
	m.handle_event(_m0_act(M0Loop.ACT_SUBMIT))
	if absf(m.settings.text_scale - 1.15) > 0.001:
		return "M0Loop.ACT_SUBMIT did not activate scale row, got %f" % m.settings.text_scale

	# Stick flick directly from down (+0.8) to up (-0.8) and back to down (+0.8) without crossing 0.
	var down := InputEventJoypadMotion.new()
	down.axis = JOY_AXIS_LEFT_Y
	down.axis_value = 0.8
	var up := InputEventJoypadMotion.new()
	up.axis = JOY_AXIS_LEFT_Y
	up.axis_value = -0.8
	var x_zero := InputEventJoypadMotion.new()
	x_zero.axis = JOY_AXIS_LEFT_X
	x_zero.axis_value = 0.0

	m.handle_event(down)
	if m.cursor != 1:
		return "stick down did not step cursor to 1, got %d" % m.cursor
	m.handle_event(x_zero)
	m.handle_event(down)
	if m.cursor != 1:
		return "unrelated X-axis zero cleared held Y-axis (cursor=%d)" % m.cursor
	m.handle_event(up)
	if m.cursor != 0:
		return "stick flick up did not step cursor to 0, got %d" % m.cursor
	m.handle_event(down)
	if m.cursor != 1:
		return "stick flick back down was swallowed (cursor=%d, held=%s)" % [m.cursor, str(m._held)]

	m.handle_event(_m0_act(M0Loop.ACT_CANCEL))
	return "ok" if not m.is_open else "M0Loop.ACT_CANCEL did not close SettingsMenu"


func test_settings_view_mouse_click_toggle_close_and_bind_width() -> String:
	var m := _menu()
	var v := _view(m, Vector2(1000.0, 560.0))
	if SettingsView.BIND_ZONE_MAX_W <= 240.0:
		v.free()
		return "expected widened BIND_ZONE_MAX_W > 240, got %.1f" % SettingsView.BIND_ZONE_MAX_W
	var crt_idx: int = _row_of(m, SettingsMenu.Row.CRT)
	var crt_before: bool = m.settings.crt_filter
	var crt_hit: bool = v.handle_click(v.row_rect(crt_idx).get_center())
	var crt_after: bool = m.settings.crt_filter
	var close_idx: int = _row_of(m, SettingsMenu.Row.CLOSE)
	var close_hit: bool = v.handle_click(v.row_rect(close_idx).get_center())
	var closed: bool = not m.is_open
	v.free()
	if not crt_hit or crt_before == crt_after:
		return "mouse click on CRT row did not toggle (hit=%s before=%s after=%s)" % [str(crt_hit), str(crt_before), str(crt_after)]
	if not close_hit or not closed:
		return "mouse click on CLOSE button did not close SettingsMenu (hit=%s closed=%s)" % [str(close_hit), str(closed)]
	return "ok"


func test_main_settings_open_and_close_end_qty_hold() -> String:
	var packed: PackedScene = load("res://scenes/main.tscn")
	var main: Variant = packed.instantiate()
	main.initialize_systems(RunController.new(null, 7))
	main.loop.set_tab(M0Loop.Tab.MARKET)
	var gf: GamepadFocus = main.hud.gamepad_focus

	gf.begin_qty_hold(1)
	gf.advance_qty_hold(0.20)
	main.loop._held["m0_right"] = true
	var open_ev := InputEventAction.new()
	open_ev.action = InputRemap.ACT_SETTINGS
	open_ev.pressed = true
	var consumed: bool = main.handle_input(open_ev)
	var open_ok: bool = consumed and main.settings_menu.is_open and gf._qty_hold_dir == 0 and gf._qty_hold_elapsed == 0.0 and main.loop._held.is_empty()

	# Simulate a hold remaining active while open; closing settings must clear it too.
	gf.begin_qty_hold(-1)
	gf.advance_qty_hold(0.15)
	main.loop._held["m0_left"] = true
	main.settings_menu.close()
	var close_ok: bool = not main.settings_menu.is_open and gf._qty_hold_dir == 0 and gf._qty_hold_elapsed == 0.0 and main.loop._held.is_empty()

	main.free()
	if not open_ok:
		return "opening settings via ACT_SETTINGS did not clear qty hold and _held"
	if not close_ok:
		return "closing settings did not clear qty hold and _held"
	return "ok"


func test_settings_view_slider_focus_bar_and_label_wcag() -> String:
	var m := _menu()
	var v := _view(m, Vector2(1000.0, 560.0))
	var vol_idx: int = _row_of(m, SettingsMenu.Row.ALERT_VOLUME)
	m.cursor = vol_idx
	v.refresh()
	var vol_row: Dictionary = v._pref_rows[vol_idx]
	var track: HudKit.Plate = vol_row["track"]
	var fill: HudKit.Plate = vol_row["fill"]
	var lab: Label = vol_row["label"]
	var focus_col: Color = v._focus_bar.color
	var track_vs_card: float = HudTheme.contrast(track.fill, HudTheme.INK)
	var fill_vs_track: float = HudTheme.contrast(fill.fill, track.fill)
	var focus_vs_ink: float = HudTheme.contrast(focus_col, HudTheme.INK)
	var focused_lab_ratio: float = HudTheme.contrast(lab.get_theme_color("font_color"), focus_col)
	var other_row: Dictionary = v._pref_rows[0]
	var unfocused_lab_ratio: float = HudTheme.contrast((other_row["label"] as Label).get_theme_color("font_color"), HudTheme.INK)
	var close_idx: int = _row_of(m, SettingsMenu.Row.CLOSE)
	m.cursor = close_idx
	v.refresh()
	var close_lbl: Label = v._buttons[1]["label"]
	var btn_lab_ratio: float = HudTheme.contrast(close_lbl.get_theme_color("font_color"), focus_col)
	v.free()
	if track_vs_card < HudTheme.MIN_GRAPHIC_CONTRAST:
		return "slider track contrast vs INK %.2f < 3.0" % track_vs_card
	if fill_vs_track < HudTheme.MIN_GRAPHIC_CONTRAST:
		return "slider fill contrast vs track %.2f < 3.0" % fill_vs_track
	if focus_vs_ink < HudTheme.MIN_GRAPHIC_CONTRAST:
		return "settings focus bar contrast vs INK %.2f < 3.0" % focus_vs_ink
	if focused_lab_ratio < HudTheme.MIN_TEXT_CONTRAST:
		return "focused row label contrast %.2f < 4.5" % focused_lab_ratio
	if unfocused_lab_ratio < HudTheme.MIN_TEXT_CONTRAST:
		return "unfocused row label contrast %.2f < 4.5" % unfocused_lab_ratio
	if btn_lab_ratio < HudTheme.MIN_TEXT_CONTRAST:
		return "focused button label contrast %.2f < 4.5" % btn_lab_ratio
	return "ok"


func test_directional_rebind_to_accept_or_cancel_does_not_lock_out_settings() -> String:
	var m := _menu()
	var enter := InputEventKey.new()
	enter.physical_keycode = KEY_ENTER
	enter.keycode = KEY_ENTER
	enter.pressed = true
	var space := InputEventKey.new()
	space.physical_keycode = KEY_SPACE
	space.keycode = KEY_SPACE
	space.pressed = true
	var esc := InputEventKey.new()
	esc.physical_keycode = KEY_ESCAPE
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	var joy_a := InputEventJoypadButton.new()
	joy_a.button_index = JOY_BUTTON_A
	joy_a.pressed = true
	var joy_b := InputEventJoypadButton.new()
	joy_b.button_index = JOY_BUTTON_B
	joy_b.pressed = true

	# Deliberately collide m0_up/down/left/right with A, Enter, Space, B, Escape.
	InputMap.action_add_event(M0Loop.ACT_UP, joy_a)
	InputMap.action_add_event(M0Loop.ACT_DOWN, enter)
	InputMap.action_add_event(M0Loop.ACT_LEFT, space)
	InputMap.action_add_event(M0Loop.ACT_RIGHT, joy_b)
	InputMap.action_add_event(M0Loop.ACT_UP, esc)

	var bad: Array[String] = []
	# Test on CRT toggle row so each activation unambiguously flips the value (no clamping).
	var crt_idx: int = _row_of(m, SettingsMenu.Row.CRT)
	m.cursor = crt_idx
	var c0: bool = m.settings.crt_filter
	m.handle_event(joy_a)
	if m.cursor != crt_idx or m.settings.crt_filter == c0:
		bad.append("joy_a cursor=%d crt=%s->%s" % [m.cursor, str(c0), str(m.settings.crt_filter)])
	var c1: bool = m.settings.crt_filter
	m.handle_event(enter)
	if m.cursor != crt_idx or m.settings.crt_filter == c1:
		bad.append("enter cursor=%d crt=%s->%s" % [m.cursor, str(c1), str(m.settings.crt_filter)])
	var c2: bool = m.settings.crt_filter
	m.handle_event(space)
	if m.cursor != crt_idx or m.settings.crt_filter == c2:
		bad.append("space cursor=%d crt=%s->%s" % [m.cursor, str(c2), str(m.settings.crt_filter)])
	# Cancel buttons must close Settings, not step value or move cursor.
	m.handle_event(joy_b)
	if m.is_open:
		bad.append("joy_b did not close settings")
	m.open()
	m.handle_event(esc)
	if m.is_open:
		bad.append("esc did not close settings")

	InputRemap.apply(InputRemap.defaults())
	return "ok" if bad.is_empty() else "Settings lockout regression: %s" % ", ".join(bad)


func test_controls_scroll_counter_shows_range_outside_controls_and_index_inside() -> String:
	var m := _menu()
	var v := _view(m, Vector2(840.0, 460.0))
	var ctrl_count: int = 0
	for i in m.rows().size():
		if str(m.row_parts(i)["section"]) == "controls":
			ctrl_count += 1
	m.cursor = 0
	v.refresh()
	var win_out: Vector2i = v.control_window()
	var want_range: String = Loc.t("SET_SCROLL_RANGE") % [win_out.x + 1, win_out.x + win_out.y, ctrl_count]
	var got_out: String = v._scroll.text
	var first_action: int = _row_of(m, SettingsMenu.Row.ACTION)
	m.cursor = first_action
	v.refresh()
	var want_idx: String = Loc.t("SET_SCROLL") % [1, ctrl_count]
	var got_in: String = v._scroll.text
	v.free()
	if first_action != 8:
		return "expected first Row.ACTION at index 8 (matching shots_reskin.gd), got %d" % first_action
	if got_out != want_range:
		return "outside Controls expected '%s', got '%s'" % [want_range, got_out]
	if got_in != want_idx:
		return "inside Controls expected '%s', got '%s'" % [want_idx, got_in]
	return "ok"


func _wheel(pos: Vector2, up: bool) -> InputEventMouseButton:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_WHEEL_UP if up else MOUSE_BUTTON_WHEEL_DOWN
	ev.pressed = true
	ev.position = pos
	return ev


func _lmb(pos: Vector2, pressed: bool = true) -> InputEventMouseButton:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = pressed
	ev.position = pos
	return ev


func test_controls_wheel_jumps_into_controls_range_from_prefs_and_footer() -> String:
	var m := _menu()
	var v := _view(m, Vector2(1000.0, 560.0))
	var rc: HudKit.Plate = v._cards[1]
	var ctrl_pt: Vector2 = Rect2(rc.position, rc.size).get_center()
	var ctrl_lo: int = v._pref_count
	var ctrl_hi: int = v._pref_count + v._ctrl_count - 1
	var bad: Array[String] = []

	# From Preferences (0), wheel down jumps directly to ctrl_lo (not 1).
	m.cursor = 0
	if not v.handle_mouse_event(_wheel(ctrl_pt, false)) or m.cursor != ctrl_lo:
		bad.append("wheel down from prefs jumped to %d, want %d" % [m.cursor, ctrl_lo])
	# Subsequent wheel down steps within Controls, wheel up steps back.
	v.handle_mouse_event(_wheel(ctrl_pt, false))
	if m.cursor != ctrl_lo + 1:
		bad.append("wheel down inside controls gave %d, want %d" % [m.cursor, ctrl_lo + 1])
	v.handle_mouse_event(_wheel(ctrl_pt, true))
	if m.cursor != ctrl_lo:
		bad.append("wheel up inside controls gave %d, want %d" % [m.cursor, ctrl_lo])

	# From Preferences (0), wheel up also jumps directly to ctrl_lo.
	m.cursor = 0
	if not v.handle_mouse_event(_wheel(ctrl_pt, true)) or m.cursor != ctrl_lo:
		bad.append("wheel up from prefs jumped to %d, want %d" % [m.cursor, ctrl_lo])

	# From RESET (past Controls), wheel down jumps directly to ctrl_hi.
	m.cursor = _row_of(m, SettingsMenu.Row.RESET)
	if not v.handle_mouse_event(_wheel(ctrl_pt, false)) or m.cursor != ctrl_hi:
		bad.append("wheel down from RESET jumped to %d, want %d" % [m.cursor, ctrl_hi])

	# Listening action ignores wheel over Controls card.
	m.listening_action = M0Loop.ACT_PAUSE
	if v.handle_mouse_event(_wheel(ctrl_pt, true)):
		bad.append("wheel should be ignored while listening_action is set")
	m.listening_action = ""

	v.free()
	return "ok" if bad.is_empty() else "; ".join(PackedStringArray(bad))


func test_choice_chip_left_right_halves_and_alert_volume_slider_scrub() -> String:
	var m := _menu()
	var v := _view(m, Vector2(1000.0, 560.0))
	var bad: Array[String] = []

	# Choice chip left/right halves: Palette
	var pal_idx: int = _row_of(m, SettingsMenu.Row.PALETTE)
	var pal_row: Rect2 = v.row_rect(pal_idx)
	var pal_chip: HudKit.Plate = v._pref_rows[pal_idx]["chip"]
	var pal_chip_r := Rect2(pal_row.position + pal_chip.position, pal_chip.size)
	var pal_right := Vector2(pal_chip_r.get_center().x + pal_chip_r.size.x * 0.25, pal_chip_r.get_center().y)
	var pal_left := Vector2(pal_chip_r.get_center().x - pal_chip_r.size.x * 0.25, pal_chip_r.get_center().y)
	v.handle_click(pal_right)
	if m.settings.palette != Palette.DEUTERANOPIA:
		bad.append("palette right-half click got %s, want %s" % [m.settings.palette, Palette.DEUTERANOPIA])
	# Refresh rect because chip width may change with label length.
	pal_chip_r = Rect2(v.row_rect(pal_idx).position + (v._pref_rows[pal_idx]["chip"] as HudKit.Plate).position, (v._pref_rows[pal_idx]["chip"] as HudKit.Plate).size)
	pal_left = Vector2(pal_chip_r.get_center().x - pal_chip_r.size.x * 0.25, pal_chip_r.get_center().y)
	v.handle_click(pal_left)
	if m.settings.palette != Palette.DEFAULT:
		bad.append("palette left-half click got %s, want %s" % [m.settings.palette, Palette.DEFAULT])

	# Choice chip left/right halves: Text scale
	var scale_idx: int = _row_of(m, SettingsMenu.Row.SCALE)
	var sc_chip_r := Rect2(v.row_rect(scale_idx).position + (v._pref_rows[scale_idx]["chip"] as HudKit.Plate).position, (v._pref_rows[scale_idx]["chip"] as HudKit.Plate).size)
	v.handle_click(Vector2(sc_chip_r.get_center().x + sc_chip_r.size.x * 0.25, sc_chip_r.get_center().y))
	if absf(m.settings.text_scale - 1.15) > 0.001:
		bad.append("scale right-half click got %.2f, want 1.15" % m.settings.text_scale)
	sc_chip_r = Rect2(v.row_rect(scale_idx).position + (v._pref_rows[scale_idx]["chip"] as HudKit.Plate).position, (v._pref_rows[scale_idx]["chip"] as HudKit.Plate).size)
	v.handle_click(Vector2(sc_chip_r.get_center().x - sc_chip_r.size.x * 0.25, sc_chip_r.get_center().y))
	if absf(m.settings.text_scale - 1.0) > 0.001:
		bad.append("scale left-half click got %.2f, want 1.0" % m.settings.text_scale)

	# Alert volume slider proportional click & drag scrub
	var vol_idx: int = _row_of(m, SettingsMenu.Row.ALERT_VOLUME)
	var tr_rect: Rect2 = v._slider_track_rect(vol_idx)
	if tr_rect.size.x <= 0.0:
		bad.append("slider track rect empty")
	else:
		var y_mid: float = tr_rect.get_center().y
		# Click left edge -> 0.0
		v.handle_mouse_event(_lmb(Vector2(tr_rect.position.x, y_mid), true))
		if absf(m.settings.alert_volume - 0.0) > 0.001:
			bad.append("slider left click got %.2f, want 0.0" % m.settings.alert_volume)
		# Drag to 0.3 while holding left button
		var mm := InputEventMouseMotion.new()
		mm.button_mask = MOUSE_BUTTON_MASK_LEFT
		mm.position = Vector2(tr_rect.position.x + tr_rect.size.x * 0.3, y_mid)
		if not v.handle_mouse_event(mm) or absf(m.settings.alert_volume - 0.3) > 0.001:
			bad.append("slider drag to 30%% got %.2f" % m.settings.alert_volume)
		# Release stops drag
		v.handle_mouse_event(_lmb(mm.position, false))
		var mm_after := InputEventMouseMotion.new()
		mm_after.button_mask = MOUSE_BUTTON_MASK_LEFT
		mm_after.position = Vector2(tr_rect.position.x + tr_rect.size.x * 0.8, y_mid)
		if v.handle_mouse_event(mm_after) or absf(m.settings.alert_volume - 0.3) > 0.001:
			bad.append("slider kept scrubbing after mouse release (vol=%.2f)" % m.settings.alert_volume)
		# Click middle -> 0.5, right edge -> 1.0
		v.handle_click(Vector2(tr_rect.position.x + tr_rect.size.x * 0.5, y_mid))
		if absf(m.settings.alert_volume - 0.5) > 0.001:
			bad.append("slider mid click got %.2f, want 0.5" % m.settings.alert_volume)
		v.handle_click(Vector2(tr_rect.end.x, y_mid))
		if absf(m.settings.alert_volume - 1.0) > 0.001:
			bad.append("slider right click got %.2f, want 1.0" % m.settings.alert_volume)

	# Direct helper clamp & snap check
	m.set_alert_volume_fraction(-0.4)
	if m.settings.alert_volume != 0.0:
		bad.append("negative fraction did not clamp to 0.0")
	m.set_alert_volume_fraction(1.7)
	if m.settings.alert_volume != 1.0:
		bad.append("fraction > 1 did not clamp to 1.0")

	Palette.set_current(Palette.DEFAULT)
	v.free()
	return "ok" if bad.is_empty() else "; ".join(PackedStringArray(bad))


func test_lb_rb_section_switch_reset_confirm_left_right_and_none_label() -> String:
	var m := _menu()
	var bad: Array[String] = []
	var first_action: int = _row_of(m, SettingsMenu.Row.ACTION)
	var reset_idx: int = _row_of(m, SettingsMenu.Row.RESET)
	var close_idx: int = _row_of(m, SettingsMenu.Row.CLOSE)

	var rb := InputEventJoypadButton.new()
	rb.button_index = JOY_BUTTON_RIGHT_SHOULDER
	rb.pressed = true
	var lb := InputEventJoypadButton.new()
	lb.button_index = JOY_BUTTON_LEFT_SHOULDER
	lb.pressed = true

	m.handle_event(rb)
	if m.cursor != first_action:
		bad.append("RB from prefs jumped to %d, expected %d" % [m.cursor, first_action])
	m.handle_event(rb)
	if m.cursor != reset_idx:
		bad.append("RB from controls jumped to %d, expected %d" % [m.cursor, reset_idx])
	m.handle_event(rb)
	if m.cursor != 0:
		bad.append("RB from footer jumped to %d, expected 0" % m.cursor)
	m.handle_event(lb)
	if m.cursor != reset_idx:
		bad.append("LB from prefs jumped to %d, expected %d" % [m.cursor, reset_idx])

	# Left/Right moves between RESET and CLOSE.
	m.cursor = reset_idx
	m.handle_event(_m0_act(M0Loop.ACT_RIGHT))
	if m.cursor != close_idx:
		bad.append("Right from RESET got %d, expected CLOSE (%d)" % [m.cursor, close_idx])
	m.handle_event(_m0_act(M0Loop.ACT_LEFT))
	if m.cursor != reset_idx:
		bad.append("Left from CLOSE got %d, expected RESET (%d)" % [m.cursor, reset_idx])

	# 2-press Reset confirmation: first press arms confirm without wiping settings; moving cancels; second press resets.
	m.settings.crt_filter = true
	m._activate()
	if not m.settings.crt_filter or m.footer_text() != Loc.t("SET_MSG_RESET_CONFIRM"):
		bad.append("first RESET press should arm confirm without resetting (crt=%s footer='%s')" % [str(m.settings.crt_filter), m.footer_text()])
	m.handle_event(_m0_act(M0Loop.ACT_RIGHT))
	if m._reset_confirm_pending:
		bad.append("moving off RESET must cancel confirm")
	m.handle_event(_m0_act(M0Loop.ACT_LEFT))
	m._activate()
	m._activate()
	if m.settings.crt_filter or m.footer_text() != Loc.t("SET_MSG_RESET"):
		bad.append("second RESET press did not restore defaults (crt=%s footer='%s')" % [str(m.settings.crt_filter), m.footer_text()])

	# SettingsView renders "None" instead of "-" for unbound pad bindings (e.g. m0_locale).
	var v := _view(m, Vector2(1000.0, 560.0))
	var loc_idx: int = -1
	for i in m.rows().size():
		if int(m.rows()[i]["kind"]) == SettingsMenu.Row.ACTION and str(m.rows()[i]["action"]) == "m0_locale":
			loc_idx = i
			break
	if loc_idx < 0:
		bad.append("m0_locale row not found")
	else:
		m.cursor = loc_idx
		v.refresh()
		var ci: int = loc_idx - v._pref_count - v._ctrl_first
		var val_lbl: Label = v._ctrl_rows[ci]["value"]
		if not val_lbl.text.contains("Pad None") or val_lbl.text.contains("Pad -"):
			bad.append("SettingsView m0_locale expected 'Pad None', got '%s'" % val_lbl.text)
	v.free()
	return "ok" if bad.is_empty() else "; ".join(PackedStringArray(bad))


func test_rebind_conflict_swap_to_backspace_preserves_escape_on_m0_cancel() -> String:
	var base: Dictionary = InputRemap.defaults()
	var cancel_before: Array = (base["m0_cancel"][InputRemap.SLOT_KEY] as Array).duplicate()
	if not cancel_before.has(KEY_ESCAPE) or not cancel_before.has(KEY_BACKSPACE):
		return "precondition failed: m0_cancel key defaults missing Esc/Bksp: %s" % str(cancel_before)
	var pause_before: Array = (base["m0_pause"][InputRemap.SLOT_KEY] as Array).duplicate()
	if pause_before.is_empty():
		return "precondition failed: m0_pause has no default key binding"
	var pause_old_key: int = int(pause_before[0])

	var bksp := InputEventKey.new()
	bksp.physical_keycode = KEY_BACKSPACE
	bksp.keycode = KEY_BACKSPACE
	bksp.pressed = true
	var res: Dictionary = InputRemap.rebind(base, "m0_pause", bksp)
	if not bool(res.get("ok", false)) or str(res.get("swapped_with", "")) != "m0_cancel":
		return "expected conflict swap with m0_cancel, got %s" % str(res)
	var after: Dictionary = res["bindings"]
	var cancel_after: Array = after["m0_cancel"][InputRemap.SLOT_KEY]
	var pause_after: Array = after["m0_pause"][InputRemap.SLOT_KEY]
	if pause_after != [KEY_BACKSPACE]:
		return "expected m0_pause rebound to [KEY_BACKSPACE], got %s" % str(pause_after)
	if not cancel_after.has(KEY_ESCAPE):
		return "m0_cancel lost KEY_ESCAPE after swap: %s" % str(cancel_after)
	if cancel_after.has(KEY_BACKSPACE):
		return "m0_cancel retained colliding KEY_BACKSPACE after swap: %s" % str(cancel_after)
	if not cancel_after.has(pause_old_key):
		return "m0_cancel did not receive swapped key %d: %s" % [pause_old_key, str(cancel_after)]

	# Confirm apply() preserves KEY_ESCAPE in InputMap, then restore defaults cleanly.
	InputRemap.apply(after)
	var esc := InputEventKey.new()
	esc.physical_keycode = KEY_ESCAPE
	esc.keycode = KEY_ESCAPE
	var esc_still_bound: bool = InputMap.action_has_event("m0_cancel", esc)
	InputRemap.apply(base)
	if not esc_still_bound:
		return "KEY_ESCAPE missing from InputMap m0_cancel after applying swapped bindings"
	return "ok"


func test_controls_footer_hint_and_left_jump_to_preferences() -> String:
	var m := _menu()
	var prev_mode: int = InputRemap.active_mode
	var first_action: int = _row_of(m, SettingsMenu.Row.ACTION)
	var bad: Array[String] = []

	# Preferences row keeps generic SET_HINT / SET_HINT_KB.
	InputRemap.active_mode = InputRemap.InputMode.GAMEPAD
	m.cursor = 0
	if m.footer_text() != Loc.t("SET_HINT"):
		bad.append("prefs GP footer got '%s'" % m.footer_text())
	InputRemap.active_mode = InputRemap.InputMode.KEYBOARD_MOUSE
	if m.footer_text() != Loc.t("SET_HINT_KB"):
		bad.append("prefs KB footer got '%s'" % m.footer_text())

	# Controls action row uses SET_HINT_BINDING / SET_HINT_BINDING_KB.
	m.cursor = first_action + 1
	InputRemap.active_mode = InputRemap.InputMode.GAMEPAD
	if m.footer_text() != "D-pad move   A rebind   B or View back":
		bad.append("controls GP footer got '%s'" % m.footer_text())
	InputRemap.active_mode = InputRemap.InputMode.KEYBOARD_MOUSE
	if m.footer_text() != "Arrows move   Enter rebind   Esc back":
		bad.append("controls KB footer got '%s'" % m.footer_text())

	# Listening still overrides binding hint.
	m._activate()
	if m.footer_text() != Loc.t("SET_LISTEN_HINT_KB"):
		bad.append("listening KB footer got '%s'" % m.footer_text())
	m.handle_event(_key_escape())

	# Message line still overrides binding hint until cleared.
	if m.footer_text() != Loc.t("SET_MSG_CANCELLED"):
		bad.append("message footer got '%s'" % m.footer_text())
	m.message = []

	# Left via ui_left jumps from Controls back to Preferences (cursor 0).
	var ui_left := InputEventAction.new()
	ui_left.action = "ui_left"
	ui_left.pressed = true
	m.cursor = first_action + 2
	m.handle_event(ui_left)
	if m.cursor != 0:
		bad.append("ui_left on Controls row jumped to %d, expected 0" % m.cursor)

	# Left via m0_left jumps from Controls back to Preferences (cursor 0).
	m.cursor = first_action + 3
	m.handle_event(_m0_act(M0Loop.ACT_LEFT))
	if m.cursor != 0:
		bad.append("m0_left on Controls row jumped to %d, expected 0" % m.cursor)

	# Right on Controls row stays on the Controls row without jumping.
	m.cursor = first_action + 1
	m.handle_event(_m0_act(M0Loop.ACT_RIGHT))
	if m.cursor != first_action + 1:
		bad.append("m0_right on Controls row moved cursor to %d" % m.cursor)

	InputRemap.active_mode = prev_mode
	return "ok" if bad.is_empty() else "; ".join(PackedStringArray(bad))


func test_alert_volume_slider_thumb_visible_moves_and_stays_in_track() -> String:
	var m := _menu()
	var v := _view(m, Vector2(1000.0, 560.0))
	var vol_idx: int = _row_of(m, SettingsMenu.Row.ALERT_VOLUME)
	var crt_idx: int = _row_of(m, SettingsMenu.Row.CRT)
	var vol_row: Dictionary = v._pref_rows[vol_idx]
	var crt_row: Dictionary = v._pref_rows[crt_idx]
	var track: HudKit.Plate = vol_row["track"]
	var thumb: HudKit.Plate = vol_row["thumb"]
	var crt_thumb: HudKit.Plate = crt_row["thumb"]
	var bad: Array[String] = []

	if not thumb.visible:
		bad.append("slider thumb must be visible on Alert volume row")
	if crt_thumb.visible:
		bad.append("slider thumb must be hidden on non-slider rows")
	if thumb.size.x <= 0.0 or thumb.size.y <= track.size.y:
		bad.append("slider thumb %s should be clearly taller than track %s" % [str(thumb.size), str(track.size)])
	if thumb.border < 2.0 or HudTheme.contrast(thumb.fill, HudTheme.INK) < HudTheme.MIN_GRAPHIC_CONTRAST:
		bad.append("slider thumb contrast/outline insufficient: border=%.1f fill=%s" % [thumb.border, str(thumb.fill)])

	var xs: Array[float] = []
	for frac in [0.0, 0.5, 1.0]:
		m.set_alert_volume_fraction(frac)
		v.refresh()
		xs.append(thumb.position.x)
		if thumb.position.x < track.position.x - 0.1 or thumb.position.x + thumb.size.x > track.position.x + track.size.x + 0.1:
			bad.append("thumb at frac %.1f escapes track X [%.1f..%.1f]: [%.1f..%.1f]" % [frac, track.position.x, track.position.x + track.size.x, thumb.position.x, thumb.position.x + thumb.size.x])
	if not (xs[0] < xs[1] and xs[1] < xs[2]):
		bad.append("thumb X did not increase monotonically with volume: %s" % str(xs))

	v.free()
	return "ok" if bad.is_empty() else "; ".join(PackedStringArray(bad))
