# -*- coding: utf-8 -*-
## 角色身上的可见装备（2026-11-28）
##
## 把「当前实际穿戴」做成模型上的几何，供两处复用：
##   1) 角色页预览：真模型 + 真装备，换装备后再开页面即换装；
##   2) 以后实机第三人称也可以直接挂同一套（本文件不依赖 UI）。
##
## 坐标口径：本文件里所有尺寸/位置都是**米**，原点在角色脚底、面朝 +Z。
## 模型自身带缩放（q_char_model 是 0.2974），所以挂载根节点先按 1/scale 抵消，
## 子件的 1 单位 = 1 米。这样调数值时不用再猜模型单位（旧版容器就是栽在这）。
##
## 美术口径：主角是低多边形方块人，护甲全部用**方盒叠层**而不是球面/曲面，
## 和身体的分面数保持一致；一个部位 = 主色块 + 深色收边/腰带，靠明度差读结构。
extends RefCounted
class_name PlayerGear

const CRAFT_DIR := "res://assets/craft"

## 四档材质（2026-12-15 补 obsidian，配色与 cartoon_survivor.ARMOR_TIERS 一一对齐）：
## 草编（浅麻黄）/ 兽皮（中棕）/ 铁鳞（冷灰带一点金属）/ 黑曜石（近黑 + 偏紫收边）。
## 旧版只有三档且色值偏亮，黑曜石会被 TIERS.get(tier, TIERS["straw"]) 回落成草编色。
const TIERS := {
	"straw": {"main": Color(0.47, 0.40, 0.245), "dark": Color(0.29, 0.23, 0.135), "metal": 0.0},
	"hide": {"main": Color(0.34, 0.215, 0.13), "dark": Color(0.18, 0.105, 0.065), "metal": 0.0},
	"iron": {"main": Color(0.26, 0.29, 0.33), "dark": Color(0.15, 0.17, 0.20), "metal": 0.25},
	"obsidian": {"main": Color(0.095, 0.09, 0.125), "dark": Color(0.19, 0.18, 0.25), "metal": 0.45},
}

## 主手件在预览里的握持姿态。Godot 里 rotation.x 为正 = 顶端倒向 +Z（角色面朝方向），
## 上一版写成了负值，斧头/矛尖全倒向背后——这就是「斧架在肩后、矛尖飘到脑后」的原因。
const WEAPON_ROT := {
	"spear": Vector3(10.0, 0.0, 0.0),
	"iron_spear": Vector3(10.0, 0.0, 0.0),
	"obsidian_spear": Vector3(10.0, 0.0, 0.0),
	"torch": Vector3(8.0, 0.0, 0.0),
}

## 斧/镐竖直拿着会整根贴在腿侧；往前压 40° 变成「拎在手里」的姿势，刃在身前、柄在胯后。
const WEAPON_FORWARD := {
	"stone_axe": 40.0, "iron_axe": 40.0, "stone_pickaxe": 40.0, "iron_pickaxe": 40.0,
	"obsidian_pickaxe": 40.0,
}

## 只建「看得见」的部分；opts 用来关掉某一类（例如以后实机不挂武器）。
static func build(model: Node3D, tools: Node, opts: Dictionary = {}) -> Node3D:
	if model == null:
		return null
	var old := model.get_node_or_null("WornGear")
	if old != null:
		model.remove_child(old)
		old.queue_free()
	# 主手件现在挂在手的 HandAnchor 下（不在 WornGear 里），重建时必须显式清掉，
	# 否则每次换装都会在手上再叠一把武器。
	var old_hand := model.find_child("HandItem", true, false)
	if old_hand != null:
		var op := old_hand.get_parent()
		if op != null:
			op.remove_child(old_hand)
		old_hand.queue_free()
	var root := Node3D.new()
	root.name = "WornGear"
	var ms := model.scale
	root.scale = Vector3(
		1.0 / maxf(absf(ms.x), 0.0001),
		1.0 / maxf(absf(ms.y), 0.0001),
		1.0 / maxf(absf(ms.z), 0.0001))
	model.add_child(root)
	if tools == null:
		return root

	if bool(opts.get("armor", true)):
		for slot in ["head", "body", "legs", "feet"]:
			var id := ""
			if tools.has_method("armor_piece"):
				id = String(tools.call("armor_piece", slot))
			if id != "":
				_armor(root, slot, id)
	if bool(opts.get("containers", true)):
		_containers(root, tools)
	if bool(opts.get("weapon", true)):
		var eq := String(tools.get("equipped"))
		if eq != "":
			_weapon(root, model, eq, tools)
	return root

# ---------------------------------------------------------------- 护甲
## 一个部位一个函数：盒子的数字都写死在函数里，改观感时只动这一处。
static func _armor(root: Node3D, slot: String, id: String) -> void:
	var tier := "straw"
	if id.begins_with("hide_"):
		tier = "hide"
	elif id.begins_with("iron_"):
		tier = "iron"
	elif id.begins_with("obsidian_"):
		tier = "obsidian"
	var c: Dictionary = TIERS.get(tier, TIERS["straw"])
	var main := c["main"] as Color
	var dark := c["dark"] as Color
	var metal := float(c.get("metal", 0.0))
	var mat := _mat(main, metal)
	var mdark := _mat(dark, metal)
	match slot:
		"head":
			# 2026-12-15 按当前素体重算：头半宽 0.230（0.181×1.27）、发顶 1.52、
			# 头枢轴 (0, 1.105, 0.030)、眼高 1.361。旧值（±0.075 宽、发顶 1.42）
			# 是改比例之前的尺寸，帽子会缩在头里。所有头顶件按 0.50 宽起、1.52 上下封顶。
			if tier == "hide":
				# 兽皮兜帽：帽体包住整头发，后折片压在帽顶后沿，两侧护耳垂到下颌。
				_box(root, Vector3(0.510, 0.170, 0.440), Vector3(0.0, 1.468, 0.030), mat)
				_box(root, Vector3(0.470, 0.030, 0.070), Vector3(0.0, 1.548, -0.110), mat, Vector3(-16.0, 0.0, 0.0))
				for sx in [-1.0, 1.0]:
					# 左片顶朝左倒 = 底向内拢；右片镜像
					_box(root, Vector3(0.032, 0.170, 0.230), Vector3(0.252 * sx, 1.330, 0.020), mat, Vector3(0.0, 0.0, -8.0 * sx))
				_box(root, Vector3(0.420, 0.170, 0.032), Vector3(0.0, 1.330, -0.172), mat, Vector3(8.0, 0.0, 0.0))
				_box(root, Vector3(0.340, 0.080, 0.028), Vector3(0.0, 1.215, -0.165), mdark, Vector3(14.0, 0.0, 0.0))
			elif tier == "iron" or tier == "obsidian":
				# 铁盔 / 黑曜石盔同形：圆顶盔 + 顶脊 + 檐带 + 护颊 + 鼻梁条 + 后颈甲。
				# 黑曜石只多两道玻璃亮边和一块正面棱面，形制不换（同一套锻打盔）。
				_box(root, Vector3(0.500, 0.170, 0.440), Vector3(0.0, 1.468, 0.030), mat)
				_box(root, Vector3(0.040, 0.040, 0.420), Vector3(0.0, 1.566, 0.030), mat)
				_box(root, Vector3(0.530, 0.045, 0.470), Vector3(0.0, 1.380, 0.030), mdark)
				for sx in [-1.0, 1.0]:
					_box(root, Vector3(0.030, 0.140, 0.200), Vector3(0.255 * sx, 1.315, 0.025), mat)
				_box(root, Vector3(0.045, 0.120, 0.035), Vector3(0.0, 1.330, 0.205), mat)
				_box(root, Vector3(0.390, 0.130, 0.030), Vector3(0.0, 1.305, -0.175), mdark, Vector3(14.0, 0.0, 0.0))
				if tier == "obsidian":
					_box(root, Vector3(0.530, 0.012, 0.030), Vector3(0.0, 1.402, 0.250), mdark)
					_box(root, Vector3(0.530, 0.012, 0.030), Vector3(0.0, 1.402, -0.212), mdark)
					_box(root, Vector3(0.090, 0.090, 0.020), Vector3(0.0, 1.470, 0.248), mdark, Vector3(0.0, 0.0, 45.0))
			else:
				# 草帽：壳 + 宽檐 + 后颈片；檐压在眉上（1.372），前脸打开露额头。
				_box(root, Vector3(0.500, 0.170, 0.420), Vector3(0.0, 1.471, 0.030), mat)
				_box(root, Vector3(0.600, 0.032, 0.520), Vector3(0.0, 1.372, 0.030), mdark)
				_box(root, Vector3(0.300, 0.075, 0.030), Vector3(0.0, 1.360, -0.180), mdark)
		"body":
			# 前后两片 + 同宽下段 + 腰带 + 过肩带；侧面各留 ~4cm 臂洞。
			# 去掉了上一版的侧封条和肩扣——侧视里读成一截一截的灰带。
			# 过肩带是「穿在身上」的关键：从胸片顶越过肩顶连到后片。
			_box(root, Vector3(0.300, 0.200, 0.046), Vector3(0.0, 1.006, 0.092), mat)
			_box(root, Vector3(0.300, 0.200, 0.046), Vector3(0.0, 1.006, -0.092), mat)
			_box(root, Vector3(0.272, 0.118, 0.044), Vector3(0.0, 0.858, 0.094), mat)
			_box(root, Vector3(0.272, 0.118, 0.044), Vector3(0.0, 0.858, -0.094), mat)
			_box(root, Vector3(0.316, 0.044, 0.200), Vector3(0.0, 0.796, 0.0), mdark)
			_harness(root, mdark, true, 0.230)
			# 纹样：草编两条横织带（上一版三条竖条读成了木箱板条）；
			# 兽皮一条横勒带；铁鳞正背各三排鳞纹 + 下摆片。
			if tier == "straw":
				_box(root, Vector3(0.284, 0.016, 0.050), Vector3(0.0, 1.052, 0.094), mdark)
				_box(root, Vector3(0.284, 0.016, 0.050), Vector3(0.0, 0.972, 0.094), mdark)
			elif tier == "hide":
				_box(root, Vector3(0.272, 0.014, 0.050), Vector3(0.0, 0.950, 0.094), mdark)
			else:
				for row in [0.944, 0.996, 1.048]:
					_box(root, Vector3(0.304, 0.010, 0.050), Vector3(0.0, float(row), 0.094), mdark)
					_box(root, Vector3(0.304, 0.010, 0.050), Vector3(0.0, float(row), -0.094), mdark)
				_box(root, Vector3(0.276, 0.048, 0.196), Vector3(0.0, 0.744, 0.0), mat)
		"legs":
			# 裤装化（2026-11-29）：三档护腿都加「大腿筒」——从护膝上方一直
			# 包到大腿中段，读成一条裤子而不是两截护胫；大腿筒顶压一条深色
			# 束带收口。膝带 + 主筒 + 脚踝带三段缠腿沿用。
			for sx in [-1.0, 1.0]:
				_box(root, Vector3(0.112, 0.030, 0.122), Vector3(0.088 * sx, 0.545, 0.0), mdark)
				_box(root, Vector3(0.105, 0.185, 0.115), Vector3(0.088 * sx, 0.462, 0.0), mat)
				_box(root, Vector3(0.110, 0.034, 0.128), Vector3(0.085 * sx, 0.352, 0.0), mdark)
				_box(root, Vector3(0.096, 0.185, 0.112), Vector3(0.085 * sx, 0.245, 0.0), mat)
				_box(root, Vector3(0.104, 0.030, 0.120), Vector3(0.085 * sx, 0.148, 0.0), mdark)
		"feet":
			# 旧 GLB 模型的兜底鞋（新素体走 apply_loadout 的 feet GLB）。
			# 世界坐标：脚底 y=0、脚背到 0.10、趾前 z≈0.17、左右 x ±0.095。
			for sx in [-1.0, 1.0]:
				_box(root, Vector3(0.120, 0.072, 0.190), Vector3(0.095 * sx, 0.046, 0.062), mat)
				_box(root, Vector3(0.128, 0.028, 0.250), Vector3(0.095 * sx, 0.014, 0.040), mdark)
				_box(root, Vector3(0.118, 0.030, 0.120), Vector3(0.095 * sx, 0.106, -0.004), mdark)
				if tier == "straw":
					_box(root, Vector3(0.108, 0.014, 0.026), Vector3(0.095 * sx, 0.072, 0.120), mat)
				elif tier == "obsidian":
					_box(root, Vector3(0.070, 0.012, 0.040), Vector3(0.095 * sx, 0.082, 0.160), mdark)

# ---------------------------------------------------------------- 容器 / 武器
## 容器直接复用实机那四件 GLB（craft_backpack / craft_big_backpack / craft_waterskin / craft_clay_pot），
## 统一顶点色材质压平。
## 2026-12-01 按新素体重排：新体块肩宽 0.36、裙甲半径 0.22，旧版挂髋侧（±0.166）
## 会埋进裙甲里；水袋/陶罐改挂到背包两侧的腰带后侧，中心 x ±0.185、z -0.225。
static func _containers(root: Node3D, tools: Node) -> void:
	var owned := func(id: String) -> bool:
		return bool(tools.call("has_tool", id)) if tools.has_method("has_tool") else false
	if owned.call("big_backpack"):
		_glb(root, "craft_big_backpack", Vector3(0.0, 0.710, -0.200), PI, 0.46)
		_pack_straps(root)
	elif owned.call("backpack"):
		_glb(root, "craft_backpack", Vector3(0.0, 0.705, -0.206), PI, 0.70)
		_pack_straps(root)
	if owned.call("waterskin"):
		_glb(root, "craft_waterskin", Vector3(0.185, 0.640, -0.225), PI, 0.38)
	if owned.call("clay_pot"):
		_glb(root, "craft_clay_pot", Vector3(-0.185, 0.625, -0.225), PI, 0.38)

## 背包的「穿」感：有护甲肩带就复用（ArmorStrap 已给出同样的读法），
## 没有护甲时用深皮带补一套，背后那段加长垂进包顶。
static func _pack_straps(root: Node3D) -> void:
	if root.find_child("ArmorStrapL", true, false) != null:
		return
	_harness(root, _mat(Color(0.24, 0.19, 0.13), 0.0), false, 0.340)

## 过肩带（三段式）：胸前竖条 + 肩顶短横条 + 背后竖条。
## 2026-12-01 按新素体调：肩顶 1.09、胸甲正面 z≈0.15、背面 z≈-0.13，
## 旧版 1.185 / ±0.117 会横在肩上和身体里。竖条上端略向后倒，贴近胸甲曲面。
static func _harness(root: Node3D, mat: Material, name_straps: bool, back_len: float) -> void:
	for sx in [-1.0, 1.0]:
		_box(root, Vector3(0.030, 0.170, 0.016), Vector3(0.105 * sx, 1.000, 0.150), mat,
				Vector3(-8.0, 0.0, 0.0))
		var top := _box(root, Vector3(0.030, 0.016, 0.290), Vector3(0.105 * sx, 1.078, -0.008), mat)
		_box(root, Vector3(0.030, back_len, 0.016), Vector3(0.105 * sx, 1.070 - back_len * 0.5, -0.140), mat)
		if name_straps:
			top.name = "ArmorStrapL" if sx < 0.0 else "ArmorStrapR"

## 主手：挂到角色自己的手锚点（新素体 HandAnchor / 旧骨骼）。
## 握持方向按用户选定的 B 方案，**在角色（模型）空间里定义**：
##   柄轴 = 模型 +Z（正前），武器头/刃在前端；
##   刃/镐头的伸出方向 = 模型 +Y（向上），刃面法线 = 模型 +X（外侧）。
## 不使用被 86° yaw 转过的手局部轴，避免「看着像竖的」。
## 基准姿势由模型提供（hand_rest_basis_model），配装瞬间手臂在跑/在挥都不影响。
## 手指基准（右手四指 mesh base→tip，模型空间实测）≈ (0.049, -0.979, 0.200)，
## 指向**下**；这是 base→tip（指尖减指根），取反是错误方向。与 B 柄轴 (0,0,1) 夹角 78.5°。
## 柄尾到 GLB 原点的距离（米）。握点在柄尾往柄中方向上移 BUTT_STUB，
## 让柄尾从手心下方露出一截，而不是整根被拳头包住。
const BUTT_DIST := {
	"axe": 0.30, "pick": 0.30, "spear": 0.35, "torch": 0.28,
}
## 握点比柄尾向柄中上移的量（米）：柄尾从掌心后方露出一截。
## 2026-12-01：斧/镐/矛再各上移 6 cm（9→15、20→26），火把保持 9 cm。
const GRIP_STUB := {
	"axe": 0.15, "pick": 0.15, "spear": 0.26, "torch": 0.09,
}
## 手锚点局部位移：把武器从掌根挪到掌心/指根，让手指包住柄。
## 只改平移，不考虑旋转——柄与手指的角度仍由上面的 B 基决定。
## y 负 = 沿手指向下；z 正 = 朝掌心一侧。
const PALM_OFFSET := Vector3(0.0, -0.050, 0.012)
## 握点微调（手局部，只平移）：让四根指尖刚好贴住柄的远侧面。
## 数值由 tools_scratch/_cv_hand_fit.gd 实测得到（柄 42 mm 方柄，矛缩 0.92）。
## 朝向/角度/挂点基准都不动，这里只补 2–3 mm 的贴合量。
const GRIP_FIT := {
	"axe": Vector3(0.0, 0.0175, -0.0035),
	"pick": Vector3(0.0, 0.0175, -0.0035),
	"torch": Vector3(0.0, 0.0175, -0.0035),
	"spear": Vector3(0.0, 0.0175, -0.0035),
}

static func _grip_key(id: String) -> String:
	if id.ends_with("_pickaxe"):
		return "pick"
	if id.ends_with("_axe"):
		return "axe"
	if id.ends_with("spear"):
		return "spear"
	if id == "torch":
		return "torch"
	return "axe"


static func _weapon(root: Node3D, model: Node3D, id: String, tools: Node) -> void:
	var grids := {
		"stone_axe": "craft_stone_axe", "iron_axe": "craft_iron_axe",
		"stone_pickaxe": "craft_stone_pickaxe", "iron_pickaxe": "craft_iron_pickaxe",
		"obsidian_pickaxe": "craft_obsidian_pickaxe",
		"spear": "craft_spear", "iron_spear": "craft_iron_spear",
		"obsidian_spear": "craft_obsidian_spear",
		"torch": "craft_torch",
	}
	var model_stem: String = String(grids.get(id, ""))
	if model_stem == "":
		return
	var host := Node3D.new()
	host.name = "HandItem"
	var hand := _hand_anchor(model)
	if hand != null and hand.is_inside_tree():
		hand.add_child(host)
		var key := _grip_key(id)
		# —— B 方案：柄朝正前（模型 +Z），头在前端；刃面朝外，刃/镐头向上 ——
		var mb := model.global_transform.basis.orthonormalized()
		# 用待机基准姿势的手基，而不是配装瞬间的手基：跑动/挥砍中换武器不会歪
		var hbr: Basis
		if model.has_method("hand_rest_basis_model"):
			hbr = model.call("hand_rest_basis_model")
		else:
			hbr = (mb.inverse() * hand.global_transform.basis.orthonormalized()).orthonormalized()
		var fwd := Vector3(0.0, 0.0, 1.0)     # 柄轴：正前
		var up := Vector3(0.0, 1.0, 0.0)      # 刃/镐头伸出方向
		if key == "axe":
			# 斧刃翻正：刃朝下（挥砍的引导方向），不再是刃朝上/朝后
			up = Vector3(0.0, -1.0, 0.0)
		var side := up.cross(fwd)             # 刃面法线（外）
		var wb := Basis(up, fwd, side)
		host.basis = (hbr.inverse() * wb).orthonormalized()
		# 握点比柄尾向柄中上移：柄尾从掌心后方露出一截
		var stub := float(GRIP_STUB.get(key, 0.09))
		var butt := maxf(float(BUTT_DIST.get(key, 0.30)) - stub, 0.02)
		host.position = hbr.inverse() * (fwd * butt) + PALM_OFFSET + GRIP_FIT.get(key, Vector3.ZERO)
		if id.ends_with("spear"):
			host.scale = Vector3.ONE * 0.92
	else:
		# 旧路径：没有手锚点时退回模型固定坐标
		host.position = Vector3(-0.152, 0.660, -0.010)
		var rot: Vector3 = WEAPON_ROT.get(id, Vector3.ZERO)
		rot.x += float(WEAPON_FORWARD.get(id, 0.0))
		host.rotation_degrees = rot
		if id.ends_with("spear"):
			host.scale = Vector3.ONE * 0.68
		root.add_child(host)
	_glb(host, model_stem, Vector3.ZERO, 0.0, 1.0)
	if id == "torch":
		_torch_flame(host)

## 找右手的骨挂点：模型自定义 get_hand_anchor 优先（新素体没有骨骼），
## 其次 Fingers_R / Thumb2_R；都没有就 null（退回固定坐标）。
static func _hand_anchor(model: Node3D) -> Node3D:
	if model.has_method("get_hand_anchor"):
		var a := model.call("get_hand_anchor") as Node3D
		if a != null:
			return a
	for bone_name in ["Fingers_R", "Thumb2_R"]:
		var n := model.find_child(bone_name, true, false) as Node3D
		if n != null:
			return n
	return null

## 火把的焰头单独处理：原模型的焰形在 1.44 m 角色身上像根黄刺，
## 直接藏掉，用两块小方盒叠出「炭头 + 橙焰」，跟低多边形的方块语言一致。
static func _torch_flame(host: Node3D) -> void:
	var flame := host.find_child("TorchFlame", true, false) as MeshInstance3D
	if flame != null:
		flame.visible = false
	var ember := _mat(Color(0.92, 0.42, 0.12), 0.0)
	ember.emission_enabled = true
	ember.emission = Color(0.95, 0.38, 0.10)
	ember.emission_energy_multiplier = 1.8
	var tip := _mat(Color(1.0, 0.72, 0.22), 0.0)
	tip.emission_enabled = true
	tip.emission = Color(1.0, 0.62, 0.16)
	tip.emission_energy_multiplier = 2.4
	_box(host, Vector3(0.062, 0.062, 0.062), Vector3(0.0, 0.318, 0.0), ember)
	_box(host, Vector3(0.042, 0.105, 0.042), Vector3(0.0, 0.402, 0.0), tip)

# ---------------------------------------------------------------- 基础件
static func _mat(col: Color, metal: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = 0.88 if metal <= 0.0 else 0.62
	m.metallic = metal
	m.specular_mode = BaseMaterial3D.SPECULAR_DISABLED if metal <= 0.0 else BaseMaterial3D.SPECULAR_SCHLICK_GGX
	if metal > 0.0:
		m.metallic_specular = 0.35
	return m

static func _box(parent: Node3D, size: Vector3, pos: Vector3, mat: Material, rot: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	if rot != Vector3.ZERO:
		mi.rotation_degrees = rot
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	parent.add_child(mi)
	return mi

static func _glb(parent: Node3D, stem: String, pos: Vector3, yaw: float, sc: float, keep_mats: bool = false) -> void:
	var path := "%s/%s.glb" % [CRAFT_DIR, stem]
	if not ResourceLoader.exists(path):
		return
	var packed := load(path) as PackedScene
	if packed == null:
		return
	var inst := packed.instantiate() as Node3D
	if inst == null:
		return
	inst.position = pos
	if yaw != 0.0:
		inst.rotation.y = yaw
	if sc != 1.0:
		inst.scale = Vector3.ONE * sc
	if not keep_mats:
		var mat := StandardMaterial3D.new()
		mat.vertex_color_use_as_albedo = true
		mat.vertex_color_is_srgb = false
		mat.roughness = 0.92
		mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
		for node in inst.find_children("*", "MeshInstance3D", true, false):
			(node as MeshInstance3D).material_override = mat
			(node as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	parent.add_child(inst)
