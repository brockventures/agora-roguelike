extends RefCounted
## Tests for Transit (res://core/transit.gd) orbital coordinates and route physics.
## Verifies route specifications, alignment corridors, asteroid belt tolls,
## perishable cargo decay with cap, speed multipliers, fuel rounding, and refinery_loop.

func test_stations_and_commodity_normalization() -> String:
	if Transit.STATIONS.size() != 4:
		return "expected 4 stations, got %d" % Transit.STATIONS.size()
	if Transit.normalize_commodity("banana") != "FRAG":
		return "expected banana to normalize to FRAG"
	if Transit.normalize_commodity("organics") != "FOOD":
		return "expected organics to normalize to FOOD"
	if Transit.normalize_commodity("tech") != "MACHINERY":
		return "expected tech to normalize to MACHINERY"
	if not Transit.is_perishable("FOOD"):
		return "FOOD should be perishable"
	if not Transit.is_perishable("organics"):
		return "organics should be perishable"
	if Transit.is_perishable("FRAG"):
		return "FRAG should not be perishable"
	return "ok"

func test_base_routes_at_round_zero() -> String:
	var r_el = Transit.get_route("earth", "luna", 0)
	if r_el["rounds"] != 1 or r_el["fuel"] != 5 or r_el["is_aligned"]:
		return "earth->luna wrong: %s" % [var_to_str(r_el)]

	var r_em = Transit.get_route("earth", "mars", 0)
	if r_em["rounds"] != 2 or r_em["fuel"] != 15 or r_em["is_aligned"]:
		return "earth->mars wrong: %s" % [var_to_str(r_em)]

	var r_mc = Transit.get_route("mars", "ceres", 0)
	if r_mc["rounds"] != 2 or r_mc["fuel"] != 12 or r_mc["is_aligned"] or not r_mc["is_belt_route"]:
		return "mars->ceres wrong: %s" % [var_to_str(r_mc)]

	var r_ec = Transit.get_route("earth", "ceres", 0)
	if r_ec["rounds"] != 3 or r_ec["fuel"] != 18 or r_ec["is_aligned"] or not r_ec["is_belt_route"]:
		return "earth->ceres wrong: %s" % [var_to_str(r_ec)]

	var r_same = Transit.get_route("mars", "mars", 0)
	if r_same["rounds"] != 0 or r_same["fuel"] != 0:
		return "same station route wrong: %s" % [var_to_str(r_same)]

	var r_invalid = Transit.get_route("earth", "jupiter", 0)
	if r_invalid != null:
		return "invalid station should return null"
	return "ok"

func test_orbital_windows_lifecycle() -> String:
	# Round 0: all corridors inactive
	var windows_r0 = Transit.get_alignment_windows(0)
	if windows_r0.size() != 3:
		return "expected 3 windows, got %d" % windows_r0.size()
	for w in windows_r0:
		if w["is_active"]:
			return "window %s should be inactive at round 0" % w["corridor_id"]
	if Transit.get_active_window_for_route("earth", "mars", 0) != null:
		return "active window for earth-mars should be null at round 0"

	# Round 4: Earth-Mars Opposition active (2 -> 1 round, 15 -> 10 fuel)
	var windows_r4 = Transit.get_alignment_windows(4)
	var em_w = null
	for w in windows_r4:
		if w["corridor_id"] == "earth_mars":
			em_w = w
			break
	if em_w == null or not em_w["is_active"]:
		return "earth_mars window should be active at round 4"
	if em_w["rounds_remaining"] != 2:
		return "earth_mars rounds_remaining should be 2 at round 4, got %d" % em_w["rounds_remaining"]

	var r_em_4 = Transit.get_route("earth", "mars", 4)
	if not r_em_4["is_aligned"] or r_em_4["rounds"] != 1 or r_em_4["fuel"] != 10:
		return "earth-mars route at round 4 wrong: %s" % [var_to_str(r_em_4)]

	# Round 5: Earth-Mars still active, Mars-Ceres also active (2 -> 1 round, 20 -> 12 fuel)
	var r_em_5 = Transit.get_route("earth", "mars", 5)
	if not r_em_5["is_aligned"] or r_em_5["rounds"] != 1:
		return "earth-mars route at round 5 wrong: %s" % [var_to_str(r_em_5)]

	var r_mc_5 = Transit.get_route("mars", "ceres", 5)
	if not r_mc_5["is_aligned"] or r_mc_5["rounds"] != 1 or r_mc_5["fuel"] != 7:
		return "mars-ceres route at round 5 wrong: %s" % [var_to_str(r_mc_5)]

	# Round 6: Earth-Ceres active (3 -> 2 rounds, 18 -> 10 fuel)
	var r_ec_6 = Transit.get_route("earth", "ceres", 6)
	if not r_ec_6["is_aligned"] or r_ec_6["rounds"] != 2 or r_ec_6["fuel"] != 10:
		return "earth-ceres route at round 6 wrong: %s" % [var_to_str(r_ec_6)]

	# Round 12: Earth-Mars synodic period 8 repeats (12 % 8 = 4)
	var r_em_12 = Transit.get_route("earth", "mars", 12)
	if not r_em_12["is_aligned"] or r_em_12["rounds"] != 1:
		return "earth-mars route at round 12 should be aligned"
	return "ok"

func test_asteroid_belt_tolls() -> String:
	# Belt routes: 25 CR toll
	var toll_cm = Transit.calculate_toll("ceres", "mars")
	if toll_cm != 25:
		return "expected 25 toll for ceres->mars, got %d" % toll_cm

	var toll_ec = Transit.calculate_toll("earth", "ceres")
	if toll_ec != 25:
		return "expected 25 toll for earth->ceres, got %d" % toll_ec

	# Non-belt route: 0 toll
	var toll_em = Transit.calculate_toll("earth", "mars")
	if toll_em != 0:
		return "expected 0 toll for earth->mars, got %d" % toll_em

	# Corporate discount
	var toll_disc = Transit.calculate_toll("ceres", "mars", 0.20)
	if toll_disc != 20:
		return "expected 20 toll with 20%% discount, got %d" % toll_disc
	return "ok"

func test_perishable_cargo_decay_and_cap() -> String:
	# Durable cargo has 0 decay
	var decay_frag = Transit.calculate_arrival_decay("FRAG", 100, 3, "earth", "ceres")
	if decay_frag != 0:
		return "expected 0 decay for durable scrap, got %d" % decay_frag

	# Perishable cargo on belt route (5% * 3 rounds = 15% decay)
	var decay_food_full = Transit.calculate_arrival_decay("FOOD", 100, 3, "earth", "ceres")
	if decay_food_full != 15:
		return "expected 15 decayed for 100 FOOD over 3 belt rounds, got %d" % decay_food_full

	# Decay cap: decay cannot exceed cargo_qty (e.g. 30 rounds * 5% = 150%)
	var decay_capped = Transit.calculate_arrival_decay("FOOD", 100, 30, "earth", "ceres")
	if decay_capped != 100:
		return "expected decay capped at 100, got %d" % decay_capped

	# Non-belt route has 0 decay even for perishable cargo
	var decay_em = Transit.calculate_arrival_decay("FOOD", 100, 2, "earth", "mars")
	if decay_em != 0:
		return "expected 0 decay on non-belt route, got %d" % decay_em

	# Split formulas verification:
	# - Arrival settlement (referee.py:2115): math.floor
	# - Live projection (referee.py:1432): int(round()), round-half-to-even

	# Case 1: 30 FOOD, 1 belt round -> 30 * 0.05 * 1 = 1.5
	# Arrival floor: 1. Live projection round(1.5) -> 2.
	var arr_30 = Transit.calculate_arrival_decay("FOOD", 30, 1, "earth", "ceres")
	if arr_30 != 1:
		return "expected arrival decay 1 for 30 FOOD, got %d" % arr_30
	var proj_30 = Transit.calculate_projected_decay("FOOD", 30, 1, "earth", "ceres")
	if proj_30 != 2:
		return "expected projected decay 2 for 30 FOOD (round(1.5)=2), got %d" % proj_30

	# Case 2: 50 FOOD, 1 belt round -> 50 * 0.05 * 1 = 2.5
	# Arrival floor: 2. Live projection round(2.5) -> 2 (half-to-even: 2.5 rounds to nearest even integer 2).
	var arr_50 = Transit.calculate_arrival_decay("FOOD", 50, 1, "earth", "ceres")
	if arr_50 != 2:
		return "expected arrival decay 2 for 50 FOOD, got %d" % arr_50
	var proj_50 = Transit.calculate_projected_decay("FOOD", 50, 1, "earth", "ceres")
	if proj_50 != 2:
		return "expected projected decay 2 for 50 FOOD (half-to-even round(2.5)=2), got %d" % proj_50

	# Case 3: 70 FOOD, 1 belt round -> 70 * 0.05 * 1 = 3.5
	# Arrival floor: 3. Live projection round(3.5) -> 4 (half-to-even: 3.5 rounds to nearest even integer 4).
	var arr_70 = Transit.calculate_arrival_decay("FOOD", 70, 1, "earth", "ceres")
	if arr_70 != 3:
		return "expected arrival decay 3 for 70 FOOD, got %d" % arr_70
	var proj_70 = Transit.calculate_projected_decay("FOOD", 70, 1, "earth", "ceres")
	if proj_70 != 4:
		return "expected projected decay 4 for 70 FOOD (half-to-even round(3.5)=4), got %d" % proj_70

	# Marvin alias checks (decay_on_arrival and decay_projected)
	var d_arr = Transit.decay_on_arrival("FOOD", 30, 1, "earth", "ceres")
	if d_arr != 1:
		return "decay_on_arrival expected 1, got %d" % d_arr
	var d_proj = Transit.decay_projected("FOOD", 30, 1, "earth", "ceres")
	if d_proj != 2:
		return "decay_projected expected 2, got %d" % d_proj

	# Marvin tie-breaking precision check (referee.py:1432 left-to-right multiply):
	# 58 FOOD * 0.05 * 5 = 14.500000000000002 -> round(14.500000000000002) = 15
	var d_58 = Transit.decay_projected("FOOD", 58, 5, "earth", "ceres", 5)
	if d_58 != 15:
		return "decay_projected for 58 FOOD / 5 rounds expected 15, got %d" % d_58

	# Clamping elapsed_rounds to total_rounds (referee.py:1429)
	var d_clamped = Transit.decay_projected("FOOD", 100, 5, "earth", "ceres", 2)
	if d_clamped != 10:
		return "decay_projected clamped to 2 rounds expected 10, got %d" % d_clamped

	# Backward-compatible alias check
	if Transit.calculate_decay("FOOD", 30, 1, "earth", "ceres") != 1:
		return "expected calculate_decay alias to match arrival floor 1 for 30 FOOD"

	return "ok"

func test_py_round_half_to_even() -> String:
	var cases: Array = [
		[0.5, 0],
		[1.5, 2],
		[2.5, 2],
		[3.5, 4],
		[4.5, 4],
		[5.5, 6],
		[1.2, 1],
		[1.8, 2],
		[2.1, 2],
		[2.9, 3]
	]
	for c in cases:
		var input: float = float(c[0])
		var expected: int = int(c[1])
		var actual: int = Transit.py_round(input)
		if actual != expected:
			return "py_round(%.1f) expected %d, got %d" % [input, expected, actual]
	return "ok"

func test_fuel_burn_rounding_and_refinery_loop() -> String:
	# Sol Direct corridor (Earth-Ceres, round 6) with engines tier 2
	# Route base fuel = 10 (int(18 * 0.6)). Engines tier 2 cut = 35%.
	# 10 * 0.65 = 6.5 -> py_round(6.5) = 6 FUEL (banker's rounding half-to-even)
	var fuel_sol_direct = Transit.calculate_fuel_burn("earth", "ceres", 6, 2, false, 0.0)
	if fuel_sol_direct != 6:
		return "Sol Direct corridor with engines tier 2 expected 6 fuel, got %d" % fuel_sol_direct

	# With refinery_loop: extra 20% cut before rounding
	# 10 * 0.65 * 0.8 = 5.2 -> round(5.2) = 5 FUEL
	var fuel_refinery = Transit.calculate_fuel_burn("earth", "ceres", 6, 2, true, 0.0)
	if fuel_refinery != 5:
		return "Sol Direct corridor with refinery_loop expected 5 fuel (5.2 -> 5), got %d" % fuel_refinery

	# With 10% corporate discount on top of refinery:
	# int(5 * 0.90) = 4 FUEL
	var fuel_corp = Transit.calculate_fuel_burn("earth", "ceres", 6, 2, true, 0.10)
	if fuel_corp != 4:
		return "Sol Direct corridor with corp discount expected 4 fuel, got %d" % fuel_corp

	# Progressive cuts check on unaligned earth->ceres (base 18):
	# Tier 1: 18 * 0.85 = 15.3 -> 15 FUEL. Tier 2: 18 * 0.65 = 11.7 -> 12 FUEL. Tier 3: 18 * 0.45 = 8.1 -> 8 FUEL.
	if Transit.calculate_fuel_burn("earth", "ceres", 0, 1, false, 0.0) != 15:
		return "unaligned earth->ceres tier 1 expected 15 fuel (18*0.85=15.3 -> 15)"
	if Transit.calculate_fuel_burn("earth", "ceres", 0, 2, false, 0.0) != 12:
		return "unaligned earth->ceres tier 2 expected 12 fuel (18*0.65=11.7 -> 12)"
	if Transit.calculate_fuel_burn("earth", "ceres", 0, 3, false, 0.0) != 8:
		return "unaligned earth->ceres tier 3 expected 8 fuel (18*0.45=8.1 -> 8)"
	return "ok"

func test_speed_multipliers_and_engine_upgrades() -> String:
	# Base 3-round route: Earth -> Ceres
	# Tier 0: 3 rounds, 18 fuel
	var t0_rounds = Transit.calculate_trip_rounds("earth", "ceres", 0, 0)
	var t0_fuel = Transit.calculate_fuel_burn("earth", "ceres", 0, 0)
	if t0_rounds != 3 or t0_fuel != 18:
		return "tier 0 should be 3 rounds, 18 fuel; got %d, %d" % [t0_rounds, t0_fuel]

	# Tier 1: 3+ round trips cut 1 round -> 2 rounds, and 15% fuel cut (18 * 0.85 = 15.3 -> 15 fuel)
	var t1_rounds = Transit.calculate_trip_rounds("earth", "ceres", 0, 1)
	var t1_fuel = Transit.calculate_fuel_burn("earth", "ceres", 0, 1)
	if t1_rounds != 2 or t1_fuel != 15:
		return "tier 1 should be 2 rounds and 15 fuel (15%% cut), got %d rounds, %d fuel" % [t1_rounds, t1_fuel]

	# Tier 1 on 2-round trip (Earth -> Mars): no cut (requires 3+ rounds)
	var t1_em_rounds = Transit.calculate_trip_rounds("earth", "mars", 0, 1)
	if t1_em_rounds != 2:
		return "tier 1 on 2-round trip should stay 2 rounds, got %d" % t1_em_rounds

	# Tier 2: 35% fuel cut on all trips (18 * 0.65 = 11.7 -> 12 fuel)
	var t2_fuel = Transit.calculate_fuel_burn("earth", "ceres", 0, 2)
	if t2_fuel != 12:
		return "tier 2 should cut 18 fuel to 12, got %d" % t2_fuel

	# Corporate fuel discount on top of engine tier (12 * 0.90 = 10.8 -> int is 10)
	var corp_fuel = Transit.calculate_fuel_burn("earth", "ceres", 0, 2, false, 0.10)
	if corp_fuel != 10:
		return "corp fuel discount should be 10, got %d" % corp_fuel

	# Tier 3 (Overdrive Fusion Torch): cuts 1 additional round on 2+ round trips and 55% fuel cut.
	var t3_ec_rounds = Transit.calculate_trip_rounds("earth", "ceres", 0, 3)
	var t3_em_rounds = Transit.calculate_trip_rounds("earth", "mars", 0, 3)
	var t3_ec_fuel = Transit.calculate_fuel_burn("earth", "ceres", 0, 3)
	if t3_ec_rounds != 1 or t3_em_rounds != 1 or t3_ec_fuel != 8:
		return "tier 3 expected ec=1r/8f em=1r; got ec=%dr/%df em=%dr" % [t3_ec_rounds, t3_ec_fuel, t3_em_rounds]

	# Trip rounds clamped at 1
	var min_rounds = Transit.calculate_trip_rounds("earth", "luna", 0, 3)
	if min_rounds != 1:
		return "minimum trip rounds should be clamped to 1, got %d" % min_rounds
	return "ok"

func test_run_controller_can_depart_syncs_rounds_with_transit_ticks_bps() -> String:
	var rc := RunController.new(null, 250, DoomsdayClock.new(108000, 0, 0, 0), {}, 900)
	rc.cr = 10000
	rc.docked_at = "earth"
	var base_check: Dictionary = rc.can_depart("ceres")
	if int(base_check["rounds"]) != 3 or int(base_check["ticks"]) != 2700:
		return "base earth->ceres check wrong: %s" % str(base_check)
	rc.upgrades = Upgrades.new()
	rc.upgrades.record_purchase(Upgrades.ID_THRUSTERS, 10)  # T1: 8500 bps, eng_tier 1 (3->2r = 1800 raw -> 1530 ticks -> ceil=2)
	var t1_check: Dictionary = rc.can_depart("ceres")
	if int(t1_check["ticks"]) != 1530 or int(t1_check["rounds"]) != 2:
		return "T1 earth->ceres check wrong: %s" % str(t1_check)
	rc.upgrades.record_purchase(Upgrades.ID_THRUSTERS, 45)  # T2: 7000 bps, eng_tier 2 (3->2r = 1800 raw -> 1260 ticks -> ceil=2)
	var t2_check: Dictionary = rc.can_depart("ceres")
	if int(t2_check["ticks"]) != 1260 or int(t2_check["rounds"]) != 2:
		return "T2 earth->ceres check wrong: %s" % str(t2_check)
	rc.upgrades.record_purchase(Upgrades.ID_THRUSTERS, 85)  # T3: 5500 bps, eng_tier 3 (3->1r = 900 raw -> 495 ticks -> ceil=1)
	var t3_check: Dictionary = rc.can_depart("ceres")
	if int(t3_check["ticks"]) != 495 or int(t3_check["rounds"]) != 1:
		return "T3 earth->ceres check wrong: %s" % str(t3_check)
	# Depart and confirm transit_info eta_rounds matches can_depart rounds exactly.
	var dep: Dictionary = rc.depart("ceres")
	if not bool(dep["ok"]) or int(rc.transit_info()["eta_rounds"]) != int(t3_check["rounds"]):
		return "eta_rounds mismatch with can_depart rounds: dep=%s info=%s" % [str(dep), str(rc.transit_info())]
	return "ok"

func test_orbital_coordinates_and_distance() -> String:
	var r_earth = Transit.get_station_orbital_radius("earth")
	var r_mars = Transit.get_station_orbital_radius("mars")
	var r_ceres = Transit.get_station_orbital_radius("ceres")

	if abs(r_earth - 1.0) > 1e-4 or abs(r_mars - 1.524) > 1e-4 or abs(r_ceres - 2.767) > 1e-4:
		return "orbital radii mismatch"

	var pos_earth = Transit.get_station_position("earth", 0)
	var pos_mars = Transit.get_station_position("mars", 0)
	var dist_em = Transit.get_orbital_distance("earth", "mars", 0)

	if dist_em <= 0.0:
		return "orbital distance should be positive, got %f" % dist_em
	if abs(dist_em - pos_earth.distance_to(pos_mars)) > 1e-4:
		return "get_orbital_distance diverged from Vector2 distance_to"
	return "ok"

func test_transit_simulation_ticks() -> String:
	var ticks_1 = Transit.calculate_transit_ticks(2, 1)
	if ticks_1 != 2:
		return "expected 2 ticks, got %d" % ticks_1

	var ticks_5 = Transit.calculate_transit_ticks(2, 5)
	if ticks_5 != 10:
		return "expected 10 ticks (2 rounds * 5 sub-ticks), got %d" % ticks_5
	return "ok"

func test_run_controller_arrival_food_decay_bulkheads_and_lethal_guard() -> String:
	# 1. Belt route (earth -> ceres, 3 rounds): 100 FOOD loses 15 units on arrival.
	var rc := RunController.new(null, 238, DoomsdayClock.new(36000, 0, 0, 0), {}, 4)
	rc.cr = 10000
	rc.docked_at = "earth"
	rc.cargo = {"FOOD": 100}
	var arrived_info: Array = []
	rc.transit_arrived.connect(func(info: Dictionary): arrived_info.append(info))
	if not bool(rc.depart("ceres")["ok"]):
		return "depart earth->ceres failed"
	rc._arrive()
	if int(rc.cargo.get("FOOD", 0)) != 85:
		return "expected 85 FOOD after 3-round belt arrival (15 decayed), got %d" % int(rc.cargo.get("FOOD", 0))
	if arrived_info.is_empty() or int(arrived_info[0].get("decayed_food", 0)) != 15:
		return "expected transit_arrived decayed_food=15, got %s" % str(arrived_info)

	# 2. Inner route (earth -> mars): 0 decay.
	var rc_inner := RunController.new(null, 238, DoomsdayClock.new(36000, 0, 0, 0), {}, 4)
	rc_inner.cr = 10000
	rc_inner.docked_at = "earth"
	rc_inner.cargo = {"FOOD": 100}
	if not bool(rc_inner.depart("mars")["ok"]):
		return "depart earth->mars failed"
	rc_inner._arrive()
	if int(rc_inner.cargo.get("FOOD", 0)) != 100:
		return "inner route must not decay FOOD, got %d" % int(rc_inner.cargo.get("FOOD", 0))

	# 3. Bulkheads T2 scales decay by loss_size_bps (7000 bps -> 15 * 7000 / 10000 = 10 lost).
	var rc_bh := RunController.new(null, 238, DoomsdayClock.new(36000, 0, 0, 0), {}, 4)
	rc_bh.cr = 10000
	rc_bh.docked_at = "earth"
	rc_bh.cargo = {"FOOD": 100}
	rc_bh.upgrades = Upgrades.new()
	rc_bh.upgrades.record_purchase(Upgrades.ID_BULKHEADS, 0)
	rc_bh.upgrades.record_purchase(Upgrades.ID_BULKHEADS, 35)
	if not bool(rc_bh.depart("ceres")["ok"]):
		return "depart with bulkheads failed"
	rc_bh._arrive()
	if int(rc_bh.cargo.get("FOOD", 0)) != 90:
		return "expected 90 FOOD with Bulkheads T2 (10 decayed), got %d" % int(rc_bh.cargo.get("FOOD", 0))

	# 4. Lethal headroom clamps arrival FOOD decay so spoilage never forces Chapter 11 alone.
	var rc_tight := RunController.new(null, 238, DoomsdayClock.new(36000, 0, 0, 0), {}, 4)
	rc_tight.cr = 100
	rc_tight.docked_at = "earth"
	rc_tight.cargo = {"FOOD": 100}
	var tight_info: Array = []
	rc_tight.transit_arrived.connect(func(info: Dictionary): tight_info.append(info))
	if not bool(rc_tight.depart("ceres")["ok"]):
		return "tight depart failed"
	var liq: int = int(rc_tight.assess()["liquidation_value"])
	rc_tight.doomsday.principal_debt = liq  # 0 headroom
	rc_tight._arrive()
	if int(rc_tight.cargo.get("FOOD", 0)) != 100 or bool(rc_tight.assess()["insolvent"]):
		return "lethal guard failed to clamp FOOD decay: food=%d insolvent=%s" % [int(rc_tight.cargo.get("FOOD", 0)), str(rc_tight.assess()["insolvent"])]
	if tight_info.is_empty() or not bool(tight_info[0].get("decay_clamped", false)):
		return "expected decay_clamped=true on zero headroom arrival: %s" % str(tight_info)
	return "ok"

func test_arrival_food_decay_uses_elapsed_ticks_not_rounded_rounds() -> String:
	# Thrusters T1 on earth->ceres (900 tpr): raw 2r = 1800 ticks * 0.85 = 1530 ticks (1.7 rounds, not ceili 2).
	# 100 FOOD * 0.05 * 1.7 = 8.5 -> floor 8 (previously 10 with ceili-rounded transit["rounds"] = 2).
	var rc := RunController.new(null, 265, DoomsdayClock.new(108000, 0, 0, 0), {}, 900)
	rc.cr = 10000
	rc.docked_at = "earth"
	rc.cargo = {"FOOD": 100}
	rc.upgrades = Upgrades.new()
	rc.upgrades.record_purchase(Upgrades.ID_THRUSTERS, 10)
	if not bool(rc.depart("ceres")["ok"]):
		return "T1 depart earth->ceres failed"
	if int(rc.transit["rounds"]) != 2 or int(rc.transit["arrive_tick"]) - int(rc.transit["depart_tick"]) != 1530:
		return "unexpected T1 transit timing: %s" % str(rc.transit)
	rc._arrive()
	if int(rc.cargo.get("FOOD", 0)) != 92:
		return "expected 92 FOOD (8 decayed over 1.7 elapsed rounds), got %d" % int(rc.cargo.get("FOOD", 0))

	# Thrusters T3 on earth->ceres (900 tpr): raw 1r = 900 ticks * 0.55 = 495 ticks (0.55 rounds, not ceili 1).
	# 100 FOOD * 0.05 * 0.55 = 2.75 -> floor 2 (previously 5 with ceili-rounded transit["rounds"] = 1).
	var rc3 := RunController.new(null, 266, DoomsdayClock.new(108000, 0, 0, 0), {}, 900)
	rc3.cr = 10000
	rc3.docked_at = "earth"
	rc3.cargo = {"FOOD": 100}
	rc3.upgrades = Upgrades.new()
	rc3.upgrades.record_purchase(Upgrades.ID_THRUSTERS, 10)
	rc3.upgrades.record_purchase(Upgrades.ID_THRUSTERS, 45)
	rc3.upgrades.record_purchase(Upgrades.ID_THRUSTERS, 85)
	if not bool(rc3.depart("ceres")["ok"]):
		return "T3 depart earth->ceres failed"
	rc3._arrive()
	if int(rc3.cargo.get("FOOD", 0)) != 98:
		return "expected 98 FOOD (2 decayed over 0.55 elapsed rounds), got %d" % int(rc3.cargo.get("FOOD", 0))
	return "ok"
