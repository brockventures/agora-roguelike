class_name MetaProfile
extends RefCounted
## Everything that survives a Chapter 11 bankruptcy (#10).
##
## Pure data, no engine state. Patents, unlocks and contracts are opaque string
## ids; #11 (Golden Parachutes) will add to this later. Serialisation is
## defensive: from_dict() accepts arbitrary save data and always yields a valid
## profile (non-arrays become empty, non-strings dropped, duplicates removed,
## negative counts clamped to 0).

const DEFAULT_HULL: String = "HAULER"

var patents: Array[String] = []
var unlocks: Array[String] = []
var contracts: Array[String] = []
var bankruptcies_filed: int = 0
## Golden Parachutes currency (#11), banked when a run ends, spent on perks.
var severance_points: int = 0
## Barons broken (held by a corp when it ended), summed over every corp (Epic 3 task 9).
## Saved only when non-zero, so a profile that never broke one hashes as it always did.
var barons_broken: int = 0
## Sol System Rescue Projects completed (#32). Saved only when non-zero, like barons_broken.
var rescues_completed: int = 0
## Commission cycle (#149): Skeletons earned by rescues, and commissioners on retainer.
## Both saved only when non-empty, like barons_broken, so old profiles hash as before.
var skeletons: int = 0
var consultants: Array[String] = []
## Playable starting chassis unlocked across runs (#235). Saved only when non-empty / non-default
## so existing profiles hash identically. DEFAULT_HULL ("HAULER") is always available.
var unlocked_hulls: Array[String] = []
var selected_hull: String = DEFAULT_HULL
## Runs (corps) finished under this profile, bumped when a corp ends.
var runs_completed: int = 0
## One-time Run-1 Severance floor lift persisted across app restarts (#267).
## Saved only when true so existing profiles hash identically.
var first_run_lift_granted: bool = false

func add_patent(id: String) -> bool:
	return _add(patents, id)

func has_patent(id: String) -> bool:
	return patents.has(id)

func add_unlock(id: String) -> bool:
	return _add(unlocks, id)

func has_unlock(id: String) -> bool:
	return unlocks.has(id)

func add_contract(id: String) -> bool:
	return _add(contracts, id)

func has_contract(id: String) -> bool:
	return contracts.has(id)

func has_hull(hull_id: String) -> bool:
	var norm: String = hull_id.strip_edges().to_upper().replace(" ", "_")
	return norm == DEFAULT_HULL or unlocked_hulls.has(norm)

func unlock_hull(hull_id: String) -> bool:
	var norm: String = hull_id.strip_edges().to_upper().replace(" ", "_")
	if norm.is_empty() or norm == DEFAULT_HULL:
		return false
	return _add(unlocked_hulls, norm)

func select_hull(hull_id: String) -> bool:
	var norm: String = hull_id.strip_edges().to_upper().replace(" ", "_")
	if not has_hull(norm):
		return false
	selected_hull = norm
	return true

## Appends id unless empty or already present. Returns true if it was added.
func _add(list: Array[String], id: String) -> bool:
	if id.is_empty() or list.has(id):
		return false
	list.append(id)
	return true

func to_dict() -> Dictionary:
	var out: Dictionary = {
		"patents": patents.duplicate(),
		"unlocks": unlocks.duplicate(),
		"contracts": contracts.duplicate(),
		"bankruptcies_filed": bankruptcies_filed,
		"severance_points": severance_points,
		"runs_completed": runs_completed,
	}
	if barons_broken > 0:
		out["barons_broken"] = barons_broken
	if rescues_completed > 0:
		out["rescues_completed"] = rescues_completed
	if skeletons > 0:
		out["skeletons"] = skeletons
	if not consultants.is_empty():
		out["consultants"] = consultants.duplicate()
	if not unlocked_hulls.is_empty():
		out["unlocked_hulls"] = unlocked_hulls.duplicate()
	if selected_hull != "" and selected_hull != DEFAULT_HULL:
		out["selected_hull"] = selected_hull
	if first_run_lift_granted:
		out["first_run_lift_granted"] = true
	return out

static func from_dict(d: Dictionary) -> MetaProfile:
	var p := MetaProfile.new()
	p.patents = _sanitise_ids(d.get("patents", []))
	p.unlocks = _sanitise_ids(d.get("unlocks", []))
	p.contracts = _sanitise_ids(d.get("contracts", []))
	var raw = d.get("bankruptcies_filed", 0)
	p.bankruptcies_filed = maxi(0, int(raw)) if (raw is int or raw is float) else 0
	var sp = d.get("severance_points", 0)
	p.severance_points = maxi(0, int(sp)) if (sp is int or sp is float) else 0
	var rc = d.get("runs_completed", 0)
	p.runs_completed = maxi(0, int(rc)) if (rc is int or rc is float) else 0
	var bb = d.get("barons_broken", 0)
	p.barons_broken = maxi(0, int(bb)) if (bb is int or bb is float) else 0
	var rs = d.get("rescues_completed", 0)
	p.rescues_completed = maxi(0, int(rs)) if (rs is int or rs is float) else 0
	var sk = d.get("skeletons", 0)
	p.skeletons = maxi(0, int(sk)) if (sk is int or sk is float) else 0
	p.consultants = _sanitise_ids(d.get("consultants", []))
	var raw_hulls = _sanitise_ids(d.get("unlocked_hulls", []))
	for h in raw_hulls:
		var norm_h: String = h.strip_edges().to_upper().replace(" ", "_")
		if norm_h != "" and norm_h != DEFAULT_HULL and not p.unlocked_hulls.has(norm_h):
			p.unlocked_hulls.append(norm_h)
	var sel_raw: String = str(d.get("selected_hull", DEFAULT_HULL)).strip_edges().to_upper().replace(" ", "_")
	p.selected_hull = sel_raw if p.has_hull(sel_raw) else DEFAULT_HULL
	var frlg = d.get("first_run_lift_granted", false)
	p.first_run_lift_granted = frlg if frlg is bool else false
	return p

static func _sanitise_ids(raw) -> Array[String]:
	var out: Array[String] = []
	if not (raw is Array):
		return out
	for item in raw:
		if item is String and not item.is_empty() and not out.has(item):
			out.append(item)
	return out
