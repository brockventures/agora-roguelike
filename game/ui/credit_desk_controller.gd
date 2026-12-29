class_name CreditDeskController
extends RefCounted
## Credit Desk logic extracted from `res://ui/m0_loop.gd` (#261).
## Pure static helpers with zero reference to `M0Loop` so no RefCounted cycles can form.

const DEBT_STEP_CR: int = 5000


static func debt_reason_key(reason: String) -> String:
	match reason:
		"IN_TRANSIT":
			return "FLEET_DEBT_IN_TRANSIT"
		"RUN_OVER":
			return "FLEET_DEBT_RUN_OVER"
		"AT_LIMIT":
			return "FLEET_DEBT_AT_LIMIT"
		"NO_DEBT":
			return "FLEET_DEBT_NO_DEBT"
		"NO_CR":
			return "FLEET_DEBT_NO_CR"
		"WOULD_BANKRUPT":
			return "FLEET_DEBT_WOULD_BANKRUPT"
		_:
			return "FLEET_DEBT_INVALID"


## Read-only Credit Desk state for the Fleet tab UI.
static func credit_desk_state(controller: RunController, step_cr: int = DEBT_STEP_CR) -> Dictionary:
	if controller == null or controller.doomsday == null:
		return {
			"docked": false,
			"total_debt": 0,
			"principal_debt": 0,
			"accrued_burn": 0,
			"accrued_interest": 0,
			"max_principal": 0,
			"headroom": 0,
			"borrow_step": step_cr,
			"borrow_amount": 0,
			"service_amount": 0,
			"can_borrow": false,
			"can_service": false,
		}
	var dd: DoomsdayClock = controller.doomsday
	var docked: bool = not controller.is_in_transit() and controller.docked_at != ""
	var active_run: bool = not controller.is_run_over() and not controller.pending_bankruptcy
	var total_debt: int = dd.get_total_debt()
	var already_insolvent: bool = bool(controller.assess()["insolvent"])
	var max_principal: int = controller.borrow_limit_cr()
	var headroom: int = controller.borrow_headroom_cr()
	var borrow_amt: int = mini(step_cr, headroom) if (docked and active_run and not already_insolvent) else 0
	var can_borrow: bool = borrow_amt > 0
	if can_borrow:
		var snap_b: Dictionary = controller.snapshot()
		snap_b["cr"] = controller.cr + borrow_amt
		snap_b["doomsday"] = {
			"principal_debt": DoomsdayClock._sat_add(dd.principal_debt, borrow_amt),
			"accrued_interest": dd.accrued_interest,
			"accrued_burn": dd.accrued_burn,
		}
		if bool(Chapter11.assess(snap_b, controller.haircut_bps())["insolvent"]):
			can_borrow = false
			borrow_amt = 0
	var service_amt: int = mini(step_cr, mini(maxi(0, controller.cr), total_debt)) if (docked and active_run) else 0
	var can_service: bool = service_amt > 0
	if can_service and not already_insolvent:
		var rem: int = service_amt
		var p_int: int = mini(rem, dd.accrued_interest)
		rem -= p_int
		var p_burn: int = mini(rem, dd.accrued_burn)
		rem -= p_burn
		var p_prin: int = mini(rem, dd.principal_debt)
		var snap_s: Dictionary = controller.snapshot()
		snap_s["cr"] = controller.cr - service_amt
		snap_s["doomsday"] = {
			"principal_debt": dd.principal_debt - p_prin,
			"accrued_interest": dd.accrued_interest - p_int,
			"accrued_burn": dd.accrued_burn - p_burn,
		}
		if bool(Chapter11.assess(snap_s, controller.haircut_bps())["insolvent"]):
			can_service = false
			service_amt = 0
	return {
		"docked": docked,
		"total_debt": total_debt,
		"principal_debt": dd.principal_debt,
		"accrued_burn": dd.accrued_burn,
		"accrued_interest": dd.accrued_interest,
		"max_principal": max_principal,
		"headroom": headroom,
		"borrow_step": step_cr,
		"borrow_amount": borrow_amt,
		"service_amount": service_amt,
		"can_borrow": can_borrow,
		"can_service": can_service,
	}


## Draws liquid CR against the corporation's doomsday debt credit line while docked (#252).
## Returns {"ok": bool, "reason": String, "amount": int}.
static func borrow_credit(controller: RunController, hud: OrbitalHUD, amount: int = DEBT_STEP_CR) -> Dictionary:
	if controller == null or controller.doomsday == null or controller.is_run_over() or controller.pending_bankruptcy:
		_bump(hud)
		return {"ok": false, "reason": "RUN_OVER", "amount": 0}
	if controller.is_in_transit() or controller.docked_at == "":
		_post_refusal(hud, "IN_TRANSIT")
		return {"ok": false, "reason": "IN_TRANSIT", "amount": 0}
	if amount <= 0:
		_bump(hud)
		return {"ok": false, "reason": "INVALID_AMOUNT", "amount": 0}
	var borrow_res: Dictionary = controller.borrow_cr(amount)
	var added: int = int(borrow_res.get("amount", 0))
	if not bool(borrow_res.get("ok", false)) or added <= 0:
		var reason: String = str(borrow_res.get("reason", ""))
		if reason == "" or reason == "LTV_LIMIT":
			reason = "AT_LIMIT"
		_post_refusal(hud, reason)
		return {"ok": false, "reason": reason, "amount": 0}
	if hud != null:
		hud.post_headline_tr("HL_BORROW_CR", [Loc.group_digits(added)], "DEBT", "INFO")
		_bell(hud)
	return {"ok": true, "reason": "", "amount": added}


## Pays down corporate doomsday debt from liquid CR while docked (#252).
## Returns {"ok": bool, "reason": String, "amount": int}.
static func service_debt(controller: RunController, hud: OrbitalHUD, amount: int = DEBT_STEP_CR) -> Dictionary:
	if controller == null or controller.doomsday == null or controller.is_run_over() or controller.pending_bankruptcy:
		_bump(hud)
		return {"ok": false, "reason": "RUN_OVER", "amount": 0}
	if controller.is_in_transit() or controller.docked_at == "":
		_post_refusal(hud, "IN_TRANSIT")
		return {"ok": false, "reason": "IN_TRANSIT", "amount": 0}
	if amount <= 0:
		_bump(hud)
		return {"ok": false, "reason": "INVALID_AMOUNT", "amount": 0}
	if controller.doomsday.get_total_debt() <= 0:
		_post_refusal(hud, "NO_DEBT")
		return {"ok": false, "reason": "NO_DEBT", "amount": 0}
	if controller.cr <= 0:
		_post_refusal(hud, "NO_CR")
		return {"ok": false, "reason": "NO_CR", "amount": 0}
	var pay_res: Dictionary = controller.service_debt(amount)
	var paid: int = int(pay_res.get("amount", 0))
	if not bool(pay_res.get("ok", false)) or paid <= 0:
		var reason: String = str(pay_res.get("reason", ""))
		if reason == "" or reason == "INSUFFICIENT_CR":
			reason = "NO_CR"
		_post_refusal(hud, reason)
		return {"ok": false, "reason": reason, "amount": 0}
	if hud != null:
		hud.post_headline_tr("HL_DEBT_SERVICED", [Loc.group_digits(paid)], "DEBT", "INFO")
		_bell(hud)
	return {"ok": true, "reason": "", "amount": paid}


static func _post_refusal(hud: OrbitalHUD, reason: String) -> void:
	if hud != null:
		hud.post_headline_tr("HL_CREDIT_DESK_REFUSED", [Loc.key_arg(debt_reason_key(reason))], "DEBT", "WARNING")
	_bump(hud)


static func _bump(hud: OrbitalHUD) -> void:
	if hud != null and hud.tactile_audio != null:
		hud.tactile_audio.play_sfx(TactileAudio.NAV_BUMP)


static func _bell(hud: OrbitalHUD) -> void:
	if hud != null and hud.tactile_audio != null:
		hud.tactile_audio.play_sfx(TactileAudio.MARKET_BELL)
