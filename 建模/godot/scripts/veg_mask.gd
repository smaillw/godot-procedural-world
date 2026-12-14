extends Node
## 叶片掩膜（2026-12-09）。
##
## 为什么要有这一层：
##   全屏深度描边只能看到「深度断口」。「一片叶子对天空」和「一块石头对地面」在深度上
##   是同一种东西，靠阈值/色相/落差都分不开；要按语义排除叶片，只能给描边一张
##   「哪里是叶」的掩膜。
##
## 做法：
##   * 一个独立的 1/4 分辨率 SubViewport（own_world_3d，黑底、无环境），
##     里面放树模型的**替身**（共享 Mesh，材质换成 shaders/veg_mask.gdshader）；
##   * 掩膜着色器用与树 shader 完全相同的 bark 判据，叶片写白、树皮写黑；
##   * 替身按 Mesh 资源合并成 MultiMesh（几个 GLB × 若干变体 → 十几次 draw call，
##     不是 486 次），否则掩膜 pass 会把帧率打到 1/3；
##   * 每帧把主相机的位置/朝向/FOV 同步给掩膜相机；树是静态的，只在区块增删时重建。
##
## 开销：1/4 分辨率 + MultiMesh 合并后实测个位数百分比（见 probe_mask_cost.gd）。
## 关掉（OutlinePass.enabled=false）时 SubViewport 直接停更。

const MASK_SHADER := preload("res://shaders/veg_mask.gdshader")
const MASK_SIZE := Vector2i(320, 180)
const MASK_FAR := 100.0
const SYNC_INTERVAL := 0.5

var vp: SubViewport
var cam: Camera3D
var root3d: Node3D
var mat: ShaderMaterial

var _tree_ids := {}
var _sync_t := 0.0
var _active := true
var _done_first := false
var _frame_i := 0
var _changed_frame := true
var _last_cam := Vector3(1e9, 0, 0)
const MASK_NEAR_R := 80.0   # 描边 max_dist 65 m，掩膜只留 80 m 内的树
const REBUILD_MOVE := 20.0


func _ready() -> void:
	mat = ShaderMaterial.new()
	mat.shader = MASK_SHADER

	vp = SubViewport.new()
	vp.name = "VegMaskViewport"
	vp.size = MASK_SIZE
	vp.own_world_3d = true
	vp.transparent_bg = false
	vp.disable_3d = false
	vp.msaa_3d = Viewport.MSAA_DISABLED
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	vp.use_taa = false
	vp.use_debanding = false
	vp.render_target_clear_mode = SubViewport.CLEAR_MODE_ALWAYS
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(vp)

	root3d = Node3D.new()
	root3d.name = "MaskRoot"
	vp.add_child(root3d)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0, 0, 0)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.glow_enabled = false
	env.fog_enabled = false
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR

	cam = Camera3D.new()
	cam.name = "MaskCam"
	cam.environment = env
	cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	cam.keep_aspect = Camera3D.KEEP_HEIGHT
	cam.near = 0.06
	cam.far = MASK_FAR
	cam.fov = 70.0
	vp.add_child(cam)
	cam.current = true

	_sync()


func texture() -> Texture2D:
	return vp.get_texture() if vp != null else null


func set_active(on: bool) -> void:
	_active = on
	if vp != null:
		vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS if on else SubViewport.UPDATE_DISABLED


func _process(dt: float) -> void:
	if not _active:
		return
	# 掩膜隔帧更新（相机移动时也够用）：描边只借它做「这片是不是叶」的开关，
	# 半帧滞后在 1~2 px 内不可见，却把掩膜的逐帧成本砍半。
	_frame_i += 1
	_changed_frame = (_frame_i & 1) == 0
	if vp != null:
		vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS if _changed_frame else SubViewport.UPDATE_DISABLED
	_sync_t += dt
	if _sync_t >= SYNC_INTERVAL:
		_sync_t = 0.0
		_sync()
	var c := get_viewport().get_camera_3d()
	if c == null:
		return
	# 主视口尺寸变了（窗口拉伸/分辨率档）时，掩膜跟着换同比例的 1/4 尺寸，
	# 否则 SCREEN_UV 对不上，叶缘会错位。
	var vs := get_viewport().get_visible_rect().size
	var want := Vector2i(maxi(64, int(vs.x * 0.25)), maxi(36, int(vs.y * 0.25)))
	if vp.size != want:
		vp.size = want
	cam.global_transform = c.global_transform
	cam.fov = c.fov
	cam.near = maxf(c.near, 0.01)
	cam.far = minf(c.far, MASK_FAR)
	# 玩家走出 20 m 以上，70~80 m 那圈树换了一批，替身要重建
	if cam.global_position.distance_to(_last_cam) > REBUILD_MOVE:
		_sync(true)


## 把主世界的树替身搬进掩膜世界。
## 树是静态的，替身按 mesh 资源合并成 MultiMesh；只在树集合变化（流式区块）时重建。
func _sync(force: bool = false) -> void:
	var ids := {}
	for n in get_tree().get_nodes_in_group("tree"):
		var n3 := n as Node3D
		if n3 == null:
			continue
		ids[n3.get_instance_id()] = true
	var changed := force or ids.size() != _tree_ids.size()
	if not changed:
		for id in ids.keys():
			if not _tree_ids.has(id):
				changed = true
				break
	# 集合没变也要在第一次把替身建起来（生成早期 group 还是空的）
	if not changed and _done_first:
		return
	_tree_ids = ids
	_done_first = true
	_last_cam = cam.global_position
	_rebuild()


func _rebuild() -> void:
	for c in root3d.get_children():
		c.queue_free()

	# 1) 收集：mesh 资源 -> Array[Transform3D]（只收掩膜相机 80 m 内的树）
	var groups := {}
	var origin := cam.global_position
	for n in get_tree().get_nodes_in_group("tree"):
		var n3 := n as Node3D
		if n3 == null:
			continue
		if n3.global_position.distance_to(origin) > MASK_NEAR_R:
			continue
		for c in n3.find_children("*", "MeshInstance3D", true, false):
			var mi := c as MeshInstance3D
			if mi == null or mi.mesh == null:
				continue
			var key := mi.mesh.get_instance_id()
			if not groups.has(key):
				groups[key] = {"mesh": mi.mesh, "xf": []}
			(groups[key]["xf"] as Array).append(mi.global_transform)

	# 2) 每个 mesh 一个 MultiMeshInstance3D（draw call 从 486 降到十几个）
	for key in groups.keys():
		var g: Dictionary = groups[key]
		var xfs: Array = g["xf"]
		if xfs.is_empty():
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = g["mesh"] as Mesh
		mm.instance_count = xfs.size()
		for i in xfs.size():
			mm.set_instance_transform(i, xfs[i] as Transform3D)
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.material_override = mat
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		root3d.add_child(mmi)


func _exit_tree() -> void:
	if vp != null:
		vp.queue_free()
		vp = null
