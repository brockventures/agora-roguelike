extends RefCounted
## Tests for RunController (PR 2 of #10).

## A controller whose doomsday carries no debt unless asked, so it stays solvent.
func _rc(debt: int = 0, total_ticks: int = 36000, burn: int = 0, interest: int = 0) -> RunController:
	return RunController.new(null, 42, DoomsdayClock.new(total_ticks, debt, burn, interest))

func test_fresh_run_state() -> String:
	var rc := _rc()
	if rc.cr != Chapter11.FRESH_START_CR or not rc.cargo.is_empty():
		return "bad fresh cr/cargo"
	if rc.ships.size() != 1 or rc.ships[0]["id"] != Chapter11.STARTER_SHIP["id"]:
		return "bad starter ship"
	if rc.run_seed != 42 or rc.pending_bankruptcy or rc.profile == null:
		return "bad seed/pending/profile"
	return "ok"

func test_insolvency_trips_interrupt_and_pauses_on_that_subtick() -> String:
	var rc := _rc()
	rc.doomsday.principal_debt = 1000000
	var seen: Array = []
	rc.bankruptcy_pending.connect(func(a): seen.append(a))
	var n := rc.advance(0.25)
	if n != 1:
		return "should stop on first sub-tick, ran %d" % n
	if not rc.sim_clock.paused or rc.sim_clock.auto_paused_reason != "interrupt":
		return "clock should be interrupt-paused"
	if not rc.pending_bankruptcy or seen.size() != 1 or not seen[0]["insolvent"]:
		return "pending/signal not set"
	if rc.doomsday.ticks_remaining != rc.doomsday.total_ticks - 1:
		return "doomsday should have stepped exactly the one tick"
	if rc.cr != Chapter11.FRESH_START_CR:
		return "must not file mid-tick"
	if rc.advance(0.25) != 0:
		return "advance must run zero ticks while pending"
	return "ok"

func test_file_bankruptcy_ends_run_and_carries_over() -> String:
	var rc := _rc()
	rc.cr = 123
	rc.cargo = {"FRAG": 3}
	rc.ships = [{"id": "x", "hull_value_cr": 10}]
	rc.doomsday.principal_debt = 1000000
	rc.advance(0.05)
	var remaining := rc.doomsday.ticks_remaining
	var ticks := rc.sim_clock.total_ticks
	var filed: Array = []
	rc.bankruptcy_filed.connect(func(r): filed.append(r))
	var old_seed := rc.run_seed
	var report := rc.file_bankruptcy()
	if report.is_empty() or filed.size() != 1:
		return "report/signal missing"
	if rc.is_run_over() or rc.end_reason != "bankruptcy" or rc.corp_number != 2:
		return "filing must found a new corp, not end the run"
	var lost: Dictionary = rc.carry_over["lost"]
	if int(lost["cr"]) != 123 or lost["cargo"] != {"FRAG": 3} or int(lost["debt"]) <= 0:
		return "lost summary wrong: %s" % str(lost)
	if rc.cr != Chapter11.FRESH_START_CR or not rc.cargo.is_empty():
		return "cr/cargo not reset"
	if rc.ships.size() != 1 or rc.ships[0]["id"] != Chapter11.STARTER_SHIP["id"]:
		return "ships not reset"
	if rc.profile.bankruptcies_filed != 1:
		return "bankruptcies_filed not incremented"
	if rc.doomsday.ticks_remaining != remaining or rc.sim_clock.total_ticks != ticks:
		return "ticks must be preserved"
	if rc.doomsday.get_total_debt() != 0:
		return "debt not cleared"
	if rc.pending_bankruptcy or not rc.sim_clock.paused:
		return "pending cleared and clock left paused"
	if rc.run_seed != old_seed or int(report["next_seed"]) != rc.corp_seed():
		return "world seed must stay; report carries the new corp seed"
	if int(report["forfeited"]["cr"]) != 123:
		return "report should record forfeited cr"
	rc.sim_clock.resume()
	if rc.advance(0.05) == 0:
		return "corp must keep running once unpaused"
	return "ok"

func test_file_when_solvent_and_not_pending_rejected() -> String:
	var rc := _rc()
	var filed: Array = []
	rc.bankruptcy_filed.connect(func(r): filed.append(r))
	var before := rc.to_dict()
	if not rc.file_bankruptcy().is_empty() or not filed.is_empty():
		return "solvent filing must be rejected"
	if rc.to_dict() != before:
		return "rejected filing must not change state"
	return "ok"

func test_file_when_insolvent_without_pending_allowed() -> String:
	var rc := _rc()
	rc.doomsday.principal_debt = 1000000
	if rc.file_bankruptcy().is_empty():
		return "insolvent run may file even if not yet pending"
	return "ok"

func test_reassess_clears_pending_when_solvent() -> String:
	var rc := _rc()
	rc.doomsday.principal_debt = 1000000
	rc.advance(0.05)
	if not rc.pending_bankruptcy:
		return "should be pending"
	rc.doomsday.principal_debt = 0
	if rc.reassess():
		return "pending should clear when solvent"
	return "ok"

func test_doomsday_via_controller_matches_direct_stepping() -> String:
	var rc := _rc(100, 36000, 1, 300)
	var direct := DoomsdayClock.new(36000, 100, 1, 300)
	var deltas := [0.016, 0.0167, 0.1, 0.25, 0.033, 0.2, 0.016]
	var total := 0
	for i in 60:
		total += rc.advance(deltas[i % deltas.size()])
	if total != rc.sim_clock.total_ticks or total < 100:
		return "tick count mismatch %d vs %d" % [total, rc.sim_clock.total_ticks]
	if rc.sim_clock.paused or rc.pending_bankruptcy:
		return "no interrupt expected"
	for i in total:
		direct.step_ticks(1)
	if rc.doomsday.to_dict() != direct.to_dict():
		return "controller-driven doomsday differs from direct stepping"
	var batch := DoomsdayClock.new(36000, 100, 1, 300)
	batch.step_ticks(total)
	if rc.doomsday.to_dict() != batch.to_dict():
		return "controller-driven doomsday differs from batch stepping"
	return "ok"

func test_stage_change_pauses_and_forwards_signal() -> String:
	var rc := _rc(0, 100)
	var changes: Array = []
	rc.stage_changed.connect(func(o, n): changes.append([o, n]))
	var total := 0
	# NORMAL -> UNSTABLE at 75 ticks remaining, i.e. after 25 ticks.
	while changes.is_empty() and total < 200:
		var n := rc.advance(0.25)
		total += n
	if changes.size() != 1 or changes[0] != [DoomsdayClock.Stage.NORMAL, DoomsdayClock.Stage.UNSTABLE]:
		return "stage change not forwarded: %s" % str(changes)
	if total != 25 or not rc.sim_clock.paused:
		return "clock should pause on the stage-change tick, total=%d" % total
	return "ok"

func test_collapse_forwards_run_collapsed() -> String:
	var rc := _rc(0, 10)
	var collapsed: Array = []
	rc.run_collapsed.connect(func(): collapsed.append(true))
	for i in 100:
		if rc.sim_clock.paused:
			rc.sim_clock.resume()
		rc.advance(0.25)
	if collapsed.size() != 1:
		return "run_collapsed should fire exactly once, got %d" % collapsed.size()
	if not rc.is_collapsed() or rc.doomsday.ticks_remaining != 0:
		return "doomsday should be collapsed at 0"
	if rc.advance(0.25) != 0:
		return "no ticks after collapse"
	return "ok"

func test_snapshot_shape() -> String:
	var rc := _rc()
	rc.cargo = {"FRAG": 2}
	var s := rc.snapshot()
	if s["cr"] != rc.cr or s["cargo"] != rc.cargo or s["ships"] != rc.ships:
		return "snapshot fields wrong"
	if s["doomsday"] != rc.doomsday:
		return "snapshot must carry the live doomsday clock"
	s["cargo"]["FRAG"] = 99
	if rc.cargo["FRAG"] != 2:
		return "snapshot cargo must be a copy"
	return "ok"

func test_roundtrip_including_pending() -> String:
	var rc := _rc()
	rc.profile.add_patent("p1")
	rc.cargo = {"FRAG": 3}
	rc.doomsday.principal_debt = 1000000
	rc.advance(0.05)
	if not rc.pending_bankruptcy:
		return "setup: should be pending"
	var d := rc.to_dict()
	var rc2 := RunController.from_dict(d)
	if rc2.to_dict() != d:
		return "roundtrip dict differs"
	if not rc2.pending_bankruptcy or not rc2.profile.has_patent("p1") or rc2.run_seed != 42:
		return "restored fields wrong"
	if not rc2.sim_clock.paused:
		return "paused state should restore"
	# Restored controller is wired: it can file, which ends the run; the next
	# corp is live-wired.
	if rc2.file_bankruptcy().is_empty():
		return "restored pending run should file"
	rc2.sim_clock.resume()
	var rem := rc2.doomsday.ticks_remaining
	if rc2.advance(0.05) == 0 or rc2.doomsday.ticks_remaining >= rem:
		return "restored controller must be wired to doomsday stepping"
	return "ok"

func test_roundtrip_is_wired_to_hooks_once() -> String:
	var rc := RunController.from_dict(_rc().to_dict())
	if rc.sim_clock.interrupt_hooks.size() != 1:
		return "exactly one interrupt hook expected"
	rc.advance(0.25)
	if rc.doomsday.ticks_remaining != rc.doomsday.total_ticks - rc.sim_clock.total_ticks:
		return "doomsday must step once per sub-tick"
	return "ok"

func test_round_calculation_and_pacing() -> String:
	# 60 ticks per round with zero debt so it does not trip bankruptcy interrupt
	var clock := DoomsdayClock.new(36000, 0, 0, 0)
	var rc := RunController.new(null, 42, clock, {}, 60)
	var rounds: Array = []
	rc.round_advanced.connect(func(r): rounds.append(r))

	if rc.get_current_round() != 0 or rc.get_round_progress() != 0.0:
		return "initial round or progress not zero"

	# Advance 30 ticks -> round 0, progress 0.5
	for i in 30:
		rc.advance(1.0 / 60.0)

	if rc.get_current_round() != 0:
		return "should still be round 0"
	if absf(rc.get_round_progress() - 0.5) > 0.01:
		return "round progress mismatch: %f" % rc.get_round_progress()

	# Advance another 30 ticks -> round 1
	for i in 30:
		rc.advance(1.0 / 60.0)

	if rc.get_current_round() != 1 or rounds != [1]:
		return "round should be 1 and signal emitted: %s" % str(rounds)

	# Serialization preserves ticks_per_round
	var dict_data := rc.to_dict()
	var rc2 := RunController.from_dict(dict_data)
	if rc2.ticks_per_round != 60 or rc2.get_current_round() != 1:
		return "ticks_per_round not restored in from_dict"

	return "ok"


func test_hulls_catalog_profile_unlocks_and_modifiers() -> String:
	RunController.reset_hulls_cache()
	var data: Dictionary = RunController.load_hulls_data()
	if int(data.get("version", 0)) != 1:
		return "hulls.json version mismatch"
	var ids: Array[String] = RunController.hull_ids()
	for arch in FleetView.ARCHETYPES:
		if not ids.has(arch):
			return "hulls.json missing FleetView archetype %s" % arch
		var spec: Dictionary = RunController.hull_entry(arch)
		for k in ["hold", "transit_ticks_bps", "fuel_bps", "piracy_bps", "salvage_bps"]:
			if not spec.has(k) or int(spec[k]) <= 0:
				return "hull %s missing positive %s" % [arch, k]

	# Default profile omits unlocked_hulls and selected_hull from to_dict().
	var prof := MetaProfile.new()
	if prof.to_dict().has("unlocked_hulls") or prof.to_dict().has("selected_hull"):
		return "default MetaProfile must omit hull keys"
	if not prof.has_hull("HAULER") or prof.has_hull("INTERCEPTOR"):
		return "only HAULER should be unlocked by default"
	if prof.select_hull("INTERCEPTOR"):
		return "must not select locked hull"
	if not prof.unlock_hull("INTERCEPTOR") or prof.unlock_hull("interceptor"):
		return "unlock_hull should return true once, normalized"
	if not prof.select_hull("INTERCEPTOR"):
		return "selecting unlocked hull failed"
	var prof_rt: MetaProfile = MetaProfile.from_dict(JSON.parse_string(JSON.stringify(prof.to_dict())))
	if not prof_rt.has_hull("INTERCEPTOR") or prof_rt.selected_hull != "INTERCEPTOR":
		return "MetaProfile hull roundtrip failed: %s" % str(prof_rt.to_dict())

	# Default HAULER start_new_run matches baseline and omits hull_id in to_dict().
	var base := RunController.start_new_run(MetaProfile.new(), 42)
	if base.hull_id != "HAULER" or base.cargo_capacity != 100 or base.to_dict().has("hull_id"):
		return "default HAULER run altered baseline state"
	if base.hull_transit_ticks_bps() != 10000 or base.hull_fuel_bps() != 10000 or base.hull_piracy_bps() != 10000 or base.hull_salvage_bps() != 10000:
		return "HAULER must have neutral 10000 bps modifiers"
	# Locked hull arg is ignored on start_new_run.
	var locked := RunController.start_new_run(MetaProfile.new(), 42, "FREIGHTER")
	if locked.hull_id != "HAULER":
		return "start_new_run must ignore locked hull"

	# Unlocked INTERCEPTOR applies hold=70, ticks=7000 bps, fuel=12000 bps, piracy=7000 bps.
	var mkt := StationMarket.new(["earth", "mars"])
	var fast := RunController.start_new_run(prof_rt, 42, "", 60)
	if fast.hull_id != "INTERCEPTOR" or fast.cargo_capacity != 70 or str(fast.ships[0].get("archetype", "")) != "INTERCEPTOR":
		return "INTERCEPTOR hull not applied: id=%s cap=%d ships=%s" % [fast.hull_id, fast.cargo_capacity, str(fast.ships)]
	var dep_base: Dictionary = base.can_depart("mars", mkt)
	var dep_fast: Dictionary = fast.can_depart("mars", mkt)
	if int(dep_fast["ticks"]) >= int(dep_base["ticks"]) or int(dep_fast["fuel_units"]) <= int(dep_base["fuel_units"]):
		return "INTERCEPTOR must be faster and burn more fuel: fast=%s base=%s" % [str(dep_fast), str(dep_base)]
	if fast.piracy_odds_bps() != 7000:
		return "INTERCEPTOR piracy_odds_bps expected 7000, got %d" % fast.piracy_odds_bps()

	# SCRAP_BARGE boosts salvage_bps (15000 = +50%).
	var barge_prof := MetaProfile.new()
	barge_prof.unlock_hull("SCRAP_BARGE")
	var barge := RunController.start_new_run(barge_prof, 42, "SCRAP_BARGE")
	if barge.hull_salvage_bps() != 15000 or barge.cargo_capacity != 130:
		return "SCRAP_BARGE modifiers mismatch"
	var barge_rt := RunController.from_dict(JSON.parse_string(JSON.stringify(barge.to_dict())))
	if barge_rt.hull_id != "SCRAP_BARGE" or barge_rt.cargo_capacity != 130 or barge_rt.hull_salvage_bps() != 15000:
		return "hull_id did not survive RunController roundtrip"

	# Chapter 11 keeps chosen starting hull and resets cargo_capacity to hull hold.
	barge.cargo_capacity = 180
	barge.doomsday.add_principal(500000)
	if barge.file_bankruptcy().is_empty():
		return "expected ch11 filing to succeed"
	if barge.hull_id != "SCRAP_BARGE" or barge.cargo_capacity != 130 or str(barge.ships[0].get("archetype", "")) != "SCRAP_BARGE":
		return "Chapter 11 did not preserve starting hull chassis: id=%s cap=%d" % [barge.hull_id, barge.cargo_capacity]
	return "ok"


func test_wingman_buy_solvency_cap_roles_and_ch11_forfeit() -> String:
	var rc := _rc(0, 36000, 0, 0)
	rc.cr = 10000
	# Solvency check: 7,500 CR debt blocks 8,500 CR escort due to 50% hull haircut (1500 + 4250 = 5750 < 7500).
	rc.doomsday.principal_debt = 7500
	var bad_solv: Dictionary = rc.buy_wingman(RunController.WINGMAN_ROLE_ESCORT)
	if bool(bad_solv["ok"]) or str(bad_solv["reason"]) != "WOULD_BANKRUPT":
		return "expected WOULD_BANKRUPT, got %s" % str(bad_solv)
	rc.doomsday.principal_debt = 0

	# Custom price outside 5,000-12,000 CR rejected.
	if bool(rc.buy_wingman(RunController.WINGMAN_ROLE_SHUTTLE, 4999)["ok"]):
		return "must reject wingman below 5,000 CR"
	if bool(rc.buy_wingman(RunController.WINGMAN_ROLE_ESCORT, 12001)["ok"]):
		return "must reject wingman above 12,000 CR"

	# Buy 2 wingmen (cap = 2).
	rc.cr = 30000
	var w1: Dictionary = rc.buy_wingman(RunController.WINGMAN_ROLE_ESCORT)
	if not bool(w1["ok"]) or rc.wingman_count() != 1 or rc.cr != 21500:
		return "first wingman failed: %s cr=%d" % [str(w1), rc.cr]
	var w2: Dictionary = rc.buy_wingman(RunController.WINGMAN_ROLE_SHUTTLE, 5000)
	if not bool(w2["ok"]) or rc.wingman_count() != 2 or rc.cr != 16500:
		return "second wingman failed: %s cr=%d" % [str(w2), rc.cr]
	var w3: Dictionary = rc.buy_wingman(RunController.WINGMAN_ROLE_SHUTTLE)
	if bool(w3["ok"]) or str(w3["reason"]) != "MAX_WINGMEN":
		return "expected MAX_WINGMEN on 3rd buy, got %s" % str(w3)

	# Escort wear absorption and raid loss bps.
	if rc.wingman_raid_loss_bps() != RunController.WINGMAN_ESCORT_LOSS_BPS_ONE:
		return "expected single-escort raid loss bps"
	var w1_id: String = str(w1["ship"]["id"])
	var w2_id: String = str(w2["ship"]["id"])
	var worn: int = rc.absorb_escort_wear(20)
	if worn != 20 or int(rc.wingmen()[0]["hull_pct"]) != 80:
		return "expected 20 hull wear absorbed -> 80 pct, got worn=%d" % worn
	var rep: Dictionary = rc.repair_wingman(w1_id)
	if not bool(rep["ok"]) or int(rep["cost_cr"]) != 200 or int(rc.wingmen()[0]["hull_pct"]) != 100:
		return "repair_wingman failed: %s" % str(rep)

	# Role reassignment to armed_escort activates two-escort bps.
	var asgn: Dictionary = rc.assign_wingman_role(w2_id, RunController.WINGMAN_ROLE_ESCORT)
	if not bool(asgn["ok"]) or rc.wingman_raid_loss_bps() != RunController.WINGMAN_ESCORT_LOSS_BPS_TWO:
		return "two-escort reassignment failed: %s bps=%d" % [str(asgn), rc.wingman_raid_loss_bps()]
	if bool(rc.assign_wingman_role(w2_id, "invalid_role")["ok"]):
		return "invalid role must be rejected"

	# Roundtrip preserves wingmen in ships.
	var rt := RunController.from_dict(JSON.parse_string(JSON.stringify(rc.to_dict())))
	if rt.wingman_count() != 2 or rt.wingman_raid_loss_bps() != RunController.WINGMAN_ESCORT_LOSS_BPS_TWO:
		return "wingmen did not survive roundtrip"

	# Chapter 11 forfeits auxiliary wingmen with the failed corp.
	rc.doomsday.principal_debt = 1000000
	if rc.file_bankruptcy().is_empty() or rc.wingman_count() != 0:
		return "Chapter 11 must forfeit auxiliary wingmen"
	return "ok"


func test_wingman_auto_shuttle_passive_payout_and_rescue_progress() -> String:
	var clock := DoomsdayClock.new(360000, 0, 0, 0)
	var rc := RunController.new(null, 42, clock, {}, 10)
	rc.cr = 15000
	rc.world = Barons.for_new_run()
	for id in rc.world.ids():
		Takeover.take(rc.world, id, Takeover.PLAYER, rc)
	rc.open_rescue()
	var completed: Array = []
	rc.wingman_shuttle_completed.connect(func(sid, pay, ru): completed.append({"id": sid, "pay": pay, "ru": ru}))
	if not bool(rc.buy_wingman(RunController.WINGMAN_ROLE_SHUTTLE)["ok"]):
		return "setup: failed to buy auto_shuttle"
	var cr_before: int = rc.cr
	var units_before: int = rc.rescue.units_delivered()
	# Advance 4 rounds (40 ticks at 10 ticks/round).
	for i in 40:
		rc.advance(1.0 / 60.0)
	if completed.size() != 1:
		return "expected 1 auto_shuttle leg completion, got %d" % completed.size()
	if rc.cr != cr_before + RunController.WINGMAN_SHUTTLE_PAYOUT_CR:
		return "expected passive payout %d CR, got %d" % [RunController.WINGMAN_SHUTTLE_PAYOUT_CR, rc.cr - cr_before]
	if rc.rescue.units_delivered() != units_before + 1:
		return "expected +1 rescue unit progress, got %d -> %d" % [units_before, rc.rescue.units_delivered()]
	return "ok"


func test_cargo_insurance_quote_policy_waiver_and_overburn() -> String:
	var rc := _rc(0, 36000, 0, 0)
	rc.ticks_per_round = 10
	rc.cr = 10000
	rc.cargo = {"MACHINERY": 50, "FUEL": 10}  # 50*21.2=1060 + 10*16=160 -> 1220 CR
	var iq: Dictionary = rc.cargo_insurance_quote()
	if bool(iq["waived"]) or int(iq["premium_cr"]) != Hazards.insurance_premium(int(iq["value_cr"]), false):
		return "insurance quote mismatch: %s" % str(iq)

	# Depart with insurance.
	var dep: Dictionary = rc.depart("mars", null, "", true)
	if not bool(dep["ok"]) or not bool(dep["insured"]) or int(dep["insurance_premium"]) != int(iq["premium_cr"]):
		return "insured departure failed: %s" % str(dep)
	if rc.cr != 10000 - int(iq["premium_cr"]):
		return "insurance premium not charged"
	if not bool(rc.transit.get("insured", false)):
		return "transit missing insured flag"

	# Simulate a 2-round storm delay and negate via FUEL overburn (2*2 = 4 FUEL).
	var base_arrive: int = int(rc.transit["arrive_tick"])
	rc.transit["delay_rounds"] = 2
	rc.transit["arrive_tick"] = base_arrive + 20
	var ob_fuel: Dictionary = rc.overburn_storm_delay("fuel")
	if not bool(ob_fuel["ok"]) or str(ob_fuel["mode"]) != "fuel" or int(ob_fuel["fuel_spent"]) != 4:
		return "fuel overburn failed: %s" % str(ob_fuel)
	if int(rc.cargo.get("FUEL", 0)) != 6 or int(rc.transit["arrive_tick"]) != base_arrive or rc.transit.has("delay_rounds"):
		return "fuel overburn state mismatch: fuel=%d transit=%s" % [int(rc.cargo.get("FUEL", 0)), str(rc.transit)]

	# Negate a 1-round storm delay via hull_pct overburn (10% hull wear).
	rc.cargo.erase("FUEL")
	rc.transit["delay_rounds"] = 1
	rc.transit["arrive_tick"] = base_arrive + 10
	var ob_hull: Dictionary = rc.overburn_storm_delay("auto")
	if not bool(ob_hull["ok"]) or str(ob_hull["mode"]) != "hull" or int(ob_hull["hull_pct_spent"]) != 10:
		return "hull overburn failed: %s" % str(ob_hull)
	if int(rc.ships[0].get("hull_pct", 100)) != 90 or int(rc.transit["arrive_tick"]) != base_arrive:
		return "hull overburn state mismatch: ship=%s transit=%s" % [str(rc.ships[0]), str(rc.transit)]

	# Risk Transfer policy waives the 5% insurance premium.
	var rc2 := _rc(0, 36000, 0, 0)
	rc2.attach_policies()
	rc2.policies.picks.append("risk_transfer")
	rc2.cr = 10000
	rc2.cargo = {"MACHINERY": 50}
	var iq2: Dictionary = rc2.cargo_insurance_quote()
	if not bool(iq2["waived"]) or int(iq2["premium_cr"]) != 0:
		return "Risk Transfer policy did not waive insurance premium: %s" % str(iq2)
	var dep2: Dictionary = rc2.depart("mars", null, "", true)
	if not bool(dep2["ok"]) or rc2.cr != 10000 or not bool(rc2.transit.get("insured", false)):
		return "waived insured departure failed: %s cr=%d" % [str(dep2), rc2.cr]
	return "ok"


func test_macro_regime_seeded_determinism_modifiers_and_roundtrip() -> String:
	var r_a: String = RunController.roll_macro_regime(12345)
	var r_b: String = RunController.roll_macro_regime(12345)
	if r_a != r_b or not RunController.MACRO_REGIMES.has(r_a):
		return "macro regime roll not deterministic/valid: %s vs %s" % [r_a, r_b]
	var seen: Dictionary = {}
	for s in range(100):
		seen[RunController.roll_macro_regime(s)] = true
	if seen.size() < 3:
		return "expected all 3 macro regimes reachable across 100 seeds, saw %s" % str(seen.keys())

	# Bare controller omits macro_regime from to_dict().
	var bare := _rc()
	if bare.macro_regime != "" or bare.to_dict().has("macro_regime"):
		return "bare controller must omit macro_regime"

	# Attach credit_crunch and confirm interest/burn/haircut/severance adjust.
	var rc := _rc(10000, 36000, 100, 200)
	var base_int: int = rc.interest_rate_bps()
	var base_hair: int = rc.haircut_bps()
	rc.attach_macro_regime("credit_crunch")
	if rc.interest_rate_bps() <= base_int or rc.haircut_bps() != base_hair - 500:
		return "credit_crunch modifiers not applied: int=%d->%d hair=%d->%d" % [base_int, rc.interest_rate_bps(), base_hair, rc.haircut_bps()]
	var rt := RunController.from_dict(JSON.parse_string(JSON.stringify(rc.to_dict())))
	if rt.macro_regime != "credit_crunch" or rt.interest_rate_bps() != rc.interest_rate_bps() or rt.haircut_bps() != rc.haircut_bps():
		return "macro_regime did not survive roundtrip"
	return "ok"


func test_mandate_unlock_application_and_severance_boost() -> String:
	var locked_rc := _rc()
	if not locked_rc.available_mandates().is_empty():
		return "mandates must be locked without Chair or rescue win"
	if str(locked_rc.apply_mandate("austerity_charter")["reason"]) != "MANDATES_LOCKED":
		return "expected MANDATES_LOCKED"

	var p := MetaProfile.new()
	p.consultants.append(Commission.CHAIR)
	var rc := RunController.new(p, 77, DoomsdayClock.new(36000, 0, 100, 100))
	var res: Dictionary = rc.apply_mandate("redline_sol")
	if not bool(res["ok"]) or rc.active_mandate != "redline_sol":
		return "failed to apply redline_sol mandate: %s" % str(res)
	if rc.hazard_odds_bps() != 13000 or rc.piracy_odds_bps() != 12500:
		return "redline_sol modifiers wrong: hz=%d pir=%d" % [rc.hazard_odds_bps(), rc.piracy_odds_bps()]
	if Parachutes.apply_stat(rc.modifiers, "severance_bps", Parachutes.BPS) != Commission.MANDATE_SEVERANCE_BPS:
		return "mandate must apply +25%% severance_bps"

	# Verify actual end_run Severance award receives +25% boost vs baseline.
	var p_base := MetaProfile.new()
	p_base.consultants.append(Commission.CHAIR)
	var rc_base := RunController.new(p_base, 77, DoomsdayClock.new(36000, 0, 100, 100))
	rc.cr = 100000
	rc_base.cr = 100000
	var sev_base: int = rc_base.end_run("manual")
	var sev_man: int = rc.end_run("manual")
	var expected_man: int = sev_base * Commission.MANDATE_SEVERANCE_BPS / Parachutes.BPS
	if sev_man != expected_man:
		return "expected mandate Severance %d (+25%% of %d), got %d" % [expected_man, sev_base, sev_man]
	var rt := RunController.from_dict(JSON.parse_string(JSON.stringify(rc.to_dict())))
	if rt.active_mandate != "redline_sol":
		return "active_mandate did not survive roundtrip"
	return "ok"


func test_refresh_modifiers_rederives_from_profile_unless_explicit() -> String:
	var rc := _rc(0, 36000, 100, 200)
	if rc.fuel_discount_bps() != 0:
		return "expected 0 fuel discount initially"
	var newer := MetaProfile.new()
	newer.add_unlock("fuel_hedge")
	newer.add_unlock("corporate_shielding")
	var base_burn: int = rc.doomsday.base_burn_per_second
	rc.profile = newer
	rc._refresh_modifiers()
	if rc.fuel_discount_bps() != 1000 or not rc.perk_modifiers.has("fuel_discount_bps"):
		return "_refresh_modifiers did not re-derive fuel_hedge: disc=%d perk=%s" % [rc.fuel_discount_bps(), str(rc.perk_modifiers)]
	if rc.doomsday.burn_per_second_bps <= 0 or rc.doomsday.burn_per_second_bps >= base_burn * Parachutes.BPS:
		return "_refresh_modifiers did not apply corporate_shielding burn reduction: bps=%d base=%d" % [rc.doomsday.burn_per_second_bps, base_burn]
	# Explicit-modifier runs keep their explicit perk_modifiers instead of re-deriving.
	var explicit := {"fuel_discount_bps": {"add": 777, "mul_bps": 10000}}
	var rc_exp := RunController.new(MetaProfile.new(), 42, DoomsdayClock.new(36000, 0, 0, 0), explicit)
	rc_exp.profile = newer
	rc_exp._refresh_modifiers()
	if rc_exp.fuel_discount_bps() != 777 or rc_exp.perk_modifiers != explicit:
		return "explicit modifiers overwritten by _refresh_modifiers: disc=%d perk=%s" % [rc_exp.fuel_discount_bps(), str(rc_exp.perk_modifiers)]
	return "ok"


func test_would_bankrupt_helper_respects_next_cr_and_extra_snap() -> String:
	var rc := _rc(1000)
	rc.cr = 1500
	rc.cargo = {}
	rc.ships = [{"id": "s1", "hull_value_cr": 100}]
	var cr_before: int = rc.cr
	# Solvent check vs draining cash below debt.
	if rc._would_bankrupt(1500):
		return "expected solvent with next_cr=1500 vs debt=1000"
	if not rc._would_bankrupt(0):
		return "expected insolvent with next_cr=0 vs debt=1000 (50 CR haircut hull)"
	if rc.cr != cr_before:
		return "_would_bankrupt must not mutate rc.cr"
	# extra_snap overrides doomsday and ships verbatim without mutating live state.
	if rc._would_bankrupt(0, {"doomsday": {"principal_debt": 0, "accrued_interest": 0, "accrued_burn": 0}}):
		return "expected solvent when extra_snap clears doomsday debt"
	if rc._would_bankrupt(0, {"ships": [{"id": "s1", "hull_value_cr": 3000}]}):
		return "expected solvent when extra_snap boosts hull value above debt"
	if rc.doomsday.principal_debt != 1000 or int(rc.ships[0]["hull_value_cr"]) != 100:
		return "_would_bankrupt must not mutate live doomsday or ships"
	# Healthy margin lock preserves net worth via short_equity_cr (no phantom WOULD_BANKRUPT).
	rc.cr = 1000
	rc.doomsday.principal_debt = 900
	var ok_lock: Dictionary = rc.open_short("ORE", 10, 100)
	if not bool(ok_lock["ok"]) or rc.net_worth() != 150:
		return "expected healthy margin lock to succeed preserving net_worth=150, got %s nw=%d" % [str(ok_lock), rc.net_worth()]
	# Already-insolvent corp rejects open_short with WOULD_BANKRUPT.
	rc.doomsday.principal_debt = 1100
	var rej: Dictionary = rc.open_short("ORE", 10, 100)
	if bool(rej["ok"]) or str(rej["reason"]) != "WOULD_BANKRUPT":
		return "expected open_short WOULD_BANKRUPT rejection when insolvent, got %s" % str(rej)
	return "ok"


func test_decomposed_module_delegators_preserve_state_and_save_hash() -> String:
	var a := _rc(0, 36000, 0, 0)
	var b := _rc(0, 36000, 0, 0)
	a.cr = 20000
	b.cr = 20000

	# Credit desk parity: RunController delegator vs RunCreditDesk direct call.
	var ba: Dictionary = a.borrow_cr(5000)
	var bb: Dictionary = RunCreditDesk.borrow_cr(b, 5000)
	if ba != bb:
		return "borrow_cr delegation diverged: %s vs %s" % [str(ba), str(bb)]
	var sa: Dictionary = a.service_debt(2000)
	var sb: Dictionary = RunCreditDesk.service_debt(b, 2000)
	if sa != sb:
		return "service_debt delegation diverged: %s vs %s" % [str(sa), str(sb)]

	# Fleet hull + wingman parity: RunController delegator vs RunFleet direct call.
	if a.apply_hull("SCRAP_BARGE") != RunFleet.apply_hull(b, "SCRAP_BARGE"):
		return "apply_hull delegation diverged"
	var wa: Dictionary = a.buy_wingman(RunController.WINGMAN_ROLE_ESCORT)
	var wb: Dictionary = RunFleet.buy_wingman(b, RunController.WINGMAN_ROLE_ESCORT)
	if RunSave.canonical(wa) != RunSave.canonical(wb):
		return "buy_wingman delegation diverged: %s vs %s" % [str(wa), str(wb)]

	# Contracts parity: RunController delegator vs RunContracts direct call.
	var k := Contracts.make_contract("ORE", 10, "earth", "mars", 600, 150, 10, "parity_k")
	var ca: Dictionary = a.accept_contract(k)
	var cb: Dictionary = RunContracts.accept_contract(b, k)
	if RunSave.canonical(ca) != RunSave.canonical(cb):
		return "accept_contract delegation diverged: %s vs %s" % [str(ca), str(cb)]

	# Sovereign parity: RunController delegator vs RunSovereign direct call.
	a.attach_sovereign()
	b.attach_sovereign()
	a._trigger_sovereign_decree()
	RunSovereign.trigger_decree(b)

	var mkt_a := StationMarket.new()
	var mkt_b := StationMarket.new()
	var bags_a := Bags.new("t", null, 1)
	var bags_b := Bags.new("t", null, 1)
	if RunSave.state_hash(a, mkt_a, bags_a) != RunSave.state_hash(b, mkt_b, bags_b):
		return "RunSave.state_hash diverged between RunController delegators and extracted modules"
	return "ok"


func test_underwater_short_blocks_borrow_ltv_and_triggers_ch11() -> String:
	var rc := _rc(0, 36000, 0, 0)
	rc.cr = 5000
	rc.ships = []
	var op: Dictionary = rc.open_short("ORE", 50, 100)  # collateral = 1500, cr = 3500
	if not bool(op["ok"]):
		return "setup: open_short failed: %s" % str(op)
	var base_limit: int = rc.borrow_limit_cr()
	if base_limit != 10000:
		return "healthy short should keep net_worth=5000 -> LTV limit 10000, got %d" % base_limit

	# Drive mark price up to 180: pnl = (100 - 180) * 50 = -4000, short_equity_cr = 1500 - 4000 = -2500.
	rc.short_desk.positions[0]["last_mark_price"] = 180
	var a_uw: Dictionary = rc.assess()
	if int(a_uw["liquidation_value"]) != 3500 or int(a_uw["total_debt"]) != 2500 or rc.net_worth() != 1000:
		return "underwater short balance sheet wrong: %s nw=%d" % [str(a_uw), rc.net_worth()]
	if rc.borrow_limit_cr() != 5000:
		return "underwater short must clamp LTV limit down to 5000 floor, got %d" % rc.borrow_limit_cr()

	# Further spike to 210: pnl = -5500, short_equity_cr = -4000 -> debt(4000) > liq(3500) -> insolvent!
	rc.short_desk.positions[0]["last_mark_price"] = 210
	if not bool(rc.assess()["insolvent"]):
		return "deeply underwater short must trigger Chapter 11 insolvency"
	if rc.borrow_headroom_cr() != 0:
		return "insolvent underwater short must zero borrow_headroom_cr"
	var b_rej: Dictionary = rc.borrow_cr(500)
	if bool(b_rej["ok"]) or str(b_rej["reason"]) != "WOULD_BANKRUPT":
		return "borrow_cr must reject when underwater short causes insolvency: %s" % str(b_rej)

	# Also confirm advance_short_desk forced-liquidation shortfall flows into doomsday debt and Ch.11.
	var rc2 := _rc(0, 36000, 0, 0)
	rc2.cr = 1000
	rc2.ships = []
	var op2: Dictionary = rc2.open_short("ORE", 20, 100)  # collateral 600, cr 400
	if not bool(op2["ok"]):
		return "setup rc2 failed: %s" % str(op2)
	var adv: Dictionary = rc2.advance_short_desk(1, {"ORE": 200})
	if (adv["liquidated"] as Array).size() != 1 or int(adv["shortfall_cr"]) <= 0:
		return "expected forced liquidation shortfall: %s" % str(adv)
	if rc2.doomsday.principal_debt != int(adv["shortfall_cr"]) or not bool(rc2.assess()["insolvent"]):
		return "liquidation shortfall must hit principal_debt and trigger Ch.11"
	if bool(rc2.borrow_cr(100)["ok"]):
		return "borrow_cr must stay blocked after liquidation shortfall insolvency"
	return "ok"


func test_delayed_freighter_and_scrap_barge_transit_survive_save_load() -> String:
	var tpr: int = 100
	var max_span: int = (ceili(3.0 * 1.5) + Hazards.DELAY_ROUNDS[1] + Piracy.FIGHT_DELAY[1]) * tpr
	# 1. FREIGHTER (12500 bps) on longest route (earth->ceres, 3 rounds) with max storm (+3) + max piracy (+2) delays.
	var f_prof := MetaProfile.new()
	f_prof.unlock_hull("FREIGHTER")
	var rc := RunController.start_new_run(f_prof, 271, "FREIGHTER", tpr)
	rc.cr = 10000
	var dep: Dictionary = rc.depart("ceres")
	if not bool(dep.get("ok", false)):
		return "FREIGHTER depart failed: %s" % str(dep)
	var total_delay: int = Hazards.DELAY_ROUNDS[1] + Piracy.FIGHT_DELAY[1]
	rc.transit["delay_rounds"] = total_delay
	rc.transit["arrive_tick"] = int(rc.transit["arrive_tick"]) + total_delay * tpr
	var saved_arrive: int = int(rc.transit["arrive_tick"])
	var mkt := StationMarket.new()
	var bags := Bags.new("m0", null, 271)
	var restored: Dictionary = RunSave.restore(JSON.parse_string(JSON.stringify(RunSave.capture(rc, mkt, bags))))
	if not bool(restored.get("ok", false)):
		return "FREIGHTER restore failed: %s" % str(restored.get("error", ""))
	var rc2: RunController = restored["controller"]
	if not rc2.is_in_transit() or rc2.docked_at != "":
		return "delayed FREIGHTER voyage erased/teleported on load (docked_at='%s')" % rc2.docked_at
	if int(rc2.transit["arrive_tick"]) != saved_arrive or int(rc2.transit.get("delay_rounds", 0)) != total_delay:
		return "delayed FREIGHTER transit mismatch: %s (expected arrive=%d delay=%d)" % [str(rc2.transit), saved_arrive, total_delay]

	# 2. SCRAP_BARGE (12000 bps) on earth->ceres with storm delay (+3) also survives reload without teleporting.
	var b_prof := MetaProfile.new()
	b_prof.unlock_hull("SCRAP_BARGE")
	var barge := RunController.start_new_run(b_prof, 272, "SCRAP_BARGE", tpr)
	barge.cr = 10000
	if not bool(barge.depart("ceres").get("ok", false)):
		return "SCRAP_BARGE depart failed"
	barge.transit["delay_rounds"] = Hazards.DELAY_ROUNDS[1]
	barge.transit["arrive_tick"] = int(barge.transit["arrive_tick"]) + Hazards.DELAY_ROUNDS[1] * tpr
	var barge_arrive: int = int(barge.transit["arrive_tick"])
	var barge_rt: RunController = RunController.from_dict(JSON.parse_string(JSON.stringify(barge.to_dict())))
	if not barge_rt.is_in_transit() or barge_rt.docked_at != "" or int(barge_rt.transit["arrive_tick"]) != barge_arrive:
		return "delayed SCRAP_BARGE voyage erased/teleported on load: docked='%s' transit=%s" % [barge_rt.docked_at, str(barge_rt.transit)]

	# 3. Span just above max_span is still rejected by _sanitise_transit and from_dict.
	var bad_t: Dictionary = {"origin": "earth", "destination": "ceres", "depart_tick": 0, "arrive_tick": max_span + 1}
	if not RunController._sanitise_transit(bad_t, tpr).is_empty():
		return "_sanitise_transit accepted span above max_span (%d)" % (max_span + 1)
	var bad_d: Dictionary = barge.to_dict()
	bad_d["transit"] = bad_t
	bad_d["docked_at"] = "mars"
	var bad_rt := RunController.from_dict(bad_d)
	if bad_rt.is_in_transit() or bad_rt.docked_at != "mars":
		return "from_dict accepted tampered voyage beyond max_span"

	# 4. Short-route storm+piracy delay (<= 6 rounds) preserves full delay_rounds=5 instead of clamping to 3.
	var short_rc := _rc(0, 36000, 0, 0)
	short_rc.ticks_per_round = tpr
	short_rc.docked_at = "earth"
	short_rc.depart("luna")
	short_rc.transit["delay_rounds"] = total_delay
	short_rc.transit["arrive_tick"] = int(short_rc.transit["arrive_tick"]) + total_delay * tpr
	var short_rt := RunController.from_dict(JSON.parse_string(JSON.stringify(short_rc.to_dict())))
	if int(short_rt.transit.get("delay_rounds", 0)) != total_delay:
		return "short-route delay_rounds clamped: expected %d, got %d" % [total_delay, int(short_rt.transit.get("delay_rounds", 0))]
	return "ok"


func _attach_round_boundary_systems(rc: RunController, due_round: int) -> void:
	rc.attach_policies()
	rc.policies._tree.milestones = [due_round]
	var k: Dictionary = Contracts.make_contract("ORE", 5, "earth", "mars", 500, 100, due_round, "k_end_guard")
	rc.accept_contract(k)
	rc.contracts.auto_post_offers = true
	rc.open_short("ORE", 5, 100)
	rc.crisis_deck = CrisisDeck.new(rc.run_seed)


func test_collapse_halts_sub_tick_arrival_and_round_mutations() -> String:
	var tpr: int = 10
	var rc := RunController.new(null, 272, DoomsdayClock.new(tpr, 0, 0, 0), {}, tpr)
	rc.cr = 10000
	rc.docked_at = "earth"
	_attach_round_boundary_systems(rc, 1)
	if not bool(rc.depart("luna").get("ok", false)):
		return "setup: depart failed"
	rc.transit["arrive_tick"] = tpr
	rc.audit_units_traded = 5
	var offers_before: int = rc.contracts.available_contracts().size()

	var events: Dictionary = {"collapsed": 0, "arrived": 0, "round": 0, "policy": 0, "expired": 0, "margin": 0}
	rc.run_collapsed.connect(func(): events["collapsed"] = int(events["collapsed"]) + 1)
	rc.transit_arrived.connect(func(_i): events["arrived"] = int(events["arrived"]) + 1)
	rc.round_advanced.connect(func(_r): events["round"] = int(events["round"]) + 1)
	rc.policy_pending.connect(func(_c): events["policy"] = int(events["policy"]) + 1)
	rc.contract_expired.connect(func(_c, _p): events["expired"] = int(events["expired"]) + 1)
	rc.short_margin_call.connect(func(_a, _l): events["margin"] = int(events["margin"]) + 1)

	for i in tpr:
		if rc.is_run_over():
			break
		if rc.sim_clock.paused:
			rc.sim_clock.resume()
		rc.advance(1.0 / 60.0)

	if not rc.is_collapsed() or not rc.is_run_over():
		return "setup: expected collapse on tick %d" % tpr
	if int(events["collapsed"]) != 1:
		return "expected run_collapsed once, got %d" % int(events["collapsed"])
	if int(events["arrived"]) != 0 or not rc.is_in_transit() or rc.docked_at != "":
		return "collapse tick must halt _arrive(): arrived=%d docked='%s' in_transit=%s" % [int(events["arrived"]), rc.docked_at, str(rc.is_in_transit())]
	if int(events["round"]) != 0 or int(events["policy"]) != 0 or int(events["expired"]) != 0:
		return "collapse tick ran round-boundary mutations: %s" % str(events)
	if rc.audit_units_traded != 5:
		return "collapse tick cleared audit_units_traded to %d" % rc.audit_units_traded
	if rc.policies.pending() != 0 or rc.policies.milestones_done != 0:
		return "collapse tick ran policies.on_round(): earned=%d done=%d" % [rc.policies.earned, rc.policies.milestones_done]
	if rc.contracts.available_contracts().size() != offers_before or not rc.contracts.has_active():
		return "collapse tick mutated contracts: offers=%d->%d active=%s" % [offers_before, rc.contracts.available_contracts().size(), str(rc.contracts.has_active())]
	if rc.short_desk.last_round != -1 or rc.crisis_deck.last_round != -1:
		return "collapse tick advanced short_desk (%d) or crisis_deck (%d)" % [rc.short_desk.last_round, rc.crisis_deck.last_round]

	# Direct defense-in-depth calls after run end must be no-ops.
	rc._arrive()
	rc._on_sub_ticked(tpr * 2)
	if int(events["arrived"]) != 0 or int(events["round"]) != 0 or not rc.is_in_transit():
		return "post-collapse _arrive()/_on_sub_ticked() were not no-ops: %s" % str(events)
	return "ok"


func test_nationalization_halts_sub_tick_arrival_and_round_mutations() -> String:
	var tpr: int = 10
	var rc := RunController.new(null, 273, DoomsdayClock.new(360000, 0, 0, 0), {}, tpr)
	rc.attach_sovereign()
	rc.world = Barons.for_new_run()
	for id in rc.world.ids():
		Takeover.take(rc.world, id, Takeover.PLAYER, rc)
	rc.cr = 50000
	rc.docked_at = "earth"
	if not rc.open_rescue() or rc.sovereign == null:
		return "setup: open_rescue failed"
	rc.sovereign.ticks_remaining = tpr
	_attach_round_boundary_systems(rc, 1)
	if not bool(rc.depart("luna").get("ok", false)):
		return "setup: depart failed"
	rc.transit["arrive_tick"] = tpr
	rc.audit_units_traded = 7
	var offers_before: int = rc.contracts.available_contracts().size()

	var events: Dictionary = {"nat": 0, "arrived": 0, "round": 0, "policy": 0, "expired": 0}
	rc.sovereign_nationalized.connect(func(): events["nat"] = int(events["nat"]) + 1)
	rc.transit_arrived.connect(func(_i): events["arrived"] = int(events["arrived"]) + 1)
	rc.round_advanced.connect(func(_r): events["round"] = int(events["round"]) + 1)
	rc.policy_pending.connect(func(_c): events["policy"] = int(events["policy"]) + 1)
	rc.contract_expired.connect(func(_c, _p): events["expired"] = int(events["expired"]) + 1)

	for i in tpr:
		if rc.is_run_over():
			break
		if rc.sim_clock.paused:
			rc.sim_clock.resume()
		rc.advance(1.0 / 60.0)

	if not rc.is_nationalized() or not rc.is_run_over():
		return "setup: expected nationalization on tick %d" % tpr
	if int(events["nat"]) != 1:
		return "expected sovereign_nationalized once, got %d" % int(events["nat"])
	if int(events["arrived"]) != 0 or not rc.is_in_transit() or rc.docked_at != "":
		return "nationalization tick must halt _arrive(): arrived=%d docked='%s' in_transit=%s" % [int(events["arrived"]), rc.docked_at, str(rc.is_in_transit())]
	if int(events["round"]) != 0 or int(events["policy"]) != 0 or int(events["expired"]) != 0:
		return "nationalization tick ran round-boundary mutations: %s" % str(events)
	if rc.audit_units_traded != 7:
		return "nationalization tick cleared audit_units_traded to %d" % rc.audit_units_traded
	if rc.policies.pending() != 0 or rc.policies.milestones_done != 0:
		return "nationalization tick ran policies.on_round(): earned=%d done=%d" % [rc.policies.earned, rc.policies.milestones_done]
	if rc.contracts.available_contracts().size() != offers_before or not rc.contracts.has_active():
		return "nationalization tick mutated contracts: offers=%d->%d active=%s" % [offers_before, rc.contracts.available_contracts().size(), str(rc.contracts.has_active())]
	if rc.short_desk.last_round != -1 or rc.crisis_deck.last_round != -1:
		return "nationalization tick advanced short_desk (%d) or crisis_deck (%d)" % [rc.short_desk.last_round, rc.crisis_deck.last_round]

	# Post-nationalization _on_sub_ticked must return before stepping doomsday or mutating state.
	var ticks_after_nat: int = rc.doomsday.ticks_remaining
	rc._arrive()
	rc._on_sub_ticked(tpr * 2)
	if rc.doomsday.ticks_remaining != ticks_after_nat:
		return "post-nationalization _on_sub_ticked stepped doomsday: %d -> %d" % [ticks_after_nat, rc.doomsday.ticks_remaining]
	if int(events["arrived"]) != 0 or int(events["round"]) != 0:
		return "post-nationalization _arrive()/_on_sub_ticked() were not no-ops: %s" % str(events)
	return "ok"


func test_overburn_solvency_guard_and_flagship_repair_solvency() -> String:
	# 1. Overburn fuel burn near debt ceiling: "fuel" returns WOULD_BANKRUPT, "auto" falls back to "hull".
	var rc := _rc(0, 360000, 0, 0)
	rc.ticks_per_round = 10
	rc.cr = 0
	rc.cargo = {"FUEL": 4}
	rc.ships[0]["hull_pct"] = 80
	var liq: int = int(rc.assess()["liquidation_value"])
	rc.doomsday.principal_debt = liq  # exactly solvent; burning 2 FUEL pushes insolvent
	var dep: Dictionary = rc.depart("mars")
	if not bool(dep["ok"]):
		return "setup depart failed: %s" % str(dep)
	rc.transit["delay_rounds"] = 1
	rc.transit["arrive_tick"] = int(rc.transit["arrive_tick"]) + 10

	var hud := OrbitalHUD.new(rc)
	var lp := M0Loop.new(hud)
	var sd_info: Dictionary = lp.storm_delay_info()
	if bool(sd_info.get("can_fuel", true)) or not bool(sd_info.get("can_hull", false)):
		return "storm_delay_info must flag can_fuel=false when fuel burn would bankrupt: %s" % str(sd_info)

	var ob_fuel: Dictionary = rc.overburn_storm_delay("fuel")
	if bool(ob_fuel["ok"]) or str(ob_fuel["reason"]) != "WOULD_BANKRUPT":
		return "explicit fuel overburn must return WOULD_BANKRUPT: %s" % str(ob_fuel)

	var ob_auto: Dictionary = rc.overburn_storm_delay("auto")
	if not bool(ob_auto["ok"]) or str(ob_auto["mode"]) != "hull" or int(rc.ships[0]["hull_pct"]) != 70:
		return "auto overburn must fall back to hull when fuel would bankrupt: %s ship=%s" % [str(ob_auto), str(rc.ships[0])]

	# When hull is too low AND fuel burn would bankrupt, "auto" returns WOULD_BANKRUPT.
	rc.ships[0]["hull_pct"] = 5
	rc.transit["delay_rounds"] = 1
	rc.transit["arrive_tick"] = int(rc.transit["arrive_tick"]) + 10
	var ob_auto_wb: Dictionary = rc.overburn_storm_delay("auto")
	if bool(ob_auto_wb["ok"]) or str(ob_auto_wb["reason"]) != "WOULD_BANKRUPT":
		return "auto overburn must return WOULD_BANKRUPT when fuel bankrupts and hull insufficient: %s" % str(ob_auto_wb)

	# 2. Hull repair: flagship ships[0] supported, WOULD_BANKRUPT guarded, repair_wingman stays auxiliary-only.
	var rc2 := _rc(0, 360000, 0, 0)
	rc2.cr = 1000
	rc2.ships[0]["hull_pct"] = 60  # missing 40 -> 400 CR repair cost
	var wm_only: Dictionary = rc2.repair_wingman(str(rc2.ships[0]["id"]))
	if bool(wm_only["ok"]) or str(wm_only["reason"]) != "WINGMAN_NOT_FOUND":
		return "repair_wingman must stay auxiliary-only for backwards compatibility: %s" % str(wm_only)
	rc2.doomsday.principal_debt = 800  # cr=1000, spending 400 -> 600 < 800
	var rep_wb: Dictionary = rc2.repair_ship(str(rc2.ships[0]["id"]))
	if bool(rep_wb["ok"]) or str(rep_wb["reason"]) != "WOULD_BANKRUPT" or rc2.cr != 1000 or int(rc2.ships[0]["hull_pct"]) != 60:
		return "repair_ship must reject WOULD_BANKRUPT without mutating state: %s" % str(rep_wb)
	rc2.doomsday.principal_debt = 0
	var rep_ok: Dictionary = rc2.repair_ship(str(rc2.ships[0]["id"]))
	if not bool(rep_ok["ok"]) or rc2.cr != 600 or int(rc2.ships[0]["hull_pct"]) != 100:
		return "repair_ship failed on flagship: %s cr=%d ship=%s" % [str(rep_ok), rc2.cr, str(rc2.ships[0])]
	return "ok"
