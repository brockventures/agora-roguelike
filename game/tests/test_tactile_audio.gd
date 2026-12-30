extends RefCounted
## Unit tests for TactileAudio Engine & Financial Market Soundscape (#24).

func test_init_defaults() -> String:
	var audio := TactileAudio.new()
	if audio == null:
		return "Failed to instantiate TactileAudio"
	if audio.get_bus_volume(TactileAudio.BUS_MASTER) != 1.0:
		return "Default master volume should be 1.0"
	if audio.get_bus_volume(TactileAudio.BUS_UI) != 0.85:
		return "Default UI volume should be 0.85"
	if audio.is_bus_muted(TactileAudio.BUS_MASTER):
		return "Master bus should not be muted by default"

	var snap: Dictionary = audio.to_dict()
	if snap["drone_freq_hz"] != TactileAudio.PAD_BASE_HZ:
		return "Default pad frequency should be the 220 Hz base"
	if snap["recent_events_count"] != 0:
		return "Initial events count should be 0"
	return "ok"

func test_bus_volume_and_mute_controls() -> String:
	var audio := TactileAudio.new()
	var bus_signals: Array = []
	audio.bus_volume_changed.connect(func(b, v): bus_signals.append([b, v]))

	# Test set volume
	if not audio.set_bus_volume(TactileAudio.BUS_UI, 0.5):
		return "Failed to set UI bus volume"
	if audio.get_bus_volume(TactileAudio.BUS_UI) != 0.5:
		return "UI volume mismatch after set: %f" % audio.get_bus_volume(TactileAudio.BUS_UI)

	# Clamping test
	audio.set_bus_volume(TactileAudio.BUS_MARKET, 1.8)
	if audio.get_bus_volume(TactileAudio.BUS_MARKET) != 1.0:
		return "Bus volume should clamp to 1.0 max"

	# Unknown bus rejection
	if audio.set_bus_volume("INVALID_BUS", 0.5):
		return "set_bus_volume should reject invalid bus name"

	# Mute controls
	audio.set_bus_mute(TactileAudio.BUS_ALERTS, true)
	if not audio.is_bus_muted(TactileAudio.BUS_ALERTS):
		return "Alerts bus should be muted"

	# Verify muted bus suppresses playback
	var played := audio.play_sfx(TactileAudio.ALARM_CRITICAL)
	if played:
		return "Muted bus should suppress sound playback"

	return "ok"

func test_mechanical_click_and_pitch_jitter() -> String:
	var audio := TactileAudio.new()
	var played_events: Array = []
	audio.sound_played.connect(func(id, bus, db, p): played_events.append([id, bus, db, p]))

	# Play key click at time 0
	if not audio.play_sfx(TactileAudio.KEY_CLICK_DOWN):
		return "Failed to play KEY_CLICK_DOWN"

	# Immediate repeat within cooldown threshold (<25ms) should be throttled
	var throttled := audio.play_sfx(TactileAudio.KEY_CLICK_DOWN)
	if throttled:
		return "Rapid sound repeat should be throttled by cooldown"

	# Wait past cooldown in real time (30ms)
	OS.delay_msec(30)
	if not audio.play_sfx(TactileAudio.KEY_CLICK_DOWN):
		return "Play after 30ms wall-clock cooldown should succeed"

	# Assert pitch variation was applied
	if played_events.size() != 2:
		return "Expected 2 played events, got %d" % played_events.size()

	return "ok"

func test_market_bell_and_chimes() -> String:
	var audio := TactileAudio.new()
	var played_buses: Array = []
	audio.sound_played.connect(func(id, bus, db, p): played_buses.append(bus))

	audio.play_sfx(TactileAudio.MARKET_BELL)
	if played_buses.is_empty() or played_buses[-1] != TactileAudio.BUS_MARKET:
		return "MARKET_BELL should route to Market_Chimes bus, got %s" % str(played_buses)

	OS.delay_msec(30)
	audio.play_sfx(TactileAudio.ORDER_FILL)
	if played_buses.size() < 2 or played_buses[-1] != TactileAudio.BUS_MARKET:
		return "ORDER_FILL should route to Market_Chimes bus, got %s" % str(played_buses)

	return "ok"

func test_doomsday_tension_drone_modulation() -> String:
	var audio := TactileAudio.new()
	var tension_signals: Array = []
	audio.tension_level_changed.connect(func(st, freq): tension_signals.append([st, freq]))

	# Advance stages: NORMAL (0) -> UNSTABLE (1) -> CRITICAL (2) -> IMMINENT (3) -> COLLAPSED (4)
	audio.update_doomsday_stage(1)
	if audio.current_drone_freq != TactileAudio.DRONE_STAGE_HZ[1]:
		return "UNSTABLE pad freq should be %f Hz, got %f" % [TactileAudio.DRONE_STAGE_HZ[1], audio.current_drone_freq]

	audio.update_doomsday_stage(3)
	if audio.current_drone_freq != TactileAudio.DRONE_STAGE_HZ[3]:
		return "IMMINENT pad freq should be %f Hz, got %f" % [TactileAudio.DRONE_STAGE_HZ[3], audio.current_drone_freq]

	audio.update_doomsday_stage(4)
	if audio.current_drone_freq >= TactileAudio.DRONE_STAGE_HZ[0]:
		return "COLLAPSED pad should drop below the NORMAL pitch"

	return "ok"

func test_procedural_waveform_generation() -> String:
	var audio := TactileAudio.new()

	# Test click waveform
	var click_wav := audio.get_or_generate_waveform(TactileAudio.KEY_CLICK_DOWN)
	if click_wav == null:
		return "Failed to generate KEY_CLICK_DOWN waveform"
	if click_wav.data.size() == 0:
		return "KEY_CLICK_DOWN waveform data is empty"

	# Test market bell waveform
	var bell_wav := audio.get_or_generate_waveform(TactileAudio.MARKET_BELL)
	if bell_wav == null:
		return "Failed to generate MARKET_BELL waveform"
	if bell_wav.get_length() <= 0.0:
		return "MARKET_BELL length should be positive"

	# Test ambient pad waveform (looped, 22050 samples = one second, whole cycles of every partial)
	var drone_wav := audio.get_or_generate_waveform(TactileAudio.DRONE_TENSION)
	if drone_wav == null:
		return "Failed to generate DRONE_TENSION waveform"
	if drone_wav.loop_mode != AudioStreamWAV.LOOP_FORWARD:
		return "DRONE_TENSION waveform should have LOOP_FORWARD mode"
	if drone_wav.loop_end != 22050:
		return "DRONE_TENSION loop_end should be 22050 samples, got %d" % drone_wav.loop_end
	if drone_wav.data.size() != 44100:
		return "DRONE_TENSION 16-bit PCM byte size should be 44100, got %d" % drone_wav.data.size()

	# Test caching returns same instance
	var cached_bell := audio.get_or_generate_waveform(TactileAudio.MARKET_BELL)
	if cached_bell != bell_wav:
		return "Waveform caching failed to return same instance"

	return "ok"

func test_orbital_hud_signal_bindings() -> String:
	var hud := OrbitalHUD.new()
	if hud.tactile_audio == null:
		return "OrbitalHUD did not instantiate tactile_audio"

	var played_sounds: Array = []
	hud.tactile_audio.sound_played.connect(func(id, bus, db, p): played_sounds.append(id))

	# 1. Station cycle triggers TAB_SWOOSH
	hud.cycle_station(1)
	if not played_sounds.has(TactileAudio.TAB_SWOOSH):
		return "cycle_station did not trigger TAB_SWOOSH"

	# 2. Commodity cycle triggers NAV_TICK (using real wall-clock delay, no manual advance_time)
	OS.delay_msec(30)
	hud.cycle_commodity(1)
	if not played_sounds.has(TactileAudio.NAV_TICK):
		return "cycle_commodity did not trigger NAV_TICK"

	# 3. Trading overlay toggle triggers MODAL_OPEN
	OS.delay_msec(30)
	hud.open_trading_overlay()
	if not played_sounds.has(TactileAudio.MODAL_OPEN):
		return "open_trading_overlay did not trigger MODAL_OPEN"

	# 4. Emergency alert triggers ALARM_CRITICAL
	OS.delay_msec(30)
	hud.post_headline("MAJOR CME DISRUPTION DETECTED", "HAZARDS", "CRITICAL")
	if not played_sounds.has(TactileAudio.ALARM_CRITICAL):
		return "Critical headline did not trigger ALARM_CRITICAL"

	# 5. Snapshot serialization
	var snap: Dictionary = hud.to_dict()
	if not snap.has("tactile_audio"):
		return "OrbitalHUD to_dict missing tactile_audio snapshot"

	return "ok"

func test_hud_unstepped_realtime_cooldown() -> String:
	var hud := OrbitalHUD.new()
	var played_nav_ticks: Array = []
	hud.tactile_audio.sound_played.connect(func(id, bus, db, p):
		if id == TactileAudio.NAV_TICK:
			played_nav_ticks.append(id)
	)

	# 1. First trigger plays immediately
	hud.set_commodity("FOOD")
	if played_nav_ticks.size() != 1:
		return "First set_commodity did not trigger NAV_TICK (count=%d)" % played_nav_ticks.size()

	# 2. Immediate second trigger in the same tick is throttled by real-time cooldown (<25ms)
	hud.set_commodity("FUEL")
	if played_nav_ticks.size() != 1:
		return "Immediate second set_commodity was not throttled by cooldown (count=%d)" % played_nav_ticks.size()

	# 3. Wait 30ms in wall-clock real time without calling advance_time()
	OS.delay_msec(30)

	# 4. Third trigger plays because 30ms real time has elapsed
	hud.set_commodity("ORE")
	if played_nav_ticks.size() != 2:
		return "Third set_commodity after 30ms real delay did not play NAV_TICK (count=%d)" % played_nav_ticks.size()

	return "ok"

func test_transit_piracy_and_takeover_waveforms_and_buses() -> String:
	var audio := TactileAudio.new()
	if audio.get_sound_bus(TactileAudio.TRANSIT_BURN) != TactileAudio.BUS_UI:
		return "TRANSIT_BURN should route to BUS_UI"
	if audio.get_sound_bus(TactileAudio.PIRATE_RAID) != TactileAudio.BUS_ALERTS:
		return "PIRATE_RAID should route to BUS_ALERTS"
	if audio.get_sound_bus(TactileAudio.BARON_TAKEOVER) != TactileAudio.BUS_MARKET:
		return "BARON_TAKEOVER should route to BUS_MARKET"
	for sid in [TactileAudio.TRANSIT_BURN, TactileAudio.PIRATE_RAID, TactileAudio.BARON_TAKEOVER]:
		var wav: AudioStreamWAV = audio.get_or_generate_waveform(sid)
		if wav == null or wav.data.size() < 2000:
			return "waveform %s failed to generate PCM data" % sid
	return "ok"

func _pcm_rms(pcm: PackedByteArray) -> float:
	if pcm.size() < 2:
		return 0.0
	var sum_sq: float = 0.0
	var count: int = pcm.size() / 2
	for i in range(count):
		var v: int = pcm[i * 2] | (pcm[i * 2 + 1] << 8)
		if v >= 32768:
			v -= 65536
		var f: float = float(v)
		sum_sq += f * f
	return sqrt(sum_sq / float(count))

func test_station_ambient_profiles_and_pcm_generation() -> String:
	var audio := TactileAudio.new()
	if audio.set_station_ambient("nonexistent_station"):
		return "set_station_ambient should reject unknown station"

	var stations: Array[String] = ["earth", "luna", "mars", "ceres"]
	var pcms: Dictionary = {}
	for st in stations:
		OS.delay_msec(30)
		if not audio.set_station_ambient(st):
			return "set_station_ambient('%s') failed" % st
		var prof: Dictionary = audio.get_station_ambient()
		if str(prof.get("station", "")) != st:
			return "get_station_ambient station mismatch: %s vs %s" % [str(prof.get("station", "")), st]
		if str(prof.get("bus", "")) != TactileAudio.BUS_AMBIENT:
			return "station ambient must route to BUS_AMBIENT"
		var sid: String = str(prof.get("sound_id", ""))
		if audio.get_sound_bus(sid) != TactileAudio.BUS_AMBIENT:
			return "sound_id %s must map to BUS_AMBIENT" % sid
		var wav: AudioStreamWAV = audio.get_or_generate_waveform(sid)
		if wav == null or wav.loop_mode != AudioStreamWAV.LOOP_FORWARD or wav.data.size() != 44100:
			return "station ambient waveform %s must be 1.0s looped 16-bit PCM" % sid
		var pcm: PackedByteArray = audio.generate_station_ambient_pcm(st, 0.25, true)
		if pcm.size() != int(round(0.25 * 22050.0)) * 2:
			return "unexpected PCM byte count for %s: %d" % [st, pcm.size()]
		if _pcm_rms(pcm) < 500.0:
			return "station %s ambient PCM RMS too low: %f" % [st, _pcm_rms(pcm)]
		pcms[st] = pcm

	# Distinctness across stations
	if pcms["earth"] == pcms["mars"] or pcms["luna"] == pcms["ceres"] or pcms["earth"] == pcms["luna"]:
		return "each station ambient profile must synthesize distinct PCM waveforms"

	# Volume scaling and mute compliance on BUS_AMBIENT and BUS_MASTER
	audio.set_bus_volume(TactileAudio.BUS_AMBIENT, 1.0)
	var full_rms: float = _pcm_rms(audio.generate_station_ambient_pcm("mars", 0.2, true))
	audio.set_bus_volume(TactileAudio.BUS_AMBIENT, 0.25)
	var quarter_rms: float = _pcm_rms(audio.generate_station_ambient_pcm("mars", 0.2, true))
	if quarter_rms >= full_rms * 0.4 or quarter_rms <= full_rms * 0.15:
		return "ambient PCM amplitude should scale linearly with BUS_AMBIENT volume (full=%f, quarter=%f)" % [full_rms, quarter_rms]

	audio.set_bus_mute(TactileAudio.BUS_AMBIENT, true)
	var muted_prof: Dictionary = audio.get_station_ambient("mars")
	if not bool(muted_prof.get("muted", false)) or float(muted_prof.get("effective_gain", 1.0)) != 0.0:
		return "get_station_ambient should report muted=true and effective_gain=0.0 when BUS_AMBIENT is muted"
	var muted_pcm: PackedByteArray = audio.generate_station_ambient_pcm("mars", 0.2, true)
	if _pcm_rms(muted_pcm) != 0.0:
		return "muted BUS_AMBIENT must produce silent PCM (RMS=0)"

	audio.set_bus_mute(TactileAudio.BUS_AMBIENT, false)
	audio.set_bus_mute(TactileAudio.BUS_MASTER, true)
	if _pcm_rms(audio.generate_station_ambient_pcm("mars", 0.2, true)) != 0.0:
		return "muted BUS_MASTER must produce silent PCM (RMS=0)"

	return "ok"

func _zero_crossing_freq(pcm: PackedByteArray, mix_rate: float = 22050.0) -> float:
	var count: int = pcm.size() / 2
	if count < 4:
		return 0.0
	var crossings: int = 0
	var prev: int = pcm[0] | (pcm[1] << 8)
	if prev >= 32768:
		prev -= 65536
	for i in range(1, count):
		var cur: int = pcm[i * 2] | (pcm[i * 2 + 1] << 8)
		if cur >= 32768:
			cur -= 65536
		if (prev < 0 and cur >= 0) or (prev >= 0 and cur < 0):
			crossings += 1
		prev = cur
	var duration_sec: float = float(count) / mix_rate
	return (float(crossings) * 0.5) / duration_sec

func test_distinct_procedural_sfx_waveforms() -> String:
	var audio := TactileAudio.new()
	var fallback_wav: AudioStreamWAV = audio.get_or_generate_waveform("__UNKNOWN_TEST_FALLBACK__")
	var ids: Array[String] = [
		TactileAudio.NAV_BUMP,
		TactileAudio.TAB_SWOOSH,
		TactileAudio.MODAL_OPEN,
		TactileAudio.MODAL_CLOSE,
		TactileAudio.ORDER_BUY,
		TactileAudio.ORDER_SELL,
		TactileAudio.TICKER_BLIP,
	]
	var data_by_id: Dictionary = {}
	for sid in ids:
		var wav: AudioStreamWAV = audio.get_or_generate_waveform(sid)
		if wav == null or wav.data.is_empty():
			return "waveform %s failed to generate PCM data" % sid
		if wav.loop_mode != AudioStreamWAV.LOOP_DISABLED:
			return "waveform %s must not loop" % sid
		if wav.data == fallback_wav.data:
			return "waveform %s still uses the 1kHz fallback waveform" % sid
		if _pcm_rms(wav.data) < 500.0:
			return "waveform %s RMS too low: %f" % [sid, _pcm_rms(wav.data)]
		for prev_id in data_by_id:
			if wav.data == data_by_id[prev_id]:
				return "waveforms %s and %s are identical" % [sid, prev_id]
		data_by_id[sid] = wav.data

	# Verify NAV_BUMP is a low-frequency thud (well below 1kHz, near 95-140Hz)
	var bump_hz: float = _zero_crossing_freq(data_by_id[TactileAudio.NAV_BUMP])
	if bump_hz < 80.0 or bump_hz > 220.0:
		return "NAV_BUMP estimated frequency should be low thud (80-220Hz), got %.1fHz" % bump_hz

	return "ok"

func test_ambient_routing_no_sfx_voice_leak() -> String:
	var packed: PackedScene = load("res://scenes/main.tscn")
	var main: Node = packed.instantiate()
	var m: Variant = main
	m.start_new_run(42)
	m._setup_audio()

	var ambient_ids: Array[String] = [TactileAudio.DRONE_TENSION]
	for sid in TactileAudio.STATION_AMBIENT_SOUNDS:
		ambient_ids.append(sid)

	# 1. Verify is_ambient_sound and MainScene.should_route_to_sfx classify pads vs SFX
	for sid in ambient_ids:
		if not m.tactile_audio.is_ambient_sound(sid):
			main.free()
			return "is_ambient_sound(%s) should be true" % sid
		if m.should_route_to_sfx(sid):
			main.free()
			return "should_route_to_sfx(%s) must be false to prevent voice leak" % sid
	for sfx_id in [
		TactileAudio.NAV_BUMP,
		TactileAudio.TAB_SWOOSH,
		TactileAudio.MODAL_OPEN,
		TactileAudio.MODAL_CLOSE,
		TactileAudio.ORDER_BUY,
		TactileAudio.ORDER_SELL,
		TactileAudio.TICKER_BLIP,
		TactileAudio.MARKET_BELL,
	]:
		if m.tactile_audio.is_ambient_sound(sfx_id):
			main.free()
			return "is_ambient_sound(%s) should be false" % sfx_id
		if not m.should_route_to_sfx(sfx_id):
			main.free()
			return "should_route_to_sfx(%s) should be true" % sfx_id

	# 2. Emit every ambient sound and ensure none leak onto sfx_players
	for sid in ambient_ids:
		m.tactile_audio.advance_time(1.0)
		m.tactile_audio.play_sfx(sid)
		for p in m.sfx_players:
			if p.stream != null:
				main.free()
				return "ambient sound %s leaked onto sfx_player %s" % [sid, p.name]

	# 3. Switch stations via set_station_ambient and verify drone_player receives the pad
	for st in ["mars", "luna", "ceres", "earth"]:
		m.tactile_audio.advance_time(1.0)
		if not m.tactile_audio.set_station_ambient(st):
			main.free()
			return "set_station_ambient(%s) failed" % st
		var prof: Dictionary = m.tactile_audio.get_station_ambient(st)
		var expected_stream: AudioStreamWAV = m.tactile_audio.get_or_generate_waveform(str(prof["sound_id"]))
		if m.drone_player.stream != expected_stream:
			main.free()
			return "drone_player did not switch to %s ambient stream" % st
		var expected_db: float = m.tactile_audio.current_drone_volume_db + float(prof["volume_offset_db"])
		if absf(m.drone_player.volume_db - expected_db) > 0.01:
			main.free()
			return "drone_player volume mismatch for %s: got %.2f expected %.2f" % [st, m.drone_player.volume_db, expected_db]
		for p in m.sfx_players:
			if p.stream != null:
				main.free()
				return "set_station_ambient(%s) leaked onto sfx_player %s" % [st, p.name]

	# 4. Verify tension changes preserve the active station's volume offset on drone_player
	m.tactile_audio.set_station_ambient("mars")
	var mars_offset: float = float(m.tactile_audio.get_station_ambient("mars")["volume_offset_db"])
	m.tactile_audio.update_doomsday_stage(DoomsdayClock.Stage.CRITICAL)
	var expected_mars_db: float = m.tactile_audio.current_drone_volume_db + mars_offset
	if absf(m.drone_player.volume_db - expected_mars_db) > 0.01:
		main.free()
		return "tension change dropped station volume offset: got %.2f expected %.2f" % [m.drone_player.volume_db, expected_mars_db]
	if absf(m.drone_player.pitch_scale - TactileAudio.DRONE_STAGE_HZ[2] / TactileAudio.PAD_BASE_HZ) > 0.001:
		main.free()
		return "tension change did not update drone_player pitch_scale: got %.4f" % m.drone_player.pitch_scale

	main.free()
	return "ok"

func test_round_advance_no_duplicate_market_bell() -> String:
	var rc := RunController.new(null, 42)
	var hud := OrbitalHUD.new(rc)
	var played: Array = []
	hud.tactile_audio.sound_played.connect(func(id, _bus, _db, _p): played.append(id))
	rc.round_advanced.emit(1)
	if played.has(TactileAudio.MARKET_BELL):
		return "OrbitalHUD round_advanced emitted duplicate MARKET_BELL on round 1: %s" % str(played)
	hud.tactile_audio.advance_time(1.0)
	rc.round_advanced.emit(4)
	if played.has(TactileAudio.MARKET_BELL):
		return "OrbitalHUD round_advanced emitted duplicate MARKET_BELL on round 4: %s" % str(played)
	var recent: Array = hud.get_recent_headlines(1)
	if recent.is_empty() or str(recent[0].get("key", "")) != "HL_REFINANCE":
		return "round 4 should still post HL_REFINANCE headline, got %s" % str(recent)
	return "ok"


func _sample_at(pcm: PackedByteArray, idx: int) -> int:
	var v: int = pcm[idx * 2] | (pcm[idx * 2 + 1] << 8)
	return v - 65536 if v >= 32768 else v


func test_phase_continuous_envelopes_zero_volume_guard_and_burst_stagger() -> String:
	var audio := TactileAudio.new()
	# 1. Phase-continuous waveforms with smooth attack/release (no click/pop step jumps).
	var limits: Dictionary = {
		TactileAudio.ALARM_CRITICAL: 6500,
		TactileAudio.ROUND_PULSE: 2500,
		TactileAudio.PIRATE_RAID: 6000,
		TactileAudio.TRANSIT_BURN: 2500,
	}
	for sid in limits:
		var wav: AudioStreamWAV = audio.get_or_generate_waveform(sid)
		var count: int = wav.data.size() / 2
		if count < 100:
			return "%s waveform too short: %d samples" % [sid, count]
		var first_abs: int = absi(_sample_at(wav.data, 0))
		var last_abs: int = absi(_sample_at(wav.data, count - 1))
		if first_abs > 100 or last_abs > 100:
			return "%s missing smooth attack/release envelope (first=%d last=%d)" % [sid, first_abs, last_abs]
		var max_delta: int = 0
		var prev: int = _sample_at(wav.data, 0)
		for i in range(1, count):
			var cur: int = _sample_at(wav.data, i)
			max_delta = maxi(max_delta, absi(cur - prev))
			prev = cur
		if max_delta > int(limits[sid]):
			return "%s has phase/envelope step jump: max_delta=%d > %d" % [sid, max_delta, int(limits[sid])]
		if _pcm_rms(wav.data) < 1000.0:
			return "%s RMS too low after envelope fix: %.1f" % [sid, _pcm_rms(wav.data)]

	# 2. Zero bus volume skips play_sfx() cleanly.
	var emitted: Array = []
	audio.sound_played.connect(func(id, _bus, _db, _p): emitted.append(id))
	audio.set_bus_volume(TactileAudio.BUS_UI, 0.0)
	if audio.play_sfx(TactileAudio.KEY_CLICK_DOWN):
		return "play_sfx should return false when UI bus volume is 0.0"
	audio.set_bus_volume(TactileAudio.BUS_UI, 0.85)
	audio.set_bus_volume(TactileAudio.BUS_MASTER, 0.0)
	if audio.play_sfx(TactileAudio.MARKET_BELL):
		return "play_sfx should return false when Master bus volume is 0.0"
	if not emitted.is_empty() or audio.sounds_played_count != 0:
		return "zero-volume play_sfx emitted events: %s" % str(emitted)
	audio.set_bus_volume(TactileAudio.BUS_MASTER, 1.0)

	# 3. Same-frame burst SFX stagger progressively and reset after burst window.
	if not audio.play_sfx(TactileAudio.TRANSIT_BURN) or audio.last_stagger_msec != 0:
		return "first burst sound should have stagger_ms=0, got %d" % audio.last_stagger_msec
	if not audio.play_sfx(TactileAudio.TICKER_BLIP) or audio.last_stagger_msec != TactileAudio.BURST_STAGGER_MSEC:
		return "second burst sound should stagger by %dms, got %d" % [TactileAudio.BURST_STAGGER_MSEC, audio.last_stagger_msec]
	if not audio.play_sfx(TactileAudio.ORDER_BUY) or audio.last_stagger_msec != TactileAudio.BURST_STAGGER_MSEC * 2:
		return "third burst sound should stagger by %dms, got %d" % [TactileAudio.BURST_STAGGER_MSEC * 2, audio.last_stagger_msec]
	audio.advance_time(0.05)
	if not audio.play_sfx(TactileAudio.KEY_CLICK_DOWN) or audio.last_stagger_msec != 0:
		return "post-window sound should reset stagger_ms to 0, got %d" % audio.last_stagger_msec
	return "ok"


func test_missing_sfx_arms_and_fade_to_zero_envelopes() -> String:
	var audio := TactileAudio.new()
	var fallback_wav: AudioStreamWAV = audio.get_or_generate_waveform("__UNKNOWN_TEST_FALLBACK__")

	# 1. KEY_CLICK_UP, ORDER_FILL, and ORDER_CANCEL must have dedicated non-fallback waveforms
	var new_ids: Array[String] = [
		TactileAudio.KEY_CLICK_UP,
		TactileAudio.ORDER_FILL,
		TactileAudio.ORDER_CANCEL,
	]
	var seen_data: Dictionary = {}
	for sid in new_ids:
		var wav: AudioStreamWAV = audio.get_or_generate_waveform(sid)
		if wav == null or wav.data.is_empty():
			return "%s waveform failed to generate" % sid
		if wav.loop_mode != AudioStreamWAV.LOOP_DISABLED:
			return "%s waveform must not loop" % sid
		if wav.data == fallback_wav.data:
			return "%s still uses fallback waveform" % sid
		if _pcm_rms(wav.data) < 500.0:
			return "%s RMS too low: %.1f" % [sid, _pcm_rms(wav.data)]
		for prev_id in seen_data:
			if wav.data == seen_data[prev_id]:
				return "%s and %s waveforms are identical" % [sid, prev_id]
		seen_data[sid] = wav.data

	# 2. All newly armed and envelope-patched waveforms must start/end smoothly at zero
	var envelope_ids: Array[String] = [
		TactileAudio.KEY_CLICK_DOWN,
		TactileAudio.KEY_CLICK_UP,
		TactileAudio.ORDER_FILL,
		TactileAudio.ORDER_CANCEL,
		TactileAudio.MARKET_BELL,
		TactileAudio.BARON_TAKEOVER,
		TactileAudio.ALARM_WARNING,
		"__UNKNOWN_TEST_FALLBACK__",
	]
	for sid in envelope_ids:
		var wav: AudioStreamWAV = audio.get_or_generate_waveform(sid)
		var count: int = wav.data.size() / 2
		if count < 50:
			return "%s waveform too short: %d" % [sid, count]
		var first_abs: int = absi(_sample_at(wav.data, 0))
		var last_abs: int = absi(_sample_at(wav.data, count - 1))
		if first_abs > 100 or last_abs > 100:
			return "%s missing attack/tail fade-to-zero envelope (first=%d last=%d)" % [sid, first_abs, last_abs]

	# 3. ALARM_WARNING must be phase-continuous across the 0.13s step
	var warn_wav: AudioStreamWAV = audio.get_or_generate_waveform(TactileAudio.ALARM_WARNING)
	var warn_count: int = warn_wav.data.size() / 2
	var max_warn_delta: int = 0
	var prev_w: int = _sample_at(warn_wav.data, 0)
	for i in range(1, warn_count):
		var cur_w: int = _sample_at(warn_wav.data, i)
		max_warn_delta = maxi(max_warn_delta, absi(cur_w - prev_w))
		prev_w = cur_w
	if max_warn_delta > 4500:
		return "ALARM_WARNING has phase/envelope step jump: max_delta=%d" % max_warn_delta
	if _pcm_rms(warn_wav.data) < 1000.0:
		return "ALARM_WARNING RMS too low: %.1f" % _pcm_rms(warn_wav.data)

	return "ok"


func test_settings_menu_and_round_pulse_sfx_wiring() -> String:
	var packed: PackedScene = load("res://scenes/main.tscn")
	var main: Variant = packed.instantiate()
	var rc := RunController.new(null, 42)
	main.initialize_systems(rc)
	var heard: Array = []
	main.tactile_audio.sound_played.connect(func(id, _bus, _db, _p): heard.append(id))

	# 1. round_advanced triggers round pulse unconditionally (onboarding == null).
	if main.onboarding != null:
		main.free()
		return "expected onboarding == null before enable_onboarding()"
	if not rc.round_advanced.is_connected(main.trigger_round_pulse):
		main.free()
		return "controller.round_advanced must connect to trigger_round_pulse unconditionally"
	rc.round_advanced.emit(1)
	if main.round_pulse_count != 1 or not heard.has(TactileAudio.ROUND_PULSE):
		main.free()
		return "round_advanced did not trigger round pulse without onboarding: count=%d heard=%s" % [main.round_pulse_count, str(heard)]

	# 2. Enabling onboarding does not double-fire trigger_round_pulse on round_advanced.
	heard.clear()
	main.tactile_audio.advance_time(1.0)
	main.enable_onboarding()
	rc.round_advanced.emit(2)
	if main.round_pulse_count != 2 or heard.count(TactileAudio.ROUND_PULSE) != 1:
		main.free()
		return "round_advanced double-fired with onboarding enabled: count=%d heard=%s" % [main.round_pulse_count, str(heard)]

	# 3. SettingsMenu SFX wired to MainScene.tactile_audio.
	if main.settings_menu.audio != main.tactile_audio:
		main.free()
		return "settings_menu.audio not wired to tactile_audio"
	heard.clear()
	main.tactile_audio.advance_time(1.0)
	main.settings_menu.open()
	if not heard.has(TactileAudio.MODAL_OPEN):
		main.free()
		return "SettingsMenu.open() did not play MODAL_OPEN: %s" % str(heard)
	heard.clear()
	main.tactile_audio.advance_time(1.0)
	main.settings_menu.move(1)
	if not heard.has(TactileAudio.NAV_TICK):
		main.free()
		return "SettingsMenu.move() did not play NAV_TICK: %s" % str(heard)
	heard.clear()
	main.tactile_audio.advance_time(1.0)
	main.settings_menu._change(1)
	if not heard.has(TactileAudio.KEY_CLICK_DOWN):
		main.free()
		return "SettingsMenu._change() did not play KEY_CLICK_DOWN: %s" % str(heard)
	heard.clear()
	main.tactile_audio.advance_time(1.0)
	main.settings_menu.close()
	if not heard.has(TactileAudio.MODAL_CLOSE):
		main.free()
		return "SettingsMenu.close() did not play MODAL_CLOSE: %s" % str(heard)

	main.free()
	return "ok"


func test_tactile_audio_synth_and_sync_buses() -> String:
	var direct_wav: AudioStreamWAV = TactileAudioSynth.generate_waveform(TactileAudio.MARKET_BELL, TactileAudio.STATION_AMBIENT_PROFILES)
	var audio := TactileAudio.new()
	var delegated_wav: AudioStreamWAV = audio.get_or_generate_waveform(TactileAudio.MARKET_BELL)
	if direct_wav.data != delegated_wav.data:
		return "TactileAudio.get_or_generate_waveform must match TactileAudioSynth.generate_waveform"
	if TactileAudioSynth.strip_station_prefix("Station_Mars") != "mars":
		return "strip_station_prefix failed for Station_Mars"
	if TactileAudioSynth.normalize_station_id("unknown", "luna", TactileAudio.STATION_AMBIENT_PROFILES) != "luna":
		return "normalize_station_id should fall back to luna"
	var silent_pcm: PackedByteArray = TactileAudioSynth.generate_station_ambient_pcm(TactileAudio.STATION_AMBIENT_PROFILES["earth"], 0.1, 0.0)
	if _pcm_rms(silent_pcm) != 0.0:
		return "zero bus_gain ambient PCM must be silent"
	# Verify static sync_audio_buses updates Alerts bus and skips unknown buses safely.
	var alerts_idx: int = AudioServer.get_bus_index(TactileAudio.BUS_ALERTS)
	TactileAudio.sync_audio_buses(
		{TactileAudio.BUS_ALERTS: 0.5, "NO_SUCH_BUS": 0.1},
		{TactileAudio.BUS_ALERTS: true, "NO_SUCH_BUS": true},
		[TactileAudio.BUS_ALERTS, "NO_SUCH_BUS"] as Array[String]
	)
	var ok: bool = true
	if alerts_idx >= 0:
		ok = AudioServer.is_bus_mute(alerts_idx) and absf(AudioServer.get_bus_volume_db(alerts_idx) - linear_to_db(0.5)) < 0.05
		AudioServer.set_bus_mute(alerts_idx, false)
		AudioServer.set_bus_volume_db(alerts_idx, 0.0)
	if not ok:
		return "TactileAudio.sync_audio_buses did not update Alerts bus"
	return "ok"


func test_five_sfx_phase_continuous_and_attack_tail_envelopes() -> String:
	var audio := TactileAudio.new()
	var limits: Dictionary = {
		TactileAudio.MODAL_OPEN: 5500,
		TactileAudio.MODAL_CLOSE: 4500,
		TactileAudio.ORDER_BUY: 6500,
		TactileAudio.ORDER_SELL: 5000,
		TactileAudio.TICKER_BLIP: 8000,
	}
	for sid in limits:
		var wav: AudioStreamWAV = audio.get_or_generate_waveform(sid)
		var count: int = wav.data.size() / 2
		if count < 100:
			return "%s waveform too short: %d samples" % [sid, count]
		var first_abs: int = absi(_sample_at(wav.data, 0))
		var last_abs: int = absi(_sample_at(wav.data, count - 1))
		if first_abs > 100 or last_abs > 100:
			return "%s missing smooth attack/tail envelope (first=%d last=%d)" % [sid, first_abs, last_abs]
		var max_delta: int = 0
		var prev: int = _sample_at(wav.data, 0)
		for i in range(1, count):
			var cur: int = _sample_at(wav.data, i)
			max_delta = maxi(max_delta, absi(cur - prev))
			prev = cur
		if max_delta > int(limits[sid]):
			return "%s has phase/envelope step jump: max_delta=%d > %d" % [sid, max_delta, int(limits[sid])]
		if _pcm_rms(wav.data) < 500.0:
			return "%s RMS too low after envelope fix: %.1f" % [sid, _pcm_rms(wav.data)]
	return "ok"


func test_ambient_and_priority_bypass_burst_stagger() -> String:
	var audio := TactileAudio.new()
	# Routine sound establishes burst window at t=0.
	if not audio.play_sfx(TactileAudio.TRANSIT_BURN) or audio.last_stagger_msec != 0:
		return "first routine sound should have stagger_ms=0"
	# Ambient pad and priority alarm must bypass burst stagger and not advance _burst_count.
	if not audio.play_sfx(TactileAudio.AMBIENT_EARTH) or audio.last_stagger_msec != 0:
		return "ambient pad should bypass burst stagger"
	if int(audio.recent_sound_events[0].get("stagger_ms", -1)) != 0:
		return "ambient event log should record stagger_ms=0"
	if not audio.play_sfx(TactileAudio.ALARM_CRITICAL) or audio.last_stagger_msec != 0:
		return "priority alarm should bypass burst stagger"
	if int(audio.recent_sound_events[0].get("stagger_ms", -1)) != 0:
		return "priority event log should record stagger_ms=0"
	# Next routine sound in the same window must be staggered by 1x (35ms), not 3x (105ms).
	if not audio.play_sfx(TactileAudio.TICKER_BLIP) or audio.last_stagger_msec != TactileAudio.BURST_STAGGER_MSEC:
		return "ambient/priority polluted _burst_count: got stagger_ms=%d expected %d" % [audio.last_stagger_msec, TactileAudio.BURST_STAGGER_MSEC]

	# Ambient pad at a fresh timestamp must not seed _last_any_played_msec.
	audio.advance_time(0.05)
	if not audio.play_sfx(TactileAudio.DRONE_TENSION) or audio.last_stagger_msec != 0:
		return "DRONE_TENSION should bypass burst stagger"
	if not audio.play_sfx(TactileAudio.ORDER_BUY) or audio.last_stagger_msec != 0:
		return "ambient pad polluted _last_any_played_msec: ORDER_BUY got stagger_ms=%d" % audio.last_stagger_msec

	# Priority alarm at a fresh timestamp must not seed _last_any_played_msec.
	audio.advance_time(0.05)
	if not audio.play_sfx(TactileAudio.MARKET_BELL) or audio.last_stagger_msec != 0:
		return "MARKET_BELL should bypass burst stagger"
	if not audio.play_sfx(TactileAudio.ORDER_SELL) or audio.last_stagger_msec != 0:
		return "priority sound polluted _last_any_played_msec: ORDER_SELL got stagger_ms=%d" % audio.last_stagger_msec
	return "ok"


func test_phasor_loop_continuity_and_lazy_docked_drone_synthesis() -> String:
	var audio := TactileAudio.new()
	var pads: Array[String] = [TactileAudio.DRONE_TENSION]
	for sid in TactileAudio.STATION_AMBIENT_SOUNDS:
		pads.append(sid)
	for sid in pads:
		var wav: AudioStreamWAV = audio.get_or_generate_waveform(sid)
		if wav == null or wav.data.size() != 44100:
			return "%s must be exactly 44100 bytes (1.0s 16-bit mono)" % sid
		if wav.loop_mode != AudioStreamWAV.LOOP_FORWARD or wav.loop_end != 22050:
			return "%s must loop forward over 22050 samples" % sid
		var count: int = wav.data.size() / 2
		var first_s: int = _sample_at(wav.data, 0)
		var last_s: int = _sample_at(wav.data, count - 1)
		var seam_delta: int = absi(first_s - last_s)
		if seam_delta > 2500:
			return "%s phasor loop seam discontinuity: first=%d last=%d delta=%d" % [sid, first_s, last_s, seam_delta]
		if _pcm_rms(wav.data) < 1000.0:
			return "%s phasor RMS too low: %.1f" % [sid, _pcm_rms(wav.data)]

	# Verify docked startup skips eager DRONE_TENSION synthesis.
	var packed: PackedScene = load("res://scenes/main.tscn")
	var main: Variant = packed.instantiate()
	main.start_new_run(42)
	main._setup_audio()
	var has_drone: bool = main.tactile_audio.cached_streams.has(TactileAudio.DRONE_TENSION)
	var has_mars: bool = main.tactile_audio.cached_streams.has(TactileAudio.AMBIENT_MARS)
	var stream_matches: bool = has_mars and main.drone_player.stream == main.tactile_audio.cached_streams[TactileAudio.AMBIENT_MARS]
	main.free()
	if has_drone:
		return "docked startup must not eagerly synthesize DRONE_TENSION"
	if not stream_matches:
		return "docked startup at Mars should synthesize and bind AMBIENT_MARS"
	return "ok"
