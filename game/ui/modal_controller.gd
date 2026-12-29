class_name ModalController
extends RefCounted
## Modal controller extracted from `res://scenes/main.gd` (#229, #261).
## Owns the modal dim/blocker plates, ResolutionPanel, SleepBanner, SettingsPanel,
## all `_*_model()` view-model builders, band/footer layout, scrolling, mouse input,
## and stepped drop transitions.
## Follows the `FleetPanelView` / `HudChromeView` pattern: holds only UI node refs, `_kit`,
## and value state — never `MainScene`, `RunController`, `M0Loop`, `OrbitalHUD`, or `SettingsMenu`.

const HUD_TEXT_COLOR := HudTheme.BONE
const FOCUS_BAR_DARK_FILL := HudTheme.RUST_DARK
const FOCUS_BAR_DARK_EDGE := HudTheme.OCHRE
## Width of a modal's 4:3 art frame (height is three quarters of it).
const MODAL_ART_W: float = 240.0
const RESOLUTION_MAX_HEIGHT: float = 712.0
## Width of the settings modal: two cards (Preferences, Controls) side by side (#193).
const SETTINGS_MODAL_W: float = 1000.0
## Label metadata flag: this label sits in a view that scrolls when its content is taller.
const SCROLLS_META: String = "scrolls_vertically"

## Band colours by kind: [fill, text, accent].
const BANDS: Dictionary = {
	"alert": [HudTheme.RUST_DARK, HudTheme.BONE, HudTheme.RUST],
	"ochre": [HudTheme.OCHRE, HudTheme.INK, HudTheme.OCHRE_DARK],
	"teal": [HudTheme.TEAL_DARK, HudTheme.BONE, HudTheme.TEAL],
}

## Pooled body rows of the resolution modal.
var res: Dictionary = {}
var dim: HudKit.Plate = null
var blocker: Control = null
var resolution_modal: Panel = null
var resolution_label: Label = null
var resolution_focus_bar: ColorRect = null
var sleep_modal: Panel = null
var sleep_label: Label = null
var settings_modal: Panel = null
var settings_view: SettingsView = null

var res_scroll: float = 0.0
var res_max_scroll: float = 0.0
var _res_state_key: Array = []
var _res_last_cursor_key: Array = []
var res_row_rects: Dictionary = {}
var res_action_rects: Array = []

## Stepped modal drop tracking (ag-drop): ui_time when the modal opened (-1 when settled).
var _res_drop_born: float = -1.0
var res_base_pos: Vector2 = Vector2.ZERO
var _res_was_visible: bool = false
var _settings_drop_born: float = -1.0
var _settings_base_pos: Vector2 = Vector2.ZERO
var _settings_was_visible: bool = false

var _kit: HudKit = null
var _sig: Dictionary = {}
var _res_fast_key: Array = []
var _res_eval_count: int = 0


func clear_sig() -> void:
	_sig.clear()
	_res_fast_key = []


func _changed(key: String, value: Variant) -> bool:
	var h: int = hash(value)
	if _sig.has(key) and int(_sig[key]) == h:
		return false
	_sig[key] = h
	return true


## Stepped Y offset for a gameplay modal opened at `born_t` (0.0 when settled or reduced_motion).
static func modal_drop_offset(born_t: float, ui_time: float, motion_on: bool, reduced_motion: bool) -> float:
	if not motion_on or born_t < 0.0:
		return 0.0
	return HudMotion.drop_step_offset(ui_time - born_t, HudMotion.DROP_DURATION_S, HudMotion.DROP_PX, reduced_motion)


static func apply_modal_drop(panel: Panel, base_pos: Vector2, born_t: float, ui_time: float, motion_on: bool, reduced_motion: bool) -> bool:
	if panel == null or not panel.visible:
		return false
	var off_y: float = modal_drop_offset(born_t, ui_time, motion_on, reduced_motion)
	var want := base_pos + Vector2(0.0, off_y)
	if panel.position != want:
		panel.position = want
	return born_t >= 0.0 and (not motion_on or ui_time - born_t >= HudMotion.DROP_DURATION_S)


## A modal plate with its title band (eyebrow over title) and an action footer; returns the parts.
func make_modal(hud_container: Control, kit: HudKit, modal_name: String, rect: Rect2) -> Dictionary:
	_kit = kit
	var panel: Panel = TradingDeckView.make_panel(modal_name, rect, "ModalPanel")
	hud_container.add_child(panel)
	var band: HudKit.Plate = kit.plate(panel, Rect2(), BANDS["alert"][0])
	band.cut_size = 56.0
	var eyebrow: Label = kit.label(panel, modal_name + "Eyebrow", HudTheme.ROLE_LABEL, 12, HudTheme.BONE)
	var title: Label = kit.label(panel, modal_name + "Title", HudTheme.ROLE_DISPLAY, 40, HudTheme.BONE)
	var foot: HudKit.Plate = kit.plate(panel, Rect2(), HudTheme.INK)
	var actions: Array = []
	for i in 3:
		actions.append(kit.pad_glyph(panel, "%sAction%d" % [modal_name, i], "", "", HudTheme.BONE))
	return {"panel": panel, "band": band, "eyebrow": eyebrow, "title": title, "foot": foot, "actions": actions}


func build_modals(hud_container: Control, kit: HudKit, settings_menu: SettingsMenu) -> void:
	_kit = kit
	dim = kit.plate(hud_container, Rect2(0.0, 64.0, 1280.0, 736.0), Color(HudTheme.INK.r, HudTheme.INK.g, HudTheme.INK.b, 0.55))
	dim.name = "ModalDim"
	dim.visible = false
	# The mouse trap: while a modal is up this swallows every click, header included, so
	# nothing behind the modal can be reached (the gamepad trap is M0Loop.dispatch_action).
	blocker = Control.new()
	blocker.name = "ModalBlocker"
	blocker.position = Vector2.ZERO
	blocker.size = HudLayout.VIEWPORT
	blocker.mouse_filter = Control.MOUSE_FILTER_STOP
	blocker.focus_mode = Control.FOCUS_NONE
	blocker.visible = false
	hud_container.add_child(blocker)
	res = make_modal(hud_container, kit, "ResolutionPanel", HudLayout.MODAL_RECT)
	resolution_modal = res["panel"]
	resolution_focus_bar = HudTheme.make_focus_bar(resolution_modal, FOCUS_BAR_DARK_FILL, FOCUS_BAR_DARK_EDGE)
	var texts: Array = []
	for i in 8:
		var l: Label = kit.label(resolution_modal, "ResolutionText%d" % i, HudTheme.ROLE_BODY, 18, HUD_TEXT_COLOR)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.vertical_alignment = VERTICAL_ALIGNMENT_TOP
		l.set_meta(SCROLLS_META, false)
		texts.append(l)
	res["texts"] = texts
	resolution_label = texts[0]
	var kvs: Array = []
	for i in 20:
		kvs.append({
			"key": kit.label(resolution_modal, "ResolutionKey%d" % i, HudTheme.ROLE_LABEL, 12, HudTheme.BONE_DIM),
			"value": kit.label(resolution_modal, "ResolutionValue%d" % i, HudTheme.ROLE_READOUT, 20, HUD_TEXT_COLOR, HORIZONTAL_ALIGNMENT_RIGHT),
		})
	res["kvs"] = kvs
	# The 4:3 art frame of a crisis or run-end card (ArtCard.dc.html): hatched placeholder,
	# ink contour and a hard shadow. The shadow is its own plate, since a hatched plate clips.
	var art_shadow: HudKit.Plate = kit.plate(resolution_modal, Rect2(), HudTheme.INK)
	var art: HudKit.Plate = kit.plate(resolution_modal, Rect2(), HudTheme.PAPER_DEEP, HudTheme.INK, 4.0)
	art.hatch = true
	art.name = "ModalArt"
	res["art_shadow"] = art_shadow
	res["art"] = art
	var art_tex := TextureRect.new()
	art_tex.name = "ModalArtTexture"
	art_tex.clip_contents = true
	art_tex.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	art_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	art_tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	art_tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
	art_tex.focus_mode = Control.FOCUS_NONE
	art_tex.visible = false
	art.add_child(art_tex)
	res["art_tex"] = art_tex
	res["art_l"] = kit.label(art, "ModalArtLabel", HudTheme.ROLE_LABEL, 12, HudTheme.INK, HORIZONTAL_ALIGNMENT_CENTER)
	var perks: Array = []
	for i in 12:
		perks.append({
			"marker": kit.label(resolution_modal, "PerkMarker%d" % i, HudTheme.ROLE_LABEL, 14, HUD_TEXT_COLOR, HORIZONTAL_ALIGNMENT_CENTER),
			"tier": kit.label(resolution_modal, "PerkTier%d" % i, HudTheme.ROLE_LABEL, 12, HudTheme.BONE_DIM),
			"name": kit.label(resolution_modal, "PerkName%d" % i, HudTheme.ROLE_HINT, 16, HUD_TEXT_COLOR),
			"branch": kit.label(resolution_modal, "PerkBranch%d" % i, HudTheme.ROLE_LABEL, 12, HudTheme.BONE_DIM),
			"tag": kit.label(resolution_modal, "PerkTag%d" % i, HudTheme.ROLE_READOUT, 16, HUD_TEXT_COLOR, HORIZONTAL_ALIGNMENT_RIGHT),
		})
	res["perks"] = perks
	sleep_modal = TradingDeckView.make_panel("SleepBanner", HudLayout.BANNER_RECT, "BannerPanel")
	hud_container.add_child(sleep_modal)
	sleep_label = kit.label(sleep_modal, "SleepText", HudTheme.ROLE_TITLE, 22, HUD_TEXT_COLOR)
	sleep_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sleep_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	sleep_modal.visible = false
	settings_modal = TradingDeckView.make_panel("SettingsPanel", HudLayout.MODAL_WIDE_RECT, "ModalPanel")
	hud_container.add_child(settings_modal)
	settings_view = SettingsView.new()
	settings_modal.add_child(settings_view)
	settings_view.setup(settings_menu, kit, Vector2(SETTINGS_MODAL_W, HudLayout.MODAL_WIDE_RECT.size.y + 60.0))
	settings_modal.visible = false
	resolution_modal.visible = false


# --- View-model builders ---

## What the resolution modal shows: {eyebrow, title, band, wide, rows, actions}. A row is
## {"kind": "text"|"muted"|"kv"|"perk"|"start", ...}; an action is [button, caption].
func resolution_model(loop: M0Loop, controller: RunController, onboarding: Onboarding, onboarding_ctrl: OnboardingController = null) -> Dictionary:
	if loop.overlay_state == M0Loop.OVERLAY_DEMO_COMPLETE:
		return demo_complete_model(loop)
	if loop.overlay_state == M0Loop.OVERLAY_CRISIS:
		return crisis_model(loop, controller)
	if loop.overlay_state == M0Loop.OVERLAY_PIRACY:
		return piracy_model(loop)
	if loop.overlay_state == M0Loop.OVERLAY_SALVAGE:
		return salvage_model(loop, controller)
	if loop.overlay_state == M0Loop.OVERLAY_CONTRACT:
		return contract_model(loop, controller)
	if loop.overlay_state == M0Loop.OVERLAY_MONOPOLY:
		return takeover_model(loop, controller)
	if loop.overlay_state == M0Loop.OVERLAY_POLICY:
		return policy_model(loop, controller, onboarding, onboarding_ctrl)
	if loop.overlay_state == M0Loop.OVERLAY_RESCUED:
		return rescued_model(loop, controller)
	if loop.overlay_state == M0Loop.OVERLAY_SOVEREIGN_DECREE:
		return sovereign_decree_model(loop, controller)
	if loop.overlay_state == M0Loop.OVERLAY_CHAPTER_11:
		var a: Dictionary = controller.assess()
		return {"eyebrow": tr("CH11_EYEBROW"), "title": tr("CH11_TITLE"), "band": "alert", "wide": false,
			"rows": [{"kind": "text", "text": tr("CH11_INSOLVENT") % [Loc.group_digits(int(a["total_debt"])), Loc.group_digits(int(a["liquidation_value"]))]}, {"kind": "muted", "text": tr("HUD_CLOCK_HALTED")}],
			"actions": [[InputRemap.prompt_label(M0Loop.ACT_CHAPTER_11), tr("HUD_ACT_FILE")]]}
	if loop.collapse_phase == M0Loop.PHASE_HEARING:
		return hearing_model(loop, controller)
	if loop.collapse_phase == M0Loop.PHASE_PERKS:
		return perks_model(loop, controller, onboarding, onboarding_ctrl)
	return summary_model(loop, controller)


func crisis_model(loop: M0Loop, controller: RunController) -> Dictionary:
	var c: Dictionary = loop.current_crisis()
	if c.is_empty():
		return {"eyebrow": "", "title": "", "band": "alert", "wide": true, "rows": [], "actions": []}
	var tier_label: String = Loc.tier_label(str(c["tier"]), str(loop.crisis_deck.data.get("tiers", {}).get(str(c["tier"]), {}).get("label", c["tier"])))
	var rows: Array = [{"kind": "text", "text": Loc.crisis_text(c)}, {"kind": "muted", "text": tr("CRISIS_DURATION") % [Loc.rounds_text(int(c["rounds"])), int(c["expires_round"])]}]
	for line in CrisisDeck.describe(c):
		rows.append({"kind": "text", "text": tr("HUD_BULLET") % str(line)})
	var queued_more: int = maxi(0, controller.crisis_deck.awaiting_ack.size() - 1) if (controller != null and controller.crisis_deck != null) else 0
	if queued_more > 0:
		rows.append({"kind": "muted", "text": tr("CRISIS_QUEUE_HINT") % queued_more})
	var dil: Dictionary = controller.crisis_deck.dilemma_for(str(c.get("id", ""))) if (controller != null and controller.crisis_deck != null) else {}
	var actions: Array = [[InputRemap.prompt_label(M0Loop.ACT_SUBMIT), tr("HUD_ACT_ACK")]]
	if not dil.is_empty():
		var com_id: String = str(c.get("commodity", ""))
		var com_name: String = Loc.commodity(com_id)
		var target_station: String = str(c.get("station", "")).strip_edges().to_lower()
		var need_station: bool = target_station != "" and target_station != "*"
		var at_station: bool = controller != null and not controller.is_in_transit() and (not need_station or controller.docked_at.strip_edges().to_lower() == target_station)
		var need_qty: int = int(dil.get("relieve_qty", 5))
		var have_qty: int = int(controller.cargo.get(com_id, 0)) if controller != null else 0
		var reward_cr: int = int(dil.get("relieve_reward_cr", 650))
		var heat_relief: int = int(dil.get("heat_relief", 15))
		var can_relieve: bool = at_station and have_qty >= need_qty
		var relieve_branch: String = tr("CRISIS_RELIEVE_COST") % [need_qty, com_name]
		if not can_relieve:
			var shortfalls: PackedStringArray = []
			if have_qty < need_qty:
				shortfalls.append(tr("CRISIS_RELIEVE_NEED") % [need_qty - have_qty, com_name])
			if need_station and not at_station:
				shortfalls.append(tr("CRISIS_RELIEVE_DOCK") % Loc.station(target_station))
			relieve_branch = " · ".join(shortfalls)
		elif need_station:
			relieve_branch += " @ " + Loc.station(target_station)
		rows.append({
			"kind": "perk",
			"cursor": loop.crisis_cursor == 0,
			"dim": not can_relieve,
			"branch_share": 0.34 if need_station else 0.28,
			"tier": "",
			"name": tr("CRISIS_ACT_RELIEVE"),
			"branch": relieve_branch,
			"tag": tr("CRISIS_RELIEVE_REWARD") % [reward_cr, heat_relief],
		})
		var fx: Dictionary = c.get("effects", {}) as Dictionary
		var price_pct: int = int(fx.get("price_bps", 0)) / 100
		var profiteer_tag: String = (tr("CRISIS_PROFITEER_PRICE") % price_pct) if price_pct > 0 else tr("CRISIS_PROFITEER_NO_RELIEF")
		rows.append({
			"kind": "perk",
			"cursor": loop.crisis_cursor == 1,
			"dim": false,
			"branch_share": 0.28,
			"tier": "",
			"name": tr("CRISIS_ACT_PROFITEER"),
			"branch": tr("CRISIS_PROFITEER_BRANCH"),
			"tag": profiteer_tag,
		})
		var a_label: String = tr("HUD_ACT_ACK") if loop.crisis_cursor == 1 else (tr("CRISIS_ACT_RELIEVE") if can_relieve else tr("HUD_ACT_LOCKED"))
		actions = [[InputRemap.prompt_label("dpad"), tr("HUD_ACT_SELECT")], [InputRemap.prompt_label(M0Loop.ACT_SUBMIT), a_label]]
	rows.append({"kind": "muted", "text": tr("HUD_CLOCK_HALTED")})
	return {"eyebrow": tr("HUD_CRISIS_MODAL_EYEBROW") % tier_label, "title": Loc.crisis_name(c), "band": "alert", "wide": true, "art": tr("HUD_CARD_ART"), "art_id": str(c.get("id", "")), "rows": rows,
		"actions": actions}


func piracy_model(loop: M0Loop) -> Dictionary:
	var pending: Dictionary = loop.pending_piracy
	var raw_demand = pending.get("demand", {})
	var demand: Dictionary = raw_demand if raw_demand is Dictionary else {}
	var opts: Dictionary = loop.piracy_options()
	if demand.is_empty() or opts.is_empty():
		return {"eyebrow": tr("PIRACY_EYEBROW"), "title": tr("PIRACY_TITLE_FALLBACK"), "band": "alert", "wide": true, "rows": [], "actions": []}
	var origin: String = Loc.station(str(pending.get("origin", "")))
	var dest: String = Loc.station(str(pending.get("destination", "")))
	var com: String = Loc.commodity(str(demand.get("commodity", "")))
	var qty: int = int(demand.get("cargo_qty", 0))
	var val: int = int(demand.get("cargo_value", 0))
	var choices: Dictionary = opts["choices"]
	var c_pay: Dictionary = choices["pay"]
	var c_surr: Dictionary = choices["surrender"]
	var c_fight: Dictionary = choices["fight"]
	var rows: Array = [
		{"kind": "text", "text": tr("PIRACY_BODY") % [origin, dest, qty, com, Loc.group_digits(val)]},
		{
			"kind": "perk",
			"cursor": loop.piracy_cursor == 0,
			"dim": not bool(c_pay.get("enabled", false)),
			"branch_share": 0.30,
			"tier": "",
			"name": tr("PIRACY_ACT_PAY"),
			"branch": tr("PIRACY_BRANCH_PAY"),
			"tag": tr("PIRACY_TAG_PAY") % Loc.group_digits(int(c_pay.get("cost_cr", 0))),
		},
		{
			"kind": "perk",
			"cursor": loop.piracy_cursor == 1,
			"dim": not bool(c_surr.get("enabled", false)),
			"branch_share": 0.30,
			"tier": "",
			"name": tr("PIRACY_ACT_SURRENDER"),
			"branch": tr("PIRACY_BRANCH_SURRENDER"),
			"tag": tr("PIRACY_TAG_SURRENDER") % int(c_surr.get("loss_qty", 0)),
		},
		{
			"kind": "perk",
			"cursor": loop.piracy_cursor == 2,
			"dim": not bool(c_fight.get("enabled", false)),
			"branch_share": 0.30,
			"tier": "",
			"name": tr("PIRACY_ACT_FIGHT"),
			"branch": tr("PIRACY_BRANCH_FIGHT") % [int(c_fight.get("escape_bps", 5000)) / 100, Piracy.FIGHT_DELAY[0], Piracy.FIGHT_DELAY[1]],
			"tag": tr("PIRACY_TAG_FIGHT") % int(c_fight.get("loss_qty", 0)),
		},
	]
	if bool(pending.get("ransom_only", false)):
		rows.append({"kind": "muted", "text": tr("PIRACY_RANSOM_ONLY")})
	rows.append({"kind": "muted", "text": tr("HUD_CLOCK_HALTED")})
	var sponsor: String = str(pending.get("sponsor", ""))
	var title: String = Loc.maker_name(sponsor, loop.market.world) if (sponsor != "" and int(demand.get("traced", 0)) > 0) else tr("PIRACY_TITLE_FALLBACK")
	return {
		"eyebrow": tr("PIRACY_EYEBROW"),
		"title": title,
		"band": "alert",
		"wide": true,
		"art": tr("HUD_CARD_ART"),
		"art_id": "pirate_raid",
		"rows": rows,
		"actions": [
			[InputRemap.prompt_label("dpad"), tr("HUD_ACT_SELECT")],
			[InputRemap.prompt_label(M0Loop.ACT_SUBMIT), tr("HUD_ACT_EXECUTE")],
		],
	}


func salvage_model(loop: M0Loop, controller: RunController) -> Dictionary:
	var st: String = str(loop.pending_salvage.get("station", controller.docked_at if controller != null else ""))
	var st_name: String = Loc.station(st) if st != "" else ""
	var rnd: int = int(loop.pending_salvage.get("round", controller.get_current_round() if controller != null else 0))
	var rows: Array = [
		{"kind": "text", "text": tr("SALVAGE_BODY") % [st_name, rnd]},
		{
			"kind": "perk",
			"cursor": loop.salvage_cursor == 0,
			"dim": false,
			"branch_share": 0.30,
			"tier": "",
			"name": tr("SALVAGE_ACT_RECOVER"),
			"branch": tr("SALVAGE_BRANCH_RISK"),
			"tag": tr("SALVAGE_TAG_REWARD"),
		},
		{
			"kind": "perk",
			"cursor": loop.salvage_cursor == 1,
			"dim": false,
			"branch_share": 0.30,
			"tier": "",
			"name": tr("SALVAGE_ACT_IGNORE"),
			"branch": tr("SALVAGE_BRANCH_SAFE"),
			"tag": tr("SALVAGE_TAG_SAFE"),
		},
		{"kind": "muted", "text": tr("HUD_CLOCK_HALTED")},
	]
	return {
		"eyebrow": tr("SALVAGE_EYEBROW"),
		"title": st_name if st_name != "" else tr("SALVAGE_TITLE_FALLBACK"),
		"band": "ochre",
		"wide": true,
		"art": tr("HUD_CARD_ART"),
		"art_id": "salvage_beacon",
		"rows": rows,
		"actions": [
			[InputRemap.prompt_label("dpad"), tr("HUD_ACT_SELECT")],
			[InputRemap.prompt_label(M0Loop.ACT_SUBMIT), tr("HUD_ACT_EXECUTE")],
			[InputRemap.prompt_label(M0Loop.ACT_CANCEL), tr("HUD_ACT_DISMISS")],
		],
	}


## The defense contract offer modal (Epic 3 task 4): what is asked, what it pays,
## what a miss costs, and when Ares squeezes. A accepts, B declines.
func contract_model(loop: M0Loop, controller: RunController) -> Dictionary:
	var o: Dictionary = loop.current_offer()
	if o.is_empty():
		return {"eyebrow": "", "title": "", "band": "ochre", "wide": true, "rows": [], "actions": []}
	var w: Barons = controller.world
	var id: String = str(o["baron"])
	var p: Dictionary = w.def(id).get("params", {})
	var com: String = Loc.commodity(str(o["commodity"]))
	var qty: int = int(o["qty"])
	var value: int = qty * int(o["unit_px"])
	return {"eyebrow": tr("CONTRACT_EYEBROW"), "title": Loc.maker_name(id, loop.market.world), "band": "ochre", "wide": true,
		"rows": [
			{"kind": "text", "text": tr("CONTRACT_BODY") % [qty, com, Loc.station(str(w.def(id).get("anchor", ""))), int(o["due_round"])]},
			{"kind": "text", "text": tr("CONTRACT_PAY") % [Loc.group_digits(int(o["unit_px"])), Loc.group_digits(value)]},
			{"kind": "text", "text": tr("CONTRACT_PENALTY") % Loc.group_digits(value * int(p.get("contract_penalty_bps", 0)) / 10000)},
			{"kind": "text", "text": tr("CONTRACT_SQUEEZE") % [int(p.get("squeeze_window_rounds", 0)), qty, com, int(p.get("squeeze_price_bps_max", 0)) / 100]},
			{"kind": "muted", "text": tr("HUD_CLOCK_HALTED")}],
		"actions": [[InputRemap.prompt_label(M0Loop.ACT_SUBMIT), tr("HUD_ACT_ACCEPT")], [InputRemap.prompt_label(M0Loop.ACT_CANCEL), tr("HUD_ACT_DECLINE")]]}


## The Policy Committee modal (#160 section 9): a granted pick, mandatory (A adopts, there is no
## B). Rows reuse the perk screen's `perk` kind: one per node the player can take now, then the
## nodes an owned policy forecloses, dimmed and tagged EXCLUDED (the cursor never lands on them).
## The cursor row's description follows as one muted line, so the height is bounded by the rows.
func policy_model(loop: M0Loop, controller: RunController, onboarding: Onboarding, onboarding_ctrl: OnboardingController = null) -> Dictionary:
	var ps: PolicyState = controller.policies
	if ps == null:
		return {"eyebrow": "", "title": "", "band": "teal", "wide": true, "rows": [], "actions": []}
	var tree: Parachutes = ps.tree()
	var rows: Array = []
	var desc: String = ""
	var offers: int = 0
	for pr in loop.policy_rows():
		var node: Dictionary = tree.perks[str(pr["id"])]
		var offered: bool = str(pr["state"]) == "offer"
		var cursor: bool = offered and offers == loop.policy_cursor
		if offered:
			offers += 1
		var tag: String = tr("POLICY_TAG_EXCLUDED")
		if offered:
			tag = tr("POLICY_TAG_FORK") if policy_is_fork(node) else tr("POLICY_TAG_ROOT")
		rows.append({"kind": "perk", "cursor": cursor, "dim": not offered, "branch_share": 0.34, "tier": "", "name": Loc.policy_name(node), "branch": Loc.policy_branch(str(node["branch"])), "tag": tag})
		if cursor:
			desc = Loc.policy_desc(node)
	if desc != "":
		rows.append({"kind": "muted", "text": desc})
	rows.append({"kind": "muted", "text": tr("HUD_CLOCK_HALTED")})
	if onboarding != null and onboarding.active_id() == "policy":
		var onb_str: String = onboarding_ctrl.beat_text("ONB_POLICY_1", loop, controller) if onboarding_ctrl != null else tr("ONB_POLICY_1")
		rows.push_front({"kind": "text", "text": onb_str})
	return {"eyebrow": tr("POLICY_EYEBROW") % [ps.picks.size() + 1, policy_total(tree)], "title": tr("POLICY_TITLE"), "band": "teal", "wide": true, "rows": rows,
		"actions": [[InputRemap.prompt_label("dpad"), tr("HUD_ACT_SELECT")], [InputRemap.prompt_label(M0Loop.ACT_SUBMIT), tr("HUD_ACT_ADOPT")]]}


## A fork is a capstone (it needs its root and shuts out its sibling); a root needs nothing.
static func policy_is_fork(node: Dictionary) -> bool:
	return not (node["requires"] as Array).is_empty()


## Picks a run can earn: the milestones plus the first takeover (the "n" of "n OF n").
static func policy_total(tree: Parachutes) -> int:
	return tree.milestones.size() + (1 if tree.takeover_pick else 0)


## The held-policy chip and the adopted names under it (desk notes): once anything has been
## granted, and after a filing too (POLICIES 0/n, the rescinded policies gone).
static func policy_notes(controller: RunController) -> Array:
	var out: Array = []
	var ps: PolicyState = controller.policies
	if ps == null or not ps.has_granted():
		return out
	out.append({"kind": "chip", "text": Loc.t("POLICY_CARD_CHIP") % [ps.picks.size(), policy_total(ps.tree())], "bg": HudTheme.TEAL_DARK, "fg": HudTheme.BONE})
	for id in ps.picks:
		out.append({"kind": "line", "text": Loc.t("HUD_BULLET") % Loc.policy_name(ps.tree().perks[id]), "color": HudTheme.INK})
	return out


## Why the run ended, from RunController.end_reason ("collapse", "bankruptcy", "manual").
static func cause_text(reason: String) -> String:
	match reason:
		"bankruptcy":
			return Loc.t("SUM_CAUSE_BANKRUPTCY")
		"manual":
			return Loc.t("SUM_CAUSE_MANUAL")
		"rescued":
			return Loc.t("SUM_CAUSE_RESCUED")
		"demo_limit":
			return Loc.t("SUM_CAUSE_DEMO_LIMIT")
		"nationalized":
			return Loc.t("SUM_CAUSE_NATIONALIZED")
		"sovereign_buyout":
			return Loc.t("SUM_CAUSE_SOVEREIGN_BUYOUT")
	return Loc.t("SUM_CAUSE_COLLAPSE")


func summary_model(loop: M0Loop, controller: RunController) -> Dictionary:
	var r: Dictionary = loop.run_summary()
	var rows: Array = [
		{"kind": "kv", "key": tr("SUM_CAUSE"), "value": cause_text(str(r["reason"]))},
		{"kind": "kv", "key": tr("SUM_NET_WORTH"), "value": tr("HUD_CR_VALUE") % Loc.group_digits(int(r["net_worth"]))},
		{"kind": "kv", "key": tr("SUM_PEAK"), "value": tr("HUD_CR_VALUE") % Loc.group_digits(int(r["peak_net_worth"]))},
		{"kind": "kv", "key": tr("SUM_ROUNDS"), "value": str(int(r["rounds_survived"]))}]
	# The Rescue Project's own numbers (#32): the win's stats, or how far a lost run got.
	rows.append_array(rescue_summary_rows(r))
	# The severance calculation: per filing, the peak-net-worth share, per broken baron, total.
	if Parachutes.SEVERANCE_PER_FILING > 0 and int(r["severance_filings"]) > 0:
		rows.append({"kind": "kv", "key": tr("SUM_SEV_FILINGS") % [int(r["severance_filings"]), Parachutes.SEVERANCE_PER_FILING], "value": tr("SUM_SEV_VALUE") % int(r["severance_filings_pts"])})
	rows.append({"kind": "kv", "key": tr("SUM_SEV_PEAK") % ("%.1f" % (float(Parachutes.SEVERANCE_NET_WORTH_BPS) / 100.0)), "value": tr("SUM_SEV_VALUE") % int(r["severance_peak_pts"])})
	if int(r.get("severance_rounds_pts", 0)) > 0:
		rows.append({"kind": "kv", "key": tr("SUM_SEV_ROUNDS") % [int(r.get("severance_rounds", 0)), Parachutes.SEVERANCE_PER_ROUND], "value": tr("SUM_SEV_VALUE") % int(r["severance_rounds_pts"])})
	# A win holds every baron, so its three named rows would be the same three each time: one
	# aggregate row keeps the rescue's own rows on screen at 130% text.
	var is_win: bool = str(r["reason"]) == "rescued"
	var broken_ids: Array = [] if is_win else r["broken_ids"]
	for id in broken_ids:
		rows.append({"kind": "kv", "key": tr("SUM_SEV_BARON") % [Loc.maker_name(str(id), loop.market.world), Parachutes.SEVERANCE_PER_BARON], "value": tr("SUM_SEV_VALUE") % Parachutes.SEVERANCE_PER_BARON})
	if broken_ids.is_empty() and int(r["barons_broken"]) > 0:
		rows.append({"kind": "kv", "key": tr("SUM_SEV_BARONS") % [int(r["barons_broken"]), Parachutes.SEVERANCE_PER_BARON], "value": tr("SUM_SEV_VALUE") % int(r["barons_severance"])})
	# The Rescue Project's Severance (#32): the win bonus, or the per-phase consolation of a lost run.
	if int(r.get("severance_rescue_pts", 0)) > 0:
		rows.append({"kind": "kv", "key": tr("SUM_SEV_RESCUE"), "value": tr("SUM_SEV_VALUE") % int(r["severance_rescue_pts"])})
	if int(r.get("severance_consolation_pts", 0)) > 0:
		rows.append({"kind": "kv", "key": tr("SUM_SEV_CONSOLATION") % [int(r["rescue_phases_done"]), int(r["rescue_phases_total"])], "value": tr("SUM_SEV_VALUE") % int(r["severance_consolation_pts"])})
	if int(r.get("severance_sovereign_pts", 0)) > 0:
		rows.append({"kind": "kv", "key": tr("SUM_SEV_SOVEREIGN"), "value": tr("SUM_SEV_VALUE") % int(r["severance_sovereign_pts"])})
	rows.append({"kind": "kv", "key": tr("SUM_SEVERANCE"), "value": tr("SUM_SEVERANCE_VALUE") % [int(r["severance_awarded"]), int(r["severance_balance"])]})
	var is_buyout: bool = str(r["reason"]) == "sovereign_buyout"
	var is_demo: bool = str(r["reason"]) == "demo_limit"
	var is_collapse: bool = str(r["reason"]) == "collapse"
	var won: bool = is_win or is_buyout
	var eyebrow_key: String = "RESC_SUM_EYEBROW" if is_win else ("SUM_SOV_BUYOUT_EYEBROW" if is_buyout else ("DEMO_SUM_EYEBROW" if is_demo else "SUM_EYEBROW"))
	var title_key: String = "RESC_SUM_TITLE" if is_win else ("SUM_SOV_BUYOUT_TITLE" if is_buyout else ("DEMO_SUM_TITLE" if is_demo else ("SUM_TITLE_COLLAPSE" if is_collapse else "SUM_TITLE")))
	var band_kind: String = "teal" if (won or is_demo) else "alert"
	var art_id: String = "card_earth" if (won or is_demo) else "cme_flare"
	return {"eyebrow": tr(eyebrow_key), "title": tr(title_key), "band": band_kind, "wide": true, "art": tr("SUM_ART"), "art_id": art_id,
		"rows": rows, "actions": [[InputRemap.prompt_label(M0Loop.ACT_SUBMIT), tr("HUD_ACT_PARACHUTES")]]}


func takeover_model(loop: M0Loop, controller: RunController) -> Dictionary:
	return TakeoverModal.takeover_model(loop, controller)


func rescue_summary_rows(r: Dictionary) -> Array:
	return TakeoverModal.rescue_summary_rows(r)


func sovereign_decree_model(loop: M0Loop, controller: RunController) -> Dictionary:
	return CommissionModal.sovereign_decree_model(loop, controller)


func demo_complete_model(loop: M0Loop) -> Dictionary:
	var r: Dictionary = loop.run_summary()
	var rows: Array = [
		{"kind": "text", "text": tr("DEMO_COMPLETE_BODY")},
		{"kind": "kv", "key": tr("SUM_ROUNDS"), "value": str(int(r.get("rounds_survived", 90)))},
		{"kind": "kv", "key": tr("SUM_NET_WORTH"), "value": tr("HUD_CR_VALUE") % Loc.group_digits(int(r.get("net_worth", 0)))},
		{"kind": "kv", "key": tr("SUM_PEAK"), "value": tr("HUD_CR_VALUE") % Loc.group_digits(int(r.get("peak_net_worth", 0)))},
		{"kind": "muted", "text": tr("DEMO_WISHLIST_PROMPT")}
	]
	return {"eyebrow": tr("DEMO_SUM_EYEBROW"), "title": tr("DEMO_SUM_TITLE"), "band": "teal", "wide": true,
		"rows": rows, "actions": [[InputRemap.prompt_label(M0Loop.ACT_SUBMIT), tr("HUD_ACT_CONTINUE")]]}


func rescued_model(loop: M0Loop, controller: RunController) -> Dictionary:
	return TakeoverModal.rescued_model(loop, controller)


func hearing_model(loop: M0Loop, controller: RunController) -> Dictionary:
	return CommissionModal.hearing_model(loop, controller)


func perks_model(loop: M0Loop, controller: RunController, onboarding: Onboarding, onboarding_ctrl: OnboardingController = null) -> Dictionary:
	var rows: Array = []
	var perk_rows: Array = loop.perk_rows()
	var perk_by_id: Dictionary = {}
	for prow in perk_rows:
		perk_by_id[str(prow["id"])] = prow
	for i in perk_rows.size():
		var row: Dictionary = perk_rows[i]
		var tag: String = tr("PERK_OWNED") if bool(row["owned"]) else ("%d" % int(row["cost"]) if bool(row["can_buy"]) else tr("PERK_LOCKED") % int(row["cost"]))
		rows.append({"kind": "perk", "cursor": i == loop.perk_cursor, "tier": tr("HUD_PERK_TIER") % int(row["tier"]), "name": Loc.perk_name(row), "branch": Loc.perk_branch(str(row["branch"])), "tag": tag})
	rows.append({"kind": "start", "cursor": loop.perk_cursor >= perk_rows.size(), "text": tr("PERK_START")})
	var a_label: String = tr("PERK_START")
	if loop.perk_cursor >= 0 and loop.perk_cursor < perk_rows.size():
		var focused: Dictionary = perk_rows[loop.perk_cursor]
		var desc_key: String = "PERK_%s_DESC" % Loc.slug(str(focused["id"]))
		var desc_text: String = Loc.data_text(desc_key, str(focused.get("description", "")))
		if desc_text != "":
			rows.append({"kind": "muted", "text": desc_text})
		var req_all: Array = focused.get("requires", []) as Array
		var req_any: Array = focused.get("requires_any", []) as Array
		if not req_all.is_empty():
			var all_parts: PackedStringArray = []
			for rid in req_all:
				var r_id: String = str(rid)
				var r_name: String = Loc.perk_name(perk_by_id[r_id]) if perk_by_id.has(r_id) else r_id
				var met: bool = controller.profile.has_unlock(r_id)
				all_parts.append("%s (%s)" % [r_name, tr("PERK_OWNED") if met else tr("HUD_ACT_LOCKED")])
			rows.append({"kind": "muted", "text": tr("PERK_REQUIRES") % ", ".join(all_parts)})
		if not req_any.is_empty():
			var any_parts: PackedStringArray = []
			for rid in req_any:
				var r_id: String = str(rid)
				var r_name: String = Loc.perk_name(perk_by_id[r_id]) if perk_by_id.has(r_id) else r_id
				var met: bool = controller.profile.has_unlock(r_id)
				any_parts.append("%s (%s)" % [r_name, tr("PERK_OWNED") if met else tr("HUD_ACT_LOCKED")])
			rows.append({"kind": "muted", "text": tr("PERK_REQUIRES_ANY") % ", ".join(any_parts)})
		if bool(focused["owned"]):
			a_label = tr("HUD_ACT_OWNED")
		elif bool(focused["can_buy"]):
			a_label = tr("HUD_ACT_BUY_PERK")
		else:
			a_label = tr("HUD_ACT_LOCKED")
	if onboarding != null and onboarding.active_id() == "perks":
		var onb_str: String = onboarding_ctrl.beat_text("ONB_PERKS_1", loop, controller) if onboarding_ctrl != null else tr("ONB_PERKS_1")
		rows.push_front({"kind": "text", "text": onb_str})
	return {"eyebrow": tr("PERKS_EYEBROW") % controller.profile.severance_points, "title": tr("PERKS_TITLE"), "band": "teal", "wide": true, "rows": rows,
		"actions": [[InputRemap.prompt_label("dpad"), tr("HUD_ACT_SELECT")], [InputRemap.prompt_label(M0Loop.ACT_SUBMIT), a_label], [InputRemap.prompt_label(M0Loop.ACT_CANCEL), tr("HUD_ACT_BACK")]]}


# --- Layout & interaction ---

## Lays a title band, its footer actions and returns the y where the body starts. `m` is the
## parts of make_modal; sets the band, eyebrow, title and the pad-glyph actions.
func layout_band(m: Dictionary, width: float, eyebrow: String, title: String, band: String, _actions: Array) -> float:
	var colors: Array = BANDS[band]
	var bd: HudKit.Plate = m["band"]
	var eb: Label = m["eyebrow"]
	var ti: Label = m["title"]
	bd.fill = colors[0]
	bd.cut = colors[2]
	eb.add_theme_color_override("font_color", colors[1])
	ti.add_theme_color_override("font_color", colors[1])
	var pad: float = 24.0
	var inner: float = width - 2.0 * HudLayout.BORDER - 2.0 * pad
	eb.text = eyebrow
	_kit.fit_text(eb, eyebrow, inner - 48.0)
	var eh: float = HudKit.line_height(eb)
	if eb.autowrap_mode != TextServer.AUTOWRAP_OFF:
		eh = HudKit.wrapped_height(eb, eyebrow, inner - 48.0)
	var tw: float = _kit.fit_text(ti, title, inner - 48.0)
	var th: float = HudKit.line_height(ti)
	if ti.autowrap_mode != TextServer.AUTOWRAP_OFF:
		th = HudKit.wrapped_height(ti, title, inner - 48.0)
	var band_h: float = 12.0 + eh + th + 12.0
	var x0: float = HudLayout.BORDER
	bd.position = Vector2(x0, x0)
	bd.size = Vector2(width - 2.0 * x0, band_h)
	bd.queue_redraw()
	eb.position = Vector2(x0 + pad, x0 + 12.0)
	eb.size = Vector2(inner - 48.0, eh)
	ti.position = Vector2(x0 + pad, x0 + 12.0 + eh)
	ti.size = Vector2(inner - 48.0 if ti.autowrap_mode != TextServer.AUTOWRAP_OFF else tw + 2.0, th)
	return x0 + band_h


## Footer: a rule and the right-aligned pad actions. `y` is the footer top; returns the modal height.
func layout_footer(m: Dictionary, width: float, y: float, actions: Array) -> float:
	var foot: HudKit.Plate = m["foot"]
	var hosts: Array = m["actions"]
	var total: float = 0.0
	var tallest: float = 22.0
	for i in hosts.size():
		var host: Control = hosts[i]
		host.visible = i < actions.size()
		if i < actions.size():
			_kit.set_pad_glyph(host, actions[i][0], actions[i][1], HudTheme.BONE)
			total += host.size.x + (20.0 if total > 0.0 else 0.0)
			tallest = maxf(tallest, host.size.y)
	foot.visible = not actions.is_empty()
	foot.position = Vector2(HudLayout.BORDER, y)
	foot.size = Vector2(width - 2.0 * HudLayout.BORDER, 2.0)
	var x: float = width - HudLayout.BORDER - 24.0 - total
	for i in actions.size():
		var host: Control = hosts[i]
		host.position = Vector2(x, y + 2.0 + 12.0 + (tallest - host.size.y) * 0.5)
		x += host.size.x + 20.0
	return y + 2.0 + 12.0 + tallest + 12.0 + HudLayout.BORDER if not actions.is_empty() else y + HudLayout.BORDER


## Handles vertical scroll and mouse clicks on ResolutionPanel rows and footer actions.
func handle_resolution_mouse_event(event: InputEvent, loop: M0Loop, controller: RunController, onboarding: Onboarding, onboarding_ctrl: OnboardingController, in_tree: bool, ui_time: float, motion_on: bool, reduced_motion: bool) -> bool:
	if resolution_modal == null or not resolution_modal.visible or not (event is InputEventMouseButton):
		return false
	var mb := event as InputEventMouseButton
	if not mb.pressed:
		return false
	var local_pos: Vector2 = mb.position - resolution_modal.position
	if in_tree:
		local_pos = resolution_modal.get_global_transform_with_canvas().affine_inverse() * mb.position
	if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
		if res_max_scroll > 0.0:
			res_scroll = maxf(0.0, res_scroll - 36.0)
			_sig.erase("resolution")
			_res_fast_key = []
			refresh_resolution(loop, controller, onboarding, onboarding_ctrl, ui_time, motion_on, reduced_motion)
			return true
		return false
	if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
		if res_max_scroll > 0.0:
			res_scroll = minf(res_max_scroll, res_scroll + 36.0)
			_sig.erase("resolution")
			_res_fast_key = []
			refresh_resolution(loop, controller, onboarding, onboarding_ctrl, ui_time, motion_on, reduced_motion)
			return true
		return false
	if mb.button_index == MOUSE_BUTTON_LEFT:
		return handle_resolution_mouse_click(local_pos, loop)
	return false


func handle_resolution_mouse_click(local_pos: Vector2, loop: M0Loop) -> bool:
	if resolution_modal == null or not resolution_modal.visible or loop == null:
		return false
	for entry in res_action_rects:
		var r: Rect2 = entry["rect"]
		if r.has_point(local_pos):
			return loop.dispatch_action(str(entry["action"]))
	for row_idx in res_row_rects:
		var rect: Rect2 = res_row_rects[row_idx]
		if rect.has_point(local_pos):
			var idx: int = int(row_idx)
			if loop.overlay_state == M0Loop.OVERLAY_COLLAPSED and loop.collapse_phase == M0Loop.PHASE_PERKS:
				loop.perk_cursor = idx
				return loop.dispatch_action(M0Loop.ACT_SUBMIT)
			if loop.overlay_state == M0Loop.OVERLAY_COLLAPSED and loop.collapse_phase == M0Loop.PHASE_HEARING:
				loop.hearing_cursor = idx
				return loop.dispatch_action(M0Loop.ACT_SUBMIT)
			if loop.overlay_state == M0Loop.OVERLAY_POLICY:
				loop.policy_cursor = idx
				return loop.dispatch_action(M0Loop.ACT_SUBMIT)
			if loop.overlay_state == M0Loop.OVERLAY_SOVEREIGN_DECREE:
				loop.sovereign_cursor = idx
				return loop.dispatch_action(M0Loop.ACT_SUBMIT)
			if loop.overlay_state == M0Loop.OVERLAY_CRISIS and not loop.current_crisis_dilemma().is_empty():
				loop.crisis_cursor = idx
				return loop.dispatch_action(M0Loop.ACT_SUBMIT)
			if loop.overlay_state == M0Loop.OVERLAY_SALVAGE:
				loop.salvage_cursor = idx
				return loop.dispatch_action(M0Loop.ACT_SUBMIT)
			if loop.overlay_state == M0Loop.OVERLAY_PIRACY:
				loop.piracy_cursor = idx
				return loop.dispatch_action(M0Loop.ACT_SUBMIT)
	return false


static func action_for_pad_glyph(pad_btn: String) -> String:
	if pad_btn == Loc.t("HUD_PAD_B") or pad_btn == InputRemap.prompt_label(M0Loop.ACT_CANCEL, InputRemap.InputMode.KEYBOARD_MOUSE) or pad_btn == InputRemap.prompt_label(M0Loop.ACT_CANCEL, InputRemap.InputMode.GAMEPAD):
		return M0Loop.ACT_CANCEL
	if pad_btn == Loc.t("HUD_PAD_X") or pad_btn == InputRemap.prompt_label(M0Loop.ACT_CHAPTER_11, InputRemap.InputMode.KEYBOARD_MOUSE) or pad_btn == InputRemap.prompt_label(M0Loop.ACT_CHAPTER_11, InputRemap.InputMode.GAMEPAD):
		return M0Loop.ACT_CHAPTER_11
	if pad_btn == Loc.t("HUD_PAD_A") or pad_btn == InputRemap.prompt_label(M0Loop.ACT_SUBMIT, InputRemap.InputMode.KEYBOARD_MOUSE) or pad_btn == InputRemap.prompt_label(M0Loop.ACT_SUBMIT, InputRemap.InputMode.GAMEPAD):
		return M0Loop.ACT_SUBMIT
	return ""


func refresh_resolution(loop: M0Loop, controller: RunController, onboarding: Onboarding, onboarding_ctrl: OnboardingController, ui_time: float, motion_on: bool, reduced_motion: bool) -> void:
	resolution_modal.visible = loop.overlay_state != M0Loop.OVERLAY_NONE
	if not resolution_modal.visible:
		resolution_label.text = ""
		res_scroll = 0.0
		res_max_scroll = 0.0
		_res_state_key = []
		_res_last_cursor_key = []
		_res_fast_key = []
		res_row_rects.clear()
		res_action_rects.clear()
		res["cursor_rect"] = Rect2()
		_res_was_visible = false
		_res_drop_born = -1.0
		_sig.erase("resolution")
		return
	var state_key: Array = [loop.overlay_state, loop.collapse_phase]
	if state_key != _res_state_key:
		_res_state_key = state_key
		res_scroll = 0.0
		_res_last_cursor_key = []
		_res_fast_key = []
	if not _res_was_visible:
		_res_was_visible = true
		_res_drop_born = ui_time if motion_on else -1.0
	var debt_now: int = controller.doomsday.get_total_debt() if (controller != null and controller.doomsday != null) else 0
	var cdeck: CrisisDeck = controller.crisis_deck if (controller != null and controller.crisis_deck != null) else loop.crisis_deck
	var awaiting_n: int = cdeck.awaiting_ack.size() if cdeck != null else 0
	var active_n: int = cdeck.active.size() if cdeck != null else 0
	var top_crisis_id: String = str((cdeck.active[0] as Dictionary).get("id", "")) if (cdeck != null and active_n > 0) else ""
	var top_crisis_uid: int = int((cdeck.active[0] as Dictionary).get("uid", -1)) if (cdeck != null and active_n > 0) else -1
	var policy_n: int = controller.policies.picks.size() if (controller != null and controller.policies != null) else 0
	var policy_picks_h: int = controller.policies.picks.hash() if (controller != null and controller.policies != null) else 0
	var policy_earned: int = controller.policies.earned if (controller != null and controller.policies != null) else 0
	var sev_pts: int = controller.profile.severance_points if (controller != null and controller.profile != null) else 0
	var onb_id: String = onboarding.active_id() if onboarding != null else ""
	var perk_names_n: int = loop.parachutes.perks.size() if (loop.parachutes != null) else 0
	var rescue_ph: int = controller.rescue.phase if (controller != null and controller.rescue != null) else -1
	var fast_key: Array = [
		loop.overlay_state,
		loop.collapse_phase,
		controller.get_instance_id() if controller != null else 0,
		controller.get_current_round() if controller != null else 0,
		controller.cr if controller != null else 0,
		debt_now,
		controller.cargo.hash() if controller != null else 0,
		controller.docked_at if controller != null else "",
		controller.pending_bankruptcy if controller != null else false,
		controller.end_reason if controller != null else "",
		controller.severance_award if controller != null else 0,
		controller.barons_broken_award if controller != null else 0,
		controller.peak_net_worth if controller != null else 0,
		controller.rescue_severance_award if controller != null else 0,
		controller.consolation_severance_award if controller != null else 0,
		loop._broken_ids.size(),
		rescue_ph,
		res_scroll,
		loop.perk_cursor,
		loop.hearing_cursor,
		loop.policy_cursor,
		loop.sovereign_cursor,
		loop.crisis_cursor,
		loop.salvage_cursor,
		loop.piracy_cursor,
		awaiting_n,
		active_n,
		top_crisis_id,
		top_crisis_uid,
		policy_n,
		policy_picks_h,
		policy_earned,
		sev_pts,
		perk_names_n,
		onb_id,
		Loc.current(),
		Palette.current(),
		InputRemap.active_mode,
		_kit.text_scale if _kit != null else 1.0,
	]
	if fast_key == _res_fast_key:
		if apply_modal_drop(resolution_modal, res_base_pos, _res_drop_born, ui_time, motion_on, reduced_motion):
			_res_drop_born = -1.0
		return
	_res_fast_key = fast_key
	_res_eval_count += 1
	var model: Dictionary = resolution_model(loop, controller, onboarding, onboarding_ctrl)
	if not _changed("resolution", [model, res_scroll, Loc.current(), Palette.current(), InputRemap.active_mode]):
		if apply_modal_drop(resolution_modal, res_base_pos, _res_drop_born, ui_time, motion_on, reduced_motion):
			_res_drop_born = -1.0
		return
	var texts: Array = res["texts"]
	var kvs: Array = res["kvs"]
	var perks: Array = res["perks"]
	var rect: Rect2 = HudLayout.MODAL_WIDE_RECT if bool(model["wide"]) else HudLayout.MODAL_RECT
	var w: float = rect.size.x
	var band_bottom: float = layout_band(res, w, str(model["eyebrow"]), str(model["title"]), str(model["band"]), model["actions"])
	var y: float = band_bottom
	var x0: float = HudLayout.BORDER + 24.0
	var inner: float = w - 2.0 * x0
	y += 18.0
	# A 4:3 art frame (crisis or audit interrupt, run-end card) takes the left of the body;
	# the text rows flow in the column beside it.
	var art_on: bool = model.has("art")
	var art_plate: HudKit.Plate = res["art"]
	var art_shadow: HudKit.Plate = res["art_shadow"]
	var art_tex: TextureRect = res["art_tex"]
	var art_l: Label = res["art_l"]
	art_plate.visible = art_on
	art_shadow.visible = art_on
	var bx: float = x0
	var binner: float = inner
	var art_bottom: float = y
	if art_on:
		art_plate.position = Vector2(x0, y)
		art_plate.size = Vector2(MODAL_ART_W, MODAL_ART_W * 3.0 / 4.0)
		var tex: Texture2D = CardArt.texture(str(model.get("art_id", "")))
		art_plate.hatch = (tex == null)
		art_plate.queue_redraw()
		art_shadow.position = art_plate.position + HudTheme.SHADOW_OFFSET
		art_shadow.size = art_plate.size
		art_tex.texture = tex
		art_tex.visible = (tex != null)
		art_tex.position = Vector2(4.0, 4.0)
		art_tex.size = Vector2(maxf(0.0, art_plate.size.x - 8.0), maxf(0.0, art_plate.size.y - 8.0))
		art_l.visible = (tex == null)
		if tex == null:
			_kit.fit_text(art_l, str(model["art"]), art_plate.size.x - 24.0)
			var art_lh: float = HudKit.wrapped_height(art_l, art_l.text, art_plate.size.x - 24.0) if art_l.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(art_l)
			art_l.position = Vector2(12.0, (art_plate.size.y - art_lh) * 0.5)
			art_l.size = Vector2(art_plate.size.x - 24.0, art_lh)
		bx = x0 + MODAL_ART_W + 20.0
		binner = inner - MODAL_ART_W - 20.0
		art_bottom = y + art_plate.size.y + HudTheme.SHADOW_OFFSET.y
	var ti: int = 0
	var ki: int = 0
	var pi: int = 0
	var perks_below_art: bool = false
	var cursor_rect: Rect2 = Rect2()
	res_row_rects.clear()
	var perk_row_num: int = 0
	var body_nodes: Array = []
	for r in model["rows"]:
		match str(r["kind"]):
			"text", "muted":
				if ti >= texts.size():
					continue
				var l: Label = texts[ti]
				ti += 1
				l.visible = true
				l.text = str(r["text"])
				l.add_theme_color_override("font_color", HudTheme.BONE_DIM if str(r["kind"]) == "muted" else HUD_TEXT_COLOR)
				var rx: float = x0 if perks_below_art else bx
				var rinner: float = inner if perks_below_art else binner
				var h: float = HudKit.wrapped_height(l, l.text, rinner)
				l.position = Vector2(rx, y)
				l.size = Vector2(rinner, h)
				body_nodes.append(l)
				y += h + 8.0
			"kv":
				if ki >= kvs.size():
					continue
				var kv: Dictionary = kvs[ki]
				ki += 1
				var k: Label = kv["key"]
				var v: Label = kv["value"]
				k.visible = true
				v.visible = true
				k.text = str(r["key"])
				v.text = str(r["value"])
				# The value may take what its key leaves (a long cause line, a short key), but
				# never less than a third of the column; the key is then fitted to the rest.
				var vmax: float = maxf(binner * 0.34, binner - _kit.natural_width(k, k.text) - 14.0)
				var vw: float = _kit.fit_text(v, v.text, vmax)
				var vh: float = HudKit.wrapped_height(v, v.text, vmax) if v.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(v)
				_kit.fit_text(k, k.text, binner - vw - 14.0)
				var kh: float = HudKit.line_height(k)
				if k.autowrap_mode != TextServer.AUTOWRAP_OFF:
					kh = HudKit.wrapped_height(k, k.text, binner - vw - 14.0)
				var rh: float = maxf(kh, vh)
				k.position = Vector2(bx, y + (rh - kh) * 0.5 + 2.0)
				k.size = Vector2(binner - vw - 12.0, kh)
				v.position = Vector2(bx + binner - vw - 2.0, y)
				v.size = Vector2(vw + 2.0, vh)
				body_nodes.append(k)
				body_nodes.append(v)
				y += rh + 8.0
			"perk", "start":
				if pi >= perks.size():
					continue
				if art_on and not perks_below_art:
					y = maxf(y, art_bottom) + 6.0
					perks_below_art = true
				var pr: Dictionary = perks[pi]
				pi += 1
				for key in ["marker", "tier", "name", "branch", "tag"]:
					(pr[key] as CanvasItem).visible = true
				var mk: Label = pr["marker"]
				var nm: Label = pr["name"]
				mk.text = tr("HUD_LADDER_MARKER") if bool(r["cursor"]) else ""
				var mark_w: float = maxf(16.0, _kit.natural_width(mk, tr("HUD_LADDER_MARKER")) + 2.0)
				var is_perk: bool = str(r["kind"]) == "perk"
				var tr_l: Label = pr["tier"]
				var br: Label = pr["branch"]
				var tg: Label = pr["tag"]
				tr_l.text = str(r.get("tier", ""))
				br.text = str(r.get("branch", ""))
				tg.text = str(r.get("tag", ""))
				# A policy row drops the tier column: ROOT / FORK says the same, and the 27-character
				# names need the room at 130% in the pseudo locale.
				var has_tier: bool = is_perk and str(r.get("tier", "")) != ""
				var w_tier: float = maxf(_kit.natural_width(tr_l, tr("HUD_PERK_TIER") % 9), _kit.natural_width(tr_l, tr_l.text)) + 8.0 if has_tier else 0.0
				var w_tag: float = maxf(maxf(0.0 if r.has("branch_share") else _kit.natural_width(tg, tr("PERK_LOCKED") % 999), _kit.natural_width(tg, tg.text)), 80.0) if is_perk else 0.0
				var w_branch: float = minf(_kit.natural_width(br, br.text) + 8.0, inner * float(r.get("branch_share", 0.3))) if is_perk else 0.0
				var x: float = x0 + 4.0 + mark_w + 8.0
				var tx: float = x
				x += w_tier + (8.0 if has_tier else 0.0)
				var name_w: float = inner - (x - x0) - w_tag - w_branch - 24.0 if is_perk else inner - (x - x0)
				var name_text: String = str(r["name"]) if is_perk else str(r["text"])
				_kit.fit_text(nm, name_text, name_w)
				var nm_h: float = HudKit.wrapped_height(nm, name_text, name_w) if nm.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(nm)
				var br_h: float = 0.0
				# The branch is fitted into its column (narrower type before it would wrap), so a long
				# branch name in the pseudo locale cannot run past the column into the tag.
				if is_perk:
					_kit.fit_text(br, br.text, w_branch)
					br_h = HudKit.wrapped_height(br, br.text, w_branch) if br.autowrap_mode != TextServer.AUTOWRAP_OFF else HudKit.line_height(br)
				var tg_h: float = HudKit.line_height(tg)
				var rh: float = maxf(30.0, maxf(maxf(nm_h, br_h), tg_h) + 8.0)
				mk.position = Vector2(x0 + 4.0, y)
				mk.size = Vector2(mark_w, rh)
				tr_l.position = Vector2(tx, y + (rh - HudKit.line_height(tr_l)) * 0.5)
				tr_l.size = Vector2(w_tier, HudKit.line_height(tr_l))
				nm.position = Vector2(x, y + (rh - nm_h) * 0.5)
				nm.size = Vector2(name_w, nm_h)
				br.position = Vector2(x0 + inner - w_tag - w_branch - 12.0, y + (rh - br_h) * 0.5)
				br.size = Vector2(w_branch, br_h)
				tg.position = Vector2(x0 + inner - w_tag - 4.0, y + (rh - tg_h) * 0.5)
				tg.size = Vector2(w_tag, tg_h)
				for key in ["tier", "branch", "tag"]:
					(pr[key] as CanvasItem).visible = is_perk
				for key in ["marker", "tier", "name", "branch", "tag"]:
					body_nodes.append(pr[key])
				# A dimmed row (a policy an owned one forecloses) reads as unavailable; the pooled
				# labels take their own colours back on any other row.
				var dim_row: bool = bool(r.get("dim", false))
				nm.add_theme_color_override("font_color", HudTheme.BONE_DIM if dim_row else HUD_TEXT_COLOR)
				tg.add_theme_color_override("font_color", HudTheme.BONE_DIM if dim_row else HUD_TEXT_COLOR)
				mk.add_theme_color_override("font_color", HUD_TEXT_COLOR)
				var row_r := Rect2(x0, y, inner, rh)
				if not dim_row:
					res_row_rects[perk_row_num] = row_r
				perk_row_num += 1
				if bool(r["cursor"]):
					cursor_rect = row_r
				y += rh + 4.0
	for i in range(ti, texts.size()):
		(texts[i] as CanvasItem).visible = false
	for i in range(ki, kvs.size()):
		(kvs[i]["key"] as CanvasItem).visible = false
		(kvs[i]["value"] as CanvasItem).visible = false
	for i in range(pi, perks.size()):
		for key in ["marker", "tier", "name", "branch", "tag"]:
			(perks[i][key] as CanvasItem).visible = false
	y = maxf(y, art_bottom) + 6.0
	var h_total: float = layout_footer(res, w, y, model["actions"])
	var foot_h: float = h_total - y
	var cursor_key: Array = [loop.perk_cursor, loop.hearing_cursor, loop.policy_cursor, loop.sovereign_cursor, loop.crisis_cursor, loop.salvage_cursor, loop.piracy_cursor]
	var cursor_moved: bool = cursor_key != _res_last_cursor_key
	_res_last_cursor_key = cursor_key
	if h_total > RESOLUTION_MAX_HEIGHT:
		res_max_scroll = h_total - RESOLUTION_MAX_HEIGHT
		h_total = RESOLUTION_MAX_HEIGHT
		var foot_y: float = h_total - foot_h
		if cursor_moved and cursor_rect.size != Vector2.ZERO:
			if cursor_rect.position.y - res_scroll < band_bottom:
				res_scroll = cursor_rect.position.y - band_bottom
			elif cursor_rect.end.y - res_scroll > foot_y:
				res_scroll = cursor_rect.end.y - foot_y
		res_scroll = clampf(res_scroll, 0.0, res_max_scroll)
		layout_footer(res, w, foot_y, model["actions"])
		if art_on:
			art_plate.position.y -= res_scroll
			art_shadow.position.y -= res_scroll
			art_plate.visible = art_plate.position.y >= band_bottom - 2.0 and art_plate.position.y + art_plate.size.y <= foot_y + 2.0
			art_shadow.visible = art_plate.visible
		for bn in body_nodes:
			var ctrl := bn as Control
			ctrl.position.y -= res_scroll
			if ctrl.visible and (ctrl.position.y < band_bottom - 2.0 or ctrl.position.y + ctrl.size.y > foot_y + 2.0):
				ctrl.visible = false
		if cursor_rect.size != Vector2.ZERO:
			cursor_rect.position.y -= res_scroll
			if cursor_rect.position.y < band_bottom - 2.0 or cursor_rect.position.y + cursor_rect.size.y > foot_y + 2.0:
				cursor_rect = Rect2()
		var shifted_rects: Dictionary = {}
		for rk in res_row_rects:
			var rr: Rect2 = res_row_rects[rk]
			rr.position.y -= res_scroll
			if rr.position.y >= band_bottom - 2.0 and rr.end.y <= foot_y + 2.0:
				shifted_rects[rk] = rr
		res_row_rects = shifted_rects
	else:
		res_max_scroll = 0.0
		res_scroll = 0.0
	_sig["resolution"] = hash([model, res_scroll, Loc.current(), Palette.current(), InputRemap.active_mode])
	res_action_rects.clear()
	var act_hosts: Array = res["actions"]
	var actions_list: Array = model["actions"]
	for i in mini(act_hosts.size(), actions_list.size()):
		var host: Control = act_hosts[i]
		if not host.visible:
			continue
		var act_id: String = action_for_pad_glyph(str(actions_list[i][0]))
		if act_id != "":
			res_action_rects.append({"rect": Rect2(host.position, host.size).grow(6.0), "action": act_id})
	resolution_modal.size = Vector2(w, h_total)
	res_base_pos = Vector2(rect.position.x, maxf(72.0, 64.0 + (736.0 - h_total) * 0.5))
	if apply_modal_drop(resolution_modal, res_base_pos, _res_drop_born, ui_time, motion_on, reduced_motion):
		_res_drop_born = -1.0
	res["cursor_rect"] = cursor_rect
	var perks_on: bool = (loop.overlay_state == M0Loop.OVERLAY_COLLAPSED and (loop.collapse_phase == M0Loop.PHASE_PERKS or loop.collapse_phase == M0Loop.PHASE_HEARING)) or loop.overlay_state == M0Loop.OVERLAY_POLICY or loop.overlay_state == M0Loop.OVERLAY_SOVEREIGN_DECREE or loop.overlay_state == M0Loop.OVERLAY_SALVAGE or loop.overlay_state == M0Loop.OVERLAY_PIRACY or (loop.overlay_state == M0Loop.OVERLAY_CRISIS and not loop.current_crisis_dilemma().is_empty())
	resolution_focus_bar.visible = perks_on and cursor_rect.size != Vector2.ZERO
	if resolution_focus_bar.visible and resolution_focus_bar.size != cursor_rect.size:
		HudTheme.place_focus_bar(resolution_focus_bar, cursor_rect)


func refresh_sleep(loop: M0Loop, controller: RunController) -> void:
	sleep_modal.visible = loop.sleep_pause_active and controller.sim_clock.paused
	if not sleep_modal.visible:
		sleep_label.text = ""
		_sig.erase("sleep")
		return
	var resume_line: String = (tr("SLEEP_PRESS_START_KB") % InputRemap.prompt_label(M0Loop.ACT_PAUSE)) if InputRemap.active_mode == InputRemap.InputMode.KEYBOARD_MOUSE else tr("SLEEP_PRESS_START")
	var text: String = "%s\n%s" % [tr("SLEEP_NOTICE"), resume_line]
	if not _changed("sleep", [text, Loc.current(), InputRemap.active_mode]):
		return
	sleep_label.text = text
	var w: float = HudLayout.BANNER_RECT.size.x - 40.0
	var h: float = HudKit.wrapped_height(sleep_label, text, w)
	sleep_label.position = Vector2(20.0, 16.0)
	sleep_label.size = Vector2(w, h)
	sleep_modal.size = Vector2(HudLayout.BANNER_RECT.size.x, h + 32.0)


func refresh_settings(settings_menu: SettingsMenu, settings: AccessibilitySettings, ui_time: float, motion_on: bool, reduced_motion: bool) -> void:
	settings_modal.visible = settings_menu.is_open
	if not settings_modal.visible:
		_settings_was_visible = false
		_settings_drop_born = -1.0
		_sig.erase("settings_modal")
		return
	if not _settings_was_visible:
		_settings_was_visible = true
		_settings_drop_born = ui_time if motion_on else -1.0
	if not _changed("settings_modal", [settings_menu.cursor, settings_menu.listening_action, settings_menu.message, settings.to_dict(), Loc.current(), InputRemap.active_mode]):
		if apply_modal_drop(settings_modal, _settings_base_pos, _settings_drop_born, ui_time, motion_on, reduced_motion):
			_settings_drop_born = -1.0
		return
	# The modal is as tall as its cards need (never shorter than the 460 px design), so
	# larger text grows it instead of clipping the rows.
	var w: float = SETTINGS_MODAL_W
	settings_view.size = Vector2(w, settings_view.size.y)
	var h_total: float = maxf(HudLayout.MODAL_WIDE_RECT.size.y + 60.0, settings_view.required_height())
	settings_view.size = Vector2(w, h_total)
	settings_modal.size = Vector2(w, h_total)
	_settings_base_pos = Vector2((HudLayout.VIEWPORT.x - w) * 0.5, maxf(72.0, 64.0 + (736.0 - h_total) * 0.5))
	if apply_modal_drop(settings_modal, _settings_base_pos, _settings_drop_born, ui_time, motion_on, reduced_motion):
		_settings_drop_born = -1.0
	settings_view.refresh()
