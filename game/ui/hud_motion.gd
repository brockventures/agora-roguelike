class_name HudMotion
extends RefCounted
## Heavy-cel 12 fps ("animated on twos") UI motion primitives grounded in
## docs/design-system/Motion.dc.html. Every helper is pure, deterministic,
## allocation-free, and gated on reduced_motion where motion should settle to a
## hard cut. Callers pass UI frame time (never sim time).

## Drawings per second ("on twos") and duration of one held drawing (83.33 ms).
const FPS: float = 12.0
const STEP_S: float = 1.0 / FPS
## Bias preventing IEEE 754 multiples like `float(k) / 12.0` from flooring to k - 1.
const STEP_EPSILON: float = 0.0001

## Canonical beat lengths in whole drawings (Motion.dc.html).
const SNAP_DRAWINGS: int = 1
const CUT_DRAWINGS: int = 2
const MOVE_DRAWINGS: int = 3
const SCENE_DRAWINGS: int = 5

## Ambient loop constants (Motion.dc.html).
const BOIL_DRAWINGS: int = 3
const BOIL_AMPLITUDE_PX: float = 0.6
const RING_MARCH_DRAWINGS: int = 4
const RING_MARCH_PX: float = 28.0
const WIPE_DRAWINGS: int = 3

## One-shot defaults and cel overshoot ratio (ag-drop: +3px overshoot on 28px fall).
const DROP_DURATION_S: float = 0.25
const DROP_PX: float = 18.0
const DROP_OVERSHOOT_RATIO: float = 3.0 / 28.0
const FLASH_DURATION_S: float = 0.25
const PULSE_PERIOD_DRAWINGS: int = 8


## Quantizes elapsed UI time (seconds) to a non-negative drawing index at `fps`.
static func step_index(elapsed_s: float, fps: float = FPS) -> int:
	if elapsed_s <= 0.0 or fps <= 0.0:
		return 0
	return int(floor(elapsed_s * fps + STEP_EPSILON))


## Three-drawing micro-boil offset loop (ag-boil: (0,0) -> (+a,-a) -> (-a,+a)).
## Returns Vector2.ZERO when reduced_motion is true.
static func boil_offset(drawing_idx: int, reduced_motion: bool = false, amplitude_px: float = BOIL_AMPLITUDE_PX) -> Vector2:
	if reduced_motion or amplitude_px == 0.0:
		return Vector2.ZERO
	match posmod(drawing_idx, BOIL_DRAWINGS):
		1:
			return Vector2(amplitude_px, -amplitude_px)
		2:
			return Vector2(-amplitude_px, amplitude_px)
		_:
			return Vector2.ZERO


## Stepped modal drop offset in Y px (ag-drop), quantized to 12 fps drawings.
## Starts at `-drop_px`, falls with a brief positive overshoot, and settles cleanly to 0.0.
## Returns 0.0 immediately when reduced_motion is true or outside [0, duration_s).
static func drop_step_offset(elapsed_s: float, duration_s: float = DROP_DURATION_S, drop_px: float = DROP_PX, reduced_motion: bool = false) -> float:
	if reduced_motion or duration_s <= 0.0 or elapsed_s < 0.0 or drop_px == 0.0:
		return 0.0
	var total_steps: int = maxi(1, step_index(duration_s, FPS))
	var idx: int = step_index(elapsed_s, FPS)
	if idx >= total_steps:
		return 0.0
	if idx == 0:
		return -drop_px
	var progress: float = float(idx) / float(total_steps)
	if progress < 0.6:
		return -drop_px * (1.0 - (progress / 0.6))
	return drop_px * DROP_OVERSHOOT_RATIO


## Quantized 3-step trading/fill highlight decay alpha in [0.0, 1.0].
## For default duration (0.25s = 3 drawings): 1.0 -> 2/3 -> 1/3 -> 0.0.
## Returns 0.0 when reduced_motion is true or outside [0, duration_s).
static func flash_alpha(elapsed_s: float, duration_s: float = FLASH_DURATION_S, reduced_motion: bool = false) -> float:
	if reduced_motion or duration_s <= 0.0 or elapsed_s < 0.0:
		return 0.0
	var total_steps: int = maxi(1, step_index(duration_s, FPS))
	var idx: int = step_index(elapsed_s, FPS)
	if idx >= total_steps:
		return 0.0
	return float(total_steps - idx) / float(total_steps)


## Normalized stepped periodic phase in [0.0, 1.0) over `period_drawings` whole drawings.
static func pulse_phase(drawing_idx: int, period_drawings: int = PULSE_PERIOD_DRAWINGS) -> float:
	if period_drawings <= 0:
		return 0.0
	return float(posmod(drawing_idx, period_drawings)) / float(period_drawings)
