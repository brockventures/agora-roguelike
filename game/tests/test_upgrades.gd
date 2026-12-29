extends RefCounted
## Station drydock ship upgrades UI & gamepad controls (#215):
## FleetView.upgrade_catalog, M0Loop.move_upgrade_cursor, and docked purchases on Tab.FLEET.


func _loop(p_seed: int = 215) -> Dictionary:
	var rc := RunController.new(null, p_seed)
	var hud := OrbitalHUD.new(rc)
	var lp := M0Loop.new(hud)
	return {"rc": rc, "hud": hud, "loop": lp}


func test_fleet_view_upgrade_catalog_and_cursor_clamping() -> String:
	if not FleetView.upgrade_catalog(null).is_empty():
		return "null controller must return an empty catalog"
	var rc := RunController.new(null, 7)
	var snap_before: Dictionary = rc.to_dict()
	var cat: Array[Dictionary] = FleetView.upgrade_catalog(rc)
	var expected_ids: Array[String] = Upgrades.ids()
	if cat.size() != expected_ids.size() or cat.is_empty():
		return "catalog size mismatch: got %d, wanted %d" % [cat.size(), expected_ids.size()]
	for i in expected_ids.size():
		if str(cat[i].get("id", "")) != expected_ids[i]:
			return "catalog entry %d id mismatch: %s vs %s" % [i, str(cat[i]), expected_ids[i]]
		if int(cat[i].get("current_tier", -1)) != 0:
			return "fresh run must start at tier 0: %s" % str(cat[i])
	# Thrusters tier 1 unlocks at round 10; cargo_hold, bulkheads, transponders unlock at round 0.
	if bool(cat[0].get("locked", true)) or not bool(cat[2].get("locked", false)):
		return "round 0 lock flags wrong: cargo_hold=%s thrusters=%s" % [str(cat[0]), str(cat[2])]
	if rc.upgrades != null or rc.to_dict() != snap_before:
		return "reading upgrade_catalog must not allocate upgrades or mutate save state"
	# Advance to round 10 and verify thrusters unlocks in catalog.
	rc.sim_clock.total_ticks = 10 * rc.ticks_per_round
	var cat_r10: Array[Dictionary] = FleetView.upgrade_catalog(rc)
	if bool(cat_r10[2].get("locked", true)):
		return "thrusters should unlock at round 10: %s" % str(cat_r10[2])
	var last_idx: int = expected_ids.size() - 1
	if FleetView.step_upgrade_cursor(0, -1) != 0:
		return "step_upgrade_cursor must clamp at 0"
	if FleetView.step_upgrade_cursor(0, 1) != 1:
		return "step_upgrade_cursor(0, 1) expected 1"
	if FleetView.step_upgrade_cursor(last_idx, 1) != last_idx:
		return "step_upgrade_cursor must clamp at max index"
	if FleetView.step_upgrade_cursor(99, 0) != last_idx:
		return "out-of-range cursor must clamp into catalog"
	return "ok"


func test_m0_loop_move_upgrade_cursor_on_fleet_tab_via_handle_action() -> String:
	var ctx := _loop()
	var lp: M0Loop = ctx["loop"]
	var hud: OrbitalHUD = ctx["hud"]
	var expected_ids: Array[String] = Upgrades.ids()
	if lp.selected_upgrade_id() != expected_ids[0] or lp.upgrade_cursor != 0:
		return "initial selected_upgrade_id expected %s, got %s" % [expected_ids[0], lp.selected_upgrade_id()]
	# On Tab.MAP, ACT_UP and ACT_DOWN must not move upgrade_cursor.
	if lp.handle_action(M0Loop.ACT_DOWN) or lp.upgrade_cursor != 0:
		return "ACT_DOWN must stay inert on Tab.MAP"
	lp.set_tab(M0Loop.Tab.FLEET)
	if lp.fleet_section != M0Loop.FleetSection.DRYDOCK:
		return "Tab.FLEET should default to FleetSection.DRYDOCK"
	var handled_actions: Array[String] = []
	lp.action_handled.connect(func(act: String): handled_actions.append(act))
	var heard: Array = []
	hud.tactile_audio.sound_played.connect(func(id, _bus, _db, _pitch): heard.append(id))
	hud.tactile_audio.advance_time(1.0)
	if lp.handle_action(M0Loop.ACT_UP) or lp.upgrade_cursor != 0 or not handled_actions.is_empty():
		return "ACT_UP at index 0 must be a no-op"
	if not lp.handle_action(M0Loop.ACT_DOWN) or lp.upgrade_cursor != 1 or lp.selected_upgrade_id() != expected_ids[1]:
		return "ACT_DOWN should select %s, got %s" % [expected_ids[1], lp.selected_upgrade_id()]
	if handled_actions.size() != 1 or handled_actions[0] != M0Loop.ACT_DOWN or heard.size() != 1:
		return "ACT_DOWN should emit action_handled and click once: %s / %s" % [str(handled_actions), str(heard)]
	# Walk to the end and verify clamping.
	while lp.move_upgrade_cursor(1):
		pass
	if lp.upgrade_cursor != expected_ids.size() - 1:
		return "cursor did not reach last upgrade"
	if lp.handle_action(M0Loop.ACT_DOWN):
		return "ACT_DOWN at last upgrade must be a no-op"
	if not lp.handle_action(M0Loop.ACT_UP) or lp.upgrade_cursor != expected_ids.size() - 2:
		return "ACT_UP should step back one upgrade"
	return "ok"


func test_m0_loop_buy_selected_upgrade_docked_via_handle_action() -> String:
	var ctx := _loop()
	var rc: RunController = ctx["rc"]
	var lp: M0Loop = ctx["loop"]
	rc.cr = 20000
	var base_cap: int = rc.cargo_capacity
	var purchased_events: Array = []
	rc.upgrade_purchased.connect(func(id: String, tier: int, price: int):
		purchased_events.append({"id": id, "tier": tier, "price": price})
	)
	var handled_actions: Array[String] = []
	lp.action_handled.connect(func(act: String): handled_actions.append(act))
	# Cannot buy upgrades directly unless on Tab.FLEET.
	if lp.buy_selected_upgrade():
		return "buy_selected_upgrade must refuse when not on Tab.FLEET"
	lp.set_tab(M0Loop.Tab.FLEET)
	# Index 0 is cargo_hold (T1 price 2500, unlock round 0, +50 capacity).
	var expected_price: int = Upgrades.price_for_tier(Upgrades.ID_CARGO_HOLD, 1)
	var expected_bonus: int = Upgrades.cargo_bonus_for_tier(1)
	if not lp.handle_action(M0Loop.ACT_SUBMIT):
		return "ACT_SUBMIT on Tab.FLEET while docked should purchase cargo_hold T1"
	if rc.cr != 20000 - expected_price:
		return "expected cr %d after purchase, got %d" % [20000 - expected_price, rc.cr]
	if rc.cargo_capacity != base_cap + expected_bonus:
		return "expected cargo_capacity %d, got %d" % [base_cap + expected_bonus, rc.cargo_capacity]
	if rc.upgrades == null or rc.upgrades.tier(Upgrades.ID_CARGO_HOLD) != 1:
		return "upgrades state did not record cargo_hold tier 1"
	if int(rc.ships[0].get("hull_value_cr", 0)) != expected_price:
		return "upgrade price should capitalize into hull_value_cr, got %s" % str(rc.ships[0])
	if purchased_events.size() != 1 or purchased_events[0]["id"] != Upgrades.ID_CARGO_HOLD or purchased_events[0]["tier"] != 1:
		return "upgrade_purchased signal mismatch: %s" % str(purchased_events)
	if not handled_actions.has(M0Loop.ACT_SUBMIT):
		return "ACT_SUBMIT was not emitted on action_handled"
	# Tier 2 of cargo_hold unlocks at round 22: immediate second press at round 0 must refuse.
	if lp.handle_action(M0Loop.ACT_SUBMIT) or rc.cr != 20000 - expected_price:
		return "locked tier 2 must not be purchasable at round 0"
	var cat: Array[Dictionary] = FleetView.upgrade_catalog(rc)
	if int(cat[0].get("current_tier", 0)) != 1 or not bool(cat[0].get("locked", false)):
		return "catalog should show cargo_hold at tier 1 with tier 2 locked: %s" % str(cat[0])
	return "ok"


func test_m0_loop_upgrade_purchase_guards_locked_funds_transit_and_bankruptcy() -> String:
	var ctx := _loop()
	var rc: RunController = ctx["rc"]
	var lp: M0Loop = ctx["loop"]
	lp.set_tab(M0Loop.Tab.FLEET)
	# Move to thrusters (index 2, unlock round 10): refused at round 0.
	lp.handle_action(M0Loop.ACT_DOWN)
	lp.handle_action(M0Loop.ACT_DOWN)
	if lp.selected_upgrade_id() != Upgrades.ID_THRUSTERS:
		return "expected thrusters at cursor 2, got %s" % lp.selected_upgrade_id()
	if lp.handle_action(M0Loop.ACT_SUBMIT) or rc.upgrades != null:
		return "locked thrusters must be refused at round 0 without allocating upgrades"
	# Move back to bulkheads (index 1, price 1500) with insufficient CR.
	lp.handle_action(M0Loop.ACT_UP)
	rc.cr = 500
	if lp.handle_action(M0Loop.ACT_SUBMIT) or rc.upgrades != null:
		return "insufficient CR must refuse upgrade purchase"
	# Fund CR, depart into transit, and verify drydock purchases are refused mid-flight.
	rc.cr = 50000
	var dest: String = "ceres" if rc.docked_at != "ceres" else "earth"
	if not bool(rc.depart(dest).get("ok", false)) or not rc.is_in_transit():
		return "failed to depart for transit guard test"
	var cr_in_flight: int = rc.cr
	if lp.handle_action(M0Loop.ACT_SUBMIT) or rc.cr != cr_in_flight:
		return "cannot fit drydock upgrades while in transit"
	# Complete voyage so ship docks, then buy cargo_hold T1 and verify Chapter 11 resets upgrades.
	var arrive_tick: int = int(rc.transit.get("arrive_tick", 0))
	while rc.is_in_transit() and rc.sim_clock.total_ticks <= arrive_tick + rc.ticks_per_round:
		rc.sim_clock.paused = false
		rc.advance(1.0)
	if rc.is_in_transit():
		return "ship did not arrive at destination"
	lp.handle_action(M0Loop.ACT_UP)
	if lp.selected_upgrade_id() != Upgrades.ID_CARGO_HOLD or not lp.handle_action(M0Loop.ACT_SUBMIT):
		return "docked purchase of cargo_hold should succeed after arrival"
	if rc.cargo_capacity != RunController.DEFAULT_CARGO_CAPACITY + Upgrades.cargo_bonus_for_tier(1):
		return "cargo_capacity did not increase after buying cargo_hold"
	rc.doomsday.add_principal(500000)
	var report: Dictionary = lp.file_chapter_11()
	if report.is_empty():
		return "expected Chapter 11 filing to succeed when insolvent"
	if rc.upgrades != null and rc.upgrades.has_any():
		return "Chapter 11 filing must forfeit fitted upgrades"
	if rc.cargo_capacity != RunController.DEFAULT_CARGO_CAPACITY:
		return "Chapter 11 filing must reset cargo_capacity to default, got %d" % rc.cargo_capacity
	return "ok"


func test_upgrades_roundtrip_through_run_save_without_capacity_stacking() -> String:
	var ctx := _loop(222)
	var rc: RunController = ctx["rc"]
	var lp: M0Loop = ctx["loop"]
	var bags := Bags.new("m0", null, 222)
	# Bare run without upgrades must omit 'upgrades' key so golden hashes stay untouched.
	var bare_snap: Dictionary = RunSave.capture(rc, lp.market, bags)
	if bare_snap.has("upgrades"):
		return "bare run without upgrades must not serialize 'upgrades' key"
	var bare_hash: String = RunSave.state_hash(rc, lp.market, bags)
	rc.upgrades = Upgrades.new()
	if RunSave.capture(rc, lp.market, bags).has("upgrades") or RunSave.state_hash(rc, lp.market, bags) != bare_hash:
		return "empty Upgrades instance must omit 'upgrades' key and preserve bare hash"
	# Fit cargo_hold T1 (+50) and bulkheads T1 while docked on Tab.FLEET.
	rc.cr = 30000
	lp.set_tab(M0Loop.Tab.FLEET)
	if not lp.handle_action(M0Loop.ACT_SUBMIT):
		return "failed to buy cargo_hold T1"
	lp.handle_action(M0Loop.ACT_DOWN)
	if not lp.handle_action(M0Loop.ACT_SUBMIT):
		return "failed to buy bulkheads T1"
	var expected_cap: int = RunController.DEFAULT_CARGO_CAPACITY + Upgrades.cargo_bonus_for_tier(1)
	if rc.cargo_capacity != expected_cap:
		return "expected cargo_capacity %d before save, got %d" % [expected_cap, rc.cargo_capacity]
	rc.cargo["ORE"] = 120
	var snap1: Dictionary = RunSave.capture(rc, lp.market, bags)
	if not snap1.has("upgrades"):
		return "RunSave.capture must include 'upgrades' when upgrades are fitted"
	var hash_before: String = RunSave.state_hash(rc, lp.market, bags)
	# First JSON save/load cycle.
	var r1: Dictionary = RunSave.restore(JSON.parse_string(JSON.stringify(snap1)))
	if not bool(r1.get("ok", false)):
		return "first restore failed: %s" % str(r1.get("error", ""))
	var rc1: RunController = r1["controller"]
	if rc1.upgrades == null or rc1.upgrades.tier(Upgrades.ID_CARGO_HOLD) != 1 or rc1.upgrades.tier(Upgrades.ID_BULKHEADS) != 1:
		return "restored upgrades tiers mismatch: %s" % str(rc1.upgrades.to_dict() if rc1.upgrades != null else null)
	if rc1.cargo_capacity != expected_cap:
		return "first restore stacked or lost cargo_capacity: got %d, wanted %d" % [rc1.cargo_capacity, expected_cap]
	if int(rc1.cargo.get("ORE", 0)) != 120:
		return "cargo above base capacity was truncated on restore: %s" % str(rc1.cargo)
	if RunSave.state_hash(rc1, r1["market"], r1["bags"]) != hash_before:
		return "state hash changed across first save/load cycle"
	# Second JSON save/load cycle must never double-count cargo_capacity.
	var snap2: Dictionary = RunSave.capture(rc1, r1["market"], r1["bags"])
	var r2: Dictionary = RunSave.restore(JSON.parse_string(JSON.stringify(snap2)))
	if not bool(r2.get("ok", false)):
		return "second restore failed: %s" % str(r2.get("error", ""))
	var rc2: RunController = r2["controller"]
	if rc2.cargo_capacity != expected_cap:
		return "second restore stacked cargo_capacity: got %d, wanted %d" % [rc2.cargo_capacity, expected_cap]
	if RunSave.state_hash(rc2, r2["market"], r2["bags"]) != hash_before:
		return "state hash changed across second save/load cycle"
	# Reconcile a save whose controller.cargo_capacity lagged at default while upgrades has cargo_hold T1.
	var legacy_snap: Dictionary = JSON.parse_string(JSON.stringify(snap1))
	(legacy_snap["controller"] as Dictionary)["cargo_capacity"] = RunController.DEFAULT_CARGO_CAPACITY
	var r3: Dictionary = RunSave.restore(legacy_snap)
	if not bool(r3.get("ok", false)):
		return "legacy reconcile restore failed: %s" % str(r3.get("error", ""))
	var rc3: RunController = r3["controller"]
	if rc3.cargo_capacity != expected_cap:
		return "legacy save reconciliation expected %d, got %d" % [expected_cap, rc3.cargo_capacity]
	return "ok"


func test_core_run_controller_bankruptcy_forfeits_upgrades_and_capacity() -> String:
	# Bare RunController without M0Loop: core file_bankruptcy() itself must forfeit upgrades and capacity.
	var rc := RunController.new(null, 223)
	rc.upgrades = Upgrades.new()
	var rec_hold: Dictionary = rc.upgrades.record_purchase(Upgrades.ID_CARGO_HOLD, 0)
	rc.cargo_capacity += int(rec_hold.get("cargo_delta", 0))
	rc.upgrades.record_purchase(Upgrades.ID_BULKHEADS, 0)
	if rc.cargo_capacity != RunController.DEFAULT_CARGO_CAPACITY + Upgrades.cargo_bonus_for_tier(1):
		return "fixture cargo_capacity was not bumped before bankruptcy"
	rc.doomsday.add_principal(500000)
	var report: Dictionary = rc.file_bankruptcy()
	if report.is_empty():
		return "core RunController.file_bankruptcy() failed when insolvent"
	if rc.upgrades.has_any() or rc.upgrades.tier(Upgrades.ID_CARGO_HOLD) != 0 or rc.upgrades.tier(Upgrades.ID_BULKHEADS) != 0:
		return "core file_bankruptcy() did not forfeit upgrades: %s" % str(rc.upgrades.to_dict())
	if rc.cargo_capacity != RunController.DEFAULT_CARGO_CAPACITY:
		return "core file_bankruptcy() did not restore cargo_capacity to %d, got %d" % [RunController.DEFAULT_CARGO_CAPACITY, rc.cargo_capacity]
	if RunSave.capture(rc, StationMarket.new(), Bags.new()).has("upgrades"):
		return "forfeited upgrades must not be serialized in RunSave.capture()"
	return "ok"


func test_buy_upgrade_would_bankrupt_guard() -> String:
	var ctx := _loop(246)
	var rc: RunController = ctx["rc"]
	var lp: M0Loop = ctx["loop"]
	var price: int = Upgrades.price_for_tier(Upgrades.ID_CARGO_HOLD, 1)  # 2500 CR
	# Solvent before purchase (liquidation = 3000 CR, debt = 2000 CR).
	# After spending 2500 CR with 50% hull haircut: cr=500 + hull/2=1250 -> 1750 < 2000 => insolvent!
	rc.cr = 3000
	rc.doomsday.clear_debt()
	rc.doomsday.add_principal(2000)
	if bool(rc.assess()["insolvent"]):
		return "fixture must start solvent"
	var direct: Dictionary = rc.buy_upgrade(Upgrades.ID_CARGO_HOLD)
	if bool(direct.get("ok", true)) or str(direct.get("reason", "")) != "WOULD_BANKRUPT":
		return "expected WOULD_BANKRUPT from buy_upgrade, got %s" % str(direct)
	if rc.cr != 3000 or rc.upgrades != null or rc.cargo_capacity != RunController.DEFAULT_CARGO_CAPACITY:
		return "refused buy_upgrade mutated controller state"
	if int(rc.ships[0].get("hull_value_cr", 0)) != 0:
		return "refused buy_upgrade mutated hull_value_cr: %s" % str(rc.ships[0])
	# Verify M0Loop delegates to controller.buy_upgrade and surfaces WOULD_BANKRUPT.
	lp.set_tab(M0Loop.Tab.FLEET)
	if lp.buy_selected_upgrade() or lp.last_upgrade_reason != "WOULD_BANKRUPT":
		return "M0Loop.buy_selected_upgrade did not enforce WOULD_BANKRUPT: reason=%s" % lp.last_upgrade_reason
	# Raise CR so post-haircut liquidation value (250 + 1250? no, 1000 + 1250 = 2250 >= 2000) stays solvent.
	rc.cr = 3500
	var bought_events: Array = []
	rc.upgrade_purchased.connect(func(id: String, tier: int, p: int): bought_events.append([id, tier, p]))
	var ok_res: Dictionary = rc.buy_upgrade(Upgrades.ID_CARGO_HOLD)
	if not bool(ok_res.get("ok", false)) or rc.cr != 3500 - price:
		return "expected solvent buy_upgrade to succeed: %s cr=%d" % [str(ok_res), rc.cr]
	if bool(rc.assess()["insolvent"]):
		return "approved buy_upgrade must leave corp solvent"
	if int(rc.ships[0].get("hull_value_cr", 0)) != price or rc.cargo_capacity != RunController.DEFAULT_CARGO_CAPACITY + Upgrades.cargo_bonus_for_tier(1):
		return "approved buy_upgrade did not capitalize hull or raise capacity"
	if bought_events.size() != 1 or bought_events[0] != [Upgrades.ID_CARGO_HOLD, 1, price]:
		return "upgrade_purchased signal mismatch: %s" % str(bought_events)
	return "ok"


func test_tier3_differentiation_and_fallback_parity() -> String:
	var u := Upgrades.new()
	for _i in 3:
		u.record_purchase(Upgrades.ID_BULKHEADS, 0)
		u.record_purchase(Upgrades.ID_THRUSTERS, 10)
	if u.loss_size_bps() != 5000 or absf(u.loss_size_factor() - 0.5) > 0.0001:
		return "bulkheads T3 loss_size_bps expected 5000, got %d" % u.loss_size_bps()
	if u.delay_odds_bps() != 3500:
		return "bulkheads T3 delay_odds_bps expected 3500, got %d" % u.delay_odds_bps()
	if u.engine_tier() != 3:
		return "thrusters T3 engine_tier expected 3, got %d" % u.engine_tier()
	if u.engine_cut(2) != 1 or u.engine_cut(3) != 2:
		return "thrusters T3 engine_cut expected 1 on 2r and 2 on 3r, got %d / %d" % [u.engine_cut(2), u.engine_cut(3)]
	if u.engine_fuel(20) != 9:
		return "thrusters T3 engine_fuel(20) expected 9 (55%% cut), got %d" % u.engine_fuel(20)
	var t2 := Upgrades.new()
	t2.record_purchase(Upgrades.ID_THRUSTERS, 10)
	t2.record_purchase(Upgrades.ID_THRUSTERS, 45)
	if u.engine_fuel(20) >= t2.engine_fuel(20) or u.engine_cut(2) <= t2.engine_cut(2):
		return "thrusters T3 must strictly outperform T2 on both rounds and fuel"
	var data: Dictionary = Upgrades.load_data()
	var fb: Dictionary = Upgrades._fallback()
	var data_rows: Array = data.get("upgrades", [])
	var fb_rows: Array = fb.get("upgrades", [])
	if data_rows.size() != fb_rows.size():
		return "fallback upgrade count mismatch: %d vs %d" % [fb_rows.size(), data_rows.size()]
	for i in data_rows.size():
		var dr: Dictionary = data_rows[i]
		var fr: Dictionary = fb_rows[i]
		for k in ["id", "name", "desc", "tier_names", "prices", "unlock_rounds", "loss_size_bps", "delay_odds_bps", "engine_tier", "toll_discount_bps", "heat_gain_bps"]:
			if not dr.has(k):
				continue
			if dr[k] is Array and fr.get(k) is Array:
				var da: Array = dr[k]
				var fa: Array = fr[k]
				if da.size() != fa.size():
					return "upgrades fallback size mismatch at %s.%s: %s vs %s" % [str(dr["id"]), k, str(da), str(fa)]
				for j in da.size():
					if str(int(da[j])) != str(int(fa[j])) if (da[j] is int or da[j] is float) else str(da[j]) != str(fa[j]):
						return "upgrades fallback mismatch at %s.%s[%d]: %s vs %s" % [str(dr["id"]), k, j, str(da[j]), str(fa[j])]
			elif dr[k] != fr.get(k):
				return "upgrades fallback mismatch at %s.%s: %s vs %s" % [str(dr["id"]), k, str(dr[k]), str(fr.get(k))]
	return "ok"


func test_midgame_unlocks_roi_repricing_and_transponder_mitigation() -> String:
	# T3 unlock rounds for cargo_hold and thrusters sit inside the playable midgame arc (<= 55).
	if Upgrades.unlock_round(Upgrades.ID_CARGO_HOLD, 3) > 55 or Upgrades.unlock_round(Upgrades.ID_THRUSTERS, 3) > 55:
		return "T3 unlocks too late: cargo_hold=%d thrusters=%d" % [
			Upgrades.unlock_round(Upgrades.ID_CARGO_HOLD, 3),
			Upgrades.unlock_round(Upgrades.ID_THRUSTERS, 3),
		]
	# Bulkheads & Transponders repriced strictly below legacy [3000,7000,14000] / [3500,8000,15000].
	var old_bulk: Array[int] = [3000, 7000, 14000]
	var old_trans: Array[int] = [3500, 8000, 15000]
	for t in [1, 2, 3]:
		if Upgrades.price_for_tier(Upgrades.ID_BULKHEADS, t) >= old_bulk[t - 1]:
			return "bulkheads T%d price not lowered for ROI: %d" % [t, Upgrades.price_for_tier(Upgrades.ID_BULKHEADS, t)]
		if Upgrades.price_for_tier(Upgrades.ID_TRANSPONDERS, t) >= old_trans[t - 1]:
			return "transponders T%d price not lowered for ROI: %d" % [t, Upgrades.price_for_tier(Upgrades.ID_TRANSPONDERS, t)]
	# Progressive T2/T3 unlock schedule stays strictly increasing and distinct across lines.
	var seen_mid: Dictionary = {}
	for uid in Upgrades.ids():
		var u1: int = Upgrades.unlock_round(uid, 1)
		var u2: int = Upgrades.unlock_round(uid, 2)
		var u3: int = Upgrades.unlock_round(uid, 3)
		if not (u1 < u2 and u2 < u3):
			return "unlock rounds not strictly increasing for %s: %d, %d, %d" % [uid, u1, u2, u3]
		for u in [u2, u3]:
			if seen_mid.has(u):
				return "duplicate midgame unlock round %d for %s and %s" % [u, uid, str(seen_mid[u])]
			seen_mid[u] = uid
	# Decoy Transponders progressive toll and heat mitigation.
	var tr := Upgrades.new()
	if tr.toll_discount_bps() != 0 or tr.heat_gain_bps() != 10000:
		return "unowned transponders should have 0 toll discount / 10000 heat_gain_bps"
	if tr.apply_toll_discount(25) != 25 or tr.apply_heat_gain(4) != 4:
		return "unowned transponders must leave toll and heat unchanged"
	var want_toll_bps: Array[int] = [2000, 4000, 6500]
	var want_toll_25: Array[int] = [20, 15, 8]
	var want_heat_bps: Array[int] = [8500, 7000, 5000]
	var want_heat_4: Array[int] = [3, 2, 2]
	for t in [1, 2, 3]:
		tr.record_purchase(Upgrades.ID_TRANSPONDERS, Upgrades.unlock_round(Upgrades.ID_TRANSPONDERS, t))
		if tr.toll_discount_bps() != want_toll_bps[t - 1] or tr.apply_toll_discount(25) != want_toll_25[t - 1]:
			return "transponders T%d toll mismatch: bps=%d toll(25)=%d" % [t, tr.toll_discount_bps(), tr.apply_toll_discount(25)]
		if tr.heat_gain_bps() != want_heat_bps[t - 1] or tr.apply_heat_gain(4) != want_heat_4[t - 1]:
			return "transponders T%d heat mismatch: bps=%d heat(4)=%d" % [t, tr.heat_gain_bps(), tr.apply_heat_gain(4)]
	if tr.apply_toll_discount(0) != 0 or tr.apply_heat_gain(0) != 0:
		return "zero toll/heat must stay zero with transponders"
	return "ok"


func test_transponders_wire_into_run_controller_toll_and_heat_raise() -> String:
	var rc := RunController.new(null, 277)
	rc.world = Barons.for_new_run()
	rc.modifiers = {"toll_discount_bps": {"add": 2500, "mul_bps": 10000}}
	if rc.toll_discount_bps() != 2500:
		return "baseline toll_discount_bps expected 2500, got %d" % rc.toll_discount_bps()
	rc.upgrades = Upgrades.new()
	# Tier 1: toll_discount_bps=2000 -> 10000 - (7500 * 8000 / 10000) = 4000
	rc.upgrades.record_purchase(Upgrades.ID_TRANSPONDERS, 0)
	if rc.toll_discount_bps() != 4000:
		return "T1 multiplicative toll_discount_bps expected 4000, got %d" % rc.toll_discount_bps()
	# Tier 2: toll_discount_bps=4000 -> 10000 - (7500 * 6000 / 10000) = 5500
	rc.upgrades.record_purchase(Upgrades.ID_TRANSPONDERS, 26)
	if rc.toll_discount_bps() != 5500:
		return "T2 multiplicative toll_discount_bps expected 5500, got %d" % rc.toll_discount_bps()
	# Heat.raise(w, id, n, rc) applies heat_gain_bps (T2 = 7000 -> 4 * 7000 / 10000 = 2).
	var bid: String = rc.world.ids()[0]
	var after: int = Heat.raise(rc.world, bid, 4, rc)
	if after != 2:
		return "Heat.raise with T2 transponders expected 2, got %d" % after
	return "ok"
