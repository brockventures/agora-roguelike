class_name AudioDriver
extends RefCounted
## Audio driver extracted from `res://scenes/main.gd` (#229, #261).
## Owns AudioStreamPlayer pooling, priority voice stealing, AudioServer bus sync,
## tension drone modulation, and station ambient switching.
## Stateless with respect to `MainScene`, `TactileAudio`, and `RunController` so no
## RefCounted reference cycles can leak audio resources at exit.

## Voices for routine UI feedback. PRIORITY_VOICES more are reserved for alarms and
## market bells, which may also steal the oldest routine voice if all are busy.
const SFX_POLYPHONY: int = 4
const PRIORITY_VOICES: int = 2

var sfx_players: Array[AudioStreamPlayer] = []
var drone_player: AudioStreamPlayer = null
## How many times audio has been re-armed after a wake (read by tests).
var audio_rearm_count: int = 0
## Whether the most recent rearm_audio() call requested restarting the drone (read by tests).
var last_rearm_restart_drone: bool = true
## Per-voice bookkeeping for stealing: play order and whether it carries a priority sound.
var _voice_order: Array[int] = []
var _voice_priority: Array[bool] = []
var _voice_counter: int = 0
var _last_ambient_dock: String = "__init__"


## Creates the pooled SFX players and tension/ambient drone player under `host`.
## Returns true when players were newly created (so the caller binds model signals
## and triggers initial bus/ambient sync once). Set `eager_drone` to false when the
## caller will immediately select a station ambient pad via `sync_station_ambient(true)`.
func setup(host: Node, tactile_audio: TactileAudio, eager_drone: bool = true) -> bool:
	if tactile_audio == null or not sfx_players.is_empty():
		return false
	for i in SFX_POLYPHONY + PRIORITY_VOICES:
		var p := AudioStreamPlayer.new()
		p.name = "Sfx%d" % i
		host.add_child(p)
		sfx_players.append(p)
		_voice_order.append(0)
		_voice_priority.append(false)
	drone_player = AudioStreamPlayer.new()
	drone_player.name = "Drone"
	if eager_drone:
		drone_player.stream = tactile_audio.get_or_generate_waveform(TactileAudio.DRONE_TENSION)
	drone_player.bus = bus_or_master(TactileAudio.BUS_AMBIENT)
	host.add_child(drone_player)
	return true


## Wake recovery: stop every player (flushing stale buffers and any stuck tone) and
## restart the drone when requested so the audio server gets fresh streams.
func rearm_audio(tactile_audio: TactileAudio, controller: RunController, in_tree: bool, restart_drone: bool = true) -> void:
	audio_rearm_count += 1
	last_rearm_restart_drone = restart_drone
	for p in sfx_players:
		if is_instance_valid(p):
			p.stop()
	for i in _voice_order.size():
		_voice_order[i] = 0
		_voice_priority[i] = false
	if drone_player != null and is_instance_valid(drone_player):
		drone_player.stop()
		apply_drone(tactile_audio, current_ambient_volume_db(tactile_audio, controller))
		if in_tree and restart_drone:
			drone_player.play()


static func bus_or_master(bus_name: String) -> String:
	return bus_name if AudioServer.get_bus_index(bus_name) >= 0 else "Master"


## Pushes the model's volumes and mutes onto the AudioServer buses declared in
## res://default_bus_layout.tres. Players then play at their dB offset only; the
## bus carries the volume. Buses missing from the layout are skipped.
func sync_audio_buses(tactile_audio: TactileAudio) -> void:
	if tactile_audio == null:
		return
	for bus_name in TactileAudio.ALL_BUSES:
		on_bus_volume_changed(bus_name, tactile_audio.get_bus_volume(bus_name))
		on_bus_mute_changed(bus_name, tactile_audio.is_bus_muted(bus_name))


func on_bus_volume_changed(bus_name: String, volume: float) -> void:
	var idx: int = AudioServer.get_bus_index(bus_name)
	if idx >= 0:
		AudioServer.set_bus_volume_db(idx, linear_to_db(maxf(0.0001, volume)))


func on_bus_mute_changed(bus_name: String, muted: bool) -> void:
	var idx: int = AudioServer.get_bus_index(bus_name)
	if idx >= 0:
		AudioServer.set_bus_mute(idx, muted)


## Chooses the sfx voice for a sound, or -1 to drop it. Routine sounds use only the
## first SFX_POLYPHONY voices and are dropped when those are busy. Priority sounds
## (alarms, market bells) may use any free voice, else steal the oldest routine
## voice, else the oldest voice of all.
func pick_sfx_voice(priority: bool) -> int:
	var busy: Array[bool] = []
	for p in sfx_players:
		busy.append(is_instance_valid(p) and p.playing)
	return choose_sfx_voice(priority, busy)


## Pure voice choice over a busy mask (index per voice); see pick_sfx_voice.
func choose_sfx_voice(priority: bool, busy: Array[bool]) -> int:
	var routine_count: int = mini(SFX_POLYPHONY, busy.size())
	var limit: int = busy.size() if priority else routine_count
	for i in limit:
		if not busy[i]:
			return i
	if not priority:
		return -1
	var best: int = -1
	for i in busy.size():
		if not _voice_priority[i] and (best == -1 or _voice_order[i] < _voice_order[best]):
			best = i
	if best == -1:
		for i in busy.size():
			if best == -1 or _voice_order[i] < _voice_order[best]:
				best = i
	return best


static func should_route_to_sfx(sound_id: String) -> bool:
	return sound_id != TactileAudio.DRONE_TENSION and not TactileAudio.STATION_AMBIENT_SOUNDS.has(sound_id)


func play_sfx_now(priority: bool, stream: AudioStreamWAV, bus_target: String, play_db: float, pitch: float) -> void:
	var v: int = pick_sfx_voice(priority)
	if v < 0:
		return
	var p: AudioStreamPlayer = sfx_players[v]
	if not is_instance_valid(p):
		return
	p.stream = stream
	p.bus = bus_target
	p.volume_db = play_db
	p.pitch_scale = pitch
	p.play()
	_voice_counter += 1
	_voice_order[v] = _voice_counter
	_voice_priority[v] = priority


func on_tension_changed(tactile_audio: TactileAudio, controller: RunController) -> void:
	apply_drone(tactile_audio, current_ambient_volume_db(tactile_audio, controller))


func on_station_ambient_changed(tactile_audio: TactileAudio, profile: Dictionary, in_tree: bool) -> void:
	if drone_player == null or not is_instance_valid(drone_player) or tactile_audio == null:
		return
	var sid: String = str(profile.get("sound_id", TactileAudio.DRONE_TENSION))
	if not TactileAudio.STATION_AMBIENT_SOUNDS.has(sid) and sid != TactileAudio.DRONE_TENSION:
		return
	var next_stream: AudioStreamWAV = tactile_audio.get_or_generate_waveform(sid)
	var stream_changed: bool = drone_player.stream != next_stream
	drone_player.stream = next_stream
	apply_drone(tactile_audio, tactile_audio.current_drone_volume_db + float(profile.get("volume_offset_db", 0.0)))
	if in_tree and (stream_changed or not drone_player.playing):
		drone_player.play()


func current_ambient_volume_db(tactile_audio: TactileAudio, controller: RunController) -> float:
	if tactile_audio == null:
		return 0.0
	var base_db: float = tactile_audio.current_drone_volume_db
	if controller == null or controller.is_in_transit() or controller.docked_at == "":
		return base_db
	var prof: Dictionary = TactileAudio.STATION_AMBIENT_PROFILES.get(tactile_audio.current_station_ambient, {})
	return base_db + float(prof.get("volume_offset_db", 0.0))


func sync_station_ambient(tactile_audio: TactileAudio, controller: RunController, in_tree: bool, force: bool = false) -> void:
	if tactile_audio == null:
		return
	var dock: String = ""
	if controller != null and not controller.is_in_transit():
		dock = controller.docked_at.strip_edges().to_lower()
	if not force and dock == _last_ambient_dock:
		return
	_last_ambient_dock = dock
	if dock != "" and TactileAudio.STATION_AMBIENT_PROFILES.has(dock):
		tactile_audio.set_station_ambient(dock)
	elif drone_player != null and is_instance_valid(drone_player):
		# Undocked / in transit: clear station-specific pad back to the neutral tension drone.
		var fallback: AudioStreamWAV = tactile_audio.get_or_generate_waveform(TactileAudio.DRONE_TENSION)
		var stream_changed: bool = drone_player.stream != fallback
		drone_player.stream = fallback
		apply_drone(tactile_audio, tactile_audio.current_drone_volume_db)
		if in_tree and (stream_changed or not drone_player.playing):
			drone_player.play()


## Drone pitch follows the Doomsday stage frequency, volume its loudness curve.
func apply_drone(tactile_audio: TactileAudio, volume_db: float) -> void:
	if drone_player == null or not is_instance_valid(drone_player) or tactile_audio == null:
		return
	drone_player.pitch_scale = tactile_audio.get_drone_pitch_scale()
	drone_player.volume_db = volume_db


## Releases references to audio player nodes (call on teardown if desired).
func release_players() -> void:
	for p in sfx_players:
		if is_instance_valid(p):
			p.stop()
			p.stream = null
	sfx_players.clear()
	_voice_order.clear()
	_voice_priority.clear()
	if drone_player != null and is_instance_valid(drone_player):
		drone_player.stop()
		drone_player.stream = null
	drone_player = null
