class_name RunPersistence
extends RefCounted
## Run lifecycle, seed generation, and profile/run autosave persistence extracted
## from MainScene (#35, #280).
##
## Holds no reference to MainScene so there are no RefCounted cycles; MainScene
## owns one instance and delegates via thin wrappers and aliased properties.

## Fixed seed for tests and replays: start_new_run() with no argument uses it, so
## headless callers stay deterministic. A real new game does NOT: _ready() asks
## initial_run_seed() instead (D10).
const DEFAULT_RUN_SEED: int = 84
## Environment override for the first run's seed (reproducible manual play).
const RUN_SEED_ENV: String = "AGORA_RUN_SEED"

## Persistence (#35). Null until enable_persistence(); headless runs (tests,
## smoke) never enable it, so they never touch the real user:// directory.
var save_store: SaveStore = null
## The marble bags backing bad-luck protection; saved and restored with the run.
var bags: Bags = null
var loaded_profile: MetaProfile = null
var saved_profile_dict: Dictionary = {}
## Selected post-win Ascension Mandate for new runs (#283). Empty = none.
var selected_mandate: String = ""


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


## Creates a fresh RunController and bags, resetting the loop's market when present.
## Attaches a seeded macro regime for eligible post-Run-1 runs (`rescues_completed > 0`)
## so Run-1 deterministic/golden callers stay untouched, and applies an unlocked mandate
## when provided via `p_mandate` or `selected_mandate`.
func start_new_run(loop: M0Loop, p_seed: int = DEFAULT_RUN_SEED, p_mandate: String = "") -> RunController:
	var rc := RunController.new(loaded_profile, p_seed)
	rc.world = Barons.for_new_run()  # Epic 3: the sector barons make the books
	rc.attach_policies()  # #160: run-only corporate policies (rounds 20/50/80 and the first takeover)
	rc.attach_sovereign()  # #33: Secret Final Boss (Sol Government nationalization decree)
	rc.attach_contracts(true)  # #216/#259: station delivery contracts with auto-posted offers
	if loaded_profile != null and loaded_profile.rescues_completed > 0:
		rc.attach_macro_regime()
	var want_mandate: String = p_mandate.strip_edges().to_lower()
	if want_mandate == "":
		want_mandate = selected_mandate.strip_edges().to_lower()
	if want_mandate != "" and Commission.mandates_unlocked(loaded_profile):
		rc.apply_mandate(want_mandate)
	bags = Bags.new("m0", null, p_seed)
	if loop != null:
		loop.set_market(StationMarket.new())
	return rc


## Turns on autosave (each round advance, profile changes, quit) and loads the
## persisted MetaProfile so the next new run starts with its perks.
func enable_persistence(
	store: SaveStore,
	loop: M0Loop,
	load_settings_cb: Callable,
	on_round_cb: Callable,
	on_action_cb: Callable,
	enable_onboarding_cb: Callable
) -> void:
	save_store = store
	store.cloud = SteamService.shared()
	SteamService.shared().attach_store(store)
	if load_settings_cb.is_valid():
		load_settings_cb.call()
	loaded_profile = store.load_profile()
	if loaded_profile != null:
		saved_profile_dict = loaded_profile.to_dict()
	if loop != null and not loop.round_completed.is_connected(on_round_cb):
		loop.round_completed.connect(on_round_cb)
		loop.action_handled.connect(on_action_cb)
	if enable_onboarding_cb.is_valid():
		enable_onboarding_cb.call()


## Loads and prepares a saved run from the run slot. Returns {"ok": false} when
## persistence is off or the slot is missing, corrupt, or from an unsupported
## schema version; otherwise {"ok": true, "controller": rc, "market": market}.
func continue_saved_run() -> Dictionary:
	if save_store == null or not save_store.has_run():
		return {"ok": false}
	var r: Dictionary = save_store.load_run()
	if not bool(r["ok"]):
		push_warning("run save ignored: %s" % str(r["error"]))
		return {"ok": false}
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
	if loaded_profile != null:
		rc.profile = loaded_profile
	rc._refresh_modifiers()
	rc._apply_commission()
	if rc.doomsday != null:
		rc.doomsday.stage = rc.doomsday._compute_stage(rc.doomsday.ticks_remaining, rc.doomsday.total_ticks)
	bags = r["bags"]
	return {"ok": true, "controller": rc, "market": r["market"]}


## Writes the profile and the run slot. Returns true when both writes succeeded.
func save_all(controller: RunController, loop: M0Loop) -> bool:
	if save_store == null or controller == null:
		return false
	if bags == null:
		bags = Bags.new("m0", null, controller.run_seed)
	var ok: bool = save_profile(controller)
	if save_store.save_run(controller, loop.market, bags) != OK:
		push_warning("run autosave failed")
		ok = false
	return ok


func save_profile(controller: RunController) -> bool:
	if save_store == null or controller == null:
		return false
	var err: Error = save_store.save_profile(controller.profile)
	if err != OK:
		push_warning("profile save failed: error %d" % err)
		return false
	saved_profile_dict = controller.profile.to_dict()
	return true


func on_round_completed(controller: RunController, loop: M0Loop, _round_num: int) -> void:
	save_all(controller, loop)


## Perks are bought while the run is over; persist the profile as soon as it changes.
## The run slot embeds a profile copy too, so refresh it in the same step (D3):
## a crash before the next round autosave must not leave a stale embedded profile.
## Returns true when the locale setting changed and the caller should persist settings.
func on_action_handled(controller: RunController, loop: M0Loop, settings: AccessibilitySettings, _action: String) -> bool:
	var locale_changed: bool = false
	# The language action cycles Loc directly: keep the saved setting in step.
	if settings != null and settings.locale != Loc.current():
		settings.locale = Loc.current()
		locale_changed = true
	if controller != null and controller.profile.to_dict() != saved_profile_dict:
		save_all(controller, loop)
	return locale_changed
