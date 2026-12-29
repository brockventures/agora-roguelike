class_name RunSerializer
extends RefCounted
## Save/load serialization & sanitisation extracted from RunController (#261).
##
## Pure static helpers operating on a RunController instance so RunController
## stays a thin delegator and RunSave.state_hash() stays byte-identical.


static func to_dict(rc: RunController) -> Dictionary:
	var out: Dictionary = {
		"sim_clock": rc.sim_clock.to_dict(),
		"doomsday": rc.doomsday.to_dict(),
		"profile": rc.profile.to_dict(),
		"run_seed": rc.run_seed,
		"cr": rc.cr,
		"cargo": rc.cargo.duplicate(true),
		"ships": rc.ships.duplicate(true),
		"pending_bankruptcy": rc.pending_bankruptcy,
		"modifiers": rc.perk_modifiers.duplicate(true),
		"doomsday_base": rc._doomsday_base.duplicate(),
		"ticks_per_round": rc.ticks_per_round,
		"peak_net_worth": rc.peak_net_worth,
		"corp_number": rc.corp_number,
		"end_reason": rc.end_reason,
		"carry_over": rc.carry_over.duplicate(true),
		"next_seed": rc.next_seed,
		"audit_units_traded": rc.audit_units_traded,
		"banked_corp": rc._banked_corp,
		"severance_award": rc.severance_award,
		"insolvent_ticks": rc.insolvent_ticks,
		"modifiers_explicit": rc._modifiers_explicit,
		"docked_at": rc.docked_at,
		"cargo_capacity": rc.cargo_capacity,
	}
	if rc._corp_start_tick > 0:
		out["corp_start_tick"] = rc._corp_start_tick
	if rc.customs_waiver_used:
		out["customs_waiver_used"] = true
	if rc.treasury_waiver_used:
		out["treasury_waiver_used"] = true
	if not rc.transit.is_empty():
		out["transit"] = rc.transit.duplicate()
	if rc.barons_broken_award > 0:
		out["barons_broken_award"] = rc.barons_broken_award
	if not rc._barons_scored.is_empty():
		out["barons_scored"] = rc._barons_scored.duplicate()
	if rc.rounds_survived_award > 0:
		out["rounds_survived_award"] = rc.rounds_survived_award
	if rc.rescue_severance_award > 0:
		out["rescue_severance_award"] = rc.rescue_severance_award
	if rc.consolation_severance_award > 0:
		out["consolation_severance_award"] = rc.consolation_severance_award
	if rc.sovereign_enabled:
		out["sovereign_enabled"] = true
	if rc.sovereign != null:
		out["sovereign"] = rc.sovereign.to_dict()
	if rc.sovereign_severance_award > 0:
		out["sovereign_severance_award"] = rc.sovereign_severance_award
	if rc.corridor_bags != null and not rc.corridor_bags._bags.is_empty():
		out["corridor_bags"] = rc.corridor_bags.to_dict()
	if rc.short_desk != null and rc.short_desk.has_any():
		out["short_desk"] = rc.short_desk.to_dict()
	if rc.hull_id != "" and rc.hull_id != RunController.DEFAULT_HULL_ID:
		out["hull_id"] = rc.hull_id
	if rc.macro_regime != "":
		out["macro_regime"] = rc.macro_regime
	if rc.active_mandate != "":
		out["active_mandate"] = rc.active_mandate
	if not rc.fenced_lots.is_empty():
		out["fenced_lots"] = rc.fenced_lots.duplicate(true)
	return out


static func from_dict(d: Dictionary) -> RunController:
	var rc := RunController.new()
	rc._unwire()
	var sc = d.get("sim_clock", {})
	rc.sim_clock = SimClock.from_dict(sc if sc is Dictionary else {})
	var dd = d.get("doomsday", {})
	rc.doomsday = DoomsdayClock.from_dict(dd if dd is Dictionary else {})
	var pd = d.get("profile", {})
	rc.profile = MetaProfile.from_dict(pd if pd is Dictionary else {})
	rc.run_seed = int(d.get("run_seed", 0))
	rc.cr = clampi(CoreUtils.int_or(d.get("cr", Chapter11.FRESH_START_CR), Chapter11.FRESH_START_CR), 0, RunController.MAX_LOADED_CR)
	var sh = d.get("ships", [])
	rc.ships = sh.duplicate(true) if sh is Array else []
	rc.pending_bankruptcy = bool(d.get("pending_bankruptcy", false))
	rc._modifiers_explicit = bool(d.get("modifiers_explicit", false))
	var db = d.get("doomsday_base", {})
	if db is Dictionary and db.has("interest") and db.has("burn"):
		rc._doomsday_base = {"interest": maxi(0, int(db["interest"])), "burn": maxi(0, int(db["burn"]))}
	rc.ticks_per_round = maxi(1, int(d.get("ticks_per_round", RunController.DEFAULT_TICKS_PER_ROUND)))
	rc.peak_net_worth = maxi(0, int(d.get("peak_net_worth", 0)))
	rc.corp_number = maxi(1, int(d.get("corp_number", 1)))
	rc._banked_corp = maxi(0, int(d.get("banked_corp", 0)))
	rc.severance_award = maxi(0, int(d.get("severance_award", 0)))
	rc.barons_broken_award = maxi(0, int(d.get("barons_broken_award", 0)))
	var bs = d.get("barons_scored", [])
	if bs is Array:
		for bid in bs:
			var bid_str: String = str(bid)
			if bid_str != "" and not rc._barons_scored.has(bid_str):
				rc._barons_scored.append(bid_str)
		rc._barons_scored.sort()
	rc.rounds_survived_award = maxi(0, int(d.get("rounds_survived_award", 0)))
	rc.rescue_severance_award = maxi(0, int(d.get("rescue_severance_award", 0)))
	rc.consolation_severance_award = maxi(0, int(d.get("consolation_severance_award", 0)))
	if d.has("sovereign") and d["sovereign"] is Dictionary:
		rc.sovereign = SovereignTakeover.from_dict(d["sovereign"])
	rc.sovereign_enabled = bool(d.get("sovereign_enabled", false)) or rc.sovereign != null
	rc.sovereign_severance_award = maxi(0, int(d.get("sovereign_severance_award", 0)))
	if d.has("corridor_bags") and d["corridor_bags"] is Dictionary:
		rc.corridor_bags = Bags.new("corridors", null, rc.run_seed)
		rc.corridor_bags.from_dict(d["corridor_bags"])
	if d.has("short_desk") and d["short_desk"] is Dictionary:
		rc.short_desk = ShortDesk.from_dict(d["short_desk"])
	var h_raw: String = str(d.get("hull_id", RunController.DEFAULT_HULL_ID)).strip_edges().to_upper().replace(" ", "_")
	if h_raw != "" and h_raw != RunController.DEFAULT_HULL_ID and not RunController.hull_entry(h_raw).is_empty():
		rc.hull_id = h_raw
		rc._hull_spec = RunController.hull_entry(h_raw)
	else:
		rc.hull_id = RunController.DEFAULT_HULL_ID
		rc._hull_spec = {}
	var mr_raw: String = str(d.get("macro_regime", "")).strip_edges().to_lower()
	rc.macro_regime = mr_raw if RunController.MACRO_REGIME_SPECS.has(mr_raw) else ""
	var man_raw: String = str(d.get("active_mandate", "")).strip_edges().to_lower()
	rc.active_mandate = man_raw if (man_raw != "" and not Commission.mandate_spec(man_raw).is_empty()) else ""
	var fl = d.get("fenced_lots", [])
	if fl is Array and not (fl as Array).is_empty():
		var f_desk := Piracy.new(true)
		f_desk.load_fenced_lots(fl)
		rc.fenced_lots = f_desk.export_fenced_lots()
	else:
		rc.fenced_lots = []
	rc._corp_start_tick = maxi(0, int(d.get("corp_start_tick", 0)))
	rc.end_reason = str(d.get("end_reason", ""))
	var co = d.get("carry_over", {})
	rc.carry_over = co.duplicate(true) if co is Dictionary else {}
	rc.next_seed = int(d.get("next_seed", 0))
	rc.insolvent_ticks = maxi(0, int(d.get("insolvent_ticks", 0)))
	rc.audit_units_traded = maxi(0, int(d.get("audit_units_traded", 0)))
	rc.customs_waiver_used = bool(d.get("customs_waiver_used", false))
	rc.treasury_waiver_used = bool(d.get("treasury_waiver_used", false))
	rc.docked_at = str(d.get("docked_at", "earth")).to_lower()
	rc.transit = RunTravel.sanitise_transit(d.get("transit", {}), rc.ticks_per_round)
	if not rc.transit.is_empty():
		rc.docked_at = ""
	elif not (rc.docked_at in Transit.STATIONS):
		rc.docked_at = "earth"
	rc.cargo_capacity = clampi(CoreUtils.int_or(d.get("cargo_capacity", RunController.DEFAULT_CARGO_CAPACITY), RunController.DEFAULT_CARGO_CAPACITY), 1, RunController.MAX_LOADED_CARGO_CAPACITY)
	rc.cargo = sanitise_cargo(d.get("cargo", {}), rc.cargo_capacity)
	# Perks must agree with the profile (D12): drop modifiers for unknown or
	# unowned perks by re-deriving them from the profile's unlocks. A run that
	# was started with explicit modifiers cannot be re-derived, so those are only
	# bounded to known stats and sane values.
	if rc._modifiers_explicit:
		rc.perk_modifiers = sanitise_modifiers(d.get("modifiers", {}))
	else:
		rc.perk_modifiers = RunController._derive_modifiers(rc.profile)
	rc.modifiers = rc._effective_modifiers()
	if not rc._doomsday_base.is_empty():
		rc._refresh_modifiers()
	rc._apply_commission()
	rc.doomsday.stage = rc.doomsday._compute_stage(rc.doomsday.ticks_remaining, rc.doomsday.total_ticks)
	rc._wire()
	return rc


## Known commodities only, positive integer quantities, total within capacity
## (trimmed in sorted commodity order so the result is deterministic).
static func sanitise_cargo(raw, capacity: int) -> Dictionary:
	var out := {}
	if not (raw is Dictionary):
		return out
	var keys: Array = []
	for k in raw:
		if k is String and Transit.COMMODITIES.has(k):
			keys.append(k)
	keys.sort()
	var room: int = capacity
	for k in keys:
		var q: int = CoreUtils.int_or(raw[k], 0)
		q = mini(maxi(0, q), room)
		if q > 0:
			out[k] = q
			room -= q
	return out


## Keeps only known stats with integer add / mul_bps; anything else is dropped.
static func sanitise_modifiers(raw) -> Dictionary:
	var out := {}
	if not (raw is Dictionary):
		return out
	for stat in raw:
		var m = raw[stat]
		if not (stat is String) or not Parachutes.STATS.has(stat) or not (m is Dictionary):
			continue
		var a = m.get("add", 0)
		var b = m.get("mul_bps", Parachutes.BPS)
		if (a is int or a is float) and (b is int or b is float):
			out[stat] = {
				"add": clampi(int(a), -RunController.MAX_LOADED_MODIFIER_ADD, RunController.MAX_LOADED_MODIFIER_ADD),
				"mul_bps": clampi(int(b), 0, RunController.MAX_LOADED_MODIFIER_MUL_BPS),
			}
	return out


static func _sanitise_cargo(raw, capacity: int) -> Dictionary:
	return sanitise_cargo(raw, capacity)


static func _sanitise_modifiers(raw) -> Dictionary:
	return sanitise_modifiers(raw)
