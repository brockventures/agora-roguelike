class_name Contracts
extends RefCounted
## Timed station-to-station delivery contracts engine (#216), ported from agora/contracts.py.
##
## Stations post freight charters asking the active corporation to haul `qty` units of `commodity`
## from `origin` to `destination` on or before `deadline_round` for an integer `reward_cr` payout.
## At most `max_active()` (default 2) contracts may be active at once. Docking at `destination`
## with the required cargo fulfills the contract (paying `reward_cr` and consuming the delivered
## units from the hold; optional partial delivery scales payout and remaining penalty pro-rata).
## Any active contract still unfulfilled once `current_round > deadline_round` expires overdue
## and assesses `penalty_cr` (25% novice rate on a corp's first lapse, 50% thereafter per #162).
## A Chapter 11 bankruptcy clears the failed corp's active contracts so a new corp starts clean.

const DATA_PATH: String = ContractsSchema.DATA_PATH
const BPS: int = ContractsSchema.BPS

const DEFAULT_POST_EVERY_ROUNDS: int = ContractsSchema.DEFAULT_POST_EVERY_ROUNDS
const DEFAULT_MAX_ACTIVE: int = ContractsSchema.DEFAULT_MAX_ACTIVE
const DEFAULT_MAX_OFFERS: int = ContractsSchema.DEFAULT_MAX_OFFERS
const DEFAULT_FIRST_PENALTY_BPS: int = ContractsSchema.DEFAULT_FIRST_PENALTY_BPS
const DEFAULT_PENALTY_BPS: int = ContractsSchema.DEFAULT_PENALTY_BPS
const DEFAULT_OVERSIZED_PROB_BPS: int = ContractsSchema.DEFAULT_OVERSIZED_PROB_BPS
const DEFAULT_MIN_MARGIN_CR: int = ContractsSchema.DEFAULT_MIN_MARGIN_CR
const DEFAULT_MIN_MARGIN_BPS: int = ContractsSchema.DEFAULT_MIN_MARGIN_BPS
const DEFAULT_MIN_PARTIAL_PENALTY_BPS: int = ContractsSchema.DEFAULT_MIN_PARTIAL_PENALTY_BPS
const DEFAULT_MIN_PARTIAL_PENALTY_CR: int = ContractsSchema.DEFAULT_MIN_PARTIAL_PENALTY_CR
const DEFAULT_STREAK_START_COUNT: int = ContractsSchema.DEFAULT_STREAK_START_COUNT
const DEFAULT_STREAK_STEP_BPS: int = ContractsSchema.DEFAULT_STREAK_STEP_BPS
const DEFAULT_STREAK_MAX_BPS: int = ContractsSchema.DEFAULT_STREAK_MAX_BPS

const MAX_LOADED_ROUND: int = ContractsSchema.MAX_LOADED_ROUND
const MAX_LOADED_QTY: int = ContractsSchema.MAX_LOADED_QTY
const MAX_LOADED_CR: int = ContractsSchema.MAX_LOADED_CR
const MAX_LOADED_CONTRACTS: int = ContractsSchema.MAX_LOADED_CONTRACTS

const LOT_STANDARD: String = ContractsSchema.LOT_STANDARD
const LOT_OVERSIZED: String = ContractsSchema.LOT_OVERSIZED
const LOT_FLASH: String = ContractsSchema.LOT_FLASH

## Synodic Flash-Contract bonus parameters when Transit.ALIGNMENT_WINDOWS opens (#235).
const FLASH_PREMIUM_BPS: int = ContractsSchema.FLASH_PREMIUM_BPS
const FLASH_QTY_LO: int = ContractsSchema.FLASH_QTY_LO
const FLASH_QTY_HI: int = ContractsSchema.FLASH_QTY_HI
const FLASH_DEADLINE_BUFFER_ROUNDS: int = ContractsSchema.FLASH_DEADLINE_BUFFER_ROUNDS

const STATUS_AVAILABLE: String = ContractsSchema.STATUS_AVAILABLE
const STATUS_ACTIVE: String = ContractsSchema.STATUS_ACTIVE
const STATUS_FULFILLED: String = ContractsSchema.STATUS_FULFILLED
const STATUS_EXPIRED: String = ContractsSchema.STATUS_EXPIRED

## Open board offers awaiting acceptance.
var available: Array[Dictionary] = []
## Contracts accepted by the active corporation and not yet fulfilled or expired.
var active: Array[Dictionary] = []
## Contracts fulfilled by the active corporation during this corp's lifetime.
var fulfilled_count: int = 0
## Contracts allowed to expire overdue by the active corporation (drives first-lapse discount).
var expired_count: int = 0
## Monotonic sequence counter for deterministic contract IDs.
var next_seq: int = 1
## When true, RunController round ticks also auto-post seeded board offers every post_every_rounds().
var auto_post_offers: bool = false


# --- Schema & catalog delegators (ContractsSchema) ---

static func reset_cache() -> void:
	ContractsSchema.reset_cache()


static func load_data(path: String = DATA_PATH) -> Dictionary:
	return ContractsSchema.load_data(path)


static func post_every_rounds() -> int:
	return ContractsSchema.post_every_rounds()


static func max_active() -> int:
	return ContractsSchema.max_active()


static func max_offers() -> int:
	return ContractsSchema.max_offers()


static func first_penalty_bps() -> int:
	return ContractsSchema.first_penalty_bps()


static func penalty_bps() -> int:
	return ContractsSchema.penalty_bps()


static func oversized_prob_bps() -> int:
	return ContractsSchema.oversized_prob_bps()


## Novice survival (#162): first overdue contract costs first_penalty_bps (25%), later ones penalty_bps (50%).
static func penalty_bps_for_lapses(prior_lapses: int) -> int:
	return ContractsSchema.penalty_bps_for_lapses(prior_lapses)


static func penalty_for_reward(reward_cr: int, prior_lapses: int = 0) -> int:
	return ContractsSchema.penalty_for_reward(reward_cr, prior_lapses)


static func min_margin_cr() -> int:
	return ContractsSchema.min_margin_cr()


static func min_margin_bps() -> int:
	return ContractsSchema.min_margin_bps()


static func min_partial_penalty_bps() -> int:
	return ContractsSchema.min_partial_penalty_bps()


static func min_partial_penalty_cr() -> int:
	return ContractsSchema.min_partial_penalty_cr()


static func route_ev_floor(orig: String, dest: String, comm: String, qty: int) -> int:
	return ContractsSchema.route_ev_floor(orig, dest, comm, qty)


static func streak_bonus_bps(completed_count: int) -> int:
	return ContractsSchema.streak_bonus_bps(completed_count)


static func ids() -> Array[String]:
	return ContractsSchema.ids()


static func canonical_id(template_id: String) -> String:
	return ContractsSchema.canonical_id(template_id)


static func entry(template_id: String) -> Dictionary:
	return ContractsSchema.entry(template_id)


static func contract_name(template_id: String) -> String:
	return ContractsSchema.contract_name(template_id)


static func contract_summary(template_id: String) -> String:
	return ContractsSchema.contract_summary(template_id)


static func catalog() -> Array[Dictionary]:
	return ContractsSchema.catalog()


static func cheapest_station_for(commodity: String) -> String:
	return ContractsSchema.cheapest_station_for(commodity)


static func make_contract(
	commodity: String,
	qty: int,
	origin: String,
	destination: String,
	reward_cr: int,
	penalty_cr: int,
	deadline_round: int,
	contract_id: String = "",
	posted_round: int = 0,
	lot_type: String = LOT_STANDARD
) -> Dictionary:
	return ContractsSchema.make_contract(
		commodity, qty, origin, destination, reward_cr, penalty_cr,
		deadline_round, contract_id, posted_round, lot_type
	)


static func sanitize_contract(raw, prior_lapses: int = 0) -> Dictionary:
	return ContractsSchema.sanitize_contract(raw, prior_lapses)


static func opening_alignment_windows(round_num: int) -> Array[Dictionary]:
	return ContractsSchema.opening_alignment_windows(round_num)


# ==============================================================================
# Instance State & Deterministic Contract Lifecycle
# ==============================================================================

func is_empty() -> bool:
	return active.is_empty() and available.is_empty() and fulfilled_count == 0 and expired_count == 0 and not auto_post_offers


func has_any() -> bool:
	return not is_empty()


func has_active() -> bool:
	return not active.is_empty()


func active_contracts() -> Array[Dictionary]:
	var snap: Array[Dictionary] = []
	for c in active:
		snap.append(c.duplicate(true))
	return snap


func available_contracts() -> Array[Dictionary]:
	var snap: Array[Dictionary] = []
	for o in available:
		snap.append(o.duplicate(true))
	return snap


func get_active(contract_id: String) -> Dictionary:
	var target: String = contract_id.strip_edges()
	if target == "":
		return {}
	for c in active:
		if str(c.get("id", "")) == target:
			return c.duplicate(true)
	return {}


func _alloc_id(prefix: String = "c") -> String:
	while true:
		var candidate: String = "%s_%d" % [prefix, next_seq]
		next_seq += 1
		if not _id_in_use(candidate):
			return candidate
	return "%s_%d" % [prefix, next_seq]


func _id_in_use(cid: String) -> bool:
	for c in active:
		if str(c.get("id", "")) == cid:
			return true
	for o in available:
		if str(o.get("id", "")) == cid:
			return true
	return false


## Instantiates a concrete offer Dictionary from a contracts.json archetype id and posts it to `available`.
func post_from_template(template_id: String, current_round: int = 0) -> Dictionary:
	var canon: String = canonical_id(template_id)
	var row: Dictionary = ContractsSchema.raw_entry(canon)
	if row.is_empty():
		return {}
	var rnd: int = clampi(current_round, 0, MAX_LOADED_ROUND)
	var lead: int = maxi(1, CoreUtils.int_or(row.get("deadline_rounds", 8), 8))
	var reward: int = maxi(1, CoreUtils.int_or(row.get("reward_cr", 1000), 1000))
	var pen: int = penalty_for_reward(reward, expired_count)
	var cid: String = _alloc_id("k_%s_r%d" % [canon, rnd])
	var offer: Dictionary = sanitize_contract({
		"id": cid,
		"template_id": canon,
		"commodity": str(row.get("commodity", "")),
		"qty": CoreUtils.int_or(row.get("qty", 40), 40),
		"origin": str(row.get("origin", "")),
		"destination": str(row.get("destination", "")),
		"reward_cr": reward,
		"penalty_cr": pen,
		"deadline_round": rnd + lead,
		"posted_round": rnd,
		"lot_type": str(row.get("lot_type", LOT_STANDARD)),
		"status": STATUS_AVAILABLE,
	}, expired_count)
	if offer.is_empty():
		return {}
	_push_offer(offer)
	return offer.duplicate(true)


## Posts an explicit contract offer Dictionary onto `available`. Returns the normalized copy or {}.
func post_offer(raw_offer: Dictionary, current_round: int = 0) -> Dictionary:
	var norm: Dictionary = sanitize_contract(raw_offer, expired_count)
	if norm.is_empty():
		return {}
	var rnd: int = clampi(current_round, 0, MAX_LOADED_ROUND)
	if int(norm["deadline_round"]) < rnd:
		return {}
	if str(norm["id"]) == "" or _id_in_use(str(norm["id"])):
		norm["id"] = _alloc_id("offer")
	norm["status"] = STATUS_AVAILABLE
	if not raw_offer.has("posted_round"):
		norm["posted_round"] = mini(rnd, int(norm["deadline_round"]))
	_push_offer(norm)
	return norm.duplicate(true)


func _push_offer(offer: Dictionary) -> void:
	available.append(offer)
	var cap: int = max_offers()
	while available.size() > cap:
		available.pop_front()


## Deterministically generates and posts one station-to-station contract offer for `(run_seed, current_round)`.
## Mirrors agora/contracts.py:_post_locked using StableHash + NativeDrawSource so saves never need RNG state.
func generate_offer(run_seed: int, current_round: int = 0) -> Dictionary:
	var data: Dictionary = load_data()
	var rnd: int = clampi(current_round, 0, MAX_LOADED_ROUND)
	var seq_num: int = maxi(1, next_seq)
	var draw := NativeDrawSource.new(StableHash.hash32("contracts-%d-%d-%d" % [run_seed, rnd, seq_num]))

	var comm: String = str(draw.choice(Transit.COMMODITIES))
	var orig: String = cheapest_station_for(comm)
	var dest_choices: Array[String] = []
	for st in Transit.STATIONS:
		if st != orig:
			dest_choices.append(st)
	var dest: String = str(draw.choice(dest_choices))

	var is_oversized: bool = draw.randint(0, BPS - 1) < oversized_prob_bps()
	var qty_bounds: Vector2i = ContractsSchema.pair_bounds(
		data,
		"oversized_qty" if is_oversized else "standard_qty",
		90 if is_oversized else 25,
		180 if is_oversized else 65
	)
	var dl_bounds: Vector2i = ContractsSchema.pair_bounds(
		data,
		"oversized_deadline_rounds" if is_oversized else "standard_deadline_rounds",
		10 if is_oversized else 6,
		16 if is_oversized else 10
	)
	var prem_bounds: Vector2i = ContractsSchema.pair_bounds(
		data,
		"oversized_premium_bps" if is_oversized else "standard_premium_bps",
		15000 if is_oversized else 13000,
		18500 if is_oversized else 16000
	)

	var qty: int = draw.randint(qty_bounds.x, qty_bounds.y)
	var lead_rounds: int = draw.randint(dl_bounds.x, dl_bounds.y)
	var prem_bps: int = draw.randint(prem_bounds.x, prem_bounds.y)
	var base_px: float = float(Transit.BASE_PRICES.get(dest, {}).get(comm, 10.0))
	var unit_px: int = maxi(1, Transit.py_round(base_px * float(prem_bps) / float(BPS)))
	var reward: int = maxi(qty * unit_px, route_ev_floor(orig, dest, comm, qty))
	var pen: int = penalty_for_reward(reward, expired_count)
	var cid: String = _alloc_id("k_r%d_%s" % [rnd, dest.substr(0, 2)])

	var offer: Dictionary = sanitize_contract({
		"id": cid,
		"commodity": comm,
		"qty": qty,
		"origin": orig,
		"destination": dest,
		"reward_cr": reward,
		"penalty_cr": pen,
		"deadline_round": rnd + lead_rounds,
		"posted_round": rnd,
		"lot_type": LOT_OVERSIZED if is_oversized else LOT_STANDARD,
		"status": STATUS_AVAILABLE,
	}, expired_count)
	_push_offer(offer)
	return offer.duplicate(true)


## Posts a scheduled board offer on cadence rounds (`round_num > 0 and round_num % post_every_rounds() == 0`).
func post_round_offers(round_num: int, run_seed: int = 0) -> Array[Dictionary]:
	var posted_list: Array[Dictionary] = []
	if round_num > 0 and (round_num % post_every_rounds()) == 0:
		var offer: Dictionary = generate_offer(run_seed, round_num)
		if not offer.is_empty():
			posted_list.append(offer)
	return posted_list


## Generates and posts one high-premium Synodic Flash-Contract along an opening alignment corridor (#235).
func generate_flash_offer(corridor_window: Dictionary, run_seed: int, current_round: int) -> Dictionary:
	var routes = corridor_window.get("routes", [])
	if not (routes is Array) or (routes as Array).is_empty():
		return {}
	var profitable_candidates: Array[Dictionary] = []
	var positive_candidates: Array[Dictionary] = []
	for pair in (routes as Array):
		if not (pair is Array) or (pair as Array).size() < 2:
			continue
		var orig: String = str(pair[0]).strip_edges().to_lower()
		var dest: String = str(pair[1]).strip_edges().to_lower()
		if orig == dest or not Transit.STATIONS.has(orig) or not Transit.STATIONS.has(dest):
			continue
		var rt = Transit.get_route(orig, dest, 0)
		if rt == null:
			continue
		var base_rounds: int = int(rt.get("base_rounds", rt["rounds"]))
		var base_fuel: int = int(rt.get("base_fuel", rt["fuel"]))
		var fuel_px: float = float(Transit.BASE_PRICES.get(orig, {}).get("FUEL", 15.0))
		var fuel_cost: int = int(ceil(fuel_px * float(base_fuel)))
		var toll_cr: int = Transit.calculate_toll(orig, dest)
		var est_route_cost: float = float(fuel_cost + toll_cr)
		for comm in Transit.COMMODITIES:
			var orig_base_px: float = float(Transit.BASE_PRICES.get(orig, {}).get(comm, 10.0))
			var dest_base_px: float = float(Transit.BASE_PRICES.get(dest, {}).get(comm, 10.0))
			var unit_px: int = maxi(1, Transit.py_round(dest_base_px * float(FLASH_PREMIUM_BPS) / float(BPS)))
			if float(unit_px) <= orig_base_px:
				continue
			var cand: Dictionary = {
				"orig": orig,
				"dest": dest,
				"comm": comm,
				"unit_px": unit_px,
				"base_rounds": base_rounds,
			}
			positive_candidates.append(cand)
			if (float(unit_px) - orig_base_px) * float(FLASH_QTY_LO) > est_route_cost:
				profitable_candidates.append(cand)
	var candidates: Array[Dictionary] = profitable_candidates if not profitable_candidates.is_empty() else positive_candidates
	if candidates.is_empty():
		return {}
	var corr_id: String = str(corridor_window.get("corridor_id", "corridor")).strip_edges().to_lower()
	var rnd: int = clampi(current_round, 0, MAX_LOADED_ROUND)
	var draw := NativeDrawSource.new(StableHash.hash32("flash-contract-%d-%d-%s" % [run_seed, rnd, corr_id]))
	var pick: Dictionary = draw.choice(candidates)
	var orig: String = str(pick["orig"])
	var dest: String = str(pick["dest"])
	var comm: String = str(pick["comm"])
	var unit_px: int = int(pick["unit_px"])
	var base_rounds: int = int(pick["base_rounds"])
	var qty: int = draw.randint(FLASH_QTY_LO, FLASH_QTY_HI)
	var offsets = corridor_window.get("window_offsets", [])
	var win_len: int = (offsets as Array).size() if offsets is Array else 2
	var lead_rounds: int = maxi(4, win_len + 3) if base_rounds >= 3 else maxi(3, win_len + 2)
	var reward: int = qty * unit_px
	var pen: int = penalty_for_reward(reward, expired_count)
	var cid: String = _alloc_id("kf_r%d_%s" % [rnd, corr_id])
	var offer: Dictionary = sanitize_contract({
		"id": cid,
		"commodity": comm,
		"qty": qty,
		"origin": orig,
		"destination": dest,
		"reward_cr": reward,
		"penalty_cr": pen,
		"deadline_round": rnd + lead_rounds,
		"posted_round": rnd,
		"lot_type": LOT_FLASH,
		"corridor_id": corr_id,
		"status": STATUS_AVAILABLE,
	}, expired_count)
	if offer.is_empty():
		return {}
	_push_offer(offer)
	return offer.duplicate(true)


## Posts bonus Synodic Flash-Contract offers for any alignment windows opening on `round_num`.
func post_flash_offers(round_num: int, run_seed: int = 0) -> Array[Dictionary]:
	var posted_list: Array[Dictionary] = []
	for w in opening_alignment_windows(round_num):
		var offer: Dictionary = generate_flash_offer(w, run_seed, round_num)
		if not offer.is_empty():
			posted_list.append(offer)
	return posted_list


## Pure eligibility check for accepting `contract_or_id` (an offer ID in `available`, a template ID,
## or a contract Dictionary) at `current_round`.
## Refusal reasons: RUN_OVER, NOT_FOUND, INVALID_CONTRACT, ALREADY_ACTIVE, EXPIRED, MAX_ACTIVE.
func can_accept(contract_or_id, current_round: int = 0, run_over: bool = false) -> Dictionary:
	var res: Dictionary = {
		"ok": false,
		"reason": "",
		"contract": {},
	}
	if run_over:
		res["reason"] = "RUN_OVER"
		return res

	var candidate: Dictionary = {}
	if contract_or_id is String:
		var key: String = (contract_or_id as String).strip_edges()
		if key == "":
			res["reason"] = "NOT_FOUND"
			return res
		for c_act in active:
			if str(c_act.get("id", "")) == key:
				res["reason"] = "ALREADY_ACTIVE"
				return res
		for o in available:
			if str(o.get("id", "")) == key:
				candidate = o.duplicate(true)
				break
		if candidate.is_empty():
			res["reason"] = "NOT_FOUND"
			return res
	elif contract_or_id is Dictionary:
		candidate = sanitize_contract(contract_or_id, expired_count)
		if candidate.is_empty():
			res["reason"] = "INVALID_CONTRACT"
			return res
		var cid: String = str(candidate.get("id", ""))
		if cid != "":
			for c_act in active:
				if str(c_act.get("id", "")) == cid:
					res["reason"] = "ALREADY_ACTIVE"
					return res
	else:
		res["reason"] = "INVALID_CONTRACT"
		return res

	if int(candidate["deadline_round"]) < current_round:
		res["reason"] = "EXPIRED"
		res["contract"] = candidate
		return res
	if active.size() >= max_active():
		res["reason"] = "MAX_ACTIVE"
		res["contract"] = candidate
		return res

	res["ok"] = true
	res["contract"] = candidate
	return res


## Accepts an open contract offer (by ID from `available` or by Dictionary) into `active`.
## Returns {"ok": bool, "reason": String, "contract": Dictionary}; mutates nothing on failure.
## When `current_station` is provided, `origin_visited` is true only if accepted at `origin`;
## otherwise it stays false until `mark_origin_visited(origin)` is called post-accept.
func accept_contract(contract_or_id, current_round: int = 0, run_over: bool = false, current_station: String = "") -> Dictionary:
	var check: Dictionary = can_accept(contract_or_id, current_round, run_over)
	if not bool(check["ok"]):
		return check
	var entry_dict: Dictionary = (check["contract"] as Dictionary).duplicate(true)
	var cid: String = str(entry_dict.get("id", ""))
	var from_board: bool = false
	if cid == "":
		cid = _alloc_id("c")
		entry_dict["id"] = cid
	else:
		for i in range(available.size() - 1, -1, -1):
			if str(available[i].get("id", "")) == cid:
				available.remove_at(i)
				from_board = true
				break
	var rnd: int = clampi(current_round, 0, MAX_LOADED_ROUND)
	entry_dict["accepted_round"] = rnd
	var orig_posted: int = int(entry_dict.get("posted_round", 0))
	var orig_deadline: int = int(entry_dict["deadline_round"])
	if orig_posted > orig_deadline:
		orig_posted = orig_deadline
		entry_dict["posted_round"] = orig_posted
	# Refresh board/explicitly-posted offer deadlines relative to accepted_round so offers
	# sitting on the board still grant their full delivery window upon acceptance.
	# Synodic Flash Contracts retain their original alignment-window deadline.
	if str(entry_dict.get("lot_type", "")) != LOT_FLASH and rnd > orig_posted and (from_board or orig_posted > 0):
		var lead_rounds: int = maxi(1, orig_deadline - orig_posted)
		entry_dict["deadline_round"] = mini(MAX_LOADED_ROUND, rnd + lead_rounds)
	var st: String = current_station.strip_edges().to_lower()
	if st != "":
		entry_dict["origin_visited"] = (st == str(entry_dict["origin"]))
	else:
		entry_dict["origin_visited"] = bool(entry_dict.get("origin_visited", false))
	entry_dict["status"] = STATUS_ACTIVE
	active.append(entry_dict)
	return {
		"ok": true,
		"reason": "",
		"contract": entry_dict.duplicate(true),
	}


## Marks active contracts whose `origin` matches `station` as having visited their origin.
## Returns the count of contracts newly marked.
func mark_origin_visited(station: String) -> int:
	var st: String = station.strip_edges().to_lower()
	if st == "" or not Transit.STATIONS.has(st) or active.is_empty():
		return 0
	var marked: int = 0
	for c in active:
		if str(c.get("origin", "")) == st and not bool(c.get("origin_visited", false)):
			c["origin_visited"] = true
			marked += 1
	return marked


## Fulfills active contracts whose `destination` matches `station`, `origin_visited` is true,
## and `deadline_round >= current_round`, deducting delivered units from `cargo` in place.
## By default (`allow_partial == false`), a contract fulfills when `cargo[commodity] >= qty_remaining`.
## When `allow_partial == true`, partial cargo delivers pro-rata (agora/contracts.py oversized haul parity).
func fulfill_at_station(
	station: String,
	cargo: Dictionary,
	current_round: int = 0,
	allow_partial: bool = false
) -> Dictionary:
	var fulfilled_list: Array[Dictionary] = []
	var partial_list: Array[Dictionary] = []
	var total_reward: int = 0
	var total_streak_bonus: int = 0
	var st: String = station.strip_edges().to_lower()
	if st == "" or not Transit.STATIONS.has(st) or active.is_empty():
		return {
			"fulfilled": fulfilled_list,
			"partial": partial_list,
			"reward_cr": 0,
			"streak_bonus_cr": 0,
			"count": 0,
		}

	var rnd: int = clampi(current_round, 0, MAX_LOADED_ROUND)
	var remaining_active: Array[Dictionary] = []
	for c in active:
		if str(c["destination"]) != st or int(c["deadline_round"]) < rnd or not bool(c.get("origin_visited", false)):
			remaining_active.append(c)
			continue
		var comm: String = str(c["commodity"])
		var have: int = maxi(0, CoreUtils.int_or(cargo.get(comm, 0), 0))
		var rem: int = maxi(0, int(c["qty_remaining"]))
		if rem <= 0:
			continue
		if have >= rem:
			var left_hold: int = have - rem
			if left_hold > 0:
				cargo[comm] = left_hold
			else:
				cargo.erase(comm)
			var base_paid: int = maxi(0, int(c["reward_cr"]))
			fulfilled_count += 1
			var s_bps: int = streak_bonus_bps(fulfilled_count)
			var streak_bonus: int = (base_paid * s_bps / BPS) if (base_paid > 0 and s_bps > 0) else 0
			var paid: int = base_paid + streak_bonus
			total_reward += paid
			total_streak_bonus += streak_bonus
			var done_copy: Dictionary = c.duplicate(true)
			done_copy["qty_delivered"] = int(c["qty"])
			done_copy["qty_remaining"] = 0
			done_copy["status"] = STATUS_FULFILLED
			done_copy["fulfilled_round"] = rnd
			done_copy["streak_bonus_cr"] = streak_bonus
			done_copy["reward_paid"] = paid
			fulfilled_list.append(done_copy)
		elif allow_partial and have > 0:
			cargo.erase(comm)
			var cur_reward: int = maxi(0, int(c["reward_cr"]))
			var cur_pen: int = maxi(0, int(c["penalty_cr"]))
			var paid_part: int = cur_reward * have / rem
			var pen_part: int = cur_pen * have / rem
			var rem_pen: int = maxi(0, cur_pen - pen_part)
			if cur_pen > 0:
				var pen_floor: int = maxi(1, mini(cur_pen, maxi(min_partial_penalty_cr(), cur_pen * min_partial_penalty_bps() / BPS)))
				rem_pen = maxi(rem_pen, pen_floor)
			c["qty_delivered"] = int(c["qty_delivered"]) + have
			c["qty_remaining"] = rem - have
			c["reward_cr"] = maxi(0, cur_reward - paid_part)
			c["penalty_cr"] = rem_pen
			total_reward += paid_part
			var part_copy: Dictionary = c.duplicate(true)
			part_copy["delivered_now"] = have
			part_copy["reward_paid"] = paid_part
			partial_list.append(part_copy)
			remaining_active.append(c)
		else:
			remaining_active.append(c)

	active = remaining_active
	return {
		"fulfilled": fulfilled_list,
		"partial": partial_list,
		"reward_cr": total_reward,
		"streak_bonus_cr": total_streak_bonus,
		"count": fulfilled_list.size(),
	}


## Expires overdue contracts (`deadline_round < current_round`).
## Unaccepted board offers in `available` are pruned without penalty; overdue player contracts in
## `active` are removed, increment `expired_count`, and sum their `penalty_cr`.
func expire_overdue(current_round: int) -> Dictionary:
	var expired_list: Array[Dictionary] = []
	var expired_offers: Array[String] = []
	var total_penalty: int = 0
	var rnd: int = clampi(current_round, 0, MAX_LOADED_ROUND)

	var kept_offers: Array[Dictionary] = []
	for o in available:
		if int(o["deadline_round"]) < rnd:
			expired_offers.append(str(o.get("id", "")))
		else:
			kept_offers.append(o)
	available = kept_offers

	var kept_active: Array[Dictionary] = []
	for c in active:
		if int(c["deadline_round"]) < rnd:
			var pen: int = maxi(0, int(c["penalty_cr"]))
			var escalated_pen: int = penalty_for_reward(int(c.get("reward_cr", 0)), expired_count)
			if expired_count > 0 and escalated_pen > pen:
				pen = escalated_pen
			total_penalty += pen
			expired_count += 1
			var exp_copy: Dictionary = c.duplicate(true)
			exp_copy["penalty_cr"] = pen
			exp_copy["status"] = STATUS_EXPIRED
			exp_copy["expired_round"] = rnd
			expired_list.append(exp_copy)
		else:
			kept_active.append(c)
	active = kept_active

	return {
		"expired": expired_list,
		"expired_offers": expired_offers,
		"penalty_cr": total_penalty,
		"count": expired_list.size(),
	}


## Clears active corporation obligations when a Chapter 11 bankruptcy founds a new corporation.
func reset_for_new_corp() -> void:
	available.clear()
	active.clear()
	fulfilled_count = 0
	expired_count = 0


func to_dict() -> Dictionary:
	var avail_out: Array = []
	for o in available:
		avail_out.append(ContractsSchema.serialize_entry(o, STATUS_AVAILABLE))
	var active_out: Array = []
	for c in active:
		active_out.append(ContractsSchema.serialize_entry(c, STATUS_ACTIVE))
	var serialized: Dictionary = {
		"available": avail_out,
		"active": active_out,
		"fulfilled_count": clampi(fulfilled_count, 0, MAX_LOADED_ROUND),
		"expired_count": clampi(expired_count, 0, MAX_LOADED_ROUND),
		"next_seq": clampi(next_seq, 1, MAX_LOADED_ROUND),
	}
	if auto_post_offers:
		serialized["auto_post_offers"] = true
	return serialized


static func from_dict(raw) -> Contracts:
	var inst := Contracts.new()
	if not (raw is Dictionary):
		return inst
	var d: Dictionary = raw
	inst.fulfilled_count = clampi(CoreUtils.int_or(d.get("fulfilled_count", 0), 0), 0, MAX_LOADED_ROUND)
	inst.expired_count = clampi(CoreUtils.int_or(d.get("expired_count", 0), 0), 0, MAX_LOADED_ROUND)
	inst.next_seq = clampi(CoreUtils.int_or(d.get("next_seq", 1), 1), 1, MAX_LOADED_ROUND)
	var ap = d.get("auto_post_offers", false)
	inst.auto_post_offers = (ap is bool) and ap

	var seen_ids: Dictionary = {}
	var raw_active = d.get("active", [])
	if raw_active is Array:
		var cap_act: int = max_active()
		for item in raw_active:
			if inst.active.size() >= cap_act:
				break
			var norm_act: Dictionary = sanitize_contract(item, inst.expired_count)
			if norm_act.is_empty():
				continue
			var cid: String = str(norm_act.get("id", ""))
			if cid == "" or seen_ids.has(cid):
				cid = inst._alloc_id("c")
				norm_act["id"] = cid
			seen_ids[cid] = true
			norm_act["status"] = STATUS_ACTIVE
			inst.active.append(norm_act)

	var raw_avail = d.get("available", [])
	if raw_avail is Array:
		for item in raw_avail:
			if inst.available.size() >= MAX_LOADED_CONTRACTS:
				break
			var norm_av: Dictionary = sanitize_contract(item, inst.expired_count)
			if norm_av.is_empty():
				continue
			var oid: String = str(norm_av.get("id", ""))
			if oid == "" or seen_ids.has(oid):
				continue
			seen_ids[oid] = true
			norm_av["status"] = STATUS_AVAILABLE
			inst.available.append(norm_av)
		var offer_cap: int = max_offers()
		while inst.available.size() > offer_cap:
			inst.available.pop_front()

	return inst
