extends SceneTree
# 只读摆放审计（不改生成）。
# 用法：--headless --path <工程> --script res://tools/place_audit.gd -- <out.txt> [radius]
# 输出：按类别的实例计数、包围盒底面与地面/水面的高差分布、悬空/过埋明细、
#       树石重叠对、距出生点距离分布、间距点表规模、缺失资源。

const SPAWN := Vector2(2049.0, 1274.0)

var _out := "D:/游戏/_shots/place_audit/audit.txt"
var _radius := 200.0
var _dbg := {"visit": 0, "mm": 0, "mm_dump": 0, "single": 0, "skip": {}, "bkeys": {}}

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		_out = String(args[0])
	if args.size() > 1:
		_radius = float(args[1])
	DirAccess.make_dir_recursive_absolute(_out.get_base_dir())

	var ps := load("res://scenes/world.tscn") as PackedScene
	var scene := ps.instantiate()
	root.add_child(scene)

	# 流式分帧生成：等待建队列清空 + 流水线空闲 + 节点数连续稳定
	var last := -1
	var stable := 0
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 240000:
		await process_frame
		var pend = scene.get("_pending_chunks")
		var busy := bool(scene.get("_stream_busy"))
		var chs = scene.get("_chunks")
		var nchunks: int = (chs as Dictionary).size() if chs is Dictionary else 0
		var c := _count_inst(scene)
		var idle: bool = nchunks >= 25 and (pend == null or (pend as Array).is_empty()) and not busy
		if idle and c > 0 and c == last:
			stable += 1
			if stable >= 90:
				break
		else:
			stable = 0
		last = c

	var entries: Array = []
	_collect(scene, entries, scene)
	_report(scene, entries)
	quit(0)


func _count_inst(n: Node) -> int:
	var c := 0
	if n is MultiMeshInstance3D or n is MeshInstance3D:
		c += 1
	for ch in n.get_children():
		c += _count_inst(ch)
	return c


func _collect(n: Node, out: Array, scene: Node) -> void:
	_dbg["visit"] = int(_dbg["visit"]) + 1
	# 区块容器的直接子级 = 一次 spawn（资源根）或一个批处理网格
	if String(n.name).begins_with("Chunk_"):
		for c in n.get_children():
			_collect_chunk_child(c, out, scene)
		return
	for ch in n.get_children():
		_collect(ch, out, scene)


func _collect_chunk_child(n: Node, out: Array, scene: Node) -> void:
	# 批量实例：headless 下 MultiMesh 读回是单位阵，只能靠生成期旁路
	var mm: MultiMesh = null
	if n is MultiMeshInstance3D:
		mm = (n as MultiMeshInstance3D).multimesh
	elif n is MeshInstance3D:
		mm = (n as MeshInstance3D).multimesh
	if mm != null:
		_dbg["mm"] = int(_dbg["mm"]) + 1
		var xfs: Array = scene.get_batch_dump_by_node(n.get_instance_id())
		if xfs.is_empty():
			xfs = scene.get_batch_dump(mm.get_instance_id())
		var nm := _base_name(String(n.name))
		if _cat(nm) == "":
			nm = _base_name(_mesh_key(mm.mesh))
		var bk := _dbg["bkeys"] as Dictionary
		bk[nm] = int(bk.get(nm, 0)) + mm.instance_count
		if not xfs.is_empty() and _cat(nm) != "":
			_dbg["mm_dump"] = int(_dbg["mm_dump"]) + 1
			var ab: AABB = mm.mesh.get_aabb() if mm.mesh else AABB()
			for xf in xfs:
				var gw: Transform3D = (n as Node3D).global_transform * (xf as Transform3D)
				var w: AABB = gw * ab
				out.append({"key": nm, "cat": _cat(nm), "p": w.get_center(), "box": w,
					"p0": gw.origin, "r": 0.5 * maxf(w.size.x, w.size.z)})
		return
	# 区块里的地形/水面是直挂 MeshInstance3D，不是摆件
	if n is MeshInstance3D:
		return
	if not (n is Node3D):
		return
	var box := _world_aabb(n)
	if box.size == Vector3.ZERO:
		return
	var mk := _first_mesh_key(n)
	if mk == "":
		return
	var nm2 := _base_name(mk)
	var cat2 := _cat(nm2)
	if cat2 == "":
		return
	_dbg["single"] = int(_dbg["single"]) + 1
	out.append({"key": nm2, "cat": cat2, "p": box.get_center(), "box": box,
		"p0": (n as Node3D).global_position,
		"r": 0.5 * maxf(box.size.x, box.size.z)})


func _first_mesh_key(n: Node) -> String:
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		return _mesh_key((n as MeshInstance3D).mesh)
	for c in n.get_children():
		var k := _first_mesh_key(c)
		if k != "":
			return k
	return ""


func _world_aabb(n: Node) -> AABB:
	var box := AABB()
	var has := false
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		var ms := n as MeshInstance3D
		box = ms.global_transform * ms.get_aabb()
		has = true
	for c in n.get_children():
		if c is MeshInstance3D:
			var mi := c as MeshInstance3D
			if mi.mesh != null:
				var b: AABB = mi.global_transform * mi.get_aabb()
				if not has:
					box = b
					has = true
				else:
					box = box.merge(b)
		elif c is Node3D:
			var b2 := _world_aabb(c)
			if b2.size != Vector3.ZERO:
				if not has:
					box = b2
					has = true
				else:
					box = box.merge(b2)
	return box


func _mesh_key(m: Mesh) -> String:
	if m == null:
		return ""
	var f := m.resource_path.get_file()
	var i := f.find("::")
	if i >= 0:
		f = f.substr(0, i)
	return f.get_basename()


func _base_name(s: String) -> String:
	var t := s
	var i := t.find("#")
	if i >= 0:
		t = t.substr(0, i)
	i = t.find("@")
	if i >= 0:
		t = t.substr(0, i)
	t = t.strip_edges().to_lower()
	# Godot 同名节点会加尾号（qt_rock_b2 / qt_grass_tall2）——归并回本体
	while t.length() > 1 and t[t.length() - 1] >= "0" and t[t.length() - 1] <= "9":
		t = t.substr(0, t.length() - 1)
	return t


func _cat(nm: String) -> String:
	var s := nm
	# 山体贴面单独一类：它们是「叠层/贴面」不是独立摆件
	if s.contains("cliff_slab") or s.contains("scree_pile") or s.contains("snow_patch"):
		return "mountain"
	# 死木优先（log/stump 不是石也不是树）
	if s.contains("stump") or s.contains("log") or s.contains("branch") or s == "snag":
		return "deadwood"
	if s.contains("tree") or s.contains("oak") or s.contains("verdant") \
			or s.contains("amethyst") or s.contains("willow") or s.contains("cypress") \
			or s.contains("palm") or s.contains("glowmoon") or s.contains("cherry") \
			or s.contains("blossom") or s.contains("birch") or s.contains("conifer") \
			or s.contains("snowpine") or s.contains("spruce") or s == "dead" \
			or s.contains("giant") or s.contains("young"):
		return "tree"
	if s.contains("rock") or s.contains("boulder") or s.contains("mossy") \
			or s.contains("cobble") or s.contains("pebble") or s.contains("rubble") \
			or s.contains("shale") or s.contains("crystal") or s.contains("cliff") \
			or s.contains("obelisk") or s.contains("pillar") or s.contains("arch") \
			or s.contains("wall") or s.contains("stairs") or s.contains("stone") \
			or s.contains("ruin") or s.contains("broken"):
		return "rock"
	if s.contains("grass") or s.contains("fern") or s.contains("shrub") \
			or s.contains("reeds") or s.contains("lily") or s.contains("carpet") \
			or s.contains("flower") or s.contains("patch"):
		return "grass"
	if s.contains("fire") or s.contains("hut") or s.contains("shed") \
			or s.contains("totem") or s.contains("fence") or s.contains("ladder") \
			or s.contains("item") or s.contains("harvest") or s.contains("shroom") \
			or s.contains("mushroom"):
		return "prop"
	return ""


func _report(scene: Node, entries: Array) -> void:
	var by_key := {}
	var cat_ground := {}
	var cat_dg := {}
	var floaters: Array = []
	var sunk: Array = []
	for e in entries:
		var p: Vector3 = e["p"]
		if Vector2(p.x - SPAWN.x, p.z - SPAWN.y).length() > _radius:
			continue
		var g: float = scene.call("ground_h", p.x, p.z)
		var d: float = (e["box"] as AABB).position.y - g
		var p0: Vector3 = e["p0"]
		var d0: float = p0.y - g
		var wl: float = scene.call("water_level_at", p.x, p.z)
		var dw: float = (e["box"] as AABB).position.y - wl
		e["dg"] = d
		e["d0"] = d0
		e["dw"] = dw
		var rec: Dictionary = by_key.get(e["key"], {"n": 0, "dg": [], "d0": [], "dw": [],
			"cat": e["cat"]})
		rec["n"] = int(rec["n"]) + 1
		(rec["dg"] as Array).append(d)
		(rec["d0"] as Array).append(d0)
		(rec["dw"] as Array).append(dw)
		by_key[e["key"]] = rec
		# 轴心口径：悬空/过埋按「轴心-地面」判（树/草的模型自带埋深，包围盒底会误报）
		var ca: Dictionary = cat_ground.get(e["cat"], {"n": 0, "bad": 0})
		ca["n"] = int(ca["n"]) + 1
		if d0 > 0.30 or d0 < -0.60:
			ca["bad"] = int(ca["bad"]) + 1
		cat_ground[e["cat"]] = ca
		if not cat_dg.has(e["cat"]):
			cat_dg[e["cat"]] = []
		(cat_dg[e["cat"]] as Array).append(d0)
		if d0 > 0.30:
			floaters.append(e)
		elif d0 < -0.60:
			sunk.append(e)

	var lines: Array[String] = []
	lines.append("# place_audit  radius=%.0f  entries=%d" % [_radius, entries.size()])
	lines.append("")
	lines.append("## 分类汇总（d0=轴心-地面；dg=包围盒底-地面；bad=|d0| 越界: >0.30 / <-0.60）")
	lines.append("%-10s %6s %6s %9s %9s %9s %9s" % ["cat", "n", "bad", "d0-min", "d0-p50",
		"d0-max", "dg-p50"])
	var cats := cat_ground.keys()
	cats.sort()
	for c in cats:
		var r: Dictionary = cat_ground[c]
		var ds: Array = cat_dg.get(c, [])
		if ds.is_empty():
			continue
		ds.sort()
		var gds: Array = []
		for k2 in by_key:
			if String((by_key[k2] as Dictionary).get("cat", "")) == c:
				gds.append_array(by_key[k2]["dg"])
		gds.sort()
		lines.append("%-10s %6d %6d %9.3f %9.3f %9.3f %9.3f" % [c, int(r["n"]), int(r["bad"]),
			ds[0], _pct(ds, 0.50), ds[ds.size() - 1], _pct(gds, 0.50)])
	lines.append("")
	lines.append("## 逐资产（d0 轴心 / dg 包围盒底 / w 水面）")
	lines.append("%-22s %6s %8s %8s %8s %8s %8s" % ["key", "n", "d0-min", "d0-p50", "d0-max",
		"dg-p50", "w-p50"])
	var keys := by_key.keys()
	keys.sort()
	for k in keys:
		var rec2: Dictionary = by_key[k]
		var d0: Array = rec2["d0"]
		d0.sort()
		var dg: Array = rec2["dg"]
		dg.sort()
		var dw: Array = rec2["dw"]
		dw.sort()
		lines.append("%-22s %6d %8.3f %8.3f %8.3f %8.3f %8.3f" % [k, d0.size(),
			d0[0], _pct(d0, 0.50), d0[d0.size() - 1], _pct(dg, 0.50), _pct(dw, 0.50)])
	lines.append("")

	# 树石重叠（严重穿插：中心距 < 0.55*(r1+r2)）
	var cands: Array = []
	for e in entries:
		if e["cat"] == "tree" or e["cat"] == "rock":
			var p2: Vector3 = e["p"]
			if Vector2(p2.x - SPAWN.x, p2.z - SPAWN.y).length() <= _radius:
				cands.append(e)
	var grid := {}
	for e in cands:
		var p3: Vector3 = e["p"]
		var ck := Vector2i(int(floor(p3.x / 12.0)), int(floor(p3.z / 12.0)))
		if not grid.has(ck):
			grid[ck] = []
		(grid[ck] as Array).append(e)
	var pairs: Array = []
	for e in cands:
		var p4: Vector3 = e["p"]
		var c0 := Vector2i(int(floor(p4.x / 12.0)), int(floor(p4.z / 12.0)))
		for ox in range(-1, 2):
			for oz in range(-1, 2):
				var ck2 := Vector2i(c0.x + ox, c0.y + oz)
				for o in grid.get(ck2, []):
					if o == e:
						continue
					var q: Vector3 = o["p"]
					if q.y < p4.y or (q.y == p4.y and String(o["key"]) < String(e["key"])):
						continue
					var dist := Vector2(q.x - p4.x, q.z - p4.z).length()
					var rr := float(e["r"]) + float(o["r"])
					# 同一 XZ 的上下叠层（崖壁错缝）不算穿插
					if dist < 0.30:
						continue
					if rr > 0.01 and dist < 0.55 * rr:
						pairs.append({"a": e, "b": o, "d": dist, "rr": rr})
	pairs.sort_custom(func(a, b): return a["d"] / a["rr"] < b["d"] / b["rr"])
	lines.append("## 树石严重重叠  n=%d（判据 center<0.55*(r1+r2)）" % pairs.size())
	for i in range(mini(30, pairs.size())):
		var pr: Dictionary = pairs[i]
		var a: Dictionary = pr["a"]
		var b: Dictionary = pr["b"]
		var pa: Vector3 = a["p"]
		var pb: Vector3 = b["p"]
		lines.append("  %-18s (%.1f,%.1f) r=%.2f  <->  %-18s (%.1f,%.1f) r=%.2f  d=%.2f" % [
			a["key"], pa.x, pa.z, a["r"], b["key"], pb.x, pb.z, b["r"], pr["d"]])
	lines.append("")

	lines.append("## 悬空 top（轴心高出地面 >0.30 m）")
	floaters.sort_custom(func(a, b): return a["d0"] > b["d0"])
	for i in range(mini(25, floaters.size())):
		var f: Dictionary = floaters[i]
		var pf: Vector3 = f["p"]
		lines.append("  %-18s (%.1f,%.1f) d0=%.2f dg=%.2f r=%.2f" % [
			f["key"], pf.x, pf.z, f["d0"], f["dg"], f["r"]])
	lines.append("")
	lines.append("## 过埋 top（轴心低于地面 >0.60 m）")
	sunk.sort_custom(func(a, b): return a["d0"] < b["d0"])
	for i in range(mini(25, sunk.size())):
		var sk: Dictionary = sunk[i]
		var ps: Vector3 = sk["p"]
		lines.append("  %-18s (%.1f,%.1f) d0=%.2f dg=%.2f r=%.2f" % [
			sk["key"], ps.x, ps.z, sk["d0"], sk["dg"], sk["r"]])
	lines.append("")

	lines.append("## collect 诊断 visit=%d mm=%d mm_dump=%d single=%d" % [
		int(_dbg["visit"]), int(_dbg["mm"]), int(_dbg["mm_dump"]), int(_dbg["single"])])
	var bk2 := _dbg["bkeys"] as Dictionary
	var bkk := bk2.keys()
	bkk.sort()
	lines.append("## 批量实例计数（位置在 headless 不可读，仅计数）")
	for k5 in bkk:
		lines.append("  %-22s %d" % [k5, int(bk2[k5])])
	var sk := _dbg["skip"] as Dictionary
	var skk := sk.keys()
	skk.sort()
	for k4 in skk:
		if int(sk[k4]) >= 5:
			lines.append("    name=%-24s n=%d" % [k4, int(sk[k4])])
	lines.append("")
	lines.append("## 生成期状态")
	lines.append("  _tree_pts=%d _rock_pts=%d _item_pts=%d _fungus_pts=%d _shrub_pts=%d" % [
		_arr_size(scene, "_tree_pts"), _arr_size(scene, "_rock_pts"),
		_arr_size(scene, "_item_pts"), _arr_size(scene, "_fungus_pts"),
		_arr_size(scene, "_shrub_pts")])
	var missing = scene.get("_missing")
	lines.append("  _missing=%s" % str(missing))
	lines.append("")

	# 距出生点距离分布
	lines.append("## 距出生点分布")
	var dmax := {}
	for e in entries:
		var p5: Vector3 = e["p"]
		var dd := Vector2(p5.x - SPAWN.x, p5.z - SPAWN.y).length()
		var cur := float(dmax.get(e["cat"], 0.0))
		if dd > cur:
			dmax[e["cat"]] = dd
	var ck3 := dmax.keys()
	ck3.sort()
	for c in ck3:
		lines.append("  %-10s max_r=%.1f" % [c, dmax[c]])

	var f := FileAccess.open(_out, FileAccess.WRITE)
	f.store_string("\n".join(lines) + "\n")
	f.close()
	print("PLACE_AUDIT entries=%d -> %s" % [entries.size(), _out])


func _arr_size(scene: Node, prop: String) -> int:
	var a = scene.get(prop)
	return 0 if a == null else (a as Array).size()


func _pct(a: Array, p: float) -> float:
	if a.is_empty():
		return 0.0
	return float(a[clampi(int(p * float(a.size() - 1)), 0, a.size() - 1)])
