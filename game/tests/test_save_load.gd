extends RefCounted
## Tests for atomic save/load and the persistent meta profile (#35).

const TMP_ROOT := "user://test_tmp"
const FRAME: float = 1.0 / 60.0 + 0.0001
var _counter: int = 0


func _store() -> SaveStore:
	_counter += 1
	var dir := "%s/save_%d_%d" % [TMP_ROOT, Time.get_ticks_usec(), _counter]
	return SaveStore.new(dir)


func _cleanup(store: SaveStore) -> void:
	_rm_rf(store.dir)
	DirAccess.remove_absolute(TMP_ROOT)  # only succeeds once empty


static func _rm_rf(path: String) -> void:
	var d := DirAccess.open(path)
	if d == null:
		return
	for f in d.get_files():
		DirAccess.remove_absolute(path.path_join(f))
	for sub in d.get_directories():
		_rm_rf(path.path_join(sub))
	DirAccess.remove_absolute(path)


## JSON text round trip, as a real save file would do to the data.
static func _json(d: Dictionary) -> Dictionary:
	return JSON.parse_string(JSON.stringify(d))


func _busy_run() -> Dictionary:
	var s := Replay.Session.new(11)
	s.dispatch(M0Loop.ACT_TAB_NEXT)
	s.advance_frames(40)
	s.dispatch(M0Loop.ACT_RIGHT)
	s.dispatch(M0Loop.ACT_SUBMIT)
	s.controller.cargo["ORE"] = 12
	s.controller.cr -= 345
	s.advance_frames(1000)
	return {"s": s}


func test_layout_is_fixed_and_documented() -> String:
	var st := SaveStore.new("user://saves")
	if st.profile_path() != "user://saves/profile.json" or st.run_path() != "user://saves/run_slot_0.json":
		return "unexpected layout: %s %s" % [st.profile_path(), st.run_path()]
	if SaveStore.SCHEMA_VERSION < 1:
		return "schema version missing"
	return "ok"


func test_profile_roundtrip_with_perks() -> String:
	var st := _store()
	var p := MetaProfile.new()
	p.add_patent("hull_a")
	p.add_unlock("seed_capital")
	p.add_contract("c1")
	p.severance_points = 7
	p.runs_completed = 2
	p.bankruptcies_filed = 1
	if st.save_profile(p) != OK:
		_cleanup(st)
		return "save_profile failed"
	var q := st.load_profile()
	_cleanup(st)
	if q == null or q.to_dict() != p.to_dict():
		return "profile did not roundtrip: %s" % str(q.to_dict() if q != null else null)
	return "ok"


func test_missing_profile_loads_null() -> String:
	var st := _store()
	if st.load_profile() != null:
		return "no file should give null"
	return "ok"


func test_sim_and_doomsday_clock_roundtrip() -> String:
	var s: Replay.Session = _busy_run()["s"]
	var rc: RunController = s.controller
	var c2 := SimClock.from_dict(_json(rc.sim_clock.to_dict()))
	if RunSave.canonical(c2.to_dict()) != RunSave.canonical(rc.sim_clock.to_dict()):
		return "SimClock differs"
	var d2 := DoomsdayClock.from_dict(_json(rc.doomsday.to_dict()))
	if RunSave.canonical(d2.to_dict()) != RunSave.canonical(rc.doomsday.to_dict()):
		return "DoomsdayClock differs"
	if rc.sim_clock.total_ticks <= 0:
		return "fixture should have advanced the clock"
	return "ok"


func test_station_market_roundtrip_after_trading() -> String:
	var m := StationMarket.new()
	var r: Dictionary = m.execute("mars", "ORE", "BUY", 30, 99999.0)
	if int(r["filled"]) <= 0:
		return "fixture trade did not fill"
	var m2 := StationMarket.from_dict(_json(m.to_dict()))
	if RunSave.canonical(m2.to_dict()) != RunSave.canonical(m.to_dict()):
		return "market differs after roundtrip"
	if m2.books.size() != m.books.size():
		return "book count differs"
	# Behaviour matches, not just the dict: the same sweep gives the same quote.
	var qa: Dictionary = m.sweep_quote("mars", "ORE", "BUY", 50, 99999.0)
	var qb: Dictionary = m2.sweep_quote("mars", "ORE", "BUY", 50, 99999.0)
	if qa != qb:
		return "sweep differs: %s vs %s" % [str(qa), str(qb)]
	return "ok"


func test_bags_mid_streak_survives_save_load() -> String:
	var a := Bags.new("n", null, 77)
	var b_hits: Array = []
	# Mid-bag, plus a varying-p stream with a live credit accumulator.
	for i in 13:
		a.draw("piracy", "f1", 0.1)
		a.draw("hazard", "f1", 0.0123456)
	a.force("piracy", [true, false])
	var b := Bags.new()
	b.from_dict(_json(a.to_dict()))
	if RunSave.canonical(b.to_dict()) != RunSave.canonical(a.to_dict()):
		return "bags dict differs after roundtrip"
	for i in 120:
		var x: bool = a.draw("piracy", "f1", 0.1)
		var y: bool = b.draw("piracy", "f1", 0.1)
		var x2: bool = a.draw("hazard", "f1", 0.0123456)
		var y2: bool = b.draw("hazard", "f1", 0.0123456)
		if x != y or x2 != y2:
			return "draw %d diverged after restore" % i
		b_hits.append(x)
	if a.stats("piracy", "f1") != b.stats("piracy", "f1"):
		return "stats diverged"
	if not b_hits.has(true):
		return "fixture drew no hits"
	return "ok"


func test_bags_streak_bound_holds_across_a_save() -> String:
	# p=0.1 -> bag of 10 with one hit per run: never more than 18 misses in a row,
	# even when a save/load lands in the middle of the streak.
	var a := Bags.new("n", null, 5)
	var run_len: int = 0
	var worst: int = 0
	for i in 400:
		if i % 7 == 0:
			var b := Bags.new()
			b.from_dict(_json(a.to_dict()))
			a = b
		if a.draw("e", "f", 0.1):
			run_len = 0
		else:
			run_len += 1
			worst = maxi(worst, run_len)
	if worst > 18:
		return "streak of %d misses breaks the bad-luck bound" % worst
	return "ok"


func test_full_run_roundtrip_through_file() -> String:
	var st := _store()
	var s: Replay.Session = _busy_run()["s"]
	for i in 20:
		s.bags.draw("piracy", "f1", 0.2)
	var before: String = s.state_hash()
	if st.save_run(s.controller, s.loop.market, s.bags) != OK:
		_cleanup(st)
		return "save_run failed"
	var r: Dictionary = st.load_run()
	_cleanup(st)
	if not bool(r["ok"]):
		return "load_run failed: %s" % str(r["error"])
	var after: String = RunSave.state_hash(r["controller"], r["market"], r["bags"])
	if before != after:
		return "state hash changed across save/load"
	var rc: RunController = r["controller"]
	if rc.cr != s.controller.cr or rc.cargo.get("ORE", 0) != 12 or rc.sim_clock.total_ticks != s.controller.sim_clock.total_ticks:
		return "ledger/cargo/clock mismatch"
	# The restored run keeps ticking identically.
	s.controller.advance(0.5)
	rc.advance(0.5)
	if RunSave.canonical(s.controller.to_dict()) != RunSave.canonical(rc.to_dict()):
		return "restored run diverged when advanced"
	return "ok"


func test_save_leaves_no_temp_file() -> String:
	var st := _store()
	var p := MetaProfile.new()
	if st.save_profile(p) != OK:
		_cleanup(st)
		return "save failed"
	var tmp_exists := FileAccess.file_exists(st.profile_path() + SaveStore.TMP_SUFFIX)
	_cleanup(st)
	return "temp file left behind" if tmp_exists else "ok"


func test_failed_write_keeps_previous_save() -> String:
	var st := _store()
	var p := MetaProfile.new()
	p.severance_points = 5
	if st.save_profile(p) != OK:
		_cleanup(st)
		return "first save failed"
	var original := FileAccess.get_file_as_string(st.profile_path())
	p.severance_points = 99
	st.simulate_write_failure = true
	var err: Error = st.save_profile(p)
	st.simulate_write_failure = false
	var now := FileAccess.get_file_as_string(st.profile_path())
	var tmp_left := FileAccess.file_exists(st.profile_path() + SaveStore.TMP_SUFFIX)
	var loaded := st.load_profile()
	_cleanup(st)
	if err == OK:
		return "failed write reported OK"
	if now != original:
		return "failed write damaged the existing save"
	if tmp_left:
		return "failed write left a temp file"
	if loaded == null or loaded.severance_points != 5:
		return "old save no longer loads"
	return "ok"


func test_failed_run_write_keeps_previous_run() -> String:
	var st := _store()
	var s: Replay.Session = _busy_run()["s"]
	st.save_run(s.controller, s.loop.market, s.bags)
	var original := FileAccess.get_file_as_string(st.run_path())
	s.advance_frames(300)
	st.simulate_write_failure = true
	var err: Error = st.save_run(s.controller, s.loop.market, s.bags)
	var same := FileAccess.get_file_as_string(st.run_path()) == original
	_cleanup(st)
	return "ok" if (err != OK and same) else "run save not atomic (err=%d same=%s)" % [err, str(same)]


func test_schema_version_mismatch_rejected() -> String:
	var st := _store()
	DirAccess.make_dir_recursive_absolute(st.dir)
	var f := FileAccess.open(st.profile_path(), FileAccess.WRITE)
	f.store_string(JSON.stringify({"schema_version": SaveStore.SCHEMA_VERSION + 1, "kind": "profile", "data": {"severance_points": 3}}))
	f.close()
	var r: Dictionary = st.read(st.profile_path(), SaveStore.KIND_PROFILE)
	var prof := st.load_profile()
	_cleanup(st)
	if bool(r["ok"]):
		return "future schema version was accepted"
	if not str(r["error"]).contains("schema_version"):
		return "error should name schema_version: %s" % str(r["error"])
	if prof != null:
		return "load_profile must not return a profile from a rejected file"
	return "ok"


func test_corrupt_wrong_kind_and_missing_rejected() -> String:
	var st := _store()
	DirAccess.make_dir_recursive_absolute(st.dir)
	var f := FileAccess.open(st.run_path(), FileAccess.WRITE)
	f.store_string("{not json")
	f.close()
	var r1: Dictionary = st.load_run()
	st.save_profile(MetaProfile.new())
	var r2: Dictionary = st.read(st.profile_path(), SaveStore.KIND_RUN)
	var r3: Dictionary = st.read(st.dir.path_join("nope.json"), SaveStore.KIND_RUN)
	var f2 := FileAccess.open(st.run_path(), FileAccess.WRITE)
	f2.store_string(JSON.stringify({"schema_version": 1, "kind": "run", "data": {"controller": {}}}))
	f2.close()
	var r4: Dictionary = st.load_run()
	_cleanup(st)
	if bool(r1["ok"]) or not str(r1["error"]).begins_with("corrupt"):
		return "corrupt file not rejected cleanly: %s" % str(r1)
	if bool(r2["ok"]) or not str(r2["error"]).contains("kind"):
		return "wrong kind accepted: %s" % str(r2)
	if bool(r3["ok"]) or r3["error"] != "missing":
		return "missing file: %s" % str(r3)
	if bool(r4["ok"]):
		return "incomplete run data accepted"
	return "ok"


# --- MainScene wiring ---

func test_main_autosaves_each_round_and_resumes() -> String:
	var st := _store()
	var main := MainScene.new()
	main.enable_persistence(st)
	main.start_new_run(21)
	main.controller.cargo["ORE"] = 5
	if st.has_run():
		_cleanup(st)
		return "nothing should be saved before the first round"
	var rpt: int = main.controller.ticks_per_round
	var guard: int = 0
	while main.controller.get_current_round() < 1 and guard < 100:
		main.loop.advance(0.25)
		guard += 1
	if not st.has_run() or FileAccess.file_exists(st.profile_path()) == false:
		_cleanup(st)
		return "round advance did not autosave run and profile (rpt=%d)" % rpt
	var saved_ticks: int = main.controller.sim_clock.total_ticks
	var main2 := MainScene.new()
	main2.enable_persistence(st)
	var ok := main2.continue_saved_run()
	var ticks2: int = main2.controller.sim_clock.total_ticks if ok else -1
	var ore: int = int(main2.controller.cargo.get("ORE", 0)) if ok else -1
	var seed2: int = main2.controller.run_seed if ok else -1
	_cleanup(st)
	main.free()
	main2.free()
	if not ok or ticks2 < rpt or ticks2 > saved_ticks or ore != 5 or seed2 != 21:
		return "resume failed: ok=%s ticks=%d ore=%d seed=%d" % [str(ok), ticks2, ore, seed2]
	return "ok"


func test_main_loads_profile_at_startup_and_saves_on_quit() -> String:
	var st := _store()
	var prof := MetaProfile.new()
	prof.add_unlock("seed_capital")
	prof.severance_points = 4
	st.save_profile(prof)
	var main := MainScene.new()
	main.enable_persistence(st)
	var rc := main.start_new_run(3)
	var has_perk: bool = rc.profile.has_unlock("seed_capital") and rc.profile.severance_points == 4
	rc.profile.severance_points = 9
	main._notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	var again := st.load_profile()
	var persisted: bool = again != null and again.severance_points == 9 and again.has_unlock("seed_capital")
	var run_saved := st.has_run()
	_cleanup(st)
	main.free()
	if not has_perk:
		return "profile from disk not applied to the new run"
	if not persisted or not run_saved:
		return "quit did not persist profile and run"
	return "ok"


func test_main_without_persistence_never_writes() -> String:
	var main := MainScene.new()
	main.start_new_run(1)
	var wrote := main.save_all()
	var no_store: bool = main.save_store == null
	main.free()
	return "ok" if (not wrote and no_store) else "save_all without a store must be a no-op"


func test_perk_purchase_and_commission_retain_persist_immediately_via_action_handled() -> String:
	var st := _store()
	var main := MainScene.new()
	main.enable_persistence(st)
	main.start_new_run(222)
	main.controller.profile.severance_points = 500
	main.controller.profile.skeletons = 2
	var handled: Array[String] = []
	main.loop.action_handled.connect(func(act: String): handled.append(act))
	# Trigger collapse -> OVERLAY_COLLAPSED / PHASE_SUMMARY.
	main.controller.doomsday.ticks_remaining = 1
	main.loop.advance(FRAME)
	if main.loop.overlay_state != M0Loop.OVERLAY_COLLAPSED:
		_cleanup(st)
		main.free()
		return "expected OVERLAY_COLLAPSED after collapse, got %s" % main.loop.overlay_state
	# Advance from PHASE_SUMMARY to PHASE_PERKS.
	if not main.loop.dispatch_action(M0Loop.ACT_SUBMIT) or main.loop.collapse_phase != M0Loop.PHASE_PERKS:
		_cleanup(st)
		main.free()
		return "failed to open PHASE_PERKS from summary"
	if handled.is_empty() or handled[handled.size() - 1] != M0Loop.ACT_SUBMIT:
		_cleanup(st)
		main.free()
		return "collapsed summary action did not emit action_handled"
	# Select and purchase the first affordable perk (e.g. corrupt_regulator).
	var p_rows: Array = main.loop.perk_rows()
	var buy_idx: int = -1
	var bought_id: String = ""
	for i in p_rows.size():
		if bool(p_rows[i]["can_buy"]):
			buy_idx = i
			bought_id = str(p_rows[i]["id"])
			break
	if buy_idx < 0:
		_cleanup(st)
		main.free()
		return "no affordable perk found in perk_rows()"
	main.loop.perk_cursor = buy_idx
	handled.clear()
	if not main.loop.dispatch_action(M0Loop.ACT_SUBMIT):
		_cleanup(st)
		main.free()
		return "perk purchase dispatch_action returned false"
	if not handled.has(M0Loop.ACT_SUBMIT):
		_cleanup(st)
		main.free()
		return "perk purchase in OVERLAY_COLLAPSED did not emit action_handled"
	var disk_after_perk: MetaProfile = st.load_profile()
	if disk_after_perk == null or not disk_after_perk.has_unlock(bought_id):
		_cleanup(st)
		main.free()
		return "perk purchase '%s' did not persist immediately to disk" % bought_id
	# Open Ministry hearing and retain the first available commissioner.
	main.loop.open_hearing()
	var c_rows: Array = main.loop.commission_rows()
	var retain_idx: int = -1
	var retained_id: String = ""
	for i in c_rows.size():
		if bool(c_rows[i]["can_retain"]):
			retain_idx = i
			retained_id = str(c_rows[i]["id"])
			break
	if retain_idx < 0:
		_cleanup(st)
		main.free()
		return "no retainable commissioner found in commission_rows()"
	main.loop.hearing_cursor = retain_idx
	handled.clear()
	if not main.loop.dispatch_action(M0Loop.ACT_SUBMIT):
		_cleanup(st)
		main.free()
		return "commissioner retain dispatch_action returned false"
	if not handled.has(M0Loop.ACT_SUBMIT):
		_cleanup(st)
		main.free()
		return "commissioner retain in OVERLAY_COLLAPSED did not emit action_handled"
	var disk_after_comm: MetaProfile = st.load_profile()
	if disk_after_comm == null or not disk_after_comm.consultants.has(retained_id):
		_cleanup(st)
		main.free()
		return "commissioner retainer '%s' did not persist immediately to disk" % retained_id
	# Advance CONTINUE in hearing to restart into Run 2 and verify _on_run_restarted saves immediately.
	var old_seed: int = main.controller.run_seed
	main.loop.hearing_cursor = c_rows.size()
	if not main.loop.dispatch_action(M0Loop.ACT_SUBMIT):
		_cleanup(st)
		main.free()
		return "CONTINUE in hearing did not restart run"
	var new_seed: int = main.controller.run_seed
	var saved_run: Dictionary = st.load_run()
	_cleanup(st)
	main.free()
	if new_seed == old_seed:
		return "start_next_run did not create a fresh run seed"
	if not bool(saved_run.get("ok", false)):
		return "restarted run was not saved immediately: %s" % str(saved_run.get("error", ""))
	var disk_rc: RunController = saved_run["controller"]
	if disk_rc.run_seed != new_seed or disk_rc.is_collapsed():
		return "saved run on disk is stale after restart: seed=%d vs %d collapsed=%s" % [disk_rc.run_seed, new_seed, str(disk_rc.is_collapsed())]
	if not disk_rc.profile.has_unlock(bought_id) or not disk_rc.profile.consultants.has(retained_id):
		return "saved restarted run missing persisted perk/retainer"
	return "ok"


func test_enforcement_commission_stage_roundtrip_no_drift_or_false_transition() -> String:
	var prof := MetaProfile.new()
	prof.consultants.append("enforcement")
	var clock := DoomsdayClock.new(10000, 0, 0, 0)
	var rc := RunController.new(prof, 77, clock)
	if rc.doomsday.unstable_ratio_bps != 7000:
		return "expected enforcement unstable_ratio_bps 7000, got %d" % rc.doomsday.unstable_ratio_bps
	# 72% remaining: NORMAL under Enforcement (70%), UNSTABLE under default (75%).
	rc.doomsday.step_ticks(2800)
	if rc.doomsday.ticks_remaining != 7200 or rc.doomsday.stage != DoomsdayClock.Stage.NORMAL:
		return "fixture unexpected state: rem=%d stage=%d" % [rc.doomsday.ticks_remaining, int(rc.doomsday.stage)]
	var mkt := StationMarket.new()
	var bags := Bags.new("n", null, 77)
	var before_hash: String = RunSave.state_hash(rc, mkt, bags)
	var restored: Dictionary = RunSave.restore(_json(RunSave.capture(rc, mkt, bags)))
	if not bool(restored.get("ok", false)):
		return "restore failed: %s" % str(restored.get("error", ""))
	var rc2: RunController = restored["controller"]
	if rc2.doomsday.unstable_ratio_bps != 7000:
		return "restored unstable_ratio_bps=%d" % rc2.doomsday.unstable_ratio_bps
	if rc2.doomsday.stage != DoomsdayClock.Stage.NORMAL:
		return "restored stage drifted to %d (expected NORMAL)" % int(rc2.doomsday.stage)
	var after_hash: String = RunSave.state_hash(rc2, restored["market"], restored["bags"])
	if after_hash != before_hash:
		return "state_hash drifted across Enforcement save/load"
	var transitions: Array = []
	rc2.stage_changed.connect(func(old_s: int, new_s: int): transitions.append([old_s, new_s]))
	rc2.advance(FRAME)
	if not transitions.is_empty():
		return "false stage transition on tick 1 after Enforcement restore: %s" % str(transitions)
	return "ok"


func test_continue_saved_run_applies_newly_purchased_perks_from_profile() -> String:
	var st := _store()
	var main := MainScene.new()
	main.enable_persistence(st)
	main.start_new_run(267)
	var base_burn: int = main.controller.doomsday.base_burn_per_second
	# Advance to round 1 so both run_slot_0.json and profile.json are written with no perks.
	var guard: int = 0
	while main.controller.get_current_round() < 1 and guard < 100:
		main.loop.advance(0.25)
		guard += 1
	if not st.has_run():
		_cleanup(st)
		main.free()
		return "round advance did not autosave run"
	# Simulate perks bought and saved to profile.json after the last run autosave.
	var newer: MetaProfile = st.load_profile()
	newer.add_unlock("fuel_hedge")
	newer.add_unlock("corporate_shielding")
	newer.first_run_lift_granted = true
	st.save_profile(newer)
	var main2 := MainScene.new()
	main2.enable_persistence(st)
	var resumed: bool = main2.continue_saved_run()
	var disc: int = main2.controller.fuel_discount_bps() if resumed else -1
	var burn_bps: int = main2.controller.doomsday.burn_per_second_bps if resumed else -1
	var lift_flag: bool = main2.controller.profile.first_run_lift_granted if resumed else false
	var has_perk_mod: bool = main2.controller.perk_modifiers.has("fuel_discount_bps") if resumed else false
	_cleanup(st)
	main.free()
	main2.free()
	if not resumed:
		return "continue_saved_run returned false"
	if disc != 1000 or not has_perk_mod:
		return "continue_saved_run did not apply newly purchased fuel_hedge: disc=%d has_mod=%s" % [disc, str(has_perk_mod)]
	if burn_bps <= 0 or burn_bps >= base_burn * Parachutes.BPS:
		return "continue_saved_run did not apply newly purchased corporate_shielding: burn_bps=%d base=%d" % [burn_bps, base_burn]
	if not lift_flag:
		return "continue_saved_run did not keep first_run_lift_granted from profile.json"
	return "ok"


func test_run_persistence_delegation() -> String:
	var st := _store()
	var main := MainScene.new()
	main.enable_persistence(st)
	var rc := main.start_new_run(280)
	var ok_type: bool = main.run_persistence is RunPersistence
	var ok_store: bool = main.save_store == main.run_persistence.save_store and main.save_store == st
	var ok_bags: bool = main.bags == main.run_persistence.bags and main.bags != null
	var saved: bool = main.save_all()
	var has_file: bool = st.has_run() and FileAccess.file_exists(st.profile_path())
	var seed_val: int = RunPersistence.initial_run_seed()
	var ok_seed: bool = seed_val >= 0 and main.controller == rc
	_cleanup(st)
	main.free()
	if not ok_type or not ok_store or not ok_bags:
		return "RunPersistence aliases mismatched (type=%s store=%s bags=%s)" % [str(ok_type), str(ok_store), str(ok_bags)]
	if not saved or not has_file or not ok_seed:
		return "RunPersistence save_all/initial_run_seed failed (saved=%s file=%s seed=%d)" % [str(saved), str(has_file), seed_val]
	return "ok"


func test_hull_cargo_hold_upgrade_preserved_across_save_load() -> String:
	for case_pair in [["INTERCEPTOR", 70], ["SCOUT", 80], ["FREIGHTER", 160]]:
		var h_id: String = str(case_pair[0])
		var base_hold: int = int(case_pair[1])
		var prof := MetaProfile.new()
		prof.unlock_hull(h_id)
		var rc := RunController.start_new_run(prof, 271, h_id, 30)
		rc.cr = 20000
		var buy_res: Dictionary = rc.buy_upgrade(Upgrades.ID_CARGO_HOLD)
		if not bool(buy_res.get("ok", false)):
			return "%s buy_upgrade(cargo_hold) failed: %s" % [h_id, str(buy_res)]
		var expected_cap: int = base_hold + rc.upgrades.cargo_bonus()
		if rc.cargo_capacity != expected_cap:
			return "%s expected cargo_capacity=%d before save, got %d" % [h_id, expected_cap, rc.cargo_capacity]
		var mkt := StationMarket.new()
		var bags := Bags.new("m0", null, 271)
		var payload: Dictionary = _json(RunSave.capture(rc, mkt, bags))
		var restored: Dictionary = RunSave.restore(payload)
		if not bool(restored.get("ok", false)):
			return "%s restore failed: %s" % [h_id, str(restored.get("error", ""))]
		var rc2: RunController = restored["controller"]
		if rc2.hull_id != h_id or rc2.cargo_capacity != expected_cap:
			return "%s cargo_capacity drifted across save/load: expected %d, got %d (hull=%s)" % [h_id, expected_cap, rc2.cargo_capacity, rc2.hull_id]
		# Legacy/partial save missing cargo_hold bonus clamps to hull base hold + bonus, not DEFAULT_CARGO_CAPACITY + bonus.
		var legacy_payload: Dictionary = payload.duplicate(true)
		legacy_payload["controller"]["cargo_capacity"] = base_hold
		var restored_legacy: Dictionary = RunSave.restore(legacy_payload)
		if not bool(restored_legacy.get("ok", false)):
			return "%s legacy restore failed" % h_id
		var rc_legacy: RunController = restored_legacy["controller"]
		if rc_legacy.cargo_capacity != expected_cap:
			return "%s legacy save cargo_capacity wrong: expected %d, got %d" % [h_id, expected_cap, rc_legacy.cargo_capacity]
	return "ok"


func test_run_travel_sanitise_transit_hull_scaling_delay_and_escort() -> String:
	var tpr: int = 30
	var max_delay: int = Hazards.DELAY_ROUNDS[1] + Piracy.FIGHT_DELAY[1]
	var max_span: int = (ceili(3.0 * 1.5) + max_delay) * tpr

	# 1. Accepts hull-scaled max_span with max storm+piracy delay and preserves escort=true.
	var raw_ok: Dictionary = {
		"origin": "earth", "destination": "ceres",
		"depart_tick": 0, "arrive_tick": max_span,
		"rounds": 5, "delay_rounds": max_delay, "escort": true,
	}
	var got_rt: Dictionary = RunTravel.sanitise_transit(raw_ok, tpr)
	var got_rc: Dictionary = RunController._sanitise_transit(raw_ok, tpr)
	if got_rt != got_rc:
		return "RunController._sanitise_transit diverged from RunTravel.sanitise_transit: %s vs %s" % [str(got_rc), str(got_rt)]
	if got_rt.is_empty() or int(got_rt.get("arrive_tick", -1)) != max_span:
		return "RunTravel.sanitise_transit rejected valid hull-scaled max_span=%d: %s" % [max_span, str(got_rt)]
	if int(got_rt.get("delay_rounds", 0)) != max_delay or not bool(got_rt.get("escort", false)):
		return "RunTravel.sanitise_transit dropped delay_rounds or escort: %s" % str(got_rt)

	# 2. Rejects span above max_span and non-integer float ticks; omits escort when false/absent.
	var raw_over: Dictionary = raw_ok.duplicate(true)
	raw_over["arrive_tick"] = max_span + 1
	if not RunTravel.sanitise_transit(raw_over, tpr).is_empty() or not RunController._sanitise_transit(raw_over, tpr).is_empty():
		return "sanitise_transit accepted span above max_span (%d)" % (max_span + 1)
	var raw_float: Dictionary = raw_ok.duplicate(true)
	raw_float["arrive_tick"] = 10.5
	if not RunTravel.sanitise_transit(raw_float, tpr).is_empty():
		return "sanitise_transit accepted fractional float arrive_tick"
	var raw_no_escort: Dictionary = raw_ok.duplicate(true)
	raw_no_escort["escort"] = false
	raw_no_escort["delay_rounds"] = max_delay + 4
	var got_clamped: Dictionary = RunTravel.sanitise_transit(raw_no_escort, tpr)
	if got_clamped.has("escort"):
		return "sanitise_transit persisted escort=false: %s" % str(got_clamped)
	if int(got_clamped.get("delay_rounds", 0)) != max_delay:
		return "sanitise_transit did not clamp delay_rounds to %d: %s" % [max_delay, str(got_clamped)]

	# 3. Full RunSave JSON round trip preserves hull-scaled delayed voyage and escort=true.
	var prof := MetaProfile.new()
	prof.unlock_hull("FREIGHTER")
	var rc := RunController.start_new_run(prof, 284, "FREIGHTER", tpr)
	rc.cr = 20000
	var dep: Dictionary = rc.depart("ceres")
	if not bool(dep.get("ok", false)):
		return "FREIGHTER depart failed: %s" % str(dep)
	rc.transit["delay_rounds"] = max_delay
	rc.transit["arrive_tick"] = int(rc.transit["arrive_tick"]) + max_delay * tpr
	rc.transit["escort"] = true
	var want_arrive: int = int(rc.transit["arrive_tick"])
	var mkt := StationMarket.new()
	var bags := Bags.new("m0", null, 284)
	var restored: Dictionary = RunSave.restore(_json(RunSave.capture(rc, mkt, bags)))
	if not bool(restored.get("ok", false)):
		return "RunSave restore failed: %s" % str(restored.get("error", ""))
	var rc2: RunController = restored["controller"]
	if not rc2.is_in_transit() or int(rc2.transit.get("arrive_tick", -1)) != want_arrive:
		return "delayed escort voyage lost on RunSave restore: %s" % str(rc2.transit)
	if int(rc2.transit.get("delay_rounds", 0)) != max_delay or not bool(rc2.transit.get("escort", false)):
		return "RunSave restore dropped delay_rounds or escort: %s" % str(rc2.transit)
	return "ok"

