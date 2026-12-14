extends Node3D
## 最小探针：只测一件资产，确认 LOD/surface/材质状态，然后立刻退出。
## （前面遍历 26 件的版本在 _ready 里卡死，改成逐帧推进 + 硬退出。）

const DIR := "res://assets/quad"
var _names: Array = []
var _i := 0
var _frames := 0
var _tris_total := 0

func _ready() -> void:
	var d := DirAccess.open(DIR)
	d.list_dir_begin()
	var fn := d.get_next()
	while fn != "":
		if fn.ends_with(".glb"):
			_names.append(fn.trim_suffix(".glb"))
		fn = d.get_next()
	_names.sort()
	print("QP count=", _names.size())

func _process(_dt: float) -> void:
	_frames += 1
	if _frames < 3:
		return
	if _i >= _names.size():
		print("QP_TOTAL tris=%d assets=%d" % [_tris_total, _names.size()])
		print("QP done")
		get_tree().quit()
		return
	var n: String = _names[_i]
	_i += 1
	var ps: PackedScene = load(DIR + "/" + n + ".glb")
	if ps == null:
		print("QP_ERR load ", n)
		return
	var root := ps.instantiate()
	var mi: MeshInstance3D = null
	for c in root.get_children():
		if c is MeshInstance3D:
			mi = c
			break
	if mi == null or mi.mesh == null:
		print("QP_ERR mesh ", n)
		root.free()
		return
	var m: Mesh = mi.mesh
	var sc := m.get_surface_count()
	var tris := 0
	for s in sc:
		var arr := m.surface_get_arrays(s)
		var idx = arr[Mesh.ARRAY_INDEX]
		if idx != null:
			tris += int((idx as PackedInt32Array).size() / 3)
		else:
			tris += int((arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3)
	_tris_total += tris
	var lodc := -1
	var lods: Variant = m.call("_surface_get_lods", 0)
	if lods is Array:
		lodc = (lods as Array).size()
	if lodc > 0:
		print("QPLOD %s lods=%d first_lod_tris=%d" % [n, lodc,
			int(((lods as Array)[0] as PackedInt32Array).size() / 3) if (lods as Array)[0] is PackedInt32Array else -1])
	var aabb := m.get_aabb()
	var mat := m.surface_get_material(0)
	var cull := -1
	var vca := false
	var srgb := false
	if mat is StandardMaterial3D:
		cull = (mat as StandardMaterial3D).cull_mode
		vca = (mat as StandardMaterial3D).vertex_color_use_as_albedo
		srgb = (mat as StandardMaterial3D).vertex_color_is_srgb
	print("QP %s surfs=%d tris=%d lodc=%d aabb=[%.2f %.2f %.2f]+[%.2f %.2f %.2f] cull=%d vca=%s srgb=%s" % [
		n, sc, tris, lodc, aabb.position.x, aabb.position.y, aabb.position.z,
		aabb.size.x, aabb.size.y, aabb.size.z, cull, str(vca), str(srgb)])
	root.free()
