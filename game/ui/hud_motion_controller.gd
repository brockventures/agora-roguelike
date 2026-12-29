class_name HudMotionController
extends RefCounted
## Scene-level UI motion state (12 fps stepped ring march, ticker wipe-in,
## focus boil, modal drop, trade fill flash, and map beacon pulse) extracted
## from MainScene (#124, #280).
##
## Builds on the pure math primitives in HudMotion and holds no reference to
## MainScene.

## Seconds of UI frame time since the scene came up. Only advance_motion() moves it, with
## the raw frame delta, so it never depends on the sim clock, pause or game speed.
var ui_time: float = 0.0
## -1: decide from how the scene is driven; 0 / 1: forced off / on (see motion_live()).
var motion_mode: int = -1
## UI time is held where freeze_motion_at() put it (a capture or a test of a chosen phase).
var motion_held: bool = false
## Single active focus bar receiving HudMotion.boil_offset() in live 12 fps mode.
var active_bar: ColorRect = null


## Whether the animations play. A scene driven by a script (the test runner and the shots
## tools run as SceneTree scripts, and may build Main before the loop exists) is settled: a
## capture or a test never meets a half-drawn frame. The game itself, run from the project's
## main scene, plays. freeze_motion_at() overrides either way.
func motion_live() -> bool:
	if motion_mode >= 0:
		return motion_mode == 1
	var ml: MainLoop = Engine.get_main_loop()
	return ml != null and ml.get_script() == null


## Advances UI time by a raw frame delta (a wake-sized one is dropped; a held clock stays).
func advance_motion(delta: float) -> void:
	if motion_live() and not motion_held and not SimClock.is_wake_delta(delta):
		ui_time += maxf(0.0, delta)


## Plays the animations frozen at UI time `t` (tests and shots tools: capture a chosen phase).
func freeze_motion_at(t: float) -> void:
	motion_mode = 1
	motion_held = true
	ui_time = maxf(0.0, t)


## Lets UI time run again from `t` (a test of the live clock).
func run_motion_from(t: float) -> void:
	motion_mode = 1
	motion_held = false
	ui_time = maxf(0.0, t)


## Whether the animations play: UI time is live and the player has not asked for
## reduced motion (Settings).
func motion_active(settings: AccessibilitySettings) -> bool:
	return motion_live() and not settings.reduced_motion


## The current drawing: UI time quantized to 12 per second.
func motion_drawing() -> int:
	return HudMotion.step_index(ui_time, HudMotion.FPS)


## How far the map ring's dashes have marched, in px along the ring (0 when settled).
func ring_march_px(settings: AccessibilitySettings) -> float:
	if not motion_active(settings):
		return 0.0
	return float(motion_drawing() % HudMotion.RING_MARCH_DRAWINGS) * (HudMotion.RING_MARCH_PX / float(HudMotion.RING_MARCH_DRAWINGS))


## Share of a ticker line revealed, in whole thirds: 0 on the line's first drawing, 1
## once its three drawings have passed (always 1 when motion is off or the line is old).
func wipe_fraction(chrome_view: HudChromeView, seq: int, settings: AccessibilitySettings) -> float:
	return chrome_view.wipe_fraction(seq, ui_time, motion_active(settings))


## The single active focus bar eligible for 12 fps micro-boil (Motion.dc.html: one boiling
## element per screen). Returns null when no focus bar is visible.
static func pick_active_focus_bar(
	resolution_modal: Panel,
	resolution_focus_bar: ColorRect,
	market_modal: Panel,
	market_highlight: ColorRect,
	sidebar_focus_bar: ColorRect,
	hud: OrbitalHUD
) -> ColorRect:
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
func focus_boil_offset(settings: AccessibilitySettings, focus_bar: ColorRect) -> Vector2:
	if not motion_active(settings) or focus_bar == null:
		return Vector2.ZERO
	return HudMotion.boil_offset(motion_drawing(), settings.reduced_motion)


func apply_focus_boil(
	settings: AccessibilitySettings,
	sidebar_focus_bar: ColorRect,
	ladder: Dictionary,
	market_modal: Panel,
	market_highlight: ColorRect,
	board: Dictionary,
	resolution_modal: Panel,
	resolution_focus_bar: ColorRect,
	res: Dictionary,
	hud: OrbitalHUD
) -> void:
	active_bar = pick_active_focus_bar(resolution_modal, resolution_focus_bar, market_modal, market_highlight, sidebar_focus_bar, hud)
	var boil: Vector2 = HudMotion.boil_offset(motion_drawing(), settings.reduced_motion) if motion_active(settings) else Vector2.ZERO
	var entries: Array = [
		[sidebar_focus_bar, ladder.get("cursor_rect", Rect2())],
		[market_highlight, board.get("sel_rect", Rect2())],
		[resolution_focus_bar, res.get("cursor_rect", Rect2())],
	]
	for e in entries:
		var bar: ColorRect = e[0]
		var base_rect: Rect2 = e[1]
		if bar == null or not bar.visible or base_rect.size == Vector2.ZERO:
			continue
		var want: Vector2 = base_rect.position + (boil if bar == active_bar else Vector2.ZERO)
		if bar.position != want:
			bar.position = want


## Stepped Y offset for a gameplay modal opened at `born_t` (0.0 when settled or reduced_motion).
func modal_drop_offset(born_t: float, settings: AccessibilitySettings) -> float:
	return ModalController.modal_drop_offset(born_t, ui_time, motion_active(settings), settings.reduced_motion)


func apply_modal_drop(panel: Panel, base_pos: Vector2, born_t: float, settings: AccessibilitySettings) -> bool:
	return ModalController.apply_modal_drop(panel, base_pos, born_t, ui_time, motion_active(settings), settings.reduced_motion)


## Starts a 3-drawing quantized fill flash on the order ticket (no-op when settled or reduced_motion).
func trigger_trade_flash(trading_deck_view: TradingDeckView, side: String, settings: AccessibilitySettings) -> void:
	trading_deck_view.trigger_trade_flash(side, ui_time, motion_active(settings), settings.reduced_motion)


## Quantized 3-step alpha in [0.0, 1.0] for the active trade fill flash.
func trade_flash_alpha(trading_deck_view: TradingDeckView, settings: AccessibilitySettings) -> float:
	return trading_deck_view.trade_flash_alpha(ui_time, motion_active(settings), settings.reduced_motion)


func apply_trade_flash(trading_deck_view: TradingDeckView, settings: AccessibilitySettings) -> void:
	trading_deck_view.apply_trade_flash(ui_time, motion_active(settings), settings.reduced_motion)


## Stepped 12 fps beacon pulse phase in [0.0, 1.0) on the tactical map (0.0 when settled or reduced_motion).
func map_pulse_phase(settings: AccessibilitySettings) -> float:
	if not motion_active(settings):
		return 0.0
	return HudMotion.pulse_phase(motion_drawing(), HudMotion.PULSE_PERIOD_DRAWINGS)


## Radius of the living stepped beacon ring on the tactical map (0.0 when settled or reduced_motion).
func map_beacon_radius(settings: AccessibilitySettings, base_radius: float = SolTacticalMap.STATION_NODE_RADIUS_PX + 14.0, spread_px: float = 12.0) -> float:
	if not motion_active(settings):
		return 0.0
	return base_radius + map_pulse_phase(settings) * spread_px
