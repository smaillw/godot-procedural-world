# -*- coding: utf-8 -*-
## 菜单里复用的最小控件：物品格（Button + 图标 + 名称 + 数量/状态遮罩）。
## 只做展示与点击，不持有数据；页面收到 pressed 后自己查 ItemDB / inventory。
##
## 2026-11-24 并线：图标一律走 ItemDB.icon_path()（Blender 三渲二那一套），
## item_icon.gd 只在资源缺失时兜底。四态一律走 UITheme.apply_states()。
class_name UIWidgets
extends RefCounted

const SLOT_SIZE := Vector2(60, 84)
const ICON_BOX := 48.0
const GLOW_BOX := 60.0   # = ICON_BOX * 1.25：微光贴图 320 画布内 256 是图标区

## 工具 → 数字快捷键。和 tools.gd 的 _unhandled_input 一一对应：
## 2 斧 / 3 矛 / 4 火把 / 5 镐，1 是空手。UI 只负责把这件事说出来，不改键位。
const HOTKEY := {
	"stone_axe": "2", "iron_axe": "2",
	"spear": "3", "iron_spear": "3", "obsidian_spear": "3",
	"torch": "4",
	"stone_pickaxe": "5", "iron_pickaxe": "5", "obsidian_pickaxe": "5",
}

## 统一图标节点：有 PNG 用 PNG，没有才回退程序绘制。
## 所有页面都必须经过这里，否则又会长出第二套图标风格。
static func icon_node(id: String, sz: Vector2) -> Control:
	var box := Control.new()
	box.size = sz
	box.custom_minimum_size = sz
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var path := ItemDB.icon_path(id)
	if path != "":
		var tr := TextureRect.new()
		tr.size = sz
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tr.texture = load(path) as Texture2D
		tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(tr)
	else:
		var d := ItemDB.get_item(id)
		var ii := ItemIcon.new()
		ii.size = sz
		ii.setup(String(d.get("icon", "generic")), d.get("palette", []))
		box.add_child(ii)
	return box

## 把统一图标塞进一个已有的占位 Control（详情面板的大图用它）。
## 占位盒只负责位置与尺寸，内容每次换 id 时整体重建——比在 ItemIcon 和
## TextureRect 之间来回切显隐更不容易留下上一次的残影。
static func set_icon(holder: Control, id: String, sz: Vector2) -> void:
	if holder == null:
		return
	for c in holder.get_children():
		holder.remove_child(c)
		c.queue_free()
	var n := icon_node(id, sz)
	n.position = Vector2.ZERO
	holder.add_child(n)

static func item_slot(id: String, count: int = -1, state: String = "normal",
		selected: bool = false, hotkey: String = "", compact: bool = false) -> Button:
	var d := ItemDB.get_item(id)
	# 紧凑格：去掉格下的物品名，60×60。背包要装 45 格，名字会让一页放不下五行。
	var sz := Vector2(SLOT_SIZE.x, 60.0) if compact else SLOT_SIZE
	var b := Button.new()
	b.custom_minimum_size = sz
	b.size = sz
	b.mouse_filter = Control.MOUSE_FILTER_STOP
	b.text = ""
	var empty := id == ""
	UITheme.apply_states(b, "slot", selected or state == "equipped", empty)
	b.set_meta(&"item_id", ItemDB.canonical(id))
	if empty:
		b.disabled = true
		return b
	# 图鉴格子只有 48 px 图标、没有名称行，鼠标悬停是唯一的“这是哪件”提示。
	b.tooltip_text = "%s · %s" % [String(d.get("name", ItemDB.canonical(id))),
			ItemDB.category_name(ItemDB.category(id))]

	# 格子底也铺一层纸纹（最底层）：整页格子不再是十六块塑料色
	UITheme.add_grain(b, Rect2(Vector2.ZERO, sz), UITheme.GRAIN_ALPHA * 0.8)

	var locked := state == "locked" or state == "unmade"
	# 微光：图标**剪影**的一圈外发光（craft_glow/<id>.png，ADD 混合），呼吸 0.12→0.28。
	# 换成剪影而不是径向圆斑：圆斑是「垫在物体下面的一团光」，缩略图里只从底边漏出来，
	# 读成底部打光；贴着轮廓的一圈才像「这件东西自己在发光」。
	if not locked:
		var gp := ItemDB.glow_path(id)
		if gp != "":
			var glow := TextureRect.new()
			glow.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			glow.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			glow.size = Vector2(GLOW_BOX, GLOW_BOX)
			glow.position = Vector2((SLOT_SIZE.x - GLOW_BOX) * 0.5, 6.0 - (GLOW_BOX - ICON_BOX) * 0.5)
			glow.texture = load(gp) as Texture2D
			glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
			glow.modulate = Color(1.0, 0.93, 0.80, 0.20)
			var mat := CanvasItemMaterial.new()
			mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
			glow.material = mat
			b.add_child(glow)
			var tw := glow.create_tween().set_loops()
			tw.tween_property(glow, "modulate:a", 0.34, 1.7).set_trans(Tween.TRANS_SINE)
			tw.tween_property(glow, "modulate:a", 0.20, 2.0).set_trans(Tween.TRANS_SINE)
	var icon := icon_node(id, Vector2(ICON_BOX, ICON_BOX))
	icon.position = Vector2((SLOT_SIZE.x - ICON_BOX) * 0.5, 6)
	icon.modulate = Color(0.58, 0.55, 0.50, 0.82) if locked else Color.WHITE
	b.add_child(icon)

	# 未获得不再盖一层黑纱 + 写"未制作"三个字：一格里塞一句说明是最吵的做法。
	# 图标压暗 + 名字压暗已经说清楚了，真要看细节右边版面里有。
	var nm := UITheme.make_label(String(d.get("name", ItemDB.canonical(id))),
			UITheme.FS_TINY,
			UITheme.GOLD if state == "equipped" else (UITheme.DIM if locked else UITheme.BODY))
	nm.position = Vector2(0, 58)
	nm.size = Vector2(sz.x, 17)
	nm.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	nm.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	nm.clip_text = true
	nm.visible = not compact
	b.add_child(nm)

	if count >= 0:
		var cnt := UITheme.make_label(str(count), UITheme.FS_TINY, UITheme.GOLD_DIM)
		cnt.position = Vector2(sz.x - 24, sz.y - 20)
		cnt.size = Vector2(20, 17)
		cnt.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		cnt.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		b.add_child(cnt)

	# 在手：底边一道黄铜（由 apply_states 的 selected 给），这里只补一枚小方点，
	# 让它在缩略图尺寸下也能被扫到。已有：右上角一枚墨点。未制作：什么都不画。
	if state == "equipped":
		_dot(b, UITheme.GOLD)
		b.set_meta(&"equipped", true)
	elif state == "owned":
		_dot(b, Color(0.62, 0.60, 0.55, 0.70))

	var key := hotkey if hotkey != "" else String(HOTKEY.get(id, ""))
	if key != "" and not locked:
		var k := UITheme.make_label(key, UITheme.FS_TINY, UITheme.DIM)
		k.position = Vector2(SLOT_SIZE.x - 18, 3)
		k.size = Vector2(14, 17)
		k.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		b.add_child(k)
	return b

## 右上角状态点。取代原来写着"手上/有"的胶囊：
## 一格里最贵的资源是注意力，五个字不如一个点。
static func _dot(b: Button, col: Color) -> void:
	var d := ColorRect.new()
	d.position = Vector2(5, 5)
	d.size = Vector2(4, 4)
	d.color = col
	d.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(d)

static func empty_slot(compact: bool = false) -> Button:
	var b := Button.new()
	var sz := Vector2(SLOT_SIZE.x, 60.0) if compact else SLOT_SIZE
	b.custom_minimum_size = sz
	b.size = sz
	b.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.disabled = true
	UITheme.apply_states(b, "slot", false, true)
	return b

static func make_count_text(owned: int, total: int) -> String:
	return "%d/%d" % [owned, total]

static func make_cost_text(cost: Dictionary) -> String:
	var parts := PackedStringArray()
	for k in cost:
		parts.append("%s %d" % [ItemDB.short(String(k)), int(cost[k])])
	return " + ".join(parts)