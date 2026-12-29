class_name BaronsSchema
extends RefCounted
## Validation schema and constants for res://data/barons.json.
##
## Extracted from Barons (#261) so schema rules live in one pure, stateless
## module with no back-reference to Barons.

const VERSION: int = 1
const ARCHETYPES: Array[String] = ["short_squeezer", "hoarder", "auctioneer"]
const LEAK_MODES: Array[String] = ["full", "delayed"]
## Required `params` keys per archetype and the kind each must be.
const PARAM_KINDS: Dictionary = {
	"short_squeezer": {
		"squeeze_window_rounds": "int", "squeeze_price_bps_max": "int", "squeeze_depth_bps": "int",
		"contract_every_rounds": "int", "contract_qty": "range", "contract_bid_bps": "int",
		"contract_penalty_bps": "int",
		"contract_deadline_rounds": "int",
	},
	"hoarder": {
		"float_commodities": "commodities", "hoard_trigger_depth_bps": "int", "hoard_cap_qty": "int",
		"release_after_rounds": "int", "corner_premium_bps": "int",
		"corner_inventory_qty": "qtymap", "corner_ask_depth_bps": "int", "release_ask_depth_bps": "int",
		"release_discount_bps": "int", "release_rounds": "int", "release_sell_qty": "int",
		"cooldown_rounds": "int", "food_decay_bps": "int",
	},
	"auctioneer": {
		"auction_every_rounds": "int", "rig_bps_max": "int", "indicative_leak": "leak",
	},
}


## Every problem with a parsed barons.json, as readable lines; empty = valid.
## Pure: it reads the dictionary and Transit's tables only.
static func validate(d: Dictionary) -> Array:
	var errs: Array = []
	if d.is_empty():
		return ["empty or unreadable barons data"]
	if not CoreUtils.is_int(d.get("version", null)) or int(d["version"]) != VERSION:
		errs.append("version must be %d" % VERSION)
	var barons = d.get("barons", null)
	if not (barons is Array) or (barons as Array).is_empty():
		errs.append("barons must be a non-empty array")
		return errs
	var take = d.get("takeover", null)
	var float_shares: int = 0
	if not (take is Dictionary):
		errs.append("takeover must be an object")
	else:
		for k in ["float_shares", "threshold_shares", "auction_cap", "auction_discount_bps", "bankrupt_rounds"]:
			if not CoreUtils.is_int(take.get(k, null)) or int(take[k]) <= 0:
				errs.append("takeover.%s must be a positive whole number" % k)
		if CoreUtils.is_int(take.get("float_shares", null)):
			float_shares = int(take.get("float_shares", 0))
		if CoreUtils.is_int(take.get("threshold_shares", null)) and float_shares > 0:
			var t: int = int(take["threshold_shares"])
			if t * 2 <= float_shares or t > float_shares:
				errs.append("takeover.threshold_shares must be a strict majority of float_shares")
		if CoreUtils.is_int(take.get("auction_discount_bps", null)) and int(take["auction_discount_bps"]) > 10000:
			errs.append("takeover.auction_discount_bps must be at most 10000")
		for k in ["auction_price_floor", "rent_units", "rent_spread_bps"]:
			if take.has(k) and (not CoreUtils.is_int(take[k]) or int(take[k]) < 0):
				errs.append("takeover.%s must be a whole number >= 0" % k)
		if take.has("player_assumed_debt_bps") and (not CoreUtils.is_int(take["player_assumed_debt_bps"]) or int(take["player_assumed_debt_bps"]) < 0 or int(take["player_assumed_debt_bps"]) > 10000):
			errs.append("takeover.player_assumed_debt_bps must be 0..10000")
		if take.has("reset_treasury_bps") and (not CoreUtils.is_int(take["reset_treasury_bps"]) or int(take["reset_treasury_bps"]) < 0 or int(take["reset_treasury_bps"]) > 10000):
			errs.append("takeover.reset_treasury_bps must be 0..10000")
		errs.append_array(_check_premium(take.get("control_premium", null)))
	errs.append_array(_check_levers(d.get("levers", null)))
	errs.append_array(_check_rivals(d.get("rivals", null), d.get("barons", []) if d.get("barons", []) is Array else []))
	var heat = d.get("heat", null)
	if not (heat is Dictionary):
		errs.append("heat must be an object")
	else:
		if not CoreUtils.is_int(heat.get("decay_per_round", null)) or int(heat["decay_per_round"]) < 0:
			errs.append("heat.decay_per_round must be a whole number >= 0")
		if not CoreUtils.is_int(heat.get("retaliation_at", null)) or int(heat["retaliation_at"]) <= 0:
			errs.append("heat.retaliation_at must be a positive whole number")
		for k in heat:
			if not Heat.DEFAULTS.has(k):
				errs.append("heat.%s is not a heat setting" % k)
			elif not CoreUtils.is_int(heat[k]) or int(heat[k]) < 0:
				errs.append("heat.%s must be a whole number >= 0" % k)
	var cons = d.get("consequence", null)
	if not (cons is Dictionary):
		errs.append("consequence must be an object")
	elif not CoreUtils.is_int(cons.get("random_max_loss_bps", null)) or int(cons["random_max_loss_bps"]) < 0 or int(cons["random_max_loss_bps"]) > 10000:
		errs.append("consequence.random_max_loss_bps must be 0..10000")
	elif cons.has("random_event_bps") and (not CoreUtils.is_int(cons["random_event_bps"]) or int(cons["random_event_bps"]) < 0 or int(cons["random_event_bps"]) > 10000):
		errs.append("consequence.random_event_bps must be 0..10000")
	var vic = d.get("victory", null)
	if not (vic is Dictionary):
		errs.append("victory must be an object")
	else:
		var req = vic.get("barons_required", null)
		var ok: bool = (req is String and req == "all") or (CoreUtils.is_int(req) and int(req) >= 1 and int(req) <= (barons as Array).size())
		if not ok:
			errs.append("victory.barons_required must be \"all\" or 1..%d" % (barons as Array).size())
	var seen_ids: Dictionary = {}
	var seen_anchors: Dictionary = {}
	for i in (barons as Array).size():
		var b = barons[i]
		var where: String = "barons[%d]" % i
		if not (b is Dictionary):
			errs.append("%s must be an object" % where)
			continue
		var id: String = str(b.get("id", ""))
		if id.is_empty() or not _is_id(id):
			errs.append("%s.id must be lowercase letters, digits and underscores" % where)
		else:
			where = "baron %s" % id
			if seen_ids.has(id):
				errs.append("%s: duplicate id" % where)
			seen_ids[id] = true
		if str(b.get("name", "")).is_empty():
			errs.append("%s: name is required" % where)
		var arch: String = str(b.get("archetype", ""))
		if not ARCHETYPES.has(arch):
			errs.append("%s: archetype must be one of %s" % [where, ", ".join(ARCHETYPES)])
		var anchor: String = str(b.get("anchor", ""))
		if not Transit.STATIONS.has(anchor):
			errs.append("%s: anchor '%s' is not a station" % [where, anchor])
		elif seen_anchors.has(anchor):
			errs.append("%s: anchor '%s' is already taken by %s" % [where, anchor, seen_anchors[anchor]])
		else:
			seen_anchors[anchor] = id
		for k in ["treasury_cr", "treasury_shares", "upkeep_cr_per_round", "margin_debt_cr"]:
			if not CoreUtils.is_int(b.get(k, null)) or int(b[k]) < 0:
				errs.append("%s: %s must be a whole number >= 0" % [where, k])
		if CoreUtils.is_int(b.get("treasury_shares", null)) and float_shares > 0 and int(b["treasury_shares"]) > float_shares:
			errs.append("%s: treasury_shares exceeds the float" % where)
		_check_commodity_map(b.get("inventory", null), "%s: inventory" % where, errs)
		_check_privileges(b.get("privileges", null), where, errs)
		_check_params(b.get("params", null), arch, where, errs)
	return errs


## `takeover.control_premium` is optional (Takeover.DEFAULT_PREMIUM applies): a list of
## [stake_bps, premium_bps] points, stake strictly rising from 0 to at most 10000 (a share
## of the bidder's own takeover threshold), premium never falling.
static func _check_premium(v: Variant) -> Array:
	var errs: Array = []
	if v == null:
		return errs
	if not (v is Array) or (v as Array).size() < 2:
		return ["takeover.control_premium must be a list of at least two [stake_bps, premium_bps] points"]
	var last_stake: int = -1
	var last_prem: int = 0
	for i in (v as Array).size():
		var pt = v[i]
		if not (pt is Array) or (pt as Array).size() != 2 or not CoreUtils.is_int(pt[0]) or not CoreUtils.is_int(pt[1]) or int(pt[0]) < 0 or int(pt[0]) > 10000 or int(pt[1]) < 0:
			errs.append("takeover.control_premium[%d] must be [stake_bps 0..10000, premium_bps >= 0]" % i)
			return errs
		if i == 0 and int(pt[0]) != 0:
			errs.append("takeover.control_premium must start at stake 0")
		if int(pt[0]) <= last_stake:
			errs.append("takeover.control_premium stakes must rise")
		if int(pt[1]) < last_prem:
			errs.append("takeover.control_premium must not fall")
		last_stake = int(pt[0])
		last_prem = int(pt[1])
	return errs


## `levers` is optional (defaults apply); when present every key of a group is a whole
## number >= 0; the share-of-a-whole bps keys are at most 10000.
static func _check_levers(v: Variant) -> Array:
	var errs: Array = []
	if v == null:
		return errs
	if not (v is Dictionary):
		return ["levers must be an object"]
	for group in v:
		if not Levers.DEFAULTS.has(group):
			errs.append("levers.%s is not a lever group" % group)
			continue
		if not (v[group] is Dictionary):
			errs.append("levers.%s must be an object" % group)
			continue
		for k in v[group]:
			if not Levers.DEFAULTS[group].has(k):
				errs.append("levers.%s.%s is not a lever key" % [group, k])
			elif not CoreUtils.is_int(v[group][k]) or int(v[group][k]) < 0:
				errs.append("levers.%s.%s must be a whole number >= 0" % [group, k])
			elif k in ["spend_bps", "liquidate_bps", "pressure_max_bps", "accept_below_bps"] and int(v[group][k]) > 10000:
				errs.append("levers.%s.%s must be at most 10000" % [group, k])
	return errs


## `rivals` is optional (no block = no fleets). When present: settings are whole numbers
## >= 0 (the bps ones at most 10000) and `fleets` lists unique ids, each with a name, a
## home station, a trait, a stance and starting CR.
static func _check_rivals(v: Variant, barons: Array) -> Array:
	var errs: Array = []
	if v == null:
		return errs
	if not (v is Dictionary):
		return ["rivals must be an object"]
	for k in v:
		if k == "fleets":
			continue
		if not Rivals.DEFAULTS.has(k):
			errs.append("rivals.%s is not a rivals setting" % k)
		elif not CoreUtils.is_int(v[k]) or int(v[k]) < 0:
			errs.append("rivals.%s must be a whole number >= 0" % k)
		elif str(k).ends_with("_bps") and int(v[k]) > 10000:
			errs.append("rivals.%s must be at most 10000" % k)
	var fleets = v.get("fleets", null)
	if not (fleets is Array):
		errs.append("rivals.fleets must be an array")
		return errs
	var taken: Dictionary = {"player": true}
	for b in barons:
		if b is Dictionary:
			taken[str(b.get("id", ""))] = true
	for i in (fleets as Array).size():
		var f = fleets[i]
		var where: String = "rivals.fleets[%d]" % i
		if not (f is Dictionary):
			errs.append("%s must be an object" % where)
			continue
		var id: String = str(f.get("id", ""))
		if id.is_empty() or not _is_id(id):
			errs.append("%s.id must be lowercase letters, digits and underscores" % where)
		elif taken.has(id):
			errs.append("%s: id '%s' is already used" % [where, id])
		else:
			taken[id] = true
		if str(f.get("name", "")).is_empty():
			errs.append("%s: name is required" % where)
		if not Transit.STATIONS.has(str(f.get("home", ""))):
			errs.append("%s: home is not a station" % where)
		if not Rivals.TRAITS.has(str(f.get("trait", ""))):
			errs.append("%s: trait must be one of %s" % [where, ", ".join(Rivals.TRAITS)])
		if not Rivals.STANCES.has(str(f.get("stance", ""))):
			errs.append("%s: stance must be one of %s" % [where, ", ".join(Rivals.STANCES)])
		if not CoreUtils.is_int(f.get("cr", null)) or int(f["cr"]) < 0:
			errs.append("%s: cr must be a whole number >= 0" % where)
		if f.has("debt_cr") and (not CoreUtils.is_int(f["debt_cr"]) or int(f["debt_cr"]) < 0):
			errs.append("%s: debt_cr must be a whole number >= 0" % where)
	return errs


static func _check_commodity_map(v: Variant, label: String, errs: Array) -> void:
	if not (v is Dictionary):
		errs.append("%s must be an object" % label)
		return
	for k in v:
		if not Transit.COMMODITIES.has(str(k)):
			errs.append("%s: unknown commodity '%s'" % [label, str(k)])
		if not CoreUtils.is_int(v[k]) or int(v[k]) < 0:
			errs.append("%s.%s must be a whole number >= 0" % [label, str(k)])


static func _check_privileges(p: Variant, where: String, errs: Array) -> void:
	if not (p is Dictionary):
		errs.append("%s: privileges must be an object" % where)
		return
	if not CoreUtils.is_int(p.get("docking_toll_cr", null)) or int(p["docking_toll_cr"]) < 0:
		errs.append("%s: privileges.docking_toll_cr must be a whole number >= 0" % where)
	var ex = p.get("toll_exempt", null)
	if not (ex is Array):
		errs.append("%s: privileges.toll_exempt must be an array" % where)
	else:
		for e in ex:
			if not (e is String) or (e as String).is_empty():
				errs.append("%s: privileges.toll_exempt holds only participant ids" % where)
				break
	var pipes = p.get("pipelines", null)
	if not (pipes is Array):
		errs.append("%s: privileges.pipelines must be an array" % where)
		return
	var seen: Dictionary = {}
	for pipe in pipes:
		if not (pipe is Dictionary):
			errs.append("%s: each pipeline must be an object" % where)
			continue
		var c: String = str(pipe.get("commodity", ""))
		if not Transit.COMMODITIES.has(c):
			errs.append("%s: pipeline commodity '%s' is unknown" % [where, c])
		elif seen.has(c):
			errs.append("%s: pipeline for %s listed twice" % [where, c])
		seen[c] = true
		if not CoreUtils.is_int(pipe.get("depth_bps", null)) or int(pipe["depth_bps"]) <= 0:
			errs.append("%s: pipeline %s depth_bps must be a positive whole number" % [where, c])
		if not CoreUtils.is_int(pipe.get("outsider_ask_bps", null)) or int(pipe["outsider_ask_bps"]) < 0:
			errs.append("%s: pipeline %s outsider_ask_bps must be a whole number >= 0" % [where, c])


static func _check_params(p: Variant, arch: String, where: String, errs: Array) -> void:
	if not (p is Dictionary):
		errs.append("%s: params must be an object" % where)
		return
	var kinds: Dictionary = PARAM_KINDS.get(arch, {})
	for k in kinds:
		if not p.has(k):
			errs.append("%s: params.%s is required for %s" % [where, k, arch])
			continue
		var v = p[k]
		var ok: bool = true
		match str(kinds[k]):
			"int":
				ok = CoreUtils.is_int(v) and int(v) >= 0
			"range":
				ok = v is Array and (v as Array).size() == 2 and CoreUtils.is_int(v[0]) and CoreUtils.is_int(v[1]) and int(v[0]) >= 1 and int(v[0]) <= int(v[1])
			"commodities":
				ok = v is Array and not (v as Array).is_empty()
				if ok:
					for c in v:
						if not Transit.COMMODITIES.has(str(c)):
							ok = false
			"leak":
				ok = v is String and LEAK_MODES.has(v)
			"qtymap":
				ok = v is Dictionary and not (v as Dictionary).is_empty()
				if ok:
					for c in v:
						if not Transit.COMMODITIES.has(str(c)) or not CoreUtils.is_int(v[c]) or int(v[c]) < 0:
							ok = false
		if not ok:
			errs.append("%s: params.%s is invalid" % [where, k])


static func _is_id(s: String) -> bool:
	for i in s.length():
		var c: String = s[i]
		if not ((c >= "a" and c <= "z") or (c >= "0" and c <= "9") or c == "_"):
			return false
	return true
