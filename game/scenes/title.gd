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
const FOOTER_SIZE: int = 14
const FOOTER_ALPHA: float = 0.6
const SHADE_COLOR: Color = Color(0.07, 0.06, 0.05)
## Settings rows shown at once; SettingsMenu.text() scrolls the rest with the cursor.

## How the menu leaves the title. The default is the real scene change; tests replace it.
var change_scene: Callable
## Set before the title enters the tree (tests). Created on ready outside headless runs.
var save_store: SaveStore = null
var settings: AccessibilitySettings = AccessibilitySettings.new()
var settings_menu: SettingsMenu = null
## The menu buttons in display order: New Run, Continue, Settings, Quit.
var menu_buttons: Array[Button] = []

var _stage: SubViewport = null
var _page: Control = null
var _crt: ShaderMaterial = null
var _art: TextureRect = null
var _continue_button: Button = null
var _settings_button: Button = null
var _settings_panel: Panel = null
var _settings_view: SettingsView = null
var _capture_label: Label = null
var kit: HudKit = HudKit.new()
var _drift: Tween = null
var _held: Dictionary = {}
var cursor: int = 0


func _init() -> void:
	SettingsMenu.ensure_ui_joypad_bindings()
	change_scene = _change_to_scene


func _ready() -> void:
	build_screen()
	_focus_first()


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
		settings.changed.connect(_on_settings_changed)
	settings_menu = SettingsMenu.new(settings)
	settings_menu.close_key = "SET_CLOSE_TITLE"
	settings_menu.closed.connect(_on_settings_closed)
	_build_stage()
	_build_art()
	_build_column()
	_build_footer()
	_build_settings_panel()
	_apply_crt()
	_continue_button.disabled = not has_usable_run()
	_focus_first()
	_start_drift()


## True when there is an autosaved run that Main would resume. Same check as
## Main.continue_saved_run(): a run slot exists and it loads cleanly.
func has_usable_run() -> bool:
	if save_store == null or not save_store.has_run():
		return false
	return bool(save_store.load_run()["ok"])


func _input(event: InputEvent) -> void:
	if settings_menu.is_open:
		settings_menu.handle_event(event)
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
	var view := SubViewportContainer.new()
	view.stretch = true
	view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_crt = ShaderMaterial.new()
	_crt.shader = load(CRT_SHADER_PATH)
	view.material = _crt
	add_child(view)
	_stage = SubViewport.new()
	_stage.size = VIEW_SIZE
	view.add_child(_stage)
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
	col.anchor_right = 0.44
	col.offset_left = 80.0
	col.offset_top = -280.0
	col.offset_bottom = 280.0
	col.grow_vertical = Control.GROW_DIRECTION_BOTH
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_theme_constant_override("separation", 6)
	_page.add_child(col)

	var word := Label.new()
	word.text = Loc.t("TITLE_WORDMARK")
	word.add_theme_font_override("font", HudTheme.role_font(HudTheme.ROLE_DISPLAY))
	word.add_theme_font_size_override("font_size", WORDMARK_SIZE)
	word.add_theme_color_override("font_color", WORDMARK_COLOR)
	word.add_theme_color_override("font_outline_color", WORDMARK_OUTLINE)
	word.add_theme_constant_override("outline_size", WORDMARK_OUTLINE_SIZE)
	col.add_child(word)

	var sub := Label.new()
	sub.text = Loc.t("TITLE_SUBTITLE")
	var spaced := FontVariation.new()
	spaced.base_font = load(HudTheme.FONT_PATH)
	spaced.spacing_glyph = SUBTITLE_SPACING
	sub.add_theme_font_override("font", spaced)
	sub.add_theme_font_size_override("font_size", SUBTITLE_SIZE)
	sub.add_theme_color_override("font_color", SUBTITLE_COLOR)
	col.add_child(sub)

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
		sb.shadow_size = 1
		sb.shadow_offset = HudTheme.SHADOW_OFFSET
	return sb


func _menu_button(parent: Control, key: String, handler: Callable) -> Button:
	var b := Button.new()
	b.text = Loc.t(key)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.custom_minimum_size = BUTTON_SIZE
	b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	b.focus_mode = Control.FOCUS_ALL
	b.add_theme_font_size_override("font_size", BUTTON_FONT_SIZE)
	b.add_theme_stylebox_override("normal", _button_style(BUTTON_REST_FILL, true))
	b.add_theme_stylebox_override("hover", _button_style(BUTTON_HOVER_FILL, true))
	b.add_theme_stylebox_override("focus", _button_style(BUTTON_FOCUS_FILL, true))
	b.add_theme_stylebox_override("pressed", _button_style(BUTTON_PRESSED_FILL, false))
	b.add_theme_stylebox_override("disabled", _button_style(Color(BUTTON_REST_FILL, 0.55), false))
	b.add_theme_color_override("font_color", HudTheme.BONE)
	b.add_theme_color_override("font_hover_color", HudTheme.INK)
	b.add_theme_color_override("font_focus_color", HudTheme.INK)
	b.add_theme_color_override("font_hover_focus_color", HudTheme.INK)
	b.add_theme_color_override("font_pressed_color", HudTheme.INK)
	b.add_theme_color_override("font_disabled_color", Color(HudTheme.BONE_DIM, 0.5))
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
	_capture_label.offset_top = -74.0
	_capture_label.offset_right = 900.0
	_capture_label.offset_bottom = -46.0
	_capture_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_page.add_child(_capture_label)
	var foot := Label.new()
	foot.text = Loc.t("TITLE_FOOTER")
	foot.add_theme_font_size_override("font_size", FOOTER_SIZE)
	foot.add_theme_color_override("font_color", Color(WORDMARK_COLOR, FOOTER_ALPHA))
	foot.anchor_top = 1.0
	foot.anchor_bottom = 1.0
	foot.offset_left = 80.0
	foot.offset_top = -48.0
	foot.offset_right = 900.0
	foot.offset_bottom = -16.0
	foot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_page.add_child(foot)


## Regulatory Capture readout for the title screen; "" before any rescue or consultant is on file.
func capture_text() -> String:
	if save_store == null:
		return ""
	var p: MetaProfile = save_store.load_profile()
	if p == null or (p.rescues_completed <= 0 and p.consultants.is_empty() and p.skeletons <= 0):
		return ""
	return Loc.t("TITLE_CAPTURE") % [Commission.capture_pct(p), p.consultants.size(), Commission.ids().size()]


func _build_settings_panel() -> void:
	_settings_panel = Panel.new()
	HudTheme.style_panel(_settings_panel, "ModalPanel")
	_settings_panel.anchor_left = 0.5
	_settings_panel.anchor_right = 0.5
	_settings_panel.anchor_top = 0.5
	_settings_panel.anchor_bottom = 0.5
	_settings_panel.offset_left = -520.0
	_settings_panel.offset_right = 520.0
	_settings_panel.offset_top = -310.0
	_settings_panel.offset_bottom = 310.0
	_settings_panel.visible = false
	_page.add_child(_settings_panel)
	_settings_view = SettingsView.new()
	_settings_panel.add_child(_settings_view)
	_settings_view.setup(settings_menu, kit, Vector2(1040.0, 620.0))


func _start_drift() -> void:
	if settings.reduced_motion:
		return
	_drift = create_tween().set_loops()
	_drift.tween_property(_art, "scale", Vector2.ONE * DRIFT_SCALE, DRIFT_SECONDS).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_drift.parallel().tween_property(_art, "position", DRIFT_OFFSET, DRIFT_SECONDS).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_drift.tween_property(_art, "scale", Vector2.ONE, DRIFT_SECONDS).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_drift.parallel().tween_property(_art, "position", Vector2.ZERO, DRIFT_SECONDS).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)


func _apply_crt() -> void:
	if _crt != null:
		_crt.set_shader_parameter("enabled", settings.crt_filter)


func _focus_first() -> void:
	for i in menu_buttons.size():
		if not menu_buttons[i].disabled:
			cursor = i
			if is_inside_tree():
				menu_buttons[i].grab_focus()
			return


func _focused_button() -> Button:
	if _stage != null and is_inside_tree():
		var owner := _stage.gui_get_focus_owner() as Button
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
	cursor = live[next_pos]
	if is_inside_tree():
		menu_buttons[cursor].grab_focus()


func _refresh_settings() -> void:
	if _settings_panel == null:
		return
	_settings_panel.visible = settings_menu.is_open
	if settings_menu.is_open:
		kit.apply_scale(settings.text_scale)
		_settings_view.refresh()


func _on_settings_changed() -> void:
	settings.apply_all(not _locale_pinned_by_env())
	_apply_crt()
	if save_store != null:
		settings.save(save_store)


func _on_settings_closed() -> void:
	_refresh_settings()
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
	settings_menu.open()
	_refresh_settings()


func _on_quit_pressed() -> void:
	get_tree().quit()


## Tells Main which way to start, then leaves for the game scene.
func _launch(mode: String) -> void:
	MainScene.launch_mode = mode
	change_scene.call(MAIN_SCENE_PATH)


func _change_to_scene(path: String) -> void:
	get_tree().change_scene_to_file(path)


## Same test Main applies to the environment locale pins.
func _locale_pinned_by_env() -> bool:
	return OS.get_environment(Loc.PSEUDO_ENV) in ["1", "true", "yes"] or OS.get_environment(Loc.LOCALE_ENV) != ""
