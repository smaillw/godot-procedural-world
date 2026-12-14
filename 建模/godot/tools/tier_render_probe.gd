extends Node
# tools/tier_render_probe.gd —— 端到端验证：三档明度能不能活到屏幕上。
# 把 16 色板 × 3 档做成 48 个平铺面片，用**真实光照环境**（太阳+环境+FILMIC）渲染，
# 然后读回像素，按行统计「3 档是否还能分辨」。
# 对比 4 种写入方式：
#   L_OLD : COLOR_0 存线性，乘数 0.72/1.00/1.14（= 现状资产 + 现状 mul）
#   L_LST : COLOR_0 存线性，乘数按 L* -7/0/+5 反解（只改 mul，不改色域）
#   S_LST : COLOR_0 存 sRGB，shader 里解码，乘数同上（= 推荐方案）
#   S_OLD : COLOR_0 存 sRGB，乘数 0.72/1.00/1.14（说明「只改色域不改档距」不够）
# 用法： --path ... res://tools/tier_render_probe.tscn

const PALETTE := {
	"BARK_D": "#2B2119", "BARK": "#4A392B", "BARK_L": "#6B5540",
	"STONE_D": "#4F4C47", "STONE": "#6E6A62", "STONE_L": "#918C81",
	"ROOF_D": "#332E2A", "ROOF": "#4A423A", "PLASTER": "#CFC6B4",
	"LEAF_D": "#22301C", "LEAF": "#31411F", "LEAF_L": "#455A2A",
	"SOIL": "#5A4632", "GRASS": "#3F5226", "LIT": "#FFA94D",
	"CLOTH": "#8A6A46",
}
const DL_LO := -7.0
const DL_HI := 5.0
const CELL := 40
const W := 16 * CELL
const H := 3 * CELL

const SH_BLIT := """
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled;
uniform float decode = 0.0;
void fragment() {
	vec3 lin = mix(COLOR.rgb, pow((COLOR.rgb + 0.055) / 1.055, vec3(2.4)), decode);
	ALBEDO = lin;
}
"""

var _vp: SubViewport
var _frame := 0
var _case := 0
var _cases := ["L_OLD", "L_LST", "S_LST", "S_OLD"]
var _res := {}
var _names := []

func _ready() -> void:
	_names = PALETTE.keys()
	_vp = SubViewport.new()
	_vp.size = Vector2i(W, H)
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_vp.msaa_3d = Viewport.MSAA_DISABLED
	_vp.use_hdr_2d = false
	var w := World3D.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0, 0, 0)
	# 只留色调映射，不加光：测「量化+tonemap」对档位的影响
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	e.tonemap_exposure = 1.0
	w.environment = e
	_vp.world_3d = w
	add_child(_vp)

	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.keep_aspect = Camera3D.KEEP_HEIGHT
	cam.size = float(H)
	cam.position = Vector3(0, 0, 3)
	cam.current = true
	_vp.add_child(cam)

	_build()

func _s2l(c: float) -> float:
	return c / 12.92 if c <= 0.04045 else pow((c + 0.055) / 1.055, 2.4)

func _l2s(c: float) -> float:
	c = maxf(c, 0.0)
	return 12.92 * c if c <= 0.0031308 else 1.055 * pow(c, 1.0 / 2.4) - 0.055

func _y2l(y: float) -> float:
	y = maxf(y, 1e-9)
	return 116.0 * pow(y, 1.0 / 3.0) - 16.0 if y > 0.008856 else 903.3 * y

func _l2y(l: float) -> float:
	l = maxf(l, 0.0)
	return pow((l + 16.0) / 116.0, 3.0) if l > 8.0 else l / 903.3

func _lum(c: Color) -> float:
	return 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b

func _hexlin(h: String) -> Color:
	var s := h.lstrip("#")
	return Color(_s2l(s.substr(0, 2).hex_to_int() / 255.0),
		_s2l(s.substr(2, 2).hex_to_int() / 255.0),
		_s2l(s.substr(4, 2).hex_to_int() / 255.0))

func _build() -> void:
	for c in _vp.get_children():
		if c is MeshInstance3D:
			c.queue_free()
	var tag: String = _cases[_case]
	var store_srgb: bool = tag.begins_with("S_")
	var use_lst: bool = tag.ends_with("LST")

	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	for row in 3:
		for i in _names.size():
			var lin := _hexlin(PALETTE[_names[i]])
			var mul: float
			if use_lst:
				var l0 := _y2l(_lum(lin))
				var dl: float = [DL_LO, 0.0, DL_HI][row]
				var lt: float = clampf(l0 + dl, 0.35, 99.0)
				mul = _l2y(lt) / _lum(lin)
			else:
				mul = [0.72, 1.0, 1.14][row]
			var rgb := Color(lin.r * mul, lin.g * mul, lin.b * mul)
			if store_srgb:
				rgb = Color(_l2s(rgb.r), _l2s(rgb.g), _l2s(rgb.b))
			# 每格 CELL x CELL，row 0 在顶部（y 正方向向下）
			var x0 := -float(W) * 0.5 + i * CELL
			var y0 := float(H) * 0.5 - (row + 1) * CELL
			var quad := [
				Vector3(x0, y0, 0), Vector3(x0 + CELL, y0, 0), Vector3(x0, y0 + CELL, 0),
				Vector3(x0 + CELL, y0, 0), Vector3(x0 + CELL, y0 + CELL, 0),
				Vector3(x0, y0 + CELL, 0)]
			for v in quad:
				verts.append(v)
				norms.append(Vector3(0, 0, 1))
				cols.append(rgb)

	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_COLOR] = cols
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)

	var sh := Shader.new()
	sh.code = SH_BLIT
	var m := ShaderMaterial.new()
	m.shader = sh
	m.set_shader_parameter("decode", 1.0 if store_srgb else 0.0)

	var mi := MeshInstance3D.new()
	mi.mesh = am
	mi.material_override = m
	_vp.add_child(mi)

func _process(_d: float) -> void:
	_frame += 1
	if _frame < 4:
		return
	_frame = 0
	RenderingServer.force_draw()
	var img := _vp.get_texture().get_image()
	var rows := []
	for row in 3:
		var ls := []
		for i in _names.size():
			var px := int(i * CELL + CELL / 2)
			var py := int(row * CELL + CELL / 2)
			var c := img.get_pixel(px, py)
			ls.append(_srgb_l(c))
		rows.append(ls)
	_res[_cases[_case]] = rows
	_case += 1
	if _case >= _cases.size():
		_report()
		get_tree().quit(0)
		return
	_build()

func _srgb_l(c: Color) -> float:
	# 读回是 sRGB 编码的 8bit；转回线性再算 L*
	var lin := Color(_s2l(c.r), _s2l(c.g), _s2l(c.b))
	return _y2l(_lum(lin))

func _report() -> void:
	print("=== 三档存活（FILMIC e=1.0，读回屏幕 L*） ===")
	for tag in _cases:
		var rows: Array = _res[tag]
		var lost := 0
		var mind := 999.0
		var detail := []
		for i in _names.size():
			var l0: float = rows[0][i]
			var l1: float = rows[1][i]
			var l2: float = rows[2][i]
			var d1: float = l1 - l0
			var d2: float = l2 - l1
			mind = minf(mind, minf(d1, d2))
			var ok: bool = d1 >= 2.0 and d2 >= 2.0
			if not ok:
				lost += 1
				detail.append("%s(%.0f/%.0f/%.0f)" % [_names[i], l0, l1, l2])
		print("%-7s 存活 %2d/16  最小档间 dL*=%5.2f  %s" % [
			tag, 16 - lost, mind, "LOST: " + ", ".join(detail) if lost > 0 else ""])
