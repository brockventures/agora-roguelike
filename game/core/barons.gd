class_name Barons
extends RefCounted
## The sector barons: the world object Epic 3 hangs rivals on (docs/design/epic3-barons.md 3.1).
##
## This task (Epic 3 task 1, part of #15 Baron Framework design) is data, load,
## validate and save only. It holds the parsed res://data/barons.json and one
## BaronState per baron, and does nothing to any market yet.
##
## Like the crisis deck, the world is attached to a RunController (`world`) and
## saved under RunSave key `world` only when attached, so a run with no
## barons.json loaded hashes exactly as before. The data file is content and is
## not saved: a save carries the states, and from_dict() re-reads the file.

const DEFAULT_PATH: String = "res://data/barons.json"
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

var data: Dictionary = {}
## Rent multiplier in bps while the Rescue Project is open (#32): 10000 = none. DERIVED, never
## saved and never in to_dict (so no hash moves): RunController.sync_rent_bonus() sets it from
## the project and the holdings, and RunSave.restore re-derives it. Takeover.rent applies it,
## so the previews and the round-boundary payout stay one pure function of saved state.
var rent_bonus_bps: int = 10000
## BaronState by baron id.
var states: Dictionary = {}
## RivalFleet by fleet id (Epic 3 task 10); empty when barons.json lists no `rivals`.
var rivals: Dictionary = {}
## The privateer desk the bounties are hired through (Epic 3 task 11). Its contracts are the
## only state, saved under `bounties` only while any exist.
var _desk: Piracy = null


func _init(p_data: Dictionary = {}) -> void:
	data = p_data if not p_data.is_empty() else Barons.load_data()
	for def in data.get("barons", []):
		var s: BaronState = BaronState.from_def(def)
		states[s.id] = s
	var rv = data.get("rivals", {})
	if rv is Dictionary:
		for fd in (rv as Dictionary).get("fleets", []):
			var f: RivalFleet = RivalFleet.from_def(fd)
			rivals[f.id] = f


## Parses the barons JSON; {} when missing or malformed.
static func load_data(path: String = DEFAULT_PATH) -> Dictionary:
	if not FileAccess.file_exists(path):
		push_error("Barons: file not found: %s" % path)
		return {}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (parsed is Dictionary):
		push_error("Barons: not a JSON object: %s" % path)
		return {}
	return parsed


## A world for a new run: the shipped barons.json, or null when it is missing or
## invalid (the run then plays as it always did, with no world attached).
static func for_new_run() -> Barons:
	if not Barons.validate(Barons.load_data()).is_empty():
		return null
	return Barons.new()


## Book mods the world emits this round (StationMarket.set_world_mods), in the
## fold order the market relies on: barons by sorted id, then rival fleets by
## sorted id. Today a baron emits its supply pipelines (Epic 3 task 3); archetype
## behaviours (tasks 4-6) add to this; rival fleets (task 10) emit no mods, they trade.
## The Rescue Project's site embargo (#32 task 3) comes last of all, after every rival mod:
## RunController.world_mods() passes the open project in, null (the default) emits none.
func market_mods(rescue: RescueProject = null) -> Array:
	var out: Array = []
	for id in ids():
		out.append_array(_mods_of(id))
	# Rival fleets after every baron (task 11): a standing front-run is a depth mod on the
	# destination book. A fleet with none emits nothing, so the fold is as it was.
	for id in rival_ids():
		out.append_array(Rivals.mods_of(rivals[id]))
	if rescue != null:
		out.append_array(rescue.embargo_mods())
	return out


## One baron's mods, in its pipelines' file order. A pipeline is two ask-side
## effects on the anchor station's book for that commodity (design doc 3.3):
## `ask_depth_bps` more depth for everyone, and `ask_price_bps` of premium that
## only outsiders pay. The mods are the PLAYER's view of the book: the player is
## an insider only while they hold the baron, so taking it removes the premium
## and keeps the depth. (Rival fleets trade the same books as the player sees them;
## insider prices for a fleet that holds a baron are not built.)
func _mods_of(id: String) -> Array:
	var out: Array = []
	var d: Dictionary = def(id)
	if d.is_empty():
		return out
	var insider: bool = is_insider(StationMarket.PLAYER_ID, id)
	for pipe in d.get("privileges", {}).get("pipelines", []):
		out.append({
			"station": str(d.get("anchor", "")),
			"commodity": str(pipe.get("commodity", "")),
			"ask_depth_bps": int(pipe.get("depth_bps", 10000)),
			"ask_price_bps": 0 if insider else int(pipe.get("outsider_ask_bps", 0)),
		})
	if str(d.get("archetype", "")) == "short_squeezer":
		out.append_array(AresHeavy.squeeze_mods(self, id))
	elif str(d.get("archetype", "")) == "hoarder":
		out.append_array(TitanCryoHydro.mods(self, id))
	# The player's levers (task 8) come after the baron's own mods, so a book no lever
	# touches folds exactly as before.
	out.append_array(Levers.mods(self, id))
	return out


# --- Archetypes (Epic 3 task 4, design doc 4.1): Ares Heavy ---

## The once-per-round world step (design doc 2.2), run by M0Loop after the crisis
## deck and before the books are reseeded: barons by sorted id. Decides everything
## from (run_seed, round, world state, player state) and writes the result into
## BaronState.scratch, so market_mods() stays a pure function of saved state and a
## restored run re-emits exactly the mods the original did. Returns the events the
## UI turns into GalNet lines: dictionaries with a `kind`, a `baron` and the data.
## `market` (optional) lets Titan Cryo-Hydro read the anchor's ask depth for its
## hoard trigger; without it the trigger cannot fire.
func advance_round(round_num: int, rc: RunController, market: StationMarket = null) -> Array:
	var events: Array = []
	# Fleets that front-ran have landed (or their dent has run out) before the books are
	# reseeded, and a standing bounty may be traced (task 11).
	events.append_array(Rivals.front_arrivals(self, round_num, rc))
	events.append_array(Rivals.trace_bounties(self, round_num, rc))
	# Fleet solvency (#134): a fleet insolvent for fleet_bankrupt_rounds liquidates here, so its
	# shares are in the barons' lots this same boundary.
	events.append_array(Rivals.advance_health(self, round_num))
	for id in ids():
		match str(def(id).get("archetype", "")):
			"short_squeezer":
				events.append_array(AresHeavy.advance(self, id, round_num, rc))
			"hoarder":
				events.append_array(TitanCryoHydro.advance(self, id, round_num, rc, market))
			"auctioneer":
				events.append_array(SolCentral.advance(self, id, round_num, rc, market))
	# The player's levers (task 8): corner cover, margin calls, credit maturities, and the
	# sell pressure's halving. Before the takeover core so a baron a lever just broke is
	# assessed, and offered for sale, the same boundary.
	for id in ids():
		events.append_array(Levers.advance(self, id, round_num, rc))
	# Takeover core (task 7): insolvency, the distress auction, bankruptcy and the
	# rent a held baron pays. After the archetypes, barons by sorted id; a baron
	# that is solvent and not held writes nothing.
	for id in ids():
		events.append_array(Takeover.advance(self, id, round_num, rc))
	# Heat (task 11): decay, queue and deliver the retaliation, last, so a lever that
	# fired this boundary is counted before the threshold is read.
	events.append_array(Heat.advance(self, round_num, rc))
	return events


# --- Rival fleets (Epic 3 task 10, design doc 6): see Rivals ---

## Fleet ids in sorted order: the only order anything may iterate them in.
func rival_ids() -> Array:
	var out: Array = []
	for id in rivals.keys():
		if not (rivals[id] as RivalFleet).gone:
			out.append(id)
	out.sort()
	return out


## Every fleet id including the ones that liquidated and left the run (the save walks these).
func all_rival_ids() -> Array:
	var out: Array = rivals.keys()
	out.sort()
	return out


func rival(id: String) -> RivalFleet:
	return rivals.get(id, null)


## The barons.json entry for a fleet id, {} if unknown.
func rival_def(id: String) -> Dictionary:
	for d in data.get("rivals", {}).get("fleets", []):
		if str(d.get("id", "")) == id:
			return d
	return {}


## The once-a-round fleet step (after the books are replenished). See Rivals.advance.
func advance_rivals(round_num: int, rc: RunController, market: StationMarket) -> Array:
	return Rivals.advance(self, round_num, rc, market)


## The player's departure, seen by idle fleets (decision 9.5). See Rivals.react.
func react_to_departure(rc: RunController, market: StationMarket, info: Dictionary) -> Array:
	var events: Array = Rivals.react(self, rc, market, info)
	if market != null:
		Corridors.hazard(self, rc, info, rc.get_current_round(), events)
	return events


## The fills fleets made on a book this round: [{fleet, side, qty, price}].
func rival_moves_on(station: String, commodity: String, round_num: int) -> Array:
	return Rivals.moves_on(self, station, commodity, round_num)


## Fleets in flight, sorted by id, as {fleet, origin, destination, depart_round,
## arrival_round}.
func rival_voyages() -> Array:
	var out: Array = []
	for id in rival_ids():
		var f: RivalFleet = rivals[id]
		if f.in_flight():
			out.append({"fleet": id, "origin": str(f.route["origin"]), "destination": str(f.route["destination"]), "depart_round": int(f.route["depart_round"]), "arrival_round": int(f.route["arrival_round"])})
	return out


# --- Heat and bounties (Epic 3 task 11, design doc 6.1 and 6.2): see Heat and Rivals ---

## Raises a baron's heat (Heat.raise). Returns the heat standing.
func raise_heat(id: String, n: int) -> int:
	return Heat.raise(self, id, n)


func heat_of(id: String) -> int:
	return Heat.level(self, id)


## The privateer desk bounties are hired through. Lazily built; contracts persist in
## to_dict() under `bounties`.
func desk() -> Piracy:
	if _desk == null:
		_desk = Piracy.new()
	return _desk


## The privateer contract standing against the player at `round_num` as a copy, {} when none.
func bounty_on_player(round_num: int) -> Dictionary:
	return bounty_on_fleet(StationMarket.PLAYER_ID, round_num)


## The privateer contract standing against `target_id` at `round_num` as a copy, {} when none.
func bounty_on_fleet(target_id: String, round_num: int) -> Dictionary:
	if _desk == null:
		return {}
	var c = _desk.active_contract(target_id, round_num)
	return (c as Dictionary).duplicate() if c is Dictionary else {}


## The +0.15 raid odds a standing bounty adds to a player trip, in bps (0 when none). Raids
## are not rolled in play yet, so nothing consumes this today; Piracy.chance reads the same
## contract through active_contract when they are.
func bounty_raid_odds_bps(round_num: int) -> int:
	return int(round(Piracy.PRIV_ADD * 10000.0)) if not bounty_on_player(round_num).is_empty() else 0


func mark_bounty_traced(contract_id: String) -> bool:
	return desk().mark_traced(contract_id)


## The player hires privateers against a rival fleet through Piracy.hire (PRIV_COST CR,
## 20 rounds), the same way a rival does against the player. It hurts the baron anchoring the
## fleet's dock (the fleet's station, or the origin of its voyage), which takes
## `heat.bounty_sponsored` heat. Refused when the player cannot pay or the hire would leave the
## corp insolvent. {ok, reason, heat}. Not bound to a key: Epic 4 controls are unchanged.
func sponsor_bounty(rc: RunController, fleet_id: String) -> Dictionary:
	var f: RivalFleet = rival(fleet_id)
	if f == null or f.gone:
		return {"ok": false, "reason": "NO_FLEET", "heat": 0}
	var snap: Dictionary = rc.snapshot()
	snap["cr"] = rc.cr - Piracy.PRIV_COST
	if rc.cr < Piracy.PRIV_COST or bool(Chapter11.assess(snap, rc.haircut_bps())["insolvent"]):
		return {"ok": false, "reason": "NO_CR", "heat": 0}
	var res: Dictionary = desk().hire(StationMarket.PLAYER_ID, fleet_id, rc.get_current_round(), rc.cr)
	if str(res.get("kind", "")) != "privateer_hire_ok":
		return {"ok": false, "reason": str(res.get("payload", {}).get("reason", "REJECTED")).to_upper(), "heat": 0}
	rc.cr -= Piracy.PRIV_COST
	var dock: String = str(f.route.get("origin", f.at)) if f.in_flight() else f.at
	var id: String = baron_at(dock)
	var h: int = 0
	if id != "":
		h = Heat.raise(self, id, int(Heat.settings(self)["bounty_sponsored"]))
	return {"ok": true, "reason": "", "heat": h, "baron": id}


## A Chapter 11 filing ends the failed corp's grudges: every baron's heat and queued
## retaliation, the bounties on its ship, and its live consequence events.
func forget_corp(rc: RunController) -> void:
	Heat.reset(self)
	if _desk != null:
		var rows: Dictionary = _desk.privateer_contracts()
		for cid in rows.keys():
			if str(rows[cid].get("target", "")) == StationMarket.PLAYER_ID:
				rows.erase(cid)
		_desk.load_privateer_contracts(rows)
	if rc != null and rc.crisis_deck != null:
		rc.crisis_deck.drop_consequences()


# --- The levers (Epic 3 task 8, design doc 5.2): see Levers ---

## A sale the player made (the trade StationMarket.execute filled): adds sell pressure
## at a baron's anchor. Returns the pressure standing on that commodity.
func record_trade(station: String, commodity: String, side: String, qty: int) -> int:
	return Levers.record_trade(self, station, commodity, side, qty)


## The player extends the standard credit line to the baron anchoring `station`.
func open_credit(rc: RunController, station: String) -> Dictionary:
	return Levers.open_credit(self, station, rc)


## The open credit line at `station` as {baron, principal, due, due_round, rate_bps}, {} when none.
func credit_at(station: String) -> Dictionary:
	var id: String = baron_at(station)
	if id == "":
		return {}
	var c: Dictionary = Levers.credit(self, id)
	if not c.is_empty():
		c["baron"] = id
	return c


## The corner standing on (station, commodity) as {baron, rounds, price_bps}, {} when none.
func corner_on(station: String, commodity: String) -> Dictionary:
	var id: String = baron_at(station)
	if id == "":
		return {}
	var rounds: int = int(Levers.corners(self, id).get(commodity.to_upper(), 0))
	if rounds <= 0:
		return {}
	return {"baron": id, "rounds": rounds, "price_bps": int(Levers.settings(self)["corner"]["squeeze_bps"])}


## The player's tender offer at `station`'s baron: see Takeover.tender.
func tender_shares(rc: RunController, station: String, n: int) -> Dictionary:
	var id: String = baron_at(station)
	if id == "":
		return {"ok": false, "reason": "NO_OFFER", "n": 0, "cost": 0, "held": 0, "events": []}
	return Takeover.tender(self, id, rc, n)


# --- Takeover and insolvency (Epic 3 task 7, design doc 5): see Takeover ---

## Chapter11.assess on a baron's balance sheet.
func assess_baron(id: String) -> Dictionary:
	return Takeover.assess(self, id)


## The distress offer standing at `station` as {baron, px, qty, round}, {} when the
## anchoring baron is not selling shares.
func distress_at(station: String) -> Dictionary:
	var id: String = baron_at(station)
	if id == "":
		return {}
	var o: Dictionary = Takeover.offer(self, id)
	if not o.is_empty():
		o["baron"] = id
	return o


## The player buys up to `n` shares of the distress offer at `station`'s baron.
## {ok, reason, n, cost, held, events}; see Takeover.buy for the refusals.
func buy_shares(rc: RunController, station: String, n: int) -> Dictionary:
	var id: String = baron_at(station)
	if id == "":
		return {"ok": false, "reason": "NO_OFFER", "n": 0, "cost": 0, "held": 0, "events": []}
	return Takeover.buy(self, id, rc, n)


## The sealed bids {buyer, qty, max_price} rival fleets make for a lot of `qty` shares at
## reserve `px`, in sorted fleet id order (Rivals.bids). With no `rc` there are none.
func rival_bids(id: String, round_num: int, px: int, qty: int, rc: RunController = null) -> Array:
	return Rivals.bids(self, id, round_num, px, qty, rc)


## The player's sealed bid for the standing lot at `station`'s baron: `n` shares, paying
## no more than `max_price` a share (the whole auction pays one uniform price). Replaces
## an earlier bid. {ok, reason, n, max_price, cost, held, events}; see Takeover.bid.
func submit_bid(rc: RunController, station: String, n: int, max_price: int) -> Dictionary:
	var id: String = baron_at(station)
	if id == "":
		return {"ok": false, "reason": "NO_OFFER", "n": 0, "max_price": 0, "cost": 0, "held": 0, "events": []}
	return Takeover.bid(self, id, rc, n, max_price)


## What a share of `id` is worth to `bidder` ("player" or a fleet id): NAV per share with
## the control premium for the bidder's own stake. The HUD's "your value".
func share_value(id: String, bidder: String, rc: RunController = null) -> int:
	return Takeover.value_per_share(self, id, bidder, rc)


## The auction read model for `id`: see Takeover.auction_info.
func auction_info(id: String, rc: RunController = null) -> Dictionary:
	return Takeover.auction_info(self, id, rc)


## The player tenders `offer_px` a share to fleet `fleet_id` for up to `n` of its shares in
## the baron at `station`; it sells at or above its own valuation. See Takeover.recapture.
func recapture_shares(rc: RunController, station: String, fleet_id: String, n: int, offer_px: int) -> Dictionary:
	var id: String = baron_at(station)
	if id == "":
		return {"ok": false, "reason": "NO_OFFER", "n": 0, "cost": 0, "held": 0, "ask": 0, "events": []}
	return Takeover.recapture(self, id, rc, fleet_id, n, offer_px)


## A fleet's cash health: see Rivals.health.
func fleet_health(fleet_id: String) -> Dictionary:
	return Rivals.health(self, fleet_id)


## Adds debt to a baron, attributed to `creditor` ("" = the system). The door the
## levers (task 8) will use; nothing in play raises a baron's debt before them.
func add_debt(id: String, amount: int, creditor: String = "") -> void:
	Takeover.add_debt(self, id, amount, creditor)


## Ids of the barons `holder` holds, sorted.
func held_by(holder: String) -> Array:
	var out: Array = []
	for id in ids():
		if (states[id] as BaronState).holder == holder:
			out.append(id)
	return out


## How many barons the player must hold for the monopoly: barons.json
## `victory.barons_required`, "all" meaning every baron in the file.
func barons_required() -> int:
	var req = data.get("victory", {}).get("barons_required", "all")
	if req is String:
		return ids().size()
	return clampi(int(req), 1, maxi(1, ids().size()))


## Epic 3 phase 1 of the win (design doc 5.4): the player holds every baron (and so
## every station they anchor). Derived from the holders, never stored, so it adds
## nothing to saves or hashes. The run win itself (the Sol System Rescue) is #32.
func monopoly_achieved() -> bool:
	return not ids().is_empty() and held_by(Takeover.PLAYER).size() >= barons_required()


## Rent a baron pays its holder each round.
func rent_of(id: String) -> int:
	return Takeover.rent(self, id)


## A Chapter 11 filing: the failed corp's holdings revert (see Takeover.forfeit).
func forfeit_holdings() -> Array:
	return Takeover.forfeit(self)


# --- Sol Central (Epic 3 task 6, design doc 4.3): the call auction ---

## The auction open at `station` during `round_num` as {baron, station, commodity,
## round, close_round, ref_price}, {} when none (no auctioneer there, not an auction
## round, or the baron is held). A pure function of (run_seed, round).
func auction_at(station: String, round_num: int, run_seed: int) -> Dictionary:
	for id in ids():
		if str(def(id).get("archetype", "")) == "auctioneer" and str(def(id).get("anchor", "")) == station.to_lower():
			return SolCentral.open_auction(self, id, round_num, run_seed)
	return {}


## Queues a limit order into the open auction at `station`. {ok, reason, ...}.
func submit_auction_order(rc: RunController, station: String, side: String, qty: int, limit: int) -> Dictionary:
	var au: Dictionary = auction_at(station, rc.get_current_round(), rc.run_seed)
	if au.is_empty():
		return {"ok": false, "reason": "NO_AUCTION"}
	return SolCentral.submit(self, str(au["baron"]), rc, side, qty, limit)


## The orders queued for the auction open at `station`, sorted by (limit, seq).
func auction_orders(station: String, round_num: int, run_seed: int) -> Array:
	var au: Dictionary = auction_at(station, round_num, run_seed)
	if au.is_empty():
		return []
	return SolCentral.buffer(self, str(au["baron"]))


## The indicative-price row for the auction open at `station` ({} when none).
func indicative_at(station: String, round_num: int, run_seed: int, market: StationMarket) -> Dictionary:
	var au: Dictionary = auction_at(station, round_num, run_seed)
	if au.is_empty():
		return {}
	return SolCentral.indicative(self, str(au["baron"]), round_num, run_seed, market)


## Takes back every queued order at `station`; how many were withdrawn.
func withdraw_auction_orders(station: String) -> int:
	var id: String = baron_at(station)
	if id == "" or str(def(id).get("archetype", "")) != "auctioneer":
		return 0
	return SolCentral.withdraw(self, id)


## Drops every queued auction order (the ship left, or the corp failed).
func cancel_auctions() -> void:
	for id in ids():
		if str(def(id).get("archetype", "")) == "auctioneer":
			SolCentral.cancel(self, id)


## The hoard on a (station, commodity) book as {baron, phase, price_bps, age},
## {} when the book is not being hoarded (or no hoarder anchors the station).
func hoard_on(station: String, commodity: String) -> Dictionary:
	for id in ids():
		if str(def(id).get("archetype", "")) != "hoarder" or str(def(id).get("anchor", "")) != station.to_lower():
			continue
		var st: BaronState = state(id)
		if st == null or st.holder != "":
			continue
		var h: Dictionary = TitanCryoHydro.state_of(self, id, commodity.to_upper())
		if not h.is_empty():
			h["baron"] = id
			return h
	return {}


## Whether a defense contract offer waits for the player's answer.
func has_pending_offer() -> bool:
	return not pending_offer().is_empty()


## The contract offer awaiting an answer ({} when none), with its `baron` id.
func pending_offer() -> Dictionary:
	for id in ids():
		if str(def(id).get("archetype", "")) == "short_squeezer":
			var c: Dictionary = AresHeavy.contract(self, id)
			if str(c.get("state", "")) == "offered":
				var out: Dictionary = c.duplicate()
				out["baron"] = id
				return out
	return {}


## The contract the player accepted and has not yet settled ({} when none).
func open_contract() -> Dictionary:
	for id in ids():
		if str(def(id).get("archetype", "")) == "short_squeezer":
			var c: Dictionary = AresHeavy.contract(self, id)
			if str(c.get("state", "")) == "accepted":
				var out: Dictionary = c.duplicate()
				out["baron"] = id
				return out
	return {}


## The squeeze currently on a book as {baron, commodity, price_bps, depth_bps,
## rounds_short}, {} when the book is not squeezed.
func squeeze_on(station: String, commodity: String) -> Dictionary:
	for id in ids():
		if str(def(id).get("archetype", "")) != "short_squeezer" or str(def(id).get("anchor", "")) != station.to_lower():
			continue
		var q: Dictionary = AresHeavy.squeeze(self, id)
		if not q.is_empty() and str(q["commodity"]) == commodity.to_upper():
			var out: Dictionary = q.duplicate()
			out["baron"] = id
			return out
	return {}


func accept_offer(rc: RunController) -> Dictionary:
	var o: Dictionary = pending_offer()
	return AresHeavy.accept(self, str(o["baron"]), rc) if not o.is_empty() else {}


func decline_offer() -> bool:
	var o: Dictionary = pending_offer()
	return not o.is_empty() and AresHeavy.decline(self, str(o["baron"]))


## Settles an accepted contract if the ship is docked at the anchor holding the
## full quantity. Returns the delivered event, {} when nothing was settled.
func try_deliver(rc: RunController) -> Dictionary:
	var c: Dictionary = open_contract()
	return AresHeavy.deliver(self, str(c["baron"]), rc) if not c.is_empty() else {}


## The failed corp's obligations end with it (a Chapter 11 filing founds a new
## corp): open and offered contracts and any squeeze are dropped.
func cancel_contracts() -> void:
	for id in ids():
		if str(def(id).get("archetype", "")) == "short_squeezer":
			AresHeavy.cancel(self, id)


## Share of net worth a RANDOM baron event may cost at most, in bps.
func random_max_loss_bps() -> int:
	return clampi(int(data.get("consequence", {}).get("random_max_loss_bps", 0)), 0, 10000)


## Adds a baron fine to the player's principal debt, under the lethal guard
## (design doc 7, decision 4). `origin` is "consequence" (the player's own choices
## exposed them: an accepted contract that was missed) or "random".
##  - consequence: charged in full. It may tip the corp into Chapter 11, never
##    touches doomsday ticks, and reports `forced_ch11` when it did.
##  - random: clamped so net worth stays at or above its pre-event value minus
##    `random_max_loss_bps`, and so the corp stays solvent. A random event never
##    forces Chapter 11 alone.
## Returns {origin, requested, applied, clamped, forced_ch11}.
func penalize(rc: RunController, amount: int, origin: String) -> Dictionary:
	var want: int = maxi(0, amount)
	var pre: Dictionary = rc.assess()
	var applied: int = want
	if origin != "consequence":
		var nw: int = int(pre["liquidation_value"]) - int(pre["total_debt"])
		applied = mini(want, maxi(0, nw) * random_max_loss_bps() / 10000)
	applied = rc.doomsday.add_principal(applied)
	var post: Dictionary = rc.assess()
	return {
		"origin": origin if origin == "consequence" else "random",
		"requested": want,
		"applied": applied,
		"clamped": applied < want,
		"forced_ch11": not bool(pre["insolvent"]) and bool(post["insolvent"]),
	}


## How much liquidation value the player can lose to a random hit before the corp tips into
## Chapter 11: liquidation value less debt, never below 0 (0 when already insolvent). The lethal
## guard for raids and hazards on a rated lane (#139): a lane is the player's choice, so a hit
## may be large, but it is clamped here so that it can never be the thing that forces Chapter
## 11 (decision 9.4, and the "random" origin of penalize). Unlike penalize's `random_max_loss_bps`
## it has no share cap, only solvency.
func lethal_headroom(rc: RunController) -> int:
	var a: Dictionary = rc.assess()
	return maxi(0, int(a["liquidation_value"]) - int(a["total_debt"]))


# --- Privileges (Epic 3 task 3, design doc 3.3) ---

## Participant ids a baron treats as insiders: its `toll_exempt` list plus
## whoever holds it ("player" after a takeover, a rival id later).
func insiders(id: String) -> Array:
	var out: Array = []
	for e in def(id).get("privileges", {}).get("toll_exempt", []):
		out.append(str(e))
	var s: BaronState = state(id)
	if s != null and s.holder != "" and not out.has(s.holder):
		out.append(s.holder)
	return out


func is_insider(participant: String, id: String) -> bool:
	return insiders(id).has(participant)


## The docking toll `participant` owes on arriving at `station`: the anchoring
## baron's `docking_toll_cr`, 0 for an insider or an unanchored station.
func docking_toll_due(participant: String, station: String) -> int:
	var id: String = baron_at(station)
	if id == "" or is_insider(participant, id):
		return 0
	return maxi(0, int(def(id).get("privileges", {}).get("docking_toll_cr", 0)))


## What is actually charged: the toll, capped at the CR the participant holds
## (agora/referee.py:2147 caps the same way).
func docking_toll(participant: String, station: String, cr_held: int) -> int:
	return mini(docking_toll_due(participant, station), maxi(0, cr_held))


## The pipeline on a (station, commodity) book as {baron, depth_bps,
## outsider_ask_bps}, {} when none. `viewer` sees base ask prices if an insider.
func pipeline(station: String, commodity: String) -> Dictionary:
	var id: String = baron_at(station)
	if id == "":
		return {}
	for pipe in def(id).get("privileges", {}).get("pipelines", []):
		if str(pipe.get("commodity", "")) == commodity.to_upper():
			return {"baron": id, "depth_bps": int(pipe.get("depth_bps", 0)), "outsider_ask_bps": int(pipe.get("outsider_ask_bps", 0))}
	return {}


## Baron ids in sorted order: the only order anything may iterate them in.
func ids() -> Array:
	var out: Array = states.keys()
	out.sort()
	return out


func state(id: String) -> BaronState:
	return states.get(id, null)


## The barons.json entry for an id, {} if unknown.
func def(id: String) -> Dictionary:
	for d in data.get("barons", []):
		if str(d.get("id", "")) == id:
			return d
	return {}


## The baron id anchored at a station, "" when none is.
func baron_at(station: String) -> String:
	for d in data.get("barons", []):
		if str(d.get("anchor", "")) == station.to_lower():
			return str(d.get("id", ""))
	return ""


func float_shares() -> int:
	return int(data.get("takeover", {}).get("float_shares", 0))


func threshold_shares() -> int:
	return int(data.get("takeover", {}).get("threshold_shares", 0))


# --- Save / load ---

func to_dict() -> Dictionary:
	var out: Dictionary = {}
	for id in ids():
		out[id] = (states[id] as BaronState).to_dict()
	var d: Dictionary = {"version": VERSION, "barons": out}
	# Fleets are saved only when the file lists any, so a world without `rivals` hashes as before.
	if not rivals.is_empty():
		var rv: Dictionary = {}
		for id in all_rival_ids():
			rv[id] = (rivals[id] as RivalFleet).to_dict()
		d["rivals"] = rv
	# Privateer contracts: only while any exist, so a world nobody hires against hashes as before.
	if _desk != null:
		var contracts: Dictionary = _desk.privateer_contracts()
		if not contracts.is_empty():
			d["bounties"] = contracts
	return d


## Rebuilds the world from to_dict() output (directly or via JSON). The data
## file is re-read; a saved baron the file no longer lists is dropped, and a
## listed baron the save lacks starts from its opening state.
static func from_dict(d: Dictionary, p_data: Dictionary = {}) -> Barons:
	var w := Barons.new(p_data)
	var saved = d.get("barons", {})
	if saved is Dictionary:
		for id in w.states.keys():
			if saved.has(id) and saved[id] is Dictionary:
				var s: BaronState = BaronState.from_dict(saved[id])
				s.id = str(id)
				w.states[id] = s
	# A save with no `rivals` key is a world that had no fleets (a run saved before Epic 3
	# task 10, or one without any): it stays that way, so it keeps hashing as it did.
	var saved_rv = d.get("rivals", null)
	if not (saved_rv is Dictionary):
		w.rivals.clear()
	else:
		for id in w.rivals.keys():
			if saved_rv.has(id) and saved_rv[id] is Dictionary:
				var f: RivalFleet = RivalFleet.from_dict(saved_rv[id])
				f.id = str(id)
				w.rivals[id] = f
	var saved_b = d.get("bounties", null)
	if saved_b is Dictionary and not (saved_b as Dictionary).is_empty():
		w.desk().load_privateer_contracts(saved_b)
	return w


# --- Validation ---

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
