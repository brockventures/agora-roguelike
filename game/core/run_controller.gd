class_name RunController
extends RefCounted
## Run state container: wires SimClock, DoomsdayClock and Chapter 11 (#10, PR 2).
##
## State layer only, no UI. A UI binds to the signals below and drives advance().
## All money is integer CR.
##
## Design notes:
##  - The doomsday clock is stepped exactly one tick per SimClock sub-tick, from
##    the sub_ticked signal, which SimClock emits BEFORE it evaluates interrupt
##    hooks. So when a hook trips and aborts the sub-tick loop, the doomsday
##    clock has been stepped through that tick and not one tick further. This is
##    identical to per-tick DoomsdayClock.step_ticks(1).
##  - One interrupt hook is registered (not two) and it evaluates both checks
##    every sub-tick. SimClock stops at the first hook that returns true, so two
##    separate hooks would let a doomsday stage change mask a simultaneous
##    insolvency until the next sub-tick after resume.
##  - Bankruptcy is never filed mid-tick. Insolvency sets pending_bankruptcy and
##    pauses the clock; the caller then calls file_bankruptcy(). While pending,
##    or after collapse, advance() runs zero ticks.

signal bankruptcy_pending(assessment: Dictionary)
signal bankruptcy_filed(report: Dictionary)
signal run_collapsed()
## Emitted once per corp with the carry-over summary (Chapter 11 filing, or the
## final corp on collapse).
signal corp_ended(summary: Dictionary)
## Emitted once per run when Severance is banked into the profile (#11).
signal severance_awarded(points: int)
## The player holds every baron (Epic 3 phase 1 of the win, design doc 5.4). The run
## win itself, the Sol System Rescue, is #32; the loop opens it when the player continues from the monopoly summary.
signal monopoly_achieved()
## The Sol System Rescue Project was finished and the run won (#32): end_run("rescued") has banked.
signal run_rescued()
## Standalone public demo limit reached (3 quarters / 90 rounds, #39).
signal demo_completed()
## Secret Final Boss: Sol Government Nationalization & Sovereign Buyout (#33).
signal sovereign_decree_issued(decree_info: Dictionary)
signal sovereign_resolved(method: String, award: int)
signal sovereign_nationalized()
signal stage_changed(old_stage: int, new_stage: int)
signal round_advanced(round_num: int)
## #160: a policy pick was granted (count = picks now waiting), and one was adopted.
signal policy_pending(count: int)
signal policy_adopted(id: String)
## Emitted when adopting a policy drops the takeover threshold and immediately takes a baron.
signal policy_takeover(ev: Dictionary)
## A systemic margin collapse drained CR from the player this round (#12).
signal margin_call_applied(amount_cr: int)
## The player's ship left the docked station (see depart()); info is transit_info().
signal transit_departed(info: Dictionary)
## The player's ship docked at its destination; docked_at already names it.
signal transit_arrived(info: Dictionary)
## Mid-run ship upgrade fitted while docked (#214).
signal upgrade_purchased(id: String, tier: int, price: int)
## Timed station-to-station delivery contracts (#216).
signal contract_accepted(contract: Dictionary)
signal contract_fulfilled(contract: Dictionary, reward_cr: int)
signal contract_expired(contract: Dictionary, penalty_cr: int)
## Collateralized commodity short-selling desk ("Short the Sun", #235).
signal short_opened(position: Dictionary)
signal short_covered(position: Dictionary, pnl_cr: int)
signal short_margin_call(amount_cr: int, liquidated: int)
## Track 4 depth: Wingman hulls & mid-transit storm overburn (#266).
signal wingman_purchased(ship: Dictionary)
signal wingman_shuttle_completed(ship_id: String, payout_cr: int, rescue_units: int)
signal storm_delay_overburned(info: Dictionary)

## 15 seconds per round at 1x (60 ticks per second).
const DEFAULT_TICKS_PER_ROUND: int = DoomsdayClock.TICKS_PER_ROUND
const DEFAULT_CARGO_CAPACITY: int = 100
const HULLS_DATA_PATH: String = "res://data/hulls.json"
const DEFAULT_HULL_ID: String = "HAULER"
## Auxiliary wingman hulls (#266).
const MAX_WINGMEN: int = 2
const WINGMAN_ROLE_ESCORT: String = "armed_escort"
const WINGMAN_ROLE_SHUTTLE: String = "auto_shuttle"
const WINGMAN_ROLES: Array[String] = ["armed_escort", "auto_shuttle"]
const WINGMAN_MIN_PRICE_CR: int = 5000
const WINGMAN_MAX_PRICE_CR: int = 12000
const WINGMAN_ESCORT_LOSS_BPS_ONE: int = 6500
const WINGMAN_ESCORT_LOSS_BPS_TWO: int = 4500
const WINGMAN_ESCORT_WEAR_PER_RAID: int = 15
const WINGMAN_SHUTTLE_LEG_ROUNDS: int = 4
const WINGMAN_SHUTTLE_PAYOUT_CR: int = 1000
const WINGMAN_REPAIR_CR_PER_PCT: int = 10
const WINGMAN_MODEL_ORDER: Array[String] = ["armed_escort", "auto_shuttle", "heavy_escort", "courier_shuttle"]
const WINGMAN_MODELS: Dictionary = {
	"armed_escort": {
		"id": "armed_escort",
		"name": "Escort Corvette",
		"name_key": "WINGMAN_ARMED_ESCORT_NAME",
		"price_cr": 8500,
		"default_role": "armed_escort",
		"loss_bps_one": 6500,
		"loss_bps_two": 4500,
		"wear_per_raid": 15,
		"leg_rounds": 4,
		"payout_cr": 900,
	},
	"auto_shuttle": {
		"id": "auto_shuttle",
		"name": "Cislunar Shuttle",
		"name_key": "WINGMAN_AUTO_SHUTTLE_NAME",
		"price_cr": 6000,
		"default_role": "auto_shuttle",
		"loss_bps_one": 7500,
		"loss_bps_two": 5500,
		"wear_per_raid": 18,
		"leg_rounds": 4,
		"payout_cr": 1000,
	},
	"heavy_escort": {
		"id": "heavy_escort",
		"name": "Aegis Gunship",
		"name_key": "WINGMAN_HEAVY_ESCORT_NAME",
		"price_cr": 12000,
		"default_role": "armed_escort",
		"loss_bps_one": 5000,
		"loss_bps_two": 3000,
		"wear_per_raid": 10,
		"leg_rounds": 5,
		"payout_cr": 1100,
	},
	"courier_shuttle": {
		"id": "courier_shuttle",
		"name": "Relay Courier",
		"name_key": "WINGMAN_COURIER_SHUTTLE_NAME",
		"price_cr": 5000,
		"default_role": "auto_shuttle",
		"loss_bps_one": 8000,
		"loss_bps_two": 6000,
		"wear_per_raid": 20,
		"leg_rounds": 2,
		"payout_cr": 400,
	},
}
## Seeded macro regimes (#266).
const MACRO_REGIMES: Array[String] = ["belt_boom", "solar_max", "credit_crunch"]
const MACRO_REGIME_SPECS: Dictionary = {
	"belt_boom": {
		"id": "belt_boom",
		"name": "Belt Boom",
		"name_key": "REGIME_BELT_BOOM_NAME",
		"desc": "-25% belt tolls, +25% salvage yield, +15% piracy odds.",
		"desc_key": "REGIME_BELT_BOOM_DESC",
		"salvage_bps": 12500,
		"effects": {
			"toll_discount_bps": {"add": 2500, "mul_bps": 10000},
			"piracy_odds_bps": {"add": 0, "mul_bps": 11500},
		},
	},
	"solar_max": {
		"id": "solar_max",
		"name": "Solar Maximum",
		"name_key": "REGIME_SOLAR_MAX_NAME",
		"desc": "+35% storm/breach odds, +15% salvage yield, +10% Severance.",
		"desc_key": "REGIME_SOLAR_MAX_DESC",
		"salvage_bps": 11500,
		"effects": {
			"hazard_odds_bps": {"add": 0, "mul_bps": 13500},
			"severance_bps": {"add": 0, "mul_bps": 11000},
		},
	},
	"credit_crunch": {
		"id": "credit_crunch",
		"name": "Credit Crunch",
		"name_key": "REGIME_CREDIT_CRUNCH_NAME",
		"desc": "+25% debt interest, +15% burn rate, -5% liquidation value, +15% Severance.",
		"desc_key": "REGIME_CREDIT_CRUNCH_DESC",
		"salvage_bps": 10000,
		"effects": {
			"interest_bps": {"add": 0, "mul_bps": 12500},
			"burn_rate": {"add": 0, "mul_bps": 11500},
			"liquidation_haircut_bps": {"add": -500, "mul_bps": 10000},
			"severance_bps": {"add": 0, "mul_bps": 11500},
		},
	},
}
## Sanity ceilings applied to loaded saves (D12). Far above anything reachable
## in play; they exist so a tampered file cannot carry absurd values.
const MAX_LOADED_CR: int = 1 << 40
## Worst price a fuel purchase may pay: no cap, the player pays the whole ladder it eats.
const FUEL_LIMIT_PX: float = 1000000000.0
const MAX_LOADED_CARGO_CAPACITY: int = 100000
const MAX_LOADED_MODIFIER_ADD: int = 1000000
const MAX_LOADED_MODIFIER_MUL_BPS: int = 1000000

var sim_clock: SimClock
var doomsday: DoomsdayClock
var profile: MetaProfile
var run_seed: int = 0
var cr: int = Chapter11.FRESH_START_CR
var cargo: Dictionary = {}
var ships: Array = []
var pending_bankruptcy: bool = false
var ticks_per_round: int = DEFAULT_TICKS_PER_ROUND
## The station the player is docked at; "" while in transit (no trading then).
var docked_at: String = "earth"
## The player's voyage, {} when docked: origin, destination, depart_tick,
## arrive_tick (absolute SimClock ticks), rounds and toll (CR paid on departure).
## Saved by to_dict() only while a voyage is under way, so a run that never
## travels serialises, and hashes, exactly as it did before travel existed.
var transit: Dictionary = {}
var cargo_capacity: int = DEFAULT_CARGO_CAPACITY
## Procedural crisis deck (#12). Null until a loop attaches one (M0Loop does), so
## a bare controller never draws or pauses for crises. Not part of to_dict()
## here; the deck has its own to_dict()/from_dict() for the save layer.
var crisis_deck: CrisisDeck = null
## The sector barons (Epic 3). Null until something attaches a world, so a bare
## controller has none and saves no `world` key, exactly like crisis_deck.
var world: Barons = null
## The Sol System Rescue Project (#32). Null until the monopoly opens it, so a run that never
## gets there has none and saves no `rescue` key (RunSave), exactly like `world`. It is Sol's,
## not the corp's: a Chapter 11 filing leaves it alone (Ryan, #32 Q5 a).
var rescue: RescueProject = null
## Severance a won run banked for the rescue (#32), and what a lost one banked for the phases
## it finished. Both are 0 except on the run that ended that way, saved only when non-zero.
var rescue_severance_award: int = 0
var sovereign: SovereignTakeover = null
var sovereign_enabled: bool = false
var sovereign_severance_award: int = 0
var consolation_severance_award: int = 0
## Mid-run ship upgrades (#214). Null until attached or an upgrade is bought, so bare runs
## and runs that buy none serialize and hash byte-for-byte as before.
var upgrades: Upgrades = null
## Timed station-to-station delivery contracts (#216). Null until attached or a contract is
## accepted, so bare runs and runs without contracts serialize and hash byte-for-byte as before.
var contracts: Contracts = null
## Persistent marble bags for corridor piracy/hazard anti-streak protection (#139, #228).
## Null until a live corridor roll occurs; omitted from to_dict() when null or empty.
var corridor_bags: Bags = null
## Collateralized commodity short-selling desk (#235). Null until attached or a short is
## opened; omitted from to_dict() when null or empty so existing runs hash identically.
var short_desk: ShortDesk = null
## Active starting ship hull id (#235). Defaults to "HAULER" and omitted from to_dict()
## when default so existing runs and golden hashes stay byte-identical.
var hull_id: String = DEFAULT_HULL_ID
var _hull_spec: Dictionary = {}
static var _hulls_cache: Dictionary = {}
## Track 4 depth (#266): seeded macro regime, post-win mandate, and Ceres fenced cargo lots.
## All omitted from to_dict() when empty/default so existing runs and goldens hash identically.
var macro_regime: String = ""
var active_mandate: String = ""
var fenced_lots: Array[Dictionary] = []

# --- Travel (Epic 3 task 0, #111): delegated to RunTravel ---

func is_in_transit() -> bool:
	return RunTravel.is_in_transit(self)

## Whether the ship could leave for `destination` now. See RunTravel.can_depart().
func can_depart(destination: String, mkt: StationMarket = null, lane: String = "") -> Dictionary:
	return RunTravel.can_depart(self, destination, mkt, lane)

## Leaves the docked station for `destination`. See RunTravel.depart().
func depart(destination: String, mkt: StationMarket = null, lane: String = "", insure_cargo: bool = false) -> Dictionary:
	return RunTravel.depart(self, destination, mkt, lane, insure_cargo)

## Copy of the voyage plus live progress (0..1) and rounds left (rounded up), {} when docked.
func transit_info() -> Dictionary:
	return RunTravel.transit_info(self)

func _arrive() -> void:
	if is_run_over():
		return
	RunTravel.arrive(self)

## Loaded voyage, or {} when it is not a believable one (unknown stations, no
## route, a span longer than the slowest hull + worst storm/piracy delays, or a
## corrupt tick pair).
static func _sanitise_transit(raw, p_ticks_per_round: int) -> Dictionary:
	if not (raw is Dictionary):
		return {}
	var o: String = str(raw.get("origin", "")).to_lower()
	var d: String = str(raw.get("destination", "")).to_lower()
	if not (o in Transit.STATIONS) or not (d in Transit.STATIONS) or o == d or not Transit.ROUTES.has(Transit.route_key(o, d)):
		return {}
	if not CoreUtils.is_int(raw.get("depart_tick")) or not CoreUtils.is_int(raw.get("arrive_tick")):
		return {}
	var t0: int = int(raw["depart_tick"])
	var t1: int = int(raw["arrive_tick"])
	var max_delay: int = Hazards.DELAY_ROUNDS[1] + Piracy.FIGHT_DELAY[1]
	# Longest route scaled by slowest hull transit multiplier ceiling (1.5x, covering FREIGHTER 1.25x & SCRAP_BARGE 1.20x),
	# plus worst storm delay and worst piracy fight delay (#271).
	var max_span: int = (ceili(3.0 * 1.5) + max_delay) * p_ticks_per_round
	if t0 < 0 or t1 <= t0 or t1 - t0 > max_span:
		return {}
	var out: Dictionary = {
		"origin": o, "destination": d, "depart_tick": t0, "arrive_tick": t1,
		"rounds": maxi(1, int(raw.get("rounds", 1))), "toll": maxi(0, int(raw.get("toll", 0))),
		"fuel_burned": maxi(0, int(raw.get("fuel_burned", 0))), "fuel_hold": maxi(0, int(raw.get("fuel_hold", 0))),
		"fuel_bought": maxi(0, int(raw.get("fuel_bought", 0))), "fuel_cr": maxi(0, int(raw.get("fuel_cr", 0))),
	}
	var lane: String = str(raw.get("lane", ""))
	if lane != "" and not Corridors.smuggle_lane(o, d, lane).is_empty():
		out["lane"] = lane
	var delay: int = clampi(int(raw.get("delay_rounds", 0)), 0, max_delay)
	if delay > 0:
		out["delay_rounds"] = delay
	if bool(raw.get("insured", false)):
		out["insured"] = true
		out["insurance_premium"] = maxi(0, int(raw.get("insurance_premium", 0)))
		var ip: int = maxi(0, int(raw.get("insurance_payout", 0)))
		if ip > 0:
			out["insurance_payout"] = ip
	return out

func get_total_cargo() -> int:
	var total: int = 0
	for q in cargo.values():
		total += maxi(0, int(q))
	return total

func get_remaining_cargo_capacity() -> int:
	return maxi(0, cargo_capacity - get_total_cargo())

## The EFFECTIVE modifiers every consumer reads (see Parachutes): `perk_modifiers` stacked with
## the held run-only policies by Parachutes.combine (#160 section 5.3). Always derived, never
## assigned by hand: apply_modifiers() and _refresh_modifiers() are the only writers. With no
## policies held it equals `perk_modifiers`, byte for byte. Empty = no perks.
var modifiers: Dictionary = {}
## The permanent base: what `modifiers` was before policies (profile-derived, or the explicit
## dict the caller passed). This is what to_dict() saves under "modifiers", so a load never
## double counts a policy. tender_unlocked reads it, so a policy cannot unlock tender offers.
var perk_modifiers: Dictionary = {}
## The run-only corporate policies (#160). Null until a loop attaches one (attach_policies), so
## a bare controller grants nothing, never pauses for a pick and saves no `policies` key (RunSave
## writes it only after the first grant). A Chapter 11 filing rescinds them (section 7).
var policies: PolicyState = null

## Doomsday values before modifiers, captured at first apply so re-applying is
## idempotent instead of stacking.
var _doomsday_base: Dictionary = {}

## Run-end bookkeeping for Severance (#11). All integers, all saved.
## peak_net_worth: highest (liquidation value - total debt) seen, in CR.
## Reset for each new corp.
var peak_net_worth: int = 0
## Absolute sim tick when the current corporation started (for per-corp rounds survived).
var _corp_start_tick: int = 0
## corp_number: 1-based index of the current corp. _banked_corp is the corp whose
## Severance is already banked (once-only guard, per corp).
var corp_number: int = 1
var _banked_corp: int = 0
var severance_award: int = 0
## Barons this corp held when it was banked (Epic 3 task 9); saved only when non-zero.
var barons_broken_award: int = 0
## Baron ids already awarded SEVERANCE_PER_BARON in this run (prevents Ch.11 retake farming).
## Saved only when non-empty.
var _barons_scored: Array[String] = []
## Transient salvage-claim tracker used only when crisis_deck is null.
var _salvage_claimed_fallback: Dictionary = {}
## rounds_survived_award: rounds survived by this corp when it ended, for Severance (#97).
var rounds_survived_award: int = 0
## Transient: the monopoly signal fired for this corp (derived from holders, not saved).
var _monopoly_signalled: bool = false
## Transient: true only for controllers rebuilt by RunSave.restore() (not saved).
var _restored_from_save: bool = false
## Transient: takeover events fired by the most recent adopt_policy() call (not saved).
var last_policy_takeover_events: Array[Dictionary] = []
## Why the run ended ("collapse", "bankruptcy", "manual") and what carries over;
## both empty until a corp ends. See _build_carry_over().
var end_reason: String = ""
var carry_over: Dictionary = {}
## Units traded so far this round while an audit cap was active (D5). Reset on
## every round boundary. Saved.
var audit_units_traded: int = 0
## Commission favours (#149): one belt-or-docking toll and one retaliation fine waived per corp. Saved only when true.
var customs_waiver_used: bool = false
var treasury_waiver_used: bool = false
## Seed for the next corp, set when the run ends.
var next_seed: int = 0
## Consecutive sim ticks the corp has stayed insolvent while auto-filing waits
## out bankruptcy_grace_ticks(). Reset when solvent again and on filing. Saved.
var insolvent_ticks: int = 0
## True when the caller passed explicit modifiers; filing then keeps them instead
## of re-deriving from the profile. Saved.
var _modifiers_explicit: bool = false

var _hook: Callable

## p_modifiers: explicit Parachutes.modifiers() dict; when empty and the profile
## owns any unlocks, modifiers are derived from the profile's owned perks via the
## shipped tree. A profile with no unlocks yields no modifiers (identical to a run
## before Parachutes). NOTE: modifiers mutate the passed doomsday clock's
## interest and burn.
func _init(p_profile: MetaProfile = null, p_seed: int = 0, p_doomsday: DoomsdayClock = null, p_modifiers: Dictionary = {}, p_ticks_per_round: int = DEFAULT_TICKS_PER_ROUND) -> void:
	profile = p_profile if p_profile != null else MetaProfile.new()
	run_seed = p_seed
	doomsday = p_doomsday if p_doomsday != null else DoomsdayClock.new()
	ticks_per_round = maxi(1, p_ticks_per_round)
	sim_clock = SimClock.new()
	cr = Chapter11.FRESH_START_CR
	ships = [Chapter11.STARTER_SHIP.duplicate(true)]
	_wire()
	var mods: Dictionary = p_modifiers
	_modifiers_explicit = not p_modifiers.is_empty()
	if mods.is_empty():
		mods = _derive_modifiers(profile)
	if not mods.is_empty():
		apply_modifiers(mods)
		cr = Parachutes.apply_stat(modifiers, "starting_cr", Chapter11.FRESH_START_CR)
	if profile.selected_hull != "" and profile.selected_hull != DEFAULT_HULL_ID and profile.has_hull(profile.selected_hull):
		apply_hull(profile.selected_hull)
	_apply_commission()  # no-op on the default path; apply_modifiers() covers the rest (#149)
	_track_peak(assess())

## Starts a new run from `p_profile`, applying `p_hull_id` (or `profile.selected_hull`,
## defaulting to HAULER) when unlocked (#235).
static func start_new_run(p_profile: MetaProfile = null, p_seed: int = 0, p_hull_id: String = "", p_ticks_per_round: int = DEFAULT_TICKS_PER_ROUND) -> RunController:
	var rc := RunController.new(p_profile, p_seed, null, {}, p_ticks_per_round)
	if p_hull_id != "":
		var norm: String = CoreUtils.norm_id(p_hull_id)
		if rc.profile.has_hull(norm):
			rc.apply_hull(norm)
	return rc

# --- Playable Ship Hulls (#235): delegated to RunFleet ---

static func reset_hulls_cache() -> void:
	RunFleet.reset_hulls_cache()

static func load_hulls_data(path: String = HULLS_DATA_PATH) -> Dictionary:
	return RunFleet.load_hulls_data(path)

static func hull_ids() -> Array[String]:
	return RunFleet.hull_ids()

static func hull_entry(p_hull_id: String) -> Dictionary:
	return RunFleet.hull_entry(p_hull_id)

func apply_hull(p_hull_id: String) -> bool:
	return RunFleet.apply_hull(self, p_hull_id)

func hull_spec() -> Dictionary:
	return RunFleet.hull_spec(self)

func hull_transit_ticks_bps() -> int:
	return RunFleet.hull_transit_ticks_bps(self)

func hull_fuel_bps() -> int:
	return RunFleet.hull_fuel_bps(self)

func hull_piracy_bps() -> int:
	return RunFleet.hull_piracy_bps(self)

func hull_salvage_bps() -> int:
	return RunFleet.hull_salvage_bps(self)

# --- Seeded Macro Regimes & Commission.chair Ascension Mandates (#266) ---

static func roll_macro_regime(p_seed: int) -> String:
	var idx: int = absi(StableHash.hash32("macro-regime-%d" % p_seed)) % MACRO_REGIMES.size()
	return MACRO_REGIMES[idx]

static func macro_regime_spec(regime_id: String) -> Dictionary:
	var norm: String = regime_id.strip_edges().to_lower()
	return (MACRO_REGIME_SPECS[norm] as Dictionary).duplicate(true) if MACRO_REGIME_SPECS.has(norm) else {}

static func _macro_regime_modifiers(regime_id: String) -> Dictionary:
	var spec: Dictionary = macro_regime_spec(regime_id)
	var fx = spec.get("effects", {})
	return (fx as Dictionary).duplicate(true) if fx is Dictionary else {}

## Activates a deterministic macro regime rolled from `run_seed` (or `regime_override` if valid).
func attach_macro_regime(regime_override: String = "") -> String:
	var norm: String = regime_override.strip_edges().to_lower()
	macro_regime = norm if MACRO_REGIME_SPECS.has(norm) else RunController.roll_macro_regime(run_seed)
	_refresh_modifiers()
	return macro_regime

func macro_regime_info() -> Dictionary:
	return RunController.macro_regime_spec(macro_regime) if macro_regime != "" else {}

func available_mandates() -> Array[Dictionary]:
	return Commission.available_mandates(profile)

## Selects or clears (`""`) a post-win Ascension Mandate (+25% Severance mutator).
func apply_mandate(mandate_id: String) -> Dictionary:
	var norm: String = mandate_id.strip_edges().to_lower()
	if norm == "":
		active_mandate = ""
		_refresh_modifiers()
		return {"ok": true, "reason": "", "mandate": {}}
	if not Commission.mandates_unlocked(profile):
		return {"ok": false, "reason": "MANDATES_LOCKED"}
	var spec: Dictionary = Commission.mandate_spec(norm)
	if spec.is_empty():
		return {"ok": false, "reason": "UNKNOWN_MANDATE"}
	active_mandate = norm
	_refresh_modifiers()
	return {"ok": true, "reason": "", "mandate": spec}

# --- Cargo Insurance & Mid-Transit Storm Overburn (#266) ---

func has_risk_transfer_policy() -> bool:
	return policies != null and policies.picks.has("risk_transfer")

func cargo_insurance_quote(value_cr: int = -1) -> Dictionary:
	var val: int = maxi(0, value_cr) if value_cr >= 0 else int(Corridors.hold_value(self)["value"])
	var waived: bool = has_risk_transfer_policy()
	var premium: int = Hazards.insurance_premium(val, waived)
	return {
		"value_cr": val,
		"premium_cr": premium,
		"waived": waived,
		"payout_bps": Hazards.INSURANCE_PAYOUT_BPS,
		"affordable": waived or cr >= premium,
	}

## Spends FUEL or flagship hull_pct to negate an active transit storm delay (#266).
## `mode`: "auto" (prefers FUEL, falls back to hull_pct), "fuel", or "hull".
func overburn_storm_delay(mode: String = "auto") -> Dictionary:
	if is_run_over() or pending_bankruptcy:
		return {"ok": false, "reason": "RUN_OVER"}
	if transit.is_empty():
		return {"ok": false, "reason": "NOT_IN_TRANSIT"}
	var delay_r: int = int(transit.get("delay_rounds", 0))
	if delay_r <= 0:
		return {"ok": false, "reason": "NO_DELAY"}
	var cost: Dictionary = Hazards.overburn_cost(delay_r)
	var need_fuel: int = int(cost["fuel_units"])
	var need_hull: int = int(cost["hull_pct"])
	var have_fuel: int = maxi(0, int(cargo.get("FUEL", 0)))
	var have_hull: int = int(ships[0].get("hull_pct", 100)) if (not ships.is_empty() and ships[0] is Dictionary) else 100
	var norm: String = mode.strip_edges().to_lower()
	var fuel_snap_cargo: Dictionary = cargo.duplicate(true)
	var rem_after_burn: int = have_fuel - need_fuel
	if rem_after_burn > 0:
		fuel_snap_cargo["FUEL"] = rem_after_burn
	else:
		fuel_snap_cargo.erase("FUEL")
	var fuel_bankrupts: bool = have_fuel >= need_fuel and _would_bankrupt(cr, {"cargo": fuel_snap_cargo})
	var used_mode: String = ""
	if norm == "fuel":
		if have_fuel < need_fuel:
			return {"ok": false, "reason": "INSUFFICIENT_FUEL", "need_fuel": need_fuel, "have_fuel": have_fuel}
		if fuel_bankrupts:
			return {"ok": false, "reason": "WOULD_BANKRUPT", "need_fuel": need_fuel, "have_fuel": have_fuel}
		used_mode = "fuel"
	elif norm == "hull":
		if have_hull <= need_hull:
			return {"ok": false, "reason": "INSUFFICIENT_HULL", "need_hull": need_hull, "have_hull": have_hull}
		used_mode = "hull"
	elif norm == "auto":
		if have_fuel >= need_fuel and not fuel_bankrupts:
			used_mode = "fuel"
		elif have_hull > need_hull:
			used_mode = "hull"
		elif fuel_bankrupts:
			return {"ok": false, "reason": "WOULD_BANKRUPT", "need_fuel": need_fuel, "need_hull": need_hull}
		else:
			return {"ok": false, "reason": "INSUFFICIENT_RESOURCES", "need_fuel": need_fuel, "need_hull": need_hull}
	else:
		return {"ok": false, "reason": "INVALID_MODE"}
	var fuel_spent: int = 0
	var hull_spent: int = 0
	if used_mode == "fuel":
		fuel_spent = need_fuel
		var rem_fuel: int = have_fuel - fuel_spent
		if rem_fuel > 0:
			cargo["FUEL"] = rem_fuel
		else:
			cargo.erase("FUEL")
	else:
		hull_spent = need_hull
		if not ships.is_empty() and ships[0] is Dictionary:
			ships[0]["hull_pct"] = maxi(1, have_hull - hull_spent)
	var ticks_cut: int = delay_r * ticks_per_round
	var min_arrive: int = maxi(sim_clock.total_ticks + 1, int(transit["depart_tick"]) + 1)
	transit["arrive_tick"] = maxi(min_arrive, int(transit["arrive_tick"]) - ticks_cut)
	transit.erase("delay_rounds")
	var new_hull: int = int(ships[0].get("hull_pct", 100)) if (not ships.is_empty() and ships[0] is Dictionary) else 100
	var info: Dictionary = {
		"ok": true,
		"reason": "",
		"mode": used_mode,
		"delay_negated": delay_r,
		"fuel_spent": fuel_spent,
		"hull_pct_spent": hull_spent,
		"hull_pct": new_hull,
		"arrive_tick": int(transit["arrive_tick"]),
	}
	storm_delay_overburned.emit(info)
	return info

# --- Auxiliary Wingman Hulls (#266): delegated to RunFleet ---

func wingmen() -> Array[Dictionary]:
	return RunFleet.wingmen(self)

func wingman_count() -> int:
	return RunFleet.wingman_count(self)

func _resolve_wingman_spec(role_or_model: String, custom_price_cr: int = -1) -> Dictionary:
	return RunFleet.resolve_wingman_spec(role_or_model, custom_price_cr)

func can_buy_wingman(role_or_model: String = WINGMAN_ROLE_ESCORT, custom_price_cr: int = -1) -> Dictionary:
	return RunFleet.can_buy_wingman(self, role_or_model, custom_price_cr)

func buy_wingman(role_or_model: String = WINGMAN_ROLE_ESCORT, custom_price_cr: int = -1) -> Dictionary:
	return RunFleet.buy_wingman(self, role_or_model, custom_price_cr)

func assign_wingman_role(wingman_id: String, new_role: String) -> Dictionary:
	return RunFleet.assign_wingman_role(self, wingman_id, new_role)

func repair_ship(ship_id: String) -> Dictionary:
	return RunFleet.repair_ship(self, ship_id)

func repair_wingman(wingman_id: String) -> Dictionary:
	return RunFleet.repair_wingman(self, wingman_id)

func _active_escort_count() -> int:
	return RunFleet.active_escort_count(self)

func has_active_escort_wingman() -> bool:
	return RunFleet.has_active_escort_wingman(self)

func wingman_raid_loss_bps() -> int:
	return RunFleet.wingman_raid_loss_bps(self)

## Absorbs `wear_pct` of hull wear on the first operational armed_escort wingman.
## When `wear_pct < 0`, consumes that wingman model's `wear_per_raid` stat.
func absorb_escort_wear(wear_pct: int = -1) -> int:
	return RunFleet.absorb_escort_wear(self, wear_pct)

func _tick_auto_shuttles(_round_num: int) -> void:
	RunFleet.tick_auto_shuttles(self, _round_num)

## Sponsors a privateer bounty against rival fleet `fleet_id` through Barons.sponsor_bounty (#283).
func sponsor_bounty(fleet_id: String) -> Dictionary:
	if is_run_over() or pending_bankruptcy:
		return {"ok": false, "reason": "RUN_OVER", "heat": 0}
	if world == null:
		return {"ok": false, "reason": "NO_WORLD", "heat": 0}
	var res: Dictionary = world.sponsor_bounty(self, fleet_id)
	if bool(res.get("ok", false)):
		_track_peak(assess())
	return res

## Set the active modifiers and apply the live doomsday knobs (interest_bps,
## burn_rate) from their pre-modifier base. Idempotent. Does not touch cr:
## starting_cr is applied once by _init, fresh_start_cr by file_bankruptcy().
## fuel_discount_bps, hazard_odds_bps and piracy_odds_bps are consumed by the
## transit and encounter code through the accessors below.
func apply_modifiers(mods: Dictionary) -> void:
	perk_modifiers = mods.duplicate(true)
	modifiers = _effective_modifiers()
	if _doomsday_base.is_empty():
		_doomsday_base = {
			"interest": doomsday.interest_rate_bps_per_minute,
			"burn": doomsday.base_burn_per_second,
		}
	doomsday.interest_rate_bps_per_minute = maxi(0, Parachutes.apply_stat(modifiers, "interest_bps", int(_doomsday_base["interest"])))
	var burn_mod = modifiers.get("burn_rate")
	if burn_mod is Dictionary:
		# Keep the exact product (D9): a x0.85 perk on a 25 CR/s base is 21.25,
		# which integer truncation would turn into 21 (x0.84).
		doomsday.set_burn_scaled(int(_doomsday_base["burn"]), int(burn_mod.get("add", 0)), int(burn_mod.get("mul_bps", Parachutes.BPS)))
	else:
		doomsday.base_burn_per_second = maxi(0, int(_doomsday_base["burn"]))
		doomsday.burn_per_second_bps = -1
	_apply_commission()

## Liquidation haircut in bps after modifiers.
func haircut_bps() -> int:
	return clampi(Parachutes.apply_stat(modifiers, "liquidation_haircut_bps", Chapter11.LIQUIDATION_HAIRCUT_BPS), 0, 10000)

## Engine fuel discount in bps, 0..10000. Pass to Transit.calculate_fuel_burn.
func fuel_discount_bps() -> int:
	return clampi(Parachutes.apply_stat(modifiers, "fuel_discount_bps", 0), 0, 10000)

## Toll discount in bps, 0..10000 (#160, #277): scales the belt toll and the docking toll.
## Combines perk/policy/regime modifiers with Decoy Transponders multiplicatively.
func toll_discount_bps() -> int:
	var base: int = clampi(Parachutes.apply_stat(modifiers, "toll_discount_bps", 0), 0, Parachutes.BPS)
	if upgrades != null and upgrades.has_any():
		var upg_disc: int = upgrades.toll_discount_bps()
		if upg_disc > 0:
			base = clampi(Parachutes.BPS - (Parachutes.BPS - base) * (Parachutes.BPS - upg_disc) / Parachutes.BPS, 0, Parachutes.BPS)
	return base

## Commission favours (#149): live knobs derived from the profile's consultants.
func _apply_commission() -> void:
	doomsday.unstable_ratio_bps = Commission.param("enforcement", "unstable_ratio_bps", DoomsdayClock.UNSTABLE_RATIO_BPS) if Commission.has_favour(profile, "enforcement") else DoomsdayClock.UNSTABLE_RATIO_BPS

func customs_waiver_available() -> bool:
	return Commission.has_favour(profile, "customs") and not customs_waiver_used

func treasury_waiver_available() -> bool:
	return Commission.has_favour(profile, "treasury") and not treasury_waiver_used

## Hazard odds factor in bps (10000 = x1.0). Pass to Hazards.quote/roll as odds_bps.
func hazard_odds_bps() -> int:
	var base: int = maxi(0, Parachutes.apply_stat(modifiers, "hazard_odds_bps", Parachutes.BPS))
	if upgrades != null and upgrades.has_any():
		base = base * upgrades.hazard_odds_bps() / Parachutes.BPS
	return base

## Storm-delay odds factor in bps (10000 = x1.0). Combines hazard_odds_bps modifiers
## with Bulkheads' separate delay_odds_bps() factor (matching Python shielding).
func delay_odds_bps() -> int:
	var base: int = maxi(0, Parachutes.apply_stat(modifiers, "hazard_odds_bps", Parachutes.BPS))
	if upgrades != null and upgrades.has_any():
		base = base * upgrades.delay_odds_bps() / Parachutes.BPS
	return base

## Float hull-breach cargo loss size factor for Hazards.quote/roll.
func hazard_loss_size_factor() -> float:
	return upgrades.loss_size_factor() if (upgrades != null and upgrades.has_any()) else 1.0

## Piracy odds factor in bps (10000 = x1.0). Pass to Piracy.chance/roll_departure as odds_bps.
func piracy_odds_bps() -> int:
	var base: int = maxi(0, Parachutes.apply_stat(modifiers, "piracy_odds_bps", Parachutes.BPS))
	if upgrades != null and upgrades.has_any():
		base = base * upgrades.piracy_odds_bps() / Parachutes.BPS
	var h_pir_bps: int = hull_piracy_bps()
	if h_pir_bps != Parachutes.BPS:
		base = base * h_pir_bps / Parachutes.BPS
	return base

## Transit tick duration factor in bps (10000 = x1.0) from Thruster Overdrive and starting hull.
func transit_ticks_bps() -> int:
	var base: int = upgrades.transit_ticks_bps() if (upgrades != null and upgrades.has_any()) else Parachutes.BPS
	var h_ticks_bps: int = hull_transit_ticks_bps()
	if h_ticks_bps != Parachutes.BPS:
		base = maxi(1, base * h_ticks_bps / Parachutes.BPS)
	return base

## Transit engine tier (0, 1, or 2) from Thruster Overdrive.
func engine_upgrade_tier() -> int:
	return upgrades.engine_tier() if (upgrades != null and upgrades.has_any()) else 0

# --- Credit Desk (#137, #252): delegated to RunCreditDesk ---

## Live doomsday interest rate in bps per minute after modifiers (#137).
func interest_rate_bps() -> int:
	return RunCreditDesk.interest_rate_bps(self)

## Maximum principal debt permitted under the 2x net-worth LTV cap (5,000 CR floor, #137, #252).
func borrow_limit_cr() -> int:
	return RunCreditDesk.borrow_limit_cr(self)

## Remaining liquid CR borrowing headroom before hitting the LTV cap (0 when insolvent or over).
func borrow_headroom_cr() -> int:
	return RunCreditDesk.borrow_headroom_cr(self)

## Borrow liquid CR against the corporation's doomsday debt principal (#137, #252).
func borrow_cr(amount: int) -> Dictionary:
	return RunCreditDesk.borrow_cr(self, amount)

## Service doomsday debt from liquid CR (#137, #252).
func service_debt(amount: int) -> Dictionary:
	return RunCreditDesk.service_debt(self, amount)

## Unit cap per round while an antitrust audit is active, 0 = uncapped.
func trade_cap_qty() -> int:
	return crisis_deck.order_cap() if crisis_deck != null else 0

## Units still tradable this round under an active audit cap (D5). The cap is
## cumulative over the round, so splitting an order cannot get around it.
## Returns -1 when no audit cap is active (uncapped).
func audit_units_remaining() -> int:
	var cap := trade_cap_qty()
	if cap <= 0:
		return -1
	return maxi(0, cap - audit_units_traded)

## Records a fill against the round's audit cap. No-op with no active cap.
func record_audit_trade(qty: int) -> void:
	if trade_cap_qty() > 0 and qty > 0:
		audit_units_traded += qty

## Audit trade fee in CR on a fill worth `cost` CR (0 with no audit).
func trade_fee(cost: int) -> int:
	return crisis_deck.fee_for(cost) if crisis_deck != null else 0

## Resolves an active shortage crisis dilemma ("relieve" vs "profiteer", #218).
func resolve_crisis_dilemma(choice: String) -> Dictionary:
	var norm: String = choice.strip_edges().to_lower()
	if norm == "profiteer":
		if crisis_deck != null:
			crisis_deck.acknowledge()
		return {"ok": true, "choice": "profiteer"}
	if norm == "relieve":
		if crisis_deck == null:
			return {"ok": false, "reason": "NO_ACTIVE_SHORTAGE"}
		var c: Dictionary = crisis_deck.pending_crisis()
		if c.is_empty() or str(c.get("kind", "")) != "shortage":
			c = {}
			for entry in crisis_deck.active:
				if str(entry.get("kind", "")) == "shortage":
					c = entry
					break
		if c.is_empty():
			return {"ok": false, "reason": "NO_ACTIVE_SHORTAGE"}
		var target_station: String = str(c.get("station", "")).strip_edges().to_lower()
		if target_station != "" and target_station != "*" and docked_at.strip_edges().to_lower() != target_station:
			return {"ok": false, "reason": "WRONG_STATION", "station": target_station}
		var dil: Dictionary = crisis_deck.dilemma_for(str(c.get("id", "")))
		var com: String = str(c.get("commodity", ""))
		var need_qty: int = int(dil.get("relieve_qty", 5))
		var have_qty: int = int(cargo.get(com, 0))
		if have_qty < need_qty:
			return {"ok": false, "reason": "INSUFFICIENT_CARGO"}
		var rem_qty: int = have_qty - need_qty
		if rem_qty <= 0:
			cargo.erase(com)
		else:
			cargo[com] = rem_qty
		var reward_cr: int = int(dil.get("relieve_reward_cr", 650))
		var heat_relief: int = int(dil.get("heat_relief", 15))
		cr += reward_cr
		if world != null and heat_relief > 0:
			var bid: String = world.baron_at(str(c.get("station", "")))
			if bid != "":
				var bs: BaronState = world.state(bid)
				if bs != null:
					bs.heat = maxi(0, bs.heat - heat_relief)
		crisis_deck.relieve_shortage(int(c.get("uid", -1)))
		_track_peak(assess())
		return {
			"ok": true,
			"choice": "relieve",
			"reward_cr": reward_cr,
			"heat_relief": heat_relief,
		}
	return {"ok": false, "reason": "INVALID_CHOICE"}

## Fits the next tier of ship upgrade `upg_id` while docked (#214, #246).
## Evaluates the post-purchase snapshot (CR spent and price capitalized into hull_value_cr)
## through Chapter11.assess so the 50% hull haircut cannot trigger instant Chapter 11.
func buy_upgrade(upg_id: String) -> Dictionary:
	var tiers: Dictionary = upgrades.tiers if upgrades != null else {}
	var docked: bool = not is_in_transit() and docked_at != ""
	var over: bool = is_run_over() or pending_bankruptcy
	var check: Dictionary = Upgrades.can_buy_for(tiers, upg_id, get_current_round(), cr, docked, over)
	if not bool(check.get("ok", false)):
		return check
	var price: int = int(check.get("price", 0))
	var snap_ships: Array = ships.duplicate(true)
	if not snap_ships.is_empty() and snap_ships[0] is Dictionary:
		snap_ships[0]["hull_value_cr"] = maxi(0, int(snap_ships[0].get("hull_value_cr", 0)) + price)
	if _would_bankrupt(cr - price, {"ships": snap_ships}):
		check["ok"] = false
		check["reason"] = "WOULD_BANKRUPT"
		return check
	if upgrades == null:
		upgrades = Upgrades.new()
	var rec: Dictionary = upgrades.record_purchase(upg_id, get_current_round())
	if rec.is_empty():
		check["ok"] = false
		check["reason"] = "UNKNOWN_UPGRADE"
		return check
	var actual_price: int = int(rec["price"])
	var cargo_delta: int = int(rec.get("cargo_delta", 0))
	cr -= actual_price
	if cargo_delta != 0:
		cargo_capacity = maxi(1, cargo_capacity + cargo_delta)
	if not ships.is_empty() and ships[0] is Dictionary:
		ships[0]["hull_value_cr"] = maxi(0, int(ships[0].get("hull_value_cr", 0)) + actual_price)
	_track_peak(assess())
	upgrade_purchased.emit(str(rec["id"]), int(rec["tier"]), actual_price)
	check["ok"] = true
	check["reason"] = ""
	check["id"] = str(rec["id"])
	check["tier"] = int(rec["tier"])
	check["price"] = actual_price
	check["cargo_delta"] = cargo_delta
	return check

## Resolves a derelict salvage beacon encounter and applies delta_cr/cargo_qty (#218, #246).
func resolve_salvage_encounter(choice: String, station: String = "earth") -> Dictionary:
	var deck: CrisisDeck = crisis_deck if crisis_deck != null else CrisisDeck.new(run_seed)
	if crisis_deck == null:
		deck.salvage_claimed = _salvage_claimed_fallback
	var res: Dictionary = deck.resolve_salvage_beacon(choice, get_current_round(), station)
	if not bool(res.get("ok", false)):
		return res
	var delta_cr: int = int(res.get("delta_cr", 0))
	if delta_cr > 0:
		var h_sal_bps: int = hull_salvage_bps()
		if h_sal_bps != Parachutes.BPS:
			delta_cr = maxi(0, delta_cr * h_sal_bps / Parachutes.BPS)
			res["delta_cr"] = delta_cr
		cr += delta_cr
	elif delta_cr < 0:
		var owed: int = -delta_cr
		var paid: int = mini(owed, maxi(0, cr))
		cr -= paid
		var shortfall: int = owed - paid
		if shortfall > 0 and doomsday != null:
			doomsday.add_principal(shortfall)
			res["shortfall_cr"] = shortfall
		res["paid_cr"] = paid
	var cargo_qty: int = int(res.get("cargo_qty", 0))
	if cargo_qty > 0:
		var fit_qty: int = mini(cargo_qty, get_remaining_cargo_capacity())
		res["cargo_added"] = fit_qty
		if fit_qty > 0:
			var salvage_com: String = str(res.get("cargo_commodity", "ORE"))
			if not Transit.COMMODITIES.has(salvage_com):
				salvage_com = "ORE"
			cargo[salvage_com] = int(cargo.get(salvage_com, 0)) + fit_qty
			res["cargo_commodity"] = salvage_com
	if delta_cr > 0 or int(res.get("cargo_added", 0)) > 0:
		_track_peak(assess())
	return res

## Net worth in CR: liquidation value minus total debt. May be negative.
func net_worth() -> int:
	var a := assess()
	return int(a["liquidation_value"]) - int(a["total_debt"])

func _track_peak(a: Dictionary) -> void:
	var nw: int = int(a["liquidation_value"]) - int(a["total_debt"])
	if nw > peak_net_worth:
		peak_net_worth = nw

## True while the player holds every baron the victory rule needs.
func has_monopoly() -> bool:
	return world != null and world.monopoly_achieved()

## Emits monopoly_achieved once per monopoly (re-armed by a Chapter 11 filing, which
## forfeits the holdings). Returns true when it fired now. Nothing is stored.
func check_monopoly() -> bool:
	if _monopoly_signalled or not has_monopoly():
		return false
	_monopoly_signalled = true
	if rescue != null:
		sync_rent_bonus()
		if rescue.is_open() and sovereign_enabled and sovereign == null:
			_trigger_sovereign_decree()
	monopoly_achieved.emit()
	return true

## True once the doomsday clock has collapsed: the only true end of the run.
## Chapter 11 filing is NOT a game over; it founds a new corp in place.
## A rescued, nationalized, or sovereign-buyout run is over too (#32, #33).
func is_run_over() -> bool:
	return is_collapsed() or is_rescued() or is_demo_completed() or is_nationalized() or is_sovereign_buyout()

## True once the public demo run limit (3 quarters / 90 rounds, #39) was reached.
func is_demo_completed() -> bool:
	return end_reason == "demo_limit" and _banked_corp == corp_number

## True once the Sol System Rescue Project won this corp's run. It reads the banked reason, so
## it needs no field of its own, and a later filing or new corp (which rewrites end_reason or
## bumps corp_number) can never read as rescued.
func is_rescued() -> bool:
	return end_reason == "rescued" and _banked_corp == corp_number

## Opens the Rescue Project (phase 1) once the player holds the monopoly. False when one exists
## already, the monopoly is not held, or rescue.json is invalid. The loop calls this when the
## player continues from the monopoly summary (task 3).
func open_rescue() -> bool:
	if rescue != null or not has_monopoly():
		return false
	var p: RescueProject = RescueProject.open_new(get_current_round())
	if p == null:
		return false
	rescue = p
	_monopoly_signalled = true
	sync_rent_bonus()
	if sovereign_enabled:
		_trigger_sovereign_decree()
	return true

## Every book mod the world emits: the barons', then the rivals', then the open Rescue Project's
## site embargo (#32). The one place the loop and RunSave ask, so the fold order is the same in both.
func world_mods() -> Array:
	return world.market_mods(rescue) if world != null else []

## Sets Barons.rent_bonus_bps from the saved state it derives from: the project's multiplier
## while a phase is open and the player still holds every baron, x1 otherwise. A Chapter 11
## filing forfeits the holdings, so the bonus ends with them; a finished project has none.
## Call after anything that changes the project or the holdings; RunSave.restore calls it.
func sync_rent_bonus() -> void:
	if rescue != null and world != null:
		if has_monopoly():
			rescue.keep_bps = rescue.earned_keep_bps()
		else:
			rescue.keep_bps = RescueProject.FULL_SPEED_BPS
	if world == null:
		return
	var active_monopoly: bool = rescue != null and has_monopoly()
	if active_monopoly:
		_monopoly_signalled = true
	world.rent_bonus_bps = rescue.rent_bonus_bps() if active_monopoly else RescueProject.FULL_SPEED_BPS

## The deposit that finished the last phase calls this (task 3 wires it): pause the sim, bank
## the corp once with reason "rescued" (normal Severance plus the rescue bonus), and signal.
## Returns the Severance awarded, 0 when there is nothing to finish, monopoly was lost, or the run already ended.
func finish_rescue() -> int:
	if rescue == null or not rescue.is_complete() or not has_monopoly() or is_run_over():
		return 0
	sim_clock.pause()
	var award: int = end_run("rescued")
	sync_rent_bonus()
	run_rescued.emit()
	return award

## Fresh-start CR for the next corp: the Chapter 11 stake through fresh_start_cr perks.
## New corp stake = the fresh_start_cr stat applied to FRESH_START_CR, plus the
## starting_cr bonus (so Seed Capital funds every new corp, not just the first).
func fresh_start_cr() -> int:
	var stake := Parachutes.apply_stat(modifiers, "fresh_start_cr", Chapter11.FRESH_START_CR)
	var start_bonus := Parachutes.apply_stat(modifiers, "starting_cr", Chapter11.FRESH_START_CR) - Chapter11.FRESH_START_CR
	return maxi(0, stake + start_bonus)

## Seed schemes (D10), two on purpose, both StableHash (SHA-256) based:
##  - corp_seed(n): per-corp seed, authoritative for bankruptcy filings (the
##    value file_bankruptcy() reports and banks as next_seed).
##  - Chapter11.next_seed_for(run_seed, filings): seed for the next RUN after a
##    collapse (next_run()); it is keyed on filings so it differs per run.
## They are not unified: unifying would change which seeds existing runs and
## replays reach.
##
## Per-corp seed, derived from (run_seed, corp_number) only. Filing never touches
## run_seed or any world RNG: every corp lives in the same Sol (same doomsday
## clock, rivals, markets). Anything per-corp that needs randomness uses this.
func corp_seed(p_corp_number: int = -1) -> int:
	var n := corp_number if p_corp_number < 0 else p_corp_number
	return StableHash.hash32("corp-%d-%d" % [run_seed, n]) & 0x7FFFFFFF

## Sim ticks of continued insolvency tolerated before automatic filing
## (Deferred Audit). Base 0 = file on the first insolvent tick.
func bankruptcy_grace_ticks() -> int:
	return maxi(0, Parachutes.apply_stat(modifiers, "bankruptcy_grace_ticks", 0))

## End the current corp from outside the normal paths (e.g. quit-to-menu): bank
## Severance for it exactly once (guarded per corp) and build the summary. Idempotent
## per corp; returns the award, 0 if already banked. Collapse calls this with
## reason "collapse"; filing goes through file_bankruptcy(), not here.
func end_run(reason: String = "manual") -> int:
	if _banked_corp == corp_number:
		return 0
	_track_peak(assess())
	return _bank_corp(reason, _lost_snapshot(), 0, Chapter11.next_seed_for(run_seed, profile.bankruptcies_filed))

## Banks Severance for the corp that is ending and builds carry_over. Peak must
## already be measured (never re-measure after a debt wipe). `filings` is 1 when
## the corp ended by Chapter 11 filing.
func _bank_corp(reason: String, lost: Dictionary, filings: int, p_next_seed: int) -> int:
	_banked_corp = corp_number
	end_reason = reason
	profile.runs_completed += 1
	# Breaking a baron = holding it as the corp ends. Counted here, before a filing's
	# forfeit reverts the holdings, once per corp (the _banked_corp guard above), and
	# at most once per baron_id per run (_barons_scored prevents Ch.11 retake farming).
	var held_ids: Array = world.held_by(Takeover.PLAYER) if world != null else []
	var newly_broken: int = 0
	for bid in held_ids:
		var bid_str: String = str(bid)
		if not _barons_scored.has(bid_str):
			_barons_scored.append(bid_str)
			newly_broken += 1
	if newly_broken > 0:
		_barons_scored.sort()
	barons_broken_award = newly_broken
	var corp_ticks: int = maxi(0, sim_clock.total_ticks - _corp_start_tick)
	var eff_ticks: int = corp_ticks
	if doomsday != null:
		var doomsday_elapsed: int = maxi(0, doomsday.total_ticks - doomsday.ticks_remaining)
		if rescue != null or doomsday_elapsed > 0:
			eff_ticks = mini(corp_ticks, doomsday_elapsed)
	rounds_survived_award = mini(DoomsdayClock.DEFAULT_RUN_ROUNDS, int(eff_ticks / ticks_per_round)) if ticks_per_round > 0 else 0
	# The Rescue Project (#32): a win (or sovereign buyout, #33) adds the rescue bonus and a Skeleton;
	# a collapse with phases built adds the per-phase consolation. A filing or manual end pays neither.
	rescue_severance_award = 0
	consolation_severance_award = 0
	if rescue != null:
		if (reason == "rescued" and rescue.is_complete()) or reason == "sovereign_buyout":
			rescue_severance_award = rescue.win_severance(int(doomsday.ticks_remaining / ticks_per_round) if ticks_per_round > 0 else 0)
			profile.rescues_completed += 1
			profile.skeletons += Commission.skeletons_per_rescue()
		elif reason == "collapse":
			consolation_severance_award = rescue.consolation_severance()
	elif reason == "sovereign_buyout":
		profile.rescues_completed += 1
		profile.skeletons += Commission.skeletons_per_rescue()
	var total_rescue: int = rescue_severance_award + sovereign_severance_award
	severance_award = Parachutes.award_severance(profile, filings, peak_net_worth, barons_broken_award, rounds_survived_award, total_rescue, consolation_severance_award, Parachutes.apply_stat(modifiers, "severance_bps", Parachutes.BPS))
	next_seed = p_next_seed
	carry_over = _build_carry_over(lost)
	severance_awarded.emit(severance_award)
	corp_ended.emit(carry_over)
	if reason == "demo_limit":
		demo_completed.emit()
	return severance_award

func _lost_snapshot() -> Dictionary:
	var a := assess()
	return {
		"debt": int(a["total_debt"]),
		"cargo": cargo.duplicate(true),
		"cr": cr,
		"ships": ships.duplicate(true),
	}

## What survives into the next corp and what was lost. Data only, for a UI.
func _build_carry_over(lost: Dictionary) -> Dictionary:
	var out: Dictionary = {
		"reason": end_reason,
		"corp_number": corp_number,
		"persists": {
			"unlocks": profile.unlocks.duplicate(),
			"patents": profile.patents.duplicate(),
			"contracts": profile.contracts.duplicate(),
			"severance_balance": profile.severance_points,
			"severance_awarded": severance_award,
			"runs_completed": profile.runs_completed,
			"bankruptcies_filed": profile.bankruptcies_filed,
			"fresh_start_cr": fresh_start_cr(),
			"next_seed": next_seed,
		},
		"lost": lost.duplicate(true),
	}
	if barons_broken_award > 0:  # absent otherwise, so a corp that broke none hashes as before
		out["persists"]["barons_broken"] = barons_broken_award
	return out

## Start a brand-new run (after doomsday collapse) from this run's profile:
## fresh seed, default doomsday clock, perks derived from the profile, and the
## fresh-start CR stake in place of starting_cr.
func next_run() -> RunController:
	var sd := next_seed if _banked_corp == corp_number else Chapter11.next_seed_for(run_seed, profile.bankruptcies_filed)
	return RunController.next_run_for(profile, sd, ticks_per_round)

static func next_run_for(p_profile: MetaProfile, p_seed: int, p_ticks_per_round: int = DEFAULT_TICKS_PER_ROUND) -> RunController:
	var rc := RunController.new(p_profile, p_seed, null, {}, p_ticks_per_round)
	rc.cr = rc.fresh_start_cr()
	rc.peak_net_worth = 0
	rc._track_peak(rc.assess())
	return rc

func _wire() -> void:
	_hook = Callable(self, "_interrupt_check")
	sim_clock.sub_ticked.connect(_on_sub_ticked)
	sim_clock.register_interrupt_hook(_hook)
	doomsday.stage_changed.connect(_on_stage_changed)
	doomsday.collapsed.connect(_on_collapsed)

func _unwire() -> void:
	if sim_clock.sub_ticked.is_connected(_on_sub_ticked):
		sim_clock.sub_ticked.disconnect(_on_sub_ticked)
	sim_clock.unregister_interrupt_hook(_hook)
	if doomsday.stage_changed.is_connected(_on_stage_changed):
		doomsday.stage_changed.disconnect(_on_stage_changed)
	if doomsday.collapsed.is_connected(_on_collapsed):
		doomsday.collapsed.disconnect(_on_collapsed)

## Advance by a real-time frame delta. Returns sub-ticks executed.
func advance(delta: float) -> int:
	if pending_bankruptcy or is_run_over():
		return 0
	return sim_clock.step(delta)

func is_collapsed() -> bool:
	return doomsday.stage == DoomsdayClock.Stage.COLLAPSED

## Snapshot in the shape Chapter11 expects. cargo and ships are copies; the
## doomsday entry is the live clock.
func snapshot() -> Dictionary:
	var out: Dictionary = {
		"cr": cr,
		"cargo": cargo.duplicate(true),
		"ships": ships.duplicate(true),
		"doomsday": doomsday,
	}
	if short_desk != null and short_desk.has_open():
		out["short_equity_cr"] = short_desk.equity_value()
	return out

func assess() -> Dictionary:
	return Chapter11.assess(snapshot(), haircut_bps())

## Lightweight Chapter 11 insolvency check avoiding snapshot()'s cargo/ships deep copies (#282).
## Matches bool(assess().get("insolvent", false)) using exact integer truncation order.
func is_insolvent_fast() -> bool:
	var hb: int = haircut_bps()
	var liq_cr: int = maxi(0, cr)
	var cargo_value: int = 0
	for commodity in cargo:
		cargo_value += Piracy.cargo_value(str(commodity), int(cargo[commodity])) * hb / 10000
	var ship_value: int = 0
	for ship in ships:
		if ship is Dictionary:
			ship_value += maxi(0, int(ship.get("hull_value_cr", 0))) * hb / 10000
	var short_eq: int = short_desk.equity_value() if (short_desk != null and short_desk.has_open()) else 0
	var principal: int = maxi(0, doomsday.principal_debt) if doomsday != null else 0
	var accrued_int: int = maxi(0, doomsday.accrued_interest) if doomsday != null else 0
	var accrued_brn: int = maxi(0, doomsday.accrued_burn) if doomsday != null else 0
	var total_debt: int = principal + accrued_int + accrued_brn + maxi(0, -short_eq)
	var liquidation_value: int = liq_cr + cargo_value + ship_value + maxi(0, short_eq)
	return total_debt > liquidation_value

func _would_bankrupt(next_cr: int, extra_snap: Dictionary = {}) -> bool:
	var snap: Dictionary = snapshot()
	snap["cr"] = next_cr
	for k in extra_snap:
		snap[k] = extra_snap[k]
	return bool(Chapter11.assess(snap, haircut_bps())["insolvent"])

## Re-evaluate a pending filing, e.g. after the player sold cargo. Clears
## pending if the run is solvent again. Returns the resulting pending state.
func reassess() -> bool:
	if pending_bankruptcy and not bool(assess()["insolvent"]):
		pending_bankruptcy = false
	return pending_bankruptcy

## Re-apply the permanent base with the policies as they stand now (idempotent).
func _refresh_modifiers() -> void:
	if not _modifiers_explicit and profile != null:
		apply_modifiers(_derive_modifiers(profile))
	else:
		apply_modifiers(perk_modifiers)

## perk_modifiers stacked with held policies, active macro regime, and post-win mandate.
## When none are active: a plain copy, identical to the pre-policy dictionary.
func _effective_modifiers() -> Dictionary:
	var out: Dictionary = perk_modifiers.duplicate(true)
	if policies != null and not policies.picks.is_empty():
		out = Parachutes.combine(out, policies.tree().modifiers_for(policies.picks))
	if macro_regime != "":
		var m_mods: Dictionary = RunController._macro_regime_modifiers(macro_regime)
		if not m_mods.is_empty():
			out = Parachutes.combine(out, m_mods)
	if active_mandate != "":
		var man_mods: Dictionary = Commission.mandate_modifiers(active_mandate)
		if not man_mods.is_empty():
			out = Parachutes.combine(out, man_mods)
	return out

## Attach a fresh PolicyState (idempotent). Whoever starts a run that should have policies calls
## this; the constructor never does, so goldens and bare controllers stay untouched.
func attach_policies() -> void:
	if policies == null:
		policies = PolicyState.new()

## Attach Secret Final Boss (idempotent). Whoever starts a run that should have the sovereign
## boss calls this; bare controllers and replay goldens stay untouched (#33).
func attach_sovereign() -> void:
	sovereign_enabled = true

## Attach a fresh Contracts engine (idempotent). Bare controllers and replay goldens never call
## this unless contracts are opted in, so existing runs stay untouched (#216).
func attach_contracts(auto_post: bool = false) -> void:
	if contracts == null:
		contracts = Contracts.new()
	if auto_post:
		contracts.auto_post_offers = true

# --- Short-Selling Desk ("Short the Sun", #235) ---

## Attach a fresh ShortDesk (idempotent). Bare controllers and replay goldens leave it null.
func attach_short_desk() -> void:
	if short_desk == null:
		short_desk = ShortDesk.new()

func _short_price_for(commodity: String, side: String, explicit_price: int, mkt: StationMarket) -> int:
	if explicit_price > 0:
		return explicit_price
	var comm: String = Transit.normalize_commodity(commodity)
	if mkt != null and docked_at != "":
		var lad: Dictionary = mkt.ladder(docked_at, comm, 1)
		if not lad.is_empty():
			var key: String = "best_bid" if side == "OPEN" else "best_ask"
			var px: float = float(lad.get(key, 0.0))
			if px <= 0.0:
				px = float(lad.get("mid_price", 0.0))
			if px > 0.0:
				return maxi(1, Transit.py_round(px))
	var base_map: Dictionary = Transit.BASE_PRICES.get(docked_at, {})
	if base_map.has(comm):
		return maxi(1, Transit.py_round(float(base_map[comm])))
	return 0

func _short_mark_station_for(pos: Dictionary) -> String:
	var docked_st: String = docked_at.strip_edges().to_lower()
	if docked_st != "" and Transit.STATIONS.has(docked_st):
		return docked_st
	var entry_st: String = str(pos.get("entry_station", "")).strip_edges().to_lower()
	if entry_st != "" and Transit.STATIONS.has(entry_st):
		return entry_st
	var origin_st: String = str(transit.get("origin", "")).strip_edges().to_lower()
	if origin_st != "" and Transit.STATIONS.has(origin_st):
		return origin_st
	return "earth"


func _short_mark_price_for(station: String, commodity: String, w_mods: Array, c_mods: Array) -> int:
	var st: String = station.strip_edges().to_lower()
	var comm: String = commodity.strip_edges().to_upper()
	var base_map: Dictionary = Transit.BASE_PRICES.get(st, {})
	if not base_map.has(comm):
		return 0
	var base: float = float(base_map[comm])
	var price_bps: int = 0
	var ask_price_bps: int = 0
	for mod_group in [w_mods, c_mods]:
		for m in mod_group:
			if m is Dictionary and StationMarket._mod_matches(m, st, comm):
				price_bps += int(m.get("price_bps", 0))
				ask_price_bps += int(m.get("ask_price_bps", 0))
	if price_bps != 0:
		base *= float(maxi(1000, 10000 + price_bps)) / 10000.0
	if ask_price_bps != 0:
		base *= float(maxi(1000, 10000 + ask_price_bps)) / 10000.0
	return maxi(1, Transit.py_round(base))


func _short_auction_active(station: String, commodity: String) -> bool:
	if world == null:
		return false
	var au: Dictionary = world.auction_at(station, get_current_round(), run_seed)
	return not au.is_empty() and str(au.get("commodity", "")).to_upper() == commodity


## Opens a collateralized short position while docked (30% initial margin, <= 50% hold cap).
## Guards against self-insolvency via Chapter11.assess (WOULD_BANKRUPT) while crediting
## locked margin as short_equity_cr, and enforces StationMarket liquidity/audit/auction/Lever rules.
func open_short(commodity: String, qty: int, price: int = -1, mkt: StationMarket = null) -> Dictionary:
	var comm: String = Transit.normalize_commodity(commodity)
	var docked: bool = not is_in_transit() and docked_at != ""
	var over: bool = is_run_over() or pending_bankruptcy
	var desk_probe: ShortDesk = short_desk if short_desk != null else ShortDesk.new()
	var st: String = docked_at.strip_edges().to_lower()
	var pre_check: Dictionary = desk_probe.can_open(comm, qty, 1, docked_at, maxi(cr, 1), cargo_capacity, docked, over)
	if not bool(pre_check["ok"]) and str(pre_check["reason"]) != "INSUFFICIENT_MARGIN":
		pre_check["entry_price"] = price if price > 0 else 0
		pre_check["margin_cr"] = 0
		return pre_check
	if trade_cap_qty() > 0 and qty > audit_units_remaining():
		return {
			"ok": false,
			"reason": "AUDIT_TRADE_CAP",
			"commodity": comm,
			"qty": qty,
			"entry_price": 0,
			"entry_station": st,
			"margin_cr": 0,
			"max_units": ShortDesk.max_short_units(cargo_capacity),
			"remaining_units": desk_probe.remaining_short_capacity(cargo_capacity),
			"cap": trade_cap_qty(),
			"remaining": audit_units_remaining(),
		}
	if _short_auction_active(docked_at, comm):
		return {
			"ok": false,
			"reason": "AUCTION_ACTIVE",
			"commodity": comm,
			"qty": qty,
			"entry_price": 0,
			"entry_station": st,
			"margin_cr": 0,
			"max_units": ShortDesk.max_short_units(cargo_capacity),
			"remaining_units": desk_probe.remaining_short_capacity(cargo_capacity),
		}
	var use_book: bool = mkt != null and price <= 0
	var entry_px: int = 0
	var notional: int = 0
	if use_book:
		var sweep: Dictionary = mkt.sweep_quote(docked_at, comm, "SELL", qty, 0.0)
		var filled: int = int(sweep.get("filled", 0))
		if filled < qty:
			return {
				"ok": false,
				"reason": "INSUFFICIENT_LIQUIDITY",
				"commodity": comm,
				"qty": qty,
				"available_qty": filled,
				"entry_price": 0,
				"entry_station": st,
				"margin_cr": 0,
				"max_units": ShortDesk.max_short_units(cargo_capacity),
				"remaining_units": desk_probe.remaining_short_capacity(cargo_capacity),
			}
		notional = int(sweep.get("cost", 0))
		entry_px = maxi(1, Transit.py_round(float(notional) / float(qty)))
	else:
		entry_px = _short_price_for(comm, "OPEN", price, null)
		notional = maxi(0, entry_px * qty)
	var check: Dictionary = desk_probe.can_open(comm, qty, entry_px, docked_at, cr, cargo_capacity, docked, over)
	if not bool(check["ok"]):
		return check
	var margin: int = int(check["margin_cr"])
	var fee: int = trade_fee(notional)
	if cr < margin + fee:
		check["ok"] = false
		check["reason"] = "INSUFFICIENT_MARGIN"
		check["fee_cr"] = fee
		return check
	var snap: Dictionary = snapshot()
	snap["cr"] = cr - margin - fee
	snap["short_equity_cr"] = int(snap.get("short_equity_cr", 0)) + margin
	if bool(Chapter11.assess(snap, haircut_bps())["insolvent"]):
		check["ok"] = false
		check["reason"] = "WOULD_BANKRUPT"
		check["fee_cr"] = fee
		return check
	if short_desk == null:
		short_desk = desk_probe
	var res: Dictionary = short_desk.open_position(comm, qty, entry_px, docked_at, get_current_round(), cr, cargo_capacity, docked, over)
	if bool(res["ok"]):
		if use_book:
			var fill: Dictionary = mkt.execute(docked_at, comm, "SELL", qty, 0.0)
			res["counterparty"] = str(fill.get("counterparty", ""))
			res["counterparty_id"] = str(fill.get("counterparty_id", ""))
		cr -= int(res["margin_cr"]) + fee
		res["fee_cr"] = fee
		record_audit_trade(qty)
		_track_peak(assess())
		short_opened.emit(res["position"])
	return res


## Covers an open short position at any docked station.
func cover_short(position_id: String, price: int = -1, mkt: StationMarket = null) -> Dictionary:
	var docked: bool = not is_in_transit() and docked_at != ""
	var over: bool = is_run_over() or pending_bankruptcy
	if short_desk == null:
		return {"ok": false, "reason": "NOT_FOUND", "position": {}, "pnl_cr": 0, "settlement_cr": 0, "cr_delta": 0, "shortfall_cr": 0}
	var existing: Dictionary = short_desk.get_position(position_id)
	if existing.is_empty():
		return {"ok": false, "reason": "NOT_FOUND", "position": {}, "pnl_cr": 0, "settlement_cr": 0, "cr_delta": 0, "shortfall_cr": 0}
	if over:
		return {"ok": false, "reason": "RUN_OVER", "position": {}, "pnl_cr": 0, "settlement_cr": 0, "cr_delta": 0, "shortfall_cr": 0}
	if not docked:
		return {"ok": false, "reason": "IN_TRANSIT", "position": {}, "pnl_cr": 0, "settlement_cr": 0, "cr_delta": 0, "shortfall_cr": 0}
	var st: String = docked_at.strip_edges().to_lower()
	if not Transit.STATIONS.has(st):
		return {"ok": false, "reason": "INVALID_STATION", "position": {}, "pnl_cr": 0, "settlement_cr": 0, "cr_delta": 0, "shortfall_cr": 0}
	var comm: String = str(existing["commodity"])
	var qty: int = int(existing["qty"])
	if trade_cap_qty() > 0 and qty > audit_units_remaining():
		return {
			"ok": false,
			"reason": "AUDIT_TRADE_CAP",
			"position": {},
			"pnl_cr": 0,
			"settlement_cr": 0,
			"cr_delta": 0,
			"shortfall_cr": 0,
			"cap": trade_cap_qty(),
			"remaining": audit_units_remaining(),
		}
	if _short_auction_active(docked_at, comm):
		return {"ok": false, "reason": "AUCTION_ACTIVE", "position": {}, "pnl_cr": 0, "settlement_cr": 0, "cr_delta": 0, "shortfall_cr": 0}
	var use_book: bool = mkt != null and price <= 0
	var cover_px: int = 0
	var notional: int = 0
	if use_book:
		var sweep: Dictionary = mkt.sweep_quote(docked_at, comm, "BUY", qty, FUEL_LIMIT_PX)
		var filled: int = int(sweep.get("filled", 0))
		if filled < qty:
			return {
				"ok": false,
				"reason": "INSUFFICIENT_LIQUIDITY",
				"position": {},
				"pnl_cr": 0,
				"settlement_cr": 0,
				"cr_delta": 0,
				"shortfall_cr": 0,
				"available_qty": filled,
				"required_qty": qty,
			}
		notional = int(sweep.get("cost", 0))
		cover_px = maxi(1, Transit.py_round(float(notional) / float(qty)))
	else:
		cover_px = _short_price_for(comm, "COVER", price, null)
		notional = maxi(0, cover_px * qty)
	var fee: int = trade_fee(notional)
	var cr_before: int = cr
	var res: Dictionary = short_desk.cover_position(position_id, docked_at, cover_px, get_current_round(), cr, docked, over)
	if bool(res["ok"]):
		cr += int(res["cr_delta"])
		var fee_paid: int = mini(fee, maxi(0, cr))
		cr -= fee_paid
		var shortfall: int = int(res["shortfall_cr"]) + (fee - fee_paid)
		if shortfall > 0 and doomsday != null:
			doomsday.add_principal(shortfall)
		res["fee_cr"] = fee
		res["shortfall_cr"] = shortfall
		res["cr_delta"] = cr - cr_before
		if use_book:
			var fill: Dictionary = mkt.execute(docked_at, comm, "BUY", qty, FUEL_LIMIT_PX)
			res["counterparty"] = str(fill.get("counterparty", ""))
			res["counterparty_id"] = str(fill.get("counterparty_id", ""))
		record_audit_trade(qty)
		_track_peak(assess())
		reassess()
		short_covered.emit(res["position"], int(res["pnl_cr"]))
	return res


## Advances open short positions by one round (borrow fee + mark-to-market margin call).
func advance_short_desk(round_num: int = -1, mark_prices: Dictionary = {}) -> Dictionary:
	if short_desk == null or not short_desk.has_open() or is_run_over():
		return {"borrow_fee_cr": 0, "fees_paid_cr": 0, "margin_call_cr": 0, "shortfall_cr": 0, "cr_delta": 0, "net_pnl": 0, "liquidated": [], "margin_calls": [], "positions_open": 0}
	var rnd: int = get_current_round() if round_num < 0 else round_num
	var marks: Dictionary = mark_prices
	if marks.is_empty():
		marks = {}
		var w_mods: Array = world_mods()
		var c_mods: Array = crisis_deck.market_mods() if crisis_deck != null else []
		for pos in short_desk.positions:
			var pid: String = str(pos.get("id", ""))
			var comm: String = str(pos.get("commodity", ""))
			var st: String = _short_mark_station_for(pos)
			var mp: int = _short_mark_price_for(st, comm, w_mods, c_mods)
			if mp > 0:
				marks[pid] = mp
	var res: Dictionary = short_desk.advance_round(rnd, marks, cr)
	cr = maxi(0, cr + int(res["cr_delta"]))
	var shortfall: int = int(res["shortfall_cr"])
	if shortfall > 0 and doomsday != null:
		doomsday.add_principal(shortfall)
	_track_peak(assess())
	reassess()
	var liq_count: int = (res["liquidated"] as Array).size()
	var call_amt: int = int(res["margin_call_cr"])
	if call_amt > 0 or liq_count > 0:
		short_margin_call.emit(call_amt, liq_count)
	return res

# --- Delivery Contracts (#216): delegated to RunContracts ---

## Accept a station-to-station delivery contract (offer ID or Dictionary) on this controller (#216).
func accept_contract(contract_or_id) -> Dictionary:
	return RunContracts.accept_contract(self, contract_or_id)

## Fulfill active delivery contracts while docked at `station` (defaults to `docked_at`, #216).
func fulfill_at_station(station: String = "", allow_partial: bool = false) -> Dictionary:
	return RunContracts.fulfill_at_station(self, station, allow_partial)

## Expire overdue active contracts (`deadline_round < round_num`), charging cash first and
## recording any unpaid shortfall against corporate principal debt (#216).
func expire_overdue_contracts(round_num: int = -1) -> Dictionary:
	return RunContracts.expire_overdue_contracts(self, round_num)

## Adopt a policy with the pending pick. The caller resumes the clock (as it does after a
## contract). False when nothing is pending or `id` is not on offer.
func adopt_policy(id: String) -> bool:
	last_policy_takeover_events = []
	if policies == null or not policies.pick(id):
		return false
	var old_threshold: int = Takeover.threshold_for(world, Takeover.PLAYER, self) if world != null else 0
	_refresh_modifiers()
	if world != null:
		var new_threshold: int = Takeover.threshold_for(world, Takeover.PLAYER, self)
		if new_threshold < old_threshold:
			var took_any: bool = false
			for bid in world.ids():
				var bid_str: String = str(bid)
				var bs: BaronState = world.state(bid_str)
				if bs != null and bs.holder == "" and Takeover.shares_of(world, bid_str, Takeover.PLAYER) >= new_threshold:
					var ev: Dictionary = Takeover.take(world, bid_str, Takeover.PLAYER, self)
					last_policy_takeover_events.append(ev)
					policy_takeover.emit(ev)
					took_any = true
			if took_any and rescue != null and has_monopoly():
				sync_rent_bonus()
	policy_adopted.emit(id)
	return true

## The first baron takeover (Takeover.take) grants the corp's one takeover pick.
func grant_takeover_policy() -> void:
	if policies != null and policies.on_takeover():
		policy_pending.emit(policies.pending())

## File for Chapter 11. Valid only when pending or currently insolvent (and the
## run has not collapsed); otherwise returns {} and changes nothing. Filing is
## NOT a game over: the corp fails and a new one is founded in place on this
## controller. Debt is wiped and liquid assets forfeited (Chapter11.file), the
## fresh-start stake (with fresh_start_cr perks) and a new corp_seed() apply, perks
## are re-derived from the profile unless the caller passed explicit modifiers (the
## world seed run_seed never changes), Severance is banked once for the failed corp,
## and corp_ended(summary) fires. The Sol world and its doomsday clock keep running
## (never reset); the sim clock is left paused for the caller to resume.
func file_bankruptcy() -> Dictionary:
	if is_run_over():
		return {}
	if not pending_bankruptcy and not bool(assess()["insolvent"]):
		return {}
	# Measure peak and loss BEFORE filing: Chapter11.file wipes the live clock's
	# debt in place, which would make the failed corp look solvent.
	_track_peak(assess())
	var lost := _lost_snapshot()
	var result := Chapter11.file(snapshot(), profile, run_seed, haircut_bps())
	var new_run: Dictionary = result["new_run"]
	profile = result["profile"]
	var report: Dictionary = result["report"]
	# Bank for the failed corp (peak already measured), using the new profile.
	_bank_corp("bankruptcy", lost, 1, corp_seed(corp_number + 1))
	# Found the new corp in place.
	corp_number += 1
	_corp_start_tick = sim_clock.total_ticks
	insolvent_ticks = 0
	audit_units_traded = 0
	sovereign_severance_award = 0
	if rescue == null:
		sovereign = null
	customs_waiver_used = false
	treasury_waiver_used = false
	if not _modifiers_explicit:
		apply_modifiers(_derive_modifiers(profile))
	# The new corp's stake still reads the policies the failed corp held (Pre-Packaged
	# Reorganization); they are rescinded right after (#160 section 7).
	cr = fresh_start_cr()
	if policies != null:
		var held: bool = not policies.picks.is_empty()
		policies.reset_for_new_corp()
		if held:
			_refresh_modifiers()
	if contracts != null:
		contracts.reset_for_new_corp()
	if short_desk != null and short_desk.has_any():
		if short_desk.has_open():
			report["forfeited"]["shorts"] = short_desk.open_positions()
		short_desk.reset_for_new_corp()
	if upgrades != null:
		var old_bonus: int = upgrades.cargo_bonus()
		upgrades.reset_for_new_corp()
		cargo_capacity = maxi(1, cargo_capacity - old_bonus)
	cargo = (new_run["cargo"] as Dictionary).duplicate(true)
	ships = (new_run["ships"] as Array).duplicate(true)
	if hull_id != DEFAULT_HULL_ID:
		apply_hull(hull_id)
	transit = {}
	if not (docked_at in Transit.STATIONS):
		docked_at = Transit.STATIONS[0]
	pending_bankruptcy = false
	_monopoly_signalled = false
	sim_clock.accumulator = 0.0
	sim_clock.pause()
	peak_net_worth = 0
	_track_peak(assess())
	report["next_seed"] = corp_seed()
	# The failed corp's baron obligations end with it (Epic 3 task 4): a dead
	# corp's open contract must not fine the new one.
	if world != null:
		world.cancel_contracts()
		world.cancel_auctions()  # so are its queued call-auction orders
		Levers.cancel_all(world)  # and its corners and open credit lines
		world.forget_corp(self)  # and the barons' grudges, bounties and live retaliations (task 11)
		# Takeover core (task 7): the failed corp's holdings revert to NPC control.
		report["forfeited_barons"] = world.forfeit_holdings()
	# The Rescue Project keeps its progress (Q5 a) but its rent bonus ended with the holdings.
	sync_rent_bonus()
	bankruptcy_filed.emit(report)
	return report

## Modifiers for a profile's owned perks; {} when it owns none.
static func _derive_modifiers(p: MetaProfile) -> Dictionary:
	if p.unlocks.is_empty():
		return {}
	return Parachutes.load().modifiers(p)

## Returns current simulation round derived from total_ticks and ticks_per_round.
func get_current_round() -> int:
	if ticks_per_round <= 0:
		return 0
	return int(sim_clock.total_ticks / ticks_per_round)

## Returns fractional progress [0.0, 1.0) through the current simulation round.
func get_round_progress() -> float:
	if ticks_per_round <= 0:
		return 0.0
	return float(sim_clock.total_ticks % ticks_per_round) / float(ticks_per_round)

# --- Serialization (delegated to RunSerializer, #261) ---

func to_dict() -> Dictionary:
	return RunSerializer.to_dict(self)

static func from_dict(d: Dictionary) -> RunController:
	var rc: RunController = RunSerializer.from_dict(d)
	var raw_t = d.get("transit", null)
	if rc.transit.is_empty():
		var recovered: Dictionary = _sanitise_transit(raw_t, rc.ticks_per_round)
		if not recovered.is_empty():
			rc.transit = recovered
			rc.docked_at = ""
	elif raw_t is Dictionary:
		var max_delay: int = Hazards.DELAY_ROUNDS[1] + Piracy.FIGHT_DELAY[1]
		var raw_delay: int = clampi(int((raw_t as Dictionary).get("delay_rounds", 0)), 0, max_delay)
		if raw_delay > int(rc.transit.get("delay_rounds", 0)):
			rc.transit["delay_rounds"] = raw_delay
	return rc

## Known commodities only, positive integer quantities, total within capacity.
static func _sanitise_cargo(raw, capacity: int) -> Dictionary:
	return RunSerializer.sanitise_cargo(raw, capacity)

## Keeps only known stats with integer add / mul_bps; anything else is dropped.
static func _sanitise_modifiers(raw) -> Dictionary:
	return RunSerializer.sanitise_modifiers(raw)

func _on_sub_ticked(total: int) -> void:
	if is_run_over():
		return
	# The Stabiliser Field (#32 design 5.1): a finished phase lets only some ticks count against
	# the clock. No project means every tick counts, so a run without one is untouched.
	var field_active: bool = rescue != null and (world == null or has_monopoly())
	if not field_active or rescue.counts_tick(total):
		doomsday.step_ticks(1)
	if is_run_over():
		return
	if sovereign != null and sovereign.is_active():
		if sovereign.step_tick():
			_on_sovereign_nationalized()
			if is_run_over():
				return
	if not transit.is_empty() and total >= int(transit["arrive_tick"]):
		_arrive()
	if ticks_per_round > 0 and total > 0 and (total % ticks_per_round) == 0:
		var round_num: int = int(total / ticks_per_round)
		audit_units_traded = 0
		if policies != null and policies.on_round(round_num) > 0:
			policy_pending.emit(policies.pending())
		if contracts != null:
			if contracts.has_any():
				expire_overdue_contracts(round_num)
			if contracts.auto_post_offers:
				contracts.post_round_offers(round_num, run_seed)
				contracts.post_flash_offers(round_num, run_seed)
		if short_desk != null and short_desk.has_open():
			advance_short_desk(round_num)
		if ships.size() > 1:
			_tick_auto_shuttles(round_num)
		if crisis_deck != null:
			_advance_crisis_deck(round_num)
		round_advanced.emit(round_num)
		if DemoMode.is_round_limit_reached(round_num):
			_on_demo_limit_reached()

## Once per round, before round_advanced: expire / draw crises, then charge any
## margin call owed by collapses that were already live.
func _on_demo_limit_reached() -> void:
	if is_run_over():
		return
	sim_clock.pause()
	end_run("demo_limit")


## --- Secret Final Boss: Sol Government Nationalization & Sovereign Buyout (#33): delegated to RunSovereign ---

func _trigger_sovereign_decree() -> void:
	RunSovereign.trigger_decree(self)

func _on_sovereign_nationalized() -> void:
	RunSovereign.on_nationalized(self)

func is_nationalized() -> bool:
	return RunSovereign.is_nationalized(self)

func is_sovereign_buyout() -> bool:
	return RunSovereign.is_sovereign_buyout(self)

func _has_sovereign_perk(unlock_ids: Array[String], policy_ids: Array[String]) -> bool:
	return RunSovereign.has_sovereign_perk(self, unlock_ids, policy_ids)

func has_regulatory_perk() -> bool:
	return RunSovereign.has_regulatory_perk(self)

func has_debt_leverage() -> bool:
	return RunSovereign.has_debt_leverage(self)

func has_buyout_perk() -> bool:
	return RunSovereign.has_buyout_perk(self)

func resolve_sovereign_bribe() -> bool:
	return RunSovereign.resolve_bribe(self)

## Total corporate debt (principal + accrued burn + accrued interest) evaluated for Debt Choke (#252).
func sovereign_debt_choke_debt() -> int:
	return RunSovereign.debt_choke_debt(self)

## True when sovereign Debt Choke is eligible on total corporate debt and will not cause Chapter 11.
func can_sovereign_debt_choke() -> bool:
	return RunSovereign.can_debt_choke(self)

func resolve_sovereign_debt_choke() -> bool:
	return RunSovereign.resolve_debt_choke(self)

func resolve_sovereign_privatize() -> bool:
	return RunSovereign.resolve_privatize(self)

func finish_sovereign_buyout() -> int:
	return RunSovereign.finish_buyout(self)

func _advance_crisis_deck(round_num: int) -> void:
	crisis_deck.advance_round(round_num, int(doomsday.stage), net_worth())
	var bps: int = crisis_deck.last_margin_call_bps
	if bps > 0:
		var value: int = 0
		for c in cargo:
			value += Piracy.cargo_value(str(c), int(cargo[c]))
		var drain: int = mini(cr, value * bps / 10000)
		if rescue != null and rescue.is_open():
			# Ryan's rule (#32 design 8): a random margin call may not by itself tip the corp into
			# Chapter 11 (which forfeits the barons) while the project is open. Same shape as
			# Barons.penalize(.., "random"): clamp to liquidation value less debt.
			var a: Dictionary = assess()
			drain = mini(drain, maxi(0, int(a["liquidation_value"]) - int(a["total_debt"])))
		if drain > 0:
			cr -= drain
			margin_call_applied.emit(drain)

func _interrupt_check() -> bool:
	if is_run_over():
		return true
	var trip := doomsday.should_auto_pause()
	# An unacknowledged crisis stops the clock on the sub-tick it was drawn.
	if crisis_deck != null and crisis_deck.has_pending_ack():
		trip = true
	# Likewise an unanswered baron contract offer (Epic 3 task 4).
	if world != null and world.has_pending_offer():
		trip = true
	# A granted policy pick stops the clock on the sub-tick it landed (#160 section 9), through
	# the same serialized auto-pause as every modal.
	if policies != null and policies.pending() > 0:
		trip = true
	if not pending_bankruptcy:
		var a := assess()
		_track_peak(a)
		if Chapter11.AUTO_FILE and bool(a["insolvent"]):
			# Deferred Audit: tolerate bankruptcy_grace_ticks() ticks of continued
			# insolvency before filing. Zero grace files on the first insolvent tick.
			if insolvent_ticks >= bankruptcy_grace_ticks():
				pending_bankruptcy = true
				bankruptcy_pending.emit(a)
				trip = true
			else:
				insolvent_ticks += 1
		else:
			insolvent_ticks = 0
	return trip

func _on_stage_changed(old_stage: int, new_stage: int) -> void:
	stage_changed.emit(old_stage, new_stage)

func _on_collapsed() -> void:
	if _banked_corp != corp_number:
		_track_peak(assess())
		_bank_corp("collapse", _lost_snapshot(), 0, Chapter11.next_seed_for(run_seed, profile.bankruptcies_filed))
	run_collapsed.emit()
