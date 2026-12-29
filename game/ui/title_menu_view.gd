class_name TitleMenuView
extends RefCounted
## Title screen presentation builder (#192, #273): key-art backdrop with left-band
## gradient, wordmark/subtitle/footer labels, cached 5-state ligne claire StyleBoxFlat
## button factory, locale re-translation, and text-scale sizing.

const KEYART_PATH: String = "res://assets/title/keyart.png"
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

var art: TextureRect = null
var word_label: Label = null
var sub_label: Label = null
var foot_label: Label = null
var capture_label: Label = null
var menu_buttons: Array[Button] = []
var continue_button: Button = null
var settings_button: Button = null
var button_styles: Dictionary = {}


func build_art(page: Control) -> TextureRect:
	var holder := Control.new()
	holder.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	holder.clip_contents = true
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	page.add_child(holder)
	art = TextureRect.new()
	art.texture = load(KEYART_PATH)
	art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	art.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var art_ref: WeakRef = weakref(art)
	art.resized.connect(func() -> void:
		var r := art_ref.get_ref() as TextureRect
		if r != null:
			r.pivot_offset = r.size * 0.5)
	holder.add_child(art)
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
	return art


func build_column(
	page: Control,
	on_new: Callable,
	on_continue: Callable,
	on_settings: Callable,
	on_quit: Callable,
) -> void:
	menu_buttons.clear()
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
	page.add_child(col)

	word_label = Label.new()
	word_label.text = Loc.t("TITLE_WORDMARK")
	word_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	word_label.custom_minimum_size = Vector2(480.0, 0.0)
	word_label.size = Vector2(480.0, 0.0)
	word_label.add_theme_font_override("font", HudTheme.role_font(HudTheme.ROLE_DISPLAY))
	word_label.add_theme_font_size_override("font_size", WORDMARK_SIZE)
	word_label.add_theme_color_override("font_color", WORDMARK_COLOR)
	word_label.add_theme_color_override("font_outline_color", WORDMARK_OUTLINE)
	word_label.add_theme_constant_override("outline_size", WORDMARK_OUTLINE_SIZE)
	col.add_child(word_label)

	sub_label = Label.new()
	sub_label.text = Loc.t("TITLE_SUBTITLE")
	sub_label.add_theme_font_override("font", HudTheme.role_font(HudTheme.ROLE_TITLE))
	sub_label.add_theme_font_size_override("font_size", SUBTITLE_SIZE)
	sub_label.add_theme_color_override("font_color", SUBTITLE_COLOR)
	col.add_child(sub_label)

	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0.0, 36.0)
	col.add_child(gap)

	var menu := VBoxContainer.new()
	menu.add_theme_constant_override("separation", 12)
	col.add_child(menu)
	_menu_button(menu, "TITLE_NEW", on_new)
	continue_button = _menu_button(menu, "TITLE_CONTINUE", on_continue)
	settings_button = _menu_button(menu, "TITLE_SETTINGS", on_settings)
	_menu_button(menu, "TITLE_QUIT", on_quit)


static func button_style(fill: Color, with_shadow: bool = true) -> StyleBoxFlat:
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


func ensure_button_styles() -> void:
	if not button_styles.is_empty():
		return
	button_styles = {
		"normal": button_style(BUTTON_REST_FILL, true),
		"hover": button_style(BUTTON_HOVER_FILL, true),
		"focus": button_style(BUTTON_FOCUS_FILL, true),
		"pressed": button_style(BUTTON_PRESSED_FILL, false),
		"disabled": button_style(Color(BUTTON_REST_FILL, BUTTON_DISABLED_FILL_ALPHA), false),
	}


func _menu_button(parent: Control, key: String, handler: Callable) -> Button:
	ensure_button_styles()
	var b := Button.new()
	b.text = Loc.t(key)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.custom_minimum_size = BUTTON_SIZE
	b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	b.focus_mode = Control.FOCUS_ALL
	b.add_theme_font_size_override("font_size", BUTTON_FONT_SIZE)
	for state in button_styles:
		b.add_theme_stylebox_override(state, button_styles[state])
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


func build_footer(page: Control, save_store: SaveStore) -> void:
	capture_label = Label.new()
	capture_label.text = capture_text(save_store)
	capture_label.visible = capture_label.text != ""
	capture_label.add_theme_font_size_override("font_size", FOOTER_SIZE)
	capture_label.add_theme_color_override("font_color", SUBTITLE_COLOR)
	capture_label.anchor_top = 1.0
	capture_label.anchor_bottom = 1.0
	capture_label.offset_left = 80.0
	capture_label.offset_top = -102.0
	capture_label.offset_right = 560.0
	capture_label.offset_bottom = -58.0
	capture_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	capture_label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	capture_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	page.add_child(capture_label)
	foot_label = Label.new()
	foot_label.text = Loc.t("TITLE_FOOTER")
	foot_label.add_theme_font_size_override("font_size", FOOTER_SIZE)
	foot_label.add_theme_color_override("font_color", Color(WORDMARK_COLOR, FOOTER_ALPHA))
	foot_label.anchor_top = 1.0
	foot_label.anchor_bottom = 1.0
	foot_label.offset_left = 80.0
	foot_label.offset_top = -54.0
	foot_label.offset_right = 560.0
	foot_label.offset_bottom = -12.0
	foot_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	foot_label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	foot_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	page.add_child(foot_label)


## Regulatory Capture readout for the title screen; "" before any rescue or consultant is on file.
static func capture_text(save_store: SaveStore) -> String:
	if save_store == null:
		return ""
	var p: MetaProfile = save_store.load_profile()
	if p == null or (p.rescues_completed <= 0 and p.consultants.is_empty() and p.skeletons <= 0):
		return ""
	return Loc.t("TITLE_CAPTURE") % [Commission.capture_pct(p), p.consultants.size(), Commission.ids().size()]


func apply_title_text(save_store: SaveStore) -> void:
	if word_label != null:
		word_label.text = Loc.t("TITLE_WORDMARK")
	if sub_label != null:
		sub_label.text = Loc.t("TITLE_SUBTITLE")
	for i in mini(menu_buttons.size(), MENU_KEYS.size()):
		menu_buttons[i].text = Loc.t(MENU_KEYS[i])
	if capture_label != null:
		capture_label.text = capture_text(save_store)
		capture_label.visible = capture_label.text != ""
	if foot_label != null:
		foot_label.text = Loc.t("TITLE_FOOTER")


func apply_title_scale(text_scale: float) -> void:
	if word_label != null:
		word_label.add_theme_font_size_override("font_size", int(round(float(WORDMARK_SIZE) * text_scale)))
	if sub_label != null:
		sub_label.add_theme_font_size_override("font_size", int(round(float(SUBTITLE_SIZE) * text_scale)))
	for b in menu_buttons:
		b.add_theme_font_size_override("font_size", int(round(float(BUTTON_FONT_SIZE) * text_scale)))
	if capture_label != null:
		capture_label.add_theme_font_size_override("font_size", int(round(float(FOOTER_SIZE) * text_scale)))
	if foot_label != null:
		foot_label.add_theme_font_size_override("font_size", int(round(float(FOOTER_SIZE) * text_scale)))
