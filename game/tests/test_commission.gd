extends RefCounted
## Commission cycle core (#149, PR 1a): the five commissioners, retain rules,
## capture and dissolution, and the Skeleton payout on a Rescue win.

func _p(skeletons: int = 0, consultants: Array[String] = []) -> MetaProfile:
	var p := MetaProfile.new()
	p.skeletons = skeletons
	p.consultants = consultants.duplicate()
	return p

func test_ids_in_file_order() -> String:
	var want: Array[String] = ["enforcement", "customs", "treasury", "press", "chair"]
	if Commission.ids() != want:
		return "ids %s" % str(Commission.ids())
	if Commission.skeletons_per_rescue() != 1 or Commission.cost("press") != 1:
		return "payout or cost wrong"
	if Commission.cost("nobody") != 0:
		return "unknown cost should be 0"
	return "ok"

func test_can_retain_reasons_in_order() -> String:
	var r: Dictionary = Commission.can_retain(_p(5), "nobody")
	if r != {"ok": false, "reason": "UNKNOWN_COMMISSIONER"}:
		return "unknown: %s" % str(r)
	r = Commission.can_retain(_p(5, ["press"] as Array[String]), "press")
	if r != {"ok": false, "reason": "ALREADY_RETAINED"}:
		return "already: %s" % str(r)
	r = Commission.can_retain(_p(5), "chair")
	if r != {"ok": false, "reason": "CHAIR_LAST"}:
		return "chair: %s" % str(r)
	r = Commission.can_retain(_p(0), "press")
	if r != {"ok": false, "reason": "INSUFFICIENT_SKELETONS"}:
		return "insufficient: %s" % str(r)
	r = Commission.can_retain(_p(1), "press")
	if r != {"ok": true, "reason": ""}:
		return "ok case: %s" % str(r)
	# Unknown id beats already-retained-ness checks and everything else.
	r = Commission.can_retain(_p(0), "nobody")
	if r["reason"] != "UNKNOWN_COMMISSIONER":
		return "unknown should be checked first"
	return "ok"

func test_retain_deducts_and_appends() -> String:
	var p := _p(2)
	var r: Dictionary = Commission.retain(p, "customs")
	if not r["ok"] or p.skeletons != 1 or p.consultants != ["customs"]:
		return "success: %s skel %d %s" % [str(r), p.skeletons, str(p.consultants)]
	var before_s: int = p.skeletons
	var before_c: Array[String] = p.consultants.duplicate()
	r = Commission.retain(p, "customs")
	if r["ok"] or r["reason"] != "ALREADY_RETAINED" or p.skeletons != before_s or p.consultants != before_c:
		return "failure must change nothing: %s" % str(r)
	r = Commission.retain(_p(0), "press")
	if r["ok"] or r["reason"] != "INSUFFICIENT_SKELETONS":
		return "insufficient: %s" % str(r)
	return "ok"

func test_chair_only_after_the_other_four() -> String:
	var p := _p(10)
	for id in ["enforcement", "customs", "treasury"]:
		Commission.retain(p, id)
	if Commission.retain(p, "chair")["reason"] != "CHAIR_LAST" or p.consultants.has("chair"):
		return "chair before four others must fail"
	Commission.retain(p, "press")
	if not Commission.retain(p, "chair")["ok"] or not p.consultants.has("chair"):
		return "chair should retain after the other four"
	return "ok"

func test_capture_pct() -> String:
	if Commission.capture_pct(_p()) != 0:
		return "empty capture should be 0"
	if Commission.capture_pct(_p(0, ["press"] as Array[String])) != 20:
		return "one of five should be 20"
	var all: Array[String] = ["enforcement", "customs", "treasury", "press", "chair", "nobody"]
	if Commission.capture_pct(_p(0, all)) != 100:
		return "all five should be 100 (unknown ids ignored)"
	return "ok"

func test_dissolution_fails_at_five_only() -> String:
	var four: Array[String] = ["enforcement", "customs", "treasury", "press"]
	var five: Array[String] = ["enforcement", "customs", "treasury", "press", "chair"]
	if Commission.dissolution_fails(_p(0, four)):
		return "four should not fail dissolution"
	if not Commission.dissolution_fails(_p(0, five)):
		return "five should fail dissolution"
	return "ok"

func test_customs_waives_all_non_smuggle_belt_tolls() -> String:
	var without := _p()
	if Commission.customs_waives_all_belt_tolls(without) or Commission.customs_waives_belt_toll(without):
		return "customs must not waive belt tolls when not retained"
	var retained := _p(0, ["customs"] as Array[String])
	if not Commission.customs_waives_all_belt_tolls(retained):
		return "customs must waive all belt tolls for the full run/corp when retained"
	if not Commission.customs_waives_belt_toll(retained, ""):
		return "customs must waive non-smuggle belt tolls"
	if Commission.customs_waives_belt_toll(retained, "dark_run"):
		return "customs must never waive smuggle lanes"
	return "ok"

func test_hearing_modal_retains_consultant_and_shows_true_ending_at_full_capture() -> String:
	var p := MetaProfile.new()
	p.skeletons = 2
	p.consultants = ["enforcement", "customs", "treasury"] as Array[String]
	var rc := RunController.new(p, 21, null, {}, 30)
	var scene = load("res://scenes/main.tscn").instantiate()
	scene.initialize_systems(rc)
	scene._resolve_child_nodes()
	scene._build_readouts()
	var lp: M0Loop = scene.loop
	lp.open_hearing()
	if lp.collapse_phase != M0Loop.PHASE_HEARING or lp.hearing_cursor != 3:
		scene.free()
		return "expected cursor on press (idx 3), got phase=%s cursor=%d" % [lp.collapse_phase, lp.hearing_cursor]
	var m1: Dictionary = scene._resolution_model()
	if not str(m1.get("eyebrow", "")).contains("CAPTURE: 60%"):
		scene.free()
		return "hearing eyebrow: %s" % str(m1.get("eyebrow", ""))
	if not lp.dispatch_action(M0Loop.ACT_SUBMIT) or not p.consultants.has("press"):
		scene.free()
		return "failed to retain press via hearing modal"
	lp.dispatch_action(M0Loop.ACT_DOWN)
	if not lp.dispatch_action(M0Loop.ACT_SUBMIT) or not Commission.dissolution_fails(p):
		scene.free()
		return "failed to retain chair last for 100% capture"
	var m2: Dictionary = scene._resolution_model()
	scene.free()
	if not str(m2.get("title", "")).contains("$SOL"):
		return "expected $SOL true ending title at 100%% capture, got: %s" % str(m2.get("title", ""))
	return "ok"

func test_rescue_win_flow_summary_hearing_perks_restart() -> String:
	var p := MetaProfile.new()
	p.skeletons = 1
	p.severance_points = 100
	var rc := RunController.new(p, 33, null, {}, 30)
	rc.world = Barons.for_new_run()
	for id in rc.world.ids():
		Takeover.take(rc.world, id, Takeover.PLAYER, rc)
	rc.cr = 1000000
	rc.doomsday.clear_debt()
	rc.open_rescue()
	var scene = load("res://scenes/main.tscn").instantiate()
	scene.initialize_systems(rc)
	scene._resolve_child_nodes()
	scene._build_readouts()
	var lp: M0Loop = scene.loop
	var bumped: Array[String] = []
	lp.hud.tactile_audio.sound_played.connect(func(sid: String, _b: String, _v: float, _p: float):
		if sid == TactileAudio.NAV_BUMP:
			bumped.append(sid)
	)
	for n in 4:
		var ph: Dictionary = rc.rescue.current()
		lp.dock_at(str(ph["site"]))
		rc.cargo = {}
		for com in ph["needs"]:
			rc.cargo[com] = int(ph["needs"][com])
		if not lp.dispatch_action(M0Loop.ACT_PROJECT):
			scene.free()
			return "phase %d delivery refused: %s" % [n + 1, lp.last_project_reason]
	if lp.overlay_state != M0Loop.OVERLAY_RESCUED:
		scene.free()
		return "expected OVERLAY_RESCUED after finish_rescue, got %s" % lp.overlay_state
	if not lp.dispatch_action(M0Loop.ACT_SUBMIT) or lp.collapse_phase != M0Loop.PHASE_SUMMARY:
		scene.free()
		return "A on OVERLAY_RESCUED must enter PHASE_SUMMARY"
	if not lp.dispatch_action(M0Loop.ACT_SUBMIT) or lp.collapse_phase != M0Loop.PHASE_HEARING:
		scene.free()
		return "A on PHASE_SUMMARY after Sol-Rescue must enter PHASE_HEARING, got %s" % lp.collapse_phase
	var m_retain: Dictionary = CommissionModal.hearing_model(lp, rc)
	var a_retain: String = str((m_retain["actions"][1] as Array)[1])
	if a_retain != Loc.t("COMM_ACT_RETAIN"):
		scene.free()
		return "expected Hearing (A) = Retain on retainable commissioner, got %s" % a_retain
	# Locked commissioner (chair at index 4): (A) shows Locked and emits NAV_BUMP.
	lp.hearing_cursor = 4
	var m_locked: Dictionary = CommissionModal.hearing_model(lp, rc)
	var a_locked: String = str((m_locked["actions"][1] as Array)[1])
	if a_locked != Loc.t("HUD_ACT_LOCKED"):
		scene.free()
		return "expected Hearing (A) = Locked on chair, got %s" % a_locked
	if lp.dispatch_action(M0Loop.ACT_SUBMIT) or bumped.is_empty():
		scene.free()
		return "A on locked commissioner must fail and emit NAV_BUMP"
	# B from Hearing returns to Summary; A goes back to Hearing.
	if not lp.dispatch_action(M0Loop.ACT_CANCEL) or lp.collapse_phase != M0Loop.PHASE_SUMMARY:
		scene.free()
		return "B on Hearing after Sol-Rescue must return to PHASE_SUMMARY"
	if not lp.dispatch_action(M0Loop.ACT_SUBMIT) or lp.collapse_phase != M0Loop.PHASE_HEARING:
		scene.free()
		return "A on Summary must re-enter PHASE_HEARING"
	# Proceed row shows Golden Parachutes and advances to PHASE_PERKS.
	var c_rows: Array = lp.commission_rows()
	lp.hearing_cursor = c_rows.size()
	var m_proc: Dictionary = CommissionModal.hearing_model(lp, rc)
	var a_proc: String = str((m_proc["actions"][1] as Array)[1])
	if a_proc != Loc.t("HUD_ACT_PARACHUTES"):
		scene.free()
		return "expected Hearing (A) = Golden Parachutes on proceed row, got %s" % a_proc
	if not lp.dispatch_action(M0Loop.ACT_SUBMIT) or lp.collapse_phase != M0Loop.PHASE_PERKS:
		scene.free()
		return "A on Hearing proceed row after Sol-Rescue must enter PHASE_PERKS, got %s" % lp.collapse_phase
	# B from Perks returns to Hearing; A on proceed returns to Perks.
	if not lp.dispatch_action(M0Loop.ACT_CANCEL) or lp.collapse_phase != M0Loop.PHASE_HEARING:
		scene.free()
		return "B on Perks after Sol-Rescue must return to PHASE_HEARING"
	lp.hearing_cursor = c_rows.size()
	lp.dispatch_action(M0Loop.ACT_SUBMIT)
	# START NEW RUN on Perks starts the next run cleanly.
	var old_seed: int = rc.run_seed
	lp.perk_cursor = lp.perk_rows().size()
	if not lp.dispatch_action(M0Loop.ACT_SUBMIT) or lp.overlay_state != M0Loop.OVERLAY_NONE or lp.collapse_phase != M0Loop.PHASE_NONE:
		scene.free()
		return "A on Perks START NEW RUN must start next run"
	var new_seed: int = scene.controller.run_seed
	scene.free()
	return "ok" if new_seed != old_seed else "start_next_run did not create a new run seed"


func test_sovereign_decree_locks_privatize_when_would_bankrupt() -> String:
	var p := MetaProfile.new()
	var rc := RunController.new(p, 77, DoomsdayClock.new(360000, 0, 0, 0), {}, 10)
	rc.attach_sovereign()
	rc.world = Barons.for_new_run()
	for id in rc.world.ids():
		Takeover.take(rc.world, id, Takeover.PLAYER, rc)
	rc.cr = 75000
	rc.doomsday.clear_debt()
	rc.doomsday.add_principal(1000)
	rc.open_rescue()
	var lp := M0Loop.new(OrbitalHUD.new(rc))
	lp.show_sovereign_decree()
	lp.sovereign_cursor = 2  # Privatize row
	var m: Dictionary = CommissionModal.sovereign_decree_model(lp, rc)
	var rows: Array = m.get("rows", []) as Array
	var priv_row: Dictionary = {}
	var perk_seen: int = 0
	for r in rows:
		if str((r as Dictionary).get("kind", "")) == "perk":
			if perk_seen == 2:
				priv_row = r
				break
			perk_seen += 1
	if not bool(priv_row.get("dim", false)):
		return "Privatize row must be dimmed when post-spend Chapter11.assess is insolvent: %s" % str(priv_row)
	var txt: String = str(m)
	if not txt.contains(Loc.t("SUM_CAUSE_BANKRUPTCY")) or not txt.contains(Loc.t("HUD_ACT_LOCKED")):
		return "Privatize row missing locked bankruptcy hint: %s" % txt
	var heard: Array[String] = []
	lp.hud.tactile_audio.sound_played.connect(func(sid: String, _b: String, _v: float, _p: float): heard.append(sid))
	if lp.execute_sovereign_option(2) or not heard.has(TactileAudio.NAV_BUMP):
		return "execute_sovereign_option(2) must refuse and bump when Privatize would bankrupt"
	return "ok"


func test_sovereign_buyout_win_enters_hearing_and_fires_steam_hooks() -> String:
	var fake := SteamFake.new()
	var svc := SteamService.new()
	svc.initialize(fake)
	var hooks := SteamHooks.new(svc)
	var p := MetaProfile.new()
	p.severance_points = 100
	var rc := RunController.new(p, 88, DoomsdayClock.new(360000, 0, 0, 0), {}, 10)
	rc.attach_sovereign()
	rc.world = Barons.for_new_run()
	for id in rc.world.ids():
		Takeover.take(rc.world, id, Takeover.PLAYER, rc)
	rc.cr = 150000
	rc.doomsday.clear_debt()
	hooks.bind(rc)
	var scene = load("res://scenes/main.tscn").instantiate()
	scene.initialize_systems(rc)
	scene._resolve_child_nodes()
	scene._build_readouts()
	var lp: M0Loop = scene.loop
	rc.open_rescue()
	if not rc.resolve_sovereign_privatize() or not rc.is_sovereign_buyout():
		scene.free()
		return "expected sovereign_buyout victory"
	if not fake.achievements.has(SteamHooks.ACH_SOL_RESCUED) or int(fake.stat_values.get("rescues_completed", 0)) < 1:
		scene.free()
		return "SteamHooks did not fire ACH_SOL_RESCUED / rescues_completed on sovereign_buyout: ach=%s stats=%s" % [str(fake.achievements), str(fake.stat_values)]
	if lp.overlay_state != M0Loop.OVERLAY_COLLAPSED or lp.collapse_phase != M0Loop.PHASE_SUMMARY:
		scene.free()
		return "expected OVERLAY_COLLAPSED / PHASE_SUMMARY after sovereign_buyout"
	if not lp.dispatch_action(M0Loop.ACT_SUBMIT) or lp.collapse_phase != M0Loop.PHASE_HEARING:
		scene.free()
		return "A on PHASE_SUMMARY after sovereign_buyout must enter PHASE_HEARING, got %s" % lp.collapse_phase
	var m_proc: Dictionary = CommissionModal.hearing_model(lp, rc)
	lp.hearing_cursor = lp.commission_rows().size()
	m_proc = CommissionModal.hearing_model(lp, rc)
	var a_proc: String = str((m_proc["actions"][1] as Array)[1])
	if a_proc != Loc.t("HUD_ACT_PARACHUTES"):
		scene.free()
		return "expected Hearing proceed label = Golden Parachutes for sovereign_buyout, got %s" % a_proc
	# Spend earned Skeleton on first commissioner, then proceed to Perks and back to Hearing.
	lp.hearing_cursor = 0
	if not lp.dispatch_action(M0Loop.ACT_SUBMIT) or not p.consultants.has("enforcement"):
		scene.free()
		return "failed to spend sovereign_buyout Skeleton at Commission hearing"
	lp.hearing_cursor = lp.commission_rows().size()
	if not lp.dispatch_action(M0Loop.ACT_SUBMIT) or lp.collapse_phase != M0Loop.PHASE_PERKS:
		scene.free()
		return "expected Hearing proceed -> PHASE_PERKS on sovereign_buyout"
	if not lp.dispatch_action(M0Loop.ACT_CANCEL) or lp.collapse_phase != M0Loop.PHASE_HEARING:
		scene.free()
		return "expected B on Perks -> PHASE_HEARING on sovereign_buyout"
	scene.free()
	hooks.unbind()
	return "ok"


func test_chair_ascension_mandates_unlock_specs_and_severance_mutator() -> String:
	var locked := _p(0, ["enforcement", "customs", "treasury", "press"] as Array[String])
	if Commission.mandates_unlocked(locked) or not Commission.available_mandates(locked).is_empty():
		return "mandates must stay locked before Chair or rescue win"

	var chaired := _p(0, ["enforcement", "customs", "treasury", "press", "chair"] as Array[String])
	if not Commission.mandates_unlocked(chaired):
		return "Chair must unlock Ascension Mandates"
	var list: Array[Dictionary] = Commission.available_mandates(chaired)
	if list.size() != 3:
		return "expected 3 Ascension Mandates, got %d" % list.size()
	for id in Commission.mandate_ids():
		var mods: Dictionary = Commission.mandate_modifiers(id)
		var sev = mods.get("severance_bps", {})
		if not (sev is Dictionary) or int(sev.get("mul_bps", 0)) != Commission.MANDATE_SEVERANCE_BPS:
			return "mandate %s missing +25%% severance_bps mutator: %s" % [id, str(mods)]
	if not Commission.mandate_spec("unknown").is_empty():
		return "unknown mandate spec should be empty"

	var rescued_only := _p()
	rescued_only.rescues_completed = 1
	if not Commission.mandates_unlocked(rescued_only):
		return "post-win rescue should also unlock Ascension Mandates"
	return "ok"
