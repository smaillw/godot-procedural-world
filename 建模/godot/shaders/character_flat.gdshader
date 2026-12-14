// 平版印刷：图集本身已经是「限量色 + 墨线」，这里只负责直出 + 极轻纸纹。
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_opaque;

uniform vec4 tint_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform float use_tex = 0.0;
uniform float alpha_cut = 0.42;
uniform float paper_grain = 0.02;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

void fragment() {
	vec4 tex = texture(albedo_tex, UV);
	if (use_tex > 0.5 && tex.a < alpha_cut) {
		discard;
	}
	vec3 base = mix(tint_color.rgb, tex.rgb * tint_color.rgb, step(0.5, use_tex));
	float g = hash21(floor(FRAGCOORD.xy * 0.5));
	ALBEDO = base * mix(1.0 - paper_grain, 1.0, g);
}
