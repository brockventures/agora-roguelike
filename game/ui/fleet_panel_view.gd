class_name FleetPanelView
extends RefCounted
## Fleet tab panel view extracted from `res://scenes/main.gd` (#229, #256).
## Builds and refreshes the `FleetPanel` hull list, hull / shield / hold meters,
## ETA chips, cargo manifest, drydock upgrades, and contracts summary.
## Presentation only: nothing here writes sim state, saves or hashes.

const FLEET_ROWS: int = 3
const CONTRACT_ROWS: int = 4
const MAX_ACTIVE_CONTRACT_ROWS: int = 2
const FLEET_LIST_W: float = 360.0
const FLEET_DETAIL_W: float = 350.0
const FLEET_GAP: float = 16.0
const PAPER_TEXT_COLOR := HudTheme.INK
const FLEET_ARCH_TONES: Dictionary = {
	"HAULER": [HudTheme.OCHRE, HudTheme.INK],
	"INTERCEPTOR": [HudTheme.RUST_DARK, HudTheme.BONE],
	"FREIGHTER": [HudTheme.TEAL_DARK, HudTheme.BONE],
	"SCOUT": [HudTheme.BONE, HudTheme.INK],
	"SCRAP_BARGE": [HudTheme.INK, HudTheme.BONE],
}

var panel: Panel = null
var nodes: Dictionary = {}
var _kit: HudKit = null
var _sig: Array = []
var _hull_first: int = 0


func build(parent: Control, kit: HudKit) -> Panel:
	_kit = kit
	var p := Panel.new()
	p.name = "FleetPanel"
	HudTheme.style_panel(p, "SidebarPanel")
	p.clip_contents = true
	p.position = HudLayout.FLEET_RECT.position
	p.size = HudLayout.FLEET_RECT.size
	parent.add_child(p)
	panel = p

	nodes["eyebrow"] = kit.label(p, "FleetEyebrow", HudTheme.ROLE_LABEL, 12, HudTheme.RUST_DARK)
	nodes["title"] = kit.label(p, "FleetTitle", HudTheme.ROLE_TITLE, 22, PAPER_TEXT_COLOR)
	nodes["regime_lbl"] = kit.label(p, "FleetRegime", HudTheme.ROLE_LABEL, 12, HudTheme.TEAL_DARK, HORIZONTAL_ALIGNMENT_RIGHT)
	nodes["nav"] = kit.label(p, "FleetNav", HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_RIGHT)
	nodes["rule"] = kit.plate(p, Rect2(), HudTheme.INK)
	var hulls: Array = []
	for i in FLEET_ROWS:
		var bg: HudKit.Plate = kit.plate(p, Rect2(), HudTheme.OCHRE, HudTheme.INK, 3.0)
		bg.shadow = true
		var arch_chip: HudKit.Plate = kit.tag(p, "FleetArch%d" % i)
		var arch_lbl: Label = arch_chip.get_meta("text")
		arch_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		arch_lbl.clip_text = true
		var st_lbl: Label = kit.label(p, "FleetStatus%d" % i, HudTheme.ROLE_LABEL, 12, HudTheme.TEAL_DARK)
		st_lbl.vertical_alignment = VERTICAL_ALIGNMENT_TOP
		st_lbl.clip_text = true
		hulls.append({
			"bg": bg,
			"marker": kit.label(p, "FleetMarker%d" % i, HudTheme.ROLE_READOUT, 14, PAPER_TEXT_COLOR),
			"name": kit.label(p, "FleetHull%d" % i, HudTheme.ROLE_TITLE, 17, PAPER_TEXT_COLOR),
			"tag": arch_chip,
			"status": st_lbl,
			"cargo": kit.label(p, "FleetHold%d" % i, HudTheme.ROLE_READOUT, 15, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_RIGHT),
		})
	nodes["hulls"] = hulls
	nodes["wm_buy_bg"] = kit.plate(p, Rect2(), HudTheme.PAPER_DEEP, HudTheme.INK, 2.0)
	nodes["wm_buy_lbl"] = kit.label(p, "FleetWingmanBuy", HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_CENTER)
	nodes["wm_role_bg"] = kit.plate(p, Rect2(), HudTheme.PAPER_DEEP, HudTheme.INK, 2.0)
	nodes["wm_role_lbl"] = kit.label(p, "FleetWingmanRole", HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_CENTER)
	nodes["fence_bg"] = kit.plate(p, Rect2(), HudTheme.PAPER_DEEP, HudTheme.INK, 2.0)
	nodes["fence_lbl"] = kit.label(p, "FleetFenceClaim", HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_CENTER)
	nodes["overburn_bg"] = kit.plate(p, Rect2(), HudTheme.PAPER_DEEP, HudTheme.INK, 2.0)
	nodes["overburn_lbl"] = kit.label(p, "FleetOverburn", HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_CENTER)
	nodes["cd_rule"] = kit.plate(p, Rect2(), HudTheme.INK)
	nodes["cd_title"] = kit.label(p, "FleetCreditDesk", HudTheme.ROLE_LABEL, 12, HudTheme.RUST_DARK)
	nodes["cd_status"] = kit.label(p, "FleetCreditStatus", HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR)
	var cd_borrow_bg: HudKit.Plate = kit.plate(p, Rect2(), HudTheme.PAPER_DEEP, HudTheme.INK, 2.0)
	var cd_service_bg: HudKit.Plate = kit.plate(p, Rect2(), HudTheme.PAPER_DEEP, HudTheme.INK, 2.0)
	nodes["cd_borrow_bg"] = cd_borrow_bg
	nodes["cd_borrow_lbl"] = kit.label(p, "FleetCreditBorrow", HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_CENTER)
	nodes["cd_service_bg"] = cd_service_bg
	nodes["cd_service_lbl"] = kit.label(p, "FleetCreditService", HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_CENTER)
	nodes["cd_hint"] = kit.label(p, "FleetCreditHint", HudTheme.ROLE_LABEL, 12, HudTheme.SLATE, HORIZONTAL_ALIGNMENT_RIGHT)
	nodes["sh_rule"] = kit.plate(p, Rect2(), HudTheme.INK)
	nodes["sh_div"] = kit.plate(p, Rect2(), HudTheme.INK)
	nodes["short_title"] = kit.label(p, "FleetShortTitle", HudTheme.ROLE_LABEL, 12, HudTheme.RUST_DARK)
	nodes["short_status"] = kit.label(p, "FleetShortStatus", HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR)
	nodes["short_open_bg"] = kit.plate(p, Rect2(), HudTheme.PAPER_DEEP, HudTheme.INK, 2.0)
	nodes["short_open_lbl"] = kit.label(p, "FleetShortOpen", HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_CENTER)
	nodes["short_cover_bg"] = kit.plate(p, Rect2(), HudTheme.PAPER_DEEP, HudTheme.INK, 2.0)
	nodes["short_cover_lbl"] = kit.label(p, "FleetShortCover", HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_CENTER)
	nodes["hull_title"] = kit.label(p, "FleetHullStartTitle", HudTheme.ROLE_LABEL, 12, HudTheme.RUST_DARK)
	nodes["hull_prev_bg"] = kit.plate(p, Rect2(), HudTheme.PAPER_DEEP, HudTheme.INK, 2.0)
	nodes["hull_prev_lbl"] = kit.label(p, "FleetHullPrev", HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_CENTER)
	nodes["hull_name"] = kit.label(p, "FleetHullStartName", HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_CENTER)
	nodes["hull_next_bg"] = kit.plate(p, Rect2(), HudTheme.PAPER_DEEP, HudTheme.INK, 2.0)
	nodes["hull_next_lbl"] = kit.label(p, "FleetHullNext", HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_CENTER)
	nodes["hull_act_bg"] = kit.plate(p, Rect2(), HudTheme.PAPER_DEEP, HudTheme.INK, 2.0)
	nodes["hull_act_lbl"] = kit.label(p, "FleetHullStartAct", HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_CENTER)
	nodes["divider"] = kit.plate(p, Rect2(), HudTheme.INK)
	nodes["divider2"] = kit.plate(p, Rect2(), HudTheme.INK)
	nodes["d_name"] = kit.label(p, "FleetDetailName", HudTheme.ROLE_TITLE, 17, PAPER_TEXT_COLOR)
	nodes["d_tag"] = kit.tag(p, "FleetDetailArch")
	nodes["d_state"] = kit.tag(p, "FleetDetailState")
	nodes["d_eta"] = kit.tag(p, "FleetDetailEta")
	var stats: Array = []
	for i in 3:
		stats.append({
			"name": kit.label(p, "FleetStat%d" % i, HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR),
			"bar": kit.plate(p, Rect2(), HudTheme.PAPER_DEEP, HudTheme.INK, 2.0),
			"value": kit.label(p, "FleetStatValue%d" % i, HudTheme.ROLE_READOUT, 15, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_RIGHT),
		})
	nodes["stats"] = stats
	nodes["m_title"] = kit.label(p, "FleetManifest", HudTheme.ROLE_LABEL, 12, HudTheme.RUST_DARK)
	var rows: Array = []
	for i in Transit.COMMODITIES.size():
		rows.append({
			"name": kit.label(p, "FleetName%d" % i, HudTheme.ROLE_TITLE, 15, PAPER_TEXT_COLOR),
			"qty": kit.label(p, "FleetQty%d" % i, HudTheme.ROLE_READOUT, 15, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_RIGHT),
		})
	nodes["rows"] = rows
	nodes["c_title"] = kit.label(p, "FleetContracts", HudTheme.ROLE_LABEL, 12, HudTheme.RUST_DARK)
	nodes["c_badge"] = kit.label(p, "FleetContractBind", HudTheme.ROLE_LABEL, 12, HudTheme.RUST_DARK, HORIZONTAL_ALIGNMENT_RIGHT)
	var c_bgs: Array = []
	var c_rows: Array = []
	for i in CONTRACT_ROWS:
		var cbg: HudKit.Plate = kit.plate(p, Rect2(), HudTheme.OCHRE, HudTheme.INK, 2.0)
		cbg.visible = false
		c_bgs.append(cbg)
	nodes["c_bgs"] = c_bgs
	for i in CONTRACT_ROWS:
		var cl: Label = kit.label(p, "FleetContract%d" % i, HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR)
		cl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		c_rows.append(cl)
	nodes["c_rows"] = c_rows
	nodes["u_title"] = kit.label(p, "FleetDrydock", HudTheme.ROLE_LABEL, 12, HudTheme.RUST_DARK)
	var u_rows: Array = []
	for i in 4:
		u_rows.append({
			"bg": kit.plate(p, Rect2(), HudTheme.PAPER_DEEP, HudTheme.INK, 2.0),
			"name": kit.label(p, "FleetUpgName%d" % i, HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR),
			"tier": kit.label(p, "FleetUpgTier%d" % i, HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR),
			"status": kit.label(p, "FleetUpgStatus%d" % i, HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_RIGHT),
		})
	nodes["u_rows"] = u_rows
	nodes["foot_rule"] = kit.plate(p, Rect2(), HudTheme.INK)
	var udesc: Label = kit.label(p, "FleetUpgDesc", HudTheme.ROLE_HINT, 13, HudTheme.SLATE)
	udesc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	nodes["u_desc"] = udesc
	nodes["foot"] = kit.label(p, "FleetCargo", HudTheme.ROLE_HINT, 14, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_RIGHT)
	panel.visible = false
	return panel


static func contract_binding_badge() -> String:
	var entry: Dictionary = InputRemap.capture().get(M0Loop.ACT_ACCEPT_CONTRACT, {})
	var parts: PackedStringArray = []
	var joy: Array = entry.get(InputRemap.SLOT_JOY, [])
	var keys: Array = entry.get(InputRemap.SLOT_KEY, [])
	if not joy.is_empty():
		parts.append(InputRemap.code_label(InputRemap.SLOT_JOY, int(joy[0])))
	if not keys.is_empty():
		parts.append(InputRemap.code_label(InputRemap.SLOT_KEY, int(keys[0])))
	return " / ".join(parts)


static func meter_color(pct: int, base: Color) -> Color:
	return Palette.ask_color() if pct < 35 else base


func _changed(value: Array) -> bool:
	if _sig == value:
		return false
	_sig = value
	return true


func refresh(rc: RunController, loop: M0Loop, text_scale: float) -> void:
	if panel == null or _kit == null:
		return
	var cargo: Dictionary = rc.cargo
	var manifest: Array = []
	for c in Transit.COMMODITIES:
		if int(cargo.get(c, 0)) > 0:
			manifest.append([c, int(cargo[c])])
	var status: Dictionary = FleetView.status_of(rc)
	var cursor: int = loop.selected_hull()
	var catalog: Array[Dictionary] = FleetView.upgrade_catalog(rc)
	var upg_cursor: int = FleetView.step_upgrade_cursor(loop.upgrade_cursor, 0)
	var active_ctrs: Array[Dictionary] = FleetView.active_contracts_of(rc)
	var offer_station: String = str(status["station"]) if str(status["state"]) == FleetView.STATE_DOCKED else ""
	var station_offers: Array[Dictionary] = FleetView.station_offers_of(rc, offer_station)
	var upg_sig: Array = []
	for item in catalog:
		upg_sig.append([item["id"], item["current_tier"], item["next_price"], item["locked"], item["maxed"], item["next_unlock_round"]])
	var ctr_sig: Array = []
	for a in active_ctrs:
		ctr_sig.append(["a", a.get("id", ""), a.get("qty_remaining", 0), a.get("commodity", ""), a.get("destination", ""), a.get("rounds_remaining", 0)])
	var offer_elig: Dictionary = {}
	for o in station_offers:
		var oid: String = str(o.get("id", ""))
		var can_accept: bool = bool(FleetView.can_accept_contract(rc, oid).get("ok", false))
		offer_elig[oid] = can_accept
		ctr_sig.append(["o", oid, o.get("qty", 0), o.get("commodity", ""), o.get("destination", ""), o.get("rounds_remaining", 0), can_accept])
	var cd: Dictionary = loop.credit_desk_state()
	var fence_lots: Array[Dictionary] = loop.fenced_lots_available()
	var ob_info: Dictionary = loop.storm_delay_info()
	var regime_info: Dictionary = loop.macro_regime_info()
	var mandate_info: Dictionary = loop.active_mandate_info()
	var sd: Dictionary = loop.short_desk_state()
	var hs: Dictionary = loop.hull_selector_state()
	var sd_pos_raw: Array = sd.get("positions", [])
	var sd_sel_sig: Array = []
	if not sd_pos_raw.is_empty():
		var sd_i: int = clampi(int(sd.get("selected_index", 0)), 0, sd_pos_raw.size() - 1)
		var sd_p: Dictionary = sd_pos_raw[sd_i]
		sd_sel_sig = [sd_p.get("id", ""), sd_p.get("commodity", ""), sd_p.get("qty", 0), sd_p.get("entry_price", 0), sd_p.get("unrealized_pnl_cr", 0)]
	var short_sig: Array = [sd.get("open_count", 0), sd.get("unrealized_pnl_cr", 0), sd.get("remaining_units", 0), sd.get("can_open", false), sd.get("can_cover", false), sd.get("commodity", ""), sd_sel_sig]
	var ship_sig: Array = []
	for s in rc.ships:
		if s is Dictionary:
			var sd_s: Dictionary = s
			ship_sig.append([str(sd_s.get("id", "")), int(sd_s.get("hull_value_cr", 0)), str(sd_s.get("archetype", "")), int(sd_s.get("hull_pct", -1)), int(sd_s.get("shield_pct", -1)), bool(sd_s.get("auxiliary", false)), str(sd_s.get("role", ""))])
		else:
			ship_sig.append(str(s))
	var status_sig: Array = [str(status.get("state", "")), str(status.get("station", "")), str(status.get("destination", "")), int(status.get("eta_rounds", 0))]
	var cd_sig: Array = [bool(cd.get("can_borrow", false)), bool(cd.get("can_service", false)), int(cd.get("borrow_amount", 0)), int(cd.get("service_amount", 0)), int(cd.get("borrow_step", 0)), int(cd.get("total_debt", 0)), int(cd.get("headroom", 0))]
	var fence_sig: Array = []
	for lot in fence_lots:
		fence_sig.append([str(lot.get("id", "")), str(lot.get("commodity", "")), int(lot.get("qty", 0)), int(lot.get("unit_price_cr", 0))])
	var ob_sig: Array = [bool(ob_info.get("active", false)), int(ob_info.get("fuel_units", 0)), int(ob_info.get("hull_pct", 0)), bool(ob_info.get("can_fuel", false)), bool(ob_info.get("can_hull", false))]
	var fh: Dictionary = hs.get("focused_hull", {})
	var fh_sig: Array = [str(fh.get("id", "")), bool(fh.get("unlocked", true)), bool(fh.get("selected", true)), bool(fh.get("can_unlock", false)), int(fh.get("unlock_cost", 0))]
	var hull_sig: Array = [hs.get("cursor", 0), hs.get("selected_hull", ""), hs.get("active_hull", ""), hs.get("severance_points", 0), (hs.get("hulls", []) as Array).size(), fh_sig]
	var contract_badge: String = contract_binding_badge() if not station_offers.is_empty() else ""
	var fleet_section: int = loop.fleet_section
	var ctr_cursor: int = clampi(loop.contract_cursor, 0, maxi(0, station_offers.size() - 1))
	var cr_cursor: int = clampi(loop.credit_cursor, 0, 1)
	if not _changed([ship_sig, cursor, manifest, rc.get_total_cargo(), rc.cargo_capacity, status_sig, rc.cr, upg_cursor, upg_sig, ctr_sig, contract_badge, cd_sig, fence_sig, ob_sig, str(regime_info.get("name", "")), str(mandate_info.get("name", "")), short_sig, hull_sig, fleet_section, ctr_cursor, cr_cursor, Palette.current(), Loc.current(), _kit.text_scale]):
		return

	var p: Panel = panel
	var tight: bool = text_scale > 1.0
	var x0: float = HudLayout.BORDER + HudLayout.PAD
	var w: float = p.size.x - 2.0 * x0
	var top: float = _layout_header(rc, p, x0, w, tight, regime_info, mandate_info)

	# --- Left column: the hull list (HullRow) + Wingman controls (#266) ---
	var lw: float = FLEET_LIST_W
	var ly: float = _layout_hull_list(rc, loop, status, cursor, x0, top, lw, tight, fleet_section == M0Loop.FleetSection.HULLS)

	# --- Middle column: the selected hull (stats, ETA, manifest, Fence/Overburn) ---
	var rx: float = x0 + lw + FLEET_GAP
	var rw: float = FLEET_DETAIL_W
	var ry: float = _layout_selected_hull(rc, status, cursor, manifest, fence_lots, ob_info, rx, top, rw, tight)

	# --- Right column: Drydock Upgrades & Contracts (#215, #217) ---
	var ux0: float = rx + rw + FLEET_GAP
	var uw: float = x0 + w - ux0
	var uy: float = _layout_drydock_and_contracts(rc, catalog, upg_cursor, active_ctrs, station_offers, ux0, top, uw, tight, offer_elig, fleet_section == M0Loop.FleetSection.DRYDOCK, fleet_section == M0Loop.FleetSection.CONTRACTS, ctr_cursor)

	var bottom: float = maxf(maxf(ly, ry), uy) + (0.0 if tight else 2.0)
	var dv: HudKit.Plate = nodes["divider"]
	dv.position = Vector2(x0 + lw + FLEET_GAP * 0.5 - 1.0, top)
	dv.size = Vector2(2.0, bottom - top)
	var dv2: HudKit.Plate = nodes["divider2"]
	dv2.position = Vector2(rx + rw + FLEET_GAP * 0.5 - 1.0, top)
	dv2.size = Vector2(2.0, bottom - top)
	# --- Full-width Credit Desk toolbar row (#252) ---
	bottom = _layout_credit_desk(cd, p, x0, bottom, w, tight, fleet_section == M0Loop.FleetSection.CREDIT_DESK, cr_cursor)
	# --- Full-width Short Desk & Starting Hull selector bar (#235) ---
	bottom = _layout_short_and_hull_bar(sd, hs, p, x0, bottom, w, tight)
	var fr: HudKit.Plate = nodes["foot_rule"]
	fr.position = Vector2(HudLayout.BORDER, bottom)
	fr.size = Vector2(p.size.x - 2.0 * HudLayout.BORDER, 2.0)
	var ft: Label = nodes["foot"]
	var ft_text: String = tr("HUD_CARGO_TOTAL") % [rc.get_total_cargo(), rc.cargo_capacity]
	var ft_w: float = minf(w * 0.35, maxf(140.0, _kit.natural_width(ft, ft_text) + 8.0))
	_kit.fit_text(ft, ft_text, ft_w)
	var udesc: Label = nodes["u_desc"]
	var desc_text: String = ""
	if upg_cursor >= 0 and upg_cursor < catalog.size():
		var fitem: Dictionary = catalog[upg_cursor]
		var fname: String = str(fitem.get("name", fitem.get("id", "")))
		var fsum: String = str(fitem.get("summary", ""))
		desc_text = ("%s: %s" % [fname, fsum]) if fsum != "" else fname
	var udesc_w: float = maxf(120.0, w - ft_w - 16.0)
	_kit.fit_text(udesc, desc_text, udesc_w)
	var udesc_h: float = HudKit.wrapped_height(udesc, udesc.text, udesc_w) if udesc.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(udesc)
	var ft_h: float = HudKit.wrapped_height(ft, ft.text, ft_w) if ft.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(ft)
	var foot_h: float = maxf(ft_h, udesc_h)
	var fy: float = bottom + 2.0 + (0.0 if tight else 2.0)
	udesc.visible = desc_text != ""
	udesc.position = Vector2(x0, fy)
	udesc.size = Vector2(udesc_w, foot_h)
	ft.position = Vector2(x0 + w - ft_w, fy)
	ft.size = Vector2(ft_w, foot_h)
	p.size.y = fy + foot_h + (1.0 if tight else 3.0)


func _layout_header(rc: RunController, p: Panel, x0: float, w: float, tight: bool, regime_info: Dictionary = {}, mandate_info: Dictionary = {}) -> float:
	var y: float = HudLayout.BORDER + (0.0 if tight else 3.0)
	var eb: Label = nodes["eyebrow"]
	var ti: Label = nodes["title"]
	var nav: Label = nodes["nav"]
	var reg_lbl: Label = nodes["regime_lbl"]
	_kit.fit_text(eb, tr("FLEET_HULLS") % rc.ships.size(), w)
	ti.text = tr("FLEET_TITLE")
	var eh: float = HudKit.line_height(eb)
	var th: float = HudKit.line_height(ti)
	eb.position = Vector2(x0, y)
	eb.size = Vector2(w, eh)
	var ti_w: float = _kit.natural_width(ti, ti.text) + 2.0
	ti.position = Vector2(x0, y + eh)
	ti.size = Vector2(ti_w, th)
	_kit.fit_text(nav, tr("FLEET_NAV"), 140.0)
	nav.visible = rc.ships.size() > 1
	nav.position = Vector2(x0 + w - 140.0, y + eh + th - HudKit.line_height(nav) - 2.0)
	nav.size = Vector2(140.0, HudKit.line_height(nav))
	var r_name: String = str(regime_info.get("name", "")).to_upper()
	var m_name: String = str(mandate_info.get("name", "")).to_upper()
	var ind_text: String = ""
	if r_name != "" and m_name != "":
		ind_text = tr("FLEET_REGIME_MANDATE_IND") % [tr("FLEET_REGIME_IND") % r_name, tr("FLEET_MANDATE_IND") % m_name]
	elif r_name != "":
		ind_text = tr("FLEET_REGIME_IND") % r_name
	elif m_name != "":
		ind_text = tr("FLEET_MANDATE_IND") % m_name
	reg_lbl.visible = ind_text != ""
	if reg_lbl.visible:
		var reg_right: float = (nav.position.x - 10.0) if nav.visible else (x0 + w)
		var reg_x: float = ti.position.x + ti_w + 12.0
		var reg_w: float = maxf(60.0, reg_right - reg_x)
		_kit.fit_text(reg_lbl, ind_text, reg_w)
		var rl_h: float = HudKit.line_height(reg_lbl)
		reg_lbl.position = Vector2(reg_x, y + eh + th - rl_h - 2.0)
		reg_lbl.size = Vector2(reg_w, rl_h)
	y += eh + th + (0.0 if tight else 2.0)
	var rule: HudKit.Plate = nodes["rule"]
	rule.position = Vector2(HudLayout.BORDER, y)
	rule.size = Vector2(p.size.x - 2.0 * HudLayout.BORDER, 2.0)
	return y + 2.0 + (0.0 if tight else 2.0)


static func role_label(role: String) -> String:
	return Loc.t("FLEET_ROLE_SHUTTLE" if role == RunController.WINGMAN_ROLE_SHUTTLE else "FLEET_ROLE_ESCORT")


func _layout_hull_list(rc: RunController, loop: M0Loop, status: Dictionary, cursor: int, x0: float, top: float, lw: float, tight: bool, section_focused: bool = true) -> float:
	var ly: float = top
	var first: int = FleetView.window_start(cursor, rc.ships.size(), FLEET_ROWS)
	_hull_first = first
	var hulls: Array = nodes["hulls"]
	for k in hulls.size():
		var r: Dictionary = hulls[k]
		var idx: int = first + k
		var show: bool = idx < rc.ships.size()
		for key in ["bg", "marker", "name", "tag", "status", "cargo"]:
			(r[key] as CanvasItem).visible = show
		if not show:
			continue
		var ship = rc.ships[idx]
		var is_aux: bool = ship is Dictionary and bool((ship as Dictionary).get("auxiliary", false))
		var sel: bool = idx == cursor
		var nm: Label = r["name"]
		var mk: Label = r["marker"]
		var st: Label = r["status"]
		var cg: Label = r["cargo"]
		var chip: HudKit.Plate = r["tag"]
		var bg: HudKit.Plate = r["bg"]
		nm.text = tr("FLEET_HULL_N") % (idx + 1)
		mk.text = "›" if sel else ""
		var docked: bool = str(status["state"]) == FleetView.STATE_DOCKED
		var where: String = (tr("FLEET_DOCKED") % Loc.station(str(status["station"])) if docked else tr("FLEET_TRANSIT") % Loc.station(str(status["destination"])))
		if is_aux:
			where = role_label(str((ship as Dictionary).get("role", RunController.WINGMAN_ROLE_ESCORT)))
		var tone: Array = FLEET_ARCH_TONES[FleetView.archetype_of(ship)]
		var hold_w: float = 76.0
		var status_w: float = lw - 28.0 - 12.0
		# Cargo: the one corp hold lives on the lead hull; the others carry none of their own.
		cg.text = (tr("FLEET_HOLD_VALUE") % [rc.get_total_cargo(), rc.cargo_capacity]) if idx == 0 else tr("FLEET_NO_HOLD")
		_kit.fit_text(cg, cg.text, hold_w)
		var chip_text: String = role_label(str((ship as Dictionary).get("role", RunController.WINGMAN_ROLE_ESCORT))) if is_aux else FleetView.archetype_label(ship)
		var cg_used_w: float = hold_w if idx == 0 else minf(hold_w, maxf(18.0, _kit.natural_width(cg, cg.text) + 4.0))
		var chip_max_w: float = maxf(84.0, lw - 28.0 - _kit.natural_width(nm, nm.text) - 6.0 - cg_used_w - 14.0)
		_kit.set_tag(chip, chip_text, tone[0], tone[1], chip_max_w)
		var chip_lbl: Label = chip.get_meta("text")
		if chip_lbl.autowrap_mode != TextServer.AUTOWRAP_OFF:
			# Prevent 2-line wrapping inside FleetArch chips under narrow/pseudo-130% rows.
			chip_lbl.autowrap_mode = TextServer.AUTOWRAP_OFF
			chip_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			chip_lbl.clip_text = true
			HudKit.refresh_theme(chip_lbl)
			chip.size = Vector2(chip_max_w, HudKit.line_height(chip_lbl) + 4.0)
			chip_lbl.position = Vector2.ZERO
			chip_lbl.size = chip.size
			chip.queue_redraw()
		st.vertical_alignment = VERTICAL_ALIGNMENT_TOP
		st.clip_text = true
		# Set width before fit_text so Godot never wraps against zero width.
		st.size.x = status_w
		_kit.fit_text(st, where, status_w)
		var sth: float = HudKit.wrapped_height(st, st.text, status_w) if st.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(st)
		var pad_v: float = 0.0 if tight else 3.0
		var rh: float = HudKit.line_height(nm) + sth + (0.0 if tight else 6.0)
		st.add_theme_color_override("font_color", HudTheme.INK if sel else (HudTheme.TEAL_DARK if docked else HudTheme.RUST_DARK))
		bg.position = Vector2(x0, ly)
		bg.size = Vector2(lw, rh)
		bg.fill = HudTheme.OCHRE if section_focused else HudTheme.PAPER_DEEP
		bg.edge = HudTheme.INK
		bg.border = 3.0 if section_focused else 1.5
		bg.shadow = section_focused
		bg.visible = sel
		bg.queue_redraw()
		mk.position = Vector2(x0 + 10.0, ly + pad_v + 1.0)
		mk.size = Vector2(16.0, HudKit.line_height(mk))
		var nw: float = _kit.natural_width(nm, nm.text) + 2.0
		nm.position = Vector2(x0 + 28.0, ly + pad_v)
		nm.size = Vector2(nw, HudKit.line_height(nm))
		chip.position = Vector2(x0 + 28.0 + nw + 6.0, ly + pad_v + (HudKit.line_height(nm) - chip.size.y) * 0.5)
		st.position = Vector2(x0 + 28.0, ly + pad_v + HudKit.line_height(nm) + (0.0 if tight else 1.0))
		st.size = Vector2(status_w, sth)
		cg.position = Vector2(x0 + lw - 10.0 - hold_w, ly + pad_v)
		cg.size = Vector2(hold_w, HudKit.line_height(cg))
		ly += rh + (0.0 if tight else 2.0)
	# Wingman purchase & role toggle controls beneath the 3-hull roster (#266).
	var wm_buy_bg: HudKit.Plate = nodes["wm_buy_bg"]
	var wm_buy_lbl: Label = nodes["wm_buy_lbl"]
	var wm_role_bg: HudKit.Plate = nodes["wm_role_bg"]
	var wm_role_lbl: Label = nodes["wm_role_lbl"]
	var wm_count: int = rc.wingman_count()
	var next_model: String = loop.next_wingman_model()
	var buy_check: Dictionary = rc.can_buy_wingman(next_model)
	var can_buy: bool = bool(buy_check.get("ok", false))
	var next_price: int = int(buy_check.get("price", RunController.WINGMAN_MODELS[next_model]["price_cr"]))
	var buy_text: String = (tr("FLEET_BTN_WINGMAN_MAX") % [wm_count, RunController.MAX_WINGMEN]) if wm_count >= RunController.MAX_WINGMEN else (tr("FLEET_BTN_BUY_WINGMAN") % Loc.group_digits(next_price))
	var sel_ship = rc.ships[cursor] if cursor < rc.ships.size() else {}
	var sel_is_aux: bool = sel_ship is Dictionary and bool((sel_ship as Dictionary).get("auxiliary", false))
	var btn_gap: float = 6.0
	var bw_total: float = lw
	var role_w: float = (lw - btn_gap) * 0.48 if sel_is_aux else 0.0
	var buy_w: float = (lw - btn_gap - role_w) if sel_is_aux else bw_total
	var buy_text_w: float = maxf(40.0, buy_w - 10.0)
	_kit.fit_text(wm_buy_lbl, buy_text, buy_text_w)
	var buy_h: float = HudKit.wrapped_height(wm_buy_lbl, wm_buy_lbl.text, buy_text_w) if wm_buy_lbl.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(wm_buy_lbl)
	var role_text_w: float = maxf(40.0, role_w - 8.0)
	var role_h: float = 0.0
	if sel_is_aux:
		var r_text: String = tr("FLEET_BTN_TOGGLE_ROLE") % role_label(str((sel_ship as Dictionary).get("role", RunController.WINGMAN_ROLE_ESCORT)))
		_kit.fit_text(wm_role_lbl, r_text, role_text_w)
		role_h = HudKit.wrapped_height(wm_role_lbl, wm_role_lbl.text, role_text_w) if wm_role_lbl.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(wm_role_lbl)
	var bh: float = maxf(buy_h, role_h) + (0.0 if tight else 3.0)
	wm_buy_bg.visible = true
	wm_buy_lbl.visible = true
	wm_buy_bg.position = Vector2(x0, ly)
	wm_buy_bg.size = Vector2(buy_w, bh)
	wm_buy_bg.fill = HudTheme.OCHRE if can_buy else HudTheme.PAPER_DEEP
	wm_buy_bg.edge = HudTheme.INK
	wm_buy_bg.border = 2.0 if can_buy else 1.0
	wm_buy_bg.queue_redraw()
	wm_buy_lbl.add_theme_color_override("font_color", HudTheme.INK if can_buy else HudTheme.SLATE)
	wm_buy_lbl.position = Vector2(x0 + 5.0, ly + (bh - buy_h) * 0.5)
	wm_buy_lbl.size = Vector2(buy_text_w, buy_h)
	wm_role_bg.visible = sel_is_aux
	wm_role_lbl.visible = sel_is_aux
	if sel_is_aux:
		var rx_b: float = x0 + buy_w + btn_gap
		wm_role_bg.position = Vector2(rx_b, ly)
		wm_role_bg.size = Vector2(role_w, bh)
		wm_role_bg.fill = HudTheme.TEAL_DARK
		wm_role_bg.edge = HudTheme.INK
		wm_role_bg.border = 2.0
		wm_role_bg.queue_redraw()
		wm_role_lbl.add_theme_color_override("font_color", HudTheme.BONE)
		wm_role_lbl.position = Vector2(rx_b + 4.0, ly + (bh - role_h) * 0.5)
		wm_role_lbl.size = Vector2(role_text_w, role_h)
	ly += bh + (0.0 if tight else 2.0)
	return ly


func _layout_credit_desk(cd: Dictionary, p: Panel, x0: float, top_y: float, w: float, tight: bool, section_focused: bool = false, cr_cursor: int = 0) -> float:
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
	var tw: float = _kit.natural_width(title, t_text) + 4.0
	var sw: float = _kit.natural_width(status, st_text) + 6.0
	var bw: float = _kit.natural_width(b_lbl, b_text) + 2.0 * b_pad + 4.0
	var pay_w: float = _kit.natural_width(s_lbl, s_text) + 2.0 * b_pad + 4.0
	var hw: float = _kit.natural_width(hint, h_text) + 6.0
	var need_total: float = tw + sw + bw + pay_w + hw + 4.0 * gap
	if need_total > w:
		var scale: float = maxf(0.1, (w - 4.0 * gap) / maxf(1.0, tw + sw + bw + pay_w + hw))
		tw *= scale
		sw *= scale
		bw *= scale
		pay_w *= scale
		hw = maxf(40.0, w - 4.0 * gap - tw - sw - bw - pay_w)

	_kit.fit_text(title, t_text, tw)
	_kit.fit_text(status, st_text, sw)
	_kit.fit_text(b_lbl, b_text, maxf(24.0, bw - 2.0 * b_pad))
	_kit.fit_text(s_lbl, s_text, maxf(24.0, pay_w - 2.0 * b_pad))
	_kit.fit_text(hint, h_text, hw)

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


func _layout_short_and_hull_bar(sd: Dictionary, hs: Dictionary, p: Panel, x0: float, top_y: float, w: float, tight: bool) -> float:
	var rule: HudKit.Plate = nodes["sh_rule"]
	rule.position = Vector2(HudLayout.BORDER, top_y)
	rule.size = Vector2(p.size.x - 2.0 * HudLayout.BORDER, 2.0)
	var y: float = top_y + 2.0 + (0.0 if tight else 2.0)
	var gap: float = 5.0 if tight else 8.0
	var b_pad: float = 4.0 if tight else 8.0
	var half_gap: float = 12.0 if tight else 14.0

	# --- Left: Short Desk controls & active position readout (#235) ---
	var sh_title: Label = nodes["short_title"]
	var sh_status: Label = nodes["short_status"]
	var sh_open_bg: HudKit.Plate = nodes["short_open_bg"]
	var sh_open_lbl: Label = nodes["short_open_lbl"]
	var sh_cover_bg: HudKit.Plate = nodes["short_cover_bg"]
	var sh_cover_lbl: Label = nodes["short_cover_lbl"]

	var open_count: int = int(sd.get("open_count", 0))
	var can_open: bool = bool(sd.get("can_open", false))
	var can_cover: bool = bool(sd.get("can_cover", false))
	var positions: Array = sd.get("positions", [])
	var st_text: String = ""
	var cover_text: String = tr("FLEET_BTN_SHORT_NONE")
	if open_count > 0 and not positions.is_empty():
		var sidx: int = clampi(int(sd.get("selected_index", 0)), 0, positions.size() - 1)
		var pos: Dictionary = positions[sidx]
		var p_comm: String = Loc.commodity(str(pos.get("commodity", "ORE")))
		var p_pnl: int = int(pos.get("unrealized_pnl_cr", 0))
		var p_pnl_s: String = ("+%s" % Loc.group_digits(p_pnl)) if p_pnl > 0 else Loc.group_digits(p_pnl)
		st_text = tr("FLEET_SHORT_POS") % [p_comm, int(pos.get("qty", 0)), p_pnl_s]
		cover_text = tr("FLEET_BTN_SHORT_COVER")
	else:
		var tot_pnl: int = int(sd.get("unrealized_pnl_cr", 0))
		var tot_pnl_s: String = ("+%s" % Loc.group_digits(tot_pnl)) if tot_pnl > 0 else Loc.group_digits(tot_pnl)
		st_text = tr("FLEET_SHORT_STATUS") % [open_count, tot_pnl_s, int(sd.get("remaining_units", 0))]
	var t_text: String = tr("FLEET_SHORT_DESK")
	var o_text: String = tr("FLEET_BTN_SHORT_OPEN")

	var tw: float = _kit.natural_width(sh_title, t_text) + 2.0
	var sw: float = _kit.natural_width(sh_status, st_text) + 4.0
	var ow: float = _kit.natural_width(sh_open_lbl, o_text) + 2.0 * b_pad + 2.0
	var cw: float = _kit.natural_width(sh_cover_lbl, cover_text) + 2.0 * b_pad + 2.0
	var need_l: float = tw + sw + ow + cw + 3.0 * gap

	# --- Right: Starting Hull selector & Severance unlock (#235) ---
	var h_title: Label = nodes["hull_title"]
	var h_prev_bg: HudKit.Plate = nodes["hull_prev_bg"]
	var h_prev_lbl: Label = nodes["hull_prev_lbl"]
	var h_name: Label = nodes["hull_name"]
	var h_next_bg: HudKit.Plate = nodes["hull_next_bg"]
	var h_next_lbl: Label = nodes["hull_next_lbl"]
	var h_act_bg: HudKit.Plate = nodes["hull_act_bg"]
	var h_act_lbl: Label = nodes["hull_act_lbl"]

	var focused: Dictionary = hs.get("focused_hull", {})
	var f_id: String = str(focused.get("id", RunController.DEFAULT_HULL_ID))
	var f_unlocked: bool = bool(focused.get("unlocked", true))
	var f_selected: bool = bool(focused.get("selected", true))
	var f_can_unlock: bool = bool(focused.get("can_unlock", false))
	var f_cost: int = int(focused.get("unlock_cost", 0))
	var sev_pts: int = int(hs.get("severance_points", 0))
	var hulls_arr: Array = hs.get("hulls", [])
	var can_cycle: bool = hulls_arr.size() > 1
	var ht_text: String = tr("FLEET_HULL_START")
	var hp_text: String = tr("FLEET_HULL_PREV")
	var hn_next_text: String = tr("FLEET_HULL_NEXT")
	var f_label: String = FleetView.archetype_label({"archetype": f_id})
	var hn_text: String = tr("FLEET_HULL_SEV") % [f_label, sev_pts]
	var ha_text: String = tr("FLEET_BTN_HULL_SELECTED") if f_selected else (tr("FLEET_BTN_HULL_SELECT") if f_unlocked else (tr("FLEET_BTN_HULL_UNLOCK") % f_cost))
	var ha_active: bool = (not f_selected) and (f_unlocked or f_can_unlock)

	var htw: float = _kit.natural_width(h_title, ht_text) + 2.0
	var nav_pw: float = maxf(20.0 if tight else 24.0, _kit.natural_width(h_prev_lbl, hp_text) + 6.0)
	var nav_nw: float = maxf(20.0 if tight else 24.0, _kit.natural_width(h_next_lbl, hn_next_text) + 6.0)
	var haw: float = _kit.natural_width(h_act_lbl, ha_text) + 2.0 * b_pad + 2.0
	var hnw: float = _kit.natural_width(h_name, hn_text) + 4.0
	var need_r: float = htw + nav_pw + hnw + nav_nw + haw + 4.0 * gap

	var avail_both: float = maxf(120.0, w - half_gap)
	var left_w: float = floorf(avail_both * 0.50)
	var right_w: float = avail_both - left_w
	if need_l + need_r > avail_both:
		left_w = floorf(avail_both * (need_l / maxf(1.0, need_l + need_r)))
		right_w = avail_both - left_w
	elif need_l > left_w:
		left_w = minf(need_l, avail_both - need_r)
		right_w = avail_both - left_w
	elif need_r > right_w:
		right_w = minf(need_r, avail_both - need_l)
		left_w = avail_both - right_w
	var right_x: float = x0 + left_w + half_gap

	if need_l > left_w:
		var sc_l: float = maxf(0.1, (left_w - 3.0 * gap) / maxf(1.0, tw + sw + ow + cw))
		tw *= sc_l
		sw *= sc_l
		ow *= sc_l
		cw = maxf(24.0, left_w - 3.0 * gap - tw - sw - ow)
	_kit.fit_text(sh_title, t_text, tw)
	_kit.fit_text(sh_status, st_text, sw)
	_kit.fit_text(sh_open_lbl, o_text, maxf(20.0, ow - 2.0 * b_pad))
	_kit.fit_text(sh_cover_lbl, cover_text, maxf(20.0, cw - 2.0 * b_pad))

	if need_r > right_w:
		var avail_r: float = maxf(60.0, right_w - 4.0 * gap - nav_pw - nav_nw)
		var sc_r: float = maxf(0.1, avail_r / maxf(1.0, htw + hnw + haw))
		htw *= sc_r
		hnw *= sc_r
		haw = maxf(24.0, avail_r - htw - hnw)
	_kit.fit_text(h_title, ht_text, htw)
	_kit.fit_text(h_prev_lbl, hp_text, nav_pw - 4.0)
	_kit.fit_text(h_name, hn_text, hnw)
	_kit.fit_text(h_next_lbl, hn_next_text, nav_nw - 4.0)
	_kit.fit_text(h_act_lbl, ha_text, maxf(20.0, haw - 2.0 * b_pad))

	var lh: float = maxf(
		maxf(HudKit.line_height(sh_title), HudKit.line_height(sh_status)),
		maxf(HudKit.line_height(h_title), HudKit.line_height(h_name))
	)
	var btn_lh: float = maxf(HudKit.line_height(sh_open_lbl), HudKit.line_height(h_act_lbl))
	var bh: float = maxf(lh, btn_lh + (0.0 if tight else 2.0))

	var cx: float = x0
	sh_title.position = Vector2(cx, y + (bh - HudKit.line_height(sh_title)) * 0.5)
	sh_title.size = Vector2(tw, HudKit.line_height(sh_title))
	cx += tw + gap
	sh_status.position = Vector2(cx, y + (bh - HudKit.line_height(sh_status)) * 0.5)
	sh_status.size = Vector2(sw, HudKit.line_height(sh_status))
	cx += sw + gap
	sh_open_bg.position = Vector2(cx, y)
	sh_open_bg.size = Vector2(ow, bh)
	sh_open_bg.fill = HudTheme.OCHRE if can_open else HudTheme.PAPER_DEEP
	sh_open_bg.edge = HudTheme.INK
	sh_open_bg.border = 2.0 if can_open else 1.0
	sh_open_bg.queue_redraw()
	sh_open_lbl.add_theme_color_override("font_color", HudTheme.INK if can_open else HudTheme.SLATE)
	sh_open_lbl.position = Vector2(cx + b_pad, y + (bh - HudKit.line_height(sh_open_lbl)) * 0.5)
	sh_open_lbl.size = Vector2(maxf(20.0, ow - 2.0 * b_pad), HudKit.line_height(sh_open_lbl))
	cx += ow + gap
	sh_cover_bg.position = Vector2(cx, y)
	sh_cover_bg.size = Vector2(cw, bh)
	sh_cover_bg.fill = HudTheme.TEAL_DARK if can_cover else HudTheme.PAPER_DEEP
	sh_cover_bg.edge = HudTheme.INK
	sh_cover_bg.border = 2.0 if can_cover else 1.0
	sh_cover_bg.queue_redraw()
	sh_cover_lbl.add_theme_color_override("font_color", HudTheme.BONE if can_cover else HudTheme.SLATE)
	sh_cover_lbl.position = Vector2(cx + b_pad, y + (bh - HudKit.line_height(sh_cover_lbl)) * 0.5)
	sh_cover_lbl.size = Vector2(maxf(20.0, cw - 2.0 * b_pad), HudKit.line_height(sh_cover_lbl))

	var div: HudKit.Plate = nodes["sh_div"]
	div.position = Vector2(x0 + left_w + half_gap * 0.5 - 1.0, y)
	div.size = Vector2(2.0, bh)

	var rx: float = right_x
	h_title.position = Vector2(rx, y + (bh - HudKit.line_height(h_title)) * 0.5)
	h_title.size = Vector2(htw, HudKit.line_height(h_title))
	rx += htw + gap
	h_prev_bg.position = Vector2(rx, y)
	h_prev_bg.size = Vector2(nav_pw, bh)
	h_prev_bg.fill = HudTheme.PAPER_DEEP
	h_prev_bg.edge = HudTheme.INK
	h_prev_bg.border = 1.0
	h_prev_bg.queue_redraw()
	h_prev_lbl.add_theme_color_override("font_color", HudTheme.INK if can_cycle else HudTheme.SLATE)
	h_prev_lbl.position = Vector2(rx + 2.0, y + (bh - HudKit.line_height(h_prev_lbl)) * 0.5)
	h_prev_lbl.size = Vector2(nav_pw - 4.0, HudKit.line_height(h_prev_lbl))
	rx += nav_pw + gap
	h_name.position = Vector2(rx, y + (bh - HudKit.line_height(h_name)) * 0.5)
	h_name.size = Vector2(hnw, HudKit.line_height(h_name))
	rx += hnw + gap
	h_next_bg.position = Vector2(rx, y)
	h_next_bg.size = Vector2(nav_nw, bh)
	h_next_bg.fill = HudTheme.PAPER_DEEP
	h_next_bg.edge = HudTheme.INK
	h_next_bg.border = 1.0
	h_next_bg.queue_redraw()
	h_next_lbl.add_theme_color_override("font_color", HudTheme.INK if can_cycle else HudTheme.SLATE)
	h_next_lbl.position = Vector2(rx + 2.0, y + (bh - HudKit.line_height(h_next_lbl)) * 0.5)
	h_next_lbl.size = Vector2(nav_nw - 4.0, HudKit.line_height(h_next_lbl))
	rx += nav_nw + gap
	h_act_bg.position = Vector2(rx, y)
	h_act_bg.size = Vector2(haw, bh)
	h_act_bg.fill = HudTheme.TEAL_DARK if f_selected else (HudTheme.OCHRE if ha_active else HudTheme.PAPER_DEEP)
	h_act_bg.edge = HudTheme.INK
	h_act_bg.border = 2.0 if ha_active else 1.0
	h_act_bg.queue_redraw()
	h_act_lbl.add_theme_color_override("font_color", HudTheme.BONE if f_selected else (HudTheme.INK if ha_active else HudTheme.SLATE))
	h_act_lbl.position = Vector2(rx + b_pad, y + (bh - HudKit.line_height(h_act_lbl)) * 0.5)
	h_act_lbl.size = Vector2(maxf(20.0, haw - 2.0 * b_pad), HudKit.line_height(h_act_lbl))
	return y + bh + (0.0 if tight else 2.0)


func handle_mouse_event(local_pos: Vector2, loop: M0Loop) -> bool:
	if panel == null or not panel.visible or loop == null or loop.tab != M0Loop.Tab.FLEET:
		return false
	var b_bg: HudKit.Plate = nodes.get("cd_borrow_bg") as HudKit.Plate
	var s_bg: HudKit.Plate = nodes.get("cd_service_bg") as HudKit.Plate
	if b_bg != null and Rect2(b_bg.position, b_bg.size).has_point(local_pos):
		loop.fleet_section = M0Loop.FleetSection.CREDIT_DESK
		loop.credit_cursor = 0
		return loop.handle_action(M0Loop.ACT_BORROW_CR)
	if s_bg != null and Rect2(s_bg.position, s_bg.size).has_point(local_pos):
		loop.fleet_section = M0Loop.FleetSection.CREDIT_DESK
		loop.credit_cursor = 1
		return loop.handle_action(M0Loop.ACT_SERVICE_DEBT)
	var wm_buy_bg: HudKit.Plate = nodes.get("wm_buy_bg") as HudKit.Plate
	if wm_buy_bg != null and wm_buy_bg.visible and Rect2(wm_buy_bg.position, wm_buy_bg.size).has_point(local_pos):
		return loop.handle_action(M0Loop.ACT_BUY_WINGMAN)
	var wm_role_bg: HudKit.Plate = nodes.get("wm_role_bg") as HudKit.Plate
	if wm_role_bg != null and wm_role_bg.visible and Rect2(wm_role_bg.position, wm_role_bg.size).has_point(local_pos):
		return loop.handle_action(M0Loop.ACT_TOGGLE_WINGMAN_ROLE)
	var fence_bg: HudKit.Plate = nodes.get("fence_bg") as HudKit.Plate
	if fence_bg != null and fence_bg.visible and Rect2(fence_bg.position, fence_bg.size).has_point(local_pos):
		return loop.handle_action(M0Loop.ACT_CLAIM_FENCED_LOT)
	var ob_bg: HudKit.Plate = nodes.get("overburn_bg") as HudKit.Plate
	if ob_bg != null and ob_bg.visible and Rect2(ob_bg.position, ob_bg.size).has_point(local_pos):
		return loop.handle_action(M0Loop.ACT_OVERBURN)
	var sh_open_bg: HudKit.Plate = nodes.get("short_open_bg") as HudKit.Plate
	if sh_open_bg != null and sh_open_bg.visible and Rect2(sh_open_bg.position, sh_open_bg.size).has_point(local_pos):
		return loop.handle_action(M0Loop.ACT_OPEN_SHORT)
	var sh_cover_bg: HudKit.Plate = nodes.get("short_cover_bg") as HudKit.Plate
	if sh_cover_bg != null and sh_cover_bg.visible and Rect2(sh_cover_bg.position, sh_cover_bg.size).has_point(local_pos):
		return loop.handle_action(M0Loop.ACT_COVER_SHORT)
	var h_prev_bg: HudKit.Plate = nodes.get("hull_prev_bg") as HudKit.Plate
	if h_prev_bg != null and h_prev_bg.visible and Rect2(h_prev_bg.position, h_prev_bg.size).has_point(local_pos):
		return loop.handle_action(M0Loop.ACT_HULL_PREV)
	var h_next_bg: HudKit.Plate = nodes.get("hull_next_bg") as HudKit.Plate
	if h_next_bg != null and h_next_bg.visible and Rect2(h_next_bg.position, h_next_bg.size).has_point(local_pos):
		return loop.handle_action(M0Loop.ACT_HULL_NEXT)
	var h_act_bg: HudKit.Plate = nodes.get("hull_act_bg") as HudKit.Plate
	if h_act_bg != null and h_act_bg.visible and Rect2(h_act_bg.position, h_act_bg.size).has_point(local_pos):
		var hs: Dictionary = loop.hull_selector_state()
		var focused: Dictionary = hs.get("focused_hull", {})
		if bool(focused.get("unlocked", true)):
			return loop.handle_action(M0Loop.ACT_SELECT_HULL)
		return loop.handle_action(M0Loop.ACT_UNLOCK_HULL)
	var hulls: Array = nodes.get("hulls", []) as Array
	for k in hulls.size():
		var hr: Dictionary = hulls[k]
		var hbg: HudKit.Plate = hr.get("bg") as HudKit.Plate
		var hnm: Label = hr.get("name") as Label
		if hbg != null and hnm != null and hnm.visible and Rect2(hbg.position, hbg.size).has_point(local_pos):
			var ship_count: int = loop.controller.ships.size() if loop.controller != null else 0
			loop.fleet_section = M0Loop.FleetSection.HULLS
			loop.fleet_cursor = FleetView.step_cursor(_hull_first + k, 0, ship_count)
			return true
	var u_rows: Array = nodes.get("u_rows", []) as Array
	for i in u_rows.size():
		var ur: Dictionary = u_rows[i]
		var ubg: HudKit.Plate = ur.get("bg") as HudKit.Plate
		if ubg != null and ubg.visible and Rect2(ubg.position, ubg.size).has_point(local_pos):
			loop.fleet_section = M0Loop.FleetSection.DRYDOCK
			if loop.upgrade_cursor == i:
				return loop.dispatch_action(M0Loop.ACT_SUBMIT)
			loop.upgrade_cursor = i
			return true
	return false


func _layout_selected_hull(rc: RunController, status: Dictionary, cursor: int, manifest: Array, fence_lots: Array[Dictionary], ob_info: Dictionary, rx: float, top: float, rw: float, tight: bool) -> float:
	var ry: float = top
	var ship_sel = rc.ships[cursor] if cursor < rc.ships.size() else {}
	var dn: Label = nodes["d_name"]
	dn.text = tr("FLEET_HULL_N") % (cursor + 1)
	var dnw: float = _kit.natural_width(dn, dn.text) + 2.0
	dn.position = Vector2(rx, ry)
	dn.size = Vector2(dnw, HudKit.line_height(dn))
	var atone: Array = FLEET_ARCH_TONES[FleetView.archetype_of(ship_sel)]
	var dt: HudKit.Plate = nodes["d_tag"]
	_kit.set_tag(dt, FleetView.archetype_label(ship_sel), atone[0], atone[1], 210.0)
	var docked_now: bool = str(status["state"]) == FleetView.STATE_DOCKED
	var ds: HudKit.Plate = nodes["d_state"]
	var de: HudKit.Plate = nodes["d_eta"]
	_kit.set_tag(ds, tr("FLEET_DOCKED") % Loc.station(str(status["station"])) if docked_now else tr("FLEET_TRANSIT") % Loc.station(str(status["destination"])), HudTheme.TEAL_DARK if docked_now else HudTheme.OCHRE, HudTheme.BONE if docked_now else HudTheme.INK, rw)
	de.visible = not docked_now
	if not docked_now:
		_kit.set_tag(de, tr("FLEET_ETA") % Loc.rounds_text(int(status["eta_rounds"])), HudTheme.INK, HudTheme.BONE, 230.0)
	var lh: float = HudKit.line_height(dn)
	dt.position = Vector2(rx + dnw + 6.0, ry + (lh - dt.size.y) * 0.5)
	ry += lh + (0.0 if tight else 6.0)
	ds.position = Vector2(rx, ry)
	de.position = Vector2(rx + ds.size.x + 6.0, ry)
	if not docked_now and de.position.x + de.size.x > rx + rw:
		de.position = Vector2(rx, ry + ds.size.y + 3.0)
		ry += de.size.y + 3.0
	ry += ds.size.y + (0.0 if tight else 8.0)
	var vals: Array = [
		[tr("FLEET_STAT_HULL"), FleetView.hull_pct(ship_sel), tr("FLEET_PCT") % FleetView.hull_pct(ship_sel), Palette.bid_color()],
		[tr("FLEET_STAT_SHIELD"), FleetView.shield_pct(ship_sel), tr("FLEET_PCT") % FleetView.shield_pct(ship_sel), Palette.ask_color()],
		[tr("FLEET_STAT_HOLD"), 0 if rc.cargo_capacity <= 0 else int(round(100.0 * rc.get_total_cargo() / rc.cargo_capacity)), tr("FLEET_HOLD_VALUE") % [rc.get_total_cargo(), rc.cargo_capacity], HudTheme.SLATE],
	]
	var stats: Array = nodes["stats"]
	var name_w: float = 96.0
	var val_w: float = 76.0
	for i in stats.size():
		var s: Dictionary = stats[i]
		var nl: Label = s["name"]
		var vl: Label = s["value"]
		var bar: HudKit.Plate = s["bar"]
		_kit.fit_text(nl, vals[i][0], name_w)
		_kit.fit_text(vl, vals[i][2], val_w)
		var sh: float = maxf(HudKit.line_height(vl), 16.0 if tight else 18.0)
		var nh_s: float = HudKit.wrapped_height(nl, nl.text, name_w) if nl.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(nl)
		sh = maxf(sh, nh_s)
		nl.position = Vector2(rx, ry)
		nl.size = Vector2(name_w, sh)
		bar.position = Vector2(rx + name_w + 6.0, ry + 3.0)
		bar.size = Vector2(rw - name_w - val_w - 12.0, sh - 6.0)
		bar.bar_frac = float(vals[i][1]) / 100.0
		bar.bar_color = meter_color(int(vals[i][1]), vals[i][3] as Color) if i < 2 else (HudTheme.RUST if int(vals[i][1]) >= 90 else vals[i][3] as Color)
		bar.queue_redraw()
		vl.position = Vector2(rx + rw - val_w, ry)
		vl.size = Vector2(val_w, sh)
		ry += sh + (0.0 if tight else 4.0)
	ry += (0.0 if tight else 4.0)
	var mt: Label = nodes["m_title"]
	_kit.fit_text(mt, tr("FLEET_MANIFEST") if not manifest.is_empty() else tr("FLEET_HOLD_EMPTY"), rw)
	mt.position = Vector2(rx, ry)
	mt.size = Vector2(rw, HudKit.line_height(mt))
	ry += HudKit.line_height(mt) + (0.0 if tight else 2.0)
	var rows: Array = nodes["rows"]
	var row_max_h: float = 0.0
	for i in rows.size():
		var r: Dictionary = rows[i]
		var showm: bool = i < manifest.size()
		(r["name"] as CanvasItem).visible = showm
		(r["qty"] as CanvasItem).visible = showm
		if not showm:
			continue
		var nm2: Label = r["name"]
		var q: Label = r["qty"]
		var colw: float = (rw - 12.0) * 0.5
		var qty_w: float = 48.0
		var name_col_w: float = colw - qty_w - 4.0
		_kit.fit_text(nm2, Loc.commodity(str(manifest[i][0])), name_col_w)
		q.text = tr("FLEET_CARGO_QTY") % int(manifest[i][1])
		var mh: float = HudKit.wrapped_height(nm2, nm2.text, name_col_w) if nm2.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(nm2)
		row_max_h = maxf(row_max_h, mh)
		var cx: float = rx + float(i % 2) * (colw + 12.0)
		nm2.position = Vector2(cx, ry)
		nm2.size = Vector2(name_col_w, mh)
		q.position = Vector2(cx + colw - qty_w, ry)
		q.size = Vector2(qty_w, mh)
		if i % 2 == 1 or i == manifest.size() - 1:
			ry += row_max_h + (0.0 if tight else 2.0)
			row_max_h = 0.0
	# Ceres Fenced-Loot claim button (#266).
	var fence_bg: HudKit.Plate = nodes["fence_bg"]
	var fence_lbl: Label = nodes["fence_lbl"]
	var show_fence: bool = not fence_lots.is_empty()
	fence_bg.visible = show_fence
	fence_lbl.visible = show_fence
	if show_fence:
		var lot: Dictionary = fence_lots[0]
		var f_text: String = tr("FLEET_BTN_FENCE_CLAIM") % [int(lot.get("qty", 0)), Loc.commodity(str(lot.get("commodity", ""))), Loc.group_digits(int(lot.get("qty", 0)) * int(lot.get("unit_price_cr", 0)))]
		var f_text_w: float = maxf(60.0, rw - 12.0)
		_kit.fit_text(fence_lbl, f_text, f_text_w)
		var f_lh: float = HudKit.wrapped_height(fence_lbl, fence_lbl.text, f_text_w) if fence_lbl.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(fence_lbl)
		var f_h: float = f_lh + (2.0 if tight else 6.0)
		ry += (1.0 if tight else 4.0)
		fence_bg.position = Vector2(rx, ry)
		fence_bg.size = Vector2(rw, f_h)
		fence_bg.fill = HudTheme.RUST_DARK
		fence_bg.edge = HudTheme.INK
		fence_bg.border = 2.0
		fence_bg.queue_redraw()
		fence_lbl.add_theme_color_override("font_color", HudTheme.BONE)
		fence_lbl.position = Vector2(rx + 6.0, ry + (f_h - f_lh) * 0.5)
		fence_lbl.size = Vector2(f_text_w, f_lh)
		ry += f_h + (1.0 if tight else 3.0)
	# Mid-transit Storm Overburn action button (#266).
	var ob_bg: HudKit.Plate = nodes["overburn_bg"]
	var ob_lbl: Label = nodes["overburn_lbl"]
	var show_ob: bool = bool(ob_info.get("active", false))
	ob_bg.visible = show_ob
	ob_lbl.visible = show_ob
	if show_ob:
		var ob_text: String = tr("FLEET_BTN_OVERBURN") % [int(ob_info.get("fuel_units", 0)), int(ob_info.get("hull_pct", 0))]
		var can_ob: bool = bool(ob_info.get("can_fuel", false)) or bool(ob_info.get("can_hull", false))
		var ob_text_w: float = maxf(60.0, rw - 12.0)
		_kit.fit_text(ob_lbl, ob_text, ob_text_w)
		var ob_lh: float = HudKit.wrapped_height(ob_lbl, ob_lbl.text, ob_text_w) if ob_lbl.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(ob_lbl)
		var ob_h: float = ob_lh + (2.0 if tight else 6.0)
		ry += (1.0 if tight else 4.0)
		ob_bg.position = Vector2(rx, ry)
		ob_bg.size = Vector2(rw, ob_h)
		ob_bg.fill = HudTheme.OCHRE if can_ob else HudTheme.PAPER_DEEP
		ob_bg.edge = HudTheme.INK
		ob_bg.border = 2.0 if can_ob else 1.0
		ob_bg.queue_redraw()
		ob_lbl.add_theme_color_override("font_color", HudTheme.INK if can_ob else HudTheme.SLATE)
		ob_lbl.position = Vector2(rx + 6.0, ry + (ob_h - ob_lh) * 0.5)
		ob_lbl.size = Vector2(ob_text_w, ob_lh)
		ry += ob_h + (1.0 if tight else 3.0)
	return ry


func _layout_drydock_and_contracts(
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
) -> float:
	var uy: float = top
	var ut: Label = nodes["u_title"]
	_kit.fit_text(ut, tr("FLEET_DRYDOCK"), uw)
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
		var tier_nat: float = _kit.natural_width(utier, tier_text) + 4.0
		var stat_nat: float = _kit.natural_width(ustat, stat_text) + 4.0
		var max_side: float = maxf(0.0, uw - 2.0 * u_pad_x - 12.0 - 80.0)
		var tier_w: float = tier_nat
		var stat_w: float = stat_nat
		if tier_nat + stat_nat > max_side:
			tier_w = minf(tier_nat, max_side * 0.32)
			stat_w = maxf(0.0, max_side - tier_w)
		var uname_w: float = maxf(80.0, uw - 2.0 * u_pad_x - tier_w - stat_w - 12.0)
		_kit.fit_text(unm, str(item.get("name", item.get("id", ""))), uname_w)
		_kit.fit_text(utier, tier_text, tier_w)
		_kit.fit_text(ustat, stat_text, stat_w)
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
	var badge: String = contract_binding_badge() if not station_offers.is_empty() else ""
	var ct_h: float = HudKit.line_height(ct)
	cb.visible = badge != ""
	if cb.visible:
		var cb_w: float = minf(uw * 0.45, _kit.natural_width(cb, badge) + 4.0)
		_kit.fit_text(cb, badge, cb_w)
		var ct_w: float = maxf(60.0, uw - cb_w - 8.0)
		_kit.fit_text(ct, tr("FLEET_CONTRACTS"), ct_w)
		ct.position = Vector2(ux0, uy)
		ct.size = Vector2(ct_w, ct_h)
		cb.position = Vector2(ux0 + uw - cb_w, uy)
		cb.size = Vector2(cb_w, ct_h)
	else:
		_kit.fit_text(ct, tr("FLEET_CONTRACTS"), uw)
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
				_kit.fit_text(cl, tr("FLEET_CONTRACTS_NONE"), uw)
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
		_kit.fit_text(cl, str(entry["text"]), uw)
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
