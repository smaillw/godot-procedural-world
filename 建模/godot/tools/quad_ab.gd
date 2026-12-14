extends Node
## 块面顶点色 A/B 对比（工具场景挂脚本用）。
## 直接在命令行跑：
##   Godot_v4.7.2-stable_win64_console.exe --path D:/游戏/建模/godot res://tools/quad_ab.tscn -- --out=... --mode=A|B|C

const DIR := "res://assets/quad"

const SH_BASE := """
shader_type spatial;
render_mode cull_back, diffuse_burley, specular_disabled;
// decode=0：现有资产（quad_lib.hexc 已线性化）= 直读
// decode=1：修好 quad_lib 之后（COLOR_0 存 sRGB）才打开
uniform float decode = 0.0;
void fragment() {
	vec3 lin = mix(COLOR.rgb, pow((COLOR.rgb + 0.055) / 1.055, vec3(2.4)), decode);
	ALBEDO = lin;
	ROUGHNESS = 0.92;
	METALLIC = 0.0;
}
"""

const SH_MACRO := """
shader_type spatial;
render_mode cull_back, diffuse_burley, specular_disabled;

uniform float grad_amp : hint_range(0.0, 0.12) = 0.045;
uniform float grad_scale = 0.055;
uniform vec3 grad_warm : source_color = vec3(1.05, 1.00, 0.94);
uniform vec3 grad_cool : source_color = vec3(0.94, 0.98, 1.06);

uniform float band_lo = -1.0;
uniform float band_hi = 12.0;
uniform vec3 band_low : source_color = vec3(0.93, 0.95, 1.00);
uniform vec3 band_high : source_color = vec3(1.05, 1.02, 0.96);
uniform float decode = 0.0;

instance uniform vec4 biome_tint : source_color = vec4(1.0);

varying vec3 v_wpos;

void vertex() { v_wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }

void fragment() {
	vec3 lin = mix(COLOR.rgb, pow((COLOR.rgb + 0.055) / 1.055, vec3(2.4)), decode);

	float g = sin(v_wpos.x * grad_scale) * cos(v_wpos.z * grad_scale * 0.8);
	vec3 wgrad = mix(grad_cool, grad_warm, g * 0.5 + 0.5);

	float h = smoothstep(band_lo, band_hi, v_wpos.y);
	vec3 band = mix(band_low, band_high, h);

	ALBEDO = lin * mix(vec3(1.0), wgrad, grad_amp * 2.0) * band * biome_tint.rgb;
	ROUGHNESS = 0.92;
	METALLIC = 0.0;
}
"""

const SH_DITHER := """
shader_type spatial;
render_mode cull_back, diffuse_burley, specular_disabled;

uniform float grad_amp : hint_range(0.0, 0.12) = 0.045;
uniform float grad_scale = 0.055;
uniform vec3 grad_warm : source_color = vec3(1.05, 1.00, 0.94);
uniform vec3 grad_cool : source_color = vec3(0.94, 0.98, 1.06);

uniform float band_lo = -1.0;
uniform float band_hi = 12.0;
uniform vec3 band_low : source_color = vec3(0.93, 0.95, 1.00);
uniform vec3 band_high : source_color = vec3(1.05, 1.02, 0.96);

uniform float dither_strength : hint_range(0.0, 0.12) = 0.035;
uniform float decode = 0.0;

instance uniform vec4 biome_tint : source_color = vec4(1.0);

varying vec3 v_wpos;
varying vec3 v_wnrm;

float bayer2(vec2 a) { a = floor(a); return fract(a.x / 2.0 + a.y * a.y * 0.75); }
float bayer4(vec2 a) { return bayer2(0.5 * a) * 0.25 + bayer2(a); }

void vertex() {
	v_wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec3 lin = mix(COLOR.rgb, pow((COLOR.rgb + 0.055) / 1.055, vec3(2.4)), decode);

	float g = sin(v_wpos.x * grad_scale) * cos(v_wpos.z * grad_scale * 0.8);
	vec3 wgrad = mix(grad_cool, grad_warm, g * 0.5 + 0.5);
	float h = smoothstep(band_lo, band_hi, v_wpos.y);
	vec3 band = mix(band_low, band_high, h);

	// 屏幕空间 dither：以 4x4 Bayer 在**渲染像素**上扰动亮度，不依赖 UV
	float b = bayer4(FRAGCOORD.xy) - 0.5;
	vec3 col = lin * mix(vec3(1.0), wgrad, grad_amp * 2.0) * band * biome_tint.rgb;
	col *= 1.0 + b * dither_strength;

	ALBEDO = col;
	ROUGHNESS = 0.92;
	METALLIC = 0.0;
}
"""

var _out := ""
var _view := "eye"
var _frames := 60
var _mode := "A"
var _size := Vector2i(1400, 760)
var _ps: Dictionary = {}
var _rng := RandomNumberGenerator.new()
var _shared_tint := Color(1, 1, 1, 1)
# 后处理/曝光可调项（供参数扫描用）
var _tm := "film"
var _exp := 1.0
var _amb := 1.55
var _sun := 1.65
var _adj_c := 1.0
var _adj_s := 1.0
var _ssao := 1.1

func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			_out = a.trim_prefix("--out=")
		elif a.begins_with("--view="):
			_view = a.trim_prefix("--view=")
		elif a.begins_with("--frames="):
			_frames = maxi(2, int(a.trim_prefix("--frames=")))
		elif a.begins_with("--mode="):
			_mode = a.trim_prefix("--mode=")
		elif a.begins_with("--tm="):
			_tm = a.trim_prefix("--tm=")
		elif a.begins_with("--exp="):
			_exp = float(a.trim_prefix("--exp="))
		elif a.begins_with("--amb="):
			_amb = float(a.trim_prefix("--amb="))
		elif a.begins_with("--sun="):
			_sun = float(a.trim_prefix("--sun="))
		elif a.begins_with("--adjc="):
			_adj_c = float(a.trim_prefix("--adjc="))
		elif a.begins_with("--adjs="):
			_adj_s = float(a.trim_prefix("--adjs="))
		elif a.begins_with("--ssao="):
			_ssao = float(a.trim_prefix("--ssao="))
	if _out == "":
		push_error("AB_USAGE -- --out=<dir/prefix> --mode=A|B|C|D")
		get_tree().quit(2)
		return
	get_window().size = _size
	_rng.seed = 20261021
	if not _load_all():
		get_tree().quit(3)
		return
	_setup_env()
	_build_ground()
	_build_village()
	_build_forest()
	_build_scatter()

	var cam := Camera3D.new()
	cam.fov = 48.0
	cam.near = 0.05
	cam.far = 400.0
	add_child(cam)
	cam.current = true
	match _view:
		"high":
			cam.position = Vector3(19.0, 24.0, 24.0)
			cam.look_at(Vector3(0, 1.0, -1.0), Vector3.UP)
		"ground":
			cam.position = Vector3(2.6, 1.55, 5.6)
			cam.look_at(Vector3(-1.2, 1.9, -6.0), Vector3.UP)
		_:
			cam.position = Vector3(4.6, 3.1, 12.8)
			cam.look_at(Vector3(-0.6, 3.2, -6.5), Vector3.UP)

	for i in range(_frames):
		await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if img == null:
		push_error("AB_FAIL no image")
		get_tree().quit(4)
		return
	img.save_png("%s_%s.png" % [_out, _mode])
	print("AB_SAVED %s_%s.png  instances=%d" % [_out, _mode, _count])
	get_tree().quit(0)

var _count := 0

func _load_all() -> bool:
	var d := DirAccess.open(DIR)
	if d == null:
		return false
	for fn in d.get_files():
		if fn.ends_with(".glb"):
			var ps := load("%s/%s" % [DIR, fn]) as PackedScene
			if ps:
				_ps[fn.get_basename()] = ps
	print("AB_LOADED %d" % _ps.size())
	return _ps.size() > 0

func _setup_env() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = Color(0.34, 0.47, 0.66)
	sm.sky_horizon_color = Color(0.86, 0.80, 0.68)
	sm.ground_horizon_color = Color(0.86, 0.80, 0.68)
	sm.ground_bottom_color = Color(0.22, 0.21, 0.19)
	sm.sun_angle_max = 8.0
	sky.sky_material = sm
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = _amb
	env.ambient_light_sky_contribution = 1.0
	match _tm:
		"linear":
			env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
		"aces":
			env.tonemap_mode = Environment.TONE_MAPPER_ACES
		"agx":
			env.tonemap_mode = Environment.TONE_MAPPER_AGX
		_:
			env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = _exp
	env.adjustment_enabled = (_adj_c != 1.0 or _adj_s != 1.0)
	env.adjustment_contrast = _adj_c
	env.adjustment_saturation = _adj_s
	env.fog_enabled = true
	env.fog_light_color = Color(0.72, 0.66, 0.56)
	env.fog_density = 0.0009
	env.fog_sky_affect = 0.06
	env.ssao_enabled = true
	env.ssao_radius = 2.2
	env.ssao_intensity = _ssao
	env.ssao_light_affect = 0.6
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-16, 126, 0)
	sun.light_color = Color(1.0, 0.80, 0.60)
	sun.light_energy = _sun
	sun.angular_distance = 0.55
	sun.shadow_enabled = true
	sun.shadow_bias = 0.05
	sun.shadow_normal_bias = 1.5
	sun.directional_shadow_max_distance = 120.0
	add_child(sun)

func _mat() -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = SH_BASE
	if _mode == "C":
		sh.code = SH_MACRO
	elif _mode == "D":
		sh.code = SH_DITHER
	var m := ShaderMaterial.new()
	m.shader = sh
	return m

func _build_ground() -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = _tile()
	mm.instance_count = 81
	var i := 0
	for x in 9:
		for z in 9:
			mm.set_instance_transform(i, Transform3D(Basis(), Vector3((x - 4) * 3.0, 0, (z - 4) * 3.0)))
			i += 1
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = _mat()
	add_child(mmi)
	_count += 81

func _tile() -> ArrayMesh:
	var verts := PackedVector3Array([
		Vector3(-1.5, 0, -1.5), Vector3(1.5, 0, -1.5), Vector3(-1.5, 0, 1.5),
		Vector3(1.5, 0, -1.5), Vector3(1.5, 0, 1.5), Vector3(-1.5, 0, 1.5)])
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	var g := Color("#3F5226").srgb_to_linear()
	for i in 6:
		norms.append(Vector3(0, 1, 0))
		cols.append(g)
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_COLOR] = cols
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return am

func _build_village() -> void:
	_place("qt_hut_cottage", Vector3(-5, 0, -3), 0.0, 1.0)
	_place("qt_hut_long", Vector3(3, 0, -6), 1.1, 1.0)
	_place("qt_shed", Vector3(7.5, 0, 1), 0.6, 1.0)
	_place("qt_totem", Vector3(0, 0, 2), 0.0, 1.0)
	_place("qt_fence", Vector3(0, 0, 6), 0.4, 1.0)
	_place("qt_fence_gate", Vector3(-2, 0, 7.5), 0.2, 1.0)
	_place("qt_fire", Vector3(1.2, 0, 3.4), 0.0, 1.0)
	_place("qt_dryrack", Vector3(-3.5, 0, 4.2), 1.9, 1.0)
	_place("qt_bridge", Vector3(9.2, 0.02, 5.6), 0.4, 1.0)
	_place("qt_ladder", Vector3(-6.4, 0, 7.4), -1.0, 1.0)

func _build_forest() -> void:
	var keys := ["qt_tree_broad", "qt_tree_conifer", "qt_tree_snag"]
	for i in 26:
		var ang := _rng.randf() * TAU
		var rad := _rng.randf_range(10.0, 16.0)
		_place(keys[_rng.randi() % keys.size()],
			Vector3(cos(ang) * rad, 0, sin(ang) * rad), _rng.randf() * TAU,
			_rng.randf_range(0.85, 1.3))

func _build_scatter() -> void:
	var small := ["qt_grass", "qt_grass_tall", "qt_fern", "qt_shrub",
		"qt_rock_a", "qt_rock_b", "qt_rock_c", "qt_flower", "qt_deadwood"]
	for i in 90:
		var pos := Vector3(_rng.randf_range(-13, 13), 0, _rng.randf_range(-13, 13))
		_place(small[_rng.randi() % small.size()], pos, _rng.randf() * TAU,
			_rng.randf_range(0.7, 1.2))

func _place(key: String, pos: Vector3, yaw: float, sc: float) -> void:
	if not _ps.has(key):
		push_warning("AB_MISSING %s" % key)
		return
	var inst := (_ps[key] as PackedScene).instantiate() as Node3D
	inst.position = pos
	inst.rotation.y = yaw
	inst.scale = Vector3.ONE * sc
	add_child(inst)
	_count += 1
	_apply(inst)

func _apply(n: Node) -> void:
	if n is MeshInstance3D:
		var mi := n as MeshInstance3D
		if mi.mesh != null:
			if _mode == "A":
				for s in range(mi.mesh.get_surface_count()):
					var m := mi.get_active_material(s)
					if m is BaseMaterial3D:
						var bm := (m as BaseMaterial3D).duplicate() as BaseMaterial3D
						bm.vertex_color_use_as_albedo = true
						bm.vertex_color_is_srgb = false
						bm.cull_mode = BaseMaterial3D.CULL_BACK
						mi.set_surface_override_material(s, bm)
			else:
				mi.material_override = _mat()
				if _mode == "C" or _mode == "D":
					var t := 1.0 + _rng.randf_range(-0.03, 0.03)
					mi.set_instance_shader_parameter("biome_tint",
						Color(t * 1.02, t, t * 0.97, 1.0))
	for c in n.get_children():
		_apply(c)
