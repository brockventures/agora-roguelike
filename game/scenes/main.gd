class_name MainScene
extends Control
## Root Scene Controller for Agora Roguelike (M0 Vertical Slice #83).
##
## Assembles the decoupled presentation models and CRT retro shader pipeline
## into a unified 1280x800 Steam Deck viewport using SubViewportContainer.
##
## HUD v3 "command deck" (design system frame 3a, part of #73 Epic 6: Visual Identity):
## the tactical map is the root; a stacked-chip header sits above it; below it the
## deck holds the order ladder (depth bars), the order ticket and the crisis card; the
## GalNet ticker runs along the map's foot; modals wear the title-band variant. The
## layout rects are in HudLayout, the component builders in HudKit.

## Native Steam Deck viewport geometry.
const VIEWPORT_WIDTH: float = 1280.0
const VIEWPORT_HEIGHT: float = 800.0
const VIEWPORT_SIZE: Vector2 = Vector2(VIEWPORT_WIDTH, VIEWPORT_HEIGHT)

# Core presentation models
var hud: OrbitalHUD = null
var tactical_map: SolTacticalMap = null
var tactile_audio: TactileAudio = null
var gamepad_focus: GamepadFocus = null
var controller: RunController = null
var loop: M0Loop = null

## CRT post-processing state (off by default since #105; shader & presets remain opt-in).
const CRT_FLICKER_INTENSITY: float = 0.015
const CRT_PRESET_GREEN_P31: String = "GREEN_P31"
const CRT_PRESET_AMBER_P1: String = "AMBER_P1"
const CRT_PRESET_CYAN_MIL_SPEC: String = "CYAN_MIL_SPEC"
const CRT_PRESET_MONOCHROME_WHITE: String = "MONOCHROME_WHITE"
const CRT_PRESET_TINTS: Dictionary = {
	CRT_PRESET_GREEN_P31: Color(0.72, 1.0, 0.8, 1.0),
	CRT_PRESET_AMBER_P1: Color(1.0, 0.82, 0.4, 1.0),
	CRT_PRESET_CYAN_MIL_SPEC: Color(0.65, 0.92, 1.0, 1.0),
	CRT_PRESET_MONOCHROME_WHITE: Color(0.95, 0.97, 1.0, 1.0),
}
var crt_enabled: bool = false
var crt_preset: String = CRT_PRESET_GREEN_P31

# Visual node references
var viewport_container: SubViewportContainer = null
var sub_viewport: SubViewport = null
var _crt_material: ShaderMaterial = null
var background: ColorRect = null
var hud_container: Control = null
var header_panel: Panel = null
var tactical_map_panel: Panel = null
## The order ladder (depth bars), left deck column. Node name stays "SidebarPanel".
var sidebar_panel: Panel = null
var ticket_panel: Panel = null
var card_panel: Panel = null
var ticker_panel: Panel = null

## Extracted Part A & B view/driver controllers (#229, #261).
var audio_driver: AudioDriver = AudioDriver.new()
var onboarding_ctrl: OnboardingController = OnboardingController.new()
var map_view: TacticalMapView = TacticalMapView.new()
var chrome_view: HudChromeView = HudChromeView.new()
var trading_deck_view: TradingDeckView = TradingDeckView.new()
var modal_ctrl: ModalController = ModalController.new()

## The component kit; every HUD text node is a Label it made and registered, built in
## _build_readouts (a scene instantiated outside the tree, as the unit tests do, never
## creates them).
var kit: HudKit = HudKit.new()
var wordmark_label: Label:
	get:
		return chrome_view.wordmark_label
	set(v):
		chrome_view.wordmark_label = v
var ticker_labels: Array[Label]:
	get:
		return chrome_view.ticker_labels
	set(v):
		chrome_view.ticker_labels = v
var ticker_chips: Array:
	get:
		return chrome_view.ticker_chips
	set(v):
		chrome_view.ticker_chips = v
## Per row, the plate that hides the not-yet-wiped part of a fresh line.
var ticker_wipes: Array:
	get:
		return chrome_view.ticker_wipes
	set(v):
		chrome_view.ticker_wipes = v
var map_label: Label:
	get:
		return map_view.map_label
	set(v):
		map_view.map_label = v
## Shared readable palette: every HUD label and every opaque modal body uses these.
const HUD_TEXT_COLOR := HudTheme.BONE
const MODAL_BG_COLOR := Color(0.1725, 0.2078, 0.2314, 1.0)
## Text on the light paper panels (map, ladder).
const PAPER_TEXT_COLOR := HudTheme.INK
## Gamepad focus, in the new style (#105): the focused zone gets a heavy coloured frame
## (rust on the paper panels, ochre on the slate ones) and the focused row a flat bar with
## an ink or ochre outline. The row marker glyph stays, so focus never depends on colour alone.
const FOCUS_BAR_PAPER_FILL := HudTheme.OCHRE
const FOCUS_BAR_PAPER_EDGE := HudTheme.INK
const FOCUS_BAR_DARK_FILL := HudTheme.RUST_DARK
const FOCUS_BAR_DARK_EDGE := HudTheme.OCHRE

## "PAUSED - resumed from sleep" banner, shown while a wake-pause is active.
var sleep_modal: Panel:
	get:
		return modal_ctrl.sleep_modal
	set(v):
		modal_ctrl.sleep_modal = v
var sleep_label: Label:
	get:
		return modal_ctrl.sleep_label
	set(v):
		modal_ctrl.sleep_label = v
## How many times audio has been re-armed after a wake (read by tests).
var audio_rearm_count: int:
	get:
		return audio_driver.audio_rearm_count
	set(v):
		audio_driver.audio_rearm_count = v

## The Market tab's quote board (a paper panel over the map).
var market_modal: Panel:
	get:
		return trading_deck_view.market_modal
	set(v):
		trading_deck_view.market_modal = v
var resolution_modal: Panel:
	get:
		return modal_ctrl.resolution_modal
	set(v):
		modal_ctrl.resolution_modal = v
## Body text of the Chapter 11 / crisis / contract modals.
var resolution_label: Label:
	get:
		return modal_ctrl.resolution_label
	set(v):
		modal_ctrl.resolution_label = v
var sfx_players: Array[AudioStreamPlayer]:
	get:
		return audio_driver.sfx_players
	set(v):
		audio_driver.sfx_players = v
var drone_player: AudioStreamPlayer:
	get:
		return audio_driver.drone_player
	set(v):
		audio_driver.drone_player = v
var market_highlight: ColorRect:
	get:
		return trading_deck_view.market_highlight
	set(v):
		trading_deck_view.market_highlight = v
## Focus bars (rows) and zone frames, built in _build_readouts.
var sidebar_focus_bar: ColorRect:
	get:
		return trading_deck_view.sidebar_focus_bar
	set(v):
		trading_deck_view.sidebar_focus_bar = v
var resolution_focus_bar: ColorRect:
	get:
		return modal_ctrl.resolution_focus_bar
	set(v):
		modal_ctrl.resolution_focus_bar = v
var focus_frames: Dictionary = {}
## Cached panel-local hit rects for desktop mouse interaction.
var _hit_rects: Dictionary = {}

## Fixed seed for tests and replays: start_new_run() with no argument uses it, so
## headless callers stay deterministic. A real new game does NOT: _ready() asks
## initial_run_seed() instead (D10).
const DEFAULT_RUN_SEED: int = 84
## Environment override for the first run's seed (reproducible manual play).
const RUN_SEED_ENV: String = "AGORA_RUN_SEED"
## Voices for routine UI feedback. PRIORITY_VOICES more are reserved for alarms and
## market bells, which may also steal the oldest routine voice if all are busy.
const SFX_POLYPHONY: int = AudioDriver.SFX_POLYPHONY
const PRIORITY_VOICES: int = AudioDriver.PRIORITY_VOICES

var is_initialized: bool = false

## Accessibility (#37): text scale, palette, bindings, language. Persisted next to
## the profile once enable_persistence() runs; headless runs never write them.
var settings: AccessibilitySettings = AccessibilitySettings.new()
var settings_menu: SettingsMenu = null
var settings_modal: Panel:
	get:
		return modal_ctrl.settings_modal
	set(v):
		modal_ctrl.settings_modal = v
var settings_view: SettingsView:
	get:
		return modal_ctrl.settings_view
	set(v):
		modal_ctrl.settings_view = v
## Label metadata key holding the font size at 100% text scale.
const BASE_SIZE_META: String = HudKit.BASE_SIZE_META
## Label metadata flag: this label sits in a view that scrolls when its content is taller
## (set while the text scale is above 100%; at 100% the text must simply fit).
const SCROLLS_META: String = "scrolls_vertically"
## Marquee timing for the views that scroll vertically (the deck notes, a modal body).
const SIDEBAR_DWELL_TOP: float = 4.0
const SIDEBAR_DWELL_BOTTOM: float = 2.5
const SIDEBAR_SCROLL_SPEED: float = 36.0
## Font size of the tactical map's station names at 100% text scale.
const MAP_FONT_SIZE: int = TacticalMapView.MAP_FONT_SIZE

## Persistence (#35). Null until enable_persistence(); headless runs (tests,
## smoke) never enable it, so they never touch the real user:// directory.
var save_store: SaveStore = null
## The marble bags backing bad-luck protection; saved and restored with the run.
var bags: Bags = null
var _loaded_profile: MetaProfile = null
## Steam achievement/stat hooks (#27); a no-op layer when Steam is absent.
var steam_hooks: SteamHooks = null
var _saved_profile_dict: Dictionary = {}

## First-hour tutorial (#36 First-Hour Onboarding Flow, docs/design/onboarding.md). Null until
## enable_onboarding(), which enable_persistence() calls, so headless runs never have one.
## `_onb_hold` is the id of the beat whose reading hold is up ("" for none): a Main-level
## freeze like the settings screen, so the SimClock is never written. `_onb_shown` holds the
## beats whose first show has happened (hold raised or deliberately skipped), runtime only.
var onboarding: Onboarding = null
var _onb_hold: String:
	get:
		return onboarding_ctrl.hold
	set(v):
		onboarding_ctrl.hold = v
var _onb_shown: Dictionary:
	get:
		return onboarding_ctrl.shown
	set(v):
		onboarding_ctrl.shown = v
const ROUND_PULSE_DURATION: float = OnboardingController.ROUND_PULSE_DURATION
const CRT_FLICKER_UPDATE_INTERVAL: float = 1.0 / 30.0
var round_pulse_timer: float:
	get:
		return onboarding_ctrl.round_pulse_timer
	set(v):
		onboarding_ctrl.round_pulse_timer = v
var round_pulse_count: int:
	get:
		return onboarding_ctrl.round_pulse_count
	set(v):
		onboarding_ctrl.round_pulse_count = v
var _pulse_ctrl: RunController = null
var _last_pulse_round: int:
	get:
		return onboarding_ctrl._last_pulse_round
	set(v):
		onboarding_ctrl._last_pulse_round = v
var _onb_ctrl: RunController = null
var _crt_flicker_time: float = 0.0
var _crt_flicker_accum: float = 0.0

## Set by TitleScreen just before the scene change: "new" starts a fresh run even when a
## save exists, "continue" (or "") keeps the resume-if-possible start. Reset once Main has
## read it, so a later scene load (or running main.tscn directly) gets the default.
static var launch_mode: String = ""


func _init() -> void:
	custom_minimum_size = VIEWPORT_SIZE
	settings_menu = SettingsMenu.new(settings)
	settings_menu.closed.connect(_on_settings_closed)
	settings.changed.connect(_on_settings_changed)
	initialize_systems()


func _on_settings_closed() -> void:
	if loop != null:
		loop._held.clear()
	if hud != null and hud.gamepad_focus != null:
		hud.gamepad_focus.end_qty_hold()



func _ready() -> void:
	Loc.apply_env()
	_resolve_child_nodes()
	_setup_crt_pipeline()
	if save_store == null and DisplayServer.get_name() != "headless":
		enable_persistence(SaveStore.new())
	if controller == null:
		var mode: String = launch_mode
		launch_mode = ""
		if mode == "new":
			start_new_run(initial_run_seed())
		# Otherwise resume the autosaved run when there is a usable one, else start fresh.
		elif not continue_saved_run():
			start_new_run(initial_run_seed())
	_build_readouts()
	_setup_audio()
	_refresh_readouts()


## Advances the SimClock at the selected speed; pause (or an overlay) stops it.
func _process(delta: float) -> void:
	if loop == null:
		return
	# The map ring and the ticker wipe run on UI frame time alone: a pause, a modal, the
	# settings screen and the sim speed never move them.
	advance_motion(delta)
	_update_crt_flicker(delta)
	onboarding_ctrl.advance_pulse(delta)
	# Toasts age on UI time alone (a modal, the settings screen or a pause does not hold them).
	# A toast waits (neither drawn nor aged) while a modal owns the screen, so it never
	# covers the dialog and is still there when the dialog closes.
	if not _modal_has_focus():
		toasts.advance(delta)
	_onb_update()
	# The settings screen freezes the sim, as an overlay would.
	if settings_menu != null and settings_menu.is_open:
		_refresh_readouts(true)
		return
	# A tutorial hold freezes it the same way (never through the SimClock).
	if _onb_hold != "":
		_refresh_readouts(true)
		return
	# A wake-sized raw delta must not drive the ticker or anything else either.
	if SimClock.is_wake_delta(delta):
		loop.advance(delta)
		_refresh_readouts(true)
		return
	loop.advance(delta)
	if not settings.reduced_motion:
		_scroll_t += delta
	if hud != null:
		hud.advance_ticker(delta)
	_refresh_readouts(true)


## _input rather than _unhandled_input: the SubViewportContainer forwards
## non-mouse events into its SubViewport, and Main sees them first this way.
func _input(event: InputEvent) -> void:
	if InputRemap.note_event(event):
		_on_input_mode_changed()
	if handle_input(event):
		get_viewport().set_input_as_handled()


func _on_input_mode_changed() -> void:
	_sig.clear()
	if chrome_view != null:
		chrome_view.clear_sig()
	if map_view != null:
		map_view.clear_sig()
	if trading_deck_view != null:
		trading_deck_view.clear_sig()
	if modal_ctrl != null:
		modal_ctrl.clear_sig()
	_mark_ui_dirty()
	if loop != null and controller != null and hud != null and wordmark_label != null:
		_refresh_readouts(true)


const DIRECT_STATION_KEYS: Dictionary = {
	KEY_1: "earth",
	KEY_2: "luna",
	KEY_3: "mars",
	KEY_4: "ceres",
}


func _is_key_bound_to_m0_action(event: InputEventKey) -> bool:
	for act in M0Loop.ALL_ACTIONS:
		if InputMap.has_action(act) and event.is_action(act):
			return true
	return false


func _ticket_qty_wheel_rect() -> Rect2:
	if _ticket.is_empty():
		return Rect2()
	var qty_l: Label = _ticket.get("qty_l") as Label
	var qty_v: Label = _ticket.get("qty_v") as Label
	var r := Rect2()
	if qty_l != null and qty_l.visible and qty_l.size != Vector2.ZERO:
		r = Rect2(qty_l.position, qty_l.size)
	if qty_v != null and qty_v.visible and qty_v.size != Vector2.ZERO:
		var rv := Rect2(qty_v.position, qty_v.size)
		r = rv if r.size == Vector2.ZERO else r.merge(rv)
	return r


## Routes an InputEvent to the game loop (m0_* InputMap actions). True if consumed.
func handle_input(event: InputEvent) -> bool:
	if settings_menu != null:
		if settings_menu.is_open:
			if event is InputEventMouseButton and event.is_pressed():
				var mb_set := event as InputEventMouseButton
				if mb_set.button_index == MOUSE_BUTTON_RIGHT:
					if settings_menu.listening_action != "":
						settings_menu.listening_action = ""
						settings_menu.message = ["SET_MSG_CANCELLED"]
						if tactile_audio != null:
							tactile_audio.play_sfx(TactileAudio.KEY_CLICK_DOWN)
					else:
						settings_menu.close()
					return true
				if settings_view != null and settings_view.handle_mouse_event(event):
					return true
			return settings_menu.handle_event(event)
		if InputMap.has_action(InputRemap.ACT_SETTINGS) and event.is_action_pressed(InputRemap.ACT_SETTINGS) and not event.is_echo():
			if loop != null:
				loop._held.clear()
			if hud != null and hud.gamepad_focus != null:
				hud.gamepad_focus.end_qty_hold()
			settings_menu.open()
			return true
		if loop != null and loop.tab == M0Loop.Tab.MAP and loop.overlay_state == M0Loop.OVERLAY_NONE and not _modal_has_focus() and _onb_hold == "":
			if event is InputEventKey and event.is_pressed() and not event.is_echo() and InputRemap.key_code_of(event as InputEventKey) == KEY_ESCAPE:
				loop._held.clear()
				if hud != null and hud.gamepad_focus != null:
					hud.gamepad_focus.end_qty_hold()
				settings_menu.open()
				return true
	if event is InputEventMouseButton and event.is_pressed() and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_RIGHT:
		if _onb_hold == "" and loop != null:
			var rclick_ok: bool = loop.dispatch_action(M0Loop.ACT_CANCEL)
			if rclick_ok:
				_mark_ui_dirty()
			return rclick_ok
	if resolution_modal != null and resolution_modal.visible and event is InputEventMouseButton and event.is_pressed():
		if handle_resolution_mouse_event(event):
			return true
	if sleep_modal != null and sleep_modal.visible and event is InputEventMouseButton and event.is_pressed():
		var mb_slp := event as InputEventMouseButton
		if mb_slp.button_index == MOUSE_BUTTON_LEFT and Rect2(Vector2.ZERO, sleep_modal.size).has_point(_panel_local_pos(sleep_modal, mb_slp.position)):
			if loop != null:
				var resumed: bool = loop.dispatch_action(M0Loop.ACT_PAUSE)
				if resumed:
					_mark_ui_dirty()
				return resumed
	if _onb_hold != "":
		_onb_update()  # a modal or Start since the last frame has already ended the hold
		if _onb_hold != "" and event.is_action_pressed(M0Loop.ACT_SUBMIT) and not event.is_echo():
			# The confirm press ends the hold and goes no further: M0Loop never sees it, so it
			# cannot submit an order or depart.
			_onb_hold = ""
			return true
		if _onb_hold != "" and event is InputEventMouseButton and event.is_pressed():
			var mb_onb := event as InputEventMouseButton
			if mb_onb.button_index == MOUSE_BUTTON_LEFT and card_panel != null and card_panel.visible:
				if Rect2(Vector2.ZERO, card_panel.size).has_point(_panel_local_pos(card_panel, mb_onb.position)):
					_onb_hold = ""
					return true
	if not _modal_has_focus() and _onb_hold == "" and loop != null and hud != null and hud.gamepad_focus != null and event is InputEventMouseButton and event.is_pressed():
		var mb_w := event as InputEventMouseButton
		if mb_w.button_index == MOUSE_BUTTON_WHEEL_UP or mb_w.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			var wheel_up: bool = mb_w.button_index == MOUSE_BUTTON_WHEEL_UP
			if loop.tab == M0Loop.Tab.MARKET and sidebar_panel != null and sidebar_panel.visible:
				if Rect2(Vector2.ZERO, sidebar_panel.size).has_point(_panel_local_pos(sidebar_panel, mb_w.position)):
					loop.dispatch_action(M0Loop.ACT_UP if wheel_up else M0Loop.ACT_DOWN)
					_mark_ui_dirty()
					return true
			if loop.tab != M0Loop.Tab.FLEET and (controller == null or not controller.is_in_transit()) and ticket_panel != null and ticket_panel.visible:
				var qty_rect: Rect2 = _ticket_qty_wheel_rect()
				if qty_rect.size != Vector2.ZERO and qty_rect.has_point(_panel_local_pos(ticket_panel, mb_w.position)):
					hud.gamepad_focus.adjust_quantity(1 if wheel_up else -1)
					if hud.tactile_audio != null:
						hud.tactile_audio.play_sfx(TactileAudio.KEY_CLICK_DOWN)
					_mark_ui_dirty()
					return true
	if not _modal_has_focus() and _onb_hold == "" and loop != null and (loop.tab == M0Loop.Tab.MAP or loop.tab == M0Loop.Tab.MARKET) and hud != null:
		if event is InputEventKey and event.is_pressed() and not event.is_echo():
			var dkey := event as InputEventKey
			var dcode: int = InputRemap.key_code_of(dkey)
			if DIRECT_STATION_KEYS.has(dcode) and not dkey.ctrl_pressed and not dkey.alt_pressed and not dkey.meta_pressed and not _is_key_bound_to_m0_action(dkey):
				hud.set_station(str(DIRECT_STATION_KEYS[dcode]))
				if hud.gamepad_focus != null:
					hud.gamepad_focus.clamp_quantity()
				if hud.tactile_audio != null:
					hud.tactile_audio.play_sfx(TactileAudio.KEY_CLICK_DOWN)
				_mark_ui_dirty()
				return true
	if fleet_panel != null and fleet_panel.visible and not _modal_has_focus() and _onb_hold == "" and event is InputEventMouseButton and event.is_pressed():
		if handle_fleet_mouse_event(event):
			return true
	if card_panel != null and card_panel.visible and not _modal_has_focus() and _onb_hold == "" and loop != null and loop.tab == M0Loop.Tab.MAP and event is InputEventMouseButton and event.is_pressed():
		if handle_card_mouse_event(event):
			return true
	if _onb_hold == "" and event is InputEventMouseButton and event.is_pressed() and (handle_route_card_mouse_event(event) or handle_map_status_mouse_event(event)):
		return true
	if event is InputEventMouseButton and event.is_pressed() and _handle_desktop_mouse_event(event):
		return true
	return loop != null and loop.handle_input(event)


func _panel_local_pos(panel: Control, event_pos: Vector2) -> Vector2:
	if panel == null:
		return event_pos
	if is_inside_tree():
		return panel.get_global_transform_with_canvas().affine_inverse() * event_pos
	return event_pos - panel.position


func _map_model_point(panel_pos: Vector2) -> Vector2:
	var origin_local: Vector2 = HudLayout.MAP_ORIGIN - HudLayout.MAP_RECT.position
	var d: Vector2 = panel_pos - origin_local
	return SolTacticalMap.MAP_CENTER + Vector2(d.x / HudLayout.MAP_STRETCH.x, d.y / HudLayout.MAP_STRETCH.y)


func _cache_desktop_hit_rects() -> void:
	_hit_rects.clear()
	if chrome_view != null and not chrome_view.hdr.is_empty():
		var tab_rects: Array = []
		var tabs: Array = chrome_view.hdr.get("tabs", []) as Array
		for t in tabs:
			var plate: HudKit.Plate = t.get("plate") as HudKit.Plate
			var lbl: Label = t.get("label") as Label
			if plate != null and plate.visible and plate.size != Vector2.ZERO:
				tab_rects.append(Rect2(plate.position, plate.size))
			elif lbl != null and lbl.visible:
				tab_rects.append(Rect2(lbl.position.x, lbl.position.y - 3.0, lbl.size.x, lbl.size.y + 10.0))
			else:
				tab_rects.append(Rect2())
		_hit_rects["header_tabs"] = tab_rects
		var view_ctrl: Control = chrome_view.hdr.get("view") as Control
		if view_ctrl != null and view_ctrl.visible:
			_hit_rects["header_view"] = Rect2(view_ctrl.position, view_ctrl.size)
	if market_modal != null and not _board.is_empty():
		var board_rows: Array = []
		var bx0: float = HudLayout.BORDER + HudLayout.PAD
		var bw: float = market_modal.size.x - 2.0 * bx0
		var rows: Array = _board.get("rows", []) as Array
		for i in mini(rows.size(), Transit.COMMODITIES.size()):
			var mk: Label = (rows[i] as Dictionary).get("marker") as Label
			if mk != null and mk.visible and mk.size.y > 0.0:
				board_rows.append({"commodity": str(Transit.COMMODITIES[i]), "rect": Rect2(bx0, mk.position.y, bw, mk.size.y)})
		_hit_rects["board_rows"] = board_rows
	if sidebar_panel != null and not _ladder.is_empty() and hud != null and hud.gamepad_focus != null:
		var f: GamepadFocus = hud.gamepad_focus
		var buying: bool = f.active_side == GamepadFocus.OrderSide.BUY
		var shape: Array = _ladder.get("shape", [0, 0]) as Array
		var asks_n: int = int(shape[0]) if shape.size() > 0 else 0
		var bids_n: int = int(shape[1]) if shape.size() > 1 else 0
		var k: int = int(_ladder.get("layout_rows", GamepadFocus.MAX_LADDER_DEPTH))
		var off_a: int = maxi(0, mini(f.ladder_index - k + 1, asks_n - k)) if buying else 0
		var off_b: int = 0 if buying else maxi(0, mini(f.ladder_index - k + 1, bids_n - k))
		var lx0: float = HudLayout.BORDER + 4.0
		var lw: float = sidebar_panel.size.x - 2.0 * HudLayout.BORDER - 8.0
		var ladder_rows: Array = []
		var lrows: Array = _ladder.get("rows", []) as Array
		for i in lrows.size():
			var mk: Label = (lrows[i] as Dictionary).get("marker") as Label
			if mk == null or not mk.visible or mk.size.y <= 0.0:
				continue
			var is_ask: bool = i < GamepadFocus.MAX_LADDER_DEPTH
			var slot: int = i if is_ask else i - GamepadFocus.MAX_LADDER_DEPTH
			var abs_idx: int = (off_a + (k - 1 - slot)) if is_ask else (off_b + slot)
			var side: int = int(GamepadFocus.OrderSide.BUY) if is_ask else int(GamepadFocus.OrderSide.SELL)
			ladder_rows.append({"side": side, "index": abs_idx, "rect": Rect2(lx0, mk.position.y, lw, mk.size.y)})
		_hit_rects["ladder_rows"] = ladder_rows
	if not _ticket.is_empty():
		var lt: Control = _ticket.get("lt") as Control
		var rt: Control = _ticket.get("rt") as Control
		var buy_p: HudKit.Plate = _ticket.get("buy") as HudKit.Plate
		var sell_p: HudKit.Plate = _ticket.get("sell") as HudKit.Plate
		var qty_v: Label = _ticket.get("qty_v") as Label
		if lt != null and lt.visible:
			_hit_rects["ticket_lt"] = Rect2(lt.position, lt.size)
		if rt != null and rt.visible:
			_hit_rects["ticket_rt"] = Rect2(rt.position, rt.size)
		if buy_p != null and buy_p.visible:
			_hit_rects["ticket_buy"] = Rect2(buy_p.position, buy_p.size)
		if sell_p != null and sell_p.visible:
			_hit_rects["ticket_sell"] = Rect2(sell_p.position, sell_p.size)
		if qty_v != null and qty_v.visible and qty_v.size.x > 0.0:
			var half_w: float = qty_v.size.x * 0.5
			_hit_rects["ticket_qty_dec"] = Rect2(qty_v.position, Vector2(half_w, qty_v.size.y))
			_hit_rects["ticket_qty_inc"] = Rect2(Vector2(qty_v.position.x + half_w, qty_v.position.y), Vector2(qty_v.size.x - half_w, qty_v.size.y))
		var pr_hits: Array = []
		var pr_data: Array = prompts()
		var pr_nodes: Array = _ticket.get("prompts", []) as Array
		for i in mini(pr_nodes.size(), pr_data.size()):
			var host: Control = pr_nodes[i] as Control
			if host != null and host.visible:
				var pad_btn: String = str(pr_data[i][0])
				var act: String = M0Loop.ACT_SPEED if (pad_btn == Loc.t("HUD_PAD_Y") or pad_btn == InputRemap.prompt_label(M0Loop.ACT_SPEED)) else _action_for_pad_glyph(pad_btn)
				if act != "":
					pr_hits.append({"rect": Rect2(host.position, host.size), "action": act})
		_hit_rects["ticket_prompts"] = pr_hits


func _handle_desktop_mouse_event(event: InputEvent) -> bool:
	if not (event is InputEventMouseButton) or _modal_has_focus() or _onb_hold != "":
		return false
	var mb := event as InputEventMouseButton
	if not mb.pressed or mb.button_index != MOUSE_BUTTON_LEFT:
		return false
	if loop == null or hud == null or chrome_view == null:
		return false
	_cache_desktop_hit_rects()
	# (a) Header tabs & VIEW menu
	if header_panel != null and header_panel.visible:
		var h_local: Vector2 = _panel_local_pos(header_panel, mb.position)
		if Rect2(Vector2.ZERO, header_panel.size).has_point(h_local):
			var tab_rects: Array = _hit_rects.get("header_tabs", []) as Array
			for i in tab_rects.size():
				var tr_rect: Rect2 = tab_rects[i] as Rect2
				if tr_rect.size != Vector2.ZERO and tr_rect.has_point(h_local):
					loop.set_tab(i as M0Loop.Tab)
					if hud.tactile_audio != null:
						hud.tactile_audio.play_sfx(TactileAudio.KEY_CLICK_DOWN)
					_mark_ui_dirty()
					return true
			var view_rect: Rect2 = _hit_rects.get("header_view", Rect2()) as Rect2
			if view_rect.size != Vector2.ZERO and view_rect.has_point(h_local) and settings_menu != null:
				loop._held.clear()
				if hud.gamepad_focus != null:
					hud.gamepad_focus.end_qty_hold()
				settings_menu.open()
				return true
	# (c) BoardPanel commodity rows
	if market_modal != null and market_modal.visible:
		var b_local: Vector2 = _panel_local_pos(market_modal, mb.position)
		if Rect2(Vector2.ZERO, market_modal.size).has_point(b_local):
			var board_rows: Array = _hit_rects.get("board_rows", []) as Array
			for entry in board_rows:
				if (entry["rect"] as Rect2).has_point(b_local):
					hud.set_commodity(str(entry["commodity"]))
					if hud.tactile_audio != null:
						hud.tactile_audio.play_sfx(TactileAudio.KEY_CLICK_DOWN)
					_mark_ui_dirty()
					return true
	# (b) Tactical Map station clicks
	if tactical_map_panel != null and tactical_map_panel.visible and tactical_map != null \
			and (market_modal == null or not market_modal.visible) \
			and (fleet_panel == null or not fleet_panel.visible):
		var m_local: Vector2 = _panel_local_pos(tactical_map_panel, mb.position)
		var on_ticker: bool = ticker_panel != null and ticker_panel.visible and Rect2(Vector2.ZERO, ticker_panel.size).has_point(_panel_local_pos(ticker_panel, mb.position))
		if not on_ticker and Rect2(Vector2.ZERO, tactical_map_panel.size).has_point(m_local):
			var hit_st: String = tactical_map.hit_test_station(_map_model_point(m_local), 30.0)
			if hit_st != "":
				hud.set_station(hit_st)
				if hud.tactile_audio != null:
					hud.tactile_audio.play_sfx(TactileAudio.KEY_CLICK_DOWN)
				_mark_ui_dirty()
				return true
	# (d) Order Ladder rows -> snap GamepadFocus side & ladder_index
	if sidebar_panel != null and sidebar_panel.visible and hud.gamepad_focus != null:
		var l_local: Vector2 = _panel_local_pos(sidebar_panel, mb.position)
		if Rect2(Vector2.ZERO, sidebar_panel.size).has_point(l_local):
			var ladder_rows: Array = _hit_rects.get("ladder_rows", []) as Array
			for entry in ladder_rows:
				if (entry["rect"] as Rect2).has_point(l_local):
					hud.gamepad_focus.set_order_side(int(entry["side"]) as GamepadFocus.OrderSide)
					hud.gamepad_focus.snap_depth_level(int(entry["index"]))
					if loop.tab == M0Loop.Tab.MARKET:
						hud.gamepad_focus.set_zone(GamepadFocus.Zone.ORDER_BOOK)
					if hud.tactile_audio != null:
						hud.tactile_audio.play_sfx(TactileAudio.KEY_CLICK_DOWN)
					_mark_ui_dirty()
					return true
	# (e) TicketPanel LT/RT, BUY/SELL, qty < >, footer prompt pills
	if ticket_panel != null and ticket_panel.visible and hud.gamepad_focus != null:
		var t_local: Vector2 = _panel_local_pos(ticket_panel, mb.position)
		if Rect2(Vector2.ZERO, ticket_panel.size).has_point(t_local):
			var lt_rect: Rect2 = _hit_rects.get("ticket_lt", Rect2()) as Rect2
			if lt_rect.size != Vector2.ZERO and lt_rect.has_point(t_local):
				hud.cycle_station(-1)
				hud.gamepad_focus.clamp_quantity()
				if hud.tactile_audio != null:
					hud.tactile_audio.play_sfx(TactileAudio.KEY_CLICK_DOWN)
				_mark_ui_dirty()
				return true
			var rt_rect: Rect2 = _hit_rects.get("ticket_rt", Rect2()) as Rect2
			if rt_rect.size != Vector2.ZERO and rt_rect.has_point(t_local):
				hud.cycle_station(1)
				hud.gamepad_focus.clamp_quantity()
				if hud.tactile_audio != null:
					hud.tactile_audio.play_sfx(TactileAudio.KEY_CLICK_DOWN)
				_mark_ui_dirty()
				return true
			var can_edit_order: bool = loop.tab != M0Loop.Tab.FLEET and (controller == null or not controller.is_in_transit())
			if can_edit_order:
				var buy_rect: Rect2 = _hit_rects.get("ticket_buy", Rect2()) as Rect2
				if buy_rect.size != Vector2.ZERO and buy_rect.has_point(t_local):
					hud.gamepad_focus.set_order_side(GamepadFocus.OrderSide.BUY)
					if hud.tactile_audio != null:
						hud.tactile_audio.play_sfx(TactileAudio.KEY_CLICK_DOWN)
					_mark_ui_dirty()
					return true
				var sell_rect: Rect2 = _hit_rects.get("ticket_sell", Rect2()) as Rect2
				if sell_rect.size != Vector2.ZERO and sell_rect.has_point(t_local):
					hud.gamepad_focus.set_order_side(GamepadFocus.OrderSide.SELL)
					if hud.tactile_audio != null:
						hud.tactile_audio.play_sfx(TactileAudio.KEY_CLICK_DOWN)
					_mark_ui_dirty()
					return true
				var q_dec: Rect2 = _hit_rects.get("ticket_qty_dec", Rect2()) as Rect2
				if q_dec.size != Vector2.ZERO and q_dec.has_point(t_local):
					hud.gamepad_focus.adjust_quantity(-1)
					if hud.tactile_audio != null:
						hud.tactile_audio.play_sfx(TactileAudio.KEY_CLICK_DOWN)
					_mark_ui_dirty()
					return true
				var q_inc: Rect2 = _hit_rects.get("ticket_qty_inc", Rect2()) as Rect2
				if q_inc.size != Vector2.ZERO and q_inc.has_point(t_local):
					hud.gamepad_focus.adjust_quantity(1)
					if hud.tactile_audio != null:
						hud.tactile_audio.play_sfx(TactileAudio.KEY_CLICK_DOWN)
					_mark_ui_dirty()
					return true
			var prompt_hits: Array = _hit_rects.get("ticket_prompts", []) as Array
			for entry in prompt_hits:
				if (entry["rect"] as Rect2).has_point(t_local):
					var act: String = str(entry["action"])
					if act != "":
						loop.dispatch_action(act)
						_mark_ui_dirty()
						return true
	return false


## Seed for a brand-new game's first run: AGORA_RUN_SEED when set to an integer,
## otherwise a real random source (RandomNumberGenerator.randomize()), so every
## new game gets a different Sol instead of always DEFAULT_RUN_SEED (D10).
static func initial_run_seed() -> int:
	var env: String = OS.get_environment(RUN_SEED_ENV)
	if env.is_valid_int():
		return int(env)
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	return rng.randi() & 0x7FFFFFFF


## Creates a fresh RunController and binds it to the HUD, loop and clock.
func start_new_run(p_seed: int = DEFAULT_RUN_SEED) -> RunController:
	var rc := RunController.new(_loaded_profile, p_seed)
	rc.world = Barons.for_new_run()  # Epic 3: the sector barons make the books
	rc.attach_policies()  # #160: run-only corporate policies (rounds 20/50/80 and the first takeover)
	rc.attach_sovereign()  # #33: Secret Final Boss (Sol Government nationalization decree)
	rc.attach_contracts(true)  # #216/#259: station delivery contracts with auto-posted offers
	bags = Bags.new("m0", null, p_seed)
	if loop != null:
		loop.set_market(StationMarket.new())
	initialize_systems(rc)
	return rc


# --- Persistence (#35) ---

## Turns on autosave (each round advance, profile changes, quit) and loads the
## persisted MetaProfile so the next new run starts with its perks.
func enable_persistence(store: SaveStore) -> void:
	save_store = store
	store.cloud = SteamService.shared()
	SteamService.shared().attach_store(store)
	_load_settings()
	_loaded_profile = store.load_profile()
	if _loaded_profile != null:
		_saved_profile_dict = _loaded_profile.to_dict()
	if not loop.round_completed.is_connected(_on_round_completed):
		loop.round_completed.connect(_on_round_completed)
		loop.action_handled.connect(_on_action_handled)
	enable_onboarding()


## Replaces the current run with the one in the run slot. False (and nothing
## changed) when persistence is off or the slot is missing, corrupt, or from an
## unsupported schema version.
func continue_saved_run() -> bool:
	if save_store == null or not save_store.has_run():
		return false
	var r: Dictionary = save_store.load_run()
	if not bool(r["ok"]):
		push_warning("run save ignored: %s" % str(r["error"]))
		return false
	var rc: RunController = r["controller"]
	# A save without the `policies` key is a run that had not reached its first grant, or one from
	# before policies existed: either way it gets a fresh state (the inverse of RunSave.capture).
	# An older save past round 20 therefore catches up on the milestones it missed at the next
	# round boundary (PolicyState.on_round).
	rc.attach_policies()
	rc.attach_sovereign()
	rc.attach_contracts(true)
	# profile.json is written whenever the profile changes (perk buys, filings),
	# the run slot's embedded copy only at round autosaves, so after a crash the
	# file is the newer one: it wins, and the run is re-pointed at it (D3).
	if _loaded_profile != null:
		rc.profile = _loaded_profile
	rc._refresh_modifiers()
	rc._apply_commission()
	if rc.doomsday != null:
		rc.doomsday.stage = rc.doomsday._compute_stage(rc.doomsday.ticks_remaining, rc.doomsday.total_ticks)
	bags = r["bags"]
	initialize_systems(rc, false)
	loop.set_market(r["market"])
	_onb_resume()
	return true


## Writes the profile and the run slot. Returns true when both writes succeeded.
func save_all() -> bool:
	if save_store == null or controller == null:
		return false
	if bags == null:
		bags = Bags.new("m0", null, controller.run_seed)
	var ok: bool = _save_profile()
	if save_store.save_run(controller, loop.market, bags) != OK:
		push_warning("run autosave failed")
		ok = false
	return ok


func _save_profile() -> bool:
	if save_store == null or controller == null:
		return false
	var err: Error = save_store.save_profile(controller.profile)
	if err != OK:
		push_warning("profile save failed: error %d" % err)
		return false
	_saved_profile_dict = controller.profile.to_dict()
	return true


func _on_round_completed(_round_num: int) -> void:
	save_all()


## Perks are bought while the run is over; persist the profile as soon as it changes.
## The run slot embeds a profile copy too, so refresh it in the same step (D3):
## a crash before the next round autosave must not leave a stale embedded profile.
func _on_action_handled(_action: String) -> void:
	# The language action cycles Loc directly: keep the saved setting in step.
	if settings.locale != Loc.current():
		settings.locale = Loc.current()
		_save_settings()
	if controller != null and controller.profile.to_dict() != _saved_profile_dict:
		save_all()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		save_all()
	elif what == NOTIFICATION_PREDELETE:
		if audio_driver != null:
			audio_driver.release_players()
	# Secondary wake triggers (mobile/minimise, focus loss): same path as the delta spike.
	elif what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_APPLICATION_FOCUS_OUT \
			or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		handle_suspend_notification("pause")
	elif what == NOTIFICATION_APPLICATION_RESUMED:
		handle_suspend_notification("resume")


## Routes a platform pause/resume/focus notification into the loop's wake handling.
func handle_suspend_notification(source: String) -> void:
	if loop != null:
		loop.handle_wake(source)


## p_dock_start: a new run starts docked at Mars; a loaded one stays wherever it was saved.
func initialize_systems(p_controller: RunController = null, p_dock_start: bool = true) -> void:
	controller = p_controller
	if hud == null:
		hud = OrbitalHUD.new(controller)
	elif controller != null:
		hud.bind_controller(controller)
	else:
		hud.unbind_controller()

	tactical_map = hud.tactical_map
	gamepad_focus = hud.gamepad_focus
	tactile_audio = hud.tactile_audio
	if settings_menu != null:
		settings_menu.audio = tactile_audio
	apply_alert_settings()
	if loop == null:
		loop = M0Loop.new(hud)
	else:
		loop.rebind_controller()
	# A new run starts docked at Mars (Arcadia Foundries); a loaded run keeps its dock or voyage.
	if p_dock_start:
		loop.dock_at(M0Loop.M0_STATION)
	else:
		loop.sync_hud_to_ship()
	_bind_steam_hooks()
	_bind_round_pulse_controller()
	_onb_bind_controller()
	if not loop.woke_from_sleep.is_connected(_on_woke_from_sleep):
		loop.woke_from_sleep.connect(_on_woke_from_sleep)
	if not loop.run_restarted.is_connected(_on_run_restarted):
		loop.run_restarted.connect(_on_run_restarted)
	_connect_dirty_signals()
	_mark_ui_dirty()
	_sync_station_ambient()
	is_initialized = true


## The collapse flow replaced the run: follow the loop's new controller.
func _on_run_restarted(rc: RunController) -> void:
	controller = rc
	if toasts != null:
		toasts.clear()
	_bind_steam_hooks()
	_bind_round_pulse_controller()
	_onb_bind_controller()
	bags = Bags.new("m0", null, rc.run_seed)
	tactical_map = hud.tactical_map
	_mark_ui_dirty()
	_sync_station_ambient()
	if save_store != null:
		save_all()


var _card_depth_sig: Array = []

func _mark_ui_dirty(_a: Variant = null, _b: Variant = null, _c: Variant = null) -> void:
	_card_dirty = true
	_card_depth_sig = []
	_focus_frames_dirty = true
	_map_dirty = true
	_ladder_dirty = true
	_ticket_dirty = true
	_board_dirty = true


func _connect_dirty_signals() -> void:
	if loop != null:
		for sig_name in ["action_handled", "round_completed", "tab_changed", "overlay_changed", "collapse_phase_changed"]:
			if loop.has_signal(sig_name) and not loop.is_connected(sig_name, _mark_ui_dirty):
				loop.connect(sig_name, _mark_ui_dirty)
	if hud != null:
		if not hud.headline_emitted.is_connected(_mark_ui_dirty):
			hud.headline_emitted.connect(_mark_ui_dirty)
		for sig_name in ["station_changed", "commodity_changed", "lane_changed"]:
			if hud.has_signal(sig_name) and not hud.is_connected(sig_name, _mark_ui_dirty):
				hud.connect(sig_name, _mark_ui_dirty)
		if hud.gamepad_focus != null:
			for sig_name in ["order_executed", "order_rejected", "depth_level_snapped", "order_side_changed", "quantity_changed", "zone_changed"]:
				if hud.gamepad_focus.has_signal(sig_name) and not hud.gamepad_focus.is_connected(sig_name, _mark_ui_dirty):
					hud.gamepad_focus.connect(sig_name, _mark_ui_dirty)
			if hud.gamepad_focus.has_signal("order_executed") and not hud.gamepad_focus.is_connected("order_executed", _on_trade_order_executed):
				hud.gamepad_focus.connect("order_executed", _on_trade_order_executed)


func _bind_steam_hooks() -> void:
	if steam_hooks == null:
		steam_hooks = SteamHooks.new()
	steam_hooks.bind(controller)


func _resolve_child_nodes() -> void:
	if viewport_container == null and has_node("ViewportContainer"):
		viewport_container = get_node("ViewportContainer") as SubViewportContainer
	if _crt_material == null and viewport_container != null and viewport_container.material is ShaderMaterial:
		_crt_material = viewport_container.material as ShaderMaterial
	if sub_viewport == null and has_node("ViewportContainer/SubViewport"):
		sub_viewport = get_node("ViewportContainer/SubViewport") as SubViewport
	if background == null:
		if has_node("ViewportContainer/SubViewport/Background"):
			background = get_node("ViewportContainer/SubViewport/Background") as ColorRect
		elif has_node("Background"):
			background = get_node("Background") as ColorRect
	if hud_container == null:
		if has_node("ViewportContainer/SubViewport/HUDContainer"):
			hud_container = get_node("ViewportContainer/SubViewport/HUDContainer") as Control
		elif has_node("HUDContainer"):
			hud_container = get_node("HUDContainer") as Control
	if hud_container != null:
		if header_panel == null and hud_container.has_node("HeaderPanel"):
			header_panel = hud_container.get_node("HeaderPanel") as Panel
		if tactical_map_panel == null and hud_container.has_node("TacticalMapPanel"):
			tactical_map_panel = hud_container.get_node("TacticalMapPanel") as Panel
		if sidebar_panel == null and hud_container.has_node("SidebarPanel"):
			sidebar_panel = hud_container.get_node("SidebarPanel") as Panel
		if ticket_panel == null and hud_container.has_node("TicketPanel"):
			ticket_panel = hud_container.get_node("TicketPanel") as Panel
		if card_panel == null and hud_container.has_node("CardPanel"):
			card_panel = hud_container.get_node("CardPanel") as Panel
		if ticker_panel == null and hud_container.has_node("TickerPanel"):
			ticker_panel = hud_container.get_node("TickerPanel") as Panel
		for clip_p in [sidebar_panel, ticket_panel, card_panel, ticker_panel]:
			if clip_p != null:
				clip_p.clip_contents = true
	if chrome_view != null:
		if header_panel != null:
			chrome_view.header_panel = header_panel
		if ticker_panel != null:
			chrome_view.ticker_panel = ticker_panel
	if map_view != null and tactical_map_panel != null:
		map_view.map_panel = tactical_map_panel


func get_viewport_container() -> SubViewportContainer:
	if viewport_container == null and has_node("ViewportContainer"):
		viewport_container = get_node("ViewportContainer") as SubViewportContainer
	if _crt_material == null and viewport_container != null and viewport_container.material is ShaderMaterial:
		_crt_material = viewport_container.material as ShaderMaterial
	return viewport_container


func _reparent_hud_target(target: Node) -> void:
	if target == null:
		return
	for node in [background, hud_container]:
		if node != null and node.get_parent() != target:
			node.owner = null
			if node.get_parent() != null:
				node.get_parent().remove_child(node)
			target.add_child(node)
			if node is Control:
				(node as Control).set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func _apply_crt_bypass(p_enabled: bool) -> void:
	_resolve_child_nodes()
	var container := get_viewport_container()
	if container == null or sub_viewport == null:
		return
	if p_enabled:
		_reparent_hud_target(sub_viewport)
		if _crt_material != null:
			container.material = _crt_material
		container.visible = true
		sub_viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	else:
		_reparent_hud_target(self)
		container.material = null
		container.visible = false
		sub_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED


func _reset_crt_flicker() -> void:
	_crt_flicker_time = 0.0
	_crt_flicker_accum = 0.0
	if _crt_material != null:
		_crt_material.set_shader_parameter("flicker_time", 0.0)


func _update_crt_flicker(delta: float) -> void:
	if _crt_material == null or not crt_enabled or settings == null or not settings.crt_filter or settings.reduced_motion:
		return
	if delta <= 0.0 or SimClock.is_wake_delta(delta):
		return
	_crt_flicker_accum += delta
	if _crt_flicker_accum >= CRT_FLICKER_UPDATE_INTERVAL:
		_crt_flicker_time += _crt_flicker_accum
		_crt_flicker_accum = 0.0
		_crt_material.set_shader_parameter("flicker_time", _crt_flicker_time)


func _setup_crt_pipeline() -> void:
	_resolve_child_nodes()
	get_viewport_container()
	var rm: bool = settings != null and settings.reduced_motion
	if _crt_material != null:
		_crt_material.set_shader_parameter("enabled", crt_enabled)
		_crt_material.set_shader_parameter("flicker_intensity", 0.0 if rm else CRT_FLICKER_INTENSITY)
		if CRT_PRESET_TINTS.has(crt_preset):
			_crt_material.set_shader_parameter("phosphor_tint", CRT_PRESET_TINTS[crt_preset])
	if rm or not crt_enabled:
		_reset_crt_flicker()
	_apply_crt_bypass(crt_enabled)


func set_crt_enabled(p_enabled: bool) -> void:
	_resolve_child_nodes()
	get_viewport_container()
	var rm: bool = settings != null and settings.reduced_motion
	crt_enabled = p_enabled
	if _crt_material != null:
		_crt_material.set_shader_parameter("enabled", crt_enabled)
		_crt_material.set_shader_parameter("flicker_intensity", 0.0 if rm else CRT_FLICKER_INTENSITY)
	if not crt_enabled or rm:
		_reset_crt_flicker()
	_apply_crt_bypass(crt_enabled)


func set_crt_preset(preset_name: String) -> bool:
	var up: String = preset_name.to_upper().strip_edges()
	if not CRT_PRESET_TINTS.has(up):
		return false
	crt_preset = up
	_setup_crt_pipeline()
	return true


func get_layout_bounds() -> Dictionary:
	return {
		"viewport_width": VIEWPORT_WIDTH,
		"viewport_height": VIEWPORT_HEIGHT,
		"header_rect": HudLayout.HEADER_RECT,
		"tactical_map_rect": HudLayout.MAP_RECT,
		"sidebar_rect": HudLayout.LADDER_RECT,
		"ticket_rect": HudLayout.TICKET_RECT,
		"card_rect": HudLayout.CARD_RECT,
		"ticker_rect": HudLayout.TICKER_RECT,
		"modal_overlay_rect": HudLayout.BOARD_RECT,
	}


func to_dict() -> Dictionary:
	return {
		"viewport": {
			"width": VIEWPORT_WIDTH,
			"height": VIEWPORT_HEIGHT,
		},
		"initialized": is_initialized,
		"hud": hud.to_dict() if hud != null else {},
		"crt_enabled": crt_enabled,
		"crt_preset": crt_preset,
		"has_controller": controller != null,
		"loop": loop.to_dict() if loop != null else {},
	}


# --- Audio (delegated to AudioDriver; headless-safe) ---

func _setup_audio() -> void:
	if not audio_driver.setup(self, tactile_audio):
		return
	tactile_audio.sound_played.connect(_on_sound_played)
	tactile_audio.bus_volume_changed.connect(_on_bus_volume_changed)
	tactile_audio.bus_mute_changed.connect(_on_bus_mute_changed)
	sync_audio_buses()
	tactile_audio.tension_level_changed.connect(_on_tension_changed)
	tactile_audio.station_ambient_changed.connect(_on_station_ambient_changed)
	_sync_station_ambient(true)
	if is_inside_tree() and drone_player != null and not drone_player.playing:
		drone_player.play()


func _on_woke_from_sleep(_source: String) -> void:
	rearm_audio()


## Wake recovery: stop every player (flushing stale buffers and any stuck tone) and
## restart the drone so the audio server gets fresh streams.
func rearm_audio() -> void:
	audio_driver.rearm_audio(tactile_audio, controller, is_inside_tree())


func _bus_or_master(bus_name: String) -> String:
	return AudioDriver.bus_or_master(bus_name)


func sync_audio_buses() -> void:
	audio_driver.sync_audio_buses(tactile_audio)


func _on_bus_volume_changed(bus_name: String, volume: float) -> void:
	audio_driver.on_bus_volume_changed(bus_name, volume)


func _on_bus_mute_changed(bus_name: String, muted: bool) -> void:
	audio_driver.on_bus_mute_changed(bus_name, muted)


func pick_sfx_voice(priority: bool) -> int:
	return audio_driver.pick_sfx_voice(priority)


func choose_sfx_voice(priority: bool, busy: Array[bool]) -> int:
	return audio_driver.choose_sfx_voice(priority, busy)


func should_route_to_sfx(sound_id: String) -> bool:
	return AudioDriver.should_route_to_sfx(sound_id)


func _on_sound_played(sound_id: String, bus: String, volume_db: float, pitch: float) -> void:
	if not should_route_to_sfx(sound_id) or not is_inside_tree():
		return
	var priority: bool = tactile_audio.is_priority_sound(sound_id)
	var stream: AudioStreamWAV = tactile_audio.get_or_generate_waveform(sound_id)
	var bus_target: String = _bus_or_master(bus)
	# The AudioServer bus applies the model's bus/master volume; only the offset
	# (and pitch jitter) belongs on the player. Without the bus, keep the full dB.
	var play_db: float = volume_db - (tactile_audio.get_bus_base_db(bus) if AudioServer.get_bus_index(bus) >= 0 else 0.0)
	var stagger_ms: int = tactile_audio.last_stagger_msec
	if stagger_ms > 0 and get_tree() != null:
		var epoch: int = audio_rearm_count
		get_tree().create_timer(float(stagger_ms) / 1000.0).timeout.connect(func() -> void:
			if not is_instance_valid(self) or epoch != audio_rearm_count or not is_inside_tree():
				return
			_play_sfx_now(priority, stream, bus_target, play_db, pitch)
		)
		return
	_play_sfx_now(priority, stream, bus_target, play_db, pitch)


func _play_sfx_now(priority: bool, stream: AudioStreamWAV, bus_target: String, play_db: float, pitch: float) -> void:
	audio_driver.play_sfx_now(priority, stream, bus_target, play_db, pitch)


func _on_tension_changed(_stage: int, _freq: float) -> void:
	audio_driver.on_tension_changed(tactile_audio, controller)


func _on_station_ambient_changed(_station_id: String, profile: Dictionary) -> void:
	audio_driver.on_station_ambient_changed(tactile_audio, profile, is_inside_tree())


func _current_ambient_volume_db() -> float:
	return audio_driver.current_ambient_volume_db(tactile_audio, controller)


func _sync_station_ambient(force: bool = false) -> void:
	audio_driver.sync_station_ambient(tactile_audio, controller, is_inside_tree(), force)


func _apply_drone(volume_db: float) -> void:
	audio_driver.apply_drone(tactile_audio, volume_db)


# --- UI motion (Epic 6 #124): the stepped ring march and the ticker wipe-in ---

## Drawings a second ("animated on twos", Motion.dc.html) and the beats built from them.
const MOTION_FPS: float = HudMotion.FPS
## Ring march (ag-ring): the dash pattern slides 28 px over 4 drawings, then loops.
const RING_MARCH_DRAWINGS: int = HudMotion.RING_MARCH_DRAWINGS
const RING_MARCH_PX: float = HudMotion.RING_MARCH_PX
## Ticker wipe (ag-wipe): three drawings (250 ms), a third of the row revealed per drawing.
const WIPE_DRAWINGS: int = HudMotion.WIPE_DRAWINGS
## Seconds of UI frame time since the scene came up. Only advance_motion() moves it, with
## the raw frame delta, so it never depends on the sim clock, pause or game speed.
var ui_time: float = 0.0
## -1: decide from how the scene is driven; 0 / 1: forced off / on (see motion_live()).
var _motion_mode: int = -1
## UI time is held where set_ui_time() put it (a capture or a test of a chosen phase).
var _motion_held: bool = false
## Ticker row wipes: delegated to HudChromeView.
var _wipe_born: Dictionary:
	get:
		return chrome_view._wipe_born
	set(v):
		chrome_view._wipe_born = v
var _wipe_primed: bool:
	get:
		return chrome_view._wipe_primed
	set(v):
		chrome_view._wipe_primed = v
## Single active focus bar receiving HudMotion.boil_offset() in live 12 fps mode.
var _active_focus_bar: ColorRect = null
## Stepped modal drop tracking (ag-drop): delegated to ModalController.
var _res_drop_born: float:
	get:
		return modal_ctrl._res_drop_born
	set(v):
		modal_ctrl._res_drop_born = v
var _res_base_pos: Vector2:
	get:
		return modal_ctrl.res_base_pos
	set(v):
		modal_ctrl.res_base_pos = v
var _res_was_visible: bool:
	get:
		return modal_ctrl._res_was_visible
	set(v):
		modal_ctrl._res_was_visible = v
var _settings_drop_born: float:
	get:
		return modal_ctrl._settings_drop_born
	set(v):
		modal_ctrl._settings_drop_born = v
var _settings_base_pos: Vector2:
	get:
		return modal_ctrl._settings_base_pos
	set(v):
		modal_ctrl._settings_base_pos = v
var _settings_was_visible: bool:
	get:
		return modal_ctrl._settings_was_visible
	set(v):
		modal_ctrl._settings_was_visible = v
## Quantized 3-step trade fill flash on the order ticket: delegated to TradingDeckView.
var _trade_flash_born: float:
	get:
		return trading_deck_view._trade_flash_born
	set(v):
		trading_deck_view._trade_flash_born = v
var _trade_flash_side: String:
	get:
		return trading_deck_view._trade_flash_side
	set(v):
		trading_deck_view._trade_flash_side = v
var _last_trade_flash_alpha: float:
	get:
		return trading_deck_view._last_trade_flash_alpha
	set(v):
		trading_deck_view._last_trade_flash_alpha = v


## Whether the animations play. A scene driven by a script (the test runner and the shots
## tools run as SceneTree scripts, and may build Main before the loop exists) is settled: a
## capture or a test never meets a half-drawn frame. The game itself, run from the project's
## main scene, plays. freeze_motion_at() overrides either way.
func motion_live() -> bool:
	if _motion_mode >= 0:
		return _motion_mode == 1
	var ml: MainLoop = Engine.get_main_loop()
	return ml != null and ml.get_script() == null


## Advances UI time by a raw frame delta (a wake-sized one is dropped; a held clock stays).
func advance_motion(delta: float) -> void:
	if motion_live() and not _motion_held and not SimClock.is_wake_delta(delta):
		ui_time += maxf(0.0, delta)


## Plays the animations frozen at UI time `t` (tests and shots tools: capture a chosen phase).
func freeze_motion_at(t: float) -> void:
	_motion_mode = 1
	_motion_held = true
	ui_time = maxf(0.0, t)


## Lets UI time run again from `t` (a test of the live clock).
func run_motion_from(t: float) -> void:
	_motion_mode = 1
	_motion_held = false
	ui_time = maxf(0.0, t)


## Whether the two animations play: UI time is live and the player has not asked for
## reduced motion (Settings).
func motion_active() -> bool:
	return motion_live() and not settings.reduced_motion


## The current drawing: UI time quantized to 12 per second.
func motion_drawing() -> int:
	return HudMotion.step_index(ui_time, MOTION_FPS)


## How far the map ring's dashes have marched, in px along the ring (0 when settled).
func ring_march_px() -> float:
	if not motion_active():
		return 0.0
	return float(motion_drawing() % RING_MARCH_DRAWINGS) * (RING_MARCH_PX / float(RING_MARCH_DRAWINGS))


## Share of a ticker line revealed, in whole thirds: 0 on the line's first drawing, 1
## once its three drawings have passed (always 1 when motion is off or the line is old).
func wipe_fraction(seq: int) -> float:
	return chrome_view.wipe_fraction(seq, ui_time, motion_active())


## The single active focus bar eligible for 12 fps micro-boil (Motion.dc.html: one boiling
## element per screen). Returns null when no focus bar is visible.
func active_focus_bar() -> ColorRect:
	if resolution_modal != null and resolution_modal.visible and resolution_focus_bar != null and resolution_focus_bar.visible:
		return resolution_focus_bar
	if market_modal != null and market_modal.visible and hud != null and hud.gamepad_focus != null and hud.gamepad_focus.current_zone == GamepadFocus.Zone.TRADING_OVERLAY and market_highlight != null and market_highlight.visible:
		return market_highlight
	if sidebar_focus_bar != null and sidebar_focus_bar.visible:
		return sidebar_focus_bar
	if market_modal != null and market_modal.visible and market_highlight != null and market_highlight.visible:
		return market_highlight
	return null


## Quantized 3-drawing boil offset for the single active focus bar (ZERO when settled or reduced_motion).
func focus_boil_offset() -> Vector2:
	if not motion_active() or active_focus_bar() == null:
		return Vector2.ZERO
	return HudMotion.boil_offset(motion_drawing(), settings.reduced_motion)


func _apply_focus_boil() -> void:
	_active_focus_bar = active_focus_bar()
	var boil: Vector2 = HudMotion.boil_offset(motion_drawing(), settings.reduced_motion) if motion_active() else Vector2.ZERO
	var entries: Array = [
		[sidebar_focus_bar, _ladder.get("cursor_rect", Rect2())],
		[market_highlight, _board.get("sel_rect", Rect2())],
		[resolution_focus_bar, _res.get("cursor_rect", Rect2())],
	]
	for e in entries:
		var bar: ColorRect = e[0]
		var base_rect: Rect2 = e[1]
		if bar == null or not bar.visible or base_rect.size == Vector2.ZERO:
			continue
		var want: Vector2 = base_rect.position + (boil if bar == _active_focus_bar else Vector2.ZERO)
		if bar.position != want:
			bar.position = want


## Stepped Y offset for a gameplay modal opened at `born_t` (0.0 when settled or reduced_motion).
func modal_drop_offset(born_t: float) -> float:
	return ModalController.modal_drop_offset(born_t, ui_time, motion_active(), settings.reduced_motion)


func _apply_modal_drop(panel: Panel, base_pos: Vector2, born_t: float) -> bool:
	return ModalController.apply_modal_drop(panel, base_pos, born_t, ui_time, motion_active(), settings.reduced_motion)


func _on_trade_order_executed(payload: Dictionary) -> void:
	trigger_trade_flash(str(payload.get("side", "")))


## Starts a 3-drawing quantized fill flash on the order ticket (no-op when settled or reduced_motion).
func trigger_trade_flash(side: String = "") -> void:
	trading_deck_view.trigger_trade_flash(side, ui_time, motion_active(), settings.reduced_motion)


## Quantized 3-step alpha in [0.0, 1.0] for the active trade fill flash.
func trade_flash_alpha() -> float:
	return trading_deck_view.trade_flash_alpha(ui_time, motion_active(), settings.reduced_motion)


func _apply_trade_flash() -> void:
	trading_deck_view.apply_trade_flash(ui_time, motion_active(), settings.reduced_motion)


## Stepped 12 fps beacon pulse phase in [0.0, 1.0) on the tactical map (0.0 when settled or reduced_motion).
func map_pulse_phase() -> float:
	if not motion_active():
		return 0.0
	return HudMotion.pulse_phase(motion_drawing(), HudMotion.PULSE_PERIOD_DRAWINGS)


## Radius of the living stepped beacon ring on the tactical map (0.0 when settled or reduced_motion).
func map_beacon_radius(base_radius: float = SolTacticalMap.STATION_NODE_RADIUS_PX + 14.0, spread_px: float = 12.0) -> float:
	if not motion_active():
		return 0.0
	return base_radius + map_pulse_phase() * spread_px


# --- First-hour tutorial wiring (delegated to OnboardingController; #36) ---

func enable_onboarding(model: Onboarding = null) -> Onboarding:
	if onboarding != null:
		return onboarding
	onboarding = model if model != null else Onboarding.new(settings)
	settings_menu.onboarding = onboarding
	onboarding_ctrl.reset_for_enable()
	if loop != null:
		loop.tab_changed.connect(_onb_on_tab_changed)
		loop.overlay_changed.connect(_onb_on_overlay_changed)
		loop.collapse_phase_changed.connect(_onb_on_phase_changed)
	if hud != null:
		hud.headline_emitted.connect(_onb_on_headline)
		if hud.gamepad_focus != null:
			hud.gamepad_focus.order_executed.connect(_onb_on_order_executed)
	_onb_bind_controller()
	if steam_hooks == null:
		steam_hooks = SteamHooks.new()
	steam_hooks.bind_onboarding(onboarding)
	_onb_sync_context()
	return onboarding


func _onb_resume() -> void:
	onboarding_ctrl.resume(onboarding, loop, controller, _route_card_active())


func _onb_bind_controller() -> void:
	if onboarding == null:
		return
	if _onb_ctrl == controller:
		return
	if _onb_ctrl != null:
		_onb_ctrl.round_advanced.disconnect(_onb_on_round_advanced)
		_onb_ctrl.transit_departed.disconnect(_onb_on_departed)
		_onb_ctrl.transit_arrived.disconnect(_onb_on_arrived)
		_onb_ctrl.bankruptcy_filed.disconnect(_onb_on_filed)
		_onb_ctrl.run_collapsed.disconnect(_onb_on_run_ended)
		_onb_ctrl.run_rescued.disconnect(_onb_on_run_ended)
		_onb_ctrl.demo_completed.disconnect(_onb_on_run_ended)
		_onb_ctrl.sovereign_nationalized.disconnect(_onb_on_run_ended)
		_onb_ctrl.corp_ended.disconnect(_onb_on_corp_ended)
		_onb_ctrl.policy_pending.disconnect(_onb_on_policy_pending)
		_onb_ctrl.policy_adopted.disconnect(_onb_on_policy_adopted)
	_onb_ctrl = controller
	_onb_hold = ""
	if _onb_ctrl != null:
		_onb_ctrl.round_advanced.connect(_onb_on_round_advanced)
		_onb_ctrl.transit_departed.connect(_onb_on_departed)
		_onb_ctrl.transit_arrived.connect(_onb_on_arrived)
		_onb_ctrl.bankruptcy_filed.connect(_onb_on_filed)
		_onb_ctrl.run_collapsed.connect(_onb_on_run_ended)
		_onb_ctrl.run_rescued.connect(_onb_on_run_ended)
		_onb_ctrl.demo_completed.connect(_onb_on_run_ended)
		_onb_ctrl.sovereign_nationalized.connect(_onb_on_run_ended)
		_onb_ctrl.corp_ended.connect(_onb_on_corp_ended)
		_onb_ctrl.policy_pending.connect(_onb_on_policy_pending)
		_onb_ctrl.policy_adopted.connect(_onb_on_policy_adopted)


func _route_card_active() -> bool:
	return market_modal != null and not _route_card_plan().is_empty()


func _onb_event(type: String, extra: Dictionary = {}) -> void:
	onboarding_ctrl.handle_event(onboarding, loop, controller, _route_card_active(), type, extra)


func _onb_on_tab_changed(tab_name: String) -> void:
	_onb_event("tab_changed", {"tab": tab_name})


func _onb_on_order_executed(payload: Dictionary) -> void:
	_onb_event("order_executed", {
		"side": str(payload.get("side", "")),
		"station": str(payload.get("station", "")),
		"commodity": str(payload.get("commodity", "")),
		"price": float(payload.get("price", 0.0)),
		"qty": int(payload.get("qty", 0)),
		"total_cr": int(payload.get("total_cr", 0)),
		"fee": int(payload.get("fee", 0)),
	})


func _bind_round_pulse_controller() -> void:
	if _pulse_ctrl == controller:
		return
	if _pulse_ctrl != null and _pulse_ctrl.round_advanced.is_connected(trigger_round_pulse):
		_pulse_ctrl.round_advanced.disconnect(trigger_round_pulse)
	_pulse_ctrl = controller
	onboarding_ctrl.reset_pulse_round()
	if _pulse_ctrl != null and not _pulse_ctrl.round_advanced.is_connected(trigger_round_pulse):
		_pulse_ctrl.round_advanced.connect(trigger_round_pulse)


func trigger_round_pulse(round_num: int = 0) -> void:
	onboarding_ctrl.trigger_round_pulse(round_num, settings.reduced_motion, tactile_audio)


func _onb_on_round_advanced(round_num: int) -> void:
	trigger_round_pulse(round_num)
	_onb_event("round_advanced")


func _onb_on_departed(info: Dictionary) -> void:
	_onb_event("transit_departed", {
		"origin": str(info.get("origin", "")),
		"destination": str(info.get("destination", "")),
	})


func _onb_on_arrived(_info: Dictionary) -> void:
	_onb_event("transit_arrived")


func _onb_on_filed(_report: Dictionary) -> void:
	_onb_event("bankruptcy_filed")


func _onb_on_policy_pending(_count: int) -> void:
	_onb_event("policy_pending")


func _onb_on_policy_adopted(_id: String) -> void:
	_onb_event("policy_adopted")


func _onb_on_run_ended() -> void:
	if onboarding_ctrl.handle_run_ended(onboarding, loop, controller, _route_card_active()):
		save_all()


func _onb_on_corp_ended(summary: Dictionary) -> void:
	if str(summary.get("reason", "")) == "sovereign_buyout":
		_onb_on_run_ended()


func _onb_on_headline(item: Dictionary) -> void:
	var key: String = str(item.get("key", ""))
	if ["HL_RAID_PAID", "HL_RAID_TAKEN", "HL_RAID_SPARED"].has(key):
		_onb_event("corridor_raid")
	elif ["HL_CORRIDOR_DELAY", "HL_CORRIDOR_DELAY_ONE", "HL_CORRIDOR_LOSS", "HL_CORRIDOR_HELD"].has(key):
		_onb_event("corridor_hazard")


func _onb_on_overlay_changed(_state: String) -> void:
	_onb_update()


func _onb_on_phase_changed(phase: String) -> void:
	_onb_event("perk_screen_opened" if phase == M0Loop.PHASE_PERKS else "perk_screen_closed")


func _onb_sync_context(skip_fills: bool = false) -> void:
	onboarding_ctrl.sync_context(onboarding, loop, controller, _route_card_active(), skip_fills)


func _onb_update() -> void:
	onboarding_ctrl.update(onboarding, loop, controller, _route_card_active(), _modal_has_focus())


func is_onboarding_held() -> bool:
	return onboarding_ctrl.is_held()


func _onb_notes() -> Array:
	return onboarding_ctrl.notes(onboarding, loop, controller, _modal_has_focus())


func _onb_text(key: String) -> String:
	return onboarding_ctrl.beat_text(key, loop, controller)


func _onb_cheapest_perk() -> int:
	return onboarding_ctrl.cheapest_perk(loop)


func _onb_core_count() -> int:
	return onboarding_ctrl.core_count(onboarding)


func get_flight_checklist_notes() -> Array:
	return onboarding_ctrl.flight_checklist_notes(onboarding, _modal_has_focus())


# --- Accessibility settings (#37) ---

## Loads settings.json (defaults when absent) and applies them to InputMap,
## Palette and, unless the environment pins one, the language.
func _load_settings() -> void:
	settings.changed.disconnect(_on_settings_changed)
	var fresh: AccessibilitySettings = AccessibilitySettings.load_from(save_store)
	settings.text_scale = fresh.text_scale
	settings.palette = fresh.palette
	settings.locale = fresh.locale
	settings.crt_filter = fresh.crt_filter
	settings.alert_volume = fresh.alert_volume
	settings.alert_mute = fresh.alert_mute
	settings.reduced_motion = fresh.reduced_motion
	settings.tutorial_enabled = fresh.tutorial_enabled
	settings.tutorial_seen = fresh.tutorial_seen
	settings.bindings = fresh.bindings
	var env_locale: bool = OS.get_environment(Loc.PSEUDO_ENV) in ["1", "true", "yes"] or OS.get_environment(Loc.LOCALE_ENV) != ""
	if env_locale:
		settings.locale = Loc.current()
	settings.apply_all(not env_locale)
	settings.changed.connect(_on_settings_changed)
	apply_text_scale()
	set_crt_enabled(settings.crt_filter)
	apply_alert_settings()


## Pushes the saved alert volume and mute onto the Alerts bus (via the audio model,
## which syncs the AudioServer bus when inside the tree).
func apply_alert_settings() -> void:
	if tactile_audio == null:
		return
	tactile_audio.set_alert_volume(settings.alert_volume)
	tactile_audio.set_alert_mute(settings.alert_mute)


func _save_settings() -> void:
	if save_store != null and settings.save(save_store) != OK:
		push_warning("settings save failed")


func _on_settings_changed() -> void:
	settings.locale = Loc.current()
	_mark_ui_dirty()
	apply_text_scale()
	set_crt_enabled(settings.crt_filter)
	apply_alert_settings()
	_save_settings()



# --- Text scale, change gating, scrolling views ---

## Font size for a label drawn at `base` px at 100%, under the current scale.
func scaled_size(base: int) -> int:
	return int(round(float(base) * settings.text_scale))


## Per-section change gate: true (and remembered) when `value` differs from the last call
## for `key`. The readouts refresh every frame; a section re-lays out only when it changed.
var _sig: Dictionary = {}
func _changed(key: String, value: Variant) -> bool:
	var h: int = hash(value)
	if _sig.has(key) and int(_sig[key]) == h:
		return false
	_sig[key] = h
	return true


## Seconds into the scroll cycle shared by every vertically scrolling view.
var _scroll_t: float = 0.0
## Views that scroll when their content is taller: [{"clip": Control, "content": Control}].
var _scrollers: Array = []


## Marquee offset (px) for content `overflow` px taller than its view, `t` seconds
## into the cycle: dwell at the top, scroll down, dwell at the bottom, jump back.
static func marquee_offset(t: float, overflow: float) -> float:
	if overflow <= 0.0:
		return 0.0
	var run: float = overflow / SIDEBAR_SCROLL_SPEED
	var cycle: float = SIDEBAR_DWELL_TOP + run + SIDEBAR_DWELL_BOTTOM
	var m: float = fposmod(t, cycle)
	if m < SIDEBAR_DWELL_TOP:
		return 0.0
	return minf(overflow, (m - SIDEBAR_DWELL_TOP) * SIDEBAR_SCROLL_SPEED)


func _make_scroller(parent: Control, name: String) -> Dictionary:
	return TradingDeckView.make_scroller(parent, name, _scrollers)


## Px by which a scrolling view's content outgrows its clip (0 when it fits).
func scroll_overflow(view: Dictionary) -> float:
	return maxf(0.0, (view["content"] as Control).size.y - (view["clip"] as Control).size.y)


func _update_scrollers() -> void:
	for view in _scrollers:
		var over: float = scroll_overflow(view)
		var off: float = marquee_offset(_scroll_t, over)
		if view.has("entries"):
			off = _step_offset(view, off, over)
		var content: Control = view["content"]
		if not is_equal_approx(content.position.y, -off):
			content.position.y = -off


## A view of whole entries (the desk notes) never shows one cut off. The marquee offset is
## stepped down to the top of an entry; the last step is the first entry top that leaves
## everything below it in view (the bottom may then run short, never cut); and `hide`
## covers the sliver of a next entry that would show under the last whole one.
func _step_offset(view: Dictionary, off: float, over: float) -> float:
	var spans: Array = view["entries"]
	var cover: HudKit.Plate = view["hide"]
	var h: float = (view["clip"] as Control).size.y
	var last: float = over
	for sp in spans:
		if float(sp[0]) >= over - 0.01:
			last = float(sp[0])
			break
	var stepped: float = last
	if off < over:
		stepped = 0.0
		for sp in spans:
			if float(sp[0]) <= off + 0.01:
				stepped = float(sp[0])
		stepped = minf(stepped, last)
	var whole: float = 0.0
	var cut: bool = false
	for sp in spans:
		var bottom: float = float(sp[1]) - stepped
		if bottom <= h + 0.01:
			whole = maxf(whole, bottom)
		elif float(sp[0]) - stepped < h - 0.5:
			cut = true
	cover.visible = over > 0.0 and cut
	if cover.visible:
		var sb: StyleBox = card_panel.get_theme_stylebox("panel")
		var next_fill: Color = (sb as StyleBoxFlat).bg_color if sb is StyleBoxFlat else HudTheme.PAPER
		var next_pos: Vector2 = Vector2(0.0, whole)
		var next_size: Vector2 = Vector2((view["clip"] as Control).size.x, h - whole)
		if cover.fill != next_fill or cover.position != next_pos or cover.size != next_size:
			cover.fill = next_fill
			cover.position = next_pos
			cover.size = next_size
			cover.queue_redraw()
	return stepped


## Applies the text scale to every readout and re-lays the sections that grow with it.
func apply_text_scale() -> void:
	if wordmark_label == null:
		return
	kit.apply_scale(settings.text_scale)
	_sig.clear()
	chrome_view.clear_sig()
	map_view.clear_sig()
	trading_deck_view.clear_sig()
	modal_ctrl.clear_sig()
	_mark_ui_dirty()
	for l in kit.labels:
		if l.has_meta(SCROLLS_META):
			l.set_meta(SCROLLS_META, settings.text_scale > 1.0)
	if tactical_map_panel != null:
		tactical_map_panel.queue_redraw()
	if loop != null and controller != null and hud != null:
		_refresh_readouts()


## Every HUD text Label (the registry the fit and localization tests walk).
func text_labels() -> Array[Label]:
	return kit.labels


## The text of the visible labels under `root`, one per line, in node order: what a
## player reads on that part of the screen.
func panel_text(root: Node) -> String:
	return HudChromeView.panel_text(root)


func _collect_text(n: Node, out: PackedStringArray) -> void:
	HudChromeView.collect_text(n, out)


## Whether a registry label is on screen: it and every ancestor up to the HUD container visible.
func label_shown(l: Label) -> bool:
	return HudChromeView.label_shown(l, hud_container)


# --- Building the HUD ---

func _build_readouts() -> void:
	if hud_container == null or wordmark_label != null:
		return
	kit.text_scale = settings.text_scale
	_build_header()
	_build_map_overlay()
	_build_ladder()
	_build_ticket()
	_build_card()
	_build_ticker()
	_build_board()
	_build_fleet()
	_build_modals()
	_build_toasts()
	_build_focus_frames()
	apply_text_scale()


func _make_panel(name: String, rect: Rect2, variation: String) -> Panel:
	return TradingDeckView.make_panel(name, rect, variation)


# --- Header: wordmark, paper tabs, stacked stat chips (delegated to HudChromeView) ---

var _hdr: Dictionary:
	get:
		return chrome_view.hdr
	set(v):
		chrome_view.hdr = v

func _build_header() -> void:
	chrome_view.build_header(header_panel, kit)


func _refresh_header() -> void:
	chrome_view.refresh_header(hud, loop, _onb_hold != "", round_pulse_timer, settings.reduced_motion)


func _layout_header(tab_names: Array) -> void:
	chrome_view.layout_header(tab_names, int(loop.tab))


func _header_chip_widths(chips: Array, nat: Array, total: float, budget: float) -> Array:
	return chrome_view.header_chip_widths(chips, nat, total, budget)


# --- Map: status text & route preview card (delegated to TacticalMapView) ---

const ROUTE_CARD_MAX_W: float = TacticalMapView.ROUTE_CARD_MAX_W
const ROUTE_CARD_PAD: float = TacticalMapView.ROUTE_CARD_PAD
const ROUTE_CARD_GAP: float = TacticalMapView.ROUTE_CARD_GAP
var _route_card: Dictionary:
	get:
		return map_view.route_card
	set(v):
		map_view.route_card = v


func _build_map_overlay() -> void:
	map_view.build(tactical_map_panel, kit)
	tactical_map_panel.draw.connect(_draw_map)


func _build_route_card() -> void:
	map_view.build_route_card()


func _route_card_plan() -> Dictionary:
	return map_view.route_card_plan(controller, loop, hud, market_modal)


func _refresh_route_card() -> void:
	map_view.refresh_route_card(controller, loop, hud, market_modal, settings.text_scale)


func handle_route_card_mouse_event(event: InputEvent) -> bool:
	return map_view.handle_route_card_mouse_event(event, loop, is_inside_tree())


func handle_map_status_mouse_event(event: InputEvent) -> bool:
	return map_view.handle_map_status_mouse_event(event, loop, is_inside_tree())


static func _risk_pct(bps: int) -> int:
	return TacticalMapView.risk_pct(bps)


func _route_card_spots(discs: Dictionary) -> Array:
	return map_view.route_card_spots(discs, ticker_panel)


func _route_card_rect_at(spot: Vector2) -> Rect2:
	return map_view.route_card_rect_at(spot)


func _refresh_map_status() -> void:
	map_view.refresh_map_status(controller, loop, hud)


func _map_text() -> String:
	return map_view.map_text(controller, loop, hud)


# --- Ticker: category chip + scrolling body, two lines (delegated to HudChromeView) ---

var _ticker_rebuild_count: int:
	get:
		return chrome_view._ticker_rebuild_count
	set(v):
		chrome_view._ticker_rebuild_count = v
const TICKER_TONES: Dictionary = HudChromeView.TICKER_TONES


func _build_ticker() -> void:
	chrome_view.build_ticker(ticker_panel, kit)


static func _severity_chip(severity: String) -> Array:
	return HudChromeView.severity_chip(severity)


static func _ticker_tone(category_id: String, severity: String) -> Array:
	return HudChromeView.ticker_tone(category_id, severity)


func _refresh_ticker() -> void:
	if chrome_view.refresh_ticker(hud, settings.text_scale, ui_time, motion_active()):
		_map_dirty = true


func _wipe_row(i: int, seq: int, y: float, row_h: float) -> void:
	chrome_view.wipe_row(i, seq, y, row_h, ui_time, motion_active())


# --- Order ladder: delegated to TradingDeckView (#229, #261) ---

var _ladder: Dictionary:
	get:
		return trading_deck_view.ladder
	set(v):
		trading_deck_view.ladder = v
var _ladder_dirty: bool:
	get:
		return trading_deck_view._ladder_dirty
	set(v):
		trading_deck_view._ladder_dirty = v
var _ladder_fast_key_cache: Array:
	get:
		return trading_deck_view._ladder_fast_key_cache
	set(v):
		trading_deck_view._ladder_fast_key_cache = v
var _ladder_eval_count: int:
	get:
		return trading_deck_view._ladder_eval_count
	set(v):
		trading_deck_view._ladder_eval_count = v
const LADDER_TITLE_GAP: float = TradingDeckView.LADDER_TITLE_GAP


func _build_ladder() -> void:
	trading_deck_view.build_ladder(sidebar_panel, kit)


static func _depth_bar_track(fill: Color) -> Color:
	return TradingDeckView.depth_bar_track(fill)


func _maker_chip(row: Dictionary) -> String:
	return TradingDeckView.maker_chip(row, loop)


func _ladder_fast_key() -> Array:
	return trading_deck_view.ladder_fast_key(controller, hud, loop, _modal_has_focus(), settings.text_scale)


func _refresh_ladder() -> void:
	trading_deck_view.refresh_ladder(controller, hud, loop, _modal_has_focus(), settings.text_scale)


func _update_ladder_focus() -> void:
	trading_deck_view.update_ladder_focus()


# --- Order ticket: delegated to TradingDeckView (#229, #261) ---

var _ticket: Dictionary:
	get:
		return trading_deck_view.ticket
	set(v):
		trading_deck_view.ticket = v
var _ticket_dirty: bool:
	get:
		return trading_deck_view._ticket_dirty
	set(v):
		trading_deck_view._ticket_dirty = v
var _ticket_fast_key_cache: Array:
	get:
		return trading_deck_view._ticket_fast_key_cache
	set(v):
		trading_deck_view._ticket_fast_key_cache = v
var _ticket_eval_count: int:
	get:
		return trading_deck_view._ticket_eval_count
	set(v):
		trading_deck_view._ticket_eval_count = v


func _build_ticket() -> void:
	trading_deck_view.build_ticket(ticket_panel, kit)


func prompts(can_submit_override: Variant = null) -> Array:
	return TradingDeckView.prompts(controller, hud, loop, _onb_hold, can_submit_override)


func _ticket_fast_key() -> Array:
	return trading_deck_view.ticket_fast_key(controller, hud, loop, _onb_hold)


func _refresh_ticket() -> void:
	trading_deck_view.refresh_ticket(controller, hud, loop, _onb_hold, settings.text_scale)
	_apply_ticket_dim()


func _apply_ticket_dim() -> void:
	if _ticket.is_empty() or loop == null or controller == null or hud == null or hud.gamepad_focus == null:
		return
	var dimmed: bool = loop.tab == M0Loop.Tab.FLEET or controller.is_in_transit()
	var buying: bool = hud.gamepad_focus.active_side == GamepadFocus.OrderSide.BUY
	var buy_cell: HudKit.Plate = _ticket.get("buy") as HudKit.Plate
	var sell_cell: HudKit.Plate = _ticket.get("sell") as HudKit.Plate
	var buy_l: Label = _ticket.get("buy_l") as Label
	var sell_l: Label = _ticket.get("sell_l") as Label
	var qty_l: Label = _ticket.get("qty_l") as Label
	var qty_v: Label = _ticket.get("qty_v") as Label
	var active_cell: HudKit.Plate = buy_cell if buying else sell_cell
	var idle_cell: HudKit.Plate = sell_cell if buying else buy_cell
	var active_lbl: Label = buy_l if buying else sell_l
	var idle_lbl: Label = sell_l if buying else buy_l
	var want_fill: Color = HudTheme.SLATE if dimmed else HudTheme.OCHRE
	var want_border: float = 1.0 if dimmed else 2.0
	var want_active_fg: Color = HudTheme.BONE_DIM if dimmed else HudTheme.INK
	if active_cell != null and (active_cell.fill != want_fill or active_cell.border != want_border):
		active_cell.fill = want_fill
		active_cell.border = want_border
		active_cell.queue_redraw()
	if idle_cell != null and (idle_cell.fill != HudTheme.INK or idle_cell.border != 0.0):
		idle_cell.fill = HudTheme.INK
		idle_cell.border = 0.0
		idle_cell.queue_redraw()
	if active_lbl != null:
		active_lbl.add_theme_color_override("font_color", want_active_fg)
	if idle_lbl != null:
		idle_lbl.add_theme_color_override("font_color", HudTheme.BONE_DIM)
	var qty_alpha: float = 0.45 if dimmed else 1.0
	if qty_l != null and not is_equal_approx(qty_l.modulate.a, qty_alpha):
		qty_l.modulate.a = qty_alpha
	if qty_v != null and not is_equal_approx(qty_v.modulate.a, qty_alpha):
		qty_v.modulate.a = qty_alpha


# --- Card: delegated to TradingDeckView (#229, #261) ---

var _card: Dictionary:
	get:
		return trading_deck_view.card
	set(v):
		trading_deck_view.card = v
var _card_dirty: bool:
	get:
		return trading_deck_view._card_dirty
	set(v):
		trading_deck_view._card_dirty = v
var _card_fast_key_cache: Array:
	get:
		return trading_deck_view._card_fast_key_cache
	set(v):
		trading_deck_view._card_fast_key_cache = v
var _card_rebuild_count: int:
	get:
		return trading_deck_view._card_rebuild_count
	set(v):
		trading_deck_view._card_rebuild_count = v


func _build_card() -> void:
	trading_deck_view.build_card(card_panel, kit, _scrollers)


func _card_notes() -> Array:
	var out: Array = []
	if loop != null and loop.tab == M0Loop.Tab.MAP and loop.has_map_desk_actions():
		var map_acts: Array[Dictionary] = loop.map_context_actions()
		var focused_idx: int = clampi(loop.map_action_cursor, 0, maxi(0, map_acts.size() - 1))
		out.append({"kind": "chip", "text": tr("MAP_DESK_ACTIONS"), "bg": HudTheme.INK, "fg": HudTheme.BONE})
		for i in map_acts.size():
			var ma: Dictionary = map_acts[i]
			out.append({
				"kind": "map_action",
				"id": str(ma.get("id", "")),
				"text": tr(str(ma.get("label_key", "HUD_PROMPT_DEPART"))),
				"focused": i == focused_idx,
				"enabled": bool(ma.get("enabled", true)),
			})
	out.append_array(trading_deck_view.card_notes(controller, hud, loop, _onb_notes(), get_flight_checklist_notes(), _policy_notes(), _contract_sidebar_line()))
	if loop != null and hud != null:
		var cp: Dictionary = loop.baron_counterplay_state(hud.active_station)
		if bool(cp.get("has_prompt", false)):
			var rec: String = str(cp.get("recommended_action", ""))
			if rec == "bid_shares":
				out.append({"kind": "chip", "text": tr("SIDE_COUNTER_BID"), "bg": HudTheme.RUST_DARK, "fg": HudTheme.BONE})
				out.append({"kind": "line", "text": tr("SIDE_COUNTER_HINT_BID"), "color": HudTheme.INK})
			elif rec == "extend_credit":
				out.append({"kind": "chip", "text": tr("SIDE_COUNTER_CREDIT"), "bg": HudTheme.OCHRE, "fg": HudTheme.INK})
				out.append({"kind": "line", "text": tr("SIDE_COUNTER_HINT_CREDIT") % [Loc.group_digits(int(cp.get("credit_line_cr", 0))), int(cp.get("credit_rate_bps", 0)) / 100, int(cp.get("credit_term_rounds", 0))], "color": HudTheme.INK})
			elif rec == "corner":
				out.append({"kind": "chip", "text": tr("SIDE_COUNTER_CORNER"), "bg": HudTheme.RUST_DARK, "fg": HudTheme.BONE})
				var comms: Array = cp.get("corner_commodities", [])
				if not comms.is_empty():
					out.append({"kind": "line", "text": tr("SIDE_COUNTER_HINT_CORNER") % [int(cp.get("corner_have_qty", 0)), int(cp.get("corner_hold_qty", 0)), Loc.commodity(str(comms[0]))], "color": HudTheme.INK})
			elif rec == "margin":
				out.append({"kind": "chip", "text": tr("SIDE_COUNTER_MARGIN"), "bg": HudTheme.RUST_DARK, "fg": HudTheme.BONE})
		if bool(cp.get("short_opportunity", false)):
			out.append({"kind": "line", "text": tr("SIDE_COUNTER_SHORT"), "color": HudTheme.RUST_DARK})
		var sd: Dictionary = loop.short_desk_state()
		var open_cnt: int = int(sd.get("open_count", 0))
		if open_cnt > 0:
			var pnl: int = int(sd.get("unrealized_pnl_cr", 0))
			var pnl_s: String = ("+%s" % Loc.group_digits(pnl)) if pnl > 0 else Loc.group_digits(pnl)
			out.append({"kind": "line", "text": tr("SIDE_SHORT_OPEN") % [open_cnt, pnl_s], "color": HudTheme.TEAL_DARK if pnl >= 0 else HudTheme.RUST_DARK})
		elif loop.tab == M0Loop.Tab.MARKET and bool(sd.get("can_open", false)):
			out.append({"kind": "line", "text": tr("SIDE_SHORT_READY") % [Loc.commodity(str(sd.get("commodity", "ORE"))), Loc.group_digits(int(sd.get("margin_required_cr", 0)))], "color": HudTheme.INK})
	return out


func _active_crises() -> Array:
	return TradingDeckView.active_crises(loop)


func _notes_fill(n: Dictionary, entries: Array, width: float) -> void:
	trading_deck_view.notes_fill(n, entries, width, settings.text_scale)


func _card_fast_key() -> Array:
	return trading_deck_view.card_fast_key(controller, hud, loop, onboarding, _onb_hold, _onb_shown.size(), _modal_has_focus(), settings.text_scale)


func _refresh_card() -> void:
	var depth_sig: Array = []
	if loop != null and hud != null:
		var sd_c: Dictionary = loop.short_desk_state()
		var cp_c: Dictionary = loop.baron_counterplay_state(hud.active_station)
		var ma_sig: Array = []
		if loop.tab == M0Loop.Tab.MAP:
			for ma in loop.map_context_actions():
				ma_sig.append([str(ma.get("id", "")), str(ma.get("label_key", "")), bool(ma.get("enabled", true))])
		depth_sig = [
			int(sd_c.get("open_count", 0)),
			int(sd_c.get("unrealized_pnl_cr", 0)),
			bool(sd_c.get("can_open", false)),
			int(sd_c.get("margin_required_cr", 0)),
			str(cp_c.get("recommended_action", "")),
			bool(cp_c.get("short_opportunity", false)),
			int(cp_c.get("corner_have_qty", 0)),
			loop.map_action_cursor if loop.tab == M0Loop.Tab.MAP else -1,
			ma_sig,
		]
	if depth_sig == _card_depth_sig and trading_deck_view.card_is_clean(controller, hud, loop, onboarding, _onb_hold, _onb_shown.size(), _modal_has_focus(), settings.text_scale):
		return
	if depth_sig != _card_depth_sig:
		_card_dirty = true
	_card_depth_sig = depth_sig
	trading_deck_view.refresh_card(controller, hud, loop, onboarding, _onb_hold, _onb_shown.size(), _modal_has_focus(), settings.text_scale, _card_notes())


# --- Market tab quote board: delegated to TradingDeckView (#229, #261) ---

var _board: Dictionary:
	get:
		return trading_deck_view.board
	set(v):
		trading_deck_view.board = v
var _board_dirty: bool:
	get:
		return trading_deck_view._board_dirty
	set(v):
		trading_deck_view._board_dirty = v
var _board_fast_key_cache: Array:
	get:
		return trading_deck_view._board_fast_key_cache
	set(v):
		trading_deck_view._board_fast_key_cache = v
var _board_eval_count: int:
	get:
		return trading_deck_view._board_eval_count
	set(v):
		trading_deck_view._board_eval_count = v


func _build_board() -> void:
	trading_deck_view.build_board(hud_container, kit)


func _board_fast_key() -> Array:
	return trading_deck_view.board_fast_key(controller, hud, loop, settings.text_scale)


func _refresh_board() -> void:
	trading_deck_view.refresh_board(controller, hud, loop, ticker_panel, map_label, settings.text_scale)


func _park_below_map_status(p: Panel) -> void:
	TradingDeckView.park_below_map_status(p, ticker_panel, map_label)


func _update_market_highlight() -> void:
	trading_deck_view.update_market_highlight()


# --- Fleet tab: delegated to FleetPanelView (#122, #229, #256) ---

var fleet_view: FleetPanelView = null
var _fleet: Dictionary = {}
var fleet_panel: Panel = null

func _build_fleet() -> void:
	fleet_view = FleetPanelView.new()
	fleet_panel = fleet_view.build(hud_container, kit)
	_fleet = fleet_view.nodes


func _refresh_fleet() -> void:
	fleet_view.refresh(controller, loop, settings.text_scale)
	_park_below_map_status(fleet_panel)


func handle_card_mouse_event(event: InputEvent) -> bool:
	if card_panel == null or trading_deck_view == null or not card_panel.visible or _modal_has_focus() or _onb_hold != "" or not (event is InputEventMouseButton):
		return false
	var mb := event as InputEventMouseButton
	if not mb.pressed or mb.button_index != MOUSE_BUTTON_LEFT:
		return false
	if loop == null or loop.tab != M0Loop.Tab.MAP:
		return false
	var local_pos: Vector2 = _panel_local_pos(card_panel, mb.position)
	var hit_id: String = trading_deck_view.hit_test_map_action(local_pos)
	if hit_id == "":
		return false
	var ok: bool = loop.activate_map_context_action(hit_id)
	if ok and hud != null and hud.tactile_audio != null:
		hud.tactile_audio.play_sfx(TactileAudio.KEY_CLICK_DOWN)
	_mark_ui_dirty()
	return true


func handle_fleet_mouse_event(event: InputEvent) -> bool:
	if fleet_panel == null or fleet_view == null or not fleet_panel.visible or _modal_has_focus() or _onb_hold != "" or not (event is InputEventMouseButton):
		return false
	var mb := event as InputEventMouseButton
	if not mb.pressed or mb.button_index != MOUSE_BUTTON_LEFT:
		return false
	var local_pos: Vector2 = mb.position - fleet_panel.position
	if is_inside_tree():
		local_pos = fleet_panel.get_global_transform_with_canvas().affine_inverse() * mb.position
	if fleet_view.handle_mouse_event(local_pos, loop):
		_mark_ui_dirty()
		return true
	# Accept station delivery contract offers by clicking an offer row in FleetPanel (#217, #259).
	if loop != null and loop.tab == M0Loop.Tab.FLEET and controller != null:
		var c_rows: Array = fleet_view.nodes.get("c_rows", []) as Array
		var active_count: int = mini(FleetView.active_contracts_of(controller).size(), FleetPanelView.MAX_ACTIVE_CONTRACT_ROWS)
		var st: String = "" if controller.is_in_transit() else controller.docked_at
		var offers: Array[Dictionary] = FleetView.station_offers_of(controller, st)
		for i in range(c_rows.size()):
			var offer_idx: int = i - active_count
			if offer_idx < 0 or offer_idx >= offers.size():
				continue
			var cl: Label = c_rows[i] as Label
			if cl != null and cl.visible and Rect2(cl.position, cl.size).has_point(local_pos):
				loop.fleet_section = M0Loop.FleetSection.CONTRACTS
				loop.contract_cursor = offer_idx
				return loop.accept_station_contract(str(offers[offer_idx].get("id", "")))
	return false


# --- Modals: delegated to ModalController (#229, #261) ---

var _res: Dictionary:
	get:
		return modal_ctrl.res
	set(v):
		modal_ctrl.res = v
var _dim: HudKit.Plate:
	get:
		return modal_ctrl.dim
	set(v):
		modal_ctrl.dim = v
var _blocker: Control:
	get:
		return modal_ctrl.blocker
	set(v):
		modal_ctrl.blocker = v

const MODAL_ART_W: float = ModalController.MODAL_ART_W
const BANDS: Dictionary = ModalController.BANDS
const RESOLUTION_MAX_HEIGHT: float = ModalController.RESOLUTION_MAX_HEIGHT
const SETTINGS_MODAL_W: float = ModalController.SETTINGS_MODAL_W

var _res_scroll: float:
	get:
		return modal_ctrl.res_scroll
	set(v):
		modal_ctrl.res_scroll = v
var _res_max_scroll: float:
	get:
		return modal_ctrl.res_max_scroll
	set(v):
		modal_ctrl.res_max_scroll = v
var _res_state_key: Array:
	get:
		return modal_ctrl._res_state_key
	set(v):
		modal_ctrl._res_state_key = v
var _res_last_cursor_key: Array:
	get:
		return modal_ctrl._res_last_cursor_key
	set(v):
		modal_ctrl._res_last_cursor_key = v
var _res_row_rects: Dictionary:
	get:
		return modal_ctrl.res_row_rects
	set(v):
		modal_ctrl.res_row_rects = v
var _res_action_rects: Array:
	get:
		return modal_ctrl.res_action_rects
	set(v):
		modal_ctrl.res_action_rects = v


func _make_modal(name: String, rect: Rect2) -> Dictionary:
	return modal_ctrl.make_modal(hud_container, kit, name, rect)


func _build_modals() -> void:
	modal_ctrl.build_modals(hud_container, kit, settings_menu)


func _resolution_model() -> Dictionary:
	return modal_ctrl.resolution_model(loop, controller, onboarding, onboarding_ctrl)


func _crisis_model() -> Dictionary:
	return modal_ctrl.crisis_model(loop, controller)


func _piracy_model() -> Dictionary:
	return modal_ctrl.piracy_model(loop)


func _salvage_model() -> Dictionary:
	return modal_ctrl.salvage_model(loop, controller)


func _contract_model() -> Dictionary:
	return modal_ctrl.contract_model(loop, controller)


func _policy_model() -> Dictionary:
	return modal_ctrl.policy_model(loop, controller, onboarding, onboarding_ctrl)


func _policy_is_fork(node: Dictionary) -> bool:
	return ModalController.policy_is_fork(node)


func _policy_total(tree: Parachutes) -> int:
	return ModalController.policy_total(tree)


func _policy_notes() -> Array:
	return ModalController.policy_notes(controller)


func _summary_model() -> Dictionary:
	return modal_ctrl.summary_model(loop, controller)


func _takeover_model() -> Dictionary:
	return modal_ctrl.takeover_model(loop, controller)


func _rescue_summary_rows(r: Dictionary) -> Array:
	return modal_ctrl.rescue_summary_rows(r)


func _sovereign_decree_model() -> Dictionary:
	return modal_ctrl.sovereign_decree_model(loop, controller)


func _demo_complete_model() -> Dictionary:
	return modal_ctrl.demo_complete_model(loop)


func _rescued_model() -> Dictionary:
	return modal_ctrl.rescued_model(loop, controller)


func _hearing_model() -> Dictionary:
	return modal_ctrl.hearing_model(loop, controller)


func _perks_model() -> Dictionary:
	return modal_ctrl.perks_model(loop, controller, onboarding, onboarding_ctrl)


func _layout_band(m: Dictionary, width: float, eyebrow: String, title: String, band: String, actions: Array) -> float:
	return modal_ctrl.layout_band(m, width, eyebrow, title, band, actions)


func _layout_footer(m: Dictionary, width: float, y: float, actions: Array) -> float:
	return modal_ctrl.layout_footer(m, width, y, actions)


func handle_resolution_mouse_event(event: InputEvent) -> bool:
	return modal_ctrl.handle_resolution_mouse_event(event, loop, controller, onboarding, onboarding_ctrl, is_inside_tree(), ui_time, motion_active(), settings.reduced_motion)


func handle_resolution_mouse_click(local_pos: Vector2) -> bool:
	return modal_ctrl.handle_resolution_mouse_click(local_pos, loop)


func _action_for_pad_glyph(pad_btn: String) -> String:
	return ModalController.action_for_pad_glyph(pad_btn)


func _refresh_resolution() -> void:
	modal_ctrl.refresh_resolution(loop, controller, onboarding, onboarding_ctrl, ui_time, motion_active(), settings.reduced_motion)


func _refresh_sleep() -> void:
	modal_ctrl.refresh_sleep(loop, controller)


func _refresh_settings() -> void:
	modal_ctrl.refresh_settings(settings_menu, settings, ui_time, motion_active(), settings.reduced_motion)


# --- Toasts: trading fills, rejected orders and GalNet alerts (delegated to HudChromeView) ---

var toasts: ToastTray:
	get:
		return chrome_view.toasts
	set(v):
		chrome_view.toasts = v
var _toast_rows: Array:
	get:
		return chrome_view.toast_rows
	set(v):
		chrome_view.toast_rows = v
const TOAST_RIGHT: float = HudChromeView.TOAST_RIGHT
const TOAST_TOP: float = HudChromeView.TOAST_TOP
const TOAST_MAX_W: float = HudChromeView.TOAST_MAX_W
const TOAST_GAP: float = HudChromeView.TOAST_GAP
const TOAST_BORDER: float = HudChromeView.TOAST_BORDER


func _build_toasts() -> void:
	chrome_view.build_toasts(hud_container, kit)
	if hud != null:
		if not hud.headline_emitted.is_connected(_on_headline_toast):
			hud.headline_emitted.connect(_on_headline_toast)
		if hud.gamepad_focus != null and not hud.gamepad_focus.order_rejected.is_connected(_on_rejected_toast):
			hud.gamepad_focus.order_rejected.connect(_on_rejected_toast)


func _on_headline_toast(item: Dictionary) -> void:
	chrome_view.on_headline_toast(item, hud)


func _on_rejected_toast(_reason: String, _payload: Dictionary) -> void:
	chrome_view.on_rejected_toast(hud)


static func _toast_kind_style(kind: String) -> Array:
	return HudChromeView.toast_kind_style(kind)


func _refresh_toasts() -> void:
	var anchor_top: float = HudChromeView.TOAST_TOP
	if fleet_panel != null and fleet_panel.visible:
		anchor_top = maxf(fleet_panel.position.y + fleet_panel.size.y + 6.0, HudLayout.CARD_RECT.position.y)
	chrome_view.refresh_toasts(_modal_has_focus(), settings.text_scale, settings.reduced_motion, anchor_top)


# --- Focus frames ---

var fleet_focus_frame: Panel = null

## One coloured frame per focusable zone, shown only on the zone the gamepad is in.
func _build_focus_frames() -> void:
	var specs: Array = [
		[GamepadFocus.Zone.TACTICAL_MAP, tactical_map_panel, "FocusFrameRust"],
		[GamepadFocus.Zone.ORDER_BOOK, sidebar_panel, "FocusFrameRust"],
		[GamepadFocus.Zone.TRADING_OVERLAY, market_modal, "FocusFrameRust"],
		[GamepadFocus.Zone.SYSTEM_BAR, header_panel, "FocusFrameOchre"],
	]
	for spec in specs:
		var host: Panel = spec[1]
		var frame := Panel.new()
		HudTheme.style_panel(frame, str(spec[2]))
		frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
		frame.position = Vector2.ZERO
		frame.size = host.size
		frame.visible = false
		host.add_child(frame)
		focus_frames[int(spec[0])] = frame
	if fleet_panel != null:
		fleet_focus_frame = Panel.new()
		HudTheme.style_panel(fleet_focus_frame, "FocusFrameRust")
		fleet_focus_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
		fleet_focus_frame.position = Vector2.ZERO
		fleet_focus_frame.size = fleet_panel.size
		fleet_focus_frame.visible = false
		fleet_panel.add_child(fleet_focus_frame)


## True while a full-screen modal (settings, collapse, Chapter 11, crisis, sleep banner) owns input.
func _modal_has_focus() -> bool:
	# From the models, not the panels' visibility: the ladder refreshes before the modals do.
	var sleeping: bool = loop != null and controller != null and loop.sleep_pause_active and controller.sim_clock.paused
	return (settings_menu != null and settings_menu.is_open) or (loop != null and loop.overlay_state != M0Loop.OVERLAY_NONE) or sleeping


var _focus_frames_dirty: bool = true
var _last_focus_zone: int = -2
var _last_focus_market_vis: bool = false
var _last_focus_market_size: Vector2 = Vector2.ZERO
var _last_focus_fleet_vis: bool = false
var _last_focus_fleet_size: Vector2 = Vector2.ZERO
var _focus_frames_update_count: int = 0

## Frames follow the gamepad zone; the trading overlay and fleet frames only show while they are up.
func _update_focus_frames() -> void:
	var zone: int = -1 if _modal_has_focus() else int(hud.gamepad_focus.current_zone)
	var mkt_vis: bool = market_modal != null and market_modal.visible
	var mkt_size: Vector2 = market_modal.size if market_modal != null else Vector2.ZERO
	var flt_vis: bool = fleet_panel != null and fleet_panel.visible
	var flt_size: Vector2 = fleet_panel.size if fleet_panel != null else Vector2.ZERO
	if not _focus_frames_dirty and zone == _last_focus_zone and mkt_vis == _last_focus_market_vis and mkt_size == _last_focus_market_size and flt_vis == _last_focus_fleet_vis and flt_size == _last_focus_fleet_size:
		return
	_focus_frames_dirty = false
	_last_focus_zone = zone
	_last_focus_market_vis = mkt_vis
	_last_focus_market_size = mkt_size
	_last_focus_fleet_vis = flt_vis
	_last_focus_fleet_size = flt_size
	_focus_frames_update_count += 1
	for z in focus_frames:
		var frame: Panel = focus_frames[z]
		var host: Control = frame.get_parent() as Control
		if frame.size != host.size:
			frame.size = host.size
		var vis: bool = int(z) == zone and (int(z) != GamepadFocus.Zone.TRADING_OVERLAY or mkt_vis) and (int(z) != GamepadFocus.Zone.TACTICAL_MAP or not flt_vis)
		if frame.visible != vis:
			frame.visible = vis
	if fleet_focus_frame != null and fleet_panel != null:
		if fleet_focus_frame.size != fleet_panel.size:
			fleet_focus_frame.size = fleet_panel.size
		var flt_frame_vis: bool = zone == GamepadFocus.Zone.TACTICAL_MAP and flt_vis
		if fleet_focus_frame.visible != flt_frame_vis:
			fleet_focus_frame.visible = flt_frame_vis



# --- The tactical map, drawn on the map panel (delegated to TacticalMapView) ---

const MAP_WAKE_WIDTH: float = TacticalMapView.MAP_WAKE_WIDTH
const MAP_WAKE_ACTIVE_WIDTH: float = TacticalMapView.MAP_WAKE_ACTIVE_WIDTH
const MAP_WAKE_SEGMENTS: int = TacticalMapView.MAP_WAKE_SEGMENTS
const ORBIT_PLANE_BANDS: Array = TacticalMapView.ORBIT_PLANE_BANDS
const ORBIT_PLANE_SEGMENTS: int = TacticalMapView.ORBIT_PLANE_SEGMENTS
const MAP_LABEL_LINE_GAP: float = TacticalMapView.MAP_LABEL_LINE_GAP

var _orbit_plane_polys: Array[PackedVector2Array]:
	get:
		return map_view._orbit_plane_polys
	set(v):
		map_view._orbit_plane_polys = v
var _orbit_plane_build_count: int:
	get:
		return map_view._orbit_plane_build_count
	set(v):
		map_view._orbit_plane_build_count = v
var _map_dirty: bool:
	get:
		return map_view.map_dirty
	set(v):
		map_view.map_dirty = v


func _map_point(model: Vector2) -> Vector2:
	return map_view.map_point(model)


func _map_center() -> Vector2:
	return map_view.map_center()


func _draw_orbit(radius: float, color: Color, body: Vector2, active: bool = false) -> void:
	map_view.draw_orbit(radius, color, body, active)


func _draw_wake(c: Vector2, radii: Vector2, color: Color, body: Vector2, active: bool) -> void:
	map_view.draw_wake(c, radii, color, body, active)


func _ensure_orbit_plane_cache() -> void:
	map_view.ensure_orbit_plane_cache(tactical_map)


func _draw_orbit_plane() -> void:
	map_view.draw_orbit_plane(tactical_map)


func _map_depth(p: Vector2) -> float:
	return map_view.map_depth(tactical_map, p)


func _draw_dashed_ring(center: Vector2, radius: float, color: Color, width: float, march_px: float = 0.0) -> void:
	map_view._draw_dashed_ring(center, radius, color, width, march_px)


func _map_label_offsets(discs: Dictionary, widths: Dictionary, font: Font, fs: int, placed: Array, texts: Dictionary = {}, short_texts: Dictionary = {}, failed: Array = [], wrapped: Dictionary = {}, docked: String = "") -> Dictionary:
	return map_view.map_label_offsets(discs, widths, font, fs, placed, ticker_panel, texts, short_texts, failed, wrapped, {}, docked)


static func _wrap_label_in_two(text: String) -> PackedStringArray:
	return TacticalMapView.wrap_label_in_two(text)


func _map_label_spots(wd: float, height: float, reach: int = 0, is_docked: bool = false) -> Array:
	return map_view.map_label_spots(wd, height, reach, is_docked)


func _map_label_bounds() -> Rect2:
	return map_view.map_label_bounds(ticker_panel)


func _map_label_fits(box: Rect2, own: String, discs: Dictionary, placed: Array, bounds: Rect2, docked: String = "") -> bool:
	return map_view.map_label_fits(box, own, discs, placed, bounds, docked)


func map_layout(round_num: int, site_tag: bool = true) -> Dictionary:
	return map_view.map_layout(round_num, controller, tactical_map, market_modal, fleet_panel, ticker_panel, settings.text_scale, site_tag)


func _map_state_sig(round_num: int) -> Array:
	return map_view.map_state_sig(round_num, controller, hud, market_modal, fleet_panel, ticker_panel, settings.text_scale)


func _refresh_map_layout() -> void:
	map_view.refresh_map_layout(controller, hud, tactical_map, market_modal, fleet_panel, ticker_panel, settings.text_scale, ring_march_px(), map_pulse_phase())


func _draw_map() -> void:
	var motion_on: bool = motion_active()
	map_view.draw_map(controller, loop, hud, tactical_map, market_modal, fleet_panel, ticker_panel, settings.text_scale, motion_on, ring_march_px(), map_pulse_phase(), map_beacon_radius(SolTacticalMap.STATION_NODE_RADIUS_PX + 14.0, 12.0), map_beacon_radius(14.0, 10.0))


func _draw_map_text(font: Font, at: Vector2, text: String, fs: int, color: Color) -> void:
	map_view.draw_map_text(font, at, text, fs, color)


func _free_tag_pos(hull: Vector2, w: float, font: Font, fs: int, discs: Dictionary, placed: Array) -> Variant:
	return map_view.free_tag_pos(hull, w, font, fs, discs, placed, ticker_panel)


func _draw_rival_fleets(layout: Dictionary) -> void:
	map_view.draw_rival_fleets(layout, settings.text_scale)


func _draw_player_ship(round_num: int, font: Font, discs: Dictionary, layout: Dictionary) -> void:
	map_view.draw_player_ship(round_num, controller, tactical_map, font, discs, layout, settings.text_scale, motion_active(), map_pulse_phase(), map_beacon_radius(14.0, 10.0))



# --- Refresh ---

func _refresh_readouts(from_process: bool = false) -> void:
	if wordmark_label == null or hud == null or loop == null:
		return
	if not from_process:
		_card_dirty = true
		_ladder_dirty = true
		_ticket_dirty = true
		_board_dirty = true
	_sync_station_ambient()
	_refresh_header()
	var overlay_none: bool = loop.overlay_state == M0Loop.OVERLAY_NONE
	market_modal.visible = hud.is_trading_overlay_open() and overlay_none
	var sleeping: bool = loop.sleep_pause_active and controller.sim_clock.paused
	fleet_panel.visible = loop.tab == M0Loop.Tab.FLEET and overlay_none and not market_modal.visible and not sleeping
	map_label.visible = not market_modal.visible and not fleet_panel.visible
	_refresh_map_status()
	_refresh_route_card()
	_refresh_ladder()
	_refresh_ticket()
	_refresh_card()
	_refresh_ticker()
	if market_modal.visible:
		_refresh_board()
	if fleet_panel.visible:
		_refresh_fleet()
	# A paused game wears a distinct warm-slate plate and rust-light contour (separate from FocusFrameOchre).
	var header_variation: String = "HeaderPanelPaused" if controller.sim_clock.paused else "HeaderPanel"
	if String(header_panel.theme_type_variation) != header_variation:
		HudTheme.style_panel(header_panel, header_variation)
	_refresh_paused_speed_chip()
	_refresh_resolution()
	_refresh_sleep()
	_refresh_settings()
	_dim.visible = resolution_modal.visible or settings_modal.visible or sleep_modal.visible
	_blocker.visible = _modal_has_focus()
	_refresh_toasts()
	_update_ladder_focus()
	_update_focus_frames()
	_apply_trade_flash()
	_apply_focus_boil()
	_update_scrollers()
	_refresh_map_layout()
	_cache_desktop_hit_rects()


var _last_paused_speed_sig: Array = []


## Highlights the header SPEED chip in OCHRE (with INK text >= 4.5:1) when paused and
## surfaces the live m0_pause keybind hint without raw unlocalized English literals.
func _refresh_paused_speed_chip() -> void:
	if chrome_view == null or chrome_view.hdr.is_empty() or controller == null or controller.sim_clock == null:
		return
	var paused: bool = controller.sim_clock.paused
	var hint: String = InputRemap.prompt_label(M0Loop.ACT_PAUSE) if paused else ""
	var sig: Array = [paused, hint, Loc.current(), settings.text_scale]
	var speed_chip: Dictionary = {}
	for c in (chrome_view.hdr.get("chips", []) as Array):
		if str(c.get("key", "")) == "SPEED":
			speed_chip = c
			break
	if speed_chip.is_empty():
		return
	var plate: HudKit.Plate = speed_chip["plate"] as HudKit.Plate
	var cap: Label = speed_chip["label"] as Label
	var val: Label = speed_chip["value"] as Label
	var base_cap: String = tr("HUD_CHIP_SPEED")
	var want_cap: String = ("%s [%s]" % [base_cap, hint]) if (paused and hint != "" and hint != "-") else base_cap
	if sig == _last_paused_speed_sig and cap != null and cap.text == want_cap:
		return
	_last_paused_speed_sig = sig
	var want_fill: Color = HudTheme.OCHRE if paused else Color(0, 0, 0, 0)
	if plate != null and plate.fill != want_fill:
		plate.fill = want_fill
		plate.queue_redraw()
	if cap != null:
		cap.add_theme_color_override("font_color", HudTheme.INK if paused else HudTheme.BONE_DIM)
		var max_w: float = maxf(0.0, cap.size.x)
		if max_w > 0.0:
			kit.fit_text(cap, want_cap, max_w)
			cap.autowrap_mode = TextServer.AUTOWRAP_OFF
		else:
			cap.text = want_cap
	if val != null:
		val.add_theme_color_override("font_color", HudTheme.INK if paused else HudTheme.BONE)


## One sidebar line for the accepted contract ("" when none).
func _contract_sidebar_line() -> String:
	var c: Dictionary = loop.open_contract()
	if c.is_empty():
		return ""
	return tr("SIDE_CONTRACT") % [int(c["qty"]), Loc.commodity(str(c["commodity"])), int(c["due_round"])]


## Why the run ended, from RunController.end_reason ("collapse", "bankruptcy", "manual").
static func _cause_text(reason: String) -> String:
	return ModalController.cause_text(reason)

