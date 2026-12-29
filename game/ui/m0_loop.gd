class_name M0Loop
extends RefCounted
## M0 game loop model (#84): ties RunController, OrbitalHUD, GamepadFocus and
## TactileAudio into one playable single-station trading loop.
##
## Presentation-free so it is testable headless; MainScene owns one and feeds it
## frame deltas and InputEvents.
##
##  - advance(delta) steps the SimClock at the selected speed (pause stops it).
##  - handle_input(event) / dispatch_action(action) map the m0_* InputMap actions
##    (declared in project.godot with joypad and keyboard bindings) onto the
##    existing GamepadFocus API:
##      LB/RB tabs (Map, Market, Fleet), LT/RT stations, right stick commodities,
##      d-pad / left stick: up/down the ladder (crossing the spread flips
##      BUY/SELL), left/right quantity, A submit (on the Map tab: depart for the
##      selected station), B back, X Chapter 11, Y speed cycle, Start pause.
##      On the Fleet tab (no ladder shown) d-pad / left stick up/down walk the hull list.
##  - Travel (Epic 3 task 0, #111): LT/RT pick a destination, A on the Map tab
##    departs. The voyage lives on RunController (transit); arrival docks the
##    ship, seeds the new station's books and switches the HUD to them.
##  - Insolvency halts the clock and raises the Chapter 11 resolution overlay;
##    X files, which founds a new corp and lowers the overlay.
##  - Button presses click, order fills ring the market bell.

signal tab_changed(tab_name: String)
signal overlay_changed(overlay_state: String)
signal speed_changed(label: String)
signal action_handled(action: String)
## Collapse flow moved on: "" (none), "summary" or "perks".
signal collapse_phase_changed(phase: String)
## A fresh run replaced the collapsed one (rc is the new controller).
signal run_restarted(rc: RunController)
## A sim round completed and the books were refilled (the autosave point).
signal round_completed(round_num: int)
## The device woke from sleep (or the app was resumed): audio should be re-armed.
signal woke_from_sleep(source: String)

enum Tab { MAP = 0, MARKET = 1, FLEET = 2 }
enum FleetSection { HULLS = 0, DRYDOCK = 1, CONTRACTS = 2, CREDIT_DESK = 3 }

const TAB_NAMES: Array[String] = ["MAP", "MARKET", "FLEET"]

## Resolution overlay states.
const OVERLAY_NONE: String = ""
const OVERLAY_CHAPTER_11: String = "chapter11"
const OVERLAY_COLLAPSED: String = "collapsed"
## A drawn crisis (#12): halts the clock until A acknowledges. Chapter 11 and
## collapse outrank it.
const OVERLAY_CRISIS: String = "crisis"
## A defense contract offer from Ares Heavy (Epic 3 task 4): halts the clock until
## A accepts or B declines. Chapter 11, collapse and a crisis outrank it.
const OVERLAY_CONTRACT: String = "contract"
## The player holds every baron (Epic 3 task 9, design doc 5.4): a summary state that
## halts the clock until A continues. Phase 1 of the win; the Sol System Rescue that
## finishes the run is #32; A on this summary opens it (acknowledge_monopoly). Chapter 11, collapse and a crisis outrank it.
const OVERLAY_MONOPOLY: String = "monopoly"
## The Sol System Rescue Project was finished (#32): the clock is paused and the run is won. A
## continues to the run summary (OVERLAY_COLLAPSED at PHASE_SUMMARY), then perks and a new run.
const OVERLAY_RESCUED: String = "rescued"
## Standalone public demo limit reached (#39, 3 quarters / 90 rounds).
const OVERLAY_DEMO_COMPLETE: String = "demo_complete"
const OVERLAY_SOVEREIGN_DECREE: String = "sovereign_decree"
const OVERLAY_SALVAGE: String = "salvage"
const OVERLAY_PIRACY: String = "piracy"
const SALVAGE_CHANCE_BELT_PCT: int = 25
const SALVAGE_CHANCE_INNER_PCT: int = 10
const ACT_SOVEREIGN_BRIBE: String = "sovereign_bribe"
const ACT_SOVEREIGN_DEBT_CHOKE: String = "sovereign_debt_choke"
const ACT_SOVEREIGN_PRIVATIZE: String = "sovereign_privatize"
const ACT_SOVEREIGN_DISMISS: String = "sovereign_dismiss"
## Credit Desk & Contract actions on the Fleet tab.
const ACT_BORROW_CR: String = "fleet_borrow_cr"
const ACT_SERVICE_DEBT: String = "fleet_service_debt"
const ACT_ACCEPT_CONTRACT: String = "m0_accept_contract"
const DEBT_STEP_CR: int = 5000
## Economy safety nets & pre-departure actions (#228, #233, #250, #252).
const ACT_TOGGLE_ESCORT: String = "m0_escort"
const ACT_TRIBUTE: String = "m0_tribute"
const ACT_DISTRESS_TOW: String = "m0_distress_tow"
## Track 4 depth actions (#266): Wingman hulls, Cargo Insurance, Overburn, Ceres Fence.
const ACT_BUY_WINGMAN: String = "fleet_buy_wingman"
const ACT_TOGGLE_WINGMAN_ROLE: String = "fleet_toggle_wingman_role"
const ACT_TOGGLE_INSURANCE: String = "m0_insurance"
const ACT_OVERBURN: String = "m0_overburn"
const ACT_CLAIM_FENCED_LOT: String = "m0_claim_fenced"
const TOW_MIN_CR: int = 50
const TOW_MAX_CR: int = 499
const TOW_FUEL_UNITS: int = 12
const TOW_EXIT_RESERVE_CR: int = 25
const TOW_TARGET_STATION: String = "ceres"
const TOW_COOLDOWN_ROUNDS: int = 5
const TRIBUTE_STEP_CR: int = 500
const TRIBUTE_TICKS_PER_CR: int = 3

## A corporate policy pick has been granted (#160 section 9): the Policy Committee modal halts the
## clock until A adopts the policy under the cursor. There is no B: a pick cannot be declined.
## Chapter 11, collapse, a crisis, a contract and the monopoly summary all outrank it.
const OVERLAY_POLICY: String = "policy"

## Collapse flow: run summary, then Golden Parachutes perk select, then a new run.
const PHASE_NONE: String = ""
const PHASE_SUMMARY: String = "summary"
const PHASE_HEARING: String = "hearing"
const PHASE_PERKS: String = "perks"

## Where every run starts: docked at Arcadia Foundries on Mars (#34). Since #111
## the player can travel on from there; this is only the starting dock.
const M0_STATION: String = "mars"

const ACT_TAB_PREV: String = "m0_tab_prev"
const ACT_TAB_NEXT: String = "m0_tab_next"
const ACT_STATION_PREV: String = "m0_station_prev"
const ACT_STATION_NEXT: String = "m0_station_next"
const ACT_COMMODITY_PREV: String = "m0_commodity_prev"
const ACT_COMMODITY_NEXT: String = "m0_commodity_next"
const ACT_UP: String = "m0_up"
const ACT_DOWN: String = "m0_down"
const ACT_LEFT: String = "m0_left"
const ACT_RIGHT: String = "m0_right"
const ACT_SUBMIT: String = "m0_submit"
const ACT_CANCEL: String = "m0_cancel"
const ACT_CHAPTER_11: String = "m0_chapter11"
const ACT_SPEED: String = "m0_speed"
const ACT_PAUSE: String = "m0_pause"
## Cycles the UI language (hot swap, #40). Live in every state, overlays included.
const ACT_LOCALE: String = "m0_locale"
## Buys the lot of shares the docked baron is auctioning in distress (Epic 3 task 7).
const ACT_SHARES: String = "m0_shares"
## Extends the standard credit line to the docked baron (Epic 3 task 8, lever c).
const ACT_CREDIT: String = "m0_credit"
## Delivers cargo to the open phase of the Sol System Rescue Project at the docked station (#32).
const ACT_PROJECT: String = "m0_project"

const ALL_ACTIONS: Array[String] = [
	ACT_TAB_PREV, ACT_TAB_NEXT, ACT_STATION_PREV, ACT_STATION_NEXT,
	ACT_COMMODITY_PREV, ACT_COMMODITY_NEXT, ACT_UP, ACT_DOWN, ACT_LEFT, ACT_RIGHT,
	ACT_SUBMIT, ACT_CANCEL, ACT_CHAPTER_11, ACT_SPEED, ACT_PAUSE, ACT_LOCALE, ACT_SHARES, ACT_CREDIT,
	ACT_PROJECT, ACT_ACCEPT_CONTRACT, ACT_TOGGLE_ESCORT, ACT_TRIBUTE, ACT_DISTRESS_TOW,
]

const SOVEREIGN_ACTIONS: Array[String] = [
	ACT_SOVEREIGN_BRIBE, ACT_SOVEREIGN_DEBT_CHOKE, ACT_SOVEREIGN_PRIVATIZE, ACT_SOVEREIGN_DISMISS,
]

const CREDIT_DESK_ACTIONS: Array[String] = [
	ACT_BORROW_CR, ACT_SERVICE_DEBT, ACT_ACCEPT_CONTRACT,
]

const ECONOMY_ACTIONS: Array[String] = [
	ACT_TOGGLE_ESCORT, ACT_TRIBUTE, ACT_DISTRESS_TOW,
]

const DEPTH_ACTIONS: Array[String] = [
	ACT_BUY_WINGMAN, ACT_TOGGLE_WINGMAN_ROLE, ACT_TOGGLE_INSURANCE,
	ACT_OVERBURN, ACT_CLAIM_FENCED_LOT,
]

## Short-Selling Desk ("Short the Sun", #235) actions (kept out of ALL_ACTIONS).
const ACT_OPEN_SHORT: String = "m0_short_open"
const ACT_COVER_SHORT: String = "m0_short_cover"
const SHORT_DESK_ACTIONS: Array[String] = [
	ACT_OPEN_SHORT, ACT_COVER_SHORT,
]

## Playable starting Hull selector & Severance unlock actions (#235).
const ACT_HULL_PREV: String = "fleet_hull_prev"
const ACT_HULL_NEXT: String = "fleet_hull_next"
const ACT_SELECT_HULL: String = "fleet_select_hull"
const ACT_UNLOCK_HULL: String = "fleet_unlock_hull"
const HULL_ACTIONS: Array[String] = [
	ACT_HULL_PREV, ACT_HULL_NEXT, ACT_SELECT_HULL, ACT_UNLOCK_HULL,
]

## Baron Counterplay prompt action (#235).
const ACT_BARON_COUNTER: String = "m0_baron_counter"
const BARON_COUNTER_ACTIONS: Array[String] = [
	ACT_BARON_COUNTER,
]

## Actions that stay live while a resolution overlay is up.
const OVERLAY_ACTIONS: Array[String] = [ACT_CHAPTER_11]

## Action -> GamepadFocus.handle_action() string, for the pure delegations.
const FOCUS_ACTIONS: Dictionary = {
	ACT_STATION_PREV: "station_prev",
	ACT_STATION_NEXT: "station_next",
	ACT_COMMODITY_PREV: "commodity_prev",
	ACT_COMMODITY_NEXT: "commodity_next",
	ACT_UP: "dpad_up",
	ACT_DOWN: "dpad_down",
	ACT_LEFT: "dpad_left",
	ACT_RIGHT: "dpad_right",
	ACT_SUBMIT: "button_a",
}

## Actions only meaningful on the Market tab (order entry focus).
const MARKET_ONLY_ACTIONS: Array[String] = [
	ACT_COMMODITY_PREV, ACT_COMMODITY_NEXT, ACT_UP, ACT_DOWN, ACT_LEFT, ACT_RIGHT, ACT_SUBMIT,
]

var hud: OrbitalHUD = null
var controller: RunController = null
var market: StationMarket = null
var tab: Tab = Tab.MAP
var overlay_state: String = OVERLAY_NONE
## Where the gamepad focus was when the open modal went up ({} when no modal is open);
## closing the modal restores it (see _set_overlay).
var focus_trap: Dictionary = {}
## The barons held when the corp ended, for the summary's per-baron severance rows.
var _broken_ids: Array = []
var _sovereign_decree_pending: bool = false
## True while the sim is paused by a wake (banner text: key SLEEP_NOTICE); cleared when the player resumes.
const FOCUS_ANCHOR_PAUSE: String = "pause"
var sleep_pause_active: bool = false
## What controller input is anchored to after a wake: an overlay state or "pause".
var focus_anchor: String = ""
var wake_count: int = 0
var total_fills: int = 0
## Why the last A-to-depart press did nothing ("" when it worked); see depart_message().
var last_depart_reason: String = ""
## The last depart() result, for the fuel figures in a refusal message.
var last_depart_check: Dictionary = {}
var collapse_phase: String = PHASE_NONE
## Cursor over perk_rows(); index perk_rows().size() is the START NEW RUN row.
var perk_cursor: int = 0
## Cursor over commission_rows() on the Ministry hearing screen; commission_rows().size() is CONTINUE.
var hearing_cursor: int = 0
var _hearing_done: bool = false
## The Policy Committee modal's cursor: an index into the offered nodes (UI state, never saved).
var policy_cursor: int = 0
## The Sovereign Decree modal's cursor: an index into counter options (UI state, never saved).
var sovereign_cursor: int = 0
## The Crisis Shortage Dilemma modal's cursor: 0 = Relieve, 1 = Profiteer (UI state, never saved).
var crisis_cursor: int = 1
## Pending derelict salvage beacon encounter detected on arrival (UI state, never saved).
var pending_salvage: Dictionary = {}
var salvage_cursor: int = 0
var last_salvage_result: Dictionary = {}
## Interactive piracy raid encounter & pre-departure escort state (UI state, never saved).
var interactive_piracy_enabled: bool = true
var escort_enabled: bool = false
var insurance_enabled: bool = false
var pending_piracy: Dictionary = {}
var piracy_cursor: int = 0
var last_piracy_result: Dictionary = {}
var last_escort_fee: int = 0
var _pending_depart_escort: bool = false
var _pending_depart_escort_fee: int = 0
## Stabilization tribute & Ceres low-CR Distress Tow state.
var last_tribute_reason: String = ""
var last_tow_reason: String = ""
var distress_tow_last_round: int = -100
## Why the last station contract accept action was refused ("" when it worked).
var last_contract_reason: String = ""
## Cursor over controller.ships on the Fleet tab (Epic 6 #122). UI only: never saved.
var fleet_cursor: int = 0
## Unified 2D Fleet tab section & section-local cursors (#275). UI only: never saved.
var fleet_section: int = FleetSection.DRYDOCK
var contract_cursor: int = 0
var credit_cursor: int = 0
## Contextual station desk action cursor on Tab.MAP (#275). UI only: never saved.
var map_action_cursor: int = 0
## Short-Selling Desk transient UI state (#235). UI only: never saved.
var short_cursor: int = 0
var last_short_reason: String = ""
var last_short_result: Dictionary = {}
## Starting Hull selector transient UI state (#235). UI only: never saved.
var hull_select_cursor: int = 0
var last_hull_reason: String = ""
var parachutes: Parachutes = null
## The run's crisis deck (#12); lives on the controller, wired to the market here.
var crisis_deck: CrisisDeck = null

## Stick axes held past the deadzone, so a held stick fires once per push.
var _held: Dictionary = {}
var _fill_callable: Callable
var _reject_callable: Callable


func _init(p_hud: OrbitalHUD = null) -> void:
	if p_hud != null:
		bind_hud(p_hud)


func bind_hud(p_hud: OrbitalHUD) -> void:
	_disconnect_all()
	hud = p_hud
	controller = hud.controller if hud != null else null
	if hud == null:
		return
	if market == null:
		market = StationMarket.new()
	hud.market = market
	_connect_all()
	_attach_crisis_deck()
	_attach_world()
	_sync_overlay_from_controller()
	if hud.gamepad_focus != null:
		hud.gamepad_focus.set_zone(GamepadFocus.Zone.ORDER_BOOK if tab == Tab.MARKET else GamepadFocus.Zone.TACTICAL_MAP)


## Rebinds after the HUD's controller changed (MainScene.initialize_systems).
func rebind_controller() -> void:
	if hud != null:
		bind_hud(hud)


func _connect_all() -> void:
	if controller != null:
		controller.bankruptcy_pending.connect(_on_bankruptcy_pending)
		controller.bankruptcy_filed.connect(_on_bankruptcy_filed)
		controller.run_collapsed.connect(_on_collapsed)
		controller.run_rescued.connect(_on_rescued)
		controller.demo_completed.connect(_on_demo_completed)
		controller.sovereign_decree_issued.connect(_on_sovereign_decree_issued)
		controller.sovereign_resolved.connect(_on_sovereign_resolved)
		controller.sovereign_nationalized.connect(_on_sovereign_nationalized)
		controller.round_advanced.connect(_on_round_advanced)
		controller.margin_call_applied.connect(_on_margin_call)
		controller.transit_departed.connect(_on_transit_departed)
		controller.transit_arrived.connect(_on_transit_arrived)
		controller.sim_clock.paused_changed.connect(_on_clock_changed)
		controller.sim_clock.speed_changed.connect(_on_clock_changed)
	if hud != null and hud.gamepad_focus != null:
		_fill_callable = Callable(self, "_on_order_executed")
		_reject_callable = Callable(self, "_on_order_rejected")
		if not hud.gamepad_focus.order_executed.is_connected(_fill_callable):
			hud.gamepad_focus.order_executed.connect(_fill_callable)
			hud.gamepad_focus.order_rejected.connect(_reject_callable)
		if not hud.gamepad_focus.auction_queued.is_connected(_on_auction_queued):
			hud.gamepad_focus.auction_queued.connect(_on_auction_queued)
	if hud != null and hud.has_signal("station_changed") and not hud.station_changed.is_connected(_on_station_changed):
		hud.station_changed.connect(_on_station_changed)


func _disconnect_all() -> void:
	if controller != null:
		if controller.bankruptcy_pending.is_connected(_on_bankruptcy_pending):
			controller.bankruptcy_pending.disconnect(_on_bankruptcy_pending)
		if controller.bankruptcy_filed.is_connected(_on_bankruptcy_filed):
			controller.bankruptcy_filed.disconnect(_on_bankruptcy_filed)
		if controller.run_collapsed.is_connected(_on_collapsed):
			controller.run_collapsed.disconnect(_on_collapsed)
		if controller.run_rescued.is_connected(_on_rescued):
			controller.run_rescued.disconnect(_on_rescued)
		if controller.demo_completed.is_connected(_on_demo_completed):
			controller.demo_completed.disconnect(_on_demo_completed)
		if controller.sovereign_decree_issued.is_connected(_on_sovereign_decree_issued):
			controller.sovereign_decree_issued.disconnect(_on_sovereign_decree_issued)
		if controller.sovereign_resolved.is_connected(_on_sovereign_resolved):
			controller.sovereign_resolved.disconnect(_on_sovereign_resolved)
		if controller.sovereign_nationalized.is_connected(_on_sovereign_nationalized):
			controller.sovereign_nationalized.disconnect(_on_sovereign_nationalized)
		if controller.round_advanced.is_connected(_on_round_advanced):
			controller.round_advanced.disconnect(_on_round_advanced)
		if controller.margin_call_applied.is_connected(_on_margin_call):
			controller.margin_call_applied.disconnect(_on_margin_call)
		if controller.transit_departed.is_connected(_on_transit_departed):
			controller.transit_departed.disconnect(_on_transit_departed)
		if controller.transit_arrived.is_connected(_on_transit_arrived):
			controller.transit_arrived.disconnect(_on_transit_arrived)
		if controller.sim_clock.paused_changed.is_connected(_on_clock_changed):
			controller.sim_clock.paused_changed.disconnect(_on_clock_changed)
		if controller.sim_clock.speed_changed.is_connected(_on_clock_changed):
			controller.sim_clock.speed_changed.disconnect(_on_clock_changed)
	if hud != null and hud.gamepad_focus != null and _fill_callable.is_valid():
		if hud.gamepad_focus.order_executed.is_connected(_fill_callable):
			hud.gamepad_focus.order_executed.disconnect(_fill_callable)
		if hud.gamepad_focus.order_rejected.is_connected(_reject_callable):
			hud.gamepad_focus.order_rejected.disconnect(_reject_callable)
		if hud.gamepad_focus.auction_queued.is_connected(_on_auction_queued):
			hud.gamepad_focus.auction_queued.disconnect(_on_auction_queued)
	if hud != null and hud.has_signal("station_changed") and hud.station_changed.is_connected(_on_station_changed):
		hud.station_changed.disconnect(_on_station_changed)
	if crisis_deck != null:
		if crisis_deck.crisis_drawn.is_connected(_on_crisis_drawn):
			crisis_deck.crisis_drawn.disconnect(_on_crisis_drawn)
		if crisis_deck.changed.is_connected(_on_crisis_changed):
			crisis_deck.changed.disconnect(_on_crisis_changed)
		crisis_deck = null
	controller = null


# --- Crisis deck (#12) ---

## Gives the controller a crisis deck (once) and wires it to the market, ticker
## and overlay. Re-binding the same controller keeps its deck.
func _attach_crisis_deck() -> void:
	if controller == null:
		return
	if controller.crisis_deck == null:
		controller.crisis_deck = CrisisDeck.new(controller.run_seed)
	crisis_deck = controller.crisis_deck
	crisis_deck.crisis_drawn.connect(_on_crisis_drawn)
	crisis_deck.changed.connect(_on_crisis_changed)
	hud.bind_crisis_deck(crisis_deck)
	market.set_crisis_mods(crisis_deck.market_mods())


## Points the market at the controller's world (null = none, the M0 default of
## Ares Heavy everywhere). Only a controller that already carries a world gets
## baron-made books: a bare controller, as in Replay.Session, never does.
func _attach_world() -> void:
	if market == null or controller == null:
		return
	market.set_world(controller.world)
	market.set_world_mods(controller.world_mods())


func _on_crisis_changed() -> void:
	if market != null and crisis_deck != null:
		market.set_crisis_mods(crisis_deck.market_mods())


func _on_crisis_drawn(_crisis: Dictionary) -> void:
	_raise_crisis_if_pending()


## Raises the crisis modal and halts the clock when a crisis awaits
## acknowledgement and nothing outranks it. Otherwise it stays pending and is
## raised once the higher overlay is resolved.
func _raise_crisis_if_pending() -> void:
	if crisis_deck == null or controller == null or not crisis_deck.has_pending_ack():
		return
	if overlay_state != OVERLAY_NONE:
		return
	crisis_cursor = 1
	controller.sim_clock.pause()
	_set_overlay(OVERLAY_CRISIS)


## The crisis awaiting acknowledgement ({} when none).
func current_crisis() -> Dictionary:
	return crisis_deck.pending_crisis() if crisis_deck != null else {}


## Tactical dilemma config for the pending crisis ({} when none).
func current_crisis_dilemma() -> Dictionary:
	var c: Dictionary = current_crisis()
	if c.is_empty() or crisis_deck == null:
		return {}
	return crisis_deck.dilemma_for(str(c.get("id", "")))


## D-pad: moves the cursor between Relieve (0) and Profiteer (1) on a shortage dilemma.
func move_crisis_cursor(delta: int) -> bool:
	if overlay_state != OVERLAY_CRISIS or current_crisis_dilemma().is_empty():
		return false
	var next: int = clampi(crisis_cursor + delta, 0, 1)
	var moved: bool = next != crisis_cursor
	crisis_cursor = next
	return moved


## Checks pending overlays in priority order and resumes the clock only when none remain.
## When `include_policy` is false (used by acknowledge_crisis), a pending policy pick is
## deferred to RunController._interrupt_check() on the next sub-tick so pinned policy
## golden replays (seed 7 tick 1500 -> 1501) remain backward-compatible.
func _raise_next_pending_overlay(include_policy: bool = true) -> void:
	if controller == null:
		return
	_raise_monopoly_if_any()
	_raise_sovereign_if_pending()
	if include_policy:
		_raise_policy_if_pending()
	_raise_crisis_if_pending()
	_raise_contract_if_pending()
	if has_pending_piracy() and overlay_state == OVERLAY_NONE:
		open_piracy_encounter()
	if has_pending_salvage() and overlay_state == OVERLAY_NONE:
		open_salvage_encounter()
	if overlay_state == OVERLAY_NONE:
		controller.sim_clock.resume()


## A: acknowledge the crisis; the clock resumes at its prior speed unless another overlay waits.
## Keeps batch-clear via crisis_deck.acknowledge() to preserve pinned seed-84 golden replay hashes
## (frame 1170 has awaiting_ack=[9, 10] with a single recorded ACT_SUBMIT); CrisisDeck.acknowledge_one()
## provides FIFO single-crisis popping for future golden regeneration.
func acknowledge_crisis() -> bool:
	if overlay_state != OVERLAY_CRISIS or crisis_deck == null:
		return false
	crisis_deck.acknowledge()
	_set_overlay(OVERLAY_NONE)
	_raise_next_pending_overlay(false)
	return true


## Resolves a two-choice crisis dilemma ("relieve" vs "profiteer", #218).
func resolve_crisis_choice(choice: String) -> Dictionary:
	if controller == null:
		return {"ok": false, "reason": "NO_CONTROLLER"}
	var norm: String = choice.strip_edges().to_lower()
	if norm == "profiteer":
		var acked: bool = acknowledge_crisis()
		if not acked and overlay_state == OVERLAY_NONE and crisis_deck != null and crisis_deck.has_pending_ack():
			return controller.resolve_crisis_dilemma("profiteer")
		return {"ok": acked, "choice": "profiteer"}
	if norm == "relieve":
		var res: Dictionary = controller.resolve_crisis_dilemma("relieve")
		if bool(res.get("ok", false)):
			if market != null and crisis_deck != null:
				market.set_crisis_mods(crisis_deck.market_mods())
			if overlay_state == OVERLAY_CRISIS:
				_set_overlay(OVERLAY_NONE)
				_raise_next_pending_overlay()
		else:
			_bump()
		return res
	return {"ok": false, "reason": "INVALID_CHOICE"}


# --- Baron contracts (Epic 3 task 4, Ares Heavy) ---

## Raises the offer modal and halts the clock when a defense contract awaits an
## answer and nothing outranks it.
func _raise_contract_if_pending() -> void:
	if controller == null or controller.world == null or not controller.world.has_pending_offer():
		return
	if overlay_state != OVERLAY_NONE:
		return
	controller.sim_clock.pause()
	_set_overlay(OVERLAY_CONTRACT)


## The offer awaiting an answer ({} when none).
func current_offer() -> Dictionary:
	return controller.world.pending_offer() if controller != null and controller.world != null else {}


## The accepted, unsettled contract ({} when none), for the HUD.
func open_contract() -> Dictionary:
	return controller.world.open_contract() if controller != null and controller.world != null else {}


## A: accept the offer. A ship already docked at the anchor with the stock is paid
## at once. The clock resumes.
func accept_contract() -> bool:
	if overlay_state != OVERLAY_CONTRACT or controller == null or controller.world == null:
		return false
	var ev: Dictionary = controller.world.accept_offer(controller)
	if ev.is_empty():
		return false
	_post_baron_event(ev)
	var done: Dictionary = controller.world.try_deliver(controller)
	if not done.is_empty():
		_post_baron_event(done)
	_refresh_world_mods()
	_set_overlay(OVERLAY_NONE)
	_raise_next_pending_overlay()
	return true


## B: decline. Nothing is kept of a declined offer.
func decline_contract() -> bool:
	if overlay_state != OVERLAY_CONTRACT or controller == null or controller.world == null:
		return false
	var o: Dictionary = controller.world.pending_offer()
	if not controller.world.decline_offer():
		return false
	if hud != null and not o.is_empty():
		hud.post_headline_tr("HL_ARES_DECLINED", [Loc.maker_arg(str(o["baron"]))], "MARKET", "INFO")
	_set_overlay(OVERLAY_NONE)
	_raise_next_pending_overlay()
	return true


# --- Corporate policies (#160 section 9) ---

## The Policy Committee modal's rows: every node the player can take now (in the tree's file
## order, the cursor moves over these), then the nodes an owned policy forecloses, shown as
## unavailable. [{id, state: "offer"|"excluded"}].
func policy_rows() -> Array:
	var out: Array = []
	if controller == null or controller.policies == null:
		return out
	var ps: PolicyState = controller.policies
	for id in ps.offers():
		out.append({"id": id, "state": "offer"})
	for id in ps.tree().perks:
		if ps.excluded_by_owned(str(id)):
			out.append({"id": str(id), "state": "excluded"})
	return out


## Raises the Policy Committee modal and halts the clock when a granted pick awaits adoption and
## nothing outranks it. Called where the grant lands (the round boundary, a takeover, a load) and
## from the clock's pause hook: a pick that waited behind a crisis, a contract or the monopoly
## summary is raised the moment that modal closes and the clock, which the controller's interrupt
## check stops again on the next sub-tick, trips. Two picks pending show one after the other.
func _raise_policy_if_pending() -> void:
	if controller == null or controller.policies == null or controller.policies.pending() <= 0:
		return
	if overlay_state != OVERLAY_NONE:
		return
	policy_cursor = 0
	controller.sim_clock.pause()
	_set_overlay(OVERLAY_POLICY)


## D-pad: moves the cursor over the offered nodes (no wrap). False at either end.
func move_policy_cursor(delta: int) -> bool:
	if controller == null or controller.policies == null:
		return false
	var count: int = controller.policies.offers().size()
	var next: int = clampi(policy_cursor + delta, 0, maxi(0, count - 1))
	var moved: bool = next != policy_cursor
	policy_cursor = next
	return moved


## A: adopts the policy under the cursor. The clock resumes unless another pick or modal waits.
func adopt_policy_under_cursor() -> bool:
	if overlay_state != OVERLAY_POLICY or controller == null or controller.policies == null:
		return false
	var offers: Array[String] = controller.policies.offers()
	if offers.is_empty():
		return false
	policy_cursor = clampi(policy_cursor, 0, offers.size() - 1)
	return adopt_policy(offers[policy_cursor])


## Adopts `id` with the pending pick (the controller refuses an id that is not on offer), posts its
## GalNet line, closes the modal and resumes the clock unless a second pick is waiting. Used by
## the A press; kept public for callers that already know the id.
func adopt_policy(id: String) -> bool:
	if controller == null:
		return false
	var before_held: Array = controller.world.held_by(Takeover.PLAYER) if controller.world != null else []
	if not controller.adopt_policy(id):
		return false
	if hud != null:
		var node: Dictionary = controller.policies.tree().perks.get(id, {})
		hud.post_headline_tr("HL_POLICY_ADOPTED", [Loc.key_arg(str(node.get("name_key", "")))], "REGULATION", "INFO")
	var newly_taken: Array[String] = []
	if controller.world != null:
		for bid in controller.world.held_by(Takeover.PLAYER):
			if not before_held.has(bid):
				newly_taken.append(str(bid))
	if overlay_state == OVERLAY_POLICY:
		_set_overlay(OVERLAY_NONE)
	policy_cursor = 0
	if not newly_taken.is_empty():
		_refresh_world_mods()
		for bid in newly_taken:
			_post_baron_event({
				"kind": "takeover",
				"baron": bid,
				"holder": Takeover.PLAYER,
				"treasury": 0,
				"debt": 0,
				"forced_ch11": false,
			})
	_raise_next_pending_overlay()
	return true


func _refresh_world_mods() -> void:
	if market != null and controller != null and controller.world != null:
		market.set_world_mods(controller.world_mods())


# --- Monopoly / Takeover summary (Epic 3 task 9) ---

## Turns a world event (Barons.advance_round / accept / deliver) into its GalNet line.
func _post_baron_event(e: Dictionary) -> void:
	_post_baron_headline(e)
	if str(e.get("kind", "")) == "takeover" and str(e.get("holder", "")) == Takeover.PLAYER:
		if hud != null and hud.tactile_audio != null:
			hud.tactile_audio.play_sfx(TactileAudio.BARON_TAKEOVER)
		_raise_monopoly_if_any()
		# The corp's first baron earns a policy pick (Takeover.take); the monopoly summary,
		# when this takeover completed the set, outranks it.
		_raise_policy_if_pending()


## Raises the monopoly summary the first time the player holds every baron, unless a
## filing is pending or the takeover itself tipped the corp insolvent (the filing
## would forfeit the lot, so there is nothing to celebrate yet).
func _raise_monopoly_if_any() -> void:
	if controller == null or overlay_state != OVERLAY_NONE or controller.pending_bankruptcy:
		return
	if not controller.has_monopoly() or bool(controller.assess()["insolvent"]):
		return
	if controller.check_monopoly():
		controller.sim_clock.pause()
		_set_overlay(OVERLAY_MONOPOLY)


## Numbers for the monopoly summary state.
func monopoly_summary() -> Dictionary:
	if controller == null or controller.world == null:
		return {}
	var held: int = controller.world.held_by(Takeover.PLAYER).size()
	return {
		"barons_held": held,
		"barons_total": controller.world.ids().size(),
		"net_worth": controller.net_worth(),
		"peak_net_worth": controller.peak_net_worth,
		"rounds": controller.get_current_round(),
		"corp_number": controller.corp_number,
		"severance_pending": held * Parachutes.SEVERANCE_PER_BARON,
		"first_site": rescue_first_site(),
	}


## A: carry on from the monopoly summary. The clock resumes, and the Sol System Rescue
## Project opens (#32): phase 1 is live and its site's books are embargoed from now on. A
## project that already exists (the player re-took the barons after a filing) stays as it is.
func acknowledge_monopoly() -> bool:
	if overlay_state != OVERLAY_MONOPOLY or controller == null:
		return false
	if controller.open_rescue():
		_refresh_world_mods()
		_post_rescue_open()
	_set_overlay(OVERLAY_NONE)
	_raise_next_pending_overlay()
	return true


# --- Sovereign Decree (#33) ---

## Raises the sovereign decree modal and halts the clock when an expropriation decree
## awaits acknowledgement and nothing outranks it.
func _raise_sovereign_if_pending() -> void:
	if controller == null or controller.sovereign == null or not controller.sovereign.is_active():
		return
	if not _sovereign_decree_pending:
		return
	if overlay_state != OVERLAY_NONE:
		return
	sovereign_cursor = 0
	controller.sim_clock.pause()
	_set_overlay(OVERLAY_SOVEREIGN_DECREE)


## D-pad: moves the cursor over the sovereign counter options (0..3).
func move_sovereign_cursor(delta: int) -> bool:
	if overlay_state != OVERLAY_SOVEREIGN_DECREE:
		return false
	var next: int = clampi(sovereign_cursor + delta, 0, 3)
	var moved: bool = next != sovereign_cursor
	sovereign_cursor = next
	return moved


## A: executes the sovereign option under the cursor (or given index).
func execute_sovereign_option(idx: int = -1) -> bool:
	if overlay_state != OVERLAY_SOVEREIGN_DECREE or controller == null or controller.sovereign == null:
		return false
	var opt_idx: int = sovereign_cursor if idx < 0 else idx
	match opt_idx:
		0:
			var ok_b: bool = controller.resolve_sovereign_bribe()
			if not ok_b:
				_bump()
			return ok_b
		1:
			var ok_d: bool = controller.resolve_sovereign_debt_choke()
			if not ok_d:
				_bump()
			return ok_d
		2:
			if _privatize_would_bankrupt():
				_bump()
				return false
			var ok_p: bool = controller.resolve_sovereign_privatize()
			if not ok_p:
				_bump()
			return ok_p
		3:
			_sovereign_decree_pending = false
			_set_overlay(OVERLAY_NONE)
			_raise_next_pending_overlay()
			return true
	return false


## True when paying the Sovereign Privatize buyout cost would leave the corp insolvent under Chapter 11.
func _privatize_would_bankrupt() -> bool:
	if controller == null or controller.sovereign == null:
		return false
	if not controller.sovereign.can_privatize(controller.cr, controller.has_buyout_perk()):
		return false
	var cost: int = controller.sovereign.get_privatize_cost(controller.has_buyout_perk())
	var snap: Dictionary = controller.snapshot()
	snap["cr"] = controller.cr - cost
	return bool(Chapter11.assess(snap, controller.haircut_bps())["insolvent"])


## Explicitly shows the sovereign decree modal, pausing the sim clock.
func show_sovereign_decree() -> bool:
	if controller == null or controller.sovereign == null or not controller.sovereign.is_active():
		return false
	if overlay_state != OVERLAY_NONE or controller.is_run_over() or controller.pending_bankruptcy:
		return false
	sovereign_cursor = 0
	controller.sim_clock.pause()
	_set_overlay(OVERLAY_SOVEREIGN_DECREE)
	return true


# --- GalNet headlines & board tags (delegated to GalnetFeed) ---

func _post_baron_headline(e: Dictionary) -> void:
	GalnetFeed.post_baron_headline(hud, controller, e)


## An order queued into Sol Central's call auction (nothing has traded yet).
func _on_auction_queued(p: Dictionary) -> void:
	GalnetFeed.post_auction_queued(hud, p)
	if hud != null and hud.tactile_audio != null:
		var side: String = str(p.get("side", "")).to_upper()
		hud.tactile_audio.play_sfx(TactileAudio.ORDER_BUY if side == "BUY" else TactileAudio.ORDER_SELL)


func _post_rescue_open() -> void:
	GalnetFeed.post_rescue_open(hud, controller)


func _post_rescue_phase(res: Dictionary) -> void:
	GalnetFeed.post_rescue_phase(hud, controller, res)


func rival_tag(station: String, commodity: String) -> String:
	return GalnetFeed.rival_tag(controller, station, commodity)


func squeeze_tag(station: String, commodity: String) -> String:
	return GalnetFeed.squeeze_tag(controller, station, commodity)


func auction_tag(station: String, commodity: String) -> String:
	return GalnetFeed.auction_tag(controller, station, commodity)


func rescue_tag(station: String, commodity: String) -> String:
	return GalnetFeed.rescue_tag(controller, station, commodity)


func lever_tag(station: String, commodity: String) -> String:
	return GalnetFeed.lever_tag(controller, station, commodity)


func hoard_tag(station: String, commodity: String) -> String:
	return GalnetFeed.hoard_tag(controller, station, commodity)


func pipeline_tag(station: String, commodity: String) -> String:
	return GalnetFeed.pipeline_tag(controller, station, commodity)


# --- Desk notes & sidebar rows (delegated to DeskNotesView) ---

func auction_lines(station: String, commodity: String) -> Array:
	return DeskNotesView.auction_lines(controller, market, station, commodity)


var _first_site: String = ""


## Where phase 1 of the Rescue Project is built (the open project's, else the shipped data's).
func rescue_first_site() -> String:
	var site: String = DeskNotesView.rescue_first_site(controller, _first_site)
	if (controller == null or controller.rescue == null or not controller.rescue.is_open()) and _first_site == "":
		_first_site = site
	return site


func rescue_lines(station: String) -> Array:
	return DeskNotesView.rescue_lines(controller, station)


func rescue_clock_pct() -> int:
	return DeskNotesView.rescue_clock_pct(controller)


func rescue_stats() -> Dictionary:
	return DeskNotesView.rescue_stats(controller)


func takeover_state(station: String) -> String:
	return DeskNotesView.takeover_state(controller, station)


func takeover_lines(station: String) -> Array:
	return DeskNotesView.takeover_lines(controller, station)


func fleet_health_lines(station: String = "") -> Array:
	return DeskNotesView.fleet_health_lines(controller, station)


func baron_distress_lines(station: String) -> Array:
	return DeskNotesView.baron_distress_lines(controller, station)


func lever_notes(station: String) -> Array:
	return DeskNotesView.lever_notes(controller, station)


func bounty_notes() -> Array:
	return DeskNotesView.bounty_notes(controller)


func toll_line(station: String) -> String:
	return DeskNotesView.toll_line(controller, station)


# --- Sol Central call auction ---

## B on the Market tab takes queued auction orders back before it leaves the tab.
func withdraw_auction_orders() -> int:
	if controller == null or controller.world == null or controller.docked_at == "":
		return 0
	var n: int = controller.world.withdraw_auction_orders(controller.docked_at)
	if n > 0 and hud != null:
		var id: String = controller.world.baron_at(controller.docked_at)
		hud.post_headline_tr("HL_SOL_WITHDRAWN", [Loc.maker_arg(id), n], "MARKET", "INFO")
		if hud.tactile_audio != null:
			hud.tactile_audio.play_sfx(TactileAudio.ORDER_CANCEL)
	return n


# --- Takeover (Epic 3 task 7): the distress auction and held barons ---

## Why the last share buy was refused ("" when it worked); see buy_shares().
var last_shares_reason: String = ""


## ACT_SHARES (#134): bid for the whole standing lot of the baron anchoring the docked
## station at the player's own value per share; the lot clears, one price for every winner, at
## the next round boundary. Pressing it again raises the top price by bid_step_bps (to outbid a fleet). At a baron a rival fleet holds
## it tenders for the shares the player needs at the fleet's asking price (recapture); with no
## lot and the Hostile Buyout Line it tenders for the public float. Returns true when a bid was
## placed or shares changed hands. A takeover at the threshold happens inside a recapture.
func buy_shares() -> bool:
	if controller == null or controller.world == null or controller.docked_at == "":
		return false
	var o: Dictionary = controller.world.distress_at(controller.docked_at)
	var res: Dictionary
	var bid_placed: bool = false
	var tid: String = controller.world.baron_at(controller.docked_at)
	var ts: BaronState = controller.world.state(tid) if tid != "" else null
	if not o.is_empty():
		var value: int = controller.world.share_value(tid, Takeover.PLAYER, controller)
		# The first press bids at the player's value; each press after it, in the same lot, raises
		# the top price by takeover.bid_step_bps, which is how the player outbids a fleet.
		var prior: Dictionary = Takeover.player_bid(controller.world, tid)
		if not prior.is_empty():
			value = maxi(value, int(prior["px"]) + maxi(1, int(prior["px"]) * int(Takeover.settings(controller.world)["bid_step_bps"]) / 10000))
		res = controller.world.submit_bid(controller, controller.docked_at, int(o["qty"]), value)
		bid_placed = bool(res["ok"])
	elif ts != null and ts.holder != "" and ts.holder != Takeover.PLAYER and controller.world.rival(ts.holder) != null:
		var need: int = Takeover.threshold_for(controller.world, Takeover.PLAYER, controller) - Takeover.shares_of(controller.world, tid, Takeover.PLAYER)
		res = controller.world.recapture_shares(controller, controller.docked_at, ts.holder, need, controller.world.share_value(tid, ts.holder, controller))
	else:
		# No lot on offer: with the Hostile Buyout Line the same key tenders for the public float.
		var to: Dictionary = Takeover.tender_offer(controller.world, tid, controller) if tid != "" else {}
		if to.is_empty():
			return false  # nothing to buy here: the key does nothing
		res = controller.world.tender_shares(controller, controller.docked_at, int(to["qty"]))
	last_shares_reason = "" if bool(res["ok"]) else str(res["reason"])
	if not bool(res["ok"]):
		if hud != null:
			hud.post_headline_tr("HL_SHARES_REFUSED", [Loc.key_arg(Takeover.reason_key(last_shares_reason))], "MARKET", "WARNING")
			if hud.tactile_audio != null:
				hud.tactile_audio.play_sfx(TactileAudio.NAV_BUMP)
		return false
	_refresh_world_mods()  # a taken baron's pipeline premium is gone; its repricing posts first
	if bid_placed and hud != null:
		hud.post_headline_tr("HL_BID_PLACED", [int(res["n"]), Loc.maker_arg(tid), int(res["max_price"]), int(o["px"])], "MARKET", "INFO")
	for e in res["events"]:
		_post_baron_event(e)
	if hud != null and hud.tactile_audio != null:
		hud.tactile_audio.play_sfx(TactileAudio.ORDER_BUY)
	return true


# --- Rescue Project (#32) ---

## Why the last project delivery was refused ("" when it worked); see deliver_to_project().
var last_project_reason: String = ""


## ACT_PROJECT (#32): deliver what the hold can give the open phase of the Rescue Project at
## the docked station (RescueProject.deposit does the arithmetic). A refusal changes nothing and
## says why on the ticker; a delivery posts its line, a finished phase moves the embargo to the
## next site and re-derives the rent bonus, and the last phase wins the run. Returns true when
## cargo was delivered.
func deliver_to_project() -> bool:
	if controller == null or controller.is_run_over():
		return false
	var rp: RescueProject = controller.rescue
	var res: Dictionary
	if rp == null:
		res = {"ok": false, "reason": RescueProject.R_NOT_OPEN}
	else:
		res = rp.deposit(controller, controller.docked_at, controller.get_current_round())
	last_project_reason = "" if bool(res["ok"]) else str(res["reason"])
	if not bool(res["ok"]):
		if hud != null:
			hud.post_headline_tr("HL_RESCUE_REFUSED", [Loc.key_arg(RescueProject.reason_key(last_project_reason))], "MARKET", "WARNING")
			if hud.tactile_audio != null:
				hud.tactile_audio.play_sfx(TactileAudio.NAV_BUMP)
		return false
	var units: int = 0
	for c in res["units"]:
		units += int(res["units"][c])
	if hud != null:
		hud.post_headline_tr("HL_RESCUE_DELIVER", [units, Loc.station_arg(controller.docked_at), int(res["fee"])], "MARKET", "INFO")
	if bool(res["phase_complete"]):
		controller.sync_rent_bonus()
		_refresh_world_mods()  # the embargo moves to the next site (or ends with the project)
		_post_rescue_phase(res)
		if bool(res["won"]):
			controller.finish_rescue()
	if hud != null and hud.tactile_audio != null:
		hud.tactile_audio.play_sfx(TactileAudio.MARKET_BELL if (bool(res["phase_complete"]) or bool(res["won"])) else TactileAudio.ORDER_SELL)
	return true


# --- Levers (Epic 3 task 8): corner, margin, credit line, tender ---

## Why the last credit line was refused ("" when it was extended); see extend_credit().
var last_credit_reason: String = ""


## ACT_CREDIT: extend the standard credit line to the baron anchoring the docked
## station (lever c). Returns true when the line was extended.
func extend_credit() -> bool:
	if controller == null or controller.world == null or controller.docked_at == "":
		return false
	if controller.world.baron_at(controller.docked_at) == "":
		return false
	var res: Dictionary = controller.world.open_credit(controller, controller.docked_at)
	last_credit_reason = "" if bool(res["ok"]) else str(res["reason"])
	if not bool(res["ok"]):
		if hud != null:
			hud.post_headline_tr("HL_CREDIT_REFUSED", [Loc.key_arg(Levers.reason_key(last_credit_reason))], "DEBT", "WARNING")
			if hud.tactile_audio != null:
				hud.tactile_audio.play_sfx(TactileAudio.NAV_BUMP)
		return false
	for e in res["events"]:
		_post_baron_event(e)
	if hud != null and hud.tactile_audio != null:
		hud.tactile_audio.play_sfx(TactileAudio.ORDER_BUY)
	return true


func _on_margin_call(amount: int) -> void:
	if hud != null:
		hud.post_headline_tr("HL_MARGIN_CALL", [amount], "CRISIS", "WARNING")

## Swaps in a restored StationMarket (loading a saved run) and rebinds the HUD to it.
func set_market(m: StationMarket) -> void:
	market = m
	if hud != null:
		hud.market = market


# --- Docking and travel (#111) ---

## Docks the player at `station` and points the HUD at it. This is the run's
## starting dock only: binding or rebinding never calls it, so a loaded save
## (docked elsewhere, or in transit) keeps its place.
func dock_at(station: String) -> void:
	var s: String = station.to_lower()
	if controller != null and Transit.STATIONS.has(s):
		controller.docked_at = s
		controller.transit = {}
	if market != null:
		market.unlock_station(s)
	map_action_cursor = 0
	if hud != null and Transit.STATIONS.has(s):
		hud.set_station(s)
		if hud.gamepad_focus != null:
			hud.gamepad_focus.set_zone(GamepadFocus.Zone.ORDER_BOOK if tab == Tab.MARKET else GamepadFocus.Zone.TACTICAL_MAP)


func _on_station_changed(_station: String) -> void:
	map_action_cursor = 0


## Live contextual actions on Tab.MAP in priority order (#275).
## depart is always index 0 when another station is selected so A-to-depart flows stay intact.
func map_context_actions() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if controller == null or hud == null or controller.is_in_transit():
		return out
	if hud.active_station != controller.docked_at:
		out.append({
			"id": "depart",
			"label_key": "HUD_PROMPT_DEPART",
			"action": ACT_SUBMIT,
			"enabled": true,
		})
	if controller.is_run_over() or controller.pending_bankruptcy or controller.docked_at == "":
		return out
	var rp: RescueProject = controller.rescue
	var at_rescue_site: bool = rp != null and rp.is_open() and controller.docked_at == str(rp.current().get("site", ""))
	if at_rescue_site:
		var pv: Dictionary = rp.preview(controller, controller.docked_at)
		out.append({
			"id": "project",
			"kind": "rescue",
			"label_key": "HUD_PROMPT_DELIVER",
			"action": ACT_PROJECT,
			"enabled": bool(pv.get("ok", false)),
		})
	elif controller.sovereign != null and controller.sovereign.is_active():
		out.append({
			"id": "project",
			"kind": "decree",
			"label_key": "HUD_PROMPT_DECREE",
			"action": ACT_PROJECT,
			"enabled": true,
		})
	if controller.world != null:
		var tid: String = controller.world.baron_at(controller.docked_at)
		var ts: BaronState = controller.world.state(tid) if tid != "" else null
		var has_lot: bool = not controller.world.distress_at(controller.docked_at).is_empty()
		var has_recapture: bool = ts != null and ts.holder != "" and ts.holder != Takeover.PLAYER and controller.world.rival(ts.holder) != null
		var has_tender: bool = (not has_lot) and ts != null and ts.holder == "" and not Takeover.tender_offer(controller.world, tid, controller).is_empty()
		if has_lot or has_recapture or has_tender:
			out.append({
				"id": "shares",
				"label_key": "HUD_PROMPT_BUY_SHARES",
				"action": ACT_SHARES,
				"enabled": true,
			})
		if ts != null and ts.holder == "" and Levers.credit(controller.world, tid).is_empty() and Levers.is_pressed(controller.world, tid):
			out.append({
				"id": "credit",
				"label_key": "HUD_PROMPT_CREDIT_LINE",
				"action": ACT_CREDIT,
				"enabled": true,
			})
	return out


func has_map_desk_actions() -> bool:
	for act in map_context_actions():
		if str(act.get("id", "")) != "depart":
			return true
	return false


func focused_map_action() -> Dictionary:
	var actions: Array[Dictionary] = map_context_actions()
	if actions.is_empty():
		map_action_cursor = 0
		return {}
	map_action_cursor = clampi(map_action_cursor, 0, actions.size() - 1)
	return actions[map_action_cursor]


func move_map_action_cursor(delta: int) -> bool:
	if tab != Tab.MAP or controller == null or controller.is_in_transit():
		return false
	var actions: Array[Dictionary] = map_context_actions()
	if actions.size() <= 1:
		map_action_cursor = 0
		return false
	var before: int = clampi(map_action_cursor, 0, actions.size() - 1)
	map_action_cursor = clampi(before + delta, 0, actions.size() - 1)
	return map_action_cursor != before


func activate_map_context_action(action_id: String = "") -> bool:
	var actions: Array[Dictionary] = map_context_actions()
	var target: Dictionary = {}
	if action_id == "":
		if not actions.is_empty():
			map_action_cursor = clampi(map_action_cursor, 0, actions.size() - 1)
			target = actions[map_action_cursor]
	else:
		for i in actions.size():
			if str(actions[i].get("id", "")) == action_id:
				map_action_cursor = i
				target = actions[i]
				break
	if target.is_empty():
		return depart_to_selected() if action_id == "" or action_id == "depart" else false
	var tid: String = str(target.get("id", ""))
	match tid:
		"depart":
			return depart_to_selected()
		"project":
			if str(target.get("kind", "")) == "decree":
				return show_sovereign_decree()
			return deliver_to_project()
		"shares":
			return buy_shares()
		"credit":
			return extend_credit()
	return false


## Points the HUD at where a loaded run actually is: the dock, or the voyage's
## destination while in transit. Does not move the ship.
func sync_hud_to_ship() -> void:
	if controller == null or hud == null:
		return
	var s: String = controller.docked_at
	if controller.is_in_transit():
		s = str(controller.transit["destination"])
	if Transit.STATIONS.has(s):
		hud.set_station(s)


## A on the Map tab: leave the docked station for the station LT/RT selected.
## Returns true when the ship left. Otherwise last_depart_reason says why.
func depart_to_selected() -> bool:
	if controller == null or hud == null:
		return false
	_pending_depart_escort = false
	_pending_depart_escort_fee = 0
	if escort_enabled and not controller.is_in_transit():
		var eq: Dictionary = escort_quote(hud.active_station)
		var fee: int = int(eq.get("fee", 0))
		var plan: Dictionary = controller.can_depart(hud.active_station, market, hud.active_lane)
		var reserve: int = int(plan.get("toll", 0)) + int(plan.get("fuel_cr", 0)) + int(plan.get("fuel_fee", 0))
		var head: int = controller.world.lethal_headroom(controller) if controller.world != null else maxi(0, controller.cr)
		if bool(eq.get("eligible", false)):
			if bool(eq.get("affordable", false)) and fee > 0 and controller.cr >= reserve + fee and head >= reserve + fee:
				_pending_depart_escort = true
				_pending_depart_escort_fee = fee
			else:
				escort_enabled = false
				last_depart_reason = "INSUFFICIENT_CR"
				last_depart_check = {"ok": false, "reason": "INSUFFICIENT_CR", "escort_fee": fee, "required_cr": reserve + fee}
				if hud.tactile_audio != null:
					hud.tactile_audio.play_sfx(TactileAudio.NAV_BUMP)
				return false
		else:
			escort_enabled = false
	var res: Dictionary = controller.depart(hud.active_station, market, hud.active_lane, insurance_enabled)
	_pending_depart_escort = false
	_pending_depart_escort_fee = 0
	last_depart_reason = "" if bool(res["ok"]) else str(res["reason"])
	last_depart_check = res
	if not bool(res["ok"]) and hud.tactile_audio != null:
		hud.tactile_audio.play_sfx(TactileAudio.NAV_BUMP)
	return bool(res["ok"])


## Pre-departure cargo insurance quote adjusted for route reserve (#266).
func cargo_insurance_quote(dest: String = "") -> Dictionary:
	if controller == null:
		return {"value_cr": 0, "premium_cr": 0, "waived": false, "payout_bps": Hazards.INSURANCE_PAYOUT_BPS, "affordable": false, "eligible": false}
	var q: Dictionary = controller.cargo_insurance_quote()
	var val: int = int(q.get("value_cr", 0))
	var prem: int = int(q.get("premium_cr", 0))
	var waived: bool = bool(q.get("waived", false))
	var reserve: int = 0
	var target: String = dest if dest != "" else (hud.active_station if hud != null else "")
	if target != "" and not controller.is_in_transit() and controller.docked_at != "" and target != controller.docked_at:
		var plan: Dictionary = controller.can_depart(target, market, hud.active_lane if hud != null else "")
		if int(plan.get("rounds", 0)) > 0:
			reserve = int(plan.get("toll", 0)) + int(plan.get("fuel_cr", 0)) + int(plan.get("fuel_fee", 0))
	if escort_enabled:
		reserve += int(escort_quote(target).get("fee", 0))
	var eligible: bool = val > 0
	q["eligible"] = eligible
	q["affordable"] = eligible and (waived or controller.cr >= reserve + prem)
	return q


## Toggles pre-departure cargo insurance on/off for the next voyage (#266).
func toggle_insurance() -> bool:
	if controller == null or controller.is_in_transit() or controller.is_run_over() or controller.pending_bankruptcy:
		_bump()
		return false
	if insurance_enabled:
		insurance_enabled = false
		_click()
		action_handled.emit(ACT_TOGGLE_INSURANCE)
		return true
	var q: Dictionary = cargo_insurance_quote()
	if not bool(q.get("eligible", false)) or not bool(q.get("affordable", false)):
		_bump()
		return false
	insurance_enabled = true
	_click()
	action_handled.emit(ACT_TOGGLE_INSURANCE)
	return true


## Active storm delay & overburn resource quote during transit (#266).
func storm_delay_info() -> Dictionary:
	if controller == null or not controller.is_in_transit():
		return {"active": false, "delay_rounds": 0, "fuel_units": 0, "hull_pct": 0, "can_fuel": false, "can_hull": false, "have_fuel": 0, "have_hull": 100}
	var delay_r: int = int(controller.transit.get("delay_rounds", 0))
	var cost: Dictionary = Hazards.overburn_cost(delay_r)
	var need_fuel: int = int(cost["fuel_units"])
	var need_hull: int = int(cost["hull_pct"])
	var have_fuel: int = maxi(0, int(controller.cargo.get("FUEL", 0)))
	var have_hull: int = int(controller.ships[0].get("hull_pct", 100)) if (not controller.ships.is_empty() and controller.ships[0] is Dictionary) else 100
	return {
		"active": delay_r > 0,
		"delay_rounds": delay_r,
		"fuel_units": need_fuel,
		"hull_pct": need_hull,
		"have_fuel": have_fuel,
		"have_hull": have_hull,
		"can_fuel": delay_r > 0 and have_fuel >= need_fuel,
		"can_hull": delay_r > 0 and have_hull > need_hull,
	}


## Executes mid-transit storm delay overburn ("auto", "fuel", or "hull") (#266).
func overburn_storm_delay(mode: String = "auto") -> Dictionary:
	if controller == null:
		return {"ok": false, "reason": "NO_CONTROLLER"}
	var res: Dictionary = controller.overburn_storm_delay(mode)
	if bool(res.get("ok", false)):
		if hud != null:
			var spent_label: String = "-%d FUEL" % int(res.get("fuel_spent", 0)) if str(res.get("mode", "")) == "fuel" else "-%d%%" % int(res.get("hull_pct_spent", 0))
			hud.post_headline_tr("HL_OVERBURN_DONE", [int(res.get("delay_negated", 0)), spent_label], "TRANSIT", "INFO")
			if hud.tactile_audio != null:
				hud.tactile_audio.play_sfx(TactileAudio.TRANSIT_BURN)
		action_handled.emit(ACT_OVERBURN)
	else:
		if hud != null:
			hud.post_headline_tr("HL_OVERBURN_REFUSED", [str(res.get("reason", "INVALID")).to_lower().replace("_", " ")], "TRANSIT", "WARNING")
		_bump()
	return res


## Next default wingman model/price quote for the Fleet tab (#266).
func next_wingman_model() -> String:
	if controller == null:
		return RunController.WINGMAN_ROLE_ESCORT
	for s in controller.ships:
		if s is Dictionary and bool((s as Dictionary).get("auxiliary", false)) and str(s.get("role", "")) == RunController.WINGMAN_ROLE_ESCORT:
			return RunController.WINGMAN_ROLE_SHUTTLE
	return RunController.WINGMAN_ROLE_ESCORT


## Purchases an auxiliary Wingman Hull (Armed Escort or Auto Shuttle) (#266).
func buy_wingman(role_or_model: String = "") -> Dictionary:
	if controller == null:
		return {"ok": false, "reason": "NO_CONTROLLER"}
	var model: String = role_or_model.strip_edges().to_lower()
	if model == "":
		model = next_wingman_model()
	var res: Dictionary = controller.buy_wingman(model)
	if bool(res.get("ok", false)):
		var ship: Dictionary = res.get("ship", {}) as Dictionary
		var role_key: String = "FLEET_ROLE_ESCORT" if str(ship.get("role", "")) == RunController.WINGMAN_ROLE_ESCORT else "FLEET_ROLE_SHUTTLE"
		if hud != null:
			hud.post_headline_tr("HL_WINGMAN_BOUGHT", [str(ship.get("name", ship.get("id", ""))), Loc.key_arg(role_key), Loc.group_digits(int(res.get("price", 0)))], "MARKET", "INFO")
			if hud.tactile_audio != null:
				hud.tactile_audio.play_sfx(TactileAudio.MARKET_BELL)
		action_handled.emit(ACT_BUY_WINGMAN)
	else:
		if hud != null:
			hud.post_headline_tr("HL_WINGMAN_REFUSED", [str(res.get("reason", "INVALID")).to_lower().replace("_", " ")], "MARKET", "WARNING")
		_bump()
	return res


## Returns the selected hull's wingman id if it is an auxiliary hull, else "".
func selected_wingman_id() -> String:
	if controller == null or controller.ships.is_empty():
		return ""
	var idx: int = selected_hull()
	var ship = controller.ships[idx]
	if ship is Dictionary and bool((ship as Dictionary).get("auxiliary", false)):
		return str(ship.get("id", ""))
	return ""


## Toggles an auxiliary wingman's role between Armed Escort and Auto Shuttle (#266).
func toggle_wingman_role(wingman_id: String = "") -> Dictionary:
	if controller == null:
		return {"ok": false, "reason": "NO_CONTROLLER"}
	var target_id: String = wingman_id.strip_edges()
	if target_id == "":
		target_id = selected_wingman_id()
	if target_id == "":
		for s in controller.ships:
			if s is Dictionary and bool((s as Dictionary).get("auxiliary", false)):
				target_id = str(s.get("id", ""))
				break
	if target_id == "":
		_bump()
		return {"ok": false, "reason": "WINGMAN_NOT_FOUND"}
	var cur_role: String = RunController.WINGMAN_ROLE_ESCORT
	for s in controller.ships:
		if s is Dictionary and str(s.get("id", "")) == target_id:
			cur_role = str(s.get("role", RunController.WINGMAN_ROLE_ESCORT))
			break
	var next_role: String = RunController.WINGMAN_ROLE_SHUTTLE if cur_role == RunController.WINGMAN_ROLE_ESCORT else RunController.WINGMAN_ROLE_ESCORT
	var res: Dictionary = controller.assign_wingman_role(target_id, next_role)
	if bool(res.get("ok", false)):
		var role_key: String = "FLEET_ROLE_ESCORT" if next_role == RunController.WINGMAN_ROLE_ESCORT else "FLEET_ROLE_SHUTTLE"
		if hud != null:
			hud.post_headline_tr("HL_WINGMAN_ROLE", [target_id.to_upper(), Loc.key_arg(role_key)], "MARKET", "INFO")
		_click()
		action_handled.emit(ACT_TOGGLE_WINGMAN_ROLE)
	else:
		_bump()
	return res


## Ceres black-market fenced raid cargo lots available now (#266).
func fenced_lots_available() -> Array[Dictionary]:
	if controller == null or controller.fenced_lots.is_empty() or controller.is_in_transit() or controller.docked_at != Piracy.FENCE_STATION:
		var empty: Array[Dictionary] = []
		return empty
	return Corridors.fenced_lots(controller)


## Claims up to `qty` units (0 = max affordable that fits) from a Ceres fenced-loot lot (#266).
func claim_fenced_lot(lot_id: String = "", qty: int = 0) -> Dictionary:
	if controller == null:
		return {"ok": false, "reason": "NO_CONTROLLER"}
	var lots: Array[Dictionary] = fenced_lots_available()
	if lots.is_empty():
		_bump()
		return {"ok": false, "reason": "NO_FENCED_LOTS"}
	var chosen: Dictionary = lots[0]
	if lot_id != "":
		chosen = {}
		for l in lots:
			if str(l.get("lot_id", "")) == lot_id:
				chosen = l
				break
		if chosen.is_empty():
			_bump()
			return {"ok": false, "reason": "LOT_NOT_FOUND"}
	var unit_px: int = maxi(1, int(chosen.get("unit_price_cr", 1)))
	var max_afford: int = controller.cr / unit_px
	var buy_qty: int = qty if qty > 0 else mini(int(chosen.get("qty", 0)), mini(controller.get_remaining_cargo_capacity(), maxi(1, max_afford)))
	var res: Dictionary = Corridors.buy_fenced_lot(controller, controller.world, str(chosen.get("lot_id", "")), buy_qty)
	if bool(res.get("ok", false)):
		if hud != null:
			hud.post_headline_tr("HL_FENCE_CLAIMED", [
				int(res.get("qty", 0)),
				Loc.commodity_arg(str(res.get("commodity", "")), false),
				Loc.group_digits(int(res.get("cost_cr", 0))),
				int(res.get("heat_applied", 0)),
			], "MARKET", "WARNING" if int(res.get("heat_applied", 0)) > 0 else "INFO")
			if hud.tactile_audio != null:
				hud.tactile_audio.play_sfx(TactileAudio.ORDER_BUY)
		action_handled.emit(ACT_CLAIM_FENCED_LOT)
	else:
		if hud != null:
			hud.post_headline_tr("HL_FENCE_REFUSED", [str(res.get("reason", "INVALID")).to_lower().replace("_", " ")], "MARKET", "WARNING")
		_bump()
	return res


## Macro regime metadata ({} when none active) (#266).
func macro_regime_info() -> Dictionary:
	return controller.macro_regime_info() if controller != null else {}


## Active post-win Ascension Mandate metadata ({} when none active) (#266).
func active_mandate_info() -> Dictionary:
	if controller == null or controller.active_mandate == "":
		return {}
	return Commission.mandate_spec(controller.active_mandate)


## Pre-departure escort quote for the current hold and target destination.
func escort_quote(dest: String = "") -> Dictionary:
	if controller == null:
		return {"cargo_value": 0, "fee": 0, "cut_bps": int(round(Piracy.ESCORT_CUT * 10000.0)), "affordable": false, "eligible": false}
	var hold: Dictionary = Corridors.hold_value(controller)
	var com: String = str(hold["commodity"])
	var val: int = int(hold["value"])
	var qty: int = int(controller.cargo.get(com, 0))
	var reserve: int = 0
	var target: String = dest if dest != "" else (hud.active_station if hud != null else "")
	if target != "" and not controller.is_in_transit() and controller.docked_at != "" and target != controller.docked_at:
		var plan: Dictionary = controller.can_depart(target, market, hud.active_lane if hud != null else "")
		if int(plan.get("rounds", 0)) > 0:
			reserve = int(plan.get("toll", 0)) + int(plan.get("fuel_cr", 0)) + int(plan.get("fuel_fee", 0))
	var avail: int = maxi(0, controller.cr - reserve)
	var eq: Dictionary = Piracy.escort_quote(com, qty, avail, val)
	var eligible: bool = val >= Corridors.min_hold_value() and int(eq["fee"]) > 0
	eq["eligible"] = eligible
	eq["affordable"] = eligible and bool(eq["affordable"])
	return eq


## Toggles pre-departure security escort on/off for the next voyage.
func toggle_escort() -> bool:
	if controller == null or controller.is_in_transit() or controller.is_run_over() or controller.pending_bankruptcy:
		_bump()
		return false
	if escort_enabled:
		escort_enabled = false
		_click()
		action_handled.emit(ACT_TOGGLE_ESCORT)
		return true
	var eq: Dictionary = escort_quote()
	if not bool(eq.get("eligible", false)) or not bool(eq.get("affordable", false)):
		_bump()
		return false
	escort_enabled = true
	_click()
	action_handled.emit(ACT_TOGGLE_ESCORT)
	return true


## Player-facing line for the last refused departure ("" when none).
func depart_message() -> String:
	var dest: String = hud.active_station if hud != null else ""
	match last_depart_reason:
		"":
			return ""
		"IN_TRANSIT":
			return Loc.t("DEPART_IN_TRANSIT")
		"SAME_STATION":
			return Loc.t("DEPART_SAME_STATION")
		"INSUFFICIENT_CR":
			return Loc.t("DEPART_NO_TOLL") % Transit.calculate_toll(controller.docked_at, dest, 0.0, controller.toll_discount_bps())
		"INSUFFICIENT_FUEL":
			return Loc.t("DEPART_NO_FUEL") % [int(last_depart_check.get("fuel_units", 0)), int(last_depart_check.get("fuel_buy", 0)), int(last_depart_check.get("fuel_cr", 0)) + int(last_depart_check.get("fuel_fee", 0)) + int(last_depart_check.get("toll", 0))]
		"NO_ROUTE":
			return Loc.t("DEPART_NO_ROUTE")
	return Loc.t("DEPART_REFUSED")


func _on_transit_departed(info: Dictionary) -> void:
	last_depart_reason = ""
	var hired_escort: bool = false
	var escort_fee_paid: int = 0
	if _pending_depart_escort and _pending_depart_escort_fee > 0 and controller != null and not controller.is_run_over():
		var head: int = controller.world.lethal_headroom(controller) if controller.world != null else maxi(0, controller.cr)
		if controller.cr >= _pending_depart_escort_fee and head >= _pending_depart_escort_fee:
			controller.cr -= _pending_depart_escort_fee
			hired_escort = true
			escort_fee_paid = _pending_depart_escort_fee
			last_escort_fee = escort_fee_paid
			info["escort"] = true
			info["escort_fee"] = escort_fee_paid
			if not controller.transit.is_empty():
				controller.transit["escort"] = true
	_pending_depart_escort = false
	_pending_depart_escort_fee = 0
	escort_enabled = false
	insurance_enabled = false
	# Unlock the destination's books now, so its ladder is live while the player browses it.
	if market != null:
		market.unlock_station(str(info["destination"]))
	# Idle rival fleets see the departure (decision 9.5): the world moves them now, their
	# GalNet lines are posted after the player's own departure line below.
	var rival_events: Array = []
	var pending_raid_info: Dictionary = {}
	if controller != null and controller.world != null and market != null:
		var prev_interactive: bool = Corridors.interactive_mode
		Corridors.interactive_mode = interactive_piracy_enabled
		Corridors.last_pending_raid = {}
		rival_events = controller.world.react_to_departure(controller, market, info)
		pending_raid_info = Corridors.last_pending_raid
		Corridors.last_pending_raid = {}
		Corridors.interactive_mode = prev_interactive
	if hud == null:
		if not pending_raid_info.is_empty():
			pending_piracy = pending_raid_info
		return
	if hud.tactile_audio != null:
		hud.tactile_audio.play_sfx(TactileAudio.TRANSIT_BURN)
	var origin: Dictionary = Loc.station_arg(str(info["origin"]))
	var dest: Dictionary = Loc.station_arg(str(info["destination"]))
	var rounds: int = int(info["rounds"])
	if rounds == 1:
		hud.post_headline_tr("HL_SHIP_DEPART_ONE", [origin, dest], "TRANSIT", "INFO")
	else:
		hud.post_headline_tr("HL_SHIP_DEPART_MANY", [origin, dest, rounds], "TRANSIT", "INFO")
	if int(info["toll"]) > 0:
		hud.post_headline_tr("HL_BELT_TOLL", [int(info["toll"]), origin, dest], "TRANSIT", "WARNING")
	if hired_escort:
		hud.post_headline_tr("HL_ESCORT_HIRED", [Loc.group_digits(escort_fee_paid), int(round(Piracy.ESCORT_CUT * 100.0))], "TRANSIT", "INFO")
	if bool(info.get("insured", false)):
		var ins_pct: int = Hazards.INSURANCE_PAYOUT_BPS / 100
		if bool(info.get("insurance_waived", false)):
			hud.post_headline_tr("HL_INSURANCE_WAIVED", [ins_pct], "TRANSIT", "INFO")
		else:
			hud.post_headline_tr("HL_INSURANCE_BOUND", [Loc.group_digits(int(info.get("insurance_premium", 0))), ins_pct], "TRANSIT", "INFO")
	if int(info.get("fuel_burned", 0)) > 0:
		hud.post_headline_tr("HL_FUEL_BURN", [int(info["fuel_burned"]), int(info["fuel_hold"]), int(info["fuel_bought"]), int(info["fuel_cr"])], "TRANSIT", "INFO")
	for e in rival_events:
		_post_baron_event(e)
	if not pending_raid_info.is_empty():
		open_piracy_encounter(pending_raid_info)


func _on_transit_arrived(info: Dictionary) -> void:
	var dest: String = str(info["destination"])
	if market != null:
		market.unlock_station(dest)
	# An accepted defense contract is paid the moment the ship docks at the anchor
	# with the stock (Epic 3 task 4).
	if controller != null and controller.world != null:
		var done: Dictionary = controller.world.try_deliver(controller)
		if not done.is_empty():
			_post_baron_event(done)
			_refresh_world_mods()
	# Station delivery contracts (#216, #259): auto-fulfill on arrival (allowing partial delivery).
	if controller != null:
		var c_res: Dictionary = controller.fulfill_at_station("", true)
		if int(c_res.get("reward_cr", 0)) > 0 and hud != null and hud.tactile_audio != null:
			hud.tactile_audio.play_sfx(TactileAudio.MARKET_BELL)
		for f_ctr in c_res.get("fulfilled", []):
			if hud != null:
				hud.post_headline_tr("HL_CONTRACT_DELIVERED", [
					int(f_ctr.get("qty", 0)),
					Loc.commodity_arg(str(f_ctr.get("commodity", "")), false),
					Loc.station_arg(str(f_ctr.get("destination", dest)), false),
					Loc.group_digits(int(f_ctr.get("reward_paid", f_ctr.get("reward_cr", 0)))),
				], "MARKET", "INFO")
		# Record unclaimed derelict salvage beacon availability at the arrival station/round (#218, #259, #265).
		var rnd: int = controller.get_current_round()
		var s_key: String = "%d:%s" % [rnd, dest]
		var claimed: Dictionary = crisis_deck.salvage_claimed if crisis_deck != null else controller._salvage_claimed_fallback
		if not bool(claimed.get(s_key, false)) and should_spawn_salvage(controller.run_seed, rnd, dest, str(info.get("origin", ""))):
			pending_salvage = {"station": dest, "round": rnd, "key": s_key}
		else:
			pending_salvage = {}
	if hud == null:
		return
	# The book, ladder and quotes follow the dock, whatever the player was browsing.
	hud.set_station(dest)
	hud.post_headline_tr("HL_SHIP_ARRIVED", [Loc.station_arg(dest), Loc.station_arg(str(info["origin"]))], "TRANSIT", "INFO")
	var baron: String = str(info.get("toll_baron", ""))
	if int(info.get("docking_toll", 0)) > 0:
		var short: bool = int(info["docking_toll"]) < int(info.get("docking_toll_due", 0))
		hud.post_headline_tr("HL_DOCKING_TOLL_SHORT" if short else "HL_DOCKING_TOLL", [Loc.maker_arg(baron), int(info["docking_toll"]), Loc.station_arg(dest)], "TRANSIT", "WARNING")
	elif baron != "" and controller != null and controller.world != null and controller.world.is_insider(StationMarket.PLAYER_ID, baron) and controller.world.def(baron).get("privileges", {}).get("docking_toll_cr", 0) > 0:
		hud.post_headline_tr("HL_DOCKING_EXEMPT", [Loc.maker_arg(baron), Loc.station_arg(dest)], "TRANSIT", "INFO")
	if has_pending_salvage():
		open_salvage_encounter(dest)


# --- Baron privileges (Epic 3 task 3) ---
# pipeline_tag() and toll_line() are delegated to GalnetFeed and DeskNotesView above.


# --- Clock ---

## Steps the simulation by a real-time frame delta. Returns sub-ticks executed.
## Zero while paused, while the Chapter 11 overlay is up, or after collapse.
func advance(delta: float) -> int:
	# Raw delta is inspected first, ahead of the overlay/bankruptcy gates and the lag clamp.
	if controller != null and SimClock.is_wake_delta(delta):
		handle_wake("delta")
		return 0
	if hud != null and hud.gamepad_focus != null:
		if overlay_state == OVERLAY_NONE and tab == Tab.MARKET and not sleep_trap_active():
			hud.gamepad_focus.advance_qty_hold(delta)
		else:
			hud.gamepad_focus.end_qty_hold()
	if controller == null or overlay_state != OVERLAY_NONE:
		return 0
	return controller.advance(delta)


## Wake from suspend (raw-delta spike, or the platform pause/resume/focus notifications):
## discard slept time, auto-pause, flag the banner, re-anchor focus and tell listeners
## to re-arm audio. Zero sim ticks, doomsday ticks or market rounds run here.
func handle_wake(source: String = "delta") -> void:
	if controller == null:
		return
	var was_paused: bool = controller.sim_clock.paused
	controller.sim_clock.handle_suspend_wake(source if source != "delta" else "system_suspend")
	# A deliberate player pause is left as-is; only a pause the wake itself caused gets the banner.
	sleep_pause_active = sleep_pause_active or not was_paused
	wake_count += 1
	reanchor_focus()
	woke_from_sleep.emit(source)


## Points controller input at the active modal (overlay) or the pause state, and
## releases any m0_* action that was held when the device slept.
func reanchor_focus() -> void:
	_held.clear()
	if hud != null and hud.gamepad_focus != null:
		hud.gamepad_focus.end_qty_hold()
	for a in ALL_ACTIONS:
		if InputMap.has_action(a) and Input.is_action_pressed(a):
			Input.action_release(a)
	if overlay_state != OVERLAY_NONE:
		focus_anchor = overlay_state
		return
	focus_anchor = FOCUS_ANCHOR_PAUSE
	if hud != null and hud.gamepad_focus != null:
		var zone: GamepadFocus.Zone = GamepadFocus.Zone.ORDER_BOOK if tab == Tab.MARKET else GamepadFocus.Zone.TACTICAL_MAP
		hud.gamepad_focus.current_zone = zone
		hud.gamepad_focus.zone_changed.emit(int(zone))


func speed_label() -> String:
	if controller == null:
		return OrbitalHUD.speed_label(false, 1)
	return OrbitalHUD.speed_label(controller.sim_clock.paused, controller.sim_clock.speed)


## Y: 1x -> 2x -> 5x -> 1x (if paused, resumes at 1x). Start / Space owns Pause.
func cycle_speed() -> String:
	if controller == null or overlay_state != OVERLAY_NONE:
		return speed_label()
	var clock: SimClock = controller.sim_clock
	if clock.paused:
		clock.set_speed(1)
		clock.resume()
	elif clock.speed == 1:
		clock.set_speed(2)
	elif clock.speed == 2:
		clock.set_speed(5)
	else:
		clock.set_speed(1)
	return speed_label()


## Start: pause / resume at the current speed.
func toggle_pause() -> String:
	if controller == null or overlay_state != OVERLAY_NONE:
		return speed_label()
	controller.sim_clock.set_paused(not controller.sim_clock.paused)
	return speed_label()


# --- Tabs ---

func tab_name() -> String:
	return TAB_NAMES[int(tab)]


func set_tab(p_tab: Tab) -> void:
	if tab == p_tab:
		return
	tab = p_tab
	map_action_cursor = 0
	if hud != null:
		if hud.gamepad_focus != null:
			hud.gamepad_focus.end_qty_hold()
		if tab == Tab.MARKET:
			hud.open_trading_overlay()
			hud.gamepad_focus.set_zone(GamepadFocus.Zone.ORDER_BOOK)
		else:
			hud.close_trading_overlay()
			hud.gamepad_focus.set_zone(GamepadFocus.Zone.TACTICAL_MAP)
	tab_changed.emit(tab_name())


func cycle_tab(direction: int) -> String:
	var count: int = TAB_NAMES.size()
	var idx: int = ((int(tab) + direction) % count + count) % count
	set_tab(idx as Tab)
	return tab_name()


## The hull the Fleet tab has selected, clamped into the current fleet.
func selected_hull() -> int:
	if controller == null:
		return 0
	fleet_cursor = FleetView.step_cursor(fleet_cursor, 0, controller.ships.size())
	return fleet_cursor


## Moves the Fleet tab's selection one hull (no wrap). False at either end of the list.
func move_fleet_cursor(delta: int) -> bool:
	if controller == null:
		return false
	var before: int = selected_hull()
	fleet_cursor = FleetView.step_cursor(before, delta, controller.ships.size())
	return fleet_cursor != before


## Steps between the 4 sections on Tab.FLEET (HULLS <-> DRYDOCK <-> CONTRACTS <-> CREDIT_DESK).
func move_fleet_section(delta: int) -> bool:
	var next: int = clampi(fleet_section + delta, int(FleetSection.HULLS), int(FleetSection.CREDIT_DESK))
	var moved: bool = next != fleet_section
	fleet_section = next
	return moved


## Station delivery contract offers visible on Tab.FLEET while docked.
func fleet_station_offers() -> Array[Dictionary]:
	if controller == null or controller.is_in_transit():
		var empty: Array[Dictionary] = []
		return empty
	return FleetView.station_offers_of(controller, controller.docked_at)


## Clamped contract offer under contract_cursor ({} when no offers).
func selected_contract_offer() -> Dictionary:
	var offers: Array[Dictionary] = fleet_station_offers()
	if offers.is_empty():
		contract_cursor = 0
		return {}
	contract_cursor = clampi(contract_cursor, 0, offers.size() - 1)
	return offers[contract_cursor]


## Moves the Fleet tab's contract offer cursor (no wrap).
func move_contract_cursor(delta: int) -> bool:
	var offers: Array[Dictionary] = fleet_station_offers()
	if offers.is_empty():
		contract_cursor = 0
		return false
	var before: int = clampi(contract_cursor, 0, offers.size() - 1)
	contract_cursor = clampi(before + delta, 0, offers.size() - 1)
	return contract_cursor != before


## Moves the Fleet tab's Credit Desk cursor (0 = Borrow, 1 = Pay Debt).
func move_credit_cursor(delta: int) -> bool:
	var before: int = clampi(credit_cursor, 0, 1)
	credit_cursor = clampi(before + delta, 0, 1)
	return credit_cursor != before


## Activates the focused item inside the active FleetSection on Tab.FLEET.
func fleet_submit() -> bool:
	if controller == null or tab != Tab.FLEET:
		return false
	match fleet_section:
		FleetSection.HULLS:
			return false
		FleetSection.DRYDOCK:
			return buy_selected_upgrade()
		FleetSection.CONTRACTS:
			var offer: Dictionary = selected_contract_offer()
			if offer.is_empty():
				return accept_station_contract()
			return accept_station_contract(str(offer.get("id", "")))
		FleetSection.CREDIT_DESK:
			return borrow_credit() if clampi(credit_cursor, 0, 1) == 0 else service_debt()
	return false


## Cursor over Upgrades.ids() on the Fleet tab's station drydock (#215). UI only: never saved.
var upgrade_cursor: int = 0
var last_upgrade_reason: String = ""
## Why the last Credit Desk borrow/service action was refused ("" when it worked).
var last_debt_reason: String = ""


static func debt_reason_key(reason: String) -> String:
	return CreditDeskController.debt_reason_key(reason)


## Read-only Credit Desk state for the Fleet tab UI (delegated to CreditDeskController).
func credit_desk_state() -> Dictionary:
	return CreditDeskController.credit_desk_state(controller, DEBT_STEP_CR)


## Draws liquid CR against the corporation's doomsday debt credit line while docked (#252).
func borrow_credit(amount: int = DEBT_STEP_CR) -> bool:
	var res: Dictionary = CreditDeskController.borrow_credit(controller, hud, amount)
	last_debt_reason = str(res["reason"])
	return bool(res["ok"])


## Pays down corporate doomsday debt from liquid CR while docked (#252).
func service_debt(amount: int = DEBT_STEP_CR) -> bool:
	var res: Dictionary = CreditDeskController.service_debt(controller, hud, amount)
	last_debt_reason = str(res["reason"])
	return bool(res["ok"])


# --- Short-Selling Desk ("Short the Sun", #235) ---

## Live mark-to-market price map for open short positions at the docked station.
func _short_mark_prices() -> Dictionary:
	var marks: Dictionary = {}
	if controller == null:
		return marks
	var st: String = controller.docked_at if (not controller.is_in_transit() and controller.docked_at != "") else "earth"
	var base_map: Dictionary = Transit.BASE_PRICES.get(st, {})
	for comm in Transit.COMMODITIES:
		var c_str: String = str(comm)
		var px: int = 0
		if market != null and st != "" and market.has_book(st, c_str):
			var lad: Dictionary = market.ladder(st, c_str, 1)
			if not lad.is_empty():
				var ask_px: float = float(lad.get("best_ask", 0.0))
				var mid_px: float = float(lad.get("mid_price", 0.0))
				var bid_px: float = float(lad.get("best_bid", 0.0))
				var pick: float = ask_px if ask_px > 0.0 else (mid_px if mid_px > 0.0 else bid_px)
				if pick > 0.0:
					px = maxi(1, Transit.py_round(pick))
		if px <= 0 and base_map.has(c_str):
			px = maxi(1, Transit.py_round(float(base_map[c_str])))
		if px > 0:
			marks[c_str] = px
	return marks


## Read-only ShortDesk snapshot for UI layers (#235).
## Uses an untyped Array for `positions` (constructed via append loop) to avoid GDScript 4
## runtime SCRIPT ERRORs from assigning untyped Arrays into Array[Dictionary].
func short_desk_state(commodity: String = "", qty: int = 0) -> Dictionary:
	var positions: Array = []
	var open_count: int = 0
	var shorted_qty: int = 0
	var collateral_cr: int = 0
	var realized_pnl_cr: int = 0
	var unrealized_pnl_cr: int = 0
	var total_borrow_fees_cr: int = 0
	var total_margin_calls_cr: int = 0
	var covered_count: int = 0
	var liquidated_count: int = 0
	var max_units: int = 0
	var remaining_units: int = 0
	var docked: bool = false
	var active_run: bool = false
	var comm: String = Transit.normalize_commodity(commodity if commodity != "" else (hud.active_commodity if hud != null else "ORE"))
	var want_qty: int = qty if qty > 0 else (hud.gamepad_focus.order_qty if (hud != null and hud.gamepad_focus != null) else 1)
	var entry_price: int = 0
	var margin_required_cr: int = 0
	var borrow_fee_est_cr: int = 0
	var maint_margin_est_cr: int = 0
	var can_open_now: bool = false
	var open_reason: String = "NO_CONTROLLER"
	var selected_pos_id: String = ""
	var can_cover_now: bool = false
	var cover_price_est: int = 0
	if controller != null:
		docked = not controller.is_in_transit() and controller.docked_at != ""
		active_run = not controller.is_run_over() and not controller.pending_bankruptcy
		max_units = ShortDesk.max_short_units(controller.cargo_capacity)
		var marks: Dictionary = _short_mark_prices()
		var desk: ShortDesk = controller.short_desk
		if desk != null:
			var raw_positions: Array = desk.open_positions()
			for item in raw_positions:
				if not (item is Dictionary):
					continue
				var pos: Dictionary = (item as Dictionary).duplicate(true)
				var p_comm: String = str(pos.get("commodity", ""))
				var p_qty: int = int(pos.get("qty", 0))
				var p_entry: int = int(pos.get("entry_price", 1))
				var p_mark: int = int(marks.get(p_comm, pos.get("last_mark_price", p_entry)))
				var p_pnl: int = ShortDesk.unrealized_pnl(p_qty, p_entry, p_mark)
				var p_fee: int = ShortDesk.borrow_fee_for(p_qty, p_mark)
				var p_maint: int = ShortDesk.maintenance_margin_for(p_qty, p_mark)
				var p_equity: int = int(pos.get("collateral_cr", 0)) + p_pnl
				pos["mark_price"] = p_mark
				pos["unrealized_pnl_cr"] = p_pnl
				pos["next_borrow_fee_cr"] = p_fee
				pos["maintenance_margin_cr"] = p_maint
				pos["equity_cr"] = p_equity
				pos["margin_call_risk"] = p_equity < p_maint
				positions.append(pos)
			open_count = positions.size()
			shorted_qty = desk.total_shorted_qty()
			collateral_cr = desk.total_collateral_cr()
			realized_pnl_cr = desk.realized_pnl_cr
			unrealized_pnl_cr = desk.total_unrealized_pnl(marks)
			total_borrow_fees_cr = desk.total_borrow_fees_cr
			total_margin_calls_cr = desk.total_margin_calls_cr
			covered_count = desk.covered_count
			liquidated_count = desk.liquidated_count
			remaining_units = desk.remaining_short_capacity(controller.cargo_capacity)
		else:
			remaining_units = max_units
		var station: String = controller.docked_at if docked else ""
		entry_price = controller._short_price_for(comm, "OPEN", -1, market) if docked else 0
		var probe: ShortDesk = desk if desk != null else ShortDesk.new()
		var check: Dictionary = probe.can_open(comm, want_qty, entry_price, station, controller.cr, controller.cargo_capacity, docked, not active_run)
		can_open_now = bool(check.get("ok", false))
		open_reason = str(check.get("reason", ""))
		margin_required_cr = int(check.get("margin_cr", ShortDesk.initial_margin_for(want_qty, entry_price)))
		if can_open_now:
			var snap: Dictionary = controller.snapshot()
			snap["cr"] = controller.cr - margin_required_cr
			if bool(Chapter11.assess(snap, controller.haircut_bps())["insolvent"]):
				can_open_now = false
				open_reason = "WOULD_BANKRUPT"
		borrow_fee_est_cr = ShortDesk.borrow_fee_for(want_qty, entry_price)
		maint_margin_est_cr = ShortDesk.maintenance_margin_for(want_qty, entry_price)
		if open_count > 0:
			var cur_idx: int = clampi(short_cursor, 0, open_count - 1)
			var sel_pos: Dictionary = positions[cur_idx]
			selected_pos_id = str(sel_pos.get("id", ""))
			cover_price_est = controller._short_price_for(str(sel_pos.get("commodity", comm)), "COVER", -1, market) if docked else 0
			can_cover_now = docked and active_run and cover_price_est > 0
	return {
		"docked": docked,
		"active_run": active_run,
		"commodity": comm,
		"qty": want_qty,
		"entry_price": entry_price,
		"margin_required_cr": margin_required_cr,
		"borrow_fee_est_cr": borrow_fee_est_cr,
		"maint_margin_est_cr": maint_margin_est_cr,
		"borrow_fee_bps": ShortDesk.BORROW_FEE_BPS,
		"initial_margin_bps": ShortDesk.INITIAL_MARGIN_BPS,
		"maintenance_margin_bps": ShortDesk.MAINTENANCE_MARGIN_BPS,
		"hold_cap_bps": ShortDesk.HOLD_CAP_BPS,
		"max_units": max_units,
		"shorted_qty": shorted_qty,
		"remaining_units": remaining_units,
		"open_count": open_count,
		"selected_index": clampi(short_cursor, 0, maxi(0, open_count - 1)),
		"selected_position_id": selected_pos_id,
		"positions": positions,
		"total_collateral_cr": collateral_cr,
		"unrealized_pnl_cr": unrealized_pnl_cr,
		"realized_pnl_cr": realized_pnl_cr,
		"total_borrow_fees_cr": total_borrow_fees_cr,
		"total_margin_calls_cr": total_margin_calls_cr,
		"covered_count": covered_count,
		"liquidated_count": liquidated_count,
		"can_open": can_open_now,
		"open_reason": open_reason,
		"can_cover": can_cover_now,
		"cover_price_est": cover_price_est,
	}


## Moves the ShortDesk open-position cursor (no wrap). False at either end.
func move_short_cursor(delta: int) -> bool:
	if controller == null or controller.short_desk == null:
		short_cursor = 0
		return false
	var count: int = controller.short_desk.positions.size()
	if count <= 0:
		short_cursor = 0
		return false
	var before: int = clampi(short_cursor, 0, count - 1)
	short_cursor = clampi(before + delta, 0, count - 1)
	return short_cursor != before


## Opens a collateralized short position through RunController.open_short().
func open_short(commodity: String = "", qty: int = 0, price: int = -1) -> Dictionary:
	if controller == null:
		last_short_reason = "NO_CONTROLLER"
		last_short_result = {"ok": false, "reason": last_short_reason}
		_bump()
		return last_short_result
	if overlay_state != OVERLAY_NONE or sleep_trap_active():
		last_short_reason = "OVERLAY_ACTIVE"
		last_short_result = {"ok": false, "reason": last_short_reason}
		return last_short_result
	var comm: String = commodity if commodity != "" else (hud.active_commodity if hud != null else "ORE")
	var want_qty: int = qty if qty > 0 else (hud.gamepad_focus.order_qty if (hud != null and hud.gamepad_focus != null) else 1)
	var res: Dictionary = controller.open_short(comm, want_qty, price, market)
	last_short_result = res
	var ok: bool = bool(res.get("ok", false))
	last_short_reason = "" if ok else str(res.get("reason", ""))
	if ok:
		if controller.short_desk != null and not controller.short_desk.positions.is_empty():
			short_cursor = controller.short_desk.positions.size() - 1
		if hud != null and hud.tactile_audio != null:
			hud.tactile_audio.play_sfx(TactileAudio.ORDER_SELL)
			hud.tactile_audio.play_sfx(TactileAudio.ORDER_FILL)
		action_handled.emit(ACT_OPEN_SHORT)
	else:
		_bump()
	return res


## Covers an open short position (selected via short_cursor when position_id is empty).
func cover_short(position_id: String = "", price: int = -1) -> Dictionary:
	if controller == null:
		last_short_reason = "NO_CONTROLLER"
		last_short_result = {"ok": false, "reason": last_short_reason}
		_bump()
		return last_short_result
	if overlay_state != OVERLAY_NONE or sleep_trap_active():
		last_short_reason = "OVERLAY_ACTIVE"
		last_short_result = {"ok": false, "reason": last_short_reason}
		return last_short_result
	var target_id: String = position_id.strip_edges()
	if target_id == "":
		if controller.short_desk == null or controller.short_desk.positions.is_empty():
			last_short_reason = "NOT_FOUND"
			last_short_result = {"ok": false, "reason": last_short_reason}
			_bump()
			return last_short_result
		var idx: int = clampi(short_cursor, 0, controller.short_desk.positions.size() - 1)
		target_id = str(controller.short_desk.positions[idx].get("id", ""))
	var res: Dictionary = controller.cover_short(target_id, price, market)
	last_short_result = res
	var ok: bool = bool(res.get("ok", false))
	last_short_reason = "" if ok else str(res.get("reason", ""))
	if ok:
		var rem_count: int = controller.short_desk.positions.size() if controller.short_desk != null else 0
		short_cursor = clampi(short_cursor, 0, maxi(0, rem_count - 1))
		if hud != null and hud.tactile_audio != null:
			hud.tactile_audio.play_sfx(TactileAudio.ORDER_BUY)
			hud.tactile_audio.play_sfx(TactileAudio.MARKET_BELL if int(res.get("pnl_cr", 0)) > 0 else TactileAudio.ORDER_FILL)
		action_handled.emit(ACT_COVER_SHORT)
	else:
		_bump()
	return res


# --- Playable Starting Hull Selector & Severance Unlock (#235) ---

## Annotated starting Hull catalog from hulls.json and MetaProfile (untyped Array for GDScript 4 safety).
func hull_catalog() -> Array:
	var out: Array = []
	var ids: Array[String] = RunController.hull_ids()
	var profile: MetaProfile = controller.profile if controller != null else null
	var sel_id: String = profile.selected_hull if (profile != null and profile.selected_hull != "") else MetaProfile.DEFAULT_HULL
	var active_id: String = controller.hull_id if (controller != null and controller.hull_id != "") else RunController.DEFAULT_HULL_ID
	var sp: int = profile.severance_points if profile != null else 0
	var cur: int = clampi(hull_select_cursor, 0, maxi(0, ids.size() - 1))
	for i in ids.size():
		var hid: String = str(ids[i]).to_upper()
		var entry: Dictionary = RunController.hull_entry(hid)
		if entry.is_empty():
			continue
		var cost: int = maxi(0, int(entry.get("unlock_cost", 0)))
		var unlocked: bool = profile.has_hull(hid) if profile != null else (hid == MetaProfile.DEFAULT_HULL)
		entry["id"] = hid
		entry["unlocked"] = unlocked
		entry["selected"] = (hid == sel_id)
		entry["active"] = (hid == active_id)
		entry["is_default"] = (hid == MetaProfile.DEFAULT_HULL)
		entry["unlock_cost"] = cost
		entry["can_unlock"] = (not unlocked) and cost > 0 and sp >= cost
		entry["can_select"] = unlocked
		entry["cursor"] = (i == cur)
		out.append(entry)
	return out


## Read-only starting Hull selector state for UI layers (#235).
func hull_selector_state() -> Dictionary:
	var hulls: Array = hull_catalog()
	var cur: int = clampi(hull_select_cursor, 0, maxi(0, hulls.size() - 1))
	var profile: MetaProfile = controller.profile if controller != null else null
	var sel_id: String = profile.selected_hull if (profile != null and profile.selected_hull != "") else MetaProfile.DEFAULT_HULL
	var active_id: String = controller.hull_id if (controller != null and controller.hull_id != "") else RunController.DEFAULT_HULL_ID
	var focused: Dictionary = (hulls[cur] as Dictionary).duplicate(true) if not hulls.is_empty() else {}
	return {
		"default_hull": MetaProfile.DEFAULT_HULL,
		"selected_hull": sel_id,
		"active_hull": active_id,
		"cursor": cur,
		"severance_points": profile.severance_points if profile != null else 0,
		"hulls": hulls,
		"focused_hull": focused,
	}


## Moves the starting Hull selector cursor across RunController.hull_ids() (no wrap).
func move_hull_cursor(delta: int) -> bool:
	var ids: Array[String] = RunController.hull_ids()
	if ids.is_empty():
		hull_select_cursor = 0
		return false
	var before: int = clampi(hull_select_cursor, 0, ids.size() - 1)
	hull_select_cursor = clampi(before + delta, 0, ids.size() - 1)
	return hull_select_cursor != before


## Unlocks a starting Hull using MetaProfile.severance_points (#235).
func unlock_hull(hull_id: String = "") -> Dictionary:
	if controller == null or controller.profile == null:
		last_hull_reason = "NO_CONTROLLER"
		_bump()
		return {"ok": false, "reason": last_hull_reason, "hull_id": "", "cost": 0}
	var ids: Array[String] = RunController.hull_ids()
	var target: String = hull_id.strip_edges().to_upper().replace(" ", "_")
	if target == "" and not ids.is_empty():
		target = str(ids[clampi(hull_select_cursor, 0, ids.size() - 1)]).to_upper()
	var entry: Dictionary = RunController.hull_entry(target)
	if entry.is_empty():
		last_hull_reason = "UNKNOWN_HULL"
		_bump()
		return {"ok": false, "reason": last_hull_reason, "hull_id": target, "cost": 0}
	var profile: MetaProfile = controller.profile
	if profile.has_hull(target):
		last_hull_reason = "ALREADY_UNLOCKED"
		_bump()
		return {"ok": false, "reason": last_hull_reason, "hull_id": target, "cost": 0}
	var cost: int = maxi(0, int(entry.get("unlock_cost", 0)))
	if profile.severance_points < cost:
		last_hull_reason = "INSUFFICIENT_SEVERANCE"
		_bump()
		return {"ok": false, "reason": last_hull_reason, "hull_id": target, "cost": cost}
	profile.severance_points -= cost
	profile.unlock_hull(target)
	last_hull_reason = ""
	if hud != null and hud.tactile_audio != null:
		hud.tactile_audio.play_sfx(TactileAudio.MARKET_BELL)
	action_handled.emit(ACT_UNLOCK_HULL)
	return {"ok": true, "reason": "", "hull_id": target, "cost": cost, "severance_remaining": profile.severance_points}


## Selects an unlocked starting Hull in MetaProfile (persists across runs, applies on next run).
## Pass `apply_now = true` to also apply immediately when the current cargo fits the hull hold.
func select_starting_hull(hull_id: String = "", apply_now: bool = false) -> Dictionary:
	if controller == null or controller.profile == null:
		last_hull_reason = "NO_CONTROLLER"
		_bump()
		return {"ok": false, "reason": last_hull_reason, "hull_id": "", "applied_now": false, "applies_next_run": false}
	var ids: Array[String] = RunController.hull_ids()
	var target: String = hull_id.strip_edges().to_upper().replace(" ", "_")
	if target == "" and not ids.is_empty():
		target = str(ids[clampi(hull_select_cursor, 0, ids.size() - 1)]).to_upper()
	var entry: Dictionary = RunController.hull_entry(target)
	if entry.is_empty():
		last_hull_reason = "UNKNOWN_HULL"
		_bump()
		return {"ok": false, "reason": last_hull_reason, "hull_id": target, "applied_now": false, "applies_next_run": false}
	if not controller.profile.has_hull(target):
		last_hull_reason = "LOCKED"
		_bump()
		return {"ok": false, "reason": last_hull_reason, "hull_id": target, "applied_now": false, "applies_next_run": false}
	controller.profile.select_hull(target)
	var applied_now: bool = false
	if apply_now and controller.get_total_cargo() <= int(entry.get("hold", RunController.DEFAULT_CARGO_CAPACITY)):
		applied_now = controller.apply_hull(target)
	last_hull_reason = ""
	_click()
	action_handled.emit(ACT_SELECT_HULL)
	return {"ok": true, "reason": "", "hull_id": target, "applied_now": applied_now, "applies_next_run": true}


# --- Baron Counterplay Prompts (#235) ---

## Read-only Baron Counterplay prompt state derived directly from Barons, Levers, Takeover, and DeskNotesView.
func baron_counterplay_state(station: String = "") -> Dictionary:
	var st: String = station.strip_edges().to_lower()
	if st == "":
		if controller != null and not controller.is_in_transit() and controller.docked_at != "":
			st = controller.docked_at
		elif hud != null:
			st = hud.active_station.strip_edges().to_lower()
	var out: Dictionary = {
		"station": st,
		"baron_id": "",
		"has_baron": false,
		"docked": false,
		"holder": "",
		"distress": {},
		"can_bid_shares": false,
		"can_extend_credit": false,
		"credit_rate_bps": 0,
		"credit_line_cr": 0,
		"credit_term_rounds": 0,
		"credit_open": {},
		"corner_active": false,
		"corner_commodities": [],
		"corner_hold_qty": 0,
		"corner_have_qty": 0,
		"margin_pressure_active": false,
		"short_opportunity": false,
		"recommended_action": "",
		"has_prompt": false,
	}
	if controller == null or controller.world == null or st == "":
		return out
	var w: Barons = controller.world
	var bid: String = w.baron_at(st)
	var bs: BaronState = w.state(bid) if bid != "" else null
	if bs == null:
		return out
	var docked_here: bool = not controller.is_in_transit() and controller.docked_at == st
	out["baron_id"] = bid
	out["has_baron"] = true
	out["docked"] = docked_here
	out["holder"] = bs.holder
	out["distress"] = DeskNotesView.baron_distress_summary(controller, st)
	if bs.holder != "":
		var rival_held: bool = bs.holder != Takeover.PLAYER and w.rival(bs.holder) != null
		out["can_bid_shares"] = docked_here and rival_held
		if bool(out["can_bid_shares"]):
			out["recommended_action"] = "bid_shares"
			out["has_prompt"] = true
		return out
	var lcfg: Dictionary = Levers.settings(w)
	var c_cfg: Dictionary = lcfg["credit"]
	var co_cfg: Dictionary = lcfg["corner"]
	var has_lot: bool = not w.distress_at(st).is_empty()
	var has_tender: bool = not Takeover.tender_offer(w, bid, controller).is_empty()
	var can_bid: bool = docked_here and (has_lot or has_tender)
	var credit_open: Dictionary = Levers.credit(w, bid)
	var line_cr: int = int(c_cfg["line_cr"])
	var pressed: bool = Levers.is_pressed(w, bid)
	var can_credit: bool = false
	if docked_here and credit_open.is_empty() and pressed and line_cr > 0 and controller.cr >= line_cr:
		var snap: Dictionary = controller.snapshot()
		snap["cr"] = controller.cr - line_cr
		can_credit = not bool(Chapter11.assess(snap, controller.haircut_bps())["insolvent"])
	var float_comms: Array = Levers.float_commodities(w, bid)
	var max_held: int = 0
	for c in float_comms:
		max_held = maxi(max_held, int(controller.cargo.get(str(c), 0)))
	var corners_now: Dictionary = Levers.corners(w, bid)
	var press_now: Dictionary = Levers.pressure(w, bid)
	var crashes_now: Dictionary = Levers.crashes(w, bid)
	var corner_active: bool = not corners_now.is_empty()
	var margin_active: bool = bs.margin_debt_cr > 0 and (not press_now.is_empty() or not crashes_now.is_empty())
	var hold_qty: int = int(co_cfg["hold_qty"])
	var recommended: String = ""
	if can_bid:
		recommended = "bid_shares"
	elif can_credit:
		recommended = "extend_credit"
	elif docked_here and (corner_active or (not float_comms.is_empty() and max_held >= hold_qty)):
		recommended = "corner"
	elif docked_here and margin_active:
		recommended = "margin"
	out["can_bid_shares"] = can_bid
	out["can_extend_credit"] = can_credit
	out["credit_rate_bps"] = Levers.credit_rate_bps(w, controller)
	out["credit_line_cr"] = line_cr
	out["credit_term_rounds"] = int(c_cfg["term_rounds"])
	out["credit_open"] = credit_open
	out["corner_active"] = corner_active
	out["corner_commodities"] = float_comms
	out["corner_hold_qty"] = hold_qty
	out["corner_have_qty"] = max_held
	out["margin_pressure_active"] = margin_active
	out["short_opportunity"] = (bs.strain > 0 or margin_active or corner_active)
	out["recommended_action"] = recommended
	out["has_prompt"] = docked_here and recommended != ""
	return out


## Executes the primary actionable Baron Counterplay prompt via existing buy_shares()/extend_credit().
func execute_baron_counterplay(station: String = "") -> Dictionary:
	if controller == null or overlay_state != OVERLAY_NONE or sleep_trap_active():
		return {"ok": false, "action": "", "reason": "UNAVAILABLE"}
	var st: Dictionary = baron_counterplay_state(station)
	if not bool(st.get("docked", false)) or not bool(st.get("has_baron", false)):
		_bump()
		return {"ok": false, "action": "", "reason": "NOT_DOCKED_AT_BARON"}
	var act: String = str(st.get("recommended_action", ""))
	if act == "bid_shares":
		var ok_bid: bool = buy_shares()
		if ok_bid:
			action_handled.emit(ACT_BARON_COUNTER)
		return {"ok": ok_bid, "action": act, "reason": last_shares_reason}
	if act == "extend_credit":
		var ok_cr: bool = extend_credit()
		if ok_cr:
			action_handled.emit(ACT_BARON_COUNTER)
		return {"ok": ok_cr, "action": act, "reason": last_credit_reason}
	_bump()
	return {"ok": false, "action": act, "reason": "NO_ACTIVE_ACTION"}


## The drydock upgrade id selected on the Fleet tab, clamped into Upgrades.ids().
func selected_upgrade_id() -> String:
	var id_list: Array[String] = Upgrades.ids()
	if id_list.is_empty():
		upgrade_cursor = 0
		return ""
	upgrade_cursor = FleetView.step_upgrade_cursor(upgrade_cursor, 0)
	return id_list[upgrade_cursor]


## Moves the Fleet tab's drydock upgrade cursor one slot (no wrap). False at either end.
func move_upgrade_cursor(delta: int) -> bool:
	var id_list: Array[String] = Upgrades.ids()
	if id_list.is_empty():
		upgrade_cursor = 0
		return false
	var before: int = FleetView.step_upgrade_cursor(upgrade_cursor, 0)
	upgrade_cursor = FleetView.step_upgrade_cursor(before, delta)
	return upgrade_cursor != before


## Deterministic salvage beacon spawn roll: 25% on belt routes / Ceres, 10% inner.
static func should_spawn_salvage(run_seed: int, round_num: int, dest: String, origin: String = "") -> bool:
	var norm_dest: String = dest.strip_edges().to_lower()
	var norm_orig: String = origin.strip_edges().to_lower()
	var is_belt: bool = norm_dest == "ceres" or ("%s:%s" % [norm_orig, norm_dest]) in Transit.BELT_ROUTES
	var threshold: int = SALVAGE_CHANCE_BELT_PCT if is_belt else SALVAGE_CHANCE_INNER_PCT
	var roll: int = StableHash.hash32("salvage-spawn-%d-%s-%d" % [run_seed, norm_dest, round_num]) % 100
	return roll < threshold


## True when an unclaimed salvage beacon encounter is waiting at the current station.
func has_pending_salvage() -> bool:
	return not pending_salvage.is_empty()


## Opens the derelict salvage beacon modal for `station` (defaults to pending or docked station).
func open_salvage_encounter(station: String = "") -> bool:
	if controller == null or controller.is_run_over() or controller.pending_bankruptcy:
		return false
	if overlay_state != OVERLAY_NONE:
		return false
	var st: String = station.strip_edges().to_lower()
	if st == "":
		st = str(pending_salvage.get("station", controller.docked_at)).strip_edges().to_lower()
	if st == "":
		return false
	var rnd: int = controller.get_current_round()
	var s_key: String = "%d:%s" % [rnd, st]
	var claimed: Dictionary = crisis_deck.salvage_claimed if crisis_deck != null else controller._salvage_claimed_fallback
	if bool(claimed.get(s_key, false)):
		pending_salvage = {}
		return false
	pending_salvage = {"station": st, "round": rnd, "key": s_key}
	salvage_cursor = 0
	controller.sim_clock.pause()
	_set_overlay(OVERLAY_SALVAGE)
	return true


## D-pad: moves cursor between Salvage (0) and Ignore (1).
func move_salvage_cursor(delta: int) -> bool:
	if overlay_state != OVERLAY_SALVAGE:
		return false
	var next: int = clampi(salvage_cursor + delta, 0, 1)
	var moved: bool = next != salvage_cursor
	salvage_cursor = next
	return moved


## Resolves the pending salvage beacon encounter via RunController.resolve_salvage_encounter().
func resolve_salvage_choice(choice: String) -> Dictionary:
	if controller == null:
		return {"ok": false, "reason": "NO_CONTROLLER"}
	var st: String = str(pending_salvage.get("station", controller.docked_at)).strip_edges().to_lower()
	if st == "":
		return {"ok": false, "reason": "NO_STATION"}
	var res: Dictionary = controller.resolve_salvage_encounter(choice, st)
	last_salvage_result = res
	if bool(res.get("ok", false)):
		pending_salvage = {}
		if hud != null:
			var outcome: String = str(res.get("outcome", ""))
			if outcome == "recovered":
				hud.post_headline_tr("HL_SALVAGE_RECOVERED", [
					Loc.station_arg(st, false),
					Loc.group_digits(int(res.get("delta_cr", 0))),
					int(res.get("cargo_added", 0)),
					Loc.commodity_arg(str(res.get("cargo_commodity", "ORE")), false),
				], "TRANSIT", "INFO")
				if hud.tactile_audio != null:
					hud.tactile_audio.play_sfx(TactileAudio.MARKET_BELL)
			elif outcome == "hazard":
				hud.post_headline_tr("HL_SALVAGE_HAZARD", [
					Loc.station_arg(st, false),
					Loc.group_digits(int(res.get("delta_cr", 0))),
				], "HAZARD", "WARNING")
				if hud.tactile_audio != null:
					hud.tactile_audio.play_sfx(TactileAudio.NAV_BUMP)
		if overlay_state == OVERLAY_SALVAGE:
			_set_overlay(OVERLAY_NONE)
			_raise_next_pending_overlay()
	else:
		_bump()
	return res


## True when an interactive pirate raid demand awaits a player decision.
func has_pending_piracy() -> bool:
	return not pending_piracy.is_empty()


## Interactive resolution options (Pay / Surrender / Fight) for the pending raid.
func piracy_options() -> Dictionary:
	if controller == null or pending_piracy.is_empty():
		return {}
	var desk: Piracy = pending_piracy.get("desk") as Piracy
	var tid: String = str(pending_piracy.get("transit_id", ""))
	if desk == null or tid == "":
		return {}
	var opts: Dictionary = desk.resolution_options(tid, controller.cr)
	if opts.is_empty():
		return {}
	var choices: Dictionary = opts["choices"]
	var head: int = controller.world.lethal_headroom(controller) if controller.world != null else maxi(0, controller.cr)
	var ransom_only: bool = bool(pending_piracy.get("ransom_only", false))
	var ransom: int = int(opts.get("ransom", 0))
	var pay_ok: bool = controller.cr >= ransom and (ransom_only or ransom <= head)
	choices["pay"]["enabled"] = pay_ok
	if not pay_ok:
		choices["pay"]["reason"] = "insufficient_credits" if controller.cr < ransom else "would_bankrupt"
	if ransom_only:
		choices["surrender"]["enabled"] = false
		choices["surrender"]["reason"] = "ransom_only"
		choices["fight"]["enabled"] = false
		choices["fight"]["reason"] = "ransom_only"
	return opts


## Opens the interactive OVERLAY_PIRACY modal (or queues it behind a higher overlay).
func open_piracy_encounter(pending: Dictionary = {}) -> bool:
	if not pending.is_empty():
		pending_piracy = pending
	if controller == null or pending_piracy.is_empty() or controller.is_run_over() or controller.pending_bankruptcy:
		return false
	if overlay_state != OVERLAY_NONE:
		return false
	var opts: Dictionary = piracy_options()
	if opts.is_empty():
		pending_piracy = {}
		return false
	var pay_ok: bool = bool((opts["choices"]["pay"] as Dictionary).get("enabled", false))
	piracy_cursor = 0 if pay_ok else 1
	controller.sim_clock.pause()
	_set_overlay(OVERLAY_PIRACY)
	return true


## D-pad: moves cursor across Pay (0), Surrender (1), Fight (2).
func move_piracy_cursor(delta: int) -> bool:
	if overlay_state != OVERLAY_PIRACY:
		return false
	var next: int = clampi(piracy_cursor + delta, 0, 2)
	var moved: bool = next != piracy_cursor
	piracy_cursor = next
	return moved


## Resolves the pending interactive raid demand with "pay", "surrender", or "fight".
func resolve_piracy_choice(choice: String) -> Dictionary:
	if controller == null or pending_piracy.is_empty():
		return {"ok": false, "reason": "NO_PENDING_RAID"}
	var norm: String = choice.strip_edges().to_lower()
	if not (norm in Piracy.CHOICES):
		return {"ok": false, "reason": "INVALID_CHOICE"}
	var opts: Dictionary = piracy_options()
	if opts.is_empty():
		pending_piracy = {}
		return {"ok": false, "reason": "NO_PENDING_RAID"}
	var opt_cfg: Dictionary = (opts["choices"] as Dictionary).get(norm, {})
	if not bool(opt_cfg.get("enabled", false)):
		_bump()
		return {"ok": false, "reason": str(opt_cfg.get("reason", "DISABLED"))}
	var events: Array = []
	var res: Dictionary = Corridors.settle_pending_raid(controller.world, controller, pending_piracy, norm, events)
	last_piracy_result = res
	if not bool(res.get("ok", false)):
		_bump()
		return res
	pending_piracy = {}
	var status: String = str(res.get("status", ""))
	if status == "escaped":
		if hud != null:
			hud.post_headline_tr("HL_PIRACY_FIGHT_ESCAPED", [], "CRISIS", "INFO")
			for ev in events:
				if str(ev.get("kind", "")) == "rival_raid" and int(ev.get("traced", 0)) > 0 and int(ev.get("rounds", 0)) > 0:
					hud.post_headline_tr("HL_RIVAL_BOUNTY_TRACED", [Loc.maker_arg(str(ev["fleet"])), Loc.rounds_arg(int(ev["rounds"]))], "CRISIS", "WARNING")
			if hud.tactile_audio != null:
				hud.tactile_audio.play_sfx(TactileAudio.ORDER_BUY)
	elif status == "lost":
		if hud != null:
			var com_arg: Dictionary = Loc.commodity_arg(str((res.get("event", {}) as Dictionary).get("commodity", "")))
			hud.post_headline_tr("HL_PIRACY_FIGHT_LOST", [int(res.get("qty_taken", 0)), com_arg, int(res.get("delay", 0))], "CRISIS", "CRITICAL")
			for ev in events:
				if str(ev.get("kind", "")) == "rival_raid" and int(ev.get("traced", 0)) > 0 and int(ev.get("rounds", 0)) > 0:
					hud.post_headline_tr("HL_RIVAL_BOUNTY_TRACED", [Loc.maker_arg(str(ev["fleet"])), Loc.rounds_arg(int(ev["rounds"]))], "CRISIS", "WARNING")
			if hud.tactile_audio != null:
				hud.tactile_audio.play_sfx(TactileAudio.NAV_BUMP)
	else:
		for ev in events:
			_post_baron_event(ev)
		if hud != null and hud.tactile_audio != null:
			hud.tactile_audio.play_sfx(TactileAudio.ORDER_BUY if status == "paid" else TactileAudio.NAV_BUMP)
	if overlay_state == OVERLAY_PIRACY:
		_set_overlay(OVERLAY_NONE)
		_raise_next_pending_overlay()
	return res


## Read-only eligibility check for the Ceres low-CR Distress Tow safety net (50-499 CR, 0 debt).
func distress_tow_state() -> Dictionary:
	var out: Dictionary = {
		"eligible": false,
		"reason": "",
		"cr": controller.cr if controller != null else 0,
		"debt": controller.doomsday.get_total_debt() if (controller != null and controller.doomsday != null) else 0,
		"stranded": false,
		"docked_at": controller.docked_at if controller != null else "",
		"target": TOW_TARGET_STATION,
		"fee_cr": mini(TOW_MIN_CR, maxi(0, controller.cr - TOW_EXIT_RESERVE_CR)) if controller != null else TOW_MIN_CR,
		"fuel_units": 0,
		"cooldown_round": distress_tow_last_round + TOW_COOLDOWN_ROUNDS,
	}
	if controller == null or controller.doomsday == null or controller.is_run_over() or controller.pending_bankruptcy:
		out["reason"] = "RUN_OVER"
		return out
	if controller.is_in_transit() or controller.docked_at == "":
		out["reason"] = "IN_TRANSIT"
		return out
	if controller.cr < TOW_MIN_CR or controller.cr > TOW_MAX_CR:
		out["reason"] = "CR_OUT_OF_RANGE"
		return out
	if controller.doomsday.get_total_debt() != 0:
		out["reason"] = "HAS_DEBT"
		return out
	var rnd: int = controller.get_current_round()
	if rnd < distress_tow_last_round + TOW_COOLDOWN_ROUNDS:
		out["reason"] = "COOLDOWN"
		return out
	var can_leave_any: bool = false
	for st in Transit.STATIONS:
		if st == controller.docked_at:
			continue
		if bool(controller.can_depart(st, market).get("ok", false)):
			can_leave_any = true
			break
	out["stranded"] = not can_leave_any
	if can_leave_any:
		out["reason"] = "NOT_STRANDED"
		return out
	var free_cap: int = controller.get_remaining_cargo_capacity()
	out["fuel_units"] = mini(TOW_FUEL_UNITS, free_cap)
	if int(out["fuel_units"]) <= 0 and controller.docked_at == TOW_TARGET_STATION:
		out["reason"] = "NO_HOLD_SPACE"
		return out
	out["eligible"] = true
	return out


## Executes the Ceres low-CR Distress Tow / fuel rescue safety net when stranded.
func request_distress_tow() -> bool:
	var st: Dictionary = distress_tow_state()
	if not bool(st.get("eligible", false)):
		last_tow_reason = str(st.get("reason", "INVALID"))
		if hud != null:
			hud.post_headline_tr("HL_DISTRESS_TOW_REFUSED", [last_tow_reason.to_lower().replace("_", " ")], "TRANSIT", "WARNING")
		_bump()
		return false
	var fee: int = int(st.get("fee_cr", mini(TOW_MIN_CR, maxi(0, controller.cr - TOW_EXIT_RESERVE_CR))))
	var fuel_add: int = int(st.get("fuel_units", 0))
	controller.cr -= fee
	if fuel_add > 0:
		controller.cargo["FUEL"] = int(controller.cargo.get("FUEL", 0)) + fuel_add
	distress_tow_last_round = controller.get_current_round()
	last_tow_reason = ""
	if controller.docked_at != TOW_TARGET_STATION:
		dock_at(TOW_TARGET_STATION)
	if hud != null:
		hud.post_headline_tr("HL_DISTRESS_TOW", [Loc.station_arg(TOW_TARGET_STATION), fee, fuel_add], "TRANSIT", "INFO")
		if hud.tactile_audio != null:
			hud.tactile_audio.play_sfx(TactileAudio.TRANSIT_BURN)
	action_handled.emit(ACT_DISTRESS_TOW)
	return true


## Read-only quote for paying a Sol stabilization tribute via DoomsdayClock.apply_tribute().
func tribute_state(amount_cr: int = TRIBUTE_STEP_CR) -> Dictionary:
	if controller == null or controller.doomsday == null or controller.is_run_over() or controller.pending_bankruptcy:
		return {"ok": false, "reason": "RUN_OVER", "amount_cr": 0, "ticks_gain": 0, "headroom_ticks": 0, "step_cr": TRIBUTE_STEP_CR}
	if controller.is_in_transit() or controller.docked_at == "":
		return {"ok": false, "reason": "IN_TRANSIT", "amount_cr": 0, "ticks_gain": 0, "headroom_ticks": 0, "step_cr": TRIBUTE_STEP_CR}
	var want: int = mini(maxi(0, amount_cr), maxi(0, controller.cr))
	if want <= 0:
		return {"ok": false, "reason": "NO_CR", "amount_cr": 0, "ticks_gain": 0, "headroom_ticks": maxi(0, controller.doomsday.total_ticks - controller.doomsday.ticks_remaining), "step_cr": TRIBUTE_STEP_CR}
	var q: Dictionary = controller.doomsday.tribute_quote(want, TRIBUTE_TICKS_PER_CR)
	q["step_cr"] = TRIBUTE_STEP_CR
	if not bool(q.get("ok", false)):
		return q
	var spend: int = int(q["amount_cr"])
	var snap: Dictionary = controller.snapshot()
	snap["cr"] = controller.cr - spend
	if bool(Chapter11.assess(snap, controller.haircut_bps())["insolvent"]):
		q["ok"] = false
		q["reason"] = "WOULD_BANKRUPT"
		q["amount_cr"] = 0
		q["ticks_gain"] = 0
	return q


## Pays a stabilization tribute to extend the Doomsday countdown via DoomsdayClock.apply_tribute().
func pay_tribute(amount_cr: int = TRIBUTE_STEP_CR) -> Dictionary:
	var st: Dictionary = tribute_state(amount_cr)
	if not bool(st.get("ok", false)):
		last_tribute_reason = str(st.get("reason", "INVALID"))
		if hud != null:
			hud.post_headline_tr("HL_TRIBUTE_REFUSED", [last_tribute_reason.to_lower().replace("_", " ")], "CRISIS", "WARNING")
		_bump()
		return {"ok": false, "reason": last_tribute_reason}
	var spend: int = int(st["amount_cr"])
	var ticks_added: int = controller.doomsday.apply_tribute(spend, TRIBUTE_TICKS_PER_CR)
	if ticks_added <= 0:
		last_tribute_reason = "AT_FULL_CLOCK"
		_bump()
		return {"ok": false, "reason": last_tribute_reason}
	controller.cr -= spend
	last_tribute_reason = ""
	if hud != null:
		hud.post_headline_tr("HL_TRIBUTE_PAID", [Loc.group_digits(spend), Loc.group_digits(ticks_added)], "CRISIS", "INFO")
		if hud.tactile_audio != null:
			hud.tactile_audio.play_sfx(TactileAudio.MARKET_BELL)
	action_handled.emit(ACT_TRIBUTE)
	return {"ok": true, "cr_paid": spend, "ticks_added": ticks_added, "stage": int(controller.doomsday.stage)}


## Accepts a station-to-station delivery contract offer from the Fleet/Station board (#217, #259).
func accept_station_contract(contract_id: String = "") -> bool:
	if overlay_state != OVERLAY_NONE or sleep_trap_active():
		return false
	if controller == null or controller.contracts == null or controller.is_run_over() or controller.pending_bankruptcy:
		last_contract_reason = "RUN_OVER"
		if hud != null:
			hud.post_headline_tr("HL_CONTRACT_REFUSED", [last_contract_reason.to_lower().replace("_", " ")], "MARKET", "WARNING")
		_bump()
		return false
	var target_id: String = contract_id.strip_edges()
	if target_id == "":
		var st: String = "" if controller.is_in_transit() else controller.docked_at
		var offers: Array[Dictionary] = FleetView.station_offers_of(controller, st)
		if offers.is_empty():
			last_contract_reason = "NO_OFFER"
			if hud != null:
				hud.post_headline_tr("HL_CONTRACT_REFUSED", [last_contract_reason.to_lower().replace("_", " ")], "MARKET", "WARNING")
			_bump()
			return false
		target_id = str(offers[0].get("id", ""))
	var res: Dictionary = controller.accept_contract(target_id)
	var ok: bool = bool(res.get("ok", false))
	last_contract_reason = "" if ok else str(res.get("reason", ""))
	if not ok:
		if hud != null:
			hud.post_headline_tr("HL_CONTRACT_REFUSED", [last_contract_reason.to_lower().replace("_", " ")], "MARKET", "WARNING")
		_bump()
		return false
	if hud != null:
		var ctr: Dictionary = res.get("contract", {}) as Dictionary
		hud.post_headline_tr("HL_CONTRACT_ACCEPTED", [
			int(ctr.get("qty", 0)),
			Loc.commodity_arg(str(ctr.get("commodity", "")), false),
			Loc.station_arg(str(ctr.get("destination", "")), false),
		], "MARKET", "INFO")
		if hud.tactile_audio != null:
			hud.tactile_audio.play_sfx(TactileAudio.MARKET_BELL)
	action_handled.emit(ACT_ACCEPT_CONTRACT)
	return true


## Fits the selected drydock upgrade while docked on the Fleet tab (#215).
func buy_selected_upgrade() -> bool:
	if controller == null or tab != Tab.FLEET:
		return false
	if controller.is_in_transit() or controller.docked_at == "" or controller.is_run_over() or controller.pending_bankruptcy:
		last_upgrade_reason = "IN_TRANSIT" if controller.is_in_transit() else "RUN_OVER"
		_bump()
		return false
	var upg_id: String = selected_upgrade_id()
	if upg_id == "":
		last_upgrade_reason = "UNKNOWN_UPGRADE"
		_bump()
		return false
	var res: Dictionary = controller.buy_upgrade(upg_id)
	var ok: bool = bool(res.get("ok", false))
	last_upgrade_reason = "" if ok else str(res.get("reason", ""))
	if not ok:
		_bump()
	return ok


# --- Chapter 11 ---

## X: files Chapter 11 when insolvent or pending. Returns the filing report, or
## {} when there is nothing to file.
func file_chapter_11() -> Dictionary:
	if controller == null:
		return {}
	return controller.file_bankruptcy()


# --- Input ---

## Routes a Godot InputEvent through the m0_* actions. Sticks fire once per push.
func handle_input(event: InputEvent) -> bool:
	if event is InputEventKey and event.is_pressed() and not event.is_echo():
		var lk := event as InputEventKey
		var lcode: int = lk.physical_keycode if lk.physical_keycode != 0 else lk.keycode
		if lcode == KEY_L and lk.alt_pressed and not lk.ctrl_pressed and not lk.meta_pressed:
			return dispatch_action(ACT_LOCALE)
	if overlay_state == OVERLAY_NONE and not sleep_trap_active() and not event.is_echo():
		if event is InputEventAction and event.is_pressed():
			var act_name: String = str((event as InputEventAction).action)
			if SHORT_DESK_ACTIONS.has(act_name) or BARON_COUNTER_ACTIONS.has(act_name):
				return dispatch_action(act_name)
			if HULL_ACTIONS.has(act_name) and tab == Tab.FLEET:
				return dispatch_action(act_name)
		if event is InputEventKey and event.is_pressed():
			var ekey := event as InputEventKey
			var code: int = ekey.physical_keycode if ekey.physical_keycode != 0 else ekey.keycode
			if code == KEY_I and tab == Tab.MAP:
				return dispatch_action(ACT_TOGGLE_INSURANCE)
			if code == KEY_O and bool(storm_delay_info().get("active", false)):
				return dispatch_action(ACT_OVERBURN)
			if code == KEY_N and tab == Tab.FLEET:
				return dispatch_action(ACT_BUY_WINGMAN)
			if code == KEY_M and tab == Tab.FLEET:
				return dispatch_action(ACT_TOGGLE_WINGMAN_ROLE)
			if code == KEY_B and tab == Tab.FLEET:
				return dispatch_action(ACT_SELECT_HULL)
			if code == KEY_Y and tab == Tab.FLEET:
				return dispatch_action(ACT_UNLOCK_HULL)
			if code == KEY_J and (tab == Tab.MARKET or tab == Tab.FLEET):
				return dispatch_action(ACT_OPEN_SHORT)
			if code == KEY_Z and (tab == Tab.MARKET or tab == Tab.FLEET or (controller != null and controller.short_desk != null and controller.short_desk.has_open())):
				return dispatch_action(ACT_COVER_SHORT)
			if code == KEY_K and not fenced_lots_available().is_empty():
				return dispatch_action(ACT_CLAIM_FENCED_LOT)
	var handled: bool = false
	for action in ALL_ACTIONS:
		if not event.is_action(action):
			continue
		if action == ACT_TOGGLE_ESCORT and tab != Tab.MAP and overlay_state == OVERLAY_NONE:
			continue
		if event is InputEventJoypadMotion:
			var step: String = InputRemap.step_stick_action(event as InputEventJoypadMotion, action, _held)
			if step == "pressed":
				var ok_motion: bool = dispatch_action(action)
				if ok_motion and (action == ACT_LEFT or action == ACT_RIGHT) and tab == Tab.MARKET and overlay_state == OVERLAY_NONE and not sleep_trap_active() and hud != null and hud.gamepad_focus != null:
					hud.gamepad_focus.begin_qty_hold(-1 if action == ACT_LEFT else 1)
				handled = ok_motion or handled
			elif step == "released":
				if (action == ACT_LEFT or action == ACT_RIGHT) and hud != null and hud.gamepad_focus != null:
					hud.gamepad_focus.end_qty_hold(-1 if action == ACT_LEFT else 1)
		elif not event.is_echo() and event.is_action_pressed(action):
			var ok_btn: bool = dispatch_action(action)
			if ok_btn and (action == ACT_LEFT or action == ACT_RIGHT) and tab == Tab.MARKET and overlay_state == OVERLAY_NONE and not sleep_trap_active() and hud != null and hud.gamepad_focus != null:
				hud.gamepad_focus.begin_qty_hold(-1 if action == ACT_LEFT else 1)
			return ok_btn
		elif event.is_action_released(action):
			if (action == ACT_LEFT or action == ACT_RIGHT) and hud != null and hud.gamepad_focus != null:
				hud.gamepad_focus.end_qty_hold(-1 if action == ACT_LEFT else 1)
			if hud != null and hud.tactile_audio != null and not sleep_trap_active():
				hud.tactile_audio.play_sfx(TactileAudio.KEY_CLICK_UP)
	return handled


## Alias for dispatch_action() so callers and headless tests can route m0_* actions uniformly.
func handle_action(action: String) -> bool:
	return dispatch_action(action)


## Applies one m0_* action. Returns true when it did something.
func dispatch_action(action: String) -> bool:
	if hud == null or not (ALL_ACTIONS.has(action) or SOVEREIGN_ACTIONS.has(action) or CREDIT_DESK_ACTIONS.has(action) or ECONOMY_ACTIONS.has(action) or DEPTH_ACTIONS.has(action) or SHORT_DESK_ACTIONS.has(action) or HULL_ACTIONS.has(action) or BARON_COUNTER_ACTIONS.has(action)):
		return false
	if action == ACT_LOCALE:
		Loc.cycle_locale()
		_click()
		action_handled.emit(action)
		return true
	if overlay_state == OVERLAY_NONE and sleep_trap_active() and action != ACT_PAUSE:
		return false  # the sleep banner: Start resumes, nothing behind it is live
	if overlay_state == OVERLAY_COLLAPSED:
		var ok: bool = _collapsed_action(action)
		if ok:
			_click()
			action_handled.emit(action)
		return ok
	if overlay_state == OVERLAY_SOVEREIGN_DECREE:
		match action:
			ACT_UP:
				var moved: bool = move_sovereign_cursor(-1)
				if moved:
					_click()
					action_handled.emit(action)
				return moved
			ACT_DOWN:
				var moved: bool = move_sovereign_cursor(1)
				if moved:
					_click()
					action_handled.emit(action)
				return moved
			ACT_SUBMIT:
				var executed: bool = execute_sovereign_option()
				if executed:
					_click()
					action_handled.emit(action)
				return executed
			ACT_CANCEL, ACT_SOVEREIGN_DISMISS:
				execute_sovereign_option(3)
				_click()
				action_handled.emit(action)
				return true
			ACT_SOVEREIGN_BRIBE:
				var done: bool = controller.resolve_sovereign_bribe()
				if done:
					_click()
					action_handled.emit(action)
				else:
					_bump()
				return done
			ACT_SOVEREIGN_DEBT_CHOKE:
				var done: bool = controller.resolve_sovereign_debt_choke()
				if done:
					_click()
					action_handled.emit(action)
				else:
					_bump()
				return done
			ACT_SOVEREIGN_PRIVATIZE:
				if _privatize_would_bankrupt():
					_bump()
					return false
				var done: bool = controller.resolve_sovereign_privatize()
				if done:
					_click()
					action_handled.emit(action)
				else:
					_bump()
				return done
		return false
	if SOVEREIGN_ACTIONS.has(action):
		return false

	if overlay_state == OVERLAY_PIRACY and action != ACT_CHAPTER_11:
		var pir_handled: bool = false
		match action:
			ACT_UP:
				pir_handled = move_piracy_cursor(-1)
			ACT_DOWN:
				pir_handled = move_piracy_cursor(1)
			ACT_SUBMIT:
				pir_handled = bool(resolve_piracy_choice(Piracy.CHOICES[clampi(piracy_cursor, 0, Piracy.CHOICES.size() - 1)]).get("ok", false))
		if pir_handled:
			_click()
			action_handled.emit(action)
		return pir_handled

	if overlay_state == OVERLAY_SALVAGE and action != ACT_CHAPTER_11:
		var salv_handled: bool = false
		match action:
			ACT_UP:
				salv_handled = move_salvage_cursor(-1)
			ACT_DOWN:
				salv_handled = move_salvage_cursor(1)
			ACT_SUBMIT:
				salv_handled = bool(resolve_salvage_choice("salvage" if salvage_cursor == 0 else "ignore").get("ok", false))
			ACT_CANCEL:
				salv_handled = bool(resolve_salvage_choice("ignore").get("ok", false))
		if salv_handled:
			_click()
			action_handled.emit(action)
		return salv_handled

	if overlay_state == OVERLAY_DEMO_COMPLETE:
		var acked: bool = action == ACT_SUBMIT and acknowledge_demo_complete()
		if acked:
			_click()
			action_handled.emit(action)
		return acked
	if overlay_state == OVERLAY_RESCUED:
		# A continues to the run summary; the run is won, so nothing else is live behind it.
		var won: bool = action == ACT_SUBMIT and acknowledge_rescued()
		if won:
			_click()
			action_handled.emit(action)
		return won
	if overlay_state == OVERLAY_CRISIS and action != ACT_CHAPTER_11:
		# Shortage dilemmas allow D-pad selection (0 = Relieve, 1 = Profiteer).
		# Default cursor is 1 (Profiteer / acknowledge) so single-submit golden replays stay intact.
		var crisis_handled: bool = false
		if not current_crisis_dilemma().is_empty():
			match action:
				ACT_UP:
					crisis_handled = move_crisis_cursor(-1)
				ACT_DOWN:
					crisis_handled = move_crisis_cursor(1)
				ACT_SUBMIT:
					if crisis_cursor == 0:
						crisis_handled = bool(resolve_crisis_choice("relieve").get("ok", false))
					else:
						crisis_handled = bool(resolve_crisis_choice("profiteer").get("ok", false))
		else:
			crisis_handled = action == ACT_SUBMIT and acknowledge_crisis()
		if crisis_handled:
			_click()
			action_handled.emit(action)
		return crisis_handled
	if overlay_state == OVERLAY_MONOPOLY and action != ACT_CHAPTER_11:
		# A continues; nothing else is live behind the modal.
		var carried: bool = action == ACT_SUBMIT and acknowledge_monopoly()
		if carried:
			_click()
			action_handled.emit(action)
		return carried
	if overlay_state == OVERLAY_CONTRACT and action != ACT_CHAPTER_11:
		# A accepts, B declines; nothing else is live behind the modal.
		var answered: bool = (action == ACT_SUBMIT and accept_contract()) or (action == ACT_CANCEL and decline_contract())
		if answered:
			_click()
			action_handled.emit(action)
		return answered
	if overlay_state == OVERLAY_POLICY and action != ACT_CHAPTER_11:
		# D-pad moves the cursor, A adopts; no B and nothing else is live behind the modal.
		var picked: bool = false
		match action:
			ACT_UP:
				picked = move_policy_cursor(-1)
			ACT_DOWN:
				picked = move_policy_cursor(1)
			ACT_SUBMIT:
				picked = adopt_policy_under_cursor()
		if picked:
			_click()
			action_handled.emit(action)
		return picked
	if overlay_state != OVERLAY_NONE and not OVERLAY_ACTIONS.has(action):
		return false
	if tab == Tab.MAP and (action == ACT_UP or action == ACT_DOWN):
		var moved_map: bool = move_map_action_cursor(-1 if action == ACT_UP else 1)
		if moved_map:
			_click()
			action_handled.emit(action)
		return moved_map
	if action == ACT_SUBMIT and tab == Tab.MAP:
		var focused_map: Dictionary = focused_map_action()
		var map_id: String = str(focused_map.get("id", "depart"))
		var ok_map: bool = depart_to_selected() if (map_id == "" or map_id == "depart") else activate_map_context_action(map_id)
		if not ok_map:
			return false
		_click()
		action_handled.emit(action)
		return true
	if tab == Tab.FLEET and (action == ACT_LEFT or action == ACT_RIGHT):
		var moved_sec: bool = move_fleet_section(-1 if action == ACT_LEFT else 1)
		if moved_sec:
			_click()
			action_handled.emit(action)
		return moved_sec
	if tab == Tab.FLEET and (action == ACT_UP or action == ACT_DOWN):
		var fleet_dir: int = -1 if action == ACT_UP else 1
		var moved: bool = false
		match fleet_section:
			FleetSection.HULLS:
				moved = move_fleet_cursor(fleet_dir)
			FleetSection.DRYDOCK:
				moved = move_upgrade_cursor(fleet_dir)
			FleetSection.CONTRACTS:
				moved = move_contract_cursor(fleet_dir)
			FleetSection.CREDIT_DESK:
				moved = move_credit_cursor(fleet_dir)
		if moved:
			_click()
			action_handled.emit(action)
		return moved
	if CREDIT_DESK_ACTIONS.has(action):
		if tab != Tab.FLEET:
			return false
		if action == ACT_ACCEPT_CONTRACT:
			return accept_station_contract()
		var ok_cd: bool = borrow_credit() if action == ACT_BORROW_CR else service_debt()
		if ok_cd:
			action_handled.emit(action)
		return ok_cd
	if tab == Tab.FLEET and action == ACT_CREDIT:
		var ok_borrow: bool = borrow_credit()
		if ok_borrow:
			action_handled.emit(action)
		return ok_borrow
	if tab == Tab.FLEET and action == ACT_SHARES:
		var ok_pay: bool = service_debt()
		if ok_pay:
			action_handled.emit(action)
		return ok_pay
	if tab == Tab.FLEET and action == ACT_SUBMIT:
		var heard_f_before: int = hud.tactile_audio.sounds_played_count if hud.tactile_audio != null else 0
		var ok_fleet: bool = fleet_submit()
		if ok_fleet:
			var heard_f_now: int = hud.tactile_audio.sounds_played_count if hud.tactile_audio != null else 0
			if heard_f_now == heard_f_before:
				_click()
			action_handled.emit(action)
		return ok_fleet
	if ECONOMY_ACTIONS.has(action):
		match action:
			ACT_TOGGLE_ESCORT:
				return toggle_escort()
			ACT_TRIBUTE:
				return bool(pay_tribute().get("ok", false))
			ACT_DISTRESS_TOW:
				return request_distress_tow()
		return false
	if DEPTH_ACTIONS.has(action):
		match action:
			ACT_BUY_WINGMAN:
				return bool(buy_wingman().get("ok", false))
			ACT_TOGGLE_WINGMAN_ROLE:
				return bool(toggle_wingman_role().get("ok", false))
			ACT_TOGGLE_INSURANCE:
				return toggle_insurance()
			ACT_OVERBURN:
				return bool(overburn_storm_delay().get("ok", false))
			ACT_CLAIM_FENCED_LOT:
				return bool(claim_fenced_lot().get("ok", false))
		return false
	if SHORT_DESK_ACTIONS.has(action):
		match action:
			ACT_OPEN_SHORT:
				return bool(open_short().get("ok", false))
			ACT_COVER_SHORT:
				return bool(cover_short().get("ok", false))
		return false
	if HULL_ACTIONS.has(action):
		if tab != Tab.FLEET:
			return false
		match action:
			ACT_HULL_PREV:
				var moved_hp: bool = move_hull_cursor(-1)
				if moved_hp:
					_click()
					action_handled.emit(ACT_HULL_PREV)
				return moved_hp
			ACT_HULL_NEXT:
				var moved_hn: bool = move_hull_cursor(1)
				if moved_hn:
					_click()
					action_handled.emit(ACT_HULL_NEXT)
				return moved_hn
			ACT_SELECT_HULL:
				return bool(select_starting_hull().get("ok", false))
			ACT_UNLOCK_HULL:
				return bool(unlock_hull().get("ok", false))
		return false
	if BARON_COUNTER_ACTIONS.has(action):
		return bool(execute_baron_counterplay().get("ok", false))
	if MARKET_ONLY_ACTIONS.has(action) and tab != Tab.MARKET:
		return false
	var handled: bool = false
	var heard_before: int = hud.tactile_audio.sounds_played_count if hud.tactile_audio != null else 0
	match action:
		ACT_TAB_PREV:
			cycle_tab(-1)
			handled = true
		ACT_TAB_NEXT:
			cycle_tab(1)
			handled = true
		ACT_CANCEL:
			handled = _cancel()
		ACT_CHAPTER_11:
			handled = not file_chapter_11().is_empty()
		ACT_SHARES:
			handled = buy_shares()
		ACT_CREDIT:
			handled = extend_credit()
		ACT_PROJECT:
			if controller != null and controller.sovereign != null and controller.sovereign.is_active():
				var rp: RescueProject = controller.rescue
				var at_site: bool = rp != null and rp.is_open() and controller.docked_at == rp.current().get("site", "")
				if at_site and deliver_to_project():
					handled = true
				else:
					handled = show_sovereign_decree()
			else:
				handled = deliver_to_project()
		ACT_SPEED:
			cycle_speed()
			handled = controller != null
		ACT_PAUSE:
			toggle_pause()
			handled = controller != null
		_:
			handled = hud.gamepad_focus.handle_action(str(FOCUS_ACTIONS[action]))
	if handled:
		# One sound per press: the click is the fallback for actions whose own
		# feedback (tick, swoosh, modal, bell) did not already play.
		var heard_now: int = hud.tactile_audio.sounds_played_count if hud.tactile_audio != null else 0
		if heard_now == heard_before:
			_click()
		action_handled.emit(action)
	return handled


## B: leave the Market tab for the Map; on any other tab, return focus to the map.
func _cancel() -> bool:
	if tab == Tab.MARKET and withdraw_auction_orders() > 0:
		return true
	if tab != Tab.MAP:
		set_tab(Tab.MAP)
		return true
	hud.gamepad_focus.set_zone(GamepadFocus.Zone.TACTICAL_MAP)
	return true


func _click() -> void:
	if hud != null and hud.tactile_audio != null:
		hud.tactile_audio.play_sfx(TactileAudio.KEY_CLICK_DOWN)


func _bump() -> void:
	if hud != null and hud.tactile_audio != null:
		hud.tactile_audio.play_sfx(TactileAudio.NAV_BUMP)


# --- Collapse: run summary, Golden Parachutes, restart (delegated to CollapseFlow) ---

## Run-end numbers for the summary screen, from what RunController already tracks.
func run_summary() -> Dictionary:
	return CollapseFlow.run_summary(controller, _broken_ids)


## The barons held when the corp ended (captured by _on_collapsed), else those held now
## when that count matches the award; [] when the names are unknown (the summary then
## shows one aggregate row).
func _broken_baron_ids(count: int) -> Array:
	return CollapseFlow.broken_baron_ids(controller, _broken_ids, count)


## Golden Parachutes rows (enabled perks by tier then id) with live buy state
## from Parachutes.can_buy (requires, requires_any, cost).
func perk_rows() -> Array:
	if controller == null:
		return []
	parachutes = CollapseFlow.ensure_parachutes(parachutes)
	return CollapseFlow.perk_rows(controller, parachutes)


## Commission hearing rows (#149): the 5 commissioners in file order with live retain eligibility.
func commission_rows() -> Array:
	return CollapseFlow.commission_rows(controller)


## Opens the Ministry of Commerce hearing phase inside OVERLAY_COLLAPSED (#149).
func open_hearing() -> void:
	var h_open: Dictionary = CollapseFlow.open_hearing(controller)
	hearing_cursor = int(h_open["hearing_cursor"])
	if overlay_state != OVERLAY_COLLAPSED:
		_set_overlay(OVERLAY_COLLAPSED)
	_set_phase(str(h_open["phase"]))


func _set_phase(phase: String) -> void:
	if collapse_phase != phase:
		collapse_phase = phase
		collapse_phase_changed.emit(phase)


## Collapse overlay input. A advances summary -> perk select -> new run; in perk
## select up/down move the cursor and A on a perk buys it. Something is always
## accepted (A), so the screen can never soft-lock.
func _collapsed_action(action: String) -> bool:
	var res: Dictionary = CollapseFlow.handle_collapsed_action(controller, parachutes, {
		"phase": collapse_phase,
		"perk_cursor": perk_cursor,
		"hearing_cursor": hearing_cursor,
		"hearing_done": _hearing_done,
	}, action)
	parachutes = res["parachutes"] as Parachutes
	perk_cursor = int(res["perk_cursor"])
	hearing_cursor = int(res["hearing_cursor"])
	_hearing_done = bool(res["hearing_done"])
	if bool(res["open_overlay_collapsed"]) and overlay_state != OVERLAY_COLLAPSED:
		_set_overlay(OVERLAY_COLLAPSED)
	if not bool(res["start_next_run"]):
		_set_phase(str(res["phase"]))
	if bool(res["bump"]):
		_bump()
	if bool(res["start_next_run"]):
		start_next_run()
	return bool(res["handled"])


func _open_perk_select() -> void:
	parachutes = CollapseFlow.ensure_parachutes(parachutes)
	var p_open: Dictionary = CollapseFlow.open_perk_select(controller, parachutes)
	perk_cursor = int(p_open["perk_cursor"])
	_set_phase(str(p_open["phase"]))


## Starts a fresh run from the collapsed one: same profile (so the perks bought
## above become RunController modifiers), new seed, fresh books, docked at the
## M0 station. Returns the new controller.
func start_next_run() -> RunController:
	var rc: RunController = CollapseFlow.prepare_next_run(controller, hud)
	if rc == null:
		return null
	focus_trap = {}  # a new run starts on its own defaults, not the old corp's focus
	_broken_ids = []
	market = StationMarket.new()
	tab = Tab.MAP
	last_depart_reason = ""
	last_depart_check = {}
	last_debt_reason = ""
	last_contract_reason = ""
	last_shares_reason = ""
	last_project_reason = ""
	last_credit_reason = ""
	pending_salvage = {}
	salvage_cursor = 0
	last_salvage_result = {}
	escort_enabled = false
	insurance_enabled = false
	pending_piracy = {}
	piracy_cursor = 0
	last_piracy_result = {}
	last_escort_fee = 0
	_pending_depart_escort = false
	_pending_depart_escort_fee = 0
	last_tribute_reason = ""
	last_tow_reason = ""
	distress_tow_last_round = -100
	crisis_cursor = 1
	policy_cursor = 0
	sovereign_cursor = 0
	_sovereign_decree_pending = false
	fleet_cursor = 0
	fleet_section = FleetSection.DRYDOCK
	contract_cursor = 0
	credit_cursor = 0
	map_action_cursor = 0
	upgrade_cursor = 0
	last_upgrade_reason = ""
	short_cursor = 0
	last_short_reason = ""
	last_short_result = {}
	hull_select_cursor = 0
	last_hull_reason = ""
	sleep_pause_active = false
	focus_anchor = ""
	_held.clear()
	_first_site = ""
	total_fills = 0
	bind_hud(hud)
	dock_at(M0_STATION)
	collapse_phase = PHASE_NONE
	perk_cursor = 0
	hearing_cursor = 0
	_hearing_done = false
	collapse_phase_changed.emit(PHASE_NONE)
	run_restarted.emit(rc)
	tab_changed.emit(tab_name())
	return rc


# --- Signal handlers ---

func _on_order_executed(payload: Dictionary) -> void:
	total_fills += 1
	# Lever b: a sale at a baron's anchor leans on its collateral (Levers.record_trade).
	if controller != null and controller.world != null:
		controller.world.record_trade(str(payload.get("station", "")).to_lower(), str(payload.get("commodity", "")), str(payload.get("side", "")), int(payload.get("qty", 0)))
	if hud != null and hud.tactile_audio != null:
		var side: String = str(payload.get("side", "")).to_upper()
		hud.tactile_audio.play_sfx(TactileAudio.ORDER_BUY if side == "BUY" else TactileAudio.ORDER_SELL)
		hud.tactile_audio.play_sfx(TactileAudio.ORDER_FILL)


func _on_order_rejected(_reason: String, _payload: Dictionary) -> void:
	if hud != null and hud.tactile_audio != null:
		hud.tactile_audio.play_sfx(TactileAudio.NAV_BUMP)


func _on_bankruptcy_pending(_assessment: Dictionary) -> void:
	# SimClock has already auto-paused via the interrupt hook; make it explicit.
	controller.sim_clock.pause()
	_set_overlay(OVERLAY_CHAPTER_11)


func _on_bankruptcy_filed(report: Dictionary) -> void:
	_sovereign_decree_pending = false
	pending_salvage = {}
	salvage_cursor = 0
	last_salvage_result = {}
	last_depart_reason = ""
	last_depart_check = {}
	last_debt_reason = ""
	last_contract_reason = ""
	last_shares_reason = ""
	last_project_reason = ""
	last_credit_reason = ""
	last_upgrade_reason = ""
	last_tribute_reason = ""
	last_tow_reason = ""
	short_cursor = 0
	last_short_reason = ""
	last_short_result = {}
	last_hull_reason = ""
	map_action_cursor = 0
	fleet_section = FleetSection.DRYDOCK
	contract_cursor = 0
	credit_cursor = 0
	_set_overlay(OVERLAY_NONE)
	if hud != null and controller != null and controller.docked_at != "":
		hud.set_station(controller.docked_at)
	for e in report.get("forfeited_barons", []):
		_post_baron_event(e)  # held barons revert to their own management
	# The controller leaves the clock paused for the caller; the new corp starts at 1x.
	controller.sim_clock.set_speed(1)
	controller.sim_clock.resume()
	_refresh_world_mods()  # the failed corp's contract and squeeze ended with it
	_raise_crisis_if_pending()


func _on_collapsed() -> void:
	_broken_ids = controller.world.held_by(Takeover.PLAYER) if controller.world != null else []
	controller.sim_clock.pause()
	_set_phase(PHASE_SUMMARY)
	_set_overlay(OVERLAY_COLLAPSED)


## The last phase was delivered (RunController.finish_rescue banked the corp): raise the win modal.

func _on_sovereign_decree_issued(_decree: Dictionary) -> void:
	_sovereign_decree_pending = true
	if hud != null:
		hud.post_headline_tr("HL_SOVEREIGN_DECREE", [], "CRISIS", "INFO")

func _on_sovereign_resolved(method: String, _award: int) -> void:
	_sovereign_decree_pending = false
	if hud != null:
		match method:
			SovereignTakeover.STATUS_BRIBED:
				hud.post_headline_tr("HL_SOVEREIGN_BRIBED", [], "CRISIS", "INFO")
			SovereignTakeover.STATUS_DEBT_CHOKED:
				hud.post_headline_tr("HL_SOVEREIGN_DEBT_CHOKED", [], "CRISIS", "INFO")
			SovereignTakeover.STATUS_PRIVATIZED:
				hud.post_headline_tr("HL_SOVEREIGN_PRIVATIZED", [], "CRISIS", "INFO")
	if method == SovereignTakeover.STATUS_PRIVATIZED:
		controller.finish_sovereign_buyout()
		_sync_overlay_from_controller()
		return
	if overlay_state == OVERLAY_SOVEREIGN_DECREE:
		_set_overlay(OVERLAY_NONE)
		_raise_next_pending_overlay()

func _on_sovereign_nationalized() -> void:
	_broken_ids = controller.world.held_by(Takeover.PLAYER) if controller.world != null else []
	controller.sim_clock.pause()
	_set_phase(PHASE_SUMMARY)
	_set_overlay(OVERLAY_COLLAPSED)

func _on_demo_completed() -> void:
	controller.sim_clock.pause()
	_set_phase(PHASE_NONE)
	_set_overlay(OVERLAY_DEMO_COMPLETE)


func acknowledge_demo_complete() -> bool:
	if overlay_state != OVERLAY_DEMO_COMPLETE or controller == null:
		return false
	_set_phase(PHASE_SUMMARY)
	_set_overlay(OVERLAY_COLLAPSED)
	return true


func _on_rescued() -> void:
	_broken_ids = controller.world.held_by(Takeover.PLAYER) if controller.world != null else []
	controller.sim_clock.pause()
	_set_phase(PHASE_NONE)
	_set_overlay(OVERLAY_RESCUED)


## A on the rescued modal: on to the run summary, the same flow a collapse follows.
func acknowledge_rescued() -> bool:
	if overlay_state != OVERLAY_RESCUED or controller == null:
		return false
	_set_phase(PHASE_SUMMARY)
	_set_overlay(OVERLAY_COLLAPSED)
	return true


func _on_round_advanced(round_num: int) -> void:
	# World first, then replenish (design doc 2.2); the crisis deck already ran.
	# advance_round decides the baron behaviours and writes them into world state;
	# the mods are then re-emitted from that state, since replenish() reseeds every book.
	if controller != null and controller.world != null:
		for e in controller.world.advance_round(round_num, controller, market):
			_post_baron_event(e)
		market.set_world_mods(controller.world_mods())
	market.replenish()
	# Rival fleets trade the fresh books (Epic 3 task 10), so their dent stays on the
	# ladder for the round.
	if controller != null and controller.world != null:
		for e in controller.world.advance_rivals(round_num, controller, market):
			_post_baron_event(e)
	_raise_contract_if_pending()
	_raise_policy_if_pending()
	if controller != null and controller.sovereign != null and controller.sovereign.is_active():
		var left: int = controller.sovereign.rounds_remaining(controller.ticks_per_round)
		if left in [10, 5, 3, 2, 1]:
			show_sovereign_decree()
	round_completed.emit(round_num)


func _on_clock_changed(_value: Variant) -> void:
	if controller != null and controller.sim_clock.paused:
		_raise_policy_if_pending()
	if controller != null and not controller.sim_clock.paused:
		sleep_pause_active = false
	speed_changed.emit(speed_label())


func _sync_overlay_from_controller() -> void:
	if controller == null:
		_set_overlay(OVERLAY_NONE)
	elif controller.is_collapsed():
		_set_phase(PHASE_SUMMARY)
		_set_overlay(OVERLAY_COLLAPSED)
	elif controller.is_rescued():
		_set_overlay(OVERLAY_COLLAPSED if collapse_phase != PHASE_NONE else OVERLAY_RESCUED)
	elif controller.is_demo_completed():
		_set_overlay(OVERLAY_COLLAPSED if collapse_phase != PHASE_NONE else OVERLAY_DEMO_COMPLETE)
	elif controller.is_nationalized() or controller.is_sovereign_buyout():
		_set_phase(PHASE_SUMMARY)
		_set_overlay(OVERLAY_COLLAPSED)
	elif controller.pending_bankruptcy:
		_set_overlay(OVERLAY_CHAPTER_11)
	else:
		_set_overlay(OVERLAY_NONE)
		if controller._restored_from_save and controller.has_monopoly() and controller.rescue == null:
			_raise_monopoly_if_any()
		_raise_crisis_if_pending()
		# A save can hold an unanswered contract offer (autosave runs after it was posted).
		_raise_contract_if_pending()
		# ...and a granted pick not yet adopted (the counters are saved, the modal is not).
		_raise_policy_if_pending()
		_raise_sovereign_if_pending()


func _set_overlay(state: String) -> void:
	if overlay_state != state:
		var was: String = overlay_state
		overlay_state = state
		if hud != null and hud.gamepad_focus != null:
			hud.gamepad_focus.end_qty_hold()
		# The focus trap: a modal opening notes where the gamepad focus was, and the
		# modal closing puts it back there (UI state only; nothing here reaches the sim).
		if was == OVERLAY_NONE:
			focus_trap = _capture_focus()
			if hud != null and hud.tactile_audio != null:
				hud.tactile_audio.play_sfx(TactileAudio.MODAL_OPEN)
		elif state == OVERLAY_NONE and hud != null and hud.tactile_audio != null:
			hud.tactile_audio.play_sfx(TactileAudio.MODAL_CLOSE)
		overlay_changed.emit(overlay_state)
		if state == OVERLAY_NONE and not focus_trap.is_empty():
			_restore_focus(focus_trap)
			focus_trap = {}


## Where the gamepad focus is: the zone, the ladder cursor and side, the order quantity,
## the tab, the fleet cursor and whether the trading overlay is up.
func _capture_focus() -> Dictionary:
	if hud == null or hud.gamepad_focus == null:
		return {}
	var f: GamepadFocus = hud.gamepad_focus
	return {"zone": int(f.current_zone), "side": int(f.active_side), "ladder": f.ladder_index, "qty": f.order_qty,
		"tab": int(tab), "fleet": fleet_cursor, "overlay": hud.is_trading_overlay_open()}


func _restore_focus(snap: Dictionary) -> void:
	if hud == null or hud.gamepad_focus == null:
		return
	var f: GamepadFocus = hud.gamepad_focus
	if int(tab) != int(snap["tab"]):
		set_tab(int(snap["tab"]) as Tab)
	f.set_zone(int(snap["zone"]) as GamepadFocus.Zone)
	f.set_order_side(int(snap["side"]) as GamepadFocus.OrderSide)
	f.ladder_index = int(snap["ladder"])
	f.order_qty = int(snap["qty"])
	fleet_cursor = int(snap["fleet"])
	if bool(snap["overlay"]) != hud.is_trading_overlay_open():
		if bool(snap["overlay"]):
			hud.open_trading_overlay()
		else:
			hud.close_trading_overlay()


## True while the sleep banner holds the gamepad: only Start (resume) is live behind it.
func sleep_trap_active() -> bool:
	return sleep_pause_active and controller != null and controller.sim_clock.paused


func to_dict() -> Dictionary:
	return {
		"docked_at": controller.docked_at if controller != null else "",
		"in_transit": controller != null and controller.is_in_transit(),
		"tab": tab_name(),
		"overlay_state": overlay_state,
		"speed_label": speed_label(),
		"total_fills": total_fills,
		"has_controller": controller != null,
		"markets": market.books.keys() if market != null else [],
	}
