class_name ContractsSchema
extends RefCounted
## Schema constants, data loading, fallback tables, catalog queries, EV floor pricing,
## and untrusted-contract sanitization for res://data/contracts.json (#268).
##
## Extracted from Contracts so static schema/catalog logic lives in one pure,
## stateless-instance module with no back-reference to Contracts.

const DATA_PATH: String = "res://data/contracts.json"
const BPS: int = 10000

const DEFAULT_POST_EVERY_ROUNDS: int = 4
const DEFAULT_MAX_ACTIVE: int = 2
const DEFAULT_MAX_OFFERS: int = 3
const DEFAULT_FIRST_PENALTY_BPS: int = 2500
const DEFAULT_PENALTY_BPS: int = 5000
const DEFAULT_OVERSIZED_PROB_BPS: int = 3500
const DEFAULT_MIN_MARGIN_CR: int = 100
const DEFAULT_MIN_MARGIN_BPS: int = 1000
const DEFAULT_MIN_PARTIAL_PENALTY_BPS: int = 2500
const DEFAULT_MIN_PARTIAL_PENALTY_CR: int = 50
const DEFAULT_STREAK_START_COUNT: int = 3
const DEFAULT_STREAK_STEP_BPS: int = 500
const DEFAULT_STREAK_MAX_BPS: int = 2500

const MAX_LOADED_ROUND: int = 1000000
const MAX_LOADED_QTY: int = 1000000
const MAX_LOADED_CR: int = 1 << 40
const MAX_LOADED_CONTRACTS: int = 64

const LOT_STANDARD: String = "standard"
const LOT_OVERSIZED: String = "oversized"
const LOT_FLASH: String = "flash"

## Synodic Flash-Contract bonus parameters when Transit.ALIGNMENT_WINDOWS opens (#235).
const FLASH_PREMIUM_BPS: int = 19500
const FLASH_QTY_LO: int = 25
const FLASH_QTY_HI: int = 50
const FLASH_DEADLINE_BUFFER_ROUNDS: int = 1

const STATUS_AVAILABLE: String = "available"
const STATUS_ACTIVE: String = "active"
const STATUS_FULFILLED: String = "fulfilled"
const STATUS_EXPIRED: String = "expired"

static var _cache: Dictionary = {}


static func reset_cache() -> void:
	_cache = {}


static func load_data(path: String = DATA_PATH) -> Dictionary:
	if path == DATA_PATH and not _cache.is_empty():
		return _cache
	var parsed: Dictionary = CoreUtils.load_json_dict(path)
	var loaded: Dictionary = parsed if parsed.get("contracts") is Array else _fallback()
	if path == DATA_PATH:
		_cache = loaded
	return loaded


static func _fallback() -> Dictionary:
	return {
		"version": 1,
		"post_every_rounds": DEFAULT_POST_EVERY_ROUNDS,
		"max_active": DEFAULT_MAX_ACTIVE,
		"max_offers": DEFAULT_MAX_OFFERS,
		"standard_qty": [25, 65],
		"oversized_qty": [90, 180],
		"standard_deadline_rounds": [6, 10],
		"oversized_deadline_rounds": [10, 16],
		"standard_premium_bps": [13000, 16000],
		"oversized_premium_bps": [15000, 18500],
		"oversized_prob_bps": DEFAULT_OVERSIZED_PROB_BPS,
		"first_penalty_bps": DEFAULT_FIRST_PENALTY_BPS,
		"penalty_bps": DEFAULT_PENALTY_BPS,
		"min_margin_cr": DEFAULT_MIN_MARGIN_CR,
		"min_margin_bps": DEFAULT_MIN_MARGIN_BPS,
		"min_partial_penalty_bps": DEFAULT_MIN_PARTIAL_PENALTY_BPS,
		"min_partial_penalty_cr": DEFAULT_MIN_PARTIAL_PENALTY_CR,
		"streak_start_count": DEFAULT_STREAK_START_COUNT,
		"streak_step_bps": DEFAULT_STREAK_STEP_BPS,
		"streak_max_bps": DEFAULT_STREAK_MAX_BPS,
		"contracts": [
			{
				"id": "ceres_earth_ore",
				"name": "Bulk Ore Charter",
				"name_key": "CONTRACT_CERES_EARTH_ORE_NAME",
				"desc": "Haul raw asteroid ore from Ceres extraction yards to Earth orbital foundries.",
				"desc_key": "CONTRACT_CERES_EARTH_ORE_DESC",
				"commodity": "ORE",
				"origin": "ceres",
				"destination": "earth",
				"lot_type": LOT_STANDARD,
				"qty": 50,
				"deadline_rounds": 8,
				"reward_cr": 1950,
				"penalty_cr": 487,
			},
			{
				"id": "earth_ceres_food",
				"name": "Belt Ration Run",
				"name_key": "CONTRACT_EARTH_CERES_FOOD_NAME",
				"desc": "Deliver sealed hydroponic rations from Earth to Ceres before belt spoilage mounts.",
				"desc_key": "CONTRACT_EARTH_CERES_FOOD_DESC",
				"commodity": "FOOD",
				"origin": "earth",
				"destination": "ceres",
				"lot_type": LOT_STANDARD,
				"qty": 45,
				"deadline_rounds": 9,
				"reward_cr": 1890,
				"penalty_cr": 472,
			},
			{
				"id": "luna_ceres_fuel",
				"name": "Deep-Belt Propellant Tender",
				"name_key": "CONTRACT_LUNA_CERES_FUEL_NAME",
				"desc": "Ferry refined He-3 propellant from Lunar cracking domes out to Ceres.",
				"desc_key": "CONTRACT_LUNA_CERES_FUEL_DESC",
				"commodity": "FUEL",
				"origin": "luna",
				"destination": "ceres",
				"lot_type": LOT_STANDARD,
				"qty": 50,
				"deadline_rounds": 8,
				"reward_cr": 1800,
				"penalty_cr": 450,
			},
			{
				"id": "mars_ceres_machinery",
				"name": "Belt Tooling Shipment",
				"name_key": "CONTRACT_MARS_CERES_MACHINERY_NAME",
				"desc": "Ship heavy drilling assemblies from Mars manufactories to Ceres.",
				"desc_key": "CONTRACT_MARS_CERES_MACHINERY_DESC",
				"commodity": "MACHINERY",
				"origin": "mars",
				"destination": "ceres",
				"lot_type": LOT_STANDARD,
				"qty": 40,
				"deadline_rounds": 7,
				"reward_cr": 1720,
				"penalty_cr": 430,
			},
			{
				"id": "ceres_earth_frag",
				"name": "Inner-System Salvage Haul",
				"name_key": "CONTRACT_CERES_EARTH_FRAG_NAME",
				"desc": "Move recovered belt hull fragments from Ceres breakers to Earth recyclers.",
				"desc_key": "CONTRACT_CERES_EARTH_FRAG_DESC",
				"commodity": "FRAG",
				"origin": "ceres",
				"destination": "earth",
				"lot_type": LOT_STANDARD,
				"qty": 55,
				"deadline_rounds": 8,
				"reward_cr": 1650,
				"penalty_cr": 412,
			},
			{
				"id": "luna_mars_fuel",
				"name": "Ares Corridor Tanker",
				"name_key": "CONTRACT_LUNA_MARS_FUEL_NAME",
				"desc": "Supply Lunar propellant to Mars orbital staging depots.",
				"desc_key": "CONTRACT_LUNA_MARS_FUEL_DESC",
				"commodity": "FUEL",
				"origin": "luna",
				"destination": "mars",
				"lot_type": LOT_STANDARD,
				"qty": 45,
				"deadline_rounds": 7,
				"reward_cr": 1080,
				"penalty_cr": 270,
			},
			{
				"id": "earth_luna_food",
				"name": "Cislunar Commissary Lift",
				"name_key": "CONTRACT_EARTH_LUNA_FOOD_NAME",
				"desc": "Short-hop agricultural freight from Earth spaceports to Luna.",
				"desc_key": "CONTRACT_EARTH_LUNA_FOOD_DESC",
				"commodity": "FOOD",
				"origin": "earth",
				"destination": "luna",
				"lot_type": LOT_STANDARD,
				"qty": 45,
				"deadline_rounds": 6,
				"reward_cr": 1395,
				"penalty_cr": 348,
			},
			{
				"id": "mars_luna_machinery",
				"name": "Lunar Yard Heavy Freight",
				"name_key": "CONTRACT_MARS_LUNA_MACHINERY_NAME",
				"desc": "Oversized multi-bay machinery charter from Mars to Lunar shipyards.",
				"desc_key": "CONTRACT_MARS_LUNA_MACHINERY_DESC",
				"commodity": "MACHINERY",
				"origin": "mars",
				"destination": "luna",
				"lot_type": LOT_OVERSIZED,
				"qty": 130,
				"deadline_rounds": 12,
				"reward_cr": 4940,
				"penalty_cr": 1235,
			},
			{
				"id": "ceres_luna_ore",
				"name": "Orbital Smelter Convoy",
				"name_key": "CONTRACT_CERES_LUNA_ORE_NAME",
				"desc": "Oversized bulk ore convoy from Ceres to Lunar zero-g smelters.",
				"desc_key": "CONTRACT_CERES_LUNA_ORE_DESC",
				"commodity": "ORE",
				"origin": "ceres",
				"destination": "luna",
				"lot_type": LOT_OVERSIZED,
				"qty": 140,
				"deadline_rounds": 13,
				"reward_cr": 5040,
				"penalty_cr": 1260,
			},
		],
	}


static func post_every_rounds() -> int:
	return maxi(1, int(load_data().get("post_every_rounds", DEFAULT_POST_EVERY_ROUNDS)))


static func max_active() -> int:
	return maxi(1, int(load_data().get("max_active", DEFAULT_MAX_ACTIVE)))


static func max_offers() -> int:
	return maxi(1, int(load_data().get("max_offers", DEFAULT_MAX_OFFERS)))


static func first_penalty_bps() -> int:
	return clampi(int(load_data().get("first_penalty_bps", DEFAULT_FIRST_PENALTY_BPS)), 0, BPS)


static func penalty_bps() -> int:
	return clampi(int(load_data().get("penalty_bps", DEFAULT_PENALTY_BPS)), 0, BPS)


static func oversized_prob_bps() -> int:
	return clampi(int(load_data().get("oversized_prob_bps", DEFAULT_OVERSIZED_PROB_BPS)), 0, BPS)


## Novice survival (#162): first overdue contract costs first_penalty_bps (25%), later ones penalty_bps (50%).
static func penalty_bps_for_lapses(prior_lapses: int) -> int:
	return penalty_bps() if prior_lapses > 0 else first_penalty_bps()


static func penalty_for_reward(reward_cr: int, prior_lapses: int = 0) -> int:
	if reward_cr <= 0:
		return 0
	var rate: int = penalty_bps_for_lapses(prior_lapses)
	if rate <= 0:
		return 0
	return maxi(1, reward_cr * rate / BPS)


static func min_margin_cr() -> int:
	return maxi(0, CoreUtils.int_or(load_data().get("min_margin_cr", DEFAULT_MIN_MARGIN_CR), DEFAULT_MIN_MARGIN_CR))


static func min_margin_bps() -> int:
	return clampi(CoreUtils.int_or(load_data().get("min_margin_bps", DEFAULT_MIN_MARGIN_BPS), DEFAULT_MIN_MARGIN_BPS), 0, BPS)


static func min_partial_penalty_bps() -> int:
	return clampi(CoreUtils.int_or(load_data().get("min_partial_penalty_bps", DEFAULT_MIN_PARTIAL_PENALTY_BPS), DEFAULT_MIN_PARTIAL_PENALTY_BPS), 0, BPS)


static func min_partial_penalty_cr() -> int:
	return maxi(0, CoreUtils.int_or(load_data().get("min_partial_penalty_cr", DEFAULT_MIN_PARTIAL_PENALTY_CR), DEFAULT_MIN_PARTIAL_PENALTY_CR))


## Minimum contract reward guaranteeing positive expected value after origin cargo cost,
## route fuel burn, Belt Authority toll, and a modest profit margin floor (#228, #250, #252).
static func route_ev_floor(orig: String, dest: String, comm: String, qty: int) -> int:
	var canon_comm: String = Transit.normalize_commodity(comm)
	var base_orig: float = float(Transit.BASE_PRICES.get(orig, {}).get(canon_comm, 10.0))
	var buy_cost: int = int(ceil(base_orig * float(maxi(0, qty))))
	var route = Transit.get_route(orig, dest, 0)
	var fuel_units: int = int(route["fuel"]) if route != null else 0
	var fuel_px: float = float(Transit.BASE_PRICES.get(orig, {}).get("FUEL", 15.0))
	var fuel_cost: int = int(ceil(fuel_px * float(fuel_units)))
	var toll: int = Transit.calculate_toll(orig, dest)
	var margin: int = maxi(min_margin_cr(), buy_cost * min_margin_bps() / BPS)
	return buy_cost + fuel_cost + toll + margin


## Reward bonus in bps earned on the corporation's `completed_count`-th fulfilled contract.
## Begins on the 3rd fulfillment (+5%) and climbs +5% per fulfillment up to +25%.
static func streak_bonus_bps(completed_count: int) -> int:
	var data: Dictionary = load_data()
	var start_at: int = maxi(1, CoreUtils.int_or(data.get("streak_start_count", DEFAULT_STREAK_START_COUNT), DEFAULT_STREAK_START_COUNT))
	if completed_count < start_at:
		return 0
	var step_bps: int = maxi(0, CoreUtils.int_or(data.get("streak_step_bps", DEFAULT_STREAK_STEP_BPS), DEFAULT_STREAK_STEP_BPS))
	var max_bps: int = clampi(CoreUtils.int_or(data.get("streak_max_bps", DEFAULT_STREAK_MAX_BPS), DEFAULT_STREAK_MAX_BPS), 0, BPS)
	return mini(max_bps, (completed_count - start_at + 1) * step_bps)


static func ids() -> Array[String]:
	var id_list: Array[String] = []
	var rows = load_data().get("contracts", [])
	if rows is Array:
		for row in rows:
			if row is Dictionary and str(row.get("id", "")) != "":
				id_list.append(str(row["id"]))
	return id_list


static func canonical_id(template_id: String) -> String:
	var k: String = template_id.strip_edges().to_lower()
	if k == "":
		return ""
	return k if ids().has(k) else ""


static func raw_entry(canon: String) -> Dictionary:
	if canon == "":
		return {}
	var rows = load_data().get("contracts", [])
	if rows is Array:
		for row in rows:
			if row is Dictionary and str(row.get("id", "")) == canon:
				return row
	return {}


static func entry(template_id: String) -> Dictionary:
	var row: Dictionary = raw_entry(canonical_id(template_id))
	return row.duplicate(true) if not row.is_empty() else {}


static func contract_name(template_id: String) -> String:
	var canon: String = canonical_id(template_id)
	var row: Dictionary = raw_entry(canon)
	if row.is_empty():
		return ""
	return Loc.data_text(str(row.get("name_key", "")), str(row.get("name", canon)))


static func contract_summary(template_id: String) -> String:
	var canon: String = canonical_id(template_id)
	var row: Dictionary = raw_entry(canon)
	if row.is_empty():
		return ""
	return Loc.data_text(str(row.get("desc_key", "")), str(row.get("desc", "")))


static func catalog() -> Array[Dictionary]:
	var items: Array[Dictionary] = []
	for canon in ids():
		var row: Dictionary = entry(canon)
		row["display_name"] = contract_name(canon)
		row["summary"] = contract_summary(canon)
		items.append(row)
	return items


## Lowest equilibrium base-price station for `commodity` (matching agora/contracts.py:_post_locked).
static func cheapest_station_for(commodity: String) -> String:
	var canon_comm: String = Transit.normalize_commodity(commodity)
	var best_station: String = Transit.STATIONS[0]
	var best_px: float = INF
	for st in Transit.STATIONS:
		var px: float = float(Transit.BASE_PRICES.get(st, {}).get(canon_comm, INF))
		if px < best_px:
			best_px = px
			best_station = st
	return best_station


## Convenience factory for constructing a canonical station-to-station delivery contract Dictionary.
static func make_contract(
	commodity: String,
	qty: int,
	origin: String,
	destination: String,
	reward_cr: int,
	penalty_cr: int,
	deadline_round: int,
	contract_id: String = "",
	posted_round: int = 0,
	lot_type: String = LOT_STANDARD
) -> Dictionary:
	var raw: Dictionary = {
		"id": contract_id,
		"commodity": commodity,
		"qty": qty,
		"origin": origin,
		"destination": destination,
		"reward_cr": reward_cr,
		"penalty_cr": penalty_cr,
		"deadline_round": deadline_round,
		"posted_round": posted_round,
		"lot_type": lot_type,
	}
	return sanitize_contract(raw)


## Validates and normalizes an untrusted contract Dictionary; returns {} if invalid.
static func sanitize_contract(raw, prior_lapses: int = 0) -> Dictionary:
	if not (raw is Dictionary):
		return {}
	var d: Dictionary = raw
	var comm: String = Transit.normalize_commodity(str(d.get("commodity", "")))
	if not Transit.COMMODITIES.has(comm):
		return {}
	var orig: String = str(d.get("origin", "")).strip_edges().to_lower()
	var dest: String = str(d.get("destination", "")).strip_edges().to_lower()
	if not Transit.STATIONS.has(orig) or not Transit.STATIONS.has(dest) or orig == dest:
		return {}
	var raw_qty = d.get("qty", 0)
	if not (raw_qty is int or raw_qty is float):
		return {}
	var total_qty: int = clampi(int(raw_qty), 0, MAX_LOADED_QTY)
	if total_qty <= 0:
		return {}
	var delivered: int = 0
	if d.has("qty_delivered") and (d["qty_delivered"] is int or d["qty_delivered"] is float):
		delivered = clampi(int(d["qty_delivered"]), 0, total_qty - 1)
	elif d.has("qty_remaining") and (d["qty_remaining"] is int or d["qty_remaining"] is float):
		var rem_in: int = clampi(int(d["qty_remaining"]), 1, total_qty)
		delivered = total_qty - rem_in
	var remaining: int = total_qty - delivered

	var raw_deadline = d.get("deadline_round", -1)
	if not (raw_deadline is int or raw_deadline is float):
		return {}
	var deadline: int = clampi(int(raw_deadline), -1, MAX_LOADED_ROUND)
	if deadline < 0:
		return {}

	var raw_reward = d.get("reward_cr", 0)
	if not (raw_reward is int or raw_reward is float):
		return {}
	var reward: int = clampi(int(raw_reward), 0, MAX_LOADED_CR)

	var pen: int = 0
	if d.has("penalty_cr"):
		var raw_pen = d.get("penalty_cr", 0)
		if not (raw_pen is int or raw_pen is float):
			return {}
		pen = clampi(int(raw_pen), 0, MAX_LOADED_CR)
	else:
		pen = penalty_for_reward(reward, prior_lapses)

	var posted: int = clampi(CoreUtils.int_or(d.get("posted_round", 0), 0), 0, deadline)
	var accepted: int = clampi(CoreUtils.int_or(d.get("accepted_round", 0), 0), 0, MAX_LOADED_ROUND)
	var lot_raw: String = str(d.get("lot_type", "")).strip_edges().to_lower()
	var lot: String = LOT_STANDARD
	if lot_raw == LOT_OVERSIZED:
		lot = LOT_OVERSIZED
	elif lot_raw == LOT_FLASH:
		lot = LOT_FLASH
	var cid: String = str(d.get("id", "")).strip_edges()
	var st_raw: String = str(d.get("status", STATUS_AVAILABLE)).strip_edges().to_lower()
	var status: String = st_raw if st_raw in [STATUS_AVAILABLE, STATUS_ACTIVE, STATUS_FULFILLED, STATUS_EXPIRED] else STATUS_AVAILABLE

	var norm: Dictionary = {
		"id": cid,
		"commodity": comm,
		"qty": total_qty,
		"qty_delivered": delivered,
		"qty_remaining": remaining,
		"origin": orig,
		"destination": dest,
		"reward_cr": reward,
		"penalty_cr": pen,
		"deadline_round": deadline,
		"posted_round": posted,
		"accepted_round": accepted,
		"lot_type": lot,
		"status": status,
	}
	if d.has("origin_visited") and d["origin_visited"] is bool and bool(d["origin_visited"]):
		norm["origin_visited"] = true
	if lot == LOT_FLASH:
		norm["flash"] = true
		var corr_id: String = str(d.get("corridor_id", "")).strip_edges().to_lower()
		if corr_id != "":
			norm["corridor_id"] = corr_id
	var tmpl: String = canonical_id(str(d.get("template_id", "")))
	if tmpl != "":
		norm["template_id"] = tmpl
	return norm


static func pair_bounds(data: Dictionary, key: String, fallback_lo: int, fallback_hi: int) -> Vector2i:
	var raw = data.get(key, [])
	if raw is Array and (raw as Array).size() >= 2:
		var a: int = CoreUtils.int_or((raw as Array)[0], fallback_lo)
		var b: int = CoreUtils.int_or((raw as Array)[1], fallback_hi)
		return Vector2i(mini(a, b), maxi(a, b))
	return Vector2i(fallback_lo, fallback_hi)


## Returns Transit.ALIGNMENT_WINDOWS entries whose synodic launch window opens exactly on `round_num`.
static func opening_alignment_windows(round_num: int) -> Array[Dictionary]:
	var opening: Array[Dictionary] = []
	if round_num <= 0:
		return opening
	for w in Transit.ALIGNMENT_WINDOWS:
		var period: int = int(w.get("period_rounds", 0))
		var offsets = w.get("window_offsets", [])
		if period <= 0 or not (offsets is Array) or (offsets as Array).is_empty():
			continue
		if (round_num % period) == int((offsets as Array)[0]):
			opening.append(w)
	return opening


static func serialize_entry(c: Dictionary, forced_status: String) -> Dictionary:
	var entry_out: Dictionary = {
		"id": str(c.get("id", "")),
		"commodity": str(c.get("commodity", "")),
		"qty": int(c.get("qty", 0)),
		"qty_delivered": int(c.get("qty_delivered", 0)),
		"qty_remaining": int(c.get("qty_remaining", 0)),
		"origin": str(c.get("origin", "")),
		"destination": str(c.get("destination", "")),
		"reward_cr": int(c.get("reward_cr", 0)),
		"penalty_cr": int(c.get("penalty_cr", 0)),
		"deadline_round": int(c.get("deadline_round", 0)),
		"posted_round": int(c.get("posted_round", 0)),
		"accepted_round": int(c.get("accepted_round", 0)),
		"lot_type": str(c.get("lot_type", LOT_STANDARD)),
		"status": forced_status,
	}
	if bool(c.get("origin_visited", false)):
		entry_out["origin_visited"] = true
	if str(c.get("lot_type", "")) == LOT_FLASH:
		entry_out["flash"] = true
		var corr_id: String = str(c.get("corridor_id", "")).strip_edges().to_lower()
		if corr_id != "":
			entry_out["corridor_id"] = corr_id
	var tmpl: String = canonical_id(str(c.get("template_id", "")))
	if tmpl != "":
		entry_out["template_id"] = tmpl
	return entry_out
