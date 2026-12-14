// 角色专用着色：完全不吃世界光照，自己做「顶亮 / 侧中 / 底暗」的面片明暗。
//
// 为什么不用 StandardMaterial3D：
//   1. 世界环境光是常亮蓝色 (0.35,0.55,0.82)，暖色皮肤在背光面被压成暗紫，
//      实测逆光时整个角色近乎全黑（albedo 明明是对的）。
//   2. world_gen._apply_season_to_scene() 会按「mesh : surface」逐条把
//      StandardMaterial3D 的 albedo 乘季节色，同一个材质被多块方块引用时会被乘多次。
//      ShaderMaterial 不在它的处理范围内，天然免疫。
//   3. 即使写了自己的空间着色器，ALBEDO 仍会被光照/环境光二次相乘 ——
//      实测骨饰、眼白在世界的蓝色环境光下会被染成淡蓝（胸口几块「冰」）。
//      所以这里直接 unshaded：明暗全部自己算，颜色只由 tint 决定。
//
// 两种取色方式（同一个 shader 兼顾两套模型）：
//   use_tex = 1 → 采样角色图集（assets/tex/char_caveman_skin.png），UV 写在网格里
//   use_tex = 0 → 纯色 tint（旧色块模型的每块方块、以及颈/骨盆这类不计细节的小块）
//
// 做法：拿模型空间的世界法线（yaw 只绕 y 转，所以 y 分量是稳定的「朝上程度」）
// 算一个固定的明暗系数，每个面一个平值 —— 低模方块的每个面法线本来就独立，
// 出来就是 Minecraft 那种硬边明暗，不花也不脏。
shader_type spatial;
// 自建盒子的三角绕序不依赖 cull —— 直接关掉背面剔除，省得某几个面朝里看不见
render_mode unshaded, cull_disabled, depth_draw_opaque;

uniform vec4 tint_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
// 角色图集：filter_nearest 保证像素边缘硬，不被插值糊掉
uniform sampler2D albedo_tex : source_color, filter_nearest, repeat_disable;
uniform float use_tex = 0.0;
// alpha 小于这个值直接 discard：斗篷/腰布下缘的撕边全靠它镂空
uniform float alpha_cut = 0.5;
// 环境底：正面 = base + side*cos ≈ 0.99（约等于图集原色）
uniform float base_amt = 0.80;
// 顶面额外提亮量（天光打顶，方块风格的「上亮下暗」主要靠它）
uniform float top_amt = 0.24;
// 1.0 = 不做面片明暗，直接输出颜色（眼睛、骨饰这种小件用）
uniform float flat_amt = 0.0;
// 总增益。unshaded 下 ALBEDO 就是屏幕色，1.0 = 图集原色直出。
// 曾经用 0.18 是把它当「灯光强度」用了，结果角色只有图集亮度的 18%，整张脸偏灰。
uniform float out_gain = 1.0;

varying vec3 v_wn;

void vertex() {
	v_wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec4 tex = texture(albedo_tex, UV);
	if (use_tex > 0.5 && tex.a < alpha_cut) {
		discard;
	}
	vec3 base = mix(tint_color.rgb, tex.rgb * tint_color.rgb, step(0.5, use_tex));

	vec3 n = normalize(v_wn);
	// 朝上 1.0 → 侧面 ~0.78 → 朝下 ~0.78
	float up = clamp(n.y, -1.0, 1.0);
	float lit = base_amt + top_amt * max(0.0, up) - 0.06 * max(0.0, -up);
	// 侧面补一点方向差，免得四肢和躯干糊成一片。
	// 方向指向角色正面：模型正面朝局部 +Z，之前这里写成 -Z，等于把脸按到最暗的一档，
	// 结果是「顶面最亮、脸最灰」，和 Minecraft 正好相反。
	float side = clamp(dot(n, normalize(vec3(0.30, 0.0, 0.88))), -1.0, 1.0);
	lit += 0.22 * side;
	lit = clamp(lit, 0.32, 1.24);
	lit = mix(lit, 1.0, clamp(flat_amt, 0.0, 1.0));
	ALBEDO = base * lit * out_gain;
}
