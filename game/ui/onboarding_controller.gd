class_name OnboardingController
extends RefCounted
## First-hour onboarding & round-pulse coordinator extracted from `res://scenes/main.gd` (#229, #261).
## Holds only value state (reading hold id, shown beats dict, round pulse timer/count).
## Holds zero references to `MainScene`, `Onboarding`, `RunController`, `M0Loop`, or `OrbitalHUD`
## so no RefCounted signal cycles can occur.

const ROUND_PULSE_DURATION: float = 0.35

## `_onb_hold` is the id of the beat whose reading hold is up ("" for none): a Main-level
## freeze like the settings screen, so the SimClock is never written.
var hold: String = ""
## Beats whose first show has happened (hold raised or deliberately skipped), runtime only.
var shown: Dictionary = {}
var round_pulse_timer: float = 0.0
var round_pulse_count: int = 0
var _last_pulse_round: int = -1


func reset_for_enable() -> void:
	hold = ""
	shown.clear()


func reset_pulse_round() -> void:
	_last_pulse_round = -1


func advance_pulse(delta: float) -> void:
	if round_pulse_timer > 0.0 and not SimClock.is_wake_delta(delta):
		round_pulse_timer = maxf(0.0, round_pulse_timer - maxf(0.0, delta))


func trigger_round_pulse(round_num: int, reduced_motion: bool, tactile_audio: TactileAudio) -> void:
	if round_num > 0 and round_num == _last_pulse_round:
		return
	if round_num > 0:
		_last_pulse_round = round_num
	round_pulse_count += 1
	round_pulse_timer = 0.0 if reduced_motion else ROUND_PULSE_DURATION
	if tactile_audio != null:
		tactile_audio.play_sfx(TactileAudio.ROUND_PULSE)


## After a saved run is loaded: recompute the active beat from live state (the current tab,
## fills, cargo, the route card). A load resumes mid-beat, and the beat that is active now
## counts as already shown, so a load never raises a hold (design section 5).
func resume(onboarding: Onboarding, loop: M0Loop, controller: RunController, route_card_active: bool) -> void:
	if onboarding == null:
		return
	hold = ""
	sync_context(onboarding, loop, controller, route_card_active)
	if onboarding.active_id() != "":
		shown[onboarding.active_id()] = true


func handle_event(onboarding: Onboarding, loop: M0Loop, controller: RunController, route_card_active: bool, type: String, extra: Dictionary = {}) -> void:
	if onboarding == null:
		return
	var e: Dictionary = extra.duplicate()
	e["type"] = type
	# Events are folded against the HUD as it is right now. The fill count is left to the model
	# while it folds an order (it counts that fill itself), then resynced from the loop.
	sync_context(onboarding, loop, controller, route_card_active, type == "order_executed")
	onboarding.handle(e)
	sync_context(onboarding, loop, controller, route_card_active)


## Returns true if the first-run severance lift raised the profile points (caller saves).
func handle_run_ended(onboarding: Onboarding, loop: M0Loop, controller: RunController, route_card_active: bool) -> bool:
	var lifted: int = 0
	if onboarding != null and controller != null and controller.profile != null:
		sync_context(onboarding, loop, controller, route_card_active)
		lifted = onboarding.apply_first_run_severance_lift(controller.profile, controller.severance_award)
	handle_event(onboarding, loop, controller, route_card_active, "run_ended")
	return lifted > 0


## What the HUD can show right now, read from values it already computes.
func sync_context(onboarding: Onboarding, loop: M0Loop, controller: RunController, route_card_active: bool, skip_fills: bool = false) -> void:
	if onboarding == null or loop == null or controller == null:
		return
	var ctx: Dictionary = {
		"tab": loop.tab_name(),
		"hold_empty": controller.get_total_cargo() <= 0,
		"route_card": route_card_active,
		"in_transit": controller.is_in_transit(),
	}
	if not skip_fills:
		ctx["fills"] = loop.total_fills
	var run_num: int = controller.corp_number
	if controller.profile != null:
		var banked_now: int = 1 if (controller._banked_corp == controller.corp_number and controller.end_reason != "bankruptcy") else 0
		var completed_non_filing: int = maxi(0, controller.profile.runs_completed - banked_now - controller.profile.bankruptcies_filed)
		run_num = completed_non_filing + 1
	onboarding.set_run_number(run_num)
	onboarding.set_context(ctx)


## Once a frame (and on overlay changes): refresh the context, end a hold that no longer
## applies, and raise the hold for a beat that is showing its row for the first time.
func update(onboarding: Onboarding, loop: M0Loop, controller: RunController, route_card_active: bool, modal_has_focus: bool) -> void:
	if onboarding == null or loop == null or controller == null:
		return
	sync_context(onboarding, loop, controller, route_card_active)
	var active: String = onboarding.active_id()
	var clock_paused: bool = controller.sim_clock.paused
	if hold != "" and (active != hold or loop.overlay_state != M0Loop.OVERLAY_NONE or clock_paused):
		hold = ""  # done by the player, a modal opened, or Start paused the clock
	if active == "" or shown.has(active) or modal_has_focus:
		return  # a beat waits for the modal to close; it is not "shown" until then
	shown[active] = true
	if onboarding.holds_now() and not clock_paused:
		hold = active


## True while a tutorial hold is freezing the sim.
func is_held() -> bool:
	return hold != ""


## The active beat as desk-notes entries: the chip, the A: Resume line while held, the beat's
## action headline, its detail lines and the permanent opt-out hint. Hidden while a modal owns
## the screen, and after the tutorial has nothing to say. Stored as keys, rendered here, so a
## language swap re-translates a live row.
func notes(onboarding: Onboarding, loop: M0Loop, controller: RunController, modal_has_focus: bool) -> Array:
	var out: Array = []
	if onboarding == null or modal_has_focus:
		return out
	var b: Dictionary = onboarding.active_beat()
	if b.is_empty():
		return out
	var held: bool = hold != ""
	var chip: String
	if str(b["kind"]) == Onboarding.KIND_CORE:
		chip = tr("ONB_CHIP_HELD" if held else "ONB_CHIP") % [int(b["index"]) + 1, core_count(onboarding)]
	else:
		chip = tr("ONB_CHIP_NOTE_HELD" if held else "ONB_CHIP_NOTE")
	out.append({"kind": "chip", "text": chip, "bg": HudTheme.TEAL_DARK, "fg": HudTheme.BONE})
	var kb: bool = InputRemap.active_mode == InputRemap.InputMode.KEYBOARD_MOUSE
	if held:
		var cont_text: String = (tr("ONB_CONTINUE_KB") % InputRemap.prompt_label(M0Loop.ACT_SUBMIT)) if kb else tr("ONB_CONTINUE")
		out.append({"kind": "line", "text": cont_text, "color": HudTheme.INK})
	out.append({"kind": "line", "text": beat_text(str(b["title_key"]), loop, controller), "color": HudTheme.INK})
	for k in b["line_keys"]:
		out.append({"kind": "line", "text": beat_text(str(k), loop, controller), "color": HudTheme.INK})
	var hint_text: String = (tr("ONB_HINT_KB") % InputRemap.prompt_label(InputRemap.ACT_SETTINGS)) if kb else tr("ONB_HINT")
	out.append({"kind": "line", "text": hint_text, "color": HudTheme.TEAL_DARK})
	return out


## A beat string by key. The few that carry a number take it from values the HUD already shows.
func beat_text(key: String, loop: M0Loop, controller: RunController) -> String:
	match key:
		"ONB_TABS_1":
			return tr(key) % pause_binding_label()
		"ONB_CH11_2":
			return tr(key) % (controller.profile.severance_points if controller != null else 0)
		"ONB_PERKS_1":
			return tr(key) % cheapest_perk(loop)
	return tr(key)


## Live binding label for m0_pause via InputRemap for the active device mode.
static func pause_binding_label() -> String:
	return InputRemap.prompt_label(M0Loop.ACT_PAUSE)


## The lowest price on the perk screen (the rows the modal already lists), 0 with none.
func cheapest_perk(loop: M0Loop) -> int:
	var best: int = 0
	if loop == null:
		return best
	for row in loop.perk_rows():
		var cost: int = int((row as Dictionary)["cost"])
		best = cost if best == 0 else mini(best, cost)
	return best


func core_count(onboarding: Onboarding) -> int:
	var n: int = 0
	for b in onboarding.beats:
		if str((b as Dictionary)["kind"]) == Onboarding.KIND_CORE:
			n += 1
	return n


## Interactive 3-step first-run flight checklist rows (#194), empty once completed or on Run 2+.
func flight_checklist_notes(onboarding: Onboarding, modal_has_focus: bool) -> Array:
	var out: Array = []
	if onboarding == null or modal_has_focus or not onboarding.is_checklist_active():
		return out
	var st: Dictionary = onboarding.checklist_state()
	out.append({"kind": "chip", "text": tr("ONB_CHK_CHIP") % [int(st["completed_count"]), int(st["total_steps"])], "bg": HudTheme.TEAL_DARK, "fg": HudTheme.BONE})
	for step in st["steps"]:
		var sd: Dictionary = step as Dictionary
		var tpl: String = tr("ONB_CHK_DONE" if bool(sd["done"]) else "ONB_CHK_TODO")
		out.append({"kind": "line", "text": tpl % [int(sd["step"]), tr(str(sd["title_key"]))], "color": HudTheme.TEAL_DARK if bool(sd["done"]) else HudTheme.INK})
	return out
