class_name GamepadFocus
extends RefCounted
## Steam Deck Gamepad Focus Graph and Controller Navigation Controller for Agora Roguelike (#22).
##
## Implements controller-first navigation across the 1280x800 Orbital Bloomberg Terminal:
## - Stations / commodities: cycled by actions "station_prev/next" and
##   "commodity_prev/next" (M0Loop maps LT/RT and the right stick onto them)
## - Up / Down: move one cursor across the visible ladder. Asks sit above the
##   spread, bids below; stepping past the best ask crosses to the best bid (and
##   back), so the BUY/SELL side follows the cursor.
## - Left / Right: decrease / increase order quantity, identically on both sides
## - Face Button A: Order execution (Buy/Sell on active ladder price with solvency & cargo validation)
## - Face Button B: Cancel / Close modal / return focus to tactical map
## - Face Button X: Toggle Trading Overlay modal
## - Face Button Y: Cycle Simulation Speed (1x -> 2x -> 5x)
## - Start / Select: Toggle Simulation Pause
##
## Takes semantic action strings only; raw InputEvents are routed by M0Loop through
## the m0_* InputMap actions (project.godot), which is the single binding table.

signal station_navigated(station: String)
signal commodity_navigated(commodity: String)
signal depth_level_snapped(index: int, side: String, price: float)
signal order_executed(order_payload: Dictionary)
signal order_rejected(reason: String, payload: Dictionary)
## A limit order queued into Sol Central's call auction (Epic 3 task 6): nothing has
## traded yet, so it is NOT order_executed (no fill headline, no bell).
signal auction_queued(payload: Dictionary)
signal zone_changed(new_zone: int)
signal order_side_changed(new_side: String)
signal quantity_changed(new_qty: int)

enum Zone {
	TACTICAL_MAP = 0,
	ORDER_BOOK = 1,
	TRADING_OVERLAY = 2,
	SYSTEM_BAR = 3
}

enum OrderSide {
	BUY = 0,
	SELL = 1
}

const MAX_LADDER_DEPTH: int = 5
const DEFAULT_ORDER_QTY: int = 1
const MAX_ORDER_QTY: int = 999
## Stepped hold-repeat timing and acceleration for quantity adjustment on Tab.MARKET (seconds).
const QTY_REPEAT_DELAY: float = 0.35
const QTY_REPEAT_INTERVAL: float = 0.08
const QTY_REPEAT_ACCEL_AFTER: float = 0.90
const QTY_REPEAT_FAST_STEP: int = 5
const QTY_REPEAT_SUPER_AFTER: float = 1.60
const QTY_REPEAT_SUPER_STEP: int = 10

var _hud_ref: WeakRef = null
var hud: OrbitalHUD:
	get:
		return _hud_ref.get_ref() as OrbitalHUD if _hud_ref != null else null
var current_zone: Zone = Zone.ORDER_BOOK
var active_side: OrderSide = OrderSide.BUY
var ladder_index: int = 0  ## 0 is top of book (best bid / best ask), 4 is deepest level
var order_qty: int = DEFAULT_ORDER_QTY
var _qty_hold_dir: int = 0
var _qty_hold_elapsed: float = 0.0
var _qty_hold_next: float = 0.0
var last_executed_order: Dictionary = {}
var last_rejection_reason: String = ""
var last_rejection_payload: Dictionary = {}

func _init(p_hud: OrbitalHUD = null) -> void:
	if p_hud != null:
		bind_hud(p_hud)

func bind_hud(p_hud: OrbitalHUD) -> void:
	if p_hud != null:
		_hud_ref = weakref(p_hud)
	else:
		_hud_ref = null

## Sets the current active focus zone.
func set_zone(p_zone: Zone) -> void:
	if current_zone != p_zone:
		current_zone = p_zone
		zone_changed.emit(int(current_zone))

## Sets order side (BUY or SELL).
func set_order_side(p_side: OrderSide) -> void:
	if active_side != p_side:
		active_side = p_side
		var side_str: String = "BUY" if active_side == OrderSide.BUY else "SELL"
		order_side_changed.emit(side_str)
		clamp_quantity()
		_emit_depth_snap()

## Snaps D-pad selection to a specific depth level (0..4).
func snap_depth_level(index: int) -> int:
	ladder_index = clampi(index, 0, MAX_LADDER_DEPTH - 1)
	clamp_quantity()
	_emit_depth_snap()
	return ladder_index

## Moves the single ladder cursor one visible row. Direction -1 is up the screen,
## +1 down. Asks are drawn deepest-first above the spread (best ask nearest it) and
## bids best-first below, so up from the best bid crosses to the best ask (BUY) and
## down from the best ask crosses to the best bid (SELL); elsewhere it deepens or
## shallows the current side. Clamped at the deepest row on each end.
func step_ladder_cursor(direction: int) -> int:
	var visual: int = (MAX_LADDER_DEPTH - 1 - ladder_index) if active_side == OrderSide.BUY else (MAX_LADDER_DEPTH + ladder_index)
	visual = clampi(visual + direction, 0, 2 * MAX_LADDER_DEPTH - 1)
	var new_side: OrderSide = OrderSide.BUY if visual < MAX_LADDER_DEPTH else OrderSide.SELL
	ladder_index = (MAX_LADDER_DEPTH - 1 - visual) if new_side == OrderSide.BUY else (visual - MAX_LADDER_DEPTH)
	if new_side != active_side:
		active_side = new_side
		order_side_changed.emit("BUY" if active_side == OrderSide.BUY else "SELL")
	clamp_quantity()
	_emit_depth_snap()
	return ladder_index

## Computes the maximum order quantity allowed for current side, commodity, and station based on inventory, capacity, and liquid capital.
func get_max_allowed_quantity(quote_override: Dictionary = {}, station_avail_override: int = -1) -> int:
	if hud == null:
		return MAX_ORDER_QTY
	var rc: RunController = hud.controller
	if rc == null:
		return MAX_ORDER_QTY
	var station: String = hud.active_station
	var commodity: String = hud.active_commodity
	var quote: Dictionary = quote_override if not quote_override.is_empty() else get_focused_quote()
	var px: float = float(quote.get("price", 0.0))
	var avail_qty: int = int(quote.get("available_qty", 0))
	var is_buy: bool = (active_side == OrderSide.BUY)

	var mkt: StationMarket = hud.market
	var use_book: bool = mkt != null and mkt.has_book(station, commodity)
	var station_avail: int = 0
	if station_avail_override >= 0:
		station_avail = station_avail_override
	elif use_book:
		var sweep: Dictionary = mkt.sweep_quote(station, commodity, "BUY" if is_buy else "SELL", MAX_ORDER_QTY, px if px > 0.0 else 999999.0)
		station_avail = int(sweep.get("filled", 0))
	else:
		station_avail = avail_qty if avail_qty > 0 else MAX_ORDER_QTY

	return _calc_max_allowed_qty(rc, mkt, use_book, station, commodity, is_buy, px, station_avail)


func _calc_max_allowed_qty(rc: RunController, mkt: StationMarket, use_book: bool, station: String, commodity: String, is_buy: bool, px: float, station_avail: int) -> int:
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
			if hi > 0 and _buy_within_solvency(rc, snap, post_cargo, base_cargo_qty, check_solvency, haircut, commodity, hi, hi_cost):
				max_buy = hi
			else:
				var lo: int = 0
				while lo < hi:
					var mid: int = (lo + hi + 1) >> 1
					var mid_cost: int = int(mkt.sweep_quote(station, commodity, "BUY", mid, px)["cost"]) if use_book else int(round(px * float(mid)))
					if _buy_within_solvency(rc, snap, post_cargo, base_cargo_qty, check_solvency, haircut, commodity, mid, mid_cost):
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
func get_order_metrics(ladder_override: Dictionary = {}) -> Dictionary:
	if hud == null:
		return {
			"quote": {"price": 0.0, "qty": 0, "side": "BUY", "index": 0},
			"station_stock": 0,
			"max_allowed": 0,
			"can_submit": false,
		}
	var quote: Dictionary = get_focused_quote(ladder_override)
	var px: float = float(quote.get("price", 0.0))
	var avail_qty: int = int(quote.get("available_qty", 0))
	var is_buy: bool = (active_side == OrderSide.BUY)
	var station: String = hud.active_station
	var commodity: String = hud.active_commodity
	var mkt: StationMarket = hud.market
	var use_book: bool = mkt != null and mkt.has_book(station, commodity)
	var station_stock: int = 0
	if use_book:
		var sweep: Dictionary = mkt.sweep_quote(station, commodity, "BUY" if is_buy else "SELL", MAX_ORDER_QTY, px if px > 0.0 else 999999.0)
		station_stock = int(sweep.get("filled", 0))
	else:
		station_stock = avail_qty
	var rc: RunController = hud.controller
	var max_allowed: int = MAX_ORDER_QTY
	if rc != null:
		var station_avail: int = station_stock if use_book else (avail_qty if avail_qty > 0 else MAX_ORDER_QTY)
		max_allowed = _calc_max_allowed_qty(rc, mkt, use_book, station, commodity, is_buy, px, station_avail)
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
func get_station_stock() -> int:
	if hud == null:
		return 0
	var station: String = hud.active_station
	var commodity: String = hud.active_commodity
	var quote: Dictionary = get_focused_quote()
	var px: float = float(quote.get("price", 0.0))
	var is_buy: bool = (active_side == OrderSide.BUY)
	var mkt: StationMarket = hud.market
	if mkt != null and mkt.has_book(station, commodity):
		var sweep: Dictionary = mkt.sweep_quote(station, commodity, "BUY" if is_buy else "SELL", MAX_ORDER_QTY, px if px > 0.0 else 999999.0)
		return int(sweep.get("filled", 0))
	return int(quote.get("available_qty", 0))

## Returns true if the current order quantity, side, and dock state represent a valid submittable order.
func can_submit_order() -> bool:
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
		var quote: Dictionary = get_focused_quote()
		var px: float = float(quote.get("price", 0.0))
		if px <= 0.0:
			return false
		var max_allowed: int = get_max_allowed_quantity()
		if order_qty > max_allowed:
			return false
	return true

## Clamps the active order quantity to valid bounds based on current inventory, capacity, and credits.
func clamp_quantity() -> int:
	var max_allowed: int = get_max_allowed_quantity()
	var target: int = 0
	if max_allowed > 0:
		target = clampi(order_qty, 1, max_allowed)
	if target != order_qty:
		order_qty = target
		quantity_changed.emit(order_qty)
	return order_qty

## Adjusts order execution quantity with 1-tap wrap (1 <-> max_allowed) for single steps
## and bounded clamping for multi-unit hold-repeat steps.
func adjust_quantity(delta: int) -> int:
	var max_allowed: int = get_max_allowed_quantity()
	if max_allowed <= 0:
		order_qty = 0
	elif delta == -1 and order_qty <= 1:
		order_qty = max_allowed
	elif delta == 1 and order_qty >= max_allowed:
		order_qty = 1
	elif delta < 0 and order_qty <= 0:
		order_qty = max_allowed
	elif delta > 0 and order_qty <= 0:
		order_qty = 1
	else:
		order_qty = clampi(order_qty + delta, 1, max_allowed)
	quantity_changed.emit(order_qty)
	return order_qty

## Begins holding quantity direction (-1 left, +1 right) for stepped hold-repeat.
func begin_qty_hold(dir: int) -> void:
	var norm: int = signi(dir)
	if norm == 0:
		end_qty_hold()
		return
	if _qty_hold_dir != norm:
		_qty_hold_dir = norm
		_qty_hold_elapsed = 0.0
		_qty_hold_next = QTY_REPEAT_DELAY

## Clears active quantity hold-repeat state (pass dir=0 to cancel any direction).
func end_qty_hold(dir: int = 0) -> void:
	if dir == 0 or _qty_hold_dir == signi(dir):
		_qty_hold_dir = 0
		_qty_hold_elapsed = 0.0
		_qty_hold_next = 0.0

## Returns the step size for a given elapsed hold duration (1 -> 5 -> 10).
static func qty_repeat_step_size(hold_elapsed: float) -> int:
	if hold_elapsed >= QTY_REPEAT_SUPER_AFTER:
		return QTY_REPEAT_SUPER_STEP
	if hold_elapsed >= QTY_REPEAT_ACCEL_AFTER:
		return QTY_REPEAT_FAST_STEP
	return 1

## Advances active quantity hold-repeat by `delta` seconds. Returns steps emitted.
func advance_qty_hold(delta: float) -> int:
	if _qty_hold_dir == 0 or delta <= 0.0:
		return 0
	var capped: float = minf(delta, 0.25)
	_qty_hold_elapsed += capped
	var steps: int = 0
	while _qty_hold_elapsed >= _qty_hold_next:
		var mag: int = qty_repeat_step_size(_qty_hold_elapsed)
		adjust_quantity(_qty_hold_dir * mag)
		_qty_hold_next += QTY_REPEAT_INTERVAL
		steps += 1
	return steps

func set_quantity(qty: int) -> int:
	order_qty = clampi(qty, 0, MAX_ORDER_QTY)
	quantity_changed.emit(order_qty)
	return order_qty

## Gets the active price quote from the HUD's order book ladder based on active side and ladder index.
func get_focused_quote(ladder_override: Dictionary = {}) -> Dictionary:
	if hud == null:
		return {"price": 0.0, "qty": 0, "side": "BUY", "index": 0}
	var ladder: Dictionary = ladder_override if not ladder_override.is_empty() else hud.get_order_book_ladder()
	var is_buy: bool = (active_side == OrderSide.BUY)
	## When buying, player buys against the ASKS ladder (offers to sell to player).
	## When selling, player sells against the BIDS ladder (offers to buy from player).
	var levels: Array = ladder.get("asks", []) if is_buy else ladder.get("bids", [])
	var px: float = 0.0
	var available_qty: int = 0
	if ladder_index >= 0 and ladder_index < levels.size():
		var lvl: Dictionary = levels[ladder_index]
		px = float(lvl.get("price", 0.0))
		available_qty = int(lvl.get("quantity", lvl.get("qty", 0)))
	return {
		"station": hud.active_station,
		"commodity": hud.active_commodity,
		"side": "BUY" if is_buy else "SELL",
		"index": ladder_index,
		"price": px,
		"available_qty": available_qty,
		"order_qty": order_qty,
		"total_cr": snappedf(px * float(order_qty), 0.01)
	}

## Executes an order based on current focused quote and side with full validation.
func execute_focused_order() -> Dictionary:
	if hud == null:
		last_rejection_reason = "NO_HUD_BOUND"
		var rej: Dictionary = {"ok": false, "reason": last_rejection_reason}
		_note_rejection(rej)
		return rej

	var is_buy: bool = (active_side == OrderSide.BUY)
	var station: String = hud.active_station
	var commodity: String = hud.active_commodity
	var rc: RunController = hud.controller
	var check_qty: int = maxi(1, order_qty)

	# 0. In-transit gate (#111): a ship between stations trades nowhere.
	if rc != null and rc.is_in_transit():
		last_rejection_reason = "IN_TRANSIT"
		var rej_transit: Dictionary = {
			"ok": false,
			"reason": last_rejection_reason,
			"destination": str(rc.transit.get("destination", "")),
			"active_station": station,
			"commodity": commodity
		}
		_note_rejection(rej_transit)
		return rej_transit

	# 1. Docked Station Gate (Marvin Review Catch):
	# The player ship can only execute market trades at the station where it is currently docked.
	# Cycling HUD station tabs allows browsing other stations' order books read-only, but prevents
	# free cross-station arbitrage without physical transit.
	if rc != null and rc.docked_at != station:
		last_rejection_reason = "NOT_DOCKED_AT_STATION"
		var rej_dock: Dictionary = {
			"ok": false,
			"reason": last_rejection_reason,
			"docked_at": rc.docked_at,
			"active_station": station,
			"commodity": commodity
		}
		_note_rejection(rej_dock)
		return rej_dock

	var quote: Dictionary = get_focused_quote()
	var px: float = float(quote.get("price", 0.0))
	if px <= 0.0:
		last_rejection_reason = "INVALID_PRICE"
		var rej_px: Dictionary = {"ok": false, "reason": last_rejection_reason, "quote": quote}
		_note_rejection(rej_px)
		return rej_px

	if order_qty <= 0 and get_max_allowed_quantity() > 0:
		last_rejection_reason = "INVALID_QUANTITY"
		var rej_zero: Dictionary = {"ok": false, "reason": last_rejection_reason, "order_qty": order_qty}
		_note_rejection(rej_zero)
		return rej_zero

	# Antitrust audit (#12): unit cap per round while one is active. Cumulative
	# over the round (D5), so several small orders cannot add up past the cap.
	if rc != null and rc.trade_cap_qty() > 0 and check_qty > rc.audit_units_remaining():
		last_rejection_reason = "AUDIT_TRADE_CAP"
		var rej_audit: Dictionary = {"ok": false, "reason": last_rejection_reason, "order_qty": order_qty, "cap": rc.trade_cap_qty(), "remaining": rc.audit_units_remaining()}
		_note_rejection(rej_audit)
		return rej_audit

	if not is_buy and rc != null:
		var held_cargo: int = int(rc.cargo.get(commodity, 0))
		if held_cargo < check_qty:
			last_rejection_reason = "INSUFFICIENT_CARGO"
			var rej_cargo_early: Dictionary = {
				"ok": false,
				"reason": last_rejection_reason,
				"held": held_cargo,
				"required": check_qty,
				"quote": quote
			}
			_note_rejection(rej_cargo_early)
			return rej_cargo_early

	if order_qty <= 0:
		last_rejection_reason = "INVALID_QUANTITY"
		var rej_zero_pre: Dictionary = {"ok": false, "reason": last_rejection_reason, "order_qty": order_qty}
		_note_rejection(rej_zero_pre)
		return rej_zero_pre

	# Sol Central's call auction (Epic 3 task 6): at Earth, in an auction round, the
	# commodity being auctioned takes limit orders into a buffer instead of sweeping
	# the book. The focused level's price is the limit; the clear settles it.
	if rc != null and rc.world != null:
		var au: Dictionary = rc.world.auction_at(station, rc.get_current_round(), rc.run_seed)
		if not au.is_empty() and str(au["commodity"]) == commodity:
			var q: Dictionary = rc.world.submit_auction_order(rc, station, "BUY" if is_buy else "SELL", check_qty, int(round(px)))
			if not bool(q["ok"]):
				last_rejection_reason = str(q["reason"])
				var rej_au: Dictionary = {"ok": false, "reason": last_rejection_reason, "quote": quote, "order_qty": check_qty}
				_note_rejection(rej_au)
				return rej_au
			var queued: Dictionary = {
				"ok": true, "buffered": true, "station": station, "commodity": commodity,
				"side": "BUY" if is_buy else "SELL", "qty": order_qty, "limit_price": int(round(px)),
				"close_round": int(au["close_round"]), "baron": str(au["baron"]),
			}
			last_executed_order = {}
			last_rejection_reason = ""
			last_rejection_payload = {}
			auction_queued.emit(queued)
			return queued

	# Live resting book (Earth/Mars): sweep it up to the focused level's price.
	var mkt: StationMarket = hud.market
	var use_book: bool = mkt != null and mkt.has_book(station, commodity)
	var side_str: String = "BUY" if is_buy else "SELL"
	var sweep: Dictionary = {}
	if use_book:
		sweep = mkt.sweep_quote(station, commodity, side_str, check_qty, px)
		if int(sweep["filled"]) < check_qty:
			last_rejection_reason = "INSUFFICIENT_LIQUIDITY"
			var rej_liq: Dictionary = {
				"ok": false,
				"reason": last_rejection_reason,
				"order_qty": check_qty,
				"available_qty": int(sweep["filled"]),
				"quote": quote
			}
			_note_rejection(rej_liq)
			return rej_liq

	# 2. Level Available Quantity Gate (Marvin Review Catch):
	# A single book depth level cannot fill more units than its resting liquidity.
	var avail_qty: int = int(quote.get("available_qty", 0))
	if not use_book and avail_qty > 0 and check_qty > avail_qty:
		last_rejection_reason = "EXCEEDS_AVAILABLE_QTY"
		var rej_qty: Dictionary = {
			"ok": false,
			"reason": last_rejection_reason,
			"order_qty": check_qty,
			"available_qty": avail_qty,
			"quote": quote
		}
		_note_rejection(rej_qty)
		return rej_qty

	var total_cost: int = int(sweep["cost"]) if use_book else int(round(px * float(check_qty)))

	# Antitrust fee (#12) on the swept notional; zero with no audit active.
	var fee: int = rc.trade_fee(total_cost) if rc != null else 0

	if rc != null:
		if is_buy:
			# 3. Solvency Gate: Player must have sufficient liquid CR (fee included)
			if rc.cr < total_cost + fee:
				last_rejection_reason = "INSUFFICIENT_CR"
				var rej_cr: Dictionary = {
					"ok": false,
					"reason": last_rejection_reason,
					"cr": rc.cr,
					"required": total_cost + fee,
					"quote": quote
				}
				_note_rejection(rej_cr)
				return rej_cr

			# 4. Cargo Capacity Gate (Marvin Review Catch):
			# Purchasing cargo cannot exceed the vessel's physical hold capacity.
			var remaining_capacity: int = rc.get_remaining_cargo_capacity()
			if check_qty > remaining_capacity:
				last_rejection_reason = "INSUFFICIENT_CARGO_CAPACITY"
				var rej_cap: Dictionary = {
					"ok": false,
					"reason": last_rejection_reason,
					"remaining_capacity": remaining_capacity,
					"order_qty": check_qty,
					"cargo_capacity": rc.cargo_capacity,
					"total_cargo": rc.get_total_cargo()
				}
				_note_rejection(rej_cap)
				return rej_cap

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
					last_rejection_reason = "WOULD_BANKRUPT"
					var rej_bk: Dictionary = {
						"ok": false,
						"reason": last_rejection_reason,
						"cr": rc.cr,
						"required": total_cost + fee,
						"quote": quote
					}
					_note_rejection(rej_bk)
					return rej_bk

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
		"cargo_remaining": int(rc.cargo.get(commodity, 0)) if rc != null else 0
	}
	last_executed_order = result
	last_rejection_reason = ""
	last_rejection_payload = {}
	order_executed.emit(result)
	return result

## Dispatches an action string (e.g. "lb", "rb", "lt", "rt", "dpad_up", "button_a", etc.).
func handle_action(action: String) -> bool:
	var act: String = action.to_lower().strip_edges()
	match act:
		"lb", "station_prev":
			if hud != null:
				var s: String = hud.cycle_station(-1)
				station_navigated.emit(s)
				clamp_quantity()
				_emit_depth_snap()
				return true
		"rb", "station_next":
			if hud != null:
				var s: String = hud.cycle_station(1)
				station_navigated.emit(s)
				clamp_quantity()
				_emit_depth_snap()
				return true
		"lt", "commodity_prev":
			if hud != null:
				var c: String = hud.cycle_commodity(-1)
				commodity_navigated.emit(c)
				clamp_quantity()
				_emit_depth_snap()
				return true
		"rt", "commodity_next":
			if hud != null:
				var c: String = hud.cycle_commodity(1)
				commodity_navigated.emit(c)
				clamp_quantity()
				_emit_depth_snap()
				return true
		"dpad_up", "up":
			step_ladder_cursor(-1)
			return true
		"dpad_down", "down":
			step_ladder_cursor(1)
			return true
		"dpad_left", "left":
			adjust_quantity(-1)
			return true
		"dpad_right", "right":
			adjust_quantity(1)
			return true
		"button_a", "confirm", "execute":
			var res: Dictionary = execute_focused_order()
			return bool(res.get("ok", false))
		"button_b", "cancel", "back":
			if hud != null and hud.is_trading_overlay_open():
				hud.close_trading_overlay()
			else:
				set_zone(Zone.TACTICAL_MAP)
			return true
		"button_x", "overlay_toggle":
			if hud != null:
				var is_open: bool = hud.toggle_trading_overlay()
				set_zone(Zone.TRADING_OVERLAY if is_open else Zone.ORDER_BOOK)
				return true
		"button_y", "cycle_speed":
			if hud != null:
				hud.cycle_sim_speed()
				return true
		"start", "menu", "pause":
			if hud != null:
				hud.toggle_pause()
				return true
		"select", "view":
			set_zone(Zone.SYSTEM_BAR)
			return true
		_:
			return false
	return false

func _buy_within_solvency(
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


## Records and emits a rejection; the payload keeps the context a message needs.
func _note_rejection(payload: Dictionary) -> void:
	last_rejection_payload = payload
	order_rejected.emit(last_rejection_reason, payload)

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

## Readable text for the last rejection ("" when the last order filled).
func get_rejection_message() -> String:
	if last_rejection_reason == "":
		return ""
	return rejection_message(last_rejection_reason, last_rejection_payload)

func _emit_depth_snap() -> void:
	var q: Dictionary = get_focused_quote()
	var side_str: String = "BUY" if active_side == OrderSide.BUY else "SELL"
	var px: float = float(q.get("price", 0.0))
	depth_level_snapped.emit(ladder_index, side_str, px)

## Serializes focus state for save-state, telemetry, and assertions.
func to_dict() -> Dictionary:
	return {
		"current_zone": int(current_zone),
		"active_side": "BUY" if active_side == OrderSide.BUY else "SELL",
		"ladder_index": ladder_index,
		"order_qty": order_qty,
		"focused_quote": get_focused_quote(),
		"last_executed_order": last_executed_order,
		"last_rejection_reason": last_rejection_reason
	}
