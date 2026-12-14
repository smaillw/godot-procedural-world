extends SceneTree
# 列出所有房屋实例的节点名、位置、material_override 状态
var _f := 0
var _last := -1
var _stable := 0

func _init() -> void:
	var scn: PackedScene = load("res://scenes/world.tscn")
	root.add_child(scn.instantiate())

func _count(n: Node) -> int:
	var c := 0
	if n is MultiMeshInstance3D:
		var m := (n as MultiMeshInstance3D).multimesh
		c += m.instance_count if m else 0
	for ch in n.get_children():
		c += _count(ch)
	return c

func _walk(n: Node, depth: int) -> void:
	for ch in n.get_children():
		var nm := String(ch.name)
		if nm.contains("hut") or nm.contains("shed") or nm.begins_with("qt_"):
			var mi := _find_mi(ch)
			var ov := "none"
			if mi and mi.material_override is StandardMaterial3D:
				var c: Color = (mi.material_override as StandardMaterial3D).albedo_color
				ov = "%.2f/%.2f/%.2f" % [c.r, c.g, c.b]
			elif mi and mi.mesh and mi.mesh.surface_get_material(0):
				ov = "no-override"
			print("NODE %s pos=%s ov=%s" % [nm, str(ch.position.round()), ov])
		if depth < 6:
			_walk(ch, depth + 1)

func _find_mi(n: Node) -> MeshInstance3D:
	if n is MeshInstance3D:
		return n as MeshInstance3D
	for c in n.get_children():
		var r := _find_mi(c)
		if r != null:
			return r
	return null

func _process(_d: float) -> bool:
	_f += 1
	if _f < 8:
		return false
	var c := _count(root)
	if c > 0 and c == _last:
		_stable += 1
	else:
		_stable = 0
	_last = c
	if _stable < 12 and _f < 900:
		return false
	_walk(root, 0)
	quit(0)
	return true
