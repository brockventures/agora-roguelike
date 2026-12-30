extends RefCounted
## Localization pipeline (#40): the CSV is the single source of UI text, every key
## the code asks for exists, data-file text is covered by derived keys, and the
## language selector hot-swaps the live HUD.

const CSV_PATH := "res://localization/agora_strings.csv"
const SCAN_DIRS := ["res://ui", "res://scenes", "res://core"]
## Literal keys the scan recognises (the prefixes the code base uses for tr keys).
## Sound ids (ORDER_FILL, TICKER_BLIP) share prefixes with text keys; they are not UI text.
const NOT_TEXT_FILES := ["tactile_audio.gd", "tactile_audio_synth.gd"]
const KEY_PREFIXES := "HUD|HL|REJ|SIDE|BOARD|CH11|CRISIS|SUM|PERKS?|SLEEP|SET|TICKER|FLEET|ORDER|LANG|MAKER|POLICY|UPG|CONTRACT|SALVAGE|PIRACY"


static func csv_rows() -> Dictionary:
	var f := FileAccess.open(CSV_PATH, FileAccess.READ)
	var rows: Dictionary = {}
	if f == null:
		return rows
	f.get_csv_line()  # header
	while not f.eof_reached():
		var r: PackedStringArray = f.get_csv_line()
		if r.size() >= 2 and r[0] != "":
			rows[r[0]] = r[1]
	return rows


static func script_paths() -> Array:
	var out: Array = []
	for d in SCAN_DIRS:
		var dir := DirAccess.open(d)
		if dir == null:
			continue
		for f in dir.get_files():
			if f.ends_with(".gd") and not NOT_TEXT_FILES.has(f):
				out.append(d.path_join(f))
	return out


func test_csv_header_and_uniqueness() -> String:
	var f := FileAccess.open(CSV_PATH, FileAccess.READ)
	if f == null:
		return "missing %s" % CSV_PATH
	var head: PackedStringArray = f.get_csv_line()
	if head.size() < 2 or head[0] != "keys" or head[1] != "en":
		return "header must start keys,en: %s" % str(head)
	var seen: Dictionary = {}
	while not f.eof_reached():
		var r: PackedStringArray = f.get_csv_line()
		if r.size() == 1 and r[0] == "":
			continue
		if r.size() != head.size():
			return "row has %d columns, header %d: %s" % [r.size(), head.size(), str(r)]
		if seen.has(r[0]):
			return "duplicate key %s" % r[0]
		if r[1] == "":
			return "empty English for %s" % r[0]
		seen[r[0]] = true
	if seen.size() < 100:
		return "suspiciously few strings: %d" % seen.size()
	return "ok"


func test_project_registers_the_translation_and_pseudo_settings() -> String:
	var t: PackedStringArray = ProjectSettings.get_setting("internationalization/locale/translations")
	if not t.has("res://localization/agora_strings.en.translation"):
		return "translation not registered: %s" % str(t)
	if absf(float(ProjectSettings.get_setting("internationalization/pseudolocalization/expansion_ratio")) - 0.3) > 0.001:
		return "pseudo expansion ratio should be 0.3"
	if str(ProjectSettings.get_setting("internationalization/pseudolocalization/prefix")) != "[":
		return "pseudo brackets missing"
	if str(ProjectSettings.get_setting("internationalization/locale/fallback")) != "en":
		return "fallback locale must be en"
	return "ok"


func test_every_key_in_code_exists_in_the_csv() -> String:
	var rows := csv_rows()
	var lit := RegEx.create_from_string("\"((?:%s)_[A-Z0-9_]*[A-Z0-9])\"" % KEY_PREFIXES)
	var missing: Array = []
	var used := 0
	for path in script_paths():
		var src: String = FileAccess.get_file_as_string(path)
		for m in lit.search_all(src):
			used += 1
			if not rows.has(m.get_string(1)):
				missing.append("%s: %s" % [path, m.get_string(1)])
	if used < 80:
		return "key scan found only %d literals; the regex is stale" % used
	return "ok" if missing.is_empty() else "keys used in code but absent from the CSV: %s" % str(missing)


func test_every_csv_key_is_reachable() -> String:
	# A key nobody asks for is dead weight for translators: it must be used
	# literally, or belong to a derived family (data-file ids, enum names).
	var rows := csv_rows()
	var corpus: String = ""
	for path in script_paths():
		corpus += FileAccess.get_file_as_string(path)
	# The tutorial's beat copy is named in its data table, not in a script.
	corpus += FileAccess.get_file_as_string("res://data/onboarding.json")
	# A corporate policy's name and card line are named by its node in policies.json (#160).
	corpus += FileAccess.get_file_as_string("res://data/policies.json")
	# Ship upgrade and delivery contract keys are named in their data tables (#232).
	corpus += FileAccess.get_file_as_string("res://data/upgrades.json")
	corpus += FileAccess.get_file_as_string("res://data/contracts.json")
	var derived := ["STATION_", "COMMODITY_", "STAGE_", "TAB_", "CAT_", "CRISIS_TIER_", "PERK_BRANCH_", "POLICY_BRANCH_", "MAKER_", "MAKERTAG_", "LANG_", "SET_ACT_", "SET_PALETTE_", "LANE_", "COMM_NAME_", "COMM_PORTFOLIO_", "COMM_DESC_", "FLEET_DEBT_"]
	var dead: Array = []
	for k in rows:
		var fam := false
		for p in derived:
			fam = fam or str(k).begins_with(p)
		if str(k).begins_with("CRISIS_") and (str(k).ends_with("_NAME") or str(k).ends_with("_HEADLINE")):
			fam = true
		if str(k).begins_with("PERK_") and (str(k).ends_with("_NAME") or str(k).ends_with("_DESC")):
			fam = true
		if str(k).begins_with("RESCUE_PHASE_") and str(k).ends_with("_NAME"):
			fam = true
		if ["ORDER_BUY", "ORDER_SELL"].has(k):
			fam = true
		if not fam and not corpus.contains("\"%s\"" % k):
			dead.append(k)
	return "ok" if dead.is_empty() else "CSV keys no code uses: %s" % str(dead)


func test_data_files_have_derived_keys_and_english_matches() -> String:
	var rows := csv_rows()
	var cr: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/crises.json"))
	var pk: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/parachutes.json"))
	var problems: Array = []
	var want := func(key: String, english: String) -> void:
		if not rows.has(key):
			problems.append("missing %s" % key)
		elif rows[key] != english:
			problems.append("%s is '%s' but the data file says '%s'" % [key, rows[key], english])
	for t in cr["tiers"]:
		want.call("CRISIS_TIER_" + Loc.slug(t), str(cr["tiers"][t]["label"]))
	for c in cr["crises"]:
		want.call("CRISIS_%s_NAME" % Loc.slug(c["id"]), str(c["name"]))
		want.call("CRISIS_%s_HEADLINE" % Loc.slug(c["id"]), str(c["headline"]))
	for p in pk["perks"]:
		want.call("PERK_%s_NAME" % Loc.slug(p["id"]), str(p["name"]))
		want.call("PERK_%s_DESC" % Loc.slug(p["id"]), str(p["description"]))
		want.call("PERK_BRANCH_" + Loc.slug(p["branch"]), str(p["branch"]))
	var upg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/upgrades.json"))
	for u in upg["upgrades"]:
		want.call(str(u["name_key"]), str(u["name"]))
		want.call(str(u["desc_key"]), str(u["desc"]))
		var t_names: Array = u.get("tier_names", [])
		var t_keys: Array = u.get("tier_name_keys", [])
		for i in mini(t_names.size(), t_keys.size()):
			want.call(str(t_keys[i]), str(t_names[i]))
	var ctr: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/contracts.json"))
	for ct in ctr["contracts"]:
		want.call(str(ct["name_key"]), str(ct["name"]))
		want.call(str(ct["desc_key"]), str(ct["desc"]))
	# #160: every corporate policy names a CSV row for its title and its card line, and every
	# branch has a label row.
	var pol: Parachutes = Parachutes.load_policies()
	for id in pol.perks:
		var node: Dictionary = pol.perks[id]
		for k in ["name_key", "desc_key"]:
			if str(node[k]) == "" or not rows.has(str(node[k])):
				problems.append("policy %s: no CSV row for %s '%s'" % [id, k, node[k]])
		if not rows.has("POLICY_BRANCH_" + Loc.slug(str(node["branch"]))):
			problems.append("policy branch %s has no POLICY_BRANCH_ row" % node["branch"])
	for st in StationMarket.STATION_NAMES:
		want.call("STATION_" + Loc.slug(st), str(StationMarket.STATION_NAMES[st]))
	for c in Transit.COMMODITIES:
		want.call("COMMODITY_" + Loc.slug(c), c)
	want.call("MAKER_" + Loc.slug(StationMarket.MAKER_ID), StationMarket.MAKER_NAME)
	# Epic 3: every baron in barons.json has a maker name (its name, upper-cased) and a short ladder tag.
	for bd in Barons.load_data().get("barons", []):
		want.call("MAKER_" + Loc.slug(str(bd["id"])), str(bd["name"]).to_upper())
		if not rows.has("MAKERTAG_" + Loc.slug(str(bd["id"]))):
			problems.append("missing MAKERTAG_" + Loc.slug(str(bd["id"])))
	# #32: every Rescue Project phase has a name row.
	for ph in RescueProject.load_data().get("phases", []):
		want.call("RESCUE_PHASE_%s_NAME" % Loc.slug(str(ph["id"])), str(ph["name"]))
	# #139: every smuggle lane has a display name row.
	var sl: Dictionary = Corridors.data().get("smuggle_lanes", {})
	for lid in sl:
		want.call("LANE_%s_NAME" % str(lid).to_upper(), str(sl[lid]["name"]))
	for i in M0Loop.TAB_NAMES.size():
		want.call("TAB_" + Loc.slug(M0Loop.TAB_NAMES[i]), M0Loop.TAB_NAMES[i])
	for s in ["NORMAL", "UNSTABLE", "CRITICAL", "IMMINENT", "COLLAPSED"]:
		want.call("STAGE_" + s, s)
	return "ok" if problems.is_empty() else str(problems)


func test_english_is_the_default_and_unknown_locales_fall_back() -> String:
	Loc.set_locale(Loc.LOCALE_EN)
	if Loc.t("HUD_TITLE") != "SHORT THE SUN" or tr_test("HUD_PAUSED") != "PAUSED":
		return "English strings not resolved"
	TranslationServer.set_locale("de")
	var fell_back: bool = Loc.t("HUD_TITLE") == "SHORT THE SUN"
	TranslationServer.set_locale("en")
	if not fell_back:
		return "a locale without a column must fall back to English"
	if Loc.data_text("NO_SUCH_KEY", "fallback text") != "fallback text":
		return "data_text must return the data file's English for an unknown key"
	if Loc.set_locale("xx") or Loc.current() != Loc.LOCALE_EN:
		return "unknown locale accepted"
	return "ok"


func tr_test(key: String) -> String:
	return tr(key)


func test_pseudo_locale_expands_and_brackets_and_keeps_placeholders() -> String:
	Loc.set_locale(Loc.LOCALE_PSEUDO)
	var s: String = Loc.t("HUD_CHIP_DOOMSDAY")
	var en_len: int = "DOOMSDAY · %s".length()
	var ok_form: bool = s.begins_with("[") and s.ends_with("]") and s.length() >= int(en_len * 1.3)
	var formatted: String = s % "NORMAL"
	Loc.set_locale(Loc.LOCALE_EN)
	if not ok_form:
		return "pseudo string not bracketed/expanded: %s" % s
	if not formatted.contains("NORMAL"):
		return "placeholders broke under pseudo: %s" % formatted
	return "ok"


func test_agora_pseudo_env_enables_the_pseudo_locale() -> String:
	var prev_pseudo: String = OS.get_environment(Loc.PSEUDO_ENV)
	var prev_loc: String = OS.get_environment(Loc.LOCALE_ENV)
	OS.unset_environment(Loc.PSEUDO_ENV)
	OS.unset_environment(Loc.LOCALE_ENV)
	var unpinned: bool = not Loc.is_locale_pinned_by_env()
	OS.set_environment(Loc.PSEUDO_ENV, "1")
	var pinned_pseudo: bool = Loc.is_locale_pinned_by_env()
	Loc.apply_env()
	var on: bool = Loc.current() == Loc.LOCALE_PSEUDO and TranslationServer.pseudolocalization_enabled
	OS.unset_environment(Loc.PSEUDO_ENV)
	OS.set_environment(Loc.LOCALE_ENV, "en")
	var pinned_locale: bool = Loc.is_locale_pinned_by_env()
	OS.unset_environment(Loc.LOCALE_ENV)
	if prev_pseudo != "":
		OS.set_environment(Loc.PSEUDO_ENV, prev_pseudo)
	if prev_loc != "":
		OS.set_environment(Loc.LOCALE_ENV, prev_loc)
	Loc.set_locale(Loc.LOCALE_EN)
	if not unpinned or not pinned_pseudo or not pinned_locale:
		return "Loc.is_locale_pinned_by_env mismatch: unpinned=%s pseudo=%s locale=%s" % [str(unpinned), str(pinned_pseudo), str(pinned_locale)]
	return "ok" if on and not TranslationServer.pseudolocalization_enabled else "AGORA_PSEUDO=1 did not switch to pseudo"


func _scene() -> Node:
	var scene = load("res://scenes/main.tscn").instantiate()
	scene.initialize_systems(RunController.new(null, 84))
	scene._resolve_child_nodes()
	scene._build_readouts()
	return scene


## The first ticker line as "CATEGORY: body" (the category is a chip, the body a scrolling label).
func _ticker0(scene: Node) -> String:
	return "%s: %s" % [(scene.ticker_chips[0].get_meta("text") as Label).text, scene.ticker_labels[0].text]


func test_language_action_hot_swaps_the_hud() -> String:
	Loc.set_locale(Loc.LOCALE_EN)
	var scene := _scene()
	var lp: M0Loop = scene.loop
	lp.set_tab(M0Loop.Tab.MARKET)
	scene.hud.post_transit_event("arrived", "earth", "mars", "ORE", 5)
	scene._refresh_readouts()
	var en_header: String = scene.panel_text(scene.header_panel)
	var en_hint: String = scene.panel_text(scene.ticket_panel)
	var en_side: String = scene.panel_text(scene.sidebar_panel)
	var en_board: String = scene.panel_text(scene.market_modal)
	var en_ticker: String = _ticker0(scene)
	var err: String = ""
	if not en_header.begins_with("SHORT THE SUN") or not en_ticker.begins_with("TRANSIT: FLEET ARRIVAL: 5 ORE docked at ARCADIA FOUNDRIES"):
		err = "English baseline wrong: %s | %s" % [en_header, en_ticker]
	if Loc.CHOICES.has(Loc.LOCALE_PSEUDO) or Loc.CHOICES != [Loc.LOCALE_EN]:
		err = "release Loc.CHOICES must exclude pseudo: %s" % str(Loc.CHOICES)
	if err == "" and (not lp.dispatch_action(M0Loop.ACT_LOCALE) or Loc.current() != Loc.LOCALE_EN):
		err = "language action should stay on release locale en"
	if err == "" and not Loc.set_locale(Loc.LOCALE_PSEUDO):
		err = "QA pseudo locale could not be set directly"
	if err == "":
		scene._refresh_readouts()
		if Loc.current() != Loc.LOCALE_PSEUDO:
			err = "set_locale did not select the pseudo locale"
		elif scene.panel_text(scene.header_panel) == en_header or scene.panel_text(scene.ticket_panel) == en_hint or scene.panel_text(scene.sidebar_panel) == en_side or scene.panel_text(scene.market_modal) == en_board:
			err = "a readout did not change on swap"
		elif _ticker0(scene) == en_ticker:
			err = "a headline already on the ticker did not re-render on swap"
		elif scene.panel_text(scene.header_panel).contains("[[["):
			err = "header translated twice: %s" % scene.panel_text(scene.header_panel)
	if err == "":
		Loc.set_locale(Loc.LOCALE_EN)
		scene._refresh_readouts()
		if scene.panel_text(scene.header_panel) != en_header or scene.panel_text(scene.ticket_panel) != en_hint or _ticker0(scene) != en_ticker or scene.panel_text(scene.sidebar_panel) != en_side:
			err = "swapping back did not restore English"
	var all_off: bool = true
	for l in scene.text_labels():
		all_off = all_off and l.auto_translate_mode == Node.AUTO_TRANSLATE_MODE_DISABLED
	scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	if err != "":
		return err
	return "ok" if all_off else "a HUD label still auto-translates (would double-translate)"


func test_language_action_works_under_every_overlay() -> String:
	Loc.set_locale(Loc.LOCALE_EN)
	var rc := RunController.new(null, 9)
	var lp := M0Loop.new(OrbitalHUD.new(rc))
	var results: Array = []
	for state in [M0Loop.OVERLAY_NONE, M0Loop.OVERLAY_CHAPTER_11, M0Loop.OVERLAY_COLLAPSED, M0Loop.OVERLAY_CRISIS]:
		lp.overlay_state = state
		results.append(lp.dispatch_action(M0Loop.ACT_LOCALE))
	Loc.set_locale(Loc.LOCALE_EN)
	return "ok" if not results.has(false) else "language action refused in some state: %s" % str(results)


func test_derived_text_follows_the_locale() -> String:
	Loc.set_locale(Loc.LOCALE_PSEUDO)
	var st: String = Loc.station("mars")
	var tag: String = GamepadFocus.rejection_message("INSUFFICIENT_CR")
	var crisis_name: String = Loc.crisis_name({"id": "localized_shortage", "name": "Localized Shortage"})
	Loc.set_locale(Loc.LOCALE_EN)
	if st == "Arcadia Foundries" or tag == "Not enough CR" or crisis_name == "Localized Shortage":
		return "derived text did not change under pseudo: %s / %s / %s" % [st, tag, crisis_name]
	return "ok"


## #160: a policy's `_DESC` takes exactly the numbers its node's effects give it (one per effect,
## computed by Loc.policy_args), so the copy can never disagree with policies.json or fail to
## format. Checked in English and under pseudo-localization.
func test_every_policy_desc_takes_the_arguments_its_effects_give() -> String:
	var rows := csv_rows()
	var pol: Parachutes = Parachutes.load_policies()
	var bad: Array = []
	var holes := RegEx.create_from_string("%[sd]")
	for id in pol.perks:
		var node: Dictionary = pol.perks[id]
		var tpl: String = str(rows.get(str(node["desc_key"]), ""))
		var want: int = holes.search_all(tpl.replace("%%", "")).size()
		var args: Array = Loc.policy_args(node)
		if want != args.size():
			bad.append("%s: the line takes %d numbers, its effects give %d" % [id, want, args.size()])
		for locale in [Loc.LOCALE_EN, Loc.LOCALE_PSEUDO]:
			Loc.set_locale(locale)
			var line: String = Loc.policy_desc(node)
			if line == "" or line.contains("%d") or line.contains("%s"):
				bad.append("%s (%s): unformatted line '%s'" % [id, locale, line])
	Loc.set_locale(Loc.LOCALE_EN)
	return "ok" if bad.is_empty() else str(bad)


## The numbers in the copy are the numbers in the data: spot-check the arithmetic behind each op.
func test_policy_numbers_are_computed_from_the_effects() -> String:
	var pol: Parachutes = Parachutes.load_policies()
	var want := {
		"supply_chain": "15", "risk_transfer": "30", "corridor_access": "50 / 50", "cost_containment": "10",
		"covenant_relief": "0.50", "wind_down": "15", "training_module": "2", "prepack_reorg": "3,000",
		"exit_package": "25", "synergy_review": "20", "lbo_framework": "40", "rollup_mandate": "30"}
	for id in want:
		var got: Array = []
		for a in Loc.policy_args(pol.perks[id]):
			got.append(str(a))
		if " / ".join(PackedStringArray(got)) != want[id]:
			return "%s: numbers %s, wanted %s" % [id, str(got), want[id]]
	# Changing the data changes the copy: a node with a different value gives a different number.
	var node: Dictionary = (pol.perks["supply_chain"] as Dictionary).duplicate(true)
	node["effects"][0]["value"] = 2500
	if str(Loc.policy_args(node)[0]) != "25":
		return "copy did not follow the data"
	# Grace is rounds of the live round length.
	if Loc.policy_args(pol.perks["training_module"], 30)[0] != 60:
		return "grace did not follow the round length"
	return "ok"


func test_hearing_and_dilemma_copy_present() -> String:
	var rows := csv_rows()
	if rows.has("COMM_ACT_PARACHUTES"):
		return "COMM_ACT_PARACHUTES should be removed in favor of PERK_START"
	if str(rows.get("COMM_TAG_LOCKED", "")) != "NEED %d SKELETON":
		return "COMM_TAG_LOCKED should be 'NEED %%d SKELETON', got '%s'" % str(rows.get("COMM_TAG_LOCKED", ""))
	for k in ["CRISIS_QUEUE_HINT", "CRISIS_ACT_RELIEVE", "CRISIS_RELIEVE_COST", "CRISIS_RELIEVE_REWARD", "CRISIS_ACT_PROFITEER", "CRISIS_PROFITEER_BRANCH", "SUM_SOV_BUYOUT_EYEBROW", "SUM_SOV_BUYOUT_TITLE"]:
		if not rows.has(k):
			return "missing CSV key %s" % k
	var want_exact: Dictionary = {
		"HUD_TITLE": "SHORT THE SUN",
		"DEMO_WISHLIST_PROMPT": "Wishlist Short the Sun on Steam to unlock the full 120-round campaign and Sol Rescue.",
		"BOARD_BASE": "BASE %.1f",
		"HUD_TICKET_TOTAL": "TOTAL",
		"HUD_TICKET_TOTAL_VALUE": "%s CR",
		"HL_STAGE": "SOL EMERGENCY: Stage escalated to %s",
		"ONB_PERKS_1": "Severance buys permanent perks. The cheapest costs %d.",
		"HL_SOVEREIGN_DEBT_CHOKED": "DECREE WITHDRAWN: Sol Treasury buckles under your corporate debt.",
	}
	for k in want_exact:
		if str(rows.get(k, "")) != str(want_exact[k]):
			return "%s mismatch: got '%s', want '%s'" % [k, str(rows.get(k, "")), str(want_exact[k])]
	return "ok"


func test_no_missing_archivo_triangle_glyphs() -> String:
	var bad_glyphs: Array[String] = ["◂", "▸", "▴", "▾"]
	var hits: Array[String] = []
	for path in [CSV_PATH, "res://ui/fleet_panel_view.gd", "res://scenes/main.gd"]:
		var txt: String = FileAccess.get_file_as_string(path)
		for g in bad_glyphs:
			if txt.contains(g):
				hits.append("%s contains %s" % [path, g])
	Loc.set_locale(Loc.LOCALE_EN)
	var rx_names: Array = InputRemap.AXIS_NAMES.get(JOY_AXIS_RIGHT_X, [])
	if rx_names.size() != 2 or not str(rx_names[0]).begins_with("R-Stick") or not str(rx_names[1]).begins_with("R-Stick"):
		hits.append("expected horizontal JOY_AXIS_RIGHT_X axis names, got %s" % str(rx_names))
	var expected := {
		"HUD_LADDER_HINT": "‹ R-STICK ›",
		"HUD_LADDER_MARKER": "›",
		"HUD_LADDER_MORE_ASKS": "↑ %d",
		"HUD_LADDER_MORE_BIDS": "↓ %d",
		"HUD_TICKET_STATION": "‹ %s ›",
		"HUD_TICKET_QTY_VALUE": "‹ %d ›",
		"BOARD_STICK": "‹ R-STICK ›",
		"FLEET_NAV": "D-PAD ↑↓",
	}
	for k in expected:
		var got: String = Loc.t(k)
		if got != str(expected[k]):
			hits.append("compiled %s is '%s', expected '%s'" % [k, got, str(expected[k])])
	return "ok" if hits.is_empty() else str(hits)


func test_project_preserves_legacy_user_dir() -> String:
	if not bool(ProjectSettings.get_setting("application/config/use_custom_user_dir", false)):
		return "application/config/use_custom_user_dir must be true"
	var dir_name: String = str(ProjectSettings.get_setting("application/config/custom_user_dir_name", ""))
	if dir_name != "AGORA Roguelike":
		return "application/config/custom_user_dir_name must be 'AGORA Roguelike', got '%s'" % dir_name
	return "ok"


func test_credit_desk_copy_present() -> String:
	var rows := csv_rows()
	var want_exact: Dictionary = {
		"FLEET_CREDIT_DESK": "CREDIT DESK",
		"FLEET_CREDIT_STATUS": "DEBT %s · LINE %s",
		"FLEET_BTN_BORROW": "BORROW +%s",
		"FLEET_BTN_SERVICE": "PAY -%s",
		"FLEET_CREDIT_HINT": "R3 OR G BORROW · L3 OR F PAY",
		"HL_BORROW_CR": "CREDIT DRAWN: %s CR added to cash and principal debt.",
		"HL_DEBT_SERVICED": "DEBT PAID: %s CR paid toward corporate debt.",
		"HL_CREDIT_DESK_REFUSED": "Credit desk refused: %s",
		"FLEET_DEBT_IN_TRANSIT": "not docked",
		"FLEET_DEBT_RUN_OVER": "run unavailable",
		"FLEET_DEBT_AT_LIMIT": "credit line maxed",
		"FLEET_DEBT_NO_DEBT": "no debt owed",
		"FLEET_DEBT_NO_CR": "not enough CR",
		"FLEET_DEBT_INVALID": "amount must be positive",
		"FLEET_DEBT_WOULD_BANKRUPT": "would leave you insolvent",
		"HUD_PROMPT_FIT": "Fit",
		"HUD_PROMPT_QUEUE_BID": "Queue Bid",
		"HUD_PROMPT_WITHDRAW": "Withdraw",
		"CRISIS_PROFITEER_PRICE": "+%d%% PRICE",
		"CRISIS_PROFITEER_NO_RELIEF": "NO RELIEF",
	}
	Loc.set_locale(Loc.LOCALE_EN)
	for k in want_exact:
		var v: String = str(rows.get(k, ""))
		if v != str(want_exact[k]):
			return "%s mismatch: got '%s', want '%s'" % [k, v, str(want_exact[k])]
		if v.contains("—") or v.contains("/"):
			return "%s contains forbidden em dash or slash: '%s'" % [k, v]
		if Loc.t(k) != v:
			return "compiled translation for %s is '%s', expected '%s'" % [k, Loc.t(k), v]
	return "ok"


func test_salvage_and_would_bankrupt_copy_present() -> String:
	var rows := csv_rows()
	var want_exact: Dictionary = {
		"REJ_WOULD_BANKRUPT": "Purchase would leave you insolvent",
		"SALVAGE_EYEBROW": "SALVAGE ENCOUNTER",
		"SALVAGE_TITLE_FALLBACK": "DERELICT BEACON",
		"SALVAGE_BODY": "Derelict salvage beacon detected near %s (RD %d).",
		"SALVAGE_ACT_RECOVER": "SALVAGE BEACON",
		"SALVAGE_BRANCH_RISK": "RISK / REWARD",
		"SALVAGE_TAG_REWARD": "+CR / CARGO",
		"SALVAGE_ACT_IGNORE": "IGNORE BEACON",
		"SALVAGE_BRANCH_SAFE": "SAFE PASS",
		"SALVAGE_TAG_SAFE": "0 CR",
		"SET_ACT_ACCEPT_CONTRACT": "Accept contract",
		"HL_CONTRACT_REFUSED": "Contract refused: %s",
		"FLEET_DRYDOCK": "DRYDOCK · D-PAD ←→ · A FIT",
		"HUD_UPG_REFUSED": "Drydock upgrade refused: %s",
		"ONB_CHK_1": "Buy MACHINERY at Arcadia Foundries",
		"ONB_CHK_2": "Depart for Agora Station or Kennedy Elevator",
		"CONTRACT_SQUEEZE": "In the last %d rounds, carrying under %d %s lets the baron hike ask prices up to +%d%%.",
		"CONTRACT_PAY": "Pays %s CR a unit, %s CR in all, on delivery.",
		"CONTRACT_PENALTY": "Miss it and %s CR joins your debt.",
		"CRISIS_FX_PRICE_COMPACT": ", price %+.0f%%",
		"SUM_SEV_FILINGS": "FILINGS ×%d @ %d",
		"SUM_SEV_ROUNDS": "FINAL CORP ROUNDS ×%d @ %d",
		"SUM_RESC_COUNT_VALUE": "× %d",
		"CRISIS_FX_BOOK": "%s: depth %+.0f%%, spread %+.0f%%%s",
		"SIDE_BID_HINT": "%s / %s: BID VALUE (PRESS AGAIN)",
		"SIDE_SHARES_HINT": "%s / %s BUYS THE LOT",
		"SIDE_CREDIT_HINT": "%s / %s EXTENDS THE LINE",
		"SIDE_RESCUE_DELIVER": "%s / %s: %s  -%s CR",
	}
	Loc.set_locale(Loc.LOCALE_EN)
	for k in want_exact:
		var v: String = str(rows.get(k, ""))
		if v != str(want_exact[k]):
			return "%s mismatch: got '%s', want '%s'" % [k, v, str(want_exact[k])]
		if Loc.t(k) != v:
			return "compiled translation for %s is '%s', expected '%s'" % [k, Loc.t(k), v]
	return "ok"


func test_rounds_and_skeleton_pluralization_and_copy_cleanup() -> String:
	Loc.set_locale(Loc.LOCALE_EN)
	var checks: Array = []
	if Loc.t("CRISIS_DURATION") % [Loc.rounds_text(1), 5] != "DURATION  1 round (until round 5)":
		checks.append("CRISIS_DURATION singular: '%s'" % (Loc.t("CRISIS_DURATION") % [Loc.rounds_text(1), 5]))
	if Loc.t("CRISIS_DURATION") % [Loc.rounds_text(3), 7] != "DURATION  3 rounds (until round 7)":
		checks.append("CRISIS_DURATION plural: '%s'" % (Loc.t("CRISIS_DURATION") % [Loc.rounds_text(3), 7]))
	var c1: String = Loc.crisis_text({"id": "localized_shortage", "commodity": "ORE", "station": "mars", "rounds": 1})
	var c3: String = Loc.crisis_text({"id": "localized_shortage", "commodity": "ORE", "station": "mars", "rounds": 3})
	if not c1.ends_with("for 1 round") or c1.contains("1 rounds"):
		checks.append("crisis_text singular: '%s'" % c1)
	if not c3.ends_with("for 3 rounds"):
		checks.append("crisis_text plural: '%s'" % c3)
	var fr1: String = Loc.format("HL_RIVAL_FRONTRUN", [Loc.maker_arg("blackwater_lines"), Loc.commodity_arg("ORE"), Loc.station_arg("mars"), 40, Loc.rounds_arg(1)])
	var fr2: String = Loc.format("HL_RIVAL_FRONTRUN", [Loc.maker_arg("blackwater_lines"), Loc.commodity_arg("ORE"), Loc.station_arg("mars"), 40, Loc.rounds_arg(2)])
	if not fr1.ends_with("for 1 round") or not fr2.ends_with("for 2 rounds"):
		checks.append("HL_RIVAL_FRONTRUN singular/plural: '%s' | '%s'" % [fr1, fr2])
	var bt1: String = Loc.format("HL_RIVAL_BOUNTY_TRACED", [Loc.maker_arg("blackwater_lines"), Loc.rounds_arg(1)])
	var bt4: String = Loc.format("HL_RIVAL_BOUNTY_TRACED", [Loc.maker_arg("blackwater_lines"), Loc.rounds_arg(4)])
	if not bt1.ends_with("for 1 round") or not bt4.ends_with("for 4 rounds"):
		checks.append("HL_RIVAL_BOUNTY_TRACED singular/plural: '%s' | '%s'" % [bt1, bt4])
	if Loc.t("COMM_TAG_COST") % 1 != "1 SKELETON" or Loc.t("COMM_TAG_COST_MANY") % 2 != "2 SKELETONS":
		checks.append("COMM_TAG_COST singular/plural mismatch")
	if Loc.t("COMM_TAG_LOCKED") % 1 != "NEED 1 SKELETON" or Loc.t("COMM_TAG_LOCKED_MANY") % 3 != "NEED 3 SKELETONS":
		checks.append("COMM_TAG_LOCKED singular/plural mismatch")
	# Verify CommissionModal picks singular for cost==1 (available and locked) and plural keys format cleanly.
	var p := MetaProfile.new()
	p.skeletons = 1
	var rc := RunController.new(p, 1)
	var lp := M0Loop.new(OrbitalHUD.new(rc))
	var hm1: Dictionary = CommissionModal.hearing_model(lp, rc)
	var saw_one: bool = false
	for row in hm1["rows"]:
		if str(row.get("kind", "")) == "perk" and str(row.get("tag", "")) == "1 SKELETON":
			saw_one = true
	p.skeletons = 0
	var hm0: Dictionary = CommissionModal.hearing_model(lp, rc)
	var saw_need_one: bool = false
	for row in hm0["rows"]:
		if str(row.get("kind", "")) == "perk" and str(row.get("tag", "")) == "NEED 1 SKELETON":
			saw_need_one = true
	if not saw_one:
		checks.append("hearing_model missing singular '1 SKELETON' tag")
	if not saw_need_one:
		checks.append("hearing_model missing singular 'NEED 1 SKELETON' tag")
	if Loc.t("COMM_TAG_COST_MANY") % 0 != "0 SKELETONS" or Loc.t("COMM_TAG_LOCKED_MANY") % 2 != "NEED 2 SKELETONS":
		checks.append("COMM_TAG_*_MANY formatting mismatch")
	# De-AI / unit consistency checks.
	if Loc.t("POLICY_EXIT_PACKAGE") != "Executive Exit Package":
		checks.append("POLICY_EXIT_PACKAGE='%s'" % Loc.t("POLICY_EXIT_PACKAGE"))
	if not Loc.t("PERK_ASSET_PROTECTION_DESC").contains("(+10 percentage points)"):
		checks.append("PERK_ASSET_PROTECTION_DESC='%s'" % Loc.t("PERK_ASSET_PROTECTION_DESC"))
	var haz: String = Loc.format("HL_HAZARD_PLAIN", ["t1", 0, 0])
	if not haz.contains("rounds") or not haz.contains("units"):
		checks.append("HL_HAZARD_PLAIN missing units: '%s'" % haz)
	if not (Loc.t("HUD_TICKET_STOCK_VALUE") % 5).contains("UNITS") or not (Loc.t("HUD_TICKET_HOLD_VALUE") % [2, 8]).contains("UNITS"):
		checks.append("HUD_TICKET unit mismatch: '%s' | '%s'" % [Loc.t("HUD_TICKET_STOCK_VALUE"), Loc.t("HUD_TICKET_HOLD_VALUE")])
	if Loc.t("SET_SCROLL_RANGE") % [1, 7, 19] != "(1-7 / 19)":
		checks.append("SET_SCROLL_RANGE='%s'" % Loc.t("SET_SCROLL_RANGE"))
	# Singular 1-round keys, US Stabilizer spelling, ONB_CONTINUE clarity & percentage copy (#269).
	var cd1: String = Loc.format("HL_CORRIDOR_DELAY_ONE", [Loc.station_arg("luna"), Loc.station_arg("mars"), 1])
	var cd2: String = Loc.format("HL_CORRIDOR_DELAY", [Loc.station_arg("luna"), Loc.station_arg("mars"), 2])
	if not cd1.ends_with("pushed back 1 round") or not cd2.ends_with("pushed back 2 rounds"):
		checks.append("HL_CORRIDOR_DELAY singular/plural: '%s' | '%s'" % [cd1, cd2])
	var ghud := OrbitalHUD.new(rc)
	GalnetFeed.post_corridor_headline(ghud, {"kind": "corridor_hazard", "origin": "luna", "destination": "mars", "delay": 1})
	GalnetFeed.post_corridor_headline(ghud, {"kind": "corridor_hazard", "origin": "luna", "destination": "mars", "delay": 2})
	var gkeys: Array = ghud.ticker.headlines.map(func(h): return str(h.get("key", "")))
	if not gkeys.has("HL_CORRIDOR_DELAY_ONE") or not gkeys.has("HL_CORRIDOR_DELAY"):
		checks.append("GalnetFeed delay keys: %s" % str(gkeys))
	if Loc.t("SOVEREIGN_ROUNDS_ONE") % 1 != "1 ROUND REMAINING" or Loc.t("SOVEREIGN_ROUNDS_LEFT") % 3 != "3 ROUNDS REMAINING":
		checks.append("SOVEREIGN_ROUNDS singular/plural mismatch")
	for rk in ["HL_RESCUE_OPEN", "HL_RESCUE_DELIVER", "HL_RESCUE_PHASE", "HL_RESCUE_FIELD"]:
		var rv: String = Loc.t(rk)
		if rv.contains("Stabiliser") or not rv.contains("Stabilizer"):
			checks.append("%s spelling: '%s'" % [rk, rv])
	if Loc.t("ONB_CONTINUE") != "A: Resume" or Loc.t("ONB_CONTINUE_KB") != "%s: Resume":
		checks.append("ONB_CONTINUE copy: '%s' | '%s'" % [Loc.t("ONB_CONTINUE"), Loc.t("ONB_CONTINUE_KB")])
	var cr_pol: String = Loc.policy_desc(Parachutes.load_policies().perks["covenant_relief"])
	if not cr_pol.contains("0.50%") or cr_pol.to_lower().contains("bps"):
		checks.append("POLICY_COVENANT_RELIEF_DESC: '%s'" % cr_pol)
	var cr_perk: String = Loc.t("PERK_CORRUPT_REGULATOR_DESC")
	if not cr_perk.contains("0.50%") or cr_perk.to_lower().contains("bps"):
		checks.append("PERK_CORRUPT_REGULATOR_DESC: '%s'" % cr_perk)
	return "ok" if checks.is_empty() else "; ".join(PackedStringArray(checks))


func test_hulls_regimes_mandates_wingmen_reasons_and_w29_copy() -> String:
	var rows := csv_rows()
	var problems: Array = []
	var want_exact_csv := func(key: String, english: String) -> void:
		if not rows.has(key):
			problems.append("missing %s" % key)
		elif str(rows[key]) != english:
			problems.append("%s is '%s', expected '%s'" % [key, str(rows[key]), english])
		elif Loc.t(key) != english:
			problems.append("compiled %s is '%s', expected '%s'" % [key, Loc.t(key), english])

	Loc.set_locale(Loc.LOCALE_EN)

	# 1. hulls.json (name_key / desc_key) + pseudo verification
	var hulls_doc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/hulls.json"))
	var hulls_arr: Array = hulls_doc.get("hulls", [])
	if hulls_arr.is_empty():
		problems.append("hulls.json has no hulls")
	for h in hulls_arr:
		var hid: String = str(h.get("id", ""))
		var nk: String = str(h.get("name_key", ""))
		var dk: String = str(h.get("desc_key", ""))
		var want_name: String = str(h.get("name", "")).to_upper()
		var want_desc: String = str(h.get("desc", ""))
		if nk == "" or dk == "":
			problems.append("hull %s missing name_key/desc_key" % hid)
			continue
		want_exact_csv.call(nk, want_name)
		want_exact_csv.call(dk, want_desc)
		if Loc.hull_desc(h) != want_desc:
			problems.append("Loc.hull_desc(%s)='%s', expected '%s'" % [hid, Loc.hull_desc(h), want_desc])
	Loc.set_locale(Loc.LOCALE_PSEUDO)
	for h in hulls_arr:
		if Loc.hull_desc(h) == str(h.get("desc", "")):
			problems.append("Loc.hull_desc(%s) unchanged under pseudo" % str(h.get("id", "")))
	Loc.set_locale(Loc.LOCALE_EN)

	# 2. MACRO_REGIME_SPECS (name_key / desc_key)
	for rid in RunController.MACRO_REGIME_SPECS:
		var spec: Dictionary = RunController.MACRO_REGIME_SPECS[rid]
		want_exact_csv.call(str(spec.get("name_key", "")), str(spec.get("name", "")))
		want_exact_csv.call(str(spec.get("desc_key", "")), str(spec.get("desc", "")))

	# 3. Commission.MANDATES (name_key / desc_key)
	for m in Commission.MANDATES:
		want_exact_csv.call(str(m.get("name_key", "")), str(m.get("name", "")))
		want_exact_csv.call(str(m.get("desc_key", "")), str(m.get("desc", "")))

	# 4. RunController.WINGMAN_MODELS (name_key)
	for wid in RunController.WINGMAN_MODELS:
		var wspec: Dictionary = RunController.WINGMAN_MODELS[wid]
		var wnk: String = str(wspec.get("name_key", ""))
		want_exact_csv.call(wnk, str(wspec.get("name", "")))
		if Loc.wingman_name(str(wid)) != str(wspec.get("name", "")):
			problems.append("Loc.wingman_name(%s)='%s', expected '%s'" % [str(wid), Loc.wingman_name(str(wid)), str(wspec.get("name", ""))])

	# 5. FLEET_REASON_* coverage across Loc.FLEET_REASON_KEYS
	for code in Loc.FLEET_REASON_KEYS:
		var rkey: String = str(Loc.FLEET_REASON_KEYS[code])
		if not rkey.begins_with("FLEET_REASON_"):
			problems.append("reason %s maps to non-FLEET_REASON_ key '%s'" % [str(code), rkey])
		elif not rows.has(rkey) or str(rows[rkey]) == "":
			problems.append("missing/empty CSV row for %s (%s)" % [str(code), rkey])
		elif Loc.t(rkey) != str(rows[rkey]):
			problems.append("compiled %s is '%s', expected '%s'" % [rkey, Loc.t(rkey), str(rows[rkey])])
	Loc.set_locale(Loc.LOCALE_PSEUDO)
	for code in ["IN_TRANSIT", "NO_CR", "NO_FUEL", "LOW_HULL", "WOULD_BANKRUPT"]:
		var rkey: String = Loc.fleet_reason_key(code)
		if Loc.t(rkey) == str(rows.get(rkey, "")):
			problems.append("%s unchanged under pseudo" % rkey)
	Loc.set_locale(Loc.LOCALE_EN)

	# 6. Updated W29 copy & grammar strings
	var copy_checks: Dictionary = {
		"CRISIS_FX_PRICE_COMPACT": ", price %+.0f%%",
		"FLEET_BTN_OVERBURN": "OVERBURN (-%d FUEL OR -%d%% HULL)",
		"SIDE_BARON_PRESSURE": "MARGIN CALL: %s CR / %d%% (%d UNITS)",
		"ONB_TABS_2": "Check bids and asks on the order book.",
		"CONTRACT_SQUEEZE": "In the last %d rounds, carrying under %d %s lets the baron hike ask prices up to +%d%%.",
		"FLEET_UPG_UNLOCK_RD": "Unlocks round %d",
		"FLEET_HULL_MOD_HOLD": "HOLD %d",
		"FLEET_HULL_MOD_TIME": "TIME %+d%%",
		"FLEET_HULL_MOD_FUEL": "FUEL %+d%%",
		"FLEET_HULL_MOD_RAID": "RAID %+d%%",
		"FLEET_HULL_MOD_SALV": "SALV %+d%%",
		"FLEET_HULL_FOOT_FMT": "%s: %s (%s)",
	}
	for k in copy_checks:
		want_exact_csv.call(k, str(copy_checks[k]))

	# 7. FleetPanel surfaces round-locked Drydock unlock text & focused Starting Hull desc/mods
	var scene := _scene()
	var lp: M0Loop = scene.loop
	lp.set_tab(M0Loop.Tab.FLEET)
	lp.upgrade_cursor = 2  # thrusters: unlock_round 10 at round 0
	scene._refresh_readouts()
	var udesc: Label = scene._fleet["u_desc"]
	if not udesc.text.contains("Unlocks round 10"):
		problems.append("FleetUpgDesc missing round-lock clarity: '%s'" % udesc.text)
	lp.hull_select_cursor = 1  # INTERCEPTOR
	scene._refresh_readouts()
	if not udesc.text.contains(str(rows.get("HULL_INTERCEPTOR_DESC", ""))) or not udesc.text.contains("HOLD 70") or not udesc.text.contains("TIME -30%"):
		problems.append("FleetUpgDesc missing focused INTERCEPTOR desc/mods: '%s'" % udesc.text)
	# Pseudo 130% bounds check with hull description active
	Loc.set_locale(Loc.LOCALE_PSEUDO)
	scene.settings.text_scale = 1.3
	scene.apply_text_scale()
	scene._refresh_readouts()
	var fp_rect := Rect2(Vector2.ZERO, scene.fleet_panel.size)
	if not fp_rect.encloses(Rect2(udesc.position, udesc.size)):
		problems.append("FleetUpgDesc escapes FleetPanel under pseudo 130%%: %s vs %s" % [str(Rect2(udesc.position, udesc.size)), str(fp_rect)])
	if scene.fleet_panel.position.y + scene.fleet_panel.size.y > scene.ticker_panel.position.y + 0.5:
		problems.append("FleetPanel overlaps ticker under pseudo 130%% with hull desc")
	scene.free()
	Loc.set_locale(Loc.LOCALE_EN)
	return "ok" if problems.is_empty() else "; ".join(PackedStringArray(problems))


func test_mode_gated_hotkey_hint_pairs_and_settings_binding_hints() -> String:
	var rows := csv_rows()
	var problems: Array[String] = []
	var want_exact: Dictionary = {
		"SET_HINT_BINDING": "D-pad move   A rebind   B or View back",
		"SET_HINT_BINDING_KB": "Arrows move   Enter rebind   Esc back",
		"FLEET_BTN_SHORT_OPEN": "SHORT",
		"FLEET_BTN_SHORT_OPEN_KB": "SHORT (J)",
		"FLEET_BTN_SHORT_COVER": "COVER",
		"FLEET_BTN_SHORT_COVER_KB": "COVER (Z)",
		"FLEET_BTN_HULL_SELECT": "SELECT",
		"FLEET_BTN_HULL_SELECT_KB": "SELECT (B)",
		"FLEET_BTN_HULL_UNLOCK": "UNLOCK %d",
		"FLEET_BTN_HULL_UNLOCK_KB": "UNLOCK %d (Y)",
		"SIDE_SHORT_OPEN": "SHORT %d · PNL %s CR",
		"SIDE_SHORT_OPEN_KB": "SHORT %d · PNL %s CR · Z COVER",
		"SIDE_SHORT_READY": "SHORT %s · MARGIN %s CR",
		"SIDE_SHORT_READY_KB": "SHORT %s (J) · MARGIN %s CR",
		"SIDE_COUNTER_SHORT": "SHORT WINDOW OPEN",
		"SIDE_COUNTER_SHORT_KB": "SHORT WINDOW OPEN (J)",
		"MAP_CARD_ESCORT_ON": "ESCORT ON · -%d CR (-%d%%)",
		"MAP_CARD_ESCORT_ON_KB": "ESCORT ON · -%d CR (-%d%% · V)",
		"MAP_CARD_ESCORT_OFF": "ESCORT OFF · %d CR (-%d%%)",
		"MAP_CARD_ESCORT_OFF_KB": "ESCORT OFF · %d CR (-%d%% · V)",
		"MAP_CARD_INSURE_ON": "INSURE ON · -%d CR (%d%%)",
		"MAP_CARD_INSURE_ON_KB": "INSURE ON · -%d CR (%d%% · I)",
		"MAP_CARD_INSURE_OFF": "INSURE OFF · %d CR (%d%%)",
		"MAP_CARD_INSURE_OFF_KB": "INSURE OFF · %d CR (%d%% · I)",
		"MAP_CARD_INSURE_WAIVED": "INSURE ON · FREE (%d%%)",
		"MAP_CARD_INSURE_WAIVED_KB": "INSURE ON · FREE (%d%% · I)",
		"MAP_TOW_HINT": "Ceres Tow (-%d CR, +%d FUEL)",
		"MAP_TOW_HINT_KB": "U: Ceres Tow (-%d CR, +%d FUEL)",
		"MAP_TRIBUTE_HINT": "Sol Tribute (-%d CR, +%d ticks)",
		"MAP_TRIBUTE_HINT_KB": "T: Sol Tribute (-%d CR, +%d ticks)",
		"MAP_OVERBURN_HINT": "Overburn (-%d FUEL / -%d%% hull)",
		"MAP_OVERBURN_HINT_KB": "O: Overburn (-%d FUEL / -%d%% hull)",
	}
	var bad_tokens: Array[String] = ["(B)", "(Y)", "(J)", "(Z)", "(V)", "(I)", "· V)", "· I)", "Z COVER", "U:", "T:", "O:"]
	Loc.set_locale(Loc.LOCALE_EN)
	for k in want_exact:
		var want: String = str(want_exact[k])
		if str(rows.get(k, "")) != want:
			problems.append("CSV %s is '%s', expected '%s'" % [k, str(rows.get(k, "")), want])
		if Loc.t(k) != want:
			problems.append("compiled %s is '%s', expected '%s'" % [k, Loc.t(k), want])
		if not k.ends_with("_KB"):
			for tok in bad_tokens:
				if want.contains(tok):
					problems.append("gamepad-safe key %s still contains KB token '%s'" % [k, tok])
	return "ok" if problems.is_empty() else "; ".join(PackedStringArray(problems))


func test_wingman_bounty_and_mandate_localization_keys() -> String:
	var rows := csv_rows()
	var want: Dictionary = {
		"FLEET_BTN_BUY_WINGMAN": "+ %s · %s CR",
		"FLEET_BTN_CYCLE_WINGMAN": "›",
		"FLEET_BTN_BOUNTY": "BOUNTY %s · %s CR (+%dH)",
		"FLEET_BTN_BOUNTY_ACTIVE": "BOUNTY ACTIVE · %s",
		"FLEET_BTN_BOUNTY_NEXT": "›",
		"HL_BOUNTY_SPONSORED": "PRIVATEER BOUNTY: %s targeted (-%s CR, +%d heat).",
		"HL_BOUNTY_REFUSED": "Privateer bounty refused: %s",
		"TITLE_MANDATE_NONE": "Mandate: None",
		"TITLE_MANDATE_FMT": "Mandate: %s",
	}
	var problems: Array[String] = []
	Loc.set_locale(Loc.LOCALE_EN)
	for k in want:
		if str(rows.get(k, "")) != str(want[k]):
			problems.append("CSV %s is '%s', want '%s'" % [k, str(rows.get(k, "")), str(want[k])])
		if Loc.t(k) != str(want[k]):
			problems.append("compiled %s is '%s', want '%s'" % [k, Loc.t(k), str(want[k])])
	return "ok" if problems.is_empty() else "; ".join(PackedStringArray(problems))
