# -*- coding: utf-8 -*-
## 篝火 —— F2「天黑必须点火」的落点，也是 F1 采集闭环的第一个去处。
##
## 挂法：world_gen 摆好 props/campfire 之后，作为**子节点**挂上去（和 harvestable 同套路），
## 视觉仍是父节点的 GLB。本脚本只负责「点/灭 + 光 + 火焰粒子 + 烧尽」。
##
## 设计取舍：
##   · **开局全灭**。营地有人生活的痕迹，但火得自己点——否则玩家永远学不会木头有用。
##   · 点一次消耗 1 木头。背包没有木头时提示「需要木头」而不是静默失败，
##     否则玩家会以为「点了没反应」是 bug。
##   · 燃尽后回落到「可以再点」，不销毁节点：篝火是地标，消失比熄灭更让人困惑。
##   · 光只在点燃且天暗时有存在感：白天靠火焰粒子读「这里有火」，晚上靠 OmniLight 照路。
##     白天不把灯关掉（会让火看起来"没热量"），只是把能量压到不污染日光。
##
## 刻意不做的事：不碰生成器、不改父节点 transform、不自己找玩家（与 harvestable 一致）。

extends "res://scripts/interaction/interactable.gd"

## 一捆木头能烧多久（秒）
const BURN_TIME := 240.0
## 点燃消耗
const WOOD_COST := 1
## 光源
const LIGHT_RANGE := 15.0
const LIGHT_ENERGY := 7.5
## 火焰粒子上限（低配档由 quality.gd 统一降，这里给基准）
const FLAME_AMOUNT := 42

var _lit: bool = false
var _burn: float = 0.0
## 已烧过的累计（用于「余烬」视觉：烧得越久，火越小）
var _consumed: float = 0.0
## 点燃瞬间的光爆（0→1 衰减），没有音效系统时的替代反馈
var _flash: float = 0.0
var _light: OmniLight3D = null
var _flame: GPUParticles3D = null
var _ember: GPUParticles3D = null
var _t := 0.0
var _flicker_seed := 0.0
var _dn: Node = null

func _ready() -> void:
	add_to_group(&"interactable")
	add_to_group(&"campfire")
	_flicker_seed = fmod(float(get_instance_id() % 1000) * 0.137, TAU)
	_build_hit_area()
	_build_light()
	_build_flame()
	_dn = get_tree().get_first_node_in_group(&"day_night")
	_apply_state()

## props 带碰撞体，但它只是 StaticBody3D——Interactor 的 _resolve() 是**向上**找
## 可交互祖先，而玩法脚本挂在 props 实例的**子节点**上，走不到。
## 所以和 harvestable 一样自建一个只被射线打到、不参与物理的 Area3D：
## 射线命中它 → 向上一步就是 Campfire 自己 → 命中。
func _build_hit_area() -> void:
	var area := Area3D.new()
	area.name = "HitArea"
	area.collision_layer = 1
	area.collision_mask = 0
	area.monitoring = false
	area.monitorable = true
	var cs := CollisionShape3D.new()
	var cyl := CylinderShape3D.new()
	cyl.radius = 0.75
	cyl.height = 1.0
	cs.shape = cyl
	cs.position.y = 0.4
	area.add_child(cs)
	add_child(area)

# ---------------------------------------------------------------- 生成期注入
## world_gen 调用；s 是 props 的等比缩放，用来把光照/粒子按篝火大小缩放
func setup(_meta: Dictionary, _s: float) -> void:
	prompt = "点燃篝火"
	interaction_id = &"campfire"
	max_distance = 3.2

# ---------------------------------------------------------------- 构建
## 篝火模型本身没有光源，夜里只是一坨暗木头。
## 灯挂在父节点原点上方 0.55 m（火堆中心略上），不投阴影：
## 三座篝火都开阴影会让夜间帧率掉到不可用，而火光的"软"正是它好看的地方。
func _build_light() -> void:
	_light = OmniLight3D.new()
	_light.name = "FireLight"
	_light.position = Vector3(0, 0.55, 0)
	_light.light_color = Color(1.0, 0.62, 0.28)
	_light.omni_range = LIGHT_RANGE
	_light.omni_attenuation = 1.4
	_light.light_energy = 0.0
	_light.shadow_enabled = false
	# 篝火的光应该"贴地扩散"，默认的全向衰减在斜视下会照出一圈硬边
	_light.light_specular = 0.15
	add_child(_light)

func _build_flame() -> void:
	_flame = GPUParticles3D.new()
	_flame.name = "Flame"
	_flame.amount = FLAME_AMOUNT
	_flame.lifetime = 0.75
	_flame.preprocess = 0.75
	_flame.randomness = 0.85
	_flame.position = Vector3(0, 0.18, 0)
	_flame.visibility_aabb = AABB(Vector3(-1.6, -0.4, -1.6), Vector3(3.2, 3.0, 3.2))
	_flame.emitting = false
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.20
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 14.0
	pm.initial_velocity_min = 0.55
	pm.initial_velocity_max = 1.35
	pm.gravity = Vector3(0, 0.55, 0)
	pm.scale_min = 0.55
	pm.scale_max = 1.25
	pm.damping_min = 0.4
	pm.damping_max = 1.0
	# 亮黄 → 橙 → 暗红 → 透明：这段色带是"火"读起来像火的关键，
	# 单色粒子只会像一团橙色雾
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.30, 0.70, 1.0])
	g.colors = PackedColorArray([
		Color(1.00, 0.96, 0.72, 0.00),
		Color(1.00, 0.80, 0.34, 0.95),
		Color(0.92, 0.42, 0.12, 0.70),
		Color(0.28, 0.06, 0.03, 0.00),
	])
	var gt := GradientTexture1D.new()
	gt.gradient = g
	pm.color_ramp = gt
	_flame.process_material = pm
	_flame.draw_pass_1 = _soft_quad(Vector2(0.30, 0.38),
		Color(1.0, 0.86, 0.55, 1.0), 3.4)
	add_child(_flame)

	# 火星：数量少、速度快、飞得高，让火焰顶端有"碎屑"
	_ember = GPUParticles3D.new()
	_ember.name = "Ember"
	_ember.amount = 10
	_ember.lifetime = 1.9
	_ember.preprocess = 1.9
	_ember.randomness = 1.0
	_ember.position = Vector3(0, 0.30, 0)
	_ember.visibility_aabb = AABB(Vector3(-2.2, -0.4, -2.2), Vector3(4.4, 4.5, 4.4))
	_ember.emitting = false
	var em := ParticleProcessMaterial.new()
	em.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	em.emission_sphere_radius = 0.16
	em.direction = Vector3(0, 1, 0)
	em.spread = 22.0
	em.initial_velocity_min = 0.9
	em.initial_velocity_max = 2.0
	em.gravity = Vector3(0, 1.1, 0)
	em.scale_min = 0.5
	em.scale_max = 1.1
	em.turbulence_enabled = true
	em.turbulence_noise_strength = 1.4
	em.turbulence_noise_scale = 0.9
	em.color = Color(1.0, 0.66, 0.26, 1.0)
	_ember.process_material = em
	_ember.draw_pass_1 = _soft_quad(Vector2(0.045, 0.045),
		Color(1.0, 0.72, 0.30, 1.0), 3.6)
	add_child(_ember)

## 径向渐变的公告板贴图（复制自 ambient_fx 的做法，但带发光，
## 让火焰粒子超过 glow_hdr_threshold 后晕开成光团而不是硬方块）
func _soft_quad(size: Vector2, col: Color, emission: float) -> QuadMesh:
	var q := QuadMesh.new()
	q.size = size
	var m := StandardMaterial3D.new()
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.vertex_color_use_as_albedo = true
	m.albedo_color = col
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.45, 1.0])
	g.colors = PackedColorArray([
		Color(1, 1, 1, 1), Color(1, 1, 1, 0.40), Color(1, 1, 1, 0)])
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

# ---------------------------------------------------------------- 交互
func can_interact(_actor: Node3D) -> bool:
	return enabled and not _lit

func get_prompt(_actor: Node3D) -> String:
	if _lit:
		return "（燃烧中）"
	if _wood_have() < WOOD_COST:
		return "点燃篝火（需木头）"
	return "点燃篝火"

func _on_interact(actor: Node3D) -> void:
	if _lit:
		return
	var inv := get_tree().get_first_node_in_group(&"inventory")
	if inv == null:
		return
	if _wood_have() < WOOD_COST:
		# 没木头：不消耗、不点燃，只把提示换成"需木头"（get_prompt 下一帧就会显示）
		# 这里不改任何状态——玩家走开再回来，条件还是一样的。
		return
	if inv.has_method("take"):
		inv.call("take", "wood", WOOD_COST)
	else:
		# 背包还没有 take()：用 add 的负数走不通，直接改 counts 是越界。
		# 宁可点不着，也不要绕过去把背包改坏。
		push_warning("篝火：背包没有 take()，无法扣木头，点燃取消")
		return
	_lit = true
	_burn = BURN_TIME
	_consumed = 0.0
	_apply_state()
	# 点燃的反馈：光爆一下 + 一声"呼"。之前只有光爆，火是"无声地着了"，
	# 音效系统建好后这条 fire_light 一直没人调。
	_flash = 1.0
	_sfx("fire_light")
	# 点燃后立刻挂上持续的"噼啪"：火不能只有点火那一秒有声音
	var a := get_tree().get_first_node_in_group(&"audio")
	if a != null and a.has_method("fire_on"):
		a.call("fire_on", global_position)

## 音效走组发现，没有 audio 系统时静默 —— 点火不依赖音效。
## 3D 定位（pos 非零）让火声从火堆那个方向过来，而不是贴在耳朵上。
func _sfx(id: String) -> void:
	var a := get_tree().get_first_node_in_group(&"audio")
	if a != null and a.has_method("play"):
		a.play(id, global_position)

func _wood_have() -> int:
	var inv := get_tree().get_first_node_in_group(&"inventory")
	if inv == null:
		return 0
	return int(inv.call("count_of", "wood"))

# ---------------------------------------------------------------- 状态与表现
func _apply_state() -> void:
	if _flame != null:
		_flame.emitting = _lit
	if _ember != null:
		_ember.emitting = _lit
	if _light != null and not _lit:
		_light.light_energy = 0.0

func _process(delta: float) -> void:
	if not _lit:
		return
	_t += delta
	_burn -= delta
	_consumed += delta
	# 烧到后 35% 时火势渐弱：让"快灭了"这件事在视觉上可读，
	# 而不是时间一到忽然全黑
	var fade := clampf(_burn / (BURN_TIME * 0.35), 0.0, 1.0)
	var weak := lerpf(0.45, 1.0, fade)
	# 夜色因子：白天灯光压到 0.25（留一点暖色，不至于像"开着灯晒太阳"）
	var night := 1.0
	if _dn != null:
		var tt: float = _dn.get("t")
		night = clampf(smoothstep(0.18, 0.30, tt) * (1.0 - smoothstep(0.70, 0.86, tt)), 0.0, 1.0)
		night = 1.0 - night
	var base := lerpf(0.25, 1.0, night)
	# 闪烁：两条不同频率的正弦叠加，比单频更像真火（单频会读出"呼吸灯"）
	var f := 0.86 \
		+ 0.09 * sin(_t * 11.3 + _flicker_seed) \
		+ 0.05 * sin(_t * 23.7 + _flicker_seed * 2.3)
	if _flash > 0.0:
		_flash = maxf(0.0, _flash - delta * 2.8)
		f += _flash * 0.9
	if _light != null:
		_light.light_energy = LIGHT_ENERGY * base * weak * f
		# 光源位置跟着火苗头部轻微游走，静止的点光在斜视下会显得"贴"在地上
		_light.position.x = 0.055 * sin(_t * 7.1 + _flicker_seed)
		_light.position.z = 0.055 * cos(_t * 5.9 + _flicker_seed)
	if _burn <= 0.0:
		_lit = false
		_apply_state()
		_fire_off()

## 火灭了：把持续的噼啪降下来再停（硬切会"啪"一声）
func _fire_off() -> void:
	var a := get_tree().get_first_node_in_group(&"audio")
	if a != null and a.has_method("fire_off"):
		a.call("fire_off")

## 对外只读状态（survival / HUD 优先走这个，不去读 _lit 私有字段）
func is_lit() -> bool:
	return _lit

## 存档用：把火的状态压缩成一个能 JSON 化的字典
func save_state() -> Dictionary:
	return {"lit": _lit, "burn": _burn, "consumed": _consumed}

func load_state(d: Dictionary) -> void:
	_lit = bool(d.get("lit", false))
	_burn = float(d.get("burn", BURN_TIME))
	_consumed = float(d.get("consumed", 0.0))
	_apply_state()
	# 读档时火还在烧：把持续音补挂上。延一帧，等节点进场再拿 global_position
	if _lit:
		_light_up.call_deferred()

func _light_up() -> void:
	var a := get_tree().get_first_node_in_group(&"audio")
	if a != null and a.has_method("fire_on"):
		a.call("fire_on", global_position)
