class_name EncounterController
extends RefCounted
## Derelict salvage beacon, interactive piracy raid, Ceres low-CR Distress Tow,
## and Sol stabilization tribute flows extracted from M0Loop (#218, #228, #233, #250, #280).
##
## Holds transient encounter UI state and no strong reference back to M0Loop.

const OVERLAY_SALVAGE: String = "salvage"
const OVERLAY_PIRACY: String = "piracy"
const SALVAGE_CHANCE_BELT_PCT: int = 25
const SALVAGE_CHANCE_INNER_PCT: int = 10
const TOW_MIN_CR: int = 50
const TOW_MAX_CR: int = 499
const TOW_FUEL_UNITS: int = 12
const TOW_EXIT_RESERVE_CR: int = 25
const TOW_TARGET_STATION: String = "ceres"
const TOW_COOLDOWN_ROUNDS: int = 5
const TRIBUTE_STEP_CR: int = 500
const TRIBUTE_TICKS_PER_CR: int = 3

## Pending derelict salvage beacon encounter detected on arrival (UI state, never saved).
var pending_salvage: Dictionary = {}
var salvage_cursor: int = 0
var last_salvage_result: Dictionary = {}
## Interactive piracy raid encounter state (UI state, never saved).
var interactive_piracy_enabled: bool = true
var pending_piracy: Dictionary = {}
var piracy_cursor: int = 0
var last_piracy_result: Dictionary = {}
## Stabilization tribute & Ceres low-CR Distress Tow state.
var last_tribute_reason: String = ""
var last_tow_reason: String = ""
var distress_tow_last_round: int = -100


func reset_for_new_run() -> void:
	pending_salvage = {}
	salvage_cursor = 0
	last_salvage_result = {}
	pending_piracy = {}
	piracy_cursor = 0
	last_piracy_result = {}
	last_tribute_reason = ""
	last_tow_reason = ""
	distress_tow_last_round = -100


func reset_for_bankruptcy() -> void:
	pending_salvage = {}
	salvage_cursor = 0
	last_salvage_result = {}
	pending_piracy = {}
	piracy_cursor = 0
	last_piracy_result = {}
	last_tribute_reason = ""
	last_tow_reason = ""
	distress_tow_last_round = -100


## Deterministic salvage beacon spawn roll: 25% on belt routes / Ceres, 10% inner.
static func should_spawn_salvage(run_seed: int, round_num: int, dest: String, origin: String = "") -> bool:
	var norm_dest: String = dest.strip_edges().to_lower()
	var norm_orig: String = origin.strip_edges().to_lower()
	var is_belt: bool = norm_dest == "ceres" or ("%s:%s" % [norm_orig, norm_dest]) in Transit.BELT_ROUTES
	var threshold: int = SALVAGE_CHANCE_BELT_PCT if is_belt else SALVAGE_CHANCE_INNER_PCT
	var roll: int = StableHash.hash32("salvage-spawn-%d-%s-%d" % [run_seed, norm_dest, round_num]) % 100
	return roll < threshold


## True when an unclaimed salvage beacon encounter is waiting at the current station.
func has_pending_salvage() -> bool:
	return not pending_salvage.is_empty()


## Opens the derelict salvage beacon modal for `station` (defaults to pending or docked station).
func open_salvage_encounter(loop: M0Loop, station: String = "") -> bool:
	var controller: RunController = loop.controller
	if controller == null or controller.is_run_over() or controller.pending_bankruptcy:
		return false
	if loop.overlay_state != M0Loop.OVERLAY_NONE:
		return false
	var st: String = station.strip_edges().to_lower()
	if st == "":
		st = str(pending_salvage.get("station", controller.docked_at)).strip_edges().to_lower()
	if st == "":
		return false
	var rnd: int = controller.get_current_round()
	var s_key: String = "%d:%s" % [rnd, st]
	var claimed: Dictionary = loop.crisis_deck.salvage_claimed if loop.crisis_deck != null else controller._salvage_claimed_fallback
	if bool(claimed.get(s_key, false)):
		pending_salvage = {}
		return false
	pending_salvage = {"station": st, "round": rnd, "key": s_key}
	salvage_cursor = 0
	controller.sim_clock.pause()
	loop._set_overlay(OVERLAY_SALVAGE)
	return true


## D-pad: moves cursor between Salvage (0) and Ignore (1).
func move_salvage_cursor(loop: M0Loop, delta: int) -> bool:
	if loop.overlay_state != OVERLAY_SALVAGE:
		return false
	var next: int = clampi(salvage_cursor + delta, 0, 1)
	var moved: bool = next != salvage_cursor
	salvage_cursor = next
	return moved


## Resolves the pending salvage beacon encounter via RunController.resolve_salvage_encounter().
func resolve_salvage_choice(loop: M0Loop, choice: String) -> Dictionary:
	var controller: RunController = loop.controller
	if controller == null:
		return {"ok": false, "reason": "NO_CONTROLLER"}
	var st: String = str(pending_salvage.get("station", controller.docked_at)).strip_edges().to_lower()
	if st == "":
		return {"ok": false, "reason": "NO_STATION"}
	var res: Dictionary = controller.resolve_salvage_encounter(choice, st)
	last_salvage_result = res
	if bool(res.get("ok", false)):
		pending_salvage = {}
		if loop.hud != null:
			var outcome: String = str(res.get("outcome", ""))
			if outcome == "recovered":
				loop.hud.post_headline_tr("HL_SALVAGE_RECOVERED", [
					Loc.station_arg(st, false),
					Loc.group_digits(int(res.get("delta_cr", 0))),
					int(res.get("cargo_added", 0)),
					Loc.commodity_arg(str(res.get("cargo_commodity", "ORE")), false),
				], "TRANSIT", "INFO")
				if loop.hud.tactile_audio != null:
					loop.hud.tactile_audio.play_sfx(TactileAudio.MARKET_BELL)
			elif outcome == "hazard":
				loop.hud.post_headline_tr("HL_SALVAGE_HAZARD", [
					Loc.station_arg(st, false),
					Loc.group_digits(int(res.get("delta_cr", 0))),
				], "HAZARD", "WARNING")
				if loop.hud.tactile_audio != null:
					loop.hud.tactile_audio.play_sfx(TactileAudio.NAV_BUMP)
		if loop.overlay_state == OVERLAY_SALVAGE:
			loop._set_overlay(M0Loop.OVERLAY_NONE)
			loop._raise_next_pending_overlay()
	else:
		loop._bump()
	return res


## True when an interactive pirate raid demand awaits a player decision.
func has_pending_piracy() -> bool:
	return not pending_piracy.is_empty()


## Interactive resolution options (Pay / Surrender / Fight) for the pending raid.
func piracy_options(loop: M0Loop) -> Dictionary:
	var controller: RunController = loop.controller
	if controller == null or pending_piracy.is_empty():
		return {}
	var desk: Piracy = pending_piracy.get("desk") as Piracy
	var tid: String = str(pending_piracy.get("transit_id", ""))
	if desk == null or tid == "":
		return {}
	var opts: Dictionary = desk.resolution_options(tid, controller.cr)
	if opts.is_empty():
		return {}
	var choices: Dictionary = opts["choices"]
	var head: int = controller.world.lethal_headroom(controller) if controller.world != null else maxi(0, controller.cr)
	var ransom_only: bool = bool(pending_piracy.get("ransom_only", false))
	var ransom: int = int(opts.get("ransom", 0))
	var pay_ok: bool = controller.cr >= ransom and (ransom_only or ransom <= head)
	choices["pay"]["enabled"] = pay_ok
	if not pay_ok:
		choices["pay"]["reason"] = "insufficient_credits" if controller.cr < ransom else "would_bankrupt"
	if ransom_only:
		choices["surrender"]["enabled"] = false
		choices["surrender"]["reason"] = "ransom_only"
		choices["fight"]["enabled"] = false
		choices["fight"]["reason"] = "ransom_only"
	return opts


## Opens the interactive OVERLAY_PIRACY modal (or queues it behind a higher overlay).
func open_piracy_encounter(loop: M0Loop, pending: Dictionary = {}) -> bool:
	if not pending.is_empty():
		pending_piracy = pending
	var controller: RunController = loop.controller
	if controller == null or pending_piracy.is_empty() or controller.is_run_over() or controller.pending_bankruptcy:
		return false
	if loop.overlay_state != M0Loop.OVERLAY_NONE:
		return false
	var opts: Dictionary = piracy_options(loop)
	if opts.is_empty():
		pending_piracy = {}
		return false
	var pay_ok: bool = bool((opts["choices"]["pay"] as Dictionary).get("enabled", false))
	piracy_cursor = 0 if pay_ok else 1
	controller.sim_clock.pause()
	loop._set_overlay(OVERLAY_PIRACY)
	return true


## D-pad: moves cursor across Pay (0), Surrender (1), Fight (2).
func move_piracy_cursor(loop: M0Loop, delta: int) -> bool:
	if loop.overlay_state != OVERLAY_PIRACY:
		return false
	var next: int = clampi(piracy_cursor + delta, 0, 2)
	var moved: bool = next != piracy_cursor
	piracy_cursor = next
	return moved


## Resolves the pending interactive raid demand with "pay", "surrender", or "fight".
func resolve_piracy_choice(loop: M0Loop, choice: String) -> Dictionary:
	var controller: RunController = loop.controller
	if controller == null or pending_piracy.is_empty():
		return {"ok": false, "reason": "NO_PENDING_RAID"}
	var norm: String = choice.strip_edges().to_lower()
	if not (norm in Piracy.CHOICES):
		return {"ok": false, "reason": "INVALID_CHOICE"}
	var opts: Dictionary = piracy_options(loop)
	if opts.is_empty():
		pending_piracy = {}
		return {"ok": false, "reason": "NO_PENDING_RAID"}
	var opt_cfg: Dictionary = (opts["choices"] as Dictionary).get(norm, {})
	if not bool(opt_cfg.get("enabled", false)):
		loop._bump()
		return {"ok": false, "reason": str(opt_cfg.get("reason", "DISABLED"))}
	var events: Array = []
	var res: Dictionary = Corridors.settle_pending_raid(controller.world, controller, pending_piracy, norm, events)
	last_piracy_result = res
	if not bool(res.get("ok", false)):
		loop._bump()
		return res
	pending_piracy = {}
	var status: String = str(res.get("status", ""))
	if status == "escaped":
		if loop.hud != null:
			loop.hud.post_headline_tr("HL_PIRACY_FIGHT_ESCAPED", [], "CRISIS", "INFO")
			for ev in events:
				if str(ev.get("kind", "")) == "rival_raid" and int(ev.get("traced", 0)) > 0 and int(ev.get("rounds", 0)) > 0:
					loop.hud.post_headline_tr("HL_RIVAL_BOUNTY_TRACED", [Loc.maker_arg(str(ev["fleet"])), Loc.rounds_arg(int(ev["rounds"]))], "CRISIS", "WARNING")
			if loop.hud.tactile_audio != null:
				loop.hud.tactile_audio.play_sfx(TactileAudio.ORDER_BUY)
	elif status == "lost":
		if loop.hud != null:
			var com_arg: Dictionary = Loc.commodity_arg(str((res.get("event", {}) as Dictionary).get("commodity", "")))
			loop.hud.post_headline_tr("HL_PIRACY_FIGHT_LOST", [int(res.get("qty_taken", 0)), com_arg, int(res.get("delay", 0))], "CRISIS", "CRITICAL")
			for ev in events:
				if str(ev.get("kind", "")) == "rival_raid" and int(ev.get("traced", 0)) > 0 and int(ev.get("rounds", 0)) > 0:
					loop.hud.post_headline_tr("HL_RIVAL_BOUNTY_TRACED", [Loc.maker_arg(str(ev["fleet"])), Loc.rounds_arg(int(ev["rounds"]))], "CRISIS", "WARNING")
			if loop.hud.tactile_audio != null:
				loop.hud.tactile_audio.play_sfx(TactileAudio.NAV_BUMP)
	else:
		for ev in events:
			loop._post_baron_event(ev)
		if loop.hud != null and loop.hud.tactile_audio != null:
			loop.hud.tactile_audio.play_sfx(TactileAudio.ORDER_BUY if status == "paid" else TactileAudio.NAV_BUMP)
	if loop.overlay_state == OVERLAY_PIRACY:
		loop._set_overlay(M0Loop.OVERLAY_NONE)
		loop._raise_next_pending_overlay()
	return res


## Read-only eligibility check for the Ceres low-CR Distress Tow safety net (50-499 CR, 0 debt).
func distress_tow_state(loop: M0Loop) -> Dictionary:
	var controller: RunController = loop.controller
	var out: Dictionary = {
		"eligible": false,
		"reason": "",
		"cr": controller.cr if controller != null else 0,
		"debt": controller.doomsday.get_total_debt() if (controller != null and controller.doomsday != null) else 0,
		"stranded": false,
		"docked_at": controller.docked_at if controller != null else "",
		"target": TOW_TARGET_STATION,
		"fee_cr": mini(TOW_MIN_CR, maxi(0, controller.cr - TOW_EXIT_RESERVE_CR)) if controller != null else TOW_MIN_CR,
		"fuel_units": 0,
		"cooldown_round": distress_tow_last_round + TOW_COOLDOWN_ROUNDS,
	}
	if controller == null or controller.doomsday == null or controller.is_run_over() or controller.pending_bankruptcy:
		out["reason"] = "RUN_OVER"
		return out
	if controller.is_in_transit() or controller.docked_at == "":
		out["reason"] = "IN_TRANSIT"
		return out
	if controller.cr < TOW_MIN_CR or controller.cr > TOW_MAX_CR:
		out["reason"] = "CR_OUT_OF_RANGE"
		return out
	if controller.doomsday.get_total_debt() != 0:
		out["reason"] = "HAS_DEBT"
		return out
	var rnd: int = controller.get_current_round()
	if rnd < distress_tow_last_round + TOW_COOLDOWN_ROUNDS:
		out["reason"] = "COOLDOWN"
		return out
	var can_leave_any: bool = false
	for st in Transit.STATIONS:
		if st == controller.docked_at:
			continue
		if bool(controller.can_depart(st, loop.market).get("ok", false)):
			can_leave_any = true
			break
	out["stranded"] = not can_leave_any
	if can_leave_any:
		out["reason"] = "NOT_STRANDED"
		return out
	var free_cap: int = controller.get_remaining_cargo_capacity()
	out["fuel_units"] = mini(TOW_FUEL_UNITS, free_cap)
	if int(out["fuel_units"]) <= 0 and controller.docked_at == TOW_TARGET_STATION:
		out["reason"] = "NO_HOLD_SPACE"
		return out
	out["eligible"] = true
	return out


## Executes the Ceres low-CR Distress Tow / fuel rescue safety net when stranded.
func request_distress_tow(loop: M0Loop) -> bool:
	var controller: RunController = loop.controller
	var st: Dictionary = distress_tow_state(loop)
	if not bool(st.get("eligible", false)):
		last_tow_reason = str(st.get("reason", "INVALID"))
		if loop.hud != null:
			loop.hud.post_headline_tr("HL_DISTRESS_TOW_REFUSED", [M0Loop.fleet_reason_arg(last_tow_reason)], "TRANSIT", "WARNING")
		loop._bump()
		return false
	var fee: int = int(st.get("fee_cr", mini(TOW_MIN_CR, maxi(0, controller.cr - TOW_EXIT_RESERVE_CR))))
	var fuel_add: int = int(st.get("fuel_units", 0))
	controller.cr -= fee
	if fuel_add > 0:
		controller.cargo["FUEL"] = int(controller.cargo.get("FUEL", 0)) + fuel_add
	distress_tow_last_round = controller.get_current_round()
	last_tow_reason = ""
	if controller.docked_at != TOW_TARGET_STATION:
		loop.dock_at(TOW_TARGET_STATION)
	if loop.hud != null:
		loop.hud.post_headline_tr("HL_DISTRESS_TOW", [Loc.station_arg(TOW_TARGET_STATION), fee, fuel_add], "TRANSIT", "INFO")
		if loop.hud.tactile_audio != null:
			loop.hud.tactile_audio.play_sfx(TactileAudio.TRANSIT_BURN)
	loop.action_handled.emit(M0Loop.ACT_DISTRESS_TOW)
	return true


## Read-only quote for paying a Sol stabilization tribute via DoomsdayClock.apply_tribute().
func tribute_state(loop: M0Loop, amount_cr: int = TRIBUTE_STEP_CR) -> Dictionary:
	var controller: RunController = loop.controller
	if controller == null or controller.doomsday == null or controller.is_run_over() or controller.pending_bankruptcy:
		return {"ok": false, "reason": "RUN_OVER", "amount_cr": 0, "ticks_gain": 0, "headroom_ticks": 0, "step_cr": TRIBUTE_STEP_CR}
	if controller.is_in_transit() or controller.docked_at == "":
		return {"ok": false, "reason": "IN_TRANSIT", "amount_cr": 0, "ticks_gain": 0, "headroom_ticks": 0, "step_cr": TRIBUTE_STEP_CR}
	var want: int = mini(maxi(0, amount_cr), maxi(0, controller.cr))
	if want <= 0:
		return {"ok": false, "reason": "NO_CR", "amount_cr": 0, "ticks_gain": 0, "headroom_ticks": maxi(0, controller.doomsday.total_ticks - controller.doomsday.ticks_remaining), "step_cr": TRIBUTE_STEP_CR}
	var q: Dictionary = controller.doomsday.tribute_quote(want, TRIBUTE_TICKS_PER_CR)
	q["step_cr"] = TRIBUTE_STEP_CR
	if not bool(q.get("ok", false)):
		return q
	var spend: int = int(q["amount_cr"])
	var snap: Dictionary = controller.snapshot()
	snap["cr"] = controller.cr - spend
	if bool(Chapter11.assess(snap, controller.haircut_bps())["insolvent"]):
		q["ok"] = false
		q["reason"] = "WOULD_BANKRUPT"
		q["amount_cr"] = 0
		q["ticks_gain"] = 0
	return q


## Pays a stabilization tribute to extend the Doomsday countdown via DoomsdayClock.apply_tribute().
func pay_tribute(loop: M0Loop, amount_cr: int = TRIBUTE_STEP_CR) -> Dictionary:
	var controller: RunController = loop.controller
	var st: Dictionary = tribute_state(loop, amount_cr)
	if not bool(st.get("ok", false)):
		last_tribute_reason = str(st.get("reason", "INVALID"))
		if loop.hud != null:
			loop.hud.post_headline_tr("HL_TRIBUTE_REFUSED", [M0Loop.fleet_reason_arg(last_tribute_reason)], "CRISIS", "WARNING")
		loop._bump()
		return {"ok": false, "reason": last_tribute_reason}
	var spend: int = int(st["amount_cr"])
	var ticks_added: int = controller.doomsday.apply_tribute(spend, TRIBUTE_TICKS_PER_CR)
	if ticks_added <= 0:
		last_tribute_reason = "AT_FULL_CLOCK"
		loop._bump()
		return {"ok": false, "reason": last_tribute_reason}
	controller.cr -= spend
	last_tribute_reason = ""
	if loop.hud != null:
		loop.hud.post_headline_tr("HL_TRIBUTE_PAID", [Loc.group_digits(spend), Loc.group_digits(ticks_added)], "CRISIS", "INFO")
		if loop.hud.tactile_audio != null:
			loop.hud.tactile_audio.play_sfx(TactileAudio.MARKET_BELL)
	loop.action_handled.emit(M0Loop.ACT_TRIBUTE)
	return {"ok": true, "cr_paid": spend, "ticks_added": ticks_added, "stage": int(controller.doomsday.stage)}
