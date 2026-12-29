class_name OrbitalHUD
extends RefCounted
## 1280x800 Orbital Bloomberg Terminal HUD Controller for Agora Roguelike (#21).
##
## Coordination hub delegating headline stream/marquee to `GalnetTicker` and
## snapshot telemetry/ladder caching to `HudTelemetry` (#273).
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

## Panel layouts in 1280x800 model space.
const HEADER_RECT: Rect2 = Rect2(0.0, 0.0, 1280.0, 64.0)
const TACTICAL_MAP_RECT: Rect2 = Rect2(0.0, 64.0, 880.0, 672.0)
const SIDEBAR_RECT: Rect2 = Rect2(880.0, 64.0, 400.0, 672.0)
const TICKER_RECT: Rect2 = Rect2(0.0, 736.0, 1280.0, 64.0)
## The market modal lives inside the tactical map panel (never over the
## sidebar's order-book ladder), inset 24 px left/right and 32 px top/bottom.
const MODAL_OVERLAY_RECT: Rect2 = Rect2(24.0, 96.0, 832.0, 608.0)

## GalNet ticker constants forwarded from GalnetTicker for API compatibility.
const HEADLINE_HISTORY_MAX: int = GalnetTicker.HEADLINE_HISTORY_MAX
const TICKER_VISIBLE_LINES: int = GalnetTicker.TICKER_VISIBLE_LINES
const TICKER_VIEW_WIDTH: float = GalnetTicker.TICKER_VIEW_WIDTH
const TICKER_SCROLL_SPEED: float = GalnetTicker.TICKER_SCROLL_SPEED
const TICKER_DWELL_SECONDS: float = GalnetTicker.TICKER_DWELL_SECONDS
const TICKER_SCROLL_GAP: float = GalnetTicker.TICKER_SCROLL_GAP
const TICKER_FALLBACK_CHAR_WIDTH: float = GalnetTicker.TICKER_FALLBACK_CHAR_WIDTH
const MARKET_MOVE_THRESHOLD: float = GalnetTicker.MARKET_MOVE_THRESHOLD

## Supported commodities for cycling, canonical from Transit.
const COMMODITIES: Array[String] = Transit.COMMODITIES

var controller: RunController = null
var tactical_map: SolTacticalMap = null
var gamepad_focus: GamepadFocus = null
var tactile_audio: TactileAudio = null
var ticker: GalnetTicker = null
var telemetry: HudTelemetry = null
var _trading_overlay_open: bool = false
## Resting books for the stations that trade live (Earth, Mars). Null or a
## station without a book falls back to the synthetic ladder in HudTelemetry.
var market: StationMarket = null:
	set = set_market

var active_station: String = "earth"
## The smuggle lane picked to `active_station` ("" for the ordinary lane). Only the LT/RT
## station list sets it (cycle_station): it adds one entry per smuggle lane leaving the dock.
var active_lane: String = ""
var active_commodity: String = "ORE"
var order_book_depth_levels: int = 5

var galnet_headlines: Array:
	get:
		return ticker.headlines if ticker != null else []
	set(v):
		if ticker != null:
			ticker.headlines = v

var _ticker_clock: Dictionary:
	get:
		return ticker._ticker_clock if ticker != null else {}
	set(v):
		if ticker != null:
			ticker._ticker_clock = v

var _headline_seq: int:
	get:
		return ticker._headline_seq if ticker != null else 0
	set(v):
		if ticker != null:
			ticker._headline_seq = v

var _last_mid: Dictionary:
	get:
		return ticker._last_mid if ticker != null else {}
	set(v):
		if ticker != null:
			ticker._last_mid = v

var _crisis_deck: CrisisDeck:
	get:
		return ticker._crisis_deck if ticker != null else null
	set(v):
		if ticker != null:
			ticker._crisis_deck = v

var _hazards: Hazards:
	get:
		return ticker._hazards if ticker != null else null
	set(v):
		if ticker != null:
			ticker._hazards = v

var _piracy: Piracy:
	get:
		return ticker._piracy if ticker != null else null
	set(v):
		if ticker != null:
			ticker._piracy = v

var _ladder_cache_key: Array:
	get:
		return telemetry._ladder_cache_key if telemetry != null else []
	set(v):
		if telemetry != null:
			telemetry._ladder_cache_key = v

var _ladder_cache: Dictionary:
	get:
		return telemetry._ladder_cache if telemetry != null else {}
	set(v):
		if telemetry != null:
			telemetry._ladder_cache = v

var _last_seen_quotes: Dictionary = {}
var cme_active_override: bool = false
var hardened_comm_override: bool = false
var _market_version: int = 0
var _focus_executed_callable: Callable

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
	telemetry = HudTelemetry.new()
	ticker = GalnetTicker.new(p_controller, tactile_audio)
	ticker.headline_emitted.connect(_on_ticker_headline_emitted)

	if p_controller != null:
		bind_controller(p_controller)


func _on_ticker_headline_emitted(item: Dictionary) -> void:
	headline_emitted.emit(item)


func bind_controller(rc: RunController) -> void:
	unbind_controller()
	controller = rc
	if controller != null:
		if tactical_map != null:
			tactical_map.bind_controller(rc)
		if ticker != null:
			ticker.bind_controller(rc)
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
	if ticker != null:
		ticker.unbind_controller()
	controller = null


# --- Telemetry Forwarding (HudTelemetry) ---

func get_header_telemetry() -> Dictionary:
	return telemetry.get_header_telemetry(controller, VIEWPORT_WIDTH, VIEWPORT_HEIGHT)


func get_market_version() -> int:
	return _market_version


func get_ladder_fast_key() -> Array:
	return telemetry.get_ladder_fast_key(market, _market_version, active_station, active_commodity, order_book_depth_levels)


func get_sidebar_telemetry(include_contracts: bool = true) -> Dictionary:
	return telemetry.get_sidebar_telemetry(controller, market, _market_version, active_station, active_commodity, order_book_depth_levels, include_contracts)


func get_market_quote() -> Dictionary:
	return telemetry.get_market_quote(active_station, active_commodity)


func get_order_book_ladder() -> Dictionary:
	return telemetry.get_order_book_ladder(market, _market_version, active_station, active_commodity, order_book_depth_levels)


func get_cargo_qty(commodity: String) -> int:
	return telemetry.get_cargo_qty(controller, commodity)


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


static func speed_label(p_paused: bool, p_speed: int) -> String:
	return HudTelemetry.speed_label(p_paused, p_speed)


# --- GalNet Ticker Forwarding (GalnetTicker) ---

func post_headline(text: String, category: String = "MARKET", severity: String = "INFO", key: String = "", args: Array = []) -> Dictionary:
	return ticker.post_headline(text, category, severity, key, args)


func post_headline_tr(key: String, args: Array = [], category: String = "MARKET", severity: String = "INFO") -> Dictionary:
	return ticker.post_headline_tr(key, args, category, severity)


func headline_text(item: Dictionary) -> String:
	return ticker.headline_text(item)


func get_recent_headlines(limit: int = 5) -> Array:
	return ticker.get_recent_headlines(limit)


func bind_hazards(h: Hazards) -> void:
	ticker.bind_hazards(h)


func bind_crisis_deck(d: CrisisDeck) -> void:
	ticker.bind_crisis_deck(d)


func bind_piracy(p: Piracy) -> void:
	ticker.bind_piracy(p)


func post_transit_event(kind: String, origin: String, destination: String, commodity: String, qty: int, rounds: int = 0) -> Dictionary:
	return ticker.post_transit_event(kind, origin, destination, commodity, qty, rounds)


func advance_ticker(delta: float) -> void:
	ticker.advance_ticker(delta)


func ticker_text_width(text: String, measure: Callable = Callable()) -> float:
	return ticker.ticker_text_width(text, measure)


static func marquee_offset(clock: float, text_width: float, view_width: float) -> float:
	return GalnetTicker.marquee_offset(clock, text_width, view_width)


func get_ticker_lines(measure: Callable = Callable(), view_width: float = TICKER_VIEW_WIDTH, body_only: bool = false) -> Array:
	return ticker.get_ticker_lines(measure, view_width, body_only)


func _on_order_executed(o: Dictionary) -> void:
	ticker._on_order_executed(o, active_station)


## Clears per-run HUD state (selected lane, GalNet headlines, marquee clocks,
## market move tracking and ladder cache) and re-seeds the default ticker lines.
func reset_for_new_run() -> void:
	active_lane = ""
	telemetry.clear_ladder_cache()
	ticker.reset()


# --- Market Binding & CME Fog / Route Edge (#266) ---

func set_market(m: StationMarket) -> void:
	if market != null and market.book_changed.is_connected(_on_book_changed):
		market.book_changed.disconnect(_on_book_changed)
	market = m
	_market_version += 1
	if telemetry != null:
		telemetry.clear_ladder_cache()
	if ticker != null:
		ticker.bind_market(market)
	_last_seen_quotes.clear()
	if market != null:
		for key in market.books.keys():
			var parts: PackedStringArray = str(key).split(":")
			if not is_cme_blinded(parts[0]):
				record_seen_quote_from_book(parts[0], parts[1])
		market.book_changed.connect(_on_book_changed)


func _on_book_changed(station: String, commodity: String) -> void:
	_market_version += 1
	telemetry.clear_ladder_cache()
	if not is_cme_blinded(station):
		record_seen_quote_from_book(station, commodity)
	ticker._on_book_changed(market, station, commodity)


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
	return hardened_comm_override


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
	return HudTelemetry.stage_to_name(st)


func _normalize_commodity(c: String) -> String:
	return HudTelemetry.normalize_commodity(c)


# --- JSON Snapshot Serialization ---

func to_dict() -> Dictionary:
	return {
		"viewport": [VIEWPORT_WIDTH, VIEWPORT_HEIGHT],
		"panels": {
			"header_rect": [HEADER_RECT.position.x, HEADER_RECT.position.y, HEADER_RECT.size.x, HEADER_RECT.size.y],
			"tactical_map_rect": [TACTICAL_MAP_RECT.position.x, TACTICAL_MAP_RECT.position.y, TACTICAL_MAP_RECT.size.x, TACTICAL_MAP_RECT.size.y],
			"sidebar_rect": [SIDEBAR_RECT.position.x, SIDEBAR_RECT.position.y, SIDEBAR_RECT.size.x, SIDEBAR_RECT.size.y],
			"ticker_rect": [TICKER_RECT.position.x, TICKER_RECT.position.y, TICKER_RECT.size.x, TICKER_RECT.size.y],
			"modal_overlay_rect": [MODAL_OVERLAY_RECT.position.x, MODAL_OVERLAY_RECT.position.y, MODAL_OVERLAY_RECT.size.x, MODAL_OVERLAY_RECT.size.y],
		},
		"header": get_header_telemetry(),
		"sidebar": get_sidebar_telemetry(),
		"active_station": active_station,
		"active_commodity": active_commodity,
		"is_trading_overlay_open": is_trading_overlay_open(),
		"headlines_count": galnet_headlines.size(),
		"tactical_map": tactical_map.to_dict() if tactical_map != null else {},
		"gamepad_focus": gamepad_focus.to_dict() if gamepad_focus != null else {},
		"tactile_audio": tactile_audio.to_dict() if tactile_audio != null else {},
	}
