# -*- coding: utf-8 -*-
## 全屏菜单壳（2026-12-16「纸墨」）：
## - I = 角色页 + 底部背包抽屉；J = 图鉴。两页各自独占整屏。
## - 世界压一层暗幕，上面铺一张 1240×720 的浅色纸面；页面画在纸上。
## - 设计画布仍是 1240×720，整块按窗口「填满」缩放。
## - Esc / 再按 I(J) 关闭；关闭时恢复 HUD、小地图、鼠标与角色输入。
##
## 设计边界（沿用上一版）：
## - 世界不暂停；打开时只停角色物理、把鼠标放出来。
## - 工具在 tools._owned，物品在 inventory.counts；本菜单只读，不反向写数据。
## - I/J/P 由本节点在 _input 阶段吃掉，hud.gd 的旧 I 背包不会同时打开。
extends CanvasLayer

const CATALOG_PAGE := preload("res://scripts/ui/catalog_page.gd")
const CHARACTER_PAGE := preload("res://scripts/ui/character_page.gd")

## 设计画布：两页仍按 1240×720 排坐标，外壳负责整体缩放与居中。
const STAGE := Vector2(1240, 720)
## 压暗幕：把世界退成背景，纸面浮在上面。
const VEIL := Color(0.070, 0.060, 0.045, 0.78)

## 两页各自独占整屏，不再有页签：「I 角色 / J 图鉴」。
const PAGE_IDS := ["catalog", "character"]

var _root: Control
var _stage: Control
var _sheet: Panel
var _backdrop: ColorRect
var _page_host: Control
var _pages := {}
var _tab := "character"
var _is_open := false
## 页面改为首次打开时再建：构建耗时近 1 s，而绝大多数玩家开局不会先开菜单。
var _pages_built := false

var _inventory: Node
var _tools: Node
var _survival: Node
var _building: Node
var _cooking: Node
var _day: Node
var _quest: Node
var _hud: Node
var _minimap: CanvasLayer
var _player: Node3D

var _mouse_before := Input.MOUSE_MODE_VISIBLE
var _player_physics_before := true
var _player_unhandled_before := true
var _hud_craft_before := false
var _hud_visible_before := true
var _minimap_visible_before := true
var _open_tick := 0.0

func _ready() -> void:
	layer = 20
	_bind_services()
	_build_shell()
	_bind_signals()
	visible = false
	get_viewport().size_changed.connect(_fit_stage)
	call_deferred("_fit_stage")
	call_deferred("_read_cmdline")

## 首次打开菜单时才建页面（启动期省掉这部分 UI 构建）。
func _ensure_pages() -> void:
	if _pages_built:
		return
	_pages_built = true
	_build_pages()

func _bind_services() -> void:
	_inventory = get_tree().get_first_node_in_group(&"inventory")
	_tools = get_tree().get_first_node_in_group(&"tools")
	_survival = get_tree().get_first_node_in_group(&"survival")
	_building = get_tree().get_first_node_in_group(&"building")
	_cooking = get_tree().get_first_node_in_group(&"cooking")
	_day = get_tree().get_first_node_in_group(&"day_night")
	_quest = get_tree().get_first_node_in_group(&"quest")
	_player = get_tree().get_first_node_in_group(&"player") as Node3D
	var host := get_parent()
	if host != null:
		_hud = host.get_node_or_null("HUD")
		_minimap = host.get_node_or_null("Minimap") as CanvasLayer

func get_inventory() -> Node:
	return _inventory

func get_tools() -> Node:
	return _tools

func get_survival() -> Node:
	return _survival

func get_building() -> Node:
	return _building

func get_cooking() -> Node:
	return _cooking

func get_day() -> Node:
	return _day

func get_quest() -> Node:
	return _quest

## 外壳：一层压暗幕 + 一张 1240×720 纸面 + 页面层。纸面不带投影，靠纸色和世界分开。
func _build_shell() -> void:
	_root = Control.new()
	_root.name = "MenuRoot"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)
	_root.theme = UITheme.make_theme()

	_backdrop = ColorRect.new()
	_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_backdrop.color = VEIL
	_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.add_child(_backdrop)

	_stage = Control.new()
	_stage.name = "Stage"
	_stage.size = STAGE
	_stage.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_stage)

	# 纸面：整块设计画布铺底，页面不再各自画背景。
	_sheet = Panel.new()
	_sheet.name = "Sheet"
	_sheet.position = Vector2.ZERO
	_sheet.size = STAGE
	_sheet.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_sheet.add_theme_stylebox_override("panel", UITheme.sheet_style())
	_stage.add_child(_sheet)
	UITheme.add_grain(_sheet, Rect2(Vector2.ZERO, STAGE), UITheme.GRAIN_ALPHA)
	UITheme.make_rule(_sheet, Vector2(0, 0), Vector2(STAGE.x, 2),
			Color(UITheme.BRASS.r, UITheme.BRASS.g, UITheme.BRASS.b, 0.45))

	_page_host = Control.new()
	_page_host.name = "Pages"
	_page_host.position = Vector2.ZERO
	_page_host.size = STAGE
	# 必须是 IGNORE：它铺满画布，PASS 时会把整页的空白也吃进拾取，
	# 父级 IGNORE 不影响页面内部的按钮/格子（子节点各自参与拾取）。
	_page_host.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stage.add_child(_page_host)

func _build_pages() -> void:
	var catalog: Control = CATALOG_PAGE.new()
	catalog.name = "CatalogPage"
	catalog.position = Vector2.ZERO
	catalog.size = STAGE
	_page_host.add_child(catalog)
	catalog.setup(self)
	_pages["catalog"] = catalog

	var character: Control = CHARACTER_PAGE.new()
	character.name = "CharacterPage"
	character.position = Vector2.ZERO
	character.size = STAGE
	_page_host.add_child(character)
	character.setup(self)
	_pages["character"] = character

	for id in PAGE_IDS:
		(_pages[id] as Control).visible = id == _tab
		(_pages[id] as Control).set_process(id == _tab)

func _bind_signals() -> void:
	if _inventory != null and _inventory.has_signal("changed"):
		_inventory.changed.connect(_on_data_changed)
	if _tools != null and _tools.has_signal("changed"):
		_tools.changed.connect(_on_data_changed)
	if _survival != null and _survival.has_signal("changed"):
		_survival.changed.connect(_on_survival_changed)

func _on_data_changed(_a = null, _b = null, _c = null, _d = null) -> void:
	if not _is_open:
		return
	if _tab == "catalog" and _pages.has("catalog"):
		(_pages["catalog"] as Control).call("refresh")
	elif _tab == "character" and _pages.has("character"):
		(_pages["character"] as Control).call("refresh")

func _on_survival_changed(_a = null, _b = null, _c = null, _d = null) -> void:
	if not _is_open:
		return
	if _tab == "character" and _pages.has("character"):
		# 生存四轴每 tick 都在抖，只刷读数，不重建背包
		(_pages["character"] as Control).call("refresh_stats")

func open_page(id: String) -> void:
	if not PAGE_IDS.has(id):
		return
	_ensure_pages()
	if _survival != null and _survival.has_method("is_dead") and bool(_survival.call("is_dead")):
		return
	if not _is_open:
		_is_open = true
		visible = true
		_store_and_lock()
		_close_other_ui()
		_hide_world_ui()
		_mouse_before = Input.mouse_mode
		if DisplayServer.get_name() != "headless":
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		_sfx("ui_open")
	elif _tab != id:
		# 两页之间直接翻页：不给页签，换页只靠 I / J
		_sfx("ui_close")
	_tab = id
	_show_tab(id)
	if _pages.has(id):
		(_pages[id] as Control).call("refresh")
	# 每次打开角色页都从「特写」这一态开始：管理态不跨会话记忆。
	if id == "character" and _pages.has("character"):
		var page := _pages["character"] as Control
		if page.has_method("set_manage"):
			page.call("set_manage", false, true)

func _store_and_lock() -> void:
	if _player != null:
		_player_physics_before = _player.is_physics_processing()
		_player_unhandled_before = _player.is_processing_unhandled_input()
		_player.set_physics_process(false)
		_player.set_process_unhandled_input(false)

func _restore_player() -> void:
	if _player == null:
		return
	_player.set_physics_process(_player_physics_before)
	_player.set_process_unhandled_input(_player_unhandled_before)

func _close_other_ui() -> void:
	if _hud != null:
		if _hud.has_method("close_craft"):
			_hud.call("close_craft")
		if _hud.has_method("close_bag"):
			_hud.call("close_bag")
	if _building != null and _building.has_method("exit_build_mode"):
		_building.call("exit_build_mode")

## 全屏菜单期间收起常驻 HUD（任务板 / 状态条 / 快捷栏都在 HUD 这个 CanvasLayer 里）
## 与小地图；关闭时恢复打开前的可见状态。
func _hide_world_ui() -> void:
	if _hud != null:
		_hud_visible_before = bool(_hud.get("visible"))
		(_hud as CanvasLayer).visible = false
	if _minimap != null:
		_minimap_visible_before = _minimap.visible
		_minimap.visible = false

func _restore_world_ui() -> void:
	if _hud != null:
		(_hud as CanvasLayer).visible = _hud_visible_before
	if _minimap != null:
		_minimap.visible = _minimap_visible_before

func close_menu() -> void:
	if not _is_open:
		return
	_is_open = false
	visible = false
	_restore_player()
	_restore_world_ui()
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = _mouse_before
	_sfx("ui_close")

## 音效走组发现，没有 audio 系统时静默 —— 菜单打开/关闭不依赖音效。
func _sfx(id: String) -> void:
	var a := get_tree().get_first_node_in_group(&"audio")
	if a != null and a.has_method("play"):
		a.play(id)

func _show_tab(id: String) -> void:
	for pid in PAGE_IDS:
		var p := _pages.get(pid) as Control
		if p != null:
			p.visible = pid == id
			p.set_process(pid == id)

## 画布「填满」屏幕：1280×720 下 s≈1.25（1600×900 画布），
## 不再有手书面板的额外缩放，字与格子按设计值出现在屏幕上。
func _fit_stage() -> void:
	if _stage == null:
		return
	var vp := get_viewport().get_visible_rect().size
	var s := minf(vp.x / STAGE.x, vp.y / STAGE.y)
	s = clampf(s, 0.62, 2.2)
	_stage.scale = Vector2(s, s)
	# 纸面高度按视口算：非 16:9（如 1024×600）时把纸向下补满，避免屏幕底下漏一条黑边。
	var sheet_h := maxf(STAGE.y, vp.y / s)
	_sheet.size = Vector2(STAGE.x, sheet_h)
	_stage.position = Vector2((vp.x - STAGE.x * s) * 0.5, 0)
	_backdrop.size = vp

func _is_text_focused() -> bool:
	var f := get_viewport().gui_get_focus_owner()
	return f is LineEdit

func _input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var ke := event as InputEventKey
	if not ke.pressed or ke.echo:
		return
	var key := ke.physical_keycode
	if _is_open and key == KEY_ESCAPE:
		if _tab == "catalog" and _pages.has("catalog"):
			var cat := _pages["catalog"] as Control
			if cat.has_method("has_search_text") and bool(cat.call("has_search_text")):
				cat.call("clear_search")
				get_viewport().set_input_as_handled()
				return
		close_menu()
		get_viewport().set_input_as_handled()
		return
	if _is_open and _is_text_focused():
		# 搜索框要能正常输入 I/J/P；Esc 已在上面处理。
		return
	if key == KEY_I:
		if _is_open and _tab == "character":
			close_menu()
		else:
			open_page("character")
		get_viewport().set_input_as_handled()
		return
	if key == KEY_J:
		if _is_open and _tab == "catalog":
			close_menu()
		else:
			open_page("catalog")
		get_viewport().set_input_as_handled()
		return
	if key == KEY_P:
		if _is_open and _tab == "character":
			close_menu()
		else:
			open_page("character")
		get_viewport().set_input_as_handled()
		return
	if _is_open and key == KEY_TAB and _tab == "character" and _pages.has("character"):
		# Tab = 特写态 ⇄ 管理态（点装备槽/背包槽是同一件事，键位原本空闲）。
		var pg := _pages["character"] as Control
		if pg.has_method("toggle_manage"):
			pg.call("toggle_manage")
		get_viewport().set_input_as_handled()
		return
	if _is_open and (key == KEY_G or key == KEY_B):
		# 先收起菜单，再把这次按键交给原系统：G 开制作，B 进建造。
		close_menu()
		return
	if _is_open:
		get_viewport().set_input_as_handled()

func _process(delta: float) -> void:
	if not _is_open:
		return
	_open_tick += delta
	if _open_tick < 0.25:
		return
	_open_tick = 0.0
	if _survival != null and _survival.has_method("is_dead") and bool(_survival.call("is_dead")):
		close_menu()
		return

func _read_cmdline() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--menu="):
			var id := a.trim_prefix("--menu=")
			if PAGE_IDS.has(id):
				open_page(id)
				return
