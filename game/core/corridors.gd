class_name Corridors
extends RefCounted
## Rated piracy and hazard corridors (#139), the system that gives the
## `black_market_corridors` perk (piracy_odds_bps x0.8) and the hazard odds factor a live
## effect. Pure functions over data/corridors.json; nothing here is saved.
##
## Every lane carries two ratings in bps (10000 = x1.0): `piracy_bps` multiplies the raid
## odds Piracy.chance already computes (belt 0.15, inner 0.04, hot station, hold value) and
## `hazard_bps` multiplies the base delay and loss odds of Hazards. An orbital alignment
## window on the lane multiplies the hazard again by `hazard.aligned_bps`. The perks ride on
## top: rc.piracy_odds_bps() and rc.hazard_odds_bps(). Lanes are listed once and apply in
## both directions ("earth:luna" is also luna to earth).
##
## A smuggle lane (data `smuggle_lanes`) is a second way between two stations, picked as
## its own entry in the LT/RT station list. It runs the belt route's rounds and fuel, skips
## the belt toll (`toll_cr`, 0) and carries its own, higher ratings. Its raid odds start from
## the belt base because it still crosses the belt.
##
## Rolls happen once per departure, in Barons.react_to_departure, each from a source seeded
## by (run seed, round) alone, so they are a pure function of the run and replay exactly:
##   raid:   hash32("rival-raid-<run_seed>-<round>")      (the bounty raid's stream, #134)
##   hazard: hash32("corridor-hazard-<run_seed>-<round>")
## The lethal guard (Barons.lethal_headroom) bounds what either may take from the player.
## Every number is a placeholder (see the data file).

const PATH := "res://data/corridors.json"
const BPS: int = 10000

static var _data: Dictionary = {}
## When true (set transiently by M0Loop._on_transit_departed for interactive play),
## Corridors.raid() stores the pending demand in `last_pending_raid` instead of
## silently auto-settling it. False by default so bots, replays and tests stay deterministic.
static var interactive_mode: bool = false
static var last_pending_raid: Dictionary = {}


static func data() -> Dictionary:
	if _data.is_empty():
		_data = CoreUtils.load_json_dict(PATH)
	return _data


static func pair_key(a: String, b: String) -> String:
	var x: String = a.to_lower().strip_edges()
	var y: String = b.to_lower().strip_edges()
	return "%s:%s" % ([x, y] if x < y else [y, x])


static func min_hold_value() -> int:
	return int((data().get("piracy", {}) as Dictionary).get("min_hold_value", 0))


## The smuggle lane named `lane_id` if it joins origin and dest, else {}. The result is the
## data row plus its `id`.
static func smuggle_lane(origin: String, dest: String, lane_id: String) -> Dictionary:
	var lanes: Dictionary = data().get("smuggle_lanes", {})
	if lane_id == "" or not lanes.has(lane_id):
		return {}
	var row: Dictionary = lanes[lane_id]
	if pair_key(str(row["a"]), str(row["b"])) != pair_key(origin, dest):
		return {}
	var out: Dictionary = row.duplicate()
	out["id"] = lane_id
	return out


## The smuggle lane ids that leave `origin` for `dest`, sorted ([] for most pairs).
static func smuggle_lanes_between(origin: String, dest: String) -> Array:
	var out: Array = []
	var ids: Array = (data().get("smuggle_lanes", {}) as Dictionary).keys()
	ids.sort()
	for id in ids:
		if not smuggle_lane(origin, dest, str(id)).is_empty():
			out.append(str(id))
	return out


## Ratings of a lane in bps: {piracy_bps, hazard_bps, belt, smuggle, toll_free}. `belt` says
## the lane crosses the belt (raid odds start from the belt base). An unrated lane is x1.0.
static func rating(origin: String, dest: String, lane_id: String = "") -> Dictionary:
	var sm: Dictionary = smuggle_lane(origin, dest, lane_id)
	if not sm.is_empty():
		return {"piracy_bps": int(sm["piracy_bps"]), "hazard_bps": int(sm["hazard_bps"]), "belt": true, "smuggle": true, "toll_free": true}
	var row: Dictionary = (data().get("lanes", {}) as Dictionary).get(pair_key(origin, dest), {})
	return {"piracy_bps": int(row.get("piracy_bps", BPS)), "hazard_bps": int(row.get("hazard_bps", BPS)),
		"belt": Transit.route_key(origin, dest) in Transit.BELT_ROUTES, "smuggle": false, "toll_free": false}


## The hazard factor of a lane in bps for this round: its rating, cut by an open alignment window.
static func hazard_factor_bps(origin: String, dest: String, lane_id: String, round_num: int) -> int:
	var f: int = int(rating(origin, dest, lane_id)["hazard_bps"])
	var r = Transit.get_route(origin, dest, round_num)
	if r is Dictionary and bool((r as Dictionary).get("is_aligned", false)):
		f = f * int((data().get("hazard", {}) as Dictionary).get("aligned_bps", BPS)) / BPS
	return f


## The perk-adjusted odds_bps handed to Piracy.chance / roll_departure.
static func piracy_odds_bps(rc: RunController, origin: String, dest: String, lane_id: String = "") -> int:
	return rc.piracy_odds_bps() * int(rating(origin, dest, lane_id)["piracy_bps"]) / BPS


## Returns the run's persistent Bags deck for corridor piracy and hazard rolls so
## anti-streak marble-bag protection works across departures (#139, #228).
static func bags_for(rc: RunController) -> Bags:
	if rc == null:
		return null
	if rc.corridor_bags == null:
		rc.corridor_bags = Bags.new("corridors", null, rc.run_seed)
	return rc.corridor_bags


## A Piracy desk carrying the world's privateer contracts and seeded for the roll.
## `use_persistent_bags` is true for live rolls (`raid()`) and false for read-only `quote()`.
static func _desk(w: Barons, rc: RunController, round_num: int, use_persistent_bags: bool = false) -> Piracy:
	var p_bags: Bags = bags_for(rc) if use_persistent_bags else null
	var desk := Piracy.new(true, null, p_bags, StableHash.hash32("rival-raid-%d-%d" % [rc.run_seed, round_num / Piracy.HOT_EVERY]), Piracy.CORRIDOR_VALUE_REF)
	if w != null:
		desk.load_privateer_contracts(w.desk().privateer_contracts())
	return desk


## The player's most valuable commodity aboard and the whole hold's value, commodities in sorted
## order, the first of equal value winning.
static func hold_value(rc: RunController) -> Dictionary:
	var keys: Array = rc.cargo.keys()
	keys.sort()
	var best: String = ""
	var best_v: int = 0
	var total: int = 0
	for c in keys:
		var v: int = Piracy.cargo_value(str(c), int(rc.cargo[c]))
		total += v
		if v > best_v:
			best_v = v
			best = str(c)
	return {"commodity": best, "value": total}


## What the route card shows for a lane, after perks and for the hold aboard now:
## {piracy_bps (the raid chance, 0..10000), delay_bps, loss_bps, hazard_bps (a storm delay or a
## hull breach, either), aligned, smuggle, toll_free, perk (true when black_market_corridors
## lowers the odds), perk_bps}.
static func quote(rc: RunController, origin: String, dest: String, lane_id: String = "", escort: bool = false) -> Dictionary:
	var round_num: int = rc.get_current_round()
	var rate: Dictionary = rating(origin, dest, lane_id)
	var hold: Dictionary = hold_value(rc)
	var w: Barons = rc.world
	var desk: Piracy = _desk(w, rc, round_num)
	var floor_v: int = min_hold_value()
	# Base piracy rolls from min_hold_value() (500 CR). A bounty is secret until it is traced
	# (the sidebar shows it only then): the card prices the +0.15 bonus in only once traced and
	# only when hold value reaches bounty_min (raid_min_value). The roll itself always stacks it
	# above bounty_min.
	var contract: Dictionary = w.bounty_on_player(round_num) if w != null else {}
	var bounty_floor: int = maxi(floor_v, int(Rivals.settings(w)["raid_min_value"])) if w != null else floor_v
	var priv: bool = not contract.is_empty() and int(contract.get("traced", 0)) > 0 and int(hold["value"]) >= bounty_floor
	var piracy_bps: int = 0
	if int(hold["value"]) >= floor_v and int(hold["value"]) > 0:
		var c: Dictionary = desk.chance(StationMarket.PLAYER_ID, origin, dest, bool(rate["belt"]), str(hold["commodity"]), int(rc.cargo.get(str(hold["commodity"]), 0)), escort, round_num,
			int(hold["value"]), not priv, 1.0, 0, 1.0, 0, false, "", piracy_odds_bps(rc, origin, dest, lane_id))
		piracy_bps = int(roundf(float(c["odds"]) * float(BPS)))
	var hz: Hazards = _hazards(rc, round_num)
	var f: float = float(hazard_factor_bps(origin, dest, lane_id, round_num)) / float(BPS)
	var d_odds_bps: int = rc.delay_odds_bps()
	var l_odds_bps: int = rc.hazard_odds_bps()
	var d_factor: float = f if d_odds_bps == l_odds_bps else f * (float(d_odds_bps) / float(BPS))
	var l_factor: float = f if d_odds_bps == l_odds_bps else f * (float(l_odds_bps) / float(BPS))
	var shared_odds_bps: int = l_odds_bps if d_odds_bps == l_odds_bps else BPS
	var hq: Dictionary = hz.quote(d_factor, l_factor, rc.hazard_loss_size_factor(), "", null, shared_odds_bps)
	var r = Transit.get_route(origin, dest, round_num)
	var delay_bps: int = int(roundf(float(hq["p_delay"]) * float(BPS)))
	var loss_bps: int = int(roundf(float(hq["p_loss"]) * float(BPS)))
	return {
		"piracy_bps": piracy_bps,
		"delay_bps": delay_bps,
		"loss_bps": loss_bps,
		"hazard_bps": BPS - (BPS - delay_bps) * (BPS - loss_bps) / BPS,
		"aligned": r is Dictionary and bool((r as Dictionary).get("is_aligned", false)),
		"smuggle": bool(rate["smuggle"]),
		"toll_free": bool(rate["toll_free"]),
		"perk": rc.piracy_odds_bps() < BPS,
		"perk_bps": rc.piracy_odds_bps(),
	}


static func _hazards(rc: RunController, round_num: int, use_persistent_bags: bool = false) -> Hazards:
	var d: Dictionary = data().get("hazard", {})
	var seed_v: int = StableHash.hash32("corridor-hazard-%d-%d" % [rc.run_seed, round_num])
	var p_bags: Bags = bags_for(rc) if use_persistent_bags else null
	return Hazards.new([float(int(d.get("delay_bps", 0))) / float(BPS), float(int(d.get("loss_bps", 0))) / float(BPS)], null, p_bags, seed_v)


## Takes `want` units from the hold, dearest commodity first (ties by id), stopping early
## when the liquidation value taken would exceed `headroom` (the lethal guard). Returns a
## Dictionary mapping each stripped commodity id to the units taken. Mutates rc.cargo.
static func _strip_breakdown(rc: RunController, want: int, headroom: int) -> Dictionary:
	var left: int = want
	var budget: int = headroom
	var stripped: Dictionary = {}
	var order: Array = rc.cargo.keys()
	order.sort_custom(func(a, b) -> bool:
		var va: int = Piracy.cargo_value(str(a), int(rc.cargo[a]))
		var vb: int = Piracy.cargo_value(str(b), int(rc.cargo[b]))
		return str(a) < str(b) if va == vb else va > vb)
	var haircut: int = rc.haircut_bps()
	for c in order:
		var have: int = int(rc.cargo[c])
		var n: int = 0
		while n < mini(left, have):
			# The exact change in this line's liquidation value (Chapter11.assess marks each line).
			var line_now: int = Piracy.cargo_value(str(c), have - n) * haircut / BPS
			var line_next: int = Piracy.cargo_value(str(c), have - n - 1) * haircut / BPS
			var cost: int = line_now - line_next
			if cost > budget:
				break
			budget -= cost
			n += 1
		if n <= 0:
			continue
		rc.cargo[c] = have - n
		if int(rc.cargo[c]) <= 0:
			rc.cargo.erase(c)
		var c_key: String = str(c)
		stripped[c_key] = int(stripped.get(c_key, 0)) + n
		left -= n
		if left <= 0:
			break
	return stripped


## Takes `want` units from the hold, dearest commodity first (ties by id), stopping early
## when the liquidation value taken would exceed `headroom` (the lethal guard). Returns the
## units taken. Mutates rc.cargo.
static func _strip(rc: RunController, want: int, headroom: int) -> int:
	var taken: int = 0
	var stripped: Dictionary = _strip_breakdown(rc, want, headroom)
	for c in stripped:
		taken += int(stripped[c])
	return taken


## The departure's raid. Rolls Piracy.roll_departure on every departure with a hold worth at
## least the base floor (`piracy.min_hold_value`), on this lane's rated odds (perks included).
## A standing bounty stacks its +0.15 privateer bonus only when the hold is worth at least
## `bounty_min` (`raid_min_value`), preventing 0% immunity for holds between `min_hold_value` and
## `bounty_min`. The demand is auto-settled: pay the ransom when the player holds it and paying
## leaves the corp solvent, else surrender cargo; both are clamped by the lethal guard so a raid
## never pushes the corp into Chapter 11 on its own. Contract raid counts, traces and sponsor
## fines are written back to the world's desk.
## Emits {kind: "rival_raid" (sponsored) or "corridor_raid", fleet, choice, ransom, qty_taken,
## commodity, value, station, clamped}.
static func raid(w: Barons, rc: RunController, info: Dictionary, round_num: int, bounty_min: int, events: Array) -> void:
	var origin: String = str(info.get("origin", ""))
	var dest: String = str(info.get("destination", ""))
	var lane_id: String = str(info.get("lane", ""))
	var floor_v: int = min_hold_value()
	var hold: Dictionary = hold_value(rc)
	var value: int = int(hold["value"])
	if value <= 0 or value < floor_v:
		return
	var bounty_row: Dictionary = w.bounty_on_player(round_num)
	var apply_bounty: bool = not bounty_row.is_empty() and value >= maxi(floor_v, bounty_min)
	var was_traced: bool = apply_bounty and int(bounty_row.get("traced", 0)) > 0
	var rate: Dictionary = rating(origin, dest, lane_id)
	var sp: RivalFleet = w.rival(str(bounty_row.get("sponsor", ""))) if apply_bounty else null
	var desk: Piracy = _desk(w if apply_bounty else null, rc, round_num, true)
	var com: String = str(hold["commodity"])
	var escort: bool = bool(info.get("escort", false))
	var tid: String = "raid-%d-%s-%s" % [round_num, origin, dest]
	var res = desk.roll_departure(tid, StationMarket.PLAYER_ID, origin, dest, bool(rate["belt"]), com, int(rc.cargo.get(com, 0)), escort, round_num,
		"", value, rc.get_total_cargo(), 1.0, 0, 1.0, 0, false, sp.cr if sp != null else null, 1.0, "", piracy_odds_bps(rc, origin, dest, lane_id))
	if apply_bounty:
		w.desk().load_privateer_contracts(desk.privateer_contracts())
	if not (res is Dictionary) or not bool(res.get("raided", false)):
		return
	var demand: Dictionary = res["demand"]
	var head: int = w.lethal_headroom(rc)
	var ransom: int = int(demand["ransom"])
	# Ryan's rule (#32 design 8): a raid on a hold carrying the open Rescue phase's goods is
	# random, not the player's choice, so it settles as ransom only, never a seizure. The ransom
	# is floored at the CR held (and at the lethal headroom). A raid after the player earned
	# heat is a consequence and keeps the full loss.
	var ransom_only: bool = rc.rescue != null and rc.rescue.hold_carries_project_goods(rc) and Heat.total(w) == 0
	if ransom_only:
		demand["ransom"] = mini(ransom, mini(rc.cr, head))
	var pending: Dictionary = {
		"desk": desk,
		"demand": demand,
		"transit_id": tid,
		"origin": origin,
		"destination": dest,
		"lane": lane_id,
		"commodity": com,
		"value": value,
		"sponsor": str(demand.get("sponsor", "")) if demand.get("sponsor") != null else "",
		"apply_bounty": apply_bounty,
		"was_traced": was_traced,
		"bounty_expires_round": int(bounty_row.get("expires_round", round_num)) if apply_bounty else round_num,
		"round_num": round_num,
		"ransom_only": ransom_only,
		"escorted": escort,
	}
	if interactive_mode:
		last_pending_raid = pending
		return
	# Headless/bot deterministic fallback: pay when solvent & affordable, else surrender.
	var choice: String = "pay" if (ransom_only or (rc.cr >= ransom and ransom <= head)) else "surrender"
	settle_pending_raid(w, rc, pending, choice, events)


## Settles a pending raid demand (used by both interactive OVERLAY_PIRACY and the headless fallback).
## Applies the lethal guard to CR payments, cargo seizures, and fight loss delays.
static func settle_pending_raid(w: Barons, rc: RunController, pending: Dictionary, choice_str: String, events: Array = []) -> Dictionary:
	if rc == null or pending.is_empty():
		return {"ok": false, "reason": "NO_PENDING_RAID"}
	var desk: Piracy = pending.get("desk") as Piracy
	if desk == null:
		return {"ok": false, "reason": "NO_DESK"}
	var choice: String = choice_str.strip_edges().to_lower()
	var demand: Dictionary = pending.get("demand", {})
	var ransom_only: bool = bool(pending.get("ransom_only", false))
	if ransom_only and choice != "pay":
		return {"ok": false, "reason": "RANSOM_ONLY"}
	var head: int = w.lethal_headroom(rc) if w != null else maxi(0, rc.cr)
	var ransom: int = int(demand.get("ransom", 0))
	if choice == "pay" and (rc.cr < ransom or (not ransom_only and ransom > head)):
		return {"ok": false, "reason": "INSUFFICIENT_CR"}
	var tid: String = str(pending.get("transit_id", ""))
	var out: Dictionary = desk.respond(StationMarket.PLAYER_ID, tid, choice, rc.cr)
	if str(out.get("kind", "")) != "piracy_respond_ok":
		var payload: Dictionary = out.get("payload", {})
		return {"ok": false, "reason": str(payload.get("reason", "REJECTED"))}
	var row: Dictionary = out.get("payload", {})
	var paid: int = mini(int(row.get("cr_taken", 0)), maxi(0, rc.cr))
	rc.cr -= paid
	var orig_want: int = int(row.get("qty_taken", 0))
	var want: int = orig_want
	var escort_mitigated: int = 0
	var escort_wear: int = 0
	if want > 0 and rc.has_active_escort_wingman():
		want = maxi(0, orig_want * rc.wingman_raid_loss_bps() / BPS)
		escort_mitigated = maxi(0, orig_want - want)
		escort_wear = rc.absorb_escort_wear()
	var val_before: int = int(hold_value(rc)["value"]) if want > 0 else 0
	var stripped: Dictionary = _strip_breakdown(rc, want, head) if want > 0 else {}
	var taken: int = 0
	for c in stripped:
		taken += int(stripped[c])
	var lost_val: int = maxi(0, val_before - int(hold_value(rc)["value"])) if taken > 0 else 0
	var ins_payout: int = 0
	if (choice == "surrender" or choice == "fight") and taken > 0 and not rc.transit.is_empty() and bool(rc.transit.get("insured", false)):
		ins_payout = Hazards.insurance_payout(lost_val)
		if ins_payout > 0:
			rc.cr += ins_payout
			rc.transit["insurance_payout"] = int(rc.transit.get("insurance_payout", 0)) + ins_payout
	var delay: int = maxi(0, int(row.get("delay", 0)))
	if delay > 0 and not rc.transit.is_empty():
		rc.transit["arrive_tick"] = int(rc.transit["arrive_tick"]) + delay * rc.ticks_per_round
		rc.transit["delay_rounds"] = int(rc.transit.get("delay_rounds", 0)) + delay
	var sponsor: String = str(pending.get("sponsor", ""))
	if sponsor != "" and w != null:
		if bool(pending.get("apply_bounty", false)):
			w.desk().load_privateer_contracts(desk.privateer_contracts())
		var f: RivalFleet = w.rival(sponsor)
		if f != null and int(demand.get("fine", 0)) > 0:
			f.cr = maxi(0, f.cr - int(demand["fine"]))
	var origin: String = str(pending.get("origin", ""))
	var com: String = str(pending.get("commodity", ""))
	var value: int = int(pending.get("value", 0))
	var was_traced: bool = bool(pending.get("was_traced", false))
	var round_num: int = int(pending.get("round_num", rc.get_current_round()))
	var fenced_lot_id: String = ""
	var fenced_lot_ids: Array[String] = []
	if taken > 0 and str(row.get("fenced_at", "")) == Piracy.FENCE_STATION:
		var fence_desk := Piracy.new(true)
		fence_desk.load_fenced_lots(rc.fenced_lots)
		var lot_src: String = "surrender" if choice == "surrender" else "fight_loss"
		var stripped_keys: Array = stripped.keys()
		stripped_keys.sort()
		var dest: String = str(pending.get("destination", ""))
		for sk in stripped_keys:
			var s_com: String = str(sk)
			var s_qty: int = int(stripped[sk])
			if s_qty <= 0:
				continue
			var lot_tid: String = tid if (stripped_keys.size() == 1 or tid.is_empty()) else ("%s-%s" % [tid, s_com.to_lower()])
			var recorded: Dictionary = fence_desk.record_fenced_lot(lot_tid, s_com, s_qty, round_num, lot_src, origin, dest)
			var rec_id: String = str(recorded.get("lot_id", ""))
			if not rec_id.is_empty():
				fenced_lot_ids.append(rec_id)
		rc.fenced_lots = fence_desk.export_fenced_lots()
		if not fenced_lot_ids.is_empty():
			fenced_lot_id = fenced_lot_ids[0]
	var ev: Dictionary = {
		"kind": "rival_raid" if sponsor != "" else "corridor_raid",
		"fleet": sponsor,
		"choice": str(row.get("choice", choice)),
		"status": str(row.get("status", "")),
		"ransom": paid,
		"qty_taken": taken,
		"delay": delay,
		"commodity": com,
		"value": value,
		"station": origin,
		"clamped": taken < want,
	}
	if escort_mitigated > 0:
		ev["escort_loss_mitigated"] = escort_mitigated
	if escort_wear > 0:
		ev["escort_wear_absorbed"] = escort_wear
	if ins_payout > 0:
		ev["insurance_payout"] = ins_payout
	if not fenced_lot_id.is_empty():
		ev["fenced_at"] = Piracy.FENCE_STATION
		ev["fenced_lot_id"] = fenced_lot_id
		if fenced_lot_ids.size() > 1:
			ev["fenced_lot_ids"] = fenced_lot_ids
	if sponsor != "":
		var traced_now: int = int(demand.get("traced", 0))
		ev["traced"] = 1 if (was_traced or traced_now > 0) else 0
		if traced_now > 0 and not was_traced:
			ev["rounds"] = maxi(0, int(pending.get("bounty_expires_round", round_num)) - round_num)
	if ransom_only:
		ev["ransom_only"] = true  # absent otherwise, so a raid with no project reads as before
	events.append(ev)
	return {
		"ok": true,
		"event": ev,
		"status": str(row.get("status", "")),
		"choice": str(row.get("choice", choice)),
		"cr_taken": paid,
		"qty_taken": taken,
		"delay": delay,
		"clamped": taken < want,
		"escort_loss_mitigated": escort_mitigated,
		"escort_wear_absorbed": escort_wear,
		"insurance_payout": ins_payout,
		"fenced_lot_id": fenced_lot_id,
	}


## The departure's hazards (a storm delay, a hull breach), on this lane's rated odds with an
## open alignment window and the hazard perk applied. Needs a voyage under way (the delay
## pushes its arrival back); with none it does nothing. The loss is clamped by the lethal guard
## and the delay is recorded on the voyage as `delay_rounds` (absent when 0, so a clear
## departure saves exactly as before). Emits {kind: "corridor_hazard", delay, lost, requested,
## commodity, origin, destination}.
static func hazard(w: Barons, rc: RunController, info: Dictionary, round_num: int, events: Array) -> void:
	if rc.transit.is_empty():
		return
	var origin: String = str(info.get("origin", ""))
	var dest: String = str(info.get("destination", ""))
	var lane_id: String = str(info.get("lane", ""))
	var hz: Hazards = _hazards(rc, round_num, true)
	var f: float = float(hazard_factor_bps(origin, dest, lane_id, round_num)) / float(BPS)
	var d_odds_bps: int = rc.delay_odds_bps()
	var l_odds_bps: int = rc.hazard_odds_bps()
	var d_factor: float = f if d_odds_bps == l_odds_bps else f * (float(d_odds_bps) / float(BPS))
	var l_factor: float = f if d_odds_bps == l_odds_bps else f * (float(l_odds_bps) / float(BPS))
	var shared_odds_bps: int = l_odds_bps if d_odds_bps == l_odds_bps else BPS
	var hold: Dictionary = hold_value(rc)
	var res: Dictionary = hz.roll(rc.get_total_cargo(), d_factor, l_factor, rc.hazard_loss_size_factor(), StationMarket.PLAYER_ID, null, shared_odds_bps)
	var delay: int = int(res["delay"])
	var lost: int = int(res["lost"])
	if delay <= 0 and lost <= 0:
		return
	var val_before: int = int(hold["value"]) if lost > 0 else 0
	var taken: int = _strip(rc, lost, w.lethal_headroom(rc)) if lost > 0 else 0
	var lost_val: int = maxi(0, val_before - int(hold_value(rc)["value"])) if taken > 0 else 0
	var ins_payout: int = 0
	if taken > 0 and bool(rc.transit.get("insured", false)):
		ins_payout = Hazards.insurance_payout(lost_val)
		if ins_payout > 0:
			rc.cr += ins_payout
			rc.transit["insurance_payout"] = int(rc.transit.get("insurance_payout", 0)) + ins_payout
	if delay > 0:
		rc.transit["arrive_tick"] = int(rc.transit["arrive_tick"]) + delay * rc.ticks_per_round
		rc.transit["delay_rounds"] = int(rc.transit.get("delay_rounds", 0)) + delay
	var ev: Dictionary = {"kind": "corridor_hazard", "delay": delay, "lost": taken, "requested": lost, "commodity": str(hold["commodity"]),
		"origin": origin, "destination": dest, "station": origin}
	if ins_payout > 0:
		ev["insurance_payout"] = ins_payout
	events.append(ev)


## Returns deep copies of fenced raid cargo lots available at Ceres (Piracy.FENCE_STATION, #266).
static func fenced_lots(rc: RunController) -> Array[Dictionary]:
	if rc == null:
		return []
	var desk := Piracy.new(true)
	desk.load_fenced_lots(rc.fenced_lots)
	return desk.fenced_lots(Piracy.FENCE_STATION)


## Buys up to `qty` units from a Ceres fenced-loot lot at a 30% discount.
## Adds +1 Heat to the Ceres baron unless the player has Transponders T2+.
static func buy_fenced_lot(rc: RunController, w: Barons, lot_id: String, qty: int) -> Dictionary:
	if rc == null:
		return {"ok": false, "reason": "NO_CONTROLLER"}
	if rc.is_run_over() or rc.pending_bankruptcy:
		return {"ok": false, "reason": "RUN_OVER"}
	if rc.is_in_transit():
		return {"ok": false, "reason": "IN_TRANSIT"}
	if rc.docked_at != Piracy.FENCE_STATION:
		return {"ok": false, "reason": "WRONG_STATION"}
	var room: int = rc.get_remaining_cargo_capacity()
	if room <= 0:
		return {"ok": false, "reason": "CARGO_FULL"}
	if qty <= 0:
		return {"ok": false, "reason": "INVALID_QTY"}
	var desk := Piracy.new(true)
	desk.load_fenced_lots(rc.fenced_lots)
	var buy_qty: int = mini(qty, room)
	var probe_lots: Array[Dictionary] = desk.fenced_lots(Piracy.FENCE_STATION)
	var match_lot: Dictionary = {}
	for l in probe_lots:
		if str(l.get("lot_id", "")) == lot_id:
			match_lot = l
			break
	if match_lot.is_empty():
		return {"ok": false, "reason": "LOT_NOT_FOUND"}
	var eff_qty: int = mini(buy_qty, int(match_lot.get("qty", 0)))
	var est_cost: int = eff_qty * maxi(1, int(match_lot.get("unit_price_cr", 1)))
	if rc.cr < est_cost:
		return {"ok": false, "reason": "INSUFFICIENT_CR", "cost_cr": est_cost}
	var com: String = str(match_lot.get("commodity", ""))
	var snap: Dictionary = rc.snapshot()
	snap["cr"] = rc.cr - est_cost
	var snap_cargo: Dictionary = snap.get("cargo", {})
	snap_cargo[com] = int(snap_cargo.get(com, 0)) + eff_qty
	snap["cargo"] = snap_cargo
	if bool(Chapter11.assess(snap, rc.haircut_bps())["insolvent"]):
		return {"ok": false, "reason": "WOULD_BANKRUPT"}
	var out: Dictionary = desk.buy_fenced_lot(lot_id, eff_qty, rc.cr, rc.docked_at)
	if not bool(out.get("ok", false)):
		return out
	rc.fenced_lots = desk.export_fenced_lots()
	rc.cr -= int(out["cost_cr"])
	var bought_com: String = str(out["commodity"])
	var bought_qty: int = int(out["qty"])
	rc.cargo[bought_com] = int(rc.cargo.get(bought_com, 0)) + bought_qty
	var trans_tier: int = rc.upgrades.tier(Upgrades.ID_TRANSPONDERS) if rc.upgrades != null else 0
	var heat_applied: int = 0
	if trans_tier < Piracy.FENCE_BYPASS_TRANSPONDER_TIER and w != null:
		var bid: String = w.baron_at(Piracy.FENCE_STATION)
		if bid != "":
			var before_h: int = Heat.level(w, bid)
			var after_h: int = Heat.raise(w, bid, Piracy.FENCE_HEAT_PENALTY)
			heat_applied = maxi(0, after_h - before_h)
	out["heat_applied"] = heat_applied
	out["transponders_bypass"] = trans_tier >= Piracy.FENCE_BYPASS_TRANSPONDER_TIER
	rc._track_peak(rc.assess())
	return out
