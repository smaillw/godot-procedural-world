extends SceneTree
# 列出指定点附近已放置的资产实例（键/位置/缩放），用于定位「平放巨板」这类摆放 bug。
# 用法：--script res://tools/probe_place.gd -- x z radius

var _cx := -6.0
var _cz := -4.0
var _r := 18.0
var _frame := 0

func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() >= 3:
		_cx = float(a[0]); _cz = float(a[1]); _r = float(a[2])

func _process(_dt: float) -> bool:
	_frame += 1
	if _frame < 260:
		return false
	var scene: Node = load("res://scenes/world.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	await process_frame
	var lines: Array[String] = []
	var n := 0
	for mm in _all_mm(scene):
		var key := String(mm.get_meta("asset_key", ""))
		if key == "":
			key = String(mm.name)
		var mmi: MultiMeshInstance3D = mm
		if mmi.multimesh == null:
			continue
		var cnt := mmi.multimesh.instance_count
		for i in range(cnt):
			var t := mmi.multimesh.get_instance_transform(i)
			var p := t.origin
			var dx := p.x - _cx
			var dz := p.z - _cz
			if dx * dx + dz * dz <= _r * _r:
				var s := t.basis.get_scale()
				lines.append("%-22s pos=(%.1f, %.2f, %.1f) scale=(%.2f, %.2f, %.2f)" % [key, p.x, p.y, p.z, s.x, s.y, s.z])
				n += 1
	lines.sort()
	var f := FileAccess.open("D:/游戏/建模/_work/w2/place_dump.txt", FileAccess.WRITE)
	f.store_string("center=(%.1f,%.1f) r=%.1f n=%d\n" % [_cx, _cz, _r, n])
	for L in lines:
		f.store_line(L)
	f.close()
	print("PLACE_DUMP n=%d" % n)
	quit(0)
	return true

func _all_mm(n: Node, out: Array = []) -> Array:
	if n is MultiMeshInstance3D:
		out.append(n)
	for c in n.get_children():
		_all_mm(c, out)
	return out