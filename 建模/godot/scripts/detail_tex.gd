# -*- coding: utf-8 -*-
## 程序化微纹理（zero external assets）
##
## 低多边形资产只有顶点色、没有 UV / 切线，也不该往仓库里塞图片。
## 这里在启动时用 FastNoiseLite 现搓 64×64 灰度图，靠 StandardMaterial3D 的
## uv1_triplanar 采样：三平面投影不依赖 UV，纯反照率乘算不依赖切线，
## 顶点色照旧由 vertex_color_use_as_albedo 提供颜色，这里只叠一层高频明暗。
##
## 取舍：
##   - 64×64 足够：微纹理只负责"近看有颗粒"，不承担造型信息；大图反而拖内存。
##   - 灰度而非彩色：颜色全交给顶点色，纹理只做明暗，换族也不会串色。
##   - 双层叠法：乘算层负责压暗起伏，detail 层用 ADD 补暗部细节。
##     岩石/树干顶点色只有 0.04~0.06（线性），纯乘算在 7~30 m 几乎看不见；
##     但 detail 采样走 source_color（sRGB 解码），编码值太小就只剩整体提亮。
##   - detail 参数按族细分（见 DETAIL_BY_FAMILY）：石/木用低频大振幅，叶/毛用高频低振幅。
##     叶和毛绝不能做低频大振幅——低通 + 强对比会在灌木上糊出大块浅灰"霉斑"。
##   - 默认强度 2.0 是为游戏机位（7~30 m）可见度调高的档位：stone 合成暗块实测
##     开/关差 31.6/255、整体提亮 24.6/255；强度 1.0 时净值基本持平（9.5/255），
##     嫌默认太亮可用 --detail-tex=1 回到弱档。
##   - 纹理缓存按 (族, 对比度) 存 static Dictionary；同一族全场景共用一张。
##   - 参数只在首次调用时解析一次，之后走 static 缓存，热路径没有字符串开销。
##
## 用法（由 world_gen / creature 接线）：
##   DetailTex.apply_to(mat, "wood", 2.6)
##   DetailTex.apply_fur(mat, "boar")
##
## 命令行（写在 `--` 之后，即 OS.get_cmdline_user_args()）：
##   --no-detail-tex      全关（材质保持纯顶点色）
##   --detail-tex=N       强度 0..3，默认 2.0；0 时贴图纯白/全零（等于不压暗、不加细节）
extends RefCounted

## 纹理族。名字即 get_texture() 的入参；未知名字回退到 stone。
const FAMILIES := ["wood", "stone", "leaf", "soil", "fur"]

const TEX_SIZE := 64
## 乘算压暗模型：gray = 1 - (DARK_BASE + DARK_AMP * n) * 强度，n ∈ [-1, 1]
## 强度 1.0 时 -> 灰度 0.72..1.00、均值 0.90；默认 2.0 时 -> 0.44..1.00；强度 0 -> 全白。
## 之所以不用 0.92 + n*0.18：那样 0 强度仍会整体压暗 10%，和"关掉细节"的直觉不符。
const DARK_BASE := 0.10
const DARK_AMP := 0.18
## detail 层（ADD）的暗值图：灰度 = (mean + amp * n) * 强度，n 为对比拉伸后的场（±1）。
## 每族参数不同：默认强度 2.0 时 stone/wood 0..0.44、leaf 0..0.10、soil 0..0.20、fur 0..0.12。
## blur 是 detail 场的低通半径（0/1 = 保留高频）；contrast 是对比拉伸倍率。
## stone/wood 需要低频大斑才在远处可见；leaf/fur 必须高频细颗粒，否则近看像霉斑。
const DETAIL_BY_FAMILY := {
	"stone": {"mean": 0.11, "amp": 0.11, "blur": 8, "contrast": 15.0},
	"wood": {"mean": 0.11, "amp": 0.11, "blur": 6, "contrast": 12.0},
	"leaf": {"mean": 0.025, "amp": 0.025, "blur": 1, "contrast": 3.0},
	"soil": {"mean": 0.05, "amp": 0.05, "blur": 4, "contrast": 6.0},
	# fur 的 ADD 层同步减淡：之前的 0.03/0.03 会在深色毛皮上再补一层可见的斑块。
	"fur": {"mean": 0.012, "amp": 0.014, "blur": 1, "contrast": 3.0},
}

const _SEED_WOOD := 7331
const _SEED_STONE := 9173
const _SEED_LEAF := 4211
const _SEED_SOIL := 2687
const _SEED_FUR := 5521

## 毛发三档：尺度（每米重复次数）与强度（相对对比度，8 为基准）。
## 2026-11-19 重调：目标是「近看有绒感、远看仍是干净平涂」。
## 旧档（scale 6~7 / intensity 4.5~5）的问题是把深色毛皮打出明度差 20~30% 的
## 大块条斑 —— 大平面上一眼能看出重复的条纹，读成霉斑/豹纹，还会把配色压黑。
## 现在：尺度提高近一倍（颗粒落到 1~1.5 mm），强度砍到 1/3（峰峰明度约 0.09~0.13），
## 猪毛最硬、狼居中、鹿最细软。
const FUR_KINDS := {
	"deer": {"scale": 5.5, "intensity": 2.2},
	"boar": {"scale": 5.0, "intensity": 2.8},
	"wolf": {"scale": 6.0, "intensity": 2.4},
}

## 按 (族|对比度) 缓存，避免每次调用都重搓噪声。
static var _cache: Dictionary = {}

## ensure_uv1 的已烘焙网格 id 集合（同一 GLB 网格全场景只烘一次）
static var _uv1_done: Dictionary = {}

static var _cfg_ready := false
static var _cfg_enabled := true
static var _cfg_strength := 2.0


## 是否启用微纹理。--no-detail-tex 时为 false（且优先于 --detail-tex）。
static func enabled() -> bool:
	_ensure_cfg()
	return _cfg_enabled


## 强度倍率，默认 2.0；--detail-tex=N 时取 clamp(N, 0, 3)。
static func strength_scale() -> float:
	_ensure_cfg()
	return _cfg_strength


## 取某族纹理（首次调用生成，之后复用）。未知族回退 stone。
static func get_texture(family: String) -> Texture2D:
	var fam := family if family in FAMILIES else "stone"
	if not _cache.has(fam):
		_cache[fam] = _build_texture(fam, 1.0)
	return _cache[fam]


## 给已建好的材质挂微纹理。只动贴图/三平面/过滤，不碰 albedo_color 与顶点色开关。
## 注意：uv1_triplanar 采的是 **UV1 坐标**（TEXCOORD_1），不是物体坐标。
## quad 库 GLB 全都没有 UV，UV1 恒为 (0,0) → 整件资产采到同一个像素，
## 微纹理退化成「随机整体明暗」而不是颗粒。要真颗粒必须先把对象空间坐标
## 烘进 UV1（见 ensure_uv1），或改走世界坐标解析噪声（岩石那条路）。
static func apply_to(mat: StandardMaterial3D, family: String, uv_scale: float) -> void:
	_apply(mat, family, uv_scale, 1.0)


## 毛发入口：按 kind 选尺度和对比度，未知 kind 当鹿。
## 与 apply_to 走同一条 _apply，只是把 intensity 折成纹理对比度（8.0 为基准）。
static func apply_fur(mat: StandardMaterial3D, kind: String) -> void:
	var spec: Dictionary = FUR_KINDS.get(kind.to_lower(), FUR_KINDS["deer"])
	var uv_scale: float = spec["scale"]
	var contrast: float = float(spec["intensity"]) / 8.0
	_apply(mat, "fur", uv_scale, contrast)


## 供风摆 shader 直接粘进 fragment 的噪声片段。
## 用世界坐标做三平面近似，避免要 UV；amp 建议 0.05..0.12，和贴图一个量级。
static func glsl_detail_code() -> String:
	return """
// Micro detail noise -- pasted from detail_tex.gd, safe to drop into a spatial fragment().
// usage: ALBEDO *= detail_factor(wpos, 12.0, 0.08);
float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash12(i + vec2(0.0, 0.0));
	float b = hash12(i + vec2(1.0, 0.0));
	float c = hash12(i + vec2(0.0, 1.0));
	float d = hash12(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// wpos: world position; scale: repeats per metre; amp: max darkening (keep <= 0.15).
float detail_factor(vec3 wpos, float scale, float amp) {
	vec2 p1 = wpos.xz * scale;
	vec2 p2 = wpos.xy * scale + vec2(19.0, 7.0);
	vec2 p3 = wpos.zy * scale + vec2(37.0, 41.0);
	float n = (vnoise(p1) + vnoise(p2) + vnoise(p3)) * 0.3333;
	return clamp(1.0 - amp * n, 0.0, 1.0);
}
"""


## ---- 地表程序噪声（2026-11-08，第二步）----
##
## 与上面的贴图路线并行：贴图只服务 StandardMaterial3D 资产（石/木/土/叶/毛），
## 这里给 shader 驱动的表面（地形 / 草灌蕨 / 树冠）提供同一条噪声。
## 两条路线都以**世界坐标**为唯一驱动量，密度只跟米有关，不随物体缩放变化。
##
## 两层结构：
##   低频色斑 6.3 m / 2.4 m —— 负责打碎整片单色地块、岩石表面和树冠的均匀色块
##   高频颗粒 0.38 m        —— 近看有质地；远处用像素足迹（fwidth）淡出，
##                             避免波长掉到 1~2 像素后出现摩尔纹与高频闪烁
## 幅度：低频 0.42 + 高频 0.26 = 0.68（线性反照率相对量）。
## 注意这不是上屏的明度摆动：tn_tri 是三个平面各采一次再平均（方差 ÷√3），
## vnoise 本身又是 smoothstep 插值（std≈0.13），所以实际有效摆幅只有名义值的 1/4 左右。
## 首版按「名义 0.13/0.09 ≈ 1 档」算，实机在深色岩石上只摆到 ±0.008 V（2 级灰阶），
## 肉眼等同平涂；这一版按实测放大 3.2 倍，目标 V 峰峰 0.05~0.07，仍在 1 档（0.10）内。
## 暗面（V 0.20~0.35）折算更小，不会把石头压成黑块。
const TERRAIN_LO_AMP := 0.420
const TERRAIN_HI_AMP := 0.260


## 供 spatial fragment 直粘的世界坐标双层噪声。函数名带 tn_ 前缀，避免与
## 各 shader 里已有的 hash12/vnoise 撞名。
static func glsl_terrain_code() -> String:
	return """
float tn_hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float tn_vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = tn_hash12(i);
	float b = tn_hash12(i + vec2(1.0, 0.0));
	float c = tn_hash12(i + vec2(0.0, 1.0));
	float d = tn_hash12(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

// 三个平面各采一次，3D 体表（树冠/石面）不会有竖直条纹
float tn_tri(vec3 p, float s) {
	return (tn_vnoise(p.xz * s) + tn_vnoise(p.xy * s + vec2(19.0, 7.0))
		+ tn_vnoise(p.zy * s + vec2(37.0, 41.0))) * 0.33333;
}

// 通用版：s_* = 每米重复次数（1/波长），amp_* = 相对幅度。
// 高频层按自身波长淡出：像素足迹 > 0.18 波长开始降，> 0.68 波长完全关掉，
// 保证任何机位都不会把高频噪声采成摩尔纹。
float terrain_band_f(vec3 p, float fp, float s_lo, float s_md, float s_hi,
		float amp_lo, float amp_hi) {
	float lo = (tn_tri(p, s_lo) - 0.5) * 2.0;
	float md = (tn_tri(p + vec3(11.0, 3.0, 7.0), s_md) - 0.5) * 2.0;
	float hi = (tn_tri(p + vec3(5.0, 17.0, 29.0), s_hi) - 0.5) * 2.0;
	float wl = 1.0 / s_hi;
	float hi_fade = 1.0 - smoothstep(wl * 0.18, wl * 0.68, fp);
	float lo_n = lo * 0.62 + md * 0.38;
	return 1.0 + lo_n * amp_lo + hi * amp_hi * hi_fade;
}

// 地面/草灌/树冠：低频 6.3 m + 2.4 m，高频 0.38 m
float terrain_band(vec3 p, float fp) {
	return terrain_band_f(p, fp, 0.16, 0.42, 2.60, %.3f, %.3f);
}
""" % [TERRAIN_LO_AMP, TERRAIN_HI_AMP]


## 石/木族的噪声增益：原来贴图档位（strength 2.0）最暗能到 sRGB 0.44，
## 折算到线性反照率只剩 0.16。收到 0.85 后明度峰峰收到约 0.10（1 档），
## 同时保留足以打碎石面/木面单色的斑驳；再低（0.60 实测）岩石会读成干净平涂。
const TERRAIN_FAMILY_GAIN := {"stone": 0.85, "wood": 0.85}


## 确保网格带 UV2（Godot 的 ARRAY_TEX_UV2 即 TEXCOORD_1 / 材质里的 UV1）：
## 把**对象空间坐标**按面主导轴投影成 2D，写进 UV2。
## 为什么需要：apply_to 的 uv1_triplanar 采 TEXCOORD_1，quad 库 GLB 没有 UV，
## 不烘这一步微纹理就是常量采样（整件资产采同一个像素，读成随机整体明暗）。
## 烘对象坐标而不是世界坐标：
##   - 纹理跟着模型走（实例旋转/移动不产生「贴图游泳」）；
##   - uv1_scale 量纲仍是「每米重复次数」，与原参数语义一致；
##   - 数值只有几米，不像世界坐标 2000 m 那样把 mip 导数算崩。
## 按 Mesh 实例 id 去重：同一 GLB 全场景共用一份网格，只烘一次。
## 顶点/索引/顶点色一律不动，几何零变化。
static func ensure_uv1(mesh: Mesh) -> void:
	if mesh == null:
		return
	var key := mesh.get_instance_id()
	if _uv1_done.has(key):
		return
	_uv1_done[key] = true
	for s in mesh.get_surface_count():
		var arr: Array = mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		if verts.is_empty():
			continue
		var uv1 = arr[Mesh.ARRAY_TEX_UV2]
		if uv1 != null and (uv1 as PackedVector2Array).size() == verts.size():
			continue  # 已有合法 UV1（美术给的），不覆盖
		var out := PackedVector2Array()
		out.resize(verts.size())
		var idx = arr[Mesh.ARRAY_INDEX]
		var has_idx: bool = idx != null and (idx as PackedInt32Array).size() > 0
		if has_idx:
			# 有索引：逐顶点累加邻面法线再选投影平面。块面件顶点已按面拆开，
			# 大多数顶点只属于一个面；少数共享顶点取邻面平均，硬边两侧仍连续。
			var ia: PackedInt32Array = idx
			var vnorm := PackedVector3Array()
			vnorm.resize(verts.size())
			vnorm.fill(Vector3.ZERO)
			for t in range(0, ia.size(), 3):
				var a := ia[t]
				var b := ia[t + 1]
				var c := ia[t + 2]
				var fn := (verts[b] - verts[a]).cross(verts[c] - verts[a])
				vnorm[a] += fn
				vnorm[b] += fn
				vnorm[c] += fn
			for i in verts.size():
				out[i] = _planar_uv(verts[i], vnorm[i])
		else:
			# 无索引：每 3 顶点一个三角形，逐面取主导轴，三顶点共用同一投影平面
			for t in range(0, verts.size(), 3):
				var fn := (verts[t + 1] - verts[t]).cross(verts[t + 2] - verts[t])
				for j in 3:
					out[t + j] = _planar_uv(verts[t + j], fn)
		arr[Mesh.ARRAY_TEX_UV2] = out
		var mat := mesh.surface_get_material(s)
		var sname: String = mesh.surface_get_name(s)
		mesh.surface_remove(s)
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		if mat != null:
			mesh.surface_set_material(s, mat)
		mesh.surface_set_name(s, sname)


## 对象坐标 → 平面 UV：取法线绝对值最大的轴当「投影方向」，另外两轴当 UV。
## 等价三平面投影的主导面选择，但只在烘焙时算一次，运行时零开销。
static func _planar_uv(v: Vector3, n: Vector3) -> Vector2:
	var ax := absf(n.x)
	var ay := absf(n.y)
	var az := absf(n.z)
	if ax >= ay and ax >= az:
		return Vector2(v.z, v.y)
	if ay >= az:
		return Vector2(v.x, v.z)
	return Vector2(v.x, v.y)


## ---- 内部实现 ----

static func _ensure_cfg() -> void:
	if _cfg_ready:
		return
	_cfg_ready = true
	# 只认用户参数（`--` 之后），不看引擎自己的命令行，避免和引擎开关撞名。
	for a in OS.get_cmdline_user_args():
		if a == "--no-detail-tex":
			_cfg_enabled = false
		elif a.begins_with("--detail-tex="):
			var raw := a.substr(13)
			if raw.is_valid_float():
				_cfg_strength = clampf(raw.to_float(), 0.0, 3.0)


static func _apply(mat: StandardMaterial3D, family: String, uv_scale: float,
		contrast: float) -> void:
	if mat == null or not enabled():
		return
	var fam := family if family in FAMILIES else "stone"
	mat.albedo_texture = _texture_variant(fam, contrast)
	mat.uv1_triplanar = true
	# 0 会让三平面退化成常量采样，钳一个小正值兜底。
	var s := maxf(0.01, uv_scale)
	mat.uv1_scale = Vector3(s, s, s)
	# 微纹理是高频内容，必须走 mipmap，否则远处会闪。
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	# detail 层：ADD 叠加 0..0.04 的暗值图。4.7 没有 detail_uv1_scale，
	# detail_albedo 固定用 UV1，因此自动继承上面的 uv1_triplanar / uv1_scale，
	# 三平面在 detail 层同样生效（无 UV 的顶点色网格也能采到）。
	# detail_mask / detail_normal 不碰，避免覆盖调用方已有的设置。
	mat.detail_enabled = true
	mat.detail_albedo = _detail_texture(fam)
	mat.detail_blend_mode = BaseMaterial3D.BLEND_MODE_ADD


## 同一族不同对比度（只有毛发用）单独缓存；对比度 1.0 直接复用公共纹理。
static func _texture_variant(family: String, contrast: float) -> Texture2D:
	if is_equal_approx(contrast, 1.0):
		return get_texture(family)
	var key := "%s@%.2f" % [family, contrast]
	if not _cache.has(key):
		_cache[key] = _build_texture(family, contrast)
	return _cache[key]


static func _build_texture(family: String, contrast: float) -> Texture2D:
	# 归一化到均值 0、最大偏差 ±1：保证平均压暗正好 DARK_BASE，且两端都吃满振幅。
	var field := _unit_field(_build_field(family))
	var scale := strength_scale() * contrast * float(TERRAIN_FAMILY_GAIN.get(family, 1.0))
	var img := Image.create(TEX_SIZE, TEX_SIZE, false, Image.FORMAT_RGBA8)
	for i in field.size():
		var dark := (DARK_BASE + DARK_AMP * field[i]) * scale
		var g := clampf(1.0 - dark, 0.0, 1.0)
		img.set_pixel(i % TEX_SIZE, i / TEX_SIZE, Color(g, g, g, 1.0))

	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


## detail 层用的 ADD 暗值图，参数按族取 DETAIL_BY_FAMILY。按族缓存。
static func _detail_texture(family: String) -> Texture2D:
	var key := "%s#detail" % family
	if not _cache.has(key):
		_cache[key] = _build_detail_texture(family)
	return _cache[key]


static func _build_detail_texture(family: String) -> Texture2D:
	var p: Dictionary = DETAIL_BY_FAMILY.get(family, DETAIL_BY_FAMILY["stone"])
	var blur: int = p["blur"]
	var contrast: float = p["contrast"]
	var mean: float = p["mean"]
	var amp: float = p["amp"]

	# 和乘算图共用同一噪声场；按族低通降频再重新拉满振幅，采样时错开半张：
	# 否则既有高频会被 mipmap 洗掉，又和乘算层同相位抵消。
	# 注意 blur 0/1 保留高频，用于 leaf/fur 的细颗粒，避免低频"霉斑"。
	var field := _unit_field(_blur_field(_unit_field(_build_field(family)), blur))
	var scale := strength_scale() * float(TERRAIN_FAMILY_GAIN.get(family, 1.0))
	var img := Image.create(TEX_SIZE, TEX_SIZE, false, Image.FORMAT_RGBA8)
	for y in TEX_SIZE:
		for x in TEX_SIZE:
			var sx := (x + TEX_SIZE / 2) % TEX_SIZE
			var sy := (y + TEX_SIZE / 2) % TEX_SIZE
			var n := clampf(field[sy * TEX_SIZE + sx] * contrast, -1.0, 1.0)
			var g := clampf((mean + amp * n) * scale, 0.0, 1.0)
			img.set_pixel(x, y, Color(g, g, g, 1.0))

	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


static func _unit_field(field: PackedFloat32Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(field.size())
	var mean := 0.0
	for v in field:
		mean += v
	mean /= float(field.size())

	var max_dev := 0.0
	for v in field:
		max_dev = maxf(max_dev, absf(v - mean))
	if max_dev <= 0.0001:
		max_dev = 1.0

	for i in field.size():
		out[i] = (field[i] - mean) / max_dev
	return out


static func _blur_field(src: PackedFloat32Array, radius: int) -> PackedFloat32Array:
	# 分离式 box blur：先横后纵，O(r) 而不是 O(r²)，启动时只搓一次。
	var w := radius * 2 + 1
	var inv := 1.0 / float(w)
	var tmp := PackedFloat32Array()
	tmp.resize(src.size())
	for y in TEX_SIZE:
		for x in TEX_SIZE:
			var sum := 0.0
			for dx in w:
				sum += src[y * TEX_SIZE + clampi(x + dx - radius, 0, TEX_SIZE - 1)]
			tmp[y * TEX_SIZE + x] = sum * inv

	var out := PackedFloat32Array()
	out.resize(src.size())
	for y in TEX_SIZE:
		for x in TEX_SIZE:
			var sum := 0.0
			for dy in w:
				sum += tmp[clampi(y + dy - radius, 0, TEX_SIZE - 1) * TEX_SIZE + x]
			out[y * TEX_SIZE + x] = sum * inv
	return out


static func _build_field(family: String) -> PackedFloat32Array:
	var f := PackedFloat32Array()
	f.resize(TEX_SIZE * TEX_SIZE)
	var n1: FastNoiseLite
	var n2: FastNoiseLite
	var n3: FastNoiseLite

	match family:
		"wood":
			# 低频条带 + 高频颗粒：x 方向坐标加密、y 方向放缓 → 竖向细纹（树干的顺纹）。
			# 注意别写反：x 加密才会横跨树干出现一道道竖纹，y 放缓让纹路沿树干拉长。
			n1 = _noise(_SEED_WOOD, 0.055, 2)
			n2 = _noise(_SEED_WOOD + 7, 0.85, 2)
			for y in TEX_SIZE:
				for x in TEX_SIZE:
					var band := n1.get_noise_2d(float(x) * 2.2, float(y) * 0.25)
					var grain := n2.get_noise_2d(float(x), float(y))
					f[y * TEX_SIZE + x] = band * 0.75 + grain * 0.25
		"stone":
			# 中频块定"石面分区"，高频斑驳定"粗糙"，再加一层超低频避免整块一个调。
			n1 = _noise(_SEED_STONE, 0.22, 2)
			n2 = _noise(_SEED_STONE + 7, 0.95, 2)
			n3 = _noise(_SEED_STONE + 13, 0.08, 1)
			for y in TEX_SIZE:
				for x in TEX_SIZE:
					var blotch := n1.get_noise_2d(float(x), float(y))
					var rough := n2.get_noise_2d(float(x), float(y))
					var broad := n3.get_noise_2d(float(x), float(y))
					f[y * TEX_SIZE + x] = blotch * 0.45 + rough * 0.35 + broad * 0.20
		"leaf":
			# 中频叶斑为主，少量高频让边缘不糊；叶面本身不需要方向性。
			n1 = _noise(_SEED_LEAF, 0.12, 3)
			n2 = _noise(_SEED_LEAF + 7, 0.60, 2)
			for y in TEX_SIZE:
				for x in TEX_SIZE:
					var patch := n1.get_noise_2d(float(x), float(y))
					var fine := n2.get_noise_2d(float(x), float(y))
					f[y * TEX_SIZE + x] = patch * 0.80 + fine * 0.20
		"soil":
			# 细颗粒：高频为主，叠一点中频团块，避免像电视雪花。
			n1 = _noise(_SEED_SOIL, 0.75, 2)
			n2 = _noise(_SEED_SOIL + 7, 0.18, 2)
			for y in TEX_SIZE:
				for x in TEX_SIZE:
					var grain := n1.get_noise_2d(float(x), float(y))
					var clod := n2.get_noise_2d(float(x), float(y))
					f[y * TEX_SIZE + x] = grain * 0.75 + clod * 0.25
		"fur":
			# 细密方向性条纹：y 方向坐标放缓，特征沿 y 拉成毛丝。
			# 旧版压到 0.15（拉长 6.7 倍）会在 1 m 宽的身体上拖出 8 cm 级的条斑；
			# 0.40 只留「顺毛」的方向感，颗粒仍是一两毫米的碎毛。
			n1 = _noise(_SEED_FUR, 0.90, 2)
			n2 = _noise(_SEED_FUR + 7, 0.70, 2)
			for y in TEX_SIZE:
				for x in TEX_SIZE:
					var strand := n1.get_noise_2d(float(x), float(y) * 0.40)
					var fuzz := n2.get_noise_2d(float(x), float(y))
					f[y * TEX_SIZE + x] = strand * 0.65 + fuzz * 0.35
		_:
			f.fill(-1.0)  # 调用方已把未知族折成 stone，走不到这里；兜底不留空图。
	return f


static func _noise(noise_seed: int, freq: float, octaves: int) -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.seed = noise_seed
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX
	n.frequency = freq
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	n.fractal_octaves = octaves
	n.fractal_gain = 0.5
	return n
