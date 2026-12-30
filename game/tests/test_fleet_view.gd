extends RefCounted
## Fleet tab (Epic 6 #122): the display-only ship readers, the hull cursor, and the rows.

const TravelTest := preload("res://tests/test_travel.gd")


func _loop(p_seed: int = 7) -> Dictionary:
	var rc := RunController.new(null, p_seed)
	var hud := OrbitalHUD.new(rc)
	var lp := M0Loop.new(hud)
	return {"rc": rc, "hud": hud, "loop": lp}


func _scene(ships: Array = []) -> Node:
	var scene = load("res://scenes/main.tscn").instantiate()
	var rc := RunController.new(null, 84)
	if not ships.is_empty():
		rc.ships = ships
	scene.initialize_systems(rc)
	scene._resolve_child_nodes()
	scene._build_readouts()
	return scene


func _fleet_of(n: int) -> Array:
	var out: Array = []
	for i in n:
		out.append({"id": "h%d" % i, "hull_value_cr": 0, "archetype": FleetView.ARCHETYPES[i % 5]})
	return out


func _texts(root: Node) -> Array:
	var out: Array = []
	for c in root.find_children("*", "Label", true, false):
		var l := c as Label
		var shown: bool = true
		var n: Node = l
		while n != null and n != root.get_parent():
			if n is CanvasItem and not (n as CanvasItem).visible:
				shown = false
			n = n.get_parent()
		if shown and l.text != "":
			out.append(l.text)
	return out


func test_stock_ship_reads_as_a_full_hauler_without_gaining_keys() -> String:
	var ship: Dictionary = Chapter11.STARTER_SHIP.duplicate(true)
	if FleetView.archetype_of(ship) != FleetView.HAULER or FleetView.hull_pct(ship) != 100 or FleetView.shield_pct(ship) != 100:
		return "a ship with no display keys must read HAULER / 100 / 100"
	if ship.size() != 2 or ship.has("archetype"):
		return "reading must not write keys: %s" % str(ship)
	if Chapter11.STARTER_SHIP.size() != 2:
		return "STARTER_SHIP must stay {id, hull_value_cr} so saves and pins do not move"
	return "ok"


func test_readers_accept_the_five_archetypes_and_clamp() -> String:
	for a in ["HAULER", "INTERCEPTOR", "FREIGHTER", "SCOUT", "SCRAP_BARGE"]:
		if FleetView.archetype_of({"archetype": a}) != a:
			return "%s not recognised" % a
	if FleetView.archetype_of({"archetype": "Scrap Barge"}) != FleetView.SCRAP_BARGE:
		return "spaced, mixed-case name should normalise"
	if FleetView.archetype_of({"archetype": "dreadnought"}) != FleetView.HAULER or FleetView.archetype_of("junk") != FleetView.HAULER:
		return "unknown archetype must fall back to HAULER"
	if FleetView.hull_pct({"hull_pct": 250}) != 100 or FleetView.shield_pct({"shield_pct": -5}) != 0:
		return "meters clamp to 0..100"
	return "ok"


func test_every_archetype_has_a_string() -> String:
	for a in FleetView.ARCHETYPES:
		if FleetView.archetype_label({"archetype": a}) == str(FleetView.ARCHETYPE_KEYS[a]):
			return "no string for %s" % a
	if FleetView.archetype_label({"archetype": "SCRAP_BARGE"}) != "SCRAP BARGE":
		return "scrap barge label"
	return "ok"


func test_status_follows_the_corp_voyage_with_an_eta() -> String:
	var rc := RunController.new(null, 7)
	var st: Dictionary = FleetView.status_of(rc)
	if st["state"] != FleetView.STATE_DOCKED or st["station"] != rc.docked_at:
		return "fresh run should be docked: %s" % str(st)
	var plan: Dictionary = rc.can_depart("ceres" if rc.docked_at != "ceres" else "earth")
	rc.cr = 100000
	var dest: String = "ceres" if rc.docked_at != "ceres" else "earth"
	if not rc.depart(dest).get("ok", true):
		return "could not depart for the test"
	st = FleetView.status_of(rc)
	if st["state"] != FleetView.STATE_TRANSIT or st["destination"] != dest or int(st["eta_rounds"]) < 1:
		return "in transit with an ETA expected: %s (plan %s)" % [str(st), str(plan)]
	return "ok"


func test_cursor_is_clamped_and_windowed() -> String:
	if FleetView.step_cursor(0, -1, 3) != 0 or FleetView.step_cursor(2, 1, 3) != 2 or FleetView.step_cursor(0, 1, 3) != 1:
		return "step_cursor clamps without wrapping"
	if FleetView.step_cursor(5, 0, 0) != 0:
		return "empty fleet pins to 0"
	if FleetView.window_start(0, 9, 4) != 0 or FleetView.window_start(3, 9, 4) != 0 or FleetView.window_start(4, 9, 4) != 1 or FleetView.window_start(8, 9, 4) != 5:
		return "window must keep the cursor in view"
	return "ok"


func test_dpad_walks_the_hulls_on_the_fleet_tab_only() -> String:
	var ctx := _loop()
	var rc: RunController = ctx["rc"]
	var lp: M0Loop = ctx["loop"]
	var f: GamepadFocus = (ctx["hud"] as OrbitalHUD).gamepad_focus
	rc.ships = _fleet_of(3)
	if lp.dispatch_action(M0Loop.ACT_DOWN) or lp.fleet_cursor != 0:
		return "d-pad must do nothing on MAP"
	lp.set_tab(M0Loop.Tab.FLEET)
	var ladder: int = f.ladder_index
	var qty: int = f.order_qty
	# Default section is DRYDOCK; step LEFT into HULLS to walk hulls vertically.
	if lp.fleet_section != M0Loop.FleetSection.DRYDOCK:
		return "FLEET should start on DRYDOCK section, got %d" % lp.fleet_section
	if not lp.dispatch_action(M0Loop.ACT_LEFT) or lp.fleet_section != M0Loop.FleetSection.HULLS:
		return "left from DRYDOCK should move to HULLS section"
	if lp.dispatch_action(M0Loop.ACT_LEFT):
		return "left at HULLS must clamp"
	if not lp.dispatch_action(M0Loop.ACT_DOWN) or lp.fleet_cursor != 1:
		return "down in HULLS should select hull 2, got %d" % lp.fleet_cursor
	lp.dispatch_action(M0Loop.ACT_DOWN)
	if lp.dispatch_action(M0Loop.ACT_DOWN) or lp.fleet_cursor != 2:
		return "down at the last hull is a no-op, cursor %d" % lp.fleet_cursor
	if not lp.dispatch_action(M0Loop.ACT_UP) or lp.fleet_cursor != 1:
		return "up should step back"
	if lp.dispatch_action(M0Loop.ACT_COMMODITY_NEXT) or lp.dispatch_action(M0Loop.ACT_COMMODITY_PREV):
		return "commodity actions stay inert on FLEET"
	if not lp.dispatch_action(M0Loop.ACT_RIGHT) or lp.fleet_section != M0Loop.FleetSection.DRYDOCK or lp.fleet_cursor != 1:
		return "right from HULLS should enter DRYDOCK without moving fleet_cursor"
	if not lp.dispatch_action(M0Loop.ACT_DOWN) or lp.fleet_cursor != 1 or lp.upgrade_cursor != 1:
		return "down in DRYDOCK walks drydock upgrades without moving fleet_cursor"
	if not lp.dispatch_action(M0Loop.ACT_RIGHT) or lp.fleet_section != M0Loop.FleetSection.CONTRACTS:
		return "right from DRYDOCK should enter CONTRACTS"
	if not lp.dispatch_action(M0Loop.ACT_RIGHT) or lp.fleet_section != M0Loop.FleetSection.CREDIT_DESK:
		return "right from CONTRACTS should enter CREDIT_DESK"
	if lp.dispatch_action(M0Loop.ACT_RIGHT):
		return "right at CREDIT_DESK must clamp"
	if not lp.dispatch_action(M0Loop.ACT_DOWN) or lp.credit_cursor != 1:
		return "down in CREDIT_DESK should select Pay Debt"
	if f.ladder_index != ladder or f.order_qty != qty:
		return "Fleet navigation must not touch the order ladder"
	lp.set_tab(M0Loop.Tab.MARKET)
	lp.dispatch_action(M0Loop.ACT_UP)
	if lp.fleet_cursor != 1 or f.ladder_index != ladder + 1:
		return "on MARKET up must still deepen the ladder, not move the fleet cursor"
	return "ok"


func test_fleet_navigation_plays_one_sound_and_a_single_hull_is_inert() -> String:
	var ctx := _loop()
	var rc: RunController = ctx["rc"]
	var lp: M0Loop = ctx["loop"]
	var hud: OrbitalHUD = ctx["hud"]
	lp.set_tab(M0Loop.Tab.FLEET)
	lp.fleet_section = M0Loop.FleetSection.HULLS
	if lp.dispatch_action(M0Loop.ACT_DOWN):
		return "one hull: d-pad has nowhere to go"
	rc.ships = _fleet_of(2)
	var heard: Array = []
	hud.tactile_audio.sound_played.connect(func(id, _bus, _db, _pitch): heard.append(id))
	hud.tactile_audio.advance_time(1.0)
	if not lp.dispatch_action(M0Loop.ACT_DOWN) or heard.size() != 1:
		return "one sound per step, got %s" % str(heard)
	return "ok"


func test_cursor_is_clamped_when_the_fleet_shrinks_and_never_saved() -> String:
	var ctx := _loop()
	var rc: RunController = ctx["rc"]
	var lp: M0Loop = ctx["loop"]
	rc.ships = _fleet_of(3)
	lp.set_tab(M0Loop.Tab.FLEET)
	lp.fleet_section = M0Loop.FleetSection.HULLS
	lp.dispatch_action(M0Loop.ACT_DOWN)
	lp.dispatch_action(M0Loop.ACT_DOWN)
	rc.ships = _fleet_of(1)
	if lp.selected_hull() != 0:
		return "cursor must clamp into a smaller fleet"
	if str(rc.to_dict()).contains("fleet_cursor"):
		return "cursor leaked into the save"
	return "ok"


func test_rows_show_hull_archetype_status_meters_and_manifest() -> String:
	var ships := [
		{"id": "a", "hull_value_cr": 0, "archetype": "INTERCEPTOR", "hull_pct": 64, "shield_pct": 30},
		{"id": "b", "hull_value_cr": 0, "archetype": "SCRAP_BARGE"},
	]
	var scene := _scene(ships)
	scene.controller.cargo = {"ORE": 12, "FUEL": 3}
	scene.loop.set_tab(M0Loop.Tab.FLEET)
	scene.loop.fleet_section = M0Loop.FleetSection.HULLS
	scene._refresh_readouts()
	var t: Array = _texts(scene.fleet_panel)
	for want in ["HULL 1", "HULL 2", "INTERCEPTOR", "SCRAP BARGE", "HULL", "SHIELD", "HOLD", "64%", "30%", "15/100", "×12", "×3", "CARGO MANIFEST"]:
		if not t.has(want):
			return "missing '%s' in %s" % [want, str(t)]
	var has_docked := false
	for s in t:
		if str(s).begins_with("DOCKED"):
			has_docked = true
	if not has_docked:
		return "no docking status in %s" % str(t)
	scene.loop.dispatch_action(M0Loop.ACT_DOWN)
	scene._refresh_readouts()
	t = _texts(scene.fleet_panel)
	if not t.has("100%"):
		return "hull 2 has no damage: 100% expected, got %s" % str(t)
	var hulls: Array = scene._fleet["hulls"]
	if (hulls[0]["bg"] as Control).visible or not (hulls[1]["bg"] as Control).visible:
		return "selection highlight should sit on hull 2"
	scene.free()
	return "ok"


func test_transit_shows_an_eta_chip_and_the_empty_hold_says_so() -> String:
	var scene := _scene()
	var rc: RunController = scene.controller
	rc.cargo = {}
	rc.cr = 100000
	var dest: String = "ceres" if rc.docked_at != "ceres" else "earth"
	rc.depart(dest)
	scene.loop.set_tab(M0Loop.Tab.FLEET)
	scene._refresh_readouts()
	var t: Array = _texts(scene.fleet_panel)
	var eta := false
	var transit := false
	for s in t:
		eta = eta or str(s).begins_with("ETA ")
		transit = transit or str(s).begins_with("IN TRANSIT")
	if not eta or not transit:
		return "transit status + ETA chip expected, got %s" % str(t)
	if not t.has("HOLD EMPTY"):
		return "empty hold line missing: %s" % str(t)
	if t.has("CARGO MANIFEST"):
		return "no manifest header for an empty hold"
	scene.free()
	return "ok"


func test_display_only_keys_leave_the_save_and_the_pin_alone() -> String:
	var a := RunController.new(null, 7)
	var b := RunController.new(null, 7)
	FleetView.archetype_of(b.ships[0])
	FleetView.hull_pct(b.ships[0])
	if a.to_dict() != b.to_dict():
		return "reading ship display keys changed the save"
	# Pin moved in 98eb9c2 / 1b89a69 (base burn 8->5, 5-level book depth rebalance).
	if TravelTest.NEVER_TRAVELS_HASH != "e7a442294431a554ae4a4b3eb57919872bde5483d53a41f5bd7c6582830fa4cb":
		return "NEVER_TRAVELS_HASH moved"
	return "ok"


func test_fleet_panel_renders_drydock_upgrades_and_contracts_in_bounds() -> String:
	var scene := _scene(_fleet_of(3))
	var rc: RunController = scene.controller
	var lp: M0Loop = scene.loop
	rc.cr = 5000
	rc.attach_contracts()
	lp.set_tab(M0Loop.Tab.FLEET)
	lp.upgrade_cursor = 1
	scene._refresh_readouts()
	var t: Array = _texts(scene.fleet_panel)
	for want in ["DRYDOCK · D-PAD ←→ · A FIT", "CONTRACTS", "T0/3"]:
		if not t.has(want):
			scene.free()
			return "missing '%s' in %s" % [want, str(t)]
	var u_rows: Array = scene._fleet["u_rows"]
	var bg0: HudKit.Plate = u_rows[0]["bg"]
	var bg1: HudKit.Plate = u_rows[1]["bg"]
	if bg0.fill == HudTheme.OCHRE or bg1.fill != HudTheme.OCHRE:
		scene.free()
		return "upgrade cursor highlight should sit on slot 1"
	var p_rect := Rect2(Vector2.ZERO, scene.fleet_panel.size)
	for c in scene.fleet_panel.find_children("*", "Label", true, false):
		var l := c as Label
		if not l.visible or l.text == "":
			continue
		if not p_rect.encloses(Rect2(l.position, l.size)):
			var err: String = "%s escapes FleetPanel %s: %s" % [l.name, str(p_rect), str(Rect2(l.position, l.size))]
			scene.free()
			return err
	var bottom: float = scene.fleet_panel.position.y + scene.fleet_panel.size.y
	var ticker_top: float = scene.ticker_panel.position.y
	scene.free()
	if bottom > ticker_top:
		return "FleetPanel bottom %.1f overlaps ticker %.1f" % [bottom, ticker_top]
	return "ok"


func test_fleet_panel_shows_upgrade_desc_locked_prices_and_palette_bars() -> String:
	var ships := [{"id": "a", "hull_value_cr": 0, "archetype": "HAULER", "hull_pct": 80, "shield_pct": 70}]
	var scene := _scene(ships)
	var rc: RunController = scene.controller
	var lp: M0Loop = scene.loop
	rc.cr = 5000
	lp.set_tab(M0Loop.Tab.FLEET)
	lp.upgrade_cursor = 2  # thrusters: unlocked at round 10 -> locked on round 0
	Palette.set_current(Palette.DEUTERANOPIA)
	scene._refresh_readouts()
	var desc: Label = scene._fleet["u_desc"]
	var stats: Array = scene._fleet["stats"]
	var hull_bar: HudKit.Plate = stats[0]["bar"]
	var shield_bar: HudKit.Plate = stats[1]["bar"]
	var u_stat: Label = scene._fleet["u_rows"][2]["status"]
	var want_bid: Color = Palette.bid_color(Palette.DEUTERANOPIA)
	var want_ask: Color = Palette.ask_color(Palette.DEUTERANOPIA)
	var err: String = ""
	if not desc.visible or not desc.text.contains(Upgrades.upgrade_summary(Upgrades.ID_THRUSTERS)):
		err = "footer u_desc missing focused upgrade summary: '%s'" % desc.text
	elif not u_stat.text.contains("RD 10") or not u_stat.text.contains("CR"):
		err = "locked upgrade status missing CR price: '%s'" % u_stat.text
	elif hull_bar.bar_color != want_bid or shield_bar.bar_color != HudTheme.TEAL:
		err = "hull/shield bar colors %s/%s expected %s/%s" % [hull_bar.bar_color, shield_bar.bar_color, want_bid, HudTheme.TEAL]
	elif shield_bar.bar_color == want_ask:
		err = "healthy shield bar must not reuse ask danger color %s" % want_ask
	Palette.set_current(Palette.DEFAULT)
	scene.free()
	return "ok" if err == "" else err


func test_fleet_panel_credit_desk_renders_and_handles_clicks() -> String:
	var scene := _scene(_fleet_of(3))
	var rc: RunController = scene.controller
	var lp: M0Loop = scene.loop
	rc.cr = 10000
	lp.set_tab(M0Loop.Tab.FLEET)
	lp.fleet_cursor = 1
	lp.upgrade_cursor = 2
	scene._refresh_readouts()
	var t: Array = _texts(scene.fleet_panel)
	for want in ["CREDIT DESK", "R3 OR G BORROW · L3 OR F PAY"]:
		if not t.has(want):
			scene.free()
			return "missing '%s' in %s" % [want, str(t)]
	var p_rect := Rect2(Vector2.ZERO, scene.fleet_panel.size)
	for key in ["cd_title", "cd_status", "cd_borrow_lbl", "cd_service_lbl", "cd_hint"]:
		var l: Label = scene._fleet[key]
		if not l.visible or not p_rect.encloses(Rect2(l.position, l.size)):
			var err: String = "%s escapes FleetPanel %s: %s" % [l.name, str(p_rect), str(Rect2(l.position, l.size))]
			scene.free()
			return err
	var bottom: float = scene.fleet_panel.position.y + scene.fleet_panel.size.y
	if bottom > scene.ticker_panel.position.y:
		var err: String = "FleetPanel bottom %.1f overlaps ticker %.1f" % [bottom, scene.ticker_panel.position.y]
		scene.free()
		return err
	# Click Borrow plate -> borrows 5,000 CR without disturbing hull/upgrade cursors.
	var b_bg: HudKit.Plate = scene._fleet["cd_borrow_bg"]
	var click_b := InputEventMouseButton.new()
	click_b.button_index = MOUSE_BUTTON_LEFT
	click_b.pressed = true
	click_b.position = scene.fleet_panel.position + b_bg.position + b_bg.size * 0.5
	if not scene.handle_fleet_mouse_event(click_b) or rc.cr != 15000 or rc.doomsday.principal_debt != 5000:
		scene.free()
		return "clicking borrow plate failed: cr=%d debt=%d" % [rc.cr, rc.doomsday.principal_debt]
	if lp.fleet_cursor != 1 or lp.upgrade_cursor != 2:
		scene.free()
		return "credit desk click disturbed hull/upgrade cursors"
	scene._refresh_readouts()
	# Click Pay plate -> pays 5,000 CR back down to 0 debt.
	var s_bg: HudKit.Plate = scene._fleet["cd_service_bg"]
	var click_s := InputEventMouseButton.new()
	click_s.button_index = MOUSE_BUTTON_LEFT
	click_s.pressed = true
	click_s.position = scene.fleet_panel.position + s_bg.position + s_bg.size * 0.5
	if not scene.handle_fleet_mouse_event(click_s) or rc.cr != 10000 or rc.doomsday.principal_debt != 0:
		scene.free()
		return "clicking pay plate failed: cr=%d debt=%d" % [rc.cr, rc.doomsday.principal_debt]
	scene.free()
	return "ok"


func test_active_contracts_deliverable_now_requires_origin_visited() -> String:
	var rc := RunController.new(null, 31)
	rc.attach_contracts()
	var offer: Dictionary = rc.contracts.post_offer({
		"id": "prov_check",
		"origin": "ceres",
		"destination": "earth",
		"commodity": "ORE",
		"qty": 3,
		"reward_cr": 900,
		"deadline_round": 10,
	}, 0)
	rc.docked_at = "earth"
	if not bool(rc.accept_contract(offer["id"]).get("ok", false)):
		return "accept_contract failed"
	rc.cargo["ORE"] = 5
	var before: Array[Dictionary] = FleetView.active_contracts_of(rc)
	if before.is_empty() or bool(before[0].get("deliverable_now", true)):
		return "deliverable_now must be false before origin_visited is true: %s" % str(before)
	rc.contracts.mark_origin_visited("ceres")
	var after: Array[Dictionary] = FleetView.active_contracts_of(rc)
	if after.is_empty() or not bool(after[0].get("deliverable_now", false)):
		return "deliverable_now must be true once origin_visited is true: %s" % str(after)
	return "ok"


func test_fleet_panel_offer_click_accepts_contract() -> String:
	var scene := _scene(_fleet_of(2))
	var rc: RunController = scene.controller
	var lp: M0Loop = scene.loop
	rc.docked_at = "mars"
	rc.attach_contracts()
	rc.contracts.post_offer({
		"id": "click_offer",
		"origin": "mars",
		"destination": "earth",
		"commodity": "ORE",
		"qty": 2,
		"reward_cr": 600,
		"deadline_round": 8,
	}, 0)
	lp.set_tab(M0Loop.Tab.FLEET)
	scene._refresh_readouts()
	var c_row0: Label = scene._fleet["c_rows"][0]
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = scene.fleet_panel.position + c_row0.position + c_row0.size * 0.5
	if not scene.handle_fleet_mouse_event(click):
		scene.free()
		return "clicking offer row in FleetPanel did not accept contract"
	var ok: bool = rc.contracts.active.size() == 1 and str(rc.contracts.active[0].get("id", "")) == "click_offer"
	scene.free()
	return "ok" if ok else "clicked offer did not move into contracts.active"


func test_fleet_panel_four_contract_rows_and_offer_clicks() -> String:
	var scene := _scene(_fleet_of(2))
	var rc: RunController = scene.controller
	var lp: M0Loop = scene.loop
	rc.docked_at = "mars"
	rc.attach_contracts()
	var c_rows: Array = scene._fleet["c_rows"]
	if c_rows.size() != 4:
		scene.free()
		return "expected 4 c_rows in FleetPanelView, got %d" % c_rows.size()
	# 1 active + 3 offers -> row 0 is active, rows 1..3 show offers #0..#2.
	var a0: Dictionary = rc.contracts.post_offer({"id": "act_0", "origin": "mars", "destination": "earth", "commodity": "ORE", "qty": 2, "reward_cr": 500, "deadline_round": 10}, 0)
	rc.accept_contract(a0["id"])
	rc.contracts.post_offer({"id": "off_0", "origin": "mars", "destination": "luna", "commodity": "FRAG", "qty": 2, "reward_cr": 400, "deadline_round": 10}, 0)
	rc.contracts.post_offer({"id": "off_1", "origin": "mars", "destination": "ceres", "commodity": "FOOD", "qty": 3, "reward_cr": 700, "deadline_round": 10}, 0)
	rc.contracts.post_offer({"id": "off_2", "origin": "mars", "destination": "earth", "commodity": "FUEL", "qty": 4, "reward_cr": 800, "deadline_round": 10}, 0)
	lp.set_tab(M0Loop.Tab.FLEET)
	scene._refresh_readouts()
	for i in 4:
		if not (c_rows[i] as Label).visible:
			scene.free()
			return "expected contract row %d visible for 1 active + 3 offers" % i
	# With 1 active (< MAX_ACTIVE), offers are eligible and rendered in RUST_DARK.
	var elig_col: Color = (c_rows[1] as Label).get_theme_color("font_color")
	if elig_col != HudTheme.RUST_DARK:
		scene.free()
		return "eligible offer row 1 should be RUST_DARK, got %s" % str(elig_col)
	# Click row 2 (offer #1 = off_1) -> moves off_1 into active (now 2 active + 2 offers visible).
	var row2: Label = c_rows[2]
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = scene.fleet_panel.position + row2.position + row2.size * 0.5
	if not scene.handle_fleet_mouse_event(click):
		scene.free()
		return "clicking offer row 2 did not accept off_1"
	var accepted_ids: Array = []
	for a in rc.contracts.active:
		accepted_ids.append(str(a.get("id", "")))
	if accepted_ids.size() != 2 or not accepted_ids.has("off_1"):
		scene.free()
		return "expected off_1 in active contracts after clicking row 2, got %s" % str(accepted_ids)
	scene._refresh_readouts()
	for i in 4:
		if not (c_rows[i] as Label).visible:
			scene.free()
			return "expected contract row %d visible for 2 active + 2 offers" % i
	var row2_text: String = (c_rows[2] as Label).text
	var row3_text: String = (c_rows[3] as Label).text
	var inelig_col: Color = (c_rows[2] as Label).get_theme_color("font_color")
	scene.free()
	if not row2_text.contains("OFFER") or not row3_text.contains("OFFER"):
		return "rows 2 and 3 should show remaining station offers: '%s' | '%s'" % [row2_text, row3_text]
	if inelig_col != HudTheme.SLATE:
		return "ineligible offer row 2 (at MAX_ACTIVE) should dim to SLATE, got %s" % str(inelig_col)
	return "ok"


func test_fleet_panel_wingman_buy_role_toggle_fence_overburn_and_regime() -> String:
	var scene := _scene()
	var rc: RunController = scene.controller
	var lp: M0Loop = scene.loop
	rc.cr = 25000
	rc.attach_macro_regime("belt_boom")
	rc.active_mandate = "austerity_charter"
	lp.dock_at("ceres")
	var desk := Piracy.new(true)
	desk.record_fenced_lot("t-fence-1", "ORE", 6, 2, "surrender", "mars", "ceres")
	rc.fenced_lots = desk.export_fenced_lots()
	lp.set_tab(M0Loop.Tab.FLEET)
	scene._refresh_readouts()

	var reg_lbl: Label = scene._fleet["regime_lbl"]
	if not reg_lbl.visible or not reg_lbl.text.contains("BELT BOOM") or not reg_lbl.text.contains("AUSTERITY CHARTER"):
		scene.free()
		return "regime/mandate indicator missing or wrong: vis=%s text='%s'" % [str(reg_lbl.visible), reg_lbl.text]

	# Click Wingman buy button -> acquires Escort Corvette.
	var buy_bg: HudKit.Plate = scene._fleet["wm_buy_bg"]
	var click_buy := InputEventMouseButton.new()
	click_buy.button_index = MOUSE_BUTTON_LEFT
	click_buy.pressed = true
	click_buy.position = scene.fleet_panel.position + buy_bg.position + buy_bg.size * 0.5
	if not scene.handle_fleet_mouse_event(click_buy) or rc.wingman_count() != 1:
		scene.free()
		return "clicking wm_buy_bg failed to buy wingman (count=%d)" % rc.wingman_count()
	lp.fleet_cursor = 1
	scene._refresh_readouts()

	# Role toggle plate appears for selected auxiliary hull.
	var role_bg: HudKit.Plate = scene._fleet["wm_role_bg"]
	if not role_bg.visible:
		scene.free()
		return "wm_role_bg must be visible when auxiliary wingman is selected"
	var click_role := InputEventMouseButton.new()
	click_role.button_index = MOUSE_BUTTON_LEFT
	click_role.pressed = true
	click_role.position = scene.fleet_panel.position + role_bg.position + role_bg.size * 0.5
	if not scene.handle_fleet_mouse_event(click_role) or str(rc.ships[1].get("role", "")) != RunController.WINGMAN_ROLE_SHUTTLE:
		scene.free()
		return "clicking wm_role_bg failed to toggle role to auto_shuttle: %s" % str(rc.ships[1])

	# Ceres Fenced-Loot lot claim button visible and clickable at Ceres.
	var fence_bg: HudKit.Plate = scene._fleet["fence_bg"]
	if not fence_bg.visible:
		scene.free()
		return "fence_bg must be visible at Ceres with fenced lots"
	var click_fence := InputEventMouseButton.new()
	click_fence.button_index = MOUSE_BUTTON_LEFT
	click_fence.pressed = true
	click_fence.position = scene.fleet_panel.position + fence_bg.position + fence_bg.size * 0.5
	if not scene.handle_fleet_mouse_event(click_fence) or int(rc.cargo.get("ORE", 0)) != 6:
		scene.free()
		return "clicking fence_bg failed to claim ORE lot: cargo=%s" % str(rc.cargo)

	# Mid-transit storm delay shows overburn button and clicking it clears the delay.
	rc.cargo["FUEL"] = 10
	rc.depart("mars", lp.market)
	rc.transit["delay_rounds"] = 1
	rc.transit["arrive_tick"] = int(rc.transit["arrive_tick"]) + rc.ticks_per_round
	scene._refresh_readouts()
	var ob_bg: HudKit.Plate = scene._fleet["overburn_bg"]
	if not ob_bg.visible:
		scene.free()
		return "overburn_bg must be visible during delayed transit"
	var click_ob := InputEventMouseButton.new()
	click_ob.button_index = MOUSE_BUTTON_LEFT
	click_ob.pressed = true
	click_ob.position = scene.fleet_panel.position + ob_bg.position + ob_bg.size * 0.5
	if not scene.handle_fleet_mouse_event(click_ob) or int(rc.transit.get("delay_rounds", 0)) != 0:
		scene.free()
		return "clicking overburn_bg failed to clear storm delay: transit=%s" % str(rc.transit)

	# Ensure all visible FleetPanel labels remain strictly in bounds and above ticker.
	var p_rect := Rect2(Vector2.ZERO, scene.fleet_panel.size)
	for c in scene.fleet_panel.find_children("*", "Label", true, false):
		var l := c as Label
		if not l.visible or l.text == "":
			continue
		if not p_rect.encloses(Rect2(l.position, l.size)):
			var err: String = "%s escapes FleetPanel %s: %s" % [l.name, str(p_rect), str(Rect2(l.position, l.size))]
			scene.free()
			return err
	var bottom: float = scene.fleet_panel.position.y + scene.fleet_panel.size.y
	var ticker_top: float = scene.ticker_panel.position.y
	scene.free()
	if bottom > ticker_top:
		return "FleetPanel bottom %.1f overlaps ticker %.1f" % [bottom, ticker_top]
	return "ok"


func test_fleet_panel_short_desk_hull_selector_and_baron_counterplay_ui() -> String:
	var scene := _scene(_fleet_of(2))
	var rc: RunController = scene.controller
	var lp: M0Loop = scene.loop
	rc.cr = 25000
	rc.world = Barons.for_new_run()
	lp._attach_world()
	lp.dock_at("mars")
	scene.hud.set_commodity("ORE")
	scene.hud.gamepad_focus.set_quantity(5)
	lp.set_tab(M0Loop.Tab.FLEET)
	scene._refresh_readouts()

	# FleetCreditHint must stay strictly single-line (<= 19px tall at 1.00x).
	var cd_hint: Label = scene._fleet["cd_hint"]
	if cd_hint.size.y > 19.0:
		scene.free()
		return "FleetCreditHint grew taller than 19px at 1.00x: %.1f" % cd_hint.size.y

	# Short Desk open via plate click.
	var open_bg: HudKit.Plate = scene._fleet["short_open_bg"]
	var click_open := InputEventMouseButton.new()
	click_open.button_index = MOUSE_BUTTON_LEFT
	click_open.pressed = true
	click_open.position = scene.fleet_panel.position + open_bg.position + open_bg.size * 0.5
	if not scene.handle_fleet_mouse_event(click_open) or rc.short_desk == null or not rc.short_desk.has_open():
		scene.free()
		return "clicking short_open_bg failed to open short: %s" % lp.last_short_reason
	scene._refresh_readouts()
	var short_status: Label = scene._fleet["short_status"]
	if not short_status.text.contains("ORE") or not short_status.text.contains("PNL"):
		scene.free()
		return "short_status missing open position details: '%s'" % short_status.text

	# Cover via plate click.
	var cover_bg: HudKit.Plate = scene._fleet["short_cover_bg"]
	var click_cover := InputEventMouseButton.new()
	click_cover.button_index = MOUSE_BUTTON_LEFT
	click_cover.pressed = true
	click_cover.position = scene.fleet_panel.position + cover_bg.position + cover_bg.size * 0.5
	if not scene.handle_fleet_mouse_event(click_cover) or rc.short_desk.has_open():
		scene.free()
		return "clicking short_cover_bg failed to cover short: %s" % lp.last_short_reason

	# Starting Hull cycle -> unlock with Severance -> select via plate clicks.
	var h_next_bg: HudKit.Plate = scene._fleet["hull_next_bg"]
	var click_next := InputEventMouseButton.new()
	click_next.button_index = MOUSE_BUTTON_LEFT
	click_next.pressed = true
	click_next.position = scene.fleet_panel.position + h_next_bg.position + h_next_bg.size * 0.5
	if not scene.handle_fleet_mouse_event(click_next) or lp.hull_select_cursor != 1:
		scene.free()
		return "clicking hull_next_bg failed to advance cursor: %d" % lp.hull_select_cursor
	var int_cost: int = int(RunController.hull_entry("INTERCEPTOR")["unlock_cost"])
	rc.profile.severance_points = int_cost + 10
	scene._refresh_readouts()
	var h_act_bg: HudKit.Plate = scene._fleet["hull_act_bg"]
	var click_act := InputEventMouseButton.new()
	click_act.button_index = MOUSE_BUTTON_LEFT
	click_act.pressed = true
	click_act.position = scene.fleet_panel.position + h_act_bg.position + h_act_bg.size * 0.5
	if not scene.handle_fleet_mouse_event(click_act) or not rc.profile.has_hull("INTERCEPTOR"):
		scene.free()
		return "clicking hull_act_bg failed to unlock INTERCEPTOR: %s" % lp.last_hull_reason
	scene._refresh_readouts()
	if not scene.handle_fleet_mouse_event(click_act) or rc.profile.selected_hull != "INTERCEPTOR":
		scene.free()
		return "clicking hull_act_bg second time failed to select INTERCEPTOR: %s" % rc.profile.selected_hull

	# Baron Counterplay prompt surfaces cleanly in Desk Notes when baron is pressed.
	var bid: String = rc.world.baron_at("mars")
	var bs: BaronState = rc.world.state(bid)
	bs.treasury_cr = int(rc.world.def(bid).get("treasury_cr", 0)) / 2
	scene._refresh_readouts()
	var notes_txt: String = scene.panel_text(scene.card_panel)
	if not notes_txt.contains("COUNTERPLAY: EXTEND CREDIT"):
		scene.free()
		return "desk notes missing baron counterplay credit prompt: '%s'" % notes_txt

	# Ensure all visible FleetPanel labels stay strictly within FleetPanel and above ticker.
	var p_rect := Rect2(Vector2.ZERO, scene.fleet_panel.size)
	for c in scene.fleet_panel.find_children("*", "Label", true, false):
		var l := c as Label
		if not l.visible or l.text == "":
			continue
		if not p_rect.encloses(Rect2(l.position, l.size)):
			var err: String = "%s escapes FleetPanel %s: %s" % [l.name, str(p_rect), str(Rect2(l.position, l.size))]
			scene.free()
			return err
	var bottom: float = scene.fleet_panel.position.y + scene.fleet_panel.size.y
	var ticker_top: float = scene.ticker_panel.position.y
	scene.free()
	if bottom > ticker_top:
		return "FleetPanel bottom %.1f overlaps ticker %.1f" % [bottom, ticker_top]
	return "ok"


func test_fleet_panel_contract_binding_badge_and_hull_drydock_clicks() -> String:
	var scene := _scene(_fleet_of(3))
	var rc: RunController = scene.controller
	var lp: M0Loop = scene.loop
	rc.cr = 50000
	rc.docked_at = "mars"
	rc.attach_contracts()
	lp.set_tab(M0Loop.Tab.FLEET)
	scene._refresh_readouts()

	var c_badge: Label = scene._fleet["c_badge"]
	if c_badge.visible:
		scene.free()
		return "c_badge must be hidden when no station offer exists"

	rc.contracts.post_offer({"id": "badge_ctr", "origin": "mars", "destination": "earth", "commodity": "ORE", "qty": 2, "reward_cr": 600, "deadline_round": 12}, 0)
	scene._refresh_readouts()
	var want_badge: String = FleetPanelView.contract_binding_badge()
	if not c_badge.visible or c_badge.text != want_badge or not want_badge.contains("C"):
		scene.free()
		return "c_badge mismatch with offer present: vis=%s text='%s' want='%s'" % [str(c_badge.visible), c_badge.text, want_badge]

	# Rebind m0_accept_contract -> live badge updates.
	var def_b: Dictionary = InputRemap.defaults()
	var k_f9 := InputEventKey.new()
	k_f9.physical_keycode = KEY_F9
	var rb: Dictionary = InputRemap.rebind(def_b, M0Loop.ACT_ACCEPT_CONTRACT, k_f9)
	InputRemap.apply(rb["bindings"])
	scene._refresh_readouts()
	var rebound_text: String = c_badge.text
	InputRemap.apply(def_b)
	if not rebound_text.contains("F9"):
		scene.free()
		return "c_badge did not reflect live InputRemap rebind: '%s'" % rebound_text

	# Click unselected hull row 2 (bg.visible == false) -> selects fleet_cursor = 2.
	var hulls: Array = scene._fleet["hulls"]
	var h2_bg: HudKit.Plate = hulls[2]["bg"]
	var click_h2 := InputEventMouseButton.new()
	click_h2.button_index = MOUSE_BUTTON_LEFT
	click_h2.pressed = true
	click_h2.position = scene.fleet_panel.position + h2_bg.position + h2_bg.size * 0.5
	if not scene.handle_fleet_mouse_event(click_h2) or lp.fleet_cursor != 2:
		scene.free()
		return "clicking unselected hull row 2 failed: cursor=%d" % lp.fleet_cursor

	# Click drydock row 1 once -> selects upgrade_cursor = 1 without buying.
	var u_rows: Array = scene._fleet["u_rows"]
	var u1_bg: HudKit.Plate = u_rows[1]["bg"]
	var upg1_id: String = Upgrades.ids()[1]
	var tier_before: int = int(rc.upgrades.tiers.get(upg1_id, 0)) if rc.upgrades != null else 0
	var click_u1 := InputEventMouseButton.new()
	click_u1.button_index = MOUSE_BUTTON_LEFT
	click_u1.pressed = true
	click_u1.position = scene.fleet_panel.position + u1_bg.position + u1_bg.size * 0.5
	if not scene.handle_fleet_mouse_event(click_u1) or lp.upgrade_cursor != 1:
		scene.free()
		return "clicking drydock row 1 did not select upgrade_cursor=1 (got %d)" % lp.upgrade_cursor
	var tier_after_sel: int = int(rc.upgrades.tiers.get(upg1_id, 0)) if rc.upgrades != null else 0
	if tier_after_sel != tier_before:
		scene.free()
		return "first click on unselected drydock row should only select, not buy"
	# Click drydock row 1 a second time -> fits upgrade!
	if not scene.handle_fleet_mouse_event(click_u1) or (int(rc.upgrades.tiers.get(upg1_id, 0)) if rc.upgrades != null else 0) != tier_before + 1:
		scene.free()
		return "second click on selected drydock row did not fit upgrade: %s" % lp.last_upgrade_reason

	scene.free()
	return "ok"


func test_fleet_panel_2d_section_ochre_highlights_and_ticket_prompts() -> String:
	Loc.set_locale(Loc.LOCALE_EN)
	var scene := _scene(_fleet_of(3))
	var rc: RunController = scene.controller
	var lp: M0Loop = scene.loop
	rc.cr = 30000
	rc.docked_at = "mars"
	rc.attach_contracts()
	rc.contracts.post_offer({"id": "c_hl_0", "origin": "mars", "destination": "earth", "commodity": "ORE", "qty": 2, "reward_cr": 500, "deadline_round": 12}, 0)
	rc.contracts.post_offer({"id": "c_hl_1", "origin": "mars", "destination": "luna", "commodity": "FUEL", "qty": 2, "reward_cr": 600, "deadline_round": 12}, 0)
	lp.set_tab(M0Loop.Tab.FLEET)

	# 1. HULLS: ochre fill on selected hull row, no A action prompt in Order Ticket or FleetPanel footer.
	lp.fleet_section = M0Loop.FleetSection.HULLS
	scene._refresh_readouts()
	var hull0_bg: HudKit.Plate = scene._fleet["hulls"][0]["bg"]
	if hull0_bg.fill != HudTheme.OCHRE:
		scene.free()
		return "HULLS focus must draw ochre on selected hull"
	var pr_hulls: Array = scene.prompts()
	for p in pr_hulls:
		if str(p[0]) == "A":
			scene.free()
			return "HULLS should not emit an A action prompt in Order Ticket: %s" % str(pr_hulls)
	var fp_host: Control = scene._fleet["foot_prompt"]
	if fp_host.visible:
		scene.free()
		return "HULLS should hide FleetPanel footer prompt"

	# 2. DRYDOCK: ochre fill on focused upgrade, FleetPanel footer prompt is Fit (not Order Ticket).
	lp.fleet_section = M0Loop.FleetSection.DRYDOCK
	lp.upgrade_cursor = 0
	scene._refresh_readouts()
	var u0_bg: HudKit.Plate = scene._fleet["u_rows"][0]["bg"]
	if u0_bg.fill != HudTheme.OCHRE or hull0_bg.fill == HudTheme.OCHRE:
		scene.free()
		return "DRYDOCK focus must highlight upgrade row and dim hull row"
	for p in scene.prompts():
		if str(p[0]) == "A":
			scene.free()
			return "DRYDOCK (A) prompt must live in FleetPanel footer, not Order Ticket: %s" % str(scene.prompts())
	var fp_cap: Label = fp_host.get_meta("cap")
	if not fp_host.visible or fp_cap.text != "Fit":
		scene.free()
		return "DRYDOCK FleetPanel footer prompt expected 'Fit', got vis=%s text='%s'" % [str(fp_host.visible), fp_cap.text]

	# 3. CONTRACTS: ochre highlight on focused offer row, FleetPanel footer prompt is Accept.
	lp.fleet_section = M0Loop.FleetSection.CONTRACTS
	lp.contract_cursor = 1
	scene._refresh_readouts()
	var c_bg1: HudKit.Plate = scene._fleet["c_bgs"][1]
	if not c_bg1.visible or c_bg1.fill != HudTheme.OCHRE or u0_bg.fill == HudTheme.OCHRE:
		scene.free()
		return "CONTRACTS focus must draw ochre highlight plate on focused offer row 1"
	if not fp_host.visible or fp_cap.text != "Accept":
		scene.free()
		return "CONTRACTS FleetPanel footer prompt expected 'Accept', got vis=%s text='%s'" % [str(fp_host.visible), fp_cap.text]

	# 4. CREDIT_DESK: ochre highlight switches between Borrow (0) and Pay Debt (1).
	lp.fleet_section = M0Loop.FleetSection.CREDIT_DESK
	lp.credit_cursor = 0
	scene._refresh_readouts()
	var b_bg: HudKit.Plate = scene._fleet["cd_borrow_bg"]
	var s_bg: HudKit.Plate = scene._fleet["cd_service_bg"]
	if b_bg.border < 3.0 or not fp_host.visible or fp_cap.text != "Borrow":
		scene.free()
		return "CREDIT_DESK cursor 0 must highlight Borrow and show 'Borrow' in FleetPanel footer, got '%s'" % fp_cap.text
	lp.credit_cursor = 1
	rc.doomsday.principal_debt = 5000
	scene._refresh_readouts()
	if s_bg.fill != HudTheme.OCHRE or s_bg.border < 3.0 or not fp_host.visible or fp_cap.text != "Pay Debt":
		scene.free()
		return "CREDIT_DESK cursor 1 must highlight Pay Debt in ochre and show 'Pay Debt' in FleetPanel footer, got '%s'" % fp_cap.text

	var bottom: float = scene.fleet_panel.position.y + scene.fleet_panel.size.y
	var ticker_top: float = scene.ticker_panel.position.y
	scene.free()
	if bottom > ticker_top:
		return "FleetPanel bottom %.1f overlaps ticker %.1f" % [bottom, ticker_top]
	return "ok"


func test_fleet_panel_clip_contents_status_bounds_and_toast_clearance() -> String:
	Loc.set_locale(Loc.LOCALE_PSEUDO)
	var scene := _scene([
		{"id": "h0", "hull_value_cr": 0, "archetype": "SCRAP_BARGE", "hull_pct": 82, "shield_pct": 35},
		{"id": "h1", "hull_value_cr": 0, "archetype": "INTERCEPTOR", "hull_pct": 100, "shield_pct": 90},
		{"id": "h2", "hull_value_cr": 0, "archetype": "FREIGHTER", "hull_pct": 64, "shield_pct": 50},
	])
	scene.settings.text_scale = 1.3
	scene.apply_text_scale()
	var rc: RunController = scene.controller
	var lp: M0Loop = scene.loop
	rc.cr = 50000
	rc.cargo = {"ORE": 15, "FUEL": 8, "FOOD": 4}
	rc.attach_contracts()
	rc.docked_at = "mars"
	rc.contracts.post_offer({"id": "c_ps", "origin": "mars", "destination": "ceres", "commodity": "MACHINERY", "qty": 4, "reward_cr": 1100, "deadline_round": 12}, 0)
	lp.set_tab(M0Loop.Tab.FLEET)
	lp.upgrade_cursor = 2
	scene._refresh_readouts()

	var bad: Array[String] = []
	if not scene.fleet_panel.clip_contents:
		bad.append("FleetPanel.clip_contents must be true")
	var fp_rect: Rect2 = Rect2(scene.fleet_panel.position, scene.fleet_panel.size)
	var hulls: Array = scene._fleet["hulls"]
	for i in hulls.size():
		var st: Label = hulls[i]["status"]
		if not st.visible:
			continue
		if st.vertical_alignment != VERTICAL_ALIGNMENT_TOP or not st.clip_text:
			bad.append("FleetStatus%d must use VERTICAL_ALIGNMENT_TOP and clip_text=true" % i)
		if st.position.y < 0.0 or st.position.y + st.size.y > scene.fleet_panel.size.y + 0.5:
			bad.append("FleetStatus%d Y %.1f..%.1f escapes FleetPanel height %.1f" % [i, st.position.y, st.position.y + st.size.y, scene.fleet_panel.size.y])
		var chip: HudKit.Plate = hulls[i]["tag"]
		var chip_lbl: Label = chip.get_meta("text")
		if chip_lbl.autowrap_mode != TextServer.AUTOWRAP_OFF:
			bad.append("FleetArch%d_text wrapped to multiple lines under pseudo-130%%" % i)
	if fp_rect.end.y > scene.ticker_panel.position.y + 0.5:
		bad.append("FleetPanel bottom %.1f overlaps TickerPanel %.1f" % [fp_rect.end.y, scene.ticker_panel.position.y])

	# Push toasts while FleetPanel is visible -> none may occlude Drydock / FleetPanel.
	scene.toasts.push(ToastTray.KIND_FILLED, "BUY 50 ORE @ 100.0")
	scene.toasts.push(ToastTray.KIND_REJECTED, "Drydock upgrade locked until round 10")
	scene.toasts.push(ToastTray.KIND_INFO, "Ceres convoy delayed by solar squall")
	scene._refresh_readouts()
	var shown_toasts: int = 0
	for row in scene._toast_rows:
		var host: Control = row["host"]
		if not host.visible:
			continue
		shown_toasts += 1
		var t_rect := Rect2(host.position, host.size)
		if t_rect.intersects(fp_rect):
			bad.append("visible toast %s intersects FleetPanel %s" % [str(t_rect), str(fp_rect)])
		if t_rect.end.y > HudLayout.VIEWPORT.y + 0.5:
			bad.append("visible toast bottom %.1f exceeds viewport height %.1f" % [t_rect.end.y, HudLayout.VIEWPORT.y])
	if shown_toasts == 0:
		bad.append("expected at least one visible toast when checking Drydock clearance")

	scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	return "ok" if bad.is_empty() else "; ".join(PackedStringArray(bad))


func test_shield_meter_healthy_color_distinct_from_danger() -> String:
	var base: Color = HudTheme.TEAL
	if HudTheme.contrast(base, HudTheme.PAPER_DEEP) < HudTheme.MIN_GRAPHIC_CONTRAST:
		return "healthy SHIELD color %s below 3.0:1 on PAPER_DEEP" % base
	for id in Palette.CHOICES:
		Palette.set_current(id)
		var healthy: Color = FleetPanelView.meter_color(100, base)
		var danger: Color = FleetPanelView.meter_color(18, base)
		if healthy == danger:
			Palette.set_current(Palette.DEFAULT)
			return "%s: healthy SHIELD color matches <35%% danger color (%s)" % [id, healthy]
		if danger != Palette.ask_color(id):
			Palette.set_current(Palette.DEFAULT)
			return "%s: danger SHIELD color %s != ask_color %s" % [id, danger, Palette.ask_color(id)]
	Palette.set_current(Palette.DEFAULT)
	var ships := [
		{"id": "ok_shield", "hull_value_cr": 0, "archetype": "HAULER", "hull_pct": 100, "shield_pct": 100},
		{"id": "low_shield", "hull_value_cr": 0, "archetype": "INTERCEPTOR", "hull_pct": 100, "shield_pct": 18},
	]
	var scene := _scene(ships)
	scene.loop.set_tab(M0Loop.Tab.FLEET)
	scene.loop.fleet_cursor = 0
	scene._refresh_readouts()
	var healthy_bar: Color = (scene._fleet["stats"][1]["bar"] as HudKit.Plate).bar_color
	scene.loop.fleet_cursor = 1
	scene._refresh_readouts()
	var danger_bar: Color = (scene._fleet["stats"][1]["bar"] as HudKit.Plate).bar_color
	scene.free()
	if healthy_bar == danger_bar or danger_bar != Palette.ask_color(Palette.DEFAULT):
		return "live FleetPanel SHIELD bar healthy=%s danger=%s (ask=%s)" % [healthy_bar, danger_bar, Palette.ask_color(Palette.DEFAULT)]
	return "ok"


func test_fleet_and_map_hotkey_hints_mode_gated() -> String:
	Loc.set_locale(Loc.LOCALE_EN)
	var prev_mode: int = InputRemap.active_mode
	var scene := _scene(_fleet_of(2))
	var rc: RunController = scene.controller
	var lp: M0Loop = scene.loop
	rc.cr = 25000
	rc.cargo = {"MACHINERY": 40}
	rc.world = Barons.for_new_run()
	lp._attach_world()
	lp.dock_at("mars")
	scene.hud.set_commodity("ORE")
	scene.hud.set_station("ceres")
	scene.hud.gamepad_focus.set_quantity(5)
	lp.hull_select_cursor = 1  # INTERCEPTOR (locked -> UNLOCK)

	var bad: Array[String] = []
	var open_lbl: Label = scene._fleet["short_open_lbl"]
	var cover_lbl: Label = scene._fleet["short_cover_lbl"]
	var hull_act_lbl: Label = scene._fleet["hull_act_lbl"]
	var escort_lbl: Label = scene._route_card["escort"]
	var insure_lbl: Label = scene._route_card["insure"]

	# 1. FleetPanelView buttons in GAMEPAD vs KEYBOARD_MOUSE
	lp.set_tab(M0Loop.Tab.FLEET)
	InputRemap.active_mode = InputRemap.InputMode.GAMEPAD
	scene._refresh_readouts()
	if open_lbl.text != "SHORT" or hull_act_lbl.text.contains("(Y)") or hull_act_lbl.text.contains("(B)"):
		bad.append("Fleet GP labels leaked KB suffix: open='%s' hull='%s'" % [open_lbl.text, hull_act_lbl.text])
	InputRemap.active_mode = InputRemap.InputMode.KEYBOARD_MOUSE
	scene._refresh_readouts()
	if open_lbl.text != "SHORT (J)" or not hull_act_lbl.text.contains("(Y)"):
		bad.append("Fleet KB labels missing KB suffix: open='%s' hull='%s'" % [open_lbl.text, hull_act_lbl.text])

	# Open a short so cover label is active and verify mode flip
	var sr: Dictionary = lp.open_short("ORE", 5)
	if not bool(sr.get("ok", false)):
		bad.append("failed to open short for mode-gate test: %s" % str(sr))
	InputRemap.active_mode = InputRemap.InputMode.GAMEPAD
	scene._refresh_readouts()
	if cover_lbl.text != "COVER":
		bad.append("Fleet GP cover label got '%s'" % cover_lbl.text)
	InputRemap.active_mode = InputRemap.InputMode.KEYBOARD_MOUSE
	scene._refresh_readouts()
	if cover_lbl.text != "COVER (Z)":
		bad.append("Fleet KB cover label got '%s'" % cover_lbl.text)

	# 2. RouteCardView escort & insurance lines in GAMEPAD vs KEYBOARD_MOUSE
	lp.set_tab(M0Loop.Tab.MAP)
	InputRemap.active_mode = InputRemap.InputMode.GAMEPAD
	scene._refresh_route_card()
	if escort_lbl.visible and escort_lbl.text.contains("· V)"):
		bad.append("RouteCard GP escort leaked KB suffix: '%s'" % escort_lbl.text)
	if insure_lbl.visible and insure_lbl.text.contains("· I)"):
		bad.append("RouteCard GP insure leaked KB suffix: '%s'" % insure_lbl.text)
	InputRemap.active_mode = InputRemap.InputMode.KEYBOARD_MOUSE
	scene._refresh_route_card()
	if escort_lbl.visible and not escort_lbl.text.contains("· V)"):
		bad.append("RouteCard KB escort missing KB suffix: '%s'" % escort_lbl.text)
	if insure_lbl.visible and not insure_lbl.text.contains("· I)"):
		bad.append("RouteCard KB insure missing KB suffix: '%s'" % insure_lbl.text)

	# 3. Sidebar short line in GAMEPAD vs KEYBOARD_MOUSE
	InputRemap.active_mode = InputRemap.InputMode.GAMEPAD
	scene._refresh_readouts()
	var side_gp: String = scene.panel_text(scene.card_panel)
	if side_gp.contains("Z COVER") or side_gp.contains("(J)"):
		bad.append("Sidebar GP leaked KB suffix: '%s'" % side_gp)
	InputRemap.active_mode = InputRemap.InputMode.KEYBOARD_MOUSE
	scene._refresh_readouts()
	var side_kb: String = scene.panel_text(scene.card_panel)
	if not side_kb.contains("Z COVER"):
		bad.append("Sidebar KB missing 'Z COVER': '%s'" % side_kb)

	InputRemap.active_mode = prev_mode
	scene.free()
	return "ok" if bad.is_empty() else "; ".join(PackedStringArray(bad))


func test_fleet_panel_hull_repair_button_wiring_and_solvency() -> String:
	var ships := [{"id": "starter_hull", "hull_value_cr": 0, "archetype": "HAULER", "hull_pct": 70, "shield_pct": 100}]
	var scene := _scene(ships)
	var rc: RunController = scene.controller
	var lp: M0Loop = scene.loop
	rc.cr = 1000
	lp.set_tab(M0Loop.Tab.FLEET)
	scene._refresh_readouts()

	var rep_bg: HudKit.Plate = scene._fleet["repair_bg"]
	var rep_lbl: Label = scene._fleet["repair_lbl"]
	if not rep_bg.visible or not rep_lbl.visible or not rep_lbl.text.contains("300"):
		scene.free()
		return "repair button should be visible showing 300 CR cost: vis=%s text='%s'" % [str(rep_bg.visible), rep_lbl.text]
	var fp_rect := Rect2(Vector2.ZERO, scene.fleet_panel.size)
	if not fp_rect.encloses(Rect2(rep_bg.position, rep_bg.size)):
		scene.free()
		return "repair_bg escapes FleetPanel bounds: %s vs %s" % [str(Rect2(rep_bg.position, rep_bg.size)), str(fp_rect)]

	# Dimmed & blocked when debt makes repair insolvent.
	rc.doomsday.principal_debt = 800
	scene._refresh_readouts()
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = scene.fleet_panel.position + rep_bg.position + rep_bg.size * 0.5
	if scene.handle_fleet_mouse_event(click) or int(rc.ships[0]["hull_pct"]) != 70 or rc.cr != 1000:
		scene.free()
		return "clicking insolvent repair button must not repair or deduct CR"

	# Solvent click restores flagship hull to 100% and hides repair button.
	rc.doomsday.principal_debt = 0
	scene._refresh_readouts()
	if not scene.handle_fleet_mouse_event(click) or int(rc.ships[0]["hull_pct"]) != 100 or rc.cr != 700:
		scene.free()
		return "clicking solvent repair button failed: hull=%d cr=%d" % [int(rc.ships[0]["hull_pct"]), rc.cr]
	scene._refresh_readouts()
	if rep_bg.visible:
		scene.free()
		return "repair_bg should hide after hull reaches 100%"
	scene.free()
	return "ok"


func test_adaptive_meter_tracks_and_hull_icon_parity() -> String:
	var ships := [
		{"id": "s0", "hull_value_cr": 0, "archetype": "HAULER", "hull_pct": 85, "shield_pct": 80},
		{"id": "s1", "hull_value_cr": 0, "archetype": "INTERCEPTOR", "hull_pct": 20, "shield_pct": 15},
	]
	var scene := _scene(ships)
	var lp: M0Loop = scene.loop
	lp.set_tab(M0Loop.Tab.FLEET)
	var err: String = ""
	for pal in Palette.CHOICES:
		Palette.set_current(pal)
		for hull_idx in [0, 1]:
			lp.fleet_cursor = hull_idx
			scene._refresh_readouts()
			for si in [0, 1]:
				var bar: HudKit.Plate = scene._fleet["stats"][si]["bar"]
				var ratio: float = HudTheme.contrast(bar.bar_color, bar.fill)
				var min_want: float = 5.0 if pal != Palette.DEFAULT else HudTheme.MIN_GRAPHIC_CONTRAST
				if si == 0 and pal != Palette.DEFAULT and hull_idx == 0 and ratio < min_want:
					err = "%s healthy hull meter contrast %.2f < %.2f (bar=%s track=%s)" % [pal, ratio, min_want, bar.bar_color, bar.fill]
					break
				if ratio < HudTheme.MIN_GRAPHIC_CONTRAST:
					err = "%s hull=%d stat=%d meter contrast %.2f < 3.0 (bar=%s track=%s)" % [pal, hull_idx, si, ratio, bar.bar_color, bar.fill]
					break
			if err != "":
				break
		if err != "":
			break
	Palette.set_current(Palette.DEFAULT)
	if err != "":
		scene.free()
		return err

	# Verify vessel icon parity on selected hull card and map_state_sig invalidation.
	lp.fleet_cursor = 1
	scene._refresh_readouts()
	var d_icon: TextureRect = scene._fleet.get("d_icon") as TextureRect
	var want_tex: Texture2D = MapIcons.vessel_texture("INTERCEPTOR")
	var fp_rect := Rect2(Vector2.ZERO, scene.fleet_panel.size)
	if d_icon == null or not d_icon.visible or d_icon.texture != want_tex:
		scene.free()
		return "FleetDetailIcon missing or wrong texture for INTERCEPTOR"
	if not fp_rect.encloses(Rect2(d_icon.position, d_icon.size)):
		scene.free()
		return "FleetDetailIcon escapes FleetPanel bounds"
	var d_tag: HudKit.Plate = scene._fleet["d_tag"]
	if not fp_rect.encloses(Rect2(d_tag.position, d_tag.size)):
		scene.free()
		return "FleetDetailArch escapes FleetPanel bounds"

	var sig_before: Array = scene.map_view.map_state_sig(0, scene.controller, scene.hud, scene.market_modal, scene.fleet_panel, scene.ticker_panel, 1.0)
	scene.controller.ships[0]["archetype"] = "FREIGHTER"
	var sig_after: Array = scene.map_view.map_state_sig(0, scene.controller, scene.hud, scene.market_modal, scene.fleet_panel, scene.ticker_panel, 1.0)
	scene.free()
	if sig_before == sig_after:
		return "map_state_sig() did not invalidate when flagship archetype changed"
	return "ok"


func test_fleet_panel_wingman_model_cycle_and_bounty_ui() -> String:
	var scene := _scene()
	var rc: RunController = scene.controller
	var lp: M0Loop = scene.loop
	rc.cr = 35000
	rc.world = Barons.for_new_run()
	lp._attach_world()
	lp.set_tab(M0Loop.Tab.FLEET)
	scene._refresh_readouts()

	# Cycle through all 4 wingman models via wm_cycle_bg click.
	var cyc_bg: HudKit.Plate = scene._fleet["wm_cycle_bg"]
	var buy_lbl: Label = scene._fleet["wm_buy_lbl"]
	var click_cyc := InputEventMouseButton.new()
	click_cyc.button_index = MOUSE_BUTTON_LEFT
	click_cyc.pressed = true
	click_cyc.position = scene.fleet_panel.position + cyc_bg.position + cyc_bg.size * 0.5
	var seen_models: Array[String] = [lp.next_wingman_model()]
	for _i in 3:
		if not scene.handle_fleet_mouse_event(click_cyc):
			scene.free()
			return "clicking wm_cycle_bg failed"
		seen_models.append(lp.next_wingman_model())
	if seen_models != RunController.WINGMAN_MODEL_ORDER:
		scene.free()
		return "wingman cycle order mismatch: %s vs %s" % [str(seen_models), str(RunController.WINGMAN_MODEL_ORDER)]
	scene._refresh_readouts()
	if not buy_lbl.text.contains("5,000"):
		scene.free()
		return "expected courier_shuttle price 5,000 on wm_buy_lbl, got '%s'" % buy_lbl.text

	# Rival Privateer Bounty UI shows cost + heat and sponsors via click.
	var b_bg: HudKit.Plate = scene._fleet["bounty_bg"]
	var b_lbl: Label = scene._fleet["bounty_lbl"]
	var b_next_bg: HudKit.Plate = scene._fleet["bounty_next_bg"]
	if not b_bg.visible or not b_lbl.text.contains(str(Piracy.PRIV_COST)) or not b_lbl.text.contains("H"):
		scene.free()
		return "bounty button missing cost/heat warning: vis=%s text='%s'" % [str(b_bg.visible), b_lbl.text]
	var first_target: String = str(lp.rival_bounty_state()["fleet_id"])
	if b_next_bg.visible:
		var click_bn := InputEventMouseButton.new()
		click_bn.button_index = MOUSE_BUTTON_LEFT
		click_bn.pressed = true
		click_bn.position = scene.fleet_panel.position + b_next_bg.position + b_next_bg.size * 0.5
		if not scene.handle_fleet_mouse_event(click_bn) or str(lp.rival_bounty_state()["fleet_id"]) == first_target:
			scene.free()
			return "clicking bounty_next_bg failed to cycle target"
	scene._refresh_readouts()
	var target_id: String = str(lp.rival_bounty_state()["fleet_id"])
	var cr_before: int = rc.cr
	var click_b := InputEventMouseButton.new()
	click_b.button_index = MOUSE_BUTTON_LEFT
	click_b.pressed = true
	click_b.position = scene.fleet_panel.position + b_bg.position + b_bg.size * 0.5
	if not scene.handle_fleet_mouse_event(click_b):
		scene.free()
		return "clicking bounty_bg failed to sponsor bounty on %s (%s)" % [target_id, lp.voyage_ctrl.last_bounty_reason]
	if rc.cr != cr_before - Piracy.PRIV_COST or rc.world.bounty_on_fleet(target_id, rc.get_current_round()).is_empty():
		scene.free()
		return "bounty click did not deduct PRIV_COST or register contract on %s" % target_id
	scene._refresh_readouts()
	if not b_lbl.text.contains("ACTIVE"):
		scene.free()
		return "expected ACTIVE bounty label after sponsor, got '%s'" % b_lbl.text

	# Bounds check inside FleetPanel.
	var fp_rect := Rect2(Vector2.ZERO, scene.fleet_panel.size)
	for k in ["wm_buy_bg", "wm_cycle_bg", "bounty_bg", "bounty_next_bg"]:
		var pl: HudKit.Plate = scene._fleet[k]
		if pl.visible and not fp_rect.encloses(Rect2(pl.position, pl.size)):
			scene.free()
			return "%s escapes FleetPanel bounds: %s vs %s" % [k, str(Rect2(pl.position, pl.size)), str(fp_rect)]
	scene.free()
	return "ok"
