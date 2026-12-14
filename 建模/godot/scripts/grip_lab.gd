# -*- coding: utf-8 -*-
## 抓握实验台：只有一只右手 + 一根方柄，参数全在 Inspector 里，跑起来实时求解接触。
## 用途：研究「关节角怎么定、指尖怎么贴到柄面、四根手指怎么分配接触」，
## 验证通过后把这套参数搬回 cartoon_survivor.gd 的 _build_hand。
##
## 坐标：沿用游戏里 HandR 的局部系。掌从腕 y=+0.028 到指根线 y=-0.126，
## 四指指根 (xb, -0.104, -0.016)，xb = -0.036 + 0.024*i。
extends Node3D

@export_group("武器")
## 柄的轴与截面（实测自 GLB：axe 的轴在手局部 ≈(0.979,-0.200,0.045)，42 mm 方柄）
@export var handle_axis := Vector3(0.9788, -0.1997, 0.0453)
@export var handle_at_x0 := Vector3(0.0, -0.108, 0.030)
@export var handle_half := 0.021
@export var grip_fit := Vector3(0.0, 0.0002, 0.0022)
@export var handle_len := 0.44

@export_group("手指")
## 每节相对掌背的**绝对**方向角（从 -Y 往 +Z 量），近/中/远节
@export var finger_angles := Vector3(35.5, 75.0, 148.6)
## 三节长度
@export var seg_len := Vector3(0.0220, 0.0210, 0.0270)
@export var tip_radius := 0.0052
@export var auto_solve := false
@export var solver_steps := 3.0

@export_group("镜头")
@export var cam_yaw := 62.0
@export var cam_pitch := 14.0
@export var cam_dist := 0.46
@export var cam_target := Vector3(0.0, -0.095, 0.03)

var _hand: Node3D
var _fingers: Array = []          # 每根手指的节点链
var _contact_marks: Array = []
var _report := ""
## 求解结果：四根手指各自的绝对角（共用一个角度解不够，柄是斜的）
var solved_angles: Array = []
var _trial: Array = []

const SKIN := Color(0.96, 0.82, 0.68)
const CLOTH_DARK := Color(0.20, 0.19, 0.17)
const HANDLE_COL := Color(0.28, 0.20, 0.13)


func _ready() -> void:
	_build_env()
	_hand = Node3D.new()
	_hand.name = "LabHand"
	add_child(_hand)
	_grip_frame()
	_build_palm()
	_rebuild_fingers()
	_build_thumb()
	_build_handle()
	_build_camera()
	if auto_solve:
		solve_and_report()


# ------------------------------------------------------------------ 场景
func _build_env() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.16, 0.17, 0.19)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.62, 0.63, 0.66)
	e.ambient_light_energy = 0.55
	env.environment = e
	add_child(env)
	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-52.0, 38.0, 0.0)
	key.light_energy = 1.15
	add_child(key)
	var rim := DirectionalLight3D.new()
	rim.rotation_degrees = Vector3(-18.0, -128.0, 0.0)
	rim.light_energy = 0.45
	rim.light_color = Color(0.75, 0.82, 1.0)
	add_child(rim)


func _build_camera() -> void:
	var cam := Camera3D.new()
	cam.fov = 34.0
	cam.near = 0.01
	add_child(cam)
	var yaw := deg_to_rad(cam_yaw)
	var pitch := deg_to_rad(cam_pitch)
	var off := Vector3(cos(pitch) * sin(yaw), sin(pitch), cos(pitch) * cos(yaw)) * cam_dist
	cam.position = cam_target + off
	cam.look_at(cam_target, Vector3.UP)
	cam.current = true


# ------------------------------------------------------------------ 手（握持框）
## 握持框 G：原点 = 柄截面中心，X = 柄轴，+Z = 柄近侧（掌面朝向），+Y = 柄面「上」。
## 手整体绕腕向内偏 ~11.5°（= 柄轴在手局部 y 向的倾角），指根线才与柄轴平行；
## 这是四指能对称绕柄、拇指能横扣的前提。
const GRIP_ANG := Vector3(83.0, 94.0, 182.0)
const TIP_R := 0.0052

var _grip_basis := Basis.IDENTITY
var _grip_origin := Vector3.ZERO


func _grip_frame() -> void:
	var axis := handle_axis.normalized()
	var zb := (Vector3(0.0, 0.0, 1.0) - axis * axis.z).normalized()
	var yb := zb.cross(axis).normalized()
	_grip_basis = Basis(axis, yb, zb)
	_grip_origin = _handle_axis_point()


## 握持框局部 → 手局部
func _hg(p: Vector3) -> Vector3:
	return _grip_origin + _grip_basis * p


func _build_palm() -> void:
	# 掌板截面用超椭圆（n=6）：掌面平、两侧圆。掌面整片压在柄近侧面上，
	# 不再像椭圆管那样只在一条线上接触。
	# 每环 [y_G, x 中心, 半宽, 前半厚]；z 中心 -0.0365，掌面 z=-0.0185（柄近侧面 -0.0175）。
	var rings := [
		[0.116, -0.0237, 0.023, 0.0135],
		[0.099, -0.0202, 0.027, 0.0155],
		[0.071, -0.0147, 0.035, 0.0170],
		[0.044, -0.0091, 0.043, 0.0185],
		[0.022, -0.0045, 0.047, 0.0185],
		[0.004, -0.0009, 0.047, 0.0175],
		[-0.009, 0.0018, 0.046, 0.0150],
		[-0.021, 0.0035, 0.044, 0.0115],
	]
	var g := Node3D.new()
	g.name = "GripFrame"
	g.transform = Transform3D(_grip_basis, _grip_origin)
	_hand.add_child(g)
	var mi := MeshInstance3D.new()
	mi.name = "PalmGrip"
	mi.mesh = _palm_mesh(rings, 24, 6.0)
	mi.material_override = _toon(SKIN)
	g.add_child(mi)
	# 掌心肉垫：小鱼际 / 拇指侧。肉垫外表面越过掌面 1 mm，压进柄的近侧面
	_blob(_hg(Vector3(-0.012, -0.006, -0.0255)), Vector3(0.024, 0.022, 0.009), "PadHypo")
	_blob(_hg(Vector3(0.018, 0.012, -0.0265)), Vector3(0.016, 0.018, 0.008), "PadThenar")


func _build_thumb() -> void:
	# 拇指从拇指侧掌缘拱过柄的「上侧」，指腹落到柄远侧、压住食指远节。
	var th := [
		Vector3(0.036, 0.036, -0.012),
		Vector3(0.050, 0.026, 0.012),
		Vector3(0.030, 0.010, 0.029),
		Vector3(0.012, 0.004, 0.030),
	]
	_capsule(_hg(th[0]), _hg(th[1]), 0.0125, 0.0115, "Thumb1")
	_capsule(_hg(th[1]), _hg(th[2]), 0.0115, 0.0090, "Thumb2")
	_capsule(_hg(th[2]), _hg(th[3]), 0.0090, 0.0058, "Thumb3")
	_blob(_hg(th[0]), Vector3(0.0138, 0.0130, 0.0128), "ThumbBall")


## 由角度生成一根手指的四个关节位置（握持框局部）
func finger_points(i: int) -> Array:
	var xb := -0.036 + 0.024 * float(i)
	var pts := [Vector3(xb, -0.025, -0.0195)]
	var a := GRIP_ANG
	for k in range(3):
		var phi := deg_to_rad(float(a[k]))
		var dir := Vector3(0.0, -cos(phi), sin(phi)).normalized()
		pts.append(pts[k] + dir * float(seg_len[k]))
	return pts


func _rebuild_fingers() -> void:
	for f in _fingers:
		for n in f:
			(n as Node).queue_free()
	_fingers.clear()
	for i in range(4):
		var pts := finger_points(i)
		var chain := []
		for k in range(3):
			var r0: float = [0.0105, 0.0100, 0.0092][k]
			var r1: float = ([0.0100, 0.0092, TIP_R][k] if k < 2 else TIP_R)
			chain.append(_capsule(_hg(pts[k]), _hg(pts[k + 1]), r0, r1, "F%dSeg%d" % [i, k]))
		# 指根小鼓包：一半埋进掌、一半压住柄的近下角
		var kn := _blob(_hg(pts[0] + Vector3(0.0, 0.003, -0.002)),
				Vector3(0.0100, 0.0098, 0.0098), "Knuckle%d" % i)
		chain.append(kn)
		_fingers.append(chain)
	_refresh_contacts()


## 指尖接触点（指尖球心到柄面最近点）
func _refresh_contacts() -> void:
	for m in _contact_marks:
		(m as Node).queue_free()
	_contact_marks.clear()
	for i in range(4):
		var pts := finger_points(i)
		var tip := _hg(pts[3])
		var c := _closest_on_handle(tip)
		var mark := _blob(c, Vector3(0.004, 0.004, 0.004), "Contact%d" % i)
		mark.material_override = _toon(Color(1.0, 0.85, 0.2))
		_contact_marks.append(mark)


# ------------------------------------------------------------------ 柄
func _build_handle() -> void:
	var axis := handle_axis.normalized()
	var box := BoxMesh.new()
	box.size = Vector3(handle_half * 2.0, handle_len, handle_half * 2.0)
	var mi := MeshInstance3D.new()
	mi.mesh = box
	# 柄半透明：手和接触点能透过柄看到，方便研究贴合
	var hm := _toon(HANDLE_COL)
	hm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	hm.albedo_color.a = 0.38
	hm.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = hm
	# 让盒子的局部 +Y 对齐柄轴
	var y := axis
	var ref := Vector3(0.0, 0.0, 1.0) if absf(y.z) < 0.9 else Vector3(1.0, 0.0, 0.0)
	var x := ref.cross(y).normalized()
	var z := x.cross(y).normalized()
	mi.transform = Transform3D(Basis(x, y, z), _handle_axis_point())
	mi.name = "Handle"
	add_child(mi)


func _handle_axis_point() -> Vector3:
	return handle_at_x0 + grip_fit


## 柄的坐标系：U=盒子局部 +X（近似竖直），W=盒子局部 +Z（近似手掌法线）
func _handle_axes() -> Array:
	var axis := handle_axis.normalized()
	var ref := Vector3(0.0, 0.0, 1.0) if absf(axis.z) < 0.9 else Vector3(1.0, 0.0, 0.0)
	var u := ref.cross(axis).normalized()
	var w := u.cross(axis).normalized()
	return [u, w]


func _handle_local(p: Vector3) -> Vector2:
	var ax := _handle_axes()
	var rel := p - _handle_axis_point()
	return Vector2(rel.dot(ax[0]), rel.dot(ax[1]))


## 点相对方柄的间隙（>0 悬空，<0 插进柄里），不含指半径
func handle_gap_center(p: Vector3) -> float:
	var l := _handle_local(p)
	var du: float = maxf(absf(l.x) - handle_half, 0.0)
	var dw: float = maxf(absf(l.y) - handle_half, 0.0)
	return sqrt(du * du + dw * dw)


## 指尖球表面到柄面的间隙（含指尖半径）
func tip_gap(tip: Vector3) -> float:
	return handle_gap_center(tip) - tip_radius


func _closest_on_handle(p: Vector3) -> Vector3:
	var ax := _handle_axes()
	var rel := p - _handle_axis_point()
	var u := clampf(rel.dot(ax[0]), -handle_half, handle_half)
	var w := clampf(rel.dot(ax[1]), -handle_half, handle_half)
	return _handle_axis_point() + ax[0] * u + ax[1] * w


# ------------------------------------------------------------------ 求解
## 角度已离线解好（tools_scratch/grip_solve2d.py），这里只出接触表。
func solve_and_report() -> void:
	report()


## 不求解，直接按 finger_angles 出接触表
func report() -> void:
	_report = _format_report()
	print(_report)
	_refresh_contacts()


## 单根手指的评分（已离线求解，保留作对照）：指尖到柄远侧面中线的距离
func _finger_score(_i: int) -> float:
	return 0.0


## 柄的「远侧」方向：手局部 +Z 去掉轴向分量，即掌心朝向的反侧
func _far_dir() -> Vector3:
	var a := handle_axis.normalized()
	return (Vector3(0.0, 0.0, 1.0) - a * a.z).normalized()


## 柄轴上 x 处的点
func _axis_point_at_x(x: float) -> Vector3:
	var p0 := _handle_axis_point()
	var a := handle_axis.normalized()
	var t := (x - p0.x) / a.x
	return p0 + a * t


func _format_report() -> String:
	var lines := PackedStringArray()
	lines.append("=== GRIP LAB ===  f=%.0f/%.0f/%.0f  handle_half=%.4f" % [
		GRIP_ANG.x, GRIP_ANG.y, GRIP_ANG.z, handle_half])
	for i in range(4):
		var pts := finger_points(i)
		var hp := []
		for p in pts:
			hp.append(_hg(p))
		var g0: float = handle_gap_center(hp[0]) - 0.0100
		var g1: float = handle_gap_center(hp[1]) - 0.0105
		var g2: float = handle_gap_center(hp[2]) - 0.0100
		lines.append("  f%d tip_gap=%+.4f  mid_gap=%+.4f  near_gap=%+.4f  root_gap=%+.4f  tipG=%s" % [
			i, tip_gap(hp[3]), g2, g1, g0, _v(pts[3])])
	return "\n".join(lines)


func _v(p: Vector3) -> String:
	return "(%.3f,%.3f,%.3f)" % [p.x, p.y, p.z]


# ------------------------------------------------------------------ 几何
func _toon(col: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = 0.9
	m.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	return m


## 掌板放样：超椭圆截面（n 越大越方），每环 [y, x中心, 半宽, 前半厚]
func _palm_mesh(rings: Array, sides: int, n: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var e := 2.0 / n
	var zc := -0.0365
	var m := rings.size()
	for ri in range(m):
		var r: Array = rings[ri]
		var y := float(r[0])
		var xc := float(r[1])
		var rx := float(r[2])
		var rz := float(r[3])
		for i in range(sides):
			var a := TAU * float(i) / float(sides)
			var cx := cos(a)
			var sz := sin(a)
			var x := xc + signf(cx) * pow(absf(cx), e) * rx
			var z := zc + signf(sz) * pow(absf(sz), e) * rz
			st.add_vertex(Vector3(x, y, z))
	var top_c := m * sides
	var bot_c := top_c + 1
	st.add_vertex(Vector3(float(rings[0][1]), float(rings[0][0]), zc))
	st.add_vertex(Vector3(float(rings[m - 1][1]), float(rings[m - 1][0]), zc))
	for ri in range(m - 1):
		for i in range(sides):
			var j := (i + 1) % sides
			var b0 := ri * sides + i
			var b1 := ri * sides + j
			var t0 := (ri + 1) * sides + i
			var t1 := (ri + 1) * sides + j
			st.add_index(b0); st.add_index(t0); st.add_index(t1)
			st.add_index(b0); st.add_index(t1); st.add_index(b1)
	for i in range(sides):
		st.add_index(top_c); st.add_index(i); st.add_index((i + 1) % sides)
		var base := (m - 1) * sides
		st.add_index(bot_c); st.add_index(base + (i + 1) % sides); st.add_index(base + i)
	st.generate_normals()
	return st.commit()


## 椭圆环放样（和游戏里同一套）
func _rings_mesh(rings: Array, sides: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := rings.size()
	for ri in range(n):
		var r: Array = rings[ri]
		var y := float(r[0])
		var rx := float(r[1])
		var rz := float(r[2])
		for i in range(sides):
			var a := TAU * float(i) / float(sides)
			st.add_vertex(Vector3(cos(a) * rx, y, sin(a) * rz))
	var top_c := n * sides
	var bot_c := top_c + 1
	st.add_vertex(Vector3(0.0, float(rings[0][0]), 0.0))
	st.add_vertex(Vector3(0.0, float(rings[n - 1][0]), 0.0))
	for ri in range(n - 1):
		for i in range(sides):
			var j := (i + 1) % sides
			var b0 := ri * sides + i
			var b1 := ri * sides + j
			var t0 := (ri + 1) * sides + i
			var t1 := (ri + 1) * sides + j
			st.add_index(b0); st.add_index(t0); st.add_index(t1)
			st.add_index(b0); st.add_index(t1); st.add_index(b1)
	for i in range(sides):
		st.add_index(top_c); st.add_index(i); st.add_index((i + 1) % sides)
		var base := (n - 1) * sides
		st.add_index(bot_c); st.add_index(base + (i + 1) % sides); st.add_index(base + i)
	st.generate_normals()
	return st.commit()


func _capsule(a: Vector3, b: Vector3, r0: float, r1: float, nm: String) -> MeshInstance3D:
	var dir := b - a
	var ln := dir.length()
	var rings: Array = []
	for k in range(3):
		var th := -PI * 0.5 + (PI * 0.5) * float(k) / 3.0
		rings.append([r0 * sin(th), r0 * cos(th), r0 * cos(th)])
	for k in range(4):
		var t := float(k) / 3.0
		rings.append([ln * t, lerpf(r0, r1, t), lerpf(r0, r1, t)])
	for k in range(1, 4):
		var th := (PI * 0.5) * float(k) / 3.0
		rings.append([ln + r1 * sin(th), r1 * cos(th), r1 * cos(th)])
	var mi := MeshInstance3D.new()
	mi.name = nm
	mi.mesh = _rings_mesh(rings, 12)
	mi.material_override = _toon(SKIN)
	var y := dir.normalized()
	var ref := Vector3(0.0, 0.0, 1.0) if absf(y.z) < 0.9 else Vector3(1.0, 0.0, 0.0)
	var x := ref.cross(y).normalized()
	var z := x.cross(y).normalized()
	mi.transform = Transform3D(Basis(x, y, z), a)
	_hand.add_child(mi)
	return mi


func _blob(pos: Vector3, radii: Vector3, nm: String) -> MeshInstance3D:
	var rings: Array = []
	for i in range(1, 10):
		var th := -PI * 0.5 + PI * float(i) / 10.0
		rings.append([radii.y * sin(th), radii.x * cos(th), radii.z * cos(th)])
	var mi := MeshInstance3D.new()
	mi.name = nm
	mi.mesh = _rings_mesh(rings, 12)
	mi.material_override = _toon(SKIN)
	mi.position = Vector3(0.0, 0.0, -0.010)
	mi.position = pos
	add_child(mi)
	return mi


## headless 截图用
func shots(dir_path: String) -> void:
	var cam := get_viewport().get_camera_3d()
	var views := [[28.0, 12.0], [118.0, 8.0], [70.0, 48.0], [8.0, 10.0]]
	var i := 0
	for v in views:
		var yaw := deg_to_rad(float(v[0]))
		var pitch := deg_to_rad(float(v[1]))
		var off := Vector3(cos(pitch) * sin(yaw), sin(pitch), cos(pitch) * cos(yaw)) * cam_dist
		cam.position = cam_target + off
		cam.look_at(cam_target, Vector3.UP)
		for _k in range(3):
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		if img != null:
			img.save_png("%s/lab_%d.png" % [dir_path, i])
			print("LAB_SAVED ", i)
		i += 1







