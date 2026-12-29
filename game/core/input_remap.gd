class_name InputRemap
extends RefCounted
## Rebinding of the m0_* actions (#37), as plain data plus one InputMap writer.
##
## A binding set is {action: {"joy": [button_index, ...], "key": [physical_keycode, ...]}}.
## Only joypad BUTTONS and keys are remappable; stick/axis events on an action
## are left exactly as project.godot defines them. The pure functions here
## (rebind, defaults) never touch InputMap, so they test without global state;
## apply() is the one place that writes it.
##
## Reserved inputs cannot be bound: View (opens the settings screen and cancels
## a rebind), F1 (the keyboard way into settings) and Escape (cancels a rebind).
## That keeps the settings screen reachable whatever the player does.

const SLOT_JOY: String = "joy"
const SLOT_KEY: String = "key"
const RESERVED_JOY: Array[int] = [JOY_BUTTON_BACK]
const RESERVED_KEYS: Array[int] = [KEY_ESCAPE, KEY_F1]

enum InputMode { GAMEPAD, KEYBOARD_MOUSE }

## Active input device mode for dynamic HUD/modal glyph switching (#275).
## Defaults to GAMEPAD so headless tests and screenshot baselines stay stable.
static var active_mode: int = InputMode.GAMEPAD

const MOUSE_MOVE_SWITCH_PX: float = 6.0
const JOY_AXIS_SWITCH_DEADZONE: float = 0.35

const KEY_SHORT_NAMES: Dictionary = {
	KEY_ESCAPE: "Esc",
	KEY_SPACE: "Space",
	KEY_ENTER: "Enter",
	KEY_KP_ENTER: "Enter",
	KEY_BACKSPACE: "Bksp",
	KEY_BRACKETLEFT: "[",
	KEY_BRACKETRIGHT: "]",
	KEY_COMMA: ",",
	KEY_PERIOD: ".",
	KEY_UP: "↑",
	KEY_DOWN: "↓",
	KEY_LEFT: "←",
	KEY_RIGHT: "→",
}

## Action fired by View / F1 to open the settings screen. Not remappable.
const ACT_SETTINGS: String = "m0_settings"

const STICK_PRESS: float = 0.55
const STICK_RELEASE: float = 0.25

const JOY_NAMES: Dictionary = {
	0: "A", 1: "B", 2: "X", 3: "Y", 4: "View", 5: "Guide", 6: "Start",
	7: "L3", 8: "R3", 9: "LB", 10: "RB", 11: "D-up", 12: "D-down", 13: "D-left", 14: "D-right",
	16: "Paddle 1", 17: "Paddle 2", 18: "Paddle 3", 19: "Paddle 4", 20: "Touchpad",
}

const AXIS_NAMES: Dictionary = {
	JOY_AXIS_TRIGGER_LEFT: ["LT", "LT"],
	JOY_AXIS_TRIGGER_RIGHT: ["RT", "RT"],
	JOY_AXIS_RIGHT_X: ["R-Stick L", "R-Stick R"],
	JOY_AXIS_RIGHT_Y: ["R-Stick U", "R-Stick D"],
	JOY_AXIS_LEFT_X: ["L-Stick L", "L-Stick R"],
	JOY_AXIS_LEFT_Y: ["L-Stick U", "L-Stick D"],
}

static var _defaults: Dictionary = {}


## Observes a live input event and updates `active_mode`. Returns true when the mode changed.
static func note_event(event: InputEvent) -> bool:
	if event == null:
		return false
	var next_mode: int = active_mode
	if event is InputEventKey:
		var kev := event as InputEventKey
		if kev.pressed and not kev.echo:
			next_mode = InputMode.KEYBOARD_MOUSE
	elif event is InputEventMouseButton:
		if (event as InputEventMouseButton).pressed:
			next_mode = InputMode.KEYBOARD_MOUSE
	elif event is InputEventMouseMotion:
		if (event as InputEventMouseMotion).relative.length() > MOUSE_MOVE_SWITCH_PX:
			next_mode = InputMode.KEYBOARD_MOUSE
	elif event is InputEventJoypadButton:
		if (event as InputEventJoypadButton).pressed:
			next_mode = InputMode.GAMEPAD
	elif event is InputEventJoypadMotion:
		if absf((event as InputEventJoypadMotion).axis_value) > JOY_AXIS_SWITCH_DEADZONE:
			next_mode = InputMode.GAMEPAD
	if next_mode == active_mode:
		return false
	active_mode = next_mode
	return true


static func short_key_label(code: int) -> String:
	if KEY_SHORT_NAMES.has(code):
		return str(KEY_SHORT_NAMES[code])
	var name: String = OS.get_keycode_string(code)
	return name if name != "" else "Key%d" % code


## Live bound prompt glyph/label for `action` on the active (or specified) device mode.
static func prompt_label(action: String, mode: int = -1) -> String:
	var m: int = active_mode if mode < 0 else mode
	if m == InputMode.KEYBOARD_MOUSE:
		if action == "dpad":
			return Loc.t("HUD_KEY_ARROWS")
		if action == M0Loop.ACT_LOCALE:
			return Loc.t("HUD_KEY_ALT_L")
		if action == ACT_SETTINGS:
			return short_key_label(KEY_ESCAPE)
		if action == "commodity":
			return "%s/%s" % [prompt_label(M0Loop.ACT_COMMODITY_PREV, m), prompt_label(M0Loop.ACT_COMMODITY_NEXT, m)]
		if InputMap.has_action(action):
			for ev in InputMap.action_get_events(action):
				if ev is InputEventKey:
					return short_key_label(_key_code(ev as InputEventKey))
		return "-"
	if action == "dpad":
		return Loc.t("HUD_PAD_DPAD")
	if action == ACT_SETTINGS:
		return Loc.t("HUD_PAD_VIEW")
	if action == "commodity":
		return Loc.t("HUD_PAD_RSTICK")
	if InputMap.has_action(action):
		for ev in InputMap.action_get_events(action):
			if ev is InputEventJoypadButton:
				var btn_idx: int = int((ev as InputEventJoypadButton).button_index)
				if btn_idx == JOY_BUTTON_LEFT_SHOULDER:
					return Loc.t("HUD_PAD_LB")
				if btn_idx == JOY_BUTTON_RIGHT_SHOULDER:
					return Loc.t("HUD_PAD_RB")
				return code_label(SLOT_JOY, btn_idx)
		var axes: PackedStringArray = axis_labels(action)
		if not axes.is_empty():
			return axes[0]
	return "-"


static func actions() -> Array[String]:
	return M0Loop.ALL_ACTIONS


## The shipped bindings (read from the InputMap the first time, before any rebind).
static func defaults() -> Dictionary:
	if _defaults.is_empty():
		_defaults = capture()
	return _defaults.duplicate(true)


## Reads the live InputMap into a binding set.
static func capture() -> Dictionary:
	var out: Dictionary = {}
	for a in actions():
		var joy: Array = []
		var key: Array = []
		if InputMap.has_action(a):
			for ev in InputMap.action_get_events(a):
				if ev is InputEventJoypadButton:
					joy.append(int(ev.button_index))
				elif ev is InputEventKey:
					key.append(_key_code(ev))
		out[a] = {SLOT_JOY: joy, SLOT_KEY: key}
	return out


static func key_code_of(ev: InputEventKey) -> int:
	return _key_code(ev)


static func _key_code(ev: InputEventKey) -> int:
	return int(ev.physical_keycode) if int(ev.physical_keycode) != 0 else int(ev.keycode)


## Writes a binding set into the InputMap (buttons and keys only; axes untouched).
## Unknown actions and malformed entries are ignored, so a hand-edited or old
## settings file can never break input.
static func apply(bindings: Dictionary) -> void:
	for a in actions():
		if not InputMap.has_action(a) or not bindings.has(a) or not (bindings[a] is Dictionary):
			continue
		var entry: Dictionary = bindings[a]
		for ev in InputMap.action_get_events(a):
			if ev is InputEventJoypadButton or ev is InputEventKey:
				InputMap.action_erase_event(a, ev)
		for code in _ints(entry.get(SLOT_JOY, [])):
			var jb := InputEventJoypadButton.new()
			jb.button_index = code
			InputMap.action_add_event(a, jb)
		for code in _ints(entry.get(SLOT_KEY, [])):
			var k := InputEventKey.new()
			k.physical_keycode = code
			InputMap.action_add_event(a, k)


## Hysteresis step for one stick action on a joypad motion event.
## Returns "pressed" on the rising edge past STICK_PRESS, "released" when
## returning below STICK_RELEASE (clearing `held[action]`), or "" otherwise.
static func step_stick_action(event: InputEventJoypadMotion, action: String, held: Dictionary, use_axis_release: bool = false) -> String:
	if event.is_action_pressed(action) and absf(event.axis_value) >= STICK_PRESS:
		if not bool(held.get(action, false)):
			held[action] = true
			return "pressed"
		return ""
	if event.is_action(action):
		var mag: float = absf(event.axis_value) if use_axis_release else event.get_action_strength(action)
		if mag < STICK_RELEASE:
			held[action] = false
			return "released"
	return ""


static func _ints(v) -> Array:
	var out: Array = []
	if v is Array:
		for x in v:
			if x is int or x is float:
				out.append(int(x))
	return out


## A binding set cleaned for storage / use: known actions only, ints only,
## leaked reserved codes stripped from non-settings actions (preserving any
## shipped default such as Escape on m0_cancel), and missing actions filled
## from the defaults.
static func sanitize(raw) -> Dictionary:
	var out: Dictionary = defaults()
	if raw is Dictionary:
		for a in actions():
			if raw.has(a) and raw[a] is Dictionary:
				var def_entry: Dictionary = out[a]
				out[a] = {
					SLOT_JOY: _strip_leaked_reserved(SLOT_JOY, _ints(raw[a].get(SLOT_JOY, [])), def_entry.get(SLOT_JOY, [])),
					SLOT_KEY: _strip_leaked_reserved(SLOT_KEY, _ints(raw[a].get(SLOT_KEY, [])), def_entry.get(SLOT_KEY, [])),
				}
	return out


static func _is_reserved_code(slot: String, code: int) -> bool:
	return RESERVED_JOY.has(code) if slot == SLOT_JOY else RESERVED_KEYS.has(code)


static func _strip_leaked_reserved(slot: String, codes: Array, shipped: Array) -> Array:
	var out: Array = []
	for c in codes:
		var code: int = int(c)
		if _is_reserved_code(slot, code) and not shipped.has(code):
			continue
		out.append(code)
	return out


static func is_reserved(event: InputEvent) -> bool:
	if event is InputEventJoypadButton:
		return RESERVED_JOY.has(int(event.button_index))
	if event is InputEventKey:
		return RESERVED_KEYS.has(_key_code(event))
	return false


## Slot and code of a capturable event, or {} for anything else.
static func slot_of(event: InputEvent) -> Dictionary:
	if event is InputEventJoypadButton:
		return {"slot": SLOT_JOY, "code": int(event.button_index)}
	if event is InputEventKey:
		return {"slot": SLOT_KEY, "code": _key_code(event)}
	return {}


## Binds `event` to `action`. Returns {"ok", "bindings", "message": [key, args...],
## "swapped_with"}. `bindings` is a new set; the input is not modified.
##
## Conflict handling is a swap: if another action already uses that button/key,
## it takes the input the rebound action just gave up, so nothing is silently
## unbound. When the rebound action had nothing in that slot to give (so the
## other action would be left bare), the rebind is refused with a message.
static func rebind(bindings: Dictionary, action: String, event: InputEvent) -> Dictionary:
	var b: Dictionary = bindings.duplicate(true)
	var fail := func(msg: Array) -> Dictionary:
		return {"ok": false, "bindings": bindings, "message": msg, "swapped_with": ""}
	var s: Dictionary = slot_of(event)
	if s.is_empty() or not b.has(action):
		return fail.call(["SET_MSG_UNSUPPORTED"])
	if is_reserved(event):
		return fail.call(["SET_MSG_RESERVED", describe(event)])
	var slot: String = s["slot"]
	var code: int = s["code"]
	var mine: Array = b[action][slot]
	if mine.has(code):
		return {"ok": true, "bindings": b, "message": ["SET_MSG_UNCHANGED", describe(event)], "swapped_with": ""}
	var other: String = ""
	for a in actions():
		if a != action and b.has(a) and b[a][slot].has(code):
			other = a
			break
	if other != "":
		var give: Array = []
		for m in mine:
			if not _is_reserved_code(slot, int(m)):
				give.append(m)
		if give.is_empty():
			return fail.call(["SET_MSG_REFUSED", describe(event), action_label(other)])
		var theirs: Array = b[other][slot].duplicate()
		theirs.erase(code)
		for m in give:
			if not theirs.has(m):
				theirs.append(m)
		b[other][slot] = theirs
	b[action][slot] = [code]
	if other != "":
		return {"ok": true, "bindings": b, "message": ["SET_MSG_SWAPPED", describe(event), action_label(other)], "swapped_with": other}
	return {"ok": true, "bindings": b, "message": ["SET_MSG_BOUND", action_label(action), describe(event)], "swapped_with": ""}


static func describe(event: InputEvent) -> String:
	if event is InputEventJoypadMotion:
		return axis_label(int(event.axis), float(event.axis_value))
	var s: Dictionary = slot_of(event)
	if s.is_empty():
		return "?"
	return code_label(s["slot"], s["code"])


static func axis_label(axis: int, axis_value: float) -> String:
	var pair: Array = AXIS_NAMES.get(axis, [])
	if pair.size() == 2:
		return str(pair[0] if axis_value < 0.0 else pair[1])
	return "Axis%d%s" % [axis, "-" if axis_value < 0.0 else "+"]  # i18n-ok: hardware axis fallback


static func axis_labels(action: String) -> PackedStringArray:
	var out: PackedStringArray = []
	if action == "" or not InputMap.has_action(action):
		return out
	for ev in InputMap.action_get_events(action):
		if ev is InputEventJoypadMotion:
			var label: String = axis_label(int(ev.axis), float(ev.axis_value))
			if not out.has(label):
				out.append(label)
	return out


static func code_label(slot: String, code: int) -> String:
	if slot == SLOT_JOY:
		return str(JOY_NAMES.get(code, "Btn%d" % code))
	var name: String = OS.get_keycode_string(code)
	return name if name != "" else "Key%d" % code


## "m0_tab_prev" -> its translated name.
static func action_label(action: String) -> String:
	return Loc.t("SET_ACT_" + action.trim_prefix("m0_").to_upper())


## Compact "Pad: LB  Key: Q" text for a row. When `action` has no joypad buttons
## bound, falls back to its live InputMap axis labels (LT, RT, R-Stick, ...).
static func binding_text(entry: Dictionary, action: String = "") -> String:
	var joy: PackedStringArray = []
	for c in entry.get(SLOT_JOY, []):
		joy.append(code_label(SLOT_JOY, int(c)))
	if joy.is_empty() and action != "":
		joy = axis_labels(action)
	var key: PackedStringArray = []
	for c in entry.get(SLOT_KEY, []):
		key.append(code_label(SLOT_KEY, int(c)))
	return "%s %s  %s %s" % [Loc.t("SET_PAD"), "/".join(joy) if not joy.is_empty() else "-", Loc.t("SET_KEY"), "/".join(key) if not key.is_empty() else "-"]
