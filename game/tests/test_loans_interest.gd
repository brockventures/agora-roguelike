extends RefCounted
## Tests for loans and interest system with corrupt_regulator perk (#137).

const ARES: String = "ares_heavy"
const TPR: int = 30

func _ctx(cr: int = 100000, mods: Dictionary = {}) -> Dictionary:
	var rc := RunController.new(null, 21, null, mods, TPR)
	rc.world = Barons.for_new_run()
	rc.world.rivals.clear()
	rc.cr = cr
	var hud := OrbitalHUD.new(rc)
	var lp := M0Loop.new(hud)
	lp.dock_at("mars")
	return {"rc": rc, "hud": hud, "loop": lp, "world": rc.world, "market": lp.market}

func _owned(ids: Array) -> MetaProfile:
	var p := MetaProfile.new()
	for id in ids:
		p.add_unlock(id)
	return p

func test_corrupt_regulator_lowers_interest_rate_bps() -> String:
	var t := Parachutes.load()
	var plain_rc := RunController.new(MetaProfile.new(), 1)
	if plain_rc.interest_rate_bps() != DoomsdayClock.DEFAULT_INTEREST_RATE_BPS_PER_MINUTE:
		return "expected default interest %d, got %d" % [DoomsdayClock.DEFAULT_INTEREST_RATE_BPS_PER_MINUTE, plain_rc.interest_rate_bps()]

	var p := _owned(["corrupt_regulator"])
	var perk_rc := RunController.new(p, 1, null, t.modifiers(p))
	var expected_rate: int = DoomsdayClock.DEFAULT_INTEREST_RATE_BPS_PER_MINUTE - 50
	if perk_rc.interest_rate_bps() != expected_rate:
		return "expected modified interest %d bps, got %d" % [expected_rate, perk_rc.interest_rate_bps()]
	return "ok"

func test_borrow_cr_adds_cash_and_principal() -> String:
	var rc := RunController.new(null, 1, DoomsdayClock.new(36000, 10000, 0, 100))
	rc.cr = 20000  # solvent corp: net_worth = 10000, LTV cap = 20000, headroom = 10000
	var initial_cr := rc.cr
	var initial_debt := rc.doomsday.principal_debt

	# Invalid borrows return structured failure and change nothing
	var zero_res: Dictionary = rc.borrow_cr(0)
	if bool(zero_res.get("ok", false)) or int(zero_res.get("amount", 0)) != 0 or str(zero_res.get("reason", "")) != "INVALID_AMOUNT":
		return "zero borrow should fail with INVALID_AMOUNT, got %s" % str(zero_res)
	var neg_res: Dictionary = rc.borrow_cr(-500)
	if bool(neg_res.get("ok", false)) or int(neg_res.get("amount", 0)) != 0 or str(neg_res.get("reason", "")) != "INVALID_AMOUNT":
		return "negative borrow should fail with INVALID_AMOUNT, got %s" % str(neg_res)
	if rc.cr != initial_cr or rc.doomsday.principal_debt != initial_debt:
		return "invalid borrow altered state"

	# Borrow 5000 CR
	var borrowed: Dictionary = rc.borrow_cr(5000)
	if not bool(borrowed.get("ok", false)) or int(borrowed.get("amount", 0)) != 5000 or str(borrowed.get("reason", "")) != "":
		return "expected ok=true amount=5000 borrowed, got %s" % str(borrowed)
	if rc.cr != initial_cr + 5000 or int(borrowed.get("cr", 0)) != rc.cr:
		return "expected CR %d, got %d (res=%s)" % [initial_cr + 5000, rc.cr, str(borrowed)]
	if rc.doomsday.principal_debt != initial_debt + 5000 or int(borrowed.get("total_debt", 0)) != rc.doomsday.get_total_debt():
		return "expected principal debt %d, got %d (res=%s)" % [initial_debt + 5000, rc.doomsday.principal_debt, str(borrowed)]
	return "ok"

func test_borrow_cr_would_bankrupt_and_ltv_safety_checks() -> String:
	# 1. Insolvent corp (cr=5000 < principal_debt=10000) must refuse borrow with WOULD_BANKRUPT.
	var rc_ins := RunController.new(null, 1, DoomsdayClock.new(36000, 10000, 0, 100))
	var res_ins: Dictionary = rc_ins.borrow_cr(5000)
	if bool(res_ins.get("ok", false)) or str(res_ins.get("reason", "")) != "WOULD_BANKRUPT" or int(res_ins.get("amount", 0)) != 0:
		return "expected WOULD_BANKRUPT for insolvent borrow, got %s" % str(res_ins)
	if rc_ins.cr != Chapter11.FRESH_START_CR or rc_ins.doomsday.principal_debt != 10000:
		return "refused insolvent borrow mutated state"
	if rc_ins.borrow_headroom_cr() != 0:
		return "expected 0 borrow headroom when insolvent, got %d" % rc_ins.borrow_headroom_cr()

	# 2. Solvent corp clamped at LTV cap (2x net_worth, 5000 floor), then LTV_LIMIT on next borrow.
	var rc_ltv := RunController.new(null, 1, DoomsdayClock.new(36000, 0, 0, 100))
	rc_ltv.cr = 8000  # net_worth = 8000 -> LTV cap = 16000
	if rc_ltv.borrow_limit_cr() != 16000 or rc_ltv.borrow_headroom_cr() != 16000:
		return "expected limit/headroom 16000, got %d / %d" % [rc_ltv.borrow_limit_cr(), rc_ltv.borrow_headroom_cr()]
	var first: Dictionary = rc_ltv.borrow_cr(25000)
	if not bool(first.get("ok", false)) or int(first.get("amount", 0)) != 16000 or rc_ltv.cr != 24000 or rc_ltv.doomsday.principal_debt != 16000:
		return "expected LTV-clamped borrow of 16000, got %s" % str(first)
	var second: Dictionary = rc_ltv.borrow_cr(1000)
	if bool(second.get("ok", false)) or str(second.get("reason", "")) != "LTV_LIMIT" or int(second.get("amount", 0)) != 0:
		return "expected LTV_LIMIT at ceiling, got %s" % str(second)

	# 3. Run-over / pending bankruptcy guards.
	rc_ltv.pending_bankruptcy = true
	var res_pend: Dictionary = rc_ltv.borrow_cr(100)
	if bool(res_pend.get("ok", false)) or str(res_pend.get("reason", "")) != "RUN_OVER":
		return "expected RUN_OVER during pending bankruptcy, got %s" % str(res_pend)
	return "ok"

func test_interest_compounding_on_borrowed_debt() -> String:
	var t := Parachutes.load()
	var p := _owned(["corrupt_regulator"])
	# Start clock with 0 base burn and 0 initial debt to isolate interest
	var clock := DoomsdayClock.new(36000, 0, 0, 100, 1)
	var rc := RunController.new(p, 1, clock, t.modifiers(p), TPR)

	if rc.interest_rate_bps() != 50:
		return "expected 50 bps interest rate, got %d" % rc.interest_rate_bps()

	var b1: Dictionary = rc.borrow_cr(10000)
	if not bool(b1.get("ok", false)) or rc.doomsday.principal_debt != 10000:
		return "expected 10000 principal debt, got %s" % str(b1)

	# Advance 60 seconds (1 minute at 1 tick/sec)
	rc.doomsday.step_ticks(60)

	# 10,000 * 50 / 10,000 = 50 CR interest accrued
	if rc.doomsday.accrued_interest != 50:
		return "expected 50 accrued interest at 50 bps, got %d" % rc.doomsday.accrued_interest

	# Contrast with unmodded clock (100 bps)
	var unmod_clock := DoomsdayClock.new(36000, 0, 0, 100, 1)
	var plain_rc := RunController.new(null, 1, unmod_clock, {}, TPR)
	var b2: Dictionary = plain_rc.borrow_cr(10000)
	if not bool(b2.get("ok", false)):
		return "expected unmodded borrow to succeed, got %s" % str(b2)
	plain_rc.doomsday.step_ticks(60)
	if plain_rc.doomsday.accrued_interest != 100:
		return "expected 100 accrued interest at 100 bps for unmodded run, got %d" % plain_rc.doomsday.accrued_interest

	return "ok"

func test_service_debt_order_of_payments() -> String:
	# Clock with 1000 principal, 50 accrued interest, 100 burn
	var clock := DoomsdayClock.new(36000, 1000, 0, 100, 1)
	clock.accrued_interest = 50
	clock.accrued_burn = 100
	var rc := RunController.new(null, 1, clock)
	rc.cr = 1000

	# 1. Partial payment: Pay 30 CR (pays portion of interest)
	var paid: Dictionary = rc.service_debt(30)
	if not bool(paid.get("ok", false)) or int(paid.get("amount", 0)) != 30 or rc.cr != 970 or int(paid.get("cr", 0)) != 970 or int(paid.get("total_debt", 0)) != 1120:
		return "payment 1 failed: %s, cr %d" % [str(paid), rc.cr]
	if clock.accrued_interest != 20:
		return "expected 20 remaining interest, got %d" % clock.accrued_interest
	if clock.accrued_burn != 100:
		return "expected 100 remaining burn, got %d" % clock.accrued_burn
	if clock.principal_debt != 1000:
		return "expected 1000 remaining principal, got %d" % clock.principal_debt

	# 2. Pay 50 CR: clears remaining 20 interest and 30 burn
	paid = rc.service_debt(50)
	if not bool(paid.get("ok", false)) or int(paid.get("amount", 0)) != 50 or rc.cr != 920 or int(paid.get("total_debt", 0)) != 1070:
		return "payment 2 failed: %s, cr %d" % [str(paid), rc.cr]
	if clock.accrued_interest != 0:
		return "expected 0 remaining interest, got %d" % clock.accrued_interest
	if clock.accrued_burn != 70:
		return "expected 70 remaining burn, got %d" % clock.accrued_burn
	if clock.principal_debt != 1000:
		return "expected 1000 remaining principal, got %d" % clock.principal_debt

	# 3. Pay cannot exceed available CR
	rc.cr = 40
	paid = rc.service_debt(100)
	if not bool(paid.get("ok", false)) or int(paid.get("amount", 0)) != 40 or rc.cr != 0 or int(paid.get("total_debt", 0)) != 1030:
		return "clamped payment failed: %s, cr %d" % [str(paid), rc.cr]
	if clock.accrued_burn != 30:
		return "expected 30 remaining burn, got %d" % clock.accrued_burn

	# 4. Structured failure codes: INSUFFICIENT_CR, INVALID_AMOUNT, NO_DEBT, RUN_OVER
	var no_cr: Dictionary = rc.service_debt(50)
	if bool(no_cr.get("ok", false)) or str(no_cr.get("reason", "")) != "INSUFFICIENT_CR":
		return "expected INSUFFICIENT_CR at 0 CR, got %s" % str(no_cr)
	var bad_amt: Dictionary = rc.service_debt(0)
	if bool(bad_amt.get("ok", false)) or str(bad_amt.get("reason", "")) != "INVALID_AMOUNT":
		return "expected INVALID_AMOUNT for 0 payment, got %s" % str(bad_amt)
	rc.cr = 5000
	var clear_all: Dictionary = rc.service_debt(5000)
	if not bool(clear_all.get("ok", false)) or int(clear_all.get("amount", 0)) != 1030 or int(clear_all.get("total_debt", -1)) != 0 or rc.cr != 3970:
		return "expected full payoff clamped to 1030 remaining debt, got %s cr=%d" % [str(clear_all), rc.cr]
	var no_debt: Dictionary = rc.service_debt(100)
	if bool(no_debt.get("ok", false)) or str(no_debt.get("reason", "")) != "NO_DEBT":
		return "expected NO_DEBT when debt is 0, got %s" % str(no_debt)

	return "ok"

func test_levers_credit_rate_bps_with_and_without_perk() -> String:
	var t := Parachutes.load()
	var po := Parachutes.load_policies()
	var w := Barons.for_new_run()

	var plain_rc := RunController.new(MetaProfile.new(), 1)
	if Levers.credit_rate_bps(w, plain_rc) != 2000:
		return "expected base credit rate 2000 bps, got %d" % Levers.credit_rate_bps(w, plain_rc)

	var p := _owned(["corrupt_regulator"])
	var perk_rc := RunController.new(p, 1, null, t.modifiers(p))
	if Levers.credit_rate_bps(w, perk_rc) != 2000:
		return "expected credit rate 2000 bps with corrupt_regulator, got %d" % Levers.credit_rate_bps(w, perk_rc)

	var both_mods := Parachutes.combine(t.modifiers(p), po.modifiers_for(["covenant_relief"]))
	var both_rc := RunController.new(p, 1, null, both_mods)
	if both_rc.interest_rate_bps() != 0:
		return "expected player interest rate 0 bps with corrupt_regulator + covenant_relief, got %d" % both_rc.interest_rate_bps()
	if Levers.credit_rate_bps(w, both_rc) != 2000:
		return "expected credit rate 2000 bps with corrupt_regulator + covenant_relief, got %d" % Levers.credit_rate_bps(w, both_rc)
	return "ok"

func test_open_credit_uses_modified_rate() -> String:
	var t := Parachutes.load()
	var po := Parachutes.load_policies()
	var p := _owned(["corrupt_regulator"])
	var mods := Parachutes.combine(t.modifiers(p), po.modifiers_for(["covenant_relief"]))
	var c := _ctx(100000, mods)
	var rc: RunController = c["rc"]
	var w: Barons = c["world"]
	var s: BaronState = w.state(ARES)
	s.treasury_cr = 42000  # press baron to 70%

	if rc.interest_rate_bps() != 0:
		return "expected player interest rate 0 bps, got %d" % rc.interest_rate_bps()

	var r: Dictionary = w.open_credit(rc, "mars")
	if not bool(r["ok"]):
		return "open_credit failed: %s" % str(r)

	var principal: int = int(r["principal"])
	var expected_due: int = principal * (10000 + 2000) / 10000
	if int(r["due"]) != expected_due:
		return "expected due %d, got %d" % [expected_due, int(r["due"])]

	var credit_record: Dictionary = s.scratch.get("credit", {})
	if int(credit_record.get("rate_bps", 0)) != 2000:
		return "scratch credit rate_bps expected 2000, got %s" % str(credit_record.get("rate_bps"))

	var events: Array = r.get("events", [])
	if events.is_empty() or int(events[0].get("rate_bps", 0)) != 2000:
		return "credit_open event missing rate_bps 2000: %s" % str(events)

	return "ok"

func test_controller_save_load_preserves_loan_debt() -> String:
	var clock := DoomsdayClock.new(36000, 10000, 0, 100)
	var rc := RunController.new(null, 1, clock)
	rc.cr = 50000
	rc.borrow_cr(20000)
	rc.service_debt(5000)

	var d := rc.to_dict()
	var loaded := RunController.from_dict(d)

	if loaded.cr != rc.cr:
		return "cr mismatch after save/load: %d vs %d" % [loaded.cr, rc.cr]
	if loaded.doomsday.principal_debt != rc.doomsday.principal_debt:
		return "principal debt mismatch after save/load: %d vs %d" % [loaded.doomsday.principal_debt, rc.doomsday.principal_debt]
	if loaded.interest_rate_bps() != rc.interest_rate_bps():
		return "interest rate mismatch after save/load: %d vs %d" % [loaded.interest_rate_bps(), rc.interest_rate_bps()]

	return "ok"
