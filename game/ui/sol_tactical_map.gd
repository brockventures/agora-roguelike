class_name SolTacticalMap
extends RefCounted
## 1280x800 Astrodynamics Tactical Map projection for Agora Roguelike (#21).
##
## Projects the Sol System simulation (planets, stations, shipping lanes,
## alignment corridors, and fleet transit positions) into a 1280x800 native
## Steam Deck screen space.
##
## Binds to RunController (#10, PR 2) to observe simulation rounds and progress.

signal station_selected(station_id: String)
signal round_advanced(round_num: int)

const VIEWPORT_WIDTH: float = 1280.0
const VIEWPORT_HEIGHT: float = 800.0
## Tactical panel rectangle in screen space (matches OrbitalHUD.TACTICAL_MAP_RECT;
## kept literal so this model does not depend on the HUD script).
const PANEL_RECT: Rect2 = Rect2(0.0, 64.0, 880.0, 672.0)
## Centre of the panel: the Sun, and the origin of the projection.
const MAP_CENTER: Vector2 = Vector2(440.0, 400.0)

## Scale factor converting AU coordinates to screen pixels.
## Ceres at 2.767 AU projects to ~310px, so its orbit ring plus node (324px) fits the
## panel's 336px vertical half-height and cannot overdraw the header or ticker.
const AU_SCALE_PX: float = 112.0

## Visual radius in pixels for celestial body / station icons.
## Half the drawn disc (MapIcons.BODIES: Earth and Mars 38 px, Sol 84 px) plus a little air; the
## label placer and the docked ring keep clear of these.
const STATION_NODE_RADIUS_PX: float = 27.0
const SOL_NODE_RADIUS_PX: float = 44.0

## Label placement (get_label_offsets): spots tried in order after the preferred
## one, and the clear margin kept around every label box and node.
const LABEL_SPOTS: Array[String] = ["right", "left", "above", "below", "above_right", "below_right", "above_left", "below_left"]
## Extra label rows tried above and below (one text row apiece) once the first ring of spots is full.
const LABEL_EXTRA_ROWS: int = 5
const LABEL_PAD_PX: float = 1.0

## Luna's drawn orbit around Earth is a true circle in panel px (not stretched by MAP_STRETCH):
## Earth's disc 22 + Luna's 14 + 6 px of air = 42 px, so Luna clears Earth in every direction.
## Display only: the simulation's Luna offset (Transit, 0.05 AU) is untouched.
const LUNA_ORBIT_PX: float = 42.0
const LUNA_DISC_R: float = 14.0
const LUNA_AIR_PX: float = 4.0

## Luna keeps at least this panel-px distance from the Sun's centre: the Sun's drawn frame
## reaches about 72 px right of its centre, plus Luna's radius and air.
const LUNA_SOL_CLEARANCE_PX: float = 108.0

## Display radii of the three heliocentric bodies, model px (the panel then draws them as
## ellipses, x by 1.34 and y by 0.56). Replaces the AU-linear radii (112 / 171 / 310) for drawing
## only; Transit is untouched. Chosen from the constraints, not from AU:
##  - Ceres 310 is unchanged: the largest ring that fits above the ticker (ry 174 of the 208 px
##    under the Sun) and inside the panel, and no further under the Route Preview card.
##  - Earth 165: its minor semi-axis (0.56 * 165 = 92.4 px) is the nearest it ever passes the Sun,
##    and must clear the Sun's frame (about 70 px) plus Earth's disc (22): the binding lower bound.
##  - Mars 237.5: the even midpoint. Its vertical gap to Earth's ring (40.6 px) is what Luna and
##    Earth's disc (22 + 4 air) must fit in; Luna steers round it (see _luna_offset).
const DISPLAY_RADIUS_PX: Dictionary = {
	"earth": 165.0,
	"mars": 237.5,
	"ceres": 310.0,
}

## Display-only starting phase of each body on the map, radians (counter-clockwise on screen).
## The simulation puts Earth, Mars and Ceres all at angle 0 on round 0, which stacks them in a
## row. Adding a constant to the drawn angle spreads them without touching Transit: ETAs, fuel,
## alignment windows and every golden read Transit, never these. The phases were picked by a
## sweep: the only angle at which a pair ever lines up (conjunction) is fixed by the phases
## (Mars/Earth every 24 rounds at 2 * phase(Mars) - phase(Earth) = 180 degrees, the left side,
## where the rings are widest apart; Ceres/Mars every 48 rounds at 270 degrees, the bottom, where
## the squashed rings are 40 px apart: just enough for the two discs), and this choice is the one
## that also leaves the 130% route card a clear spot in every round (test_map_labels).
const DISPLAY_PHASE_RAD: Dictionary = {
	"earth": -1.0472,  # -60 degrees: lower right, on the near side
	"mars": 1.0472,    # 60 degrees: upper right, on the far side
	"ceres": 2.8798,   # 165 degrees: left
}

var controller: RunController = null
var current_round: int = 0
var round_progress: float = 0.0
var selected_station: String = ""
var smooth_orbit: bool = true

const POS_CACHE_MAX: int = 512
const LUNA_CACHE_MAX: int = 256

var _sub_tick_callable: Callable
var _round_callable: Callable
var _pos_cache: Dictionary = {}
var _luna_offset_cache: Dictionary = {}

func _init(p_controller: RunController = null, p_initial_round: int = 0) -> void:
	current_round = maxi(0, p_initial_round)
	if p_controller != null:
		bind_controller(p_controller)

func bind_controller(rc: RunController) -> void:
	unbind_controller()
	controller = rc
	if controller != null:
		_sub_tick_callable = Callable(self, "_on_controller_sub_ticked")
		_round_callable = Callable(self, "_on_controller_round_advanced")
		if controller.sim_clock != null:
			controller.sim_clock.sub_ticked.connect(_sub_tick_callable)
		controller.round_advanced.connect(_round_callable)
		current_round = controller.get_current_round()
		round_progress = controller.get_round_progress()

func unbind_controller() -> void:
	if controller != null:
		if controller.sim_clock != null and _sub_tick_callable.is_valid() and controller.sim_clock.sub_ticked.is_connected(_sub_tick_callable):
			controller.sim_clock.sub_ticked.disconnect(_sub_tick_callable)
		if _round_callable.is_valid() and controller.round_advanced.is_connected(_round_callable):
			controller.round_advanced.disconnect(_round_callable)
	controller = null

func _on_controller_sub_ticked(_total_ticks: int) -> void:
	if controller != null:
		round_progress = controller.get_round_progress()

func _on_controller_round_advanced(r: int) -> void:
	set_round(r)

func set_round(round_num: int) -> void:
	var old_round := current_round
	current_round = maxi(0, round_num)
	if current_round != old_round:
		round_advanced.emit(current_round)

## Returns screen pixel position for a given station.
## If round_num is negative, uses current simulation state (with smooth interpolation if enabled).
func get_station_screen_pos(station_id: String, round_num: int = -1) -> Vector2:
	var st := station_id.to_lower().strip_edges()
	var effective_r: float
	if round_num >= 0:
		effective_r = float(round_num)
	elif smooth_orbit and controller != null:
		effective_r = float(current_round) + round_progress
	else:
		effective_r = float(current_round)

	var cache_key := "%s:%.6f" % [st, effective_r]
	if _pos_cache.has(cache_key):
		return _pos_cache[cache_key]

	var result: Vector2
	if st == "luna":
		var earth_screen := get_station_screen_pos("earth", round_num)
		var lunar_angle: float = (fposmod(effective_r, 4.0) / 4.0) * TAU
		result = earth_screen + _luna_offset(earth_screen, lunar_angle)
	else:
		var au_pos := Transit.get_station_position(st, effective_r).rotated(float(DISPLAY_PHASE_RAD.get(st, 0.0)))
		if DISPLAY_RADIUS_PX.has(st):
			result = MAP_CENTER + Vector2(au_pos.x, -au_pos.y).normalized() * float(DISPLAY_RADIUS_PX[st])
		else:
			result = MAP_CENTER + Vector2(au_pos.x * AU_SCALE_PX, -au_pos.y * AU_SCALE_PX)

	if _pos_cache.size() >= POS_CACHE_MAX:
		_pos_cache.clear()
	_pos_cache[cache_key] = result
	return result

## Panel-space (foreshortened) vector for a model-space delta.
static func _panel_delta(d: Vector2) -> Vector2:
	return Vector2(d.x * HudLayout.MAP_STRETCH.x, d.y * HudLayout.MAP_STRETCH.y)


## Luna's model-space offset from Earth: a panel-px circle (LUNA_ORBIT_PX) at its nominal angle,
## or the nearest angle that keeps clear of the Sun's frame, Mars's ring and the other discs.
## Display only. The ring distance is the first-order ellipse distance |f| / |grad f|.
func _luna_offset(earth_pos: Vector2, angle: float) -> Vector2:
	var cache_key := "%.4f,%.4f:%.6f" % [earth_pos.x, earth_pos.y, angle]
	if _luna_offset_cache.has(cache_key):
		return _luna_offset_cache[cache_key]
	var sx: float = HudLayout.MAP_STRETCH.x
	var sy: float = HudLayout.MAP_STRETCH.y
	var mars_r: float = float(DISPLAY_RADIUS_PX["mars"])
	var a_m: float = mars_r * sx
	var b_m: float = mars_r * sy
	var best: Vector2 = Vector2.ZERO
	var best_slack: float = -1e9
	for i in 33:
		# 0, +step, -step, +2 step ...: the nearest clear angle to the nominal one wins.
		var k: int = (i + 1) / 2 * (1 if i % 2 == 1 else -1)
		var a: float = angle + float(k) * TAU / 32.0
		var panel_off := Vector2(cos(a), -sin(a)) * LUNA_ORBIT_PX
		var p: Vector2 = _panel_delta(earth_pos - MAP_CENTER) + panel_off
		var slack: float = p.length() - LUNA_SOL_CLEARANCE_PX
		var f: float = (p.x * p.x) / (a_m * a_m) + (p.y * p.y) / (b_m * b_m) - 1.0
		var grad: float = 2.0 * Vector2(p.x / (a_m * a_m), p.y / (b_m * b_m)).length()
		slack = minf(slack, absf(f) / maxf(grad, 1e-6) - (LUNA_DISC_R + LUNA_AIR_PX))
		if slack >= 0.0:
			best = Vector2(panel_off.x / sx, panel_off.y / sy)
			break
		if slack > best_slack:
			best_slack = slack
			best = Vector2(panel_off.x / sx, panel_off.y / sy)
	if _luna_offset_cache.size() >= LUNA_CACHE_MAX:
		_luna_offset_cache.clear()
	_luna_offset_cache[cache_key] = best
	return best


## Offset from a station node to its label origin. At round 0 Luna sits one orbit (72 px)
## right of Earth, so Earth's label goes below it, Luna's and Ceres' to their right, and
## Mars' two rows above its node, clear of Luna's ring.
static func get_label_offset(station_id: String) -> Vector2:
	match station_id.to_lower():
		"earth":
			return Vector2(-69.0, 47.0)
		"mars":
			return Vector2(-8.0, -46.0)
		_:
			return Vector2(STATION_NODE_RADIUS_PX + 4.0, 5.0)

## Where each station's label goes this round: {station_id: offset from its node}.
## get_label_offset() is the preferred spot (right at round 0), but Luna circles
## Earth every four rounds and the bodies move, so a fixed offset ends up under a
## disc (Luna's covered "KENNEDY ELEVATOR" at round 1). Stations are placed in
## Transit.STATIONS order; each takes the first spot in LABEL_SPOTS order whose
## box touches no station disc, no Sol disc, no earlier label, and stays inside
## the panel, so the result is deterministic. If every spot is taken it keeps the
## preferred one. `texts` maps station id to its drawn text (default: the
## upper-cased station name); `font_size` is the size it is drawn at.
func get_label_offsets(round_num: int = -1, font_size: int = 14, texts: Dictionary = {}) -> Dictionary:
	var font: Font = ThemeDB.fallback_font
	var ascent: float = font.get_ascent(font_size)
	var height: float = ascent + font.get_descent(font_size)
	var discs: Dictionary = {}
	for st in Transit.STATIONS:
		discs[st] = get_station_screen_pos(st, round_num)
	var placed: Array = []
	var out: Dictionary = {}
	for st in Transit.STATIONS:
		var text: String = str(texts.get(st, StationMarket.station_name(st).to_upper()))
		var size: Vector2 = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
		var spots: Array = [get_label_offset(st)]
		for row in LABEL_EXTRA_ROWS + 1:
			for spot in LABEL_SPOTS:
				if row > 0 and (spot == "right" or spot == "left"):
					continue
				spots.append(_spot_offset(spot, size.x, row, height + 2.0 * LABEL_PAD_PX))
		out[st] = spots[0]
		var box := Rect2()
		for off in spots:
			var b := Rect2(discs[st] + off + Vector2(0.0, -ascent), Vector2(size.x, height)).grow(LABEL_PAD_PX)
			if _label_fits(b, st, discs, placed):
				out[st] = off
				box = b
				break
		if box.size == Vector2.ZERO:
			box = Rect2(discs[st] + out[st] + Vector2(0.0, -ascent), Vector2(size.x, height)).grow(LABEL_PAD_PX)
		placed.append(box)
	return out


## Offset of a label origin (its baseline's left end) for a named spot around a node.
static func _spot_offset(spot: String, width: float, row: int = 0, row_step: float = 0.0) -> Vector2:
	var near: float = STATION_NODE_RADIUS_PX + 4.0
	var lift: float = float(row) * row_step
	match spot:
		"right":
			return Vector2(near, 5.0)
		"left":
			return Vector2(-near - width, 5.0)
		"above":
			return Vector2(-width * 0.5, -near - 6.0 - lift)
		"below":
			return Vector2(-width * 0.5, near + 16.0 + lift)
		"above_right":
			return Vector2(near - 4.0, -near - lift)
		"below_right":
			return Vector2(near - 4.0, near + 14.0 + lift)
		"above_left":
			return Vector2(-near + 4.0 - width, -near - lift)
		_:
			return Vector2(-near + 4.0 - width, near + 14.0 + lift)


## True when a label box touches no station disc but its own, no Sol disc, no
## already placed label, and lies inside the panel.
func _label_fits(box: Rect2, own: String, discs: Dictionary, placed: Array) -> bool:
	if not PANEL_RECT.encloses(box):
		return false
	for st in discs:
		var r: float = STATION_NODE_RADIUS_PX + LABEL_PAD_PX
		if st == own:
			r = STATION_NODE_RADIUS_PX
		if _circle_hits_rect(discs[st], r, box):
			return false
	if _circle_hits_rect(MAP_CENTER, SOL_NODE_RADIUS_PX + LABEL_PAD_PX, box):
		return false
	for other in placed:
		if box.intersects(other):
			return false
	return true


## Candidate offsets for the SOL tag around the Sun, ordered away from Earth's node
## so SOL never sits across KENNEDY ELEVATOR in the lower-right quadrant.
static func sol_label_spots(center: Vector2, earth_pos: Vector2, sol_r: float, sol_w: float) -> Array:
	var below := Vector2(-sol_w * 0.5, sol_r + 18.0)
	var above := Vector2(-sol_w * 0.5, -sol_r - 8.0)
	var right := Vector2(sol_r + 8.0, 5.0)
	var left := Vector2(-sol_r - 8.0 - sol_w, 5.0)
	var earth_below: bool = earth_pos.y > center.y + 8.0
	var earth_right: bool = earth_pos.x > center.x
	if earth_below:
		return [above, left, right, below] if earth_right else [above, right, left, below]
	return [below, left, right, above] if earth_right else [below, right, left, above]


## Screen-space overlay exclusion rect translated into map-panel coordinates.
static func overlay_exclusion_rect(panel_rect: Rect2, map_origin: Vector2 = Vector2(0.0, 64.0)) -> Rect2:
	return Rect2(panel_rect.position - map_origin, panel_rect.size)


static func _circle_hits_rect(center: Vector2, radius: float, rect: Rect2) -> bool:
	var nearest := Vector2(clampf(center.x, rect.position.x, rect.end.x), clampf(center.y, rect.position.y, rect.end.y))
	return nearest.distance_squared_to(center) < radius * radius

## Returns orbital radius in screen pixels for drawing concentric orbital track rings.
func get_orbit_radius_px(station_id: String) -> float:
	var st: String = "earth" if station_id.to_lower() == "luna" else station_id.to_lower()
	if DISPLAY_RADIUS_PX.has(st):
		return float(DISPLAY_RADIUS_PX[st])
	var au_radius := Transit.get_station_orbital_radius(station_id)
	return au_radius * AU_SCALE_PX

## Returns all stations present in the active simulation.
func get_stations() -> Array[String]:
	return Transit.STATIONS.duplicate()

## Returns route endpoints and alignment status in screen coordinates.
func get_route_screen_endpoints(route_key: String, round_num: int = -1) -> Dictionary:
	var r := current_round if round_num < 0 else maxi(0, round_num)
	var parts := route_key.to_lower().split(":")
	if parts.size() != 2:
		return {}
	var origin: String = parts[0]
	var destination: String = parts[1]
	if not (origin in Transit.STATIONS) or not (destination in Transit.STATIONS):
		return {}

	var start_pos := get_station_screen_pos(origin, round_num)
	var end_pos := get_station_screen_pos(destination, round_num)
	var distance_px: float = start_pos.distance_to(end_pos)

	var alignment_active: bool = is_route_aligned(origin, destination, r)
	var is_belt: bool = (route_key in Transit.BELT_ROUTES)

	return {
		"route_key": route_key,
		"origin": origin,
		"destination": destination,
		"start_pos": start_pos,
		"end_pos": end_pos,
		"distance_px": distance_px,
		"alignment_active": alignment_active,
		"is_belt_route": is_belt,
	}

## Checks if an origin-destination pair is currently within an active synodic alignment window.
func is_route_aligned(origin: String, destination: String, round_num: int = -1) -> bool:
	var r := current_round if round_num < 0 else maxi(0, round_num)
	var windows := Transit.get_alignment_windows(r)
	for w in windows:
		if bool(w.get("is_active", false)):
			var routes: Array = w.get("routes", [])
			for pair in routes:
				if pair.size() == 2 and pair[0] == origin and pair[1] == destination:
					return true
	return false

## Computes the screen position of a transit vessel along a shipping lane.
func get_transit_vessel_screen_pos(origin: String, destination: String, progress_ratio: float, round_num: int = -1) -> Vector2:
	var start_pos := get_station_screen_pos(origin, round_num)
	var end_pos := get_station_screen_pos(destination, round_num)
	var t := clampf(progress_ratio, 0.0, 1.0)
	return start_pos.lerp(end_pos, t)

## The player's own voyage for drawing: {} while docked, otherwise origin,
## destination, progress (0..1), the ship's screen position on its lane, and
## whether the lane crosses the belt (#111). round_num as in get_station_screen_pos.
func get_player_transit(round_num: int = -1) -> Dictionary:
	if controller == null or not controller.is_in_transit():
		return {}
	var info: Dictionary = controller.transit_info()
	var origin: String = str(info["origin"])
	var destination: String = str(info["destination"])
	var progress: float = float(info["progress"])
	return {
		"origin": origin,
		"destination": destination,
		"progress": progress,
		"eta_rounds": int(info["eta_rounds"]),
		"is_belt": bool(info["is_belt"]),
		"pos": get_transit_vessel_screen_pos(origin, destination, progress, round_num),
		"start_pos": get_station_screen_pos(origin, round_num),
		"end_pos": get_station_screen_pos(destination, round_num),
	}

## Rival fleets in flight for drawing (Epic 3 task 10): [{fleet, origin, destination,
## progress (0..1), pos, start_pos, end_pos}] sorted by fleet id; [] with no world. Their
## progress is time between the departure and arrival rounds, so it moves with the clock.
func get_rival_transits(round_num: int = -1) -> Array:
	var out: Array = []
	if controller == null or controller.world == null:
		return out
	var now: float = float(controller.get_current_round()) + controller.get_round_progress()
	for v in controller.world.rival_voyages():
		var span: float = maxf(1.0, float(int(v["arrival_round"]) - int(v["depart_round"])))
		var progress: float = clampf((now - float(int(v["depart_round"]))) / span, 0.0, 1.0)
		var origin: String = str(v["origin"])
		var destination: String = str(v["destination"])
		out.append({
			"fleet": str(v["fleet"]),
			"origin": origin,
			"destination": destination,
			"progress": progress,
			"pos": get_transit_vessel_screen_pos(origin, destination, progress, round_num),
			"start_pos": get_station_screen_pos(origin, round_num),
			"end_pos": get_station_screen_pos(destination, round_num),
		})
	return out

## Selects a station for camera focus or opening the trading overlay.
func select_station(station_id: String) -> bool:
	var s := station_id.to_lower().strip_edges()
	if not (s in Transit.STATIONS):
		return false
	selected_station = s
	station_selected.emit(selected_station)
	return true

func clear_selection() -> void:
	selected_station = ""

## Returns true if a screen-space coordinate intersects a station's clickable node radius.
## Luna is tested first to prevent Earth's hitbox from absorbing Luna clicks.
func hit_test_station(screen_pos: Vector2, tolerance_px: float = 16.0) -> String:
	# Prioritize Luna since it orbits close to Earth
	var luna_pos := get_station_screen_pos("luna")
	if luna_pos.distance_to(screen_pos) <= tolerance_px:
		return "luna"

	for st in Transit.STATIONS:
		if st == "luna":
			continue
		var pos := get_station_screen_pos(st)
		if pos.distance_to(screen_pos) <= tolerance_px:
			return st
	return ""

## Export state representation for serialization or debug inspection.
func to_dict() -> Dictionary:
	var station_nodes: Dictionary = {}
	for st in Transit.STATIONS:
		station_nodes[st] = {
			"screen_pos": [get_station_screen_pos(st).x, get_station_screen_pos(st).y],
			"orbit_radius_px": get_orbit_radius_px(st),
			"selected": (st == selected_station),
		}
	return {
		"current_round": current_round,
		"round_progress": round_progress,
		"selected_station": selected_station,
		"viewport": [VIEWPORT_WIDTH, VIEWPORT_HEIGHT],
		"map_center": [MAP_CENTER.x, MAP_CENTER.y],
		"au_scale_px": AU_SCALE_PX,
		"stations": station_nodes,
	}
