extends RefCounted
## Unit tests for res://core/order_book.gd (OrderBook storage, depth, sorted insertion, and matching engine).

const Loader = preload("res://tests/golden/golden_loader.gd")

func test_order_book_init_and_defaults() -> String:
	var ob = OrderBook.new("FRAG")
	if ob.instrument != "FRAG":
		return "expected instrument 'FRAG', got '%s'" % ob.instrument
	if not ob.bids.is_empty() or not ob.asks.is_empty():
		return "expected empty bids and asks on init"
	if ob.best_bid() != null:
		return "expected best_bid null on empty book"
	if ob.best_ask() != null:
		return "expected best_ask null on empty book"
	var d = ob.depth()
	if d[0] != 0 or d[1] != 0:
		return "expected depth [0, 0] on empty book, got %s" % str(d)
	return "ok"

func test_order_book_bids_sorted_descending() -> String:
	var ob = OrderBook.new("FRAG")
	var b1 = Order.new("b-1", "m", "FRAG", "bid", 10, 12, 1)
	var b2 = Order.new("b-2", "m", "FRAG", "bid", 5, 15, 2)
	var b3 = Order.new("b-3", "m", "FRAG", "bid", 8, 12, 3)
	var b4 = Order.new("b-4", "m", "FRAG", "bid", 20, 10, 4)

	ob.insert_order(b1)
	ob.insert_order(b2)
	ob.insert_order(b3)
	ob.insert_order(b4)

	if ob.bids.size() != 4:
		return "expected 4 bids, got %d" % ob.bids.size()

	# Expected price-time priority: b2 (15), b1 (12, seq 1), b3 (12, seq 3), b4 (10)
	var expected_ids := ["b-2", "b-1", "b-3", "b-4"]
	for i in range(4):
		if ob.bids[i].order_id != expected_ids[i]:
			return "bid at index %d expected %s, got %s" % [i, expected_ids[i], ob.bids[i].order_id]

	if ob.best_bid() != 15:
		return "expected best_bid 15, got %s" % str(ob.best_bid())
	return "ok"

func test_order_book_asks_sorted_ascending() -> String:
	var ob = OrderBook.new("FRAG")
	var a1 = Order.new("a-1", "m", "FRAG", "ask", 10, 20, 1)
	var a2 = Order.new("a-2", "m", "FRAG", "ask", 5, 18, 2)
	var a3 = Order.new("a-3", "m", "FRAG", "ask", 8, 18, 3)
	var a4 = Order.new("a-4", "m", "FRAG", "ask", 20, 25, 4)

	ob.insert_order(a1)
	ob.insert_order(a2)
	ob.insert_order(a3)
	ob.insert_order(a4)

	if ob.asks.size() != 4:
		return "expected 4 asks, got %d" % ob.asks.size()

	# Expected price-time priority: a2 (18, seq 2), a3 (18, seq 3), a1 (20), a4 (25)
	var expected_ids := ["a-2", "a-3", "a-1", "a-4"]
	for i in range(4):
		if ob.asks[i].order_id != expected_ids[i]:
			return "ask at index %d expected %s, got %s" % [i, expected_ids[i], ob.asks[i].order_id]

	if ob.best_ask() != 18:
		return "expected best_ask 18, got %s" % str(ob.best_ask())
	return "ok"

func test_order_book_depth_calculation() -> String:
	var ob = OrderBook.new("FRAG")
	var b1 = Order.new("b-1", "m", "FRAG", "bid", 10, 12, 1)
	var b2 = Order.new("b-2", "m", "FRAG", "bid", 15, 11, 2)
	b2.filled_qty = 5 # remaining: 10

	var a1 = Order.new("a-1", "m", "FRAG", "ask", 7, 20, 3)
	var a2 = Order.new("a-2", "m", "FRAG", "ask", 20, 22, 4)
	a2.filled_qty = 12 # remaining: 8

	ob.insert_order(b1)
	ob.insert_order(b2)
	ob.insert_order(a1)
	ob.insert_order(a2)

	var d = ob.depth()
	if d[0] != 20:
		return "expected total bid depth 20 (10 + 10), got %d" % d[0]
	if d[1] != 15:
		return "expected total ask depth 15 (7 + 8), got %d" % d[1]
	return "ok"

func test_order_book_to_dict_structure() -> String:
	var ob = OrderBook.new("FRAG")
	ob.insert_order(Order.new("b-1", "m1", "FRAG", "bid", 25, 14, 1, 100.0, 5, "ship-1", "v-1"))
	ob.insert_order(Order.new("a-1", "m2", "FRAG", "ask", 30, 16, 2, 101.0, 10, "ship-2", "v-2"))

	var d = ob.to_dict()
	if d["instrument"] != "FRAG":
		return "instrument mismatch in to_dict"
	if d["bids"].size() != 1 or d["asks"].size() != 1:
		return "bids/asks size mismatch in to_dict"
	if d["bids"][0]["qty"] != 20 or d["asks"][0]["qty"] != 20:
		return "remaining qty mismatch in to_dict"
	if d["bids"][0]["vessel_id"] != "v-1" or d["asks"][0]["vessel_id"] != "v-2":
		return "vessel_id mismatch in to_dict"
	return "ok"

func _replay_golden_fixture(fixture_name: String, max_steps: int = -1) -> String:
	var fix_path := "res://tests/golden/orderbook/%s.json" % fixture_name
	var res := Loader.load_fixture(fix_path)
	if res["error"] != "":
		return "could not load golden fixture '%s': %s" % [fixture_name, res["error"]]

	var fixture_data: Dictionary = res["data"]
	var steps: Array = fixture_data["steps"]
	var ob = OrderBook.new(str(fixture_data["instrument"]))
	var current_seq: int = 0

	var step_count: int = steps.size() if max_steps <= 0 else mini(max_steps, steps.size())
	for step_idx in range(step_count):
		var step: Dictionary = steps[step_idx]
		var expected_book: Dictionary = step["book"]
		var step_input: Dictionary = step["input"]

		if step_input.has("payload"):
			var payload: Dictionary = step_input["payload"]
			var vessel_id = payload.get("vessel_id")
			if vessel_id == null or str(vessel_id) == "":
				vessel_id = "%s/1" % payload["agent_id"]

			var order = Order.new(
				str(payload["order_id"]),
				str(payload["agent_id"]),
				str(payload["instrument"]),
				str(payload["side"]),
				int(payload["qty"]),
				int(payload["limit_price"]),
				int(payload["seq_seen"]),
				-1.0,
				0,
				vessel_id,
				vessel_id
			)

			var next_seq: int = current_seq + 1
			var add_res: Array = ob.add_order(order, next_seq)
			var actual_trades: Array = add_res[0]
			current_seq = next_seq + actual_trades.size()

			# Verify fills/trades against step["fills"]
			var expected_fills: Array = step.get("fills", [])
			if actual_trades.size() != expected_fills.size():
				return "%s step %d: expected %d fills, got %d" % [fixture_name, step_idx, expected_fills.size(), actual_trades.size()]

			for fill_idx in range(expected_fills.size()):
				var ef: Dictionary = expected_fills[fill_idx]
				var at: Order.Trade = actual_trades[fill_idx]
				if at.trade_id != str(ef["trade_id"]):
					return "%s step %d fill %d: expected trade_id %s, got %s" % [fixture_name, step_idx, fill_idx, ef["trade_id"], at.trade_id]
				if at.buyer_id != str(ef["buyer_id"]):
					return "%s step %d fill %d: expected buyer_id %s, got %s" % [fixture_name, step_idx, fill_idx, ef["buyer_id"], at.buyer_id]
				if at.seller_id != str(ef["seller_id"]):
					return "%s step %d fill %d: expected seller_id %s, got %s" % [fixture_name, step_idx, fill_idx, ef["seller_id"], at.seller_id]
				if at.price != int(ef["price"]):
					return "%s step %d fill %d: expected price %d, got %d" % [fixture_name, step_idx, fill_idx, ef["price"], at.price]
				if at.qty != int(ef["qty"]):
					return "%s step %d fill %d: expected qty %d, got %d" % [fixture_name, step_idx, fill_idx, ef["qty"], at.qty]
				if not ef.has("buyer_vessel") or at.buyer_acct != str(ef["buyer_vessel"]):
					return "%s step %d fill %d: expected buyer_acct %s, got %s" % [fixture_name, step_idx, fill_idx, ef.get("buyer_vessel", "<missing>"), at.buyer_acct]
				if not ef.has("seller_vessel") or at.seller_acct != str(ef["seller_vessel"]):
					return "%s step %d fill %d: expected seller_acct %s, got %s" % [fixture_name, step_idx, fill_idx, ef.get("seller_vessel", "<missing>"), at.seller_acct]
		else:
			# Cancel step
			var removed = ob.remove_order(str(step_input["order_id"]), str(step_input["agent_id"]))
			if removed != null:
				current_seq += 1

		# Verify response seq matches current_seq (Marvin review suggestion)
		var resp_seq: Variant = step["response"].get("payload", {}).get("seq", null)
		if resp_seq != null and current_seq != int(resp_seq):
			return "%s step %d: expected response seq %d, got %d" % [fixture_name, step_idx, int(resp_seq), current_seq]

		# Compare entire snapshot dictionary using JSON normalization
		var actual_normalized = JSON.parse_string(JSON.stringify(ob.to_dict()))
		var expected_normalized = JSON.parse_string(JSON.stringify(expected_book))
		if actual_normalized != expected_normalized:
			return "%s step %d snapshot mismatch.\nActual: %s\nExpected: %s" % [fixture_name, step_idx, actual_normalized, expected_normalized]

	return "ok"

func test_golden_replay_rest_no_cross() -> String:
	return _replay_golden_fixture("rest_no_cross")

func test_golden_replay_price_time_priority() -> String:
	return _replay_golden_fixture("price_time_priority")

func test_golden_replay_partial_fill_remainder() -> String:
	return _replay_golden_fixture("partial_fill_remainder")

func test_golden_replay_self_cross() -> String:
	return _replay_golden_fixture("self_cross")

func test_golden_replay_sweep_multi_level() -> String:
	return _replay_golden_fixture("sweep_multi_level")

func test_golden_replay_cancel_resting() -> String:
	return _replay_golden_fixture("cancel_resting")

func test_golden_replay_two_ship_settlement_a1_m1() -> String:
	# Replays all book-level steps 0-3 (a1, m1, z1, a2), asserting fill vessels, response seq, and price-time priority
	return _replay_golden_fixture("two_ship_settlement", 4)

func test_add_order_no_cross_rests_on_book() -> String:
	var ob = OrderBook.new("ORE")
	var bid = Order.new("b-1", "buyer", "ORE", "bid", 10, 20, 1)
	var res_bid = ob.add_order(bid, 1)
	if res_bid[0].size() != 0:
		return "expected 0 trades on non-crossing bid"
	if res_bid[1] != bid:
		return "expected resting order to be the submitted bid"
	if ob.best_bid() != 20:
		return "expected best_bid 20"

	var ask = Order.new("a-1", "seller", "ORE", "ask", 5, 25, 2)
	var res_ask = ob.add_order(ask, 2)
	if res_ask[0].size() != 0:
		return "expected 0 trades on non-crossing ask"
	if res_ask[1] != ask:
		return "expected resting order to be the submitted ask"
	if ob.best_ask() != 25:
		return "expected best_ask 25"
	return "ok"

func test_add_order_full_cross() -> String:
	var ob = OrderBook.new("ORE")
	var resting_ask = Order.new("a-1", "seller", "ORE", "ask", 5, 12, 1)
	ob.add_order(resting_ask, 1)

	var incoming_bid = Order.new("b-1", "buyer", "ORE", "bid", 5, 15, 2)
	var res = ob.add_order(incoming_bid, 2)
	var trades: Array = res[0]
	var resting: Variant = res[1]

	if trades.size() != 1:
		return "expected 1 trade, got %d" % trades.size()
	if resting != null:
		return "expected no resting remainder"

	var t: Order.Trade = trades[0]
	if t.trade_id != "trd-2-1":
		return "expected trade_id trd-2-1, got %s" % t.trade_id
	if t.bid_order_id != "b-1" or t.ask_order_id != "a-1":
		return "order id mismatch in trade"
	if t.buyer_id != "buyer" or t.seller_id != "seller":
		return "agent id mismatch in trade"
	if t.price != 12: # Executes at resting order's limit price!
		return "expected trade price 12 (resting ask price), got %d" % t.price
	if t.qty != 5:
		return "expected trade qty 5, got %d" % t.qty
	if t.seq != 2:
		return "expected trade seq 2, got %d" % t.seq

	if not ob.asks.is_empty() or not ob.bids.is_empty():
		return "expected empty book after full cross"
	return "ok"

func test_add_order_partial_cross_leaves_incoming_remainder() -> String:
	var ob = OrderBook.new("ORE")
	var resting_ask = Order.new("a-1", "seller", "ORE", "ask", 3, 10, 1)
	ob.add_order(resting_ask, 1)

	var incoming_bid = Order.new("b-1", "buyer", "ORE", "bid", 7, 12, 2)
	var res = ob.add_order(incoming_bid, 2)
	var trades: Array = res[0]
	var resting: Variant = res[1]

	if trades.size() != 1:
		return "expected 1 trade"
	if trades[0].qty != 3 or trades[0].price != 10:
		return "expected trade of 3 @ 10, got %d @ %d" % [trades[0].qty, trades[0].price]
	if resting != incoming_bid:
		return "expected resting order to be incoming_bid"
	if incoming_bid.remaining_qty() != 4:
		return "expected remaining_qty 4 on incoming bid, got %d" % incoming_bid.remaining_qty()
	if ob.depth() != [4, 0]:
		return "expected depth [4, 0], got %s" % str(ob.depth())
	if ob.best_bid() != 12:
		return "expected best_bid 12, got %s" % str(ob.best_bid())
	return "ok"

func test_add_order_partial_cross_leaves_resting_remainder() -> String:
	var ob = OrderBook.new("ORE")
	var resting_ask = Order.new("a-1", "seller", "ORE", "ask", 10, 15, 1)
	ob.add_order(resting_ask, 1)

	var incoming_bid = Order.new("b-1", "buyer", "ORE", "bid", 4, 15, 2)
	var res = ob.add_order(incoming_bid, 2)
	var trades: Array = res[0]
	var resting: Variant = res[1]

	if trades.size() != 1:
		return "expected 1 trade"
	if trades[0].qty != 4 or trades[0].price != 15:
		return "expected trade of 4 @ 15"
	if resting != null:
		return "expected incoming bid to be fully filled (resting=null)"
	if resting_ask.remaining_qty() != 6:
		return "expected resting ask remainder 6, got %d" % resting_ask.remaining_qty()
	if ob.depth() != [0, 6]:
		return "expected depth [0, 6], got %s" % str(ob.depth())
	return "ok"

func test_add_order_price_time_priority_sweep() -> String:
	var ob = OrderBook.new("FRAG")
	# Three resting asks:
	var a1 = Order.new("a-1", "s1", "FRAG", "ask", 2, 10, 1)
	var a2 = Order.new("a-2", "s2", "FRAG", "ask", 3, 10, 2) # Same price as a1, arrives second
	var a3 = Order.new("a-3", "s3", "FRAG", "ask", 5, 12, 3) # Higher price
	ob.add_order(a1, 1)
	ob.add_order(a2, 2)
	ob.add_order(a3, 3)

	# Incoming bid for 4 @ 11 crosses a1 (2) and part of a2 (2), stops before a3 (12 > 11)
	var bid = Order.new("b-1", "buyer", "FRAG", "bid", 4, 11, 4)
	var res = ob.add_order(bid, 4)
	var trades: Array = res[0]
	var resting: Variant = res[1]

	if trades.size() != 2:
		return "expected 2 trades, got %d" % trades.size()
	if resting != null:
		return "expected incoming bid fully filled"

	# First trade against a1 (price-time priority)
	if trades[0].ask_order_id != "a-1" or trades[0].qty != 2 or trades[0].price != 10:
		return "first trade did not prioritize a-1"
	# Second trade against a2
	if trades[1].ask_order_id != "a-2" or trades[1].qty != 2 or trades[1].price != 10:
		return "second trade did not match remainder against a-2"

	# Remaining asks on book: a2 has 1 remaining, a3 has 5 remaining
	if ob.asks.size() != 2:
		return "expected 2 resting asks on book"
	if ob.asks[0].order_id != "a-2" or ob.asks[0].remaining_qty() != 1:
		return "expected a-2 remaining qty 1 at top of book"
	if ob.asks[1].order_id != "a-3" or ob.asks[1].remaining_qty() != 5:
		return "expected a-3 remaining qty 5 at second level"
	return "ok"

func test_add_order_ask_crosses_resting_bids() -> String:
	var ob = OrderBook.new("FRAG")
	var b1 = Order.new("b-1", "b1", "FRAG", "bid", 5, 20, 1)
	var b2 = Order.new("b-2", "b2", "FRAG", "bid", 5, 18, 2)
	ob.add_order(b1, 1)
	ob.add_order(b2, 2)

	# Incoming ask @ 16 for 8 crosses b1 (5 @ 20) and b2 (3 @ 18)
	var ask = Order.new("a-1", "seller", "FRAG", "ask", 8, 16, 3)
	var res = ob.add_order(ask, 3)
	var trades: Array = res[0]
	var resting: Variant = res[1]

	if trades.size() != 2:
		return "expected 2 trades, got %d" % trades.size()
	if resting != null:
		return "expected incoming ask fully filled"

	if trades[0].bid_order_id != "b-1" or trades[0].price != 20 or trades[0].qty != 5:
		return "trade 1 mismatch: expected 5 @ 20 against b-1"
	if trades[1].bid_order_id != "b-2" or trades[1].price != 18 or trades[1].qty != 3:
		return "trade 2 mismatch: expected 3 @ 18 against b-2"

	if ob.bids.size() != 1:
		return "expected 1 resting bid remaining"
	if ob.bids[0].order_id != "b-2" or ob.bids[0].remaining_qty() != 2:
		return "expected b-2 remainder 2 on book"
	return "ok"

func test_remove_order_bid() -> String:
	var ob = OrderBook.new("FRAG")
	var b1 = Order.new("b-1", "m", "FRAG", "bid", 10, 12, 1)
	ob.insert_order(b1)
	var removed = ob.remove_order("b-1", "m")
	if removed != b1:
		return "expected removed order to be b1"
	if not ob.bids.is_empty():
		return "expected bids empty after remove"
	if ob.depth() != [0, 0]:
		return "expected depth [0, 0]"
	return "ok"

func test_remove_order_ask() -> String:
	var ob = OrderBook.new("FRAG")
	var a1 = Order.new("a-1", "m", "FRAG", "ask", 5, 20, 1)
	ob.insert_order(a1)
	var removed = ob.remove_order("a-1", "m")
	if removed != a1:
		return "expected removed order to be a1"
	if not ob.asks.is_empty():
		return "expected asks empty after remove"
	if ob.depth() != [0, 0]:
		return "expected depth [0, 0]"
	return "ok"

func test_remove_order_wrong_agent_or_nonexistent() -> String:
	var ob = OrderBook.new("FRAG")
	var b1 = Order.new("b-1", "agent-a", "FRAG", "bid", 10, 12, 1)
	ob.insert_order(b1)
	var res_wrong = ob.remove_order("b-1", "agent-b")
	if res_wrong != null:
		return "expected null on wrong agent"
	if ob.bids.size() != 1:
		return "expected bid to remain on book"

	var res_missing = ob.remove_order("missing", "agent-a")
	if res_missing != null:
		return "expected null on missing order"
	return "ok"

func test_order_book_empty_state_and_depth() -> String:
	var ob = OrderBook.new("FUEL")
	if ob.best_bid() != null:
		return "expected null best_bid on empty book"
	if ob.best_ask() != null:
		return "expected null best_ask on empty book"
	if ob.depth() != [0, 0]:
		return "expected [0, 0] depth on empty book"
	var d = ob.to_dict()
	if d["instrument"] != "FUEL" or not d["bids"].is_empty() or not d["asks"].is_empty():
		return "expected empty bids and asks in to_dict on empty book"
	return "ok"

func test_remove_order_preserves_depth_and_sort_order() -> String:
	var ob = OrderBook.new("FRAG")
	var b1 = Order.new("b-1", "m", "FRAG", "bid", 10, 20, 1)
	var b2 = Order.new("b-2", "m", "FRAG", "bid", 15, 18, 2)
	var b3 = Order.new("b-3", "m", "FRAG", "bid", 5, 16, 3)
	ob.insert_order(b1)
	ob.insert_order(b2)
	ob.insert_order(b3)

	if ob.depth()[0] != 30:
		return "expected initial bid depth 30 (10+15+5), got %d" % ob.depth()[0]

	# Remove middle order b-2 (qty 15 @ 18)
	var removed = ob.remove_order("b-2", "m")
	if removed != b2:
		return "expected removed order to be b-2"
	if ob.bids.size() != 2:
		return "expected 2 resting bids after middle removal"
	if ob.bids[0].order_id != "b-1" or ob.bids[1].order_id != "b-3":
		return "expected bids [b-1, b-3] in descending order"
	if ob.depth()[0] != 15:
		return "expected remaining bid depth 15 (10+5), got %d" % ob.depth()[0]
	return "ok"

func test_station_market_execute_as_float_limit_matches_sweep_quote() -> String:
	var m := StationMarket.new(["earth"])
	var lad: Dictionary = m.ladder("earth", "FRAG", 2)
	var ask0: int = int(lad["best_ask"])
	var bid0: int = int(lad["best_bid"])

	# BUY just below best_ask must NOT fill (floor, matching sweep_quote).
	var buy_below: float = float(ask0) - 0.1
	var qb_below: Dictionary = m.sweep_quote("earth", "FRAG", "BUY", 5, buy_below)
	var eb_below: Dictionary = m.execute_as("player", "earth", "FRAG", "BUY", 5, buy_below)
	if int(qb_below["filled"]) != 0 or int(eb_below["filled"]) != 0 or int(eb_below["cost"]) != 0:
		return "BUY below ask (%.1f) mismatch: quote=%s exec=%s" % [buy_below, str(qb_below), str(eb_below)]

	# BUY fractional above best_ask fills best_ask only, matching sweep_quote.
	var buy_above: float = float(ask0) + 0.9
	var qb_above: Dictionary = m.sweep_quote("earth", "FRAG", "BUY", 50, buy_above)
	var eb_above: Dictionary = m.execute_as("player", "earth", "FRAG", "BUY", 50, buy_above)
	if int(eb_above["filled"]) != int(qb_above["filled"]) or int(eb_above["cost"]) != int(qb_above["cost"]):
		return "BUY above ask (%.1f) mismatch: quote=%s exec=%s" % [buy_above, str(qb_above), str(eb_above)]
	if int(eb_above["filled"]) <= 0:
		return "expected positive BUY fill at %.1f" % buy_above

	# SELL just above best_bid must NOT fill (ceil, matching sweep_quote).
	var sell_above: float = float(bid0) + 0.1
	var qs_above: Dictionary = m.sweep_quote("earth", "FRAG", "SELL", 5, sell_above)
	var es_above: Dictionary = m.execute_as("player", "earth", "FRAG", "SELL", 5, sell_above)
	if int(qs_above["filled"]) != 0 or int(es_above["filled"]) != 0 or int(es_above["cost"]) != 0:
		return "SELL above bid (%.1f) mismatch: quote=%s exec=%s" % [sell_above, str(qs_above), str(es_above)]

	# SELL fractional below best_bid fills best_bid only, matching sweep_quote.
	var sell_below: float = float(bid0) - 0.9
	var qs_below: Dictionary = m.sweep_quote("earth", "FRAG", "SELL", 50, sell_below)
	var es_below: Dictionary = m.execute_as("player", "earth", "FRAG", "SELL", 50, sell_below)
	if int(es_below["filled"]) != int(qs_below["filled"]) or int(es_below["cost"]) != int(qs_below["cost"]):
		return "SELL below bid (%.1f) mismatch: quote=%s exec=%s" % [sell_below, str(qs_below), str(es_below)]
	if int(es_below["filled"]) <= 0:
		return "expected positive SELL fill at %.1f" % sell_below
	return "ok"

func test_station_market_seed_book_price_bps_ten_percent_floor() -> String:
	# earth:ORE base is 27.5 -> 10% floor gives base=2.75, mid=3, half=1, best_bid=2, best_ask=4.
	var m_floor := StationMarket.new(["earth"])
	m_floor.set_crisis_mods([
		{"station": "earth", "commodity": "ORE", "price_bps": -9000, "depth_bps": 10000, "spread_bps": 10000},
	])
	var floor_lad: Dictionary = m_floor.ladder("earth", "ORE", 5)

	var m_stacked := StationMarket.new(["earth"])
	m_stacked.set_crisis_mods([
		{"station": "earth", "commodity": "ORE", "price_bps": -6000, "depth_bps": 10000, "spread_bps": 10000},
		{"station": "earth", "commodity": "ORE", "price_bps": -6000, "depth_bps": 10000, "spread_bps": 10000},
	])
	var stacked_lad: Dictionary = m_stacked.ladder("earth", "ORE", 5)

	var m_over := StationMarket.new(["earth"])
	m_over.set_crisis_mods([
		{"station": "earth", "commodity": "ORE", "price_bps": -9500, "depth_bps": 10000, "spread_bps": 10000},
	])
	var over_lad: Dictionary = m_over.ladder("earth", "ORE", 5)

	if stacked_lad["best_bid"] != floor_lad["best_bid"] or stacked_lad["best_ask"] != floor_lad["best_ask"]:
		return "stacked -12000 bps shock did not clamp to 10%% floor: stacked=%s floor=%s" % [str(stacked_lad), str(floor_lad)]
	if over_lad["best_bid"] != floor_lad["best_bid"] or over_lad["best_ask"] != floor_lad["best_ask"]:
		return "-9500 bps shock did not clamp to 10%% floor: over=%s floor=%s" % [str(over_lad), str(floor_lad)]
	if int(stacked_lad["best_bid"]) != 2 or int(stacked_lad["best_ask"]) != 4:
		return "expected ORE 10%% floor ladder bid=2 ask=4, got %s" % str(stacked_lad)
	return "ok"

func test_station_market_depth_clears_upgraded_cargo_holds() -> String:
	var m := StationMarket.new(["earth"])
	var lad: Dictionary = m.ladder("earth", "ORE", StationMarket.DEPTH_LEVELS)
	var total_ask: int = 0
	var total_bid: int = 0
	for row in lad["asks"]:
		total_ask += int(row["quantity"])
	for row in lad["bids"]:
		total_bid += int(row["quantity"])
	if total_ask != StationMarket.ask_qty_at(10000):
		return "seed_book ask total %d != ask_qty_at(10000) %d" % [total_ask, StationMarket.ask_qty_at(10000)]
	if total_ask < 350 or total_bid < 350:
		return "5-level book depth must clear Cargo Hold T2/T3 (225/350): ask=%d bid=%d" % [total_ask, total_bid]
	var q_buy_t2: Dictionary = m.sweep_quote("earth", "ORE", "BUY", 225, 1.0e9)
	var q_buy_t3: Dictionary = m.sweep_quote("earth", "ORE", "BUY", 350, 1.0e9)
	var q_sell_t3: Dictionary = m.sweep_quote("earth", "ORE", "SELL", 350, 0.0)
	if int(q_buy_t2["filled"]) != 225 or int(q_buy_t3["filled"]) != 350 or int(q_sell_t3["filled"]) != 350:
		return "upgraded hold sweeps hit book wall: t2=%s t3_buy=%s t3_sell=%s" % [str(q_buy_t2), str(q_buy_t3), str(q_sell_t3)]
	return "ok"
