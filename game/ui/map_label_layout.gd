class_name MapLabelLayout
extends RefCounted
## Pure label collision and placement solver extracted from `TacticalMapView` (#280).
## Computes non-overlapping positions for station names, SOL, route card, player YOU tag,
## and rival fleet tags in deterministic order.

## Font size of the tactical map's station names at 100% text scale.
const MAP_FONT_SIZE: int = 14
const MAP_LABEL_LINE_GAP: float = 2.0
## Docked station dashed ring outer ink casing reaches ~44 px from center; keep labels outside +18.0 (45.0).
const DOCKED_RING_CLEARANCE_PX: float = SolTacticalMap.STATION_NODE_RADIUS_PX + 18.0
## Extra clearance beyond Sol's disc so the SOL tag clears its Dyson scaffolding (~70 px vertically).
const SOL_LABEL_CLEARANCE_PX: float = SolTacticalMap.SOL_NODE_RADIUS_PX + 28.0
## Extra margin around BoardPanel so nearby map labels never graze its border or shadow.
const BOARD_EXCLUSION_MARGIN_PX: float = 10.0
## Sol's rendered corona and Dyson scaffolding footprint around its center (~73 px right, ~70 px vertical).
const SOL_CORONA_RIGHT_PX: float = SolTacticalMap.SOL_NODE_RADIUS_PX + 32.0
const SOL_CORONA_PAD_PX: float = SolTacticalMap.SOL_NODE_RADIUS_PX + 28.0

var map_panel: Panel = null


## Maps a point of the map model's screen space (SolTacticalMap, circular orbits around
## MAP_CENTER) to map-panel px: the orbit system is foreshortened into the 3a ellipses.
static func map_point(model: Vector2) -> Vector2:
	var d: Vector2 = model - SolTacticalMap.MAP_CENTER
	return HudLayout.MAP_ORIGIN - HudLayout.MAP_RECT.position + Vector2(d.x * HudLayout.MAP_STRETCH.x, d.y * HudLayout.MAP_STRETCH.y)


static func map_center() -> Vector2:
	return map_point(SolTacticalMap.MAP_CENTER)


## Where the card may sit, best first: bottom right (clear of the toasts), bottom left,
## top right, then under the status text; only corners where it covers no node and stays on
## the map. [] when the card is down. A fixed order, so a round gives the same answer.
func route_card_spots(route_card_view: RouteCardView, discs: Dictionary, ticker_panel: Panel) -> Array:
	var c: HudKit.Plate = route_card_view.route_card.get("plate")
	if c == null or not c.visible:
		return []
	var map_label: Label = route_card_view.map_label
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
		var r: Rect2 = route_card_view.route_card_rect_at(spot)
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
static func map_label_spots(wd: float, height: float, reach: int = 0, is_docked: bool = false) -> Array:
	var near: float = (SolTacticalMap.STATION_NODE_RADIUS_PX + 20.0) if is_docked else (SolTacticalMap.STATION_NODE_RADIUS_PX + 4.0)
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
	if reach > 0:
		# Fallback two-line search: shift horizontally when a card or neighbor flanks one side,
		# and extend vertical rows far enough to clear Sol's full Dyson corona and SOL tag.
		var shift_xs: Array[float] = [-near * 0.5, near * 0.5 - wd, 0.0, -wd]
		for lift in range(0, 4 + reach):
			var dy_up: float = -near - 6.0 - (height + 2.0) * float(lift)
			var dy_dn: float = near + 16.0 + (height + 2.0) * float(lift)
			for sx in shift_xs:
				spots.append(Vector2(sx, dy_dn))
				spots.append(Vector2(sx, dy_up))
		for lift in range(4 + reach, 8 + reach):
			var dy_dn2: float = near + 16.0 + (height + 2.0) * float(lift)
			spots.append(Vector2(-wd * 0.5, dy_dn2))
			for sx in shift_xs:
				spots.append(Vector2(sx, dy_dn2))
			spots.append(Vector2(near + 10.0, dy_dn2))
			spots.append(Vector2(-near - 10.0 - wd, dy_dn2))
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


## Everything the map prints on one frame, placed and ready to draw (and to test): the
## station discs and names, the SOL tag, the player's YOU tag and the rival fleet tags,
## every box kept apart from every other. {discs, texts, offsets, sol_pos, ship_tag,
## rivals: [{hull, tag, spot (Vector2 or null)}], boxes: {key: Rect2}}. `round_num` is the
## round the bodies are drawn at.
func map_layout(route_card_view: RouteCardView, round_num: int, controller: RunController, tactical_map: SolTacticalMap, market_modal: Panel, fleet_panel: Panel, ticker_panel: Panel, text_scale: float, site_tag: bool = true) -> Dictionary:
	var font: Font = HudTheme.role_font(HudTheme.ROLE_LABEL)
	var fs: int = HudKit.scaled_size(MAP_FONT_SIZE, text_scale)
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
	var board_local: Rect2 = SolTacticalMap.overlay_exclusion_rect(Rect2(market_modal.position, market_modal.size), HudLayout.MAP_RECT.position).grow(BOARD_EXCLUSION_MARGIN_PX) if board_open else Rect2()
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
			if SolTacticalMap.circle_hits_rect(Vector2(discs[st]), SolTacticalMap.STATION_NODE_RADIUS_PX * 0.5, board_local):
				occluded[st] = true
	# The route card takes the first corner that leaves every label a place; the docked tag
	# is long (pseudo-locale, 130%), so it may fall back to the bare name, since the rust
	# node, its dashed ring and the rust ink already say docked.
	var short_texts: Dictionary = {}
	if docked != "" and texts.has(docked):
		short_texts[docked] = Loc.station(docked).to_upper()
	if rescue_site != "" and texts.has(rescue_site):
		short_texts[rescue_site] = Loc.station(rescue_site).to_upper()
	var spots: Array = route_card_spots(route_card_view, discs, ticker_panel)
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
	var sol_r: float = SOL_CORONA_PAD_PX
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
			var card_rect: Rect2 = route_card_view.route_card_rect_at(spot)
			card_spot = spot
			placed.append(card_rect)
			boxes["card"] = card_rect
		if sol_text != "":
			# The SOL tag: ordered away from Earth (KENNEDY ELEVATOR) so they never collide.
			var earth_pos: Vector2 = Vector2(discs.get("earth", center + Vector2(0.0, sol_r)))
			var sol_spots: Array = SolTacticalMap.sol_label_spots(center, earth_pos, sol_r, sol_w)
			var corona_box := Rect2(center - Vector2(SOL_CORONA_PAD_PX, SOL_LABEL_CLEARANCE_PX), Vector2(SOL_CORONA_PAD_PX + SOL_CORONA_RIGHT_PX, SOL_LABEL_CLEARANCE_PX + SOL_CORONA_PAD_PX))
			sol_pos = center + Vector2(sol_spots[0])
			for off in sol_spots:
				var b := Rect2(center + Vector2(off) + Vector2(0.0, -ascent), Vector2(sol_w, height)).grow(1.0)
				if map_label_fits(b, "", discs, placed, bounds, docked) and not corona_box.intersects(b) and (not board_open or not board_local.intersects(b)):
					sol_pos = center + Vector2(off)
					break
			var sol_box: Rect2 = Rect2(sol_pos + Vector2(0.0, -ascent), Vector2(sol_w, height)).grow(1.0)
			if board_open and board_local.intersects(sol_box):
				sol_text = ""
			else:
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
		return map_layout(route_card_view, round_num, controller, tactical_map, market_modal, fleet_panel, ticker_panel, text_scale, false)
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
