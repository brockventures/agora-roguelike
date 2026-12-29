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
		return "viewport size constants mismatch (expected 1280x800, got %dx%d)" % [main.VIEWPORT_WIDTH, main.VIEWPORT_HEIGHT]
	if main.custom_minimum_size != Vector2(1280.0, 800.0):
		return "root Control custom_minimum_size mismatch: %s" % str(main.custom_minimum_size)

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
	if main.trading_overlay == null:
		scene.free()
		return "trading_overlay (TradingOverlay) is null"
	if main.gamepad_focus == null:
		scene.free()
		return "gamepad_focus (GamepadFocus) is null"
	if main.vector_orrery == null:
		scene.free()
		return "vector_orrery (VectorOrrery) is null"
	if main.tactile_audio == null:
		scene.free()
		return "tactile_audio (TactileAudio) is null"

	# Check child model coherence
	if main.tactical_map.selected_station != main.hud.active_station:
		scene.free()
		return "tactical map station mismatch with HUD active station"
	if main.trading_overlay.selected_commodity != main.hud.active_commodity:
		scene.free()
		return "trading overlay commodity mismatch with HUD active commodity"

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
	if main.vector_orrery.crt_enabled != false:
		scene.free()
		return "set_crt_enabled(false) did not update vector_orrery"
	var enabled_param = mat.get_shader_parameter("enabled")
	if enabled_param != false:
		scene.free()
		return "set_crt_enabled(false) did not update shader material"

	main.set_crt_enabled(true)
	if main.vector_orrery.crt_enabled != true:
		scene.free()
		return "set_crt_enabled(true) failed"

	# Test preset change
	main.set_crt_preset("AMBER_P1")
	if main.vector_orrery.current_preset != "AMBER_P1":
		scene.free()
		return "set_crt_preset failed to update orrery preset"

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
	if main.trading_overlay.controller != rc:
		scene.free()
		return "controller was not bound to TradingOverlay"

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
	if hold_v.text != "12 HELD · 38 FREE":
		scene.free()
		return "expected TicketHoldValue '12 HELD · 38 FREE', got '%s'" % hold_v.text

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
	var src: String = FileAccess.get_file_as_string(MAIN_SCRIPT_PATH)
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
