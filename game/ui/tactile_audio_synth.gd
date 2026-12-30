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


static func _tail_fade(i: int, sample_count: int, fade_samples: float, use_last_index: bool = true) -> float:
	var rem: int = (sample_count - 1 - i) if use_last_index else (sample_count - i)
	return minf(1.0, float(rem) / fade_samples)


static func _attack_decay_env(t: float, i: int, sample_count: int, attack_rate: float, decay_rate: float, fade_samples: float, use_last_index: bool = true) -> float:
	var attack: float = minf(1.0, t * attack_rate)
	var fade: float = _tail_fade(i, sample_count, fade_samples, use_last_index)
	return attack * exp(-t * decay_rate) * fade


## Synthesizes deterministic 16-bit mono PCM bytes for a station's orbital ambient profile (#220).
## Amplitude is scaled by `bus_gain` ([0.0..1.0]); values <= 0.0001 emit silence.
## Uses a 2-multiply trigonometric phasor recurrence per partial to avoid per-sample sin() calls.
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
	var partial_count: int = partials.size()
	var amp_scale: float = 16000.0 * bus_gain

	var re_a := PackedFloat64Array()
	var im_a := PackedFloat64Array()
	var ca := PackedFloat64Array()
	var sa := PackedFloat64Array()
	var re_b := PackedFloat64Array()
	var im_b := PackedFloat64Array()
	var cb := PackedFloat64Array()
	var sb := PackedFloat64Array()
	var w_half := PackedFloat64Array()
	re_a.resize(partial_count)
	im_a.resize(partial_count)
	ca.resize(partial_count)
	sa.resize(partial_count)
	re_b.resize(partial_count)
	im_b.resize(partial_count)
	cb.resize(partial_count)
	sb.resize(partial_count)
	w_half.resize(partial_count)

	for p_idx in range(partial_count):
		var f: float = float(partials[p_idx])
		var w: float = float(weights[p_idx]) if p_idx < weights.size() else 0.1
		var d_a: float = TAU * f / MIX_RATE_F
		var d_b: float = TAU * (f + detune) / MIX_RATE_F
		re_a[p_idx] = 1.0
		im_a[p_idx] = 0.0
		ca[p_idx] = cos(d_a)
		sa[p_idx] = sin(d_a)
		re_b[p_idx] = 1.0
		im_b[p_idx] = 0.0
		cb[p_idx] = cos(d_b)
		sb[p_idx] = sin(d_b)
		w_half[p_idx] = w * 0.5

	for i in range(sample_count):
		var v: float = 0.0
		for p_idx in range(partial_count):
			var ia: float = im_a[p_idx]
			var ib: float = im_b[p_idx]
			v += w_half[p_idx] * (ia + ib)
			var ra: float = re_a[p_idx]
			var c_a: float = ca[p_idx]
			var s_a: float = sa[p_idx]
			re_a[p_idx] = ra * c_a - ia * s_a
			im_a[p_idx] = ra * s_a + ia * c_a
			var rb: float = re_b[p_idx]
			var c_b: float = cb[p_idx]
			var s_b: float = sb[p_idx]
			re_b[p_idx] = rb * c_b - ib * s_b
			im_b[p_idx] = rb * s_b + ib * c_b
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
			raw_bytes.resize(sample_count * 2)
			var phase: float = 0.0
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var p := t / 0.075
				var freq := lerpf(140.0, 95.0, p)
				phase += TAU * freq / MIX_RATE_F
				var env := _attack_decay_env(t, i, sample_count, 400.0, 46.0, 110.0, false)
				var wave := 0.82 * sin(phase) + 0.18 * sin(phase * 2.0)
				var val: int = clampi(int(wave * env * 25000.0), -32767, 32767)
				raw_bytes[i * 2] = val & 0xFF
				raw_bytes[i * 2 + 1] = (val >> 8) & 0xFF
		TactileAudio.TAB_SWOOSH:
			# Crisp rising panel-slide swoosh (90ms, filtered noise + 320->740Hz body)
			sample_count = 1984
			raw_bytes.resize(sample_count * 2)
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
				var val: int = clampi(int(wave * env * 22000.0), -32767, 32767)
				raw_bytes[i * 2] = val & 0xFF
				raw_bytes[i * 2 + 1] = (val >> 8) & 0xFF
		TactileAudio.MODAL_OPEN:
			# Crisp ascending two-note fifth chime (110ms, G4 392Hz -> D5 587.33Hz), phase-continuous
			sample_count = 2425
			raw_bytes.resize(sample_count * 2)
			var phase: float = 0.0
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var second: bool = t >= 0.045
				var tn := t - (0.045 if second else 0.0)
				var freq := 587.33 if second else 392.0
				phase += TAU * freq / MIX_RATE_F
				var seg_fade := minf(1.0, maxf(0.0, 0.045 - tn) * 400.0) if not second else 1.0
				var env := _attack_decay_env(tn, i, sample_count, 500.0, 28.0, 110.0, true) * seg_fade
				var wave := 0.8 * sin(phase) + 0.2 * sin(phase * 2.0)
				var val: int = clampi(int(wave * env * 22000.0), -32767, 32767)
				raw_bytes[i * 2] = val & 0xFF
				raw_bytes[i * 2 + 1] = (val >> 8) & 0xFF
		TactileAudio.MODAL_CLOSE:
			# Crisp descending two-note fifth chime (100ms, C5 523.25Hz -> F4 349.23Hz), phase-continuous
			sample_count = 2205
			raw_bytes.resize(sample_count * 2)
			var phase: float = 0.0
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var second: bool = t >= 0.04
				var tn := t - (0.04 if second else 0.0)
				var freq := 349.23 if second else 523.25
				phase += TAU * freq / MIX_RATE_F
				var seg_fade := minf(1.0, maxf(0.0, 0.04 - tn) * 400.0) if not second else 1.0
				var env := _attack_decay_env(tn, i, sample_count, 500.0, 30.0, 110.0, true) * seg_fade
				var wave := 0.85 * sin(phase) + 0.15 * sin(phase * 2.0)
				var val: int = clampi(int(wave * env * 21000.0), -32767, 32767)
				raw_bytes[i * 2] = val & 0xFF
				raw_bytes[i * 2 + 1] = (val >> 8) & 0xFF
		TactileAudio.ORDER_BUY:
			# Affirmative ascending bid confirmation (130ms, C5 523.25Hz -> E5 659.25Hz), phase-continuous
			sample_count = 2866
			raw_bytes.resize(sample_count * 2)
			var phase: float = 0.0
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var second: bool = t >= 0.055
				var tn := t - (0.055 if second else 0.0)
				var freq := 659.25 if second else 523.25
				phase += TAU * freq / MIX_RATE_F
				var seg_fade := minf(1.0, maxf(0.0, 0.055 - tn) * 400.0) if not second else 1.0
				var env := _attack_decay_env(tn, i, sample_count, 600.0, 24.0, 140.0, true) * seg_fade
				var wave := 0.75 * sin(phase) + 0.25 * sin(phase * 2.0)
				var val: int = clampi(int(wave * env * 23500.0), -32767, 32767)
				raw_bytes[i * 2] = val & 0xFF
				raw_bytes[i * 2 + 1] = (val >> 8) & 0xFF
		TactileAudio.ORDER_SELL:
			# Grounded descending ask confirmation (130ms, E5 659.25Hz -> A4 440Hz + sub-octave body), phase-continuous
			sample_count = 2866
			raw_bytes.resize(sample_count * 2)
			var phase: float = 0.0
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var second: bool = t >= 0.055
				var tn := t - (0.055 if second else 0.0)
				var freq := 440.0 if second else 659.25
				phase += TAU * freq / MIX_RATE_F
				var seg_fade := minf(1.0, maxf(0.0, 0.055 - tn) * 400.0) if not second else 1.0
				var env := _attack_decay_env(tn, i, sample_count, 600.0, 24.0, 140.0, true) * seg_fade
				var wave := 0.8 * sin(phase) + 0.2 * sin(phase * 0.5)
				var val: int = clampi(int(wave * env * 23500.0), -32767, 32767)
				raw_bytes[i * 2] = val & 0xFF
				raw_bytes[i * 2 + 1] = (val >> 8) & 0xFF
		TactileAudio.ORDER_FILL:
			# Crisp ascending trade-fill triad chime (160ms, C5 -> E5 -> G5), phase-continuous
			sample_count = 3528
			raw_bytes.resize(sample_count * 2)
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
				var val: int = clampi(int(wave * env * 24000.0), -32767, 32767)
				raw_bytes[i * 2] = val & 0xFF
				raw_bytes[i * 2 + 1] = (val >> 8) & 0xFF
		TactileAudio.ORDER_CANCEL:
			# Muted descending double-blip (120ms, G4 -> D4), phase-continuous
			sample_count = 2646
			raw_bytes.resize(sample_count * 2)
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
				var val: int = clampi(int(wave * env * 19500.0), -32767, 32767)
				raw_bytes[i * 2] = val & 0xFF
				raw_bytes[i * 2 + 1] = (val >> 8) & 0xFF
		TactileAudio.TICKER_BLIP:
			# Crisp short GalNet data blip (24ms, E6 1320Hz + 1980Hz shimmer)
			sample_count = 529
			raw_bytes.resize(sample_count * 2)
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var attack := minf(1.0, t * 800.0)
				var env := attack * exp(-t * 160.0) * _tail_fade(i, sample_count, 60.0, true)
				var wave := 0.85 * sin(t * TAU * 1320.0) + 0.15 * sin(t * TAU * 1980.0)
				var val: int = clampi(int(wave * env * 19000.0), -32767, 32767)
				raw_bytes[i * 2] = val & 0xFF
				raw_bytes[i * 2 + 1] = (val >> 8) & 0xFF
		TactileAudio.ROUND_PULSE:
			# Tactile round commit double-pulse (80ms, 180Hz -> 270Hz), phase-continuous
			sample_count = 1764
			raw_bytes.resize(sample_count * 2)
			var phase: float = 0.0
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var second: bool = t >= 0.04
				var tn := t - (0.04 if second else 0.0)
				var freq := 270.0 if second else 180.0
				phase += TAU * freq / MIX_RATE_F
				var seg_fade := minf(1.0, maxf(0.0, 0.04 - tn) * 400.0)
				var env := _attack_decay_env(tn, i, sample_count, 400.0, 45.0, 110.0, true) * seg_fade
				var val: int = clampi(int(sin(phase) * env * 22000.0), -32767, 32767)
				raw_bytes[i * 2] = val & 0xFF
				raw_bytes[i * 2 + 1] = (val >> 8) & 0xFF
		TactileAudio.TRANSIT_BURN:
			# Orbital thruster ignition sweep (180ms, 110Hz -> 240Hz harmonic swell), phase-continuous
			sample_count = 3969
			raw_bytes.resize(sample_count * 2)
			var phase: float = 0.0
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var p := clampf(t / 0.18, 0.0, 1.0)
				var freq := 110.0 + 130.0 * p
				phase += TAU * freq / MIX_RATE_F
				var env := _attack_decay_env(t, i, sample_count, 250.0, 6.0, 160.0, true) * sin(p * PI)
				var wave := 0.7 * sin(phase) + 0.3 * sin(phase * 1.5)
				var val: int = clampi(int(wave * env * 22000.0), -32767, 32767)
				raw_bytes[i * 2] = val & 0xFF
				raw_bytes[i * 2 + 1] = (val >> 8) & 0xFF
		TactileAudio.PIRATE_RAID:
			# Interdiction dual-staccato siren pulse (200ms, 740Hz / 554Hz), phase-continuous
			sample_count = 4410
			raw_bytes.resize(sample_count * 2)
			var phase: float = 0.0
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var second: bool = t >= 0.10
				var tn := t - (0.10 if second else 0.0)
				var freq := 554.37 if second else 740.0
				phase += TAU * freq / MIX_RATE_F
				var seg_fade := minf(1.0, maxf(0.0, 0.10 - tn) * 300.0)
				var env := _attack_decay_env(tn, i, sample_count, 400.0, 18.0, 160.0, true) * seg_fade
				var val: int = clampi(int(sin(phase) * env * 23000.0), -32767, 32767)
				raw_bytes[i * 2] = val & 0xFF
				raw_bytes[i * 2 + 1] = (val >> 8) & 0xFF
		TactileAudio.BARON_TAKEOVER:
			# Hostile buyout major triad chord chime (320ms, A4 + C#5 + E5)
			sample_count = 7056
			raw_bytes.resize(sample_count * 2)
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var env := _attack_decay_env(t, i, sample_count, 400.0, 7.5, 240.0, true)
				var chord := (sin(t * TAU * 440.0) + sin(t * TAU * 554.37) + sin(t * TAU * 659.25)) / 3.0
				var val: int = clampi(int(chord * env * 26000.0), -32767, 32767)
				raw_bytes[i * 2] = val & 0xFF
				raw_bytes[i * 2 + 1] = (val >> 8) & 0xFF
		TactileAudio.KEY_CLICK_DOWN:
			# Sharp tactile attack click with fast exponential decay (15ms)
			sample_count = 330
			raw_bytes.resize(sample_count * 2)
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var env := _attack_decay_env(t, i, sample_count, 1200.0, 220.0, 66.0, true)
				var val: int = clampi(int(sin(t * TAU * 1800.0) * env * 24000.0), -32767, 32767)
				raw_bytes[i * 2] = val & 0xFF
				raw_bytes[i * 2 + 1] = (val >> 8) & 0xFF
		TactileAudio.KEY_CLICK_UP:
			# Short soft mechanical key release click (12ms, 1250Hz -> 920Hz)
			sample_count = 265
			raw_bytes.resize(sample_count * 2)
			var phase: float = 0.0
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var p := clampf(t / 0.012, 0.0, 1.0)
				var freq := lerpf(1250.0, 920.0, p)
				phase += TAU * freq / MIX_RATE_F
				var env := _attack_decay_env(t, i, sample_count, 1200.0, 240.0, 64.0, true)
				var val: int = clampi(int(sin(phase) * env * 16500.0), -32767, 32767)
				raw_bytes[i * 2] = val & 0xFF
				raw_bytes[i * 2 + 1] = (val >> 8) & 0xFF
		TactileAudio.MARKET_BELL:
			# Metallic dual-harmonic bell chime (880Hz + 1760Hz, 300ms)
			sample_count = 6615
			raw_bytes.resize(sample_count * 2)
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var env := _attack_decay_env(t, i, sample_count, 500.0, 8.0, 220.0, true)
				var wave := sin(t * TAU * 880.0) * 0.6 + sin(t * TAU * 1760.0) * 0.4
				var val: int = clampi(int(wave * env * 26000.0), -32767, 32767)
				raw_bytes[i * 2] = val & 0xFF
				raw_bytes[i * 2 + 1] = (val >> 8) & 0xFF
		TactileAudio.ALARM_CRITICAL:
			# One-shot emergency dual-tone pulse (120ms), phase-continuous with smooth attack/release
			sample_count = 2646
			raw_bytes.resize(sample_count * 2)
			var phase: float = 0.0
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var freq := 880.0 if (int(t * 16.0) % 2 == 0) else 660.0
				phase += TAU * freq / MIX_RATE_F
				var attack := minf(1.0, t * 400.0)
				var fade := _tail_fade(i, sample_count, 220.0, true)
				var val: int = clampi(int(sin(phase) * attack * fade * 22000.0), -32767, 32767)
				raw_bytes[i * 2] = val & 0xFF
				raw_bytes[i * 2 + 1] = (val >> 8) & 0xFF
		TactileAudio.ALARM_WARNING:
			# One-shot soft two-note rising chime (260ms): phase-continuous, gentler than critical pulse
			sample_count = 5733
			raw_bytes.resize(sample_count * 2)
			var phase: float = 0.0
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var second: bool = t >= 0.13
				var tn := t - (0.13 if second else 0.0)
				var freq := 660.0 if second else 523.25
				phase += TAU * freq / MIX_RATE_F
				var seg_fade := minf(1.0, maxf(0.0, 0.13 - tn) * 300.0) if not second else 1.0
				var env := _attack_decay_env(tn, i, sample_count, 400.0, 14.0, 220.0, true) * seg_fade
				var val: int = clampi(int(sin(phase) * env * 20000.0), -32767, 32767)
				raw_bytes[i * 2] = val & 0xFF
				raw_bytes[i * 2 + 1] = (val >> 8) & 0xFF
		TactileAudio.DRONE_TENSION:
			# Mid-range ambient pad: A3 + E4 + A4 (220 / 330 / 440 Hz), each paired with a
			# 1 Hz-detuned twin for a slow chorus. One second at 22050 Hz holds a whole number
			# of cycles of every partial (220..441 Hz), so the loop is seamless. Soft by design:
			# no harmonics above 441 Hz, no attack. Pitched per Doomsday stage via pitch_scale.
			# Uses 2-multiply trigonometric phasor recurrence per partial.
			sample_count = MIX_RATE
			raw_bytes.resize(sample_count * 2)
			stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
			stream.loop_begin = 0
			stream.loop_end = sample_count
			var d0: float = TAU * 220.0 / MIX_RATE_F
			var d1: float = TAU * 221.0 / MIX_RATE_F
			var d2: float = TAU * 330.0 / MIX_RATE_F
			var d3: float = TAU * 331.0 / MIX_RATE_F
			var d4: float = TAU * 440.0 / MIX_RATE_F
			var d5: float = TAU * 441.0 / MIX_RATE_F
			var c0: float = cos(d0)
			var s0: float = sin(d0)
			var r0: float = 1.0
			var i0: float = 0.0
			var c1: float = cos(d1)
			var s1: float = sin(d1)
			var r1: float = 1.0
			var i1: float = 0.0
			var c2: float = cos(d2)
			var s2: float = sin(d2)
			var r2: float = 1.0
			var i2: float = 0.0
			var c3: float = cos(d3)
			var s3: float = sin(d3)
			var r3: float = 1.0
			var i3: float = 0.0
			var c4: float = cos(d4)
			var s4: float = sin(d4)
			var r4: float = 1.0
			var i4: float = 0.0
			var c5: float = cos(d5)
			var s5: float = sin(d5)
			var r5: float = 1.0
			var i5: float = 0.0
			var nr: float = 0.0
			for i in range(sample_count):
				var v: float = 0.34 * (i0 + i1) + 0.22 * (i2 + i3) + 0.10 * (i4 + i5)
				nr = r0 * c0 - i0 * s0
				i0 = r0 * s0 + i0 * c0
				r0 = nr
				nr = r1 * c1 - i1 * s1
				i1 = r1 * s1 + i1 * c1
				r1 = nr
				nr = r2 * c2 - i2 * s2
				i2 = r2 * s2 + i2 * c2
				r2 = nr
				nr = r3 * c3 - i3 * s3
				i3 = r3 * s3 + i3 * c3
				r3 = nr
				nr = r4 * c4 - i4 * s4
				i4 = r4 * s4 + i4 * c4
				r4 = nr
				nr = r5 * c5 - i5 * s5
				i5 = r5 * s5 + i5 * c5
				r5 = nr
				var val: int = int(v * 0.5 * 18000.0)
				raw_bytes[i * 2] = val & 0xFF
				raw_bytes[i * 2 + 1] = (val >> 8) & 0xFF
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
			raw_bytes.resize(sample_count * 2)
			for i in range(sample_count):
				var t := float(i) / MIX_RATE_F
				var env := _attack_decay_env(t, i, sample_count, 1000.0, 120.0, 88.0, true)
				var val: int = clampi(int(sin(t * TAU * 1000.0) * env * 20000.0), -32767, 32767)
				raw_bytes[i * 2] = val & 0xFF
				raw_bytes[i * 2 + 1] = (val >> 8) & 0xFF

	# Only the ambient pads loop. Everything else, alerts included, plays once.
	if sound_id != TactileAudio.DRONE_TENSION and not TactileAudio.STATION_AMBIENT_SOUNDS.has(sound_id):
		stream.loop_mode = AudioStreamWAV.LOOP_DISABLED
	stream.data = raw_bytes
	return stream
