class_name VoyageController
extends RefCounted
## Docking, departure, pre-departure escort/insurance, storm overburn, wingman
## hulls, Ceres fenced-loot claims, and transit departure/arrival handlers
## extracted from M0Loop (#111, #266, #280).
##
## Holds transient voyage UI state and no strong reference back to M0Loop.

## Pre-departure escort & insurance state (UI state, never saved).
var escort_enabled: bool = false
var insurance_enabled: bool = false
var last_escort_fee: int = 0
var pending_depart_escort: bool = false
var pending_depart_escort_fee: int = 0
## Wingman model catalog cursor and rival privateer bounty target cursor (UI state, never saved).
var wingman_model_cursor: int = 0
var bounty_cursor: int = 0
var last_bounty_reason: String = ""
## Why the last A-to-depart press did nothing ("" when it worked); see depart_message().
var last_depart_reason: String = ""
## The last depart() result, for the fuel figures in a refusal message.
var last_depart_check: Dictionary = {}


func reset_for_new_run() -> void:
	last_depart_reason = ""
	last_depart_check = {}
	escort_enabled = false
	insurance_enabled = false
	last_escort_fee = 0
	pending_depart_escort = false
	pending_depart_escort_fee = 0
	wingman_model_cursor = 0
	bounty_cursor = 0
	last_bounty_reason = ""


func reset_for_bankruptcy() -> void:
	last_depart_reason = ""
	last_depart_check = {}
	escort_enabled = false
	insurance_enabled = false
	last_escort_fee = 0
	pending_depart_escort = false
	pending_depart_escort_fee = 0
	wingman_model_cursor = 0
	bounty_cursor = 0
	last_bounty_reason = ""


## Docks the player at `station` and points the HUD at it. This is the run's
## starting dock only: binding or rebinding never calls it, so a loaded save
## (docked elsewhere, or in transit) keeps its place.
func dock_at(loop: M0Loop, station: String) -> void:
	var s: String = station.to_lower()
	if loop.controller != null and Transit.STATIONS.has(s):
		loop.controller.docked_at = s
		loop.controller.transit = {}
	if loop.market != null:
		loop.market.unlock_station(s)
	loop.map_action_cursor = 0
	if loop.hud != null and Transit.STATIONS.has(s):
		loop.hud.set_station(s)
		if loop.hud.gamepad_focus != null:
			loop.hud.gamepad_focus.set_zone(GamepadFocus.Zone.ORDER_BOOK if loop.tab == M0Loop.Tab.MARKET else GamepadFocus.Zone.TACTICAL_MAP)


## Points the HUD at where a loaded run actually is: the dock, or the voyage's
## destination while in transit. Does not move the ship.
func sync_hud_to_ship(loop: M0Loop) -> void:
	if loop.controller == null or loop.hud == null:
		return
	var s: String = loop.controller.docked_at
	if loop.controller.is_in_transit():
		s = str(loop.controller.transit["destination"])
	if Transit.STATIONS.has(s):
		loop.hud.set_station(s)


## A on the Map tab: leave the docked station for the station LT/RT selected.
## Returns true when the ship left. Otherwise last_depart_reason says why.
func depart_to_selected(loop: M0Loop) -> bool:
	var controller: RunController = loop.controller
	var hud: OrbitalHUD = loop.hud
	if controller == null or hud == null:
		return false
	pending_depart_escort = false
	pending_depart_escort_fee = 0
	var ins_reserve: int = 0
	if insurance_enabled:
		var iq: Dictionary = controller.cargo_insurance_quote()
		if int(iq.get("value_cr", 0)) > 0 and not bool(iq.get("waived", false)):
			ins_reserve = int(iq.get("premium_cr", 0))
	if escort_enabled and not controller.is_in_transit():
		var eq: Dictionary = escort_quote(loop, hud.active_station)
		var fee: int = int(eq.get("fee", 0))
		var plan: Dictionary = controller.can_depart(hud.active_station, loop.market, hud.active_lane)
		var reserve: int = int(plan.get("toll", 0)) + int(plan.get("fuel_cr", 0)) + int(plan.get("fuel_fee", 0)) + ins_reserve
		var head: int = maxi(0, controller.cr)
		if controller.world != null:
			var fuel_hold: int = int(plan.get("fuel_hold", 0))
			if fuel_hold > 0:
				var snap: Dictionary = controller.snapshot()
				var snap_cargo = snap.get("cargo", {})
				if snap_cargo is Dictionary:
					var rem_fuel: int = int(snap_cargo.get("FUEL", 0)) - fuel_hold
					if rem_fuel > 0:
						snap_cargo["FUEL"] = rem_fuel
					else:
						snap_cargo.erase("FUEL")
				var post_burn: Dictionary = Chapter11.assess(snap, controller.haircut_bps())
				head = maxi(0, int(post_burn["liquidation_value"]) - int(post_burn["total_debt"]))
			else:
				head = controller.world.lethal_headroom(controller)
		if bool(eq.get("eligible", false)):
			if bool(eq.get("affordable", false)) and fee > 0 and controller.cr >= reserve + fee and head >= reserve + fee:
				pending_depart_escort = true
				pending_depart_escort_fee = fee
			else:
				escort_enabled = false
				last_depart_reason = "INSUFFICIENT_CR"
				last_depart_check = {"ok": false, "reason": "INSUFFICIENT_CR", "escort_fee": fee, "insurance_premium": ins_reserve, "toll": int(plan.get("toll", 0)), "required_cr": reserve + fee}
				if hud.tactile_audio != null:
					hud.tactile_audio.play_sfx(TactileAudio.NAV_BUMP)
				return false
		else:
			escort_enabled = false
	var res: Dictionary = controller.depart(hud.active_station, loop.market, hud.active_lane, insurance_enabled)
	pending_depart_escort = false
	pending_depart_escort_fee = 0
	last_depart_reason = "" if bool(res["ok"]) else str(res["reason"])
	last_depart_check = res
	if not bool(res["ok"]) and hud.tactile_audio != null:
		hud.tactile_audio.play_sfx(TactileAudio.NAV_BUMP)
	return bool(res["ok"])


## Pre-departure cargo insurance quote adjusted for route reserve (#266).
func cargo_insurance_quote(loop: M0Loop, dest: String = "") -> Dictionary:
	var controller: RunController = loop.controller
	if controller == null:
		return {"value_cr": 0, "premium_cr": 0, "waived": false, "payout_bps": Hazards.INSURANCE_PAYOUT_BPS, "affordable": false, "eligible": false}
	var q: Dictionary = controller.cargo_insurance_quote()
	var val: int = int(q.get("value_cr", 0))
	var prem: int = int(q.get("premium_cr", 0))
	var waived: bool = bool(q.get("waived", false))
	var reserve: int = 0
	var target: String = dest if dest != "" else (loop.hud.active_station if loop.hud != null else "")
	if target != "" and not controller.is_in_transit() and controller.docked_at != "" and target != controller.docked_at:
		var plan: Dictionary = controller.can_depart(target, loop.market, loop.hud.active_lane if loop.hud != null else "")
		if int(plan.get("rounds", 0)) > 0:
			reserve = int(plan.get("toll", 0)) + int(plan.get("fuel_cr", 0)) + int(plan.get("fuel_fee", 0))
	if escort_enabled:
		reserve += int(escort_quote(loop, target).get("fee", 0))
	var eligible: bool = val > 0
	q["eligible"] = eligible
	q["affordable"] = eligible and (waived or controller.cr >= reserve + prem)
	return q


## Toggles pre-departure cargo insurance on/off for the next voyage (#266).
func toggle_insurance(loop: M0Loop) -> bool:
	var controller: RunController = loop.controller
	if controller == null or controller.is_in_transit() or controller.is_run_over() or controller.pending_bankruptcy or loop.overlay_state != M0Loop.OVERLAY_NONE or loop.sleep_trap_active():
		loop._bump()
		return false
	if insurance_enabled:
		insurance_enabled = false
		loop._click()
		loop.action_handled.emit(M0Loop.ACT_TOGGLE_INSURANCE)
		return true
	var q: Dictionary = cargo_insurance_quote(loop)
	if not bool(q.get("eligible", false)) or not bool(q.get("affordable", false)):
		loop._bump()
		return false
	insurance_enabled = true
	loop._click()
	loop.action_handled.emit(M0Loop.ACT_TOGGLE_INSURANCE)
	return true


## Active storm delay & overburn resource quote during transit (#266).
func storm_delay_info(loop: M0Loop) -> Dictionary:
	var controller: RunController = loop.controller
	if controller == null or not controller.is_in_transit():
		return {"active": false, "delay_rounds": 0, "fuel_units": 0, "hull_pct": 0, "can_fuel": false, "can_hull": false, "have_fuel": 0, "have_hull": 100}
	var delay_r: int = int(controller.transit.get("delay_rounds", 0))
	var cost: Dictionary = Hazards.overburn_cost(delay_r)
	var need_fuel: int = int(cost["fuel_units"])
	var need_hull: int = int(cost["hull_pct"])
	var have_fuel: int = maxi(0, int(controller.cargo.get("FUEL", 0)))
	var have_hull: int = int(controller.ships[0].get("hull_pct", 100)) if (not controller.ships.is_empty() and controller.ships[0] is Dictionary) else 100
	var can_fuel: bool = false
	if delay_r > 0 and have_fuel >= need_fuel:
		var fuel_cargo: Dictionary = controller.cargo.duplicate(true)
		var rem_fuel: int = have_fuel - need_fuel
		if rem_fuel > 0:
			fuel_cargo["FUEL"] = rem_fuel
		else:
			fuel_cargo.erase("FUEL")
		can_fuel = not controller._would_bankrupt(controller.cr, {"cargo": fuel_cargo})
	return {
		"active": delay_r > 0,
		"delay_rounds": delay_r,
		"fuel_units": need_fuel,
		"hull_pct": need_hull,
		"have_fuel": have_fuel,
		"have_hull": have_hull,
		"can_fuel": can_fuel,
		"can_hull": delay_r > 0 and have_hull > need_hull,
	}


## Executes mid-transit storm delay overburn ("auto", "fuel", or "hull") (#266).
func overburn_storm_delay(loop: M0Loop, mode: String = "auto") -> Dictionary:
	var controller: RunController = loop.controller
	if controller == null:
		return {"ok": false, "reason": "NO_CONTROLLER"}
	var res: Dictionary = controller.overburn_storm_delay(mode)
	if bool(res.get("ok", false)):
		if loop.hud != null:
			if str(res.get("mode", "")) == "fuel":
				loop.hud.post_headline_tr("HL_OVERBURN_DONE_FUEL", [int(res.get("delay_negated", 0)), int(res.get("fuel_spent", 0)), Loc.commodity_arg("FUEL", false)], "TRANSIT", "INFO")
			else:
				loop.hud.post_headline_tr("HL_OVERBURN_DONE", [int(res.get("delay_negated", 0)), "-%d%%" % int(res.get("hull_pct_spent", 0))], "TRANSIT", "INFO")
			if loop.hud.tactile_audio != null:
				loop.hud.tactile_audio.play_sfx(TactileAudio.TRANSIT_BURN)
		loop.action_handled.emit(M0Loop.ACT_OVERBURN)
	else:
		if loop.hud != null:
			loop.hud.post_headline_tr("HL_OVERBURN_REFUSED", [M0Loop.fleet_reason_arg(str(res.get("reason", "INVALID")))], "TRANSIT", "WARNING")
		loop._bump()
	return res


## Cycles the purchasable Wingman model cursor across all 4 Wingman models (#283).
func cycle_wingman_model(loop: M0Loop, delta: int = 1) -> String:
	var order: Array[String] = RunController.WINGMAN_MODEL_ORDER
	if order.is_empty():
		return RunController.WINGMAN_ROLE_ESCORT
	wingman_model_cursor = posmod(wingman_model_cursor + delta, order.size())
	var picked: String = order[wingman_model_cursor]
	if loop != null:
		loop._click()
		loop.action_handled.emit(M0Loop.ACT_CYCLE_WINGMAN_MODEL)
	return picked


## Active purchasable wingman model id selected for the Fleet tab (#266, #283).
func next_wingman_model(_loop: M0Loop) -> String:
	var order: Array[String] = RunController.WINGMAN_MODEL_ORDER
	if order.is_empty():
		return RunController.WINGMAN_ROLE_ESCORT
	return order[posmod(wingman_model_cursor, order.size())]


## Sorted active rival fleet ids eligible for privateer bounty targeting (#283).
func rival_bounty_targets(loop: M0Loop) -> Array:
	if loop == null or loop.controller == null or loop.controller.world == null:
		return []
	return loop.controller.world.rival_ids()


## Cycles the rival bounty target cursor across active rival fleets (#283).
func cycle_bounty_target(loop: M0Loop, delta: int = 1) -> String:
	var targets: Array = rival_bounty_targets(loop)
	if targets.is_empty():
		bounty_cursor = 0
		return ""
	bounty_cursor = posmod(bounty_cursor + delta, targets.size())
	if loop != null:
		loop._click()
		loop.action_handled.emit(M0Loop.ACT_CYCLE_BOUNTY_TARGET)
	return str(targets[bounty_cursor])


## Read-only snapshot of the focused Rival Privateer Bounty action for FleetPanelView (#283).
func rival_bounty_state(loop: M0Loop) -> Dictionary:
	var targets: Array = rival_bounty_targets(loop)
	if targets.is_empty() or loop == null or loop.controller == null or loop.controller.world == null:
		return {
			"available": false,
			"count": 0,
			"fleet_id": "",
			"baron_id": "",
			"cost_cr": Piracy.PRIV_COST,
			"heat_gain": 0,
			"active_bounty": false,
			"can_sponsor": false,
			"reason": "NO_FLEET",
		}
	var rc: RunController = loop.controller
	var w: Barons = rc.world
	var idx: int = posmod(bounty_cursor, targets.size())
	var fid: String = str(targets[idx])
	var f: RivalFleet = w.rival(fid)
	var rnd: int = rc.get_current_round()
	var active_b: Dictionary = w.bounty_on_fleet(fid, rnd)
	var is_active: bool = not active_b.is_empty()
	var dock: String = str(f.route.get("origin", f.at)) if (f != null and f.in_flight()) else (f.at if f != null else "")
	var baron_id: String = w.baron_at(dock) if dock != "" else ""
	var raw_heat: int = int(Heat.settings(w)["bounty_sponsored"]) if baron_id != "" else 0
	var heat_gain: int = raw_heat
	if raw_heat > 0 and baron_id != "":
		var bs: BaronState = w.state(baron_id)
		if bs == null or bs.holder != "":
			heat_gain = 0
		elif rc.upgrades != null and rc.upgrades.has_any():
			heat_gain = rc.upgrades.apply_heat_gain(raw_heat)
	var has_sponsor_contract: bool = false
	for cid in w.desk().privateer_contracts():
		var c: Dictionary = w.desk().privateer_contracts()[cid]
		if str(c.get("sponsor", "")) == StationMarket.PLAYER_ID and int(c.get("expires_round", 0)) > rnd:
			has_sponsor_contract = true
			break
	var reason: String = ""
	if rc.is_run_over() or rc.pending_bankruptcy:
		reason = "RUN_OVER"
	elif is_active:
		reason = "TARGET_TAKEN"
	elif has_sponsor_contract:
		reason = "contract_active".to_upper()
	elif rc.cr < Piracy.PRIV_COST:
		reason = "NO_CR"
	else:
		var snap: Dictionary = rc.snapshot()
		snap["cr"] = rc.cr - Piracy.PRIV_COST
		if bool(Chapter11.assess(snap, rc.haircut_bps())["insolvent"]):
			reason = "NO_CR"
	return {
		"available": true,
		"count": targets.size(),
		"fleet_id": fid,
		"baron_id": baron_id,
		"cost_cr": Piracy.PRIV_COST,
		"heat_gain": heat_gain,
		"active_bounty": is_active,
		"can_sponsor": reason == "",
		"reason": reason,
	}


## Sponsors a privateer bounty against a rival fleet via RunController.sponsor_bounty() (#283).
func sponsor_bounty(loop: M0Loop, fleet_id: String = "") -> Dictionary:
	var controller: RunController = loop.controller if loop != null else null
	if controller == null:
		last_bounty_reason = "NO_CONTROLLER"
		return {"ok": false, "reason": "NO_CONTROLLER", "heat": 0}
	var target_id: String = fleet_id.strip_edges()
	if target_id == "":
		var targets: Array = rival_bounty_targets(loop)
		if targets.is_empty():
			last_bounty_reason = "NO_FLEET"
			loop._bump()
			return {"ok": false, "reason": "NO_FLEET", "heat": 0}
		target_id = str(targets[posmod(bounty_cursor, targets.size())])
	var res: Dictionary = controller.sponsor_bounty(target_id)
	if bool(res.get("ok", false)):
		last_bounty_reason = ""
		var applied_heat: int = 0
		var st_info: Dictionary = rival_bounty_state(loop)
		if str(res.get("baron", "")) != "":
			applied_heat = int(st_info.get("heat_gain", int(Heat.settings(controller.world)["bounty_sponsored"])))
		if loop.hud != null:
			loop.hud.post_headline_tr("HL_BOUNTY_SPONSORED", [Loc.maker_arg(target_id), Loc.group_digits(Piracy.PRIV_COST), applied_heat], "MARKET", "WARNING" if applied_heat > 0 else "INFO")
			if loop.hud.tactile_audio != null:
				loop.hud.tactile_audio.play_sfx(TactileAudio.ORDER_SELL)
		loop.action_handled.emit(M0Loop.ACT_SPONSOR_BOUNTY)
	else:
		last_bounty_reason = str(res.get("reason", "INVALID"))
		if loop.hud != null:
			loop.hud.post_headline_tr("HL_BOUNTY_REFUSED", [M0Loop.fleet_reason_arg(last_bounty_reason)], "MARKET", "WARNING")
		loop._bump()
	return res


## Purchases an auxiliary Wingman Hull (Armed Escort or Auto Shuttle) (#266).
func buy_wingman(loop: M0Loop, role_or_model: String = "") -> Dictionary:
	var controller: RunController = loop.controller
	if controller == null:
		return {"ok": false, "reason": "NO_CONTROLLER"}
	var model: String = role_or_model.strip_edges().to_lower()
	if model == "":
		model = next_wingman_model(loop)
	var res: Dictionary = controller.buy_wingman(model)
	if bool(res.get("ok", false)):
		var ship: Dictionary = res.get("ship", {}) as Dictionary
		var role_key: String = "FLEET_ROLE_ESCORT" if str(ship.get("role", "")) == RunController.WINGMAN_ROLE_ESCORT else "FLEET_ROLE_SHUTTLE"
		var wm_key: String = Loc.wingman_name_key(str(ship.get("model", "")))
		var wm_arg = Loc.key_arg(wm_key) if wm_key != "" else str(ship.get("name", ship.get("id", "")))
		if loop.hud != null:
			loop.hud.post_headline_tr("HL_WINGMAN_BOUGHT", [wm_arg, Loc.key_arg(role_key), Loc.group_digits(int(res.get("price", 0)))], "MARKET", "INFO")
			if loop.hud.tactile_audio != null:
				loop.hud.tactile_audio.play_sfx(TactileAudio.MARKET_BELL)
		loop.action_handled.emit(M0Loop.ACT_BUY_WINGMAN)
	else:
		if loop.hud != null:
			loop.hud.post_headline_tr("HL_WINGMAN_REFUSED", [M0Loop.fleet_reason_arg(str(res.get("reason", "INVALID")))], "MARKET", "WARNING")
		loop._bump()
	return res


## Returns the selected hull's wingman id if it is an auxiliary hull, else "".
func selected_wingman_id(loop: M0Loop) -> String:
	var controller: RunController = loop.controller
	if controller == null or controller.ships.is_empty():
		return ""
	var idx: int = loop.selected_hull()
	var ship = controller.ships[idx]
	if ship is Dictionary and bool((ship as Dictionary).get("auxiliary", false)):
		return str(ship.get("id", ""))
	return ""


## Toggles an auxiliary wingman's role between Armed Escort and Auto Shuttle (#266).
func toggle_wingman_role(loop: M0Loop, wingman_id: String = "") -> Dictionary:
	var controller: RunController = loop.controller
	if controller == null:
		return {"ok": false, "reason": "NO_CONTROLLER"}
	var target_id: String = wingman_id.strip_edges()
	if target_id == "":
		target_id = selected_wingman_id(loop)
	if target_id == "":
		for s in controller.ships:
			if s is Dictionary and bool((s as Dictionary).get("auxiliary", false)):
				target_id = str(s.get("id", ""))
				break
	if target_id == "":
		loop._bump()
		return {"ok": false, "reason": "WINGMAN_NOT_FOUND"}
	var cur_role: String = RunController.WINGMAN_ROLE_ESCORT
	var cur_model: String = ""
	var cur_name: String = ""
	for s in controller.ships:
		if s is Dictionary and str(s.get("id", "")) == target_id:
			cur_role = str(s.get("role", RunController.WINGMAN_ROLE_ESCORT))
			cur_model = str(s.get("model", ""))
			cur_name = str(s.get("name", ""))
			break
	var next_role: String = RunController.WINGMAN_ROLE_SHUTTLE if cur_role == RunController.WINGMAN_ROLE_ESCORT else RunController.WINGMAN_ROLE_ESCORT
	var res: Dictionary = controller.assign_wingman_role(target_id, next_role)
	if bool(res.get("ok", false)):
		var role_key: String = "FLEET_ROLE_ESCORT" if next_role == RunController.WINGMAN_ROLE_ESCORT else "FLEET_ROLE_SHUTTLE"
		var wm_key: String = Loc.wingman_name_key(cur_model)
		var wm_arg = Loc.key_arg(wm_key) if wm_key != "" else (cur_name if cur_name != "" else target_id.to_upper())
		if loop.hud != null:
			loop.hud.post_headline_tr("HL_WINGMAN_ROLE", [wm_arg, Loc.key_arg(role_key)], "MARKET", "INFO")
		loop._click()
		loop.action_handled.emit(M0Loop.ACT_TOGGLE_WINGMAN_ROLE)
	else:
		loop._bump()
	return res


## Repairs the selected hull (flagship or auxiliary wingman) back to 100% integrity (#279).
func repair_selected_hull(loop: M0Loop, ship_id: String = "") -> Dictionary:
	var controller: RunController = loop.controller
	if controller == null:
		return {"ok": false, "reason": "NO_CONTROLLER"}
	var target_id: String = ship_id.strip_edges()
	if target_id == "" and not controller.ships.is_empty():
		var idx: int = loop.selected_hull()
		var ship = controller.ships[idx]
		if ship is Dictionary:
			target_id = str((ship as Dictionary).get("id", ""))
	var res: Dictionary = controller.repair_ship(target_id)
	if bool(res.get("ok", false)):
		if loop.hud != null:
			loop.hud.post_headline_tr("HL_HULL_REPAIRED", [int(res.get("hull_pct", 100)), Loc.group_digits(int(res.get("cost_cr", 0)))], "MARKET", "INFO")
			if loop.hud.tactile_audio != null:
				loop.hud.tactile_audio.play_sfx(TactileAudio.MARKET_BELL)
		loop.action_handled.emit(M0Loop.ACT_REPAIR_HULL)
	else:
		if loop.hud != null:
			loop.hud.post_headline_tr("HL_HULL_REPAIR_REFUSED", [M0Loop.fleet_reason_arg(str(res.get("reason", "INVALID")))], "MARKET", "WARNING")
		loop._bump()
	return res
func fenced_lots_available(loop: M0Loop) -> Array[Dictionary]:
	var controller: RunController = loop.controller
	if controller == null or controller.fenced_lots.is_empty() or controller.is_in_transit() or controller.docked_at != Piracy.FENCE_STATION:
		var empty: Array[Dictionary] = []
		return empty
	return Corridors.fenced_lots(controller)


## Claims up to `qty` units (0 = max affordable that fits) from a Ceres fenced-loot lot (#266).
func claim_fenced_lot(loop: M0Loop, lot_id: String = "", qty: int = 0) -> Dictionary:
	var controller: RunController = loop.controller
	if controller == null:
		return {"ok": false, "reason": "NO_CONTROLLER"}
	var lots: Array[Dictionary] = fenced_lots_available(loop)
	if lots.is_empty():
		loop._bump()
		return {"ok": false, "reason": "NO_FENCED_LOTS"}
	var chosen: Dictionary = lots[0]
	if lot_id != "":
		chosen = {}
		for l in lots:
			if str(l.get("lot_id", "")) == lot_id:
				chosen = l
				break
		if chosen.is_empty():
			loop._bump()
			return {"ok": false, "reason": "LOT_NOT_FOUND"}
	var unit_px: int = maxi(1, int(chosen.get("unit_price_cr", 1)))
	var max_afford: int = controller.cr / unit_px
	var buy_qty: int = qty if qty > 0 else mini(int(chosen.get("qty", 0)), mini(controller.get_remaining_cargo_capacity(), maxi(1, max_afford)))
	var res: Dictionary = Corridors.buy_fenced_lot(controller, controller.world, str(chosen.get("lot_id", "")), buy_qty)
	if bool(res.get("ok", false)):
		if loop.hud != null:
			loop.hud.post_headline_tr("HL_FENCE_CLAIMED", [
				int(res.get("qty", 0)),
				Loc.commodity_arg(str(res.get("commodity", "")), false),
				Loc.group_digits(int(res.get("cost_cr", 0))),
				int(res.get("heat_applied", 0)),
			], "MARKET", "WARNING" if int(res.get("heat_applied", 0)) > 0 else "INFO")
			if loop.hud.tactile_audio != null:
				loop.hud.tactile_audio.play_sfx(TactileAudio.ORDER_BUY)
		loop.action_handled.emit(M0Loop.ACT_CLAIM_FENCED_LOT)
	else:
		if loop.hud != null:
			loop.hud.post_headline_tr("HL_FENCE_REFUSED", [M0Loop.fleet_reason_arg(str(res.get("reason", "INVALID")))], "MARKET", "WARNING")
		loop._bump()
	return res


## Pre-departure escort quote for the current hold and target destination.
func escort_quote(loop: M0Loop, dest: String = "") -> Dictionary:
	var controller: RunController = loop.controller
	if controller == null:
		return {"cargo_value": 0, "fee": 0, "cut_bps": int(round(Piracy.ESCORT_CUT * 10000.0)), "affordable": false, "eligible": false}
	var hold: Dictionary = Corridors.hold_value(controller)
	var com: String = str(hold["commodity"])
	var val: int = int(hold["value"])
	var qty: int = int(controller.cargo.get(com, 0))
	var reserve: int = 0
	var target: String = dest if dest != "" else (loop.hud.active_station if loop.hud != null else "")
	if target != "" and not controller.is_in_transit() and controller.docked_at != "" and target != controller.docked_at:
		var plan: Dictionary = controller.can_depart(target, loop.market, loop.hud.active_lane if loop.hud != null else "")
		if int(plan.get("rounds", 0)) > 0:
			reserve = int(plan.get("toll", 0)) + int(plan.get("fuel_cr", 0)) + int(plan.get("fuel_fee", 0))
	if insurance_enabled:
		var iq: Dictionary = controller.cargo_insurance_quote()
		if int(iq.get("value_cr", 0)) > 0 and not bool(iq.get("waived", false)):
			reserve += int(iq.get("premium_cr", 0))
	var avail: int = maxi(0, controller.cr - reserve)
	var eq: Dictionary = Piracy.escort_quote(com, qty, avail, val)
	var eligible: bool = val >= Corridors.min_hold_value() and int(eq["fee"]) > 0
	eq["eligible"] = eligible
	eq["affordable"] = eligible and bool(eq["affordable"])
	return eq


## Toggles pre-departure security escort on/off for the next voyage.
func toggle_escort(loop: M0Loop) -> bool:
	var controller: RunController = loop.controller
	if controller == null or controller.is_in_transit() or controller.is_run_over() or controller.pending_bankruptcy or loop.overlay_state != M0Loop.OVERLAY_NONE or loop.sleep_trap_active():
		loop._bump()
		return false
	if escort_enabled:
		escort_enabled = false
		loop._click()
		loop.action_handled.emit(M0Loop.ACT_TOGGLE_ESCORT)
		return true
	var eq: Dictionary = escort_quote(loop)
	if not bool(eq.get("eligible", false)) or not bool(eq.get("affordable", false)):
		loop._bump()
		return false
	escort_enabled = true
	loop._click()
	loop.action_handled.emit(M0Loop.ACT_TOGGLE_ESCORT)
	return true


## Player-facing line for the last refused departure ("" when none).
func depart_message(loop: M0Loop) -> String:
	var dest: String = loop.hud.active_station if loop.hud != null else ""
	match last_depart_reason:
		"":
			return ""
		"IN_TRANSIT":
			return Loc.t("DEPART_IN_TRANSIT")
		"SAME_STATION":
			return Loc.t("DEPART_SAME_STATION")
		"INSUFFICIENT_INSURANCE":
			return Loc.t("DEPART_NO_INSURANCE") % int(last_depart_check.get("insurance_premium", 0))
		"WOULD_BANKRUPT":
			return Loc.t("DEPART_WOULD_BANKRUPT")
		"INSUFFICIENT_CR":
			var escort_fee: int = int(last_depart_check.get("escort_fee", 0))
			var toll_cr: int = int(last_depart_check.get("toll", Transit.calculate_toll(loop.controller.docked_at, dest, 0.0, loop.controller.toll_discount_bps())))
			var ins_prem: int = int(last_depart_check.get("insurance_premium", 0))
			if escort_fee > 0 and toll_cr <= 0:
				return Loc.t("DEPART_NO_ESCORT") % escort_fee
			if ins_prem > 0 and toll_cr <= 0:
				return Loc.t("DEPART_NO_INSURANCE") % ins_prem
			if toll_cr <= 0 and int(last_depart_check.get("required_cr", 0)) > 0:
				return Loc.t("DEPART_NO_ESCORT") % int(last_depart_check.get("required_cr", 0))
			return Loc.t("DEPART_NO_TOLL") % toll_cr
		"INSUFFICIENT_FUEL":
			return Loc.t("DEPART_NO_FUEL") % [int(last_depart_check.get("fuel_units", 0)), int(last_depart_check.get("fuel_buy", 0)), int(last_depart_check.get("fuel_cr", 0)) + int(last_depart_check.get("fuel_fee", 0)) + int(last_depart_check.get("toll", 0))]
		"NO_ROUTE":
			return Loc.t("DEPART_NO_ROUTE")
	return Loc.t("DEPART_REFUSED")


func on_transit_departed(loop: M0Loop, info: Dictionary) -> void:
	var controller: RunController = loop.controller
	var hud: OrbitalHUD = loop.hud
	last_depart_reason = ""
	var hired_escort: bool = false
	var escort_fee_paid: int = 0
	if pending_depart_escort and pending_depart_escort_fee > 0 and controller != null and not controller.is_run_over():
		var head: int = controller.world.lethal_headroom(controller) if controller.world != null else maxi(0, controller.cr)
		if controller.cr >= pending_depart_escort_fee and head >= pending_depart_escort_fee:
			controller.cr -= pending_depart_escort_fee
			hired_escort = true
			escort_fee_paid = pending_depart_escort_fee
			last_escort_fee = escort_fee_paid
			info["escort"] = true
			info["escort_fee"] = escort_fee_paid
			if not controller.transit.is_empty():
				controller.transit["escort"] = true
	pending_depart_escort = false
	pending_depart_escort_fee = 0
	escort_enabled = false
	insurance_enabled = false
	# Unlock the destination's books now, so its ladder is live while the player browses it.
	if loop.market != null:
		loop.market.unlock_station(str(info["destination"]))
	# Idle rival fleets see the departure (decision 9.5): the world moves them now, their
	# GalNet lines are posted after the player's own departure line below.
	var rival_events: Array = []
	var pending_raid_info: Dictionary = {}
	if controller != null and controller.world != null and loop.market != null:
		var prev_interactive: bool = Corridors.interactive_mode
		Corridors.interactive_mode = loop.encounter_ctrl.interactive_piracy_enabled
		Corridors.last_pending_raid = {}
		rival_events = controller.world.react_to_departure(controller, loop.market, info)
		pending_raid_info = Corridors.last_pending_raid
		Corridors.last_pending_raid = {}
		Corridors.interactive_mode = prev_interactive
	if hud == null:
		if not pending_raid_info.is_empty():
			loop.encounter_ctrl.pending_piracy = pending_raid_info
		return
	if hud.tactile_audio != null:
		hud.tactile_audio.play_sfx(TactileAudio.TRANSIT_BURN)
	var origin: Dictionary = Loc.station_arg(str(info["origin"]))
	var dest: Dictionary = Loc.station_arg(str(info["destination"]))
	var rounds: int = int(info["rounds"])
	if rounds == 1:
		hud.post_headline_tr("HL_SHIP_DEPART_ONE", [origin, dest], "TRANSIT", "INFO")
	else:
		hud.post_headline_tr("HL_SHIP_DEPART_MANY", [origin, dest, rounds], "TRANSIT", "INFO")
	if int(info["toll"]) > 0:
		hud.post_headline_tr("HL_BELT_TOLL", [int(info["toll"]), origin, dest], "TRANSIT", "WARNING")
	if hired_escort:
		hud.post_headline_tr("HL_ESCORT_HIRED", [Loc.group_digits(escort_fee_paid), int(round(Piracy.ESCORT_CUT * 100.0))], "TRANSIT", "INFO")
	if bool(info.get("insured", false)):
		var ins_pct: int = Hazards.INSURANCE_PAYOUT_BPS / 100
		if bool(info.get("insurance_waived", false)):
			hud.post_headline_tr("HL_INSURANCE_WAIVED", [ins_pct], "TRANSIT", "INFO")
		else:
			hud.post_headline_tr("HL_INSURANCE_BOUND", [Loc.group_digits(int(info.get("insurance_premium", 0))), ins_pct], "TRANSIT", "INFO")
	if int(info.get("fuel_burned", 0)) > 0:
		hud.post_headline_tr("HL_FUEL_BURN", [int(info["fuel_burned"]), int(info["fuel_hold"]), int(info["fuel_bought"]), int(info["fuel_cr"])], "TRANSIT", "INFO")
	for e in rival_events:
		loop._post_baron_event(e)
	if not pending_raid_info.is_empty():
		loop.open_piracy_encounter(pending_raid_info)


func on_transit_arrived(loop: M0Loop, info: Dictionary) -> void:
	var controller: RunController = loop.controller
	var hud: OrbitalHUD = loop.hud
	var dest: String = str(info["destination"])
	if loop.market != null:
		loop.market.unlock_station(dest)
	# An accepted defense contract is paid the moment the ship docks at the anchor
	# with the stock (Epic 3 task 4).
	if controller != null and controller.world != null:
		var done: Dictionary = controller.world.try_deliver(controller)
		if not done.is_empty():
			loop._post_baron_event(done)
			loop._refresh_world_mods()
	# Station delivery contracts (#216, #259): auto-fulfill on arrival (allowing partial delivery).
	if controller != null:
		var c_res: Dictionary = controller.fulfill_at_station("", true)
		if int(c_res.get("reward_cr", 0)) > 0 and hud != null and hud.tactile_audio != null:
			hud.tactile_audio.play_sfx(TactileAudio.MARKET_BELL)
		for f_ctr in c_res.get("fulfilled", []):
			if hud != null:
				hud.post_headline_tr("HL_CONTRACT_DELIVERED", [
					int(f_ctr.get("qty", 0)),
					Loc.commodity_arg(str(f_ctr.get("commodity", "")), false),
					Loc.station_arg(str(f_ctr.get("destination", dest)), false),
					Loc.group_digits(int(f_ctr.get("reward_paid", f_ctr.get("reward_cr", 0)))),
				], "MARKET", "INFO")
		# Record unclaimed derelict salvage beacon availability at the arrival station/round (#218, #259, #265).
		var rnd: int = controller.get_current_round()
		var s_key: String = "%d:%s" % [rnd, dest]
		var claimed: Dictionary = loop.crisis_deck.salvage_claimed if loop.crisis_deck != null else controller._salvage_claimed_fallback
		if not bool(claimed.get(s_key, false)) and EncounterController.should_spawn_salvage(controller.run_seed, rnd, dest, str(info.get("origin", ""))):
			loop.encounter_ctrl.pending_salvage = {"station": dest, "round": rnd, "key": s_key}
		else:
			loop.encounter_ctrl.pending_salvage = {}
	if hud == null:
		return
	# The book, ladder and quotes follow the dock, whatever the player was browsing.
	hud.set_station(dest)
	hud.post_headline_tr("HL_SHIP_ARRIVED", [Loc.station_arg(dest), Loc.station_arg(str(info["origin"]))], "TRANSIT", "INFO")
	var baron: String = str(info.get("toll_baron", ""))
	if int(info.get("docking_toll", 0)) > 0:
		var short: bool = int(info["docking_toll"]) < int(info.get("docking_toll_due", 0))
		hud.post_headline_tr("HL_DOCKING_TOLL_SHORT" if short else "HL_DOCKING_TOLL", [Loc.maker_arg(baron), int(info["docking_toll"]), Loc.station_arg(dest)], "TRANSIT", "WARNING")
	elif baron != "" and controller != null and controller.world != null and controller.world.is_insider(StationMarket.PLAYER_ID, baron) and controller.world.def(baron).get("privileges", {}).get("docking_toll_cr", 0) > 0:
		hud.post_headline_tr("HL_DOCKING_EXEMPT", [Loc.maker_arg(baron), Loc.station_arg(dest)], "TRANSIT", "INFO")
	if loop.has_pending_salvage():
		loop.open_salvage_encounter(dest)
