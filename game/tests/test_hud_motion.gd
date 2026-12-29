extends RefCounted
## Unit tests for HudMotion: 12 fps ("animated on twos") quantized cel-motion
## primitives matching docs/design-system/Motion.dc.html.


func test_constants_match_motion_spec() -> String:
	if HudMotion.FPS != 12.0:
		return "expected FPS=12.0, got %f" % HudMotion.FPS
	if not is_equal_approx(HudMotion.STEP_S, 1.0 / 12.0):
		return "expected STEP_S=1/12, got %f" % HudMotion.STEP_S
	if HudMotion.SNAP_DRAWINGS != 1 or HudMotion.CUT_DRAWINGS != 2 or HudMotion.MOVE_DRAWINGS != 3 or HudMotion.SCENE_DRAWINGS != 5:
		return "beat drawing counts must match Motion.dc.html (1, 2, 3, 5)"
	if HudMotion.BOIL_DRAWINGS != 3 or not is_equal_approx(HudMotion.BOIL_AMPLITUDE_PX, 0.6):
		return "boil constants must be 3 drawings and 0.6px amplitude"
	if HudMotion.RING_MARCH_DRAWINGS != 4 or HudMotion.RING_MARCH_PX != 28.0 or HudMotion.WIPE_DRAWINGS != 3:
		return "ring/wipe constants must match Motion.dc.html (4, 28, 3)"
	return "ok"


func test_step_index_quantizes_at_12fps_and_holds_drawings() -> String:
	var got: Array[int] = []
	for k in 13:
		got.append(HudMotion.step_index(float(k) / 12.0))
	var expected: Array[int] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]
	if got != expected:
		return "expected exact drawing indices 0..12, got %s" % str(got)
	# Mid-drawing times hold the current drawing without smoothing.
	if HudMotion.step_index(0.5 / 12.0) != 0:
		return "0.5 drawing must hold index 0"
	if HudMotion.step_index(1.9 / 12.0) != 1:
		return "1.9 drawing must hold index 1"
	if HudMotion.step_index(11.99 / 12.0) != 11:
		return "11.99 drawing must hold index 11"
	# Guards for non-positive inputs.
	if HudMotion.step_index(-0.5) != 0 or HudMotion.step_index(0.0) != 0:
		return "non-positive elapsed_s must clamp to 0"
	if HudMotion.step_index(1.0, 0.0) != 0 or HudMotion.step_index(1.0, -12.0) != 0:
		return "non-positive fps must return 0"
	# Custom fps.
	if HudMotion.step_index(0.25, 4.0) != 1 or HudMotion.step_index(0.75, 4.0) != 3:
		return "custom fps quantization failed"
	return "ok"


func test_boil_offset_loops_over_three_drawings() -> String:
	var amp: float = HudMotion.BOIL_AMPLITUDE_PX
	var expected: Array[Vector2] = [
		Vector2.ZERO,
		Vector2(amp, -amp),
		Vector2(-amp, amp),
		Vector2.ZERO,
		Vector2(amp, -amp),
		Vector2(-amp, amp),
		Vector2.ZERO,
	]
	for k in expected.size():
		var v: Vector2 = HudMotion.boil_offset(k)
		if not v.is_equal_approx(expected[k]):
			return "drawing %d expected %s, got %s" % [k, str(expected[k]), str(v)]
	# Negative indices wrap cleanly via posmod.
	if not HudMotion.boil_offset(-1).is_equal_approx(Vector2(-amp, amp)):
		return "drawing -1 must wrap to phase 2"
	if not HudMotion.boil_offset(-3).is_equal_approx(Vector2.ZERO):
		return "drawing -3 must wrap to phase 0"
	# Custom and zero amplitude.
	if not HudMotion.boil_offset(1, false, 1.5).is_equal_approx(Vector2(1.5, -1.5)):
		return "custom amplitude failed on phase 1"
	if HudMotion.boil_offset(1, false, 0.0) != Vector2.ZERO:
		return "zero amplitude must return Vector2.ZERO"
	return "ok"


func test_boil_offset_reduced_motion_is_zero() -> String:
	for k in range(-3, 9):
		if HudMotion.boil_offset(k, true) != Vector2.ZERO:
			return "reduced_motion boil must be Vector2.ZERO at drawing %d" % k
	return "ok"


func test_drop_step_offset_quantizes_overshoots_and_settles() -> String:
	# Default 3-drawing drop: 0.25s, 18px.
	var d0: float = HudMotion.drop_step_offset(0.0)
	var d0_hold: float = HudMotion.drop_step_offset(0.5 / 12.0)
	var d1: float = HudMotion.drop_step_offset(1.0 / 12.0)
	var d1_hold: float = HudMotion.drop_step_offset(1.9 / 12.0)
	var d2: float = HudMotion.drop_step_offset(2.0 / 12.0)
	var d3: float = HudMotion.drop_step_offset(3.0 / 12.0)
	var d_late: float = HudMotion.drop_step_offset(2.0)
	if not is_equal_approx(d0, -18.0):
		return "drawing 0 should start at -18.0, got %f" % d0
	if d0_hold != d0:
		return "drawing 0 must hold between ticks (%f vs %f)" % [d0, d0_hold]
	if not (d1 > d0 and d1 < 0.0):
		return "drawing 1 should descend between -18.0 and 0.0, got %f" % d1
	if d1_hold != d1:
		return "drawing 1 must hold between ticks (%f vs %f)" % [d1, d1_hold]
	if d2 <= 0.0:
		return "drawing 2 should overshoot positive, got %f" % d2
	if d3 != 0.0 or d_late != 0.0:
		return "drop must settle cleanly to 0.0 (%f, %f)" % [d3, d_late]
	# Boundary guards.
	if HudMotion.drop_step_offset(-0.1) != 0.0:
		return "negative elapsed_s must return 0.0"
	if HudMotion.drop_step_offset(0.0, 0.0) != 0.0 or HudMotion.drop_step_offset(0.0, -0.25) != 0.0:
		return "non-positive duration_s must return 0.0"
	if HudMotion.drop_step_offset(0.0, 0.25, 0.0) != 0.0:
		return "zero drop_px must return 0.0"
	# Motion.dc.html ag-drop: 5 drawings (417ms), 28px drop, +3px overshoot at 60%.
	var m0: float = HudMotion.drop_step_offset(0.0, 5.0 / 12.0, 28.0)
	var m3: float = HudMotion.drop_step_offset(3.0 / 12.0, 5.0 / 12.0, 28.0)
	var m4: float = HudMotion.drop_step_offset(4.0 / 12.0, 5.0 / 12.0, 28.0)
	var m5: float = HudMotion.drop_step_offset(5.0 / 12.0, 5.0 / 12.0, 28.0)
	if not is_equal_approx(m0, -28.0) or not is_equal_approx(m3, 3.0) or m4 != m3 or m5 != 0.0:
		return "5-drawing ag-drop curve mismatch (%f, %f, %f, %f)" % [m0, m3, m4, m5]
	return "ok"


func test_drop_step_offset_reduced_motion_is_zero() -> String:
	for k in 6:
		if HudMotion.drop_step_offset(float(k) / 12.0, 0.25, 18.0, true) != 0.0:
			return "reduced_motion drop must be 0.0 at drawing %d" % k
	return "ok"


func test_flash_alpha_decays_in_three_quantized_steps() -> String:
	var got: Array[float] = []
	for k in 5:
		got.append(snappedf(HudMotion.flash_alpha(float(k) / 12.0), 0.001))
	var expected: Array[float] = [1.0, 0.667, 0.333, 0.0, 0.0]
	if got != expected:
		return "expected 3-step decay %s, got %s" % [str(expected), str(got)]
	# Mid-drawing holds.
	if HudMotion.flash_alpha(0.5 / 12.0) != HudMotion.flash_alpha(0.0):
		return "flash drawing 0 must hold between ticks"
	if HudMotion.flash_alpha(1.8 / 12.0) != HudMotion.flash_alpha(1.0 / 12.0):
		return "flash drawing 1 must hold between ticks"
	if HudMotion.flash_alpha(2.9 / 12.0) != HudMotion.flash_alpha(2.0 / 12.0):
		return "flash drawing 2 must hold between ticks"
	# Boundary guards.
	if HudMotion.flash_alpha(-0.1) != 0.0:
		return "negative elapsed_s must return 0.0"
	if HudMotion.flash_alpha(0.0, 0.0) != 0.0 or HudMotion.flash_alpha(0.0, -0.25) != 0.0:
		return "non-positive duration_s must return 0.0"
	# Custom 2-drawing flash.
	if not is_equal_approx(HudMotion.flash_alpha(0.0, 2.0 / 12.0), 1.0):
		return "2-drawing flash drawing 0 must be 1.0"
	if not is_equal_approx(HudMotion.flash_alpha(1.0 / 12.0, 2.0 / 12.0), 0.5):
		return "2-drawing flash drawing 1 must be 0.5"
	if HudMotion.flash_alpha(2.0 / 12.0, 2.0 / 12.0) != 0.0:
		return "2-drawing flash drawing 2 must be 0.0"
	return "ok"


func test_flash_alpha_reduced_motion_is_zero() -> String:
	for k in 5:
		if HudMotion.flash_alpha(float(k) / 12.0, 0.25, true) != 0.0:
			return "reduced_motion flash must be 0.0 at drawing %d" % k
	return "ok"


func test_pulse_phase_wraps_in_unit_interval() -> String:
	for k in 8:
		var p: float = HudMotion.pulse_phase(k)
		var want: float = float(k) / 8.0
		if not is_equal_approx(p, want):
			return "drawing %d expected phase %f, got %f" % [k, want, p]
	if HudMotion.pulse_phase(8) != 0.0:
		return "drawing 8 must wrap to 0.0"
	if not is_equal_approx(HudMotion.pulse_phase(-1), 0.875):
		return "drawing -1 must wrap to 0.875"
	if not is_equal_approx(HudMotion.pulse_phase(1, 4), 0.25):
		return "custom period 4 phase 1 must be 0.25"
	if HudMotion.pulse_phase(3, 0) != 0.0 or HudMotion.pulse_phase(3, -8) != 0.0:
		return "non-positive period_drawings must return 0.0"
	return "ok"


func test_primitives_are_deterministic_and_pure() -> String:
	var a_step: int = HudMotion.step_index(2.0 / 12.0)
	var a_boil: Vector2 = HudMotion.boil_offset(1)
	var a_drop: float = HudMotion.drop_step_offset(1.0 / 12.0)
	var a_flash: float = HudMotion.flash_alpha(1.0 / 12.0)
	var a_pulse: float = HudMotion.pulse_phase(5)
	# Interleave different calls.
	HudMotion.step_index(99.0)
	HudMotion.boil_offset(7)
	HudMotion.drop_step_offset(0.0)
	HudMotion.flash_alpha(0.0)
	HudMotion.pulse_phase(2)
	if HudMotion.step_index(2.0 / 12.0) != a_step:
		return "step_index is not deterministic"
	if HudMotion.boil_offset(1) != a_boil:
		return "boil_offset is not deterministic"
	if HudMotion.drop_step_offset(1.0 / 12.0) != a_drop:
		return "drop_step_offset is not deterministic"
	if HudMotion.flash_alpha(1.0 / 12.0) != a_flash:
		return "flash_alpha is not deterministic"
	if HudMotion.pulse_phase(5) != a_pulse:
		return "pulse_phase is not deterministic"
	return "ok"


func test_hud_motion_controller_delegation() -> String:
	var mc := HudMotionController.new()
	var settings := AccessibilitySettings.new()
	mc.freeze_motion_at(0.0)
	if not mc.motion_live() or not mc.motion_active(settings) or mc.motion_drawing() != 0:
		return "freeze_motion_at(0.0) did not activate drawing 0"
	mc.advance_motion(1.0 / 12.0)
	if mc.ui_time != 0.0:
		return "held motion clock must not advance"
	mc.run_motion_from(0.0)
	mc.advance_motion(2.0 / 12.0)
	if mc.motion_drawing() != 2:
		return "expected drawing 2 after advancing 2/12s, got %d" % mc.motion_drawing()
	if not is_equal_approx(mc.ring_march_px(settings), 14.0):
		return "expected ring_march_px=14.0 at drawing 2, got %f" % mc.ring_march_px(settings)
	settings.reduced_motion = true
	if mc.motion_active(settings) or mc.ring_march_px(settings) != 0.0 or mc.map_beacon_radius(settings) != 0.0:
		return "reduced_motion must settle HudMotionController outputs to 0"
	return "ok"


func test_hud_scroller_early_outs_when_no_overflow() -> String:
	var sc := HudScroller.new()
	var card := Panel.new()
	var clip := Control.new()
	clip.size = Vector2(200.0, 100.0)
	var content := Control.new()
	content.size = Vector2(200.0, 80.0)
	content.position = Vector2(0.0, -12.0)
	var hide := HudKit.Plate.new()
	hide.visible = true
	# Omit "entries" intentionally: if early-out fails and step_offset were called it would be wrong.
	sc.scrollers.append({"clip": clip, "content": content, "hide": hide})
	sc.scroll_t = 99.0
	sc.update_scrollers(card)
	var ok_reset: bool = (content.position.y == 0.0) and (not hide.visible)
	content.free()
	hide.free()
	clip.free()
	card.free()
	if not ok_reset:
		return "HudScroller did not early-out and reset position/hide when over <= 0.0"
	return "ok"

