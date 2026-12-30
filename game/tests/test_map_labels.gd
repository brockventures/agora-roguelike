extends RefCounted
## Epic 6 (#124): the map's labels as the map prints them. No two label boxes (station
## names, SOL, the YOU tag, rival fleet tags, the route card) may intersect, none may sit
## on a station or Sun disc, and all stay in the map panel above the ticker; for both
## test seeds, across a sweep of rounds, docked and under way. The layout is deterministic.

const SEEDS: Array = [84, 7]
const ROUNDS: int = 48


## Text scale and locale pairs the sweeps run at: the shipped default, and the worst case
## (130% in the pseudo-locale, whose names run 30% longer).
const MODES: Array = [[1.0, "en"], [1.15, "pseudo"], [1.3, "pseudo"]]


func _scene(p_seed: int, mode: Array = [1.0, "en"]) -> Node:
	Loc.set_locale(str(mode[1]))
	var scene = load("res://scenes/main.tscn").instantiate()
	var rc := RunController.new(null, p_seed)
	rc.world = Barons.for_new_run()
	scene.initialize_systems(rc)
	scene._resolve_child_nodes()
	scene._build_readouts()
	scene.settings.set_text_scale(float(mode[0]))
	scene.apply_text_scale()
	scene.controller.cr = 100000
	scene._refresh_readouts()
	return scene


## Findings for one layout: [] when every box is clear.
func _problems(scene: Node, layout: Dictionary, tag: String) -> Array:
	var out: Array = []
	var boxes: Dictionary = layout["boxes"]
	var keys: Array = boxes.keys()
	keys.sort()
	var bounds: Rect2 = scene._map_label_bounds()
	var sun: Vector2 = scene._map_center()
	for a in keys:
		var box: Rect2 = boxes[a]
		if not bounds.encloses(box):
			out.append("%s: label %s leaves the map: %s" % [tag, a, str(box)])
		if SolTacticalMap.circle_hits_rect(sun, SolTacticalMap.SOL_NODE_RADIUS_PX, box):
			out.append("%s: label %s covers the Sun" % [tag, a])
		for st in layout["discs"]:
			if SolTacticalMap.circle_hits_rect(Vector2(layout["discs"][st]), SolTacticalMap.STATION_NODE_RADIUS_PX, box):
				out.append("%s: label %s covers the %s disc" % [tag, a, st])
		for b in keys:
			if str(a) < str(b) and (boxes[a] as Rect2).intersects(boxes[b]):
				out.append("%s: labels %s and %s intersect: %s vs %s" % [tag, a, b, str(boxes[a]), str(boxes[b])])
	return out


func test_no_two_map_labels_intersect_docked_across_rounds_both_seeds() -> String:
	var found: Array = []
	for sd in SEEDS:
		for mode in MODES:
			var scene := _scene(sd, mode)
			for dest in ["mars", "ceres", "luna", "earth"]:
				scene.hud.set_station(dest)
				scene._refresh_readouts()
				for r in ROUNDS:
					found.append_array(_problems(scene, scene.map_layout(r), "seed %d x%s %s docked %s pick %s round %d" % [sd, str(mode[0]), mode[1], scene.controller.docked_at, dest, r]))
			scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	return "ok" if found.is_empty() else "%d overlaps: %s" % [found.size(), "\n  ".join(PackedStringArray(found.slice(0, 12)))]


func test_the_build_site_tag_keeps_the_map_labels_clear() -> String:
	# #32: the open Rescue Project phase's site carries a "SITE" tag (it falls back to the bare name).
	var found: Array = []
	var tagged: int = 0
	for sd in SEEDS:
		for mode in MODES:
			for phase in 4:
				var scene := _scene(sd, mode)
				scene.controller.rescue = RescueProject.open_new(1)
				scene.controller.rescue.phase = phase
				var site: String = str(scene.controller.rescue.current()["site"])
				for dest in ["mars", "ceres", "luna", "earth"]:
					scene.hud.set_station(dest)
					scene._refresh_readouts()
					for r in [0, 7, 23, 47]:
						var layout: Dictionary = scene.map_layout(r)
						var tag: String = "seed %d x%s %s site %s pick %s round %d" % [sd, str(mode[0]), mode[1], site, dest, r]
						found.append_array(_problems(scene, layout, tag))
						tagged += 1 if str(layout["texts"][site]).contains("· SITE") else 0
				scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	if tagged == 0:
		return "the build site was never tagged"
	return "ok" if found.is_empty() else "%d overlaps: %s" % [found.size(), "\n  ".join(PackedStringArray(found.slice(0, 12)))]


func test_the_fuel_row_with_the_hedge_and_a_fuel_refusal_keeps_the_card_clear() -> String:
	# #138 (the pseudo-locale at 130% is covered by the tests above, which now carry the FUEL row): the card gained a FUEL row (with the fuel_hedge caption) and a refusal adds a status line.
	var found: Array = []
	for sd in SEEDS:
		for mode in [[1.0, "en"], [1.3, "en"]]:
			var scene := _scene(sd, mode)
			scene.controller.apply_modifiers({"fuel_discount_bps": {"add": 1000, "mul_bps": 10000}})
			scene.controller.cr = 40
			for dest in ["ceres", "earth", "luna"]:
				scene.hud.set_station(dest)
				scene.loop.last_depart_check = {"fuel_units": 18, "fuel_buy": 18, "fuel_cr": 324, "fuel_fee": 0, "toll": 25}
				scene.loop.last_depart_reason = "INSUFFICIENT_FUEL"
				scene._refresh_readouts()
				for r in [0, 5, 11, 23]:
					var layout: Dictionary = scene.map_layout(r)
					var tag: String = "seed %d x%s %s fuel refusal pick %s round %d" % [sd, str(mode[0]), mode[1], dest, r]
					found.append_array(_problems(scene, layout, tag))
					if layout["boxes"].has("card") and (layout["boxes"]["card"] as Rect2).intersects(Rect2(scene.map_label.position, scene.map_label.size)):
						found.append("%s: the card covers the status text" % tag)
			scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	return "ok" if found.is_empty() else "%d overlaps: %s" % [found.size(), "\n  ".join(PackedStringArray(found.slice(0, 12)))]


func test_the_risk_card_with_the_perk_the_dark_run_and_a_window_keeps_the_card_clear() -> String:
	# #139: the card gained the risk line, the Black Market line and (an open window) the Aligned line.
	var found: Array = []
	for sd in SEEDS:
		for mode in [[1.0, "en"], [1.3, "en"]]:
			var scene := _scene(sd, mode)
			scene.controller.apply_modifiers({"piracy_odds_bps": {"add": 0, "mul_bps": 8000}})
			scene.controller.cargo = {"MACHINERY": 60, "ORE": 30}
			scene.hud.set_station("ceres")
			scene.hud.cycle_station(1)
			scene._refresh_readouts()
			for r in [0, 5, 11, 23]:
				var layout: Dictionary = scene.map_layout(r)
				var tag: String = "seed %d x%s %s dark run round %d" % [sd, str(mode[0]), mode[1], r]
				found.append_array(_problems(scene, layout, tag))
				if layout["boxes"].has("card") and (layout["boxes"]["card"] as Rect2).intersects(Rect2(scene.map_label.position, scene.map_label.size)):
					found.append("%s: the card covers the status text" % tag)
			scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	return "ok" if found.is_empty() else "%d overlaps: %s" % [found.size(), "\n  ".join(PackedStringArray(found.slice(0, 12)))]


func test_full_route_card_with_edge_escort_and_insurance_keeps_map_clear() -> String:
	# #266/#278: worst-case route card (fuel + hedge + risk + edge + market + escort + insure + aligned + belt)
	# across 1.0x/1.15x/1.3x pseudo modes, including seed 84 docked mars pick ceres round 30.
	var found: Array = []
	for sd in SEEDS:
		for mode in MODES:
			var scene := _scene(sd, mode)
			var rc: RunController = scene.controller
			rc.cr = 100000
			rc.cargo = {"MACHINERY": 60, "ORE": 30}
			rc.apply_modifiers({"fuel_discount_bps": {"add": 1000, "mul_bps": 10000}, "piracy_odds_bps": {"add": 0, "mul_bps": 8000}})
			scene.loop.dock_at("mars")
			scene.hud.set_station("ceres")
			scene.loop.escort_enabled = false
			scene.loop.insurance_enabled = false
			rc.sim_clock.total_ticks = 5 * rc.ticks_per_round
			scene._refresh_readouts()
			for r in ROUNDS:
				var layout: Dictionary = scene.map_layout(r)
				var tag: String = "seed %d x%s %s full card pick ceres round %d" % [sd, str(mode[0]), mode[1], r]
				found.append_array(_problems(scene, layout, tag))
			scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	return "ok" if found.is_empty() else "%d overlaps: %s" % [found.size(), "\n  ".join(PackedStringArray(found.slice(0, 12)))]


func test_no_two_map_labels_intersect_in_transit_across_rounds_both_seeds() -> String:
	var found: Array = []
	var tags: int = 0
	for sd in SEEDS:
		for mode in MODES:
			var scene := _scene(sd, mode)
			scene.loop.dock_at("mars")
			scene.controller.depart("ceres")
			scene._refresh_readouts()
			for r in ROUNDS:
				var layout: Dictionary = scene.map_layout(r)
				if layout["boxes"].has("you"):
					tags += 1
				found.append_array(_problems(scene, layout, "seed %d x%s %s in transit round %d" % [sd, str(mode[0]), mode[1], r]))
			scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	if tags == 0:
		return "the YOU tag was never placed, so it was never checked"
	return "ok" if found.is_empty() else "%d overlaps: %s" % [found.size(), "\n  ".join(PackedStringArray(found.slice(0, 12)))]


func test_no_two_map_labels_intersect_while_the_run_plays_both_seeds() -> String:
	# Live: the clock runs, rival fleets fly (their tags join the layout) and the bodies move.
	var found: Array = []
	var fleets_seen: int = 0
	for sd in SEEDS:
		var scene := _scene(sd)
		var rc: RunController = scene.controller
		rc.sim_clock.resume()
		var last: int = -1
		var guard: int = 0
		while rc.get_current_round() < 14 and guard < 200000:
			guard += 1
			if scene.loop.overlay_state == M0Loop.OVERLAY_CRISIS:
				scene.loop.acknowledge_crisis()
			elif scene.loop.overlay_state == M0Loop.OVERLAY_CONTRACT:
				scene.loop.decline_contract()
			elif scene.loop.overlay_state != M0Loop.OVERLAY_NONE:
				break
			scene.loop.advance(1.0 / 60.0 + 0.0001)
			if rc.get_current_round() != last:
				last = rc.get_current_round()
				var layout: Dictionary = scene.map_layout(last)
				for k in layout["boxes"]:
					if str(k).begins_with("fleet_"):
						fleets_seen += 1
				found.append_array(_problems(scene, layout, "seed %d live round %d" % [sd, last]))
		scene.free()
	if fleets_seen == 0:
		return "no rival fleet tag was ever placed, so none was checked"
	return "ok" if found.is_empty() else "%d overlaps: %s" % [found.size(), "\n  ".join(PackedStringArray(found.slice(0, 12)))]


func test_map_layout_is_deterministic() -> String:
	var scene := _scene(84)
	for r in [0, 1, 7, 23]:
		var a: Dictionary = scene.map_layout(r)
		var b: Dictionary = scene.map_layout(r)
		if var_to_str(a) != var_to_str(b):
			scene.free()
			return "round %d laid out differently twice" % r
	scene.free()
	return "ok"


func test_route_card_shows_the_pick_with_a_belt_toll_only_on_a_belt_lane() -> String:
	var scene := _scene(84)
	scene.loop.dock_at("mars")
	scene.hud.set_station("mars")
	scene._refresh_readouts()
	if scene._route_card["plate"].visible:
		scene.free()
		return "the card is up with no destination picked"
	scene.hud.set_station("ceres")
	scene._refresh_readouts()
	var card: Control = scene._route_card["plate"]
	var belt_on: bool = card.visible and (scene._route_card["belt"] as Control).visible
	var body: String = scene.panel_text(card)
	scene.hud.set_station("earth")
	scene._refresh_readouts()
	var belt_off: bool = (scene._route_card["belt"] as Control).visible
	scene.free()
	if not belt_on:
		return "no belt toll indicator on Mars to Ceres"
	for want in ["ARCADIA FOUNDRIES", "AGORA STATION", "BELT TOLL 25 CR", "rounds"]:
		if not body.contains(want):
			return "route card text %s lacks %s" % [var_to_str(body), want]
	if belt_off:
		return "belt toll indicator on Mars to Earth, which does not cross the belt"
	return "ok"


func test_ticker_chips_follow_the_ticker_line_tones() -> String:
	var scene := _scene(84)
	scene.hud.post_headline("Hazard line", "HAZARD", "INFO")
	scene.hud.post_headline("Debt line", "DEBT", "WARNING")
	scene._refresh_readouts()
	var top_fill: Color = (scene.ticker_chips[0] as HudKit.Plate).fill
	var next_fill: Color = (scene.ticker_chips[1] as HudKit.Plate).fill
	scene.free()
	if top_fill != HudTheme.INK:
		return "DEBT chip is %s, not ink" % str(top_fill)
	if next_fill != HudTheme.RUST_DARK:
		return "HAZARD chip is %s, not rust dark" % str(next_fill)
	return "ok"


func test_sol_clears_earth_map_excludes_open_board_and_no_manual_pick_hint() -> String:
	var scene := _scene(84)
	# Docked at selected station: no manual-speak pick hint on the parchment.
	scene.loop.dock_at("mars")
	scene.hud.set_station("mars")
	scene._refresh_readouts()
	var map_txt: String = scene._map_text()
	if map_txt.contains("MAP_PICK") or map_txt.to_lower().contains("pick a destination"):
		scene.free()
		return "manual-speak pick hint leaked onto map parchment: '%s'" % map_txt
	# SOL clears KENNEDY ELEVATOR (earth) across all rounds.
	for r in [0, 1, 7, 15, 23, 35]:
		var layout: Dictionary = scene.map_layout(r)
		var sol_box: Rect2 = layout["boxes"]["sol"]
		var earth_box: Rect2 = layout["boxes"]["earth"]
		if sol_box.intersects(earth_box):
			scene.free()
			return "round %d: SOL %s intersects Earth %s" % [r, str(sol_box), str(earth_box)]
	# With BoardPanel open on Tab.MARKET, SOL label prefers clear space outside the board rect.
	scene.loop.set_tab(M0Loop.Tab.MARKET)
	scene._refresh_readouts()
	var board_local: Rect2 = SolTacticalMap.overlay_exclusion_rect(Rect2(scene.market_modal.position, scene.market_modal.size), HudLayout.MAP_RECT.position)
	var mkt_layout: Dictionary = scene.map_layout(0)
	var sol_on_board: bool = (mkt_layout["boxes"]["sol"] as Rect2).intersects(board_local)
	scene.free()
	if sol_on_board:
		return "SOL label intersected open BoardPanel rect %s" % str(board_local)
	return "ok"


func test_orbit_plane_polygon_cache_geometry_matches_layout() -> String:
	var scene := _scene(84)
	scene._ensure_orbit_plane_cache()
	var build_1: int = scene._orbit_plane_build_count
	var polys_ok: bool = scene._orbit_plane_polys.size() == MainScene.ORBIT_PLANE_BANDS.size()
	for poly in scene._orbit_plane_polys:
		if (poly as PackedVector2Array).size() != MainScene.ORBIT_PLANE_SEGMENTS:
			polys_ok = false
	scene._ensure_orbit_plane_cache()
	var build_2: int = scene._orbit_plane_build_count
	scene.free()
	if not polys_ok:
		return "orbit plane cache polygons have unexpected count or segment size"
	if build_1 != 1 or build_2 != 1:
		return "orbit plane cache rebuilt unexpectedly: %d -> %d" % [build_1, build_2]
	return "ok"


func test_map_labels_suppressed_behind_fleet_panel_and_board_panel() -> String:
	var scene := _scene(84)
	scene.loop.set_tab(M0Loop.Tab.FLEET)
	scene._refresh_readouts()
	var fleet_layout: Dictionary = scene.map_layout(0)
	if not scene.fleet_panel.visible:
		scene.free()
		return "fleet_panel should be visible on Tab.FLEET"
	if not (fleet_layout["boxes"] as Dictionary).is_empty() or str(fleet_layout.get("sol_text", "")) != "" or not (fleet_layout["offsets"] as Dictionary).is_empty():
		scene.free()
		return "expected map labels suppressed when fleet_panel is visible, got boxes=%s sol_text='%s'" % [str(fleet_layout["boxes"]), str(fleet_layout.get("sol_text", ""))]
	for rv in fleet_layout["rivals"]:
		if rv["spot"] != null:
			scene.free()
			return "expected rival label suppressed behind fleet_panel"
	# Open BoardPanel on Tab.MARKET and check rounds where a station disc center falls inside it.
	scene.loop.set_tab(M0Loop.Tab.MARKET)
	scene._refresh_readouts()
	var board_local: Rect2 = SolTacticalMap.overlay_exclusion_rect(Rect2(scene.market_modal.position, scene.market_modal.size), HudLayout.MAP_RECT.position)
	var saw_occluded: int = 0
	for r in ROUNDS:
		var mkt_layout: Dictionary = scene.map_layout(r)
		var discs: Dictionary = mkt_layout["discs"]
		var boxes: Dictionary = mkt_layout["boxes"]
		var offsets: Dictionary = mkt_layout["offsets"]
		for st in discs:
			if board_local.has_point(Vector2(discs[st])):
				saw_occluded += 1
				if boxes.has(st) or offsets.has(st):
					scene.free()
					return "round %d: occluded station %s still has label box/offset behind BoardPanel" % [r, st]
	scene.free()
	if saw_occluded == 0:
		return "no station disc ever fell inside BoardPanel across %d rounds" % ROUNDS
	return "ok"


func test_docked_ring_and_sol_dyson_arc_clearance() -> String:
	if not is_equal_approx(TacticalMapView.DOCKED_RING_CLEARANCE_PX, SolTacticalMap.STATION_NODE_RADIUS_PX + 18.0):
		return "DOCKED_RING_CLEARANCE_PX must equal STATION_NODE_RADIUS_PX + 18.0"
	if not is_equal_approx(TacticalMapView.SOL_LABEL_CLEARANCE_PX, SolTacticalMap.SOL_NODE_RADIUS_PX + 28.0):
		return "SOL_LABEL_CLEARANCE_PX must equal SOL_NODE_RADIUS_PX + 28.0"
	if not is_equal_approx(MapLabelLayout.SOL_CORONA_PAD_PX, SolTacticalMap.SOL_NODE_RADIUS_PX + 28.0):
		return "SOL_CORONA_PAD_PX must equal SOL_NODE_RADIUS_PX + 28.0"
	if not is_equal_approx(MapLabelLayout.SOL_CORONA_RIGHT_PX, SolTacticalMap.SOL_NODE_RADIUS_PX + 32.0):
		return "SOL_CORONA_RIGHT_PX must equal SOL_NODE_RADIUS_PX + 32.0"
	var docked_spots: Array = MapLabelLayout.map_label_spots(60.0, 14.0, 0, true)
	if not is_equal_approx(Vector2(docked_spots[0]).x, SolTacticalMap.STATION_NODE_RADIUS_PX + 20.0):
		return "docked map_label_spots near offset must equal STATION_NODE_RADIUS_PX + 20.0"
	var scene := _scene(84)
	var sun: Vector2 = scene._map_center()
	var bounds: Rect2 = scene._map_label_bounds()
	var mars_disc := sun + Vector2(180.0, 0.0)
	var discs: Dictionary = {"mars": mars_disc}
	# A box sitting inside the docked dashed ring outer casing (distance 42 px < 45 px) must be rejected even for its own label.
	var ring_box := Rect2(mars_disc + Vector2(42.0, -6.0), Vector2(80.0, 14.0))
	var ring_rejected_own: bool = not scene._map_label_fits(ring_box, "mars", discs, [], bounds, "mars")
	var ring_allowed_undocked: bool = scene._map_label_fits(ring_box, "mars", discs, [], bounds, "")
	# A box sitting inside Sol's Dyson scaffolding clearance (distance 69 px < 72 px) must be rejected.
	var sol_box_tight := Rect2(sun + Vector2(-20.0, -69.0 - 10.0), Vector2(40.0, 10.0))
	var sol_rejected: bool = not scene._map_label_fits(sol_box_tight, "", discs, [], bounds, "mars")
	# Check live layouts for docked mars (ARCADIA FOUNDRIES · DOCKED) and SOL across rounds.
	var corona_box := Rect2(
		sun - Vector2(MapLabelLayout.SOL_CORONA_PAD_PX, MapLabelLayout.SOL_LABEL_CLEARANCE_PX),
		Vector2(MapLabelLayout.SOL_CORONA_PAD_PX + MapLabelLayout.SOL_CORONA_RIGHT_PX, MapLabelLayout.SOL_LABEL_CLEARANCE_PX + MapLabelLayout.SOL_CORONA_PAD_PX)
	)
	var found: Array = []
	scene.loop.dock_at("mars")
	scene.hud.set_station("mars")
	scene._refresh_readouts()
	for r in [0, 7, 15, 23, 35, 47]:
		var layout: Dictionary = scene.map_layout(r)
		var boxes: Dictionary = layout["boxes"]
		if boxes.has("mars"):
			var docked_pos: Vector2 = Vector2(layout["discs"]["mars"])
			if SolTacticalMap.circle_hits_rect(docked_pos, TacticalMapView.DOCKED_RING_CLEARANCE_PX, boxes["mars"]):
				found.append("round %d: docked mars label %s intrudes on docked ring" % [r, str(boxes["mars"])])
		if boxes.has("sol"):
			if SolTacticalMap.circle_hits_rect(sun, TacticalMapView.SOL_LABEL_CLEARANCE_PX, boxes["sol"]):
				found.append("round %d: SOL label %s intrudes on Dyson arc clearance" % [r, str(boxes["sol"])])
			if corona_box.intersects(boxes["sol"]):
				found.append("round %d: SOL label %s intrudes on Dyson corona box %s" % [r, str(boxes["sol"]), str(corona_box)])
	scene.free()
	if not ring_rejected_own or not ring_allowed_undocked:
		return "map_label_fits docked ring check wrong: rejected_own=%s allowed_undocked=%s" % [str(ring_rejected_own), str(ring_allowed_undocked)]
	if not sol_rejected:
		return "map_label_fits did not reject box inside SOL_NODE_RADIUS_PX + 28.0"
	return "ok" if found.is_empty() else "; ".join(PackedStringArray(found))


func test_board_panel_margin_excludes_overlapping_map_labels() -> String:
	var scene := _scene(84)
	scene.loop.set_tab(M0Loop.Tab.MARKET)
	scene._refresh_readouts()
	var board_excl: Rect2 = SolTacticalMap.overlay_exclusion_rect(Rect2(scene.market_modal.position, scene.market_modal.size), HudLayout.MAP_RECT.position).grow(MapLabelLayout.BOARD_EXCLUSION_MARGIN_PX)
	var bad: Array[String] = []
	for r in [0, 6, 12, 18, 24, 30, 36, 42]:
		var layout: Dictionary = scene.map_layout(r)
		var boxes: Dictionary = layout["boxes"]
		for k in boxes:
			if k == "card":
				continue
			if (boxes[k] as Rect2).intersects(board_excl):
				bad.append("round %d: label %s %s intersects grown BoardPanel %s" % [r, str(k), str(boxes[k]), str(board_excl)])
	scene.free()
	return "ok" if bad.is_empty() else "; ".join(PackedStringArray(bad))
