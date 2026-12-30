class_name Loc
extends RefCounted
## Localization front door (#40). Display only: nothing here touches sim state,
## saves, replays or hashes, which keep the stable English ids.
##
## Pipeline: game/localization/agora_strings.csv -> TranslationServer (registered in
## project.godot). UI code calls tr("KEY") (or Loc.t("KEY") from a static func,
## where tr() is unavailable) with a stable KEY and keeps %s/%d placeholders in the
## translated text, never in the key.
##
## Data files (crises.json, parachutes.json, stations, commodities) keep their
## English text as the source of truth and as the fallback. Their display text is
## looked up through a key DERIVED from the id (CRISIS_<ID>_NAME, PERK_<ID>_NAME,
## STATION_<ID>, COMMODITY_<ID>, ...) via Loc.data_text(), which returns the data
## file's English when the CSV has no row. Adding a language is a new CSV column.

## Locale codes the in-game selector cycles through. "pseudo" is a QA locale:
## English text run through Godot's pseudolocalization (accents, doubled vowels,
## +30% length, [brackets]) so truncation shows up without a real translation.
const LOCALE_EN: String = "en"
const LOCALE_PSEUDO: String = "pseudo"
## Release locale selector choices; LOCALE_PSEUDO stays QA-only (env/tests).
const CHOICES: Array[String] = [LOCALE_EN]
## Environment overrides for the first locale: AGORA_PSEUDO=1, or AGORA_LOCALE=<code>.
const PSEUDO_ENV: String = "AGORA_PSEUDO"
const LOCALE_ENV: String = "AGORA_LOCALE"

## Reason code -> CSV key for Fleet/Contract/Overburn/Wingman/Fence/Tow/Tribute refusals (#281).
const FLEET_REASON_KEYS: Dictionary = {
	"RUN_OVER": "FLEET_REASON_RUN_OVER",
	"IN_TRANSIT": "FLEET_REASON_IN_TRANSIT",
	"NOT_IN_TRANSIT": "FLEET_REASON_NOT_IN_TRANSIT",
	"NO_CONTROLLER": "FLEET_REASON_NO_CONTROLLER",
	"NO_OFFER": "FLEET_REASON_NO_OFFER",
	"NO_CR": "FLEET_REASON_NO_CR",
	"INSUFFICIENT_CR": "FLEET_REASON_NO_CR",
	"NO_FUEL": "FLEET_REASON_NO_FUEL",
	"INSUFFICIENT_FUEL": "FLEET_REASON_NO_FUEL",
	"LOW_HULL": "FLEET_REASON_LOW_HULL",
	"INSUFFICIENT_HULL": "FLEET_REASON_LOW_HULL",
	"INSUFFICIENT_RESOURCES": "FLEET_REASON_NO_RESOURCES",
	"NO_DELAY": "FLEET_REASON_NO_DELAY",
	"MAX_WINGMEN": "FLEET_REASON_MAX_WINGMEN",
	"NO_FENCED_LOTS": "FLEET_REASON_NO_FENCED_LOTS",
	"LOT_NOT_FOUND": "FLEET_REASON_LOT_NOT_FOUND",
	"WINGMAN_NOT_FOUND": "FLEET_REASON_WINGMAN_NOT_FOUND",
	"UNKNOWN_WINGMAN": "FLEET_REASON_UNKNOWN_WINGMAN",
	"INVALID_ROLE": "FLEET_REASON_INVALID_ROLE",
	"FULL_HULL": "FLEET_REASON_FULL_HULL",
	"AT_FULL_CLOCK": "FLEET_REASON_AT_FULL_CLOCK",
	"WOULD_BANKRUPT": "FLEET_REASON_WOULD_BANKRUPT",
	"WRONG_STATION": "FLEET_REASON_WRONG_STATION",
	"CARGO_FULL": "FLEET_REASON_CARGO_FULL",
	"INVALID_QTY": "FLEET_REASON_INVALID_QTY",
	"INVALID_MODE": "FLEET_REASON_INVALID_MODE",
	"CR_OUT_OF_RANGE": "FLEET_REASON_CR_OUT_OF_RANGE",
	"HAS_DEBT": "FLEET_REASON_HAS_DEBT",
	"COOLDOWN": "FLEET_REASON_COOLDOWN",
	"NOT_STRANDED": "FLEET_REASON_NOT_STRANDED",
	"NO_HOLD_SPACE": "FLEET_REASON_NO_HOLD_SPACE",
	"NOT_FOUND": "FLEET_REASON_NOT_FOUND",
	"ALREADY_ACTIVE": "FLEET_REASON_ALREADY_ACTIVE",
	"INVALID_CONTRACT": "FLEET_REASON_INVALID_CONTRACT",
	"EXPIRED": "FLEET_REASON_EXPIRED",
	"MAX_ACTIVE": "FLEET_REASON_MAX_ACTIVE",
	"INVALID": "FLEET_REASON_INVALID",
}

## Starting Hull id -> CSV description key (mirrors data/hulls.json, #281).
const HULL_DESC_KEYS: Dictionary = {
	"HAULER": "HULL_HAULER_DESC",
	"INTERCEPTOR": "HULL_INTERCEPTOR_DESC",
	"FREIGHTER": "HULL_FREIGHTER_DESC",
	"SCOUT": "HULL_SCOUT_DESC",
	"SCRAP_BARGE": "HULL_SCRAP_BARGE_DESC",
}

static var _current: String = LOCALE_EN


## Translate a key (static-context twin of tr()).
static func t(key: String) -> String:
	return TranslationServer.translate(key)


## Display text for a data-file entry: the CSV row for key when there is one,
## otherwise the data file's own English.
static func data_text(key: String, fallback: String) -> String:
	var s: String = TranslationServer.translate(key)
	if s == key:
		return fallback
	return s


## "Logistics & Smuggling" -> "LOGISTICS_SMUGGLING".
static func slug(s: String) -> String:
	var out: String = ""
	var last_us: bool = true
	for ch in s.to_upper():
		if (ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9"):
			out += ch
			last_us = false
		elif not last_us:
			out += "_"
			last_us = true
	return out.rstrip("_")


static func station(id: String) -> String:
	return data_text("STATION_" + slug(id), StationMarket.station_name(id))


static func commodity(id: String) -> String:
	return data_text("COMMODITY_" + slug(id), id)


## A book maker's display name: the default Ares Heavy, or any baron by id.
## `fallback` is the data file's English (the baron's name, upper-cased).
static func maker(id: String = StationMarket.MAKER_ID, fallback: String = "") -> String:
	var english: String = StationMarket.MAKER_NAME if id == StationMarket.MAKER_ID else fallback
	return data_text("MAKER_" + slug(id), english)


## The short ladder tag for a maker ("ARES", "TITAN", "SOL").
static func maker_tag(id: String, fallback: String = "") -> String:
	return data_text("MAKERTAG_" + slug(id), fallback if fallback != "" else maker(id))


## A book maker's display name, through Loc: the default Ares Heavy or a baron/rival
## from the attached world's registry.
static func maker_name(id: String, world: Barons = null) -> String:
	var english: String = ""
	if world != null:
		var d: Dictionary = world.def(id)
		if d.is_empty():
			d = world.rival_def(id)
		english = str(d.get("name", "")).to_upper()
	return maker(id, english)


static func stage(stage_name: String) -> String:
	return data_text("STAGE_" + slug(stage_name), stage_name)


static func tab(index: int) -> String:
	return data_text("TAB_" + slug(M0Loop.TAB_NAMES[index]), M0Loop.TAB_NAMES[index])


static func category(cat: String) -> String:
	return data_text("CAT_" + slug(cat), cat)


static func crisis_name(c: Dictionary) -> String:
	return data_text("CRISIS_%s_NAME" % slug(str(c.get("id", ""))), str(c.get("name", "")))


static func tier_label(tier: String, fallback: String) -> String:
	return data_text("CRISIS_TIER_" + slug(tier), fallback)


## The crisis headline re-rendered in the current locale from its {rounds}/{commodity}/
## {station} template; the stored English text is the fallback.
static func crisis_text(c: Dictionary) -> String:
	var key: String = "CRISIS_%s_HEADLINE" % slug(str(c.get("id", "")))
	var tpl: String = TranslationServer.translate(key)
	if tpl == key:
		return str(c.get("text", ""))
	var st: String = str(c.get("station", ""))
	var rnd: int = int(c.get("rounds", 0))
	return tpl.replace("{rounds_text}", rounds_text(rnd)).replace("{rounds}", str(rnd)).replace("{commodity}", commodity(str(c.get("commodity", "")))).replace("{station}", station(st) if st != "*" else "*")


static func perk_name(row: Dictionary) -> String:
	return data_text("PERK_%s_NAME" % slug(str(row.get("id", ""))), str(row.get("name", "")))


static func perk_branch(branch: String) -> String:
	return data_text("PERK_BRANCH_" + slug(branch), branch)


## A corporate policy's name (#160): its `name_key` row, else the node's id.
static func policy_name(node: Dictionary) -> String:
	return data_text(str(node.get("name_key", "")), str(node.get("id", "")))


static func policy_branch(branch: String) -> String:
	return data_text("POLICY_BRANCH_" + slug(branch), branch)


## The numbers a policy's `_DESC` string takes, one per effect in the node's order, computed from
## the effect itself so the CSV can never disagree with policies.json: a mul_bps value shows as
## the percent it moves the stat (7000 -> 30, 12500 -> 25), an add on a bps stat as percent points
## (1500 -> 15) except interest, which is formatted as a two-decimal percentage (50 -> "0.50"); ticks as rounds; CR with grouping.
static func policy_args(node: Dictionary, ticks_per_round: int = DoomsdayClock.TICKS_PER_ROUND) -> Array:
	var out: Array = []
	for e in node.get("effects", []):
		var v: int = int(e["value"])
		if str(e["op"]) == "mul_bps":
			out.append(absi(Parachutes.BPS - v) / 100)
			continue
		match str(e["stat"]):
			"interest_bps":
				out.append("%.2f" % (float(absi(v)) / 100.0))
			"takeover_threshold_shares":
				out.append(absi(v))
			"bankruptcy_grace_ticks":
				out.append(absi(v) / maxi(1, ticks_per_round))
			"fresh_start_cr":
				out.append(group_digits(absi(v)))
			_:
				out.append(absi(v) / 100 if str(e["stat"]).ends_with("_bps") else absi(v))
	return out


## A policy's card line in the current locale, its numbers computed from its effects.
static func policy_desc(node: Dictionary) -> String:
	return format(str(node.get("desc_key", "")), policy_args(node))


## 3000 -> "3,000".
static func group_digits(n: int) -> String:
	var s: String = str(absi(n))
	var out: String = ""
	while s.length() > 3:
		out = "," + s.substr(s.length() - 3) + out
		s = s.substr(0, s.length() - 3)
	return ("-" if n < 0 else "") + s + out


## "1 round" / "N rounds".
static func rounds_text(n: int) -> String:
	return t("ROUNDS_ONE") if n == 1 else t("ROUNDS_MANY") % n


## A Rescue Project phase's name: its `RESCUE_PHASE_<ID>_NAME` row, else the data's own name.
static func rescue_phase_name(ph: Dictionary) -> String:
	return data_text("RESCUE_PHASE_%s_NAME" % slug(str(ph.get("id", ""))), str(ph.get("name", "")))


## Maps a Fleet/Contract/Overburn/Wingman/Fence/Tow/Tribute reason code to its CSV key.
static func fleet_reason_key(reason: String) -> String:
	return str(FLEET_REASON_KEYS.get(reason.strip_edges().to_upper(), "FLEET_REASON_INVALID"))


## Deferred localization arg for a Fleet refusal reason code.
static func fleet_reason_arg(reason: String) -> Dictionary:
	return key_arg(fleet_reason_key(reason))


## Localized description for a starting hull entry from hulls.json.
static func hull_desc(entry: Dictionary) -> String:
	var key: String = str(entry.get("desc_key", ""))
	if key == "":
		key = str(HULL_DESC_KEYS.get(str(entry.get("id", "")).to_upper(), ""))
	return data_text(key, str(entry.get("desc", "")))


## Returns the CSV name key for a wingman model id, or "" when unknown.
static func wingman_name_key(model_id: String) -> String:
	var norm: String = model_id.strip_edges().to_lower()
	if RunController.WINGMAN_MODELS.has(norm):
		return str((RunController.WINGMAN_MODELS[norm] as Dictionary).get("name_key", ""))
	return ""


## Localized display name for a wingman model id or ship dictionary.
static func wingman_name(model_or_ship) -> String:
	var model_id: String = ""
	var fallback: String = ""
	if model_or_ship is Dictionary:
		model_id = str((model_or_ship as Dictionary).get("model", ""))
		fallback = str((model_or_ship as Dictionary).get("name", (model_or_ship as Dictionary).get("id", "")))
	else:
		model_id = str(model_or_ship)
		fallback = model_id
		var norm: String = model_id.strip_edges().to_lower()
		if RunController.WINGMAN_MODELS.has(norm):
			fallback = str((RunController.WINGMAN_MODELS[norm] as Dictionary).get("name", fallback))
	var key: String = wingman_name_key(model_id)
	return data_text(key, fallback) if key != "" else fallback


# --- Deferred arguments (ticker headlines re-render on a language swap) ---

## A headline argument that must be localized at render time, not at post time.
static func station_arg(id: String, upper: bool = true) -> Dictionary:
	return {"loc": "station", "id": id, "upper": upper}


static func commodity_arg(id: String, upper: bool = true) -> Dictionary:
	return {"loc": "commodity", "id": id, "upper": upper}


static func maker_arg(id: String, upper: bool = true) -> Dictionary:
	return {"loc": "maker", "id": id, "upper": upper}


static func rounds_arg(n: int) -> Dictionary:
	return {"loc": "rounds", "n": n}


## A phase name as a deferred key argument (the ticker re-renders on a language swap).
static func rescue_phase_arg(ph: Dictionary) -> Dictionary:
	return key_arg("RESCUE_PHASE_%s_NAME" % slug(str(ph.get("id", ""))))


static func key_arg(key: String) -> Dictionary:
	return {"loc": "key", "id": key}


## Resolves deferred localization dictionary args into display strings.
static func resolve_args(args: Array) -> Array:
	var out: Array = []
	for a in args:
		if a is Dictionary and a.has("loc"):
			var s: String
			match a["loc"]:
				"station":
					s = station(str(a["id"]))
				"commodity":
					s = commodity(str(a["id"]))
				"maker":
					s = maker(str(a["id"]), str(a["id"]).replace("_", " ").to_upper())
				"rounds":
					s = rounds_text(int(a["n"]))
				_:
					s = TranslationServer.translate(str(a["id"]))
			out.append(s.to_upper() if bool(a.get("upper", false)) else s)
		else:
			out.append(a)
	return out


## Checks whether every String arg slot in `tpl` already uses `%s` (vs `%d`).
## Returns [all_string_compatible: bool, patched_template: String].
static func patch_grouped_template(tpl: String, args: Array) -> Array:
	var compat: bool = true
	var patched: String = tpl
	var pos: int = 0
	for a in args:
		var idx: int = patched.find("%", pos)
		while idx >= 0 and idx + 1 < patched.length() and patched[idx + 1] == "%":
			idx = patched.find("%", idx + 2)
		if idx < 0 or idx + 1 >= patched.length():
			break
		if patched[idx + 1] == "d" and a is String:
			compat = false
			patched = patched.substr(0, idx) + "%s" + patched.substr(idx + 2)
		pos = idx + 2
	return [compat, patched]


## Formats a localized string while safely upgrading `%d` to `%s` for any
## grouped-digit String argument (compatible with both `%d` and `%s` CSV rows).
static func format_grouped(key: String, args: Array = []) -> String:
	var tpl: String = t(key)
	if args.is_empty():
		return tpl
	var m: Array = patch_grouped_template(tpl, args)
	return str(m[1]) % resolve_args(args)


## format(key, args): translate key, resolve deferred args, apply the % operator.
static func format(key: String, args: Array = []) -> String:
	var tpl: String = TranslationServer.translate(key)
	if args.is_empty():
		return tpl
	return tpl % resolve_args(args)


# --- Locale selection (hot swap) ---

static func current() -> String:
	return _current


## Switches the whole UI: the readouts re-read tr() every frame (Main._process), so
## the next frame is fully in the new language. False for an unknown code.
static func set_locale(code: String) -> bool:
	if not CHOICES.has(code) and code != LOCALE_PSEUDO:
		return false
	_current = code
	if code == LOCALE_PSEUDO:
		TranslationServer.set_locale(LOCALE_EN)
		TranslationServer.pseudolocalization_enabled = true
	else:
		TranslationServer.pseudolocalization_enabled = false
		TranslationServer.set_locale(code)
	return true


## Next language in CHOICES (wraps). Returns the new code.
static func cycle_locale() -> String:
	var i: int = CHOICES.find(_current)
	set_locale(CHOICES[(i + 1) % CHOICES.size()])
	return _current


static func locale_label() -> String:
	return t("LANG_" + slug(_current))


## True when AGORA_PSEUDO or AGORA_LOCALE pins the locale from the environment.
static func is_locale_pinned_by_env() -> bool:
	return OS.get_environment(PSEUDO_ENV) in ["1", "true", "yes"] or OS.get_environment(LOCALE_ENV) != ""


## Applies AGORA_PSEUDO=1 / AGORA_LOCALE=<code>; otherwise leaves the locale alone.
static func apply_env() -> void:
	if OS.get_environment(PSEUDO_ENV) in ["1", "true", "yes"]:
		set_locale(LOCALE_PSEUDO)
	elif OS.get_environment(LOCALE_ENV) != "":
		set_locale(OS.get_environment(LOCALE_ENV))
