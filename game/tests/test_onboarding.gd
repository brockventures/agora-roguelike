extends RefCounted
## Tests for the first-hour tutorial model (#36 First-Hour Onboarding Flow, task 1): the beat
## table and its validator, the transitions, the settings persistence, and the proof that a
## tutorial listening to a live session cannot move the run hash.

const TMP_ROOT := "user://test_tmp"
static var _counter: int = 0


func _store() -> SaveStore:
	_counter += 1
	return SaveStore.new("%s/onb_%d_%d" % [TMP_ROOT, Time.get_ticks_usec(), _counter])


func _cleanup(store: SaveStore) -> void:
	load("res://tests/test_save_load.gd")._rm_rf(store.dir)
	DirAccess.remove_absolute(TMP_ROOT)


func _ob() -> Onboarding:
	return Onboarding.new(AccessibilitySettings.new())


func _ev(type: String, extra: Dictionary = {}) -> Dictionary:
	var e: Dictionary = {"type": type}
	e.merge(extra)
	return e


func _valid_table() -> Dictionary:
	return {"version": 1, "beats": [{
		"id": "a", "kind": "core", "holds": true, "title_key": "ONB_A_T", "line_keys": ["ONB_A_1"],
		"fires": {"context": {"tab": "MAP"}}, "done": {"on": ["tab_changed"]}}]}


# ---- data ----

func test_shipped_table_loads_and_validates() -> String:
	var r: Dictionary = Onboarding.load_data()
	if not bool(r["ok"]):
		return "shipped table invalid: %s" % r["error"]
	var ids: Array[String] = Onboarding.beat_ids()
	if ids != ["tabs", "order", "debt", "leave", "sell", "raid", "chapter11", "perks", "policy"]:
		return "unexpected beat ids: %s" % str(ids)
	for b in r["beats"]:
		# `debt` is intentionally non-blocking (holds=false) so Round 1 does not freeze player input.
		var want_hold: bool = b["kind"] == "core" and b["id"] != "debt"
		if bool(b["holds"]) != want_hold:
			return "holds mismatch for beat %s: got %s, want %s" % [b["id"], str(b["holds"]), str(want_hold)]
	return "ok"


func test_validator_accepts_a_minimal_table() -> String:
	var errs: Array[String] = Onboarding.validate(_valid_table())
	return "ok" if errs.is_empty() else str(errs)


func test_validator_rejects_hostile_tables() -> String:
	var bad: Array = []
	bad.append("string")
	bad.append(null)
	bad.append({})
	bad.append({"version": 2, "beats": _valid_table()["beats"]})
	bad.append({"version": 1, "beats": "nope"})
	bad.append({"version": 1, "beats": []})
	var t := _valid_table()
	t["beats"][0]["id"] = "Bad Id"
	bad.append(t)
	t = _valid_table()
	t["beats"][0]["holds"] = "yes"
	bad.append(t)
	t = _valid_table()
	t["beats"][0]["kind"] = "optional"
	bad.append(t)
	t = _valid_table()
	t["beats"][0]["line_keys"] = ["ONB_1", "ONB_2", "ONB_3", "ONB_4"]
	bad.append(t)
	t = _valid_table()
	t["beats"][0]["title_key"] = "plain text"
	bad.append(t)
	t = _valid_table()
	t["beats"][0]["done"]["on"] = ["not_an_event"]
	bad.append(t)
	t = _valid_table()
	t["beats"][0]["done"]["count"] = 0
	bad.append(t)
	t = _valid_table()
	t["beats"][0]["fires"] = {"requires": ["later"]}
	bad.append(t)
	t = _valid_table()
	t["beats"][0]["fires"]["context"] = {"tab": 5}
	bad.append(t)
	t = _valid_table()
	t["beats"][0]["fires"]["context"] = {"mood": "sad"}
	bad.append(t)
	t = _valid_table()
	t["beats"][0]["surprise"] = 1
	bad.append(t)
	t = _valid_table()
	t["beats"].append(t["beats"][0].duplicate(true))
	bad.append(t)
	for i in bad.size():
		if Onboarding.validate(bad[i]).is_empty():
			return "hostile table %d was accepted: %s" % [i, str(bad[i])]
	return "ok"


func test_an_invalid_table_leaves_the_model_inert() -> String:
	var ob := Onboarding.new(AccessibilitySettings.new(), {"ok": false, "error": "broken", "beats": []})
	ob.handle(_ev("tab_changed", {"tab": "MARKET"}))
	if ob.load_error != "broken" or ob.active_id() != "" or not ob.beats.is_empty():
		return "invalid table should give an inert model"
	return "ok"


# ---- settings persistence ----

func test_tutorial_keys_default_and_round_trip() -> String:
	var plain := AccessibilitySettings.from_dict({})
	if not plain.tutorial_enabled or not plain.tutorial_seen.is_empty():
		return "defaults wrong: %s" % str(plain.to_dict())
	var store := _store()
	var s := AccessibilitySettings.new()
	s.set_tutorial_enabled(false)
	s.mark_tutorial_seen("order")
	s.mark_tutorial_seen("tabs")
	s.mark_tutorial_seen("tabs")
	s.save(store)
	var back := AccessibilitySettings.load_from(store)
	var err := ""
	if back.tutorial_enabled or back.tutorial_seen != ["order", "tabs"]:
		err = "round trip lost state: %s" % str(back.to_dict())
	elif AccessibilitySettings.from_dict(plain.to_dict()).to_dict() != plain.to_dict():
		err = "defaults do not round trip"
	_cleanup(store)
	return "ok" if err == "" else err


func test_hostile_settings_fall_back_to_defaults() -> String:
	var cases: Array = [
		{"tutorial_enabled": "false", "tutorial_seen": 7},
		{"tutorial_enabled": 0, "tutorial_seen": "tabs"},
		{"tutorial_enabled": null, "tutorial_seen": {"tabs": true}},
		{"tutorial_enabled": [true], "tutorial_seen": [1, null, {}, ["tabs"], "nope", "../etc"]},
	]
	for c in cases:
		var store := _store()
		store.save_settings(c)
		var s := AccessibilitySettings.load_from(store)
		_cleanup(store)
		if not s.tutorial_enabled or not s.tutorial_seen.is_empty():
			return "hostile %s gave %s" % [str(c), str(s.to_dict())]
	var mixed := AccessibilitySettings.from_dict({"tutorial_enabled": false, "tutorial_seen": ["sell", "tabs", "tabs", 3, "bogus", "order"]})
	if mixed.tutorial_enabled or mixed.tutorial_seen != ["order", "sell", "tabs"]:
		return "mixed list not cleaned: %s" % str(mixed.to_dict())
	var s2 := AccessibilitySettings.new()
	if s2.mark_tutorial_seen("bogus") or not s2.tutorial_seen.is_empty():
		return "unknown beat id accepted"
	return "ok"


func test_reset_defaults_leaves_the_tutorial_alone() -> String:
	var s := AccessibilitySettings.new()
	s.set_tutorial_enabled(false)
	s.mark_tutorial_seen("tabs")
	s.reset_defaults()
	Palette.set_current(Palette.DEFAULT)
	return "ok" if (not s.tutorial_enabled and s.tutorial_seen == ["tabs"]) else "reset touched the tutorial"


# ---- transitions ----

func test_fresh_player_starts_on_the_tabs_beat() -> String:
	var ob := _ob()
	if ob.active_id() != "tabs":
		return "expected tabs, got '%s'" % ob.active_id()
	var b: Dictionary = ob.active_beat()
	if int(b["index"]) != 0 or int(b["total"]) != 9 or not ob.holds_now():
		return "active_beat wrong: %s" % str(b)
	return "ok"


func test_core_loop_walks_beats_one_to_five() -> String:
	var ob := _ob()
	if ob.handle(_ev("tab_changed", {"tab": "MARKET"})) != "order" or not ob.is_seen("tabs"):
		return "tab to MARKET should finish tabs and show order"
	if ob.handle(_ev("order_executed", {"side": "BUY", "station": "Mars"})) != "" or not ob.is_seen("order"):
		return "first fill should finish order"
	if ob.handle(_ev("round_advanced")) != "debt":
		return "round after the first fill should show debt"
	if ob.handle(_ev("round_advanced")) != "debt":
		return "debt needs two more rounds"
	if ob.handle(_ev("round_advanced")) != "" or not ob.is_seen("debt"):
		return "debt should finish after two more rounds"
	ob.handle(_ev("tab_changed", {"tab": "MAP"}))
	if ob.set_context({"hold_empty": false, "route_card": true}) != "leave":
		return "hold plus route card on MAP should show leave"
	if ob.handle(_ev("transit_departed")) != "" or not ob.is_seen("leave"):
		return "departing should finish leave"
	if ob.handle(_ev("transit_arrived")) != "sell":
		return "arrival should show sell"
	if ob.handle(_ev("order_executed", {"side": "SELL", "station": "Mars"})) != "sell":
		return "selling back at the buy station must not finish sell"
	if ob.handle(_ev("order_executed", {"side": "SELL", "station": "Ceres"})) != "":
		return "selling elsewhere should finish sell"
	if ob.is_enabled():
		return "finishing sell should switch the core tutorial off"
	return "ok"


func test_doing_it_first_marks_the_beat_done_silently() -> String:
	var ob := _ob()
	ob.handle(_ev("order_executed", {"side": "BUY", "station": "Mars"}))
	if not ob.is_seen("order"):
		return "a fill before the beat showed should mark it done"
	ob.handle(_ev("tab_changed", {"tab": "MARKET"}))
	if ob.active_id() != "":
		return "order is done, nothing should show on MARKET, got '%s'" % ob.active_id()
	return "ok"


func test_lower_numbered_beat_wins_and_nothing_is_preempted() -> String:
	var ob := _ob()
	ob.handle(_ev("tab_changed", {"tab": "MARKET"}))
	ob.handle(_ev("order_executed", {"side": "BUY", "station": "Mars"}))
	ob.handle(_ev("corridor_raid"))
	if ob.active_id() != "raid":
		return "raid should show once nothing else is active, got '%s'" % ob.active_id()
	ob.handle(_ev("round_advanced"))
	if ob.active_id() != "raid":
		return "an active beat must not be preempted by a later one"
	# Raid needs two rounds; the first counted above, the debt latch came from the same round.
	ob.handle(_ev("round_advanced"))
	if ob.active_id() != "debt":
		return "queued debt should show after raid, got '%s'" % ob.active_id()
	return "ok"


func test_conditional_beats_ignore_enabled_and_core_beats_obey_it() -> String:
	var ob := _ob()
	ob.set_enabled(false)
	if ob.active_id() != "":
		return "disabled tutorial should show no core beat"
	ob.handle(_ev("tab_changed", {"tab": "MARKET"}))
	if ob.active_id() != "":
		return "core beat showed while disabled"
	if ob.handle(_ev("bankruptcy_filed")) != "chapter11":
		return "conditional beat should still show while disabled"
	ob.handle(_ev("round_advanced"))
	ob.handle(_ev("round_advanced"))
	if ob.active_id() != "" or not ob.is_seen("chapter11"):
		return "chapter11 should finish after two rounds"
	ob.handle(_ev("perk_screen_opened"))
	if ob.active_id() != "perks":
		return "perks should show on first perk screen"
	ob.handle(_ev("perk_screen_closed"))
	if not ob.is_seen("perks") or ob.holds_now():
		return "perks should finish on leaving the screen"
	return "ok"


func test_turning_it_back_on_replays_core_beats_only() -> String:
	var ob := _ob()
	ob.handle(_ev("tab_changed", {"tab": "MARKET"}))
	ob.handle(_ev("order_executed", {"side": "BUY", "station": "Mars"}))
	ob.handle(_ev("corridor_hazard"))
	ob.handle(_ev("round_advanced"))
	ob.handle(_ev("round_advanced"))
	ob.set_enabled(false)
	ob.set_enabled(true)
	var seen: Array[String] = ob.settings.tutorial_seen
	if seen != ["raid"]:
		return "replay should clear core beats and keep conditional ones, got %s" % str(seen)
	ob.handle(_ev("tab_changed", {"tab": "MAP"}))
	ob.set_context({"fills": 0})
	if ob.active_id() != "tabs":
		return "replay should restart at tabs, got '%s'" % ob.active_id()
	return "ok"


func test_run_end_switches_the_tutorial_off() -> String:
	var ob := _ob()
	ob.handle(_ev("run_ended"))
	if ob.is_enabled() or ob.active_id() != "":
		return "first run end should disable the core tutorial"
	return "ok"


func test_active_beat_is_recomputed_from_live_state_after_a_load() -> String:
	var s := AccessibilitySettings.new()
	s.mark_tutorial_seen("tabs")
	s.mark_tutorial_seen("order")
	var ob := Onboarding.new(AccessibilitySettings.from_dict(s.to_dict()))
	if ob.active_id() != "":
		return "nothing should be active before context arrives"
	ob.set_context({"tab": "MAP", "hold_empty": false, "route_card": true})
	if ob.active_id() != "leave":
		return "leave should be recomputed from the live HUD, got '%s'" % ob.active_id()
	ob.set_context({"route_card": false})
	if ob.active_id() != "":
		return "a context beat should drop when its context goes"
	return "ok"


func test_bad_events_and_context_are_ignored() -> String:
	var ob := _ob()
	var before: String = ob.active_id()
	ob.handle({})
	ob.handle({"type": 5})
	ob.handle({"type": "teleport"})
	ob.set_context({"tab": 9, "fills": "many", "mood": "x", "hold_empty": 1})
	if ob.active_id() != before or ob.context() != _ob().context():
		return "malformed input changed state: %s" % str(ob.context())
	return "ok"


# ---- determinism ----

func _drive(s: Replay.Session) -> void:
	s.advance_frames(30)
	s.dispatch(M0Loop.ACT_TAB_NEXT)
	for i in 3:
		s.dispatch(M0Loop.ACT_RIGHT)
		s.dispatch(M0Loop.ACT_SUBMIT)
		s.advance_frames(400)
	s.dispatch(M0Loop.ACT_SPEED)
	s.advance_frames(500)
	s.dispatch(M0Loop.ACT_DOWN)
	s.dispatch(M0Loop.ACT_SUBMIT)
	s.advance_frames(300)


## Wires a tutorial to the live signals of a session, the way Main will.
func _attach(s: Replay.Session, ob: Onboarding, counts: Dictionary) -> void:
	s.loop.tab_changed.connect(func(tab: String) -> void:
		counts["tab"] = int(counts.get("tab", 0)) + 1
		ob.handle({"type": "tab_changed", "tab": tab}))
	s.hud.gamepad_focus.order_executed.connect(func(p: Dictionary) -> void:
		counts["order"] = int(counts.get("order", 0)) + 1
		ob.handle({"type": "order_executed", "side": p["side"], "station": p["station"]}))
	s.loop.round_completed.connect(func(_n: int) -> void:
		counts["round"] = int(counts.get("round", 0)) + 1
		ob.handle({"type": "round_advanced"}))


func test_tutorial_on_and_off_give_identical_run_hash() -> String:
	var off := Replay.Session.new(36)
	_drive(off)
	var on := Replay.Session.new(36)
	var ob := _ob()
	var counts: Dictionary = {}
	_attach(on, ob, counts)
	_drive(on)
	# The tutorial must have been live, or equality proves nothing.
	if not ob.is_seen("tabs") or int(counts.get("order", 0)) < 1 or int(counts.get("round", 0)) < 1:
		return "tutorial saw nothing: %s seen=%s" % [str(counts), str(ob.settings.tutorial_seen)]
	if on.state_hash() != off.state_hash():
		return "state_hash moved with the tutorial attached"
	var cap_on: String = JSON.stringify(RunSave.capture(on.controller, on.loop.market, on.bags), "", true)
	var cap_off: String = JSON.stringify(RunSave.capture(off.controller, off.loop.market, off.bags), "", true)
	if cap_on != cap_off:
		return "RunSave.capture differs with the tutorial attached"
	if on.controller.sim_clock.total_ticks != off.controller.sim_clock.total_ticks:
		return "sim ticks differ"
	return "ok"


func test_signal_emission_counts_match_with_and_without_the_listener() -> String:
	var plain: Dictionary = {}
	var s1 := Replay.Session.new(36)
	s1.loop.tab_changed.connect(func(_t: String) -> void: plain["tab"] = int(plain.get("tab", 0)) + 1)
	s1.hud.gamepad_focus.order_executed.connect(func(_p: Dictionary) -> void: plain["order"] = int(plain.get("order", 0)) + 1)
	s1.loop.round_completed.connect(func(_n: int) -> void: plain["round"] = int(plain.get("round", 0)) + 1)
	_drive(s1)
	var counts: Dictionary = {}
	var s2 := Replay.Session.new(36)
	_attach(s2, _ob(), counts)
	_drive(s2)
	return "ok" if plain == counts else "emission counts differ: %s vs %s" % [str(plain), str(counts)]


# ---- the "Orientation program" settings row (task 4) ----
func _act(action: String) -> InputEventAction:
	var e := InputEventAction.new()
	e.action = action
	e.pressed = true
	return e


func _tutorial_row(menu: SettingsMenu) -> int:
	for i in menu.rows().size():
		if int(menu.rows()[i]["kind"]) == SettingsMenu.Row.TUTORIAL:
			return i
	return -1


func test_settings_row_is_on_off_and_reachable_on_the_gamepad() -> String:
	var menu := SettingsMenu.new(AccessibilitySettings.new())
	menu.open()
	var row: int = _tutorial_row(menu)
	if row < 0:
		return "no tutorial row"
	for i in row:
		menu.handle_event(_act("ui_down"))
	if menu.cursor != row:
		return "D-pad did not reach the row"
	var on_text: String = menu.row_text(row, menu.rows()[row])
	if not on_text.contains(Loc.t("SET_TUTORIAL")) or not on_text.contains("< " + Loc.t("SET_ON") + " >"):
		return "default row text should read the label and < On >: %s" % on_text
	menu.handle_event(_act("ui_right"))
	if menu.settings.tutorial_enabled or not menu.row_text(row, menu.rows()[row]).contains("< " + Loc.t("SET_OFF") + " >"):
		return "Right should turn the tutorial off: %s" % menu.row_text(row, menu.rows()[row])
	menu.handle_event(_act("ui_accept"))
	if not menu.settings.tutorial_enabled:
		return "A should turn it back on"
	menu.handle_event(_act("ui_left"))
	return "ok" if not menu.settings.tutorial_enabled else "Left should toggle it"


func test_settings_row_off_stops_the_tutorial_and_on_replays_the_core_beats() -> String:
	var s := AccessibilitySettings.new()
	var ob := Onboarding.new(s)
	var menu := SettingsMenu.new(s)
	menu.onboarding = ob
	menu.open()
	menu.cursor = _tutorial_row(menu)
	ob.handle(_ev("tab_changed", {"tab": "MARKET"}))
	menu.handle_event(_act("ui_right"))
	if s.tutorial_enabled or ob.is_enabled() or ob.active_id() != "":
		return "OFF should stop the core beats, active '%s'" % ob.active_id()
	var kept: Array[String] = s.tutorial_seen.duplicate()
	menu.handle_event(_act("ui_right"))
	if not s.tutorial_enabled:
		return "ON did not enable"
	if not s.tutorial_seen.is_empty():
		return "ON should clear the core seen marks, still seen: %s (before: %s)" % [str(s.tutorial_seen), str(kept)]
	ob.set_context({"tab": "MAP", "fills": 0})
	return "ok" if ob.active_id() == "tabs" else "replay should restart at tabs, got '%s'" % ob.active_id()


func test_settings_row_works_without_a_live_model() -> String:
	var s := AccessibilitySettings.new()
	s.mark_tutorial_seen("tabs")
	var menu := SettingsMenu.new(s)
	menu.open()
	menu.cursor = _tutorial_row(menu)
	menu.handle_event(_act("ui_right"))
	menu.handle_event(_act("ui_right"))
	return "ok" if s.tutorial_enabled and not s.tutorial_seen.has("tabs") else "bare menu should still replay: %s" % str(s.to_dict())


func test_settings_row_persists_through_settings_json() -> String:
	var store := _store()
	var s := AccessibilitySettings.new()
	var menu := SettingsMenu.new(s)
	menu.open()
	menu.cursor = _tutorial_row(menu)
	menu.handle_event(_act("ui_right"))
	var saved_ok: bool = s.save(store) == OK
	var loaded: AccessibilitySettings = AccessibilitySettings.from_dict(store.load_settings())
	_cleanup(store)
	if not saved_ok:
		return "settings save failed"
	return "ok" if not loaded.tutorial_enabled else "OFF did not survive settings.json"


func test_main_wires_the_row_to_its_live_tutorial_model() -> String:
	var m: MainScene = load("res://scenes/main.gd").new()
	m.start_new_run(5)
	var ob: Onboarding = m.enable_onboarding()
	var wired: bool = m.settings_menu.onboarding == ob
	m.free()
	return "ok" if wired else "Main did not hand the settings menu its Onboarding"


func test_settings_row_label_is_in_the_string_table() -> String:
	var rows: Dictionary = load("res://tests/test_localization.gd").csv_rows()
	return "ok" if rows.has("SET_TUTORIAL") else "SET_TUTORIAL missing from agora_strings.csv"


func test_policy_beat_fires_on_pending_and_completes_on_adoption() -> String:
	var ob := Onboarding.new(AccessibilitySettings.new())
	ob.settings.set_tutorial_enabled(false)  # a conditional beat ignores the core switch
	var b: Dictionary = ob.beat("policy")
	if b.is_empty() or str(b["kind"]) != "conditional" or bool(b["holds"]):
		return "policy should be a conditional beat with no hold"
	ob.handle({"type": "policy_pending"})
	if ob.active_id() != "policy" or ob.holds_now():
		return "policy_pending should activate the beat without a hold, got '%s'" % ob.active_id()
	ob.handle({"type": "policy_adopted"})
	if ob.active_id() != "" or not ob.is_seen("policy"):
		return "policy_adopted should complete the beat"
	ob.handle({"type": "policy_pending"})
	if ob.active_id() != "":
		return "the beat shows once per player"
	var quiet := Onboarding.new(AccessibilitySettings.new())
	quiet.handle({"type": "policy_adopted"})
	return "ok" if quiet.is_seen("policy") else "adopting first should mark the beat done silently"


func test_first_run_flight_checklist_and_round_pulse() -> String:
	var ob := _ob()
	var steps_done: Array = []
	var completed_signals: Array = []
	var pulse_rounds: Array = []
	ob.checklist_step_completed.connect(func(sid: String) -> void: steps_done.append(sid))
	ob.checklist_completed.connect(func() -> void: completed_signals.append(true))
	ob.round_pulse_triggered.connect(func(r: int) -> void: pulse_rounds.append(r))

	if not ob.is_checklist_active() or ob.is_checklist_complete():
		return "Run 1 should start with active, incomplete 3-step flight checklist"
	var st0: Dictionary = ob.checklist_state()
	if int(st0.get("total_steps", 0)) != 3 or int(st0.get("completed_count", -1)) != 0:
		return "Expected 0/3 checklist state at start, got %s" % str(st0)

	# Step 1: Buy MACHINERY at Mars (other commodities or stations must not tick it)
	ob.handle(_ev("order_executed", {"side": "BUY", "station": "mars", "commodity": "ORE", "price": 20.0, "qty": 2}))
	ob.handle(_ev("order_executed", {"side": "BUY", "station": "earth", "commodity": "MACHINERY", "price": 15.0, "qty": 2}))
	if not steps_done.is_empty():
		return "Non-MACHINERY or non-Mars BUY should not complete Step 1: %s" % str(steps_done)
	ob.handle(_ev("order_executed", {"side": "BUY", "station": "mars", "commodity": "MACHINERY", "price": 15.0, "qty": 2}))
	if steps_done != ["purchase_propellant"] or not ob.is_checklist_active():
		return "Step 1 (purchase_propellant) did not complete cleanly: %s" % str(steps_done)

	# Round commit pulse feedback
	ob.handle(_ev("round_advanced", {"round": 1}))
	if ob.round_pulse_count() != 1 or pulse_rounds != [1]:
		return "Round advance should trigger tactile round pulse feedback, got %s" % str(pulse_rounds)

	# Step 2: Plot orbital burn to Ceres/Earth (other destinations must not tick it)
	ob.handle(_ev("transit_departed", {"destination": "luna"}))
	if steps_done != ["purchase_propellant"]:
		return "Non-Ceres/Earth departure should not complete Step 2: %s" % str(steps_done)
	ob.handle(_ev("transit_departed", {"destination": "ceres"}))
	if steps_done != ["purchase_propellant", "plot_orbital_burn"] or not ob.is_checklist_active():
		return "Step 2 (plot_orbital_burn) did not complete cleanly: %s" % str(steps_done)

	# Step 3: Execute profitable trade fill -> unprofitable sell must not tick, profitable sell completes & dismisses
	ob.handle(_ev("order_executed", {"side": "SELL", "station": "ceres", "commodity": "MACHINERY", "price": 12.0, "qty": 1}))
	if steps_done != ["purchase_propellant", "plot_orbital_burn"]:
		return "Unprofitable SELL (12.0 <= 15.0 buy cost) should not complete Step 3: %s" % str(steps_done)
	ob.handle(_ev("order_executed", {"side": "SELL", "station": "ceres", "commodity": "MACHINERY", "price": 28.0, "qty": 1}))
	if steps_done != ["purchase_propellant", "plot_orbital_burn", "profitable_trade_fill"]:
		return "Step 3 (profitable_trade_fill) did not complete cleanly: %s" % str(steps_done)
	if not ob.is_checklist_complete() or ob.is_checklist_active() or completed_signals.size() != 1:
		return "Checklist should auto-dismiss upon completing all 3 steps: %s" % str(ob.checklist_state())

	# Subsequent runs skip cleanly
	var ob_run2 := _ob()
	ob_run2.set_run_number(2)
	if ob_run2.is_checklist_active():
		return "Checklist must skip cleanly on subsequent runs (Run 2+)"
	return "ok"


func test_validate_uses_core_utils_is_int_for_whole_numbers() -> String:
	var t_ok := _valid_table()
	t_ok["version"] = 1.0
	t_ok["beats"][0]["done"]["count"] = 2.0
	var errs_ok: Array[String] = Onboarding.validate(t_ok)
	if not errs_ok.is_empty():
		return "expected whole float version/count to validate, got %s" % str(errs_ok)
	for bad_val in [1.5, INF, NAN, "1", true]:
		var t_bad := _valid_table()
		t_bad["version"] = bad_val
		if Onboarding.validate(t_bad).is_empty():
			return "expected invalid version %s to be rejected" % str(bad_val)
		var t_cnt := _valid_table()
		t_cnt["beats"][0]["done"]["count"] = bad_val
		if Onboarding.validate(t_cnt).is_empty():
			return "expected invalid done.count %s to be rejected" % str(bad_val)
	var ob := _ob()
	ob.set_context({"fills": 3.0})
	if int(ob.context()["fills"]) != 3:
		return "expected whole float fills context to coerce to 3, got %s" % str(ob.context()["fills"])
	ob.set_context({"fills": 4.5})
	if int(ob.context()["fills"]) != 3:
		return "expected fractional float fills context to be ignored, got %s" % str(ob.context()["fills"])
	return "ok"


func test_bank_corp_applies_first_run_severance_lift_only_when_attached() -> String:
	# 1. Unattached RunController leaves Parachutes.award_severance() math untouched.
	var bare_prof := MetaProfile.new()
	var bare := RunController.new(bare_prof, 42)
	var bare_award: int = bare.end_run("collapse")
	if bare_award >= Onboarding.FIRST_RUN_SEVERANCE_FLOOR or bare_prof.first_run_lift_granted or bare_prof.severance_points != bare_award:
		return "unattached RunController must not apply lift: award=%d pts=%d granted=%s" % [bare_award, bare_prof.severance_points, str(bare_prof.first_run_lift_granted)]

	# 2. Attached RunController lifts Run-1 award BEFORE carry_over & severance_awarded signal.
	var prof1 := MetaProfile.new()
	var rc1 := RunController.new(prof1, 42)
	var ob1 := _ob()
	rc1.attach_onboarding(ob1)
	var emitted: Array[int] = []
	rc1.severance_awarded.connect(func(pts: int) -> void: emitted.append(pts))
	var lifted_award: int = rc1.end_run("collapse")
	var carry_p: Dictionary = rc1.carry_over.get("persists", {})
	if lifted_award != Onboarding.FIRST_RUN_SEVERANCE_FLOOR or rc1.severance_award != Onboarding.FIRST_RUN_SEVERANCE_FLOOR:
		return "expected lifted award %d, got ret=%d var=%d" % [Onboarding.FIRST_RUN_SEVERANCE_FLOOR, lifted_award, rc1.severance_award]
	if prof1.severance_points != Onboarding.FIRST_RUN_SEVERANCE_FLOOR or not prof1.first_run_lift_granted:
		return "profile not updated by _bank_corp lift: pts=%d granted=%s" % [prof1.severance_points, str(prof1.first_run_lift_granted)]
	if int(carry_p.get("severance_awarded", -1)) != Onboarding.FIRST_RUN_SEVERANCE_FLOOR or int(carry_p.get("severance_balance", -1)) != Onboarding.FIRST_RUN_SEVERANCE_FLOOR:
		return "carry_over missing lifted severance: %s" % str(carry_p)
	if emitted != [Onboarding.FIRST_RUN_SEVERANCE_FLOOR]:
		return "severance_awarded signal did not emit lifted award: %s" % str(emitted)
	# Subsequent call (e.g. OnboardingController.handle_run_ended) must be an idempotent no-op.
	var dup_lift: int = ob1.apply_first_run_severance_lift(prof1, rc1.severance_award)
	if dup_lift != 0 or prof1.severance_points != Onboarding.FIRST_RUN_SEVERANCE_FLOOR:
		return "second lift call must be idempotent no-op: dup=%d pts=%d" % [dup_lift, prof1.severance_points]

	# 3. Mid-run Chapter 11 filing (reason == "bankruptcy", filings == 1) skips lift; Run-1 collapse still lifts.
	var prof_ch11 := MetaProfile.new()
	var rc_ch11 := RunController.new(prof_ch11, 42)
	var ob_ch11 := _ob()
	rc_ch11.attach_onboarding(ob_ch11)
	rc_ch11.pending_bankruptcy = true
	var report: Dictionary = rc_ch11.file_bankruptcy()
	if report.is_empty():
		return "expected non-empty bankruptcy report"
	if rc_ch11.profile.first_run_lift_granted or rc_ch11.severance_award >= Onboarding.FIRST_RUN_SEVERANCE_FLOOR:
		return "mid-run bankruptcy filing must not grant lift: award=%d granted=%s" % [rc_ch11.severance_award, str(rc_ch11.profile.first_run_lift_granted)]
	var post_ch11_award: int = rc_ch11.end_run("collapse")
	if post_ch11_award != Onboarding.FIRST_RUN_SEVERANCE_FLOOR or not rc_ch11.profile.first_run_lift_granted:
		return "Run-1 collapse after Ch.11 filing should still grant lift: award=%d granted=%s" % [post_ch11_award, str(rc_ch11.profile.first_run_lift_granted)]

	# 4. Run 2 (runs_completed == 1, bankruptcies_filed == 0) does not grant lift.
	var prof2 := MetaProfile.new()
	prof2.runs_completed = 1
	var rc2 := RunController.new(prof2, 42)
	rc2.attach_onboarding(_ob())
	var run2_award: int = rc2.end_run("collapse")
	if run2_award >= Onboarding.FIRST_RUN_SEVERANCE_FLOOR or prof2.first_run_lift_granted:
		return "Run 2 must not grant first-run lift: award=%d granted=%s" % [run2_award, str(prof2.first_run_lift_granted)]
	return "ok"
