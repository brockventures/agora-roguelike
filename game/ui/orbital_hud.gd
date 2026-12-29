class_name OrbitalHUD
extends RefCounted
## 1280x800 Orbital Bloomberg Terminal HUD Controller for Agora Roguelike (#21).
##
## Dense, responsive HUD architecture targeting native Steam Deck 1280x800 resolution:
## - Header Bar: Doomsday Clock countdown gauge, run stage indicator, CR balance, and sim pace.
## - Tactical Map Center: Sol astrodynamics projection, planetary orbits, and shipping corridors.
## - Right Market Sidebar: Order book depth ladder, commodity quotes, and cargo inventory.
## - Bottom Ticker: GalNet market intelligence, hazard warnings, and fleet transit ETA log.
## - Floating Modal: Tracks trading overlay open state for the Market quote board.
##
## Binds to RunController (#10) and SolTacticalMap (#21 PR 1).

signal station_changed(station_id: String)
signal lane_changed(lane_id: String)
signal commodity_changed(commodity_id: String)
signal trading_overlay_toggled(is_open: bool)
signal headline_emitted(headline: Dictionary)
signal emergency_alert(reason: String)

## Native Steam Deck viewport geometry.
const VIEWPORT_WIDTH: float = 1280.0
const VIEWPORT_HEIGHT: float = 800.0
const VIEWPORT_SIZE: Vector2 = Vector2(VIEWPORT_WIDTH, VIEWPORT_HEIGHT)

## The tactical map's model space (the sim-facing projection SolTacticalMap and its tests
## pin). The on-screen HUD v3 layout lives in HudLayout; Main maps this space onto it.
## Panel layouts in 1280x800 model space.
const HEADER_RECT: Rect2 = Rect2(0.0, 0.0, 1280.0, 64.0)
const TACTICAL_MAP_RECT: Rect2 = Rect2(0.0, 64.0, 880.0, 672.0)
const SIDEBAR_RECT: Rect2 = Rect2(880.0, 64.0, 400.0, 672.0)
const TICKER_RECT: Rect2 = Rect2(0.0, 736.0, 1280.0, 64.0)
## The market modal lives inside the tactical map panel (never over the
## sidebar's order-book ladder), inset 24 px left/right and 32 px top/bottom.
const MODAL_OVERLAY_RECT: Rect2 = Rect2(24.0, 96.0, 832.0, 608.0)

## GalNet ticker feed: bounded history, lines visible at once, marquee tuning.
const HEADLINE_HISTORY_MAX: int = 20
const TICKER_VISIBLE_LINES: int = 2
const TICKER_VIEW_WIDTH: float = 1248.0
const TICKER_SCROLL_SPEED: float = 60.0
const TICKER_DWELL_SECONDS: float = 1.5
const TICKER_SCROLL_GAP: float = 32.0
## Rough glyph width used when no real font measure is supplied (headless).
const TICKER_FALLBACK_CHAR_WIDTH: float = 9.0
## A book's mid price must move by at least this fraction to be reported.
const MARKET_MOVE_THRESHOLD: float = 0.02

## Supported commodities for cycling, canonical from Transit.
const COMMODITIES: Array[String] = Transit.COMMODITIES

var controller: RunController = null
var tactical_map: SolTacticalMap = null
var gamepad_focus: GamepadFocus = null
var tactile_audio: TactileAudio = null
var _trading_overlay_open: bool = false
## Resting books for the stations that trade live (Earth, Mars). Null or a
## station without a book falls back to the synthetic ladder below.
var market: StationMarket = null:
	set = set_market

var active_station: String = "earth"
## The smuggle lane picked to `active_station` ("" for the ordinary lane). Only the LT/RT
## station list sets it (cycle_station): it adds one entry per smuggle lane leaving the dock.
var active_lane: String = ""
var active_commodity: String = "ORE"
var galnet_headlines: Array = []
var _crisis_deck: CrisisDeck = null
var order_book_depth_levels: int = 5

## Ticker marquee clocks keyed by headline seq (seconds since the line appeared).
var _ticker_clock: Dictionary = {}
var _headline_seq: int = 0
var _last_mid: Dictionary = {}
var _last_seen_quotes: Dictionary = {}
var cme_active_override: bool = false
var hardened_comm_override: bool = false
var _market_version: int = 0
var _ladder_cache_key: Array = []
var _ladder_cache: Dictionary = {}
var _focus_executed_callable: Callable
var _hazards: Hazards = null
var _piracy: Piracy = null

## Controller signal callables for clean unbinding.
var _round_callable: Callable
var _bankruptcy_callable: Callable
var _stage_callable: Callable
var _collapsed_callable: Callable

func _init(p_controller: RunController = null, p_station: String = "earth", p_commodity: String = "ORE") -> void:
	if Transit.STATIONS.has(p_station.to_lower()):
		active_station = p_station.to_lower()
	var norm_c: String = _normalize_commodity(p_commodity)
	if not norm_c.is_empty():
		active_commodity = norm_c

	# Initialize child sub-models
	tactical_map = SolTacticalMap.new(p_controller)
	tactical_map.select_station(active_station)
	gamepad_focus = GamepadFocus.new(self)
	_focus_executed_callable = Callable(self, "_on_order_executed")
	gamepad_focus.order_executed.connect(_focus_executed_callable)
	tactile_audio = TactileAudio.new()

	# Seed baseline GalNet headlines
	_seed_default_headlines()

	if p_controller != null:
		bind_controller(p_controller)

func bind_controller(rc: RunController) -> void:
	unbind_controller()
	controller = rc
	if controller != null:
		# Bind child models to the new controller
		if tactical_map != null:
			tactical_map.bind_controller(rc)
		if tactile_audio != null and rc.doomsday != null:
			tactile_audio.update_doomsday_stage(rc.doomsday.stage)

		_round_callable = Callable(self, "_on_controller_round_advanced")
		_bankruptcy_callable = Callable(self, "_on_controller_bankruptcy_pending")
		_stage_callable = Callable(self, "_on_controller_stage_changed")
		_collapsed_callable = Callable(self, "_on_controller_collapsed")

		controller.round_advanced.connect(_round_callable)
		controller.bankruptcy_pending.connect(_bankruptcy_callable)
		controller.stage_changed.connect(_stage_callable)
		controller.run_collapsed.connect(_collapsed_callable)

func unbind_controller() -> void:
	if controller != null:
		if _round_callable.is_valid() and controller.round_advanced.is_connected(_round_callable):
			controller.round_advanced.disconnect(_round_callable)
		if _bankruptcy_callable.is_valid() and controller.bankruptcy_pending.is_connected(_bankruptcy_callable):
			controller.bankruptcy_pending.disconnect(_bankruptcy_callable)
		if _stage_callable.is_valid() and controller.stage_changed.is_connected(_stage_callable):
			controller.stage_changed.disconnect(_stage_callable)
		if _collapsed_callable.is_valid() and controller.run_collapsed.is_connected(_collapsed_callable):
			controller.run_collapsed.disconnect(_collapsed_callable)

		if tactical_map != null:
			tactical_map.unbind_controller()

	controller = null

# --- Header Telemetry ---

func get_header_telemetry() -> Dictionary:
	var cr_val: int = Chapter11.FRESH_START_CR
	var debt_val: int = DoomsdayClock.DEFAULT_DEBT
	var principal_debt_val: int = DoomsdayClock.DEFAULT_DEBT
	var int_rate: int = DoomsdayClock.DEFAULT_INTEREST_RATE_BPS_PER_MINUTE
	var ticks_rem: int = DoomsdayClock.DEFAULT_TOTAL_TICKS
	var stage_name: String = "NORMAL"
	var is_paused: bool = false
	var sim_speed: int = 1
	var round_num: int = 0
	var progress: float = 0.0
	var pending_bankrupt: bool = false
	var docked: String = ""
	var voyage: Dictionary = {}
	var active_contracts_cnt: int = FleetView.active_contracts_count_of(controller)
	var nearest_deadline: int = FleetView.nearest_contract_deadline_of(controller)

	if controller != null:
		docked = controller.docked_at
		voyage = controller.transit_info()
		cr_val = controller.cr
		if controller.doomsday != null:
			var d: DoomsdayClock = controller.doomsday
			debt_val = d.get_total_debt()
			principal_debt_val = d.principal_debt
			int_rate = d.interest_rate_bps_per_minute
			ticks_rem = d.ticks_remaining
			stage_name = _stage_to_name(d.stage)
		round_num = controller.get_current_round()
		progress = controller.get_round_progress()
		pending_bankrupt = controller.pending_bankruptcy
		if controller.sim_clock != null:
			is_paused = controller.sim_clock.paused
			sim_speed = controller.sim_clock.speed

	return {
		"viewport_size": [VIEWPORT_WIDTH, VIEWPORT_HEIGHT],
		"cr": cr_val,
		"total_debt": debt_val,
		"principal_debt": principal_debt_val,
		"interest_bps": int_rate,
		"ticks_remaining": ticks_rem,
		"stage_name": stage_name,
		"is_paused": is_paused,
		"sim_speed": sim_speed,
		"speed_label": speed_label(is_paused, sim_speed),
		"current_round": round_num,
		"round_progress": progress,
		"pending_bankruptcy": pending_bankrupt,
		"docked_at": docked,
		"in_transit": not voyage.is_empty(),
		"transit_origin": str(voyage.get("origin", "")),
		"transit_destination": str(voyage.get("destination", "")),
		"transit_eta_rounds": int(voyage.get("eta_rounds", 0)),
		"transit_progress": float(voyage.get("progress", 0.0)),
		"active_contracts_count": active_contracts_cnt,
		"nearest_contract_deadline": nearest_deadline,
	}

# --- Sidebar & Order Book Ladder Telemetry ---

func get_market_version() -> int:
	return _market_version


func get_ladder_fast_key() -> Array:
	return [
		market.get_instance_id() if market != null else 0,
		_market_version,
		active_station,
		active_commodity,
		order_book_depth_levels,
	]


func get_sidebar_telemetry(include_contracts: bool = true) -> Dictionary:
	var base_quote: Dictionary = get_market_quote()
	var ladder: Dictionary = get_order_book_ladder()
	var cargo_qty: int = get_cargo_qty(active_commodity)
	var all_cargo: Dictionary = {}
	if controller != null:
		all_cargo = controller.cargo.duplicate()

	var out: Dictionary = {
		"station": active_station,
		"commodity": active_commodity,
		"market_quote": base_quote,
		"order_book_ladder": ladder,
		"cargo_held": cargo_qty,
		"all_cargo": all_cargo,
	}
	if include_contracts:
		out["active_contracts_count"] = FleetView.active_contracts_count_of(controller)
		out["nearest_contract_deadline"] = FleetView.nearest_contract_deadline_of(controller)
		out["active_contracts"] = FleetView.active_contracts_of(controller)
		out["station_offers"] = FleetView.station_offers_of(controller, active_station)
	return out

func get_market_quote() -> Dictionary:
	var price: float = 50.0
	if Transit.BASE_PRICES.has(active_station) and Transit.BASE_PRICES[active_station].has(active_commodity):
		price = float(Transit.BASE_PRICES[active_station][active_commodity])

	var is_perish: bool = Transit.is_perishable(active_commodity)
	return {
		"station": active_station,
		"station_name": StationMarket.station_name(active_station),
		"commodity": active_commodity,
		"base_price_cr": price,
		"is_perishable": is_perish
	}

func get_order_book_ladder() -> Dictionary:
	var key: Array = get_ladder_fast_key()
	if key == _ladder_cache_key and not _ladder_cache.is_empty():
		return _ladder_cache
	var out: Dictionary
	if market != null and market.has_book(active_station, active_commodity):
		out = market.ladder(active_station, active_commodity, order_book_depth_levels)
	else:
		var quote: Dictionary = get_market_quote()
		var base_px: float = quote["base_price_cr"]
		var spread: float = maxf(1.0, snappedf(base_px * 0.04, 0.5))
		var best_bid: float = maxf(1.0, snappedf(base_px - (spread * 0.5), 0.5))
		var best_ask: float = snappedf(base_px + (spread * 0.5), 0.5)
		var step: float = maxf(0.5, snappedf(spread * 0.5, 0.5))

		var bids: Array = []
		var asks: Array = []
		for i in order_book_depth_levels:
			var b_px: float = maxf(1.0, best_bid - (float(i) * step))
			var a_px: float = best_ask + (float(i) * step)
			var b_vol: int = 15 + ((i + 1) * 8)
			var a_vol: int = 12 + ((i + 1) * 7)
			bids.append({"price": snappedf(b_px, 0.5), "quantity": b_vol})
			asks.append({"price": snappedf(a_px, 0.5), "quantity": a_vol})

		out = {
			"synthetic": true,
			"spread": snappedf(best_ask - best_bid, 0.5),
			"best_bid": best_bid,
			"best_ask": best_ask,
			"mid_price": snappedf((best_bid + best_ask) * 0.5, 0.5),
			"bids": bids,
			"asks": asks
		}
	_ladder_cache_key = key
	_ladder_cache = out
	return out

func get_cargo_qty(commodity: String) -> int:
	var norm: String = _normalize_commodity(commodity)
	if controller != null and controller.cargo.has(norm):
		return int(controller.cargo[norm])
	return 0

# --- Station & Commodity Cycling (Gamepad / Steam Deck Controls) ---

func set_station(p_station: String) -> bool:
	var s: String = p_station.to_lower()
	if not Transit.STATIONS.has(s):
		return false
	if active_station == s:
		active_lane = ""
		return true
	active_station = s
	active_lane = ""
	if tactical_map != null:
		tactical_map.select_station(s)
	if tactile_audio != null:
		tactile_audio.play_sfx(TactileAudio.TAB_SWOOSH)
	station_changed.emit(active_station)
	return true

## The LT/RT list: every station, plus (#139) one extra entry straight after a station for
## each smuggle lane that joins it to the dock. [[station, lane], ...], lane "" being ordinary.
func station_entries() -> Array:
	var out: Array = []
	var docked: String = controller.docked_at if controller != null else ""
	for st in Transit.STATIONS:
		out.append([st, ""])
		if docked != "" and docked != st:
			for lane in Corridors.smuggle_lanes_between(docked, st):
				out.append([st, lane])
	return out

func cycle_station(direction: int = 1) -> String:
	var entries: Array = station_entries()
	var idx: int = 0
	for i in entries.size():
		if entries[i][0] == active_station and entries[i][1] == active_lane:
			idx = i
			break
	var count: int = entries.size()
	var new_idx: int = (idx + direction) % count
	if new_idx < 0:
		new_idx += count
	var entry: Array = entries[new_idx]
	if entry[0] == active_station:
		# Same station, other lane: the book does not change, the route does.
		active_lane = str(entry[1])
		if tactile_audio != null:
			tactile_audio.play_sfx(TactileAudio.TAB_SWOOSH)
		lane_changed.emit(active_lane)
		return active_station
	set_station(str(entry[0]))
	active_lane = str(entry[1])
	if active_lane != "":
		lane_changed.emit(active_lane)
	return active_station

func set_commodity(p_commodity: String) -> bool:
	var norm: String = _normalize_commodity(p_commodity)
	if norm.is_empty():
		return false
	if active_commodity == norm:
		return true
	active_commodity = norm
	if tactile_audio != null:
		tactile_audio.play_sfx(TactileAudio.NAV_TICK)
	commodity_changed.emit(active_commodity)
	return true

func cycle_commodity(direction: int = 1) -> String:
	var idx: int = Transit.COMMODITIES.find(active_commodity)
	if idx == -1:
		idx = 0
	var count: int = Transit.COMMODITIES.size()
	var new_idx: int = (idx + direction) % count
	if new_idx < 0:
		new_idx += count
	set_commodity(Transit.COMMODITIES[new_idx])
	return active_commodity

# --- Trading Overlay Modal Routing ---

func toggle_trading_overlay() -> bool:
	_trading_overlay_open = not _trading_overlay_open
	if tactile_audio != null:
		tactile_audio.play_sfx(TactileAudio.MODAL_OPEN if _trading_overlay_open else TactileAudio.MODAL_CLOSE)
	trading_overlay_toggled.emit(_trading_overlay_open)
	return _trading_overlay_open

func open_trading_overlay() -> bool:
	_trading_overlay_open = true
	if tactile_audio != null:
		tactile_audio.play_sfx(TactileAudio.MODAL_OPEN)
	trading_overlay_toggled.emit(true)
	return true

func close_trading_overlay() -> void:
	if not _trading_overlay_open:
		return
	_trading_overlay_open = false
	if tactile_audio != null:
		tactile_audio.play_sfx(TactileAudio.MODAL_CLOSE)
	trading_overlay_toggled.emit(false)

func is_trading_overlay_open() -> bool:
	return _trading_overlay_open

# --- Simulation Speed & Pause Controls ---

func toggle_pause() -> bool:
	if controller != null and controller.sim_clock != null:
		var new_state: bool = not controller.sim_clock.paused
		controller.sim_clock.set_paused(new_state)
		return new_state
	return false

func cycle_sim_speed() -> int:
	if controller != null and controller.sim_clock != null:
		var cur: int = controller.sim_clock.speed
		var nxt: int = 1
		if cur == 1:
			nxt = 2
		elif cur == 2:
			nxt = 5
		else:
			nxt = 1
		controller.sim_clock.set_speed(nxt)
		return nxt
	return 1

## Header text for the pace indicator: "PAUSED" or "1x" / "2x" / "5x".
static func speed_label(p_paused: bool, p_speed: int) -> String:
	return Loc.t("HUD_PAUSED") if p_paused else Loc.t("HUD_SPEED_FMT") % p_speed

# --- GalNet Ticker Stream ---

## Posts a ticker line. text is shown as given; a headline that should follow a
## language swap passes post_headline_tr() instead, which keeps its key + args.
func post_headline(text: String, category: String = "MARKET", severity: String = "INFO", key: String = "", args: Array = []) -> Dictionary:
	var r_num: int = controller.get_current_round() if controller != null else 0
	var item: Dictionary = {
		"text": text,
		"category": category.to_upper(),
		"severity": severity.to_upper(),
		"round": r_num,
		"seq": _next_seq()
	}
	if key != "":
		item["key"] = key
		item["args"] = args
	galnet_headlines.push_front(item)
	while galnet_headlines.size() > HEADLINE_HISTORY_MAX:
		var dropped: Dictionary = galnet_headlines.pop_back()
		_ticker_clock.erase(int(dropped.get("seq", -1)))
	if tactile_audio != null:
		var sev_up: String = severity.to_upper()
		if sev_up == "CRITICAL":
			tactile_audio.play_sfx(TactileAudio.ALARM_CRITICAL)
		elif sev_up == "WARNING":
			tactile_audio.play_sfx(TactileAudio.ALARM_WARNING)
		else:
			tactile_audio.play_sfx(TactileAudio.TICKER_BLIP)
	headline_emitted.emit(item)
	return item

## Localized headline: translated now for "text", and re-translated from key + args
## each time the ticker renders, so a language swap updates lines already posted.
## Args may hold Loc.station_arg()/commodity_arg() placeholders.
func post_headline_tr(key: String, args: Array = [], category: String = "MARKET", severity: String = "INFO") -> Dictionary:
	return post_headline(Loc.format(key, args), category, severity, key, args)

## Ticker text for a stored item in the current locale.
func headline_text(item: Dictionary) -> String:
	if item.has("key"):
		return Loc.format(str(item["key"]), item["args"])
	return str(item["text"])

func _next_seq() -> int:
	_headline_seq += 1
	return _headline_seq

func get_recent_headlines(limit: int = 5) -> Array:
	var cnt: int = mini(limit, galnet_headlines.size())
	return galnet_headlines.slice(0, cnt)

func _seed_default_headlines() -> void:
	galnet_headlines.clear()
	_ticker_clock.clear()
	galnet_headlines.append({
		"text": tr("HL_SEED_REGULATION"),
		"key": "HL_SEED_REGULATION",
		"args": [],
		"category": "REGULATION",
		"severity": "WARNING",
		"round": 0,
		"seq": _next_seq()
	})
	galnet_headlines.append({
		"text": tr("HL_SEED_MARKET"),
		"key": "HL_SEED_MARKET",
		"args": [],
		"category": "MARKET",
		"severity": "INFO",
		"round": 0,
		"seq": _next_seq()
	})
	galnet_headlines.append({
		"text": tr("HL_SEED_TRANSIT"),
		"key": "HL_SEED_TRANSIT",
		"args": [],
		"category": "TRANSIT",
		"severity": "INFO",
		"round": 0,
		"seq": _next_seq()
	})

## Clears per-run HUD state (selected lane, GalNet headlines, marquee clocks,
## market move tracking and ladder cache) and re-seeds the default ticker lines.
func reset_for_new_run() -> void:
	active_lane = ""
	galnet_headlines.clear()
	_ticker_clock.clear()
	_headline_seq = 0
	_last_mid.clear()
	_ladder_cache_key = []
	_ladder_cache = {}
	_seed_default_headlines()

# --- Live feed: hazards, piracy, transit, market ---

func set_market(m: StationMarket) -> void:
	if market != null and market.book_changed.is_connected(_on_book_changed):
		market.book_changed.disconnect(_on_book_changed)
	market = m
	_market_version += 1
	_ladder_cache_key = []
	_ladder_cache = {}
	_last_mid.clear()
	_last_seen_quotes.clear()
	if market != null:
		for key in market.books.keys():
			var parts: PackedStringArray = str(key).split(":")
			_last_mid[str(key)] = _book_mid(parts[0], parts[1])
			if not is_cme_blinded(parts[0]):
				record_seen_quote_from_book(parts[0], parts[1])
		market.book_changed.connect(_on_book_changed)

## Feeds hazard rolls recorded on a Hazards engine into the ticker.
func bind_hazards(h: Hazards) -> void:
	if _hazards != null and _hazards.hazard_recorded.is_connected(_on_hazard_recorded):
		_hazards.hazard_recorded.disconnect(_on_hazard_recorded)
	_hazards = h
	if _hazards != null:
		_hazards.hazard_recorded.connect(_on_hazard_recorded)

## Feeds crisis draws and expiries from the deck (#12) into the ticker.
func bind_crisis_deck(d: CrisisDeck) -> void:
	if _crisis_deck != null:
		if _crisis_deck.crisis_drawn.is_connected(_on_crisis_drawn):
			_crisis_deck.crisis_drawn.disconnect(_on_crisis_drawn)
		if _crisis_deck.crisis_expired.is_connected(_on_crisis_expired):
			_crisis_deck.crisis_expired.disconnect(_on_crisis_expired)
	_crisis_deck = d
	if _crisis_deck != null:
		_crisis_deck.crisis_drawn.connect(_on_crisis_drawn)
		_crisis_deck.crisis_expired.connect(_on_crisis_expired)

func _on_crisis_drawn(c: Dictionary) -> void:
	post_headline(Loc.crisis_text(c), "CRISIS", "CRITICAL" if str(c.get("tier", "")) == "endgame" else "WARNING")

func _on_crisis_expired(c: Dictionary) -> void:
	post_headline_tr("HL_CRISIS_LIFTED", [Loc.crisis_name(c)], "CRISIS", "INFO")

## Feeds pirate demands and their settlement on a Piracy desk into the ticker.
func bind_piracy(p: Piracy) -> void:
	if _piracy != null:
		if _piracy.raid_demanded.is_connected(_on_raid_demanded):
			_piracy.raid_demanded.disconnect(_on_raid_demanded)
		if _piracy.raid_resolved.is_connected(_on_raid_resolved):
			_piracy.raid_resolved.disconnect(_on_raid_resolved)
	_piracy = p
	if _piracy != null:
		_piracy.raid_demanded.connect(_on_raid_demanded)
		_piracy.raid_resolved.connect(_on_raid_resolved)

## Transit is a static rules library with no events of its own, so whatever
## dispatches a ship reports it here. kind is "departed" or "arrived".
func post_transit_event(kind: String, origin: String, destination: String, commodity: String, qty: int, rounds: int = 0) -> Dictionary:
	var org: Dictionary = Loc.station_arg(origin)
	var dst: Dictionary = Loc.station_arg(destination)
	var com: Dictionary = Loc.commodity_arg(commodity)
	if kind.to_lower() == "arrived":
		return post_headline_tr("HL_ARRIVED", [qty, com, dst, org], "TRANSIT", "INFO")
	if rounds > 0:
		return post_headline_tr("HL_DEPARTURE_ETA_ONE" if rounds == 1 else "HL_DEPARTURE_ETA_MANY", [qty, com, org, dst, rounds], "TRANSIT", "INFO")
	return post_headline_tr("HL_DEPARTURE", [qty, com, org, dst], "TRANSIT", "INFO")

func _on_hazard_recorded(rec: Dictionary) -> void:
	# The sim's own "note" is English replay data; the ticker rebuilds the line
	# from the numbers so it follows the language.
	var lost: int = int(rec.get("lost_qty", 0))
	var delay: int = int(rec.get("delay", 0))
	var tid: String = str(rec.get("transit_id", "?"))
	var parts: PackedStringArray = []
	if delay > 0:
		parts.append(Loc.format("HL_HAZARD_DELAY_ONE" if delay == 1 else "HL_HAZARD_DELAY_MANY", [delay]))
	if lost > 0:
		parts.append(Loc.format("HL_HAZARD_LOSS", [lost]))
	var text: String = "; ".join(parts)
	if parts.is_empty():
		text = Loc.format("HL_HAZARD_PLAIN", [tid, delay, lost])
	var com: String = str(rec.get("commodity", ""))
	var sev: String = "WARNING" if lost > 0 else "INFO"
	if not com.is_empty():
		text += Loc.format("HL_HAZARD_TAIL", [Loc.commodity(com), tid])
	post_headline(text, "HAZARD", sev)

func _on_raid_demanded(d: Dictionary) -> void:
	post_headline_tr("HL_PIRACY_DEMAND", [int(d.get("ransom", 0)), str(d.get("agent_id", "?")), Loc.station_arg(str(d.get("origin", "?"))), Loc.station_arg(str(d.get("destination", "?"))), Loc.commodity_arg(str(d.get("commodity", "")))], "PIRACY", "CRITICAL")

func _on_raid_resolved(row: Dictionary) -> void:
	var status: String = str(row.get("status", ""))
	var agent: String = str(row.get("agent_id", "?"))
	var qty: int = int(row.get("qty_taken", 0))
	var com: Dictionary = Loc.commodity_arg(str(row.get("commodity", "")))
	var key: String
	var args: Array
	match status:
		"paid":
			key = "HL_PIRACY_PAID"
			args = [agent, int(row.get("cr_taken", 0))]
		"surrendered":
			key = "HL_PIRACY_SURRENDERED"
			args = [agent, qty, com]
		"escaped":
			key = "HL_PIRACY_ESCAPED"
			args = [agent]
		_:
			key = "HL_PIRACY_LOST"
			args = [agent, qty, com]
	post_headline_tr(key, args, "PIRACY", "WARNING" if status in ["lost", "surrendered"] else "INFO")

func _on_order_executed(o: Dictionary) -> void:
	post_headline_tr("HL_FILL", [Loc.key_arg("ORDER_" + str(o.get("side", "")).to_upper()), int(o.get("qty", 0)), Loc.commodity_arg(str(o.get("commodity", "")), false), float(o.get("price", 0.0)), Loc.station_arg(str(o.get("station", active_station)))], "MARKET", "INFO")

func _book_mid(station: String, commodity: String) -> float:
	if market == null or not market.has_book(station, commodity):
		return 0.0
	return float(market.ladder(station, commodity, 1).get("mid_price", 0.0))

func _on_book_changed(station: String, commodity: String) -> void:
	_market_version += 1
	_ladder_cache_key = []
	_ladder_cache = {}
	if not is_cme_blinded(station):
		record_seen_quote_from_book(station, commodity)
	var key: String = StationMarket.book_key(station, commodity)
	var mid: float = _book_mid(station, commodity)
	var prev: float = float(_last_mid.get(key, 0.0))
	_last_mid[key] = mid
	if prev <= 0.0 or mid <= 0.0:
		return
	var change: float = (mid - prev) / prev
	if absf(change) < MARKET_MOVE_THRESHOLD:
		return
	post_headline_tr("HL_MOVE_UP" if change > 0.0 else "HL_MOVE_DOWN", [Loc.commodity_arg(commodity), absf(change) * 100.0, mid, Loc.station_arg(station)], "MARKET", "INFO")

# --- CME Fog, Last-Seen Quotes & Net CR/round Route Edge (#266) ---

func is_cme_active() -> bool:
	if cme_active_override:
		return true
	var deck: CrisisDeck = _crisis_deck if _crisis_deck != null else (controller.crisis_deck if controller != null else null)
	if deck != null:
		for c in deck.active:
			if c is Dictionary:
				var cid: String = str(c.get("id", "")).to_lower()
				var ckind: String = str(c.get("kind", "")).to_lower()
				if cid.contains("cme") or cid.contains("solar_storm") or ckind == "cme":
					return true
	return false

func has_hardened_comm() -> bool:
	if hardened_comm_override:
		return true
	return false

func is_cme_blinded(target_station: String) -> bool:
	var st: String = target_station.strip_edges().to_lower()
	var origin: Variant = null
	var docked_stations: Array = []
	if controller != null and not controller.is_in_transit() and controller.docked_at != "":
		origin = controller.docked_at
		docked_stations.append(controller.docked_at)
	var res: Dictionary = Hazards.check_cme_relay_interference(
		is_cme_active(),
		StationMarket.PLAYER_ID,
		st,
		origin,
		docked_stations,
		has_hardened_comm()
	)
	return bool(res.get("interfered", false))

func record_seen_quote(station: String, commodity: String, bid: float, ask: float, round_num: int = -1) -> void:
	var st: String = station.strip_edges().to_lower()
	var com: String = _normalize_commodity(commodity)
	if st == "" or com == "" or bid <= 0.0 or ask <= 0.0:
		return
	var rd: int = round_num if round_num >= 0 else (controller.get_current_round() if controller != null else 0)
	_last_seen_quotes[StationMarket.book_key(st, com)] = {
		"bid": bid,
		"ask": ask,
		"round": rd,
	}

func record_seen_quote_from_book(station: String, commodity: String) -> void:
	if market == null or not market.has_book(station, commodity):
		return
	var lad: Dictionary = market.ladder(station, commodity, 1)
	var b: float = float(lad.get("best_bid", 0.0))
	var a: float = float(lad.get("best_ask", 0.0))
	if b > 0.0 and a > 0.0:
		record_seen_quote(station, commodity, b, a)

func last_seen_quote(station: String, commodity: String) -> Dictionary:
	var key: String = StationMarket.book_key(station.strip_edges().to_lower(), _normalize_commodity(commodity))
	return (_last_seen_quotes[key] as Dictionary).duplicate() if _last_seen_quotes.has(key) else {}

func _quote_for_edge(station: String, commodity: String, cur_round: int) -> Dictionary:
	var st: String = station.strip_edges().to_lower()
	var com: String = _normalize_commodity(commodity)
	var blinded: bool = is_cme_blinded(st)
	if not blinded and market != null and market.has_book(st, com):
		var lad: Dictionary = market.ladder(st, com, 1)
		var live_bid: float = float(lad.get("best_bid", 0.0))
		var live_ask: float = float(lad.get("best_ask", 0.0))
		if live_bid > 0.0 and live_ask > 0.0:
			record_seen_quote(st, com, live_bid, live_ask, cur_round)
			return {"ok": true, "bid": live_bid, "ask": live_ask, "round": cur_round, "age_rounds": 0, "stale": false, "cme_fog": false}
	var seen: Dictionary = last_seen_quote(st, com)
	if not seen.is_empty():
		var sr: int = int(seen.get("round", 0))
		var age: int = maxi(0, cur_round - sr)
		return {"ok": true, "bid": float(seen["bid"]), "ask": float(seen["ask"]), "round": sr, "age_rounds": age, "stale": blinded or age > 0, "cme_fog": blinded}
	if blinded:
		return {"ok": false, "cme_fog": true, "reason": "CME_FOG"}
	if Transit.BASE_PRICES.has(st) and (Transit.BASE_PRICES[st] as Dictionary).has(com):
		var base_px: float = float(Transit.BASE_PRICES[st][com])
		return {"ok": true, "bid": base_px, "ask": base_px, "round": -1, "age_rounds": 0, "stale": true, "cme_fog": false}
	return {"ok": false, "cme_fog": false, "reason": "NO_QUOTE"}

## Best last-seen net CR/round arbitrage edge from docked station to `dest`.
## Strictly respects CME relay fog: blinded remote stations never read live books.
func best_route_edge(dest: String, lane: String = "") -> Dictionary:
	if controller == null or controller.is_in_transit() or controller.docked_at == "":
		return {"ok": false, "reason": "NOT_DOCKED", "cme_fog": false}
	var origin: String = controller.docked_at.strip_edges().to_lower()
	var target: String = dest.strip_edges().to_lower()
	if target == "" or target == origin:
		return {"ok": false, "reason": "SAME_STATION", "cme_fog": false}
	var plan: Dictionary = controller.can_depart(target, market, lane)
	var rounds: int = int(plan.get("rounds", 0))
	if rounds <= 0:
		return {"ok": false, "reason": "NO_ROUTE", "cme_fog": false}
	var cur_round: int = controller.get_current_round()
	var toll: int = int(plan.get("toll", 0))
	var fuel_cost: int = int(plan.get("fuel_cr", 0)) + int(plan.get("fuel_fee", 0))
	var fuel_units: int = int(plan.get("fuel_units", 0))
	var cap: int = maxi(1, controller.cargo_capacity - fuel_units)
	var blinded_dest: bool = is_cme_blinded(target)
	var found: bool = false
	var best: Dictionary = {}
	for com in Transit.COMMODITIES:
		var oq: Dictionary = _quote_for_edge(origin, com, cur_round)
		var dq: Dictionary = _quote_for_edge(target, com, cur_round)
		if not bool(oq.get("ok", false)) or not bool(dq.get("ok", false)):
			continue
		var buy_px: float = float(oq["ask"])
		var sell_px: float = float(dq["bid"])
		var net_cr: int = int(round((sell_px - buy_px) * float(cap))) - toll - fuel_cost
		var cpr: int = int(round(float(net_cr) / float(maxi(1, rounds))))
		if not found or cpr > int(best["cr_per_round"]):
			found = true
			best = {
				"ok": true,
				"reason": "",
				"origin": origin,
				"destination": target,
				"commodity": com,
				"buy_px": buy_px,
				"sell_px": sell_px,
				"qty": cap,
				"rounds": rounds,
				"toll": toll,
				"fuel_cost": fuel_cost,
				"net_cr": net_cr,
				"cr_per_round": cpr,
				"stale": bool(dq.get("stale", false)) or bool(oq.get("stale", false)),
				"cme_fog": blinded_dest,
				"age_rounds": int(dq.get("age_rounds", 0)),
				"seen_round": int(dq.get("round", -1)),
			}
	if not found:
		return {"ok": false, "reason": "CME_FOG" if blinded_dest else "NO_QUOTE", "cme_fog": blinded_dest}
	return best

# --- Ticker marquee (headless-safe: pure state, no nodes) ---

## Advances every visible ticker line's marquee clock by a frame delta.
func advance_ticker(delta: float) -> void:
	for item in get_recent_headlines(TICKER_VISIBLE_LINES):
		var seq: int = int(item["seq"])
		_ticker_clock[seq] = float(_ticker_clock.get(seq, 0.0)) + maxf(0.0, delta)

## Pixel width of a ticker line, using measure when valid.
## Optional measure is Callable(text) -> pixel width; the default estimates from
## character count so the model works without a font (headless).
func ticker_text_width(text: String, measure: Callable = Callable()) -> float:
	if measure.is_valid():
		return float(measure.call(text))
	return float(text.length()) * TICKER_FALLBACK_CHAR_WIDTH

## Horizontal marquee offset in px for a clock reading: dwell, scroll to the
## end of the line, dwell, then restart. Lines that fit never scroll.
static func marquee_offset(clock: float, text_width: float, view_width: float) -> float:
	var travel: float = text_width - view_width + TICKER_SCROLL_GAP
	if travel <= 0.0 or text_width <= view_width:
		return 0.0
	var scroll_time: float = travel / TICKER_SCROLL_SPEED
	var cycle: float = TICKER_DWELL_SECONDS * 2.0 + scroll_time
	var t: float = fposmod(clock, cycle) - TICKER_DWELL_SECONDS
	return clampf(t, 0.0, scroll_time) * TICKER_SCROLL_SPEED

## Newest ticker lines with their current scroll offsets, newest first. Each line also
## carries its localized `category` label and `body` text; the HUD v3 ticker draws the
## category as a chip and scrolls the body alone, so with `body_only` the width (and so
## the marquee) is measured on the body instead of the "CATEGORY: body" text.
func get_ticker_lines(measure: Callable = Callable(), view_width: float = TICKER_VIEW_WIDTH, body_only: bool = false) -> Array:
	var out: Array = []
	for item in get_recent_headlines(TICKER_VISIBLE_LINES):
		var cat: String = Loc.category(str(item["category"]))
		var body: String = headline_text(item)
		var text: String = Loc.format("TICKER_LINE", [cat, body])
		var w: float = ticker_text_width(body if body_only else text, measure)
		out.append({
			"text": text,
			"category": cat,
			"category_id": str(item["category"]),
			"seq": int(item["seq"]),
			"body": body,
			"severity": item["severity"],
			"width": w,
			"overflow": w > view_width,
			"offset": marquee_offset(float(_ticker_clock.get(int(item["seq"]), 0.0)), w, view_width)
		})
	return out

# --- Controller Signal Callbacks ---

func _on_controller_round_advanced(r: int) -> void:
	if r % 4 == 0:
		post_headline_tr("HL_REFINANCE", [], "DEBT", "INFO")

func _on_controller_bankruptcy_pending(assessment: Dictionary) -> void:
	var shortfall: int = int(assessment.get("shortfall", 0))
	var total_debt: int = int(assessment.get("total_debt", 0))
	var alert_msg: String = Loc.format("HL_CH11_WARNING", [shortfall, total_debt])
	post_headline_tr("HL_CH11_WARNING", [shortfall, total_debt], "INSOLVENCY", "CRITICAL")
	emergency_alert.emit(alert_msg)

func _on_controller_stage_changed(_old_stage: int, new_stage: int) -> void:
	var st_name: String = _stage_to_name(new_stage)
	post_headline_tr("HL_STAGE", [Loc.stage(st_name)], "SECURITY", "WARNING")
	if tactile_audio != null:
		tactile_audio.update_doomsday_stage(new_stage)

func _on_controller_collapsed() -> void:
	post_headline_tr("HL_COLLAPSE", [], "COLLAPSE", "CRITICAL")
	emergency_alert.emit("COLLAPSE")

# --- Helper Normalization ---

func _stage_to_name(st: int) -> String:
	match st:
		DoomsdayClock.Stage.NORMAL:
			return "NORMAL"
		DoomsdayClock.Stage.UNSTABLE:
			return "UNSTABLE"
		DoomsdayClock.Stage.CRITICAL:
			return "CRITICAL"
		DoomsdayClock.Stage.IMMINENT:
			return "IMMINENT"
		DoomsdayClock.Stage.COLLAPSED:
			return "COLLAPSED"
	return "NORMAL"

func _normalize_commodity(c: String) -> String:
	var norm: String = Transit.normalize_commodity(c)
	if Transit.COMMODITIES.has(norm):
		return norm
	return ""

# --- JSON Snapshot Serialization ---

func to_dict() -> Dictionary:
	return {
		"viewport": [VIEWPORT_WIDTH, VIEWPORT_HEIGHT],
		"panels": {
			"header_rect": [HEADER_RECT.position.x, HEADER_RECT.position.y, HEADER_RECT.size.x, HEADER_RECT.size.y],
			"tactical_map_rect": [TACTICAL_MAP_RECT.position.x, TACTICAL_MAP_RECT.position.y, TACTICAL_MAP_RECT.size.x, TACTICAL_MAP_RECT.size.y],
			"sidebar_rect": [SIDEBAR_RECT.position.x, SIDEBAR_RECT.position.y, SIDEBAR_RECT.size.x, SIDEBAR_RECT.size.y],
			"ticker_rect": [TICKER_RECT.position.x, TICKER_RECT.position.y, TICKER_RECT.size.x, TICKER_RECT.size.y],
			"modal_overlay_rect": [MODAL_OVERLAY_RECT.position.x, MODAL_OVERLAY_RECT.position.y, MODAL_OVERLAY_RECT.size.x, MODAL_OVERLAY_RECT.size.y]
		},
		"header": get_header_telemetry(),
		"sidebar": get_sidebar_telemetry(),
		"active_station": active_station,
		"active_commodity": active_commodity,
		"is_trading_overlay_open": is_trading_overlay_open(),
		"headlines_count": galnet_headlines.size(),
		"tactical_map": tactical_map.to_dict() if tactical_map != null else {},
		"gamepad_focus": gamepad_focus.to_dict() if gamepad_focus != null else {},
		"tactile_audio": tactile_audio.to_dict() if tactile_audio != null else {}
	}
