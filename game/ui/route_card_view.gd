class_name RouteCardView
extends RefCounted
## Route preview card and map status readout extracted from `TacticalMapView` (#280).
## Owns the `MapStatus` label, `RouteCard` plate/labels, hit-testing for escort/insurance
## and distress-tow/tribute status lines, and compact line fitting.

const PAPER_TEXT_COLOR := HudTheme.INK
const ROUTE_CARD_MAX_W: float = 340.0
const ROUTE_CARD_COMPACT_W: float = 280.0
const ROUTE_CARD_WIDE_MAX_H: float = 220.0
const ROUTE_CARD_PAD: float = 10.0
const ROUTE_CARD_GAP: float = 8.0

var map_panel: Panel = null
var map_label: Label = null
var route_card: Dictionary = {}
var _status_hint_rects: Dictionary = {}
var _kit: HudKit = null
var _sig: Dictionary = {}
var _route_card_fast_key: Array = []
var _route_card_eval_count: int = 0
var _map_status_fast_key: Array = []
var _map_status_eval_count: int = 0


func clear_sig() -> void:
	_sig.clear()
	_route_card_fast_key = []
	_map_status_fast_key = []


func build(parent_map_panel: Panel, kit: HudKit) -> void:
	map_panel = parent_map_panel
	_kit = kit
	map_label = kit.label(map_panel, "MapStatus", HudTheme.ROLE_HINT, 14, PAPER_TEXT_COLOR)
	map_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	map_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# A paper halo keeps the text legible where an orbit ring passes behind it.
	map_label.add_theme_constant_override("outline_size", 6)
	map_label.add_theme_color_override("font_outline_color", HudTheme.PAPER)
	build_route_card()


func build_route_card() -> void:
	var c: HudKit.Plate = _kit.plate(map_panel, Rect2(), HudTheme.PAPER, HudTheme.INK, HudTheme.OUTLINE_CONTROL)
	c.name = "RouteCard"
	c.shadow = true
	c.visible = false
	route_card["plate"] = c
	route_card["title"] = _kit.label(c, "RouteCardTitle", HudTheme.ROLE_LABEL, 12, HudTheme.RUST_DARK)
	for k in ["from", "to", "eta", "fuel"]:
		route_card[k + "_cap"] = _kit.label(c, "RouteCard_%s_cap" % k, HudTheme.ROLE_LABEL, 12, HudTheme.SLATE)
		route_card[k + "_val"] = _kit.label(c, "RouteCard_%s_val" % k, HudTheme.ROLE_TITLE, 16 if k == "fuel" else 18, PAPER_TEXT_COLOR)
	route_card["belt"] = _kit.tag(c, "RouteCardBelt")
	route_card["hedge"] = _kit.label(c, "RouteCardHedge", HudTheme.ROLE_LABEL, 12, HudTheme.TEAL_DARK)
	# #139: the lane's two risks as one line, then the black_market_corridors perk line and the open alignment window's hazard cut.
	route_card["risk"] = _kit.label(c, "RouteCardRisk", HudTheme.ROLE_TITLE, 13, PAPER_TEXT_COLOR)
	route_card["edge"] = _kit.label(c, "RouteCardEdge", HudTheme.ROLE_LABEL, 12, HudTheme.TEAL_DARK)
	route_card["escort"] = _kit.label(c, "RouteCardEscort", HudTheme.ROLE_LABEL, 12, HudTheme.TEAL_DARK)
	route_card["insure"] = _kit.label(c, "RouteCardInsure", HudTheme.ROLE_LABEL, 12, HudTheme.TEAL_DARK)
	route_card["market"] = _kit.label(c, "RouteCardMarket", HudTheme.ROLE_LABEL, 12, HudTheme.TEAL_DARK)
	route_card["aligned"] = _kit.label(c, "RouteCardAligned", HudTheme.ROLE_LABEL, 12, HudTheme.TEAL_DARK)


## The route the selection would take, when the card is up: {} otherwise. The card is up
## on the Map tab while docked with another station picked (LT/RT) and a lane to it.
func route_card_plan(controller: RunController, loop: M0Loop, hud: OrbitalHUD, market_modal: Panel) -> Dictionary:
	if controller == null or loop == null or hud == null or controller.is_in_transit() or controller.docked_at == "":
		return {}
	if loop.tab != M0Loop.Tab.MAP or loop.overlay_state != M0Loop.OVERLAY_NONE or loop.sleep_trap_active() or (market_modal != null and market_modal.visible):
		return {}
	var plan: Dictionary = controller.can_depart(hud.active_station, loop.market, hud.active_lane)
	if int(plan["rounds"]) <= 0:
		return {}
	return plan


## Refreshes the route card and returns true when map layout/redraw should be marked dirty.
func refresh_route_card(controller: RunController, loop: M0Loop, hud: OrbitalHUD, market_modal: Panel, text_scale: float) -> bool:
	var c: HudKit.Plate = route_card["plate"]
	var in_transit: bool = controller != null and controller.is_in_transit()
	var origin: String = controller.docked_at if controller != null else ""
	var dest: String = hud.active_station if hud != null else ""
	var lane: String = hud.active_lane if hud != null else ""
	var mkt_vis: bool = market_modal != null and market_modal.visible
	var show_gate: bool = controller != null and loop != null and hud != null and not in_transit and origin != "" and loop.tab == M0Loop.Tab.MAP and loop.overlay_state == M0Loop.OVERLAY_NONE and not loop.sleep_trap_active() and not mkt_vis
	var cargo_hash: int = controller.cargo.hash() if controller != null else 0
	var escort_raw: bool = loop != null and loop.escort_enabled
	var insure_on: bool = loop != null and loop.insurance_enabled
	var round_num: int = controller.get_current_round() if controller != null else 0
	var mkt_ver: int = hud.get_market_version() if hud != null else 0
	var perk_hash: int = controller.perk_modifiers.hash() if controller != null else 0
	var upg_hash: int = controller.upgrades.tiers.hash() if (controller != null and controller.upgrades != null) else 0
	var debt_now: int = controller.doomsday.get_total_debt() if (controller != null and controller.doomsday != null) else 0
	var bounty_traced: bool = bool(controller.world.bounty_on_player(round_num).get("traced", false)) if (controller != null and controller.world != null) else false
	var wing_cnt: int = controller.wingman_count() if controller != null else 0
	var fast_key: Array = [
		show_gate,
		controller.get_instance_id() if controller != null else 0,
		origin,
		dest,
		lane,
		round_num,
		controller.cr if controller != null else 0,
		debt_now,
		cargo_hash,
		mkt_ver,
		perk_hash,
		upg_hash,
		bounty_traced,
		controller.ships.size() if controller != null else 0,
		wing_cnt,
		escort_raw,
		insure_on,
		Loc.current(),
		text_scale,
		Palette.current(),
		InputRemap.active_mode,
	]
	if fast_key == _route_card_fast_key:
		return false
	_route_card_fast_key = fast_key
	_route_card_eval_count += 1
	var plan: Dictionary = route_card_plan(controller, loop, hud, market_modal)
	var next_vis: bool = not plan.is_empty()
	var dirty: bool = false
	if c.visible != next_vis:
		c.visible = next_vis
		dirty = true
	if plan.is_empty():
		return dirty
	var toll: int = int(plan["toll"])
	var fuel_key: Array = [int(plan["fuel_units"]), int(plan["fuel_hold"]), int(plan["fuel_buy"]), int(plan["fuel_cr"]), int(plan["fuel_bps"]), str(plan["reason"])]
	var eq: Dictionary = loop.escort_quote(dest) if loop != null else {}
	var escort_on: bool = escort_raw and bool(eq.get("affordable", false))
	var iq: Dictionary = loop.cargo_insurance_quote(dest) if loop != null else {}
	var edge: Dictionary = hud.best_route_edge(dest, str(plan.get("lane", "")))
	var risk: Dictionary = Corridors.quote(controller, origin, dest, str(plan.get("lane", "")), escort_on)
	if not HudKit.sig_changed(_sig, "route_card", [origin, dest, int(plan["rounds"]), toll, fuel_key, risk, escort_on, eq, insure_on, iq, edge, Loc.current(), text_scale, InputRemap.active_mode]):
		return dirty
	var tight: bool = text_scale > 1.0
	var pad: float = 6.0 if tight else ROUTE_CARD_PAD
	var card_h: float = _layout_route_card_pass(ROUTE_CARD_MAX_W, pad, tight, origin, dest, plan, toll, risk, escort_on, eq, insure_on, iq, edge)
	if card_h > ROUTE_CARD_WIDE_MAX_H:
		# A card taller than 220 px cannot clear every station disc across all 48 orbital rounds
		# at 340 px wide (e.g. rounds 30-32, 46); compact to 280 px, which fits full-height.
		_layout_route_card_pass(ROUTE_CARD_COMPACT_W, pad, tight, origin, dest, plan, toll, risk, escort_on, eq, insure_on, iq, edge)
	c.queue_redraw()
	return true


func _layout_route_card_pass(max_w: float, pad: float, tight: bool, origin: String, dest: String, plan: Dictionary, toll: int, risk: Dictionary, escort_on: bool, eq: Dictionary, insure_on: bool, iq: Dictionary, edge: Dictionary) -> float:
	var c: HudKit.Plate = route_card["plate"]
	var inner_max: float = max_w - 2.0 * pad
	var title: Label = route_card["title"]
	var title_w: float = _kit.fit_text(title, tr("MAP_CARD_TITLE"), inner_max)
	var caps: Dictionary = {"from": tr("MAP_CARD_FROM"), "to": tr("MAP_CARD_TO"), "eta": tr("MAP_CARD_ETA")}
	var vals: Dictionary = {"from": Loc.station(origin).to_upper(), "to": Loc.station(dest).to_upper(), "eta": Loc.rounds_text(int(plan["rounds"]))}
	var has_fuel: bool = int(plan["fuel_units"]) > 0
	if has_fuel:
		caps["fuel"] = tr("MAP_CARD_FUEL")
		vals["fuel"] = tr("MAP_CARD_FUEL_BUY") % [int(plan["fuel_units"]), int(plan["fuel_cr"])] if int(plan["fuel_buy"]) > 0 else tr("MAP_CARD_FUEL_HOLD") % int(plan["fuel_units"])
	for k in ["fuel"]:
		(route_card[k + "_cap"] as Label).visible = has_fuel
		(route_card[k + "_val"] as Label).visible = has_fuel
	# Piracy and hazard risk after perks, as percents (#139). A raid chance of 0 is real: an
	# empty hold is not worth raiding.
	var risk_line: Label = route_card["risk"]
	var risk_w: float = _fit_compact_line(risk_line, tr("MAP_CARD_RISK") % [risk_pct(int(risk["piracy_bps"])), risk_pct(int(risk["hazard_bps"]))], inner_max)
	# Best last-seen net CR/round route edge respecting CME fog/staleness (#266).
	var edge_line: Label = route_card["edge"]
	var show_edge: bool = bool(edge.get("ok", false)) or bool(edge.get("cme_fog", false))
	edge_line.visible = show_edge
	var edge_w: float = 0.0
	if show_edge:
		if bool(edge.get("ok", false)):
			var cpr: int = int(edge.get("cr_per_round", 0))
			var sign_s: String = "+" if cpr >= 0 else ""
			var com_name: String = Loc.commodity(str(edge.get("commodity", "")))
			var edge_text: String = (tr("MAP_CARD_EDGE_STALE") % [sign_s, cpr, com_name, int(edge.get("seen_round", 0))]) if (bool(edge.get("stale", false)) and int(edge.get("seen_round", -1)) >= 0) else (tr("MAP_CARD_EDGE_LIVE") % [sign_s, cpr, com_name])
			edge_w = _fit_compact_line(edge_line, edge_text, inner_max)
			edge_line.add_theme_color_override("font_color", HudTheme.SLATE if bool(edge.get("cme_fog", false)) else (HudTheme.TEAL_DARK if cpr >= 0 else HudTheme.RUST_DARK))
		else:
			edge_w = _fit_compact_line(edge_line, tr("MAP_CARD_EDGE_FOG"), inner_max)
			edge_line.add_theme_color_override("font_color", HudTheme.RUST_DARK)
	var short_fuel: bool = str(plan["reason"]) == "INSUFFICIENT_FUEL"
	(route_card["fuel_val"] as Label).add_theme_color_override("font_color", HudTheme.RUST_DARK if short_fuel else PAPER_TEXT_COLOR)
	var cap_w: float = 0.0
	for k in caps:
		var cl: Label = route_card[k + "_cap"]
		cl.text = caps[k]
		cap_w = maxf(cap_w, _kit.natural_width(cl, caps[k]))
	var val_max: float = inner_max - cap_w - ROUTE_CARD_GAP
	var val_w: float = 0.0
	var row_h: Dictionary = {}
	for k in vals:
		var vl: Label = route_card[k + "_val"]
		var w: float = _fit_compact_line(vl, vals[k], val_max)
		val_w = maxf(val_w, w)
		var h: float = HudKit.line_height(vl)
		if vl.autowrap_mode != TextServer.AUTOWRAP_OFF:
			h = HudKit.wrapped_height(vl, vals[k], val_max)
		row_h[k] = maxf(h, HudKit.line_height(route_card[k + "_cap"]))
	var belt: HudKit.Plate = route_card["belt"]
	var smuggle: bool = bool(risk["smuggle"])
	belt.visible = toll > 0 or smuggle
	var belt_w: float = 0.0
	if smuggle:
		var lane_def: Dictionary = Corridors.smuggle_lane(origin, dest, str(plan.get("lane", "")))
		var lane_name: String = Loc.data_text("LANE_%s_NAME" % str(plan["lane"]).to_upper(), str(lane_def.get("name", ""))).to_upper()
		_kit.set_tag(belt, tr("MAP_CARD_SMUGGLE") % lane_name, HudTheme.TEAL_DARK, HudTheme.BONE, inner_max)
		belt_w = belt.size.x
	elif toll > 0:
		_kit.set_tag(belt, tr("MAP_CARD_BELT") % toll, HudTheme.RUST_DARK, HudTheme.BONE, inner_max)
		belt_w = belt.size.x
	# The fuel_hedge perk, when owned: one small line under the fuel row.
	var hedge: Label = route_card["hedge"]
	var hedge_on: bool = has_fuel and int(plan["fuel_bps"]) > 0
	hedge.visible = hedge_on
	var hedge_w: float = 0.0
	if hedge_on:
		hedge_w = _fit_compact_line(hedge, tr("MAP_CARD_FUEL_HEDGED") % (int(plan["fuel_bps"]) / 100), inner_max)
	# The black_market_corridors perk, when owned: its cut of the piracy odds, one line.
	var market_line: Label = route_card["market"]
	var market_on: bool = bool(risk["perk"])
	market_line.visible = market_on
	var market_w: float = 0.0
	if market_on:
		market_w = _fit_compact_line(market_line, tr("MAP_CARD_BLACK_MARKET") % ((Corridors.BPS - int(risk["perk_bps"])) / 100), inner_max)
	var kb: bool = InputRemap.active_mode == InputRemap.InputMode.KEYBOARD_MOUSE
	# Pre-departure security escort toggle (#228, #233, #250, #252).
	var escort_line: Label = route_card["escort"]
	var show_escort: bool = bool(eq.get("eligible", false))
	escort_line.visible = show_escort
	var escort_w: float = 0.0
	if show_escort:
		var escort_cut_pct: int = int(round(Piracy.ESCORT_CUT * 100.0))
		var escort_key: String = ("MAP_CARD_ESCORT_ON_KB" if kb else "MAP_CARD_ESCORT_ON") if escort_on else ("MAP_CARD_ESCORT_OFF_KB" if kb else "MAP_CARD_ESCORT_OFF")
		var escort_text: String = tr(escort_key) % [int(eq.get("fee", 0)), escort_cut_pct]
		escort_w = _fit_compact_line(escort_line, escort_text, inner_max)
		escort_line.add_theme_color_override("font_color", HudTheme.TEAL_DARK if escort_on else (HudTheme.INK if bool(eq.get("affordable", false)) else HudTheme.RUST_DARK))
	# Pre-departure cargo insurance toggle (#266).
	var insure_line: Label = route_card["insure"]
	var show_insure: bool = bool(iq.get("eligible", false))
	insure_line.visible = show_insure
	var insure_w: float = 0.0
	if show_insure:
		var ins_pct: int = int(iq.get("payout_bps", Hazards.INSURANCE_PAYOUT_BPS)) / 100
		var ins_text: String
		if bool(iq.get("waived", false)) and insure_on:
			ins_text = tr("MAP_CARD_INSURE_WAIVED_KB" if kb else "MAP_CARD_INSURE_WAIVED") % ins_pct
		elif insure_on:
			ins_text = tr("MAP_CARD_INSURE_ON_KB" if kb else "MAP_CARD_INSURE_ON") % [int(iq.get("premium_cr", 0)), ins_pct]
		else:
			ins_text = tr("MAP_CARD_INSURE_OFF_KB" if kb else "MAP_CARD_INSURE_OFF") % [int(iq.get("premium_cr", 0)), ins_pct]
		insure_w = _fit_compact_line(insure_line, ins_text, inner_max)
		insure_line.add_theme_color_override("font_color", HudTheme.TEAL_DARK if insure_on else (HudTheme.INK if bool(iq.get("affordable", false)) else HudTheme.RUST_DARK))
	# An open alignment window halves the lane's hazard odds (data: hazard.aligned_bps).
	var aligned_line: Label = route_card["aligned"]
	var aligned_on: bool = bool(risk["aligned"])
	aligned_line.visible = aligned_on
	var aligned_w: float = 0.0
	if aligned_on:
		aligned_w = _fit_compact_line(aligned_line, tr("MAP_CARD_ALIGNED") % ((Corridors.BPS - int((Corridors.data().get("hazard", {}) as Dictionary).get("aligned_bps", Corridors.BPS))) / 100), inner_max)
	var inner_w: float = maxf(maxf(maxf(maxf(maxf(maxf(maxf(maxf(maxf(title_w, belt_w), hedge_w), market_w), escort_w), insure_w), edge_w), aligned_w), risk_w), cap_w + ROUTE_CARD_GAP + val_w)
	var y: float = pad
	title.position = Vector2(pad, y)
	title.size = Vector2(inner_w, HudKit.line_height(title))
	y += title.size.y + (2.0 if tight else 4.0)
	for k in (["from", "to", "eta", "fuel"] if has_fuel else ["from", "to", "eta"]):
		var cl: Label = route_card[k + "_cap"]
		var vl: Label = route_card[k + "_val"]
		cl.position = Vector2(pad, y)
		cl.size = Vector2(cap_w, row_h[k])
		vl.position = Vector2(pad + cap_w + ROUTE_CARD_GAP, y)
		vl.size = Vector2(inner_w - cap_w - ROUTE_CARD_GAP, row_h[k])
		y += float(row_h[k]) + (0.0 if tight else 1.0)
	var rh: float = HudKit.wrapped_height(risk_line, risk_line.text, inner_w) if risk_line.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(risk_line)
	risk_line.position = Vector2(pad, y)
	risk_line.size = Vector2(inner_w, rh)
	y += rh + (1.0 if tight else 2.0)
	if show_edge:
		var edh: float = HudKit.wrapped_height(edge_line, edge_line.text, inner_w) if edge_line.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(edge_line)
		edge_line.position = Vector2(pad, y)
		edge_line.size = Vector2(inner_w, edh)
		y += edh
	if hedge_on:
		var hh: float = HudKit.wrapped_height(hedge, hedge.text, inner_w) if hedge.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(hedge)
		hedge.position = Vector2(pad, y)
		hedge.size = Vector2(inner_w, hh)
		y += hh
	if market_on:
		var mh: float = HudKit.wrapped_height(market_line, market_line.text, inner_w) if market_line.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(market_line)
		market_line.position = Vector2(pad, y)
		market_line.size = Vector2(inner_w, mh)
		y += mh
	if show_escort:
		var eh: float = HudKit.wrapped_height(escort_line, escort_line.text, inner_w) if escort_line.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(escort_line)
		escort_line.position = Vector2(pad, y)
		escort_line.size = Vector2(inner_w, eh)
		y += eh
	if show_insure:
		var ih: float = HudKit.wrapped_height(insure_line, insure_line.text, inner_w) if insure_line.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(insure_line)
		insure_line.position = Vector2(pad, y)
		insure_line.size = Vector2(inner_w, ih)
		y += ih
	if aligned_on:
		var ah: float = HudKit.wrapped_height(aligned_line, aligned_line.text, inner_w) if aligned_line.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(aligned_line)
		aligned_line.position = Vector2(pad, y)
		aligned_line.size = Vector2(inner_w, ah)
		y += ah
	if belt.visible:
		y += (1.0 if tight else 2.0)
		belt.position = Vector2(pad, y)
		y += belt.size.y
	c.size = Vector2(inner_w + 2.0 * pad, y + pad)
	return c.size.y


## Handles clicking the route card's escort or insurance lines.
func handle_route_card_mouse_event(event: InputEvent, loop: M0Loop, in_tree: bool) -> bool:
	var c: HudKit.Plate = route_card.get("plate") as HudKit.Plate
	var escort_line: Label = route_card.get("escort") as Label
	var insure_line: Label = route_card.get("insure") as Label
	if c == null or not c.visible or loop == null or loop.tab != M0Loop.Tab.MAP or loop.overlay_state != M0Loop.OVERLAY_NONE or loop.sleep_trap_active() or not (event is InputEventMouseButton):
		return false
	var mb := event as InputEventMouseButton
	if not mb.pressed or mb.button_index != MOUSE_BUTTON_LEFT:
		return false
	var local_pos: Vector2 = mb.position - c.position - (map_panel.position if map_panel != null else Vector2.ZERO)
	if in_tree:
		local_pos = c.get_global_transform_with_canvas().affine_inverse() * mb.position
	if escort_line != null and escort_line.visible and Rect2(escort_line.position, escort_line.size).grow(4.0).has_point(local_pos):
		return loop.dispatch_action(M0Loop.ACT_TOGGLE_ESCORT)
	if insure_line != null and insure_line.visible and Rect2(insure_line.position, insure_line.size).grow(4.0).has_point(local_pos):
		return loop.dispatch_action(M0Loop.ACT_TOGGLE_INSURANCE)
	return false


## A risk in bps as a whole percent; a chance that exists never reads below 1%.
static func risk_pct(bps: int) -> int:
	return 0 if bps <= 0 else maxi(1, (bps + 50) / 100)


## Fits a secondary route-card line compactly on one line: resets to the scaled base size,
## narrows via width axis, then steps font size down (floor 80% / MIN_FONT_SIZE) before
## permitting wrap so 115%/130% pseudo-locale cards avoid vertical bloat.
func _fit_compact_line(lbl: Label, text: String, max_w: float) -> float:
	var full_fs: int = _kit.scaled(int(lbl.get_meta(HudKit.BASE_SIZE_META)))
	var min_fs: int = AccessibilitySettings.MIN_FONT_SIZE
	lbl.add_theme_font_size_override("font_size", full_fs)
	var w: float = _kit.fit_text(lbl, text, max_w)
	if lbl.autowrap_mode != TextServer.AUTOWRAP_OFF:
		for pct in [90, 85, 80]:
			var fs: int = maxi(min_fs, full_fs * pct / 100)
			if fs >= full_fs:
				continue
			lbl.add_theme_font_size_override("font_size", fs)
			w = _kit.fit_text(lbl, text, max_w)
			if lbl.autowrap_mode == TextServer.AUTOWRAP_OFF:
				break
		if lbl.autowrap_mode != TextServer.AUTOWRAP_OFF:
			lbl.add_theme_font_size_override("font_size", maxi(min_fs, full_fs * 80 / 100))
			w = _kit.fit_text(lbl, text, max_w)
	return w


## The card's rect at `spot` in map-panel px: its hard shadow and a margin included.
func route_card_rect_at(spot: Vector2) -> Rect2:
	var c: HudKit.Plate = route_card["plate"]
	return Rect2(spot, c.size + Vector2(4.0, 4.0)).grow(2.0)


func refresh_map_status(controller: RunController, loop: M0Loop, hud: OrbitalHUD) -> void:
	var in_transit: bool = controller != null and controller.is_in_transit()
	var transit_org: String = str(controller.transit.get("origin", "")) if in_transit else ""
	var transit_dst: String = str(controller.transit.get("destination", "")) if in_transit else ""
	var transit_arr: int = int(controller.transit.get("arrive_tick", 0)) if in_transit else 0
	var transit_delay: int = int(controller.transit.get("delay_rounds", 0)) if in_transit else 0
	var stage_i: int = controller.doomsday.stage if (controller != null and controller.doomsday != null) else -1
	var debt_now: int = controller.doomsday.get_total_debt() if (controller != null and controller.doomsday != null) else 0
	var open_c: Dictionary = loop.open_contract() if loop != null else {}
	var depart_reason: String = loop.voyage_ctrl.last_depart_reason if (loop != null and loop.voyage_ctrl != null) else ""
	var depart_check_hash: int = loop.voyage_ctrl.last_depart_check.hash() if (depart_reason != "" and loop != null and loop.voyage_ctrl != null) else 0
	var perk_hash: int = controller.perk_modifiers.hash() if controller != null else 0
	var upg_hash: int = controller.upgrades.tiers.hash() if (controller != null and controller.upgrades != null) else 0
	var fast_key: Array = [
		controller.get_instance_id() if controller != null else 0,
		controller.get_current_round() if controller != null else 0,
		controller.docked_at if controller != null else "",
		in_transit,
		transit_org,
		transit_dst,
		transit_arr,
		transit_delay,
		hud.active_station if hud != null else "",
		hud.active_lane if hud != null else "",
		controller.cr if controller != null else 0,
		debt_now,
		controller.cargo.hash() if controller != null else 0,
		hud.get_market_version() if hud != null else 0,
		perk_hash,
		upg_hash,
		stage_i,
		depart_reason,
		depart_check_hash,
		int(open_c.get("id", -1)) if not open_c.is_empty() else -1,
		int(open_c.get("qty", 0)) if not open_c.is_empty() else 0,
		int(open_c.get("due_round", 0)) if not open_c.is_empty() else 0,
		controller.ships[0].get("hull_pct", 100) if (controller != null and not controller.ships.is_empty() and controller.ships[0] is Dictionary) else 100,
		Loc.current(),
		_kit.text_scale if _kit != null else 1.0,
		InputRemap.active_mode,
	]
	if fast_key == _map_status_fast_key:
		return
	_map_status_fast_key = fast_key
	_map_status_eval_count += 1
	var built: Dictionary = _build_map_status(controller, loop, hud)
	var text: String = str(built["text"])
	if not HudKit.sig_changed(_sig, "map_status", [text, Loc.current(), InputRemap.active_mode]):
		return
	map_label.text = text
	var w: float = 460.0
	map_label.position = Vector2(16.0, 8.0)
	map_label.size = Vector2(w, HudKit.wrapped_height(map_label, text, w))
	_status_hint_rects.clear()
	var lines: Array = built["lines"]
	var hint_rows: Dictionary = built["hints"]
	for hint_id in hint_rows:
		var idx: int = int(hint_rows[hint_id])
		var y0: float = 0.0
		if idx > 0:
			var before_txt: String = "\n".join(PackedStringArray(lines.slice(0, idx)))
			y0 = HudKit.wrapped_height(map_label, before_txt, w)
		var through_txt: String = "\n".join(PackedStringArray(lines.slice(0, idx + 1)))
		var y1: float = HudKit.wrapped_height(map_label, through_txt, w)
		_status_hint_rects[str(hint_id)] = Rect2(0.0, y0, w, maxf(14.0, y1 - y0))


## Handles clicking the MAP_TOW_HINT or MAP_TRIBUTE_HINT lines inside MapStatus.
func handle_map_status_mouse_event(event: InputEvent, loop: M0Loop, in_tree: bool) -> bool:
	if map_label == null or not map_label.visible or _status_hint_rects.is_empty() or loop == null or loop.tab != M0Loop.Tab.MAP or not (event is InputEventMouseButton):
		return false
	var mb := event as InputEventMouseButton
	if not mb.pressed or mb.button_index != MOUSE_BUTTON_LEFT:
		return false
	var local_pos: Vector2 = mb.position - map_label.position - (map_panel.position if map_panel != null else Vector2.ZERO)
	if in_tree:
		local_pos = map_label.get_global_transform_with_canvas().affine_inverse() * mb.position
	if _status_hint_rects.has("tow") and (_status_hint_rects["tow"] as Rect2).grow(4.0).has_point(local_pos):
		return loop.request_distress_tow()
	if _status_hint_rects.has("tribute") and (_status_hint_rects["tribute"] as Rect2).grow(4.0).has_point(local_pos):
		return bool(loop.pay_tribute().get("ok", false))
	return false


## Map status text: where the ship is, and either the route the selection would
## take (docked) or the voyage's ETA (in transit), the refusal and the open contract.
func map_text(controller: RunController, loop: M0Loop, hud: OrbitalHUD) -> String:
	return str(_build_map_status(controller, loop, hud)["text"])


func _build_map_status(controller: RunController, loop: M0Loop, hud: OrbitalHUD) -> Dictionary:
	var out: PackedStringArray = []
	var hints: Dictionary = {}
	var kb: bool = InputRemap.active_mode == InputRemap.InputMode.KEYBOARD_MOUSE
	if controller.is_in_transit():
		var info: Dictionary = controller.transit_info()
		out.append(tr("MAP_TRANSIT") % [Loc.station(str(info["origin"])), Loc.station(str(info["destination"]))])
		out.append(tr("MAP_TRANSIT_ETA") % Loc.rounds_text(int(info["eta_rounds"])))
		var ob: Dictionary = loop.storm_delay_info() if loop != null else {}
		if bool(ob.get("active", false)):
			out.append(tr("MAP_OVERBURN_HINT_KB" if kb else "MAP_OVERBURN_HINT") % [int(ob.get("fuel_units", 0)), int(ob.get("hull_pct", 0))])
		return {"text": "\n".join(out), "lines": Array(out), "hints": hints}
	out.append(tr("HUD_MAP_DOCKED") % Loc.station(controller.docked_at))
	var plan: Dictionary = controller.can_depart(hud.active_station, loop.market, hud.active_lane)
	var dest_name: String = Loc.station(hud.active_station)
	if str(plan["reason"]) == "SAME_STATION":
		# Keep docked parchment free of manual-speak ("MAP_PICK" stays reserved in CSV).
		pass
	elif int(plan["rounds"]) > 0:
		if hud.active_lane != "":
			var lane_name: String = Loc.data_text("LANE_%s_NAME" % hud.active_lane.to_upper(), str(Corridors.smuggle_lane(controller.docked_at, hud.active_station, hud.active_lane).get("name", "")))
			out.append(tr("MAP_ROUTE_LANE") % [dest_name, lane_name, Loc.rounds_text(int(plan["rounds"]))])
		elif int(plan["toll"]) > 0:
			out.append(tr("MAP_ROUTE_TOLL") % [dest_name, Loc.rounds_text(int(plan["rounds"])), int(plan["toll"])])
		else:
			out.append(tr("MAP_ROUTE") % [dest_name, Loc.rounds_text(int(plan["rounds"]))])
	var refusal: String = loop.depart_message()
	if refusal != "":
		out.append(refusal)
	var open: Dictionary = loop.open_contract()
	if not open.is_empty():
		out.append(tr("MAP_CONTRACT") % [int(open["qty"]), Loc.commodity(str(open["commodity"])), Loc.station(str(controller.world.def(str(open["baron"])).get("anchor", ""))), int(open["due_round"])])
	var tow: Dictionary = loop.distress_tow_state()
	if bool(tow.get("eligible", false)):
		hints["tow"] = out.size()
		out.append(tr("MAP_TOW_HINT_KB" if kb else "MAP_TOW_HINT") % [int(tow.get("fee_cr", 0)), int(tow.get("fuel_units", 0))])
	if controller.doomsday != null and controller.doomsday.stage >= DoomsdayClock.Stage.UNSTABLE:
		var trib: Dictionary = loop.tribute_state()
		if bool(trib.get("ok", false)):
			hints["tribute"] = out.size()
			out.append(tr("MAP_TRIBUTE_HINT_KB" if kb else "MAP_TRIBUTE_HINT") % [int(trib.get("amount_cr", 0)), int(trib.get("ticks_gain", 0))])
	return {"text": "\n".join(out), "lines": Array(out), "hints": hints}
