shader_type spatial;
render_mode depth_draw_opaque, cull_disabled;

uniform vec3 ink = vec3(0.014, 0.011, 0.008);
uniform float px = 1.5;          // 旧档：按屏幕像素给外缘宽（保留给 A/B，已不参与着色）
uniform float rim_m = 0.064;     // 旧档：外缘墨带宽（米；保留给 A/B，已不参与着色）
uniform float ink_m = 0.064;     // 接触墨核半径（米）：只压在草茎出土那一小块
uniform float wob = 0.12;        // 半径扰动，破完美圆
uniform float lift = 0.03;       // 贴地抬升（米，固定量；不看距离）
// 断弧：把墨核边缘切成 arc_n 段，按逐实例哈希丢掉 arc_break 比例的段。
uniform float arc_break = 0.0;
uniform float arc_n = 7.0;

varying float rr;
varying float vrw;
varying float vang;
varying float vseed;

void vertex() {
	rr = clamp(length(VERTEX.xz), 0.0, 1.0);
	// 圆盘网格没有法线（原本给 unshaded 阴影用）；楔要参与光照，补一条朝上法线。
	NORMAL = vec3(0.0, 1.0, 0.0);
	float ang = atan(VERTEX.z, VERTEX.x);
	vang = ang / 6.2831853 + 0.5;
	vrw = 1.0 + wob * (sin(ang * 3.0 + 1.7) * 0.62 + sin(ang * 5.0 - 0.9) * 0.38);
	vseed = fract(sin(dot(MODEL_MATRIX[3].xz, vec2(12.9898, 78.233))) * 43758.5453);
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 up = normalize(MODEL_MATRIX[1].xyz);
	wp += up * lift;
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(wp, 1.0);
}

void fragment() {
	float rn = rr / max(vrw, 0.25);
	// 墨只沿接触线给：以草茎出土点为心的一小块，不沿盘缘走一圈。
	// 沿盘缘那一道在斜视下近侧先入画、远侧被草叶遮住，被拉成月牙 → 读成假投影。
	// 盘面一律用 COLOR（脚下地面块同族同档色），不做任何明度偏移。
	float rw = length(MODEL_MATRIX[0].xyz);
	float core = clamp(ink_m / max(rw, 0.02), 0.02, 0.90);
	float inked = 1.0 - smoothstep(core * 0.35, core, rn);
	if (arc_break > 0.01 && inked > 0.5) {
		float cell = floor(vang * arc_n);
		float h = fract(sin(cell * 12.9898 + vseed * 78.233) * 43758.5453);
		if (h < arc_break) {
			discard;
		}
	}
	// 根部接触盘：盘面 = 该格上屏地面色（含岸带），只把接触点轻压暗一档，
	// 不再混近黑墨色——「草根自带一圈黑/绿」就是它。
	ALBEDO = COLOR.rgb * mix(1.0, 0.70, inked);
	ROUGHNESS = 0.9;
	SPECULAR = 0.0;
}
