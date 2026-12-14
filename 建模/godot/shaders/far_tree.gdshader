// 远景低模树（150–360 m 环）专用：顶点色 + 手动收口的距离雾。
// 2026-12-08 缺陷 5：远景环原来吃引擎全量深度雾（fog_depth_end=200），
// 150 m 外树冠被雾洗成纯白，只剩描边黑线 → 读作「白模」。这里关掉引擎雾，
// 按距离把冠色和雾色按 haze_max 封顶混合：远树仍然是树（保留绿/冠色差），
// 但会随距离变灰，和远景地面接得上，不会变成一块块深绿色贴片。
shader_type spatial;
render_mode unshaded, fog_disabled, cull_disabled;

uniform vec3 haze_col : source_color = vec3(0.72, 0.74, 0.76);
uniform float haze_max : hint_range(0.0, 1.0) = 0.85;
uniform float haze_begin = 90.0;
uniform float haze_end = 320.0;
uniform vec3 cam_pos = vec3(0.0);

varying vec3 wpos;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	ALBEDO = COLOR.rgb;
	float d = distance(wpos, cam_pos);
	float k = smoothstep(haze_begin, haze_end, d) * haze_max;
	ALBEDO = mix(ALBEDO, haze_col, k);
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
}
