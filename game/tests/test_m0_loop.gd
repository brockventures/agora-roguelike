extends RefCounted
## Unit tests for the M0 game loop wiring (#84): trading against the resting
## book, SimClock speed and pause, tabs, input mapping, Chapter 11 overlay and
## audio hooks.

const MAIN_SCENE_PATH := "res://scenes/main.tscn"
const FRAME: float = 1.0 / 60.0 + 0.0001


func _loop(p_seed: int = 7) -> Dictionary:
	var rc := RunController.new(null, p_seed)
	var hud := OrbitalHUD.new(rc)
	var lp := M0Loop.new(hud)
	return {"rc": rc, "hud": hud, "loop": lp}


func test_market_seeded_for_mars_and_earth() -> String:
	var ctx := _loop()
	var lp: M0Loop = ctx["loop"]
	var hud: OrbitalHUD = ctx["hud"]
	for st in ["earth", "mars"]:
		for c in Transit.COMMODITIES:
			if not lp.market.has_book(st, c):
				return "missing resting book %s:%s" % [st, c]
	if StationMarket.station_name("mars") != "Arcadia Foundries" or StationMarket.station_name("earth") != "Kennedy Elevator":
		return "station names wrong"
	if lp.market.has_book("ceres", "ORE"):
		return "ceres should not have a live book"
	hud.set_station("mars")
	var q: Dictionary = hud.get_market_quote()
	if q["station_name"] != "Arcadia Foundries":
		return "quote missing station name: %s" % str(q)
	var ladder: Dictionary = hud.get_order_book_ladder()
	if ladder["synthetic"] or ladder["asks"].size() != 5 or ladder["bids"].size() != 5:
		return "mars ladder should come from the live book: %s" % str(ladder)
	if float(ladder["best_ask"]) <= float(ladder["best_bid"]):
		return "book is crossed"
	return "ok"


func test_submit_fills_against_resting_book_and_updates_balances() -> String:
	var ctx := _loop()
	var rc: RunController = ctx["rc"]
	var hud: OrbitalHUD = ctx["hud"]
	var lp: M0Loop = ctx["loop"]
	lp.set_tab(M0Loop.Tab.MARKET)
	var ask: float = float(hud.get_order_book_ladder()["asks"][0]["price"])
	var ask_qty: int = int(hud.get_order_book_ladder()["asks"][0]["quantity"])
	var cr0: int = rc.cr
	hud.gamepad_focus.set_quantity(3)
	if not lp.dispatch_action(M0Loop.ACT_SUBMIT):
		return "submit rejected: %s" % hud.gamepad_focus.last_rejection_reason
	if rc.cr != cr0 - int(ask) * 3:
		return "CR after buy %d, expected %d" % [rc.cr, cr0 - int(ask) * 3]
	if int(rc.cargo.get("ORE", 0)) != 3:
		return "cargo not credited: %s" % str(rc.cargo)
	var after: Dictionary = hud.get_order_book_ladder()
	if int(after["asks"][0]["quantity"]) != ask_qty - 3:
		return "resting ask not consumed: %d -> %d" % [ask_qty, int(after["asks"][0]["quantity"])]
	# Sell two back into the bid.
	var cr1: int = rc.cr
	var bid: float = float(after["best_bid"])
	hud.gamepad_focus.set_order_side(GamepadFocus.OrderSide.SELL)
	hud.gamepad_focus.set_quantity(2)
	if not lp.dispatch_action(M0Loop.ACT_SUBMIT):
		return "sell rejected: %s" % hud.gamepad_focus.last_rejection_reason
	if rc.cr != cr1 + int(bid) * 2 or int(rc.cargo.get("ORE", 0)) != 1:
		return "sell balances wrong: cr %d cargo %s" % [rc.cr, str(rc.cargo)]
	if lp.total_fills != 2:
		return "fill count %d" % lp.total_fills
	return "ok"


func test_order_sweeps_multiple_levels_at_resting_prices() -> String:
	var ctx := _loop()
	var rc: RunController = ctx["rc"]
	var hud: OrbitalHUD = ctx["hud"]
	var lp: M0Loop = ctx["loop"]
	lp.set_tab(M0Loop.Tab.MARKET)
	var asks: Array = hud.get_order_book_ladder()["asks"]
	var qty: int = int(asks[0]["quantity"]) + 2
	hud.gamepad_focus.snap_depth_level(1)
	hud.gamepad_focus.set_quantity(qty)
	var expected: int = int(asks[0]["quantity"]) * int(asks[0]["price"]) + 2 * int(asks[1]["price"])
	var cr0: int = rc.cr
	if not lp.dispatch_action(M0Loop.ACT_SUBMIT):
		return "sweep rejected: %s" % hud.gamepad_focus.last_rejection_reason
	if cr0 - rc.cr != expected:
		return "sweep cost %d, expected %d" % [cr0 - rc.cr, expected]
	return "ok"


func test_receipt_reports_paid_price_not_limit() -> String:
	var ctx := _loop()
	var hud: OrbitalHUD = ctx["hud"]
	var lp: M0Loop = ctx["loop"]
	lp.set_tab(M0Loop.Tab.MARKET)
	var asks: Array = hud.get_order_book_ladder()["asks"]
	hud.gamepad_focus.snap_depth_level(1)
	hud.gamepad_focus.set_quantity(1)
	if not lp.dispatch_action(M0Loop.ACT_SUBMIT):
		return "rejected: %s" % hud.gamepad_focus.last_rejection_reason
	var o: Dictionary = hud.gamepad_focus.last_executed_order
	if not is_equal_approx(float(o["price"]), float(asks[0]["price"])):
		return "receipt price %s, paid best ask %s" % [str(o["price"]), str(asks[0]["price"])]
	if not is_equal_approx(float(o["limit_price"]), float(asks[1]["price"])):
		return "limit_price %s, expected %s" % [str(o["limit_price"]), str(asks[1]["price"])]
	return "ok"


func test_rejections_leave_book_and_balances_alone() -> String:
	var ctx := _loop()
	var rc: RunController = ctx["rc"]
	var hud: OrbitalHUD = ctx["hud"]
	var lp: M0Loop = ctx["loop"]
	lp.set_tab(M0Loop.Tab.MARKET)
	hud.gamepad_focus.set_order_side(GamepadFocus.OrderSide.SELL)
	if lp.dispatch_action(M0Loop.ACT_SUBMIT) or hud.gamepad_focus.last_rejection_reason != "INSUFFICIENT_CARGO":
		return "selling with an empty hold should be rejected"
	hud.gamepad_focus.set_order_side(GamepadFocus.OrderSide.BUY)
	hud.gamepad_focus.set_quantity(500)
	rc.cargo_capacity = 1000
	if lp.dispatch_action(M0Loop.ACT_SUBMIT) or hud.gamepad_focus.last_rejection_reason != "INSUFFICIENT_LIQUIDITY":
		return "order bigger than the book should be rejected, got %s" % hud.gamepad_focus.last_rejection_reason
	if rc.cr != Chapter11.FRESH_START_CR or not rc.cargo.is_empty():
		return "rejected order changed balances"
	hud.set_station("mars")
	hud.gamepad_focus.set_quantity(1)
	if lp.dispatch_action(M0Loop.ACT_SUBMIT) or hud.gamepad_focus.last_rejection_reason != "NOT_DOCKED_AT_STATION":
		return "trading at an undocked station should be rejected"
	return "ok"


func test_speed_toggle_cycle() -> String:
	var ctx := _loop()
	var lp: M0Loop = ctx["loop"]
	var hud: OrbitalHUD = ctx["hud"]
	var rc: RunController = ctx["rc"]
	var seen: Array = [lp.speed_label()]
	for i in 4:
		lp.dispatch_action(M0Loop.ACT_SPEED)
		seen.append(lp.speed_label())
		if hud.get_header_telemetry()["speed_label"] != lp.speed_label():
			return "HUD header out of step with clock at step %d" % i
	if seen != ["1x", "2x", "5x", "1x", "2x"]:
		return "speed cycle was %s" % str(seen)
	# If paused via Start/Space, Y resumes at 1x instead of staying paused.
	lp.dispatch_action(M0Loop.ACT_PAUSE)
	if not rc.sim_clock.paused:
		return "Start should pause the clock"
	lp.dispatch_action(M0Loop.ACT_SPEED)
	if rc.sim_clock.paused or lp.speed_label() != "1x":
		return "Y while paused should resume at 1x, got paused=%s label=%s" % [str(rc.sim_clock.paused), lp.speed_label()]
	return "ok"


func test_pause_halts_ticks_and_speed_scales_them() -> String:
	var ctx := _loop()
	var rc: RunController = ctx["rc"]
	var lp: M0Loop = ctx["loop"]
	var t1: int = lp.advance(FRAME)
	if t1 != 1 or rc.sim_clock.total_ticks != 1:
		return "1x should run 1 tick per frame, got %d" % t1
	lp.dispatch_action(M0Loop.ACT_SPEED)
	var t2: int = lp.advance(FRAME)
	if t2 != 2:
		return "2x should run 2 ticks per frame, got %d" % t2
	lp.dispatch_action(M0Loop.ACT_SPEED)
	if lp.advance(FRAME) != 5:
		return "5x should run 5 ticks per frame"
	lp.dispatch_action(M0Loop.ACT_SPEED)
	if rc.sim_clock.paused or lp.speed_label() != "1x" or lp.advance(FRAME) != 1:
		return "Y after 5x should wrap cleanly to 1x without pausing"
	lp.dispatch_action(M0Loop.ACT_PAUSE)
	var frozen: int = rc.sim_clock.total_ticks
	var doom: int = rc.doomsday.ticks_remaining
	if not rc.sim_clock.paused or lp.advance(0.2) != 0 or rc.sim_clock.total_ticks != frozen or rc.doomsday.ticks_remaining != doom:
		return "paused clock still advanced"
	lp.dispatch_action(M0Loop.ACT_PAUSE)
	if rc.sim_clock.paused or lp.advance(FRAME) < 1:
		return "Start should resume the clock"
	lp.dispatch_action(M0Loop.ACT_PAUSE)
	if not rc.sim_clock.paused or lp.advance(FRAME) != 0:
		return "Start should pause the clock"
	return "ok"


func test_doomsday_ticks_follow_the_clock_into_header() -> String:
	var ctx := _loop()
	var hud: OrbitalHUD = ctx["hud"]
	var lp: M0Loop = ctx["loop"]
	var before: int = int(hud.get_header_telemetry()["ticks_remaining"])
	lp.advance(0.1)
	var after: int = int(hud.get_header_telemetry()["ticks_remaining"])
	if after >= before:
		return "header doomsday ticks did not fall (%d -> %d)" % [before, after]
	return "ok"


func test_tab_switching() -> String:
	var ctx := _loop()
	var lp: M0Loop = ctx["loop"]
	var hud: OrbitalHUD = ctx["hud"]
	var seen: Array = []
	lp.tab_changed.connect(func(n): seen.append(n))
	if lp.tab_name() != "MAP":
		return "should start on MAP"
	lp.dispatch_action(M0Loop.ACT_TAB_NEXT)
	if lp.tab_name() != "MARKET" or not hud.is_trading_overlay_open():
		return "RB should open MARKET and the board"
	lp.dispatch_action(M0Loop.ACT_TAB_NEXT)
	if lp.tab_name() != "FLEET" or hud.is_trading_overlay_open():
		return "RB should reach FLEET and close the board"
	lp.dispatch_action(M0Loop.ACT_TAB_NEXT)
	if lp.tab_name() != "MAP":
		return "tabs should wrap to MAP"
	lp.dispatch_action(M0Loop.ACT_TAB_PREV)
	if lp.tab_name() != "FLEET":
		return "LB should wrap back to FLEET"
	if seen != ["MARKET", "FLEET", "MAP", "FLEET"]:
		return "tab_changed sequence %s" % str(seen)
	return "ok"


func test_actions_map_to_focus_submit_and_cancel() -> String:
	var ctx := _loop()
	var lp: M0Loop = ctx["loop"]
	var hud: OrbitalHUD = ctx["hud"]
	var f: GamepadFocus = hud.gamepad_focus
	# Order-entry actions are inert outside the Market tab.
	if lp.dispatch_action(M0Loop.ACT_DOWN) or f.ladder_index != 0:
		return "d-pad should do nothing on MAP"
	lp.set_tab(M0Loop.Tab.MARKET)
	lp.dispatch_action(M0Loop.ACT_UP)
	lp.dispatch_action(M0Loop.ACT_UP)
	if f.ladder_index != 2 or f.active_side != GamepadFocus.OrderSide.BUY:
		return "up x2 on BUY should deepen the ask cursor to level 2, got %d" % f.ladder_index
	lp.dispatch_action(M0Loop.ACT_DOWN)
	if f.ladder_index != 1:
		return "down should step back toward the spread (level 1)"
	lp.dispatch_action(M0Loop.ACT_RIGHT)
	if f.active_side != GamepadFocus.OrderSide.BUY or f.order_qty != 2:
		return "right on BUY must raise quantity and keep BUY"
	lp.dispatch_action(M0Loop.ACT_LEFT)
	if f.active_side != GamepadFocus.OrderSide.BUY or f.order_qty != 1:
		return "left on BUY must lower quantity and keep BUY"
	lp.dispatch_action(M0Loop.ACT_COMMODITY_NEXT)
	if hud.active_commodity != "MACHINERY":
		return "commodity step failed: %s" % hud.active_commodity
	lp.dispatch_action(M0Loop.ACT_STATION_NEXT)
	if hud.active_station != "luna":
		return "station step failed: %s" % hud.active_station
	lp.dispatch_action(M0Loop.ACT_STATION_PREV)
	# B backs out of the Market tab to the Map.
	lp.dispatch_action(M0Loop.ACT_CANCEL)
	if lp.tab_name() != "MAP" or f.current_zone != GamepadFocus.Zone.TACTICAL_MAP:
		return "B should return to MAP with map focus"
	# bind_hud and dock_at keep current_zone aligned with tab.
	f.set_zone(GamepadFocus.Zone.ORDER_BOOK)
	lp.bind_hud(hud)
	if f.current_zone != GamepadFocus.Zone.TACTICAL_MAP:
		return "bind_hud on Tab.MAP must align current_zone to TACTICAL_MAP"
	f.set_zone(GamepadFocus.Zone.ORDER_BOOK)
	lp.dock_at("mars")
	if f.current_zone != GamepadFocus.Zone.TACTICAL_MAP:
		return "dock_at on Tab.MAP must align current_zone to TACTICAL_MAP"
	# A submits from the Market tab.
	lp.set_tab(M0Loop.Tab.MARKET)
	f.set_quantity(1)
	f.snap_depth_level(0)
	hud.set_commodity("ORE")
	var cr0: int = ctx["rc"].cr
	if not lp.dispatch_action(M0Loop.ACT_SUBMIT) or ctx["rc"].cr >= cr0:
		return "A should submit the order"
	return "ok"


func test_input_actions_are_declared_with_pad_and_keyboard() -> String:
	for action in M0Loop.ALL_ACTIONS:
		if not InputMap.has_action(action):
			return "InputMap missing %s" % action
		var pad := false
		var key := false
		for ev in InputMap.action_get_events(action):
			if ev is InputEventKey:
				key = true
			elif ev is InputEventJoypadButton or ev is InputEventJoypadMotion:
				pad = true
		# Language is switched from Settings on a pad, or Alt+L (guarded in M0Loop.handle_input);
		# m0_locale stays declared with empty events in project.godot for Steam Input (#275).
		if action == M0Loop.ACT_LOCALE:
			pad = true
			key = true
		if not (pad and key):
			return "%s needs both a joypad and a keyboard binding (pad %s key %s)" % [action, pad, key]
	return "ok"


func test_real_input_events_drive_the_loop() -> String:
	var ctx := _loop()
	var lp: M0Loop = ctx["loop"]
	var hud: OrbitalHUD = ctx["hud"]
	var f: GamepadFocus = hud.gamepad_focus
	var rb := InputEventJoypadButton.new()
	rb.button_index = JOY_BUTTON_RIGHT_SHOULDER
	rb.pressed = true
	if not lp.handle_input(rb) or lp.tab_name() != "MARKET":
		return "RB did not switch to MARKET"
	var y := InputEventJoypadButton.new()
	y.button_index = JOY_BUTTON_Y
	y.pressed = true
	lp.handle_input(y)
	if lp.speed_label() != "2x":
		return "Y did not toggle speed"
	var a := InputEventJoypadButton.new()
	a.button_index = JOY_BUTTON_A
	a.pressed = true
	var cr0: int = ctx["rc"].cr
	if not lp.handle_input(a) or ctx["rc"].cr >= cr0:
		return "A did not submit"
	var cr_after_buy: int = ctx["rc"].cr
	var fills_after_buy: int = lp.total_fills
	var released := InputEventJoypadButton.new()
	released.button_index = JOY_BUTTON_A
	released.pressed = false
	if not lp.handle_input(released):
		return "tracked release of pressed A should be consumed"
	if ctx["rc"].cr != cr_after_buy or lp.total_fills != fills_after_buy:
		return "button release must not act"
	var untracked_rel := InputEventJoypadButton.new()
	untracked_rel.button_index = JOY_BUTTON_A
	untracked_rel.pressed = false
	if lp.handle_input(untracked_rel):
		return "untracked button release must return false"
	var down := InputEventKey.new()
	down.physical_keycode = KEY_S
	down.pressed = true
	lp.handle_input(down)
	if f.active_side != GamepadFocus.OrderSide.SELL or f.ladder_index != 0:
		return "S key from the best ask should cross the spread to the best bid"
	down.echo = true
	lp.handle_input(down)
	if f.ladder_index != 0:
		return "key echo must not repeat"
	# Left stick: one step per push, re-arms after returning to centre.
	var push := InputEventJoypadMotion.new()
	push.axis = JOY_AXIS_LEFT_Y
	push.axis_value = 1.0
	lp.handle_input(push)
	lp.handle_input(push)
	if f.ladder_index != 1:
		return "held stick should step once, ladder at %d" % f.ladder_index
	var centre := InputEventJoypadMotion.new()
	centre.axis = JOY_AXIS_LEFT_Y
	centre.axis_value = 0.0
	lp.handle_input(centre)
	lp.handle_input(push)
	if f.ladder_index != 2:
		return "stick should re-arm after centring, ladder at %d" % f.ladder_index
	var lt := InputEventJoypadMotion.new()
	lt.axis = JOY_AXIS_TRIGGER_RIGHT
	lt.axis_value = 1.0
	lp.handle_input(lt)
	if hud.active_station != "luna":
		return "RT did not step the station"
	return "ok"


func test_bankruptcy_halts_clock_and_raises_chapter11_overlay() -> String:
	var ctx := _loop()
	var rc: RunController = ctx["rc"]
	var lp: M0Loop = ctx["loop"]
	var states: Array = []
	lp.overlay_changed.connect(func(s): states.append(s))
	rc.doomsday.principal_debt = 1000000
	lp.advance(FRAME)
	if not rc.pending_bankruptcy:
		return "insolvency should set pending_bankruptcy"
	if lp.overlay_state != M0Loop.OVERLAY_CHAPTER_11:
		return "overlay state %s, expected chapter11" % lp.overlay_state
	if not rc.sim_clock.paused:
		return "clock should be halted"
	var frozen: int = rc.sim_clock.total_ticks
	if lp.advance(0.2) != 0 or rc.sim_clock.total_ticks != frozen:
		return "clock advanced under the overlay"
	if lp.dispatch_action(M0Loop.ACT_SPEED) or lp.dispatch_action(M0Loop.ACT_PAUSE) or rc.sim_clock.paused == false:
		return "speed/pause must be locked while the overlay is up"
	if lp.dispatch_action(M0Loop.ACT_TAB_NEXT) or lp.tab_name() != "MAP":
		return "tabs must be locked while the overlay is up"
	var report_nonempty: bool = lp.dispatch_action(M0Loop.ACT_CHAPTER_11)
	if not report_nonempty:
		return "X should file Chapter 11"
	if lp.overlay_state != M0Loop.OVERLAY_NONE or rc.pending_bankruptcy:
		return "overlay should clear after filing"
	if rc.corp_number != 2 or rc.cr != rc.fresh_start_cr():
		return "a new corp should be founded with the fresh-start stake"
	if rc.sim_clock.paused or lp.advance(FRAME) < 1:
		return "clock should run again after filing"
	if states != [M0Loop.OVERLAY_CHAPTER_11, M0Loop.OVERLAY_NONE]:
		return "overlay sequence %s" % str(states)
	return "ok"


func test_chapter11_does_nothing_when_solvent() -> String:
	var ctx := _loop()
	var lp: M0Loop = ctx["loop"]
	if lp.dispatch_action(M0Loop.ACT_CHAPTER_11) or ctx["rc"].corp_number != 1:
		return "X must not file while solvent"
	return "ok"


func test_collapse_halts_clock_and_raises_overlay() -> String:
	var ctx := _loop()
	var rc: RunController = ctx["rc"]
	var lp: M0Loop = ctx["loop"]
	rc.doomsday.ticks_remaining = 1
	lp.advance(FRAME)
	if lp.overlay_state != M0Loop.OVERLAY_COLLAPSED or not rc.sim_clock.paused:
		return "collapse should halt the clock and raise the overlay (%s)" % lp.overlay_state
	return "ok"


func test_fill_triggers_market_bell() -> String:
	var ctx := _loop()
	var hud: OrbitalHUD = ctx["hud"]
	var lp: M0Loop = ctx["loop"]
	var heard: Array = []
	hud.tactile_audio.sound_played.connect(func(id, bus, _db, _pitch): heard.append([id, bus]))
	lp.set_tab(M0Loop.Tab.MARKET)
	hud.tactile_audio.advance_time(1.0)
	lp.dispatch_action(M0Loop.ACT_SUBMIT)
	if not heard.has([TactileAudio.ORDER_BUY, TactileAudio.BUS_MARKET]) or not heard.has([TactileAudio.ORDER_FILL, TactileAudio.BUS_MARKET]):
		return "BUY fill did not play ORDER_BUY + ORDER_FILL: %s" % str(heard)
	# A SELL fill plays ORDER_SELL + ORDER_FILL.
	heard.clear()
	hud.tactile_audio.advance_time(1.0)
	hud.gamepad_focus.set_order_side(GamepadFocus.OrderSide.SELL)
	hud.gamepad_focus.set_quantity(1)
	lp.dispatch_action(M0Loop.ACT_SUBMIT)
	if not heard.has([TactileAudio.ORDER_SELL, TactileAudio.BUS_MARKET]) or not heard.has([TactileAudio.ORDER_FILL, TactileAudio.BUS_MARKET]):
		return "SELL fill did not play ORDER_SELL + ORDER_FILL: %s" % str(heard)
	# A rejected order bumps instead of playing fill SFX.
	heard.clear()
	hud.tactile_audio.advance_time(1.0)
	hud.gamepad_focus.set_order_side(GamepadFocus.OrderSide.SELL)
	hud.gamepad_focus.set_quantity(999)
	lp.dispatch_action(M0Loop.ACT_SUBMIT)
	for h in heard:
		if h[0] in [TactileAudio.MARKET_BELL, TactileAudio.ORDER_FILL, TactileAudio.ORDER_BUY, TactileAudio.ORDER_SELL]:
			return "rejected order must not play trade/fill SFX: %s" % str(heard)
	return "ok"


func test_button_clicks_carry_pitch_jitter() -> String:
	var a := TactileAudio.new()
	var pitches: Array = []
	a.sound_played.connect(func(_id, _bus, _db, p): pitches.append(p))
	for i in 12:
		a.advance_time(0.037 * float(i + 1) + 0.1)
		a.play_sfx(TactileAudio.KEY_CLICK_DOWN)
	var distinct: Dictionary = {}
	for p in pitches:
		distinct[snappedf(p, 0.001)] = true
		if absf(p - 1.0) > TactileAudio.PITCH_JITTER_RANGE + 0.0001:
			return "pitch %f outside jitter range" % p
	if distinct.size() < 3:
		return "clicks should vary in pitch, saw %d distinct values" % distinct.size()
	return "ok"


func test_stage_change_modulates_drone() -> String:
	var ctx := _loop()
	var rc: RunController = ctx["rc"]
	var hud: OrbitalHUD = ctx["hud"]
	var lp: M0Loop = ctx["loop"]
	var audio: TactileAudio = hud.tactile_audio
	var events: Array = []
	audio.tension_level_changed.connect(func(stage, freq): events.append([stage, freq]))
	var vol0: float = audio.current_drone_volume_db
	var freq0: float = audio.current_drone_freq
	rc.doomsday.ticks_remaining = 81001  # just under 75% of the 120-round run
	lp.advance(FRAME)
	if events.size() != 1 or events[0][0] != DoomsdayClock.Stage.UNSTABLE:
		return "stage change did not reach the audio engine: %s" % str(events)
	if audio.current_drone_freq <= freq0 or audio.current_drone_volume_db <= vol0:
		return "drone should rise in pitch and volume on UNSTABLE"
	var last_vol: float = audio.current_drone_volume_db
	for stage in [DoomsdayClock.Stage.CRITICAL, DoomsdayClock.Stage.IMMINENT, DoomsdayClock.Stage.COLLAPSED]:
		audio.update_doomsday_stage(stage)
		if audio.current_drone_volume_db <= last_vol:
			return "drone volume must climb with each stage (stage %d)" % stage
		last_vol = audio.current_drone_volume_db
	if absf(audio.get_drone_pitch_scale() - TactileAudio.DRONE_STAGE_HZ[4] / TactileAudio.PAD_BASE_HZ) > 0.001:
		return "COLLAPSED pad pitch scale should follow DRONE_STAGE_HZ"
	return "ok"


func test_main_scene_runs_the_loop() -> String:
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var main: Variant = packed.instantiate()
	var rc: RunController = main.start_new_run(11)
	if main.controller != rc or main.hud.controller != rc or main.loop.controller != rc:
		main.free()
		return "start_new_run did not bind the controller everywhere"
	if not main.loop.market.has_book("mars", "FUEL") or not main.loop.market.has_book("earth", "FUEL"):
		main.free()
		return "Mars and Earth books missing"
	main._process(0.1)
	if rc.sim_clock.total_ticks < 5:
		main.free()
		return "_process did not advance the SimClock (%d ticks)" % rc.sim_clock.total_ticks
	var rb := InputEventJoypadButton.new()
	rb.button_index = JOY_BUTTON_RIGHT_SHOULDER
	rb.pressed = true
	if not main.handle_input(rb) or main.loop.tab_name() != "MARKET":
		main.free()
		return "Main.handle_input did not reach the loop"
	var d: Dictionary = main.to_dict()
	if d["loop"]["tab"] != "MARKET" or d["hud"]["header"]["speed_label"] != "1x":
		main.free()
		return "to_dict missing loop state: %s" % str(d["loop"])
	main.initialize_systems(null)
	if main.loop.controller != null or main._process(0.1) != null:
		main.free()
		return "unbinding should leave the loop controller-less"
	main.free()
	return "ok"


func test_main_scene_audio_nodes_follow_the_drone() -> String:
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var main: Variant = packed.instantiate()
	main.start_new_run(3)
	main._setup_audio()
	if main.sfx_players.size() != main.SFX_POLYPHONY + main.PRIORITY_VOICES or main.drone_player == null:
		main.free()
		return "audio players not created"
	if main.drone_player.stream == null or not is_equal_approx(main.drone_player.volume_db, main._current_ambient_volume_db()):
		main.free()
		return "drone not primed from the NORMAL stage"
	var vol0: float = main.drone_player.volume_db
	main.tactile_audio.update_doomsday_stage(DoomsdayClock.Stage.CRITICAL)
	if main.drone_player.volume_db <= vol0 or absf(main.drone_player.pitch_scale - TactileAudio.DRONE_STAGE_HZ[2] / TactileAudio.PAD_BASE_HZ) > 0.001:
		main.free()
		return "drone player not modulated: vol %f pitch %f" % [main.drone_player.volume_db, main.drone_player.pitch_scale]
	main.free()
	return "ok"



func test_navigation_plays_exactly_one_sound() -> String:
	var ctx := _loop()
	var hud: OrbitalHUD = ctx["hud"]
	var lp: M0Loop = ctx["loop"]
	lp.set_tab(M0Loop.Tab.MARKET)
	var heard: Array = []
	hud.tactile_audio.sound_played.connect(func(id, _bus, _db, _pitch): heard.append(id))
	for action in [M0Loop.ACT_STATION_NEXT, M0Loop.ACT_COMMODITY_NEXT, M0Loop.ACT_UP, M0Loop.ACT_RIGHT, M0Loop.ACT_TAB_NEXT]:
		heard.clear()
		hud.tactile_audio.advance_time(1.0)
		if not lp.dispatch_action(action):
			return "%s was not handled" % action
		if heard.size() != 1:
			return "%s played %d sounds: %s" % [action, heard.size(), str(heard)]
	return "ok"


func test_default_bus_layout_declares_every_modelled_bus() -> String:
	var layout := load("res://default_bus_layout.tres") as AudioBusLayout
	if layout == null:
		return "res://default_bus_layout.tres missing"
	# The project loads it as AudioServer's layout at startup (default setting).
	for bus_name in TactileAudio.ALL_BUSES:
		if AudioServer.get_bus_index(bus_name) < 0:
			return "AudioServer has no bus '%s'" % bus_name
	var a := TactileAudio.new()
	for bus_name in TactileAudio.ALL_BUSES:
		var idx := AudioServer.get_bus_index(bus_name)
		if AudioServer.get_bus_send(idx) != "Master" and idx != 0:
			return "bus %s does not send to Master" % bus_name
		if idx != 0 and absf(AudioServer.get_bus_volume_db(idx) - a.get_bus_base_db(bus_name) + a.get_bus_base_db(TactileAudio.BUS_MASTER)) > 0.01:
			return "bus %s layout volume disagrees with the model default" % bus_name
	return "ok"


func test_main_scene_syncs_mutes_and_volumes_to_audio_server() -> String:
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var main: Variant = packed.instantiate()
	main.start_new_run(3)
	main._setup_audio()
	var ui_idx := AudioServer.get_bus_index(TactileAudio.BUS_UI)
	main.tactile_audio.set_bus_mute(TactileAudio.BUS_UI, true)
	var muted := AudioServer.is_bus_mute(ui_idx)
	main.tactile_audio.set_bus_mute(TactileAudio.BUS_UI, false)
	var unmuted := not AudioServer.is_bus_mute(ui_idx)
	main.tactile_audio.set_bus_volume(TactileAudio.BUS_UI, 0.5)
	var db := AudioServer.get_bus_volume_db(ui_idx)
	main.tactile_audio.set_bus_volume(TactileAudio.BUS_UI, 0.85)
	main.free()
	if not muted or not unmuted:
		return "model mute did not reach the AudioServer bus"
	if absf(db - linear_to_db(0.5)) > 0.01:
		return "model volume did not reach the AudioServer bus: %f" % db
	return "ok"


func test_priority_sounds_are_never_dropped_behind_clicks() -> String:
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var main: Variant = packed.instantiate()
	main.start_new_run(3)
	main._setup_audio()
	var routine: int = main.SFX_POLYPHONY
	var total: int = main.sfx_players.size()
	if total != routine + main.PRIORITY_VOICES:
		main.free()
		return "expected reserved priority voices"
	var busy: Array[bool] = []
	busy.resize(total)
	busy.fill(false)
	for i in routine:
		busy[i] = true
	var routine_drop: int = main.choose_sfx_voice(false, busy)
	var alarm_voice: int = main.choose_sfx_voice(true, busy)
	# All voices busy: an alarm steals the oldest routine voice, never a priority one.
	busy.fill(true)
	main.audio_driver._voice_order.assign([5, 2, 9, 7, 3, 4])
	main.audio_driver._voice_priority.assign([false, false, false, false, true, true])
	var stolen: int = main.choose_sfx_voice(true, busy)
	var routine_none: int = main.choose_sfx_voice(false, busy)
	var is_prio: bool = main.tactile_audio.is_priority_sound(TactileAudio.ALARM_CRITICAL) and main.tactile_audio.is_priority_sound(TactileAudio.ALARM_WARNING) and main.tactile_audio.is_priority_sound(TactileAudio.MARKET_BELL) and not main.tactile_audio.is_priority_sound(TactileAudio.KEY_CLICK_DOWN)
	main.free()
	if routine_drop != -1:
		return "routine sound should be dropped when its voices are busy, got %d" % routine_drop
	if alarm_voice < routine:
		return "alarm must take a reserved voice when clicks hold the routine ones, got %d" % alarm_voice
	if stolen != 1:
		return "with every voice busy an alarm must steal the oldest routine voice (1), got %d" % stolen
	if routine_none != -1:
		return "routine sounds must not steal"
	if not is_prio:
		return "priority set wrong"
	return "ok"


func test_market_board_marks_selected_commodity_and_hints_right_stick() -> String:
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var main: Variant = packed.instantiate()
	main.start_new_run(3)
	main.hud.set_commodity("ORE")
	main.loop.set_tab(M0Loop.Tab.MARKET)
	main._resolve_child_nodes()
	main._build_readouts()
	main._refresh_readouts()
	var rows: PackedStringArray = main.panel_text(main.market_modal).split("\n")
	var marked: Array = []
	for i in rows.size() - 1:
		if rows[i] == Loc.t("HUD_LADDER_MARKER"):
			marked.append(rows[i + 1])
	var ok_marker: bool = marked.size() == 1 and "ORE" in marked[0]
	var hint_ok: bool = "R-STICK" in main.panel_text(main.sidebar_panel) and "R-STICK commodity" in main.panel_text(main.market_modal)
	main.free()
	if not ok_marker:
		return "selected commodity not uniquely marked at its row: %s" % str(marked)
	if not hint_ok:
		return "right-stick commodity control missing from the hints"
	return "ok"


func test_credit_desk_borrow_and_service_debt_on_fleet_tab() -> String:
	var ctx := _loop()
	var rc: RunController = ctx["rc"]
	var hud: OrbitalHUD = ctx["hud"]
	var lp: M0Loop = ctx["loop"]
	var heard: Array = []
	hud.tactile_audio.sound_played.connect(func(id, _bus, _db, _pitch): heard.append(id))
	# Credit desk direct actions stay inert outside Tab.FLEET.
	if lp.dispatch_action(M0Loop.ACT_BORROW_CR) or lp.dispatch_action(M0Loop.ACT_SERVICE_DEBT):
		return "credit desk actions must stay inert outside Tab.FLEET"
	lp.set_tab(M0Loop.Tab.FLEET)
	# Fresh run: 5000 CR cash, 0 debt -> LTV cap 10000, headroom 10000.
	var st0: Dictionary = lp.credit_desk_state()
	if not bool(st0["can_borrow"]) or bool(st0["can_service"]) or int(st0["headroom"]) != 10000:
		return "initial credit desk state wrong: %s" % str(st0)
	# Cannot pay when debt is 0.
	heard.clear()
	hud.tactile_audio.advance_time(1.0)
	if lp.dispatch_action(M0Loop.ACT_SERVICE_DEBT) or lp.last_debt_reason != "NO_DEBT" or not heard.has(TactileAudio.NAV_BUMP):
		return "service_debt with 0 debt should refuse with NO_DEBT and bump"
	# Draw 5000 CR via ACT_BORROW_CR.
	heard.clear()
	hud.tactile_audio.advance_time(1.0)
	if not lp.dispatch_action(M0Loop.ACT_BORROW_CR) or rc.cr != 10000 or rc.doomsday.principal_debt != 5000:
		return "ACT_BORROW_CR failed: cr=%d debt=%d reason=%s" % [rc.cr, rc.doomsday.principal_debt, lp.last_debt_reason]
	if not heard.has(TactileAudio.MARKET_BELL):
		return "ACT_BORROW_CR did not ring market bell: %s" % str(heard)
	# Draw another 5000 CR via ACT_CREDIT (G / R3) on Fleet tab -> reaches LTV cap 10000.
	if not lp.dispatch_action(M0Loop.ACT_CREDIT) or rc.cr != 15000 or rc.doomsday.principal_debt != 10000:
		return "ACT_CREDIT on Fleet tab failed: cr=%d debt=%d" % [rc.cr, rc.doomsday.principal_debt]
	if lp.dispatch_action(M0Loop.ACT_BORROW_CR) or lp.last_debt_reason != "AT_LIMIT":
		return "borrowing past LTV cap must refuse with AT_LIMIT, got %s" % lp.last_debt_reason
	# Accrue some burn and interest, then pay down via ACT_SHARES (F / L3) on Fleet tab.
	rc.doomsday.accrued_interest = 100
	rc.doomsday.accrued_burn = 200
	if not lp.dispatch_action(M0Loop.ACT_SHARES) or rc.cr != 10000:
		return "ACT_SHARES (pay debt) on Fleet tab failed: cr=%d reason=%s" % [rc.cr, lp.last_debt_reason]
	if rc.doomsday.accrued_interest != 0 or rc.doomsday.accrued_burn != 0 or rc.doomsday.principal_debt != 5300:
		return "debt priority wrong after 5000 payment: int=%d burn=%d prin=%d" % [rc.doomsday.accrued_interest, rc.doomsday.accrued_burn, rc.doomsday.principal_debt]
	# Overlay blocks credit desk actions.
	lp.overlay_state = M0Loop.OVERLAY_CHAPTER_11
	if lp.dispatch_action(M0Loop.ACT_BORROW_CR) or lp.dispatch_action(M0Loop.ACT_SERVICE_DEBT):
		return "overlay must block credit desk actions"
	lp.overlay_state = M0Loop.OVERLAY_NONE
	# Transit blocks borrow and service.
	rc.docked_at = ""
	rc.transit = {"origin": "earth", "destination": "mars", "depart_tick": 0, "arrive_tick": 900, "rounds": 1, "toll": 0}
	if lp.borrow_credit() or lp.last_debt_reason != "IN_TRANSIT":
		return "in-transit borrow must refuse with IN_TRANSIT"
	if lp.service_debt() or lp.last_debt_reason != "IN_TRANSIT":
		return "in-transit service_debt must refuse with IN_TRANSIT"
	return "ok"


func test_contracts_wired_on_start_arrival_accept_and_next_run() -> String:
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var main: MainScene = packed.instantiate()
	var rc: RunController = main.start_new_run(17)
	if rc.contracts == null or not rc.contracts.auto_post_offers:
		main.free()
		return "start_new_run must call attach_contracts(true)"
	var lp: M0Loop = main.loop
	var offer: Dictionary = rc.contracts.post_offer({
		"id": "c_mars_earth",
		"origin": "mars",
		"destination": "earth",
		"commodity": "ORE",
		"qty": 4,
		"reward_cr": 1200,
		"deadline_round": 12,
	}, 0)
	if offer.is_empty():
		main.free()
		return "failed to post test offer"
	# Accept action is inert outside Tab.FLEET.
	lp.set_tab(M0Loop.Tab.MAP)
	if lp.dispatch_action(M0Loop.ACT_ACCEPT_CONTRACT):
		main.free()
		return "ACT_ACCEPT_CONTRACT must stay inert outside Tab.FLEET"
	lp.set_tab(M0Loop.Tab.FLEET)
	if not lp.dispatch_action(M0Loop.ACT_ACCEPT_CONTRACT):
		main.free()
		return "ACT_ACCEPT_CONTRACT failed on Tab.FLEET: %s" % lp.last_contract_reason
	if rc.contracts.active.size() != 1:
		main.free()
		return "expected 1 active contract after accept, got %d" % rc.contracts.active.size()
	# Simulate arrival at destination with full cargo -> auto-fulfills on _on_transit_arrived.
	rc.cargo["ORE"] = 4
	rc.docked_at = "earth"
	var cr0: int = rc.cr
	lp._on_transit_arrived({"origin": "mars", "destination": "earth"})
	if rc.contracts.active.size() != 0 or rc.cr != cr0 + 1200:
		main.free()
		return "arrival did not fulfill contract: active=%d cr=%d want=%d" % [rc.contracts.active.size(), rc.cr, cr0 + 1200]
	# Next run keeps contracts attached with auto_post_offers enabled.
	var next_rc: RunController = lp.start_next_run()
	var ok_next: bool = next_rc != null and next_rc.contracts != null and next_rc.contracts.auto_post_offers
	main.free()
	if not ok_next:
		return "start_next_run did not keep contracts attached with auto_post_offers"
	# Bare controller without contracts stays bare across start_next_run.
	var bare_lp := M0Loop.new(OrbitalHUD.new(RunController.new(null, 18)))
	var bare_next: RunController = bare_lp.start_next_run()
	return "ok" if bare_next != null and bare_next.contracts == null else "bare controller must not gain contracts on start_next_run"


func test_salvage_encounter_modal_and_arrival_tracking() -> String:
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	# 1. Deterministic non-spawning roll (seed 23, ceres, round 0 -> hash % 100 = 61 >= 25).
	var main_miss: MainScene = packed.instantiate()
	var rc_miss: RunController = main_miss.start_new_run(23)
	var lp_miss: M0Loop = main_miss.loop
	rc_miss.docked_at = "ceres"
	lp_miss._on_transit_arrived({"origin": "mars", "destination": "ceres"})
	var miss_ok: bool = not lp_miss.has_pending_salvage() and lp_miss.overlay_state == M0Loop.OVERLAY_NONE
	main_miss.free()
	if not miss_ok:
		return "non-spawning seed 23 should not queue or open salvage encounter"

	# 2. Deterministic spawning roll (seed 3, ceres, round 0 -> belt 25% hit) auto-opens OVERLAY_SALVAGE.
	var main: MainScene = packed.instantiate()
	var rc: RunController = main.start_new_run(3)
	var lp: M0Loop = main.loop
	rc.docked_at = "ceres"
	lp._on_transit_arrived({"origin": "mars", "destination": "ceres"})
	if not lp.has_pending_salvage():
		main.free()
		return "spawning arrival should record pending_salvage"
	if lp.overlay_state != M0Loop.OVERLAY_SALVAGE or not rc.sim_clock.paused:
		main.free()
		return "_on_transit_arrived did not auto-open OVERLAY_SALVAGE and pause clock"
	var m: Dictionary = main._resolution_model()
	if str(m.get("art_id", "")) != "salvage_beacon" or str(m.get("eyebrow", "")) != tr("SALVAGE_EYEBROW") or not str(m).contains(tr("SALVAGE_ACT_RECOVER")) or not str(m).contains(tr("SALVAGE_ACT_IGNORE")):
		main.free()
		return "unexpected localized salvage modal model: %s" % str(m)
	if not lp.dispatch_action(M0Loop.ACT_DOWN) or lp.salvage_cursor != 1:
		main.free()
		return "ACT_DOWN did not move salvage cursor to 1"
	if not lp.dispatch_action(M0Loop.ACT_UP) or lp.salvage_cursor != 0:
		main.free()
		return "ACT_UP did not move salvage cursor to 0"
	if not lp.dispatch_action(M0Loop.ACT_SUBMIT) or lp.overlay_state != M0Loop.OVERLAY_NONE or lp.has_pending_salvage():
		main.free()
		return "ACT_SUBMIT did not resolve salvage encounter and close modal"
	if not bool(lp.last_salvage_result.get("ok", false)) or rc.sim_clock.paused:
		main.free()
		return "salvage resolution failed or left clock paused: %s" % str(lp.last_salvage_result)
	# Cannot reopen already-claimed beacon for the same station/round.
	var reopened: bool = lp.open_salvage_encounter("ceres")
	if reopened:
		main.free()
		return "claimed salvage beacon should not reopen on same station/round"

	# 3. Deferred pending_salvage raises via _raise_next_pending_overlay() after clearing another overlay.
	lp.pending_salvage = {"station": "mars", "round": rc.get_current_round(), "key": "%d:mars" % rc.get_current_round()}
	lp.overlay_state = M0Loop.OVERLAY_NONE
	lp._raise_next_pending_overlay()
	var deferred_ok: bool = lp.overlay_state == M0Loop.OVERLAY_SALVAGE and rc.sim_clock.paused
	main.free()
	if not deferred_ok:
		return "_raise_next_pending_overlay did not raise pending_salvage"

	# 4. Belt spawn rate (25%) > inner spawn rate (10%) deterministically.
	var belt_hits: int = 0
	var inner_hits: int = 0
	for s in 200:
		if M0Loop.should_spawn_salvage(s, 1, "ceres", "mars"):
			belt_hits += 1
		if M0Loop.should_spawn_salvage(s, 1, "earth", "mars"):
			inner_hits += 1
	if belt_hits <= inner_hits or belt_hits == 0 or inner_hits == 0:
		return "unexpected salvage spawn distribution: belt=%d/200 inner=%d/200" % [belt_hits, inner_hits]
	return "ok"


func test_accept_contract_keyboard_gamepad_bindings_on_fleet_tab() -> String:
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var main: MainScene = packed.instantiate()
	var rc: RunController = main.start_new_run(19)
	var lp: M0Loop = main.loop
	rc.docked_at = "mars"
	rc.contracts.post_offer({"id": "kb_ctr", "origin": "mars", "destination": "earth", "commodity": "ORE", "qty": 2, "reward_cr": 600, "deadline_round": 12}, 0)
	rc.contracts.post_offer({"id": "pad_ctr", "origin": "mars", "destination": "luna", "commodity": "FRAG", "qty": 2, "reward_cr": 500, "deadline_round": 12}, 0)
	var emitted: Array = []
	lp.action_handled.connect(func(act): emitted.append(act))

	var key_c := InputEventKey.new()
	key_c.physical_keycode = KEY_C
	key_c.pressed = true
	var pad_p2 := InputEventJoypadButton.new()
	pad_p2.button_index = JOY_BUTTON_PADDLE2
	pad_p2.pressed = true

	# Inert outside Tab.FLEET.
	lp.set_tab(M0Loop.Tab.MAP)
	if lp.handle_input(key_c) or lp.handle_input(pad_p2) or not rc.contracts.active.is_empty():
		main.free()
		return "contract accept bindings must stay inert outside Tab.FLEET"

	# Inert while an overlay is open.
	lp.set_tab(M0Loop.Tab.FLEET)
	lp.overlay_state = M0Loop.OVERLAY_CHAPTER_11
	if lp.handle_input(key_c) or lp.handle_input(pad_p2) or not rc.contracts.active.is_empty():
		main.free()
		return "contract accept bindings must stay inert under an overlay"
	lp.overlay_state = M0Loop.OVERLAY_NONE

	# Keyboard C accepts first offer.
	if not lp.handle_input(key_c) or rc.contracts.active.size() != 1:
		main.free()
		return "KEY_C did not accept contract on Tab.FLEET: active=%d reason=%s" % [rc.contracts.active.size(), lp.last_contract_reason]
	# Gamepad PADDLE2 accepts second offer.
	if not lp.handle_input(pad_p2) or rc.contracts.active.size() != 2:
		main.free()
		return "JOY_BUTTON_PADDLE2 did not accept contract on Tab.FLEET: active=%d reason=%s" % [rc.contracts.active.size(), lp.last_contract_reason]
	var ok_emit: bool = emitted.count(M0Loop.ACT_ACCEPT_CONTRACT) == 2

	# InputEventAction also routes cleanly (re-open a slot by completing one).
	rc.contracts.active.clear()
	rc.contracts.post_offer({"id": "act_ctr", "origin": "mars", "destination": "ceres", "commodity": "ORE", "qty": 1, "reward_cr": 400, "deadline_round": 12}, 0)
	var ev_act := InputEventAction.new()
	ev_act.action = M0Loop.ACT_ACCEPT_CONTRACT
	ev_act.pressed = true
	if M0Loop.ACT_ACCEPT_CONTRACT != "m0_accept_contract" or not M0Loop.ALL_ACTIONS.has(M0Loop.ACT_ACCEPT_CONTRACT) or not InputMap.has_action(M0Loop.ACT_ACCEPT_CONTRACT):
		main.free()
		return "m0_accept_contract must be registered in M0Loop.ALL_ACTIONS and InputMap"
	var ok_act: bool = lp.handle_input(ev_act) and rc.contracts.active.size() == 1
	# Refusal posts HL_CONTRACT_REFUSED headline.
	rc.contracts.available.clear()
	var refused: bool = not lp.accept_station_contract()
	var saw_refused: bool = false
	for h in main.hud.get_recent_headlines(6):
		if str(h.get("key", "")) == "HL_CONTRACT_REFUSED":
			saw_refused = true
	# Remapping m0_accept_contract redirects input away from hardcoded KEY_C.
	var def_b: Dictionary = InputRemap.defaults()
	var k_f9 := InputEventKey.new()
	k_f9.physical_keycode = KEY_F9
	var rebound: Dictionary = InputRemap.rebind(def_b, M0Loop.ACT_ACCEPT_CONTRACT, k_f9)
	var ok_rebind: bool = bool(rebound.get("ok", false))
	if ok_rebind:
		InputRemap.apply(rebound["bindings"])
	var key_f9 := InputEventKey.new()
	key_f9.physical_keycode = KEY_F9
	key_f9.pressed = true
	rc.contracts.active.clear()
	rc.contracts.post_offer({"id": "remap_ctr", "origin": "mars", "destination": "ceres", "commodity": "ORE", "qty": 1, "reward_cr": 400, "deadline_round": 12}, 0)
	var old_key_inert: bool = not lp.handle_input(key_c)
	var new_key_works: bool = lp.handle_input(key_f9) and rc.contracts.active.size() == 1
	InputRemap.apply(def_b)
	main.free()
	if not ok_emit:
		return "expected 2 ACT_ACCEPT_CONTRACT emissions, got %s" % str(emitted)
	if not ok_act:
		return "InputEventAction(ACT_ACCEPT_CONTRACT) did not accept contract on Tab.FLEET"
	if not refused or not saw_refused:
		return "accept_station_contract refusal did not post HL_CONTRACT_REFUSED"
	if not ok_rebind or not old_key_inert or not new_key_works:
		return "m0_accept_contract did not respect InputRemap (rebind=%s old_inert=%s new_ok=%s)" % [str(ok_rebind), str(old_key_inert), str(new_key_works)]
	return "ok"


func test_adopt_policy_routes_threshold_takeover_event_and_refreshes_mods() -> String:
	var ctx := _loop(55)
	var rc: RunController = ctx["rc"]
	var hud: OrbitalHUD = ctx["hud"]
	var lp: M0Loop = ctx["loop"]
	rc.world = Barons.for_new_run()
	lp._attach_world()
	var bid: String = str(rc.world.ids()[0])
	var base_thresh: int = Takeover.threshold_for(rc.world, Takeover.PLAYER, rc)
	rc.world.state(bid).shares[Takeover.PLAYER] = base_thresh - 20
	rc.attach_policies()
	rc.policies.earned = 1
	lp._raise_policy_if_pending()
	if lp.overlay_state != M0Loop.OVERLAY_POLICY:
		return "expected OVERLAY_POLICY before adopting policy"
	if not lp.adopt_policy("synergy_review"):
		return "loop.adopt_policy('synergy_review') returned false"
	if rc.world.state(bid).holder != Takeover.PLAYER:
		return "threshold-triggered takeover did not transfer holder to player"
	var saw_takeover := false
	for h in hud.get_recent_headlines(6):
		if str(h.get("category", "")) == "INSOLVENCY" and str(h.get("text", "")).contains("You take over "):
			saw_takeover = true
	if not saw_takeover:
		return "adopt_policy did not route threshold takeover to _post_baron_event: %s" % str(hud.get_recent_headlines(6))
	return "ok"


func test_credit_desk_would_bankrupt_reasons_headlines_and_state_parity() -> String:
	if M0Loop.debt_reason_key("WOULD_BANKRUPT") != "FLEET_DEBT_WOULD_BANKRUPT":
		return "debt_reason_key('WOULD_BANKRUPT') mismatch: %s" % M0Loop.debt_reason_key("WOULD_BANKRUPT")
	var ctx := _loop(59)
	var rc: RunController = ctx["rc"]
	var hud: OrbitalHUD = ctx["hud"]
	var lp: M0Loop = ctx["loop"]
	lp.set_tab(M0Loop.Tab.FLEET)

	# 1. Already-insolvent state (e.g. during Deferred Audit grace ticks):
	#    borrow must be disabled in credit_desk_state and refused with WOULD_BANKRUPT + headline,
	#    while service_debt remains permitted to reduce debt.
	rc.cr = 2000
	rc.doomsday.clear_debt()
	rc.doomsday.add_principal(5000)
	rc.pending_bankruptcy = false
	var st_ins: Dictionary = lp.credit_desk_state()
	if bool(st_ins["can_borrow"]) or int(st_ins["borrow_amount"]) != 0 or int(st_ins["headroom"]) != 0:
		return "insolvent credit_desk_state must report can_borrow=false and 0 borrow/headroom: %s" % str(st_ins)
	if not bool(st_ins["can_service"]) or int(st_ins["service_amount"]) != 2000:
		return "insolvent credit_desk_state must still allow debt service up to CR: %s" % str(st_ins)
	var before_hl: int = hud.galnet_headlines.size()
	if lp.borrow_credit() or lp.last_debt_reason != "WOULD_BANKRUPT":
		return "borrow_credit while insolvent must fail with WOULD_BANKRUPT, got '%s'" % lp.last_debt_reason
	var latest_b: Dictionary = hud.get_recent_headlines(1)[0] if not hud.galnet_headlines.is_empty() else {}
	if hud.galnet_headlines.size() <= before_hl or str(latest_b.get("key", "")) != "HL_CREDIT_DESK_REFUSED" or str(latest_b.get("category", "")) != "DEBT" or str(latest_b.get("severity", "")) != "WARNING":
		return "borrow_credit WOULD_BANKRUPT did not post HL_CREDIT_DESK_REFUSED DEBT WARNING headline: %s" % str(latest_b)
	var b_args: Array = latest_b.get("args", []) as Array
	if b_args.is_empty() or str((b_args[0] as Dictionary).get("id", "")) != "FLEET_DEBT_WOULD_BANKRUPT":
		return "borrow_credit WOULD_BANKRUPT headline missing FLEET_DEBT_WOULD_BANKRUPT arg: %s" % str(latest_b)
	if not lp.service_debt() or rc.cr != 0 or rc.doomsday.principal_debt != 3000:
		return "service_debt while insolvent should pay down available CR: cr=%d debt=%d" % [rc.cr, rc.doomsday.principal_debt]

	# 2. Solvent pre-check but post-borrow Chapter11.assess fails (cr < 0 + hull liquidation value):
	#    credit_desk_state must mirror the post-borrow dry-run and report can_borrow=false.
	rc.cr = -6000
	rc.ships = [{"id": "starter_hull", "hull_value_cr": 8000}]
	rc.doomsday.clear_debt()
	if bool(rc.assess()["insolvent"]):
		return "expected dry-run fixture to start solvent"
	var st_dry: Dictionary = lp.credit_desk_state()
	if bool(st_dry["can_borrow"]) or int(st_dry["borrow_amount"]) != 0:
		return "credit_desk_state missed post-borrow Chapter11 insolvency dry-run: %s" % str(st_dry)
	if lp.borrow_credit() or lp.last_debt_reason != "WOULD_BANKRUPT":
		return "borrow_credit post-action insolvency must preserve WOULD_BANKRUPT, got '%s'" % lp.last_debt_reason

	# 3. service_debt refusal posts HL_CREDIT_DESK_REFUSED headline and preserves NO_CR.
	rc.cr = 0
	rc.doomsday.add_principal(1000)
	var before_pay_hl: int = hud.galnet_headlines.size()
	if lp.service_debt() or lp.last_debt_reason != "NO_CR":
		return "service_debt with 0 CR must fail with NO_CR, got '%s'" % lp.last_debt_reason
	var latest_p: Dictionary = hud.get_recent_headlines(1)[0] if not hud.galnet_headlines.is_empty() else {}
	if hud.galnet_headlines.size() <= before_pay_hl or str(latest_p.get("key", "")) != "HL_CREDIT_DESK_REFUSED" or str(latest_p.get("category", "")) != "DEBT":
		return "service_debt refusal did not post HL_CREDIT_DESK_REFUSED DEBT headline: %s" % str(latest_p)
	return "ok"


func test_distinct_trade_auction_overlay_and_release_sfx() -> String:
	var ctx := _loop(59)
	var rc: RunController = ctx["rc"]
	var hud: OrbitalHUD = ctx["hud"]
	var lp: M0Loop = ctx["loop"]
	var heard: Array = []
	hud.tactile_audio.sound_played.connect(func(id, _bus, _db, _pitch): heard.append(id))

	# 1. Auction queued plays ORDER_BUY / ORDER_SELL without ORDER_FILL.
	heard.clear()
	hud.tactile_audio.advance_time(1.0)
	lp._on_auction_queued({"side": "BUY", "qty": 1, "station": "earth", "commodity": "ORE", "limit_price": 10, "close_round": 2, "baron": "sol_central"})
	if not heard.has(TactileAudio.ORDER_BUY) or heard.has(TactileAudio.ORDER_FILL):
		return "auction BUY queued SFX wrong: %s" % str(heard)
	heard.clear()
	hud.tactile_audio.advance_time(1.0)
	lp._on_auction_queued({"side": "SELL", "qty": 1, "station": "earth", "commodity": "ORE", "limit_price": 10, "close_round": 2, "baron": "sol_central"})
	if not heard.has(TactileAudio.ORDER_SELL) or heard.has(TactileAudio.ORDER_FILL):
		return "auction SELL queued SFX wrong: %s" % str(heard)

	# 2. Auction cancel plays ORDER_CANCEL.
	rc.world = Barons.for_new_run()
	lp.dock_at("earth")
	var au_q: Dictionary = rc.world.submit_auction_order(rc, "earth", "BUY", 1, 10)
	if bool(au_q.get("ok", false)):
		heard.clear()
		hud.tactile_audio.advance_time(1.0)
		if lp.withdraw_auction_orders() <= 0 or not heard.has(TactileAudio.ORDER_CANCEL):
			return "withdraw_auction_orders did not play ORDER_CANCEL: %s" % str(heard)

	# 3. _set_overlay plays MODAL_OPEN on open and MODAL_CLOSE on close (not on overlay->overlay).
	heard.clear()
	hud.tactile_audio.advance_time(1.0)
	lp._set_overlay(M0Loop.OVERLAY_CHAPTER_11)
	if not heard.has(TactileAudio.MODAL_OPEN):
		return "_set_overlay open did not play MODAL_OPEN: %s" % str(heard)
	heard.clear()
	hud.tactile_audio.advance_time(1.0)
	lp._set_overlay(M0Loop.OVERLAY_COLLAPSED)
	if heard.has(TactileAudio.MODAL_OPEN) or heard.has(TactileAudio.MODAL_CLOSE):
		return "_set_overlay overlay->overlay should not replay modal open/close: %s" % str(heard)
	heard.clear()
	hud.tactile_audio.advance_time(1.0)
	lp._set_overlay(M0Loop.OVERLAY_NONE)
	if not heard.has(TactileAudio.MODAL_CLOSE):
		return "_set_overlay close did not play MODAL_CLOSE: %s" % str(heard)

	# 4. Tracked action release emits KEY_CLICK_UP; untracked release does not.
	lp.set_tab(M0Loop.Tab.MARKET)
	var untracked_rel := InputEventAction.new()
	untracked_rel.action = M0Loop.ACT_RIGHT
	untracked_rel.pressed = false
	heard.clear()
	hud.tactile_audio.advance_time(1.0)
	if lp.handle_input(untracked_rel) or heard.has(TactileAudio.KEY_CLICK_UP):
		return "untracked action release must not play KEY_CLICK_UP or return true: %s" % str(heard)
	var press_r := InputEventAction.new()
	press_r.action = M0Loop.ACT_RIGHT
	press_r.pressed = true
	if not lp.handle_input(press_r):
		return "ACT_RIGHT press on Tab.MARKET failed"
	heard.clear()
	hud.tactile_audio.advance_time(1.0)
	if not lp.handle_input(untracked_rel) or not heard.has(TactileAudio.KEY_CLICK_UP):
		return "tracked action release did not play KEY_CLICK_UP: %s" % str(heard)
	return "ok"


func test_interactive_piracy_overlay_and_escort_toggle() -> String:
	var rc := RunController.new(null, 84, DoomsdayClock.new(108000, 0, 5, 100, 60))
	rc.world = Barons.for_new_run()
	for k in ["bounty_chance_bps", "react_chance_bps", "decide_chance_bps"]:
		rc.world.data["rivals"][k] = 0
	var hud := OrbitalHUD.new(rc)
	var lp := M0Loop.new(hud)
	lp.dock_at("mars")
	rc.cr = 10000
	rc.cargo = {"MACHINERY": 80}
	hud.set_station("ceres")

	# Escort toggle quotes 4% of 1,696 CR = 67 CR and toggles via KEY_V on Map tab.
	var eq: Dictionary = lp.escort_quote("ceres")
	if not bool(eq["eligible"]) or not bool(eq["affordable"]) or int(eq["fee"]) != 67:
		return "unexpected escort_quote: %s" % str(eq)
	var ev_v := InputEventKey.new()
	ev_v.physical_keycode = KEY_V
	ev_v.pressed = true
	if not lp.handle_input(ev_v) or not lp.escort_enabled:
		return "KEY_V did not toggle escort ON on Map tab"
	# Force raid on departure and verify escort fee is deducted & OVERLAY_PIRACY opens.
	var saved_corridors: Dictionary = Corridors.data().duplicate(true)
	Corridors.data()["lanes"]["ceres:mars"]["piracy_bps"] = 1000000
	Corridors.data()["hazard"]["delay_bps"] = 0
	Corridors.data()["hazard"]["loss_bps"] = 0
	var left: bool = lp.depart_to_selected()
	Corridors._data = saved_corridors
	if not left:
		return "departure failed: %s" % lp.last_depart_reason
	if lp.escort_enabled or lp.last_escort_fee != 67:
		return "escort fee not applied/reset on depart: enabled=%s fee=%d" % [str(lp.escort_enabled), lp.last_escort_fee]
	if lp.overlay_state != M0Loop.OVERLAY_PIRACY or not rc.sim_clock.paused:
		return "expected OVERLAY_PIRACY paused on forced raid, got overlay=%s paused=%s" % [lp.overlay_state, str(rc.sim_clock.paused)]
	# Resolve by paying ransom via ACT_SUBMIT (cursor starts at 0 = Pay when affordable).
	var cr_before_pay: int = rc.cr
	if not lp.dispatch_action(M0Loop.ACT_SUBMIT):
		return "ACT_SUBMIT failed to resolve OVERLAY_PIRACY pay"
	if lp.overlay_state != M0Loop.OVERLAY_NONE or rc.cr >= cr_before_pay or lp.has_pending_piracy():
		return "piracy pay did not close overlay/deduct CR: overlay=%s cr=%d->%d" % [lp.overlay_state, cr_before_pay, rc.cr]
	return "ok"


func test_ceres_distress_tow_and_doomsday_tribute_actions() -> String:
	var dd := DoomsdayClock.new(108000, 0, 0, 0, 60)
	var rc := RunController.new(null, 17, dd)
	var hud := OrbitalHUD.new(rc)
	var lp := M0Loop.new(hud)
	lp.dock_at("mars")
	rc.cr = 200
	rc.cargo = {}
	# Make Mars FUEL asks empty so the ship is genuinely stranded with 200 CR and 0 debt.
	lp.market.books[StationMarket.book_key("mars", "FUEL")].asks.clear()
	var st_ok: Dictionary = lp.distress_tow_state()
	if not bool(st_ok["eligible"]) or not bool(st_ok["stranded"]):
		return "expected stranded 200 CR 0-debt ship eligible for Ceres tow: %s" % str(st_ok)
	# Reject when debt > 0.
	dd.principal_debt = 100
	if bool(lp.distress_tow_state()["eligible"]) or str(lp.distress_tow_state()["reason"]) != "HAS_DEBT":
		return "distress tow should reject when debt > 0"
	dd.principal_debt = 0
	# Reject when CR out of [50, 499].
	rc.cr = 49
	if bool(lp.distress_tow_state()["eligible"]) or str(lp.distress_tow_state()["reason"]) != "CR_OUT_OF_RANGE":
		return "distress tow should reject at 49 CR"
	rc.cr = 500
	if bool(lp.distress_tow_state()["eligible"]) or str(lp.distress_tow_state()["reason"]) != "CR_OUT_OF_RANGE":
		return "distress tow should reject at 500 CR"
	rc.cr = 200
	var ev_u := InputEventKey.new()
	ev_u.physical_keycode = KEY_U
	ev_u.pressed = true
	if not lp.handle_input(ev_u):
		return "KEY_U did not execute Ceres distress tow"
	if rc.docked_at != "ceres" or rc.cr != 150 or int(rc.cargo.get("FUEL", 0)) != M0Loop.TOW_FUEL_UNITS:
		return "distress tow state wrong: dock=%s cr=%d fuel=%d" % [rc.docked_at, rc.cr, int(rc.cargo.get("FUEL", 0))]
	# Cooldown blocks immediate re-use.
	if lp.request_distress_tow() or lp.last_tow_reason != "COOLDOWN":
		return "distress tow cooldown did not block repeat: %s" % lp.last_tow_reason

	# Stabilization tribute action (KEY_T -> DoomsdayClock.apply_tribute()).
	rc.cr = 2000
	if bool(lp.pay_tribute(500)["ok"]) or lp.last_tribute_reason != "AT_FULL_CLOCK":
		return "tribute should reject at full clock: %s" % lp.last_tribute_reason
	dd.step_ticks(30000)  # Drop from NORMAL into UNSTABLE (78000 remaining).
	var ticks_before: int = dd.ticks_remaining
	var ev_t := InputEventKey.new()
	ev_t.physical_keycode = KEY_T
	ev_t.pressed = true
	if not lp.handle_input(ev_t):
		return "KEY_T did not execute Sol stabilization tribute"
	if rc.cr != 1500 or dd.ticks_remaining != ticks_before + 500 * M0Loop.TRIBUTE_TICKS_PER_CR:
		return "tribute did not deduct 500 CR / extend clock: cr=%d ticks=%d->%d" % [rc.cr, ticks_before, dd.ticks_remaining]
	return "ok"


func test_chunk2_wingman_insurance_overburn_fence_and_baron_distress() -> String:
	var rc := RunController.new(null, 29)
	rc.world = Barons.for_new_run()
	var hud := OrbitalHUD.new(rc)
	var lp := M0Loop.new(hud)
	lp.dock_at("mars")
	rc.cr = 30000
	rc.cargo = {"MACHINERY": 20, "FUEL": 20}

	# 1. Cargo insurance toggle and departure deduction + headline.
	hud.set_station("earth")
	var iq: Dictionary = lp.cargo_insurance_quote("earth")
	if not bool(iq.get("eligible", false)) or int(iq.get("premium_cr", 0)) <= 0:
		return "expected eligible cargo insurance quote: %s" % str(iq)
	if not lp.dispatch_action(M0Loop.ACT_TOGGLE_INSURANCE) or not lp.insurance_enabled:
		return "ACT_TOGGLE_INSURANCE failed to enable insurance"
	var cr_before_dep: int = rc.cr
	if not lp.depart_to_selected():
		return "insured departure failed: %s" % lp.last_depart_reason
	if lp.insurance_enabled or not bool(rc.transit.get("insured", false)):
		return "insured transit flag wrong or toggle not cleared after depart"
	if rc.cr >= cr_before_dep:
		return "insured departure did not deduct premium/costs"
	var saw_ins_hl := false
	for item in hud.galnet_headlines:
		if str(item.get("key", "")) == "HL_INSURANCE_BOUND":
			saw_ins_hl = true
	if not saw_ins_hl:
		return "missing HL_INSURANCE_BOUND headline on insured departure"

	# 2. Mid-transit storm delay overburn action.
	rc.transit["delay_rounds"] = 1
	rc.transit["arrive_tick"] = int(rc.transit["arrive_tick"]) + rc.ticks_per_round
	var arr_before: int = int(rc.transit["arrive_tick"])
	if not lp.dispatch_action(M0Loop.ACT_OVERBURN):
		return "ACT_OVERBURN failed to clear storm delay"
	if int(rc.transit.get("delay_rounds", 0)) != 0 or int(rc.transit["arrive_tick"]) >= arr_before:
		return "overburn did not reduce arrive_tick/clear delay: %s" % str(rc.transit)

	# 3. Wingman purchase and role toggle actions.
	rc.transit = {}
	lp.dock_at("ceres")
	lp.set_tab(M0Loop.Tab.FLEET)
	if not lp.dispatch_action(M0Loop.ACT_BUY_WINGMAN) or rc.wingman_count() != 1:
		return "ACT_BUY_WINGMAN failed"
	lp.fleet_cursor = 1
	if not lp.dispatch_action(M0Loop.ACT_TOGGLE_WINGMAN_ROLE) or str(rc.ships[1].get("role", "")) != RunController.WINGMAN_ROLE_SHUTTLE:
		return "ACT_TOGGLE_WINGMAN_ROLE failed"

	# 4. Ceres fenced-loot lot claim action.
	var desk := Piracy.new(true)
	desk.record_fenced_lot("t-fence-2", "FOOD", 5, 1, "surrender", "earth", "ceres")
	rc.fenced_lots = desk.export_fenced_lots()
	if not lp.dispatch_action(M0Loop.ACT_CLAIM_FENCED_LOT) or int(rc.cargo.get("FOOD", 0)) != 5:
		return "ACT_CLAIM_FENCED_LOT failed: cargo=%s" % str(rc.cargo)

	# 5. Baron distress solvency cushion & margin pressure exact readout.
	var bid: String = rc.world.baron_at("mars")
	var bs: BaronState = rc.world.state(bid)
	var d0: Dictionary = DeskNotesView.baron_distress_summary(rc, "mars")
	if d0.is_empty() or bool(d0["insolvent"]):
		return "expected solvent mars baron distress summary: %s" % str(d0)
	var expected_crack: int = maxi(0, int(d0["liquidation_value"]) - int(d0["total_debt"])) + 1
	if int(d0["cr_to_crack"]) != expected_crack:
		return "cr_to_crack mismatch: want %d got %d" % [expected_crack, int(d0["cr_to_crack"])]
	var lines0: Array = DeskNotesView.baron_distress_lines(rc, "mars")
	if lines0.is_empty() or not str(lines0[0]).contains("TO CRACK"):
		return "baron_distress_lines missing solvency cushion text: %s" % str(lines0)
	# Push baron past threshold -> insolvent shortfall line.
	bs.debt_cr = int(d0["liquidation_value"]) + 500
	var d1: Dictionary = DeskNotesView.baron_distress_summary(rc, "mars")
	if not bool(d1["insolvent"]) or int(d1["shortfall"]) != 500:
		return "expected insolvent baron shortfall 500: %s" % str(d1)
	var lines1: Array = DeskNotesView.baron_distress_lines(rc, "mars")
	if lines1.is_empty() or not str(lines1[0]).contains("SHORTFALL"):
		return "baron_distress_lines missing shortfall text: %s" % str(lines1)
	return "ok"


func test_accept_station_contract_rejected_under_modal_or_sleep() -> String:
	var rc := RunController.new(null, 31)
	rc.attach_contracts(true)
	rc.docked_at = "earth"
	rc.contracts.post_offer({"id": "modal_guard_ctr", "origin": "earth", "destination": "mars", "commodity": "ORE", "qty": 2, "reward_cr": 600, "deadline_round": 12}, 0)
	var hud := OrbitalHUD.new(rc)
	var lp := M0Loop.new(hud)
	var cid: String = "modal_guard_ctr"
	# Reject while overlay is open.
	lp.overlay_state = M0Loop.OVERLAY_POLICY
	if lp.accept_station_contract(cid):
		return "accept_station_contract must reject when overlay_state != OVERLAY_NONE"
	lp.overlay_state = M0Loop.OVERLAY_NONE
	# Reject while sleep trap is active.
	lp.sleep_pause_active = true
	rc.sim_clock.pause()
	if lp.accept_station_contract(cid):
		return "accept_station_contract must reject when sleep_trap_active()"
	lp.sleep_pause_active = false
	rc.sim_clock.resume()
	# Succeed when clear.
	if not lp.accept_station_contract(cid):
		return "accept_station_contract should succeed when no modal or sleep active: %s" % lp.last_contract_reason
	return "ok"


func test_bankruptcy_filed_clears_salvage_reasons_and_resets_station() -> String:
	var rc := RunController.new(null, 37)
	var hud := OrbitalHUD.new(rc)
	var lp := M0Loop.new(hud)
	rc.docked_at = "earth"
	hud.set_station("mars")
	hud.active_lane = "smuggle_lane"
	lp.pending_salvage = {"station": "mars", "round": 4, "key": "mars:4"}
	lp.salvage_cursor = 1
	lp.last_salvage_result = {"ok": true, "cr": 500}
	lp.last_depart_reason = "NO_FUEL"
	lp.last_depart_check = {"ok": false}
	lp.last_debt_reason = "MAX"
	lp.last_contract_reason = "FULL"
	lp.last_shares_reason = "NO_CASH"
	lp.last_project_reason = "NO_CARGO"
	lp.last_credit_reason = "CAP"
	lp.last_upgrade_reason = "INSUFFICIENT_CR"
	lp.last_tribute_reason = "AT_FULL_CLOCK"
	lp.last_tow_reason = "COOLDOWN"
	lp.overlay_state = M0Loop.OVERLAY_CHAPTER_11
	lp._on_bankruptcy_filed({})
	var bad: Array[String] = []
	if not lp.pending_salvage.is_empty():
		bad.append("pending_salvage")
	if lp.salvage_cursor != 0:
		bad.append("salvage_cursor")
	if not lp.last_salvage_result.is_empty():
		bad.append("last_salvage_result")
	if lp.last_depart_reason != "" or not lp.last_depart_check.is_empty():
		bad.append("depart_reason")
	if lp.last_debt_reason != "" or lp.last_contract_reason != "":
		bad.append("debt_or_contract_reason")
	if lp.last_shares_reason != "" or lp.last_project_reason != "" or lp.last_credit_reason != "":
		bad.append("lever_reasons")
	if lp.last_upgrade_reason != "" or lp.last_tribute_reason != "" or lp.last_tow_reason != "":
		bad.append("upgrade_tribute_tow_reasons")
	if hud.active_station != "earth" or hud.active_lane != "":
		bad.append("hud_station=%s/%s" % [hud.active_station, hud.active_lane])
	if lp.overlay_state != M0Loop.OVERLAY_NONE:
		bad.append("overlay=%s" % lp.overlay_state)
	return "ok" if bad.is_empty() else "_on_bankruptcy_filed leaked: %s" % ", ".join(bad)


func test_start_next_run_resets_extra_reasons_and_hud() -> String:
	var rc := RunController.new(null, 41)
	var hud := OrbitalHUD.new(rc)
	var lp := M0Loop.new(hud)
	lp.last_shares_reason = "NO_CASH"
	lp.last_project_reason = "NO_CARGO"
	lp.last_credit_reason = "MAX_DEBT"
	hud.active_lane = "belt_smuggle"
	hud.post_headline("OLD_RUN_HEADLINE", "MARKET", "INFO")
	hud.advance_ticker(5.0)
	lp.start_next_run()
	if lp.last_shares_reason != "" or lp.last_project_reason != "" or lp.last_credit_reason != "":
		return "start_next_run did not reset lever reasons: %s/%s/%s" % [lp.last_shares_reason, lp.last_project_reason, lp.last_credit_reason]
	if hud.active_lane != "":
		return "start_next_run did not clear hud.active_lane: %s" % hud.active_lane
	for item in hud.galnet_headlines:
		if str(item.get("text", "")) == "OLD_RUN_HEADLINE":
			return "start_next_run leaked old headline into Run 2"
	return "ok"


func test_credit_desk_controller_matches_m0_loop() -> String:
	if CreditDeskController.DEBT_STEP_CR != M0Loop.DEBT_STEP_CR:
		return "DEBT_STEP_CR mismatch"
	for r in ["IN_TRANSIT", "RUN_OVER", "AT_LIMIT", "NO_DEBT", "NO_CR", "WOULD_BANKRUPT", "UNKNOWN"]:
		if CreditDeskController.debt_reason_key(r) != M0Loop.debt_reason_key(r):
			return "debt_reason_key mismatch for %s" % r
	if bool(CreditDeskController.credit_desk_state(null)["can_borrow"]) or bool(CreditDeskController.borrow_credit(null, null)["ok"]) or bool(CreditDeskController.service_debt(null, null)["ok"]):
		return "null controller must be refused by CreditDeskController"
	var ctx_a := _loop(61)
	var ctx_b := _loop(61)
	var rc_a: RunController = ctx_a["rc"]
	var hud_a: OrbitalHUD = ctx_a["hud"]
	var lp_a: M0Loop = ctx_a["loop"]
	var rc_b: RunController = ctx_b["rc"]
	var hud_b: OrbitalHUD = ctx_b["hud"]
	lp_a.set_tab(M0Loop.Tab.FLEET)
	if CreditDeskController.credit_desk_state(rc_b) != lp_a.credit_desk_state():
		return "initial credit_desk_state mismatch"
	var heard_a: Array = []
	var heard_b: Array = []
	hud_a.tactile_audio.sound_played.connect(func(id, _bus, _db, _pitch): heard_a.append(id))
	hud_b.tactile_audio.sound_played.connect(func(id, _bus, _db, _pitch): heard_b.append(id))
	hud_a.tactile_audio.advance_time(1.0)
	hud_b.tactile_audio.advance_time(1.0)
	var s0_a: bool = lp_a.service_debt()
	var s0_b: Dictionary = CreditDeskController.service_debt(rc_b, hud_b)
	if s0_a != bool(s0_b["ok"]) or lp_a.last_debt_reason != str(s0_b["reason"]) or heard_a != heard_b:
		return "NO_DEBT refusal mismatch: loop=%s/%s direct=%s" % [str(s0_a), lp_a.last_debt_reason, str(s0_b)]
	heard_a.clear()
	heard_b.clear()
	hud_a.tactile_audio.advance_time(1.0)
	hud_b.tactile_audio.advance_time(1.0)
	var b1_a: bool = lp_a.borrow_credit()
	var b1_b: Dictionary = CreditDeskController.borrow_credit(rc_b, hud_b)
	if b1_a != bool(b1_b["ok"]) or rc_a.cr != rc_b.cr or rc_a.doomsday.principal_debt != rc_b.doomsday.principal_debt or heard_a != heard_b:
		return "borrow_credit mismatch: loop=%d/%d direct=%d/%d" % [rc_a.cr, rc_a.doomsday.principal_debt, rc_b.cr, rc_b.doomsday.principal_debt]
	if CreditDeskController.credit_desk_state(rc_b) != lp_a.credit_desk_state():
		return "post-borrow credit_desk_state mismatch"
	var p1_a: bool = lp_a.service_debt()
	var p1_b: Dictionary = CreditDeskController.service_debt(rc_b, hud_b)
	if p1_a != bool(p1_b["ok"]) or rc_a.cr != rc_b.cr or rc_a.doomsday.principal_debt != rc_b.doomsday.principal_debt:
		return "service_debt mismatch"
	if hud_a.galnet_headlines.size() != hud_b.galnet_headlines.size():
		return "headline count mismatch: %d vs %d" % [hud_a.galnet_headlines.size(), hud_b.galnet_headlines.size()]
	rc_a.docked_at = ""
	rc_a.transit = {"origin": "earth", "destination": "mars", "depart_tick": 0, "arrive_tick": 900, "rounds": 1, "toll": 0}
	rc_b.docked_at = ""
	rc_b.transit = {"origin": "earth", "destination": "mars", "depart_tick": 0, "arrive_tick": 900, "rounds": 1, "toll": 0}
	if CreditDeskController.credit_desk_state(rc_b) != lp_a.credit_desk_state():
		return "in-transit credit_desk_state mismatch"
	if lp_a.borrow_credit() != bool(CreditDeskController.borrow_credit(rc_b, hud_b)["ok"]) or lp_a.last_debt_reason != "IN_TRANSIT":
		return "in-transit borrow_credit mismatch"
	return "ok"


func test_collapse_flow_matches_m0_loop() -> String:
	if CollapseFlow.PHASE_NONE != M0Loop.PHASE_NONE or CollapseFlow.PHASE_SUMMARY != M0Loop.PHASE_SUMMARY or CollapseFlow.PHASE_HEARING != M0Loop.PHASE_HEARING or CollapseFlow.PHASE_PERKS != M0Loop.PHASE_PERKS:
		return "PHASE_* constant mismatch"
	if not CollapseFlow.run_summary(null).is_empty() or not CollapseFlow.perk_rows(null).is_empty() or not CollapseFlow.commission_rows(null).is_empty():
		return "null controller must return empty containers from CollapseFlow"
	var ctx_a := _loop(73)
	var ctx_b := _loop(73)
	var rc_a: RunController = ctx_a["rc"]
	var hud_a: OrbitalHUD = ctx_a["hud"]
	var lp_a: M0Loop = ctx_a["loop"]
	var rc_b: RunController = ctx_b["rc"]
	var hud_b: OrbitalHUD = ctx_b["hud"]
	for rc in [rc_a, rc_b]:
		rc.world = Barons.for_new_run()
		rc.attach_policies()
		rc.attach_contracts(true)
		rc.attach_sovereign()
		rc.profile.severance_points = 500
	lp_a._attach_world()
	lp_a._broken_ids = ["ares_heavy"]
	rc_a.barons_broken_award = 1
	rc_b.barons_broken_award = 1
	if CollapseFlow.broken_baron_ids(rc_b, ["ares_heavy"], 1) != lp_a._broken_baron_ids(1):
		return "broken_baron_ids cached mismatch"
	if CollapseFlow.broken_baron_ids(rc_b, ["ares_heavy"], 2) != lp_a._broken_baron_ids(2):
		return "broken_baron_ids mismatch count should return []"
	if not CollapseFlow.broken_baron_ids(rc_b, [], 0).is_empty():
		return "broken_baron_ids count 0 should return []"
	if CollapseFlow.run_summary(rc_b, ["ares_heavy"]) != lp_a.run_summary():
		return "run_summary mismatch"
	if CollapseFlow.perk_rows(rc_b) != lp_a.perk_rows():
		return "perk_rows mismatch"
	if CollapseFlow.commission_rows(rc_b) != lp_a.commission_rows():
		return "commission_rows mismatch"
	lp_a.open_hearing()
	var h_direct: Dictionary = CollapseFlow.open_hearing(rc_b)
	if lp_a.collapse_phase != str(h_direct["phase"]) or lp_a.hearing_cursor != int(h_direct["hearing_cursor"]):
		return "open_hearing mismatch: loop=%s/%d direct=%s" % [lp_a.collapse_phase, lp_a.hearing_cursor, str(h_direct)]
	lp_a._open_perk_select()
	var p_direct: Dictionary = CollapseFlow.open_perk_select(rc_b, lp_a.parachutes)
	if lp_a.collapse_phase != str(p_direct["phase"]) or lp_a.perk_cursor != int(p_direct["perk_cursor"]):
		return "open_perk_select mismatch"
	var step_sum: Dictionary = CollapseFlow.handle_collapsed_action(rc_b, null, {"phase": CollapseFlow.PHASE_SUMMARY, "perk_cursor": 0, "hearing_cursor": 0, "hearing_done": false}, CollapseFlow.ACT_SUBMIT)
	if not bool(step_sum["handled"]) or str(step_sum["phase"]) != CollapseFlow.PHASE_PERKS:
		return "summary->perks transition failed: %s" % str(step_sum)
	var rows_b: Array = CollapseFlow.perk_rows(rc_b, step_sum["parachutes"] as Parachutes)
	var step_start: Dictionary = CollapseFlow.handle_collapsed_action(rc_b, step_sum["parachutes"] as Parachutes, {"phase": CollapseFlow.PHASE_PERKS, "perk_cursor": rows_b.size(), "hearing_cursor": 0, "hearing_done": false}, CollapseFlow.ACT_SUBMIT)
	if not bool(step_start["handled"]) or not bool(step_start["start_next_run"]):
		return "perks start row did not signal start_next_run: %s" % str(step_start)
	var next_direct: RunController = CollapseFlow.prepare_next_run(rc_b, hud_b)
	if next_direct == null or next_direct.world == null or next_direct.policies == null or not next_direct.sovereign_enabled or next_direct.contracts == null or not next_direct.contracts.auto_post_offers:
		return "prepare_next_run did not carry over enabled systems"
	if hud_b.gamepad_focus.current_zone != GamepadFocus.Zone.TACTICAL_MAP or hud_b.gamepad_focus.order_qty != GamepadFocus.DEFAULT_ORDER_QTY:
		return "prepare_next_run did not reset gamepad_focus"
	# M0Loop.start_next_run still delegates cleanly and resets loop state.
	lp_a.last_debt_reason = "NO_DEBT"
	var next_loop: RunController = lp_a.start_next_run()
	if next_loop == null or lp_a.last_debt_reason != "" or lp_a.collapse_phase != M0Loop.PHASE_NONE or lp_a.tab != M0Loop.Tab.MAP:
		return "M0Loop.start_next_run delegation failed"
	if lp_a.has_method("rescue_need_rows"):
		return "dead rescue_need_rows wrapper should be removed from M0Loop"
	return "ok"


func test_short_desk_state_open_cover_and_cursor_safety() -> String:
	var ctx := _loop(235)
	var rc: RunController = ctx["rc"]
	var hud: OrbitalHUD = ctx["hud"]
	var lp: M0Loop = ctx["loop"]
	lp.dock_at("earth")
	hud.set_commodity("ORE")
	hud.gamepad_focus.set_quantity(10)

	# Initial read-only query must not allocate controller.short_desk or trigger typed Array SCRIPT ERRORs.
	var st0: Dictionary = lp.short_desk_state()
	if rc.short_desk != null:
		return "short_desk_state() must not mutate bare controller.short_desk"
	if not bool(st0["docked"]) or not bool(st0["can_open"]) or int(st0["open_count"]) != 0:
		return "unexpected initial short_desk_state: %s" % str(st0)
	if int(st0["max_units"]) != ShortDesk.max_short_units(rc.cargo_capacity) or int(st0["remaining_units"]) != int(st0["max_units"]):
		return "short_desk_state capacity mismatch: %s" % str(st0)
	if not (st0["positions"] is Array) or not (st0["positions"] as Array).is_empty():
		return "short_desk_state positions must be empty Array initially"

	# Open via action dispatch on Market tab (KEY_J) and verify position math/state snapshot.
	lp.set_tab(M0Loop.Tab.MARKET)
	var cr0: int = rc.cr
	var ev_j := InputEventKey.new()
	ev_j.physical_keycode = KEY_J
	ev_j.pressed = true
	if not lp.handle_input(ev_j):
		return "KEY_J failed to open short: %s" % lp.last_short_reason
	if rc.short_desk == null or rc.cr >= cr0:
		return "open_short did not initialize desk or deduct margin"
	var st1: Dictionary = lp.short_desk_state()
	var pos1: Array = st1["positions"]
	if int(st1["open_count"]) != 1 or pos1.size() != 1:
		return "expected 1 open short position: %s" % str(st1)
	var p0: Dictionary = pos1[0]
	var sid0: String = str(p0["id"])
	if str(p0["commodity"]) != "ORE" or int(p0["qty"]) != 10 or int(p0["collateral_cr"]) != ShortDesk.initial_margin_for(10, int(p0["entry_price"])):
		return "open short position snapshot mismatch: %s" % str(p0)
	if int(p0["next_borrow_fee_cr"]) != ShortDesk.borrow_fee_for(10, int(p0["mark_price"])):
		return "next_borrow_fee_cr mismatch: %s" % str(p0)
	if int(st1["shorted_qty"]) != 10 or str(st1["selected_position_id"]) != sid0 or not bool(st1["can_cover"]):
		return "short_desk_state post-open summary mismatch: %s" % str(st1)

	# Open a second short and test cursor movement.
	var op2: Dictionary = lp.open_short("FUEL", 5, 10)
	if not bool(op2.get("ok", false)) or lp.short_cursor != 1:
		return "second open_short failed or cursor did not advance: %s" % str(op2)
	if not lp.move_short_cursor(-1) or lp.short_cursor != 0 or lp.move_short_cursor(-1):
		return "move_short_cursor(-1) clamping failed"
	if not lp.move_short_cursor(1) or lp.short_cursor != 1 or lp.move_short_cursor(1):
		return "move_short_cursor(1) clamping failed"

	# Overlay blocks short open/cover actions.
	lp.overlay_state = M0Loop.OVERLAY_CHAPTER_11
	if lp.dispatch_action(M0Loop.ACT_OPEN_SHORT) or lp.dispatch_action(M0Loop.ACT_COVER_SHORT):
		return "overlay must block short desk actions"
	lp.overlay_state = M0Loop.OVERLAY_NONE

	# Cover at Ceres via KEY_Z (covers selected position at cursor 1 = FUEL).
	lp.dock_at("ceres")
	var ev_z := InputEventKey.new()
	ev_z.physical_keycode = KEY_Z
	ev_z.pressed = true
	if not lp.handle_input(ev_z):
		return "KEY_Z failed to cover selected short: %s" % lp.last_short_reason
	var st2: Dictionary = lp.short_desk_state()
	if int(st2["open_count"]) != 1 or str(st2["selected_position_id"]) != sid0 or int(st2["covered_count"]) != 1:
		return "post-cover state mismatch: %s" % str(st2)

	# Cover remaining position via ACT_COVER_SHORT.
	if not lp.dispatch_action(M0Loop.ACT_COVER_SHORT):
		return "ACT_COVER_SHORT failed for remaining position: %s" % lp.last_short_reason
	var st3: Dictionary = lp.short_desk_state()
	if int(st3["open_count"]) != 0 or bool(st3["can_cover"]) or int(st3["covered_count"]) != 2:
		return "desk should be empty after covering both positions: %s" % str(st3)
	if lp.dispatch_action(M0Loop.ACT_COVER_SHORT) or lp.last_short_reason != "NOT_FOUND":
		return "covering with no open shorts must refuse with NOT_FOUND"

	# start_next_run resets transient short cursor/reasons.
	lp.open_short("ORE", 5, 30)
	lp.short_cursor = 2
	lp.last_short_reason = "STALE"
	var next_rc: RunController = lp.start_next_run()
	if next_rc == null or lp.short_cursor != 0 or lp.last_short_reason != "" or not lp.last_short_result.is_empty():
		return "start_next_run did not reset transient short desk UI state"
	return "ok"


func test_hull_selector_unlock_persistence_and_hauler_default() -> String:
	var ctx := _loop(236)
	var rc: RunController = ctx["rc"]
	var lp: M0Loop = ctx["loop"]

	# Default hull must stay HAULER on fresh profile/controller and omit selected_hull from save dict.
	var st0: Dictionary = lp.hull_selector_state()
	if str(st0["default_hull"]) != "HAULER" or str(st0["selected_hull"]) != "HAULER" or str(st0["active_hull"]) != "HAULER":
		return "fresh run must default to HAULER: %s" % str(st0)
	if rc.profile.to_dict().has("selected_hull") or rc.profile.to_dict().has("unlocked_hulls"):
		return "fresh default HAULER profile must omit hull keys from to_dict()"

	# Hull actions are inert outside Tab.FLEET.
	lp.set_tab(M0Loop.Tab.MAP)
	if lp.dispatch_action(M0Loop.ACT_HULL_NEXT) or lp.dispatch_action(M0Loop.ACT_UNLOCK_HULL) or lp.dispatch_action(M0Loop.ACT_SELECT_HULL):
		return "hull actions must stay inert outside Tab.FLEET"

	lp.set_tab(M0Loop.Tab.FLEET)
	# Move cursor to INTERCEPTOR (index 1).
	if not lp.dispatch_action(M0Loop.ACT_HULL_NEXT) or lp.hull_select_cursor != 1:
		return "ACT_HULL_NEXT did not move hull_select_cursor to 1"
	# Locked hull cannot be selected, and insufficient Severance cannot unlock.
	if lp.dispatch_action(M0Loop.ACT_SELECT_HULL) or lp.last_hull_reason != "LOCKED":
		return "locked hull selection must fail with LOCKED, got %s" % lp.last_hull_reason
	if lp.dispatch_action(M0Loop.ACT_UNLOCK_HULL) or lp.last_hull_reason != "INSUFFICIENT_SEVERANCE":
		return "unlocking without Severance must fail with INSUFFICIENT_SEVERANCE, got %s" % lp.last_hull_reason

	# Grant Severance, unlock INTERCEPTOR via KEY_Y, select via KEY_B.
	var int_cost: int = int(RunController.hull_entry("INTERCEPTOR")["unlock_cost"])
	rc.profile.severance_points = int_cost + 15
	var ev_y := InputEventKey.new()
	ev_y.physical_keycode = KEY_Y
	ev_y.pressed = true
	if not lp.handle_input(ev_y) or not rc.profile.has_hull("INTERCEPTOR") or rc.profile.severance_points != 15:
		return "KEY_Y did not unlock INTERCEPTOR or deduct Severance: sp=%d reason=%s" % [rc.profile.severance_points, lp.last_hull_reason]
	if lp.unlock_hull("INTERCEPTOR")["reason"] != "ALREADY_UNLOCKED":
		return "re-unlocking INTERCEPTOR must refuse with ALREADY_UNLOCKED"

	var ev_b := InputEventKey.new()
	ev_b.physical_keycode = KEY_B
	ev_b.pressed = true
	if not lp.handle_input(ev_b) or rc.profile.selected_hull != "INTERCEPTOR":
		return "KEY_B did not select unlocked INTERCEPTOR: sel=%s reason=%s" % [rc.profile.selected_hull, lp.last_hull_reason]
	# Profile roundtrip persists unlocked & selected hull.
	var prof_rt: MetaProfile = MetaProfile.from_dict(JSON.parse_string(JSON.stringify(rc.profile.to_dict())))
	if not prof_rt.has_hull("INTERCEPTOR") or prof_rt.selected_hull != "INTERCEPTOR":
		return "MetaProfile roundtrip lost hull unlock/selection: %s" % str(prof_rt.to_dict())

	# start_next_run applies selected INTERCEPTOR hull and resets transient hull_select_cursor/reason.
	lp.last_hull_reason = "STALE"
	var rc_next: RunController = lp.start_next_run()
	if rc_next == null or rc_next.hull_id != "INTERCEPTOR" or rc_next.cargo_capacity != int(RunController.hull_entry("INTERCEPTOR")["hold"]):
		return "start_next_run did not apply selected INTERCEPTOR hull: hull=%s cap=%d" % [rc_next.hull_id if rc_next != null else "null", rc_next.cargo_capacity if rc_next != null else -1]
	if lp.hull_select_cursor != 0 or lp.last_hull_reason != "":
		return "start_next_run did not reset transient hull selector cursor/reason"

	# Restoring a legacy save with no hull fields still defaults to HAULER.
	var legacy_prof: MetaProfile = MetaProfile.from_dict({"severance_points": 10})
	if legacy_prof.selected_hull != "HAULER" or not legacy_prof.has_hull("HAULER") or legacy_prof.has_hull("INTERCEPTOR"):
		return "legacy profile must preserve HAULER default"
	return "ok"


func test_baron_counterplay_state_and_action_delegation() -> String:
	var ctx := _loop(237)
	var rc: RunController = ctx["rc"]
	var lp: M0Loop = ctx["loop"]
	# Bare controller without world returns safe empty prompt.
	var empty_cp: Dictionary = lp.baron_counterplay_state("mars")
	if bool(empty_cp["has_baron"]) or bool(empty_cp["has_prompt"]):
		return "bare controller must have no baron counterplay prompt: %s" % str(empty_cp)

	rc.world = Barons.for_new_run()
	lp._attach_world()
	lp.dock_at("mars")
	var bid: String = rc.world.baron_at("mars")
	var bs: BaronState = rc.world.state(bid)
	var opening: int = int(rc.world.def(bid).get("treasury_cr", 0))
	bs.treasury_cr = opening / 2
	rc.cr = 25000

	var cp_credit: Dictionary = lp.baron_counterplay_state("mars")
	if not bool(cp_credit["has_baron"]) or not bool(cp_credit["can_extend_credit"]) or str(cp_credit["recommended_action"]) != "extend_credit":
		return "pressed baron should recommend extend_credit: %s" % str(cp_credit)
	var res_cr: Dictionary = lp.execute_baron_counterplay("mars")
	if not bool(res_cr["ok"]) or str(res_cr["action"]) != "extend_credit" or Levers.credit(rc.world, bid).is_empty():
		return "execute_baron_counterplay extend_credit failed: %s" % str(res_cr)

	# Distress auction lot outranks credit line and delegates cleanly to buy_shares().
	var distress_lot: Dictionary = {"qty": 10, "px": 10, "forced": 0, "round": rc.get_current_round()}
	bs.scratch["distress"] = distress_lot
	bs.treasury_shares = maxi(bs.treasury_shares, 20)
	var cp_bid: Dictionary = lp.baron_counterplay_state("mars")
	if not bool(cp_bid["can_bid_shares"]) or str(cp_bid["recommended_action"]) != "bid_shares" or not bool(cp_bid["has_prompt"]):
		return "open distress auction should recommend bid_shares: %s" % str(cp_bid)
	if not lp.dispatch_action(M0Loop.ACT_BARON_COUNTER):
		return "ACT_BARON_COUNTER failed on bid_shares prompt: %s" % lp.last_shares_reason
	if Takeover.player_bid(rc.world, bid).is_empty() and Takeover.shares_of(rc.world, bid, Takeover.PLAYER) <= 0:
		return "ACT_BARON_COUNTER did not delegate bid into Takeover state"
	return "ok"


func test_pc_defaults_space_pause_enter_submit_and_alt_l_locale_guard() -> String:
	Loc.set_locale(Loc.LOCALE_EN)
	var ctx := _loop(84)
	var rc: RunController = ctx["rc"]
	var lp: M0Loop = ctx["loop"]
	rc.cr = 50000

	var mk_key := func(code: int, alt: bool = false) -> InputEventKey:
		var k := InputEventKey.new()
		k.physical_keycode = code
		k.keycode = code
		k.alt_pressed = alt
		k.pressed = true
		return k

	var bad: Array[String] = []
	# Binding checks for PC defaults.
	if not mk_key.call(KEY_SPACE).is_action(M0Loop.ACT_PAUSE) or not mk_key.call(KEY_P).is_action(M0Loop.ACT_PAUSE):
		bad.append("m0_pause must bind Space and P")
	if mk_key.call(KEY_SPACE).is_action(M0Loop.ACT_SUBMIT):
		bad.append("Space must not trigger m0_submit")
	if not mk_key.call(KEY_ENTER).is_action(M0Loop.ACT_SUBMIT) or not mk_key.call(KEY_KP_ENTER).is_action(M0Loop.ACT_SUBMIT):
		bad.append("m0_submit must bind Enter and KP_Enter")
	if not mk_key.call(KEY_BRACKETLEFT).is_action(M0Loop.ACT_STATION_PREV) or not mk_key.call(KEY_BRACKETRIGHT).is_action(M0Loop.ACT_STATION_NEXT):
		bad.append("m0_station_prev/next must bind [ and ]")
	if not mk_key.call(KEY_COMMA).is_action(M0Loop.ACT_COMMODITY_PREV) or not mk_key.call(KEY_PERIOD).is_action(M0Loop.ACT_COMMODITY_NEXT):
		bad.append("m0_commodity_prev/next must bind , and .")
	if not InputMap.action_get_events(M0Loop.ACT_LOCALE).is_empty():
		bad.append("m0_locale must keep empty events in InputMap")

	# Space toggles pause.
	var p0: bool = rc.sim_clock.paused
	if not lp.handle_input(mk_key.call(KEY_SPACE)) or rc.sim_clock.paused == p0:
		bad.append("Space did not toggle pause")
	lp.handle_input(mk_key.call(KEY_SPACE))

	# Enter submits an order on Tab.MARKET.
	lp.set_tab(M0Loop.Tab.MARKET)
	var cr0: int = rc.cr
	if not lp.handle_input(mk_key.call(KEY_ENTER)) or rc.cr >= cr0:
		bad.append("Enter did not submit BUY order on Tab.MARKET")

	# Bare L does NOT trigger ACT_LOCALE; Alt+L and dispatch_action(ACT_LOCALE) DO.
	var locale_hits: Array[String] = []
	lp.action_handled.connect(func(act: String) -> void:
		if act == M0Loop.ACT_LOCALE:
			locale_hits.append(act)
	)
	if lp.handle_input(mk_key.call(KEY_L)) or not locale_hits.is_empty():
		bad.append("bare L must not trigger ACT_LOCALE")
	if not lp.handle_input(mk_key.call(KEY_L, true)) or locale_hits.size() != 1:
		bad.append("Alt+L must trigger ACT_LOCALE")
	if not lp.dispatch_action(M0Loop.ACT_LOCALE) or locale_hits.size() != 2:
		bad.append("dispatch_action(ACT_LOCALE) must still trigger ACT_LOCALE")

	Loc.set_locale(Loc.LOCALE_EN)
	return "ok" if bad.is_empty() else "; ".join(PackedStringArray(bad))


func test_map_contextual_desk_actions_zero_paddle() -> String:
	var ctx := _loop(275)
	var rc: RunController = ctx["rc"]
	var hud: OrbitalHUD = ctx["hud"]
	var lp: M0Loop = ctx["loop"]
	rc.world = Barons.for_new_run()
	rc.world.rivals.clear()
	lp._attach_world()
	rc.attach_sovereign()
	rc.cr = 1000000
	rc.doomsday.clear_debt()
	lp.dock_at("mars")
	lp.set_tab(M0Loop.Tab.MAP)

	# 1. With no live desk action and same station selected, map_context_actions() is empty and D-Pad Up/Down are inert.
	if not lp.map_context_actions().is_empty() or lp.dispatch_action(M0Loop.ACT_DOWN) or lp.dispatch_action(M0Loop.ACT_UP):
		return "expected no map contextual actions on healthy fresh Mars dock"

	# 2. Selecting another station puts depart at index 0; D-Pad Up/Down stay inert when size <= 1.
	hud.set_station("earth")
	var acts_dep: Array[Dictionary] = lp.map_context_actions()
	if acts_dep.size() != 1 or str(acts_dep[0]["id"]) != "depart":
		return "expected [depart] when browsing earth, got %s" % str(acts_dep)

	# 3. Make Mars baron pressed AND in distress, and activate Sovereign Decree -> priority: depart, project(decree), shares, credit.
	var bid: String = rc.world.baron_at("mars")
	var bs: BaronState = rc.world.state(bid)
	bs.treasury_cr = int(rc.world.def(bid).get("treasury_cr", 0)) / 2
	bs.scratch["distress"] = {"qty": 10, "px": 10, "forced": 0, "round": rc.get_current_round()}
	bs.treasury_shares = maxi(bs.treasury_shares, 20)
	rc.sovereign = SovereignTakeover.load_default()
	rc.sovereign.start(rc.sim_clock.total_ticks)
	var ids_order: Array[String] = []
	for a in lp.map_context_actions():
		ids_order.append(str(a["id"]))
	if ids_order != ["depart", "project", "shares", "credit"]:
		return "unexpected map context action priority order: %s" % str(ids_order)
	if lp.map_action_cursor != 0 or str(lp.focused_map_action()["id"]) != "depart":
		return "default map_action_cursor must stay at 0 (depart)"

	# Move down to project(decree) and activate via ACT_SUBMIT (no Paddle 1 / H needed).
	if not lp.dispatch_action(M0Loop.ACT_DOWN) or lp.map_action_cursor != 1 or str(lp.focused_map_action()["label_key"]) != "HUD_PROMPT_DECREE":
		return "ACT_DOWN did not focus decree action"
	if not lp.dispatch_action(M0Loop.ACT_SUBMIT) or lp.overlay_state != M0Loop.OVERLAY_SOVEREIGN_DECREE:
		return "ACT_SUBMIT on decree map action did not open OVERLAY_SOVEREIGN_DECREE"
	lp.dispatch_action(M0Loop.ACT_CANCEL)
	if lp.overlay_state != M0Loop.OVERLAY_NONE:
		return "could not dismiss sovereign decree"

	# Move down to shares and bid via ACT_SUBMIT (no L3 / F needed).
	if not lp.dispatch_action(M0Loop.ACT_DOWN) or lp.map_action_cursor != 2 or str(lp.focused_map_action()["id"]) != "shares":
		return "ACT_DOWN did not focus shares action"
	if not lp.dispatch_action(M0Loop.ACT_SUBMIT) or Takeover.player_bid(rc.world, bid).is_empty():
		return "ACT_SUBMIT on shares map action did not submit bid: %s" % lp.last_shares_reason

	# Move down to credit and extend line via ACT_SUBMIT (no R3 / G needed).
	if not lp.dispatch_action(M0Loop.ACT_DOWN) or lp.map_action_cursor != 3 or str(lp.focused_map_action()["id"]) != "credit":
		return "ACT_DOWN did not focus credit action"
	if lp.dispatch_action(M0Loop.ACT_DOWN):
		return "ACT_DOWN past last map action must clamp"
	if not lp.dispatch_action(M0Loop.ACT_SUBMIT) or Levers.credit(rc.world, bid).is_empty():
		return "ACT_SUBMIT on credit map action did not extend credit line: %s" % lp.last_credit_reason

	# Cursor resets on station change and tab switch.
	lp.map_action_cursor = 1
	hud.set_station("ceres")
	if lp.map_action_cursor != 0:
		return "station change did not reset map_action_cursor"
	lp.map_action_cursor = 1
	lp.set_tab(M0Loop.Tab.MARKET)
	if lp.map_action_cursor != 0:
		return "tab switch did not reset map_action_cursor"

	# 4. Rescue Project delivery via D-Pad + A at active site (no Paddle 1 / H needed).
	lp.set_tab(M0Loop.Tab.MAP)
	for id in rc.world.ids():
		Takeover.take(rc.world, id, Takeover.PLAYER, rc)
	rc.open_rescue()
	var site: String = str(rc.rescue.current()["site"])
	lp.dock_at(site)
	rc.cargo = {"MACHINERY": 50}
	var rp_acts: Array[Dictionary] = lp.map_context_actions()
	if rp_acts.is_empty() or str(rp_acts[0]["id"]) != "project" or str(rp_acts[0]["kind"]) != "rescue" or not bool(rp_acts[0]["enabled"]):
		return "expected enabled rescue project action at site %s, got %s" % [site, str(rp_acts)]
	if not lp.dispatch_action(M0Loop.ACT_SUBMIT) or int(rc.rescue.deposits.get("MACHINERY", 0)) != 50:
		return "ACT_SUBMIT on rescue map action did not deliver cargo: %s" % lp.last_project_reason

	# 5. depart at index 0 still departs when another station is selected.
	hud.set_station("mars" if site != "mars" else "earth")
	if str(lp.focused_map_action()["id"]) != "depart" or not lp.dispatch_action(M0Loop.ACT_SUBMIT) or not rc.is_in_transit():
		return "depart at cursor 0 must still depart on ACT_SUBMIT"
	lp.map_action_cursor = 2
	lp.start_next_run()
	if lp.map_action_cursor != 0:
		return "start_next_run did not reset map_action_cursor"
	return "ok"


func test_fleet_2d_section_navigation_and_direct_shortcuts() -> String:
	var ctx := _loop(276)
	var rc: RunController = ctx["rc"]
	var lp: M0Loop = ctx["loop"]
	rc.cr = 30000
	rc.docked_at = "mars"
	rc.ships = [{"id": "h0", "hull_value_cr": 0}, {"id": "h1", "hull_value_cr": 0}]
	rc.attach_contracts()
	rc.contracts.post_offer({"id": "c0", "origin": "mars", "destination": "earth", "commodity": "ORE", "qty": 2, "reward_cr": 500, "deadline_round": 12}, 0)
	rc.contracts.post_offer({"id": "c1", "origin": "mars", "destination": "luna", "commodity": "FUEL", "qty": 2, "reward_cr": 600, "deadline_round": 12}, 0)
	lp.set_tab(M0Loop.Tab.FLEET)
	if lp.fleet_section != M0Loop.FleetSection.DRYDOCK:
		return "default fleet_section must be DRYDOCK"

	# Left -> HULLS, Up/Down walk fleet_cursor, Submit is inert.
	if not lp.dispatch_action(M0Loop.ACT_LEFT) or lp.fleet_section != M0Loop.FleetSection.HULLS:
		return "ACT_LEFT from DRYDOCK should reach HULLS"
	if lp.dispatch_action(M0Loop.ACT_LEFT):
		return "ACT_LEFT at HULLS must clamp"
	if not lp.dispatch_action(M0Loop.ACT_DOWN) or lp.fleet_cursor != 1:
		return "ACT_DOWN in HULLS should move fleet_cursor"
	if lp.dispatch_action(M0Loop.ACT_SUBMIT):
		return "ACT_SUBMIT in HULLS should be inert"

	# Right -> DRYDOCK, Up/Down walk upgrade_cursor.
	if not lp.dispatch_action(M0Loop.ACT_RIGHT) or lp.fleet_section != M0Loop.FleetSection.DRYDOCK:
		return "ACT_RIGHT from HULLS should reach DRYDOCK"
	if not lp.dispatch_action(M0Loop.ACT_DOWN) or lp.upgrade_cursor != 1:
		return "ACT_DOWN in DRYDOCK should move upgrade_cursor"
	if not lp.dispatch_action(M0Loop.ACT_SUBMIT) or rc.upgrades == null or rc.upgrades.tier(Upgrades.ids()[1]) != 1:
		return "ACT_SUBMIT in DRYDOCK did not fit selected upgrade: %s" % lp.last_upgrade_reason

	# Right -> CONTRACTS, Up/Down walk contract_cursor, Submit accepts focused offer c1.
	if not lp.dispatch_action(M0Loop.ACT_RIGHT) or lp.fleet_section != M0Loop.FleetSection.CONTRACTS:
		return "ACT_RIGHT from DRYDOCK should reach CONTRACTS"
	if not lp.dispatch_action(M0Loop.ACT_DOWN) or lp.contract_cursor != 1:
		return "ACT_DOWN in CONTRACTS should move contract_cursor to 1"
	if not lp.dispatch_action(M0Loop.ACT_SUBMIT) or rc.contracts.active.size() != 1 or str(rc.contracts.active[0]["id"]) != "c1":
		return "ACT_SUBMIT in CONTRACTS did not accept focused offer c1: %s" % lp.last_contract_reason

	# Right -> CREDIT_DESK, Up/Down toggle 0 (Borrow) / 1 (Pay Debt), Submit executes.
	if not lp.dispatch_action(M0Loop.ACT_RIGHT) or lp.fleet_section != M0Loop.FleetSection.CREDIT_DESK:
		return "ACT_RIGHT from CONTRACTS should reach CREDIT_DESK"
	if lp.dispatch_action(M0Loop.ACT_RIGHT):
		return "ACT_RIGHT at CREDIT_DESK must clamp"
	var cr0: int = rc.cr
	if not lp.dispatch_action(M0Loop.ACT_SUBMIT) or rc.cr != cr0 + M0Loop.DEBT_STEP_CR:
		return "ACT_SUBMIT at CREDIT_DESK cursor 0 did not borrow: %s" % lp.last_debt_reason
	if not lp.dispatch_action(M0Loop.ACT_DOWN) or lp.credit_cursor != 1:
		return "ACT_DOWN in CREDIT_DESK did not select Pay Debt"
	if not lp.dispatch_action(M0Loop.ACT_SUBMIT) or rc.cr != cr0:
		return "ACT_SUBMIT at CREDIT_DESK cursor 1 did not pay debt: %s" % lp.last_debt_reason

	# Direct shortcuts remain active from any FleetSection.
	lp.fleet_section = M0Loop.FleetSection.HULLS
	if not lp.dispatch_action(M0Loop.ACT_CREDIT) or rc.doomsday.principal_debt != M0Loop.DEBT_STEP_CR:
		return "ACT_CREDIT direct shortcut failed from HULLS"
	if not lp.dispatch_action(M0Loop.ACT_SHARES) or rc.doomsday.principal_debt != 0:
		return "ACT_SHARES direct shortcut failed from HULLS"
	if not lp.dispatch_action(M0Loop.ACT_ACCEPT_CONTRACT) or rc.contracts.active.size() != 2:
		return "ACT_ACCEPT_CONTRACT direct shortcut failed from HULLS"

	lp.start_next_run()
	if lp.fleet_section != M0Loop.FleetSection.DRYDOCK or lp.contract_cursor != 0 or lp.credit_cursor != 0:
		return "start_next_run did not reset Fleet 2D navigation state"
	return "ok"


func test_ceres_tow_grants_escape_fuel_and_exit_toll_reserve() -> String:
	var dd := DoomsdayClock.new(108000, 0, 0, 0, 60)
	var rc := RunController.new(null, 277, dd)
	var hud := OrbitalHUD.new(rc)
	var lp := M0Loop.new(hud)
	lp.dock_at("mars")
	rc.cr = 50
	rc.cargo = {}
	lp.market.books[StationMarket.book_key("mars", "FUEL")].asks.clear()
	var st: Dictionary = lp.distress_tow_state()
	if not bool(st["eligible"]) or int(st["fee_cr"]) != 25 or int(st["fuel_units"]) != 12:
		return "expected capped 25 CR fee and 12 FUEL at 50 CR: %s" % str(st)
	if not lp.request_distress_tow():
		return "distress tow at 50 CR failed: %s" % lp.last_tow_reason
	if rc.docked_at != "ceres" or rc.cr != 25 or int(rc.cargo.get("FUEL", 0)) != 12:
		return "post-tow state wrong: dock=%s cr=%d fuel=%d" % [rc.docked_at, rc.cr, int(rc.cargo.get("FUEL", 0))]
	var dep: Dictionary = rc.can_depart("mars", lp.market)
	if not bool(dep["ok"]):
		return "towed ship cannot leave Ceres for Mars: %s" % str(dep)
	return "ok"


func test_escort_unaffordable_blocks_depart_and_syncs_route_card() -> String:
	var main = load("res://scenes/main.tscn").instantiate()
	var rc := RunController.new(null, 277, DoomsdayClock.new(108000, 0, 5, 100, 60))
	rc.world = Barons.for_new_run()
	main.initialize_systems(rc)
	main._resolve_child_nodes()
	main._build_readouts()
	var lp: M0Loop = main.loop
	lp.dock_at("mars")
	main.hud.set_station("ceres")
	rc.cargo = {"MACHINERY": 80}
	rc.cr = 10000
	var plan: Dictionary = rc.can_depart("ceres", lp.market)
	var reserve: int = int(plan.get("toll", 0)) + int(plan.get("fuel_cr", 0)) + int(plan.get("fuel_fee", 0))
	var base_fee: int = Piracy.escort_fee("MACHINERY", 80)
	rc.cr = reserve + maxi(1, base_fee - 10)
	lp.escort_enabled = true
	main._refresh_route_card()
	var escort_lbl: Label = main._route_card["escort"]
	var got_vis: bool = escort_lbl.visible
	var got_text: String = escort_lbl.text
	var want_text: String = main.tr("MAP_CARD_ESCORT_OFF") % [int(lp.escort_quote("ceres")["fee"]), int(round(Piracy.ESCORT_CUT * 100.0))]
	if not got_vis or got_text != want_text:
		main.free()
		return "route card should show escort OFF when toggled ON but unaffordable: vis=%s got='%s' want='%s'" % [str(got_vis), got_text, want_text]
	var left: bool = lp.depart_to_selected()
	var cleared: bool = not lp.escort_enabled
	var reason: String = lp.last_depart_reason
	main.free()
	if left or not cleared or reason != "INSUFFICIENT_CR":
		return "unaffordable escort should block departure and clear flag: left=%s cleared=%s reason=%s" % [str(left), str(cleared), reason]
	return "ok"


func test_escort_tribute_and_tow_actions_are_remappable_and_clickable() -> String:
	for act in [M0Loop.ACT_TOGGLE_ESCORT, M0Loop.ACT_TRIBUTE, M0Loop.ACT_DISTRESS_TOW]:
		if not M0Loop.ALL_ACTIONS.has(act) or not InputMap.has_action(act):
			return "missing action in ALL_ACTIONS / InputMap: %s" % act
	var main = load("res://scenes/main.tscn").instantiate()
	var dd := DoomsdayClock.new(108000, 0, 0, 0, 60)
	var rc := RunController.new(null, 277, dd)
	main.initialize_systems(rc)
	main._resolve_child_nodes()
	main._build_readouts()
	var lp: M0Loop = main.loop
	lp.dock_at("mars")
	rc.cr = 200
	rc.cargo = {}
	lp.market.books[StationMarket.book_key("mars", "FUEL")].asks.clear()
	main._refresh_map_status()
	var tow_rect: Rect2 = main.map_view._status_hint_rects.get("tow", Rect2())
	if tow_rect.size == Vector2.ZERO:
		main.free()
		return "expected clickable tow hint rect in MapStatus"
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = main.tactical_map_panel.position + main.map_label.position + tow_rect.get_center()
	var tow_ok: bool = main.handle_map_status_mouse_event(click) and rc.docked_at == "ceres"
	main.free()
	if not tow_ok:
		return "clicking MAP_TOW_HINT did not trigger distress tow"
	return "ok"


func test_encounter_and_voyage_controller_delegation() -> String:
	var rc := RunController.new(null, 280)
	var hud := OrbitalHUD.new(rc)
	var lp := M0Loop.new(hud)
	lp.dock_at("mars")

	var bad: Array[String] = []
	if not (lp.encounter_ctrl is EncounterController):
		bad.append("encounter_ctrl is not EncounterController")
	if not (lp.voyage_ctrl is VoyageController):
		bad.append("voyage_ctrl is not VoyageController")

	if M0Loop.OVERLAY_SALVAGE != EncounterController.OVERLAY_SALVAGE or M0Loop.OVERLAY_PIRACY != EncounterController.OVERLAY_PIRACY:
		bad.append("OVERLAY_SALVAGE / OVERLAY_PIRACY constant aliases mismatch")

	lp.pending_salvage = {"station": "mars", "round": 1, "key": "1:mars"}
	if not lp.has_pending_salvage() or lp.encounter_ctrl.pending_salvage.get("station", "") != "mars":
		bad.append("pending_salvage alias out of sync with EncounterController")
	lp.salvage_cursor = 1
	if lp.encounter_ctrl.salvage_cursor != 1:
		bad.append("salvage_cursor alias out of sync with EncounterController")

	lp.interactive_piracy_enabled = false
	if lp.encounter_ctrl.interactive_piracy_enabled != false:
		bad.append("interactive_piracy_enabled alias out of sync with EncounterController")

	lp.escort_enabled = true
	lp.insurance_enabled = true
	lp.last_depart_reason = "NO_ROUTE"
	if not lp.voyage_ctrl.escort_enabled or not lp.voyage_ctrl.insurance_enabled or lp.voyage_ctrl.last_depart_reason != "NO_ROUTE":
		bad.append("voyage_ctrl property aliases out of sync")
	if lp.depart_message() != lp.voyage_ctrl.depart_message(lp):
		bad.append("depart_message() diverged from VoyageController")

	# Distress tow & tribute quotes delegate identically.
	if lp.distress_tow_state() != lp.encounter_ctrl.distress_tow_state(lp):
		bad.append("distress_tow_state() diverged from EncounterController")
	if lp.tribute_state() != lp.encounter_ctrl.tribute_state(lp):
		bad.append("tribute_state() diverged from EncounterController")

	# Reset helpers clear transient encounter/voyage state.
	lp.voyage_ctrl.reset_for_new_run()
	lp.encounter_ctrl.reset_for_new_run()
	if lp.escort_enabled or lp.insurance_enabled or lp.last_depart_reason != "" or lp.has_pending_salvage() or lp.salvage_cursor != 0:
		bad.append("reset_for_new_run() did not clear transient state")
	return "ok" if bad.is_empty() else "; ".join(PackedStringArray(bad))


func test_act_project_refusal_at_rescue_site_does_not_open_sovereign_decree() -> String:
	var ctx := _loop(272)
	var rc: RunController = ctx["rc"]
	var lp: M0Loop = ctx["loop"]
	rc.world = Barons.for_new_run()
	lp._attach_world()
	rc.attach_sovereign()
	rc.sovereign = SovereignTakeover.load_default()
	rc.sovereign.start(rc.sim_clock.total_ticks)
	for id in rc.world.ids():
		Takeover.take(rc.world, id, Takeover.PLAYER, rc)
	rc.open_rescue()
	var site: String = str(rc.rescue.current()["site"])
	# At the active Rescue site with an empty hold: ACT_PROJECT must refuse delivery
	# and MUST NOT pop OVERLAY_SOVEREIGN_DECREE.
	lp.dock_at(site)
	rc.cargo = {}
	var handled_at_site: bool = lp.dispatch_action(M0Loop.ACT_PROJECT)
	if handled_at_site:
		return "refused delivery at active Rescue site should return false"
	if lp.overlay_state == M0Loop.OVERLAY_SOVEREIGN_DECREE:
		return "refused delivery at active Rescue site must not open OVERLAY_SOVEREIGN_DECREE"
	if lp.last_project_reason == "":
		return "expected non-empty last_project_reason after refused delivery at Rescue site"
	# Away from the active Rescue site with sovereign active: ACT_PROJECT opens the decree.
	var other_site: String = "earth" if site != "earth" else "mars"
	lp.dock_at(other_site)
	var handled_away: bool = lp.dispatch_action(M0Loop.ACT_PROJECT)
	if not handled_away or lp.overlay_state != M0Loop.OVERLAY_SOVEREIGN_DECREE:
		return "ACT_PROJECT away from Rescue site should open OVERLAY_SOVEREIGN_DECREE (handled=%s overlay=%s)" % [str(handled_away), lp.overlay_state]
	return "ok"


func test_release_sfx_tracks_pressed_actions_and_ignores_blocked_releases() -> String:
	var ctx := _loop(273)
	var rc: RunController = ctx["rc"]
	var hud: OrbitalHUD = ctx["hud"]
	var lp: M0Loop = ctx["loop"]
	var heard: Array = []
	hud.tactile_audio.sound_played.connect(func(id, _bus, _db, _pitch): heard.append(id))
	lp.set_tab(M0Loop.Tab.MARKET)

	var make_act := func(act: String, pressed: bool) -> InputEventAction:
		var ev := InputEventAction.new()
		ev.action = act
		ev.pressed = pressed
		return ev

	# 1. Blocked action behind a modal must not record or emit KEY_CLICK_UP on release.
	lp._set_overlay(M0Loop.OVERLAY_CHAPTER_11)
	if lp.handle_input(make_act.call(M0Loop.ACT_TAB_NEXT, true)):
		return "ACT_TAB_NEXT must be blocked behind OVERLAY_CHAPTER_11"
	heard.clear()
	hud.tactile_audio.advance_time(1.0)
	if lp.handle_input(make_act.call(M0Loop.ACT_TAB_NEXT, false)) or heard.has(TactileAudio.KEY_CLICK_UP):
		return "blocked release behind modal must not emit KEY_CLICK_UP or return true"

	# 2. Modal-handled press/release emits KEY_CLICK_UP on release.
	lp.crisis_deck.active = [{"uid": 701, "id": "localized_shortage", "kind": "shortage", "tier": "early", "name": "Shortage", "text": "Shortage", "band": "low", "station": "mars", "commodity": "ORE", "started_round": 1, "expires_round": 10, "rounds": 9, "effects": {"depth_bps": 5000}}]
	lp.crisis_deck.awaiting_ack = [701]
	lp._set_overlay(M0Loop.OVERLAY_CRISIS)
	lp.crisis_cursor = 1
	if not lp.handle_input(make_act.call(M0Loop.ACT_UP, true)):
		return "ACT_UP inside crisis dilemma should be handled"
	heard.clear()
	hud.tactile_audio.advance_time(1.0)
	if not lp.handle_input(make_act.call(M0Loop.ACT_UP, false)) or not heard.has(TactileAudio.KEY_CLICK_UP):
		return "modal-handled release should emit KEY_CLICK_UP and return true"

	# 3. _held.clear() clears tracked presses so a later release emits no KEY_CLICK_UP.
	lp._set_overlay(M0Loop.OVERLAY_NONE)
	if not lp.handle_input(make_act.call(M0Loop.ACT_RIGHT, true)):
		return "ACT_RIGHT press failed"
	lp._held.clear()
	heard.clear()
	hud.tactile_audio.advance_time(1.0)
	if lp.handle_input(make_act.call(M0Loop.ACT_RIGHT, false)) or heard.has(TactileAudio.KEY_CLICK_UP):
		return "release after _held.clear() must not emit KEY_CLICK_UP or return true"

	# 4. start_next_run() clears tracked presses.
	if not lp.handle_input(make_act.call(M0Loop.ACT_TAB_NEXT, true)):
		return "ACT_TAB_NEXT press failed"
	lp.start_next_run()
	heard.clear()
	hud.tactile_audio.advance_time(1.0)
	if lp.handle_input(make_act.call(M0Loop.ACT_TAB_NEXT, false)) or heard.has(TactileAudio.KEY_CLICK_UP):
		return "release after start_next_run() must not emit KEY_CLICK_UP or return true"

	# 5. Normal press followed by sleep trap suppresses KEY_CLICK_UP and clears tracked entry.
	lp.set_tab(M0Loop.Tab.MARKET)
	if not lp.handle_input(make_act.call(M0Loop.ACT_RIGHT, true)):
		return "ACT_RIGHT press before sleep failed"
	lp.controller.sim_clock.pause()
	lp.sleep_pause_active = true
	heard.clear()
	hud.tactile_audio.advance_time(1.0)
	if lp.handle_input(make_act.call(M0Loop.ACT_RIGHT, false)) or heard.has(TactileAudio.KEY_CLICK_UP):
		return "release under sleep trap must not emit KEY_CLICK_UP or return true"

	# 6. Normal press followed by unrelated modal appearing suppresses KEY_CLICK_UP.
	lp.sleep_pause_active = false
	lp.controller.sim_clock.resume()
	if not lp.handle_input(make_act.call(M0Loop.ACT_RIGHT, true)):
		return "ACT_RIGHT press before async modal failed"
	lp._set_overlay(M0Loop.OVERLAY_CHAPTER_11)
	heard.clear()
	hud.tactile_audio.advance_time(1.0)
	if lp.handle_input(make_act.call(M0Loop.ACT_RIGHT, false)) or heard.has(TactileAudio.KEY_CLICK_UP):
		return "release after async modal appeared must not emit KEY_CLICK_UP or return true"
	return "ok"


func test_onboarding_bot_handles_piracy_and_salvage_overlays() -> String:
	var bot_script = load("res://tools/onboarding_bot.gd")
	var bot = bot_script.new(7, false)
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var main: MainScene = packed.instantiate()
	main.start_new_run(7)
	bot.main = main
	var lp: M0Loop = main.loop
	var rc: RunController = main.controller

	# 1. OVERLAY_SALVAGE is ignored cleanly.
	rc.docked_at = "ceres"
	if not lp.open_salvage_encounter("ceres") or lp.overlay_state != M0Loop.OVERLAY_SALVAGE:
		bot.free_main()
		return "setup: failed to open OVERLAY_SALVAGE"
	var ok_salvage: bool = bot._answer_overlay() and lp.overlay_state == M0Loop.OVERLAY_NONE and bot.error == ""
	if not ok_salvage:
		var err_s: String = bot.error
		bot.free_main()
		return "onboarding_bot failed to clear OVERLAY_SALVAGE: %s" % err_s

	# 2. OVERLAY_PIRACY with affordable ransom pays and clears overlay.
	rc.cr = 10000
	rc.cargo = {"MACHINERY": 80}
	var desk1 := Piracy.new([1.0, 1.0], null, null, 277)
	var roll1 = desk1.roll_departure("ob-pir-1", StationMarket.PLAYER_ID, "mars", "ceres", true, "MACHINERY", 80, false, 1)
	var pend1: Dictionary = {"desk": desk1, "demand": roll1["demand"], "transit_id": "ob-pir-1", "origin": "mars", "destination": "ceres", "commodity": "MACHINERY", "value": int(roll1["cargo_value"]), "round_num": 1}
	if not lp.open_piracy_encounter(pend1) or lp.overlay_state != M0Loop.OVERLAY_PIRACY:
		bot.free_main()
		return "setup: failed to open OVERLAY_PIRACY (pay)"
	var ok_pir1: bool = bot._answer_overlay() and lp.overlay_state == M0Loop.OVERLAY_NONE and str(lp.encounter_ctrl.last_piracy_result.get("status", "")) == "paid"
	if not ok_pir1:
		var err_p1: String = bot.error
		bot.free_main()
		return "onboarding_bot failed to pay OVERLAY_PIRACY: %s res=%s" % [err_p1, str(lp.encounter_ctrl.last_piracy_result)]

	# 3. OVERLAY_PIRACY with 0 CR falls back to first enabled option (surrender).
	rc.cr = 0
	var desk2 := Piracy.new([1.0, 1.0], null, null, 278)
	var roll2 = desk2.roll_departure("ob-pir-2", StationMarket.PLAYER_ID, "mars", "ceres", true, "MACHINERY", 80, false, 2)
	var pend2: Dictionary = {"desk": desk2, "demand": roll2["demand"], "transit_id": "ob-pir-2", "origin": "mars", "destination": "ceres", "commodity": "MACHINERY", "value": int(roll2["cargo_value"]), "round_num": 2}
	if not lp.open_piracy_encounter(pend2) or lp.overlay_state != M0Loop.OVERLAY_PIRACY:
		bot.free_main()
		return "setup: failed to open OVERLAY_PIRACY (surrender)"
	var ok_pir2: bool = bot._answer_overlay() and lp.overlay_state == M0Loop.OVERLAY_NONE and str(lp.encounter_ctrl.last_piracy_result.get("status", "")) == "surrendered"
	var err_p2: String = bot.error
	bot.free_main()
	if not ok_pir2:
		return "onboarding_bot failed to surrender OVERLAY_PIRACY when broke: %s res=%s" % [err_p2, str(lp.encounter_ctrl.last_piracy_result)]
	return "ok"


func test_bankruptcy_clears_piracy_escort_insurance_and_tow_cooldown() -> String:
	var ctx := _loop(279)
	var rc: RunController = ctx["rc"]
	var lp: M0Loop = ctx["loop"]
	rc.cr = 10000
	rc.cargo = {"MACHINERY": 80}
	var desk := Piracy.new([1.0, 1.0], null, null, 279)
	var roll: Dictionary = desk.roll_departure("ch11-pir-1", StationMarket.PLAYER_ID, "mars", "ceres", true, "MACHINERY", 80, false, 1)
	var pend: Dictionary = {"desk": desk, "demand": roll["demand"], "transit_id": "ch11-pir-1", "origin": "mars", "destination": "ceres", "commodity": "MACHINERY", "value": int(roll["cargo_value"]), "round_num": 1}
	if not lp.open_piracy_encounter(pend) or lp.overlay_state != M0Loop.OVERLAY_PIRACY:
		return "setup: failed to open OVERLAY_PIRACY"
	lp.encounter_ctrl.piracy_cursor = 1
	lp.encounter_ctrl.last_piracy_result = {"status": "stale"}
	lp.encounter_ctrl.distress_tow_last_round = 3
	lp.voyage_ctrl.escort_enabled = true
	lp.voyage_ctrl.insurance_enabled = true
	lp.voyage_ctrl.last_escort_fee = 250
	lp.voyage_ctrl.pending_depart_escort = true
	lp.voyage_ctrl.pending_depart_escort_fee = 250
	rc.doomsday.principal_debt = 1000000
	rc.pending_bankruptcy = true
	if not lp.dispatch_action(M0Loop.ACT_CHAPTER_11):
		return "ACT_CHAPTER_11 failed to file bankruptcy from OVERLAY_PIRACY"
	var bad: Array[String] = []
	if rc.corp_number != 2:
		bad.append("corp_number=%d" % rc.corp_number)
	if lp.overlay_state != M0Loop.OVERLAY_NONE:
		bad.append("overlay_state=%s" % lp.overlay_state)
	if not lp.encounter_ctrl.pending_piracy.is_empty():
		bad.append("pending_piracy not cleared")
	if lp.encounter_ctrl.piracy_cursor != 0:
		bad.append("piracy_cursor=%d" % lp.encounter_ctrl.piracy_cursor)
	if not lp.encounter_ctrl.last_piracy_result.is_empty():
		bad.append("last_piracy_result not cleared")
	if lp.encounter_ctrl.distress_tow_last_round != -100:
		bad.append("distress_tow_last_round=%d" % lp.encounter_ctrl.distress_tow_last_round)
	if lp.voyage_ctrl.escort_enabled:
		bad.append("escort_enabled=true")
	if lp.voyage_ctrl.insurance_enabled:
		bad.append("insurance_enabled=true")
	if lp.voyage_ctrl.last_escort_fee != 0:
		bad.append("last_escort_fee=%d" % lp.voyage_ctrl.last_escort_fee)
	if lp.voyage_ctrl.pending_depart_escort:
		bad.append("pending_depart_escort=true")
	if lp.voyage_ctrl.pending_depart_escort_fee != 0:
		bad.append("pending_depart_escort_fee=%d" % lp.voyage_ctrl.pending_depart_escort_fee)
	return "ok" if bad.is_empty() else "Ch.11 leaked state: %s" % ", ".join(bad)


func test_depth_actions_route_via_input_event_action_with_tab_guards() -> String:
	var ctx := _loop(279)
	var rc: RunController = ctx["rc"]
	var hud: OrbitalHUD = ctx["hud"]
	var lp: M0Loop = ctx["loop"]
	rc.cr = 30000
	rc.cargo = {"MACHINERY": 20, "FUEL": 20}
	lp.dock_at("mars")
	hud.set_station("earth")

	var mk_act := func(act: String) -> InputEventAction:
		var ev := InputEventAction.new()
		ev.action = act
		ev.pressed = true
		return ev

	# 1. Tab guards reject wrong-tab InputEventAction and dispatch_action calls.
	lp.set_tab(M0Loop.Tab.FLEET)
	if lp.handle_input(mk_act.call(M0Loop.ACT_TOGGLE_INSURANCE)) or lp.insurance_enabled:
		return "ACT_TOGGLE_INSURANCE must be rejected on Tab.FLEET"
	if lp.handle_input(mk_act.call(M0Loop.ACT_TOGGLE_ESCORT)) or lp.escort_enabled:
		return "ACT_TOGGLE_ESCORT must be rejected on Tab.FLEET via handle_input"
	if lp.dispatch_action(M0Loop.ACT_TOGGLE_ESCORT) or lp.escort_enabled:
		return "ACT_TOGGLE_ESCORT must be rejected on Tab.FLEET via dispatch_action"

	lp.set_tab(M0Loop.Tab.MAP)
	if lp.handle_input(mk_act.call(M0Loop.ACT_BUY_WINGMAN)) or rc.wingman_count() != 0:
		return "ACT_BUY_WINGMAN must be rejected on Tab.MAP"
	if lp.handle_input(mk_act.call(M0Loop.ACT_TOGGLE_WINGMAN_ROLE)):
		return "ACT_TOGGLE_WINGMAN_ROLE must be rejected on Tab.MAP"
	if lp.handle_input(mk_act.call(M0Loop.ACT_REPAIR_HULL)):
		return "ACT_REPAIR_HULL must be rejected on Tab.MAP"

	# 2. ACT_TOGGLE_INSURANCE succeeds on Tab.MAP via InputEventAction.
	if not lp.handle_input(mk_act.call(M0Loop.ACT_TOGGLE_INSURANCE)) or not lp.insurance_enabled:
		return "ACT_TOGGLE_INSURANCE via InputEventAction failed on Tab.MAP"

	# 3. ACT_OVERBURN succeeds during transit storm delay via InputEventAction.
	if not lp.depart_to_selected():
		return "depart_to_selected failed: %s" % lp.last_depart_reason
	rc.transit["delay_rounds"] = 1
	rc.transit["arrive_tick"] = int(rc.transit["arrive_tick"]) + rc.ticks_per_round
	if not lp.handle_input(mk_act.call(M0Loop.ACT_OVERBURN)) or int(rc.transit.get("delay_rounds", 0)) != 0:
		return "ACT_OVERBURN via InputEventAction failed"

	# 4. ACT_BUY_WINGMAN & ACT_TOGGLE_WINGMAN_ROLE succeed on Tab.FLEET via InputEventAction.
	rc.transit = {}
	lp.dock_at("ceres")
	lp.set_tab(M0Loop.Tab.FLEET)
	if not lp.handle_input(mk_act.call(M0Loop.ACT_BUY_WINGMAN)) or rc.wingman_count() != 1:
		return "ACT_BUY_WINGMAN via InputEventAction failed on Tab.FLEET"
	lp.fleet_cursor = 1
	if not lp.handle_input(mk_act.call(M0Loop.ACT_TOGGLE_WINGMAN_ROLE)) or str(rc.ships[1].get("role", "")) != RunController.WINGMAN_ROLE_SHUTTLE:
		return "ACT_TOGGLE_WINGMAN_ROLE via InputEventAction failed on Tab.FLEET"

	# 5. ACT_CLAIM_FENCED_LOT succeeds via InputEventAction when docked at Ceres with lot.
	var desk := Piracy.new(true)
	desk.record_fenced_lot("t-act-fence", "FOOD", 4, 1, "surrender", "mars", "ceres")
	rc.fenced_lots = desk.export_fenced_lots()
	if not lp.handle_input(mk_act.call(M0Loop.ACT_CLAIM_FENCED_LOT)) or int(rc.cargo.get("FOOD", 0)) != 4:
		return "ACT_CLAIM_FENCED_LOT via InputEventAction failed: cargo=%s" % str(rc.cargo)
	return "ok"


func test_claim_fenced_lot_full_hold_reports_cargo_full() -> String:
	var ctx := _loop(279)
	var rc: RunController = ctx["rc"]
	var hud: OrbitalHUD = ctx["hud"]
	var lp: M0Loop = ctx["loop"]
	rc.cr = 30000
	lp.dock_at("ceres")
	var desk := Piracy.new(true)
	var lot: Dictionary = desk.record_fenced_lot("t-full-loop", "ORE", 5, 1, "surrender", "mars", "ceres")
	rc.fenced_lots = desk.export_fenced_lots()
	rc.cargo = {}
	rc.cargo = {"FRAG": rc.get_remaining_cargo_capacity()}
	var res: Dictionary = lp.claim_fenced_lot("", 0)
	if bool(res.get("ok", true)) or str(res.get("reason", "")) != "CARGO_FULL":
		return "expected CARGO_FULL from M0Loop.claim_fenced_lot on full hold, got %s" % str(res)
	var saw_cargo_full_hl := false
	for h in hud.galnet_headlines:
		if str(h.get("key", "")) == "HL_FENCE_REFUSED" and str(h).contains("CARGO_FULL"):
			saw_cargo_full_hl = true
	if not saw_cargo_full_hl:
		return "expected HL_FENCE_REFUSED headline with CARGO_FULL: %s" % str(hud.galnet_headlines)
	# Non-existent lot_id should still report LOT_NOT_FOUND even when hold is full.
	var res_missing: Dictionary = lp.claim_fenced_lot("missing-lot", 0)
	if bool(res_missing.get("ok", true)) or str(res_missing.get("reason", "")) != "LOT_NOT_FOUND":
		return "expected LOT_NOT_FOUND for unknown lot_id on full hold, got %s" % str(res_missing)
	# Existing lot_id on full hold reports CARGO_FULL.
	var res_explicit: Dictionary = lp.claim_fenced_lot(str(lot["lot_id"]), 1)
	if bool(res_explicit.get("ok", true)) or str(res_explicit.get("reason", "")) != "CARGO_FULL":
		return "expected CARGO_FULL for explicit lot_id on full hold, got %s" % str(res_explicit)
	return "ok"


func test_start_next_run_carries_macro_regime_and_mandate() -> String:
	var packed: PackedScene = load(MAIN_SCENE_PATH)
	var main: MainScene = packed.instantiate()
	var rc1: RunController = main.start_new_run(17)
	var expected_r1: String = RunController.roll_macro_regime(17)
	if rc1.macro_regime != expected_r1 or rc1.macro_regime == "":
		main.free()
		return "start_new_run did not attach seeded macro_regime: got=%s want=%s" % [rc1.macro_regime, expected_r1]
	rc1.profile.rescues_completed = 1
	var m_res: Dictionary = rc1.apply_mandate("austerity_charter")
	if not bool(m_res.get("ok", false)):
		main.free()
		return "failed to apply mandate on Run 1: %s" % str(m_res)
	var rc2: RunController = main.loop.start_next_run()
	var expected_r2: String = RunController.roll_macro_regime(rc2.run_seed) if rc2 != null else ""
	var ok_regime: bool = rc2 != null and rc2.macro_regime == expected_r2 and rc2.macro_regime != ""
	var ok_mandate: bool = rc2 != null and rc2.active_mandate == "austerity_charter"
	var ref_rc: RunController = RunController.new(rc2.profile, rc2.run_seed) if rc2 != null else null
	if ref_rc != null:
		ref_rc.attach_macro_regime(expected_r2)
		ref_rc.apply_mandate("austerity_charter")
	var ok_mods: bool = rc2 != null and ref_rc != null and rc2.haircut_bps() == ref_rc.haircut_bps() and rc2.interest_rate_bps() == ref_rc.interest_rate_bps()
	var got_regime: String = rc2.macro_regime if rc2 != null else "null"
	var got_mandate: String = rc2.active_mandate if rc2 != null else "null"
	main.free()
	if not ok_regime:
		return "start_next_run did not re-attach seeded macro_regime: got=%s want=%s" % [got_regime, expected_r2]
	if not ok_mandate:
		return "start_next_run did not carry forward active_mandate: got=%s" % got_mandate
	if not ok_mods:
		return "Run 2 modifiers did not reflect carried macro_regime/active_mandate"
	# Bare controller without macro_regime or active_mandate stays bare across start_next_run.
	var bare_lp := M0Loop.new(OrbitalHUD.new(RunController.new(null, 18)))
	var bare_next: RunController = bare_lp.start_next_run()
	if bare_next == null or bare_next.macro_regime != "" or bare_next.active_mandate != "":
		return "bare controller must stay bare across start_next_run"
	return "ok"


func test_run_persistence_regime_gating_and_title_mandate_selection() -> String:
	# 1. RunPersistence.start_new_run() leaves Run-1 (rescues_completed == 0) untouched.
	var rp := RunPersistence.new()
	var rc_r1: RunController = rp.start_new_run(null, RunPersistence.DEFAULT_RUN_SEED)
	if rc_r1.macro_regime != "" or rc_r1.active_mandate != "":
		return "Run-1 RunPersistence.start_new_run must stay regime/mandate free: reg='%s' man='%s'" % [rc_r1.macro_regime, rc_r1.active_mandate]

	# 2. Eligible post-Run-1 profile (rescues_completed > 0) gets macro_regime and selected mandate.
	var prof := MetaProfile.new()
	prof.rescues_completed = 1
	rp.loaded_profile = prof
	rp.selected_mandate = "redline_sol"
	var rc_r2: RunController = rp.start_new_run(null, 99)
	if rc_r2.macro_regime != RunController.roll_macro_regime(99):
		return "post-Run-1 RunPersistence.start_new_run missing macro_regime: got='%s'" % rc_r2.macro_regime
	if rc_r2.active_mandate != "redline_sol":
		return "post-Run-1 RunPersistence.start_new_run missing selected mandate: got='%s'" % rc_r2.active_mandate

	# 3. M0Loop mandate selection & cycling delegates cleanly.
	var lp := M0Loop.new(OrbitalHUD.new(rc_r2))
	if lp.available_mandates().size() != Commission.MANDATES.size():
		return "expected %d available mandates, got %d" % [Commission.MANDATES.size(), lp.available_mandates().size()]
	var next_m: String = lp.cycle_mandate(1)
	if next_m != "predatory_credit" or rc_r2.active_mandate != "predatory_credit":
		return "cycle_mandate failed: got '%s' active='%s'" % [next_m, rc_r2.active_mandate]

	# 4. TitleScreen exposes mandate cycling once unlocked and hands off via MainScene.launch_mandate.
	var base: String = "user://test_title_mandate_%d" % Time.get_ticks_usec()
	var store := SaveStore.new(base)
	store.save_profile(prof)
	var changes: Array = []
	var title := (load("res://scenes/title.tscn") as PackedScene).instantiate() as TitleScreen
	title.save_store = store
	title.change_scene = func(path: String) -> void: changes.append(path)
	title.build_screen()
	if title.menu_buttons.size() != 4:
		title.free()
		DirAccess.remove_absolute(store.profile_path())
		DirAccess.remove_absolute(base)
		return "title menu_buttons count changed to %d" % title.menu_buttons.size()
	if title._mandate_button == null or not title._mandate_button.visible:
		title.free()
		DirAccess.remove_absolute(store.profile_path())
		DirAccess.remove_absolute(base)
		return "mandate button should be visible for unlocked profile"
	var chosen: String = title.cycle_mandate(1)
	MainScene.launch_mandate = ""
	title.menu_buttons[0].pressed.emit()
	var handed: String = MainScene.launch_mandate
	MainScene.launch_mandate = ""
	MainScene.launch_mode = ""
	title.free()
	DirAccess.remove_absolute(store.profile_path())
	DirAccess.remove_absolute(base)
	if chosen == "" or handed != chosen:
		return "title mandate handoff mismatch: chosen='%s' launch_mandate='%s'" % [chosen, handed]
	return "ok"


func test_shift_r_repairs_hull_without_cycling_speed_and_bare_r_cycles_speed() -> String:
	var ctx := _loop(284)
	var rc: RunController = ctx["rc"]
	var lp: M0Loop = ctx["loop"]
	rc.cr = 30000
	lp.dock_at("mars")
	lp.set_tab(M0Loop.Tab.FLEET)
	rc.ships[0]["hull_pct"] = 60

	var mk_key := func(code: Key, shift: bool = false, ctrl: bool = false, alt: bool = false, meta: bool = false) -> InputEventKey:
		var ev := InputEventKey.new()
		ev.keycode = code
		ev.physical_keycode = code
		ev.pressed = true
		ev.shift_pressed = shift
		ev.ctrl_pressed = ctrl
		ev.alt_pressed = alt
		ev.meta_pressed = meta
		return ev

	# 1. Bare KEY_R on Tab.FLEET cycles speed and does NOT repair hull.
	var speed0: int = rc.sim_clock.speed
	var ok_bare: bool = lp.handle_input(mk_key.call(KEY_R))
	if not ok_bare or rc.sim_clock.speed == speed0:
		return "bare KEY_R on Tab.FLEET failed to cycle speed: ok=%s %d->%d" % [str(ok_bare), speed0, rc.sim_clock.speed]
	if int(rc.ships[0]["hull_pct"]) != 60:
		return "bare KEY_R unexpectedly repaired hull to %d" % int(rc.ships[0]["hull_pct"])

	# 2. Ctrl+Shift+R / Alt+Shift+R / Meta+Shift+R do NOT trigger hull repair.
	var speed1: int = rc.sim_clock.speed
	for mod_ev in [
		mk_key.call(KEY_R, true, true, false, false),
		mk_key.call(KEY_R, true, false, true, false),
		mk_key.call(KEY_R, true, false, false, true),
	]:
		if lp.handle_input(mod_ev) and int(rc.ships[0]["hull_pct"]) != 60:
			return "modified Shift+R (ctrl/alt/meta) unexpectedly repaired hull"
	if int(rc.ships[0]["hull_pct"]) != 60:
		return "modified Shift+R changed hull_pct to %d" % int(rc.ships[0]["hull_pct"])

	# 3. Shift+R on Tab.MAP does NOT repair hull (tab guard preserved).
	lp.set_tab(M0Loop.Tab.MAP)
	lp.handle_input(mk_key.call(KEY_R, true))
	if int(rc.ships[0]["hull_pct"]) != 60:
		return "Shift+R on Tab.MAP unexpectedly repaired hull"

	# 4. Shift+R on Tab.FLEET repairs the damaged hull without changing speed.
	lp.set_tab(M0Loop.Tab.FLEET)
	var speed_pre_repair: int = rc.sim_clock.speed
	var ok_shift_r: bool = lp.handle_input(mk_key.call(KEY_R, true))
	if not ok_shift_r:
		return "Shift+R on Tab.FLEET failed to repair damaged hull"
	if int(rc.ships[0]["hull_pct"]) <= 60:
		return "Shift+R did not increase hull_pct from 60 (got %d)" % int(rc.ships[0]["hull_pct"])
	if rc.sim_clock.speed != speed_pre_repair:
		return "Shift+R changed speed %d -> %d" % [speed_pre_repair, rc.sim_clock.speed]

	# 5. Bare-letter fallbacks ignore ctrl/alt/meta modifiers.
	var prev_win_count: int = rc.wingman_count()
	if lp.handle_input(mk_key.call(KEY_N, false, true, false, false)) or rc.wingman_count() != prev_win_count:
		return "Ctrl+N unexpectedly bought a wingman"
	lp.set_tab(M0Loop.Tab.MAP)
	if lp.handle_input(mk_key.call(KEY_I, false, false, true, false)) or lp.insurance_enabled:
		return "Alt+I unexpectedly toggled insurance"

	# 6. Keep bare KEY_R repair fallback working when m0_speed is rebound away from KEY_R.
	rc.ships[0]["hull_pct"] = 60
	var s := AccessibilitySettings.new()
	s.bindings = InputRemap.defaults()
	var rb: Dictionary = s.rebind(M0Loop.ACT_SPEED, mk_key.call(KEY_F9))
	if not bool(rb.get("ok", false)):
		return "rebind m0_speed to F9 failed: %s" % str(rb)
	lp.set_tab(M0Loop.Tab.FLEET)
	var speed_before_fb: int = rc.sim_clock.speed
	var ok_fb: bool = lp.handle_input(mk_key.call(KEY_R))
	var hp_after_fb: int = int(rc.ships[0]["hull_pct"])
	var speed_after_fb: int = rc.sim_clock.speed
	InputRemap.apply(InputRemap.defaults())
	if not ok_fb or hp_after_fb <= 60 or speed_after_fb != speed_before_fb:
		return "bare KEY_R fallback failed when m0_speed rebound (ok=%s hp=%d speed=%d->%d)" % [str(ok_fb), hp_after_fb, speed_before_fb, speed_after_fb]
	return "ok"


func test_escort_depart_checks_post_fuel_hold_burn_headroom() -> String:
	var ctx := _loop(284)
	var rc: RunController = ctx["rc"]
	var hud: OrbitalHUD = ctx["hud"]
	var lp: M0Loop = ctx["loop"]
	lp.dock_at("mars")
	rc.world = Barons.for_new_run()
	var need_fuel: int = int(Transit.get_route("mars", "ceres", 0)["fuel"])
	var start_fuel: int = need_fuel + 4
	rc.cargo = {"MACHINERY": 80, "FUEL": start_fuel}
	rc.cr = 20000
	hud.set_station("ceres")
	var plan: Dictionary = rc.can_depart("ceres", lp.market)
	var fuel_hold: int = int(plan.get("fuel_hold", 0))
	if fuel_hold != need_fuel or fuel_hold <= 0:
		return "fixture expected fuel_hold=%d, got %d" % [need_fuel, fuel_hold]
	lp.insurance_enabled = true
	var iq: Dictionary = rc.cargo_insurance_quote()
	var ins_prem: int = int(iq.get("premium_cr", 0))
	var eq: Dictionary = lp.escort_quote("ceres")
	var fee: int = int(eq.get("fee", 0))
	if not bool(eq.get("eligible", false)) or fee <= 0 or ins_prem <= 0:
		return "fixture expected eligible escort and insurance: eq=%s iq=%s" % [str(eq), str(iq)]
	var reserve: int = int(plan.get("toll", 0)) + int(plan.get("fuel_cr", 0)) + int(plan.get("fuel_fee", 0)) + ins_prem
	var pre_liq: int = int(rc.assess()["liquidation_value"])
	var post_snap: Dictionary = rc.snapshot()
	post_snap["cargo"]["FUEL"] = start_fuel - fuel_hold
	var post_liq: int = int(Chapter11.assess(post_snap, rc.haircut_bps())["liquidation_value"])
	if post_liq >= pre_liq:
		return "fixture expected hold FUEL burn to lower liquidation value (%d -> %d)" % [pre_liq, post_liq]
	# 1. Post-burn headroom 1 CR below reserve + fee (while pre-burn headroom >= reserve + fee):
	#    depart_to_selected must refuse cleanly without mutating cargo/CR or dropping escort mid-depart.
	rc.doomsday.principal_debt = post_liq - (reserve + fee - 1)
	if rc.world.lethal_headroom(rc) < reserve + fee:
		return "fixture expected pre-burn headroom >= reserve+fee (%d < %d)" % [rc.world.lethal_headroom(rc), reserve + fee]
	lp.escort_enabled = true
	lp.insurance_enabled = true
	var cr_before: int = rc.cr
	var cargo_before: Dictionary = rc.cargo.duplicate(true)
	if lp.depart_to_selected():
		return "depart_to_selected must refuse when post-fuel-burn headroom < reserve + fee"
	if lp.last_depart_reason != "INSUFFICIENT_CR":
		return "expected INSUFFICIENT_CR refusal, got '%s'" % lp.last_depart_reason
	if rc.is_in_transit() or rc.docked_at != "mars" or rc.cr != cr_before or rc.cargo != cargo_before:
		return "refused departure mutated state: dock=%s cr=%d cargo=%s" % [rc.docked_at, rc.cr, str(rc.cargo)]
	if lp.escort_enabled:
		return "refused departure should clear escort_enabled"
	# 2. Post-burn headroom exactly equal to reserve + fee: depart succeeds WITH escort and insurance intact.
	rc.doomsday.principal_debt = post_liq - (reserve + fee)
	lp.escort_enabled = true
	lp.insurance_enabled = true
	if not lp.depart_to_selected():
		return "depart_to_selected at exact post-burn headroom boundary failed: %s" % lp.last_depart_reason
	if not bool(rc.transit.get("escort", false)) or lp.voyage_ctrl.last_escort_fee != fee:
		return "escort was silently dropped at exact post-burn headroom boundary: transit=%s fee=%d" % [str(rc.transit), lp.voyage_ctrl.last_escort_fee]
	if not bool(rc.transit.get("insured", false)) or int(rc.cargo.get("FUEL", 0)) != start_fuel - fuel_hold:
		return "post-burn escort+insured departure state wrong: transit=%s cargo=%s" % [str(rc.transit), str(rc.cargo)]
	if bool(rc.assess()["insolvent"]):
		return "ship departed insolvent after escort+insurance+fuel burn: %s" % str(rc.assess())
	return "ok"


