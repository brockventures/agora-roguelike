class_name TestPiracy
extends RefCounted
## Tests for Piracy and PiracyDesk ported from agora/piracy.py.

func test_parse_piracy() -> String:
	if Piracy.parse_piracy(null) != null:
		return "expected null for null input"
	if Piracy.parse_piracy(false) != null:
		return "expected null for false input"
	if Piracy.parse_piracy("0") != null:
		return "expected null for '0'"
	if Piracy.parse_piracy("off") != null:
		return "expected null for 'off'"
	if Piracy.parse_piracy("false") != null:
		return "expected null for 'false'"

	var p_true = Piracy.parse_piracy(true)
	if p_true == null or p_true[0] != 0.15 or p_true[1] != 0.04:
		return "expected default [0.15, 0.04] for true, got %s" % [var_to_str(p_true)]

	var p_def = Piracy.parse_piracy("1")
	if p_def == null or p_def[0] != 0.15 or p_def[1] != 0.04:
		return "expected default [0.15, 0.04] for '1', got %s" % [var_to_str(p_def)]

	var p_str = Piracy.parse_piracy("0.15,0.04")
	if p_str == null or absf(p_str[0] - 0.15) > 1e-6 or absf(p_str[1] - 0.04) > 1e-6:
		return "expected [0.15, 0.04] for '0.15,0.04', got %s" % [var_to_str(p_str)]

	var p_dict = Piracy.parse_piracy({"belt": 0.20, "inner": 0.05})
	if p_dict == null or absf(p_dict[0] - 0.20) > 1e-6 or absf(p_dict[1] - 0.05) > 1e-6:
		return "expected [0.20, 0.05] for dict input, got %s" % [var_to_str(p_dict)]

	# Zero odds return null
	if Piracy.parse_piracy([0, 0]) != null:
		return "expected null for [0, 0]"
	if Piracy.parse_piracy("0.0, 0.0") != null:
		return "expected null for '0.0, 0.0'"

	# Partly bad inputs return null matching Python ValueError handling
	if Piracy.parse_piracy("0.15,abc") != null:
		return "expected null for '0.15,abc'"
	if Piracy.parse_piracy({"belt": "x", "inner": 0.04}) != null:
		return "expected null for invalid belt in dict"
	if Piracy.parse_piracy([0.15, "bad"]) != null:
		return "expected null for invalid element in array"

	return "ok"

func test_cargo_value_and_escort_fee() -> String:
	# REF_PRICE: FRAG: 15.0, ORE: 19.25, FOOD: 19.3, FUEL: 16.0, MACHINERY: 21.2
	if Piracy.cargo_value("FRAG", 1000) != 15000:
		return "expected 15000 for 1000 FRAG, got %d" % Piracy.cargo_value("FRAG", 1000)
	if Piracy.cargo_value("ORE", 500) != 9625:
		return "expected 9625 for 500 ORE, got %d" % Piracy.cargo_value("ORE", 500)
	if Piracy.cargo_value("FOOD", 100) != 1930:
		return "expected 1930 for 100 FOOD, got %d" % Piracy.cargo_value("FOOD", 100)
	if Piracy.cargo_value("MACHINERY", 100) != 2120:
		return "expected 2120 for 100 MACHINERY, got %d" % Piracy.cargo_value("MACHINERY", 100)
	if Piracy.cargo_value("FUEL", 100) != 1600:
		return "expected 1600 for 100 FUEL, got %d" % Piracy.cargo_value("FUEL", 100)

	# Escort fee is 4% of cargo value
	if Piracy.escort_fee("FRAG", 1000) != 600:
		return "expected 600 CR escort fee for 1000 FRAG, got %d" % Piracy.escort_fee("FRAG", 1000)

	return "ok"

func test_raid_key_formatting() -> String:
	var c := {
		"tolled": true,
		"hot": false,
		"value_mult": 1.5,
		"privateers": false,
		"armor_tier": 0,
		"stealth_tier": 0,
		"salvage_surge": false,
		"escort": false,
	}
	var k := Piracy.raid_key("amos/1", c)
	if k != "amos/1|belt|cool|v1.5|free|a0|s0|bare":
		return "expected 'amos/1|belt|cool|v1.5|free|a0|s0|bare', got '%s'" % k

	var c_escort := c.duplicate()
	c_escort["escort"] = true
	c_escort["hot"] = true
	var k_escort := Piracy.raid_key("vessel-9", c_escort)
	if k_escort != "vessel-9|belt|hot|v1.5|free|a0|s0|escort":
		return "expected 'vessel-9|belt|hot|v1.5|free|a0|s0|escort', got '%s'" % k_escort

	return "ok"

func test_chance_calculation_and_escort_cut() -> String:
	var desk := Piracy.new([0.15, 0.04], null, null, 7)
	# Pin the hot station to ceres so the odds do not depend on which station the
	# seed happens to make hot (the x2 hot multiplier is part of the expected numbers).
	var c_belt := desk.chance("amos", "ceres", "mars", true, "FRAG", 1000, false, 1, null, false, 1.0, 0, 1.0, 0, false, "ceres")
	if absf(c_belt["base"] - 0.15) > 1e-6:
		return "expected base 0.15 for tolled route, got %f" % c_belt["base"]
	if absf(c_belt["value_mult"] - 1.5) > 1e-6:
		return "expected value_mult 1.5 for 15,000 CR cargo, got %f" % c_belt["value_mult"]

	# Escorted trip cuts odds by 75%
	var c_esc := desk.chance("amos", "ceres", "mars", true, "FRAG", 1000, true, 1, null, false, 1.0, 0, 1.0, 0, false, "ceres")
	if absf(c_esc["odds"] - roundf(c_belt["odds"] * (1.0 - Piracy.ESCORT_CUT) * 10000.0) / 10000.0) > 1e-4:
		return "escort should cut odds by 75%%, unescorted=%f, escorted=%f" % [c_belt["odds"], c_esc["odds"]]

	return "ok"

func test_departure_roll_and_demand_creation() -> String:
	# Certain raid odds
	var desk := Piracy.new([1.0, 1.0], null, null, 42)
	var r = desk.roll_departure("tx-1", "amos", "ceres", "mars", true, "FRAG", 1000, false, 1)
	if r == null or not r["raided"]:
		return "expected transit to be raided under 100% odds"

	var demand: Dictionary = r["demand"]
	if demand["status"] != "pending":
		return "expected demand status to be 'pending', got '%s'" % demand["status"]
	# Ransom is 15% of 15,000 CR cargo value = 2250 CR
	if demand["ransom"] != 2250:
		return "expected ransom 2250 CR, got %d" % demand["ransom"]
	# Surrender is 25% of 1000 units = 250 units
	if demand["surrender_qty"] != 250:
		return "expected surrender_qty 250, got %d" % demand["surrender_qty"]

	return "ok"

func test_respond_pay_choice() -> String:
	var desk := Piracy.new([1.0, 1.0], null, null, 10)
	desk.roll_departure("tx-pay", "amos", "ceres", "mars", true, "FRAG", 1000, false, 1)

	# Reject when short on credits
	var r_short := desk.respond("amos", "tx-pay", "pay", 100)
	if r_short["kind"] != "reject" or r_short["payload"]["reason"] != "insufficient_credits":
		return "expected insufficient_credits reject when credits < ransom"

	# Success with sufficient credits
	var r_ok := desk.respond("amos", "tx-pay", "pay", 5000)
	if r_ok["kind"] != "piracy_respond_ok":
		return "expected piracy_respond_ok"
	var p: Dictionary = r_ok["payload"]
	if p["status"] != "paid" or p["cr_taken"] != 2250:
		return "expected status 'paid' and cr_taken 2250"

	# Already resolved reject
	var r_again := desk.respond("amos", "tx-pay", "pay", 5000)
	if r_again["kind"] != "reject" or r_again["payload"]["reason"] != "already_resolved":
		return "expected already_resolved reject on duplicate response"

	return "ok"

func test_respond_surrender_choice() -> String:
	var desk := Piracy.new([1.0, 1.0], null, null, 20)
	desk.roll_departure("tx-surr", "amos", "ceres", "mars", true, "FRAG", 1000, false, 1)

	var r := desk.respond("amos", "tx-surr", "surrender")
	if r["kind"] != "piracy_respond_ok":
		return "expected piracy_respond_ok"
	var p: Dictionary = r["payload"]
	if p["status"] != "surrendered" or p["qty_taken"] != 250:
		return "expected status 'surrendered' and qty_taken 250"
	if p["fenced_at"] != "ceres":
		return "expected fenced_at 'ceres', got '%s'" % str(p["fenced_at"])

	return "ok"

func test_respond_fight_choice_escape_and_loss() -> String:
	var desk := Piracy.new([1.0, 1.0], null, null, 30)

	# Case 1: Escaped
	desk.roll_departure("tx-fight-1", "amos", "ceres", "mars", true, "FRAG", 1000, false, 1)
	desk.bags.force("escape", true)
	var r_esc := desk.respond("amos", "tx-fight-1", "fight")
	var p_esc: Dictionary = r_esc["payload"]
	if p_esc["status"] != "escaped" or p_esc["qty_taken"] != 0 or p_esc["delay"] != 0:
		return "expected escaped fight to have 0 lost and 0 delay"

	# Case 2: Lost fight
	desk.roll_departure("tx-fight-2", "amos", "ceres", "mars", true, "FRAG", 1000, false, 1)
	desk.bags.force("escape", false)
	var r_lost := desk.respond("amos", "tx-fight-2", "fight")
	var p_lost: Dictionary = r_lost["payload"]
	if p_lost["status"] != "lost":
		return "expected lost fight status, got '%s'" % p_lost["status"]
	# 50% cargo loss = 500 units
	if p_lost["qty_taken"] != 500:
		return "expected 500 units lost in fight, got %d" % p_lost["qty_taken"]
	if p_lost["delay"] < 1 or p_lost["delay"] > 2:
		return "expected fight delay in [1, 2], got %d" % p_lost["delay"]

	return "ok"

func test_privateers_hire_and_records_intact_across_reset() -> String:
	var desk := Piracy.new([0.15, 0.04], null, null, 50)

	# Cannot target self
	var r_self := desk.hire("amos", "amos", 1)
	if r_self["kind"] != "reject" or r_self["payload"]["reason"] != "invalid_target":
		return "expected invalid_target for self-targeting"

	# Successful hire
	var r_hire := desk.hire("amos", "marvin", 1, 1000)
	if r_hire["kind"] != "privateer_hire_ok":
		return "expected privateer_hire_ok, got %s" % [var_to_str(r_hire)]

	var c = desk.active_contract("marvin", 5)
	if c == null or c["sponsor"] != "amos":
		return "expected active contract for amos against marvin"

	# One contract at a time
	var r_dup := desk.hire("amos", "zero", 1, 1000)
	if r_dup["kind"] != "reject" or r_dup["payload"]["reason"] != "contract_active":
		return "expected contract_active reject on second contract"

	# Reset leaves records and contracts intact matching Python referee
	desk.reset(999)
	var c_after = desk.active_contract("marvin", 5)
	if c_after == null or c_after["sponsor"] != "amos":
		return "reset() must leave active contracts intact"

	return "ok"

func test_fight_escape_draws_from_raided_vessel_id() -> String:
	var desk := Piracy.new([1.0, 1.0], null, null, 77)
	# Raiding amos/2
	var r = desk.roll_departure("tx-ship2", "amos", "ceres", "mars", true, "FRAG", 1000, false, 1, "amos/2")
	if r == null or not r["raided"]:
		return "expected raid on 100% odds"
	if r["demand"]["vessel_id"] != "amos/2":
		return "expected demand vessel_id 'amos/2', got '%s'" % str(r["demand"]["vessel_id"])

	# Fight choice: should draw from amos/2's bag (not forced, so stats are tracked)
	var resp := desk.respond("amos", "tx-ship2", "fight")
	if resp["kind"] != "piracy_respond_ok":
		return "expected piracy_respond_ok"

	var stats_ship2 = desk.bags.stats("escape", "amos/2")
	if stats_ship2["draws"] != 1:
		return "expected 1 draw from amos/2 escape bag, got %d" % stats_ship2["draws"]

	var stats_ship1 = desk.bags.stats("escape", "amos/1")
	if stats_ship1["draws"] != 0:
		return "expected 0 draws from amos/1 escape bag (cross-ship bleed!), got %d" % stats_ship1["draws"]

	return "ok"

func test_fight_loss_base_uses_total_hold_qty_not_manifest_qty() -> String:
	var desk := Piracy.new([1.0, 1.0], null, null, 88)
	# Manifest is 40 units, hold has 100 units
	desk.roll_departure("tx-loss-base", "amos", "ceres", "mars", true, "FRAG", 40, false, 1, "amos/1", null, 100)
	desk.bags.force("escape", false)

	var resp := desk.respond("amos", "tx-loss-base", "fight")
	if resp["kind"] != "piracy_respond_ok":
		return "expected piracy_respond_ok"
	var p: Dictionary = resp["payload"]
	if p["status"] != "lost":
		return "expected lost fight status"
	# 50% of 100 total hold units = 50 units (not 50% of 40 manifest units = 20)
	if p["qty_taken"] != 50:
		return "expected 50 units lost from total hold qty, got %d" % p["qty_taken"]

	return "ok"


func test_fight_mixed_cargo_exploit_uses_total_hold_qty() -> String:
	var desk := Piracy.new([1.0, 1.0], null, null, 277)
	# 1 MACHINERY (manifest_qty=1) + 99 ORE -> total cargo_qty=100; Fight loss must quote & take 50, not 0.
	var hold_val: int = Piracy.cargo_value("MACHINERY", 1) + Piracy.cargo_value("ORE", 99)
	desk.roll_departure("tx-mixed", "player", "mars", "ceres", true, "MACHINERY", 1, false, 1, "player/1", hold_val, 100)
	var opts: Dictionary = desk.resolution_options("tx-mixed", 10000)
	if int(opts["choices"]["fight"]["loss_qty"]) != 50:
		return "expected quoted fight loss_qty 50 for mixed 1+99 cargo, got %d" % int(opts["choices"]["fight"]["loss_qty"])
	desk.bags.force("escape", false)
	var resp: Dictionary = desk.respond("player", "tx-mixed", "fight")
	if resp["kind"] != "piracy_respond_ok":
		return "expected piracy_respond_ok"
	var p: Dictionary = resp["payload"]
	if p["status"] != "lost" or int(p["qty_taken"]) != 50:
		return "expected lost fight qty_taken 50 for mixed 1+99 cargo, got %s" % str(p)
	return "ok"


func test_hazard_runs_before_raid_and_delays_add_cleanly() -> String:
	var saved_data: Dictionary = Corridors.data().duplicate(true)
	Corridors.data()["lanes"]["ceres:mars"]["piracy_bps"] = 1000000
	Corridors.data()["hazard"]["delay_bps"] = 10000
	Corridors.data()["hazard"]["loss_bps"] = 10000
	var prev_interactive: bool = Corridors.interactive_mode
	var rc := RunController.new(null, 277, DoomsdayClock.new(36000, 0, 0, 0), {}, 10)
	rc.world = Barons.for_new_run()
	for k in ["bounty_chance_bps", "react_chance_bps", "decide_chance_bps"]:
		rc.world.data["rivals"][k] = 0
	rc.cr = 20000
	rc.docked_at = "mars"
	rc.cargo = {"MACHINERY": 80}
	var m := StationMarket.new()
	m.set_world(rc.world)
	var dep: Dictionary = rc.depart("ceres")
	if not bool(dep["ok"]):
		Corridors._data = saved_data
		return "setup: depart failed"
	var arrive0: int = int(rc.transit["arrive_tick"])
	Corridors.interactive_mode = true
	Corridors.last_pending_raid = {}
	var evs: Array = rc.world.react_to_departure(rc, m, rc.transit_info())
	var pending: Dictionary = Corridors.last_pending_raid
	Corridors.last_pending_raid = {}
	Corridors.interactive_mode = prev_interactive
	Corridors._data = saved_data

	if evs.is_empty() or str(evs[0].get("kind", "")) != "corridor_hazard":
		return "expected corridor_hazard to run before raid and emit first: %s" % str(evs)
	var hz_delay: int = int(evs[0]["delay"])
	var hz_lost: int = int(evs[0]["lost"])
	if hz_delay <= 0 or hz_lost <= 0:
		return "expected forced hazard delay and cargo loss: %s" % str(evs[0])
	if pending.is_empty():
		return "expected pending raid in interactive_mode"
	var post_hz_qty: int = rc.get_total_cargo()
	var post_hz_val: int = int(Corridors.hold_value(rc)["value"])
	var demand: Dictionary = pending["demand"]
	if int(demand["cargo_qty"]) != post_hz_qty or int(pending["value"]) != post_hz_val:
		return "pending raid did not quote against post-hazard hold: demand_qty=%d post_qty=%d demand_val=%d post_val=%d" % [int(demand["cargo_qty"]), post_hz_qty, int(pending["value"]), post_hz_val]
	(pending["desk"] as Piracy).bags.force("escape", false)
	var settled: Dictionary = Corridors.settle_pending_raid(rc.world, rc, pending, "fight", evs)
	if not bool(settled["ok"]) or str(settled["status"]) != "lost":
		return "expected fight loss settlement: %s" % str(settled)
	var raid_delay: int = int(settled["delay"])
	if raid_delay <= 0:
		return "expected fight loss delay > 0"
	if int(rc.transit.get("delay_rounds", 0)) != hz_delay + raid_delay:
		return "expected additive delay_rounds %d + %d, got %d" % [hz_delay, raid_delay, int(rc.transit.get("delay_rounds", 0))]
	if int(rc.transit["arrive_tick"]) != arrive0 + (hz_delay + raid_delay) * rc.ticks_per_round:
		return "arrive_tick mismatch after additive delays: %d vs %d" % [int(rc.transit["arrive_tick"]), arrive0 + (hz_delay + raid_delay) * rc.ticks_per_round]
	return "ok"

func test_privateer_trace_fine_capped_at_sponsor_cr() -> String:
	# Case 1: Sponsor has 500 CR, fine capped at 500 CR (base is 1500)
	var desk := Piracy.new([1.0, 1.0], null, null, 99)
	desk.hire("amos", "marvin", 1, 1000)
	desk.bags.force("trace", true)
	var r_cap = desk.roll_departure("tx-trace-500", "marvin", "ceres", "mars", true, "FRAG", 1000, false, 1, "marvin/1", null, null, 1.0, 0, 1.0, 0, false, 500)
	if r_cap["demand"]["traced"] != 1:
		return "expected traced == 1"
	if r_cap["demand"]["fine"] != 500:
		return "expected trace fine capped at 500 CR, got %d" % r_cap["demand"]["fine"]

	# Case 2: Broke sponsor (0 CR), fine capped at 0 CR
	var desk_zero := Piracy.new([1.0, 1.0], null, null, 99)
	desk_zero.hire("amos", "marvin", 1, 1000)
	desk_zero.bags.force("trace", true)
	var r_zero = desk_zero.roll_departure("tx-trace-0", "marvin", "ceres", "mars", true, "FRAG", 1000, false, 1, "marvin/1", null, null, 1.0, 0, 1.0, 0, false, 0)
	if r_zero["demand"]["fine"] != 0:
		return "expected trace fine capped at 0 CR, got %d" % r_zero["demand"]["fine"]

	# Case 3: Rich sponsor (5000 CR), full 1500 fine charged
	var desk_rich := Piracy.new([1.0, 1.0], null, null, 99)
	desk_rich.hire("amos", "marvin", 1, 1000)
	desk_rich.bags.force("trace", true)
	var r_full = desk_rich.roll_departure("tx-trace-rich", "marvin", "ceres", "mars", true, "FRAG", 1000, false, 1, "marvin/1", null, null, 1.0, 0, 1.0, 0, false, 5000)
	if r_full["demand"]["fine"] != 1500:
		return "expected full 1500 fine, got %d" % r_full["demand"]["fine"]

	return "ok"


func test_already_traced_contract_does_not_stack_extra_trace_fines() -> String:
	var desk := Piracy.new([1.0, 1.0], null, null, 101)
	desk.hire("amos", "marvin", 1, 5000)
	desk.bags.force("trace", true)
	var r1 = desk.roll_departure("tx-trace-1", "marvin", "ceres", "mars", true, "FRAG", 1000, false, 1, "marvin/1", null, null, 1.0, 0, 1.0, 0, false, 5000)
	if int(r1["demand"]["traced"]) != 1 or int(r1["demand"]["fine"]) != 1500:
		return "expected initial trace fine 1500, got %s" % str(r1["demand"])
	desk.bags.force("trace", true)
	var r2 = desk.roll_departure("tx-trace-2", "marvin", "ceres", "mars", true, "FRAG", 1000, false, 2, "marvin/1", null, null, 1.0, 0, 1.0, 0, false, 5000)
	if int(r2["demand"]["traced"]) != 0 or int(r2["demand"]["fine"]) != 0:
		return "already-traced contract stacked fine on second raid: %s" % str(r2["demand"])
	var c = desk.active_contract("marvin", 2)
	if c == null or int(c["traced"]) != 1 or int(c["fines"]) != 1500 or int(c["raids"]) != 2:
		return "contract state wrong after second raid: %s" % str(c)
	return "ok"

func test_hot_station_replay_and_override() -> String:
	var desk := Piracy.new([0.15, 0.04], null, null, 123)

	# hot_override in chance
	var c_hot := desk.chance("amos", "earth", "mars", false, "FRAG", 1000, false, 1, null, false, 1.0, 0, 1.0, 0, false, "earth")
	if not c_hot["hot"]:
		return "expected route to be hot when hot_override is 'earth'"

	var c_cool := desk.chance("amos", "earth", "mars", false, "FRAG", 1000, false, 1, null, false, 1.0, 0, 1.0, 0, false, "luna")
	if c_cool["hot"]:
		return "expected route to be cool when hot_override is 'luna'"

	# hot_override in roll_departure
	var r = desk.roll_departure("tx-hot", "amos", "earth", "mars", false, "FRAG", 1000, false, 1, "amos/1", null, null, 1.0, 0, 1.0, 0, false, null, 1.0, "earth")
	if r["hot_station"] != "earth":
		return "expected hot_station 'earth', got '%s'" % r["hot_station"]
	if not r["hot_route"]:
		return "expected hot_route true"

	return "ok"

func test_hire_sponsor_casing_preserved() -> String:
	var desk := Piracy.new([0.15, 0.04], null, null, 145)
	var r := desk.hire("AmosCorp", "target_corp", 1, 1000)
	if r["kind"] != "privateer_hire_ok":
		return "expected privateer_hire_ok"
	var c = desk.active_contract("target_corp", 5)
	if c == null or c["sponsor"] != "AmosCorp":
		return "expected sponsor casing 'AmosCorp' preserved, got '%s'" % str(c["sponsor"] if c else null)

	return "ok"


func test_interactive_escort_quote_and_resolution_helpers() -> String:
	var eq: Dictionary = Piracy.escort_quote("FRAG", 1000, 500)
	if int(eq["fee"]) != 600 or int(eq["cut_bps"]) != 7500 or bool(eq["affordable"]):
		return "escort_quote wrong for unaffordable trip: %s" % str(eq)
	var eq_ok: Dictionary = Piracy.escort_quote("FRAG", 1000, 1000)
	if not bool(eq_ok["affordable"]):
		return "escort_quote should be affordable with 1000 CR"

	var desk := Piracy.new([1.0, 1.0], null, null, 200)
	if desk.has_pending_demand("player"):
		return "fresh desk should have no pending demand"
	desk.roll_departure("tx-int-1", "player", "ceres", "mars", true, "FRAG", 100, false, 1)
	if not desk.has_pending_demand("player"):
		return "expected pending demand after 100% raid"
	var opts: Dictionary = desk.resolution_options("tx-int-1", 100)
	if opts.is_empty() or bool(opts["choices"]["pay"]["enabled"]):
		return "pay should be disabled with 100 CR against 225 ransom: %s" % str(opts)
	if not bool(opts["choices"]["surrender"]["enabled"]) or not bool(opts["choices"]["fight"]["enabled"]):
		return "surrender and fight must be enabled: %s" % str(opts)

	var rc := RunController.new(null, 200, null, {}, 30)
	rc.cr = 1000
	rc.cargo = {"FRAG": 100}
	var res: Dictionary = desk.pay_ransom("player", "tx-int-1", rc.cr)
	var applied: Dictionary = Piracy.apply_resolution(rc, res)
	if not bool(applied["ok"]) or int(applied["cr_taken"]) != 225 or rc.cr != 775:
		return "pay_ransom/apply_resolution wrong: %s cr=%d" % [str(applied), rc.cr]
	if desk.has_pending_demand("player"):
		return "demand should no longer be pending after pay"

	desk.roll_departure("tx-int-2", "player", "ceres", "mars", true, "FRAG", 100, false, 2)
	var res_s: Dictionary = desk.surrender_cargo("player", "tx-int-2")
	var app_s: Dictionary = Piracy.apply_resolution(rc, res_s)
	if not bool(app_s["ok"]) or int(app_s["qty_taken"]) != 25 or int(rc.cargo.get("FRAG", 0)) != 75:
		return "surrender_cargo/apply_resolution wrong: %s cargo=%s" % [str(app_s), str(rc.cargo)]

	desk.roll_departure("tx-int-3", "player", "ceres", "mars", true, "FRAG", 40, false, 3)
	desk.bags.force("escape", false)
	rc.transit = {"origin": "ceres", "destination": "mars", "arrive_tick": 100}
	var res_f: Dictionary = desk.fight_raiders("player", "tx-int-3")
	var app_f: Dictionary = Piracy.apply_resolution(rc, res_f)
	if not bool(app_f["ok"]) or int(app_f["qty_taken"]) != 20 or int(app_f["delay"]) < 1 or int(rc.transit["arrive_tick"]) <= 100:
		return "fight_raiders/apply_resolution wrong: %s transit=%s" % [str(app_f), str(rc.transit)]
	return "ok"


func test_corridor_value_ref_scales_realistic_holds_without_breaking_parity() -> String:
	# Default VALUE_REF stays 10000 for Python referee golden parity.
	if Piracy.VALUE_REF != 10000 or Piracy.CORRIDOR_VALUE_REF != 3000:
		return "unexpected refs: VALUE_REF=%d CORRIDOR_VALUE_REF=%d" % [Piracy.VALUE_REF, Piracy.CORRIDOR_VALUE_REF]
	var parity := Piracy.new([0.15, 0.04], null, null, 7)
	var live := Piracy.new([0.15, 0.04], null, null, 7, Piracy.CORRIDOR_VALUE_REF)
	# At 3,000 CR hold value: parity clamps to 0.5x, live scales to 1.0x.
	var cp := parity.chance("p", "mars", "ceres", true, "ORE", 100, false, 1, 3000, false, 1.0, 0, 1.0, 0, false, "earth")
	var cl := live.chance("p", "mars", "ceres", true, "ORE", 100, false, 1, 3000, false, 1.0, 0, 1.0, 0, false, "earth")
	if absf(float(cp["value_mult"]) - 0.5) > 1e-6:
		return "default parity desk shifted value_mult at 3000 CR: %s" % str(cp["value_mult"])
	if absf(float(cl["value_mult"]) - 1.0) > 1e-6:
		return "corridor desk should give 1.0x at 3000 CR, got %s" % str(cl["value_mult"])
	# Full upgraded hold (6,000 CR) reaches 2.0x; 80 MACHINERY (1,696 CR) stays 0.5x.
	var c_low := live.chance("p", "mars", "ceres", true, "MACHINERY", 80, false, 1, 1696, false, 1.0, 0, 1.0, 0, false, "earth")
	var c_hi := live.chance("p", "mars", "ceres", true, "MACHINERY", 283, false, 1, 6000, false, 1.0, 0, 1.0, 0, false, "earth")
	if absf(float(c_low["value_mult"]) - 0.5) > 1e-6 or absf(float(c_hi["value_mult"]) - 2.0) > 1e-6:
		return "corridor desk scaling wrong: low=%s hi=%s" % [str(c_low["value_mult"]), str(c_hi["value_mult"])]
	return "ok"


func test_fenced_loot_tracking_discount_purchase_and_persistence() -> String:
	var desk := Piracy.new([1.0, 1.0], null, null, 250)
	desk.roll_departure("tx-fence-1", "player", "earth", "ceres", true, "ORE", 100, false, 3)
	var sr: Dictionary = desk.respond("player", "tx-fence-1", "surrender")
	if sr["kind"] != "piracy_respond_ok":
		return "surrender failed"
	var lots: Array[Dictionary] = desk.fenced_lots(Piracy.FENCE_STATION)
	if lots.size() != 1 or int(lots[0]["qty"]) != 25 or str(lots[0]["commodity"]) != "ORE":
		return "expected 1 fenced lot of 25 ORE at ceres, got %s" % str(lots)
	if not desk.fenced_lots("earth").is_empty():
		return "non-ceres stations must not expose fenced lots"
	var expected_px: int = Piracy.fence_unit_price("ORE")
	if expected_px >= 19 or int(lots[0]["unit_price_cr"]) != expected_px:
		return "expected 30%% discounted ORE price (<19), got %d" % int(lots[0]["unit_price_cr"])

	# Wrong station rejected.
	var bad_st: Dictionary = desk.buy_fenced_lot(str(lots[0]["lot_id"]), 5, 10000, "mars")
	if bool(bad_st["ok"]) or str(bad_st["reason"]) != "WRONG_STATION":
		return "expected WRONG_STATION reject: %s" % str(bad_st)

	# Persistence roundtrip.
	var desk2 := Piracy.new(true)
	desk2.load_fenced_lots(desk.export_fenced_lots())
	var buy_ok: Dictionary = desk2.buy_fenced_lot(str(lots[0]["lot_id"]), 10, 10000, Piracy.FENCE_STATION)
	if not bool(buy_ok["ok"]) or int(buy_ok["qty"]) != 10 or int(buy_ok["cost_cr"]) != 10 * expected_px or int(buy_ok["heat_penalty"]) != Piracy.FENCE_HEAT_PENALTY:
		return "buy_fenced_lot failed: %s" % str(buy_ok)
	if int(desk2.fenced_lots()[0]["qty"]) != 15:
		return "remaining fenced lot qty should be 15"
	return "ok"


func test_corridors_insurance_wingman_escort_and_ceres_fence_heat() -> String:
	var w := Barons.for_new_run()
	var rc := RunController.new(null, 303, DoomsdayClock.new(36000, 0, 0, 0), {}, 10)
	rc.world = w
	rc.cr = 30000
	rc.cargo = {"MACHINERY": 100}
	rc.cargo_capacity = 200
	# Buy armed_escort wingman (cuts raid loss 35% + absorbs hull_pct wear).
	if not bool(rc.buy_wingman(RunController.WINGMAN_ROLE_ESCORT)["ok"]):
		return "setup: buy armed_escort failed"
	var dep: Dictionary = rc.depart("ceres", null, "", true)
	if not bool(dep["ok"]) or not bool(rc.transit.get("insured", false)):
		return "setup: insured depart failed"
	var desk := Piracy.new([1.0, 1.0], null, null, 303)
	desk.bags.force("raid", true)
	var rolled = desk.roll_departure("raid-test-1", StationMarket.PLAYER_ID, "earth", "ceres", true, "MACHINERY", 100, false, 1, "", 2120, 100)
	if rolled == null or not bool(rolled.get("raided", false)):
		return "setup: expected forced raid"
	var pending: Dictionary = {
		"desk": desk,
		"demand": rolled["demand"],
		"transit_id": "raid-test-1",
		"origin": "earth",
		"destination": "ceres",
		"commodity": "MACHINERY",
		"value": 2120,
		"sponsor": "",
		"apply_bounty": false,
		"was_traced": false,
		"round_num": 1,
	}
	var cr_before: int = rc.cr
	var evs: Array = []
	var settled: Dictionary = Corridors.settle_pending_raid(w, rc, pending, "surrender", evs)
	if not bool(settled["ok"]):
		return "settle_pending_raid failed: %s" % str(settled)
	# Base surrender = 25 units; 1 armed_escort -> 25 * 6500 / 10000 = 16 units.
	if int(settled["qty_taken"]) != 16 or int(settled["escort_loss_mitigated"]) != 9:
		return "expected escort to mitigate 25 -> 16 units, got %s" % str(settled)
	if int(rc.wingmen()[0]["hull_pct"]) != 100 - RunController.WINGMAN_ESCORT_WEAR_PER_RAID:
		return "expected escort hull_pct wear absorbed"
	if int(settled["insurance_payout"]) <= 0 or rc.cr != cr_before + int(settled["insurance_payout"]):
		return "expected 75%% insurance payout on surrender: %s" % str(settled)
	var lots: Array[Dictionary] = Corridors.fenced_lots(rc)
	if lots.size() != 1 or int(lots[0]["qty"]) != 16:
		return "expected seized lot recorded for Ceres fence: %s" % str(lots)

	# Land at Ceres and buy fenced loot without Transponders T2 -> +1 Heat on Ceres baron.
	rc.transit = {}
	rc.docked_at = Piracy.FENCE_STATION
	var ceres_baron: String = w.baron_at(Piracy.FENCE_STATION)
	var heat0: int = Heat.level(w, ceres_baron)
	var b1: Dictionary = Corridors.buy_fenced_lot(rc, w, str(lots[0]["lot_id"]), 5)
	if not bool(b1["ok"]) or int(b1["heat_applied"]) != 1 or Heat.level(w, ceres_baron) != heat0 + 1:
		return "expected +1 Heat buying fenced loot without Transponders T2+: %s" % str(b1)

	# Upgrade to Transponders T2 -> bypasses Heat penalty.
	rc.upgrades = Upgrades.new()
	rc.upgrades.tiers[Upgrades.ID_TRANSPONDERS] = 2
	var heat1: int = Heat.level(w, ceres_baron)
	var b2: Dictionary = Corridors.buy_fenced_lot(rc, w, str(lots[0]["lot_id"]), 5)
	if not bool(b2["ok"]) or int(b2["heat_applied"]) != 0 or not bool(b2["transponders_bypass"]) or Heat.level(w, ceres_baron) != heat1:
		return "expected Transponders T2+ to bypass Heat penalty: %s" % str(b2)
	return "ok"


func test_deduct_cargo_preferred_then_sorted_order() -> String:
	var empty: Dictionary = {}
	if Piracy.deduct_cargo(empty, "ORE", 5) != 0:
		return "empty cargo must return 0"
	var cargo: Dictionary = {"ORE": 5, "FRAG": 4, "FUEL": 3}
	if Piracy.deduct_cargo(cargo, "ORE", 0) != 0 or cargo != {"ORE": 5, "FRAG": 4, "FUEL": 3}:
		return "zero want_qty must not mutate cargo"
	# Preferred commodity (case-insensitive) drained first, then sorted keys (FRAG before FUEL).
	var taken: int = Piracy.deduct_cargo(cargo, "ore", 7)
	if taken != 7 or cargo.has("ORE") or int(cargo.get("FRAG", -1)) != 2 or int(cargo.get("FUEL", -1)) != 3:
		return "expected 7 taken (5 ORE + 2 FRAG), got taken=%d cargo=%s" % [taken, str(cargo)]
	# Requesting more than remaining drains sorted keys and empties cargo.
	var taken2: int = Piracy.deduct_cargo(cargo, "MACHINERY", 10)
	if taken2 != 5 or not cargo.is_empty():
		return "expected 5 taken and empty cargo, got taken=%d cargo=%s" % [taken2, str(cargo)]
	return "ok"


func test_piracy_fence_direct_and_alias_parity() -> String:
	if Piracy.FENCE_STATION != PiracyFence.FENCE_STATION or Piracy.FENCE_DISCOUNT_BPS != PiracyFence.FENCE_DISCOUNT_BPS:
		return "Piracy fence constant aliases diverged from PiracyFence"
	if Piracy.FENCE_HEAT_PENALTY != PiracyFence.FENCE_HEAT_PENALTY or Piracy.FENCE_BYPASS_TRANSPONDER_TIER != PiracyFence.FENCE_BYPASS_TRANSPONDER_TIER:
		return "Piracy fence heat/transponder aliases diverged from PiracyFence"
	for com in Piracy.REF_PRICE:
		if Piracy.fence_unit_price(str(com)) != PiracyFence.fence_unit_price(str(com)):
			return "fence_unit_price diverged for %s" % str(com)
	var fence := PiracyFence.new()
	var rec: Dictionary = fence.record_fenced_lot("tx-direct-1", "FUEL", 10, 4, "surrender", "earth", "ceres")
	if rec.is_empty() or fence.fenced_lots().size() != 1:
		return "PiracyFence direct record/list failed: %s" % str(rec)
	var desk := Piracy.new(true)
	desk.load_fenced_lots(fence.export_fenced_lots())
	var res: Dictionary = desk.buy_fenced_lot(str(rec["lot_id"]), 10, 10000, PiracyFence.FENCE_STATION)
	if not bool(res["ok"]) or not desk.fenced_lots().is_empty():
		return "Piracy/PiracyFence roundtrip buy failed: %s" % str(res)
	return "ok"


func test_insured_piracy_fight_loss_pays_out_while_pay_and_escape_do_not() -> String:
	# 1. Fight loss on an insured voyage indemnifies the lost cargo value.
	var w := Barons.for_new_run()
	var rc := RunController.new(null, 283, DoomsdayClock.new(36000, 0, 0, 0), {}, 10)
	rc.world = w
	rc.cr = 30000
	rc.cargo = {"MACHINERY": 100}
	rc.cargo_capacity = 200
	var dep: Dictionary = rc.depart("ceres", null, "", true)
	if not bool(dep["ok"]) or not bool(rc.transit.get("insured", false)):
		return "setup: insured depart failed"
	var desk := Piracy.new([1.0, 1.0], null, null, 283)
	desk.bags.force("raid", true)
	var rolled = desk.roll_departure("raid-fight-ins", StationMarket.PLAYER_ID, "earth", "ceres", true, "MACHINERY", 100, false, 1, "", 2120, 100)
	if rolled == null or not bool(rolled.get("raided", false)):
		return "setup: expected forced raid"
	desk.bags.force("escape", false)
	var pending: Dictionary = {
		"desk": desk,
		"demand": rolled["demand"],
		"transit_id": "raid-fight-ins",
		"origin": "earth",
		"destination": "ceres",
		"commodity": "MACHINERY",
		"value": 2120,
		"sponsor": "",
		"apply_bounty": false,
		"was_traced": false,
		"round_num": 1,
	}
	var cr_before: int = rc.cr
	var val_before: int = int(Corridors.hold_value(rc)["value"])
	var evs: Array = []
	var settled: Dictionary = Corridors.settle_pending_raid(w, rc, pending, "fight", evs)
	if not bool(settled["ok"]) or str(settled["status"]) != "lost" or int(settled["qty_taken"]) != 50:
		return "expected lost fight taking 50 units, got %s" % str(settled)
	var lost_val: int = val_before - int(Corridors.hold_value(rc)["value"])
	var expected_payout: int = Hazards.insurance_payout(lost_val)
	if expected_payout <= 0 or int(settled["insurance_payout"]) != expected_payout:
		return "expected insurance payout %d on fight loss, got %s" % [expected_payout, str(settled)]
	if rc.cr != cr_before + expected_payout:
		return "expected rc.cr %d after fight insurance payout, got %d" % [cr_before + expected_payout, rc.cr]
	if int(rc.transit.get("insurance_payout", 0)) != expected_payout:
		return "expected transit insurance_payout %d, got %s" % [expected_payout, str(rc.transit)]
	if evs.is_empty() or int(evs[0].get("insurance_payout", 0)) != expected_payout:
		return "expected event insurance_payout %d, got %s" % [expected_payout, str(evs)]

	# 2. Fight escape (taken == 0) emits no insurance payout.
	var desk_esc := Piracy.new([1.0, 1.0], null, null, 284)
	var rolled_esc = desk_esc.roll_departure("raid-fight-esc", StationMarket.PLAYER_ID, "earth", "ceres", true, "MACHINERY", 50, false, 2, "", 1060, 50)
	desk_esc.bags.force("escape", true)
	var pending_esc: Dictionary = pending.duplicate()
	pending_esc["desk"] = desk_esc
	pending_esc["demand"] = rolled_esc["demand"]
	pending_esc["transit_id"] = "raid-fight-esc"
	var cr_before_esc: int = rc.cr
	var settled_esc: Dictionary = Corridors.settle_pending_raid(w, rc, pending_esc, "fight", [])
	if not bool(settled_esc["ok"]) or str(settled_esc["status"]) != "escaped" or int(settled_esc["insurance_payout"]) != 0 or rc.cr != cr_before_esc:
		return "escaped fight must not pay insurance: %s cr=%d->%d" % [str(settled_esc), cr_before_esc, rc.cr]

	# 3. Cash ransom ("pay", taken == 0) remains unindemnified.
	var desk_pay := Piracy.new([1.0, 1.0], null, null, 285)
	var rolled_pay = desk_pay.roll_departure("raid-pay-ins", StationMarket.PLAYER_ID, "earth", "ceres", true, "MACHINERY", 50, false, 3, "", 1060, 50)
	var ransom: int = int(rolled_pay["demand"]["ransom"])
	var pending_pay: Dictionary = pending.duplicate()
	pending_pay["desk"] = desk_pay
	pending_pay["demand"] = rolled_pay["demand"]
	pending_pay["transit_id"] = "raid-pay-ins"
	var cr_before_pay: int = rc.cr
	var settled_pay: Dictionary = Corridors.settle_pending_raid(w, rc, pending_pay, "pay", [])
	if not bool(settled_pay["ok"]) or int(settled_pay["insurance_payout"]) != 0 or rc.cr != cr_before_pay - ransom:
		return "cash ransom must remain unindemnified: %s cr=%d->%d ransom=%d" % [str(settled_pay), cr_before_pay, rc.cr, ransom]
	return "ok"
