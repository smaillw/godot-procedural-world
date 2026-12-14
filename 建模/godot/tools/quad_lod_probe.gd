extends Node
## LOD 行为探针：同一批几何、同一机位，MultiMesh 与逐 MeshInstance3D 对照，
## 看「远处小物体」的图元数是否被引擎的 mesh LOD 削下来。
##
## 用法：
##   ... res://tools/quad_lod_probe.tscn -- --mode=mm --n=400 --dist=120 --zoom=1
##   --mode=mm|plain   MultiMesh / 逐实例
##   --n=400           实例数
##   --dist=120        实例中心到相机的水平距离（米）
##   --spread=0.35     横向散布比例（相对 dist）
##   --bias=0.0        GeometryInstance3D.lod_bias
##   --res=WxH

var _mode := "mm"
var _n := 400
var _dist := 120.0
var _spread := 0.35
var _bias := 0.0
var _mesh_name := "qt_tree_broad"
var _out := ""
var _settled := -1
var _frames := 0
var _want := 120
var _ms_sum := 0.0
var _ms_n := 0
var _last_now := 0
var _last_ms := 0.0
var _cull := 2

func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--mode="):
			_mode = a.trim_prefix("--mode=")
		elif a.begins_with("--n="):
			_n = int(a.trim_prefix("--n="))
		elif a.begins_with("--dist="):
			_dist = float(a.trim_prefix("--dist="))
		elif a.begins_with("--spread="):
			_spread = float(a.trim_prefix("--spread="))
		elif a.begins_with("--bias="):
			_bias = float(a.trim_prefix("--bias="))
		elif a.begins_with("--mesh="):
			_mesh_name = a.trim_prefix("--mesh=")
		elif a.begins_with("--out="):
			_out = a.trim_prefix("--out=")
		elif a.begins_with("--thresh="):
			ProjectSettings.set_setting("rendering/mesh_lod/lod_change/threshold_pixels",
				float(a.trim_prefix("--thresh=")))
		elif a.begins_with("--cull="):
			_cull = int(a.trim_prefix("--cull="))
		elif a.begins_with("--frames="):
			_want = int(a.trim_prefix("--frames="))
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0

	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.05, 0.05, 0.06)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.6, 0.6, 0.6)
	env.ssao_enabled = false
	env.glow_enabled = false
	env.fog_enabled = false
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	we.environment = env
	add_child(we)

	var cam := Camera3D.new()
	cam.position = Vector3(0, 5.0, 0)
	cam.fov = 72.0
	cam.near = 0.1
	cam.far = 4000.0
	add_child(cam)
	cam.current = true

	var mesh := _load_mesh(_mesh_name)
	if mesh == null:
		get_tree().quit(3)
		return

	var half := float(_n) * 0.5
	var step := (_dist * _spread * 2.0) / maxf(1.0, float(_n))
	if _mode == "plain":
		for i in _n:
			var mi := MeshInstance3D.new()
			mi.mesh = mesh
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mi.lod_bias = _bias
			mi.position = Vector3((float(i) - half) * step, 0.0, -_dist)
			add_child(mi)
	else:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = mesh
		mm.instance_count = _n
		for i in _n:
			mm.set_instance_transform(i, Transform3D(Basis.IDENTITY,
				Vector3((float(i) - half) * step, 0.0, -_dist)))
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.lod_bias = _bias
		add_child(mmi)
	var tri := 0
	for s in range(mesh.get_surface_count()):
		var arr := mesh.surface_get_arrays(s)
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		tri += (idx.size() / 3) if idx.size() > 0 else (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3
	print("LODP built mode=%s n=%d dist=%.0f mesh=%s surf=%d tris=%d aabb=%s" % [
		_mode, _n, _dist, _mesh_name, mesh.get_surface_count(), tri,
		str(mesh.get_aabb().size)])

func _load_mesh(nm: String) -> Mesh:
	var ps: PackedScene = load("res://assets/quad/%s.glb" % nm)
	if ps == null:
		push_error("LODP 缺资源 " + nm)
		return null
	var root := ps.instantiate()
	var mesh: Mesh = null
	for c in root.get_children():
		if c is MeshInstance3D:
			mesh = (c as MeshInstance3D).mesh
			break
	root.free()
	if mesh == null:
		return null
	for s in range(mesh.get_surface_count()):
		var m := mesh.surface_get_material(s)
		if m is StandardMaterial3D:
			var sm := (m as StandardMaterial3D).duplicate() as StandardMaterial3D
			sm.vertex_color_use_as_albedo = true
			sm.vertex_color_is_srgb = false
			sm.cull_mode = (_cull as BaseMaterial3D.CullMode)
			mesh.surface_set_material(s, sm)
	return mesh

func _process(dt: float) -> void:
	var now := Time.get_ticks_msec()
	if _settled < 0:
		_settled = now
		return
	if now - _settled < 900:
		return
	_ms_sum += dt * 1000.0
	_ms_n += 1
	_frames += 1
	if _frames < _want:
		return
	var prim := Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)
	var dc := Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
	var objs := Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)
	var avg := _ms_sum / maxf(1.0, float(_ms_n))
	var line := "LODP mode=%s n=%d dist=%.0f bias=%.1f prim=%.0f draw_calls=%.0f objects=%.0f per_inst=%.2f frame_ms=%.3f fps=%.1f" % [
		_mode, _n, _dist, _bias, prim, dc, objs, prim / maxf(1.0, float(_n)),
		avg, 1000.0 / maxf(0.001, avg)]
	print(line)
	if _out != "":
		var f := FileAccess.open(_out, FileAccess.WRITE)
		if f != null:
			f.store_line(line)
			f.close()
	get_tree().quit()
