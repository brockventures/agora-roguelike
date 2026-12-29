extends RefCounted
## Unit tests for OrbitalHUD Bloomberg Terminal layout and telemetry controller (#21).

func test_init_defaults() -> String:
	var hud := OrbitalHUD.new()
	if hud.VIEWPORT_WIDTH != 1280.0 or hud.VIEWPORT_HEIGHT != 800.0:
		return "viewport bounds mismatch"
	if hud.active_station != "earth" or hud.active_commodity != "ORE":
		return "initial station or commodity mismatch"
	if hud.tactical_map == null or hud.gamepad_focus == null:
		return "child sub-models failed to instantiate"
	if hud.HEADER_RECT.size != Vector2(1280.0, 64.0):
		return "header rect size mismatch"
	if hud.TACTICAL_MAP_RECT.size != Vector2(880.0, 672.0):
		return "tactical map rect size mismatch"
	if hud.SIDEBAR_RECT.size != Vector2(400.0, 672.0):
		return "sidebar rect size mismatch"
	if hud.TICKER_RECT.size != Vector2(1280.0, 64.0):
		return "ticker rect size mismatch"
	if hud.galnet_headlines.size() != 3:
		return "default headlines count should be 3"
	# Check fallback constants without bound controller
	var h: Dictionary = hud.get_header_telemetry()
	if h["cr"] != Chapter11.FRESH_START_CR or h["total_debt"] != DoomsdayClock.DEFAULT_DEBT:
		return "fallback constants mismatch in unbound header"
	if h["interest_bps"] != DoomsdayClock.DEFAULT_INTEREST_RATE_BPS_PER_MINUTE or h["ticks_remaining"] != DoomsdayClock.DEFAULT_TOTAL_TICKS:
		return "fallback clock constants mismatch in unbound header"
	return "ok"

func test_station_and_commodity_cycling() -> String:
	var hud := OrbitalHUD.new()
	var station_signals: Array = []
	var commodity_signals: Array = []
	hud.station_changed.connect(func(s): station_signals.append(s))
	hud.commodity_changed.connect(func(c): commodity_signals.append(c))

	# Station forward cycle: earth -> luna -> mars -> ceres -> earth
	var s1 := hud.cycle_station(1)
	if s1 != "luna" or hud.active_station != "luna" or hud.tactical_map.selected_station != "luna":
		return "cycle_station forward failed on luna"
	var s2 := hud.cycle_station(1)
	if s2 != "mars":
		return "cycle_station forward failed on mars"
	var s3 := hud.cycle_station(1)
	if s3 != "ceres":
		return "cycle_station forward failed on ceres"
	var s4 := hud.cycle_station(1)
	if s4 != "earth":
		return "cycle_station forward wrap to earth failed"

	# Station backward cycle
	var s_prev := hud.cycle_station(-1)
	if s_prev != "ceres":
		return "cycle_station backward wrap to ceres failed"

	# Commodity forward cycle: Transit.COMMODITIES is ["FRAG", "FUEL", "FOOD", "ORE", "MACHINERY"]
	# Initial is ORE (idx 3) -> MACHINERY (idx 4) -> FRAG (idx 0) -> FUEL (idx 1)
	var c1 := hud.cycle_commodity(1)
	if c1 != "MACHINERY" or hud.active_commodity != "MACHINERY":
		return "cycle_commodity forward failed on MACHINERY"
	var c2 := hud.cycle_commodity(1)
	if c2 != "FRAG":
		return "cycle_commodity forward wrap failed on FRAG"
	var c3 := hud.cycle_commodity(1)
	if c3 != "FUEL":
		return "cycle_commodity forward failed on FUEL"

	# Commodity backward cycle: FUEL (idx 1) -> FRAG (idx 0)
	var c_back := hud.cycle_commodity(-1)
	if c_back != "FRAG":
		return "cycle_commodity backward failed"

	# Direct set and unknown rejection checks (Marvin review)
	if hud.set_commodity("WATER"):
		return "set_commodity should reject unknown commodity WATER"
	if hud.active_commodity == "WATER":
		return "active_commodity should not accept WATER"
	if not hud.set_commodity("BANANA") or hud.active_commodity != "FRAG":
		return "set_commodity should normalize BANANA to FRAG"
	if hud.set_commodity("BANANAS"):
		return "set_commodity should reject removed legacy BANANAS alias"
	var water_hud := OrbitalHUD.new(null, "earth", "WATER")
	if water_hud.active_commodity == "WATER":
		return "OrbitalHUD._init should reject initial commodity WATER"

	return "ok"

func test_header_telemetry_controller_binding() -> String:
	# Test with compounding interest and burn, ensuring solvency (CR > total debt)
	var d := DoomsdayClock.new(36000, 10000, 10, 500)
	d.accrued_burn = 250
	d.accrued_interest = 150
	var rc := RunController.new(null, 100, d, {}, 60)
	rc.cr = 20000
	var hud := OrbitalHUD.new(rc)

	var h: Dictionary = hud.get_header_telemetry()
	if h["cr"] != 20000:
		return "cr mismatch in header"
	if h["total_debt"] != 10400 or h["total_debt"] != d.get_total_debt():
		return "total_debt mismatch: expected 10400, got %d" % h["total_debt"]
	if h["principal_debt"] != 10000:
		return "principal_debt mismatch"
	if h["current_round"] != 0 or h["stage_name"] != "NORMAL":
		return "round or stage mismatch"

	# Advance 30 sub-ticks at 1/60s step -> round 0, 0.5 progress
	for i in 30:
		rc.advance(1.0 / 60.0)

	var h_mid: Dictionary = hud.get_header_telemetry()
	if absf(float(h_mid["round_progress"]) - 0.5) > 0.05:
		return "round progress mismatch: %f" % float(h_mid["round_progress"])

	# Advance 30 more -> round 1
	for i in 30:
		rc.advance(1.0 / 60.0)

	var h_r1: Dictionary = hud.get_header_telemetry()
	if h_r1["current_round"] != 1:
		return "round 1 advance failed"

	return "ok"

func test_sidebar_and_order_book_ladder() -> String:
	var d := DoomsdayClock.new(36000, 0, 0, 0)
	var rc := RunController.new(null, 1, d)
	rc.cargo = {"ORE": 50, "FOOD": 12}
	var hud := OrbitalHUD.new(rc, "ceres", "ORE")

	var side: Dictionary = hud.get_sidebar_telemetry()
	if side["station"] != "ceres" or side["commodity"] != "ORE":
		return "sidebar station/commodity mismatch"
	if side["cargo_held"] != 50:
		return "cargo_held mismatch for ORE: %d" % side["cargo_held"]

	var quote: Dictionary = side["market_quote"]
	if bool(quote["is_perishable"]):
		return "ORE should not be perishable"

	# Switch to FOOD and verify perishable flag
	hud.set_commodity("FOOD")
	var food_quote: Dictionary = hud.get_market_quote()
	if not bool(food_quote["is_perishable"]):
		return "FOOD must be perishable via Transit.is_perishable"

	var ladder: Dictionary = side["order_book_ladder"]
	if not ladder.has("synthetic") or not bool(ladder["synthetic"]):
		return "order book ladder must be explicitly flagged synthetic: true"

	var bids: Array = ladder["bids"]
	var asks: Array = ladder["asks"]
	if bids.size() != 5 or asks.size() != 5:
		return "order book ladder size mismatch"

	var best_b: float = ladder["best_bid"]
	var best_a: float = ladder["best_ask"]
	var mid: float = ladder["mid_price"]
	var spread: float = ladder["spread"]

	if best_b >= best_a:
		return "best bid must be strictly less than best ask"
	if mid <= best_b or mid >= best_a:
		return "mid price must be between best bid and best ask"
	if absf(spread - (best_a - best_b)) > 0.01:
		return "spread calculation mismatch"

	# Check descending bid order and ascending ask order
	for i in range(1, 5):
		if float(bids[i]["price"]) >= float(bids[i - 1]["price"]):
			return "bids must be sorted descending"
		if float(asks[i]["price"]) <= float(asks[i - 1]["price"]):
			return "asks must be sorted ascending"

	return "ok"

func test_modal_overlay_routing() -> String:
	var hud := OrbitalHUD.new()
	var toggle_events: Array = []
	hud.trading_overlay_toggled.connect(func(v): toggle_events.append(v))

	if hud.is_trading_overlay_open():
		return "overlay should initially be closed"

	if not hud.open_trading_overlay():
		return "open_trading_overlay failed"
	if not hud.is_trading_overlay_open():
		return "overlay state should be open"

	hud.close_trading_overlay()
	if hud.is_trading_overlay_open():
		return "close_trading_overlay failed"

	# Toggle open then close
	var is_now_open := hud.toggle_trading_overlay()
	if not is_now_open or not hud.is_trading_overlay_open():
		return "toggle to open failed"

	var is_now_closed := hud.toggle_trading_overlay()
	if is_now_closed or hud.is_trading_overlay_open():
		return "toggle to close failed"

	if toggle_events != [true, false, true, false]:
		return "toggle events sequence mismatch: %s" % str(toggle_events)

	return "ok"

func test_galnet_ticker_stream() -> String:
	var hud := OrbitalHUD.new()
	var emitted: Array = []
	hud.headline_emitted.connect(func(h): emitted.append(h))

	var item: Dictionary = hud.post_headline("SOLAR FLARE DETECTED: CME intercepting Mars corridor.", "HAZARD", "WARNING")
	if item["category"] != "HAZARD" or item["severity"] != "WARNING":
		return "headline payload mismatch"
	if emitted.size() != 1:
		return "headline signal failed to emit"

	# Test FIFO cap (max 20)
	for i in 25:
		hud.post_headline("Tick headline %d" % i)

	if hud.galnet_headlines.size() > 20:
		return "galnet headlines exceeded 20 item cap: %d" % hud.galnet_headlines.size()

	var recent: Array = hud.get_recent_headlines(3)
	if recent.size() != 3:
		return "get_recent_headlines slice mismatch"

	return "ok"

func test_controller_event_reactions() -> String:
	var d := DoomsdayClock.new(36000, 10000, 10, 500)
	var rc := RunController.new(null, 100, d)
	var hud := OrbitalHUD.new(rc)

	var alerts: Array = []
	hud.emergency_alert.connect(func(a): alerts.append(a))

	# Trigger insolvency interrupt with canonical Chapter 11 assessment shape
	rc.bankruptcy_pending.emit({"insolvent": true, "total_debt": 50000, "shortfall": 2500})
	if alerts.size() != 1 or not alerts[0].begins_with("CHAPTER 11"):
		return "insolvency alert failed to forward"
	if not "Shortfall: 2500 CR" in alerts[0] or not "Total Debt: 50000 CR" in alerts[0]:
		return "insolvency alert missing shortfall or total_debt: %s" % alerts[0]

	# Trigger collapse
	rc.run_collapsed.emit()
	if alerts.size() != 2 or alerts[1] != "COLLAPSE":
		return "collapse alert failed to forward"

	return "ok"

func test_sim_speed_and_pause_controls() -> String:
	var d := DoomsdayClock.new(36000, 0, 0, 0)
	var rc := RunController.new(null, 1, d)
	var hud := OrbitalHUD.new(rc)

	# Initial pause state: running
	var h: Dictionary = hud.get_header_telemetry()
	if bool(h["is_paused"]):
		return "clock should initially be unpaused"

	var p1 := hud.toggle_pause()
	var h1: Dictionary = hud.get_header_telemetry()
	if not p1 or not bool(h1["is_paused"]):
		return "toggle_pause to paused failed"

	var p2 := hud.toggle_pause()
	var h2: Dictionary = hud.get_header_telemetry()
	if p2 or bool(h2["is_paused"]):
		return "toggle_pause to resume failed"

	# Speed cycling 1 -> 2 -> 5 -> 1
	var sp1 := hud.cycle_sim_speed()
	var hs1: Dictionary = hud.get_header_telemetry()
	if sp1 != 2 or hs1["sim_speed"] != 2:
		return "sim speed cycle to 2 failed"

	var sp2 := hud.cycle_sim_speed()
	var hs2: Dictionary = hud.get_header_telemetry()
	if sp2 != 5 or hs2["sim_speed"] != 5:
		return "sim speed cycle to 5 failed"

	var sp3 := hud.cycle_sim_speed()
	var hs3: Dictionary = hud.get_header_telemetry()
	if sp3 != 1 or hs3["sim_speed"] != 1:
		return "sim speed cycle wrap to 1 failed"

	return "ok"

func test_to_dict_serialization() -> String:
	var d := DoomsdayClock.new(36000, 20000, 10, 500)
	var rc := RunController.new(null, 10, d)
	var hud := OrbitalHUD.new(rc, "mars", "FOOD")
	hud.open_trading_overlay()

	var snap: Dictionary = hud.to_dict()
	if snap["viewport"] != [1280.0, 800.0]:
		return "viewport mismatch in snapshot"
	if snap["active_station"] != "mars" or snap["active_commodity"] != "FOOD":
		return "active station or commodity mismatch in snapshot"
	if not bool(snap["is_trading_overlay_open"]):
		return "trading overlay open flag mismatch"
	if not snap.has("panels") or not snap.has("header") or not snap.has("sidebar"):
		return "missing top-level dictionary keys"
	if not snap.has("tactical_map") or not snap.has("gamepad_focus"):
		return "missing child component dictionary keys"
	if snap.has("trading_overlay") or snap.has("vector_orrery") or snap.has("crt_preset"):
		return "removed HUD v1 keys leaked into OrbitalHUD.to_dict(): %s" % str(snap.keys())

	return "ok"


func test_best_route_edge_respects_cme_fog_and_staleness() -> String:
	var rc := RunController.new(null, 42)
	rc.docked_at = "earth"
	var mkt := StationMarket.new(["earth", "mars", "ceres"])
	var hud := OrbitalHUD.new(rc, "earth", "ORE")
	hud.set_market(mkt)
	# Ensure Mars book is seen cleanly at round 0.
	var mars_ore: Dictionary = mkt.ladder("mars", "ORE", 1)
	hud.record_seen_quote("mars", "ORE", float(mars_ore["best_bid"]), float(mars_ore["best_ask"]), 0)
	var live_edge: Dictionary = hud.best_route_edge("mars")
	if not bool(live_edge.get("ok", false)) or bool(live_edge.get("cme_fog", true)):
		return "expected live mars route edge when CME inactive: %s" % str(live_edge)

	# Activate CME relay blackout, inject a huge bait bid into Mars live ORE book.
	var mars_book: OrderBook = mkt.books[StationMarket.book_key("mars", "ORE")]
	mars_book.bids.clear()
	mars_book.bids.append(Order.new("1", "bait", "ORE", "bid", 10, 999))
	hud.cme_active_override = true
	rc.sim_clock.total_ticks = 3 * rc.ticks_per_round
	var fog_edge: Dictionary = hud.best_route_edge("mars")
	if not bool(fog_edge.get("ok", false)) or not bool(fog_edge.get("stale", false)) or not bool(fog_edge.get("cme_fog", false)):
		return "CME fog edge must mark stale and cme_fog: %s" % str(fog_edge)
	if int(fog_edge.get("seen_round", -1)) != 0 or int(fog_edge.get("age_rounds", 0)) != 3:
		return "CME fog edge staleness metadata wrong: %s" % str(fog_edge)
	if float(fog_edge.get("sell_px", 0.0)) >= 900.0:
		return "CME fog leaked live remote price 999 into route edge: %s" % str(fog_edge)

	# Clearing all last-seen Mars quotes under CME fog must return CME_FOG (no leak).
	for com in Transit.COMMODITIES:
		hud._last_seen_quotes.erase(StationMarket.book_key("mars", com))
	var blind_edge: Dictionary = hud.best_route_edge("mars")
	if bool(blind_edge.get("ok", true)) or not bool(blind_edge.get("cme_fog", false)) or str(blind_edge.get("reason", "")) != "CME_FOG":
		return "unseen CME-blinded station must fail with CME_FOG: %s" % str(blind_edge)

	# Hardened comms bypasses CME blackout.
	hud.hardened_comm_override = true
	var bypass_edge: Dictionary = hud.best_route_edge("mars")
	if not bool(bypass_edge.get("ok", false)) or bool(bypass_edge.get("cme_fog", true)) or str(bypass_edge.get("commodity", "")) != "ORE":
		return "hardened comm must bypass CME fog: %s" % str(bypass_edge)
	return "ok"


func test_reset_for_new_run_clears_state_and_reseeds_headlines() -> String:
	var rc := RunController.new(null, 55)
	var hud := OrbitalHUD.new(rc)
	hud.active_lane = "secret_lane"
	hud.post_headline("STALE_LINE", "HAZARD", "WARNING")
	hud.advance_ticker(4.0)
	hud._last_mid["earth:ORE"] = 123.0
	hud._ladder_cache_key = ["stale"]
	hud._ladder_cache = {"stale": true}
	hud.reset_for_new_run()
	if hud.active_lane != "":
		return "active_lane not cleared: %s" % hud.active_lane
	if not hud._ticker_clock.is_empty():
		return "_ticker_clock not cleared: %s" % str(hud._ticker_clock)
	if not hud._last_mid.is_empty():
		return "_last_mid not cleared: %s" % str(hud._last_mid)
	if not hud._ladder_cache_key.is_empty() or not hud._ladder_cache.is_empty():
		return "ladder cache not cleared"
	if hud.galnet_headlines.size() != 3 or hud._headline_seq != 3:
		return "expected 3 re-seeded default headlines with seq=3, got count=%d seq=%d" % [hud.galnet_headlines.size(), hud._headline_seq]
	for item in hud.galnet_headlines:
		if str(item.get("text", "")) == "STALE_LINE":
			return "stale headline remained after reset_for_new_run()"
	return "ok"


func test_hud_telemetry_standalone_contract() -> String:
	var tel := HudTelemetry.new()
	var lad1: Dictionary = tel.get_order_book_ladder(null, 1, "earth", "ORE", 5)
	if not bool(lad1.get("synthetic", false)) or (lad1["bids"] as Array).size() != 5:
		return "standalone HudTelemetry synthetic ladder mismatch: %s" % str(lad1)
	if not bool(tel.to_dict()["ladder_cached"]):
		return "expected ladder_cached=true after query"
	var lad2: Dictionary = tel.get_order_book_ladder(null, 1, "earth", "ORE", 5)
	if lad1 != lad2:
		return "cached ladder mismatch"
	tel.clear_ladder_cache()
	if bool(tel.to_dict()["ladder_cached"]):
		return "expected ladder_cached=false after clear_ladder_cache()"
	if HudTelemetry.stage_to_name(DoomsdayClock.Stage.IMMINENT) != "IMMINENT":
		return "stage_to_name mismatch for IMMINENT"
	if HudTelemetry.normalize_commodity("BANANA") != "FRAG" or HudTelemetry.normalize_commodity("WATER") != "":
		return "normalize_commodity mismatch"
	return "ok"
