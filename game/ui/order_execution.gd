class_name OrderExecution
extends RefCounted
## Order sizing, validation, solvency gating, execution, and rejection messages
## extracted from `res://ui/gamepad_focus.gd` (#273).
## Pure static helpers with zero reference to `GamepadFocus` so no RefCounted cycles form.


## Computes the maximum order quantity allowed for side, commodity, and station based on inventory, capacity, and liquid capital.
static func get_max_allowed_quantity(
	hud: OrbitalHUD,
	is_buy: bool,
	quote: Dictionary,
	max_order_qty: int,
	station_avail_override: int = -1,
) -> int:
	if hud == null:
		return max_order_qty
	var rc: RunController = hud.controller
	if rc == null:
		return max_order_qty
	var station: String = hud.active_station
	var commodity: String = hud.active_commodity
	var px: float = float(quote.get("price", 0.0))
	var avail_qty: int = int(quote.get("available_qty", 0))

	var mkt: StationMarket = hud.market
	var use_book: bool = mkt != null and mkt.has_book(station, commodity)
	var station_avail: int = 0
	if station_avail_override >= 0:
		station_avail = station_avail_override
	elif use_book:
		var sweep: Dictionary = mkt.sweep_quote(station, commodity, "BUY" if is_buy else "SELL", max_order_qty, px if px > 0.0 else 999999.0)
		station_avail = int(sweep.get("filled", 0))
	else:
		station_avail = avail_qty if avail_qty > 0 else max_order_qty

	return calc_max_allowed_qty(rc, mkt, use_book, station, commodity, is_buy, px, station_avail)


static func calc_max_allowed_qty(
	rc: RunController,
	mkt: StationMarket,
	use_book: bool,
	station: String,
	commodity: String,
	is_buy: bool,
	px: float,
	station_avail: int,
) -> int:
	if is_buy:
		var max_buy: int = station_avail
		var remaining_capacity: int = rc.get_remaining_cargo_capacity()
		max_buy = mini(max_buy, remaining_capacity)
		if rc.trade_cap_qty() > 0:
			max_buy = mini(max_buy, rc.audit_units_remaining())
		if px > 0.0 and max_buy > 0:
			var check_solvency: bool = not bool(rc.assess()["insolvent"])
			var snap: Dictionary = rc.snapshot() if check_solvency else {}
			var post_cargo: Dictionary = (snap.get("cargo", {}) as Dictionary).duplicate() if check_solvency else {}
			if check_solvency:
				snap["cargo"] = post_cargo
			var base_cargo_qty: int = int(rc.cargo.get(commodity, 0))
			var haircut: int = rc.haircut_bps() if check_solvency else Chapter11.LIQUIDATION_HAIRCUT_BPS
			var hi: int = max_buy if use_book else mini(max_buy, int(rc.cr / px))
			var hi_cost: int = int(mkt.sweep_quote(station, commodity, "BUY", hi, px)["cost"]) if use_book else int(round(px * float(hi)))
			if hi > 0 and buy_within_solvency(rc, snap, post_cargo, base_cargo_qty, check_solvency, haircut, commodity, hi, hi_cost):
				max_buy = hi
			else:
				var lo: int = 0
				while lo < hi:
					var mid: int = (lo + hi + 1) >> 1
					var mid_cost: int = int(mkt.sweep_quote(station, commodity, "BUY", mid, px)["cost"]) if use_book else int(round(px * float(mid)))
					if buy_within_solvency(rc, snap, post_cargo, base_cargo_qty, check_solvency, haircut, commodity, mid, mid_cost):
						lo = mid
					else:
						hi = mid - 1
				max_buy = lo
		return maxi(0, max_buy)
	else:
		var held: int = int(rc.cargo.get(commodity, 0))
		var max_sell: int = held
		if use_book or station_avail > 0:
			max_sell = mini(max_sell, station_avail)
		if rc.trade_cap_qty() > 0:
			max_sell = mini(max_sell, rc.audit_units_remaining())
		return maxi(0, max_sell)


## Computes focused quote, station stock, max allowed qty, and submittability in one pass
## so UI ticket refreshes avoid redundant ladder() and sweep_quote() calls.
static func get_order_metrics(
	hud: OrbitalHUD,
	is_buy: bool,
	order_qty: int,
	quote: Dictionary,
	max_order_qty: int,
) -> Dictionary:
	if hud == null:
		return {
			"quote": {"price": 0.0, "qty": 0, "side": "BUY", "index": 0},
			"station_stock": 0,
			"max_allowed": 0,
			"can_submit": false,
		}
	var px: float = float(quote.get("price", 0.0))
	var avail_qty: int = int(quote.get("available_qty", 0))
	var station: String = hud.active_station
	var commodity: String = hud.active_commodity
	var mkt: StationMarket = hud.market
	var use_book: bool = mkt != null and mkt.has_book(station, commodity)
	var station_stock: int = 0
	if use_book:
		var sweep: Dictionary = mkt.sweep_quote(station, commodity, "BUY" if is_buy else "SELL", max_order_qty, px if px > 0.0 else 999999.0)
		station_stock = int(sweep.get("filled", 0))
	else:
		station_stock = avail_qty
	var rc: RunController = hud.controller
	var max_allowed: int = max_order_qty
	if rc != null:
		var station_avail: int = station_stock if use_book else (avail_qty if avail_qty > 0 else max_order_qty)
		max_allowed = calc_max_allowed_qty(rc, mkt, use_book, station, commodity, is_buy, px, station_avail)
	var can_sub: bool = order_qty > 0
	if rc != null and can_sub:
		can_sub = not rc.is_in_transit() and rc.docked_at == station and px > 0.0 and order_qty <= max_allowed
	return {
		"quote": quote,
		"station_stock": station_stock,
		"max_allowed": max_allowed,
		"can_submit": can_sub,
	}


## Returns the total available stock/depth at the active station for the active commodity.
static func get_station_stock(
	hud: OrbitalHUD,
	is_buy: bool,
	quote: Dictionary,
	max_order_qty: int,
) -> int:
	if hud == null:
		return 0
	var station: String = hud.active_station
	var commodity: String = hud.active_commodity
	var px: float = float(quote.get("price", 0.0))
	var mkt: StationMarket = hud.market
	if mkt != null and mkt.has_book(station, commodity):
		var sweep: Dictionary = mkt.sweep_quote(station, commodity, "BUY" if is_buy else "SELL", max_order_qty, px if px > 0.0 else 999999.0)
		return int(sweep.get("filled", 0))
	return int(quote.get("available_qty", 0))


## Returns true if the current order quantity, side, and dock state represent a valid submittable order.
static func can_submit_order(
	hud: OrbitalHUD,
	is_buy: bool,
	order_qty: int,
	quote: Dictionary,
	max_order_qty: int,
) -> bool:
	if hud == null:
		return false
	if order_qty <= 0:
		return false
	var rc: RunController = hud.controller
	if rc != null:
		if rc.is_in_transit():
			return false
		if rc.docked_at != hud.active_station:
			return false
		var px: float = float(quote.get("price", 0.0))
		if px <= 0.0:
			return false
		var max_allowed: int = get_max_allowed_quantity(hud, is_buy, quote, max_order_qty)
		if order_qty > max_allowed:
			return false
	return true


## Executes an order based on focused quote and side with full validation.
## Returns {"ok": bool, "kind": "executed"|"auction_queued"|"rejected", "result": Dictionary}
## or on rejection {"ok": false, "kind": "rejected", "reason": String, "payload": Dictionary}.
static func execute_focused_order(
	hud: OrbitalHUD,
	is_buy: bool,
	ladder_index: int,
	order_qty: int,
	quote: Dictionary,
	max_order_qty: int,
) -> Dictionary:
	if hud == null:
		return _reject("NO_HUD_BOUND", {"ok": false, "reason": "NO_HUD_BOUND"})

	var station: String = hud.active_station
	var commodity: String = hud.active_commodity
	var rc: RunController = hud.controller
	var check_qty: int = maxi(1, order_qty)

	# 0. In-transit gate (#111): a ship between stations trades nowhere.
	if rc != null and rc.is_in_transit():
		return _reject("IN_TRANSIT", {
			"ok": false,
			"reason": "IN_TRANSIT",
			"destination": str(rc.transit.get("destination", "")),
			"active_station": station,
			"commodity": commodity,
		})

	# 1. Docked Station Gate (Marvin Review Catch):
	# The player ship can only execute market trades at the station where it is currently docked.
	# Cycling HUD station tabs allows browsing other stations' order books read-only, but prevents
	# free cross-station arbitrage without physical transit.
	if rc != null and rc.docked_at != station:
		return _reject("NOT_DOCKED_AT_STATION", {
			"ok": false,
			"reason": "NOT_DOCKED_AT_STATION",
			"docked_at": rc.docked_at,
			"active_station": station,
			"commodity": commodity,
		})

	var px: float = float(quote.get("price", 0.0))
	if px <= 0.0:
		return _reject("INVALID_PRICE", {"ok": false, "reason": "INVALID_PRICE", "quote": quote})

	if order_qty <= 0 and get_max_allowed_quantity(hud, is_buy, quote, max_order_qty) > 0:
		return _reject("INVALID_QUANTITY", {"ok": false, "reason": "INVALID_QUANTITY", "order_qty": order_qty})

	# Antitrust audit (#12): unit cap per round while one is active. Cumulative
	# over the round (D5), so several small orders cannot add up past the cap.
	if rc != null and rc.trade_cap_qty() > 0 and check_qty > rc.audit_units_remaining():
		return _reject("AUDIT_TRADE_CAP", {
			"ok": false,
			"reason": "AUDIT_TRADE_CAP",
			"order_qty": order_qty,
			"cap": rc.trade_cap_qty(),
			"remaining": rc.audit_units_remaining(),
		})

	if not is_buy and rc != null:
		var held_cargo: int = int(rc.cargo.get(commodity, 0))
		if held_cargo < check_qty:
			return _reject("INSUFFICIENT_CARGO", {
				"ok": false,
				"reason": "INSUFFICIENT_CARGO",
				"held": held_cargo,
				"required": check_qty,
				"quote": quote,
			})

	if is_buy and order_qty <= 0:
		var au_open: bool = false
		if rc != null and rc.world != null:
			var au_chk: Dictionary = rc.world.auction_at(station, rc.get_current_round(), rc.run_seed)
			au_open = not au_chk.is_empty() and str(au_chk["commodity"]) == commodity
		if not au_open:
			var mkt_z: StationMarket = hud.market
			var use_book_z: bool = mkt_z != null and mkt_z.has_book(station, commodity)
			var sweep_z: Dictionary = mkt_z.sweep_quote(station, commodity, "BUY", check_qty, px) if use_book_z else {}
			var total_cost_z: int = int(sweep_z["cost"]) if use_book_z else int(round(px * float(check_qty)))
			var fee_z: int = rc.trade_fee(total_cost_z) if rc != null else 0
			if rc != null and rc.cr < total_cost_z + fee_z:
				return _reject("INSUFFICIENT_CR", {
					"ok": false,
					"reason": "INSUFFICIENT_CR",
					"cr": rc.cr,
					"required": total_cost_z + fee_z,
					"quote": quote,
				})
			if rc != null:
				var rem_cap_z: int = rc.get_remaining_cargo_capacity()
				if check_qty > rem_cap_z:
					return _reject("INSUFFICIENT_CARGO_CAPACITY", {
						"ok": false,
						"reason": "INSUFFICIENT_CARGO_CAPACITY",
						"remaining_capacity": rem_cap_z,
						"order_qty": check_qty,
						"cargo_capacity": rc.cargo_capacity,
						"total_cargo": rc.get_total_cargo(),
					})
			if use_book_z and int(sweep_z["filled"]) < check_qty:
				return _reject("INSUFFICIENT_LIQUIDITY", {
					"ok": false,
					"reason": "INSUFFICIENT_LIQUIDITY",
					"order_qty": check_qty,
					"available_qty": int(sweep_z["filled"]),
					"quote": quote,
				})
			var avail_qty_z: int = int(quote.get("available_qty", 0))
			if not use_book_z and avail_qty_z > 0 and check_qty > avail_qty_z:
				return _reject("EXCEEDS_AVAILABLE_QTY", {
					"ok": false,
					"reason": "EXCEEDS_AVAILABLE_QTY",
					"order_qty": check_qty,
					"available_qty": avail_qty_z,
					"quote": quote,
				})

	if order_qty <= 0:
		return _reject("INVALID_QUANTITY", {"ok": false, "reason": "INVALID_QUANTITY", "order_qty": order_qty})

	# Sol Central's call auction (Epic 3 task 6): at Earth, in an auction round, the
	# commodity being auctioned takes limit orders into a buffer instead of sweeping
	# the book. The focused level's price is the limit; the clear settles it.
	if rc != null and rc.world != null:
		var au: Dictionary = rc.world.auction_at(station, rc.get_current_round(), rc.run_seed)
		if not au.is_empty() and str(au["commodity"]) == commodity:
			var q: Dictionary = rc.world.submit_auction_order(rc, station, "BUY" if is_buy else "SELL", check_qty, int(round(px)))
			if not bool(q["ok"]):
				var rej_reason: String = str(q["reason"])
				return _reject(rej_reason, {"ok": false, "reason": rej_reason, "quote": quote, "order_qty": check_qty})
			var queued: Dictionary = {
				"ok": true, "buffered": true, "station": station, "commodity": commodity,
				"side": "BUY" if is_buy else "SELL", "qty": order_qty, "limit_price": int(round(px)),
				"close_round": int(au["close_round"]), "baron": str(au["baron"]),
			}
			return {"ok": true, "kind": "auction_queued", "result": queued}

	# Live resting book (Earth/Mars): sweep it up to the focused level's price.
	var mkt: StationMarket = hud.market
	var use_book: bool = mkt != null and mkt.has_book(station, commodity)
	var side_str: String = "BUY" if is_buy else "SELL"
	var sweep: Dictionary = {}
	if use_book:
		sweep = mkt.sweep_quote(station, commodity, side_str, check_qty, px)
		if int(sweep["filled"]) < check_qty:
			return _reject("INSUFFICIENT_LIQUIDITY", {
				"ok": false,
				"reason": "INSUFFICIENT_LIQUIDITY",
				"order_qty": check_qty,
				"available_qty": int(sweep["filled"]),
				"quote": quote,
			})

	# 2. Level Available Quantity Gate (Marvin Review Catch):
	# A single book depth level cannot fill more units than its resting liquidity.
	var avail_qty: int = int(quote.get("available_qty", 0))
	if not use_book and avail_qty > 0 and check_qty > avail_qty:
		return _reject("EXCEEDS_AVAILABLE_QTY", {
			"ok": false,
			"reason": "EXCEEDS_AVAILABLE_QTY",
			"order_qty": check_qty,
			"available_qty": avail_qty,
			"quote": quote,
		})

	var total_cost: int = int(sweep["cost"]) if use_book else int(round(px * float(check_qty)))

	# Antitrust fee (#12) on the swept notional; zero with no audit active.
	var fee: int = rc.trade_fee(total_cost) if rc != null else 0

	if rc != null:
		if is_buy:
			# 3. Solvency Gate: Player must have sufficient liquid CR (fee included)
			if rc.cr < total_cost + fee:
				return _reject("INSUFFICIENT_CR", {
					"ok": false,
					"reason": "INSUFFICIENT_CR",
					"cr": rc.cr,
					"required": total_cost + fee,
					"quote": quote,
				})

			# 4. Cargo Capacity Gate (Marvin Review Catch):
			# Purchasing cargo cannot exceed the vessel's physical hold capacity.
			var remaining_capacity: int = rc.get_remaining_cargo_capacity()
			if check_qty > remaining_capacity:
				return _reject("INSUFFICIENT_CARGO_CAPACITY", {
					"ok": false,
					"reason": "INSUFFICIENT_CARGO_CAPACITY",
					"remaining_capacity": remaining_capacity,
					"order_qty": check_qty,
					"cargo_capacity": rc.cargo_capacity,
					"total_cargo": rc.get_total_cargo(),
				})

			# 5. Chapter 11 Solvency Gate (#265):
			# Prevent a BUY from tipping a solvent corp into insolvency (e.g. after leveraged
			# borrowing where purchased cargo takes a liquidation haircut).
			if not bool(rc.assess()["insolvent"]):
				var snap: Dictionary = rc.snapshot()
				snap["cr"] = rc.cr - (total_cost + fee)
				var post_cargo: Dictionary = snap.get("cargo", {}) as Dictionary
				post_cargo[commodity] = int(post_cargo.get(commodity, 0)) + order_qty
				snap["cargo"] = post_cargo
				if bool(Chapter11.assess(snap, rc.haircut_bps())["insolvent"]):
					return _reject("WOULD_BANKRUPT", {
						"ok": false,
						"reason": "WOULD_BANKRUPT",
						"cr": rc.cr,
						"required": total_cost + fee,
						"quote": quote,
					})

			## Deduct CR and credit cargo
			rc.cr -= total_cost + fee
			var current_cargo: int = int(rc.cargo.get(commodity, 0))
			rc.cargo[commodity] = current_cargo + order_qty
		else:
			## SELL: cargo sufficiency was already validated above.
			var current_cargo: int = int(rc.cargo.get(commodity, 0))
			## Deduct cargo and credit CR
			var remaining_cargo: int = current_cargo - order_qty
			if remaining_cargo <= 0:
				rc.cargo.erase(commodity)
			else:
				rc.cargo[commodity] = remaining_cargo
			rc.cr += maxi(0, total_cost - fee)

	if rc != null:
		rc.record_audit_trade(order_qty)

	var counterparty: String = ""
	var counterparty_id: String = ""
	if use_book:
		# Gates passed: consume the resting liquidity the sweep priced.
		var fill: Dictionary = mkt.execute(station, commodity, side_str, order_qty, px)
		counterparty = str(fill.get("counterparty", ""))
		counterparty_id = str(fill.get("counterparty_id", ""))

	var result: Dictionary = {
		"ok": true,
		"station": station,
		"commodity": commodity,
		"side": "BUY" if is_buy else "SELL",
		"price": (float(total_cost) / float(order_qty)) if use_book else px,
		"limit_price": px,
		"counterparty": counterparty,
		"counterparty_id": counterparty_id,
		"qty": order_qty,
		"total_cr": total_cost,
		"fee": fee,
		"ladder_index": ladder_index,
		"cr_remaining": rc.cr if rc != null else 0,
		"cargo_remaining": int(rc.cargo.get(commodity, 0)) if rc != null else 0,
	}
	return {"ok": true, "kind": "executed", "result": result}


static func buy_within_solvency(
	rc: RunController,
	snap: Dictionary,
	post_cargo: Dictionary,
	base_cargo_qty: int,
	check_solvency: bool,
	haircut: int,
	commodity: String,
	qty: int,
	cost: int,
) -> bool:
	var spend: int = cost + rc.trade_fee(cost)
	if spend > rc.cr:
		return false
	if not check_solvency:
		return true
	snap["cr"] = rc.cr - spend
	post_cargo[commodity] = base_cargo_qty + qty
	return not bool(Chapter11.assess(snap, haircut)["insolvent"])


static func _reject(reason: String, payload: Dictionary) -> Dictionary:
	return {"ok": false, "kind": "rejected", "reason": reason, "payload": payload}


## Player-facing text for a rejection reason code. Pass the payload for context.
static func rejection_message(reason: String, payload: Dictionary = {}) -> String:
	match reason:
		"INVALID_QUANTITY":
			return Loc.t("REJ_INVALID_QTY")
		"NOT_DOCKED_AT_STATION":
			var st: String = str(payload.get("active_station", ""))
			return Loc.t("REJ_NOT_DOCKED") % (Loc.station(st) if st != "" else Loc.t("REJ_THIS_STATION"))
		"IN_TRANSIT":
			var dest: String = str(payload.get("destination", ""))
			return Loc.t("REJ_IN_TRANSIT") % (Loc.station(dest) if dest != "" else Loc.t("REJ_THIS_STATION"))
		"INSUFFICIENT_CR":
			return Loc.t("REJ_INSUFFICIENT_CR")
		"WOULD_BANKRUPT":
			return Loc.t("REJ_WOULD_BANKRUPT")
		"INSUFFICIENT_CARGO":
			return Loc.t("REJ_INSUFFICIENT_CARGO")
		"INSUFFICIENT_CARGO_CAPACITY":
			return Loc.t("REJ_CARGO_FULL")
		"INSUFFICIENT_LIQUIDITY", "EXCEEDS_AVAILABLE_QTY":
			return Loc.t("REJ_NO_VOLUME")
		"AUDIT_TRADE_CAP":
			return Loc.t("REJ_AUDIT_CAP") % int(payload.get("cap", 0))
		"INVALID_PRICE":
			return Loc.t("REJ_NO_QUOTE")
		"NO_HUD_BOUND":
			return Loc.t("REJ_OFFLINE")
		_:
			return reason.capitalize()


## Readable text for a rejection reason ("" when empty).
static func get_rejection_message(reason: String, payload: Dictionary = {}) -> String:
	if reason == "":
		return ""
	return rejection_message(reason, payload)
