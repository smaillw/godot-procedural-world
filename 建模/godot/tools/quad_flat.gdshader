shader_type spatial;
render_mode cull_back, diffuse_lambert, specular_disabled;

// 块面专用：顶点色进 albedo，per-instance 参数做群系换色。
// INSTANCE_CUSTOM 是 **vertex 阶段** 的内建变量（Godot 4：放在 fragment 会编译报
// "Unknown identifier in expression: 'INSTANCE_CUSTOM'"），所以要经 varying 转到片元。
//
// 两条换色路径，二选一（不要同时用，会双倍色相位移）：
//   A. 逐实例（current）：INSTANCE_CUSTOM（MultiMesh.set_instance_custom_data）
//        x = 色相旋转（圈数，0..1，可负）  y = 饱和度倍率  z = 明度倍率  w = 0
//      优点：1 个材质、1 个 draw call 走天下；
//      缺点：色相在引擎里逐像素旋转，做不到「烘焙色板」的绝对色准。
//   B. 逐群系材质（uniform）：hue_uniform / sat_uniform / lum_uniform
//      优点：色相位移在 CPU 侧一次算好，材质按群系烘焙，色准与规范色板一致；
//      缺点：每群系一份材质，draw call 最多 ×5（实测成本见方案 §5）。
//
// 为什么不用 set_instance_color 做生态换色：实例色是逐通道乘算，绿×橙 = 泥，
// 且实测无法跨色相；它只适合做整体明度微调。

uniform float hue_uniform = 0.0;
uniform float sat_uniform = 1.0;
uniform float lum_uniform = 1.0;

varying vec3 v_col;
varying vec3 v_par;

vec3 hue_rotate(vec3 c, float turns) {
	float a = turns * 6.28318530718;
	vec3 k = vec3(0.57735026919);
	float ca = cos(a);
	float sa = sin(a);
	return c * ca + cross(k, c) * sa + k * dot(k, c) * (1.0 - ca);
}

void vertex() {
	v_col = COLOR.rgb;
	v_par = INSTANCE_CUSTOM.xyz;
}

void fragment() {
	vec3 base = v_col;
	// A 路：逐实例参数
	if (abs(v_par.x) + abs(v_par.y) + abs(v_par.z) > 0.0001) {
		base = hue_rotate(base, v_par.x);
		float lum = dot(base, vec3(0.2126, 0.7152, 0.0722));
		base = mix(vec3(lum), base, v_par.y);
		base *= v_par.z;
	}
	// B 路：材质级 uniform（默认 0/1/1 = 无操作）
	if (abs(hue_uniform) > 0.0001 || abs(sat_uniform - 1.0) > 0.0001
			|| abs(lum_uniform - 1.0) > 0.0001) {
		base = hue_rotate(base, hue_uniform);
		float lum2 = dot(base, vec3(0.2126, 0.7152, 0.0722));
		base = mix(vec3(lum2), base, sat_uniform);
		base *= lum_uniform;
	}
	ALBEDO = clamp(base, 0.0, 1.0);
	ROUGHNESS = 0.94;
	METALLIC = 0.0;
	SPECULAR = 0.0;
}
