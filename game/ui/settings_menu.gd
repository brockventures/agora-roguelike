class_name SettingsMenu
extends RefCounted
## The settings screen (#37): text size, colors, language, CRT, alert volume and
## alert mute (#104), reduced motion (#124), and one row per m0_*
## action for rebinding, plus reset and close. A pure model: Main owns the node
## that draws text() and routes events to handle_event().
##
## Fully gamepad-driven, and deliberately NOT through the m0_* actions (which the
## player can rebind): navigation uses Godot's built-in ui_* actions (D-pad, left
## stick, A, B) so no binding the player picks can lock them out of this screen.
##   Up / Down   move          Left / Right  change a value
##   A           change / rebind the row    B / View  close (View also cancels a rebind)
## On an action row, A starts listening: the next joypad button or key becomes the
## binding. A conflict swaps the two actions (see InputRemap.rebind).

signal closed

enum Row { SCALE, PALETTE, LANGUAGE, CRT, ALERT_VOLUME, ALERT_MUTE, REDUCED_MOTION, TUTORIAL, ACTION, RESET, CLOSE }

const STICK_PRESS: float = InputRemap.STICK_PRESS
const STICK_RELEASE: float = InputRemap.STICK_RELEASE

var settings: AccessibilitySettings = null
var audio: TactileAudio = null
var is_open: bool = false
var cursor: int = 0
## Action waiting for its new input, or "" when not listening.
var listening_action: String = ""
## Last result line as [translation key, args...]; shown under the list.
var message: Array = []
## The live first-hour tutorial model, set by Main (#36). Null in a bare menu, which then
## builds a throwaway one over `settings` so the row works the same (the model only reads).
var onboarding: Onboarding = null
## Translation key of the close row. The title screen sets SET_CLOSE_TITLE ("Back to title").
var close_key: String = "SET_CLOSE"
var _reset_confirm_pending: bool = false
var _held: Dictionary = {}


func _init(p_settings: AccessibilitySettings = null) -> void:
	ensure_ui_joypad_bindings()
	settings = p_settings if p_settings != null else AccessibilitySettings.new()


## Godot 4's built-in ui_accept / ui_cancel actions ship with keyboard keys only (Enter/Space/Esc)
## and no joypad face buttons. Ensure A (button 0) and B (button 1) are registered on them so
## menu and modal screens work out of the box on Steam Deck and gamepads.
static func ensure_ui_joypad_bindings() -> void:
	_ensure_joy_button("ui_accept", JOY_BUTTON_A)
	_ensure_joy_button("ui_cancel", JOY_BUTTON_B)


static func _ensure_joy_button(action: String, btn_index: int) -> void:
	if not InputMap.has_action(action):
		return
	for ev in InputMap.action_get_events(action):
		if ev is InputEventJoypadButton and int(ev.button_index) == btn_index:
			return
	var jb := InputEventJoypadButton.new()
	jb.button_index = btn_index
	InputMap.action_add_event(action, jb)


func open() -> void:
	ensure_ui_joypad_bindings()
	var was_open: bool = is_open
	is_open = true
	cursor = 0
	listening_action = ""
	message = []
	_reset_confirm_pending = false
	_held.clear()
	if not was_open:
		_play_sfx(TactileAudio.MODAL_OPEN)


func close() -> void:
	if is_open:
		is_open = false
		listening_action = ""
		_reset_confirm_pending = false
		_play_sfx(TactileAudio.MODAL_CLOSE)
		closed.emit()


func _play_sfx(sound_id: String) -> void:
	if audio != null:
		audio.play_sfx(sound_id)


## One entry per selectable row: {"kind": Row, "action": String}.
func rows() -> Array:
	var out: Array = [{"kind": Row.SCALE}, {"kind": Row.PALETTE}, {"kind": Row.LANGUAGE}, {"kind": Row.CRT}, {"kind": Row.ALERT_VOLUME}, {"kind": Row.ALERT_MUTE}, {"kind": Row.REDUCED_MOTION}, {"kind": Row.TUTORIAL}]
	for a in InputRemap.actions():
		out.append({"kind": Row.ACTION, "action": a})
	out.append({"kind": Row.RESET})
	out.append({"kind": Row.CLOSE})
	return out


func move(dir: int) -> void:
	var n: int = rows().size()
	cursor = (cursor + dir + n) % n
	_clear_reset_confirm()
	_play_sfx(TactileAudio.NAV_TICK)


## Jumps between Preferences (0), Controls (first Row.ACTION), and Footer (Row.RESET).
func switch_section(dir: int) -> void:
	var all: Array = rows()
	var ctrl_start: int = -1
	var foot_start: int = -1
	for i in all.size():
		var k: int = int(all[i]["kind"])
		if ctrl_start < 0 and k == Row.ACTION:
			ctrl_start = i
		elif foot_start < 0 and k == Row.RESET:
			foot_start = i
	var anchors: Array[int] = [0]
	if ctrl_start >= 0:
		anchors.append(ctrl_start)
	if foot_start >= 0:
		anchors.append(foot_start)
	if anchors.size() < 2:
		return
	var sec: int = 0
	for s in anchors.size():
		if cursor >= anchors[s]:
			sec = s
	var next_sec: int = (sec + dir + anchors.size()) % anchors.size()
	cursor = anchors[next_sec]
	_clear_reset_confirm()
	_play_sfx(TactileAudio.NAV_TICK)


func _clear_reset_confirm() -> void:
	if _reset_confirm_pending:
		_reset_confirm_pending = false
		if not message.is_empty() and str(message[0]) == "SET_MSG_RESET_CONFIRM":
			message = []


## Row text: "> label   value" for the cursor row.
func row_text(i: int, row: Dictionary) -> String:
	var mark: String = ">" if i == cursor else " "
	match int(row["kind"]):
		Row.SCALE:
			return tr_row(mark, "SET_TEXT_SIZE", "< %d%% >" % int(round(settings.text_scale * 100.0)))
		Row.PALETTE:
			return tr_row(mark, "SET_PALETTE", "< %s >" % Palette.label(settings.palette))
		Row.LANGUAGE:
			return tr_row(mark, "SET_LANGUAGE", "< %s >" % Loc.locale_label())
		Row.CRT:
			return tr_row(mark, "SET_CRT", "< %s >" % Loc.t("SET_ON" if settings.crt_filter else "SET_OFF"))
		Row.ALERT_VOLUME:
			return tr_row(mark, "SET_ALERT_VOLUME", "< %d%% >" % int(round(settings.alert_volume * 100.0)))
		Row.ALERT_MUTE:
			return tr_row(mark, "SET_ALERT_MUTE", "< %s >" % Loc.t("SET_ON" if settings.alert_mute else "SET_OFF"))
		Row.REDUCED_MOTION:
			return tr_row(mark, "SET_REDUCED_MOTION", "< %s >" % Loc.t("SET_ON" if settings.reduced_motion else "SET_OFF"))
		Row.TUTORIAL:
			return tr_row(mark, "SET_TUTORIAL", "< %s >" % Loc.t("SET_ON" if settings.tutorial_enabled else "SET_OFF"))
		Row.ACTION:
			var a: String = str(row["action"])
			var value: String = Loc.t("SET_LISTENING") if a == listening_action else InputRemap.binding_text(settings.bindings.get(a, {}), a)
			return "%s %s   %s" % [mark, InputRemap.action_label(a), value]
		Row.RESET:
			return "%s %s" % [mark, Loc.t("SET_RESET")]
	return "%s %s" % [mark, Loc.t(close_key)]


func tr_row(mark: String, key: String, value: String) -> String:
	return "%s %s   %s" % [mark, Loc.t(key), value]


## Index of the first row text() shows for `max_rows`.
func first_visible(max_rows: int = 99) -> int:
	var n: int = rows().size()
	var shown: int = clampi(max_rows, 3, n)
	return clampi(cursor - shown / 2, 0, n - shown)


## The screen text. Only `max_rows` rows are shown, scrolled so the cursor stays
## in view (larger text scales leave room for fewer rows).
func text(max_rows: int = 99) -> String:
	var all: Array = rows()
	var n: int = all.size()
	var shown: int = clampi(max_rows, 3, n)
	var first: int = first_visible(max_rows)
	var out: PackedStringArray = [Loc.t("SET_TITLE"), ""]
	for i in range(first, first + shown):
		out.append(row_text(i, all[i]))
	out.append("")
	out.append(footer_text())
	if shown < n:
		out.append(Loc.t("SET_SCROLL") % [cursor + 1, n])
	return "\n".join(out)


## The one line under the list: the listen prompt while rebinding, else the last result
## (message), else the control hint. text() ends with it; the view draws it on its own.
func footer_text() -> String:
	var kb: bool = InputRemap.active_mode == InputRemap.InputMode.KEYBOARD_MOUSE
	if listening_action != "":
		return Loc.t("SET_LISTEN_HINT_KB" if kb else "SET_LISTEN_HINT")
	if not message.is_empty():
		return Loc.t(str(message[0])) % message.slice(1)
	var all: Array = rows()
	if cursor >= 0 and cursor < all.size() and int(all[cursor]["kind"]) == Row.ACTION:
		return Loc.t("SET_HINT_BINDING_KB" if kb else "SET_HINT_BINDING")
	return Loc.t("SET_HINT_KB" if kb else "SET_HINT")


## One row as the view draws it: {"label", "kind" (slider|choice|toggle|binding|button),
## "value", "fraction" (sliders, 0..1), "on" (toggles), "cursor", "section" (prefs|controls|footer)}.
func row_parts(i: int) -> Dictionary:
	var row: Dictionary = rows()[i]
	var kind: int = int(row["kind"])
	var out: Dictionary = {"label": "", "kind": "button", "value": "", "fraction": 0.0, "on": false, "cursor": i == cursor, "section": "footer"}
	match kind:
		Row.SCALE:
			out["label"] = Loc.t("SET_TEXT_SIZE")
			out["kind"] = "choice"
			out["value"] = "%d%%" % int(round(settings.text_scale * 100.0))
		Row.PALETTE:
			out["label"] = Loc.t("SET_PALETTE")
			out["kind"] = "choice"
			out["value"] = Palette.label(settings.palette)
		Row.LANGUAGE:
			out["label"] = Loc.t("SET_LANGUAGE")
			out["kind"] = "choice"
			out["value"] = Loc.locale_label()
		Row.CRT:
			out["label"] = Loc.t("SET_CRT")
			out["kind"] = "toggle"
			out["on"] = settings.crt_filter
		Row.ALERT_VOLUME:
			out["label"] = Loc.t("SET_ALERT_VOLUME")
			out["kind"] = "slider"
			out["value"] = "%d%%" % int(round(settings.alert_volume * 100.0))
			out["fraction"] = clampf(settings.alert_volume, 0.0, 1.0)
		Row.ALERT_MUTE:
			out["label"] = Loc.t("SET_ALERT_MUTE")
			out["kind"] = "toggle"
			out["on"] = settings.alert_mute
		Row.REDUCED_MOTION:
			out["label"] = Loc.t("SET_REDUCED_MOTION")
			out["kind"] = "toggle"
			out["on"] = settings.reduced_motion
		Row.TUTORIAL:
			out["label"] = Loc.t("SET_TUTORIAL")
			out["kind"] = "toggle"
			out["on"] = settings.tutorial_enabled
		Row.ACTION:
			var a: String = str(row["action"])
			out["label"] = InputRemap.action_label(a)
			out["kind"] = "binding"
			out["value"] = Loc.t("SET_LISTENING") if a == listening_action else InputRemap.binding_text(settings.bindings.get(a, {}), a)
			out["section"] = "controls"
		Row.RESET:
			out["label"] = Loc.t("SET_RESET")
		_:
			out["label"] = Loc.t(close_key)
	if out["kind"] == "toggle":
		out["value"] = Loc.t("SET_ON" if bool(out["on"]) else "SET_OFF")
	if int(kind) <= Row.TUTORIAL:
		out["section"] = "prefs"
	return out


## Routes one input event. Returns true when the screen consumed it (always,
## while it is open, so nothing leaks to the game behind it).
func handle_event(event: InputEvent) -> bool:
	if not is_open:
		return false
	if listening_action != "":
		_listen(event)
		return true
	if event is InputEventJoypadMotion:
		_stick(event)
		return true
	if event.is_action_pressed(InputRemap.ACT_SETTINGS) and not event.is_echo():
		close()
		return true
	if not event.is_pressed():
		return true
	if event.is_action_pressed("ui_up", true):
		move(-1)
	elif event.is_action_pressed("ui_down", true):
		move(1)
	elif event.is_action_pressed("ui_left", true):
		_change(-1)
	elif event.is_action_pressed("ui_right", true):
		_change(1)
	elif _is_section_prev(event):
		switch_section(-1)
	elif _is_section_next(event):
		switch_section(1)
	elif _is_accept(event):
		_activate()
	elif _is_cancel(event):
		close()
	elif event.is_action_pressed(M0Loop.ACT_UP, true):
		move(-1)
	elif event.is_action_pressed(M0Loop.ACT_DOWN, true):
		move(1)
	elif event.is_action_pressed(M0Loop.ACT_LEFT, true):
		_change(-1)
	elif event.is_action_pressed(M0Loop.ACT_RIGHT, true):
		_change(1)
	return true


static func _is_section_prev(event: InputEvent) -> bool:
	if event.is_echo():
		return false
	if event.is_action_pressed(M0Loop.ACT_TAB_PREV):
		return true
	return event is InputEventJoypadButton and event.pressed and int(event.button_index) == JOY_BUTTON_LEFT_SHOULDER


static func _is_section_next(event: InputEvent) -> bool:
	if event.is_echo():
		return false
	if event.is_action_pressed(M0Loop.ACT_TAB_NEXT):
		return true
	return event is InputEventJoypadButton and event.pressed and int(event.button_index) == JOY_BUTTON_RIGHT_SHOULDER


static func _is_accept(event: InputEvent) -> bool:
	if event.is_echo():
		return false
	if event.is_action_pressed("ui_accept") or event.is_action_pressed(M0Loop.ACT_SUBMIT):
		return true
	return event is InputEventJoypadButton and event.pressed and int(event.button_index) == JOY_BUTTON_A


static func _is_cancel(event: InputEvent) -> bool:
	if event.is_echo():
		return false
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed(M0Loop.ACT_CANCEL):
		return true
	return event is InputEventJoypadButton and event.pressed and int(event.button_index) == JOY_BUTTON_B


## A held stick steps once per push with hysteresis.
func _stick(event: InputEventJoypadMotion) -> void:
	for a in ["ui_up", "ui_down", "ui_left", "ui_right"]:
		if InputRemap.step_stick_action(event, a, _held) == "pressed":
			match a:
				"ui_up": move(-1)
				"ui_down": move(1)
				"ui_left": _change(-1)
				"ui_right": _change(1)


func _change(dir: int) -> void:
	var row: Dictionary = rows()[cursor]
	match int(row["kind"]):
		Row.SCALE:
			settings.step_text_scale(dir)
		Row.PALETTE:
			settings.step_palette(dir)
		Row.LANGUAGE:
			settings.step_locale(dir)
		Row.CRT:
			settings.set_crt_filter(not settings.crt_filter)
		Row.ALERT_VOLUME:
			settings.step_alert_volume(dir)
		Row.ALERT_MUTE:
			settings.set_alert_mute(not settings.alert_mute)
		Row.REDUCED_MOTION:
			settings.set_reduced_motion(not settings.reduced_motion)
		Row.TUTORIAL:
			set_tutorial(not settings.tutorial_enabled)
		Row.ACTION:
			if dir < 0:
				cursor = 0
				_clear_reset_confirm()
				_play_sfx(TactileAudio.NAV_TICK)
			return
		Row.RESET:
			if dir > 0 and cursor + 1 < rows().size():
				cursor += 1
				_clear_reset_confirm()
				_play_sfx(TactileAudio.NAV_TICK)
				return
		Row.CLOSE:
			if dir < 0 and cursor - 1 >= 0:
				cursor -= 1
				_clear_reset_confirm()
				_play_sfx(TactileAudio.NAV_TICK)
				return
	_clear_reset_confirm()
	_play_sfx(TactileAudio.KEY_CLICK_DOWN)


## Sets alert volume from a normalized 0..1 slider fraction, snapped to ALERT_VOLUME_STEP.
func set_alert_volume_fraction(frac: float) -> void:
	var target: float = snappedf(clampf(frac, 0.0, 1.0), AccessibilitySettings.ALERT_VOLUME_STEP)
	if not is_equal_approx(settings.alert_volume, target):
		settings.set_alert_volume(target)
		_play_sfx(TactileAudio.KEY_CLICK_DOWN)


## The "Orientation program" row (#36, docs/design/onboarding.md section 6). OFF stops the
## tutorial; ON again clears the core beats' seen marks, which replays it. Both go through
## Onboarding.set_enabled so the live model and the saved settings never disagree.
func set_tutorial(on: bool) -> void:
	var model: Onboarding = onboarding if onboarding != null else Onboarding.new(settings)
	model.set_enabled(on)


func _activate() -> void:
	var row: Dictionary = rows()[cursor]
	match int(row["kind"]):
		Row.SCALE, Row.PALETTE, Row.LANGUAGE, Row.CRT, Row.ALERT_MUTE, Row.REDUCED_MOTION, Row.TUTORIAL:
			_change(1)
		Row.ALERT_VOLUME:
			# A past the top wraps to silence, so A alone can reach every step.
			if settings.alert_volume >= 1.0 - 0.001:
				settings.set_alert_volume(0.0)
				_play_sfx(TactileAudio.KEY_CLICK_DOWN)
			else:
				_change(1)
		Row.ACTION:
			_clear_reset_confirm()
			listening_action = str(row["action"])
			message = []
			_play_sfx(TactileAudio.KEY_CLICK_DOWN)
		Row.RESET:
			if not _reset_confirm_pending:
				_reset_confirm_pending = true
				message = ["SET_MSG_RESET_CONFIRM"]
				_play_sfx(TactileAudio.NAV_TICK)
			else:
				_reset_confirm_pending = false
				settings.reset_defaults()
				message = ["SET_MSG_RESET"]
				_play_sfx(TactileAudio.KEY_CLICK_DOWN)
		Row.CLOSE:
			close()


## While listening, the next button or key press is the new binding.
func _listen(event: InputEvent) -> void:
	if not (event is InputEventJoypadButton or event is InputEventKey):
		return
	if not event.is_pressed() or event.is_echo():
		return
	var s: Dictionary = InputRemap.slot_of(event)
	# View and Escape cancel; F1 is reserved too but only refused, below.
	if (event is InputEventJoypadButton and int(event.button_index) == JOY_BUTTON_BACK) or (event is InputEventKey and InputRemap.key_code_of(event) == KEY_ESCAPE):
		listening_action = ""
		message = ["SET_MSG_CANCELLED"]
		_play_sfx(TactileAudio.KEY_CLICK_DOWN)
		return
	var r: Dictionary = settings.rebind(listening_action, event)
	message = r["message"]
	_play_sfx(TactileAudio.KEY_CLICK_DOWN if bool(r["ok"]) else TactileAudio.NAV_BUMP)
	if bool(r["ok"]) or not s.is_empty():
		listening_action = ""
