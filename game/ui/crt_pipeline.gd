class_name CrtPipeline
extends RefCounted
## CRT post-processing shader pipeline, SubViewport bypass, phosphor presets, and
## reduced-motion flicker throttling extracted from MainScene (#83, #105, #280).
##
## Holds no reference to MainScene so there are no RefCounted cycles.

## CRT post-processing state (off by default since #105; shader & presets remain opt-in).
const CRT_FLICKER_INTENSITY: float = 0.015
const CRT_FLICKER_UPDATE_INTERVAL: float = 1.0 / 30.0
const CRT_NEUTRAL_WARM_TINT: Color = Color(1.0, 0.985, 0.96, 1.0)
const CRT_PRESET_GREEN_P31: String = "GREEN_P31"
const CRT_PRESET_AMBER_P1: String = "AMBER_P1"
const CRT_PRESET_CYAN_MIL_SPEC: String = "CYAN_MIL_SPEC"
const CRT_PRESET_MONOCHROME_WHITE: String = "MONOCHROME_WHITE"
const CRT_PRESET_TINTS: Dictionary = {
	CRT_PRESET_GREEN_P31: Color(0.72, 1.0, 0.8, 1.0),
	CRT_PRESET_AMBER_P1: Color(1.0, 0.82, 0.4, 1.0),
	CRT_PRESET_CYAN_MIL_SPEC: Color(0.65, 0.92, 1.0, 1.0),
	CRT_PRESET_MONOCHROME_WHITE: Color(0.95, 0.97, 1.0, 1.0),
}

var enabled: bool = false
var preset: String = CRT_PRESET_GREEN_P31
var _preset_explicit: bool = false
var material: ShaderMaterial = null
var flicker_time: float = 0.0
var flicker_accum: float = 0.0


static func reparent_hud_target(target: Node, background: Node, hud_container: Node) -> void:
	if target == null:
		return
	for node in [background, hud_container]:
		if node != null and node.get_parent() != target:
			node.owner = null
			if node.get_parent() != null:
				node.get_parent().remove_child(node)
			target.add_child(node)
			if node is Control:
				(node as Control).set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func apply_crt_bypass(
	p_enabled: bool,
	container: SubViewportContainer,
	sub_viewport: SubViewport,
	host: Node,
	background: Node,
	hud_container: Node
) -> void:
	if container == null or sub_viewport == null:
		return
	if p_enabled:
		reparent_hud_target(sub_viewport, background, hud_container)
		if material != null:
			container.material = material
		container.visible = true
		sub_viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	else:
		reparent_hud_target(host, background, hud_container)
		container.material = null
		container.visible = false
		sub_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED


func reset_crt_flicker() -> void:
	flicker_time = 0.0
	flicker_accum = 0.0
	if material != null:
		material.set_shader_parameter("flicker_time", 0.0)


func update_crt_flicker(delta: float, settings: AccessibilitySettings) -> void:
	if material == null or not enabled or settings == null or not settings.crt_filter or settings.reduced_motion:
		return
	if delta <= 0.0 or SimClock.is_wake_delta(delta):
		return
	flicker_accum += delta
	if flicker_accum >= CRT_FLICKER_UPDATE_INTERVAL:
		flicker_time = fmod(flicker_time + flicker_accum, TAU)
		flicker_accum = 0.0
		material.set_shader_parameter("flicker_time", flicker_time)


func setup_crt_pipeline(
	container: SubViewportContainer,
	sub_viewport: SubViewport,
	host: Node,
	background: Node,
	hud_container: Node,
	settings: AccessibilitySettings
) -> void:
	var rm: bool = settings != null and settings.reduced_motion
	if material != null:
		material.set_shader_parameter("enabled", enabled)
		material.set_shader_parameter("flicker_intensity", 0.0 if rm else CRT_FLICKER_INTENSITY)
		if preset == CRT_PRESET_GREEN_P31 and not _preset_explicit:
			material.set_shader_parameter("phosphor_tint", CRT_NEUTRAL_WARM_TINT)
		elif CRT_PRESET_TINTS.has(preset):
			material.set_shader_parameter("phosphor_tint", CRT_PRESET_TINTS[preset])
	if rm or not enabled:
		reset_crt_flicker()
	apply_crt_bypass(enabled, container, sub_viewport, host, background, hud_container)


func set_crt_enabled(
	p_enabled: bool,
	container: SubViewportContainer,
	sub_viewport: SubViewport,
	host: Node,
	background: Node,
	hud_container: Node,
	settings: AccessibilitySettings
) -> void:
	var rm: bool = settings != null and settings.reduced_motion
	enabled = p_enabled
	if material != null:
		material.set_shader_parameter("enabled", enabled)
		material.set_shader_parameter("flicker_intensity", 0.0 if rm else CRT_FLICKER_INTENSITY)
	if not enabled or rm:
		reset_crt_flicker()
	apply_crt_bypass(enabled, container, sub_viewport, host, background, hud_container)


func set_crt_preset(
	preset_name: String,
	container: SubViewportContainer,
	sub_viewport: SubViewport,
	host: Node,
	background: Node,
	hud_container: Node,
	settings: AccessibilitySettings
) -> bool:
	var up: String = preset_name.to_upper().strip_edges()
	if not CRT_PRESET_TINTS.has(up):
		return false
	preset = up
	_preset_explicit = true
	setup_crt_pipeline(container, sub_viewport, host, background, hud_container, settings)
	return true
