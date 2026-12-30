class_name RunFleet
extends RefCounted
## Playable Ship Hulls registry and Auxiliary Wingmen management extracted from
## RunController (#235, #266, #280).
##
## Pure static helpers operating on a RunController instance (and sharing
## RunController._hulls_cache and RunController constants) so RunController
## stays a thin delegator without introducing any RefCounted reference cycles.


# --- Playable Ship Hulls (#235) ---

static func reset_hulls_cache() -> void:
	RunController._hulls_cache = {}


static func load_hulls_data(path: String = "res://data/hulls.json") -> Dictionary:
	if path == RunController.HULLS_DATA_PATH and not RunController._hulls_cache.is_empty():
		return RunController._hulls_cache
	var loaded: Dictionary = {}
	if FileAccess.file_exists(path):
		var raw: String = FileAccess.get_file_as_string(path)
		var parsed = JSON.parse_string(raw)
		if parsed is Dictionary and (parsed as Dictionary).get("hulls") is Array:
			loaded = parsed
	if loaded.is_empty():
		loaded = {
			"version": 1,
			"default_hull": RunController.DEFAULT_HULL_ID,
			"hulls": [
				{"id": "HAULER", "name": "Hauler", "name_key": "FLEET_ARCH_HAULER", "hold": 100, "transit_ticks_bps": 10000, "fuel_bps": 10000, "piracy_bps": 10000, "salvage_bps": 10000, "unlock_cost": 0, "default_unlocked": true},
				{"id": "INTERCEPTOR", "name": "Interceptor", "name_key": "FLEET_ARCH_INTERCEPTOR", "hold": 70, "transit_ticks_bps": 7000, "fuel_bps": 12000, "piracy_bps": 7000, "salvage_bps": 9000, "unlock_cost": 40, "default_unlocked": false},
				{"id": "FREIGHTER", "name": "Freighter", "name_key": "FLEET_ARCH_FREIGHTER", "hold": 160, "transit_ticks_bps": 12500, "fuel_bps": 12500, "piracy_bps": 13000, "salvage_bps": 10000, "unlock_cost": 50, "default_unlocked": false},
				{"id": "SCOUT", "name": "Scout", "name_key": "FLEET_ARCH_SCOUT", "hold": 80, "transit_ticks_bps": 8500, "fuel_bps": 6500, "piracy_bps": 8000, "salvage_bps": 12500, "unlock_cost": 45, "default_unlocked": false},
				{"id": "SCRAP_BARGE", "name": "Scrap Barge", "name_key": "FLEET_ARCH_SCRAP_BARGE", "hold": 130, "transit_ticks_bps": 12000, "fuel_bps": 9500, "piracy_bps": 7500, "salvage_bps": 15000, "unlock_cost": 60, "default_unlocked": false},
			],
		}
	if path == RunController.HULLS_DATA_PATH:
		RunController._hulls_cache = loaded
	return loaded


static func hull_ids() -> Array[String]:
	var out: Array[String] = []
	var rows = load_hulls_data().get("hulls", [])
	if rows is Array:
		for row in rows:
			if row is Dictionary and str(row.get("id", "")) != "":
				out.append(str(row["id"]).to_upper())
	return out


static func hull_entry(p_hull_id: String) -> Dictionary:
	var norm: String = p_hull_id.strip_edges().to_upper().replace(" ", "_")
	var rows = load_hulls_data().get("hulls", [])
	if rows is Array:
		for row in rows:
			if row is Dictionary and str(row.get("id", "")).to_upper() == norm:
				return (row as Dictionary).duplicate(true)
	return {}


static func apply_hull(rc: RunController, p_hull_id: String) -> bool:
	var norm: String = p_hull_id.strip_edges().to_upper().replace(" ", "_")
	var spec: Dictionary = hull_entry(norm)
	if spec.is_empty():
		return false
	rc.hull_id = str(spec["id"]).to_upper()
	rc._hull_spec = spec
	var upg_bonus: int = rc.upgrades.cargo_bonus() if rc.upgrades != null else 0
	rc.cargo_capacity = maxi(1, int(spec.get("hold", RunController.DEFAULT_CARGO_CAPACITY)) + upg_bonus)
	if not rc.ships.is_empty() and rc.ships[0] is Dictionary:
		if rc.hull_id == RunController.DEFAULT_HULL_ID:
			(rc.ships[0] as Dictionary).erase("archetype")
		else:
			rc.ships[0]["archetype"] = rc.hull_id
	return true


static func hull_spec(rc: RunController) -> Dictionary:
	if rc._hull_spec.is_empty():
		var loaded: Dictionary = hull_entry(rc.hull_id)
		rc._hull_spec = loaded if not loaded.is_empty() else {"id": RunController.DEFAULT_HULL_ID, "hold": RunController.DEFAULT_CARGO_CAPACITY, "transit_ticks_bps": Parachutes.BPS, "fuel_bps": Parachutes.BPS, "piracy_bps": Parachutes.BPS, "salvage_bps": Parachutes.BPS}
	return rc._hull_spec.duplicate(true)


static func hull_transit_ticks_bps(rc: RunController) -> int:
	return Parachutes.BPS if rc.hull_id == RunController.DEFAULT_HULL_ID else maxi(1, int(hull_spec(rc).get("transit_ticks_bps", Parachutes.BPS)))


static func hull_fuel_bps(rc: RunController) -> int:
	return Parachutes.BPS if rc.hull_id == RunController.DEFAULT_HULL_ID else maxi(1, int(hull_spec(rc).get("fuel_bps", Parachutes.BPS)))


static func hull_piracy_bps(rc: RunController) -> int:
	return Parachutes.BPS if rc.hull_id == RunController.DEFAULT_HULL_ID else maxi(0, int(hull_spec(rc).get("piracy_bps", Parachutes.BPS)))


static func hull_salvage_bps(rc: RunController) -> int:
	var base: int = Parachutes.BPS if rc.hull_id == RunController.DEFAULT_HULL_ID else maxi(0, int(hull_spec(rc).get("salvage_bps", Parachutes.BPS)))
	if rc.macro_regime != "" and RunController.MACRO_REGIME_SPECS.has(rc.macro_regime):
		var m_sal: int = int((RunController.MACRO_REGIME_SPECS[rc.macro_regime] as Dictionary).get("salvage_bps", Parachutes.BPS))
		if m_sal != Parachutes.BPS:
			base = base * m_sal / Parachutes.BPS
	return base


# --- Auxiliary Wingman Hulls (#266) ---

static func wingmen(rc: RunController) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for s in rc.ships:
		if s is Dictionary and bool((s as Dictionary).get("auxiliary", false)):
			out.append((s as Dictionary).duplicate(true))
	return out


static func wingman_count(rc: RunController) -> int:
	var count: int = 0
	for s in rc.ships:
		if s is Dictionary and bool((s as Dictionary).get("auxiliary", false)):
			count += 1
	return count


static func resolve_wingman_spec(role_or_model: String, custom_price_cr: int = -1) -> Dictionary:
	var key: String = role_or_model.strip_edges().to_lower()
	if not RunController.WINGMAN_MODELS.has(key):
		return {}
	var base: Dictionary = (RunController.WINGMAN_MODELS[key] as Dictionary).duplicate(true)
	if custom_price_cr >= 0:
		if custom_price_cr < RunController.WINGMAN_MIN_PRICE_CR or custom_price_cr > RunController.WINGMAN_MAX_PRICE_CR:
			return {}
		base["price_cr"] = custom_price_cr
	return base


static func can_buy_wingman(rc: RunController, role_or_model: String = "armed_escort", custom_price_cr: int = -1) -> Dictionary:
	var spec: Dictionary = resolve_wingman_spec(role_or_model, custom_price_cr)
	var price: int = int(spec.get("price_cr", 0))
	if rc.is_run_over() or rc.pending_bankruptcy:
		return {"ok": false, "reason": "RUN_OVER", "price": price}
	if rc.is_in_transit():
		return {"ok": false, "reason": "IN_TRANSIT", "price": price}
	if spec.is_empty():
		return {"ok": false, "reason": "UNKNOWN_WINGMAN", "price": price}
	if wingman_count(rc) >= RunController.MAX_WINGMEN:
		return {"ok": false, "reason": "MAX_WINGMEN", "price": price}
	if rc.cr < price:
		return {"ok": false, "reason": "INSUFFICIENT_CR", "price": price}
	var snap_ships: Array = rc.ships.duplicate(true)
	snap_ships.append({"id": "wingman-preview", "auxiliary": true, "hull_value_cr": price, "hull_pct": 100})
	if rc._would_bankrupt(rc.cr - price, {"ships": snap_ships}):
		return {"ok": false, "reason": "WOULD_BANKRUPT", "price": price}
	return {"ok": true, "reason": "", "price": price, "spec": spec}


static func buy_wingman(rc: RunController, role_or_model: String = "armed_escort", custom_price_cr: int = -1) -> Dictionary:
	var check: Dictionary = can_buy_wingman(rc, role_or_model, custom_price_cr)
	if not bool(check.get("ok", false)):
		return check
	var spec: Dictionary = check["spec"]
	var price: int = int(check["price"])
	var next_idx: int = 1
	for s in rc.ships:
		if s is Dictionary and bool((s as Dictionary).get("auxiliary", false)):
			next_idx += 1
	var ship_id: String = "wingman-%d" % next_idx
	var ship: Dictionary = {
		"id": ship_id,
		"model": str(spec["id"]),
		"name": str(spec["name"]),
		"auxiliary": true,
		"role": str(spec["default_role"]),
		"hull_value_cr": price,
		"hull_pct": 100,
		"price_cr": price,
		"shuttle_progress": 0,
	}
	rc.cr -= price
	rc.ships.append(ship)
	rc._track_peak(rc.assess())
	rc.wingman_purchased.emit(ship.duplicate(true))
	return {"ok": true, "reason": "", "ship": ship.duplicate(true), "price": price, "count": wingman_count(rc)}


static func assign_wingman_role(rc: RunController, wingman_id: String, new_role: String) -> Dictionary:
	var norm_role: String = new_role.strip_edges().to_lower()
	if not (norm_role in RunController.WINGMAN_ROLES):
		return {"ok": false, "reason": "INVALID_ROLE"}
	for s in rc.ships:
		if s is Dictionary and bool((s as Dictionary).get("auxiliary", false)) and str(s.get("id", "")) == wingman_id:
			s["role"] = norm_role
			return {"ok": true, "reason": "", "ship": (s as Dictionary).duplicate(true)}
	return {"ok": false, "reason": "WINGMAN_NOT_FOUND"}


static func repair_ship(rc: RunController, ship_id: String) -> Dictionary:
	if rc.is_run_over() or rc.pending_bankruptcy:
		return {"ok": false, "reason": "RUN_OVER"}
	if rc.is_in_transit():
		return {"ok": false, "reason": "IN_TRANSIT"}
	if ship_id == "":
		return {"ok": false, "reason": "WINGMAN_NOT_FOUND"}
	for s in rc.ships:
		if s is Dictionary and str(s.get("id", "")) == ship_id:
			var pct: int = clampi(int(s.get("hull_pct", 100)), 0, 100)
			if pct >= 100:
				return {"ok": false, "reason": "FULL_HULL"}
			var missing: int = 100 - pct
			var cost: int = missing * RunController.WINGMAN_REPAIR_CR_PER_PCT
			if rc.cr < cost:
				return {"ok": false, "reason": "INSUFFICIENT_CR", "cost_cr": cost}
			if rc._would_bankrupt(rc.cr - cost):
				return {"ok": false, "reason": "WOULD_BANKRUPT", "cost_cr": cost}
			rc.cr -= cost
			s["hull_pct"] = 100
			return {"ok": true, "reason": "", "cost_cr": cost, "hull_pct": 100, "ship": (s as Dictionary).duplicate(true)}
	return {"ok": false, "reason": "WINGMAN_NOT_FOUND"}


static func repair_wingman(rc: RunController, wingman_id: String) -> Dictionary:
	if rc.is_run_over() or rc.pending_bankruptcy:
		return {"ok": false, "reason": "RUN_OVER"}
	if rc.is_in_transit():
		return {"ok": false, "reason": "IN_TRANSIT"}
	for s in rc.ships:
		if s is Dictionary and bool((s as Dictionary).get("auxiliary", false)) and str(s.get("id", "")) == wingman_id:
			return repair_ship(rc, wingman_id)
	return {"ok": false, "reason": "WINGMAN_NOT_FOUND"}


static func active_escort_count(rc: RunController) -> int:
	var n: int = 0
	for s in rc.ships:
		if s is Dictionary and bool((s as Dictionary).get("auxiliary", false)) and str(s.get("role", "")) == RunController.WINGMAN_ROLE_ESCORT and int(s.get("hull_pct", 100)) > 0:
			n += 1
	return n


static func has_active_escort_wingman(rc: RunController) -> bool:
	return active_escort_count(rc) > 0


static func model_spec_for_ship(ship: Dictionary) -> Dictionary:
	var model_key: String = str(ship.get("model", "")).strip_edges().to_lower()
	if model_key != "" and RunController.WINGMAN_MODELS.has(model_key):
		return (RunController.WINGMAN_MODELS[model_key] as Dictionary).duplicate(true)
	var role_key: String = str(ship.get("role", RunController.WINGMAN_ROLE_ESCORT)).strip_edges().to_lower()
	if RunController.WINGMAN_MODELS.has(role_key):
		return (RunController.WINGMAN_MODELS[role_key] as Dictionary).duplicate(true)
	return {}


static func wingman_raid_loss_bps(rc: RunController) -> int:
	var escorts: Array[Dictionary] = []
	for s in rc.ships:
		if s is Dictionary and bool((s as Dictionary).get("auxiliary", false)) and str(s.get("role", "")) == RunController.WINGMAN_ROLE_ESCORT and int(s.get("hull_pct", 100)) > 0:
			escorts.append(s as Dictionary)
	if escorts.is_empty():
		return Parachutes.BPS
	if escorts.size() == 1:
		var spec1: Dictionary = model_spec_for_ship(escorts[0])
		return int(spec1.get("loss_bps_one", RunController.WINGMAN_ESCORT_LOSS_BPS_ONE))
	var best_two: int = Parachutes.BPS
	for es in escorts:
		var spec2: Dictionary = model_spec_for_ship(es)
		best_two = mini(best_two, int(spec2.get("loss_bps_two", RunController.WINGMAN_ESCORT_LOSS_BPS_TWO)))
	return best_two


## Absorbs `wear_pct` of hull wear on the first operational armed_escort wingman.
## When `wear_pct < 0`, consumes that wingman model's `wear_per_raid` stat.
static func absorb_escort_wear(rc: RunController, wear_pct: int = -1) -> int:
	if wear_pct == 0:
		return 0
	for s in rc.ships:
		if s is Dictionary and bool((s as Dictionary).get("auxiliary", false)) and str(s.get("role", "")) == RunController.WINGMAN_ROLE_ESCORT:
			var pct: int = clampi(int(s.get("hull_pct", 100)), 0, 100)
			if pct > 0:
				var eff_wear: int = wear_pct
				if eff_wear < 0:
					var spec: Dictionary = model_spec_for_ship(s as Dictionary)
					eff_wear = maxi(0, int(spec.get("wear_per_raid", RunController.WINGMAN_ESCORT_WEAR_PER_RAID)))
				var absorbed: int = mini(pct, eff_wear)
				s["hull_pct"] = pct - absorbed
				return absorbed
	return 0


static func tick_auto_shuttles(rc: RunController, _round_num: int) -> void:
	for s in rc.ships:
		if not (s is Dictionary):
			continue
		if not bool((s as Dictionary).get("auxiliary", false)):
			continue
		if str((s as Dictionary).get("role", "")) != RunController.WINGMAN_ROLE_SHUTTLE:
			continue
		if int((s as Dictionary).get("hull_pct", 100)) <= 0:
			continue
		var spec: Dictionary = model_spec_for_ship(s as Dictionary)
		var leg_rounds: int = maxi(1, int(spec.get("leg_rounds", RunController.WINGMAN_SHUTTLE_LEG_ROUNDS)))
		var prog: int = int(s.get("shuttle_progress", 0)) + 1
		if prog < leg_rounds:
			s["shuttle_progress"] = prog
			continue
		s["shuttle_progress"] = 0
		var payout: int = maxi(0, int(spec.get("payout_cr", RunController.WINGMAN_SHUTTLE_PAYOUT_CR)))
		rc.cr += payout
		var rescue_units: int = 0
		if rc.rescue != null and rc.rescue.is_open() and rc.has_monopoly():
			var rem: Dictionary = rc.rescue.remaining()
			if not rem.is_empty():
				var keys: Array = rem.keys()
				keys.sort()
				var total_left: int = 0
				for k in keys:
					total_left += int(rem[k])
				if total_left > 1:
					var com: String = str(keys[0])
					rc.rescue.deposits[com] = int(rc.rescue.deposits.get(com, 0)) + 1
					rescue_units = 1
		rc._track_peak(rc.assess())
		rc.wingman_shuttle_completed.emit(str(s.get("id", "")), payout, rescue_units)
