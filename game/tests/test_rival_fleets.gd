extends RefCounted
## Epic 3 task 10 (part of #18, Rival Syndicate Fleets): the rival fleets core. The data
## and its validation, RivalFleet save/load, route arbitrage over the shared books, the
## departure reaction (decision 9.5), distress bids through Barons.rival_bids,
## determinism (design doc 6.3) and the pinned hash of the shipped world with its fleets
## on, the player's ledger staying untouched, and the GalNet / map / desk UI.

const FRAME: float = 1.0 / 60.0 + 0.0001
const TPR: int = 30
const ARES: String = "ares_heavy"
const KESSLER: String = "kessler_freight"
const BLACKWATER: String = "blackwater_lines"
const EMBER: String = "ember_haulage"

## RunSave.state_hash of the shipped world WITH its rival fleets for two seeds, the run
## _fleet_run plays (about 60 rounds, Ceres unlocked mid-run, offers declined). Measured
## when Epic 3 task 10 landed. test_market_wiring.gd's WORLD_HASH_SEED_* pin the same run with
## the fleets taken out and did not move; these pin the fleets. A change that moves them
## is a replay-contract change and must be deliberate.
## Re-pinned by Epic 3 task 12 (whole-world goldens): both moved because random baron events
## were switched on (`consequence.random_event_bps` 0 -> 300 in barons.json). Old values:
## seed 84 7892044f12e33253d256227c836a81f886e8ee89f01b8c6a2cf655a9018932c4,
## seed 7 64af64b32b9201274720e65156cf4ecd1e632bb7c40f77efe912f40603b2a092.
## #138 (fuel market): departures burn fuel bought from the station book, and rival fleets refuel
## from the same books. Moved: seed 84 27f37cfb90a8bf2e6fc558aedadf3ee169230e24eab42d02ca8a52196fe24fdb
## -> 7ef4bf53f900f2238fddeb81f17641bc127570598c6e8740e8fb2485bf31dd5e, seed 7
## 3af08a05e893569e342a1667b8c9c0e5ef8375f20ac4ffa9010d368838f9b654 -> c90599be6596dae566223d2197f7da5b59c80b8578ed680dd9357a03070c96d5.
## #259 (98eb9c2 economy rebalance + sol_central margin_debt_cr 5000->6500 + Rivals._quote_fuel):
## seed 84 7ef4bf53f900f2238fddeb81f17641bc127570598c6e8740e8fb2485bf31dd5e
## -> 787edc0d67dca692b341e8ee206f8c2bae95ea2cd24a1e90f654f799839cf5c1, seed 7
## c90599be6596dae566223d2197f7da5b59c80b8578ed680dd9357a03070c96d5
## -> 3b5e2aeac7f6859a1a2f7ffd3c025a9958b278e788352bac5a0c43b91d64b711.
## #265 (W16 Track 4: Rivals.plan executable sweep_quote scoring + Corridors hot_station 20-round window):
## seed 84 787edc0d67dca692b341e8ee206f8c2bae95ea2cd24a1e90f654f799839cf5c1
## -> 6717ad12eddd82f50d67441e4b7e605c3ad91910cdd91db9a93feffde8c41507, seed 7
## 3b5e2aeac7f6859a1a2f7ffd3c025a9958b278e788352bac5a0c43b91d64b711
## -> 39fe568966edf560d32ce51f88f1cb59aec1b031af1e3bc6d3569e046b3eeb5d.
## Economy audit Part A (#228, #233, #238, #252: rival corridor piracy + hauler trait + fair fill tie-break):
## seed 84 6717ad12eddd82f50d67441e4b7e605c3ad91910cdd91db9a93feffde8c41507
## -> 6d2694723ebf80a248cec48f8b7220d15eefe2fbcba2d9bfd61fa30d107ec28a, seed 7
## 39fe568966edf560d32ce51f88f1cb59aec1b031af1e3bc6d3569e046b3eeb5d
## -> a2ece0eb8576f5a60bed1fb47843dd92512c12426bbf2357e5d4e440cfcec41b.
const RIVAL_WORLD_HASH_SEED_84 := "6d2694723ebf80a248cec48f8b7220d15eefe2fbcba2d9bfd61fa30d107ec28a"
const RIVAL_WORLD_HASH_SEED_7 := "a2ece0eb8576f5a60bed1fb47843dd92512c12426bbf2357e5d4e440cfcec41b"


func _json(d: Dictionary) -> Dictionary:
	return TestHelpers.json_dict(d)


## A world and its books, the way a run builds them, with the fleets' dials set to `cfg`.
func _world(p_seed: int = 84, cfg: Dictionary = {}) -> Dictionary:
	var rc := RunController.new(null, p_seed, null, {}, TPR)
	rc.world = Barons.for_new_run()
	for k in cfg:
		rc.world.data["rivals"][k] = cfg[k]
	var m := StationMarket.new()
	m.set_world(rc.world)
	m.set_world_mods(rc.world.market_mods())
	return {"rc": rc, "w": rc.world, "m": m}


## One round boundary for the fleets: reseed the books, then the fleet step (as M0Loop).
func _round(c: Dictionary, r: int) -> Array:
	var rc: RunController = c["rc"]
	rc.sim_clock.total_ticks = r * TPR
	(c["m"] as StationMarket).replenish()
	return (c["w"] as Barons).advance_rivals(r, rc, c["m"])


func _kinds(events: Array) -> Array:
	var out: Array = []
	for e in events:
		out.append("%s:%s" % [e["kind"], e["fleet"]])
	return out


func _texts(hud: OrbitalHUD) -> Array:
	var out: Array = []
	for h in hud.galnet_headlines:
		out.append(hud.headline_text(h))
	return out


func _ask_units(m: StationMarket, station: String, commodity: String) -> int:
	var n: int = 0
	for o: Order in m.get_book(station, commodity).asks:
		n += o.remaining_qty()
	return n


# --- data ---

func test_the_shipped_fleets_validate_and_load() -> String:
	var d: Dictionary = Barons.load_data()
	var errs: Array = Barons.validate(d)
	if not errs.is_empty():
		return "shipped barons.json invalid: %s" % str(errs)
	var w := Barons.new()
	if w.rival_ids() != [BLACKWATER, EMBER, KESSLER]:
		return "fleets %s" % str(w.rival_ids())
	var k: RivalFleet = w.rival(KESSLER)
	if k.at != "earth" or k.cr != 24000 or k.in_flight() or not k.cargo.is_empty():
		return "kessler opens wrong: %s" % str(k.to_dict())
	if str(w.rival_def(KESSLER)["trait"]) != "front_runner" or str(w.rival_def(BLACKWATER)["stance"]) != "cautious":
		return "trait or stance lost"
	return "ok"


func test_validation_rejects_bad_fleets() -> String:
	var cases := {
		"trait": func(f: Dictionary, _r: Dictionary): f["trait"] = "pirate",
		"stance": func(f: Dictionary, _r: Dictionary): f["stance"] = "reckless",
		"home": func(f: Dictionary, _r: Dictionary): f["home"] = "pluto",
		"cr": func(f: Dictionary, _r: Dictionary): f["cr"] = -1,
		"name": func(f: Dictionary, _r: Dictionary): f["name"] = "",
		"baron id": func(f: Dictionary, _r: Dictionary): f["id"] = ARES,
		"player id": func(f: Dictionary, _r: Dictionary): f["id"] = "player",
		"id shape": func(f: Dictionary, _r: Dictionary): f["id"] = "Bad Id",
		"setting": func(_f: Dictionary, r: Dictionary): r["capacity"] = -5,
		"bps": func(_f: Dictionary, r: Dictionary): r["bid_cr_share_bps"] = 10001,
		"unknown setting": func(_f: Dictionary, r: Dictionary): r["warp"] = 1,
	}
	for name in cases:
		var d: Dictionary = _json(Barons.load_data())
		(cases[name] as Callable).call(d["rivals"]["fleets"][0], d["rivals"])
		if Barons.validate(d).is_empty():
			return "a bad %s passed validation" % name
	var dup: Dictionary = _json(Barons.load_data())
	dup["rivals"]["fleets"][1]["id"] = KESSLER
	if Barons.validate(dup).is_empty():
		return "a duplicate fleet id passed validation"
	var none: Dictionary = _json(Barons.load_data())
	none.erase("rivals")
	if not Barons.validate(none).is_empty():
		return "a file with no rivals block should be valid: %s" % str(Barons.validate(none))
	return "ok"


func test_a_world_with_no_rivals_block_has_no_fleets_and_no_save_key() -> String:
	var d: Dictionary = _json(Barons.load_data())
	d.erase("rivals")
	var w := Barons.new(d)
	if not w.rivals.is_empty() or w.to_dict().has("rivals"):
		return "a rival-less world saved a rivals key"
	var shipped := Barons.new()
	if not shipped.to_dict().has("rivals"):
		return "the shipped world does not save its fleets"
	return "ok"


func test_fleet_state_round_trips_through_json() -> String:
	var f := RivalFleet.new("x")
	f.cr = 1234
	f.at = "mars"
	f.cargo = {"ORE": 12, "FRAG": 3}
	f.route = {"origin": "mars", "destination": "earth", "depart_round": 4, "arrival_round": 6, "commodity": "ORE", "qty": 12}
	f.last = {"round": 4, "station": "mars", "commodity": "ORE", "side": "BUY", "qty": 12, "price": 17}
	var g: RivalFleet = RivalFleet.from_dict(_json(f.to_dict()))
	if RunSave.canonical(g.to_dict()) != RunSave.canonical(f.to_dict()):
		return "fleet changed across JSON: %s vs %s" % [str(g.to_dict()), str(f.to_dict())]
	if not g.in_flight() or g.cargo_units() != 15 or typeof(g.route["arrival_round"]) != TYPE_INT:
		return "fleet reads are not ints after JSON"
	return "ok"


func test_a_saved_world_without_the_key_restores_without_fleets() -> String:
	var w := Barons.new()
	var d: Dictionary = _json(w.to_dict())
	d.erase("rivals")
	if not Barons.from_dict(d).rivals.is_empty():
		return "an old save gained fleets"
	var back: Barons = Barons.from_dict(_json(w.to_dict()))
	if back.rival_ids() != w.rival_ids():
		return "a save with fleets lost them"
	return "ok"


# --- route arbitrage ---

func test_a_fleet_scores_every_route_and_takes_the_best() -> String:
	var c := _world()
	var w: Barons = c["w"]
	var m: StationMarket = c["m"]
	var f: RivalFleet = w.rival(BLACKWATER)  # at Mars, cautious
	var p: Dictionary = Rivals.plan(w, f, m, 0)
	if p.is_empty():
		return "no plan from Mars at round 0"
	if str(p["destination"]) != "earth":
		return "only Earth has a second book, got %s" % str(p["destination"])
	var route: Dictionary = Transit.get_route("mars", "earth", 0)
	var fuel_px: int = (int(m.get_book("mars", "FUEL").bids[0].limit_price) + int(m.get_book("mars", "FUEL").asks[0].limit_price)) / 2
	var fuel_units: int = int(route["fuel"])
	var fuel_cr: int = Rivals._quote_fuel(m, "mars", fuel_units, fuel_units * fuel_px)
	var fixed: int = fuel_cr + int(route["toll"]) + w.docking_toll_due(BLACKWATER, "earth")
	var best_c: String = ""
	var best: int = -1000000
	for com in Transit.COMMODITIES:
		var o_ask: int = int(m.get_book("mars", com).asks[0].limit_price)
		var d_bid: int = int(m.get_book("earth", com).bids[0].limit_price)
		if d_bid <= o_ask:
			continue
		var q: Dictionary = m.sweep_quote("mars", com, "BUY", mini(60, f.cr / o_ask), float(d_bid - 1))
		var sell_q: Dictionary = m.sweep_quote("earth", com, "SELL", int(q["filled"]), 0.0)
		var sc: int = int(sell_q["cost"]) - int(q["cost"]) - fixed
		if sc > best:
			best = sc
			best_c = com
	if str(p["commodity"]) != best_c or int(p["score"]) != best:
		return "plan %s score %d, brute force %s score %d" % [str(p["commodity"]), int(p["score"]), best_c, best]
	if int(p["qty"]) <= 0 or int(p["qty"]) > 60:
		return "qty %d outside the hold" % int(p["qty"])
	if int(Rivals.plan(w, f, m, 0)["score"]) != best or str(Rivals.plan(w, f, m, 0)["commodity"]) != best_c:
		return "the same inputs planned differently"
	return "ok"


func test_a_route_that_does_not_clear_the_floor_is_not_sailed() -> String:
	var c := _world(84, {"min_profit_cr": 1000000})
	var w: Barons = c["w"]
	if not Rivals.plan(w, w.rival(KESSLER), c["m"], 0).is_empty():
		return "a fleet sailed under its profit floor"
	var broke := _world()
	(broke["w"] as Barons).rival(KESSLER).cr = 10
	if not Rivals.plan(broke["w"], broke["w"].rival(KESSLER), broke["m"], 0).is_empty():
		return "a fleet that cannot pay for fuel sailed"
	return "ok"


func test_cautious_needs_a_margin_that_bold_does_not() -> String:
	var c := _world(84, {"min_profit_cr": 1, "cautious_margin_bps": 9000})
	var w: Barons = c["w"]
	var m: StationMarket = c["m"]
	# Same cash and same spot (Mars): the cautious fleet wants 90% on its outlay, which no
	# real spread gives, while the bold one sails.
	w.rival(EMBER).cr = 20000
	w.rival(BLACKWATER).cr = 20000
	if Rivals.plan(w, w.rival(EMBER), m, 0).is_empty():
		return "the bold fleet did not sail"
	if not Rivals.plan(w, w.rival(BLACKWATER), m, 0).is_empty():
		return "the cautious fleet sailed without its margin"
	return "ok"


func test_a_fleet_buys_sails_and_sells_into_the_bids_on_arrival() -> String:
	var c := _world(84, {"decide_chance_bps": 10000})
	var w: Barons = c["w"]
	var m: StationMarket = c["m"]
	var f: RivalFleet = w.rival(EMBER)
	var cr0: int = f.cr
	var fresh := StationMarket.new()
	fresh.set_world(w)
	fresh.set_world_mods(w.market_mods())
	var events: Array = _round(c, 1)
	if not f.in_flight() or f.cargo_units() <= 0:
		return "ember did not sail with cargo: %s" % str(_kinds(events))
	var dep: Dictionary = {}
	for e in events:
		if e["kind"] == "rival_depart" and e["fleet"] == EMBER:
			dep = e
	if dep.is_empty() or str(dep["station"]) != "mars" or str(dep["destination"]) != "earth":
		return "no departure event for ember: %s" % str(_kinds(events))
	var com: String = str(dep["commodity"])
	if f.cr >= cr0 or _ask_units(m, "mars", com) >= _ask_units(fresh, "mars", com):
		return "the purchase left no dent in the origin asks"
	if int(f.route["arrival_round"]) != 1 + int(dep["rounds"]) or str(f.route["commodity"]) != com:
		return "route %s" % str(f.route)
	w.data["rivals"]["decide_chance_bps"] = 0  # no second sailing muddies the sale
	var cash_in_flight: int = f.cr
	var sold: bool = false
	var arrival: int = int(f.route["arrival_round"])
	for r in range(2, arrival + 1):
		var ev: Array = _round(c, r)
		for e in ev:
			if e["kind"] == "rival_trade" and e["fleet"] == EMBER and str(e["station"]) == "earth" and str(e["commodity"]) == com:
				sold = true
	if not sold:
		return "ember never sold at Earth by round %d" % arrival
	if f.cr <= cash_in_flight:
		return "the sale paid nothing (cr %d -> %d)" % [cash_in_flight, f.cr]
	return "ok"


func test_a_fleet_pays_the_belt_toll_and_never_opens_a_locked_station() -> String:
	var c := _world(84, {"decide_chance_bps": 10000})
	var w: Barons = c["w"]
	var m: StationMarket = c["m"]
	for r in range(1, 41):
		_round(c, r)
		for v in w.rival_voyages():
			if str(v["destination"]) in ["ceres", "luna"] or str(v["origin"]) in ["ceres", "luna"]:
				return "round %d: a fleet sailed to a station with no book: %s" % [r, str(v)]
	if m.has_book("ceres", "FUEL") or m.has_book("luna", "FUEL"):
		return "a fleet unlocked a station"
	# With Ceres open, a Mars fleet may take the belt lane: its CR drops by fuel and the toll.
	m.unlock_station("ceres")
	var f := RivalFleet.new("probe")
	f.at = "mars"
	f.cr = 20000
	var w2: Barons = c["w"]
	w2.rivals["probe"] = f
	w2.data["rivals"]["fleets"].append({"id": "probe", "name": "Probe", "home": "mars", "cr": 20000, "trait": "hauler", "stance": "bold"})
	var p: Dictionary = Rivals.plan(w2, f, m, 41)
	if p.is_empty():
		return "no plan with Ceres open"
	if str(p["destination"]) == "ceres" and int(p["toll_cr"]) != Transit.BELT_TOLL_CR:
		return "the belt lane carried no toll: %d" % int(p["toll_cr"])
	return "ok"


func test_the_fleet_step_never_touches_the_players_ledger() -> String:
	var c := _world(84, {"decide_chance_bps": 10000, "react_chance_bps": 10000})
	var rc: RunController = c["rc"]
	var cr0: int = rc.cr
	var before: Dictionary = rc.assess()
	for r in range(1, 41):
		_round(c, r)
	(c["w"] as Barons).react_to_departure(rc, c["m"], {"origin": "mars", "destination": "earth"})
	var after: Dictionary = rc.assess()
	if rc.cr != cr0 or int(after["total_debt"]) != int(before["total_debt"]) or bool(after["insolvent"]) != bool(before["insolvent"]):
		return "the fleets moved the player's CR or debt"
	if not (c["w"] as Barons).held_by(Takeover.PLAYER).is_empty() or rc.pending_bankruptcy:
		return "a fleet step changed the player's standing"
	return "ok"


# --- determinism (design doc 6.3) ---

func test_the_same_seed_gives_the_same_fleets_and_books() -> String:
	var a := _world(84, {"decide_chance_bps": 6000})
	var b := _world(84, {"decide_chance_bps": 6000})
	var ev_a: Array = []
	var ev_b: Array = []
	for r in range(1, 41):
		ev_a.append(_kinds(_round(a, r)))
		ev_b.append(_kinds(_round(b, r)))
	if ev_a != ev_b:
		return "events differ between two identical runs"
	if RunSave.canonical((a["w"] as Barons).to_dict()) != RunSave.canonical((b["w"] as Barons).to_dict()):
		return "fleet state differs between two identical runs"
	if RunSave.canonical((a["m"] as StationMarket).to_dict()) != RunSave.canonical((b["m"] as StationMarket).to_dict()):
		return "books differ between two identical runs"
	var other := _world(7, {"decide_chance_bps": 6000})
	var ev_o: Array = []
	for r in range(1, 41):
		ev_o.append(_kinds(_round(other, r)))
	if ev_o == ev_a:
		return "two run seeds moved the fleets alike"
	return "ok"


func test_draws_come_from_a_fresh_source_per_fleet_round_seed() -> String:
	for id in [KESSLER, EMBER]:
		for r in [3, 9]:
			var want: int = NativeDrawSource.new(StableHash.hash32("rival-%s-84-%d" % [id, r])).randint(0, 9999)
			if Rivals._draw("rival", id, 84, r).randint(0, 9999) != want or Rivals._draw("rival", id, 84, r).randint(0, 9999) != want:
				return "the %s round %d draw is not hash32('rival-<id>-<run_seed>-<round>')" % [id, r]
	var seen: Dictionary = {}
	for r in 12:
		seen[Rivals._draw("rival", KESSLER, 84, r).randint(0, 9999)] = true
	if seen.size() < 6:
		return "draws barely vary across rounds: %d distinct" % seen.size()
	if Rivals._draw("rival", KESSLER, 84, 5).randint(0, 9999) == Rivals._draw("rival", KESSLER, 7, 5).randint(0, 9999) and Rivals._draw("rival", KESSLER, 84, 6).randint(0, 9999) == Rivals._draw("rival", KESSLER, 7, 6).randint(0, 9999):
		return "the run seed does not reach the draws"
	return "ok"


func test_a_skipped_round_cannot_desync_the_draws() -> String:
	# No persistent stream: the roll for round 20 is the same whether or not 1..19 ran.
	var want: int = Rivals._draw("rival", EMBER, 84, 20).randint(0, 9999)
	for r in range(1, 20):
		Rivals._draw("rival", EMBER, 84, r).randint(0, 9999)
	return "ok" if Rivals._draw("rival", EMBER, 84, 20).randint(0, 9999) == want else "round 20 depends on earlier rounds"


# --- the departure reaction (decision 9.5) ---

func test_idle_fleets_react_to_a_departure_with_a_flagged_sailing() -> String:
	var c := _world(84, {"react_chance_bps": 10000})
	var w: Barons = c["w"]
	var events: Array = w.react_to_departure(c["rc"], c["m"], {"origin": "mars", "destination": "earth"})
	if events.is_empty():
		return "no fleet reacted"
	var seen: Array = []
	for e in events:
		if str(e["kind"]) != "rival_depart" or not bool(e.get("reaction", false)) or str(e.get("watched", "")) != "mars":
			return "a reaction event is not a flagged sailing: %s" % str(e)
		seen.append(e["fleet"])
	for id in seen:
		if not w.rival(id).in_flight():
			return "%s reacted but is not under way" % id
	var again: Array = w.react_to_departure(c["rc"], c["m"], {"origin": "mars", "destination": "earth"})
	for e in again:
		if seen.has(e["fleet"]):
			return "a fleet already under way reacted again"
	var quiet := _world(84, {"react_chance_bps": 0})
	if not (quiet["w"] as Barons).react_to_departure(quiet["rc"], quiet["m"], {"origin": "mars", "destination": "earth"}).is_empty():
		return "a fleet reacted at 0 bps"
	return "ok"


func test_the_departure_headline_follows_the_players_own() -> String:
	var rc := RunController.new(null, 84, null, {}, TPR)
	rc.world = Barons.for_new_run()
	rc.world.data["rivals"]["react_chance_bps"] = 10000
	var hud := OrbitalHUD.new(rc)
	var lp := M0Loop.new(hud)
	lp.dock_at("mars")
	rc.cr = 5000
	if not bool(rc.depart("earth")["ok"]):
		return "could not depart"
	var texts: Array = _texts(hud)  # newest first
	var tail: int = -1
	var own: int = -1
	for i in texts.size():
		if str(texts[i]).contains("answers your departure") and tail < 0:
			tail = i
		if str(texts[i]).contains("YOUR SHIP DEPARTS"):
			own = i
	if tail < 0:
		return "no rival headline on the player's departure: %s" % str(texts.slice(0, 6))
	if own < 0 or tail >= own:  # newest first
		return "the rival headline does not follow the player's own (tail %d, own %d)" % [tail, own]
	if not str(texts[tail]).contains("ARCADIA FOUNDRIES"):
		return "the headline does not name the station left: %s" % texts[tail]
	return "ok"


func test_spontaneous_trades_post_only_where_the_player_is_docked() -> String:
	var rc := RunController.new(null, 84, null, {}, TPR)
	rc.world = Barons.for_new_run()
	rc.world.data["rivals"]["decide_chance_bps"] = 10000
	var hud := OrbitalHUD.new(rc)
	var lp := M0Loop.new(hud)
	lp.dock_at("mars")
	lp.market.unlock_station("luna")
	lp._on_round_advanced(1)
	var texts: Array = _texts(hud)
	var posted: Array = texts.filter(func(t): return str(t).contains(" loads "))
	if posted.is_empty():
		return "nothing posted for a fleet loading at the player's dock: %s" % str(texts.slice(0, 6))
	for t in posted:
		if not str(t).contains("ARCADIA FOUNDRIES"):
			return "a trade away from the dock reached GalNet: %s" % t
	if rc.world.rival(KESSLER).route.is_empty():
		return "kessler (at Earth) should have sailed silently"
	if texts.any(func(t): return str(t).contains("KESSLER")):
		return "a sailing from Earth was announced to a player at Mars"
	return "ok"


# --- the desk, the map ---

func test_a_fill_on_the_players_book_leaves_a_tag_for_that_round_only() -> String:
	var rc := RunController.new(null, 84, null, {}, TPR)
	rc.world = Barons.for_new_run()
	var hud := OrbitalHUD.new(rc)
	var lp := M0Loop.new(hud)
	lp.dock_at("mars")
	if lp.rival_tag("mars", "ORE") != "":
		return "a tag before any trade"
	rc.world.rival(EMBER).last = {"round": 0, "station": "mars", "commodity": "ORE", "side": "BUY", "qty": 42, "price": 17}
	if lp.rival_tag("mars", "ORE") != "EMBER BOUGHT 42":
		return "tag '%s'" % lp.rival_tag("mars", "ORE")
	rc.world.rival(EMBER).last["side"] = "SELL"
	if lp.rival_tag("mars", "ORE") != "EMBER SOLD 42":
		return "tag '%s'" % lp.rival_tag("mars", "ORE")
	if lp.rival_tag("mars", "FRAG") != "" or lp.rival_tag("earth", "ORE") != "":
		return "the tag shows on a book the fleet did not trade"
	rc.sim_clock.total_ticks = TPR  # round 1
	if lp.rival_tag("mars", "ORE") != "":
		return "the tag outlived its round"
	return "ok"


func test_the_map_projects_fleets_in_flight() -> String:
	var rc := RunController.new(null, 84, null, {}, TPR)
	rc.world = Barons.for_new_run()
	var map := SolTacticalMap.new(rc)
	if not map.get_rival_transits().is_empty():
		return "fleets drawn while all are docked"
	rc.world.rival(KESSLER).route = {"origin": "earth", "destination": "mars", "depart_round": 0, "arrival_round": 2, "commodity": "FRAG", "qty": 10}
	rc.sim_clock.total_ticks = TPR / 2  # half a round in
	var v: Array = map.get_rival_transits()
	if v.size() != 1 or str(v[0]["fleet"]) != KESSLER:
		return "transits %s" % str(v)
	if absf(float(v[0]["progress"]) - 0.25) > 0.02:
		return "a quarter of the trip expected, got %.3f" % float(v[0]["progress"])
	var a: Vector2 = v[0]["start_pos"]
	var b: Vector2 = v[0]["end_pos"]
	if not (v[0]["pos"] as Vector2).is_equal_approx(a.lerp(b, float(v[0]["progress"]))):
		return "the hull is off its lane"
	rc.sim_clock.total_ticks = 5 * TPR
	if absf(float(map.get_rival_transits()[0]["progress"]) - 1.0) > 0.001:
		return "progress is not clamped at arrival"
	rc.world = null
	return "ok" if map.get_rival_transits().is_empty() else "fleets drawn with no world"


# --- distress bids (the Takeover seam) ---

func test_fleets_bid_only_after_the_baron_has_been_insolvent_a_while() -> String:
	var c := _world(84)
	var w: Barons = c["w"]
	var rc: RunController = c["rc"]
	w.state(ARES).strain = 1
	if not w.rival_bids(ARES, 5, 10, 100, rc).is_empty():
		return "bid on the first insolvent round"
	w.state(ARES).strain = 2
	if not w.rival_bids(ARES, 5, 10, 100).is_empty():
		return "bid with no run seed"
	var cr0: int = w.rival(BLACKWATER).cr + w.rival(EMBER).cr + w.rival(KESSLER).cr
	var bids: Array = w.rival_bids(ARES, 5, 10, 100, rc)
	if bids.is_empty():
		return "no bids at strain 2"
	var last: String = ""
	for b in bids:
		if str(b["buyer"]) <= last:
			return "bids are not in sorted id order: %s" % str(bids)
		last = str(b["buyer"])
		if int(b["max_price"]) > w.share_value(ARES, str(b["buyer"]), rc) or int(b["qty"]) > 100:
			return "bid out of bounds: %s" % str(b)
	# A bid takes no CR: the clearing does.
	if cr0 != w.rival(BLACKWATER).cr + w.rival(EMBER).cr + w.rival(KESSLER).cr:
		return "bidding spent CR"
	return "ok"


func test_a_distressed_baron_sells_its_lot_to_a_fleet_through_the_takeover_core() -> String:
	var c := _world(84, {"decide_chance_bps": 0})
	var w: Barons = c["w"]
	var rc: RunController = c["rc"]
	w.add_debt(ARES, int(w.assess_baron(ARES)["liquidation_value"]) + 5000)
	var sold: bool = false
	for r in range(1, 6):
		rc.sim_clock.total_ticks = r * TPR
		for e in w.advance_round(r, rc, c["m"]):
			if str(e["kind"]) == "shares" and str(e["buyer"]) in w.rival_ids():
				sold = true
	if not sold:
		return "no fleet bought shares in five insolvent rounds: %s" % str(w.state(ARES).shares)
	var held: int = 0
	for id in w.rival_ids():
		held += int(w.state(ARES).shares.get(id, 0))
	if held <= 0 or int(w.state(ARES).shares.get(Takeover.PLAYER, 0)) != 0:
		return "shares %s" % str(w.state(ARES).shares)
	return "ok"


# --- the shipped loop: save / restore / pins ---

## The shipped world, fleets on, played as test_market_wiring's _world_run.
func _fleet_run(p_seed: int, frames: int = 1500) -> Replay.Session:
	var s := Replay.Session.new(p_seed, {}, Replay.DEFAULT_FRAME_DELTA, TPR, true)
	s.dispatch(M0Loop.ACT_TAB_NEXT)
	_advance(s, 40)
	s.dispatch(M0Loop.ACT_RIGHT)
	s.dispatch(M0Loop.ACT_SUBMIT)
	_advance(s, 300)
	s.loop.dock_at("ceres")
	s.dispatch(M0Loop.ACT_SUBMIT)
	_advance(s, frames)
	return s


func _advance(s: Replay.Session, n: int) -> void:
	for i in n:
		if s.loop.overlay_state == M0Loop.OVERLAY_CRISIS:
			s.loop.acknowledge_crisis()
		elif s.loop.overlay_state == M0Loop.OVERLAY_CONTRACT:
			s.loop.decline_contract()
		s.advance()


func test_the_shipped_world_hash_with_fleets_is_pinned() -> String:
	var got := {84: _fleet_run(84), 7: _fleet_run(7)}
	if got[84].state_hash() != RIVAL_WORLD_HASH_SEED_84:
		return "seed 84 fleet-world hash moved: %s" % got[84].state_hash()
	if got[7].state_hash() != RIVAL_WORLD_HASH_SEED_7:
		return "seed 7 fleet-world hash moved: %s" % got[7].state_hash()
	for sd in got:
		var w: Barons = (got[sd] as Replay.Session).controller.world
		var moved: bool = false
		for id in w.rival_ids():
			if w.rival(id).cr != int(w.rival_def(id)["cr"]) or not w.rival(id).last.is_empty():
				moved = true
		if not moved:
			return "seed %d: the pinned run never moved a fleet" % sd
	return "ok"


func test_the_fleet_run_is_repeatable_and_fleets_change_the_hash() -> String:
	var a := _fleet_run(84)
	if a.state_hash() != _fleet_run(84).state_hash():
		return "the same fleet run hashed twice differently"
	var bare := Replay.Session.new(84, {}, Replay.DEFAULT_FRAME_DELTA, TPR, true)
	bare.controller.world.rivals.clear()
	bare.dispatch(M0Loop.ACT_TAB_NEXT)
	_advance(bare, 40)
	bare.dispatch(M0Loop.ACT_RIGHT)
	bare.dispatch(M0Loop.ACT_SUBMIT)
	_advance(bare, 300)
	bare.loop.dock_at("ceres")
	bare.dispatch(M0Loop.ACT_SUBMIT)
	_advance(bare, 1500)
	if bare.state_hash() == a.state_hash():
		return "taking the fleets out did not change the hash"
	return "ok"


func test_save_load_then_continue_equals_the_uninterrupted_run_with_fleets() -> String:
	for p_seed in [84, 7]:
		var whole := _fleet_run(p_seed)
		var split := Replay.Session.new(p_seed, {}, Replay.DEFAULT_FRAME_DELTA, TPR, true)
		split.dispatch(M0Loop.ACT_TAB_NEXT)
		_advance(split, 40)
		split.dispatch(M0Loop.ACT_RIGHT)
		split.dispatch(M0Loop.ACT_SUBMIT)
		_advance(split, 300)
		split.loop.dock_at("ceres")
		split.dispatch(M0Loop.ACT_SUBMIT)
		_advance(split, 700)
		var cap: Dictionary = RunSave.capture(split.controller, split.loop.market, split.bags)
		if not (cap["world"] as Dictionary).has("rivals"):
			return "seed %d: the capture has no fleets" % p_seed
		var via_json: Dictionary = RunSave.restore(_json(cap))
		if not bool(via_json["ok"]) or RunSave.state_hash(via_json["controller"], via_json["market"], via_json["bags"]) != split.state_hash():
			return "seed %d: the save file round trip changed the hash" % p_seed
		var r: Dictionary = RunSave.restore(cap.duplicate(true))
		var rc: RunController = r["controller"]
		if RunSave.state_hash(rc, r["market"], r["bags"]) != split.state_hash():
			return "seed %d: hash changed across the save" % p_seed
		var hud := OrbitalHUD.new(rc)
		var lp := M0Loop.new(hud)
		lp.set_market(r["market"])
		lp.sync_hud_to_ship()
		hud.set_station(rc.docked_at)
		for i in 800:
			if lp.overlay_state == M0Loop.OVERLAY_CRISIS:
				lp.acknowledge_crisis()
			elif lp.overlay_state == M0Loop.OVERLAY_CONTRACT:
				lp.decline_contract()
			lp.advance(Replay.DEFAULT_FRAME_DELTA)
		if RunSave.state_hash(rc, lp.market, r["bags"]) != whole.state_hash():
			return "seed %d: save/load/continue diverged from the uninterrupted run" % p_seed
	return "ok"


func test_a_fleet_world_recording_replays_to_the_same_hash() -> String:
	var s: Replay.Session = Replay.start_recording(84, {}, Replay.DEFAULT_FRAME_DELTA, TPR, true)
	s.dispatch(M0Loop.ACT_TAB_NEXT)
	s.advance_frames(40)
	s.dispatch(M0Loop.ACT_RIGHT)
	s.dispatch(M0Loop.ACT_SUBMIT)
	s.advance_frames(400)
	var res: Dictionary = Replay.replay(_json(s.to_recording()))
	if not bool(res["ok"]):
		return "replay failed: %s (expected %s, actual %s)" % [res["error"], res["expected"], res["actual"]]
	return "ok"


func test_sail_reserves_fuel_before_buying_fuel_cargo() -> String:
	var c := _world(84, {"decide_chance_bps": 0})
	var w: Barons = c["w"]
	var m: StationMarket = c["m"]
	var book := OrderBook.new("FUEL")
	book.insert_order(Order.new("f-1", "ares_heavy", "FUEL", "ask", 10, 10, 1))
	book.insert_order(Order.new("f-2", "ares_heavy", "FUEL", "ask", 10, 20, 2))
	book.insert_order(Order.new("f-3", "ares_heavy", "FUEL", "ask", 10, 30, 3))
	m.books["earth:FUEL"] = book

	var f: RivalFleet = w.rival(KESSLER)
	f.at = "earth"
	f.cargo = {}
	f.route = {}
	var toll: int = 25
	# Exact budget for 10 departure fuel @ 10 (100) + 10 cargo FUEL @ 20 (200) + toll (25).
	f.cr = 325
	var plan := {
		"destination": "mars", "commodity": "FUEL", "qty": 10, "limit": 35,
		"score": 100, "fuel_cr": 100, "fuel_units": 10, "toll_cr": toll, "rounds": 2,
	}
	var events: Array = []
	Rivals._sail(w, f, plan, m, 1, events)
	if not f.in_flight():
		return "expected fleet to depart with reserved fuel + cargo"
	if int(f.cargo.get("FUEL", 0)) != 10:
		return "expected 10 FUEL cargo, got %s" % str(f.cargo)
	# Cargo must have filled at 20 CR (after departure fuel took the 10 CR level).
	if int(f.last.get("price", 0)) != 20:
		return "expected FUEL cargo price 20 after fuel reserve, got %s" % str(f.last)
	if f.cr != 0:
		return "expected exact remaining CR 0 (100 fuel + 200 cargo + 25 toll), got %d" % f.cr
	# Only the 10 @ 30 level should remain on the FUEL book.
	if _ask_units(m, "earth", "FUEL") != 10:
		return "expected 10 ask units left on earth:FUEL, got %d" % _ask_units(m, "earth", "FUEL")

	# Now test abort when fuel reservation leaves insufficient budget for even 1 unit of FUEL cargo:
	var book2 := OrderBook.new("FUEL")
	book2.insert_order(Order.new("g-1", "ares_heavy", "FUEL", "ask", 10, 10, 1))
	book2.insert_order(Order.new("g-2", "ares_heavy", "FUEL", "ask", 10, 20, 2))
	m.books["earth:FUEL"] = book2
	f.at = "earth"
	f.cargo = {}
	f.route = {}
	f.cr = 135  # 100 fuel + 25 toll = 125, leaving 10 < 20 for cargo
	var events2: Array = []
	Rivals._sail(w, f, plan, m, 2, events2)
	if f.in_flight() or not events2.is_empty():
		return "expected abort when fuel reserve exhausts cargo budget: route=%s events=%s" % [str(f.route), str(events2)]
	if f.cr != 135:
		return "aborted departure must not spend CR: got %d" % f.cr
	if _ask_units(m, "earth", "FUEL") != 20:
		return "aborted departure must not mutate FUEL book: left=%d" % _ask_units(m, "earth", "FUEL")

	# Also test budget clamping when post-fuel ask prices allow only a partial cargo qty:
	f.cr = 275  # 100 fuel + 25 toll = 125, leaving 150 -> fits 7 @ 20 (140), leaves 10 CR
	var events3: Array = []
	Rivals._sail(w, f, plan, m, 3, events3)
	if not f.in_flight() or int(f.cargo.get("FUEL", 0)) != 7 or f.cr != 10:
		return "expected clamped partial FUEL departure (7 cargo, 10 CR left), got cargo=%s cr=%d route=%s" % [str(f.cargo), f.cr, str(f.route)]
	return "ok"


func test_plan_quotes_fuel_ladder_and_sail_clamps_non_fuel_cargo_spend() -> String:
	var c := _world(84, {"decide_chance_bps": 0})
	var w: Barons = c["w"]
	var m: StationMarket = c["m"]
	# Steeply ascending FUEL ask ladder so _quote_fuel exceeds single-point _mid("FUEL") * units.
	var fuel_book := OrderBook.new("FUEL")
	fuel_book.insert_order(Order.new("fb-1", "ares_heavy", "FUEL", "bid", 10, 8, 1))
	fuel_book.insert_order(Order.new("fa-1", "ares_heavy", "FUEL", "ask", 1, 10, 2))
	fuel_book.insert_order(Order.new("fa-2", "ares_heavy", "FUEL", "ask", 20, 40, 3))
	m.books["mars:FUEL"] = fuel_book
	var f: RivalFleet = w.rival(EMBER)
	f.at = "mars"
	f.cr = 20000
	var p: Dictionary = Rivals.plan(w, f, m, 0)
	if p.is_empty():
		return "expected a valid plan with steep FUEL ask ladder"
	var route: Dictionary = Transit.get_route("mars", str(p["destination"]), 0)
	var fu: int = int(route["fuel"])
	var fuel_mid: int = Rivals._mid(m, "mars", "FUEL")
	var expected_quote: int = Rivals._quote_fuel(m, "mars", fu, fu * fuel_mid)
	if int(p["fuel_cr"]) != expected_quote or expected_quote == fu * fuel_mid:
		return "plan did not use _quote_fuel ladder sweep: got=%d expected=%d mid_est=%d" % [int(p["fuel_cr"]), expected_quote, fu * fuel_mid]

	# Non-FUEL cargo clamping in _sail(): f.cr covers fuel + toll + only 3 units of ORE @ 20.
	var ore_book := OrderBook.new("ORE")
	ore_book.insert_order(Order.new("oa-1", "ares_heavy", "ORE", "ask", 10, 20, 1))
	m.books["mars:ORE"] = ore_book
	var fuel_book2 := OrderBook.new("FUEL")
	fuel_book2.insert_order(Order.new("fb2", "ares_heavy", "FUEL", "ask", 10, 10, 1))
	m.books["mars:FUEL"] = fuel_book2
	f.at = "mars"
	f.cargo = {}
	f.route = {}
	var toll: int = 25
	# 5 fuel @ 10 = 50, toll = 25, cargo budget = 70 -> fits 3 ORE @ 20 = 60, leaves 10 CR.
	f.cr = 145
	var ore_plan := {
		"destination": "earth", "commodity": "ORE", "qty": 10, "limit": 30,
		"score": 100, "fuel_cr": 50, "fuel_units": 5, "toll_cr": toll, "rounds": 2,
	}
	var ev: Array = []
	Rivals._sail(w, f, ore_plan, m, 1, ev)
	if not f.in_flight() or int(f.cargo.get("ORE", 0)) != 3 or f.cr != 10:
		return "expected non-FUEL cargo clamped to 3 ORE and 10 CR left, got cargo=%s cr=%d" % [str(f.cargo), f.cr]
	return "ok"


func test_plan_skips_spread_negative_route_even_when_mid_is_positive() -> String:
	var c := _world(84, {"min_profit_cr": 60})
	var w: Barons = c["w"]
	var m: StationMarket = c["m"]
	# Replace books with a wide-spread trap: raw mid difference is +25/unit,
	# but executable BUY ask (22) -> SELL bid (23) only yields +1/unit (< fixed + min_profit_cr).
	var keep_books: Dictionary = {}
	for com in Transit.COMMODITIES:
		var ob := OrderBook.new(com)
		var db := OrderBook.new(com)
		ob.insert_order(Order.new("ob-%s" % com, "ares_heavy", com, "bid", 60, 10, 1))
		ob.insert_order(Order.new("oa-%s" % com, "ares_heavy", com, "ask", 60, 22, 2))
		db.insert_order(Order.new("db-%s" % com, "sol_central", com, "bid", 60, 23, 3))
		db.insert_order(Order.new("da-%s" % com, "sol_central", com, "ask", 60, 60, 4))
		keep_books["mars:" + com] = ob
		keep_books["earth:" + com] = db
	m.books = keep_books
	var f: RivalFleet = w.rival(EMBER)
	f.at = "mars"
	f.cr = 20000
	var p: Dictionary = Rivals.plan(w, f, m, 0)
	if not p.is_empty():
		return "expected fleet to skip spread-negative route despite positive mid diff, got %s" % str(p)
	# Also verify thin dest bid depth prevents sailing when executable SELL only covers partial qty.
	var thin_db := OrderBook.new("ORE")
	thin_db.insert_order(Order.new("tdb-1", "sol_central", "ORE", "bid", 1, 50, 1))
	thin_db.insert_order(Order.new("tda-1", "sol_central", "ORE", "ask", 60, 60, 2))
	m.books["earth:ORE"] = thin_db
	var thin_ob := OrderBook.new("ORE")
	thin_ob.insert_order(Order.new("tob-1", "ares_heavy", "ORE", "bid", 60, 10, 1))
	thin_ob.insert_order(Order.new("toa-1", "ares_heavy", "ORE", "ask", 60, 20, 2))
	m.books["mars:ORE"] = thin_ob
	if not Rivals.plan(w, f, m, 0).is_empty():
		return "expected fleet to skip thin-bid trap where 60 units cannot profitably sell into 1 bid"
	return "ok"


func test_hauler_trait_has_bonus_capacity_and_decide_chance() -> String:
	var c := _world(84)
	var w: Barons = c["w"]
	var hauler_cap: int = Rivals.capacity_for(w, w.rival(EMBER))
	var other_cap: int = Rivals.capacity_for(w, w.rival(BLACKWATER))
	if hauler_cap != 90 or other_cap != 60:
		return "expected hauler=90 vs other=60 capacity, got %d vs %d" % [hauler_cap, other_cap]
	if Rivals.decide_chance_for(w, EMBER) <= Rivals.decide_chance_for(w, BLACKWATER):
		return "expected hauler decide chance > non-hauler: %d vs %d" % [Rivals.decide_chance_for(w, EMBER), Rivals.decide_chance_for(w, BLACKWATER)]
	return "ok"


func test_sponsor_bounty_wires_piracy_roll_and_can_reach_rival_bankrupt() -> String:
	var c := _world(84, {"decide_chance_bps": 10000})
	var rc: RunController = c["rc"]
	var w: Barons = c["w"]
	var m: StationMarket = c["m"]
	rc.cr = 50000
	var f: RivalFleet = w.rival(EMBER)
	f.at = "mars"
	f.cr = 5000
	var sp: Dictionary = w.sponsor_bounty(rc, EMBER)
	if not bool(sp.get("ok", false)):
		return "sponsor_bounty failed: %s" % str(sp)
	var contract_before: Dictionary = w.bounty_on_fleet(EMBER, 1)
	if contract_before.is_empty():
		return "missing bounty contract on ember_haulage"
	var saw_pirated: bool = false
	var saw_bankrupt: bool = false
	f.cr = 6000  # solvent with 60 MACHINERY cargo (liq ~6636 >= debt 6000)
	var start_cr: int = f.cr
	for r in range(1, 60):
		f.at = "mars"
		f.route = {}
		f.cargo = {"MACHINERY": 60}
		var evs: Array = []
		Rivals._sail(w, f, {"destination": "ceres", "commodity": "MACHINERY", "qty": 1, "limit": 999, "score": 100, "fuel_cr": 0, "fuel_units": 0, "toll_cr": 0, "rounds": 1}, m, r, evs, rc)
		for e in evs:
			if str(e.get("kind", "")) == "rival_pirated" and str(e.get("fleet", "")) == EMBER:
				saw_pirated = true
		for he in Rivals.advance_health(w, r):
			if str(he.get("kind", "")) == "rival_bankrupt" and str(he.get("fleet", "")) == EMBER:
				saw_bankrupt = true
				break
		if saw_bankrupt:
			break
	if not saw_pirated:
		return "expected rival_pirated event when bounty-sponsored fleet sailed"
	if f.cr >= start_cr:
		return "expected piracy ransoms to drain fleet CR from %d, got %d" % [start_cr, f.cr]
	if not saw_bankrupt:
		return "expected sustained piracy to push fleet to rival_bankrupt"
	return "ok"


func test_press_tips_include_destination_commodity_and_crisis_preview() -> String:
	var p := MetaProfile.new()
	p.consultants = ["press"] as Array[String]
	var rc := RunController.new(p, 84, null, {}, TPR)
	rc.world = Barons.for_new_run()
	rc.crisis_deck = CrisisDeck.new(rc.run_seed)
	var m := StationMarket.new()
	m.set_world(rc.world)
	m.set_world_mods(rc.world.market_mods())
	var found: Dictionary = {}
	for rd in range(1, 30):
		var tips: Array = Rivals.press_tips(rc.world, rd, rc, m)
		if not tips.is_empty():
			found = tips[0]
			break
	if found.is_empty():
		return "no press tips generated across 30 rounds"
	for key in ["destination", "commodity", "crisis_preview"]:
		if not found.has(key):
			return "press tip missing '%s': %s" % [key, str(found)]
	if not (found["crisis_preview"] is Dictionary) or not (found["crisis_preview"] as Dictionary).has("odds_bps"):
		return "press tip crisis_preview malformed: %s" % str(found["crisis_preview"])
	if str(found["destination"]) == "" or str(found["commodity"]) == "":
		return "expected non-empty destination and commodity with market passed: %s" % str(found)
	return "ok"


func test_try_bounty_skips_escorted_departure() -> String:
	var c := _world(21, {"bounty_chance_bps": 10000, "react_chance_bps": 0, "decide_chance_bps": 0})
	var rc: RunController = c["rc"]
	var w: Barons = c["w"]
	var m: StationMarket = c["m"]
	m.unlock_station("ceres")
	rc.cr = 50000
	rc.cargo = {"MACHINERY": 80}
	var events: Array = []
	Rivals._try_bounty(w, rc, {"origin": "mars", "destination": "ceres", "rounds": 2, "escort": true}, Rivals.settings(w), 0, events)
	if not events.is_empty() or not w.bounty_on_player(0).is_empty():
		return "escorted departure must not trigger privateer bounty: events=%s bounty=%s" % [str(events), str(w.bounty_on_player(0))]
	# Unescorted departure with the same setup still hires normally.
	Rivals._try_bounty(w, rc, {"origin": "mars", "destination": "ceres", "rounds": 2, "escort": false}, Rivals.settings(w), 0, events)
	if events.is_empty() or w.bounty_on_player(0).is_empty():
		return "unescorted departure should still allow privateer bounty"
	return "ok"


func test_rival_front_run_direct_delegation() -> String:
	var c := _world(22, {"front_run_chance_bps": 10000, "bounty_trace_bps": 10000})
	var rc: RunController = c["rc"]
	var w: Barons = c["w"]
	var fid: String = w.rival_ids()[0]
	var f: RivalFleet = w.rival(fid)
	f.front = {"station": "mars", "commodity": "ORE", "depth_bps": 6000, "until_round": 5}
	if Rivals.mods_of(f) != RivalFrontRun.mods_of(f):
		return "Rivals.mods_of diverged from RivalFrontRun.mods_of"
	if Rivals.front_on(w, "mars", "ORE") != RivalFrontRun.front_on(w, "mars", "ORE"):
		return "Rivals.front_on diverged from RivalFrontRun.front_on"
	var evs_direct: Array = RivalFrontRun.front_arrivals(w, 5, rc)
	if not f.front.is_empty() or not evs_direct.is_empty():
		return "expected front_arrivals to expire standing front-run cleanly"
	return "ok"


func test_run_controller_and_m0_loop_sponsor_bounty_flow() -> String:
	var c := _world(283)
	var rc: RunController = c["rc"]
	var w: Barons = c["w"]
	rc.cr = 10000
	var hud := OrbitalHUD.new(rc)
	var lp := M0Loop.new(hud)
	lp.market = c["m"]
	lp.set_tab(M0Loop.Tab.FLEET)

	# Without world attached, sponsor_bounty fails cleanly.
	var bare_rc := RunController.new(null, 283)
	var no_world: Dictionary = bare_rc.sponsor_bounty(EMBER)
	if bool(no_world["ok"]) or str(no_world["reason"]) != "NO_WORLD":
		return "expected NO_WORLD without attached barons, got %s" % str(no_world)

	var st0: Dictionary = lp.rival_bounty_state()
	if not bool(st0["available"]) or not bool(st0["can_sponsor"]) or int(st0["cost_cr"]) != Piracy.PRIV_COST:
		return "unexpected initial rival_bounty_state: %s" % str(st0)
	var fid: String = str(st0["fleet_id"])
	var cr_before: int = rc.cr
	var ok_act: bool = lp.dispatch_action(M0Loop.ACT_SPONSOR_BOUNTY)
	if not ok_act or rc.cr != cr_before - Piracy.PRIV_COST or w.bounty_on_fleet(fid, rc.get_current_round()).is_empty():
		return "ACT_SPONSOR_BOUNTY failed: ok=%s cr=%d target=%s" % [str(ok_act), rc.cr, fid]
	var st1: Dictionary = lp.rival_bounty_state()
	if not bool(st1["active_bounty"]) or bool(st1["can_sponsor"]):
		return "expected active_bounty=true can_sponsor=false after sponsor: %s" % str(st1)
	var saw_hl := false
	for h in hud.galnet_headlines:
		if str(h.get("key", "")) == "HL_BOUNTY_SPONSORED":
			saw_hl = true
	if not saw_hl:
		return "expected HL_BOUNTY_SPONSORED headline: %s" % str(hud.galnet_headlines)
	# Cycle to another fleet while contract is active -> blocked by CONTRACT_ACTIVE.
	var next_fid: String = lp.cycle_bounty_target(1)
	if next_fid == fid:
		return "expected cycle_bounty_target to switch fleets"
	var st2: Dictionary = lp.rival_bounty_state()
	if bool(st2["can_sponsor"]) or str(st2["reason"]) != "CONTRACT_ACTIVE":
		return "expected CONTRACT_ACTIVE for second fleet while bounty active: %s" % str(st2)
	return "ok"
