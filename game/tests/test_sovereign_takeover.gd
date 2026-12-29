extends RefCounted
## Direct unit tests for RunSovereign module extraction and RunController delegation parity (#280).

const SEED: int = 280


func _monopoly_rc(cr: int = 100000, debt: int = 0) -> RunController:
	var clock := DoomsdayClock.new(360000, 0, 0, 0)
	var rc := RunController.new(null, SEED, clock, {}, 10)
	rc.attach_sovereign()
	rc.world = Barons.for_new_run()
	for id in rc.world.ids():
		Takeover.take(rc.world, id, Takeover.PLAYER, rc)
	rc.cr = cr
	rc.doomsday.clear_debt()
	if debt > 0:
		rc.doomsday.add_principal(debt)
	return rc


func test_run_sovereign_decree_and_nationalized_flow() -> String:
	var rc := _monopoly_rc(60000, 0)
	var issued: Array = []
	var nat: Array = []
	rc.sovereign_decree_issued.connect(func(d: Dictionary): issued.append(d))
	rc.sovereign_nationalized.connect(func(): nat.append(true))

	RunSovereign.trigger_decree(rc)
	# Idempotent second call must not emit twice or overwrite sovereign.
	RunSovereign.trigger_decree(rc)
	if rc.sovereign == null or not rc.sovereign.is_active() or issued.size() != 1:
		return "trigger_decree failed or not idempotent: issued=%d" % issued.size()
	if RunSovereign.is_nationalized(rc) or rc.is_nationalized():
		return "should not be nationalized before expiry"

	RunSovereign.on_nationalized(rc)
	# Idempotent once run is over.
	RunSovereign.on_nationalized(rc)
	if not RunSovereign.is_nationalized(rc) or not rc.is_nationalized():
		return "expected nationalized state parity"
	if not rc.is_run_over() or not rc.sim_clock.paused or nat.size() != 1:
		return "nationalization did not pause/end/signal once: nat=%d" % nat.size()
	return "ok"


func test_run_sovereign_perk_checks_and_bribe_delegation() -> String:
	var rc := _monopoly_rc(50000, 0)
	rc.policies = PolicyState.new()
	if RunSovereign.has_regulatory_perk(rc) or RunSovereign.has_debt_leverage(rc) or RunSovereign.has_buyout_perk(rc):
		return "expected all sovereign perks false initially"

	rc.profile.add_patent("corrupt_regulator")
	if not RunSovereign.has_regulatory_perk(rc) or rc.has_regulatory_perk() != RunSovereign.has_regulatory_perk(rc):
		return "corrupt_regulator patent must enable regulatory perk via RunSovereign"

	rc.policies.picks.append("lbo_framework")
	if not RunSovereign.has_debt_leverage(rc) or not RunSovereign.has_buyout_perk(rc):
		return "lbo_framework policy must enable debt leverage and buyout perk"

	RunSovereign.trigger_decree(rc)
	var resolved: Array = []
	rc.sovereign_resolved.connect(func(m: String, a: int): resolved.append([m, a]))
	var expected_cost: int = rc.sovereign.get_bribe_cost(true)
	if not RunSovereign.resolve_bribe(rc):
		return "RunSovereign.resolve_bribe failed"
	if rc.cr != 50000 - expected_cost or rc.sovereign.status != SovereignTakeover.STATUS_BRIBED:
		return "bribe state mismatch: cr=%d status=%s" % [rc.cr, rc.sovereign.status]
	if resolved.size() != 1 or str(resolved[0][0]) != SovereignTakeover.STATUS_BRIBED or rc.sovereign_severance_award != int(resolved[0][1]):
		return "bribe signal/award mismatch: %s" % str(resolved)
	return "ok"


func test_run_sovereign_debt_choke_and_buyout_parity() -> String:
	var rc := _monopoly_rc(60000, 15000)
	rc.doomsday.accrued_burn = 15000
	rc.doomsday.accrued_interest = 5000
	rc.doomsday._compounding_base = 20000
	RunSovereign.trigger_decree(rc)

	if RunSovereign.debt_choke_debt(rc) != 35000 or rc.sovereign_debt_choke_debt() != 35000:
		return "debt_choke_debt mismatch: %d" % RunSovereign.debt_choke_debt(rc)
	if not RunSovereign.can_debt_choke(rc) or not rc.can_sovereign_debt_choke():
		return "can_debt_choke should be true at 35k total debt"
	if not RunSovereign.resolve_debt_choke(rc):
		return "RunSovereign.resolve_debt_choke failed"
	if rc.doomsday.get_total_debt() != 0 or rc.sovereign.status != SovereignTakeover.STATUS_DEBT_CHOKED:
		return "debt choke did not clear 35k debt: total=%d status=%s" % [rc.doomsday.get_total_debt(), rc.sovereign.status]

	# Privatize + finish_buyout flow via RunSovereign.
	var rc2 := _monopoly_rc(120000, 0)
	rc2.open_rescue()
	if not RunSovereign.resolve_privatize(rc2):
		return "RunSovereign.resolve_privatize failed"
	if rc2.sovereign.status != SovereignTakeover.STATUS_PRIVATIZED:
		return "expected STATUS_PRIVATIZED"
	var award: int = RunSovereign.finish_buyout(rc2)
	if award <= 0 or not RunSovereign.is_sovereign_buyout(rc2) or not rc2.is_sovereign_buyout():
		return "finish_buyout failed: award=%d buyout=%s" % [award, str(rc2.is_sovereign_buyout())]
	if RunSovereign.finish_buyout(rc2) != 0:
		return "finish_buyout must return 0 once run is already over"
	return "ok"
