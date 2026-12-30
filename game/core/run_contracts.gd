class_name RunContracts
extends RefCounted
## Delivery contract acceptance, station fulfillment & expiry extracted from
## RunController (#216, #280).
##
## Pure static helpers operating on a RunController instance so RunController
## stays a thin delegator without introducing any RefCounted reference cycles.


## Accept a station-to-station delivery contract (offer ID or Dictionary) on this controller (#216).
static func accept_contract(rc: RunController, contract_or_id) -> Dictionary:
	var over: bool = rc.is_run_over() or rc.pending_bankruptcy
	if rc.contracts == null:
		var probe := Contracts.new()
		var preview: Dictionary = probe.can_accept(contract_or_id, rc.get_current_round(), over)
		if not bool(preview.get("ok", false)):
			return preview
		rc.contracts = probe
	var res: Dictionary = rc.contracts.accept_contract(contract_or_id, rc.get_current_round(), over, rc.docked_at)
	if bool(res.get("ok", false)):
		rc.contract_accepted.emit(res["contract"])
	return res


## Fulfill active delivery contracts while docked at `station` (defaults to `docked_at`, #216).
## Respects active antitrust audit unit caps and charges trade_fee(paid) when an audit is active.
static func fulfill_at_station(rc: RunController, station: String = "", allow_partial: bool = false) -> Dictionary:
	var empty_fulfilled: Array[Dictionary] = []
	var empty_partial: Array[Dictionary] = []
	var empty_res: Dictionary = {
		"fulfilled": empty_fulfilled,
		"partial": empty_partial,
		"reward_cr": 0,
		"streak_bonus_cr": 0,
		"count": 0,
	}
	if rc.contracts == null or not rc.contracts.has_active() or rc.is_run_over() or rc.is_in_transit() or rc.docked_at == "":
		return empty_res
	var st: String = (rc.docked_at if station == "" else station).strip_edges().to_lower()
	if st == "" or st != rc.docked_at:
		return empty_res
	var cap_rem: int = rc.audit_units_remaining()
	if cap_rem == 0:
		return empty_res
	var delivered_units: int = 0
	var res: Dictionary
	if cap_rem > 0:
		var orig_active: Array[Dictionary] = rc.contracts.active
		var next_active: Array[Dictionary] = []
		var fulfilled_list: Array[Dictionary] = []
		var partial_list: Array[Dictionary] = []
		var total_reward: int = 0
		var total_streak_bonus: int = 0
		var rnd: int = rc.get_current_round()
		var rem_cap: int = cap_rem
		for c in orig_active:
			rc.contracts.active = [c]
			if rem_cap == 0:
				next_active.append(c)
				continue
			var comm: String = str(c["commodity"])
			var have: int = maxi(0, int(rc.cargo.get(comm, 0)))
			var cap_have: int = mini(have, rem_cap)
			var c_cargo: Dictionary = rc.cargo.duplicate()
			if cap_have > 0:
				c_cargo[comm] = cap_have
			else:
				c_cargo.erase(comm)
			var sub: Dictionary = rc.contracts.fulfill_at_station(st, c_cargo, rnd, allow_partial)
			var sub_have: int = maxi(0, int(c_cargo.get(comm, 0)))
			var moved: int = maxi(0, cap_have - sub_have)
			if moved > 0:
				var left: int = have - moved
				if left > 0:
					rc.cargo[comm] = left
				else:
					rc.cargo.erase(comm)
				delivered_units += moved
				rem_cap -= moved
			total_reward += int(sub.get("reward_cr", 0))
			total_streak_bonus += int(sub.get("streak_bonus_cr", 0))
			for fc in sub.get("fulfilled", []):
				fulfilled_list.append(fc)
			for pc in sub.get("partial", []):
				partial_list.append(pc)
			for left_c in rc.contracts.active:
				next_active.append(left_c)
		rc.contracts.active = next_active
		res = {
			"fulfilled": fulfilled_list,
			"partial": partial_list,
			"reward_cr": total_reward,
			"streak_bonus_cr": total_streak_bonus,
			"count": fulfilled_list.size(),
		}
	else:
		var before_cargo: Dictionary = rc.cargo.duplicate()
		res = rc.contracts.fulfill_at_station(st, rc.cargo, rc.get_current_round(), allow_partial)
		for k in before_cargo:
			var delta: int = int(before_cargo[k]) - int(rc.cargo.get(k, 0))
			if delta > 0:
				delivered_units += delta
	var paid: int = int(res.get("reward_cr", 0))
	var fee: int = rc.trade_fee(paid) if paid > 0 else 0
	var net_paid: int = maxi(0, paid - fee)
	if fee > 0:
		res["fee_cr"] = fee
		res["gross_reward_cr"] = paid
		res["reward_cr"] = net_paid
	if delivered_units > 0:
		rc.record_audit_trade(delivered_units)
	if net_paid > 0:
		rc.cr += net_paid
		rc._track_peak(rc.assess())
	for c in res["fulfilled"]:
		var gross_c: int = int(c.get("reward_paid", c.get("reward_cr", 0)))
		var net_c: int = maxi(0, gross_c - rc.trade_fee(gross_c)) if gross_c > 0 else 0
		rc.contract_fulfilled.emit(c, net_c)
	return res


## Expire overdue active contracts (`deadline_round < round_num`), charging cash first and
## recording any unpaid shortfall against corporate principal debt (#216).
static func expire_overdue_contracts(rc: RunController, round_num: int = -1) -> Dictionary:
	var empty_expired: Array[Dictionary] = []
	var empty_offers: Array[String] = []
	var empty_res: Dictionary = {
		"expired": empty_expired,
		"expired_offers": empty_offers,
		"penalty_cr": 0,
		"paid_cr": 0,
		"shortfall_cr": 0,
		"count": 0,
	}
	if rc.contracts == null or rc.is_run_over():
		return empty_res
	var rnd: int = rc.get_current_round() if round_num < 0 else round_num
	var res: Dictionary = rc.contracts.expire_overdue(rnd)
	var total_pen: int = int(res.get("penalty_cr", 0))
	var paid_cr: int = 0
	var shortfall_cr: int = 0
	if total_pen > 0:
		paid_cr = mini(total_pen, maxi(0, rc.cr))
		rc.cr -= paid_cr
		shortfall_cr = total_pen - paid_cr
		if shortfall_cr > 0 and rc.doomsday != null:
			rc.doomsday.add_principal(shortfall_cr)
	res["paid_cr"] = paid_cr
	res["shortfall_cr"] = shortfall_cr
	for c in res["expired"]:
		rc.contract_expired.emit(c, int(c.get("penalty_cr", 0)))
	return res
