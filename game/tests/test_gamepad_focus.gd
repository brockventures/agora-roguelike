extends RefCounted
## Unit tests for GamepadFocus controller navigation model (#22).

func test_init_defaults() -> String:
	var hud := OrbitalHUD.new()
	var focus := hud.gamepad_focus
	if focus == null:
		return "gamepad_focus not instantiated on OrbitalHUD"
	if focus.current_zone != GamepadFocus.Zone.TACTICAL_MAP:
		return "initial zone should be TACTICAL_MAP"
	if focus.active_side != GamepadFocus.OrderSide.BUY:
		return "initial side should be BUY"
	if focus.ladder_index != 0:
		return "initial ladder_index should be 0"
	if focus.order_qty != 1:
		return "initial order_qty should be 1"

	var snap: Dictionary = focus.to_dict()
	if snap["active_side"] != "BUY" or snap["ladder_index"] != 0:
		return "to_dict snapshot mismatch on defaults"
	return "ok"

func test_station_tabs_bumpers() -> String:
	var hud := OrbitalHUD.new()
	var focus := hud.gamepad_focus
	var navigated: Array = []
	focus.station_navigated.connect(func(s): navigated.append(s))

	# Initial station is "earth". RB steps forward: luna -> mars -> ceres -> earth
	if not focus.handle_action("rb") or hud.active_station != "luna":
		return "handle_action rb failed to advance to luna"
	focus.handle_action("rb")
	if hud.active_station != "mars":
		return "rb failed to advance to mars"
	focus.handle_action("rb")
	if hud.active_station != "ceres":
		return "rb failed to advance to ceres"
	focus.handle_action("rb")
	if hud.active_station != "earth":
		return "rb failed to wrap to earth"

	# LB steps backward: earth -> ceres
	focus.handle_action("lb")
	if hud.active_station != "ceres":
		return "lb failed to wrap backward to ceres"

	if navigated != ["luna", "mars", "ceres", "earth", "ceres"]:
		return "station_navigated signal sequence mismatch: %s" % str(navigated)
	return "ok"

func test_commodity_tiers_triggers() -> String:
	var hud := OrbitalHUD.new()
	var focus := hud.gamepad_focus
	var navigated: Array = []
	focus.commodity_navigated.connect(func(c): navigated.append(c))

	# Initial commodity is ORE (idx 3 in Transit.COMMODITIES).
	# RT steps forward: MACHINERY (idx 4) -> FRAG (idx 0)
	if not focus.handle_action("rt") or hud.active_commodity != "MACHINERY":
		return "rt failed to step to MACHINERY"
	focus.handle_action("rt")
	if hud.active_commodity != "FRAG":
		return "rt failed to wrap to FRAG"

	# LT steps backward: FRAG (idx 0) -> MACHINERY (idx 4)
	focus.handle_action("lt")
	if hud.active_commodity != "MACHINERY":
		return "lt failed to step backward to MACHINERY"

	return "ok"

func test_dpad_depth_ladder_snapping() -> String:
	var hud := OrbitalHUD.new()
	var focus := hud.gamepad_focus
	var snaps: Array = []
	focus.depth_level_snapped.connect(func(idx, side, px): snaps.append([idx, side, px]))

	if focus.ladder_index != 0:
		return "expected starting index 0"

	# Up on BUY deepens the ask cursor: 0 -> 1 -> 2 -> 3 -> 4 (rows above the spread)
	for i in 4:
		focus.handle_action("dpad_up")
	if focus.ladder_index != 4 or focus.active_side != GamepadFocus.OrderSide.BUY:
		return "dpad_up x4 should reach ask level 4, got %d" % focus.ladder_index
	focus.handle_action("dpad_up")
	if focus.ladder_index != 4:
		return "dpad_up clamp at the deepest ask failed"

	# Down walks back to the best ask, then crosses the spread to the best bid.
	for i in 4:
		focus.handle_action("dpad_down")
	if focus.ladder_index != 0 or focus.active_side != GamepadFocus.OrderSide.BUY:
		return "dpad_down back to the best ask failed"
	focus.handle_action("dpad_down")
	if focus.active_side != GamepadFocus.OrderSide.SELL or focus.ladder_index != 0:
		return "dpad_down from the best ask should cross to the best bid"
	for i in 6:
		focus.handle_action("dpad_down")
	if focus.ladder_index != 4 or focus.active_side != GamepadFocus.OrderSide.SELL:
		return "dpad_down clamp at the deepest bid failed"
	for i in 4:
		focus.handle_action("dpad_up")
	focus.handle_action("dpad_up")
	if focus.active_side != GamepadFocus.OrderSide.BUY or focus.ladder_index != 0:
		return "dpad_up from the best bid should cross back to the best ask"

	if snaps.is_empty():
		return "depth_level_snapped signal never emitted"
	return "ok"

func test_dpad_left_right_adjust_quantity_on_both_sides() -> String:
	var hud := OrbitalHUD.new()
	var focus := hud.gamepad_focus
	for side in [GamepadFocus.OrderSide.BUY, GamepadFocus.OrderSide.SELL]:
		focus.set_order_side(side)
		focus.set_quantity(1)
		focus.handle_action("dpad_right")
		focus.handle_action("dpad_right")
		if focus.order_qty != 3 or focus.active_side != side:
			return "right x2 must give qty 3 without changing side (side %d, qty %d)" % [side, focus.order_qty]
		focus.handle_action("dpad_left")
		if focus.order_qty != 2 or focus.active_side != side:
			return "left must lower qty to 2 without changing side"
		focus.handle_action("dpad_left")
		if focus.order_qty != 1:
			return "left from 2 must drop to 1, got %d" % focus.order_qty
		focus.handle_action("dpad_left")
		if focus.order_qty != focus.get_max_allowed_quantity():
			return "left from 1 must wrap to max_allowed (%d), got %d" % [focus.get_max_allowed_quantity(), focus.order_qty]
		focus.handle_action("dpad_right")
		if focus.order_qty != 1:
			return "right from max_allowed must wrap to 1, got %d" % focus.order_qty
	return "ok"

func test_rejection_messages_are_readable() -> String:
	var rc := RunController.new(null, 4)
	var hud := OrbitalHUD.new(rc)
	var focus := hud.gamepad_focus
	rc.docked_at = "earth"
	hud.set_station("mars")
	var res := focus.execute_focused_order()
	if res.get("reason", "") != "NOT_DOCKED_AT_STATION":
		return "expected NOT_DOCKED_AT_STATION, got %s" % str(res)
	var msg := focus.get_rejection_message()
	if msg != "Not docked at " + StationMarket.station_name("mars"):
		return "unreadable not-docked message: '%s'" % msg
	if "_" in msg:
		return "message still looks like a code: '%s'" % msg
	for code in ["INSUFFICIENT_CR", "INSUFFICIENT_CARGO", "INSUFFICIENT_CARGO_CAPACITY", "INSUFFICIENT_LIQUIDITY", "EXCEEDS_AVAILABLE_QTY", "INVALID_PRICE", "NO_HUD_BOUND"]:
		var m := GamepadFocus.rejection_message(code)
		if m == code or "_" in m:
			return "%s has no readable message ('%s')" % [code, m]
	focus.last_rejection_reason = ""
	if focus.get_rejection_message() != "":
		return "no rejection should give an empty message"
	return "ok"

func test_handle_input_translator_is_gone() -> String:
	var hud := OrbitalHUD.new()
	if hud.gamepad_focus.has_method("handle_input") or hud.has_method("handle_gamepad_input"):
		return "dead raw-event translator must stay removed; M0Loop owns input via m0_* actions"
	return "ok"

func test_face_buttons_navigation() -> String:
	var hud := OrbitalHUD.new()
	var focus := hud.gamepad_focus

	# Button X toggles trading overlay
	focus.handle_action("button_x")
	if not hud.is_trading_overlay_open():
		return "button_x failed to open trading overlay"
	if focus.current_zone != GamepadFocus.Zone.TRADING_OVERLAY:
		return "zone should transition to TRADING_OVERLAY"

	# Button B closes overlay
	focus.handle_action("button_b")
	if hud.is_trading_overlay_open():
		return "button_b failed to close trading overlay"

	# Button B again sets zone to TACTICAL_MAP
	focus.handle_action("button_b")
	if focus.current_zone != GamepadFocus.Zone.TACTICAL_MAP:
		return "button_b failed to set zone to TACTICAL_MAP"

	# Button Y cycles sim speed
	var d := DoomsdayClock.new(36000, 0, 0, 0)
	var rc := RunController.new(null, 1, d)
	hud.bind_controller(rc)

	focus.handle_action("button_y")
	if rc.sim_clock.speed != 2:
		return "button_y failed to cycle speed to 2"

	# Start button toggles pause
	focus.handle_action("start")
	if not rc.sim_clock.paused:
		return "start button failed to pause clock"

	return "ok"

func test_face_button_a_order_execution_buy() -> String:
	var d := DoomsdayClock.new(36000, 0, 0, 0)
	var rc := RunController.new(null, 1, d)
	rc.docked_at = "ceres"
	rc.cargo_capacity = 100
	rc.cr = 50000
	rc.cargo = {"ORE": 0}
	var hud := OrbitalHUD.new(rc, "ceres", "ORE")
	var focus := hud.gamepad_focus

	focus.set_order_side(GamepadFocus.OrderSide.BUY)
	focus.snap_depth_level(0) # Best ask
	focus.set_quantity(5)

	var executed: Array = []
	focus.order_executed.connect(func(payload): executed.append(payload))

	var ok := focus.handle_action("button_a")
	if not ok:
		return "button_a execute order failed"
	if executed.size() != 1:
		return "order_executed signal failed to emit"

	var res: Dictionary = executed[0]
	if res["side"] != "BUY" or res["qty"] != 5 or res["commodity"] != "ORE":
		return "order execution payload mismatch"
	if rc.cr >= 50000:
		return "player CR should be deducted after buy"
	if int(rc.cargo["ORE"]) != 5:
		return "cargo ORE should be credited 5 units"

	return "ok"

func test_face_button_a_order_execution_sell() -> String:
	var d := DoomsdayClock.new(36000, 0, 0, 0)
	var rc := RunController.new(null, 1, d)
	rc.docked_at = "ceres"
	rc.cr = 1000
	rc.cargo = {"ORE": 10}
	var hud := OrbitalHUD.new(rc, "ceres", "ORE")
	var focus := hud.gamepad_focus

	focus.set_order_side(GamepadFocus.OrderSide.SELL)
	focus.snap_depth_level(0) # Best bid
	focus.set_quantity(3)

	var executed: Array = []
	focus.order_executed.connect(func(payload): executed.append(payload))

	var ok := focus.handle_action("button_a")
	if not ok:
		return "button_a execute sell order failed"
	if executed.size() != 1:
		return "order_executed signal failed to emit on sell"

	var res: Dictionary = executed[0]
	if res["side"] != "SELL" or res["qty"] != 3:
		return "sell payload mismatch"
	if int(rc.cargo["ORE"]) != 7:
		return "cargo ORE should be reduced from 10 to 7"
	if rc.cr <= 1000:
		return "player CR should increase after sell"

	return "ok"

func test_face_button_a_rejection_validation() -> String:
	var d := DoomsdayClock.new(36000, 0, 0, 0)
	var rc := RunController.new(null, 1, d)
	rc.cr = 5 # Very low CR
	rc.cargo = {"ORE": 0}
	var hud := OrbitalHUD.new(rc, "earth", "ORE")
	var focus := hud.gamepad_focus

	var rejections: Array = []
	focus.order_rejected.connect(func(reason, p): rejections.append(reason))

	# Attempt buy with insufficient CR
	focus.set_order_side(GamepadFocus.OrderSide.BUY)
	focus.set_quantity(10)
	var buy_ok := focus.handle_action("button_a")
	if buy_ok:
		return "buy with 5 CR should be rejected"
	if rejections.size() != 1 or rejections[0] != "INSUFFICIENT_CR":
		return "expected INSUFFICIENT_CR rejection, got: %s" % str(rejections)

	# Attempt sell with 0 cargo
	focus.set_order_side(GamepadFocus.OrderSide.SELL)
	focus.set_quantity(1)
	var sell_ok := focus.handle_action("button_a")
	if sell_ok:
		return "sell with 0 cargo should be rejected"
	if rejections.size() != 2 or rejections[1] != "INSUFFICIENT_CARGO":
		return "expected INSUFFICIENT_CARGO rejection, got: %s" % str(rejections)

	return "ok"

func test_to_dict_roundtrip() -> String:
	var hud := OrbitalHUD.new(null, "mars", "FOOD")
	var focus := hud.gamepad_focus
	focus.set_order_side(GamepadFocus.OrderSide.SELL)
	focus.snap_depth_level(2)
	focus.set_quantity(4)

	var snap: Dictionary = hud.to_dict()
	if not snap.has("gamepad_focus"):
		return "OrbitalHUD.to_dict missing gamepad_focus key"

	var gf: Dictionary = snap["gamepad_focus"]
	if gf["active_side"] != "SELL" or gf["ladder_index"] != 2 or gf["order_qty"] != 4:
		return "gamepad_focus snapshot field mismatch: %s" % str(gf)

	return "ok"

func test_station_docking_and_arbitrage_gate() -> String:
	var d := DoomsdayClock.new(36000, 0, 0, 0)
	var rc := RunController.new(null, 1, d)
	rc.docked_at = "earth"
	rc.cr = 50000
	rc.cargo = {"ORE": 10}
	var hud := OrbitalHUD.new(rc, "earth", "ORE")
	var focus := hud.gamepad_focus

	var rejections: Array = []
	focus.order_rejected.connect(func(reason, p): rejections.append(reason))

	# Player is docked at earth. Switching HUD active station to ceres (e.g. via bumper RB)
	focus.handle_action("rb") # earth -> luna
	focus.handle_action("rb") # luna -> mars
	focus.handle_action("rb") # mars -> ceres
	if hud.active_station != "ceres":
		return "expected hud active station ceres"

	# Attempt buy order while viewing remote station
	focus.set_order_side(GamepadFocus.OrderSide.BUY)
	focus.set_quantity(1)
	var buy_ok := focus.handle_action("button_a")
	if buy_ok:
		return "arbitrage exploit: buy order at ceres while docked at earth should fail"
	if rejections.is_empty() or rejections[-1] != "NOT_DOCKED_AT_STATION":
		return "expected NOT_DOCKED_AT_STATION rejection, got: %s" % str(rejections)

	# Cycle back to docked station (earth)
	focus.handle_action("rb") # ceres -> earth
	if hud.active_station != "earth":
		return "expected hud active station earth"

	# Buy order at docked station should now succeed
	var docked_buy_ok := focus.handle_action("button_a")
	if not docked_buy_ok:
		return "buy order at docked station earth failed"

	return "ok"

func test_depth_available_quantity_and_cargo_capacity_gates() -> String:
	var d := DoomsdayClock.new(36000, 0, 0, 0)
	var rc := RunController.new(null, 1, d)
	rc.docked_at = "ceres"
	rc.cargo_capacity = 20
	rc.cr = 50000
	rc.cargo = {"ORE": 15} # 5 units remaining capacity
	var hud := OrbitalHUD.new(rc, "ceres", "ORE")
	var focus := hud.gamepad_focus

	var rejections: Array = []
	focus.order_rejected.connect(func(reason, p): rejections.append(reason))

	focus.set_order_side(GamepadFocus.OrderSide.BUY)
	focus.snap_depth_level(0) # Level 0 typically has ~5 units in default ladder

	# 1. Test cargo capacity gate: attempt to buy 10 units when remaining capacity is 5
	focus.set_quantity(10)
	# Even if ladder had 10, capacity is 5. But let's verify if available_qty or capacity trips first
	# If ladder available_qty is 5, EXCEEDS_AVAILABLE_QTY trips first.
	# Let's inspect ladder level 0 available qty
	var quote: Dictionary = focus.get_focused_quote()
	var avail: int = int(quote.get("available_qty", 0))

	# Test available quantity gate: request avail + 10 units
	focus.set_quantity(avail + 10)
	var qty_ok := focus.handle_action("button_a")
	if qty_ok:
		return "order exceeding available liquidity should fail"
	if rejections[-1] != "EXCEEDS_AVAILABLE_QTY":
		return "expected EXCEEDS_AVAILABLE_QTY, got %s" % str(rejections[-1])

	# Test cargo capacity gate:
	# Set capacity to 2, remaining capacity to 2 (total cargo 0), but request 4 units where ladder has 5
	rc.cargo["ORE"] = 0
	rc.cargo_capacity = 2 # only 2 slots
	focus.set_quantity(3) # ladder has 5 units available, but ship only holds 2
	var cap_ok := focus.handle_action("button_a")
	if cap_ok:
		return "order exceeding cargo capacity should fail"
	if rejections[-1] != "INSUFFICIENT_CARGO_CAPACITY":
		return "expected INSUFFICIENT_CARGO_CAPACITY, got %s" % str(rejections[-1])

	return "ok"

func test_order_ticket_clamping_and_station_stock() -> String:
	var d := DoomsdayClock.new(36000, 0, 0, 0)
	var rc := RunController.new(null, 1, d)
	rc.docked_at = "ceres"
	rc.cargo_capacity = 10
	rc.cr = 5000
	rc.cargo = {"ORE": 4}
	var hud := OrbitalHUD.new(rc, "ceres", "ORE")
	var focus := hud.gamepad_focus

	# 1. Capacity clamping on BUY: remaining capacity is 6 (10 - 4), plenty of CR (5000).
	focus.set_order_side(GamepadFocus.OrderSide.BUY)
	focus.snap_depth_level(0)
	var max_buy := focus.get_max_allowed_quantity()
	if max_buy != 6:
		return "expected max_buy 6 (clamped by remaining cargo capacity), got %d" % max_buy
	if focus.get_station_stock() <= 0:
		return "expected positive station stock on BUY"

	# D-pad left from 1 wraps to max_buy (6) in 1 tap; right from 6 wraps back to 1.
	focus.set_quantity(1)
	focus.handle_action("dpad_left")
	if focus.order_qty != 6:
		return "dpad_left from 1 on BUY must wrap to max_buy 6, got %d" % focus.order_qty
	focus.handle_action("dpad_right")
	if focus.order_qty != 1:
		return "dpad_right from max_buy 6 on BUY must wrap to 1, got %d" % focus.order_qty
	# Multi-unit step clamps at max_buy instead of wrapping past it.
	focus.set_quantity(4)
	focus.adjust_quantity(5)
	if focus.order_qty != 6:
		return "multi-unit adjust_quantity(+5) must clamp at max_buy 6, got %d" % focus.order_qty
	focus.set_quantity(2)
	focus.adjust_quantity(-5)
	if focus.order_qty != 1:
		return "multi-unit adjust_quantity(-5) must clamp at 1, got %d" % focus.order_qty

	# 2. Credit clamping on BUY: set CR to afford exactly 3 units at focused ask price
	focus.set_quantity(6)
	var ask_px: float = float(focus.get_focused_quote().get("price", 10.0))
	rc.cr = int(ask_px * 3.0)
	focus.clamp_quantity()
	if focus.order_qty != 3:
		return "expected credit clamp to reduce order_qty to 3, got %d" % focus.order_qty
	if not focus.can_submit_order():
		return "can_submit_order should be true at valid clamped BUY qty"

	# 3. Flip to SELL: player holds 4 ORE -> left from 1 wraps to 4, right from 4 wraps to 1
	focus.set_order_side(GamepadFocus.OrderSide.SELL)
	focus.set_quantity(1)
	focus.handle_action("dpad_left")
	if focus.order_qty != 4:
		return "dpad_left from 1 on SELL must wrap to held 4, got %d" % focus.order_qty
	focus.handle_action("dpad_right")
	if focus.order_qty != 1:
		return "dpad_right from held 4 on SELL must wrap to 1, got %d" % focus.order_qty

	# Zero held cargo on SELL clamps to 0 and locks submit
	rc.cargo["ORE"] = 0
	focus.clamp_quantity()
	if focus.order_qty != 0:
		return "0 held cargo on SELL must clamp order_qty to 0, got %d" % focus.order_qty
	if focus.can_submit_order():
		return "can_submit_order must be false when order_qty is 0"

	return "ok"

func test_full_sell_erases_zero_cargo_key_and_preserves_state_hash() -> String:
	var rc := RunController.new(null, 42, DoomsdayClock.new(36000, 0, 0, 0))
	rc.docked_at = "ceres"
	rc.cr = 1000
	rc.cargo = {"ORE": 3}
	var hud := OrbitalHUD.new(rc, "ceres", "ORE")
	var focus := hud.gamepad_focus
	focus.set_order_side(GamepadFocus.OrderSide.SELL)
	focus.snap_depth_level(0)
	focus.set_quantity(3)
	var res: Dictionary = focus.execute_focused_order()
	if not bool(res.get("ok", false)):
		return "full sell failed: %s" % str(res)
	if rc.cargo.has("ORE"):
		return "full sell left zero-qty ORE key in rc.cargo: %s" % str(rc.cargo)
	var bags := Bags.new("t", null, 42)
	var h_before: String = RunSave.state_hash(rc, StationMarket.new(), bags)
	var cap: Dictionary = RunSave.capture(rc, StationMarket.new(), bags)
	var restored: Dictionary = RunSave.restore(JSON.parse_string(JSON.stringify(cap)))
	if not bool(restored.get("ok", false)):
		return "restore failed after full sell: %s" % str(restored.get("error", ""))
	if RunSave.state_hash(restored["controller"], restored["market"], restored["bags"]) != h_before:
		return "state_hash drifted across save/load after full sell"
	return "ok"

func test_max_buy_accounts_for_audit_fee_and_empty_bid_book_clamps_sell_to_zero() -> String:
	# 1. Non-book ladder: 10% audit fee reduces max affordable BUY from 3 -> 2.
	var rc := RunController.new(null, 43, DoomsdayClock.new(36000, 0, 0, 0))
	rc.docked_at = "ceres"
	rc.cargo_capacity = 50
	rc.crisis_deck = CrisisDeck.new(43)
	rc.crisis_deck.inject(
		{"id": "audit_fee_test", "kind": "audit", "tier": "early", "name": "Audit", "duration_rounds": [5, 5], "effects": {}},
		0, "ceres", "", CrisisDeck.ORIGIN_RANDOM, {"fee_bps": 1000}
	)
	var hud := OrbitalHUD.new(rc, "ceres", "ORE")
	var focus := hud.gamepad_focus
	focus.set_order_side(GamepadFocus.OrderSide.BUY)
	focus.snap_depth_level(0)
	var ask_px: float = float(focus.get_focused_quote().get("price", 10.0))
	# Exactly enough CR for 3 units without fee, insufficient with 10% fee.
	rc.cr = int(round(ask_px * 3.0))
	var max_no_book: int = focus.get_max_allowed_quantity()
	if max_no_book != 2:
		return "expected max_buy 2 with 10%% audit fee (no book), got %d (ask=%s cr=%d)" % [max_no_book, str(ask_px), rc.cr]
	focus.set_quantity(max_no_book)
	var buy_res: Dictionary = focus.execute_focused_order()
	if not bool(buy_res.get("ok", false)) or rc.cr < 0:
		return "max-BUY with audit fee failed: %s cr=%d" % [str(buy_res), rc.cr]

	# 2. Live book: 10% audit fee clamps BUY and empty bid book clamps SELL to 0.
	var rc2 := RunController.new(null, 44, DoomsdayClock.new(36000, 0, 0, 0))
	rc2.docked_at = "earth"
	rc2.cargo_capacity = 50
	rc2.cargo = {"ORE": 10}
	rc2.crisis_deck = CrisisDeck.new(44)
	rc2.crisis_deck.inject(
		{"id": "audit_fee_test", "kind": "audit", "tier": "early", "name": "Audit", "duration_rounds": [5, 5], "effects": {}},
		0, "earth", "", CrisisDeck.ORIGIN_RANDOM, {"fee_bps": 1000}
	)
	var mkt := StationMarket.new()
	var hud2 := OrbitalHUD.new(rc2, "earth", "ORE")
	hud2.set_market(mkt)
	var focus2 := hud2.gamepad_focus
	focus2.set_order_side(GamepadFocus.OrderSide.BUY)
	focus2.snap_depth_level(0)
	var q3: Dictionary = mkt.sweep_quote("earth", "ORE", "BUY", 3, float(focus2.get_focused_quote().get("price", 0.0)))
	rc2.cr = int(q3["cost"])
	var max_book: int = focus2.get_max_allowed_quantity()
	if max_book != 2:
		return "expected max_buy 2 with 10%% audit fee (live book), got %d" % max_book
	focus2.set_quantity(max_book)
	var buy_book_res: Dictionary = focus2.execute_focused_order()
	if not bool(buy_book_res.get("ok", false)) or rc2.cr < 0:
		return "live-book max-BUY with audit fee failed: %s cr=%d" % [str(buy_book_res), rc2.cr]

	# Clear all resting bids on earth:ORE -> SELL max_allowed must be 0 even with cargo held.
	var book: OrderBook = mkt.get_book("earth", "ORE")
	book.bids.clear()
	focus2.set_order_side(GamepadFocus.OrderSide.SELL)
	focus2.snap_depth_level(0)
	var max_sell_empty: int = focus2.get_max_allowed_quantity()
	if max_sell_empty != 0:
		return "expected max_sell 0 on empty live bid book, got %d" % max_sell_empty
	return "ok"

func test_zero_qty_rejected_before_sol_central_auction_queue() -> String:
	var rc := RunController.new(null, 21, DoomsdayClock.new(36000, 0, 0, 0), {}, 30)
	rc.world = Barons.for_new_run()
	rc.sim_clock.total_ticks = 5 * 30  # round 5: Sol Central call auction open
	rc.docked_at = "earth"
	var au: Dictionary = rc.world.auction_at("earth", 5, rc.run_seed)
	if au.is_empty():
		return "expected open Sol Central auction at round 5"
	var com: String = str(au["commodity"])
	var hud := OrbitalHUD.new(rc, "earth", com)
	var lp := M0Loop.new(hud)
	lp.dock_at("earth")
	hud.set_station("earth")
	hud.set_commodity(com)
	# Drive max_allowed_quantity to 0 so the early (order_qty <= 0 and max > 0) guard is skipped.
	rc.cr = 0
	var focus := hud.gamepad_focus
	focus.set_order_side(GamepadFocus.OrderSide.BUY)
	focus.set_quantity(0)
	var res: Dictionary = focus.execute_focused_order()
	if bool(res.get("ok", true)) or str(res.get("reason", "")) != "INVALID_QUANTITY":
		return "expected INVALID_QUANTITY for 0-qty in auction round, got %s" % str(res)
	if not SolCentral.buffer(rc.world, "sol_central").is_empty():
		return "0-qty order queued a ghost order into Sol Central buffer: %s" % str(SolCentral.buffer(rc.world, "sol_central"))
	return "ok"

func test_m0_loop_stick_flick_and_reanchor_clears_held() -> String:
	var rc := RunController.new(null, 22, DoomsdayClock.new(36000, 0, 0, 0))
	var hud := OrbitalHUD.new(rc, "mars", "ORE")
	var lp := M0Loop.new(hud)
	lp.set_tab(M0Loop.Tab.MARKET)
	var focus := hud.gamepad_focus
	focus.set_order_side(GamepadFocus.OrderSide.BUY)
	focus.ladder_index = 0

	var up := InputEventJoypadMotion.new()
	up.axis = JOY_AXIS_LEFT_Y
	up.axis_value = -0.8
	var down := InputEventJoypadMotion.new()
	down.axis = JOY_AXIS_LEFT_Y
	down.axis_value = 0.8

	lp.handle_input(up)
	if focus.ladder_index != 1:
		return "first stick up should step ask index to 1, got %d" % focus.ladder_index
	# Holding up fires once.
	lp.handle_input(up)
	if focus.ladder_index != 1:
		return "held stick up should not double-step, got %d" % focus.ladder_index
	# Flick directly to down without passing through 0.0: must clear m0_up and step down.
	lp.handle_input(down)
	if focus.ladder_index != 0:
		return "stick flick down should step index back to 0, got %d" % focus.ladder_index
	# Flick directly back to up: must NOT be swallowed by stale _held["m0_up"].
	lp.handle_input(up)
	if focus.ladder_index != 1:
		return "stick flick back up was swallowed (index=%d, held=%s)" % [focus.ladder_index, str(lp._held)]
	# reanchor_focus() must clear _held.
	lp.reanchor_focus()
	if not lp._held.is_empty():
		return "reanchor_focus did not clear _held: %s" % str(lp._held)
	return "ok"

func test_orbital_hud_bind_controller_syncs_tactile_audio_stage() -> String:
	var d1 := DoomsdayClock.new(36000, 0, 0, 0)
	d1.stage = DoomsdayClock.Stage.CRITICAL
	var rc1 := RunController.new(null, 1, d1)
	var hud := OrbitalHUD.new(rc1)
	if hud.tactile_audio.current_doomsday_stage != DoomsdayClock.Stage.CRITICAL:
		return "OrbitalHUD init bind did not sync CRITICAL stage, got %d" % hud.tactile_audio.current_doomsday_stage
	var d2 := DoomsdayClock.new(36000, 0, 0, 0)
	d2.stage = DoomsdayClock.Stage.IMMINENT
	var rc2 := RunController.new(null, 2, d2)
	hud.bind_controller(rc2)
	if hud.tactile_audio.current_doomsday_stage != DoomsdayClock.Stage.IMMINENT:
		return "OrbitalHUD bind_controller did not sync IMMINENT stage, got %d" % hud.tactile_audio.current_doomsday_stage
	return "ok"

func test_qty_hold_repeat_stepped_accel_and_clear() -> String:
	# Pure GamepadFocus stepped hold-repeat (no controller -> max_allowed = 999).
	var hud := OrbitalHUD.new()
	var focus := hud.gamepad_focus
	focus.set_quantity(1)
	if GamepadFocus.qty_repeat_step_size(0.4) != 1 or GamepadFocus.qty_repeat_step_size(0.95) != 5 or GamepadFocus.qty_repeat_step_size(1.65) != 10:
		return "qty_repeat_step_size thresholds wrong"
	focus.begin_qty_hold(1)
	if focus.advance_qty_hold(0.20) != 0 or focus.order_qty != 1:
		return "hold must not repeat before QTY_REPEAT_DELAY"
	if focus.advance_qty_hold(0.20) != 1 or focus.order_qty != 2:
		return "first repeat after delay should step +1 (qty=%d)" % focus.order_qty
	# Step past QTY_REPEAT_ACCEL_AFTER (0.90s): steps become +5.
	for i in 4:
		focus.advance_qty_hold(0.16)
	var mid_qty: int = focus.order_qty
	if mid_qty < 10:
		return "expected accelerated +5 stepping past 0.9s, got qty=%d" % mid_qty
	# Step past QTY_REPEAT_SUPER_AFTER (1.60s): steps become +10.
	for i in 5:
		focus.advance_qty_hold(0.16)
	var hi_qty: int = focus.order_qty
	if hi_qty - mid_qty < 50:
		return "expected super-accelerated +10 stepping past 1.6s (mid=%d hi=%d)" % [mid_qty, hi_qty]
	focus.end_qty_hold(1)
	if focus.advance_qty_hold(0.20) != 0 or focus.order_qty != hi_qty:
		return "end_qty_hold must stop further repeats"

	# M0Loop integration on Tab.MARKET: press/hold advances via M0Loop.advance(), tab switch clears hold.
	var rc := RunController.new(null, 55, DoomsdayClock.new(36000, 0, 0, 0))
	rc.cr = 100000
	rc.cargo_capacity = 100
	var lhud := OrbitalHUD.new(rc, "mars", "ORE")
	var lp := M0Loop.new(lhud)
	lp.set_tab(M0Loop.Tab.MARKET)
	var lf := lhud.gamepad_focus
	lf.set_quantity(1)
	var press := InputEventJoypadButton.new()
	press.button_index = JOY_BUTTON_DPAD_RIGHT
	press.pressed = true
	lp.handle_input(press)
	if lf.order_qty != 2:
		return "initial D-pad right press should step to 2, got %d" % lf.order_qty
	# Advance past repeat delay while paused on Market tab (sim does not move, qty does).
	rc.sim_clock.pause()
	for i in 4:
		lp.advance(0.15)
	var after_hold: int = lf.order_qty
	if after_hold <= 2:
		return "holding D-pad right on Tab.MARKET should repeat via M0Loop.advance(), got %d" % after_hold
	# Switching tab clears the hold.
	lp.set_tab(M0Loop.Tab.MAP)
	if lf._qty_hold_dir != 0:
		return "set_tab must clear active qty hold"
	# Release event also clears hold cleanly.
	lp.set_tab(M0Loop.Tab.MARKET)
	lp.handle_input(press)
	var rel := InputEventJoypadButton.new()
	rel.button_index = JOY_BUTTON_DPAD_RIGHT
	rel.pressed = false
	lp.handle_input(rel)
	if lf._qty_hold_dir != 0:
		return "releasing D-pad right must clear active qty hold"
	return "ok"


func test_end_qty_hold_resets_elapsed_and_next() -> String:
	var hud := OrbitalHUD.new()
	var focus := hud.gamepad_focus
	focus.begin_qty_hold(-1)
	focus.advance_qty_hold(0.25)
	# Mismatched direction must not clear an active hold in the opposite direction.
	focus.end_qty_hold(1)
	if focus._qty_hold_dir != -1 or focus._qty_hold_elapsed <= 0.0:
		return "end_qty_hold(+1) wrongly cleared a -1 hold"
	# Default dir=0 clears any direction plus elapsed/next timers.
	focus.end_qty_hold()
	if focus._qty_hold_dir != 0 or focus._qty_hold_elapsed != 0.0 or focus._qty_hold_next != 0.0:
		return "end_qty_hold() did not reset dir/elapsed/next (%d, %.2f, %.2f)" % [focus._qty_hold_dir, focus._qty_hold_elapsed, focus._qty_hold_next]
	return "ok"


func test_buy_solvency_guard_clamps_max_and_rejects_would_bankrupt() -> String:
	# 1. Non-book ladder: leveraged corp (CR 10000, debt 9950 -> 50 CR equity cushion).
	# Use MACHINERY at ceres (ask ~31 CR vs REF_PRICE 21.2 * 50% haircut = ~10.6 CR liq value).
	var rc := RunController.new(null, 61, DoomsdayClock.new(36000, 9950, 0, 0))
	rc.docked_at = "ceres"
	rc.cargo_capacity = 200
	rc.cr = 10000
	var hud := OrbitalHUD.new(rc, "ceres", "MACHINERY")
	var focus := hud.gamepad_focus
	focus.set_order_side(GamepadFocus.OrderSide.BUY)
	focus.snap_depth_level(0)
	var ask_px: float = float(focus.get_focused_quote().get("price", 31.0))
	var raw_afford: int = int(rc.cr / ask_px)
	var max_solvent: int = focus.get_max_allowed_quantity()
	if max_solvent <= 0 or max_solvent >= raw_afford:
		return "non-book solvency guard should clamp max_buy below cash-afford (%d vs %d, ask=%s)" % [max_solvent, raw_afford, str(ask_px)]
	# Buying max_solvent + 1 must be rejected with WOULD_BANKRUPT and leave state intact.
	focus.set_quantity(max_solvent + 1)
	var rej: Dictionary = focus.execute_focused_order()
	if bool(rej.get("ok", true)) or str(rej.get("reason", "")) != "WOULD_BANKRUPT":
		return "expected WOULD_BANKRUPT on non-book leveraged BUY %d, got %s" % [max_solvent + 1, str(rej)]
	if rc.cr != 10000 or int(rc.cargo.get("MACHINERY", 0)) != 0:
		return "rejected WOULD_BANKRUPT BUY mutated state: cr=%d cargo=%s" % [rc.cr, str(rc.cargo)]
	if focus.get_rejection_message() != Loc.t("REJ_WOULD_BANKRUPT"):
		return "rejection message mismatch: got '%s', want '%s'" % [focus.get_rejection_message(), Loc.t("REJ_WOULD_BANKRUPT")]
	# Buying max_solvent must succeed and stay solvent.
	focus.set_quantity(max_solvent)
	var ok_buy: Dictionary = focus.execute_focused_order()
	if not bool(ok_buy.get("ok", false)) or bool(rc.assess()["insolvent"]):
		return "buying max_solvent=%d failed or tipped insolvent: %s assess=%s" % [max_solvent, str(ok_buy), str(rc.assess())]

	# 2. Live order book: same solvency guard enforced for Earth resting asks.
	var rc2 := RunController.new(null, 62, DoomsdayClock.new(36000, 9950, 0, 0))
	rc2.docked_at = "earth"
	rc2.cargo_capacity = 200
	rc2.cr = 10000
	var mkt := StationMarket.new()
	var hud2 := OrbitalHUD.new(rc2, "earth", "ORE")
	hud2.set_market(mkt)
	var focus2 := hud2.gamepad_focus
	focus2.set_order_side(GamepadFocus.OrderSide.BUY)
	focus2.snap_depth_level(0)
	var book_max: int = focus2.get_max_allowed_quantity()
	var book_ask: float = float(focus2.get_focused_quote().get("price", 0.0))
	if book_max <= 0 or book_max >= int(rc2.cr / maxf(1.0, book_ask)):
		return "live-book solvency guard should clamp max_buy (%d, ask=%s)" % [book_max, str(book_ask)]
	focus2.set_quantity(book_max + 1)
	var rej2: Dictionary = focus2.execute_focused_order()
	if bool(rej2.get("ok", true)) or str(rej2.get("reason", "")) != "WOULD_BANKRUPT":
		return "expected WOULD_BANKRUPT on live-book leveraged BUY %d, got %s" % [book_max + 1, str(rej2)]
	focus2.set_quantity(book_max)
	var ok2: Dictionary = focus2.execute_focused_order()
	if not bool(ok2.get("ok", false)) or bool(rc2.assess()["insolvent"]):
		return "live-book max_solvent=%d failed or tipped insolvent: %s" % [book_max, str(ok2)]

	# 3. Already-insolvent corp bypasses the WOULD_BANKRUPT guard (matches rc.assess()["insolvent"] spec).
	var rc3 := RunController.new(null, 63, DoomsdayClock.new(36000, 20000, 0, 0))
	rc3.docked_at = "ceres"
	rc3.cargo_capacity = 50
	rc3.cr = 1000
	var hud3 := OrbitalHUD.new(rc3, "ceres", "MACHINERY")
	var focus3 := hud3.gamepad_focus
	focus3.set_order_side(GamepadFocus.OrderSide.BUY)
	focus3.snap_depth_level(0)
	if focus3.get_max_allowed_quantity() <= 0:
		return "already-insolvent corp should not be clamped to 0 by WOULD_BANKRUPT guard"
	focus3.set_quantity(1)
	var ins_buy: Dictionary = focus3.execute_focused_order()
	if not bool(ins_buy.get("ok", false)):
		return "already-insolvent BUY should not be rejected with WOULD_BANKRUPT: %s" % str(ins_buy)
	return "ok"


func test_zero_qty_buy_reports_real_rejection_cause() -> String:
	# 1. Broke non-book BUY with order_qty=0 (post-clamp) -> INSUFFICIENT_CR.
	var rc1 := RunController.new(null, 71, DoomsdayClock.new(36000, 0, 0, 0))
	rc1.docked_at = "ceres"
	rc1.cargo_capacity = 50
	rc1.cr = 0
	var hud1 := OrbitalHUD.new(rc1, "ceres", "ORE")
	var f1 := hud1.gamepad_focus
	f1.set_order_side(GamepadFocus.OrderSide.BUY)
	f1.snap_depth_level(0)
	f1.clamp_quantity()
	if f1.order_qty != 0:
		return "expected broke clamp_quantity() == 0, got %d" % f1.order_qty
	var r1: Dictionary = f1.execute_focused_order()
	if bool(r1.get("ok", true)) or str(r1.get("reason", "")) != "INSUFFICIENT_CR":
		return "expected INSUFFICIENT_CR for broke non-book 0-qty BUY, got %s" % str(r1)

	# 2. Broke live-book BUY with order_qty=0 -> INSUFFICIENT_CR.
	var rc2 := RunController.new(null, 72, DoomsdayClock.new(36000, 0, 0, 0))
	rc2.docked_at = "earth"
	rc2.cargo_capacity = 50
	rc2.cr = 0
	var mkt2 := StationMarket.new()
	var hud2 := OrbitalHUD.new(rc2, "earth", "ORE")
	hud2.set_market(mkt2)
	var f2 := hud2.gamepad_focus
	f2.set_order_side(GamepadFocus.OrderSide.BUY)
	f2.snap_depth_level(0)
	f2.clamp_quantity()
	var r2: Dictionary = f2.execute_focused_order()
	if bool(r2.get("ok", true)) or str(r2.get("reason", "")) != "INSUFFICIENT_CR":
		return "expected INSUFFICIENT_CR for broke live-book 0-qty BUY, got %s" % str(r2)

	# 3. Full-hold non-book BUY with order_qty=0 -> INSUFFICIENT_CARGO_CAPACITY.
	var rc3 := RunController.new(null, 73, DoomsdayClock.new(36000, 0, 0, 0))
	rc3.docked_at = "ceres"
	rc3.cargo_capacity = 10
	rc3.cargo = {"ORE": 10}
	rc3.cr = 50000
	var hud3 := OrbitalHUD.new(rc3, "ceres", "ORE")
	var f3 := hud3.gamepad_focus
	f3.set_order_side(GamepadFocus.OrderSide.BUY)
	f3.snap_depth_level(0)
	f3.clamp_quantity()
	var r3: Dictionary = f3.execute_focused_order()
	if bool(r3.get("ok", true)) or str(r3.get("reason", "")) != "INSUFFICIENT_CARGO_CAPACITY":
		return "expected INSUFFICIENT_CARGO_CAPACITY for full-hold non-book 0-qty BUY, got %s" % str(r3)

	# 4. Full-hold live-book BUY with order_qty=0 -> INSUFFICIENT_CARGO_CAPACITY.
	var rc4 := RunController.new(null, 74, DoomsdayClock.new(36000, 0, 0, 0))
	rc4.docked_at = "earth"
	rc4.cargo_capacity = 10
	rc4.cargo = {"ORE": 10}
	rc4.cr = 50000
	var mkt4 := StationMarket.new()
	var hud4 := OrbitalHUD.new(rc4, "earth", "ORE")
	hud4.set_market(mkt4)
	var f4 := hud4.gamepad_focus
	f4.set_order_side(GamepadFocus.OrderSide.BUY)
	f4.snap_depth_level(0)
	f4.clamp_quantity()
	var r4: Dictionary = f4.execute_focused_order()
	if bool(r4.get("ok", true)) or str(r4.get("reason", "")) != "INSUFFICIENT_CARGO_CAPACITY":
		return "expected INSUFFICIENT_CARGO_CAPACITY for full-hold live-book 0-qty BUY, got %s" % str(r4)

	# 5. Empty live ask book BUY with order_qty=0 -> INSUFFICIENT_LIQUIDITY.
	var rc5 := RunController.new(null, 75, DoomsdayClock.new(36000, 0, 0, 0))
	rc5.docked_at = "earth"
	rc5.cargo_capacity = 50
	rc5.cr = 50000
	var mkt5 := StationMarket.new()
	var book5: OrderBook = mkt5.get_book("earth", "ORE")
	var saved_ask_px: float = float(book5.asks[0].limit_price) if not book5.asks.is_empty() else 10.0
	book5.asks.clear()
	var hud5 := OrbitalHUD.new(rc5, "earth", "ORE")
	hud5.set_market(mkt5)
	var f5 := hud5.gamepad_focus
	f5.set_order_side(GamepadFocus.OrderSide.BUY)
	f5.snap_depth_level(0)
	f5.set_quantity(0)
	var quote5: Dictionary = {"station": "earth", "commodity": "ORE", "side": "BUY", "index": 0, "price": saved_ask_px, "available_qty": 0, "order_qty": 0}
	var out5: Dictionary = OrderExecution.execute_focused_order(hud5, true, 0, 0, quote5, GamepadFocus.MAX_ORDER_QTY)
	if bool(out5.get("ok", true)) or str(out5.get("reason", "")) != "INSUFFICIENT_LIQUIDITY":
		return "expected INSUFFICIENT_LIQUIDITY for empty live ask book 0-qty BUY, got %s" % str(out5)

	# 6. Solvent/open-hold/liquid BUY with explicit order_qty=0 still reports INVALID_QUANTITY.
	var rc6 := RunController.new(null, 76, DoomsdayClock.new(36000, 0, 0, 0))
	rc6.docked_at = "ceres"
	rc6.cargo_capacity = 50
	rc6.cr = 50000
	var hud6 := OrbitalHUD.new(rc6, "ceres", "ORE")
	var f6 := hud6.gamepad_focus
	f6.set_order_side(GamepadFocus.OrderSide.BUY)
	f6.snap_depth_level(0)
	f6.set_quantity(0)
	var r6: Dictionary = f6.execute_focused_order()
	if bool(r6.get("ok", true)) or str(r6.get("reason", "")) != "INVALID_QUANTITY":
		return "expected INVALID_QUANTITY when player can buy but qty=0, got %s" % str(r6)
	return "ok"
