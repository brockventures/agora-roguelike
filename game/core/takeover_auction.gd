class_name TakeoverAuction
extends RefCounted
## Sealed-bid uniform-price distress auction clearing, bidding, recapture, and HUD read model (#268).
##
## Extracted from Takeover so auction mechanics and deterministic tie-break helpers live in
## one focused module while Takeover preserves thin delegators for all existing callers.


## The player's standing bid on baron `id` as {qty, px}, {} when none.
static func player_bid(w: Barons, id: String) -> Dictionary:
	var s: BaronState = w.state(id)
	if s == null:
		return {}
	var b = s.scratch.get("bids", null)
	if b is Dictionary and (b as Dictionary).get(Takeover.PLAYER, null) is Dictionary:
		var pb: Dictionary = b[Takeover.PLAYER]
		if int(pb.get("qty", 0)) > 0:
			return {"qty": int(pb["qty"]), "px": int(pb.get("px", 0))}
	return {}


## Legacy 3-arg tie-break comparator: highest price first, then sorted buyer id.
static func _legacy_bid_less(x: Dictionary, y: Dictionary) -> bool:
	if int(x["max_price"]) != int(y["max_price"]):
		return int(x["max_price"]) > int(y["max_price"])
	return str(x["buyer"]) < str(y["buyer"])


## Deterministic hash-seeded tie-break within a price tier so `"player"` carries no
## alphabetical handicap against rival fleet ids.
static func _tier_bid_less(x: Dictionary, y: Dictionary, round_num: int) -> bool:
	var hx: int = StableHash.hash32("fill-%d-%s" % [round_num, str(x["buyer"])])
	var hy: int = StableHash.hash32("fill-%d-%s" % [round_num, str(y["buyer"])])
	if hx != hy:
		return hx < hy
	return str(x["buyer"]) < str(y["buyer"])


## Allocates `left` shares across a tied `tier` using pro-rata largest-remainder rounding.
static func _allocate_tier_pro_rata(tier: Array, left: int) -> Array:
	var tier_demand: int = 0
	for b in tier:
		tier_demand += int(b["qty"])
	var fills: Array = []
	if tier_demand <= left:
		for b in tier:
			fills.append({"buyer": str(b["buyer"]), "qty": int(b["qty"])})
		return fills
	var alloc: Array = []
	var given: int = 0
	for b in tier:
		var q: int = int(b["qty"])
		var num: int = left * q
		var share: int = num / tier_demand
		var rem: int = num % tier_demand
		alloc.append({"buyer": str(b["buyer"]), "qty": share, "rem": rem})
		given += share
	var extra: int = left - given
	if extra > 0:
		var idx_order: Array = []
		for i in alloc.size():
			idx_order.append(i)
		idx_order.sort_custom(func(i, j) -> bool:
			var ri: int = int(alloc[i]["rem"])
			var rj: int = int(alloc[j]["rem"])
			if ri != rj:
				return ri > rj
			return i < j)
		for k in mini(extra, idx_order.size()):
			alloc[int(idx_order[k])]["qty"] = int(alloc[int(idx_order[k])]["qty"]) + 1
	for a in alloc:
		var n: int = int(a["qty"])
		if n > 0:
			fills.append({"buyer": str(a["buyer"]), "qty": n})
	return fills


## Fills `bids` ({buyer, qty, max_price}) against a lot of `lot` shares with reserve `reserve`:
## highest price first, bids under the reserve (or under 1 CR) ignored.
## When `round_num >= 0` (every live auction clearing passes `round_num`), tied price tiers
## allocate pro rata with largest-remainder rounding and a deterministic hash-seeded tie-break
## (`StableHash.hash32("fill-<round>-<buyer>")`) so `"player"` carries no alphabetical handicap
## against rival fleet ids (`blackwater_lines`, `ember_haulage`, `kessler_freight`).
## With `round_num < 0` (legacy 3-arg callers), ties break by sorted buyer id.
## Every winner pays one price: the lowest winning bid when the lot is oversubscribed, else the
## reserve (at least 1). Returns {price, fills: [{buyer, qty}], sold}.
static func fill(bids: Array, lot: int, reserve: int, round_num: int = -1) -> Dictionary:
	var floor_px: int = maxi(1, reserve)
	var eligible: Array = []
	var demand: int = 0
	for b in bids:
		if int(b["qty"]) > 0 and int(b["max_price"]) >= floor_px:
			eligible.append(b)
			demand += int(b["qty"])
	var fills: Array = []
	var left: int = lot
	var lowest: int = floor_px
	if round_num < 0:
		eligible.sort_custom(_legacy_bid_less)
		for b in eligible:
			if left <= 0:
				break
			var n: int = mini(int(b["qty"]), left)
			fills.append({"buyer": str(b["buyer"]), "qty": n})
			lowest = int(b["max_price"])
			left -= n
		return {"price": lowest if demand > lot else floor_px, "fills": fills, "sold": lot - left}
	# Group by max_price descending so each tied tier allocates fairly pro rata.
	var tiers: Dictionary = {}
	for b in eligible:
		var px: int = int(b["max_price"])
		if not tiers.has(px):
			tiers[px] = []
		(tiers[px] as Array).append(b)
	var prices: Array = tiers.keys()
	prices.sort_custom(func(x, y) -> bool: return int(x) > int(y))
	for px in prices:
		if left <= 0:
			break
		var tier: Array = tiers[px]
		tier.sort_custom(func(x, y) -> bool: return _tier_bid_less(x, y, round_num))
		lowest = int(px)
		var tier_fills: Array = _allocate_tier_pro_rata(tier, left)
		for tf in tier_fills:
			fills.append(tf)
			left -= int(tf["qty"])
	return {"price": lowest if demand > lot else floor_px, "fills": fills, "sold": lot - left}


## Clears the standing lot of baron `id` at the round boundary. Pays the fleets' CR, moves the
## shares, takes the baron if a winner reaches its threshold. A player bid the player can no
## longer afford (or that would leave the corp insolvent, Ryan's rule) is cut down, then
## dropped, and the lot re-cleared without it. Records the last clearing in
## `scratch["last_clear"]`. Returns events: "auction" then the usual "shares"/"takeover".
static func clear_lot(w: Barons, id: String, round_num: int, rc: RunController) -> Array:
	var events: Array = []
	var s: BaronState = w.state(id)
	if s == null:
		return events
	var d = s.scratch.get("distress", null)
	if not (d is Dictionary) or s.holder != "" or int(d.get("qty", 0)) <= 0:
		s.scratch.erase("bids")
		return events
	var forced: bool = int(d.get("forced", 0)) == 1
	var reserve: int = int(d["px"])
	var lot: int = int(d["qty"])
	var bids: Array = Rivals.bids(w, id, round_num, reserve, lot, rc, forced)
	var pb: Dictionary = player_bid(w, id)
	var pq: int = 0
	if not pb.is_empty() and rc != null:
		pq = mini(int(pb["qty"]), maxi(1, Takeover.threshold_for(w, Takeover.PLAYER, rc) - Takeover.shares_of(w, id, Takeover.PLAYER)))
	var res: Dictionary = {}
	for _i in 6:
		var all: Array = bids.duplicate()
		if pq > 0:
			all.append({"buyer": Takeover.PLAYER, "qty": pq, "max_price": int(pb["px"])})
		res = fill(all, lot, reserve, round_num)
		var won: int = 0
		for f in res["fills"]:
			if str(f["buyer"]) == Takeover.PLAYER:
				won = int(f["qty"])
		if won <= 0:
			break
		var px: int = int(res["price"])
		var afford: int = maxi(0, rc.cr) / px
		if won > afford:
			pq = afford
			continue
		var snap: Dictionary = rc.snapshot()
		snap["cr"] = rc.cr - won * px
		if bool(Chapter11.assess(snap, rc.haircut_bps())["insolvent"]):
			pq = 0
			continue
		break
	s.scratch.erase("bids")
	s.scratch.erase("distress")
	var price: int = int(res.get("price", 0))
	if int(res.get("sold", 0)) <= 0:
		return events
	var winners: Array = []
	for f in res["fills"]:
		if str(f["buyer"]) == Takeover.PLAYER and pq <= 0:
			continue
		winners.append(f)
	events.append({"kind": "auction", "baron": id, "px": price, "qty": int(res["sold"]), "reserve": reserve, "forced": forced, "winners": winners})
	s.scratch["last_clear"] = {"round": round_num, "px": price, "qty": int(res["sold"]), "forced": 1 if forced else 0}
	for f in winners:
		if s.holder != "":
			break  # a winner already took the baron: the rest of the lot is off the table
		var buyer: String = str(f["buyer"])
		var n: int = int(f["qty"])
		if buyer != Takeover.PLAYER:
			var fl: RivalFleet = w.rival(buyer)
			n = mini(n, maxi(0, fl.cr) / price)
			if n <= 0:
				continue
			fl.cr -= n * price
		events.append_array(Takeover._transfer(w, id, buyer, n, price, rc, false, forced))
	return events


## The player's sealed bid for baron `id`'s standing lot: up to `n` shares (the lot, and no
## more than the threshold needs) paying at most `max_price` a share. Replaces an earlier bid.
## Cash is not held; the clearing re-checks it. {ok, reason, n, max_price, cost, held, events}.
## Refused: HELD, NO_OFFER, BELOW_RESERVE, NO_CR (not even one share at the reserve),
## WOULD_BANKRUPT (the spend at the reserve would leave the corp insolvent).
static func bid(w: Barons, id: String, rc: RunController, n: int, max_price: int) -> Dictionary:
	var out: Dictionary = {"ok": false, "reason": "", "n": 0, "max_price": 0, "cost": 0, "held": 0, "events": []}
	var s: BaronState = w.state(id)
	if s == null:
		out["reason"] = "NO_OFFER"
		return out
	if s.holder != "":
		out["reason"] = "HELD"
		return out
	var o: Dictionary = Takeover.offer(w, id)
	if o.is_empty() or n <= 0:
		out["reason"] = "NO_OFFER"
		return out
	var floor_px: int = maxi(1, int(o["px"]))
	if max_price < floor_px:
		out["reason"] = "BELOW_RESERVE"
		return out
	var qty: int = mini(n, int(o["qty"]))
	qty = mini(qty, maxi(1, Takeover.threshold_for(w, Takeover.PLAYER, rc) - Takeover.shares_of(w, id, Takeover.PLAYER)))
	var cheapest: int = mini(qty, maxi(0, rc.cr) / floor_px)
	if cheapest <= 0:
		out["reason"] = "NO_CR"
		return out
	var snap: Dictionary = rc.snapshot()
	snap["cr"] = rc.cr - cheapest * floor_px  # the least the bid can cost
	if bool(Chapter11.assess(snap, rc.haircut_bps())["insolvent"]):
		out["reason"] = "WOULD_BANKRUPT"
		return out
	var bids = s.scratch.get("bids", {})
	if not (bids is Dictionary):
		bids = {}
	bids[Takeover.PLAYER] = {"qty": qty, "px": max_price}
	s.scratch["bids"] = bids
	out["ok"] = true
	out["n"] = qty
	out["max_price"] = max_price
	out["held"] = Takeover.shares_of(w, id, Takeover.PLAYER)
	return out


## The read model the HUD draws for baron `id`: {stakes: [{bidder, shares, stake_bps, value}]
## (every holder, sorted by bidder id, plus the player), last_clear: {round, px, qty, forced} or
## {}, your_value, your_bid: {qty, px} or {}, lot: the standing offer or {}}.
static func auction_info(w: Barons, id: String, rc: RunController = null) -> Dictionary:
	var s: BaronState = w.state(id)
	if s == null:
		return {}
	var holders: Array = s.shares.keys()
	if not holders.has(Takeover.PLAYER):
		holders.append(Takeover.PLAYER)
	holders.sort()
	var stakes: Array = []
	for h in holders:
		stakes.append({
			"bidder": str(h),
			"shares": Takeover.shares_of(w, id, str(h)),
			"stake_bps": Takeover.stake_bps(w, id, str(h), rc),
			"value": Takeover.value_per_share(w, id, str(h), rc),
		})
	var lc = s.scratch.get("last_clear", null)
	var last: Dictionary = {}
	if lc is Dictionary:
		last = {"round": int(lc.get("round", 0)), "px": int(lc.get("px", 0)), "qty": int(lc.get("qty", 0)), "forced": int(lc.get("forced", 0)) == 1}
	return {
		"stakes": stakes,
		"last_clear": last,
		"your_value": Takeover.value_per_share(w, id, Takeover.PLAYER, rc),
		"your_bid": player_bid(w, id),
		"lot": Takeover.offer(w, id),
	}


## Recapture: the player tenders `offer_px` a share to fleet `fleet_id` for up to `n` of the
## shares it holds in baron `id` (not gated on the Hostile Buyout Line). The fleet sells when
## `offer_px` is at least its own valuation (value_per_share for its stake before the sale,
## control premium included), so the price is `ask` and recapture is possible but dear. The
## cash goes to the fleet. Takes no more than the threshold needs. A fleet left under its own
## threshold loses control of the baron; the player reaching theirs takes it.
## {ok, reason, n, cost, held, ask, events}. Refused: NO_FLEET, NO_SHARES, REJECTED (offer under
## `ask`), NO_CR, WOULD_BANKRUPT.
static func recapture(w: Barons, id: String, rc: RunController, fleet_id: String, n: int, offer_px: int) -> Dictionary:
	var out: Dictionary = {"ok": false, "reason": "", "n": 0, "cost": 0, "held": 0, "ask": 0, "events": []}
	var s: BaronState = w.state(id)
	var f: RivalFleet = w.rival(fleet_id)
	if s == null or f == null or f.gone or fleet_id == Takeover.PLAYER:
		out["reason"] = "NO_FLEET"
		return out
	var owned: int = Takeover.shares_of(w, id, fleet_id)
	if owned <= 0 or n <= 0:
		out["reason"] = "NO_SHARES"
		return out
	var ask: int = Takeover.value_per_share(w, id, fleet_id, rc)
	out["ask"] = ask
	if offer_px < ask:
		out["reason"] = "REJECTED"
		return out
	var take_n: int = mini(n, owned)
	take_n = mini(take_n, maxi(1, Takeover.threshold_for(w, Takeover.PLAYER, rc) - Takeover.shares_of(w, id, Takeover.PLAYER)))
	take_n = mini(take_n, maxi(0, rc.cr) / maxi(1, offer_px))
	if take_n <= 0:
		out["reason"] = "NO_CR"
		return out
	var snap: Dictionary = rc.snapshot()
	snap["cr"] = rc.cr - take_n * offer_px
	if bool(Chapter11.assess(snap, rc.haircut_bps())["insolvent"]):
		out["reason"] = "WOULD_BANKRUPT"
		return out
	rc.cr -= take_n * offer_px
	f.cr += take_n * offer_px
	s.shares[fleet_id] = owned - take_n
	if int(s.shares[fleet_id]) <= 0:
		s.shares.erase(fleet_id)
	s.shares[Takeover.PLAYER] = Takeover.shares_of(w, id, Takeover.PLAYER) + take_n
	# Shares bought back from a fleet came from the float, not the treasury (like a tender).
	s.scratch["tendered"] = int(s.scratch.get("tendered", 0)) + take_n
	var held: int = Takeover.shares_of(w, id, Takeover.PLAYER)
	var need: int = Takeover.threshold_for(w, Takeover.PLAYER, rc)
	var events: Array = [{
		"kind": "shares", "baron": id, "buyer": Takeover.PLAYER, "qty": take_n, "px": offer_px,
		"held": held, "threshold": need, "tender": false, "recapture": true, "seller": fleet_id,
	}]
	if held >= need:
		events.append(Takeover.take(w, id, Takeover.PLAYER, rc))
	elif s.holder == fleet_id and Takeover.shares_of(w, id, fleet_id) < Takeover.threshold_for(w, fleet_id, rc):
		s.holder = ""  # the fleet sold itself under control
		events.append({"kind": "control_lost", "baron": id, "fleet": fleet_id})
	out["ok"] = true
	out["n"] = take_n
	out["cost"] = take_n * offer_px
	out["held"] = Takeover.shares_of(w, id, Takeover.PLAYER)
	out["events"] = events
	return out
