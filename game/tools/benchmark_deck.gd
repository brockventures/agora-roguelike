extends SceneTree
## Steam Deck Physical Hardware Benchmark & Profiler (#38, #270).
## Validates:
##  1. Solid 60 FPS locked frame rate with 0 frame drops across multi-phase workloads.
##  2. Power draw < 9W (yielding >= 4.5 hours of battery life on OLED/LCD).
##  3. Native 1280x800 resolution with proper 16:10 scaling and no black bars.
##
## Usage:
##   godot --path game -s res://tools/benchmark_deck.gd [--headless] -- [options]
##   ./run_demo.sh --deck --benchmark [-- <options>]
##
## Options:
##   --frames <int>        Sample frames (default 600, ~10s at 60 FPS)
##   --warmup <int>        Warmup frames before sampling (default 30)
##   --scenario <name>     all|transit|crt|market|fleet|modal|idle (default: all)
##   --out <path>          Write structured JSON telemetry to <path>
##   --verbose             Print detailed per-frame metrics
##   --help                Show usage information

const DEFAULT_FRAMES: int = 600
const DEFAULT_WARMUP: int = 30
const DEFAULT_SCENARIO: String = "all"
const VALID_SCENARIOS: Array[String] = ["all", "transit", "crt", "market", "fleet", "modal", "idle"]
const PHASE_SETTLE_FRAMES: int = 2
const FRAME_BUDGET_MS: float = 16.6667
const FRAME_DROP_THRESHOLD_MS: float = 18.0

## Steam Deck power criteria. Power is measured from sysfs, never modeled.
const DECK_FALLBACK_BATTERY_WH: float = 40.0
const DECK_MAX_POWER_BUDGET_W: float = 9.0
const DECK_MIN_BATTERY_HOURS: float = 4.5
const BAT_DIR: String = "/sys/class/power_supply/BAT1"
const POWER_SAMPLE_EVERY: int = 30

var frames_to_sample: int = DEFAULT_FRAMES
var warmup_frames: int = DEFAULT_WARMUP
var scenario: String = DEFAULT_SCENARIO
var out_path: String = ""
var verbose: bool = false

var main: Node = null


static func is_valid_scenario(name: String) -> bool:
	return VALID_SCENARIOS.has(name.strip_edges().to_lower())


static func percentile(sorted_samples: Array, q: float) -> float:
	var n: int = sorted_samples.size()
	if n == 0:
		return 0.0
	var idx: int = clampi(int(floor(float(n) * clampf(q, 0.0, 1.0))), 0, n - 1)
	return float(sorted_samples[idx])


func _initialize() -> void:
	if not _parse_args():
		return
	var status: String = await _run_benchmark()
	_cleanup_benchmark()
	await process_frame
	# INCOMPLETE (power unmeasured) exits 0 on purpose; only FAIL exits 1.
	quit(1 if status == "FAIL" else 0)


func _cleanup_benchmark() -> void:
	if main != null:
		if main.audio_driver != null:
			main.audio_driver.release_players()
		if main.get_parent() == root:
			root.remove_child(main)
		main.free()
		main = null
	CardArt.clear_cache()
	SteamService.set_shared(null)


func _parse_args() -> bool:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var i: int = 0
	while i < args.size():
		var arg: String = args[i]
		match arg:
			"--frames":
				if i + 1 < args.size():
					frames_to_sample = maxi(30, int(args[i + 1]))
					i += 1
			"--warmup":
				if i + 1 < args.size():
					warmup_frames = maxi(0, int(args[i + 1]))
					i += 1
			"--scenario":
				if i + 1 < args.size():
					scenario = args[i + 1].strip_edges().to_lower()
					i += 1
			"--out":
				if i + 1 < args.size():
					out_path = args[i + 1]
					i += 1
			"--verbose":
				verbose = true
			"-h", "--help":
				_print_help()
				quit(0)
				return false
		i += 1
	return true


func _print_help() -> void:
	print("""Short the Sun — Steam Deck Physical Hardware Benchmark (#38)
Usage:
  godot --path game -s res://tools/benchmark_deck.gd [--headless] -- [options]
  ./run_demo.sh --deck --benchmark

Options:
  --frames <int>     Number of frames to sample during workload (default: 600)
  --warmup <int>     Warmup frames before sampling (default: 30)
  --scenario <name>  Workload: all|transit|crt|market|fleet|modal|idle (default: all)
  --out <path>       Save structured JSON benchmark results to disk
  --verbose          Print extra per-frame telemetry
  -h, --help         Show this help message
""")


func _ensure_active_transit(rc: RunController) -> void:
	if rc == null or main == null or main.hud == null or main.loop == null:
		return
	if rc.is_in_transit():
		return
	var dest: String = "ceres" if rc.docked_at != "ceres" else "mars"
	rc.cargo["FUEL"] = maxi(int(rc.cargo.get("FUEL", 0)), 40)
	rc.cr = maxi(rc.cr, 2000)
	main.hud.active_station = dest
	main.loop.depart_to_selected()
	if rc.sim_clock != null:
		rc.sim_clock.resume()


func _settle_frames(count: int = PHASE_SETTLE_FRAMES) -> void:
	for _s in range(maxi(0, count)):
		await process_frame


func _sample_phase(
	label: String,
	frame_count: int,
	on_frame: Callable = Callable(),
	apu_power_path: String = "",
	apu_power_samples: Array = [],
	battery_power_samples: Array = [],
	all_deltas_out: Array = [],
	all_dc_out: Array = [],
	all_prim_out: Array = []
) -> Dictionary:
	# Drop initial setup/toggle frames so latched startup work never pollutes samples.
	await _settle_frames(PHASE_SETTLE_FRAMES)

	var delta_ms_samples: Array = []
	var dc_samples: Array = []
	var prim_samples: Array = []
	var phase_drops: int = 0
	var sample_idx_offset: int = all_deltas_out.size()

	for f in range(frame_count):
		if on_frame.is_valid():
			on_frame.call(f)

		var t_start: int = Time.get_ticks_usec()
		await process_frame
		var delta_ms: float = float(Time.get_ticks_usec() - t_start) / 1000.0
		var dc: float = Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
		var prims: float = Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)

		delta_ms_samples.append(delta_ms)
		dc_samples.append(dc)
		prim_samples.append(prims)
		all_deltas_out.append(delta_ms)
		all_dc_out.append(dc)
		all_prim_out.append(prims)

		if (sample_idx_offset + f) % POWER_SAMPLE_EVERY == 0:
			_sample_power(apu_power_path, apu_power_samples, battery_power_samples)

		if delta_ms > FRAME_DROP_THRESHOLD_MS:
			phase_drops += 1
			if verbose:
				print("Frame drop in %s at frame %d: %.2f ms" % [label, f, delta_ms])

	var sorted_ms: Array = delta_ms_samples.duplicate()
	sorted_ms.sort()
	var n: int = sorted_ms.size()
	var sum_ms: float = 0.0
	for v in sorted_ms:
		sum_ms += float(v)
	var sum_dc: float = 0.0
	for v in dc_samples:
		sum_dc += float(v)
	var sum_prim: float = 0.0
	for v in prim_samples:
		sum_prim += float(v)
	var vram_mb: float = Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / (1024.0 * 1024.0)
	return {
		"phase": label,
		"frames": n,
		"avg_proc_ms": sum_ms / float(maxi(1, n)),
		"median_proc_ms": percentile(sorted_ms, 0.50),
		"p95_proc_ms": percentile(sorted_ms, 0.95),
		"p99_proc_ms": percentile(sorted_ms, 0.99),
		"max_proc_ms": float(sorted_ms[n - 1]) if n > 0 else 0.0,
		"avg_draw_calls": sum_dc / float(maxi(1, n)),
		"avg_primitives": sum_prim / float(maxi(1, n)),
		"video_mem_mb": vram_mb,
		"frame_drops": phase_drops,
	}


func _build_crisis_def(rc: RunController) -> Dictionary:
	if rc != null and rc.crisis_deck != null:
		var list_raw = rc.crisis_deck.data.get("crises", [])
		if list_raw is Array:
			for item in list_raw:
				if item is Dictionary and str((item as Dictionary).get("id", "")) == "localized_shortage":
					return (item as Dictionary).duplicate(true)
			if not list_raw.is_empty() and list_raw[0] is Dictionary:
				return (list_raw[0] as Dictionary).duplicate(true)
	return {
		"id": "localized_shortage",
		"kind": "shortage",
		"tier": "early",
		"name": "Localized Shortage",
		"headline": "SHORTAGE: {commodity} supply at {station} has dried up, book thin for {rounds_text}",
		"duration_rounds": [3, 5],
		"effects": {"depth_bps": 4000, "price_bps": 2500, "spread_bps": 15000},
	}


func _run_transit_phase(rc: RunController, count: int, apu_path: String, apu_samples: Array, bat_samples: Array, all_ms: Array, all_dc: Array, all_prim: Array) -> Dictionary:
	main.settings.set_text_scale(1.0)
	main.set_crt_enabled(false)
	main.loop.set_tab(M0Loop.Tab.MAP)
	if main.hud != null:
		main.hud.close_trading_overlay()
	_ensure_active_transit(rc)
	var transit_started: bool = rc != null and rc.is_in_transit()
	main._refresh_readouts(true)
	var on_frame := func(f: int) -> void:
		if rc != null and not rc.is_in_transit():
			_ensure_active_transit(rc)
		if f % 20 == 0 and main.hud != null:
			main.hud.post_headline(
				"Benchmark headline %d: convoy orbital transit Ceres corridor underway" % f,
				"MARKET",
				"INFO"
			)
	var metrics: Dictionary = await _sample_phase("transit", count, on_frame, apu_path, apu_samples, bat_samples, all_ms, all_dc, all_prim)
	metrics["transit_active"] = transit_started
	return metrics


func _run_crt_phase(rc: RunController, count: int, apu_path: String, apu_samples: Array, bat_samples: Array, all_ms: Array, all_dc: Array, all_prim: Array) -> Dictionary:
	main.settings.set_text_scale(1.0)
	main.loop.set_tab(M0Loop.Tab.MAP)
	if main.hud != null:
		main.hud.close_trading_overlay()
	main.set_crt_enabled(true)
	_ensure_active_transit(rc)
	main._refresh_readouts(true)
	var on_frame := func(f: int) -> void:
		if rc != null and not rc.is_in_transit():
			_ensure_active_transit(rc)
		if f % 20 == 0 and main.hud != null:
			main.hud.post_headline(
				"CRT phase headline %d: active shader scanline pass" % f,
				"MARKET",
				"INFO"
			)
	var metrics: Dictionary = await _sample_phase("crt", count, on_frame, apu_path, apu_samples, bat_samples, all_ms, all_dc, all_prim)
	main.set_crt_enabled(false)
	main._refresh_readouts(true)
	return metrics


func _run_market_phase(rc: RunController, count: int, apu_path: String, apu_samples: Array, bat_samples: Array, all_ms: Array, all_dc: Array, all_prim: Array) -> Dictionary:
	main.set_crt_enabled(false)
	if rc != null and rc.is_in_transit():
		main.loop.dock_at("mars")
	if rc != null:
		rc.cr = maxi(rc.cr, 20000)
		rc.sim_clock.resume()
	main.settings.set_text_scale(1.3)
	main.loop.set_tab(M0Loop.Tab.MARKET)
	if main.hud != null:
		main.hud.open_trading_overlay()
		main.hud.post_headline("Market benchmark fill check active", "MARKET", "CRISIS")
	main._refresh_readouts(true)
	# Trigger an actual order fill to populate ticket flash and toast pipeline.
	if main.loop != null:
		main.loop.dispatch_action(M0Loop.ACT_SUBMIT)
	main._refresh_readouts(true)
	var on_frame := func(f: int) -> void:
		if f > 0 and f % 10 == 0 and main.hud != null:
			main.hud.post_headline("Market tape update %d" % f, "MARKET", "CRISIS")
	var metrics: Dictionary = await _sample_phase("tab_market", count, on_frame, apu_path, apu_samples, bat_samples, all_ms, all_dc, all_prim)
	if main.hud != null:
		main.hud.close_trading_overlay()
	main.settings.set_text_scale(1.0)
	main._refresh_readouts(true)
	return metrics


func _run_fleet_phase(rc: RunController, count: int, apu_path: String, apu_samples: Array, bat_samples: Array, all_ms: Array, all_dc: Array, all_prim: Array) -> Dictionary:
	main.set_crt_enabled(false)
	main.settings.set_text_scale(1.0)
	if main.hud != null:
		main.hud.close_trading_overlay()
	if rc != null and rc.is_in_transit():
		main.loop.dock_at("mars")
	if rc != null:
		rc.cr = maxi(rc.cr, 40000)
		if rc.ships.size() < 2:
			rc.buy_wingman("armed_escort")
		if rc.ships.size() < 3:
			rc.buy_wingman("auto_shuttle")
		if not rc.ships.is_empty() and rc.ships[0] is Dictionary:
			(rc.ships[0] as Dictionary)["hull_pct"] = 82
	main.loop.set_tab(M0Loop.Tab.FLEET)
	main.loop.fleet_section = M0Loop.FleetSection.DRYDOCK
	main._refresh_readouts(true)
	var mid: int = maxi(1, count / 2)
	var on_frame := func(f: int) -> void:
		if f == mid and main.loop != null:
			main.loop.fleet_section = M0Loop.FleetSection.CREDIT_DESK
			main._refresh_readouts(true)
	var metrics: Dictionary = await _sample_phase("tab_fleet", count, on_frame, apu_path, apu_samples, bat_samples, all_ms, all_dc, all_prim)
	metrics["hulls"] = rc.ships.size() if rc != null else 0
	return metrics


func _run_modal_phase(rc: RunController, count: int, apu_path: String, apu_samples: Array, bat_samples: Array, all_ms: Array, all_dc: Array, all_prim: Array) -> Dictionary:
	main.set_crt_enabled(false)
	main.settings.set_text_scale(1.0)
	if main.hud != null:
		main.hud.close_trading_overlay()
	if rc != null and rc.is_in_transit():
		main.loop.dock_at("mars")
	main.loop.set_tab(M0Loop.Tab.MAP)
	if rc != null and rc.crisis_deck != null:
		var def: Dictionary = _build_crisis_def(rc)
		rc.crisis_deck.inject(def, rc.get_current_round(), rc.docked_at, "ares", CrisisDeck.ORIGIN_RANDOM)
	main._refresh_readouts(true)
	var metrics: Dictionary = await _sample_phase("crisis_modal", count, Callable(), apu_path, apu_samples, bat_samples, all_ms, all_dc, all_prim)
	metrics["modal_visible"] = main.resolution_modal != null and main.resolution_modal.visible
	metrics["overlay_state"] = main.loop.overlay_state if main.loop != null else ""
	if main.loop != null and main.loop.overlay_state == M0Loop.OVERLAY_CRISIS:
		main.loop.acknowledge_crisis()
	main._refresh_readouts(true)
	return metrics


func _run_idle_phase(rc: RunController, count: int, apu_path: String, apu_samples: Array, bat_samples: Array, all_ms: Array, all_dc: Array, all_prim: Array) -> Dictionary:
	main.set_crt_enabled(false)
	main.settings.set_text_scale(1.0)
	if main.hud != null:
		main.hud.close_trading_overlay()
	main.loop.set_tab(M0Loop.Tab.MAP)
	if rc != null and rc.sim_clock != null:
		rc.sim_clock.set_paused(true)
	main._refresh_readouts(true)
	await _settle_frames(PHASE_SETTLE_FRAMES)
	var ui_t_before: float = main.ui_time
	var metrics: Dictionary = await _sample_phase("idle_sleep", count, Callable(), apu_path, apu_samples, bat_samples, all_ms, all_dc, all_prim)
	var idle_ui_time_delta: float = main.ui_time - ui_t_before
	metrics["ui_time_delta"] = idle_ui_time_delta
	metrics["sleep_gated"] = is_equal_approx(idle_ui_time_delta, 0.0)
	if rc != null and rc.sim_clock != null:
		rc.sim_clock.set_paused(false)
	main._refresh_readouts(true)
	return metrics


func _run_benchmark() -> String:
	print("============================================================")
	print(" SHORT THE SUN — STEAM DECK PHYSICAL HARDWARE BENCHMARK     ")
	print("============================================================")

	if not is_valid_scenario(scenario):
		printerr("FAIL: Unknown --scenario '%s'. Valid: %s" % [scenario, ", ".join(VALID_SCENARIOS)])
		return "FAIL"

	# --- 1. Resolution, Scaling, and Viewport Verification ---
	var res_ok: bool = _verify_resolution_and_scaling()
	if not res_ok:
		printerr("FAIL: Viewport resolution, 16:10 scaling, or layout verification failed.")
		return "FAIL"

	# --- 2. Instantiate Main Scene and Setup Workload ---
	Palette.set_current(Palette.DEFAULT)
	var packed: PackedScene = load("res://scenes/main.tscn")
	if packed == null:
		printerr("FAIL: Could not load res://scenes/main.tscn")
		return "FAIL"

	main = packed.instantiate()
	root.add_child(main)
	main.settings.reset_defaults()
	main.settings.set_text_scale(1.0)
	var rc: RunController = main.start_new_run(84)
	main.run_motion_from(0.0)

	# Warmup frames to let shaders compile and layouts settle
	for _w in range(warmup_frames):
		await process_frame

	# --- 3. Multi-Phase or Single-Scenario Workload Sampling ---
	var frame_deltas_ms: Array = []
	var draw_calls_samples: Array = []
	var primitives_samples: Array = []
	var apu_power_samples: Array = []
	var battery_power_samples: Array = []
	var apu_power_path: String = _amdgpu_power_path()
	var workloads: Dictionary = {}
	var phases_to_run: Array[String] = []

	if scenario == "all":
		if frames_to_sample >= 60:
			phases_to_run = ["transit", "crt", "market", "fleet", "modal", "idle"]
		else:
			phases_to_run = ["transit"]
	else:
		phases_to_run = [scenario]

	var per_phase: int = maxi(10, frames_to_sample / maxi(1, phases_to_run.size()))
	print("Sampling scenario '%s' (%d phases x %d frames)..." % [scenario, phases_to_run.size(), per_phase])

	for phase_name in phases_to_run:
		match phase_name:
			"transit":
				workloads["transit"] = await _run_transit_phase(rc, per_phase, apu_power_path, apu_power_samples, battery_power_samples, frame_deltas_ms, draw_calls_samples, primitives_samples)
			"crt":
				workloads["crt"] = await _run_crt_phase(rc, per_phase, apu_power_path, apu_power_samples, battery_power_samples, frame_deltas_ms, draw_calls_samples, primitives_samples)
			"market":
				workloads["tab_market"] = await _run_market_phase(rc, per_phase, apu_power_path, apu_power_samples, battery_power_samples, frame_deltas_ms, draw_calls_samples, primitives_samples)
			"fleet":
				workloads["tab_fleet"] = await _run_fleet_phase(rc, per_phase, apu_power_path, apu_power_samples, battery_power_samples, frame_deltas_ms, draw_calls_samples, primitives_samples)
			"modal":
				workloads["crisis_modal"] = await _run_modal_phase(rc, per_phase, apu_power_path, apu_power_samples, battery_power_samples, frame_deltas_ms, draw_calls_samples, primitives_samples)
			"idle":
				workloads["idle_sleep"] = await _run_idle_phase(rc, per_phase, apu_power_path, apu_power_samples, battery_power_samples, frame_deltas_ms, draw_calls_samples, primitives_samples)

	if workloads.has("transit") and not bool(workloads["transit"].get("transit_active", false)):
		printerr("FAIL: Transit corridor failed to initiate.")
		return "FAIL"

	# --- 4. Statistical Aggregation ---
	var sorted_deltas: Array = frame_deltas_ms.duplicate()
	sorted_deltas.sort()
	var sample_count: int = sorted_deltas.size()
	var sum_ms: float = 0.0
	var frame_drops: int = 0
	for t in sorted_deltas:
		var v: float = float(t)
		sum_ms += v
		if v > FRAME_DROP_THRESHOLD_MS:
			frame_drops += 1
	var avg_proc_ms: float = sum_ms / float(maxi(1, sample_count))
	var median_proc_ms: float = percentile(sorted_deltas, 0.50)
	var frame_delta_p95_ms: float = percentile(sorted_deltas, 0.95)
	var frame_delta_p99_ms: float = percentile(sorted_deltas, 0.99)
	var max_proc_ms: float = float(sorted_deltas[sample_count - 1]) if sample_count > 0 else 0.0

	var sum_dc: float = 0.0
	for dc_val in draw_calls_samples:
		sum_dc += float(dc_val)
	var avg_draw_calls: float = sum_dc / float(maxi(1, draw_calls_samples.size()))

	var sum_prim: float = 0.0
	for prim_val in primitives_samples:
		sum_prim += float(prim_val)
	var primitives_avg: float = sum_prim / float(maxi(1, primitives_samples.size()))

	var static_mem_mb: float = Performance.get_monitor(Performance.MEMORY_STATIC) / (1024.0 * 1024.0)
	var video_mem_mb: float = Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / (1024.0 * 1024.0)

	# --- 5. Power & Battery: measured from sysfs, never modeled ---
	var apu_power_w: float = _mean_or_unmeasured(apu_power_samples)
	var system_power_w: float = _mean_or_unmeasured(battery_power_samples)
	var battery_wh: float = _battery_capacity_wh()
	var battery_hours: float = -1.0
	if system_power_w > 0.0:
		battery_hours = battery_wh / system_power_w

	var power_status: String = "UNMEASURED"
	if system_power_w < 0.0:
		power_status = "UNMEASURED"
	elif system_power_w < DECK_MAX_POWER_BUDGET_W and battery_hours >= DECK_MIN_BATTERY_HOURS:
		power_status = "PASS"
	else:
		power_status = "FAIL"

	# Acceptance criteria checks
	var crit_fps: bool = (frame_drops == 0) and (avg_proc_ms < FRAME_BUDGET_MS)
	var crit_res: bool = res_ok

	var headless: bool = DisplayServer.get_name() == "headless"
	var fps_note: String = " (headless: engine work only, not display pacing)" if headless else ""

	var overall_status: String = "PASS"
	if not crit_fps or not crit_res or power_status == "FAIL":
		overall_status = "FAIL"
	elif power_status == "UNMEASURED":
		overall_status = "INCOMPLETE"

	# --- 6. Formatted Output ---
	print("------------------------------------------------------------")
	print("host: %s" % DisplayServer.get_name())
	print("Scenario:             %s" % scenario)
	print("Target Hardware:      Valve Steam Deck (Aerith LCD / Sephiroth OLED)")
	print("Native Resolution:    1280x800 (16:10 Display Aspect)")
	print("Scaling & Stretch:    canvas_items / keep (Zero Letterbox / Black Bars)")
	print("Target Frame Rate:    60 FPS Locked (16.67ms frame budget)")
	print("Workload:             Multi-phase (%s)" % ", ".join(phases_to_run))
	print("------------------------------------------------------------")
	print("Frame results%s:" % fps_note)
	print("Frames Sampled:       %d frames" % sample_count)
	print("Average Frame Time:   %.2f ms / frame (%.1f%% of 16.67ms budget)" % [avg_proc_ms, (avg_proc_ms / FRAME_BUDGET_MS) * 100.0])
	print("Median Frame Time:    %.2f ms" % median_proc_ms)
	print("P95 Frame Time:       %.2f ms" % frame_delta_p95_ms)
	print("P99 Frame Time:       %.2f ms" % frame_delta_p99_ms)
	print("Max Frame Time:       %.2f ms" % max_proc_ms)
	print("Frame Drops (>18ms):  %d drops (%.2f%%)" % [frame_drops, (float(frame_drops) / float(maxi(1, sample_count))) * 100.0])
	print("Draw Calls (Avg):     %.1f calls / frame" % avg_draw_calls)
	print("Primitives (Avg):     %.1f prims / frame" % primitives_avg)
	print("Static Memory Footprint: %.2f MB" % static_mem_mb)
	print("Video Memory Used:    %.2f MB" % video_mem_mb)
	for key in workloads:
		var m: Dictionary = workloads[key]
		var extra: String = ""
		if key == "idle_sleep":
			extra = ", ui_dt=%.4f, gated=%s" % [float(m.get("ui_time_delta", 0.0)), str(m.get("sleep_gated", false))]
		elif key == "tab_fleet":
			extra = ", hulls=%d" % int(m.get("hulls", 0))
		elif key == "crisis_modal":
			extra = ", modal=%s" % str(m.get("modal_visible", false))
		print("Phase %-13s   %.2f ms (p95 %.2f ms, max %.2f ms, %.1f dc%s)" % [
			key + ":",
			float(m.get("avg_proc_ms", 0.0)),
			float(m.get("p95_proc_ms", 0.0)),
			float(m.get("max_proc_ms", 0.0)),
			float(m.get("avg_draw_calls", 0.0)),
			extra,
		])
	print("------------------------------------------------------------")
	print("Power & Battery (measured on the Deck, not modeled):")
	print("  APU Power (amdgpu):   %s  (%d samples)" % [_fmt_w(apu_power_w), apu_power_samples.size()])
	print("  System Power (BAT1):  %s  (%d samples)" % [_fmt_w(system_power_w), battery_power_samples.size()])
	print("  Battery Capacity:     %.2f Wh" % battery_wh)
	var hours_text: String = ("%.2f hours" % battery_hours) if battery_hours >= 0.0 else "unmeasured"
	print("  Battery Life:         %s  (Target: >=4.5h)" % hours_text)
	print("  Power status:         %s" % power_status)
	if power_status == "UNMEASURED":
		print("  Reason: not on battery or no BAT1; run undocked on the Deck")
	print("------------------------------------------------------------")
	print("ACCEPTANCE CRITERIA STATUS:")
	print("  [%s] 60 FPS locked frame rate with 0 frame drops during transit/news%s" % ["PASS" if crit_fps else "FAIL", fps_note])
	print("  [%s] Power draw < 9W (>= 4.5h battery life on OLED/LCD)" % power_status)
	print("  [%s] Native 1280x800 resolution with 16:10 scaling and no black bars" % ("PASS" if crit_res else "FAIL"))
	print("============================================================")
	print("OVERALL RESULT: %s" % overall_status)
	if overall_status == "INCOMPLETE":
		print("Power was not measured, so this run cannot PASS. Undock, unplug, and re-run on the Deck.")

	# --- 7. Save JSON Telemetry if Requested ---
	if out_path != "":
		var telemetry: Dictionary = {
			"benchmark": "steam_deck_physical_hardware",
			"issue": 38,
			"timestamp": Time.get_datetime_string_from_system(true),
			"host": DisplayServer.get_name(),
			"scenario": scenario,
			"avg_draw_calls": avg_draw_calls,
			"frame_delta_p95_ms": frame_delta_p95_ms,
			"frame_delta_p99_ms": frame_delta_p99_ms,
			"video_mem_mb": video_mem_mb,
			"primitives_avg": primitives_avg,
			"resolution": {
				"width": 1280,
				"height": 800,
				"aspect_ratio": "16:10",
				"stretch_mode": "canvas_items",
				"stretch_aspect": "keep",
				"letterboxing": false,
				"passed": crit_res
			},
			"framerate": {
				"target_fps": 60,
				"budget_ms": FRAME_BUDGET_MS,
				"frames_sampled": sample_count,
				"avg_proc_time_ms": avg_proc_ms,
				"median_proc_time_ms": median_proc_ms,
				"p95_proc_time_ms": frame_delta_p95_ms,
				"p99_proc_time_ms": frame_delta_p99_ms,
				"frame_delta_p95_ms": frame_delta_p95_ms,
				"frame_delta_p99_ms": frame_delta_p99_ms,
				"max_proc_time_ms": max_proc_ms,
				"avg_draw_calls": avg_draw_calls,
				"primitives_avg": primitives_avg,
				"video_mem_mb": video_mem_mb,
				"frame_drops": frame_drops,
				"headless": headless,
				"passed": crit_fps
			},
			"workloads": workloads,
			"power_profiling": {
				"apu_power_w": apu_power_w,
				"system_power_w": system_power_w,
				"battery_wh": battery_wh,
				"battery_hours": battery_hours,
				"samples": {"apu": apu_power_samples.size(), "battery": battery_power_samples.size()},
				"status": power_status
			},
			"overall_status": overall_status,
			"overall_passed": overall_status == "PASS"
		}
		var f := FileAccess.open(out_path, FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify(telemetry, "\t"))
			f.close()
			print("Structured telemetry saved to: %s" % out_path)
		else:
			printerr("Warning: Could not open %s for writing." % out_path)

	return overall_status


func _verify_resolution_and_scaling() -> bool:
	var width = ProjectSettings.get_setting("display/window/size/viewport_width")
	var height = ProjectSettings.get_setting("display/window/size/viewport_height")
	var stretch_mode = ProjectSettings.get_setting("display/window/stretch/mode")
	var stretch_aspect = ProjectSettings.get_setting("display/window/stretch/aspect")
	var max_fps: int = int(ProjectSettings.get_setting("application/run/max_fps", 0))
	var vsync_mode: int = int(ProjectSettings.get_setting("display/window/vsync/vsync_mode", 0))

	if width != 1280:
		printerr("display/window/size/viewport_width != 1280 (got %s)" % str(width))
		return false
	if height != 800:
		printerr("display/window/size/viewport_height != 800 (got %s)" % str(height))
		return false
	if stretch_mode != "canvas_items":
		printerr("display/window/stretch/mode != 'canvas_items' (got %s)" % str(stretch_mode))
		return false
	if stretch_aspect != "keep":
		printerr("display/window/stretch/aspect != 'keep' (got %s)" % str(stretch_aspect))
		return false
	if not ((max_fps == 0 and vsync_mode == 1) or max_fps == 60):
		printerr("application/run/max_fps should be 60 or 0 with vsync_mode=1 (got max_fps=%d, vsync_mode=%d)" % [max_fps, vsync_mode])
		return false

	# Verify aspect ratio is 16:10 (1.6)
	var aspect_ratio: float = float(width) / float(height)
	if absf(aspect_ratio - 1.6) > 0.001:
		printerr("Aspect ratio is not 16:10 (got %f)" % aspect_ratio)
		return false

	# Verify HUD v3 HudLayout command-deck panels tile the 1280x800 viewport cleanly
	var viewport_rect := Rect2(Vector2.ZERO, HudLayout.VIEWPORT)
	var header_rect: Rect2 = HudLayout.HEADER_RECT
	var map_rect: Rect2 = HudLayout.MAP_RECT
	var ladder_rect: Rect2 = HudLayout.LADDER_RECT
	var ticket_rect: Rect2 = HudLayout.TICKET_RECT
	var card_rect: Rect2 = HudLayout.CARD_RECT
	var ticker_rect: Rect2 = HudLayout.TICKER_RECT

	if HudLayout.VIEWPORT != Vector2(1280.0, 800.0):
		printerr("HudLayout.VIEWPORT mismatch: %s" % str(HudLayout.VIEWPORT))
		return false
	if header_rect != Rect2(0.0, 0.0, 1280.0, 64.0):
		printerr("HudLayout.HEADER_RECT geometry mismatch: %s" % str(header_rect))
		return false
	if map_rect != Rect2(0.0, 64.0, 1280.0, 456.0):
		printerr("HudLayout.MAP_RECT geometry mismatch: %s" % str(map_rect))
		return false
	if ladder_rect != Rect2(8.0, 528.0, 440.0, 264.0):
		printerr("HudLayout.LADDER_RECT geometry mismatch: %s" % str(ladder_rect))
		return false
	if ticket_rect != Rect2(456.0, 528.0, 400.0, 264.0):
		printerr("HudLayout.TICKET_RECT geometry mismatch: %s" % str(ticket_rect))
		return false
	if card_rect != Rect2(864.0, 528.0, 408.0, 264.0):
		printerr("HudLayout.CARD_RECT geometry mismatch: %s" % str(card_rect))
		return false
	if ticker_rect != Rect2(4.0, 460.0, 1272.0, 56.0):
		printerr("HudLayout.TICKER_RECT geometry mismatch: %s" % str(ticker_rect))
		return false
	for r in [header_rect, map_rect, ladder_rect, ticket_rect, card_rect, ticker_rect]:
		if not viewport_rect.encloses(r):
			printerr("HudLayout rect %s extends outside 1280x800 viewport" % str(r))
			return false
	var deck_h: float = header_rect.size.y + map_rect.size.y + 8.0 + ladder_rect.size.y + 8.0
	if deck_h != 800.0:
		printerr("Total command-deck height != 800.0 (got %f)" % deck_h)
		return false
	var deck_w: float = 8.0 + ladder_rect.size.x + 8.0 + ticket_rect.size.x + 8.0 + card_rect.size.x + 8.0
	if deck_w != 1280.0:
		printerr("Total command-deck width != 1280.0 (got %f)" % deck_w)
		return false

	return true


## Battery and APU power readings from sysfs. Every value here is microunits
## (uW, uA, uV, uAh, uWh-free); _read_sysfs_uw converts to base units.
## Returns -1.0 when the file is missing or unreadable.
func _read_sysfs_uw(path: String) -> float:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return -1.0
	var line: String = f.get_line().strip_edges()
	f.close()
	if line.is_valid_int():
		return float(line.to_int()) / 1e6
	return -1.0


## Path to amdgpu's power1_average (APU package power, microwatts), or "" if absent.
func _amdgpu_power_path() -> String:
	for i in range(16):
		var name_path: String = "/sys/class/hwmon/hwmon%d/name" % i
		var f := FileAccess.open(name_path, FileAccess.READ)
		if f == null:
			continue
		var hwmon_name: String = f.get_line().strip_edges()
		f.close()
		if hwmon_name == "amdgpu":
			return "/sys/class/hwmon/hwmon%d/power1_average" % i
	return ""


func _battery_discharging() -> bool:
	var f := FileAccess.open(BAT_DIR + "/status", FileAccess.READ)
	if f == null:
		return false
	var status: String = f.get_line().strip_edges()
	f.close()
	return status == "Discharging"


## One power sample: APU watts always when readable; battery watts only while discharging.
func _sample_power(apu_path: String, apu_samples: Array, battery_samples: Array) -> void:
	if apu_path != "":
		var apu_w: float = _read_sysfs_uw(apu_path)
		if apu_w >= 0.0:
			apu_samples.append(apu_w)
	if _battery_discharging():
		var current_a: float = _read_sysfs_uw(BAT_DIR + "/current_now")
		var voltage_v: float = _read_sysfs_uw(BAT_DIR + "/voltage_now")
		if current_a != -1.0 and voltage_v != -1.0:
			battery_samples.append(absf(current_a) * voltage_v)


func _mean_or_unmeasured(samples: Array) -> float:
	if samples.is_empty():
		return -1.0
	var total: float = 0.0
	for s in samples:
		total += float(s)
	return total / float(samples.size())


## Pack capacity in Wh from charge_full (uAh) x voltage_min_design (uV); fallback 40 Wh.
func _battery_capacity_wh() -> float:
	var charge_ah: float = _read_sysfs_uw(BAT_DIR + "/charge_full")
	var design_v: float = _read_sysfs_uw(BAT_DIR + "/voltage_min_design")
	if charge_ah > 0.0 and design_v > 0.0:
		return charge_ah * design_v
	return DECK_FALLBACK_BATTERY_WH


func _fmt_w(watts: float) -> String:
	if watts < 0.0:
		return "unmeasured"
	return "%.2f W" % watts
