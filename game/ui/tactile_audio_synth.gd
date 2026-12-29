class_name TactileAudioSynth
extends RefCounted
## Procedural PCM waveform and station ambient synthesis extracted from TactileAudio (#268).
##
## Pure static helpers with zero mutable state and zero external asset dependencies.
## All waveforms are 16-bit mono signed little-endian PCM at MIX_RATE (22050 Hz).

const MIX_RATE: int = 22050
const MIX_RATE_F: float = 22050.0


## Strips known station prefixes (`station_`, `card_`, `ambient_`) and lowercases.
static func strip_station_prefix(station_id: String) -> String:
	var norm: String = station_id.strip_edges().to_lower()
	if norm.begins_with("station_"):
		return norm.substr(8)
	if norm.begins_with("card_"):
		return norm.substr(5)
	if norm.begins_with("ambient_"):
		return norm.substr(8)
	return norm


## Normalizes `station_id` against `profiles`, falling back to `fallback_station` or `"earth"`.
static func normalize_station_id(station_id: String, fallback_station: String, profiles: Dictionary) -> String:
	var norm: String = strip_station_prefix(station_id) if not station_id.is_empty() else fallback_station
	if not profiles.has(norm):
		norm = fallback_station if profiles.has(fallback_station) else "earth"
	return norm


static func _append_pcm16(raw_bytes: PackedByteArray, val: int) -> void:
	raw_bytes.append(val & 0xFF)
	raw_bytes.append((val >> 8) & 0xFF)


static func _append_clamped_sample(raw_bytes: PackedByteArray, sample: float, amp: float) -> void:
	_append_pcm16(raw_bytes, clampi(int(sample * amp), -32767, 32767))


static func _tail_fade(i: int, sample_count: int, fade_samples: float, use_last_index: bool = true) -> float:
	var rem: int = (sample_count - 1 - i) if use_last_index else (sample_count - i)
	return minf(1.0, float(rem) / fade_samples)


static func _attack_decay_env(t: float, i: int, sample_count: int, attack_rate: float, decay_rate: float, fade_samples: float, use_last_index: bool = true) -> float:
	var attack: float = minf(1.0, t * attack_rate)
	var fade: float = _tail_fade(i, sample_count, fade_samples, use_last_index)
	return attack * exp(-t * decay_rate) * fade


## Synthesizes deterministic 16-bit mono PCM bytes for a station's orbital ambient profile (#220).
## Amplitude is scaled by `bus_gain` ([0.0..1.0]); values <= 0.0001 emit silence.
static func generate_station_ambient_pcm(profile: Dictionary, duration_sec: float = 1.0, bus_gain: float = 1.0) -> PackedByteArray:
	var sample_count: int = maxi(2, int(round(clampf(duration_sec, 0.05, 10.0) * MIX_RATE_F)))
	var raw_bytes := PackedByteArray()
	raw_bytes.resize(sample_count * 2)
	if bus_gain <= 0.0001:
		raw_bytes.fill(0)
		return raw_bytes
	var partials: Array = profile.get("partials_hz", [220.0, 330.0, 440.0])
	var weights: Array = profile.get("weights", [0.34, 0.22, 0.10])
	var detune: float = float(profile.get("detune_hz", 1.0))
	var amp_scale: float = 16000.0 * bus_gain
	for i in range(sample_count):
		var t: float = float(i) / MIX_RATE_F
		var v: float = 0.0
		for p_idx in range(partials.size()):
			var f: float = float(partials[p_idx])
			var w: float = float(weights[p_idx]) if p_idx < weights.size() else 0.1
			v += w * 0.5 * (sin(t * TAU * f) + sin(t * TAU * (f + detune)))
		var val: int = clampi(int(v * amp_scale), -32767, 32767)
		raw_bytes[i * 2] = val & 0xFF
		raw_bytes[i * 2 + 1] = (val >> 8) & 0xFF
	return raw_bytes


## Synthesizes a self-contained AudioStreamWAV for `sound_id` using `station_profiles` for ambient pads.
static func generate_waveform(sound_id: String, station_profiles: Dictionary = {}) -> AudioStreamWAV:
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = MIX_RATE
	stream.stereo = false

	var sample_count: int = 1102 # ~50ms
	var raw_bytes := PackedByteArray()

	match sound_id:
		TactileAudio.NAV_BUMP:
			# Low muted thud dropping 140Hz -> 95Hz (75ms)
			sample_count = 1654
			var phase: float = 0.0
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var p := t / 0.075
				var freq := lerpf(140.0, 95.0, p)
				phase += TAU * freq / MIX_RATE_F
				var env := _attack_decay_env(t, i, sample_count, 400.0, 46.0, 110.0, false)
				var wave := 0.82 * sin(phase) + 0.18 * sin(phase * 2.0)
				_append_clamped_sample(raw_bytes, wave * env, 25000.0)
		TactileAudio.TAB_SWOOSH:
			# Crisp rising panel-slide swoosh (90ms, filtered noise + 320->740Hz body)
			sample_count = 1984
			var phase: float = 0.0
			var lp: float = 0.0
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var p := t / 0.09
				var freq := lerpf(320.0, 740.0, p)
				phase += TAU * freq / MIX_RATE_F
				var h := sin(float(i + 1) * 12.9898) * 43758.5453
				var noise := (h - floorf(h)) * 2.0 - 1.0
				var alpha := lerpf(0.12, 0.42, p)
				lp += alpha * (noise - lp)
				var env := sin(p * PI) * exp(-t * 8.0)
				var wave := 0.55 * lp + 0.45 * sin(phase)
				_append_clamped_sample(raw_bytes, wave * env, 22000.0)
		TactileAudio.MODAL_OPEN:
			# Crisp ascending two-note fifth chime (110ms, G4 392Hz -> D5 587.33Hz)
			sample_count = 2425
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var second: bool = t >= 0.045
				var tn := t - (0.045 if second else 0.0)
				var freq := 587.33 if second else 392.0
				var env := _attack_decay_env(tn, i, sample_count, 500.0, 28.0, 110.0, false)
				var wave := 0.8 * sin(t * TAU * freq) + 0.2 * sin(t * TAU * freq * 2.0)
				_append_clamped_sample(raw_bytes, wave * env, 22000.0)
		TactileAudio.MODAL_CLOSE:
			# Crisp descending two-note fifth chime (100ms, C5 523.25Hz -> F4 349.23Hz)
			sample_count = 2205
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var second: bool = t >= 0.04
				var tn := t - (0.04 if second else 0.0)
				var freq := 349.23 if second else 523.25
				var env := _attack_decay_env(tn, i, sample_count, 500.0, 30.0, 110.0, false)
				var wave := 0.85 * sin(t * TAU * freq) + 0.15 * sin(t * TAU * freq * 2.0)
				_append_clamped_sample(raw_bytes, wave * env, 21000.0)
		TactileAudio.ORDER_BUY:
			# Affirmative ascending bid confirmation (130ms, C5 523.25Hz -> E5 659.25Hz)
			sample_count = 2866
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var second: bool = t >= 0.055
				var tn := t - (0.055 if second else 0.0)
				var freq := 659.25 if second else 523.25
				var env := _attack_decay_env(tn, i, sample_count, 600.0, 24.0, 140.0, false)
				var wave := 0.75 * sin(t * TAU * freq) + 0.25 * sin(t * TAU * freq * 2.0)
				_append_clamped_sample(raw_bytes, wave * env, 23500.0)
		TactileAudio.ORDER_SELL:
			# Grounded descending ask confirmation (130ms, E5 659.25Hz -> A4 440Hz + sub-octave body)
			sample_count = 2866
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var second: bool = t >= 0.055
				var tn := t - (0.055 if second else 0.0)
				var freq := 440.0 if second else 659.25
				var env := _attack_decay_env(tn, i, sample_count, 600.0, 24.0, 140.0, false)
				var wave := 0.8 * sin(t * TAU * freq) + 0.2 * sin(t * TAU * freq * 0.5)
				_append_clamped_sample(raw_bytes, wave * env, 23500.0)
		TactileAudio.ORDER_FILL:
			# Crisp ascending trade-fill triad chime (160ms, C5 -> E5 -> G5), phase-continuous
			sample_count = 3528
			var phase: float = 0.0
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var seg: int = 0 if t < 0.05 else (1 if t < 0.10 else 2)
				var seg_start: float = 0.0 if seg == 0 else (0.05 if seg == 1 else 0.10)
				var tn := t - seg_start
				var freq := 523.25 if seg == 0 else (659.25 if seg == 1 else 783.99)
				phase += TAU * freq / MIX_RATE_F
				var seg_fade := minf(1.0, maxf(0.0, 0.05 - tn) * 400.0) if seg < 2 else 1.0
				var env := _attack_decay_env(tn, i, sample_count, 500.0, 22.0 if seg < 2 else 16.0, 180.0, true) * seg_fade
				var wave := 0.78 * sin(phase) + 0.22 * sin(phase * 2.0)
				_append_clamped_sample(raw_bytes, wave * env, 24000.0)
		TactileAudio.ORDER_CANCEL:
			# Muted descending double-blip (120ms, G4 -> D4), phase-continuous
			sample_count = 2646
			var phase: float = 0.0
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var second: bool = t >= 0.06
				var tn := t - (0.06 if second else 0.0)
				var freq := 293.66 if second else 392.0
				phase += TAU * freq / MIX_RATE_F
				var seg_fade := minf(1.0, maxf(0.0, 0.052 - tn) * 400.0) if not second else 1.0
				var env := _attack_decay_env(tn, i, sample_count, 450.0, 36.0, 160.0, true) * seg_fade
				var wave := 0.9 * sin(phase) + 0.1 * sin(phase * 0.5)
				_append_clamped_sample(raw_bytes, wave * env, 19500.0)
		TactileAudio.TICKER_BLIP:
			# Crisp short GalNet data blip (24ms, E6 1320Hz + 1980Hz shimmer)
			sample_count = 529
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var env := exp(-t * 160.0) * _tail_fade(i, sample_count, 60.0, false)
				var wave := 0.85 * sin(t * TAU * 1320.0) + 0.15 * sin(t * TAU * 1980.0)
				_append_clamped_sample(raw_bytes, wave * env, 19000.0)
		TactileAudio.ROUND_PULSE:
			# Tactile round commit double-pulse (80ms, 180Hz -> 270Hz), phase-continuous
			sample_count = 1764
			var phase: float = 0.0
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var second: bool = t >= 0.04
				var tn := t - (0.04 if second else 0.0)
				var freq := 270.0 if second else 180.0
				phase += TAU * freq / MIX_RATE_F
				var seg_fade := minf(1.0, maxf(0.0, 0.04 - tn) * 400.0)
				var env := _attack_decay_env(tn, i, sample_count, 400.0, 45.0, 110.0, true) * seg_fade
				_append_clamped_sample(raw_bytes, sin(phase) * env, 22000.0)
		TactileAudio.TRANSIT_BURN:
			# Orbital thruster ignition sweep (180ms, 110Hz -> 240Hz harmonic swell), phase-continuous
			sample_count = 3969
			var phase: float = 0.0
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var p := clampf(t / 0.18, 0.0, 1.0)
				var freq := 110.0 + 130.0 * p
				phase += TAU * freq / MIX_RATE_F
				var env := _attack_decay_env(t, i, sample_count, 250.0, 6.0, 160.0, true) * sin(p * PI)
				var wave := 0.7 * sin(phase) + 0.3 * sin(phase * 1.5)
				_append_clamped_sample(raw_bytes, wave * env, 22000.0)
		TactileAudio.PIRATE_RAID:
			# Interdiction dual-staccato siren pulse (200ms, 740Hz / 554Hz), phase-continuous
			sample_count = 4410
			var phase: float = 0.0
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var second: bool = t >= 0.10
				var tn := t - (0.10 if second else 0.0)
				var freq := 554.37 if second else 740.0
				phase += TAU * freq / MIX_RATE_F
				var seg_fade := minf(1.0, maxf(0.0, 0.10 - tn) * 300.0)
				var env := _attack_decay_env(tn, i, sample_count, 400.0, 18.0, 160.0, true) * seg_fade
				_append_clamped_sample(raw_bytes, sin(phase) * env, 23000.0)
		TactileAudio.BARON_TAKEOVER:
			# Hostile buyout major triad chord chime (320ms, A4 + C#5 + E5)
			sample_count = 7056
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var env := _attack_decay_env(t, i, sample_count, 400.0, 7.5, 240.0, true)
				var chord := (sin(t * TAU * 440.0) + sin(t * TAU * 554.37) + sin(t * TAU * 659.25)) / 3.0
				_append_clamped_sample(raw_bytes, chord * env, 26000.0)
		TactileAudio.KEY_CLICK_DOWN:
			# Sharp tactile attack click with fast exponential decay (15ms)
			sample_count = 330
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var env := _attack_decay_env(t, i, sample_count, 1200.0, 220.0, 66.0, true)
				_append_clamped_sample(raw_bytes, sin(t * TAU * 1800.0) * env, 24000.0)
		TactileAudio.KEY_CLICK_UP:
			# Short soft mechanical key release click (12ms, 1250Hz -> 920Hz)
			sample_count = 265
			var phase: float = 0.0
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var p := clampf(t / 0.012, 0.0, 1.0)
				var freq := lerpf(1250.0, 920.0, p)
				phase += TAU * freq / MIX_RATE_F
				var env := _attack_decay_env(t, i, sample_count, 1200.0, 240.0, 64.0, true)
				_append_clamped_sample(raw_bytes, sin(phase) * env, 16500.0)
		TactileAudio.MARKET_BELL:
			# Metallic dual-harmonic bell chime (880Hz + 1760Hz, 300ms)
			sample_count = 6615
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var env := _attack_decay_env(t, i, sample_count, 500.0, 8.0, 220.0, true)
				var wave := sin(t * TAU * 880.0) * 0.6 + sin(t * TAU * 1760.0) * 0.4
				_append_clamped_sample(raw_bytes, wave * env, 26000.0)
		TactileAudio.ALARM_CRITICAL:
			# One-shot emergency dual-tone pulse (120ms), phase-continuous with smooth attack/release
			sample_count = 2646
			var phase: float = 0.0
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var freq := 880.0 if (int(t * 16.0) % 2 == 0) else 660.0
				phase += TAU * freq / MIX_RATE_F
				var attack := minf(1.0, t * 400.0)
				var fade := _tail_fade(i, sample_count, 220.0, true)
				_append_clamped_sample(raw_bytes, sin(phase) * attack * fade, 22000.0)
		TactileAudio.ALARM_WARNING:
			# One-shot soft two-note rising chime (260ms): phase-continuous, gentler than critical pulse
			sample_count = 5733
			var phase: float = 0.0
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var second: bool = t >= 0.13
				var tn := t - (0.13 if second else 0.0)
				var freq := 660.0 if second else 523.25
				phase += TAU * freq / MIX_RATE_F
				var seg_fade := minf(1.0, maxf(0.0, 0.13 - tn) * 300.0) if not second else 1.0
				var env := _attack_decay_env(tn, i, sample_count, 400.0, 14.0, 220.0, true) * seg_fade
				_append_clamped_sample(raw_bytes, sin(phase) * env, 20000.0)
		TactileAudio.DRONE_TENSION:
			# Mid-range ambient pad: A3 + E4 + A4 (220 / 330 / 440 Hz), each paired with a
			# 1 Hz-detuned twin for a slow chorus. One second at 22050 Hz holds a whole number
			# of cycles of every partial (220..441 Hz), so the loop is seamless. Soft by design:
			# no harmonics above 441 Hz, no attack. Pitched per Doomsday stage via pitch_scale.
			sample_count = MIX_RATE
			stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
			stream.loop_begin = 0
			stream.loop_end = sample_count
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var v := 0.0
				v += 0.34 * (sin(t * TAU * 220.0) + sin(t * TAU * 221.0))
				v += 0.22 * (sin(t * TAU * 330.0) + sin(t * TAU * 331.0))
				v += 0.10 * (sin(t * TAU * 440.0) + sin(t * TAU * 441.0))
				_append_pcm16(raw_bytes, int(v * 0.5 * 18000.0))
		TactileAudio.AMBIENT_EARTH, TactileAudio.AMBIENT_LUNA, TactileAudio.AMBIENT_MARS, TactileAudio.AMBIENT_CERES:
			sample_count = MIX_RATE
			stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
			stream.loop_begin = 0
			stream.loop_end = sample_count
			var st_key: String = strip_station_prefix(sound_id)
			var prof: Dictionary = station_profiles.get(st_key, station_profiles.get("earth", {}))
			raw_bytes = generate_station_ambient_pcm(prof, 1.0, 1.0)
		_:
			# Default navigation blip (1000Hz, 20ms)
			sample_count = 441
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var env := _attack_decay_env(t, i, sample_count, 1000.0, 120.0, 88.0, true)
				_append_clamped_sample(raw_bytes, sin(t * TAU * 1000.0) * env, 20000.0)

	# Only the ambient pads loop. Everything else, alerts included, plays once.
	if sound_id != TactileAudio.DRONE_TENSION and not TactileAudio.STATION_AMBIENT_SOUNDS.has(sound_id):
		stream.loop_mode = AudioStreamWAV.LOOP_DISABLED
	stream.data = raw_bytes
	return stream
