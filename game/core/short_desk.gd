class_name ShortDesk
extends RefCounted
## Collateralized commodity short-selling desk ("Short the Sun", #235).
##
## Players post 30% initial margin CR to borrow and sell short up to 50% of their ship's
## cargo capacity. Open positions accrue a 2% borrow fee per round on mark-to-market notional,
## face mark-to-market margin calls if equity drops below 15% maintenance margin (forced
## liquidation if cash cannot meet the call), and may be covered at any station in Sol.
## All money is integer CR; state serializes defensively in to_dict()/from_dict().

const BPS: int = 10000
## 30% initial margin posted in CR when opening a short.
const INITIAL_MARGIN_BPS: int = 3000
## Maximum aggregate short units as a share of ship cargo_capacity (50%).
const HOLD_CAP_BPS: int = 5000
## 2% borrow fee per round charged on current mark-to-market notional.
const BORROW_FEE_BPS: int = 200
## 15% maintenance margin threshold for mark-to-market margin calls.
const MAINTENANCE_MARGIN_BPS: int = 1500

const MAX_LOADED_POSITIONS: int = 64
const MAX_LOADED_QTY: int = 1000000
const MAX_LOADED_PRICE: int = 10000000
const MAX_LOADED_CR: int = 1 << 40
const MAX_LOADED_ROUND: int = 1000000

## Open short positions. Each entry:
##   id, commodity, qty, entry_station, entry_price, collateral_cr,
##   opened_round, borrow_fees_paid, last_mark_price.
var positions: Array[Dictionary] = []
var next_seq: int = 1
var realized_pnl_cr: int = 0
var total_borrow_fees_cr: int = 0
var total_margin_calls_cr: int = 0
var covered_count: int = 0
var liquidated_count: int = 0
var last_round: int = -1


## Maximum total short units permitted for a ship with `cargo_capacity`.
static func max_short_units(cargo_capacity: int) -> int:
	if cargo_capacity <= 0:
		return 0
	return cargo_capacity * HOLD_CAP_BPS / BPS


## Initial CR margin required to short `qty` units at `entry_price` (30%, min 1 CR).
static func initial_margin_for(qty: int, entry_price: int) -> int:
	if qty <= 0 or entry_price <= 0:
		return 0
	return maxi(1, qty * entry_price * INITIAL_MARGIN_BPS / BPS)


## Per-round borrow fee in CR on `qty` units marked at `mark_price` (2%, min 1 CR).
static func borrow_fee_for(qty: int, mark_price: int) -> int:
	if qty <= 0 or mark_price <= 0:
		return 0
	return maxi(1, qty * mark_price * BORROW_FEE_BPS / BPS)


## Maintenance margin required in CR for `qty` units marked at `mark_price` (15%, min 1 CR).
static func maintenance_margin_for(qty: int, mark_price: int) -> int:
	if qty <= 0 or mark_price <= 0:
		return 0
	return maxi(1, qty * mark_price * MAINTENANCE_MARGIN_BPS / BPS)


## Unrealized PnL for a short position: profitable when `mark_price < entry_price`.
static func unrealized_pnl(qty: int, entry_price: int, mark_price: int) -> int:
	return (entry_price - mark_price) * qty


func is_empty() -> bool:
	return (
		positions.is_empty()
		and realized_pnl_cr == 0
		and total_borrow_fees_cr == 0
		and total_margin_calls_cr == 0
		and covered_count == 0
		and liquidated_count == 0
	)


func has_any() -> bool:
	return not is_empty()


func has_open() -> bool:
	return not positions.is_empty()


func total_shorted_qty() -> int:
	var total: int = 0
	for p in positions:
		total += maxi(0, int(p.get("qty", 0)))
	return total


func remaining_short_capacity(cargo_capacity: int) -> int:
	return maxi(0, max_short_units(cargo_capacity) - total_shorted_qty())


func total_collateral_cr() -> int:
	var total: int = 0
	for p in positions:
		total += maxi(0, int(p.get("collateral_cr", 0)))
	return total


func open_positions() -> Array[Dictionary]:
	var snap: Array[Dictionary] = []
	for p in positions:
		snap.append(p.duplicate(true))
	return snap


func get_position(position_id: String) -> Dictionary:
	var target: String = position_id.strip_edges()
	if target == "":
		return {}
	for p in positions:
		if str(p.get("id", "")) == target:
			return p.duplicate(true)
	return {}


## Aggregate mark-to-market unrealized PnL across all open short positions.
func total_unrealized_pnl(mark_prices: Dictionary = {}) -> int:
	var total: int = 0
	for p in positions:
		var comm: String = str(p.get("commodity", ""))
		var fallback: int = int(p.get("last_mark_price", p.get("entry_price", 1)))
		var mp: int = _mark_price_for(comm, mark_prices, fallback)
		total += unrealized_pnl(int(p.get("qty", 0)), int(p.get("entry_price", 1)), mp)
	return total


## Total marked equity of all open short positions (collateral + unrealized PnL).
## Negative when unrealized losses exceed posted collateral (balance-sheet liability).
func equity_value(mark_prices: Dictionary = {}) -> int:
	return total_collateral_cr() + total_unrealized_pnl(mark_prices)


func _mark_price_for(commodity: String, mark_prices: Dictionary, fallback: int) -> int:
	if mark_prices.has(commodity):
		var v = mark_prices[commodity]
		if v is int or v is float:
			return maxi(1, int(v))
	return maxi(1, fallback)


func _alloc_id() -> String:
	while true:
		var candidate: String = "sh_%d" % next_seq
		next_seq += 1
		var exists: bool = false
		for p in positions:
			if str(p.get("id", "")) == candidate:
				exists = true
				break
		if not exists:
			return candidate
	return "sh_%d" % next_seq


## Pure eligibility check for opening a short position.
## Reasons: RUN_OVER, IN_TRANSIT, INVALID_STATION, INVALID_COMMODITY, INVALID_QTY,
##          INVALID_PRICE, EXCEEDS_HOLD_CAP, INSUFFICIENT_MARGIN.
func can_open(
	commodity: String,
	qty: int,
	entry_price: int,
	station: String,
	available_cr: int,
	cargo_capacity: int,
	is_docked: bool = true,
	run_over: bool = false
) -> Dictionary:
	var comm: String = Transit.normalize_commodity(commodity)
	var st: String = station.strip_edges().to_lower()
	var margin: int = initial_margin_for(qty, entry_price)
	var cap: int = max_short_units(cargo_capacity)
	var rem_cap: int = remaining_short_capacity(cargo_capacity)
	var res: Dictionary = {
		"ok": false,
		"reason": "",
		"commodity": comm,
		"qty": qty,
		"entry_price": entry_price,
		"entry_station": st,
		"margin_cr": margin,
		"max_units": cap,
		"remaining_units": rem_cap,
	}
	if run_over:
		res["reason"] = "RUN_OVER"
	elif not is_docked:
		res["reason"] = "IN_TRANSIT"
	elif not Transit.STATIONS.has(st):
		res["reason"] = "INVALID_STATION"
	elif not Transit.COMMODITIES.has(comm):
		res["reason"] = "INVALID_COMMODITY"
	elif qty <= 0:
		res["reason"] = "INVALID_QTY"
	elif entry_price <= 0:
		res["reason"] = "INVALID_PRICE"
	elif qty > rem_cap:
		res["reason"] = "EXCEEDS_HOLD_CAP"
	elif available_cr < margin:
		res["reason"] = "INSUFFICIENT_MARGIN"
	else:
		res["ok"] = true
	return res


## Opens a collateralized short position. Mutates nothing on refusal.
## Returns can_open() fields plus `position` when ok.
func open_position(
	commodity: String,
	qty: int,
	entry_price: int,
	station: String,
	current_round: int,
	available_cr: int,
	cargo_capacity: int,
	is_docked: bool = true,
	run_over: bool = false
) -> Dictionary:
	var check: Dictionary = can_open(commodity, qty, entry_price, station, available_cr, cargo_capacity, is_docked, run_over)
	if not bool(check["ok"]):
		return check
	var pos: Dictionary = {
		"id": _alloc_id(),
		"commodity": str(check["commodity"]),
		"qty": qty,
		"entry_station": str(check["entry_station"]),
		"entry_price": entry_price,
		"collateral_cr": int(check["margin_cr"]),
		"opened_round": clampi(current_round, 0, MAX_LOADED_ROUND),
		"borrow_fees_paid": 0,
		"last_mark_price": entry_price,
	}
	positions.append(pos)
	check["position"] = pos.duplicate(true)
	check["remaining_units"] = remaining_short_capacity(cargo_capacity)
	return check


## Covers an open short position at any docked station at `cover_price`.
## Returns {ok, reason, position, pnl_cr, settlement_cr, cr_delta, shortfall_cr}.
func cover_position(
	position_id: String,
	station: String,
	cover_price: int,
	current_round: int,
	available_cr: int,
	is_docked: bool = true,
	run_over: bool = false
) -> Dictionary:
	var res: Dictionary = {
		"ok": false,
		"reason": "",
		"position": {},
		"pnl_cr": 0,
		"settlement_cr": 0,
		"cr_delta": 0,
		"shortfall_cr": 0,
	}
	if run_over:
		res["reason"] = "RUN_OVER"
		return res
	if not is_docked:
		res["reason"] = "IN_TRANSIT"
		return res
	var st: String = station.strip_edges().to_lower()
	if not Transit.STATIONS.has(st):
		res["reason"] = "INVALID_STATION"
		return res
	if cover_price <= 0:
		res["reason"] = "INVALID_PRICE"
		return res
	var target: String = position_id.strip_edges()
	var idx: int = -1
	for i in range(positions.size()):
		if str(positions[i].get("id", "")) == target:
			idx = i
			break
	if idx < 0:
		res["reason"] = "NOT_FOUND"
		return res

	var pos: Dictionary = positions[idx]
	positions.remove_at(idx)
	var qty: int = int(pos["qty"])
	var entry_px: int = int(pos["entry_price"])
	var collateral: int = int(pos["collateral_cr"])
	var pnl: int = unrealized_pnl(qty, entry_px, cover_price)
	var settlement: int = collateral + pnl
	var cr_delta: int = 0
	var shortfall: int = 0
	if settlement >= 0:
		cr_delta = settlement
	else:
		var owed: int = -settlement
		var paid: int = mini(owed, maxi(0, available_cr))
		cr_delta = -paid
		shortfall = owed - paid

	realized_pnl_cr += pnl
	covered_count += 1
	pos["cover_station"] = st
	pos["cover_price"] = cover_price
	pos["cover_round"] = clampi(current_round, 0, MAX_LOADED_ROUND)
	pos["realized_pnl_cr"] = pnl
	res["ok"] = true
	res["position"] = pos.duplicate(true)
	res["pnl_cr"] = pnl
	res["settlement_cr"] = settlement
	res["cr_delta"] = cr_delta
	res["shortfall_cr"] = shortfall
	return res


## Advances open short positions by one round boundary:
##   1. Charges the 2% per-round borrow fee against mark-to-market notional.
##   2. Evaluates equity vs 15% maintenance margin; triggers margin calls to top up from
##      `available_cr` or force-liquidates positions whose call cannot be covered.
## Idempotent per `round_num` (skips if `round_num <= last_round`).
func advance_round(round_num: int, mark_prices: Dictionary, available_cr: int) -> Dictionary:
	var liquidated: Array[Dictionary] = []
	var margin_calls: Array[Dictionary] = []
	var out: Dictionary = {
		"borrow_fee_cr": 0,
		"fees_paid_cr": 0,
		"margin_call_cr": 0,
		"shortfall_cr": 0,
		"cr_delta": 0,
		"net_pnl": 0,
		"liquidated": liquidated,
		"margin_calls": margin_calls,
		"positions_open": positions.size(),
	}
	if round_num >= 0 and round_num <= last_round:
		return out
	if round_num >= 0:
		last_round = round_num
	if positions.is_empty():
		return out

	var remaining_cr: int = maxi(0, available_cr)
	var fees_due: int = 0
	var fees_paid: int = 0
	var calls_paid: int = 0
	var shortfall: int = 0
	var liq_pnl: int = 0
	var kept: Array[Dictionary] = []

	for pos in positions:
		var pid: String = str(pos["id"])
		var comm: String = str(pos["commodity"])
		var qty: int = int(pos["qty"])
		var entry_px: int = int(pos["entry_price"])
		var comm_fallback: int = _mark_price_for(comm, mark_prices, int(pos.get("last_mark_price", entry_px)))
		var mp: int = _mark_price_for(pid, mark_prices, comm_fallback)
		pos["last_mark_price"] = mp

		# 1. Borrow fee (2% per round on mark-to-market notional).
		var fee: int = borrow_fee_for(qty, mp)
		fees_due += fee
		pos["borrow_fees_paid"] = int(pos.get("borrow_fees_paid", 0)) + fee
		var paid_fee: int = mini(fee, remaining_cr)
		remaining_cr -= paid_fee
		fees_paid += paid_fee
		var unpaid_fee: int = fee - paid_fee
		if unpaid_fee > 0:
			var from_col: int = mini(unpaid_fee, maxi(0, int(pos["collateral_cr"])))
			pos["collateral_cr"] = int(pos["collateral_cr"]) - from_col
			shortfall += (unpaid_fee - from_col)

		# 2. Mark-to-market maintenance margin check (15%).
		var pnl: int = unrealized_pnl(qty, entry_px, mp)
		var equity: int = int(pos["collateral_cr"]) + pnl
		var maint_req: int = maintenance_margin_for(qty, mp)
		if equity < maint_req:
			var call_amt: int = maint_req - equity
			if remaining_cr >= call_amt:
				remaining_cr -= call_amt
				pos["collateral_cr"] = int(pos["collateral_cr"]) + call_amt
				calls_paid += call_amt
				margin_calls.append({
					"id": str(pos["id"]),
					"commodity": comm,
					"call_cr": call_amt,
					"mark_price": mp,
					"liquidated": false,
				})
				kept.append(pos)
			else:
				# Forced margin-call liquidation at current mark price.
				var settlement: int = int(pos["collateral_cr"]) + pnl
				if settlement >= 0:
					remaining_cr += settlement
				else:
					var owed: int = -settlement
					var paid_liq: int = mini(owed, remaining_cr)
					remaining_cr -= paid_liq
					shortfall += (owed - paid_liq)
				realized_pnl_cr += pnl
				liq_pnl += pnl
				liquidated_count += 1
				var liq_copy: Dictionary = pos.duplicate(true)
				liq_copy["liquidated_price"] = mp
				liq_copy["liquidated_round"] = round_num
				liq_copy["realized_pnl_cr"] = pnl
				liquidated.append(liq_copy)
				margin_calls.append({
					"id": str(pos["id"]),
					"commodity": comm,
					"call_cr": call_amt,
					"mark_price": mp,
					"liquidated": true,
				})
		else:
			kept.append(pos)

	positions = kept
	total_borrow_fees_cr += fees_due
	total_margin_calls_cr += calls_paid

	out["borrow_fee_cr"] = fees_due
	out["fees_paid_cr"] = fees_paid
	out["margin_call_cr"] = calls_paid
	out["shortfall_cr"] = shortfall
	out["cr_delta"] = remaining_cr - maxi(0, available_cr)
	out["net_pnl"] = liq_pnl
	out["liquidated"] = liquidated
	out["margin_calls"] = margin_calls
	out["positions_open"] = positions.size()
	return out


## Liquidates/forfeits all short state on Chapter 11 bankruptcy.
func reset_for_new_corp() -> void:
	positions.clear()
	realized_pnl_cr = 0
	total_borrow_fees_cr = 0
	total_margin_calls_cr = 0
	covered_count = 0
	liquidated_count = 0
	last_round = -1


func to_dict() -> Dictionary:
	var pos_out: Array = []
	for p in positions:
		pos_out.append({
			"id": str(p.get("id", "")),
			"commodity": str(p.get("commodity", "")),
			"qty": int(p.get("qty", 0)),
			"entry_station": str(p.get("entry_station", "")),
			"entry_price": int(p.get("entry_price", 1)),
			"collateral_cr": int(p.get("collateral_cr", 0)),
			"opened_round": int(p.get("opened_round", 0)),
			"borrow_fees_paid": int(p.get("borrow_fees_paid", 0)),
			"last_mark_price": int(p.get("last_mark_price", p.get("entry_price", 1))),
		})
	return {
		"positions": pos_out,
		"next_seq": clampi(next_seq, 1, MAX_LOADED_ROUND),
		"realized_pnl_cr": clampi(realized_pnl_cr, -MAX_LOADED_CR, MAX_LOADED_CR),
		"total_borrow_fees_cr": clampi(total_borrow_fees_cr, 0, MAX_LOADED_CR),
		"total_margin_calls_cr": clampi(total_margin_calls_cr, 0, MAX_LOADED_CR),
		"covered_count": clampi(covered_count, 0, MAX_LOADED_ROUND),
		"liquidated_count": clampi(liquidated_count, 0, MAX_LOADED_ROUND),
		"last_round": clampi(last_round, -1, MAX_LOADED_ROUND),
	}


static func from_dict(raw) -> ShortDesk:
	var desk := ShortDesk.new()
	if not (raw is Dictionary):
		return desk
	var d: Dictionary = raw
	desk.next_seq = clampi(_int_or(d.get("next_seq", 1), 1), 1, MAX_LOADED_ROUND)
	desk.realized_pnl_cr = clampi(_int_or(d.get("realized_pnl_cr", 0), 0), -MAX_LOADED_CR, MAX_LOADED_CR)
	desk.total_borrow_fees_cr = clampi(_int_or(d.get("total_borrow_fees_cr", 0), 0), 0, MAX_LOADED_CR)
	desk.total_margin_calls_cr = clampi(_int_or(d.get("total_margin_calls_cr", 0), 0), 0, MAX_LOADED_CR)
	desk.covered_count = clampi(_int_or(d.get("covered_count", 0), 0), 0, MAX_LOADED_ROUND)
	desk.liquidated_count = clampi(_int_or(d.get("liquidated_count", 0), 0), 0, MAX_LOADED_ROUND)
	desk.last_round = clampi(_int_or(d.get("last_round", -1), -1), -1, MAX_LOADED_ROUND)

	var seen_ids: Dictionary = {}
	var raw_pos = d.get("positions", [])
	if raw_pos is Array:
		for item in raw_pos:
			if desk.positions.size() >= MAX_LOADED_POSITIONS:
				break
			if not (item is Dictionary):
				continue
			var p: Dictionary = item
			var comm: String = Transit.normalize_commodity(str(p.get("commodity", "")))
			if not Transit.COMMODITIES.has(comm):
				continue
			var st: String = str(p.get("entry_station", "")).strip_edges().to_lower()
			if not Transit.STATIONS.has(st):
				continue
			var qty: int = clampi(_int_or(p.get("qty", 0), 0), 0, MAX_LOADED_QTY)
			var entry_px: int = clampi(_int_or(p.get("entry_price", 0), 0), 0, MAX_LOADED_PRICE)
			if qty <= 0 or entry_px <= 0:
				continue
			var pid: String = str(p.get("id", "")).strip_edges()
			if pid == "" or seen_ids.has(pid):
				pid = desk._alloc_id()
			seen_ids[pid] = true
			desk.positions.append({
				"id": pid,
				"commodity": comm,
				"qty": qty,
				"entry_station": st,
				"entry_price": entry_px,
				"collateral_cr": clampi(_int_or(p.get("collateral_cr", 0), 0), 0, MAX_LOADED_CR),
				"opened_round": clampi(_int_or(p.get("opened_round", 0), 0), 0, MAX_LOADED_ROUND),
				"borrow_fees_paid": clampi(_int_or(p.get("borrow_fees_paid", 0), 0), 0, MAX_LOADED_CR),
				"last_mark_price": clampi(_int_or(p.get("last_mark_price", entry_px), entry_px), 1, MAX_LOADED_PRICE),
			})
	return desk


static func _int_or(v, fallback: int = 0) -> int:
	return int(v) if (v is int or v is float) else fallback
