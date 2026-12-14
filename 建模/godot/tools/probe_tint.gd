extends SceneTree
# 校验房屋逐栋 tint 是否真的挂上了 material_override
var _f := 0
var _ready_done := false
var _last := -1
var _stable := 0

func _init() -> void:
	var scn: PackedScene = load("res://scenes/world.tscn")
	var w = scn.instantiate()
	root.add_child(w)

func _count_mmi(n: Node) -> int:
	var c := 0
	if n is MultiMeshInstance3D:
		c += (n as MultiMeshInstance3D).multimesh.instance_count if (n as MultiMeshInstance3D).multimesh else 0
	for ch in n.get_children():
		c += _count_mmi(ch)
	return c

func _process(_d: float) -> bool:
	_f += 1
	if _f < 8:
		return false
	var c := _count_mmi(root)
	if c > 0 and c == _last:
		_stable += 1
	else:
		_stable = 0
	_last = c
	if _stable < 12 and _f < 900:
		return false
	var world := root.get_node_or_null("World")
	if world == null:
		print("PROBE_TINT no world")
		quit(1)
		return true
	var seen := 0
	var tinted := 0
	var tints := {}
	for n in world.get_children():
		if not (n is Node3D):
			continue
		var nm := String(n.name)
		if not (nm.begins_with("hut") or nm.begins_with("shed") or nm.begins_with("qt_hut")):
			continue
		seen += 1
		var mi := _find_mi(n)
		if mi != null and mi.material_override != null:
			tinted += 1
			var col: Color = (mi.material_override as StandardMaterial3D).albedo_color
			var k := "%.2f/%.2f/%.2f" % [col.r, col.g, col.b]
			tints[k] = int(tints.get(k, 0)) + 1
	print("PROBE_TINT seen=%d tinted=%d variants=%d %s" % [seen, tinted, tints.size(), str(tints)])
	quit(0)
	return true

func _find_mi(n: Node) -> MeshInstance3D:
	if n is MeshInstance3D:
		return n as MeshInstance3D
	for ch in n.get_children():
		var r := _find_mi(ch)
		if r != null:
			return r
	return null
