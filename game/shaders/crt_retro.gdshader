shader_type canvas_item;

// CRT Retro Shader for Agora Roguelike (Steam Deck 1280x800) (#23)
// Stylized retro-futuristic CRT scanlines, phosphor glow, curvature, and chromatic aberration.

uniform float scanline_count : hint_range(100.0, 1200.0, 10.0) = 400.0;
uniform float scanline_intensity : hint_range(0.0, 1.0, 0.05) = 0.12;
uniform float curvature : hint_range(0.0, 0.2, 0.005) = 0.01;
uniform float vignette_intensity : hint_range(0.0, 2.0, 0.05) = 0.4;
uniform float vignette_opacity : hint_range(0.0, 1.0, 0.05) = 0.25;
uniform float aberration_amount : hint_range(0.0, 0.02, 0.0002) = 0.0004;
uniform float phosphor_glow : hint_range(0.0, 1.0, 0.05) = 0.08;
uniform float flicker_speed : hint_range(0.0, 50.0, 1.0) = 15.0;
uniform float flicker_intensity : hint_range(0.0, 0.1, 0.005) = 0.015;
uniform float flicker_time = 0.0;
uniform vec4 phosphor_tint : source_color = vec4(1.0, 0.985, 0.96, 1.0);
uniform bool enabled = true;

vec2 curve(vec2 uv) {
	vec2 delta = uv - 0.5;
	float dist = dot(delta, delta);
	return uv + delta * dist * curvature * 4.0;
}

void fragment() {
	if (!enabled) {
		COLOR = texture(TEXTURE, UV);
	} else {
		vec2 curved_uv = curve(UV);

		// Smooth tube-edge feathering instead of a hard cutoff
		float edge_x = smoothstep(-0.004, 0.0, curved_uv.x) * (1.0 - smoothstep(1.0, 1.004, curved_uv.x));
		float edge_y = smoothstep(-0.004, 0.0, curved_uv.y) * (1.0 - smoothstep(1.0, 1.004, curved_uv.y));
		float edge_mask = edge_x * edge_y;

		if (edge_mask <= 0.0) {
			COLOR = vec4(0.0, 0.0, 0.0, 1.0);
		} else {
			vec2 clamped_uv = clamp(curved_uv, vec2(0.0), vec2(1.0));

			// Chromatic aberration (RGB split); skip offset taps when disabled and clamp inside [0, 1]
			vec4 center = texture(TEXTURE, clamped_uv);
			vec4 col = center;
			if (aberration_amount > 0.0) {
				vec2 uv_r = clamp(curved_uv + vec2(aberration_amount, 0.0), vec2(0.0), vec2(1.0));
				vec2 uv_b = clamp(curved_uv - vec2(aberration_amount, 0.0), vec2(0.0), vec2(1.0));
				float r = texture(TEXTURE, uv_r).r;
				float b = texture(TEXTURE, uv_b).b;
				col = vec4(r, center.g, b, center.a);
			}

			// Phosphor boost
			col.rgb += col.rgb * phosphor_glow;

			// Scanlines
			float scanline = sin(curved_uv.y * scanline_count * 3.14159265);
			scanline = (scanline + 1.0) * 0.5;
			col.rgb -= col.rgb * scanline * scanline_intensity;

			// Subtle high-frequency flicker (wrapped phase prevents precision loss over long runs)
			if (flicker_intensity > 0.0) {
				float flicker = sin(mod(flicker_time * flicker_speed, 6.2831853)) * flicker_intensity;
				col.rgb += col.rgb * flicker;
			}

			// Edge vignette (16.0 keeps center = 1.0)
			vec2 vig_uv = clamped_uv * (1.0 - clamped_uv.yx);
			float vig = vig_uv.x * vig_uv.y * 16.0;
			vig = clamp(pow(max(vig, 1e-5), vignette_intensity), 0.0, 1.0);
			col.rgb = mix(col.rgb * vig, col.rgb, 1.0 - vignette_opacity);

			// Phosphor monitor tint
			col.rgb *= phosphor_tint.rgb;

			COLOR = vec4(col.rgb * edge_mask, mix(1.0, col.a, edge_mask));
		}
	}
}
