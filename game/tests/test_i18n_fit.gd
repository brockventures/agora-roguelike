extends RefCounted
## Pseudo-localization audit (#40): with Godot's pseudolocalization on (accents,
## doubled vowels, +30% length, [brackets]), every HUD label must still fit its
## container at the 1280x800 handheld layout. "Fits" means the text, measured with
## the label's own font at its own size, is no wider than the label (or the wrap
## width, for wrapping labels) and no taller than the label, and the label stays
## inside its panel. The GalNet ticker is exempt from the width rule on purpose: a
## line wider than the strip scrolls as a marquee (OrbitalHUD.marquee_offset), so
## it is checked for being scrollable, not for fitting.

## Least clear px between the ladder title's right edge and its hint (it used to be 6).
const MIN_TITLE_HINT_GAP := 16.0


func _scene() -> Node:
	var scene = load("res://scenes/main.tscn").instantiate()
	scene.initialize_systems(RunController.new(null, 84))
	scene._resolve_child_nodes()
	scene._build_readouts()
	return scene


## Required size of a label's text, as Label would lay it out.
static func text_extent(label: Label, text: String, box: Vector2 = Vector2.ZERO) -> Vector2:
	if box == Vector2.ZERO:
		box = label.size
	var font: Font = label.get_theme_font("font") if label.has_theme_font_override("font") else label.get_theme_default_font()
	var fs: int = label.get_theme_font_size("font_size")
	var width: float = box.x if label.autowrap_mode != TextServer.AUTOWRAP_OFF else -1.0
	var flags: int = TextServer.BREAK_MANDATORY
	if label.autowrap_mode != TextServer.AUTOWRAP_OFF:
		flags |= TextServer.BREAK_WORD_BOUND
		if label.autowrap_mode == TextServer.AUTOWRAP_WORD_SMART:
			flags |= TextServer.BREAK_ADAPTIVE
		if label.autowrap_mode == TextServer.AUTOWRAP_ARBITRARY:
			flags |= TextServer.BREAK_GRAPHEME_BOUND
	var sz: Vector2 = font.get_multiline_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, width, fs, -1, flags)
	# Label adds line_spacing between lines; multiline size already includes the font height.
	var lines: int = int(round(sz.y / maxf(1.0, font.get_height(fs))))
	sz.y += float(maxi(0, lines - 1) * label.get_theme_constant("line_spacing"))
	return sz


## Findings for one label showing text: [] when it fits.
static func overflow_of(name: String, label: Label, text: String, box: Vector2, panel: Vector2) -> Array:
	var out: Array = []
	# Above 100% text size the sidebar scrolls vertically when its text outgrows the
	# view (#37), like the ticker does sideways: checked for width, and for being scrollable, not for height.
	if bool(label.get_meta("scrolls_vertically", false)):
		var need_w: Vector2 = text_extent(label, text, box)
		if need_w.x > box.x + 0.5:
			out.append("%s: text %.0f px wide, label %.0f" % [name, need_w.x, box.x])
		return out
	var need: Vector2 = text_extent(label, text, box)
	if need.x > box.x + 0.5:
		out.append("%s: text %.0f px wide, label %.0f" % [name, need.x, box.x])
	if need.y > box.y + 0.5:
		out.append("%s: text %.0f px tall, label %.0f" % [name, need.y, box.y])
	var rect := Rect2(label.position, box)
	if not Rect2(Vector2.ZERO, panel).encloses(rect):
		out.append("%s: label rect %s escapes its panel %s" % [name, str(rect), str(panel)])
	return out


func _fake_crisis(def: Dictionary, deck: CrisisDeck) -> Dictionary:
	var kind: String = str(def["kind"])
	var fx: Dictionary = def["effects"].duplicate()
	if kind == "audit":
		fx = {"trade_cap_qty": int(fx["trade_cap_qty"]), "fee_bps": int(fx["fee_max_bps"])}
	if kind == "collapse":
		fx["margin_call_bps"] = int(fx.get("margin_call_bps", 150))
	var station: String = "*" if kind == "collapse" else ("mars" if kind == "shortage" else "")
	var commodity: String = "*" if kind == "collapse" else ("MACHINERY" if kind == "shortage" else "")
	var text: String = str(def["headline"]).replace("{rounds_text}", Loc.rounds_text(5)).replace("{rounds}", "5").replace("{commodity}", commodity).replace("{station}", "Arcadia Foundries")
	return {"uid": 900, "id": str(def["id"]), "kind": kind, "tier": str(def["tier"]), "name": str(def["name"]), "text": text,
		"band": "high", "station": station, "commodity": commodity, "started_round": 4, "expires_round": 9, "rounds": 5, "effects": fx}


## Adds every label on screen right now as a row [name, label, text, size, parent size].
## Rows already seen with identical text and geometry are skipped.
var _seen: Dictionary = {}


## Node.get_path() errors on a scene that is not in the tree (the tests never add it).
func _node_path(n: Node) -> String:
	var parts: PackedStringArray = []
	while n != null:
		parts.append(str(n.name))
		n = n.get_parent()
	parts.reverse()
	return "/".join(parts)


func _snap(scene: Node, tag: String, rows: Array) -> void:
	for l in scene.text_labels():
		if l.text == "" or not scene.label_shown(l):
			continue
		# The ticker's text label is a wide marquee strip; its lines are checked in findings().
		if str(l.name).begins_with("TickerText"):
			continue
		var box: Vector2 = (l.get_parent() as Control).size
		var key: String = "%s|%s|%s|%s|%s" % [_node_path(l), l.text, str(l.size), str(l.position), str(box)]
		if _seen.has(key):
			continue
		_seen[key] = true
		# Judged now: the label's position, font and width axis are live state that a later
		# state of the same scene will overwrite.
		var nm: String = "%s %s" % [tag, l.name]
		rows.append([nm, l, l.text, l.size, box, overflow_of(nm, l, l.text, l.size, box)])


## Every HUD readout in every state the game can show, as [name, label, text] rows.
func _collect(scene: Node) -> Array:
	var rows: Array = []
	_seen = {}
	var add := func(name: String, _label: Label) -> void:
		_snap(scene, name, rows)
	var loop: M0Loop = scene.loop
	var rc: RunController = scene.controller
	rc.cr = 99999999
	rc.cargo = {"FRAG": 12, "FUEL": 12, "FOOD": 12, "ORE": 12, "MACHINERY": 12}
	scene.hud.gamepad_focus.last_rejection_reason = "AUDIT_TRADE_CAP"
	scene.hud.gamepad_focus.last_rejection_payload = {"cap": 20}
	for tab in [M0Loop.Tab.MAP, M0Loop.Tab.MARKET, M0Loop.Tab.FLEET]:
		loop.set_tab(tab)
		for stage in [DoomsdayClock.Stage.NORMAL, DoomsdayClock.Stage.UNSTABLE, DoomsdayClock.Stage.IMMINENT, DoomsdayClock.Stage.COLLAPSED]:
			rc.doomsday.stage = stage
			scene._refresh_readouts()
			var tag: String = "tab%d/stage%d" % [int(tab), int(stage)]
			add.call("header[%s]" % tag, scene.wordmark_label)
			add.call("tabs+hint[%s]" % tag, scene.wordmark_label)
			add.call("map[%s]" % tag, scene.map_label)
			add.call("sidebar[%s]" % tag, scene.wordmark_label)
	rc.doomsday.stage = DoomsdayClock.Stage.NORMAL
	_collect_travel(scene, add)
	_collect_barons(scene, add)
	_collect_ares(scene, add)
	_collect_titan(scene, add)
	_collect_sol(scene, add)
	_collect_takeover(scene, add)
	_collect_rescue(scene, add)
	_collect_levers(scene, add)
	_collect_rivals(scene, add)
	_collect_fleet(scene, add)
	# Market board (resolution modal closed).
	loop.set_tab(M0Loop.Tab.MARKET)
	scene._refresh_readouts()
	add.call("market board", scene.wordmark_label)
	# Sidebar with every crisis active, and the filled-order line.
	var deck: CrisisDeck = loop.crisis_deck
	for def in deck.data["crises"]:
		var c: Dictionary = _fake_crisis(def, deck)
		deck.active = [c]
		deck.awaiting_ack = [c["uid"]]
		scene._refresh_readouts()
		add.call("sidebar[crisis %s]" % c["id"], scene.wordmark_label)
		add.call("market board[crisis %s]" % c["id"], scene.wordmark_label)
		loop.overlay_state = M0Loop.OVERLAY_CRISIS
		scene._refresh_readouts()
		add.call("crisis modal[%s]" % c["id"], scene.resolution_label)
		loop.overlay_state = M0Loop.OVERLAY_NONE
	deck.active = []
	deck.awaiting_ack = []
	scene.hud.gamepad_focus.last_rejection_reason = ""
	scene.hud.gamepad_focus.last_executed_order = {"side": "BUY", "qty": 12, "price": 1234.5, "fee": 400, "counterparty": "Ares Heavy Syndicate"}
	scene._refresh_readouts()
	add.call("sidebar[filled]", scene.wordmark_label)
	# Resolution overlays.
	loop.overlay_state = M0Loop.OVERLAY_CHAPTER_11
	scene._refresh_readouts()
	add.call("chapter 11 modal", scene.resolution_label)
	loop.overlay_state = M0Loop.OVERLAY_COLLAPSED
	loop.collapse_phase = M0Loop.PHASE_SUMMARY
	scene._refresh_readouts()
	add.call("run summary", scene.resolution_label)
	_collect_modals(scene, add)
	loop.collapse_phase = M0Loop.PHASE_PERKS
	rc.profile.severance_points = 999999
	scene._refresh_readouts()
	add.call("perk select", scene.resolution_label)
	loop.overlay_state = M0Loop.OVERLAY_NONE
	loop.collapse_phase = M0Loop.PHASE_NONE
	# Sleep banner.
	loop.sleep_pause_active = true
	rc.sim_clock.paused = true
	scene._refresh_readouts()
	add.call("sleep banner", scene.sleep_label)
	loop.sleep_pause_active = false
	return rows


## The Epic 6 (#123) modals and toasts: the run summary with its severance breakdown at its
## longest (named barons, then the aggregate row), the monopoly summary, every crisis card
## with its 4:3 art frame, and a stack of toasts with long lines.
func _collect_modals(scene: Node, add: Callable) -> void:
	var loop: M0Loop = scene.loop
	var rc: RunController = scene.controller
	var deck: CrisisDeck = loop.crisis_deck
	for def in deck.data["crises"]:
		var c: Dictionary = _fake_crisis(def, deck)
		deck.active = [c]
		deck.awaiting_ack = [c["uid"]]
		loop.overlay_state = M0Loop.OVERLAY_CRISIS
		scene._refresh_readouts()
		add.call("crisis card[%s]" % c["id"], scene.resolution_label)
	deck.active = []
	deck.awaiting_ack = []
	loop.overlay_state = M0Loop.OVERLAY_COLLAPSED
	loop.collapse_phase = M0Loop.PHASE_SUMMARY
	rc.severance_award = 99999
	rc.barons_broken_award = 3
	rc.peak_net_worth = 9999999
	loop._broken_ids = ["ares_heavy", "titan_cryo_hydro", "blackwater_lines"]
	scene._refresh_readouts()
	add.call("run summary[breakdown]", scene.resolution_label)
	loop._broken_ids = []
	scene._refresh_readouts()
	add.call("run summary[aggregate]", scene.resolution_label)
	rc.severance_award = 0
	rc.barons_broken_award = 0
	rc.peak_net_worth = 0
	_collect_rescue_modals(scene, add)
	_stage_policy(scene, true)
	scene._refresh_readouts()
	add.call("policy modal[worst]", scene.resolution_label)
	_stage_policy(scene, false)
	scene._refresh_readouts()
	add.call("policy modal[excluded]", scene.resolution_label)
	scene.controller.policies = null
	loop.overlay_state = M0Loop.OVERLAY_NONE
	loop.collapse_phase = M0Loop.PHASE_NONE
	# Toasts: a fill, a rejection and an alert, each with a long line.
	scene.toasts.push(ToastTray.KIND_FILLED, "BUY 999 MACHINERY @ 99999.9 at Arcadia Foundries vs Ares Heavy Syndicate")
	scene.toasts.push(ToastTray.KIND_REJECTED, "Orders capped at 20 units while the audit lasts")
	scene.toasts.push(ToastTray.KIND_REJECTED, Loc.format("HL_RESCUE_REFUSED", [Loc.t("RESCUE_REASON_WOULD_BANKRUPT")]))
	scene.toasts.push(ToastTray.KIND_INFO, "Ares Heavy squeezes the machinery lanes: bids climbing across the sector")
	scene._refresh_readouts()
	add.call("toasts", scene.wordmark_label)
	scene.toasts.clear()
	scene._refresh_readouts()


## Baron-made books (Epic 3 task 2, part of #15): the board title and the ladder maker
## tags at every station with a baron, and a fill that names one.
func _collect_barons(scene: Node, add: Callable) -> void:
	var loop: M0Loop = scene.loop
	var rc: RunController = scene.controller
	rc.world = Barons.new()
	loop.market.set_world(rc.world)
	loop.set_tab(M0Loop.Tab.MARKET)
	for st in ["mars", "ceres", "earth"]:
		loop.market.unlock_station(st)
		scene.hud.set_station(st)
		for c in Transit.COMMODITIES:
			scene.hud.set_commodity(c)
			scene.hud.gamepad_focus.last_executed_order = {"side": "BUY", "qty": 12, "price": 1234.5, "fee": 400, "counterparty": "", "counterparty_id": "titan_cryo_hydro"}
			scene._refresh_readouts()
			add.call("baron board[%s %s]" % [st, c], scene.wordmark_label)
			add.call("baron sidebar[%s %s]" % [st, c], scene.wordmark_label)
	scene.hud.gamepad_focus.last_executed_order = {}
	rc.world = null
	loop.market.set_world(null)
	scene.hud.set_station("mars")
	scene.hud.set_commodity("FRAG")
	scene._refresh_readouts()


## Ares Heavy (Epic 3 task 4, part of #16): the defense contract offer modal, the
## sidebar contract line and SHORT SQUEEZE tag, the board row tag, and the map line.
func _collect_ares(scene: Node, add: Callable) -> void:
	var loop: M0Loop = scene.loop
	var rc: RunController = scene.controller
	rc.world = Barons.new()
	loop.market.set_world(rc.world)
	var st: BaronState = rc.world.state("ares_heavy")
	st.scratch["contract"] = {"state": "offered", "id": 8, "commodity": "MACHINERY", "qty": 60, "unit_px": 19, "offered_round": 8, "due_round": 14}
	loop.overlay_state = M0Loop.OVERLAY_CONTRACT
	scene._refresh_readouts()
	add.call("contract offer modal", scene.resolution_label)
	loop.overlay_state = M0Loop.OVERLAY_NONE
	st.scratch["contract"]["state"] = "accepted"
	st.scratch["squeeze"] = {"commodity": "MACHINERY", "price_bps": 5000, "depth_bps": 3000, "rounds_short": 5}
	loop.market.set_world_mods(rc.world.market_mods())
	scene.hud.set_station("mars")
	scene.hud.set_commodity("MACHINERY")
	for tab in [M0Loop.Tab.MAP, M0Loop.Tab.MARKET]:
		loop.set_tab(tab)
		scene._refresh_readouts()
		var tag: String = "ares/tab%d" % int(tab)
		add.call("map[%s]" % tag, scene.map_label)
		add.call("sidebar[%s]" % tag, scene.wordmark_label)
	add.call("market board[ares squeeze]", scene.wordmark_label)
	rc.world = null
	loop.market.set_world(null)
	loop.market.set_world_mods([])
	scene.hud.set_station("mars")
	scene.hud.set_commodity("FRAG")
	scene._refresh_readouts()


## Titan Cryo-Hydro (Epic 3 task 5, part of #16): the Ceres board row and sidebar under
## each hoard tag (HOARDED, CORNER, RELEASE). The headlines are checked in findings().
func _collect_titan(scene: Node, add: Callable) -> void:
	var loop: M0Loop = scene.loop
	var rc: RunController = scene.controller
	rc.world = Barons.new()
	loop.market.set_world(rc.world)
	loop.market.unlock_station("ceres")
	var st: BaronState = rc.world.state("titan_cryo_hydro")
	for phase in ["hoarding", "cornered", "releasing"]:
		st.scratch["hoard"] = {"FUEL": {"phase": phase, "age": 2, "hold": 6, "rel": 0, "ask_depth_bps": 8000, "announced": true, "spoiled": 0}}
		loop.market.set_world_mods(rc.world.market_mods())
		scene.hud.set_station("ceres")
		scene.hud.set_commodity("FUEL")
		loop.set_tab(M0Loop.Tab.MARKET)
		scene._refresh_readouts()
		add.call("market board[titan %s]" % phase, scene.wordmark_label)
		add.call("sidebar[titan %s]" % phase, scene.wordmark_label)
	rc.world = null
	loop.market.set_world(null)
	loop.market.set_world_mods([])
	scene.hud.set_station("mars")
	scene.hud.set_commodity("FRAG")
	scene._refresh_readouts()


## Sol Central (Epic 3 task 6, part of #16): the Earth sidebar during an auction under
## each indicative-price state (nothing crosses yet, a queued bid with the rig showing,
## the delayed leak) with its queued-order and withdraw rows, and the AUCTION board tag.
## The headlines are checked in findings().
func _collect_sol(scene: Node, add: Callable) -> void:
	var loop: M0Loop = scene.loop
	var rc: RunController = scene.controller
	rc.world = Barons.new()
	loop.market.set_world(rc.world)
	var cargo0: Dictionary = rc.cargo.duplicate()
	var cr0: int = rc.cr
	rc.cargo = {}
	rc.docked_at = "earth"
	rc.cr = 50000
	rc.sim_clock.total_ticks = 5 * rc.ticks_per_round
	var au: Dictionary = rc.world.auction_at("earth", 5, rc.run_seed)
	scene.hud.set_station("earth")
	scene.hud.set_commodity(str(au["commodity"]))
	loop.set_tab(M0Loop.Tab.MARKET)
	var ask: int = int(loop.market.ladder("earth", str(au["commodity"]), 1)["best_ask"])
	for state in ["empty", "queued", "queued x3", "queued miss", "delayed"]:
		match state:
			"queued":
				rc.world.submit_auction_order(rc, "earth", "BUY", 12, ask + 12)
			"queued miss":
				rc.world.submit_auction_order(rc, "earth", "BUY", 9, ask)
			"queued x3":
				rc.world.submit_auction_order(rc, "earth", "BUY", 100, ask + 10)
				rc.world.submit_auction_order(rc, "earth", "BUY", 100, ask + 11)
			"delayed":
				for d in rc.world.data["barons"]:
					if str(d["id"]) == "sol_central":
						d["params"]["indicative_leak"] = "delayed"
		scene._refresh_readouts()
		add.call("market board[sol %s]" % state, scene.wordmark_label)
		add.call("sidebar[sol %s]" % state, scene.wordmark_label)
	rc.world.withdraw_auction_orders("earth")
	rc.world = null
	loop.market.set_world(null)
	rc.cargo = cargo0
	rc.cr = cr0
	rc.sim_clock.total_ticks = 0
	rc.docked_at = "mars"
	scene.hud.set_station("mars")
	scene.hud.set_commodity("FRAG")
	scene._refresh_readouts()


## Takeover core (Epic 3 task 7, part of #17): the Mars board and sidebar while Ares Heavy
## is in distress (a lot on offer, a part-held stake, the lot sold out), then once held and
## once held by a rival, with the F / L3 hint and the rent row. Headlines: findings().
func _collect_takeover(scene: Node, add: Callable) -> void:
	var loop: M0Loop = scene.loop
	var rc: RunController = scene.controller
	rc.world = Barons.new()
	loop.market.set_world(rc.world)
	var st: BaronState = rc.world.state("ares_heavy")
	rc.docked_at = "mars"
	scene.hud.set_station("mars")
	scene.hud.set_commodity("ORE")
	loop.set_tab(M0Loop.Tab.MARKET)
	for state in ["lot", "stake", "lot sold", "sold out", "held", "rival"]:
		match state:
			"lot":
				rc.world.add_debt("ares_heavy", 200000)
				st.strain = 3
				st.scratch["distress"] = {"px": 7, "qty": 100, "round": 3}
			"stake":
				st.shares["player"] = 300
			"lot sold":
				st.scratch.erase("distress")
			"sold out":
				st.treasury_shares = 0
			"held":
				st.holder = "player"
			"rival":
				st.holder = "rival_fleet_one"
		loop.market.set_world_mods(rc.world.market_mods())
		scene._refresh_readouts()
		add.call("market board[takeover %s]" % state, scene.wordmark_label)
		add.call("sidebar[takeover %s]" % state, scene.wordmark_label)
	rc.world = null
	loop.market.set_world(null)
	loop.market.set_world_mods([])
	scene.hud.set_station("mars")
	scene.hud.set_commodity("FRAG")
	scene._refresh_readouts()


## The player's levers (Epic 3 task 8, part of #17): the Mars board and sidebar with a corner
## standing, then sell pressure and a forced sale, then an open credit line, then the
## Hostile Buyout Line's tender rows. Headlines: findings().
func _collect_levers(scene: Node, add: Callable) -> void:
	var loop: M0Loop = scene.loop
	var rc: RunController = scene.controller
	rc.world = Barons.new()
	loop.market.set_world(rc.world)
	var st: BaronState = rc.world.state("ares_heavy")
	rc.docked_at = "mars"
	scene.hud.set_station("mars")
	scene.hud.set_commodity("ORE")
	loop.set_tab(M0Loop.Tab.MARKET)
	var saved_mods: Dictionary = rc.perk_modifiers.duplicate(true)
	for state in ["hold", "corner", "pressure", "forced sale", "credit offer", "credit open", "tender"]:
		match state:
			"hold":
				rc.cargo = {"ORE": 30}
			"corner":
				rc.cargo = {"ORE": 100}
				st.scratch["corner"] = {"ORE": 3}
			"pressure":
				st.scratch.erase("corner")
				st.pressure_bps = {"ORE": 4000, "MACHINERY": 1500}
			"forced sale":
				st.scratch["crash"] = {"ORE": 2}
			"credit offer":
				st.scratch.erase("crash")
				st.treasury_cr = 1000
			"credit open":
				st.scratch["credit"] = {"principal": 10000, "due": 12000, "due_round": 99, "rate_bps": 2000}
			"tender":
				st.scratch.erase("credit")
				st.treasury_cr = 60000
				rc.apply_modifiers({"takeover_threshold_shares": {"add": -50, "mul_bps": 10000}})
		loop.market.set_world_mods(rc.world.market_mods())
		scene._refresh_readouts()
		add.call("market board[levers %s]" % state, scene.wordmark_label)
		add.call("sidebar[levers %s]" % state, scene.wordmark_label)
	rc.apply_modifiers(saved_mods)
	rc.cargo = {}
	rc.world = null
	loop.market.set_world(null)
	loop.market.set_world_mods([])
	scene.hud.set_station("mars")
	scene.hud.set_commodity("FRAG")
	scene._refresh_readouts()


## The travel loop (#111): the route preview with a belt toll, a refused departure,
## then the header ETA, the in-transit map text, hint and rejection while under way.
func _collect_travel(scene: Node, add: Callable) -> void:
	var loop: M0Loop = scene.loop
	var rc: RunController = scene.controller
	scene.hud.set_station("ceres")
	loop.set_tab(M0Loop.Tab.MAP)
	scene._refresh_readouts()
	add.call("header[route]", scene.wordmark_label)
	add.call("tabs+hint[route]", scene.wordmark_label)
	add.call("map[route]", scene.map_label)
	# #138: the route card's FUEL row and the fuel_hedge line (the perk on, so both show).
	var saved_mods: Dictionary = rc.perk_modifiers.duplicate(true)
	rc.apply_modifiers({"fuel_discount_bps": {"add": 1000, "mul_bps": 10000}})
	scene._refresh_readouts()
	for k in ["fuel_cap", "fuel_val", "hedge"]:
		add.call("card[%s]" % k, scene._route_card[k])
	rc.apply_modifiers(saved_mods)
	scene._refresh_readouts()
	# #139: the risk line, the black_market_corridors perk line, and the Dark Run entry; then an open alignment window.
	rc.cargo = {"MACHINERY": 60, "ORE": 30}
	rc.apply_modifiers({"piracy_odds_bps": {"add": 0, "mul_bps": 8000}})
	scene.hud.set_station("ceres")
	scene.hud.cycle_station(1)
	rc.sim_clock.total_ticks = 5 * rc.ticks_per_round  # mars:ceres opens at round 5
	scene._refresh_readouts()
	for k in ["risk", "market", "aligned"]:
		add.call("card[%s]" % k, scene._route_card[k])
	add.call("map[dark run]", scene.map_label)
	rc.sim_clock.total_ticks = 0
	rc.cargo = {}
	rc.apply_modifiers(saved_mods)
	scene.hud.set_station("ceres")
	scene._refresh_readouts()
	loop.last_depart_check = {"fuel_units": 30, "fuel_buy": 30, "fuel_cr": 9999, "fuel_fee": 99, "toll": 25}
	for reason in ["INSUFFICIENT_CR", "INSUFFICIENT_FUEL", "SAME_STATION", "IN_TRANSIT", "NO_ROUTE", "OTHER"]:
		loop.last_depart_reason = reason
		scene._refresh_readouts()
		add.call("map[refused %s]" % reason, scene.map_label)
	loop.last_depart_reason = ""
	rc.depart("ceres")
	scene.hud.gamepad_focus.last_rejection_reason = "IN_TRANSIT"
	scene.hud.gamepad_focus.last_rejection_payload = {"destination": "ceres"}
	for tab in [M0Loop.Tab.MAP, M0Loop.Tab.MARKET, M0Loop.Tab.FLEET]:
		loop.set_tab(tab)
		scene._refresh_readouts()
		var tag: String = "transit/tab%d" % int(tab)
		add.call("header[%s]" % tag, scene.wordmark_label)
		add.call("tabs+hint[%s]" % tag, scene.wordmark_label)
		add.call("map[%s]" % tag, scene.map_label)
		add.call("sidebar[%s]" % tag, scene.wordmark_label)
	rc.transit = {}
	rc.docked_at = "mars"
	scene.hud.set_station("mars")
	scene.hud.gamepad_focus.last_rejection_reason = "AUDIT_TRADE_CAP"
	scene.hud.gamepad_focus.last_rejection_payload = {"cap": 20}
	loop.set_tab(M0Loop.Tab.MAP)


## Fleet tab (Epic 6 #122): all five archetypes in one list, the cursor on each, docked and
## in transit with an ETA chip, a full hold and a damaged hull (the widest readouts).
func _collect_fleet(scene: Node, add: Callable) -> void:
	var loop: M0Loop = scene.loop
	var rc: RunController = scene.controller
	var saved_ships: Array = rc.ships.duplicate(true)
	rc.ships = []
	for a in FleetView.ARCHETYPES:
		rc.ships.append({"id": "fit_" + a, "hull_value_cr": 0, "archetype": a, "hull_pct": 88, "shield_pct": 7})
	rc.cargo = {"FRAG": 100, "FUEL": 100, "FOOD": 100, "ORE": 100, "MACHINERY": 100}
	loop.set_tab(M0Loop.Tab.FLEET)
	for state in ["docked", "transit"]:
		if state == "transit":
			rc.docked_at = "ceres"
			rc.transit = {"origin": "ceres", "destination": "earth", "depart_tick": 0, "arrive_tick": 3 * rc.ticks_per_round, "rounds": 3, "toll": 0}
		for i in rc.ships.size():
			loop.fleet_cursor = i
			scene._refresh_readouts()
			add.call("fleet[%s %d]" % [state, i], scene.wordmark_label)
	rc.transit = {}
	rc.docked_at = "mars"
	rc.ships = saved_ships
	loop.fleet_cursor = 0
	loop.set_tab(M0Loop.Tab.MAP)


## Rival fleets (Epic 3 task 10, part of #18): the desk-notes chip a fleet's fill leaves on
## the book, for every fleet and both sides, on a book with a pipeline tag and a squeeze
## already (the busiest rows). Headlines: findings().
func _collect_rivals(scene: Node, add: Callable) -> void:
	var loop: M0Loop = scene.loop
	var rc: RunController = scene.controller
	rc.world = Barons.new()
	loop.market.set_world(rc.world)
	rc.docked_at = "mars"
	scene.hud.set_station("mars")
	scene.hud.set_commodity("ORE")
	loop.set_tab(M0Loop.Tab.MARKET)
	for id in rc.world.rival_ids():
		for side in ["BUY", "SELL"]:
			rc.world.rival(id).last = {"round": rc.get_current_round(), "station": "mars", "commodity": "ORE", "side": side, "qty": 99999, "price": 99}
			scene._refresh_readouts()
			add.call("market board[rival %s %s]" % [id, side], scene.wordmark_label)
			add.call("sidebar[rival %s %s]" % [id, side], scene.wordmark_label)
		rc.world.rival(id).last = {}
	rc.world = null
	loop.market.set_world(null)
	loop.market.set_world_mods([])
	scene.hud.set_station("mars")
	scene.hud.set_commodity("FRAG")
	scene._refresh_readouts()


## The Rescue Project (#32 task 4): the Stabiliser card at its fullest on the Luna and Mars
## boards (a prompt, a blocked prompt, a clock row, two-commodity deliveries) and the delivery
## chips on the books the phase needs. Headlines: findings().
func _collect_rescue(scene: Node, add: Callable) -> void:
	var loop: M0Loop = scene.loop
	var rc: RunController = scene.controller
	rc.world = Barons.new()
	loop.market.set_world(rc.world)
	for st in ["luna", "earth", "mars", "ceres"]:
		loop.market.unlock_station(st)
	rc.rescue = RescueProject.open_new(1)
	loop.market.set_world_mods(rc.world_mods())
	var cr0: int = rc.cr
	loop.set_tab(M0Loop.Tab.MARKET)
	for state in ["luna prompt", "luna two goods", "luna blocked", "mars chips", "late phase", "ceres site"]:
		match state:
			"luna prompt":
				rc.docked_at = "luna"
				rc.cargo = {"MACHINERY": 100, "ORE": 100}
				scene.hud.set_station("luna")
				scene.hud.set_commodity("ORE")
			"luna two goods":
				rc.rescue.deposits = {"MACHINERY": 36}
				rc.rescue.fee_paid = 1440
			"luna blocked":
				rc.cr = 3
			"mars chips":
				rc.cr = cr0
				rc.docked_at = "mars"
				scene.hud.set_station("mars")
				scene.hud.set_commodity("MACHINERY")
			"late phase":
				rc.rescue.phase = 3
				rc.rescue.deposits = {"MACHINERY": 100, "ORE": 100, "FUEL": 99}
				rc.rescue.fee_paid = 7900
				rc.rescue.keep_bps = 1500
				rc.docked_at = "ceres"
				rc.cargo = {"FUEL": 12}
				scene.hud.set_station("ceres")
				scene.hud.set_commodity("FUEL")
			"ceres site":
				scene.hud.set_commodity("ORE")
		loop.market.set_world_mods(rc.world_mods())
		scene._refresh_readouts()
		add.call("market board[rescue %s]" % state, scene.wordmark_label)
		add.call("sidebar[rescue %s]" % state, scene.wordmark_label)
		add.call("map[rescue %s]" % state, scene.map_label)
		add.call("header[rescue %s]" % state, scene.wordmark_label)
	rc.rescue = null
	rc.cr = cr0
	rc.world = null
	loop.market.set_world(null)
	loop.market.set_world_mods([])
	rc.docked_at = "mars"
	scene.hud.set_station("mars")
	scene.hud.set_commodity("FRAG")
	scene._refresh_readouts()


## The rescued modal and the run summary of a won run and of a lost run with phases built.
func _collect_rescue_modals(scene: Node, add: Callable) -> void:
	var loop: M0Loop = scene.loop
	var rc: RunController = scene.controller
	rc.rescue = RescueProject.open_new(1)
	for ph in rc.rescue.phases():
		rc.rescue.completed.append([str(ph["id"]), 99])
	rc.rescue.phase = rc.rescue.phase_count()
	rc.profile.rescues_completed = 12
	rc.end_reason = "rescued"
	rc.rescue_severance_award = 99999
	rc.severance_award = 99999
	rc.barons_broken_award = 3
	loop._broken_ids = ["ares_heavy", "titan_cryo_hydro", "blackwater_lines"]
	loop.overlay_state = M0Loop.OVERLAY_RESCUED
	scene._refresh_readouts()
	add.call("rescued modal", scene.resolution_label)
	loop.overlay_state = M0Loop.OVERLAY_COLLAPSED
	loop.collapse_phase = M0Loop.PHASE_SUMMARY
	scene._refresh_readouts()
	add.call("run summary[rescued]", scene.resolution_label)
	rc.rescue.phase = 2
	rc.rescue.completed = rc.rescue.completed.slice(0, 2)
	rc.end_reason = "collapse"
	rc.rescue_severance_award = 0
	rc.consolation_severance_award = 200
	scene._refresh_readouts()
	add.call("run summary[lost with phases]", scene.resolution_label)
	rc.rescue = null
	rc.end_reason = ""
	rc.profile.rescues_completed = 0
	rc.rescue_severance_award = 0
	rc.consolation_severance_award = 0
	rc.severance_award = 0
	rc.barons_broken_award = 0
	loop._broken_ids = []
	loop.overlay_state = M0Loop.OVERLAY_NONE
	loop.collapse_phase = M0Loop.PHASE_NONE
	scene._refresh_readouts()


## All findings for the scene under the current locale.
func findings(scene: Node) -> Array:
	var out: Array = []
	for row in _collect(scene):
		for f in (row[5] if row.size() > 5 else overflow_of(row[0], row[1], row[2], row[3], row[4])):
			if not out.has(f):
				out.append(f)
	# Ticker: every visible line must be scrollable inside its strip.
	var ares_lines: Array = [
		Loc.format("TICKER_LINE", [Loc.category("MARKET"), Loc.format("HL_ARES_OFFER", [Loc.maker_arg("ares_heavy"), 60, Loc.commodity_arg("MACHINERY"), Loc.station_arg("mars"), 6, 99999])]),
		Loc.format("TICKER_LINE", [Loc.category("DEBT"), Loc.format("HL_ARES_MISSED", [Loc.maker_arg("ares_heavy"), 99999])]),
	]
	var titan: Dictionary = Loc.maker_arg("titan_cryo_hydro")
	var fuel: Dictionary = Loc.commodity_arg("FUEL")
	var ceres: Dictionary = Loc.station_arg("ceres")
	var titan_lines: Array = [
		Loc.format("TICKER_LINE", [Loc.category("MARKET"), Loc.format("HL_TITAN_HOARD", [titan, fuel, ceres])]),
		Loc.format("TICKER_LINE", [Loc.category("CRISIS"), Loc.format("HL_TITAN_CORNER", [titan, fuel, ceres, 99])]),
		Loc.format("TICKER_LINE", [Loc.category("MARKET"), Loc.format("HL_TITAN_RELEASE", [titan, fuel, ceres, 99])]),
		Loc.format("TICKER_LINE", [Loc.category("MARKET"), Loc.format("HL_TITAN_SPOIL", [titan, 999, Loc.commodity_arg("FOOD")])]),
	]
	var sol: Dictionary = Loc.maker_arg("sol_central")
	var frag: Dictionary = Loc.commodity_arg("FRAG")
	var sol_lines: Array = [
		Loc.format("TICKER_LINE", [Loc.category("MARKET"), Loc.format("HL_SOL_OPEN", [sol, frag, Loc.station_arg("earth"), 99999, 99999])]),
		Loc.format("TICKER_LINE", [Loc.category("MARKET"), Loc.format("HL_SOL_QUEUED", [Loc.key_arg("ORDER_BUY"), 99999, frag, sol, 99999])]),
		Loc.format("TICKER_LINE", [Loc.category("MARKET"), Loc.format("HL_SOL_CLEAR", [sol, frag, 99999, 99999, 99999])]),
		Loc.format("TICKER_LINE", [Loc.category("MARKET"), Loc.format("HL_SOL_LAPSE", [sol, 99999, frag, 99999])]),
		Loc.format("TICKER_LINE", [Loc.category("MARKET"), Loc.format("HL_SOL_NOCROSS", [sol, frag, 99999])]),
		Loc.format("TICKER_LINE", [Loc.category("MARKET"), Loc.format("HL_SOL_WITHDRAWN", [sol, 99999])]),
	]
	var ares: Dictionary = Loc.maker_arg("ares_heavy")
	var take_lines: Array = [
		Loc.format("TICKER_LINE", [Loc.category("INSOLVENCY"), Loc.format("HL_DISTRESS", [ares, 99999, 99999, 99999])]),
		Loc.format("TICKER_LINE", [Loc.category("MARKET"), Loc.format("HL_SHARES_BOUGHT", [99999, ares, 99999, 99999, 99999])]),
		Loc.format("TICKER_LINE", [Loc.category("MARKET"), Loc.format("HL_SHARES_SOLD", [ares, 99999, "RIVAL_FLEET_ONE", 99999])]),
		Loc.format("TICKER_LINE", [Loc.category("MARKET"), Loc.format("HL_SHARES_REFUSED", [Loc.key_arg("SHARES_REASON_WOULD_BANKRUPT")])]),
		Loc.format("TICKER_LINE", [Loc.category("INSOLVENCY"), Loc.format("HL_TAKEOVER", [ares, 999999, 999999])]),
		Loc.format("TICKER_LINE", [Loc.category("INSOLVENCY"), Loc.format("HL_TAKEOVER_FORCED", [ares])]),
		Loc.format("TICKER_LINE", [Loc.category("INSOLVENCY"), Loc.format("HL_TAKEOVER_OTHER", [ares, "RIVAL_FLEET_ONE"])]),
		Loc.format("TICKER_LINE", [Loc.category("INSOLVENCY"), Loc.format("HL_BANKRUPT_PLAYER", [ares, 999999, 999999, 999999])]),
		Loc.format("TICKER_LINE", [Loc.category("INSOLVENCY"), Loc.format("HL_BANKRUPT_OTHER", [ares, 999999, 999999, "RIVAL_FLEET_ONE"])]),
		Loc.format("TICKER_LINE", [Loc.category("INSOLVENCY"), Loc.format("HL_BANKRUPT_NONE", [ares, 999999, 999999])]),
		Loc.format("TICKER_LINE", [Loc.category("INSOLVENCY"), Loc.format("HL_FORFEIT", [ares])]),
	]
	var rescue_lines: Array = [
		Loc.format("TICKER_LINE", [Loc.category("CRISIS"), Loc.format("HL_RESCUE_OPEN", [4, Loc.key_arg("RESCUE_PHASE_CONTAINMENT_SHELL_NAME"), Loc.station_arg("ceres")])]),
		Loc.format("TICKER_LINE", [Loc.category("MARKET"), Loc.format("HL_RESCUE_DELIVER", [99999, Loc.station_arg("ceres"), 99999])]),
		Loc.format("TICKER_LINE", [Loc.category("CRISIS"), Loc.format("HL_RESCUE_PHASE", [3, 4, Loc.key_arg("RESCUE_PHASE_CONTAINMENT_SHELL_NAME"), Loc.station_arg("ceres")])]),
		Loc.format("TICKER_LINE", [Loc.category("CRISIS"), Loc.format("HL_RESCUE_FIELD", [60])]),
		Loc.format("TICKER_LINE", [Loc.category("CRISIS"), Loc.format("HL_RESCUE_DONE", [120, 99])]),
		Loc.format("TICKER_LINE", [Loc.category("MARKET"), Loc.format("HL_RESCUE_REFUSED", [Loc.key_arg("RESCUE_REASON_WOULD_BANKRUPT")])]),
	]
	var lever_lines: Array = [
		Loc.format("TICKER_LINE", [Loc.category("MARKET"), Loc.format("HL_CORNER", [ares, Loc.commodity_arg("MACHINERY"), 99999, 99999])]),
		Loc.format("TICKER_LINE", [Loc.category("INSOLVENCY"), Loc.format("HL_CORNER_UNPAID", [ares, 99999])]),
		Loc.format("TICKER_LINE", [Loc.category("MARKET"), Loc.format("HL_CORNER_END", [ares, Loc.commodity_arg("MACHINERY")])]),
		Loc.format("TICKER_LINE", [Loc.category("INSOLVENCY"), Loc.format("HL_LEVER_MARGIN", [ares, 99999, 99999, 99999])]),
		Loc.format("TICKER_LINE", [Loc.category("DEBT"), Loc.format("HL_CREDIT_OPEN", [ares, 99999, 99, 99999, 99999])]),
		Loc.format("TICKER_LINE", [Loc.category("DEBT"), Loc.format("HL_CREDIT_REPAID", [ares, 99999])]),
		Loc.format("TICKER_LINE", [Loc.category("INSOLVENCY"), Loc.format("HL_CREDIT_DEFAULT", [ares, 99999])]),
		Loc.format("TICKER_LINE", [Loc.category("DEBT"), Loc.format("HL_CREDIT_REFUSED", [Loc.key_arg("CREDIT_REASON_WOULD_BANKRUPT")])]),
		Loc.format("TICKER_LINE", [Loc.category("MARKET"), Loc.format("HL_TENDER_BOUGHT", [99999, ares, 99999, 99999, 99999])]),
		Loc.format("TICKER_LINE", [Loc.category("MARKET"), Loc.format("HL_SHARES_REFUSED", [Loc.key_arg("SHARES_REASON_LOCKED")])]),
	]
	var kess: Dictionary = Loc.maker_arg("blackwater_lines")
	var rival_lines: Array = [
		Loc.format("TICKER_LINE", [Loc.category("MARKET"), Loc.format("HL_RIVAL_REACT", [kess, Loc.station_arg("earth"), 99999, Loc.commodity_arg("MACHINERY"), Loc.station_arg("mars")])]),
		Loc.format("TICKER_LINE", [Loc.category("MARKET"), Loc.format("HL_RIVAL_DEPART", [kess, 99999, Loc.commodity_arg("MACHINERY"), Loc.station_arg("earth"), Loc.station_arg("mars")])]),
		Loc.format("TICKER_LINE", [Loc.category("MARKET"), Loc.format("HL_RIVAL_SELL", [kess, 99999, Loc.commodity_arg("MACHINERY"), Loc.station_arg("earth"), 99999])]),
	]
	# #160: the line posted when the Policy Committee adopts a policy, with every policy's name.
	var policy_lines: Array = []
	for id in Parachutes.load_policies().perks:
		policy_lines.append(Loc.format("TICKER_LINE", [Loc.category("REGULATION"), Loc.format("HL_POLICY_ADOPTED", [Loc.key_arg(str(Parachutes.load_policies().perks[id]["name_key"]))])]))
	for text in [Loc.format("TICKER_LINE", [Loc.category("PIRACY"), Loc.format("HL_PIRACY_DEMAND", [99999, "ship_alpha", Loc.station_arg("earth"), Loc.station_arg("mars"), Loc.commodity_arg("MACHINERY")])])] + ares_lines + titan_lines + sol_lines + take_lines + rescue_lines + lever_lines + rival_lines + policy_lines:
		var tl: Label = scene.ticker_labels[0]
		var w: float = text_extent(tl, text).x
		if w > tl.size.x:
			out.append("ticker: line %.0f px exceeds its %.0f px label (cannot marquee fully)" % [w, tl.size.x])
	return out


func test_labels_fit_in_english() -> String:
	Loc.set_locale(Loc.LOCALE_EN)
	var scene := _scene()
	var f: Array = findings(scene)
	scene.free()
	return "ok" if f.is_empty() else "English layout overflows: %s" % str(f)


func test_labels_fit_under_pseudolocalization() -> String:
	Loc.set_locale(Loc.LOCALE_PSEUDO)
	var scene := _scene()
	var f: Array = findings(scene)
	scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	return "ok" if f.is_empty() else "pseudo layout overflows (%d): %s" % [f.size(), "\n  ".join(PackedStringArray(f))]



## The modals and toasts at every text scale, English and pseudo-localization (the 130%
## pseudo-locale is the worst case): only what sits in a modal or a toast is judged here,
## the rest of the HUD has its own tests.
func test_modals_and_toasts_fit_at_every_text_scale() -> String:
	var bad: Array = []
	for locale in [Loc.LOCALE_EN, Loc.LOCALE_PSEUDO]:
		Loc.set_locale(locale)
		for scale in AccessibilitySettings.TEXT_SCALES:
			var scene := _scene()
			scene.settings.text_scale = scale
			scene.apply_text_scale()
			var rows: Array = []
			_seen = {}
			var add := func(name: String, _label: Label) -> void:
				_snap(scene, name, rows)
			_collect_modals(scene, add)
			var judged: int = 0
			for row in rows:
				var path: String = _node_path(row[1])
				if not (path.contains("ResolutionPanel") or path.contains("/Toast")):
					continue
				judged += 1
				for f in (row[5] if row.size() > 5 else overflow_of(row[0], row[1], row[2], row[3], row[4])):
					bad.append("%s %.2fx: %s" % [locale, scale, f])
			if judged < 20:
				bad.append("%s %.2fx: judged only %d labels" % [locale, scale, judged])
			scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	return "ok" if bad.is_empty() else "modals or toasts overflow (%d): %s" % [bad.size(), "\n  ".join(PackedStringArray(bad))]


## Sol Central's rows at every text scale (the Earth sidebar scrolls vertically above
## 100%, so this checks width), in English and under pseudo-localization.
func test_sol_central_rows_fit_at_every_text_scale() -> String:
	var bad: Array = []
	for locale in [Loc.LOCALE_EN, Loc.LOCALE_PSEUDO]:
		Loc.set_locale(locale)
		for scale in AccessibilitySettings.TEXT_SCALES:
			var scene := _scene()
			scene.settings.text_scale = scale
			scene.apply_text_scale()
			var rows: Array = []
			_seen = {}
			var add := func(name: String, _label: Label) -> void:
				_snap(scene, name, rows)
			_collect_sol(scene, add)
			if rows.size() < 10:
				bad.append("%s %.2fx: collected %d rows" % [locale, scale, rows.size()])
			for row in rows:
				for f in (row[5] if row.size() > 5 else overflow_of(row[0], row[1], row[2], row[3], row[4])):
					bad.append("%s %.2fx: %s" % [locale, scale, f])
			scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	return "ok" if bad.is_empty() else "Sol Central rows overflow: %s" % str(bad)


## The takeover rows at every text scale, English and pseudo-localization.
func test_takeover_rows_fit_at_every_text_scale() -> String:
	var bad: Array = []
	for locale in [Loc.LOCALE_EN, Loc.LOCALE_PSEUDO]:
		Loc.set_locale(locale)
		for scale in AccessibilitySettings.TEXT_SCALES:
			var scene := _scene()
			scene.settings.text_scale = scale
			scene.apply_text_scale()
			var rows: Array = []
			_seen = {}
			var add := func(name: String, _label: Label) -> void:
				_snap(scene, name, rows)
			_collect_takeover(scene, add)
			if rows.size() < 10:
				bad.append("%s %.2fx: collected %d rows" % [locale, scale, rows.size()])
			for row in rows:
				for f in (row[5] if row.size() > 5 else overflow_of(row[0], row[1], row[2], row[3], row[4])):
					bad.append("%s %.2fx: %s" % [locale, scale, f])
			scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	return "ok" if bad.is_empty() else "takeover rows overflow: %s" % str(bad)


## The Stabiliser card, delivery chips, map line and header suffix at every text scale,
## English and pseudo-localization (#32).
func test_rescue_rows_fit_at_every_text_scale() -> String:
	var bad: Array = []
	for locale in [Loc.LOCALE_EN, Loc.LOCALE_PSEUDO]:
		Loc.set_locale(locale)
		for scale in AccessibilitySettings.TEXT_SCALES:
			var scene := _scene()
			scene.settings.text_scale = scale
			scene.apply_text_scale()
			var rows: Array = []
			_seen = {}
			var add := func(name: String, _label: Label) -> void:
				_snap(scene, name, rows)
			scene.controller.cargo = {"FRAG": 12, "FUEL": 12, "FOOD": 12, "ORE": 12, "MACHINERY": 12}
			scene.controller.cr = 99999999
			_collect_rescue(scene, add)
			if rows.size() < 10:
				bad.append("%s %.2fx: collected %d rows" % [locale, scale, rows.size()])
			for row in rows:
				for f in (row[5] if row.size() > 5 else overflow_of(row[0], row[1], row[2], row[3], row[4])):
					bad.append("%s %.2fx: %s" % [locale, scale, f])
			scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	return "ok" if bad.is_empty() else "rescue rows overflow: %s" % str(bad)


## The lever rows at every text scale, English and pseudo-localization.
func test_lever_rows_fit_at_every_text_scale() -> String:
	var bad: Array = []
	for locale in [Loc.LOCALE_EN, Loc.LOCALE_PSEUDO]:
		Loc.set_locale(locale)
		for scale in AccessibilitySettings.TEXT_SCALES:
			var scene := _scene()
			scene.settings.text_scale = scale
			scene.apply_text_scale()
			var rows: Array = []
			_seen = {}
			var add := func(name: String, _label: Label) -> void:
				_snap(scene, name, rows)
			_collect_levers(scene, add)
			if rows.size() < 10:
				bad.append("%s %.2fx: collected %d rows" % [locale, scale, rows.size()])
			for row in rows:
				for f in (row[5] if row.size() > 5 else overflow_of(row[0], row[1], row[2], row[3], row[4])):
					bad.append("%s %.2fx: %s" % [locale, scale, f])
			scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	return "ok" if bad.is_empty() else "lever rows overflow: %s" % str(bad)



# --- Epic 6 (#124) polish: header cells, ladder title gap, desk notes ---

## The header's stat cells at every text scale, in English and under pseudo-localization (the
## 130% pseudo-locale is the worst case), across the credit figures, speeds and doomsday
## stages the bar can show: no cell label wraps or overflows its box, and the cells stay to the
## right of the tabs.
func test_header_cells_fit_at_every_text_scale() -> String:
	var bad: Array = []
	var judged: int = 0
	for locale in [Loc.LOCALE_EN, Loc.LOCALE_PSEUDO]:
		Loc.set_locale(locale)
		for scale in AccessibilitySettings.TEXT_SCALES:
			var scene := _scene()
			scene.settings.text_scale = scale
			scene.apply_text_scale()
			var rc: RunController = scene.controller
			for cr in [0, 5000, 110000, 400000, 99999999]:
				for paused in [true, false]:
					for stage in [DoomsdayClock.Stage.NORMAL, DoomsdayClock.Stage.CRITICAL, DoomsdayClock.Stage.COLLAPSED]:
						rc.cr = cr
						rc.sim_clock.paused = paused
						rc.doomsday.stage = stage
						scene._refresh_readouts()
						var tag: String = "%s %.2fx cr=%d paused=%s stage=%d" % [locale, scale, cr, str(paused), int(stage)]
						var tabs_end: float = (scene._hdr["rb"] as Label).position.x + (scene._hdr["rb"] as Label).size.x
						var right_of: float = tabs_end
						var chips: Array = scene._hdr["chips"]
						for c in chips:
							var plate: Control = c["plate"]
							if plate.position.x < right_of - 0.5:
								bad.append("%s: cell %s starts at %.0f, inside the tabs/previous cell (%.0f)" % [tag, c["key"], plate.position.x, right_of])
							right_of = plate.position.x + plate.size.x
							for key in ["label", "value"]:
								var l: Label = c[key]
								judged += 1
								if l.autowrap_mode != TextServer.AUTOWRAP_OFF:
									bad.append("%s: %s %s wraps (%s)" % [tag, c["key"], key, l.text])
									continue
								var need: Vector2 = text_extent(l, l.text)
								if need.x > l.size.x + 0.5 or need.y > l.size.y + 0.5:
									bad.append("%s: %s %s '%s' needs %s in %s" % [tag, c["key"], key, l.text, str(need), str(l.size)])
								var rect := Rect2(l.position, l.size)
								if not (c["plate"] as Control).get_rect().encloses(rect):
									bad.append("%s: %s %s rect %s leaves its cell %s" % [tag, c["key"], key, str(rect), str((c["plate"] as Control).get_rect())])
						if right_of > 1276.5:
							bad.append("%s: cells end at %.0f, past the bar" % [tag, right_of])
			scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	if judged < 1000:
		return "judged only %d header labels" % judged
	return "ok" if bad.is_empty() else "header cells overflow (%d): %s" % [bad.size(), "\n  ".join(PackedStringArray(bad.slice(0, 12)))]


## The market ladder's title keeps clear space (at least MIN_TITLE_HINT_GAP) before its R-STICK hint at
## every text scale, in English and pseudo-localization, for every station and commodity
## (the longest titles are the ones that used to touch the hint).
func test_ladder_title_clears_its_hint_at_every_text_scale() -> String:
	var bad: Array = []
	var judged: int = 0
	for locale in [Loc.LOCALE_EN, Loc.LOCALE_PSEUDO]:
		Loc.set_locale(locale)
		for scale in AccessibilitySettings.TEXT_SCALES:
			var scene := _scene()
			scene.settings.text_scale = scale
			scene.apply_text_scale()
			scene.controller.world = Barons.for_new_run()
			scene.loop.market.set_world(scene.controller.world)
			scene.loop.set_tab(M0Loop.Tab.MARKET)
			for st in Transit.STATIONS:
				scene.hud.set_station(st)
				for com in Transit.COMMODITIES:
					scene.hud.set_commodity(com)
					scene._refresh_readouts()
					var title: Label = scene._ladder["title"]
					var hint: Label = scene._ladder["hint"]
					# The title's drawn right edge: its box when it wraps, else its text.
					var right: float = title.position.x + title.size.x
					var gap: float = hint.position.x - right
					judged += 1
					if gap < MIN_TITLE_HINT_GAP:
						bad.append("%s %.2fx %s/%s: title ends %.0f, hint starts %.0f (gap %.0f)" % [locale, scale, st, com, right, hint.position.x, gap])
			scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	if judged < 20 * 6:
		return "judged only %d titles" % judged
	return "ok" if bad.is_empty() else "ladder title touches its hint (%d): %s" % [bad.size(), "\n  ".join(PackedStringArray(bad.slice(0, 10)))]


## The card's desk notes never show an entry cut off: staged with a distress lot, a credit
## line offer and every crisis, at every text scale, English and pseudo-localization, sampled
## across the whole scroll cycle. An entry is either wholly in view or hidden by the plate
## under the last whole one.
func test_desk_notes_never_clip_an_entry() -> String:
	var bad: Array = []
	var overflowing: int = 0
	var samples: int = 0
	for locale in [Loc.LOCALE_EN, Loc.LOCALE_PSEUDO]:
		Loc.set_locale(locale)
		for scale in AccessibilitySettings.TEXT_SCALES:
			var scene := _scene()
			scene.settings.text_scale = scale
			scene.apply_text_scale()
			var loop: M0Loop = scene.loop
			var rc: RunController = scene.controller
			rc.world = Barons.new()
			loop.market.set_world(rc.world)
			rc.world.add_debt("ares_heavy", 200000)
			rc.world.state("ares_heavy").treasury_cr = 1000
			rc.docked_at = "mars"
			rc.cargo = {"ORE": 30}
			scene.hud.set_station("mars")
			scene.hud.set_commodity("ORE")
			loop.set_tab(M0Loop.Tab.MARKET)
			for with_crises in [false, true]:
				var deck: CrisisDeck = loop.crisis_deck
				deck.active = []
				if with_crises:
					for def in deck.data["crises"]:
						deck.active.append(_fake_crisis(def, deck))
				scene._refresh_readouts()
				var view: Dictionary = scene._card["notes"]["view"]
				var clip: Control = view["clip"]
				var over: float = scene.scroll_overflow(view)
				if over > 0.0:
					overflowing += 1
				var t: float = 0.0
				while t < 30.0:
					scene._scroll_t = t
					scene._update_scrollers()
					samples += 1
					var off: float = -(view["content"] as Control).position.y
					var cover: Control = view["hide"]
					var limit: float = cover.position.y if cover.visible else clip.size.y
					for sp in view["entries"]:
						var top: float = float(sp[0]) - off
						var bottom: float = float(sp[1]) - off
						if bottom > 0.5 and top < limit - 0.5 and (top < -0.5 or bottom > limit + 0.5):
							bad.append("%s %.2fx crises=%s t=%.1f: entry %.0f..%.0f shows cut off in 0..%.0f" % [locale, scale, str(with_crises), t, top, bottom, limit])
							break
					t += 0.5
			scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	if overflowing < 3:
		return "only %d staged notes overflowed their view: the test is not exercising the clip" % overflowing
	return "ok" if bad.is_empty() else "desk notes clip an entry (%d of %d samples): %s" % [bad.size(), samples, "\n  ".join(PackedStringArray(bad.slice(0, 8)))]


## The first-hour tutorial's desk notes (#36 First-Hour Onboarding Flow, task 3): every beat,
## held and not, at every text scale in English and pseudo-localization. No entry of the card's
## notes may show cut off at any point of the scroll cycle, no note line or footer prompt may
## overflow its label, and the permanent opt-out hint is always the last entry.
func test_onboarding_notes_fit_at_every_text_scale() -> String:
	var bad: Array = []
	var judged: int = 0
	var samples: int = 0
	for locale in [Loc.LOCALE_EN, Loc.LOCALE_PSEUDO]:
		Loc.set_locale(locale)
		for scale in AccessibilitySettings.TEXT_SCALES:
			var scene := _scene()
			scene.settings.text_scale = scale
			scene.apply_text_scale()
			scene.enable_onboarding()
			for id in Onboarding.beat_ids():
				for held in [false, true]:
					scene.onboarding._active = id
					scene._onb_hold = id if held else ""
					scene._refresh_readouts()
					var tag: String = "%s %.2fx %s held=%s" % [locale, scale, id, str(held)]
					_seen = {}
					var rows: Array = []
					_snap(scene, tag, rows)
					for row in rows:
						var path: String = _node_path(row[1])
						if not (path.contains("NoteLine") or path.contains("NoteChip") or path.contains("Prompt")):
							continue
						judged += 1
						for f in row[5]:
							bad.append(f)
					var view: Dictionary = scene._card["notes"]["view"]
					var clip: Control = view["clip"]
					var entries: Array = view["entries"]
					var want: int = 2 + (scene.onboarding.beat(id)["line_keys"] as Array).size() + (1 if held else 0)
					if entries.size() < want:
						bad.append("%s: %d entries, expected at least %d" % [tag, entries.size(), want])
					var t: float = 0.0
					while t < 30.0:
						scene._scroll_t = t
						scene._update_scrollers()
						samples += 1
						var off: float = -(view["content"] as Control).position.y
						var cover: Control = view["hide"]
						var limit: float = cover.position.y if cover.visible else clip.size.y
						for sp in entries:
							var top: float = float(sp[0]) - off
							var bottom: float = float(sp[1]) - off
							if bottom > 0.5 and top < limit - 0.5 and (top < -0.5 or bottom > limit + 0.5):
								bad.append("%s t=%.1f: entry %.0f..%.0f shows cut off in 0..%.0f" % [tag, t, top, bottom, limit])
								break
						t += 1.0
			scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	if judged < 300:
		return "judged only %d tutorial labels: the test is not reaching the notes" % judged
	return "ok" if bad.is_empty() else "tutorial notes overflow (%d of %d samples): %s" % [bad.size(), samples, "\n  ".join(PackedStringArray(bad.slice(0, 10)))]


## Beat 8 is a single `text` row in the perk modal: it adds no overflow at any text scale in
## either locale (what the perk modal already overflows, e.g. PerkBranch labels in pseudo above
## 100%, is compared against the same modal without the row and is not this test's to fail).
func test_onboarding_perk_row_fits_at_every_text_scale() -> String:
	var bad: Array = []
	var judged: int = 0
	for locale in [Loc.LOCALE_EN, Loc.LOCALE_PSEUDO]:
		Loc.set_locale(locale)
		for scale in AccessibilitySettings.TEXT_SCALES:
			var scene := _scene()
			scene.settings.text_scale = scale
			scene.apply_text_scale()
			scene.enable_onboarding()
			var loop: M0Loop = scene.loop
			loop.overlay_state = M0Loop.OVERLAY_COLLAPSED
			loop.collapse_phase = M0Loop.PHASE_PERKS
			scene.controller.profile.severance_points = 999999
			var base: Array = []
			for on in [false, true]:
				scene.onboarding._active = "perks" if on else ""
				scene._refresh_readouts()
				_seen = {}
				var rows: Array = []
				_snap(scene, "perk modal", rows)
				var found: bool = false
				for row in rows:
					if not _node_path(row[1]).contains("ResolutionPanel"):
						continue
					judged += 1
					if str(row[2]).contains(scene._onb_text("ONB_PERKS_1").substr(0, 20)):
						found = true
					for f in row[5]:
						if not on:
							base.append(f)
						elif not base.has(f):
							bad.append("%s %.2fx: %s" % [locale, scale, f])
				if found != on:
					bad.append("%s %.2fx: perk row shown=%s but beat active=%s" % [locale, scale, str(found), str(on)])
			scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	if judged < 20:
		return "judged only %d perk modal labels" % judged
	return "ok" if bad.is_empty() else "perk row overflows (%d): %s" % [bad.size(), "\n  ".join(PackedStringArray(bad.slice(0, 10)))]


# --- Corporate policies (#160 row 4) ---

## Stages the Policy Committee modal on a scene. `worst`: three roots held and a fourth pick
## pending, so seven capstone and root rows are on offer (the tallest list a run can show).
## Otherwise a capstone is held and its sibling is listed as unavailable.
func _stage_policy(scene: Node, worst: bool) -> void:
	var rc: RunController = scene.controller
	rc.attach_policies()
	rc.policies.earned = 4
	if worst:
		rc.policies.picks = ["supply_chain", "cost_containment", "training_module"] as Array[String]
	else:
		rc.policies.picks = ["supply_chain", "risk_transfer", "cost_containment"] as Array[String]
	scene.loop.policy_cursor = 0
	scene.loop.overlay_state = M0Loop.OVERLAY_POLICY


## The pick modal at its worst case and with an exclusion, the cursor on every offered row (each
## shows a different description), at every text scale in English and pseudo-localization (the
## 130% pseudo-locale is the worst case): no label overflows or escapes, the columns of a row
## never overlap, and the whole panel stays on the 1280x800 screen.
func test_policy_modal_fits_at_every_text_scale() -> String:
	var bad: Array = []
	var judged: int = 0
	var states: int = 0
	for locale in [Loc.LOCALE_EN, Loc.LOCALE_PSEUDO]:
		Loc.set_locale(locale)
		for scale in AccessibilitySettings.TEXT_SCALES:
			var scene := _scene()
			scene.settings.text_scale = scale
			scene.apply_text_scale()
			for worst in [true, false]:
				_stage_policy(scene, worst)
				var offers: int = scene.loop.policy_rows().filter(func(r): return str(r["state"]) == "offer").size()
				for cur in offers:
					scene.loop.policy_cursor = cur
					scene._refresh_readouts()
					states += 1
					var tag: String = "%s %.2fx worst=%s cursor=%d" % [locale, scale, str(worst), cur]
					_seen = {}
					var rows: Array = []
					_snap(scene, tag, rows)
					for row in rows:
						if not _node_path(row[1]).contains("ResolutionPanel"):
							continue
						judged += 1
						for f in row[5]:
							bad.append(f)
					var panel: Panel = scene.resolution_modal
					if panel.position.y < 0.0 or panel.position.y + panel.size.y > 800.0:
						bad.append("%s: the panel spans y %.0f..%.0f on an 800 px screen" % [tag, panel.position.y, panel.position.y + panel.size.y])
					for i in 12:
						var name_l: Label = scene._res["perks"][i]["name"]
						if not name_l.visible:
							continue
						var br: Label = scene._res["perks"][i]["branch"]
						var tg: Label = scene._res["perks"][i]["tag"]
						if name_l.position.x + name_l.size.x > br.position.x + 0.5 or br.position.x + br.size.x > tg.position.x + 0.5:
							bad.append("%s row %d: name %.0f..%.0f, branch %.0f..%.0f, tag from %.0f overlap" % [tag, i, name_l.position.x, name_l.position.x + name_l.size.x, br.position.x, br.position.x + br.size.x, tg.position.x])
			scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	if states < 40 or judged < 200:
		return "judged only %d labels over %d states: the test is not reaching the modal" % [judged, states]
	return "ok" if bad.is_empty() else "policy modal overflows (%d): %s" % [bad.size(), "\n  ".join(PackedStringArray(bad.slice(0, 12)))]


## The onboarding `text` row on the policy modal (#160 row 5): at the worst-case list it adds no
## overflow at any text scale in either locale beyond what the same modal has without it.
func test_onboarding_policy_row_fits_at_every_text_scale() -> String:
	var bad: Array = []
	var judged: int = 0
	for locale in [Loc.LOCALE_EN, Loc.LOCALE_PSEUDO]:
		Loc.set_locale(locale)
		for scale in AccessibilitySettings.TEXT_SCALES:
			var scene := _scene()
			scene.settings.text_scale = scale
			scene.apply_text_scale()
			scene.enable_onboarding()
			for worst in [true, false]:
				_stage_policy(scene, worst)
				var base: Array = []
				for on in [false, true]:
					scene.onboarding._active = "policy" if on else ""
					scene._refresh_readouts()
					_seen = {}
					var rows: Array = []
					_snap(scene, "policy modal", rows)
					var found: bool = false
					for row in rows:
						if not _node_path(row[1]).contains("ResolutionPanel"):
							continue
						judged += 1
						if str(row[2]).contains(scene._onb_text("ONB_POLICY_1").substr(0, 20)):
							found = true
						for f in row[5]:
							if not on:
								base.append(f)
							elif not base.has(f):
								bad.append("%s %.2fx worst=%s: %s" % [locale, scale, str(worst), f])
					if found != on:
						bad.append("%s %.2fx: policy row shown=%s but beat active=%s" % [locale, scale, str(found), str(on)])
					var panel: Panel = scene.resolution_modal
					if on and (panel.position.y < 0.0 or panel.position.y + panel.size.y > 800.0):
						bad.append("%s %.2fx worst=%s: the panel spans y %.0f..%.0f on an 800 px screen" % [locale, scale, str(worst), panel.position.y, panel.position.y + panel.size.y])
			scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	if judged < 60:
		return "judged only %d policy modal labels" % judged
	return "ok" if bad.is_empty() else "policy row overflows (%d): %s" % [bad.size(), "\n  ".join(PackedStringArray(bad.slice(0, 10)))]


## The held-policy chip and its adopted names on the desk notes, at every text scale in both
## locales: the labels fit and no entry is ever shown cut off across the scroll cycle.
func test_policy_chip_and_lines_fit_at_every_text_scale() -> String:
	var bad: Array = []
	var judged: int = 0
	for locale in [Loc.LOCALE_EN, Loc.LOCALE_PSEUDO]:
		Loc.set_locale(locale)
		for scale in AccessibilitySettings.TEXT_SCALES:
			var scene := _scene()
			scene.settings.text_scale = scale
			scene.apply_text_scale()
			var rc: RunController = scene.controller
			rc.attach_policies()
			rc.policies.earned = 4
			rc.policies.milestones_done = 3
			# The four longest names a run can hold: one of each branch's capstone.
			rc.policies.picks = ["supply_chain", "corridor_access", "cost_containment", "prepack_reorg"] as Array[String]
			scene._refresh_readouts()
			var tag: String = "%s %.2fx" % [locale, scale]
			_seen = {}
			var rows: Array = []
			_snap(scene, tag, rows)
			var found_chip: bool = false
			for row in rows:
				var path: String = _node_path(row[1])
				if not (path.contains("NoteLine") or path.contains("NoteChip")):
					continue
				judged += 1
				if path.contains("NoteChip") and str(row[2]).contains("4/4"):  # digits survive the pseudo-locale
					found_chip = true
				for f in row[5]:
					bad.append(f)
			var view: Dictionary = scene._card["notes"]["view"]
			var clip: Control = view["clip"]
			var entries: Array = view["entries"]
			if entries.size() < 5:
				bad.append("%s: %d desk-note entries, wanted the chip and four names" % [tag, entries.size()])
			var t: float = 0.0
			while t < 30.0:
				scene._scroll_t = t
				scene._update_scrollers()
				var off: float = -(view["content"] as Control).position.y
				var cover: Control = view["hide"]
				var limit: float = cover.position.y if cover.visible else clip.size.y
				for sp in entries:
					var top: float = float(sp[0]) - off
					var bottom: float = float(sp[1]) - off
					if bottom > 0.5 and top < limit - 0.5 and (top < -0.5 or bottom > limit + 0.5):
						bad.append("%s t=%.1f: entry %.0f..%.0f shows cut off in 0..%.0f" % [tag, t, top, bottom, limit])
						break
				t += 1.0
			if not found_chip:
				bad.append("%s: the chip is not on the desk notes" % tag)
			scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	if judged < 20:
		return "judged only %d policy note labels" % judged
	return "ok" if bad.is_empty() else "policy notes overflow (%d): %s" % [bad.size(), "\n  ".join(PackedStringArray(bad.slice(0, 10)))]


func test_crisis_dilemma_and_hearing_fit_at_every_text_scale() -> String:
	var bad: Array = []
	var judged: int = 0
	for locale in [Loc.LOCALE_EN, Loc.LOCALE_PSEUDO]:
		Loc.set_locale(locale)
		for scale in AccessibilitySettings.TEXT_SCALES:
			var scene := _scene()
			scene.settings.text_scale = scale
			scene.apply_text_scale()
			# Shortage crisis dilemma + queue hint.
			var deck: CrisisDeck = scene.loop.crisis_deck
			var c_def: Dictionary = {}
			for def in deck.data["crises"]:
				if str(def["id"]) == "localized_shortage":
					c_def = def
					break
			var c: Dictionary = _fake_crisis(c_def, deck)
			deck.active = [c]
			deck.awaiting_ack = [c["uid"], 9999]
			scene.loop.overlay_state = M0Loop.OVERLAY_CRISIS
			scene._refresh_readouts()
			_seen = {}
			var rows: Array = []
			_snap(scene, "dilemma", rows)
			for row in rows:
				if not _node_path(row[1]).contains("ResolutionPanel"):
					continue
				judged += 1
				for f in row[5]:
					bad.append("%s %.2fx: %s" % [locale, scale, f])
			# Ministry hearing phase.
			deck.active = []
			deck.awaiting_ack = []
			scene.controller.profile.skeletons = 1
			scene.loop.open_hearing()
			scene._refresh_readouts()
			_seen = {}
			rows = []
			_snap(scene, "hearing", rows)
			for row in rows:
				if not _node_path(row[1]).contains("ResolutionPanel"):
					continue
				judged += 1
				for f in row[5]:
					bad.append("%s %.2fx: %s" % [locale, scale, f])
			scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	if judged < 40:
		return "judged only %d dilemma/hearing labels" % judged
	return "ok" if bad.is_empty() else "dilemma/hearing overflow (%d): %s" % [bad.size(), "\n  ".join(PackedStringArray(bad.slice(0, 12)))]


func test_fleet_panel_fits_at_every_text_scale() -> String:
	var bad: Array = []
	var judged: int = 0
	for locale in [Loc.LOCALE_EN, Loc.LOCALE_PSEUDO]:
		Loc.set_locale(locale)
		for scale in AccessibilitySettings.TEXT_SCALES:
			var scene := _scene()
			scene.settings.text_scale = scale
			scene.apply_text_scale()
			var rc: RunController = scene.controller
			rc.attach_contracts()
			rc.docked_at = "mars"
			var c_a0: Dictionary = rc.contracts.post_offer({"id": "fit_a0", "origin": "mars", "destination": "earth", "commodity": "ORE", "qty": 3, "reward_cr": 900, "deadline_round": 12}, 0)
			var c_a1: Dictionary = rc.contracts.post_offer({"id": "fit_a1", "origin": "mars", "destination": "luna", "commodity": "FRAG", "qty": 4, "reward_cr": 700, "deadline_round": 12}, 0)
			rc.accept_contract(c_a0["id"])
			rc.accept_contract(c_a1["id"])
			rc.contracts.post_offer({"id": "fit_o0", "origin": "mars", "destination": "ceres", "commodity": "FOOD", "qty": 5, "reward_cr": 1200, "deadline_round": 12}, 0)
			rc.contracts.post_offer({"id": "fit_o1", "origin": "mars", "destination": "earth", "commodity": "MACHINERY", "qty": 2, "reward_cr": 1500, "deadline_round": 12}, 0)
			rc.cr = 50000
			rc.doomsday.principal_debt = 15000
			rc.doomsday.accrued_burn = 450
			rc.ships = []
			for i in 3:
				rc.ships.append({"id": "fit_%d" % i, "hull_value_cr": 0, "archetype": FleetView.ARCHETYPES[i % 5], "hull_pct": 88, "shield_pct": 40})
			rc.cargo = {"FRAG": 10, "FUEL": 10, "FOOD": 10, "ORE": 10, "MACHINERY": 10}
			scene.loop.set_tab(M0Loop.Tab.FLEET)
			scene.loop.upgrade_cursor = 2
			scene._refresh_readouts()
			_seen = {}
			var rows: Array = []
			_snap(scene, "fleet", rows)
			for row in rows:
				if not _node_path(row[1]).contains("FleetPanel"):
					continue
				judged += 1
				for f in row[5]:
					bad.append("%s %.2fx: %s" % [locale, scale, f])
			var bottom: float = scene.fleet_panel.position.y + scene.fleet_panel.size.y
			if bottom > scene.ticker_panel.position.y + 0.5:
				bad.append("%s %.2fx: FleetPanel bottom %.1f overlaps TickerPanel %.1f" % [locale, scale, bottom, scene.ticker_panel.position.y])
			scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	if judged < 50:
		return "judged only %d FleetPanel labels" % judged
	return "ok" if bad.is_empty() else "FleetPanel overflows (%d): %s" % [bad.size(), "\n  ".join(PackedStringArray(bad.slice(0, 12)))]


func test_main_panels_and_modals_fit_at_130_pseudo() -> String:
	var bad: Array = []
	var judged: int = 0
	Loc.set_locale(Loc.LOCALE_PSEUDO)
	var scene := _scene()
	scene.settings.text_scale = 1.3
	scene.apply_text_scale()
	var rc: RunController = scene.controller
	var lp: M0Loop = scene.loop
	rc.world = Barons.for_new_run()
	lp.market.set_world(rc.world)
	rc.attach_contracts()
	rc.attach_sovereign()
	rc.sovereign = SovereignTakeover.load_default()
	rc.sovereign.start(0)
	rc.cr = 50000
	rc.cargo = {"FRAG": 10, "FUEL": 10, "FOOD": 10, "ORE": 10, "MACHINERY": 10}
	rc.ships = [
		{"id": "h0", "hull_value_cr": 0, "archetype": "HAULER", "hull_pct": 88, "shield_pct": 40},
		{"id": "h1", "hull_value_cr": 0, "archetype": "INTERCEPTOR", "hull_pct": 100, "shield_pct": 100},
	]
	# 1. BoardPanel, TicketPanel, CardPanel on MARKET tab.
	lp.set_tab(M0Loop.Tab.MARKET)
	scene._refresh_readouts()
	if not (scene._hdr["view"] as CanvasItem).visible:
		bad.append("HeaderPanel PadView hidden at 1.3x pseudo")
	if scene.market_modal.position.y + scene.market_modal.size.y > scene.ticker_panel.position.y + 0.5:
		bad.append("BoardPanel bottom %.1f overlaps TickerPanel %.1f at 1.3x pseudo" % [scene.market_modal.position.y + scene.market_modal.size.y, scene.ticker_panel.position.y])
	_seen = {}
	var rows: Array = []
	_snap(scene, "hud130", rows)
	for row in rows:
		var path: String = _node_path(row[1])
		if not (path.contains("BoardPanel") or path.contains("TicketPanel") or path.contains("CardPanel")):
			continue
		judged += 1
		for f in row[5]:
			bad.append(f)
	# 2. FleetPanel on FLEET tab (with live Credit Desk debt & headroom).
	rc.doomsday.principal_debt = 15000
	rc.doomsday.accrued_burn = 450
	lp.set_tab(M0Loop.Tab.FLEET)
	lp.upgrade_cursor = 2
	scene._refresh_readouts()
	if scene.fleet_panel.position.y + scene.fleet_panel.size.y > scene.ticker_panel.position.y + 0.5:
		bad.append("FleetPanel bottom %.1f overlaps TickerPanel %.1f at 1.3x pseudo" % [scene.fleet_panel.position.y + scene.fleet_panel.size.y, scene.ticker_panel.position.y])
	_seen = {}
	rows = []
	_snap(scene, "fleet130", rows)
	for row in rows:
		if not _node_path(row[1]).contains("FleetPanel"):
			continue
		judged += 1
		for f in row[5]:
			bad.append(f)
	# 3. PHASE_PERKS.
	rc.profile.severance_points = 999999
	lp.overlay_state = M0Loop.OVERLAY_COLLAPSED
	lp.collapse_phase = M0Loop.PHASE_PERKS
	scene._refresh_readouts()
	if scene.resolution_modal.position.y + scene.resolution_modal.size.y > 800.5:
		bad.append("PHASE_PERKS spans past 800 px at 1.3x pseudo: %.1f" % (scene.resolution_modal.position.y + scene.resolution_modal.size.y))
	_seen = {}
	rows = []
	_snap(scene, "perks130", rows)
	for row in rows:
		if not _node_path(row[1]).contains("ResolutionPanel"):
			continue
		judged += 1
		for f in row[5]:
			bad.append(f)
	# 4. PHASE_HEARING.
	rc.profile.skeletons = 2
	lp.open_hearing()
	scene._refresh_readouts()
	if scene.resolution_modal.position.y + scene.resolution_modal.size.y > 800.5:
		bad.append("PHASE_HEARING spans past 800 px at 1.3x pseudo: %.1f" % (scene.resolution_modal.position.y + scene.resolution_modal.size.y))
	_seen = {}
	rows = []
	_snap(scene, "hearing130", rows)
	for row in rows:
		if not _node_path(row[1]).contains("ResolutionPanel"):
			continue
		judged += 1
		for f in row[5]:
			bad.append(f)
	# 5. OVERLAY_SOVEREIGN_DECREE.
	lp.collapse_phase = M0Loop.PHASE_NONE
	lp.overlay_state = M0Loop.OVERLAY_SOVEREIGN_DECREE
	scene._refresh_readouts()
	if scene.resolution_modal.position.y + scene.resolution_modal.size.y > 800.5:
		bad.append("OVERLAY_SOVEREIGN_DECREE spans past 800 px at 1.3x pseudo: %.1f" % (scene.resolution_modal.position.y + scene.resolution_modal.size.y))
	_seen = {}
	rows = []
	_snap(scene, "sovereign130", rows)
	for row in rows:
		if not _node_path(row[1]).contains("ResolutionPanel"):
			continue
		judged += 1
		for f in row[5]:
			bad.append(f)
	# 6. SettingsView.
	lp.overlay_state = M0Loop.OVERLAY_NONE
	scene.settings_menu.open()
	scene._refresh_readouts()
	for l in scene.settings_view.find_children("*", "Label", true, false):
		var lbl := l as Label
		if lbl.visible and lbl.text != "":
			judged += 1
			for f in overflow_of("settings130 %s" % lbl.name, lbl, lbl.text, lbl.size, scene.settings_view.size):
				bad.append(f)
	scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	if judged < 80:
		return "judged only %d labels at 1.3x pseudo" % judged
	return "ok" if bad.is_empty() else "1.3x pseudo overflows (%d): %s" % [bad.size(), "\n  ".join(PackedStringArray(bad.slice(0, 15)))]


func test_salvage_modal_fits_at_every_text_scale() -> String:
	var bad: Array = []
	var judged: int = 0
	for locale in [Loc.LOCALE_EN, Loc.LOCALE_PSEUDO]:
		Loc.set_locale(locale)
		for scale in AccessibilitySettings.TEXT_SCALES:
			var scene := _scene()
			scene.settings.text_scale = scale
			scene.apply_text_scale()
			scene.loop.pending_salvage = {"station": "ceres", "round": 12, "key": "12:ceres"}
			scene.loop.overlay_state = M0Loop.OVERLAY_SALVAGE
			scene._refresh_readouts()
			if scene.resolution_modal.position.y + scene.resolution_modal.size.y > 800.5:
				bad.append("%s %.2fx: OVERLAY_SALVAGE spans past 800 px: %.1f" % [locale, scale, scene.resolution_modal.position.y + scene.resolution_modal.size.y])
			_seen = {}
			var rows: Array = []
			_snap(scene, "salvage", rows)
			for row in rows:
				if not _node_path(row[1]).contains("ResolutionPanel"):
					continue
				judged += 1
				for f in row[5]:
					bad.append("%s %.2fx: %s" % [locale, scale, f])
			scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	if judged < 30:
		return "judged only %d salvage modal labels" % judged
	return "ok" if bad.is_empty() else "salvage modal overflows (%d): %s" % [bad.size(), "\n  ".join(PackedStringArray(bad.slice(0, 12)))]


func test_piracy_modal_fits_at_every_text_scale() -> String:
	var bad: Array = []
	var judged: int = 0
	for locale in [Loc.LOCALE_EN, Loc.LOCALE_PSEUDO]:
		Loc.set_locale(locale)
		for scale in AccessibilitySettings.TEXT_SCALES:
			var scene := _scene()
			scene.settings.text_scale = scale
			scene.apply_text_scale()
			scene.controller.cr = 10000
			scene.controller.cargo = {"MACHINERY": 80}
			var desk := Piracy.new([1.0, 1.0], null, null, 7, Piracy.CORRIDOR_VALUE_REF)
			desk.bags.force("raid", true)
			var rolled: Dictionary = desk.roll_departure("raid-0-mars-ceres", StationMarket.PLAYER_ID, "mars", "ceres", true, "MACHINERY", 80, false, 0, "", 1696, 80)
			scene.loop.pending_piracy = {
				"desk": desk,
				"demand": rolled["demand"],
				"transit_id": "raid-0-mars-ceres",
				"origin": "mars",
				"destination": "ceres",
				"lane": "",
				"commodity": "MACHINERY",
				"value": 1696,
				"sponsor": "",
				"apply_bounty": false,
				"was_traced": false,
				"bounty_expires_round": 0,
				"round_num": 0,
				"ransom_only": false,
				"escorted": false,
			}
			scene.loop.overlay_state = M0Loop.OVERLAY_PIRACY
			scene._refresh_readouts()
			if scene.resolution_modal.position.y + scene.resolution_modal.size.y > 800.5:
				bad.append("%s %.2fx: OVERLAY_PIRACY spans past 800 px: %.1f" % [locale, scale, scene.resolution_modal.position.y + scene.resolution_modal.size.y])
			_seen = {}
			var rows: Array = []
			_snap(scene, "piracy", rows)
			for row in rows:
				if not _node_path(row[1]).contains("ResolutionPanel"):
					continue
				judged += 1
				for f in row[5]:
					bad.append("%s %.2fx: %s" % [locale, scale, f])
			scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	if judged < 40:
		return "judged only %d piracy modal labels" % judged
	return "ok" if bad.is_empty() else "piracy modal overflows (%d): %s" % [bad.size(), "\n  ".join(PackedStringArray(bad.slice(0, 12)))]


func test_chunk2_fleet_and_route_card_fit_at_every_text_scale() -> String:
	var bad: Array = []
	var judged: int = 0
	for locale in [Loc.LOCALE_EN, Loc.LOCALE_PSEUDO]:
		Loc.set_locale(locale)
		for scale in AccessibilitySettings.TEXT_SCALES:
			var scene := _scene()
			scene.settings.text_scale = scale
			scene.apply_text_scale()
			var rc: RunController = scene.controller
			var lp: M0Loop = scene.loop
			rc.cr = 30000
			rc.cargo = {"MACHINERY": 25, "FUEL": 25}
			rc.attach_macro_regime("credit_crunch")
			rc.active_mandate = "predatory_credit"
			# 1. Map RouteCard with live/stale edge, insurance and escort.
			lp.dock_at("mars")
			scene.hud.set_station("ceres")
			lp.escort_enabled = false
			lp.insurance_enabled = false
			lp.set_tab(M0Loop.Tab.MAP)
			scene._refresh_readouts()
			_seen = {}
			var rows: Array = []
			_snap(scene, "route_card", rows)
			for row in rows:
				if not _node_path(row[1]).contains("RouteCard"):
					continue
				judged += 1
				for f in row[5]:
					bad.append("%s %.2fx: %s" % [locale, scale, f])
			# 2. FleetPanel with wingman selected, fenced lot at Ceres, regime/mandate indicator.
			lp.dock_at("ceres")
			rc.buy_wingman(RunController.WINGMAN_ROLE_ESCORT)
			var desk := Piracy.new(true)
			desk.record_fenced_lot("t-fence-fit", "MACHINERY", 8, 1, "surrender", "mars", "ceres")
			rc.fenced_lots = desk.export_fenced_lots()
			lp.fleet_cursor = 1
			lp.set_tab(M0Loop.Tab.FLEET)
			scene._refresh_readouts()
			_seen = {}
			rows = []
			_snap(scene, "fleet_chunk2", rows)
			for row in rows:
				if not _node_path(row[1]).contains("FleetPanel"):
					continue
				judged += 1
				for f in row[5]:
					bad.append("%s %.2fx: %s" % [locale, scale, f])
			var f_bot: float = scene.fleet_panel.position.y + scene.fleet_panel.size.y
			var t_top: float = scene.ticker_panel.position.y
			if f_bot > t_top + 0.5:
				bad.append("%s %.2fx: FleetPanel bottom %.1f overlaps ticker %.1f" % [locale, scale, f_bot, t_top])
			scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	if judged < 120:
		return "judged only %d chunk2 labels" % judged
	return "ok" if bad.is_empty() else "chunk2 overflows (%d): %s" % [bad.size(), "\n  ".join(PackedStringArray(bad.slice(0, 12)))]


func test_130_wordmark_visible_and_ladder_depth_at_least_three() -> String:
	var bad: Array[String] = []
	Loc.set_locale(Loc.LOCALE_EN)
	var scene := _scene()
	scene.settings.text_scale = 1.3
	scene.apply_text_scale()
	scene.loop.set_tab(M0Loop.Tab.MARKET)
	scene._refresh_readouts()

	if not scene.wordmark_label.visible or scene.wordmark_label.autowrap_mode != TextServer.AUTOWRAP_OFF:
		bad.append("EN 1.3x wordmark hidden or wrapped (vis=%s wrap=%d)" % [str(scene.wordmark_label.visible), int(scene.wordmark_label.autowrap_mode)])
	var lb: Label = scene._hdr["lb"]
	if scene.wordmark_label.position.x + scene.wordmark_label.size.x > lb.position.x:
		bad.append("EN 1.3x wordmark (end %.1f) overlaps LB (x %.1f)" % [scene.wordmark_label.position.x + scene.wordmark_label.size.x, lb.position.x])
	var k_en: int = int(scene._ladder.get("layout_rows", 0))
	if k_en < 3:
		bad.append("EN 1.3x Order Ladder depth k=%d < 3" % k_en)
	for p in [scene.sidebar_panel, scene.ticket_panel, scene.card_panel, scene.ticker_panel]:
		if not p.clip_contents:
			bad.append("%s.clip_contents must be true" % p.name)

	# Pseudo-130%: FleetPanel clips and FleetStatus0..2 never displace onto Order Ladder.
	Loc.set_locale(Loc.LOCALE_PSEUDO)
	scene.controller.ships = [
		{"id": "p0", "hull_value_cr": 0, "archetype": "SCRAP_BARGE", "hull_pct": 70, "shield_pct": 30},
		{"id": "p1", "hull_value_cr": 0, "archetype": "INTERCEPTOR", "hull_pct": 90, "shield_pct": 80},
		{"id": "p2", "hull_value_cr": 0, "archetype": "FREIGHTER", "hull_pct": 100, "shield_pct": 100},
	]
	scene.apply_text_scale()
	scene.loop.set_tab(M0Loop.Tab.FLEET)
	scene._refresh_readouts()
	if not scene.fleet_panel.clip_contents:
		bad.append("FleetPanel.clip_contents must be true")
	for i in scene._fleet["hulls"].size():
		var st: Label = scene._fleet["hulls"][i]["status"]
		if st.visible and st.position.y + st.size.y > scene.fleet_panel.size.y + 0.5:
			bad.append("pseudo 1.3x FleetStatus%d bottom %.1f escapes FleetPanel %.1f" % [i, st.position.y + st.size.y, scene.fleet_panel.size.y])
	scene.loop.set_tab(M0Loop.Tab.MARKET)
	scene._refresh_readouts()
	var k_ps: int = int(scene._ladder.get("layout_rows", 0))
	if k_ps < 3:
		bad.append("pseudo 1.3x Order Ladder depth k=%d < 3" % k_ps)
	scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	return "ok" if bad.is_empty() else "; ".join(PackedStringArray(bad))


func test_wave2_fleet_transit_overlays_and_perks_fit_at_130_pseudo() -> String:
	var bad: Array[String] = []
	var judged: int = 0
	Loc.set_locale(Loc.LOCALE_PSEUDO)
	var scene := _scene()
	scene.settings.text_scale = 1.3
	scene.apply_text_scale()
	var rc: RunController = scene.controller
	var lp: M0Loop = scene.loop
	rc.world = Barons.for_new_run()
	lp.market.set_world(rc.world)
	rc.cr = 50000
	rc.ships = [
		{"id": "w0", "hull_value_cr": 0, "archetype": "INTERCEPTOR", "hull_pct": 80, "shield_pct": 30},
		{"id": "w1", "hull_value_cr": 0, "archetype": "SCRAP_BARGE", "hull_pct": 95, "shield_pct": 60},
		{"id": "w2", "hull_value_cr": 0, "archetype": "FREIGHTER", "hull_pct": 100, "shield_pct": 100},
	]
	rc.cargo = {"FRAG": 12, "FUEL": 25, "FOOD": 8, "ORE": 100, "MACHINERY": 50}
	rc.docked_at = "ceres"
	rc.transit = {"origin": "ceres", "destination": "earth", "depart_tick": 0, "arrive_tick": 3 * rc.ticks_per_round, "rounds": 3, "toll": 0, "delay_rounds": 1}
	lp.set_tab(M0Loop.Tab.FLEET)
	scene._refresh_readouts()
	if not scene.fleet_panel.clip_contents:
		bad.append("FleetPanel.clip_contents must be true in transit")
	if scene.fleet_panel.position.y + scene.fleet_panel.size.y > scene.ticker_panel.position.y + 0.5:
		bad.append("FleetPanel in-transit bottom %.1f overlaps TickerPanel %.1f at 1.3x pseudo" % [scene.fleet_panel.position.y + scene.fleet_panel.size.y, scene.ticker_panel.position.y])
	for i in scene._fleet["hulls"].size():
		var chip: HudKit.Plate = scene._fleet["hulls"][i]["tag"]
		var chip_lbl: Label = chip.get_meta("text")
		if chip_lbl.autowrap_mode != TextServer.AUTOWRAP_OFF:
			bad.append("FleetArch%d wrapped in transit at 1.3x pseudo" % i)
		var st: Label = scene._fleet["hulls"][i]["status"]
		if st.visible and st.position.y + st.size.y > scene.fleet_panel.size.y + 0.5:
			bad.append("FleetStatus%d escapes FleetPanel in transit at 1.3x pseudo" % i)
		judged += 1
	_seen = {}
	var rows: Array = []
	_snap(scene, "fleet_transit_130", rows)
	for row in rows:
		if _node_path(row[1]).contains("FleetPanel"):
			judged += 1
			for f in row[5]:
				bad.append(f)

	# OVERLAY_SALVAGE, OVERLAY_DEMO_COMPLETE, OVERLAY_MONOPOLY at 1.3x pseudo.
	rc.transit = {}
	rc.docked_at = "mars"
	lp.pending_salvage = {"station": "ceres", "round": 12, "key": "12:ceres"}
	lp.overlay_state = M0Loop.OVERLAY_SALVAGE
	scene._refresh_readouts()
	if scene.resolution_modal.position.y + scene.resolution_modal.size.y > 800.5:
		bad.append("OVERLAY_SALVAGE exceeds 800px at 1.3x pseudo")
	_seen = {}
	rows = []
	_snap(scene, "salvage130", rows)
	for row in rows:
		if _node_path(row[1]).contains("ResolutionPanel"):
			judged += 1
			for f in row[5]:
				bad.append(f)

	# Background ticket prompts suppressed while modal is active.
	for ph in (scene._ticket["prompts"] as Array):
		if (ph as Control).visible:
			bad.append("TicketPanel prompt remained visible behind OVERLAY_SALVAGE")
			break

	lp.overlay_state = M0Loop.OVERLAY_DEMO_COMPLETE
	scene._refresh_readouts()
	if scene.resolution_modal.position.y + scene.resolution_modal.size.y > 800.5:
		bad.append("OVERLAY_DEMO_COMPLETE exceeds 800px at 1.3x pseudo")
	_seen = {}
	rows = []
	_snap(scene, "demo130", rows)
	for row in rows:
		if _node_path(row[1]).contains("ResolutionPanel"):
			judged += 1
			for f in row[5]:
				bad.append(f)

	for id in rc.world.ids():
		lp._post_baron_event(Takeover.take(rc.world, id, Takeover.PLAYER, rc))
	lp.overlay_state = M0Loop.OVERLAY_MONOPOLY
	scene._refresh_readouts()
	if scene.resolution_modal.position.y + scene.resolution_modal.size.y > 800.5:
		bad.append("OVERLAY_MONOPOLY exceeds 800px at 1.3x pseudo")
	_seen = {}
	rows = []
	_snap(scene, "monopoly130", rows)
	for row in rows:
		if _node_path(row[1]).contains("ResolutionPanel"):
			judged += 1
			for f in row[5]:
				bad.append(f)

	# Updated _perks_model() dynamic prompts + description + prereqs in EN, fit check in pseudo 1.3x.
	Loc.set_locale(Loc.LOCALE_EN)
	rc.profile.unlocks = ["corrupt_regulator"] as Array[String]
	rc.profile.severance_points = 500
	lp.overlay_state = M0Loop.OVERLAY_COLLAPSED
	lp.collapse_phase = M0Loop.PHASE_PERKS
	var pk_rows: Array = lp.perk_rows()
	var idx_owned: int = -1
	var idx_buy: int = -1
	var idx_locked: int = -1
	for i in pk_rows.size():
		if bool(pk_rows[i]["owned"]) and idx_owned < 0:
			idx_owned = i
		elif bool(pk_rows[i]["can_buy"]) and idx_buy < 0:
			idx_buy = i
		elif not bool(pk_rows[i]["owned"]) and not bool(pk_rows[i]["can_buy"]) and idx_locked < 0:
			idx_locked = i
	if idx_owned >= 0:
		lp.perk_cursor = idx_owned
		var m_own: Dictionary = scene._perks_model()
		if str(m_own["actions"][1][1]) != Loc.t("HUD_ACT_OWNED"):
			bad.append("owned perk A prompt expected Owned, got %s" % str(m_own["actions"][1][1]))
	if idx_buy >= 0:
		lp.perk_cursor = idx_buy
		var m_buy: Dictionary = scene._perks_model()
		if str(m_buy["actions"][1][1]) != Loc.t("HUD_ACT_BUY_PERK"):
			bad.append("buyable perk A prompt expected Buy perk, got %s" % str(m_buy["actions"][1][1]))
		if not JSON.stringify(m_buy["rows"]).contains(str(pk_rows[idx_buy]["description"]).substr(0, 12)):
			bad.append("buyable perk model missing description")
	if idx_locked >= 0:
		lp.perk_cursor = idx_locked
		var m_lck: Dictionary = scene._perks_model()
		if str(m_lck["actions"][1][1]) != Loc.t("HUD_ACT_LOCKED"):
			bad.append("locked perk A prompt expected LOCKED, got %s" % str(m_lck["actions"][1][1]))
	lp.perk_cursor = pk_rows.size()
	var m_start: Dictionary = scene._perks_model()
	if str(m_start["actions"][1][1]) != Loc.t("PERK_START"):
		bad.append("start row A prompt expected START NEW RUN, got %s" % str(m_start["actions"][1][1]))

	# Crisis shortfall reason on dimmed RELIEVE SHORTAGE.
	rc.cargo = {}
	var sh_def: Dictionary = {}
	for def in lp.crisis_deck.data["crises"]:
		if str(def["id"]) == "localized_shortage":
			sh_def = def
			break
	var sh_c: Dictionary = _fake_crisis(sh_def, lp.crisis_deck)
	lp.crisis_deck.active = [sh_c]
	lp.crisis_deck.awaiting_ack = [sh_c["uid"]]
	lp.overlay_state = M0Loop.OVERLAY_CRISIS
	var cm: Dictionary = scene._crisis_model()
	var found_need: bool = false
	for crow in cm["rows"]:
		if str(crow.get("kind", "")) == "perk" and str(crow.get("name", "")) == Loc.t("CRISIS_ACT_RELIEVE"):
			found_need = str(crow.get("branch", "")).contains("NEED ")
	if not found_need:
		bad.append("dimmed RELIEVE SHORTAGE missing shortfall NEED reason: %s" % str(cm["rows"]))

	# Summary title distinguishes DOOMSDAY COLLAPSE from SOVEREIGN DEFAULT.
	rc.end_reason = "collapse"
	if str(scene._summary_model()["title"]) != "DOOMSDAY COLLAPSE":
		bad.append("collapse summary title expected DOOMSDAY COLLAPSE, got %s" % str(scene._summary_model()["title"]))
	rc.end_reason = "bankruptcy"
	if str(scene._summary_model()["title"]) != "SOVEREIGN DEFAULT":
		bad.append("bankruptcy summary title expected SOVEREIGN DEFAULT, got %s" % str(scene._summary_model()["title"]))

	scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	if judged < 30:
		return "judged only %d wave2 labels" % judged
	return "ok" if bad.is_empty() else "wave2 checks failed (%d): %s" % [bad.size(), "\n  ".join(PackedStringArray(bad.slice(0, 12)))]


func test_sibling_overlaps_and_fleet_top_at_130_pseudo() -> String:
	var bad: Array[String] = []
	for locale in [Loc.LOCALE_EN, Loc.LOCALE_PSEUDO]:
		Loc.set_locale(locale)
		for scale in AccessibilitySettings.TEXT_SCALES:
			var scene := _scene()
			scene.settings.text_scale = scale
			scene.apply_text_scale()
			var rc: RunController = scene.controller
			var lp: M0Loop = scene.loop
			rc.world = Barons.for_new_run()
			lp.market.set_world(rc.world)
			rc.cr = 50000
			rc.doomsday.principal_debt = 15000
			rc.doomsday.accrued_burn = 450
			rc.cargo = {"FRAG": 10, "FUEL": 10, "FOOD": 10, "ORE": 10, "MACHINERY": 10}
			rc.ships = [
				{"id": "s0", "hull_value_cr": 0, "archetype": "SCRAP_BARGE", "hull_pct": 88, "shield_pct": 40},
				{"id": "s1", "hull_value_cr": 0, "archetype": "INTERCEPTOR", "hull_pct": 100, "shield_pct": 100},
				{"id": "s2", "hull_value_cr": 0, "archetype": "FREIGHTER", "hull_pct": 70, "shield_pct": 55},
			]
			var tag: String = "%s %.2fx" % [locale, scale]
			# 1. TicketHoldValue vs Prompt* (docked and in-transit) + BoardPanel + TickerPanel.
			lp.set_tab(M0Loop.Tab.MARKET)
			scene.hud.set_station("mars")
			scene.hud.set_commodity("ORE")
			scene._refresh_readouts()
			if not scene.market_modal.clip_contents:
				bad.append("%s: BoardPanel.clip_contents must be true" % tag)
			for i in scene._board["rows"].size():
				var br: Dictionary = scene._board["rows"][i]
				var bchip: HudKit.Plate = br["chip"]
				if not bchip.visible:
					continue
				var bmk: Label = br["marker"]
				var bbid: Label = br["bid"]
				var bchip_rect := Rect2(bchip.position, bchip.size)
				if bchip_rect.position.y < bmk.position.y - 0.5 or bchip_rect.end.y > bmk.position.y + bmk.size.y + 0.5:
					bad.append("%s: BoardTag%d Y %.1f..%.1f escapes row %.1f..%.1f" % [tag, i, bchip_rect.position.y, bchip_rect.end.y, bmk.position.y, bmk.position.y + bmk.size.y])
				if bchip_rect.end.x > bbid.position.x + 0.5:
					bad.append("%s: BoardTag%d X end %.1f overlaps BoardBid%d %.1f" % [tag, i, bchip_rect.end.x, i, bbid.position.x])
			for i in scene.ticker_labels.size():
				var tclip: Control = scene.ticker_labels[i].get_parent() as Control
				if tclip != null and tclip.visible:
					if not tclip.clip_contents:
						bad.append("%s: TickerClip%d.clip_contents must be true" % [tag, i])
					if tclip.position.x + tclip.size.x > scene.ticker_panel.size.x - 3.5:
						bad.append("%s: TickerClip%d end %.1f escapes TickerPanel %.1f" % [tag, i, tclip.position.x + tclip.size.x, scene.ticker_panel.size.x])
			for in_transit in [false, true]:
				if in_transit:
					rc.depart("ceres", lp.market)
					scene._refresh_readouts()
					if (scene._ticket["total_v"] as Label).text != "—":
						bad.append("%s transit: TicketTotalValue expected '—', got '%s'" % [tag, (scene._ticket["total_v"] as Label).text])
				var hv: Label = scene._ticket["hold_v"]
				var sv: Label = scene._ticket["stock_v"]
				var hv_rect := Rect2(hv.position, hv.size)
				var sv_rect := Rect2(sv.position, sv.size)
				var state_tag: String = "%s %s" % [tag, "transit" if in_transit else "docked"]
				for i in scene._ticket["prompts"].size():
					var pr: Control = scene._ticket["prompts"][i]
					if not pr.visible:
						continue
					var pr_rect := Rect2(pr.position, pr.size)
					if hv_rect.intersects(pr_rect) or hv_rect.end.y > pr_rect.position.y - 4.0 + 0.5:
						bad.append("%s: TicketHoldValue %s overlaps/crowds Prompt%d %s" % [state_tag, str(hv_rect), i, str(pr_rect)])
					if sv_rect.intersects(pr_rect):
						bad.append("%s: TicketStockValue %s overlaps Prompt%d %s" % [state_tag, str(sv_rect), i, str(pr_rect)])
				var need_hv: Vector2 = text_extent(hv, hv.text, hv.size)
				if need_hv.y > hv.size.y + 0.5 or need_hv.x > hv.size.x + 0.5:
					bad.append("%s: TicketHoldValue '%s' needs %s in %s" % [state_tag, hv.text, str(need_hv), str(hv.size)])
			# 2. FleetPanel top Y and FleetArch* bounds inside row (docked & in-transit).
			rc.transit = {}
			rc.docked_at = "mars"
			lp.set_tab(M0Loop.Tab.FLEET)
			for in_transit in [false, true]:
				if in_transit:
					rc.depart("ceres", lp.market)
				else:
					rc.transit = {}
					rc.docked_at = "mars"
				scene._refresh_readouts()
				var ftag: String = "%s %s" % [tag, "transit" if in_transit else "docked"]
				var want_top: float = HudLayout.MAP_RECT.position.y + 8.0
				if scene.map_label.visible:
					bad.append("%s: map_label must be hidden on Tab.FLEET" % ftag)
				if absf(scene.fleet_panel.position.y - want_top) > 0.5:
					bad.append("%s: FleetPanel top Y %.1f != %.1f" % [ftag, scene.fleet_panel.position.y, want_top])
				if scene.fleet_panel.position.y + scene.fleet_panel.size.y > scene.ticker_panel.position.y + 0.5:
					bad.append("%s: FleetPanel bottom %.1f overlaps TickerPanel %.1f" % [ftag, scene.fleet_panel.position.y + scene.fleet_panel.size.y, scene.ticker_panel.position.y])
				for i in scene._fleet["hulls"].size():
					var hr: Dictionary = scene._fleet["hulls"][i]
					var hbg: HudKit.Plate = hr["bg"]
					var hchip: HudKit.Plate = hr["tag"]
					var hchip_lbl: Label = hchip.get_meta("text")
					var hcg: Label = hr["cargo"]
					var hst: Label = hr["status"]
					if not hchip.visible:
						continue
					var row_rect := Rect2(hbg.position, hbg.size)
					var chip_rect := Rect2(hchip.position, hchip.size)
					if hchip_lbl.autowrap_mode != TextServer.AUTOWRAP_OFF:
						bad.append("%s: FleetArch%d wrapped" % [ftag, i])
					if not row_rect.encloses(chip_rect):
						bad.append("%s: FleetArch%d %s escapes row %s" % [ftag, i, str(chip_rect), str(row_rect)])
					if chip_rect.intersects(Rect2(hcg.position, hcg.size)):
						bad.append("%s: FleetArch%d %s overlaps FleetHold%d %s" % [ftag, i, str(chip_rect), i, str(Rect2(hcg.position, hcg.size))])
					if chip_rect.intersects(Rect2(hst.position, hst.size)):
						bad.append("%s: FleetArch%d %s overlaps FleetStatus%d %s" % [ftag, i, str(chip_rect), i, str(Rect2(hst.position, hst.size))])
			scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	return "ok" if bad.is_empty() else "sibling/fleet-top checks failed (%d): %s" % [bad.size(), "\n  ".join(PackedStringArray(bad.slice(0, 12)))]


## Regression test: when HudKit.fit_text falls back to AUTOWRAP_WORD_SMART on a label whose
## prior size.x was narrow/zero (e.g. fresh 1px-wide Label at 1.3x pseudo-locale), Godot must
## wrap at max_w rather than stacking one glyph per line (570-855px tall) and centering the
## text out of its clipped Fleet button/row bounds.
func test_fleet_wrapped_labels_visible_at_130_pseudo() -> String:
	var bad: Array[String] = []
	# 1. Direct HudKit.fit_text invariant on a fresh narrow Label.
	Loc.set_locale(Loc.LOCALE_PSEUDO)
	var holder := Control.new()
	var kit := HudKit.new()
	kit.apply_scale(1.3)
	var fresh_l: Label = kit.label(holder, "FreshWrap", HudTheme.ROLE_LABEL, 12, HudTheme.INK, HORIZONTAL_ALIGNMENT_CENTER)
	var sample_text: String = "[____ÖÖṼÉÉŘßŨŨŘй (-2 F́ŨŨÉÉŁ ÖÖŘ -10% ĤŨŨŁŁ)____]"
	var wrap_w: float = 330.0
	kit.fit_text(fresh_l, sample_text, wrap_w)
	var want_h: float = HudKit.wrapped_height(fresh_l, sample_text, wrap_w)
	fresh_l.size = Vector2(wrap_w, want_h)
	if fresh_l.autowrap_mode != TextServer.AUTOWRAP_WORD_SMART:
		bad.append("fresh_l expected AUTOWRAP_WORD_SMART, got %d" % int(fresh_l.autowrap_mode))
	if fresh_l.size.y > want_h + 1.0:
		bad.append("fresh_l size.y %.1f exceeded wrapped_height %.1f" % [fresh_l.size.y, want_h])
	if fresh_l.get_minimum_size().y > want_h + 1.0:
		bad.append("fresh_l min.y %.1f exceeded wrapped_height %.1f" % [fresh_l.get_minimum_size().y, want_h])
	holder.free()

	# 2. Full FleetPanel at 1.3x pseudo-locale after an EN 1.0x refresh (mirrors shots_e6_fleet).
	Loc.set_locale(Loc.LOCALE_EN)
	var scene := _scene()
	scene.settings.set_locale(Loc.LOCALE_EN)
	scene.settings.set_text_scale(1.0)
	scene.apply_text_scale()
	scene.start_new_run(84)
	var rc: RunController = scene.controller
	var lp: M0Loop = scene.loop
	rc.cr = 5000
	lp.dock_at("mars")
	scene.hud.set_commodity("ORE")
	rc.ships = [
		{"id": "starter_hull", "hull_value_cr": 0},
		{"id": "fleet_2", "hull_value_cr": 0, "archetype": "INTERCEPTOR", "hull_pct": 62, "shield_pct": 18},
		{"id": "fleet_3", "hull_value_cr": 0, "archetype": "FREIGHTER", "hull_pct": 100, "shield_pct": 85},
		{"id": "fleet_4", "hull_value_cr": 0, "archetype": "SCRAP_BARGE", "hull_pct": 41, "shield_pct": 0},
		{"id": "fleet_5", "hull_value_cr": 0, "archetype": "SCOUT"},
	]
	rc.cargo = {"ORE": 28, "FUEL": 12, "FRAG": 6}
	rc.sim_clock.pause()
	scene._refresh_readouts()

	rc.cr = 100000
	rc.depart("ceres")
	if not rc.transit.is_empty() and int(rc.transit.get("delay_rounds", 0)) <= 0:
		rc.transit["delay_rounds"] = 1
	Loc.set_locale(Loc.LOCALE_PSEUDO)
	scene.settings.set_text_scale(1.3)
	scene.apply_text_scale()
	lp.set_tab(M0Loop.Tab.FLEET)
	lp.dispatch_action(M0Loop.ACT_DOWN)
	lp.dispatch_action(M0Loop.ACT_DOWN)
	lp.dispatch_action(M0Loop.ACT_DOWN)
	scene._refresh_readouts()

	var targets: Array = [
		["bounty_lbl", scene._fleet["bounty_lbl"], scene._fleet["bounty_bg"]],
		["overburn_lbl", scene._fleet["overburn_lbl"], scene._fleet["overburn_bg"]],
		["u_rows[2].name", scene._fleet["u_rows"][2]["name"], scene._fleet["u_rows"][2]["bg"]],
	]
	for t in targets:
		var nm: String = str(t[0])
		var l: Label = t[1]
		var bg: Control = t[2]
		if not l.visible or l.text == "":
			bad.append("%s must be visible with non-empty text (vis=%s text=%s)" % [nm, str(l.visible), JSON.stringify(l.text)])
			continue
		var need: Vector2 = text_extent(l, l.text, l.size)
		if l.size.y > need.y + 1.0:
			bad.append("%s size.y %.1f exceeds text extent %.1f (clamped to narrow wrap?)" % [nm, l.size.y, need.y])
		if l.size.y + 0.5 < need.y:
			bad.append("%s size.y %.1f shorter than text extent %.1f" % [nm, l.size.y, need.y])
		if l.get_line_count() < 1 or l.get_visible_line_count() != l.get_line_count():
			bad.append("%s lines=%d visible_lines=%d" % [nm, l.get_line_count(), l.get_visible_line_count()])
		var bg_rect := Rect2(bg.position, bg.size)
		var l_rect := Rect2(l.position, l.size)
		if not bg_rect.encloses(l_rect):
			bad.append("%s rect %s escapes its plate %s" % [nm, str(l_rect), str(bg_rect)])
		if not Rect2(Vector2.ZERO, scene.fleet_panel.size).encloses(l_rect):
			bad.append("%s rect %s escapes FleetPanel %s" % [nm, str(l_rect), str(scene.fleet_panel.size)])
		if nm == "u_rows[2].name" and l.autowrap_mode != TextServer.AUTOWRAP_WORD_SMART:
			bad.append("%s expected wrapped mode at 1.3x pseudo, got %d" % [nm, int(l.autowrap_mode)])
		if (nm == "bounty_lbl" or nm == "overburn_lbl") and l.autowrap_mode != TextServer.AUTOWRAP_WORD_SMART:
			bad.append("%s expected wrapped mode at 1.3x pseudo, got %d" % [nm, int(l.autowrap_mode)])

	scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	return "ok" if bad.is_empty() else "fleet wrapped labels failed (%d): %s" % [bad.size(), "\n  ".join(PackedStringArray(bad))]
