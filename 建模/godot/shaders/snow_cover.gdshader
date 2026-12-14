shader_type spatial;
render_mode cull_back, diffuse_lambert;

uniform vec3 tint : source_color = vec3(1.0);
uniform float snow_amt = 0.0;
uniform vec3 snow_color : source_color = vec3(0.86, 0.89, 0.93);

varying vec3 wnorm;

void vertex() {
	wnorm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec3 base = COLOR.rgb * tint;
	// 越朝上越容易积雪
	float up = clamp(wnorm.y, 0.0, 1.0);
	float s = smoothstep(0.30, 0.92, up) * snow_amt;
	ALBEDO = mix(base, snow_color, clamp(s, 0.0, 0.92));
	ROUGHNESS = mix(1.0, 0.72, s);
	SPECULAR = 0.05;
}
