class_name SovereignTakeover
extends RefCounted
## Secret Final Boss: Sol Government Nationalization & Sovereign Buyout (#33, Part of #8 Epic 2 & #32).
##
## Mechanics:
## 1. Sovereign Takeover Clock: Once the player achieves monopoly over Sector Barons and initiates
##    the Sol Rescue Project, the dying Sol System Government launches an emergency nationalization
##    decree with an asset seizure countdown timer.
## 2. Expropriation Threat: If the countdown reaches zero without counter-measures, the government
##    seizes corporate assets and the run ends in "nationalized".
## 3. Tri-Fold Counter-Strategies / Win Conditions:
##    - Cabinet Buyout (Liquid Liquidity): Bribe the corrupt cabinet ministers (base 45,000 CR,
##      discounted with corrupt_regulator or regulatory policies).
##    - Debt Choke (Sovereign Debt Leverage): Deploy corporate debt leverage against the Sol Treasury
##      (requires debt >= 35,000 CR, or >= 20,000 CR with debt-leverage perks/policies, plus 25,000 CR
##      restructuring capital) to force sovereign default and debt relief.
##    - Sovereign Privatization (State Buyout): Outright hostile buyout and privatization of the Sol
##      System Government into a corporate subsidiary (75,000 CR, discounted with buyout perks).

const VERSION: int = 1
const DEFAULT_PATH: String = "res://data/sovereign.json"

const STATUS_INACTIVE: String = "inactive"
const STATUS_ACTIVE: String = "active"
const STATUS_BRIBED: String = "bribed"
const STATUS_DEBT_CHOKED: String = "debt_choked"
const STATUS_PRIVATIZED: String = "privatized"
const STATUS_EXPIRED: String = "expired"

var decree_title: String = "Emergency Sovereign Expropriation Decree"
var status: String = STATUS_INACTIVE
var total_ticks: int = 13500
var ticks_remaining: int = 13500
var start_tick: int = 0
var timer_rounds: int = 15
var ticks_per_round: int = 900

var bribe_cost_cr: int = 45000
var bribe_discount_bps: int = 2500
var debt_choke_required_debt: int = 35000
var debt_choke_leverage_debt: int = 20000
var debt_choke_cost_cr: int = 25000
var debt_choke_discount_bps: int = 2500
var privatize_cost_cr: int = 75000
var privatize_discount_bps: int = 3333

var severance_bonus: Dictionary = {
	STATUS_BRIBED: 300,
	STATUS_DEBT_CHOKED: 500,
	STATUS_PRIVATIZED: 800,
}

var resolution_method: String = ""
var resolution_award: int = 0


static func load_default(path: String = DEFAULT_PATH) -> SovereignTakeover:
	var st := SovereignTakeover.new()
	if not FileAccess.file_exists(path):
		return st
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return st
	var json_str := file.get_as_text()
	var test_json_conv := JSON.new()
	var parse_err := test_json_conv.parse(json_str)
	if parse_err != OK or not (test_json_conv.data is Dictionary):
		return st
	var data: Dictionary = test_json_conv.data
	st.decree_title = str(data.get("decree_title", st.decree_title))
	st.timer_rounds = int(data.get("timer_rounds", 15))
	st.ticks_per_round = int(data.get("ticks_per_round", 900))
	st.total_ticks = st.timer_rounds * st.ticks_per_round
	st.ticks_remaining = st.total_ticks
	st.bribe_cost_cr = int(data.get("bribe_cost_cr", 45000))
	st.bribe_discount_bps = int(data.get("bribe_discount_bps", 2500))
	st.debt_choke_required_debt = int(data.get("debt_choke_required_debt", 35000))
	st.debt_choke_leverage_debt = int(data.get("debt_choke_leverage_debt", 20000))
	st.debt_choke_cost_cr = int(data.get("debt_choke_cost_cr", 25000))
	st.debt_choke_discount_bps = int(data.get("debt_choke_discount_bps", 2500))
	st.privatize_cost_cr = int(data.get("privatize_cost_cr", 75000))
	st.privatize_discount_bps = int(data.get("privatize_discount_bps", 3333))
	var sev = data.get("severance_bonus")
	if sev is Dictionary:
		for k in sev:
			st.severance_bonus[str(k)] = int(sev[k])
	return st


func start(current_tick: int) -> void:
	status = STATUS_ACTIVE
	start_tick = current_tick
	ticks_remaining = total_ticks
	resolution_method = ""
	resolution_award = 0


func step_tick() -> bool:
	if status != STATUS_ACTIVE:
		return false
	if ticks_remaining > 0:
		ticks_remaining -= 1
		if ticks_remaining == 0:
			status = STATUS_EXPIRED
			return true
	return false


func is_active() -> bool:
	return status == STATUS_ACTIVE


func is_resolved() -> bool:
	return status in [STATUS_BRIBED, STATUS_DEBT_CHOKED, STATUS_PRIVATIZED]


func is_expired() -> bool:
	return status == STATUS_EXPIRED


func rounds_remaining(tpr: int = 900) -> int:
	var denom: int = maxi(1, tpr if tpr > 0 else ticks_per_round)
	return ceili(float(ticks_remaining) / float(denom))


func get_bribe_cost(has_regulatory_perk: bool) -> int:
	if has_regulatory_perk:
		return bribe_cost_cr * (10000 - bribe_discount_bps) / 10000
	return bribe_cost_cr


func can_bribe(cr: int, has_regulatory_perk: bool) -> bool:
	return is_active() and cr >= get_bribe_cost(has_regulatory_perk)


func get_debt_choke_required_debt(has_debt_leverage: bool) -> int:
	return debt_choke_leverage_debt if has_debt_leverage else debt_choke_required_debt


func get_debt_choke_cost(has_debt_leverage: bool) -> int:
	if has_debt_leverage:
		return debt_choke_cost_cr * (10000 - debt_choke_discount_bps) / 10000
	return debt_choke_cost_cr


## Evaluates sovereign debt-choke eligibility against total corporate debt
## (principal + accrued burn + accrued interest, or a pre-summed total passed in `debt_cr`).
func can_debt_choke(cr: int, debt_cr: int, has_debt_leverage: bool, accrued_burn: int = 0, accrued_interest: int = 0) -> bool:
	if not is_active():
		return false
	var total_debt: int = maxi(0, debt_cr) + maxi(0, accrued_burn) + maxi(0, accrued_interest)
	var req_debt: int = get_debt_choke_required_debt(has_debt_leverage)
	var req_cr: int = get_debt_choke_cost(has_debt_leverage)
	return total_debt >= req_debt and cr >= req_cr


## Convenience overload that reads total debt directly from a DoomsdayClock.
func can_debt_choke_clock(cr: int, doomsday: DoomsdayClock, has_debt_leverage: bool) -> bool:
	var total_debt: int = doomsday.get_total_debt() if doomsday != null else 0
	return can_debt_choke(cr, total_debt, has_debt_leverage)


## Distributes sovereign debt-choke relief (up to `debt_choke_required_debt`) proportionally
## across principal, accrued burn, and accrued interest using exact integer arithmetic so
## burn-heavy or mixed balance sheets are never softlocked behind a principal-only split.
func compute_debt_relief(principal_debt: int, accrued_burn: int = 0, accrued_interest: int = 0) -> Dictionary:
	var p: int = maxi(0, principal_debt)
	var b: int = maxi(0, accrued_burn)
	var i: int = maxi(0, accrued_interest)
	var total: int = DoomsdayClock._sat_add(DoomsdayClock._sat_add(p, b), i)
	var relief: int = mini(total, maxi(0, debt_choke_required_debt))
	if total <= 0 or relief <= 0:
		return {
			"total_relief": 0,
			"principal_relief": 0,
			"burn_relief": 0,
			"interest_relief": 0,
			"remaining_principal": p,
			"remaining_burn": b,
			"remaining_interest": i,
			"remaining_total": total,
		}
	if relief >= total:
		return {
			"total_relief": total,
			"principal_relief": p,
			"burn_relief": b,
			"interest_relief": i,
			"remaining_principal": 0,
			"remaining_burn": 0,
			"remaining_interest": 0,
			"remaining_total": 0,
		}
	var i_rel: int = _proportional_share(i, relief, total)
	var b_rel: int = _proportional_share(b, relief, total)
	var p_rel: int = _proportional_share(p, relief, total)
	var rem: int = relief - (i_rel + b_rel + p_rel)
	# Distribute any 1-2 CR truncation remainder in debt-service priority order:
	# accrued_interest -> accrued_burn -> principal_debt.
	if rem > 0 and i > i_rel:
		var add_i: int = mini(rem, i - i_rel)
		i_rel += add_i
		rem -= add_i
	if rem > 0 and b > b_rel:
		var add_b: int = mini(rem, b - b_rel)
		b_rel += add_b
		rem -= add_b
	if rem > 0 and p > p_rel:
		var add_p: int = mini(rem, p - p_rel)
		p_rel += add_p
		rem -= add_p
	var rem_p: int = p - p_rel
	var rem_b: int = b - b_rel
	var rem_i: int = i - i_rel
	return {
		"total_relief": p_rel + b_rel + i_rel,
		"principal_relief": p_rel,
		"burn_relief": b_rel,
		"interest_relief": i_rel,
		"remaining_principal": rem_p,
		"remaining_burn": rem_b,
		"remaining_interest": rem_i,
		"remaining_total": rem_p + rem_b + rem_i,
	}


static func _proportional_share(part: int, relief: int, total: int) -> int:
	if part <= 0 or relief <= 0 or total <= 0:
		return 0
	var q: int = part / total
	var r: int = part % total
	var scale_limit: int = 9223372036854775807 / maxi(1, relief)
	if r <= scale_limit:
		return mini(part, q * relief + (r * relief) / total)
	return mini(part, int(float(part) * (float(relief) / float(total))))


func get_privatize_cost(has_buyout_perk: bool) -> int:
	if has_buyout_perk:
		return privatize_cost_cr * (10000 - privatize_discount_bps) / 10000
	return privatize_cost_cr


func can_privatize(cr: int, has_buyout_perk: bool) -> bool:
	return is_active() and cr >= get_privatize_cost(has_buyout_perk)


func resolve(method: String) -> int:
	if not (method in [STATUS_BRIBED, STATUS_DEBT_CHOKED, STATUS_PRIVATIZED]):
		return 0
	status = method
	resolution_method = method
	resolution_award = int(severance_bonus.get(method, 0))
	return resolution_award


func to_dict() -> Dictionary:
	return {
		"status": status,
		"decree_title": decree_title,
		"total_ticks": total_ticks,
		"ticks_remaining": ticks_remaining,
		"start_tick": start_tick,
		"timer_rounds": timer_rounds,
		"ticks_per_round": ticks_per_round,
		"bribe_cost_cr": bribe_cost_cr,
		"bribe_discount_bps": bribe_discount_bps,
		"debt_choke_required_debt": debt_choke_required_debt,
		"debt_choke_leverage_debt": debt_choke_leverage_debt,
		"debt_choke_cost_cr": debt_choke_cost_cr,
		"debt_choke_discount_bps": debt_choke_discount_bps,
		"privatize_cost_cr": privatize_cost_cr,
		"privatize_discount_bps": privatize_discount_bps,
		"severance_bonus": severance_bonus.duplicate(),
		"resolution_method": resolution_method,
		"resolution_award": resolution_award,
	}


static func from_dict(d: Dictionary) -> SovereignTakeover:
	var st := SovereignTakeover.new()
	st.status = str(d.get("status", STATUS_INACTIVE))
	st.decree_title = str(d.get("decree_title", st.decree_title))
	st.total_ticks = int(d.get("total_ticks", 13500))
	st.ticks_remaining = int(d.get("ticks_remaining", st.total_ticks))
	st.start_tick = int(d.get("start_tick", 0))
	st.timer_rounds = int(d.get("timer_rounds", 15))
	st.ticks_per_round = int(d.get("ticks_per_round", 900))
	st.bribe_cost_cr = int(d.get("bribe_cost_cr", 45000))
	st.bribe_discount_bps = int(d.get("bribe_discount_bps", 2500))
	st.debt_choke_required_debt = int(d.get("debt_choke_required_debt", 35000))
	st.debt_choke_leverage_debt = int(d.get("debt_choke_leverage_debt", 20000))
	st.debt_choke_cost_cr = int(d.get("debt_choke_cost_cr", 25000))
	st.debt_choke_discount_bps = int(d.get("debt_choke_discount_bps", 2500))
	st.privatize_cost_cr = int(d.get("privatize_cost_cr", 75000))
	st.privatize_discount_bps = int(d.get("privatize_discount_bps", 3333))
	var sb = d.get("severance_bonus")
	if sb is Dictionary:
		for k in sb:
			st.severance_bonus[str(k)] = int(sb[k])
	st.resolution_method = str(d.get("resolution_method", ""))
	st.resolution_award = int(d.get("resolution_award", 0))
	return st
