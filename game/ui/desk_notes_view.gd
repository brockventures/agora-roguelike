class_name DeskNotesView
extends RefCounted
## Sidebar Desk Notes, ledger rows, and status-line formatters extracted from
## `res://ui/m0_loop.gd` (#229, #256). Presentation only: nothing here writes sim
## state, saves or hashes.


static func _fmt_grouped(key: String, args: Array) -> String:
	return Loc.format_grouped(key, args)


## Sidebar rows for the auction on the selected book: when it closes, the
## indicative price against the printed reference (the rig made legible), and the
## player's queued orders. Empty when no auction runs on that book.
static func auction_lines(controller: RunController, market: StationMarket, station: String, commodity: String) -> Array:
	var out: Array = []
	if controller == null or controller.world == null:
		return out
	var rd: int = controller.get_current_round()
	var ind: Dictionary = controller.world.indicative_at(station, rd, controller.run_seed, market)
	if ind.is_empty() or str(ind["commodity"]) != commodity.to_upper():
		return out
	out.append(Loc.t("SIDE_AUCTION") % [Loc.commodity(commodity), int(ind["close_round"])])
	if bool(ind["hidden"]):
		out.append(Loc.format_grouped("SIDE_AUCTION_HIDDEN", [Loc.group_digits(int(ind["ref"]))]))
	elif int(ind["price"]) < 0:
		out.append(Loc.format_grouped("SIDE_AUCTION_NONE", [Loc.group_digits(int(ind["ref"]))]))
	else:
		var ref: int = int(ind["ref"])
		out.append(Loc.format_grouped("SIDE_AUCTION_IND", [Loc.group_digits(int(ind["price"])), Loc.group_digits(ref), (int(ind["price"]) - ref) * 100 / maxi(1, ref)]))
	for o in ind["orders"]:
		# A queued order the printed price walks past is flagged before the close.
		var misses: bool = int(ind["price"]) >= 0 and int((ind["fills"] as Dictionary).get(int(o["seq"]), 0)) <= 0
		out.append(Loc.format_grouped("SIDE_AUCTION_ORDER_MISS" if misses else "SIDE_AUCTION_ORDER", [Loc.t("ORDER_" + str(o["side"])), int(o["qty"]), Loc.group_digits(int(o["limit"]))]))
	if not (ind["orders"] as Array).is_empty():
		out.append(Loc.t("SIDE_AUCTION_HINT"))
	return out


## Where phase 1 of the Rescue Project is built (the open project's, else the shipped data's).
static func rescue_first_site(controller: RunController, cached_site: String = "") -> String:
	if controller != null and controller.rescue != null and controller.rescue.is_open():
		return str(controller.rescue.current().get("site", ""))
	if cached_site != "":
		return cached_site
	var ph: Array = RescueProject.new().phases()
	return str((ph[0] as Dictionary).get("site", "")) if not ph.is_empty() else ""


## The open phase's bill as the card prints it, "MACHINERY 40 / 100" a row, sorted by commodity.
static func rescue_need_rows(controller: RunController) -> Array:
	var out: Array = []
	var rp: RescueProject = controller.rescue if controller != null else null
	if rp == null or not rp.is_open():
		return out
	var needs: Dictionary = rp.current().get("needs", {})
	var keys: Array = needs.keys()
	keys.sort()
	for c in keys:
		out.append({"commodity": str(c), "have": int(rp.deposits.get(c, 0)), "need": int(needs[c])})
	return out


## "100 MACHINERY + 40 ORE" for a preview's units (sorted), the words of the delivery prompt.
static func rescue_units_text(units: Dictionary) -> String:
	var keys: Array = units.keys()
	keys.sort()
	var parts: PackedStringArray = []
	for c in keys:
		parts.append("%d %s" % [int(units[c]), Loc.commodity(str(c))])
	return " + ".join(parts)


## Sidebar rows for the Stabiliser card, {kind: "chip"|"line", text, tone} with tone "rescue"
## (teal) or "bad" (a refusal in plain sight). Shown at every station while a phase is open: the
## phase title and site, one row per need, the fee left, the clock speed once a phase is done,
## and docked at the site with something the phase wants, what A-equivalent key would deliver.
## Empty with no project or once it is finished. `station` is the station the card is for.
static func rescue_lines(controller: RunController, station: String) -> Array:
	var out: Array = []
	var rp: RescueProject = controller.rescue if controller != null else null
	if rp == null or not rp.is_open():
		return out
	var ph: Dictionary = rp.current()
	var site: String = str(ph.get("site", ""))
	out.append({"kind": "chip", "text": Loc.t("TAG_RESCUE_PHASE") % [rp.phase + 1, rp.phase_count(), Loc.rescue_phase_name(ph).to_upper(), Loc.station(site).to_upper()], "tone": "rescue"})
	for r in rescue_need_rows(controller):
		out.append({"kind": "line", "text": Loc.t("SIDE_RESCUE_NEED") % [Loc.commodity(str(r["commodity"])), int(r["have"]), int(r["need"])], "tone": "rescue"})
	out.append({"kind": "line", "text": Loc.format_grouped("SIDE_RESCUE_FEE", [Loc.group_digits(rp.fee_left())]), "tone": "rescue"})
	if rp.keep_bps < RescueProject.FULL_SPEED_BPS:
		out.append({"kind": "line", "text": Loc.t("SIDE_RESCUE_CLOCK") % (rp.keep_bps / 100), "tone": "rescue"})
	var docked: bool = not controller.is_in_transit() and controller.docked_at == station.to_lower() and station.to_lower() == site
	if docked:
		var pv: Dictionary = rp.preview(controller, site)
		if bool(pv["ok"]):
			var joy_p: String = InputRemap.prompt_label(M0Loop.ACT_PROJECT, InputRemap.InputMode.GAMEPAD).to_upper()
			var key_p: String = InputRemap.prompt_label(M0Loop.ACT_PROJECT, InputRemap.InputMode.KEYBOARD_MOUSE).to_upper()
			out.append({"kind": "line", "text": Loc.format_grouped("SIDE_RESCUE_DELIVER", [joy_p, key_p, rescue_units_text(pv["units"]), Loc.group_digits(int(pv["fee"]))]), "tone": "rescue"})
		elif str(pv["reason"]) == RescueProject.R_NO_CARGO:
			out.append({"kind": "line", "text": Loc.t("SIDE_RESCUE_BRING"), "tone": "rescue"})
		else:
			out.append({"kind": "line", "text": Loc.format_grouped("SIDE_RESCUE_BLOCKED", [Loc.t(RescueProject.reason_key(str(pv["reason"]))).to_upper(), Loc.group_digits(int(pv["fee"]))]), "tone": "bad"})
	return out


## The Stabiliser Field's share of clock speed as a percent while a finished phase slows it, else 100.
static func rescue_clock_pct(controller: RunController) -> int:
	var rp: RescueProject = controller.rescue if controller != null else null
	return rp.keep_bps / 100 if rp != null else 100


## Numbers for the rescued modal and the run summary (the win's own stats). All derived from the
## saved project and the clock, so nothing new is saved: {} with no project.
static func rescue_stats(controller: RunController) -> Dictionary:
	var rp: RescueProject = controller.rescue if controller != null else null
	if rp == null:
		return {}
	var units: int = rp.units_delivered()
	var cr_paid: int = rp.fee_paid
	var by_id: Dictionary = {}
	for ph in rp.phases():
		by_id[str(ph.get("id", ""))] = ph
	for e in rp.completed:
		var ph: Dictionary = by_id.get(str(e[0]), {})
		units += RescueProject.phase_units(ph)
		cr_paid += int(ph.get("cr", 0))
	var done_round: int = int(rp.completed[rp.completed.size() - 1][1]) if not rp.completed.is_empty() else 0
	return {
		"rescued": rp.is_complete(),
		"round": done_round,
		"clock_rounds_left": int(controller.doomsday.ticks_remaining / controller.ticks_per_round) if controller.ticks_per_round > 0 else 0,
		"phases_done": rp.phases_done(),
		"phases_total": rp.phase_count(),
		"units": units,
		"cr_paid": cr_paid,
		"rescues_completed": controller.profile.rescues_completed,
	}


## "distress", "held" or "" for the baron anchoring `station`: what the sidebar leads with.
static func takeover_state(controller: RunController, station: String) -> String:
	if controller == null or controller.world == null:
		return ""
	var id: String = controller.world.baron_at(station)
	var s: BaronState = controller.world.state(id) if id != "" else null
	if s == null:
		return ""
	if s.holder != "":
		return "held"
	return "distress" if s.strain > 0 or not controller.world.distress_at(station).is_empty() else ""


## Sidebar rows for the baron anchoring `station`; the first is the chip.
## Distress: the lot on offer, how long it has been insolvent, what the player
## holds. Held: who holds it, and the rent. Empty for a healthy baron.
static func takeover_lines(controller: RunController, station: String) -> Array:
	var out: Array = []
	var st: String = takeover_state(controller, station)
	if st == "":
		return out
	var w: Barons = controller.world
	var id: String = w.baron_at(station)
	var s: BaronState = w.state(id)
	var t: Dictionary = Takeover.settings(w)
	if st == "held":
		if s.holder == Takeover.PLAYER:
			out.append(Loc.t("TAG_HELD"))
			out.append(Loc.format_grouped("SIDE_HELD_RENT", [Loc.group_digits(w.rent_of(id))]))
		else:
			out.append(Loc.t("SIDE_HELD_BY") % (str(w.rival_def(s.holder).get("name", s.holder)).to_upper() if w.rival(s.holder) != null else s.holder.to_upper()))
			if w.rival(s.holder) != null:
				out.append(Loc.format_grouped("SIDE_RECAPTURE", [Loc.group_digits(w.share_value(id, s.holder, controller))]))
		return out
	var o: Dictionary = w.distress_at(station)
	if o.is_empty():
		# This round's lot is sold (the next round lists another), or the treasury has none left.
		out.append(Loc.t("SIDE_DISTRESS_SOLD" if s.treasury_shares > 0 else "SIDE_DISTRESS_NONE"))
	elif bool(o.get("forced", false)):
		out.append(Loc.t("SIDE_FORCED") % int(o["qty"]))
	else:
		out.append(Loc.format_grouped("SIDE_DISTRESS", [int(o["qty"]), Loc.group_digits(int(o["px"]))]))
	if s.strain > 0:
		out.append(Loc.t("SIDE_INSOLVENT") % [s.strain, int(t["bankrupt_rounds"])])
	out.append(Loc.t("SIDE_SHARES_HELD") % [Takeover.shares_of(w, id, Takeover.PLAYER), Takeover.threshold_for(w, Takeover.PLAYER, controller)])
	var info: Dictionary = w.auction_info(id, controller)
	# One row for value and bid, and the hint only before the player has bid or held a share:
	# the card is short, and the fleets' cash health rows below must not be pushed off it.
	var mine: int = Takeover.shares_of(w, id, Takeover.PLAYER)
	if info["your_bid"].is_empty():
		out.append(Loc.format_grouped("SIDE_YOUR_VALUE", [Loc.group_digits(int(info["your_value"]))]))
	else:
		out.append(Loc.format_grouped("SIDE_YOUR_VALUE_BID", [Loc.group_digits(int(info["your_value"])), int(info["your_bid"]["qty"]), Loc.group_digits(int(info["your_bid"]["px"]))]))
	if not info["last_clear"].is_empty():
		out.append(Loc.format_grouped("SIDE_LAST_CLEAR", [Loc.group_digits(int(info["last_clear"]["px"])), int(info["last_clear"]["qty"])]))
	for row in info["stakes"]:
		if str(row["bidder"]) != Takeover.PLAYER and int(row["shares"]) > 0:
			out.append(Loc.t("SIDE_STAKE") % [Loc.maker_tag(str(row["bidder"]), str(row["bidder"]).to_upper()), int(row["shares"]), int(row["stake_bps"]) / 100])
	if not o.is_empty() and controller.docked_at == station.to_lower() and info["your_bid"].is_empty() and mine == 0:
		var joy_s: String = InputRemap.prompt_label(M0Loop.ACT_SHARES, InputRemap.InputMode.GAMEPAD).to_upper()
		var key_s: String = InputRemap.prompt_label(M0Loop.ACT_SHARES, InputRemap.InputMode.KEYBOARD_MOUSE).to_upper()
		out.append(Loc.t("SIDE_BID_HINT") % [joy_s, key_s])
	return out


## Exact CR and market pressure remaining to crack the baron anchoring `station` (#266).
static func baron_distress_summary(controller: RunController, station: String) -> Dictionary:
	if controller == null or controller.world == null:
		return {}
	var w: Barons = controller.world
	var id: String = w.baron_at(station)
	var s: BaronState = w.state(id) if id != "" else null
	if s == null or s.holder != "":
		return {}
	var a: Dictionary = Takeover.assess(w, id)
	var t: Dictionary = Takeover.settings(w)
	var insolvent: bool = bool(a.get("insolvent", false))
	var liq: int = int(a.get("liquidation_value", 0))
	var debt: int = int(a.get("total_debt", 0))
	var shortfall: int = int(a.get("shortfall", 0))
	var cr_to_crack: int = 0 if insolvent else (maxi(0, liq - debt) + 1)
	var cfg: Dictionary = Levers.settings(w)["margin"]
	var maint_bps: int = int(cfg["maintenance_bps"])
	var per_unit_bps: int = maxi(1, int(cfg["pressure_per_unit_bps"]))
	var has_margin: bool = s.margin_debt_cr > 0
	var margin_maint_cr: int = 0
	var margin_cushion_cr: int = 0
	var pressure_pct_to_call: int = 0
	var pressure_units_to_call: int = 0
	if has_margin:
		var coll: int = Levers.collateral(w, id)
		var coll_raw: int = 0
		for c in s.inventory.keys():
			coll_raw += Piracy.cargo_value(str(c), int(s.inventory[c]))
		margin_maint_cr = (s.margin_debt_cr * maint_bps + 9999) / 10000
		margin_cushion_cr = maxi(0, coll - margin_maint_cr)
		if margin_cushion_cr > 0:
			var avg_bps: int = mini(10000, (margin_cushion_cr * 10000 + maxi(1, coll_raw) - 1) / maxi(1, coll_raw))
			pressure_pct_to_call = maxi(1, (avg_bps + 99) / 100)
			pressure_units_to_call = (avg_bps + per_unit_bps - 1) / per_unit_bps
	return {
		"baron_id": id,
		"insolvent": insolvent,
		"liquidation_value": liq,
		"total_debt": debt,
		"shortfall": shortfall,
		"cr_to_crack": cr_to_crack,
		"has_margin": has_margin,
		"margin_maint_cr": margin_maint_cr,
		"margin_cushion_cr": margin_cushion_cr,
		"pressure_pct_to_call": pressure_pct_to_call,
		"pressure_units_to_call": pressure_units_to_call,
		"strain": s.strain,
		"bankrupt_rounds": int(t["bankrupt_rounds"]),
	}


## Sidebar rows reporting exact CR and market pressure remaining to crack a baron's solvency threshold (#266).
static func baron_distress_lines(controller: RunController, station: String) -> Array:
	var out: Array = []
	var d: Dictionary = baron_distress_summary(controller, station)
	if d.is_empty():
		return out
	if bool(d["insolvent"]):
		out.append(Loc.format_grouped("SIDE_BARON_CRACKED", [Loc.group_digits(int(d["shortfall"]))]))
	else:
		out.append(Loc.format_grouped("SIDE_BARON_CRACK", [Loc.group_digits(int(d["cr_to_crack"]))]))
	if bool(d["has_margin"]):
		if int(d["margin_cushion_cr"]) <= 0:
			out.append(Loc.t("SIDE_BARON_PRESSURE_PRIMED"))
		else:
			out.append(Loc.format_grouped("SIDE_BARON_PRESSURE", [Loc.group_digits(int(d["margin_cushion_cr"])), int(d["pressure_pct_to_call"]), int(d["pressure_units_to_call"])]))
	return out


## Sidebar rows for the rival fleets' cash health (#134): strained fleets anywhere, and the
## solvent fleets' cash/debt summary only at a baron's station with an open distress auction
## or when at least one rival fleet is under strain; else empty.
static func fleet_health_lines(controller: RunController, station: String = "") -> Array:
	var out: Array = []
	if controller == null or controller.world == null:
		return out
	var w: Barons = controller.world
	var at_baron: bool = station != "" and w.baron_at(station) != ""
	var at_auction: bool = at_baron and not w.distress_at(station).is_empty()
	var any_strained: bool = false
	for fid in w.rival_ids():
		var h: Dictionary = w.fleet_health(fid)
		if not h.is_empty() and int(h["strain"]) > 0:
			any_strained = true
			break
	var show_healthy: bool = at_baron and (at_auction or any_strained)
	var healthy: Array = []
	for fid in w.rival_ids():
		var h: Dictionary = w.fleet_health(fid)
		if h.is_empty() or (int(h["strain"]) <= 0 and not show_healthy):
			continue
		var nm: String = str(w.rival_def(fid).get("name", fid)).to_upper()
		if int(h["strain"]) > 0:
			out.append(Loc.format_grouped("SIDE_FLEET_STRAIN", [nm, Loc.group_digits(int(h["cr"])), Loc.group_digits(int(h["debt"])), int(h["rounds_left"])]))
		else:
			# Solvent fleets share one row (the card is short): first word of the name, CR / debt.
			healthy.append("%s %s/%s" % [nm.split(" ")[0], Loc.group_digits(int(h["cr"])), Loc.group_digits(int(h["debt"]))])
	if not healthy.is_empty():
		out.append(Loc.t("SIDE_FLEET_CASH") % ", ".join(healthy))
	return out


## Sidebar notes for the levers on the baron anchoring `station`, as {kind, text, tone}
## ("chip" or "line"; tone "bad", "credit" or "tender"). Empty for a held baron, a
## station with no baron, or when no lever is in play.
static func lever_notes(controller: RunController, station: String) -> Array:
	var out: Array = []
	if controller == null or controller.world == null:
		return out
	var w: Barons = controller.world
	var id: String = w.baron_at(station)
	var s: BaronState = w.state(id) if id != "" else null
	if s == null or s.holder != "":
		return out
	var docked: bool = controller.docked_at == station.to_lower() and not controller.is_in_transit()
	var cfg: Dictionary = Levers.settings(w)
	# a. corner
	var corners: Dictionary = Levers.corners(w, id)
	var corner_keys: Array = corners.keys()
	corner_keys.sort()
	for c in corner_keys:
		var cc: Dictionary = Levers.cover_cost(w, id, str(c))
		out.append({"kind": "chip", "text": Loc.t("TAG_CORNER_NOTE") % Loc.commodity(str(c)), "tone": "bad"})
		out.append({"kind": "line", "text": Loc.format_grouped("SIDE_CORNER_COST", [int(cc["from_stock"]), Loc.group_digits(int(cc["cost"]))]), "tone": "bad"})
	if docked and corner_keys.is_empty():
		var best: String = ""
		for c in Levers.float_commodities(w, id):
			if int(controller.cargo.get(c, 0)) > int(controller.cargo.get(best, 0)):
				best = c
		if best != "":
			out.append({"kind": "line", "text": Loc.t("SIDE_CORNER_HOLD") % [Loc.commodity(best), int(cfg["corner"]["hold_qty"]), int(controller.cargo.get(best, 0))], "tone": "bad"})
	# b. margin
	var press: Dictionary = Levers.pressure(w, id)
	var crash: Dictionary = Levers.crashes(w, id)
	if s.margin_debt_cr > 0 and (not press.is_empty() or not crash.is_empty()):
		out.append({"kind": "chip", "text": Loc.t("TAG_MARGIN_FORCED" if not crash.is_empty() else "TAG_MARGIN"), "tone": "bad"})
		out.append({"kind": "line", "text": Loc.t("SIDE_MARGIN") % [Levers.margin_ratio_pct(w, id), int(cfg["margin"]["maintenance_bps"]) / 100], "tone": "bad"})
		var pk: Array = press.keys()
		pk.sort()
		for c in pk:
			out.append({"kind": "line", "text": Loc.t("SIDE_PRESSURE") % [Loc.commodity(str(c)), int(press[c]) / 100], "tone": "bad"})
	# c. credit line
	var cl: Dictionary = Levers.credit(w, id)
	if not cl.is_empty():
		out.append({"kind": "chip", "text": Loc.t("TAG_CREDIT"), "tone": "credit"})
		out.append({"kind": "line", "text": Loc.format_grouped("SIDE_CREDIT_OPEN", [Loc.group_digits(int(cl["due"])), int(cl["due_round"])]), "tone": "credit"})
	elif docked and Levers.is_pressed(w, id):
		var rate_bps: int = Levers.credit_rate_bps(w, controller)
		out.append({"kind": "chip", "text": Loc.t("TAG_CREDIT_OFFER"), "tone": "credit"})
		out.append({"kind": "line", "text": Loc.format_grouped("SIDE_CREDIT_OFFER", [Loc.group_digits(int(cfg["credit"]["line_cr"])), rate_bps / 100, int(cfg["credit"]["term_rounds"])]), "tone": "credit"})
		var joy_c: String = InputRemap.prompt_label(M0Loop.ACT_CREDIT, InputRemap.InputMode.GAMEPAD).to_upper()
		var key_c: String = InputRemap.prompt_label(M0Loop.ACT_CREDIT, InputRemap.InputMode.KEYBOARD_MOUSE).to_upper()
		out.append({"kind": "line", "text": Loc.t("SIDE_CREDIT_HINT") % [key_c, joy_c], "tone": "credit"})
	# tender (Hostile Buyout Line)
	var to: Dictionary = Takeover.tender_offer(w, id, controller)
	if not to.is_empty() and w.distress_at(station).is_empty():
		out.append({"kind": "chip", "text": Loc.t("TAG_TENDER"), "tone": "tender"})
		out.append({"kind": "line", "text": Loc.format_grouped("SIDE_TENDER", [int(to["qty"]), Loc.group_digits(int(to["px"]))]), "tone": "tender"})
		out.append({"kind": "line", "text": Loc.t("SIDE_SHARES_HELD") % [Takeover.shares_of(w, id, Takeover.PLAYER), Takeover.threshold_for(w, Takeover.PLAYER, controller)], "tone": "tender"})
		if docked:
			var joy_t: String = InputRemap.prompt_label(M0Loop.ACT_SHARES, InputRemap.InputMode.GAMEPAD).to_upper()
			var key_t: String = InputRemap.prompt_label(M0Loop.ACT_SHARES, InputRemap.InputMode.KEYBOARD_MOUSE).to_upper()
			out.append({"kind": "line", "text": Loc.t("SIDE_SHARES_HINT") % [key_t, joy_t], "tone": "tender"})
	# heat (task 11): what this baron remembers, and the retaliation it has queued
	var rq: Dictionary = Heat.queued(w, id)
	if not rq.is_empty():
		out.append({"kind": "chip", "text": Loc.t("TAG_RETALIATION"), "tone": "bad"})
		out.append({"kind": "line", "text": Loc.format_grouped("SIDE_RETALIATION", [Loc.group_digits(int(rq["due"]))]), "tone": "bad"})
	elif s.heat > 0:
		out.append({"kind": "chip", "text": Loc.t("TAG_HEAT"), "tone": "bad"})
		out.append({"kind": "line", "text": Loc.t("SIDE_HEAT") % [s.heat, int(Heat.settings(w)["retaliation_at"])], "tone": "bad"})
	return out


## Sidebar notes for a bounty on the player the player has traced (it is secret until
## then, design doc 6.1): the chip, who hired it and how long it runs. {kind, text, tone}.
static func bounty_notes(controller: RunController) -> Array:
	var out: Array = []
	if controller == null or controller.world == null:
		return out
	var rd: int = controller.get_current_round()
	var c: Dictionary = controller.world.bounty_on_player(rd)
	if c.is_empty() or int(c.get("traced", 0)) <= 0:
		return out
	var def: Dictionary = controller.world.rival_def(str(c["sponsor"]))
	var who: String = Loc.maker_tag(str(c["sponsor"]), str(def.get("name", "")).split(" ")[0].to_upper())
	out.append({"kind": "chip", "text": Loc.t("TAG_BOUNTY"), "tone": "bad"})
	out.append({"kind": "line", "text": Loc.t("SIDE_BOUNTY") % [who, maxi(0, int(c["expires_round"]) - rd), controller.world.bounty_raid_odds_bps(rd) / 100], "tone": "bad"})
	return out


## Docking-toll line for a station ("" when it charges none or there is no world):
## the toll an outsider pays, or EXEMPT for an insider.
static func toll_line(controller: RunController, station: String) -> String:
	if controller == null or controller.world == null:
		return ""
	var id: String = controller.world.baron_at(station)
	if id == "":
		return ""
	var fee: int = int(controller.world.def(id).get("privileges", {}).get("docking_toll_cr", 0))
	if fee <= 0:
		return ""
	if controller.world.is_insider(StationMarket.PLAYER_ID, id):
		return Loc.t("TAG_TOLL_EXEMPT")
	return Loc.format_grouped("TAG_TOLL", [Loc.group_digits(fee)])
