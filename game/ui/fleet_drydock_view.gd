class_name FleetDrydockView
extends RefCounted
## Credit desk, drydock upgrades, and contracts column layout extracted from
## `FleetPanelView` (#280). Operates directly on `FleetPanelView.nodes` and `_kit`.

const CONTRACT_ROWS: int = 4
const MAX_ACTIVE_CONTRACT_ROWS: int = 2
const PAPER_TEXT_COLOR := HudTheme.INK


func layout_credit_desk(nodes: Dictionary, kit: HudKit, cd: Dictionary, p: Panel, x0: float, top_y: float, w: float, tight: bool, section_focused: bool = false, cr_cursor: int = 0) -> float:
	var rule: HudKit.Plate = nodes["cd_rule"]
	rule.position = Vector2(HudLayout.BORDER, top_y)
	rule.size = Vector2(p.size.x - 2.0 * HudLayout.BORDER, 2.0)
	var y: float = top_y + 2.0 + (0.0 if tight else 2.0)

	var title: Label = nodes["cd_title"]
	var status: Label = nodes["cd_status"]
	var b_lbl: Label = nodes["cd_borrow_lbl"]
	var s_lbl: Label = nodes["cd_service_lbl"]
	var b_bg: HudKit.Plate = nodes["cd_borrow_bg"]
	var s_bg: HudKit.Plate = nodes["cd_service_bg"]
	var hint: Label = nodes["cd_hint"]

	var can_borrow: bool = bool(cd.get("can_borrow", false))
	var can_service: bool = bool(cd.get("can_service", false))
	var borrow_amt: int = int(cd.get("borrow_amount", 0)) if can_borrow else int(cd.get("borrow_step", M0Loop.DEBT_STEP_CR))
	var service_amt: int = int(cd.get("service_amount", 0)) if can_service else int(cd.get("borrow_step", M0Loop.DEBT_STEP_CR))

	var t_text: String = tr("FLEET_CREDIT_DESK")
	var st_text: String = tr("FLEET_CREDIT_STATUS") % [Loc.group_digits(int(cd.get("total_debt", 0))), Loc.group_digits(int(cd.get("headroom", 0)))]
	var b_text: String = tr("FLEET_BTN_BORROW") % Loc.group_digits(borrow_amt)
	var s_text: String = tr("FLEET_BTN_SERVICE") % Loc.group_digits(service_amt)
	var h_text: String = tr("FLEET_CREDIT_HINT")

	var b_pad: float = 6.0 if tight else 10.0
	var gap: float = 10.0 if tight else 12.0
	var tw: float = kit.natural_width(title, t_text) + 4.0
	var sw: float = kit.natural_width(status, st_text) + 6.0
	var bw: float = kit.natural_width(b_lbl, b_text) + 2.0 * b_pad + 4.0
	var pay_w: float = kit.natural_width(s_lbl, s_text) + 2.0 * b_pad + 4.0
	var hw: float = kit.natural_width(hint, h_text) + 6.0
	var need_total: float = tw + sw + bw + pay_w + hw + 4.0 * gap
	if need_total > w:
		var scale: float = maxf(0.1, (w - 4.0 * gap) / maxf(1.0, tw + sw + bw + pay_w + hw))
		tw *= scale
		sw *= scale
		bw *= scale
		pay_w *= scale
		hw = maxf(40.0, w - 4.0 * gap - tw - sw - bw - pay_w)

	kit.fit_text(title, t_text, tw)
	kit.fit_text(status, st_text, sw)
	kit.fit_text(b_lbl, b_text, maxf(24.0, bw - 2.0 * b_pad))
	kit.fit_text(s_lbl, s_text, maxf(24.0, pay_w - 2.0 * b_pad))
	kit.fit_text(hint, h_text, hw)

	var lh: float = maxf(HudKit.line_height(title), maxf(HudKit.line_height(status), HudKit.line_height(hint)))
	var blh: float = HudKit.line_height(b_lbl)
	var slh: float = HudKit.line_height(s_lbl)
	var bh: float = maxf(lh, maxf(blh, slh) + (0.0 if tight else 2.0))

	var cx: float = x0
	title.position = Vector2(cx, y + (bh - HudKit.line_height(title)) * 0.5)
	title.size = Vector2(tw, HudKit.line_height(title))
	cx += tw + gap

	status.position = Vector2(cx, y + (bh - HudKit.line_height(status)) * 0.5)
	status.size = Vector2(sw, HudKit.line_height(status))
	cx += sw + gap

	var b_focused: bool = section_focused and cr_cursor == 0
	var s_focused: bool = section_focused and cr_cursor == 1
	b_bg.position = Vector2(cx, y)
	b_bg.size = Vector2(bw, bh)
	b_bg.fill = HudTheme.OCHRE if (can_borrow or b_focused) else HudTheme.PAPER_DEEP
	b_bg.edge = HudTheme.INK
	b_bg.border = 3.0 if b_focused else (2.0 if can_borrow else 1.0)
	b_bg.shadow = b_focused
	b_bg.queue_redraw()
	b_lbl.add_theme_color_override("font_color", HudTheme.INK if can_borrow else HudTheme.SLATE)
	b_lbl.position = Vector2(cx + b_pad, y + (bh - blh) * 0.5)
	b_lbl.size = Vector2(maxf(24.0, bw - 2.0 * b_pad), blh)
	cx += bw + gap

	s_bg.position = Vector2(cx, y)
	s_bg.size = Vector2(pay_w, bh)
	s_bg.fill = HudTheme.OCHRE if s_focused else (HudTheme.TEAL_DARK if can_service else HudTheme.PAPER_DEEP)
	s_bg.edge = HudTheme.INK
	s_bg.border = 3.0 if s_focused else (2.0 if can_service else 1.0)
	s_bg.shadow = s_focused
	s_bg.queue_redraw()
	s_lbl.add_theme_color_override("font_color", (HudTheme.INK if can_service else HudTheme.SLATE) if s_focused else (HudTheme.BONE if can_service else HudTheme.SLATE))
	s_lbl.position = Vector2(cx + b_pad, y + (bh - slh) * 0.5)
	s_lbl.size = Vector2(maxf(24.0, pay_w - 2.0 * b_pad), slh)

	var hint_x: float = x0 + w - hw
	hint.position = Vector2(hint_x, y + (bh - HudKit.line_height(hint)) * 0.5)
	hint.size = Vector2(hw, HudKit.line_height(hint))
	return y + bh + (0.0 if tight else 2.0)


func layout_drydock_and_contracts(
	nodes: Dictionary,
	kit: HudKit,
	rc: RunController,
	catalog: Array[Dictionary],
	upg_cursor: int,
	active_ctrs: Array[Dictionary],
	station_offers: Array[Dictionary],
	ux0: float,
	top: float,
	uw: float,
	tight: bool,
	offer_elig: Dictionary = {},
	drydock_focused: bool = true,
	contracts_focused: bool = false,
	ctr_cursor: int = 0,
	contract_badge: String = "",
) -> float:
	var uy: float = top
	var ut: Label = nodes["u_title"]
	kit.fit_text(ut, tr("FLEET_DRYDOCK"), uw)
	ut.position = Vector2(ux0, uy)
	ut.size = Vector2(uw, HudKit.line_height(ut))
	uy += HudKit.line_height(ut) + (0.0 if tight else 4.0)
	var u_rows: Array = nodes["u_rows"]
	var u_gap_y: float = 0.0 if tight else 2.0
	var u_pad_x: float = 8.0
	for i in u_rows.size():
		var ur: Dictionary = u_rows[i]
		var showu: bool = i < catalog.size()
		for ukey in ["bg", "name", "tier", "status"]:
			(ur[ukey] as CanvasItem).visible = showu
		if not showu:
			continue
		var item: Dictionary = catalog[i]
		var usel: bool = i == upg_cursor
		var ubg: HudKit.Plate = ur["bg"]
		var unm: Label = ur["name"]
		var utier: Label = ur["tier"]
		var ustat: Label = ur["status"]
		var maxed: bool = bool(item.get("maxed", false))
		var locked: bool = bool(item.get("locked", false))
		var next_price: int = int(item.get("next_price", 0))
		var stat_text: String = tr("FLEET_UPG_MAX") if maxed else (("%s · %s" % [tr("FLEET_UPG_LOCKED") % int(item.get("next_unlock_round", 0)), tr("FLEET_UPG_PRICE") % Loc.group_digits(next_price)]) if locked else tr("FLEET_UPG_PRICE") % Loc.group_digits(next_price))
		var tier_text: String = tr("FLEET_UPG_TIER") % [int(item.get("current_tier", 0)), int(item.get("max_tier", 0))]
		var tier_nat: float = kit.natural_width(utier, tier_text) + 4.0
		var stat_nat: float = kit.natural_width(ustat, stat_text) + 4.0
		var max_side: float = maxf(0.0, uw - 2.0 * u_pad_x - 12.0 - 80.0)
		var tier_w: float = tier_nat
		var stat_w: float = stat_nat
		if tier_nat + stat_nat > max_side:
			tier_w = minf(tier_nat, max_side * 0.32)
			stat_w = maxf(0.0, max_side - tier_w)
		var uname_w: float = maxf(80.0, uw - 2.0 * u_pad_x - tier_w - stat_w - 12.0)
		kit.fit_text(unm, str(item.get("name", item.get("id", ""))), uname_w)
		kit.fit_text(utier, tier_text, tier_w)
		kit.fit_text(ustat, stat_text, stat_w)
		var unm_h: float = HudKit.wrapped_height(unm, unm.text, uname_w) if unm.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(unm)
		var utier_h: float = HudKit.wrapped_height(utier, utier.text, tier_w) if utier.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(utier)
		var ustat_h: float = HudKit.wrapped_height(ustat, ustat.text, stat_w) if ustat.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(ustat)
		var cell_h: float = maxf(unm_h, maxf(utier_h, ustat_h)) + (0.0 if tight else 3.0)
		ubg.position = Vector2(ux0, uy)
		ubg.size = Vector2(uw, cell_h)
		ubg.fill = HudTheme.OCHRE if (usel and drydock_focused) else HudTheme.PAPER_DEEP
		ubg.edge = HudTheme.INK
		ubg.border = 3.0 if (usel and drydock_focused) else (1.5 if usel else 1.0)
		ubg.queue_redraw()
		var stat_col: Color = HudTheme.INK if usel else (HudTheme.TEAL_DARK if maxed else (HudTheme.RUST_DARK if (locked or rc.cr < next_price) else HudTheme.INK))
		unm.add_theme_color_override("font_color", HudTheme.INK)
		utier.add_theme_color_override("font_color", HudTheme.INK if usel else HudTheme.SLATE)
		ustat.add_theme_color_override("font_color", stat_col)
		unm.position = Vector2(ux0 + u_pad_x, uy)
		unm.size = Vector2(uname_w, cell_h)
		utier.position = Vector2(ux0 + u_pad_x + uname_w + 6.0, uy)
		utier.size = Vector2(tier_w, cell_h)
		ustat.position = Vector2(ux0 + uw - u_pad_x - stat_w, uy)
		ustat.size = Vector2(stat_w, cell_h)
		uy += cell_h + u_gap_y

	# Contracts & offers inside FleetPanel right column (#217, #265)
	var c_lines: Array = []
	for a in active_ctrs:
		if c_lines.size() >= MAX_ACTIVE_CONTRACT_ROWS:
			break
		c_lines.append({"text": tr("FLEET_CONTRACT_ACTIVE") % [int(a.get("qty_remaining", 0)), Loc.commodity(str(a.get("commodity", ""))), Loc.station(str(a.get("destination", ""))), int(a.get("rounds_remaining", 0))], "color": HudTheme.TEAL_DARK if bool(a.get("deliverable_now", false)) else PAPER_TEXT_COLOR, "offer_idx": -1})
	for oi in station_offers.size():
		if c_lines.size() >= CONTRACT_ROWS:
			break
		var o: Dictionary = station_offers[oi]
		var oid: String = str(o.get("id", ""))
		var can_accept: bool = bool(offer_elig.get(oid, FleetView.can_accept_contract(rc, oid).get("ok", false)))
		c_lines.append({"text": tr("FLEET_CONTRACT_OFFER") % [int(o.get("qty", 0)), Loc.commodity(str(o.get("commodity", ""))), Loc.station(str(o.get("destination", ""))), int(o.get("rounds_remaining", 0))], "color": HudTheme.RUST_DARK if can_accept else HudTheme.SLATE, "offer_idx": oi})
	uy += (0.0 if tight else 3.0)
	var ct: Label = nodes["c_title"]
	var cb: Label = nodes["c_badge"]
	var ct_h: float = HudKit.line_height(ct)
	cb.visible = contract_badge != ""
	if cb.visible:
		var cb_w: float = minf(uw * 0.45, kit.natural_width(cb, contract_badge) + 4.0)
		kit.fit_text(cb, contract_badge, cb_w)
		var ct_w: float = maxf(60.0, uw - cb_w - 8.0)
		kit.fit_text(ct, tr("FLEET_CONTRACTS"), ct_w)
		ct.position = Vector2(ux0, uy)
		ct.size = Vector2(ct_w, ct_h)
		cb.position = Vector2(ux0 + uw - cb_w, uy)
		cb.size = Vector2(cb_w, ct_h)
	else:
		kit.fit_text(ct, tr("FLEET_CONTRACTS"), uw)
		ct.position = Vector2(ux0, uy)
		ct.size = Vector2(uw, ct_h)
	uy += ct_h + (0.0 if tight else 1.0)
	var c_bgs: Array = nodes.get("c_bgs", []) as Array
	var c_rows: Array = nodes["c_rows"]
	for i in c_rows.size():
		var cl: Label = c_rows[i]
		var cbg: HudKit.Plate = c_bgs[i] if i < c_bgs.size() else null
		if c_lines.is_empty():
			cl.visible = (i == 0)
			if cbg != null:
				cbg.visible = false
			if i == 0:
				kit.fit_text(cl, tr("FLEET_CONTRACTS_NONE"), uw)
				var ch_none: float = HudKit.wrapped_height(cl, cl.text, uw) if cl.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(cl)
				cl.add_theme_color_override("font_color", HudTheme.SLATE)
				cl.position = Vector2(ux0, uy)
				cl.size = Vector2(uw, ch_none)
				if cbg != null and contracts_focused:
					cbg.position = Vector2(ux0 - 2.0, uy - 1.0)
					cbg.size = Vector2(uw + 4.0, ch_none + 2.0)
					cbg.fill = HudTheme.PAPER_DEEP
					cbg.edge = HudTheme.INK
					cbg.border = 2.0
					cbg.visible = true
					cbg.queue_redraw()
				uy += ch_none + (0.0 if tight else 2.0)
			continue
		var showc: bool = i < c_lines.size()
		cl.visible = showc
		if not showc:
			if cbg != null:
				cbg.visible = false
			continue
		var entry: Dictionary = c_lines[i]
		var is_focused_offer: bool = contracts_focused and int(entry.get("offer_idx", -1)) == ctr_cursor
		kit.fit_text(cl, str(entry["text"]), uw)
		var ch_row: float = HudKit.wrapped_height(cl, cl.text, uw) if cl.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(cl)
		cl.add_theme_color_override("font_color", HudTheme.INK if is_focused_offer else (entry["color"] as Color))
		cl.position = Vector2(ux0, uy)
		cl.size = Vector2(uw, ch_row)
		if cbg != null:
			cbg.visible = is_focused_offer
			if is_focused_offer:
				cbg.position = Vector2(ux0 - 2.0, uy - 1.0)
				cbg.size = Vector2(uw + 4.0, ch_row + 2.0)
				cbg.fill = HudTheme.OCHRE
				cbg.edge = HudTheme.INK
				cbg.border = 2.0
				cbg.queue_redraw()
		uy += ch_row + (0.0 if tight else 2.0)
	return uy
