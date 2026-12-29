extends RefCounted
## Direct unit tests for RunCreditDesk module extraction and RunController delegation parity (#280).


func _rc(cr: int = 10000, debt: int = 0, interest_bps: int = 100) -> RunController:
	var clock := DoomsdayClock.new(36000, debt, 0, interest_bps)
	var rc := RunController.new(null, 280, clock)
	rc.cr = cr
	return rc


func test_run_credit_desk_limits_and_interest_rate_parity() -> String:
	var rc := _rc(8000, 2000, 125)
	if RunCreditDesk.interest_rate_bps(rc) != 125 or rc.interest_rate_bps() != 125:
		return "interest_rate_bps mismatch: %d" % RunCreditDesk.interest_rate_bps(rc)
	# net_worth = 8000 - 2000 = 6000 -> 2x LTV cap = 12000, headroom = 10000.
	if RunCreditDesk.borrow_limit_cr(rc) != 12000 or rc.borrow_limit_cr() != 12000:
		return "borrow_limit_cr mismatch: %d" % RunCreditDesk.borrow_limit_cr(rc)
	if RunCreditDesk.borrow_headroom_cr(rc) != 10000 or rc.borrow_headroom_cr() != 10000:
		return "borrow_headroom_cr mismatch: %d" % RunCreditDesk.borrow_headroom_cr(rc)

	# Active sovereign decree zeroes both limit and headroom and blocks borrow_cr.
	rc.sovereign = SovereignTakeover.load_default()
	rc.sovereign.start(0)
	if RunCreditDesk.borrow_limit_cr(rc) != 0 or RunCreditDesk.borrow_headroom_cr(rc) != 0:
		return "sovereign decree must zero borrow limit and headroom"
	var blocked: Dictionary = RunCreditDesk.borrow_cr(rc, 1000)
	if bool(blocked["ok"]) or str(blocked["reason"]) != "SOVEREIGN_DECREE":
		return "expected SOVEREIGN_DECREE block, got %s" % str(blocked)
	return "ok"


func test_run_credit_desk_borrow_and_service_lifecycle() -> String:
	var rc := _rc(10000, 0, 100)
	var bad: Dictionary = RunCreditDesk.borrow_cr(rc, 0)
	if bool(bad["ok"]) or str(bad["reason"]) != "INVALID_AMOUNT":
		return "expected INVALID_AMOUNT, got %s" % str(bad)

	# Borrow 25,000 -> clamped to 20,000 (2x net_worth).
	var b1: Dictionary = RunCreditDesk.borrow_cr(rc, 25000)
	if not bool(b1["ok"]) or int(b1["amount"]) != 20000 or rc.cr != 30000 or rc.doomsday.principal_debt != 20000:
		return "clamped borrow mismatch: %s cr=%d debt=%d" % [str(b1), rc.cr, rc.doomsday.principal_debt]
	var b2: Dictionary = RunCreditDesk.borrow_cr(rc, 500)
	if bool(b2["ok"]) or str(b2["reason"]) != "LTV_LIMIT":
		return "expected LTV_LIMIT, got %s" % str(b2)

	# Service debt prioritizes interest -> burn -> principal.
	rc.doomsday.accrued_interest = 400
	rc.doomsday.accrued_burn = 600
	var s1: Dictionary = RunCreditDesk.service_debt(rc, 1500)
	if not bool(s1["ok"]) or int(s1["amount"]) != 1500:
		return "service_debt failed: %s" % str(s1)
	if rc.doomsday.accrued_interest != 0 or rc.doomsday.accrued_burn != 0 or rc.doomsday.principal_debt != 19500:
		return "service_debt priority order wrong: i=%d b=%d p=%d" % [rc.doomsday.accrued_interest, rc.doomsday.accrued_burn, rc.doomsday.principal_debt]
	if rc.cr != 28500 or int(s1["total_debt"]) != 19500:
		return "service_debt cr/total_debt mismatch: cr=%d res=%s" % [rc.cr, str(s1)]

	# Full payoff followed by NO_DEBT guard.
	var s2: Dictionary = rc.service_debt(50000)
	if not bool(s2["ok"]) or int(s2["amount"]) != 19500 or rc.doomsday.get_total_debt() != 0:
		return "delegated full payoff failed: %s" % str(s2)
	var s3: Dictionary = RunCreditDesk.service_debt(rc, 100)
	if bool(s3["ok"]) or str(s3["reason"]) != "NO_DEBT":
		return "expected NO_DEBT after payoff, got %s" % str(s3)
	return "ok"


func test_run_credit_desk_insolvency_and_run_over_guards() -> String:
	var rc := _rc(2000, 10000, 100)
	var ins: Dictionary = RunCreditDesk.borrow_cr(rc, 500)
	if bool(ins["ok"]) or str(ins["reason"]) != "WOULD_BANKRUPT":
		return "insolvent borrow must return WOULD_BANKRUPT, got %s" % str(ins)

	rc.pending_bankruptcy = true
	if str(RunCreditDesk.borrow_cr(rc, 500)["reason"]) != "RUN_OVER":
		return "pending_bankruptcy borrow must return RUN_OVER"
	if str(RunCreditDesk.service_debt(rc, 500)["reason"]) != "RUN_OVER":
		return "pending_bankruptcy service_debt must return RUN_OVER"
	return "ok"
