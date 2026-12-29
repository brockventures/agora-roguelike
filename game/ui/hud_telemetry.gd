class_name HudTelemetry
extends RefCounted
## Snapshot telemetry assembly and order-book ladder caching extracted from
## `res://ui/orbital_hud.gd` (#273).
##
## Holds no reference to `OrbitalHUD` so no RefCounted cycles can form.

var _ladder_cache_key: Array = []
var _ladder_cache: Dictionary = {}


func clear_ladder_cache() -> void:
	_ladder_cache_key = []
	_ladder_cache = {}


## Header text for the pace indicator: "PAUSED" or "1x" / "2x" / "5x".
static func speed_label(p_paused: bool, p_speed: int) -> String:
	return Loc.t("HUD_PAUSED") if p_paused else Loc.t("HUD_SPEED_FMT") % p_speed


static func stage_to_name(st: int) -> String:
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


static func normalize_commodity(c: String) -> String:
	var norm: String = Transit.normalize_commodity(c)
	if Transit.COMMODITIES.has(norm):
		return norm
	return ""


func get_ladder_fast_key(market: StationMarket, market_version: int, station: String, commodity: String, depth_levels: int) -> Array:
	return [
		market.get_instance_id() if market != null else 0,
		market_version,
		station,
		commodity,
		depth_levels,
	]


func get_header_telemetry(controller: RunController, viewport_width: float, viewport_height: float) -> Dictionary:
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
			stage_name = stage_to_name(d.stage)
		round_num = controller.get_current_round()
		progress = controller.get_round_progress()
		pending_bankrupt = controller.pending_bankruptcy
		if controller.sim_clock != null:
			is_paused = controller.sim_clock.paused
			sim_speed = controller.sim_clock.speed

	return {
		"viewport_size": [viewport_width, viewport_height],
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


func get_sidebar_telemetry(controller: RunController, market: StationMarket, market_version: int, station: String, commodity: String, depth_levels: int, include_contracts: bool = true) -> Dictionary:
	var base_quote: Dictionary = get_market_quote(station, commodity)
	var ladder: Dictionary = get_order_book_ladder(market, market_version, station, commodity, depth_levels)
	var cargo_qty: int = get_cargo_qty(controller, commodity)
	var all_cargo: Dictionary = {}
	if controller != null:
		all_cargo = controller.cargo.duplicate()

	var out: Dictionary = {
		"station": station,
		"commodity": commodity,
		"market_quote": base_quote,
		"order_book_ladder": ladder,
		"cargo_held": cargo_qty,
		"all_cargo": all_cargo,
	}
	if include_contracts:
		out["active_contracts_count"] = FleetView.active_contracts_count_of(controller)
		out["nearest_contract_deadline"] = FleetView.nearest_contract_deadline_of(controller)
		out["active_contracts"] = FleetView.active_contracts_of(controller)
		out["station_offers"] = FleetView.station_offers_of(controller, station)
	return out


func get_market_quote(station: String, commodity: String) -> Dictionary:
	var price: float = 50.0
	if Transit.BASE_PRICES.has(station) and Transit.BASE_PRICES[station].has(commodity):
		price = float(Transit.BASE_PRICES[station][commodity])

	var is_perish: bool = Transit.is_perishable(commodity)
	return {
		"station": station,
		"station_name": StationMarket.station_name(station),
		"commodity": commodity,
		"base_price_cr": price,
		"is_perishable": is_perish,
	}


func get_order_book_ladder(market: StationMarket, market_version: int, station: String, commodity: String, depth_levels: int) -> Dictionary:
	var key: Array = get_ladder_fast_key(market, market_version, station, commodity, depth_levels)
	if key == _ladder_cache_key and not _ladder_cache.is_empty():
		return _ladder_cache
	var out: Dictionary
	if market != null and market.has_book(station, commodity):
		out = market.ladder(station, commodity, depth_levels)
	else:
		var quote: Dictionary = get_market_quote(station, commodity)
		var base_px: float = quote["base_price_cr"]
		var spread: float = maxf(1.0, snappedf(base_px * 0.04, 0.5))
		var best_bid: float = maxf(1.0, snappedf(base_px - (spread * 0.5), 0.5))
		var best_ask: float = snappedf(base_px + (spread * 0.5), 0.5)
		var step: float = maxf(0.5, snappedf(spread * 0.5, 0.5))

		var bids: Array = []
		var asks: Array = []
		for i in depth_levels:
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
			"asks": asks,
		}
	_ladder_cache_key = key
	_ladder_cache = out
	return out


func get_cargo_qty(controller: RunController, commodity: String) -> int:
	var norm: String = normalize_commodity(commodity)
	if controller != null and controller.cargo.has(norm):
		return int(controller.cargo[norm])
	return 0


func to_dict() -> Dictionary:
	return {
		"ladder_cached": not _ladder_cache.is_empty(),
		"ladder_cache_key": _ladder_cache_key.duplicate(),
	}
