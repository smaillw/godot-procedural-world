# 空中粒子氛围：日间花粉 / 夜晚萤火虫 / 雨天雨幕。
# 发射盒围绕玩家移动；昼夜因子与雨量从 DayNight 节点读取。
extends Node3D

var _player: Node3D
var _day_night: Node
var _pollen: GPUParticles3D
var _fireflies: GPUParticles3D
var _rain: GPUParticles3D

func _ready() -> void:
	_player = get_parent().get_node("Player") as Node3D
	_day_night = get_parent().get_node("DayNight")
	_pollen = _make_pollen()
	_fireflies = _make_fireflies()
	_rain = _make_rain()
	add_child(_pollen)
	add_child(_fireflies)
	add_child(_rain)

func _process(_delta: float) -> void:
	if _player:
		global_position = _player.global_position
	var tt: float = _day_night.t
	var day_f := smoothstep(0.22, 0.30, tt) * (1.0 - smoothstep(0.70, 0.78, tt))
	var rain_f: float = _day_night.rain_intensity()
	_pollen.amount_ratio = day_f * (1.0 - rain_f * 0.85)
	_fireflies.amount_ratio = (1.0 - day_f) * (1.0 - rain_f)
	_rain.amount_ratio = clampf(rain_f, 0.0, 1.0)
	_rain.visible = rain_f > 0.03

# ---------------------------------------------------------------- 粒子工厂
func _base_pm(extents: Vector3, y_off: float) -> ParticleProcessMaterial:
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = extents
	pm.emission_shape_offset = Vector3(0, y_off, 0)
	pm.spread = 180.0
	pm.gravity = Vector3.ZERO
	return pm

func _gp(amount: int, lifetime: float, pm: ParticleProcessMaterial,
		mesh: Mesh) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = amount
	p.lifetime = lifetime
	p.preprocess = lifetime      # 预热，避免开场才从中心冒出
	p.randomness = 1.0
	p.visibility_aabb = AABB(Vector3(-26, -10, -26), Vector3(52, 24, 52))
	p.process_material = pm
	p.draw_pass_1 = mesh
	return p

# 软圆点贴图（径向渐变），避免方形公告板
func _soft_quad(size: Vector2, col: Color, emission: float, soft := true) -> QuadMesh:
	var q := QuadMesh.new()
	q.size = size
	var m := StandardMaterial3D.new()
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.albedo_color = col
	if soft:
		var g := Gradient.new()
		g.offsets = PackedFloat32Array([0.0, 0.5, 1.0])
		g.colors = PackedColorArray([
			Color(1, 1, 1, 1), Color(1, 1, 1, 0.45), Color(1, 1, 1, 0)])
		var gt := GradientTexture2D.new()
		gt.width = 32
		gt.height = 32
		gt.fill = GradientTexture2D.FILL_RADIAL
		gt.fill_from = Vector2(0.5, 0.5)
		gt.fill_to = Vector2(1.0, 0.5)
		gt.gradient = g
		m.albedo_texture = gt
	if emission > 0.0:
		m.emission_enabled = true
		m.emission = Color(col.r, col.g, col.b)
		m.emission_energy_multiplier = emission
	q.material = m
	return q

func _make_pollen() -> GPUParticles3D:
	var pm := _base_pm(Vector3(22, 3.5, 22), 1.4)
	pm.initial_velocity_min = 0.08
	pm.initial_velocity_max = 0.35
	pm.scale_min = 0.6
	pm.scale_max = 1.4
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 0.6
	pm.turbulence_noise_scale = 2.0
	return _gp(160, 9.0, pm, _soft_quad(Vector2(0.035, 0.035),
		Color(1.0, 0.95, 0.72, 0.40), 0.0))

func _make_fireflies() -> GPUParticles3D:
	var pm := _base_pm(Vector3(18, 2.2, 18), 1.6)
	pm.initial_velocity_min = 0.15
	pm.initial_velocity_max = 0.55
	pm.scale_min = 0.7
	pm.scale_max = 1.3
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 1.2
	pm.turbulence_noise_scale = 1.6
	# 发光 2.2 超过 glow_hdr_threshold(1.1)，夜里会晕开
	return _gp(90, 7.0, pm, _soft_quad(Vector2(0.05, 0.05),
		Color(0.62, 1.0, 0.32, 0.9), 2.2))

func _make_rain() -> GPUParticles3D:
	var pm := _base_pm(Vector3(24, 0.5, 24), 13.0)
	pm.direction = Vector3(0, -1, 0)
	pm.spread = 2.0
	pm.initial_velocity_min = 24.0
	pm.initial_velocity_max = 30.0
	pm.scale_min = 0.8
	pm.scale_max = 1.3
	return _gp(900, 0.9, pm, _soft_quad(Vector2(0.012, 0.35),
		Color(0.70, 0.78, 0.86, 0.42), 0.0, false))
