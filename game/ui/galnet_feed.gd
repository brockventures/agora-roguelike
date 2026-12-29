class_name GalnetFeed
extends RefCounted
## GalNet ticker headline formatters and market-board tag helpers extracted from
## `res://ui/m0_loop.gd` (#229, #256). Presentation only: nothing here writes sim
## state, saves or hashes.


## Turns a baron world event (Barons.advance_round / accept / deliver / rivals /
## corridors) into its GalNet ticker line(s).
static func post_baron_headline(hud: OrbitalHUD, controller: RunController, e: Dictionary) -> void:
	if hud == null:
		return
	if str(e.get("kind", "")).begins_with("rival_"):
		post_rival_headline(hud, controller, e)
		return
	if str(e.get("kind", "")).begins_with("corridor_"):
		post_corridor_headline(hud, e)
		return
	var who: Dictionary = Loc.maker_arg(str(e.get("baron", "")))
	var com: Dictionary = Loc.commodity_arg(str(e.get("commodity", "")))
	match str(e.get("kind", "")):
		"offer":
			hud.post_headline_tr("HL_ARES_OFFER", [who, int(e["qty"]), com, Loc.station_arg(str(e["station"])), int(e["rounds"]), int(e["total"])], "MARKET", "WARNING")
		"accepted":
			hud.post_headline_tr("HL_ARES_ACCEPTED", [who, int(e["qty"]), com, int(e["due_round"])], "MARKET", "INFO")
		"delivered":
			hud.post_headline_tr("HL_ARES_DELIVERED", [who, int(e["qty"]), com, int(e["paid"])], "MARKET", "INFO")
		"squeeze":
			hud.post_headline_tr("HL_ARES_SQUEEZE", [who, Loc.station_arg(str(e["station"])), com, int(e["price_bps"]) / 100], "CRISIS", "WARNING")
		"heat_queued":
			hud.post_headline_tr("HL_HEAT_QUEUED", [who, int(e["heat"])], "CRISIS", "WARNING")
		"retaliation":
			# The deck already posted the event's own headline when it was injected; the
			# line here is only for the fine that the player's own choices made fatal.
			if bool(e.get("forced_ch11", false)):
				hud.post_headline_tr("HL_BARON_RETALIATION_CH11", [who], "INSOLVENCY", "CRITICAL")
		"hoard":
			hud.post_headline_tr("HL_TITAN_HOARD", [who, com, Loc.station_arg(str(e["station"]))], "MARKET", "INFO")
		"corner":
			hud.post_headline_tr("HL_TITAN_CORNER", [who, com, Loc.station_arg(str(e["station"])), int(e["price_bps"]) / 100], "CRISIS", "WARNING")
		"release":
			hud.post_headline_tr("HL_TITAN_RELEASE", [who, com, Loc.station_arg(str(e["station"])), -int(e["price_bps"]) / 100], "MARKET", "INFO")
		"spoil":
			hud.post_headline_tr("HL_TITAN_SPOIL", [who, int(e["qty"]), com], "MARKET", "INFO")
		"auction_open":
			hud.post_headline_tr("HL_SOL_OPEN", [who, com, Loc.station_arg(str(e["station"])), int(e["ref"]), int(e["close_round"])], "MARKET", "INFO")
		"auction_clear":
			hud.post_headline_tr("HL_SOL_CLEAR", [who, com, int(e["price"]), int(e["ref"]), int(e["qty"])], "MARKET", "INFO")
		"auction_lapse":
			if int(e["price"]) < 0:
				hud.post_headline_tr("HL_SOL_NOCROSS", [who, com, int(e["qty"])], "MARKET", "WARNING")
			else:
				hud.post_headline_tr("HL_SOL_LAPSE", [who, int(e["qty"]), com, int(e["price"])], "MARKET", "WARNING")
		"lever_corner":
			if int(e["round"]) == 1:
				hud.post_headline_tr("HL_CORNER", [who, com, int(e["from_stock"]), int(e["cost"])], "MARKET", "WARNING")
			if int(e["unpaid"]) > 0:
				hud.post_headline_tr("HL_CORNER_UNPAID", [who, int(e["unpaid"])], "INSOLVENCY", "WARNING")
		"lever_corner_end":
			hud.post_headline_tr("HL_CORNER_END", [who, com], "MARKET", "INFO")
		"lever_margin":
			hud.post_headline_tr("HL_LEVER_MARGIN", [who, int(e["units"]), int(e["proceeds"]), int(e["deficiency"])], "INSOLVENCY", "CRITICAL")
		"credit_open":
			hud.post_headline_tr("HL_CREDIT_OPEN", [who, int(e["principal"]), int(e["rate_bps"]) / 100, int(e["due"]), int(e["due_round"])], "DEBT", "INFO")
		"credit_repaid":
			hud.post_headline_tr("HL_CREDIT_REPAID", [who, int(e["due"])], "DEBT", "INFO")
		"credit_default":
			hud.post_headline_tr("HL_CREDIT_DEFAULT", [who, int(e["due"])], "INSOLVENCY", "WARNING")
		"distress":
			hud.post_headline_tr("HL_DISTRESS", [who, int(e["qty"]), int(e["px"]), int(e["cap"])], "INSOLVENCY", "WARNING")
		"auction":
			if bool(e.get("forced", false)):
				hud.post_headline_tr("HL_AUCTION_FORCED", [who, int(e["qty"]), int(e["px"])], "INSOLVENCY", "WARNING")
			else:
				hud.post_headline_tr("HL_AUCTION_CLEARED", [who, int(e["qty"]), int(e["px"]), int(e["reserve"])], "INSOLVENCY", "WARNING")
		"control_lost":
			hud.post_headline_tr("HL_CONTROL_LOST", [Loc.maker_arg(str(e.get("fleet", ""))), who], "INSOLVENCY", "WARNING")
		"shares":
			if str(e.get("buyer", "")) == Takeover.PLAYER and bool(e.get("tender", false)):
				hud.post_headline_tr("HL_TENDER_BOUGHT", [int(e["qty"]), who, int(e["px"]), int(e["held"]), int(e["threshold"])], "MARKET", "INFO")
			elif str(e.get("buyer", "")) == Takeover.PLAYER:
				hud.post_headline_tr("HL_SHARES_BOUGHT", [int(e["qty"]), who, int(e["px"]), int(e["held"]), int(e["threshold"])], "MARKET", "INFO")
			else:
				hud.post_headline_tr("HL_SHARES_SOLD", [who, int(e["qty"]), Loc.maker_arg(str(e.get("buyer", ""))), int(e["px"])], "MARKET", "INFO")
		"takeover":
			if str(e.get("holder", "")) == Takeover.PLAYER:
				hud.post_headline_tr("HL_TAKEOVER", [who, int(e["treasury"]), int(e["debt"])], "INSOLVENCY", "CRITICAL")
				if bool(e.get("forced_ch11", false)):
					hud.post_headline_tr("HL_TAKEOVER_FORCED", [who], "INSOLVENCY", "CRITICAL")
			else:
				hud.post_headline_tr("HL_TAKEOVER_OTHER", [who, Loc.maker_arg(str(e.get("holder", "")))], "INSOLVENCY", "WARNING")
		"bankrupt":
			var holder: String = str(e.get("holder", ""))
			if holder == Takeover.PLAYER:
				hud.post_headline_tr("HL_BANKRUPT_PLAYER", [who, int(e["liquidation"]), int(e["owed"]), int(e["recovered"])], "INSOLVENCY", "CRITICAL")
			elif holder != "":
				hud.post_headline_tr("HL_BANKRUPT_OTHER", [who, int(e["liquidation"]), int(e["owed"]), Loc.maker_arg(holder)], "INSOLVENCY", "CRITICAL")
			else:
				hud.post_headline_tr("HL_BANKRUPT_NONE", [who, int(e["liquidation"]), int(e["owed"])], "INSOLVENCY", "CRITICAL")
		"forfeit":
			hud.post_headline_tr("HL_FORFEIT", [who], "INSOLVENCY", "WARNING")
		"missed":
			hud.post_headline_tr("HL_ARES_MISSED", [who, int(e["penalty"])], "DEBT", "CRITICAL")
			if bool(e.get("forced_ch11", false)):
				hud.post_headline_tr("HL_ARES_RETALIATION", [who], "INSOLVENCY", "CRITICAL")


## GalNet lines for the rival fleets (Epic 3 task 10). A sailing that answers the
## player's departure always posts, as one line that leads with what the fleet saw. A
## spontaneous sailing or sale posts only where the player is docked, so the ticker is not
## buried by trades the player cannot act on; the map shows every fleet in flight.
static func post_rival_headline(hud: OrbitalHUD, controller: RunController, e: Dictionary) -> void:
	if hud == null:
		return
	var fleet: Dictionary = Loc.maker_arg(str(e.get("fleet", "")))
	var station: Dictionary = Loc.station_arg(str(e.get("station", "")))
	var com: Dictionary = Loc.commodity_arg(str(e.get("commodity", "")))
	var here: bool = controller != null and controller.docked_at == str(e.get("station", ""))
	match str(e.get("kind", "")):
		"rival_depart":
			var dest: Dictionary = Loc.station_arg(str(e["destination"]))
			if bool(e.get("reaction", false)):
				hud.post_headline_tr("HL_RIVAL_REACT", [fleet, Loc.station_arg(str(e.get("watched", ""))), int(e["qty"]), com, dest], "MARKET", "WARNING")
			elif here:
				hud.post_headline_tr("HL_RIVAL_DEPART", [fleet, int(e["qty"]), com, station, dest], "MARKET", "INFO")
		"rival_frontrun":
			hud.post_headline_tr("HL_RIVAL_FRONTRUN", [fleet, com, station, (10000 - int(e["depth_bps"])) / 100, int(e["rounds"])], "MARKET", "WARNING")
		"rival_bankrupt":
			hud.post_headline_tr("HL_RIVAL_BANKRUPT", [fleet, int(e["shares"])], "INSOLVENCY", "CRITICAL")
		"rival_bounty_traced":
			hud.post_headline_tr("HL_RIVAL_BOUNTY_TRACED", [fleet, int(e["rounds"])], "CRISIS", "WARNING")
		"rival_raid":
			if int(e["ransom"]) > 0:
				hud.post_headline_tr("HL_RIVAL_RAID_PAID", [fleet, int(e["ransom"])], "CRISIS", "CRITICAL")
			elif int(e["qty_taken"]) > 0:
				hud.post_headline_tr("HL_RIVAL_RAID_TAKEN", [fleet, int(e["qty_taken"]), com], "CRISIS", "CRITICAL")
			else:
				hud.post_headline_tr("HL_RAID_SPARED", [], "CRISIS", "WARNING")
		"rival_trade":
			if here:
				hud.post_headline_tr("HL_RIVAL_SELL", [fleet, int(e["qty"]), com, station, int(e["price"])], "MARKET", "INFO")
		"rival_press_tip":
			hud.post_headline_tr("HL_RIVAL_PRESS_TIP", [fleet, station], "MARKET", "INFO")


## GalNet lines for a rated lane (#139): a raid by the lane's own pirates and a storm or hull
## breach on departure. A raid the guard left nothing to take from posts its own line.
static func post_corridor_headline(hud: OrbitalHUD, e: Dictionary) -> void:
	if hud == null:
		return
	var com: Dictionary = Loc.commodity_arg(str(e.get("commodity", "")))
	match str(e.get("kind", "")):
		"corridor_raid":
			if hud.tactile_audio != null:
				hud.tactile_audio.play_sfx(TactileAudio.PIRATE_RAID)
			if int(e.get("ransom", 0)) > 0:
				hud.post_headline_tr("HL_RAID_PAID", [int(e["ransom"])], "CRISIS", "CRITICAL")
			elif int(e.get("qty_taken", 0)) > 0:
				hud.post_headline_tr("HL_RAID_TAKEN", [int(e["qty_taken"]), com], "CRISIS", "CRITICAL")
			else:
				hud.post_headline_tr("HL_RAID_SPARED", [], "CRISIS", "WARNING")
		"corridor_hazard":
			var origin: Dictionary = Loc.station_arg(str(e.get("origin", "")))
			var dest: Dictionary = Loc.station_arg(str(e.get("destination", "")))
			if int(e.get("delay", 0)) > 0:
				hud.post_headline_tr("HL_CORRIDOR_DELAY", [origin, dest, int(e["delay"])], "HAZARD", "WARNING")
			if int(e.get("lost", 0)) > 0:
				hud.post_headline_tr("HL_CORRIDOR_LOSS", [int(e["lost"])], "HAZARD", "CRITICAL")
			elif int(e.get("requested", 0)) > 0:
				hud.post_headline_tr("HL_CORRIDOR_HELD", [], "HAZARD", "WARNING")


## An order queued into Sol Central's call auction (nothing has traded yet).
static func post_auction_queued(hud: OrbitalHUD, p: Dictionary) -> void:
	if hud == null:
		return
	hud.post_headline_tr("HL_SOL_QUEUED", [Loc.key_arg("ORDER_" + str(p["side"])), int(p["qty"]), Loc.commodity_arg(str(p["commodity"])), Loc.maker_arg(str(p["baron"])), int(p["limit_price"])], "MARKET", "INFO")
	if hud.tactile_audio != null:
		hud.tactile_audio.play_sfx(TactileAudio.NAV_BUMP)


## GalNet line when the Sol System Rescue Project opens (#32).
static func post_rescue_open(hud: OrbitalHUD, controller: RunController) -> void:
	var rp: RescueProject = controller.rescue if controller != null else null
	if hud == null or rp == null or not rp.is_open():
		return
	hud.post_headline_tr("HL_RESCUE_OPEN", [rp.phase_count(), Loc.rescue_phase_arg(rp.current()), Loc.station_arg(str(rp.current().get("site", "")))], "CRISIS", "INFO")


## The GalNet lines for a rescue phase that just finished: the phase, then the new clock
## speed or the win.
static func post_rescue_phase(hud: OrbitalHUD, controller: RunController, res: Dictionary) -> void:
	var rp: RescueProject = controller.rescue if controller != null else null
	if hud == null or rp == null:
		return
	if bool(res["won"]):
		hud.post_headline_tr("HL_RESCUE_DONE", [controller.get_current_round(), controller.doomsday.ticks_remaining / controller.ticks_per_round], "CRISIS", "INFO")
		return
	hud.post_headline_tr("HL_RESCUE_PHASE", [rp.phases_done(), rp.phase_count(), Loc.rescue_phase_arg(rp.current()), Loc.station_arg(str(rp.current().get("site", "")))], "CRISIS", "INFO")
	hud.post_headline_tr("HL_RESCUE_FIELD", [rp.keep_bps / 100], "CRISIS", "INFO")


## Rival tag for one book ("KESSLER BOUGHT 40", "EMBER SOLD 52"): the first fleet that
## traded it this round; "" when none did or there is no world.
static func rival_tag(controller: RunController, station: String, commodity: String) -> String:
	if controller == null or controller.world == null:
		return ""
	# A standing front-run is the louder fact about a book than one fleet's last fill.
	var fr: Dictionary = Rivals.front_on(controller.world, station, commodity)
	if not fr.is_empty():
		var fdef: Dictionary = controller.world.rival_def(str(fr["fleet"]))
		var ftag: String = Loc.maker_tag(str(fr["fleet"]), str(fdef.get("name", "")).split(" ")[0].to_upper())
		return Loc.t("TAG_RIVAL_FRONT") % [ftag, (10000 - int(fr["depth_bps"])) / 100]
	var moves: Array = controller.world.rival_moves_on(station, commodity, controller.get_current_round())
	if moves.is_empty():
		return ""
	var m: Dictionary = moves[0]
	var def: Dictionary = controller.world.rival_def(str(m["fleet"]))
	var tag: String = Loc.maker_tag(str(m["fleet"]), str(def.get("name", "")).split(" ")[0].to_upper())
	return Loc.t("TAG_RIVAL_BOUGHT" if str(m["side"]) == "BUY" else "TAG_RIVAL_SOLD") % [tag, int(m["qty"])]


## Squeeze tag for one book as the player sees it ("SHORT SQUEEZE +20%"), "" when
## it is not squeezed or there is no world.
static func squeeze_tag(controller: RunController, station: String, commodity: String) -> String:
	if controller == null or controller.world == null:
		return ""
	var q: Dictionary = controller.world.squeeze_on(station, commodity)
	if q.is_empty():
		return ""
	return Loc.t("TAG_SQUEEZE") % (int(q["price_bps"]) / 100)


## Auction tag for one book ("AUCTION") while Sol Central is auctioning that
## commodity at that station, "" otherwise or with no world.
static func auction_tag(controller: RunController, station: String, commodity: String) -> String:
	if controller == null or controller.world == null:
		return ""
	var au: Dictionary = controller.world.auction_at(station, controller.get_current_round(), controller.run_seed)
	if au.is_empty() or str(au["commodity"]) != commodity.to_upper():
		return ""
	return Loc.t("TAG_AUCTION")


## Delivery chip for one book: "SITE: NO ASK" on an embargoed book at the open phase's site,
## "NEEDED: ORE" on a book elsewhere whose commodity the phase still wants. "" otherwise.
static func rescue_tag(controller: RunController, station: String, commodity: String) -> String:
	var rp: RescueProject = controller.rescue if controller != null else null
	if rp == null or not rp.is_open():
		return ""
	var c: String = commodity.to_upper()
	var needs: Dictionary = rp.current().get("needs", {})
	if not needs.has(c):
		return ""
	if station.to_lower() == str(rp.current().get("site", "")):
		return Loc.t("TAG_RESCUE_NO_ASK")
	if int(rp.remaining().get(c, 0)) > 0:
		return Loc.t("TAG_RESCUE_NEEDED") % Loc.commodity(c)
	return ""


## Book tag for a lever leaning on one book ("CORNERED +50%", "FORCED SALE -15%",
## "SELL PRESSURE -20%"), "" when none is or there is no world.
static func lever_tag(controller: RunController, station: String, commodity: String) -> String:
	if controller == null or controller.world == null:
		return ""
	var w: Barons = controller.world
	var id: String = w.baron_at(station)
	var s: BaronState = w.state(id) if id != "" else null
	if s == null or s.holder != "":
		return ""
	var c: String = commodity.to_upper()
	var cn: Dictionary = w.corner_on(station, c)
	if not cn.is_empty():
		return Loc.t("TAG_CORNERED") % (int(cn["price_bps"]) / 100)
	if Levers.crashes(w, id).has(c):
		return Loc.t("TAG_FORCED_SALE") % (int(Levers.settings(w)["margin"]["crash_bps"]) / 100)
	var p: int = int(Levers.pressure(w, id).get(c, 0))
	if p >= 100:
		return Loc.t("TAG_SELL_PRESSURE") % (p / 100)
	return ""


## Hoard tag for one book as the player sees it ("TITAN HOARDING", "CORNER +25%",
## "RELEASE -15%"), "" when it is not being hoarded or there is no world.
static func hoard_tag(controller: RunController, station: String, commodity: String) -> String:
	if controller == null or controller.world == null:
		return ""
	var h: Dictionary = controller.world.hoard_on(station, commodity)
	if h.is_empty():
		return ""
	match str(h["phase"]):
		TitanCryoHydro.PHASE_HOARDING:
			return Loc.t("TAG_HOARD")
		TitanCryoHydro.PHASE_CORNERED:
			return Loc.t("TAG_CORNER") % (int(h["price_bps"]) / 100)
		TitanCryoHydro.PHASE_RELEASING:
			return Loc.t("TAG_RELEASE") % (-int(h["price_bps"]) / 100)
	return ""


## Pipeline tag for one book as the player sees it: "PIPELINE +8% ASK" for an
## outsider, "PIPELINE (YOURS)" once the baron is held, "" when the book has no
## pipeline (or there is no world).
static func pipeline_tag(controller: RunController, station: String, commodity: String) -> String:
	if controller == null or controller.world == null:
		return ""
	var p: Dictionary = controller.world.pipeline(station, commodity)
	if p.is_empty():
		return ""
	if controller.world.is_insider(StationMarket.PLAYER_ID, str(p["baron"])):
		return Loc.t("TAG_PIPELINE_YOURS")
	var bps: int = int(p["outsider_ask_bps"])
	return Loc.t("TAG_PIPELINE_ASK") % (str(bps / 100) if bps % 100 == 0 else String.num(float(bps) / 100.0))
