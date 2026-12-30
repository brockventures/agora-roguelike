class_name TestHelpers
extends RefCounted
## Shared static helpers for GDScript tests (extracted to remove repeated
## local `_texts`, `_any`, `_kinds`, `_play`, `_resume`, `_boundary`, `_session`,
## and `_require_calls` definitions across test suites).
##
## Intentionally contains no `test_*` methods so `run_tests.gd` executes zero
## tests from this helper script.


## Round-trips a Dictionary through JSON stringify/parse to mirror save/load float types.
static func json_dict(d: Dictionary) -> Dictionary:
	return JSON.parse_string(JSON.stringify(d))


static func headline_texts(hud: OrbitalHUD) -> Array:
	var out: Array = []
	for h in hud.galnet_headlines:
		out.append(str(h["text"]))
	return out


static func any_contains(texts: Array, needle: String) -> bool:
	for t in texts:
		if str(t).contains(needle):
			return true
	return false


static func event_kinds(events: Array, baron: String = "") -> Array:
	var out: Array = []
	for e in events:
		if baron == "" or str(e.get("baron", "")) == baron:
			out.append(str(e["kind"]))
	return out


static func boundary(c: Dictionary, r: int, tpr: int) -> Array:
	var w: Barons = c["world"]
	var m: StationMarket = c["market"]
	(c["rc"] as RunController).sim_clock.total_ticks = r * tpr
	var ev: Array = w.advance_round(r, c["rc"], m)
	m.set_world_mods(w.market_mods())
	m.replenish()
	return ev


static func new_session(p_seed: int, tpr: int, with_world: bool = true, clear_rivals: bool = false, start_cr: int = -1, start_station: String = "") -> Replay.Session:
	var s := Replay.Session.new(p_seed, {}, Replay.DEFAULT_FRAME_DELTA, tpr, with_world)
	if clear_rivals and s.controller.world != null:
		s.controller.world.rivals.clear()
	if start_cr >= 0:
		s.controller.cr = start_cr
	if start_station != "":
		s.loop.dock_at(start_station)
	return s


static func play_frames(s: Replay.Session, frames: int, stop: Callable = Callable(), drive: Callable = Callable(), resume_paused: bool = false) -> int:
	var used: int = 0
	for i in frames:
		if s.loop.overlay_state == M0Loop.OVERLAY_CONTRACT:
			s.loop.decline_contract()
		elif s.loop.overlay_state == M0Loop.OVERLAY_CRISIS:
			s.loop.acknowledge_crisis()
		elif resume_paused and s.loop.overlay_state == M0Loop.OVERLAY_NONE and s.controller.sim_clock.paused and not s.controller.pending_bankruptcy:
			s.controller.sim_clock.resume()
		if drive.is_valid():
			drive.call(s.controller, s.loop)
		s.advance()
		used += 1
		if stop.is_valid() and bool(stop.call()):
			break
	return used


static func resume_run(cap: Dictionary) -> Dictionary:
	var r: Dictionary = RunSave.restore(cap.duplicate(true))
	var rc: RunController = r["controller"]
	var hud := OrbitalHUD.new(rc)
	var lp := M0Loop.new(hud)
	lp.set_market(r["market"])
	lp.sync_hud_to_ship()
	hud.set_station(rc.docked_at)
	return {"rc": rc, "loop": lp, "market": r["market"], "bags": r["bags"]}


## Returns "" when every name in `names` appears as a real `fn_name("<name>"` call
## (followed by "," or ")") in a non-comment line of `path`, else a failure message.
static func require_calls(path: String, fn_name: String, names: Array) -> String:
	if not FileAccess.file_exists(path):
		return "%s does not exist; it must call %s(...) for %s" % [path, fn_name, names]
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return "cannot read %s" % path
	var code_lines: Array = []
	for line in f.get_as_text().split("\n"):
		if not line.strip_edges().begins_with("#"):
			code_lines.append(line)
	var code := "\n".join(code_lines)
	for n in names:
		var re := RegEx.create_from_string('%s\\(\\s*"%s"\\s*[,)]' % [fn_name, n])
		if re.search(code) == null:
			return "fixture '%s' has no %s(\"%s\"...) call in %s" % [n, fn_name, n, path]
	return ""
