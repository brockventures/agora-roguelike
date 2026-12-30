extends RefCounted
## The title screen (#192 animated title screen): menu order and texts, Resume Shift
## gated on a usable save, the launch_mode handoff to Main, the settings overlay, and
## the project's main scene.

const TITLE_PATH := "res://scenes/title.tscn"
const TMP_ROOT := "user://test_tmp"
var _counter: int = 0


func _store() -> SaveStore:
	_counter += 1
	return SaveStore.new("%s/title_%d_%d" % [TMP_ROOT, Time.get_ticks_usec(), _counter])


func _cleanup(store: SaveStore) -> void:
	var dir := store.dir
	if DirAccess.dir_exists_absolute(dir):
		for f in DirAccess.get_files_at(dir):
			DirAccess.remove_absolute(dir.path_join(f))
		DirAccess.remove_absolute(dir)
	DirAccess.remove_absolute(TMP_ROOT)  # only succeeds once empty


## Instantiates the title scene and builds it off-tree (the test runner has no main loop).
func _title(store: SaveStore, scene_changes: Array) -> TitleScreen:
	var packed: PackedScene = load(TITLE_PATH)
	var t := packed.instantiate() as TitleScreen
	t.save_store = store
	t.change_scene = func(path: String) -> void: scene_changes.append(path)
	t.build_screen()
	return t


func _release(t: TitleScreen) -> void:
	t.free()


func test_title_scene_has_four_buttons_in_order() -> String:
	var store := _store()
	var t := _title(store, [])
	var texts: Array = []
	for b in t.menu_buttons:
		texts.append(b.text)
	var want := [Loc.t("TITLE_NEW"), Loc.t("TITLE_CONTINUE"), Loc.t("TITLE_SETTINGS"), Loc.t("TITLE_QUIT")]
	_release(t)
	_cleanup(store)
	if texts != want:
		return "menu texts %s, want %s" % [str(texts), str(want)]
	if want != ["New Run", "Continue", "Settings", "Quit"]:
		return "EN menu copy changed: %s" % str(want)
	return "ok"


func test_title_rebrand_and_ligne_claire_buttons() -> String:
	var store := _store()
	var t := _title(store, [])
	var btn: Button = t.menu_buttons[0]
	var normal := btn.get_theme_stylebox("normal") as StyleBoxFlat
	var focus := btn.get_theme_stylebox("focus") as StyleBoxFlat
	var focus_font: Color = btn.get_theme_color("font_focus_color")
	var word_text: String = ""
	for c in t._page.get_children():
		if c is VBoxContainer:
			var first := c.get_child(0)
			if first is Label:
				word_text = (first as Label).text
	_release(t)
	_cleanup(store)
	if word_text != "SHORT THE SUN":
		return "title wordmark is '%s', want 'SHORT THE SUN'" % word_text
	if normal == null or focus == null:
		return "menu button missing normal/focus StyleBoxFlat"
	if normal.border_width_left != HudTheme.OUTLINE_CONTROL or normal.corner_radius_top_left != HudTheme.RADIUS_FRAME:
		return "normal stylebox does not match HudTheme border/radius"
	if normal.shadow_offset != HudTheme.SHADOW_OFFSET or normal.border_color != HudTheme.INK:
		return "normal stylebox does not match HudTheme shadow/border color"
	if focus.bg_color != HudTheme.OCHRE or focus_font != HudTheme.INK:
		return "focus stylebox/font must be OCHRE fill with INK text (got bg=%s font=%s)" % [focus.bg_color, focus_font]
	var col_w: float = float(TitleScreen.VIEW_SIZE.x) * 0.44 - 80.0
	for loc in [Loc.LOCALE_EN, Loc.LOCALE_PSEUDO]:
		Loc.set_locale(loc)
		var ww: float = HudTheme.role_font(HudTheme.ROLE_DISPLAY).get_string_size(Loc.t("TITLE_WORDMARK"), HORIZONTAL_ALIGNMENT_LEFT, -1, TitleScreen.WORDMARK_SIZE).x
		if ww > col_w:
			Loc.set_locale(Loc.LOCALE_EN)
			return "%s wordmark width %.1f exceeds column %.1f" % [loc, ww, col_w]
	Loc.set_locale(Loc.LOCALE_EN)
	return "ok"


func test_continue_disabled_without_saved_run() -> String:
	var store := _store()
	var t := _title(store, [])
	var disabled: bool = t.menu_buttons[1].disabled
	_release(t)
	_cleanup(store)
	if not disabled:
		return "Resume Shift enabled with no save"
	return "ok"


func test_continue_enabled_with_usable_save() -> String:
	var store := _store()
	var main := MainScene.new()
	main.start_new_run(21)
	if store.save_run(main.controller, main.loop.market, main.bags) != OK:
		main.free()
		_cleanup(store)
		return "could not write the fixture save"
	var changes: Array = []
	var t := _title(store, changes)
	var enabled: bool = not t.menu_buttons[1].disabled
	t.menu_buttons[1].pressed.emit()
	var mode: String = MainScene.launch_mode
	MainScene.launch_mode = ""
	_release(t)
	main.free()
	_cleanup(store)
	if not enabled:
		return "Resume Shift disabled with a usable save"
	if mode != "continue" or changes != [TitleScreen.MAIN_SCENE_PATH]:
		return "continue handoff wrong: mode=%s changes=%s" % [mode, str(changes)]
	return "ok"


func test_begin_sets_launch_mode_new_and_changes_scene() -> String:
	var store := _store()
	var changes: Array = []
	var t := _title(store, changes)
	MainScene.launch_mode = ""
	t.menu_buttons[0].pressed.emit()
	var mode: String = MainScene.launch_mode
	MainScene.launch_mode = ""
	_release(t)
	_cleanup(store)
	if mode != "new":
		return "launch_mode is '%s', want 'new'" % mode
	if changes != [TitleScreen.MAIN_SCENE_PATH]:
		return "scene change went to %s" % str(changes)
	return "ok"


func test_settings_overlay_opens_and_closes() -> String:
	var store := _store()
	var t := _title(store, [])
	t.menu_buttons[2].pressed.emit()
	var opened: bool = t.settings_menu.is_open
	t.settings_menu.close()
	var closed: bool = not t.settings_menu.is_open
	_release(t)
	_cleanup(store)
	if not opened or not closed:
		return "settings overlay did not open and close (opened=%s closed=%s)" % [str(opened), str(closed)]
	return "ok"


func test_project_main_scene_is_title() -> String:
	var main_scene = ProjectSettings.get_setting("application/run/main_scene")
	if main_scene != TITLE_PATH:
		return "application/run/main_scene is %s" % str(main_scene)
	return "ok"

func test_title_shows_regulatory_capture_when_profile_has_progress() -> String:
	var store := _store()
	var t0 := _title(store, [])
	var empty_cap: String = t0.capture_text()
	_release(t0)
	var p := MetaProfile.new()
	p.rescues_completed = 2
	p.consultants = ["enforcement", "customs"] as Array[String]
	store.save_profile(p)
	var t1 := _title(store, [])
	var cap: String = t1.capture_text()
	_release(t1)
	_cleanup(store)
	if empty_cap != "":
		return "fresh profile should not show capture on title, got: %s" % empty_cap
	if not cap.contains("40%") or not cap.contains("2/5"):
		return "expected 40%% (2/5) capture on title, got: %s" % cap
	return "ok"


func test_title_gamepad_a_selects_b_closes_settings_and_stick_debounces() -> String:
	var store := _store()
	var changes: Array = []
	var t := _title(store, changes)
	# Push left stick down multiple motion frames without releasing: should step once to Settings (index 2, since Continue is disabled).
	for v in [0.6, 0.75, 0.9, 1.0]:
		var motion := InputEventJoypadMotion.new()
		motion.axis = JOY_AXIS_LEFT_Y
		motion.axis_value = v
		t._input(motion)
	if t.cursor != 2:
		_release(t)
		_cleanup(store)
		return "stick down should step once to Settings (index 2), got cursor=%d" % t.cursor
	# Press A (JOY_BUTTON_A) to open Settings.
	var btn_a := InputEventJoypadButton.new()
	btn_a.button_index = JOY_BUTTON_A
	btn_a.pressed = true
	t._input(btn_a)
	if not t.settings_menu.is_open:
		_release(t)
		_cleanup(store)
		return "JOY_BUTTON_A did not open Settings from TitleScreen"
	# Inside Settings, press A on row 0 (Text Size) to step scale.
	var scale_before: float = t.settings.text_scale
	t._input(btn_a)
	var scale_after: float = t.settings.text_scale
	# Press B (JOY_BUTTON_B) to close Settings and return to TitleScreen.
	var btn_b := InputEventJoypadButton.new()
	btn_b.button_index = JOY_BUTTON_B
	btn_b.pressed = true
	t._input(btn_b)
	var closed: bool = not t.settings_menu.is_open
	_release(t)
	_cleanup(store)
	if scale_after == scale_before:
		return "JOY_BUTTON_A inside SettingsMenu did not activate row 0"
	if not closed:
		return "JOY_BUTTON_B inside SettingsMenu did not close settings"
	return "ok"


func test_title_drift_syncs_reduced_motion_and_settings_open() -> String:
	var store := _store()
	var t := _title(store, [])
	if t._stage.handle_input_locally:
		_release(t)
		_cleanup(store)
		return "title SubViewport must set handle_input_locally = false"
	if t._settings_panel.size.x != TitleScreen.SETTINGS_MODAL_W:
		var got_w: float = t._settings_panel.size.x
		_release(t)
		_cleanup(store)
		return "expected settings panel width %.1f, got %.1f" % [TitleScreen.SETTINGS_MODAL_W, got_w]
	if t._settings_panel.size.y < t._settings_view.required_height():
		var got_h: float = t._settings_panel.size.y
		var req_h: float = t._settings_view.required_height()
		_release(t)
		_cleanup(store)
		return "settings panel height %.1f < required %.1f" % [got_h, req_h]
	# Opening settings shows _dim backdrop and stops drift.
	t._on_settings_pressed()
	var dim_open: bool = t._dim != null and t._dim.visible
	var drift_open: bool = not t._drift_active
	# Mouse motion and non-pressed non-stick events are ignored while settings are open.
	var cur_before: int = t.settings_menu.cursor
	var mm := InputEventMouseMotion.new()
	t._input(mm)
	var rel := InputEventKey.new()
	rel.keycode = KEY_DOWN
	rel.pressed = false
	t._input(rel)
	var cur_after: int = t.settings_menu.cursor
	# Enable reduced_motion -> resets art transform and zeroes CRT flicker_intensity.
	t._art.scale = Vector2(1.05, 1.05)
	t._art.position = Vector2(-10.0, -5.0)
	t.settings.set_reduced_motion(true)
	t._on_settings_changed()
	var art_scale: Vector2 = t._art.scale
	var art_pos: Vector2 = t._art.position
	var flicker: float = float(t._crt.get_shader_parameter("flicker_intensity"))
	t.settings_menu.close()
	var dim_closed: bool = t._dim != null and not t._dim.visible
	var drift_rm: bool = not t._drift_active
	_release(t)
	_cleanup(store)
	if not dim_open or not dim_closed:
		return "settings _dim visibility wrong: open=%s closed=%s" % [str(dim_open), str(dim_closed)]
	if not drift_open or not drift_rm:
		return "drift must stop while settings open or reduced_motion on (open=%s rm=%s)" % [str(drift_open), str(drift_rm)]
	if cur_after != cur_before:
		return "ignored event moved settings cursor %d -> %d" % [cur_before, cur_after]
	if art_scale != Vector2.ONE or art_pos != Vector2.ZERO:
		return "reduced_motion did not reset _art transform: scale=%s pos=%s" % [str(art_scale), str(art_pos)]
	if flicker != 0.0:
		return "reduced_motion did not zero CRT flicker_intensity (got %.4f)" % flicker
	return "ok"


func test_title_text_scale_and_footer_clearance() -> String:
	var store := _store()
	var t := _title(store, [])
	if t._capture_label.offset_bottom > t._foot_label.offset_top:
		var cap_b: float = t._capture_label.offset_bottom
		var foot_t: float = t._foot_label.offset_top
		_release(t)
		_cleanup(store)
		return "capture label overlaps footer: %.1f > %.1f" % [cap_b, foot_t]
	t.settings.text_scale = 1.3
	t._on_settings_changed()
	var wm_sz: int = t._word_label.get_theme_font_size("font_size")
	var sub_sz: int = t._sub_label.get_theme_font_size("font_size")
	var btn_sz: int = t.menu_buttons[0].get_theme_font_size("font_size")
	var foot_sz: int = t._foot_label.get_theme_font_size("font_size")
	_release(t)
	_cleanup(store)
	if wm_sz != int(round(float(TitleScreen.WORDMARK_SIZE) * 1.3)):
		return "wordmark did not scale to 1.3x: %d" % wm_sz
	if sub_sz != int(round(float(TitleScreen.SUBTITLE_SIZE) * 1.3)):
		return "subtitle did not scale to 1.3x: %d" % sub_sz
	if btn_sz != int(round(float(TitleScreen.BUTTON_FONT_SIZE) * 1.3)):
		return "menu button did not scale to 1.3x: %d" % btn_sz
	if foot_sz != int(round(float(TitleScreen.FOOTER_SIZE) * 1.3)):
		return "footer did not scale to 1.3x: %d" % foot_sz
	return "ok"


func test_title_disabled_continue_alpha_and_locale_retranslation() -> String:
	var store := _store()
	var p := MetaProfile.new()
	p.rescues_completed = 1
	p.consultants = ["enforcement"] as Array[String]
	store.save_profile(p)
	Loc.set_locale(Loc.LOCALE_EN)
	var t := _title(store, [])
	var cont: Button = t.menu_buttons[1]
	var norm_sb := cont.get_theme_stylebox("normal") as StyleBoxFlat
	var dis_sb := cont.get_theme_stylebox("disabled") as StyleBoxFlat
	var dis_col: Color = cont.get_theme_color("font_disabled_color")
	var en_wm: String = t._word_label.text
	var en_sub: String = t._sub_label.text
	var en_foot: String = t._foot_label.text
	var en_cap: String = t._capture_label.text
	var en_btn0: String = t.menu_buttons[0].text
	t.settings.set_locale(Loc.LOCALE_PSEUDO)
	t._on_settings_changed()
	var ps_wm: String = t._word_label.text
	var ps_sub: String = t._sub_label.text
	var ps_foot: String = t._foot_label.text
	var ps_cap: String = t._capture_label.text
	var ps_btn0: String = t.menu_buttons[0].text
	Loc.set_locale(Loc.LOCALE_EN)
	_release(t)
	_cleanup(store)
	if not is_equal_approx(norm_sb.bg_color.a, 1.0):
		return "normal button fill must stay opaque (got alpha=%.2f)" % norm_sb.bg_color.a
	if not is_equal_approx(dis_sb.bg_color.a, 0.90) or not is_equal_approx(dis_col.a, 0.8):
		return "disabled Continue alpha wrong: fill=%.2f font=%.2f" % [dis_sb.bg_color.a, dis_col.a]
	if ps_wm == en_wm or ps_sub == en_sub or ps_foot == en_foot or ps_cap == en_cap or ps_btn0 == en_btn0:
		return "title screen text did not re-translate on locale change"
	return "ok"


func test_title_drift_quantizes_at_12fps_and_freezes_under_reduced_motion() -> String:
	var src: String = FileAccess.get_file_as_string("res://scenes/title.gd")
	if src.contains("create_tween("):
		return "title.gd must use quantized 12 fps HudMotion drift instead of create_tween()"
	var store := _store()
	var t := _title(store, [])
	var active_init: bool = t._drift_active
	var scale0: Vector2 = t._art.scale
	var pos0: Vector2 = t._art.position
	# Advance within drawing 0 (< 83.3 ms): pose must hold exactly still.
	t.advance_drift(0.03)
	t.advance_drift(0.03)
	var scale_hold: Vector2 = t._art.scale
	var pos_hold: Vector2 = t._art.position
	# Cross into later 12 fps drawings using normal frame deltas (below suspend threshold).
	for _i in 20:
		t.advance_drift(0.1)
	var pose_step: Dictionary = t.drift_transform_at(t._drift_time)
	var scale_step: Vector2 = t._art.scale
	var pos_step: Vector2 = t._art.position
	# Wake-sized delta must be ignored.
	var t_before_wake: float = t._drift_time
	t.advance_drift(SimClock.SUSPEND_THRESHOLD + 1.0)
	var t_after_wake: float = t._drift_time
	# Turning CRT off keeps stepped drift running while reduced_motion is off.
	t.settings.crt_filter = false
	t._on_settings_changed()
	var proc_drift_only: bool = t.is_processing() and t._drift_active
	# Opening settings stops drift and disables _process when CRT is off.
	t._on_settings_pressed()
	var stopped_for_settings: bool = not t._drift_active and not t.is_processing()
	var t_before_paused: float = t._drift_time
	t.advance_drift(1.0)
	var t_after_paused: float = t._drift_time
	# Enabling reduced_motion resets transform and keeps _process disabled.
	t.settings.set_reduced_motion(true)
	t._on_settings_changed()
	t.settings_menu.close()
	var rm_ok: bool = not t._drift_active and not t.is_processing() and t._art.scale == Vector2.ONE and t._art.position == Vector2.ZERO
	_release(t)
	_cleanup(store)
	if not active_init:
		return "title drift should be active initially when reduced_motion is false"
	if scale_hold != scale0 or pos_hold != pos0:
		return "title drift must hold within a 12 fps drawing (%s vs %s)" % [str(pos0), str(pos_hold)]
	if scale_step == scale0 or pos_step == pos0:
		return "title drift did not advance after crossing 12 fps ticks"
	if scale_step != pose_step["scale"] or pos_step != pose_step["position"]:
		return "title art transform does not match drift_transform_at()"
	if t_after_wake != t_before_wake:
		return "wake-sized delta moved title drift clock"
	if not proc_drift_only:
		return "title _process should stay on for 12 fps drift even when CRT is off"
	if not stopped_for_settings or t_after_paused != t_before_paused:
		return "opening settings must pause title drift immediately"
	if not rm_ok:
		return "reduced_motion must reset title drift and disable _process"
	return "ok"


func test_title_polish_viewport_styles_subtitle_flicker_and_sfx() -> String:
	var store := _store()
	var changes: Array = []
	var t := _title(store, changes)
	var disable_3d_ok: bool = t._stage.disable_3d
	var b0: Button = t.menu_buttons[0]
	var b1: Button = t.menu_buttons[1]
	var cached_ok: bool = (
		t._button_styles.size() == 5
		and b0.get_theme_stylebox("normal") == b1.get_theme_stylebox("normal")
		and b0.get_theme_stylebox("focus") == b1.get_theme_stylebox("focus")
		and (b0.get_theme_stylebox("normal") as StyleBoxFlat).shadow_size == 0
	)
	var sub_font_ok: bool = t._sub_label.get_theme_font("font") == HudTheme.role_font(HudTheme.ROLE_TITLE)

	# CRT flicker_time wraps modulo TAU and pauses while settings are open even with CRT on.
	t.settings.crt_filter = true
	t.settings.reduced_motion = false
	t._apply_crt()
	t._flicker_time = TAU - 0.02
	t._process(0.05)
	var wrapped_t: float = float(t._crt.get_shader_parameter("flicker_time"))
	var wrapped_ok: bool = wrapped_t >= 0.0 and wrapped_t < 0.1

	t._on_settings_pressed()
	var open_proc: bool = t.is_processing()
	var t_before_open: float = float(t._crt.get_shader_parameter("flicker_time"))
	t._process(0.1)
	var t_after_open: float = float(t._crt.get_shader_parameter("flicker_time"))
	var modal_open_sfx: String = str(t.audio.recent_sound_events[0]["sound_id"]) if not t.audio.recent_sound_events.is_empty() else ""

	t.settings_menu.close()
	var modal_close_sfx: String = str(t.audio.recent_sound_events[0]["sound_id"]) if not t.audio.recent_sound_events.is_empty() else ""

	t._move_focus(1)
	var nav_sfx: String = str(t.audio.recent_sound_events[0]["sound_id"]) if not t.audio.recent_sound_events.is_empty() else ""

	t.menu_buttons[0].pressed.emit()
	MainScene.launch_mode = ""
	var launch_sfx: String = str(t.audio.recent_sound_events[0]["sound_id"]) if not t.audio.recent_sound_events.is_empty() else ""

	_release(t)
	_cleanup(store)
	if not disable_3d_ok:
		return "TitleScreen SubViewport must set disable_3d = true"
	if not cached_ok:
		return "TitleScreen must cache 5 shared StyleBoxFlat instances with shadow_size = 0"
	if not sub_font_ok:
		return "TitleScreen _sub_label must use HudTheme.role_font(HudTheme.ROLE_TITLE)"
	if not wrapped_ok:
		return "TitleScreen flicker_time did not wrap mod TAU: %.4f" % wrapped_t
	if open_proc or t_after_open != t_before_open:
		return "TitleScreen must pause _process and CRT flicker_time while settings_menu.is_open"
	if modal_open_sfx != TactileAudio.MODAL_OPEN or modal_close_sfx != TactileAudio.MODAL_CLOSE:
		return "TitleScreen settings SFX wrong: open=%s close=%s" % [modal_open_sfx, modal_close_sfx]
	if nav_sfx != TactileAudio.NAV_TICK or launch_sfx != TactileAudio.KEY_CLICK_DOWN:
		return "TitleScreen nav/launch SFX wrong: nav=%s launch=%s" % [nav_sfx, launch_sfx]
	var src: String = FileAccess.get_file_as_string("res://scenes/title.gd")
	if not src.contains("Loc.is_locale_pinned_by_env()") or not src.contains("TactileAudio.sync_audio_buses("):
		return "title.gd must reuse Loc.is_locale_pinned_by_env() and TactileAudio.sync_audio_buses()"
	if src.contains("func _locale_pinned_by_env(") or src.contains("AudioServer.set_bus_volume_db("):
		return "title.gd must not duplicate env-locale check or AudioServer bus loop"
	return "ok"


func test_crt_shader_defaults_and_main_tscn_clarity() -> String:
	var shader_src: String = FileAccess.get_file_as_string("res://shaders/crt_retro.gdshader")
	var want_defaults: Dictionary = {
		"scanline_intensity": 0.12,
		"vignette_opacity": 0.25,
		"aberration_amount": 0.0004,
		"curvature": 0.01,
		"phosphor_glow": 0.08,
	}
	for param in want_defaults:
		var rx := RegEx.new()
		rx.compile("uniform float %s[^=]*=\\s*([0-9.]+);" % param)
		var m := rx.search(shader_src)
		if m == null:
			return "crt_retro.gdshader missing default for %s" % param
		var got: float = float(m.get_string(1))
		if not is_equal_approx(got, float(want_defaults[param])):
			return "crt_retro.gdshader %s default is %s, want %s" % [param, str(got), str(want_defaults[param])]
	var tscn_src: String = FileAccess.get_file_as_string("res://scenes/main.tscn")
	for stale in ["scanline_intensity", "curvature", "vignette_opacity", "aberration_amount", "phosphor_glow"]:
		if tscn_src.contains("shader_parameter/" + stale):
			return "main.tscn must not carry stale CRT override shader_parameter/%s" % stale
	if not is_equal_approx(TitleScreen.BUTTON_DISABLED_FILL_ALPHA, 0.90) or not is_equal_approx(TitleScreen.BUTTON_REST_FILL.a, 1.0):
		return "TitleScreen button alpha wrong: disabled=%.2f rest=%.2f" % [TitleScreen.BUTTON_DISABLED_FILL_ALPHA, TitleScreen.BUTTON_REST_FILL.a]
	return "ok"


func test_title_settings_audio_wiring_single_sfx_and_stick_flick_release() -> String:
	var store := _store()
	var t := _title(store, [])
	var wired_audio: bool = t.settings_menu.audio == t.audio
	var signal_connected: bool = t.audio.sound_played.is_connected(t._on_sound_played)
	var heard: Array = []
	t.audio.sound_played.connect(func(id, _bus, _db, _p): heard.append(id))

	# 1. Opening and closing Settings emit exactly one MODAL_OPEN and one MODAL_CLOSE (no duplicates).
	t.audio.advance_time(1.0)
	t._on_settings_pressed()
	var open_count: int = heard.count(TactileAudio.MODAL_OPEN)
	heard.clear()
	t.audio.advance_time(1.0)
	t.settings_menu.move(1)
	var move_ok: bool = heard.has(TactileAudio.NAV_TICK)
	heard.clear()
	t.audio.advance_time(1.0)
	t.settings_menu.close()
	var close_count: int = heard.count(TactileAudio.MODAL_CLOSE)

	# 2. Direct stick flick down -> up -> down without neutral 0.0 releases via get_action_strength().
	var down := InputEventJoypadMotion.new()
	down.axis = JOY_AXIS_LEFT_Y
	down.axis_value = 1.0
	var up := InputEventJoypadMotion.new()
	up.axis = JOY_AXIS_LEFT_Y
	up.axis_value = -1.0
	# Focus starts on Settings (index 2, Continue disabled).
	t.cursor = 0
	t._held.clear()
	t._input(down)
	var after_d1: int = t.cursor
	t._input(up)
	var after_u1: int = t.cursor
	t._input(down)
	var after_d2: int = t.cursor

	_release(t)
	_cleanup(store)
	if not wired_audio:
		return "TitleScreen.build_screen() must assign settings_menu.audio = audio"
	if not signal_connected:
		return "TitleScreen._build_audio() must connect audio.sound_played"
	if open_count != 1 or close_count != 1 or not move_ok:
		return "TitleScreen settings SFX wrong: open=%d close=%d move_ok=%s" % [open_count, close_count, str(move_ok)]
	if after_d1 != 2 or after_u1 != 0 or after_d2 != 2:
		return "TitleScreen direct stick flick swallowed: d1=%d u1=%d d2=%d" % [after_d1, after_u1, after_d2]
	return "ok"


func test_title_subviewport_snap_fbo_shrink_and_colorblind_tint() -> String:
	var store := _store()
	var t := _title(store, [])
	var bad: Array[String] = []
	if not t._stage.snap_2d_transforms_to_pixel:
		bad.append("TitleScreen SubViewport missing snap_2d_transforms_to_pixel = true")

	t.settings.crt_filter = false
	t._apply_crt()
	if t._stage.size != Vector2i(2, 2):
		bad.append("TitleScreen SubViewport did not shrink to 2x2 when CRT off: %s" % str(t._stage.size))
	if t._view.stretch:
		bad.append("TitleScreen SubViewportContainer stretch should be false when CRT off")

	t.settings.crt_filter = true
	t.settings.palette = Palette.DEFAULT
	t._apply_crt()
	if t._stage.size != Vector2i(1280, 800):
		bad.append("TitleScreen SubViewport did not restore 1280x800 when CRT on: %s" % str(t._stage.size))
	if t._view.size.x < 2.0 and t._view.stretch:
		bad.append("TitleScreen SubViewportContainer stretch should stay false off-tree when size < 2x2")
	var def_tint: Color = t._crt.get_shader_parameter("phosphor_tint")
	if not def_tint.is_equal_approx(CrtPipeline.CRT_NEUTRAL_WARM_TINT):
		bad.append("TitleScreen DEFAULT tint mismatch: %s" % str(def_tint))

	for cb_pal in [Palette.DEUTERANOPIA, Palette.PROTANOPIA]:
		t.settings.palette = cb_pal
		t._apply_crt()
		var cb_tint: Color = t._crt.get_shader_parameter("phosphor_tint")
		if not cb_tint.is_equal_approx(Color(1.0, 1.0, 1.0, 1.0)):
			bad.append("TitleScreen %s tint expected pure white, got %s" % [cb_pal, str(cb_tint)])

	t.settings.palette = Palette.DEFAULT
	t._apply_crt()
	var restored_tint: Color = t._crt.get_shader_parameter("phosphor_tint")
	if not restored_tint.is_equal_approx(CrtPipeline.CRT_NEUTRAL_WARM_TINT):
		bad.append("TitleScreen did not restore neutral-warm tint after exiting colorblind palette: %s" % str(restored_tint))

	_release(t)
	_cleanup(store)
	return "ok" if bad.is_empty() else "; ".join(PackedStringArray(bad))


func test_title_settings_slider_drag_and_out_of_bounds_release() -> String:
	var store := _store()
	var t := _title(store, [])
	t._on_settings_pressed()
	var sv: SettingsView = t._settings_view
	var vol_row: int = -1
	for i in t.settings_menu.rows().size():
		if int(t.settings_menu.rows()[i]["kind"]) == SettingsMenu.Row.ALERT_VOLUME:
			vol_row = i
			break
	if vol_row < 0:
		_release(t)
		_cleanup(store)
		return "ALERT_VOLUME row not found"
	var bad: Array[String] = []
	var origin: Vector2 = t._settings_panel.position + sv.position
	var tr_rect: Rect2 = sv._slider_track_rect(vol_row)
	var y_mid: float = tr_rect.get_center().y

	var mk_lmb := func(pos: Vector2, pressed: bool) -> InputEventMouseButton:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = pressed
		ev.position = pos
		return ev

	# 1. Press -> drag -> release INSIDE SettingsView bounds.
	var p_start: Vector2 = origin + Vector2(tr_rect.position.x, y_mid)
	var p_drag_in: Vector2 = origin + Vector2(tr_rect.position.x + tr_rect.size.x * 0.3, y_mid)
	var mm_in := InputEventMouseMotion.new()
	mm_in.button_mask = MOUSE_BUTTON_MASK_LEFT
	mm_in.position = p_drag_in
	t._input(mk_lmb.call(p_start, true))
	if not sv._dragging_slider:
		bad.append("slider press did not set _dragging_slider")
	t._input(mm_in)
	if absf(t.settings.alert_volume - 0.3) > 0.001:
		bad.append("title slider drag to 30%% got %.3f" % t.settings.alert_volume)
	t._input(mk_lmb.call(p_drag_in, false))
	if sv._dragging_slider or sv._drag_slider_row != -1:
		bad.append("title in-bounds release did not clear _dragging_slider (drag=%s row=%d)" % [str(sv._dragging_slider), sv._drag_slider_row])

	# 2. Press -> drag -> release OUTSIDE SettingsView bounds.
	var p_drag_out: Vector2 = origin + Vector2(tr_rect.position.x + tr_rect.size.x * 0.8, y_mid)
	var mm_out := InputEventMouseMotion.new()
	mm_out.button_mask = MOUSE_BUTTON_MASK_LEFT
	mm_out.position = p_drag_out
	t._input(mk_lmb.call(p_start, true))
	t._input(mm_out)
	if absf(t.settings.alert_volume - 0.8) > 0.001:
		bad.append("title second slider drag to 80%% got %.3f" % t.settings.alert_volume)
	t._input(mk_lmb.call(Vector2(-150.0, -150.0), false))
	if sv._dragging_slider or sv._drag_slider_row != -1:
		bad.append("title out-of-bounds release did not clear _dragging_slider (drag=%s row=%d)" % [str(sv._dragging_slider), sv._drag_slider_row])
	var mm_after := InputEventMouseMotion.new()
	mm_after.button_mask = MOUSE_BUTTON_MASK_LEFT
	mm_after.position = origin + Vector2(tr_rect.position.x + tr_rect.size.x * 0.1, y_mid)
	t._input(mm_after)
	if absf(t.settings.alert_volume - 0.8) > 0.001:
		bad.append("title slider kept scrubbing after out-of-bounds release (vol=%.3f)" % t.settings.alert_volume)

	# 3. Close resets drag state via SettingsView.refresh().
	sv._dragging_slider = true
	sv._drag_slider_row = vol_row
	t.settings_menu.close()
	sv.refresh()
	if sv._dragging_slider or sv._drag_slider_row != -1:
		bad.append("SettingsView.refresh() while closed did not reset drag state")

	_release(t)
	_cleanup(store)
	return "ok" if bad.is_empty() else "; ".join(PackedStringArray(bad))
