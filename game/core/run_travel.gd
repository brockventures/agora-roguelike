class_name RunTravel
extends RefCounted
## Travel & transit lifecycle extracted from RunController (#261).
##
## Pure static helpers operating on a RunController instance so RunController
## stays a thin delegator without introducing any RefCounted reference cycles.


static func is_in_transit(rc: RunController) -> bool:
	return not rc.transit.is_empty()


## Whether the ship could leave for `destination` now. {ok, reason, rounds, ticks, toll,
## fuel_units, fuel_hold, fuel_buy, fuel_cr, fuel_fee, fuel_bps}: reason is one of
## RUN_OVER, IN_TRANSIT, SAME_STATION, NO_ROUTE, INSUFFICIENT_CR, INSUFFICIENT_FUEL.
## Belt routes cost Transit.calculate_toll CR, payable up front.
## Fuel (#138): the trip burns Transit.calculate_fuel_burn units (corridor cut and the
## fuel_hedge discount included). FUEL in the hold goes first (fuel_hold); the rest
## (fuel_buy) is bought at the departure station's live FUEL asks in `mkt`, priced by
## sweeping the book (fuel_cr, plus the audit fee fuel_fee). The departure is refused,
## never put into debt, when CR cannot cover toll + fuel_cr + fuel_fee or the book is
## too thin. With no `mkt` (a bare controller) no fuel is charged and the fuel_* are 0.
## `lane` (#139) names a smuggle lane (Corridors) to take instead of the ordinary lane: it
## must join the docked station and `destination` or the reason is NO_ROUTE; it skips the
## belt toll and rides the same route's rounds and fuel.
static func can_depart(rc: RunController, destination: String, mkt: StationMarket = null, lane: String = "") -> Dictionary:
	var dest: String = destination.to_lower().strip_edges()
	var out: Dictionary = {
		"ok": false, "reason": "", "rounds": 0, "ticks": 0, "toll": 0, "lane": lane,
		"fuel_units": 0, "fuel_hold": 0, "fuel_buy": 0, "fuel_cr": 0, "fuel_fee": 0,
		"fuel_bps": rc.fuel_discount_bps(),
	}
	if rc.is_run_over() or rc.pending_bankruptcy:
		out["reason"] = "RUN_OVER"
	elif is_in_transit(rc):
		out["reason"] = "IN_TRANSIT"
	elif dest == rc.docked_at:
		out["reason"] = "SAME_STATION"
	elif not (dest in Transit.STATIONS) or Transit.get_route(rc.docked_at, dest, rc.get_current_round()) == null:
		out["reason"] = "NO_ROUTE"
	elif lane != "" and Corridors.smuggle_lane(rc.docked_at, dest, lane).is_empty():
		out["reason"] = "NO_ROUTE"
	else:
		var eng_tier: int = rc.engine_upgrade_tier()
		var rounds: int = Transit.calculate_trip_rounds(rc.docked_at, dest, rc.get_current_round(), eng_tier)
		var raw_ticks: int = Transit.calculate_transit_ticks(rounds, rc.ticks_per_round)
		var eff_ticks: int = rc.upgrades.apply_transit_ticks(raw_ticks) if (rc.upgrades != null and rc.upgrades.has_any()) else raw_ticks
		var h_ticks_bps: int = rc.hull_transit_ticks_bps()
		if eff_ticks > 0 and h_ticks_bps != Parachutes.BPS:
			eff_ticks = maxi(1, eff_ticks * h_ticks_bps / Parachutes.BPS)
		out["ticks"] = eff_ticks
		out["rounds"] = maxi(1, (eff_ticks + rc.ticks_per_round - 1) / rc.ticks_per_round) if (eff_ticks > 0 and rc.ticks_per_round > 0) else rounds
		out["toll"] = Transit.calculate_toll(rc.docked_at, dest, 0.0, rc.toll_discount_bps())
		if lane != "":
			out["toll"] = int(Corridors.smuggle_lane(rc.docked_at, dest, lane).get("toll_cr", 0))
		if int(out["toll"]) > 0 and Commission.customs_waives_belt_toll(rc.profile, lane):
			out["toll"] = 0
			out["customs_waived"] = true
		if rc.cr < int(out["toll"]):
			out["reason"] = "INSUFFICIENT_CR"
		else:
			var short_of_fuel: bool = false
			if mkt != null:
				var units: int = Transit.calculate_fuel_burn(rc.docked_at, dest, rc.get_current_round(), eng_tier, false, 0.0, rc.fuel_discount_bps())
				var h_fuel_bps: int = rc.hull_fuel_bps()
				if units > 0 and h_fuel_bps != Parachutes.BPS:
					units = maxi(1, units * h_fuel_bps / Parachutes.BPS)
				var from_hold: int = mini(units, maxi(0, int(rc.cargo.get("FUEL", 0))))
				var to_buy: int = units - from_hold
				var cost: int = 0
				var supplied: bool = true
				if to_buy > 0:
					var q: Dictionary = mkt.sweep_quote(rc.docked_at, "FUEL", "BUY", to_buy, RunController.FUEL_LIMIT_PX)
					cost = int(q["cost"])
					supplied = int(q["filled"]) >= to_buy
				var fee: int = rc.trade_fee(cost) if cost > 0 else 0
				out["fuel_units"] = units
				out["fuel_hold"] = from_hold
				out["fuel_buy"] = to_buy
				out["fuel_cr"] = cost
				out["fuel_fee"] = fee
				short_of_fuel = not supplied or rc.cr < int(out["toll"]) + cost + fee
			if short_of_fuel:
				out["reason"] = "INSUFFICIENT_FUEL"
			else:
				out["ok"] = true
	return out


## Leaves the docked station for `destination`. Returns can_depart()'s dictionary
## (plus origin / destination when it worked); on failure nothing changes. With `mkt`
## the fuel is paid first from the hold, then by an immediate-or-cancel buy on the
## station's FUEL book, so the purchase dents the book like any other fill.
static func depart(rc: RunController, destination: String, mkt: StationMarket = null, lane: String = "", insure_cargo: bool = false) -> Dictionary:
	var check: Dictionary = can_depart(rc, destination, mkt, lane)
	if not bool(check["ok"]):
		return check
	var ins_premium: int = 0
	var ins_waived: bool = false
	var bind_insurance: bool = false
	if insure_cargo:
		var iq: Dictionary = rc.cargo_insurance_quote()
		if int(iq["value_cr"]) > 0:
			bind_insurance = true
			ins_premium = int(iq["premium_cr"])
			ins_waived = bool(iq["waived"])
			var base_spend: int = int(check["toll"]) + int(check["fuel_cr"]) + int(check["fuel_fee"])
			if rc.cr < base_spend + ins_premium:
				check["ok"] = false
				check["reason"] = "INSUFFICIENT_INSURANCE"
				check["insurance_premium"] = ins_premium
				check["required_cr"] = base_spend + ins_premium
				return check
			if ins_premium > 0:
				var snap: Dictionary = rc.snapshot()
				snap["cr"] = rc.cr - base_spend - ins_premium
				var fuel_hold: int = int(check.get("fuel_hold", 0))
				if fuel_hold > 0 and snap["cargo"] is Dictionary:
					var rem_fuel: int = int(snap["cargo"].get("FUEL", 0)) - fuel_hold
					if rem_fuel > 0:
						snap["cargo"]["FUEL"] = rem_fuel
					else:
						snap["cargo"].erase("FUEL")
				if bool(Chapter11.assess(snap, rc.haircut_bps())["insolvent"]):
					check["ok"] = false
					check["reason"] = "WOULD_BANKRUPT"
					check["insurance_premium"] = ins_premium
					check["required_cr"] = base_spend + ins_premium
					return check
	var dest: String = destination.to_lower().strip_edges()
	var now: int = rc.sim_clock.total_ticks
	var fuel_paid: int = 0
	if int(check["fuel_units"]) > 0:
		rc.cargo["FUEL"] = int(rc.cargo.get("FUEL", 0)) - int(check["fuel_hold"])
		if int(rc.cargo["FUEL"]) <= 0:
			rc.cargo.erase("FUEL")
		if int(check["fuel_buy"]) > 0:
			var fill: Dictionary = mkt.execute(rc.docked_at, "FUEL", "BUY", int(check["fuel_buy"]), RunController.FUEL_LIMIT_PX)
			fuel_paid = int(fill["cost"])
			check["fuel_cr"] = fuel_paid
			check["fuel_fee"] = rc.trade_fee(fuel_paid)
			rc.cr -= fuel_paid + int(check["fuel_fee"])
	rc.cr -= int(check["toll"])
	if bind_insurance:
		rc.cr -= ins_premium
		check["insured"] = true
		check["insurance_premium"] = ins_premium
		check["insurance_waived"] = ins_waived
	rc.transit = {
		"origin": rc.docked_at,
		"destination": dest,
		"depart_tick": now,
		"arrive_tick": now + int(check["ticks"]),
		"rounds": int(check["rounds"]),
		"toll": int(check["toll"]),
		"fuel_burned": int(check["fuel_units"]),
		"fuel_hold": int(check["fuel_hold"]),
		"fuel_bought": int(check["fuel_buy"]),
		"fuel_cr": int(check["fuel_cr"]) + int(check["fuel_fee"]),
	}
	if lane != "":
		rc.transit["lane"] = lane  # saved only for a smuggle lane, so an ordinary voyage saves as before
	if bind_insurance:
		rc.transit["insured"] = true
		rc.transit["insurance_premium"] = ins_premium
	rc.docked_at = ""
	if rc.world != null:
		rc.world.cancel_auctions()  # queued call-auction orders do not follow the ship
	check["origin"] = str(rc.transit["origin"])
	check["destination"] = dest
	var emitted: Dictionary = transit_info(rc)
	if bind_insurance:
		emitted["insurance_waived"] = ins_waived
	rc.transit_departed.emit(emitted)
	return check


## Copy of the voyage plus live progress (0..1) and rounds left (rounded up), {} when docked.
static func transit_info(rc: RunController) -> Dictionary:
	if rc.transit.is_empty():
		return {}
	var info: Dictionary = rc.transit.duplicate()
	var span: int = maxi(1, int(rc.transit["arrive_tick"]) - int(rc.transit["depart_tick"]))
	var done: int = clampi(rc.sim_clock.total_ticks - int(rc.transit["depart_tick"]), 0, span)
	info["progress"] = float(done) / float(span)
	var left: int = maxi(0, int(rc.transit["arrive_tick"]) - rc.sim_clock.total_ticks)
	info["ticks_left"] = left
	info["eta_rounds"] = (left + rc.ticks_per_round - 1) / rc.ticks_per_round
	info["is_belt"] = Transit.route_key(str(rc.transit["origin"]), str(rc.transit["destination"])) in Transit.BELT_ROUTES
	return info


static func arrive(rc: RunController) -> void:
	var info: Dictionary = transit_info(rc)
	var origin_st: String = str(rc.transit["origin"])
	var elapsed_ticks: int = maxi(0, int(rc.transit.get("arrive_tick", 0)) - int(rc.transit.get("depart_tick", 0)))
	var trip_rounds: float = float(elapsed_ticks) / float(maxi(1, rc.ticks_per_round))
	rc.docked_at = str(rc.transit["destination"])
	# Docking toll (Epic 3 task 3): an anchoring baron charges outsiders on
	# arrival, capped at the CR held, to SYSTEM. No world, no toll.
	var toll_due: int = 0
	var toll_paid: int = 0
	if rc.world != null:
		toll_due = rc.world.docking_toll_due(StationMarket.PLAYER_ID, rc.docked_at)
		var disc: int = rc.toll_discount_bps()
		if disc > 0:
			toll_due = toll_due * (10000 - disc) / 10000
		if toll_due > 0 and rc.customs_waiver_available():
			rc.customs_waiver_used = true
			toll_due = 0
			info["customs_waived"] = true
		toll_paid = mini(toll_due, maxi(0, rc.cr))
		rc.cr -= toll_paid
	# Perishable FOOD decay on belt routes, scaled by Bulkheads tier (loss_size_bps).
	# Solvent corps are clamped by lethal_headroom() so spoilage alone never forces Ch.11;
	# already-insolvent corps (including Deferred Audit grace ticks) take full spoilage.
	var food_qty: int = maxi(0, int(rc.cargo.get("FOOD", 0)))
	if food_qty > 0 and trip_rounds > 0.0:
		var raw_decay: int = Transit.calculate_arrival_decay_elapsed("FOOD", food_qty, trip_rounds, origin_st, rc.docked_at)
		var want_decay: int = rc.upgrades.apply_hazard_loss(raw_decay) if (rc.upgrades != null and rc.upgrades.has_any()) else raw_decay
		if want_decay > 0:
			var already_insolvent: bool = bool(rc.assess()["insolvent"])
			var lost: int = 0
			if already_insolvent:
				lost = mini(want_decay, food_qty)
			else:
				var headroom: int = rc.world.lethal_headroom(rc) if rc.world != null else maxi(0, int(rc.assess()["liquidation_value"]) - int(rc.assess()["total_debt"]))
				var haircut: int = rc.haircut_bps()
				var budget: int = headroom
				while lost < mini(want_decay, food_qty):
					var line_now: int = Piracy.cargo_value("FOOD", food_qty - lost) * haircut / 10000
					var line_next: int = Piracy.cargo_value("FOOD", food_qty - lost - 1) * haircut / 10000
					var cost: int = line_now - line_next
					if cost > budget:
						break
					budget -= cost
					lost += 1
			if lost > 0:
				var left: int = food_qty - lost
				if left > 0:
					rc.cargo["FOOD"] = left
				else:
					rc.cargo.erase("FOOD")
				info["decayed_food"] = lost
			if not already_insolvent and lost < want_decay:
				info["decay_clamped"] = true
	# Record origin visit for contract provenance checks.
	if rc.contracts != null and rc.contracts.has_active():
		rc.contracts.mark_origin_visited(rc.docked_at)
	info["docking_toll_due"] = toll_due
	info["docking_toll"] = toll_paid
	info["toll_baron"] = rc.world.baron_at(rc.docked_at) if rc.world != null else ""
	rc.transit = {}
	info["ticks_left"] = 0
	info["eta_rounds"] = 0
	info["progress"] = 1.0
	rc.transit_arrived.emit(info)


## Loaded voyage, or {} when it is not a believable one (unknown stations, no
## route, a span longer than the slowest hull + worst storm/piracy delays, or a
## corrupt tick pair).
static func sanitise_transit(raw, p_ticks_per_round: int) -> Dictionary:
	if not (raw is Dictionary):
		return {}
	var o: String = str(raw.get("origin", "")).to_lower()
	var d: String = str(raw.get("destination", "")).to_lower()
	if not (o in Transit.STATIONS) or not (d in Transit.STATIONS) or o == d or not Transit.ROUTES.has(Transit.route_key(o, d)):
		return {}
	if not CoreUtils.is_int(raw.get("depart_tick")) or not CoreUtils.is_int(raw.get("arrive_tick")):
		return {}
	var t0: int = int(raw["depart_tick"])
	var t1: int = int(raw["arrive_tick"])
	var max_delay: int = Hazards.DELAY_ROUNDS[1] + Piracy.FIGHT_DELAY[1]
	# Longest route scaled by slowest hull transit multiplier ceiling (1.5x, covering FREIGHTER 1.25x & SCRAP_BARGE 1.20x),
	# plus worst storm delay and worst piracy fight delay (#271, #284).
	var max_span: int = (ceili(3.0 * 1.5) + max_delay) * p_ticks_per_round
	if t0 < 0 or t1 <= t0 or t1 - t0 > max_span:
		return {}
	var out: Dictionary = {
		"origin": o, "destination": d, "depart_tick": t0, "arrive_tick": t1,
		"rounds": maxi(1, int(raw.get("rounds", 1))), "toll": maxi(0, int(raw.get("toll", 0))),
		"fuel_burned": maxi(0, int(raw.get("fuel_burned", 0))), "fuel_hold": maxi(0, int(raw.get("fuel_hold", 0))),
		"fuel_bought": maxi(0, int(raw.get("fuel_bought", 0))), "fuel_cr": maxi(0, int(raw.get("fuel_cr", 0))),
	}
	# Non-default keys only (#139, #284): a smuggle lane the route really has, storm/piracy delay, escort.
	var lane: String = str(raw.get("lane", ""))
	if lane != "" and not Corridors.smuggle_lane(o, d, lane).is_empty():
		out["lane"] = lane
	var delay: int = clampi(int(raw.get("delay_rounds", 0)), 0, max_delay)
	if delay > 0:
		out["delay_rounds"] = delay
	if bool(raw.get("escort", false)):
		out["escort"] = true
	if bool(raw.get("insured", false)):
		out["insured"] = true
		out["insurance_premium"] = maxi(0, int(raw.get("insurance_premium", 0)))
		var ip: int = maxi(0, int(raw.get("insurance_payout", 0)))
		if ip > 0:
			out["insurance_payout"] = ip
	return out


static func _arrive(rc: RunController) -> void:
	arrive(rc)


static func _sanitise_transit(raw, p_ticks_per_round: int) -> Dictionary:
	return sanitise_transit(raw, p_ticks_per_round)
