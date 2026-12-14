shader_type spatial;
render_mode cull_back, diffuse_lambert;
uniform vec3 base_color = vec3(1.0);
uniform vec3 season_tint = vec3(1.0);
// 岩石暖补偿：只乘顶点色×基色，不碰 add_floor 的中性底，避免整块发脏
uniform vec3 rock_warm = vec3(1.0);
// 底色压深系数与「中性底」：这两笔原来写死成 0.83 / 0.090，现改成 uniform，
// 好让探针在同一次渲染里并排比较几种配比（改完再回填默认值）。
uniform float mass = 0.83;
uniform vec3 add_floor = vec3(0.090);
// 暖底自发光：常量项，用来救「背光面被蓝环境光染成海军蓝」，默认 0 = 不改行为
uniform vec3 warm_floor = vec3(0.0);
// 昼夜系数：由 _update_contact_shadow_light() 每帧推进，夜里的暖底要压下去，
// 否则石头会在暗场里自己发亮（与树冠叶背补光同一套口径）
uniform float day = 1.0;
uniform float snow_amt = 0.0;
uniform vec3 snow_color : source_color = vec3(0.86, 0.89, 0.93);
// 雪线以上露岩去暖：同一块棕色石头在雪地里会读成橙红尖塔，和雪面完全打架。
// 只按世界高度去饱和（不按群落下命令），草甸/高山仍保留暖岩。
uniform float gray_h = 86.0;
uniform float gray_amt = 0.65;
// 区域配色（2026-11-21）：岩石不能全图一套棕。这里直接采地面同一张语义场，
// 按群落给乘子：沙岩偏暖浅、旱原偏枯黄、林下偏冷苔绿、雪原偏冷中性。
// 纹理 rect 与地面共用（origin + 1/size），只在语义场开启时生效。
uniform sampler2D zone_sem_tex : filter_linear, repeat_disable;
uniform sampler2D zone_dry_tex : filter_nearest, repeat_disable;
uniform sampler2D zone_snow_tex : filter_nearest, repeat_disable;
uniform vec4 zone_sem_rect = vec4(0.0);
uniform float zone_sem_on = 0.0;
uniform float zone_dry_on = 0.0;
uniform float zone_snow_on = 0.0;
// 高度雪线：雪原块内低处岩石也该有雪盖，所以取「高度」与「雪掩膜」的大值。
uniform float snow_h0 = 82.0;
uniform float snow_h1 = 104.0;
// 云影（2026-12-05 用户批准方案第 1 条）：40~80 m 波长的柔和暗斑缓慢漂移。
// 地面与植被**共用同一套参数和同一个函数**，所以云影跨物体连续 —— 树、草、
// 地面一起亮一起暗，而不是各自随机。乘在 albedo 上（不是 light()）：视觉等价，
// 且不用改光照函数，所有材质都能直接共用。
uniform float cloud_shadow_str = 0.26;
const float CLOUD_WAVELEN = 58.0;
float cloud_shadow(vec3 wp) {
	if (cloud_shadow_str < 0.001) { return 1.0; }
	// 2026-12-08 缺陷 3：云影不再随时间漂移（原 `+ TIME * vec2(0.011, 0.006)`）。
	// 静止相机下这层 0.66 m/s 的慢斑块会被读成「地面纹理自己在流动/呼吸」。
	// 图案保留、时间项钉死，静止画面逐帧逐像素稳定。
	vec2 p = wp.xz / CLOUD_WAVELEN;
	// 域扭曲让边缘不规则；两层 sin 叠加（主 58 m + 次 27 m），不用噪声纹理。
	vec2 q = p + 0.35 * vec2(sin(p.y * 2.3 + 1.7), sin(p.x * 1.9 - 0.6));
	float n = sin(q.x * 2.1 + 0.4) * cos(q.y * 1.7 - 1.1);
	n += 0.55 * sin(q.x * 4.3 - q.y * 3.1 + 2.2);
	n = n * 0.5 + 0.5;
	return 1.0 - cloud_shadow_str * smoothstep(0.30, 0.78, n);
}
varying vec3 wpos;
varying vec3 wnorm;
%s
void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnorm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}
void fragment() {
	float fp = max(fwidth(wpos.x), max(fwidth(wpos.y), fwidth(wpos.z)));
	// 岩石尺度：低频 0.55 m / 0.22 m 色斑，高频 0.07 m 颗粒
	// （岩石本体只有 1~3 m，用地面那套 6 m 波长会整块石头落进同一个色斑里）
	// 岩石比地面暗（线性反照率 ~0.17，地面 ~0.30），同一相对幅度上屏只有一半；
	// 这里单独放大到 0.58/0.34，实测 V 峰峰 ~0.06（地面 1 档预算的 6 成），
	// 既有可辨的斑驳，又不会把石头读成脏。
	float n = terrain_band_f(wpos, fp, 1.80, 4.50, 14.0, 0.580, 0.340);
	// 原来 DetailTex 的两层在这里取均值还原成常量底色（不属于噪声幅度）：
	//   乘算层均值 0.83（=1 - 0.10×2.0×0.85）
	//   ADD 层等价值 0.090（按改前/改后岩石区域均值反解，中性色，不加色偏）
	// 少了这两笔，岩石会从旧版的浅暖灰退回饱和棕；多给会把石头洗成白灰。
	vec3 c = (COLOR.rgb * base_color * season_tint * rock_warm * mass + add_floor) * n;
	// 全局去橙：GLB 岩石顶点色偏陶土，直接乘暖色乘子只会更橙。先收 50 percent 饱和，
	// 再做雪线以上的强去色，石头才会先读成"石"。
	float lum0 = dot(c, vec3(0.333));
	c = mix(c, vec3(lum0), 0.50);
	// 雪线以上：去饱和到中性灰，避免棕色岩柱在雪面上变成橙色地标。
	float hg = smoothstep(gray_h - 6.0, gray_h + 4.0, wpos.y);
	c = mix(c, vec3(dot(c, vec3(0.333))), hg * gray_amt);
	// 区域色（2026-11-21）：同一块石头在沙原、旱原、林下、雪线应该读成四种石色。
	// 语义场按世界坐标采样，和地面同源；未开语义场时整段退化为中性。
	vec3 rt = vec3(1.0);
	float zsnow = 0.0;
	float zdry = 0.0;
	if (zone_sem_on > 0.5) {
		vec2 zuv = clamp((wpos.xz - zone_sem_rect.xy) * zone_sem_rect.zw,
				vec2(0.002), vec2(0.998));
		vec4 zs = texture(zone_sem_tex, zuv);
		zdry = zone_dry_on > 0.5 ? texture(zone_dry_tex, zuv).r : 0.0;
		zsnow = zone_snow_on > 0.5 ? texture(zone_snow_tex, zuv).r : 0.0;
		if (zdry > 0.55) {
			rt = vec3(1.10, 1.03, 0.88);       // 沙原：先中性再微暖，不能把棕岩加成红陶
		} else if (zdry > 0.12) {
			rt = vec3(1.03, 1.00, 0.88);       // 旱原：枯草黄砂岩
		} else if (zsnow > 0.5 || wpos.y > snow_h1) {
			rt = vec3(1.0, 1.0, 1.0);         // 雪原：中性，雪盖自己带蓝白
		} else if (zs.g > 0.60 || zs.a > 0.50) {
			rt = vec3(0.88, 0.95, 0.90);       // 林下/湿地：冷苔绿岩
		} else if (wpos.y > 48.0) {
			rt = vec3(1.02, 1.00, 0.95);       // 高山裸岩：微暖
		}
	}
	c *= rt;
	// 沙原岩体抬到砂岩色：底色是深棕，单靠乘子只会更红更黑。
	// 只抬沙原核心，旱原边缘不铺，避免把枯草黄地面上的石头洗成沙色。
	float zdry_body = smoothstep(0.55, 0.95, zdry);
	c = mix(c, vec3(0.52, 0.45, 0.31), zdry_body * 0.65);
	// 雪原岩体不能是纯黑剪影：雪面很亮，黑石头会读成“烧焦的柱子”。
	// 先给雪原/雪线岩体一个冷灰底（只抬暗部，不压亮部），再叠雪盖。
	// 2026-12-06 取证：原底色 (0.72,0.69,0.64) 偏暖，叠上暖填充后雪线上的崖壁板
	// 在雪面里读成两条 V≈0.45 的暖褐带（山脊两侧）。改成冷灰，与雪面同族。
	float snow_body = max(zsnow, smoothstep(snow_h0, snow_h1, wpos.y));
	c = mix(c, vec3(0.66, 0.70, 0.76), snow_body * 0.90);
	// 雪盖（2026-11-21）：原来只看季节 snow_amt，春天雪线以上全是裸棕石。
	// 改为「季节雪 ∪ 高度雪 ∪ 雪原掩膜」，上表面按世界噪声破边，侧面不挂雪。
	float hsn = smoothstep(snow_h0, snow_h1, wpos.y);
	float snow_now = max(snow_amt, max(hsn, zsnow));
	float sn_n = 0.62 + 0.38 * tn_vnoise(wpos.xz * 2.6 + vec2(19.0, 7.0));
	float up = clamp(wnorm.y, 0.0, 1.0);
	// 2026-11-21 第十轮：阈值从 0.26 抬到 0.50。旧阈值把 30° 侧坡也刷白，
	// 平顶岩台/低楔只剩底部一条深色，雪盖一罩就读成白圆包；抬阈值后只挂
	// 平顶和近水平面，侧面保留岩色，石头的棱角和接地面才能看见。
	// 2026-12-06：雪线上的崖壁板侧面全露岩，在雪面里连成两条深色带。
	// 阈值放回 0.30~0.88：侧坡挂一半雪，棱角仍靠法线明暗读出来。
	c = mix(c, snow_color,
			clamp(smoothstep(0.30, 0.88, up) * snow_now * sn_n, 0.0, 0.88));
	ALBEDO = clamp(c, vec3(0.012), vec3(0.90));
	// 暖底：岩石背光面只剩「蓝环境光 × 反照率」，中性反照率会被染成海军蓝。
	// 补一笔暖常量把它拉回灰，与树皮那笔同一个思路（代价是不吃光照、明暗差变小）。
	// 雪原背光面只剩蓝环境光，会给抬灰后的岩体重新染回海军蓝。
	// 只在雪原/雪线给一笔中性暖填充，把暗部拉回石灰灰，不碰沙漠旱原。
	EMISSION = (warm_floor + vec3(0.10, 0.105, 0.11) * snow_body) * day;
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
}
