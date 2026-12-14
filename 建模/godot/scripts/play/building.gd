# -*- coding: utf-8 -*-
## 建造系统 —— 「B 选种类 → 预览变色 → 左键落地 → 变成实体」的完整链路。
##
## 为什么预览是每帧重算而不是拖一个幽灵节点：
##   预览的合法性与地形强相关（坡度/水面/占地重叠），玩家一边走一边看颜色变，
##   才能在放下去之前知道「这里不行」。所以位置每帧现算，不做缓存。
##
## 为什么建筑全部用几何体现搭：
##   GAMEPLAY_API.md §0「节点全部用代码构建，无外部资源」。四件建筑各一个
##   _build_xxx()，预览和实体共用同一份构建函数（只是材质不同）——
##   分两套写必然漂移成「预览一个样、落地另一个样」。
##
## 为什么预览不进树：
##   预览走 _process 每帧改 transform，如果 add_child 到 current_scene，
##   它会被 structure/group 扫描、被雾/阴影/碰撞计入，落一次地还要清理。
##   这里用「挂在自身下、但只在自己内部使用」的节点，且先 remove_child 保证
##   验证脚本 new 出来的实例（不在树里）也不会因为 add_child 逻辑崩。

extends Node

## 篝火玩法脚本（2026-11-20）：出生营地不再预置篝火，火改成玩家自己合成。
## 但「建成一堆石圈 + 几根木棍」不等于有火——没有这个脚本就没有
## `_lit` / 灯 / 火苗，也不能点燃，于是取暖、烹饪、drink 的化雪路线全落空。
## 所以 campfire 这一种建筑，落地后必须把玩法挂上去（与 world_gen 的老套路一致）。
const CAMPFIRE := preload("res://scripts/play/campfire.gd")
## 石炉玩法脚本（2026-11-23）：铁矿/煤块的下游。和篝火一样，
## 几何只是石壳，冶炼规则（投料/读秒/出炉/取锭）挂在建筑根节点上，
## 由 interactor 的「有 interact() 的祖先」判定直接命中。
const FURNACE := preload("res://scripts/play/furnace.gd")
## 棚屋/木箱：P0 让它们从「只有模型」变成有系统事实。
## 棚屋只负责进 shelter 组（survival/quest 共用这个组判保温与屋顶）；
## 木箱带真实 items 字典与 12 格容量，HUD 负责点选搬运。
const SHELTER := preload("res://scripts/play/shelter.gd")
const CHEST := preload("res://scripts/play/chest.gd")

## 建造模式切换（"" 表示退出；契约 §4）
signal mode_changed(kind: String)
## 落地成功（契约 §4）
signal placed(kind: String, pos: Vector3)
## 契约外的一行短提示（材料不足/位置不行…），HUD 可选订阅
signal notice(text: String)

## 建筑表。materials 是背包种类名；radius 是占地半径（重叠判定用），
## height 是体块高度（摆放下沉/预览偏移用）。
##
## 工作台是**唯一**不需要工作台就能造的东西 —— 这不是疏漏，是防死锁：
## tools.gd 里所有带 bench 标记的配方都要站在工作台 5 m 内，
## 如果工作台本身也要求工作台，整条制作线从第一根绳子开始就永远开不了局。
## 所以 building.gd 里不加任何 bench 前置，这条限制只存在于 tools.gd。
const BUILD_DEFS := {
	"campfire": {"name": "篝火", "materials": {"wood": 3}, "radius": 1.1, "height": 0.55},
	"shelter": {"name": "棚屋", "materials": {"wood": 8}, "radius": 1.9, "height": 2.1},
	"chest": {"name": "木箱", "materials": {"wood": 6}, "radius": 0.6, "height": 0.62},
	"fence": {"name": "栅栏", "materials": {"wood": 2}, "radius": 1.1, "height": 1.15},
	"workbench": {"name": "工作台", "materials": {"wood": 6, "flint": 2}, "radius": 0.9, "height": 0.95},
	# 石炉：铁矿石/煤块唯一的出口。8 木 + 6 燧石是中期成本——
	# 比工作台贵一档，但不该贵到玩家在矿区白跑一趟还建不起。
	"furnace": {"name": "石炉", "materials": {"wood": 8, "flint": 6}, "radius": 1.2, "height": 2.55},
}
## B 键循环顺序（契约 §11：campfire→shelter→chest→fence→退出）。
## 工作台追加在最后：不能插进中间，否则玩家已经形成的按键肌肉记忆会被打乱。
const CYCLE_ORDER := ["campfire", "shelter", "chest", "fence", "workbench", "furnace"]

## P2 外部模型：六种建筑的占位几何由 assets/craft 提供；找不到 GLB 时仍走下面
## 的代码体块，保证无头/旧包也能开。预览和实体共用同一份模型，避免“预览一个样、
## 落地另一个样”的老问题。
const CRAFT_DIR := "res://assets/craft"
const BUILD_MODELS := {
	"campfire": "craft_campfire", "shelter": "craft_shelter", "chest": "craft_chest",
	"fence": "craft_fence", "workbench": "craft_workbench", "furnace": "craft_furnace",
}

## 预览摆放在玩家前方多远（米）
const PLACE_AHEAD := 2.2
## 位置吸附网格（米）。2 m 是「看起来整齐」与「不会总差半格」之间的折中
const PLACE_SNAP := 2.0
## 坡度判定：相邻采样半径与允许的最大高度差（米）
const SLOPE_SAMPLE := 1.2
const SLOPE_LIMIT := 0.55

## ---- 拆除（2026-12-14）----
## 站在自建建筑 DEMOLISH_REACH 内按 X 拆除。只认带 player_built / from_save 标记的
## structure：world_gen 摆的营地、村落和野外道具没有这个标记，所以不会误拆。
## 返还比例 50%（每项至少 1）：拆了重盖永远亏一半，不能当「无成本重新摆位」用。
const DEMOLISH_REACH := 3.6
const REFUND_RATIO := 0.5
## 返还/提示里 materials 的中文名。材料表目前只有木/燧石，留几个常用项避免以后漏翻。
const MATERIAL_NAMES := {
	"wood": "木头", "flint": "燧石", "fiber": "植纤维", "rope": "绳子",
	"clay": "黏土", "hide": "兽皮", "iron_ingot": "铁锭",
}

const OK_COLOR := Color(0.4, 1.0, 0.5, 0.35)
const BAD_COLOR := Color(1.0, 0.32, 0.28, 0.35)

const WOOD_COLOR := Color(0.45, 0.30, 0.18)
const WOOD_DARK := Color(0.31, 0.20, 0.12)
const STONE_COLOR := Color(0.48, 0.49, 0.50)
const STONE_WARM := Color(0.44, 0.42, 0.39)
const SOOT_COLOR := Color(0.12, 0.115, 0.105)
## 石炉专用石材：比通用石头更深、更冷，避免在草地里读成一座浅色木柜。
## 三档明度差用来做「砌石层次」：深色勒脚/腰带、中性炉身、暖深壁柱。
const FURN_STONE := Color(0.38, 0.385, 0.39)
const FURN_STONE_D := Color(0.30, 0.305, 0.30)
const FURN_STONE_W := Color(0.34, 0.325, 0.305)
const IRON_COLOR := Color(0.22, 0.22, 0.24)

## 当前的建造种类（""=不在建造模式）
var kind: String = ""

var _preview: Node3D = null
var _preview_mat: StandardMaterial3D = null
var _valid := false
var _place_pos := Vector3.ZERO
var _built: Array = []
var _iso_cam: Node3D = null

func _ready() -> void:
	add_to_group(&"building")

func _process(_delta: float) -> void:
	if kind == "":
		return
	_update_preview()

func placing() -> bool:
	return kind != ""

## 合成清单用：整张建造表的深拷贝。UI 只读，避免误改 const。
func all_build_defs() -> Dictionary:
	return BUILD_DEFS.duplicate(true)

# ---------------------------------------------------------------- 契约 §4 的 API
## 切到该 kind 的放置模式；同 kind 再按一次或传 "" 退出（契约 §4）
func toggle_mode(k: String) -> void:
	if k != "" and not BUILD_DEFS.has(k):
		return
	if k == "" or k == kind:
		_exit_mode()
		return
	kind = k
	_build_preview()
	# 立刻摆一次，避免「按了 B 之后原地呆一帧才出现在光标前」
	_update_preview()
	mode_changed.emit(kind)

## 统计本系统放置过的数量。用组扫描而不是只数自己建的：
## Lead 的 world_gen 可能也摆了 structure（营地/村落），数出来才是玩家眼里的「已有几座」
func placed_count(k: String) -> int:
	var n := 0
	if not is_inside_tree():
		return _count_local(k)
	for node in get_tree().get_nodes_in_group(&"structure"):
		if node != null and is_instance_valid(node) \
				and String(node.get_meta(&"kind", "")) == k:
			n += 1
	if n > 0:
		return n
	return _count_local(k)

## UI 目录只读快照。成本与名字仍以 BUILD_DEFS 为权威，菜单不复制数值。
func build_defs() -> Dictionary:
	return BUILD_DEFS.duplicate(true)

## 打开手册时退出放置预览；已经不在放置模式就什么都不做。
func exit_build_mode() -> void:
	if kind != "":
		_exit_mode()

## 不在树里（验证脚本）时退回自己记录的列表，保证接口恒有返回值
func _count_local(k: String) -> int:
	var n := 0
	for e in _built:
		if String(e.get("kind", "")) == k:
			n += 1
	return n

func _exit_mode() -> void:
	kind = ""
	_drop_preview()
	mode_changed.emit("")

# ---------------------------------------------------------------- 预览
func _build_preview() -> void:
	_drop_preview()
	_ensure_preview_mat()
	# 预览挂在自身下：自身是 Node（非 Node3D），所以在世界坐标里靠 globalTransform 直接摆。
	# 用一个 Node3D 包一层，才能有 transform。
	var root := Node3D.new()
	root.name = "BuildPreview"
	# 预览不参与物理/遮挡/描边，只是一个「看得见的提示」
	root.visible = true
	_build_shape(root, kind, _preview_mat)
	add_child(root)
	_preview = root

func _drop_preview() -> void:
	if _preview == null or not is_instance_valid(_preview):
		_preview = null
		return
	if _preview.get_parent() == self:
		remove_child(_preview)
	# remove_child 之后节点已不在树里，queue_free 不会执行 → 必须 free()
	_preview.free()
	_preview = null

func _ensure_preview_mat() -> void:
	if _preview_mat != null and is_instance_valid(_preview_mat):
		return
	_preview_mat = StandardMaterial3D.new()
	_preview_mat.albedo_color = OK_COLOR
	_preview_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	# 预览必须压在实体之上读得清，否则有草/地形遮挡时只看到几个绿角
	_preview_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_preview_mat.no_depth_test = false
	_preview_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

func _update_preview() -> void:
	if _preview == null or not is_instance_valid(_preview):
		_build_preview()
		if _preview == null:
			return
	var p := _target_pos()
	_set_preview_transform(p)
	_valid = _check_legal(p)
	_place_pos = p
	if _preview_mat != null:
		_preview_mat.albedo_color = OK_COLOR if _valid else BAD_COLOR

## 预览挂在一个纯 Node（本系统）下面，所以 local == global；但「不在树里」时
## 读 global_position 会让 Godot 报 "!is_inside_tree()" 错误，因此分两路写。
func _set_preview_transform(p: Vector3) -> void:
	if _preview == null or not is_instance_valid(_preview):
		return
	var yaw := _player_yaw()
	if _preview.is_inside_tree():
		_preview.global_position = p
		_preview.global_rotation = Vector3(0.0, yaw, 0.0)
	else:
		_preview.position = p
		_preview.rotation = Vector3(0.0, yaw, 0.0)

## 玩家前方 2.2 m、吸附 2 m 网格、y 取地表高度
func _target_pos() -> Vector3:
	var cs := _current_scene()
	var base := Vector3.ZERO
	var player := _player()
	if player != null:
		var fwd := Vector3(-sin(_player_yaw()), 0.0, -cos(_player_yaw()))
		base = player.global_position + fwd * PLACE_AHEAD
	if cs == null:
		return base
	var x := snappedf(base.x, PLACE_SNAP)
	var z := snappedf(base.z, PLACE_SNAP)
	return Vector3(x, _terrain_y(cs, x, z), z)

## 合法性：坡度、水面、与已有 structure 的占地重叠
func _check_legal(p: Vector3) -> bool:
	var cs := _current_scene()
	if cs != null:
		if bool(call_or_null(cs, "is_water_at", [p.x, p.z], false)):
			return false
		var d := SLOPE_SAMPLE
		var h0 := _terrain_y(cs, p.x, p.z)
		var hs := [
			_terrain_y(cs, p.x + d, p.z),
			_terrain_y(cs, p.x - d, p.z),
			_terrain_y(cs, p.x, p.z + d),
			_terrain_y(cs, p.x, p.z - d),
		]
		for h in hs:
			if absf(float(h) - h0) > SLOPE_LIMIT:
				return false
	var r := _radius(kind)
	if is_inside_tree():
		for node in get_tree().get_nodes_in_group(&"structure"):
			var n3 := node as Node3D
			if n3 == null or not is_instance_valid(n3):
				continue
			var other_kind := String(n3.get_meta(&"kind", ""))
			var rr := r + _radius(other_kind)
			# 不在树里的节点读 global_position 会被引擎报错，退回 local
			var op := n3.global_position if n3.is_inside_tree() else n3.position
			var dd := Vector2(op.x - p.x, op.z - p.z).length()
			if dd <= rr:
				return false
	return true

# ---------------------------------------------------------------- 输入
func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var ke := event as InputEventKey
		if not ke.pressed or ke.echo:
			return
		if ke.physical_keycode == KEY_B:
			_cycle_kind()
			get_viewport().set_input_as_handled()
		elif ke.physical_keycode == KEY_X and kind == "":
			# 拆除只在非建造模式下响应：建造中按 X 不该把刚看好的选址旁边的东西拆了。
			_demolish_nearest()
			get_viewport().set_input_as_handled()
		elif ke.physical_keycode == KEY_ESCAPE and kind != "":
			_exit_mode()
			get_viewport().set_input_as_handled()
		return
	if not (event is InputEventMouseButton):
		return
	var mb := event as InputEventMouseButton
	# 左键确认放置（契约 §11：鼠标左键归 tools 砍树，但建造模式下必须先吃下这次点击，
	# 否则同一帧会既盖房子又挥斧头）
	if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT and kind != "":
		get_viewport().set_input_as_handled()
		_try_place()

func _cycle_kind() -> void:
	if kind == "":
		toggle_mode(String(CYCLE_ORDER[0]))
		return
	var i := CYCLE_ORDER.find(kind)
	if i < 0 or i + 1 >= CYCLE_ORDER.size():
		toggle_mode("")
		return
	toggle_mode(String(CYCLE_ORDER[i + 1]))

func _try_place() -> void:
	if kind == "":
		return
	# 位置可能在两次 _process 之间变了（玩家在走），落地前重算一次
	_place_pos = _target_pos()
	_valid = _check_legal(_place_pos)
	if not _valid:
		_emit_notice("这里不能建")
		return
	if not _pay(kind):
		_emit_notice("材料不足")
		return
	var node := spawn_structure(kind, _place_pos, _player_yaw())
	if node == null:
		_refund(kind)
		return
	# 玩家亲手放的建筑必须打标：读档时 load_state 只清理带 player_built/from_save 的节点，
	# 漏打的话旧世界里的建筑不会被清掉，而存档又重建一遍 —— 同一位置出现两座。
	node.set_meta(&"player_built", true)
	_built.append({"kind": kind, "x": _place_pos.x, "z": _place_pos.z, "yaw": _player_yaw()})
	_play("build", _place_pos)
	placed.emit(kind, _place_pos)
	if kind == "shelter":
		_quest_notify("shelter_built")
	if kind == "furnace":
		_quest_notify("furnace_built")

## 造一个实体建筑并挂到 current_scene（load_state 也复用它，不扣材料）
func spawn_structure(k: String, pos: Vector3, yaw: float = 0.0) -> Node3D:
	if not BUILD_DEFS.has(k):
		return null
	var cs := _current_scene()
	var root := Node3D.new()
	root.name = "%s_%d" % [k, int(Time.get_ticks_usec() % 100000)]
	root.set_meta(&"kind", k)
	root.position = pos
	root.rotation.y = yaw
	# 石炉把玩法脚本挂在**根节点**上：子节点几何不参与交互判定，
	# 玩家点炉身/炉口时由 interactor._resolve() 向上找到这个根。
	if k == "furnace":
		root.set_script(FURNACE)
	# 棚屋/木箱同理：脚本挂在根节点，交互器点到 GLB 的任意子网格都会向上找到这里。
	if k == "shelter":
		root.set_script(SHELTER)
	if k == "chest":
		root.set_script(CHEST)
	_build_shape(root, k, null)
	# 篝火：几何只是壳，玩法（点燃 / 光 / 粒子 / 烧尽）挂在子节点上。
	# setup 必须在进树之前调（campfire.gd 的 _ready 会按 prompt/max_distance 建灯与粒子）。
	if k == "campfire":
		var cf = CAMPFIRE.new()
		cf.name = "Campfire"
		cf.setup({}, 1.0)
		root.add_child(cf)
	add_structure_collision(root, k)
	root.add_to_group(&"structure")
	# 工作台额外进自己的组：tools.gd 靠这个组做「站在工作台附近」判定，
	# 不去猜它叫什么名字、也不去翻 structure 组里的 meta（那样耦合更贵）
	if k == "workbench":
		root.add_to_group(&"workbench")
	# P0：棚屋/木箱/栅栏各自进一个语义组，供 survival、quest、AI/调试按行为取用，
	# 不再靠「扫 structure 组再猜 kind」。栅栏没有玩法脚本，碰撞本身就是它的功能。
	if k == "shelter":
		root.add_to_group(&"shelter")
	if k == "chest":
		root.add_to_group(&"chest")
	if k == "fence":
		root.add_to_group(&"barrier")
	# 也进 interactable 组：棚屋/木箱/石炉/工作台/篝火都能被准星点到并拿到提示。
	# 其中木箱与石炉挂了玩法脚本；棚屋的脚本只提供屋檐提示与 shelter 组。
	if k == "chest" or k == "campfire" or k == "shelter" or k == "workbench" or k == "furnace":
		root.add_to_group(&"interactable")
	if cs == null:
		# 不在树里（验证脚本）：不 add_child，直接返回，调用方自己决定
		root.free()
		return null
	cs.add_child(root)
	return root

# ---------------------------------------------------------------- 材质
func _mat(col: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = 0.92
	m.metallic = 0.0
	return m

func _mat_shared(col: Color) -> StandardMaterial3D:
	# 同一种颜色的方块共用一个材质：一座棚屋 5 块木头，各建一份会多出 5 份资源
	if _mat_cache.has(col):
		return _mat_cache[col]
	var m := _mat(col)
	_mat_cache[col] = m
	return m

var _mat_cache: Dictionary = {}

# ---------------------------------------------------------------- 几何构建
## 预览与实体共用：mat 为 null 时用按颜色缓存的实体材质，否则全用预览材质
func _build_shape(root: Node3D, k: String, mat: Material) -> void:
	# P2：优先用外部 GLB。预览材质直接盖在模型所有网格上，几何与落地完全一致。
	if _attach_model(root, k, mat):
		if k == "furnace" and mat == null:
			_build_furnace_effects(root)
		return
	match k:
		"campfire":
			_build_campfire(root, mat)
		"shelter":
			_build_shelter(root, mat)
		"chest":
			_build_chest(root, mat)
		"fence":
			_build_fence(root, mat)
		"workbench":
			_build_workbench(root, mat)
		"furnace":
			_build_furnace(root, mat)

## 载入 assets/craft 的建筑 GLB。失败返回 false，交给旧的代码体块兜底。
## 顶点色是这套资产的颜色来源：GLB 自带的 StandardMaterial3D 若没开
## vertex_color_use_as_albedo，在 Godot 里会一律读成灰白——必须在实例化后统一修。
func _attach_model(root: Node3D, k: String, mat: Material) -> bool:
	if not BUILD_MODELS.has(k):
		return false
	var path := "%s/%s.glb" % [CRAFT_DIR, String(BUILD_MODELS[k])]
	if not ResourceLoader.exists(path):
		return false
	var packed := load(path) as PackedScene
	if packed == null:
		return false
	var inst := packed.instantiate() as Node3D
	if inst == null:
		return false
	inst.name = "Model"
	var vmat := StandardMaterial3D.new()
	vmat.vertex_color_use_as_albedo = true
	vmat.vertex_color_is_srgb = false
	vmat.roughness = 0.96
	vmat.metallic = 0.0
	vmat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	vmat.cull_mode = BaseMaterial3D.CULL_BACK
	for node in inst.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		mi.material_override = mat if mat != null else vmat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	root.add_child(inst)
	return true

func _add_box(root: Node3D, size: Vector3, pos: Vector3, mat: Material,
		col: Color, rot: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var bm := BoxMesh.new()
	bm.size = size
	var mi := MeshInstance3D.new()
	mi.mesh = bm
	mi.position = pos
	mi.rotation = rot
	mi.material_override = mat if mat != null else _mat_shared(col)
	root.add_child(mi)
	return mi

func _add_cyl(root: Node3D, radius: float, height: float, pos: Vector3, mat: Material,
		col: Color) -> MeshInstance3D:
	var cm := CylinderMesh.new()
	cm.top_radius = radius * 0.85
	cm.bottom_radius = radius
	cm.height = height
	cm.radial_segments = 8
	cm.rings = 1
	var mi := MeshInstance3D.new()
	mi.mesh = cm
	mi.position = pos
	mi.material_override = mat if mat != null else _mat_shared(col)
	root.add_child(mi)
	return mi

## 篝火：8 块石头绕圈 + 中间交叉的细木棍。不加碰撞（玩家要能走近去点火）
func _build_campfire(root: Node3D, mat: Material) -> void:
	for i in range(8):
		var a := TAU * float(i) / 8.0
		var sz := Vector3(0.34, 0.22, 0.26)
		_add_box(root, sz, Vector3(cos(a) * 0.62, 0.09, sin(a) * 0.62), mat,
			STONE_COLOR, Vector3(0.0, a, 0.0))
	# 木棍交叉成井字：三根斜放，比「一堆直棍」更像真点过火
	for i in range(3):
		var a2 := TAU * float(i) / 3.0 + 0.4
		_add_box(root, Vector3(0.09, 0.09, 0.78),
			Vector3(cos(a2) * 0.06, 0.16 + 0.02 * float(i), sin(a2) * 0.06), mat,
			WOOD_DARK, Vector3(0.0, a2, 0.20))

## 棚屋：4 根柱子 + 一块倾斜 20° 的屋顶。柱子和屋顶都要碰撞，但中间是空的
func _build_shelter(root: Node3D, mat: Material) -> void:
	var hw := 1.35
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_add_cyl(root, 0.11, 1.75, Vector3(sx * hw, 0.875, sz * hw), mat, WOOD_COLOR)
	# 顶梁：屋顶斜 20°，不加梁会觉得屋顶是浮着的
	_add_box(root, Vector3(hw * 2.0 + 0.30, 0.14, 0.16), Vector3(0.0, 1.78, -hw), mat, WOOD_DARK)
	_add_box(root, Vector3(hw * 2.0 + 0.30, 0.14, 0.16), Vector3(0.0, 1.78, hw), mat, WOOD_DARK)
	var roof := _add_box(root, Vector3(hw * 2.0 + 0.7, 0.12, hw * 2.0 + 0.5),
		Vector3(0.0, 2.05, 0.0), mat, WOOD_DARK, Vector3(deg_to_rad(20.0), 0.0, 0.0))
	roof.name = "Roof"

## 木箱：箱体 + 薄盖 + 前面一块深色锁扣
func _build_chest(root: Node3D, mat: Material) -> void:
	# 箱体 0.8×0.6×0.55（需求给的尺寸），薄盖压在箱体顶面上沿
	_add_box(root, Vector3(0.8, 0.6, 0.55), Vector3(0.0, 0.30, 0.0), mat, WOOD_COLOR)
	_add_box(root, Vector3(0.86, 0.10, 0.61), Vector3(0.0, 0.65, 0.0), mat, WOOD_DARK)
	# 锁扣贴在 +Z 面（正面），朝向跟着建筑朝向走
	_add_box(root, Vector3(0.12, 0.14, 0.04), Vector3(0.0, 0.52, 0.285), mat, IRON_COLOR)

## 栅栏：2 m 长，2 立柱 + 2 横杆
func _build_fence(root: Node3D, mat: Material) -> void:
	for sz in [-1.0, 1.0]:
		_add_box(root, Vector3(0.12, 1.15, 0.12), Vector3(0.0, 0.575, sz * 0.9), mat, WOOD_COLOR)
	for y in [0.45, 0.92]:
		_add_box(root, Vector3(0.07, 0.10, 1.9), Vector3(0.0, float(y), 0.0), mat, WOOD_DARK)

## 工作台：0.9×0.9 台面 + 四条腿 + 台面上两个小工具。
## 高 0.95：低于玩家胸口（1.6），玩家站在旁边能俯视台面 —— 这是「工作台」
## 该有的姿态；再高就成了柜台，抬头看不见上面放了什么。
func _build_workbench(root: Node3D, mat: Material) -> void:
	var hw := 0.45
	# 台面：厚度 0.10，上表面正好落在 0.95（= BUILD_DEFS 的 height）
	_add_box(root, Vector3(0.9, 0.10, 0.9), Vector3(0.0, 0.90, 0.0), mat, WOOD_COLOR)
	# 四条腿往里收 0.06：跟台面边缘齐平的话，远看会像一整块实心木墩
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_add_box(root, Vector3(0.10, 0.85, 0.10),
				Vector3(sx * (hw - 0.06), 0.425, sz * (hw - 0.06)), mat, WOOD_DARK)
	# 腿之间加两根横撑：只有四条腿的话结构上「站不住」，视觉上也像浮着
	_add_box(root, Vector3(0.72, 0.07, 0.07), Vector3(0.0, 0.28, hw - 0.06), mat, WOOD_DARK)
	_add_box(root, Vector3(0.72, 0.07, 0.07), Vector3(0.0, 0.28, -(hw - 0.06)), mat, WOOD_DARK)
	# 台面上的道具：一把斜放的凿子 + 一块石料，让「这是工作台」一眼可辨
	_add_box(root, Vector3(0.30, 0.05, 0.07), Vector3(0.14, 0.98, 0.10), mat,
		IRON_COLOR, Vector3(0.0, 0.45, 0.0))
	_add_box(root, Vector3(0.12, 0.09, 0.12), Vector3(-0.20, 1.00, -0.14), mat,
		STONE_COLOR, Vector3(0.0, 0.6, 0.0))

## 石炉：基座 + 炉身 + 四角壁柱 + 两层石缝腰带 + 肩 + 烟囱。
## 正面（+Z）留一个暗炉口；实际建筑还会挂自发光炉口、点火光和待取铁锭，
## 预览只保留几何（这些玩法件不能出现在绿色半透明预览里）。
func _build_furnace(root: Node3D, mat: Material) -> void:
	# 基座比炉身宽一圈：炉子站在地上要有「压住地面」的落脚，而不是一根竖着的方盒
	_add_box(root, Vector3(1.60, 0.28, 1.60), Vector3(0.0, 0.14, 0.0), mat, FURN_STONE_D)
	# 基座四周散落的碎块：只有一块规整台座会像家具，垫脚碎石才像「从地上砌起来的」
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_add_box(root, Vector3(0.30, 0.16, 0.24),
				Vector3(sx * 0.86, 0.08, sz * 0.62), mat, FURN_STONE_W,
				Vector3(0.0, deg_to_rad(12.0 * sx * sz), 0.0))
	# 炉身：0.28 → 1.78
	_add_box(root, Vector3(1.18, 1.50, 1.18), Vector3(0.0, 1.02, 0.0), mat, FURN_STONE)
	# 四角壁柱，向外探出：远看轮廓不是一块整石，而是一圈砌起来的壁
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_add_box(root, Vector3(0.22, 1.36, 0.22),
				Vector3(sx * 0.585, 0.98, sz * 0.585), mat, FURN_STONE_W)
	# 两道横向石缝：把 1.5 m 的炉身切成三段，近景才有砌石尺度
	for y in [0.62, 1.30]:
		_add_box(root, Vector3(1.30, 0.07, 1.30),
			Vector3(0.0, float(y), 0.0), mat, FURN_STONE_D)
	# 肩与烟囱：炉膛往上收口，烟从细烟囱出去
	_add_box(root, Vector3(1.34, 0.22, 1.34), Vector3(0.0, 1.88, 0.0), mat, FURN_STONE_W)
	_add_box(root, Vector3(0.46, 0.55, 0.46), Vector3(0.0, 2.20, 0.0), mat, FURN_STONE)
	_add_box(root, Vector3(0.58, 0.10, 0.58), Vector3(0.0, 2.50, 0.0), mat, FURN_STONE_D)
	# 炉口：暗色开口 + 石质门楣/门柱 + 底部灰坑
	_add_box(root, Vector3(0.62, 0.60, 0.08), Vector3(0.0, 0.84, 0.60), mat, SOOT_COLOR)
	_add_box(root, Vector3(0.82, 0.10, 0.10), Vector3(0.0, 1.18, 0.61), mat, FURN_STONE_W)
	for sx in [-1.0, 1.0]:
		_add_box(root, Vector3(0.10, 0.62, 0.10),
			Vector3(sx * 0.38, 0.86, 0.61), mat, FURN_STONE_W)
	_add_box(root, Vector3(0.46, 0.16, 0.08), Vector3(0.0, 0.33, 0.61), mat, SOOT_COLOR)
	if mat != null:
		return
	_build_furnace_effects(root)

## 石炉玩法件：炉口自发光、待取铁锭、点火光。几何与它们分离，
## 这样换成 GLB 模型时只要有炉口位置，效果件仍然能挂上去。
func _build_furnace_effects(root: Node3D) -> void:
	var glow_mat := StandardMaterial3D.new()
	# 关键：UNSHADED 模式下最终色直接取 albedo，emission 不参与输出。
	# 之前 albedo 是暗红 (0.22,0.07,0.02)，夜里看炉口就成了一个黑洞；
	# 这里直接把 albedo 设成火色，炉口才会真的「亮」起来。
	glow_mat.albedo_color = Color(1.0, 0.44, 0.14)
	glow_mat.emission_enabled = false
	glow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var glow := _add_box(root, Vector3(0.46, 0.48, 0.016), Vector3(0.0, 0.84, 0.655),
		glow_mat, Color.WHITE)
	glow.material_override = glow_mat
	glow.name = "MouthGlow"
	glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	glow.visible = false
	# 出炉的铁锭摆在炉口下沿：有实体、有金属高光，玩家一眼能看到产物
	var iron_mat := StandardMaterial3D.new()
	iron_mat.albedo_color = Color(0.48, 0.50, 0.54)
	iron_mat.metallic = 0.60
	iron_mat.roughness = 0.30
	var ingot := _add_box(root, Vector3(0.26, 0.09, 0.12), Vector3(0.0, 0.63, 0.69),
		iron_mat, Color.WHITE, Vector3(0.0, 0.0, deg_to_rad(-4.0)))
	ingot.material_override = iron_mat
	ingot.name = "Ingot"
	ingot.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ingot.visible = false
	# 点炉光：不投阴影。能量压到 0.55、位置前移 —— 0.75 且贴着炉口时，
	# 夜里整座炉子会被烧成一块橙色剪影，石头轮廓全丢；现在它只给炉前地面和
	# 炉身下沿染暖，炉口自发光负责「亮」，炉子上半身仍保留冷月光下的石头色。
	var light := OmniLight3D.new()
	light.name = "FireLight"
	light.light_color = Color(1.0, 0.55, 0.26)
	light.omni_range = 3.6
	light.omni_attenuation = 1.6
	light.light_energy = 0.55
	light.light_specular = 0.18
	light.shadow_enabled = false
	light.position = Vector3(0.0, 0.55, 1.55)
	light.visible = false
	root.add_child(light)

# ---------------------------------------------------------------- 碰撞
## campfire 不加碰撞（玩家要能走到火边）；其余各给最小够用的形状。
## 工作台要加：玩家会想站到台面上去，没有碰撞就会一脚踩进地板里穿过去。
func add_structure_collision(root: Node3D, k: String) -> void:
	if k == "campfire":
		return
	var body := StaticBody3D.new()
	match k:
		"shelter":
			# 只碰柱子和屋顶：中间留空，玩家能站进去躲雨。
			# 尺寸跟 P2 模型对齐（柱距 1.45、柱高 1.8、屋面约 1.78~1.90）。
			var hw := 1.45
			for sx in [-1.0, 1.0]:
				for sz in [-1.0, 1.0]:
					var cs := CollisionShape3D.new()
					var b := BoxShape3D.new()
					b.size = Vector3(0.22, 1.80, 0.22)
					cs.shape = b
					cs.position = Vector3(sx * hw, 0.90, sz * hw)
					body.add_child(cs)
			var rc := CollisionShape3D.new()
			var rb := BoxShape3D.new()
			rb.size = Vector3(3.60, 0.20, 3.40)
			rc.shape = rb
			rc.position = Vector3(0.0, 1.86, 0.0)
			body.add_child(rc)
		"chest":
			var cc := CollisionShape3D.new()
			var cb := BoxShape3D.new()
			# 盖住箱体 0.6 + 薄盖 0.10（含盖沿外扩），不然玩家能从箱顶穿过去
			cb.size = Vector3(0.86, 0.72, 0.61)
			cc.shape = cb
			cc.position = Vector3(0.0, 0.36, 0.0)
			body.add_child(cc)
		"fence":
			var fc := CollisionShape3D.new()
			var fb := BoxShape3D.new()
			fb.size = Vector3(0.16, 1.15, 1.9)
			fc.shape = fb
			fc.position = Vector3(0.0, 0.575, 0.0)
			body.add_child(fc)
		"workbench":
			# 台面单独一块（要能站上去），腿不单独建碰撞 ——
			# 台面已经盖住整个 0.9×0.9 投影，腿在里面碰不碰都挨不到人
			var wc := CollisionShape3D.new()
			var wb := BoxShape3D.new()
			wb.size = Vector3(0.9, 0.10, 0.9)
			wc.shape = wb
			wc.position = Vector3(0.0, 0.90, 0.0)
			body.add_child(wc)
			# 腿的碰撞压到「一个矮墩」：玩家贴边走过去会被挡住而不是穿过去
			var lg := CollisionShape3D.new()
			var lb := BoxShape3D.new()
			lb.size = Vector3(0.78, 0.85, 0.78)
			lg.shape = lb
			lg.position = Vector3(0.0, 0.425, 0.0)
			body.add_child(lg)
		"furnace":
			# 炉子是一个整体石砌体：从基座到烟囱顶只给一块碰撞，
			# 不做「炉身 + 烟囱」两段 —— 玩家不可能踩到 2 m 高的烟囱上
			var uc := CollisionShape3D.new()
			var ub := BoxShape3D.new()
			ub.size = Vector3(1.56, 2.55, 1.56)
			uc.shape = ub
			uc.position = Vector3(0.0, 1.275, 0.0)
			body.add_child(uc)
		_:
			root.queue_free()
			return
	root.add_child(body)

# ---------------------------------------------------------------- 材料
func _pay(k: String) -> bool:
	var inv := _inventory()
	if inv == null or not inv.has_method("count_of") or not inv.has_method("take"):
		return false
	var need: Dictionary = BUILD_DEFS[k]["materials"]
	for kind_name in need:
		if int(inv.call("count_of", kind_name)) < int(need[kind_name]):
			return false
	var paid := {}
	for kind_name in need:
		var want := int(need[kind_name])
		var got := int(inv.call("take", kind_name, want))
		paid[kind_name] = got
		if got < want:
			# 中途被别的系统抢走了：把已扣的退回去，不留半截账
			if inv.has_method("add"):
				for kk in paid:
					inv.call("add", kk, int(paid[kk]))
			return false
	return true

func _refund(k: String) -> void:
	var inv := _inventory()
	if inv == null or not inv.has_method("add"):
		return
	var need: Dictionary = BUILD_DEFS[k]["materials"]
	for kind_name in need:
		inv.call("add", kind_name, int(need[kind_name]))

# ---------------------------------------------------------------- 拆除
## X 键：拆掉离玩家最近的自建建筑，返还一半材料。
## 为什么不用「对着建筑按 E」：棚屋要拿来睡觉、木箱要拿来存取、石炉要投料，
## E 已经被这些更高的玩法占用；X 是独立的「破坏性动作」，也避开了误触。
func _demolish_nearest() -> void:
	var target := _demolish_candidate()
	if target == null:
		_emit_notice("附近没有可拆的自建建筑（站到 3.6 m 内按 X）")
		return
	var k := String(target.get_meta(&"kind", ""))
	if not BUILD_DEFS.has(k):
		return
	var inv := _inventory()
	if inv == null or not inv.has_method("add") or not inv.has_method("remaining"):
		_emit_notice("背包不可用，暂时无法拆除")
		return
	var refund := _refund_plan(k)
	var chest_items := {}
	if k == "chest" and target.has_method("storage_counts"):
		var sc = target.call("storage_counts")
		if sc is Dictionary:
			chest_items = (sc as Dictionary).duplicate()
	var need_space := 0
	for kk in refund:
		need_space += int(refund[kk])
	for kk in chest_items:
		need_space += int(chest_items[kk])
	# 箱子里的东西和返还材料都必须能进背包；否则宁可先不拆，也不让资产凭空消失。
	if int(inv.call("remaining")) < need_space:
		_emit_notice("背包空间不够收下箱内物品与返还材料（需 %d 格），先清出空间" % need_space)
		return
	if not chest_items.is_empty() and target.has_method("take"):
		for kk in chest_items:
			# 先取鲜度再 take：take 清空这一叠时会同时删掉鲜度记录，
			# 反过来的话「拆箱」会把箱里的老肉变成刚出炉的新鲜肉。
			var left := -1.0
			if target.has_method("fresh_of"):
				left = float(target.call("fresh_of", kk))
			var n := int(target.call("take", kk, int(chest_items[kk])))
			if n <= 0:
				continue
			inv.call("add", kk, n, left)
	for kk in refund:
		inv.call("add", kk, int(refund[kk]))
	var where := target.global_position if target.is_inside_tree() else target.position
	_forget_built(target)
	target.queue_free()
	# 拆的是木箱时让 HUD 下一帧刷新：那时节点已真正释放，refresh_chest() 会顺手关掉面板。
	if k == "chest" and is_inside_tree():
		var hud := get_tree().get_first_node_in_group(&"hud")
		if hud != null and hud.has_method("refresh_chest"):
			hud.call_deferred("refresh_chest")
	_play("build", where)
	_emit_notice("拆掉%s · 返还 %s" % [String(BUILD_DEFS[k]["name"]), _refund_text(refund)])

## 最近的可拆目标：必须是玩家自建（或读档恢复的）structure。
## 这一条 meta 检查是「不误拆自然物/野外道具」的唯一门禁，别删。
func _demolish_candidate() -> Node3D:
	var p := _player()
	if p == null or not is_inside_tree():
		return null
	var best: Node3D = null
	var best_d := DEMOLISH_REACH
	for node in get_tree().get_nodes_in_group(&"structure"):
		var n3 := node as Node3D
		if n3 == null or not is_instance_valid(n3):
			continue
		if not (bool(n3.get_meta(&"player_built", false)) or bool(n3.get_meta(&"from_save", false))):
			continue
		var d := p.global_position.distance_to(n3.global_position)
		if d <= best_d:
			best_d = d
			best = n3
	return best

## 返还表：每项 floor(成本 × 50%)，至少 1。
func _refund_plan(k: String) -> Dictionary:
	var out := {}
	var need: Dictionary = BUILD_DEFS[k]["materials"]
	for kk in need:
		out[kk] = maxi(1, int(floor(float(need[kk]) * REFUND_RATIO)))
	return out

func _refund_text(refund: Dictionary) -> String:
	var parts: Array = []
	for kk in refund:
		parts.append("%s x%d" % [String(MATERIAL_NAMES.get(String(kk), String(kk))), int(refund[kk])])
	return " · ".join(PackedStringArray(parts))

## 移除本系统记录里与这座建筑对应的一条，避免「拆了但 _built 还记着」导致
## 不在树里（验证脚本）时 placed_count/save 兜底又把它数回来。
func _forget_built(target: Node3D) -> void:
	var k := String(target.get_meta(&"kind", ""))
	var p := target.global_position if target.is_inside_tree() else target.position
	for i in range(_built.size()):
		var e: Dictionary = _built[i]
		if String(e.get("kind", "")) != k:
			continue
		var dx := float(e.get("x", 0.0)) - p.x
		var dz := float(e.get("z", 0.0)) - p.z
		if Vector2(dx, dz).length() <= 0.8:
			_built.remove_at(i)
			return

# ---------------------------------------------------------------- 存档（契约 §7）
func save_state() -> Dictionary:
	var list: Array = []
	if is_inside_tree():
		for node in get_tree().get_nodes_in_group(&"structure"):
			var n3 := node as Node3D
			if n3 == null or not is_instance_valid(n3):
				continue
			var xf := n3.global_transform if n3.is_inside_tree() else n3.transform
			list.append({
				"kind": String(n3.get_meta(&"kind", "")),
				"x": xf.origin.x,
				"z": xf.origin.z,
				"yaw": xf.basis.get_euler().y,
			})
	if list.is_empty():
		list = _built.duplicate(true)
	var out := {"built": list}
	# 炉子有「烧到一半 / 待取铁锭」两种不可丢的状态：只存建筑本体的话，
	# 玩家在冶炼中途存盘再读回来，2 铁 + 1 煤 会凭空消失，炉口还是空的。
	var furnaces := _collect_furnaces()
	if not furnaces.is_empty():
		out["furnaces"] = furnaces
	# P0：木箱里的东西也是玩家资产，必须跟着存档走；否则「存了一箱木头，
	# 读档回家箱子空了」比没有存储更糟。键同样用 x|z。
	var chests := _collect_chests()
	if not chests.is_empty():
		out["chests"] = chests
	return out

## 炉子状态按「x|z」键存：同一格不会有两座炉子，键比实例 id 稳定，也不怕节点重建。
func _collect_furnaces() -> Dictionary:
	var out := {}
	if not is_inside_tree():
		return out
	for n in get_tree().get_nodes_in_group(&"furnace"):
		if not (n is Node3D) or not is_instance_valid(n):
			continue
		var nn := n as Node3D
		if not nn.has_method("save_state"):
			continue
		var st = nn.call("save_state")
		if st is Dictionary:
			out[_furnace_key(nn)] = st
	return out

func _furnace_key(n: Node3D) -> String:
	var p := n.global_position
	return "%07.2f|%07.2f" % [roundf(p.x * 100.0) / 100.0, roundf(p.z * 100.0) / 100.0]

## 木箱状态与炉子同一套键规则；存的是箱子自己的 items 字典。
func _collect_chests() -> Dictionary:
	var out := {}
	if not is_inside_tree():
		return out
	for n in get_tree().get_nodes_in_group(&"chest"):
		if not (n is Node3D) or not is_instance_valid(n):
			continue
		var nn := n as Node3D
		if not nn.has_method("save_state"):
			continue
		var st = nn.call("save_state")
		if st is Dictionary:
			out[_furnace_key(nn)] = st
	return out

func load_state(d: Dictionary) -> void:
	# 先清掉本系统建过的（不碰 world_gen 的营地/村落）、再按存档重建
	if is_inside_tree():
		for node in get_tree().get_nodes_in_group(&"structure"):
			var n3 := node as Node3D
			if n3 == null or not is_instance_valid(n3):
				continue
			if bool(n3.get_meta(&"from_save", false)) or bool(n3.get_meta(&"player_built", false)):
				n3.queue_free()
	_built.clear()
	var cs := _current_scene()
	for e in d.get("built", []):
		if not (e is Dictionary):
			continue
		var dd := e as Dictionary
		var k := String(dd.get("kind", ""))
		if not BUILD_DEFS.has(k):
			continue
		var x := float(dd.get("x", 0.0))
		var z := float(dd.get("z", 0.0))
		var yaw := float(dd.get("yaw", 0.0))
		var y := _terrain_y(cs, x, z) if cs != null else 0.0
		var node := spawn_structure(k, Vector3(x, y, z), yaw)
		if node != null:
			node.set_meta(&"from_save", true)
			node.set_meta(&"player_built", true)
		# 不扣材料（契约 §7：存的只是状态）
		_built.append({"kind": k, "x": x, "z": z, "yaw": yaw})
	# 建筑都重建完后再灌炉子状态：此时每座炉子的 _ready 已经跑过，
	# 火光/铁锭节点已就位，load_state() 能直接改可见性。
	var furnace_states = d.get("furnaces", {})
	if furnace_states is Dictionary and not (furnace_states as Dictionary).is_empty():
		for n in get_tree().get_nodes_in_group(&"furnace"):
			if not (n is Node3D) or not is_instance_valid(n):
				continue
			var nn := n as Node3D
			var key := _furnace_key(nn)
			if (furnace_states as Dictionary).has(key) and nn.has_method("load_state"):
				var st = (furnace_states as Dictionary)[key]
				if st is Dictionary:
					nn.call("load_state", st)
	# 木箱同理：重建成空箱后，再按 x|z 把 items 灌回去。
	var chest_states = d.get("chests", {})
	if chest_states is Dictionary and not (chest_states as Dictionary).is_empty():
		for n in get_tree().get_nodes_in_group(&"chest"):
			if not (n is Node3D) or not is_instance_valid(n):
				continue
			var nn := n as Node3D
			var key := _furnace_key(nn)
			if (chest_states as Dictionary).has(key) and nn.has_method("load_state"):
				var st = (chest_states as Dictionary)[key]
				if st is Dictionary:
					nn.call("load_state", st)

# ---------------------------------------------------------------- 外部服务（全部软引用）
func _current_scene() -> Node:
	if not is_inside_tree():
		return null
	return get_tree().current_scene

func _player() -> Node3D:
	var cs := _current_scene()
	if cs == null:
		return null
	return cs.get_node_or_null("Player") as Node3D

func _player_yaw() -> float:
	var p := _player()
	if p == null:
		return 0.0
	return p.global_rotation.y

## world_gen 同时有 ground_h 与别名 terrain_height_at（契约 §10）；两个都试，
## 都没有就退到 y=0 —— 建造不该因为世界生成器改名而整条链路挂掉。
func _terrain_y(cs: Node, x: float, z: float) -> float:
	if cs == null:
		return 0.0
	if cs.has_method("terrain_height_at"):
		return float(cs.call("terrain_height_at", x, z))
	if cs.has_method("ground_h"):
		return float(cs.call("ground_h", x, z))
	return 0.0

func _radius(k: String) -> float:
	var def: Dictionary = BUILD_DEFS.get(k, {})
	return float(def.get("radius", 1.0))

func _inventory() -> Node:
	if not is_inside_tree():
		return null
	return get_tree().get_first_node_in_group(&"inventory")

func _play(id: String, pos: Vector3 = Vector3.ZERO) -> void:
	if not is_inside_tree():
		return
	var a := get_tree().get_first_node_in_group(&"audio")
	if a != null and a.has_method("play"):
		a.call("play", id, pos)

func _quest_notify(event: String, data: Dictionary = {}) -> void:
	if not is_inside_tree():
		return
	var q := get_tree().get_first_node_in_group(&"quest")
	if q != null and q.has_method("notify"):
		q.call("notify", event, data)

func _emit_notice(t: String) -> void:
	notice.emit(t)

## 鸭子调用：目标没有该方法时返回默认值（契约 §1「缺失即静默降级」）
func call_or_null(obj: Object, method: String, args: Array, dflt: Variant) -> Variant:
	if obj == null or not is_instance_valid(obj) or not obj.has_method(method):
		return dflt
	return obj.callv(method, args)
