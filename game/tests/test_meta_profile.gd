extends RefCounted
## Tests for MetaProfile (PR 1 of #10).

func test_defaults_empty() -> String:
	var p := MetaProfile.new()
	if not p.patents.is_empty() or not p.unlocks.is_empty() or not p.contracts.is_empty():
		return "lists should start empty"
	if p.bankruptcies_filed != 0:
		return "bankruptcies_filed should start 0"
	return "ok"

func test_add_and_has_helpers() -> String:
	var p := MetaProfile.new()
	if not p.add_patent("hull_a") or not p.add_unlock("u1") or not p.add_contract("c1"):
		return "first add should return true"
	if p.add_patent("hull_a"):
		return "duplicate add should return false"
	if p.add_patent(""):
		return "empty id should be rejected"
	if p.patents.size() != 1:
		return "duplicate/empty must not grow list"
	if not p.has_patent("hull_a") or not p.has_unlock("u1") or not p.has_contract("c1"):
		return "has_* should find added ids"
	if p.has_patent("nope") or p.has_unlock("hull_a") or p.has_contract("u1"):
		return "has_* false positives (lists must be independent)"
	return "ok"

func test_roundtrip() -> String:
	var p := MetaProfile.new()
	p.add_patent("a")
	p.add_patent("b")
	p.add_unlock("u")
	p.add_contract("c")
	p.bankruptcies_filed = 3
	var q := MetaProfile.from_dict(p.to_dict())
	if q.patents != p.patents or q.unlocks != p.unlocks or q.contracts != p.contracts:
		return "lists did not roundtrip"
	if q.bankruptcies_filed != 3:
		return "count did not roundtrip"
	if q.to_dict() != p.to_dict():
		return "to_dict not stable across roundtrip"
	return "ok"

func test_to_dict_is_a_copy() -> String:
	var p := MetaProfile.new()
	p.add_patent("a")
	var d := p.to_dict()
	d["patents"].append("zzz")
	if p.patents.size() != 1:
		return "to_dict leaked internal array"
	return "ok"

func test_from_dict_sanitises() -> String:
	var q := MetaProfile.from_dict({
		"patents": "not-an-array",
		"unlocks": ["a", "a", "b", 5, null, "", "b"],
		"contracts": {"x": 1},
		"bankruptcies_filed": -4,
	})
	if not q.patents.is_empty():
		return "non-array patents should become empty"
	if q.unlocks != ["a", "b"]:
		return "unlocks should dedupe and drop non-strings, got %s" % str(q.unlocks)
	if not q.contracts.is_empty():
		return "dict contracts should become empty"
	if q.bankruptcies_filed != 0:
		return "negative count should clamp to 0"
	return "ok"

func test_from_dict_bad_count_types_and_missing_keys() -> String:
	if MetaProfile.from_dict({"bankruptcies_filed": "7"}).bankruptcies_filed != 0:
		return "string count should become 0"
	if MetaProfile.from_dict({"bankruptcies_filed": 2.0}).bankruptcies_filed != 2:
		return "float count should coerce to int"
	var q := MetaProfile.from_dict({})
	if q.bankruptcies_filed != 0 or not q.patents.is_empty():
		return "empty dict should yield default profile"
	return "ok"

func test_skeletons_and_consultants_roundtrip() -> String:
	var p := MetaProfile.new()
	p.skeletons = 2
	p.consultants = ["press"]
	var d: Dictionary = p.to_dict()
	if int(d["skeletons"]) != 2 or d["consultants"] != ["press"]:
		return "saved keys wrong: %s" % str(d)
	var q := MetaProfile.from_dict(JSON.parse_string(JSON.stringify(d)))
	if q.skeletons != 2 or q.consultants != ["press"]:
		return "round trip lost data: %d %s" % [q.skeletons, str(q.consultants)]
	return "ok"

func test_default_profile_omits_commission_keys() -> String:
	var d: Dictionary = MetaProfile.new().to_dict()
	if d.has("skeletons") or d.has("consultants"):
		return "default profile must not save commission keys"
	return "ok"

func test_from_dict_sanitises_commission_fields() -> String:
	if MetaProfile.from_dict({"skeletons": -3}).skeletons != 0:
		return "negative skeletons should clamp to 0"
	if MetaProfile.from_dict({"skeletons": "x"}).skeletons != 0:
		return "non-number skeletons should become 0"
	var q := MetaProfile.from_dict({"consultants": [1, "", "press", "press"]})
	if q.consultants != ["press"]:
		return "consultants should sanitise to [press], got %s" % str(q.consultants)
	return "ok"

func test_first_run_lift_granted_roundtrip_and_restart_guard() -> String:
	var p := MetaProfile.new()
	if p.first_run_lift_granted:
		return "first_run_lift_granted should default to false"
	if p.to_dict().has("first_run_lift_granted"):
		return "default profile must omit first_run_lift_granted"
	# Backward compatibility: missing key and hostile non-bool types default to false.
	if MetaProfile.from_dict({}).first_run_lift_granted:
		return "missing key must default to false"
	for bad in ["true", 1, null, []]:
		if MetaProfile.from_dict({"first_run_lift_granted": bad}).first_run_lift_granted:
			return "hostile first_run_lift_granted value %s must become false" % str(bad)
	# First Onboarding instance grants lift and persists flag on profile.
	var ob1 := Onboarding.new(AccessibilitySettings.new())
	var lift1: int = ob1.apply_first_run_severance_lift(p, 40)
	if lift1 != 60 or not p.first_run_lift_granted or p.severance_points != 60:
		return "expected lift 60 and flag true: lift=%d flag=%s sp=%d" % [lift1, str(p.first_run_lift_granted), p.severance_points]
	var saved: Dictionary = JSON.parse_string(JSON.stringify(p.to_dict()))
	if not bool(saved.get("first_run_lift_granted", false)):
		return "to_dict missing first_run_lift_granted=true: %s" % str(saved)
	var p2 := MetaProfile.from_dict(saved)
	if not p2.first_run_lift_granted:
		return "from_dict lost first_run_lift_granted"
	# Simulated app restart: fresh Onboarding on Run 1 must not double-grant.
	var ob2 := Onboarding.new(AccessibilitySettings.new())
	var lift2: int = ob2.apply_first_run_severance_lift(p2, 20)
	if lift2 != 0 or p2.severance_points != 60:
		return "fresh Onboarding after restart double-granted lift: lift=%d sp=%d" % [lift2, p2.severance_points]
	return "ok"
