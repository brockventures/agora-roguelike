class_name RivalFrontRun
extends RefCounted
## Rival syndicate piracy, front-running, privateer bounties, and raid hooks
## extracted from Rivals (#280).
##
## Pure static helpers operating on Barons/RivalFleet/RunController so Rivals
## stays a thin delegator without introducing any RefCounted reference cycles.
## Every chance draw uses the exact same StableHash prefix and seed formula as
## before so save/replay parity is preserved.


## Rolls corridor piracy (and any player-sponsored bounty from Barons.sponsor_bounty) when
## a rival fleet departs. Auto-settles ransom vs cargo surrender on the fleet's own books
## so sustained piracy or bounties can push a fleet into rival_bankrupt.
static func _roll_rival_piracy(w: Barons, f: RivalFleet, origin: String, dest: String, commodity: String, qty: int, round_num: int, rc: RunController, events: Array) -> void:
	var hold_val: int = 0
	var ckeys: Array = f.cargo.keys()
	ckeys.sort()
	for ck in ckeys:
		hold_val += Piracy.cargo_value(str(ck), int(f.cargo[ck]))
	if hold_val <= 0:
		return
	var rate: Dictionary = Corridors.rating(origin, dest)
	var contract: Dictionary = w.bounty_on_fleet(f.id, round_num)
	var has_bounty: bool = not contract.is_empty()
	var seed_v: int = StableHash.hash32("rival-piracy-%s-%d-%d" % [f.id, rc.run_seed, round_num])
	var desk := Piracy.new(true, null, null, seed_v)
	if has_bounty:
		desk.load_privateer_contracts(w.desk().privateer_contracts())
	var tid: String = "rival-raid-%s-%d-%s-%s" % [f.id, round_num, origin, dest]
	var sponsor_cr: Variant = rc.cr if (has_bounty and str(contract.get("sponsor", "")) == StationMarket.PLAYER_ID) else null
	var res = desk.roll_departure(
		tid, f.id, origin, dest, bool(rate["belt"]), commodity, qty, false, round_num,
		"%s/1" % f.id, hold_val, f.cargo_units(), 1.0, 0, 1.0, 0, false,
		sponsor_cr, 1.0, "", int(rate["piracy_bps"])
	)
	if has_bounty:
		w.desk().load_privateer_contracts(desk.privateer_contracts())
	if not (res is Dictionary) or not bool(res.get("raided", false)):
		return
	var demand: Dictionary = res["demand"]
	var ransom: int = int(demand["ransom"])
	var choice: String = "pay" if f.cr >= ransom else "surrender"
	var out: Dictionary = desk.respond(f.id, tid, choice, f.cr)
	var row: Dictionary = out.get("payload", {})
	var paid: int = mini(f.cr, maxi(0, int(row.get("cr_taken", 0))))
	f.cr -= paid
	var want_take: int = maxi(0, int(row.get("qty_taken", 0)))
	var taken: int = 0
	if want_take > 0:
		taken = Piracy.deduct_cargo(f.cargo, commodity, want_take)
		if f.cargo.has(commodity):
			f.route["qty"] = int(f.cargo[commodity])
		else:
			f.route["qty"] = 0
	var fine: int = int(demand.get("fine", 0))
	if has_bounty and int(demand.get("traced", 0)) > 0 and str(demand.get("sponsor", "")) == StationMarket.PLAYER_ID and fine > 0:
		rc.cr -= mini(fine, mini(maxi(0, rc.cr), w.lethal_headroom(rc)))
	events.append({
		"kind": "rival_pirated", "fleet": f.id, "station": origin, "destination": dest,
		"commodity": commodity, "choice": str(row.get("choice", choice)),
		"ransom": paid, "qty_taken": taken, "sponsored": has_bounty,
	})


# --- Front-running (Epic 3 task 11, design doc 6.1) ---

## A front_runner reacts to the player's DEPARTURE only (never a resting order: the
## player has none). It qualifies when the hold is worth `front_run_min_value`, it can reach
## the destination in no more rounds than the player's trip, and it keeps `front_run_min_cr`
## after fuel and tolls. It then sails there to pre-position (or, already docked there,
## starts at once); on arrival `front_run_depth_bps` of the commodity's depth stays on the
## destination book for `front_run_rounds` rounds and one GalNet line says so. Its chance is
## a fresh source seeded hash32("rival-front-<id>-<run_seed>-<round>").
static func _try_front_run(w: Barons, f: RivalFleet, rc: RunController, market: StationMarket, info: Dictionary, cfg: Dictionary, round_num: int, events: Array) -> bool:
	if market == null or not f.front.is_empty():
		return false
	var hold: Dictionary = Corridors.hold_value(rc)
	var com: String = str(hold["commodity"])
	var dest: String = str(info.get("destination", ""))
	if com == "" or int(hold["value"]) < int(cfg["front_run_min_value"]) or not market.has_book(dest, com):
		return false
	var trip: int = int(info.get("rounds", 0))
	var rounds: int = 0
	var fuel_cr: int = 0
	var fuel_units: int = 0
	var belt: int = 0
	var dock: int = 0
	if f.at != dest:
		var r = Transit.get_route(f.at, dest, round_num)
		if r == null or int(r["rounds"]) > trip:
			return false
		rounds = int(r["rounds"])
		var fuel_px: int = Rivals._mid(market, f.at, "FUEL")
		if fuel_px <= 0:
			fuel_px = int(round(float(Transit.BASE_PRICES.get(f.at, {}).get("FUEL", 0.0))))
		fuel_cr = int(r["fuel"]) * fuel_px
		fuel_units = int(r["fuel"])
		belt = int(r["toll"])
		dock = w.docking_toll_due(f.id, dest)
	if f.cr - fuel_cr - belt - dock < int(cfg["front_run_min_cr"]):
		return false
	if Rivals._draw("rival-front", f.id, rc.run_seed, round_num).randint(0, 9999) >= int(cfg["front_run_chance_bps"]):
		return false
	if f.cargo_units() > 0:
		Rivals._sell_cargo(f, market, round_num, events)
	f.cr = maxi(0, f.cr - Rivals._buy_fuel(f, market, fuel_units, fuel_cr) - belt)
	var ev: Dictionary = {"kind": "rival_frontrun", "fleet": f.id, "station": dest, "commodity": com, "depth_bps": int(cfg["front_run_depth_bps"]), "rounds": int(cfg["front_run_rounds"]), "watched": str(info.get("origin", ""))}
	if f.at == dest:
		# Already docked there: the dent starts at the next boundary's reseed.
		f.front = {"station": dest, "commodity": com, "depth_bps": int(cfg["front_run_depth_bps"]), "until_round": round_num + 1 + int(cfg["front_run_rounds"])}
		events.append(ev)
		return true
	f.route = {"origin": f.at, "destination": dest, "depart_round": round_num, "arrival_round": round_num + rounds, "commodity": com, "qty": 0, "front": 1, "depth_bps": int(cfg["front_run_depth_bps"]), "hold_rounds": int(cfg["front_run_rounds"])}
	f.last = {}
	return true


## Fleets that front-ran and have landed: runs at the START of the round boundary
## (Barons.advance_round), before the books are reseeded, so the dent is on the book the
## player docks to. Also expires finished front-runs. Returns the GalNet events.
static func front_arrivals(w: Barons, round_num: int, rc: RunController = null) -> Array:
	var events: Array = []
	for id in w.rival_ids():
		var f: RivalFleet = w.rival(id)
		if not f.front.is_empty() and round_num >= int(f.front["until_round"]):
			f.front = {}
		if f.in_flight() and int(f.route.get("front", 0)) == 1 and round_num >= int(f.route.get("arrival_round", 0)):
			_front_arrive(w, f, round_num, events, rc)
	return events


static func _front_arrive(w: Barons, f: RivalFleet, round_num: int, events: Array, rc: RunController = null) -> void:
	var dest: String = str(f.route.get("destination", f.at))
	var com: String = str(f.route.get("commodity", ""))
	var depth: int = int(f.route.get("depth_bps", 10000))
	var hold: int = int(f.route.get("hold_rounds", 2))
	f.at = dest
	f.route = {}
	Rivals._pay_toll(w, f, dest, rc)
	f.front = {"station": dest, "commodity": com, "depth_bps": depth, "until_round": round_num + hold}
	events.append({"kind": "rival_frontrun", "fleet": f.id, "station": dest, "commodity": com, "depth_bps": depth, "rounds": hold, "arrived": true})


## One fleet's standing front-run as a book mod, [] when none. Emitted by Barons.market_mods
## AFTER every baron's mods, fleets by sorted id, so the fold-order contract holds.
static func mods_of(f: RivalFleet) -> Array:
	if f.front.is_empty():
		return []
	return [{"station": str(f.front["station"]), "commodity": str(f.front["commodity"]), "depth_bps": int(f.front["depth_bps"]), "price_bps": 0, "spread_bps": 10000}]


## The front-run standing on a book as {fleet, depth_bps, until_round}, {} when none.
static func front_on(w: Barons, station: String, commodity: String) -> Dictionary:
	for id in w.rival_ids():
		var fr: Dictionary = w.rival(id).front
		if not fr.is_empty() and str(fr["station"]) == station.to_lower() and str(fr["commodity"]) == commodity.to_upper():
			return {"fleet": id, "depth_bps": int(fr["depth_bps"]), "until_round": int(fr["until_round"])}
	return {}


# --- Privateer bounties (Epic 3 task 11, design doc 6.1) ---

## On the player's departure each privateer_sponsor (sorted id) may hire privateers against
## the player through Piracy.hire, so a fleet can do nothing the player cannot: it pays
## Piracy.PRIV_COST, the desk allows one contract per sponsor and one per target, and
## the contract is the existing +0.15 raid odds for 20 rounds. Conditions: the hold is worth at
## least `bounty_min_value` less the heat the barons carry, the lane is a belt lane, the hold
## is unescorted, and the fleet holds PRIV_COST.
## Its chance is a fresh source seeded hash32("rival-bounty-<id>-<run_seed>-<round>").
static func _try_bounty(w: Barons, rc: RunController, info: Dictionary, cfg: Dictionary, round_num: int, events: Array) -> void:
	if bool(info.get("escort", false)):
		return
	var key: String = Transit.route_key(str(info.get("origin", "")), str(info.get("destination", "")))
	if not (key in Transit.BELT_ROUTES):
		return
	var value: int = int(Corridors.hold_value(rc)["value"])
	var floor_cr: int = maxi(0, int(cfg["bounty_min_value"]) - Heat.total(w) * int(cfg["bounty_heat_value_step"]))
	if value <= 0 or value < floor_cr:
		return
	for id in w.rival_ids():
		var f: RivalFleet = w.rival(id)
		if str(w.rival_def(id).get("trait", "")) != "privateer_sponsor" or f.cr < Piracy.PRIV_COST:
			continue
		if Rivals._draw("rival-bounty", id, rc.run_seed, round_num).randint(0, 9999) >= int(cfg["bounty_chance_bps"]):
			continue
		var res: Dictionary = w.desk().hire(id, StationMarket.PLAYER_ID, round_num, f.cr)
		if str(res.get("kind", "")) != "privateer_hire_ok":
			continue
		f.cr -= Piracy.PRIV_COST
		events.append({"kind": "rival_bounty", "fleet": id, "rounds": Piracy.PRIV_ROUNDS, "fee": Piracy.PRIV_COST, "value": value})
		return


## The departure's raid (#134, #139). Every departure with a hold worth the floor rolls a
## real Piracy raid on the lane's rated odds (Corridors.raid); a standing privateer contract
## stacks its +0.15 and raises the floor to `raid_min_value` CR (1,500). The roll is on an
## ephemeral desk seeded hash32("rival-raid-<run_seed>-<round>") that carries the world's
## contracts, so it is a pure function of (seed, round, saved contracts) and no bag state needs
## saving. Auto-settled (no modal exists yet): pay the ransom when the player holds it, else
## surrender cargo, both under the lethal guard. A traced raid fines the sponsor.
## Emits {kind: "rival_raid", fleet, choice, ransom, qty_taken, commodity, value} for a
## sponsored raid, "corridor_raid" for a lane's own pirates.
static func _try_raid(w: Barons, rc: RunController, info: Dictionary, cfg: Dictionary, round_num: int, events: Array) -> void:
	Corridors.raid(w, rc, info, round_num, int(cfg["raid_min_value"]), events)


## Each round a standing bounty on the player may be traced (Piracy.PRIV_TRACE, here
## `bounty_trace_bps`): a fresh source seeded hash32("rival-trace-<contract>-<run_seed>-<round>").
## A traced contract is marked once and the GalNet line says who hired it. Runs at the
## start of the round boundary (Barons.advance_round).
static func trace_bounties(w: Barons, round_num: int, rc: RunController) -> Array:
	var events: Array = []
	var cfg: Dictionary = Rivals.settings(w)
	var c: Dictionary = w.bounty_on_player(round_num)
	if c.is_empty() or int(c.get("traced", 0)) > 0 or rc == null:
		return events
	if Rivals._draw("rival-trace", str(c["contract_id"]), rc.run_seed, round_num).randint(0, 9999) < int(cfg["bounty_trace_bps"]):
		w.mark_bounty_traced(str(c["contract_id"]))
		events.append({"kind": "rival_bounty_traced", "fleet": str(c["sponsor"]), "rounds": maxi(0, int(c["expires_round"]) - round_num)})
	return events
