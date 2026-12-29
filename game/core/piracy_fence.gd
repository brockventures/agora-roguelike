class_name PiracyFence
extends RefCounted
## Ceres fenced-loot storage & pricing extracted from Piracy (#280).
##
## Manages seized cargo lots exposed on the Ceres black market (30% discount off
## Piracy.REF_PRICE, +1 Heat penalty metadata unless bypassed by Transponders T2).

const FENCE_STATION: String = "ceres"
const FENCE_DISCOUNT_BPS: int = 3000
const FENCE_HEAT_PENALTY: int = 1
const FENCE_BYPASS_TRANSPONDER_TIER: int = 2

var _fenced_lots: Array[Dictionary] = []


## Discounted unit price in CR for seized loot fenced at Ceres (30% off REF_PRICE, #266).
static func fence_unit_price(commodity: String) -> int:
	var c := commodity.strip_edges().to_upper()
	if not Piracy.REF_PRICE.has(c):
		return 0
	var base_px: float = float(Piracy.REF_PRICE[c])
	return maxi(1, Transit.py_round(base_px * float(10000 - FENCE_DISCOUNT_BPS) / 10000.0))


## Records a seized cargo lot available for purchase on the Ceres black market (#266).
func record_fenced_lot(
	transit_id: String,
	commodity: String,
	qty: int,
	round_num: int,
	source: String = "surrender",
	origin: String = "",
	dest: String = ""
) -> Dictionary:
	var com: String = commodity.strip_edges().to_upper()
	if qty <= 0 or not Piracy.REF_PRICE.has(com):
		return {}
	var unit_px: int = PiracyFence.fence_unit_price(com)
	var full_px: int = maxi(1, Transit.py_round(float(Piracy.REF_PRICE[com])))
	var lot_id: String = "fence-%s" % (transit_id if not transit_id.is_empty() else ("%d-%d" % [round_num, _fenced_lots.size() + 1]))
	var lot: Dictionary = {
		"lot_id": lot_id,
		"transit_id": transit_id,
		"station": FENCE_STATION,
		"commodity": com,
		"qty": qty,
		"unit_price_cr": unit_px,
		"full_unit_price_cr": full_px,
		"discount_bps": FENCE_DISCOUNT_BPS,
		"round": maxi(0, round_num),
		"origin": origin,
		"destination": dest,
		"source": source,
	}
	_fenced_lots.append(lot)
	return lot.duplicate(true)


## Returns deep copies of active fenced cargo lots at `station` (only Ceres carries lots).
func fenced_lots(station: String = FENCE_STATION) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if station.strip_edges().to_lower() != FENCE_STATION:
		return out
	for lot in _fenced_lots:
		if int(lot.get("qty", 0)) > 0 and str(lot.get("station", FENCE_STATION)).to_lower() == FENCE_STATION:
			out.append(lot.duplicate(true))
	return out


## Purchases up to `qty` units of a fenced cargo lot at Ceres (30% discount, +1 Heat penalty metadata).
func buy_fenced_lot(lot_id: String, qty: int, available_cr: int, station: String = FENCE_STATION) -> Dictionary:
	if station.strip_edges().to_lower() != FENCE_STATION:
		return {"ok": false, "reason": "WRONG_STATION"}
	if qty <= 0:
		return {"ok": false, "reason": "INVALID_QTY"}
	var idx: int = -1
	for i in range(_fenced_lots.size()):
		if str(_fenced_lots[i].get("lot_id", "")) == lot_id:
			idx = i
			break
	if idx < 0:
		return {"ok": false, "reason": "LOT_NOT_FOUND"}
	var lot: Dictionary = _fenced_lots[idx]
	var have: int = int(lot.get("qty", 0))
	if have <= 0:
		return {"ok": false, "reason": "LOT_EMPTY"}
	var buy_qty: int = mini(qty, have)
	var unit_px: int = maxi(1, int(lot.get("unit_price_cr", PiracyFence.fence_unit_price(str(lot.get("commodity", ""))))))
	var cost: int = buy_qty * unit_px
	if available_cr < cost:
		return {"ok": false, "reason": "INSUFFICIENT_CR", "cost_cr": cost, "unit_price_cr": unit_px}
	var rem: int = have - buy_qty
	if rem <= 0:
		_fenced_lots.remove_at(idx)
	else:
		lot["qty"] = rem
	return {
		"ok": true,
		"reason": "",
		"lot_id": lot_id,
		"commodity": str(lot.get("commodity", "")),
		"qty": buy_qty,
		"remaining_qty": rem,
		"unit_price_cr": unit_px,
		"cost_cr": cost,
		"discount_bps": FENCE_DISCOUNT_BPS,
		"heat_penalty": FENCE_HEAT_PENALTY,
	}


func export_fenced_lots() -> Array[Dictionary]:
	return fenced_lots(FENCE_STATION)


func load_fenced_lots(rows: Array) -> void:
	_fenced_lots = []
	for r in rows:
		if not (r is Dictionary):
			continue
		var d: Dictionary = r
		var com: String = str(d.get("commodity", "")).strip_edges().to_upper()
		var qty: int = int(d.get("qty", 0))
		if qty <= 0 or not Piracy.REF_PRICE.has(com):
			continue
		var unit_px: int = maxi(1, int(d.get("unit_price_cr", PiracyFence.fence_unit_price(com))))
		var full_px: int = maxi(1, int(d.get("full_unit_price_cr", Transit.py_round(float(Piracy.REF_PRICE[com])))))
		_fenced_lots.append({
			"lot_id": str(d.get("lot_id", "fence-%d" % (_fenced_lots.size() + 1))),
			"transit_id": str(d.get("transit_id", "")),
			"station": FENCE_STATION,
			"commodity": com,
			"qty": qty,
			"unit_price_cr": unit_px,
			"full_unit_price_cr": full_px,
			"discount_bps": clampi(int(d.get("discount_bps", FENCE_DISCOUNT_BPS)), 0, 9999),
			"round": maxi(0, int(d.get("round", 0))),
			"origin": str(d.get("origin", "")),
			"destination": str(d.get("destination", "")),
			"source": str(d.get("source", "surrender")),
		})
