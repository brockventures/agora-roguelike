class_name TestSovereignBoss
extends RefCounted
## Tests for Secret Final Boss: Sol Government Nationalization & Sovereign Buyout (#33).

const SEED: int = 42

func _make_monopoly_rc(cr: int = 100000, debt: int = 0) -> RunController:
	var clock := DoomsdayClock.new(360000, 0, 0, 0)
	var rc := RunController.new(null, SEED, clock, {}, 10)
	rc.attach_sovereign()
	rc.world = Barons.for_new_run()
	for id in rc.world.ids():
		Takeover.take(rc.world, id, Takeover.PLAYER, rc)
	rc.cr = cr
	rc.doomsday.clear_debt()
	if debt > 0:
		rc.doomsday.add_principal(debt)
	return rc


func test_sovereign_decree_trigger_and_state() -> String:
	var rc := _make_monopoly_rc()
	if rc.sovereign != null:
		return "expected sovereign to be null before open_rescue()"

	var signals_seen: Array = []
	rc.sovereign_decree_issued.connect(func(d): signals_seen.append(d))

	var opened: bool = rc.open_rescue()
	if not opened:
		return "expected open_rescue() to succeed"
	if rc.sovereign == null:
		return "expected sovereign to be attached on open_rescue()"
	if not rc.sovereign.is_active():
		return "expected sovereign status 'active', got '%s'" % rc.sovereign.status
	if signals_seen.size() != 1:
		return "expected sovereign_decree_issued signal emitted once"
	if rc.sovereign.rounds_remaining() != 15:
		return "expected 15 rounds remaining, got %d" % rc.sovereign.rounds_remaining()

	return "ok"


func test_seizure_countdown_and_nationalization() -> String:
	var rc := _make_monopoly_rc()
	rc.open_rescue()

	var nationalized_seen: Array = []
	rc.sovereign_nationalized.connect(func(): nationalized_seen.append(true))

	rc.sovereign.ticks_remaining = 1
	var expired: bool = rc.sovereign.step_tick()
	if not expired or not rc.sovereign.is_expired():
		return "expected step_tick to expire at 0"

	rc._on_sovereign_nationalized()

	if nationalized_seen.size() != 1:
		return "expected sovereign_nationalized signal"
	if not rc.is_run_over():
		return "expected is_run_over() to be true"
	if not rc.is_nationalized():
		return "expected is_nationalized() to be true"
	if rc.end_reason != "nationalized":
		return "expected end_reason 'nationalized', got '%s'" % rc.end_reason
	if not rc.sim_clock.paused:
		return "expected clock to pause upon nationalization"

	return "ok"


func test_counter_strategy_bribe() -> String:
	var rc := _make_monopoly_rc(50000)
	rc.open_rescue()

	if not rc.sovereign.can_bribe(rc.cr, false):
		return "50,000 CR should satisfy 45,000 base bribe cost"

	# With regulatory perk: 25% discount -> 33,750 CR
	rc.profile.add_unlock("corrupt_regulator")
	var discounted: int = rc.sovereign.get_bribe_cost(true)
	if discounted != 33750:
		return "expected discounted bribe cost 33,750, got %d" % discounted

	rc.cr = 30000
	if rc.sovereign.can_bribe(rc.cr, true):
		return "30,000 CR should be insufficient for 33,750 discounted cost"

	rc.cr = 50000
	var resolved_seen: Array = []
	rc.sovereign_resolved.connect(func(m, a): resolved_seen.append([m, a]))

	var ok: bool = rc.resolve_sovereign_bribe()
	if not ok:
		return "expected resolve_sovereign_bribe to succeed"
	if rc.cr != (50000 - 33750):
		return "expected cr to be deducted, got %d" % rc.cr
	if rc.sovereign.status != SovereignTakeover.STATUS_BRIBED:
		return "expected status 'bribed', got '%s'" % rc.sovereign.status
	if resolved_seen.size() != 1 or resolved_seen[0][0] != "bribed":
		return "expected sovereign_resolved signal with 'bribed'"
	if rc.sovereign_severance_award != 300:
		return "expected 300 severance award, got %d" % rc.sovereign_severance_award

	var ticks_before: int = rc.sovereign.ticks_remaining
	rc.sim_clock.step(100)
	if rc.sovereign.ticks_remaining != ticks_before:
		return "ticks should not step after resolution"

	return "ok"


func test_counter_strategy_debt_choke() -> String:
	var rc := _make_monopoly_rc(50000, 10000)
	rc.open_rescue()

	# 10,000 debt is below 35,000 requirement
	if rc.sovereign.can_debt_choke(rc.cr, rc.doomsday.principal_debt, false):
		return "should not be able to debt choke with 10k debt"

	# With debt leverage perk (threshold 20,000, discounted cost 18,750)
	rc.profile.add_unlock("hostile_buyout_line")
	if not rc.has_debt_leverage():
		return "expected has_debt_leverage() to be true"
	if rc.sovereign.can_debt_choke(rc.cr, rc.doomsday.principal_debt, true):
		return "10k debt should still be below 20k leverage threshold"

	# Insufficient CR check
	rc.cr = 10000
	rc.doomsday.principal_debt = 25000
	if rc.sovereign.can_debt_choke(rc.cr, rc.doomsday.principal_debt, true):
		return "should not be able to debt choke without required restructuring CR"

	# Borrow up to 25,000 debt and restore CR
	rc.cr = 50000
	rc.doomsday.principal_debt = 25000
	if not rc.sovereign.can_debt_choke(rc.cr, rc.doomsday.principal_debt, true):
		return "25k debt and 50k CR should satisfy leverage threshold and cost"

	var resolved_seen: Array = []
	rc.sovereign_resolved.connect(func(m, a): resolved_seen.append([m, a]))

	var cost: int = rc.sovereign.get_debt_choke_cost(true)
	var prev_cr: int = rc.cr
	var prev_debt: int = rc.doomsday.principal_debt
	var ok: bool = rc.resolve_sovereign_debt_choke()
	if not ok:
		return "expected resolve_sovereign_debt_choke to succeed"
	if rc.cr != prev_cr - cost:
		return "expected CR deducted by %d, got %d" % [cost, rc.cr]
	if rc.doomsday.principal_debt >= prev_debt:
		return "expected principal debt relieved, got %d" % rc.doomsday.principal_debt
	if rc.sovereign.status != SovereignTakeover.STATUS_DEBT_CHOKED:
		return "expected status 'debt_choked', got '%s'" % rc.sovereign.status
	if resolved_seen.size() != 1 or resolved_seen[0][0] != "debt_choked":
		return "expected sovereign_resolved signal with 'debt_choked'"
	if rc.sovereign_severance_award != 500:
		return "expected 500 severance award, got %d" % rc.sovereign_severance_award

	return "ok"


func test_counter_strategy_privatize_and_victory() -> String:
	var rc := _make_monopoly_rc(80000)
	rc.open_rescue()

	if not rc.sovereign.can_privatize(rc.cr, false):
		return "80,000 CR should satisfy 75,000 base privatize cost"

	# With buyout perk: 33.33% discount -> 50,002 CR
	rc.profile.add_unlock("hostile_buyout_line")
	var discounted: int = rc.sovereign.get_privatize_cost(true)
	if discounted > 51000:
		return "expected discounted privatize cost ~50,000 CR, got %d" % discounted

	var resolved_seen: Array = []
	rc.sovereign_resolved.connect(func(m, a): resolved_seen.append([m, a]))

	var ok: bool = rc.resolve_sovereign_privatize()
	if not ok:
		return "expected resolve_sovereign_privatize to succeed"
	if rc.sovereign.status != SovereignTakeover.STATUS_PRIVATIZED:
		return "expected status 'privatized', got '%s'" % rc.sovereign.status
	if resolved_seen.size() != 1 or resolved_seen[0][0] != "privatized":
		return "expected sovereign_resolved signal with 'privatized'"
	if rc.sovereign_severance_award != 800:
		return "expected 800 severance award, got %d" % rc.sovereign_severance_award

	var award: int = rc.finish_sovereign_buyout()
	if award <= 0:
		return "expected positive severance award from finish_sovereign_buyout"
	if not rc.is_sovereign_buyout():
		return "expected is_sovereign_buyout() to be true"
	if rc.end_reason != "sovereign_buyout":
		return "expected end_reason 'sovereign_buyout', got '%s'" % rc.end_reason
	if rc.rescue_severance_award <= 0:
		return "expected finish_sovereign_buyout() to award rescue severance, got %d" % rc.rescue_severance_award
	if rc.profile.rescues_completed != 1 or rc.profile.skeletons != 1:
		return "expected rescues_completed=1 and skeletons=1 after sovereign buyout, got %d / %d" % [rc.profile.rescues_completed, rc.profile.skeletons]

	return "ok"


func test_sovereign_save_load_roundtrip() -> String:
	var rc := _make_monopoly_rc(70000, 25000)
	rc.open_rescue()
	rc.sim_clock.step(900)

	var dict: Dictionary = rc.to_dict()
	if not dict.has("sovereign"):
		return "expected 'sovereign' key in rc.to_dict()"
	if not dict.has("sovereign_enabled"):
		return "expected 'sovereign_enabled' key in rc.to_dict()"

	var loaded := RunController.from_dict(dict)
	if loaded.sovereign == null:
		return "expected sovereign to be restored in from_dict"
	if not loaded.sovereign_enabled:
		return "expected sovereign_enabled to be true in from_dict"
	if loaded.sovereign.ticks_remaining != rc.sovereign.ticks_remaining:
		return "expected ticks_remaining %d, got %d" % [rc.sovereign.ticks_remaining, loaded.sovereign.ticks_remaining]
	if loaded.sovereign.status != rc.sovereign.status:
		return "expected status '%s', got '%s'" % [rc.sovereign.status, loaded.sovereign.status]

	rc.resolve_sovereign_bribe()
	var dict_resolved: Dictionary = rc.to_dict()
	var loaded_resolved := RunController.from_dict(dict_resolved)
	if loaded_resolved.sovereign.status != SovereignTakeover.STATUS_BRIBED:
		return "expected status 'bribed' after roundtrip"
	if loaded_resolved.sovereign_severance_award != 300:
		return "expected 300 severance award after roundtrip"

	return "ok"


func test_m0_loop_sovereign_overlay_actions() -> String:
	var rc := _make_monopoly_rc(75000, 30000)
	var hud := OrbitalHUD.new(rc)
	var loop := M0Loop.new(hud)

	rc.open_rescue()
	loop.show_sovereign_decree()

	if loop.overlay_state != M0Loop.OVERLAY_SOVEREIGN_DECREE:
		return "expected loop overlay OVERLAY_SOVEREIGN_DECREE, got '%s'" % loop.overlay_state
	if not rc.sim_clock.paused:
		return "expected sim_clock to pause on decree"
	if loop.sovereign_cursor != 0:
		return "expected cursor 0, got %d" % loop.sovereign_cursor

	loop.dispatch_action(M0Loop.ACT_DOWN)
	if loop.sovereign_cursor != 1:
		return "expected cursor 1 after ACT_DOWN, got %d" % loop.sovereign_cursor

	loop.dispatch_action(M0Loop.ACT_UP)
	if loop.sovereign_cursor != 0:
		return "expected cursor 0 after ACT_UP, got %d" % loop.sovereign_cursor

	var ok: bool = loop.dispatch_action(M0Loop.ACT_CANCEL)
	if not ok:
		return "expected ACT_CANCEL to succeed"
	if loop.overlay_state != M0Loop.OVERLAY_NONE:
		return "expected overlay OVERLAY_NONE after cancel"
	if rc.sim_clock.paused:
		return "expected sim_clock to resume after cancel"

	loop.dispatch_action(M0Loop.ACT_PROJECT)
	if loop.overlay_state != M0Loop.OVERLAY_SOVEREIGN_DECREE:
		return "expected ACT_PROJECT to reopen sovereign decree modal"

	loop.sovereign_cursor = 3
	loop.dispatch_action(M0Loop.ACT_SUBMIT)
	if loop.overlay_state != M0Loop.OVERLAY_NONE:
		return "expected overlay OVERLAY_NONE after submitting dismiss option"

	loop.show_sovereign_decree()
	loop.sovereign_cursor = 0
	var submit_ok: bool = loop.dispatch_action(M0Loop.ACT_SUBMIT)
	if not submit_ok:
		return "expected ACT_SUBMIT at cursor 0 to execute bribe"
	if loop.overlay_state != M0Loop.OVERLAY_NONE:
		return "expected overlay cleared after bribe"
	if rc.sovereign.status != SovereignTakeover.STATUS_BRIBED:
		return "expected status 'bribed'"

	return "ok"


func test_policy_perks_integration() -> String:
	var rc := _make_monopoly_rc(100000, 30000)
	rc.policies = PolicyState.new()
	if rc.has_regulatory_perk() or rc.has_debt_leverage() or rc.has_buyout_perk():
		return "expected perks false initially"

	rc.policies.picks.append("risk_transfer")
	if not rc.has_regulatory_perk():
		return "expected regulatory perk with risk_transfer"
	if not rc.policies.has_pick("risk_transfer"):
		return "expected policies.has_pick('risk_transfer') to be true"

	rc.policies.picks.append("covenant_relief")
	if not rc.has_debt_leverage():
		return "expected debt leverage with covenant_relief"

	rc.policies.picks.append("rollup_mandate")
	if not rc.has_buyout_perk():
		return "expected buyout perk with rollup_mandate"

	return "ok"


func test_sovereign_buyout_run_summary_breakdown() -> String:
	var rc := _make_monopoly_rc(150000, 0)
	var hud := OrbitalHUD.new(rc)
	var loop := M0Loop.new(hud)
	rc.open_rescue()
	var priv_ok: bool = rc.resolve_sovereign_privatize()
	if not priv_ok:
		return "expected resolve_sovereign_privatize to succeed"
	if not rc.is_sovereign_buyout():
		return "expected is_sovereign_buyout() to be true after privatize"
	var r: Dictionary = loop.run_summary()
	if r.get("reason", "") != "sovereign_buyout":
		return "expected reason 'sovereign_buyout', got '%s'" % str(r.get("reason", ""))
	if int(r.get("severance_sovereign_pts", 0)) != 800:
		return "expected 800 sovereign pts, got %d" % int(r.get("severance_sovereign_pts", 0))
	if int(r.get("severance_filings_pts", 0)) != 0:
		return "expected 0 filings pts, got %d" % int(r.get("severance_filings_pts", 0))
	if int(r.get("severance_filings", 0)) != 0:
		return "expected 0 filings count, got %d" % int(r.get("severance_filings", 0))
	var parts: int = int(r["severance_filings_pts"]) + int(r["severance_peak_pts"]) + int(r["barons_severance"]) + int(r["severance_rounds_pts"]) + int(r["severance_rescue_pts"]) + int(r["severance_consolation_pts"]) + int(r["severance_sovereign_pts"])
	if parts != int(r["severance_awarded"]):
		return "breakdown %d != award %d (%s)" % [parts, int(r["severance_awarded"]), str(r)]
	return "ok"


func test_real_golden_parachutes_unlocks_grant_sovereign_discounts() -> String:
	var tree: Parachutes = Parachutes.load()
	# Profile 1: real Golden Parachutes purchase of corrupt_regulator.
	var prof_reg := MetaProfile.new()
	prof_reg.severance_points = 1000
	var buy_reg: Dictionary = tree.buy(prof_reg, "corrupt_regulator")
	if not bool(buy_reg.get("ok", false)):
		return "failed to buy corrupt_regulator: %s" % str(buy_reg)
	var rc_reg := RunController.new(prof_reg, SEED, DoomsdayClock.new(360000, 0, 0, 0), {}, 10)
	rc_reg.attach_sovereign()
	rc_reg.world = Barons.for_new_run()
	for id in rc_reg.world.ids():
		Takeover.take(rc_reg.world, id, Takeover.PLAYER, rc_reg)
	rc_reg.open_rescue()
	if not rc_reg.has_regulatory_perk() or not rc_reg.has_debt_leverage() or not rc_reg.has_buyout_perk():
		return "real corrupt_regulator unlock must grant sovereign perk checks"
	if rc_reg.sovereign.get_bribe_cost(rc_reg.has_regulatory_perk()) != 33750:
		return "expected discounted bribe cost 33,750, got %d" % rc_reg.sovereign.get_bribe_cost(rc_reg.has_regulatory_perk())
	# Profile 2: real Golden Parachutes purchase of hostile_buyout_line (via seed_capital -> asset_protection).
	var prof_buy := MetaProfile.new()
	prof_buy.severance_points = 1000
	for pid in ["seed_capital", "asset_protection", "hostile_buyout_line"]:
		var br: Dictionary = tree.buy(prof_buy, pid)
		if not bool(br.get("ok", false)):
			return "failed to buy %s: %s" % [pid, str(br)]
	var rc_buy := RunController.new(prof_buy, SEED + 1, DoomsdayClock.new(360000, 0, 0, 0), {}, 10)
	rc_buy.attach_sovereign()
	rc_buy.world = Barons.for_new_run()
	for id in rc_buy.world.ids():
		Takeover.take(rc_buy.world, id, Takeover.PLAYER, rc_buy)
	rc_buy.open_rescue()
	if rc_buy.has_regulatory_perk():
		return "hostile_buyout_line alone should not grant regulatory perk"
	if not rc_buy.has_debt_leverage() or not rc_buy.has_buyout_perk():
		return "real hostile_buyout_line unlock must grant debt leverage and buyout perk"
	if rc_buy.sovereign.get_debt_choke_cost(rc_buy.has_debt_leverage()) >= rc_buy.sovereign.get_debt_choke_cost(false):
		return "hostile_buyout_line did not discount debt choke cost"
	if rc_buy.sovereign.get_privatize_cost(rc_buy.has_buyout_perk()) >= rc_buy.sovereign.get_privatize_cost(false):
		return "hostile_buyout_line did not discount privatize cost"
	# Discounts must survive RunController to_dict() / from_dict() roundtrip.
	var loaded_reg: RunController = RunController.from_dict(JSON.parse_string(JSON.stringify(rc_reg.to_dict())))
	var loaded_buy: RunController = RunController.from_dict(JSON.parse_string(JSON.stringify(rc_buy.to_dict())))
	if not loaded_reg.has_regulatory_perk() or loaded_reg.sovereign.get_bribe_cost(loaded_reg.has_regulatory_perk()) != 33750:
		return "corrupt_regulator sovereign discount did not survive to_dict/from_dict"
	if not loaded_buy.has_debt_leverage() or not loaded_buy.has_buyout_perk():
		return "hostile_buyout_line sovereign discounts did not survive to_dict/from_dict"
	# M0Loop.start_next_run() must keep sovereign attached on Run 2+ (and not attach on bare runs).
	var hud := OrbitalHUD.new(rc_buy)
	var lp := M0Loop.new(hud)
	var next_rc: RunController = lp.start_next_run()
	if next_rc == null or not next_rc.sovereign_enabled:
		return "M0Loop.start_next_run() did not keep sovereign attached on Run 2+"
	for id in next_rc.world.ids():
		Takeover.take(next_rc.world, id, Takeover.PLAYER, next_rc)
	if not next_rc.open_rescue() or next_rc.sovereign == null or not next_rc.sovereign.is_active():
		return "Run 2+ from start_next_run() did not trigger sovereign decree on open_rescue()"
	if not next_rc.has_debt_leverage() or not next_rc.has_buyout_perk():
		return "Run 2+ lost Golden Parachutes unlocks for sovereign discounts"
	var bare_rc := RunController.new(null, SEED + 2)
	var bare_lp := M0Loop.new(OrbitalHUD.new(bare_rc))
	var bare_next: RunController = bare_lp.start_next_run()
	if bare_next == null or bare_next.sovereign_enabled:
		return "bare M0Loop without sovereign must not gain sovereign_enabled on start_next_run()"
	return "ok"


func test_sovereign_dead_perk_modifiers_ignored_and_would_bankrupt_guards() -> String:
	# Dead unlock-id keys in perk_modifiers must not grant sovereign perks.
	var rc := _make_monopoly_rc(100000, 0)
	rc.perk_modifiers["corrupt_regulator"] = true
	rc.perk_modifiers["hostile_buyout_line"] = true
	if rc.has_regulatory_perk() or rc.has_debt_leverage() or rc.has_buyout_perk():
		return "dead perk_modifiers keys must not grant sovereign perks"

	# Bribe WOULD_BANKRUPT guard: CR 45000 >= cost 45000, debt 1000 -> post-bribe cr=0 < debt=1000.
	var rc_bribe := _make_monopoly_rc(45000, 1000)
	rc_bribe.open_rescue()
	if bool(rc_bribe.assess()["insolvent"]):
		return "bribe fixture must start solvent"
	if rc_bribe.resolve_sovereign_bribe():
		return "resolve_sovereign_bribe must refuse when post-bribe state would be insolvent"
	if rc_bribe.cr != 45000 or not rc_bribe.sovereign.is_active():
		return "refused bribe mutated state"

	# Debt choke WOULD_BANKRUPT guard: when cost exceeds relief and pushes CR below remaining debt.
	var rc_choke := _make_monopoly_rc(36000, 35000)
	rc_choke.open_rescue()
	rc_choke.sovereign.debt_choke_cost_cr = 36000
	rc_choke.sovereign.debt_choke_required_debt = 35000
	rc_choke.doomsday.accrued_interest = 500
	if bool(rc_choke.assess()["insolvent"]):
		return "choke fixture must start solvent"
	if rc_choke.resolve_sovereign_debt_choke():
		return "resolve_sovereign_debt_choke must refuse when post-choke state would be insolvent"
	if rc_choke.cr != 36000 or rc_choke.doomsday.principal_debt != 35000 or not rc_choke.sovereign.is_active():
		return "refused debt choke mutated state"
	return "ok"


func test_nationalized_end_run_order_and_pause_signals_and_post_end_interrupt() -> String:
	var rc := _make_monopoly_rc(100000, 0)
	rc.open_rescue()

	var paused_events: Array[bool] = []
	rc.sim_clock.paused_changed.connect(func(p: bool): paused_events.append(p))

	var seen_reason: Array[String] = []
	var seen_award: Array[int] = []
	var seen_over: Array[bool] = []
	var rc_ref: WeakRef = weakref(rc)
	rc.sovereign_nationalized.connect(func():
		var inst: RunController = rc_ref.get_ref()
		if inst != null:
			seen_reason.append(inst.end_reason)
			seen_award.append(inst.severance_award)
			seen_over.append(inst.is_run_over())
	)

	rc.sovereign.ticks_remaining = 1
	rc.sim_clock.step(1.0 / 60.0 + 0.0001)

	if seen_reason.size() != 1 or seen_reason[0] != "nationalized":
		return "end_reason not populated before sovereign_nationalized signal: %s" % str(seen_reason)
	if seen_over.size() != 1 or not seen_over[0]:
		return "is_run_over() was false when sovereign_nationalized fired"
	if seen_award.size() != 1 or seen_award[0] <= 0 or seen_award[0] != rc.severance_award:
		return "severance_award not populated before sovereign_nationalized signal: %s vs %d" % [str(seen_award), rc.severance_award]
	if paused_events.is_empty() or not paused_events.has(true):
		return "expected paused_changed(true) on nationalization, got %s" % str(paused_events)

	# _interrupt_check() must return true immediately when is_run_over() so SimClock halts post-end.
	if not rc._interrupt_check():
		return "_interrupt_check() must return true when is_run_over()"
	rc.sim_clock.paused = false
	rc.doomsday.add_principal(999999)
	var bp_seen: Array[bool] = []
	rc.bankruptcy_pending.connect(func(_a): bp_seen.append(true))
	var ticks_before: int = rc.sim_clock.total_ticks
	var executed: int = rc.sim_clock.step(0.1)
	if executed != 1 or rc.sim_clock.total_ticks != ticks_before + 1 or not rc.sim_clock.paused:
		return "SimClock did not immediately interrupt post-end: exec=%d paused=%s" % [executed, str(rc.sim_clock.paused)]
	if not bp_seen.is_empty():
		return "bankruptcy_pending fired after run was already over"

	# finish_sovereign_buyout() must pause via sim_clock.pause() and emit paused_changed(true).
	var rc2 := _make_monopoly_rc(120000, 0)
	rc2.open_rescue()
	if not rc2.resolve_sovereign_privatize():
		return "resolve_sovereign_privatize failed"
	var paused2: Array[bool] = []
	rc2.sim_clock.paused_changed.connect(func(p: bool): paused2.append(p))
	var award: int = rc2.finish_sovereign_buyout()
	if award <= 0 or not rc2.sim_clock.paused or not paused2.has(true):
		return "finish_sovereign_buyout did not emit paused_changed(true): award=%d paused=%s events=%s" % [award, str(rc2.sim_clock.paused), str(paused2)]

	# _on_demo_limit_reached() must pause via sim_clock.pause() and emit paused_changed(true).
	var rc3 := RunController.new(null, SEED + 5, DoomsdayClock.new(360000, 0, 0, 0), {}, 10)
	var paused3: Array[bool] = []
	rc3.sim_clock.paused_changed.connect(func(p: bool): paused3.append(p))
	rc3._on_demo_limit_reached()
	if not rc3.is_demo_completed() or not rc3.sim_clock.paused or not paused3.has(true):
		return "_on_demo_limit_reached did not emit paused_changed(true): demo=%s paused=%s events=%s" % [str(rc3.is_demo_completed()), str(rc3.sim_clock.paused), str(paused3)]

	return "ok"


func test_debt_choke_leverage_preserves_relief_and_borrow_ltv_cap() -> String:
	# 1. With has_debt_leverage() == true and 40,000 debt, relief must be the full 35,000 (not 20,000)
	#    and doomsday._compounding_base must be reduced immediately.
	var rc := _make_monopoly_rc(50000, 40000)
	rc.open_rescue()
	rc.profile.add_unlock("hostile_buyout_line")
	if not rc.has_debt_leverage():
		return "expected has_debt_leverage() == true"
	if rc.doomsday._compounding_base != 40000:
		return "expected initial _compounding_base 40000, got %d" % rc.doomsday._compounding_base
	if not rc.resolve_sovereign_debt_choke():
		return "expected resolve_sovereign_debt_choke() to succeed"
	if rc.doomsday.principal_debt != 5000:
		return "expected full 35k debt relief leaving 5000, got %d" % rc.doomsday.principal_debt
	if rc.doomsday._compounding_base != 5000:
		return "expected _compounding_base updated to 5000, got %d" % rc.doomsday._compounding_base

	# 2. borrow_cr() LTV cap: max_principal = maxi(5000, net_worth() * 2) with structured result.
	var rc_low := RunController.new(null, SEED, DoomsdayClock.new(36000, 0, 0, 0), {}, 10)
	rc_low.cr = 1000
	var b_low: Dictionary = rc_low.borrow_cr(50000)
	if not bool(b_low.get("ok", false)) or int(b_low.get("amount", 0)) != 5000 or rc_low.doomsday.principal_debt != 5000 or rc_low.cr != 6000 or int(b_low.get("total_debt", 0)) != 5000:
		return "expected low-NW borrow capped at 5000 floor, got %s debt=%d cr=%d" % [str(b_low), rc_low.doomsday.principal_debt, rc_low.cr]
	var b_cap: Dictionary = rc_low.borrow_cr(1000)
	if bool(b_cap.get("ok", false)) or int(b_cap.get("amount", 0)) != 0 or str(b_cap.get("reason", "")) != "LTV_LIMIT":
		return "expected additional borrow refused at LTV ceiling, got %s" % str(b_cap)

	var rc_hi := RunController.new(null, SEED, DoomsdayClock.new(36000, 0, 0, 0), {}, 10)
	rc_hi.cr = 10000
	var b_hi: Dictionary = rc_hi.borrow_cr(50000)
	if not bool(b_hi.get("ok", false)) or int(b_hi.get("amount", 0)) != 20000 or rc_hi.doomsday.principal_debt != 20000 or rc_hi.cr != 30000 or int(b_hi.get("cr", 0)) != 30000:
		return "expected 10k-NW borrow capped at 20000 (2x NW), got %s debt=%d cr=%d" % [str(b_hi), rc_hi.doomsday.principal_debt, rc_hi.cr]
	return "ok"


func test_debt_choke_evaluates_total_debt_and_relieves_burn_proportionally() -> String:
	# 1. Pure burn debt (principal = 0, accrued_burn = 35,000) must satisfy Debt Choke (#252).
	var rc_burn := _make_monopoly_rc(60000, 0)
	rc_burn.open_rescue()
	rc_burn.doomsday.accrued_burn = 35000
	if not rc_burn.sovereign.can_debt_choke(rc_burn.cr, rc_burn.doomsday.principal_debt, false, rc_burn.doomsday.accrued_burn, rc_burn.doomsday.accrued_interest):
		return "can_debt_choke(5-arg) must evaluate accrued_burn toward threshold"
	if not rc_burn.sovereign.can_debt_choke_clock(rc_burn.cr, rc_burn.doomsday, false):
		return "can_debt_choke_clock must evaluate total debt including burn"
	if not rc_burn.can_sovereign_debt_choke():
		return "can_sovereign_debt_choke must be true for 35k burn-only debt"
	if not rc_burn.resolve_sovereign_debt_choke():
		return "resolve_sovereign_debt_choke failed for 35k burn-only debt"
	if rc_burn.cr != 35000 or rc_burn.doomsday.accrued_burn != 0 or rc_burn.doomsday.get_total_debt() != 0:
		return "burn-only debt choke did not clear burn debt: cr=%d burn=%d total=%d" % [rc_burn.cr, rc_burn.doomsday.accrued_burn, rc_burn.doomsday.get_total_debt()]
	if rc_burn.sovereign.status != SovereignTakeover.STATUS_DEBT_CHOKED:
		return "expected STATUS_DEBT_CHOKED for burn-only choke, got %s" % rc_burn.sovereign.status

	# 2. Mixed debt (principal 15k + burn 20k + interest 5k = 40k): principal alone is below 20k/35k,
	#    but total debt meets 35k and relief (35k) applies proportionally across all three buckets.
	var rc_mix := _make_monopoly_rc(60000, 15000)
	rc_mix.open_rescue()
	rc_mix.doomsday.accrued_burn = 20000
	rc_mix.doomsday.accrued_interest = 5000
	rc_mix.doomsday._compounding_base = 20000
	if not rc_mix.can_sovereign_debt_choke():
		return "mixed 40k total debt must be eligible for debt choke"
	if not rc_mix.resolve_sovereign_debt_choke():
		return "resolve_sovereign_debt_choke failed on mixed 40k debt"
	# Proportional 35/40 = 87.5% relief: principal 15000->1875, burn 20000->2500, interest 5000->625.
	if rc_mix.doomsday.principal_debt != 1875 or rc_mix.doomsday.accrued_burn != 2500 or rc_mix.doomsday.accrued_interest != 625:
		return "unexpected proportional remaining buckets: p=%d b=%d i=%d" % [rc_mix.doomsday.principal_debt, rc_mix.doomsday.accrued_burn, rc_mix.doomsday.accrued_interest]
	if rc_mix.doomsday.get_total_debt() != 5000:
		return "expected 5000 total remaining debt after 35k relief, got %d" % rc_mix.doomsday.get_total_debt()
	if rc_mix.doomsday.get_compounding_debt_base() != 2500:
		return "expected _compounding_base clamped to 1875+625=2500, got %d" % rc_mix.doomsday.get_compounding_debt_base()

	# 3. Leverage perk with mixed 20k debt (5k principal + 12k burn + 3k interest) clears all buckets.
	var rc_lev := _make_monopoly_rc(40000, 5000)
	rc_lev.open_rescue()
	rc_lev.doomsday.accrued_burn = 12000
	rc_lev.doomsday.accrued_interest = 3000
	rc_lev.doomsday._compounding_base = 8000
	if rc_lev.can_sovereign_debt_choke():
		return "20k total debt without leverage perk should not qualify for 35k threshold"
	rc_lev.profile.add_unlock("hostile_buyout_line")
	if not rc_lev.can_sovereign_debt_choke():
		return "20k mixed total debt with leverage perk must qualify"
	if not rc_lev.resolve_sovereign_debt_choke():
		return "resolve_sovereign_debt_choke failed for 20k leveraged mixed debt"
	if rc_lev.doomsday.get_total_debt() != 0 or rc_lev.doomsday.get_compounding_debt_base() != 0:
		return "expected full 20k debt cleared, got total=%d base=%d" % [rc_lev.doomsday.get_total_debt(), rc_lev.doomsday.get_compounding_debt_base()]

	# 4. Burn-heavy WOULD_BANKRUPT guard: CR 25k, burn 40k -> cost 25k leaves CR 0 < remaining burn 5k.
	var rc_bk := _make_monopoly_rc(25000, 0)
	rc_bk.open_rescue()
	rc_bk.doomsday.accrued_burn = 40000
	if rc_bk.can_sovereign_debt_choke() or rc_bk.resolve_sovereign_debt_choke():
		return "burn-heavy debt choke that leaves corp insolvent must be refused"
	if rc_bk.cr != 25000 or rc_bk.doomsday.accrued_burn != 40000 or not rc_bk.sovereign.is_active():
		return "refused burn-heavy debt choke mutated state"
	return "ok"


func test_privatize_would_bankrupt_guard_blocks_borrowed_buyout() -> String:
	var rc := _make_monopoly_rc(30000, 0)
	var cost: int = SovereignTakeover.load_default().get_privatize_cost(false)
	var b: Dictionary = rc.borrow_cr(cost - rc.cr)
	if not bool(b.get("ok", false)) or rc.cr < cost:
		return "setup borrow failed: %s cr=%d cost=%d" % [str(b), rc.cr, cost]
	rc.open_rescue()
	if rc.resolve_sovereign_privatize():
		return "resolve_sovereign_privatize must refuse when borrowed-CR spend leaves corp insolvent"
	if rc.cr != cost or not rc.sovereign.is_active() or rc.is_sovereign_buyout():
		return "refused privatize mutated state: cr=%d status=%s buyout=%s" % [rc.cr, rc.sovereign.status, str(rc.is_sovereign_buyout())]
	return "ok"


func test_borrow_blocked_during_sovereign_decree_and_prevents_debt_choke_printer() -> String:
	var rc := _make_monopoly_rc(30000, 0)
	rc.open_rescue()
	var nw_before: int = rc.net_worth()
	if rc.borrow_limit_cr() != 0 or rc.borrow_headroom_cr() != 0:
		return "borrow_limit_cr/headroom must be 0 during active sovereign decree"
	var b: Dictionary = rc.borrow_cr(35000)
	if bool(b.get("ok", true)) or str(b.get("reason", "")) != "SOVEREIGN_DECREE":
		return "borrow_cr during active sovereign decree must return SOVEREIGN_DECREE, got %s" % str(b)
	if rc.cr != 30000 or rc.doomsday.get_total_debt() != 0:
		return "refused borrow_cr mutated state: cr=%d debt=%d" % [rc.cr, rc.doomsday.get_total_debt()]
	if rc.can_sovereign_debt_choke() or rc.resolve_sovereign_debt_choke():
		return "debt choke must not succeed after blocked borrow"
	if rc.net_worth() > nw_before:
		return "net_worth increased via borrow+debt_choke: %d -> %d" % [nw_before, rc.net_worth()]
	return "ok"


func test_sovereign_preserves_across_chapter11_when_rescue_open() -> String:
	var rc := _make_monopoly_rc(100000, 0)
	var decree_count: Array[int] = [0]
	rc.sovereign_decree_issued.connect(func(_d): decree_count[0] += 1)
	if not rc.open_rescue() or rc.sovereign == null or decree_count[0] != 1:
		return "initial open_rescue failed to trigger sovereign"
	rc.sovereign.ticks_remaining = 500
	# File Chapter 11: sovereign MUST persist while rescue is active so Ch.11 cannot skip the boss.
	rc.doomsday.add_principal(500000)
	rc.pending_bankruptcy = true
	if rc.file_bankruptcy().is_empty():
		return "expected Chapter 11 filing to run"
	if rc.sovereign == null or not rc.sovereign.is_active():
		return "after Ch.11 with rescue open expected active sovereign preserved, got %s" % str(rc.sovereign)
	if rc.sovereign.ticks_remaining != 500:
		return "expected sovereign ticks_remaining preserved at 500, got %d" % rc.sovereign.ticks_remaining
	if rc.rescue == null or not rc.rescue.is_open():
		return "expected rescue to stay open across Ch.11"
	# Re-taking monopoly on Corp #2 must not issue a duplicate decree.
	for id in rc.world.ids():
		Takeover.take(rc.world, str(id), Takeover.PLAYER, rc)
	rc.check_monopoly()
	if decree_count[0] != 1:
		return "expected no duplicate decree when reclaiming monopoly with preserved sovereign, got %d" % decree_count[0]
	return "ok"


func test_sovereign_modal_singular_round_remaining() -> String:
	var rc := _make_monopoly_rc()
	rc.open_rescue()
	var lp := M0Loop.new(OrbitalHUD.new(rc))
	rc.sovereign.ticks_remaining = rc.ticks_per_round
	var m1: Dictionary = CommissionModal.sovereign_decree_model(lp, rc)
	rc.sovereign.ticks_remaining = 2 * rc.ticks_per_round
	var m2: Dictionary = CommissionModal.sovereign_decree_model(lp, rc)
	var v1: String = ""
	var v2: String = ""
	for r in m1["rows"]:
		if str(r.get("kind", "")) == "kv" and str(r.get("key", "")) == Loc.t("SOVEREIGN_SEIZURE_TIMER"):
			v1 = str(r.get("value", ""))
	for r in m2["rows"]:
		if str(r.get("kind", "")) == "kv" and str(r.get("key", "")) == Loc.t("SOVEREIGN_SEIZURE_TIMER"):
			v2 = str(r.get("value", ""))
	if v1 != "1 ROUND REMAINING" or v2 != "2 ROUNDS REMAINING":
		return "expected '1 ROUND REMAINING' / '2 ROUNDS REMAINING', got '%s' / '%s'" % [v1, v2]
	return "ok"
