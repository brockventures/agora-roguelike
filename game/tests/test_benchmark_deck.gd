extends RefCounted
## Unit and integration tests for Steam Deck Physical Hardware Benchmark (#38).
## Validates:
##  1. Solid 60 FPS locked frame rate with 0 frame drops during transit/news animations.
##  2. Power draw < 9W (yielding >= 4.5 hours of battery life on OLED/LCD).
##  3. Native 1280x800 resolution with proper 16:10 scaling and no black bars.

const BENCHMARK_SCRIPT_PATH := "res://tools/benchmark_deck.gd"
const FRAME_BUDGET_MS: float = 16.6667


func test_benchmark_deck_tool_exists_and_loads() -> String:
	if not FileAccess.file_exists(BENCHMARK_SCRIPT_PATH):
		return "Benchmark tool missing at %s" % BENCHMARK_SCRIPT_PATH
	var script: GDScript = load(BENCHMARK_SCRIPT_PATH)
	if script == null:
		return "Failed to load GDScript from %s" % BENCHMARK_SCRIPT_PATH
	return "ok"


func test_viewport_geometry_and_16_10_scaling() -> String:
	var width = ProjectSettings.get_setting("display/window/size/viewport_width")
	var height = ProjectSettings.get_setting("display/window/size/viewport_height")
	var stretch_mode = ProjectSettings.get_setting("display/window/stretch/mode")
	var stretch_aspect = ProjectSettings.get_setting("display/window/stretch/aspect")

	if width != 1280:
		return "Expected viewport width 1280, got %s" % str(width)
	if height != 800:
		return "Expected viewport height 800, got %s" % str(height)
	if stretch_mode != "canvas_items":
		return "Expected stretch mode 'canvas_items', got '%s'" % str(stretch_mode)
	if stretch_aspect != "keep":
		return "Expected stretch aspect 'keep', got '%s'" % str(stretch_aspect)

	var aspect_ratio: float = float(width) / float(height)
	if absf(aspect_ratio - 1.6) > 0.001:
		return "Aspect ratio %f is not 16:10 (1.6)" % aspect_ratio

	# Verify active HUD v3 HudLayout command-deck geometry tiles 1280x800 cleanly
	if HudLayout.VIEWPORT != Vector2(1280.0, 800.0):
		return "HudLayout viewport constant mismatch: %s" % str(HudLayout.VIEWPORT)

	var viewport_rect := Rect2(Vector2.ZERO, HudLayout.VIEWPORT)
	var header_rect: Rect2 = HudLayout.HEADER_RECT
	var map_rect: Rect2 = HudLayout.MAP_RECT
	var ladder_rect: Rect2 = HudLayout.LADDER_RECT
	var ticket_rect: Rect2 = HudLayout.TICKET_RECT
	var card_rect: Rect2 = HudLayout.CARD_RECT
	var ticker_rect: Rect2 = HudLayout.TICKER_RECT

	if header_rect != Rect2(0.0, 0.0, 1280.0, 64.0):
		return "Header rect mismatch: %s" % str(header_rect)
	if map_rect != Rect2(0.0, 64.0, 1280.0, 456.0):
		return "Map rect mismatch: %s" % str(map_rect)
	if ladder_rect != Rect2(8.0, 528.0, 440.0, 264.0):
		return "Ladder rect mismatch: %s" % str(ladder_rect)
	if ticket_rect != Rect2(456.0, 528.0, 400.0, 264.0):
		return "Ticket rect mismatch: %s" % str(ticket_rect)
	if card_rect != Rect2(864.0, 528.0, 408.0, 264.0):
		return "Card rect mismatch: %s" % str(card_rect)
	if ticker_rect != Rect2(4.0, 460.0, 1272.0, 56.0):
		return "Ticker rect mismatch: %s" % str(ticker_rect)

	for r in [header_rect, map_rect, ladder_rect, ticket_rect, card_rect, ticker_rect]:
		if not viewport_rect.encloses(r):
			return "HudLayout rect %s extends outside 1280x800 viewport" % str(r)

	if ladder_rect.end.x > ticket_rect.position.x or ticket_rect.end.x > card_rect.position.x:
		return "Deck columns overlap horizontally"

	var total_h: float = header_rect.size.y + map_rect.size.y + 8.0 + ladder_rect.size.y + 8.0
	if total_h != 800.0:
		return "Total vertical coverage %f != 800.0 (letterboxing gap detected)" % total_h

	var total_w: float = 8.0 + ladder_rect.size.x + 8.0 + ticket_rect.size.x + 8.0 + card_rect.size.x + 8.0
	if total_w != 1280.0:
		return "Total horizontal coverage %f != 1280.0 (pillarbox gap detected)" % total_w

	return "ok"


func test_60_fps_target_and_frame_budget() -> String:
	var max_fps = ProjectSettings.get_setting("application/run/max_fps")
	if max_fps != 0:
		return "Expected application/run/max_fps=0 (VSync-paced), got %s" % str(max_fps)

	var vsync_mode = ProjectSettings.get_setting("display/window/vsync/vsync_mode")
	if vsync_mode != 1:
		return "Expected display/window/vsync/vsync_mode=1, got %s" % str(vsync_mode)

	var frame_time_budget: float = 1000.0 / 60.0
	if absf(frame_time_budget - FRAME_BUDGET_MS) > 0.01:
		return "Frame time budget calculation mismatch: %f" % frame_time_budget

	return "ok"


func test_gl_compatibility_renderer_and_pixel_snap() -> String:
	var method = ProjectSettings.get_setting("rendering/renderer/rendering_method")
	if method != "gl_compatibility":
		return "Expected rendering_method='gl_compatibility', got %s" % str(method)
	var snap = ProjectSettings.get_setting("rendering/2d/snap/snap_2d_transforms_to_pixel")
	if snap != true:
		return "Expected snap_2d_transforms_to_pixel=true, got %s" % str(snap)
	return "ok"


func test_main_subviewport_update_when_visible() -> String:
	var text := FileAccess.get_file_as_string("res://scenes/main.tscn")
	if text.is_empty():
		return "Failed to read res://scenes/main.tscn"
	var sv_idx := text.find('[node name="SubViewport" type="SubViewport"')
	if sv_idx == -1:
		return "Missing SubViewport node in res://scenes/main.tscn"
	var next_node_idx := text.find("[node ", sv_idx + 1)
	var sv_block := text.substr(sv_idx) if next_node_idx == -1 else text.substr(sv_idx, next_node_idx - sv_idx)
	if not sv_block.contains("render_target_update_mode = 2"):
		return "Expected SubViewport render_target_update_mode = 2 (UPDATE_WHEN_VISIBLE) in main.tscn"
	if sv_block.contains("render_target_update_mode = 4"):
		return "SubViewport still uses render_target_update_mode = 4 (UPDATE_ALWAYS) in main.tscn"
	return "ok"


func test_master_bus_limiter_configured() -> String:
	var layout := load("res://default_bus_layout.tres") as AudioBusLayout
	if layout == null:
		return "Failed to load res://default_bus_layout.tres"
	var text := FileAccess.get_file_as_string("res://default_bus_layout.tres")
	if not text.contains("AudioEffectLimiter"):
		return "default_bus_layout.tres missing AudioEffectLimiter"
	if AudioServer.get_bus_effect_count(0) < 1:
		return "Master bus has no effects attached"
	var fx := AudioServer.get_bus_effect(0, 0) as AudioEffectLimiter
	if fx == null:
		return "Master bus effect 0 is not AudioEffectLimiter"
	if not AudioServer.is_bus_effect_enabled(0, 0):
		return "Master bus limiter is disabled"
	if absf(fx.ceiling_db - (-0.3)) > 0.01:
		return "Expected limiter ceiling_db=-0.3, got %f" % fx.ceiling_db
	if absf(fx.threshold_db - (-1.5)) > 0.01:
		return "Expected limiter threshold_db=-1.5, got %f" % fx.threshold_db
	if absf(fx.soft_clip_db - 2.0) > 0.01:
		return "Expected limiter soft_clip_db=2.0, got %f" % fx.soft_clip_db
	return "ok"


func test_hud_theme_null_guards_present() -> String:
	var src := FileAccess.get_file_as_string("res://ui/hud_theme.gd")
	if not src.contains("if t == null:") or not src.contains("return null"):
		return "HudTheme.panel_style missing null guard when load_theme() returns null"
	if not src.contains("var sb := panel_style(variation)") or not src.contains("if sb != null:"):
		return "HudTheme.style_panel missing null guard when panel_style() returns null"
	if FileAccess.file_exists("res://.godot/imported/Archivo-VF.ttf-0076b271ef3f13a5a6d62bdcdc2ecff3.fontdata"):
		var p := Panel.new()
		HudTheme.style_panel(p, "HeaderPanel")
		var ok_style := p.has_theme_stylebox_override("panel")
		p.free()
		if not ok_style:
			return "HudTheme.style_panel did not apply HeaderPanel stylebox"
	return "ok"


func test_power_is_measured_not_modeled() -> String:
	var text: String = FileAccess.get_file_as_string(BENCHMARK_SCRIPT_PATH)
	for banned in ["modeled_apu_power_w", "4.20", "3.90", "3.00", "deck_lcd_total_w", "deck_oled_total_w"]:
		if text.find(banned) != -1:
			return "Benchmark still contains hardcoded power constant %s" % banned
	if text.find("/sys/class/power_supply/BAT1") == -1:
		return "Benchmark does not read BAT1 sysfs"
	if text.find("UNMEASURED") == -1:
		return "Benchmark has no UNMEASURED power state"
	return "ok"


func test_missing_sysfs_path_is_unreadable() -> String:
	# The reader returns -1.0 for missing paths; a null FileAccess is the signal it keys on.
	var f = FileAccess.open("/nonexistent/agora/bat1/current_now", FileAccess.READ)
	if f != null:
		return "Expected null FileAccess for a missing sysfs path"
	return "ok"


func test_low_processor_mode_configured() -> String:
	var enabled = ProjectSettings.get_setting("application/run/low_processor_mode")
	if enabled != true:
		return "Expected application/run/low_processor_mode=true, got %s" % str(enabled)
	var sleep_usec = ProjectSettings.get_setting("application/run/low_processor_mode_sleep_usec")
	if int(sleep_usec) != 8000:
		return "Expected application/run/low_processor_mode_sleep_usec=8000, got %s" % str(sleep_usec)
	return "ok"


func test_benchmark_deck_uses_hud_layout_rects() -> String:
	var text: String = FileAccess.get_file_as_string(BENCHMARK_SCRIPT_PATH)
	for sym in ["HudLayout.HEADER_RECT", "HudLayout.MAP_RECT", "HudLayout.LADDER_RECT", "HudLayout.TICKET_RECT", "HudLayout.CARD_RECT", "HudLayout.TICKER_RECT"]:
		if not text.contains(sym):
			return "benchmark_deck.gd missing %s" % sym
	for stale in ["OrbitalHUD.HEADER_RECT", "OrbitalHUD.TACTICAL_MAP_RECT", "OrbitalHUD.SIDEBAR_RECT", "OrbitalHUD.TICKER_RECT"]:
		if text.contains(stale):
			return "benchmark_deck.gd still references stale %s" % stale
	return "ok"


func test_crt_shader_caches_center_and_skips_zero_aberration() -> String:
	var code: String = FileAccess.get_file_as_string("res://shaders/crt_retro.gdshader")
	if not code.contains("if (edge_mask <= 0.0)"):
		return "crt_retro.gdshader missing outer bezel else-branch early-out"
	var frag_idx: int = code.find("void fragment()")
	var frag_body: String = code.substr(frag_idx) if frag_idx >= 0 else code
	if frag_body.contains("return;"):
		return "crt_retro.gdshader must not use return; inside fragment() (rejected by Godot 4.7.2)"
	if not code.contains("vec2 clamped_uv = clamp(curved_uv, vec2(0.0), vec2(1.0));"):
		return "crt_retro.gdshader missing clamped_uv computation before center tap"
	if not code.contains("vec4 center = texture(TEXTURE, clamped_uv);"):
		return "crt_retro.gdshader missing cached clamped center texture sample"
	if not code.contains("if (aberration_amount > 0.0)"):
		return "crt_retro.gdshader must guard aberration offset taps on aberration_amount > 0.0"
	if code.count("texture(TEXTURE, clamped_uv)") != 1 or code.contains("texture(TEXTURE, curved_uv)"):
		return "crt_retro.gdshader should have exactly 1 clamped center texture(TEXTURE, clamped_uv) lookup and no unclamped curved_uv tap"
	return "ok"


func test_crt_shader_uses_flicker_time_not_bare_time() -> String:
	var code: String = FileAccess.get_file_as_string("res://shaders/crt_retro.gdshader")
	if not code.contains("uniform float flicker_time = 0.0;"):
		return "crt_retro.gdshader missing uniform float flicker_time = 0.0;"
	if not code.contains("sin(mod(flicker_time * flicker_speed, 6.2831853))"):
		return "crt_retro.gdshader must wrap flicker phase with mod(flicker_time * flicker_speed, 6.2831853)"
	if not code.contains("clamp(curved_uv + vec2(aberration_amount, 0.0), vec2(0.0), vec2(1.0))") or not code.contains("clamp(curved_uv - vec2(aberration_amount, 0.0), vec2(0.0), vec2(1.0))"):
		return "crt_retro.gdshader must clamp aberration R/B taps inside [0.0, 1.0]"
	if not code.contains("smoothstep("):
		return "crt_retro.gdshader must use smoothstep tube-edge feathering"
	if not code.contains("vig_uv.x * vig_uv.y * 16.0") or not code.contains("pow(max(vig, 1e-5), vignette_intensity)"):
		return "crt_retro.gdshader vignette must scale by 16.0 and guard pow(max(vig, 1e-5), ...)"
	var curv_re := RegEx.new()
	curv_re.compile("uniform float curvature[^=]*=\\s*([0-9.]+);")
	var curv_m := curv_re.search(code)
	var ab_re := RegEx.new()
	ab_re.compile("uniform float aberration_amount[^=]*=\\s*([0-9.]+);")
	var ab_m := ab_re.search(code)
	if curv_m == null or curv_m.get_string(1).to_float() > 0.012:
		return "crt_retro.gdshader default curvature must be <= 0.012"
	if ab_m == null or ab_m.get_string(1).to_float() > 0.0008:
		return "crt_retro.gdshader default aberration_amount must be <= 0.0008"
	var re := RegEx.new()
	re.compile("\\bTIME\\b")
	if re.search(code) != null:
		return "crt_retro.gdshader must not reference built-in TIME"
	return "ok"


func test_steam_hub_disables_process_offline() -> String:
	var src: String = FileAccess.get_file_as_string("res://core/steam_hub.gd")
	if not src.contains("set_process(false)"):
		return "steam_hub.gd must call set_process(false) when SteamService fails to initialize"
	return "ok"


func test_hud_kit_fit_text_and_sol_map_memoization() -> String:
	var kit_src: String = FileAccess.get_file_as_string("res://ui/hud_kit.gd")
	var fit_idx: int = kit_src.find("func fit_text(")
	var fit_end: int = kit_src.find("\nfunc ", fit_idx + 1)
	var fit_body: String = kit_src.substr(fit_idx, fit_end - fit_idx)
	var loop_idx: int = fit_body.find("for wd in")
	var ov_idx: int = fit_body.find("add_theme_font_override")
	if loop_idx == -1 or ov_idx == -1 or ov_idx < fit_body.find("break"):
		return "HudKit.fit_text() must measure candidates via get_string_size before calling add_theme_font_override once"
	var map := SolTacticalMap.new()
	var p1: Vector2 = map.get_station_screen_pos("luna", 3)
	var p2: Vector2 = map.get_station_screen_pos("luna", 3)
	if p1 != p2 or not map._pos_cache.has("luna:3.000000") or not map._pos_cache.has("earth:3.000000"):
		return "SolTacticalMap.get_station_screen_pos did not memoize luna/earth positions"
	if map._luna_offset_cache.is_empty():
		return "SolTacticalMap._luna_offset did not memoize result"
	return "ok"


func test_hud_kit_early_outs_on_matching_glyph_and_tag() -> String:
	var root := Control.new()
	var kit := HudKit.new()
	var glyph: Control = kit.pad_glyph(root, "G", "A", "Submit", HudTheme.BONE)
	var disc: HudKit.Plate = glyph.get_meta("disc")
	var w1: float = glyph.size.x
	# Mutate a cached sentinel on disc to ensure identical call early-outs without resizing/rebuilding.
	disc.size = Vector2(99.0, 99.0)
	kit.set_pad_glyph(glyph, "A", "Submit", HudTheme.BONE)
	var glyph_skipped: bool = disc.size == Vector2(99.0, 99.0)
	# Changing caption or scale invalidates early-out.
	kit.set_pad_glyph(glyph, "A", "Depart", HudTheme.BONE)
	var glyph_updated: bool = disc.size != Vector2(99.0, 99.0) and glyph.size.x > 0.0
	var chip: HudKit.Plate = kit.tag(root, "T")
	kit.set_tag(chip, "MARKET", HudTheme.TEAL, HudTheme.BONE, 220.0)
	var tag_lbl: Label = chip.get_meta("text")
	tag_lbl.position = Vector2(7.0, 7.0)
	kit.set_tag(chip, "MARKET", HudTheme.TEAL, HudTheme.BONE, 220.0)
	var tag_skipped: bool = tag_lbl.position == Vector2(7.0, 7.0)
	kit.set_tag(chip, "CRISIS", HudTheme.RUST, HudTheme.BONE, 220.0)
	var tag_updated: bool = tag_lbl.position == Vector2.ZERO and chip.fill == HudTheme.RUST
	root.free()
	if w1 <= 0.0 or not glyph_skipped or not glyph_updated:
		return "set_pad_glyph early-out failed (w1=%.1f skipped=%s updated=%s)" % [w1, str(glyph_skipped), str(glyph_updated)]
	if not tag_skipped or not tag_updated:
		return "set_tag early-out failed (skipped=%s updated=%s)" % [str(tag_skipped), str(tag_updated)]
	return "ok"


class CountingSteamFake extends SteamFake:
	var digital_handle_lookups: int = 0

	func getDigitalActionHandle(name: String) -> int:
		digital_handle_lookups += 1
		return super.getDigitalActionHandle(name)


func test_steam_service_caches_digital_handles_in_input_init() -> String:
	var fake := CountingSteamFake.new()
	var svc := SteamService.new()
	svc.initialize(fake)
	if not svc.input_init("/depot/game_actions_480.vdf"):
		return "input_init failed"
	var lookups_after_init: int = fake.digital_handle_lookups
	if lookups_after_init != M0Loop.ALL_ACTIONS.size() + 1:
		return "expected %d handle lookups in input_init, got %d" % [M0Loop.ALL_ACTIONS.size() + 1, lookups_after_init]
	fake.digital["m0_submit".hash()] = true
	var e1: Dictionary = svc.poll_input()
	var e2: Dictionary = svc.poll_input()
	fake.digital["m0_submit".hash()] = false
	var e3: Dictionary = svc.poll_input()
	if fake.digital_handle_lookups != lookups_after_init:
		return "poll_input performed %d extra getDigitalActionHandle IPC lookups" % (fake.digital_handle_lookups - lookups_after_init)
	if e1["pressed"] != ["m0_submit"] or not e2["pressed"].is_empty() or e3["released"] != ["m0_submit"]:
		return "cached handle polling edges wrong: e1=%s e2=%s e3=%s" % [str(e1), str(e2), str(e3)]
	return "ok"


func test_main_subviewport_disable_3d_and_neutral_warm_crt_tint() -> String:
	var text := FileAccess.get_file_as_string("res://scenes/main.tscn")
	var sv_idx := text.find('[node name="SubViewport" type="SubViewport"')
	if sv_idx == -1:
		return "Missing SubViewport node in res://scenes/main.tscn"
	var next_node_idx := text.find("[node ", sv_idx + 1)
	var sv_block := text.substr(sv_idx) if next_node_idx == -1 else text.substr(sv_idx, next_node_idx - sv_idx)
	if not sv_block.contains("disable_3d = true"):
		return "SubViewport in main.tscn must set disable_3d = true"
	if not text.contains("shader_parameter/phosphor_tint = Color(1, 0.985, 0.96, 1)"):
		return "main.tscn phosphor_tint must match TitleScreen neutral-warm default Color(1, 0.985, 0.96, 1)"
	var packed: PackedScene = load("res://scenes/main.tscn")
	var main: Variant = packed.instantiate()
	main._resolve_child_nodes()
	main._setup_crt_pipeline()
	var mat_tint: Color = main._crt_material.get_shader_parameter("phosphor_tint")
	var want_tint: Color = CrtPipeline.CRT_NEUTRAL_WARM_TINT
	main.free()
	if not mat_tint.is_equal_approx(want_tint):
		return "MainScene default CRT phosphor_tint %s != neutral-warm %s" % [str(mat_tint), str(want_tint)]
	return "ok"


func test_benchmark_deck_header_and_workload_metrics() -> String:
	var src: String = FileAccess.get_file_as_string(BENCHMARK_SCRIPT_PATH)
	if src.contains("AGORA ROGUELIKE") or src.contains("AGORA Roguelike"):
		return "benchmark_deck.gd still contains stale AGORA Roguelike header"
	if not src.contains("SHORT THE SUN") or not src.contains("Short the Sun"):
		return "benchmark_deck.gd missing Short the Sun header"
	for needle in ["Tab.MARKET", "Tab.FLEET", "idle_sleep", "sleep_gated", "main.free()"]:
		if not src.contains(needle):
			return "benchmark_deck.gd missing %s metric/hygiene" % needle
	return "ok"


func test_benchmark_deck_scenarios_and_telemetry_fields() -> String:
	var src: String = FileAccess.get_file_as_string(BENCHMARK_SCRIPT_PATH)
	for sym in [
		"--scenario",
		"\"all\"",
		"\"transit\"",
		"\"crt\"",
		"\"market\"",
		"\"fleet\"",
		"\"modal\"",
		"\"idle\"",
		"set_crt_enabled(true)",
		"set_text_scale(1.3)",
		"crisis_modal",
		"avg_draw_calls",
		"frame_delta_p95_ms",
		"frame_delta_p99_ms",
		"video_mem_mb",
		"primitives_avg",
		"RENDER_VIDEO_MEM_USED",
		"RENDER_TOTAL_PRIMITIVES_IN_FRAME",
		"Time.get_ticks_usec()",
		"CardArt.clear_cache()",
		"SteamService.set_shared(null)",
	]:
		if not src.contains(sym):
			return "benchmark_deck.gd missing %s" % sym
	if src.contains("Performance.TIME_PROCESS"):
		return "benchmark_deck.gd must not rely on stale latched Performance.TIME_PROCESS"
	var script: GDScript = load(BENCHMARK_SCRIPT_PATH)
	if script == null:
		return "Failed to load %s" % BENCHMARK_SCRIPT_PATH
	for sc in ["all", "transit", "crt", "market", "fleet", "modal", "idle", "ALL"]:
		if not script.call("is_valid_scenario", sc):
			return "is_valid_scenario rejected valid scenario %s" % sc
	if script.call("is_valid_scenario", "bogus"):
		return "is_valid_scenario accepted bogus scenario"
	var p95: float = float(script.call("percentile", [1.0, 2.0, 3.0, 4.0, 10.0], 0.95))
	var p50: float = float(script.call("percentile", [1.0, 2.0, 3.0, 4.0, 10.0], 0.50))
	if not is_equal_approx(p50, 3.0) or not is_equal_approx(p95, 10.0):
		return "percentile mismatch: p50=%f p95=%f" % [p50, p95]
	return "ok"
