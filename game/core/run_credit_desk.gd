class_name RunCreditDesk
extends RefCounted
## Corporate credit desk (LTV borrowing & debt servicing) extracted from
## RunController (#137, #252, #280).
##
## Pure static helpers operating on a RunController instance so RunController
## stays a thin delegator without introducing any RefCounted reference cycles.


## Live doomsday interest rate in bps per minute after modifiers (#137).
static func interest_rate_bps(rc: RunController) -> int:
	return rc.doomsday.interest_rate_bps_per_minute


## Maximum principal debt permitted under the 2x net-worth LTV cap (5,000 CR floor, #137, #252).
static func borrow_limit_cr(rc: RunController) -> int:
	if rc.doomsday == null or rc.is_run_over() or rc.pending_bankruptcy:
		return 0
	if rc.sovereign != null and rc.sovereign.is_active():
		return 0
	return maxi(5000, rc.net_worth() * 2)


## Remaining liquid CR borrowing headroom before hitting the LTV cap (0 when insolvent or over).
static func borrow_headroom_cr(rc: RunController) -> int:
	if rc.doomsday == null or rc.is_run_over() or rc.pending_bankruptcy:
		return 0
	if rc.sovereign != null and rc.sovereign.is_active():
		return 0
	if bool(rc.assess()["insolvent"]):
		return 0
	return maxi(0, borrow_limit_cr(rc) - rc.doomsday.principal_debt)


## Borrow liquid CR against the corporation's doomsday debt principal (#137, #252).
## Capped at LTV: max_principal = maxi(5000, net_worth() * 2), and refuses when insolvent,
## while a Sovereign Takeover decree is active, or when the post-borrow balance sheet would
## trigger Chapter 11 (WOULD_BANKRUPT).
## Returns {ok, reason, amount, cr, total_debt}.
static func borrow_cr(rc: RunController, amount: int) -> Dictionary:
	var total_debt: int = rc.doomsday.get_total_debt() if rc.doomsday != null else 0
	var res: Dictionary = {
		"ok": false,
		"reason": "",
		"amount": 0,
		"cr": rc.cr,
		"total_debt": total_debt,
	}
	if rc.is_run_over() or rc.pending_bankruptcy:
		res["reason"] = "RUN_OVER"
		return res
	if rc.sovereign != null and rc.sovereign.is_active():
		res["reason"] = "SOVEREIGN_DECREE"
		return res
	if rc.doomsday == null:
		res["reason"] = "NO_CLOCK"
		return res
	if amount <= 0:
		res["reason"] = "INVALID_AMOUNT"
		return res
	if bool(rc.assess()["insolvent"]):
		res["reason"] = "WOULD_BANKRUPT"
		return res
	var max_principal: int = maxi(5000, rc.net_worth() * 2)
	var headroom: int = maxi(0, max_principal - rc.doomsday.principal_debt)
	if headroom <= 0:
		res["reason"] = "LTV_LIMIT"
		return res
	var grant: int = mini(amount, headroom)
	if rc._would_bankrupt(rc.cr + grant, {"doomsday": {
		"principal_debt": DoomsdayClock._sat_add(rc.doomsday.principal_debt, grant),
		"accrued_interest": rc.doomsday.accrued_interest,
		"accrued_burn": rc.doomsday.accrued_burn,
	}}):
		res["reason"] = "WOULD_BANKRUPT"
		return res
	var added: int = rc.doomsday.add_principal(grant)
	if added <= 0:
		res["reason"] = "LTV_LIMIT"
		return res
	rc.cr += added
	res["ok"] = true
	res["amount"] = added
	res["cr"] = rc.cr
	res["total_debt"] = rc.doomsday.get_total_debt()
	return res


## Service doomsday debt from liquid CR (#137, #252).
## Pays off accrued interest first, then accrued burn, then principal debt (clamped to cr and debt).
## Returns {ok, reason, amount, cr, total_debt}.
static func service_debt(rc: RunController, amount: int) -> Dictionary:
	var total_debt: int = rc.doomsday.get_total_debt() if rc.doomsday != null else 0
	var res: Dictionary = {
		"ok": false,
		"reason": "",
		"amount": 0,
		"cr": rc.cr,
		"total_debt": total_debt,
	}
	if rc.is_run_over() or rc.pending_bankruptcy:
		res["reason"] = "RUN_OVER"
		return res
	if rc.doomsday == null:
		res["reason"] = "NO_CLOCK"
		return res
	if amount <= 0:
		res["reason"] = "INVALID_AMOUNT"
		return res
	if total_debt <= 0:
		res["reason"] = "NO_DEBT"
		return res
	if rc.cr <= 0:
		res["reason"] = "INSUFFICIENT_CR"
		return res
	var payable: int = clampi(amount, 0, mini(rc.cr, total_debt))
	if payable <= 0:
		res["reason"] = "INSUFFICIENT_CR"
		return res
	var was_insolvent: bool = bool(rc.assess()["insolvent"])
	if not was_insolvent:
		var rem: int = payable
		var p_int: int = mini(rem, rc.doomsday.accrued_interest)
		rem -= p_int
		var p_burn: int = mini(rem, rc.doomsday.accrued_burn)
		rem -= p_burn
		var p_prin: int = mini(rem, rc.doomsday.principal_debt)
		if rc._would_bankrupt(rc.cr - payable, {"doomsday": {
			"principal_debt": rc.doomsday.principal_debt - p_prin,
			"accrued_interest": rc.doomsday.accrued_interest - p_int,
			"accrued_burn": rc.doomsday.accrued_burn - p_burn,
		}}):
			res["reason"] = "WOULD_BANKRUPT"
			return res
	var paid: int = rc.doomsday.service_debt(payable)
	rc.cr -= paid
	rc.reassess()
	res["ok"] = paid > 0
	res["reason"] = "" if paid > 0 else "NO_DEBT"
	res["amount"] = paid
	res["cr"] = rc.cr
	res["total_debt"] = rc.doomsday.get_total_debt()
	return res
