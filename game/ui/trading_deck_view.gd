class_name TradingDeckView
extends RefCounted
## Trading deck presentation view extracted from `res://scenes/main.gd` (#229, #261).
## Owns the order ladder (depth bars + focus bar), order ticket (+ pad prompts & fill flash),
## crisis art card + desk notes, and the Market tab quote board.
## Follows the `FleetPanelView` / `HudChromeView` pattern: holds only UI node refs, `_kit`,
## and value state — never `MainScene`, `RunController`, `M0Loop`, or `OrbitalHUD`.

const HUD_TEXT_COLOR := HudTheme.BONE
const PAPER_TEXT_COLOR := HudTheme.INK
const FOCUS_BAR_PAPER_FILL := HudTheme.OCHRE
const FOCUS_BAR_PAPER_EDGE := HudTheme.INK
## Clear space between the ladder title and its R-STICK hint (the title wraps or narrows into
## what is left, so the two never touch, even at the 130% pseudo-locale).
const LADDER_TITLE_GAP: float = 24.0
## Label metadata flag: this label sits in a view that scrolls when its content is taller.
const SCROLLS_META: String = "scrolls_vertically"

var sidebar_panel: Panel = null
var ticket_panel: Panel = null
var card_panel: Panel = null
var market_modal: Panel = null
var sidebar_focus_bar: ColorRect = null
var market_highlight: ColorRect = null

var ladder: Dictionary = {}
var _ladder_dirty: bool = true
var _ladder_fast_key_cache: Array = []
var _ladder_eval_count: int = 0

var ticket: Dictionary = {}
var _ticket_dirty: bool = true
var _ticket_fast_key_cache: Array = []
var _ticket_eval_count: int = 0

var card: Dictionary = {}
var _card_dirty: bool = true
var _card_fast_key_cache: Array = []
var _card_rebuild_count: int = 0

var board: Dictionary = {}
var _board_dirty: bool = true
var _board_fast_key_cache: Array = []
var _board_eval_count: int = 0
var _board_park_sig: Array = []

## Quantized 3-step trade fill flash on the order ticket.
var _trade_flash_born: float = -1.0
var _trade_flash_side: String = ""
var _last_trade_flash_alpha: float = 0.0

var _kit: HudKit = null
var _sig: Dictionary = {}


func clear_sig() -> void:
	_sig.clear()
	_board_park_sig = []


func mark_dirty() -> void:
	_card_dirty = true
	_ladder_dirty = true
	_ticket_dirty = true
	_board_dirty = true


func _changed(key: String, value: Variant) -> bool:
	var h: int = hash(value)
	if _sig.has(key) and int(_sig[key]) == h:
		return false
	_sig[key] = h
	return true


static func make_panel(panel_name: String, rect: Rect2, variation: String) -> Panel:
	var p := Panel.new()
	p.name = panel_name
	HudTheme.style_panel(p, variation)
	p.position = rect.position
	p.size = rect.size
	return p


## High-contrast track colour behind a bid/ask depth bar (WCAG 1.4.11 >= 3.0:1).
## Uses SLATE for bright Okabe-Ito colorblind fills (5.42..9.46:1) and PAPER for
## dark default fills (3.91..4.03:1).
static func depth_bar_track(fill: Color) -> Color:
	return HudTheme.SLATE if HudTheme.contrast(fill, HudTheme.SLATE) >= HudTheme.contrast(fill, HudTheme.PAPER) else HudTheme.PAPER


## Floats a map panel just under the map status text (so neither hides the other),
## clamped in both position and height so its bottom never overlaps ticker_panel.
static func park_below_map_status(p: Panel, ticker_panel: Panel, map_label: Label) -> void:
	var min_y: float = HudLayout.MAP_RECT.position.y + 4.0
	var max_h: float = maxf(64.0, ticker_panel.position.y - 6.0 - min_y)
	var next_h: float = minf(p.size.y, max_h)
	if not is_equal_approx(p.size.y, next_h):
		p.size.y = next_h
	var top: float = HudLayout.MAP_RECT.position.y + map_label.position.y + map_label.size.y + 8.0
	var limit: float = ticker_panel.position.y - p.size.y - 6.0
	var want_y: float = maxf(top, HudLayout.BOARD_RECT.position.y) if top <= limit else limit
	var next_y: float = clampf(want_y, min_y, maxf(min_y, limit))
	if not is_equal_approx(p.position.y, next_y):
		p.position.y = next_y


static func active_crises(loop: M0Loop) -> Array:
	if loop == null or loop.crisis_deck == null:
		return []
	return loop.crisis_deck.active


# --- Order ladder: depth-bar rows with a glyph and a word (colour never alone) ---

func build_ladder(p_sidebar_panel: Panel, kit: HudKit) -> void:
	sidebar_panel = p_sidebar_panel
	_kit = kit
	var p: Panel = sidebar_panel
	sidebar_focus_bar = HudTheme.make_focus_bar(p, FOCUS_BAR_PAPER_FILL, FOCUS_BAR_PAPER_EDGE)
	ladder["title"] = kit.label(p, "LadderTitle", HudTheme.ROLE_TITLE, 18, PAPER_TEXT_COLOR)
	ladder["hint"] = kit.label(p, "LadderHint", HudTheme.ROLE_LABEL, 12, HudTheme.RUST_DARK, HORIZONTAL_ALIGNMENT_RIGHT)
	ladder["rule_top"] = kit.plate(p, Rect2(), HudTheme.INK)
	ladder["rule_l"] = kit.plate(p, Rect2(), HudTheme.INK)
	ladder["rule_r"] = kit.plate(p, Rect2(), HudTheme.INK)
	ladder["spread"] = kit.label(p, "LadderSpread", HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_CENTER)
	ladder["more_asks"] = kit.label(p, "LadderMoreAsks", HudTheme.ROLE_LABEL, 12, HudTheme.RUST_DARK)
	ladder["more_bids"] = kit.label(p, "LadderMoreBids", HudTheme.ROLE_LABEL, 12, HudTheme.TEAL_DARK, HORIZONTAL_ALIGNMENT_RIGHT)
	var rows: Array = []
	for i in GamepadFocus.MAX_LADDER_DEPTH * 2:
		var bar: HudKit.Plate = kit.plate(p, Rect2(), HudTheme.PAPER, HudTheme.INK, 2.0)
		var row: Dictionary = {
			"marker": kit.label(p, "LadderMarker%d" % i, HudTheme.ROLE_LABEL, 14, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_CENTER),
			"tag": kit.tag(p, "LadderSide%d" % i),
			"price": kit.label(p, "LadderPrice%d" % i, HudTheme.ROLE_READOUT, 17, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_RIGHT),
			"bar": bar,
			"qty": kit.label(p, "LadderQty%d" % i, HudTheme.ROLE_READOUT, 15, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_RIGHT),
			"maker": kit.tag(p, "LadderMaker%d" % i),
		}
		rows.append(row)
	ladder["rows"] = rows
	ladder["shape"] = [0, 0]


## Ladder row chip naming the level's maker (e.g. "TITAN"). Only with a world
## attached: without one every level is Ares Heavy's and the tag is noise.
static func maker_chip(row: Dictionary, loop: M0Loop) -> String:
	var id: String = str(row.get("maker", ""))
	if id == "" or loop == null or loop.market.world == null:
		return ""
	return Loc.maker_tag(id, Loc.maker_name(id, loop.market.world))


func ladder_fast_key(controller: RunController, hud: OrbitalHUD, loop: M0Loop, modal_has_focus: bool, text_scale: float) -> Array:
	var f: GamepadFocus = hud.gamepad_focus
	var on_ladder: bool = f.current_zone == GamepadFocus.Zone.ORDER_BOOK and not modal_has_focus
	var mkt: StationMarket = loop.market if loop != null else null
	var world_id: int = mkt.world.get_instance_id() if (mkt != null and mkt.world != null) else 0
	return [
		controller.get_instance_id() if controller != null else 0,
		hud.get_market_version(),
		mkt.get_instance_id() if mkt != null else 0,
		world_id,
		hud.active_station,
		hud.active_commodity,
		int(f.active_side),
		f.ladder_index,
		on_ladder,
		Palette.current(),
		Loc.current(),
		text_scale,
		InputRemap.active_mode,
		controller.get_current_round() if controller != null else 0,
	]


func refresh_ladder(controller: RunController, hud: OrbitalHUD, loop: M0Loop, modal_has_focus: bool, text_scale: float) -> bool:
	var fast_key: Array = ladder_fast_key(controller, hud, loop, modal_has_focus, text_scale)
	if not _ladder_dirty and fast_key == _ladder_fast_key_cache:
		return false
	_ladder_dirty = false
	_ladder_fast_key_cache = fast_key
	_ladder_eval_count += 1
	var lad_data: Dictionary = hud.get_order_book_ladder()
	var asks: Array = lad_data["asks"]
	var bids: Array = lad_data["bids"]
	var f: GamepadFocus = hud.gamepad_focus
	var buying: bool = f.active_side == GamepadFocus.OrderSide.BUY
	var shape: Array = ladder["shape"]
	shape[0] = asks.size()
	shape[1] = bids.size()
	var on_ladder: bool = f.current_zone == GamepadFocus.Zone.ORDER_BOOK and asks.size() + bids.size() > 0 and not modal_has_focus
	var makers: Array = []
	for r in asks:
		makers.append(maker_chip(r, loop))
	for r in bids:
		makers.append(maker_chip(r, loop))
	var maker_name: String = Loc.maker_name(loop.market.maker_for(hud.active_station), loop.market.world)
	var lad_sig: Array = [float(lad_data["spread"]), asks.size(), bids.size(), buying, f.ladder_index, on_ladder, hud.active_station, hud.active_commodity, maker_name, Palette.current(), Loc.current(), InputRemap.active_mode, text_scale]
	for r in asks:
		lad_sig.append(float(r["price"]))
		lad_sig.append(int(r["quantity"]))
		lad_sig.append(str(r.get("maker", "")))
	for r in bids:
		lad_sig.append(float(r["price"]))
		lad_sig.append(int(r["quantity"]))
		lad_sig.append(str(r.get("maker", "")))
	if not _changed("ladder", lad_sig):
		return false
	var rows: Array = ladder["rows"]
	var title: Label = ladder["title"]
	var hint: Label = ladder["hint"]
	var tight: bool = text_scale > 1.0
	var inner_w: float = sidebar_panel.size.x - 2.0 * HudLayout.BORDER
	var x0: float = HudLayout.BORDER
	# Title row.
	var title_text: String = tr("HUD_LADDER_TITLE") % [Loc.commodity(hud.active_commodity).to_upper(), maker_name]
	hint.text = tr("HUD_LADDER_HINT") if InputRemap.active_mode == InputRemap.InputMode.GAMEPAD else ("‹ %s ›" % InputRemap.prompt_label("commodity"))
	var hw: float = _kit.natural_width(hint, hint.text)
	var tw: float = _kit.fit_text(title, title_text, inner_w - 2.0 * HudLayout.PAD - hw - LADDER_TITLE_GAP)
	var title_pad_v: float = 4.0 if tight else 12.0
	var title_h: float = maxf(28.0 if tight else 36.0, HudKit.line_height(title) + title_pad_v)
	title.position = Vector2(x0 + HudLayout.PAD, x0 + (title_h - HudKit.line_height(title)) * 0.5)
	title.size = Vector2(tw + 2.0, HudKit.line_height(title))
	if title.autowrap_mode != TextServer.AUTOWRAP_OFF:
		var tbox: float = inner_w - 2.0 * HudLayout.PAD - hw - LADDER_TITLE_GAP
		var twh: float = HudKit.wrapped_height(title, title_text, tbox)
		title_h = maxf(title_h, twh + title_pad_v)
		title.position = Vector2(x0 + HudLayout.PAD, x0 + (title_h - twh) * 0.5)
		title.size = Vector2(tbox, twh)
	var hh: float = HudKit.line_height(hint)
	hint.position = Vector2(x0 + inner_w - HudLayout.PAD - hw, x0 + (title_h - hh) * 0.5)
	hint.size = Vector2(hw, hh)
	var rt: HudKit.Plate = ladder["rule_top"]
	rt.position = Vector2(x0, x0 + title_h)
	rt.size = Vector2(inner_w, 2.0)
	# Row geometry from the text scale: how many levels fit each side of the spread.
	var first: Label = rows[0]["price"]
	var min_row_lh: float = HudKit.line_height(first)
	var row_h: float = maxf(24.0, min_row_lh + 4.0) if tight else maxf(28.0, min_row_lh + 8.0)
	var row_gap: float = 1.0 if tight else 2.0
	var spread_l: Label = ladder["spread"]
	var rule_h: float = maxf(18.0, HudKit.line_height(spread_l) + 1.0) if tight else maxf(22.0, HudKit.line_height(spread_l) + 6.0)
	var y0: float = x0 + title_h + 2.0 + (1.0 if tight else 6.0)
	var avail: float = sidebar_panel.size.y - HudLayout.BORDER - (1.0 if tight else 6.0) - y0 - rule_h
	if tight and int(floor(avail / (2.0 * (row_h + row_gap)))) < 3:
		row_h = maxf(min_row_lh, floorf(avail / 6.0) - row_gap)
	var k: int = clampi(int(floor(avail / (2.0 * (row_h + row_gap)))), 1, GamepadFocus.MAX_LADDER_DEPTH)
	# The window follows the cursor on the active side; the other side shows top of book.
	var off_a: int = maxi(0, mini(f.ladder_index - k + 1, asks.size() - k)) if buying else 0
	var off_b: int = 0 if buying else maxi(0, mini(f.ladder_index - k + 1, bids.size() - k))
	var shown_a: int = clampi(asks.size() - off_a, 0, k)
	var shown_b: int = clampi(bids.size() - off_b, 0, k)
	# Column widths from the widest text in each column.
	var w_tag: float = 0.0
	for s in [Palette.ASK_GLYPH + " " + tr("HUD_SIDE_ASK"), Palette.BID_GLYPH + " " + tr("HUD_SIDE_BID")]:
		w_tag = maxf(w_tag, _kit.natural_width(rows[0]["tag"].get_meta("text"), s) + 12.0)
	var w_price: float = _kit.natural_width(first, "9999.9")
	var w_qty: float = _kit.natural_width(rows[0]["qty"], tr("HUD_LADDER_QTY") % 999)
	var w_maker: float = 0.0
	for m in makers:
		if m != "":
			w_maker = maxf(w_maker, _kit.natural_width(rows[0]["maker"].get_meta("text"), m) + 12.0)
	w_maker = minf(w_maker, 96.0)
	var w_mark: float = maxf(14.0, _kit.natural_width(rows[0]["marker"], tr("HUD_LADDER_MARKER")) + 2.0)
	var row_x: float = x0 + 4.0
	var row_w: float = inner_w - 8.0
	var gap: float = 8.0
	var cols_w: float = 8.0 + w_mark + gap + w_tag + gap + w_price + gap + w_qty + (gap + w_maker if w_maker > 0.0 else 0.0) + gap + 8.0
	var w_bar: float = maxf(24.0, row_w - cols_w)
	var maxq: float = 1.0
	for r in asks + bids:
		maxq = maxf(maxq, float(r["quantity"]))
	var spread_y: float = y0 + float(k) * (row_h + row_gap)
	for i in rows.size():
		var is_ask: bool = i < GamepadFocus.MAX_LADDER_DEPTH
		var slot: int = i if is_ask else i - GamepadFocus.MAX_LADDER_DEPTH
		var row: Dictionary = rows[i]
		var data: Dictionary = {}
		var absolute: int = -1
		var y: float = 0.0
		if is_ask:
			# Asks print best-last above the spread: slot s from the top shows the (k-1-s)th level.
			var depth: int = k - 1 - slot
			if slot < k and off_a + depth < asks.size() and depth < shown_a:
				absolute = off_a + depth
				data = asks[absolute]
			y = y0 + float(slot) * (row_h + row_gap)
		else:
			if slot < k and off_b + slot < bids.size() and slot < shown_b:
				absolute = off_b + slot
				data = bids[absolute]
			y = spread_y + rule_h + float(slot) * (row_h + row_gap)
		var show: bool = not data.is_empty()
		for key in ["marker", "tag", "price", "bar", "qty", "maker"]:
			(row[key] as CanvasItem).visible = show
		if not show:
			continue
		var col: Color = Palette.ask_color() if is_ask else Palette.bid_color()
		var cursor: bool = absolute == f.ladder_index and (buying == is_ask)
		var x: float = row_x + 8.0
		var mk: Label = row["marker"]
		mk.text = tr("HUD_LADDER_MARKER") if cursor else ""
		mk.position = Vector2(x, y)
		mk.size = Vector2(w_mark, row_h)
		x += w_mark + gap
		var tag: HudKit.Plate = row["tag"]
		var side_text: String = (Palette.ASK_GLYPH + " " + tr("HUD_SIDE_ASK")) if is_ask else (Palette.BID_GLYPH + " " + tr("HUD_SIDE_BID"))
		_kit.set_tag(tag, side_text, col, HudTheme.ink_on(col), w_tag, w_tag)
		tag.position = Vector2(x, y + (row_h - tag.size.y) * 0.5)
		x += w_tag + gap
		var pr: Label = row["price"]
		pr.text = "%.1f" % float(data["price"])
		pr.position = Vector2(x, y)
		pr.size = Vector2(w_price, row_h)
		x += w_price + gap
		var bar: HudKit.Plate = row["bar"]
		var bar_h: float = minf(14.0, row_h - 4.0)
		bar.position = Vector2(x, y + (row_h - bar_h) * 0.5)
		bar.size = Vector2(w_bar, bar_h)
		bar.fill = depth_bar_track(col)
		bar.bar_frac = float(data["quantity"]) / maxq
		bar.bar_color = col
		bar.queue_redraw()
		x += w_bar + gap
		var q: Label = row["qty"]
		q.text = tr("HUD_LADDER_QTY") % int(data["quantity"])
		q.position = Vector2(x, y)
		q.size = Vector2(w_qty, row_h)
		x += w_qty + gap
		var mt: HudKit.Plate = row["maker"]
		var mtext: String = str(makers[absolute if is_ask else asks.size() + absolute])
		mt.visible = mtext != ""
		if mtext != "":
			_kit.set_tag(mt, mtext, HudTheme.SLATE, HudTheme.BONE, w_maker, 0.0)
			mt.position = Vector2(x, y + (row_h - mt.size.y) * 0.5)
		# The cursor row: the focus bar goes under it when the ladder owns the gamepad.
		if cursor:
			ladder["cursor_rect"] = Rect2(row_x, y, row_w, row_h)
	# The spread rule with the hidden-level counters at its ends.
	var hidden_a: int = asks.size() - (off_a + shown_a)
	var hidden_b: int = bids.size() - (off_b + shown_b)
	var more_a: Label = ladder["more_asks"]
	var more_b: Label = ladder["more_bids"]
	more_a.text = tr("HUD_LADDER_MORE_ASKS") % hidden_a if hidden_a > 0 else ""
	more_b.text = tr("HUD_LADDER_MORE_BIDS") % hidden_b if hidden_b > 0 else ""
	spread_l.text = tr("HUD_LADDER_SPREAD") % float(lad_data["spread"])
	var sw: float = _kit.natural_width(spread_l, spread_l.text)
	var mw: float = maxf(_kit.natural_width(more_a, tr("HUD_LADDER_MORE_ASKS") % 99), _kit.natural_width(more_b, tr("HUD_LADDER_MORE_BIDS") % 99))
	var lh: float = HudKit.line_height(spread_l)
	var cy: float = spread_y + (rule_h - lh) * 0.5
	more_a.position = Vector2(row_x + 8.0, cy)
	more_a.size = Vector2(mw, lh)
	more_b.position = Vector2(row_x + row_w - 8.0 - mw, cy)
	more_b.size = Vector2(mw, lh)
	spread_l.position = Vector2(row_x + (row_w - sw) * 0.5, cy)
	spread_l.size = Vector2(sw, lh)
	var left_a: float = row_x + 8.0 + mw + 8.0
	var left_b: float = row_x + (row_w - sw) * 0.5 - 8.0
	var rl: HudKit.Plate = ladder["rule_l"]
	var rr: HudKit.Plate = ladder["rule_r"]
	rl.position = Vector2(left_a, spread_y + rule_h * 0.5 - 1.0)
	rl.size = Vector2(maxf(0.0, left_b - left_a), 2.0)
	var right_a: float = row_x + (row_w + sw) * 0.5 + 8.0
	var right_b: float = row_x + row_w - 8.0 - mw - 8.0
	rr.position = Vector2(right_a, spread_y + rule_h * 0.5 - 1.0)
	rr.size = Vector2(maxf(0.0, right_b - right_a), 2.0)
	ladder["on_ladder"] = on_ladder
	ladder["layout_rows"] = k
	return true


## Places the gamepad focus bar under the cursor row.
func update_ladder_focus() -> void:
	var shape: Array = ladder["shape"]
	var on: bool = bool(ladder.get("on_ladder", false)) and shape[0] + shape[1] > 0
	sidebar_focus_bar.visible = on and ladder.has("cursor_rect")
	if sidebar_focus_bar.visible:
		var r: Rect2 = ladder["cursor_rect"]
		if Rect2(sidebar_focus_bar.position, sidebar_focus_bar.size) != r:
			HudTheme.place_focus_bar(sidebar_focus_bar, r)


# --- Order ticket: BUY / SELL, quantity, total and cargo, pad prompts ---

func build_ticket(p_ticket_panel: Panel, kit: HudKit) -> void:
	ticket_panel = p_ticket_panel
	_kit = kit
	var p: Panel = ticket_panel
	var flash := ColorRect.new()
	flash.name = "TicketFlash"
	flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	flash.focus_mode = Control.FOCUS_NONE
	flash.visible = false
	p.add_child(flash)
	ticket["flash"] = flash
	ticket["title"] = kit.label(p, "TicketTitle", HudTheme.ROLE_TITLE, 18, HudTheme.BONE)
	ticket["lt"] = kit.pad_glyph(p, "PadLT", tr("HUD_PAD_LT"), "", HudTheme.BONE)
	ticket["rt"] = kit.pad_glyph(p, "PadRT", tr("HUD_PAD_RT"), "", HudTheme.BONE)
	ticket["station"] = kit.label(p, "TicketStation", HudTheme.ROLE_LABEL, 12, HudTheme.BONE_DIM, HORIZONTAL_ALIGNMENT_CENTER)
	ticket["seg"] = kit.plate(p, Rect2(), HudTheme.INK, HudTheme.INK, 3.0)
	ticket["buy"] = kit.plate(p, Rect2(), HudTheme.OCHRE, HudTheme.INK, 2.0)
	ticket["sell"] = kit.plate(p, Rect2(), HudTheme.INK)
	ticket["buy_l"] = kit.label(p, "TicketBuy", HudTheme.ROLE_LABEL, 15, HudTheme.INK, HORIZONTAL_ALIGNMENT_CENTER)
	ticket["sell_l"] = kit.label(p, "TicketSell", HudTheme.ROLE_LABEL, 15, HudTheme.BONE_DIM, HORIZONTAL_ALIGNMENT_CENTER)
	ticket["qty_l"] = kit.label(p, "TicketQtyLabel", HudTheme.ROLE_LABEL, 12, HudTheme.BONE_DIM)
	ticket["qty_v"] = kit.label(p, "TicketQtyValue", HudTheme.ROLE_READOUT, 24, HudTheme.BONE)
	ticket["total_l"] = kit.label(p, "TicketTotalLabel", HudTheme.ROLE_LABEL, 12, HudTheme.BONE_DIM, HORIZONTAL_ALIGNMENT_RIGHT)
	ticket["total_v"] = kit.label(p, "TicketTotalValue", HudTheme.ROLE_READOUT, 20, HudTheme.BONE, HORIZONTAL_ALIGNMENT_RIGHT)
	ticket["stock_l"] = kit.label(p, "TicketStockLabel", HudTheme.ROLE_LABEL, 12, HudTheme.BONE_DIM)
	ticket["stock_v"] = kit.label(p, "TicketStockValue", HudTheme.ROLE_READOUT, 16, HudTheme.BONE)
	ticket["hold_l"] = kit.label(p, "TicketHoldLabel", HudTheme.ROLE_LABEL, 12, HudTheme.BONE_DIM, HORIZONTAL_ALIGNMENT_RIGHT)
	ticket["hold_v"] = kit.label(p, "TicketHoldValue", HudTheme.ROLE_READOUT, 16, HudTheme.BONE, HORIZONTAL_ALIGNMENT_RIGHT)
	var prompts_arr: Array = []
	for i in 4:
		prompts_arr.append(kit.pad_glyph(p, "Prompt%d" % i, "", "", HudTheme.BONE))
	ticket["prompts"] = prompts_arr


## Starts a 3-drawing quantized fill flash on the order ticket (no-op when settled or reduced_motion).
func trigger_trade_flash(side: String, ui_time: float, motion_on: bool, reduced_motion: bool) -> void:
	_trade_flash_side = side.to_upper()
	_trade_flash_born = ui_time if motion_on else -1.0
	apply_trade_flash(ui_time, motion_on, reduced_motion)


## Quantized 3-step alpha in [0.0, 1.0] for the active trade fill flash.
func trade_flash_alpha(ui_time: float, motion_on: bool, reduced_motion: bool) -> float:
	if not motion_on or _trade_flash_born < 0.0:
		return 0.0
	return HudMotion.flash_alpha(ui_time - _trade_flash_born, HudMotion.FLASH_DURATION_S, reduced_motion)


func apply_trade_flash(ui_time: float, motion_on: bool, reduced_motion: bool) -> void:
	if ticket_panel == null or not ticket.has("flash"):
		return
	var flash_rect: ColorRect = ticket["flash"]
	var a: float = trade_flash_alpha(ui_time, motion_on, reduced_motion)
	if _trade_flash_born >= 0.0 and (not motion_on or ui_time - _trade_flash_born >= HudMotion.FLASH_DURATION_S):
		_trade_flash_born = -1.0
		a = 0.0
	if is_equal_approx(a, _last_trade_flash_alpha) and flash_rect.visible == (a > 0.0):
		return
	_last_trade_flash_alpha = a
	flash_rect.visible = a > 0.0
	if flash_rect.visible:
		var base_col: Color = HudTheme.TEAL if _trade_flash_side == "BUY" else HudTheme.OCHRE
		flash_rect.position = Vector2(HudLayout.BORDER, HudLayout.BORDER)
		flash_rect.size = ticket_panel.size - Vector2(2.0 * HudLayout.BORDER, 2.0 * HudLayout.BORDER)
		flash_rect.color = Color(base_col.r, base_col.g, base_col.b, a * 0.35)


## The pad prompts the ticket shows for the state: [[button, caption], ...]. The shipped
## controls are unchanged; this is only how they are drawn.
static func prompts(controller: RunController, hud: OrbitalHUD, loop: M0Loop, onb_hold: String, can_submit_override: Variant = null) -> Array:
	var out: Array = []
	var in_transit: bool = controller != null and controller.is_in_transit()
	var on_map: bool = loop == null or loop.tab == M0Loop.Tab.MAP
	var on_fleet: bool = loop != null and loop.tab == M0Loop.Tab.FLEET
	var on_market: bool = loop != null and loop.tab == M0Loop.Tab.MARKET
	var btn_a: String = InputRemap.prompt_label(M0Loop.ACT_SUBMIT)
	var btn_b: String = InputRemap.prompt_label(M0Loop.ACT_CANCEL)
	var btn_x: String = InputRemap.prompt_label(M0Loop.ACT_CHAPTER_11)
	var btn_y: String = InputRemap.prompt_label(M0Loop.ACT_SPEED)
	if onb_hold != "":
		# A tutorial hold takes the A press (Main consumes it before M0Loop), so A is continue.
		out.append([btn_a, Loc.t("HUD_PROMPT_NEXT")])
	elif not in_transit:
		if on_map:
			if loop != null:
				var map_act: Dictionary = loop.focused_map_action()
				if not map_act.is_empty():
					var lbl_key: String = str(map_act.get("label_key", "HUD_PROMPT_DEPART"))
					var enabled: bool = bool(map_act.get("enabled", true))
					out.append([btn_a, Loc.t(lbl_key) if enabled else Loc.t("HUD_ACT_LOCKED")])
			elif controller != null and hud != null and hud.active_station != controller.docked_at:
				out.append([btn_a, Loc.t("HUD_PROMPT_DEPART")])
		elif on_fleet:
			# Tab.FLEET (A) action prompt lives in FleetPanel's footer rather than Order Ticket.
			pass
		else:
			var can_sub: bool = bool(can_submit_override) if can_submit_override != null else (hud != null and hud.gamepad_focus != null and hud.gamepad_focus.can_submit_order())
			var auction_open: bool = false
			if controller != null and controller.world != null and hud != null:
				var au: Dictionary = controller.world.auction_at(hud.active_station, controller.get_current_round(), controller.run_seed)
				auction_open = not au.is_empty() and str(au.get("commodity", "")) == hud.active_commodity.to_upper()
			out.append([btn_a, (Loc.t("HUD_PROMPT_QUEUE_BID") if auction_open else Loc.t("HUD_PROMPT_SUBMIT")) if can_sub else Loc.t("HUD_ACT_LOCKED")])
	if not on_map:
		var has_queued_auction: bool = false
		if on_market and controller != null and controller.world != null and controller.docked_at != "":
			has_queued_auction = not controller.world.auction_orders(controller.docked_at, controller.get_current_round(), controller.run_seed).is_empty()
		out.append([btn_b, Loc.t("HUD_PROMPT_WITHDRAW") if has_queued_auction else Loc.t("HUD_PROMPT_BACK")])
	var can_ch11: bool = not in_transit and controller != null and (controller.pending_bankruptcy or controller.is_insolvent_fast())
	if can_ch11:
		out.append([btn_x, Loc.t("HUD_PROMPT_CH11")])
	out.append([btn_y, Loc.t("HUD_PROMPT_SPEED")])
	return out


func ticket_fast_key(controller: RunController, hud: OrbitalHUD, loop: M0Loop, onb_hold: String) -> Array:
	var f: GamepadFocus = hud.gamepad_focus
	var in_transit: bool = controller != null and controller.is_in_transit()
	var transit_dst: String = str(controller.transit.get("destination", "")) if in_transit else ""
	var transit_arr: int = int(controller.transit.get("arrive_round", 0)) if in_transit else 0
	var held_qty: int = int(controller.cargo.get(hud.active_commodity, 0)) if controller != null else 0
	var cargo_hash: int = controller.cargo.hash() if controller != null else 0
	var audit_cap: int = controller.trade_cap_qty() if controller != null else 0
	var audit_rem: int = controller.audit_units_remaining() if (controller != null and audit_cap > 0) else -1
	var insolvent: bool = controller.is_insolvent_fast() if controller != null else false
	var queued_auction_count: int = 0
	if controller != null and controller.world != null and controller.docked_at != "":
		queued_auction_count = controller.world.auction_orders(controller.docked_at, controller.get_current_round(), controller.run_seed).size()
	var map_act: Dictionary = loop.focused_map_action() if (loop != null and loop.tab == M0Loop.Tab.MAP) else {}
	var fl_sec: int = loop.fleet_section if (loop != null and loop.tab == M0Loop.Tab.FLEET) else -1
	var fl_ctr: int = loop.contract_cursor if fl_sec == M0Loop.FleetSection.CONTRACTS else -1
	var fl_crd: int = loop.credit_cursor if fl_sec == M0Loop.FleetSection.CREDIT_DESK else -1
	var fl_cd: Dictionary = loop.credit_desk_state() if fl_sec == M0Loop.FleetSection.CREDIT_DESK else {}
	return [
		controller.get_instance_id() if controller != null else 0,
		hud.get_market_version(),
		hud.market.get_instance_id() if hud.market != null else 0,
		hud.active_station,
		hud.active_commodity,
		int(f.active_side),
		f.ladder_index,
		f.order_qty,
		controller.docked_at if controller != null else "",
		in_transit,
		transit_dst,
		transit_arr,
		controller.get_current_round() if controller != null else 0,
		controller.cr if controller != null else 0,
		held_qty,
		cargo_hash,
		controller.cargo_capacity if controller != null else 0,
		controller.pending_bankruptcy if controller != null else false,
		insolvent,
		queued_auction_count,
		audit_cap,
		audit_rem,
		int(loop.tab) if loop != null else -1,
		loop.selected_upgrade_id() if (loop != null and loop.tab == M0Loop.Tab.FLEET) else "",
		loop.map_action_cursor if (loop != null and loop.tab == M0Loop.Tab.MAP) else -1,
		str(map_act.get("id", "")),
		str(map_act.get("label_key", "")),
		bool(map_act.get("enabled", true)),
		fl_sec,
		fl_ctr,
		fl_crd,
		bool(fl_cd.get("can_borrow", false)),
		bool(fl_cd.get("can_service", false)),
		onb_hold,
		Loc.current(),
		_kit.text_scale,
		InputRemap.active_mode,
	]


func refresh_ticket(controller: RunController, hud: OrbitalHUD, loop: M0Loop, onb_hold: String, text_scale: float) -> bool:
	var fast_key: Array = ticket_fast_key(controller, hud, loop, onb_hold)
	if not _ticket_dirty and fast_key == _ticket_fast_key_cache:
		return false
	_ticket_dirty = false
	_ticket_fast_key_cache = fast_key
	_ticket_eval_count += 1
	var f: GamepadFocus = hud.gamepad_focus
	var lad_data: Dictionary = hud.get_order_book_ladder()
	var metrics: Dictionary = f.get_order_metrics(lad_data)
	var max_allowed: int = int(metrics["max_allowed"])
	var target_qty: int = clampi(f.order_qty, 1, max_allowed) if max_allowed > 0 else 0
	var in_transit: bool = controller.is_in_transit()
	if target_qty != f.order_qty:
		f.order_qty = target_qty
		f.quantity_changed.emit(f.order_qty)
		fast_key = ticket_fast_key(controller, hud, loop, onb_hold)
		var quote_px: float = float((metrics["quote"] as Dictionary).get("price", 0.0))
		metrics["can_submit"] = (not in_transit and controller.docked_at == hud.active_station and quote_px > 0.0 and f.order_qty > 0 and f.order_qty <= max_allowed)
	_ticket_fast_key_cache = fast_key
	var asks: Array = lad_data["asks"]
	var bids: Array = lad_data["bids"]
	var buying: bool = f.active_side == GamepadFocus.OrderSide.BUY
	var buy_px: float = 0.0
	var sell_px: float = 0.0
	if not asks.is_empty():
		buy_px = float(asks[clampi(f.ladder_index if buying else 0, 0, asks.size() - 1)]["price"])
	if not bids.is_empty():
		sell_px = float(bids[clampi(0 if buying else f.ladder_index, 0, bids.size() - 1)]["price"])
	var total: int = int(round(float(f.order_qty) * (buy_px if buying else sell_px)))
	var total_text: String = "—" if in_transit else (tr("HUD_TICKET_TOTAL_VALUE") % [Loc.group_digits(total)])
	var station: String = Loc.station(hud.active_station).to_upper()
	var station_text: String = tr("HUD_TICKET_STATION") % station
	if in_transit:
		# Under way there is no station to pick: the row shows the voyage instead.
		var voyage: Dictionary = controller.transit_info()
		station_text = tr("HUD_TRANSIT") % [Loc.station(str(voyage["destination"])), Loc.rounds_text(int(voyage["eta_rounds"]))]
	var stock_qty: int = int(metrics["station_stock"]) if not in_transit else 0
	var stock_text: String = "—" if in_transit else (tr("HUD_TICKET_STOCK_VALUE") % stock_qty)
	var held_qty: int = int(controller.cargo.get(hud.active_commodity, 0))
	var free_cap: int = controller.get_remaining_cargo_capacity()
	var hold_text: String = tr("HUD_TICKET_HOLD_VALUE") % [held_qty, free_cap]
	var pr: Array = prompts(controller, hud, loop, onb_hold, bool(metrics["can_submit"]))
	var prompt_actions: Array = []
	for entry in pr:
		var pad_btn: String = str(entry[0])
		var act: String = M0Loop.ACT_SPEED if (pad_btn == Loc.t("HUD_PAD_Y") or pad_btn == InputRemap.prompt_label(M0Loop.ACT_SPEED)) else ModalController.action_for_pad_glyph(pad_btn)
		prompt_actions.append(act)
	ticket["prompt_actions"] = prompt_actions
	var cargo: String = "%d/%d" % [controller.get_total_cargo(), controller.cargo_capacity]
	if not _changed("ticket", [buy_px, sell_px, buying, f.order_qty, total, total_text, station_text, pr, cargo, stock_text, hold_text, Loc.current(), _kit.text_scale, InputRemap.active_mode]):
		return false
	var t: Dictionary = ticket
	var tight: bool = text_scale > 1.0
	var inner_w: float = ticket_panel.size.x - 2.0 * (HudLayout.BORDER + HudLayout.PAD)
	var x0: float = HudLayout.BORDER + HudLayout.PAD
	# Measure & lay out pad prompts along the foot first so Hold/Stock stay clear of them.
	var prompts_nodes: Array = t["prompts"]
	var px: float = x0
	var foot: float = ticket_panel.size.y - HudLayout.BORDER - (6.0 if tight else 10.0)
	var max_prompt_h: float = 0.0
	for i in prompts_nodes.size():
		var host: Control = prompts_nodes[i]
		host.visible = i < pr.size()
		if i >= pr.size():
			continue
		var col: Color = HudTheme.BONE
		if pr[i][1] == tr("HUD_ACT_LOCKED"):
			col = HudTheme.BONE_DIM
		_kit.set_pad_glyph(host, pr[i][0], pr[i][1], col)
		var disc: HudKit.Plate = host.get_meta("disc")
		if disc != null and disc.fill != col:
			disc.fill = col
			disc.queue_redraw()
		host.position = Vector2(px, foot - host.size.y)
		max_prompt_h = maxf(max_prompt_h, host.size.y)
		px += host.size.x + 14.0
	var hold_bottom_limit: float = foot - max_prompt_h - (4.0 if not pr.is_empty() else 0.0)
	# Pre-check whether the station line wraps so tight 1.3x pseudo can reclaim slack above.
	var lt: Control = t["lt"]
	var rt: Control = t["rt"]
	_kit.set_pad_glyph(lt, InputRemap.prompt_label(M0Loop.ACT_STATION_PREV), "")
	_kit.set_pad_glyph(rt, InputRemap.prompt_label(M0Loop.ACT_STATION_NEXT), "")
	var st: Label = t["station"]
	var st_pad: float = 10.0 if tight else 8.0
	var st_max_w: float = maxf(40.0, inner_w - lt.size.x - rt.size.x - 2.0 * st_pad)
	var st_w: float = _kit.fit_text(st, station_text, st_max_w)
	var st_wraps: bool = st_w < inner_w and st.autowrap_mode != TextServer.AUTOWRAP_OFF
	var tight_v: bool = tight and st_wraps
	var y: float = HudLayout.BORDER + (2.0 if tight_v else (6.0 if tight else 10.0))
	var title: Label = t["title"]
	title.text = tr("HUD_TICKET_TITLE")
	var th: float = HudKit.line_height(title)
	title.position = Vector2(x0, y)
	title.size = Vector2(_kit.natural_width(title, title.text) + 2.0, th)
	y += th + (0.0 if tight_v else (1.0 if tight else 4.0))
	# Station row: LT / RT glyphs flank the name (the LT/RT station select).
	var sh: float = maxf(HudKit.line_height(st), lt.size.y)
	lt.position = Vector2(x0, y + (sh - lt.size.y) * 0.5)
	rt.position = Vector2(x0 + inner_w - rt.size.x, y + (sh - rt.size.y) * 0.5)
	st.position = Vector2(x0 + lt.size.x + st_pad, y + (sh - HudKit.line_height(st)) * 0.5)
	st.size = Vector2(st_max_w, HudKit.line_height(st))
	st.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	if st_w >= inner_w:
		st.autowrap_mode = TextServer.AUTOWRAP_OFF
	if st.autowrap_mode != TextServer.AUTOWRAP_OFF:
		# Still too long on the narrowest axis: wrap, and grow the row to the lines.
		var wh: float = HudKit.wrapped_height(st, station_text, st.size.x)
		sh = maxf(sh, wh + (0.0 if tight_v else (2.0 if tight else 0.0)))
		st.position.y = y + (sh - wh) * 0.5
		st.size.y = wh
	y += sh + (1.0 if tight_v else (3.0 if tight else 6.0))
	# BUY / SELL segmented control.
	var buy_l: Label = t["buy_l"]
	var sell_l: Label = t["sell_l"]
	var seg_h: float = HudKit.line_height(buy_l) + (6.0 if tight else 14.0)
	var cell_w: float = (inner_w - 6.0) * 0.5
	var seg: HudKit.Plate = t["seg"]
	seg.position = Vector2(x0, y)
	seg.size = Vector2(inner_w, seg_h)
	seg.queue_redraw()
	var buy_cell: HudKit.Plate = t["buy"]
	var sell_cell: HudKit.Plate = t["sell"]
	buy_cell.position = Vector2(x0 + 3.0, y + 3.0)
	buy_cell.size = Vector2(cell_w, seg_h - 6.0)
	sell_cell.position = Vector2(x0 + 3.0 + cell_w, y + 3.0)
	sell_cell.size = Vector2(cell_w, seg_h - 6.0)
	var active: HudKit.Plate = buy_cell if buying else sell_cell
	var idle: HudKit.Plate = sell_cell if buying else buy_cell
	active.fill = HudTheme.OCHRE
	active.border = 2.0
	idle.fill = HudTheme.INK
	idle.border = 0.0
	active.queue_redraw()
	idle.queue_redraw()
	_kit.fit_text(buy_l, tr("HUD_TICKET_BUY") % ("%.1f" % buy_px), cell_w - 8.0)
	_kit.fit_text(sell_l, tr("HUD_TICKET_SELL") % ("%.1f" % sell_px), cell_w - 8.0)
	buy_l.add_theme_color_override("font_color", HudTheme.INK if buying else HudTheme.BONE_DIM)
	sell_l.add_theme_color_override("font_color", HudTheme.BONE_DIM if buying else HudTheme.INK)
	buy_l.position = buy_cell.position
	buy_l.size = buy_cell.size
	sell_l.position = sell_cell.position
	sell_l.size = sell_cell.size
	y += seg_h + (1.0 if tight_v else (2.0 if tight else 6.0))
	# Quantity (left) and total (right).
	var qty_l: Label = t["qty_l"]
	var qty_v: Label = t["qty_v"]
	var tot_l: Label = t["total_l"]
	var tot_v: Label = t["total_v"]
	qty_l.text = tr("HUD_TICKET_QTY")
	qty_v.text = tr("HUD_TICKET_QTY_VALUE") % f.order_qty
	tot_l.text = tr("HUD_TICKET_TOTAL")
	tot_v.text = total_text
	var half: float = inner_w * 0.42
	var lh_l: float = HudKit.line_height(qty_l)
	var lh_v: float = HudKit.line_height(qty_v)
	_kit.fit_text(qty_l, qty_l.text, half)
	_kit.fit_text(qty_v, qty_v.text, half)
	var rw: float = inner_w - half - 8.0
	_kit.fit_text(tot_l, tot_l.text, rw)
	_kit.fit_text(tot_v, tot_v.text, rw)
	var lh_v2: float = HudKit.line_height(tot_v)
	qty_l.position = Vector2(x0, y)
	qty_l.size = Vector2(half, lh_l)
	qty_v.position = Vector2(x0, y + lh_l)
	qty_v.size = Vector2(half, lh_v)
	tot_l.position = Vector2(x0 + inner_w - rw, y)
	tot_l.size = Vector2(rw, lh_l)
	tot_v.position = Vector2(x0 + inner_w - rw, y + lh_l)
	tot_v.size = Vector2(rw, lh_v2)
	y += lh_l + maxf(lh_v, lh_v2) + (0.0 if tight_v else (1.0 if tight else 4.0))
	# Persistent Inventory: Station Stock (left) and Vessel Hold (right).
	var stock_l: Label = t["stock_l"]
	var stock_v: Label = t["stock_v"]
	var hold_l: Label = t["hold_l"]
	var hold_v: Label = t["hold_v"]
	stock_l.text = tr("HUD_TICKET_STOCK")
	stock_v.text = stock_text
	hold_l.text = tr("HUD_TICKET_HOLD")
	hold_v.text = hold_text
	var stock_max_w: float = inner_w * 0.34
	var stock_need_w: float = maxf(_kit.natural_width(stock_l, stock_l.text), _kit.natural_width(stock_v, stock_v.text)) + 4.0
	var stock_w: float = minf(stock_max_w, stock_need_w) if in_transit else stock_max_w
	var hold_w: float = inner_w - stock_w - 8.0
	_kit.fit_text(stock_l, stock_l.text, stock_w)
	_kit.fit_text(stock_v, stock_v.text, stock_w)
	_kit.fit_text(hold_l, hold_l.text, hold_w)
	_kit.fit_text(hold_v, hold_v.text, hold_w)
	var slh_l: float = HudKit.line_height(stock_l)
	var slh_v: float = HudKit.line_height(stock_v)
	var hlh_v: float = HudKit.wrapped_height(hold_v, hold_v.text, hold_w) if hold_v.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(hold_v)
	if y + slh_l + hlh_v > hold_bottom_limit:
		var stock_min_w: float = maxf(_kit.narrowest_width(stock_l, stock_l.text), _kit.natural_width(stock_v, stock_v.text)) + 4.0
		if stock_min_w < stock_w:
			stock_w = stock_min_w
			hold_w = inner_w - stock_w - 8.0
			_kit.fit_text(stock_l, stock_l.text, stock_w)
			_kit.fit_text(stock_v, stock_v.text, stock_w)
			_kit.fit_text(hold_l, hold_l.text, hold_w)
			_kit.fit_text(hold_v, hold_v.text, hold_w)
			slh_l = HudKit.line_height(stock_l)
			slh_v = HudKit.line_height(stock_v)
			hlh_v = HudKit.wrapped_height(hold_v, hold_v.text, hold_w) if hold_v.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(hold_v)
	if y + slh_l + hlh_v > hold_bottom_limit:
		hlh_v = maxf(HudKit.line_height(hold_v), hold_bottom_limit - (y + slh_l))
	stock_l.position = Vector2(x0, y)
	stock_l.size = Vector2(stock_w, slh_l)
	stock_v.position = Vector2(x0, y + slh_l)
	stock_v.size = Vector2(stock_w, minf(slh_v, maxf(HudKit.line_height(stock_v), hold_bottom_limit - (y + slh_l))))
	hold_l.position = Vector2(x0 + inner_w - hold_w, y)
	hold_l.size = Vector2(hold_w, slh_l)
	hold_v.position = Vector2(x0 + inner_w - hold_w, y + slh_l)
	hold_v.size = Vector2(hold_w, hlh_v)
	return true


# --- Card: held cargo, the crisis art card and the desk notes ---

static func make_scroller(parent: Control, scroller_name: String, scrollers: Array) -> Dictionary:
	var clip := Control.new()
	clip.name = scroller_name
	clip.clip_contents = true
	clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(clip)
	var content := Control.new()
	content.name = scroller_name + "Content"
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip.add_child(content)
	var view: Dictionary = {"clip": clip, "content": content}
	scrollers.append(view)
	return view


func build_card(p_card_panel: Panel, kit: HudKit, scrollers: Array) -> void:
	card_panel = p_card_panel
	_kit = kit
	var p: Panel = card_panel
	card["held"] = kit.label(p, "CardHeld", HudTheme.ROLE_HINT, 14, PAPER_TEXT_COLOR)
	var art: HudKit.Plate = kit.plate(p, Rect2(), HudTheme.PAPER_DEEP, HudTheme.INK, 3.0)
	art.hatch = true
	art.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	card["art"] = art
	card["art_l"] = kit.label(art, "CardArtLabel", HudTheme.ROLE_LABEL, 12, HudTheme.INK, HORIZONTAL_ALIGNMENT_CENTER)
	var crisis: Dictionary = make_scroller(p, "CardCrisis", scrollers)
	card["crisis"] = crisis
	var cc: Control = crisis["content"]
	card["eyebrow"] = kit.label(cc, "CrisisEyebrow", HudTheme.ROLE_LABEL, 12, HudTheme.RUST_DARK)
	card["name"] = kit.label(cc, "CrisisName", HudTheme.ROLE_TITLE, 22, PAPER_TEXT_COLOR)
	var body: Label = kit.label(cc, "CrisisBody", HudTheme.ROLE_HINT, 14, PAPER_TEXT_COLOR)
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	body.set_meta(SCROLLS_META, false)
	card["body"] = body
	var notes_view: Dictionary = make_scroller(p, "CardNotes", scrollers)
	# Entries are shown whole: the view steps from one entry to the next, and this plate (the
	# card's own colour) hides the sliver of the next entry that would show under the last whole one.
	var hide: HudKit.Plate = kit.plate(notes_view["clip"], Rect2(), HudTheme.PAPER)
	hide.name = "CardNotesHide"
	hide.visible = false
	notes_view["hide"] = hide
	notes_view["entries"] = []
	card["notes"] = {"view": notes_view, "chips": [], "lines": [], "action_bgs": [], "action_labels": [], "action_hits": []}


## One desk-notes entry for the selected book: baron tags as chips, the rest as lines.
func card_notes(controller: RunController, hud: OrbitalHUD, loop: M0Loop, onb_notes: Array, checklist_notes: Array, policy_notes: Array, contract_line: String) -> Array:
	var out: Array = []
	var f: GamepadFocus = hud.gamepad_focus
	if f.last_rejection_reason != "":
		out.append({"kind": "line", "text": tr("SIDE_REJECTED") % f.get_rejection_message(), "color": HudTheme.RUST_DARK})
	elif not f.last_executed_order.is_empty():
		var o: Dictionary = f.last_executed_order
		var who: String = Loc.maker_name(str(o.get("counterparty_id", "")), loop.market.world) if str(o.get("counterparty_id", "")) != "" else str(o.get("counterparty", ""))
		out.append({"kind": "line", "text": tr("SIDE_FILLED") % [tr("ORDER_" + str(o["side"]).to_upper()), o["qty"], o["price"], tr("SIDE_FILLED_VS") % who if who != "" else "", tr("SIDE_FILLED_FEE") % int(o["fee"]) if int(o.get("fee", 0)) > 0 else ""], "color": HudTheme.INK})
	out.append_array(onb_notes)
	out.append_array(checklist_notes)
	var st: String = hud.active_station
	var com: String = hud.active_commodity
	# The Stabiliser card (#32): the open phase, its bill and what a delivery would do here.
	for n in loop.rescue_lines(st):
		if str(n["kind"]) == "chip":
			out.append({"kind": "chip", "text": n["text"], "bg": HudTheme.TEAL_DARK, "fg": HudTheme.BONE})
		else:
			out.append({"kind": "line", "text": n["text"], "color": HudTheme.RUST_DARK if str(n["tone"]) == "bad" else HudTheme.INK})
	for pair in [[loop.rescue_tag(st, com), HudTheme.TEAL_DARK, HudTheme.BONE], [loop.pipeline_tag(st, com), HudTheme.TEAL_DARK, HudTheme.BONE], [loop.squeeze_tag(st, com), HudTheme.RUST_DARK, HudTheme.BONE], [loop.hoard_tag(st, com), HudTheme.RUST_DARK, HudTheme.BONE], [loop.rival_tag(st, com), HudTheme.SLATE, HudTheme.BONE], [loop.toll_line(st), HudTheme.SLATE, HudTheme.BONE], [contract_line, HudTheme.OCHRE, HudTheme.INK]]:
		if str(pair[0]) != "":
			out.append({"kind": "chip", "text": pair[0], "bg": pair[1], "fg": pair[2]})
	var auction: Array = loop.auction_lines(st, com)
	for i in auction.size():
		if i == 0:
			out.append({"kind": "chip", "text": auction[i], "bg": HudTheme.OCHRE, "fg": HudTheme.INK})
		else:
			out.append({"kind": "line", "text": auction[i], "color": HudTheme.INK})
	# The baron anchoring this station in distress (shares on offer) or held (task 7).
	var takeover: Array = loop.takeover_lines(st)
	var takeover_held: bool = loop.takeover_state(st) == "held"
	for i in takeover.size():
		if i == 0:
			out.append({"kind": "chip", "text": takeover[i], "bg": HudTheme.TEAL_DARK if takeover_held else HudTheme.RUST_DARK, "fg": HudTheme.BONE})
		else:
			out.append({"kind": "line", "text": takeover[i], "color": HudTheme.INK})
	# Rival fleets' cash health (#134): all of them at a baron's station, the strained ones anywhere.
	for line in loop.baron_distress_lines(st):
		out.append({"kind": "line", "text": line, "color": HudTheme.RUST_DARK})
	for line in loop.fleet_health_lines(st):
		out.append({"kind": "line", "text": line, "color": HudTheme.INK})
	# The player's levers on the baron anchoring this station (task 8).
	for n in loop.lever_notes(st):
		if str(n["kind"]) == "chip":
			var bg: Color = HudTheme.OCHRE if str(n["tone"]) == "credit" else (HudTheme.TEAL_DARK if str(n["tone"]) == "tender" else HudTheme.RUST_DARK)
			out.append({"kind": "chip", "text": n["text"], "bg": bg, "fg": HudTheme.INK if str(n["tone"]) == "credit" else HudTheme.BONE})
		else:
			out.append({"kind": "line", "text": n["text"], "color": HudTheme.INK})
	# A traced privateer bounty on the player (task 11).
	for n in loop.bounty_notes():
		if str(n["kind"]) == "chip":
			out.append({"kind": "chip", "text": n["text"], "bg": HudTheme.RUST_DARK, "fg": HudTheme.BONE})
		else:
			out.append({"kind": "line", "text": n["text"], "color": HudTheme.INK})
	# Crises beyond the one on the art card.
	var active: Array = active_crises(loop)
	var round_num: int = controller.get_current_round()
	for i in range(1, active.size()):
		var c: Dictionary = active[i]
		out.append({"kind": "chip", "text": tr("CRISIS_SIDEBAR") % [Loc.crisis_name(c).to_upper(), maxi(0, int(c["expires_round"]) - round_num)], "bg": HudTheme.RUST_DARK, "fg": HudTheme.BONE})
		for line in CrisisDeck.describe(c, true):
			out.append({"kind": "line", "text": str(line), "color": HudTheme.INK})
	# What the corp has adopted this run (#160): last, because every entry above is about the
	# book or the crisis in front of the player and this is the standing sheet.
	out.append_array(policy_notes)
	if out.is_empty() and loop != null and loop.overlay_state == M0Loop.OVERLAY_CHAPTER_11 and controller != null:
		var a_ch11: Dictionary = controller.assess()
		out.append({"kind": "chip", "text": tr("CH11_EYEBROW"), "bg": HudTheme.RUST_DARK, "fg": HudTheme.BONE})
		out.append({"kind": "line", "text": tr("CH11_INSOLVENT") % [Loc.group_digits(int(a_ch11["total_debt"])), Loc.group_digits(int(a_ch11["liquidation_value"]))], "color": HudTheme.INK})
	return out


## Fills a notes view (pooled chips, contextual map actions, and wrapping lines) and sizes its content.
func notes_fill(n: Dictionary, entries: Array, width: float, text_scale: float) -> void:
	var content: Control = n["view"]["content"]
	var chips: Array = n["chips"]
	var lines: Array = n["lines"]
	var action_bgs: Array = n.get("action_bgs", [])
	var action_labels: Array = n.get("action_labels", [])
	var action_hits: Array = []
	var ci: int = 0
	var li: int = 0
	var ai: int = 0
	var y: float = 0.0
	var spans: Array = []
	for e in entries:
		var top: float = y
		var kind: String = str(e["kind"])
		if kind == "chip":
			if ci >= chips.size():
				chips.append(_kit.tag(content, "NoteChip%d" % ci))
			var chip: HudKit.Plate = chips[ci]
			ci += 1
			chip.visible = true
			_kit.set_tag(chip, str(e["text"]), e["bg"], e["fg"], width)
			chip.position = Vector2(0.0, y)
			y += chip.size.y + 4.0
			spans.append([top, top + chip.size.y])
		elif kind == "map_action":
			if ai >= action_bgs.size():
				var abg: HudKit.Plate = _kit.plate(content, Rect2(), HudTheme.PAPER_DEEP, HudTheme.INK, 2.0)
				abg.name = "NoteActionBg%d" % ai
				action_bgs.append(abg)
				var al: Label = _kit.label(content, "NoteActionLabel%d" % ai, HudTheme.ROLE_LABEL, 13, PAPER_TEXT_COLOR)
				al.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
				action_labels.append(al)
			var bg: HudKit.Plate = action_bgs[ai]
			var lbl: Label = action_labels[ai]
			ai += 1
			var focused: bool = bool(e.get("focused", false))
			var enabled: bool = bool(e.get("enabled", true))
			var txt: String = ("› " if focused else "  ") + str(e["text"])
			_kit.fit_text(lbl, txt, maxf(40.0, width - 16.0))
			var row_h: float = maxf(24.0, HudKit.line_height(lbl) + 6.0)
			bg.visible = true
			bg.position = Vector2(0.0, y)
			bg.size = Vector2(width, row_h)
			bg.fill = HudTheme.OCHRE if focused else HudTheme.PAPER_DEEP
			bg.edge = HudTheme.INK
			bg.border = 2.0 if focused else 1.0
			bg.queue_redraw()
			lbl.visible = true
			lbl.add_theme_color_override("font_color", HudTheme.INK if (enabled or focused) else HudTheme.SLATE)
			lbl.position = Vector2(8.0, y)
			lbl.size = Vector2(maxf(40.0, width - 16.0), row_h)
			action_hits.append({"id": str(e.get("id", "")), "rect": Rect2(bg.position, bg.size)})
			y += row_h + 4.0
			spans.append([top, top + row_h])
		else:
			if li >= lines.size():
				var nl: Label = _kit.label(content, "NoteLine%d" % li, HudTheme.ROLE_HINT, 14, PAPER_TEXT_COLOR)
				nl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				nl.vertical_alignment = VERTICAL_ALIGNMENT_TOP
				nl.set_meta(SCROLLS_META, text_scale > 1.0)
				lines.append(nl)
			var l: Label = lines[li]
			li += 1
			l.visible = true
			l.text = str(e["text"])
			l.add_theme_color_override("font_color", e["color"])
			var h: float = HudKit.wrapped_height(l, l.text, width)
			l.position = Vector2(0.0, y)
			l.size = Vector2(width, h)
			y += h + 4.0
			spans.append([top, top + h])
	n["view"]["entries"] = spans
	n["action_bgs"] = action_bgs
	n["action_labels"] = action_labels
	n["action_hits"] = action_hits
	for i in range(ci, chips.size()):
		(chips[i] as CanvasItem).visible = false
	for i in range(li, lines.size()):
		(lines[i] as CanvasItem).visible = false
	for i in range(ai, action_bgs.size()):
		(action_bgs[i] as CanvasItem).visible = false
		(action_labels[i] as CanvasItem).visible = false
	content.size = Vector2(width, maxf(0.0, y - 4.0))


## Returns the action id of a contextual Map desk action hit at `card_local_pos`, or "".
func hit_test_map_action(card_local_pos: Vector2) -> String:
	var n: Dictionary = card.get("notes", {})
	if n.is_empty():
		return ""
	var view: Dictionary = n.get("view", {})
	var clip: Control = view.get("clip") as Control
	var content: Control = view.get("content") as Control
	if clip == null or content == null or not clip.visible:
		return ""
	var content_pos: Vector2 = card_local_pos - clip.position - content.position
	if not Rect2(Vector2.ZERO, clip.size).has_point(card_local_pos - clip.position):
		return ""
	for h in n.get("action_hits", []):
		if (h["rect"] as Rect2).has_point(content_pos):
			return str(h.get("id", ""))
	return ""


func card_fast_key(controller: RunController, hud: OrbitalHUD, loop: M0Loop, onboarding: Onboarding, onb_hold: String, onb_shown_size: int, modal_has_focus: bool, text_scale: float) -> Array:
	var active: Array = active_crises(loop)
	var top_uid: int = int((active[0] as Dictionary).get("uid", -1)) if not active.is_empty() else -1
	var top_exp: int = int((active[0] as Dictionary).get("expires_round", -1)) if not active.is_empty() else -1
	var top_id: String = str((active[0] as Dictionary).get("id", "")) if not active.is_empty() else ""
	var f: GamepadFocus = hud.gamepad_focus
	var onb_id: String = onboarding.active_id() if onboarding != null else ""
	var rescue_phase: int = controller.rescue.phase if controller.rescue != null else -1
	var rescue_paid: int = controller.rescue.fee_paid if controller.rescue != null else -1
	var rescue_dep: Dictionary = controller.rescue.deposits if controller.rescue != null else {}
	var policy_cnt: int = controller.policies.picks.size() if controller.policies != null else -1
	var open_c: Dictionary = loop.open_contract()
	var debt: int = (controller.doomsday.principal_debt + controller.doomsday.accrued_burn + controller.doomsday.accrued_interest) if controller.doomsday != null else 0
	var sd: ShortDesk = controller.short_desk
	var sd_pos_cnt: int = sd.positions.size() if sd != null else -1
	var sd_seq: int = sd.next_seq if sd != null else 0
	var sd_done: int = (sd.covered_count + sd.liquidated_count) if sd != null else 0
	var active_baron_id: String = controller.world.baron_at(hud.active_station) if controller.world != null else ""
	var abs_state: BaronState = controller.world.state(active_baron_id) if (controller.world != null and active_baron_id != "") else null
	var dock_baron_id: String = controller.world.baron_at(controller.docked_at) if (controller.world != null and controller.docked_at != "" and controller.docked_at != hud.active_station) else ""
	var dbs_state: BaronState = controller.world.state(dock_baron_id) if (controller.world != null and dock_baron_id != "") else null
	return [
		controller.get_instance_id(),
		controller.get_current_round(),
		hud.active_station,
		hud.active_commodity,
		hud.get_cargo_qty(hud.active_commodity),
		controller.get_total_cargo(),
		controller.cargo_capacity,
		f.last_rejection_reason,
		f.last_executed_order,
		loop.total_fills,
		active.size(),
		top_uid,
		top_exp,
		top_id,
		modal_has_focus,
		loop.overlay_state,
		int(loop.tab),
		onb_hold,
		onb_id,
		onb_shown_size,
		Loc.current(),
		text_scale,
		Palette.current(),
		InputRemap.active_mode,
		controller.docked_at,
		controller.is_in_transit(),
		str(controller.transit.get("destination", "")) if controller.is_in_transit() else "",
		controller.cr,
		debt,
		controller.pending_bankruptcy,
		rescue_phase,
		rescue_paid,
		rescue_dep,
		policy_cnt,
		open_c.size(),
		sd_pos_cnt,
		sd_seq,
		sd_done,
		f.order_qty if f != null else 0,
		hud.get_market_version(),
		active_baron_id,
		abs_state.holder if abs_state != null else "",
		abs_state.strain if abs_state != null else 0,
		abs_state.treasury_cr if abs_state != null else 0,
		abs_state.treasury_shares if abs_state != null else 0,
		abs_state.margin_debt_cr if abs_state != null else 0,
		abs_state.scratch.size() if abs_state != null else 0,
		dock_baron_id,
		dbs_state.holder if dbs_state != null else "",
		dbs_state.treasury_cr if dbs_state != null else 0,
		dbs_state.treasury_shares if dbs_state != null else 0,
		dbs_state.scratch.size() if dbs_state != null else 0,
		loop.map_action_cursor if loop.tab == M0Loop.Tab.MAP else -1,
		controller.sovereign != null and controller.sovereign.is_active(),
	]


func card_is_clean(controller: RunController, hud: OrbitalHUD, loop: M0Loop, onboarding: Onboarding, onb_hold: String, onb_shown_size: int, modal_has_focus: bool, text_scale: float) -> bool:
	return not _card_dirty and card_fast_key(controller, hud, loop, onboarding, onb_hold, onb_shown_size, modal_has_focus, text_scale) == _card_fast_key_cache


const VISTA_STATIONS: Array[String] = ["earth", "mars", "luna", "ceres"]


## Station vista card id for normal docked/transit play when no crisis card is active (#263).
static func vista_card_id(controller: RunController, hud: OrbitalHUD) -> String:
	var st: String = ""
	if controller != null:
		if controller.is_in_transit():
			st = str(controller.transit_info().get("destination", "")).strip_edges().to_lower()
		else:
			st = controller.docked_at.strip_edges().to_lower()
	if not VISTA_STATIONS.has(st) and hud != null:
		st = hud.active_station.strip_edges().to_lower()
	if VISTA_STATIONS.has(st):
		return "card_" + st
	return ""


func refresh_card(controller: RunController, hud: OrbitalHUD, loop: M0Loop, onboarding: Onboarding, onb_hold: String, onb_shown_size: int, modal_has_focus: bool, text_scale: float, notes: Array) -> void:
	var fast_key: Array = card_fast_key(controller, hud, loop, onboarding, onb_hold, onb_shown_size, modal_has_focus, text_scale)
	if not _card_dirty and fast_key == _card_fast_key_cache:
		return
	_card_dirty = false
	_card_fast_key_cache = fast_key
	var active: Array = active_crises(loop)
	var crisis: Dictionary = active[0] if not active.is_empty() else {}
	var held: String = tr("HUD_HELD") % [hud.get_cargo_qty(hud.active_commodity), Loc.commodity(hud.active_commodity), controller.get_total_cargo(), controller.cargo_capacity]
	var round_num: int = controller.get_current_round()
	var crisis_sig: Array = []
	if not crisis.is_empty():
		crisis_sig = [crisis.get("uid", 0), crisis["tier"], Loc.crisis_name(crisis), maxi(0, int(crisis["expires_round"]) - round_num), CrisisDeck.describe(crisis, true)]
	var vista_id: String = vista_card_id(controller, hud) if crisis.is_empty() else ""
	if not _changed("card", [held, notes, crisis_sig, vista_id, Loc.current(), InputRemap.active_mode]):
		return
	_card_rebuild_count += 1
	var w: float = card_panel.size.x - 2.0 * (HudLayout.BORDER + HudLayout.PAD)
	var x0: float = HudLayout.BORDER + HudLayout.PAD
	var y: float = HudLayout.BORDER + 8.0
	var hl: Label = card["held"]
	hl.text = held
	# Hold/cargo readouts live on the adjacent Order Ticket (TicketTotalValue / TicketHoldValue);
	# hide the duplicated CardHeld header while keeping HUD_HELD reachable in code.
	hl.visible = false
	var y1: float = y
	var bottom: float = card_panel.size.y - HudLayout.BORDER - 8.0
	var art: HudKit.Plate = card["art"]
	var crisis_view: Dictionary = card["crisis"]
	var notes_view: Dictionary = card["notes"]["view"]
	var has_crisis: bool = not crisis.is_empty()
	(crisis_view["clip"] as Control).visible = has_crisis
	if has_crisis:
		art.visible = true
		var art_h: float = 120.0 if text_scale < 1.1 else (100.0 if text_scale < 1.2 else 84.0)
		art.position = Vector2(x0, y1)
		art.size = Vector2(art_h * 4.0 / 3.0, art_h)
		var cid: String = str(crisis.get("id", ""))
		var tex: Texture2D = CardArt.texture(cid)
		art.texture = tex
		art.hatch = (tex == null)
		art.queue_redraw()
		var al: Label = card["art_l"]
		al.text = tr("HUD_CARD_ART")
		al.visible = (tex == null)
		al.position = Vector2.ZERO
		al.size = art.size
		var nx: float = x0 + art.size.x + 12.0
		var notes_clip: Control = notes_view["clip"]
		notes_clip.position = Vector2(nx, y1)
		notes_clip.size = Vector2(x0 + w - nx, art_h)
		notes_fill(card["notes"], notes, notes_clip.size.x, text_scale)
		var cclip: Control = crisis_view["clip"]
		cclip.position = Vector2(x0, y1 + art_h + 6.0)
		cclip.size = Vector2(w, maxf(0.0, bottom - (y1 + art_h + 6.0)))
		var eb: Label = card["eyebrow"]
		var nm: Label = card["name"]
		var bd: Label = card["body"]
		var tier_label: String = Loc.tier_label(str(crisis["tier"]), str(loop.crisis_deck.data.get("tiers", {}).get(str(crisis["tier"]), {}).get("label", crisis["tier"])))
		_kit.fit_text(eb, tr("HUD_CRISIS_EYEBROW") % [tier_label, maxi(0, int(crisis["expires_round"]) - round_num)], w)
		_kit.fit_text(nm, Loc.crisis_name(crisis), w)
		bd.text = " · ".join(PackedStringArray(CrisisDeck.describe(crisis, true)))
		var eh: float = HudKit.line_height(eb)
		var nh: float = HudKit.line_height(nm)
		var bh: float = HudKit.wrapped_height(bd, bd.text, w)
		eb.position = Vector2(0.0, 0.0)
		eb.size = Vector2(w, eh)
		nm.position = Vector2(0.0, eh)
		nm.size = Vector2(w, nh)
		bd.position = Vector2(0.0, eh + nh)
		bd.size = Vector2(w, bh)
		(crisis_view["content"] as Control).size = Vector2(w, eh + nh + bh)
	else:
		var vista_tex: Texture2D = CardArt.texture(vista_id) if vista_id != "" else null
		art.visible = (vista_tex != null)
		var notes_clip: Control = notes_view["clip"]
		if vista_tex != null:
			var vista_h: float = 120.0 if text_scale < 1.1 else (100.0 if text_scale < 1.2 else 84.0)
			art.position = Vector2(x0, y1)
			art.size = Vector2(vista_h * 4.0 / 3.0, vista_h)
			art.texture = vista_tex
			art.hatch = false
			art.queue_redraw()
			var al_v: Label = card["art_l"]
			al_v.visible = false
			var nx_v: float = x0 + art.size.x + 12.0
			notes_clip.position = Vector2(nx_v, y1)
			notes_clip.size = Vector2(x0 + w - nx_v, maxf(0.0, bottom - y1))
			notes_fill(card["notes"], notes, notes_clip.size.x, text_scale)
		else:
			notes_clip.position = Vector2(x0, y1)
			notes_clip.size = Vector2(w, maxf(0.0, bottom - y1))
			notes_fill(card["notes"], notes, w, text_scale)


# --- Market tab: the quote board (a paper panel over the map) ---

func build_board(hud_container: Control, kit: HudKit) -> Panel:
	_kit = kit
	market_modal = make_panel("BoardPanel", HudLayout.BOARD_RECT, "SidebarPanel")
	market_modal.clip_contents = true
	hud_container.add_child(market_modal)
	var p: Panel = market_modal
	market_highlight = HudTheme.make_focus_bar(p, FOCUS_BAR_PAPER_FILL, FOCUS_BAR_PAPER_EDGE)
	market_highlight.visible = true
	board["eyebrow"] = kit.label(p, "BoardEyebrow", HudTheme.ROLE_LABEL, 12, HudTheme.RUST_DARK)
	board["title"] = kit.label(p, "BoardTitle", HudTheme.ROLE_TITLE, 22, PAPER_TEXT_COLOR)
	board["hint"] = kit.label(p, "BoardStick", HudTheme.ROLE_LABEL, 12, HudTheme.RUST_DARK, HORIZONTAL_ALIGNMENT_RIGHT)
	board["rule"] = kit.plate(p, Rect2(), HudTheme.INK)
	board["col_name"] = kit.label(p, "BoardColName", HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR)
	board["col_bid"] = kit.label(p, "BoardColBid", HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_RIGHT)
	board["col_ask"] = kit.label(p, "BoardColAsk", HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_RIGHT)
	board["foot_rule"] = kit.plate(p, Rect2(), HudTheme.INK)
	board["foot"] = kit.label(p, "BoardHint", HudTheme.ROLE_HINT, 14, PAPER_TEXT_COLOR)
	var rows: Array = []
	for i in Transit.COMMODITIES.size():
		rows.append({
			"marker": kit.label(p, "BoardMarker%d" % i, HudTheme.ROLE_LABEL, 14, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_CENTER),
			"name": kit.label(p, "BoardName%d" % i, HudTheme.ROLE_TITLE, 17, PAPER_TEXT_COLOR),
			"chip": kit.tag(p, "BoardTag%d" % i),
			"bid": kit.label(p, "BoardBid%d" % i, HudTheme.ROLE_READOUT, 17, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_RIGHT),
			"ask": kit.label(p, "BoardAsk%d" % i, HudTheme.ROLE_READOUT, 17, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_RIGHT),
			"bid_bar": kit.plate(p, Rect2(), HudTheme.SLATE, HudTheme.INK, 1.0),
			"ask_bar": kit.plate(p, Rect2(), HudTheme.SLATE, HudTheme.INK, 1.0),
		})
	board["rows"] = rows
	return market_modal


func board_fast_key(controller: RunController, hud: OrbitalHUD, loop: M0Loop, text_scale: float) -> Array:
	var mkt: StationMarket = loop.market if loop != null else null
	var world_id: int = mkt.world.get_instance_id() if (mkt != null and mkt.world != null) else 0
	var crisis_cnt: int = loop.crisis_deck.active.size() if (loop != null and loop.crisis_deck != null) else 0
	var rescue_phase: int = controller.rescue.phase if (controller != null and controller.rescue != null) else -1
	return [
		controller.get_instance_id() if controller != null else 0,
		hud.get_market_version(),
		mkt.get_instance_id() if mkt != null else 0,
		world_id,
		hud.active_station,
		hud.active_commodity,
		controller.get_current_round() if controller != null else 0,
		crisis_cnt,
		rescue_phase,
		Palette.current(),
		Loc.current(),
		text_scale,
		InputRemap.active_mode,
	]


func refresh_board(controller: RunController, hud: OrbitalHUD, loop: M0Loop, ticker_panel: Panel, map_label: Label, text_scale: float) -> bool:
	var park_sig: Array = [
		ticker_panel.position.y if ticker_panel != null else 0.0,
		map_label.position.y if map_label != null else 0.0,
		map_label.size.y if map_label != null else 0.0,
	]
	var fast_key: Array = board_fast_key(controller, hud, loop, text_scale)
	if not _board_dirty and fast_key == _board_fast_key_cache:
		if park_sig != _board_park_sig:
			_board_park_sig = park_sig
			park_below_map_status(market_modal, ticker_panel, map_label)
		return false
	_board_dirty = false
	_board_fast_key_cache = fast_key
	_board_eval_count += 1
	var st: String = hud.active_station
	var entries: Array = []
	for c in Transit.COMMODITIES:
		var e: Dictionary = {"c": c, "live": loop.market.has_book(st, c)}
		if e["live"]:
			var lad: Dictionary = loop.market.ladder(st, c, 1)
			e["bid"] = float(lad["best_bid"])
			e["ask"] = float(lad["best_ask"])
			var lad_bids: Array = lad.get("bids", [])
			var lad_asks: Array = lad.get("asks", [])
			e["bid_qty"] = float(lad_bids[0].get("quantity", 0)) if not lad_bids.is_empty() else 0.0
			e["ask_qty"] = float(lad_asks[0].get("quantity", 0)) if not lad_asks.is_empty() else 0.0
			var crisis_tag: String = loop.crisis_deck.tag_for(st, c) if loop.crisis_deck != null else ""
			var tag: String = crisis_tag
			# A squeezed, hoarded or auctioned book shows that tag in place of its pipeline tag
			# (the row has no room for both in the pseudo locale); the notes still list the pipeline.
			var pipe: String = ""
			var pipe_tone: String = "bad"
			var sq: String = loop.squeeze_tag(st, c)
			if sq != "":
				pipe = sq
				pipe_tone = "bad"
			else:
				var hd: String = loop.hoard_tag(st, c)
				if hd != "":
					pipe = hd
					var h_info: Dictionary = controller.world.hoard_on(st, c) if (controller != null and controller.world != null) else {}
					pipe_tone = "good" if str(h_info.get("phase", "")) == TitanCryoHydro.PHASE_RELEASING else "bad"
				else:
					var lv: String = loop.lever_tag(st, c)
					if lv != "":
						pipe = lv
						pipe_tone = "neutral" if (lv == tr("TAG_FORCED_SALE") or lv.begins_with(tr("TAG_SELL_PRESSURE").split(" ")[0])) else "bad"
					else:
						var auc: String = loop.auction_tag(st, c)
						if auc != "":
							pipe = auc
							pipe_tone = "neutral"
						else:
							var rsc: String = loop.rescue_tag(st, c)
							if rsc != "":
								pipe = rsc
								pipe_tone = "good" if rsc != tr("TAG_RESCUE_NO_ASK") else "bad"
							else:
								var pp: String = loop.pipeline_tag(st, c)
								if pp != "":
									pipe = pp
									pipe_tone = "good" if pp == tr("TAG_PIPELINE_YOURS") else "bad"
			if pipe != "":
				tag = pipe if tag == "" else "%s, %s" % [pipe, tag]
			e["tag"] = tag
			e["tag_tone"] = "bad" if crisis_tag != "" else pipe_tone
		else:
			e["base"] = float(Transit.BASE_PRICES[st][c])
			e["tag"] = tr("BOARD_BASE") % float(Transit.BASE_PRICES[st][c])
			e["tag_tone"] = "base"
		entries.append(e)
	var maker: String = Loc.maker_name(loop.market.maker_for(st), loop.market.world)
	if not _changed("board", [entries, st, hud.active_commodity, maker, Palette.current(), Loc.current(), InputRemap.active_mode]):
		if park_sig != _board_park_sig:
			_board_park_sig = park_sig
			park_below_map_status(market_modal, ticker_panel, map_label)
		return false
	var p: Panel = market_modal
	var b: Dictionary = board
	var tight: bool = text_scale > 1.0
	var x0: float = HudLayout.BORDER + HudLayout.PAD
	var w: float = p.size.x - 2.0 * x0
	var y: float = HudLayout.BORDER + (5.0 if tight else 8.0)
	var eb: Label = b["eyebrow"]
	var ti: Label = b["title"]
	var hi: Label = b["hint"]
	hi.text = tr("BOARD_STICK") if InputRemap.active_mode == InputRemap.InputMode.GAMEPAD else ("‹ %s ›" % InputRemap.prompt_label("commodity"))
	var hw: float = _kit.natural_width(hi, hi.text)
	var eb_gap: float = 12.0 if tight else 8.0
	var eb_w: float = maxf(40.0, w - hw - eb_gap)
	_kit.fit_text(eb, tr("BOARD_EYEBROW") % [Loc.station(st).to_upper(), maker], eb_w)
	ti.text = tr("BOARD_TITLE")
	var eh: float = HudKit.line_height(eb)
	if eb.autowrap_mode != TextServer.AUTOWRAP_OFF:
		eh = HudKit.wrapped_height(eb, eb.text, eb_w)
	var th: float = HudKit.line_height(ti)
	eb.position = Vector2(x0, y)
	eb.size = Vector2(eb_w, eh)
	ti.position = Vector2(x0, y + eh + (1.0 if tight else 0.0))
	ti.size = Vector2(_kit.natural_width(ti, ti.text) + 2.0, th)
	hi.position = Vector2(x0 + w - hw, y + (eh + th - HudKit.line_height(hi)) * 0.5)
	hi.size = Vector2(hw, HudKit.line_height(hi))
	y += eh + th + (4.0 if tight else 6.0)
	var rule: HudKit.Plate = b["rule"]
	rule.position = Vector2(HudLayout.BORDER, y)
	rule.size = Vector2(p.size.x - 2.0 * HudLayout.BORDER, 2.0)
	y += 2.0 + (3.0 if tight else 6.0)
	var w_px: float = 0.0
	var rows: Array = b["rows"]
	for r in rows:
		w_px = maxf(w_px, _kit.natural_width(r["bid"], "9999.9"))
	w_px = maxf(w_px, 64.0)
	var cn: Label = b["col_name"]
	var cb: Label = b["col_bid"]
	var ca: Label = b["col_ask"]
	cn.text = tr("BOARD_COL_COMMODITY")
	cb.text = Palette.BID_GLYPH + " " + tr("HUD_SIDE_BID")
	ca.text = Palette.ASK_GLYPH + " " + tr("HUD_SIDE_ASK")
	w_px = maxf(w_px, maxf(_kit.natural_width(cb, cb.text), _kit.natural_width(ca, ca.text)) + 2.0)
	var ch: float = HudKit.line_height(cn)
	var x_ask: float = x0 + w - 8.0 - w_px
	var x_bid: float = x_ask - 8.0 - w_px
	cn.position = Vector2(x0 + 8.0 + 16.0 + 8.0, y)
	cn.size = Vector2(maxf(0.0, x_bid - cn.position.x - 8.0), ch)
	cb.position = Vector2(x_bid, y)
	cb.size = Vector2(w_px, ch)
	ca.position = Vector2(x_ask, y)
	ca.size = Vector2(w_px, ch)
	y += ch + (2.0 if tight else 4.0)
	var mark_w: float = maxf(16.0, _kit.natural_width((rows[0] as Dictionary)["marker"], tr("HUD_LADDER_MARKER")) + 2.0)
	var name_x: float = x0 + 8.0 + mark_w + 8.0
	cn.position.x = name_x
	cn.size.x = maxf(0.0, x_bid - name_x - 8.0)
	var name_w: float = x_bid - 8.0 - name_x
	var row_pad_v: float = 3.0 if tight else 5.0
	var maxq: float = 1.0
	for en in entries:
		if bool(en["live"]):
			maxq = maxf(maxq, maxf(float(en.get("bid_qty", 0.0)), float(en.get("ask_qty", 0.0))))
	for i in rows.size():
		var r: Dictionary = rows[i]
		var e: Dictionary = entries[i]
		var nm: Label = r["name"]
		_kit.fit_text(nm, Loc.commodity(str(e["c"])), name_w)
		var chip: HudKit.Plate = r["chip"]
		var tag: String = str(e["tag"])
		chip.visible = tag != ""
		var nh: float = HudKit.line_height(nm)
		var name_nat: float = _kit.natural_width(nm, Loc.commodity(str(e["c"])))
		var rh: float = maxf(26.0 if tight else 32.0, nh + 2.0 * row_pad_v)
		var chip_h: float = 0.0
		var chip_inline: bool = false
		var bidl: Label = r["bid"]
		var askl: Label = r["ask"]
		var live_row: bool = bool(e["live"])
		var vh: float = HudKit.line_height(bidl)
		var bar_h: float = 5.0 if tight else 6.0
		var live_floor: float = (row_pad_v + vh + 1.0 + bar_h + 2.0) if live_row else 0.0
		if tag != "":
			var tone: String = str(e.get("tag_tone", "bad" if live_row else "base"))
			var chip_bg: Color = HudTheme.SLATE
			var chip_fg: Color = HudTheme.BONE
			match tone:
				"good":
					chip_bg = HudTheme.TEAL_DARK
					chip_fg = HudTheme.BONE
				"neutral":
					chip_bg = HudTheme.OCHRE
					chip_fg = HudTheme.INK
				"bad":
					chip_bg = HudTheme.RUST_DARK
					chip_fg = HudTheme.BONE
			var inline_max: float = name_w - name_nat - 8.0
			if inline_max >= 64.0:
				_kit.set_tag(chip, tag, chip_bg, chip_fg, inline_max)
				var inline_lbl: Label = chip.get_meta("text")
				if inline_lbl.autowrap_mode == TextServer.AUTOWRAP_OFF and chip.size.x <= inline_max + 0.5 and chip.size.y <= nh + 8.0:
					chip_inline = true
			if not chip_inline:
				_kit.set_tag(chip, tag, chip_bg, chip_fg, name_w)
				var stacked_lbl: Label = chip.get_meta("text")
				if stacked_lbl.autowrap_mode != TextServer.AUTOWRAP_OFF:
					stacked_lbl.autowrap_mode = TextServer.AUTOWRAP_OFF
					stacked_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
					stacked_lbl.clip_text = true
					HudKit.refresh_theme(stacked_lbl)
					chip.size = Vector2(name_w, HudKit.line_height(stacked_lbl) + 4.0)
					stacked_lbl.position = Vector2.ZERO
					stacked_lbl.size = chip.size
					chip.queue_redraw()
			chip_h = chip.size.y
			if chip_inline:
				rh = maxf(maxf(rh, live_floor), chip_h + 2.0 * row_pad_v)
			else:
				rh = maxf(rh + chip_h + 1.0, live_floor)
		elif live_row:
			rh = maxf(rh, live_floor)
		var mk: Label = r["marker"]
		var sel: bool = str(e["c"]) == hud.active_commodity
		mk.text = tr("HUD_LADDER_MARKER") if sel else ""
		mk.position = Vector2(x0 + 8.0, y)
		mk.size = Vector2(mark_w, rh)
		nm.position = Vector2(name_x, y + row_pad_v)
		nm.size = Vector2(name_nat + 2.0 if chip_inline else name_w, nh)
		if tag != "":
			if chip_inline:
				chip.position = Vector2(nm.position.x + name_nat + 8.0, y + (rh - chip_h) * 0.5)
			else:
				chip.position = Vector2(nm.position.x, y + row_pad_v + nh + 1.0)
		bidl.text = "%.1f" % float(e["bid"]) if live_row else "—"
		askl.text = "%.1f" % float(e["ask"]) if live_row else "—"
		bidl.position = Vector2(x_bid, y + row_pad_v)
		bidl.size = Vector2(w_px, vh)
		askl.position = Vector2(x_ask, y + row_pad_v)
		askl.size = Vector2(w_px, vh)
		var bid_bar: HudKit.Plate = r["bid_bar"]
		var ask_bar: HudKit.Plate = r["ask_bar"]
		bid_bar.visible = live_row
		ask_bar.visible = live_row
		if live_row:
			var bid_col: Color = Palette.bid_color()
			var ask_col: Color = Palette.ask_color()
			bid_bar.position = Vector2(x_bid, y + row_pad_v + vh + 1.0)
			bid_bar.size = Vector2(w_px, bar_h)
			bid_bar.fill = depth_bar_track(bid_col)
			bid_bar.bar_color = bid_col
			bid_bar.bar_frac = float(e.get("bid_qty", 0.0)) / maxq
			bid_bar.queue_redraw()
			ask_bar.position = Vector2(x_ask, y + row_pad_v + vh + 1.0)
			ask_bar.size = Vector2(w_px, bar_h)
			ask_bar.fill = depth_bar_track(ask_col)
			ask_bar.bar_color = ask_col
			ask_bar.bar_frac = float(e.get("ask_qty", 0.0)) / maxq
			ask_bar.queue_redraw()
		if sel:
			board["sel_rect"] = Rect2(x0, y, w, rh)
		y += rh + (2.0 if tight else 4.0)
	var fr: HudKit.Plate = b["foot_rule"]
	fr.position = Vector2(HudLayout.BORDER, y + 1.0)
	fr.size = Vector2(p.size.x - 2.0 * HudLayout.BORDER, 2.0)
	var ft: Label = b["foot"]
	var foot_hint: String = tr("BOARD_HINT") if InputRemap.active_mode == InputRemap.InputMode.GAMEPAD else (tr("BOARD_HINT_KB") % [InputRemap.prompt_label("commodity"), InputRemap.prompt_label("dpad"), InputRemap.prompt_label(M0Loop.ACT_CANCEL)])
	_kit.fit_text(ft, foot_hint, w)
	var fh: float = HudKit.line_height(ft)
	if ft.autowrap_mode != TextServer.AUTOWRAP_OFF:
		fh = HudKit.wrapped_height(ft, ft.text, w)
	var foot_gap: float = 5.0 if tight else 10.0
	ft.position = Vector2(x0, y + foot_gap)
	ft.size = Vector2(w, fh)
	p.size.y = y + foot_gap + fh + (6.0 if tight else 10.0)
	_board_park_sig = park_sig
	park_below_map_status(p, ticker_panel, map_label)
	update_market_highlight()
	return true


func update_market_highlight() -> void:
	if market_highlight == null or not board.has("sel_rect"):
		return
	var r: Rect2 = board["sel_rect"]
	if Rect2(market_highlight.position, market_highlight.size) != r:
		HudTheme.place_focus_bar(market_highlight, r)
