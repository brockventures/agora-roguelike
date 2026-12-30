extends RefCounted
## Headless unit tests for timed station-to-station delivery contracts (#216):
## Contracts schema/fallback, seeded generation, accept_contract, fulfill_at_station,
## expire_overdue, to_dict/from_dict, and RunController + RunSave hash preservation.


static func _json(d: Dictionary) -> Dictionary:
	return JSON.parse_string(JSON.stringify(d))


static func _hash(rc: RunController) -> String:
	return RunSave.state_hash(rc, StationMarket.new(), Bags.new("t", null, 1))


func test_data_schema_catalog_and_fallback() -> String:
	Contracts.reset_cache()
	var data: Dictionary = Contracts.load_data()
	if int(data.get("version", 0)) != 1:
		return "expected schema version 1, got %s" % str(data.get("version"))
	var id_list: Array[String] = Contracts.ids()
	if id_list.size() < 5:
		return "expected curated contract templates in contracts.json, got %s" % str(id_list)
	for cid in id_list:
		var row: Dictionary = Contracts.entry(cid)
		var comm: String = str(row.get("commodity", ""))
		var orig: String = str(row.get("origin", ""))
		var dest: String = str(row.get("destination", ""))
		if not Transit.COMMODITIES.has(comm):
			return "template %s has invalid commodity %s" % [cid, comm]
		if not Transit.STATIONS.has(orig) or not Transit.STATIONS.has(dest) or orig == dest:
			return "template %s has invalid stations %s -> %s" % [cid, orig, dest]
		if int(row.get("qty", 0)) <= 0 or int(row.get("reward_cr", 0)) <= 0 or int(row.get("penalty_cr", 0)) <= 0:
			return "template %s missing positive qty/reward/penalty: %s" % [cid, str(row)]
		if Contracts.contract_name(cid) == "" or Contracts.contract_summary(cid) == "":
			return "template %s missing display name or summary" % cid
	var fb: Dictionary = Contracts.load_data("res://data/__nonexistent_contracts__.json")
	if not (fb.get("contracts") is Array) or (fb["contracts"] as Array).size() != id_list.size():
		return "fallback catalog size mismatch"
	if Contracts.cheapest_station_for("ORE") != "ceres" or Contracts.cheapest_station_for("FUEL") != "luna":
		return "cheapest_station_for disagreed with Transit.BASE_PRICES"
	return "ok"


func test_seeded_offer_generation_and_novice_penalty_schedule() -> String:
	var a := Contracts.new()
	var b := Contracts.new()
	var c := Contracts.new()
	for r in range(1, 17):
		var pa: Array[Dictionary] = a.post_round_offers(r, 84)
		var pb: Array[Dictionary] = b.post_round_offers(r, 84)
		c.post_round_offers(r, 7)
		if (r % Contracts.post_every_rounds()) == 0:
			if pa.size() != 1:
				return "expected 1 posted offer at cadence round %d, got %d" % [r, pa.size()]
		elif not pa.is_empty():
			return "unexpected offer posted on non-cadence round %d" % r
		if RunSave.canonical(pa) != RunSave.canonical(pb):
			return "seeded generation diverged at round %d" % r
	if RunSave.canonical(a.to_dict()) != RunSave.canonical(b.to_dict()):
		return "two identical seeds produced different contract boards"
	if RunSave.canonical(a.to_dict()) == RunSave.canonical(c.to_dict()):
		return "distinct seeds produced identical contract boards"
	for offer in a.available:
		if str(offer["origin"]) == str(offer["destination"]):
			return "generated offer must be station-to-station: %s" % str(offer)
		var expected_pen: int = Contracts.penalty_for_reward(int(offer["reward_cr"]), 0)
		if int(offer["penalty_cr"]) != expected_pen:
			return "fresh corp offer should use 25%% first_penalty_bps: got %d, want %d" % [int(offer["penalty_cr"]), expected_pen]
	# After one overdue lapse, newly generated offers step up to 50% penalty_bps.
	var d := Contracts.new()
	d.expired_count = 1
	var post_lapse: Dictionary = d.generate_offer(84, 4)
	var full_pen: int = Contracts.penalty_for_reward(int(post_lapse["reward_cr"]), 1)
	if int(post_lapse["penalty_cr"]) != full_pen or full_pen <= int(post_lapse["reward_cr"]) * Contracts.first_penalty_bps() / Contracts.BPS:
		return "post-lapse offer did not step up to 50%% penalty_bps: %s" % str(post_lapse)
	return "ok"


func test_accept_contract_validation_and_max_active_cap() -> String:
	var desk := Contracts.new()
	var offer: Dictionary = desk.post_from_template("ceres_earth_ore", 2)
	if offer.is_empty() or desk.available.size() != 1:
		return "post_from_template failed"
	if bool(desk.accept_contract("unknown_id", 2)["ok"]) or desk.accept_contract("unknown_id", 2)["reason"] != "NOT_FOUND":
		return "unknown id must fail with NOT_FOUND"
	var bad_same: Dictionary = {"commodity": "ORE", "qty": 40, "origin": "mars", "destination": "mars", "reward_cr": 800, "penalty_cr": 200, "deadline_round": 10}
	if desk.accept_contract(bad_same, 2)["reason"] != "INVALID_CONTRACT":
		return "same origin and destination must fail with INVALID_CONTRACT"
	var bad_comm: Dictionary = {"commodity": "UNOBTANIUM", "qty": 40, "origin": "mars", "destination": "earth", "reward_cr": 800, "penalty_cr": 200, "deadline_round": 10}
	if desk.accept_contract(bad_comm, 2)["reason"] != "INVALID_CONTRACT":
		return "unknown commodity must fail with INVALID_CONTRACT"
	var stale: Dictionary = Contracts.make_contract("ORE", 30, "ceres", "earth", 900, 225, 4, "stale_1")
	if desk.accept_contract(stale, 5)["reason"] != "EXPIRED":
		return "contract past deadline_round must fail with EXPIRED"
	if desk.accept_contract(offer["id"], 2, true)["reason"] != "RUN_OVER":
		return "run_over must refuse accept_contract with RUN_OVER"

	# Accept 1st contract by board offer ID: removes from available, adds to active.
	var r1: Dictionary = desk.accept_contract(offer["id"], 2)
	if not bool(r1["ok"]) or desk.available.size() != 0 or desk.active.size() != 1:
		return "accepting board offer failed: %s" % str(r1)
	if desk.accept_contract(offer["id"], 2)["reason"] != "ALREADY_ACTIVE":
		return "re-accepting active contract id must fail with ALREADY_ACTIVE"

	# Accept 2nd contract by direct Dictionary (commodity alias ORGANICS -> FOOD).
	var c2: Dictionary = {
		"id": "manual_food",
		"commodity": "ORGANICS",
		"qty": 40,
		"origin": "earth",
		"destination": "luna",
		"reward_cr": 1200,
		"penalty_cr": 300,
		"deadline_round": 9,
	}
	var r2: Dictionary = desk.accept_contract(c2, 3)
	if not bool(r2["ok"]) or str(r2["contract"]["commodity"]) != "FOOD" or desk.active.size() != 2:
		return "accepting 2nd contract dict failed: %s" % str(r2)

	# 3rd contract exceeds max_active() == 2.
	var c3: Dictionary = Contracts.make_contract("FUEL", 35, "luna", "mars", 1050, 260, 12, "manual_fuel")
	var r3: Dictionary = desk.accept_contract(c3, 3)
	if bool(r3["ok"]) or r3["reason"] != "MAX_ACTIVE" or desk.active.size() != 2:
		return "3rd active contract should be refused with MAX_ACTIVE: %s" % str(r3)
	return "ok"


func test_fulfill_at_station_full_and_partial_delivery() -> String:
	var desk := Contracts.new()
	var c1: Dictionary = Contracts.make_contract("ORE", 50, "ceres", "earth", 2000, 500, 10, "ore_earth")
	if not bool(desk.accept_contract(c1, 2, false, "ceres")["ok"]):
		return "setup accept failed"

	var hold: Dictionary = {"ORE": 65, "FUEL": 10}
	# Wrong station: nothing fulfilled, cargo untouched.
	var wrong_st: Dictionary = desk.fulfill_at_station("ceres", hold, 4)
	if int(wrong_st["count"]) != 0 or int(hold["ORE"]) != 65:
		return "must not fulfill at origin station"

	# Insufficient cargo when allow_partial == false: nothing fulfilled, cargo untouched.
	var small_hold: Dictionary = {"ORE": 30}
	var short_res: Dictionary = desk.fulfill_at_station("earth", small_hold, 6, false)
	if int(short_res["count"]) != 0 or int(small_hold["ORE"]) != 30 or desk.active.size() != 1:
		return "partial hold must not fulfill when allow_partial is false"

	# Exact deadline round (round 10 <= deadline_round 10) still fulfills cleanly!
	var ok_res: Dictionary = desk.fulfill_at_station("earth", hold, 10)
	if int(ok_res["count"]) != 1 or int(ok_res["reward_cr"]) != 2000:
		return "expected full fulfillment on deadline round: %s" % str(ok_res)
	if int(hold.get("ORE", 0)) != 15 or int(hold.get("FUEL", 0)) != 10:
		return "cargo deduction wrong: %s" % str(hold)
	if not desk.active.is_empty() or desk.fulfilled_count != 1:
		return "fulfilled contract must leave active and bump fulfilled_count"

	# Exact cargo quantity erases key cleanly; oversized contract supports incremental allow_partial.
	var heavy: Dictionary = Contracts.make_contract("MACHINERY", 120, "mars", "luna", 3600, 900, 15, "heavy_luna", 1, Contracts.LOT_OVERSIZED)
	desk.accept_contract(heavy, 1, false, "mars")
	var trip1_hold: Dictionary = {"MACHINERY": 60}
	var part_res: Dictionary = desk.fulfill_at_station("luna", trip1_hold, 6, true)
	if int(part_res["count"]) != 0 or (part_res["partial"] as Array).size() != 1 or int(part_res["reward_cr"]) != 1800:
		return "partial trip 1 payout mismatch: %s" % str(part_res)
	if trip1_hold.has("MACHINERY") or int(desk.active[0]["qty_remaining"]) != 60:
		return "partial trip 1 should erase MACHINERY from hold and leave 60 remaining"
	var trip2_hold: Dictionary = {"MACHINERY": 60}
	var fin_res: Dictionary = desk.fulfill_at_station("luna", trip2_hold, 9, true)
	if int(fin_res["count"]) != 1 or int(fin_res["reward_cr"]) != 1800 or trip2_hold.has("MACHINERY"):
		return "partial trip 2 completion mismatch: %s" % str(fin_res)
	if not desk.active.is_empty() or desk.fulfilled_count != 2:
		return "oversized contract did not finish cleanly"
	return "ok"


func test_expire_overdue_prunes_offers_and_penalizes_overdue_active_only() -> String:
	var desk := Contracts.new()
	desk.post_offer(Contracts.make_contract("FUEL", 30, "luna", "mars", 900, 225, 7, "offer_r7"), 1)
	desk.accept_contract(Contracts.make_contract("FOOD", 40, "earth", "ceres", 1800, 450, 8, "act_r8"), 2)

	# Round 7: neither offer (deadline 7) nor active (deadline 8) is overdue.
	var r7: Dictionary = desk.expire_overdue(7)
	if int(r7["count"]) != 0 or not (r7["expired_offers"] as Array).is_empty() or int(r7["penalty_cr"]) != 0:
		return "nothing should expire on deadline round 7: %s" % str(r7)

	# Round 8: unaccepted offer expires with 0 penalty; active contract on its deadline round stays open.
	var r8: Dictionary = desk.expire_overdue(8)
	if int(r8["count"]) != 0 or int(r8["penalty_cr"]) != 0 or (r8["expired_offers"] as Array) != ["offer_r7"]:
		return "round 8 should prune offer_r7 with zero penalty: %s" % str(r8)
	if desk.available.size() != 0 or desk.active.size() != 1:
		return "round 8 state wrong"

	# Round 9: active contract is now overdue (8 < 9) and incurs 450 CR penalty.
	var r9: Dictionary = desk.expire_overdue(9)
	if int(r9["count"]) != 1 or int(r9["penalty_cr"]) != 450:
		return "round 9 should expire act_r8 for 450 CR penalty: %s" % str(r9)
	if not desk.active.is_empty() or desk.expired_count != 1:
		return "overdue contract was not cleared or counted"
	return "ok"


func test_to_dict_from_dict_json_roundtrip_and_tamper_sanitisation() -> String:
	var desk := Contracts.new()
	desk.post_from_template("luna_ceres_fuel", 4)
	desk.accept_contract(Contracts.make_contract("ORE", 50, "ceres", "earth", 1950, 487, 12, "c_ore"), 4)
	desk.fulfilled_count = 2
	desk.expired_count = 1
	var snap: Dictionary = desk.to_dict()
	var restored: Contracts = Contracts.from_dict(_json(snap))
	if RunSave.canonical(restored.to_dict()) != RunSave.canonical(snap):
		return "JSON roundtrip altered Contracts dict: %s vs %s" % [str(restored.to_dict()), str(snap)]

	# Tampered input: non-dict, bogus commodities, duplicate IDs, > max_active entries, negative counters.
	if not Contracts.from_dict(null).is_empty() or not Contracts.from_dict("corrupt").is_empty():
		return "non-dictionary input must yield empty Contracts"
	var tampered: Contracts = Contracts.from_dict({
		"fulfilled_count": -9,
		"expired_count": -3,
		"next_seq": -10,
		"active": [
			"not_a_dict",
			{"id": "bad_st", "commodity": "ORE", "qty": 20, "origin": "earth", "destination": "earth", "reward_cr": 100, "deadline_round": 5},
			{"id": "dup", "commodity": "ORE", "qty": 30.0, "origin": "ceres", "destination": "earth", "reward_cr": 900.0, "penalty_cr": 200.0, "deadline_round": 10.0},
			{"id": "dup", "commodity": "FUEL", "qty": 25, "origin": "luna", "destination": "mars", "reward_cr": 600, "penalty_cr": 150, "deadline_round": 11},
			{"id": "extra_3", "commodity": "FOOD", "qty": 25, "origin": "earth", "destination": "luna", "reward_cr": 500, "penalty_cr": 125, "deadline_round": 11},
		],
		"available": [
			{"id": "dup", "commodity": "FRAG", "qty": 20, "origin": "ceres", "destination": "earth", "reward_cr": 400, "deadline_round": 9},
			{"id": "ok_offer", "commodity": "FRAG", "qty": 20, "origin": "ceres", "destination": "earth", "reward_cr": 400, "deadline_round": 9},
		],
	})
	if tampered.fulfilled_count != 0 or tampered.expired_count != 0 or tampered.next_seq < 1:
		return "negative counters were not clamped"
	if tampered.active.size() != Contracts.max_active():
		return "active contracts were not clamped to max_active: %d" % tampered.active.size()
	if str(tampered.active[0]["id"]) == str(tampered.active[1]["id"]):
		return "duplicate active contract IDs were not disambiguated"
	if tampered.available.size() != 1 or str(tampered.available[0]["id"]) != "ok_offer":
		return "available offer with colliding active ID was not dropped: %s" % str(tampered.available)
	return "ok"


func test_run_controller_and_run_save_hash_invariance_fulfillment_expiry_and_bankruptcy() -> String:
	var tpr: int = 4
	var bare := RunController.new(null, 216, DoomsdayClock.new(36000, 0, 0, 100), {}, tpr)
	var empty_attached := RunController.new(null, 216, DoomsdayClock.new(36000, 0, 0, 100), {}, tpr)
	empty_attached.attach_contracts()

	var cap_bare: Dictionary = RunSave.capture(bare, StationMarket.new(), Bags.new("t", null, 1))
	var cap_empty: Dictionary = RunSave.capture(empty_attached, StationMarket.new(), Bags.new("t", null, 1))
	if cap_bare.has("contracts") or cap_empty.has("contracts"):
		return "RunSave.capture must omit contracts when null or empty"
	if _hash(bare) != _hash(empty_attached):
		return "attaching empty Contracts changed RunSave.state_hash"

	# Refused accept on bare controller must not allocate contracts.
	if bool(bare.accept_contract("missing")["ok"]) or bare.contracts != null:
		return "failed accept_contract on bare controller must leave contracts null"

	var accepted_ev: Array = []
	var fulfilled_ev: Array = []
	var expired_ev: Array = []
	bare.contract_accepted.connect(func(c: Dictionary): accepted_ev.append(c["id"]))
	bare.contract_fulfilled.connect(func(c: Dictionary, pay: int): fulfilled_ev.append({"id": c["id"], "pay": pay}))
	bare.contract_expired.connect(func(c: Dictionary, pen: int): expired_ev.append({"id": c["id"], "pen": pen}))

	# Accept 2 contracts: one to fulfill at luna, one to let expire with shortfall debt.
	var k_luna: Dictionary = Contracts.make_contract("FOOD", 40, "earth", "luna", 1400, 350, 6, "k_luna")
	var k_late: Dictionary = Contracts.make_contract("ORE", 50, "ceres", "mars", 2000, 1500, 3, "k_late")
	if not bool(bare.accept_contract(k_luna)["ok"]) or not bool(bare.accept_contract(k_late)["ok"]):
		return "controller accept_contract failed"
	if accepted_ev != ["k_luna", "k_late"]:
		return "contract_accepted signals mismatch: %s" % str(accepted_ev)

	# Active contracts appear in RunSave.capture and roundtrip identically through JSON.
	var cap_active: Dictionary = RunSave.capture(bare, StationMarket.new(), Bags.new("t", null, 1))
	if not cap_active.has("contracts"):
		return "RunSave.capture missing contracts key when active"
	var hash_before: String = _hash(bare)
	var restored_res: Dictionary = RunSave.restore(_json(cap_active))
	if not bool(restored_res["ok"]):
		return "RunSave.restore failed: %s" % str(restored_res["error"])
	var restored_rc: RunController = restored_res["controller"]
	if restored_rc.contracts == null or restored_rc.contracts.active.size() != 2 or _hash(restored_rc) != hash_before:
		return "RunSave roundtrip did not preserve contracts and state_hash"

	# Dock at luna with 45 FOOD and fulfill k_luna.
	bare.docked_at = "luna"
	bare.cargo["FOOD"] = 45
	var cr_before_fulfill: int = bare.cr
	var ful_res: Dictionary = bare.fulfill_at_station()
	if int(ful_res["count"]) != 1 or bare.cr != cr_before_fulfill + 1400 or int(bare.cargo.get("FOOD", 0)) != 5:
		return "controller fulfill_at_station failed: %s" % str(ful_res)
	if fulfilled_ev.size() != 1 or fulfilled_ev[0]["id"] != "k_luna" or int(fulfilled_ev[0]["pay"]) != 1400:
		return "contract_fulfilled signal mismatch: %s" % str(fulfilled_ev)

	# Set cr = 600 and step past round 3 (to round 4) so k_late (penalty 1500) expires automatically:
	# 600 CR paid from cash, 900 CR added as shortfall to doomsday.principal_debt.
	bare.cr = 600
	var debt_before: int = bare.doomsday.principal_debt
	var guard: int = 0
	while bare.get_current_round() < 4 and guard < 200:
		bare.sim_clock.paused = false
		bare.advance(bare.sim_clock.tick_delta + 0.0001)
		guard += 1
	if bare.get_current_round() < 4:
		return "clock did not reach round 4"
	if expired_ev.size() != 1 or expired_ev[0]["id"] != "k_late" or int(expired_ev[0]["pen"]) != 1500:
		return "overdue contract did not auto-expire on round advance: %s" % str(expired_ev)
	if bare.cr != 0 or bare.doomsday.principal_debt != debt_before + 900:
		return "shortfall penalty split wrong: cr=%d debt_delta=%d" % [bare.cr, bare.doomsday.principal_debt - debt_before]

	# Accept another contract, go insolvent, file Chapter 11 -> contracts reset for the new corp.
	bare.accept_contract(Contracts.make_contract("FUEL", 30, "luna", "ceres", 1200, 600, 20, "k_ch11"))
	bare.doomsday.add_principal(500000)
	bare.cr = 0
	if bare.file_bankruptcy().is_empty():
		return "expected Chapter 11 filing to succeed"
	if bare.contracts != null and bare.contracts.has_any():
		return "Chapter 11 filing must clear failed corp contracts: %s" % str(bare.contracts.to_dict())
	if RunSave.capture(bare, StationMarket.new(), Bags.new("t", null, 1)).has("contracts"):
		return "after Chapter 11 reset, empty contracts must be omitted from RunSave"
	return "ok"


func test_fleet_view_active_contracts_and_station_offers_board() -> String:
	if not FleetView.active_contracts_of(null).is_empty() or not FleetView.station_offers_of(null).is_empty():
		return "null controller must return empty arrays"
	if not FleetView.station_offers_of(null, "ceres").is_empty() or FleetView.nearest_contract_deadline_of(null) != -1:
		return "null controller station filter or deadline sentinel failed"
	if bool(FleetView.can_accept_contract(null, "any").get("ok", true)):
		return "can_accept_contract(null) must refuse"

	var rc := RunController.new(null, 217, DoomsdayClock.new(36000, 0, 0, 100), {}, 4)
	var hash_before: String = _hash(rc)
	if not FleetView.active_contracts_of(rc).is_empty() or not FleetView.station_offers_of(rc).is_empty():
		return "bare controller without contracts must return empty arrays"
	if rc.contracts != null or _hash(rc) != hash_before:
		return "reading FleetView contracts helpers must not allocate contracts or alter state_hash"

	rc.sim_clock.total_ticks = 2 * rc.ticks_per_round  # round 2
	rc.attach_contracts()
	var o_ceres: Dictionary = rc.contracts.post_from_template("ceres_earth_ore", 2)  # ceres -> earth, lead 8 -> r10
	var o_luna: Dictionary = rc.contracts.post_from_template("luna_mars_fuel", 2)    # luna -> mars, lead 7 -> r9
	if o_ceres.is_empty() or o_luna.is_empty():
		return "failed to seed template offers"

	var all_offers: Array[Dictionary] = FleetView.station_offers_of(rc)
	if all_offers.size() != 2:
		return "unfiltered station_offers_of expected 2 offers, got %d" % all_offers.size()
	if int(all_offers[0].get("rounds_remaining", -1)) != 8 or str(all_offers[0].get("display_name", "")) == "":
		return "offer annotation mismatch: %s" % str(all_offers[0])

	var ceres_offers: Array[Dictionary] = FleetView.station_offers_of(rc, " CERES ")
	if ceres_offers.size() != 1 or str(ceres_offers[0]["id"]) != str(o_ceres["id"]):
		return "ceres station filter mismatch: %s" % str(ceres_offers)
	var mars_offers: Array[Dictionary] = FleetView.station_offers_of(rc, "mars")
	if mars_offers.size() != 1 or str(mars_offers[0]["id"]) != str(o_luna["id"]):
		return "mars destination station filter mismatch: %s" % str(mars_offers)
	if not FleetView.station_offers_of(rc, "jupiter").is_empty():
		return "unknown station must return no offers"

	# Mutating returned snapshots must not mutate underlying Contracts arrays.
	ceres_offers[0]["qty"] = 999999
	if int(rc.contracts.available[0]["qty"]) == 999999:
		return "station_offers_of leaked mutable reference to Contracts.available"

	if not bool(FleetView.can_accept_contract(rc, o_ceres["id"]).get("ok", false)):
		return "can_accept_contract should approve open offer"
	if not bool(rc.accept_contract(o_ceres["id"]).get("ok", false)):
		return "accept_contract failed on open offer"

	if FleetView.station_offers_of(rc).size() != 1:
		return "accepted offer must leave station_offers_of"
	var act: Array[Dictionary] = FleetView.active_contracts_of(rc)
	if act.size() != 1 or str(act[0]["id"]) != str(o_ceres["id"]) or int(act[0]["rounds_remaining"]) != 8:
		return "active_contracts_of mismatch after accept: %s" % str(act)
	if bool(act[0].get("deliverable_now", true)):
		return "contract must not report deliverable_now without required ORE in hold"

	# Docked at earth (destination of ceres_earth_ore) with enough ORE: requires visiting origin (ceres) first (#233/#259).
	rc.docked_at = "earth"
	rc.cargo["ORE"] = int(act[0]["qty_remaining"])
	var act_unvisited: Array[Dictionary] = FleetView.active_contracts_of(rc)
	if bool(act_unvisited[0].get("deliverable_now", true)):
		return "contract must not report deliverable_now before visiting origin: %s" % str(act_unvisited[0])
	rc.contracts.mark_origin_visited("ceres")
	var act_ready: Array[Dictionary] = FleetView.active_contracts_of(rc)
	if not bool(act_ready[0].get("deliverable_now", false)):
		return "contract should report deliverable_now when docked at destination with cargo after visiting origin: %s" % str(act_ready[0])
	act_ready[0]["reward_cr"] = 0
	if int(rc.contracts.active[0]["reward_cr"]) == 0:
		return "active_contracts_of leaked mutable reference to Contracts.active"
	return "ok"


func test_orbital_hud_contract_deadline_telemetry_across_accept_fulfill_and_expiry() -> String:
	var unbound_hud := OrbitalHUD.new()
	var uh: Dictionary = unbound_hud.get_header_telemetry()
	var us: Dictionary = unbound_hud.get_sidebar_telemetry()
	if int(uh.get("active_contracts_count", -1)) != 0 or int(uh.get("nearest_contract_deadline", 0)) != -1:
		return "unbound header contract telemetry wrong: %s" % str(uh)
	if int(us.get("active_contracts_count", -1)) != 0 or int(us.get("nearest_contract_deadline", 0)) != -1:
		return "unbound sidebar contract telemetry wrong: %s" % str(us)

	var tpr: int = 4
	var rc := RunController.new(null, 217, DoomsdayClock.new(36000, 0, 0, 100), {}, tpr)
	var hud := OrbitalHUD.new(rc, "ceres", "ORE")
	if int(hud.get_header_telemetry()["active_contracts_count"]) != 0 or int(hud.get_header_telemetry()["nearest_contract_deadline"]) != -1:
		return "bare controller must report 0 active contracts and -1 deadline"
	if rc.contracts != null:
		return "HUD telemetry read must not allocate rc.contracts"

	# Advance to round 1, post station offer, and accept two contracts with deadlines r9 and r4.
	rc.sim_clock.total_ticks = 1 * tpr
	rc.attach_contracts()
	rc.contracts.post_from_template("ceres_earth_ore", 1)
	if (hud.get_sidebar_telemetry()["station_offers"] as Array).size() != 1:
		return "sidebar at ceres should list ceres_earth_ore offer"
	hud.set_station("luna")
	if not (hud.get_sidebar_telemetry()["station_offers"] as Array).is_empty():
		return "sidebar at luna should filter out ceres->earth offer"

	var c_later: Dictionary = Contracts.make_contract("ORE", 40, "ceres", "earth", 1600, 400, 9, "c_r9")
	var c_urgent: Dictionary = Contracts.make_contract("FOOD", 30, "earth", "luna", 1200, 300, 4, "c_r4")
	if not bool(rc.accept_contract(c_later)["ok"]) or not bool(rc.accept_contract(c_urgent)["ok"]):
		return "failed to accept test contracts"

	var h_r1: Dictionary = hud.get_header_telemetry()
	var s_r1: Dictionary = hud.get_sidebar_telemetry()
	if int(h_r1["active_contracts_count"]) != 2 or int(h_r1["nearest_contract_deadline"]) != 3:
		return "round 1 header expected count=2 nearest=3, got %s" % str(h_r1)
	if int(s_r1["active_contracts_count"]) != 2 or int(s_r1["nearest_contract_deadline"]) != 3:
		return "round 1 sidebar expected count=2 nearest=3, got %s" % str(s_r1)

	# Advance to round 4 (exact deadline round of c_r4): 0 rounds remaining (not -1!).
	while rc.get_current_round() < 4:
		rc.sim_clock.paused = false
		rc.advance(rc.sim_clock.tick_delta + 0.0001)
	var h_r4: Dictionary = hud.get_header_telemetry()
	if int(h_r4["active_contracts_count"]) != 2 or int(h_r4["nearest_contract_deadline"]) != 0:
		return "on deadline round 4 expected count=2 nearest=0, got %s" % str(h_r4)

	# Fulfill c_r4 at luna: nearest deadline jumps to c_r9 (9 - 4 = 5 rounds remaining).
	rc.docked_at = "luna"
	rc.cargo["FOOD"] = 30
	if int(rc.fulfill_at_station()["count"]) != 1:
		return "expected c_r4 fulfillment at luna"
	var h_post_fulfill: Dictionary = hud.get_header_telemetry()
	if int(h_post_fulfill["active_contracts_count"]) != 1 or int(h_post_fulfill["nearest_contract_deadline"]) != 5:
		return "after fulfilling urgent contract expected count=1 nearest=5, got %s" % str(h_post_fulfill)

	# Accept a tight contract due at round 5 and step to round 6 so it expires overdue.
	var c_exp: Dictionary = Contracts.make_contract("FUEL", 25, "luna", "mars", 900, 225, 5, "c_r5")
	if not bool(rc.accept_contract(c_exp)["ok"]):
		return "failed to accept c_r5"
	if int(hud.get_header_telemetry()["nearest_contract_deadline"]) != 1:
		return "at round 4 with c_r5 expected nearest=1"
	while rc.get_current_round() < 6:
		rc.sim_clock.paused = false
		rc.advance(rc.sim_clock.tick_delta + 0.0001)
	var h_r6: Dictionary = hud.get_header_telemetry()
	if int(h_r6["active_contracts_count"]) != 1 or int(h_r6["nearest_contract_deadline"]) != 3:
		return "at round 6 after c_r5 expiry expected count=1 nearest=3 (9-6), got %s" % str(h_r6)

	# Fulfill final contract c_r9 at earth after visiting its origin (ceres) -> telemetry returns to count=0, nearest=-1.
	rc.docked_at = "earth"
	rc.cargo["ORE"] = 40
	if int(rc.fulfill_at_station()["count"]) != 0:
		return "c_r9 must not fulfill at earth before visiting ceres"
	rc.contracts.mark_origin_visited("ceres")
	if int(rc.fulfill_at_station()["count"]) != 1:
		return "expected c_r9 fulfillment at earth after visiting ceres"
	var h_done: Dictionary = hud.get_header_telemetry()
	var s_done: Dictionary = hud.get_sidebar_telemetry()
	if int(h_done["active_contracts_count"]) != 0 or int(h_done["nearest_contract_deadline"]) != -1:
		return "after all contracts cleared header expected count=0 nearest=-1, got %s" % str(h_done)
	if int(s_done["active_contracts_count"]) != 0 or int(s_done["nearest_contract_deadline"]) != -1:
		return "after all contracts cleared sidebar expected count=0 nearest=-1, got %s" % str(s_done)
	if JSON.stringify(hud.to_dict()) == "":
		return "hud.to_dict() failed JSON serialization"
	return "ok"


func test_same_round_dual_lapse_escalates_second_penalty_to_50_percent() -> String:
	var desk := Contracts.new()
	var c1: Dictionary = Contracts.make_contract("ORE", 40, "ceres", "earth", 1000, 250, 5, "lapse_1")
	var c2: Dictionary = Contracts.make_contract("FOOD", 30, "earth", "luna", 1000, 250, 5, "lapse_2")
	if not bool(desk.accept_contract(c1, 1)["ok"]) or not bool(desk.accept_contract(c2, 1)["ok"]):
		return "failed to accept dual contracts"
	var res: Dictionary = desk.expire_overdue(6)
	if int(res["count"]) != 2 or desk.expired_count != 2:
		return "expected 2 expired contracts and expired_count=2, got %s count=%d" % [str(res), desk.expired_count]
	var exp_list: Array = res["expired"]
	if int(exp_list[0]["penalty_cr"]) != 250 or int(exp_list[1]["penalty_cr"]) != 500 or int(res["penalty_cr"]) != 750:
		return "expected 1st lapse 250 (25%%), 2nd lapse 500 (50%%), total 750; got %s" % str(res)

	# Verify RunController charges and emits the escalated penalties too.
	var rc := RunController.new(null, 223, DoomsdayClock.new(36000, 0, 0, 0), {}, 4)
	rc.cr = 2000
	var events: Array = []
	rc.contract_expired.connect(func(c: Dictionary, pen: int): events.append({"id": c["id"], "pen": pen}))
	rc.accept_contract(Contracts.make_contract("ORE", 40, "ceres", "earth", 1000, 250, 5, "rc_l1"))
	rc.accept_contract(Contracts.make_contract("FOOD", 30, "earth", "luna", 1000, 250, 5, "rc_l2"))
	var rc_res: Dictionary = rc.expire_overdue_contracts(6)
	if int(rc_res["penalty_cr"]) != 750 or rc.cr != 1250:
		return "RunController dual lapse penalty mismatch: res=%s cr=%d" % [str(rc_res), rc.cr]
	if events.size() != 2 or int(events[0]["pen"]) != 250 or int(events[1]["pen"]) != 500:
		return "contract_expired signal penalties mismatch: %s" % str(events)
	return "ok"


func test_zero_travel_origin_provenance_blocks_instant_arbitrage() -> String:
	var rc := RunController.new(null, 233, DoomsdayClock.new(36000, 0, 0, 0), {}, 4)
	rc.docked_at = "earth"
	rc.cr = 10000
	rc.cargo = {"ORE": 50}
	var k_arb: Dictionary = Contracts.make_contract("ORE", 40, "ceres", "earth", 2000, 500, 20, "k_arb")
	var acc: Dictionary = rc.accept_contract(k_arb)
	if not bool(acc.get("ok", false)) or bool(acc["contract"].get("origin_visited", false)):
		return "contract accepted at destination must start with origin_visited=false: %s" % str(acc)

	# Instant zero-travel fulfillment at destination must fail without consuming cargo or paying CR.
	var blocked: Dictionary = rc.fulfill_at_station()
	if int(blocked["count"]) != 0 or int(blocked["reward_cr"]) != 0 or int(rc.cargo.get("ORE", 0)) != 50 or rc.cr != 10000:
		return "zero-travel fulfillment exploited destination arbitrage: %s cr=%d cargo=%s" % [str(blocked), rc.cr, str(rc.cargo)]

	# Save/restore must keep origin_visited=false.
	var cap1: Dictionary = RunSave.capture(rc, StationMarket.new(), Bags.new("t", null, 1))
	var res1: Dictionary = RunSave.restore(_json(cap1))
	if not bool(res1["ok"]):
		return "restore failed: %s" % str(res1["error"])
	var rc1: RunController = res1["controller"]
	if bool(rc1.contracts.get_active("k_arb").get("origin_visited", false)):
		return "save/restore forged origin_visited=true"
	if int(rc1.fulfill_at_station()["count"]) != 0:
		return "restored unvisited contract fulfilled at destination"

	# Depart to origin (ceres) and arrive -> _arrive() marks origin_visited=true.
	if not bool(rc1.depart("ceres")["ok"]):
		return "depart to ceres failed"
	rc1._arrive()
	if not bool(rc1.contracts.get_active("k_arb").get("origin_visited", false)):
		return "arriving at origin did not mark origin_visited=true"

	# Save/restore must preserve origin_visited=true.
	var cap2: Dictionary = RunSave.capture(rc1, StationMarket.new(), Bags.new("t", null, 1))
	var res2: Dictionary = RunSave.restore(_json(cap2))
	if not bool(res2["ok"]):
		return "restore after origin visit failed: %s" % str(res2["error"])
	var rc2: RunController = res2["controller"]
	if not bool(rc2.contracts.get_active("k_arb").get("origin_visited", false)):
		return "save/restore dropped origin_visited=true"

	# Return to destination (earth) and fulfill cleanly.
	if not bool(rc2.depart("earth")["ok"]):
		return "depart to earth failed"
	rc2._arrive()
	var cr_before: int = rc2.cr
	var ok_ful: Dictionary = rc2.fulfill_at_station()
	if int(ok_ful["count"]) != 1 or int(ok_ful["reward_cr"]) != 2000 or rc2.cr != cr_before + 2000 or int(rc2.cargo.get("ORE", 0)) != 10:
		return "legitimate round-trip fulfillment failed: %s" % str(ok_ful)

	# Direct unit test: accepting at origin allows immediate fulfillment on arrival at destination.
	var desk := Contracts.new()
	var k_legit: Dictionary = Contracts.make_contract("FOOD", 20, "earth", "luna", 1000, 250, 10, "k_legit")
	var acc_orig: Dictionary = desk.accept_contract(k_legit, 0, false, "earth")
	if not bool(acc_orig["contract"].get("origin_visited", false)):
		return "contract accepted at origin must have origin_visited=true"
	var h: Dictionary = {"FOOD": 20}
	var leg_res: Dictionary = desk.fulfill_at_station("luna", h, 2)
	if int(leg_res["count"]) != 1 or int(leg_res["reward_cr"]) != 1000 or not h.is_empty():
		return "origin-accepted contract failed fulfillment at destination: %s" % str(leg_res)
	return "ok"


func test_fulfill_at_station_charges_audit_fee_and_respects_audit_cap() -> String:
	var rc := RunController.new(null, 259, DoomsdayClock.new(36000, 0, 0, 0), {}, 4)
	rc.crisis_deck = CrisisDeck.new(259)
	rc.crisis_deck.inject(
		{"id": "audit_contract", "kind": "audit", "tier": "early", "name": "Audit", "duration_rounds": [5, 5], "effects": {}},
		1, "earth", "", CrisisDeck.ORIGIN_RANDOM, {"fee_bps": 1000, "trade_cap_qty": 30}
	)
	rc.docked_at = "earth"
	rc.cr = 1000
	rc.cargo = {"ORE": 50}
	var fulfilled_events: Array = []
	rc.contract_fulfilled.connect(func(c: Dictionary, pay: int): fulfilled_events.append({"id": c["id"], "pay": pay}))

	# 1. Contract needing 40 ORE exceeds audit cap 30 -> full-only must refuse cleanly.
	var k_big: Dictionary = Contracts.make_contract("ORE", 40, "ceres", "earth", 2000, 500, 10, "k_big")
	rc.accept_contract(k_big)
	rc.contracts.mark_origin_visited("ceres")
	var blocked: Dictionary = rc.fulfill_at_station("earth", false)
	if int(blocked["count"]) != 0 or rc.cr != 1000 or int(rc.cargo.get("ORE", 0)) != 50 or rc.audit_units_traded != 0:
		return "capped full-only contract should refuse: %s cr=%d audit=%d" % [str(blocked), rc.cr, rc.audit_units_traded]

	# 2. With allow_partial=true, delivers exactly 30 ORE (audit cap), charges 10% fee on 1500 -> net 1350.
	var part: Dictionary = rc.fulfill_at_station("earth", true)
	if int(part["reward_cr"]) != 1350 or int(part.get("fee_cr", 0)) != 150 or rc.cr != 2350:
		return "expected partial payout 1350 (fee 150), got %s cr=%d" % [str(part), rc.cr]
	if int(rc.cargo.get("ORE", 0)) != 20 or rc.audit_units_traded != 30 or rc.audit_units_remaining() != 0:
		return "expected 20 ORE left and 30 audit units traded, got cargo=%s traded=%d" % [str(rc.cargo), rc.audit_units_traded]

	# 3. Exhausted audit cap blocks subsequent fulfillment until next round.
	var k_small: Dictionary = Contracts.make_contract("ORE", 10, "ceres", "earth", 500, 100, 10, "k_small")
	rc.accept_contract(k_small)
	rc.contracts.mark_origin_visited("ceres")
	var exhausted: Dictionary = rc.fulfill_at_station("earth", true)
	if int(exhausted["count"]) != 0 or int(exhausted["reward_cr"]) != 0 or rc.cr != 2350 or int(rc.cargo.get("ORE", 0)) != 20:
		return "exhausted audit cap allowed extra delivery: %s cr=%d" % [str(exhausted), rc.cr]

	# 4. Next round resets audit_units_traded; fee still applies on gross payout 500 -> net 450.
	rc.audit_units_traded = 0
	var next_res: Dictionary = rc.fulfill_at_station("earth", true)
	if int(next_res["count"]) != 2 or int(next_res["fee_cr"]) != 100 or int(next_res["reward_cr"]) != 900 or rc.cr != 3250:
		return "expected both remaining 10-ORE deliveries for gross 1000 / fee 100 / net 900, got %s cr=%d" % [str(next_res), rc.cr]
	if rc.audit_units_traded != 20 or rc.cargo.has("ORE"):
		return "expected 20 audit units traded and ORE erased: traded=%d cargo=%s" % [rc.audit_units_traded, str(rc.cargo)]
	if fulfilled_events.size() != 2 or int(fulfilled_events[0]["pay"]) != 450 or int(fulfilled_events[1]["pay"]) != 450:
		return "contract_fulfilled signals should emit net payouts (450 each): %s" % str(fulfilled_events)
	return "ok"


func test_synodic_flash_contracts_on_alignment_window_openings() -> String:
	# Verify opening_alignment_windows matches Transit.ALIGNMENT_WINDOWS offsets exactly:
	# earth_mars opens at r=4,12 (period 8, offset 4); mars_ceres at r=5 (period 10, offset 5); earth_ceres at r=6 (period 12, offset 6).
	if not Contracts.opening_alignment_windows(0).is_empty() or not Contracts.opening_alignment_windows(3).is_empty():
		return "no alignment windows should open at rounds 0 or 3"
	var w4: Array[Dictionary] = Contracts.opening_alignment_windows(4)
	if w4.size() != 1 or str(w4[0]["corridor_id"]) != "earth_mars":
		return "expected earth_mars opening at round 4, got %s" % str(w4)
	if not Contracts.opening_alignment_windows(5).size() == 1 or str(Contracts.opening_alignment_windows(5)[0]["corridor_id"]) != "mars_ceres":
		return "expected mars_ceres opening at round 5"
	if not Contracts.opening_alignment_windows(6).size() == 1 or str(Contracts.opening_alignment_windows(6)[0]["corridor_id"]) != "earth_ceres":
		return "expected earth_ceres opening at round 6"
	if not Contracts.opening_alignment_windows(7).is_empty():
		return "continuation round 7 must not re-open earth_ceres"

	var a := Contracts.new()
	var b := Contracts.new()
	var f4a: Array[Dictionary] = a.post_flash_offers(4, 235)
	var f4b: Array[Dictionary] = b.post_flash_offers(4, 235)
	if f4a.size() != 1 or RunSave.canonical(f4a) != RunSave.canonical(f4b):
		return "flash offer generation not deterministic at round 4: %s" % str(f4a)
	var fl: Dictionary = f4a[0]
	if str(fl.get("lot_type", "")) != Contracts.LOT_FLASH or not bool(fl.get("flash", false)):
		return "flash offer missing LOT_FLASH / flash flag: %s" % str(fl)
	if str(fl.get("corridor_id", "")) != "earth_mars":
		return "flash offer corridor_id wrong: %s" % str(fl)
	var base_px: float = float(Transit.BASE_PRICES[str(fl["destination"])][str(fl["commodity"])])
	var expected_unit: int = maxi(1, Transit.py_round(base_px * float(Contracts.FLASH_PREMIUM_BPS) / float(Contracts.BPS)))
	if int(fl["reward_cr"]) != int(fl["qty"]) * expected_unit:
		return "flash offer premium reward mismatch: %s" % str(fl)

	# JSON roundtrip preserves flash fields; standard contract omits them.
	var std_c: Dictionary = Contracts.make_contract("ORE", 20, "ceres", "earth", 700, 175, 10, "std_1")
	if std_c.has("flash") or std_c.has("corridor_id"):
		return "standard contract must omit flash/corridor_id"
	var rt: Contracts = Contracts.from_dict(_json(a.to_dict()))
	if RunSave.canonical(rt.to_dict()) != RunSave.canonical(a.to_dict()):
		return "flash offer did not survive JSON roundtrip: %s" % str(rt.to_dict())

	# RunController auto-posts Synodic Flash-Contract when round 4 opens earth_mars corridor.
	var rc := RunController.new(null, 235, DoomsdayClock.new(36000, 0, 0, 0), {}, 4)
	rc.attach_contracts(true)
	var guard: int = 0
	while rc.get_current_round() < 4 and guard < 100:
		rc.sim_clock.paused = false
		rc.advance(rc.sim_clock.tick_delta + 0.0001)
		guard += 1
	var found_flash: bool = false
	for o in rc.contracts.available:
		if str(o.get("lot_type", "")) == Contracts.LOT_FLASH and str(o.get("corridor_id", "")) == "earth_mars":
			found_flash = true
	if not found_flash:
		return "RunController did not auto-post earth_mars flash offer at round 4: %s" % str(rc.contracts.available)
	return "ok"


func test_generate_offer_ev_floor_covers_fuel_toll_and_margin() -> String:
	# Verify route_ev_floor directly on historically negative-EV routes (e.g. ceres -> mars FRAG x25).
	for case_row in [
		["ceres", "mars", "FRAG", 25],
		["ceres", "mars", "ORE", 25],
		["ceres", "luna", "FRAG", 25],
		["mars", "earth", "MACHINERY", 25],
	]:
		var o: String = str(case_row[0])
		var d: String = str(case_row[1])
		var cm: String = str(case_row[2])
		var q: int = int(case_row[3])
		var floor_cr: int = Contracts.route_ev_floor(o, d, cm, q)
		var buy_cost: int = int(ceil(float(Transit.BASE_PRICES[o][cm]) * float(q)))
		var rt = Transit.get_route(o, d, 0)
		var fuel_cost: int = int(ceil(float(Transit.BASE_PRICES[o]["FUEL"]) * float(rt["fuel"])))
		var toll_cr: int = Transit.calculate_toll(o, d)
		if floor_cr < buy_cost + fuel_cost + toll_cr + Contracts.min_margin_cr():
			return "route_ev_floor too low for %s->%s %s x%d: %d < %d" % [o, d, cm, q, floor_cr, buy_cost + fuel_cost + toll_cr + Contracts.min_margin_cr()]

	# Sweep generated offers across many seeds/rounds: every single offer must clear route_ev_floor.
	var checked: int = 0
	for sd in range(1, 21):
		var desk := Contracts.new()
		for rnd in [0, 4, 8, 12]:
			var off: Dictionary = desk.generate_offer(sd, rnd)
			var orig: String = str(off["origin"])
			var dest: String = str(off["destination"])
			var comm: String = str(off["commodity"])
			var qty: int = int(off["qty"])
			var reward: int = int(off["reward_cr"])
			var ev_floor: int = Contracts.route_ev_floor(orig, dest, comm, qty)
			if reward < ev_floor:
				return "seed %d r%d generated below-floor offer %s->%s %s x%d reward=%d floor=%d" % [sd, rnd, orig, dest, comm, qty, reward, ev_floor]
			var buy_c: float = float(Transit.BASE_PRICES[orig][comm]) * float(qty)
			var route = Transit.get_route(orig, dest, 0)
			var fuel_c: float = float(Transit.BASE_PRICES[orig]["FUEL"]) * float(route["fuel"])
			var toll_c: int = Transit.calculate_toll(orig, dest)
			if float(reward) <= buy_c + fuel_c + float(toll_c):
				return "seed %d r%d generated non-positive EV offer: %s" % [sd, rnd, str(off)]
			if int(off["penalty_cr"]) != Contracts.penalty_for_reward(reward, 0):
				return "generated offer penalty out of sync with floored reward: %s" % str(off)
			checked += 1
	if checked != 80:
		return "expected 80 generated offers checked, got %d" % checked
	return "ok"


func test_accept_contract_refreshes_deadline_from_accepted_round() -> String:
	var desk := Contracts.new()
	var offer: Dictionary = desk.post_offer(
		Contracts.make_contract("ORE", 40, "ceres", "earth", 1800, 450, 10, "board_r4", 4),
		4
	)
	# Accept at round 9 (5 rounds after posting on round 4; promised lead is 6 rounds).
	var acc: Dictionary = desk.accept_contract(str(offer["id"]), 9, false, "ceres")
	if not bool(acc.get("ok", false)):
		return "failed to accept board offer at round 9: %s" % str(acc)
	var c_act: Dictionary = acc["contract"]
	if int(c_act["accepted_round"]) != 9 or int(c_act["deadline_round"]) != 15:
		return "expected deadline_round refreshed to 15 (9 + 6) at accepted_round 9, got %s" % str(c_act)

	# Direct dict with explicit posted_round > 0 also refreshes lead from accepted_round.
	var explicit: Dictionary = Contracts.make_contract("FOOD", 30, "earth", "luna", 1200, 300, 8, "exp_r2", 2)
	var acc2: Dictionary = desk.accept_contract(explicit, 5, false, "earth")
	if not bool(acc2.get("ok", false)) or int(acc2["contract"]["deadline_round"]) != 11:
		return "expected explicit posted_round=2 deadline=8 accepted at r5 to refresh to 11, got %s" % str(acc2)
	return "ok"


func test_partial_delivery_enforces_minimum_remaining_penalty_floor() -> String:
	var desk := Contracts.new()
	# Oversized contract: 120 units, reward 3600, penalty 900. Delivering 119 leaves 1 unit.
	var big: Dictionary = Contracts.make_contract("MACHINERY", 120, "mars", "luna", 3600, 900, 15, "p_big", 0, Contracts.LOT_OVERSIZED)
	desk.accept_contract(big, 0, false, "mars")
	var hold1: Dictionary = {"MACHINERY": 119}
	var res1: Dictionary = desk.fulfill_at_station("luna", hold1, 3, true)
	if (res1["partial"] as Array).size() != 1 or int(desk.active[0]["qty_remaining"]) != 1:
		return "expected 1 unit remaining after 119/120 partial delivery: %s" % str(desk.active)
	var rem_pen_big: int = int(desk.active[0]["penalty_cr"])
	if rem_pen_big != 225:
		return "expected 25%% penalty floor (225 CR) on 119/120 partial delivery, got %d" % rem_pen_big

	# Small-penalty contract: penalty 100, deliver 99/100 -> clamped to min_partial_penalty_cr (50 CR).
	var small_pen: Dictionary = Contracts.make_contract("ORE", 100, "ceres", "earth", 2000, 100, 15, "p_small", 0, Contracts.LOT_OVERSIZED)
	desk.accept_contract(small_pen, 0, false, "ceres")
	var hold2: Dictionary = {"ORE": 99}
	desk.fulfill_at_station("earth", hold2, 3, true)
	var rem_pen_small: int = int(desk.active[1]["penalty_cr"])
	if rem_pen_small != Contracts.min_partial_penalty_cr():
		return "expected min_partial_penalty_cr (%d) floor on 99/100 partial delivery, got %d" % [Contracts.min_partial_penalty_cr(), rem_pen_small]

	# Zero-penalty contract stays zero.
	var desk0 := Contracts.new()
	desk0.accept_contract(Contracts.make_contract("FUEL", 10, "luna", "mars", 500, 0, 10, "p_zero"), 0, false, "luna")
	var hold0: Dictionary = {"FUEL": 9}
	desk0.fulfill_at_station("mars", hold0, 2, true)
	if int(desk0.active[0]["penalty_cr"]) != 0:
		return "zero-penalty contract must remain 0 after partial delivery"
	return "ok"


func test_fulfilled_count_streak_reward_bonus() -> String:
	var expected_bps: Array[int] = [0, 0, 0, 500, 1000, 1500, 2000, 2500, 2500]
	for i in expected_bps.size():
		if Contracts.streak_bonus_bps(i) != expected_bps[i]:
			return "streak_bonus_bps(%d) expected %d, got %d" % [i, expected_bps[i], Contracts.streak_bonus_bps(i)]

	var desk := Contracts.new()
	var payouts: Array[int] = []
	var bonuses: Array[int] = []
	for i in range(1, 5):
		var cid: String = "streak_%d" % i
		desk.accept_contract(Contracts.make_contract("ORE", 10, "ceres", "earth", 1000, 250, 10, cid), 0, false, "ceres")
		var hold: Dictionary = {"ORE": 10}
		var res: Dictionary = desk.fulfill_at_station("earth", hold, 2)
		payouts.append(int(res["reward_cr"]))
		bonuses.append(int(res.get("streak_bonus_cr", -1)))
	# #1: 1000 (+0), #2: 1000 (+0), #3: 1050 (+50), #4: 1100 (+100).
	if payouts != [1000, 1000, 1050, 1100] or bonuses != [0, 0, 50, 100]:
		return "streak payouts/bonuses mismatch: payouts=%s bonuses=%s" % [str(payouts), str(bonuses)]

	# Verify RunController credits the streak bonus on the 3rd fulfillment.
	var rc := RunController.new(null, 250, DoomsdayClock.new(36000, 0, 0, 0), {}, 4)
	rc.attach_contracts()
	rc.contracts.fulfilled_count = 2
	rc.docked_at = "earth"
	rc.cargo["ORE"] = 10
	var cr0: int = rc.cr
	rc.accept_contract(Contracts.make_contract("ORE", 10, "ceres", "earth", 1000, 250, 10, "rc_s3"))
	rc.contracts.mark_origin_visited("ceres")
	var rc_res: Dictionary = rc.fulfill_at_station("earth")
	if int(rc_res["reward_cr"]) != 1050 or int(rc_res.get("streak_bonus_cr", 0)) != 50 or rc.cr != cr0 + 1050:
		return "RunController did not credit 3rd-contract streak bonus: %s cr=%d (base %d)" % [str(rc_res), rc.cr, cr0]
	return "ok"


func test_contracts_schema_delegation_parity() -> String:
	ContractsSchema.reset_cache()
	if RunSave.canonical(ContractsSchema.load_data()) != RunSave.canonical(Contracts.load_data()):
		return "load_data diverged between ContractsSchema and Contracts"
	if ContractsSchema.ids() != Contracts.ids():
		return "ids diverged between ContractsSchema and Contracts"
	if RunSave.canonical(ContractsSchema.catalog()) != RunSave.canonical(Contracts.catalog()):
		return "catalog diverged between ContractsSchema and Contracts"
	if ContractsSchema.route_ev_floor("ceres", "mars", "FRAG", 25) != Contracts.route_ev_floor("ceres", "mars", "FRAG", 25):
		return "route_ev_floor diverged"
	var a: Dictionary = ContractsSchema.make_contract("ORE", 30, "ceres", "earth", 1500, 375, 10, "schema_k", 1)
	var b: Dictionary = Contracts.make_contract("ORE", 30, "ceres", "earth", 1500, 375, 10, "schema_k", 1)
	if RunSave.canonical(a) != RunSave.canonical(b):
		return "make_contract diverged"
	if RunSave.canonical(ContractsSchema.serialize_entry(a, ContractsSchema.STATUS_ACTIVE)) != RunSave.canonical(ContractsSchema.serialize_entry(b, Contracts.STATUS_ACTIVE)):
		return "serialize_entry status constant mismatch"
	var bounds: Vector2i = ContractsSchema.pair_bounds({"q": [18, 9]}, "q", 1, 2)
	if bounds != Vector2i(9, 18):
		return "pair_bounds failed to order endpoints: %s" % str(bounds)
	return "ok"


func test_run_contracts_module_delegation_parity() -> String:
	var rc := RunController.new(null, 280, DoomsdayClock.new(36000, 0, 0, 0), {}, 4)
	rc.cr = 1000
	rc.docked_at = "ceres"
	var accepted: Array = []
	var fulfilled: Array = []
	var expired: Array = []
	rc.contract_accepted.connect(func(c: Dictionary): accepted.append(str(c["id"])))
	rc.contract_fulfilled.connect(func(c: Dictionary, pay: int): fulfilled.append([str(c["id"]), pay]))
	rc.contract_expired.connect(func(c: Dictionary, pen: int): expired.append([str(c["id"]), pen]))

	var c_ok: Dictionary = Contracts.make_contract("ORE", 20, "ceres", "earth", 1200, 300, 8, "rc_mod_ok")
	var c_late: Dictionary = Contracts.make_contract("FUEL", 15, "luna", "mars", 800, 600, 3, "rc_mod_late")
	if not bool(RunContracts.accept_contract(rc, c_ok)["ok"]):
		return "RunContracts.accept_contract failed for c_ok"
	if not bool(rc.accept_contract(c_late)["ok"]):
		return "RunController.accept_contract delegation failed for c_late"
	if accepted != ["rc_mod_ok", "rc_mod_late"]:
		return "accepted signal mismatch: %s" % str(accepted)

	rc.docked_at = "earth"
	rc.cargo["ORE"] = 20
	var ful: Dictionary = RunContracts.fulfill_at_station(rc, "earth", false)
	if int(ful["count"]) != 1 or int(ful["reward_cr"]) != 1200 or rc.cr != 2200 or rc.cargo.has("ORE"):
		return "RunContracts.fulfill_at_station mismatch: %s cr=%d cargo=%s" % [str(ful), rc.cr, str(rc.cargo)]
	if fulfilled.size() != 1 or str(fulfilled[0][0]) != "rc_mod_ok" or int(fulfilled[0][1]) != 1200:
		return "contract_fulfilled signal mismatch: %s" % str(fulfilled)

	rc.cr = 200
	var exp: Dictionary = RunContracts.expire_overdue_contracts(rc, 4)
	if int(exp["count"]) != 1 or int(exp["paid_cr"]) != 200 or int(exp["shortfall_cr"]) != 400:
		return "RunContracts.expire_overdue_contracts mismatch: %s" % str(exp)
	if rc.cr != 0 or rc.doomsday.principal_debt != 400 or expired.size() != 1:
		return "expiry cash/debt/signal mismatch: cr=%d debt=%d exp=%s" % [rc.cr, rc.doomsday.principal_debt, str(expired)]
	return "ok"


func test_generate_flash_offer_profitable_corridors_and_reachable_deadlines() -> String:
	var checked: int = 0
	for w in Transit.ALIGNMENT_WINDOWS:
		var corr_id: String = str(w.get("corridor_id", ""))
		var offsets: Array = w.get("window_offsets", [])
		var win_len: int = offsets.size()
		var open_rnd: int = int(offsets[0]) if not offsets.is_empty() else 4
		for sd in range(1, 31):
			var desk_a := Contracts.new()
			var desk_b := Contracts.new()
			var off: Dictionary = desk_a.generate_flash_offer(w, sd, open_rnd)
			var off_b: Dictionary = desk_b.generate_flash_offer(w, sd, open_rnd)
			if off.is_empty():
				return "corridor %s seed %d returned empty flash offer" % [corr_id, sd]
			if RunSave.canonical(off) != RunSave.canonical(off_b):
				return "corridor %s seed %d flash offer not deterministic" % [corr_id, sd]
			var orig: String = str(off["origin"])
			var dest: String = str(off["destination"])
			var comm: String = str(off["commodity"])
			var qty: int = int(off["qty"])
			var reward: int = int(off["reward_cr"])
			var orig_px: float = float(Transit.BASE_PRICES[orig][comm])
			var dest_px: float = float(Transit.BASE_PRICES[dest][comm])
			var unit_px: int = maxi(1, Transit.py_round(dest_px * float(Contracts.FLASH_PREMIUM_BPS) / float(Contracts.BPS)))
			if reward != qty * unit_px:
				return "corridor %s seed %d reward mismatch: %s" % [corr_id, sd, str(off)]
			if float(unit_px) <= orig_px:
				return "corridor %s seed %d emitted non-positive spread %s->%s %s: unit=%d orig=%.1f" % [corr_id, sd, orig, dest, comm, unit_px, orig_px]
			var rt = Transit.get_route(orig, dest, 0)
			if rt == null:
				return "corridor %s seed %d invalid route %s->%s" % [corr_id, sd, orig, dest]
			var base_rounds: int = int(rt["rounds"])
			var fuel_cost: int = int(ceil(float(Transit.BASE_PRICES[orig]["FUEL"]) * float(rt["fuel"])))
			var toll_cr: int = Transit.calculate_toll(orig, dest)
			var min_gross_spread: float = (float(unit_px) - orig_px) * float(Contracts.FLASH_QTY_LO)
			if min_gross_spread <= float(fuel_cost + toll_cr):
				return "corridor %s seed %d flash spread %.1f did not clear fuel+toll %d (%s->%s %s)" % [corr_id, sd, min_gross_spread, fuel_cost + toll_cr, orig, dest, comm]
			var expected_lead: int = maxi(4, win_len + 3) if base_rounds >= 3 else maxi(3, win_len + 2)
			var actual_lead: int = int(off["deadline_round"]) - int(off["posted_round"])
			if actual_lead != expected_lead:
				return "corridor %s seed %d lead_rounds expected %d got %d (base_rounds=%d win_len=%d)" % [corr_id, sd, expected_lead, actual_lead, base_rounds, win_len]
			if int(off["deadline_round"]) < open_rnd + base_rounds + 2:
				return "corridor %s seed %d deadline %d unreachable for off-origin %d-round route" % [corr_id, sd, int(off["deadline_round"]), base_rounds]
			checked += 1
	if checked != Transit.ALIGNMENT_WINDOWS.size() * 30:
		return "expected %d flash offers checked, got %d" % [Transit.ALIGNMENT_WINDOWS.size() * 30, checked]

	# Verify minimum deadline floors for short window_offsets on both corridor tiers.
	var d_short := Contracts.new()
	var short_deep: Dictionary = d_short.generate_flash_offer(
		{"corridor_id": "deep_test", "routes": [["earth", "ceres"]], "window_offsets": [0]},
		1, 6
	)
	if int(short_deep["deadline_round"]) - int(short_deep["posted_round"]) != 4:
		return "expected 3-round corridor with 1-round window to get lead_rounds=4, got %s" % str(short_deep)
	var short_inner: Dictionary = d_short.generate_flash_offer(
		{"corridor_id": "inner_test", "routes": [["earth", "mars"]], "window_offsets": [0]},
		1, 4
	)
	if int(short_inner["deadline_round"]) - int(short_inner["posted_round"]) != 3:
		return "expected 2-round corridor with 1-round window to get lead_rounds=3, got %s" % str(short_inner)

	# Empty or invalid-only routes must return {} without crashing.
	if not d_short.generate_flash_offer({"corridor_id": "empty", "routes": []}, 1, 4).is_empty():
		return "empty routes must return {}"
	if not d_short.generate_flash_offer({"corridor_id": "bad", "routes": [["earth", "earth"], ["pluto", "earth"]]}, 1, 4).is_empty():
		return "invalid-only routes must return {}"
	return "ok"


func test_accept_contract_preserves_flash_deadline_round() -> String:
	var desk := Contracts.new()
	var flash_offer: Dictionary = desk.post_offer(
		Contracts.make_contract("ORE", 30, "earth", "mars", 1500, 375, 9, "flash_r4", 4, Contracts.LOT_FLASH),
		4
	)
	var acc_flash: Dictionary = desk.accept_contract(str(flash_offer["id"]), 7, false, "earth")
	if not bool(acc_flash.get("ok", false)):
		return "failed to accept flash offer at round 7: %s" % str(acc_flash)
	if int(acc_flash["contract"]["deadline_round"]) != 9:
		return "flash contract deadline_round was extended past alignment window: got %d, want 9" % int(acc_flash["contract"]["deadline_round"])

	var direct_flash: Dictionary = Contracts.make_contract("FOOD", 20, "mars", "ceres", 1200, 300, 9, "flash_dir", 4, Contracts.LOT_FLASH)
	var acc_dir: Dictionary = desk.accept_contract(direct_flash, 7, false, "mars")
	if not bool(acc_dir.get("ok", false)) or int(acc_dir["contract"]["deadline_round"]) != 9:
		return "direct flash dict deadline_round was extended: %s" % str(acc_dir)

	var std_desk := Contracts.new()
	var std_offer: Dictionary = std_desk.post_offer(
		Contracts.make_contract("FUEL", 25, "luna", "mars", 1000, 250, 9, "std_r4", 4, Contracts.LOT_STANDARD),
		4
	)
	var acc_std: Dictionary = std_desk.accept_contract(str(std_offer["id"]), 7, false, "luna")
	if not bool(acc_std.get("ok", false)) or int(acc_std["contract"]["deadline_round"]) != 12:
		return "standard contract deadline_round should still refresh from accepted_round (7+5=12): %s" % str(acc_std)
	return "ok"


func test_fulfill_at_station_audited_propagates_streak_bonus_cr() -> String:
	var rc := RunController.new(null, 277, DoomsdayClock.new(36000, 0, 0, 0), {}, 4)
	# Empty path must include streak_bonus_cr: 0.
	var empty_res: Dictionary = rc.fulfill_at_station("earth")
	if not empty_res.has("streak_bonus_cr") or int(empty_res["streak_bonus_cr"]) != 0:
		return "empty fulfill_at_station result missing streak_bonus_cr=0: %s" % str(empty_res)

	rc.crisis_deck = CrisisDeck.new(277)
	rc.crisis_deck.inject(
		{"id": "audit_streak", "kind": "audit", "tier": "early", "name": "Audit", "duration_rounds": [5, 5], "effects": {}},
		1, "earth", "", CrisisDeck.ORIGIN_RANDOM, {"fee_bps": 1000, "trade_cap_qty": 30}
	)
	rc.attach_contracts()
	rc.contracts.fulfilled_count = 2
	rc.docked_at = "earth"
	rc.cr = 1000
	rc.cargo = {"ORE": 20}
	rc.accept_contract(Contracts.make_contract("ORE", 10, "ceres", "earth", 1000, 250, 10, "aud_s3"))
	rc.accept_contract(Contracts.make_contract("ORE", 10, "ceres", "earth", 1000, 250, 10, "aud_s4"))
	rc.contracts.mark_origin_visited("ceres")

	# #3: 1000 + 50 streak = 1050; #4: 1000 + 100 streak = 1100; gross=2150, fee=215, net=1935, streak_bonus_cr=150.
	var res: Dictionary = rc.fulfill_at_station("earth", true)
	if int(res.get("count", 0)) != 2:
		return "expected 2 audited fulfillments, got %s" % str(res)
	if not res.has("streak_bonus_cr") or int(res["streak_bonus_cr"]) != 150:
		return "audited fulfill_at_station dropped streak_bonus_cr (want 150): %s" % str(res)
	if int(res.get("gross_reward_cr", 0)) != 2150 or int(res.get("fee_cr", 0)) != 215 or int(res.get("reward_cr", 0)) != 1935:
		return "audited streak payout/fee mismatch: %s" % str(res)
	if rc.cr != 2935:
		return "expected cr=2935 after audited streak fulfillments, got %d" % rc.cr
	return "ok"
