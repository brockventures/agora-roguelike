extends RefCounted
## Tests for Chapter11 assessment and filing (PR 1 of #10).

func _snap(cr: int, principal: int, cargo: Dictionary = {}, ships: Array = [], interest: int = 0, burn: int = 0) -> Dictionary:
	return {
		"cr": cr,
		"cargo": cargo,
		"ships": ships,
		"doomsday": {"principal_debt": principal, "accrued_interest": interest, "accrued_burn": burn},
	}

func test_constants() -> String:
	if Chapter11.LIQUIDATION_HAIRCUT_BPS != 5000 or Chapter11.FRESH_START_CR != 5000 or not Chapter11.AUTO_FILE:
		return "default constants changed"
	return "ok"

func test_boundary_debt_equals_value_is_solvent() -> String:
	var a := Chapter11.assess(_snap(1000, 1000))
	if a["insolvent"] or a["shortfall"] != 0:
		return "debt == value must be solvent, got %s" % str(a)
	var b := Chapter11.assess(_snap(1000, 1001))
	if not b["insolvent"] or b["shortfall"] != 1:
		return "debt == value+1 must be insolvent with shortfall 1, got %s" % str(b)
	return "ok"

func test_boundary_with_cargo_and_ships() -> String:
	# FRAG 15.0 x 3 = 45 -> 22 ; hull 101 -> 50 ; cr 10 => value 82
	var cargo := {"FRAG": 3}
	var ships := [{"hull_value_cr": 101}]
	if Chapter11.assess(_snap(10, 82, cargo, ships))["insolvent"]:
		return "debt 82 vs value 82 must be solvent"
	if not Chapter11.assess(_snap(10, 83, cargo, ships))["insolvent"]:
		return "debt 83 vs value 82 must be insolvent"
	return "ok"

func test_haircut_integer_floor() -> String:
	var a := Chapter11.assess(_snap(0, 0, {"FRAG": 3}, [{"hull_value_cr": 101}]))
	if a["breakdown"]["cargo"] != 22:
		return "cargo 45 at 50 percent should floor to 22, got %d" % a["breakdown"]["cargo"]
	if a["breakdown"]["ships"] != 50:
		return "hull 101 at 50 percent should floor to 50, got %d" % a["breakdown"]["ships"]
	if a["liquidation_value"] != 72:
		return "liquidation value should be 72, got %d" % a["liquidation_value"]
	return "ok"

func test_haircut_floors_per_line_not_in_aggregate() -> String:
	# Two hulls of 1 CR each: per-hull floor 0 + 0, not floor(2 * 0.5) = 1.
	var a := Chapter11.assess(_snap(0, 0, {}, [{"hull_value_cr": 1}, {"hull_value_cr": 1}]))
	if a["breakdown"]["ships"] != 0:
		return "expected per-hull floor (0), got %d" % a["breakdown"]["ships"]
	return "ok"

func test_total_debt_sums_all_three_buckets() -> String:
	var a := Chapter11.assess(_snap(0, 100, {}, [], 20, 3))
	if a["total_debt"] != 123:
		return "expected 123, got %d" % a["total_debt"]
	return "ok"

func test_assess_reads_live_doomsday_clock() -> String:
	var clock := DoomsdayClock.new(36000, 5000, 25, 300, 60)
	clock.step_ticks(3600)
	var snap := {"cr": 0, "cargo": {}, "ships": [], "doomsday": clock}
	var a := Chapter11.assess(snap)
	if a["total_debt"] != clock.get_total_debt():
		return "total_debt should match clock, got %d vs %d" % [a["total_debt"], clock.get_total_debt()]
	if not a["insolvent"]:
		return "no assets against debt should be insolvent"
	return "ok"

func test_assess_tolerates_missing_and_garbage_fields() -> String:
	var a := Chapter11.assess({})
	if a["insolvent"] or a["total_debt"] != 0:
		return "empty snapshot is solvent with no debt"
	var b := Chapter11.assess({"cr": -50, "cargo": {"UNOBTAINIUM": 9, "FRAG": -4}, "ships": ["x", {"hull_value_cr": -9}], "doomsday": 7})
	if b["liquidation_value"] != 0:
		return "garbage should value to 0, got %d" % b["liquidation_value"]
	return "ok"

func test_should_auto_file() -> String:
	if not Chapter11.should_auto_file(_snap(0, 1)):
		return "insolvent run should auto-file"
	if Chapter11.should_auto_file(_snap(1, 1)):
		return "solvent run should not auto-file"
	return "ok"

func test_should_auto_file_as_sim_clock_interrupt() -> String:
	var snap := _snap(0, 1)
	var sc := SimClock.new()
	sc.register_interrupt_hook(func(): return Chapter11.should_auto_file(snap))
	var executed := sc.step(0.1)
	if executed != 1 or not sc.paused or sc.auto_paused_reason != "interrupt":
		return "insolvency should halt SimClock after one sub-tick, got %d" % executed
	return "ok"

func test_file_keeps_profile_and_wipes_run() -> String:
	var profile := MetaProfile.new()
	profile.add_patent("p1")
	profile.add_unlock("u1")
	profile.add_contract("c1")
	profile.bankruptcies_filed = 1
	var snap := _snap(40, 9000, {"FUEL": 10}, [{"id": "big", "hull_value_cr": 500}], 100, 50)
	var r := Chapter11.file(snap, profile, 42)
	var run: Dictionary = r["new_run"]
	if run["cr"] != 5000 or not run["cargo"].is_empty():
		return "new run should be fresh-start CR with no cargo"
	if run["ships"].size() != 1:
		return "new run should have exactly one starter ship"
	if not run["debt_cleared"]:
		return "debt_cleared flag missing"
	var p: MetaProfile = r["profile"]
	if p.bankruptcies_filed != 2:
		return "bankruptcies_filed should be 2, got %d" % p.bankruptcies_filed
	if p.patents != ["p1"] or p.unlocks != ["u1"] or p.contracts != ["c1"]:
		return "profile contents must be kept"
	if profile.bankruptcies_filed != 1:
		return "input profile must not be mutated"
	var rep: Dictionary = r["report"]
	if rep["forfeited"]["cr"] != 40 or rep["forfeited"]["cargo"] != {"FUEL": 10} or rep["forfeited"]["ships"].size() != 1:
		return "report.forfeited wrong: %s" % str(rep["forfeited"])
	if rep["kept"]["patents"] != ["p1"] or rep["kept"]["bankruptcies_filed"] != 2:
		return "report.kept wrong: %s" % str(rep["kept"])
	if rep["debt_wiped"] != 9150:
		return "debt_wiped should be 9150, got %d" % rep["debt_wiped"]
	if not rep.has("next_seed") or rep["next_seed"] != run["seed"]:
		return "next_seed missing or inconsistent"
	if snap["cr"] != 40:
		return "input snapshot must not be mutated"
	var dd: Dictionary = run["doomsday"]
	if dd["principal_debt"] != 0 or dd["accrued_interest"] != 0 or dd["accrued_burn"] != 0:
		return "dict doomsday debt not zeroed"
	if snap["doomsday"]["principal_debt"] != 9000:
		return "input doomsday dict must not be mutated"
	return "ok"

func test_file_clears_clock_debt_but_not_ticks_or_stage() -> String:
	var clock := DoomsdayClock.new(10000, 3000, 25, 300, 100)
	clock.step_ticks(6000)
	var ticks := clock.ticks_remaining
	var stage := clock.stage
	var snap := {"cr": 0, "cargo": {}, "ships": [], "doomsday": clock}
	var r := Chapter11.file(snap, MetaProfile.new(), 1)
	if clock.get_total_debt() != 0:
		return "clock debt should be wiped, got %d" % clock.get_total_debt()
	if clock.ticks_remaining != ticks:
		return "ticks_remaining must be unchanged: %d -> %d" % [ticks, clock.ticks_remaining]
	if clock.stage != stage:
		return "stage must be unchanged"
	if r["new_run"]["doomsday"] != clock:
		return "new_run should carry the same clock"
	if Chapter11.assess({"cr": 5000, "cargo": {}, "ships": [], "doomsday": clock})["insolvent"]:
		return "fresh run should be solvent"
	return "ok"

func test_next_seed_deterministic() -> String:
	var a: int = Chapter11.file(_snap(0, 1), MetaProfile.new(), 777)["report"]["next_seed"]
	var b: int = Chapter11.file(_snap(0, 1), MetaProfile.new(), 777)["report"]["next_seed"]
	if a != b:
		return "same inputs must give same seed"
	if a != Chapter11.next_seed_for(777, 0):
		return "file() must use next_seed_for(run_seed, filings before)"
	if a < 0:
		return "seed should be non-negative"
	if a == Chapter11.next_seed_for(778, 0):
		return "different run_seed should change seed"
	if Chapter11.next_seed_for(777, 0) == Chapter11.next_seed_for(777, 1):
		return "different filing count should change seed"
	return "ok"


func test_file_bankruptcy_resets_sovereign_severance_and_audit_units() -> String:
	var rc := RunController.new(null, 42, null, {}, 30)
	rc.sovereign_severance_award = 500
	rc.audit_units_traded = 14
	rc.doomsday.add_principal(100000)
	rc.pending_bankruptcy = true
	var rep: Dictionary = rc.file_bankruptcy()
	if rep.is_empty():
		return "filing did not run"
	if rc.sovereign_severance_award != 0:
		return "sovereign_severance_award leaked into corp #2: %d" % rc.sovereign_severance_award
	if rc.audit_units_traded != 0:
		return "audit_units_traded leaked into corp #2: %d" % rc.audit_units_traded
	if rc.severance_award < 500:
		return "corp #1 should still receive its banked sovereign_severance_award, got %d" % rc.severance_award
	return "ok"


func test_forfeit_clears_player_state_on_rival_held_baron() -> String:
	var w := Barons.for_new_run()
	var ids: Array = w.ids()
	var bid: String = str(ids[0])
	var s: BaronState = w.state(bid)
	s.holder = "rival_a"
	s.treasury_shares = 50
	s.debt_cr = 700
	s.shares = {Takeover.PLAYER: 120, "rival_a": 500}
	s.scratch["tendered"] = 40
	s.scratch["tender"] = {"round": 3, "n": 40}
	s.scratch["claims"] = {Takeover.PLAYER: 500, "rival_a": 200}
	s.scratch["bids"] = {Takeover.PLAYER: {"qty": 10, "px": 5}, "rival_a": {"qty": 8, "px": 6}}
	var events: Array = Takeover.forfeit(w)
	if not events.is_empty():
		return "rival-held baron must not emit forfeit event: %s" % str(events)
	if s.holder != "rival_a" or s.treasury_shares != 50:
		return "rival holder/treasury_shares altered: holder=%s ts=%d" % [s.holder, s.treasury_shares]
	if s.shares.has(Takeover.PLAYER) or int(s.shares.get("rival_a", 0)) != 500:
		return "player shares leaked or rival shares lost: %s" % str(s.shares)
	if s.scratch.has("tendered") or s.scratch.has("tender"):
		return "player tender scratch leaked on rival-held baron: %s" % str(s.scratch)
	var cl: Dictionary = Takeover.claims(w, bid)
	if cl.has(Takeover.PLAYER) or int(cl.get("rival_a", 0)) != 200 or s.debt_cr != 200:
		return "player claim leaked or debt_cr wrong: claims=%s debt=%d" % [str(cl), s.debt_cr]
	var bids = s.scratch.get("bids", {})
	if not (bids is Dictionary) or (bids as Dictionary).has(Takeover.PLAYER) or not (bids as Dictionary).has("rival_a"):
		return "player bid leaked or rival bid lost: %s" % str(bids)
	return "ok"


func test_bankruptcy_awards_severance_per_baron_once_per_run() -> String:
	var rc := RunController.new(null, 99, null, {}, 30)
	rc.world = Barons.for_new_run()
	var bid1: String = str(rc.world.ids()[0])
	var bid2: String = str(rc.world.ids()[1])
	# Corp #1 holds bid1 and files Chapter 11 -> scores bid1 once.
	rc.world.state(bid1).holder = Takeover.PLAYER
	rc.doomsday.add_principal(500000)
	rc.pending_bankruptcy = true
	if rc.file_bankruptcy().is_empty():
		return "corp #1 filing did not run"
	if rc.barons_broken_award != 1 or rc.profile.barons_broken != 1:
		return "corp #1 should score 1 baron, got award=%d profile=%d" % [rc.barons_broken_award, rc.profile.barons_broken]
	# Persist/restore across JSON to confirm _barons_scored survives save/load.
	var saved_rc: Dictionary = JSON.parse_string(JSON.stringify(rc.to_dict()))
	var rc2 := RunController.from_dict(saved_rc)
	rc2.world = Barons.for_new_run()
	# Corp #2 retakes bid1 only and files Chapter 11 -> must NOT re-score bid1.
	rc2.world.state(bid1).holder = Takeover.PLAYER
	rc2.doomsday.add_principal(500000)
	rc2.pending_bankruptcy = true
	if rc2.file_bankruptcy().is_empty():
		return "corp #2 filing did not run"
	if rc2.barons_broken_award != 0 or rc2.profile.barons_broken != 1:
		return "retaken baron was double-scored: award=%d profile=%d" % [rc2.barons_broken_award, rc2.profile.barons_broken]
	# Corp #3 holds both bid1 (already scored) and bid2 (new) -> scores only bid2 (+1).
	rc2.world.state(bid1).holder = Takeover.PLAYER
	rc2.world.state(bid2).holder = Takeover.PLAYER
	rc2.doomsday.add_principal(500000)
	rc2.pending_bankruptcy = true
	if rc2.file_bankruptcy().is_empty():
		return "corp #3 filing did not run"
	if rc2.barons_broken_award != 1 or rc2.profile.barons_broken != 2:
		return "expected only newly broken baron scored: award=%d profile=%d" % [rc2.barons_broken_award, rc2.profile.barons_broken]
	return "ok"


func test_file_bankruptcy_preserves_active_sovereign_when_rescue_open() -> String:
	# 1. With rescue open, filing Chapter 11 must NOT skip the Sovereign boss and must reset keep_bps to 10000.
	var rc := RunController.new(null, 123, DoomsdayClock.new(360000, 0, 0, 0), {}, 10)
	rc.attach_sovereign()
	rc.world = Barons.for_new_run()
	for id in rc.world.ids():
		Takeover.take(rc.world, id, Takeover.PLAYER, rc)
	if not rc.open_rescue() or rc.sovereign == null or not rc.sovereign.is_active():
		return "failed to activate sovereign takeover before bankruptcy"
	# Finish phase 1 so keep_bps drops to 6000 before filing.
	rc.cr = 100000
	var p1_site: String = str(rc.rescue.current()["site"])
	for c in rc.rescue.remaining():
		rc.cargo = {c: int(rc.rescue.remaining()[c])}
		rc.rescue.deposit(rc, p1_site, 1)
	if rc.rescue.keep_bps == RescueProject.FULL_SPEED_BPS:
		return "expected keep_bps slowed below 10000 after phase 1"
	rc.sovereign.ticks_remaining = 5
	rc.doomsday.add_principal(500000)
	rc.pending_bankruptcy = true
	var rep: Dictionary = rc.file_bankruptcy()
	if rep.is_empty():
		return "filing did not run"
	if rc.sovereign == null or not rc.sovereign.is_active():
		return "Chapter 11 illegally skipped active SovereignTakeover while rescue was open"
	if rc.rescue.keep_bps != RescueProject.FULL_SPEED_BPS:
		return "expected rescue.keep_bps reset to 10000 after losing monopoly via Ch.11, got %d" % rc.rescue.keep_bps
	if not rc.sovereign_enabled:
		return "sovereign_enabled should stay true on Corp #2"
	# Advancing past remaining decree ticks must still nationalize Corp #2.
	rc.sim_clock.resume()
	rc.sim_clock.step(0.2)
	if not rc.is_nationalized() or not rc.is_run_over():
		return "preserved sovereign decree did not nationalize Corp #2 when countdown hit 0"

	# 2. Without rescue (standalone sovereign), filing Chapter 11 still clears sovereign.
	var rc_no_rescue := RunController.new(null, 124, DoomsdayClock.new(360000, 0, 0, 0), {}, 10)
	rc_no_rescue.attach_sovereign()
	rc_no_rescue.sovereign = SovereignTakeover.load_default()
	rc_no_rescue.sovereign.start(0)
	rc_no_rescue.doomsday.add_principal(500000)
	rc_no_rescue.pending_bankruptcy = true
	if rc_no_rescue.file_bankruptcy().is_empty():
		return "standalone filing did not run"
	if rc_no_rescue.sovereign != null:
		return "sovereign without rescue leaked onto Corp #2 after Chapter 11"
	return "ok"


func test_rounds_survived_award_bounded_by_doomsday_elapsed_and_cap() -> String:
	# 1. With rescue active and doomsday halted/slowed, idling sim_clock must not inflate rounds_survived_award.
	var rc := RunController.new(null, 265, DoomsdayClock.new(108000, 0, 0, 0), {}, 900)
	rc.world = Barons.for_new_run()
	for id in rc.world.ids():
		Takeover.take(rc.world, id, Takeover.PLAYER, rc)
	rc.open_rescue()
	# Simulate 20 rounds of doomsday elapsed, then 200 rounds of halted sim_clock idling.
	rc.doomsday.ticks_remaining = rc.doomsday.total_ticks - 20 * 900
	rc.sim_clock.total_ticks = 220 * 900
	rc.end_run("manual")
	if rc.rounds_survived_award != 20:
		return "expected rounds_survived_award bounded by doomsday elapsed (20), got %d" % rc.rounds_survived_award

	# 2. Even without rescue, rounds_survived_award is capped at DEFAULT_RUN_ROUNDS (120).
	var rc_cap := RunController.new(null, 266, DoomsdayClock.new(200000, 0, 0, 0), {}, 900)
	rc_cap.doomsday.ticks_remaining = rc_cap.doomsday.total_ticks - 180 * 900
	rc_cap.sim_clock.total_ticks = 180 * 900
	rc_cap.end_run("manual")
	if rc_cap.rounds_survived_award != DoomsdayClock.DEFAULT_RUN_ROUNDS:
		return "expected rounds_survived_award capped at %d, got %d" % [DoomsdayClock.DEFAULT_RUN_ROUNDS, rc_cap.rounds_survived_award]
	return "ok"


func test_insolvency_grace_ticks_do_not_grant_food_spoilage_immunity() -> String:
	var mods := {"bankruptcy_grace_ticks": {"add": 10, "mul_bps": 10000}}
	var rc := RunController.new(null, 259, DoomsdayClock.new(36000, 0, 0, 0), mods, 4)
	rc.cr = 100
	rc.docked_at = "earth"
	rc.cargo = {"FOOD": 100}
	var arrived_info: Array = []
	rc.transit_arrived.connect(func(info: Dictionary): arrived_info.append(info))
	if not bool(rc.depart("ceres")["ok"]):
		return "depart earth->ceres failed"
	var liq: int = int(rc.assess()["liquidation_value"])
	rc.doomsday.principal_debt = liq + 100  # already insolvent, inside grace window
	rc.advance(rc.sim_clock.tick_delta + 0.0001)
	if rc.insolvent_ticks <= 0 or rc.pending_bankruptcy:
		return "expected active insolvency grace tick before arrival: ticks=%d pending=%s" % [rc.insolvent_ticks, str(rc.pending_bankruptcy)]
	rc._arrive()
	if int(rc.cargo.get("FOOD", 0)) != 85:
		return "insolvency grace ticks granted free FOOD spoilage immunity: food=%d" % int(rc.cargo.get("FOOD", 0))
	if arrived_info.is_empty() or int(arrived_info[0].get("decayed_food", 0)) != 15 or bool(arrived_info[0].get("decay_clamped", false)):
		return "unexpected arrival decay info during grace ticks: %s" % str(arrived_info)
	return "ok"


func test_file_bankruptcy_mid_transit_resets_transit_and_docks_corp2() -> String:
	var rc := RunController.new(null, 267, DoomsdayClock.new(36000, 0, 0, 0), {}, 10)
	rc.cr = 10000
	rc.docked_at = "earth"
	var dep: Dictionary = rc.depart("mars")
	if not bool(dep.get("ok", false)) or not rc.is_in_transit() or rc.docked_at != "":
		return "setup: expected ship in transit, dep=%s" % str(dep)
	rc.doomsday.add_principal(500000)
	rc.pending_bankruptcy = true
	var rep: Dictionary = rc.file_bankruptcy()
	if rep.is_empty():
		return "mid-transit filing did not run"
	if rc.is_in_transit() or not rc.transit.is_empty():
		return "mid-transit Chapter 11 stranded Corp #2 in flight: transit=%s" % str(rc.transit)
	if not (rc.docked_at in Transit.STATIONS) or rc.docked_at != Transit.STATIONS[0]:
		return "expected Corp #2 docked at %s, got '%s'" % [Transit.STATIONS[0], rc.docked_at]
	# Already-docked filing at a valid station keeps that station.
	rc.docked_at = "mars"
	rc.doomsday.add_principal(500000)
	rc.pending_bankruptcy = true
	if rc.file_bankruptcy().is_empty():
		return "docked filing did not run"
	if rc.docked_at != "mars" or not rc.transit.is_empty():
		return "expected docked station 'mars' preserved, got '%s'" % rc.docked_at
	return "ok"


func test_short_equity_asset_and_liability_assessment() -> String:
	# Snapshot without short_equity_cr omits breakdown.short_equity (bit-identical to legacy).
	var base := Chapter11.assess(_snap(1000, 500))
	if (base["breakdown"] as Dictionary).has("short_equity"):
		return "snapshot without short_equity_cr must omit breakdown.short_equity"

	# Positive short equity counts at 100% (cash margin, no haircut).
	var pos_snap := _snap(700, 1000)
	pos_snap["short_equity_cr"] = 300
	var pos_a := Chapter11.assess(pos_snap)
	if pos_a["insolvent"] or int(pos_a["liquidation_value"]) != 1000 or int(pos_a["total_debt"]) != 1000:
		return "positive short equity should count at 100%% without haircut: %s" % str(pos_a)
	if int(pos_a["breakdown"].get("short_equity", -1)) != 300:
		return "breakdown.short_equity mismatch for positive equity: %s" % str(pos_a["breakdown"])

	# Negative short equity adds zero to liquidation_value and adds |equity| to total_debt.
	var neg_snap := _snap(1000, 800)
	neg_snap["short_equity_cr"] = -200
	var neg_eq := Chapter11.assess(neg_snap)
	if neg_eq["insolvent"] or int(neg_eq["liquidation_value"]) != 1000 or int(neg_eq["total_debt"]) != 1000:
		return "boundary debt(800)+short_liability(200)==liq(1000) must be solvent: %s" % str(neg_eq)
	if int(neg_eq["breakdown"].get("short_equity", 0)) != -200:
		return "breakdown.short_equity mismatch for negative equity: %s" % str(neg_eq["breakdown"])

	neg_snap["short_equity_cr"] = -201
	var neg_ins := Chapter11.assess(neg_snap)
	if not neg_ins["insolvent"] or int(neg_ins["total_debt"]) != 1001 or int(neg_ins["shortfall"]) != 1:
		return "underwater short liability pushing debt>liq must trigger insolvency: %s" % str(neg_ins)
	return "ok"
