class_name HudScroller
extends RefCounted
## Marquee scroll cycle and entry-aligned stepping for vertically scrolling HUD
## views (deck notes, modal bodies) extracted from MainScene (#37, #280).
##
## Holds no reference to MainScene.

## Marquee timing for the views that scroll vertically (the deck notes, a modal body).
const SIDEBAR_DWELL_TOP: float = 4.0
const SIDEBAR_DWELL_BOTTOM: float = 2.5
const SIDEBAR_SCROLL_SPEED: float = 36.0

## Seconds into the scroll cycle shared by every vertically scrolling view.
var scroll_t: float = 0.0
## Views that scroll when their content is taller: [{"clip": Control, "content": Control}].
var scrollers: Array = []


## Marquee offset (px) for content `overflow` px taller than its view, `t` seconds
## into the cycle: dwell at the top, scroll down, dwell at the bottom, jump back.
static func marquee_offset(t: float, overflow: float) -> float:
	if overflow <= 0.0:
		return 0.0
	var run: float = overflow / SIDEBAR_SCROLL_SPEED
	var cycle: float = SIDEBAR_DWELL_TOP + run + SIDEBAR_DWELL_BOTTOM
	var m: float = fposmod(t, cycle)
	if m < SIDEBAR_DWELL_TOP:
		return 0.0
	return minf(overflow, (m - SIDEBAR_DWELL_TOP) * SIDEBAR_SCROLL_SPEED)


func make_scroller(parent: Control, name: String) -> Dictionary:
	return TradingDeckView.make_scroller(parent, name, scrollers)


## Px by which a scrolling view's content outgrows its clip (0 when it fits).
static func scroll_overflow(view: Dictionary) -> float:
	return maxf(0.0, (view["content"] as Control).size.y - (view["clip"] as Control).size.y)


func update_scrollers(card_panel: Panel) -> void:
	for view in scrollers:
		var over: float = scroll_overflow(view)
		if over <= 0.0:
			if view.has("hide"):
				var hide_plate: HudKit.Plate = view["hide"]
				if hide_plate.visible:
					hide_plate.visible = false
			var content_zero: Control = view["content"]
			if content_zero.position.y != 0.0:
				content_zero.position.y = 0.0
			continue
		var stepped_t: float = float(HudMotion.step_index(scroll_t, HudMotion.FPS)) * HudMotion.STEP_S
		var off: float = marquee_offset(stepped_t, over)
		if view.has("entries"):
			off = step_offset(view, off, over, card_panel)
		var content: Control = view["content"]
		if not is_equal_approx(content.position.y, -off):
			content.position.y = -off


## A view of whole entries (the desk notes) never shows one cut off. The marquee offset is
## stepped down to the top of an entry; the last step is the first entry top that leaves
## everything below it in view (the bottom may then run short, never cut); and `hide`
## covers the sliver of a next entry that would show under the last whole one.
static func step_offset(view: Dictionary, off: float, over: float, card_panel: Panel) -> float:
	var spans: Array = view["entries"]
	var cover: HudKit.Plate = view["hide"]
	var h: float = (view["clip"] as Control).size.y
	var last: float = over
	for sp in spans:
		if float(sp[0]) >= over - 0.01:
			last = float(sp[0])
			break
	var stepped: float = last
	if off < over:
		stepped = 0.0
		for sp in spans:
			if float(sp[0]) <= off + 0.01:
				stepped = float(sp[0])
		stepped = minf(stepped, last)
	var whole: float = 0.0
	var cut: bool = false
	for sp in spans:
		var bottom: float = float(sp[1]) - stepped
		if bottom <= h + 0.01:
			whole = maxf(whole, bottom)
		elif float(sp[0]) - stepped < h - 0.5:
			cut = true
	cover.visible = over > 0.0 and cut
	if cover.visible:
		var sb: StyleBox = card_panel.get_theme_stylebox("panel")
		var next_fill: Color = (sb as StyleBoxFlat).bg_color if sb is StyleBoxFlat else HudTheme.PAPER
		var next_pos: Vector2 = Vector2(0.0, whole)
		var next_size: Vector2 = Vector2((view["clip"] as Control).size.x, h - whole)
		if cover.fill != next_fill or cover.position != next_pos or cover.size != next_size:
			cover.fill = next_fill
			cover.position = next_pos
			cover.size = next_size
			cover.queue_redraw()
	return stepped
