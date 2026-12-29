class_name CommissionModal
extends RefCounted
## Ministry of Commerce hearing (#149) and Sovereign Expropriation Decree modal model builders
## extracted from `res://scenes/main.gd` (#221). Presentation only: nothing here writes sim state,
## saves or hashes.


## Builds the Ministry of Commerce Emergency Dissolution Hearing (or 100% Regulatory Capture
## True Ending) modal model (#149).
static func hearing_model(loop: M0Loop, controller: RunController = null) -> Dictionary:
	var rc: RunController = controller if controller != null else (loop.controller if loop != null else null)
	var p: MetaProfile = rc.profile if (rc != null and rc.profile != null) else MetaProfile.new()
	var pct: int = Commission.capture_pct(p)
	var true_ending: bool = Commission.dissolution_fails(p)
	var is_win: bool = rc != null and (rc.is_rescued() or rc.is_sovereign_buyout())
	var proceed_label: String = Loc.t("HUD_ACT_PARACHUTES") if is_win else Loc.t("PERK_START")
	var rows: Array = []
	if true_ending:
		rows.append({"kind": "text", "text": Loc.t("COMM_TRUE_BODY")})
		rows.append({"kind": "kv", "key": Loc.t("COMM_CAPTURE_KEY"), "value": Loc.t("COMM_CAPTURE_VALUE") % [pct, p.consultants.size(), Commission.ids().size()]})
		rows.append({"kind": "kv", "key": Loc.t("COMM_TRUE_TICKER_KEY"), "value": Loc.t("COMM_TRUE_TICKER_VAL")})
		rows.append({"kind": "start", "cursor": true, "text": proceed_label})
		return {
			"eyebrow": Loc.t("COMM_TRUE_EYEBROW"),
			"title": Loc.t("COMM_TRUE_TITLE"),
			"band": "teal",
			"wide": true,
			"rows": rows,
			"actions": [[Loc.t("HUD_PAD_A"), proceed_label], [Loc.t("HUD_PAD_B"), Loc.t("HUD_ACT_BACK")]],
		}
	rows.append({"kind": "text", "text": Loc.t("COMM_HEARING_BODY")})
	var c_rows: Array = loop.commission_rows() if loop != null else []
	var cursor_idx: int = loop.hearing_cursor if loop != null else 0
	for i in c_rows.size():
		var r: Dictionary = c_rows[i]
		var cid: String = str(r["id"]).to_upper()
		var cost: int = int(r["cost"])
		var cost_key: String = "COMM_TAG_COST" if cost == 1 else "COMM_TAG_COST_MANY"
		var locked_key: String = "COMM_TAG_LOCKED" if cost == 1 else "COMM_TAG_LOCKED_MANY"
		var tag: String = Loc.t("COMM_TAG_RETAINED") if bool(r["retained"]) else (Loc.t(cost_key) % cost if bool(r["can_retain"]) else (Loc.t("COMM_TAG_CHAIR_LAST") if str(r["reason"]) == "CHAIR_LAST" else Loc.t(locked_key) % cost))
		rows.append({
			"kind": "perk",
			"cursor": i == cursor_idx,
			"dim": not bool(r["can_retain"]) and not bool(r["retained"]),
			"tier": "",
			"name": Loc.t("COMM_NAME_" + cid),
			"branch": Loc.t("COMM_PORTFOLIO_" + cid),
			"tag": tag,
		})
	var a_action: String = proceed_label
	if cursor_idx < c_rows.size() and not c_rows.is_empty():
		var cur_row: Dictionary = c_rows[clampi(cursor_idx, 0, c_rows.size() - 1)]
		var cur_id: String = str(cur_row["id"]).to_upper()
		rows.append({"kind": "muted", "text": Loc.t("COMM_DESC_" + cur_id)})
		a_action = Loc.t("COMM_ACT_RETAIN") if bool(cur_row["can_retain"]) else Loc.t("HUD_ACT_LOCKED")
	rows.append({"kind": "start", "cursor": cursor_idx >= c_rows.size(), "text": proceed_label})
	return {
		"eyebrow": Loc.t("COMM_HEARING_EYEBROW") % [p.skeletons, pct],
		"title": Loc.t("COMM_HEARING_TITLE"),
		"band": "teal",
		"wide": true,
		"rows": rows,
		"actions": [[Loc.t("HUD_PAD_DPAD"), Loc.t("HUD_ACT_SELECT")], [Loc.t("HUD_PAD_A"), a_action], [Loc.t("HUD_PAD_B"), Loc.t("HUD_ACT_BACK")]],
	}


## Builds the Emergency Sovereign Expropriation Decree modal model.
static func sovereign_decree_model(loop: M0Loop, controller: RunController = null) -> Dictionary:
	var rc: RunController = controller if controller != null else (loop.controller if loop != null else null)
	var sov: SovereignTakeover = rc.sovereign if rc != null else null
	var rounds_left: int = sov.rounds_remaining(rc.ticks_per_round) if (sov != null and rc != null) else 0
	var reg: bool = rc.has_regulatory_perk() if rc != null else false
	var lev: bool = rc.has_debt_leverage() if rc != null else false
	var buy: bool = rc.has_buyout_perk() if rc != null else false
	var cr: int = rc.cr if rc != null else 0
	var total_debt: int = rc.sovereign_debt_choke_debt() if rc != null else 0

	var can_b: bool = sov.can_bribe(cr, reg) if sov != null else false
	var can_d: bool = sov.can_debt_choke(cr, total_debt, lev) if sov != null else false
	var can_p: bool = sov.can_privatize(cr, buy) if sov != null else false

	var rows: Array = [
		{"kind": "text", "text": Loc.t("SOVEREIGN_DECREE_BODY")},
		{"kind": "kv", "key": Loc.t("SOVEREIGN_SEIZURE_TIMER"), "value": Loc.t("SOVEREIGN_ROUNDS_LEFT") % rounds_left},
	]

	var b_cost: int = sov.get_bribe_cost(reg) if sov != null else 0
	var d_req: int = (sov.debt_choke_leverage_debt if lev else sov.debt_choke_required_debt) if sov != null else 0
	var d_cost: int = sov.get_debt_choke_cost(lev) if sov != null else 0
	var p_cost: int = sov.get_privatize_cost(buy) if sov != null else 0

	var b_short_cr: int = maxi(0, b_cost - cr)
	var d_short_debt: int = maxi(0, d_req - total_debt)
	var d_short_cr: int = maxi(0, d_cost - cr)
	var p_short_cr: int = maxi(0, p_cost - cr)

	var b_would_bankrupt: bool = false
	if can_b and rc != null:
		var snap_b: Dictionary = rc.snapshot()
		snap_b["cr"] = cr - b_cost
		b_would_bankrupt = bool(Chapter11.assess(snap_b, rc.haircut_bps())["insolvent"])
		if b_would_bankrupt:
			can_b = false

	var d_would_bankrupt: bool = false
	if can_d and rc != null:
		var snap_d: Dictionary = rc.snapshot()
		snap_d["cr"] = cr - d_cost
		if rc.doomsday != null and sov != null:
			var relief_plan: Dictionary = sov.compute_debt_relief(rc.doomsday.principal_debt, rc.doomsday.accrued_burn, rc.doomsday.accrued_interest)
			if int(relief_plan.get("total_relief", 0)) > 0:
				snap_d["doomsday"] = {
					"principal_debt": int(relief_plan["remaining_principal"]),
					"accrued_interest": int(relief_plan["remaining_interest"]),
					"accrued_burn": int(relief_plan["remaining_burn"]),
				}
		d_would_bankrupt = bool(Chapter11.assess(snap_d, rc.haircut_bps())["insolvent"])
		if d_would_bankrupt:
			can_d = false

	var p_would_bankrupt: bool = false
	if can_p and rc != null:
		var snap_p: Dictionary = rc.snapshot()
		snap_p["cr"] = cr - p_cost
		p_would_bankrupt = bool(Chapter11.assess(snap_p, rc.haircut_bps())["insolvent"])
		if p_would_bankrupt:
			can_p = false

	var b_desc: String = Loc.t("SOVEREIGN_DESC_BRIBE") % Loc.group_digits(b_cost)
	if b_short_cr > 0:
		b_desc += " (%s: %s -%s)" % [Loc.t("HUD_ACT_LOCKED"), Loc.t("HUD_CHIP_CREDITS"), Loc.t("HUD_CR_VALUE") % Loc.group_digits(b_short_cr)]
	elif b_would_bankrupt:
		b_desc += " (%s: %s)" % [Loc.t("HUD_ACT_LOCKED"), Loc.t("SUM_CAUSE_BANKRUPTCY")]

	var d_desc: String = Loc.t("SOVEREIGN_DESC_DEBT_CHOKE") % [Loc.group_digits(d_req), Loc.group_digits(d_cost)]
	var d_short_parts: PackedStringArray = []
	if d_short_debt > 0:
		d_short_parts.append("%s -%s" % [Loc.t("HUD_CHIP_DEBT"), Loc.t("HUD_CR_VALUE") % Loc.group_digits(d_short_debt)])
	if d_short_cr > 0:
		d_short_parts.append("%s -%s" % [Loc.t("HUD_CHIP_CREDITS"), Loc.t("HUD_CR_VALUE") % Loc.group_digits(d_short_cr)])
	if not d_short_parts.is_empty():
		d_desc += " (%s: %s)" % [Loc.t("HUD_ACT_LOCKED"), " · ".join(d_short_parts)]
	elif d_would_bankrupt:
		d_desc += " (%s: %s)" % [Loc.t("HUD_ACT_LOCKED"), Loc.t("SUM_CAUSE_BANKRUPTCY")]

	var p_desc: String = Loc.t("SOVEREIGN_DESC_PRIVATIZE") % Loc.group_digits(p_cost)
	if p_short_cr > 0:
		p_desc += " (%s: %s -%s)" % [Loc.t("HUD_ACT_LOCKED"), Loc.t("HUD_CHIP_CREDITS"), Loc.t("HUD_CR_VALUE") % Loc.group_digits(p_short_cr)]
	elif p_would_bankrupt:
		p_desc += " (%s: %s)" % [Loc.t("HUD_ACT_LOCKED"), Loc.t("SUM_CAUSE_BANKRUPTCY")]

	var reopen_key: String = _action_binding_hint(M0Loop.ACT_PROJECT)
	var dismiss_desc: String = "%s [%s]" % [Loc.t("SOVEREIGN_DESC_DISMISS"), reopen_key]

	var options: Array = [
		{
			"name": Loc.t("SOVEREIGN_ACT_BRIBE"),
			"branch": Loc.t("SOVEREIGN_BRANCH_CORRUPT"),
			"tag": Loc.t("HUD_CR_VALUE") % Loc.group_digits(b_cost),
			"enabled": can_b,
			"desc": b_desc,
		},
		{
			"name": Loc.t("SOVEREIGN_ACT_DEBT_CHOKE"),
			"branch": Loc.t("SOVEREIGN_BRANCH_LEVERAGE"),
			"tag": Loc.t("SOVEREIGN_TAG_DEBT") % [Loc.group_digits(d_req), Loc.group_digits(d_cost)],
			"enabled": can_d,
			"desc": d_desc,
		},
		{
			"name": Loc.t("SOVEREIGN_ACT_PRIVATIZE"),
			"branch": Loc.t("SOVEREIGN_BRANCH_BUYOUT"),
			"tag": Loc.t("HUD_CR_VALUE") % Loc.group_digits(p_cost),
			"enabled": can_p,
			"desc": p_desc,
		},
		{
			"name": Loc.t("SOVEREIGN_ACT_DISMISS"),
			"branch": Loc.t("SOVEREIGN_BRANCH_STAND_DOWN"),
			"tag": Loc.t("SOVEREIGN_TAG_RESUME"),
			"enabled": true,
			"desc": dismiss_desc,
		},
	]

	var cursor_idx: int = loop.sovereign_cursor if loop != null else 0
	for i in range(options.size()):
		var opt: Dictionary = options[i]
		rows.append({
			"kind": "perk",
			"cursor": i == cursor_idx,
			"dim": not bool(opt["enabled"]),
			"branch_share": 0.28,
			"tier": "",
			"name": str(opt["name"]),
			"branch": str(opt["branch"]),
			"tag": str(opt["tag"]),
		})

	var cur_opt: Dictionary = options[clampi(cursor_idx, 0, options.size() - 1)]
	rows.append({"kind": "muted", "text": str(cur_opt["desc"])})
	rows.append({"kind": "muted", "text": "%s · [%s] %s" % [Loc.t("HUD_CLOCK_HALTED"), reopen_key, InputRemap.action_label(M0Loop.ACT_PROJECT)]})

	return {
		"eyebrow": Loc.t("SOVEREIGN_DECREE_EYEBROW"),
		"title": Loc.t("SOVEREIGN_DECREE_TITLE"),
		"band": "alert",
		"wide": true,
		"rows": rows,
		"actions": [
			[Loc.t("HUD_PAD_DPAD"), Loc.t("HUD_ACT_SELECT")],
			[Loc.t("HUD_PAD_A"), Loc.t("HUD_ACT_EXECUTE") if bool(cur_opt["enabled"]) else Loc.t("HUD_ACT_LOCKED")],
			[Loc.t("HUD_PAD_B"), Loc.t("HUD_ACT_DISMISS")]
		]
	}


static func _action_binding_hint(action: String) -> String:
	if not InputMap.has_action(action):
		return action
	var parts: PackedStringArray = []
	for ev in InputMap.action_get_events(action):
		var d: String = InputRemap.describe(ev)
		if d != "" and d != "?" and not parts.has(d):
			parts.append(d)
	return " / ".join(parts) if not parts.is_empty() else action
