extends RefCounted
## Headless unit tests for ShortDesk ("Short the Sun", #235):
## initial margin (30%), hold cap (50%), borrow fee (2%/round), mark-to-market margin calls,
## forced liquidation, cover-at-any-station settlement, JSON roundtrip, and RunController wiring.


static func _json(d: Dictionary) -> Dictionary:
	return JSON.parse_string(JSON.stringify(d))


static func _hash(rc: RunController) -> String:
	return RunSave.state_hash(rc, StationMarket.new(), Bags.new("t", null, 1))


func test_math_helpers_and_constants() -> String:
	if ShortDesk.INITIAL_MARGIN_BPS != 3000 or ShortDesk.HOLD_CAP_BPS != 5000:
		return "expected 30% initial margin and 50% hold cap constants"
	if ShortDesk.BORROW_FEE_BPS != 200 or ShortDesk.MAINTENANCE_MARGIN_BPS != 1500:
		return "expected 2% borrow fee and 15% maintenance margin constants"
	if ShortDesk.max_short_units(100) != 50 or ShortDesk.max_short_units(101) != 50 or ShortDesk.max_short_units(0) != 0:
		return "max_short_units mismatch"
	# 30% of 10 * 30 = 90 CR
	if ShortDesk.initial_margin_for(10, 30) != 90:
		return "initial_margin_for(10, 30) expected 90, got %d" % ShortDesk.initial_margin_for(10, 30)
	# 2% of 10 * 30 = 6 CR
	if ShortDesk.borrow_fee_for(10, 30) != 6:
		return "borrow_fee_for(10, 30) expected 6, got %d" % ShortDesk.borrow_fee_for(10, 30)
	# 15% of 10 * 30 = 45 CR
	if ShortDesk.maintenance_margin_for(10, 30) != 45:
		return "maintenance_margin_for(10, 30) expected 45, got %d" % ShortDesk.maintenance_margin_for(10, 30)
	# Short profit when price drops, loss when price rises.
	if ShortDesk.unrealized_pnl(10, 30, 10) != 200 or ShortDesk.unrealized_pnl(10, 30, 50) != -200:
		return "unrealized_pnl sign/magnitude wrong"
	return "ok"


func test_open_refusals_and_hold_cap() -> String:
	var desk := ShortDesk.new()
	if desk.can_open("ORE", 10, 30, "earth", 5000, 100, true, true)["reason"] != "RUN_OVER":
		return "run_over must refuse"
	if desk.can_open("ORE", 10, 30, "earth", 5000, 100, false, false)["reason"] != "IN_TRANSIT":
		return "in_transit must refuse"
	if desk.can_open("ORE", 10, 30, "jupiter", 5000, 100)["reason"] != "INVALID_STATION":
		return "invalid station must refuse"
	if desk.can_open("UNOBTANIUM", 10, 30, "earth", 5000, 100)["reason"] != "INVALID_COMMODITY":
		return "invalid commodity must refuse"
	if desk.can_open("ORE", 0, 30, "earth", 5000, 100)["reason"] != "INVALID_QTY":
		return "non-positive qty must refuse"
	if desk.can_open("ORE", 10, 0, "earth", 5000, 100)["reason"] != "INVALID_PRICE":
		return "non-positive price must refuse"
	if desk.can_open("ORE", 51, 30, "earth", 5000, 100)["reason"] != "EXCEEDS_HOLD_CAP":
		return "51 units exceeds 50% cap of 100 hold"
	if desk.can_open("ORE", 10, 30, "earth", 89, 100)["reason"] != "INSUFFICIENT_MARGIN":
		return "89 CR cannot post 90 CR margin"
	var r1: Dictionary = desk.open_position("ORE", 30, 30, "earth", 1, 5000, 100)
	if not bool(r1["ok"]) or int(r1["margin_cr"]) != 270 or desk.remaining_short_capacity(100) != 20:
		return "first open failed: %s" % str(r1)
	if desk.open_position("FUEL", 21, 10, "earth", 1, 5000, 100)["reason"] != "EXCEEDS_HOLD_CAP":
		return "aggregate short qty across positions must enforce 50% hold cap"
	var r2: Dictionary = desk.open_position("FUEL", 20, 10, "earth", 1, 5000, 100)
	if not bool(r2["ok"]) or desk.remaining_short_capacity(100) != 0:
		return "exact cap fill failed: %s" % str(r2)
	return "ok"


func test_cover_at_any_station_profit_and_loss_shortfall() -> String:
	var desk := ShortDesk.new()
	var o1: Dictionary = desk.open_position("ORE", 10, 30, "earth", 0, 1000, 100)
	var id1: String = str(o1["position"]["id"])
	if desk.cover_position("missing", "ceres", 10, 2, 1000)["reason"] != "NOT_FOUND":
		return "missing id must return NOT_FOUND"
	if desk.cover_position(id1, "ceres", 10, 2, 1000, false)["reason"] != "IN_TRANSIT":
		return "cannot cover while in transit"
	# Cover at Ceres at 10 CR: pnl = (30 - 10) * 10 = +200, settlement = 90 + 200 = +290 CR.
	var c1: Dictionary = desk.cover_position(id1, "ceres", 10, 2, 910)
	if not bool(c1["ok"]) or int(c1["pnl_cr"]) != 200 or int(c1["settlement_cr"]) != 290 or int(c1["cr_delta"]) != 290:
		return "profitable cover mismatch: %s" % str(c1)
	if desk.has_open() or desk.realized_pnl_cr != 200 or desk.covered_count != 1:
		return "desk totals wrong after cover"

	# Loss exceeding collateral: short 10 ORE @ 30 (collateral 90), cover @ 50 -> pnl -200, settlement -110.
	var o2: Dictionary = desk.open_position("ORE", 10, 30, "earth", 3, 1000, 100)
	var id2: String = str(o2["position"]["id"])
	var c2: Dictionary = desk.cover_position(id2, "luna", 50, 4, 40)
	if not bool(c2["ok"]) or int(c2["pnl_cr"]) != -200 or int(c2["settlement_cr"]) != -110:
		return "deep loss settlement mismatch: %s" % str(c2)
	if int(c2["cr_delta"]) != -40 or int(c2["shortfall_cr"]) != 70:
		return "shortfall split mismatch: %s" % str(c2)
	return "ok"


func test_advance_round_borrow_fee_margin_call_and_liquidation() -> String:
	var desk := ShortDesk.new()
	# Short 10 ORE @ 30 -> collateral 90 CR.
	desk.open_position("ORE", 10, 30, "earth", 0, 1000, 100)
	# Round 1 @ mark 30: fee = 6 CR, equity = 90 >= maint 45 -> no margin call.
	var r1: Dictionary = desk.advance_round(1, {"ORE": 30}, 500)
	if int(r1["borrow_fee_cr"]) != 6 or int(r1["cr_delta"]) != -6 or not (r1["margin_calls"] as Array).is_empty():
		return "round 1 steady mark mismatch: %s" % str(r1)
	# Re-running round 1 is idempotent.
	var r1_dup: Dictionary = desk.advance_round(1, {"ORE": 30}, 500)
	if int(r1_dup["borrow_fee_cr"]) != 0 or int(r1_dup["cr_delta"]) != 0:
		return "advance_round must be idempotent per round"

	# Round 2 @ mark 38: fee = 7 (10*38*200/10000=7), pnl = -80, equity = 90-80 = 10, maint = 57 -> call 47 CR!
	# Player has 500 CR -> covers fee (7) + margin call (47) = -54 CR; collateral becomes 137 CR.
	var r2: Dictionary = desk.advance_round(2, {"ORE": 38}, 500)
	if int(r2["borrow_fee_cr"]) != 7 or int(r2["margin_call_cr"]) != 47 or int(r2["cr_delta"]) != -54:
		return "round 2 margin call mismatch: %s" % str(r2)
	if not (r2["liquidated"] as Array).is_empty() or not desk.has_open():
		return "funded margin call must not liquidate"
	if int(desk.positions[0]["collateral_cr"]) != 137:
		return "margin call did not top up collateral: %d" % int(desk.positions[0]["collateral_cr"])

	# Round 3 @ mark 55 with only 10 CR cash: forced liquidation!
	# Fee = 11 (paid 10 from cash, 1 from collateral -> collateral 136).
	# pnl = (30 - 55) * 10 = -250, equity = 136 - 250 = -114 < maint 82 -> call 196 > 0 cash -> liquidate!
	# shortfall = 114 CR.
	var r3: Dictionary = desk.advance_round(3, {"ORE": 55}, 10)
	if (r3["liquidated"] as Array).size() != 1 or desk.has_open() or desk.liquidated_count != 1:
		return "unfunded margin call must force-liquidate: %s" % str(r3)
	if int(r3["shortfall_cr"]) != 114 or int(r3["cr_delta"]) != -10:
		return "liquidation shortfall mismatch: %s" % str(r3)
	return "ok"


func test_to_dict_from_dict_and_tamper_sanitization() -> String:
	var desk := ShortDesk.new()
	desk.open_position("ORE", 12, 31, "earth", 2, 5000, 100)
	desk.open_position("FOOD", 8, 30, "ceres", 3, 5000, 100)
	desk.advance_round(4, {"ORE": 28, "FOOD": 30}, 5000)
	var snap: Dictionary = desk.to_dict()
	var restored: ShortDesk = ShortDesk.from_dict(_json(snap))
	if RunSave.canonical(restored.to_dict()) != RunSave.canonical(snap):
		return "JSON roundtrip altered ShortDesk: %s vs %s" % [str(restored.to_dict()), str(snap)]

	if not ShortDesk.from_dict(null).is_empty() or not ShortDesk.from_dict("bad").is_empty():
		return "non-dict input must yield empty ShortDesk"
	var tampered: ShortDesk = ShortDesk.from_dict({
		"next_seq": -5,
		"total_borrow_fees_cr": -99,
		"covered_count": -2,
		"liquidated_count": -1,
		"positions": [
			"bad",
			{"id": "x1", "commodity": "GOLD", "qty": 10, "entry_station": "earth", "entry_price": 10},
			{"id": "x2", "commodity": "ORE", "qty": 10, "entry_station": "pluto", "entry_price": 10},
			{"id": "dup", "commodity": "ORE", "qty": 10.0, "entry_station": "earth", "entry_price": 30.0, "collateral_cr": 90.0},
			{"id": "dup", "commodity": "FUEL", "qty": 5, "entry_station": "luna", "entry_price": 9, "collateral_cr": 13},
		],
	})
	if tampered.next_seq < 1 or tampered.total_borrow_fees_cr != 0 or tampered.covered_count != 0 or tampered.liquidated_count != 0:
		return "negative counters not clamped"
	if tampered.positions.size() != 2 or str(tampered.positions[0]["id"]) == str(tampered.positions[1]["id"]):
		return "tampered positions not filtered/disambiguated: %s" % str(tampered.positions)
	return "ok"


func test_run_controller_short_lifecycle_hash_and_chapter11() -> String:
	var tpr: int = 4
	var bare := RunController.new(null, 235, DoomsdayClock.new(36000, 0, 0, 0), {}, tpr)
	var attached := RunController.new(null, 235, DoomsdayClock.new(36000, 0, 0, 0), {}, tpr)
	attached.attach_short_desk()
	if bare.to_dict().has("short_desk") or attached.to_dict().has("short_desk"):
		return "empty short_desk must be omitted from RunController.to_dict()"
	if _hash(bare) != _hash(attached):
		return "attaching empty ShortDesk changed state_hash"

	var opened_ev: Array = []
	var covered_ev: Array = []
	var margin_ev: Array = []
	bare.short_opened.connect(func(p: Dictionary): opened_ev.append(p["id"]))
	bare.short_covered.connect(func(p: Dictionary, pnl: int): covered_ev.append({"id": p["id"], "pnl": pnl}))
	bare.short_margin_call.connect(func(amt: int, liq: int): margin_ev.append({"amt": amt, "liq": liq}))

	# Short 20 ORE on Earth (base price 31) -> notional 620, margin 186.
	var cr0: int = bare.cr
	var op: Dictionary = bare.open_short("ORE", 20)
	if not bool(op["ok"]) or int(op["margin_cr"]) != 186 or bare.cr != cr0 - 186:
		return "open_short failed: %s cr=%d" % [str(op), bare.cr]
	var sid: String = str(op["position"]["id"])
	if opened_ev != [sid]:
		return "short_opened signal missing"

	# Roundtrip through RunController to_dict/from_dict preserves short_desk and hash.
	var hash_before: String = _hash(bare)
	var rc2 := RunController.from_dict(_json(bare.to_dict()))
	if rc2.short_desk == null or rc2.short_desk.positions.size() != 1 or _hash(rc2) != hash_before:
		return "RunController roundtrip lost short_desk or drifted hash"

	# Advance 1 round -> automatic borrow fee charged (20 * 31 * 200 / 10000 = 12 CR).
	var cr_pre_adv: int = bare.cr
	var guard: int = 0
	while bare.get_current_round() < 1 and guard < 100:
		bare.sim_clock.paused = false
		bare.advance(bare.sim_clock.tick_delta + 0.0001)
		guard += 1
	if bare.cr != cr_pre_adv - 12:
		return "expected 12 CR borrow fee on round 1 advance, cr=%d (pre=%d)" % [bare.cr, cr_pre_adv]

	# Cover at Ceres (base price 9.5 -> 10 CR): pnl = (31 - 10) * 20 = +420, settlement = 186 + 420 = +606.
	bare.docked_at = "ceres"
	var cr_pre_cov: int = bare.cr
	var cov: Dictionary = bare.cover_short(sid)
	if not bool(cov["ok"]) or int(cov["pnl_cr"]) != 420 or bare.cr != cr_pre_cov + 606:
		return "cover_short at Ceres mismatch: %s cr=%d" % [str(cov), bare.cr]
	if covered_ev.size() != 1 or int(covered_ev[0]["pnl"]) != 420:
		return "short_covered signal mismatch: %s" % str(covered_ev)

	# WOULD_BANKRUPT guard: if debt leaves zero excess over liquidation value, opening a short fails.
	var tight := RunController.new(null, 9, DoomsdayClock.new(36000, 0, 0, 0), {}, tpr)
	tight.doomsday.principal_debt = tight.cr
	if tight.open_short("ORE", 10)["reason"] != "WOULD_BANKRUPT":
		return "open_short must reject margin lock that triggers instant insolvency"

	# Chapter 11 filing forfeits/liquidates open short positions.
	var bankrupt := RunController.new(null, 10, DoomsdayClock.new(36000, 0, 0, 0), {}, tpr)
	var os: Dictionary = bankrupt.open_short("ORE", 10, 30)
	if not bool(os["ok"]):
		return "setup short before ch11 failed"
	bankrupt.doomsday.add_principal(500000)
	var rep: Dictionary = bankrupt.file_bankruptcy()
	if rep.is_empty() or not (rep["forfeited"] as Dictionary).has("shorts"):
		return "Chapter 11 report must record forfeited shorts: %s" % str(rep)
	if bankrupt.short_desk != null and bankrupt.short_desk.has_any():
		return "Chapter 11 filing must clear short_desk state"
	return "ok"


func test_run_controller_margin_call_signal_and_market_pricing() -> String:
	var mkt := StationMarket.new(["earth", "mars", "ceres"])
	var rc := RunController.new(null, 77, DoomsdayClock.new(36000, 0, 0, 0), {}, 4)
	var margin_ev: Array = []
	rc.short_margin_call.connect(func(amt: int, liq: int): margin_ev.append({"amt": amt, "liq": liq}))
	var op: Dictionary = rc.open_short("ORE", 10, -1, mkt)
	if not bool(op["ok"]) or int(op["entry_price"]) <= 0:
		return "market-priced open_short failed: %s" % str(op)
	# Spike ORE mark price to trigger margin call.
	var spike_px: int = int(op["entry_price"]) * 2
	var res: Dictionary = rc.advance_short_desk(1, {"ORE": spike_px})
	if int(res["margin_call_cr"]) <= 0 or margin_ev.size() != 1:
		return "expected margin call signal on price spike: res=%s ev=%s" % [str(res), str(margin_ev)]
	return "ok"
