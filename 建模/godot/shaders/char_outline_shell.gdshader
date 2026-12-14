// 角色 / 生物专用描边 —— 反壳（inverted hull），不是全屏深度 pass。
//
// 为什么不复用 scripts/outline_pass.gd：
//   那条是全屏 Roberts 深度梯度，整个视口只有一档线宽，没有 per-object 掩码。
//   世界档 0.90 px 在 1600×1000 实机下只有约 1 px，MSAA 一解析就几乎看不见；
//   把它整体加粗会把石头/树/地面颗粒一起加粗。所以角色另走一条「每件一套壳」的路。
//
// 壳的几何由 scripts/char_outline.gd 在运行时从原网格复制：
//   顶点法线被替换成「邻面法线的最小二乘斜接方向」，于是
//   VERTEX += NORMAL * w 会让**每个面沿自身法线**正好外推 w。
//   立方体角落 |NORMAL| = √3，斜接点自然补上，不会在硬边处漏缝。
//
// 只画「背向镜头」那半壳 —— 判据用 CUSTOM0.gba 里存的面法线，不用 NORMAL
// （斜接在盒体角落是斜的，拿它判会把朝向镜头的面误判成背面，外推两像素后就
// 在身体表面拉出一块块墨色方块，看起来像"透视/穿模"）。cull_disabled 配合
// 片元丢弃，使这条描边完全不依赖顶点绕序（GLB 来源不一，绕序约定本来就乱）。
//
// 线宽按屏幕像素定（width_px），世界尺寸随视距换算 → 近处不糊、远处不断。
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, depth_draw_never,
		fog_disabled, specular_disabled;

// 屏幕像素宽（1080p 下的目标值）。见 OutlinePreset.CHARACTER 的取值理由。
uniform float width_px = 2.4;
// 墨色：与软档同一种近黑暖褐，避免纯黑边在暖土场景里发脏
uniform vec3 ink = vec3(0.081, 0.063, 0.049);
// 墨色整体倍率：夜间由 day_night 推送（见 char_outline.gd 的 set_ink_scale），
// 否则固定墨色会比压暗的角色表面更亮，轮廓读成一圈发光的暖边。
uniform float ink_scale = 1.0;
// 超过这个视距不再画壳（远景角色交给世界 depth pass，避免黑块）
uniform float max_dist = 40.0;
// 1 = 蒙皮壳：背面判定用 NORMAL（仅当引擎确实蒙皮 NORMAL 时可用，Godot 4.7 实测
//     NORMAL 未随骨骼变换，此档在偏离绑定的姿势下会整片误判——保留作对照）
// 2 = 蒙皮壳（默认推荐）：片元里用屏幕空间导数求真实面法线
//     （cross(dFdx, dFdy) 作用在蒙皮后的视空间位置上，对任何变换都正确）。
//     两半壳都外推，正半壳在片元丢弃。
uniform float use_normal_back = 0.0;
// 调试：1 = 全画不丢弃不外推（查壳几何/蒙皮完整性）
uniform float debug_full = 0.0;
// ---- 手绘墨线（2026-12-06）----
// 线宽抖动幅度：0 = 匀线（改前），0.3 = 在 [0.7, 1.3] 倍之间按模型空间低频噪声起伏。
// 匀线读成「机器描的边」，粗细不匀才像笔尖压出来的。噪声取模型空间顶点，
// 线粗跟着模型走，不随镜头游动。
uniform float wobble = 0.0;
// 下缘加重：朝下的面线更粗（饥荒的墨线在下缘/暗侧更重）。0 = 关。
uniform float under_bias = 0.0;

// 1 = 背向镜头（要画），0 = 朝向镜头（片元里丢掉）。mode 1 用。
varying float v_back;
// 视空间**面**法线：mode 0 在片元里按它判背面（每个三角形三个顶点同值，
// 插值后恒定，所以整片三角形要么全画要么全丢）。
varying vec3 v_fnview;
// 视空间位置（外推前），mode 2 的片元导数求法线用
varying vec3 v_vpos;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash12(i);
	float b = hash12(i + vec2(1.0, 0.0));
	float c = hash12(i + vec2(0.0, 1.0));
	float d = hash12(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

void vertex() {
	vec4 vpos = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	// 世界→像素的换算不去猜 PROJECTION_MATRIX 的元素含义（透视/正交/keep_aspect/
	// 反向 Z 每种组合下 [1][1] 的语义都不一样）。改成「实测法」：把顶点在视空间
	// 沿 Y 移 1 米，看它落在 NDC 上差多少。NDC 高度固定跨 2 个单位、对应
	// VIEWPORT_SIZE.y 像素 → 世界(米)/像素 = 2 / (|dNDC_y| * viewport_h)。
	vec4 clip_a = PROJECTION_MATRIX * vpos;
	vec4 clip_b = PROJECTION_MATRIX * (vpos + vec4(0.0, 1.0, 0.0, 0.0));
	float w_a = max(abs(clip_a.w), 1e-6);
	float w_b = max(abs(clip_b.w), 1e-6);
	float ndc_dy = abs(clip_b.y / w_b - clip_a.y / w_a);
	float world_per_px = 2.0 / (max(ndc_dy, 1e-6) * max(VIEWPORT_SIZE.y, 1.0));
	// 兜底上限：真出现极端投影也不让壳超过 3 cm/像素
	world_per_px = min(world_per_px, 0.03);
	// NORMAL 会被 ArrayMesh 上传时归一化，「未归一化斜接」的长度信息保不住，
	// 斜接长度改走 CUSTOM0.r（float 属性，不被归一化）。
	// 蒙皮平顶路径（use_normal_back=2）外推长度恒 1（面法线单位外推），
	// CUSTOM0.r 在蒙皮路径下实测会读到垃圾值（外推爆几十倍成幽灵壳）。
	float miter = 1.0;
	if (use_normal_back < 0.5) {
		miter = CUSTOM0.r > 0.001 ? CUSTOM0.r : 1.0;
	}
	// 面法线在模型空间，转到视空间判朝向：相机朝 -Z，法线 z 分量为负 = 背向镜头。
	// mode 2（蒙皮壳）在片元里用导数求，顶点阶段两半壳都外推。
	vec3 fn_model = CUSTOM0.gba;
	if (use_normal_back > 0.5 && use_normal_back < 1.5) {
		fn_model = NORMAL;
	}
	vec3 fn_view = (MODELVIEW_MATRIX * vec4(fn_model, 0.0)).xyz;
	if (dot(fn_model, fn_model) < 1e-6) {
		fn_view = (MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xyz;
	}
	if (use_normal_back > 1.5) {
		v_back = 1.0;
	} else {
		v_back = fn_view.z < 0.0 ? 1.0 : 0.0;
	}
	v_fnview = fn_view;
	v_vpos = vpos.xyz;
	// 静态壳：**两半壳都外推**，背面判定挪到片元（按面法线，整片三角形同判）。
	// 改前只有 v_back>0.5 的顶点外推，跨轮廓的三角形被拉成「一半外推一半不动」，
	// 片元再按插值后的 v_back 丢一半 —— 结果是线与身体轮廓之间漏出一条缝
	// （真实场景 6 px 线宽下能直接看到线浮在身体外面）。
	// 蒙皮平顶路径（mode 2）：偏移已在 CPU 建壳时烘进顶点（v + 面法线×世界宽度），
	// 跟随骨骼旋转，shader 不再外推——运行时的模型空间换算在蒙皮网格上不可靠。
	if (use_normal_back < 0.5 && debug_full < 0.5) {
		float wk = 1.0;
		if (wobble > 0.001) {
			float n = vnoise(VERTEX.xz * 7.0 + vec2(VERTEX.y * 5.0, VERTEX.y * 3.0));
			wk = mix(1.0 - wobble, 1.0 + wobble, n);
		}
		if (under_bias > 0.001) {
			wk *= 1.0 + under_bias * clamp(-fn_view.y / max(length(fn_view), 1e-4), 0.0, 1.0);
		}
		VERTEX += NORMAL * (width_px * world_per_px * miter * wk);
	}
}

void fragment() {
	float back = v_back;
	if (use_normal_back < 0.5) {
		// 静态壳：按面法线判（v_fnview 整片三角形恒定）
		back = v_fnview.z < 0.0 ? 1.0 : 0.0;
	} else if (use_normal_back > 1.5) {
		// 蒙皮壳：导数法线对蒙皮后的真实表面求，不受绑定姿势/蒙皮 NORMAL 问题影响。
		// Godot 视空间里正面朝向相机的三角形 cross(dFdx,dFdy).z < 0（实测翻转过符号）
		vec3 gn = normalize(cross(dFdx(v_vpos), dFdy(v_vpos)));
		back = gn.z > 0.0 ? 1.0 : 0.0;
	}
	if (back < 0.5 && debug_full < 0.5) {
		discard;
	}
	if (-VERTEX.z > max_dist) {
		discard;
	}
	ALBEDO = ink * ink_scale;
}
