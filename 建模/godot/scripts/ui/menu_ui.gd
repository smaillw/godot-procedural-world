# -*- coding: utf-8 -*-
## 全屏《生存手册》壳：顶部三页导航、三页内容、输入互斥与角色预览。
##
## 设计边界：
## - 世界不暂停；打开时只停角色物理、把鼠标放出来。
## - 工具在 tools._owned，物品在 inventory.counts；本菜单只读，不反向写数据。
## - I/J/P 由本节点在 _input 阶段吃掉，旧 hud.gd 的 I 背包不会同时打开。
extends CanvasLayer

const CATALOG_PAGE := preload("res://scripts/ui/catalog_page.gd")
const CHARACTER_PAGE := preload("res://scripts/ui/character_page.gd")
const BOOK_PREVIEW := preload("res://scripts/ui/book_bag_preview.gd")
const SURVIVAL_PREVIEW := preload("res://scripts/ui/survival_bag_preview.gd")
const FLAT_PREVIEW := preload("res://scripts/ui/flatbag_preview.gd")

const PANEL_SIZE := Vector2(1240, 720)
## 背包页（I）已并进角色页（P）：一屏看全「长什么样 / 穿什么 / 有什么」，
## 页签因此从三页收成两页。bag_page.gd 留在磁盘上做参考，不再实例化。
const PAGE_IDS := ["catalog", "character"]
const PAGE_TITLES := {"catalog": "图鉴", "character": "角色 · 背包"}

var _root: Control
var _panel: Panel
var _backdrop: ColorRect
var _page_host: Control
var _nav := {}
var _pages := {}
var _subtitle: Label
var _tab := "character"
var _is_open := false
## 页面与预览层改为首次打开时再建：两者合计在启动阶段要花近 1 s，
## 而绝大多数玩家开局不会先开手册。懒建不改变任何页面内容与交互。
var _pages_built := false
var _preview_mounted := false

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
	get_viewport().size_changed.connect(_fit_panel)
	call_deferred("_fit_panel")
	call_deferred("_read_cmdline")

## 首次打开手册/首次按 F8 时才建页面与预览层（启动期省掉这部分 UI 构建）。
func _ensure_pages() -> void:
	if _pages_built:
		return
	_pages_built = true
	_build_pages()
	_ensure_book_preview()


func _ensure_book_preview() -> void:
	if _preview_mounted:
		return
	_preview_mounted = true
	_mount_book_preview_now()

## 「营地台账」预览层：F8 打开，独立于上面这套四页菜单，读取同一份数据。
## 放在 world 下的独立 CanvasLayer（layer 21），不污染菜单壳。
## _ready 里 parent 正在装子节点，必须延后一帧再挂。
func _mount_book_preview() -> void:
	call_deferred("_mount_book_preview_now")


func _mount_book_preview_now() -> void:
	if not is_inside_tree():
		return
	var host := get_parent()
	if host == null:
		return
	if host.get_node_or_null("BookPreviewLayer") == null:
		var holder := CanvasLayer.new()
		holder.name = "BookPreviewLayer"
		holder.layer = 21
		host.add_child(holder)
		var pv: Control = BOOK_PREVIEW.new()
		pv.name = "BookBagPreview"
		holder.add_child(pv)
	if host.get_node_or_null("SurvivalLayer") == null:
		var holder2 := CanvasLayer.new()
		holder2.name = "SurvivalLayer"
		holder2.layer = 22
		host.add_child(holder2)
		var pv2: Control = SURVIVAL_PREVIEW.new()
		pv2.name = "SurvivalBagPreview"
		holder2.add_child(pv2)
	if host.get_node_or_null("FlatLayer") == null:
		var holder3 := CanvasLayer.new()
		holder3.name = "FlatLayer"
		holder3.layer = 23
		host.add_child(holder3)
		var pv3: Control = FLAT_PREVIEW.new()
		pv3.name = "FlatBagPreview"
		holder3.add_child(pv3)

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

func _build_shell() -> void:
	_root = Control.new()
	_root.name = "MenuRoot"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)

	_backdrop = ColorRect.new()
	_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_backdrop.color = UITheme.BACKDROP
	_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.add_child(_backdrop)

	_panel = Panel.new()
	_panel.name = "SurvivalHandbook"
	_panel.size = PANEL_SIZE
	_panel.position = Vector2(180, 90)
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_panel.add_theme_stylebox_override("panel", UITheme.panel_style())
	_root.add_child(_panel)

	# 纸纹 + 顶边黄铜线：这两样把"一块深色矩形"变成"一本手册"。
	UITheme.add_grain(_panel, Rect2(Vector2.ZERO, PANEL_SIZE))
	UITheme.make_rule(_panel, Vector2(0, 0), Vector2(PANEL_SIZE.x, 2),
			Color(UITheme.GOLD.r, UITheme.GOLD.g, UITheme.GOLD.b, 0.55))

	UITheme.place_label(_panel, "生存手册", Vector2(28, 18), Vector2(300, 46),
			UITheme.FS_TITLE, UITheme.TEXT)
	# 副题从 11 px DIM 提到 14 px MUTED：它是页头唯一的说明行，不该像装饰噪点。
	_subtitle = UITheme.place_label(_panel, "", Vector2(30, 66), Vector2(400, 20),
			UITheme.FS_SMALL, UITheme.MUTED)
	UITheme.make_rule(_panel, Vector2(28, 88), Vector2(1184, 1), Color(1, 1, 1, 0.07))

	# 页签容器：一块压暗的窄托板，让两枚页签读成一组「装订好的分页」，
	# 而不是两个飘在页头上的字。选中态在 _style_nav_button 里画成黄铜铭牌。
	var navplate := Panel.new()
	navplate.position = Vector2(464, 22)
	navplate.size = Vector2(312, 52)
	navplate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	navplate.add_theme_stylebox_override("panel",
			UITheme.flat(Color(0, 0, 0, 0.16), Color(1, 1, 1, 0.06), 0, 1))
	_panel.add_child(navplate)

	var nav := HBoxContainer.new()
	# 两页：148×2 + 4 = 300，居中 (1240-300)/2 = 470
	nav.position = Vector2(470, 26)
	nav.size = Vector2(300, 44)
	nav.add_theme_constant_override("separation", 4)
	nav.mouse_filter = Control.MOUSE_FILTER_PASS
	# 页签必须在页面之上「既能画也能点」。
	nav.z_index = 2
	_panel.add_child(nav)
	var labels := {"catalog": "图鉴 J", "character": "角色 · 背包 I"}
	for id in PAGE_IDS:
		var b := UITheme.make_button(labels[id], UITheme.FS_SMALL)
		b.custom_minimum_size = Vector2(148, 44)
		b.size = Vector2(148, 44)
		_style_nav_button(b, id == _tab)
		b.pressed.connect(_switch_page.bind(id))
		nav.add_child(b)
		_nav[id] = b

	# 关闭不再做成一个按钮块：一行小字就够，Esc 是肌肉记忆，不需要视觉强调。
	var close := UITheme.make_button("ESC  合上", UITheme.FS_TINY)
	close.position = Vector2(1096, 34)
	close.size = Vector2(116, 30)
	close.add_theme_color_override("font_color", UITheme.DIM)
	close.add_theme_color_override("font_hover_color", UITheme.TEXT)
	close.add_theme_stylebox_override("normal", UITheme.flat(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0, 0))
	close.add_theme_stylebox_override("hover", UITheme.flat(Color(1, 1, 1, 0.05), Color(0, 0, 0, 0), 0, 0))
	close.pressed.connect(close_menu)
	close.z_index = 2
	_panel.add_child(close)

	# 返回首页：菜单是游戏内唯一稳定的「退出到外面」入口。
	# 真正的顺序（先自动存档、再换场景）在 GameFlow.request_home 里。
	var flow := get_node_or_null("/root/GameFlow")
	if flow != null and flow.has_method("request_home"):
		var home := UITheme.make_button("返回首页", UITheme.FS_TINY)
		home.position = Vector2(988, 34)
		home.size = Vector2(96, 30)
		home.add_theme_color_override("font_color", UITheme.DIM)
		home.add_theme_color_override("font_hover_color", UITheme.TEXT)
		home.add_theme_stylebox_override("normal",
				UITheme.flat(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0, 0))
		home.add_theme_stylebox_override("hover",
				UITheme.flat(Color(1, 1, 1, 0.05), Color(0, 0, 0, 0), 0, 0))
		home.pressed.connect(func() -> void: flow.call("request_home", true))
		home.z_index = 2
		_panel.add_child(home)

	_page_host = Control.new()
	_page_host.name = "Pages"
	_page_host.position = Vector2.ZERO
	_page_host.size = PANEL_SIZE
	# 必须是 IGNORE：它铺满 1240×720，PASS 时会把页头一整条也吃进拾取，
	# 又在 nav 之后建树，于是每次点页签命中的是 Pages 而不是按钮（实测）。
	# 父级 IGNORE 不影响页面内部的按钮/格子（子节点各自参与拾取）。
	_page_host.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_child(_page_host)

func _build_pages() -> void:
	var catalog: Control = CATALOG_PAGE.new()
	catalog.name = "CatalogPage"
	catalog.position = Vector2.ZERO
	catalog.size = PANEL_SIZE
	_page_host.add_child(catalog)
	catalog.setup(self)
	_pages["catalog"] = catalog

	var character: Control = CHARACTER_PAGE.new()
	character.name = "CharacterPage"
	character.position = Vector2.ZERO
	character.size = PANEL_SIZE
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
		# 背包并进角色页后，捡到/用掉/做成任何一件东西都要重建格子
		(_pages["character"] as Control).call("refresh")

func _on_survival_changed(_a = null, _b = null, _c = null, _d = null) -> void:
	if not _is_open:
		return
	if _tab == "character" and _pages.has("character"):
		# 生存四轴每 tick 都在抖，只刷底部状态栏，不重建背包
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
		# 手册内部翻页用另一档音：比开关轻，但仍能听见"换了一页"
		_sfx("ui_close")
	_tab = id
	_show_tab(id)
	_refresh_subtitle()
	if _pages.has(id):
		(_pages[id] as Control).call("refresh")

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

func _hide_world_ui() -> void:
	# 全屏手册期间收起游戏 HUD/小地图；关闭时恢复原可见状态。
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
	_refresh_subtitle()
	_sfx("ui_close")

## 音效走组发现，没有 audio 系统时静默 —— 手册打开/关闭不依赖音效。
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
		var b := _nav.get(pid) as Button
		if b != null:
			_style_nav_button(b, pid == id)

## 页签选中态：黄铜底 + 1 px 金边 + 3 px 金下边 + 金字。
## 之前只有一条 2 px 下划线，翻页时几乎没有「换到哪一页」的体感。
func _style_nav_button(b: Button, active: bool) -> void:
	b.add_theme_font_size_override("font_size", 18 if active else 16)
	var normal: StyleBoxFlat
	if active:
		normal = UITheme.flat(UITheme.BRASS_WASH, Color(0.784, 0.643, 0.294, 0.55), 0, 1)
		normal.border_width_bottom = 3
	else:
		normal = UITheme.flat(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0, 0)
	b.add_theme_stylebox_override("normal", normal)
	var hover: StyleBoxFlat
	if active:
		hover = normal
	else:
		hover = UITheme.flat(Color(1, 1, 1, 0.055), Color(0, 0, 0, 0), 0, 0)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", hover)
	b.add_theme_color_override("font_color", UITheme.GOLD if active else UITheme.MUTED)
	b.add_theme_color_override("font_hover_color", UITheme.TEXT)
	b.add_theme_color_override("font_pressed_color", UITheme.GOLD)

func _switch_page(id: String) -> void:
	if not _is_open:
		open_page(id)
		return
	if id == _tab:
		return
	_tab = id
	_show_tab(id)
	_refresh_subtitle()
	if _pages.has(id):
		(_pages[id] as Control).call("refresh")

func _refresh_subtitle() -> void:
	if _subtitle == null:
		return
	var day := ""
	if _day != null:
		var days := float(_day.get("days"))
		var season := String(_day.call("season_name")) if _day.has_method("season_name") else ""
		day = "第 %d 天 · %s · " % [int(floor(days)) + 1, season]
	_subtitle.text = "%s世界不暂停" % day

func _fit_panel() -> void:
	if _panel == null:
		return
	var vp := get_viewport().get_visible_rect().size
	var s := minf(1.0, minf((vp.x - 48.0) / PANEL_SIZE.x, (vp.y - 32.0) / PANEL_SIZE.y))
	s = maxf(s, 0.55)
	_panel.scale = Vector2(s, s)
	_panel.position = (vp - PANEL_SIZE * s) * 0.5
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
	# F8 预览层也懒建：首次按下时挂上去并直接打开，之后交回预览层自己处理开关。
	if key == KEY_F8 and not _preview_mounted:
		_ensure_book_preview()
		var pv := get_parent().get_node_or_null("BookPreviewLayer/BookBagPreview")
		if pv != null and pv.has_method("_open_preview"):
			pv.call("_open_preview")
		get_viewport().set_input_as_handled()
		return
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
		# 背包并进角色页后，I 不再单独开页，直接开合并页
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
	if _is_open and (key == KEY_G or key == KEY_B):
		# 先收起手册，再把这次按键交给原系统：G 开制作，B 进建造。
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
	_refresh_subtitle()

func _read_cmdline() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--menu="):
			var id := a.trim_prefix("--menu=")
			if PAGE_IDS.has(id):
				open_page(id)
				return
