class_name FleetPanelView
extends RefCounted
## Fleet tab panel view extracted from `res://scenes/main.gd` (#229, #256).
## Builds and refreshes the `FleetPanel` hull list, hull / shield / hold meters,
## ETA chips, cargo manifest, drydock upgrades, and contracts summary.
## Presentation only: nothing here writes sim state, saves or hashes.

const FLEET_ROWS: int = 3
const CONTRACT_ROWS: int = 4
const MAX_ACTIVE_CONTRACT_ROWS: int = 2
const FLEET_LIST_W: float = 392.0
const FLEET_DETAIL_W: float = 342.0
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
var _fast_key: Array = []
var _eval_count: int = 0
var _hull_first: int = 0
var _last_rc_id: int = 0
var _last_hull_cursor: int = -1
var _last_upg_cursor: int = -1
var _last_fleet_section: int = -1
var _show_hull_desc: bool = false
var _drydock_view: FleetDrydockView = FleetDrydockView.new()


func clear_fast_key() -> void:
	_fast_key = []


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
	nodes["wm_cycle_bg"] = kit.plate(p, Rect2(), HudTheme.PAPER_DEEP, HudTheme.INK, 2.0)
	nodes["wm_cycle_lbl"] = kit.label(p, "FleetWingmanCycle", HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_CENTER)
	nodes["wm_role_bg"] = kit.plate(p, Rect2(), HudTheme.PAPER_DEEP, HudTheme.INK, 2.0)
	nodes["wm_role_lbl"] = kit.label(p, "FleetWingmanRole", HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_CENTER)
	nodes["bounty_bg"] = kit.plate(p, Rect2(), HudTheme.PAPER_DEEP, HudTheme.INK, 2.0)
	nodes["bounty_lbl"] = kit.label(p, "FleetBountyAct", HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_CENTER)
	nodes["bounty_next_bg"] = kit.plate(p, Rect2(), HudTheme.PAPER_DEEP, HudTheme.INK, 2.0)
	nodes["bounty_next_lbl"] = kit.label(p, "FleetBountyNext", HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_CENTER)
	nodes["fence_bg"] = kit.plate(p, Rect2(), HudTheme.PAPER_DEEP, HudTheme.INK, 2.0)
	nodes["fence_lbl"] = kit.label(p, "FleetFenceClaim", HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_CENTER)
	nodes["repair_bg"] = kit.plate(p, Rect2(), HudTheme.PAPER_DEEP, HudTheme.INK, 2.0)
	nodes["repair_lbl"] = kit.label(p, "FleetHullRepair", HudTheme.ROLE_LABEL, 12, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_CENTER)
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
	var d_icon := TextureRect.new()
	d_icon.name = "FleetDetailIcon"
	d_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	d_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	d_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	d_icon.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	d_icon.visible = false
	p.add_child(d_icon)
	nodes["d_icon"] = d_icon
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
	nodes["foot_prompt"] = kit.pad_glyph(p, "FleetFooterPrompt", "", "", PAPER_TEXT_COLOR, HudTheme.PAPER_DEEP)
	nodes["foot"] = kit.label(p, "FleetCargo", HudTheme.ROLE_HINT, 14, PAPER_TEXT_COLOR, HORIZONTAL_ALIGNMENT_RIGHT)
	panel.visible = false
	return panel


static func footer_prompt(rc: RunController, loop: M0Loop) -> Array:
	if rc == null or loop == null or rc.is_in_transit():
		return []
	var btn_a: String = InputRemap.prompt_label(M0Loop.ACT_SUBMIT)
	var fl_sec: int = loop.fleet_section
	if fl_sec == M0Loop.FleetSection.DRYDOCK:
		var can_fit: bool = bool(FleetView.can_buy_upgrade(rc, loop.selected_upgrade_id()).get("ok", false))
		return [btn_a, Loc.t("HUD_PROMPT_FIT") if can_fit else Loc.t("HUD_ACT_LOCKED")]
	if fl_sec == M0Loop.FleetSection.CONTRACTS:
		var offer: Dictionary = loop.selected_contract_offer()
		var can_acc: bool = not offer.is_empty() and bool(FleetView.can_accept_contract(rc, str(offer.get("id", ""))).get("ok", false))
		return [btn_a, Loc.t("HUD_PROMPT_ACCEPT") if can_acc else Loc.t("HUD_ACT_LOCKED")]
	if fl_sec == M0Loop.FleetSection.CREDIT_DESK:
		var cd: Dictionary = loop.credit_desk_state()
		if clampi(loop.credit_cursor, 0, 1) == 0:
			return [btn_a, Loc.t("HUD_PROMPT_BORROW") if bool(cd.get("can_borrow", false)) else Loc.t("HUD_ACT_LOCKED")]
		return [btn_a, Loc.t("HUD_PROMPT_PAY_DEBT") if bool(cd.get("can_service", false)) else Loc.t("HUD_ACT_LOCKED")]
	return []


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


static func hull_modifier_summary(entry: Dictionary) -> String:
	var parts: PackedStringArray = []
	var hold: int = int(entry.get("hold", RunController.DEFAULT_CARGO_CAPACITY))
	parts.append(Loc.t("FLEET_HULL_MOD_HOLD") % hold)
	var specs: Array = [
		["transit_ticks_bps", "FLEET_HULL_MOD_TIME"],
		["fuel_bps", "FLEET_HULL_MOD_FUEL"],
		["piracy_bps", "FLEET_HULL_MOD_RAID"],
		["salvage_bps", "FLEET_HULL_MOD_SALV"],
	]
	for sp in specs:
		var bps: int = int(entry.get(str(sp[0]), 10000))
		if bps != 10000:
			var pct: int = int(round(float(bps - 10000) / 100.0))
			parts.append(Loc.t(str(sp[1])) % pct)
	return " · ".join(parts)


static func meter_color(pct: int, base: Color) -> Color:
	return Palette.ask_color() if pct < 35 else base


func _changed(value: Array) -> bool:
	if _sig == value:
		return false
	_sig = value
	return true


static func _accept_contract_bind_sig() -> Array:
	var out: Array = []
	if InputMap.has_action(M0Loop.ACT_ACCEPT_CONTRACT):
		for ev in InputMap.action_get_events(M0Loop.ACT_ACCEPT_CONTRACT):
			if ev is InputEventJoypadButton:
				out.append(int((ev as InputEventJoypadButton).button_index))
			elif ev is InputEventKey:
				var ek := ev as InputEventKey
				out.append(10000 + int(ek.physical_keycode if ek.physical_keycode != KEY_NONE else ek.keycode))
	return out


func refresh(rc: RunController, loop: M0Loop, text_scale: float, max_height: float = -1.0) -> bool:
	if panel == null or _kit == null or rc == null or loop == null:
		return false
	var ship_fast: Array = []
	for s in rc.ships:
		if s is Dictionary:
			var sd_s: Dictionary = s
			ship_fast.append([str(sd_s.get("id", "")), int(sd_s.get("hull_value_cr", 0)), str(sd_s.get("archetype", "")), int(sd_s.get("hull_pct", -1)), int(sd_s.get("shield_pct", -1)), bool(sd_s.get("auxiliary", false)), str(sd_s.get("role", ""))])
		else:
			ship_fast.append(str(s))
	var in_transit: bool = rc.is_in_transit()
	var transit_org: String = str(rc.transit.get("origin", "")) if in_transit else ""
	var transit_dst: String = str(rc.transit.get("destination", "")) if in_transit else ""
	var transit_arr: int = int(rc.transit.get("arrive_tick", 0)) if in_transit else 0
	var transit_delay: int = int(rc.transit.get("delay_rounds", 0)) if in_transit else 0
	var debt_now: int = rc.doomsday.get_total_debt() if rc.doomsday != null else 0
	var upg_sig_fast: int = rc.upgrades.tiers.hash() if rc.upgrades != null else 0
	var ctr_active_n: int = rc.contracts.active.size() if rc.contracts != null else 0
	var ctr_avail_n: int = rc.contracts.available.size() if rc.contracts != null else 0
	var ctr_seq: int = rc.contracts.next_seq if rc.contracts != null else 0
	var ctr_done: int = (rc.contracts.fulfilled_count + rc.contracts.expired_count) if rc.contracts != null else 0
	var ctr_bind: Array = _accept_contract_bind_sig() if ctr_avail_n > 0 else []
	var short_n: int = rc.short_desk.positions.size() if rc.short_desk != null else 0
	var short_hash: int = rc.short_desk.positions.hash() if (rc.short_desk != null and short_n > 0) else 0
	var sev_pts: int = rc.profile.severance_points if rc.profile != null else 0
	var sel_hull: String = rc.profile.selected_hull if rc.profile != null else ""
	var unlocked_hulls_n: int = rc.profile.unlocked_hulls.size() if rc.profile != null else 0
	var mkt_ver: int = loop.hud.get_market_version() if loop.hud != null else 0
	var active_com: String = loop.hud.active_commodity if loop.hud != null else ""
	var order_qty: int = loop.hud.gamepad_focus.order_qty if (loop.hud != null and loop.hud.gamepad_focus != null) else 0
	var fence_n: int = rc.fenced_lots.size()
	var rc_id: int = rc.get_instance_id()
	if rc_id != _last_rc_id:
		_last_rc_id = rc_id
		_show_hull_desc = false
	elif loop.hull_select_cursor != _last_hull_cursor:
		_show_hull_desc = true
	elif loop.upgrade_cursor != _last_upg_cursor or loop.fleet_section != _last_fleet_section:
		_show_hull_desc = false
	_last_hull_cursor = loop.hull_select_cursor
	_last_upg_cursor = loop.upgrade_cursor
	_last_fleet_section = loop.fleet_section
	var fast_key: Array = [
		rc_id,
		_show_hull_desc,
		rc.get_current_round(),
		rc.cr,
		debt_now,
		rc.cargo.hash(),
		rc.cargo_capacity,
		rc.haircut_bps(),
		rc.docked_at,
		in_transit,
		transit_org,
		transit_dst,
		transit_arr,
		transit_delay,
		ship_fast,
		rc.macro_regime,
		rc.active_mandate,
		rc.pending_bankruptcy,
		rc.perk_modifiers.hash(),
		upg_sig_fast,
		ctr_active_n,
		ctr_avail_n,
		ctr_seq,
		ctr_done,
		ctr_bind,
		fence_n,
		short_n,
		short_hash,
		active_com,
		order_qty,
		sev_pts,
		sel_hull,
		unlocked_hulls_n,
		mkt_ver,
		loop.selected_hull(),
		loop.upgrade_cursor,
		loop.fleet_section,
		loop.contract_cursor,
		loop.credit_cursor,
		loop.short_cursor,
		loop.hull_select_cursor,
		loop.voyage_ctrl.wingman_model_cursor,
		loop.voyage_ctrl.bounty_cursor,
		Palette.current(),
		Loc.current(),
		_kit.text_scale,
		InputRemap.active_mode,
		int(roundf(max_height)),
	]
	if fast_key == _fast_key:
		return false
	_fast_key = fast_key
	_eval_count += 1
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
	var bounty_info: Dictionary = loop.rival_bounty_state()
	var bounty_sig: Array = [bool(bounty_info.get("available", false)), str(bounty_info.get("fleet_id", "")), int(bounty_info.get("cost_cr", 0)), int(bounty_info.get("heat_gain", 0)), bool(bounty_info.get("active_bounty", false)), bool(bounty_info.get("can_sponsor", false)), int(bounty_info.get("count", 0))]
	var sd: Dictionary = loop.short_desk_state()
	var hs: Dictionary = loop.hull_selector_state()
	var sd_pos_raw: Array = sd.get("positions", [])
	var sd_sel_sig: Array = []
	if not sd_pos_raw.is_empty():
		var sd_i: int = clampi(int(sd.get("selected_index", 0)), 0, sd_pos_raw.size() - 1)
		var sd_p: Dictionary = sd_pos_raw[sd_i]
		sd_sel_sig = [sd_p.get("id", ""), sd_p.get("commodity", ""), sd_p.get("qty", 0), sd_p.get("entry_price", 0), sd_p.get("unrealized_pnl_cr", 0)]
	var short_sig: Array = [sd.get("open_count", 0), sd.get("unrealized_pnl_cr", 0), sd.get("remaining_units", 0), sd.get("can_open", false), sd.get("can_cover", false), sd.get("commodity", ""), sd_sel_sig]
	var ship_sig: Array = ship_fast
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
	var foot_pr: Array = footer_prompt(rc, loop)
	var fleet_section: int = loop.fleet_section
	var ctr_cursor: int = clampi(loop.contract_cursor, 0, maxi(0, station_offers.size() - 1))
	var cr_cursor: int = clampi(loop.credit_cursor, 0, 1)
	if not _changed([ship_sig, cursor, manifest, rc.get_total_cargo(), rc.cargo_capacity, rc.haircut_bps(), status_sig, rc.cr, upg_cursor, upg_sig, ctr_sig, contract_badge, foot_pr, cd_sig, fence_sig, ob_sig, str(regime_info.get("name", "")), str(mandate_info.get("name", "")), short_sig, hull_sig, bounty_sig, loop.voyage_ctrl.wingman_model_cursor, _show_hull_desc, fleet_section, ctr_cursor, cr_cursor, Palette.current(), Loc.current(), _kit.text_scale, InputRemap.active_mode, int(roundf(max_height))]):
		return false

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
	var cd_top: float = bottom
	bottom = _layout_credit_desk(cd, p, x0, bottom, w, tight, fleet_section == M0Loop.FleetSection.CREDIT_DESK, cr_cursor)
	if tight:
		bottom += 2.0
	# --- Full-width Short Desk & Starting Hull selector bar (#235) ---
	var sh_top: float = bottom
	bottom = _layout_short_and_hull_bar(sd, hs, p, x0, bottom, w, tight)
	var fr: HudKit.Plate = nodes["foot_rule"]
	fr.position = Vector2(HudLayout.BORDER, bottom)
	fr.size = Vector2(p.size.x - 2.0 * HudLayout.BORDER, 2.0)
	var ft: Label = nodes["foot"]
	var ft_text: String = tr("HUD_CARGO_TOTAL") % [rc.get_total_cargo(), rc.cargo_capacity]
	var ft_w: float = minf(w * 0.35, maxf(140.0, _kit.natural_width(ft, ft_text) + 8.0))
	_kit.fit_text(ft, ft_text, ft_w)
	var fp_host: Control = nodes["foot_prompt"]
	fp_host.visible = not foot_pr.is_empty()
	var fp_reserve: float = 0.0
	if fp_host.visible:
		var fp_locked: bool = str(foot_pr[1]) == tr("HUD_ACT_LOCKED")
		_kit.set_pad_glyph(fp_host, str(foot_pr[0]), str(foot_pr[1]), HudTheme.SLATE if fp_locked else PAPER_TEXT_COLOR)
		var fp_disc: HudKit.Plate = fp_host.get_meta("disc")
		if fp_disc != null and fp_disc.fill != HudTheme.PAPER_DEEP:
			fp_disc.fill = HudTheme.PAPER_DEEP
			fp_disc.queue_redraw()
		fp_reserve = fp_host.size.x + 14.0
	var udesc: Label = nodes["u_desc"]
	var desc_text: String = ""
	if _show_hull_desc and not fh.is_empty():
		var fh_name: String = FleetView.archetype_label({"archetype": str(fh.get("id", RunController.DEFAULT_HULL_ID))})
		var fh_desc: String = Loc.hull_desc(fh)
		var fh_mods: String = hull_modifier_summary(fh)
		desc_text = tr("FLEET_HULL_FOOT_FMT") % [fh_name, fh_desc, fh_mods]
	elif upg_cursor >= 0 and upg_cursor < catalog.size():
		var fitem: Dictionary = catalog[upg_cursor]
		var fname: String = str(fitem.get("name", fitem.get("id", "")))
		var fsum: String = str(fitem.get("summary", ""))
		desc_text = ("%s: %s" % [fname, fsum]) if fsum != "" else fname
		var unlock_rd: int = int(fitem.get("next_unlock_round", 0))
		if bool(fitem.get("locked", false)) and unlock_rd > 0:
			desc_text = "%s (%s)" % [desc_text, tr("FLEET_UPG_UNLOCK_RD") % unlock_rd]
	var udesc_w: float = maxf(120.0, w - ft_w - fp_reserve - 16.0)
	_kit.fit_text(udesc, desc_text, udesc_w)
	var udesc_h: float = HudKit.wrapped_height(udesc, udesc.text, udesc_w) if udesc.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(udesc)
	var ft_h: float = HudKit.wrapped_height(ft, ft.text, ft_w) if ft.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(ft)
	var fp_h: float = fp_host.size.y if fp_host.visible else 0.0
	var foot_h: float = maxf(maxf(ft_h, udesc_h), fp_h)
	var fy: float = bottom + 2.0 + (0.0 if tight else 2.0)
	var bottom_pad: float = 1.0 if tight else 3.0
	var want_h: float = fy + foot_h + bottom_pad
	var cd_keys: Array[String] = ["cd_rule", "cd_title", "cd_status", "cd_borrow_bg", "cd_borrow_lbl", "cd_service_bg", "cd_service_lbl", "cd_hint"]
	for k in cd_keys:
		(nodes[k] as CanvasItem).visible = true
	var sh_keys: Array[String] = ["sh_rule", "sh_div", "short_title", "short_status", "short_open_bg", "short_open_lbl", "short_cover_bg", "short_cover_lbl", "hull_title", "hull_prev_bg", "hull_prev_lbl", "hull_name", "hull_next_bg", "hull_next_lbl", "hull_act_bg", "hull_act_lbl"]
	for k in sh_keys:
		(nodes[k] as CanvasItem).visible = true
	if max_height > 0.0 and want_h > max_height:
		want_h = max_height
		fy = maxf(top + 2.0, max_height - foot_h - bottom_pad)
		fr.position.y = fy - 2.0
		var content_limit: float = fr.position.y
		# Keep bottom toolbar rows strictly inside [0, content_limit] so nothing clips or bleeds.
		if bottom > content_limit:
			for k in sh_keys:
				(nodes[k] as CanvasItem).visible = false
			if sh_top > content_limit:
				for k in cd_keys:
					(nodes[k] as CanvasItem).visible = false
		var hulls_arr: Array = nodes["hulls"]
		for hr in hulls_arr:
			var h_st: Label = hr["status"]
			if h_st.visible and h_st.position.y + h_st.size.y > content_limit:
				h_st.size.y = maxf(0.0, content_limit - h_st.position.y)
		if (nodes["wm_buy_bg"] as Control).position.y + (nodes["wm_buy_bg"] as Control).size.y > content_limit:
			for wk in ["wm_buy_bg", "wm_buy_lbl", "wm_cycle_bg", "wm_cycle_lbl", "wm_role_bg", "wm_role_lbl"]:
				(nodes[wk] as CanvasItem).visible = false
		if (nodes["bounty_bg"] as Control).visible and (nodes["bounty_bg"] as Control).position.y + (nodes["bounty_bg"] as Control).size.y > content_limit:
			for bk in ["bounty_bg", "bounty_lbl", "bounty_next_bg", "bounty_next_lbl"]:
				(nodes[bk] as CanvasItem).visible = false
		if (nodes["overburn_bg"] as Control).visible and (nodes["overburn_bg"] as Control).position.y + (nodes["overburn_bg"] as Control).size.y > content_limit:
			(nodes["overburn_bg"] as CanvasItem).visible = false
			(nodes["overburn_lbl"] as CanvasItem).visible = false
		if (nodes["fence_bg"] as Control).visible and (nodes["fence_bg"] as Control).position.y + (nodes["fence_bg"] as Control).size.y > content_limit:
			(nodes["fence_bg"] as CanvasItem).visible = false
			(nodes["fence_lbl"] as CanvasItem).visible = false
		if (nodes["repair_bg"] as Control).visible and (nodes["repair_bg"] as Control).position.y + (nodes["repair_bg"] as Control).size.y > content_limit:
			(nodes["repair_bg"] as CanvasItem).visible = false
			(nodes["repair_lbl"] as CanvasItem).visible = false
		var c_rows_arr: Array = nodes["c_rows"]
		var c_bgs_arr: Array = nodes["c_bgs"]
		for ci in c_rows_arr.size():
			var cl_item: Label = c_rows_arr[ci]
			if cl_item.visible and cl_item.position.y + cl_item.size.y > content_limit:
				cl_item.visible = false
				if ci < c_bgs_arr.size():
					(c_bgs_arr[ci] as CanvasItem).visible = false
		var dv_c: HudKit.Plate = nodes["divider"]
		var dv2_c: HudKit.Plate = nodes["divider2"]
		dv_c.size.y = maxf(0.0, minf(dv_c.position.y + dv_c.size.y, content_limit) - dv_c.position.y)
		dv2_c.size.y = maxf(0.0, minf(dv2_c.position.y + dv2_c.size.y, content_limit) - dv2_c.position.y)
		# Keep unused cd_top reference meaningful when debugging overflow.
		if cd_top > content_limit:
			for k in cd_keys:
				(nodes[k] as CanvasItem).visible = false
	udesc.visible = desc_text != ""
	udesc.position = Vector2(x0, fy + (foot_h - udesc_h) * 0.5)
	udesc.size = Vector2(udesc_w, udesc_h)
	if fp_host.visible:
		fp_host.position = Vector2(x0 + w - ft_w - 14.0 - fp_host.size.x, fy + (foot_h - fp_host.size.y) * 0.5)
	ft.position = Vector2(x0 + w - ft_w, fy + (foot_h - ft_h) * 0.5)
	ft.size = Vector2(ft_w, ft_h)
	p.size.y = want_h
	return true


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
	var r_name: String = Loc.data_text(str(regime_info.get("name_key", "")), str(regime_info.get("name", ""))).to_upper() if not regime_info.is_empty() else ""
	var m_name: String = Loc.data_text(str(mandate_info.get("name_key", "")), str(mandate_info.get("name", ""))).to_upper() if not mandate_info.is_empty() else ""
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
		var hold_text: String = (tr("FLEET_HOLD_VALUE") % [rc.get_total_cargo(), rc.cargo_capacity]) if idx == 0 else tr("FLEET_NO_HOLD")
		var hold_w: float = minf(96.0, maxf(24.0 if idx != 0 else 44.0, _kit.natural_width(cg, hold_text) + 6.0))
		var status_w: float = lw - 24.0 - 8.0
		# Cargo: the one corp hold lives on the lead hull; the others carry none of their own.
		cg.text = hold_text
		_kit.fit_text(cg, cg.text, hold_w)
		var chip_text: String = role_label(str((ship as Dictionary).get("role", RunController.WINGMAN_ROLE_ESCORT))) if is_aux else FleetView.archetype_label(ship)
		var cg_used_w: float = minf(hold_w, maxf(18.0, _kit.natural_width(cg, cg.text) + 4.0))
		var nw: float = _kit.natural_width(nm, nm.text) + 2.0
		var chip_max_w: float = maxf(48.0, lw - 24.0 - nw - 4.0 - cg_used_w - 12.0)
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
		var row_top_h: float = maxf(HudKit.line_height(nm), chip.size.y)
		var rh: float = row_top_h + sth + (0.0 if tight else 6.0)
		st.add_theme_color_override("font_color", HudTheme.INK if sel else (HudTheme.TEAL_DARK if docked else HudTheme.RUST_DARK))
		bg.position = Vector2(x0, ly)
		bg.size = Vector2(lw, rh)
		bg.fill = HudTheme.OCHRE if section_focused else HudTheme.PAPER_DEEP
		bg.edge = HudTheme.INK
		bg.border = 3.0 if section_focused else 1.5
		bg.shadow = section_focused
		bg.visible = sel
		bg.queue_redraw()
		mk.position = Vector2(x0 + 8.0, ly + pad_v + (row_top_h - HudKit.line_height(mk)) * 0.5)
		mk.size = Vector2(14.0, HudKit.line_height(mk))
		nm.position = Vector2(x0 + 24.0, ly + pad_v + (row_top_h - HudKit.line_height(nm)) * 0.5)
		nm.size = Vector2(nw, HudKit.line_height(nm))
		chip.position = Vector2(x0 + 24.0 + nw + 4.0, ly + pad_v + (row_top_h - chip.size.y) * 0.5)
		st.position = Vector2(x0 + 24.0, ly + pad_v + row_top_h + (0.0 if tight else 1.0))
		st.size = Vector2(status_w, sth)
		cg.position = Vector2(x0 + lw - 8.0 - cg_used_w, ly + pad_v + (row_top_h - HudKit.line_height(cg)) * 0.5)
		cg.size = Vector2(cg_used_w, HudKit.line_height(cg))
		ly += rh + (0.0 if tight else 2.0)
	# Wingman purchase, 4-model cycler & role toggle controls beneath the 3-hull roster (#266, #283).
	var wm_buy_bg: HudKit.Plate = nodes["wm_buy_bg"]
	var wm_buy_lbl: Label = nodes["wm_buy_lbl"]
	var wm_cycle_bg: HudKit.Plate = nodes["wm_cycle_bg"]
	var wm_cycle_lbl: Label = nodes["wm_cycle_lbl"]
	var wm_role_bg: HudKit.Plate = nodes["wm_role_bg"]
	var wm_role_lbl: Label = nodes["wm_role_lbl"]
	var wm_count: int = rc.wingman_count()
	var next_model: String = loop.next_wingman_model()
	var buy_check: Dictionary = rc.can_buy_wingman(next_model)
	var can_buy: bool = bool(buy_check.get("ok", false))
	var next_price: int = int(buy_check.get("price", RunController.WINGMAN_MODELS[next_model]["price_cr"]))
	var model_name: String = Loc.wingman_name(next_model)
	var buy_text: String = (tr("FLEET_BTN_WINGMAN_MAX") % [wm_count, RunController.MAX_WINGMEN]) if wm_count >= RunController.MAX_WINGMEN else (tr("FLEET_BTN_BUY_WINGMAN") % [model_name, Loc.group_digits(next_price)])
	var sel_ship = rc.ships[cursor] if cursor < rc.ships.size() else {}
	var sel_is_aux: bool = sel_ship is Dictionary and bool((sel_ship as Dictionary).get("auxiliary", false))
	var btn_gap: float = 5.0
	var cycle_w: float = 24.0 if tight else 28.0
	var cycle_text: String = tr("FLEET_BTN_CYCLE_WINGMAN")
	var role_w: float = (lw - 2.0 * btn_gap - cycle_w) * 0.42 if sel_is_aux else 0.0
	var buy_w: float = (lw - 2.0 * btn_gap - cycle_w - role_w) if sel_is_aux else (lw - btn_gap - cycle_w)
	var buy_text_w: float = maxf(40.0, buy_w - 8.0)
	_kit.fit_text(wm_buy_lbl, buy_text, buy_text_w)
	var buy_h: float = HudKit.wrapped_height(wm_buy_lbl, wm_buy_lbl.text, buy_text_w) if wm_buy_lbl.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(wm_buy_lbl)
	_kit.fit_text(wm_cycle_lbl, cycle_text, maxf(14.0, cycle_w - 4.0))
	var cyc_h: float = HudKit.line_height(wm_cycle_lbl)
	var role_text_w: float = maxf(40.0, role_w - 8.0)
	var role_h: float = 0.0
	if sel_is_aux:
		var r_text: String = tr("FLEET_BTN_TOGGLE_ROLE") % role_label(str((sel_ship as Dictionary).get("role", RunController.WINGMAN_ROLE_ESCORT)))
		_kit.fit_text(wm_role_lbl, r_text, role_text_w)
		role_h = HudKit.wrapped_height(wm_role_lbl, wm_role_lbl.text, role_text_w) if wm_role_lbl.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(wm_role_lbl)
	var bh: float = maxf(maxf(buy_h, cyc_h), role_h) + (0.0 if tight else 3.0)
	wm_buy_bg.visible = true
	wm_buy_lbl.visible = true
	wm_buy_bg.position = Vector2(x0, ly)
	wm_buy_bg.size = Vector2(buy_w, bh)
	wm_buy_bg.fill = HudTheme.OCHRE if can_buy else HudTheme.PAPER_DEEP
	wm_buy_bg.edge = HudTheme.INK
	wm_buy_bg.border = 2.0 if can_buy else 1.0
	wm_buy_bg.queue_redraw()
	wm_buy_lbl.add_theme_color_override("font_color", HudTheme.INK if can_buy else HudTheme.SLATE)
	wm_buy_lbl.position = Vector2(x0 + 4.0, ly + (bh - buy_h) * 0.5)
	wm_buy_lbl.size = Vector2(buy_text_w, buy_h)
	var cx_b: float = x0 + buy_w + btn_gap
	wm_cycle_bg.visible = true
	wm_cycle_lbl.visible = true
	wm_cycle_bg.position = Vector2(cx_b, ly)
	wm_cycle_bg.size = Vector2(cycle_w, bh)
	wm_cycle_bg.fill = HudTheme.PAPER_DEEP
	wm_cycle_bg.edge = HudTheme.INK
	wm_cycle_bg.border = 1.5
	wm_cycle_bg.queue_redraw()
	wm_cycle_lbl.add_theme_color_override("font_color", HudTheme.INK)
	wm_cycle_lbl.position = Vector2(cx_b + 2.0, ly + (bh - cyc_h) * 0.5)
	wm_cycle_lbl.size = Vector2(maxf(14.0, cycle_w - 4.0), cyc_h)
	wm_role_bg.visible = sel_is_aux
	wm_role_lbl.visible = sel_is_aux
	if sel_is_aux:
		var rx_b: float = cx_b + cycle_w + btn_gap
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
	# Compact Rival Privateer Bounty action row beneath the wingman controls (#283).
	var b_info: Dictionary = loop.rival_bounty_state()
	var bounty_bg: HudKit.Plate = nodes["bounty_bg"]
	var bounty_lbl: Label = nodes["bounty_lbl"]
	var bnext_bg: HudKit.Plate = nodes["bounty_next_bg"]
	var bnext_lbl: Label = nodes["bounty_next_lbl"]
	var show_bounty: bool = bool(b_info.get("available", false))
	var show_bnext: bool = show_bounty and int(b_info.get("count", 0)) > 1
	bounty_bg.visible = show_bounty
	bounty_lbl.visible = show_bounty
	bnext_bg.visible = show_bnext
	bnext_lbl.visible = show_bnext
	if show_bounty:
		var b_fid: String = str(b_info.get("fleet_id", ""))
		var b_tag: String = Loc.maker_tag(b_fid, b_fid.to_upper())
		var b_active: bool = bool(b_info.get("active_bounty", false))
		var b_can: bool = bool(b_info.get("can_sponsor", false))
		var b_text: String = (tr("FLEET_BTN_BOUNTY_ACTIVE") % b_tag) if b_active else (tr("FLEET_BTN_BOUNTY") % [b_tag, Loc.group_digits(int(b_info.get("cost_cr", Piracy.PRIV_COST))), int(b_info.get("heat_gain", 0))])
		var bn_w: float = (24.0 if tight else 28.0) if show_bnext else 0.0
		var b_w: float = (lw - btn_gap - bn_w) if show_bnext else lw
		var b_tw: float = maxf(40.0, b_w - 8.0)
		_kit.fit_text(bounty_lbl, b_text, b_tw)
		var b_th: float = HudKit.wrapped_height(bounty_lbl, bounty_lbl.text, b_tw) if bounty_lbl.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(bounty_lbl)
		var b_h: float = b_th + (0.0 if tight else 3.0)
		bounty_bg.position = Vector2(x0, ly)
		bounty_bg.size = Vector2(b_w, b_h)
		bounty_bg.fill = HudTheme.TEAL_DARK if b_active else (HudTheme.RUST_DARK if b_can else HudTheme.PAPER_DEEP)
		bounty_bg.edge = HudTheme.INK
		bounty_bg.border = 2.0 if (b_can or b_active) else 1.0
		bounty_bg.queue_redraw()
		bounty_lbl.add_theme_color_override("font_color", HudTheme.BONE if (b_can or b_active) else HudTheme.SLATE)
		bounty_lbl.position = Vector2(x0 + 4.0, ly + (b_h - b_th) * 0.5)
		bounty_lbl.size = Vector2(b_tw, b_th)
		if show_bnext:
			var bnx: float = x0 + b_w + btn_gap
			_kit.fit_text(bnext_lbl, tr("FLEET_BTN_BOUNTY_NEXT"), maxf(14.0, bn_w - 4.0))
			var bnh: float = HudKit.line_height(bnext_lbl)
			bnext_bg.position = Vector2(bnx, ly)
			bnext_bg.size = Vector2(bn_w, b_h)
			bnext_bg.fill = HudTheme.PAPER_DEEP
			bnext_bg.edge = HudTheme.INK
			bnext_bg.border = 1.5
			bnext_bg.queue_redraw()
			bnext_lbl.add_theme_color_override("font_color", HudTheme.INK)
			bnext_lbl.position = Vector2(bnx + 2.0, ly + (b_h - bnh) * 0.5)
			bnext_lbl.size = Vector2(maxf(14.0, bn_w - 4.0), bnh)
		ly += b_h + (0.0 if tight else 2.0)
	return ly


func _layout_credit_desk(cd: Dictionary, p: Panel, x0: float, top_y: float, w: float, tight: bool, section_focused: bool = false, cr_cursor: int = 0) -> float:
	return _drydock_view.layout_credit_desk(nodes, _kit, cd, p, x0, top_y, w, tight, section_focused, cr_cursor)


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

	var kb: bool = InputRemap.active_mode == InputRemap.InputMode.KEYBOARD_MOUSE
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
		cover_text = tr("FLEET_BTN_SHORT_COVER_KB" if kb else "FLEET_BTN_SHORT_COVER")
	else:
		var tot_pnl: int = int(sd.get("unrealized_pnl_cr", 0))
		var tot_pnl_s: String = ("+%s" % Loc.group_digits(tot_pnl)) if tot_pnl > 0 else Loc.group_digits(tot_pnl)
		st_text = tr("FLEET_SHORT_STATUS") % [open_count, tot_pnl_s, int(sd.get("remaining_units", 0))]
	var t_text: String = tr("FLEET_SHORT_DESK")
	var o_text: String = tr("FLEET_BTN_SHORT_OPEN_KB" if kb else "FLEET_BTN_SHORT_OPEN")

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
	var ha_text: String = tr("FLEET_BTN_HULL_SELECTED") if f_selected else (tr("FLEET_BTN_HULL_SELECT_KB" if kb else "FLEET_BTN_HULL_SELECT") if f_unlocked else (tr("FLEET_BTN_HULL_UNLOCK_KB" if kb else "FLEET_BTN_HULL_UNLOCK") % f_cost))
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
	var bh: float = maxf(lh, btn_lh + (2.0 if tight else 4.0))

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
	return y + bh + (2.0 if tight else 4.0)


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
	var wm_cycle_bg: HudKit.Plate = nodes.get("wm_cycle_bg") as HudKit.Plate
	if wm_cycle_bg != null and wm_cycle_bg.visible and Rect2(wm_cycle_bg.position, wm_cycle_bg.size).has_point(local_pos):
		return loop.handle_action(M0Loop.ACT_CYCLE_WINGMAN_MODEL)
	var wm_role_bg: HudKit.Plate = nodes.get("wm_role_bg") as HudKit.Plate
	if wm_role_bg != null and wm_role_bg.visible and Rect2(wm_role_bg.position, wm_role_bg.size).has_point(local_pos):
		return loop.handle_action(M0Loop.ACT_TOGGLE_WINGMAN_ROLE)
	var bounty_bg: HudKit.Plate = nodes.get("bounty_bg") as HudKit.Plate
	if bounty_bg != null and bounty_bg.visible and Rect2(bounty_bg.position, bounty_bg.size).has_point(local_pos):
		return loop.handle_action(M0Loop.ACT_SPONSOR_BOUNTY)
	var bnext_bg: HudKit.Plate = nodes.get("bounty_next_bg") as HudKit.Plate
	if bnext_bg != null and bnext_bg.visible and Rect2(bnext_bg.position, bnext_bg.size).has_point(local_pos):
		return loop.handle_action(M0Loop.ACT_CYCLE_BOUNTY_TARGET)
	var fence_bg: HudKit.Plate = nodes.get("fence_bg") as HudKit.Plate
	if fence_bg != null and fence_bg.visible and Rect2(fence_bg.position, fence_bg.size).has_point(local_pos):
		return loop.handle_action(M0Loop.ACT_CLAIM_FENCED_LOT)
	var repair_bg: HudKit.Plate = nodes.get("repair_bg") as HudKit.Plate
	if repair_bg != null and repair_bg.visible and Rect2(repair_bg.position, repair_bg.size).has_point(local_pos):
		return loop.handle_action(M0Loop.ACT_REPAIR_HULL)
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
		_show_hull_desc = true
		clear_fast_key()
		return loop.handle_action(M0Loop.ACT_HULL_PREV)
	var h_next_bg: HudKit.Plate = nodes.get("hull_next_bg") as HudKit.Plate
	if h_next_bg != null and h_next_bg.visible and Rect2(h_next_bg.position, h_next_bg.size).has_point(local_pos):
		_show_hull_desc = true
		clear_fast_key()
		return loop.handle_action(M0Loop.ACT_HULL_NEXT)
	var h_act_bg: HudKit.Plate = nodes.get("hull_act_bg") as HudKit.Plate
	if h_act_bg != null and h_act_bg.visible and Rect2(h_act_bg.position, h_act_bg.size).has_point(local_pos):
		_show_hull_desc = true
		clear_fast_key()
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
			_show_hull_desc = false
			clear_fast_key()
			loop.fleet_section = M0Loop.FleetSection.DRYDOCK
			if loop.upgrade_cursor == i:
				return loop.dispatch_action(M0Loop.ACT_SUBMIT)
			loop.upgrade_cursor = i
			return true
	return false


func _layout_selected_hull(rc: RunController, status: Dictionary, cursor: int, manifest: Array, fence_lots: Array[Dictionary], ob_info: Dictionary, rx: float, top: float, rw: float, tight: bool) -> float:
	var ry: float = top
	var ship_sel = rc.ships[cursor] if cursor < rc.ships.size() else {}
	var arch: String = FleetView.archetype_of(ship_sel)
	var d_icon: TextureRect = nodes.get("d_icon") as TextureRect
	var icon_tex: Texture2D = MapIcons.vessel_texture(arch)
	var icon_sz: float = 24.0 if tight else 28.0
	var show_icon: bool = d_icon != null and icon_tex != null
	var icon_offset: float = (icon_sz + 8.0) if show_icon else 0.0
	if d_icon != null:
		d_icon.visible = show_icon
		if show_icon:
			d_icon.texture = icon_tex
	var avail_top_w: float = maxf(80.0, rw - icon_offset)
	var dn: Label = nodes["d_name"]
	var dn_text: String = tr("FLEET_HULL_N") % (cursor + 1)
	var dn_nat: float = _kit.natural_width(dn, dn_text) + 2.0
	var dnw: float = minf(dn_nat, avail_top_w * 0.5)
	_kit.fit_text(dn, dn_text, dnw)
	var dn_h: float = HudKit.wrapped_height(dn, dn.text, dnw) if dn.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(dn)
	var atone: Array = FLEET_ARCH_TONES[arch]
	var dt: HudKit.Plate = nodes["d_tag"]
	var dt_max_w: float = maxf(48.0, minf(210.0, avail_top_w - dnw - 6.0))
	_kit.set_tag(dt, FleetView.archetype_label(ship_sel), atone[0], atone[1], dt_max_w)
	var docked_now: bool = str(status["state"]) == FleetView.STATE_DOCKED
	var ds: HudKit.Plate = nodes["d_state"]
	var de: HudKit.Plate = nodes["d_eta"]
	_kit.set_tag(ds, tr("FLEET_DOCKED") % Loc.station(str(status["station"])) if docked_now else tr("FLEET_TRANSIT") % Loc.station(str(status["destination"])), HudTheme.TEAL_DARK if docked_now else HudTheme.OCHRE, HudTheme.BONE if docked_now else HudTheme.INK, rw)
	de.visible = not docked_now
	if not docked_now:
		_kit.set_tag(de, tr("FLEET_ETA") % Loc.rounds_text(int(status["eta_rounds"])), HudTheme.INK, HudTheme.BONE, 230.0)
	var top_h: float = maxf(maxf(dn_h, dt.size.y), icon_sz if show_icon else 0.0)
	if show_icon:
		d_icon.position = Vector2(rx, ry + (top_h - icon_sz) * 0.5)
		d_icon.size = Vector2(icon_sz, icon_sz)
	dn.position = Vector2(rx + icon_offset, ry + (top_h - dn_h) * 0.5)
	dn.size = Vector2(dnw, dn_h)
	dt.position = Vector2(rx + icon_offset + dnw + 6.0, ry + (top_h - dt.size.y) * 0.5)
	ry += top_h + (0.0 if tight else 6.0)
	ds.position = Vector2(rx, ry)
	de.position = Vector2(rx + ds.size.x + 6.0, ry)
	if not docked_now and de.position.x + de.size.x > rx + rw:
		de.position = Vector2(rx, ry + ds.size.y + 3.0)
		ry += de.size.y + 3.0
	ry += ds.size.y + (0.0 if tight else 8.0)
	var vals: Array = [
		[tr("FLEET_STAT_HULL"), FleetView.hull_pct(ship_sel), tr("FLEET_PCT") % FleetView.hull_pct(ship_sel), Palette.bid_color()],
		[tr("FLEET_STAT_SHIELD"), FleetView.shield_pct(ship_sel), tr("FLEET_PCT") % FleetView.shield_pct(ship_sel), HudTheme.TEAL],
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
		bar.fill = (HudTheme.SLATE if HudTheme.contrast(bar.bar_color, HudTheme.SLATE) >= HudTheme.contrast(bar.bar_color, HudTheme.PAPER_DEEP) else HudTheme.PAPER_DEEP) if i < 2 else HudTheme.PAPER_DEEP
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
		var colw: float = (rw - 10.0) * 0.5
		var qty_text: String = tr("FLEET_CARGO_QTY") % int(manifest[i][1])
		var qty_w: float = clampf(_kit.natural_width(q, qty_text) + 4.0, 28.0, colw * 0.42)
		var name_col_w: float = colw - qty_w - 2.0
		_kit.fit_text(nm2, Loc.commodity(str(manifest[i][0])), name_col_w)
		q.text = qty_text
		var mh: float = HudKit.wrapped_height(nm2, nm2.text, name_col_w) if nm2.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(nm2)
		row_max_h = maxf(row_max_h, mh)
		var cx: float = rx + float(i % 2) * (colw + 10.0)
		nm2.position = Vector2(cx, ry)
		nm2.size = Vector2(name_col_w, mh)
		q.position = Vector2(cx + colw - qty_w, ry)
		q.size = Vector2(qty_w, mh)
		if i % 2 == 1 or i == manifest.size() - 1:
			ry += row_max_h + (0.0 if tight else 2.0)
			row_max_h = 0.0
	# Hull repair button when docked and selected ship is below 100% integrity (#279).
	var repair_bg: HudKit.Plate = nodes["repair_bg"]
	var repair_lbl: Label = nodes["repair_lbl"]
	var sel_hp: int = FleetView.hull_pct(ship_sel)
	var show_repair: bool = docked_now and sel_hp < 100
	repair_bg.visible = show_repair
	repair_lbl.visible = show_repair
	if show_repair:
		var rep_cost: int = (100 - sel_hp) * RunController.WINGMAN_REPAIR_CR_PER_PCT
		var can_rep: bool = not rc.is_run_over() and not rc.pending_bankruptcy and rc.cr >= rep_cost and not rc._would_bankrupt(rc.cr - rep_cost)
		var rep_text: String = tr("FLEET_BTN_REPAIR") % Loc.group_digits(rep_cost)
		var rep_text_w: float = maxf(60.0, rw - 12.0)
		_kit.fit_text(repair_lbl, rep_text, rep_text_w)
		var rep_lh: float = HudKit.wrapped_height(repair_lbl, repair_lbl.text, rep_text_w) if repair_lbl.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(repair_lbl)
		var rep_h: float = rep_lh + (2.0 if tight else 6.0)
		ry += (1.0 if tight else 4.0)
		repair_bg.position = Vector2(rx, ry)
		repair_bg.size = Vector2(rw, rep_h)
		repair_bg.fill = HudTheme.OCHRE if can_rep else HudTheme.PAPER_DEEP
		repair_bg.edge = HudTheme.INK
		repair_bg.border = 2.0 if can_rep else 1.0
		repair_bg.queue_redraw()
		repair_lbl.add_theme_color_override("font_color", HudTheme.INK if can_rep else HudTheme.SLATE)
		repair_lbl.position = Vector2(rx + 6.0, ry + (rep_h - rep_lh) * 0.5)
		repair_lbl.size = Vector2(rep_text_w, rep_lh)
		ry += rep_h + (1.0 if tight else 3.0)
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
	var badge: String = contract_binding_badge() if not station_offers.is_empty() else ""
	return _drydock_view.layout_drydock_and_contracts(nodes, _kit, rc, catalog, upg_cursor, active_ctrs, station_offers, ux0, top, uw, tight, offer_elig, drydock_focused, contracts_focused, ctr_cursor, badge)
