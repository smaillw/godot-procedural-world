// P1 / P1.6 实心扇面草卡：P1 的覆盖率来自连续扇面，而不是贴图 alpha。
// tex_mix=0 → P1 纯扇面；tex_mix=1 → P1.6 扇面 × 草地质感贴图。
// depth_draw_never：不参与全屏描边；扇面边缘用内置墨边压暗。
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform sampler2D grass_tex : source_color, filter_linear, repeat_enable;
uniform float tex_mix = 1.0;
uniform float variant = 0.0;
uniform vec3 tint : source_color = vec3(1.0);

varying vec2 v_uv;
varying vec3 v_wpos;

void vertex() {
	v_uv = UV;
	v_wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float sd_seg(vec2 p, vec2 a, vec2 b, float r) {
	vec2 pa = p - a;
	vec2 ba = b - a;
	float h = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-6), 0.0, 1.0);
	return length(pa - ba * h) - r;
}

void fragment() {
	vec2 p = v_uv * 2.0 - 1.0;
	float seed = fract(sin(dot(v_wpos.xz, vec2(12.9898, 78.233))) * 43758.5453);
	float mask = 0.0;
	float edge = 0.0;
	for (int i = 0; i < 16; i++) {
		float t = float(i) / 15.0;
		// 根部收在中间，梢部向两侧扇开；每根长短/弯曲/宽度随实例种子变化。
		vec2 a = vec2((t - 0.5) * 0.58 + (seed - 0.5) * 0.12, -0.95);
		vec2 b = vec2((t - 0.5) * 1.72 + sin(t * 6.283 + variant * 2.1 + seed * 3.0) * 0.10,
				0.86 - abs(t - 0.5) * (0.16 + 0.10 * sin(variant * 1.7))
				+ (seed - 0.5) * 0.18);
		float w = (0.020 + 0.012 * sin(t * 3.1416 + variant * 1.3)) * (0.8 + seed * 0.4);
		float d = sd_seg(p, a, b, w);
		mask = max(mask, 1.0 - smoothstep(-0.010, 0.010, d));
		edge = max(edge, 1.0 - smoothstep(0.0, 0.030, abs(d)));
	}
	if (mask < 0.5) {
		discard;
	}
	float uy = 1.0 - v_uv.y;
	vec3 root = vec3(0.040, 0.070, 0.015);
	vec3 mid = vec3(0.200, 0.320, 0.070);
	vec3 top = vec3(0.480, 0.600, 0.200);
	vec3 col = mix(root, mid, smoothstep(0.0, 0.52, uy));
	col = mix(col, top, smoothstep(0.52, 1.0, uy));
	// 贴图只做明暗/笔触，不改变扇面的覆盖。
	vec3 tex = texture(grass_tex, v_uv * vec2(2.2, 1.1) + vec2(variant * 0.31, 0.0)).rgb;
	col *= mix(vec3(1.0), 0.80 + tex * 0.40, tex_mix);
	// 内置墨边，替代全屏描边。
	col *= 1.0 - 0.32 * edge;
	ALBEDO = col * tint;
	ALPHA = 1.0;
}
