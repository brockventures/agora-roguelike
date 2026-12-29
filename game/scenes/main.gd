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

## The component kit; every HUD text node is a Label it made and registered, built in
## _build_readouts (a scene instantiated outside the tree, as the unit tests do, never
## creates them).
var kit: HudKit = HudKit.new()
var wordmark_label: Label = null
var ticker_labels: Array[Label] = []
var ticker_chips: Array = []
## Per row, the plate that hides the not-yet-wiped part of a fresh line.
var ticker_wipes: Array = []
var map_label: Label = null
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
var sleep_modal: Panel = null
var sleep_label: Label = null
## How many times audio has been re-armed after a wake (read by tests).
var audio_rearm_count: int = 0

## The Market tab's quote board (a paper panel over the map).
var market_modal: Panel = null
var resolution_modal: Panel = null
## Body text of the Chapter 11 / crisis / contract modals.
var resolution_label: Label = null
var sfx_players: Array[AudioStreamPlayer] = []
var drone_player: AudioStreamPlayer = null
var market_highlight: ColorRect = null
## Focus bars (rows) and zone frames, built in _build_readouts.
var sidebar_focus_bar: ColorRect = null
var resolution_focus_bar: ColorRect = null
var focus_frames: Dictionary = {}
## Per-voice bookkeeping for stealing: play order and whether it carries a priority sound.
var _voice_order: Array[int] = []
var _voice_priority: Array[bool] = []
var _voice_counter: int = 0

## Fixed seed for tests and replays: start_new_run() with no argument uses it, so
## headless callers stay deterministic. A real new game does NOT: _ready() asks
## initial_run_seed() instead (D10).
const DEFAULT_RUN_SEED: int = 84
## Environment override for the first run's seed (reproducible manual play).
const RUN_SEED_ENV: String = "AGORA_RUN_SEED"
## Voices for routine UI feedback. PRIORITY_VOICES more are reserved for alarms and
## market bells, which may also steal the oldest routine voice if all are busy.
const SFX_POLYPHONY: int = 4
const PRIORITY_VOICES: int = 2

var is_initialized: bool = false

## Accessibility (#37): text scale, palette, bindings, language. Persisted next to
## the profile once enable_persistence() runs; headless runs never write them.
var settings: AccessibilitySettings = AccessibilitySettings.new()
var settings_menu: SettingsMenu = null
var settings_modal: Panel = null
var settings_view: SettingsView = null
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
const MAP_FONT_SIZE: int = 14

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
var _onb_hold: String = ""
var _onb_shown: Dictionary = {}
const ROUND_PULSE_DURATION: float = 0.35
const CRT_FLICKER_UPDATE_INTERVAL: float = 1.0 / 30.0
var round_pulse_timer: float = 0.0
var round_pulse_count: int = 0
var _pulse_ctrl: RunController = null
var _last_pulse_round: int = -1
var _onb_ctrl: RunController = null
var _crt_flicker_time: float = 0.0
var _crt_flicker_accum: float = 0.0
var _last_ambient_dock: String = "__init__"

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
	if round_pulse_timer > 0.0 and not SimClock.is_wake_delta(delta):
		round_pulse_timer = maxf(0.0, round_pulse_timer - maxf(0.0, delta))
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
	if handle_input(event):
		get_viewport().set_input_as_handled()


## Routes an InputEvent to the game loop (m0_* InputMap actions). True if consumed.
func handle_input(event: InputEvent) -> bool:
	if settings_menu != null:
		if settings_menu.is_open:
			if event is InputEventMouseButton and event.is_pressed() and settings_view != null:
				if settings_view.handle_mouse_event(event):
					return true
			return settings_menu.handle_event(event)
		if InputMap.has_action(InputRemap.ACT_SETTINGS) and event.is_action_pressed(InputRemap.ACT_SETTINGS) and not event.is_echo():
			if loop != null:
				loop._held.clear()
			if hud != null and hud.gamepad_focus != null:
				hud.gamepad_focus.end_qty_hold()
			settings_menu.open()
			return true
	if resolution_modal != null and resolution_modal.visible and event is InputEventMouseButton and event.is_pressed():
		if handle_resolution_mouse_event(event):
			return true
	if fleet_panel != null and fleet_panel.visible and not _modal_has_focus() and _onb_hold == "" and event is InputEventMouseButton and event.is_pressed():
		if handle_fleet_mouse_event(event):
			return true
	if event is InputEventMouseButton and event.is_pressed() and handle_route_card_mouse_event(event):
		return true
	if _onb_hold != "":
		_onb_update()  # a modal or Start since the last frame has already ended the hold
		if _onb_hold != "" and event.is_action_pressed(M0Loop.ACT_SUBMIT) and not event.is_echo():
			# The confirm press ends the hold and goes no further: M0Loop never sees it, so it
			# cannot submit an order or depart.
			_onb_hold = ""
			return true
	return loop != null and loop.handle_input(event)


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


func _mark_ui_dirty(_a: Variant = null, _b: Variant = null, _c: Variant = null) -> void:
	_card_dirty = true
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


# --- Audio (headless-safe: players are only driven while inside the tree) ---

func _setup_audio() -> void:
	if tactile_audio == null or not sfx_players.is_empty():
		return
	for i in SFX_POLYPHONY + PRIORITY_VOICES:
		var p := AudioStreamPlayer.new()
		p.name = "Sfx%d" % i
		add_child(p)
		sfx_players.append(p)
		_voice_order.append(0)
		_voice_priority.append(false)
	drone_player = AudioStreamPlayer.new()
	drone_player.name = "Drone"
	drone_player.stream = tactile_audio.get_or_generate_waveform(TactileAudio.DRONE_TENSION)
	drone_player.bus = _bus_or_master(TactileAudio.BUS_AMBIENT)
	add_child(drone_player)
	tactile_audio.sound_played.connect(_on_sound_played)
	tactile_audio.bus_volume_changed.connect(_on_bus_volume_changed)
	tactile_audio.bus_mute_changed.connect(_on_bus_mute_changed)
	sync_audio_buses()
	tactile_audio.tension_level_changed.connect(_on_tension_changed)
	tactile_audio.station_ambient_changed.connect(_on_station_ambient_changed)
	_sync_station_ambient(true)
	if is_inside_tree() and not drone_player.playing:
		drone_player.play()


func _on_woke_from_sleep(_source: String) -> void:
	rearm_audio()


## Wake recovery: stop every player (flushing stale buffers and any stuck tone) and
## restart the drone so the audio server gets fresh streams.
func rearm_audio() -> void:
	audio_rearm_count += 1
	for p in sfx_players:
		p.stop()
	for i in _voice_order.size():
		_voice_order[i] = 0
		_voice_priority[i] = false
	if drone_player != null:
		drone_player.stop()
		_apply_drone(_current_ambient_volume_db())
		if is_inside_tree():
			drone_player.play()


func _bus_or_master(bus_name: String) -> String:
	return bus_name if AudioServer.get_bus_index(bus_name) >= 0 else "Master"


## Pushes the model's volumes and mutes onto the AudioServer buses declared in
## res://default_bus_layout.tres. Players then play at their dB offset only; the
## bus carries the volume. Buses missing from the layout are skipped.
func sync_audio_buses() -> void:
	if tactile_audio == null:
		return
	for bus_name in TactileAudio.ALL_BUSES:
		_on_bus_volume_changed(bus_name, tactile_audio.get_bus_volume(bus_name))
		_on_bus_mute_changed(bus_name, tactile_audio.is_bus_muted(bus_name))


func _on_bus_volume_changed(bus_name: String, volume: float) -> void:
	var idx: int = AudioServer.get_bus_index(bus_name)
	if idx >= 0:
		AudioServer.set_bus_volume_db(idx, linear_to_db(maxf(0.0001, volume)))


func _on_bus_mute_changed(bus_name: String, muted: bool) -> void:
	var idx: int = AudioServer.get_bus_index(bus_name)
	if idx >= 0:
		AudioServer.set_bus_mute(idx, muted)


## Chooses the sfx voice for a sound, or -1 to drop it. Routine sounds use only the
## first SFX_POLYPHONY voices and are dropped when those are busy. Priority sounds
## (alarms, market bells) may use any free voice, else steal the oldest routine
## voice, else the oldest voice of all.
func pick_sfx_voice(priority: bool) -> int:
	var busy: Array[bool] = []
	for p in sfx_players:
		busy.append(p.playing)
	return choose_sfx_voice(priority, busy)


## Pure voice choice over a busy mask (index per voice); see pick_sfx_voice.
func choose_sfx_voice(priority: bool, busy: Array[bool]) -> int:
	var routine_count: int = mini(SFX_POLYPHONY, busy.size())
	var limit: int = busy.size() if priority else routine_count
	for i in limit:
		if not busy[i]:
			return i
	if not priority:
		return -1
	var best: int = -1
	for i in busy.size():
		if not _voice_priority[i] and (best == -1 or _voice_order[i] < _voice_order[best]):
			best = i
	if best == -1:
		for i in busy.size():
			if best == -1 or _voice_order[i] < _voice_order[best]:
				best = i
	return best


func should_route_to_sfx(sound_id: String) -> bool:
	return sound_id != TactileAudio.DRONE_TENSION and not TactileAudio.STATION_AMBIENT_SOUNDS.has(sound_id)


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
			if epoch != audio_rearm_count or not is_inside_tree():
				return
			_play_sfx_now(priority, stream, bus_target, play_db, pitch)
		)
		return
	_play_sfx_now(priority, stream, bus_target, play_db, pitch)


func _play_sfx_now(priority: bool, stream: AudioStreamWAV, bus_target: String, play_db: float, pitch: float) -> void:
	var v: int = pick_sfx_voice(priority)
	if v < 0:
		return
	var p: AudioStreamPlayer = sfx_players[v]
	p.stream = stream
	p.bus = bus_target
	p.volume_db = play_db
	p.pitch_scale = pitch
	p.play()
	_voice_counter += 1
	_voice_order[v] = _voice_counter
	_voice_priority[v] = priority


func _on_tension_changed(_stage: int, _freq: float) -> void:
	_apply_drone(_current_ambient_volume_db())


func _on_station_ambient_changed(_station_id: String, profile: Dictionary) -> void:
	if drone_player == null or tactile_audio == null:
		return
	var sid: String = str(profile.get("sound_id", TactileAudio.DRONE_TENSION))
	if not TactileAudio.STATION_AMBIENT_SOUNDS.has(sid) and sid != TactileAudio.DRONE_TENSION:
		return
	var next_stream: AudioStreamWAV = tactile_audio.get_or_generate_waveform(sid)
	var stream_changed: bool = drone_player.stream != next_stream
	drone_player.stream = next_stream
	_apply_drone(tactile_audio.current_drone_volume_db + float(profile.get("volume_offset_db", 0.0)))
	if is_inside_tree() and (stream_changed or not drone_player.playing):
		drone_player.play()


func _current_ambient_volume_db() -> float:
	if tactile_audio == null:
		return 0.0
	var base_db: float = tactile_audio.current_drone_volume_db
	if controller == null or controller.is_in_transit() or controller.docked_at == "":
		return base_db
	var prof: Dictionary = TactileAudio.STATION_AMBIENT_PROFILES.get(tactile_audio.current_station_ambient, {})
	return base_db + float(prof.get("volume_offset_db", 0.0))


func _sync_station_ambient(force: bool = false) -> void:
	if tactile_audio == null:
		return
	var dock: String = ""
	if controller != null and not controller.is_in_transit():
		dock = controller.docked_at.strip_edges().to_lower()
	if not force and dock == _last_ambient_dock:
		return
	_last_ambient_dock = dock
	if dock != "" and TactileAudio.STATION_AMBIENT_PROFILES.has(dock):
		tactile_audio.set_station_ambient(dock)
	elif drone_player != null:
		# Undocked / in transit: clear station-specific pad back to the neutral tension drone.
		var fallback: AudioStreamWAV = tactile_audio.get_or_generate_waveform(TactileAudio.DRONE_TENSION)
		var stream_changed: bool = drone_player.stream != fallback
		drone_player.stream = fallback
		_apply_drone(tactile_audio.current_drone_volume_db)
		if is_inside_tree() and (stream_changed or not drone_player.playing):
			drone_player.play()


## Drone pitch follows the Doomsday stage frequency, volume its loudness curve.
func _apply_drone(volume_db: float) -> void:
	if drone_player == null:
		return
	drone_player.pitch_scale = tactile_audio.get_drone_pitch_scale()
	drone_player.volume_db = volume_db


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
## Ticker row wipes: headline seq -> ui_time it first showed. A line seen on the very first
## refresh counts as old; later ones wipe in.
var _wipe_born: Dictionary = {}
var _wipe_primed: bool = false
## Single active focus bar receiving HudMotion.boil_offset() in live 12 fps mode.
var _active_focus_bar: ColorRect = null
## Stepped modal drop tracking (ag-drop): ui_time when the modal opened (-1 when settled).
var _res_drop_born: float = -1.0
var _res_base_pos: Vector2 = Vector2.ZERO
var _res_was_visible: bool = false
var _settings_drop_born: float = -1.0
var _settings_base_pos: Vector2 = Vector2.ZERO
var _settings_was_visible: bool = false
## Quantized 3-step trade fill flash on the order ticket.
var _trade_flash_born: float = -1.0
var _trade_flash_side: String = ""
var _last_trade_flash_alpha: float = 0.0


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
	if not motion_active() or not _wipe_born.has(seq):
		return 1.0
	var drawings: int = HudMotion.step_index(ui_time - float(_wipe_born[seq]), MOTION_FPS)
	return clampf(float(drawings) / float(WIPE_DRAWINGS), 0.0, 1.0)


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
	if not motion_active() or born_t < 0.0:
		return 0.0
	return HudMotion.drop_step_offset(ui_time - born_t, HudMotion.DROP_DURATION_S, HudMotion.DROP_PX, settings.reduced_motion)


func _apply_modal_drop(panel: Panel, base_pos: Vector2, born_t: float) -> bool:
	if panel == null or not panel.visible:
		return false
	var off_y: float = modal_drop_offset(born_t)
	var want := base_pos + Vector2(0.0, off_y)
	if panel.position != want:
		panel.position = want
	return born_t >= 0.0 and (not motion_active() or ui_time - born_t >= HudMotion.DROP_DURATION_S)


func _on_trade_order_executed(payload: Dictionary) -> void:
	trigger_trade_flash(str(payload.get("side", "")))


## Starts a 3-drawing quantized fill flash on the order ticket (no-op when settled or reduced_motion).
func trigger_trade_flash(side: String = "") -> void:
	_trade_flash_side = side.to_upper()
	_trade_flash_born = ui_time if motion_active() else -1.0
	_apply_trade_flash()


## Quantized 3-step alpha in [0.0, 1.0] for the active trade fill flash.
func trade_flash_alpha() -> float:
	if not motion_active() or _trade_flash_born < 0.0:
		return 0.0
	return HudMotion.flash_alpha(ui_time - _trade_flash_born, HudMotion.FLASH_DURATION_S, settings.reduced_motion)


func _apply_trade_flash() -> void:
	if ticket_panel == null or not _ticket.has("flash"):
		return
	var flash_rect: ColorRect = _ticket["flash"]
	var a: float = trade_flash_alpha()
	if _trade_flash_born >= 0.0 and (not motion_active() or ui_time - _trade_flash_born >= HudMotion.FLASH_DURATION_S):
		_trade_flash_born = -1.0
		a = 0.0
	if is_equal_approx(a, _last_trade_flash_alpha) and flash_rect.visible == (a > 0.0):
		return
	_last_trade_flash_alpha = a
	flash_rect.visible = a > 0.0
	if flash_rect.visible:
		var base_col: Color = HudTheme.TEAL if _trade_flash_side == "BUY" else HudTheme.OCHRE
		flash_rect.position = Vector2(HudLayout.BORDER, HudLayout.BORDER)
		flash_rect.size = ticket_panel.size - Vector2(2.0 * HudLayout.BORDER, 2.0 * HudLayout.BORDER)
		flash_rect.color = Color(base_col.r, base_col.g, base_col.b, a * 0.35)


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


# --- First-hour tutorial wiring (#36, docs/design/onboarding.md sections 4, 5, 8) ---

## Builds the tutorial model and wires it to the signals that already fire. Called by
## enable_persistence(), so only a real (persisting) game has one; a test builds it explicitly.
## Everything here reads; nothing writes the sim, the clock, a draw stream or a save.
func enable_onboarding(model: Onboarding = null) -> Onboarding:
	if onboarding != null:
		return onboarding
	onboarding = model if model != null else Onboarding.new(settings)
	settings_menu.onboarding = onboarding
	_onb_hold = ""
	_onb_shown.clear()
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


## After a saved run is loaded: recompute the active beat from live state (the current tab,
## fills, cargo, the route card). A load resumes mid-beat, and the beat that is active now
## counts as already shown, so a load never raises a hold (design section 5).
func _onb_resume() -> void:
	if onboarding == null:
		return
	_onb_hold = ""
	_onb_sync_context()
	if onboarding.active_id() != "":
		_onb_shown[onboarding.active_id()] = true


## (Re)connects the RunController signals; the controller is replaced on a new run or a load.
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


func _onb_event(type: String, extra: Dictionary = {}) -> void:
	if onboarding == null:
		return
	var e: Dictionary = extra.duplicate()
	e["type"] = type
	# Events are folded against the HUD as it is right now. The fill count is left to the model
	# while it folds an order (it counts that fill itself), then resynced from the loop.
	_onb_sync_context(type == "order_executed")
	onboarding.handle(e)
	_onb_sync_context()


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
	_last_pulse_round = -1
	if _pulse_ctrl != null and not _pulse_ctrl.round_advanced.is_connected(trigger_round_pulse):
		_pulse_ctrl.round_advanced.connect(trigger_round_pulse)


func trigger_round_pulse(round_num: int = 0) -> void:
	if round_num > 0 and round_num == _last_pulse_round:
		return
	if round_num > 0:
		_last_pulse_round = round_num
	round_pulse_count += 1
	round_pulse_timer = 0.0 if settings.reduced_motion else ROUND_PULSE_DURATION
	if tactile_audio != null:
		tactile_audio.play_sfx(TactileAudio.ROUND_PULSE)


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
	if onboarding != null and controller != null and controller.profile != null:
		_onb_sync_context()
		var lifted: int = onboarding.apply_first_run_severance_lift(controller.profile, controller.severance_award)
		if lifted > 0:
			save_all()
	_onb_event("run_ended")


func _onb_on_corp_ended(summary: Dictionary) -> void:
	if str(summary.get("reason", "")) == "sovereign_buyout":
		_onb_on_run_ended()


## A corridor raid or hazard is the lane's own GalNet headline (GalnetFeed.post_corridor_headline).
func _onb_on_headline(item: Dictionary) -> void:
	var key: String = str(item.get("key", ""))
	if ["HL_RAID_PAID", "HL_RAID_TAKEN", "HL_RAID_SPARED"].has(key):
		_onb_event("corridor_raid")
	elif ["HL_CORRIDOR_DELAY", "HL_CORRIDOR_LOSS", "HL_CORRIDOR_HELD"].has(key):
		_onb_event("corridor_hazard")


func _onb_on_overlay_changed(_state: String) -> void:
	_onb_update()


func _onb_on_phase_changed(phase: String) -> void:
	_onb_event("perk_screen_opened" if phase == M0Loop.PHASE_PERKS else "perk_screen_closed")


## What the HUD can show right now, read from values it already computes.
func _onb_sync_context(skip_fills: bool = false) -> void:
	if onboarding == null or loop == null or controller == null:
		return
	var ctx: Dictionary = {
		"tab": loop.tab_name(),
		"hold_empty": controller.get_total_cargo() <= 0,
		"route_card": market_modal != null and not _route_card_plan().is_empty(),
		"in_transit": controller.is_in_transit(),
	}
	if not skip_fills:
		ctx["fills"] = loop.total_fills
	var run_num: int = controller.corp_number
	if controller.profile != null:
		run_num = maxi(run_num, controller.profile.runs_completed + 1)
	onboarding.set_run_number(run_num)
	onboarding.set_context(ctx)


## Once a frame (and on overlay changes): refresh the context, end a hold that no longer
## applies, and raise the hold for a beat that is showing its row for the first time.
func _onb_update() -> void:
	if onboarding == null or loop == null or controller == null:
		return
	_onb_sync_context()
	var active: String = onboarding.active_id()
	var clock_paused: bool = controller.sim_clock.paused
	if _onb_hold != "" and (active != _onb_hold or loop.overlay_state != M0Loop.OVERLAY_NONE or clock_paused):
		_onb_hold = ""  # done by the player, a modal opened, or Start paused the clock
	if active == "" or _onb_shown.has(active) or _modal_has_focus():
		return  # a beat waits for the modal to close; it is not "shown" until then
	_onb_shown[active] = true
	if onboarding.holds_now() and not clock_paused:
		_onb_hold = active


## True while a tutorial hold is freezing the sim.
func is_onboarding_held() -> bool:
	return _onb_hold != ""


## The active beat as desk-notes entries: the chip, the A: CONTINUE line while held, the beat's
## action headline, its detail lines and the permanent opt-out hint. Hidden while a modal owns
## the screen, and after the tutorial has nothing to say. Stored as keys, rendered here, so a
## language swap re-translates a live row.
func _onb_notes() -> Array:
	var out: Array = []
	if onboarding == null or _modal_has_focus():
		return out
	var b: Dictionary = onboarding.active_beat()
	if b.is_empty():
		return out
	var held: bool = _onb_hold != ""
	var chip: String
	if str(b["kind"]) == Onboarding.KIND_CORE:
		chip = tr("ONB_CHIP_HELD" if held else "ONB_CHIP") % [int(b["index"]) + 1, _onb_core_count()]
	else:
		chip = tr("ONB_CHIP_NOTE_HELD" if held else "ONB_CHIP_NOTE")
	out.append({"kind": "chip", "text": chip, "bg": HudTheme.TEAL_DARK, "fg": HudTheme.BONE})
	if held:
		out.append({"kind": "line", "text": tr("ONB_CONTINUE"), "color": HudTheme.INK})
	out.append({"kind": "line", "text": _onb_text(str(b["title_key"])), "color": HudTheme.INK})
	for k in b["line_keys"]:
		out.append({"kind": "line", "text": _onb_text(str(k)), "color": HudTheme.INK})
	out.append({"kind": "line", "text": tr("ONB_HINT"), "color": HudTheme.TEAL_DARK})
	return out


## A beat string by key. The few that carry a number take it from values the HUD already shows.
func _onb_text(key: String) -> String:
	match key:
		"ONB_CH11_2":
			return tr(key) % (controller.profile.severance_points if controller != null else 0)
		"ONB_PERKS_1":
			return tr(key) % _onb_cheapest_perk()
	return tr(key)


## The lowest price on the perk screen (the rows the modal already lists), 0 with none.
func _onb_cheapest_perk() -> int:
	var best: int = 0
	if loop == null:
		return best
	for row in loop.perk_rows():
		var cost: int = int((row as Dictionary)["cost"])
		best = cost if best == 0 else mini(best, cost)
	return best


func _onb_core_count() -> int:
	var n: int = 0
	for b in onboarding.beats:
		if str((b as Dictionary)["kind"]) == Onboarding.KIND_CORE:
			n += 1
	return n


## Interactive 3-step first-run flight checklist rows (#194), empty once completed or on Run 2+.
func get_flight_checklist_notes() -> Array:
	var out: Array = []
	if onboarding == null or _modal_has_focus() or not onboarding.is_checklist_active():
		return out
	var st: Dictionary = onboarding.checklist_state()
	out.append({"kind": "chip", "text": tr("ONB_CHK_CHIP") % [int(st["completed_count"]), int(st["total_steps"])], "bg": HudTheme.TEAL_DARK, "fg": HudTheme.BONE})
	for step in st["steps"]:
		var sd: Dictionary = step as Dictionary
		var tpl: String = tr("ONB_CHK_DONE" if bool(sd["done"]) else "ONB_CHK_TODO")
		out.append({"kind": "line", "text": tpl % [int(sd["step"]), tr(str(sd["title_key"]))], "color": HudTheme.TEAL_DARK if bool(sd["done"]) else HudTheme.INK})
	return out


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
	var s: String = var_to_str(value)
	if _sig.get(key, "") == s:
		return false
	_sig[key] = s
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
	var clip := Control.new()
	clip.name = name
	clip.clip_contents = true
	clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(clip)
	var content := Control.new()
	content.name = name + "Content"
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip.add_child(content)
	var view: Dictionary = {"clip": clip, "content": content}
	_scrollers.append(view)
	return view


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
	var out: PackedStringArray = []
	_collect_text(root, out)
	return "\n".join(out)


func _collect_text(n: Node, out: PackedStringArray) -> void:
	for c in n.get_children():
		if c is CanvasItem and not (c as CanvasItem).visible:
			continue
		if c is Label and (c as Label).text != "":
			out.append((c as Label).text)
		_collect_text(c, out)


## Whether a registry label is on screen: it and every ancestor up to the HUD container visible.
func label_shown(l: Label) -> bool:
	var n: Node = l
	while n != null and n != hud_container:
		if n is CanvasItem and not (n as CanvasItem).visible:
			return false
		n = n.get_parent()
	return true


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
	var p := Panel.new()
	p.name = name
	HudTheme.style_panel(p, variation)
	p.position = rect.position
	p.size = rect.size
	return p


# --- Header: wordmark, paper tabs, stacked stat chips ---

var _hdr: Dictionary = {}

func _build_header() -> void:
	var p: Panel = header_panel
	wordmark_label = kit.label(p, "Wordmark", HudTheme.ROLE_TITLE, 22, HudTheme.OCHRE)
	wordmark_label.text = tr("HUD_TITLE")
	_hdr["rule"] = kit.plate(p, Rect2(0, 0, 3, 56), HudTheme.INK)
	_hdr["lb"] = kit.label(p, "PadLB", HudTheme.ROLE_LABEL, 12, HudTheme.BONE_DIM, HORIZONTAL_ALIGNMENT_CENTER)
	_hdr["rb"] = kit.label(p, "PadRB", HudTheme.ROLE_LABEL, 12, HudTheme.BONE_DIM, HORIZONTAL_ALIGNMENT_CENTER)
	var tabs: Array = []
	for i in M0Loop.TAB_NAMES.size():
		var plate: HudKit.Plate = kit.plate(p, Rect2(), HudTheme.PAPER, HudTheme.INK, 3.0)
		var patch: HudKit.Plate = kit.plate(p, Rect2(), HudTheme.PAPER)
		var l: Label = kit.label(p, "Tab%d" % i, HudTheme.ROLE_LABEL, 14, HudTheme.BONE, HORIZONTAL_ALIGNMENT_CENTER)
		tabs.append({"plate": plate, "patch": patch, "label": l})
	_hdr["tabs"] = tabs
	_hdr["view"] = kit.pad_glyph(p, "PadView", tr("HUD_PAD_VIEW"), tr("HUD_PROMPT_MENU"), HudTheme.BONE_DIM)
	var chips: Array = []
	for key in ["CREDITS", "DEBT", "SPEED", "DOOMSDAY"]:
		var plate: HudKit.Plate = kit.plate(p, Rect2(), Color(0, 0, 0, 0))
		var edge: HudKit.Plate = kit.plate(p, Rect2(), HudTheme.INK)
		var cap: Label = kit.label(p, "Chip%sLabel" % key, HudTheme.ROLE_LABEL, 12, HudTheme.BONE_DIM)
		var val: Label = kit.label(p, "Chip%sValue" % key, HudTheme.ROLE_READOUT, 20, HudTheme.BONE)
		chips.append({"key": key, "plate": plate, "edge": edge, "label": cap, "value": val})
	_hdr["chips"] = chips


func _refresh_header() -> void:
	var h: Dictionary = hud.get_header_telemetry()
	var secs: int = int(h["ticks_remaining"]) / DoomsdayClock.DEFAULT_TICKS_PER_SECOND
	var stage: String = str(h["stage_name"])
	var texts: Array = [
		[tr("HUD_CHIP_CREDITS"), Loc.group_digits(int(h["cr"]))],
		[tr("HUD_CHIP_DEBT"), Loc.group_digits(int(h["total_debt"]))],
		[tr("HUD_CHIP_SPEED"), tr("ONB_HELD") if _onb_hold != "" else str(h["speed_label"])],
		[tr("HUD_CHIP_DOOMSDAY") % Loc.stage(stage), "%d:%02d" % [secs / 60, secs % 60] + (" " + tr("HUD_CLOCK_SPEED") % loop.rescue_clock_pct() if loop.rescue_clock_pct() < 100 else "")],
	]
	var tab_names: Array = []
	for i in M0Loop.TAB_NAMES.size():
		tab_names.append(Loc.tab(i))
	var pulsing: bool = round_pulse_timer > 0.0 and not settings.reduced_motion
	if not _changed("header", [texts, tab_names, int(loop.tab), stage != "NORMAL", pulsing, Loc.current()]):
		return
	wordmark_label.text = tr("HUD_TITLE")
	var chips: Array = _hdr["chips"]
	var dd_chip: Dictionary = {}
	for i in chips.size():
		var c: Dictionary = chips[i]
		(c["label"] as Label).text = texts[i][0]
		(c["value"] as Label).text = texts[i][1]
		if str(c["key"]) == "DOOMSDAY":
			dd_chip = c
	var alarm: bool = stage != "NORMAL"
	if not dd_chip.is_empty():
		(dd_chip["label"] as Label).add_theme_color_override("font_color", HudTheme.BONE if alarm else HudTheme.BONE_DIM)
		var dd: HudKit.Plate = dd_chip["plate"]
		dd.fill = HudTheme.RUST_DARK if alarm else (HudTheme.TEAL_DARK if pulsing else Color(0, 0, 0, 0))
		dd.cut = HudTheme.RUST if alarm else (HudTheme.OCHRE if pulsing else Color(0, 0, 0, 0))
		dd.cut_size = 48.0
	_layout_header(tab_names)


func _layout_header(tab_names: Array) -> void:
	# Natural chip widths first: when they cannot share the bar with the tabs, the lowest
	# priority furniture goes (the menu prompt, then the wordmark) before any chip narrows.
	var chips: Array = _hdr["chips"]
	var nat: Array = []
	var total: float = 0.0
	for c in chips:
		var cl: Label = c["label"]
		var cv: Label = c["value"]
		var w: float = maxf(kit.natural_width(cl, cl.text), kit.natural_width(cv, cv.text)) + 32.0
		nat.append(w)
		total += w
	var wl: float = kit.text_width(wordmark_label, wordmark_label.text)
	var lh: float = HudKit.line_height(wordmark_label)
	var lb: Label = _hdr["lb"]
	var rb: Label = _hdr["rb"]
	lb.text = tr("HUD_PAD_LB")
	rb.text = tr("HUD_PAD_RB")
	var tab_h: float = 40.0
	var padw: float = HudKit.text_width(lb, lb.text) + 12.0
	var tabs_w: float = 2.0 * (padw + 2.0) + 14.0
	for i in M0Loop.TAB_NAMES.size():
		var tl: Label = (_hdr["tabs"] as Array)[i]["label"]
		tabs_w += HudKit.text_width(tl, tab_names[i]) + 28.0 + 2.0
	var view: Control = _hdr["view"]
	kit.set_pad_glyph(view, tr("HUD_PAD_VIEW"), tr("HUD_PROMPT_MENU"), HudTheme.BONE_DIM)
	var show_mark: bool = true
	var show_view: bool = true
	var view_compact: bool = false
	var start: float = 20.0 + wl + 20.0 + 3.0 + 12.0
	var min_chips: float = 0.0
	for k in chips.size():
		var cl_m: Label = chips[k]["label"]
		var cv_m: Label = chips[k]["value"]
		min_chips += maxf(kit.narrowest_width(cl_m, cl_m.text), kit.narrowest_width(cv_m, cv_m.text)) + 16.0
	# Preserve the functional (VIEW) Menu prompt ahead of the decorative wordmark.
	if start + tabs_w + 16.0 + view.size.x + 16.0 + total > 1276.0:
		show_mark = false
		start = 20.0
	if start + tabs_w + 16.0 + view.size.x + 16.0 + min_chips > 1276.0:
		view_compact = true
		kit.set_pad_glyph(view, tr("HUD_PAD_VIEW"), "", HudTheme.BONE_DIM)
	if start + tabs_w + 16.0 + view.size.x + 16.0 + min_chips > 1276.0:
		show_view = false
	if not view_compact:
		kit.set_pad_glyph(view, tr("HUD_PAD_VIEW"), tr("HUD_PROMPT_MENU"), HudTheme.BONE_DIM)
	wordmark_label.visible = show_mark
	(_hdr["rule"] as CanvasItem).visible = show_mark
	view.visible = show_view
	wordmark_label.position = Vector2(20.0, 4.0 + (56.0 - lh) * 0.5)
	wordmark_label.size = Vector2(wl + 2.0, lh)
	var rule: HudKit.Plate = _hdr["rule"]
	rule.position = Vector2(20.0 + wl + 20.0, 4.0)
	var x: float = start
	lb.position = Vector2(x, 64.0 - tab_h + 3.0)
	lb.size = Vector2(padw, tab_h - 10.0)
	x += padw + 2.0
	var tabs: Array = _hdr["tabs"]
	for i in tabs.size():
		var t: Dictionary = tabs[i]
		var l: Label = t["label"]
		l.text = tab_names[i]
		var w: float = HudKit.text_width(l, l.text) + 28.0
		var selected: bool = i == int(loop.tab)
		var plate: HudKit.Plate = t["plate"]
		var patch: HudKit.Plate = t["patch"]
		plate.visible = selected
		patch.visible = selected
		plate.position = Vector2(x, 64.0 - tab_h)
		plate.size = Vector2(w, tab_h)
		patch.position = Vector2(x + 3.0, 56.0)
		patch.size = Vector2(w - 6.0, 8.0)
		plate.queue_redraw()
		patch.queue_redraw()
		l.add_theme_color_override("font_color", HudTheme.INK if selected else HudTheme.BONE)
		l.position = Vector2(x, 64.0 - tab_h + 3.0)
		l.size = Vector2(w, tab_h - 10.0)
		x += w + 2.0
	rb.position = Vector2(x, 64.0 - tab_h + 3.0)
	rb.size = Vector2(padw, tab_h - 10.0)
	x += padw + 16.0
	view.position = Vector2(x, 4.0 + (56.0 - view.size.y) * 0.5)
	var free_from: float = x + (view.size.x if show_view else 0.0) + 16.0
	# Chips fill from the right edge. When they would meet the tabs they give up padding first
	# (16 px a side down to 8), then narrow on the width axis, each by its own slack: a cell never
	# gets less than its text needs at the narrowest width axis, so no cell wraps or clips.
	var budget: float = 1276.0 - free_from
	var widths: Array = _header_chip_widths(chips, nat, total, budget)
	var right: float = 1276.0
	for k in range(chips.size() - 1, -1, -1):
		var c: Dictionary = chips[k]
		var cl: Label = c["label"]
		var cv: Label = c["value"]
		var w: float = float(widths[k][0])
		var pad: float = float(widths[k][1])
		kit.fit_text(cl, cl.text, w - 2.0 * pad)
		kit.fit_text(cv, cv.text, w - 2.0 * pad)
		var lh1: float = HudKit.line_height(cl)
		var lh2: float = HudKit.line_height(cv)
		var top: float = 4.0 + (56.0 - lh1 - lh2) * 0.5
		var plate: HudKit.Plate = c["plate"]
		plate.position = Vector2(right - w, 4.0)
		plate.size = Vector2(w, 56.0)
		plate.queue_redraw()
		var edge: HudKit.Plate = c["edge"]
		edge.position = Vector2(right - w, 4.0)
		edge.size = Vector2(3.0 if k == chips.size() - 1 else 2.0, 56.0)
		cl.position = Vector2(right - w + pad, top)
		cl.size = Vector2(w - 2.0 * pad, lh1)
		cv.position = Vector2(right - w + pad, top + lh1)
		cv.size = Vector2(w - 2.0 * pad, lh2)
		right -= w


## Header stat cells as [width, side padding] each, for `budget` px. `nat` holds each cell's
## natural width with 32 px of padding; `total` is their sum.
func _header_chip_widths(chips: Array, nat: Array, total: float, budget: float) -> Array:
	var out: Array = []
	if total <= budget:
		for w in nat:
			out.append([float(w), 16.0])
		return out
	var n: int = chips.size()
	var pad: float = 8.0
	var content: Array = []
	var least: Array = []
	var sum_c: float = 0.0
	var sum_l: float = 0.0
	for k in n:
		var cl: Label = chips[k]["label"]
		var cv: Label = chips[k]["value"]
		var c: float = float(nat[k]) - 32.0
		var l: float = maxf(kit.narrowest_width(cl, cl.text), kit.narrowest_width(cv, cv.text))
		content.append(c)
		least.append(minf(c, l))
		sum_c += c
		sum_l += minf(c, l)
	# Padding comes off first; what remains is shared by each cell's slack above its least width.
	var room: float = budget - 2.0 * pad * float(n)
	var t: float = clampf((room - sum_l) / maxf(0.001, sum_c - sum_l), 0.0, 1.0)
	if room >= sum_c:
		# Only the padding had to give: keep as much of it as fits.
		pad = clampf((budget - sum_c) / (2.0 * float(n)), 8.0, 16.0)
	for k in n:
		var cw: float = float(least[k]) + (float(content[k]) - float(least[k])) * t
		out.append([cw + 2.0 * pad, pad])
	return out



# --- Map: status text over the tactical map ---

func _build_map_overlay() -> void:
	map_label = kit.label(tactical_map_panel, "MapStatus", HudTheme.ROLE_HINT, 14, PAPER_TEXT_COLOR)
	map_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	map_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# A paper halo keeps the text legible where an orbit ring passes behind it.
	map_label.add_theme_constant_override("outline_size", 6)
	map_label.add_theme_color_override("font_outline_color", HudTheme.PAPER)
	tactical_map_panel.clip_contents = true
	# Map icons are 256px art drawn at 40-68px; mipmaps keep the minified edges clean.
	tactical_map_panel.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	tactical_map_panel.draw.connect(_draw_map)
	_build_route_card()


# --- Route preview card (Epic 6 #124): where the LT/RT selection would take the ship ---

const ROUTE_CARD_MAX_W: float = 340.0
const ROUTE_CARD_PAD: float = 10.0
const ROUTE_CARD_GAP: float = 8.0
var _route_card: Dictionary = {}


func _build_route_card() -> void:
	var c: HudKit.Plate = kit.plate(tactical_map_panel, Rect2(), HudTheme.PAPER, HudTheme.INK, HudTheme.OUTLINE_CONTROL)
	c.name = "RouteCard"
	c.shadow = true
	c.visible = false
	_route_card["plate"] = c
	_route_card["title"] = kit.label(c, "RouteCardTitle", HudTheme.ROLE_LABEL, 12, HudTheme.RUST_DARK)
	for k in ["from", "to", "eta", "fuel"]:
		_route_card[k + "_cap"] = kit.label(c, "RouteCard_%s_cap" % k, HudTheme.ROLE_LABEL, 12, HudTheme.SLATE)
		_route_card[k + "_val"] = kit.label(c, "RouteCard_%s_val" % k, HudTheme.ROLE_TITLE, 16 if k == "fuel" else 18, PAPER_TEXT_COLOR)
	_route_card["belt"] = kit.tag(c, "RouteCardBelt")
	_route_card["hedge"] = kit.label(c, "RouteCardHedge", HudTheme.ROLE_LABEL, 12, HudTheme.TEAL_DARK)
	# #139: the lane's two risks as one line, then the black_market_corridors perk line and the open alignment window's hazard cut.
	_route_card["risk"] = kit.label(c, "RouteCardRisk", HudTheme.ROLE_TITLE, 13, PAPER_TEXT_COLOR)
	_route_card["edge"] = kit.label(c, "RouteCardEdge", HudTheme.ROLE_LABEL, 12, HudTheme.TEAL_DARK)
	_route_card["escort"] = kit.label(c, "RouteCardEscort", HudTheme.ROLE_LABEL, 12, HudTheme.TEAL_DARK)
	_route_card["insure"] = kit.label(c, "RouteCardInsure", HudTheme.ROLE_LABEL, 12, HudTheme.TEAL_DARK)
	_route_card["market"] = kit.label(c, "RouteCardMarket", HudTheme.ROLE_LABEL, 12, HudTheme.TEAL_DARK)
	_route_card["aligned"] = kit.label(c, "RouteCardAligned", HudTheme.ROLE_LABEL, 12, HudTheme.TEAL_DARK)


## The route the selection would take, when the card is up: {} otherwise. The card is up
## on the Map tab while docked with another station picked (LT/RT) and a lane to it.
func _route_card_plan() -> Dictionary:
	if controller == null or loop == null or hud == null or controller.is_in_transit() or controller.docked_at == "":
		return {}
	if loop.tab != M0Loop.Tab.MAP or loop.overlay_state != M0Loop.OVERLAY_NONE or market_modal.visible:
		return {}
	var plan: Dictionary = controller.can_depart(hud.active_station, loop.market, hud.active_lane)
	if int(plan["rounds"]) <= 0:
		return {}
	return plan


func _refresh_route_card() -> void:
	var c: HudKit.Plate = _route_card["plate"]
	var plan: Dictionary = _route_card_plan()
	var next_vis: bool = not plan.is_empty()
	if c.visible != next_vis:
		c.visible = next_vis
		_map_dirty = true
	if plan.is_empty():
		return
	var origin: String = controller.docked_at
	var dest: String = hud.active_station
	var toll: int = int(plan["toll"])
	var fuel_key: Array = [int(plan["fuel_units"]), int(plan["fuel_hold"]), int(plan["fuel_buy"]), int(plan["fuel_cr"]), int(plan["fuel_bps"]), str(plan["reason"])]
	var escort_on: bool = loop != null and loop.escort_enabled
	var eq: Dictionary = loop.escort_quote(dest) if loop != null else {}
	var insure_on: bool = loop != null and loop.insurance_enabled
	var iq: Dictionary = loop.cargo_insurance_quote(dest) if loop != null else {}
	var edge: Dictionary = hud.best_route_edge(dest, str(plan.get("lane", "")))
	var risk: Dictionary = Corridors.quote(controller, origin, dest, str(plan.get("lane", "")), escort_on)
	if not _changed("route_card", [origin, dest, int(plan["rounds"]), toll, fuel_key, risk, escort_on, eq, insure_on, iq, edge, Loc.current(), settings.text_scale]):
		return
	var pad: float = ROUTE_CARD_PAD
	var inner_max: float = ROUTE_CARD_MAX_W - 2.0 * pad
	var title: Label = _route_card["title"]
	var title_w: float = kit.fit_text(title, tr("MAP_CARD_TITLE"), inner_max)
	var caps: Dictionary = {"from": tr("MAP_CARD_FROM"), "to": tr("MAP_CARD_TO"), "eta": tr("MAP_CARD_ETA")}
	var vals: Dictionary = {"from": Loc.station(origin).to_upper(), "to": Loc.station(dest).to_upper(), "eta": Loc.rounds_text(int(plan["rounds"]))}
	var has_fuel: bool = int(plan["fuel_units"]) > 0
	if has_fuel:
		caps["fuel"] = tr("MAP_CARD_FUEL")
		vals["fuel"] = tr("MAP_CARD_FUEL_BUY") % [int(plan["fuel_units"]), int(plan["fuel_cr"])] if int(plan["fuel_buy"]) > 0 else tr("MAP_CARD_FUEL_HOLD") % int(plan["fuel_units"])
	for k in ["fuel"]:
		(_route_card[k + "_cap"] as Label).visible = has_fuel
		(_route_card[k + "_val"] as Label).visible = has_fuel
	# Piracy and hazard risk after perks, as percents (#139). A raid chance of 0 is real: an
	# empty hold is not worth raiding.
	var risk_line: Label = _route_card["risk"]
	var risk_w: float = kit.fit_text(risk_line, tr("MAP_CARD_RISK") % [_risk_pct(int(risk["piracy_bps"])), _risk_pct(int(risk["hazard_bps"]))], inner_max)
	# Best last-seen net CR/round route edge respecting CME fog/staleness (#266).
	var edge_line: Label = _route_card["edge"]
	var show_edge: bool = bool(edge.get("ok", false)) or bool(edge.get("cme_fog", false))
	edge_line.visible = show_edge
	var edge_w: float = 0.0
	if show_edge:
		if bool(edge.get("ok", false)):
			var cpr: int = int(edge.get("cr_per_round", 0))
			var sign_s: String = "+" if cpr >= 0 else ""
			var com_name: String = Loc.commodity(str(edge.get("commodity", "")))
			var edge_text: String = (tr("MAP_CARD_EDGE_STALE") % [sign_s, cpr, com_name, int(edge.get("seen_round", 0))]) if (bool(edge.get("stale", false)) and int(edge.get("seen_round", -1)) >= 0) else (tr("MAP_CARD_EDGE_LIVE") % [sign_s, cpr, com_name])
			edge_w = kit.fit_text(edge_line, edge_text, inner_max)
			edge_line.add_theme_color_override("font_color", HudTheme.SLATE if bool(edge.get("cme_fog", false)) else (HudTheme.TEAL_DARK if cpr >= 0 else HudTheme.RUST_DARK))
		else:
			edge_w = kit.fit_text(edge_line, tr("MAP_CARD_EDGE_FOG"), inner_max)
			edge_line.add_theme_color_override("font_color", HudTheme.RUST_DARK)
	var short_fuel: bool = str(plan["reason"]) == "INSUFFICIENT_FUEL"
	(_route_card["fuel_val"] as Label).add_theme_color_override("font_color", HudTheme.RUST_DARK if short_fuel else PAPER_TEXT_COLOR)
	var cap_w: float = 0.0
	for k in caps:
		var cl: Label = _route_card[k + "_cap"]
		cl.text = caps[k]
		cap_w = maxf(cap_w, kit.natural_width(cl, caps[k]))
	var val_max: float = inner_max - cap_w - ROUTE_CARD_GAP
	var val_w: float = 0.0
	var row_h: Dictionary = {}
	for k in vals:
		var vl: Label = _route_card[k + "_val"]
		var full_fs: int = kit.scaled(int(vl.get_meta(HudKit.BASE_SIZE_META)))
		vl.add_theme_font_size_override("font_size", full_fs)
		var w: float = kit.fit_text(vl, vals[k], val_max)
		# A name too long even at the narrowest width axis steps its size down (floor 80%) before it wraps.
		if vl.autowrap_mode != TextServer.AUTOWRAP_OFF:
			for pct in [90, 85, 80]:
				vl.add_theme_font_size_override("font_size", maxi(1, full_fs * pct / 100))
				w = kit.fit_text(vl, vals[k], val_max)
				if vl.autowrap_mode == TextServer.AUTOWRAP_OFF:
					break
			if vl.autowrap_mode != TextServer.AUTOWRAP_OFF:
				vl.add_theme_font_size_override("font_size", full_fs)
				w = kit.fit_text(vl, vals[k], val_max)
		val_w = maxf(val_w, w)
		var h: float = HudKit.line_height(vl)
		if vl.autowrap_mode != TextServer.AUTOWRAP_OFF:
			h = HudKit.wrapped_height(vl, vals[k], val_max)
		row_h[k] = maxf(h, HudKit.line_height(_route_card[k + "_cap"]))
	var belt: HudKit.Plate = _route_card["belt"]
	var smuggle: bool = bool(risk["smuggle"])
	belt.visible = toll > 0 or smuggle
	var belt_w: float = 0.0
	if smuggle:
		var lane_def: Dictionary = Corridors.smuggle_lane(origin, dest, str(plan.get("lane", "")))
		var lane_name: String = Loc.data_text("LANE_%s_NAME" % str(plan["lane"]).to_upper(), str(lane_def.get("name", ""))).to_upper()
		kit.set_tag(belt, tr("MAP_CARD_SMUGGLE") % lane_name, HudTheme.TEAL_DARK, HudTheme.BONE, inner_max)
		belt_w = belt.size.x
	elif toll > 0:
		kit.set_tag(belt, tr("MAP_CARD_BELT") % toll, HudTheme.RUST, HudTheme.BONE, inner_max)
		belt_w = belt.size.x
	# The fuel_hedge perk, when owned: one small line under the fuel row.
	var hedge: Label = _route_card["hedge"]
	var hedge_on: bool = has_fuel and int(plan["fuel_bps"]) > 0
	hedge.visible = hedge_on
	var hedge_w: float = 0.0
	if hedge_on:
		hedge_w = kit.fit_text(hedge, tr("MAP_CARD_FUEL_HEDGED") % (int(plan["fuel_bps"]) / 100), inner_max)
	# The black_market_corridors perk, when owned: its cut of the piracy odds, one line.
	var market_line: Label = _route_card["market"]
	var market_on: bool = bool(risk["perk"])
	market_line.visible = market_on
	var market_w: float = 0.0
	if market_on:
		market_w = kit.fit_text(market_line, tr("MAP_CARD_BLACK_MARKET") % ((Corridors.BPS - int(risk["perk_bps"])) / 100), inner_max)
	# Pre-departure security escort toggle (#228, #233, #250, #252).
	var escort_line: Label = _route_card["escort"]
	var show_escort: bool = bool(eq.get("eligible", false))
	escort_line.visible = show_escort
	var escort_w: float = 0.0
	if show_escort:
		var escort_cut_pct: int = int(round(Piracy.ESCORT_CUT * 100.0))
		var escort_text: String = (tr("MAP_CARD_ESCORT_ON") if escort_on else tr("MAP_CARD_ESCORT_OFF")) % [int(eq.get("fee", 0)), escort_cut_pct]
		escort_w = kit.fit_text(escort_line, escort_text, inner_max)
		escort_line.add_theme_color_override("font_color", HudTheme.TEAL_DARK if escort_on else (HudTheme.INK if bool(eq.get("affordable", false)) else HudTheme.RUST_DARK))
	# Pre-departure cargo insurance toggle (#266).
	var insure_line: Label = _route_card["insure"]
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
		insure_w = kit.fit_text(insure_line, ins_text, inner_max)
		insure_line.add_theme_color_override("font_color", HudTheme.TEAL_DARK if insure_on else (HudTheme.INK if bool(iq.get("affordable", false)) else HudTheme.RUST_DARK))
	# An open alignment window halves the lane's hazard odds (data: hazard.aligned_bps).
	var aligned_line: Label = _route_card["aligned"]
	var aligned_on: bool = bool(risk["aligned"])
	aligned_line.visible = aligned_on
	var aligned_w: float = 0.0
	if aligned_on:
		aligned_w = kit.fit_text(aligned_line, tr("MAP_CARD_ALIGNED") % ((Corridors.BPS - int((Corridors.data().get("hazard", {}) as Dictionary).get("aligned_bps", Corridors.BPS))) / 100), inner_max)
	var inner_w: float = maxf(maxf(maxf(maxf(maxf(maxf(maxf(maxf(maxf(title_w, belt_w), hedge_w), market_w), escort_w), insure_w), edge_w), aligned_w), risk_w), cap_w + ROUTE_CARD_GAP + val_w)
	var y: float = pad
	title.position = Vector2(pad, y)
	title.size = Vector2(inner_w, HudKit.line_height(title))
	y += title.size.y + 4.0
	for k in (["from", "to", "eta", "fuel"] if has_fuel else ["from", "to", "eta"]):
		var cl: Label = _route_card[k + "_cap"]
		var vl: Label = _route_card[k + "_val"]
		cl.position = Vector2(pad, y)
		cl.size = Vector2(cap_w, row_h[k])
		vl.position = Vector2(pad + cap_w + ROUTE_CARD_GAP, y)
		vl.size = Vector2(inner_w - cap_w - ROUTE_CARD_GAP, row_h[k])
		y += float(row_h[k]) + 1.0
	risk_line.position = Vector2(pad, y)
	risk_line.size = Vector2(inner_w, HudKit.line_height(risk_line))
	y += risk_line.size.y + 2.0
	if show_edge:
		var edh: float = HudKit.wrapped_height(edge_line, edge_line.text, inner_w) if edge_line.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(edge_line)
		edge_line.position = Vector2(pad, y)
		edge_line.size = Vector2(inner_w, edh)
		y += edh
	if hedge_on:
		hedge.position = Vector2(pad, y)
		hedge.size = Vector2(inner_w, HudKit.line_height(hedge))
		y += hedge.size.y
	if market_on:
		market_line.position = Vector2(pad, y)
		market_line.size = Vector2(inner_w, HudKit.line_height(market_line))
		y += market_line.size.y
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
		aligned_line.position = Vector2(pad, y)
		aligned_line.size = Vector2(inner_w, HudKit.line_height(aligned_line))
		y += aligned_line.size.y
	if belt.visible:
		y += 2.0
		belt.position = Vector2(pad, y)
		y += belt.size.y
	c.size = Vector2(inner_w + 2.0 * pad, y + pad)
	c.queue_redraw()
	_map_dirty = true


## Handles clicking the route card's escort or insurance lines.
func handle_route_card_mouse_event(event: InputEvent) -> bool:
	var c: HudKit.Plate = _route_card.get("plate") as HudKit.Plate
	var escort_line: Label = _route_card.get("escort") as Label
	var insure_line: Label = _route_card.get("insure") as Label
	if c == null or not c.visible or loop == null or loop.tab != M0Loop.Tab.MAP or not (event is InputEventMouseButton):
		return false
	var mb := event as InputEventMouseButton
	if not mb.pressed or mb.button_index != MOUSE_BUTTON_LEFT:
		return false
	var local_pos: Vector2 = mb.position - c.position - (tactical_map_panel.position if tactical_map_panel != null else Vector2.ZERO)
	if is_inside_tree():
		local_pos = c.get_global_transform_with_canvas().affine_inverse() * mb.position
	if escort_line != null and escort_line.visible and Rect2(escort_line.position, escort_line.size).grow(4.0).has_point(local_pos):
		return loop.toggle_escort()
	if insure_line != null and insure_line.visible and Rect2(insure_line.position, insure_line.size).grow(4.0).has_point(local_pos):
		return loop.toggle_insurance()
	return false


## A risk in bps as a whole percent; a chance that exists never reads below 1%.
static func _risk_pct(bps: int) -> int:
	return 0 if bps <= 0 else maxi(1, (bps + 50) / 100)


## Where the card may sit, best first: bottom right (clear of the toasts), bottom left,
## top right, then under the status text; only corners where it covers no node and stays on
## the map. [] when the card is down. A fixed order, so a round gives the same answer.
func _route_card_spots(discs: Dictionary) -> Array:
	var c: HudKit.Plate = _route_card.get("plate")
	if c == null or not c.visible:
		return []
	var panel: Vector2 = tactical_map_panel.size
	var limit: Rect2 = _map_label_bounds()
	var below_status: float = map_label.position.y + map_label.size.y + 6.0
	var corners: Array = [Vector2(panel.x - c.size.x - 16.0, limit.end.y - c.size.y - 8.0), Vector2(16.0, limit.end.y - c.size.y - 8.0),
		Vector2(panel.x - c.size.x - 16.0, 12.0), Vector2(16.0, below_status)]
	# Then, #139, along the foot of the map every 48 px: a taller card (the risk line) may find no
	# corner clear of the orbiting discs, and a gap between them still takes it.
	var x_end: float = panel.x - c.size.x - 16.0
	var sx: float = 16.0 + 48.0
	while sx < x_end - 48.0:
		corners.append(Vector2(sx, limit.end.y - c.size.y - 8.0))
		sx += 48.0
	var status: Rect2 = Rect2(map_label.position, map_label.size)
	var out: Array = []
	var off_status: Array = []
	for spot in corners:
		var r: Rect2 = _route_card_rect_at(spot)
		if not limit.encloses(r):
			continue
		var clear: bool = not SolTacticalMap.circle_hits_rect(_map_center(), SolTacticalMap.SOL_NODE_RADIUS_PX + 4.0, r)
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
func _route_card_rect_at(spot: Vector2) -> Rect2:
	var c: HudKit.Plate = _route_card["plate"]
	return Rect2(spot, c.size + Vector2(4.0, 4.0)).grow(2.0)


func _refresh_map_status() -> void:
	var text: String = _map_text()
	if not _changed("map_status", [text, Loc.current()]):
		return
	map_label.text = text
	var w: float = 460.0
	map_label.position = Vector2(16.0, 8.0)
	map_label.size = Vector2(w, HudKit.wrapped_height(map_label, text, w))


## Map status text: where the ship is, and either the route the selection would
## take (docked) or the voyage's ETA (in transit), the refusal and the open contract.
func _map_text() -> String:
	var out: PackedStringArray = []
	if controller.is_in_transit():
		var info: Dictionary = controller.transit_info()
		out.append(tr("MAP_TRANSIT") % [Loc.station(str(info["origin"])), Loc.station(str(info["destination"]))])
		out.append(tr("MAP_TRANSIT_ETA") % Loc.rounds_text(int(info["eta_rounds"])))
		var ob: Dictionary = loop.storm_delay_info() if loop != null else {}
		if bool(ob.get("active", false)):
			out.append(tr("MAP_OVERBURN_HINT") % [int(ob.get("fuel_units", 0)), int(ob.get("hull_pct", 0))])
		return "\n".join(out)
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
		out.append(tr("MAP_TOW_HINT") % [int(tow.get("fee_cr", 0)), int(tow.get("fuel_units", 0))])
	if controller.doomsday != null and controller.doomsday.stage >= DoomsdayClock.Stage.UNSTABLE:
		var trib: Dictionary = loop.tribute_state()
		if bool(trib.get("ok", false)):
			out.append(tr("MAP_TRIBUTE_HINT") % [int(trib.get("amount_cr", 0)), int(trib.get("ticks_gain", 0))])
	return "\n".join(out)



# --- Ticker: category chip + scrolling body, two lines along the map's foot ---

var _ticker_row_h: float = 26.0
var _ticker_view_w: float = 0.0
var _ticker_widths: Array[float] = []
var _ticker_seqs: Array[int] = []
var _ticker_wipe_fracs: Array[float] = []
var _ticker_rebuild_count: int = 0

func _build_ticker() -> void:
	_ticker_wipe_fracs.clear()
	for i in OrbitalHUD.TICKER_VISIBLE_LINES:
		var chip: HudKit.Plate = kit.tag(ticker_panel, "TickerChip%d" % i)
		var view: Dictionary = {"clip": Control.new()}
		var clip: Control = view["clip"]
		clip.name = "TickerClip%d" % i
		clip.clip_contents = true
		clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		ticker_panel.add_child(clip)
		var tl: Label = kit.label(clip, "TickerText%d" % i, HudTheme.ROLE_BODY, 16, HudTheme.INK)
		tl.autowrap_mode = TextServer.AUTOWRAP_OFF
		tl.size = Vector2(4096.0, 24.0)
		ticker_labels.append(tl)
		ticker_chips.append(chip)
		# The wipe-in: a plate in the strip's own colour over the part of the row not yet revealed.
		var cover: HudKit.Plate = kit.plate(ticker_panel, Rect2(), HudTheme.PAPER)
		cover.name = "TickerWipe%d" % i
		cover.visible = false
		ticker_wipes.append(cover)
		_ticker_wipe_fracs.append(-1.0)


## Chip colours by severity: ochre for a warning, the dark plates carry bone text at 4.5:1.
static func _severity_chip(severity: String) -> Array:
	match severity.to_upper():
		"CRITICAL":
			return [HudTheme.RUST_DARK, HudTheme.BONE]
		"WARNING":
			return [HudTheme.OCHRE, HudTheme.INK]
	return [HudTheme.TEAL_DARK, HudTheme.BONE]


## TickerLine tones by category (TickerLine.dc.html): [chip fill, chip text]. A category
## the design does not name (INSOLVENCY, SECURITY...) falls back to the severity chip.
const TICKER_TONES: Dictionary = {
	"MARKET": [HudTheme.TEAL_DARK, HudTheme.BONE],
	"REGULATION": [HudTheme.OCHRE, HudTheme.INK],
	"TRANSIT": [HudTheme.BONE, HudTheme.INK],
	"PIRACY": [HudTheme.RUST_DARK, HudTheme.BONE],
	"HAZARD": [HudTheme.RUST_DARK, HudTheme.BONE],
	"CRISIS": [HudTheme.RUST_DARK, HudTheme.BONE],
	"DEBT": [HudTheme.INK, HudTheme.BONE],
	"FILL": [HudTheme.OCHRE, HudTheme.INK],
}


static func _ticker_tone(category_id: String, severity: String) -> Array:
	var cat: String = category_id.to_upper()
	if TICKER_TONES.has(cat):
		return TICKER_TONES[cat]
	return _severity_chip(severity)


func _refresh_ticker() -> void:
	if ticker_labels.is_empty():
		return
	var recent: Array = hud.get_recent_headlines(OrbitalHUD.TICKER_VISIBLE_LINES)
	var sig_items: Array = []
	for item in recent:
		sig_items.append([int(item.get("seq", -1)), str(item.get("category", "")), str(item.get("severity", "INFO")), str(item.get("text", ""))])
	if _changed("ticker_layout", [sig_items, Loc.current(), settings.text_scale]):
		_ticker_rebuild_count += 1
		var tl0: Label = ticker_labels[0]
		var chip_w: float = 0.0
		var bodies: Array[String] = []
		_ticker_widths.clear()
		_ticker_seqs.clear()
		for i in ticker_chips.size():
			var chip: HudKit.Plate = ticker_chips[i]
			var item: Dictionary = recent[i] if i < recent.size() else {}
			var cat_id: String = str(item.get("category", ""))
			var cat_label: String = Loc.category(cat_id) if not item.is_empty() else ""
			var colors: Array = _ticker_tone(cat_id, str(item.get("severity", "INFO")))
			kit.set_tag(chip, cat_label, colors[0], colors[1], 220.0)
			chip_w = maxf(chip_w, chip.size.x)
			if i < recent.size():
				var body: String = hud.headline_text(item)
				bodies.append(body)
				_ticker_widths.append(HudKit.text_width(tl0, body))
				_ticker_seqs.append(int(item.get("seq", -1)))
		var row_h: float = maxf(26.0, HudKit.line_height(tl0) + 4.0)
		var chip_h: float = (ticker_chips[0] as HudKit.Plate).size.y
		_ticker_row_h = maxf(row_h, chip_h + 4.0)
		var strip_h: float = 8.0 + _ticker_row_h * float(ticker_labels.size())
		ticker_panel.position = Vector2(HudLayout.TICKER_RECT.position.x, HudLayout.TICKER_RECT.end.y - strip_h)
		ticker_panel.size = Vector2(HudLayout.TICKER_RECT.size.x, strip_h)
		var x0: float = 12.0 + chip_w + 10.0
		_ticker_view_w = ticker_panel.size.x - x0 - 12.0
		for i in ticker_labels.size():
			var chip: HudKit.Plate = ticker_chips[i]
			var tl: Label = ticker_labels[i]
			var clip: Control = tl.get_parent()
			var y: float = 6.0 + _ticker_row_h * float(i)
			var active_row: bool = i < bodies.size()
			chip.visible = active_row
			clip.visible = active_row
			chip.position = Vector2(12.0, y + (_ticker_row_h - chip.size.y) * 0.5)
			clip.position = Vector2(x0, y)
			clip.size = Vector2(_ticker_view_w, _ticker_row_h)
			tl.size = Vector2(4096.0, _ticker_row_h)
			tl.text = bodies[i] if active_row else ""
			_ticker_wipe_fracs[i] = -1.0
		_map_dirty = true
	for i in ticker_labels.size():
		var tl: Label = ticker_labels[i]
		var y: float = 6.0 + _ticker_row_h * float(i)
		if i < _ticker_seqs.size():
			var seq: int = _ticker_seqs[i]
			var clock_t: float = float(hud._ticker_clock.get(seq, 0.0))
			var next_x: float = -OrbitalHUD.marquee_offset(clock_t, _ticker_widths[i], _ticker_view_w)
			if not is_equal_approx(tl.position.x, next_x):
				tl.position.x = next_x
			_wipe_row(i, seq, y, _ticker_row_h)
		else:
			if tl.position.x != 0.0:
				tl.position.x = 0.0
			_wipe_row(i, -1, y, _ticker_row_h)
	_wipe_primed = true


## Hides the unrevealed part of ticker row `i` while its line wipes in (left to right, in
## thirds); a line that is old, a row with no line, or reduced motion shows whole.
func _wipe_row(i: int, seq: int, y: float, row_h: float) -> void:
	var cover: HudKit.Plate = ticker_wipes[i]
	if seq < 0:
		if cover.visible:
			cover.visible = false
		_ticker_wipe_fracs[i] = 1.0
		return
	if not _wipe_born.has(seq):
		_wipe_born[seq] = ui_time if _wipe_primed else -1.0e9
		if _wipe_born.size() > 64:
			for k in _wipe_born.keys():
				if int(k) < seq - 32:
					_wipe_born.erase(k)
	var f: float = wipe_fraction(seq)
	var show: bool = f < 1.0
	if cover.visible == show and is_equal_approx(_ticker_wipe_fracs[i], f):
		return
	_ticker_wipe_fracs[i] = f
	cover.visible = show
	if not show:
		return
	var sb: StyleBox = ticker_panel.get_theme_stylebox("panel")
	cover.fill = (sb as StyleBoxFlat).bg_color if sb is StyleBoxFlat else HudTheme.PAPER
	var left: float = 12.0
	var span: float = ticker_panel.size.x - 24.0
	var edge: float = left + span * f
	cover.position = Vector2(edge, y)
	cover.size = Vector2(maxf(0.0, ticker_panel.size.x - 4.0 - edge), row_h)
	cover.queue_redraw()


# --- Order ladder: depth-bar rows with a glyph and a word (colour never alone) ---

var _ladder: Dictionary = {}
var _ladder_dirty: bool = true
var _ladder_fast_key_cache: Array = []
var _ladder_eval_count: int = 0
## Clear space between the ladder title and its R-STICK hint (the title wraps or narrows into
## what is left, so the two never touch, even at the 130% pseudo-locale).
const LADDER_TITLE_GAP: float = 24.0

func _build_ladder() -> void:
	var p: Panel = sidebar_panel
	sidebar_focus_bar = HudTheme.make_focus_bar(p, FOCUS_BAR_PAPER_FILL, FOCUS_BAR_PAPER_EDGE)
	_ladder["title"] = kit.label(p, "LadderTitle", HudTheme.ROLE_TITLE, 18, PAPER_TEXT_COLOR)
	_ladder["hint"] = kit.label(p, "LadderHint", HudTheme.ROLE_LABEL, 12, HudTheme.RUST_DARK, HORIZONTAL_ALIGNMENT_RIGHT)
	_ladder["rule_top"] = kit.plate(p, Rect2(), HudTheme.INK)
	_ladder["rule_l"] = kit.plate(p, Rect2(), HudTheme.INK)
	_ladder["rule_r"] = kit.plate(p, Rect2(), HudTheme.INK)
	_ladder["spread"] = kit.label(p, "LadderSpread", HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_CENTER)
	_ladder["more_asks"] = kit.label(p, "LadderMoreAsks", HudTheme.ROLE_LABEL, 12, HudTheme.RUST_DARK)
	_ladder["more_bids"] = kit.label(p, "LadderMoreBids", HudTheme.ROLE_LABEL, 12, HudTheme.TEAL_DARK, HORIZONTAL_ALIGNMENT_RIGHT)
	var rows: Array = []
	for i in GamepadFocus.MAX_LADDER_DEPTH * 2:
		var bar: HudKit.Plate = kit.plate(p, Rect2(), HudTheme.PAPER, HudTheme.INK, 2.0)
		var row: Dictionary = {
			"marker": kit.label(p, "LadderMarker%d" % i, HudTheme.ROLE_LABEL, 14, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_CENTER),
			"tag": kit.tag(p, "LadderSide%d" % i),
			"price": kit.label(p, "LadderPrice%d" % i, HudTheme.ROLE_READOUT, 17, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_RIGHT),
			"bar": bar,
			"qty": kit.label(p, "LadderQty%d" % i, HudTheme.ROLE_READOUT, 15, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_RIGHT),
			"maker": kit.tag(p, "LadderMaker%d" % i),
		}
		rows.append(row)
	_ladder["rows"] = rows
	_ladder["shape"] = [0, 0]



## High-contrast track colour behind a bid/ask depth bar (WCAG 1.4.11 >= 3.0:1).
## Uses SLATE for bright Okabe-Ito colorblind fills (5.42..9.46:1) and PAPER for
## dark default fills (3.91..4.03:1).
static func _depth_bar_track(fill: Color) -> Color:
	return HudTheme.SLATE if HudTheme.contrast(fill, HudTheme.SLATE) >= HudTheme.contrast(fill, HudTheme.PAPER) else HudTheme.PAPER



## Ladder row chip naming the level's maker (e.g. "TITAN"). Only with a world
## attached: without one every level is Ares Heavy's and the tag is noise.
func _maker_chip(row: Dictionary) -> String:
	var id: String = str(row.get("maker", ""))
	if id == "" or loop.market.world == null:
		return ""
	return Loc.maker_tag(id, Loc.maker_name(id, loop.market.world))


func _ladder_fast_key() -> Array:
	var f: GamepadFocus = hud.gamepad_focus
	var on_ladder: bool = f.current_zone == GamepadFocus.Zone.ORDER_BOOK and not _modal_has_focus()
	var mkt: StationMarket = loop.market if loop != null else null
	var world_id: int = mkt.world.get_instance_id() if (mkt != null and mkt.world != null) else 0
	return [
		controller.get_instance_id() if controller != null else 0,
		hud.get_market_version(),
		mkt.get_instance_id() if mkt != null else 0,
		world_id,
		hud.active_station,
		hud.active_commodity,
		int(f.active_side),
		f.ladder_index,
		on_ladder,
		Palette.current(),
		Loc.current(),
		settings.text_scale,
		controller.get_current_round() if controller != null else 0,
	]


func _refresh_ladder() -> void:
	var fast_key: Array = _ladder_fast_key()
	if not _ladder_dirty and fast_key == _ladder_fast_key_cache:
		return
	_ladder_dirty = false
	_ladder_fast_key_cache = fast_key
	_ladder_eval_count += 1
	var ladder: Dictionary = hud.get_order_book_ladder()
	var asks: Array = ladder["asks"]
	var bids: Array = ladder["bids"]
	var f: GamepadFocus = hud.gamepad_focus
	var buying: bool = f.active_side == GamepadFocus.OrderSide.BUY
	var shape: Array = _ladder["shape"]
	shape[0] = asks.size()
	shape[1] = bids.size()
	var on_ladder: bool = f.current_zone == GamepadFocus.Zone.ORDER_BOOK and asks.size() + bids.size() > 0 and not _modal_has_focus()
	var makers: Array = []
	for r in asks:
		makers.append(_maker_chip(r))
	for r in bids:
		makers.append(_maker_chip(r))
	var maker_name: String = Loc.maker_name(loop.market.maker_for(hud.active_station), loop.market.world)
	if not _changed("ladder", [ladder, buying, f.ladder_index, on_ladder, makers, hud.active_station, hud.active_commodity, maker_name, Palette.current(), Loc.current()]):
		return
	var rows: Array = _ladder["rows"]
	var title: Label = _ladder["title"]
	var hint: Label = _ladder["hint"]
	var inner_w: float = sidebar_panel.size.x - 2.0 * HudLayout.BORDER
	var x0: float = HudLayout.BORDER
	# Title row.
	var title_text: String = tr("HUD_LADDER_TITLE") % [Loc.commodity(hud.active_commodity).to_upper(), maker_name]
	hint.text = tr("HUD_LADDER_HINT")
	var hw: float = kit.natural_width(hint, hint.text)
	var tw: float = kit.fit_text(title, title_text, inner_w - 2.0 * HudLayout.PAD - hw - LADDER_TITLE_GAP)
	var title_h: float = maxf(36.0, HudKit.line_height(title) + 12.0)
	title.position = Vector2(x0 + HudLayout.PAD, x0 + (title_h - HudKit.line_height(title)) * 0.5)
	title.size = Vector2(tw + 2.0, HudKit.line_height(title))
	if title.autowrap_mode != TextServer.AUTOWRAP_OFF:
		var tbox: float = inner_w - 2.0 * HudLayout.PAD - hw - LADDER_TITLE_GAP
		var twh: float = HudKit.wrapped_height(title, title_text, tbox)
		title_h = maxf(title_h, twh + 12.0)
		title.position = Vector2(x0 + HudLayout.PAD, x0 + (title_h - twh) * 0.5)
		title.size = Vector2(tbox, twh)
	var hh: float = HudKit.line_height(hint)
	hint.position = Vector2(x0 + inner_w - HudLayout.PAD - hw, x0 + (title_h - hh) * 0.5)
	hint.size = Vector2(hw, hh)
	var rt: HudKit.Plate = _ladder["rule_top"]
	rt.position = Vector2(x0, x0 + title_h)
	rt.size = Vector2(inner_w, 2.0)
	# Row geometry from the text scale: how many levels fit each side of the spread.
	var first: Label = rows[0]["price"]
	var row_h: float = maxf(28.0, HudKit.line_height(first) + 8.0)
	var spread_l: Label = _ladder["spread"]
	var rule_h: float = maxf(22.0, HudKit.line_height(spread_l) + 6.0)
	var y0: float = x0 + title_h + 2.0 + 6.0
	var avail: float = sidebar_panel.size.y - HudLayout.BORDER - 6.0 - y0 - rule_h
	var k: int = clampi(int(floor(avail / (2.0 * (row_h + 2.0)))), 1, GamepadFocus.MAX_LADDER_DEPTH)
	# The window follows the cursor on the active side; the other side shows top of book.
	var off_a: int = maxi(0, mini(f.ladder_index - k + 1, asks.size() - k)) if buying else 0
	var off_b: int = 0 if buying else maxi(0, mini(f.ladder_index - k + 1, bids.size() - k))
	var shown_a: int = clampi(asks.size() - off_a, 0, k)
	var shown_b: int = clampi(bids.size() - off_b, 0, k)
	# Column widths from the widest text in each column.
	var w_tag: float = 0.0
	for s in [Palette.ASK_GLYPH + " " + tr("HUD_SIDE_ASK"), Palette.BID_GLYPH + " " + tr("HUD_SIDE_BID")]:
		w_tag = maxf(w_tag, kit.natural_width(rows[0]["tag"].get_meta("text"), s) + 12.0)
	var w_price: float = kit.natural_width(first, "9999.9")
	var w_qty: float = kit.natural_width(rows[0]["qty"], tr("HUD_LADDER_QTY") % 999)
	var w_maker: float = 0.0
	for m in makers:
		if m != "":
			w_maker = maxf(w_maker, kit.natural_width(rows[0]["maker"].get_meta("text"), m) + 12.0)
	w_maker = minf(w_maker, 96.0)
	var w_mark: float = maxf(14.0, kit.natural_width(rows[0]["marker"], tr("HUD_LADDER_MARKER")) + 2.0)
	var row_x: float = x0 + 4.0
	var row_w: float = inner_w - 8.0
	var gap: float = 8.0
	var cols_w: float = 8.0 + w_mark + gap + w_tag + gap + w_price + gap + w_qty + (gap + w_maker if w_maker > 0.0 else 0.0) + gap + 8.0
	var w_bar: float = maxf(24.0, row_w - cols_w)
	var maxq: float = 1.0
	for r in asks + bids:
		maxq = maxf(maxq, float(r["quantity"]))
	var spread_y: float = y0 + float(k) * (row_h + 2.0)
	for i in rows.size():
		var is_ask: bool = i < GamepadFocus.MAX_LADDER_DEPTH
		var slot: int = i if is_ask else i - GamepadFocus.MAX_LADDER_DEPTH
		var row: Dictionary = rows[i]
		var data: Dictionary = {}
		var absolute: int = -1
		var y: float = 0.0
		if is_ask:
			# Asks print best-last above the spread: slot s from the top shows the (k-1-s)th level.
			var depth: int = k - 1 - slot
			if slot < k and off_a + depth < asks.size() and depth < shown_a:
				absolute = off_a + depth
				data = asks[absolute]
			y = y0 + float(slot) * (row_h + 2.0)
		else:
			if slot < k and off_b + slot < bids.size() and slot < shown_b:
				absolute = off_b + slot
				data = bids[absolute]
			y = spread_y + rule_h + float(slot) * (row_h + 2.0)
		var show: bool = not data.is_empty()
		for key in ["marker", "tag", "price", "bar", "qty", "maker"]:
			(row[key] as CanvasItem).visible = show
		if not show:
			continue
		var col: Color = Palette.ask_color() if is_ask else Palette.bid_color()
		var cursor: bool = absolute == f.ladder_index and (buying == is_ask)
		var x: float = row_x + 8.0
		var mk: Label = row["marker"]
		mk.text = tr("HUD_LADDER_MARKER") if cursor else ""
		mk.position = Vector2(x, y)
		mk.size = Vector2(w_mark, row_h)
		x += w_mark + gap
		var tag: HudKit.Plate = row["tag"]
		var side_text: String = (Palette.ASK_GLYPH + " " + tr("HUD_SIDE_ASK")) if is_ask else (Palette.BID_GLYPH + " " + tr("HUD_SIDE_BID"))
		kit.set_tag(tag, side_text, col, HudTheme.ink_on(col), w_tag, w_tag)
		tag.position = Vector2(x, y + (row_h - tag.size.y) * 0.5)
		x += w_tag + gap
		var pr: Label = row["price"]
		pr.text = "%.1f" % float(data["price"])
		pr.position = Vector2(x, y)
		pr.size = Vector2(w_price, row_h)
		x += w_price + gap
		var bar: HudKit.Plate = row["bar"]
		bar.position = Vector2(x, y + (row_h - 14.0) * 0.5)
		bar.size = Vector2(w_bar, 14.0)
		bar.fill = _depth_bar_track(col)
		bar.bar_frac = float(data["quantity"]) / maxq
		bar.bar_color = col
		bar.queue_redraw()
		x += w_bar + gap
		var q: Label = row["qty"]
		q.text = tr("HUD_LADDER_QTY") % int(data["quantity"])
		q.position = Vector2(x, y)
		q.size = Vector2(w_qty, row_h)
		x += w_qty + gap
		var mt: HudKit.Plate = row["maker"]
		var mtext: String = str(makers[absolute if is_ask else asks.size() + absolute])
		mt.visible = mtext != ""
		if mtext != "":
			kit.set_tag(mt, mtext, HudTheme.SLATE, HudTheme.BONE, w_maker, 0.0)
			mt.position = Vector2(x, y + (row_h - mt.size.y) * 0.5)
		# The cursor row: the focus bar goes under it when the ladder owns the gamepad.
		if cursor:
			_ladder["cursor_rect"] = Rect2(row_x, y, row_w, row_h)
	# The spread rule with the hidden-level counters at its ends.
	var hidden_a: int = asks.size() - (off_a + shown_a)
	var hidden_b: int = bids.size() - (off_b + shown_b)
	var more_a: Label = _ladder["more_asks"]
	var more_b: Label = _ladder["more_bids"]
	more_a.text = tr("HUD_LADDER_MORE_ASKS") % hidden_a if hidden_a > 0 else ""
	more_b.text = tr("HUD_LADDER_MORE_BIDS") % hidden_b if hidden_b > 0 else ""
	spread_l.text = tr("HUD_LADDER_SPREAD") % float(ladder["spread"])
	var sw: float = kit.natural_width(spread_l, spread_l.text)
	var mw: float = maxf(kit.natural_width(more_a, tr("HUD_LADDER_MORE_ASKS") % 99), kit.natural_width(more_b, tr("HUD_LADDER_MORE_BIDS") % 99))
	var lh: float = HudKit.line_height(spread_l)
	var cy: float = spread_y + (rule_h - lh) * 0.5
	more_a.position = Vector2(row_x + 8.0, cy)
	more_a.size = Vector2(mw, lh)
	more_b.position = Vector2(row_x + row_w - 8.0 - mw, cy)
	more_b.size = Vector2(mw, lh)
	spread_l.position = Vector2(row_x + (row_w - sw) * 0.5, cy)
	spread_l.size = Vector2(sw, lh)
	var left_a: float = row_x + 8.0 + mw + 8.0
	var left_b: float = row_x + (row_w - sw) * 0.5 - 8.0
	var rl: HudKit.Plate = _ladder["rule_l"]
	var rr: HudKit.Plate = _ladder["rule_r"]
	rl.position = Vector2(left_a, spread_y + rule_h * 0.5 - 1.0)
	rl.size = Vector2(maxf(0.0, left_b - left_a), 2.0)
	var right_a: float = row_x + (row_w + sw) * 0.5 + 8.0
	var right_b: float = row_x + row_w - 8.0 - mw - 8.0
	rr.position = Vector2(right_a, spread_y + rule_h * 0.5 - 1.0)
	rr.size = Vector2(maxf(0.0, right_b - right_a), 2.0)
	_ladder["on_ladder"] = on_ladder
	_ladder["layout_rows"] = k


## Places the gamepad focus bar under the cursor row.
func _update_ladder_focus() -> void:
	var shape: Array = _ladder["shape"]
	var on: bool = bool(_ladder.get("on_ladder", false)) and shape[0] + shape[1] > 0
	sidebar_focus_bar.visible = on and _ladder.has("cursor_rect")
	if sidebar_focus_bar.visible:
		var r: Rect2 = _ladder["cursor_rect"]
		if sidebar_focus_bar.size != r.size:
			HudTheme.place_focus_bar(sidebar_focus_bar, r)



# --- Order ticket: BUY / SELL, quantity, total and cargo, pad prompts ---

var _ticket: Dictionary = {}
var _ticket_dirty: bool = true
var _ticket_fast_key_cache: Array = []
var _ticket_eval_count: int = 0

func _build_ticket() -> void:
	var p: Panel = ticket_panel
	var flash := ColorRect.new()
	flash.name = "TicketFlash"
	flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	flash.focus_mode = Control.FOCUS_NONE
	flash.visible = false
	p.add_child(flash)
	_ticket["flash"] = flash
	_ticket["title"] = kit.label(p, "TicketTitle", HudTheme.ROLE_TITLE, 18, HudTheme.BONE)
	_ticket["lt"] = kit.pad_glyph(p, "PadLT", tr("HUD_PAD_LT"), "", HudTheme.BONE)
	_ticket["rt"] = kit.pad_glyph(p, "PadRT", tr("HUD_PAD_RT"), "", HudTheme.BONE)
	_ticket["station"] = kit.label(p, "TicketStation", HudTheme.ROLE_LABEL, 12, HudTheme.BONE_DIM, HORIZONTAL_ALIGNMENT_CENTER)
	_ticket["seg"] = kit.plate(p, Rect2(), HudTheme.INK, HudTheme.INK, 3.0)
	_ticket["buy"] = kit.plate(p, Rect2(), HudTheme.OCHRE, HudTheme.INK, 2.0)
	_ticket["sell"] = kit.plate(p, Rect2(), HudTheme.INK)
	_ticket["buy_l"] = kit.label(p, "TicketBuy", HudTheme.ROLE_LABEL, 15, HudTheme.INK, HORIZONTAL_ALIGNMENT_CENTER)
	_ticket["sell_l"] = kit.label(p, "TicketSell", HudTheme.ROLE_LABEL, 15, HudTheme.BONE_DIM, HORIZONTAL_ALIGNMENT_CENTER)
	_ticket["qty_l"] = kit.label(p, "TicketQtyLabel", HudTheme.ROLE_LABEL, 12, HudTheme.BONE_DIM)
	_ticket["qty_v"] = kit.label(p, "TicketQtyValue", HudTheme.ROLE_READOUT, 24, HudTheme.BONE)
	_ticket["total_l"] = kit.label(p, "TicketTotalLabel", HudTheme.ROLE_LABEL, 12, HudTheme.BONE_DIM, HORIZONTAL_ALIGNMENT_RIGHT)
	_ticket["total_v"] = kit.label(p, "TicketTotalValue", HudTheme.ROLE_READOUT, 20, HudTheme.BONE, HORIZONTAL_ALIGNMENT_RIGHT)
	_ticket["stock_l"] = kit.label(p, "TicketStockLabel", HudTheme.ROLE_LABEL, 12, HudTheme.BONE_DIM)
	_ticket["stock_v"] = kit.label(p, "TicketStockValue", HudTheme.ROLE_READOUT, 16, HudTheme.BONE)
	_ticket["hold_l"] = kit.label(p, "TicketHoldLabel", HudTheme.ROLE_LABEL, 12, HudTheme.BONE_DIM, HORIZONTAL_ALIGNMENT_RIGHT)
	_ticket["hold_v"] = kit.label(p, "TicketHoldValue", HudTheme.ROLE_READOUT, 16, HudTheme.BONE, HORIZONTAL_ALIGNMENT_RIGHT)
	var prompts: Array = []
	for i in 4:
		prompts.append(kit.pad_glyph(p, "Prompt%d" % i, "", "", HudTheme.BONE))
	_ticket["prompts"] = prompts


## The pad prompts the ticket shows for the state: [[button, caption], ...]. The shipped
## controls are unchanged; this is only how they are drawn.
func prompts(can_submit_override: Variant = null) -> Array:
	var out: Array = []
	var in_transit: bool = controller != null and controller.is_in_transit()
	var on_map: bool = loop == null or loop.tab == M0Loop.Tab.MAP
	var on_fleet: bool = loop != null and loop.tab == M0Loop.Tab.FLEET
	var on_market: bool = loop != null and loop.tab == M0Loop.Tab.MARKET
	if _onb_hold != "":
		# A tutorial hold takes the A press (Main consumes it before M0Loop), so A is continue.
		out.append([tr("HUD_PAD_A"), tr("HUD_PROMPT_NEXT")])
	elif not in_transit:
		if on_map:
			if controller != null and hud != null and hud.active_station != controller.docked_at:
				out.append([tr("HUD_PAD_A"), tr("HUD_PROMPT_DEPART")])
		elif on_fleet:
			var can_fit: bool = bool(FleetView.can_buy_upgrade(controller, loop.selected_upgrade_id()).get("ok", false))
			out.append([tr("HUD_PAD_A"), tr("HUD_PROMPT_FIT") if can_fit else tr("HUD_ACT_LOCKED")])
		else:
			var can_sub: bool = bool(can_submit_override) if can_submit_override != null else (hud != null and hud.gamepad_focus != null and hud.gamepad_focus.can_submit_order())
			var auction_open: bool = false
			if controller != null and controller.world != null and hud != null:
				var au: Dictionary = controller.world.auction_at(hud.active_station, controller.get_current_round(), controller.run_seed)
				auction_open = not au.is_empty() and str(au.get("commodity", "")) == hud.active_commodity.to_upper()
			out.append([tr("HUD_PAD_A"), (tr("HUD_PROMPT_QUEUE_BID") if auction_open else tr("HUD_PROMPT_SUBMIT")) if can_sub else tr("HUD_ACT_LOCKED")])
	if not on_map:
		var has_queued_auction: bool = false
		if on_market and controller != null and controller.world != null and controller.docked_at != "":
			has_queued_auction = not controller.world.auction_orders(controller.docked_at, controller.get_current_round(), controller.run_seed).is_empty()
		out.append([tr("HUD_PAD_B"), tr("HUD_PROMPT_WITHDRAW") if has_queued_auction else tr("HUD_PROMPT_BACK")])
	var can_ch11: bool = not in_transit and controller != null and (controller.pending_bankruptcy or bool(controller.assess().get("insolvent", false)))
	if can_ch11:
		out.append([tr("HUD_PAD_X"), tr("HUD_PROMPT_CH11")])
	out.append([tr("HUD_PAD_Y"), tr("HUD_PROMPT_SPEED")])
	return out


func _ticket_fast_key() -> Array:
	var f: GamepadFocus = hud.gamepad_focus
	var in_transit: bool = controller != null and controller.is_in_transit()
	var transit_dst: String = str(controller.transit.get("destination", "")) if in_transit else ""
	var transit_arr: int = int(controller.transit.get("arrive_round", 0)) if in_transit else 0
	var held_qty: int = int(controller.cargo.get(hud.active_commodity, 0)) if controller != null else 0
	var cargo_hash: int = controller.cargo.hash() if controller != null else 0
	var audit_cap: int = controller.trade_cap_qty() if controller != null else 0
	var audit_rem: int = controller.audit_units_remaining() if (controller != null and audit_cap > 0) else -1
	var insolvent: bool = bool(controller.assess().get("insolvent", false)) if controller != null else false
	var queued_auction_count: int = 0
	if controller != null and controller.world != null and controller.docked_at != "":
		queued_auction_count = controller.world.auction_orders(controller.docked_at, controller.get_current_round(), controller.run_seed).size()
	return [
		controller.get_instance_id() if controller != null else 0,
		hud.get_market_version(),
		hud.market.get_instance_id() if hud.market != null else 0,
		hud.active_station,
		hud.active_commodity,
		int(f.active_side),
		f.ladder_index,
		f.order_qty,
		controller.docked_at if controller != null else "",
		in_transit,
		transit_dst,
		transit_arr,
		controller.get_current_round() if controller != null else 0,
		controller.cr if controller != null else 0,
		held_qty,
		cargo_hash,
		controller.cargo_capacity if controller != null else 0,
		controller.pending_bankruptcy if controller != null else false,
		insolvent,
		queued_auction_count,
		audit_cap,
		audit_rem,
		int(loop.tab) if loop != null else -1,
		loop.selected_upgrade_id() if (loop != null and loop.tab == M0Loop.Tab.FLEET) else "",
		_onb_hold,
		Loc.current(),
		kit.text_scale,
	]


func _refresh_ticket() -> void:
	var fast_key: Array = _ticket_fast_key()
	if not _ticket_dirty and fast_key == _ticket_fast_key_cache:
		return
	_ticket_dirty = false
	_ticket_eval_count += 1
	var f: GamepadFocus = hud.gamepad_focus
	var ladder: Dictionary = hud.get_order_book_ladder()
	var metrics: Dictionary = f.get_order_metrics(ladder)
	var max_allowed: int = int(metrics["max_allowed"])
	var target_qty: int = clampi(f.order_qty, 1, max_allowed) if max_allowed > 0 else 0
	var in_transit: bool = controller.is_in_transit()
	if target_qty != f.order_qty:
		f.order_qty = target_qty
		f.quantity_changed.emit(f.order_qty)
		fast_key = _ticket_fast_key()
		var quote_px: float = float((metrics["quote"] as Dictionary).get("price", 0.0))
		metrics["can_submit"] = (not in_transit and controller.docked_at == hud.active_station and quote_px > 0.0 and f.order_qty > 0 and f.order_qty <= max_allowed)
	_ticket_fast_key_cache = fast_key
	var asks: Array = ladder["asks"]
	var bids: Array = ladder["bids"]
	var buying: bool = f.active_side == GamepadFocus.OrderSide.BUY
	var buy_px: float = 0.0
	var sell_px: float = 0.0
	if not asks.is_empty():
		buy_px = float(asks[clampi(f.ladder_index if buying else 0, 0, asks.size() - 1)]["price"])
	if not bids.is_empty():
		sell_px = float(bids[clampi(0 if buying else f.ladder_index, 0, bids.size() - 1)]["price"])
	var total: int = int(round(float(f.order_qty) * (buy_px if buying else sell_px)))
	var station: String = Loc.station(hud.active_station).to_upper()
	var station_text: String = tr("HUD_TICKET_STATION") % station
	if in_transit:
		# Under way there is no station to pick: the row shows the voyage instead.
		var voyage: Dictionary = controller.transit_info()
		station_text = tr("HUD_TRANSIT") % [Loc.station(str(voyage["destination"])), Loc.rounds_text(int(voyage["eta_rounds"]))]
	var stock_qty: int = int(metrics["station_stock"]) if not in_transit else 0
	var stock_text: String = "—" if in_transit else (tr("HUD_TICKET_STOCK_VALUE") % stock_qty)
	var held_qty: int = int(controller.cargo.get(hud.active_commodity, 0))
	var free_cap: int = controller.get_remaining_cargo_capacity()
	var hold_text: String = tr("HUD_TICKET_HOLD_VALUE") % [held_qty, free_cap]
	var pr: Array = prompts(bool(metrics["can_submit"]))
	var cargo: String = "%d/%d" % [controller.get_total_cargo(), controller.cargo_capacity]
	if not _changed("ticket", [buy_px, sell_px, buying, f.order_qty, total, station_text, pr, cargo, stock_text, hold_text, Loc.current(), kit.text_scale]):
		return
	var t: Dictionary = _ticket
	var tight: bool = settings.text_scale > 1.0
	var inner_w: float = ticket_panel.size.x - 2.0 * (HudLayout.BORDER + HudLayout.PAD)
	var x0: float = HudLayout.BORDER + HudLayout.PAD
	var y: float = HudLayout.BORDER + (6.0 if tight else 10.0)
	var title: Label = t["title"]
	title.text = tr("HUD_TICKET_TITLE")
	var th: float = HudKit.line_height(title)
	title.position = Vector2(x0, y)
	title.size = Vector2(kit.natural_width(title, title.text) + 2.0, th)
	y += th + (1.0 if tight else 4.0)
	# Station row: LT / RT glyphs flank the name (the LT/RT station select).
	var lt: Control = t["lt"]
	var rt: Control = t["rt"]
	kit.set_pad_glyph(lt, tr("HUD_PAD_LT"), "")
	kit.set_pad_glyph(rt, tr("HUD_PAD_RT"), "")
	var st: Label = t["station"]
	var st_w: float = kit.fit_text(st, station_text, inner_w - lt.size.x - rt.size.x - 16.0)
	var sh: float = maxf(HudKit.line_height(st), lt.size.y)
	lt.position = Vector2(x0, y + (sh - lt.size.y) * 0.5)
	rt.position = Vector2(x0 + inner_w - rt.size.x, y + (sh - rt.size.y) * 0.5)
	st.position = Vector2(x0 + lt.size.x + 8.0, y + (sh - HudKit.line_height(st)) * 0.5)
	st.size = Vector2(inner_w - lt.size.x - rt.size.x - 16.0, HudKit.line_height(st))
	st.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	if st_w >= inner_w:
		st.autowrap_mode = TextServer.AUTOWRAP_OFF
	if st.autowrap_mode != TextServer.AUTOWRAP_OFF:
		# Still too long on the narrowest axis: wrap, and grow the row to the lines.
		var wh: float = HudKit.wrapped_height(st, station_text, st.size.x)
		sh = maxf(sh, wh)
		st.position.y = y + (sh - wh) * 0.5
		st.size.y = wh
	y += sh + (2.0 if tight else 6.0)
	# BUY / SELL segmented control.
	var buy_l: Label = t["buy_l"]
	var sell_l: Label = t["sell_l"]
	var seg_h: float = HudKit.line_height(buy_l) + (6.0 if tight else 14.0)
	var cell_w: float = (inner_w - 6.0) * 0.5
	var seg: HudKit.Plate = t["seg"]
	seg.position = Vector2(x0, y)
	seg.size = Vector2(inner_w, seg_h)
	seg.queue_redraw()
	var buy_cell: HudKit.Plate = t["buy"]
	var sell_cell: HudKit.Plate = t["sell"]
	buy_cell.position = Vector2(x0 + 3.0, y + 3.0)
	buy_cell.size = Vector2(cell_w, seg_h - 6.0)
	sell_cell.position = Vector2(x0 + 3.0 + cell_w, y + 3.0)
	sell_cell.size = Vector2(cell_w, seg_h - 6.0)
	var active: HudKit.Plate = buy_cell if buying else sell_cell
	var idle: HudKit.Plate = sell_cell if buying else buy_cell
	active.fill = HudTheme.OCHRE
	active.border = 2.0
	idle.fill = HudTheme.INK
	idle.border = 0.0
	active.queue_redraw()
	idle.queue_redraw()
	kit.fit_text(buy_l, tr("HUD_TICKET_BUY") % ("%.1f" % buy_px), cell_w - 8.0)
	kit.fit_text(sell_l, tr("HUD_TICKET_SELL") % ("%.1f" % sell_px), cell_w - 8.0)
	buy_l.add_theme_color_override("font_color", HudTheme.INK if buying else HudTheme.BONE_DIM)
	sell_l.add_theme_color_override("font_color", HudTheme.BONE_DIM if buying else HudTheme.INK)
	buy_l.position = buy_cell.position
	buy_l.size = buy_cell.size
	sell_l.position = sell_cell.position
	sell_l.size = sell_cell.size
	y += seg_h + (2.0 if tight else 6.0)
	# Quantity (left) and total (right).
	var qty_l: Label = t["qty_l"]
	var qty_v: Label = t["qty_v"]
	var tot_l: Label = t["total_l"]
	var tot_v: Label = t["total_v"]
	qty_l.text = tr("HUD_TICKET_QTY")
	qty_v.text = tr("HUD_TICKET_QTY_VALUE") % f.order_qty
	tot_l.text = tr("HUD_TICKET_TOTAL")
	tot_v.text = tr("HUD_TICKET_TOTAL_VALUE") % [Loc.group_digits(total)]
	var half: float = inner_w * 0.42
	var lh_l: float = HudKit.line_height(qty_l)
	var lh_v: float = HudKit.line_height(qty_v)
	kit.fit_text(qty_l, qty_l.text, half)
	kit.fit_text(qty_v, qty_v.text, half)
	var rw: float = inner_w - half - 8.0
	kit.fit_text(tot_l, tot_l.text, rw)
	kit.fit_text(tot_v, tot_v.text, rw)
	var lh_v2: float = HudKit.line_height(tot_v)
	qty_l.position = Vector2(x0, y)
	qty_l.size = Vector2(half, lh_l)
	qty_v.position = Vector2(x0, y + lh_l)
	qty_v.size = Vector2(half, lh_v)
	tot_l.position = Vector2(x0 + inner_w - rw, y)
	tot_l.size = Vector2(rw, lh_l)
	tot_v.position = Vector2(x0 + inner_w - rw, y + lh_l)
	tot_v.size = Vector2(rw, lh_v2)
	y += lh_l + maxf(lh_v, lh_v2) + (1.0 if tight else 4.0)
	# Persistent Inventory: Station Stock (left) and Vessel Hold (right).
	var stock_l: Label = t["stock_l"]
	var stock_v: Label = t["stock_v"]
	var hold_l: Label = t["hold_l"]
	var hold_v: Label = t["hold_v"]
	stock_l.text = tr("HUD_TICKET_STOCK")
	stock_v.text = stock_text
	hold_l.text = tr("HUD_TICKET_HOLD")
	hold_v.text = hold_text
	kit.fit_text(stock_l, stock_l.text, half)
	kit.fit_text(stock_v, stock_v.text, half)
	kit.fit_text(hold_l, hold_l.text, rw)
	kit.fit_text(hold_v, hold_v.text, rw)
	var slh_l: float = HudKit.line_height(stock_l)
	var slh_v: float = HudKit.line_height(stock_v)
	var hlh_v: float = HudKit.line_height(hold_v)
	stock_l.position = Vector2(x0, y)
	stock_l.size = Vector2(half, slh_l)
	stock_v.position = Vector2(x0, y + slh_l)
	stock_v.size = Vector2(half, slh_v)
	hold_l.position = Vector2(x0 + inner_w - rw, y)
	hold_l.size = Vector2(rw, slh_l)
	hold_v.position = Vector2(x0 + inner_w - rw, y + slh_l)
	hold_v.size = Vector2(rw, hlh_v)
	# Pad prompts along the foot, flowing left to right.
	var prompts_nodes: Array = t["prompts"]
	var px: float = x0
	var foot: float = ticket_panel.size.y - HudLayout.BORDER - (6.0 if tight else 10.0)
	for i in prompts_nodes.size():
		var host: Control = prompts_nodes[i]
		host.visible = i < pr.size()
		if i >= pr.size():
			continue
		var col: Color = HudTheme.BONE
		if pr[i][1] == tr("HUD_ACT_LOCKED"):
			col = HudTheme.BONE_DIM
		kit.set_pad_glyph(host, pr[i][0], pr[i][1], col)
		var disc: HudKit.Plate = host.get_meta("disc")
		if disc != null and disc.fill != col:
			disc.fill = col
			disc.queue_redraw()
		host.position = Vector2(px, foot - host.size.y)
		px += host.size.x + 14.0


# --- Card: held cargo, the crisis art card and the desk notes ---

var _card: Dictionary = {}
var _card_dirty: bool = true
var _card_fast_key_cache: Array = []
var _card_rebuild_count: int = 0

func _build_card() -> void:
	var p: Panel = card_panel
	_card["held"] = kit.label(p, "CardHeld", HudTheme.ROLE_HINT, 14, PAPER_TEXT_COLOR)
	var art: HudKit.Plate = kit.plate(p, Rect2(), HudTheme.PAPER_DEEP, HudTheme.INK, 3.0)
	art.hatch = true
	art.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_card["art"] = art
	_card["art_l"] = kit.label(art, "CardArtLabel", HudTheme.ROLE_LABEL, 12, HudTheme.INK, HORIZONTAL_ALIGNMENT_CENTER)
	var crisis: Dictionary = _make_scroller(p, "CardCrisis")
	_card["crisis"] = crisis
	var cc: Control = crisis["content"]
	_card["eyebrow"] = kit.label(cc, "CrisisEyebrow", HudTheme.ROLE_LABEL, 12, HudTheme.RUST_DARK)
	_card["name"] = kit.label(cc, "CrisisName", HudTheme.ROLE_TITLE, 22, PAPER_TEXT_COLOR)
	var body: Label = kit.label(cc, "CrisisBody", HudTheme.ROLE_HINT, 14, PAPER_TEXT_COLOR)
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	body.set_meta(SCROLLS_META, false)
	_card["body"] = body
	var notes_view: Dictionary = _make_scroller(p, "CardNotes")
	# Entries are shown whole: the view steps from one entry to the next, and this plate (the
	# card's own colour) hides the sliver of the next entry that would show under the last whole one.
	var hide: HudKit.Plate = kit.plate(notes_view["clip"], Rect2(), HudTheme.PAPER)
	hide.name = "CardNotesHide"
	hide.visible = false
	notes_view["hide"] = hide
	notes_view["entries"] = []
	_card["notes"] = {"view": notes_view, "chips": [], "lines": []}


## One desk-notes entry for the selected book: baron tags as chips, the rest as lines.
func _card_notes() -> Array:
	var out: Array = []
	var f: GamepadFocus = hud.gamepad_focus
	if f.last_rejection_reason != "":
		out.append({"kind": "line", "text": tr("SIDE_REJECTED") % f.get_rejection_message(), "color": HudTheme.RUST_DARK})
	elif not f.last_executed_order.is_empty():
		var o: Dictionary = f.last_executed_order
		var who: String = Loc.maker_name(str(o.get("counterparty_id", "")), loop.market.world) if str(o.get("counterparty_id", "")) != "" else str(o.get("counterparty", ""))
		out.append({"kind": "line", "text": tr("SIDE_FILLED") % [tr("ORDER_" + str(o["side"]).to_upper()), o["qty"], o["price"], tr("SIDE_FILLED_VS") % who if who != "" else "", tr("SIDE_FILLED_FEE") % int(o["fee"]) if int(o.get("fee", 0)) > 0 else ""], "color": HudTheme.INK})
	out.append_array(_onb_notes())
	out.append_array(get_flight_checklist_notes())
	var st: String = hud.active_station
	var com: String = hud.active_commodity
	# The Stabiliser card (#32): the open phase, its bill and what a delivery would do here.
	for n in loop.rescue_lines(st):
		if str(n["kind"]) == "chip":
			out.append({"kind": "chip", "text": n["text"], "bg": HudTheme.TEAL_DARK, "fg": HudTheme.BONE})
		else:
			out.append({"kind": "line", "text": n["text"], "color": HudTheme.RUST_DARK if str(n["tone"]) == "bad" else HudTheme.INK})
	for pair in [[loop.rescue_tag(st, com), HudTheme.TEAL_DARK, HudTheme.BONE], [loop.pipeline_tag(st, com), HudTheme.TEAL_DARK, HudTheme.BONE], [loop.squeeze_tag(st, com), HudTheme.RUST_DARK, HudTheme.BONE], [loop.hoard_tag(st, com), HudTheme.RUST_DARK, HudTheme.BONE], [loop.rival_tag(st, com), HudTheme.SLATE, HudTheme.BONE], [loop.toll_line(st), HudTheme.SLATE, HudTheme.BONE], [_contract_sidebar_line(), HudTheme.OCHRE, HudTheme.INK]]:
		if str(pair[0]) != "":
			out.append({"kind": "chip", "text": pair[0], "bg": pair[1], "fg": pair[2]})
	var auction: Array = loop.auction_lines(st, com)
	for i in auction.size():
		if i == 0:
			out.append({"kind": "chip", "text": auction[i], "bg": HudTheme.OCHRE, "fg": HudTheme.INK})
		else:
			out.append({"kind": "line", "text": auction[i], "color": HudTheme.INK})
	# The baron anchoring this station in distress (shares on offer) or held (task 7).
	var takeover: Array = loop.takeover_lines(st)
	var takeover_held: bool = loop.takeover_state(st) == "held"
	for i in takeover.size():
		if i == 0:
			out.append({"kind": "chip", "text": takeover[i], "bg": HudTheme.TEAL_DARK if takeover_held else HudTheme.RUST_DARK, "fg": HudTheme.BONE})
		else:
			out.append({"kind": "line", "text": takeover[i], "color": HudTheme.INK})
	# Rival fleets' cash health (#134): all of them at a baron's station, the strained ones anywhere.
	for line in loop.baron_distress_lines(st):
		out.append({"kind": "line", "text": line, "color": HudTheme.RUST_DARK})
	for line in loop.fleet_health_lines(st):
		out.append({"kind": "line", "text": line, "color": HudTheme.INK})
	# The player's levers on the baron anchoring this station (task 8).
	for n in loop.lever_notes(st):
		if str(n["kind"]) == "chip":
			var bg: Color = HudTheme.OCHRE if str(n["tone"]) == "credit" else (HudTheme.TEAL_DARK if str(n["tone"]) == "tender" else HudTheme.RUST_DARK)
			out.append({"kind": "chip", "text": n["text"], "bg": bg, "fg": HudTheme.INK if str(n["tone"]) == "credit" else HudTheme.BONE})
		else:
			out.append({"kind": "line", "text": n["text"], "color": HudTheme.INK})
	# A traced privateer bounty on the player (task 11).
	for n in loop.bounty_notes():
		if str(n["kind"]) == "chip":
			out.append({"kind": "chip", "text": n["text"], "bg": HudTheme.RUST_DARK, "fg": HudTheme.BONE})
		else:
			out.append({"kind": "line", "text": n["text"], "color": HudTheme.INK})
	# Crises beyond the one on the art card.
	var active: Array = _active_crises()
	var round_num: int = controller.get_current_round()
	for i in range(1, active.size()):
		var c: Dictionary = active[i]
		out.append({"kind": "chip", "text": tr("CRISIS_SIDEBAR") % [Loc.crisis_name(c).to_upper(), maxi(0, int(c["expires_round"]) - round_num)], "bg": HudTheme.RUST_DARK, "fg": HudTheme.BONE})
		for line in CrisisDeck.describe(c, true):
			out.append({"kind": "line", "text": str(line), "color": HudTheme.INK})
	# What the corp has adopted this run (#160): last, because every entry above is about the
	# book or the crisis in front of the player and this is the standing sheet.
	out.append_array(_policy_notes())
	if out.is_empty() and loop != null and loop.overlay_state == M0Loop.OVERLAY_CHAPTER_11 and controller != null:
		var a_ch11: Dictionary = controller.assess()
		out.append({"kind": "chip", "text": tr("CH11_EYEBROW"), "bg": HudTheme.RUST_DARK, "fg": HudTheme.BONE})
		out.append({"kind": "line", "text": tr("CH11_INSOLVENT") % [Loc.group_digits(int(a_ch11["total_debt"])), Loc.group_digits(int(a_ch11["liquidation_value"]))], "color": HudTheme.INK})
	return out


func _active_crises() -> Array:
	if loop == null or loop.crisis_deck == null:
		return []
	return loop.crisis_deck.active


## Fills a notes view (pooled chips and wrapping lines) and sizes its content.
func _notes_fill(n: Dictionary, entries: Array, width: float) -> void:
	var content: Control = n["view"]["content"]
	var chips: Array = n["chips"]
	var lines: Array = n["lines"]
	var ci: int = 0
	var li: int = 0
	var y: float = 0.0
	var spans: Array = []
	for e in entries:
		var top: float = y
		if str(e["kind"]) == "chip":
			if ci >= chips.size():
				chips.append(kit.tag(content, "NoteChip%d" % ci))
			var chip: HudKit.Plate = chips[ci]
			ci += 1
			chip.visible = true
			kit.set_tag(chip, str(e["text"]), e["bg"], e["fg"], width)
			chip.position = Vector2(0.0, y)
			y += chip.size.y + 4.0
			spans.append([top, top + chip.size.y])
		else:
			if li >= lines.size():
				var nl: Label = kit.label(content, "NoteLine%d" % li, HudTheme.ROLE_HINT, 14, PAPER_TEXT_COLOR)
				nl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				nl.vertical_alignment = VERTICAL_ALIGNMENT_TOP
				nl.set_meta(SCROLLS_META, settings.text_scale > 1.0)
				lines.append(nl)
			var l: Label = lines[li]
			li += 1
			l.visible = true
			l.text = str(e["text"])
			l.add_theme_color_override("font_color", e["color"])
			var h: float = HudKit.wrapped_height(l, l.text, width)
			l.position = Vector2(0.0, y)
			l.size = Vector2(width, h)
			y += h + 4.0
			spans.append([top, top + h])
	n["view"]["entries"] = spans
	for i in range(ci, chips.size()):
		(chips[i] as CanvasItem).visible = false
	for i in range(li, lines.size()):
		(lines[i] as CanvasItem).visible = false
	content.size = Vector2(width, maxf(0.0, y - 4.0))


func _card_fast_key() -> Array:
	var active: Array = _active_crises()
	var top_uid: int = int((active[0] as Dictionary).get("uid", -1)) if not active.is_empty() else -1
	var top_exp: int = int((active[0] as Dictionary).get("expires_round", -1)) if not active.is_empty() else -1
	var top_id: String = str((active[0] as Dictionary).get("id", "")) if not active.is_empty() else ""
	var f: GamepadFocus = hud.gamepad_focus
	var onb_id: String = onboarding.active_id() if onboarding != null else ""
	var rescue_phase: int = controller.rescue.phase if controller.rescue != null else -1
	var rescue_paid: int = controller.rescue.fee_paid if controller.rescue != null else -1
	var rescue_dep: Dictionary = controller.rescue.deposits if controller.rescue != null else {}
	var policy_cnt: int = controller.policies.picks.size() if controller.policies != null else -1
	var open_c: Dictionary = loop.open_contract()
	var debt: int = (controller.doomsday.principal_debt + controller.doomsday.accrued_burn + controller.doomsday.accrued_interest) if controller.doomsday != null else 0
	return [
		controller.get_instance_id(),
		controller.get_current_round(),
		hud.active_station,
		hud.active_commodity,
		hud.get_cargo_qty(hud.active_commodity),
		controller.get_total_cargo(),
		controller.cargo_capacity,
		f.last_rejection_reason,
		f.last_executed_order,
		loop.total_fills,
		active.size(),
		top_uid,
		top_exp,
		top_id,
		_modal_has_focus(),
		loop.overlay_state,
		int(loop.tab),
		_onb_hold,
		onb_id,
		_onb_shown.size(),
		Loc.current(),
		settings.text_scale,
		Palette.current(),
		controller.docked_at,
		controller.is_in_transit(),
		controller.cr,
		debt,
		controller.pending_bankruptcy,
		rescue_phase,
		rescue_paid,
		rescue_dep,
		policy_cnt,
		open_c.size(),
	]


func _refresh_card() -> void:
	var fast_key: Array = _card_fast_key()
	if not _card_dirty and fast_key == _card_fast_key_cache:
		return
	_card_dirty = false
	_card_fast_key_cache = fast_key
	var active: Array = _active_crises()
	var crisis: Dictionary = active[0] if not active.is_empty() else {}
	var held: String = tr("HUD_HELD") % [hud.get_cargo_qty(hud.active_commodity), Loc.commodity(hud.active_commodity), controller.get_total_cargo(), controller.cargo_capacity]
	var notes: Array = _card_notes()
	var round_num: int = controller.get_current_round()
	var crisis_sig: Array = []
	if not crisis.is_empty():
		crisis_sig = [crisis.get("uid", 0), crisis["tier"], Loc.crisis_name(crisis), maxi(0, int(crisis["expires_round"]) - round_num), CrisisDeck.describe(crisis, true)]
	if not _changed("card", [held, notes, crisis_sig, Loc.current()]):
		return
	_card_rebuild_count += 1
	var w: float = card_panel.size.x - 2.0 * (HudLayout.BORDER + HudLayout.PAD)
	var x0: float = HudLayout.BORDER + HudLayout.PAD
	var y: float = HudLayout.BORDER + 8.0
	var hl: Label = _card["held"]
	hl.text = held
	# Hold/cargo readouts live on the adjacent Order Ticket (TicketTotalValue / TicketHoldValue);
	# hide the duplicated CardHeld header while keeping HUD_HELD reachable in code.
	hl.visible = false
	var y1: float = y
	var bottom: float = card_panel.size.y - HudLayout.BORDER - 8.0
	var art: HudKit.Plate = _card["art"]
	var crisis_view: Dictionary = _card["crisis"]
	var notes_view: Dictionary = _card["notes"]["view"]
	var has_crisis: bool = not crisis.is_empty()
	art.visible = has_crisis
	(crisis_view["clip"] as Control).visible = has_crisis
	if has_crisis:
		var art_h: float = 120.0 if settings.text_scale < 1.1 else (100.0 if settings.text_scale < 1.2 else 84.0)
		art.position = Vector2(x0, y1)
		art.size = Vector2(art_h * 4.0 / 3.0, art_h)
		var cid: String = str(crisis.get("id", ""))
		var tex: Texture2D = CardArt.texture(cid)
		art.texture = tex
		art.hatch = (tex == null)
		art.queue_redraw()
		var al: Label = _card["art_l"]
		al.text = tr("HUD_CARD_ART")
		al.visible = (tex == null)
		al.position = Vector2.ZERO
		al.size = art.size
		var nx: float = x0 + art.size.x + 12.0
		var notes_clip: Control = notes_view["clip"]
		notes_clip.position = Vector2(nx, y1)
		notes_clip.size = Vector2(x0 + w - nx, art_h)
		_notes_fill(_card["notes"], notes, notes_clip.size.x)
		var cclip: Control = crisis_view["clip"]
		cclip.position = Vector2(x0, y1 + art_h + 6.0)
		cclip.size = Vector2(w, maxf(0.0, bottom - (y1 + art_h + 6.0)))
		var eb: Label = _card["eyebrow"]
		var nm: Label = _card["name"]
		var bd: Label = _card["body"]
		var tier_label: String = Loc.tier_label(str(crisis["tier"]), str(loop.crisis_deck.data.get("tiers", {}).get(str(crisis["tier"]), {}).get("label", crisis["tier"])))
		kit.fit_text(eb, tr("HUD_CRISIS_EYEBROW") % [tier_label, maxi(0, int(crisis["expires_round"]) - round_num)], w)
		kit.fit_text(nm, Loc.crisis_name(crisis), w)
		bd.text = " · ".join(PackedStringArray(CrisisDeck.describe(crisis, true)))
		var eh: float = HudKit.line_height(eb)
		var nh: float = HudKit.line_height(nm)
		var bh: float = HudKit.wrapped_height(bd, bd.text, w)
		eb.position = Vector2(0.0, 0.0)
		eb.size = Vector2(w, eh)
		nm.position = Vector2(0.0, eh)
		nm.size = Vector2(w, nh)
		bd.position = Vector2(0.0, eh + nh)
		bd.size = Vector2(w, bh)
		(crisis_view["content"] as Control).size = Vector2(w, eh + nh + bh)
	else:
		var notes_clip: Control = notes_view["clip"]
		notes_clip.position = Vector2(x0, y1)
		notes_clip.size = Vector2(w, maxf(0.0, bottom - y1))
		_notes_fill(_card["notes"], notes, w)



# --- Market tab: the quote board (a paper panel over the map) ---

var _board: Dictionary = {}
var _board_dirty: bool = true
var _board_fast_key_cache: Array = []
var _board_eval_count: int = 0

func _build_board() -> void:
	market_modal = _make_panel("BoardPanel", HudLayout.BOARD_RECT, "SidebarPanel")
	hud_container.add_child(market_modal)
	var p: Panel = market_modal
	market_highlight = HudTheme.make_focus_bar(p, FOCUS_BAR_PAPER_FILL, FOCUS_BAR_PAPER_EDGE)
	market_highlight.visible = true
	_board["eyebrow"] = kit.label(p, "BoardEyebrow", HudTheme.ROLE_LABEL, 12, HudTheme.RUST_DARK)
	_board["title"] = kit.label(p, "BoardTitle", HudTheme.ROLE_TITLE, 22, PAPER_TEXT_COLOR)
	_board["hint"] = kit.label(p, "BoardStick", HudTheme.ROLE_LABEL, 12, HudTheme.RUST_DARK, HORIZONTAL_ALIGNMENT_RIGHT)
	_board["rule"] = kit.plate(p, Rect2(), HudTheme.INK)
	_board["col_name"] = kit.label(p, "BoardColName", HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR)
	_board["col_bid"] = kit.label(p, "BoardColBid", HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_RIGHT)
	_board["col_ask"] = kit.label(p, "BoardColAsk", HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_RIGHT)
	_board["foot_rule"] = kit.plate(p, Rect2(), HudTheme.INK)
	_board["foot"] = kit.label(p, "BoardHint", HudTheme.ROLE_HINT, 14, PAPER_TEXT_COLOR)
	var rows: Array = []
	for i in Transit.COMMODITIES.size():
		rows.append({
			"marker": kit.label(p, "BoardMarker%d" % i, HudTheme.ROLE_LABEL, 14, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_CENTER),
			"name": kit.label(p, "BoardName%d" % i, HudTheme.ROLE_TITLE, 17, PAPER_TEXT_COLOR),
			"chip": kit.tag(p, "BoardTag%d" % i),
			"bid": kit.label(p, "BoardBid%d" % i, HudTheme.ROLE_READOUT, 17, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_RIGHT),
			"ask": kit.label(p, "BoardAsk%d" % i, HudTheme.ROLE_READOUT, 17, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_RIGHT),
			"bid_bar": kit.plate(p, Rect2(), HudTheme.SLATE, HudTheme.INK, 1.0),
			"ask_bar": kit.plate(p, Rect2(), HudTheme.SLATE, HudTheme.INK, 1.0),
		})
	_board["rows"] = rows


func _board_fast_key() -> Array:
	var mkt: StationMarket = loop.market if loop != null else null
	var world_id: int = mkt.world.get_instance_id() if (mkt != null and mkt.world != null) else 0
	var crisis_cnt: int = loop.crisis_deck.active.size() if (loop != null and loop.crisis_deck != null) else 0
	var rescue_phase: int = controller.rescue.phase if (controller != null and controller.rescue != null) else -1
	return [
		controller.get_instance_id() if controller != null else 0,
		hud.get_market_version(),
		mkt.get_instance_id() if mkt != null else 0,
		world_id,
		hud.active_station,
		hud.active_commodity,
		controller.get_current_round() if controller != null else 0,
		crisis_cnt,
		rescue_phase,
		Palette.current(),
		Loc.current(),
		settings.text_scale,
	]


func _refresh_board() -> void:
	var fast_key: Array = _board_fast_key()
	if not _board_dirty and fast_key == _board_fast_key_cache:
		_park_below_map_status(market_modal)
		_update_market_highlight()
		return
	_board_dirty = false
	_board_fast_key_cache = fast_key
	_board_eval_count += 1
	var st: String = hud.active_station
	var entries: Array = []
	for c in Transit.COMMODITIES:
		var e: Dictionary = {"c": c, "live": loop.market.has_book(st, c)}
		if e["live"]:
			var lad: Dictionary = loop.market.ladder(st, c, 1)
			e["bid"] = float(lad["best_bid"])
			e["ask"] = float(lad["best_ask"])
			var lad_bids: Array = lad.get("bids", [])
			var lad_asks: Array = lad.get("asks", [])
			e["bid_qty"] = float(lad_bids[0].get("quantity", 0)) if not lad_bids.is_empty() else 0.0
			e["ask_qty"] = float(lad_asks[0].get("quantity", 0)) if not lad_asks.is_empty() else 0.0
			var crisis_tag: String = loop.crisis_deck.tag_for(st, c) if loop.crisis_deck != null else ""
			var tag: String = crisis_tag
			# A squeezed, hoarded or auctioned book shows that tag in place of its pipeline tag
			# (the row has no room for both in the pseudo locale); the notes still list the pipeline.
			var pipe: String = ""
			var pipe_tone: String = "bad"
			var sq: String = loop.squeeze_tag(st, c)
			if sq != "":
				pipe = sq
				pipe_tone = "bad"
			else:
				var hd: String = loop.hoard_tag(st, c)
				if hd != "":
					pipe = hd
					var h_info: Dictionary = controller.world.hoard_on(st, c) if (controller != null and controller.world != null) else {}
					pipe_tone = "good" if str(h_info.get("phase", "")) == TitanCryoHydro.PHASE_RELEASING else "bad"
				else:
					var lv: String = loop.lever_tag(st, c)
					if lv != "":
						pipe = lv
						pipe_tone = "neutral" if (lv == tr("TAG_FORCED_SALE") or lv.begins_with(tr("TAG_SELL_PRESSURE").split(" ")[0])) else "bad"
					else:
						var auc: String = loop.auction_tag(st, c)
						if auc != "":
							pipe = auc
							pipe_tone = "neutral"
						else:
							var rsc: String = loop.rescue_tag(st, c)
							if rsc != "":
								pipe = rsc
								pipe_tone = "good" if rsc != tr("TAG_RESCUE_NO_ASK") else "bad"
							else:
								var pp: String = loop.pipeline_tag(st, c)
								if pp != "":
									pipe = pp
									pipe_tone = "good" if pp == tr("TAG_PIPELINE_YOURS") else "bad"
			if pipe != "":
				tag = pipe if tag == "" else "%s, %s" % [pipe, tag]
			e["tag"] = tag
			e["tag_tone"] = "bad" if crisis_tag != "" else pipe_tone
		else:
			e["base"] = float(Transit.BASE_PRICES[st][c])
			e["tag"] = tr("BOARD_BASE") % float(Transit.BASE_PRICES[st][c])
			e["tag_tone"] = "base"
		entries.append(e)
	var maker: String = Loc.maker_name(loop.market.maker_for(st), loop.market.world)
	if not _changed("board", [entries, st, hud.active_commodity, maker, Palette.current(), Loc.current()]):
		_park_below_map_status(market_modal)
		_update_market_highlight()
		return
	var p: Panel = market_modal
	var b: Dictionary = _board
	var tight: bool = settings.text_scale > 1.0
	var x0: float = HudLayout.BORDER + HudLayout.PAD
	var w: float = p.size.x - 2.0 * x0
	var y: float = HudLayout.BORDER + (5.0 if tight else 8.0)
	var eb: Label = b["eyebrow"]
	var ti: Label = b["title"]
	var hi: Label = b["hint"]
	hi.text = tr("BOARD_STICK")
	var hw: float = kit.natural_width(hi, hi.text)
	kit.fit_text(eb, tr("BOARD_EYEBROW") % [Loc.station(st).to_upper(), maker], w - hw - 8.0)
	ti.text = tr("BOARD_TITLE")
	var eh: float = HudKit.line_height(eb)
	if eb.autowrap_mode != TextServer.AUTOWRAP_OFF:
		eh = HudKit.wrapped_height(eb, eb.text, w - hw - 8.0)
	var th: float = HudKit.line_height(ti)
	eb.position = Vector2(x0, y)
	eb.size = Vector2(w - hw - 8.0, eh)
	ti.position = Vector2(x0, y + eh)
	ti.size = Vector2(kit.natural_width(ti, ti.text) + 2.0, th)
	hi.position = Vector2(x0 + w - hw, y + (eh + th - HudKit.line_height(hi)) * 0.5)
	hi.size = Vector2(hw, HudKit.line_height(hi))
	y += eh + th + (3.0 if tight else 6.0)
	var rule: HudKit.Plate = b["rule"]
	rule.position = Vector2(HudLayout.BORDER, y)
	rule.size = Vector2(p.size.x - 2.0 * HudLayout.BORDER, 2.0)
	y += 2.0 + (3.0 if tight else 6.0)
	var w_px: float = 0.0
	var rows: Array = b["rows"]
	for r in rows:
		w_px = maxf(w_px, kit.natural_width(r["bid"], "9999.9"))
	w_px = maxf(w_px, 64.0)
	var cn: Label = b["col_name"]
	var cb: Label = b["col_bid"]
	var ca: Label = b["col_ask"]
	cn.text = tr("BOARD_COL_COMMODITY")
	cb.text = Palette.BID_GLYPH + " " + tr("HUD_SIDE_BID")
	ca.text = Palette.ASK_GLYPH + " " + tr("HUD_SIDE_ASK")
	w_px = maxf(w_px, maxf(kit.natural_width(cb, cb.text), kit.natural_width(ca, ca.text)) + 2.0)
	var ch: float = HudKit.line_height(cn)
	var x_ask: float = x0 + w - 8.0 - w_px
	var x_bid: float = x_ask - 8.0 - w_px
	cn.position = Vector2(x0 + 8.0 + 16.0 + 8.0, y)
	cn.size = Vector2(maxf(0.0, x_bid - cn.position.x - 8.0), ch)
	cb.position = Vector2(x_bid, y)
	cb.size = Vector2(w_px, ch)
	ca.position = Vector2(x_ask, y)
	ca.size = Vector2(w_px, ch)
	y += ch + (2.0 if tight else 4.0)
	var mark_w: float = maxf(16.0, kit.natural_width((rows[0] as Dictionary)["marker"], tr("HUD_LADDER_MARKER")) + 2.0)
	var name_x: float = x0 + 8.0 + mark_w + 8.0
	cn.position.x = name_x
	cn.size.x = maxf(0.0, x_bid - name_x - 8.0)
	var name_w: float = x_bid - 8.0 - name_x
	var row_pad_v: float = 3.0 if tight else 5.0
	var maxq: float = 1.0
	for en in entries:
		if bool(en["live"]):
			maxq = maxf(maxq, maxf(float(en.get("bid_qty", 0.0)), float(en.get("ask_qty", 0.0))))
	for i in rows.size():
		var r: Dictionary = rows[i]
		var e: Dictionary = entries[i]
		var nm: Label = r["name"]
		kit.fit_text(nm, Loc.commodity(str(e["c"])), name_w)
		var chip: HudKit.Plate = r["chip"]
		var tag: String = str(e["tag"])
		chip.visible = tag != ""
		var nh: float = HudKit.line_height(nm)
		var name_nat: float = kit.natural_width(nm, Loc.commodity(str(e["c"])))
		var rh: float = maxf(26.0 if tight else 32.0, nh + 2.0 * row_pad_v)
		var chip_h: float = 0.0
		var chip_inline: bool = false
		var bidl: Label = r["bid"]
		var askl: Label = r["ask"]
		var live_row: bool = bool(e["live"])
		var vh: float = HudKit.line_height(bidl)
		var bar_h: float = 5.0 if tight else 6.0
		var live_floor: float = (row_pad_v + vh + 1.0 + bar_h + 2.0) if live_row else 0.0
		if tag != "":
			var tone: String = str(e.get("tag_tone", "bad" if live_row else "base"))
			var chip_bg: Color = HudTheme.SLATE
			var chip_fg: Color = HudTheme.BONE
			match tone:
				"good":
					chip_bg = HudTheme.TEAL_DARK
					chip_fg = HudTheme.BONE
				"neutral":
					chip_bg = HudTheme.OCHRE
					chip_fg = HudTheme.INK
				"bad":
					chip_bg = HudTheme.RUST_DARK
					chip_fg = HudTheme.BONE
			var inline_max: float = name_w - name_nat - 8.0
			if inline_max >= 64.0:
				kit.set_tag(chip, tag, chip_bg, chip_fg, inline_max)
				if chip.size.x <= inline_max + 0.5 and chip.size.y <= nh + 8.0:
					chip_inline = true
			if not chip_inline:
				kit.set_tag(chip, tag, chip_bg, chip_fg, name_w)
			chip_h = chip.size.y
			if chip_inline:
				rh = maxf(maxf(rh, live_floor), chip_h + 2.0 * row_pad_v)
			else:
				rh = maxf(rh + chip_h + 1.0, live_floor)
		elif live_row:
			rh = maxf(rh, live_floor)
		var mk: Label = r["marker"]
		var sel: bool = str(e["c"]) == hud.active_commodity
		mk.text = tr("HUD_LADDER_MARKER") if sel else ""
		mk.position = Vector2(x0 + 8.0, y)
		mk.size = Vector2(mark_w, rh)
		nm.position = Vector2(name_x, y + row_pad_v)
		nm.size = Vector2(name_nat + 2.0 if chip_inline else name_w, nh)
		if tag != "":
			if chip_inline:
				chip.position = Vector2(nm.position.x + name_nat + 8.0, y + (rh - chip_h) * 0.5)
			else:
				chip.position = Vector2(nm.position.x, y + row_pad_v + nh + 1.0)
		bidl.text = "%.1f" % float(e["bid"]) if live_row else "—"
		askl.text = "%.1f" % float(e["ask"]) if live_row else "—"
		bidl.position = Vector2(x_bid, y + row_pad_v)
		bidl.size = Vector2(w_px, vh)
		askl.position = Vector2(x_ask, y + row_pad_v)
		askl.size = Vector2(w_px, vh)
		var bid_bar: HudKit.Plate = r["bid_bar"]
		var ask_bar: HudKit.Plate = r["ask_bar"]
		bid_bar.visible = live_row
		ask_bar.visible = live_row
		if live_row:
			var bid_col: Color = Palette.bid_color()
			var ask_col: Color = Palette.ask_color()
			bid_bar.position = Vector2(x_bid, y + row_pad_v + vh + 1.0)
			bid_bar.size = Vector2(w_px, bar_h)
			bid_bar.fill = _depth_bar_track(bid_col)
			bid_bar.bar_color = bid_col
			bid_bar.bar_frac = float(e.get("bid_qty", 0.0)) / maxq
			bid_bar.queue_redraw()
			ask_bar.position = Vector2(x_ask, y + row_pad_v + vh + 1.0)
			ask_bar.size = Vector2(w_px, bar_h)
			ask_bar.fill = _depth_bar_track(ask_col)
			ask_bar.bar_color = ask_col
			ask_bar.bar_frac = float(e.get("ask_qty", 0.0)) / maxq
			ask_bar.queue_redraw()
		if sel:
			_board["sel_rect"] = Rect2(x0, y, w, rh)
		y += rh + (2.0 if tight else 4.0)
	var fr: HudKit.Plate = b["foot_rule"]
	fr.position = Vector2(HudLayout.BORDER, y + 1.0)
	fr.size = Vector2(p.size.x - 2.0 * HudLayout.BORDER, 2.0)
	var ft: Label = b["foot"]
	kit.fit_text(ft, tr("BOARD_HINT"), w)
	var fh: float = HudKit.line_height(ft)
	if ft.autowrap_mode != TextServer.AUTOWRAP_OFF:
		fh = HudKit.wrapped_height(ft, ft.text, w)
	var foot_gap: float = 5.0 if tight else 10.0
	ft.position = Vector2(x0, y + foot_gap)
	ft.size = Vector2(w, fh)
	p.size.y = y + foot_gap + fh + (6.0 if tight else 10.0)
	_park_below_map_status(p)
	_update_market_highlight()


## Floats a map panel just under the map status text (so neither hides the other),
## clamped in both position and height so its bottom never overlaps ticker_panel.
func _park_below_map_status(p: Panel) -> void:
	var min_y: float = HudLayout.MAP_RECT.position.y + 4.0
	var max_h: float = maxf(64.0, ticker_panel.position.y - 6.0 - min_y)
	p.size.y = minf(p.size.y, max_h)
	var top: float = HudLayout.MAP_RECT.position.y + map_label.position.y + map_label.size.y + 8.0
	var limit: float = ticker_panel.position.y - p.size.y - 6.0
	var want_y: float = maxf(top, HudLayout.BOARD_RECT.position.y) if top <= limit else limit
	p.position.y = clampf(want_y, min_y, maxf(min_y, limit))


func _update_market_highlight() -> void:
	if market_highlight == null or not _board.has("sel_rect"):
		return
	var r: Rect2 = _board["sel_rect"]
	if market_highlight.size != r.size:
		HudTheme.place_focus_bar(market_highlight, r)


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
				return loop.accept_station_contract(str(offers[offer_idx].get("id", "")))
	return false


# --- Modals: the title-band variant (Modal.dc.html variant A) ---

## Pooled body rows of the resolution modal.
var _res: Dictionary = {}
var _dim: HudKit.Plate = null
var _blocker: Control = null

## Width of a modal's 4:3 art frame (height is three quarters of it).
const MODAL_ART_W: float = 240.0

## Band colours by kind: [fill, text, accent].
const BANDS: Dictionary = {
	"alert": [HudTheme.RUST_DARK, HudTheme.BONE, HudTheme.RUST],
	"ochre": [HudTheme.OCHRE, HudTheme.INK, HudTheme.OCHRE_DARK],
	"teal": [HudTheme.TEAL_DARK, HudTheme.BONE, HudTheme.TEAL],
}


## A modal plate with its title band (eyebrow over title) and an action footer; returns the parts.
func _make_modal(name: String, rect: Rect2) -> Dictionary:
	var panel: Panel = _make_panel(name, rect, "ModalPanel")
	hud_container.add_child(panel)
	var band: HudKit.Plate = kit.plate(panel, Rect2(), BANDS["alert"][0])
	band.cut_size = 56.0
	var eyebrow: Label = kit.label(panel, name + "Eyebrow", HudTheme.ROLE_LABEL, 12, HudTheme.BONE)
	var title: Label = kit.label(panel, name + "Title", HudTheme.ROLE_DISPLAY, 40, HudTheme.BONE)
	var foot: HudKit.Plate = kit.plate(panel, Rect2(), HudTheme.INK)
	var actions: Array = []
	for i in 3:
		actions.append(kit.pad_glyph(panel, "%sAction%d" % [name, i], "", "", HudTheme.BONE))
	return {"panel": panel, "band": band, "eyebrow": eyebrow, "title": title, "foot": foot, "actions": actions}


func _build_modals() -> void:
	_dim = kit.plate(hud_container, Rect2(0.0, 64.0, 1280.0, 736.0), Color(HudTheme.INK.r, HudTheme.INK.g, HudTheme.INK.b, 0.55))
	_dim.name = "ModalDim"
	_dim.visible = false
	# The mouse trap: while a modal is up this swallows every click, header included, so
	# nothing behind the modal can be reached (the gamepad trap is M0Loop.dispatch_action).
	_blocker = Control.new()
	_blocker.name = "ModalBlocker"
	_blocker.position = Vector2.ZERO
	_blocker.size = HudLayout.VIEWPORT
	_blocker.mouse_filter = Control.MOUSE_FILTER_STOP
	_blocker.focus_mode = Control.FOCUS_NONE
	_blocker.visible = false
	hud_container.add_child(_blocker)
	var res: Dictionary = _make_modal("ResolutionPanel", HudLayout.MODAL_RECT)
	_res = res
	resolution_modal = res["panel"]
	resolution_focus_bar = HudTheme.make_focus_bar(resolution_modal, FOCUS_BAR_DARK_FILL, FOCUS_BAR_DARK_EDGE)
	var texts: Array = []
	for i in 8:
		var l: Label = kit.label(resolution_modal, "ResolutionText%d" % i, HudTheme.ROLE_BODY, 18, HUD_TEXT_COLOR)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.vertical_alignment = VERTICAL_ALIGNMENT_TOP
		l.set_meta(SCROLLS_META, false)
		texts.append(l)
	_res["texts"] = texts
	resolution_label = texts[0]
	var kvs: Array = []
	for i in 20:
		kvs.append({
			"key": kit.label(resolution_modal, "ResolutionKey%d" % i, HudTheme.ROLE_LABEL, 12, HudTheme.BONE_DIM),
			"value": kit.label(resolution_modal, "ResolutionValue%d" % i, HudTheme.ROLE_READOUT, 20, HUD_TEXT_COLOR, HORIZONTAL_ALIGNMENT_RIGHT),
		})
	_res["kvs"] = kvs
	# The 4:3 art frame of a crisis or run-end card (ArtCard.dc.html): hatched placeholder,
	# ink contour and a hard shadow. The shadow is its own plate, since a hatched plate clips.
	var art_shadow: HudKit.Plate = kit.plate(resolution_modal, Rect2(), HudTheme.INK)
	var art: HudKit.Plate = kit.plate(resolution_modal, Rect2(), HudTheme.PAPER_DEEP, HudTheme.INK, 4.0)
	art.hatch = true
	art.name = "ModalArt"
	_res["art_shadow"] = art_shadow
	_res["art"] = art
	var art_tex := TextureRect.new()
	art_tex.name = "ModalArtTexture"
	art_tex.clip_contents = true
	art_tex.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	art_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	art_tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	art_tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
	art_tex.focus_mode = Control.FOCUS_NONE
	art_tex.visible = false
	art.add_child(art_tex)
	_res["art_tex"] = art_tex
	_res["art_l"] = kit.label(art, "ModalArtLabel", HudTheme.ROLE_LABEL, 12, HudTheme.INK, HORIZONTAL_ALIGNMENT_CENTER)
	var perks: Array = []
	for i in 12:
		perks.append({
			"marker": kit.label(resolution_modal, "PerkMarker%d" % i, HudTheme.ROLE_LABEL, 14, HUD_TEXT_COLOR, HORIZONTAL_ALIGNMENT_CENTER),
			"tier": kit.label(resolution_modal, "PerkTier%d" % i, HudTheme.ROLE_LABEL, 12, HudTheme.BONE_DIM),
			"name": kit.label(resolution_modal, "PerkName%d" % i, HudTheme.ROLE_HINT, 16, HUD_TEXT_COLOR),
			"branch": kit.label(resolution_modal, "PerkBranch%d" % i, HudTheme.ROLE_LABEL, 12, HudTheme.BONE_DIM),
			"tag": kit.label(resolution_modal, "PerkTag%d" % i, HudTheme.ROLE_READOUT, 16, HUD_TEXT_COLOR, HORIZONTAL_ALIGNMENT_RIGHT),
		})
	_res["perks"] = perks
	sleep_modal = _make_panel("SleepBanner", HudLayout.BANNER_RECT, "BannerPanel")
	hud_container.add_child(sleep_modal)
	sleep_label = kit.label(sleep_modal, "SleepText", HudTheme.ROLE_TITLE, 22, HUD_TEXT_COLOR)
	sleep_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sleep_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	sleep_modal.visible = false
	settings_modal = _make_panel("SettingsPanel", HudLayout.MODAL_WIDE_RECT, "ModalPanel")
	hud_container.add_child(settings_modal)
	settings_view = SettingsView.new()
	settings_modal.add_child(settings_view)
	settings_view.setup(settings_menu, kit, Vector2(SETTINGS_MODAL_W, HudLayout.MODAL_WIDE_RECT.size.y + 60.0))
	settings_modal.visible = false
	resolution_modal.visible = false


## What the resolution modal shows: {eyebrow, title, band, wide, rows, actions}. A row is
## {"kind": "text"|"muted"|"kv"|"perk"|"start", ...}; an action is [button, caption].
func _resolution_model() -> Dictionary:
	if loop.overlay_state == M0Loop.OVERLAY_DEMO_COMPLETE:
		return _demo_complete_model()
	if loop.overlay_state == M0Loop.OVERLAY_CRISIS:
		return _crisis_model()
	if loop.overlay_state == M0Loop.OVERLAY_PIRACY:
		return _piracy_model()
	if loop.overlay_state == M0Loop.OVERLAY_SALVAGE:
		return _salvage_model()
	if loop.overlay_state == M0Loop.OVERLAY_CONTRACT:
		return _contract_model()
	if loop.overlay_state == M0Loop.OVERLAY_MONOPOLY:
		return _takeover_model()
	if loop.overlay_state == M0Loop.OVERLAY_POLICY:
		return _policy_model()
	if loop.overlay_state == M0Loop.OVERLAY_RESCUED:
		return _rescued_model()
	if loop.overlay_state == M0Loop.OVERLAY_SOVEREIGN_DECREE:
		return _sovereign_decree_model()
	if loop.overlay_state == M0Loop.OVERLAY_CHAPTER_11:
		var a: Dictionary = controller.assess()
		return {"eyebrow": tr("CH11_EYEBROW"), "title": tr("CH11_TITLE"), "band": "alert", "wide": false,
			"rows": [{"kind": "text", "text": tr("CH11_INSOLVENT") % [Loc.group_digits(int(a["total_debt"])), Loc.group_digits(int(a["liquidation_value"]))]}, {"kind": "muted", "text": tr("HUD_CLOCK_HALTED")}],
			"actions": [[tr("HUD_PAD_X"), tr("HUD_ACT_FILE")]]}
	if loop.collapse_phase == M0Loop.PHASE_HEARING:
		return _hearing_model()
	if loop.collapse_phase == M0Loop.PHASE_PERKS:
		return _perks_model()
	return _summary_model()


func _crisis_model() -> Dictionary:
	var c: Dictionary = loop.current_crisis()
	if c.is_empty():
		return {"eyebrow": "", "title": "", "band": "alert", "wide": true, "rows": [], "actions": []}
	var tier_label: String = Loc.tier_label(str(c["tier"]), str(loop.crisis_deck.data.get("tiers", {}).get(str(c["tier"]), {}).get("label", c["tier"])))
	var rows: Array = [{"kind": "text", "text": Loc.crisis_text(c)}, {"kind": "muted", "text": tr("CRISIS_DURATION") % [int(c["rounds"]), int(c["expires_round"])]}]
	for line in CrisisDeck.describe(c):
		rows.append({"kind": "text", "text": tr("HUD_BULLET") % str(line)})
	var queued_more: int = maxi(0, controller.crisis_deck.awaiting_ack.size() - 1) if (controller != null and controller.crisis_deck != null) else 0
	if queued_more > 0:
		rows.append({"kind": "muted", "text": tr("CRISIS_QUEUE_HINT") % queued_more})
	var dil: Dictionary = controller.crisis_deck.dilemma_for(str(c.get("id", ""))) if (controller != null and controller.crisis_deck != null) else {}
	var actions: Array = [[tr("HUD_PAD_A"), tr("HUD_ACT_ACK")]]
	if not dil.is_empty():
		var com_id: String = str(c.get("commodity", ""))
		var com_name: String = Loc.commodity(com_id)
		var target_station: String = str(c.get("station", "")).strip_edges().to_lower()
		var need_station: bool = target_station != "" and target_station != "*"
		var at_station: bool = controller != null and not controller.is_in_transit() and (not need_station or controller.docked_at.strip_edges().to_lower() == target_station)
		var need_qty: int = int(dil.get("relieve_qty", 5))
		var have_qty: int = int(controller.cargo.get(com_id, 0)) if controller != null else 0
		var reward_cr: int = int(dil.get("relieve_reward_cr", 650))
		var heat_relief: int = int(dil.get("heat_relief", 15))
		var can_relieve: bool = at_station and have_qty >= need_qty
		var relieve_branch: String = tr("CRISIS_RELIEVE_COST") % [need_qty, com_name]
		if need_station:
			relieve_branch += " @ " + Loc.station(target_station)
		rows.append({
			"kind": "perk",
			"cursor": loop.crisis_cursor == 0,
			"dim": not can_relieve,
			"branch_share": 0.34 if need_station else 0.28,
			"tier": "",
			"name": tr("CRISIS_ACT_RELIEVE"),
			"branch": relieve_branch,
			"tag": tr("CRISIS_RELIEVE_REWARD") % [reward_cr, heat_relief],
		})
		var fx: Dictionary = c.get("effects", {}) as Dictionary
		var price_pct: int = int(fx.get("price_bps", 0)) / 100
		var profiteer_tag: String = (tr("CRISIS_PROFITEER_PRICE") % price_pct) if price_pct > 0 else tr("CRISIS_PROFITEER_NO_RELIEF")
		rows.append({
			"kind": "perk",
			"cursor": loop.crisis_cursor == 1,
			"dim": false,
			"branch_share": 0.28,
			"tier": "",
			"name": tr("CRISIS_ACT_PROFITEER"),
			"branch": tr("CRISIS_PROFITEER_BRANCH"),
			"tag": profiteer_tag,
		})
		var a_label: String = tr("HUD_ACT_ACK") if loop.crisis_cursor == 1 else (tr("CRISIS_ACT_RELIEVE") if can_relieve else tr("HUD_ACT_LOCKED"))
		actions = [[tr("HUD_PAD_DPAD"), tr("HUD_ACT_SELECT")], [tr("HUD_PAD_A"), a_label]]
	rows.append({"kind": "muted", "text": tr("HUD_CLOCK_HALTED")})
	return {"eyebrow": tr("HUD_CRISIS_MODAL_EYEBROW") % tier_label, "title": Loc.crisis_name(c), "band": "alert", "wide": true, "art": tr("HUD_CARD_ART"), "art_id": str(c.get("id", "")), "rows": rows,
		"actions": actions}


func _piracy_model() -> Dictionary:
	var pending: Dictionary = loop.pending_piracy
	var raw_demand = pending.get("demand", {})
	var demand: Dictionary = raw_demand if raw_demand is Dictionary else {}
	var opts: Dictionary = loop.piracy_options()
	if demand.is_empty() or opts.is_empty():
		return {"eyebrow": tr("PIRACY_EYEBROW"), "title": tr("PIRACY_TITLE_FALLBACK"), "band": "alert", "wide": true, "rows": [], "actions": []}
	var origin: String = Loc.station(str(pending.get("origin", "")))
	var dest: String = Loc.station(str(pending.get("destination", "")))
	var com: String = Loc.commodity(str(demand.get("commodity", "")))
	var qty: int = int(demand.get("cargo_qty", 0))
	var val: int = int(demand.get("cargo_value", 0))
	var choices: Dictionary = opts["choices"]
	var c_pay: Dictionary = choices["pay"]
	var c_surr: Dictionary = choices["surrender"]
	var c_fight: Dictionary = choices["fight"]
	var rows: Array = [
		{"kind": "text", "text": tr("PIRACY_BODY") % [origin, dest, qty, com, Loc.group_digits(val)]},
		{
			"kind": "perk",
			"cursor": loop.piracy_cursor == 0,
			"dim": not bool(c_pay.get("enabled", false)),
			"branch_share": 0.30,
			"tier": "",
			"name": tr("PIRACY_ACT_PAY"),
			"branch": tr("PIRACY_BRANCH_PAY"),
			"tag": tr("PIRACY_TAG_PAY") % Loc.group_digits(int(c_pay.get("cost_cr", 0))),
		},
		{
			"kind": "perk",
			"cursor": loop.piracy_cursor == 1,
			"dim": not bool(c_surr.get("enabled", false)),
			"branch_share": 0.30,
			"tier": "",
			"name": tr("PIRACY_ACT_SURRENDER"),
			"branch": tr("PIRACY_BRANCH_SURRENDER"),
			"tag": tr("PIRACY_TAG_SURRENDER") % int(c_surr.get("loss_qty", 0)),
		},
		{
			"kind": "perk",
			"cursor": loop.piracy_cursor == 2,
			"dim": not bool(c_fight.get("enabled", false)),
			"branch_share": 0.30,
			"tier": "",
			"name": tr("PIRACY_ACT_FIGHT"),
			"branch": tr("PIRACY_BRANCH_FIGHT") % [int(c_fight.get("escape_bps", 5000)) / 100, Piracy.FIGHT_DELAY[0], Piracy.FIGHT_DELAY[1]],
			"tag": tr("PIRACY_TAG_FIGHT") % int(c_fight.get("loss_qty", 0)),
		},
	]
	if bool(pending.get("ransom_only", false)):
		rows.append({"kind": "muted", "text": tr("PIRACY_RANSOM_ONLY")})
	rows.append({"kind": "muted", "text": tr("HUD_CLOCK_HALTED")})
	var sponsor: String = str(pending.get("sponsor", ""))
	var title: String = Loc.maker_name(sponsor, loop.market.world) if (sponsor != "" and int(demand.get("traced", 0)) > 0) else tr("PIRACY_TITLE_FALLBACK")
	return {
		"eyebrow": tr("PIRACY_EYEBROW"),
		"title": title,
		"band": "alert",
		"wide": true,
		"art": tr("HUD_CARD_ART"),
		"art_id": "pirate_raid",
		"rows": rows,
		"actions": [
			[tr("HUD_PAD_DPAD"), tr("HUD_ACT_SELECT")],
			[tr("HUD_PAD_A"), tr("HUD_ACT_EXECUTE")],
		],
	}


func _salvage_model() -> Dictionary:
	var st: String = str(loop.pending_salvage.get("station", controller.docked_at if controller != null else ""))
	var st_name: String = Loc.station(st) if st != "" else ""
	var rnd: int = int(loop.pending_salvage.get("round", controller.get_current_round() if controller != null else 0))
	var rows: Array = [
		{"kind": "text", "text": tr("SALVAGE_BODY") % [st_name, rnd]},
		{
			"kind": "perk",
			"cursor": loop.salvage_cursor == 0,
			"dim": false,
			"branch_share": 0.30,
			"tier": "",
			"name": tr("SALVAGE_ACT_RECOVER"),
			"branch": tr("SALVAGE_BRANCH_RISK"),
			"tag": tr("SALVAGE_TAG_REWARD"),
		},
		{
			"kind": "perk",
			"cursor": loop.salvage_cursor == 1,
			"dim": false,
			"branch_share": 0.30,
			"tier": "",
			"name": tr("SALVAGE_ACT_IGNORE"),
			"branch": tr("SALVAGE_BRANCH_SAFE"),
			"tag": tr("SALVAGE_TAG_SAFE"),
		},
		{"kind": "muted", "text": tr("HUD_CLOCK_HALTED")},
	]
	return {
		"eyebrow": tr("SALVAGE_EYEBROW"),
		"title": st_name if st_name != "" else tr("SALVAGE_TITLE_FALLBACK"),
		"band": "ochre",
		"wide": true,
		"art": tr("HUD_CARD_ART"),
		"art_id": "salvage_beacon",
		"rows": rows,
		"actions": [
			[tr("HUD_PAD_DPAD"), tr("HUD_ACT_SELECT")],
			[tr("HUD_PAD_A"), tr("HUD_ACT_EXECUTE")],
			[tr("HUD_PAD_B"), tr("HUD_ACT_DISMISS")],
		],
	}


## The defense contract offer modal (Epic 3 task 4): what is asked, what it pays,
## what a miss costs, and when Ares squeezes. A accepts, B declines.
func _contract_model() -> Dictionary:
	var o: Dictionary = loop.current_offer()
	if o.is_empty():
		return {"eyebrow": "", "title": "", "band": "ochre", "wide": true, "rows": [], "actions": []}
	var w: Barons = controller.world
	var id: String = str(o["baron"])
	var p: Dictionary = w.def(id).get("params", {})
	var com: String = Loc.commodity(str(o["commodity"]))
	var qty: int = int(o["qty"])
	var value: int = qty * int(o["unit_px"])
	return {"eyebrow": tr("CONTRACT_EYEBROW"), "title": Loc.maker_name(id, loop.market.world), "band": "ochre", "wide": true,
		"rows": [
			{"kind": "text", "text": tr("CONTRACT_BODY") % [qty, com, Loc.station(str(w.def(id).get("anchor", ""))), int(o["due_round"])]},
			{"kind": "text", "text": tr("CONTRACT_PAY") % [int(o["unit_px"]), value]},
			{"kind": "text", "text": tr("CONTRACT_PENALTY") % (value * int(p.get("contract_penalty_bps", 0)) / 10000)},
			{"kind": "text", "text": tr("CONTRACT_SQUEEZE") % [int(p.get("squeeze_window_rounds", 0)), qty, com, int(p.get("squeeze_price_bps_max", 0)) / 100]},
			{"kind": "muted", "text": tr("HUD_CLOCK_HALTED")}],
		"actions": [[tr("HUD_PAD_A"), tr("HUD_ACT_ACCEPT")], [tr("HUD_PAD_B"), tr("HUD_ACT_DECLINE")]]}


## The Policy Committee modal (#160 section 9): a granted pick, mandatory (A adopts, there is no
## B). Rows reuse the perk screen's `perk` kind: one per node the player can take now, then the
## nodes an owned policy forecloses, dimmed and tagged EXCLUDED (the cursor never lands on them).
## The cursor row's description follows as one muted line, so the height is bounded by the rows.
func _policy_model() -> Dictionary:
	var ps: PolicyState = controller.policies
	if ps == null:
		return {"eyebrow": "", "title": "", "band": "teal", "wide": true, "rows": [], "actions": []}
	var tree: Parachutes = ps.tree()
	var rows: Array = []
	var desc: String = ""
	var offers: int = 0
	for pr in loop.policy_rows():
		var node: Dictionary = tree.perks[str(pr["id"])]
		var offered: bool = str(pr["state"]) == "offer"
		var cursor: bool = offered and offers == loop.policy_cursor
		if offered:
			offers += 1
		var tag: String = tr("POLICY_TAG_EXCLUDED")
		if offered:
			tag = tr("POLICY_TAG_FORK") if _policy_is_fork(node) else tr("POLICY_TAG_ROOT")
		rows.append({"kind": "perk", "cursor": cursor, "dim": not offered, "branch_share": 0.34, "tier": "", "name": Loc.policy_name(node), "branch": Loc.policy_branch(str(node["branch"])), "tag": tag})
		if cursor:
			desc = Loc.policy_desc(node)
	if desc != "":
		rows.append({"kind": "muted", "text": desc})
	rows.append({"kind": "muted", "text": tr("HUD_CLOCK_HALTED")})
	if onboarding != null and onboarding.active_id() == "policy":
		rows.push_front({"kind": "text", "text": _onb_text("ONB_POLICY_1")})
	return {"eyebrow": tr("POLICY_EYEBROW") % [ps.picks.size() + 1, _policy_total(tree)], "title": tr("POLICY_TITLE"), "band": "teal", "wide": true, "rows": rows,
		"actions": [[tr("HUD_PAD_DPAD"), tr("HUD_ACT_SELECT")], [tr("HUD_PAD_A"), tr("HUD_ACT_ADOPT")]]}


## A fork is a capstone (it needs its root and shuts out its sibling); a root needs nothing.
func _policy_is_fork(node: Dictionary) -> bool:
	return not (node["requires"] as Array).is_empty()


## Picks a run can earn: the milestones plus the first takeover (the "n" of "n OF n").
func _policy_total(tree: Parachutes) -> int:
	return tree.milestones.size() + (1 if tree.takeover_pick else 0)


## The held-policy chip and the adopted names under it (desk notes): once anything has been
## granted, and after a filing too (POLICIES 0/n, the rescinded policies gone).
func _policy_notes() -> Array:
	var out: Array = []
	var ps: PolicyState = controller.policies
	if ps == null or not ps.has_granted():
		return out
	out.append({"kind": "chip", "text": tr("POLICY_CARD_CHIP") % [ps.picks.size(), _policy_total(ps.tree())], "bg": HudTheme.TEAL_DARK, "fg": HudTheme.BONE})
	for id in ps.picks:
		out.append({"kind": "line", "text": tr("HUD_BULLET") % Loc.policy_name(ps.tree().perks[id]), "color": HudTheme.INK})
	return out


func _summary_model() -> Dictionary:
	var r: Dictionary = loop.run_summary()
	var rows: Array = [
		{"kind": "kv", "key": tr("SUM_CAUSE"), "value": _cause_text(str(r["reason"]))},
		{"kind": "kv", "key": tr("SUM_NET_WORTH"), "value": tr("HUD_CR_VALUE") % Loc.group_digits(int(r["net_worth"]))},
		{"kind": "kv", "key": tr("SUM_PEAK"), "value": tr("HUD_CR_VALUE") % Loc.group_digits(int(r["peak_net_worth"]))},
		{"kind": "kv", "key": tr("SUM_ROUNDS"), "value": str(int(r["rounds_survived"]))}]
	# The Rescue Project's own numbers (#32): the win's stats, or how far a lost run got.
	rows.append_array(_rescue_summary_rows(r))
	# The severance calculation: per filing, the peak-net-worth share, per broken baron, total.
	if int(r["severance_filings"]) > 0:
		rows.append({"kind": "kv", "key": tr("SUM_SEV_FILINGS") % [int(r["severance_filings"]), Parachutes.SEVERANCE_PER_FILING], "value": tr("SUM_SEV_VALUE") % int(r["severance_filings_pts"])})
	rows.append({"kind": "kv", "key": tr("SUM_SEV_PEAK") % ("%.1f" % (float(Parachutes.SEVERANCE_NET_WORTH_BPS) / 100.0)), "value": tr("SUM_SEV_VALUE") % int(r["severance_peak_pts"])})
	rows.append({"kind": "kv", "key": tr("SUM_SEV_ROUNDS") % [int(r.get("severance_rounds", 0)), Parachutes.SEVERANCE_PER_ROUND], "value": tr("SUM_SEV_VALUE") % int(r.get("severance_rounds_pts", 0))})
	# A win holds every baron, so its three named rows would be the same three each time: one
	# aggregate row keeps the rescue's own rows on screen at 130% text.
	var is_win: bool = str(r["reason"]) == "rescued"
	var broken_ids: Array = [] if is_win else r["broken_ids"]
	for id in broken_ids:
		rows.append({"kind": "kv", "key": tr("SUM_SEV_BARON") % [Loc.maker_name(str(id), loop.market.world), Parachutes.SEVERANCE_PER_BARON], "value": tr("SUM_SEV_VALUE") % Parachutes.SEVERANCE_PER_BARON})
	if broken_ids.is_empty() and int(r["barons_broken"]) > 0:
		rows.append({"kind": "kv", "key": tr("SUM_SEV_BARONS") % [int(r["barons_broken"]), Parachutes.SEVERANCE_PER_BARON], "value": tr("SUM_SEV_VALUE") % int(r["barons_severance"])})
	# The Rescue Project's Severance (#32): the win bonus, or the per-phase consolation of a lost run.
	if int(r.get("severance_rescue_pts", 0)) > 0:
		rows.append({"kind": "kv", "key": tr("SUM_SEV_RESCUE"), "value": tr("SUM_SEV_VALUE") % int(r["severance_rescue_pts"])})
	if int(r.get("severance_consolation_pts", 0)) > 0:
		rows.append({"kind": "kv", "key": tr("SUM_SEV_CONSOLATION") % [int(r["rescue_phases_done"]), int(r["rescue_phases_total"])], "value": tr("SUM_SEV_VALUE") % int(r["severance_consolation_pts"])})
	if int(r.get("severance_sovereign_pts", 0)) > 0:
		rows.append({"kind": "kv", "key": tr("SUM_SEV_SOVEREIGN"), "value": tr("SUM_SEV_VALUE") % int(r["severance_sovereign_pts"])})
	rows.append({"kind": "kv", "key": tr("SUM_SEVERANCE"), "value": tr("SUM_SEVERANCE_VALUE") % [int(r["severance_awarded"]), int(r["severance_balance"])]})
	var is_buyout: bool = str(r["reason"]) == "sovereign_buyout"
	var is_demo: bool = str(r["reason"]) == "demo_limit"
	var won: bool = is_win or is_buyout
	var eyebrow_key: String = "RESC_SUM_EYEBROW" if is_win else ("SUM_SOV_BUYOUT_EYEBROW" if is_buyout else ("DEMO_SUM_EYEBROW" if is_demo else "SUM_EYEBROW"))
	var title_key: String = "RESC_SUM_TITLE" if is_win else ("SUM_SOV_BUYOUT_TITLE" if is_buyout else ("DEMO_SUM_TITLE" if is_demo else "SUM_TITLE"))
	var band_kind: String = "teal" if (won or is_demo) else "alert"
	var art_id: String = "card_earth" if (won or is_demo) else "cme_flare"
	return {"eyebrow": tr(eyebrow_key), "title": tr(title_key), "band": band_kind, "wide": true, "art": tr("SUM_ART"), "art_id": art_id,
		"rows": rows, "actions": [[tr("HUD_PAD_A"), tr("HUD_ACT_PARACHUTES")]]}


## The monopoly / Baron takeover summary state (Epic 3 task 9, design doc 5.4): every baron held. The
## Sol System Rescue that turns this into the run win is #32, so A only continues.
func _takeover_model() -> Dictionary:
	return TakeoverModal.takeover_model(loop, controller)



## The rescue rows of the run summary: a win's round, clock left and counter (the phases, units
## hauled and CR paid are on the rescued modal: the summary is already the tallest screen), or on a lost run
## with a project the phase it reached.
func _rescue_summary_rows(r: Dictionary) -> Array:
	return TakeoverModal.rescue_summary_rows(r)


func _sovereign_decree_model() -> Dictionary:
	return CommissionModal.sovereign_decree_model(loop, controller)


func _demo_complete_model() -> Dictionary:
	var r: Dictionary = loop.run_summary()
	var rows: Array = [
		{"kind": "text", "text": tr("DEMO_COMPLETE_BODY")},
		{"kind": "kv", "key": tr("SUM_ROUNDS"), "value": str(int(r.get("rounds_survived", 90)))},
		{"kind": "kv", "key": tr("SUM_NET_WORTH"), "value": tr("HUD_CR_VALUE") % Loc.group_digits(int(r.get("net_worth", 0)))},
		{"kind": "kv", "key": tr("SUM_PEAK"), "value": tr("HUD_CR_VALUE") % Loc.group_digits(int(r.get("peak_net_worth", 0)))},
		{"kind": "muted", "text": tr("DEMO_WISHLIST_PROMPT")}
	]
	return {"eyebrow": tr("DEMO_SUM_EYEBROW"), "title": tr("DEMO_SUM_TITLE"), "band": "teal", "wide": true,
		"rows": rows, "actions": [[tr("HUD_PAD_A"), tr("HUD_ACT_CONTINUE")]]}


## The win modal (#32, design 6.1): wide and teal like the monopoly summary. A goes on to the
## run summary, then the Golden Parachutes perks and a new run.
func _rescued_model() -> Dictionary:
	return TakeoverModal.rescued_model(loop, controller)


func _hearing_model() -> Dictionary:
	return CommissionModal.hearing_model(loop, controller)


func _perks_model() -> Dictionary:
	var rows: Array = []
	var perk_rows: Array = loop.perk_rows()
	for i in perk_rows.size():
		var row: Dictionary = perk_rows[i]
		var tag: String = tr("PERK_OWNED") if bool(row["owned"]) else ("%d" % int(row["cost"]) if bool(row["can_buy"]) else tr("PERK_LOCKED") % int(row["cost"]))
		rows.append({"kind": "perk", "cursor": i == loop.perk_cursor, "tier": tr("HUD_PERK_TIER") % int(row["tier"]), "name": Loc.perk_name(row), "branch": Loc.perk_branch(str(row["branch"])), "tag": tag})
	rows.append({"kind": "start", "cursor": loop.perk_cursor >= perk_rows.size(), "text": tr("PERK_START")})
	if onboarding != null and onboarding.active_id() == "perks":
		rows.push_front({"kind": "text", "text": _onb_text("ONB_PERKS_1")})
	return {"eyebrow": tr("PERKS_EYEBROW") % controller.profile.severance_points, "title": tr("PERKS_TITLE"), "band": "teal", "wide": true, "rows": rows,
		"actions": [[tr("HUD_PAD_DPAD"), tr("HUD_ACT_SELECT")], [tr("HUD_PAD_A"), tr("HUD_ACT_BUY")], [tr("HUD_PAD_B"), tr("HUD_ACT_BACK")]]}


## Lays a title band, its footer actions and returns the y where the body starts. `m` is the
## parts of _make_modal; sets the band, eyebrow, title and the pad-glyph actions.
func _layout_band(m: Dictionary, width: float, eyebrow: String, title: String, band: String, actions: Array) -> float:
	var colors: Array = BANDS[band]
	var bd: HudKit.Plate = m["band"]
	var eb: Label = m["eyebrow"]
	var ti: Label = m["title"]
	bd.fill = colors[0]
	bd.cut = colors[2]
	eb.add_theme_color_override("font_color", colors[1])
	ti.add_theme_color_override("font_color", colors[1])
	var pad: float = 24.0
	var inner: float = width - 2.0 * HudLayout.BORDER - 2.0 * pad
	eb.text = eyebrow
	kit.fit_text(eb, eyebrow, inner - 48.0)
	var eh: float = HudKit.line_height(eb)
	if eb.autowrap_mode != TextServer.AUTOWRAP_OFF:
		eh = HudKit.wrapped_height(eb, eyebrow, inner - 48.0)
	var tw: float = kit.fit_text(ti, title, inner - 48.0)
	var th: float = HudKit.line_height(ti)
	if ti.autowrap_mode != TextServer.AUTOWRAP_OFF:
		th = HudKit.wrapped_height(ti, title, inner - 48.0)
	var band_h: float = 12.0 + eh + th + 12.0
	var x0: float = HudLayout.BORDER
	bd.position = Vector2(x0, x0)
	bd.size = Vector2(width - 2.0 * x0, band_h)
	bd.queue_redraw()
	eb.position = Vector2(x0 + pad, x0 + 12.0)
	eb.size = Vector2(inner - 48.0, eh)
	ti.position = Vector2(x0 + pad, x0 + 12.0 + eh)
	ti.size = Vector2(inner - 48.0 if ti.autowrap_mode != TextServer.AUTOWRAP_OFF else tw + 2.0, th)
	return x0 + band_h


## Footer: a rule and the right-aligned pad actions. `y` is the footer top; returns the modal height.
func _layout_footer(m: Dictionary, width: float, y: float, actions: Array) -> float:
	var foot: HudKit.Plate = m["foot"]
	var hosts: Array = m["actions"]
	var total: float = 0.0
	var tallest: float = 22.0
	for i in hosts.size():
		var host: Control = hosts[i]
		host.visible = i < actions.size()
		if i < actions.size():
			kit.set_pad_glyph(host, actions[i][0], actions[i][1], HudTheme.BONE)
			total += host.size.x + (20.0 if total > 0.0 else 0.0)
			tallest = maxf(tallest, host.size.y)
	foot.visible = not actions.is_empty()
	foot.position = Vector2(HudLayout.BORDER, y)
	foot.size = Vector2(width - 2.0 * HudLayout.BORDER, 2.0)
	var x: float = width - HudLayout.BORDER - 24.0 - total
	for i in actions.size():
		var host: Control = hosts[i]
		host.position = Vector2(x, y + 2.0 + 12.0 + (tallest - host.size.y) * 0.5)
		x += host.size.x + 20.0
	return y + 2.0 + 12.0 + tallest + 12.0 + HudLayout.BORDER if not actions.is_empty() else y + HudLayout.BORDER


const RESOLUTION_MAX_HEIGHT: float = 712.0
var _res_scroll: float = 0.0
var _res_max_scroll: float = 0.0
var _res_state_key: Array = []
var _res_last_cursor_key: Array = []
var _res_row_rects: Dictionary = {}
var _res_action_rects: Array = []


## Handles vertical scroll and mouse clicks on ResolutionPanel rows and footer actions.
func handle_resolution_mouse_event(event: InputEvent) -> bool:
	if resolution_modal == null or not resolution_modal.visible or not (event is InputEventMouseButton):
		return false
	var mb := event as InputEventMouseButton
	if not mb.pressed:
		return false
	var local_pos: Vector2 = mb.position - resolution_modal.position
	if is_inside_tree():
		local_pos = resolution_modal.get_global_transform_with_canvas().affine_inverse() * mb.position
	if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
		if _res_max_scroll > 0.0:
			_res_scroll = maxf(0.0, _res_scroll - 36.0)
			_sig.erase("resolution")
			_refresh_resolution()
			return true
		return false
	if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
		if _res_max_scroll > 0.0:
			_res_scroll = minf(_res_max_scroll, _res_scroll + 36.0)
			_sig.erase("resolution")
			_refresh_resolution()
			return true
		return false
	if mb.button_index == MOUSE_BUTTON_LEFT:
		return handle_resolution_mouse_click(local_pos)
	return false


func handle_resolution_mouse_click(local_pos: Vector2) -> bool:
	if resolution_modal == null or not resolution_modal.visible or loop == null:
		return false
	for entry in _res_action_rects:
		var r: Rect2 = entry["rect"]
		if r.has_point(local_pos):
			return loop.dispatch_action(str(entry["action"]))
	for row_idx in _res_row_rects:
		var rect: Rect2 = _res_row_rects[row_idx]
		if rect.has_point(local_pos):
			var idx: int = int(row_idx)
			if loop.overlay_state == M0Loop.OVERLAY_COLLAPSED and loop.collapse_phase == M0Loop.PHASE_PERKS:
				loop.perk_cursor = idx
				return loop.dispatch_action(M0Loop.ACT_SUBMIT)
			if loop.overlay_state == M0Loop.OVERLAY_COLLAPSED and loop.collapse_phase == M0Loop.PHASE_HEARING:
				loop.hearing_cursor = idx
				return loop.dispatch_action(M0Loop.ACT_SUBMIT)
			if loop.overlay_state == M0Loop.OVERLAY_POLICY:
				loop.policy_cursor = idx
				return loop.dispatch_action(M0Loop.ACT_SUBMIT)
			if loop.overlay_state == M0Loop.OVERLAY_SOVEREIGN_DECREE:
				loop.sovereign_cursor = idx
				return loop.dispatch_action(M0Loop.ACT_SUBMIT)
			if loop.overlay_state == M0Loop.OVERLAY_CRISIS and not loop.current_crisis_dilemma().is_empty():
				loop.crisis_cursor = idx
				return loop.dispatch_action(M0Loop.ACT_SUBMIT)
			if loop.overlay_state == M0Loop.OVERLAY_SALVAGE:
				loop.salvage_cursor = idx
				return loop.dispatch_action(M0Loop.ACT_SUBMIT)
			if loop.overlay_state == M0Loop.OVERLAY_PIRACY:
				loop.piracy_cursor = idx
				return loop.dispatch_action(M0Loop.ACT_SUBMIT)
	return false


func _action_for_pad_glyph(pad_btn: String) -> String:
	if pad_btn == tr("HUD_PAD_B"):
		return M0Loop.ACT_CANCEL
	if pad_btn == tr("HUD_PAD_X"):
		return M0Loop.ACT_CHAPTER_11
	if pad_btn == tr("HUD_PAD_A"):
		return M0Loop.ACT_SUBMIT
	return ""


func _refresh_resolution() -> void:
	resolution_modal.visible = loop.overlay_state != M0Loop.OVERLAY_NONE
	if not resolution_modal.visible:
		resolution_label.text = ""
		_res_scroll = 0.0
		_res_max_scroll = 0.0
		_res_state_key = []
		_res_last_cursor_key = []
		_res_row_rects.clear()
		_res_action_rects.clear()
		_res["cursor_rect"] = Rect2()
		_res_was_visible = false
		_res_drop_born = -1.0
		_sig.erase("resolution")
		return
	var state_key: Array = [loop.overlay_state, loop.collapse_phase]
	if state_key != _res_state_key:
		_res_state_key = state_key
		_res_scroll = 0.0
		_res_last_cursor_key = []
	if not _res_was_visible:
		_res_was_visible = true
		_res_drop_born = ui_time if motion_active() else -1.0
	var model: Dictionary = _resolution_model()
	if not _changed("resolution", [model, _res_scroll, Loc.current(), Palette.current()]):
		if _apply_modal_drop(resolution_modal, _res_base_pos, _res_drop_born):
			_res_drop_born = -1.0
		return
	var texts: Array = _res["texts"]
	var kvs: Array = _res["kvs"]
	var perks: Array = _res["perks"]
	var rect: Rect2 = HudLayout.MODAL_WIDE_RECT if bool(model["wide"]) else HudLayout.MODAL_RECT
	var w: float = rect.size.x
	var band_bottom: float = _layout_band(_res, w, str(model["eyebrow"]), str(model["title"]), str(model["band"]), model["actions"])
	var y: float = band_bottom
	var x0: float = HudLayout.BORDER + 24.0
	var inner: float = w - 2.0 * x0
	y += 18.0
	# A 4:3 art frame (crisis or audit interrupt, run-end card) takes the left of the body;
	# the text rows flow in the column beside it.
	var art_on: bool = model.has("art")
	var art_plate: HudKit.Plate = _res["art"]
	var art_shadow: HudKit.Plate = _res["art_shadow"]
	var art_tex: TextureRect = _res["art_tex"]
	var art_l: Label = _res["art_l"]
	art_plate.visible = art_on
	art_shadow.visible = art_on
	var bx: float = x0
	var binner: float = inner
	var art_bottom: float = y
	if art_on:
		art_plate.position = Vector2(x0, y)
		art_plate.size = Vector2(MODAL_ART_W, MODAL_ART_W * 3.0 / 4.0)
		var tex: Texture2D = CardArt.texture(str(model.get("art_id", "")))
		art_plate.hatch = (tex == null)
		art_plate.queue_redraw()
		art_shadow.position = art_plate.position + HudTheme.SHADOW_OFFSET
		art_shadow.size = art_plate.size
		art_tex.texture = tex
		art_tex.visible = (tex != null)
		art_tex.position = Vector2(4.0, 4.0)
		art_tex.size = Vector2(maxf(0.0, art_plate.size.x - 8.0), maxf(0.0, art_plate.size.y - 8.0))
		art_l.visible = (tex == null)
		if tex == null:
			kit.fit_text(art_l, str(model["art"]), art_plate.size.x - 24.0)
			var art_lh: float = HudKit.wrapped_height(art_l, art_l.text, art_plate.size.x - 24.0) if art_l.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(art_l)
			art_l.position = Vector2(12.0, (art_plate.size.y - art_lh) * 0.5)
			art_l.size = Vector2(art_plate.size.x - 24.0, art_lh)
		bx = x0 + MODAL_ART_W + 20.0
		binner = inner - MODAL_ART_W - 20.0
		art_bottom = y + art_plate.size.y + HudTheme.SHADOW_OFFSET.y
	var ti: int = 0
	var ki: int = 0
	var pi: int = 0
	var perks_below_art: bool = false
	var cursor_rect: Rect2 = Rect2()
	_res_row_rects.clear()
	var perk_row_num: int = 0
	var body_nodes: Array = []
	for r in model["rows"]:
		match str(r["kind"]):
			"text", "muted":
				if ti >= texts.size():
					continue
				var l: Label = texts[ti]
				ti += 1
				l.visible = true
				l.text = str(r["text"])
				l.add_theme_color_override("font_color", HudTheme.BONE_DIM if str(r["kind"]) == "muted" else HUD_TEXT_COLOR)
				var rx: float = x0 if perks_below_art else bx
				var rinner: float = inner if perks_below_art else binner
				var h: float = HudKit.wrapped_height(l, l.text, rinner)
				l.position = Vector2(rx, y)
				l.size = Vector2(rinner, h)
				body_nodes.append(l)
				y += h + 8.0
			"kv":
				if ki >= kvs.size():
					continue
				var kv: Dictionary = kvs[ki]
				ki += 1
				var k: Label = kv["key"]
				var v: Label = kv["value"]
				k.visible = true
				v.visible = true
				k.text = str(r["key"])
				v.text = str(r["value"])
				# The value may take what its key leaves (a long cause line, a short key), but
				# never less than a third of the column; the key is then fitted to the rest.
				var vmax: float = maxf(binner * 0.34, binner - kit.natural_width(k, k.text) - 14.0)
				var vw: float = kit.fit_text(v, v.text, vmax)
				var vh: float = HudKit.wrapped_height(v, v.text, vmax) if v.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(v)
				kit.fit_text(k, k.text, binner - vw - 14.0)
				var kh: float = HudKit.line_height(k)
				if k.autowrap_mode != TextServer.AUTOWRAP_OFF:
					kh = HudKit.wrapped_height(k, k.text, binner - vw - 14.0)
				var rh: float = maxf(kh, vh)
				k.position = Vector2(bx, y + (rh - kh) * 0.5 + 2.0)
				k.size = Vector2(binner - vw - 12.0, kh)
				v.position = Vector2(bx + binner - vw - 2.0, y)
				v.size = Vector2(vw + 2.0, vh)
				body_nodes.append(k)
				body_nodes.append(v)
				y += rh + 8.0
			"perk", "start":
				if pi >= perks.size():
					continue
				if art_on and not perks_below_art:
					y = maxf(y, art_bottom) + 6.0
					perks_below_art = true
				var pr: Dictionary = perks[pi]
				pi += 1
				for key in ["marker", "tier", "name", "branch", "tag"]:
					(pr[key] as CanvasItem).visible = true
				var mk: Label = pr["marker"]
				var nm: Label = pr["name"]
				mk.text = tr("HUD_LADDER_MARKER") if bool(r["cursor"]) else ""
				var mark_w: float = maxf(16.0, kit.natural_width(mk, tr("HUD_LADDER_MARKER")) + 2.0)
				var is_perk: bool = str(r["kind"]) == "perk"
				var tr_l: Label = pr["tier"]
				var br: Label = pr["branch"]
				var tg: Label = pr["tag"]
				tr_l.text = str(r.get("tier", ""))
				br.text = str(r.get("branch", ""))
				tg.text = str(r.get("tag", ""))
				# A policy row drops the tier column: ROOT / FORK says the same, and the 27-character
				# names need the room at 130% in the pseudo locale.
				var has_tier: bool = is_perk and str(r.get("tier", "")) != ""
				var w_tier: float = maxf(kit.natural_width(tr_l, tr("HUD_PERK_TIER") % 9), kit.natural_width(tr_l, tr_l.text)) + 8.0 if has_tier else 0.0
				var w_tag: float = maxf(maxf(0.0 if r.has("branch_share") else kit.natural_width(tg, tr("PERK_LOCKED") % 999), kit.natural_width(tg, tg.text)), 80.0) if is_perk else 0.0
				var w_branch: float = minf(kit.natural_width(br, br.text) + 8.0, inner * float(r.get("branch_share", 0.3))) if is_perk else 0.0
				var x: float = x0 + 4.0 + mark_w + 8.0
				var tx: float = x
				x += w_tier + (8.0 if has_tier else 0.0)
				var name_w: float = inner - (x - x0) - w_tag - w_branch - 24.0 if is_perk else inner - (x - x0)
				var name_text: String = str(r["name"]) if is_perk else str(r["text"])
				kit.fit_text(nm, name_text, name_w)
				var nm_h: float = HudKit.wrapped_height(nm, name_text, name_w) if nm.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(nm)
				var br_h: float = 0.0
				# The branch is fitted into its column (narrower type before it would wrap), so a long
				# branch name in the pseudo locale cannot run past the column into the tag.
				if is_perk:
					kit.fit_text(br, br.text, w_branch)
					br_h = HudKit.wrapped_height(br, br.text, w_branch) if br.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(br)
				var tg_h: float = HudKit.line_height(tg)
				var rh: float = maxf(30.0, maxf(maxf(nm_h, br_h), tg_h) + 8.0)
				mk.position = Vector2(x0 + 4.0, y)
				mk.size = Vector2(mark_w, rh)
				tr_l.position = Vector2(tx, y + (rh - HudKit.line_height(tr_l)) * 0.5)
				tr_l.size = Vector2(w_tier, HudKit.line_height(tr_l))
				nm.position = Vector2(x, y + (rh - nm_h) * 0.5)
				nm.size = Vector2(name_w, nm_h)
				br.position = Vector2(x0 + inner - w_tag - w_branch - 12.0, y + (rh - br_h) * 0.5)
				br.size = Vector2(w_branch, br_h)
				tg.position = Vector2(x0 + inner - w_tag - 4.0, y + (rh - tg_h) * 0.5)
				tg.size = Vector2(w_tag, tg_h)
				for key in ["tier", "branch", "tag"]:
					(pr[key] as CanvasItem).visible = is_perk
				for key in ["marker", "tier", "name", "branch", "tag"]:
					body_nodes.append(pr[key])
				# A dimmed row (a policy an owned one forecloses) reads as unavailable; the pooled
				# labels take their own colours back on any other row.
				var dim: bool = bool(r.get("dim", false))
				nm.add_theme_color_override("font_color", HudTheme.BONE_DIM if dim else HUD_TEXT_COLOR)
				tg.add_theme_color_override("font_color", HudTheme.BONE_DIM if dim else HUD_TEXT_COLOR)
				mk.add_theme_color_override("font_color", HUD_TEXT_COLOR)
				var row_r := Rect2(x0, y, inner, rh)
				if not dim:
					_res_row_rects[perk_row_num] = row_r
				perk_row_num += 1
				if bool(r["cursor"]):
					cursor_rect = row_r
				y += rh + 4.0
	for i in range(ti, texts.size()):
		(texts[i] as CanvasItem).visible = false
	for i in range(ki, kvs.size()):
		(kvs[i]["key"] as CanvasItem).visible = false
		(kvs[i]["value"] as CanvasItem).visible = false
	for i in range(pi, perks.size()):
		for key in ["marker", "tier", "name", "branch", "tag"]:
			(perks[i][key] as CanvasItem).visible = false
	y = maxf(y, art_bottom) + 6.0
	var h_total: float = _layout_footer(_res, w, y, model["actions"])
	var foot_h: float = h_total - y
	var cursor_key: Array = [loop.perk_cursor, loop.hearing_cursor, loop.policy_cursor, loop.sovereign_cursor, loop.crisis_cursor, loop.salvage_cursor, loop.piracy_cursor]
	var cursor_moved: bool = cursor_key != _res_last_cursor_key
	_res_last_cursor_key = cursor_key
	if h_total > RESOLUTION_MAX_HEIGHT:
		_res_max_scroll = h_total - RESOLUTION_MAX_HEIGHT
		h_total = RESOLUTION_MAX_HEIGHT
		var foot_y: float = h_total - foot_h
		if cursor_moved and cursor_rect.size != Vector2.ZERO:
			if cursor_rect.position.y - _res_scroll < band_bottom:
				_res_scroll = cursor_rect.position.y - band_bottom
			elif cursor_rect.end.y - _res_scroll > foot_y:
				_res_scroll = cursor_rect.end.y - foot_y
		_res_scroll = clampf(_res_scroll, 0.0, _res_max_scroll)
		_layout_footer(_res, w, foot_y, model["actions"])
		if art_on:
			art_plate.position.y -= _res_scroll
			art_shadow.position.y -= _res_scroll
			art_plate.visible = art_plate.position.y >= band_bottom - 2.0 and art_plate.position.y + art_plate.size.y <= foot_y + 2.0
			art_shadow.visible = art_plate.visible
		for bn in body_nodes:
			var ctrl := bn as Control
			ctrl.position.y -= _res_scroll
			if ctrl.visible and (ctrl.position.y < band_bottom - 2.0 or ctrl.position.y + ctrl.size.y > foot_y + 2.0):
				ctrl.visible = false
		if cursor_rect.size != Vector2.ZERO:
			cursor_rect.position.y -= _res_scroll
			if cursor_rect.position.y < band_bottom - 2.0 or cursor_rect.position.y + cursor_rect.size.y > foot_y + 2.0:
				cursor_rect = Rect2()
		var shifted_rects: Dictionary = {}
		for rk in _res_row_rects:
			var rr: Rect2 = _res_row_rects[rk]
			rr.position.y -= _res_scroll
			if rr.position.y >= band_bottom - 2.0 and rr.end.y <= foot_y + 2.0:
				shifted_rects[rk] = rr
		_res_row_rects = shifted_rects
	else:
		_res_max_scroll = 0.0
		_res_scroll = 0.0
	_sig["resolution"] = var_to_str([model, _res_scroll, Loc.current(), Palette.current()])
	_res_action_rects.clear()
	var act_hosts: Array = _res["actions"]
	var actions_list: Array = model["actions"]
	for i in mini(act_hosts.size(), actions_list.size()):
		var host: Control = act_hosts[i]
		if not host.visible:
			continue
		var act_id: String = _action_for_pad_glyph(str(actions_list[i][0]))
		if act_id != "":
			_res_action_rects.append({"rect": Rect2(host.position, host.size).grow(6.0), "action": act_id})
	resolution_modal.size = Vector2(w, h_total)
	_res_base_pos = Vector2(rect.position.x, maxf(72.0, 64.0 + (736.0 - h_total) * 0.5))
	if _apply_modal_drop(resolution_modal, _res_base_pos, _res_drop_born):
		_res_drop_born = -1.0
	_res["cursor_rect"] = cursor_rect
	var perks_on: bool = (loop.overlay_state == M0Loop.OVERLAY_COLLAPSED and (loop.collapse_phase == M0Loop.PHASE_PERKS or loop.collapse_phase == M0Loop.PHASE_HEARING)) or loop.overlay_state == M0Loop.OVERLAY_POLICY or loop.overlay_state == M0Loop.OVERLAY_SOVEREIGN_DECREE or loop.overlay_state == M0Loop.OVERLAY_SALVAGE or loop.overlay_state == M0Loop.OVERLAY_PIRACY or (loop.overlay_state == M0Loop.OVERLAY_CRISIS and not loop.current_crisis_dilemma().is_empty())
	resolution_focus_bar.visible = perks_on and cursor_rect.size != Vector2.ZERO
	if resolution_focus_bar.visible and resolution_focus_bar.size != cursor_rect.size:
		HudTheme.place_focus_bar(resolution_focus_bar, cursor_rect)


func _refresh_sleep() -> void:
	sleep_modal.visible = loop.sleep_pause_active and controller.sim_clock.paused
	if not sleep_modal.visible:
		sleep_label.text = ""
		_sig.erase("sleep")
		return
	var text: String = "%s\n%s" % [tr("SLEEP_NOTICE"), tr("SLEEP_PRESS_START")]
	if not _changed("sleep", [text, Loc.current()]):
		return
	sleep_label.text = text
	var w: float = HudLayout.BANNER_RECT.size.x - 40.0
	var h: float = HudKit.wrapped_height(sleep_label, text, w)
	sleep_label.position = Vector2(20.0, 16.0)
	sleep_label.size = Vector2(w, h)
	sleep_modal.size = Vector2(HudLayout.BANNER_RECT.size.x, h + 32.0)


## Width of the settings modal: two cards (Preferences, Controls) side by side (#193).
const SETTINGS_MODAL_W: float = 1000.0

func _refresh_settings() -> void:
	settings_modal.visible = settings_menu.is_open
	if not settings_modal.visible:
		_settings_was_visible = false
		_settings_drop_born = -1.0
		_sig.erase("settings_modal")
		return
	if not _settings_was_visible:
		_settings_was_visible = true
		_settings_drop_born = ui_time if motion_active() else -1.0
	if not _changed("settings_modal", [settings_menu.cursor, settings_menu.listening_action, settings_menu.message, settings.to_dict(), Loc.current()]):
		if _apply_modal_drop(settings_modal, _settings_base_pos, _settings_drop_born):
			_settings_drop_born = -1.0
		return
	# The modal is as tall as its cards need (never shorter than the 460 px design), so
	# larger text grows it instead of clipping the rows.
	var w: float = SETTINGS_MODAL_W
	settings_view.size = Vector2(w, settings_view.size.y)
	var h_total: float = maxf(HudLayout.MODAL_WIDE_RECT.size.y + 60.0, settings_view.required_height())
	settings_view.size = Vector2(w, h_total)
	settings_modal.size = Vector2(w, h_total)
	_settings_base_pos = Vector2((HudLayout.VIEWPORT.x - w) * 0.5, maxf(72.0, 64.0 + (736.0 - h_total) * 0.5))
	if _apply_modal_drop(settings_modal, _settings_base_pos, _settings_drop_born):
		_settings_drop_born = -1.0
	settings_view.refresh()


# --- Toasts: trading fills, rejected orders and GalNet alerts (Toast.dc.html) ---

## The toast model: UI time only, never the sim clock (see ToastTray).
var toasts := ToastTray.new()
var _toast_rows: Array = []
const TOAST_RIGHT: float = 1264.0
const TOAST_TOP: float = 76.0
const TOAST_MAX_W: float = 460.0
const TOAST_GAP: float = 10.0
const TOAST_BORDER: float = 3.0


func _build_toasts() -> void:
	for i in ToastTray.MAX_VISIBLE:
		var host := Control.new()
		host.name = "Toast%d" % i
		host.mouse_filter = Control.MOUSE_FILTER_IGNORE
		host.focus_mode = Control.FOCUS_NONE
		host.visible = false
		hud_container.add_child(host)
		var shadow: HudKit.Plate = kit.plate(host, Rect2(), HudTheme.INK)
		var frame: HudKit.Plate = kit.plate(host, Rect2(), HudTheme.INK)
		var chip: HudKit.Plate = kit.plate(frame, Rect2(), HudTheme.OCHRE)
		var kind: Label = kit.label(chip, "ToastKind%d" % i, HudTheme.ROLE_LABEL, 12, HudTheme.INK, HORIZONTAL_ALIGNMENT_CENTER)
		var body: HudKit.Plate = kit.plate(frame, Rect2(), HudTheme.BONE)
		var text: Label = kit.label(body, "ToastText%d" % i, HudTheme.ROLE_HINT, 15, HudTheme.INK)
		text.autowrap_mode = TextServer.AUTOWRAP_OFF
		_toast_rows.append({"host": host, "shadow": shadow, "frame": frame, "chip": chip, "kind": kind, "body": body, "text": text})
	if hud != null:
		if not hud.headline_emitted.is_connected(_on_headline_toast):
			hud.headline_emitted.connect(_on_headline_toast)
		if hud.gamepad_focus != null and not hud.gamepad_focus.order_rejected.is_connected(_on_rejected_toast):
			hud.gamepad_focus.order_rejected.connect(_on_rejected_toast)


## A trading fill becomes a FILLED toast and a GalNet warning or critical alert a NOTICE
## toast. Presentation only: the headline was already posted by the sim-side code.
func _on_headline_toast(item: Dictionary) -> void:
	var key: String = str(item.get("key", ""))
	if key == "HL_FILL":
		toasts.push(ToastTray.KIND_FILLED, Loc.format("TOAST_FILL", item["args"]))
	elif key == "HL_RESCUE_REFUSED":
		toasts.push(ToastTray.KIND_REJECTED, hud.headline_text(item))  # the Rescue Project refused a delivery, and why
	elif key == "HL_RESCUE_DELIVER":
		toasts.push(ToastTray.KIND_FILLED, hud.headline_text(item))
	elif key == "HL_RESCUE_PHASE" or key == "HL_RESCUE_OPEN":
		toasts.push(ToastTray.KIND_INFO, hud.headline_text(item))  # a phase is a toast and a ticker line, never a modal
	elif ["WARNING", "CRITICAL"].has(str(item.get("severity", ""))):
		toasts.push(ToastTray.KIND_INFO, hud.headline_text(item))


func _on_rejected_toast(_reason: String, _payload: Dictionary) -> void:
	var msg: String = hud.gamepad_focus.get_rejection_message()
	if msg != "":
		toasts.push(ToastTray.KIND_REJECTED, msg)


static func _toast_kind_style(kind: String) -> Array:
	match kind:
		ToastTray.KIND_REJECTED:
			return ["TOAST_REJECTED", HudTheme.RUST, HudTheme.BONE]
		ToastTray.KIND_INFO:
			return ["TOAST_NOTICE", HudTheme.TEAL, HudTheme.BONE]
	return ["TOAST_FILLED", HudTheme.OCHRE, HudTheme.INK]


func _refresh_toasts() -> void:
	var live: Array = toasts.toasts
	var sig: Array = [Loc.current(), settings.text_scale]
	for t in live:
		sig.append([t["kind"], t["text"]])
	var relayout: bool = _changed("toasts", sig)
	var y: float = TOAST_TOP
	for i in _toast_rows.size():
		var r: Dictionary = _toast_rows[i]
		var host: Control = r["host"]
		host.visible = i < live.size() and not _modal_has_focus()
		if i >= live.size() or not host.visible:
			continue
		var t: Dictionary = live[i]
		var kind_l: Label = r["kind"]
		var text_l: Label = r["text"]
		var chip: HudKit.Plate = r["chip"]
		var body: HudKit.Plate = r["body"]
		var frame: HudKit.Plate = r["frame"]
		var shadow: HudKit.Plate = r["shadow"]
		var style: Array = _toast_kind_style(str(t["kind"]))
		if relayout or host.size == Vector2.ZERO:
			kind_l.text = tr(str(style[0]))
			kind_l.add_theme_color_override("font_color", style[2])
			chip.fill = style[1]
			chip.queue_redraw()
			var kw: float = kit.natural_width(kind_l, kind_l.text) + 20.0
			var tmax: float = TOAST_MAX_W - kw - 3.0 * TOAST_BORDER - 24.0
			var tw: float = kit.fit_text(text_l, str(t["text"]), tmax)
			var wraps: bool = text_l.autowrap_mode != TextServer.AUTOWRAP_OFF
			var th: float = HudKit.wrapped_height(text_l, str(t["text"]), tmax) if wraps else HudKit.line_height(text_l)
			# Always a wrapping label (a one-line text is given its own width plus slack), so a
			# line that needs the second row really wraps.
			text_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			text_l.vertical_alignment = VERTICAL_ALIGNMENT_TOP
			# The label's cached minimum width is still the unwrapped line's until it re-shapes;
			# size would be clamped up to it.
			HudKit.refresh_theme(text_l)
			var h: float = th + 12.0 + 2.0 * TOAST_BORDER
			var w: float = kw + 3.0 * TOAST_BORDER + tw + 24.0
			frame.size = Vector2(w, h)
			shadow.position = HudTheme.SHADOW_OFFSET
			shadow.size = frame.size
			chip.position = Vector2(TOAST_BORDER, TOAST_BORDER)
			chip.size = Vector2(kw, h - 2.0 * TOAST_BORDER)
			kind_l.position = Vector2.ZERO
			kind_l.size = chip.size
			body.position = Vector2(2.0 * TOAST_BORDER + kw, TOAST_BORDER)
			body.size = Vector2(w - 3.0 * TOAST_BORDER - kw, h - 2.0 * TOAST_BORDER)
			text_l.position = Vector2(12.0, 6.0)
			text_l.size = Vector2(tmax if wraps else tw + 4.0, th)
			host.size = frame.size + HudTheme.SHADOW_OFFSET
			frame.queue_redraw()
			body.queue_redraw()
		host.position = Vector2(TOAST_RIGHT - frame.size.x - HudTheme.SHADOW_OFFSET.x, y)
		# The design's stepped pop (filled, notice) and shake (rejected) while the toast is young.
		host.pivot_offset = frame.size * 0.5
		if settings.reduced_motion:
			host.scale = Vector2.ONE
		else:
			var step: int = ToastTray.anim_step(float(t["age"]))
			if str(t["kind"]) == ToastTray.KIND_REJECTED:
				host.scale = Vector2.ONE
				host.position.x += ToastTray.shake_offset(step)
			else:
				host.scale = Vector2.ONE * ToastTray.pop_scale(step)
		y += frame.size.y + TOAST_GAP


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



# --- The tactical map, drawn on the map panel ---

## Depth cues on the tilted map: the far half of an orbit is fainter, the near half heavier.
## Orbit lines are a trailing wake: full ink at the body, fading to 0 alpha over the full turn
## behind it (opposite the direction of travel). Thin: 1.5 px, the active rust ring 2 px.
const MAP_WAKE_WIDTH: float = 1.5
const MAP_WAKE_ACTIVE_WIDTH: float = 2.0
const MAP_WAKE_SEGMENTS: int = 128

## Maps a point of the map model's screen space (SolTacticalMap, circular orbits around
## MAP_CENTER) to map-panel px: the orbit system is foreshortened into the 3a ellipses.
func _map_point(model: Vector2) -> Vector2:
	var d: Vector2 = model - SolTacticalMap.MAP_CENTER
	return HudLayout.MAP_ORIGIN - HudLayout.MAP_RECT.position + Vector2(d.x * HudLayout.MAP_STRETCH.x, d.y * HudLayout.MAP_STRETCH.y)


func _map_center() -> Vector2:
	return _map_point(SolTacticalMap.MAP_CENTER)


## An orbit around the Sun (a circle of the model, an ellipse on screen) as a wake behind the
## body at panel point `body`: see _draw_wake.
func _draw_orbit(radius: float, color: Color, body: Vector2, active: bool = false) -> void:
	_draw_wake(_map_center(), Vector2(radius * HudLayout.MAP_STRETCH.x, radius * HudLayout.MAP_STRETCH.y), color, body, active)


## One draw_polyline_colors call: the ellipse starts at the body at full alpha and runs backward
## around the orbit, alpha falling linearly to 0 as it returns to the body (no seam, no near/far
## split). Bodies move counter-clockwise on screen (the display angle theta grows with the
## round; screen point = c + (rx cos theta, -ry sin theta)), so the wake behind a body at theta0
## runs theta0 - t * TAU for t from 0 to 1.
func _draw_wake(c: Vector2, radii: Vector2, color: Color, body: Vector2, active: bool) -> void:
	var d: Vector2 = body - c
	var theta0: float = atan2(-d.y / radii.y, d.x / radii.x)
	var pts := PackedVector2Array()
	var cols := PackedColorArray()
	for i in MAP_WAKE_SEGMENTS + 1:
		var t: float = float(i) / float(MAP_WAKE_SEGMENTS)
		var th: float = theta0 - t * TAU
		pts.append(c + Vector2(cos(th) * radii.x, -sin(th) * radii.y))
		cols.append(Color(color, 1.0 - t))
	tactical_map_panel.draw_polyline_colors(pts, cols, MAP_WAKE_ACTIVE_WIDTH if active else MAP_WAKE_WIDTH, true)


## The orbital plane as a faint disc behind the rings: three flat elliptical bands from the
## paper tone near the Sun to a slightly deeper one at the rim, so the plane reads as a tilted
## disc without any glossy gradient. Palette tokens only. Cached until geometry or palette changes.
const ORBIT_PLANE_BANDS: Array = [[1.0, 0.45], [0.62, 0.3], [0.3, 0.15]]
const ORBIT_PLANE_SEGMENTS: int = 64
var _orbit_plane_cache_key: Array = []
var _orbit_plane_polys: Array[PackedVector2Array] = []
var _orbit_plane_colors: Array[Color] = []
var _orbit_plane_build_count: int = 0


func _ensure_orbit_plane_cache() -> void:
	var c: Vector2 = _map_center()
	var rim: float = tactical_map.get_orbit_radius_px("ceres") + 16.0
	var panel_size: Vector2 = tactical_map_panel.size if tactical_map_panel != null else Vector2.ZERO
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


func _draw_orbit_plane() -> void:
	_ensure_orbit_plane_cache()
	for i in _orbit_plane_polys.size():
		tactical_map_panel.draw_colored_polygon(_orbit_plane_polys[i], _orbit_plane_colors[i])


## -1 at the far (top) edge of the orbital plane, +1 at the near (bottom) edge, for a panel point.
func _map_depth(p: Vector2) -> float:
	var half: float = (tactical_map.get_orbit_radius_px("ceres") + 16.0) * HudLayout.MAP_STRETCH.y
	return clampf((p.y - _map_center().y) / half, -1.0, 1.0)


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
		tactical_map_panel.draw_multiline(casing_pts, HudTheme.INK, width + 4.0, true)
	if not dash_pts.is_empty():
		tactical_map_panel.draw_multiline(dash_pts, color, width, true)


## Label boxes for the station names on the foreshortened map: the first of eight spots
## around each node (then rows further out) that stays inside the panel and clear of every
## node, the Sun, the route card and earlier labels. `placed` starts with the boxes already
## taken (the SOL tag, the card) and gains each label's box. Fixed spot order and station
## order, no randomness: the same round always draws the same labels.
func _map_label_offsets(discs: Dictionary, widths: Dictionary, font: Font, fs: int, placed: Array, texts: Dictionary = {}, short_texts: Dictionary = {}, failed: Array = [], wrapped: Dictionary = {}) -> Dictionary:
	var ascent: float = font.get_ascent(fs)
	var height: float = ascent + font.get_descent(fs)
	var bounds: Rect2 = _map_label_bounds()
	var out: Dictionary = {}
	for st in discs:
		var chosen: Rect2 = Rect2()
		var tries: Array = [str(texts.get(st, ""))]
		if short_texts.has(st):
			tries.append(str(short_texts[st]))  # the bare name, when the long tag fits nowhere
		for attempt in tries.size():
			if attempt > 0:
				texts[st] = tries[attempt]
				widths[st] = font.get_string_size(tries[attempt], HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			var wd: float = float(widths[st])
			var spots: Array = _map_label_spots(wd, height)
			if attempt == 0:
				out[st] = spots[0]
			for off in spots:
				var b := Rect2(Vector2(discs[st]) + off + Vector2(0.0, -ascent), Vector2(wd, height)).grow(1.0)
				if _map_label_fits(b, st, discs, placed, bounds):
					out[st] = off
					chosen = b
					break
			if chosen.size != Vector2.ZERO:
				break
		if chosen.size == Vector2.ZERO:
			# No single-line spot fits: try the label on two lines, broken at the space nearest the middle.
			for txt in tries:
				var parts: PackedStringArray = _wrap_label_in_two(str(txt))
				if parts.size() != 2:
					continue
				var w2: float = maxf(font.get_string_size(parts[0], HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x, font.get_string_size(parts[1], HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
				var box_h: float = 2.0 * height + MAP_LABEL_LINE_GAP
				for off in _map_label_spots(w2, height, 3):
					var b2 := Rect2(Vector2(discs[st]) + off + Vector2(0.0, -ascent), Vector2(w2, box_h)).grow(1.0)
					if _map_label_fits(b2, st, discs, placed, bounds):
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


const MAP_LABEL_LINE_GAP: float = 2.0


## `text` broken at the space nearest its middle: ["LUNA FUEL", "DEPOT"]. Empty when it has no space.
static func _wrap_label_in_two(text: String) -> PackedStringArray:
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
func _map_label_spots(wd: float, height: float, reach: int = 0) -> Array:
	var near: float = SolTacticalMap.STATION_NODE_RADIUS_PX + 4.0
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
func _map_label_bounds() -> Rect2:
	var bottom: float = tactical_map_panel.size.y - 8.0 - HudLayout.TICKER_RECT.size.y
	if ticker_panel != null and ticker_panel.size.y > HudLayout.TICKER_RECT.size.y:
		# At larger text sizes the ticker strip grows upward over the map's foot.
		bottom = minf(bottom, ticker_panel.position.y - tactical_map_panel.position.y - 6.0)
	return Rect2(Vector2(8.0, 8.0), Vector2(tactical_map_panel.size.x - 16.0, bottom - 8.0))


func _map_label_fits(box: Rect2, own: String, discs: Dictionary, placed: Array, bounds: Rect2) -> bool:
	if not bounds.encloses(box):
		return false
	var r_node: float = SolTacticalMap.STATION_NODE_RADIUS_PX + 1.0
	for st in discs:
		if SolTacticalMap.circle_hits_rect(Vector2(discs[st]), r_node if st != own else SolTacticalMap.STATION_NODE_RADIUS_PX, box):
			return false
	if SolTacticalMap.circle_hits_rect(_map_center(), SolTacticalMap.SOL_NODE_RADIUS_PX + 1.0, box):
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
func map_layout(round_num: int, site_tag: bool = true) -> Dictionary:
	var font: Font = HudTheme.role_font(HudTheme.ROLE_LABEL)
	var fs: int = scaled_size(MAP_FONT_SIZE)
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
		discs[st] = _map_point(tactical_map.get_station_screen_pos(st, round_num))
		var t: String = Loc.station(st).to_upper()
		if st == docked:
			t = tr("MAP_DOCKED_TAG") % t
		if st == rescue_site:
			t = tr("MAP_RESCUE_TAG") % t  # the open phase's build site (#32), like the docked tag
		texts[st] = t
		widths[st] = font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	# The route card takes the first corner that leaves every label a place; the docked tag
	# is long (pseudo-locale, 130%), so it may fall back to the bare name, since the rust
	# node, its dashed ring and the rust ink already say docked.
	var short_texts: Dictionary = {}
	if docked != "" and texts.has(docked):
		short_texts[docked] = Loc.station(docked).to_upper()
	if rescue_site != "" and texts.has(rescue_site):
		short_texts[rescue_site] = Loc.station(rescue_site).to_upper()
	var spots: Array = _route_card_spots(discs)
	if spots.is_empty():
		spots = [null]
	var placed: Array = []
	var boxes: Dictionary = {}
	var offsets: Dictionary = {}
	var final_texts: Dictionary = texts
	var wrapped: Dictionary = {}
	var sol_pos: Vector2 = Vector2.ZERO
	var sol_text: String = tr("MAP_SOL_TAG")
	var bounds: Rect2 = _map_label_bounds()
	var center: Vector2 = _map_center()
	var sol_r: float = SolTacticalMap.SOL_NODE_RADIUS_PX
	var all_placed: bool = false
	var sol_w: float = font.get_string_size(sol_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var card_spot: Variant = null
	for spot in spots:
		placed = []
		boxes = {}
		card_spot = null
		if market_modal != null and market_modal.visible:
			placed.append(SolTacticalMap.overlay_exclusion_rect(Rect2(market_modal.position, market_modal.size), HudLayout.MAP_RECT.position))
		elif fleet_panel != null and fleet_panel.visible:
			placed.append(SolTacticalMap.overlay_exclusion_rect(Rect2(fleet_panel.position, fleet_panel.size), HudLayout.MAP_RECT.position))
		if spot != null:
			var card_rect: Rect2 = _route_card_rect_at(spot)
			card_spot = spot
			placed.append(card_rect)
			boxes["card"] = card_rect
		# The SOL tag: ordered away from Earth (KENNEDY ELEVATOR) so they never collide.
		var earth_pos: Vector2 = Vector2(discs.get("earth", center + Vector2(0.0, sol_r)))
		var sol_spots: Array = SolTacticalMap.sol_label_spots(center, earth_pos, sol_r, sol_w)
		sol_pos = center + Vector2(sol_spots[0])
		for off in sol_spots:
			var b := Rect2(center + Vector2(off) + Vector2(0.0, -ascent), Vector2(sol_w, height)).grow(1.0)
			if _map_label_fits(b, "", discs, placed, bounds):
				sol_pos = center + Vector2(off)
				break
		var sol_box: Rect2 = Rect2(sol_pos + Vector2(0.0, -ascent), Vector2(sol_w, height)).grow(1.0)
		placed.append(sol_box)
		boxes["sol"] = sol_box
		var try_texts: Dictionary = texts.duplicate()
		var try_widths: Dictionary = widths.duplicate()
		var failed: Array = []
		wrapped = {}
		offsets = _map_label_offsets(discs, try_widths, font, fs, placed, try_texts, short_texts, failed, wrapped)
		for st in discs:
			var lines_h: float = 2.0 * height + MAP_LABEL_LINE_GAP if wrapped.has(st) else height
			boxes[st] = Rect2(Vector2(discs[st]) + Vector2(offsets[st]) + Vector2(0.0, -ascent), Vector2(try_widths[st], lines_h)).grow(1.0)
		final_texts = try_texts
		all_placed = failed.is_empty()
		if all_placed:
			break
	# The build-site tag (#32) is a nicety: when it leaves some label no place, draw without it.
	if not all_placed and rescue_site != "":
		return map_layout(round_num, false)
	# Tags go where they clear every node and label: the player's YOU first, then the fleets.
	var ship_tag: Vector2 = Vector2.ZERO
	var voyage: Dictionary = tactical_map.get_player_transit(round_num)
	if not voyage.is_empty():
		var ship: Vector2 = _map_point(Vector2(voyage["pos"]))
		var tag: String = tr("MAP_SHIP_TAG")
		var spot = _free_tag_pos(ship, font.get_string_size(tag, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x, font, fs, discs, placed)
		placed.append(Rect2(ship - Vector2(10.0, 10.0), Vector2(20.0, 20.0)))  # the hull itself
		ship_tag = Vector2(spot) if spot != null else ship + Vector2(-12.0, 28.0)
		if spot != null:
			boxes["you"] = placed[placed.size() - 2]
	var rivals: Array = []
	if controller != null and controller.world != null:
		var fleets: Array = tactical_map.get_rival_transits(round_num)
		for v in fleets:  # every hull first, so no tag lands on another fleet
			var h: Vector2 = _map_point(Vector2(v["pos"]))
			placed.append(Rect2(h - Vector2(7.0, 7.0), Vector2(14.0, 14.0)))
		for v in fleets:
			var hull: Vector2 = _map_point(Vector2(v["pos"]))
			var id: String = str(v["fleet"])
			var tag: String = Loc.maker_tag(id, str(controller.world.rival_def(id).get("name", "")).split(" ")[0].to_upper())
			var spot = _free_tag_pos(hull, font.get_string_size(tag, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x, font, fs, discs, placed)
			rivals.append({"fleet": id, "hull": hull, "tag": tag, "spot": spot, "start": _map_point(Vector2(v["start_pos"])), "end": _map_point(Vector2(v["end_pos"]))})
			if spot != null:
				boxes["fleet_" + id] = placed[placed.size() - 1]
	return {"discs": discs, "texts": final_texts, "wrapped": wrapped, "offsets": offsets, "sol_pos": sol_pos, "sol_text": sol_text, "ship_tag": ship_tag, "rivals": rivals, "boxes": boxes, "card_spot": card_spot}


var _map_layout_cache: Dictionary = {}
var _map_layout_sig: Array = []
var _map_last_ring_march: float = -1.0
var _map_last_pulse_phase: float = -1.0
var _map_dirty: bool = true


func _map_state_sig(round_num: int) -> Array:
	var docked: String = controller.docked_at if controller != null else ""
	var in_transit: bool = controller != null and controller.is_in_transit()
	var rival_cnt: int = controller.world.rival_voyages().size() if (controller != null and controller.world != null) else 0
	var prog: float = controller.get_round_progress() if (controller != null and (in_transit or rival_cnt > 0)) else 0.0
	var rescue_site: String = ""
	if controller != null and controller.rescue != null and controller.rescue.is_open():
		rescue_site = str(controller.rescue.current().get("site", ""))
	var card_plate: Control = _route_card.get("plate")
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
		settings.text_scale,
		Palette.current(),
		controller.ships.size() if controller != null else 0,
	]


## Computes map layout and positions the route card OUTSIDE _draw_map(), then queues
## a map redraw only when map state or the 12 FPS ring march actually changed.
func _refresh_map_layout() -> void:
	if tactical_map == null or tactical_map_panel == null:
		return
	var round_num: int = controller.get_current_round() if controller != null else 0
	var sig: Array = _map_state_sig(round_num)
	var march: float = ring_march_px()
	var pulse: float = map_pulse_phase()
	var has_beacon: bool = controller != null and (controller.docked_at != "" or controller.is_in_transit())
	var motion_changed: bool = not is_equal_approx(march, _map_last_ring_march) or (has_beacon and not is_equal_approx(pulse, _map_last_pulse_phase))
	var layout_changed: bool = _map_dirty or sig != _map_layout_sig
	if layout_changed:
		_map_dirty = false
		_map_layout_sig = sig
		_map_layout_cache = map_layout(round_num)
		var card_plate: Control = _route_card.get("plate")
		var card_spot: Variant = _map_layout_cache.get("card_spot")
		if card_plate != null and card_plate.visible and card_spot != null:
			var target_pos := Vector2(card_spot)
			if card_plate.position != target_pos:
				card_plate.position = target_pos
	if layout_changed or motion_changed:
		_map_last_ring_march = march
		_map_last_pulse_phase = pulse
		tactical_map_panel.queue_redraw()


func _draw_map() -> void:
	if tactical_map == null or tactical_map_panel == null:
		return
	var round_num: int = controller.get_current_round() if controller != null else 0
	var center: Vector2 = _map_center()
	var sig: Array = _map_state_sig(round_num)
	var layout: Dictionary = _map_layout_cache if (not _map_layout_cache.is_empty() and sig == _map_layout_sig) else map_layout(round_num)
	var discs: Dictionary = layout["discs"]
	var texts: Dictionary = layout["texts"]
	var offsets: Dictionary = layout["offsets"]
	# Flat ligne claire: the tilted orbital plane, then ink orbit rings (near half heavier).
	_draw_orbit_plane()
	var stations: Array = tactical_map.get_stations()
	for st in stations:
		var ring_active: bool = st == hud.active_station
		var ring_color: Color = HudTheme.RUST if ring_active else HudTheme.INK
		if st == "luna":
			continue  # Luna orbits Earth: no ring of its own at all
		var pos_m: Vector2 = tactical_map.get_station_screen_pos(st, round_num)
		_draw_orbit(pos_m.distance_to(SolTacticalMap.MAP_CENTER), ring_color, Vector2(discs[st]), ring_active)
	# Lane pass: route preview, rival lanes and player transit lane stay under planets/labels.
	var plan: Dictionary = _route_card_plan()
	if not plan.is_empty() and discs.has(hud.active_station) and discs.has(controller.docked_at):
		var belt_lane: bool = int(plan["toll"]) > 0
		tactical_map_panel.draw_dashed_line(Vector2(discs[controller.docked_at]), Vector2(discs[hud.active_station]), HudTheme.TEAL_DARK if hud.active_lane != "" else (HudTheme.RUST if belt_lane else HudTheme.INK), 3.0, 10.0, true)
	for v in layout["rivals"]:
		tactical_map_panel.draw_dashed_line(Vector2(v["start"]), Vector2(v["end"]), HudTheme.SLATE, 2.0, 8.0, true)
	var player_voyage: Dictionary = tactical_map.get_player_transit(round_num)
	if not player_voyage.is_empty():
		var pa: Vector2 = _map_point(Vector2(player_voyage["start_pos"]))
		var pb: Vector2 = _map_point(Vector2(player_voyage["end_pos"]))
		var plane: Color = HudTheme.RUST if bool(player_voyage["is_belt"]) else HudTheme.INK
		tactical_map_panel.draw_dashed_line(pa, pb, plane, 3.0, 10.0, true)
	var font: Font = HudTheme.role_font(HudTheme.ROLE_LABEL)
	var fs: int = scaled_size(MAP_FONT_SIZE)
	var docked: String = controller.docked_at if controller != null else ""
	# MapNode: Sol is ochre; a station is teal, rust when the ship is docked there, and
	# wears the dashed ochre ring when docked or picked with LT/RT.
	if not MapIcons.draw_icon(tactical_map_panel, MapIcons.SOL_ID, center):
		HudTheme.draw_flat_disc(tactical_map_panel, center, SolTacticalMap.SOL_NODE_RADIUS_PX, HudTheme.OCHRE, HudTheme.OCHRE_DARK)
	for st in stations:
		var pos: Vector2 = discs[st]
		var is_docked: bool = st == docked
		if is_docked or (docked != "" and st == hud.active_station):
			_draw_dashed_ring(pos, SolTacticalMap.STATION_NODE_RADIUS_PX + 13.0, HudTheme.OCHRE, 4.0, ring_march_px())
		if is_docked and motion_active():
			var pulse_p: float = map_pulse_phase()
			var beacon_r: float = map_beacon_radius(SolTacticalMap.STATION_NODE_RADIUS_PX + 14.0, 12.0)
			var beacon_a: float = (1.0 - pulse_p) * 0.75
			if beacon_a > 0.0:
				tactical_map_panel.draw_arc(pos, beacon_r, 0.0, TAU, 32, Color(HudTheme.OCHRE.r, HudTheme.OCHRE.g, HudTheme.OCHRE.b, beacon_a), 2.0, true)
		if not MapIcons.draw_icon(tactical_map_panel, st, pos, MapIcons.depth_scale(_map_depth(pos))):
			HudTheme.draw_flat_disc(tactical_map_panel, pos, SolTacticalMap.STATION_NODE_RADIUS_PX, HudTheme.RUST if is_docked else HudTheme.TEAL, HudTheme.RUST_DARK if is_docked else HudTheme.TEAL_DARK)
	_draw_map_text(font, Vector2(layout["sol_pos"]), str(layout["sol_text"]), fs, HudTheme.INK)
	for st in stations:
		var wrap_info: Dictionary = layout["wrapped"].get(st, {})
		if wrap_info.is_empty():
			_draw_map_text(font, Vector2(discs[st]) + Vector2(offsets[st]), str(texts[st]), fs, HudTheme.RUST_DARK if st == docked else HudTheme.INK)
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
				_draw_map_text(font, origin + Vector2(dx, line_h * i), lines[i], fs, HudTheme.RUST_DARK if st == docked else HudTheme.INK)
	_draw_rival_fleets(layout)
	_draw_player_ship(round_num, font, discs, layout)


func _draw_map_text(font: Font, at: Vector2, text: String, fs: int, color: Color) -> void:
	tactical_map_panel.draw_string_outline(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 6, HudTheme.PAPER)
	tactical_map_panel.draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, color)


## A free spot for a small map tag of width `w` beside `hull`: the first of eight around
## it that stays on the panel and clear of every node, station label and earlier tag.
## Returns null when none is free (the hull is then drawn without its tag). Appends the
## box it takes to `placed`.
func _free_tag_pos(hull: Vector2, w: float, font: Font, fs: int, discs: Dictionary, placed: Array) -> Variant:
	var ascent: float = font.get_ascent(fs)
	var height: float = ascent + font.get_descent(fs)
	var bounds: Rect2 = _map_label_bounds()
	var gap: float = 10.0
	# A hull leaving a body sits on its (now larger) disc, so the ring of spots repeats one disc out.
	var far: float = SolTacticalMap.STATION_NODE_RADIUS_PX + gap
	var spots: Array = [Vector2(-w * 0.5, -gap - 2.0), Vector2(-w * 0.5, gap + height), Vector2(gap, height * 0.35), Vector2(-gap - w, height * 0.35),
			Vector2(gap, -gap), Vector2(-gap - w, -gap), Vector2(gap, gap + height), Vector2(-gap - w, gap + height)]
	spots.append_array([Vector2(-w * 0.5, -far - 2.0), Vector2(-w * 0.5, far + height), Vector2(far, height * 0.35), Vector2(-far - w, height * 0.35),
			Vector2(far, -far), Vector2(-far - w, -far), Vector2(far, far + height), Vector2(-far - w, far + height)])
	for off in spots:
		var box := Rect2(hull + off + Vector2(0.0, -ascent), Vector2(w, height)).grow(4.0)  # 4 px air: tags never touch the SOL tag
		if _map_label_fits(box, "", discs, placed, bounds) and not SolTacticalMap.circle_hits_rect(hull, 8.0, box):
			placed.append(box)
			return hull + off
	return null


## Rival fleets in flight (Epic 3 task 10): a thin dashed slate lane, a small bone hull
## with an ink contour, and the fleet's short tag where the layout found room for it. The
## player's own ship is drawn after, so it stays on top where lanes cross.
func _draw_rival_fleets(layout: Dictionary) -> void:
	var font: Font = HudTheme.role_font(HudTheme.ROLE_LABEL)
	var fs: int = scaled_size(MAP_FONT_SIZE)
	var rivals: Array = layout["rivals"]
	for v in rivals:
		var start_pt: Vector2 = Vector2(v["start"])
		var end_pt: Vector2 = Vector2(v["end"])
		var heading: float = (end_pt - start_pt).angle() + PI * 0.5
		var hull_pos: Vector2 = Vector2(v["hull"])
		var arch: String = FleetView.FREIGHTER if str(v.get("fleet", "")).begins_with("baron") else FleetView.SCOUT
		if not MapIcons.draw_vessel(tactical_map_panel, arch, hull_pos, heading, 18.0):
			HudTheme.draw_flat_disc(tactical_map_panel, hull_pos, 6.0, HudTheme.BONE, HudTheme.INK)
		if v["spot"] != null:
			var spot: Vector2 = v["spot"]
			var tag: String = str(v["tag"])
			tactical_map_panel.draw_string_outline(font, spot, tag, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 6, HudTheme.PAPER)
			tactical_map_panel.draw_string(font, spot, tag, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, HudTheme.SLATE)


## The player's ship on its lane, drawn over the stations (its dashed lane was drawn in
## the lane pass beneath nodes and labels): an illustrated vessel transit marker (or small
## ochre disc fallback), and a YOU tag.
func _draw_player_ship(round_num: int, font: Font, _discs: Dictionary, layout: Dictionary) -> void:
	var voyage: Dictionary = tactical_map.get_player_transit(round_num)
	if voyage.is_empty():
		return
	var a: Vector2 = _map_point(Vector2(voyage["start_pos"]))
	var b: Vector2 = _map_point(Vector2(voyage["end_pos"]))
	var ship: Vector2 = _map_point(Vector2(voyage["pos"]))
	var heading: float = (b - a).angle() + PI * 0.5
	var arch: String = FleetView.HAULER
	if controller != null and controller.ships.size() > 0:
		arch = FleetView.archetype_of(controller.ships[0])
	if motion_active():
		var pulse_p: float = map_pulse_phase()
		var ship_r: float = map_beacon_radius(14.0, 10.0)
		var ship_a: float = (1.0 - pulse_p) * 0.8
		if ship_a > 0.0:
			tactical_map_panel.draw_arc(ship, ship_r, 0.0, TAU, 24, Color(HudTheme.OCHRE.r, HudTheme.OCHRE.g, HudTheme.OCHRE.b, ship_a), 2.0, true)
	if not MapIcons.draw_vessel(tactical_map_panel, arch, ship, heading, 24.0):
		HudTheme.draw_flat_disc(tactical_map_panel, ship, 9.0, HudTheme.OCHRE, HudTheme.OCHRE_DARK)
	_draw_map_text(font, Vector2(layout["ship_tag"]), tr("MAP_SHIP_TAG"), scaled_size(MAP_FONT_SIZE), HudTheme.RUST_DARK)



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


## One sidebar line for the accepted contract ("" when none).
func _contract_sidebar_line() -> String:
	var c: Dictionary = loop.open_contract()
	if c.is_empty():
		return ""
	return tr("SIDE_CONTRACT") % [int(c["qty"]), Loc.commodity(str(c["commodity"])), int(c["due_round"])]


## Why the run ended, from RunController.end_reason ("collapse", "bankruptcy", "manual").
static func _cause_text(reason: String) -> String:
	match reason:
		"bankruptcy":
			return Loc.t("SUM_CAUSE_BANKRUPTCY")
		"manual":
			return Loc.t("SUM_CAUSE_MANUAL")
		"rescued":
			return Loc.t("SUM_CAUSE_RESCUED")
		"demo_limit":
			return Loc.t("SUM_CAUSE_DEMO_LIMIT")
		"nationalized":
			return Loc.t("SUM_CAUSE_NATIONALIZED")
		"sovereign_buyout":
			return Loc.t("SUM_CAUSE_SOVEREIGN_BUYOUT")
	return Loc.t("SUM_CAUSE_COLLAPSE")

