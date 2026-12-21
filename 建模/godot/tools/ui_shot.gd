# -*- coding: utf-8 -*-
# tools/ui_shot.gd —— 菜单改版实机截图探针（只读工具，不改工程内任何文件）
#
# 用 --script 跑（GameFlow 见到 --script 就不接管场景，见 game_flow.gd:39）。
# 世界按普通场景挂进 root；关掉世界生成（--ui-nogen）只验 UI，HUD/背包/工具/生存
# 仍是真实节点，数值与物品是真的。
#
# 调用：
#   DISPLAY=:99 $GODOT --path 建模/godot --script res://tools/ui_shot.gd \
#       --resolution 1280x720 -- --out=/abs/shots --ui-nogen
#
# 产出：
#   01_home.png          首页
#   02_focus.png         角色页特写态（默认，按 I）
#   03_manage_armor.png  管理态：选中「胸」装备槽 + 三列候选对比
#   04_cat_all.png       管理态：全部
#   05_cat_equip.png     管理态：装备
#   06_cat_material.png  管理态：材料
#   07_cat_prop.png      管理态：道具（含食物）
#   08_cat_empty.png     管理态：空分类提示
#   09_focus_back.png    真鼠标点背包槽回到特写态
#   10_focus_tab.png     Tab 进管理态再 Tab 回特写（键盘路径）
#   11_hud.png           Esc 关闭后（HUD 恢复）
#   12_catalog.png       图鉴（J）
extends SceneTree

const TAG := "[ui_shot]"
const SIZE := Vector2i(1280, 720)

var _out := ""
var _nogen := false
var _seed := false
var _world: Node = null
var _menu: Node = null
var _home: Control = null
var _loading: CanvasLayer = null
var _chest: Node3D = null
var _frame := 0
var _shot_n := 0
var _steps: Array = []
var _deadline_ms := 0
var _size := SIZE

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			_out = a.trim_prefix("--out=")
		elif a == "--ui-nogen":
			_nogen = true
		elif a == "--seed":
			_seed = true
		elif a.begins_with("--size="):
			var parts := a.trim_prefix("--size=").split("x")
			if parts.size() == 2:
				_size = Vector2i(int(parts[0]), int(parts[1]))
	if _out == "":
		_out = OS.get_user_data_dir().path_join("ui_shot")
	DirAccess.make_dir_recursive_absolute(_out)
	# 照 project.godot 的拉伸设置来：设计画布 1600×900、窗口 1280×720。
	# 这样 _fit_stage 的缩放（s≈1.25）与真实游戏一致，截图才代表玩家看到的排版。
	root.content_scale_size = Vector2i(1600, 900)
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	root.size = _size
	_deadline_ms = Time.get_ticks_msec() + 180000

	var packed: PackedScene = load("res://scenes/world.tscn")
	if packed == null:
		printerr("%s WORLD_LOAD_FAIL" % TAG)
		quit(4)
		return
	_world = packed.instantiate()
	if _nogen:
		# 根脚本一摘，地形不再生成；子节点（HUD / 背包 / 工具 / 生存 / MenuUI）照常建。
		_world.set_script(null)
		print("%s NOTE world_gen disabled (--ui-nogen)" % TAG)
	root.add_child(_world)
	_menu = _world.get_node_or_null("MenuUI")
	if _menu == null:
		printerr("%s MENU_MISSING" % TAG)
		quit(3)
		return
	if _seed:
		_seed_items()

	_steps = [
		{"at": 2, "home": true},
		{"at": 8, "shot": "01_home.png"},
		{"at": 10, "free_home": true},
		{"at": 12, "key": KEY_I},
		{"at": 18, "shot": "02_focus.png"},
		{"at": 20, "slot": "body"},
		{"at": 28, "shot": "03_slot.png"},
		{"at": 30, "cand": true},
		{"at": 34, "shot": "03b_cand.png"},
		{"at": 36, "filter": "equip"},
		{"at": 38, "shot": "04_equip.png"},
		{"at": 40, "filter": "all"},
		{"at": 42, "pick": "wood"},
		{"at": 48, "shot": "05_item.png"},
		{"at": 50, "hotbar": 0},
		{"at": 52, "report": true},
		{"at": 54, "shot": "05b_hotbar.png"},
		{"at": 56, "biome": "snow"},
		{"at": 62, "shot": "06_snow.png"},
		{"at": 64, "biome": "desert"},
		{"at": 70, "shot": "07_desert.png"},
		{"at": 72, "biome": "mine"},
		{"at": 78, "shot": "08_mine.png"},
		{"at": 80, "biome": "plain"},
		{"at": 86, "shot": "09_plain.png"},
		{"at": 88, "biome": "lake"},
		{"at": 91, "shot": "20_lake.png"},
		{"at": 93, "biome": "plain"},
		{"at": 96, "shot": "21_plain.png"},
		{"at": 98, "biome": "forest"},
		{"at": 101, "shot": "22_forest.png"},
		{"at": 103, "biome": "highland"},
		{"at": 106, "shot": "23_highland.png"},
		{"at": 108, "biome": "snow"},
		{"at": 111, "shot": "24_snow.png"},
		{"at": 113, "biome": "desert"},
		{"at": 116, "shot": "25_desert.png"},
		{"at": 118, "biome": "mine"},
		{"at": 121, "shot": "26_mine.png"},
		{"at": 124, "biome": "plain"},
		{"at": 126, "key": KEY_ESCAPE},
		{"at": 130, "shot": "10_hud.png"},
		{"at": 134, "key": KEY_J},
		{"at": 142, "shot": "11_catalog.png"},
		{"at": 144, "key": KEY_ESCAPE},
		{"at": 146, "craft": true},
		{"at": 150, "shot": "12_craft.png"},
		{"at": 152, "craft_close": true},
		{"at": 154, "chest": true},
		{"at": 158, "shot": "13_chest.png"},
		{"at": 160, "chest_close": true},
		{"at": 162, "loading": true},
		{"at": 166, "shot": "14_loading.png"},
		{"at": 168, "free_loading": true},
		{"at": 170, "death": true},
		{"at": 174, "shot": "15_death.png"},
		{"at": 178, "quit": true},
	]

func _process(_delta: float) -> bool:
	_frame += 1
	if _frame == 2:
		_hide_overlay()
	for s in _steps:
		if int(s.get("at", -1)) != _frame:
			continue
		if s.has("key"):
			_key(s["key"])
		if s.has("home"):
			_build_home()
		if s.has("free_home"):
			if _home != null:
				_home.queue_free()
				_home = null
			var hud0 := _world.get_node_or_null("HUD")
			if hud0 is CanvasLayer:
				(hud0 as CanvasLayer).visible = true
			var mm0 := _world.get_node_or_null("Minimap")
			if mm0 is CanvasLayer:
				(mm0 as CanvasLayer).visible = true
		if s.has("chest"):
			# 木箱面板：造一个真实 chest.gd 节点（12 格容量），塞两叠物品后开面板。
			var sc2: GDScript = load("res://scripts/play/chest.gd")
			_chest = sc2.new()
			_world.add_child(_chest)
			_chest.set("items", {"wood": 6, "stone": 4})
			var hud3 := _world.get_node_or_null("HUD")
			if hud3 != null:
				hud3.call("toggle_chest", _chest)
		if s.has("chest_close"):
			var hud4 := _world.get_node_or_null("HUD")
			if hud4 != null and hud4.get("_chest_open") == true:
				hud4.call("_close_chest")
		if s.has("loading"):
			_build_loading()
		if s.has("free_loading"):
			if _loading != null:
				_loading.queue_free()
				_loading = null
		if s.has("craft"):
			var hud1 := _world.get_node_or_null("HUD")
			if hud1 != null:
				hud1.call("_toggle_craft")
		if s.has("craft_close"):
			var hud2 := _world.get_node_or_null("HUD")
			if hud2 != null and hud2.get("_craft_open") == true:
				hud2.call("_toggle_craft")
		if s.has("death"):
			var hud := _world.get_node_or_null("HUD")
			if hud != null:
				var d = hud.get("_death")
				if d is Control:
					(d as Control).visible = true
		if s.has("slot"):
			# 点某个装备槽：进管理态 + 选中该槽（详情栏出「当前 vs 同类候选」）。
			var pg0 = (_menu.get("_pages") as Dictionary).get("character", null)
			if pg0 != null and pg0.has_method("select_slot"):
				pg0.call("select_slot", String(s["slot"]))
				pg0.call("set_manage", true)
				print("%s SLOT %s manage=%s" % [TAG, String(s["slot"]),
						str(pg0.call("is_manage"))])
		if s.has("filter"):
			var pg1 = (_menu.get("_pages") as Dictionary).get("character", null)
			if pg1 != null and pg1.has_method("set_filter"):
				pg1.call("set_filter", String(s["filter"]))
		if s.has("pick"):
			# 选一件背包物品：详情栏切成物品详情（工具会出真装备按钮）。
			var pg2 = (_menu.get("_pages") as Dictionary).get("character", null)
			if pg2 != null and pg2.has_method("select_item"):
				pg2.call("select_item", String(s["pick"]))
		if s.has("purge_prop"):
			# 空分类图：把「道具」（食物 / 水袋 / 陶罐）从运行时背包里取走，再刷新筛选。
			var inv2 := _world.get_node_or_null("Inventory")
			if inv2 == null:
				inv2 = get_first_node_in_group(&"inventory")
			var removed := 0
			if inv2 != null:
				for id_v in ItemDB.ORDER:
					var id := String(id_v)
					if BagFilter.kind(id) != "prop":
						continue
					var n := int(inv2.call("count_of", id))
					if n > 0:
						removed += int(inv2.call("take", id, n))
			var pg3 = (_menu.get("_pages") as Dictionary).get("character", null)
			if pg3 != null and pg3.has_method("set_filter"):
				pg3.call("set_filter", "prop")
			print("%s PURGE prop removed=%d" % [TAG, removed])
		if s.has("report"):
			var tl0 := _world.get_node_or_null("Tools")
			print("%s REPORT equipped=%s" % [TAG,
					String(tl0.get("equipped")) if tl0 != null else "?"])
		if s.has("cand"):
			# 真鼠标点「候选名字」：轮换到下一件同类备件。
			var pgc = (_menu.get("_pages") as Dictionary).get("character", null)
			if pgc != null:
				var cb = pgc.get("_cand_btn")
				if cb is Control:
					_click_control(cb)
		if s.has("hotbar"):
			# 真鼠标点顶部快捷栏某一格：验证命中测试与换手反馈。
			var pgh = (_menu.get("_pages") as Dictionary).get("character", null)
			if pgh != null:
				var cells = pgh.get("_hotbar_cells")
				var idx := int(s["hotbar"])
				if cells is Array and idx < (cells as Array).size():
					_click_control((cells as Array)[idx]["btn"])
				var tl := _world.get_node_or_null("Tools")
				print("%s HOTBAR %d equipped=%s" % [TAG, idx,
						String(tl.get("equipped")) if tl != null else "?"])
		if s.has("biome"):
			# B 版：换群落配色 + 顶部 242×38 浮条（1.8 s 后淡出）。
			var pg5 = (_menu.get("_pages") as Dictionary).get("character", null)
			if pg5 != null and pg5.has_method("set_biome"):
				pg5.call("set_biome", String(s["biome"]))
				if pg5.has_method("show_biome_toast"):
					pg5.call("show_biome_toast")
				print("%s BIOME %s" % [TAG, String(s["biome"])])
		if s.has("click_belt"):
			# 真鼠标点第 8 槽（背包槽）：装备带固定不动，验证命中测试与开合。
			_click_belt("bag", "")
		if s.has("click_slot"):
			# 真鼠标点某个护甲槽：命中 → 选中该位 + 进管理态（详情出候选对比）。
			_click_belt("slot", String(s["click_slot"]))
		if s.has("shot"):
			_grab(String(s["shot"]))
		if s.has("quit"):
			print("%s DONE shots=%d out=%s" % [TAG, _shot_n, _out])
			quit(0)
			return true
	if Time.get_ticks_msec() > _deadline_ms:
		printerr("%s TIMEOUT shots=%d" % [TAG, _shot_n])
		quit(6)
		return true
	return false

## 首页：probe 带 user args，Home._ready 会主动跳过构建；这里直接调 _build() 出图。
func _build_home() -> void:
	var packed: PackedScene = load("res://scenes/home.tscn")
	if packed == null:
		printerr("%s HOME_LOAD_FAIL" % TAG)
		return
	_home = packed.instantiate()
	root.add_child(_home)
	# CanvasLayer 永远画在普通 Control 之上：拍首页时先把 HUD / 小地图收起来。
	var hud := _world.get_node_or_null("HUD")
	if hud is CanvasLayer:
		(hud as CanvasLayer).visible = false
	var mm := _world.get_node_or_null("Minimap")
	if mm is CanvasLayer:
		(mm as CanvasLayer).visible = false
	if _home.get_child_count() == 0:
		_home.call("_build")
		_home.call("_refresh_saves")

## 加载页：该页目前没有被 GameFlow 实例化，这里手动建一份看排版。
func _build_loading() -> void:
	var sc: GDScript = load("res://scripts/ui/loading_overlay.gd")
	_loading = sc.new()
	root.add_child(_loading)
	_loading.call("_build")
	var t = _loading.get("_title")
	if t is Label:
		(t as Label).text = "正在生成世界… 62%"
	var bar = _loading.get("_bar")
	if bar is ProgressBar:
		(bar as ProgressBar).value = 0.62
	var hint = _loading.get("_hint")
	if hint is Label:
		(hint as Label).text = "植被 · 正在铺草与树"

func _hide_overlay() -> void:
	var overlay := root.get_node_or_null("LoadingOverlay")
	if overlay is CanvasLayer:
		(overlay as CanvasLayer).visible = false

## 真鼠标点顶部装备带里的某一格（bag / 某护甲位）：画布坐标 → 窗口坐标乘 content_scale。
## 装备带固定在顶部、两个模式都不缩放，所以这个坐标在特写/管理态都成立。
## 真鼠标点任意 Control：画布坐标 → 窗口坐标按 content_scale 折算。
func _click_control(c: Control) -> void:
	var canvas_p: Vector2 = c.get_global_rect().get_center()
	var win := root.size
	var cs := Vector2(win) / Vector2(root.content_scale_size)
	var p := canvas_p * cs.x
	for pressed in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = pressed
		ev.position = p
		ev.global_position = p
		Input.parse_input_event(ev)
	print("%s CLICK canvas=%s win=%s" % [TAG, canvas_p, p])

func _click_belt(kind: String, slot: String) -> void:
	var page = (_menu.get("_pages") as Dictionary).get("character", null)
	if page == null:
		return
	var cell = page.get("_bag_cell") if kind == "bag" else null
	if kind == "slot":
		var cells = page.get("_armor_cells")
		if cells is Dictionary:
			cell = (cells as Dictionary).get(slot, null)
	if not (cell is Control):
		printerr("%s BELT_%s_MISSING" % [TAG, kind])
		return
	var canvas_p: Vector2 = (cell as Control).get_global_rect().get_center()
	var win := root.size
	var cs := Vector2(win) / Vector2(root.content_scale_size)
	var p := canvas_p * cs.x
	for pressed in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = pressed
		ev.position = p
		ev.global_position = p
		Input.parse_input_event(ev)
	Input.flush_buffered_events()
	print("%s CLICK belt_%s%s canvas=%s win=%s manage=%s sel=%s" % [TAG, kind,
			("" if slot == "" else "(" + slot + ")"), canvas_p, p,
			str(page.call("is_manage")), str(page.get("_selected_slot"))])

## 只给截图播种：往运行时背包/工具里发一点真实物品，让 5×9 网格与七个着装槽
## 不是空的。故意不发鞋与行囊：留出「空槽 / 未装备」这两种状态给截图。
## 身体发两档（草 / 兽皮），兽皮自动穿在身上，草甲成为同类候选。
## 跑完不存档，磁盘上的工程与存档都不受影响。
func _seed_items() -> void:
	var inv := _world.get_node_or_null("Inventory")
	if inv == null:
		inv = get_first_node_in_group(&"inventory")
	if inv != null and inv.has_method("add"):
		# 先放 4 件「道具」（食物 / 水袋 / 陶罐），保证道具分类非空；
		# 再补 12 件材料，总负重 16/20 仍在容量内。
		for id in ["berries", "mushrooms", "waterskin", "clay_pot"]:
			inv.call("add", id, 1)
		var total := 0
		for id in ItemDB.ORDER:
			var cat := ItemDB.category(String(id))
			if cat == "tool" or cat == "armor" or cat == "building":
				continue
			if cat != "material":
				continue
			if total >= 12:
				break
			inv.call("add", String(id), 3)
			total += 3
	var tl := _world.get_node_or_null("Tools")
	if tl == null:
		tl = get_first_node_in_group(&"tools")
	if tl != null and tl.has_method("add_tool"):
		for id in ["straw_hood", "straw_vest", "hide_vest", "iron_vest", "obsidian_vest",
				"straw_wraps", "straw_pads", "straw_bracers", "straw_belt", "stone_axe", "torch",
				"straw_shoes", "hide_shoes", "iron_shoes", "obsidian_shoes"]:
			tl.call("add_tool", id)
		if tl.has_method("equip"):
			tl.call("equip", "stone_axe")
	print("%s NOTE seeded inventory/tools" % TAG)

func _key(code: Key) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = true
	Input.parse_input_event(ev)
	var up := InputEventKey.new()
	up.keycode = code
	up.physical_keycode = code
	up.pressed = false
	Input.parse_input_event(up)
	print("%s KEY %s" % [TAG, OS.get_keycode_string(code)])

## 抓上一帧的画面：_process 在绘制之前跑，纹理里是上一次画完的结果。
func _grab(name: String) -> void:
	var vp: Viewport = root
	var tex := vp.get_texture()
	if tex == null:
		printerr("%s SHOT_NO_TEX %s" % [TAG, name])
		return
	var img := tex.get_image()
	if img == null:
		printerr("%s SHOT_NO_IMG %s" % [TAG, name])
		return
	# 画布是 1600×900 设计分辨率，窗口 1280×720：取到的图就是窗口尺寸。
	if img.get_width() != _size.x or img.get_height() != _size.y:
		img.resize(_size.x, _size.y, Image.INTERPOLATE_BILINEAR)
	var path := _out.path_join(name)
	var err := img.save_png(path)
	if err != OK:
		printerr("%s SHOT_FAIL %s err=%d" % [TAG, path, err])
		return
	_shot_n += 1
	var f := FileAccess.open(path, FileAccess.READ)
	var nbytes := f.get_length() if f != null else -1
	print("%s SHOT %s %dx%d bytes=%d" % [TAG, path, img.get_width(), img.get_height(), nbytes])
