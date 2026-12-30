extends RefCounted
## Unit tests for MainScene root assembly and CRT pipeline (M0 Task 1 #83).

const MAIN_SCENE_PATH := "res://scenes/main.tscn"
const MAIN_SCRIPT_PATH := "res://scenes/main.gd"
const MainScript := preload("res://scenes/main.gd")


func test_scene_file_and_script_exist() -> String:
	if not FileAccess.file_exists(MAIN_SCENE_PATH):
		return "Main scene file missing: %s" % MAIN_SCENE_PATH
	if not FileAccess.file_exists(MAIN_SCRIPT_PATH):
		return "Main script file missing: %s" % MAIN_SCRIPT_PATH

	var packed: PackedScene = load(MAIN_SCENE_PATH)
	if packed == null:
		return "Failed to load PackedScene from %s" % MAIN_SCENE_PATH
	if not packed.can_instantiate():
		return "PackedScene cannot be instantiated"
	return "ok"


func test_project_settings_main_scene_and_display() -> String:
	var main_scene = ProjectSettings.get_setting("application/run/main_scene")
	if main_scene != "res://scenes/title.tscn":
		return "application/run/main_scene mismatch: %s" % str(main_scene)

	var w = ProjectSettings.get_setting("display/window/size/viewport_width")
	var h = ProjectSettings.get_setting("display/window/size/viewport_height")
	if w != 1280 or h != 800:
		return "viewport size in ProjectSettings mismatch: %sx%s" % [str(w), str(h)]

	var stretch_mode = ProjectSettings.get_setting("display/window/stretch/mode")
	if stretch_mode != "canvas_items":
		return "stretch mode mismatch: %s" % str(stretch_mode)

	var stretch_aspect = ProjectSettings.get_setting("display/window/stretch/aspect")
	if stretch_aspect != "keep":
		return "stretch aspect mismatch: %s" % str(stretch_aspect)

	return "ok"


func test_main_scene_instantiation() -> String:
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var scene: Node = packed.instantiate()
	if scene == null:
		return "instantiate() returned null"
	if not (scene is Control):
		return "scene root is not a Control node"
	if scene.get_script() != MainScript:
		return "scene root script is not res://scenes/main.gd"

	var main: Variant = scene
	if main.VIEWPORT_WIDTH != 1280.0 or main.VIEWPORT_HEIGHT != 800.0:
		var msg := "viewport size constants mismatch (expected 1280x800, got %dx%d)" % [main.VIEWPORT_WIDTH, main.VIEWPORT_HEIGHT]
		scene.free()
		return msg
	if main.custom_minimum_size != Vector2(1280.0, 800.0):
		var msg2 := "root Control custom_minimum_size mismatch: %s" % str(main.custom_minimum_size)
		scene.free()
		return msg2

	scene.free()
	return "ok"


func test_child_presentation_models_initialized() -> String:
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var scene: Node = packed.instantiate()
	var main: Variant = scene

	if not main.is_initialized:
		scene.free()
		return "is_initialized flag is false"
	if main.hud == null:
		scene.free()
		return "hud (OrbitalHUD) is null"
	if main.tactical_map == null:
		scene.free()
		return "tactical_map (SolTacticalMap) is null"
	if main.gamepad_focus == null:
		scene.free()
		return "gamepad_focus (GamepadFocus) is null"
	if main.tactile_audio == null:
		scene.free()
		return "tactile_audio (TactileAudio) is null"

	# Check child model coherence
	if main.tactical_map.selected_station != main.hud.active_station:
		scene.free()
		return "tactical map station mismatch with HUD active station"

	scene.free()
	return "ok"


func test_layout_bounds_and_panels() -> String:
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var scene: Node = packed.instantiate()
	var main: Variant = scene

	var bounds: Dictionary = main.get_layout_bounds()
	if bounds["viewport_width"] != 1280.0 or bounds["viewport_height"] != 800.0:
		scene.free()
		return "layout bounds dimensions mismatch"

	var header_rect: Rect2 = bounds["header_rect"]
	if header_rect.size != Vector2(1280.0, 64.0):
		scene.free()
		return "header rect size mismatch: %s" % str(header_rect)

	# HUD v3 command deck: the map on top, the three deck panels under it, the ticker on the map's foot.
	var want: Dictionary = {
		"tactical_map_rect": Rect2(0.0, 64.0, 1280.0, 456.0),
		"sidebar_rect": Rect2(8.0, 528.0, 440.0, 264.0),
		"ticket_rect": Rect2(456.0, 528.0, 400.0, 264.0),
		"card_rect": Rect2(864.0, 528.0, 408.0, 264.0),
		"ticker_rect": Rect2(4.0, 460.0, 1272.0, 56.0),
	}
	for key in want:
		if bounds[key] != want[key]:
			scene.free()
			return "%s mismatch: %s" % [key, str(bounds[key])]

	scene.free()
	return "ok"


func test_scene_node_tree_hierarchy() -> String:
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var scene: Node = packed.instantiate()

	var required_paths := [
		"ViewportContainer",
		"ViewportContainer/SubViewport",
		"ViewportContainer/SubViewport/Background",
		"ViewportContainer/SubViewport/HUDContainer",
		"ViewportContainer/SubViewport/HUDContainer/HeaderPanel",
		"ViewportContainer/SubViewport/HUDContainer/TacticalMapPanel",
		"ViewportContainer/SubViewport/HUDContainer/SidebarPanel",
		"ViewportContainer/SubViewport/HUDContainer/TicketPanel",
		"ViewportContainer/SubViewport/HUDContainer/CardPanel",
		"ViewportContainer/SubViewport/HUDContainer/TickerPanel",
	]

	for path in required_paths:
		if not scene.has_node(path):
			scene.free()
			return "Missing required node in scene tree: %s" % path

	# Ensure legacy CRTOverlay ColorRect is completely removed
	if scene.has_node("CRTOverlay"):
		scene.free()
		return "CRTOverlay ColorRect must be removed (replaced by SubViewportContainer post-processing)"

	var container := scene.get_node("ViewportContainer") as SubViewportContainer
	if container == null:
		scene.free()
		return "ViewportContainer is not a SubViewportContainer"
	if container.material == null or not (container.material is ShaderMaterial):
		scene.free()
		return "ViewportContainer must carry ShaderMaterial for CRT shader pipeline"

	var sub_vp := scene.get_node("ViewportContainer/SubViewport") as SubViewport
	if sub_vp == null:
		scene.free()
		return "SubViewport missing or invalid"
	if sub_vp.size != Vector2i(1280, 800):
		scene.free()
		return "SubViewport size mismatch (expected 1280x800, got %s)" % str(sub_vp.size)

	var bg := scene.get_node("ViewportContainer/SubViewport/Background") as ColorRect
	if bg == null:
		scene.free()
		return "Background is not a ColorRect"

	scene.free()
	return "ok"


func test_crt_shader_pipeline_controls() -> String:
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var scene: Node = packed.instantiate()
	var main: Variant = scene

	var container := scene.get_node("ViewportContainer") as SubViewportContainer
	var mat := container.material as ShaderMaterial
	if mat.shader == null:
		scene.free()
		return "ShaderMaterial has no shader loaded"

	# Test toggling CRT
	main.set_crt_enabled(false)
	if main.crt_enabled != false:
		scene.free()
		return "set_crt_enabled(false) did not update MainScene.crt_enabled"
	var enabled_param = mat.get_shader_parameter("enabled")
	if enabled_param != false:
		scene.free()
		return "set_crt_enabled(false) did not update shader material"

	main.set_crt_enabled(true)
	if main.crt_enabled != true:
		scene.free()
		return "set_crt_enabled(true) failed"

	# Test preset change and invalid preset rejection
	if not main.set_crt_preset("AMBER_P1") or main.crt_preset != "AMBER_P1":
		scene.free()
		return "set_crt_preset failed to update crt_preset"
	var tint_param: Color = mat.get_shader_parameter("phosphor_tint")
	if not tint_param.is_equal_approx(MainScene.CRT_PRESET_TINTS[MainScene.CRT_PRESET_AMBER_P1]):
		scene.free()
		return "set_crt_preset did not update phosphor_tint uniform: %s" % str(tint_param)
	if main.set_crt_preset("INVALID_PRESET") or main.crt_preset != "AMBER_P1":
		scene.free()
		return "set_crt_preset should reject unsupported preset without changing state"

	scene.free()
	return "ok"


func test_binding_run_controller() -> String:
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var scene: Node = packed.instantiate()
	var main: Variant = scene

	var rc := RunController.new()
	main.initialize_systems(rc)

	if main.controller != rc:
		scene.free()
		return "controller reference mismatch on MainScene"
	if main.hud.controller != rc:
		scene.free()
		return "controller was not bound to OrbitalHUD"
	if main.tactical_map.controller != rc:
		scene.free()
		return "controller was not bound to SolTacticalMap"

	var d: Dictionary = main.to_dict()
	if d["has_controller"] != true or d["initialized"] != true:
		scene.free()
		return "to_dict() telemetry invalid: %s" % str(d)

	# Verify unbinding controller (Amos review item #3)
	main.initialize_systems(null)
	if main.controller != null:
		scene.free()
		return "controller was not cleared on initialize_systems(null)"
	if main.hud.controller != null:
		scene.free()
		return "hud controller was not unbound on initialize_systems(null)"

	scene.free()
	return "ok"


func test_ticket_persistent_inventory_and_locked_submit_prompt() -> String:
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var scene: Node = packed.instantiate()
	var main: Variant = scene
	var rc := RunController.new(null, 42)
	rc.docked_at = "mars"
	rc.cargo_capacity = 50
	rc.cargo = {"ORE": 12}
	rc.cr = 5000
	main.initialize_systems(rc)
	main._resolve_child_nodes()
	main._build_readouts()
	main.loop.set_tab(M0Loop.Tab.MARKET)
	main.hud.set_station("mars")
	main.hud.set_commodity("ORE")
	main._refresh_readouts()

	var stock_v: Label = main._ticket.get("stock_v")
	var hold_v: Label = main._ticket.get("hold_v")
	if stock_v == null or hold_v == null:
		scene.free()
		return "Ticket stock_v or hold_v label missing"
	if not stock_v.text.contains("UNITS"):
		scene.free()
		return "expected TicketStockValue to show UNITS, got '%s'" % stock_v.text
	if hold_v.text != "12 HELD · 38 FREE UNITS":
		scene.free()
		return "expected TicketHoldValue '12 HELD · 38 FREE UNITS', got '%s'" % hold_v.text

	# Switch to SELL with 0 held FOOD -> submit prompt should show LOCKED
	main.hud.set_commodity("FOOD")
	main.hud.gamepad_focus.set_order_side(GamepadFocus.OrderSide.SELL)
	main._refresh_readouts()
	var pr: Array = main.prompts()
	if pr.is_empty() or pr[0][1] != TranslationServer.translate("HUD_ACT_LOCKED"):
		scene.free()
		return "expected A prompt to show LOCKED when order cannot be submitted, got %s" % str(pr)

	scene.free()
	return "ok"


func test_main_and_title_bypass_subviewport_when_crt_off() -> String:
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var scene: Node = packed.instantiate()
	var main: Variant = scene
	main._resolve_child_nodes()

	# CRT off -> bypass offscreen SubViewport
	main.set_crt_enabled(false)
	var off_mode: int = main.sub_viewport.render_target_update_mode
	var off_mat: Material = main.viewport_container.material
	var off_vis: bool = main.viewport_container.visible
	var off_direct: bool = main.hud_container.get_parent() == main and main.background.get_parent() == main

	# CRT on -> restore SubViewport and shader pipeline
	main.set_crt_enabled(true)
	var on_mode: int = main.sub_viewport.render_target_update_mode
	var on_mat: Material = main.viewport_container.material
	var on_vis: bool = main.viewport_container.visible
	var on_in_subvp: bool = main.hud_container.get_parent() == main.sub_viewport and main.background.get_parent() == main.sub_viewport
	scene.free()

	if off_mode != SubViewport.UPDATE_DISABLED or off_mat != null or off_vis:
		return "MainScene did not bypass SubViewport when crt_filter=false (mode=%d mat=%s vis=%s)" % [off_mode, str(off_mat), str(off_vis)]
	if not off_direct:
		return "MainScene HUD/Background were not rendered directly when CRT off"
	if on_mode != SubViewport.UPDATE_WHEN_VISIBLE or not (on_mat is ShaderMaterial) or not on_vis:
		return "MainScene did not restore SubViewport when crt_filter=true (mode=%d mat=%s vis=%s)" % [on_mode, str(on_mat), str(on_vis)]
	if not on_in_subvp:
		return "MainScene HUD/Background did not return to SubViewport when CRT on"

	# TitleScreen SubViewport bypass + settings refresh gating
	var title_packed: PackedScene = load("res://scenes/title.tscn")
	var title := title_packed.instantiate() as TitleScreen
	title.build_screen()
	var t_off_ok: bool = (
		title._stage.render_target_update_mode == SubViewport.UPDATE_DISABLED
		and title._view.material == null
		and not title._view.visible
		and title._page.get_parent() == title
	)
	title.settings.set_crt_filter(true)
	var t_on_ok: bool = (
		title._stage.render_target_update_mode == SubViewport.UPDATE_WHEN_VISIBLE
		and title._view.material == title._crt
		and title._view.visible
		and title._page.get_parent() == title._stage
	)
	# Mouse motion and neutral joypad motion while settings open must not trigger _refresh_settings.
	title._on_settings_pressed()
	var refreshes_after_open: int = title._settings_refresh_count
	for _i in 5:
		title._input(InputEventMouseMotion.new())
		var jm := InputEventJoypadMotion.new()
		jm.axis = JOY_AXIS_LEFT_Y
		jm.axis_value = 0.05
		title._input(jm)
	var refreshes_after_noise: int = title._settings_refresh_count
	title.free()
	if not t_off_ok:
		return "TitleScreen did not bypass SubViewport when crt_filter=false"
	if not t_on_ok:
		return "TitleScreen did not restore SubViewport when crt_filter=true"
	if refreshes_after_noise != refreshes_after_open:
		return "TitleScreen refreshed settings %d times on mouse/stick noise" % (refreshes_after_noise - refreshes_after_open)
	return "ok"


func test_main_60hz_thrash_gates_ticker_card_focus_and_map_draw() -> String:
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var scene: Node = packed.instantiate()
	var main: Variant = scene
	var rc := RunController.new(null, 84)
	main.initialize_systems(rc)
	main._resolve_child_nodes()
	main._build_readouts()
	main.hud.post_headline("LONG ".repeat(120), "MARKET", "INFO")
	main._refresh_readouts(true)

	var ticker_builds_0: int = main._ticker_rebuild_count
	var card_builds_0: int = main._card_rebuild_count
	var focus_updates_0: int = main._focus_frames_update_count

	# Advance ticker scroll only and run process-style refreshes -> zero ticker/card/focus rebuilds, only tl.position.x updates.
	main.hud.advance_ticker(OrbitalHUD.TICKER_DWELL_SECONDS + 2.0)
	main._refresh_readouts(true)
	main._refresh_readouts(true)
	var scrolled_x: float = main.ticker_labels[0].position.x
	var ticker_builds_1: int = main._ticker_rebuild_count
	var card_builds_1: int = main._card_rebuild_count
	var focus_updates_1: int = main._focus_frames_update_count

	# Posting a new headline rebuilds ticker chips once.
	main.hud.post_headline("Fresh alert headline", "CRISIS", "CRITICAL")
	main._refresh_readouts(true)
	var ticker_builds_2: int = main._ticker_rebuild_count

	# Reduced motion gates _scroll_t in _process.
	main.settings.reduced_motion = true
	var scroll_before: float = main._scroll_t
	main._process(0.016)
	var scroll_rm: float = main._scroll_t
	main.settings.reduced_motion = false
	main._process(0.016)
	var scroll_live: float = main._scroll_t

	# map_layout() must not mutate _route_card["plate"].position (moved out of _draw_map).
	main.loop.dock_at("mars")
	main.hud.set_station("ceres")
	main._refresh_readouts()
	var plate: Control = main._route_card["plate"]
	var sentinel_pos := Vector2(-123.0, -456.0)
	plate.position = sentinel_pos
	var layout: Dictionary = main.map_layout(0)
	var map_layout_pure: bool = plate.position == sentinel_pos and layout.get("card_spot") != null

	# _draw_dashed_ring uses draw_multiline instead of per-dash draw_arc calls.
	var src: String = FileAccess.get_file_as_string("res://ui/tactical_map_view.gd")
	var ring_idx: int = src.find("func _draw_dashed_ring(")
	var ring_end: int = src.find("\nfunc ", ring_idx + 1)
	var ring_body: String = src.substr(ring_idx, ring_end - ring_idx)
	var ring_batched: bool = ring_body.contains("draw_multiline(") and not ring_body.contains("draw_arc(")

	scene.free()
	if scrolled_x >= 0.0:
		return "ticker label did not scroll on fast path (x=%.2f)" % scrolled_x
	if ticker_builds_1 != ticker_builds_0 or ticker_builds_2 != ticker_builds_0 + 1:
		return "ticker chip rebuild gating failed: %d -> %d -> %d" % [ticker_builds_0, ticker_builds_1, ticker_builds_2]
	if card_builds_1 != card_builds_0:
		return "_refresh_card rebuilt on idle process frame (%d -> %d)" % [card_builds_0, card_builds_1]
	if focus_updates_1 != focus_updates_0:
		return "_update_focus_frames updated on idle process frame (%d -> %d)" % [focus_updates_0, focus_updates_1]
	if scroll_rm != scroll_before or scroll_live <= scroll_before:
		return "_scroll_t reduced_motion gating failed (before=%.4f rm=%.4f live=%.4f)" % [scroll_before, scroll_rm, scroll_live]
	if not map_layout_pure:
		return "map_layout() mutated _route_card plate position or omitted card_spot"
	if not ring_batched:
		return "_draw_dashed_ring() must batch into draw_multiline() without draw_arc()"
	return "ok"


func test_crt_flicker_time_uniform_and_reduced_motion_gating() -> String:
	var code: String = FileAccess.get_file_as_string("res://shaders/crt_retro.gdshader")
	if not code.contains("uniform float flicker_time = 0.0;"):
		return "crt_retro.gdshader missing uniform float flicker_time = 0.0;"
	if not code.contains("sin(mod(flicker_time * flicker_speed, 6.2831853))"):
		return "crt_retro.gdshader must drive flicker with mod(flicker_time * flicker_speed, 6.2831853)"
	var re := RegEx.new()
	re.compile("\\bTIME\\b")
	if re.search(code) != null:
		return "crt_retro.gdshader still references built-in TIME"

	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var main: Variant = packed.instantiate()
	main.initialize_systems(RunController.new(null, 84))
	main._resolve_child_nodes()
	var mat: ShaderMaterial = main._crt_material

	# CRT off -> flicker_time stays 0.0
	main.settings.crt_filter = false
	main.settings.reduced_motion = false
	main.set_crt_enabled(false)
	main._process(0.05)
	var off_t: float = float(mat.get_shader_parameter("flicker_time"))

	# CRT on + motion on -> throttled update advances flicker_time
	main.settings.crt_filter = true
	main.set_crt_enabled(true)
	main._process(0.01)
	var sub_interval_t: float = float(mat.get_shader_parameter("flicker_time"))
	main._process(0.04)
	var live_t: float = float(mat.get_shader_parameter("flicker_time"))

	# reduced_motion=true -> zeroes flicker_time and stops advancing
	main.settings.reduced_motion = true
	main.set_crt_enabled(true)
	var rm_zero_t: float = float(mat.get_shader_parameter("flicker_time"))
	main._process(0.05)
	var rm_after_t: float = float(mat.get_shader_parameter("flicker_time"))
	main.free()

	if off_t != 0.0:
		return "MainScene updated flicker_time while CRT off: %.4f" % off_t
	if sub_interval_t != 0.0:
		return "MainScene did not throttle flicker_time sub-interval delta: %.4f" % sub_interval_t
	if live_t <= 0.0:
		return "MainScene did not advance flicker_time when CRT on and motion live: %.4f" % live_t
	if rm_zero_t != 0.0 or rm_after_t != 0.0:
		return "MainScene did not zero/hold flicker_time under reduced_motion (%.4f -> %.4f)" % [rm_zero_t, rm_after_t]

	# TitleScreen flicker_time gating + zeroing
	var title := (load("res://scenes/title.tscn") as PackedScene).instantiate() as TitleScreen
	title.build_screen()
	title.settings.crt_filter = false
	title.settings.reduced_motion = false
	title._apply_crt()
	title._process(0.05)
	var t_off: float = float(title._crt.get_shader_parameter("flicker_time"))
	title.settings.crt_filter = true
	title._apply_crt()
	title._process(0.01)
	var t_sub: float = float(title._crt.get_shader_parameter("flicker_time"))
	title._process(0.04)
	var t_live: float = float(title._crt.get_shader_parameter("flicker_time"))
	title.settings.reduced_motion = true
	title._apply_crt()
	var t_rm_zero: float = float(title._crt.get_shader_parameter("flicker_time"))
	title._process(0.05)
	var t_rm_after: float = float(title._crt.get_shader_parameter("flicker_time"))
	title.free()

	if t_off != 0.0 or t_sub != 0.0 or t_live <= 0.0 or t_rm_zero != 0.0 or t_rm_after != 0.0:
		return "TitleScreen flicker_time gating failed (off=%.4f sub=%.4f live=%.4f rm0=%.4f rm1=%.4f)" % [t_off, t_sub, t_live, t_rm_zero, t_rm_after]
	return "ok"


func test_60hz_ladder_ticket_board_epoch_gating_and_single_pass_metrics() -> String:
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var main: Variant = packed.instantiate()
	var rc := RunController.new(null, 84)
	rc.world = Barons.for_new_run()
	main.initialize_systems(rc)
	main._resolve_child_nodes()
	main._build_readouts()
	main.loop.set_tab(M0Loop.Tab.MARKET)
	main.hud.set_station("mars")
	main.hud.set_commodity("ORE")
	main._refresh_readouts(true)

	# include_contracts=false skips FleetView contract/offer keys; default true keeps them.
	var slim: Dictionary = main.hud.get_sidebar_telemetry(false)
	var full: Dictionary = main.hud.get_sidebar_telemetry()
	if slim.has("active_contracts") or slim.has("station_offers"):
		main.free()
		return "get_sidebar_telemetry(false) must omit active_contracts and station_offers"
	if not full.has("active_contracts") or not full.has("station_offers"):
		main.free()
		return "get_sidebar_telemetry() default must include active_contracts and station_offers"

	# Idle/paused frames must not re-evaluate ladder, ticket, or board.
	var l0: int = main._ladder_eval_count
	var t0: int = main._ticket_eval_count
	var b0: int = main._board_eval_count
	var v0: int = main.hud.get_market_version()
	for _i in 5:
		main._refresh_readouts(true)
	var l_idle: int = main._ladder_eval_count
	var t_idle: int = main._ticket_eval_count
	var b_idle: int = main._board_eval_count

	# A market book execution bumps market_version and triggers dirty refresh once.
	main.loop.market.execute("mars", "ORE", "BUY", 1, 9999.0)
	var v1: int = main.hud.get_market_version()
	main._refresh_readouts(true)
	var l_after: int = main._ladder_eval_count
	var t_after: int = main._ticket_eval_count
	var b_after: int = main._board_eval_count

	# Single-pass get_order_metrics matches standalone GamepadFocus queries.
	var ladder: Dictionary = main.hud.get_order_book_ladder()
	var m: Dictionary = main.hud.gamepad_focus.get_order_metrics(ladder)
	var q_ref: Dictionary = main.hud.gamepad_focus.get_focused_quote()
	var stock_ref: int = main.hud.gamepad_focus.get_station_stock()
	var max_ref: int = main.hud.gamepad_focus.get_max_allowed_quantity()
	var sub_ref: bool = main.hud.gamepad_focus.can_submit_order()
	main.free()

	if l_idle != l0 or t_idle != t0 or b_idle != b0:
		return "idle _refresh_readouts(true) re-evaluated ladder/ticket/board: (%d,%d,%d) -> (%d,%d,%d)" % [l0, t0, b0, l_idle, t_idle, b_idle]
	if v1 <= v0:
		return "market execution did not increment market_version (%d -> %d)" % [v0, v1]
	if l_after != l0 + 1 or t_after != t0 + 1 or b_after != b0 + 1:
		return "market execution did not re-evaluate ladder/ticket/board once: (%d,%d,%d) -> (%d,%d,%d)" % [l0, t0, b0, l_after, t_after, b_after]
	if var_to_str(m["quote"]) != var_to_str(q_ref) or int(m["station_stock"]) != stock_ref or int(m["max_allowed"]) != max_ref or bool(m["can_submit"]) != sub_ref:
		return "get_order_metrics mismatch: %s vs (%s, stock=%d, max=%d, sub=%s)" % [str(m), str(q_ref), stock_ref, max_ref, str(sub_ref)]
	return "ok"


func test_orbit_plane_cache_and_station_ambient_dock_wiring() -> String:
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var main: Variant = packed.instantiate()
	var rc := RunController.new(null, 84)
	main.initialize_systems(rc)
	main._resolve_child_nodes()
	main._setup_audio()

	# Orbit plane polygon cache builds once across repeated calls and invalidates on panel resize.
	main._ensure_orbit_plane_cache()
	var builds_1: int = main._orbit_plane_build_count
	main._ensure_orbit_plane_cache()
	main._ensure_orbit_plane_cache()
	var builds_2: int = main._orbit_plane_build_count
	var old_sz: Vector2 = main.tactical_map_panel.size
	main.tactical_map_panel.size = old_sz + Vector2(10.0, 0.0)
	main._ensure_orbit_plane_cache()
	var builds_3: int = main._orbit_plane_build_count
	main.tactical_map_panel.size = old_sz

	# Station ambient tracks docked_at and clears back to DRONE_TENSION on undock/transit.
	var mars_wav: AudioStreamWAV = main.tactile_audio.get_or_generate_waveform(TactileAudio.AMBIENT_MARS)
	var earth_wav: AudioStreamWAV = main.tactile_audio.get_or_generate_waveform(TactileAudio.AMBIENT_EARTH)
	var drone_wav: AudioStreamWAV = main.tactile_audio.get_or_generate_waveform(TactileAudio.DRONE_TENSION)
	var initial_is_mars: bool = main.drone_player.stream == mars_wav

	main.tactile_audio.advance_time(1.0)
	main.loop.dock_at("earth")
	main._sync_station_ambient()
	var switched_to_earth: bool = main.drone_player.stream == earth_wav and main.tactile_audio.current_station_ambient == "earth"

	main.controller.depart("ceres")
	main._sync_station_ambient()
	var base_db: float = main.tactile_audio.current_drone_volume_db
	var cleared_in_transit: bool = main.drone_player.stream == drone_wav and is_equal_approx(main.drone_player.volume_db, base_db)
	var tension_db_in_transit: float = main._current_ambient_volume_db()
	main.free()

	if builds_1 != 1 or builds_2 != 1 or builds_3 != 2:
		return "orbit plane cache build counts unexpected: %d -> %d -> %d" % [builds_1, builds_2, builds_3]
	if not initial_is_mars:
		return "initial docked station ambient did not load AMBIENT_MARS"
	if not switched_to_earth:
		return "dock change to earth did not switch drone_player to AMBIENT_EARTH"
	if not cleared_in_transit or not is_equal_approx(tension_db_in_transit, base_db):
		return "transit did not clear station ambient back to DRONE_TENSION at base volume"
	return "ok"


func test_board_live_row_inline_tag_alignment() -> String:
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var main: Variant = packed.instantiate()
	var rc := RunController.new(null, 84)
	rc.world = Barons.for_new_run()
	main.initialize_systems(rc)
	main._resolve_child_nodes()
	main._build_readouts()
	main.loop.set_tab(M0Loop.Tab.MARKET)
	main.hud.set_station("mars")
	main.hud.set_commodity("ORE")
	main._refresh_readouts()

	var rows: Array = main._board["rows"]
	var checked_inline: int = 0
	var errs: Array = []
	for i in rows.size():
		var r: Dictionary = rows[i]
		var bid_bar: HudKit.Plate = r["bid_bar"]
		if not bid_bar.visible:
			continue
		var nm: Label = r["name"]
		var mk: Label = r["marker"]
		var chip: HudKit.Plate = r["chip"]
		var bidl: Label = r["bid"]
		var row_pad_v: float = 3.0 if main.settings.text_scale > 1.0 else 5.0
		var live_floor: float = row_pad_v + HudKit.line_height(bidl) + 1.0 + bid_bar.size.y + 2.0
		var rh: float = maxf(mk.size.y, bid_bar.position.y + bid_bar.size.y + 2.0 - mk.position.y)
		if mk.size.y + 0.01 < live_floor:
			errs.append("row %d marker height %.2f < live floor %.2f" % [i, mk.size.y, live_floor])
		if chip.visible and chip.position.x > nm.position.x:
			checked_inline += 1
			var row_center_y: float = mk.position.y + rh * 0.5
			var chip_center_y: float = chip.position.y + chip.size.y * 0.5
			if absf(chip_center_y - row_center_y) > 1.0:
				errs.append("row %d inline chip center %.2f != row center %.2f" % [i, chip_center_y, row_center_y])
			if chip.position.y + chip.size.y > mk.position.y + mk.size.y + 0.01:
				errs.append("row %d inline chip overflows highlight bottom" % i)
	main.free()
	if not errs.is_empty():
		return "; ".join(PackedStringArray(errs))
	return "ok"


func test_start_new_run_replaces_loop_market() -> String:
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var main: Variant = packed.instantiate()
	var rc1: RunController = main.start_new_run(101)
	var m1: StationMarket = main.loop.market
	m1.unlock_station("ceres")
	m1.execute("ceres", "ORE", "BUY", 1, 9999.0)
	var rc2: RunController = main.start_new_run(202)
	var m2: StationMarket = main.loop.market
	var ok_diff: bool = m2 != null and m2 != m1
	var ok_hud: bool = main.hud.market == m2
	var ok_world: bool = m2.world == rc2.world and m2.world != rc1.world
	var ok_books: bool = not m2.has_book("ceres", "ORE")
	main.free()
	if not ok_diff:
		return "start_new_run() reused previous loop.market instance"
	if not ok_hud:
		return "start_new_run() did not rebind hud.market to fresh StationMarket"
	if not ok_world:
		return "start_new_run() leaked previous world reference on loop.market"
	if not ok_books:
		return "start_new_run() leaked unlocked ceres book from prior run"
	return "ok"


func test_ticket_fast_key_tracks_insolvency_and_queued_auctions() -> String:
	Loc.set_locale(Loc.LOCALE_EN)
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var main: Variant = packed.instantiate()
	var rc := RunController.new(null, 21, DoomsdayClock.new(36000, 0, 0, 0), {}, 30)
	rc.world = Barons.for_new_run()
	rc.cr = 50000
	rc.cargo = {}
	rc.docked_at = "earth"
	rc.sim_clock.total_ticks = 5 * 30
	var au: Dictionary = rc.world.auction_at("earth", 5, rc.run_seed)
	if au.is_empty():
		main.free()
		return "expected open Sol Central auction at round 5"
	var com: String = str(au["commodity"])
	main.initialize_systems(rc, false)
	main._resolve_child_nodes()
	main._build_readouts()
	main.loop.set_tab(M0Loop.Tab.MARKET)
	main.hud.set_station("earth")
	main.hud.set_commodity(com)
	main._refresh_readouts(true)

	var en_prompts: Array = main.prompts()
	var has_queue_bid: bool = false
	var has_ch11_0: bool = false
	for p in en_prompts:
		if str(p[0]) == "A" and str(p[1]) == "Queue Bid":
			has_queue_bid = true
		if str(p[0]) == "X":
			has_ch11_0 = true

	var k0: Array = main._ticket_fast_key()
	var ask: int = int(main.loop.market.ladder("earth", com, 1)["best_ask"])
	var qres: Dictionary = rc.world.submit_auction_order(rc, "earth", "BUY", 1, ask + 10)
	if not bool(qres.get("ok", false)):
		main.free()
		return "failed to queue Sol Central auction order: %s" % str(qres)
	var k1: Array = main._ticket_fast_key()
	main._refresh_readouts(true)
	var has_withdraw: bool = false
	for p in main.prompts():
		if str(p[0]) == "B" and str(p[1]) == "Withdraw":
			has_withdraw = true

	rc.world.withdraw_auction_orders("earth")
	var k2: Array = main._ticket_fast_key()
	main._refresh_readouts(true)
	var has_back: bool = false
	for p in main.prompts():
		if str(p[0]) == "B" and str(p[1]) == "Back":
			has_back = true

	# Push debt above liquidation value without modifying cr, cargo, or pending_bankruptcy.
	rc.doomsday.principal_debt = 999999
	var k_ins: Array = main._ticket_fast_key()
	main._refresh_readouts(true)
	var has_ch11_1: bool = false
	for p in main.prompts():
		if str(p[0]) == "X" and str(p[1]) == "Ch. 11":
			has_ch11_1 = true

	# Verify localized prompt strings translate under pseudo-localization.
	Loc.set_locale(Loc.LOCALE_PSEUDO)
	var pseudo_queue: String = TranslationServer.translate("HUD_PROMPT_QUEUE_BID")
	var pseudo_withdraw: String = TranslationServer.translate("HUD_PROMPT_WITHDRAW")
	var pseudo_fit: String = TranslationServer.translate("HUD_PROMPT_FIT")
	var pseudo_price: String = TranslationServer.translate("CRISIS_PROFITEER_PRICE")
	var pseudo_norelief: String = TranslationServer.translate("CRISIS_PROFITEER_NO_RELIEF")
	Loc.set_locale(Loc.LOCALE_EN)
	main.free()

	if not has_queue_bid or has_ch11_0:
		return "initial prompts unexpected: %s" % str(en_prompts)
	if k1 == k0 or not has_withdraw:
		return "_ticket_fast_key did not update for queued auction order (withdraw=%s)" % str(has_withdraw)
	if k2 != k0 or not has_back:
		return "_ticket_fast_key did not revert after withdrawing auction orders (back=%s)" % str(has_back)
	if k_ins == k2 or not has_ch11_1:
		return "_ticket_fast_key did not update when controller became insolvent (ch11=%s)" % str(has_ch11_1)
	if pseudo_queue == "Queue Bid" or pseudo_withdraw == "Withdraw" or pseudo_fit == "Fit" or pseudo_price == "+%d%% PRICE" or pseudo_norelief == "NO RELIEF":
		return "new prompt/crisis keys did not translate under pseudo-localization"
	return "ok"


func test_resolution_scroll_resets_on_state_change_and_follows_cursor() -> String:
	Loc.set_locale(Loc.LOCALE_EN)
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var main: Variant = packed.instantiate()
	var rc := RunController.new(null, 84)
	main.initialize_systems(rc)
	main._resolve_child_nodes()
	main._build_readouts()
	main.settings.text_scale = 1.3
	main.apply_text_scale()

	# Add 3 enabled rows (filling the 12-slot perk pool with long wrapping names) so h_total > RESOLUTION_MAX_HEIGHT.
	main.loop.parachutes = Parachutes.load()
	for i in 3:
		var pid: String = "scroll_test_perk_%d" % i
		main.loop.parachutes.perks[pid] = {
			"id": pid,
			"name": ("Extended Sovereign Restructuring Provision %d " % i).repeat(6),
			"description": "",
			"branch": "Regulatory Capture",
			"tier": 3,
			"cost": 500,
			"requires": [],
			"requires_any": [],
			"enabled": true,
		}
	main.loop.overlay_state = M0Loop.OVERLAY_COLLAPSED
	main.loop.collapse_phase = M0Loop.PHASE_PERKS
	main.loop.perk_cursor = 0
	main._refresh_resolution()
	var max_s: float = main._res_max_scroll
	var scroll_at_top: float = main._res_scroll

	# Navigate cursor to the bottom row: _res_scroll must advance so cursor stays visible.
	var last_idx: int = main.loop.perk_rows().size()
	main.loop.perk_cursor = last_idx
	main._refresh_resolution()
	var scroll_at_bot: float = main._res_scroll
	var focus_vis_bot: bool = main.resolution_focus_bar.visible

	# Navigate cursor back to the top row: _res_scroll must scroll back up to keep cursor in view.
	main.loop.perk_cursor = 0
	main._refresh_resolution()
	var scroll_back_top: float = main._res_scroll
	var focus_vis_top: bool = main.resolution_focus_bar.visible
	var focus_y_top: float = main.resolution_focus_bar.position.y

	# Scroll down again and switch phase directly while keeping modal visible: _res_scroll must reset to 0.0.
	main.loop.perk_cursor = last_idx
	main._refresh_resolution()
	main.loop.collapse_phase = M0Loop.PHASE_SUMMARY
	main._refresh_resolution()
	var scroll_after_phase: float = main._res_scroll

	# Also check _crisis_model uses localized profiteer tags.
	main.loop.overlay_state = M0Loop.OVERLAY_NONE
	main.loop.collapse_phase = M0Loop.PHASE_NONE
	var deck: CrisisDeck = main.loop.crisis_deck
	var shortage_def: Dictionary = {}
	for def in deck.data["crises"]:
		if str(def.get("id", "")) == "localized_shortage":
			shortage_def = def
			break
	var crisis_tag_en: String = ""
	var crisis_tag_ps: String = ""
	if not shortage_def.is_empty():
		deck.active = [{"uid": 77, "id": "localized_shortage", "kind": "shortage", "tier": "early", "name": "Localized Shortage", "text": "x", "band": "high", "station": "mars", "commodity": "MACHINERY", "started_round": 1, "expires_round": 6, "rounds": 5, "effects": {"price_bps": 0}}]
		deck.awaiting_ack = [77]
		crisis_tag_en = str(main._crisis_model()["rows"][-2]["tag"])
		Loc.set_locale(Loc.LOCALE_PSEUDO)
		crisis_tag_ps = str(main._crisis_model()["rows"][-2]["tag"])
		Loc.set_locale(Loc.LOCALE_EN)
		deck.active = []
		deck.awaiting_ack = []
	main.free()

	if max_s <= 0.0:
		return "expected tall perks modal at 1.3x to require scrolling (_res_max_scroll=%.1f)" % max_s
	if scroll_at_top != 0.0:
		return "expected _res_scroll=0.0 at top cursor, got %.1f" % scroll_at_top
	if scroll_at_bot <= 0.0 or not focus_vis_bot:
		return "D-pad cursor move to last perk row did not scroll into view (scroll=%.1f max=%.1f focus=%s)" % [scroll_at_bot, max_s, str(focus_vis_bot)]
	if scroll_back_top >= scroll_at_bot or not focus_vis_top or focus_y_top < 0.0:
		return "D-pad cursor move back to top perk row did not scroll back into view (top=%.1f bot=%.1f focus=%s y=%.1f)" % [scroll_back_top, scroll_at_bot, str(focus_vis_top), focus_y_top]
	if scroll_after_phase != 0.0:
		return "expected _res_scroll to reset to 0.0 on collapse_phase change, got %.1f" % scroll_after_phase
	if not shortage_def.is_empty() and (crisis_tag_en != "NO RELIEF" or crisis_tag_ps == "NO RELIEF"):
		return "_crisis_model profiteer tag localization failed (en='%s', ps='%s')" % [crisis_tag_en, crisis_tag_ps]
	return "ok"


func test_shader_file_integrity() -> String:
	var shader_path := "res://shaders/crt_retro.gdshader"
	if not FileAccess.file_exists(shader_path):
		return "CRT shader file does not exist at %s" % shader_path

	var file := FileAccess.open(shader_path, FileAccess.READ)
	if file == null:
		return "Failed to open shader file %s" % shader_path
	var code := file.get_as_text()
	file.close()

	if not code.begins_with("shader_type canvas_item;"):
		return "Shader must begin with 'shader_type canvas_item;'"
	if not code.contains("uniform float scanline_count"):
		return "Shader missing scanline_count uniform"
	if not code.contains("uniform float curvature"):
		return "Shader missing curvature uniform"
	if not code.contains("uniform float aberration_amount"):
		return "Shader missing aberration_amount uniform"
	if not code.contains("if (edge_mask <= 0.0)"):
		return "Shader missing outer bezel else-branch early-out"
	var frag_idx: int = code.find("void fragment()")
	if frag_idx >= 0 and code.substr(frag_idx).contains("return;"):
		return "Shader must not use return; inside fragment()"
	if not code.contains("vec2 clamped_uv = clamp(curved_uv, vec2(0.0), vec2(1.0));"):
		return "Shader missing clamped_uv computation"
	if not code.contains("vec4 center = texture(TEXTURE, clamped_uv);") or not code.contains("center.g") or not code.contains("center.a"):
		return "Shader should sample clamped_uv once into center and read center.g/center.a"
	if code.count("texture(TEXTURE, clamped_uv)") != 1 or code.contains("texture(TEXTURE, curved_uv)"):
		return "Shader should have exactly 1 clamped center texture(TEXTURE, clamped_uv) lookup and no unclamped curved_uv tap"

	# Test Godot resource loader parses the shader successfully
	var res = ResourceLoader.load(shader_path)
	if res == null:
		return "ResourceLoader.load failed to compile %s" % shader_path
	if not (res is Shader):
		return "Loaded resource is not a Godot Shader"

	var mat := ShaderMaterial.new()
	mat.shader = res
	if mat.shader != res:
		return "Failed to bind Shader to ShaderMaterial"

	return "ok"


func test_trading_deck_view_and_modal_controller_delegation() -> String:
	Loc.set_locale(Loc.LOCALE_EN)
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var main: Variant = packed.instantiate()
	var rc := RunController.new(null, 84)
	rc.world = Barons.for_new_run()
	main.initialize_systems(rc)
	main._resolve_child_nodes()
	main._build_readouts()
	main.loop.set_tab(M0Loop.Tab.MARKET)
	main._refresh_readouts()

	if not (main.trading_deck_view is TradingDeckView):
		main.free()
		return "MainScene.trading_deck_view is not a TradingDeckView"
	if not (main.modal_ctrl is ModalController):
		main.free()
		return "MainScene.modal_ctrl is not a ModalController"

	# Verify aliased fields remain bound to the extracted view/controller dictionaries and nodes.
	if main._ladder != main.trading_deck_view.ladder or main._ticket != main.trading_deck_view.ticket \
			or main._card != main.trading_deck_view.card or main._board != main.trading_deck_view.board:
		main.free()
		return "TradingDeckView aliased dictionaries do not match MainScene properties"
	if main.market_modal != main.trading_deck_view.market_modal \
			or main.sidebar_focus_bar != main.trading_deck_view.sidebar_focus_bar \
			or main.market_highlight != main.trading_deck_view.market_highlight:
		main.free()
		return "TradingDeckView aliased nodes do not match MainScene properties"
	if main._res != main.modal_ctrl.res or main._dim != main.modal_ctrl.dim \
			or main._blocker != main.modal_ctrl.blocker \
			or main.resolution_modal != main.modal_ctrl.resolution_modal \
			or main.sleep_modal != main.modal_ctrl.sleep_modal \
			or main.settings_modal != main.modal_ctrl.settings_modal \
			or main.resolution_focus_bar != main.modal_ctrl.resolution_focus_bar:
		main.free()
		return "ModalController aliased nodes do not match MainScene properties"

	# apply_text_scale() must clear signature caches on both extracted controllers.
	main.trading_deck_view._sig["_sentinel"] = "stale"
	main.modal_ctrl._sig["_sentinel"] = "stale"
	main.apply_text_scale()
	if main.trading_deck_view._sig.has("_sentinel") or main.modal_ctrl._sig.has("_sentinel"):
		main.free()
		return "apply_text_scale() did not clear signature caches on TradingDeckView / ModalController"

	# Verify _resolution_model(), base_pos, and wheel scrolling delegation through ModalController.
	rc.doomsday.principal_debt = 999999
	main.loop.overlay_state = M0Loop.OVERLAY_CHAPTER_11
	main._refresh_readouts()
	var m_scene: Dictionary = main._resolution_model()
	var m_ctrl: Dictionary = main.modal_ctrl.resolution_model(main.loop, main.controller, main.onboarding, main.onboarding_ctrl)
	if var_to_str(m_scene) != var_to_str(m_ctrl):
		main.free()
		return "_resolution_model() diverged from ModalController.resolution_model()"
	if main._res_base_pos != main.modal_ctrl.res_base_pos or not main.resolution_modal.visible:
		main.free()
		return "ModalController resolution_modal visibility or res_base_pos alias mismatch"

	var wheel_down := InputEventMouseButton.new()
	wheel_down.button_index = MOUSE_BUTTON_WHEEL_DOWN
	wheel_down.pressed = true
	wheel_down.position = main.resolution_modal.position + Vector2(20.0, 20.0)
	if main.handle_resolution_mouse_event(wheel_down):
		main.free()
		return "wheel scroll should return false when res_max_scroll == 0"

	# Verify HUD label inspection helpers remain intact.
	var labels_ok: bool = not main.text_labels().is_empty() and main.label_shown(main.wordmark_label)
	var sidebar_txt: String = main.panel_text(main.sidebar_panel)
	main.free()
	if not labels_ok or sidebar_txt.strip_edges().is_empty():
		return "text_labels/label_shown/panel_text delegation check failed"
	return "ok"


func _left_click(pos: Vector2) -> InputEventMouseButton:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.position = pos
	return ev


func test_desktop_mouse_clickability_and_ticket_dimming() -> String:
	Loc.set_locale(Loc.LOCALE_EN)
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var main: Variant = packed.instantiate()
	var rc := RunController.new(null, 84)
	rc.cr = 50000
	rc.cargo = {"ORE": 5}
	main.initialize_systems(rc)
	main._resolve_child_nodes()
	main._build_readouts()
	main._refresh_readouts()

	# 1. Run 1 starts on Tab.MAP with Zone.TACTICAL_MAP (no rust focus frame on ladder).
	if main.loop.tab != M0Loop.Tab.MAP or main.hud.gamepad_focus.current_zone != GamepadFocus.Zone.TACTICAL_MAP:
		main.free()
		return "Run 1 must start on Tab.MAP with Zone.TACTICAL_MAP"
	if (main.focus_frames[GamepadFocus.Zone.ORDER_BOOK] as Panel).visible:
		main.free()
		return "Order Ladder focus frame must not be visible on Run 1 Tab.MAP"

	# 2. (b) Tactical Map station click (Earth disc mapped via _map_point).
	var earth_panel_pos: Vector2 = main._map_point(main.tactical_map.get_station_screen_pos("earth"))
	if not main.handle_input(_left_click(main.tactical_map_panel.position + earth_panel_pos)):
		main.free()
		return "clicking Earth on tactical map was not consumed"
	if main.hud.active_station != "earth":
		main.free()
		return "clicking Earth did not select earth (got %s)" % main.hud.active_station

	# 3. (a) Header tabs -> loop.set_tab(), VIEW -> settings_menu.open().
	var tab_rects: Array = main._hit_rects["header_tabs"]
	if not main.handle_input(_left_click(main.header_panel.position + (tab_rects[M0Loop.Tab.MARKET] as Rect2).get_center())):
		main.free()
		return "clicking MARKET header tab was not consumed"
	if main.loop.tab != M0Loop.Tab.MARKET:
		main.free()
		return "clicking MARKET tab did not switch to Tab.MARKET"
	main._refresh_readouts()

	# 4. (c) BoardPanel commodity row click -> hud.set_commodity().
	var board_rows: Array = main._hit_rects["board_rows"]
	var target_com: String = str(board_rows[0]["commodity"])
	if target_com == main.hud.active_commodity and board_rows.size() > 1:
		target_com = str(board_rows[1]["commodity"])
	var pick_rect: Rect2 = board_rows[0]["rect"] if str(board_rows[0]["commodity"]) == target_com else board_rows[1]["rect"]
	if not main.handle_input(_left_click(main.market_modal.position + pick_rect.get_center())) or main.hud.active_commodity != target_com:
		main.free()
		return "clicking BoardPanel row did not select commodity %s (got %s)" % [target_com, main.hud.active_commodity]
	main._refresh_readouts()

	# 5. (d) Order Ladder row click -> snaps GamepadFocus side & ladder_index.
	var ladder_rows: Array = main._hit_rects["ladder_rows"]
	var bid_entry: Dictionary = {}
	for entry in ladder_rows:
		if int(entry["side"]) == int(GamepadFocus.OrderSide.SELL):
			bid_entry = entry
			break
	if bid_entry.is_empty():
		main.free()
		return "no visible SELL row in Order Ladder"
	if not main.handle_input(_left_click(main.sidebar_panel.position + (bid_entry["rect"] as Rect2).get_center())):
		main.free()
		return "clicking Order Ladder SELL row was not consumed"
	if main.hud.gamepad_focus.active_side != GamepadFocus.OrderSide.SELL or main.hud.gamepad_focus.ladder_index != int(bid_entry["index"]):
		main.free()
		return "Order Ladder click did not snap side/index"
	main._refresh_readouts()

	# 6. (e) TicketPanel LT/RT, BUY/SELL, qty < >, footer prompt pills + full brightness on MARKET.
	var buy_plate: HudKit.Plate = main._ticket["buy"]
	var sell_plate: HudKit.Plate = main._ticket["sell"]
	var qty_l: Label = main._ticket["qty_l"]
	if sell_plate.fill != HudTheme.OCHRE or not is_equal_approx(qty_l.modulate.a, 1.0):
		main.free()
		return "OrderTicket active fill/qty must be undimmed on docked Tab.MARKET"
	var st_before: String = main.hud.active_station
	main.handle_input(_left_click(main.ticket_panel.position + (main._hit_rects["ticket_rt"] as Rect2).get_center()))
	if main.hud.active_station == st_before:
		main.free()
		return "TicketPanel RT click did not cycle station"
	main.handle_input(_left_click(main.ticket_panel.position + (main._hit_rects["ticket_lt"] as Rect2).get_center()))
	if main.hud.active_station != st_before:
		main.free()
		return "TicketPanel LT click did not cycle station back"
	main.handle_input(_left_click(main.ticket_panel.position + (main._hit_rects["ticket_buy"] as Rect2).get_center()))
	if main.hud.gamepad_focus.active_side != GamepadFocus.OrderSide.BUY:
		main.free()
		return "TicketPanel BUY segment click did not set BUY"
	main.hud.gamepad_focus.set_quantity(2)
	main._refresh_readouts()
	main.handle_input(_left_click(main.ticket_panel.position + (main._hit_rects["ticket_qty_inc"] as Rect2).get_center()))
	if main.hud.gamepad_focus.order_qty != 3:
		main.free()
		return "TicketPanel qty right half did not increment (got %d)" % main.hud.gamepad_focus.order_qty
	main.handle_input(_left_click(main.ticket_panel.position + (main._hit_rects["ticket_qty_dec"] as Rect2).get_center()))
	if main.hud.gamepad_focus.order_qty != 2:
		main.free()
		return "TicketPanel qty left half did not decrement (got %d)" % main.hud.gamepad_focus.order_qty
	# Footer Y prompt pill cycles speed.
	var spd_before: int = rc.sim_clock.speed
	var y_hit: Rect2 = Rect2()
	for entry in main._hit_rects["ticket_prompts"]:
		if str(entry["action"]) == M0Loop.ACT_SPEED:
			y_hit = entry["rect"]
			break
	if y_hit.size == Vector2.ZERO or not main.handle_input(_left_click(main.ticket_panel.position + y_hit.get_center())) or rc.sim_clock.speed == spd_before:
		main.free()
		return "TicketPanel Y prompt pill did not cycle speed"

	# 7. OrderTicket dimming on Tab.FLEET and in transit.
	var tab_rects2: Array = main._hit_rects["header_tabs"]
	main.handle_input(_left_click(main.header_panel.position + (tab_rects2[M0Loop.Tab.FLEET] as Rect2).get_center()))
	main._refresh_readouts()
	if main.loop.tab != M0Loop.Tab.FLEET or buy_plate.fill != HudTheme.SLATE or qty_l.modulate.a >= 0.9:
		main.free()
		return "OrderTicket must dim BUY/SELL fill and QTY label on Tab.FLEET"
	# In transit dimming on Tab.MAP.
	main.loop.set_tab(M0Loop.Tab.MAP)
	rc.depart("ceres", main.loop.market)
	main._refresh_readouts()
	if buy_plate.fill != HudTheme.SLATE or qty_l.modulate.a >= 0.9:
		main.free()
		return "OrderTicket must dim BUY/SELL fill and QTY label while in transit"

	# 8. (g) _onb_hold click on card_panel dismisses hold; off-card does not.
	main._onb_hold = "tabs"
	main.handle_input(_left_click(main.header_panel.position + Vector2(10.0, 10.0)))
	if main._onb_hold != "tabs":
		main.free()
		return "off-card click must not dismiss _onb_hold"
	if not main.handle_input(_left_click(main.card_panel.position + main.card_panel.size * 0.5)) or main._onb_hold != "":
		main.free()
		return "clicking card_panel must dismiss _onb_hold"

	# 9. (a) Header VIEW menu click opens settings_menu.
	main._refresh_readouts()
	var view_rect: Rect2 = main._hit_rects.get("header_view", Rect2())
	if view_rect.size != Vector2.ZERO:
		if not main.handle_input(_left_click(main.header_panel.position + view_rect.get_center())) or not main.settings_menu.is_open:
			main.free()
			return "clicking VIEW menu in header did not open settings_menu"

	main.free()
	return "ok"


func _key_ev(code: int) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.physical_keycode = code
	ev.keycode = code
	ev.pressed = true
	return ev


func _mouse_btn(button_index: int, pos: Vector2) -> InputEventMouseButton:
	var ev := InputEventMouseButton.new()
	ev.button_index = button_index
	ev.pressed = true
	ev.position = pos
	return ev


func test_esc_settings_direct_stations_right_click_and_wheel() -> String:
	Loc.set_locale(Loc.LOCALE_EN)
	InputRemap.active_mode = InputRemap.InputMode.GAMEPAD
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var main: Variant = packed.instantiate()
	var rc := RunController.new(null, 84)
	rc.cr = 50000
	rc.cargo = {"ORE": 5}
	main.initialize_systems(rc)
	main._resolve_child_nodes()
	main._build_readouts()
	main._refresh_readouts()

	var bad: Array[String] = []
	# 1. Esc on Tab.MAP opens settings_menu; Right-Click closes it.
	main.loop.set_tab(M0Loop.Tab.MAP)
	if not main.handle_input(_key_ev(KEY_ESCAPE)) or not main.settings_menu.is_open:
		bad.append("Esc on Tab.MAP should open settings_menu")
	if not main.handle_input(_mouse_btn(MOUSE_BUTTON_RIGHT, Vector2(100.0, 100.0))) or main.settings_menu.is_open:
		bad.append("Right-click should close settings_menu")

	# Right-click while listening cancels listening first without closing.
	main.settings_menu.open()
	main.settings_menu.listening_action = M0Loop.ACT_PAUSE
	if not main.handle_input(_mouse_btn(MOUSE_BUTTON_RIGHT, Vector2(100.0, 100.0))) or main.settings_menu.listening_action != "" or not main.settings_menu.is_open:
		bad.append("Right-click while listening should cancel rebind without closing settings")
	main.settings_menu.close()

	# 2. Direct 1-4 station selection on Tab.MAP and Tab.MARKET.
	var want_stations := [[KEY_1, "earth"], [KEY_2, "luna"], [KEY_3, "mars"], [KEY_4, "ceres"]]
	for pair in want_stations:
		if not main.handle_input(_key_ev(int(pair[0]))) or main.hud.active_station != str(pair[1]):
			bad.append("KEY %d did not select %s on MAP (got %s)" % [int(pair[0]), str(pair[1]), main.hud.active_station])
	main.loop.set_tab(M0Loop.Tab.MARKET)
	main._refresh_readouts()
	if not main.handle_input(_key_ev(KEY_2)) or main.hud.active_station != "luna":
		bad.append("KEY_2 did not select luna on MARKET")

	# 3. Esc on Tab.MARKET acts as Back (returns to Tab.MAP, does NOT open settings).
	if not main.handle_input(_key_ev(KEY_ESCAPE)) or main.loop.tab != M0Loop.Tab.MAP or main.settings_menu.is_open:
		bad.append("Esc on Tab.MARKET should return to MAP without opening settings")

	# 4. Right-click in gameplay dispatches ACT_CANCEL (MARKET -> MAP).
	main.loop.set_tab(M0Loop.Tab.MARKET)
	main._refresh_readouts()
	if not main.handle_input(_mouse_btn(MOUSE_BUTTON_RIGHT, Vector2(200.0, 200.0))) or main.loop.tab != M0Loop.Tab.MAP:
		bad.append("Right-click on MARKET should return to MAP")

	# 5. Mouse wheel over LadderPanel on Tab.MARKET steps cursor (ACT_UP/ACT_DOWN).
	main.loop.set_tab(M0Loop.Tab.MARKET)
	main.hud.set_station("mars")
	main._refresh_readouts()
	var lad_pos: Vector2 = main.sidebar_panel.position + main.sidebar_panel.size * 0.5
	var side0: int = int(main.hud.gamepad_focus.active_side)
	var idx0: int = main.hud.gamepad_focus.ladder_index
	if not main.handle_input(_mouse_btn(MOUSE_BUTTON_WHEEL_DOWN, lad_pos)):
		bad.append("wheel down over LadderPanel was not consumed")
	if int(main.hud.gamepad_focus.active_side) == side0 and main.hud.gamepad_focus.ladder_index == idx0:
		bad.append("wheel down over LadderPanel did not move ladder cursor")
	if not main.handle_input(_mouse_btn(MOUSE_BUTTON_WHEEL_UP, lad_pos)):
		bad.append("wheel up over LadderPanel was not consumed")
	if int(main.hud.gamepad_focus.active_side) != side0 or main.hud.gamepad_focus.ladder_index != idx0:
		bad.append("wheel up over LadderPanel did not step cursor back")

	# 6. Mouse wheel over TicketPanel quantity area adjusts qty (+1/-1).
	main.hud.gamepad_focus.set_quantity(2)
	main._refresh_readouts()
	var qty_rect: Rect2 = main._ticket_qty_wheel_rect()
	var qty_pos: Vector2 = main.ticket_panel.position + qty_rect.get_center()
	if not main.handle_input(_mouse_btn(MOUSE_BUTTON_WHEEL_UP, qty_pos)) or main.hud.gamepad_focus.order_qty != 3:
		bad.append("wheel up over TicketPanel qty did not increment (got %d)" % main.hud.gamepad_focus.order_qty)
	if not main.handle_input(_mouse_btn(MOUSE_BUTTON_WHEEL_DOWN, qty_pos)) or main.hud.gamepad_focus.order_qty != 2:
		bad.append("wheel down over TicketPanel qty did not decrement (got %d)" % main.hud.gamepad_focus.order_qty)

	# 7. Right-click on OVERLAY_CONTRACT declines offer.
	rc.world = Barons.for_new_run()
	main.loop._attach_world()
	rc.world.state("ares_heavy").scratch["contract"] = {"state": "offered", "id": 1, "commodity": "ORE", "qty": 10, "unit_px": 100, "offered_round": 1, "due_round": 10}
	main.loop.overlay_state = M0Loop.OVERLAY_CONTRACT
	main._refresh_readouts()
	if not main.handle_input(_mouse_btn(MOUSE_BUTTON_RIGHT, Vector2(300.0, 300.0))) or main.loop.overlay_state != M0Loop.OVERLAY_NONE:
		bad.append("Right-click on OVERLAY_CONTRACT did not decline contract")

	main.free()
	InputRemap.active_mode = InputRemap.InputMode.GAMEPAD
	return "ok" if bad.is_empty() else "; ".join(PackedStringArray(bad))


func test_map_card_contextual_desk_actions_highlight_click_and_ticket_prompt() -> String:
	Loc.set_locale(Loc.LOCALE_EN)
	InputRemap.active_mode = InputRemap.InputMode.GAMEPAD
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var main: Variant = packed.instantiate()
	var rc := RunController.new(null, 275)
	rc.world = Barons.for_new_run()
	rc.world.rivals.clear()
	rc.cr = 100000
	main.initialize_systems(rc)
	main._resolve_child_nodes()
	main._build_readouts()
	main.loop.dock_at("mars")
	main.hud.set_station("earth")
	var bid: String = rc.world.baron_at("mars")
	var bs: BaronState = rc.world.state(bid)
	bs.treasury_cr = int(rc.world.def(bid).get("treasury_cr", 0)) / 2
	bs.scratch["distress"] = {"qty": 10, "px": 10, "forced": 0, "round": rc.get_current_round()}
	bs.treasury_shares = maxi(bs.treasury_shares, 20)
	main.loop.set_tab(M0Loop.Tab.MAP)
	main._refresh_readouts()

	var bad: Array[String] = []
	var card_txt: String = main.panel_text(main.card_panel)
	for want in ["DESK ACTIONS", "Depart", "Buy Shares", "Credit Line"]:
		if not card_txt.contains(want):
			bad.append("CardPanel missing '%s' in: %s" % [want, card_txt])
	var pr0: Array = main.prompts()
	if pr0.is_empty() or str(pr0[0][1]) != "Depart":
		bad.append("TicketPanel A prompt at cursor 0 expected 'Depart', got %s" % str(pr0))

	# D-Pad down moves focus to Buy Shares -> CardPanel ochre bg & TicketPanel prompt update.
	if not main.loop.dispatch_action(M0Loop.ACT_DOWN):
		bad.append("ACT_DOWN did not move map_action_cursor to Buy Shares")
	main._refresh_readouts()
	var action_bgs: Array = main._card["notes"]["action_bgs"]
	if (action_bgs[1] as HudKit.Plate).fill != HudTheme.OCHRE:
		bad.append("CardPanel action row 1 (Buy Shares) should be highlighted in OCHRE")
	if str(main.prompts()[0][1]) != "Buy Shares":
		bad.append("TicketPanel A prompt at cursor 1 expected 'Buy Shares', got %s" % str(main.prompts()))

	# Click Credit Line hitbox directly inside CardPanel -> extends credit line with zero back-paddles.
	var notes: Dictionary = main._card["notes"]
	var clip: Control = notes["view"]["clip"]
	var content: Control = notes["view"]["content"]
	var credit_rect: Rect2 = Rect2()
	for h in notes.get("action_hits", []):
		if str(h.get("id", "")) == "credit":
			credit_rect = h["rect"]
			break
	if credit_rect.size == Vector2.ZERO:
		bad.append("missing clickable hitbox for 'credit' map action")
	else:
		var click_pos: Vector2 = main.card_panel.position + clip.position + content.position + credit_rect.get_center()
		if not main.handle_input(_left_click(click_pos)):
			bad.append("clicking Credit Line row in CardPanel was not consumed")
		elif Levers.credit(rc.world, bid).is_empty():
			bad.append("clicking Credit Line row did not extend credit line: %s" % main.loop.last_credit_reason)

	main.free()
	return "ok" if bad.is_empty() else "; ".join(PackedStringArray(bad))


func test_clip_contents_toast_drydock_clearance_and_hash_changed_gates() -> String:
	Loc.set_locale(Loc.LOCALE_EN)
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var main: Variant = packed.instantiate()
	var rc := RunController.new(null, 84)
	main.initialize_systems(rc)
	main._resolve_child_nodes()
	main._build_readouts()

	var bad: Array[String] = []
	for p in [main.sidebar_panel, main.ticket_panel, main.card_panel, main.ticker_panel, main.fleet_panel]:
		if p == null or not p.clip_contents:
			bad.append("%s.clip_contents must be true" % (p.name if p != null else "null"))

	# 130% English keeps header wordmark visible and >= 3 ladder levels each side.
	main.settings.text_scale = 1.3
	main.apply_text_scale()
	main.loop.set_tab(M0Loop.Tab.MARKET)
	main._refresh_readouts()
	if not main.wordmark_label.visible:
		bad.append("wordmark_label hidden at 1.3x English")
	var k_130: int = int(main._ladder.get("layout_rows", 0))
	if k_130 < 3:
		bad.append("ladder layout_rows=%d < 3 at 1.3x English" % k_130)

	# ToastTray clears FleetPanel when visible and restores TOAST_TOP when hidden.
	main.toasts.push(ToastTray.KIND_FILLED, "BUY 10 ORE @ 50.0")
	main.loop.set_tab(M0Loop.Tab.FLEET)
	main._refresh_readouts()
	var t_host: Control = main._toast_rows[0]["host"]
	var fp_rect := Rect2(main.fleet_panel.position, main.fleet_panel.size)
	if not t_host.visible or t_host.position.y < fp_rect.end.y:
		bad.append("toast on FLEET tab (y=%.1f vis=%s) overlaps FleetPanel bottom %.1f" % [t_host.position.y, str(t_host.visible), fp_rect.end.y])
	main.loop.set_tab(M0Loop.Tab.MARKET)
	main._refresh_readouts()
	if absf(t_host.position.y - MainScene.TOAST_TOP) > 0.5:
		bad.append("toast did not return to TOAST_TOP (%.1f) when FleetPanel hidden, got %.1f" % [MainScene.TOAST_TOP, t_host.position.y])

	# Hot _changed() gates must not call var_to_str().
	for path in ["res://scenes/main.gd", "res://ui/fleet_panel_view.gd", "res://ui/trading_deck_view.gd", "res://ui/hud_chrome_view.gd"]:
		var src: String = FileAccess.get_file_as_string(path)
		var fn_idx: int = src.find("func _changed(")
		var fn_end: int = src.find("\nfunc ", fn_idx + 1)
		var fn_body: String = src.substr(fn_idx, fn_end - fn_idx) if fn_idx >= 0 else ""
		if fn_body.contains("var_to_str("):
			bad.append("%s::_changed() still calls var_to_str()" % path)

	# Verify FleetPanelView._changed() still detects in-place ship dict mutation.
	main.loop.set_tab(M0Loop.Tab.FLEET)
	rc.ships[0]["hull_pct"] = 90
	main._refresh_readouts()
	var sig_before: Array = main.fleet_view._sig.duplicate(true)
	rc.ships[0]["hull_pct"] = 45
	main._refresh_readouts()
	if main.fleet_view._sig == sig_before:
		bad.append("FleetPanelView._changed() missed in-place hull_pct mutation")

	main.free()
	return "ok" if bad.is_empty() else "; ".join(PackedStringArray(bad))


func test_sleep_banner_click_resumes_and_paused_speed_chip_highlight() -> String:
	Loc.set_locale(Loc.LOCALE_EN)
	InputRemap.active_mode = InputRemap.InputMode.GAMEPAD
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var main: Variant = packed.instantiate()
	var rc := RunController.new(null, 84)
	main.initialize_systems(rc)
	main._resolve_child_nodes()
	main._build_readouts()
	main._refresh_readouts()

	var bad: Array[String] = []
	# 1. shots_reskin.gd must resume clock before handle_wake("system_suspend") so 07-sleep-banner renders.
	var shots_src: String = FileAccess.get_file_as_string("res://tools/shots_reskin.gd")
	var wake_idx: int = shots_src.find("lp.handle_wake(\"system_suspend\")")
	var before_wake: String = shots_src.substr(maxi(0, wake_idx - 80), 80) if wake_idx > 0 else ""
	if wake_idx < 0 or not before_wake.contains("rc.sim_clock.resume()"):
		bad.append("shots_reskin.gd does not call rc.sim_clock.resume() before handle_wake")

	# 2. Clicking inside sleep_modal dispatches M0Loop.ACT_PAUSE and resumes; outside click does not.
	rc.sim_clock.resume()
	main.loop.handle_wake("system_suspend")
	main._refresh_readouts()
	if not main.sleep_modal.visible:
		bad.append("sleep_modal not visible after wake from running clock")
	if main.handle_input(_left_click(Vector2(10.0, 10.0))) or not rc.sim_clock.paused:
		bad.append("click outside sleep_modal should not resume")
	var sleep_center: Vector2 = main.sleep_modal.position + main.sleep_modal.size * 0.5
	if not main.handle_input(_left_click(sleep_center)):
		bad.append("click inside sleep_modal was not consumed")
	main._refresh_readouts()
	if rc.sim_clock.paused or main.sleep_modal.visible:
		bad.append("click inside sleep_modal did not resume and hide SleepBanner")

	# 3. Paused SPEED chip wears OCHRE plate with >= 4.5:1 INK text and live m0_pause keybind hint.
	rc.sim_clock.set_paused(true)
	main._refresh_readouts()
	var speed_chip: Dictionary = {}
	for c in (main.chrome_view.hdr["chips"] as Array):
		if str(c["key"]) == "SPEED":
			speed_chip = c
			break
	if speed_chip.is_empty():
		bad.append("SPEED header chip missing")
	else:
		var plate: HudKit.Plate = speed_chip["plate"]
		var cap: Label = speed_chip["label"]
		var val: Label = speed_chip["value"]
		if plate.fill != HudTheme.OCHRE:
			bad.append("paused SPEED chip plate fill is %s, want OCHRE" % str(plate.fill))
		if HudTheme.contrast(cap.get_theme_color("font_color"), plate.fill) < HudTheme.MIN_TEXT_CONTRAST:
			bad.append("paused SPEED label contrast < 4.5:1")
		if HudTheme.contrast(val.get_theme_color("font_color"), plate.fill) < HudTheme.MIN_TEXT_CONTRAST:
			bad.append("paused SPEED value contrast < 4.5:1")
		if not cap.text.contains(InputRemap.prompt_label(M0Loop.ACT_PAUSE, InputRemap.InputMode.GAMEPAD)):
			bad.append("paused SPEED label missing gamepad pause hint: '%s'" % cap.text)
		# Flip to KB+M -> hint switches to Space.
		InputRemap.active_mode = InputRemap.InputMode.KEYBOARD_MOUSE
		main._on_input_mode_changed()
		if not cap.text.contains(InputRemap.prompt_label(M0Loop.ACT_PAUSE, InputRemap.InputMode.KEYBOARD_MOUSE)):
			bad.append("paused SPEED label missing KB+M pause hint: '%s'" % cap.text)
		# Resume -> clears OCHRE fill and restores plain SPEED label.
		rc.sim_clock.set_paused(false)
		main._refresh_readouts()
		if plate.fill.a > 0.01 or cap.text != main.tr("HUD_CHIP_SPEED"):
			bad.append("resumed SPEED chip did not reset (alpha=%.2f cap='%s')" % [plate.fill.a, cap.text])

	InputRemap.active_mode = InputRemap.InputMode.GAMEPAD
	main.free()
	return "ok" if bad.is_empty() else "; ".join(PackedStringArray(bad))


func test_run_persistence_crt_motion_and_scroller_delegation() -> String:
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var main: Variant = packed.instantiate()
	var rc := RunController.new(null, 84)
	main.initialize_systems(rc)
	main._resolve_child_nodes()
	main._build_readouts()

	var bad: Array[String] = []
	if not (main.run_persistence is RunPersistence):
		bad.append("run_persistence is not RunPersistence")
	if not (main.crt_pipeline is CrtPipeline):
		bad.append("crt_pipeline is not CrtPipeline")
	if not (main.motion_ctrl is HudMotionController):
		bad.append("motion_ctrl is not HudMotionController")
	if not (main.hud_scroller is HudScroller):
		bad.append("hud_scroller is not HudScroller")

	main.set_crt_enabled(true)
	if main.crt_enabled != main.crt_pipeline.enabled or main._crt_material != main.crt_pipeline.material:
		bad.append("CRT pipeline property aliases out of sync")
	if not main.set_crt_preset("AMBER_P1") or main.crt_preset != main.crt_pipeline.preset:
		bad.append("CRT preset alias out of sync")
	main.set_crt_enabled(false)

	main.freeze_motion_at(0.25)
	if not is_equal_approx(main.ui_time, main.motion_ctrl.ui_time) or not main._motion_held or main._motion_mode != 1:
		bad.append("HudMotionController property aliases out of sync")
	if not is_equal_approx(main.ring_march_px(), main.motion_ctrl.ring_march_px(main.settings)):
		bad.append("ring_march_px() diverged from HudMotionController")
	if not is_equal_approx(main.map_pulse_phase(), main.motion_ctrl.map_pulse_phase(main.settings)):
		bad.append("map_pulse_phase() diverged from HudMotionController")

	main._scroll_t = 5.0
	if not is_equal_approx(main.hud_scroller.scroll_t, 5.0):
		bad.append("HudScroller scroll_t alias out of sync")
	if not is_equal_approx(MainScene.marquee_offset(5.0, 120.0), HudScroller.marquee_offset(5.0, 120.0)):
		bad.append("marquee_offset() diverged from HudScroller")

	if main.save_store != main.run_persistence.save_store or main.bags != main.run_persistence.bags:
		bad.append("RunPersistence property aliases out of sync")

	main.free()
	return "ok" if bad.is_empty() else "; ".join(PackedStringArray(bad))


func test_low_processor_sleep_gates_and_flicker_wrap() -> String:
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var main: Variant = packed.instantiate()
	var rc := RunController.new(null, 84)
	main.initialize_systems(rc)
	main._resolve_child_nodes()
	main._build_readouts()
	main.run_motion_from(1.0)
	main.settings.crt_filter = true
	main.settings.reduced_motion = false
	main.set_crt_enabled(true)
	var bad: Array[String] = []

	# Paused gates advance_motion & _update_crt_flicker.
	rc.sim_clock.set_paused(true)
	var t0: float = main.ui_time
	var f0: float = main.crt_pipeline.flicker_time
	main._process(0.1)
	if main.ui_time != t0 or main.crt_pipeline.flicker_time != f0:
		bad.append("paused _process advanced ui_time or flicker_time")
	rc.sim_clock.set_paused(false)

	# Onboarding hold gates advance_motion & _update_crt_flicker.
	main._onb_hold = "tabs"
	main._process(0.1)
	if main.ui_time != t0 or main.crt_pipeline.flicker_time != f0:
		bad.append("_onb_hold _process advanced ui_time or flicker_time")
	main._onb_hold = ""

	# Full-screen modal gates advance_motion & _update_crt_flicker.
	main.loop.overlay_state = M0Loop.OVERLAY_CHAPTER_11
	main._process(0.1)
	if main.ui_time != t0 or main.crt_pipeline.flicker_time != f0:
		bad.append("modal _process advanced ui_time or flicker_time")
	main.loop.overlay_state = M0Loop.OVERLAY_NONE

	# Settings modal gates advance_motion & _update_crt_flicker.
	main.settings_menu.open()
	main._process(0.1)
	if main.ui_time != t0 or main.crt_pipeline.flicker_time != f0:
		bad.append("settings_menu _process advanced ui_time or flicker_time")
	main.settings_menu.close()

	# Unpaused, unheld, no modal -> advances motion and wraps flicker_time with fmod(..., TAU).
	main._process(0.1)
	if main.ui_time <= t0 or main.crt_pipeline.flicker_time <= f0:
		bad.append("active _process did not advance ui_time/flicker_time")
	main.crt_pipeline.flicker_time = TAU - 0.02
	main.crt_pipeline.flicker_accum = 0.0
	main.crt_pipeline.update_crt_flicker(0.05, main.settings)
	if main.crt_pipeline.flicker_time < 0.0 or main.crt_pipeline.flicker_time >= TAU:
		bad.append("crt_pipeline.flicker_time did not wrap into [0, TAU): %.4f" % main.crt_pipeline.flicker_time)

	# refresh_map_layout suppresses 12 Hz motion-only redraw when paused or occluded.
	main.map_view.refresh_map_layout(rc, main.hud, main.tactical_map, main.market_modal, main.fleet_panel, main.ticker_panel, 1.0, 0.0, 0.0, false)
	var march_saved: float = main.map_view._map_last_ring_march
	main.map_view.refresh_map_layout(rc, main.hud, main.tactical_map, main.market_modal, main.fleet_panel, main.ticker_panel, 1.0, 7.0, 0.25, true)
	if not is_equal_approx(main.map_view._map_last_ring_march, march_saved):
		bad.append("suppress_motion_redraw=true still updated _map_last_ring_march")
	main.map_view.refresh_map_layout(rc, main.hud, main.tactical_map, main.market_modal, main.fleet_panel, main.ticker_panel, 1.0, 7.0, 0.25, false)
	if not is_equal_approx(main.map_view._map_last_ring_march, 7.0):
		bad.append("suppress_motion_redraw=false did not update _map_last_ring_march")

	main.free()
	return "ok" if bad.is_empty() else "; ".join(PackedStringArray(bad))


func test_wave3_fast_keys_vistas_and_rival_archetypes() -> String:
	Loc.set_locale(Loc.LOCALE_EN)
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var main: Variant = packed.instantiate()
	var rc := RunController.new(null, 84)
	rc.world = Barons.for_new_run()
	main.initialize_systems(rc)
	main._resolve_child_nodes()
	main._build_readouts()
	main.loop.dock_at("mars")
	main.hud.set_station("ceres")
	main.loop.set_tab(M0Loop.Tab.MAP)
	main._refresh_readouts(true)
	var bad: Array[String] = []

	# 1. Idle frames skip header, map_status, and route_card evaluations.
	var h0: int = main.chrome_view._header_eval_count
	var ms0: int = main.map_view._route_card_view._map_status_eval_count
	var rc0: int = main.map_view._route_card_view._route_card_eval_count
	for _i in 5:
		main._refresh_readouts(true)
	if main.chrome_view._header_eval_count != h0:
		bad.append("header re-evaluated on idle frames (%d -> %d)" % [h0, main.chrome_view._header_eval_count])
	if main.map_view._route_card_view._map_status_eval_count != ms0:
		bad.append("map_status re-evaluated on idle frames (%d -> %d)" % [ms0, main.map_view._route_card_view._map_status_eval_count])
	if main.map_view._route_card_view._route_card_eval_count != rc0:
		bad.append("route_card re-evaluated on idle frames (%d -> %d)" % [rc0, main.map_view._route_card_view._route_card_eval_count])

	# 2. FleetPanelView idle cache-hit skips re-evaluation.
	main.loop.set_tab(M0Loop.Tab.FLEET)
	main._refresh_readouts(true)
	var fl0: int = main.fleet_view._eval_count
	for _i in 5:
		main._refresh_readouts(true)
	if main.fleet_view._eval_count != fl0:
		bad.append("FleetPanelView re-evaluated on idle frames (%d -> %d)" % [fl0, main.fleet_view._eval_count])

	# 3. ModalController idle cache-hit skips resolution_model().
	main.loop.overlay_state = M0Loop.OVERLAY_CHAPTER_11
	main._refresh_readouts(true)
	var mr0: int = main.modal_ctrl._res_eval_count
	for _i in 5:
		main._refresh_readouts(true)
	if main.modal_ctrl._res_eval_count != mr0:
		bad.append("ModalController re-evaluated resolution_model on idle frames (%d -> %d)" % [mr0, main.modal_ctrl._res_eval_count])
	main.loop.overlay_state = M0Loop.OVERLAY_NONE

	# 4. Toast transform writes gated once settled (anim_step < 0).
	main.loop.set_tab(M0Loop.Tab.MAP)
	main.toasts.clear()
	main.toasts.push(ToastTray.KIND_FILLED, "BUY 10 ORE @ 50.0")
	main._refresh_toasts()
	main.toasts.toasts[0]["age"] = ToastTray.ANIM_SECONDS + 0.1
	main._refresh_toasts()
	var tw0: int = main.chrome_view._toast_transform_writes
	for _i in 5:
		main._refresh_toasts()
	if main.chrome_view._toast_transform_writes != tw0:
		bad.append("settled toast wrote transform on idle frames (%d -> %d)" % [tw0, main.chrome_view._toast_transform_writes])

	# 5. Station vista cards wired when no crisis card is active (docked & transit), replaced by crisis.
	main.loop.crisis_deck.active = []
	main.loop.dock_at("mars")
	main._refresh_readouts(true)
	var art: HudKit.Plate = main._card["art"]
	if not art.visible or art.texture != CardArt.texture("card_mars"):
		bad.append("docked mars CardPanel did not display card_mars vista texture")
	main.loop.dock_at("earth")
	main._refresh_readouts(true)
	if not art.visible or art.texture != CardArt.texture("card_earth"):
		bad.append("docked earth CardPanel did not display card_earth vista texture")
	rc.depart("ceres", main.loop.market)
	main._refresh_readouts(true)
	if not art.visible or art.texture != CardArt.texture("card_ceres"):
		bad.append("transit->ceres CardPanel did not display card_ceres vista texture")
	main.loop.crisis_deck.active = [{"uid": 99, "id": "localized_shortage", "kind": "shortage", "tier": "early", "name": "Localized Shortage", "text": "x", "band": "high", "station": "mars", "commodity": "ORE", "started_round": 1, "expires_round": 6, "rounds": 5, "effects": {"price_bps": 1000}}]
	main._refresh_readouts(true)
	if not art.visible or art.texture != CardArt.texture("localized_shortage"):
		bad.append("active crisis did not replace station vista card art")

	# 6. map_state_sig quantizes transit prog to 12 Hz via HudMotion.step_index.
	var map_src: String = FileAccess.get_file_as_string("res://ui/tactical_map_view.gd")
	if not map_src.contains("HudMotion.step_index(raw_prog, HudMotion.FPS)"):
		bad.append("map_state_sig missing HudMotion.step_index quantization")
	var dm_idx: int = map_src.find("func draw_map(")
	var dm_end: int = map_src.find("\nfunc ", dm_idx + 1)
	var dm_body: String = map_src.substr(dm_idx, dm_end - dm_idx) if dm_idx >= 0 else ""
	if dm_body.contains("get_station_screen_pos("):
		bad.append("draw_map() still calls get_station_screen_pos() instead of reusing discs")

	# 7. Distinct rival archetypes.
	if TacticalMapView.rival_archetype("kessler_freight") != FleetView.FREIGHTER:
		bad.append("kessler_freight archetype mismatch")
	if TacticalMapView.rival_archetype("blackwater_lines") != FleetView.INTERCEPTOR:
		bad.append("blackwater_lines archetype mismatch")
	if TacticalMapView.rival_archetype("ember_haulage") != FleetView.HAULER:
		bad.append("ember_haulage archetype mismatch")

	main.free()
	return "ok" if bad.is_empty() else "; ".join(PackedStringArray(bad))


func test_in_transit_ticket_dash_fleet_top_y_and_map_suppression() -> String:
	Loc.set_locale(Loc.LOCALE_EN)
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var main: Variant = packed.instantiate()
	var rc := RunController.new(null, 84)
	rc.cr = 50000
	rc.cargo = {"ORE": 10}
	rc.ships = [
		{"id": "h0", "hull_value_cr": 0, "archetype": "SCRAP_BARGE", "hull_pct": 88, "shield_pct": 40},
		{"id": "h1", "hull_value_cr": 0, "archetype": "INTERCEPTOR", "hull_pct": 100, "shield_pct": 100},
	]
	main.initialize_systems(rc)
	main._resolve_child_nodes()
	main._build_readouts()
	var bad: Array[String] = []

	# 1. In-transit TicketTotalValue renders "—" matching TicketStockValue "—".
	main.loop.set_tab(M0Loop.Tab.MARKET)
	rc.depart("ceres", main.loop.market)
	main._refresh_readouts()
	var tot_v: Label = main._ticket["total_v"]
	var stock_v: Label = main._ticket["stock_v"]
	var hold_v: Label = main._ticket["hold_v"]
	if tot_v.text != "—":
		bad.append("in-transit TicketTotalValue expected '—', got '%s'" % tot_v.text)
	if stock_v.text != "—":
		bad.append("in-transit TicketStockValue expected '—', got '%s'" % stock_v.text)
	for i in main._ticket["prompts"].size():
		var pr: Control = main._ticket["prompts"][i]
		if pr.visible and Rect2(hold_v.position, hold_v.size).intersects(Rect2(pr.position, pr.size)):
			bad.append("in-transit TicketHoldValue overlaps Prompt%d" % i)

	# 2. Tab.FLEET with map_label hidden positions FleetPanel near MAP_RECT.y + 8.0 (not 112.0).
	rc.transit = {}
	rc.docked_at = "mars"
	main.loop.set_tab(M0Loop.Tab.FLEET)
	main._refresh_readouts()
	var want_top: float = HudLayout.MAP_RECT.position.y + 8.0
	if main.map_label.visible:
		bad.append("map_label must be hidden on Tab.FLEET")
	if absf(main.fleet_panel.position.y - want_top) > 0.5:
		bad.append("FleetPanel top Y expected %.1f, got %.1f" % [want_top, main.fleet_panel.position.y])
	if main.fleet_panel.position.y + main.fleet_panel.size.y > main.ticker_panel.position.y + 0.5:
		bad.append("FleetPanel bottom %.1f overlaps TickerPanel %.1f" % [main.fleet_panel.position.y + main.fleet_panel.size.y, main.ticker_panel.position.y])
	for i in main._fleet["hulls"].size():
		var hr: Dictionary = main._fleet["hulls"][i]
		var hbg: HudKit.Plate = hr["bg"]
		var hchip: HudKit.Plate = hr["tag"]
		if hchip.visible and not Rect2(hbg.position, hbg.size).encloses(Rect2(hchip.position, hchip.size)):
			bad.append("FleetArch%d escapes its hull row bounds" % i)

	# 3. TacticalMapView.draw_map() returns early after draw_orbit_plane() while fleet_open is true.
	var map_src: String = FileAccess.get_file_as_string("res://ui/tactical_map_view.gd")
	var dm_idx: int = map_src.find("func draw_map(")
	var dm_end: int = map_src.find("\nfunc ", dm_idx + 1)
	var dm_body: String = map_src.substr(dm_idx, dm_end - dm_idx) if dm_idx >= 0 else ""
	var plane_pos: int = dm_body.find("draw_orbit_plane(tactical_map)")
	var guard_pos: int = dm_body.find("if fleet_open:\n\t\treturn")
	var icon_pos: int = dm_body.find("MapIcons.draw_icon(")
	if plane_pos < 0 or guard_pos < plane_pos or (icon_pos >= 0 and guard_pos > icon_pos):
		bad.append("draw_map() must return after draw_orbit_plane() when fleet_open is true before drawing icons/rings")

	main.free()
	return "ok" if bad.is_empty() else "; ".join(PackedStringArray(bad))


func test_dummy_physics_subviewport_snap_fbo_shrink_and_imports() -> String:
	var bad: Array[String] = []
	if str(ProjectSettings.get_setting("physics/2d/physics_engine")) != "Dummy":
		bad.append("physics/2d/physics_engine expected Dummy, got %s" % str(ProjectSettings.get_setting("physics/2d/physics_engine")))
	if str(ProjectSettings.get_setting("physics/3d/physics_engine")) != "Dummy":
		bad.append("physics/3d/physics_engine expected Dummy, got %s" % str(ProjectSettings.get_setting("physics/3d/physics_engine")))

	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var main: Variant = packed.instantiate()
	main._resolve_child_nodes()
	if not main.sub_viewport.snap_2d_transforms_to_pixel:
		bad.append("MainScene SubViewport missing snap_2d_transforms_to_pixel = true")

	main.set_crt_enabled(false)
	if main.sub_viewport.size != Vector2i(2, 2):
		bad.append("MainScene SubViewport did not shrink to 2x2 when CRT off: %s" % str(main.sub_viewport.size))
	if main.viewport_container.stretch:
		bad.append("MainScene ViewportContainer stretch should be false when CRT off")

	main.set_crt_enabled(true)
	if main.sub_viewport.size != Vector2i(1280, 800):
		bad.append("MainScene SubViewport did not restore 1280x800 when CRT on: %s" % str(main.sub_viewport.size))
	if main.viewport_container.size.x < 2.0 and main.viewport_container.stretch:
		bad.append("MainScene ViewportContainer stretch should stay false off-tree when size < 2x2")
	main.free()

	var card_dir := DirAccess.open("res://assets/card_art")
	if card_dir == null:
		bad.append("failed to open res://assets/card_art")
	else:
		var import_count: int = 0
		for fn in card_dir.get_files():
			if fn.ends_with(".png.import"):
				import_count += 1
				var imp_txt: String = FileAccess.get_file_as_string("res://assets/card_art".path_join(fn))
				if not imp_txt.contains("process/size_limit=512"):
					bad.append("%s missing process/size_limit=512" % fn)
		if import_count != 16:
			bad.append("expected 16 card_art .import files, found %d" % import_count)

	var keyart_imp: String = FileAccess.get_file_as_string("res://assets/title/keyart.png.import")
	if not keyart_imp.contains("mipmaps/generate=false"):
		bad.append("title/keyart.png.import missing mipmaps/generate=false")

	return "ok" if bad.is_empty() else "; ".join(PackedStringArray(bad))


func test_hit_rect_gating_paused_process_sleep_insolvent_fast_and_map_cache() -> String:
	Loc.set_locale(Loc.LOCALE_EN)
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var main: Variant = packed.instantiate()
	var rc := RunController.new(null, 84)
	rc.world = Barons.for_new_run()
	rc.attach_short_desk()
	main.initialize_systems(rc)
	main._resolve_child_nodes()
	main._build_readouts()
	main.loop.set_tab(M0Loop.Tab.MARKET)
	main.hud.set_station("mars")
	main.hud.set_commodity("ORE")
	main.settings.reduced_motion = false
	main.hud.post_headline("LONG ".repeat(60), "MARKET", "INFO")
	main._refresh_readouts()
	var bad: Array[String] = []

	# 1. Idle _refresh_readouts(true) gates _cache_desktop_hit_rects(); explicit _refresh_readouts() and mouse clicks update it.
	var hb0: int = main._hit_rects_build_count
	for _i in 4:
		main._refresh_readouts(true)
	if main._hit_rects_build_count != hb0:
		bad.append("idle _refresh_readouts(true) rebuilt _hit_rects (%d -> %d)" % [hb0, main._hit_rects_build_count])
	main._refresh_readouts()
	if main._hit_rects_build_count != hb0 + 1:
		bad.append("explicit _refresh_readouts() did not rebuild _hit_rects (%d -> %d)" % [hb0, main._hit_rects_build_count])
	var hb_pre_click: int = main._hit_rects_build_count
	var tab_rects: Array = main._hit_rects.get("header_tabs", []) as Array
	if not tab_rects.is_empty():
		main.handle_input(_left_click(main.header_panel.position + (tab_rects[M0Loop.Tab.MARKET] as Rect2).get_center()))
		if main._hit_rects_build_count != hb_pre_click + 1:
			bad.append("mouse click did not refresh _hit_rects (%d -> %d)" % [hb_pre_click, main._hit_rects_build_count])
	if not main._ticket.has("prompt_actions") or (main._ticket["prompt_actions"] as Array).is_empty():
		bad.append("TradingDeckView.refresh_ticket() did not cache ticket['prompt_actions']")

	# 2. Paused _process stops _scroll_t, ticker advance, _refresh_readouts(true), and _hit_rects churn.
	main.toasts.clear()
	main.round_pulse_timer = 0.0
	rc.sim_clock.set_paused(true)
	main._refresh_readouts()
	var ref_paused_0: int = main._refresh_readouts_count
	var hb_paused_0: int = main._hit_rects_build_count
	var scroll_paused_0: float = main._scroll_t
	var ticker_pos_0: float = main.ticker_labels[0].position.x
	for _i in 5:
		main._process(0.05)
	if main._refresh_readouts_count != ref_paused_0:
		bad.append("paused steady-state _process called _refresh_readouts (%d -> %d)" % [ref_paused_0, main._refresh_readouts_count])
	if main._hit_rects_build_count != hb_paused_0:
		bad.append("paused steady-state _process rebuilt _hit_rects (%d -> %d)" % [hb_paused_0, main._hit_rects_build_count])
	if main._scroll_t != scroll_paused_0 or main.ticker_labels[0].position.x != ticker_pos_0:
		bad.append("paused _process advanced _scroll_t or ticker")

	# _mark_ui_dirty() wakes one refresh while paused.
	main._mark_ui_dirty()
	main._process(0.016)
	if main._refresh_readouts_count != ref_paused_0 + 1:
		bad.append("paused _process skipped refresh after _mark_ui_dirty() (%d -> %d)" % [ref_paused_0, main._refresh_readouts_count])

	# settings_open and _onb_hold also freeze _scroll_t and skip steady-state refreshes.
	rc.sim_clock.set_paused(false)
	main.settings_menu.open()
	main._process(0.016)
	var ref_set_0: int = main._refresh_readouts_count
	var sc_set_0: float = main._scroll_t
	main._process(0.05)
	main._process(0.05)
	if main._refresh_readouts_count != ref_set_0 or main._scroll_t != sc_set_0:
		bad.append("settings_open steady-state _process churned (ref %d->%d, scroll %.3f->%.3f)" % [ref_set_0, main._refresh_readouts_count, sc_set_0, main._scroll_t])
	main.settings_menu.close()

	main._onb_hold = "tabs"
	main._process(0.016)
	var ref_onb_0: int = main._refresh_readouts_count
	var sc_onb_0: float = main._scroll_t
	main._process(0.05)
	main._process(0.05)
	if main._refresh_readouts_count != ref_onb_0 or main._scroll_t != sc_onb_0:
		bad.append("_onb_hold steady-state _process churned (ref %d->%d, scroll %.3f->%.3f)" % [ref_onb_0, main._refresh_readouts_count, sc_onb_0, main._scroll_t])
	main._onb_hold = ""

	# 3. RunController.is_insolvent_fast() matches assess()["insolvent"] across solvent, exact boundary, cargo/ships, haircut, and short_desk cases.
	var chk := RunController.new(null, 99, DoomsdayClock.new(36000, 0, 0, 0), {}, 30)
	chk.attach_short_desk()
	chk.cr = 1000
	chk.cargo = {"ORE": 10, "FOOD": 5}
	chk.ships = [{"id": "h0", "hull_value_cr": 2000}]
	chk.doomsday.principal_debt = 0
	chk.doomsday.accrued_interest = 0
	chk.doomsday.accrued_burn = 0
	if chk.is_insolvent_fast() != bool(chk.assess().get("insolvent", false)):
		bad.append("is_insolvent_fast mismatch when solvent")
	var base_liq: int = int(chk.assess()["liquidation_value"])
	chk.doomsday.principal_debt = base_liq
	if chk.is_insolvent_fast() != false or bool(chk.assess().get("insolvent", false)) != false:
		bad.append("is_insolvent_fast mismatch at exact boundary (debt == liq)")
	chk.doomsday.principal_debt = base_liq + 1
	if chk.is_insolvent_fast() != true or bool(chk.assess().get("insolvent", false)) != true:
		bad.append("is_insolvent_fast mismatch at boundary + 1")
	# Positive short equity makes corp solvent again; negative short equity pushes insolvent.
	chk.short_desk.positions = [{"id": "sh_1", "commodity": "ORE", "qty": 10, "entry_price": 200, "last_mark_price": 150, "collateral_cr": 600}]
	if chk.is_insolvent_fast() != bool(chk.assess().get("insolvent", false)):
		bad.append("is_insolvent_fast mismatch with profitable short position")
	chk.doomsday.principal_debt = base_liq
	chk.short_desk.positions = [{"id": "sh_1", "commodity": "ORE", "qty": 10, "entry_price": 100, "last_mark_price": 300, "collateral_cr": 300}]
	if chk.is_insolvent_fast() != bool(chk.assess().get("insolvent", false)):
		bad.append("is_insolvent_fast mismatch with deeply negative short equity")
	# Haircut modifier changes liquidation value.
	chk.short_desk.positions = []
	chk.apply_modifiers({"liquidation_haircut_bps": {"add": 2000, "mul_bps": 10000}})
	chk.doomsday.principal_debt = int(chk.assess()["liquidation_value"])
	if chk.is_insolvent_fast() != bool(chk.assess().get("insolvent", false)):
		bad.append("is_insolvent_fast mismatch with custom haircut_bps at boundary")
	chk.doomsday.principal_debt += 1
	if chk.is_insolvent_fast() != bool(chk.assess().get("insolvent", false)):
		bad.append("is_insolvent_fast mismatch with custom haircut_bps past boundary")

	# 4. Source guards: draw_map() reuses _map_layout_cache before map_state_sig(), _refresh_card() checks card_is_clean() first, and prompts()/ticket_fast_key() use is_insolvent_fast().
	var map_src: String = FileAccess.get_file_as_string("res://ui/tactical_map_view.gd")
	var dm_idx: int = map_src.find("func draw_map(")
	var dm_end: int = map_src.find("\nfunc ", dm_idx + 1)
	var dm_body: String = map_src.substr(dm_idx, dm_end - dm_idx) if dm_idx >= 0 else ""
	var cache_pos: int = dm_body.find("if not _map_layout_cache.is_empty() and not map_dirty:")
	var sig_pos: int = dm_body.find("map_state_sig(")
	if cache_pos < 0 or (sig_pos >= 0 and sig_pos < cache_pos):
		bad.append("draw_map() does not reuse _map_layout_cache before calling map_state_sig()")

	var main_src: String = FileAccess.get_file_as_string(MAIN_SCRIPT_PATH)
	var rc_idx: int = main_src.find("func _refresh_card(")
	var rc_end: int = main_src.find("\nfunc ", rc_idx + 1)
	var rc_body: String = main_src.substr(rc_idx, rc_end - rc_idx) if rc_idx >= 0 else ""
	var clean_pos: int = rc_body.find("card_is_clean(")
	var sd_pos: int = rc_body.find("short_desk_state(")
	var cp_pos: int = rc_body.find("baron_counterplay_state(")
	var ma_pos: int = rc_body.find("map_context_actions(")
	if clean_pos < 0 or clean_pos > sd_pos or clean_pos > cp_pos or clean_pos > ma_pos:
		bad.append("_refresh_card() must check card_is_clean() before short_desk_state/baron_counterplay_state/map_context_actions")
	var hr_idx: int = main_src.find("func _cache_desktop_hit_rects(")
	var hr_end: int = main_src.find("\nfunc ", hr_idx + 1)
	var hr_body: String = main_src.substr(hr_idx, hr_end - hr_idx) if hr_idx >= 0 else ""
	if hr_body.contains("prompts(") or not hr_body.contains("prompt_actions"):
		bad.append("_cache_desktop_hit_rects() must read cached prompt_actions instead of calling prompts()")

	var tdv_src: String = FileAccess.get_file_as_string("res://ui/trading_deck_view.gd")
	for fn_name in ["func prompts(", "func ticket_fast_key("]:
		var f_idx: int = tdv_src.find(fn_name)
		var f_end: int = tdv_src.find("\nfunc ", f_idx + 1)
		var f_body: String = tdv_src.substr(f_idx, f_end - f_idx) if f_idx >= 0 else ""
		if f_body.contains(".assess(") or not f_body.contains("is_insolvent_fast()"):
			bad.append("%s must use is_insolvent_fast() instead of assess()" % fn_name)

	main.free()
	return "ok" if bad.is_empty() else "; ".join(PackedStringArray(bad))


func test_settings_slider_drag_and_out_of_bounds_release_in_main_scene() -> String:
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var main: MainScene = packed.instantiate()
	main.initialize_systems(RunController.new(null, 84))
	main._resolve_child_nodes()
	main._build_readouts()
	main.settings_menu.open()
	main._refresh_readouts()
	var sv: SettingsView = main.settings_view
	var vol_row: int = -1
	for i in main.settings_menu.rows().size():
		if int(main.settings_menu.rows()[i]["kind"]) == SettingsMenu.Row.ALERT_VOLUME:
			vol_row = i
			break
	if vol_row < 0:
		main.free()
		return "ALERT_VOLUME row not found"
	var bad: Array[String] = []
	var origin: Vector2 = main.settings_modal.position + sv.position
	var tr_rect: Rect2 = sv._slider_track_rect(vol_row)
	var y_mid: float = tr_rect.get_center().y

	# 1. Press -> drag -> release INSIDE SettingsView bounds.
	var p_start: Vector2 = origin + Vector2(tr_rect.position.x, y_mid)
	var p_drag_in: Vector2 = origin + Vector2(tr_rect.position.x + tr_rect.size.x * 0.4, y_mid)
	var p_rel_in := InputEventMouseButton.new()
	p_rel_in.button_index = MOUSE_BUTTON_LEFT
	p_rel_in.pressed = false
	p_rel_in.position = p_drag_in
	var mm_in := InputEventMouseMotion.new()
	mm_in.button_mask = MOUSE_BUTTON_MASK_LEFT
	mm_in.position = p_drag_in
	if not main.handle_input(_left_click(p_start)):
		bad.append("slider press (in-bounds case) not handled")
	if not sv._dragging_slider:
		bad.append("slider press did not set _dragging_slider")
	if not main.handle_input(mm_in) or absf(main.settings.alert_volume - 0.4) > 0.001:
		bad.append("slider drag to 40%% got %.3f" % main.settings.alert_volume)
	if not main.handle_input(p_rel_in) or sv._dragging_slider or sv._drag_slider_row != -1:
		bad.append("in-bounds release did not clear _dragging_slider (drag=%s row=%d)" % [str(sv._dragging_slider), sv._drag_slider_row])

	# 2. Press -> drag -> release OUTSIDE SettingsView bounds.
	var p_drag_out: Vector2 = origin + Vector2(tr_rect.position.x + tr_rect.size.x * 0.7, y_mid)
	var mm_out := InputEventMouseMotion.new()
	mm_out.button_mask = MOUSE_BUTTON_MASK_LEFT
	mm_out.position = p_drag_out
	var p_rel_out := InputEventMouseButton.new()
	p_rel_out.button_index = MOUSE_BUTTON_LEFT
	p_rel_out.pressed = false
	p_rel_out.position = Vector2(-200.0, -200.0)
	main.handle_input(_left_click(p_start))
	if not main.handle_input(mm_out) or absf(main.settings.alert_volume - 0.7) > 0.001:
		bad.append("second slider drag to 70%% got %.3f" % main.settings.alert_volume)
	if not main.handle_input(p_rel_out) or sv._dragging_slider or sv._drag_slider_row != -1:
		bad.append("out-of-bounds release did not clear _dragging_slider (drag=%s row=%d)" % [str(sv._dragging_slider), sv._drag_slider_row])
	var mm_after := InputEventMouseMotion.new()
	mm_after.button_mask = MOUSE_BUTTON_MASK_LEFT
	mm_after.position = origin + Vector2(tr_rect.position.x + tr_rect.size.x * 0.1, y_mid)
	if main.handle_input(mm_after) or absf(main.settings.alert_volume - 0.7) > 0.001:
		bad.append("slider kept scrubbing after out-of-bounds release (vol=%.3f)" % main.settings.alert_volume)

	# 3. SettingsView.refresh() resets drag state when menu is closed.
	sv._dragging_slider = true
	sv._drag_slider_row = vol_row
	main.settings_menu.close()
	sv.refresh()
	if sv._dragging_slider or sv._drag_slider_row != -1:
		bad.append("SettingsView.refresh() while closed did not reset drag state")

	main.free()
	return "ok" if bad.is_empty() else "; ".join(PackedStringArray(bad))

