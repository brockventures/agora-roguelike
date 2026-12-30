extends RefCounted
## Epic 6 (#124) motion: the map ring's stepped dash march and the ticker's fresh-line
## wipe-in. Both run on UI frame time only (never the sim clock), play on twos (12 drawings
## a second), stand still under the reduced-motion setting, and leave every capture and
## test settled: a scene driven by a script holds still unless a test freezes it at a phase.
## Reduced motion is an accessibility setting, default off, saved with settings.json and
## never with a run.

const TMP_ROOT := "user://test_tmp"
var _counter: int = 0


func _scene() -> Node:
	var scene = load("res://scenes/main.tscn").instantiate()
	scene.initialize_systems(RunController.new(null, 84))
	scene._resolve_child_nodes()
	scene._build_readouts()
	scene._refresh_readouts()
	return scene


func _store() -> SaveStore:
	_counter += 1
	return SaveStore.new("%s/motion_%d_%d" % [TMP_ROOT, Time.get_ticks_usec(), _counter])


func _cleanup(store: SaveStore) -> void:
	load("res://tests/test_save_load.gd")._rm_rf(store.dir)
	DirAccess.remove_absolute(TMP_ROOT)


func _act(action: String) -> InputEventAction:
	var e := InputEventAction.new()
	e.action = action
	e.pressed = true
	return e


# --- Reduced motion: a saved accessibility setting ---

func test_reduced_motion_defaults_off_and_round_trips_in_settings() -> String:
	var store := _store()
	var s := AccessibilitySettings.new()
	if s.reduced_motion:
		return "reduced motion must default to off"
	s.set_reduced_motion(true)
	if s.save(store) != OK:
		return "save failed"
	var back := AccessibilitySettings.load_from(store)
	var err := ""
	if not back.reduced_motion or not bool(back.to_dict()["reduced_motion"]):
		err = "reduced motion did not round-trip through settings.json"
	if err == "" and AccessibilitySettings.from_dict({"reduced_motion": "yes"}).reduced_motion:
		err = "a non-bool stored value should fall back to off"
	if err == "" and AccessibilitySettings.from_dict({"text_scale": 1.3}).reduced_motion:
		err = "a settings.json from before #124 should load with motion on"
	s.reset_defaults()
	if err == "" and s.reduced_motion:
		err = "reset should restore full motion"
	_cleanup(store)
	return "ok" if err == "" else err


func test_reduced_motion_is_not_part_of_a_run_save() -> String:
	var rc := RunController.new(null, 84)
	var blob: String = var_to_str(rc.to_dict()) if rc.has_method("to_dict") else ""
	if blob.find("reduced_motion") >= 0:
		return "the run state must not carry the a11y setting"
	var store := _store()
	var m: MainScene = load("res://scenes/main.gd").new()
	m.enable_persistence(store)
	m.start_new_run(5)
	m.settings.set_reduced_motion(true)
	var saved: Dictionary = store.load_settings()
	m.free()
	_cleanup(store)
	return "ok" if saved.get("reduced_motion", false) == true else "settings.json missing reduced_motion: %s" % str(saved)


func test_settings_menu_has_a_reduced_motion_row_on_the_gamepad() -> String:
	var menu := SettingsMenu.new(AccessibilitySettings.new())
	menu.open()
	var row := -1
	for i in menu.rows().size():
		if int(menu.rows()[i]["kind"]) == SettingsMenu.Row.REDUCED_MOTION:
			row = i
	if row < 0:
		return "no reduced-motion row"
	for i in row:
		menu.handle_event(_act("ui_down"))
	if menu.cursor != row:
		return "D-pad did not reach the row"
	var off_text: String = menu.row_text(row, menu.rows()[row])
	menu.handle_event(_act("ui_accept"))
	if not menu.settings.reduced_motion or menu.row_text(row, menu.rows()[row]).find("On") < 0 or off_text.find("Off") < 0:
		return "A should turn reduced motion on: %s / %s" % [off_text, menu.row_text(row, menu.rows()[row])]
	menu.handle_event(_act("ui_left"))
	return "ok" if not menu.settings.reduced_motion else "Left/Right should toggle it back off"


# --- Ring march ---

func test_ring_marches_in_whole_drawings_and_loops() -> String:
	var scene := _scene()
	var got: Array = []
	for k in 9:
		scene.freeze_motion_at(float(k) / MainScene.MOTION_FPS)
		got.append(scene.ring_march_px())
	# Mid-drawing times hold the drawing: 12 fps, no tween.
	scene.freeze_motion_at(0.5 / MainScene.MOTION_FPS)
	var held0: float = scene.ring_march_px()
	scene.freeze_motion_at(1.9 / MainScene.MOTION_FPS)
	var held1: float = scene.ring_march_px()
	scene.free()
	if got != [0.0, 7.0, 14.0, 21.0, 0.0, 7.0, 14.0, 21.0, 0.0]:
		return "the dashes should march 7 px a drawing over 4 drawings, then loop: %s" % str(got)
	if held0 != 0.0 or held1 != 7.0:
		return "a drawing must hold between ticks, got %f then %f" % [held0, held1]
	return "ok"


func test_ring_draw_phase_changes_the_ring_and_is_repeatable() -> String:
	var scene := _scene()
	scene.freeze_motion_at(0.0)
	var a: float = scene.ring_march_px()
	scene.freeze_motion_at(1.0 / MainScene.MOTION_FPS)
	var b: float = scene.ring_march_px()
	scene.freeze_motion_at(1.0 / MainScene.MOTION_FPS)
	var b2: float = scene.ring_march_px()
	scene.free()
	return "ok" if a != b and b == b2 else "phases should differ between drawings and repeat for the same time (%f %f %f)" % [a, b, b2]


func test_motion_runs_on_ui_frame_time_not_the_sim_clock() -> String:
	var scene := _scene()
	scene.run_motion_from(0.0)
	var rc: RunController = scene.controller
	rc.sim_clock.paused = true
	rc.sim_clock.speed = 1
	scene.advance_motion(0.1)
	var paused_t: float = scene.ui_time
	rc.sim_clock.paused = false
	rc.sim_clock.speed = 4
	scene.advance_motion(0.1)
	var fast_t: float = scene.ui_time
	# Sim time passing leaves UI time alone.
	var before: float = scene.ui_time
	scene.loop.advance(1.0 / 60.0 + 0.0001)
	var after_loop: float = scene.ui_time
	# A wake-sized raw delta is dropped, as everywhere else.
	scene.advance_motion(SimClock.SUSPEND_THRESHOLD + 1.0)
	var after_wake: float = scene.ui_time
	scene.free()
	if not is_equal_approx(paused_t, 0.1) or not is_equal_approx(fast_t, 0.2):
		return "UI time should advance by the raw delta whatever the pause or speed: %f %f" % [paused_t, fast_t]
	if after_loop != before:
		return "advancing the sim moved UI time"
	return "ok" if after_wake == after_loop else "a wake-sized delta moved UI time"


func test_a_scripted_scene_starts_settled() -> String:
	var scene := _scene()
	scene.advance_motion(1.0)
	var t: float = scene.ui_time
	var ring: float = scene.ring_march_px()
	scene.free()
	return "ok" if t == 0.0 and ring == 0.0 else "a scene under a SceneTree script must not animate (t=%f ring=%f)" % [t, ring]


func test_reduced_motion_holds_the_ring_still() -> String:
	var scene := _scene()
	scene.freeze_motion_at(1.0 / MainScene.MOTION_FPS)
	var moving: float = scene.ring_march_px()
	scene.settings.reduced_motion = true
	var still: float = scene.ring_march_px()
	scene.free()
	return "ok" if moving == 7.0 and still == 0.0 else "reduced motion should settle the ring (%f -> %f)" % [moving, still]


# --- Ticker wipe ---

func _fresh_line_scene() -> Node:
	var scene := _scene()
	# The seeded lines were there on the first refresh: they never wipe.
	scene.hud.post_headline("Belt Authority raises the Ceres lane toll to 25 CR.", "REGULATION", "WARNING")
	scene.freeze_motion_at(10.0)
	scene._refresh_readouts()
	return scene


func _revealed(scene: Node, row: int) -> float:
	var cover: Control = scene.ticker_wipes[row]
	if not cover.visible:
		return 1.0
	return (cover.position.x - 12.0) / (scene.ticker_panel.size.x - 24.0)


func test_ticker_wipes_a_fresh_line_in_three_drawings() -> String:
	var scene := _fresh_line_scene()
	var got: Array = []
	for k in 5:
		scene.freeze_motion_at(10.0 + float(k) / MainScene.MOTION_FPS)
		scene._refresh_readouts()
		got.append(snappedf(_revealed(scene, 0), 0.001))
	var older: float = _revealed(scene, 1)
	scene.free()
	# Hard cuts in thirds (ag-wipe, steps(3)): nothing, a third, two thirds, whole, whole.
	if got != [0.0, 0.333, 0.667, 1.0, 1.0]:
		return "the fresh line should reveal in thirds over three drawings: %s" % str(got)
	return "ok" if older == 1.0 else "an older line must not wipe (row 1 revealed %f)" % older


func test_ticker_wipe_is_repeatable_and_does_not_replay() -> String:
	var scene := _fresh_line_scene()
	scene.freeze_motion_at(10.0 + 1.0 / MainScene.MOTION_FPS)
	scene._refresh_readouts()
	var a: float = _revealed(scene, 0)
	scene._refresh_readouts()
	scene._refresh_readouts()
	var b: float = _revealed(scene, 0)
	scene.freeze_motion_at(20.0)
	scene._refresh_readouts()
	var done: float = _revealed(scene, 0)
	# Going back in time on the same line does not make it wipe again from a later refresh.
	scene.freeze_motion_at(30.0)
	scene._refresh_readouts()
	var later: float = _revealed(scene, 0)
	scene.free()
	if a != b:
		return "refreshing at the same time changed the wipe (%f vs %f)" % [a, b]
	return "ok" if done == 1.0 and later == 1.0 else "a settled line wiped again"


func test_settled_scene_and_reduced_motion_show_ticker_lines_whole() -> String:
	var scene := _scene()
	scene.hud.post_headline("Raiders reported off the Mars lane; escorts advised.", "PIRACY", "WARNING")
	scene._refresh_readouts()
	var settled: float = _revealed(scene, 0)
	scene.freeze_motion_at(10.0)
	scene.hud.post_headline("Refinancing window opens; margin calls on overdue notes.", "DEBT", "INFO")
	scene._refresh_readouts()
	var wiping: float = _revealed(scene, 0)
	scene.settings.reduced_motion = true
	scene._refresh_readouts()
	var reduced: float = _revealed(scene, 0)
	scene.free()
	if settled != 1.0:
		return "a settled scene shows a fresh line whole, got %f" % settled
	if wiping != 0.0:
		return "the test did not catch a line mid-wipe (%f)" % wiping
	return "ok" if reduced == 1.0 else "reduced motion should show the line whole, got %f" % reduced


func test_wipe_cover_matches_the_strip_and_the_row() -> String:
	var scene := _fresh_line_scene()
	scene.freeze_motion_at(10.0 + 1.0 / MainScene.MOTION_FPS)
	scene._refresh_readouts()
	var cover: HudKit.Plate = scene.ticker_wipes[0]
	var strip: StyleBoxFlat = scene.ticker_panel.get_theme_stylebox("panel") as StyleBoxFlat
	var chip: Control = scene.ticker_chips[0]
	var ok_color: bool = strip != null and cover.fill.is_equal_approx(strip.bg_color)
	var ok_rect: bool = cover.visible and cover.position.x > chip.position.x and cover.position.x + cover.size.x <= scene.ticker_panel.size.x + 0.5
	var ok_row: bool = cover.position.y <= chip.position.y and cover.position.y + cover.size.y >= chip.position.y + chip.size.y
	scene.free()
	if not ok_color:
		return "the cover must be the strip's own colour"
	return "ok" if ok_rect and ok_row else "the cover does not span the unrevealed part of the row"


# --- HudMotion wiring (#227): focus boil, modal drop, trade flash, map beacon ---

func test_focus_boil_applies_only_to_single_active_focus_bar_and_respects_reduced_motion() -> String:
	var scene := _scene()
	# Put focus on the order book ladder so sidebar_focus_bar is visible.
	scene.hud.gamepad_focus.current_zone = GamepadFocus.Zone.ORDER_BOOK
	scene._mark_ui_dirty()
	scene._refresh_readouts()
	if not scene.sidebar_focus_bar.visible:
		scene.free()
		return "expected sidebar_focus_bar visible on ORDER_BOOK zone"
	var base_pos: Vector2 = (scene._ladder["cursor_rect"] as Rect2).position
	if scene.focus_boil_offset() != Vector2.ZERO or scene.sidebar_focus_bar.position != base_pos:
		scene.free()
		return "settled scene must not boil focus bar"
	scene.freeze_motion_at(1.0 / HudMotion.FPS)
	scene._refresh_readouts()
	var off1: Vector2 = scene.sidebar_focus_bar.position - base_pos
	var active1_ok: bool = scene._active_focus_bar == scene.sidebar_focus_bar
	# Mid-drawing holds drawing 1's pose.
	scene.freeze_motion_at(1.6 / HudMotion.FPS)
	scene._refresh_readouts()
	var off1_hold: Vector2 = scene.sidebar_focus_bar.position - base_pos
	scene.freeze_motion_at(2.0 / HudMotion.FPS)
	scene._refresh_readouts()
	var off2: Vector2 = scene.sidebar_focus_bar.position - base_pos
	# Reduced motion settles immediately to ZERO.
	scene.settings.reduced_motion = true
	scene._refresh_readouts()
	var off_rm: Vector2 = scene.sidebar_focus_bar.position - base_pos
	# Switch to modal with selectable cursor (PHASE_PERKS): only resolution_focus_bar boils.
	scene.settings.reduced_motion = false
	scene.loop.overlay_state = M0Loop.OVERLAY_COLLAPSED
	scene.loop.collapse_phase = M0Loop.PHASE_PERKS
	scene.freeze_motion_at(1.0 / HudMotion.FPS)
	scene._refresh_readouts()
	var modal_active_ok: bool = scene._active_focus_bar == scene.resolution_focus_bar
	var modal_res_vis: bool = scene.resolution_focus_bar.visible
	var modal_side_vis: bool = scene.sidebar_focus_bar.visible
	var modal_boil: Vector2 = scene.focus_boil_offset()
	scene.free()
	if not active1_ok:
		return "active focus bar should be sidebar_focus_bar on ORDER_BOOK"
	if not off1.is_equal_approx(HudMotion.boil_offset(1)):
		return "drawing 1 boil mismatch: %s" % str(off1)
	if off1_hold != off1:
		return "focus boil must hold between 12 fps ticks (%s vs %s)" % [str(off1), str(off1_hold)]
	if not off2.is_equal_approx(HudMotion.boil_offset(2)):
		return "drawing 2 boil mismatch: %s" % str(off2)
	if off_rm != Vector2.ZERO:
		return "reduced_motion must zero focus boil, got %s" % str(off_rm)
	if not modal_res_vis or modal_side_vis or not modal_active_ok:
		return "only resolution_focus_bar may boil while perks modal is open (res=%s side=%s)" % [str(modal_res_vis), str(modal_side_vis)]
	if not modal_boil.is_equal_approx(HudMotion.boil_offset(1)):
		return "modal focus bar boil mismatch: %s" % str(modal_boil)
	return "ok"


func test_modal_drop_steps_quantized_and_settles_to_zero() -> String:
	var scene := _scene()
	# Settled mode: no drop offset.
	scene.loop.overlay_state = M0Loop.OVERLAY_CHAPTER_11
	scene._refresh_readouts()
	var settled_off: float = scene.resolution_modal.position.y - scene._res_base_pos.y
	# Close and reopen in live frozen motion.
	scene.loop.overlay_state = M0Loop.OVERLAY_NONE
	scene._refresh_readouts()
	scene.freeze_motion_at(10.0)
	scene.loop.overlay_state = M0Loop.OVERLAY_CHAPTER_11
	scene._refresh_readouts()
	var base_y: float = scene._res_base_pos.y
	var y0: float = scene.resolution_modal.position.y - base_y
	scene.freeze_motion_at(10.0 + 0.5 / HudMotion.FPS)
	scene._refresh_readouts()
	var y0_hold: float = scene.resolution_modal.position.y - base_y
	scene.freeze_motion_at(10.0 + 1.0 / HudMotion.FPS)
	scene._refresh_readouts()
	var y1: float = scene.resolution_modal.position.y - base_y
	scene.freeze_motion_at(10.0 + 2.0 / HudMotion.FPS)
	scene._refresh_readouts()
	var y2: float = scene.resolution_modal.position.y - base_y
	scene.freeze_motion_at(10.0 + 3.0 / HudMotion.FPS)
	scene._refresh_readouts()
	var y3: float = scene.resolution_modal.position.y - base_y
	# Reduced motion disables drop entirely.
	scene.loop.overlay_state = M0Loop.OVERLAY_NONE
	scene._refresh_readouts()
	scene.settings.reduced_motion = true
	scene.freeze_motion_at(20.0)
	scene.loop.overlay_state = M0Loop.OVERLAY_CHAPTER_11
	scene._refresh_readouts()
	var y_rm: float = scene.resolution_modal.position.y - scene._res_base_pos.y
	scene.free()
	if settled_off != 0.0:
		return "settled modal must have 0 drop offset, got %f" % settled_off
	if not is_equal_approx(y0, -HudMotion.DROP_PX):
		return "drawing 0 modal drop should be -%.1f, got %f" % [HudMotion.DROP_PX, y0]
	if y0_hold != y0:
		return "modal drop must hold between 12 fps ticks (%f vs %f)" % [y0, y0_hold]
	if not (y1 > y0 and y1 < 0.0):
		return "drawing 1 modal drop should descend toward 0, got %f" % y1
	if y2 <= 0.0:
		return "drawing 2 modal drop should overshoot positive, got %f" % y2
	if y3 != 0.0:
		return "modal drop must settle cleanly to 0.0, got %f" % y3
	if y_rm != 0.0:
		return "reduced_motion modal must open with 0 drop offset, got %f" % y_rm
	return "ok"


func test_trade_flash_decays_in_three_quantized_steps_and_respects_reduced_motion() -> String:
	var scene := _scene()
	var flash_rect: ColorRect = scene._ticket["flash"]
	# Settled mode never flashes.
	scene.trigger_trade_flash("BUY")
	if scene.trade_flash_alpha() != 0.0 or flash_rect.visible:
		scene.free()
		return "settled scene must not show trade flash"
	scene.freeze_motion_at(20.0)
	scene.hud.gamepad_focus.order_executed.emit({"side": "BUY"})
	var got: Array[float] = []
	var vis: Array[bool] = []
	for k in 5:
		scene.freeze_motion_at(20.0 + float(k) / HudMotion.FPS)
		scene._apply_trade_flash()
		got.append(snappedf(scene.trade_flash_alpha(), 0.001))
		vis.append(flash_rect.visible)
	# Mid-drawing hold and reduced_motion cut.
	scene.freeze_motion_at(30.0)
	scene.trigger_trade_flash("SELL")
	var a0: float = scene.trade_flash_alpha()
	scene.freeze_motion_at(30.0 + 0.6 / HudMotion.FPS)
	var a0_hold: float = scene.trade_flash_alpha()
	scene.settings.reduced_motion = true
	scene._apply_trade_flash()
	var a_rm: float = scene.trade_flash_alpha()
	var vis_rm: bool = flash_rect.visible
	scene.free()
	if got != [1.0, 0.667, 0.333, 0.0, 0.0]:
		return "expected 3-step trade flash decay, got %s" % str(got)
	if vis != [true, true, true, false, false]:
		return "trade flash visibility mismatch: %s" % str(vis)
	if a0_hold != a0:
		return "trade flash must hold within a 12 fps drawing (%f vs %f)" % [a0, a0_hold]
	if a_rm != 0.0 or vis_rm:
		return "reduced_motion must cancel trade flash immediately (a=%f vis=%s)" % [a_rm, str(vis_rm)]
	return "ok"


func test_map_beacon_pulse_steps_at_12fps_and_respects_reduced_motion() -> String:
	var scene := _scene()
	if scene.map_pulse_phase() != 0.0 or scene.map_beacon_radius() != 0.0:
		scene.free()
		return "settled scene must return 0.0 beacon pulse"
	var phases: Array[float] = []
	var radii: Array[float] = []
	for k in HudMotion.PULSE_PERIOD_DRAWINGS + 1:
		scene.freeze_motion_at(float(k) / HudMotion.FPS)
		phases.append(snappedf(scene.map_pulse_phase(), 0.001))
		radii.append(scene.map_beacon_radius(30.0, 12.0))
	scene.freeze_motion_at(1.7 / HudMotion.FPS)
	var held1: float = scene.map_pulse_phase()
	scene.settings.reduced_motion = true
	var rm_phase: float = scene.map_pulse_phase()
	var rm_radius: float = scene.map_beacon_radius(30.0, 12.0)
	scene.free()
	if phases[0] != 0.0 or phases[HudMotion.PULSE_PERIOD_DRAWINGS] != 0.0:
		return "beacon pulse must loop cleanly over period %d: %s" % [HudMotion.PULSE_PERIOD_DRAWINGS, str(phases)]
	if not is_equal_approx(held1, HudMotion.pulse_phase(1)):
		return "beacon pulse must hold between 12 fps ticks (got %f)" % held1
	for i in range(1, HudMotion.PULSE_PERIOD_DRAWINGS):
		if radii[i] <= radii[i - 1]:
			return "beacon radius should expand across drawings: %s" % str(radii)
	if rm_phase != 0.0 or rm_radius != 0.0:
		return "reduced_motion must zero beacon pulse (%f, %f)" % [rm_phase, rm_radius]
	return "ok"


func test_run_restart_resets_ticker_wipe_and_trade_flash() -> String:
	var scene := _scene()
	# Run 1: post a fresh headline (seq 4), let its wipe finish, and trigger a trade flash.
	scene.freeze_motion_at(10.0)
	scene.hud.post_headline("Run 1 headline occupying seq 4.", "MARKET", "INFO")
	var seq1: int = scene.hud._headline_seq
	scene._refresh_readouts()
	var r1_start: float = _revealed(scene, 0)
	scene.freeze_motion_at(10.0 + 3.0 / MainScene.MOTION_FPS)
	scene._refresh_readouts()
	var r1_done: float = _revealed(scene, 0)
	scene.trigger_trade_flash("BUY")
	var flash_rect: ColorRect = scene._ticket["flash"]
	if r1_start != 0.0 or r1_done != 1.0 or scene._trade_flash_born < 0.0 or not flash_rect.visible:
		scene.free()
		return "Run 1 setup failed: r1_start=%f r1_done=%f flash_born=%f flash_vis=%s" % [r1_start, r1_done, scene._trade_flash_born, str(flash_rect.visible)]

	# Restart into Run 2: wipe tracking, ticker seq cache, and trade flash must reset.
	scene.loop.start_next_run()
	var err := ""
	if not scene.chrome_view._wipe_born.is_empty():
		err = "_wipe_born leaked across restart: %s" % str(scene.chrome_view._wipe_born)
	elif scene.chrome_view._wipe_primed:
		err = "_wipe_primed must reset to false on restart"
	elif not scene.chrome_view._ticker_seqs.is_empty():
		err = "_ticker_seqs leaked across restart: %s" % str(scene.chrome_view._ticker_seqs)
	elif scene.chrome_view._ticker_wipe_fracs.size() != scene.ticker_wipes.size():
		err = "_ticker_wipe_fracs size mismatch after restart: %d vs %d" % [scene.chrome_view._ticker_wipe_fracs.size(), scene.ticker_wipes.size()]
	elif scene._trade_flash_born != -1.0 or flash_rect.visible:
		err = "trade flash leaked across restart: born=%f vis=%s" % [scene._trade_flash_born, str(flash_rect.visible)]
	if err == "":
		for f in scene.chrome_view._ticker_wipe_fracs:
			if f != -1.0:
				err = "_ticker_wipe_fracs entry not reset to -1.0: %s" % str(scene.chrome_view._ticker_wipe_fracs)
				break
	if err != "":
		scene.free()
		return err

	# First Run-2 refresh primes the re-seeded default headlines without wiping them.
	scene.freeze_motion_at(20.0)
	scene._refresh_readouts()
	var r2_seed: float = _revealed(scene, 0)
	# First fresh Run-2 headline reuses seq 4 and must wipe in cleanly in thirds.
	scene.hud.post_headline("Run 2 headline reusing seq 4.", "REGULATION", "WARNING")
	var seq2: int = scene.hud._headline_seq
	var got: Array = []
	for k in 4:
		scene.freeze_motion_at(20.0 + float(k) / MainScene.MOTION_FPS)
		scene._refresh_readouts()
		got.append(snappedf(_revealed(scene, 0), 0.001))
	scene.free()
	if seq2 != seq1:
		return "expected Run 2 headline seq to reset and match Run 1 (%d vs %d)" % [seq2, seq1]
	if r2_seed != 1.0:
		return "Run 2 default headlines must show whole on first refresh, got %f" % r2_seed
	if got != [0.0, 0.333, 0.667, 1.0]:
		return "Run 2 headline did not wipe in cleanly: %s" % str(got)
	return "ok"
