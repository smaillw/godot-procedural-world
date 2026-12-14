shader_type spatial;
render_mode cull_disabled, depth_draw_opaque, diffuse_burley, specular_disabled;

// 方块兽皮肤：花纹 + 毛噪全部在片元里程序化计算。
//
// 为什么不在顶点上做：
//   低模每个面就是一大块（躯干盒子只有 6 个面），按面换色最多得到「半个身子
//   另一个颜色」；把面切碎成小格又会在斜面上留下一片三角碎片。
//   改写片元后，花纹边界由插值算出来，天然是像素级干净的，而且不占额外面数。
//
// 坐标约定（和 creature.gd 里的模型一致：+Y 上、+Z 朝头）：
//   ny  0 底 .. 1 顶        nz  0 尾 .. 1 鼻尖      nx  -1 左 .. 1 右
//   身体/腿用「整只身体」的包围盒，头用「头自身」的包围盒（头是独立网格，
//   它在身体空间里已经偏到最前面，拿身体包围盒归一化会全部糊在 nz≈1）。

uniform vec4 base_tint : source_color = vec4(1.0, 1.0, 1.0, 1.0);
// 奶油色（浅腹/口鼻/白斑）。0.88 的老值在平涂受光下直接过曝成一片死白，
// 压到 0.74 才读得出「脏米色」。
uniform vec4 cream : source_color = vec4(0.74, 0.68, 0.54, 1.0);
uniform int kind = 0;          // 0 鹿   1 野猪   2 狼
uniform int style = 1;         // 1 大色块   2 细碎斑点
uniform float pat_mix = 1.0;   // 0 = 关闭花纹（调试用）
// 1 = 走「重新建模」那套花纹（按部件 + 法线朝向，不依赖旧模型的包围盒分带）。
uniform float grot = 0.0;
// 放样件（creature.gd 的 _loft_material）置 1：程序化放样的绕序朝内，
// generate_normals() 给的是内法线，花纹靠 n.y 判上下（浅腹/脊线/臀斑）必须取反。
// GLB 路线保持 0。
uniform float flip_nrm = 0.0;
uniform vec3 body_min = vec3(0.0);
uniform vec3 body_size = vec3(1.0);
// 腹线的归一化高度：低于它就是腿（creature.gd 按躯干最低点算好写进来）。
// 花纹里「按高度分带」的规则（狼背鞍、野猪体侧浅带）在腿上是错的：
// 腿会比身体亮一档，远看是一双白袜。
uniform float leg_ny = 0.0;
uniform float fur_scale = 5.5; // 毛噪每米重复次数
uniform float fur_amp = 0.05;  // 毛噪最大压暗量
// 自发光补偿：世界环境光是常亮蓝色 (0.35,0.55,0.82)（昼夜系统每帧写回），
// 浅色毛（鹿身、梅花斑）在背光面会被染成青蓝，看起来像「蓝色波点」。
// 给一点自发光让暗部保留自身毛色，不改世界光照、不影响其它物件。
// 0 = 关闭（中性光的 demo 里观感与原版一致）。
uniform float emissive_amt = 0.08;
// 受击白闪：0 = 正常，1 = 整只泛白。creature.gd 在 hurt() 里置 1 并按 7/s 线性衰减。
// 用「向暖白 mix + 一点自发光」而不是纯 ALBEDO 提亮：背光面只提 albedo 仍会发灰。
uniform float flash = 0.0;

// ---- 饥荒式平涂（2026-12-06）----------------------------------------------
// cel = 1：形状明暗全部在片元里按「假想主光」算成硬边色阶 + 暗部排线，
//          light() 只把主光的颜色/能量/阴影带进来，不叠 N·L 的平滑渐变 ——
//          读起来是一张纸片插画，而不是一颗圆润的塑料玩具。
// cel = 0：回到改前的平滑受光（light() 里走 N·L），其余全部不变。
uniform float cel = 1.0;
// 假想主光方向（视空间，指向光源）。左上打光：暗部与排线落在右下，
// 跟「右下手重」的插画惯例一致。视空间 = 跟着镜头走，镜头怎么转明暗关系都不翻。
// z 分量刻意给得很小：主光几乎是从左上方**侧面**打过来的，
// 正对镜头的面才不会整片算成受光（那样暗部只剩一条底边，排线没地方画）。
uniform vec3 key_dir = vec3(-0.58, 0.60, 0.25);
// 明暗交界线的偏移：越大暗部面积越大。0.13 附近在侧视图上大约压掉下三分之一。
uniform float key_bias = 0.13;
uniform float shade_tone = 0.70;  // 暗部一档的整体压暗
uniform float deep_tone = 0.52;   // 最暗一档（背光 + 底面）
uniform float hatch_amt = 0.34;   // 排线压暗量（0 = 不画线）
uniform float hatch_scale = 55.0; // 排线密度（每米条数）
// 平涂增益：light() 里主光的强度系数。1.0 时整只按「正对太阳」受光，比改前亮一档，
// 鹿角/白斑会直接过曝；0.78 把整体拉回改前的平均亮度。
uniform float flat_gain = 0.78;
// 去饱和 + 脏色：把干净的玩具色往「旧纸 + 土」推。
uniform float desat = 0.28;
uniform vec3 dirt = vec3(0.90, 0.86, 0.78);

// 每个 MeshInstance 各自设置：把「部件局部坐标」搬回身体空间，用来接毛噪。
instance uniform vec3 to_body = vec3(0.0);
instance uniform float part = 0.0;      // 0 身体/腿   1 头
instance uniform vec3 pmin = vec3(0.0);  // 头部包围盒（头局部坐标）
instance uniform vec3 psize = vec3(1.0);

varying vec3 v_bpos;
varying vec3 v_ppos;
varying vec3 v_nrm;
varying vec4 v_col;

void vertex() {
	v_bpos = VERTEX + to_body;
	v_ppos = VERTEX;
	v_nrm = NORMAL * (flip_nrm > 0.5 ? -1.0 : 1.0);
	v_col = COLOR;
}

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

// 三平面毛噪：与 detail_tex.gd 的 glsl_detail_code 同一套函数，
// 保证和贴图路线（石/木/土）观感一致，只是换成局部坐标采样。
float fur_factor(vec3 p, float scale, float amp) {
	vec2 p1 = p.xz * scale;
	vec2 p2 = p.xy * scale + vec2(19.0, 7.0);
	vec2 p3 = p.zy * scale + vec2(37.0, 41.0);
	float n = (vnoise(p1) + vnoise(p2) + vnoise(p3)) * 0.3333;
	return clamp(1.0 - amp * n, 0.0, 1.0);
}

// 区间遮罩：两端各 0.01 的柔边（约 3~5 mm），硬 if 在斜面上会出锯齿。
float band(float v, float lo, float hi) {
	return smoothstep(lo - 0.01, lo + 0.01, v) * (1.0 - smoothstep(hi - 0.01, hi + 0.01, v));
}

float under(float v, float hi) {
	return 1.0 - smoothstep(hi - 0.01, hi + 0.01, v);
}

float over(float v, float lo) {
	return smoothstep(lo - 0.01, lo + 0.01, v);
}

vec3 pat(vec3 c, vec3 n, vec3 bp, float ny, float nx, float nz, float leg) {
	if (kind == 0) {
		// ---- 鹿：浅腹 + 脊背浅线 + 臀斑 + 体侧浅斑 ----
		if (part > 0.5 && part < 1.5) {
			if (n.y < -0.50) c = mix(c, cream.rgb, 0.32);
			return c;
		}
		c = mix(c, cream.rgb, 0.30 * under(n.y, -0.45));
		// 脊柱深色窄线：真实鹿从枕到尾有一条深脊线，是正面/背面最好认的一条
		c *= mix(vec3(1.0), vec3(0.70, 0.68, 0.64), over(n.y, 0.45) * (1.0 - smoothstep(0.14, 0.18, abs(nx))));
		// 背顶两翼浅：顶面（法线朝上）且在脊线之外
		c = mix(c, vec3(0.66, 0.61, 0.50), 0.26 * over(n.y, 0.35) * band(abs(nx), 0.18, 0.62) * over(ny, 0.60));
		// 臀镜：尾根周围一大块浅色（鹿跑起来最显眼的那块白）
		c = mix(c, vec3(0.66, 0.63, 0.53), 0.55 * under(nz, 0.16) * over(ny, 0.42));
		// 体侧梅花斑：只在两侧（|nx| 大），沿身体纵向排 3 个椭圆
		if (style == 2) {
			float k = abs(floor(bp.x * 7.0) + floor(bp.y * 7.0) + floor(bp.z * 7.0));
			float spot = 1.0 - step(0.5, mod(k, 4.0));
			c = mix(c, vec3(0.92, 0.88, 0.78), 0.45 * spot * over(ny, 0.42) * under(ny, 0.90) * over(abs(nx), 0.55));
		} else {
			// 梅花斑：7 枚小斑，位置用 sin 抖动打破「等距两排」的网格感，大小按 hash 变化。
			// 梅花鹿的斑本来就是散点、疏密不均；等距圆点会被读成骰子面。
			float spot = 0.0;
			for (int i = 0; i < 7; i++) {
				// 斑按身体实际尺度取：体长 ~0.9 m，梅花斑直径 5~7 cm → 半轴 0.035~0.050。
				// 之前 0.07~0.105 的半径在侧面上是十几厘米，相邻两枚直接连成一坨。
				float cz = 0.19 + float(i) * 0.105 + 0.026 * sin(float(i) * 2.7 + 0.4);
				float cy = 0.60 + 0.10 * sin(float(i) * 1.9 + 0.6);
				float s = 0.034 + 0.016 * hash12(vec2(float(i) * 7.3, 11.0));
				float du = (ny - cy) / s;
				float dv = (nz - cz) / (s * 1.18);
				spot = max(spot, 1.0 - smoothstep(0.70, 1.0, sqrt(du * du + dv * dv)));
			}
			// 斑色取偏暖的米白：冷白在世界那层蓝天光下会直接读成「灰蓝波点」
			c = mix(c, vec3(0.78, 0.73, 0.58), 0.62 * spot * over(abs(nx), 0.55));
		}
	} else if (kind == 1) {
		// ---- 野猪：深脊背 + 浅肋横带 + 深下腹 + 脸颊压深 ----
		if (part > 0.5 && part < 1.5) {
			c *= mix(vec3(1.0), vec3(0.68, 0.66, 0.63), under(nz, 0.62) * over(ny, 0.35));
			return c;
		}
		// 鬃背：脊柱一条窄深带（野猪的鬃就是这一条，不铺满整个背）
		c *= mix(vec3(1.0), vec3(0.44, 0.42, 0.38), over(ny, 0.62) * (1.0 - smoothstep(0.22, 0.26, abs(nx))));
		// 肩背：鬃外侧一层中等暗部，避免深带边缘像刀切
		c *= mix(vec3(1.0), vec3(0.74, 0.72, 0.68), over(ny, 0.58) * (1.0 - smoothstep(0.46, 0.50, abs(nx))));
		// 体侧上下两块：分界做成前高后低的柔过渡（不用硬 band）。
		// 低模侧面只有一整块面，任何硬分界都会读成「穿了两件衣服」；
		// 0.28 宽的过渡在 0.5 m 高的身上约 14 cm，够柔但不至于糊成一片。
		float low = 0.36 + 0.12 * nz;
		c = mix(c, vec3(0.58, 0.50, 0.41), 0.26 * over(abs(nx), 0.45) * (1.0 - smoothstep(low - 0.14, low + 0.14, ny)) * (1.0 - leg));
		// 肩胛深斑：侧面靠前的一块压深，做出「拱起来的肩」这一层
		c *= mix(vec3(1.0), vec3(0.80, 0.78, 0.74), band(nz, 0.60, 0.80) * over(ny, 0.40) * over(abs(nx), 0.35));
		// 颈鬃：颈背到肩那一段最深，野猪最好认的一条
			c *= mix(vec3(1.0), vec3(0.70, 0.68, 0.64), band(nz, 0.80, 0.96) * over(ny, 0.52));
		// 体侧下缘略浅（灰褐），把上半身的厚毛和下半身分开。
		// 腿不走这条：腹线以下整条都是腿，按高度分带会把小腿提亮成灰白。
		c = mix(c, vec3(0.42, 0.35, 0.28), 0.20 * band(ny, 0.26, 0.46) * over(abs(nx), 0.28) * (1.0 - leg));
		// 腿：比原色再压一档（泥腿），和身体的深褐连成一体
		c *= mix(1.0, 0.84, leg);
		if (style == 2) {
			float k = abs(floor(bp.x * 8.0) + floor(bp.y * 8.0) + floor(bp.z * 8.0));
			float spot = 1.0 - step(0.5, mod(k, 5.0));
			c *= mix(vec3(1.0), vec3(0.66, 0.64, 0.61), spot * over(ny, 0.40) * under(ny, 0.88));
		}
	} else {
		// ---- 狼：深背鞍 + 浅腹侧 + 肩深斑 + 面部面罩 / 浅口鼻 + 尾梢白尖 ----
		if (part > 1.5 && part < 2.5) {
			// 尾梢白尖（part=2：只给尾巴最后一节，nz 0 = 尾尖）。
			// 0.30→0.55 的柔过渡：硬边在低模上会读成「尾巴上套了个白环」。
			c = mix(c, vec3(0.72, 0.71, 0.66), 1.0 - smoothstep(0.30, 0.55, nz));
			return c;
		}
		if (part > 0.5 && part < 1.5) {
			if (nz > 0.82) {
				c = mix(c, cream.rgb, 0.55);
			} else {
				// 面部面罩：原来上界 0.94 把头顶留成了亮色（白脸狼），改成一直压到头顶。
				c *= mix(vec3(1.0), vec3(0.58, 0.58, 0.60), band(nz, 0.42, 0.96) * band(ny, 0.30, 1.05));
			}
			return c;
		}
		// 背鞍：0.40→0.60 的柔边（原来 over(ny,0.54) 只有 1% 过渡，在侧面上是一条刀切线），
		// 压得再深一档，让「深背 + 浅腹」的上下分层在远景也读得出来。
		// 腿：背鞍的暗度往下延续到腿上。不延续的话小腿是原色、比身体亮一档，
		// 远看就是一双白袜（灰狗观感的另一半来源）。
		float saddle = smoothstep(0.40, 0.60, ny);
		c *= mix(vec3(1.0), vec3(0.42, 0.42, 0.46), max(saddle, leg * 0.66));
		// 浅腹：按**法线朝下**判。原来按高度 under(ny,0.42) 判 —— 身体包围盒含腿，
		// 整条腿都被染成白袜（灰狗观感的一大来源），真正的腹面只剩一条窄带。
		c = mix(c, cream.rgb, 0.40 * under(n.y, -0.35));
		// 爪边留一点浅色（腿已经压暗，不能再整段提亮）
		c = mix(c, cream.rgb, 0.10 * under(ny, 0.10) * leg);
		// 肩部深斑：肩胛那一块再压深一层（狼最好认的深色肩）
		c *= mix(vec3(1.0), vec3(0.74, 0.74, 0.76), band(nz, 0.58, 0.82) * over(ny, 0.46));
		// 尾根深
		c *= mix(vec3(1.0), vec3(0.66, 0.66, 0.68), under(nz, 0.12) * over(ny, 0.50));
	}
	return c;
}

// ---- 重新建模那套的花纹（2026-12-07）--------------------------------------
// 新模型是「路径放样」的管体：躯干会驼背、颈会弯、腿是骨头，按旧模型那种
// 「包围盒高度分带」去判会漏到腿上，所以改成按**部件 + 法线朝向**判。
//   part 0 身体   1 头（自己的包围盒）   2 尾梢（自己的包围盒）
//   part 3 腿     4 纯毛色件（耳朵等，不叠花纹）
float grot_spots(vec3 p) {
	vec3 g = p * 7.5;
	vec3 id = floor(g);
	vec3 f = fract(g) - 0.5;
	vec3 off = (vec3(hash12(id.xy + id.z * 17.0), hash12(id.yz + 7.7), hash12(id.zx + 5.3)) - 0.5) * 0.5;
	float d = length(f - off);
	float keep = step(0.45, hash12(id.xz + id.y * 3.1));
	return (1.0 - smoothstep(0.20, 0.25, d)) * keep;
}

vec3 pat_grot(vec3 c, vec3 n, vec3 bp, float ny, float nz, float pid) {
	if (pid > 3.5) {
		return c;
	}
	if (pid > 2.5) {
		// 腿：越往下越黑（泥腿）
		return c * mix(0.60, 1.0, smoothstep(0.08, 0.40, ny));
	}
	if (pid > 1.5) {
		// 尾梢一截脏白
		return mix(c, cream.rgb, 1.0 - smoothstep(0.35, 0.60, nz));
	}
	if (pid > 0.5) {
		// 头：吻端一小块浅、额头深
		float muz = smoothstep(0.76, 0.86, nz);
		c = mix(c, cream.rgb, 0.36 * muz);
		c *= mix(1.0, 0.76, smoothstep(0.42, 0.52, ny) * (1.0 - muz));
		return c;
	}
	// 身体：背脊压暗 + 腹面提亮
	c *= mix(1.0, 0.74, smoothstep(0.36, 0.46, n.y));
	c = mix(c, cream.rgb, 0.40 * smoothstep(-0.30, -0.40, n.y));
	if (kind == 0) {
		// 鹿：散点梅花斑（格子内抖动，不等距）
		c = mix(c, vec3(0.70, 0.65, 0.50), 0.55 * grot_spots(bp) * smoothstep(-0.15, 0.10, n.y));
	} else if (kind == 1) {
		// 野猪：肩背鬃脊再压一档
		c *= mix(1.0, 0.70, smoothstep(0.56, 0.64, n.y));
	} else {
		// 狼：背鞍压到深灰
		c *= mix(1.0, 0.64, smoothstep(0.28, 0.40, n.y));
	}
	return c;
}

void fragment() {
	vec3 n = normalize(v_nrm);
	float ny = 0.5;
	float nx = 0.0;
	float nz = 0.5;
	if (part > 0.5 && part < 2.5) {
		// 头（part=1）/ 狼尾梢（part=2）：用它们自己的包围盒
		ny = (v_ppos.y - pmin.y) / max(psize.y, 0.001);
		if (psize.x > 0.0001) nx = (v_ppos.x - pmin.x) / psize.x * 2.0 - 1.0;
		if (psize.z > 0.0001) nz = (v_ppos.z - pmin.z) / psize.z;
	} else {
		// 身体（part=0）与腿（part=3）：整只身体的包围盒
		ny = (v_bpos.y - body_min.y) / max(body_size.y, 0.001);
		if (body_size.x > 0.0001) nx = (v_bpos.x - body_min.x) / body_size.x * 2.0 - 1.0;
		if (body_size.z > 0.0001) nz = (v_bpos.z - body_min.z) / body_size.z;
	}
	// 顶点色里已经烘了 AO 与个体明暗，这里只乘毛色与花纹。
	vec3 alb = v_col.rgb * base_tint.rgb;
	// 腿判定：腿网格（part=3）整条都算腿 —— 腿的下段顶端会高过腹线（膝盖那一圈），
	// 只按高度判的话那一圈会落进「体侧浅带」，远看是腿上一圈灰白环。
	// 身体（part=0）仍按高度判，腹线以下算腿。
	float leg = 0.0;
	if (part > 2.5) {
		leg = 1.0;
	} else if (part < 0.5) {
		leg = 1.0 - smoothstep(leg_ny - 0.02, leg_ny + 0.02, ny);
	}
	if (grot > 0.5) {
		alb = pat_grot(alb, n, v_bpos, ny, nz, part);
	} else {
		alb = mix(alb, pat(alb, n, v_bpos, ny, nx, nz, leg), clamp(pat_mix, 0.0, 1.0));
	}
	alb *= fur_factor(v_bpos, fur_scale, fur_amp);
	// ---- 调色：去饱和 + 脏色 ----
	float lum = dot(alb, vec3(0.2126, 0.7152, 0.0722));
	alb = mix(vec3(lum), alb, clamp(1.0 - desat, 0.0, 1.0)) * dirt;
	// ---- 平涂：硬边色阶 + 暗部排线 ----
	if (cel > 0.5) {
		// NORMAL 在片元里已经过引擎的 side check（cull_disabled 会把背面法线翻回来），
		// 放样件的绕序朝内，所以这里拿到的就是朝外的法线。
		vec3 nv = normalize(NORMAL);
		float kd = dot(nv, normalize(key_dir)) + key_bias;
		float lit = smoothstep(0.10, 0.16, kd);        // 亮 / 暗 硬边
		float deep = smoothstep(-0.45, -0.40, kd);    // 最暗一档
		float tone = mix(deep_tone, mix(shade_tone, 1.0, lit), deep);
		// 排线锚在身体空间：线跟着模型走，不随镜头游动。
		// 抗锯齿宽度用 fwidth，但**必须给下限**：hw 趋近 0 时 smoothstep 的两个边重合，
		// GLSL 规定那是未定义行为（实测会整片返回 1，排线直接消失）。
		// 坐标上叠一层低频噪声：等距平行线读成「灯芯绒」，抖一下才像手排的笔触。
		float hn = vnoise(v_bpos.xz * 9.0 + v_bpos.y * 4.0) - 0.5;
		float hf = dot(v_bpos, vec3(0.62, 0.70, 0.35)) * hatch_scale + hn * 1.6;
		float hw = fwidth(hf);
		float aa = clamp(hw, 0.04, 0.30);
		float hl = abs(fract(hf) - 0.5) * 2.0;
		float line1 = (1.0 - smoothstep(0.22 - aa, 0.22 + aa, hl)) * (1.0 - smoothstep(0.45, 0.95, hw));
		// 最暗一档再叠一层交叉排线
		float hf2 = dot(v_bpos, vec3(-0.55, 0.68, 0.48)) * hatch_scale - hn * 1.6;
		float hw2 = fwidth(hf2);
		float aa2 = clamp(hw2, 0.04, 0.30);
		float hl2 = abs(fract(hf2) - 0.5) * 2.0;
		float line2 = (1.0 - smoothstep(0.22 - aa2, 0.22 + aa2, hl2)) * (1.0 - smoothstep(0.45, 0.95, hw2));
		alb *= tone;
		alb *= mix(1.0, 1.0 - hatch_amt, line1 * (1.0 - lit));
		alb *= mix(1.0, 1.0 - hatch_amt * 0.8, line2 * (1.0 - deep));
	}
	float fl = clamp(flash, 0.0, 1.0);
	alb = mix(alb, vec3(1.0, 0.96, 0.90), fl * 0.85);
	ALBEDO = alb;
	EMISSION = alb * emissive_amt + vec3(1.0, 0.96, 0.90) * fl * 0.55;
	ROUGHNESS = 1.0;
	METALLIC = 0.0;
	SPECULAR = 0.0;
	AO = 1.0;
}

// cel = 1 时把主光压成「无方向的一层」：明暗已经在片元里按假想主光画好了，
// 这里只带主光的颜色 / 能量 / 投影遮挡（ATTENUATION），不再叠 N·L 的平滑渐变。
// cel = 0 时退回 N·L（等价于改前的平滑受光）。
void light() {
	float ndl = clamp(dot(normalize(NORMAL), normalize(LIGHT)), 0.0, 1.0);
	float k = mix(ndl, flat_gain, clamp(cel, 0.0, 1.0));
	DIFFUSE_LIGHT += k * LIGHT_COLOR * ATTENUATION / PI;
}
