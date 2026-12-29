class_name GalnetTicker
extends RefCounted
## GalNet ticker headline stream, feed callbacks, and marquee clock state
## extracted from `res://ui/orbital_hud.gd` (#273).
##
## Holds no reference to `OrbitalHUD` so no RefCounted cycles can form.

signal headline_emitted(headline: Dictionary)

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

var headlines: Array = []
## Ticker marquee clocks keyed by headline seq (seconds since the line appeared).
var _ticker_clock: Dictionary = {}
var _headline_seq: int = 0
var _last_mid: Dictionary = {}

var _controller: RunController = null
var _tactile_audio: TactileAudio = null
var _crisis_deck: CrisisDeck = null
var _hazards: Hazards = null
var _piracy: Piracy = null


func _init(p_controller: RunController = null, p_audio: TactileAudio = null) -> void:
	_controller = p_controller
	_tactile_audio = p_audio
	_seed_default_headlines()


func bind_controller(rc: RunController) -> void:
	_controller = rc


func unbind_controller() -> void:
	_controller = null


func bind_audio(audio: TactileAudio) -> void:
	_tactile_audio = audio


func bind_market(m: StationMarket) -> void:
	_last_mid.clear()
	if m == null:
		return
	for key in m.books.keys():
		var parts: PackedStringArray = str(key).split(":")
		_last_mid[str(key)] = _book_mid(m, parts[0], parts[1])


## Posts a ticker line. text is shown as given; a headline that should follow a
## language swap passes post_headline_tr() instead, which keeps its key + args.
func post_headline(text: String, category: String = "MARKET", severity: String = "INFO", key: String = "", args: Array = []) -> Dictionary:
	var r_num: int = _controller.get_current_round() if _controller != null else 0
	var item: Dictionary = {
		"text": text,
		"category": category.to_upper(),
		"severity": severity.to_upper(),
		"round": r_num,
		"seq": _next_seq(),
	}
	if key != "":
		item["key"] = key
		item["args"] = args
	headlines.push_front(item)
	while headlines.size() > HEADLINE_HISTORY_MAX:
		var dropped: Dictionary = headlines.pop_back()
		_ticker_clock.erase(int(dropped.get("seq", -1)))
	if _tactile_audio != null:
		var sev_up: String = severity.to_upper()
		if sev_up == "CRITICAL":
			_tactile_audio.play_sfx(TactileAudio.ALARM_CRITICAL)
		elif sev_up == "WARNING":
			_tactile_audio.play_sfx(TactileAudio.ALARM_WARNING)
		else:
			_tactile_audio.play_sfx(TactileAudio.TICKER_BLIP)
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
	var cnt: int = mini(limit, headlines.size())
	return headlines.slice(0, cnt)


func _seed_default_headlines() -> void:
	headlines.clear()
	_ticker_clock.clear()
	headlines.append({
		"text": tr("HL_SEED_REGULATION"),
		"key": "HL_SEED_REGULATION",
		"args": [],
		"category": "REGULATION",
		"severity": "WARNING",
		"round": 0,
		"seq": _next_seq(),
	})
	headlines.append({
		"text": tr("HL_SEED_MARKET"),
		"key": "HL_SEED_MARKET",
		"args": [],
		"category": "MARKET",
		"severity": "INFO",
		"round": 0,
		"seq": _next_seq(),
	})
	headlines.append({
		"text": tr("HL_SEED_TRANSIT"),
		"key": "HL_SEED_TRANSIT",
		"args": [],
		"category": "TRANSIT",
		"severity": "INFO",
		"round": 0,
		"seq": _next_seq(),
	})


## Clears headline history, marquee clocks, sequence counter, and market move
## tracking, then re-seeds the default ticker lines.
func reset() -> void:
	headlines.clear()
	_ticker_clock.clear()
	_headline_seq = 0
	_last_mid.clear()
	_seed_default_headlines()


# --- Live feed bindings: hazards, piracy, crisis deck, transit, market ---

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


func _on_crisis_drawn(c: Dictionary) -> void:
	post_headline(Loc.crisis_text(c), "CRISIS", "CRITICAL" if str(c.get("tier", "")) == "endgame" else "WARNING")


func _on_crisis_expired(c: Dictionary) -> void:
	post_headline_tr("HL_CRISIS_LIFTED", [Loc.crisis_name(c)], "CRISIS", "INFO")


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


func _on_order_executed(o: Dictionary, fallback_station: String = "earth") -> void:
	post_headline_tr("HL_FILL", [Loc.key_arg("ORDER_" + str(o.get("side", "")).to_upper()), int(o.get("qty", 0)), Loc.commodity_arg(str(o.get("commodity", "")), false), float(o.get("price", 0.0)), Loc.station_arg(str(o.get("station", fallback_station)))], "MARKET", "INFO")


func _book_mid(m: StationMarket, station: String, commodity: String) -> float:
	if m == null or not m.has_book(station, commodity):
		return 0.0
	return float(m.ladder(station, commodity, 1).get("mid_price", 0.0))


func _on_book_changed(m: StationMarket, station: String, commodity: String) -> void:
	var key: String = StationMarket.book_key(station, commodity)
	var mid: float = _book_mid(m, station, commodity)
	var prev: float = float(_last_mid.get(key, 0.0))
	_last_mid[key] = mid
	if prev <= 0.0 or mid <= 0.0:
		return
	var change: float = (mid - prev) / prev
	if absf(change) < MARKET_MOVE_THRESHOLD:
		return
	post_headline_tr("HL_MOVE_UP" if change > 0.0 else "HL_MOVE_DOWN", [Loc.commodity_arg(commodity), absf(change) * 100.0, mid, Loc.station_arg(station)], "MARKET", "INFO")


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
			"offset": marquee_offset(float(_ticker_clock.get(int(item["seq"]), 0.0)), w, view_width),
		})
	return out


func to_dict() -> Dictionary:
	return {
		"headlines_count": headlines.size(),
		"headline_seq": _headline_seq,
		"clocks_count": _ticker_clock.size(),
		"tracked_mids": _last_mid.size(),
	}
