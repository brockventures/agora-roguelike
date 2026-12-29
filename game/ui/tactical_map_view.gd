class_name TacticalMapView
extends RefCounted
## Tactical map presentation view extracted from `res://scenes/main.gd` (#229, #261).
## Owns the map status overlay label, route preview card, orbit plane polygon cache,
## trailing wake & dashed ring drawing, label collision placer (`map_layout`), and
## vessel / rival fleet rendering.
## Follows the `FleetPanelView` pattern: holds only UI node refs and `_kit`, never
## `MainScene`, `RunController`, `M0Loop`, `OrbitalHUD`, or `SolTacticalMap`.

## Font size of the tactical map's station names at 100% text scale.
const MAP_FONT_SIZE: int = 14
const PAPER_TEXT_COLOR := HudTheme.INK
const ROUTE_CARD_MAX_W: float = 340.0
const ROUTE_CARD_COMPACT_W: float = 280.0
const ROUTE_CARD_WIDE_MAX_H: float = 220.0
const ROUTE_CARD_PAD: float = 10.0
const ROUTE_CARD_GAP: float = 8.0

## Orbit lines are a trailing wake: full ink at the body, fading to 0 alpha over the full turn
## behind it (opposite the direction of travel). Thin: 1.5 px, the active rust ring 2 px.
const MAP_WAKE_WIDTH: float = 1.5
const MAP_WAKE_ACTIVE_WIDTH: float = 2.0
const MAP_WAKE_SEGMENTS: int = 128

## The orbital plane as a faint disc behind the rings: three flat elliptical bands from the
## paper tone near the Sun to a slightly deeper one at the rim. Cached until geometry or palette changes.
const ORBIT_PLANE_BANDS: Array = [[1.0, 0.45], [0.62, 0.3], [0.3, 0.15]]
const ORBIT_PLANE_SEGMENTS: int = 64
const MAP_LABEL_LINE_GAP: float = 2.0
## Docked station dashed ring is drawn at STATION_NODE_RADIUS_PX + 13.0; keep labels outside +14.0.
const DOCKED_RING_CLEARANCE_PX: float = SolTacticalMap.STATION_NODE_RADIUS_PX + 14.0
## Extra clearance beyond Sol's disc so the SOL tag clears its upper Dyson arc.
const SOL_LABEL_CLEARANCE_PX: float = SolTacticalMap.SOL_NODE_RADIUS_PX + 8.0

var map_panel: Panel = null
var map_label: Label = null
var route_card: Dictionary = {}
var _status_hint_rects: Dictionary = {}
var _kit: HudKit = null
var _sig: Dictionary = {}

var _orbit_plane_cache_key: Array = []
var _orbit_plane_polys: Array[PackedVector2Array] = []
var _orbit_plane_colors: Array[Color] = []
var _orbit_plane_build_count: int = 0

var _map_layout_cache: Dictionary = {}
var _map_layout_sig: Array = []
var _map_last_ring_march: float = -1.0
var _map_last_pulse_phase: float = -1.0
var map_dirty: bool = true


func clear_sig() -> void:
	_sig.clear()


func _changed(key: String, value: Variant) -> bool:
	var s: String = var_to_str(value)
	if _sig.get(key, "") == s:
		return false
	_sig[key] = s
	return true


static func _scaled_size(base: int, text_scale: float) -> int:
	return int(round(float(base) * text_scale))


func build(parent_map_panel: Panel, kit: HudKit) -> void:
	map_panel = parent_map_panel
	_kit = kit
	map_label = kit.label(map_panel, "MapStatus", HudTheme.ROLE_HINT, 14, PAPER_TEXT_COLOR)
	map_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	map_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# A paper halo keeps the text legible where an orbit ring passes behind it.
	map_label.add_theme_constant_override("outline_size", 6)
	map_label.add_theme_color_override("font_outline_color", HudTheme.PAPER)
	map_panel.clip_contents = true
	# Map icons are 256px art drawn at 40-68px; mipmaps keep the minified edges clean.
	map_panel.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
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
	if loop.tab != M0Loop.Tab.MAP or loop.overlay_state != M0Loop.OVERLAY_NONE or (market_modal != null and market_modal.visible):
		return {}
	var plan: Dictionary = controller.can_depart(hud.active_station, loop.market, hud.active_lane)
	if int(plan["rounds"]) <= 0:
		return {}
	return plan


func refresh_route_card(controller: RunController, loop: M0Loop, hud: OrbitalHUD, market_modal: Panel, text_scale: float) -> void:
	var c: HudKit.Plate = route_card["plate"]
	var plan: Dictionary = route_card_plan(controller, loop, hud, market_modal)
	var next_vis: bool = not plan.is_empty()
	if c.visible != next_vis:
		c.visible = next_vis
		map_dirty = true
	if plan.is_empty():
		return
	var origin: String = controller.docked_at
	var dest: String = hud.active_station
	var toll: int = int(plan["toll"])
	var fuel_key: Array = [int(plan["fuel_units"]), int(plan["fuel_hold"]), int(plan["fuel_buy"]), int(plan["fuel_cr"]), int(plan["fuel_bps"]), str(plan["reason"])]
	var escort_raw: bool = loop != null and loop.escort_enabled
	var eq: Dictionary = loop.escort_quote(dest) if loop != null else {}
	var escort_on: bool = escort_raw and bool(eq.get("affordable", false))
	var insure_on: bool = loop != null and loop.insurance_enabled
	var iq: Dictionary = loop.cargo_insurance_quote(dest) if loop != null else {}
	var edge: Dictionary = hud.best_route_edge(dest, str(plan.get("lane", "")))
	var risk: Dictionary = Corridors.quote(controller, origin, dest, str(plan.get("lane", "")), escort_on)
	if not _changed("route_card", [origin, dest, int(plan["rounds"]), toll, fuel_key, risk, escort_on, eq, insure_on, iq, edge, Loc.current(), text_scale]):
		return
	var tight: bool = text_scale > 1.0
	var pad: float = 6.0 if tight else ROUTE_CARD_PAD
	var card_h: float = _layout_route_card_pass(ROUTE_CARD_MAX_W, pad, tight, origin, dest, plan, toll, risk, escort_on, eq, insure_on, iq, edge)
	if card_h > ROUTE_CARD_WIDE_MAX_H:
		# A card taller than 220 px cannot clear every station disc across all 48 orbital rounds
		# at 340 px wide (e.g. rounds 30-32, 46); compact to 280 px, which fits full-height.
		_layout_route_card_pass(ROUTE_CARD_COMPACT_W, pad, tight, origin, dest, plan, toll, risk, escort_on, eq, insure_on, iq, edge)
	c.queue_redraw()
	map_dirty = true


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
		_kit.set_tag(belt, tr("MAP_CARD_BELT") % toll, HudTheme.RUST, HudTheme.BONE, inner_max)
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
	# Pre-departure security escort toggle (#228, #233, #250, #252).
	var escort_line: Label = route_card["escort"]
	var show_escort: bool = bool(eq.get("eligible", false))
	escort_line.visible = show_escort
	var escort_w: float = 0.0
	if show_escort:
		var escort_cut_pct: int = int(round(Piracy.ESCORT_CUT * 100.0))
		var escort_text: String = (tr("MAP_CARD_ESCORT_ON") if escort_on else tr("MAP_CARD_ESCORT_OFF")) % [int(eq.get("fee", 0)), escort_cut_pct]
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
			ins_text = tr("MAP_CARD_INSURE_WAIVED") % ins_pct
		elif insure_on:
			ins_text = tr("MAP_CARD_INSURE_ON") % [int(iq.get("premium_cr", 0)), ins_pct]
		else:
			ins_text = tr("MAP_CARD_INSURE_OFF") % [int(iq.get("premium_cr", 0)), ins_pct]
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
	if c == null or not c.visible or loop == null or loop.tab != M0Loop.Tab.MAP or not (event is InputEventMouseButton):
		return false
	var mb := event as InputEventMouseButton
	if not mb.pressed or mb.button_index != MOUSE_BUTTON_LEFT:
		return false
	var local_pos: Vector2 = mb.position - c.position - (map_panel.position if map_panel != null else Vector2.ZERO)
	if in_tree:
		local_pos = c.get_global_transform_with_canvas().affine_inverse() * mb.position
	if escort_line != null and escort_line.visible and Rect2(escort_line.position, escort_line.size).grow(4.0).has_point(local_pos):
		return loop.toggle_escort()
	if insure_line != null and insure_line.visible and Rect2(insure_line.position, insure_line.size).grow(4.0).has_point(local_pos):
		return loop.toggle_insurance()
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


## Where the card may sit, best first: bottom right (clear of the toasts), bottom left,
## top right, then under the status text; only corners where it covers no node and stays on
## the map. [] when the card is down. A fixed order, so a round gives the same answer.
func route_card_spots(discs: Dictionary, ticker_panel: Panel) -> Array:
	var c: HudKit.Plate = route_card.get("plate")
	if c == null or not c.visible:
		return []
	var panel: Vector2 = map_panel.size
	var limit: Rect2 = map_label_bounds(ticker_panel)
	var below_status: float = map_label.position.y + map_label.size.y + 6.0
	var x_end: float = panel.x - c.size.x - 16.0
	var y_end: float = limit.end.y - c.size.y - 8.0
	# Tightest legal positions strictly enclosed by `limit` (route_card_rect_at adds 4 px shadow + 2 px grow).
	var min_x: float = limit.position.x + 2.0
	var max_x: float = limit.end.x - c.size.x - 6.0
	var min_y: float = limit.position.y + 2.0
	var max_y: float = limit.end.y - c.size.y - 6.0
	var x_mid: float = clampf((min_x + max_x) * 0.5, min_x, maxf(min_x, max_x))
	var y_mid: float = clampf((min_y + max_y) * 0.5, min_y, maxf(min_y, max_y))
	var corners: Array = [Vector2(x_end, y_end), Vector2(16.0, y_end),
		Vector2(x_end, 12.0), Vector2(16.0, below_status)]
	# Then, #139, along the foot of the map every 48 px: a taller card (the risk line) may find no
	# corner clear of the orbiting discs, and a gap between them still takes it.
	var sx: float = 16.0 + 48.0
	while sx < x_end - 48.0:
		corners.append(Vector2(sx, y_end))
		sx += 48.0
	# Mid-edge candidates (mid-bottom, mid-top, mid-right, mid-left) before scanning margins.
	corners.append(Vector2(x_mid, y_end))
	corners.append(Vector2(x_mid, 12.0))
	corners.append(Vector2(x_end, y_mid))
	corners.append(Vector2(16.0, y_mid))
	# If the taller #266 route card still has no clear foot slot at 130% pseudo-locale,
	# also probe the top edge and right/left vertical margins in fixed deterministic order.
	var tx: float = x_end - 48.0
	while tx > 16.0:
		corners.append(Vector2(tx, 12.0))
		tx -= 48.0
	var sy: float = 12.0 + 24.0
	while sy < y_end:
		corners.append(Vector2(x_end, sy))
		corners.append(Vector2(16.0, sy))
		sy += 24.0
	# Clamped outer-edge nudges (bottom, top, right, left) for tight 115%/130% pseudo heights.
	if max_x >= min_x and max_y >= min_y:
		var edge_xs: Array = [max_x, min_x, x_mid]
		var ex: float = min_x + 32.0
		while ex < max_x:
			edge_xs.append(ex)
			ex += 32.0
		for cx in edge_xs:
			corners.append(Vector2(cx, max_y))
			corners.append(Vector2(cx, min_y))
		var edge_ys: Array = [max_y, min_y, y_mid]
		var ey: float = min_y + 20.0
		while ey < max_y:
			edge_ys.append(ey)
			ey += 20.0
		for cy in edge_ys:
			corners.append(Vector2(max_x, cy))
			corners.append(Vector2(min_x, cy))
		# Deterministic interior sweep across the map as a final disc-clearing fallback.
		var ix: float = min_x + 32.0
		while ix < max_x:
			var iy: float = min_y + 20.0
			while iy < max_y:
				corners.append(Vector2(ix, iy))
				iy += 20.0
			ix += 32.0
	var status: Rect2 = Rect2(map_label.position, map_label.size)
	var out: Array = []
	var off_status: Array = []
	for spot in corners:
		var r: Rect2 = route_card_rect_at(spot)
		if not limit.encloses(r):
			continue
		var clear: bool = not SolTacticalMap.circle_hits_rect(map_center(), SolTacticalMap.SOL_NODE_RADIUS_PX + 4.0, r)
		for st in discs:
			# Discs only need air (the dashed ring may sit under the card in the worst, 130% pseudo case).
			if SolTacticalMap.circle_hits_rect(Vector2(discs[st]), SolTacticalMap.STATION_NODE_RADIUS_PX + 1.0, r):
				clear = false
		if clear:
			# The status text grows a line per refusal (fuel, toll): prefer a corner off it,
			# and only when every corner is on it let the card cover the text (the stress case).
			if r.intersects(status):
				off_status.append(spot)
			else:
				out.append(spot)
	out.append_array(off_status)
	if out.is_empty():
		out.append(corners[0])
	return out


## The card's rect at `spot` in map-panel px: its hard shadow and a margin included.
func route_card_rect_at(spot: Vector2) -> Rect2:
	var c: HudKit.Plate = route_card["plate"]
	return Rect2(spot, c.size + Vector2(4.0, 4.0)).grow(2.0)


func refresh_map_status(controller: RunController, loop: M0Loop, hud: OrbitalHUD) -> void:
	var built: Dictionary = _build_map_status(controller, loop, hud)
	var text: String = str(built["text"])
	if not _changed("map_status", [text, Loc.current()]):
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
	if controller.is_in_transit():
		var info: Dictionary = controller.transit_info()
		out.append(tr("MAP_TRANSIT") % [Loc.station(str(info["origin"])), Loc.station(str(info["destination"]))])
		out.append(tr("MAP_TRANSIT_ETA") % Loc.rounds_text(int(info["eta_rounds"])))
		var ob: Dictionary = loop.storm_delay_info() if loop != null else {}
		if bool(ob.get("active", false)):
			out.append(tr("MAP_OVERBURN_HINT") % [int(ob.get("fuel_units", 0)), int(ob.get("hull_pct", 0))])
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
		out.append(tr("MAP_TOW_HINT") % [int(tow.get("fee_cr", 0)), int(tow.get("fuel_units", 0))])
	if controller.doomsday != null and controller.doomsday.stage >= DoomsdayClock.Stage.UNSTABLE:
		var trib: Dictionary = loop.tribute_state()
		if bool(trib.get("ok", false)):
			hints["tribute"] = out.size()
			out.append(tr("MAP_TRIBUTE_HINT") % [int(trib.get("amount_cr", 0)), int(trib.get("ticks_gain", 0))])
	return {"text": "\n".join(out), "lines": Array(out), "hints": hints}


## Maps a point of the map model's screen space (SolTacticalMap, circular orbits around
## MAP_CENTER) to map-panel px: the orbit system is foreshortened into the 3a ellipses.
func map_point(model: Vector2) -> Vector2:
	var d: Vector2 = model - SolTacticalMap.MAP_CENTER
	return HudLayout.MAP_ORIGIN - HudLayout.MAP_RECT.position + Vector2(d.x * HudLayout.MAP_STRETCH.x, d.y * HudLayout.MAP_STRETCH.y)


func map_center() -> Vector2:
	return map_point(SolTacticalMap.MAP_CENTER)


## An orbit around the Sun (a circle of the model, an ellipse on screen) as a wake behind the
## body at panel point `body`: see draw_wake.
func draw_orbit(radius: float, color: Color, body: Vector2, active: bool = false) -> void:
	draw_wake(map_center(), Vector2(radius * HudLayout.MAP_STRETCH.x, radius * HudLayout.MAP_STRETCH.y), color, body, active)


## One draw_polyline_colors call: the ellipse starts at the body at full alpha and runs backward
## around the orbit, alpha falling linearly to 0 as it returns to the body (no seam, no near/far
## split). Bodies move counter-clockwise on screen (the display angle theta grows with the
## round; screen point = c + (rx cos theta, -ry sin theta)), so the wake behind a body at theta0
## runs theta0 - t * TAU for t from 0 to 1.
func draw_wake(c: Vector2, radii: Vector2, color: Color, body: Vector2, active: bool) -> void:
	var d: Vector2 = body - c
	var theta0: float = atan2(-d.y / radii.y, d.x / radii.x)
	var pts := PackedVector2Array()
	var cols := PackedColorArray()
	for i in MAP_WAKE_SEGMENTS + 1:
		var t: float = float(i) / float(MAP_WAKE_SEGMENTS)
		var th: float = theta0 - t * TAU
		pts.append(c + Vector2(cos(th) * radii.x, -sin(th) * radii.y))
		cols.append(Color(color, 1.0 - t))
	map_panel.draw_polyline_colors(pts, cols, MAP_WAKE_ACTIVE_WIDTH if active else MAP_WAKE_WIDTH, true)


func ensure_orbit_plane_cache(tactical_map: SolTacticalMap) -> void:
	var c: Vector2 = map_center()
	var rim: float = tactical_map.get_orbit_radius_px("ceres") + 16.0
	var panel_size: Vector2 = map_panel.size if map_panel != null else Vector2.ZERO
	var key: Array = [c, rim, HudLayout.MAP_STRETCH, panel_size, HudTheme.PAPER, HudTheme.PAPER_DEEP]
	if key == _orbit_plane_cache_key and _orbit_plane_polys.size() == ORBIT_PLANE_BANDS.size():
		return
	_orbit_plane_cache_key = key
	_orbit_plane_polys.clear()
	_orbit_plane_colors.clear()
	_orbit_plane_build_count += 1
	for band in ORBIT_PLANE_BANDS:
		var r: float = rim * float(band[0])
		var rx: float = r * HudLayout.MAP_STRETCH.x
		var ry: float = r * HudLayout.MAP_STRETCH.y
		var pts := PackedVector2Array()
		pts.resize(ORBIT_PLANE_SEGMENTS)
		for i in ORBIT_PLANE_SEGMENTS:
			var a: float = TAU * float(i) / float(ORBIT_PLANE_SEGMENTS)
			pts[i] = c + Vector2(cos(a) * rx, sin(a) * ry)
		_orbit_plane_polys.append(pts)
		_orbit_plane_colors.append(HudTheme.PAPER.lerp(HudTheme.PAPER_DEEP, float(band[1])))


func draw_orbit_plane(tactical_map: SolTacticalMap) -> void:
	ensure_orbit_plane_cache(tactical_map)
	for i in _orbit_plane_polys.size():
		map_panel.draw_colored_polygon(_orbit_plane_polys[i], _orbit_plane_colors[i])


## -1 at the far (top) edge of the orbital plane, +1 at the near (bottom) edge, for a panel point.
func map_depth(tactical_map: SolTacticalMap, p: Vector2) -> float:
	var half: float = (tactical_map.get_orbit_radius_px("ceres") + 16.0) * HudLayout.MAP_STRETCH.y
	return clampf((p.y - map_center().y) / half, -1.0, 1.0)


## A dashed ring (the MapNode "docked" ring: 8 on, 6 off).
## Strokes below WCAG 1.4.11 (3:1) against the paper ground receive a heavy INK
## casing so the ring remains clearly readable on PAPER and PAPER_DEEP.
## Batched into at most two draw_multiline() calls instead of per-dash draw_arc() loops.
func _draw_dashed_ring(center: Vector2, radius: float, color: Color, width: float, march_px: float = 0.0) -> void:
	const SUBDIVS: int = 5
	var step: float = (8.0 + 6.0) / radius
	var on: float = 8.0 / radius
	var needs_casing: bool = HudTheme.contrast(color, HudTheme.PAPER_DEEP) < HudTheme.MIN_GRAPHIC_CONTRAST
	var pad_a: float = 2.0 / radius
	var casing_pts := PackedVector2Array()
	var dash_pts := PackedVector2Array()
	# The march slides the pattern along the ring (stroke-dashoffset); one dash behind the
	# start keeps the seam covered. Clamp every segment strictly to [0.0, TAU] so wrapped
	# dashes never double-draw over the 3-o'clock seam.
	var a: float = fposmod(march_px / radius, step) - step if march_px > 0.0 else 0.0
	while a < TAU:
		var seg_start: float = maxf(a, 0.0)
		var seg_end: float = minf(a + on, TAU)
		if seg_end > seg_start:
			if needs_casing:
				var cs: float = maxf(0.0, seg_start - pad_a)
				var ce: float = minf(TAU, seg_end + pad_a)
				var prev_c := center + Vector2(cos(cs), sin(cs)) * radius
				for k in range(1, SUBDIVS + 1):
					var ang_c: float = lerpf(cs, ce, float(k) / float(SUBDIVS))
					var nxt_c := center + Vector2(cos(ang_c), sin(ang_c)) * radius
					casing_pts.append(prev_c)
					casing_pts.append(nxt_c)
					prev_c = nxt_c
			var prev := center + Vector2(cos(seg_start), sin(seg_start)) * radius
			for k in range(1, SUBDIVS + 1):
				var ang: float = lerpf(seg_start, seg_end, float(k) / float(SUBDIVS))
				var nxt := center + Vector2(cos(ang), sin(ang)) * radius
				dash_pts.append(prev)
				dash_pts.append(nxt)
				prev = nxt
		a += step
	if not casing_pts.is_empty():
		map_panel.draw_multiline(casing_pts, HudTheme.INK, width + 4.0, true)
	if not dash_pts.is_empty():
		map_panel.draw_multiline(dash_pts, color, width, true)


## Label boxes for the station names on the foreshortened map: the first of eight spots
## around each node (then rows further out) that stays inside the panel and clear of every
## node, the Sun, the route card and earlier labels. `placed` starts with the boxes already
## taken (the SOL tag, the card) and gains each label's box. Fixed spot order and station
## order, no randomness: the same round always draws the same labels.
func map_label_offsets(discs: Dictionary, widths: Dictionary, font: Font, fs: int, placed: Array, ticker_panel: Panel, texts: Dictionary = {}, short_texts: Dictionary = {}, failed: Array = [], wrapped: Dictionary = {}, skip_labels: Dictionary = {}, docked: String = "") -> Dictionary:
	var ascent: float = font.get_ascent(fs)
	var height: float = ascent + font.get_descent(fs)
	var bounds: Rect2 = map_label_bounds(ticker_panel)
	var out: Dictionary = {}
	for st in discs:
		if skip_labels.has(st):
			continue
		var is_docked: bool = st == docked
		var chosen: Rect2 = Rect2()
		var tries: Array = [str(texts.get(st, ""))]
		if short_texts.has(st):
			tries.append(str(short_texts[st]))  # the bare name, when the long tag fits nowhere
		for attempt in tries.size():
			if attempt > 0:
				texts[st] = tries[attempt]
				widths[st] = font.get_string_size(tries[attempt], HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			var wd: float = float(widths[st])
			var spots: Array = map_label_spots(wd, height, 0, is_docked)
			if attempt == 0:
				out[st] = spots[0]
			for off in spots:
				var b := Rect2(Vector2(discs[st]) + off + Vector2(0.0, -ascent), Vector2(wd, height)).grow(1.0)
				if map_label_fits(b, st, discs, placed, bounds, docked):
					out[st] = off
					chosen = b
					break
			if chosen.size != Vector2.ZERO:
				break
		if chosen.size == Vector2.ZERO:
			# No single-line spot fits: try the label on two lines, broken at the space nearest the middle.
			for txt in tries:
				var parts: PackedStringArray = wrap_label_in_two(str(txt))
				if parts.size() != 2:
					continue
				var w2: float = maxf(font.get_string_size(parts[0], HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x, font.get_string_size(parts[1], HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
				var box_h: float = 2.0 * height + MAP_LABEL_LINE_GAP
				for off in map_label_spots(w2, height, 3, is_docked):
					var b2 := Rect2(Vector2(discs[st]) + off + Vector2(0.0, -ascent), Vector2(w2, box_h)).grow(1.0)
					if map_label_fits(b2, st, discs, placed, bounds, docked):
						out[st] = off
						chosen = b2
						texts[st] = parts[0] + "\n" + parts[1]
						widths[st] = w2
						wrapped[st] = {"centered": absf(float(off.x) + w2 * 0.5) < 0.01}
						break
				if chosen.size != Vector2.ZERO:
					break
		if chosen.size == Vector2.ZERO:
			failed.append(st)
			chosen = Rect2(Vector2(discs[st]) + Vector2(out[st]) + Vector2(0.0, -ascent), Vector2(float(widths[st]), height)).grow(1.0)
		placed.append(chosen)
	return out


## `text` broken at the space nearest its middle: ["LUNA FUEL", "DEPOT"]. Empty when it has no space.
static func wrap_label_in_two(text: String) -> PackedStringArray:
	var mid: float = text.length() * 0.5
	var best: int = -1
	for i in text.length():
		if text[i] == " " and (best < 0 or absf(i - mid) < absf(best - mid)):
			best = i
	if best < 0:
		return PackedStringArray()
	return PackedStringArray([text.substr(0, best), text.substr(best + 1)])


## The spots tried around a node for a label of width `wd`, in order: the eight around it,
## then rows further above and below, then stepped out sideways (leader offsets).
func map_label_spots(wd: float, height: float, reach: int = 0, is_docked: bool = false) -> Array:
	var near: float = (SolTacticalMap.STATION_NODE_RADIUS_PX + 15.0) if is_docked else (SolTacticalMap.STATION_NODE_RADIUS_PX + 4.0)
	var spots: Array = [Vector2(near, 5.0), Vector2(-near - wd, 5.0), Vector2(-wd * 0.5, -near - 6.0), Vector2(-wd * 0.5, near + 16.0),
		Vector2(near - 4.0, -near), Vector2(near - 4.0, near + 14.0), Vector2(-near + 4.0 - wd, -near), Vector2(-near + 4.0 - wd, near + 14.0)]
	for lift in range(1, 4 + reach):
		spots.append(Vector2(-wd * 0.5, -near - 6.0 - (height + 2.0) * float(lift)))
		spots.append(Vector2(-wd * 0.5, near + 16.0 + (height + 2.0) * float(lift)))
	for lift in range(1, 3 + reach):
		spots.append(Vector2(near + 10.0, 5.0 - (height + 2.0) * float(lift)))
		spots.append(Vector2(near + 10.0, 5.0 + (height + 2.0) * float(lift)))
		spots.append(Vector2(-near - 10.0 - wd, 5.0 - (height + 2.0) * float(lift)))
		spots.append(Vector2(-near - 10.0 - wd, 5.0 + (height + 2.0) * float(lift)))
	return spots


## The part of the map panel labels may use: inside a margin, above the ticker strip.
func map_label_bounds(ticker_panel: Panel) -> Rect2:
	var bottom: float = map_panel.size.y - 8.0 - HudLayout.TICKER_RECT.size.y
	if ticker_panel != null and ticker_panel.size.y > HudLayout.TICKER_RECT.size.y:
		# At larger text sizes the ticker strip grows upward over the map's foot.
		bottom = minf(bottom, ticker_panel.position.y - map_panel.position.y - 6.0)
	return Rect2(Vector2(8.0, 8.0), Vector2(map_panel.size.x - 16.0, bottom - 8.0))


func map_label_fits(box: Rect2, own: String, discs: Dictionary, placed: Array, bounds: Rect2, docked: String = "") -> bool:
	if not bounds.encloses(box):
		return false
	var r_node: float = SolTacticalMap.STATION_NODE_RADIUS_PX + 1.0
	for st in discs:
		var r: float = DOCKED_RING_CLEARANCE_PX if st == docked else (r_node if st != own else SolTacticalMap.STATION_NODE_RADIUS_PX)
		if SolTacticalMap.circle_hits_rect(Vector2(discs[st]), r, box):
			return false
	if SolTacticalMap.circle_hits_rect(map_center(), SOL_LABEL_CLEARANCE_PX, box):
		return false
	for other in placed:
		if box.intersects(other):
			return false
	return true


## Everything the map prints on one frame, placed and ready to draw (and to test): the
## station discs and names, the SOL tag, the player's YOU tag and the rival fleet tags,
## every box kept apart from every other. {discs, texts, offsets, sol_pos, ship_tag,
## rivals: [{hull, tag, spot (Vector2 or null)}], boxes: {key: Rect2}}. `round_num` is the
## round the bodies are drawn at.
func map_layout(round_num: int, controller: RunController, tactical_map: SolTacticalMap, market_modal: Panel, fleet_panel: Panel, ticker_panel: Panel, text_scale: float, site_tag: bool = true) -> Dictionary:
	var font: Font = HudTheme.role_font(HudTheme.ROLE_LABEL)
	var fs: int = _scaled_size(MAP_FONT_SIZE, text_scale)
	var ascent: float = font.get_ascent(fs)
	var height: float = ascent + font.get_descent(fs)
	var docked: String = controller.docked_at if controller != null else ""
	var rescue_site: String = ""
	if site_tag and controller != null and controller.rescue != null and controller.rescue.is_open():
		rescue_site = str(controller.rescue.current().get("site", ""))
	var discs: Dictionary = {}
	var texts: Dictionary = {}
	var widths: Dictionary = {}
	for st in tactical_map.get_stations():
		discs[st] = map_point(tactical_map.get_station_screen_pos(st, round_num))
		var t: String = Loc.station(st).to_upper()
		if st == docked:
			t = tr("MAP_DOCKED_TAG") % t
		if st == rescue_site:
			t = tr("MAP_RESCUE_TAG") % t  # the open phase's build site (#32), like the docked tag
		texts[st] = t
		widths[st] = font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var fleet_open: bool = fleet_panel != null and fleet_panel.visible
	var board_open: bool = market_modal != null and market_modal.visible
	var board_local: Rect2 = SolTacticalMap.overlay_exclusion_rect(Rect2(market_modal.position, market_modal.size), HudLayout.MAP_RECT.position) if board_open else Rect2()
	if fleet_open:
		var hidden_rivals: Array = []
		if controller != null and controller.world != null:
			for v in tactical_map.get_rival_transits(round_num):
				var rid: String = str(v["fleet"])
				hidden_rivals.append({"fleet": rid, "hull": map_point(Vector2(v["pos"])), "tag": "", "spot": null, "start": map_point(Vector2(v["start_pos"])), "end": map_point(Vector2(v["end_pos"]))})
		return {"discs": discs, "texts": {}, "wrapped": {}, "offsets": {}, "sol_pos": Vector2.ZERO, "sol_text": "", "ship_tag": Vector2.ZERO, "rivals": hidden_rivals, "boxes": {}, "card_spot": null}
	var occluded: Dictionary = {}
	if board_open:
		for st in discs:
			if board_local.has_point(Vector2(discs[st])):
				occluded[st] = true
	# The route card takes the first corner that leaves every label a place; the docked tag
	# is long (pseudo-locale, 130%), so it may fall back to the bare name, since the rust
	# node, its dashed ring and the rust ink already say docked.
	var short_texts: Dictionary = {}
	if docked != "" and texts.has(docked):
		short_texts[docked] = Loc.station(docked).to_upper()
	if rescue_site != "" and texts.has(rescue_site):
		short_texts[rescue_site] = Loc.station(rescue_site).to_upper()
	var spots: Array = route_card_spots(discs, ticker_panel)
	if spots.is_empty():
		spots = [null]
	var placed: Array = []
	var boxes: Dictionary = {}
	var offsets: Dictionary = {}
	var final_texts: Dictionary = texts
	var wrapped: Dictionary = {}
	var sol_pos: Vector2 = Vector2.ZERO
	var center: Vector2 = map_center()
	var sol_text: String = "" if (board_open and board_local.has_point(center)) else tr("MAP_SOL_TAG")
	var bounds: Rect2 = map_label_bounds(ticker_panel)
	var sol_r: float = SOL_LABEL_CLEARANCE_PX
	var all_placed: bool = false
	var sol_w: float = font.get_string_size(sol_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x if sol_text != "" else 0.0
	var card_spot: Variant = null
	for spot in spots:
		placed = []
		boxes = {}
		card_spot = null
		if board_open:
			placed.append(board_local)
		if spot != null:
			var card_rect: Rect2 = route_card_rect_at(spot)
			card_spot = spot
			placed.append(card_rect)
			boxes["card"] = card_rect
		if sol_text != "":
			# The SOL tag: ordered away from Earth (KENNEDY ELEVATOR) so they never collide.
			var earth_pos: Vector2 = Vector2(discs.get("earth", center + Vector2(0.0, sol_r)))
			var sol_spots: Array = SolTacticalMap.sol_label_spots(center, earth_pos, sol_r, sol_w)
			sol_pos = center + Vector2(sol_spots[0])
			for off in sol_spots:
				var b := Rect2(center + Vector2(off) + Vector2(0.0, -ascent), Vector2(sol_w, height)).grow(1.0)
				if map_label_fits(b, "", discs, placed, bounds, docked):
					sol_pos = center + Vector2(off)
					break
			var sol_box: Rect2 = Rect2(sol_pos + Vector2(0.0, -ascent), Vector2(sol_w, height)).grow(1.0)
			placed.append(sol_box)
			boxes["sol"] = sol_box
		var try_texts: Dictionary = texts.duplicate()
		var try_widths: Dictionary = widths.duplicate()
		var failed: Array = []
		wrapped = {}
		offsets = map_label_offsets(discs, try_widths, font, fs, placed, ticker_panel, try_texts, short_texts, failed, wrapped, occluded, docked)
		for st in discs:
			if occluded.has(st) or not offsets.has(st):
				try_texts.erase(st)
				continue
			var lines_h: float = 2.0 * height + MAP_LABEL_LINE_GAP if wrapped.has(st) else height
			boxes[st] = Rect2(Vector2(discs[st]) + Vector2(offsets[st]) + Vector2(0.0, -ascent), Vector2(try_widths[st], lines_h)).grow(1.0)
		final_texts = try_texts
		all_placed = failed.is_empty()
		if all_placed:
			break
	# The build-site tag (#32) is a nicety: when it leaves some label no place, draw without it.
	if not all_placed and rescue_site != "":
		return map_layout(round_num, controller, tactical_map, market_modal, fleet_panel, ticker_panel, text_scale, false)
	# Tags go where they clear every node and label: the player's YOU first, then the fleets.
	var ship_tag: Vector2 = Vector2.ZERO
	var voyage: Dictionary = tactical_map.get_player_transit(round_num)
	if not voyage.is_empty():
		var ship: Vector2 = map_point(Vector2(voyage["pos"]))
		if not (board_open and board_local.has_point(ship)):
			var tag: String = tr("MAP_SHIP_TAG")
			var spot = free_tag_pos(ship, font.get_string_size(tag, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x, font, fs, discs, placed, ticker_panel, docked)
			placed.append(Rect2(ship - Vector2(10.0, 10.0), Vector2(20.0, 20.0)))  # the hull itself
			ship_tag = Vector2(spot) if spot != null else ship + Vector2(-12.0, 28.0)
			if spot != null:
				boxes["you"] = placed[placed.size() - 2]
		else:
			placed.append(Rect2(ship - Vector2(10.0, 10.0), Vector2(20.0, 20.0)))
	var rivals: Array = []
	if controller != null and controller.world != null:
		var fleets: Array = tactical_map.get_rival_transits(round_num)
		for v in fleets:  # every hull first, so no tag lands on another fleet
			var h: Vector2 = map_point(Vector2(v["pos"]))
			placed.append(Rect2(h - Vector2(7.0, 7.0), Vector2(14.0, 14.0)))
		for v in fleets:
			var hull: Vector2 = map_point(Vector2(v["pos"]))
			var id: String = str(v["fleet"])
			var tag: String = Loc.maker_tag(id, str(controller.world.rival_def(id).get("name", "")).split(" ")[0].to_upper())
			var spot: Variant = null
			if not (board_open and board_local.has_point(hull)):
				spot = free_tag_pos(hull, font.get_string_size(tag, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x, font, fs, discs, placed, ticker_panel, docked)
			rivals.append({"fleet": id, "hull": hull, "tag": tag, "spot": spot, "start": map_point(Vector2(v["start_pos"])), "end": map_point(Vector2(v["end_pos"]))})
			if spot != null:
				boxes["fleet_" + id] = placed[placed.size() - 1]
	return {"discs": discs, "texts": final_texts, "wrapped": wrapped, "offsets": offsets, "sol_pos": sol_pos, "sol_text": sol_text, "ship_tag": ship_tag, "rivals": rivals, "boxes": boxes, "card_spot": card_spot}


func map_state_sig(round_num: int, controller: RunController, hud: OrbitalHUD, market_modal: Panel, fleet_panel: Panel, ticker_panel: Panel, text_scale: float) -> Array:
	var docked: String = controller.docked_at if controller != null else ""
	var in_transit: bool = controller != null and controller.is_in_transit()
	var rival_cnt: int = controller.world.rival_voyages().size() if (controller != null and controller.world != null) else 0
	var prog: float = controller.get_round_progress() if (controller != null and (in_transit or rival_cnt > 0)) else 0.0
	var rescue_site: String = ""
	if controller != null and controller.rescue != null and controller.rescue.is_open():
		rescue_site = str(controller.rescue.current().get("site", ""))
	var card_plate: Control = route_card.get("plate")
	return [
		round_num,
		prog,
		docked,
		hud.active_station if hud != null else "",
		hud.active_lane if hud != null else "",
		in_transit,
		rival_cnt,
		rescue_site,
		market_modal != null and market_modal.visible,
		market_modal.position if market_modal != null else Vector2.ZERO,
		market_modal.size if market_modal != null else Vector2.ZERO,
		fleet_panel != null and fleet_panel.visible,
		fleet_panel.position if fleet_panel != null else Vector2.ZERO,
		fleet_panel.size if fleet_panel != null else Vector2.ZERO,
		card_plate != null and card_plate.visible,
		card_plate.size if card_plate != null else Vector2.ZERO,
		map_label.position if map_label != null else Vector2.ZERO,
		map_label.size if map_label != null else Vector2.ZERO,
		ticker_panel.position.y if ticker_panel != null else 0.0,
		ticker_panel.size.y if ticker_panel != null else 0.0,
		Loc.current(),
		text_scale,
		Palette.current(),
		controller.ships.size() if controller != null else 0,
	]


## Computes map layout and positions the route card OUTSIDE draw_map(), then queues
## a map redraw only when map state or the 12 FPS ring march actually changed.
func refresh_map_layout(controller: RunController, hud: OrbitalHUD, tactical_map: SolTacticalMap, market_modal: Panel, fleet_panel: Panel, ticker_panel: Panel, text_scale: float, march: float, pulse: float) -> void:
	if tactical_map == null or map_panel == null:
		return
	var round_num: int = controller.get_current_round() if controller != null else 0
	var sig: Array = map_state_sig(round_num, controller, hud, market_modal, fleet_panel, ticker_panel, text_scale)
	var has_beacon: bool = controller != null and (controller.docked_at != "" or controller.is_in_transit())
	var motion_changed: bool = not is_equal_approx(march, _map_last_ring_march) or (has_beacon and not is_equal_approx(pulse, _map_last_pulse_phase))
	var layout_changed: bool = map_dirty or sig != _map_layout_sig
	if layout_changed:
		map_dirty = false
		_map_layout_sig = sig
		_map_layout_cache = map_layout(round_num, controller, tactical_map, market_modal, fleet_panel, ticker_panel, text_scale)
		var card_plate: Control = route_card.get("plate")
		var card_spot: Variant = _map_layout_cache.get("card_spot")
		if card_plate != null and card_plate.visible and card_spot != null:
			var target_pos := Vector2(card_spot)
			if card_plate.position != target_pos:
				card_plate.position = target_pos
	if layout_changed or motion_changed:
		_map_last_ring_march = march
		_map_last_pulse_phase = pulse
		map_panel.queue_redraw()


func draw_map(controller: RunController, loop: M0Loop, hud: OrbitalHUD, tactical_map: SolTacticalMap, market_modal: Panel, fleet_panel: Panel, ticker_panel: Panel, text_scale: float, motion_on: bool, march: float, pulse: float, beacon_r_dock: float, beacon_r_ship: float) -> void:
	if tactical_map == null or map_panel == null:
		return
	var round_num: int = controller.get_current_round() if controller != null else 0
	var center: Vector2 = map_center()
	var sig: Array = map_state_sig(round_num, controller, hud, market_modal, fleet_panel, ticker_panel, text_scale)
	var layout: Dictionary = _map_layout_cache if (not _map_layout_cache.is_empty() and sig == _map_layout_sig) else map_layout(round_num, controller, tactical_map, market_modal, fleet_panel, ticker_panel, text_scale)
	var discs: Dictionary = layout["discs"]
	var texts: Dictionary = layout["texts"]
	var offsets: Dictionary = layout["offsets"]
	# Flat ligne claire: the tilted orbital plane, then ink orbit rings (near half heavier).
	draw_orbit_plane(tactical_map)
	var stations: Array = tactical_map.get_stations()
	for st in stations:
		var ring_active: bool = st == hud.active_station
		var ring_color: Color = HudTheme.RUST if ring_active else HudTheme.INK
		if st == "luna":
			continue  # Luna orbits Earth: no ring of its own at all
		var pos_m: Vector2 = tactical_map.get_station_screen_pos(st, round_num)
		draw_orbit(pos_m.distance_to(SolTacticalMap.MAP_CENTER), ring_color, Vector2(discs[st]), ring_active)
	# Lane pass: route preview, rival lanes and player transit lane stay under planets/labels.
	var plan: Dictionary = route_card_plan(controller, loop, hud, market_modal)
	if not plan.is_empty() and discs.has(hud.active_station) and discs.has(controller.docked_at):
		var belt_lane: bool = int(plan["toll"]) > 0
		map_panel.draw_dashed_line(Vector2(discs[controller.docked_at]), Vector2(discs[hud.active_station]), HudTheme.TEAL_DARK if hud.active_lane != "" else (HudTheme.RUST if belt_lane else HudTheme.INK), 3.0, 10.0, true)
	for v in layout["rivals"]:
		map_panel.draw_dashed_line(Vector2(v["start"]), Vector2(v["end"]), HudTheme.SLATE, 2.0, 8.0, true)
	var player_voyage: Dictionary = tactical_map.get_player_transit(round_num)
	if not player_voyage.is_empty():
		var pa: Vector2 = map_point(Vector2(player_voyage["start_pos"]))
		var pb: Vector2 = map_point(Vector2(player_voyage["end_pos"]))
		var plane: Color = HudTheme.RUST if bool(player_voyage["is_belt"]) else HudTheme.INK
		map_panel.draw_dashed_line(pa, pb, plane, 3.0, 10.0, true)
	var font: Font = HudTheme.role_font(HudTheme.ROLE_LABEL)
	var fs: int = _scaled_size(MAP_FONT_SIZE, text_scale)
	var docked: String = controller.docked_at if controller != null else ""
	# MapNode: Sol is ochre; a station is teal, rust when the ship is docked there, and
	# wears the dashed ochre ring when docked or picked with LT/RT.
	if not MapIcons.draw_icon(map_panel, MapIcons.SOL_ID, center):
		HudTheme.draw_flat_disc(map_panel, center, SolTacticalMap.SOL_NODE_RADIUS_PX, HudTheme.OCHRE, HudTheme.OCHRE_DARK)
	for st in stations:
		var pos: Vector2 = discs[st]
		var is_docked: bool = st == docked
		if is_docked or (docked != "" and st == hud.active_station):
			_draw_dashed_ring(pos, SolTacticalMap.STATION_NODE_RADIUS_PX + 13.0, HudTheme.OCHRE, 4.0, march)
		if is_docked and motion_on:
			var beacon_a: float = (1.0 - pulse) * 0.75
			if beacon_a > 0.0:
				map_panel.draw_arc(pos, beacon_r_dock, 0.0, TAU, 32, Color(HudTheme.OCHRE.r, HudTheme.OCHRE.g, HudTheme.OCHRE.b, beacon_a), 2.0, true)
		if not MapIcons.draw_icon(map_panel, st, pos, MapIcons.depth_scale(map_depth(tactical_map, pos))):
			HudTheme.draw_flat_disc(map_panel, pos, SolTacticalMap.STATION_NODE_RADIUS_PX, HudTheme.RUST if is_docked else HudTheme.TEAL, HudTheme.RUST_DARK if is_docked else HudTheme.TEAL_DARK)
	var fleet_open: bool = fleet_panel != null and fleet_panel.visible
	var board_open: bool = market_modal != null and market_modal.visible
	var board_local: Rect2 = SolTacticalMap.overlay_exclusion_rect(Rect2(market_modal.position, market_modal.size), HudLayout.MAP_RECT.position) if board_open else Rect2()
	if not fleet_open and str(layout.get("sol_text", "")) != "" and not (board_open and board_local.has_point(center)):
		draw_map_text(font, Vector2(layout["sol_pos"]), str(layout["sol_text"]), fs, HudTheme.INK)
	if not fleet_open:
		for st in stations:
			if not offsets.has(st) or (board_open and board_local.has_point(Vector2(discs[st]))):
				continue
			var wrap_info: Dictionary = layout["wrapped"].get(st, {})
			if wrap_info.is_empty():
				draw_map_text(font, Vector2(discs[st]) + Vector2(offsets[st]), str(texts[st]), fs, HudTheme.RUST_DARK if st == docked else HudTheme.INK)
			else:
				var lines: PackedStringArray = str(texts[st]).split("\n")
				var origin: Vector2 = Vector2(discs[st]) + Vector2(offsets[st])
				var full_w: float = 0.0
				for ln in lines:
					full_w = maxf(full_w, font.get_string_size(ln, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
				var line_h: float = font.get_ascent(fs) + font.get_descent(fs) + MAP_LABEL_LINE_GAP
				for i in lines.size():
					var lw: float = font.get_string_size(lines[i], HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
					var dx: float = (full_w - lw) * 0.5 if bool(wrap_info["centered"]) else 0.0
					draw_map_text(font, origin + Vector2(dx, line_h * i), lines[i], fs, HudTheme.RUST_DARK if st == docked else HudTheme.INK)
	draw_rival_fleets(layout, text_scale, fleet_open, board_local)
	draw_player_ship(round_num, controller, tactical_map, font, discs, layout, text_scale, motion_on, pulse, beacon_r_ship, fleet_open, board_local)


func draw_map_text(font: Font, at: Vector2, text: String, fs: int, color: Color) -> void:
	map_panel.draw_string_outline(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 6, HudTheme.PAPER)
	map_panel.draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, color)


## A free spot for a small map tag of width `w` beside `hull`: the first of eight around
## it that stays on the panel and clear of every node, station label and earlier tag.
## Returns null when none is free (the hull is then drawn without its tag). Appends the
## box it takes to `placed`.
func free_tag_pos(hull: Vector2, w: float, font: Font, fs: int, discs: Dictionary, placed: Array, ticker_panel: Panel, docked: String = "") -> Variant:
	var ascent: float = font.get_ascent(fs)
	var height: float = ascent + font.get_descent(fs)
	var bounds: Rect2 = map_label_bounds(ticker_panel)
	var gap: float = 10.0
	# A hull leaving a body sits on its (now larger) disc, so the ring of spots repeats one disc out.
	var far: float = SolTacticalMap.STATION_NODE_RADIUS_PX + gap
	var spots: Array = [Vector2(-w * 0.5, -gap - 2.0), Vector2(-w * 0.5, gap + height), Vector2(gap, height * 0.35), Vector2(-gap - w, height * 0.35),
			Vector2(gap, -gap), Vector2(-gap - w, -gap), Vector2(gap, gap + height), Vector2(-gap - w, gap + height)]
	spots.append_array([Vector2(-w * 0.5, -far - 2.0), Vector2(-w * 0.5, far + height), Vector2(far, height * 0.35), Vector2(-far - w, height * 0.35),
			Vector2(far, -far), Vector2(-far - w, -far), Vector2(far, far + height), Vector2(-far - w, far + height)])
	for off in spots:
		var box := Rect2(hull + off + Vector2(0.0, -ascent), Vector2(w, height)).grow(4.0)  # 4 px air: tags never touch the SOL tag
		if map_label_fits(box, "", discs, placed, bounds, docked) and not SolTacticalMap.circle_hits_rect(hull, 8.0, box):
			placed.append(box)
			return hull + off
	return null


## Rival fleets in flight (Epic 3 task 10): a thin dashed slate lane, a small bone hull
## with an ink contour, and the fleet's short tag where the layout found room for it. The
## player's own ship is drawn after, so it stays on top where lanes cross.
func draw_rival_fleets(layout: Dictionary, text_scale: float, hide_labels: bool = false, board_local: Rect2 = Rect2()) -> void:
	var font: Font = HudTheme.role_font(HudTheme.ROLE_LABEL)
	var fs: int = _scaled_size(MAP_FONT_SIZE, text_scale)
	var rivals: Array = layout["rivals"]
	for v in rivals:
		var start_pt: Vector2 = Vector2(v["start"])
		var end_pt: Vector2 = Vector2(v["end"])
		var heading: float = (end_pt - start_pt).angle() + PI * 0.5
		var hull_pos: Vector2 = Vector2(v["hull"])
		var arch: String = FleetView.FREIGHTER if str(v.get("fleet", "")).begins_with("baron") else FleetView.SCOUT
		if not MapIcons.draw_vessel(map_panel, arch, hull_pos, heading, 18.0):
			HudTheme.draw_flat_disc(map_panel, hull_pos, 6.0, HudTheme.BONE, HudTheme.INK)
		if not hide_labels and v["spot"] != null and not (board_local.size != Vector2.ZERO and board_local.has_point(hull_pos)):
			var spot: Vector2 = v["spot"]
			var tag: String = str(v["tag"])
			map_panel.draw_string_outline(font, spot, tag, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 6, HudTheme.PAPER)
			map_panel.draw_string(font, spot, tag, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, HudTheme.SLATE)


## The player's ship on its lane, drawn over the stations (its dashed lane was drawn in
## the lane pass beneath nodes and labels): an illustrated vessel transit marker (or small
## ochre disc fallback), and a YOU tag.
func draw_player_ship(round_num: int, controller: RunController, tactical_map: SolTacticalMap, font: Font, _discs: Dictionary, layout: Dictionary, text_scale: float, motion_on: bool, pulse: float, beacon_r_ship: float, hide_labels: bool = false, board_local: Rect2 = Rect2()) -> void:
	var voyage: Dictionary = tactical_map.get_player_transit(round_num)
	if voyage.is_empty():
		return
	var a: Vector2 = map_point(Vector2(voyage["start_pos"]))
	var b: Vector2 = map_point(Vector2(voyage["end_pos"]))
	var ship: Vector2 = map_point(Vector2(voyage["pos"]))
	var heading: float = (b - a).angle() + PI * 0.5
	var arch: String = FleetView.HAULER
	if controller != null and controller.ships.size() > 0:
		arch = FleetView.archetype_of(controller.ships[0])
	if motion_on:
		var ship_a: float = (1.0 - pulse) * 0.8
		if ship_a > 0.0:
			map_panel.draw_arc(ship, beacon_r_ship, 0.0, TAU, 24, Color(HudTheme.OCHRE.r, HudTheme.OCHRE.g, HudTheme.OCHRE.b, ship_a), 2.0, true)
	if not MapIcons.draw_vessel(map_panel, arch, ship, heading, 24.0):
		HudTheme.draw_flat_disc(map_panel, ship, 9.0, HudTheme.OCHRE, HudTheme.OCHRE_DARK)
	if not hide_labels and not (board_local.size != Vector2.ZERO and board_local.has_point(ship)) and Vector2(layout["ship_tag"]) != Vector2.ZERO:
		draw_map_text(font, Vector2(layout["ship_tag"]), tr("MAP_SHIP_TAG"), _scaled_size(MAP_FONT_SIZE, text_scale), HudTheme.RUST_DARK)
