extends RefCounted
## Direct unit tests for RunFleet module extraction (Hulls & Auxiliary Wingmen) (#280).


func _rc(cr: int = 30000) -> RunController:
	var rc := RunController.new(null, 280, DoomsdayClock.new(360000, 0, 0, 0), {}, 10)
	rc.cr = cr
	return rc


func test_run_fleet_hulls_registry_cache_sync_and_modifiers() -> String:
	RunFleet.reset_hulls_cache()
	if not RunController._hulls_cache.is_empty():
		return "RunFleet.reset_hulls_cache must clear RunController._hulls_cache"

	var data: Dictionary = RunFleet.load_hulls_data()
	if RunController._hulls_cache.is_empty() or RunSave.canonical(data) != RunSave.canonical(RunController.load_hulls_data()):
		return "RunFleet.load_hulls_data must sync with RunController._hulls_cache"

	if RunFleet.hull_ids() != RunController.hull_ids():
		return "hull_ids parity mismatch"
	if RunSave.canonical(RunFleet.hull_entry("scrap barge")) != RunSave.canonical(RunController.hull_entry("SCRAP_BARGE")):
		return "hull_entry normalization/parity mismatch"

	var rc := _rc()
	if not RunFleet.apply_hull(rc, "INTERCEPTOR") or rc.hull_id != "INTERCEPTOR" or rc.cargo_capacity != 70:
		return "RunFleet.apply_hull failed: id=%s cap=%d" % [rc.hull_id, rc.cargo_capacity]
	if RunFleet.hull_transit_ticks_bps(rc) != rc.hull_transit_ticks_bps() or RunFleet.hull_transit_ticks_bps(rc) != 7000:
		return "hull_transit_ticks_bps mismatch"
	if RunFleet.hull_fuel_bps(rc) != rc.hull_fuel_bps() or RunFleet.hull_fuel_bps(rc) != 12000:
		return "hull_fuel_bps mismatch"
	if RunFleet.hull_piracy_bps(rc) != rc.hull_piracy_bps() or RunFleet.hull_piracy_bps(rc) != 7000:
		return "hull_piracy_bps mismatch"
	if RunFleet.hull_salvage_bps(rc) != rc.hull_salvage_bps() or RunFleet.hull_salvage_bps(rc) != 9000:
		return "hull_salvage_bps mismatch"
	if RunFleet.apply_hull(rc, "NONEXISTENT_HULL"):
		return "unknown hull must return false"
	return "ok"


func test_run_fleet_wingmen_purchase_roles_escort_wear_and_repair() -> String:
	var rc := _rc(30000)
	if not RunFleet.resolve_wingman_spec("unknown_model").is_empty():
		return "unknown wingman model must resolve to empty dict"
	if not RunFleet.resolve_wingman_spec("armed_escort", 4999).is_empty():
		return "price below WINGMAN_MIN_PRICE_CR must be rejected"
	if int(RunFleet.resolve_wingman_spec("armed_escort", 9000).get("price_cr", 0)) != 9000:
		return "valid custom price was not applied"

	var purchased: Array = []
	rc.wingman_purchased.connect(func(ship: Dictionary): purchased.append(ship))

	var b1: Dictionary = RunFleet.buy_wingman(rc, RunController.WINGMAN_ROLE_ESCORT)
	if not bool(b1["ok"]) or RunFleet.wingman_count(rc) != 1 or rc.wingman_count() != 1 or purchased.size() != 1:
		return "first RunFleet.buy_wingman failed: %s" % str(b1)
	if not RunFleet.has_active_escort_wingman(rc) or RunFleet.active_escort_count(rc) != 1:
		return "expected 1 active escort wingman"
	if RunFleet.wingman_raid_loss_bps(rc) != RunController.WINGMAN_ESCORT_LOSS_BPS_ONE:
		return "single-escort raid loss bps mismatch"

	var w1_id: String = str(b1["ship"]["id"])
	var worn: int = RunFleet.absorb_escort_wear(rc, 25)
	if worn != 25 or int(RunFleet.wingmen(rc)[0]["hull_pct"]) != 75:
		return "absorb_escort_wear mismatch: worn=%d" % worn
	var rep: Dictionary = RunFleet.repair_wingman(rc, w1_id)
	if not bool(rep["ok"]) or int(rep["cost_cr"]) != 250 or int(RunFleet.wingmen(rc)[0]["hull_pct"]) != 100:
		return "repair_wingman mismatch: %s" % str(rep)
	if str(RunFleet.repair_wingman(rc, w1_id)["reason"]) != "FULL_HULL":
		return "repairing full hull must return FULL_HULL"

	var b2: Dictionary = RunFleet.buy_wingman(rc, RunController.WINGMAN_ROLE_SHUTTLE)
	if not bool(b2["ok"]) or RunFleet.wingman_count(rc) != 2:
		return "second RunFleet.buy_wingman failed: %s" % str(b2)
	var b3: Dictionary = RunFleet.can_buy_wingman(rc, RunController.WINGMAN_ROLE_SHUTTLE)
	if bool(b3["ok"]) or str(b3["reason"]) != "MAX_WINGMEN":
		return "expected MAX_WINGMEN at cap, got %s" % str(b3)

	var w2_id: String = str(b2["ship"]["id"])
	var reasgn: Dictionary = RunFleet.assign_wingman_role(rc, w2_id, RunController.WINGMAN_ROLE_ESCORT)
	if not bool(reasgn["ok"]) or RunFleet.wingman_raid_loss_bps(rc) != RunController.WINGMAN_ESCORT_LOSS_BPS_TWO:
		return "two-escort role reassignment mismatch: %s" % str(reasgn)
	return "ok"


func test_run_fleet_auto_shuttle_tick_payout_and_rescue_deposit() -> String:
	var rc := _rc(20000)
	rc.world = Barons.for_new_run()
	for id in rc.world.ids():
		Takeover.take(rc.world, id, Takeover.PLAYER, rc)
	rc.open_rescue()
	if not bool(RunFleet.buy_wingman(rc, RunController.WINGMAN_ROLE_SHUTTLE)["ok"]):
		return "setup shuttle purchase failed"

	var events: Array = []
	rc.wingman_shuttle_completed.connect(func(sid: String, pay: int, ru: int): events.append([sid, pay, ru]))
	var cr0: int = rc.cr
	var u0: int = rc.rescue.units_delivered()
	for r in range(1, RunController.WINGMAN_SHUTTLE_LEG_ROUNDS + 1):
		RunFleet.tick_auto_shuttles(rc, r)
	if events.size() != 1 or int(events[0][1]) != RunController.WINGMAN_SHUTTLE_PAYOUT_CR or int(events[0][2]) != 1:
		return "auto_shuttle completion event mismatch: %s" % str(events)
	if rc.cr != cr0 + RunController.WINGMAN_SHUTTLE_PAYOUT_CR or rc.rescue.units_delivered() != u0 + 1:
		return "auto_shuttle state update mismatch: cr=%d units=%d" % [rc.cr - cr0, rc.rescue.units_delivered() - u0]
	return "ok"
