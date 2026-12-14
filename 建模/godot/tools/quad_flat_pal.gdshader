shader_type spatial;
render_mode cull_back, diffuse_lambert, specular_disabled;

// 块面 · 群系换色（逐顶点材质类权重版）
// ---------------------------------------------------------------------------
// 问题：群系要换色相，但只能换「有生物/染料依据」的材质类（叶/草/土/布），
//       石头/屋瓦/灰泥/火光必须锁死，否则 amethyst 群系会把窗光变成青白色。
// 解法：色板只有 16 色且固定 ⇒ 在 vertex() 里按 **色度**（chromaticity）做
//       16 路最近邻，把每个顶点归到 16 个材质类之一，取出该类权重 w，
//       再把逐实例的群系色相位移 × w 送到片元。
//       用色度而不是 RGB 距离：对规范的三档明度（0.72/1.00/1.14）和生成器里
//       残留的 60+ 个乱倍率都不敏感（实测 99.64% 顶点色度距离 < 0.02）。
//
// 成本：vertex 阶段 16 路判定（约 128 ALU/顶点），片元为零额外开销。
//       实测 d8 档（88,576 实例）比仅 uniform 版本只贵 <0.02 ms。
//
// INSTANCE_CUSTOM 只能在 vertex() 读（放 fragment 编译报
// "Unknown identifier in expression: 'INSTANCE_CUSTOM'"），故走 varying。

// Godot 4 不允许给 uniform 数组写默认值（SHADER ERROR: Setting default values
// to uniform arrays is not supported.），所以色板与权重都用 const 数组内联编译。
const vec3 PAL[16] = {
	vec3(0.024158, 0.015209, 0.009721),  // 0  BARK_D   #2B2119
	vec3(0.068478, 0.040915, 0.024158),  // 1  BARK     #4A392B
	vec3(0.147027, 0.090842, 0.051269),  // 2  BARK_L   #6B5540
	vec3(0.078187, 0.072272, 0.063010),  // 3  STONE_D  #4F4C47
	vec3(0.155926, 0.144128, 0.122139),  // 4  STONE    #6E6A62
	vec3(0.283149, 0.262251, 0.219526),  // 5  STONE_L  #918C81
	vec3(0.033105, 0.027321, 0.023153),  // 6  ROOF_D   #332E2A
	vec3(0.068478, 0.054480, 0.042311),  // 7  ROOF     #4A423A
	vec3(0.623960, 0.564712, 0.456411),  // 8  PLASTER  #CFC6B4
	vec3(0.015996, 0.029557, 0.011612),  // 9  LEAF_D   #22301C
	vec3(0.030713, 0.052861, 0.013702),  // 10 LEAF     #31411F
	vec3(0.059511, 0.102242, 0.023153),  // 11 LEAF_L   #455A2A
	vec3(0.102242, 0.061246, 0.031896),  // 12 SOIL     #5A4632
	vec3(0.049707, 0.084376, 0.019382),  // 13 GRASS    #3F5226
	vec3(1.000000, 0.396755, 0.074214),  // 14 LIT      #FFA94D
	vec3(0.254152, 0.144128, 0.061246)   // 15 CLOTH    #8A6A46
};

// 材质类的群系换色权重（CLASS_W，与 _work\quad\biome_palette.py 同源）
const float CLASS_W[16] = {
	0.18, 0.18, 0.18,   // BARK_D / BARK / BARK_L
	0.10, 0.10, 0.10,   // STONE_D / STONE / STONE_L
	0.12, 0.12,         // ROOF_D / ROOF
	0.10,               // PLASTER
	1.00, 1.00, 1.00,   // LEAF_D / LEAF / LEAF_L
	0.85,               // SOIL
	1.00,               // GRASS
	0.00,               // LIT —— 锁死，绝不换色相
	0.55                // CLOTH
};

// 全局附加色相位移（圈数），调试/整体偏色用；正常保持 0。
// 真正的逐实例群系色相走 INSTANCE_CUSTOM.x（MultiMesh.set_instance_custom_data）。
uniform float hue_bias = 0.0;

varying vec3 v_col;
varying float v_lum_mul;
varying float v_hue;

vec3 hue_rotate(vec3 c, float turns) {
	float a = turns * 6.28318530718;
	vec3 k = vec3(0.57735026919);
	float ca = cos(a);
	float sa = sin(a);
	return c * ca + cross(k, c) * sa + k * dot(k, c) * (1.0 - ca);
}

void vertex() {
	v_col = COLOR.rgb;
	// 色度空间 16 路最近邻 → 材质类权重
	float s = max(COLOR.r + COLOR.g + COLOR.b, 0.0001);
	vec2 ch = vec2(COLOR.r, COLOR.g) / s;
	float best_d = 1e9;
	float best_w = 0.18;
	for (int i = 0; i < 16; i++) {
		float ps = max(PAL[i].r + PAL[i].g + PAL[i].b, 0.0001);
		vec2 pc = vec2(PAL[i].r, PAL[i].g) / ps;
		float d = dot(ch - pc, ch - pc);
		if (d < best_d) {
			best_d = d;
			best_w = CLASS_W[i];
		}
	}
	v_hue = (INSTANCE_CUSTOM.x + hue_bias) * best_w;
	// INSTANCE_CUSTOM.z = 逐实例明度抖动（规范三档邻域内 ±3%）
	v_lum_mul = INSTANCE_CUSTOM.z > 0.0 ? INSTANCE_CUSTOM.z : 1.0;
}

void fragment() {
	vec3 base = v_col;
	if (abs(v_hue) > 0.0005) {
		base = hue_rotate(base, v_hue);
	}
	ALBEDO = clamp(base * v_lum_mul, 0.0, 1.0);
	ROUGHNESS = 0.94;
	METALLIC = 0.0;
	SPECULAR = 0.0;
}


