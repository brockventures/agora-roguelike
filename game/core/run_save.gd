class_name RunSave
extends RefCounted
## Complete run state as one JSON-safe Dictionary, plus a stable hash of it (#35).
##
## Composed from the components' own to_dict()/from_dict():
##   controller  RunController (ledger CR, cargo, ships, sim clock, doomsday
##               clock, profile copy, perk modifiers, bankruptcy bookkeeping)
##   market      StationMarket (every resting order book)
##   crisis      CrisisDeck (#12): active crises with their expiry rounds, the
##               unacknowledged list, and the deck's Bags/draw counters. Present
##               only when the controller carries a deck.
##   world       Barons (Epic 3): every baron's state. Present only when the
##               controller carries a world, so a run without barons hashes as before.
##   rescue      RescueProject (#32): the Sol System Rescue Project. Present only when the
##               controller carries one, so a run that never opens it hashes as before.
##   policies    PolicyState (#160): the run-only corporate policies. Present only once the
##               first pick has been granted, so a run before that hashes as before.
##   contracts   Contracts (#216): timed station-to-station delivery contracts. Present only when
##               non-empty, so a run without contracts hashes as before.
##   upgrades    Upgrades (#214): fitted mid-run ship upgrades. Present only when
##               non-empty, so a run without upgrades hashes as before.
##   bags        Bags (streak counters, drawn/remaining marbles, forced queue),
##               so bad-luck protection is never wiped by a save/load cycle
##
## state_hash() hashes the canonical JSON form of that Dictionary. It is what
## seeded replays compare, so it must not depend on Dictionary insertion order
## or on whether a number passed through JSON (ints come back as floats).


static func capture(controller: RunController, market: StationMarket, bags: Bags) -> Dictionary:
	var out: Dictionary = {
		"controller": controller.to_dict(),
		"market": market.to_dict() if market != null else {},
		"bags": bags.to_dict() if bags != null else {},
	}
	if controller.crisis_deck != null:
		out["crisis"] = controller.crisis_deck.to_dict()
	if controller.world != null:
		out["world"] = controller.world.to_dict()
	if controller.rescue != null:
		out["rescue"] = controller.rescue.to_dict()
	# #160: only once something has been granted, so a run before its first grant hashes exactly
	# as it does with no policies attached.
	if controller.policies != null and controller.policies.has_granted():
		out["policies"] = controller.policies.to_dict()
	# #216: omit contracts when null or empty so existing saves and replay goldens hash as before.
	if controller.contracts != null and controller.contracts.has_any():
		out["contracts"] = controller.contracts.to_dict()
	# #214/#222: omit upgrades when null or empty so bare runs keep identical golden hashes.
	if controller.upgrades != null and controller.upgrades.has_any():
		out["upgrades"] = controller.upgrades.to_dict()
	return out


## Rebuilds the objects from capture() output (directly or via JSON).
## Returns {"ok", "error", "controller", "market", "bags"}.
static func restore(data: Dictionary) -> Dictionary:
	for key in ["controller", "market", "bags"]:
		if not (data.get(key, null) is Dictionary):
			return {"ok": false, "error": "corrupt: missing '%s'" % key}
	var bags := Bags.new()
	bags.from_dict(data["bags"])
	var rc: RunController = RunController.from_dict(data["controller"])
	rc._restored_from_save = true
	var mkt: StationMarket = StationMarket.from_dict(data["market"])
	var cd = data.get("crisis", null)
	if cd is Dictionary:
		rc.crisis_deck = CrisisDeck.from_dict(cd)
		# Books were saved already shaped by the active crises: restore the
		# modifiers without reseeding them.
		mkt.crisis_mods = rc.crisis_deck.market_mods()
	var wd = data.get("world", null)
	if wd is Dictionary:
		rc.world = Barons.from_dict(wd)
		# Like crisis_mods: the saved books are already made by their barons, so
		# wire the world in without reseeding.
		mkt.world = rc.world
	var rd = data.get("rescue", null)
	if rd is Dictionary:
		rc.rescue = RescueProject.from_dict(rd)
	var pol = data.get("policies", null)
	if pol is Dictionary:
		rc.policies = PolicyState.from_dict(pol)
		rc._refresh_modifiers()  # the picks stack over the perk base, which from_dict rebuilt
	var kd = data.get("contracts", null)
	if kd is Dictionary:
		rc.contracts = Contracts.from_dict(kd)
	var ud = data.get("upgrades", null)
	if ud is Dictionary:
		rc.upgrades = Upgrades.from_dict(ud)
		# controller.cargo_capacity already includes the upgrade bonus when captured; ensure
		# legacy/partial saves carry at least base + bonus without double-counting across loads.
		var cap_bonus: int = rc.upgrades.cargo_bonus()
		if cap_bonus > 0:
			var base_hold: int = int(rc.hull_spec().get("hold", RunController.DEFAULT_CARGO_CAPACITY))
			var min_cap: int = base_hold + cap_bonus
			if rc.cargo_capacity < min_cap:
				rc.cargo_capacity = min_cap
	# The world's mods include the open project's site embargo, so they are rebuilt only now.
	if rc.world != null:
		mkt.world_mods = rc.world_mods()
	# Barons.rent_bonus_bps is derived, never saved: rebuild it from the project and the holdings.
	rc.sync_rent_bonus()
	return {
		"ok": true,
		"error": "",
		"controller": rc,
		"market": mkt,
		"bags": bags,
	}


static func state_hash(controller: RunController, market: StationMarket, bags: Bags) -> String:
	return hash_dict(capture(controller, market, bags))


static func hash_dict(d: Dictionary) -> String:
	return canonical(d).sha256_text()


## Deterministic text form: sorted dictionary keys, integral floats written as
## ints (so 5 and 5.0 hash alike), no whitespace.
static func canonical(v: Variant) -> String:
	match typeof(v):
		TYPE_DICTIONARY:
			var keys: Array = (v as Dictionary).keys()
			keys.sort_custom(func(a, b): return str(a) < str(b))
			var parts: PackedStringArray = []
			for k in keys:
				parts.append("%s:%s" % [JSON.stringify(str(k)), canonical(v[k])])
			return "{" + ",".join(parts) + "}"
		TYPE_ARRAY:
			var items: PackedStringArray = []
			for e in v:
				items.append(canonical(e))
			return "[" + ",".join(items) + "]"
		TYPE_FLOAT:
			var f: float = v
			if is_finite(f) and f == floorf(f) and absf(f) < 9.0e15:
				return str(int(f))
			return str(f)
		TYPE_STRING, TYPE_STRING_NAME:
			return JSON.stringify(str(v))
		TYPE_NIL:
			return "null"
		TYPE_BOOL, TYPE_INT:
			return str(v)
		_:
			return JSON.stringify(str(v))
