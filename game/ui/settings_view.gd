class_name SettingsView
extends Control
## The settings screen as HudKit cards (#193): a Preferences card (text size, colours,
## language, CRT, alert volume and mute, reduced motion, the orientation program), a
## Controls card (one binding row per m0_* action, scrolled so the cursor row shows), RESET
## and CLOSE buttons, and the footer line. A view over SettingsMenu: it reads row_parts()
## and footer_text() and never changes the model; input stays in SettingsMenu.handle_event().
## Presentation only: nothing here reaches sim state, saves or hashes.

const PAD: float = 24.0
const GAP: float = 16.0
const COL_GAP: float = 8.0
const CARD_GAP_Y: float = 6.0
const CARD_PAD: float = 12.0
const ROW_INSET: float = 6.0
const ROW_MIN_H: float = 28.0
const ROW_PAD_H: float = 10.0
const EDGE_PAD: float = 8.0
const TRACK_H: float = 10.0
const TRACK_GAP: float = 8.0
const THUMB_W: float = 12.0
const THUMB_H: float = 20.0
const VALUE_W: float = 56.0
const ZONE_MAX_W: float = 190.0
const BIND_ZONE_MAX_W: float = 300.0
const SCROLL_H: float = 24.0
const BTN_W: float = 240.0
const BTN_H: float = 44.0
const BTN_GAP: float = 16.0
const BTN_GAP_V: float = 12.0

var _menu: SettingsMenu = null
var _kit: HudKit = null
var _frame: HudKit.Plate = null
var _title: Label = null
var _cards: Array = []
var _card_titles: Array = []
## Pooled rows: each {"host", "label", "track", "fill", "thumb", "value", "chip"}.
var _pref_rows: Array = []
var _ctrl_rows: Array = []
## Footer buttons, in model order (RESET, CLOSE): each {"plate", "label", "index"}.
var _buttons: Array = []
var _footer: Label = null
var _scroll: Label = null
var _focus_bar: ColorRect = null
## Model index -> Rect2 in view space, for every row on screen.
var _row_rects: Dictionary = {}
var _ctrl_first: int = 0
var _ctrl_shown: int = 0
var _pref_count: int = 0
var _ctrl_count: int = 0
var _dragging_slider: bool = false
var _drag_slider_row: int = -1


## Builds the nodes for `menu` on `kit` and lays them out at `p_size`. The model is read live:
## call refresh() after any change to it.
func setup(menu: SettingsMenu, kit: HudKit, p_size: Vector2) -> void:
	_menu = menu
	_kit = kit
	for i in menu.rows().size():
		var section: String = str(menu.row_parts(i)["section"])
		if section == "prefs":
			_pref_count += 1
		elif section == "controls":
			_ctrl_count += 1
	size = p_size
	mouse_filter = Control.MOUSE_FILTER_PASS
	_frame = kit.plate(self, Rect2(Vector2.ZERO, p_size), HudTheme.SLATE, HudTheme.INK, float(HudTheme.OUTLINE_PANEL))
	_title = kit.label(self, "SettingsTitle", HudTheme.ROLE_TITLE, 24, HudTheme.BONE)
	_cards = [kit.plate(self, Rect2(), HudTheme.INK), kit.plate(self, Rect2(), HudTheme.INK)]
	_card_titles = [kit.label(self, "PrefsCardTitle", HudTheme.ROLE_TITLE, 18, HudTheme.BONE), kit.label(self, "ControlsCardTitle", HudTheme.ROLE_TITLE, 18, HudTheme.BONE)]
	# Buttons' plates come before the focus bar and their labels after it, so the bar
	# (opaque) covers the plate of the focused button but never its caption.
	for k in 2:
		_buttons.append({"plate": kit.plate(self, Rect2(), HudTheme.PAPER_DEEP, HudTheme.INK, float(HudTheme.OUTLINE_CONTROL)), "label": null, "index": k})
	_focus_bar = HudTheme.make_focus_bar(self, HudTheme.OCHRE, HudTheme.INK)
	for k in 2:
		_buttons[k]["label"] = kit.label(self, "SettingsButton%d" % k, HudTheme.ROLE_HINT, 16, HudTheme.INK, HORIZONTAL_ALIGNMENT_CENTER)
	_footer = kit.label(self, "SettingsFooter", HudTheme.ROLE_HINT, 14, HudTheme.BONE_DIM)
	_scroll = kit.label(self, "ControlsScroll", HudTheme.ROLE_HINT, 14, HudTheme.BONE_DIM)
	for i in _pref_count:
		_pref_rows.append(_make_row("PrefRow%d" % i))
	for i in _ctrl_count:
		_ctrl_rows.append(_make_row("ControlRow%d" % i))
	refresh()


func _make_row(name: String) -> Dictionary:
	var host := Control.new()
	host.name = name
	host.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(host)
	var label: Label = _kit.label(host, name + "Label", HudTheme.ROLE_BODY, 16, HudTheme.BONE)
	var track: HudKit.Plate = _kit.plate(host, Rect2(), HudTheme.PAPER_DEEP, HudTheme.INK, 2.0)
	var fill: HudKit.Plate = _kit.plate(host, Rect2(), HudTheme.TEAL_DARK)
	var thumb: HudKit.Plate = _kit.plate(host, Rect2(), HudTheme.BONE, HudTheme.INK, 2.0)
	thumb.name = name + "Thumb"
	var value: Label = _kit.label(host, name + "Value", HudTheme.ROLE_READOUT, 16, HudTheme.BONE, HORIZONTAL_ALIGNMENT_RIGHT)
	var chip: HudKit.Plate = _kit.tag(host, name + "Chip")
	return {"host": host, "label": label, "track": track, "fill": fill, "thumb": thumb, "value": value, "chip": chip}


## Row height at the current text scale: one body line plus padding, never below ROW_MIN_H.
func _row_h() -> float:
	var l: Label = _pref_rows[0]["label"] if not _pref_rows.is_empty() else _title
	return maxf(ROW_MIN_H, ceilf(HudKit.line_height(l)) + ROW_PAD_H)


## Display-only formatter for binding values: shows "None" instead of "-" for unbound slots.
static func _display_binding_text(raw: String) -> String:
	var none_lbl: String = Loc.t("SET_NONE")
	var pad_tok: String = "%s -" % Loc.t("SET_PAD")
	var key_tok: String = "%s -" % Loc.t("SET_KEY")
	var out: String = raw
	if out.contains(pad_tok + " ") or out.ends_with(pad_tok):
		out = out.replace(pad_tok, "%s %s" % [Loc.t("SET_PAD"), none_lbl])
	if out.contains(key_tok + " ") or out.ends_with(key_tok):
		out = out.replace(key_tok, "%s %s" % [Loc.t("SET_KEY"), none_lbl])
	return out


## Row height for model row `mi` laid out at width `rw`: uses wrapped_height() when
## either the label or binding value wraps at the current text scale.
func _measure_row_h(mi: int, rw: float) -> float:
	var base: float = _row_h()
	if _menu == null or rw <= 0.0:
		return base
	var part: Dictionary = _menu.row_parts(mi)
	var kind: String = str(part["kind"])
	var zone_w: float = minf(BIND_ZONE_MAX_W, rw * 0.62) if kind == "binding" else minf(ZONE_MAX_W, rw * 0.5)
	var zone_x: float = rw - EDGE_PAD - zone_w
	var lab_w: float = maxf(0.0, zone_x - 2.0 * EDGE_PAD)
	var ref_r: Dictionary = _pref_rows[0] if not _pref_rows.is_empty() else (_ctrl_rows[0] if not _ctrl_rows.is_empty() else {})
	if ref_r.is_empty():
		return base
	var lab: Label = ref_r["label"]
	var old_lab_text: String = lab.text
	var old_lab_wrap: TextServer.AutowrapMode = lab.autowrap_mode
	var old_lab_font: Font = lab.get_theme_font("font") if lab.has_theme_font_override("font") else null
	_kit.fit_text(lab, str(part["label"]), lab_w)
	var lh: float = HudKit.wrapped_height(lab, lab.text, lab_w) if lab.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(lab)
	lab.text = old_lab_text
	lab.autowrap_mode = old_lab_wrap
	if old_lab_font != null:
		lab.add_theme_font_override("font", old_lab_font)
	HudKit.refresh_theme(lab)
	var vh: float = lh
	if kind == "binding" and str(part["value"]) != Loc.t("SET_LISTENING"):
		var val: Label = ref_r["value"]
		var old_val_text: String = val.text
		var old_val_wrap: TextServer.AutowrapMode = val.autowrap_mode
		var old_val_font: Font = val.get_theme_font("font") if val.has_theme_font_override("font") else null
		var disp_val: String = _display_binding_text(str(part["value"]))
		_kit.fit_text(val, disp_val, zone_w)
		vh = HudKit.wrapped_height(val, val.text, zone_w) if val.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(val)
		val.text = old_val_text
		val.autowrap_mode = old_val_wrap
		if old_val_font != null:
			val.add_theme_font_override("font", old_val_font)
		HudKit.refresh_theme(val)
	return maxf(base, ceilf(maxf(lh, vh)) + ROW_PAD_H)


## Space above a card's rows: its padding, title line and gap.
func _card_head() -> float:
	return CARD_PAD + ceilf(HudKit.line_height(_card_titles[0])) + CARD_GAP_Y


## Sets the footer text fitted to `w` and returns its height.
func _fit_footer(w: float) -> float:
	var t: String = _menu.footer_text()
	_kit.fit_text(_footer, t, w)
	if _footer.autowrap_mode == TextServer.AUTOWRAP_OFF:
		return HudKit.line_height(_footer)
	return HudKit.wrapped_height(_footer, t, w)


## The height this screen needs at its current width and text scale: the owner grows the
## modal to it, so nothing is clipped at larger text.
func required_height() -> float:
	var head: float = HudKit.line_height(_title)
	var inner_w: float = size.x - 2.0 * PAD
	var fh: float = _fit_footer(inner_w)
	var col_w: float = floorf((inner_w - COL_GAP) * 0.5)
	var pref_rw: float = col_w - 2.0 * ROW_INSET
	var pref_h: float = 0.0
	for i in _pref_count:
		pref_h += _measure_row_h(i, pref_rw)
	return PAD + head + GAP + _card_head() + pref_h + CARD_PAD + GAP + BTN_H + BTN_GAP_V + fh + PAD


## Lays out and fills every node from the model. Controls scroll so the cursor row shows.
func refresh() -> void:
	if _menu == null or not _menu.is_open:
		_dragging_slider = false
		_drag_slider_row = -1
		if _menu == null:
			return
	var w: float = size.x
	var h: float = size.y
	var inner_w: float = w - 2.0 * PAD
	_frame.position = Vector2.ZERO
	_frame.size = size
	_frame.queue_redraw()
	_kit.fit_text(_title, Loc.t("SET_TITLE"), inner_w)
	var head: float = HudKit.line_height(_title)
	_title.position = Vector2(PAD, PAD)
	_title.size = Vector2(inner_w, head)
	var fh: float = _fit_footer(inner_w)
	var footer_y: float = h - PAD - fh
	_footer.position = Vector2(PAD, footer_y)
	_footer.size = Vector2(inner_w, fh)
	var btn_y: float = footer_y - BTN_GAP_V - BTN_H
	var cards_y: float = PAD + head + GAP
	var cards_h: float = btn_y - GAP - cards_y
	var col_w: float = floorf((inner_w - COL_GAP) * 0.5)
	var left := Rect2(PAD, cards_y, col_w, cards_h)
	var right := Rect2(PAD + col_w + COL_GAP, cards_y, inner_w - col_w - COL_GAP, cards_h)
	_place_card(0, left, "SET_SECTION_PREFS")
	_place_card(1, right, "SET_SECTION_CONTROLS")
	_row_rects.clear()
	var pref_y: float = left.position.y + _card_head()
	var pref_rw: float = left.size.x - 2.0 * ROW_INSET
	for i in _pref_rows.size():
		var rh_i: float = _measure_row_h(i, pref_rw)
		var rect := Rect2(left.position.x + ROW_INSET, pref_y, pref_rw, rh_i)
		_place_row(_pref_rows[i], _menu.row_parts(i), rect)
		_row_rects[i] = rect
		pref_y += rh_i
	_layout_controls(right, _row_h())
	_layout_buttons(w, btn_y)
	var cursor: int = _menu.cursor
	if _row_rects.has(cursor):
		HudTheme.place_focus_bar(_focus_bar, _row_rects[cursor])
		_focus_bar.visible = true
	else:
		_focus_bar.visible = false


func _place_card(k: int, rect: Rect2, title_key: String) -> void:
	var card: HudKit.Plate = _cards[k]
	card.position = rect.position
	card.size = rect.size
	card.queue_redraw()
	var t: Label = _card_titles[k]
	_kit.fit_text(t, Loc.t(title_key), rect.size.x - 2.0 * CARD_PAD)
	t.position = rect.position + Vector2(CARD_PAD, CARD_PAD)
	t.size = Vector2(rect.size.x - 2.0 * CARD_PAD, HudKit.line_height(t))


## The Controls card: as many action rows as fit, windowed on the cursor. A "(n / m)" line
## under the rows says so when the list is scrolled.
func _layout_controls(card: Rect2, rowh: float) -> void:
	var avail: float = card.size.y - _card_head() - CARD_PAD
	var shown: int = 0
	if _ctrl_count > 0:
		shown = mini(_ctrl_count, int(floorf(avail / rowh)))
		if shown < _ctrl_count:
			shown = int(floorf((avail - SCROLL_H) / rowh))
		shown = clampi(shown, 1, _ctrl_count)
	var cc: int = _menu.cursor - _pref_count
	var in_ctrl: bool = cc >= 0 and cc < _ctrl_count
	var first: int = clampi(cc - int(shown / 2.0), 0, _ctrl_count - shown) if in_ctrl else 0
	_ctrl_first = first
	_ctrl_shown = shown
	var row_top: float = card.position.y + _card_head()
	var ctrl_rw: float = card.size.x - 2.0 * ROW_INSET
	var max_y_no_scroll: float = card.position.y + card.size.y - CARD_PAD
	var max_y_scroll: float = max_y_no_scroll - SCROLL_H
	var heights: Array[float] = []
	var total_h: float = 0.0
	for k in _ctrl_count:
		var hk: float = _measure_row_h(_pref_count + k, ctrl_rw)
		heights.append(hk)
		total_h += hk
	var max_y: float = max_y_no_scroll if total_h <= (max_y_no_scroll - row_top) + 0.5 else max_y_scroll
	var avail_h: float = maxf(rowh, max_y - row_top)
	# Ensure the focused control row `cc` always stays inside the rendered window even when wrapped rows are taller than _row_h().
	var actual_shown: int = 0
	var used_h: float = 0.0
	if in_ctrl:
		while first < cc:
			var sum_to_cc: float = 0.0
			for k in range(first, cc + 1):
				sum_to_cc += heights[k]
			if sum_to_cc <= avail_h + 0.5:
				break
			first += 1
	while first + actual_shown < _ctrl_count:
		var hk2: float = heights[first + actual_shown]
		if actual_shown > 0 and used_h + hk2 > avail_h + 0.5:
			break
		used_h += hk2
		actual_shown += 1
	# Backfill earlier rows if space remains after the end of the list.
	while first > 0 and used_h + heights[first - 1] <= avail_h + 0.5:
		first -= 1
		used_h += heights[first]
		actual_shown += 1
	_ctrl_first = first
	_ctrl_shown = actual_shown
	var ctrl_y: float = row_top
	for j in _ctrl_rows.size():
		var r: Dictionary = _ctrl_rows[j]
		if j >= actual_shown:
			(r["host"] as Control).visible = false
			continue
		var mi: int = _pref_count + first + j
		var rh_j: float = heights[first + j]
		var rect := Rect2(card.position.x + ROW_INSET, ctrl_y, ctrl_rw, rh_j)
		_place_row(r, _menu.row_parts(mi), rect)
		_row_rects[mi] = rect
		ctrl_y += rh_j
	_scroll.visible = actual_shown < _ctrl_count
	if _scroll.visible:
		var scroll_text: String = (Loc.t("SET_SCROLL") % [cc + 1, _ctrl_count]) if in_ctrl else (Loc.t("SET_SCROLL_RANGE") % [first + 1, first + actual_shown, _ctrl_count])
		_kit.fit_text(_scroll, scroll_text, card.size.x - 2.0 * CARD_PAD)
		_scroll.position = Vector2(card.position.x + CARD_PAD, ctrl_y)
		_scroll.size = Vector2(card.size.x - 2.0 * CARD_PAD, SCROLL_H)


func _layout_buttons(w: float, btn_y: float) -> void:
	var x0: float = (w - (2.0 * BTN_W + BTN_GAP)) * 0.5
	for k in 2:
		var b: Dictionary = _buttons[k]
		var rect := Rect2(x0 + float(k) * (BTN_W + BTN_GAP), btn_y, BTN_W, BTN_H)
		var plate: HudKit.Plate = b["plate"]
		plate.position = rect.position
		plate.size = rect.size
		plate.queue_redraw()
		var mi: int = _pref_count + _ctrl_count + k
		var part: Dictionary = _menu.row_parts(mi)
		var l: Label = b["label"]
		_kit.fit_text(l, str(part["label"]), BTN_W - 16.0)
		l.position = rect.position
		l.size = rect.size
		# Under the focus bar (OCHRE) and on the plate (PAPER_DEEP), ink stays readable.
		l.add_theme_color_override("font_color", HudTheme.INK)
		_row_rects[mi] = rect


## One row: the label on the left; on the right a slider track with its value, a chip
## (toggles, choices, a listening binding) or the binding's value text.
func _place_row(r: Dictionary, part: Dictionary, rect: Rect2) -> void:
	var host: Control = r["host"]
	host.visible = true
	host.position = rect.position
	host.size = rect.size
	var rw: float = rect.size.x
	var rh: float = rect.size.y
	var kind: String = str(part["kind"])
	# A binding can list two buttons and two keys, so its value gets the wider zone.
	var zone_w: float = minf(BIND_ZONE_MAX_W, rw * 0.62) if kind == "binding" else minf(ZONE_MAX_W, rw * 0.5)
	var zone_x: float = rw - EDGE_PAD - zone_w
	var lab: Label = r["label"]
	var text_col: Color = HudTheme.INK if bool(part["cursor"]) else HudTheme.BONE
	lab.add_theme_color_override("font_color", text_col)
	_kit.fit_text(lab, str(part["label"]), maxf(0.0, zone_x - 2.0 * EDGE_PAD))
	lab.position = Vector2(EDGE_PAD, 0.0)
	lab.size = Vector2(maxf(0.0, zone_x - 2.0 * EDGE_PAD), rh)
	var track: HudKit.Plate = r["track"]
	var fill: HudKit.Plate = r["fill"]
	var thumb: HudKit.Plate = r["thumb"]
	var value: Label = r["value"]
	value.add_theme_color_override("font_color", text_col)
	var chip: HudKit.Plate = r["chip"]
	track.visible = kind == "slider"
	fill.visible = kind == "slider"
	thumb.visible = kind == "slider"
	value.visible = false
	chip.visible = false
	var text: String = str(part["value"])
	match kind:
		"slider":
			var val_x: float = rw - EDGE_PAD - VALUE_W
			_kit.fit_text(value, text, VALUE_W)
			value.position = Vector2(val_x, 0.0)
			value.size = Vector2(VALUE_W, rh)
			value.visible = true
			var tw: float = maxf(0.0, val_x - TRACK_GAP - zone_x)
			track.position = Vector2(zone_x, (rh - TRACK_H) * 0.5)
			track.size = Vector2(tw, TRACK_H)
			track.queue_redraw()
			var frac: float = clampf(float(part["fraction"]), 0.0, 1.0)
			fill.position = track.position + Vector2(2.0, 2.0)
			fill.size = Vector2(maxf(0.0, (tw - 4.0) * frac), TRACK_H - 4.0)
			fill.queue_redraw()
			var thumb_w: float = minf(THUMB_W, tw)
			var thumb_h: float = minf(THUMB_H, maxf(TRACK_H, rh - 4.0))
			var thumb_span: float = maxf(0.0, tw - thumb_w)
			thumb.position = Vector2(track.position.x + frac * thumb_span, (rh - thumb_h) * 0.5)
			thumb.size = Vector2(thumb_w, thumb_h)
			thumb.queue_redraw()
		"choice":
			_set_chip(chip, "‹ %s ›" % text, HudTheme.PAPER_DEEP, HudTheme.INK, zone_w, rw, rh)
		"toggle":
			if bool(part["on"]):
				_set_chip(chip, text, _on_fill(), HudTheme.ink_on(_on_fill()), zone_w, rw, rh)
			else:
				# The muted pair of the HUD's maker tags (SLATE with BONE).
				_set_chip(chip, text, HudTheme.SLATE, HudTheme.BONE, zone_w, rw, rh)
		"binding":
			if text == Loc.t("SET_LISTENING"):
				_set_chip(chip, text, _on_fill(), HudTheme.ink_on(_on_fill()), zone_w, rw, rh)
			else:
				var disp: String = _display_binding_text(text)
				_kit.fit_text(value, disp, zone_w)
				value.position = Vector2(zone_x, 0.0)
				value.size = Vector2(zone_w, rh)
				value.visible = true


## The fill of the HUD's bid tag ("+ BID" on the ladder), in the current palette.
func _on_fill() -> Color:
	return Palette.bid_color()


func _set_chip(chip: HudKit.Plate, text: String, bg: Color, fg: Color, max_w: float, rw: float, rh: float) -> void:
	_kit.set_tag(chip, text, bg, fg, max_w)
	chip.position = Vector2(rw - EDGE_PAD - chip.size.x, (rh - chip.size.y) * 0.5)
	chip.visible = true


## The model row a view row is drawn for, in view space (empty when it is not on screen).
func row_rect(i: int) -> Rect2:
	return _row_rects.get(i, Rect2())


## Where the focus bar's fill sits, in view space.
func focus_rect() -> Rect2:
	return Rect2(_focus_bar.position, _focus_bar.size)


func focus_visible() -> bool:
	return _focus_bar.visible


## The row nodes of one section: the Preferences rows, or the Controls rows (pooled, so
## the count is the section's size, not the window's).
func row_hosts(prefs: bool) -> Array:
	var out: Array = []
	for r in (_pref_rows if prefs else _ctrl_rows):
		out.append(r["host"])
	return out


## First model-visible Controls row and how many are on screen.
func control_window() -> Vector2i:
	return Vector2i(_ctrl_first, _ctrl_shown)


func _row_dict(mi: int) -> Dictionary:
	if mi >= 0 and mi < _pref_rows.size():
		return _pref_rows[mi]
	var ci: int = mi - _pref_count - _ctrl_first
	if ci >= 0 and ci < _ctrl_rows.size() and ci < _ctrl_shown:
		return _ctrl_rows[ci]
	return {}


func _slider_track_rect(mi: int) -> Rect2:
	if not _row_rects.has(mi):
		return Rect2()
	var r: Dictionary = _row_dict(mi)
	if r.is_empty():
		return Rect2()
	var track: HudKit.Plate = r["track"]
	if not track.visible or track.size.x <= 0.0:
		return Rect2()
	var rect: Rect2 = _row_rects[mi]
	return Rect2(rect.position + track.position, track.size)


func _scrub_slider(mi: int, local_pos: Vector2) -> bool:
	var tr_rect: Rect2 = _slider_track_rect(mi)
	if tr_rect.size.x <= 0.0:
		return false
	var frac: float = clampf((local_pos.x - tr_rect.position.x) / tr_rect.size.x, 0.0, 1.0)
	_menu.cursor = mi
	_menu.set_alert_volume_fraction(frac)
	refresh()
	return true


func _to_local_pos(event_pos: Vector2) -> Vector2:
	if is_inside_tree():
		return get_global_transform_with_canvas().affine_inverse() * event_pos
	if get_parent() is Control:
		return event_pos - (get_parent() as Control).position - position
	return event_pos


## Handles a click in view-local coordinates: focuses and activates/toggles the hit row
## (including RESET and CLOSE buttons). Choice chips step -1/+1 on their left/right
## halves; slider bars scrub proportionally. Returns true when a row consumed the click.
func handle_click(local_pos: Vector2) -> bool:
	if _menu == null or not _menu.is_open:
		return false
	if _menu.listening_action != "":
		return false
	for mi in _row_rects:
		var rect: Rect2 = _row_rects[mi]
		if not rect.has_point(local_pos):
			continue
		var idx: int = int(mi)
		var part: Dictionary = _menu.row_parts(idx)
		var kind: String = str(part["kind"])
		_menu.cursor = idx
		if kind == "choice":
			var r: Dictionary = _row_dict(idx)
			var chip: HudKit.Plate = r.get("chip") as HudKit.Plate
			if chip != null and chip.visible:
				var chip_rect := Rect2(rect.position + chip.position, chip.size)
				if chip_rect.has_point(local_pos):
					_menu._change(-1 if local_pos.x < chip_rect.get_center().x else 1)
					refresh()
					return true
			_menu._activate()
			refresh()
			return true
		if kind == "slider":
			var tr_rect: Rect2 = _slider_track_rect(idx)
			if tr_rect.size.x > 0.0 and local_pos.x >= tr_rect.position.x - 4.0 and local_pos.x <= tr_rect.end.x + 4.0:
				_dragging_slider = true
				_drag_slider_row = idx
				return _scrub_slider(idx, local_pos)
			_menu._activate()
			refresh()
			return true
		_menu._activate()
		refresh()
		return true
	return false


## Handles mouse button and slider-drag events routed from the owner or _gui_input().
func handle_mouse_event(event: InputEvent) -> bool:
	if _menu == null or not _menu.is_open:
		_dragging_slider = false
		_drag_slider_row = -1
		return false
	if event is InputEventMouseMotion:
		if not _dragging_slider or _drag_slider_row < 0 or _menu.listening_action != "":
			return false
		var mm := event as InputEventMouseMotion
		if (mm.button_mask & MOUSE_BUTTON_MASK_LEFT) == 0:
			_dragging_slider = false
			_drag_slider_row = -1
			return false
		return _scrub_slider(_drag_slider_row, _to_local_pos(mm.position))
	if not (event is InputEventMouseButton):
		return false
	var mb := event as InputEventMouseButton
	if not mb.pressed:
		if mb.button_index == MOUSE_BUTTON_LEFT and _dragging_slider:
			_dragging_slider = false
			_drag_slider_row = -1
			return true
		return false
	var local_pos: Vector2 = _to_local_pos(mb.position)
	if mb.button_index == MOUSE_BUTTON_LEFT:
		return handle_click(local_pos)
	if (mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN) and _cards.size() > 1 and _ctrl_count > 0:
		if _menu.listening_action != "":
			return false
		var rc: HudKit.Plate = _cards[1]
		if Rect2(rc.position, rc.size).has_point(local_pos):
			var ctrl_lo: int = _pref_count
			var ctrl_hi: int = _pref_count + _ctrl_count - 1
			var prev: int = _menu.cursor
			if prev < ctrl_lo or prev > ctrl_hi:
				_menu.cursor = clampi(prev, ctrl_lo, ctrl_hi)
			elif mb.button_index == MOUSE_BUTTON_WHEEL_UP:
				_menu.cursor = maxi(ctrl_lo, prev - 1)
			else:
				_menu.cursor = mini(ctrl_hi, prev + 1)
			if _menu.cursor != prev:
				_menu._play_sfx(TactileAudio.NAV_TICK)
			refresh()
			return true
	return false


func _gui_input(event: InputEvent) -> void:
	if handle_mouse_event(event) and is_inside_tree():
		accept_event()
