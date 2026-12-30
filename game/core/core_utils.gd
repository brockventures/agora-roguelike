class_name CoreUtils
extends RefCounted
## Shared numeric/validation helpers for core simulation models.


## Returns v as an int if it is an int or finite float, otherwise fallback.
static func int_or(v: Variant, fallback: int = 0) -> int:
	if typeof(v) == TYPE_INT:
		return v
	if typeof(v) == TYPE_FLOAT and is_finite(v):
		return int(v)
	return fallback


## JSON numbers arrive as floats: a whole-valued finite float counts as an int.
static func is_int(v: Variant) -> bool:
	if typeof(v) == TYPE_INT:
		return true
	return typeof(v) == TYPE_FLOAT and is_finite(v) and v == floorf(v)


## Normalizes an identifier to trimmed uppercase with spaces replaced by underscores.
static func norm_id(raw: String) -> String:
	return raw.strip_edges().to_upper().replace(" ", "_")


## Safely validates and parses numeric float values, returning null on invalid input.
## Mirrors Python's try: float(x) except (TypeError, ValueError).
static func to_valid_float(v: Variant) -> Variant:
	if typeof(v) == TYPE_FLOAT or typeof(v) == TYPE_INT:
		return float(v)
	if typeof(v) == TYPE_STRING:
		var s := str(v).strip_edges()
		if s.is_valid_float():
			return float(s)
	return null


## Python round-half-to-even (banker's rounding) to 4 decimal places matching Python round(x, 4).
## Uses Dekker's TwoProduct to decide half-integer ties on the exact product x * 10000.0 without floating-point error.
static func py_round4(x: float) -> float:
	var s := x * 10000.0
	var c := 134217729.0 * x
	var xh := c - (c - x)
	var xl := x - xh
	var c2 := 134217729.0 * 10000.0
	var yh := c2 - (c2 - 10000.0)
	var yl := 10000.0 - yh
	var e := ((xh * yh - s) + xh * yl + xl * yh) + xl * yl
	var fl := floorf(s)
	var k: float
	if s - fl == 0.5:
		k = fl + 1.0 if e > 0.0 else (fl if e < 0.0 else (fl if fmod(fl, 2.0) == 0.0 else fl + 1.0))
	else:
		k = fl if s - fl < 0.5 else fl + 1.0
	return k / 10000.0


## Loads a JSON object from path; returns {} if missing, unreadable, malformed, or not a Dictionary.
static func load_json_dict(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var raw: String = f.get_as_text()
	if raw.is_empty():
		return {}
	var parser := JSON.new()
	if parser.parse(raw) != OK:
		return {}
	return parser.data if parser.data is Dictionary else {}
