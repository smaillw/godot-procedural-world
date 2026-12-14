shader_type spatial;
render_mode cull_disabled, specular_schlick_ggx;

uniform float rim_max = 8.4;
uniform float chop = 0.026;

void vertex() {
	float rr = length(VERTEX.xz) / rim_max;
	float k = clamp(1.0 - rr * rr, 0.0, 1.0);
	float w = sin(TIME * 1.15 + VERTEX.x * 1.9) + 0.8 * sin(TIME * 0.83 + VERTEX.z * 2.6);
	VERTEX.y += w * chop * k;
}

void fragment() {
	ALBEDO = COLOR.rgb;
	ROUGHNESS = 0.70;
	SPECULAR = 0.22;
	vec3 n = NORMAL;
	n.x += sin(TIME * 1.35 + VERTEX.x * 2.4 + VERTEX.z * 1.6) * 0.05;
	n.z += cos(TIME * 1.05 + VERTEX.z * 2.9 - VERTEX.x * 1.2) * 0.05;
	NORMAL = normalize(n);
}
