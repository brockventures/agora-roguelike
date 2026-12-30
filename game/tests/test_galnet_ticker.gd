extends RefCounted
## Tests for the live GalNet ticker feed and the market modal geometry (part of #20).

func _hud_with_market() -> OrbitalHUD:
	var rc := RunController.new(null, 84)
	var hud := OrbitalHUD.new(rc)
	hud.market = StationMarket.new()
	return hud


func _has_line(hud: OrbitalHUD, category: String, needle: String) -> bool:
	for h in hud.galnet_headlines:
		if h["category"] == category and needle in str(h["text"]):
			return true
	return false


func test_modal_rect_is_inside_map_panel_and_clear_of_sidebar() -> String:
	var m: Rect2 = OrbitalHUD.MODAL_OVERLAY_RECT
	if not OrbitalHUD.TACTICAL_MAP_RECT.encloses(m):
		return "modal %s not enclosed by map panel %s" % [str(m), str(OrbitalHUD.TACTICAL_MAP_RECT)]
	if m.intersects(OrbitalHUD.SIDEBAR_RECT):
		return "modal %s intersects sidebar %s" % [str(m), str(OrbitalHUD.SIDEBAR_RECT)]
	if m.intersects(OrbitalHUD.TICKER_RECT) or m.intersects(OrbitalHUD.HEADER_RECT):
		return "modal overlaps header or ticker"
	var inset: float = minf(m.position.x - OrbitalHUD.TACTICAL_MAP_RECT.position.x, OrbitalHUD.TACTICAL_MAP_RECT.end.x - m.end.x)
	if inset < 16.0:
		return "modal margin %f too tight" % inset
	return "ok"


func test_hazard_event_produces_ticker_line() -> String:
	var hud := _hud_with_market()
	var haz := Hazards.new([1.0, 1.0], null, null, 3)
	hud.bind_hazards(haz)
	haz.record("t1", "player", 4, 2, 5, "ORE", "storm on the route: arrival 2 rounds late; hull breach: 5 of 40 units lost")
	if not _has_line(hud, "HAZARD", "storm on the route"):
		return "hazard record did not reach the ticker"
	if hud.galnet_headlines[0]["severity"] != "WARNING":
		return "loss hazard should be a WARNING"
	return "ok"


func test_piracy_events_produce_ticker_lines() -> String:
	var hud := _hud_with_market()
	var desk := Piracy.new([1.0, 1.0], null, null, 9)
	hud.bind_piracy(desk)
	desk.raid_demanded.emit({"ransom": 450, "agent_id": "player", "origin": "earth", "destination": "mars", "commodity": "ORE"})
	if not _has_line(hud, "PIRACY", "demand 450 CR"):
		return "raid demand missing from ticker"
	if hud.galnet_headlines[0]["severity"] != "CRITICAL":
		return "demand should be CRITICAL"
	desk.raid_resolved.emit({"status": "paid", "agent_id": "player", "cr_taken": 450})
	if not _has_line(hud, "PIRACY", "paid 450 CR"):
		return "raid resolution missing from ticker"
	return "ok"


func test_transit_event_produces_ticker_lines() -> String:
	var hud := _hud_with_market()
	hud.post_transit_event("departed", "earth", "mars", "ore", 12, 3)
	if not _has_line(hud, "TRANSIT", "ETA 3 rounds"):
		return "departure missing from ticker"
	hud.post_transit_event("arrived", "earth", "mars", "ORE", 12)
	if not _has_line(hud, "TRANSIT", "docked at"):
		return "arrival missing from ticker"
	return "ok"


func test_fill_and_market_move_produce_ticker_lines() -> String:
	var hud := OrbitalHUD.new(RunController.new(null, 84))
	var lp := M0Loop.new(hud)
	lp.set_tab(M0Loop.Tab.MARKET)
	var before: int = hud.galnet_headlines.size()
	hud.gamepad_focus.set_quantity(3)
	if not lp.dispatch_action(M0Loop.ACT_SUBMIT):
		return "fill failed: %s" % hud.gamepad_focus.last_rejection_reason
	if not _has_line(hud, "MARKET", "FILL: BUY 3 ORE"):
		return "fill missing from ticker"
	# Wiping out the whole ask side moves the mid by well over the threshold.
	var m: StationMarket = hud.market
	var asks: Array = m.ladder("earth", "ORE", 5)["asks"]
	var total: int = 0
	for a in asks:
		total += int(a["quantity"])
	m.execute("earth", "ORE", "BUY", total - 3, 100000.0)
	if not _has_line(hud, "MARKET", "MOVE: ORE"):
		return "large book move missing from ticker"
	if hud.galnet_headlines.size() <= before:
		return "history did not grow"
	return "ok"


func test_refinancing_stage_and_insolvency_still_post() -> String:
	var d := DoomsdayClock.new(36000, 10000, 10, 500)
	var rc := RunController.new(null, 100, d)
	var hud := OrbitalHUD.new(rc)
	rc.round_advanced.emit(4)
	rc.bankruptcy_pending.emit({"insolvent": true, "total_debt": 5, "shortfall": 2})
	rc.run_collapsed.emit()
	if not _has_line(hud, "DEBT", "QUARTERLY REFINANCING") or not _has_line(hud, "INSOLVENCY", "CHAPTER 11") or not _has_line(hud, "COLLAPSE", "SOVEREIGN DEFAULT"):
		return "controller events missing from ticker"
	return "ok"


func test_history_is_bounded_and_newest_first() -> String:
	var hud := OrbitalHUD.new()
	for i in 60:
		hud.post_headline("event %d" % i)
	if hud.galnet_headlines.size() != OrbitalHUD.HEADLINE_HISTORY_MAX:
		return "history size %d, expected %d" % [hud.galnet_headlines.size(), OrbitalHUD.HEADLINE_HISTORY_MAX]
	if hud.galnet_headlines[0]["text"] != "event 59":
		return "newest headline is not first"
	var lines: Array = hud.get_ticker_lines()
	if lines.size() != OrbitalHUD.TICKER_VISIBLE_LINES or not "event 59" in lines[0]["text"]:
		return "ticker did not show the newest lines"
	if hud._ticker_clock.size() > OrbitalHUD.TICKER_VISIBLE_LINES:
		return "marquee clocks leaked for dropped headlines: %d" % hud._ticker_clock.size()
	return "ok"


func test_long_lines_scroll_and_short_lines_do_not() -> String:
	var hud := OrbitalHUD.new()
	hud.post_headline("short")
	hud.post_headline("LONG ".repeat(80))
	var l0: Array = hud.get_ticker_lines()
	if not bool(l0[0]["overflow"]) or bool(l0[1]["overflow"]):
		return "overflow flags wrong: %s" % str(l0)
	if float(l0[0]["offset"]) != 0.0:
		return "line should start unscrolled"
	hud.advance_ticker(OrbitalHUD.TICKER_DWELL_SECONDS + 2.0)
	var l1: Array = hud.get_ticker_lines()
	if float(l1[0]["offset"]) <= 0.0:
		return "long line offset did not advance"
	if float(l1[1]["offset"]) != 0.0:
		return "short line must not scroll"
	var travel: float = float(l1[0]["width"]) - OrbitalHUD.TICKER_VIEW_WIDTH + OrbitalHUD.TICKER_SCROLL_GAP
	hud.advance_ticker(1000.0)
	for i in 40:
		hud.advance_ticker(0.37)
		if float(hud.get_ticker_lines()[0]["offset"]) > travel + 0.001:
			return "offset exceeded travel"
	return "ok"


func test_real_font_measure_is_honoured() -> String:
	var hud := OrbitalHUD.new()
	hud.post_headline("x")
	var wide := func(_t: String) -> float: return 5000.0
	var lines: Array = hud.get_ticker_lines(wide)
	if not bool(lines[0]["overflow"]):
		return "measure callable ignored"
	return "ok"


func test_main_scene_ticker_labels_follow_the_feed() -> String:
	var scene = load("res://scenes/main.tscn").instantiate()
	scene.initialize_systems(RunController.new(null, 84))
	scene._resolve_child_nodes()
	scene._build_readouts()
	scene.hud.post_headline("LONG ".repeat(120), "HAZARD", "WARNING")
	scene.hud.advance_ticker(OrbitalHUD.TICKER_DWELL_SECONDS + 3.0)
	scene._refresh_readouts()
	var ok_text: bool = scene.ticker_labels.size() == OrbitalHUD.TICKER_VISIBLE_LINES and (scene.ticker_chips[0] as HudKit.Plate).get_meta("text").text.begins_with("HAZARD") and scene.ticker_labels[0].text.begins_with("LONG")
	var moved: bool = scene.ticker_labels[0].position.x < 0.0
	var modal_ok: bool = scene.market_modal.position == HudLayout.BOARD_RECT.position and scene.market_modal.size == HudLayout.BOARD_RECT.size
	scene.free()
	if not ok_text:
		return "ticker labels not populated"
	if not moved:
		return "ticker label did not scroll"
	if not modal_ok:
		return "market modal does not use HudLayout.BOARD_RECT"
	return "ok"


func test_rival_raid_redacts_untraced_sponsor_and_announces_traced() -> String:
	Loc.set_locale(Loc.LOCALE_EN)
	var rc := RunController.new(null, 84)
	rc.world = Barons.for_new_run()
	var hud := OrbitalHUD.new(rc)
	var sponsor_name: String = Loc.maker_name("blackwater_lines")

	# Untraced ransom raid: anonymous HL_RAID_PAID, no sponsor leaked, no traced line.
	hud.galnet_headlines.clear()
	GalnetFeed.post_rival_headline(hud, rc, {"kind": "rival_raid", "fleet": "blackwater_lines", "ransom": 500, "qty_taken": 0, "commodity": "ORE", "traced": 0})
	if hud.galnet_headlines.size() != 1:
		return "expected 1 headline for untraced ransom raid, got %d" % hud.galnet_headlines.size()
	var h0: Dictionary = hud.galnet_headlines[0]
	var t0: String = hud.headline_text(h0)
	if str(h0.get("key", "")) != "HL_RAID_PAID" or t0.contains(sponsor_name) or t0.to_lower().contains("blackwater"):
		return "untraced ransom raid leaked sponsor or used wrong key: %s (%s)" % [t0, str(h0.get("key", ""))]

	# Untraced seizure raid: anonymous HL_RAID_TAKEN, no sponsor leaked.
	hud.galnet_headlines.clear()
	GalnetFeed.post_rival_headline(hud, rc, {"kind": "rival_raid", "fleet": "blackwater_lines", "ransom": 0, "qty_taken": 12, "commodity": "ORE", "traced": 0})
	if hud.galnet_headlines.size() != 1:
		return "expected 1 headline for untraced seizure raid, got %d" % hud.galnet_headlines.size()
	var h1: Dictionary = hud.galnet_headlines[0]
	var t1: String = hud.headline_text(h1)
	if str(h1.get("key", "")) != "HL_RAID_TAKEN" or t1.contains(sponsor_name) or t1.to_lower().contains("blackwater"):
		return "untraced seizure raid leaked sponsor or used wrong key: %s (%s)" % [t1, str(h1.get("key", ""))]

	# Newly traced raid (with rounds): named raid headline + HL_RIVAL_BOUNTY_TRACED.
	hud.galnet_headlines.clear()
	GalnetFeed.post_rival_headline(hud, rc, {"kind": "rival_raid", "fleet": "blackwater_lines", "ransom": 500, "qty_taken": 0, "commodity": "ORE", "traced": 1, "rounds": 12})
	if hud.galnet_headlines.size() != 2:
		return "expected 2 headlines (raid + traced) for newly traced raid, got %d" % hud.galnet_headlines.size()
	var traced_text: String = hud.headline_text(hud.galnet_headlines[0])
	var raid_text: String = hud.headline_text(hud.galnet_headlines[1])
	if str(hud.galnet_headlines[0].get("key", "")) != "HL_RIVAL_BOUNTY_TRACED":
		return "expected HL_RIVAL_BOUNTY_TRACED first (newest), got %s" % str(hud.galnet_headlines[0])
	if not traced_text.contains(sponsor_name) or not traced_text.contains("12"):
		return "traced headline missing sponsor or rounds: %s" % traced_text
	if not raid_text.contains(sponsor_name) or not raid_text.contains("500 CR"):
		return "traced raid headline missing sponsor or ransom: %s" % raid_text

	# Already-traced raid (no rounds): named raid headline without duplicate traced announcement.
	hud.galnet_headlines.clear()
	GalnetFeed.post_rival_headline(hud, rc, {"kind": "rival_raid", "fleet": "blackwater_lines", "ransom": 500, "qty_taken": 0, "commodity": "ORE", "traced": 1})
	var already_text: String = hud.headline_text(hud.galnet_headlines[0]) if not hud.galnet_headlines.is_empty() else ""
	if hud.galnet_headlines.size() != 1 or not already_text.contains(sponsor_name) or not already_text.contains("500 CR"):
		return "expected single named raid headline on already-traced raid, got %s" % str(hud.galnet_headlines)
	return "ok"


func test_galnet_ticker_standalone_contract() -> String:
	var ticker := GalnetTicker.new()
	if ticker.headlines.size() != 3:
		return "expected 3 seeded headlines on standalone GalnetTicker, got %d" % ticker.headlines.size()
	var emitted: Array = []
	ticker.headline_emitted.connect(func(h): emitted.append(h))
	ticker.post_headline("DIRECT TEST", "MARKET", "INFO")
	if emitted.size() != 1 or ticker.headlines[0]["text"] != "DIRECT TEST":
		return "standalone GalnetTicker failed to emit/store headline"
	ticker.advance_ticker(GalnetTicker.TICKER_DWELL_SECONDS + 1.0)
	var snap: Dictionary = ticker.to_dict()
	if int(snap["headlines_count"]) != 4 or int(snap["clocks_count"]) != GalnetTicker.TICKER_VISIBLE_LINES:
		return "standalone GalnetTicker.to_dict() mismatch: %s" % str(snap)
	ticker.reset()
	var reset_snap: Dictionary = ticker.to_dict()
	if int(reset_snap["headlines_count"]) != 3 or int(reset_snap["headline_seq"]) != 3 or int(reset_snap["clocks_count"]) != 0:
		return "standalone GalnetTicker.reset() mismatch: %s" % str(reset_snap)
	return "ok"


func test_ticker_marquee_quantizes_at_12fps_and_resets_position() -> String:
	var scene = load("res://scenes/main.tscn").instantiate()
	scene.initialize_systems(RunController.new(null, 84))
	scene._resolve_child_nodes()
	scene._build_readouts()
	scene.hud.post_headline("LONG ".repeat(120), "MARKET", "INFO")
	var seq: int = int(scene.hud.galnet_headlines[0]["seq"])
	scene.hud._ticker_clock[seq] = OrbitalHUD.TICKER_DWELL_SECONDS + HudMotion.STEP_S * 2.1
	scene._refresh_readouts()
	var x_a: float = scene.ticker_labels[0].position.x
	scene.hud._ticker_clock[seq] = OrbitalHUD.TICKER_DWELL_SECONDS + HudMotion.STEP_S * 2.9
	scene._refresh_readouts()
	var x_b: float = scene.ticker_labels[0].position.x
	scene.hud._ticker_clock[seq] = OrbitalHUD.TICKER_DWELL_SECONDS + HudMotion.STEP_S * 3.1
	scene._refresh_readouts()
	var x_c: float = scene.ticker_labels[0].position.x
	scene.chrome_view.reset_marquee_positions()
	var x_reset: float = scene.ticker_labels[0].position.x
	scene.free()
	if not is_equal_approx(x_a, x_b) or is_equal_approx(x_b, x_c):
		return "ticker marquee did not quantize to 12 FPS (x_a=%.3f x_b=%.3f x_c=%.3f)" % [x_a, x_b, x_c]
	if x_reset != 0.0:
		return "reset_marquee_positions() did not snap ticker label back to 0.0 (got %.3f)" % x_reset
	return "ok"
