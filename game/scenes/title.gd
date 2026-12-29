class_name TitleScreen
extends Control
## The title screen (#192 animated title screen): the approved key art drifting slowly
## behind a darkened left band, the SHORT THE SUN wordmark and a clean ligne claire menu.
## The whole screen runs under the CRT shader the game's own viewport uses (a SubViewportContainer,
## as main.tscn does), and hands off to the game through Main.launch_mode.
##
## Menu input is read here in _input, before the SubViewport sees it: up/down move the
## focus between the buttons, accept presses the focused one. While the settings overlay
## is open the SettingsMenu model takes every event (B closes it).

const KEYART_PATH: String = "res://assets/title/keyart.png"
## The CRT shader main.tscn uses. Same file, not a copy; its uniform defaults match the
## values main.tscn sets, so only `enabled` needs setting here.
const CRT_SHADER_PATH: String = "res://shaders/crt_retro.gdshader"
const MAIN_SCENE_PATH: String = "res://scenes/main.tscn"
const VIEW_SIZE: Vector2i = Vector2i(1280, 800)
## Key art drift: scale 1.00 -> DRIFT_SCALE and offset 0 -> DRIFT_OFFSET over DRIFT_SECONDS,
## then back over the same time, looping. Off under reduced motion.
const DRIFT_SECONDS: float = 40.0
const DRIFT_SCALE: float = 1.06
const DRIFT_OFFSET: Vector2 = Vector2(-24.0, -12.0)
const WORDMARK_SIZE: int = 50
const WORDMARK_OUTLINE_SIZE: int = 3
const WORDMARK_COLOR: Color = HudTheme.BONE
const WORDMARK_OUTLINE: Color = Color("1a1410")
const SUBTITLE_SIZE: int = 24
const SUBTITLE_SPACING: int = 6
const SUBTITLE_COLOR: Color = Color("4fb3a9")
const BUTTON_SIZE: Vector2 = Vector2(360.0, 56.0)
const BUTTON_FONT_SIZE: int = 22
const BUTTON_REST_FILL: Color = HudTheme.SLATE
const BUTTON_HOVER_FILL: Color = HudTheme.PAPER
const BUTTON_FOCUS_FILL: Color = HudTheme.OCHRE
const BUTTON_PRESSED_FILL: Color = HudTheme.OCHRE_DARK
const BUTTON_DISABLED_FILL_ALPHA: float = 0.65
const BUTTON_DISABLED_FONT_ALPHA: float = 0.8
const MENU_KEYS: Array[String] = ["TITLE_NEW", "TITLE_CONTINUE", "TITLE_SETTINGS", "TITLE_QUIT"]
const FOOTER_SIZE: int = 14
const FOOTER_ALPHA: float = 0.6
const SHADE_COLOR: Color = Color(0.07, 0.06, 0.05)
const SETTINGS_MODAL_W: float = 1000.0
const CRT_FLICKER_INTENSITY: float = 0.015
const CRT_FLICKER_UPDATE_INTERVAL: float = 1.0 / 30.0
## Settings rows shown at once; SettingsMenu.text() scrolls the rest with the cursor.

## How the menu leaves the title. The default is the real scene change; tests replace it.
var change_scene: Callable
## Set before the title enters the tree (tests). Created on ready outside headless runs.
var save_store: SaveStore = null
var settings: AccessibilitySettings = AccessibilitySettings.new()
var settings_menu: SettingsMenu = null
## The menu buttons in display order: New Run, Continue, Settings, Quit.
var menu_buttons: Array[Button] = []

var _view: SubViewportContainer = null
var _stage: SubViewport = null
var _page: Control = null
var _crt: ShaderMaterial = null
var _art: TextureRect = null
var _word_label: Label = null
var _sub_label: Label = null
var _foot_label: Label = null
var _continue_button: Button = null
var _settings_button: Button = null
var _dim: HudKit.Plate = null
var _settings_panel: Panel = null
var _settings_view: SettingsView = null
var _capture_label: Label = null
var kit: HudKit = HudKit.new()
var audio: TactileAudio = TactileAudio.new()
var _sfx_player: AudioStreamPlayer = null
var _button_styles: Dictionary = {}
var _drift_active: bool = false
var _drift_time: float = 0.0
var _drift_last_drawing: int = -1
var _last_text_scale: float = -1.0
var _last_locale: String = ""
var _held: Dictionary = {}
var cursor: int = 0
var _settings_change_gen: int = 0
var _settings_refresh_count: int = 0
var _flicker_time: float = 0.0
var _flicker_accum: float = 0.0


func _init() -> void:
	SettingsMenu.ensure_ui_joypad_bindings()
	change_scene = _change_to_scene


func _ready() -> void:
	build_screen()
	_focus_first()


func _process(delta: float) -> void:
	if delta <= 0.0 or SimClock.is_wake_delta(delta):
		return
	advance_drift(delta)
	if _crt == null or not settings.crt_filter or settings.reduced_motion or (settings_menu != null and settings_menu.is_open):
		return
	_flicker_accum += delta
	if _flicker_accum >= CRT_FLICKER_UPDATE_INTERVAL:
		_flicker_time = fposmod(_flicker_time + _flicker_accum, TAU)
		_flicker_accum = 0.0
		_crt.set_shader_parameter("flicker_time", _flicker_time)


## Builds the whole screen. _ready calls it; tests call it on a node that is not in the
## tree (the headless test runner has no main loop to add it to). Nothing here needs the tree.
func build_screen() -> void:
	SettingsMenu.ensure_ui_joypad_bindings()
	Loc.apply_env()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if save_store == null and DisplayServer.get_name() != "headless":
		save_store = SaveStore.new()
	if save_store != null:
		save_store.cloud = SteamService.shared()
		settings = AccessibilitySettings.load_from(save_store)
		settings.apply_all(not _locale_pinned_by_env())
	if not settings.changed.is_connected(_on_settings_changed):
		settings.changed.connect(_on_settings_changed)
	settings_menu = SettingsMenu.new(settings)
	settings_menu.close_key = "SET_CLOSE_TITLE"
	settings_menu.closed.connect(_on_settings_closed)
	_build_stage()
	_build_art()
	_build_column()
	_build_footer()
	_build_settings_panel()
	_build_audio()
	_apply_crt()
	_apply_title_scale()
	sync_audio_buses()
	_last_locale = Loc.current()
	_continue_button.disabled = not has_usable_run()
	_focus_first()
	_sync_drift()


## True when there is an autosaved run that Main would resume. Same check as
## Main.continue_saved_run(): a run slot exists and it loads cleanly.
func has_usable_run() -> bool:
	if save_store == null or not save_store.has_run():
		return false
	return bool(save_store.load_run()["ok"])


func _input(event: InputEvent) -> void:
	if settings_menu.is_open:
		if event is InputEventMouseMotion:
			return
		var prev_gen: int = _settings_change_gen
		var prev_cursor: int = settings_menu.cursor
		var prev_listening: String = settings_menu.listening_action
		var prev_msg: Array = settings_menu.message.duplicate()
		var prev_open: bool = settings_menu.is_open
		if event is InputEventMouseButton and event.is_pressed() and _settings_view != null:
			if _settings_view.handle_mouse_event(event):
				if _settings_change_gen == prev_gen and (settings_menu.cursor != prev_cursor or settings_menu.listening_action != prev_listening or settings_menu.message != prev_msg or settings_menu.is_open != prev_open):
					_refresh_settings()
				if is_inside_tree():
					get_viewport().set_input_as_handled()
				return
		var is_stick: bool = event is InputEventJoypadMotion
		if not is_stick and not event.is_pressed():
			return
		settings_menu.handle_event(event)
		if _settings_change_gen == prev_gen and (settings_menu.cursor != prev_cursor or settings_menu.listening_action != prev_listening or settings_menu.message != prev_msg or settings_menu.is_open != prev_open):
			_refresh_settings()
		if is_inside_tree():
			get_viewport().set_input_as_handled()
		return
	if event is InputEventJoypadMotion:
		_stick(event)
		if is_inside_tree():
			get_viewport().set_input_as_handled()
		return
	if not event.is_pressed() or event.is_echo():
		return
	if InputMap.has_action(InputRemap.ACT_SETTINGS) and event.is_action_pressed(InputRemap.ACT_SETTINGS):
		_on_settings_pressed()
		if is_inside_tree():
			get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("ui_down") or (InputMap.has_action(M0Loop.ACT_DOWN) and event.is_action_pressed(M0Loop.ACT_DOWN)):
		_move_focus(1)
	elif event.is_action_pressed("ui_up") or (InputMap.has_action(M0Loop.ACT_UP) and event.is_action_pressed(M0Loop.ACT_UP)):
		_move_focus(-1)
	elif SettingsMenu._is_accept(event) or (InputMap.has_action(M0Loop.ACT_SUBMIT) and event.is_action_pressed(M0Loop.ACT_SUBMIT)):
		var focused: Button = _focused_button()
		if focused == null or focused.disabled:
			return
		focused.pressed.emit()
	else:
		return
	if is_inside_tree():
		get_viewport().set_input_as_handled()


func _stick(event: InputEventJoypadMotion) -> void:
	for a in ["ui_up", "ui_down"]:
		if event.is_action_pressed(a) and absf(event.axis_value) >= SettingsMenu.STICK_PRESS:
			if not _held.get(a, false):
				_held[a] = true
				_move_focus(-1 if a == "ui_up" else 1)
		elif event.is_action(a) and absf(event.axis_value) < SettingsMenu.STICK_RELEASE:
			_held[a] = false


func _build_stage() -> void:
	_view = SubViewportContainer.new()
	_view.stretch = true
	_view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_crt = ShaderMaterial.new()
	_crt.shader = load(CRT_SHADER_PATH)
	_view.material = _crt
	add_child(_view)
	_stage = SubViewport.new()
	_stage.size = VIEW_SIZE
	_stage.disable_3d = true
	_stage.handle_input_locally = false
	_stage.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	_view.add_child(_stage)
	_page = Control.new()
	_page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_page.theme = HudTheme.load_theme()
	_stage.add_child(_page)


func _build_art() -> void:
	var holder := Control.new()
	holder.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	holder.clip_contents = true
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_page.add_child(holder)
	_art = TextureRect.new()
	_art.texture = load(KEYART_PATH)
	_art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_art.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_art.resized.connect(func() -> void: _art.pivot_offset = _art.size * 0.5)
	holder.add_child(_art)
	# The darkened left band behind the text: black at the left edge, clear by 45% across.
	var grad := Gradient.new()
	grad.colors = PackedColorArray([Color(SHADE_COLOR, 0.92), Color(SHADE_COLOR, 0.0)])
	grad.offsets = PackedFloat32Array([0.0, 1.0])
	var tex := GradientTexture2D.new()
	tex.gradient = grad
	tex.width = 256
	tex.height = 4
	tex.fill_from = Vector2(0.0, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	var shade := TextureRect.new()
	shade.texture = tex
	shade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	shade.stretch_mode = TextureRect.STRETCH_SCALE
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.anchor_right = 0.45
	shade.offset_right = 0.0
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.add_child(shade)


func _build_column() -> void:
	var col := VBoxContainer.new()
	col.anchor_top = 0.5
	col.anchor_bottom = 0.5
	col.anchor_right = 0.0
	col.offset_left = 80.0
	col.offset_right = 560.0
	col.offset_top = -280.0
	col.offset_bottom = 280.0
	col.grow_vertical = Control.GROW_DIRECTION_BOTH
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_theme_constant_override("separation", 6)
	_page.add_child(col)

	_word_label = Label.new()
	_word_label.text = Loc.t("TITLE_WORDMARK")
	_word_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_word_label.custom_minimum_size = Vector2(480.0, 0.0)
	_word_label.size = Vector2(480.0, 0.0)
	_word_label.add_theme_font_override("font", HudTheme.role_font(HudTheme.ROLE_DISPLAY))
	_word_label.add_theme_font_size_override("font_size", WORDMARK_SIZE)
	_word_label.add_theme_color_override("font_color", WORDMARK_COLOR)
	_word_label.add_theme_color_override("font_outline_color", WORDMARK_OUTLINE)
	_word_label.add_theme_constant_override("outline_size", WORDMARK_OUTLINE_SIZE)
	col.add_child(_word_label)

	_sub_label = Label.new()
	_sub_label.text = Loc.t("TITLE_SUBTITLE")
	_sub_label.add_theme_font_override("font", HudTheme.role_font(HudTheme.ROLE_TITLE))
	_sub_label.add_theme_font_size_override("font_size", SUBTITLE_SIZE)
	_sub_label.add_theme_color_override("font_color", SUBTITLE_COLOR)
	col.add_child(_sub_label)

	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0.0, 36.0)
	col.add_child(gap)

	var menu := VBoxContainer.new()
	menu.add_theme_constant_override("separation", 12)
	col.add_child(menu)
	_menu_button(menu, "TITLE_NEW", _on_new_pressed)
	_continue_button = _menu_button(menu, "TITLE_CONTINUE", _on_continue_pressed)
	_settings_button = _menu_button(menu, "TITLE_SETTINGS", _on_settings_pressed)
	_menu_button(menu, "TITLE_QUIT", _on_quit_pressed)


func _button_style(fill: Color, with_shadow: bool = true) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	sb.border_color = HudTheme.INK
	sb.border_width_left = HudTheme.OUTLINE_CONTROL
	sb.border_width_top = HudTheme.OUTLINE_CONTROL
	sb.border_width_right = HudTheme.OUTLINE_CONTROL
	sb.border_width_bottom = HudTheme.OUTLINE_CONTROL
	sb.corner_radius_top_left = HudTheme.RADIUS_FRAME
	sb.corner_radius_top_right = HudTheme.RADIUS_FRAME
	sb.corner_radius_bottom_right = HudTheme.RADIUS_FRAME
	sb.corner_radius_bottom_left = HudTheme.RADIUS_FRAME
	sb.content_margin_left = float(HudTheme.SPACE_4)
	sb.content_margin_right = float(HudTheme.SPACE_4)
	sb.content_margin_top = float(HudTheme.SPACE_2)
	sb.content_margin_bottom = float(HudTheme.SPACE_2)
	if with_shadow:
		sb.shadow_color = HudTheme.INK
		sb.shadow_size = 0
		sb.shadow_offset = HudTheme.SHADOW_OFFSET
	return sb


func _ensure_button_styles() -> void:
	if not _button_styles.is_empty():
		return
	_button_styles = {
		"normal": _button_style(BUTTON_REST_FILL, true),
		"hover": _button_style(BUTTON_HOVER_FILL, true),
		"focus": _button_style(BUTTON_FOCUS_FILL, true),
		"pressed": _button_style(BUTTON_PRESSED_FILL, false),
		"disabled": _button_style(Color(BUTTON_REST_FILL, BUTTON_DISABLED_FILL_ALPHA), false),
	}


func _menu_button(parent: Control, key: String, handler: Callable) -> Button:
	_ensure_button_styles()
	var b := Button.new()
	b.text = Loc.t(key)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.custom_minimum_size = BUTTON_SIZE
	b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	b.focus_mode = Control.FOCUS_ALL
	b.add_theme_font_size_override("font_size", BUTTON_FONT_SIZE)
	for state in _button_styles:
		b.add_theme_stylebox_override(state, _button_styles[state])
	b.add_theme_color_override("font_color", HudTheme.BONE)
	b.add_theme_color_override("font_hover_color", HudTheme.INK)
	b.add_theme_color_override("font_focus_color", HudTheme.INK)
	b.add_theme_color_override("font_hover_focus_color", HudTheme.INK)
	b.add_theme_color_override("font_pressed_color", HudTheme.INK)
	b.add_theme_color_override("font_disabled_color", Color(HudTheme.BONE_DIM, BUTTON_DISABLED_FONT_ALPHA))
	b.pressed.connect(handler)
	parent.add_child(b)
	menu_buttons.append(b)
	return b


func _build_footer() -> void:
	_capture_label = Label.new()
	_capture_label.text = capture_text()
	_capture_label.visible = _capture_label.text != ""
	_capture_label.add_theme_font_size_override("font_size", FOOTER_SIZE)
	_capture_label.add_theme_color_override("font_color", SUBTITLE_COLOR)
	_capture_label.anchor_top = 1.0
	_capture_label.anchor_bottom = 1.0
	_capture_label.offset_left = 80.0
	_capture_label.offset_top = -102.0
	_capture_label.offset_right = 560.0
	_capture_label.offset_bottom = -58.0
	_capture_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_capture_label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	_capture_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_page.add_child(_capture_label)
	_foot_label = Label.new()
	_foot_label.text = Loc.t("TITLE_FOOTER")
	_foot_label.add_theme_font_size_override("font_size", FOOTER_SIZE)
	_foot_label.add_theme_color_override("font_color", Color(WORDMARK_COLOR, FOOTER_ALPHA))
	_foot_label.anchor_top = 1.0
	_foot_label.anchor_bottom = 1.0
	_foot_label.offset_left = 80.0
	_foot_label.offset_top = -54.0
	_foot_label.offset_right = 560.0
	_foot_label.offset_bottom = -12.0
	_foot_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_foot_label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	_foot_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_page.add_child(_foot_label)


## Regulatory Capture readout for the title screen; "" before any rescue or consultant is on file.
func capture_text() -> String:
	if save_store == null:
		return ""
	var p: MetaProfile = save_store.load_profile()
	if p == null or (p.rescues_completed <= 0 and p.consultants.is_empty() and p.skeletons <= 0):
		return ""
	return Loc.t("TITLE_CAPTURE") % [Commission.capture_pct(p), p.consultants.size(), Commission.ids().size()]


func _build_settings_panel() -> void:
	_dim = HudKit.Plate.new()
	_dim.name = "SettingsDim"
	_dim.fill = Color(HudTheme.INK.r, HudTheme.INK.g, HudTheme.INK.b, 0.55)
	_dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_dim.visible = false
	_page.add_child(_dim)
	_settings_panel = Panel.new()
	HudTheme.style_panel(_settings_panel, "ModalPanel")
	_settings_panel.visible = false
	_page.add_child(_settings_panel)
	_settings_view = SettingsView.new()
	_settings_panel.add_child(_settings_view)
	_settings_view.setup(settings_menu, kit, Vector2(SETTINGS_MODAL_W, HudLayout.MODAL_WIDE_RECT.size.y + 60.0))
	_last_text_scale = settings.text_scale
	kit.apply_scale(settings.text_scale)
	_layout_settings_panel()


func _layout_settings_panel() -> void:
	if _settings_panel == null or _settings_view == null:
		return
	var w: float = SETTINGS_MODAL_W
	_settings_view.size = Vector2(w, _settings_view.size.y)
	var h_total: float = maxf(HudLayout.MODAL_WIDE_RECT.size.y + 60.0, _settings_view.required_height())
	_settings_view.size = Vector2(w, h_total)
	_settings_panel.size = Vector2(w, h_total)
	_settings_panel.position = Vector2((float(VIEW_SIZE.x) - w) * 0.5, maxf(40.0, (float(VIEW_SIZE.y) - h_total) * 0.5))


func _apply_title_text() -> void:
	if _word_label != null:
		_word_label.text = Loc.t("TITLE_WORDMARK")
	if _sub_label != null:
		_sub_label.text = Loc.t("TITLE_SUBTITLE")
	for i in mini(menu_buttons.size(), MENU_KEYS.size()):
		menu_buttons[i].text = Loc.t(MENU_KEYS[i])
	if _capture_label != null:
		_capture_label.text = capture_text()
		_capture_label.visible = _capture_label.text != ""
	if _foot_label != null:
		_foot_label.text = Loc.t("TITLE_FOOTER")


func _apply_title_scale() -> void:
	var s: float = settings.text_scale
	if _word_label != null:
		_word_label.add_theme_font_size_override("font_size", int(round(float(WORDMARK_SIZE) * s)))
	if _sub_label != null:
		_sub_label.add_theme_font_size_override("font_size", int(round(float(SUBTITLE_SIZE) * s)))
	for b in menu_buttons:
		b.add_theme_font_size_override("font_size", int(round(float(BUTTON_FONT_SIZE) * s)))
	if _capture_label != null:
		_capture_label.add_theme_font_size_override("font_size", int(round(float(FOOTER_SIZE) * s)))
	if _foot_label != null:
		_foot_label.add_theme_font_size_override("font_size", int(round(float(FOOTER_SIZE) * s)))


## Stepped 12 fps key-art drift pose at `elapsed_s` (ping-pong over 2 * DRIFT_SECONDS).
## Returns rest transform when reduced_motion is true.
func drift_transform_at(elapsed_s: float) -> Dictionary:
	if settings.reduced_motion or elapsed_s < 0.0:
		return {"scale": Vector2.ONE, "position": Vector2.ZERO, "drawing": 0}
	var drawing: int = HudMotion.step_index(elapsed_s, HudMotion.FPS)
	var q_time: float = float(drawing) * HudMotion.STEP_S
	var cycle: float = DRIFT_SECONDS * 2.0
	var phase_t: float = fposmod(q_time, cycle)
	var u: float = (phase_t / DRIFT_SECONDS) if phase_t <= DRIFT_SECONDS else (2.0 - phase_t / DRIFT_SECONDS)
	var eased: float = 0.5 - 0.5 * cos(PI * clampf(u, 0.0, 1.0))
	return {
		"scale": Vector2.ONE.lerp(Vector2.ONE * DRIFT_SCALE, eased),
		"position": Vector2.ZERO.lerp(DRIFT_OFFSET, eased),
		"drawing": drawing,
	}


## Advances the quantized 12 fps key-art drift clock; ignores wake-sized deltas.
func advance_drift(delta: float) -> void:
	if not _drift_active or _art == null or settings.reduced_motion:
		return
	if delta <= 0.0 or SimClock.is_wake_delta(delta):
		return
	_drift_time += delta
	_apply_drift_pose()


func _apply_drift_pose() -> void:
	if _art == null:
		return
	if settings.reduced_motion:
		if _art.scale != Vector2.ONE:
			_art.scale = Vector2.ONE
		if _art.position != Vector2.ZERO:
			_art.position = Vector2.ZERO
		_drift_last_drawing = -1
		return
	var pose: Dictionary = drift_transform_at(_drift_time)
	var drawing: int = int(pose["drawing"])
	if drawing == _drift_last_drawing:
		return
	_drift_last_drawing = drawing
	_art.scale = pose["scale"]
	_art.position = pose["position"]


func _sync_process() -> void:
	var menu_open: bool = settings_menu != null and settings_menu.is_open
	var needs_crt: bool = _crt != null and settings.crt_filter and not settings.reduced_motion and not menu_open
	set_process(needs_crt or _drift_active)


func _sync_drift() -> void:
	var should_stop: bool = settings.reduced_motion or (settings_menu != null and settings_menu.is_open)
	if should_stop:
		_drift_active = false
		_drift_last_drawing = -1
		if settings.reduced_motion:
			_drift_time = 0.0
			if _art != null:
				_art.scale = Vector2.ONE
				_art.position = Vector2.ZERO
		_sync_process()
		return
	if _art == null:
		_drift_active = false
		_sync_process()
		return
	_drift_active = true
	_apply_drift_pose()
	_sync_process()


func _apply_crt() -> void:
	var crt_on: bool = settings.crt_filter
	if _crt != null:
		_crt.set_shader_parameter("enabled", crt_on)
		_crt.set_shader_parameter("flicker_intensity", 0.0 if settings.reduced_motion else CRT_FLICKER_INTENSITY)
		if settings.reduced_motion or not crt_on:
			_flicker_time = 0.0
			_flicker_accum = 0.0
			_crt.set_shader_parameter("flicker_time", 0.0)
	_sync_process()
	if _view == null or _stage == null or _page == null:
		return
	var target_parent: Node = _stage if crt_on else self
	if _page.get_parent() != target_parent:
		if _page.get_parent() != null:
			_page.get_parent().remove_child(_page)
		target_parent.add_child(_page)
		_page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		if is_inside_tree() and (settings_menu == null or not settings_menu.is_open) and cursor >= 0 and cursor < menu_buttons.size() and not menu_buttons[cursor].disabled:
			menu_buttons[cursor].grab_focus()
	_view.material = _crt if crt_on else null
	_view.visible = crt_on
	_stage.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE if crt_on else SubViewport.UPDATE_DISABLED


func _focus_first() -> void:
	for i in menu_buttons.size():
		if not menu_buttons[i].disabled:
			cursor = i
			if is_inside_tree():
				menu_buttons[i].grab_focus()
			return


func _focused_button() -> Button:
	if is_inside_tree():
		var vp: Viewport = _stage if (settings.crt_filter and _stage != null) else get_viewport()
		if vp != null:
			var owner := vp.gui_get_focus_owner() as Button
			if owner != null and not owner.disabled:
				var idx: int = menu_buttons.find(owner)
				if idx >= 0:
					cursor = idx
				return owner
	if cursor >= 0 and cursor < menu_buttons.size() and not menu_buttons[cursor].disabled:
		return menu_buttons[cursor]
	_focus_first()
	return menu_buttons[cursor] if cursor >= 0 and cursor < menu_buttons.size() else null


func _move_focus(dir: int) -> void:
	var live: Array[int] = []
	for i in menu_buttons.size():
		if not menu_buttons[i].disabled:
			live.append(i)
	if live.is_empty():
		return
	var cur_btn: Button = _focused_button()
	var cur_idx: int = menu_buttons.find(cur_btn) if cur_btn != null else cursor
	var pos: int = live.find(cur_idx)
	var next_pos: int = 0 if pos < 0 else posmod(pos + dir, live.size())
	var next_idx: int = live[next_pos]
	var moved: bool = next_idx != cur_idx
	cursor = next_idx
	if moved:
		_play_sfx(TactileAudio.NAV_TICK)
	if is_inside_tree():
		menu_buttons[cursor].grab_focus()


func _sync_settings_display() -> bool:
	if _last_locale != Loc.current():
		_last_locale = Loc.current()
		_apply_title_text()
	var scale_changed: bool = not is_equal_approx(_last_text_scale, settings.text_scale)
	if scale_changed:
		_last_text_scale = settings.text_scale
		kit.apply_scale(settings.text_scale)
		_apply_title_scale()
	return scale_changed


func _refresh_settings(relayout: bool = false) -> void:
	if _settings_panel == null:
		return
	_settings_refresh_count += 1
	if _dim != null:
		_dim.visible = settings_menu.is_open
	_settings_panel.visible = settings_menu.is_open
	if settings_menu.is_open:
		var scale_changed: bool = _sync_settings_display()
		if relayout or scale_changed:
			_layout_settings_panel()
		_settings_view.refresh()


func _build_audio() -> void:
	if _sfx_player != null:
		return
	_sfx_player = AudioStreamPlayer.new()
	_sfx_player.name = "TitleSFX"
	if AudioServer.get_bus_index(TactileAudio.BUS_UI) >= 0:
		_sfx_player.bus = TactileAudio.BUS_UI
	add_child(_sfx_player)


func _play_sfx(sound_id: String) -> void:
	if audio == null:
		return
	if not audio.play_sfx(sound_id):
		return
	if _sfx_player != null and is_inside_tree() and DisplayServer.get_name() != "headless":
		_sfx_player.stream = audio.get_or_generate_waveform(sound_id)
		_sfx_player.play()


## Syncs the player's alert volume and mute settings to the AudioServer Alerts bus.
func sync_audio_buses() -> void:
	var idx: int = AudioServer.get_bus_index(TactileAudio.BUS_ALERTS)
	if idx >= 0:
		AudioServer.set_bus_volume_db(idx, linear_to_db(maxf(0.0001, settings.alert_volume)))
		AudioServer.set_bus_mute(idx, settings.alert_mute)


func _on_settings_changed() -> void:
	_settings_change_gen += 1
	settings.apply_all(not _locale_pinned_by_env())
	var scale_changed: bool = _sync_settings_display()
	if scale_changed:
		_layout_settings_panel()
	sync_audio_buses()
	_apply_crt()
	_sync_drift()
	if settings_menu != null and settings_menu.is_open:
		_refresh_settings(scale_changed)
	if save_store != null:
		settings.save(save_store)


func _on_settings_closed() -> void:
	_play_sfx(TactileAudio.MODAL_CLOSE)
	_refresh_settings()
	_sync_drift()
	var idx: int = menu_buttons.find(_settings_button)
	if idx >= 0:
		cursor = idx
	if is_inside_tree() and _settings_button != null:
		_settings_button.grab_focus()


func _on_new_pressed() -> void:
	_launch("new")


func _on_continue_pressed() -> void:
	_launch("continue")


func _on_settings_pressed() -> void:
	_play_sfx(TactileAudio.MODAL_OPEN)
	settings_menu.open()
	_sync_drift()
	_refresh_settings(true)


func _on_quit_pressed() -> void:
	get_tree().quit()


## Tells Main which way to start, then leaves for the game scene.
func _launch(mode: String) -> void:
	_play_sfx(TactileAudio.KEY_CLICK_DOWN)
	MainScene.launch_mode = mode
	change_scene.call(MAIN_SCENE_PATH)


func _change_to_scene(path: String) -> void:
	get_tree().change_scene_to_file(path)


## Same test Main applies to the environment locale pins.
func _locale_pinned_by_env() -> bool:
	return OS.get_environment(Loc.PSEUDO_ENV) in ["1", "true", "yes"] or OS.get_environment(Loc.LOCALE_ENV) != ""
