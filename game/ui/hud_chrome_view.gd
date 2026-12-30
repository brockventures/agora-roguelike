class_name HudChromeView
extends RefCounted
## HUD chrome presentation view extracted from `res://scenes/main.gd` (#229, #261).
## Owns the header (wordmark, paper tabs, stacked stat chips), the GalNet ticker strip
## + stepped wipe-in plates, the toast tray UI rows, and label/text traversal helpers.
## Follows the `FleetPanelView` pattern: holds only UI node refs, `_kit`, and value state —
## never `MainScene`, `RunController`, `M0Loop`, or `OrbitalHUD`.

## TickerLine tones by category (TickerLine.dc.html): [chip fill, chip text]. A category
## the design does not name (INSOLVENCY, SECURITY...) falls back to the severity chip.
const TICKER_TONES: Dictionary = {
	"MARKET": [HudTheme.TEAL_DARK, HudTheme.BONE],
	"REGULATION": [HudTheme.OCHRE, HudTheme.INK],
	"TRANSIT": [HudTheme.BONE, HudTheme.INK],
	"PIRACY": [HudTheme.RUST_DARK, HudTheme.BONE],
	"HAZARD": [HudTheme.RUST_DARK, HudTheme.BONE],
	"CRISIS": [HudTheme.RUST_DARK, HudTheme.BONE],
	"DEBT": [HudTheme.INK, HudTheme.BONE],
	"FILL": [HudTheme.OCHRE, HudTheme.INK],
}

const TOAST_RIGHT: float = 1264.0
const TOAST_TOP: float = 76.0
const TOAST_MAX_W: float = 460.0
const TOAST_GAP: float = 10.0
const TOAST_BORDER: float = 3.0

var header_panel: Panel = null
var ticker_panel: Panel = null
var wordmark_label: Label = null
var hdr: Dictionary = {}

var ticker_labels: Array[Label] = []
var ticker_chips: Array = []
## Per row, the plate that hides the not-yet-wiped part of a fresh line.
var ticker_wipes: Array = []
var _ticker_row_h: float = 26.0
var _ticker_view_w: float = 0.0
var _ticker_widths: Array[float] = []
var _ticker_seqs: Array[int] = []
var _ticker_wipe_fracs: Array[float] = []
var _ticker_rebuild_count: int = 0
## Ticker row wipes: headline seq -> ui_time it first showed. A line seen on the very first
## refresh counts as old; later ones wipe in.
var _wipe_born: Dictionary = {}
var _wipe_primed: bool = false

## The toast model: UI time only, never the sim clock (see ToastTray).
var toasts: ToastTray = ToastTray.new()
var toast_rows: Array = []

var _kit: HudKit = null
var _sig: Dictionary = {}
var _header_fast_key: Array = []
var _header_eval_count: int = 0
var _toast_last_anchor_top: float = -1.0
var _toast_last_modal: bool = false
var _toast_last_rm: bool = false
var _toast_transform_writes: int = 0


func clear_sig() -> void:
	_sig.clear()
	_header_fast_key = []
	_toast_last_anchor_top = -1.0


func reset_marquee_positions() -> void:
	for tl in ticker_labels:
		if tl != null and tl.position.x != 0.0:
			tl.position.x = 0.0


func reset_for_new_run() -> void:
	_wipe_born.clear()
	_wipe_primed = false
	_ticker_seqs.clear()
	_ticker_widths.clear()
	_ticker_wipe_fracs.clear()
	for _i in ticker_wipes.size():
		_ticker_wipe_fracs.append(-1.0)
	for cover in ticker_wipes:
		if cover is CanvasItem:
			(cover as CanvasItem).visible = false
	reset_marquee_positions()
	clear_sig()


# --- Header: wordmark, paper tabs, stacked stat chips ---

func build_header(p_header_panel: Panel, kit: HudKit) -> void:
	header_panel = p_header_panel
	_kit = kit
	wordmark_label = kit.label(header_panel, "Wordmark", HudTheme.ROLE_TITLE, 22, HudTheme.OCHRE)
	wordmark_label.text = tr("HUD_TITLE")
	hdr["rule"] = kit.plate(header_panel, Rect2(0, 0, 3, 56), HudTheme.INK)
	hdr["lb"] = kit.label(header_panel, "PadLB", HudTheme.ROLE_LABEL, 12, HudTheme.BONE_DIM, HORIZONTAL_ALIGNMENT_CENTER)
	hdr["rb"] = kit.label(header_panel, "PadRB", HudTheme.ROLE_LABEL, 12, HudTheme.BONE_DIM, HORIZONTAL_ALIGNMENT_CENTER)
	var tabs: Array = []
	for i in M0Loop.TAB_NAMES.size():
		var plate: HudKit.Plate = kit.plate(header_panel, Rect2(), HudTheme.PAPER, HudTheme.INK, 3.0)
		var patch: HudKit.Plate = kit.plate(header_panel, Rect2(), HudTheme.PAPER)
		var l: Label = kit.label(header_panel, "Tab%d" % i, HudTheme.ROLE_LABEL, 14, HudTheme.BONE, HORIZONTAL_ALIGNMENT_CENTER)
		tabs.append({"plate": plate, "patch": patch, "label": l})
	hdr["tabs"] = tabs
	hdr["view"] = kit.pad_glyph(header_panel, "PadView", tr("HUD_PAD_VIEW"), tr("HUD_PROMPT_MENU"), HudTheme.BONE_DIM)
	var chips: Array = []
	for key in ["CREDITS", "DEBT", "SPEED", "DOOMSDAY"]:
		var plate: HudKit.Plate = kit.plate(header_panel, Rect2(), Color(0, 0, 0, 0))
		var edge: HudKit.Plate = kit.plate(header_panel, Rect2(), HudTheme.INK)
		var cap: Label = kit.label(header_panel, "Chip%sLabel" % key, HudTheme.ROLE_LABEL, 12, HudTheme.BONE_DIM)
		var val: Label = kit.label(header_panel, "Chip%sValue" % key, HudTheme.ROLE_READOUT, 20, HudTheme.BONE)
		chips.append({"key": key, "plate": plate, "edge": edge, "label": cap, "value": val})
	hdr["chips"] = chips


func refresh_header(hud: OrbitalHUD, loop: M0Loop, onb_held: bool, round_pulse_timer: float, reduced_motion: bool) -> void:
	var rc: RunController = hud.controller if hud != null else null
	var clock_secs: int = 0
	var stage_i: int = -1
	var paused_now: bool = false
	var speed_now: int = 0
	var cr_now: int = 0
	var debt_now: int = 0
	if rc != null:
		cr_now = rc.cr
		if rc.sim_clock != null:
			paused_now = rc.sim_clock.paused
			speed_now = rc.sim_clock.speed
		if rc.doomsday != null:
			clock_secs = rc.doomsday.ticks_remaining / DoomsdayClock.DEFAULT_TICKS_PER_SECOND
			stage_i = rc.doomsday.stage
			debt_now = rc.doomsday.get_total_debt()
	var pulsing: bool = round_pulse_timer > 0.0 and not reduced_motion
	var rescue_pct: int = loop.rescue_clock_pct() if loop != null else 100
	var fast_key: Array = [
		rc.get_instance_id() if rc != null else 0,
		cr_now,
		debt_now,
		paused_now,
		speed_now,
		onb_held,
		stage_i,
		clock_secs,
		rescue_pct,
		int(loop.tab) if loop != null else -1,
		pulsing,
		Loc.current(),
		Palette.current(),
		InputRemap.active_mode,
		_kit.text_scale if _kit != null else 1.0,
	]
	if fast_key == _header_fast_key:
		return
	_header_fast_key = fast_key
	_header_eval_count += 1
	var h: Dictionary = hud.get_header_telemetry()
	var secs: int = int(h["ticks_remaining"]) / DoomsdayClock.DEFAULT_TICKS_PER_SECOND
	var stage: String = str(h["stage_name"])
	var texts: Array = [
		[tr("HUD_CHIP_CREDITS"), Loc.group_digits(int(h["cr"]))],
		[tr("HUD_CHIP_DEBT"), Loc.group_digits(int(h["total_debt"]))],
		[tr("HUD_CHIP_SPEED"), tr("ONB_HELD") if onb_held else str(h["speed_label"])],
		[tr("HUD_CHIP_DOOMSDAY") % Loc.stage(stage), "%d:%02d" % [secs / 60, secs % 60] + (" " + tr("HUD_CLOCK_SPEED") % rescue_pct if rescue_pct < 100 else "")],
	]
	var tab_names: Array = []
	for i in M0Loop.TAB_NAMES.size():
		tab_names.append(Loc.tab(i))
	if not HudKit.sig_changed(_sig, "header", [texts, tab_names, int(loop.tab), stage != "NORMAL", pulsing, Loc.current(), InputRemap.active_mode]):
		return
	wordmark_label.text = tr("HUD_TITLE")
	var chips: Array = hdr["chips"]
	var dd_chip: Dictionary = {}
	for i in chips.size():
		var c: Dictionary = chips[i]
		(c["label"] as Label).text = texts[i][0]
		(c["value"] as Label).text = texts[i][1]
		if str(c["key"]) == "DOOMSDAY":
			dd_chip = c
	var alarm: bool = stage != "NORMAL"
	if not dd_chip.is_empty():
		(dd_chip["label"] as Label).add_theme_color_override("font_color", HudTheme.BONE if alarm else HudTheme.BONE_DIM)
		var dd: HudKit.Plate = dd_chip["plate"]
		dd.fill = HudTheme.RUST_DARK if alarm else (HudTheme.TEAL_DARK if pulsing else Color(0, 0, 0, 0))
		dd.cut = HudTheme.RUST if alarm else (HudTheme.OCHRE if pulsing else Color(0, 0, 0, 0))
		dd.cut_size = 48.0
	layout_header(tab_names, int(loop.tab))


func layout_header(tab_names: Array, active_tab: int) -> void:
	# Natural chip widths first: when they cannot share the bar with the tabs, the lowest
	# priority furniture goes (the menu prompt, then the wordmark) before any chip narrows.
	var chips: Array = hdr["chips"]
	var nat: Array = []
	var total: float = 0.0
	for c in chips:
		var cl: Label = c["label"]
		var cv: Label = c["value"]
		var w: float = maxf(_kit.natural_width(cl, cl.text), _kit.natural_width(cv, cv.text)) + 32.0
		nat.append(w)
		total += w
	var wl_nat: float = _kit.natural_width(wordmark_label, wordmark_label.text)
	var wl_min: float = _kit.narrowest_width(wordmark_label, wordmark_label.text)
	var wl: float = wl_nat
	var lh: float = HudKit.line_height(wordmark_label)
	var lb: Label = hdr["lb"]
	var rb: Label = hdr["rb"]
	lb.text = InputRemap.prompt_label(M0Loop.ACT_TAB_PREV)
	rb.text = InputRemap.prompt_label(M0Loop.ACT_TAB_NEXT)
	var tab_h: float = 40.0
	var padw: float = HudKit.text_width(lb, lb.text) + 12.0
	var tabs_list: Array = hdr["tabs"]
	var tabs_text_sum: float = 0.0
	for i in M0Loop.TAB_NAMES.size():
		var tl: Label = tabs_list[i]["label"]
		tabs_text_sum += HudKit.text_width(tl, tab_names[i]) + 2.0
	var tab_pad_side: float = 28.0
	var tabs_w: float = 2.0 * (padw + 2.0) + 14.0 + tabs_text_sum + float(M0Loop.TAB_NAMES.size()) * tab_pad_side
	var view: Control = hdr["view"]
	var view_glyph: String = InputRemap.prompt_label(InputRemap.ACT_SETTINGS)
	_kit.set_pad_glyph(view, view_glyph, tr("HUD_PROMPT_MENU"), HudTheme.BONE_DIM)
	var view_full_w: float = view.size.x
	var min_chips: float = 0.0
	for k in chips.size():
		var cl_m: Label = chips[k]["label"]
		var cv_m: Label = chips[k]["value"]
		min_chips += maxf(_kit.narrowest_width(cl_m, cl_m.text), _kit.narrowest_width(cv_m, cv_m.text)) + 16.0
	var wm_x: float = 20.0
	var wm_gap: float = 20.0
	var rule_gap: float = 12.0
	var view_gap_l: float = 16.0
	var view_gap_r: float = 16.0
	var show_mark: bool = true
	var show_view: bool = true
	var view_compact: bool = false
	var start: float = wm_x + wl + wm_gap + 3.0 + rule_gap
	if start + tabs_w + view_gap_l + view_full_w + view_gap_r + total > 1276.0:
		# First narrow the wordmark down to MIN_WDTH and trim slack padding so SHORT THE SUN
		# stays visible at 130% text scale before falling back to hiding the wordmark.
		wm_x = 12.0
		wm_gap = 10.0
		rule_gap = 8.0
		tab_pad_side = 16.0
		view_gap_l = 8.0
		view_gap_r = 8.0
		var compact_tabs_w: float = 2.0 * (padw + 2.0) + tabs_text_sum + float(M0Loop.TAB_NAMES.size()) * tab_pad_side
		var wl_budget_full: float = 1276.0 - (wm_x + wm_gap + 3.0 + rule_gap + compact_tabs_w + view_gap_l + view_full_w + view_gap_r + min_chips)
		if wl_budget_full >= wl_min - 0.01:
			tabs_w = compact_tabs_w
			wl = minf(wl_nat, wl_budget_full)
			_kit.fit_text(wordmark_label, wordmark_label.text, wl)
			wordmark_label.autowrap_mode = TextServer.AUTOWRAP_OFF
			wl = _kit.text_width(wordmark_label, wordmark_label.text)
			start = wm_x + wl + wm_gap + 3.0 + rule_gap
		else:
			_kit.set_pad_glyph(view, view_glyph, "", HudTheme.BONE_DIM)
			var view_compact_w: float = view.size.x
			var wl_budget_compact: float = 1276.0 - (wm_x + wm_gap + 3.0 + rule_gap + compact_tabs_w + view_gap_l + view_compact_w + view_gap_r + min_chips)
			if wl_budget_compact >= wl_min - 0.01:
				tabs_w = compact_tabs_w
				view_compact = true
				wl = minf(wl_nat, wl_budget_compact)
				_kit.fit_text(wordmark_label, wordmark_label.text, wl)
				wordmark_label.autowrap_mode = TextServer.AUTOWRAP_OFF
				wl = _kit.text_width(wordmark_label, wordmark_label.text)
				start = wm_x + wl + wm_gap + 3.0 + rule_gap
			else:
				# Preserve the functional (VIEW) Menu prompt ahead of the decorative wordmark.
				show_mark = false
				wm_x = 20.0
				wm_gap = 20.0
				rule_gap = 12.0
				tab_pad_side = 28.0
				view_gap_l = 16.0
				view_gap_r = 16.0
				start = 20.0
				_kit.set_pad_glyph(view, view_glyph, tr("HUD_PROMPT_MENU"), HudTheme.BONE_DIM)
				if start + tabs_w + view_gap_l + view.size.x + view_gap_r + min_chips > 1276.0:
					view_compact = true
					_kit.set_pad_glyph(view, view_glyph, "", HudTheme.BONE_DIM)
				if start + tabs_w + view_gap_l + view.size.x + view_gap_r + min_chips > 1276.0:
					show_view = false
	else:
		_kit.natural_width(wordmark_label, wordmark_label.text)
	if not view_compact:
		_kit.set_pad_glyph(view, view_glyph, tr("HUD_PROMPT_MENU"), HudTheme.BONE_DIM)
	wordmark_label.visible = show_mark
	(hdr["rule"] as CanvasItem).visible = show_mark
	view.visible = show_view
	wordmark_label.position = Vector2(wm_x, 4.0 + (56.0 - lh) * 0.5)
	wordmark_label.size = Vector2(wl + 2.0, lh)
	var rule: HudKit.Plate = hdr["rule"]
	rule.position = Vector2(wm_x + wl + wm_gap, 4.0)
	var x: float = start
	lb.position = Vector2(x, 64.0 - tab_h + 3.0)
	lb.size = Vector2(padw, tab_h - 10.0)
	x += padw + 2.0
	var tabs: Array = hdr["tabs"]
	for i in tabs.size():
		var t: Dictionary = tabs[i]
		var l: Label = t["label"]
		l.text = tab_names[i]
		var w: float = HudKit.text_width(l, l.text) + tab_pad_side
		var selected: bool = i == active_tab
		var plate: HudKit.Plate = t["plate"]
		var patch: HudKit.Plate = t["patch"]
		plate.visible = selected
		patch.visible = selected
		plate.position = Vector2(x, 64.0 - tab_h)
		plate.size = Vector2(w, tab_h)
		patch.position = Vector2(x + 3.0, 56.0)
		patch.size = Vector2(w - 6.0, 8.0)
		plate.queue_redraw()
		patch.queue_redraw()
		l.add_theme_color_override("font_color", HudTheme.INK if selected else HudTheme.BONE)
		l.position = Vector2(x, 64.0 - tab_h + 3.0)
		l.size = Vector2(w, tab_h - 10.0)
		x += w + 2.0
	rb.position = Vector2(x, 64.0 - tab_h + 3.0)
	rb.size = Vector2(padw, tab_h - 10.0)
	x += padw + view_gap_l
	view.position = Vector2(x, 4.0 + (56.0 - view.size.y) * 0.5)
	var free_from: float = x + (view.size.x if show_view else 0.0) + view_gap_r
	# Chips fill from the right edge. When they would meet the tabs they give up padding first
	# (16 px a side down to 8), then narrow on the width axis, each by its own slack: a cell never
	# gets less than its text needs at the narrowest width axis, so no cell wraps or clips.
	var budget: float = 1276.0 - free_from
	var widths: Array = header_chip_widths(chips, nat, total, budget)
	var right: float = 1276.0
	for k in range(chips.size() - 1, -1, -1):
		var c: Dictionary = chips[k]
		var cl: Label = c["label"]
		var cv: Label = c["value"]
		var w: float = float(widths[k][0])
		var pad: float = float(widths[k][1])
		_kit.fit_text(cl, cl.text, w - 2.0 * pad)
		_kit.fit_text(cv, cv.text, w - 2.0 * pad)
		var lh1: float = HudKit.line_height(cl)
		var lh2: float = HudKit.line_height(cv)
		var top: float = 4.0 + (56.0 - lh1 - lh2) * 0.5
		var plate: HudKit.Plate = c["plate"]
		plate.position = Vector2(right - w, 4.0)
		plate.size = Vector2(w, 56.0)
		plate.queue_redraw()
		var edge: HudKit.Plate = c["edge"]
		edge.position = Vector2(right - w, 4.0)
		edge.size = Vector2(3.0 if k == chips.size() - 1 else 2.0, 56.0)
		cl.position = Vector2(right - w + pad, top)
		cl.size = Vector2(w - 2.0 * pad, lh1)
		cv.position = Vector2(right - w + pad, top + lh1)
		cv.size = Vector2(w - 2.0 * pad, lh2)
		right -= w


## Header stat cells as [width, side padding] each, for `budget` px. `nat` holds each cell's
## natural width with 32 px of padding; `total` is their sum.
func header_chip_widths(chips: Array, nat: Array, total: float, budget: float) -> Array:
	var out: Array = []
	if total <= budget:
		for w in nat:
			out.append([float(w), 16.0])
		return out
	var n: int = chips.size()
	var pad: float = 8.0
	var content: Array = []
	var least: Array = []
	var sum_c: float = 0.0
	var sum_l: float = 0.0
	for k in n:
		var cl: Label = chips[k]["label"]
		var cv: Label = chips[k]["value"]
		var c: float = float(nat[k]) - 32.0
		var l: float = maxf(_kit.narrowest_width(cl, cl.text), _kit.narrowest_width(cv, cv.text))
		content.append(c)
		least.append(minf(c, l))
		sum_c += c
		sum_l += minf(c, l)
	# Padding comes off first; what remains is shared by each cell's slack above its least width.
	var room: float = budget - 2.0 * pad * float(n)
	var t: float = clampf((room - sum_l) / maxf(0.001, sum_c - sum_l), 0.0, 1.0)
	if room >= sum_c:
		# Only the padding had to give: keep as much of it as fits.
		pad = clampf((budget - sum_c) / (2.0 * float(n)), 8.0, 16.0)
	for k in n:
		var cw: float = float(least[k]) + (float(content[k]) - float(least[k])) * t
		out.append([cw + 2.0 * pad, pad])
	return out


# --- Ticker: category chip + scrolling body, two lines along the map's foot ---

func build_ticker(p_ticker_panel: Panel, kit: HudKit) -> void:
	ticker_panel = p_ticker_panel
	_kit = kit
	_ticker_wipe_fracs.clear()
	for i in OrbitalHUD.TICKER_VISIBLE_LINES:
		var chip: HudKit.Plate = kit.tag(ticker_panel, "TickerChip%d" % i)
		var clip := Control.new()
		clip.name = "TickerClip%d" % i
		clip.clip_contents = true
		clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		ticker_panel.add_child(clip)
		var tl: Label = kit.label(clip, "TickerText%d" % i, HudTheme.ROLE_BODY, 16, HudTheme.INK)
		tl.autowrap_mode = TextServer.AUTOWRAP_OFF
		tl.size = Vector2(4096.0, 24.0)
		ticker_labels.append(tl)
		ticker_chips.append(chip)
		# The wipe-in: a plate in the strip's own colour over the part of the row not yet revealed.
		var cover: HudKit.Plate = kit.plate(ticker_panel, Rect2(), HudTheme.PAPER)
		cover.name = "TickerWipe%d" % i
		cover.visible = false
		ticker_wipes.append(cover)
		_ticker_wipe_fracs.append(-1.0)


## Chip colours by severity: ochre for a warning, the dark plates carry bone text at 4.5:1.
static func severity_chip(severity: String) -> Array:
	match severity.to_upper():
		"CRITICAL":
			return [HudTheme.RUST_DARK, HudTheme.BONE]
		"WARNING":
			return [HudTheme.OCHRE, HudTheme.INK]
	return [HudTheme.TEAL_DARK, HudTheme.BONE]


static func ticker_tone(category_id: String, severity: String) -> Array:
	var cat: String = category_id.to_upper()
	if TICKER_TONES.has(cat):
		return TICKER_TONES[cat]
	return severity_chip(severity)


## Refreshes the ticker strip and returns true when its height/layout changed.
func refresh_ticker(hud: OrbitalHUD, text_scale: float, ui_time: float, motion_on: bool) -> bool:
	if ticker_labels.is_empty():
		return false
	var layout_changed: bool = false
	var recent: Array = hud.get_recent_headlines(OrbitalHUD.TICKER_VISIBLE_LINES)
	var sig_items: Array = []
	for item in recent:
		sig_items.append([int(item.get("seq", -1)), str(item.get("category", "")), str(item.get("severity", "INFO")), str(item.get("text", ""))])
	if HudKit.sig_changed(_sig, "ticker_layout", [sig_items, Loc.current(), text_scale]):
		_ticker_rebuild_count += 1
		var tl0: Label = ticker_labels[0]
		var chip_w: float = 0.0
		var bodies: Array[String] = []
		_ticker_widths.clear()
		_ticker_seqs.clear()
		for i in ticker_chips.size():
			var chip: HudKit.Plate = ticker_chips[i]
			var item: Dictionary = recent[i] if i < recent.size() else {}
			var cat_id: String = str(item.get("category", ""))
			var cat_label: String = Loc.category(cat_id) if not item.is_empty() else ""
			var colors: Array = ticker_tone(cat_id, str(item.get("severity", "INFO")))
			_kit.set_tag(chip, cat_label, colors[0], colors[1], 220.0)
			chip_w = maxf(chip_w, chip.size.x)
			if i < recent.size():
				var body: String = hud.headline_text(item)
				bodies.append(body)
				_ticker_widths.append(HudKit.text_width(tl0, body))
				_ticker_seqs.append(int(item.get("seq", -1)))
		var row_h: float = maxf(26.0, HudKit.line_height(tl0) + 4.0)
		var chip_h: float = (ticker_chips[0] as HudKit.Plate).size.y
		_ticker_row_h = maxf(row_h, chip_h + 4.0)
		var strip_h: float = 8.0 + _ticker_row_h * float(ticker_labels.size())
		ticker_panel.position = Vector2(HudLayout.TICKER_RECT.position.x, HudLayout.TICKER_RECT.end.y - strip_h)
		ticker_panel.size = Vector2(HudLayout.TICKER_RECT.size.x, strip_h)
		var x0: float = 12.0 + chip_w + 10.0
		_ticker_view_w = ticker_panel.size.x - x0 - 12.0
		for i in ticker_labels.size():
			var chip: HudKit.Plate = ticker_chips[i]
			var tl: Label = ticker_labels[i]
			var clip: Control = tl.get_parent()
			var y: float = 6.0 + _ticker_row_h * float(i)
			var active_row: bool = i < bodies.size()
			chip.visible = active_row
			clip.visible = active_row
			chip.position = Vector2(12.0, y + (_ticker_row_h - chip.size.y) * 0.5)
			clip.position = Vector2(x0, y)
			clip.size = Vector2(_ticker_view_w, _ticker_row_h)
			tl.size = Vector2(4096.0, _ticker_row_h)
			tl.text = bodies[i] if active_row else ""
			_ticker_wipe_fracs[i] = -1.0
		layout_changed = true
	for i in ticker_labels.size():
		var tl: Label = ticker_labels[i]
		var y: float = 6.0 + _ticker_row_h * float(i)
		if i < _ticker_seqs.size():
			var seq: int = _ticker_seqs[i]
			var clock_t: float = float(hud._ticker_clock.get(seq, 0.0))
			var stepped_t: float = float(HudMotion.step_index(clock_t, HudMotion.FPS)) * HudMotion.STEP_S
			var next_x: float = -OrbitalHUD.marquee_offset(stepped_t, _ticker_widths[i], _ticker_view_w)
			if not is_equal_approx(tl.position.x, next_x):
				tl.position.x = next_x
			wipe_row(i, seq, y, _ticker_row_h, ui_time, motion_on)
		else:
			if tl.position.x != 0.0:
				tl.position.x = 0.0
			wipe_row(i, -1, y, _ticker_row_h, ui_time, motion_on)
	_wipe_primed = true
	return layout_changed


## Share of a ticker line revealed, in whole thirds: 0 on the line's first drawing, 1
## once its three drawings have passed (always 1 when motion is off or the line is old).
func wipe_fraction(seq: int, ui_time: float, motion_on: bool) -> float:
	if not motion_on or not _wipe_born.has(seq):
		return 1.0
	var drawings: int = HudMotion.step_index(ui_time - float(_wipe_born[seq]), HudMotion.FPS)
	return clampf(float(drawings) / float(HudMotion.WIPE_DRAWINGS), 0.0, 1.0)


## Hides the unrevealed part of ticker row `i` while its line wipes in (left to right, in
## thirds); a line that is old, a row with no line, or reduced motion shows whole.
func wipe_row(i: int, seq: int, y: float, row_h: float, ui_time: float, motion_on: bool) -> void:
	var cover: HudKit.Plate = ticker_wipes[i]
	if seq < 0:
		if cover.visible:
			cover.visible = false
		_ticker_wipe_fracs[i] = 1.0
		return
	if not _wipe_born.has(seq):
		_wipe_born[seq] = ui_time if _wipe_primed else -1.0e9
		if _wipe_born.size() > 64:
			for k in _wipe_born.keys():
				if int(k) < seq - 32:
					_wipe_born.erase(k)
	var f: float = wipe_fraction(seq, ui_time, motion_on)
	var show: bool = f < 1.0
	if cover.visible == show and is_equal_approx(_ticker_wipe_fracs[i], f):
		return
	_ticker_wipe_fracs[i] = f
	cover.visible = show
	if not show:
		return
	var sb: StyleBox = ticker_panel.get_theme_stylebox("panel")
	cover.fill = (sb as StyleBoxFlat).bg_color if sb is StyleBoxFlat else HudTheme.PAPER
	var left: float = 12.0
	var span: float = ticker_panel.size.x - 24.0
	var edge: float = left + span * f
	cover.position = Vector2(edge, y)
	cover.size = Vector2(maxf(0.0, ticker_panel.size.x - 4.0 - edge), row_h)
	cover.queue_redraw()


# --- Toasts: trading fills, rejected orders and GalNet alerts (Toast.dc.html) ---

func build_toasts(hud_container: Control, kit: HudKit) -> void:
	_kit = kit
	for i in ToastTray.MAX_VISIBLE:
		var host := Control.new()
		host.name = "Toast%d" % i
		host.mouse_filter = Control.MOUSE_FILTER_IGNORE
		host.focus_mode = Control.FOCUS_NONE
		host.visible = false
		hud_container.add_child(host)
		var shadow: HudKit.Plate = kit.plate(host, Rect2(), HudTheme.INK)
		var frame: HudKit.Plate = kit.plate(host, Rect2(), HudTheme.INK)
		var chip: HudKit.Plate = kit.plate(frame, Rect2(), HudTheme.OCHRE)
		var kind: Label = kit.label(chip, "ToastKind%d" % i, HudTheme.ROLE_LABEL, 12, HudTheme.INK, HORIZONTAL_ALIGNMENT_CENTER)
		var body: HudKit.Plate = kit.plate(frame, Rect2(), HudTheme.BONE)
		var text: Label = kit.label(body, "ToastText%d" % i, HudTheme.ROLE_HINT, 15, HudTheme.INK)
		text.autowrap_mode = TextServer.AUTOWRAP_OFF
		toast_rows.append({"host": host, "shadow": shadow, "frame": frame, "chip": chip, "kind": kind, "body": body, "text": text})


## A trading fill becomes a FILLED toast and a GalNet warning or critical alert a NOTICE
## toast. Presentation only: the headline was already posted by the sim-side code.
func on_headline_toast(item: Dictionary, hud: OrbitalHUD) -> void:
	var key: String = str(item.get("key", ""))
	if key == "HL_FILL":
		toasts.push(ToastTray.KIND_FILLED, Loc.format("TOAST_FILL", item["args"]))
	elif key == "HL_RESCUE_REFUSED":
		toasts.push(ToastTray.KIND_REJECTED, hud.headline_text(item))  # the Rescue Project refused a delivery, and why
	elif key == "HL_RESCUE_DELIVER":
		toasts.push(ToastTray.KIND_FILLED, hud.headline_text(item))
	elif key == "HL_RESCUE_PHASE" or key == "HL_RESCUE_OPEN":
		toasts.push(ToastTray.KIND_INFO, hud.headline_text(item))  # a phase is a toast and a ticker line, never a modal
	elif ["WARNING", "CRITICAL"].has(str(item.get("severity", ""))):
		toasts.push(ToastTray.KIND_INFO, hud.headline_text(item))


func on_rejected_toast(hud: OrbitalHUD) -> void:
	var msg: String = hud.gamepad_focus.get_rejection_message()
	if msg != "":
		toasts.push(ToastTray.KIND_REJECTED, msg)


static func toast_kind_style(kind: String) -> Array:
	match kind:
		ToastTray.KIND_REJECTED:
			return ["TOAST_REJECTED", HudTheme.RUST_DARK, HudTheme.BONE]
		ToastTray.KIND_INFO:
			return ["TOAST_NOTICE", HudTheme.TEAL_DARK, HudTheme.BONE]
	return ["TOAST_FILLED", HudTheme.OCHRE, HudTheme.INK]


func refresh_toasts(modal_has_focus: bool, text_scale: float, reduced_motion: bool, anchor_top: float = TOAST_TOP) -> void:
	var live: Array = toasts.toasts
	var sig: Array = [Loc.current(), text_scale]
	for t in live:
		sig.append([t["kind"], t["text"]])
	var relayout: bool = HudKit.sig_changed(_sig, "toasts", sig)
	var anchor_changed: bool = not is_equal_approx(anchor_top, _toast_last_anchor_top) or modal_has_focus != _toast_last_modal or reduced_motion != _toast_last_rm
	_toast_last_anchor_top = anchor_top
	_toast_last_modal = modal_has_focus
	_toast_last_rm = reduced_motion
	var y: float = anchor_top
	for i in toast_rows.size():
		var r: Dictionary = toast_rows[i]
		var host: Control = r["host"]
		var should_vis: bool = i < live.size() and not modal_has_focus
		var vis_changed: bool = host.visible != should_vis
		if vis_changed:
			host.visible = should_vis
		if i >= live.size() or not should_vis:
			continue
		var t: Dictionary = live[i]
		var kind_l: Label = r["kind"]
		var text_l: Label = r["text"]
		var chip: HudKit.Plate = r["chip"]
		var body: HudKit.Plate = r["body"]
		var frame: HudKit.Plate = r["frame"]
		var shadow: HudKit.Plate = r["shadow"]
		var style: Array = toast_kind_style(str(t["kind"]))
		var did_layout: bool = relayout or host.size == Vector2.ZERO
		if did_layout:
			kind_l.text = tr(str(style[0]))
			kind_l.add_theme_color_override("font_color", style[2])
			chip.fill = style[1]
			chip.queue_redraw()
			var kw: float = _kit.natural_width(kind_l, kind_l.text) + 20.0
			var tmax: float = TOAST_MAX_W - kw - 3.0 * TOAST_BORDER - 24.0
			var tw: float = _kit.fit_text(text_l, str(t["text"]), tmax)
			var wraps: bool = text_l.autowrap_mode != TextServer.AUTOWRAP_OFF
			var th: float = HudKit.wrapped_height(text_l, str(t["text"]), tmax) if wraps else HudKit.line_height(text_l)
			# Always a wrapping label (a one-line text is given its own width plus slack), so a
			# line that needs the second row really wraps.
			text_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			text_l.vertical_alignment = VERTICAL_ALIGNMENT_TOP
			# The label's cached minimum width is still the unwrapped line's until it re-shapes;
			# size would be clamped up to it.
			HudKit.refresh_theme(text_l)
			var h: float = th + 12.0 + 2.0 * TOAST_BORDER
			var w: float = kw + 3.0 * TOAST_BORDER + tw + 24.0
			frame.size = Vector2(w, h)
			shadow.position = HudTheme.SHADOW_OFFSET
			shadow.size = frame.size
			chip.position = Vector2(TOAST_BORDER, TOAST_BORDER)
			chip.size = Vector2(kw, h - 2.0 * TOAST_BORDER)
			kind_l.position = Vector2.ZERO
			kind_l.size = chip.size
			body.position = Vector2(2.0 * TOAST_BORDER + kw, TOAST_BORDER)
			body.size = Vector2(w - 3.0 * TOAST_BORDER - kw, h - 2.0 * TOAST_BORDER)
			text_l.position = Vector2(12.0, 6.0)
			text_l.size = Vector2(tmax if wraps else tw + 4.0, th)
			host.size = frame.size + HudTheme.SHADOW_OFFSET
			frame.queue_redraw()
			body.queue_redraw()
		if anchor_top > TOAST_TOP and y + host.size.y > HudLayout.VIEWPORT.y - 8.0:
			host.visible = false
			continue
		var step: int = -1 if reduced_motion else ToastTray.anim_step(float(t["age"]))
		var last_step: int = int(host.get_meta("toast_anim_step", -99))
		if did_layout or anchor_changed or vis_changed or step >= 0 or last_step != step:
			var want_pos := Vector2(TOAST_RIGHT - frame.size.x - HudTheme.SHADOW_OFFSET.x, y)
			var want_pivot: Vector2 = frame.size * 0.5
			var want_scale: Vector2 = Vector2.ONE
			if not reduced_motion:
				if str(t["kind"]) == ToastTray.KIND_REJECTED:
					want_pos.x += ToastTray.shake_offset(step)
				else:
					want_scale = Vector2.ONE * ToastTray.pop_scale(step)
			if host.position != want_pos:
				host.position = want_pos
				_toast_transform_writes += 1
			if host.pivot_offset != want_pivot:
				host.pivot_offset = want_pivot
				_toast_transform_writes += 1
			if host.scale != want_scale:
				host.scale = want_scale
				_toast_transform_writes += 1
			host.set_meta("toast_anim_step", step)
		y += frame.size.y + TOAST_GAP


# --- Label & panel text traversal helpers ---

## The text of the visible labels under `root`, one per line, in node order: what a
## player reads on that part of the screen.
static func panel_text(root: Node) -> String:
	var out: PackedStringArray = []
	collect_text(root, out)
	return "\n".join(out)


static func collect_text(n: Node, out: PackedStringArray) -> void:
	for c in n.get_children():
		if c is CanvasItem and not (c as CanvasItem).visible:
			continue
		if c is Label and (c as Label).text != "":
			out.append((c as Label).text)
		collect_text(c, out)


## Whether a registry label is on screen: it and every ancestor up to the HUD container visible.
static func label_shown(l: Label, hud_container: Control) -> bool:
	var n: Node = l
	while n != null and n != hud_container:
		if n is CanvasItem and not (n as CanvasItem).visible:
			return false
		n = n.get_parent()
	return true
