# -*- coding: utf-8 -*-
## 角色 / 生物专用描边 —— 反壳（inverted hull），只挂在角色根节点上。
##
## 为什么不是改全屏 pass：
##   scripts/outline_pass.gd 是全视口一条 Roberts 深度梯度，没有 per-object 掩码。
##   世界档 0.90 px 在实机只有约 1 px，角色几乎看不出线；整体加粗会把石头/树/
##   地面颗粒一起加粗。这里改成「每件角色复制一层壳」：
##     * 壳 = 原网格顶点 + 邻面法线的最小二乘斜接方向（未归一化）；
##     * shader 里按屏幕像素定宽外推 → 近处不糊、15 m 外仍是连续黑线；
##     * cull_front + 不写深度 + 不投影 → 只加一圈线，不改角色受光/阴影。
##
## 用法：把本节点挂在角色实例（GLB 根）下面即可，_ready 自动找同级的 MeshInstance3D。
## 世界设置里不要给角色加第二份全屏 pass —— 那条会连世界一起变。
##
## 代价：每个角色多一份 draw call 与一倍的三角（GPU 侧，不进资产三角预算）。
##   402~474 tri 的角色 → 约 950~950 tri 的壳，量级可忽略。
extends Node3D

const SHELL_NAME := "CharOutlineShell"
const SHADER := preload("res://shaders/char_outline_shell.gdshader")
const Preset := preload("res://scripts/outline_preset.gd")

## 0 = 用 OutlinePreset.CHARACTER；>0 时覆盖（A/B 用）。
@export var width_px: float = 0.0
@export var enabled: bool = true
## 调试：壳全画不丢弃不外推（查壳几何/蒙皮完整性）
@export var debug_full: bool = false
## 绕序是否要翻。生物 GLB（build_char_mc.py 生成）与玩家 GLB 的绕序约定相反：
## 生物不翻的话，`cull_front` 保留下来的正好是朝向镜头那一侧的三角形，
## 壳外推两个像素后整片盖在身体前面 —— 整只动物变成一层墨色剪影（"透明空壳"）。
## 玩家 GLB 保持 false，生物在 creature.gd 挂载时置 true。
@export var flip_winding: bool = false

var _mat: ShaderMaterial
var _shells: Array = []
var _built := false


func _ready() -> void:
	rebuild()


func rebuild() -> void:
	_clear()
	var p: Dictionary = Preset.character_preset()
	var c: Color = p["ink"]
	_mat = ShaderMaterial.new()
	_mat.shader = SHADER
	_mat.set_shader_parameter("width_px", float(p["px"]) if width_px <= 0.0 else width_px)
	# 墨色是 sRGB 写法的颜色，但着色器里的 vec3 uniform 没有 source_color 标记，
	# 引擎按**线性**值处理 —— 直接塞 0.085 会在屏幕上变成中灰（sRGB 0.32），
	# 真实场景里整圈描边读成「浅色光晕」。这里显式转成线性再喂进去。
	var cl: Color = c.srgb_to_linear()
	_mat.set_shader_parameter("ink", Vector3(cl.r, cl.g, cl.b))
	_mat.set_shader_parameter("max_dist", float(p["max_dist"]))
	_mat.set_shader_parameter("debug_full", 1.0 if debug_full else 0.0)
	# 手绘墨线：线宽抖动 + 下缘加重（缺省 0 = 匀线）
	_mat.set_shader_parameter("wobble", float(p.get("wobble", 0.0)))
	_mat.set_shader_parameter("under_bias", float(p.get("under_bias", 0.0)))

	var host := get_parent()
	if host == null:
		return
	var meshes: Array = []
	if host is MeshInstance3D:
		meshes.append(host)
	_collect(host, meshes)
	for mi in meshes:
		var src: Mesh = (mi as MeshInstance3D).mesh
		if src == null:
			continue
		# 生物可视网格的绕序被 creature._submesh 修正过（与 GLB 原始相反），
		# 直接建壳会剔错面。_submesh 存了一份原始绕序副本在 meta 里，
		# 壳用它建 —— 与玩家 GLB 完全同一条已验证路径。
		if src.has_meta(&"outline_src"):
			var alt = src.get_meta(&"outline_src")
			if alt is Mesh:
				src = alt
		# 蒙皮网格（GLB 骨骼角色）：壳必须带同样的 BONES/WEIGHTS 并挂进同一副
		# 骨架，否则动画一动壳留在绑定姿势，整圈描边穿帮。壳与网格同父（骨架内），
		# 复用 skin 资源与 skeleton NodePath。
		var skin_res: Skin = (mi as MeshInstance3D).get("skin")
		var sk_path: NodePath = (mi as MeshInstance3D).get("skeleton")
		var skinned: bool = skin_res != null and not sk_path.is_empty()
		# 蒙皮壳的偏移在 CPU 建壳时直接烘进顶点（v + 面法线×世界宽度）。
		# 世界宽度按「≈2.2 mm/px @ 4 m 相机」折算，再除以网格的全局缩放
		# （Q 的骨架链带 ×100 节点缩放，顶点偏移必须换算到网格局部单位）
		var px: float = float(p["px"]) if width_px <= 0.0 else width_px
		var w_world: float = px * 0.0022
		var bs: Vector3 = (mi as MeshInstance3D).global_transform.basis.get_scale()
		var savg: float = (absf(bs.x) + absf(bs.y) + absf(bs.z)) / 3.0
		var offset_local: float = w_world / maxf(savg, 0.001)
		# 静态薄壁件（护甲靴这类 9 mm 壳）也要走平顶路径：斜接外推在密集小曲率上
		# 会解出超大偏移，壳直接糊住本体。带 outline_flat 标记即按平顶烘偏移。
		var flat: bool = skinned or (mi as Node).has_meta(&"outline_flat")
		var shell := MeshInstance3D.new()
		shell.name = SHELL_NAME
		shell.mesh = _build_shell(src, skinned, offset_local, flat)
		if flat and not skinned:
			# 平顶路径不能用共享材质的斜接分支，得走导数判定
			var fm: ShaderMaterial = _mat.duplicate()
			fm.set_shader_parameter("use_normal_back", 2.0)
			shell.material_override = fm
		else:
			shell.material_override = _mat
		shell.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		shell.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		# 顶点被外推几 cm，AABB 不收进去会被视锥边缘误剔除
		shell.extra_cull_margin = 0.6
		shell.visible = enabled
		if skinned:
			shell.skeleton = sk_path
			shell.skin = skin_res
			# 蒙皮壳 mode 2：片元里用屏幕空间导数求真实面法线判背面
			# （Godot 4.7 实测 shader 里的 NORMAL 未随骨骼变换，mode 1 会整片误判）
			_mat.set_shader_parameter("use_normal_back", 2.0)
			(mi.get_parent() as Node).add_child(shell)
		else:
			(mi as Node).add_child(shell)
		_shells.append(shell)
	_built = true


func set_enabled(on: bool) -> void:
	enabled = on
	for s in _shells:
		if is_instance_valid(s):
			s.visible = on


func set_width_px(w: float) -> void:
	width_px = w
	if _mat != null:
		_mat.set_shader_parameter("width_px", w)


## 夜间压低墨色（day_night 的 night 0..1 → 1.0..0.30）：
## 反壳是固定墨色，角色一入夜表面变暗，描边会比主体亮、读成发光轮廓。
func set_ink_scale(v: float) -> void:
	if _mat != null:
		_mat.set_shader_parameter("ink_scale", clampf(v, 0.0, 1.0))


func _clear() -> void:
	for s in _shells:
		if is_instance_valid(s):
			var p: Node = s.get_parent()
			if p != null:
				p.remove_child(s)
			s.queue_free()
	_shells.clear()


func _collect(n: Node, out: Array) -> void:
	for c in n.get_children():
		if c is MeshInstance3D and c.name != SHELL_NAME and not c.has_meta(&"no_outline"):
			out.append(c)
		_collect(c, out)


## 复制一层壳：静态路径顶点法线换成斜接方向（运行时外推）；
## 蒙皮平顶路径把外推量直接烘进顶点（offset_local，面法线方向），跟随骨骼旋转。
func _build_shell(src: Mesh, skinned: bool, offset_local: float, flat := false) -> ArrayMesh:
	var out := ArrayMesh.new()
	for si in src.get_surface_count():
		var arr: Array = src.surface_get_arrays(si)
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		if verts.is_empty():
			continue
		var idx := PackedInt32Array()
		var raw = arr[Mesh.ARRAY_INDEX]
		if raw != null and raw.size() > 0:
			idx = raw
		else:
			idx.resize(verts.size())
			for i in verts.size():
				idx[i] = i
		# 蒙皮网格走「逐三角形平顶」路径：Q 这类共享顶点平滑法线网格在焊接点上
		# 法线互相矛盾，_miter() 的无约束最小二乘会解出垃圾方向（3× 封顶也压不住，
		# 实测壳长出巨型碎片盖住全身）。平顶路径 = 每个三角形复制自己的 3 个顶点、
		# 外推方向 = 面法线、长度恒 1（经典低模反壳），蒙皮权重逐顶点照抄，
		# 壳挂同一副骨架随动画走。与焊接路径的符号约定一致：NORMAL = 原始面法线，
		# CUSTOM0.gba = 整体朝向校正后的面法线。
		if flat:
			var bones: PackedInt32Array = arr[Mesh.ARRAY_BONES] if skinned else PackedInt32Array()
			var weights: PackedFloat32Array = arr[Mesh.ARRAY_WEIGHTS] if skinned else PackedFloat32Array()
			var mnp := Vector3(1e20, 1e20, 1e20)
			var mxp := Vector3(-1e20, -1e20, -1e20)
			for v in verts:
				mnp = Vector3(minf(mnp.x, v.x), minf(mnp.y, v.y), minf(mnp.z, v.z))
				mxp = Vector3(maxf(mxp.x, v.x), maxf(mxp.y, v.y), maxf(mxp.z, v.z))
			var mesh_c := (mnp + mxp) * 0.5
			var vote := 0.0
			var t0 := 0
			while t0 + 2 < idx.size():
				var va := verts[idx[t0]]
				var vb := verts[idx[t0 + 1]]
				var vc := verts[idx[t0 + 2]]
				var gn := (vb - va).cross(vc - va)
				var cen := (va + vb + vc) / 3.0
				if gn.length_squared() > 1e-14 and cen.distance_squared_to(mesh_c) > 1e-10:
					vote += signf(gn.normalized().dot((cen - mesh_c).normalized()))
				t0 += 3
			var nsign := -1.0 if vote < 0.0 else 1.0
			var o_v := PackedVector3Array()
			var o_n := PackedVector3Array()
			var o_c := PackedFloat32Array()
			var o_b := PackedInt32Array()
			var o_w := PackedFloat32Array()
			var o_i := PackedInt32Array()
			var vi := 0
			var t1 := 0
			while t1 + 2 < idx.size():
				var fa := verts[idx[t1]]
				var fb := verts[idx[t1 + 1]]
				var fc := verts[idx[t1 + 2]]
				var fn := (fb - fa).cross(fc - fa)
				if fn.length_squared() < 1e-14:
					fn = Vector3.UP
				else:
					fn = fn.normalized()
				var fns := fn * nsign
				for k in 3:
					var sv: int = idx[t1 + k]
					# 偏移在 CPU 烘进顶点（shader 不做运行时外推——蒙皮空间换算不可靠）；
					# NORMAL/CUSTOM0 用外向校正后的面法线：Q 类 GLB 绕序法线可能整体朝内
					o_v.append(verts[sv] + fns * offset_local)
					o_n.append(fns)
					o_c.append_array(PackedFloat32Array([1.0, fns.x, fns.y, fns.z]))
					if skinned:
						for b in 4:
							o_b.append(bones[sv * 4 + b])
							o_w.append(weights[sv * 4 + b])
					o_i.append(vi)
					vi += 1
				t1 += 3
			var oarr0 := []
			oarr0.resize(Mesh.ARRAY_MAX)
			oarr0[Mesh.ARRAY_VERTEX] = o_v
			oarr0[Mesh.ARRAY_NORMAL] = o_n
			oarr0[Mesh.ARRAY_CUSTOM0] = o_c
			var fmt0 := (Mesh.ARRAY_FORMAT_CUSTOM0
					| (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT))
			if skinned:
				oarr0[Mesh.ARRAY_BONES] = o_b
				oarr0[Mesh.ARRAY_WEIGHTS] = o_w
				fmt0 = fmt0 | Mesh.ARRAY_FORMAT_BONES | Mesh.ARRAY_FORMAT_WEIGHTS
			out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, oarr0, [], {}, fmt0)
			continue
		# 面法线 = 绕序叉积。GLB 原始绕序下盒体叉积朝内、plate 朝外，
		# 这正是玩家描边已验证的输入；cull_front 在该绕序下恰好只画背半壳。
		# 生物壳的几何源是 _submesh 存的原始绕序副本（meta outline_src），
		# 与玩家同源，不需要任何逐面校正。
		# 按位置焊接：同一位置的所有面法线归到一组（平直着色的顶点是拆开的）
		var faces := {}
		var tri := 0
		while tri + 2 < idx.size():
			var a := verts[idx[tri]]
			var b := verts[idx[tri + 1]]
			var c2 := verts[idx[tri + 2]]
			var n := (b - a).cross(c2 - a)
			if n.length_squared() > 1e-14:
				n = n.normalized()
				for vi in [idx[tri], idx[tri + 1], idx[tri + 2]]:
					var k: Vector3 = verts[vi].snapped(Vector3(0.0005, 0.0005, 0.0005))
					if not faces.has(k):
						faces[k] = []
					var lst: Array = faces[k]
					var dup := false
					for m in lst:
						if (m as Vector3).dot(n) > 0.9995:
							dup = true
							break
					if not dup:
						lst.append(n)
			tri += 3
		var miters := {}
		for k in faces.keys():
			miters[k] = _miter(faces[k])
		# 每个顶点所属三角形的**面法线**：壳要靠它判断「这个面是否背向镜头」。
		# 不能拿斜接方向 NORMAL 判 —— 盒体角落的斜接是斜的，会把朝向镜头的面
		# 误判成背面，外推两像素后就在身体表面拉出一块块墨色方块（看着像"透视"）。
		var vfn := PackedVector3Array()
		vfn.resize(verts.size())
		var tri3 := 0
		while tri3 + 2 < idx.size():
			var fa: Vector3 = verts[idx[tri3]]
			var fb: Vector3 = verts[idx[tri3 + 1]]
			var fc: Vector3 = verts[idx[tri3 + 2]]
			var fn3 := (fb - fa).cross(fc - fa)
			if fn3.length_squared() > 1e-14:
				fn3 = fn3.normalized()
				vfn[idx[tri3]] = fn3
				vfn[idx[tri3 + 1]] = fn3
				vfn[idx[tri3 + 2]] = fn3
			tri3 += 3
		# 面法线的整体朝向校正：GLB 的绕序约定不统一（生物那份甚至是"朝内"的），
		# 直接拿来判背面会整只翻反。用「三角形质心相对网格 aabb 中心」投票决定
		# 要不要整体取反 —— 盒子件的面质心天然在表面、指向外，这个判据很稳。
		var mnp := Vector3(1e20, 1e20, 1e20)
		var mxp := Vector3(-1e20, -1e20, -1e20)
		for v in verts:
			mnp = Vector3(minf(mnp.x, v.x), minf(mnp.y, v.y), minf(mnp.z, v.z))
			mxp = Vector3(maxf(mxp.x, v.x), maxf(mxp.y, v.y), maxf(mxp.z, v.z))
		var mesh_c := (mnp + mxp) * 0.5
		var vote := 0.0
		var tri4 := 0
		while tri4 + 2 < idx.size():
			var va: Vector3 = verts[idx[tri4]]
			var vb: Vector3 = verts[idx[tri4 + 1]]
			var vc: Vector3 = verts[idx[tri4 + 2]]
			var gn := (vb - va).cross(vc - va)
			var cen := (va + vb + vc) / 3.0
			var dd := cen - mesh_c
			if gn.length_squared() > 1e-14 and dd.length_squared() > 1e-10:
				vote += signf(gn.normalized().dot(dd.normalized()))
			tri4 += 3
		var nsign := -1.0 if vote < 0.0 else 1.0
		for i in vfn.size():
			vfn[i] = vfn[i] * nsign
		var normals := PackedVector3Array()
		var custom0 := PackedFloat32Array()
		normals.resize(verts.size())
		custom0.resize(verts.size() * 4)
		for i in verts.size():
			var k: Vector3 = verts[i].snapped(Vector3(0.0005, 0.0005, 0.0005))
			var d: Vector3 = miters.get(k, Vector3.UP)
			var dl := d.length()
			if dl > 1e-6:
				normals[i] = d / dl
			else:
				normals[i] = Vector3.UP
				dl = 1.0
			# 安全阀：斜接长度封顶 3×。`_miter()` 是解无约束最小二乘，遇到法线互相矛盾
			# 的顶点（高面数模型 / 极点 / 缝合处）会解出几十倍长度，shader 里按它外推后
			# 整片壳会盖到镜头前，画面糊成墨块。poly_boy 这种干净盒子顶多 1.7×，
			# 封 3× 对它无影响；换 2 万面级 GLB 时才救命。
			dl = minf(dl, 3.0)
			# CUSTOM0.r = 斜接长度（NORMAL 会被 ArrayMesh 归一化，长度保不住）；
			# CUSTOM0.gba = 面法线（shader 拿它判背面，比斜接方向可靠）
			var fnv: Vector3 = vfn[i] if vfn[i].length_squared() > 1e-8 else normals[i]
			custom0[i * 4] = dl
			custom0[i * 4 + 1] = fnv.x
			custom0[i * 4 + 2] = fnv.y
			custom0[i * 4 + 3] = fnv.z
		var oarr := []
		oarr.resize(Mesh.ARRAY_MAX)
		# **壳按三角形拆顶点**（de-index）：焊接顶点上 CUSTOM0.gba 只能存一个面法线，
		# 被相邻面覆盖后，shader 里插值出的 v_fnview 在三角形内部渐变 —— 薄叶片
		# （耳朵 / 尾 / 鳍）正面壳会被"半片"判成背面并画成墨块（野猪耳朵整片发黑就是它）。
		# 拆开后每个三角形三个顶点带**同一个**面法线，整片三角形同判，线宽与外推不变。
		var o_v := PackedVector3Array()
		var o_n := PackedVector3Array()
		var o_c := PackedFloat32Array()
		var o_i := PackedInt32Array()
		var vi := 0
		var t5 := 0
		while t5 + 2 < idx.size():
			var order := [0, 1, 2]
			if flip_winding:
				order = [0, 2, 1]
			for k in order:
				var sv: int = idx[t5 + k]
				o_v.append(verts[sv])
				o_n.append(normals[sv])
				o_c.append_array(PackedFloat32Array([
					custom0[sv * 4], custom0[sv * 4 + 1],
					custom0[sv * 4 + 2], custom0[sv * 4 + 3]]))
				o_i.append(vi)
				vi += 1
			t5 += 3
		oarr[Mesh.ARRAY_VERTEX] = o_v
		oarr[Mesh.ARRAY_NORMAL] = o_n
		oarr[Mesh.ARRAY_CUSTOM0] = o_c
		var fmt := Mesh.ARRAY_FORMAT_CUSTOM0 | (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
		if skinned:
			oarr[Mesh.ARRAY_BONES] = arr[Mesh.ARRAY_BONES]
			oarr[Mesh.ARRAY_WEIGHTS] = arr[Mesh.ARRAY_WEIGHTS]
			fmt |= Mesh.ARRAY_FORMAT_BONES | Mesh.ARRAY_FORMAT_WEIGHTS
		oarr[Mesh.ARRAY_INDEX] = o_i
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, oarr, [], {}, fmt)
	return out


## 斜接方向：解 min Σ(d·n_i - 1)^2（加 1e-3 阻尼让 1~2 个面时也稳定）。
## 立方体角落 A=I、b=(1,1,1) → d=(1,1,1)：每个面沿自身法线正好外推 1，
## 这正是硬边反壳需要的位移，普通「法线归一化外推」在角落会漏 42% 的厚度。
func _miter(ns: Array) -> Vector3:
	var a := PackedFloat64Array()
	a.resize(9)
	a.fill(0.0)
	var b := Vector3.ZERO
	for n in ns:
		var v: Vector3 = n
		a[0] += v.x * v.x
		a[1] += v.x * v.y
		a[2] += v.x * v.z
		a[3] += v.y * v.x
		a[4] += v.y * v.y
		a[5] += v.y * v.z
		a[6] += v.z * v.x
		a[7] += v.z * v.y
		a[8] += v.z * v.z
		b += v
	var e := 0.001
	a[0] += e
	a[4] += e
	a[8] += e
	var det: float = (a[0] * (a[4] * a[8] - a[5] * a[7])
			- a[1] * (a[3] * a[8] - a[5] * a[6])
			+ a[2] * (a[3] * a[7] - a[4] * a[6]))
	if absf(det) < 1e-9:
		return b
	var x: float = (b.x * (a[4] * a[8] - a[5] * a[7])
			- a[1] * (b.y * a[8] - a[5] * b.z)
			+ a[2] * (b.y * a[7] - a[4] * b.z)) / det
	var y: float = (a[0] * (b.y * a[8] - a[5] * b.z)
			- b.x * (a[3] * a[8] - a[5] * a[6])
			+ a[2] * (a[3] * b.z - b.y * a[6])) / det
	var z: float = (a[0] * (a[4] * b.z - b.y * a[7])
			- a[1] * (a[3] * b.z - b.y * a[6])
			+ b.x * (a[3] * a[7] - a[4] * a[6])) / det
	return Vector3(x, y, z)
