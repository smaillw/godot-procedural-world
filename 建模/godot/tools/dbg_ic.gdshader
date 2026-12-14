shader_type spatial;
render_mode unshaded, cull_back;

// 诊断：COLOR 与 INSTANCE_CUSTOM 分别是什么
void fragment() {
	// 左半屏输出 COLOR，右半屏输出 INSTANCE_CUSTOM（通过 SCREEN_UV.x 判断）
	if (SCREEN_UV.x < 0.5) {
		ALBEDO = COLOR.rgb;
	} else {
		ALBEDO = INSTANCE_CUSTOM.rgb;
	}
}
