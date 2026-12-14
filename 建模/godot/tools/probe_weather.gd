extends SceneTree
# 校验 --weather= / --skytime= 的 substr 是否真的错位（INDEX.md 待办第 2 条）
var _f := 0

func _init() -> void:
	root.add_child(load("res://scenes/world.tscn").instantiate())

func _find(n: Node, grp: String) -> Node:
	if n.is_in_group(grp):
		return n
	for c in n.get_children():
		var r := _find(c, grp)
		if r != null:
			return r
	return null

func _process(_d: float) -> bool:
	_f += 1
	if _f < 20:
		return false
	var dn := _find(root, "day_night")
	if dn == null:
		print("WPROBE no day_night")
		quit(1)
		return true
	print("WPROBE args=%s" % str(OS.get_cmdline_user_args()))
	print("WPROBE rain_intensity=%.3f" % dn.rain_intensity())
	var sk = dn.get("_sky_time")
	print("WPROBE sky_time=%.3f" % float(sk))
	quit(0)
	return true
