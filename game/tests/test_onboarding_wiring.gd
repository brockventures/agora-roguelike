extends RefCounted
## Tests for the first-hour tutorial wired into Main (#36 First-Hour Onboarding Flow, task 2):
## the signal translation, the reading hold and its exits, and the proof that the hold and the
## listeners cannot move the run (hash equality on vs off at equal sim ticks, through the real
## Main wiring).

const MAIN_SCENE_PATH := "res://scenes/main.tscn"
const FRAME: float = 1.0 / 60.0 + 0.0001
const TICKS_PER_ROUND: int = 4


func _btn(index: int) -> InputEventJoypadButton:
	var e := InputEventJoypadButton.new()
	e.button_index = index
	e.pressed = true
	return e


func _action(name: String) -> InputEventAction:
	var e := InputEventAction.new()
	e.action = name
	e.pressed = true
	return e


## A Main with a short-round run, not in the tree (like test_travel). `on` builds the tutorial.
func _main(on: bool, p_seed: int = 11, with_nodes: bool = false) -> MainScene:
	var m: MainScene = (load(MAIN_SCENE_PATH) as PackedScene).instantiate()
	var rc := RunController.new(null, p_seed, null, {}, TICKS_PER_ROUND)
	m.bags = Bags.new("m0", null, p_seed)
	m.initialize_systems(rc)
	if with_nodes:
		m._resolve_child_nodes()
		m._build_readouts()
	rc.sim_clock.set_paused(false)
	if on:
		m.enable_onboarding()
	return m


func _ticks(m: MainScene) -> int:
	return m.controller.sim_clock.total_ticks


func _hash(m: MainScene) -> String:
	return RunSave.state_hash(m.controller, m.loop.market, m.bags)


func _canon(m: MainScene) -> String:
	return RunSave.canonical(RunSave.capture(m.controller, m.loop.market, m.bags))


# ---- wiring ---------------------------------------------------------------------------

func test_headless_main_has_no_tutorial() -> String:
	var m: MainScene = (load(MAIN_SCENE_PATH) as PackedScene).instantiate()
	m.start_new_run(5)
	var ok: bool = m.onboarding == null and not m.is_onboarding_held()
	m._process(FRAME)
	ok = ok and _ticks(m) > 0
	m.free()
	return "ok" if ok else "a Main without persistence must not build or hold on a tutorial"


func test_persistence_builds_the_tutorial_and_loads_its_state() -> String:
	var dir := "user://test_tmp/onbw_%d" % Time.get_ticks_usec()
	var seeded := AccessibilitySettings.new()
	seeded.set_tutorial_enabled(false)
	seeded.mark_tutorial_seen("tabs")
	var store := SaveStore.new(dir)
	seeded.save(store)
	var m: MainScene = (load(MAIN_SCENE_PATH) as PackedScene).instantiate()
	m.start_new_run(5)
	m.enable_persistence(store)
	var built: bool = m.onboarding != null and m.onboarding.settings == m.settings
	var loaded: bool = not m.settings.tutorial_enabled and m.settings.tutorial_seen == ["tabs"]
	m.free()
	SteamService.set_shared(null)
	load("res://tests/test_save_load.gd")._rm_rf(store.dir)
	DirAccess.remove_absolute("user://test_tmp")
	if not built:
		return "enable_persistence did not build the tutorial on Main's settings"
	if not loaded:
		return "the saved tutorial_enabled / tutorial_seen were not loaded into Main's settings"
	return "ok"


func test_events_are_translated_from_the_signals_that_already_fire() -> String:
	var m := _main(true)
	var ob: Onboarding = m.onboarding
	if ob.active_id() != "tabs":
		return "a fresh player starts on the tabs beat, got '%s'" % ob.active_id()
	m.handle_input(_btn(JOY_BUTTON_RIGHT_SHOULDER))  # RB: Market tab
	if not ob.is_seen("tabs") or m.loop.tab_name() != "MARKET":
		return "tab_changed MARKET did not complete the tabs beat"
	if ob.active_id() != "order":
		return "market tab should make the order beat active, got '%s'" % ob.active_id()
	m._onb_update()
	m.handle_input(_btn(JOY_BUTTON_A))  # dismiss the hold
	m.handle_input(_btn(JOY_BUTTON_A))  # the order
	if m.loop.total_fills < 1 or not ob.is_seen("order"):
		return "order_executed did not reach the tutorial (fills %d)" % m.loop.total_fills
	if int(ob.context()["fills"]) != m.loop.total_fills:
		return "context fills drifted from the loop's count"
	# round_advanced from the controller: the debt beat latches after the order beat.
	for i in TICKS_PER_ROUND + 2:
		m._process(FRAME)
	if ob.active_id() != "debt":
		return "round_advanced did not make the debt beat active, got '%s'" % ob.active_id()
	m.free()
	return "ok"


func test_departure_arrival_and_the_sell_beat() -> String:
	var m := _main(true, 11, true)
	var ob: Onboarding = m.onboarding
	var rc: RunController = m.controller
	rc.cargo = {"ORE": 40}
	m.loop.total_fills = 1  # the player has already traded; only the cargo and route matter here
	ob.settings.mark_tutorial_seen("tabs")
	ob.settings.mark_tutorial_seen("order")
	ob.settings.mark_tutorial_seen("debt")
	m.hud.set_station("ceres")
	m._onb_update()
	if ob.active_id() != "leave":
		return "cargo + route card + Map tab should show the leave beat, got '%s'" % ob.active_id()
	m._onb_hold = ""
	rc.depart("ceres")
	if ob.context()["in_transit"] != true or not ob.is_seen("leave"):
		return "transit_departed did not reach the tutorial"
	for i in 12 * TICKS_PER_ROUND:
		m._process(FRAME)
		if not rc.is_in_transit():
			break
	if rc.is_in_transit() or ob.active_id() != "sell":
		return "transit_arrived did not make the sell beat active (active '%s')" % ob.active_id()
	m.free()
	return "ok"


func test_conditional_beats_from_headlines_phases_filing_and_run_end() -> String:
	var m := _main(true)
	var ob: Onboarding = m.onboarding
	ob.set_enabled(false)  # conditional beats ignore it; core beats stop
	for k in ["HL_RIVAL_RAID_PAID", "HL_FILL"]:
		m.hud.headline_emitted.emit({"key": k})
	if ob.active_id() != "":
		return "an unrelated headline must not fire a beat, got '%s'" % ob.active_id()
	m.hud.post_headline_tr("HL_CORRIDOR_DELAY", [{}, {}, 1], "HAZARD", "WARNING")
	if ob.active_id() != "raid":
		return "a corridor hazard headline should fire the raid beat, got '%s'" % ob.active_id()
	m.controller.run_collapsed.emit()  # run_ended: tutorial already off, nothing else changes
	m.loop._set_phase(M0Loop.PHASE_PERKS)
	m.loop._set_phase(M0Loop.PHASE_SUMMARY)
	if not ob.is_seen("perks") and ob.active_id() != "raid":
		return "perk screen open/close should be translated"
	m.free()
	var m2 := _main(true)
	m2.controller.bankruptcy_filed.emit({})
	var filed: bool = m2.onboarding.active_id() == "tabs"  # lowest numbered wins, chapter11 queues
	m2.onboarding.settings.set_tutorial_enabled(false)
	m2.onboarding._refresh()
	filed = filed and m2.onboarding.active_id() == "chapter11"
	m2.free()
	return "ok" if filed else "bankruptcy_filed should queue the chapter11 beat behind the lower-numbered one"


func test_a_new_run_rewires_the_controller_signals() -> String:
	var m := _main(true)
	var old: RunController = m.controller
	m.onboarding.settings.mark_tutorial_seen("tabs")
	m.onboarding.settings.mark_tutorial_seen("order")
	var rc2 := RunController.new(null, 12, null, {}, TICKS_PER_ROUND)
	m.initialize_systems(rc2)
	if old.round_advanced.is_connected(m._onb_on_round_advanced):
		return "the old controller is still connected"
	if not rc2.round_advanced.is_connected(m._onb_on_round_advanced):
		return "the new controller is not connected"
	m.free()
	return "ok"


func test_active_beat_is_recomputed_on_load_without_a_hold() -> String:
	var m := _main(false)
	m.handle_input(_btn(JOY_BUTTON_RIGHT_SHOULDER))  # a loaded game sitting on the Market tab
	m.enable_onboarding()
	m._onb_resume()
	if m.onboarding.active_id() != "order":
		return "the load should resume the order beat, got '%s'" % m.onboarding.active_id()
	m._process(FRAME)
	if m.is_onboarding_held() or _ticks(m) == 0:
		return "a load must not raise a hold; the row is on the card and the clock runs"
	m.free()
	return "ok"


func test_the_row_is_hidden_while_a_modal_owns_the_screen_and_the_hold_waits() -> String:
	var m := _main(true)
	m.onboarding.settings.mark_tutorial_seen("tabs")  # make the order beat the one in question
	m.handle_input(_btn(JOY_BUTTON_RIGHT_SHOULDER))
	m.loop._set_overlay(M0Loop.OVERLAY_CRISIS)
	m._onb_update()
	if m.is_onboarding_held() or not m._onb_notes().is_empty():
		return "no hold and no row while a modal owns the screen"
	m.loop._set_overlay(M0Loop.OVERLAY_NONE)
	if not m.is_onboarding_held():
		return "the hold should be raised when the modal closes"
	m.free()
	return "ok"


# ---- the hold ---------------------------------------------------------------------------

func test_hold_neutrality() -> String:
	var m := _main(true)
	m._process(FRAME)
	if not m.is_onboarding_held():
		return "the tabs beat should hold on its first frame"
	var clock: SimClock = m.controller.sim_clock
	var t0: int = _ticks(m)
	var h0: String = _hash(m)
	var c0: String = JSON.stringify(clock.to_dict())
	var handled := [0]
	m.loop.action_handled.connect(func(_a): handled[0] += 1)
	for i in 120:
		m._process(FRAME)
	if _ticks(m) != t0 or _hash(m) != h0 or JSON.stringify(clock.to_dict()) != c0:
		return "a held game moved: ticks %d -> %d" % [t0, _ticks(m)]
	if clock.paused or clock.auto_paused_reason != "":
		return "the hold wrote the clock (paused=%s reason=%s)" % [str(clock.paused), clock.auto_paused_reason]
	# The confirm press is consumed by Main and reaches no m0_* handler: no departure either.
	m.hud.set_station("ceres")
	var cr0: int = m.controller.cr
	if not m.handle_input(_btn(JOY_BUTTON_A)):
		return "Main should consume the confirm press"
	if handled[0] != 0 or m.controller.is_in_transit() or m.controller.cr != cr0 or m.loop.total_fills != 0:
		return "the dismissal leaked into M0Loop (actions %d)" % handled[0]
	if m.is_onboarding_held():
		return "the dismissal did not end the hold"
	m._process(FRAME)
	if _ticks(m) <= t0:
		return "the sim should run again after the dismissal"
	# And the hold is raised once: the same beat never holds again.
	for i in 20:
		m._process(FRAME)
	if m.is_onboarding_held():
		return "a beat's hold must be raised once"
	m.free()
	return "ok"


func test_hold_exits_start_a_modal_and_view() -> String:
	# Start: ends the hold and still reaches the loop, which pauses through its own path.
	var m := _main(true)
	m._process(FRAME)
	m.handle_input(_action(M0Loop.ACT_PAUSE))
	m._process(FRAME)
	if m.is_onboarding_held() or not m.controller.sim_clock.paused:
		return "Start should end the hold and pause the clock as it always does"
	m.free()
	# A modal: ends the hold.
	var m2 := _main(true)
	m2._process(FRAME)
	m2.loop._set_overlay(M0Loop.OVERLAY_CRISIS)
	m2._process(FRAME)
	if m2.is_onboarding_held():
		return "a modal should end the hold"
	m2.free()
	# View: settings freezes the sim on its own; the hold survives and resumes after.
	var m3 := _main(true)
	m3._process(FRAME)
	var t0: int = _ticks(m3)
	m3.handle_input(_action(InputRemap.ACT_SETTINGS))
	for i in 10:
		m3._process(FRAME)
	if not m3.settings_menu.is_open or not m3.is_onboarding_held() or _ticks(m3) != t0:
		return "View should open settings with the hold still up and the sim still"
	m3.settings_menu.close()
	m3._process(FRAME)
	if not m3.is_onboarding_held() or _ticks(m3) != t0:
		return "returning from settings should return to the hold"
	m3.handle_input(_btn(JOY_BUTTON_A))
	m3._process(FRAME)
	if _ticks(m3) <= t0:
		return "the sim should run after the hold is dismissed"
	m3.free()
	return "ok"


func test_no_hold_when_the_clock_is_already_paused() -> String:
	var m := _main(false)
	m.controller.sim_clock.set_paused(true)
	m.enable_onboarding()
	m._process(FRAME)
	if m.is_onboarding_held():
		return "a beat that shows while the clock is paused holds nothing"
	m.controller.sim_clock.set_paused(false)
	m._process(FRAME)
	if m.is_onboarding_held():
		return "the skipped hold must not be raised later"
	m.free()
	return "ok"


func test_a_non_holding_beat_never_holds() -> String:
	var m := _main(true)
	m.onboarding.set_enabled(false)
	m.hud.post_headline_tr("HL_CORRIDOR_HELD", [], "HAZARD", "WARNING")
	m._process(FRAME)
	if m.onboarding.active_id() != "raid" or m.is_onboarding_held():
		return "raid is a conditional beat with holds=false"
	m.free()
	return "ok"


# ---- the surface (debug-grade) -----------------------------------------------------------

func test_held_state_shows_on_the_speed_chip_and_the_card() -> String:
	var m: MainScene = (load(MAIN_SCENE_PATH) as PackedScene).instantiate()
	m.start_new_run(11)
	m._resolve_child_nodes()
	m._build_readouts()
	m.controller.sim_clock.set_paused(false)
	m.enable_onboarding()
	m._process(FRAME)
	m._refresh_readouts()
	var speed_chip: Dictionary = {}
	for c in m._hdr["chips"]:
		if str(c["key"]) == "SPEED":
			speed_chip = c
	var speed: String = (speed_chip["value"] as Label).text
	var notes: Array = m._onb_notes()
	var held_chip: String = str(notes[0]["text"]) if not notes.is_empty() else ""
	var ok: bool = m.is_onboarding_held() and speed == Loc.t("ONB_HELD") and held_chip == "ORIENTATION 1/5 · HELD" and str(notes[1]["text"]) == "A: Resume"
	m.handle_input(_btn(JOY_BUTTON_A))
	m._refresh_readouts()
	var after: String = (speed_chip["value"] as Label).text
	var chip_after: String = str(m._onb_notes()[0]["text"])
	m.free()
	if not ok:
		return "held state not shown: speed '%s' chip '%s'" % [speed, held_chip]
	if after != "1x" or chip_after != "ORIENTATION 1/5":
		return "after the dismissal the chip should read ORIENTATION 1/5 and SPEED 1x, got '%s' / '%s'" % [chip_after, after]
	return "ok"


# ---- determinism ---------------------------------------------------------------------------

## The scripted game: Map -> Market, one order, then rounds of waiting. With `on`, the script
## also sends the hold dismissals (the confirm presses) the tutorial asks for; a held frame
## advances zero ticks, so the two runs are compared after the same number of sim ticks.
func _play(on: bool, target_ticks: int, counters: Dictionary) -> MainScene:
	var m := _main(on)
	m.controller.cr = 20000
	m.controller.round_advanced.connect(func(_r): counters["rounds"] += 1)
	m.hud.gamepad_focus.order_executed.connect(func(_p): counters["fills"] += 1)
	var presses := [0]
	var frames := [0]
	var step := func():
		frames[0] += 1
		if frames[0] > 3000:
			counters["stuck"] = "ticks %d overlay '%s' held %s tab %s" % [_ticks(m), m.loop.overlay_state, str(m.is_onboarding_held()), m.loop.tab_name()]
			return
		if m.loop.overlay_state == M0Loop.OVERLAY_CRISIS:
			m.loop.acknowledge_crisis()  # the same in both runs
		m._process(FRAME)
		if on and m.is_onboarding_held():
			presses[0] += 1
			if not m.handle_input(_btn(JOY_BUTTON_A)):
				counters["leaks"] += 1
	while _ticks(m) < 20 and not counters.has("stuck"):
		step.call()
	m.handle_input(_btn(JOY_BUTTON_RIGHT_SHOULDER))  # Market
	step.call()  # the order beat's hold, dismissed when on
	m.handle_input(_btn(JOY_BUTTON_A))  # the order itself
	while _ticks(m) < target_ticks and not counters.has("stuck"):
		step.call()
	counters["presses"] = presses[0]
	return m


func test_tutorial_on_and_off_give_identical_run_hash_through_main() -> String:
	var target: int = 6 * TICKS_PER_ROUND + 3
	var c_off := {"rounds": 0, "fills": 0, "leaks": 0}
	var c_on := {"rounds": 0, "fills": 0, "leaks": 0}
	var off := _play(false, target, c_off)
	var on := _play(true, target, c_on)
	var why := ""
	if c_on.has("stuck") or c_off.has("stuck"):
		why = "script stuck: on %s / off %s" % [str(c_on.get("stuck", "")), str(c_off.get("stuck", ""))]
	elif int(c_on["presses"]) < 2:
		why = "the tutorial-on script should include hold dismissals, got %d" % int(c_on["presses"])
	elif on.loop.total_fills < 1 or off.loop.total_fills != on.loop.total_fills:
		why = "both runs must place the order (off %d, on %d)" % [off.loop.total_fills, on.loop.total_fills]
	elif _ticks(on) != _ticks(off):
		why = "tick counts differ: %d vs %d" % [_ticks(on), _ticks(off)]
	elif int(c_on["leaks"]) != 0:
		why = "a dismissal was not consumed by Main"
	elif _hash(on) != _hash(off):
		why = "state_hash differs with the tutorial on"
	elif _canon(on) != _canon(off):
		why = "RunSave.capture differs with the tutorial on"
	elif c_on["rounds"] != c_off["rounds"] or c_on["fills"] != c_off["fills"] or int(c_on["rounds"]) < 3:
		why = "signal emission counts differ: %s vs %s" % [str(c_on), str(c_off)]
	elif JSON.stringify(on.controller.sim_clock.to_dict()) != JSON.stringify(off.controller.sim_clock.to_dict()):
		why = "the clock state differs"
	off.free()
	on.free()
	return why if why != "" else "ok"


func test_a_swallowed_confirm_is_what_keeps_the_hash_equal() -> String:
	# Negative control: if the dismissal reached M0Loop on the Map tab it would depart and the
	# hash would differ. Send the press straight to the loop and watch the run diverge.
	var a := _main(false)
	var b := _main(false)
	a.hud.set_station("ceres")
	b.hud.set_station("ceres")
	var went: bool = a.loop.handle_input(_btn(JOY_BUTTON_A)) and a.controller.is_in_transit()
	for i in 10:
		a._process(FRAME)
		b._process(FRAME)
	var diverged: bool = went and not b.controller.is_in_transit() and _hash(a) != _hash(b)
	var reason: String = a.loop.last_depart_reason
	a.free()
	b.free()
	return "ok" if diverged else "the control press should have departed and moved the hash (went %s: %s)" % [str(went), reason]


func test_policy_signals_are_translated() -> String:
	var m := _main(true)
	var rc: RunController = m.controller
	rc.attach_policies()
	var ob: Onboarding = m.onboarding
	ob.settings.set_tutorial_enabled(false)
	rc.policy_pending.emit(1)
	if ob.active_id() != "policy":
		return "policy_pending should activate the policy beat, got '%s'" % ob.active_id()
	rc.policy_adopted.emit("training_module")
	var ok: bool = ob.is_seen("policy") and ob.active_id() == "" and not m.is_onboarding_held()
	m.free()
	return "ok" if ok else "policy_adopted should complete the beat with no hold"


func test_round_burn_pulse_and_checklist_wiring() -> String:
	var m := _main(true, 11, true)
	var heard: Array = []
	m.tactile_audio.sound_played.connect(func(id, _bus, _db, _p): heard.append(id))
	var chk0: Array = m.get_flight_checklist_notes()
	if chk0.size() != 4:
		m.free()
		return "Expected chip + 3 checklist lines on Run 1, got %s" % str(chk0)
	var card0: String = str(m._card_notes())
	if not card0.contains("FLIGHT CHECKLIST 0/3"):
		m.free()
		return "Desk notes (_card_notes) did not include initial flight checklist: %s" % card0
	# Negative-EV Earth FUEL -> Luna must not tick the Mars MACHINERY -> Ceres/Earth loop.
	m._onb_on_order_executed({"side": "BUY", "station": "earth", "commodity": "FUEL", "price": 15.0, "qty": 2, "total_cr": 30, "fee": 0})
	if int(m.onboarding.checklist_state()["completed_count"]) != 0:
		m.free()
		return "Negative-EV Earth FUEL buy must not complete step 1"
	m._onb_on_order_executed({"side": "BUY", "station": "mars", "commodity": "MACHINERY", "price": 14.0, "qty": 2, "total_cr": 28, "fee": 0})
	var card1: String = str(m._card_notes())
	if not card1.contains("FLIGHT CHECKLIST 1/3") or not card1.contains("[x] 1."):
		m.free()
		return "Step 1 did not tick on _card_notes after buying MACHINERY at Mars: %s" % card1
	m._onb_on_departed({"origin": "mars", "destination": "luna"})
	if int(m.onboarding.checklist_state()["completed_count"]) != 1:
		m.free()
		return "Luna departure must not complete step 2 (expects Ceres or Earth)"
	m._onb_on_departed({"origin": "mars", "destination": "ceres"})
	var card2: String = str(m._card_notes())
	if not card2.contains("FLIGHT CHECKLIST 2/3") or not card2.contains("[x] 2."):
		m.free()
		return "Step 2 did not tick on _card_notes after departing to Ceres: %s" % card2
	m._onb_on_order_executed({"side": "SELL", "station": "ceres", "commodity": "MACHINERY", "price": 29.0, "qty": 1, "total_cr": 29, "fee": 0})
	if not m.get_flight_checklist_notes().is_empty() or str(m._card_notes()).contains("FLIGHT CHECKLIST"):
		m.free()
		return "Checklist should auto-dismiss from _card_notes after profitable sell"
	m._onb_on_round_advanced(1)
	if m.round_pulse_count != 1 or m.round_pulse_timer <= 0.0 or not heard.has(TactileAudio.ROUND_PULSE):
		m.free()
		return "Round advance did not trigger visual/tactile burn pulse: count=%d timer=%f heard=%s" % [m.round_pulse_count, m.round_pulse_timer, str(heard)]
	# Run-1 Severance lift floor (>= 100) grants shortfall once on Run 1 only.
	var prof := MetaProfile.new()
	var lift1: int = m.onboarding.apply_first_run_severance_lift(prof, 40)
	var lift_dup: int = m.onboarding.apply_first_run_severance_lift(prof, 40)
	if lift1 != 60 or prof.severance_points != 60 or lift_dup != 0:
		m.free()
		return "Run-1 Severance lift wrong: lift1=%d pts=%d dup=%d" % [lift1, prof.severance_points, lift_dup]
	var m2 := _main(true, 11, true)
	m2.controller.profile.runs_completed = 1
	m2._onb_sync_context()
	var empty_run2: bool = m2.get_flight_checklist_notes().is_empty()
	var lift_run2: int = m2.onboarding.apply_first_run_severance_lift(prof, 10)
	m2.free()
	m.free()
	if not empty_run2:
		return "Flight checklist notes should be empty on Run 2+"
	if lift_run2 != 0:
		return "Run-1 Severance lift must not apply on Run 2+, got %d" % lift_run2
	return "ok"


func test_debt_beat_does_not_force_hold() -> String:
	var m := _main(true)
	var ob: Onboarding = m.onboarding
	var debt_beat: Dictionary = ob.beat("debt")
	if debt_beat.is_empty() or bool(debt_beat.get("holds", true)):
		m.free()
		return "debt beat must not force a reading hold: %s" % str(debt_beat)
	ob.settings.mark_tutorial_seen("tabs")
	ob.settings.mark_tutorial_seen("order")
	ob.handle({"type": "round_advanced"})
	m._onb_update()
	var held: bool = m.is_onboarding_held()
	var active: String = ob.active_id()
	m.free()
	if active != "debt" or held:
		return "debt beat should show without holding input (active=%s held=%s)" % [active, str(held)]
	return "ok"


func test_galnet_feed_and_desk_notes_group_cr_digits() -> String:
	var rc := RunController.new(null, 84)
	var hud := OrbitalHUD.new(rc)
	GalnetFeed.post_baron_headline(hud, rc, {"kind": "offer", "baron": "ares_heavy", "qty": 60, "commodity": "MACHINERY", "station": "mars", "rounds": 6, "total": 12500})
	GalnetFeed.post_baron_headline(hud, rc, {"kind": "missed", "baron": "ares_heavy", "penalty": 3400})
	GalnetFeed.post_corridor_headline(hud, {"kind": "corridor_raid", "ransom": 1750})
	var texts: Array = hud.galnet_headlines.map(func(h): return str(h["text"]))
	if not texts[2].contains("12,500 CR"):
		return "HL_ARES_OFFER did not group CR digits: %s" % texts[2]
	if not texts[1].contains("3,400 CR"):
		return "HL_ARES_MISSED did not group penalty digits: %s" % texts[1]
	if not texts[0].contains("1,750 CR") or str(hud.galnet_headlines[0].get("key", "")) != "HL_RAID_PAID":
		return "HL_RAID_PAID did not group ransom or lost its key: %s" % str(hud.galnet_headlines[0])
	var fmt_rent: String = DeskNotesView._fmt_grouped("SIDE_HELD_RENT", [Loc.group_digits(2500)])
	if not fmt_rent.contains("2,500 CR"):
		return "DeskNotesView did not group CR digits: %s" % fmt_rent
	var fmt_strain: String = DeskNotesView._fmt_grouped("SIDE_FLEET_STRAIN", ["KESSLER", Loc.group_digits(1200), Loc.group_digits(4500), 3])
	if not fmt_strain.contains("1,200 CR") or not fmt_strain.contains("4,500 DEBT"):
		return "SIDE_FLEET_STRAIN did not group CR/DEBT digits: %s" % fmt_strain
	return "ok"


func test_demo_completed_sovereign_nationalized_and_buyout_signals() -> String:
	var m := _main(true)
	var old: RunController = m.controller
	var ob: Onboarding = m.onboarding
	if not old.demo_completed.is_connected(m._onb_on_run_ended):
		m.free()
		return "demo_completed not connected to _onb_on_run_ended"
	if not old.sovereign_nationalized.is_connected(m._onb_on_run_ended):
		m.free()
		return "sovereign_nationalized not connected to _onb_on_run_ended"
	if not old.corp_ended.is_connected(m._onb_on_corp_ended):
		m.free()
		return "corp_ended not connected to _onb_on_corp_ended"

	ob.settings.set_tutorial_enabled(true)
	old.demo_completed.emit()
	if ob.settings.tutorial_enabled:
		m.free()
		return "demo_completed did not fire run_ended"
	ob.settings.set_tutorial_enabled(true)
	old.sovereign_nationalized.emit()
	if ob.settings.tutorial_enabled:
		m.free()
		return "sovereign_nationalized did not fire run_ended"
	ob.settings.set_tutorial_enabled(true)
	old.corp_ended.emit({"reason": "bankruptcy"})
	if not ob.settings.tutorial_enabled:
		m.free()
		return "non-buyout corp_ended must not fire run_ended"
	old.corp_ended.emit({"reason": "sovereign_buyout"})
	if ob.settings.tutorial_enabled:
		m.free()
		return "sovereign_buyout corp_ended did not fire run_ended"

	var rc2 := RunController.new(null, 19, null, {}, TICKS_PER_ROUND)
	m.initialize_systems(rc2)
	var disconnected_ok: bool = (
		not old.demo_completed.is_connected(m._onb_on_run_ended)
		and not old.sovereign_nationalized.is_connected(m._onb_on_run_ended)
		and not old.corp_ended.is_connected(m._onb_on_corp_ended)
		and rc2.demo_completed.is_connected(m._onb_on_run_ended)
		and rc2.sovereign_nationalized.is_connected(m._onb_on_run_ended)
		and rc2.corp_ended.is_connected(m._onb_on_corp_ended)
	)
	m.free()
	return "ok" if disconnected_ok else "onboarding end signals were not disconnected/reconnected across initialize_systems"


func test_settings_menu_clears_loop_held() -> String:
	var m := _main(false)
	m.loop._held["m0_down"] = true
	if not m.handle_input(_action(InputRemap.ACT_SETTINGS)):
		m.free()
		return "ACT_SETTINGS was not consumed"
	if not m.settings_menu.is_open or not m.loop._held.is_empty():
		var h: String = str(m.loop._held)
		m.free()
		return "opening settings_menu did not clear loop._held (%s)" % h
	m.loop._held["m0_up"] = true
	m.settings_menu.close()
	var cleared_on_close: bool = m.loop._held.is_empty()
	m.free()
	return "ok" if cleared_on_close else "closing settings_menu did not clear loop._held"


func test_continue_saved_run_refreshes_modifiers_and_commission() -> String:
	var dir := "user://test_tmp/onbw_cont_%d" % Time.get_ticks_usec()
	var store := SaveStore.new(dir)
	var m: MainScene = (load(MAIN_SCENE_PATH) as PackedScene).instantiate()
	var rc := RunController.new(MetaProfile.new(), 23, null, {}, TICKS_PER_ROUND)
	rc.world = Barons.for_new_run()
	rc.attach_policies()
	rc.attach_sovereign()
	m.bags = Bags.new("m0", null, 23)
	m.initialize_systems(rc)
	m.enable_persistence(store)
	m.save_all()
	var prof := store.load_profile()
	prof.consultants = ["enforcement"] as Array[String]
	m._loaded_profile = prof
	store.save_profile(prof)
	var ok: bool = m.continue_saved_run()
	var want_bps: int = Commission.param("enforcement", "unstable_ratio_bps", DoomsdayClock.UNSTABLE_RATIO_BPS)
	var got_bps: int = m.controller.doomsday.unstable_ratio_bps if m.controller != null and m.controller.doomsday != null else -1
	m.free()
	SteamService.set_shared(null)
	load("res://tests/test_save_load.gd")._rm_rf(store.dir)
	DirAccess.remove_absolute("user://test_tmp")
	if not ok:
		return "continue_saved_run returned false"
	return "ok" if got_bps == want_bps else "expected unstable_ratio_bps=%d after continue_saved_run, got %d" % [want_bps, got_bps]


func test_first_run_severance_lift_fires_on_run_collapse() -> String:
	var m := _main(true)
	var rc: RunController = m.controller
	rc.severance_award = 35
	rc.profile.severance_points = 35
	rc.run_collapsed.emit()
	var after_first: int = rc.profile.severance_points
	rc.run_collapsed.emit()
	var after_second: int = rc.profile.severance_points
	m.free()
	if after_first != 100:
		return "expected Run-1 collapse to lift severance_points to 100, got %d" % after_first
	if after_second != 100:
		return "first-run severance lift must apply only once, got %d" % after_second
	return "ok"


func test_onb_sync_context_uses_profile_runs_completed_floor() -> String:
	var m := _main(true)
	var rc: RunController = m.controller
	var ob: Onboarding = m.onboarding
	rc.corp_number = 1
	rc.profile.runs_completed = 1
	m._onb_sync_context()
	var run_num: int = ob._run_number
	var checklist_active: bool = ob.is_checklist_active()
	var lift: int = ob.apply_first_run_severance_lift(rc.profile, 20)
	m.free()
	if run_num != 2:
		return "expected onboarding run_number=2 when profile.runs_completed=1, got %d" % run_num
	if checklist_active:
		return "Run-1 checklist must not arm when profile.runs_completed=1"
	if lift != 0:
		return "Run-1 severance lift must not grant when profile.runs_completed=1, got %d" % lift
	return "ok"


func test_onb_hold_submit_release_emits_no_click_up() -> String:
	var m := _main(true)
	var heard: Array = []
	m.tactile_audio.sound_played.connect(func(id, _bus, _db, _p): heard.append(id))
	m._process(FRAME)
	if not m.is_onboarding_held():
		m.free()
		return "expected onboarding hold to be raised on first frame"
	var press_a := _btn(JOY_BUTTON_A)
	var rel_a := InputEventJoypadButton.new()
	rel_a.button_index = JOY_BUTTON_A
	rel_a.pressed = false
	if not m.handle_input(press_a) or m.is_onboarding_held():
		m.free()
		return "ACT_SUBMIT press did not clear _onb_hold"
	heard.clear()
	m.tactile_audio.advance_time(1.0)
	var rel_consumed: bool = m.handle_input(rel_a)
	var click_on_dismiss_rel: bool = heard.has(TactileAudio.KEY_CLICK_UP)
	if not rel_consumed or click_on_dismiss_rel:
		m.free()
		return "ACT_SUBMIT release after clearing _onb_hold must be suppressed with no KEY_CLICK_UP (consumed=%s heard=%s)" % [str(rel_consumed), str(heard)]
	# Subsequent normal ACT_SUBMIT press + release on Market tab plays KEY_CLICK_UP normally.
	m.loop.set_tab(M0Loop.Tab.MARKET)
	m.controller.cr = 20000
	if not m.handle_input(press_a):
		m.free()
		return "normal ACT_SUBMIT press after hold dismissal failed"
	heard.clear()
	m.tactile_audio.advance_time(1.0)
	var normal_rel_ok: bool = m.handle_input(rel_a) and heard.has(TactileAudio.KEY_CLICK_UP)
	m.free()
	return "ok" if normal_rel_ok else "subsequent normal ACT_SUBMIT release did not emit KEY_CLICK_UP: %s" % str(heard)


func test_first_run_severance_lift_via_real_doomsday_collapse() -> String:
	# 1. Fresh Run 1 ending via real doomsday collapse (loop.advance()).
	# Keep starting CR (5,000 -> ~40 natural Severance < 100) so the +100 lift must trigger.
	var m := _main(true)
	var rc: RunController = m.controller
	rc.cr = 5000
	rc.doomsday.ticks_remaining = 1
	var steps: int = 0
	while not rc.is_collapsed() and steps < 20:
		m.loop.advance(FRAME)
		steps += 1
	var collapsed_ok: bool = rc.is_collapsed()
	var run1_pts: int = rc.profile.severance_points
	var run1_lifted: bool = rc.profile.first_run_lift_granted
	var run1_num: int = m.onboarding._run_number
	m.free()
	if not collapsed_ok:
		return "loop.advance() did not collapse Run 1 within 20 frames"
	if run1_pts < 100 or not run1_lifted:
		return "Run-1 real collapse missed +100 lift: pts=%d lifted=%s run_num=%d" % [run1_pts, str(run1_lifted), run1_num]

	# 2. Run 1 after a Chapter 11 filing stays Run 1 and grants the lift on real collapse.
	var m_ch11 := _main(true)
	var rc_ch11: RunController = m_ch11.controller
	rc_ch11.pending_bankruptcy = true
	var report: Dictionary = rc_ch11.file_bankruptcy()
	m_ch11._onb_sync_context()
	var post_filing_num: int = m_ch11.onboarding._run_number
	rc_ch11.sim_clock.set_paused(false)
	rc_ch11.doomsday.ticks_remaining = 1
	steps = 0
	while not rc_ch11.is_collapsed() and steps < 20:
		m_ch11.loop.advance(FRAME)
		steps += 1
	var ch11_pts: int = rc_ch11.profile.severance_points
	var ch11_lifted: bool = rc_ch11.profile.first_run_lift_granted
	var ch11_num: int = m_ch11.onboarding._run_number
	m_ch11.free()
	if report.is_empty():
		return "file_bankruptcy() returned empty report"
	if post_filing_num != 1:
		return "expected run_number=1 after Ch.11 filing in Run 1, got %d" % post_filing_num
	if ch11_pts < 100 or not ch11_lifted:
		return "Run-1 collapse after Ch.11 missed +100 lift: pts=%d lifted=%s run_num=%d" % [ch11_pts, str(ch11_lifted), ch11_num]

	# 3. Run 2 collapse does not grant the first-run lift.
	var m2 := _main(true)
	var rc2: RunController = m2.controller
	rc2.profile.runs_completed = 1
	rc2.cr = 5000
	rc2.doomsday.ticks_remaining = 1
	steps = 0
	while not rc2.is_collapsed() and steps < 20:
		m2.loop.advance(FRAME)
		steps += 1
	var run2_lifted: bool = rc2.profile.first_run_lift_granted
	var run2_num: int = m2.onboarding._run_number
	m2.free()
	if run2_lifted:
		return "Run 2 collapse must not grant first-run severance lift (run_num=%d)" % run2_num
	return "ok"
