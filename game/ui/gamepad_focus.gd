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
var current_zone: Zone = Zone.TACTICAL_MAP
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
	var quote: Dictionary = quote_override if not quote_override.is_empty() else get_focused_quote()
	return OrderExecution.get_max_allowed_quantity(hud, active_side == OrderSide.BUY, quote, MAX_ORDER_QTY, station_avail_override)


## Computes focused quote, station stock, max allowed qty, and submittability in one pass
## so UI ticket refreshes avoid redundant ladder() and sweep_quote() calls.
func get_order_metrics(ladder_override: Dictionary = {}) -> Dictionary:
	var quote: Dictionary = get_focused_quote(ladder_override)
	return OrderExecution.get_order_metrics(hud, active_side == OrderSide.BUY, order_qty, quote, MAX_ORDER_QTY)

## Returns the total available stock/depth at the active station for the active commodity.
func get_station_stock() -> int:
	if hud == null:
		return 0
	return OrderExecution.get_station_stock(hud, active_side == OrderSide.BUY, get_focused_quote(), MAX_ORDER_QTY)

## Returns true if the current order quantity, side, and dock state represent a valid submittable order.
func can_submit_order() -> bool:
	if hud == null or order_qty <= 0:
		return false
	return OrderExecution.can_submit_order(hud, active_side == OrderSide.BUY, order_qty, get_focused_quote(), MAX_ORDER_QTY)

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
	var quote: Dictionary = get_focused_quote() if hud != null else {}
	var outcome: Dictionary = OrderExecution.execute_focused_order(
		hud,
		active_side == OrderSide.BUY,
		ladder_index,
		order_qty,
		quote,
		MAX_ORDER_QTY,
	)
	if not bool(outcome.get("ok", false)):
		last_rejection_reason = str(outcome.get("reason", ""))
		var rej: Dictionary = outcome.get("payload", {}) as Dictionary
		_note_rejection(rej)
		return rej
	var result: Dictionary = outcome.get("result", {}) as Dictionary
	if str(outcome.get("kind", "")) == "auction_queued":
		last_executed_order = {}
		last_rejection_reason = ""
		last_rejection_payload = {}
		auction_queued.emit(result)
		return result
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

## Records and emits a rejection; the payload keeps the context a message needs.
func _note_rejection(payload: Dictionary) -> void:
	last_rejection_payload = payload
	order_rejected.emit(last_rejection_reason, payload)

## Player-facing text for a rejection reason code. Pass the payload for context.
static func rejection_message(reason: String, payload: Dictionary = {}) -> String:
	return OrderExecution.rejection_message(reason, payload)

## Readable text for the last rejection ("" when the last order filled).
func get_rejection_message() -> String:
	return OrderExecution.get_rejection_message(last_rejection_reason, last_rejection_payload)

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
