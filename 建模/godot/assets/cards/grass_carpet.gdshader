// P1.7 贴合地形的草地层：每 chunk 一张跟随 ground_h 的网格，
// 顶点 alpha 来自世界生成期的草地门禁；颜色由「亮草底色 + 低频斑驳 + 高频叶感」合成。
// 注意：顶点色 RGB 必须保持白色 —— Godot 会把顶点色乘进 ALBEDO，
// 之前直接塞地形色导到二次相乘，整片草发黑。
shader_type spatial;
render_mode unshaded, cull_disabled;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 tint : source_color = vec3(1.0, 1.02, 0.90);
uniform float tile = 1.9;
uniform float bright = 1.0;
uniform float detail = 1.0;

varying vec3 v_wpos;

void vertex() {
	v_wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 tex = texture(albedo_tex, v_wpos.xz / tile).rgb;
	vec3 tex2 = texture(albedo_tex, v_wpos.xz / (tile * 2.7) + vec2(0.37, 0.61)).rgb;
	vec3 macro = texture(albedo_tex, v_wpos.xz / 13.0).rgb;
	// 用 sqrt 近似感知亮度：纹理是 sRGB→线性采样，直接拿线性值当亮度会把远景整体压黑。
	float lum = sqrt(clamp(dot(tex, vec3(0.299, 0.587, 0.114)) * 0.65 + dot(tex2, vec3(0.299, 0.587, 0.114)) * 0.35, 0.0, 1.0));
	float ml = sqrt(clamp(dot(macro, vec3(0.299, 0.587, 0.114)), 0.0, 1.0));
	// 低频斑驳负责大块明暗（近黄绿/背光深绿），高频叶感负责细碎质感。
	vec3 dark = vec3(0.065, 0.105, 0.025);
	vec3 light = vec3(0.105, 0.150, 0.045);
	vec3 base = mix(dark, light, smoothstep(0.20, 0.55, ml));
	float d = clamp((lum - 0.36) * 2.4, -0.30, 0.55);
	base *= 1.0 + d * detail;
	ALBEDO = clamp(base * tint * bright, 0.0, 1.0);
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	ALPHA = COLOR.a;
	ALPHA_SCISSOR_THRESHOLD = 0.45;
}
