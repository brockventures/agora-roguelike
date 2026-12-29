class_name RunSovereign
extends RefCounted
## Secret Final Boss (Sol Government Nationalization & Sovereign Buyout) logic
## extracted from RunController (#33, #280).
##
## Pure static helpers operating on a RunController instance so RunController
## stays a thin delegator without introducing any RefCounted reference cycles.


static func trigger_decree(rc: RunController) -> void:
	if rc.sovereign != null:
		return
	rc.sovereign = SovereignTakeover.load_default()
	rc.sovereign.start(rc.sim_clock.total_ticks)
	rc.sovereign_decree_issued.emit(rc.sovereign.to_dict())


static func on_nationalized(rc: RunController) -> void:
	if rc.is_run_over():
		return
	rc.sim_clock.pause()
	rc.end_run("nationalized")
	rc.sovereign_nationalized.emit()


static func is_nationalized(rc: RunController) -> bool:
	return rc.end_reason == "nationalized" and rc._banked_corp == rc.corp_number


static func is_sovereign_buyout(rc: RunController) -> bool:
	return rc.end_reason == "sovereign_buyout" and rc._banked_corp == rc.corp_number


static func has_sovereign_perk(rc: RunController, unlock_ids: Array[String], policy_ids: Array[String]) -> bool:
	if rc.profile != null:
		for uid in unlock_ids:
			if rc.profile.has_unlock(uid) or rc.profile.has_patent(uid):
				return true
	if rc.policies != null:
		for pid in policy_ids:
			if rc.policies.picks.has(pid):
				return true
	return false


static func has_regulatory_perk(rc: RunController) -> bool:
	return has_sovereign_perk(rc, ["corrupt_regulator"], ["risk_transfer", "cost_containment"])


static func has_debt_leverage(rc: RunController) -> bool:
	return has_sovereign_perk(rc, ["corrupt_regulator", "hostile_buyout_line"], ["lbo_framework", "covenant_relief"])


static func has_buyout_perk(rc: RunController) -> bool:
	return has_sovereign_perk(rc, ["hostile_buyout_line", "corrupt_regulator"], ["lbo_framework", "rollup_mandate"])


static func resolve_bribe(rc: RunController) -> bool:
	if rc.sovereign == null or not rc.sovereign.can_bribe(rc.cr, has_regulatory_perk(rc)):
		return false
	var cost: int = rc.sovereign.get_bribe_cost(has_regulatory_perk(rc))
	if rc._would_bankrupt(rc.cr - cost):
		return false
	rc.cr -= cost
	var award: int = rc.sovereign.resolve(SovereignTakeover.STATUS_BRIBED)
	rc.sovereign_severance_award = award
	rc.sovereign_resolved.emit(SovereignTakeover.STATUS_BRIBED, award)
	return true


## Total corporate debt (principal + accrued burn + accrued interest) evaluated for Debt Choke (#252).
static func debt_choke_debt(rc: RunController) -> int:
	return rc.doomsday.get_total_debt() if rc.doomsday != null else 0


## True when sovereign Debt Choke is eligible on total corporate debt and will not cause Chapter 11.
static func can_debt_choke(rc: RunController) -> bool:
	if rc.is_run_over() or rc.pending_bankruptcy or rc.sovereign == null:
		return false
	var total_debt: int = debt_choke_debt(rc)
	if not rc.sovereign.can_debt_choke(rc.cr, total_debt, has_debt_leverage(rc)):
		return false
	var cost: int = rc.sovereign.get_debt_choke_cost(has_debt_leverage(rc))
	var extra: Dictionary = {}
	if rc.doomsday != null:
		var relief_plan: Dictionary = rc.sovereign.compute_debt_relief(rc.doomsday.principal_debt, rc.doomsday.accrued_burn, rc.doomsday.accrued_interest)
		if int(relief_plan.get("total_relief", 0)) > 0:
			extra["doomsday"] = {
				"principal_debt": int(relief_plan["remaining_principal"]),
				"accrued_interest": int(relief_plan["remaining_interest"]),
				"accrued_burn": int(relief_plan["remaining_burn"]),
			}
	return not rc._would_bankrupt(rc.cr - cost, extra)


static func resolve_debt_choke(rc: RunController) -> bool:
	if rc.is_run_over() or rc.pending_bankruptcy or rc.sovereign == null:
		return false
	var total_debt: int = debt_choke_debt(rc)
	if not rc.sovereign.can_debt_choke(rc.cr, total_debt, has_debt_leverage(rc)):
		return false
	var cost: int = rc.sovereign.get_debt_choke_cost(has_debt_leverage(rc))
	var relief_plan: Dictionary = {}
	var extra: Dictionary = {}
	if rc.doomsday != null:
		relief_plan = rc.sovereign.compute_debt_relief(rc.doomsday.principal_debt, rc.doomsday.accrued_burn, rc.doomsday.accrued_interest)
		if int(relief_plan.get("total_relief", 0)) > 0:
			extra["doomsday"] = {
				"principal_debt": int(relief_plan["remaining_principal"]),
				"accrued_interest": int(relief_plan["remaining_interest"]),
				"accrued_burn": int(relief_plan["remaining_burn"]),
			}
	if rc._would_bankrupt(rc.cr - cost, extra):
		return false
	rc.cr -= cost
	if rc.doomsday != null and int(relief_plan.get("total_relief", 0)) > 0:
		rc.doomsday.principal_debt = int(relief_plan["remaining_principal"])
		rc.doomsday.accrued_burn = int(relief_plan["remaining_burn"])
		rc.doomsday.accrued_interest = int(relief_plan["remaining_interest"])
		rc.doomsday._compounding_base = mini(rc.doomsday._compounding_base, DoomsdayClock._sat_add(rc.doomsday.principal_debt, rc.doomsday.accrued_interest))
	var award: int = rc.sovereign.resolve(SovereignTakeover.STATUS_DEBT_CHOKED)
	rc.sovereign_severance_award = award
	rc.sovereign_resolved.emit(SovereignTakeover.STATUS_DEBT_CHOKED, award)
	return true


static func resolve_privatize(rc: RunController) -> bool:
	if rc.is_run_over() or rc.pending_bankruptcy or rc.sovereign == null or not rc.sovereign.can_privatize(rc.cr, has_buyout_perk(rc)):
		return false
	var cost: int = rc.sovereign.get_privatize_cost(has_buyout_perk(rc))
	if rc._would_bankrupt(rc.cr - cost):
		return false
	rc.cr -= cost
	var award: int = rc.sovereign.resolve(SovereignTakeover.STATUS_PRIVATIZED)
	rc.sovereign_severance_award = award
	rc.sovereign_resolved.emit(SovereignTakeover.STATUS_PRIVATIZED, award)
	return true


static func finish_buyout(rc: RunController) -> int:
	if rc.sovereign == null or rc.sovereign.status != SovereignTakeover.STATUS_PRIVATIZED or rc.is_run_over():
		return 0
	rc.sim_clock.pause()
	return rc.end_run("sovereign_buyout")
