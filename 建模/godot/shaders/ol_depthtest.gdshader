shader_type canvas_item;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
void fragment() {
	float d = texture(depth_tex, SCREEN_UV).x;
	COLOR = vec4(vec3(d), 1.0);
}
