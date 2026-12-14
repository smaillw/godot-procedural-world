extends Node
## 只读内省：确认本版 Godot 的 MultiMesh / GeometryInstance3D / ProjectSettings
## 在「LOD、剔除、阴影、逐实例色」上有哪些可用开关。不建场景、不依赖 .tscn。

func _ready() -> void:
	print("APIV v=%s" % Engine.get_version_info()["string"])

	var mm_props: Array[String] = []
	for p in ClassDB.class_get_property_list("MultiMesh", true):
		mm_props.append(String(p["name"]))
	mm_props.sort()
	print("APIV multimesh_props=%s" % ",".join(PackedStringArray(mm_props)))

	var mm_meth: Array[String] = []
	for m in ClassDB.class_get_method_list("MultiMesh", true):
		mm_meth.append(String(m["name"]))
	mm_meth.sort()
	print("APIV multimesh_methods=%s" % ",".join(PackedStringArray(mm_meth)))

	var gi_props: Array[String] = []
	for p in ClassDB.class_get_property_list("GeometryInstance3D", true):
		gi_props.append(String(p["name"]))
	gi_props.sort()
	print("APIV gi_props=%s" % ",".join(PackedStringArray(gi_props)))

	# 与 LOD / 网格相关的工程设置键（默认值）
	var keys: Array[String] = []
	for k in ProjectSettings.get_property_list():
		if not (k.has("name")):
			continue
		var n := String(k["name"])
		if n.contains("lod") or n.contains("mesh_lod") or n.contains("occlusion") \
				or n.contains("multimesh") or n.contains("ssao") or n.contains("visibility"):
			keys.append("%s=%s" % [n, str(ProjectSettings.get_setting(n))])
	keys.sort()
	for k in keys:
		print("APIV set %s" % k)

	# MultiMesh 是否支持 mesh LOD：直接查有没有 lod 相关方法/属性
	var lod_hits: Array[String] = []
	for s in mm_props + mm_meth + gi_props:
		if s.contains("lod"):
			lod_hits.append(s)
	print("APIV lod_hits=%s" % ",".join(PackedStringArray(lod_hits)))

	get_tree().quit()
