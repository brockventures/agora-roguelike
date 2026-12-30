class_name Commission
extends RefCounted
## The Commission cycle (#149, PR 1a): Skeletons earned by Rescue wins, and the
## commissioners a player retains with them. Data lives in data/commission.json.
## Pure functions over a MetaProfile; no favours, UI or localisation yet.

const DEFAULT_PATH := "res://data/commission.json"
const CHAIR := "chair"
const MANDATE_SEVERANCE_BPS: int = 12500

## Selectable post-win Ascension Mandates (+25% Severance mutators, #266).
const MANDATES: Array[Dictionary] = [
	{
		"id": "austerity_charter",
		"name": "Austerity Charter",
		"name_key": "MANDATE_AUSTERITY_CHARTER_NAME",
		"desc": "+20% burn rate, -5% liquidation value, +25% Severance.",
		"desc_key": "MANDATE_AUSTERITY_CHARTER_DESC",
		"severance_bps": MANDATE_SEVERANCE_BPS,
		"effects": {
			"burn_rate": {"add": 0, "mul_bps": 12000},
			"liquidation_haircut_bps": {"add": -500, "mul_bps": 10000},
			"severance_bps": {"add": 0, "mul_bps": MANDATE_SEVERANCE_BPS},
		},
	},
	{
		"id": "redline_sol",
		"name": "Redline Sol",
		"name_key": "MANDATE_REDLINE_SOL_NAME",
		"desc": "+30% storm/breach odds, +25% piracy odds, +25% Severance.",
		"desc_key": "MANDATE_REDLINE_SOL_DESC",
		"severance_bps": MANDATE_SEVERANCE_BPS,
		"effects": {
			"hazard_odds_bps": {"add": 0, "mul_bps": 13000},
			"piracy_odds_bps": {"add": 0, "mul_bps": 12500},
			"severance_bps": {"add": 0, "mul_bps": MANDATE_SEVERANCE_BPS},
		},
	},
	{
		"id": "predatory_credit",
		"name": "Predatory Credit",
		"name_key": "MANDATE_PREDATORY_CREDIT_NAME",
		"desc": "+100 bps debt interest, -1,000 CR fresh start, +25% Severance.",
		"desc_key": "MANDATE_PREDATORY_CREDIT_DESC",
		"severance_bps": MANDATE_SEVERANCE_BPS,
		"effects": {
			"interest_bps": {"add": 100, "mul_bps": 10000},
			"fresh_start_cr": {"add": -1000, "mul_bps": 10000},
			"severance_bps": {"add": 0, "mul_bps": MANDATE_SEVERANCE_BPS},
		},
	},
]

static var _data: Dictionary = {}
static var _loaded: bool = false

static func _fallback() -> Dictionary:
	return {
		"skeletons_per_rescue": 1,
		"commissioners": [
			{"id": "enforcement", "cost": 1, "unstable_ratio_bps": 7000},
			{"id": "customs", "cost": 1},
			{"id": "treasury", "cost": 1},
			{"id": "press", "cost": 1},
			{"id": "chair", "cost": 1},
		],
	}

static func _load() -> Dictionary:
	if _loaded:
		return _data
	_loaded = true
	var parsed: Dictionary = CoreUtils.load_json_dict(DEFAULT_PATH)
	var ok: bool = parsed.get("commissioners") is Array and not (parsed.get("commissioners") as Array).is_empty()
	_data = parsed if ok else _fallback()
	return _data

static func _entries() -> Array:
	return _load().get("commissioners", [])

static func ids() -> Array[String]:
	var out: Array[String] = []
	for e in _entries():
		if e is Dictionary and e.get("id") is String:
			out.append(e["id"])
	return out

static func cost(id: String) -> int:
	for e in _entries():
		if e is Dictionary and e.get("id") == id:
			return int(e.get("cost", 0))
	return 0

static func has_favour(profile: MetaProfile, id: String) -> bool:
	return profile != null and id != CHAIR and ids().has(id) and profile.consultants.has(id)

## Customs waives all non-smuggle belt tolls for the full run/corp while retained.
static func customs_waives_all_belt_tolls(profile: MetaProfile) -> bool:
	return has_favour(profile, "customs")

## True when Customs waives the belt toll for a departure (smuggle lanes are never waived).
static func customs_waives_belt_toll(profile: MetaProfile, lane: String = "") -> bool:
	return lane == "" and has_favour(profile, "customs")

static func param(id: String, key: String, default_value: int) -> int:
	for e in _entries():
		if e is Dictionary and e.get("id") == id:
			return int(e.get(key, default_value))
	return default_value

static func skeletons_per_rescue() -> int:
	return int(_load().get("skeletons_per_rescue", 1))

static func can_retain(profile: MetaProfile, id: String) -> Dictionary:
	if not ids().has(id):
		return {"ok": false, "reason": "UNKNOWN_COMMISSIONER"}
	if profile.consultants.has(id):
		return {"ok": false, "reason": "ALREADY_RETAINED"}
	if id == CHAIR:
		for other in ids():
			if other != CHAIR and not profile.consultants.has(other):
				return {"ok": false, "reason": "CHAIR_LAST"}
	if profile.skeletons < cost(id):
		return {"ok": false, "reason": "INSUFFICIENT_SKELETONS"}
	return {"ok": true, "reason": ""}

static func retain(profile: MetaProfile, id: String) -> Dictionary:
	var res: Dictionary = can_retain(profile, id)
	if res["ok"]:
		profile.skeletons -= cost(id)
		profile.consultants.append(id)
	return res

static func capture_pct(profile: MetaProfile) -> int:
	var all: Array[String] = ids()
	var n: int = 0
	for c in profile.consultants:
		if all.has(c):
			n += 1
	return n * 100 / all.size()

static func dissolution_fails(profile: MetaProfile) -> bool:
	for id in ids():
		if not profile.consultants.has(id):
			return false
	return true

## True once the player has unlocked post-win Ascension Mandates (retaining Chair or completing a rescue).
static func mandates_unlocked(profile: MetaProfile) -> bool:
	return profile != null and (profile.consultants.has(CHAIR) or profile.rescues_completed > 0)

static func mandate_ids() -> Array[String]:
	var out: Array[String] = []
	for m in MANDATES:
		out.append(str(m.get("id", "")))
	return out

static func mandate_spec(mandate_id: String) -> Dictionary:
	var norm: String = mandate_id.strip_edges().to_lower()
	for m in MANDATES:
		if str(m.get("id", "")) == norm:
			return m.duplicate(true)
	return {}

static func available_mandates(profile: MetaProfile) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not mandates_unlocked(profile):
		return out
	for m in MANDATES:
		out.append(m.duplicate(true))
	return out

static func mandate_modifiers(mandate_id: String) -> Dictionary:
	var spec: Dictionary = mandate_spec(mandate_id)
	var fx = spec.get("effects", {})
	return (fx as Dictionary).duplicate(true) if fx is Dictionary else {}
