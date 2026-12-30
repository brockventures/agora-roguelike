class_name TacticalMapView
extends RefCounted
## Tactical map presentation view extracted from `res://scenes/main.gd` (#229, #261, #280).
## Owns the orbit plane polygon cache, trailing wake & dashed ring drawing, and
## vessel / rival fleet rendering. Delegates route preview & status readout to
## `RouteCardView` and label collision/placement to `MapLabelLayout`.
## Follows the `FleetPanelView` pattern: holds only UI node refs and `_kit`, never
## `MainScene`, `RunController`, `M0Loop`, `OrbitalHUD`, or `SolTacticalMap`.

## Font size of the tactical map's station names at 100% text scale.
const MAP_FONT_SIZE: int = MapLabelLayout.MAP_FONT_SIZE
const PAPER_TEXT_COLOR := RouteCardView.PAPER_TEXT_COLOR
const ROUTE_CARD_MAX_W: float = RouteCardView.ROUTE_CARD_MAX_W
const ROUTE_CARD_COMPACT_W: float = RouteCardView.ROUTE_CARD_COMPACT_W
const ROUTE_CARD_WIDE_MAX_H: float = RouteCardView.ROUTE_CARD_WIDE_MAX_H
const ROUTE_CARD_PAD: float = RouteCardView.ROUTE_CARD_PAD
const ROUTE_CARD_GAP: float = RouteCardView.ROUTE_CARD_GAP

## Orbit lines are a trailing wake: full ink at the body, fading to 0 alpha over the full turn
## behind it (opposite the direction of travel). Thin: 1.5 px, the active rust ring 2 px.
const MAP_WAKE_WIDTH: float = 1.5
const MAP_WAKE_ACTIVE_WIDTH: float = 2.0
const MAP_WAKE_SEGMENTS: int = 128

## The orbital plane as a faint disc behind the rings: three flat elliptical bands from the
## paper tone near the Sun to a slightly deeper one at the rim. Cached until geometry or palette changes.
const ORBIT_PLANE_BANDS: Array = [[1.0, 0.45], [0.62, 0.3], [0.3, 0.15]]
const ORBIT_PLANE_SEGMENTS: int = 64
const MAP_LABEL_LINE_GAP: float = MapLabelLayout.MAP_LABEL_LINE_GAP
## Docked station dashed ring is drawn at STATION_NODE_RADIUS_PX + 13.0; keep labels outside +14.0.
const DOCKED_RING_CLEARANCE_PX: float = MapLabelLayout.DOCKED_RING_CLEARANCE_PX
## Extra clearance beyond Sol's disc so the SOL tag clears its upper Dyson arc.
const SOL_LABEL_CLEARANCE_PX: float = MapLabelLayout.SOL_LABEL_CLEARANCE_PX
## Distinct visual hull archetypes for named rival trade fleets (#263).
const RIVAL_ARCHETYPES: Dictionary = {
	"kessler_freight": FleetView.FREIGHTER,
	"blackwater_lines": FleetView.INTERCEPTOR,
	"ember_haulage": FleetView.HAULER,
}

var _route_card_view: RouteCardView = RouteCardView.new()
var _label_layout: MapLabelLayout = MapLabelLayout.new()

var map_panel: Panel = null:
	set(v):
		map_panel = v
		if _route_card_view != null:
			_route_card_view.map_panel = v
		if _label_layout != null:
			_label_layout.map_panel = v
var map_label: Label:
	get:
		return _route_card_view.map_label
	set(v):
		_route_card_view.map_label = v
var route_card: Dictionary:
	get:
		return _route_card_view.route_card
	set(v):
		_route_card_view.route_card = v
var _status_hint_rects: Dictionary:
	get:
		return _route_card_view._status_hint_rects
	set(v):
		_route_card_view._status_hint_rects = v
var _kit: HudKit = null

var _orbit_plane_cache_key: Array = []
var _orbit_plane_polys: Array[PackedVector2Array] = []
var _orbit_plane_colors: Array[Color] = []
var _orbit_plane_build_count: int = 0

var _wake_cache: Dictionary = {}
var _wake_build_count: int = 0
var _dashed_ring_cache: Dictionary = {}
var _dashed_ring_build_count: int = 0

var _map_layout_cache: Dictionary = {}
var _map_layout_sig: Array = []
var _map_last_ring_march: float = -1.0
var _map_last_pulse_phase: float = -1.0
var map_dirty: bool = true


func clear_sig() -> void:
	_route_card_view.clear_sig()


func build(parent_map_panel: Panel, kit: HudKit) -> void:
	map_panel = parent_map_panel
	_kit = kit
	_route_card_view.build(parent_map_panel, kit)
	map_panel.clip_contents = true
	# Map icons are 256px art drawn at 40-68px; mipmaps keep the minified edges clean.
	map_panel.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS


func build_route_card() -> void:
	_route_card_view.build_route_card()


func route_card_plan(controller: RunController, loop: M0Loop, hud: OrbitalHUD, market_modal: Panel) -> Dictionary:
	return _route_card_view.route_card_plan(controller, loop, hud, market_modal)


func refresh_route_card(controller: RunController, loop: M0Loop, hud: OrbitalHUD, market_modal: Panel, text_scale: float) -> void:
	if _route_card_view.refresh_route_card(controller, loop, hud, market_modal, text_scale):
		map_dirty = true


func _layout_route_card_pass(max_w: float, pad: float, tight: bool, origin: String, dest: String, plan: Dictionary, toll: int, risk: Dictionary, escort_on: bool, eq: Dictionary, insure_on: bool, iq: Dictionary, edge: Dictionary) -> float:
	return _route_card_view._layout_route_card_pass(max_w, pad, tight, origin, dest, plan, toll, risk, escort_on, eq, insure_on, iq, edge)


func handle_route_card_mouse_event(event: InputEvent, loop: M0Loop, in_tree: bool) -> bool:
	return _route_card_view.handle_route_card_mouse_event(event, loop, in_tree)


static func risk_pct(bps: int) -> int:
	return RouteCardView.risk_pct(bps)


func _fit_compact_line(lbl: Label, text: String, max_w: float) -> float:
	return _route_card_view._fit_compact_line(lbl, text, max_w)


func route_card_spots(discs: Dictionary, ticker_panel: Panel) -> Array:
	return _label_layout.route_card_spots(_route_card_view, discs, ticker_panel)


func route_card_rect_at(spot: Vector2) -> Rect2:
	return _route_card_view.route_card_rect_at(spot)


func refresh_map_status(controller: RunController, loop: M0Loop, hud: OrbitalHUD) -> void:
	_route_card_view.refresh_map_status(controller, loop, hud)


func handle_map_status_mouse_event(event: InputEvent, loop: M0Loop, in_tree: bool) -> bool:
	return _route_card_view.handle_map_status_mouse_event(event, loop, in_tree)


func map_text(controller: RunController, loop: M0Loop, hud: OrbitalHUD) -> String:
	return _route_card_view.map_text(controller, loop, hud)


## Maps a point of the map model's screen space (SolTacticalMap, circular orbits around
## MAP_CENTER) to map-panel px: the orbit system is foreshortened into the 3a ellipses.
func map_point(model: Vector2) -> Vector2:
	return MapLabelLayout.map_point(model)


func map_center() -> Vector2:
	return MapLabelLayout.map_center()


## An orbit around the Sun (a circle of the model, an ellipse on screen) as a wake behind the
## body at panel point `body`: see draw_wake.
func draw_orbit(radius: float, color: Color, body: Vector2, active: bool = false, station_id: String = "") -> void:
	draw_wake(map_center(), Vector2(radius * HudLayout.MAP_STRETCH.x, radius * HudLayout.MAP_STRETCH.y), color, body, active, station_id)


## One draw_polyline_colors call: the ellipse starts at the body at full alpha and runs backward
## around the orbit, alpha falling linearly to 0 as it returns to the body (no seam, no near/far
## split). Bodies move counter-clockwise on screen (the display angle theta grows with the
## round; screen point = c + (rx cos theta, -ry sin theta)), so the wake behind a body at theta0
## runs theta0 - t * TAU for t from 0 to 1. Cached per station with pre-sized arrays.
func draw_wake(c: Vector2, radii: Vector2, color: Color, body: Vector2, active: bool, station_id: String = "") -> void:
	var key: Array = [body, active, color, c, radii]
	var cache_slot: String = station_id if station_id != "" else "_anon_%d_%d" % [roundi(radii.x), roundi(radii.y)]
	var cached: Dictionary = _wake_cache.get(cache_slot, {})
	var pts: PackedVector2Array
	var cols: PackedColorArray
	if not cached.is_empty() and cached.get("key") == key:
		pts = cached["pts"]
		cols = cached["cols"]
	else:
		if not _wake_cache.has(cache_slot) and _wake_cache.size() > 16:
			_wake_cache.clear()
		var d: Vector2 = body - c
		var theta0: float = atan2(-d.y / radii.y, d.x / radii.x)
		pts = PackedVector2Array()
		cols = PackedColorArray()
		pts.resize(MAP_WAKE_SEGMENTS + 1)
		cols.resize(MAP_WAKE_SEGMENTS + 1)
		for i in MAP_WAKE_SEGMENTS + 1:
			var t: float = float(i) / float(MAP_WAKE_SEGMENTS)
			var th: float = theta0 - t * TAU
			pts[i] = c + Vector2(cos(th) * radii.x, -sin(th) * radii.y)
			cols[i] = Color(color, 1.0 - t)
		_wake_cache[cache_slot] = {"key": key, "pts": pts, "cols": cols}
		_wake_build_count += 1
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


static func _build_dashed_ring_phase(radius: float, color: Color, march_px: float) -> Array:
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
				var prev_c := Vector2(cos(cs), sin(cs)) * radius
				for k in range(1, SUBDIVS + 1):
					var ang_c: float = lerpf(cs, ce, float(k) / float(SUBDIVS))
					var nxt_c := Vector2(cos(ang_c), sin(ang_c)) * radius
					casing_pts.append(prev_c)
					casing_pts.append(nxt_c)
					prev_c = nxt_c
			var prev := Vector2(cos(seg_start), sin(seg_start)) * radius
			for k in range(1, SUBDIVS + 1):
				var ang: float = lerpf(seg_start, seg_end, float(k) / float(SUBDIVS))
				var nxt := Vector2(cos(ang), sin(ang)) * radius
				dash_pts.append(prev)
				dash_pts.append(nxt)
				prev = nxt
		a += step
	return [casing_pts, dash_pts]


func _ensure_dashed_ring_cache(radius: float, color: Color) -> Array:
	var key: Array = [radius, color]
	if _dashed_ring_cache.has(key):
		return _dashed_ring_cache[key]
	if _dashed_ring_cache.size() > 16:
		_dashed_ring_cache.clear()
	var phases: Array = []
	var phase_step: float = HudMotion.RING_MARCH_PX / float(HudMotion.RING_MARCH_DRAWINGS)
	for p_idx in HudMotion.RING_MARCH_DRAWINGS:
		phases.append(_build_dashed_ring_phase(radius, color, float(p_idx) * phase_step))
	_dashed_ring_cache[key] = phases
	_dashed_ring_build_count += 1
	return phases


## A dashed ring (the MapNode "docked" ring: 8 on, 6 off).
## Strokes below WCAG 1.4.11 (3:1) against the paper ground receive a heavy INK
## casing so the ring remains clearly readable on PAPER and PAPER_DEEP.
## Origin-centered phase arrays are pre-baked once per (radius, color) and batched
## into at most two draw_multiline() calls via draw_set_transform().
func _draw_dashed_ring(center: Vector2, radius: float, color: Color, width: float, march_px: float = 0.0) -> void:
	if radius <= 0.0:
		return
	var phases: Array = _ensure_dashed_ring_cache(radius, color)
	var phase_step: float = HudMotion.RING_MARCH_PX / float(HudMotion.RING_MARCH_DRAWINGS)
	var phase_idx: int = posmod(int(roundf(march_px / phase_step)), HudMotion.RING_MARCH_DRAWINGS) if phase_step > 0.0 else 0
	var pair: Array = phases[phase_idx]
	var casing_pts: PackedVector2Array = pair[0]
	var dash_pts: PackedVector2Array = pair[1]
	map_panel.draw_set_transform(center, 0.0, Vector2.ONE)
	if not casing_pts.is_empty():
		map_panel.draw_multiline(casing_pts, HudTheme.INK, width + 4.0, true)
	if not dash_pts.is_empty():
		map_panel.draw_multiline(dash_pts, color, width, true)
	map_panel.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func map_label_offsets(discs: Dictionary, widths: Dictionary, font: Font, fs: int, placed: Array, ticker_panel: Panel, texts: Dictionary = {}, short_texts: Dictionary = {}, failed: Array = [], wrapped: Dictionary = {}, skip_labels: Dictionary = {}, docked: String = "") -> Dictionary:
	return _label_layout.map_label_offsets(discs, widths, font, fs, placed, ticker_panel, texts, short_texts, failed, wrapped, skip_labels, docked)


static func wrap_label_in_two(text: String) -> PackedStringArray:
	return MapLabelLayout.wrap_label_in_two(text)


func map_label_spots(wd: float, height: float, reach: int = 0, is_docked: bool = false) -> Array:
	return MapLabelLayout.map_label_spots(wd, height, reach, is_docked)


func map_label_bounds(ticker_panel: Panel) -> Rect2:
	return _label_layout.map_label_bounds(ticker_panel)


func map_label_fits(box: Rect2, own: String, discs: Dictionary, placed: Array, bounds: Rect2, docked: String = "") -> bool:
	return _label_layout.map_label_fits(box, own, discs, placed, bounds, docked)


func map_layout(round_num: int, controller: RunController, tactical_map: SolTacticalMap, market_modal: Panel, fleet_panel: Panel, ticker_panel: Panel, text_scale: float, site_tag: bool = true) -> Dictionary:
	return _label_layout.map_layout(_route_card_view, round_num, controller, tactical_map, market_modal, fleet_panel, ticker_panel, text_scale, site_tag)


func map_state_sig(round_num: int, controller: RunController, hud: OrbitalHUD, market_modal: Panel, fleet_panel: Panel, ticker_panel: Panel, text_scale: float) -> Array:
	var docked: String = controller.docked_at if controller != null else ""
	var in_transit: bool = controller != null and controller.is_in_transit()
	var rival_cnt: int = controller.world.rival_voyages().size() if (controller != null and controller.world != null) else 0
	var raw_prog: float = controller.get_round_progress() if (controller != null and (in_transit or rival_cnt > 0)) else 0.0
	var prog_step: int = HudMotion.step_index(raw_prog, HudMotion.FPS) if (in_transit or rival_cnt > 0) else 0
	var rescue_site: String = ""
	if controller != null and controller.rescue != null and controller.rescue.is_open():
		rescue_site = str(controller.rescue.current().get("site", ""))
	var card_plate: Control = route_card.get("plate")
	return [
		round_num,
		prog_step,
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
		FleetView.archetype_of(controller.ships[0]) if (controller != null and not controller.ships.is_empty()) else "",
	]


## Computes map layout and positions the route card OUTSIDE draw_map(), then queues
## a map redraw only when map state or the 12 FPS ring march actually changed.
func refresh_map_layout(controller: RunController, hud: OrbitalHUD, tactical_map: SolTacticalMap, market_modal: Panel, fleet_panel: Panel, ticker_panel: Panel, text_scale: float, march: float, pulse: float, suppress_motion_redraw: bool = false) -> void:
	if tactical_map == null or map_panel == null:
		return
	var round_num: int = controller.get_current_round() if controller != null else 0
	var sig: Array = map_state_sig(round_num, controller, hud, market_modal, fleet_panel, ticker_panel, text_scale)
	var has_beacon: bool = controller != null and (controller.docked_at != "" or controller.is_in_transit())
	var motion_changed: bool = (not suppress_motion_redraw) and (not is_equal_approx(march, _map_last_ring_march) or (has_beacon and not is_equal_approx(pulse, _map_last_pulse_phase)))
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
	var layout: Dictionary
	if not _map_layout_cache.is_empty() and not map_dirty:
		layout = _map_layout_cache
	else:
		var sig: Array = map_state_sig(round_num, controller, hud, market_modal, fleet_panel, ticker_panel, text_scale)
		if not _map_layout_cache.is_empty() and sig == _map_layout_sig:
			layout = _map_layout_cache
		else:
			layout = map_layout(round_num, controller, tactical_map, market_modal, fleet_panel, ticker_panel, text_scale)
			_map_layout_sig = sig
			_map_layout_cache = layout
			map_dirty = false
	var discs: Dictionary = layout["discs"]
	var texts: Dictionary = layout["texts"]
	var offsets: Dictionary = layout["offsets"]
	# Flat ligne claire: the tilted orbital plane, then ink orbit rings (near half heavier).
	draw_orbit_plane(tactical_map)
	var fleet_open: bool = fleet_panel != null and fleet_panel.visible
	if fleet_open:
		return
	var stations: Array = tactical_map.get_stations()
	for st in stations:
		var ring_active: bool = st == hud.active_station
		var ring_color: Color = HudTheme.RUST if ring_active else HudTheme.INK
		if st == "luna":
			continue  # Luna orbits Earth: no ring of its own at all
		var body_pos: Vector2 = Vector2(discs[st])
		var d_ell: Vector2 = body_pos - center
		var orbit_r: float = Vector2(d_ell.x / HudLayout.MAP_STRETCH.x, d_ell.y / HudLayout.MAP_STRETCH.y).length()
		draw_orbit(orbit_r, ring_color, body_pos, ring_active, str(st))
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
	var fs: int = HudKit.scaled_size(MAP_FONT_SIZE, text_scale)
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
				map_panel.draw_arc(pos, beacon_r_dock, 0.0, TAU, 32, Color(HudTheme.RUST_DARK.r, HudTheme.RUST_DARK.g, HudTheme.RUST_DARK.b, beacon_a), 2.0, true)
		if not MapIcons.draw_icon(map_panel, st, pos, MapIcons.depth_scale(map_depth(tactical_map, pos))):
			HudTheme.draw_flat_disc(map_panel, pos, SolTacticalMap.STATION_NODE_RADIUS_PX, HudTheme.RUST if is_docked else HudTheme.TEAL, HudTheme.RUST_DARK if is_docked else HudTheme.TEAL_DARK)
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


func free_tag_pos(hull: Vector2, w: float, font: Font, fs: int, discs: Dictionary, placed: Array, ticker_panel: Panel, docked: String = "") -> Variant:
	return _label_layout.free_tag_pos(hull, w, font, fs, discs, placed, ticker_panel, docked)


static func rival_archetype(fleet_id: String) -> String:
	if RIVAL_ARCHETYPES.has(fleet_id):
		return str(RIVAL_ARCHETYPES[fleet_id])
	return FleetView.FREIGHTER if fleet_id.begins_with("baron") else FleetView.SCOUT


## Rival fleets in flight (Epic 3 task 10): a thin dashed slate lane, a small bone hull
## with an ink contour, and the fleet's short tag where the layout found room for it. The
## player's own ship is drawn after, so it stays on top where lanes cross.
func draw_rival_fleets(layout: Dictionary, text_scale: float, hide_labels: bool = false, board_local: Rect2 = Rect2()) -> void:
	var font: Font = HudTheme.role_font(HudTheme.ROLE_LABEL)
	var fs: int = HudKit.scaled_size(MAP_FONT_SIZE, text_scale)
	var rivals: Array = layout["rivals"]
	for v in rivals:
		var start_pt: Vector2 = Vector2(v["start"])
		var end_pt: Vector2 = Vector2(v["end"])
		var heading: float = (end_pt - start_pt).angle() + PI * 0.5
		var hull_pos: Vector2 = Vector2(v["hull"])
		var arch: String = rival_archetype(str(v.get("fleet", "")))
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
			map_panel.draw_arc(ship, beacon_r_ship, 0.0, TAU, 24, Color(HudTheme.RUST_DARK.r, HudTheme.RUST_DARK.g, HudTheme.RUST_DARK.b, ship_a), 2.0, true)
	if not MapIcons.draw_vessel(map_panel, arch, ship, heading, 24.0):
		HudTheme.draw_flat_disc(map_panel, ship, 9.0, HudTheme.OCHRE, HudTheme.OCHRE_DARK)
	if not hide_labels and not (board_local.size != Vector2.ZERO and board_local.has_point(ship)) and Vector2(layout["ship_tag"]) != Vector2.ZERO:
		draw_map_text(font, Vector2(layout["ship_tag"]), tr("MAP_SHIP_TAG"), HudKit.scaled_size(MAP_FONT_SIZE, text_scale), HudTheme.RUST_DARK)
