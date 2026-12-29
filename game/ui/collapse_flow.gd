class_name CollapseFlow
extends RefCounted
## Collapse, hearing, Golden Parachutes perk selection, and next-run reset flow
## extracted from `res://ui/m0_loop.gd` (#261).
## Pure static helpers with zero reference to `M0Loop` so no RefCounted cycles can form.

const PHASE_NONE: String = ""
const PHASE_SUMMARY: String = "summary"
const PHASE_HEARING: String = "hearing"
const PHASE_PERKS: String = "perks"

const ACT_UP: String = "m0_up"
const ACT_DOWN: String = "m0_down"
const ACT_SUBMIT: String = "m0_submit"
const ACT_CANCEL: String = "m0_cancel"


## Run-end numbers for the summary screen, from what RunController already tracks.
static func run_summary(controller: RunController, cached_broken_ids: Array = []) -> Dictionary:
	if controller == null:
		return {}
	# The severance breakdown, re-derived from the same terms Parachutes.award_severance
	# summed: peak share, rounds, and per-baron points are exact, the rest is filings.
	var award: int = controller.severance_award
	var broken: int = controller.barons_broken_award
	var rounds: int = controller.rounds_survived_award
	var peak_pts: int = maxi(0, controller.peak_net_worth) * Parachutes.SEVERANCE_NET_WORTH_BPS / Parachutes.BPS
	var baron_pts: int = broken * Parachutes.SEVERANCE_PER_BARON
	var round_pts: int = rounds * Parachutes.SEVERANCE_PER_ROUND
	var rescue_pts: int = controller.rescue_severance_award
	var consolation_pts: int = controller.consolation_severance_award
	var sovereign_pts: int = controller.sovereign_severance_award
	var filing_pts: int = maxi(0, award - peak_pts - baron_pts - round_pts - rescue_pts - consolation_pts - sovereign_pts)
	var filings_count: int = (filing_pts / Parachutes.SEVERANCE_PER_FILING) if Parachutes.SEVERANCE_PER_FILING > 0 else 0
	return {
		"reason": controller.end_reason,
		"net_worth": controller.net_worth(),
		"peak_net_worth": controller.peak_net_worth,
		"rounds_survived": controller.get_current_round(),
		"corp_number": controller.corp_number,
		"severance_awarded": controller.severance_award,
		"severance_balance": controller.profile.severance_points,
		"barons_broken": controller.barons_broken_award,
		"barons_severance": baron_pts,
		"severance_rounds": rounds,
		"severance_rounds_pts": round_pts,
		"severance_filings": filings_count,
		"severance_filings_pts": filing_pts,
		"severance_peak_pts": peak_pts,
		"severance_rescue_pts": rescue_pts,
		"severance_consolation_pts": consolation_pts,
		"severance_sovereign_pts": sovereign_pts,
		"rescue_phases_done": controller.rescue.phases_done() if controller.rescue != null else 0,
		"rescue_phases_total": controller.rescue.phase_count() if controller.rescue != null else 0,
		"rescue": DeskNotesView.rescue_stats(controller),
		"broken_ids": broken_baron_ids(controller, cached_broken_ids, broken),
		"runs_completed": controller.profile.runs_completed,
	}


## The barons held when the corp ended (captured by _on_collapsed), else those held now
## when that count matches the award; [] when the names are unknown (the summary then
## shows one aggregate row).
static func broken_baron_ids(controller: RunController, cached_ids: Array, count: int) -> Array:
	if count <= 0:
		return []
	if cached_ids.size() == count:
		return cached_ids.duplicate()
	if controller != null and controller.world != null:
		var held: Array = controller.world.held_by(Takeover.PLAYER)
		if held.size() == count:
			return held
	return []


static func ensure_parachutes(parachutes: Parachutes) -> Parachutes:
	return parachutes if parachutes != null else Parachutes.load()


## Golden Parachutes rows (enabled perks by tier then id) with live buy state
## from Parachutes.can_buy (requires, requires_any, cost).
static func perk_rows(controller: RunController, parachutes: Parachutes = null) -> Array:
	var rows: Array = []
	if controller == null:
		return rows
	var p_set: Parachutes = ensure_parachutes(parachutes)
	for id in p_set.perks:
		var perk: Dictionary = p_set.perks[id]
		if not bool(perk["enabled"]):
			continue
		var check: Dictionary = p_set.can_buy(controller.profile, str(id))
		rows.append({
			"id": str(id),
			"name": str(perk["name"]),
			"description": str(perk.get("description", "")),
			"branch": str(perk["branch"]),
			"tier": int(perk["tier"]),
			"cost": int(perk["cost"]),
			"requires": (perk.get("requires", []) as Array).duplicate(),
			"requires_any": (perk.get("requires_any", []) as Array).duplicate(),
			"owned": controller.profile.has_unlock(str(id)),
			"can_buy": bool(check["ok"]),
			"reasons": (check.get("reasons", []) as Array).duplicate(),
		})
	rows.sort_custom(func(a, b): return [a["tier"], a["id"]] < [b["tier"], b["id"]])
	return rows


## Commission hearing rows (#149): the 5 commissioners in file order with live retain eligibility.
static func commission_rows(controller: RunController) -> Array:
	var out: Array = []
	if controller == null or controller.profile == null:
		return out
	var p: MetaProfile = controller.profile
	for id in Commission.ids():
		var check: Dictionary = Commission.can_retain(p, id)
		out.append({
			"id": id,
			"cost": Commission.cost(id),
			"retained": p.consultants.has(id),
			"can_retain": bool(check["ok"]),
			"reason": str(check["reason"]),
		})
	return out


## Initial cursor index for the Ministry hearing screen (first retainable, else CONTINUE).
static func open_hearing(controller: RunController) -> Dictionary:
	var rows: Array = commission_rows(controller)
	var cursor: int = rows.size()
	for i in rows.size():
		if bool(rows[i]["can_retain"]):
			cursor = i
			break
	return {"phase": PHASE_HEARING, "hearing_cursor": cursor}


## Initial cursor index for the Golden Parachutes perk screen (first buyable, else START NEW RUN).
static func open_perk_select(controller: RunController, parachutes: Parachutes = null) -> Dictionary:
	var rows: Array = perk_rows(controller, parachutes)
	var cursor: int = rows.size()
	for i in rows.size():
		if bool(rows[i]["can_buy"]):
			cursor = i
			break
	return {"phase": PHASE_PERKS, "perk_cursor": cursor}


## Collapse overlay input step. Returns a result dict describing updated phase/cursors
## and side effects the caller performs (`open_overlay_collapsed`, `start_next_run`, `bump`).
static func handle_collapsed_action(controller: RunController, parachutes: Parachutes, state: Dictionary, action: String) -> Dictionary:
	var phase: String = str(state.get("phase", PHASE_NONE))
	var p_cursor: int = int(state.get("perk_cursor", 0))
	var h_cursor: int = int(state.get("hearing_cursor", 0))
	var h_done: bool = bool(state.get("hearing_done", false))
	var p_set: Parachutes = parachutes
	var out: Dictionary = {
		"handled": false,
		"phase": phase,
		"perk_cursor": p_cursor,
		"hearing_cursor": h_cursor,
		"hearing_done": h_done,
		"open_overlay_collapsed": false,
		"start_next_run": false,
		"bump": false,
		"parachutes": p_set,
	}
	if controller == null:
		return out
	var is_win: bool = controller.is_rescued() or controller.is_sovereign_buyout()
	if phase == PHASE_NONE:
		phase = PHASE_SUMMARY
		out["phase"] = phase
	if phase == PHASE_SUMMARY:
		if action != ACT_SUBMIT:
			return out
		if is_win:
			var h_open: Dictionary = open_hearing(controller)
			out["phase"] = str(h_open["phase"])
			out["hearing_cursor"] = int(h_open["hearing_cursor"])
			out["open_overlay_collapsed"] = true
		else:
			p_set = ensure_parachutes(p_set)
			var p_open: Dictionary = open_perk_select(controller, p_set)
			out["phase"] = str(p_open["phase"])
			out["perk_cursor"] = int(p_open["perk_cursor"])
			out["parachutes"] = p_set
		out["handled"] = true
		return out
	if phase == PHASE_HEARING:
		var c_rows: Array = commission_rows(controller)
		match action:
			ACT_UP:
				out["hearing_cursor"] = maxi(0, h_cursor - 1)
				out["handled"] = true
				return out
			ACT_DOWN:
				out["hearing_cursor"] = mini(c_rows.size(), h_cursor + 1)
				out["handled"] = true
				return out
			ACT_SUBMIT:
				if h_cursor >= c_rows.size() or Commission.dissolution_fails(controller.profile):
					out["hearing_done"] = true
					if is_win:
						p_set = ensure_parachutes(p_set)
						var pk_open: Dictionary = open_perk_select(controller, p_set)
						out["phase"] = str(pk_open["phase"])
						out["perk_cursor"] = int(pk_open["perk_cursor"])
						out["parachutes"] = p_set
					else:
						out["start_next_run"] = true
					out["handled"] = true
					return out
				var res_c: Dictionary = Commission.retain(controller.profile, str(c_rows[h_cursor]["id"]))
				if bool(res_c["ok"]):
					controller._apply_commission()
				else:
					out["bump"] = true
				out["handled"] = bool(res_c["ok"])
				return out
			ACT_CANCEL:
				out["phase"] = PHASE_SUMMARY if is_win else PHASE_PERKS
				out["handled"] = true
				return out
		return out
	p_set = ensure_parachutes(p_set)
	out["parachutes"] = p_set
	var rows: Array = perk_rows(controller, p_set)
	match action:
		ACT_UP:
			out["perk_cursor"] = maxi(0, p_cursor - 1)
			out["handled"] = true
			return out
		ACT_DOWN:
			out["perk_cursor"] = mini(rows.size(), p_cursor + 1)
			out["handled"] = true
			return out
		ACT_SUBMIT:
			if p_cursor >= rows.size():
				out["start_next_run"] = true
				out["handled"] = true
				return out
			var res: Dictionary = p_set.buy(controller.profile, str(rows[p_cursor]["id"]))
			if not bool(res["ok"]):
				out["bump"] = true
			out["handled"] = bool(res["ok"])
			return out
		ACT_CANCEL:
			out["phase"] = PHASE_HEARING if is_win else PHASE_SUMMARY
			out["handled"] = true
			return out
	return out


## Builds a fresh RunController from the collapsed one, carrying over enabled world/meta
## systems, and resets HUD + GamepadFocus state for the new run.
static func prepare_next_run(controller: RunController, hud: OrbitalHUD) -> RunController:
	if controller == null or hud == null:
		return null
	var rc: RunController = controller.next_run()
	if controller.world != null:
		rc.world = Barons.for_new_run()  # a new Sol: fresh barons
	if controller.policies != null:
		rc.attach_policies()  # a new corp, a new run: no policies held, none pending (#160)
	if controller.sovereign_enabled:
		rc.attach_sovereign()  # #33: Secret Final Boss stays active on Run 2+
	if controller.contracts != null:
		rc.attach_contracts(controller.contracts.auto_post_offers)  # #216/#259: keep delivery contracts active on Run 2+
	hud.bind_controller(rc)
	hud.close_trading_overlay()
	hud.reset_for_new_run()
	hud.gamepad_focus.set_zone(GamepadFocus.Zone.TACTICAL_MAP)
	hud.gamepad_focus.active_side = GamepadFocus.OrderSide.BUY
	hud.gamepad_focus.ladder_index = 0
	hud.gamepad_focus.order_qty = GamepadFocus.DEFAULT_ORDER_QTY
	hud.gamepad_focus.last_executed_order = {}
	hud.gamepad_focus.last_rejection_reason = ""
	hud.gamepad_focus.last_rejection_payload = {}
	return rc
