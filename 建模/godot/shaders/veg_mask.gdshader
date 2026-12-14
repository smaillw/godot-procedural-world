shader_type spatial;
// 叶片掩膜（2026-12-09）：给描边 pass 用的「叶/皮」二值图。
// 判据与树 shader（world_gen.gd 的 _tree_wind_shader_res）完全一致：
//   bark = step(COLOR.g, COLOR.r * 1.15) * (1 - step(0.62, |NORMAL.y|))
// 叶片写白、树皮写黑；只用于 1/4 分辨率掩膜视口，不进主画面。
render_mode unshaded, cull_disabled, fog_disabled, depth_draw_opaque;

varying float vny;   // 模型空间法线 y（树皮判据要排除朝上/朝下的叶面）

void vertex() {
	vny = NORMAL.y;
}

void fragment() {
	float bark = step(COLOR.g, COLOR.r * 1.15) * (1.0 - step(0.62, abs(vny)));
	ALBEDO = vec3(1.0 - bark);   // 叶=白 1.0，皮=黑 0.0
}
