# -*- coding: utf-8 -*-
## 极简 HUD —— F1 采集闭环的「状态可读」部分。
##
## 只显示两件事：
##   · 左下：背包三行（负重条 + 每类计数）
##   · 屏幕中下：准星提示（鼠标指到可交互物时出现，读 Interactor.get_target_prompt()）
##
## 全部用代码建节点，不额外开 .tscn —— 少一个要跟着场景维护的文件。
## 不订阅也不轮询 Inventory 的信号之外的东西：提示文本每帧读一次是必要的
## （鼠标指着什么本来就每帧变），但只在变化时才改 Label.text，避免每帧重建。
##
## ---- 视觉语言（pv9 精装）----
## 三种 StyleBoxFlat 角色贯穿全 HUD：面板底 / 内嵌槽 / 键帽，全部由工厂函数产出，
## 不允许就地 new StyleBoxFlat —— 少一个能改的地方，样式就会慢慢散成七八种。
## 字号档 13 / 16 / 18 / 20 / 24：11/12 在 0.8 缩放下只剩 8.8/9.6 px，已整体上移；
## 档位仍然要少，读者才分得清「标签 / 正文 / 强调」。
extends CanvasLayer

const PROMPT_MAX := 48
const TempThermometer := preload("res://scripts/ui/temp_thermometer.gd")
## 单格边长；列数固定 5。格子数**不写死**——tools.gd 会把容量从 20 扩到 30，
## 写死 20 的话扩容后背包面板会少显示 10 件东西，玩家会以为物品被吃了。
const SLOT_COLS := 5
const SLOT_SIZE := 80
const PANEL_W := 472

# ================================================================ 字号与配色
## 字号档：小标签 / 次正文 / 正文 / 强调 / 名称。全 HUD 只允许这几个值。
## 11→13、12→14、14→16：0.8 缩放下 11 px 只有 8.8 px，是最低可读线的下方。
const FS_LABEL := 13
const FS_SMALL := 14
const FS_BODY := 16
const FS_EMPH := 18
const FS_NAME := 20

## 文字色。C_LABEL 只用于不可交互的说明字；C_BODY 是读数；C_EMPH 是「主角」数值。
const C_LABEL := Color(0.800, 0.775, 0.712, 0.88)
const C_BODY := Color(0.929, 0.906, 0.855, 0.96)
const C_EMPH := Color(0.960, 0.935, 0.880, 0.99)
## 空手 / 无内容时的压暗色，比 C_LABEL 还弱一档。
const C_DIM := Color(0.620, 0.596, 0.540, 0.80)
## 数值描边：压在亮草地和雪地上都要读得出来（只给数值，正文描边会糊）。
const C_OUTLINE := Color(0, 0, 0, 0.55)

## ---- 板语（全 HUD 唯一的一族底色）----
## 一块暖炭色板，只有两种状态：压在草地上的浮层（0.90 实度，透一点世界）和
## 不透明的仪器底板（1.00，底栏）。两者是**同一份 RGB**，差别只在透明度 ——
## 统一配色不是「挑两个相近的颜色」，是让它们从同一个数值派生，色相永远不会走偏。
## 板沿也只有一道：C_PLATE_EDGE。大板（底栏）2px、小板（浮层 / 入口键）1px，
## 粗细按板的大小分档，颜色不分档。
const C_BAR_BG := Color(0.100, 0.095, 0.089)
const C_BAR_EDGE := Color(0.330, 0.322, 0.308)
const C_PANEL_BG := Color(0.100, 0.095, 0.089, 0.90)
const C_PANEL_EDGE := Color(0.862, 0.760, 0.498, 0.26)
## 唯一的一个暖金。键帽下划线 / 浮层标题线 / 悬停边 / 状态条书签线 / 胶囊左沿，
## 全部取自这一个值，只用 alpha 分档（0.26 线 / 0.45 键 / 0.55 标题 / 0.85 悬停）。
## 之前这里有两支金（0.784,0.643,0.294 和 0.86,0.78,0.52），同屏两种黄，越看越脏。
const C_GOLD := Color(0.862, 0.760, 0.498)
## 内嵌槽：比面板更暗，用来强调「这是凹进去的轨道」。
const C_SLOT_BG := Color(0, 0, 0, 0.28)
const C_SLOT_EDGE := Color(1, 1, 1, 0.06)
## 键帽：比面板亮一点，才像「凸出来的按键」。
const C_KEY_BG := Color(0.110, 0.098, 0.080, 0.82)
const C_KEY_EDGE := Color(1, 1, 1, 0.14)
const C_KEY_TEXT := Color(0.929, 0.906, 0.855, 0.90)
## 分区线：比描边更淡，只用来「分组」，不抢视线。
const C_RULE := Color(1, 1, 1, 0.08)
## 唯一一支「注意」色：状态条低值描边 / 失温过热 / 警告胶囊共用。
## 全 HUD 没有绿色对勾：状态靠形状和数值读，颜色只做加强（色弱也能靠轮廓分辨）。
const C_ALERT := Color(0.960, 0.520, 0.280)
## 警告胶囊描边：从 C_ALERT 派生，同屏只有一个「注意」色相。
const C_WARN_EDGE := Color(C_ALERT.r, C_ALERT.g, C_ALERT.b, 0.55)

## 状态条轨道 / 填充 / 顶部高光。高光是「有质感」最省成本的做法：
## 一根纯色条看起来像贴图，加 2px 上沿反光后像一根玻璃管。
const C_TRACK_BG := Color(0, 0, 0, 0.34)
const C_TRACK_EDGE := Color(0, 0, 0, 0)
const C_HL := Color(1, 1, 1, 0)
## 中央浮层纵向栈（dy = 距屏幕底，负值向上）。胶囊高 26（FS_BODY）/28（FS_EMPH）。
## 底栏收到 74 高、底边距 22 之后，栈整体下压一档：
## 原来最下面的 cook 在 -180，离 92 高的旧底栏顶还有 72 的空档，四条浮层都被吊在半空。
const DY_COOK := -140.0
const DY_WARN := -172.0
const DY_NOTICE := -206.0
const DY_PROMPT := -252.0

# ================================================================ 版式常量
## 左上：当前目标一块 380×92 的装裱纸（任务 24px + 提示 13px 两行 + 键位小片）。
## 380 是被提示行撑出来的：13px 的提示两行能放下 t8 那种 40 余字的长句，
## 78 高的旧卡只够单行 11px，t8 会被 `…` 截掉一半指令。
const TL_TASK_W := 380.0
const TL_TASK_H := 92.0
const TL_LABEL_W := 40.0
const TL_GAP := 10.0
## 右上：季节时刻 + 地点两行字，贴 128 地图的左边（右沿离屏右 156）。
## 300 宽够「春 昼 10:05」和最长的一个生态区名右对齐。
const TR_W := 300.0
## 底栏（2026-11-25 · 实心版）：屏幕底部一整块不透明底板，
## 左＝四维状态图形、中＝九格工具、右＝负重，三段在一条线上。
##
## 为什么从「半透细条」改成「实心底板」：
##   1. 细条在亮草地上撑不住——图标和数字都浮在树的剪影上，读一眼要聚两次焦；
##   2. 半透面板在夜里会自己发亮（世界暗了、面板还亮），实心板没有这个矛盾，
##      直接跟环境光一起调色就行（见 _tick_ambient）。
## 状态条并进底板后板高 84 → 120：上带 34 放状态四连排，下面 52 格 + 键位数字。
## 底栏重新设计（v3）：一块暖炭柴板，上沿一道铜条。
## 状态四连排已搬到屏幕左侧，底栏只剩九格 + 负重，板高 126 → 88。
## v4（简洁）：删负重列，底栏只剩九格一条，宽度按九格实高收窄 616 → 516。
const BAR_W := 572.0
const BAR_H := 64.0
const BAR_DY := -22.0
## 工具列左沿（相对底板左上角）
const COL_BELT := 0.0
## 工具格：九格恒显，未制作的图标压暗、已拥有的正常、手上那把换黄铜框并抽出 2px。
## 44 收到 52：44 的格子里图标只占 38，四周各 3px 黑边加 2px 缝，九格连成一条碎带子；
## 52 的格子图标 46，图标几乎顶到格沿，格才像格。
const BELT_SLOT := 60.0
const BELT_ICON := 54.0
## 微光盒子 = 图标 / 0.8（贴图 320 画布内 256 是图标区，32 是边距）
const BELT_GLOW := BELT_ICON / 0.8
const BELT_GAP := 4.0
const SLOT_Y := 0.0
## 键位数字那一行的 y（九格底下 G/R/E 同一基线）
const NUM_Y := 62.0

## 底栏色板（全部不透明）。深炭木板上，格子是挖出来的孔（比板再深两档），
## 选中格换成被铜光照到的暖炭 + 2px 黄铜框——框是「扣」，不是「贴纸」。
## C_BAR_BG / C_BAR_EDGE 还归浮层用（右上板、入口键沿），底板自己的色在 BarPlate.BG。
const C_CELL_BG := Color(0.050, 0.042, 0.034)
const C_CELL_ON := Color(0.196, 0.164, 0.118)
const C_CELL_RULE := Color(0.026, 0.022, 0.017)
const C_CELL_FRAME := Color(0.862, 0.760, 0.498)
## 未拥有图标的调光档。深板上要压得更狠才读得出「没有」，但轮廓和描边要留：
## 0.58/0.56 是「空槽里还看得见形状」，再低就成空格子。
const C_ICON_DIM := Color(0.58, 0.56, 0.53, 0.90)
## 格子下的键位刻字：暗铜常色，当前那组提到亮铜。
const C_KEY_OFF := Color(0.680, 0.600, 0.455, 0.92)
const C_KEY_ON := Color(0.902, 0.790, 0.540, 0.98)
## 负重段：小标题暗一档，数值用骨白。

## 工具 → 数字键。键位表全工程只留一份，在 ui_widgets（背包页腰带读的是同一张）。
const BELT_HOTKEY := UIWidgets.HOTKEY
## 取不到 tools.gd 的 CYCLE_ORDER 时的兜底顺序：九格必须恒满九格。
const BELT_FALLBACK := ["stone_axe", "iron_axe", "stone_pickaxe", "iron_pickaxe",
	"obsidian_pickaxe", "spear", "iron_spear", "obsidian_spear", "torch"]

## 底板：一块暖炭木圆角板 + 上沿铜条 + 板腰一道刻槽 + 负重前的竖隔。
## 状态四连排 / 腰带 / 负重三段往这一块上摆，谁都不许自带底色——
## 自带底色就会长出第二块板，底栏立刻变成贴纸拼盘。
##
## 这版最大的形态改动是材料：从浅灰塑料壳换成暖炭木。全工程菜单都是
## 暖炭纸面 + 黄铜点睛，底栏原来是唯一一块浅米白，像贴在场景上的一条塑料。
## 换同一套暖炭之后，底栏和背包/图鉴/制作/角色四页是同一块材料。
## 深板上读「凹」和「有」全靠内沿（上暗下亮），不靠描边包边。
class BarPlate extends Control:
	const BG := Color(0.118, 0.104, 0.086)
	const EDGE := Color(0.048, 0.040, 0.032)
	const BRASS := Color(0.862, 0.760, 0.498)
	var belt_x := 16.0
	var slot := 52.0
	var gap := 2.0
	var slot_y := 40.0
	var slots := 9
	var div_x := 512.0
	var div_y := 40.0
	var div_h := 52.0

	func _draw() -> void:
		var w := size.x
		var h := size.y
		# 底板、投影、铜条、铜钉全部撤掉：底栏只留九个格本身。
		# 一块横贯下半屏的深板等于给画面镶了道黑边，和右上那组裸图标也不是
		# 同一种语言；饥荒的腰带就是九个方块直接坐在世界上。
		#
		# 但「九块各飘各的」也不行：底下留一条 2px 铜担 + 两端铜钉，
		# 九个格就被认成钉在同一根金属上的一排槽。只出一条线，不出面。
		var by := slot_y + slot + 1.0
		var bx0 := belt_x + 6.0
		var bx1 := belt_x + float(slots) * (slot + gap) - gap - 6.0
		draw_rect(Rect2(bx0, by + 2.0, bx1 - bx0, 1.0), Color(0.0, 0.0, 0.0, 0.45), true)
		draw_rect(Rect2(bx0, by, bx1 - bx0, 2.0), Color(BRASS.r, BRASS.g, BRASS.b, 0.58), true)
		for px in [bx0, bx1]:
			draw_circle(Vector2(px, by + 0.5), 3.4, Color(BRASS.r, BRASS.g, BRASS.b, 0.88))
			draw_circle(Vector2(px - 0.8, by - 0.4), 1.2, Color(1.0, 0.95, 0.82, 0.65))
		if div_h > 0.0:
			draw_rect(Rect2(Vector2(div_x, div_y), Vector2(1.0, div_h)),
				Color(BRASS.r, BRASS.g, BRASS.b, 0.14), true)
			draw_rect(Rect2(Vector2(div_x + 1.0, div_y), Vector2(1.0, div_h)),
				Color(0.0, 0.0, 0.0, 0.55), true)

## 左上任务板的外饰：面板只给一块深纸，这层给它「被钉在屏幕上」的装裱——
## 整周一道细铜、四角各压一段重铜。和底栏的方块、状态栏的剪影是同一套语言：
## 只出线，不出面。
class QuestFrame extends Control:
	const BRASS := Color(0.862, 0.760, 0.498)

	func _draw() -> void:
		var w := size.x
		var h := size.y
		var bl := Color(1.0, 0.95, 0.82, 0.30)
		# 顶沿一道极淡亮线 + 底沿一道深影：纸才有「上亮下暗」的厚度
		draw_rect(Rect2(1.0, 0.0, w - 2.0, 1.0), Color(1.0, 0.96, 0.88, 0.055), true)
		draw_rect(Rect2(1.0, h - 1.0, w - 2.0, 1.0), Color(0.0, 0.0, 0.0, 0.42), true)
		# 整周 1px 细铜：告诉眼睛「这张纸有边」，但不抢字
		var thin := Color(BRASS.r, BRASS.g, BRASS.b, 0.40)
		draw_rect(Rect2(0.0, 0.0, w, 1.0), thin, true)
		draw_rect(Rect2(0.0, h - 1.0, w, 1.0), thin, true)
		draw_rect(Rect2(w - 1.0, 0.0, 1.0, h), thin, true)
		# 左侧 3px 铜书签条 + 内侧 1px 暗影：一条压在纸边上的物件，不是一条装饰线
		draw_rect(Rect2(0.0, 0.0, 3.0, h), Color(BRASS.r, BRASS.g, BRASS.b, 0.64), true)
		draw_rect(Rect2(0.0, 0.0, 1.0, h), bl, true)
		draw_rect(Rect2(3.0, 0.0, 1.0, h), Color(0.0, 0.0, 0.0, 0.38), true)
		# 四角重铜：每角两条 10×2，横竖各一，方向按角位写死。
		# 边细角重是装裱的读法——四角一样粗就成了一条整框，和「无底板的 HUD」打架。
		var bc := Color(BRASS.r, BRASS.g, BRASS.b, 0.86)
		draw_rect(Rect2(0.0, 0.0, 10.0, 2.0), bc, true)
		draw_rect(Rect2(0.0, 0.0, 2.0, 10.0), bc, true)
		draw_rect(Rect2(w - 10.0, 0.0, 10.0, 2.0), bc, true)
		draw_rect(Rect2(w - 2.0, 0.0, 2.0, 10.0), bc, true)
		draw_rect(Rect2(0.0, h - 2.0, 10.0, 2.0), bc, true)
		draw_rect(Rect2(0.0, h - 10.0, 2.0, 10.0), bc, true)
		draw_rect(Rect2(w - 10.0, h - 2.0, 10.0, 2.0), bc, true)
		draw_rect(Rect2(w - 2.0, h - 10.0, 2.0, 10.0), bc, true)

## 十格状态条（我的世界式）：每格 10 滴，格内再按百分比横向填——
## 3 滴 = 一格 30%，6.5 滴 = 65%，切线右边就不亮。
## 血 = 心形，饥饿 = 鸡腿，口渴 = 水滴，体温 = 火苗：四种形状同一套画法。
##
## 形状不用像素方块：这游戏是低多边形，20 段折线的「低模形」和场景同一套语言，
## 也比像素图在 0.8 缩放 + 1600×900 下少糊一档。心按左右两半画，两半各自是凸
## 多边形（直接 draw_colored_polygon 不会被三角化失败吃掉），中间那条 x=0 的缝重合；
## 其余形状拆成一两块凸多边形，各自描边——骨头压在肉上的那道线正好当关节。
##
## 底色（空心）永远画满：空的格子也要看得出形状，才知道自己丢了几格。
class CellRow extends Control:
	const CELLS := 10
	const CELL := 28.0
	const ICON_W := 24.0
	const ICON_H := 21.0
	const HEART_SCALE := 0.82
	const STEPS := 20
	const ROW_W := 280.0
	const ROW_H := 30.0
	## 线宽只有两档：外轮廓 1.5 / 内部细节 1.2。
	## 之前 1.2/1.3/1.4/1.6/1.7 五种宽度混用，四个图标摆在一起会像四套画笔。
	const LINE_RIM := 1.5
	const LINE_DETAIL := 1.2
	## 低值警示：外轮廓换成和 HUD 一致的琥珀色并呼吸；不新增绿勾、不铺黑底。
	const C_ALERT_RIM := Color(0.960, 0.520, 0.280)
	const SHAPE_HEART := 0
	const SHAPE_FOOD := 1
	const SHAPE_WATER := 2
	const SHAPE_FIRE := 3
	# 颜色就是 sRGB 数值，直接交给 draw_* —— 实拍标定过：Color(0.78,0.15,0.14)
	# 输出正好 (199,38,36)，再套 srgb_to_linear() 反而会掉到 (145,5,4)。
	const C_FULL_S := Color(0.780, 0.150, 0.140)
	const C_LOW_S := Color(0.900, 0.330, 0.150)
	const C_EMPTY_S := Color(0.230, 0.062, 0.058)
	const C_FOOD_S := Color(0.640, 0.265, 0.195)
	const C_SEAR_S := Color(0.275, 0.105, 0.080)
	const C_FAT_S := Color(0.945, 0.835, 0.705)
	const C_FOOD_EMPTY_S := Color(0.140, 0.070, 0.058)
	const C_FIRE_CORE_S := Color(1.0, 0.800, 0.420)
	const C_WATER_S := Color(0.235, 0.560, 0.665)
	const C_WATER_EMPTY_S := Color(0.050, 0.100, 0.125)
	const C_FIRE_S := Color(0.885, 0.390, 0.120)
	const C_FIRE_EMPTY_S := Color(0.190, 0.080, 0.045)
	const C_RIM_S := Color(0.055, 0.020, 0.018)
	const C_GLOSS_S := Color(1.0, 0.62, 0.55)
	const C_FOOD_GLOSS_S := Color(1.0, 0.88, 0.66)
	const C_WATER_GLOSS_S := Color(0.72, 0.94, 1.0)
	const C_FIRE_GLOSS_S := Color(1.0, 0.82, 0.58)
	var shape := SHAPE_HEART
	var value := 100.0
	var max_value := 100.0
	var flash := 0.0
	## 低值警示：由 HUD 的阈值（血 25 / 饥饿口渴 12）写入，四条共用同一种表现。
	var alert := false

	## 外轮廓色：常态是深色收口，低值时换成琥珀并缓慢呼吸（形状不变，只加轮廓）。
	func _rim_color() -> Color:
		if not alert:
			return C_RIM_S
		var ph := 0.5 + 0.5 * sin(Time.get_ticks_msec() * 0.0055)
		return C_RIM_S.lerp(C_ALERT_RIM, 0.55 + 0.35 * ph)

	func _heart_pt(cx: float, cy: float, w: float, h: float, t: float) -> Vector2:
		# 经典心形参数方程：x = sin³t，y = 13cos t − 5cos2t − 2cos3t − cos4t。
		# y 的取值范围是 [−17, 5]，归一化到 [0, 1] 再贴进 24×21 的格子。
		var hx := pow(sin(t), 3.0)
		var hy := 13.0 * cos(t) - 5.0 * cos(2.0 * t) - 2.0 * cos(3.0 * t) - cos(4.0 * t)
		var ny := (5.0 - hy) / 22.0
		return Vector2(cx + hx * w * 0.5, cy - h * 0.5 + ny * h)

	## 半颗心：t 在 (0, π) 是右半（x>0），(π, 2π) 是左半。两半各自凸，接缝在 x=0。
	func _half(cx: float, cy: float, w: float, h: float, right: bool) -> PackedVector2Array:
		var pts := PackedVector2Array()
		for k in range(STEPS + 1):
			var t := PI * float(k) / float(STEPS)
			if not right:
				t += PI
			pts.append(_heart_pt(cx, cy, w, h, t))
		return pts

	## 凸多边形按 x ≤ xmax 切一刀（Sutherland–Hodgman 的半平面特例）。
	func _clip_x(pts: PackedVector2Array, xmax: float) -> PackedVector2Array:
		var out := PackedVector2Array()
		var n := pts.size()
		for i in range(n):
			var a := pts[i]
			var b := pts[(i + 1) % n]
			var ain := a.x <= xmax
			var bin := b.x <= xmax
			if ain:
				out.append(a)
			if ain != bin:
				var t := (xmax - a.x) / (b.x - a.x)
				out.append(a + (b - a) * t)
		return out

	## 折线按 x 裁：高光、面包割口都要跟着填充线走，否则空着的那半格上会留下亮痕。
	func _clip_line(pts: PackedVector2Array, xmax: float) -> PackedVector2Array:
		var out := PackedVector2Array()
		for i in range(pts.size() - 1):
			var a := pts[i]
			var b := pts[i + 1]
			var ain := a.x <= xmax
			var bin := b.x <= xmax
			if ain:
				out.append(a)
			if ain != bin:
				var t := (xmax - a.x) / (b.x - a.x)
				out.append(a + (b - a) * t)
		if pts.size() > 0 and pts[pts.size() - 1].x <= xmax:
			out.append(pts[pts.size() - 1])
		return out

	func _empty_color() -> Color:
		match shape:
			SHAPE_FOOD:
				return C_FOOD_EMPTY_S
			SHAPE_WATER:
				return C_WATER_EMPTY_S
			SHAPE_FIRE:
				return C_FIRE_EMPTY_S
		return C_EMPTY_S

	func _fill_color() -> Color:
		match shape:
			SHAPE_FOOD:
				return C_FOOD_S
			SHAPE_WATER:
				return C_WATER_S
			SHAPE_FIRE:
				return C_FIRE_S
		return C_FULL_S

	func _gloss_color() -> Color:
		match shape:
			SHAPE_FOOD:
				return C_FOOD_GLOSS_S
			SHAPE_WATER:
				return C_WATER_GLOSS_S
			SHAPE_FIRE:
				return C_FIRE_GLOSS_S
		return C_GLOSS_S

	## 单位坐标（0..1 的方格）→ 像素。v 从上往下，0 是图标顶。
	func _u(cx: float, cy: float, w: float, h: float, u: float, v: float) -> Vector2:
		return Vector2(cx + (u - 0.5) * w, cy + (v - 0.5) * h)

	## 饥饿：一块牛排。宽扁肉块 + 底边一道奶白油边 + 两道割纹；
	## 没有细杆和骨节，24px 下不会退化成餐具。
	func _food_parts(cx: float, cy: float, w: float, h: float) -> Array[PackedVector2Array]:
		var slab := PackedVector2Array()
		for p in [[0.12, 0.25], [0.30, 0.21], [0.50, 0.20], [0.70, 0.21], [0.86, 0.25],
				[0.92, 0.35], [0.93, 0.49], [0.90, 0.63], [0.82, 0.73], [0.66, 0.78],
				[0.48, 0.79], [0.30, 0.76], [0.16, 0.71], [0.09, 0.61], [0.08, 0.47],
				[0.09, 0.33]]:
			slab.append(_u(cx, cy, w, h, float(p[0]), float(p[1])))
		return [slab]

	func _water_part(cx: float, cy: float, w: float, h: float) -> PackedVector2Array:
		var pts := PackedVector2Array()
		for p in [[0.50, 0.03], [0.60, 0.16], [0.70, 0.30], [0.78, 0.44], [0.83, 0.58],
				[0.84, 0.68], [0.80, 0.79], [0.72, 0.87], [0.61, 0.93], [0.50, 0.95],
				[0.39, 0.93], [0.28, 0.87], [0.20, 0.79], [0.16, 0.68], [0.17, 0.58],
				[0.22, 0.44], [0.30, 0.30], [0.40, 0.16]]:
			pts.append(_u(cx, cy, w, h, float(p[0]), float(p[1])))
		return pts

	## 火苗：单舌外焰，内焰单独画（不描边）。24px 下靠这层亮芯才读成火。
	func _fire_parts(cx: float, cy: float, w: float, h: float) -> Array[PackedVector2Array]:
		var outer := PackedVector2Array()
		for p in [[0.56, 0.02], [0.71, 0.14], [0.83, 0.28], [0.92, 0.44], [0.92, 0.58],
				[0.83, 0.70], [0.68, 0.80], [0.50, 0.86], [0.29, 0.84], [0.14, 0.76],
				[0.08, 0.64], [0.20, 0.58], [0.26, 0.46], [0.35, 0.28], [0.44, 0.12]]:
			outer.append(_u(cx, cy, w, h, float(p[0]), float(p[1])))
		return [outer]

	func _fire_core(cx: float, cy: float, w: float, h: float) -> PackedVector2Array:
		var pts := PackedVector2Array()
		for p in [[0.50, 0.33], [0.60, 0.43], [0.64, 0.56], [0.60, 0.67], [0.50, 0.73],
				[0.40, 0.67], [0.36, 0.56], [0.40, 0.43]]:
			pts.append(_u(cx, cy, w, h, float(p[0]), float(p[1])))
		return pts

	func _gloss(cx: float, cy: float, w: float, h: float) -> PackedVector2Array:
		var pts := PackedVector2Array()
		var seg: Array = []
		match shape:
			SHAPE_FOOD:
				seg = [[0.17, 0.38], [0.27, 0.30]]
			SHAPE_WATER:
				seg = [[0.38, 0.36], [0.45, 0.26]]
			SHAPE_FIRE:
				seg = [[0.36, 0.30], [0.43, 0.18]]
		for p in seg:
			pts.append(_u(cx, cy, w, h, float(p[0]), float(p[1])))
		return pts

	func _draw_heart(cx: float, cy: float, f: float, col: Color) -> void:
		# 心形本身比其它三样显「满」，按比例缩一圈；格子间距不变，读起来才和火苗/水滴同重量。
		var w := ICON_W * HEART_SCALE
		var h := ICON_H * HEART_SCALE
		var left := _half(cx, cy, w, h, false)
		var right := _half(cx, cy, w, h, true)
		var empty := _empty_color()
		var rim := _rim_color()
		# 空底：两半拼成一颗完整的暗红心，轮廓靠描边收口。
		draw_colored_polygon(left, empty)
		draw_colored_polygon(right, empty)
		if f > 0.002:
			var cut := cx - w * 0.5 + w * clampf(f, 0.0, 1.0)
			var lp := _clip_x(left, cut)
			if lp.size() >= 3:
				draw_colored_polygon(lp, col)
			if cut >= cx:
				var rp := _clip_x(right, cut)
				if rp.size() >= 3:
					draw_colored_polygon(rp, col)
			# 左上内缘一道亮线：有心跳的塑料感才不像印在屏幕上的贴纸。
			# 位置必须落在左瓣的「上内沿」（t≈1.55π–1.83π）：贴着轮廓画会被后描的
			# 外框盖住，画在 t≈1.0π 一带又跑到下缘去了——上一版就是这么白画的。
			if f > 0.70:
				var g := PackedVector2Array()
				for k in range(3):
					g.append(_heart_pt(cx, cy, w * 0.70, h * 0.70, PI * (1.63 + 0.065 * float(k))))
				var gl := C_GLOSS_S
				gl.a = 0.52
				draw_polyline(g, gl, LINE_DETAIL)
		# 轮廓：整颗心的外沿描一遍，两半共用的中线不描（否则心被劈成两半）。
		var rim_pts := PackedVector2Array()
		for k in range(STEPS * 2):
			rim_pts.append(_heart_pt(cx, cy, w, h, TAU * float(k) / float(STEPS * 2)))
		draw_polyline(rim_pts, rim, LINE_RIM)

	func _draw_parts(cx: float, cy: float, f: float, col: Color) -> void:
		var w := ICON_W
		var h := ICON_H
		var parts: Array[PackedVector2Array] = []
		var cols: Array[Color] = []
		match shape:
			SHAPE_FOOD:
				parts = _food_parts(cx, cy, w, h)
				cols = [C_FOOD_S]
			SHAPE_WATER:
				parts = [_water_part(cx, cy, w, h)]
				cols = [col]
			SHAPE_FIRE:
				parts = _fire_parts(cx, cy, w, h)
				cols = [col]
		var empty := _empty_color()
		var rim := _rim_color()
		# 先铺满所有空心块，再统一填色：骨头压在肉上时，填充不会反过来盖住骨头。
		for p in parts:
			draw_colored_polygon(p, empty)
		if f > 0.002:
			var cut := cx - w * 0.5 + w * clampf(f, 0.0, 1.0)
			for i in parts.size():
				var q := _clip_x(parts[i], cut)
				if q.size() >= 3:
					draw_colored_polygon(q, cols[mini(i, cols.size() - 1)])
			if f > 0.70:
				var g := _gloss(cx, cy, w, h)
				var gcut := _clip_line(g, cut)
				if gcut.size() >= 2:
					var gl := _gloss_color()
					gl.a = 0.48
					draw_polyline(gcut, gl, LINE_DETAIL)
			if shape == SHAPE_FOOD:
				# 底边油边 + 两道割纹：奶油色贴着下沿走，深色斜杠压在上半。
				var fat := C_FAT_S
				fat.a = 0.90
				var band := _clip_line(PackedVector2Array([
					_u(cx, cy, w, h, 0.18, 0.63),
					_u(cx, cy, w, h, 0.32, 0.70),
					_u(cx, cy, w, h, 0.48, 0.735),
					_u(cx, cy, w, h, 0.62, 0.725),
					_u(cx, cy, w, h, 0.74, 0.66),
				]), cut)
				if band.size() >= 2:
					draw_polyline(band, fat, LINE_DETAIL)
				var sear := C_SEAR_S
				for q in [[0.28, 0.34, 0.40, 0.44], [0.52, 0.30, 0.64, 0.40]]:
					var seg := _clip_line(PackedVector2Array([
						_u(cx, cy, w, h, float(q[0]), float(q[1])),
						_u(cx, cy, w, h, float(q[2]), float(q[3])),
					]), cut)
					if seg.size() >= 2:
						draw_polyline(seg, sear, LINE_DETAIL)
		for p in parts:
			var closed := p.duplicate()
			closed.append(p[0])
			draw_polyline(closed, rim, LINE_RIM)
		# 内焰最后补：不描边、不铺空底，只按填充线裁一块亮芯。
		if shape == SHAPE_FIRE and f > 0.002:
			var cut2 := cx - w * 0.5 + w * clampf(f, 0.0, 1.0)
			var core := _clip_x(_fire_core(cx, cy, w, h), cut2)
			if core.size() >= 3:
				draw_colored_polygon(core, C_FIRE_CORE_S)

	func _draw() -> void:
		var total := clampf(value / maxf(max_value, 1.0), 0.0, 1.0)
		var per := maxf(max_value, 1.0) / float(CELLS)
		var col := _fill_color()
		# 低血呼吸只给心：其余三项见底时格子已经全空，不需要再闪。
		if shape == SHAPE_HEART and total <= 0.25:
			var ph := 0.5 + 0.5 * sin(Time.get_ticks_msec() * 0.0055)
			col = C_LOW_S.lerp(C_FULL_S, 0.25 + 0.30 * ph)
		if flash > 0.0:
			col = col.lerp(Color(1.0, 0.86, 0.82), clampf(flash / 0.18, 0.0, 1.0) * 0.40)
		var cy := size.y * 0.5
		for i in range(CELLS):
			var f := clampf((value - per * float(i)) / per, 0.0, 1.0)
			var cx := CELL * (float(i) + 0.5)
			if shape == SHAPE_HEART:
				_draw_heart(cx, cy, f, col)
			else:
				_draw_parts(cx, cy, f, col)

## 格子内沿：槽底靠光源的那两侧（下、右）各一道 1px 假亮线，把格子写成"挖出来的孔"。
## StyleBox 四边只能同色，所以单开一层只画两条边。lit 是选中态：孔被铜光照得更亮。
class SlotInner extends Control:
	var lit := 0.0

	func _draw() -> void:
		var a := 0.100 + 0.080 * lit
		# 上、左两道暗（光从上方来，格子的上沿背光）——只有下、右两道亮线时，
		# 格子读成一块「凸出来的砖」；四条齐了才是「挖进去的孔」。
		draw_rect(Rect2(0.0, 0.0, size.x, 1.0), Color(0.0, 0.0, 0.0, 0.34 + 0.16 * lit), true)
		draw_rect(Rect2(0.0, 0.0, 1.0, size.y), Color(0.0, 0.0, 0.0, 0.24 + 0.12 * lit), true)
		draw_rect(Rect2(0.0, size.y - 1.0, size.x, 1.0), Color(1.0, 0.93, 0.80, a), true)
		draw_rect(Rect2(size.x - 1.0, 0.0, 1.0, size.y), Color(1.0, 0.93, 0.80, a * 0.55), true)


## 制作面板尺寸（G 键）。头部固定（标题 + 关闭提示 + 细线），下面是一段可滚内容。
## 宽度按两行行式留：上行名称最长「黑曜石护腿」，下行材料最长三样。
const CRAFT_W := 420.0
const CRAFT_HEAD := 50.0
## 一行两段：名称 16px + 材料 13px。48 = 24 + 19 + 5 的上下留白。
const CRAFT_ROW_H := 48.0
## 分组标题（工具 / 护甲 / 容器耗材）单独一行，不参与选择。
const CRAFT_GROUP_H := 24.0
const CRAFT_NAME_FS := 16
const CRAFT_COST_FS := 13
## 面板高度上限 = 视口高 - 160：给顶部任务卡和底部九格留出位置，
## 39 条配方全展开时不再把最后几条顶到屏幕外。
const CRAFT_VIEW_MARGIN := 160.0
const CRAFT_MIN_H := 240.0
## 材料不足的单项暖红。只染缺的那一样，不把整行压成警告色——
## 整行红表示「这条不能做」，单项红表示「还差这一样」。
const C_CRAFT_LACK := Color(0.94, 0.56, 0.40, 0.95)

## 手册入口：底栏右侧一行可点的页面名。
## 原来开手册只有 I/J/P 三条键，屏幕上没有任何可点的东西 —— 鼠标一直是可见的
## （全工程没有 MOUSE_MODE_CAPTURED），却只能按键。这几个按钮把页面直接摆到鼠标上，
## 键位照旧，两条路都能走。文案用页面名而不是「手册」，因为点下去是翻到那一页。
## 制作页已从手册里撤掉（就地制作面板 G 顶替），这里不再有 K。
## 背包页已并进角色页（PAGE_IDS 只有 catalog / character），原来的「背包 I」
## 指向不存在的 "bag" 页，是点了没反应的死键：撤掉，键位归到合并后的角色页。
const HB_ENTRIES := [
	["图鉴", "catalog", "J"],
	["角色 · 背包", "character", "I"],
]
var _hb_row: HBoxContainer = null

var _inv: Node = null
var _interactor: Node = null
var _cap := 20

var _root: Control = null
var _prompt: Label = null
var _prompt_pill: Panel = null
var _last_tip := ""
var _clock: Label = null
var _dn: Node = null
var _last_clock := ""
## 准星（第一/第三人称才显示；固定斜视下用的是鼠标光标，不该再画十字）
var _cross: Control = null
var _iso_cam: Node = null
var _last_view := -1

## 两个角标。右上只剩两行裸字（季节时刻 + 生态区），左上任务板是 Panel。
var _top_left: Control = null
var _top_right: Control = null
var _last_vw := -1.0
var _last_vh := -1.0
## 背包格子面板（I 键开关）
var _panel: Control = null
var _panel_bg: Panel = null
var _panel_rule: ColorRect = null
var _panel_title: Label = null
var _panel_grid: GridContainer = null
var _close_hint: Label = null
var _panel_open := false
## 每格 [底板 ColorRect, 名称 Label, 数量 Label]
var _slots: Array = []
var _counts_cache: Dictionary = {}

## 十格状态条：key → CellRow（hp / hunger / thirst）。
## 三条坐在九格工具条正上方，不垫任何底板（需求原话「无需底栏」）。
## 体温不再用十格条，改到右上角独立温度计。
var _gauges := {}
var _temp_thermo: Control = null
var _temp_label: Label = null
var _temp_value := 37.0
var _survival: Node = null
var _vignette_mat: ShaderMaterial = null
## 任务目标（左上任务板）：24px 主体 + 13px 两行提示 + 键位小片
var _quest_line: Label = null
var _quest_tip: Label = null
var _quest_cap: Label = null
var _quest: Node = null
var _last_quest := ""
var _last_quest_tip := ""
## 键位小片：动作句归提示行，主键位单独画成右上一枚小片，不再挤在句子里被截断。
var _quest_key_chip: Panel = null
var _quest_key: Label = null
var _last_quest_key := ""
## 工具腰带：id → {panel, icon, key}；_belt_sig 是「拥有集合 + 当前装备」的签名
var _belt_panel: Control = null
var _belt_slots := {}
## 键位组：每组一个数字 + 一条括住该组的细线。存下来是为了「当前件」提亮它。
var _belt_keys: Array = []
var _belt_sig := ""
var _building: Node = null
var _tools: Node = null
## 地域（生态区）一行：只显示“冷地/野外”，不解释、不加任务。
var _zone_line: Label = null
var _last_zone := ""
var _zone_name := ""

## 天气角标（右上第一区）。玩家被雨淋、被雾遮、雪地发亮却不知道「为什么」，
## 只会当成画面 bug；一行天气名就把观感异常转成预期内的变化。
## 没有天气图标贴图，用一枚随天气变色的 8×8 圆点占图标位（颜色即信息）。
## 烹饪进度（屏幕中央偏下，单独一行）：没有烹饪时不显示。
## 不塞进 _prompt —— 那一行每帧被交互文本覆盖，烤到一半走过去看别的就没了进度。
var _cook_line: Label = null
var _cook_pill: Panel = null
var _cooking: Node = null
var _last_cook := ""
## 生存警告行（屏幕中下，准星提示上方）：只在有危险时出现
var _warn: Label = null
var _warn_pill: Panel = null
var _last_warn := ""
## 死亡遮罩与受击红晕
var _death: Control = null
var _hurt_pulse := 0.0
var _stat_poll := 0.0

## 制作面板（G 键）：工具系统有完整的 craft()，但没有任何按键入口——
## 玩家采了木头和燧石，永远造不出石斧，MVP 的「造斧砍树」整条线断在这里。
## 面板里每一行 = 一个配方，材料够的亮、不够的暗，方向键/数字键选、回车造。
var _craft_panel: Control = null
var _craft_scroll: ScrollContainer = null
var _craft_list: VBoxContainer = null
## 每个可选项一条记录（行容器 + 两段文字 + 状态），和 _craft_ids 一一对应。
var _craft_rows: Array = []
## 面板显示顺序（分组后）＝键盘选择顺序。和 _craft_selected() 共用这一份，
## 两边各自从 TOOL_DEFS 重新拼顺序的话，选中第 N 行造出来的可能是另一件。
var _craft_ids: Array = []
var _craft_open := false
var _craft_sel := 0

## 木箱面板：两列（左=木箱，右=背包）。点一行搬一叠，不需要记快捷键。
## 面板只在玩家按 E 打开木箱时出现；关闭后 _chest 置空，避免指向已删除的箱子。
var _chest_panel: Panel = null
var _chest_title: Label = null
var _chest_hint: Label = null
var _chest_rows: Array = []
var _chest: Node = null
var _chest_open := false
const CHEST_W := 620.0
## 操作反馈行（tools/building 的 notice 信号）。没有它的时候，制作失败、
## 砍树没斧、背包满这三类最常见的「没反应」全部是静默的——玩家只会觉得按键坏了。
var _notice_line: Label = null
var _notice_pill: Panel = null
var _last_notice := ""
var _notice_t := 0.0
const NOTICE_HOLD := 2.2
# 夜间整层压暗（见 _tick_dim）：_dim 是当前乘数，_dim_t 是重算节流计时
var _dim := 1.0
var _dim_t := 0.0

func _ready() -> void:
	# 让世界里的固定水源/木箱/棚屋能通过组找到 HUD 弹提示，而不是各自猜路径。
	add_to_group(&"hud")
	layer = 10
	_build()
	_inv = get_tree().get_first_node_in_group(&"inventory")
	_interactor = get_tree().get_first_node_in_group(&"interactor")
	if _interactor == null:
		# 兜底不要用 current_scene：脚本化实例化场景时它是 null（截图/测试脚本就是这样），
		# HUD 自己就挂在 World 下，直接从父节点找更稳
		var host := get_parent()
		if host != null:
			_interactor = host.find_child("Interactor", true, false)
	if _inv != null:
		_cap = int(_inv.get("capacity"))
		_inv.connect(&"changed", _on_changed)
		_on_changed(_inv.get("counts"), 0, _cap)
	_bind_systems()
	# 首帧就把四条状态条画对：等第一次 changed 信号会有一瞬间的四条全空，
	# 玩家会以为「我一出生就快死了」。
	_tick_stats()
	# 键位行的宽度是按字体量的，而建节点那一刻中文字体回退还没生效，
	# 量出来的宽度偏小 —— 右对齐时最后两个 chip 会顶出屏幕。
	# 等一帧让字体落定，再按真实宽度重排一次。
	_layout_hint.call_deferred()

## 绑定 survival / quest / tools / building。
## 这些节点可能比 HUD 晚一帧进树（world.tscn 的子节点顺序），
## 所以**不能**在 _ready 里一次性判定「没有就放弃」：全都延到 _process 里按需再找。
func _bind_systems() -> void:
	_survival = get_tree().get_first_node_in_group(&"survival")
	if _survival != null and _survival.has_signal(&"changed"):
		_survival.connect(&"changed", _on_stats_changed)
	_quest = get_tree().get_first_node_in_group(&"quest")
	_tools = get_tree().get_first_node_in_group(&"tools")
	_building = get_tree().get_first_node_in_group(&"building")
	# 两个系统的 notice 都必须接：tools 的「需要靠近工作台 / 材料不足 / 背包满」
	# 与 building 的「材料不够 / 这里放不下」是目前唯一的失败反馈渠道。
	if _tools != null and _tools.has_signal(&"notice"):
		_tools.connect(&"notice", _on_notice)
	if _building != null and _building.has_signal(&"notice"):
		_building.connect(&"notice", _on_notice)
	# 建造模式切换只弹一条短提示（不再常驻左上角第一行）
	if _building != null and _building.has_signal(&"mode_changed"):
		_building.connect(&"mode_changed", _on_build_mode)

func _on_notice(text: String) -> void:
	if text.is_empty():
		return
	_last_notice = text
	_notice_t = NOTICE_HOLD
	if _notice_line != null:
		_pill_set(_notice_pill, _notice_line, text, FS_BODY, DY_NOTICE)
		_notice_pill.modulate.a = 1.0

## 公共提示入口：水源「需要容器」、木箱容量、棚屋保温说明都走这里。
func notice(text: String) -> void:
	_on_notice(text)


func _build() -> void:
	_root = Control.new()
	_root.name = "HUDRoot"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)

	# 低血暗角垫在所有 HUD 元素下面：它是屏幕效果，不该盖住文字。
	_build_vignette()

	# ---- 屏幕底部：一条横栏（工具 / 负重）----
	_build_bottombar()
	# ---- 装备栏正上方：三组十格状态（裸画，无底板）----
	_build_gauges()
	# ---- 右上角：体温温度计（独立于底部三组状态条）----
	_build_thermometer()
	# ---- 屏幕中下：准星提示（胶囊）----
	_prompt_pill = _mk_pill("PromptPill", Control.PRESET_CENTER_BOTTOM, 0, DY_PROMPT, C_PANEL_EDGE)
	_prompt = _mk_label("", FS_EMPH, C_BODY, true)
	_prompt.name = "Prompt"
	_prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_prompt.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_prompt_pill.add_child(_prompt)
	_prompt_pill.visible = false

	# ---- 屏幕正中：准星（第一/第三人称）----
	_cross = Control.new()
	_cross.name = "Crosshair"
	_cross.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cross.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_cross.size = Vector2(18, 18)
	_cross.position = Vector2(-9, -9)
	# 融合后两档都用屏幕中心准星，初始就该显示（不用等第一帧 _tick_cross）
	_cross.visible = true
	_root.add_child(_cross)
	# 十字：两条 1.5px 短线（和地图/状态图标同一道线宽）+ 中心点。
	# 用 ColorRect 而不是贴图，省掉一个资源依赖。两条线都要穿过中心再被点盖住，
	# 否则会画成一个只有左上两条臂的 L 形。
	for d in [[Vector2(8.25, 0), Vector2(1.5, 18)], [Vector2(0, 8.25), Vector2(18, 1.5)]]:
		var bar := ColorRect.new()
		bar.color = Color(1, 1, 1, 0.82)
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bar.size = d[1]
		bar.position = d[0]
		_cross.add_child(bar)
	var dot := ColorRect.new()
	dot.color = Color(0.12, 0.10, 0.08, 0.9)
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dot.size = Vector2(3, 3)
	dot.position = Vector2(7.5, 7.5)
	_cross.add_child(dot)

	# ---- 右上：季节时刻 + 地点，两行字贴 128 地图的左边 ----
	# 地图 128 贴右上（y=16、右沿 1584），这两行让到它左边：右沿 =
	# 屏宽 - 16(留白) - 128(地图) - 12(缝) = 离右边缘 156。
	# 不垫面板：右上已经有地图这一件「大东西」，再压一块纸就是两块贴纸，
	# 还会和左上的任务板抢主体。裸字 + 3px 描边就够读。
	_top_right = Control.new()
	_top_right.name = "TopRight"
	_top_right.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_top_right)
	# 两行字在地图上垂直居中（地图 y16-144，中心 80；两行总 52 → 起点 54），
	# 这样读起来是「地图的图注」，而不是飘在屏幕顶上的一行字。
	_place(_top_right, Control.PRESET_TOP_RIGHT, -156, 54, Vector2(TR_W, 52))

	# 时刻（右对齐贴地图）：季节 + 昼夜 + 时刻合成一行，夜里换冷色
	_clock = _mk_label("", FS_EMPH, C_EMPH, true)
	_clock.name = "Clock"
	_clock.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_clock.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_clock.position = Vector2(0, 0)
	_clock.size = Vector2(TR_W, 26)
	_clock.clip_text = true
	_top_right.add_child(_clock)

	# 地点：只写生态区名，不再缀「第三人称」—— 视角在画面里就看得见，
	# 写一行「第几人称」等于把相机设置贴在脸旁边。
	# 14px（FS_BODY）而不是 12：12 在亮草地上只剩一片灰，14 是 HUD 的第二档正文。
	_zone_line = _mk_label("野外", FS_BODY, C_LABEL, true)
	_zone_line.name = "Zone"
	_zone_line.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_zone_line.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_zone_line.position = Vector2(0, 30)
	_zone_line.size = Vector2(TR_W, 20)
	_zone_line.clip_text = true
	_top_right.add_child(_zone_line)
	# 裸字压草地：默认 2px / 0.55 的描边只剩一圈灰雾，两行统一提到 3px / 0.92
	for lbl in [_clock, _zone_line]:
		(lbl as Label).add_theme_color_override("font_outline_color", Color(0.055, 0.050, 0.040, 0.92))
		(lbl as Label).add_theme_constant_override("outline_size", 3)

	# ---- 左上：当前目标，一块 380 宽的装裱纸 ----
	# 任务从右上第三行（19px）搬到左上并放大到 22px：这一屏唯一必须一直看见的
	# 就是「下一步做什么」，尺寸给到第一档。手持件与人称撤了 —— 手里哪把家伙
	# 底栏九格的黄铜框已经在说，不必再写一遍名字。
	_top_left = Panel.new()
	_top_left.name = "TopLeft"
	_top_left.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_top_left.add_theme_stylebox_override("panel", _sb_card(0.32))
	_root.add_child(_top_left)
	_place(_top_left, Control.PRESET_TOP_LEFT, 22, 12, Vector2(TL_TASK_W, TL_TASK_H))

	var qf := QuestFrame.new()
	qf.name = "QuestFrame"
	qf.position = Vector2.ZERO
	qf.size = Vector2(TL_TASK_W, TL_TASK_H)
	qf.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_top_left.add_child(qf)

	# 小标题：不写「任务」写「当前目标」，和角色页的分栏标题同一档铜字
	_quest_cap = _mk_label("当前目标", FS_LABEL, C_GOLD)
	_quest_cap.name = "QuestCap"
	_quest_cap.position = Vector2(12, 4)
	_quest_cap.size = Vector2(TL_TASK_W - 24.0, 18)
	_quest_cap.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_quest_cap.clip_text = true
	_top_left.add_child(_quest_cap)

	# 键位小片：只放当前步的主键（[B] / [T] / [E]），和动作句分开。
	# 动作句写「做什么」，小片写「按哪个键」——长句被压成两行时键位也不会跟着被截。
	_quest_key_chip = Panel.new()
	_quest_key_chip.name = "QuestKey"
	_quest_key_chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_quest_key_chip.add_theme_stylebox_override("panel", _sb_hb(false))
	_quest_key_chip.visible = false
	_top_left.add_child(_quest_key_chip)
	_quest_key = _mk_label("", FS_LABEL, C_GOLD)
	_quest_key.name = "QuestKeyText"
	_quest_key.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_quest_key.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_quest_key.clip_text = true
	_quest_key_chip.add_child(_quest_key)

	# 任务正文 24px：原在右上第三行是 16px（FS_EMPH），移到左上后放大 ——
	# 「下一步做什么」是这一屏唯一必须一直看见的东西，字号给到第一档。
	_quest_line = _mk_label("", 24, C_EMPH, true)
	_quest_line.name = "QuestLine"
	_quest_line.position = Vector2(12, 22)
	_quest_line.size = Vector2(TL_TASK_W - 24.0, 32)
	_quest_line.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_quest_line.clip_text = true
	_quest_line.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_top_left.add_child(_quest_line)

	# 提示比正文矮两档：同一块纸上要能分出「要做什么」和「怎么做」。
	# 允许两行：t8 这种 40 余字的步骤单行必然截断，13px + 两行刚好读完。
	_quest_tip = _mk_label("", FS_LABEL, C_LABEL)
	_quest_tip.name = "QuestTip"
	_quest_tip.position = Vector2(12, 54)
	_quest_tip.size = Vector2(TL_TASK_W - 24.0, 36)
	_quest_tip.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	_quest_tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_quest_tip.max_lines_visible = 2
	_quest_tip.clip_text = true
	_top_left.add_child(_quest_tip)

	# ---- 屏幕中下（准星提示上方）：生存警告（胶囊，警示描边）----
	# 单独一行而不是复用准星提示：提示那一行每帧被交互文本覆盖，
	# 濒死警告放进去会「鼠标一移到树上就没了」，正好在玩家最需要看的时候消失。
	_warn_pill = _mk_pill("WarnPill", Control.PRESET_CENTER_BOTTOM, 0, DY_WARN, C_WARN_EDGE)
	_warn = _mk_label("", FS_BODY, Color(C_ALERT.r, C_ALERT.g, C_ALERT.b, 0.96))
	_warn.name = "Warn"
	_warn.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_warn.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_warn_pill.add_child(_warn)
	_warn_pill.visible = false

	# ---- 屏幕中下（警告下面）：烹饪进度（胶囊）----
	# 独立一行而不是并进 _warn：两者会同时成立（在火边烤着肉、同时快饿死），
	# 共用一行就会互相覆盖，正好在最需要看清进度的时候。
	_cook_pill = _mk_pill("CookPill", Control.PRESET_CENTER_BOTTOM, 0, DY_COOK, C_PANEL_EDGE)
	_cook_line = _mk_label("", FS_BODY, Color(1.0, 0.84, 0.56, 0.94))
	_cook_line.name = "Cook"
	_cook_line.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_cook_line.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_cook_pill.add_child(_cook_line)
	_cook_pill.visible = false

	# ---- 屏幕中下（警告上面）：操作反馈（胶囊）----
	# 放在 _warn(-196) 上方 28px：制作/砍树/建造的失败提示是「刚做了什么」的即时回应，
	# 视线本来就盯着准星附近，跑去看左下角那行 12px 的操作说明是不现实的。
	# 不能和 _warn 共用一行：两者会同时成立（快饿死时还想造东西）。
	_notice_pill = _mk_pill("NoticePill", Control.PRESET_CENTER_BOTTOM, 0, DY_NOTICE, C_PANEL_EDGE)
	_notice_line = _mk_label("", FS_BODY, Color(1.0, 0.92, 0.72, 0.96))
	_notice_line.name = "Notice"
	_notice_line.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_notice_line.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_notice_pill.add_child(_notice_line)
	_notice_pill.visible = false

	# ---- 底栏右侧：手册入口（不再有常驻键位表）----
	_build_handbook_entry()

	_build_panel()
	_build_craft_panel()
	_build_chest_panel()
	# 死亡遮罩必须是 _root 的最后一个子节点，才能压住上面所有常驻 UI。
	_build_death()
	# 调试/截图用：启动即展开背包面板（`-- --bag`）。正式玩法仍用 I 键开关，
	# 这个开关只影响首帧，方便自动截图核对排版。
	if "--bag" in OS.get_cmdline_user_args():
		_toggle_panel()
	# 同上，制作面板的截图开关
	if "--craft" in OS.get_cmdline_user_args():
		_toggle_craft()

## 手册入口行的位置只管自己：常驻键位表已删，这里不再有第二行要拼。
func _layout_hint() -> void:
	_layout_handbook_entry()
func _build_handbook_entry() -> void:
	_hb_row = HBoxContainer.new()
	_hb_row.name = "HandbookEntry"
	_hb_row.add_theme_constant_override("separation", 6)
	_hb_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_hb_row)

	for e in HB_ENTRIES:
		var page := String(e[0])
		var key := String(e[2])
		var kw := _text_w(key, FS_LABEL)
		# 宽度按「页名 + 键位」自己算：两个按钮高度统一 22、宽度跟着字走。
		var bw := 8.0 + _text_w(page, FS_LABEL) + 6.0 + kw + 8.0
		var b := Button.new()
		b.name = "HB_" + String(e[1])
		# 页名与键位分两级：页名是正文色、键位压到说明色。
		b.text = page
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.focus_mode = Control.FOCUS_NONE
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.custom_minimum_size = Vector2(bw, 22)
		b.add_theme_font_size_override("font_size", FS_LABEL)
		b.add_theme_color_override("font_color", C_BODY)
		b.add_theme_color_override("font_hover_color", C_EMPH)
		b.add_theme_color_override("font_pressed_color", C_EMPH)
		b.add_theme_stylebox_override("normal", _sb_hb(false))
		b.add_theme_stylebox_override("hover", _sb_hb(true))
		b.add_theme_stylebox_override("pressed", _sb_hb(true))
		b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
		b.pressed.connect(_open_handbook.bind(String(e[1])))
		_hb_row.add_child(b)

		# 键位字母贴在按钮右内沿：页名左对齐，键位右对齐，中间留白自然拉开。
		var kl := _mk_label(key, FS_LABEL, C_LABEL)
		kl.position = Vector2(bw - 8.0 - kw, 0.0)
		kl.size = Vector2(kw, 22)
		kl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		kl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		kl.clip_text = true
		kl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(kl)

## 入口按钮底样：底栏同一种板切下来的一小片 —— 同一份不透明底色、同一道 1px 板沿、
## 同一个零圆角。悬停换成「当前格」那档亮底 + 暖金边，和九格选中态同一套语言。
func _sb_hb(hi: bool) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	# 常态是「一片细铜框」而不是「一格格子」：底透明、只有一道 1px 铜边。
	# 四块实心暗块贴成一排，会成为全屏唯一的圆角矩形，和九格/任务板都不同族。
	# 悬停才把底填亮 —— 那时它才需要「我是可以点的那一个」。
	sb.bg_color = C_CELL_ON if hi else Color(0.020, 0.018, 0.014, 0.34)
	sb.set_corner_radius_all(0)
	sb.set_border_width_all(1)
	sb.border_color = Color(C_GOLD.r, C_GOLD.g, C_GOLD.b, 0.92) if hi \
		else Color(C_GOLD.r, C_GOLD.g, C_GOLD.b, 0.42)
	sb.content_margin_left = 8.0
	sb.content_margin_right = 8.0
	sb.content_margin_top = 2.0
	sb.content_margin_bottom = 2.0
	return sb

## 入口行位置：优先塞进底栏右侧那块空地（x 在底栏右沿之外），塞不下时
## 整行抬到底栏上方 —— 和键位行同一套夹取逻辑，1280 下不许压到底栏。
func _layout_handbook_entry() -> void:
	if _hb_row == null:
		return
	var vw := _viewport_w()
	if vw <= 1.0:
		vw = 1600.0
	var need := _hb_row.get_combined_minimum_size().x
	if need <= 1.0:
		need = 250.0
	var side := (vw - BAR_W) * 0.5 - 18.0
	# 两行同一个网格：入口行 22 高、键位行 18 高，行距 8，两行右沿都在 -18。
	# 底行（键位）压着底栏下沿（BAR_DY），入口行正好坐在它上方 8px。
	var dy := BAR_DY - 22.0 - 8.0
	if need > side:
		dy = BAR_DY - BAR_H - 34.0 - 30.0
	_place(_hb_row, Control.PRESET_BOTTOM_RIGHT, -18, dy, Vector2(need, 22))

## 点入口 = 开手册那一页。背包面板（I 的旧弹窗）开着时先收掉，
## 免得两层物品栏叠在一起。
func _open_handbook(page: String) -> void:
	if _panel_open:
		close_bag()
	var p := get_parent()
	if p == null or not p.has_node("MenuUI"):
		return
	var menu := p.get_node("MenuUI")
	if menu != null and menu.has_method("open_page"):
		menu.call("open_page", page)

## 制作面板（G 键）：列出 tools.gd 的全部配方，材料够的亮、不够的暗。
## 不加鼠标点选——项目里所有面板都是键盘操作，HUD 一直是 MOUSE_FILTER_IGNORE，
## 一旦这里收鼠标事件，第三人称的拖拽视角就会被面板吃掉。
##
## 头部（标题 / 键位提示 / 细线）固定，只有内容区滚动：配方从 20 条涨到 39 条后，
## 按行数算高的面板在 900 视口里会到 1074 px，最后 7 条落在屏幕外却仍能被 ↑↓ 选中。
## 现在面板高夹在「视口高 - 160」，内容区用 ScrollContainer，选中哪一行就把它滚进来。
func _build_craft_panel() -> void:
	_craft_panel = Control.new()
	_craft_panel.name = "CraftPanel"
	_craft_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_craft_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_craft_panel.visible = false
	_root.add_child(_craft_panel)

	var bg := Panel.new()
	bg.name = "Bg"
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg.add_theme_stylebox_override("panel", _sb_panel())
	_craft_panel.add_child(bg)

	var rule := ColorRect.new()
	rule.name = "Rule"
	rule.color = Color(C_GOLD.r, C_GOLD.g, C_GOLD.b, 0.55)
	# 和背包面板同样的坑：规则线必须显式定位到标题下沿，否则停在面板原点。
	rule.position = Vector2(20, 42)
	rule.size = Vector2(CRAFT_W - 40.0, 1)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_craft_panel.add_child(rule)

	var title := _mk_label("制作", 18, C_EMPH, true)
	title.name = "Title"
	title.position = Vector2(20, 10)
	title.size = Vector2(300, 28)
	title.clip_text = true
	_craft_panel.add_child(title)

	var close := _mk_label("[G] 关闭   [↑↓] 选择   [回车] 制作", FS_BODY,
		C_LABEL)
	close.name = "Close"
	close.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	close.position = Vector2(CRAFT_W - 20.0 - 300.0, 16)
	close.size = Vector2(300, 22)
	close.clip_text = true
	_craft_panel.add_child(close)

	# 内容区：只滚这一块。mouse_filter 保持 IGNORE，滚轮/拖滚动条都不抢镜头拖拽，
	# 滚动只由键盘选择驱动（ScrollContainer 仍提供滚动条作为「下面还有」的指示）。
	_craft_scroll = ScrollContainer.new()
	_craft_scroll.name = "Scroll"
	_craft_scroll.position = Vector2(20, CRAFT_HEAD)
	_craft_scroll.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_craft_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_craft_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_craft_panel.add_child(_craft_scroll)

	_craft_list = VBoxContainer.new()
	_craft_list.name = "List"
	_craft_list.add_theme_constant_override("separation", 2)
	_craft_list.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_craft_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_craft_scroll.add_child(_craft_list)

	_craft_panel.size = Vector2(CRAFT_W, CRAFT_MIN_H)
	_place(_craft_panel, Control.PRESET_CENTER, 0, 0, Vector2(CRAFT_W, CRAFT_MIN_H))
	(bg as Panel).size = Vector2(CRAFT_W, CRAFT_MIN_H)
	_craft_scroll.size = Vector2(CRAFT_W - 40.0, CRAFT_MIN_H - CRAFT_HEAD - 10.0)

## 木箱面板：左列是箱子里的东西（点一行取回），右列是背包（点一行存入）。
## 不弹物品输入框：鼠标点选已经足够，也避免在 HUD 里再造一套键盘焦点系统。
func _build_chest_panel() -> void:
	_chest_panel = Panel.new()
	_chest_panel.name = "ChestPanel"
	_chest_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_chest_panel.add_theme_stylebox_override("panel", _sb_panel())
	_chest_panel.visible = false
	_root.add_child(_chest_panel)

	_chest_title = _mk_label("木箱", 18, C_EMPH, true)
	_chest_title.name = "Title"
	_chest_title.position = Vector2(20, 10)
	_chest_title.size = Vector2(260, 28)
	_chest_panel.add_child(_chest_title)

	var close := Button.new()
	close.name = "Close"
	close.text = "[Esc] 关闭"
	close.position = Vector2(CHEST_W - 130.0, 8)
	close.size = Vector2(112, 26)
	close.alignment = HORIZONTAL_ALIGNMENT_RIGHT
	close.add_theme_font_size_override("font_size", FS_BODY)
	close.add_theme_color_override("font_color", C_LABEL)
	close.add_theme_stylebox_override("normal", _sb_track())
	close.add_theme_stylebox_override("hover", _sb_key())
	close.pressed.connect(_close_chest)
	_chest_panel.add_child(close)

	_chest_hint = _mk_label("点左边的物品取回背包，点右边的物品存进木箱。", FS_LABEL, C_DIM)
	_chest_hint.position = Vector2(20, 42)
	_chest_hint.size = Vector2(CHEST_W - 40.0, 22)
	_chest_panel.add_child(_chest_hint)

	var rule := ColorRect.new()
	rule.name = "Rule"
	rule.color = Color(C_GOLD.r, C_GOLD.g, C_GOLD.b, 0.55)
	rule.position = Vector2(20, 68)
	rule.size = Vector2(CHEST_W - 40.0, 1)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_chest_panel.add_child(rule)

	_place(_chest_panel, Control.PRESET_CENTER, 0, 0, Vector2(CHEST_W, 420))

## 打开/关闭木箱。chest.gd 的 _on_interact() 只负责找到 HUD 并把 self 传进来。
func toggle_chest(chest: Node) -> void:
	if chest == null or not is_instance_valid(chest):
		return
	if _chest_open and _chest == chest:
		_close_chest()
		return
	_chest = chest
	_chest_open = true
	if _chest.has_method("set_open"):
		_chest.call("set_open", true)
	_chest_panel.visible = true
	_refresh_chest()
	_sfx("ui_open")

func _close_chest() -> void:
	if _chest != null and is_instance_valid(_chest) and _chest.has_method("set_open"):
		_chest.call("set_open", false)
	_chest = null
	_chest_open = false
	if _chest_panel != null:
		_chest_panel.visible = false
	_sfx("ui_close")

func refresh_chest() -> void:
	if _chest_open:
		_refresh_chest()

func _refresh_chest() -> void:
	if _chest_panel == null or not _chest_open:
		return
	for row in _chest_rows:
		if is_instance_valid(row):
			row.queue_free()
	_chest_rows.clear()
	if _chest == null or not is_instance_valid(_chest):
		_close_chest()
		return
	var chest_counts: Dictionary = {}
	var inv_counts: Dictionary = {}
	if _chest.has_method("storage_counts"):
		var got = _chest.call("storage_counts")
		if got is Dictionary:
			chest_counts = got
	if _inv != null and _inv.get("counts") is Dictionary:
		inv_counts = _inv.get("counts")
	var cap := 12
	if _chest.has_method("capacity"):
		cap = int(_chest.call("capacity"))
	var total := 0
	for k in chest_counts:
		total += int(chest_counts[k])
	_chest_title.text = "木箱   %d/%d" % [total, cap]

	var left := _order_kinds(chest_counts)
	var right := _order_kinds(inv_counts)
	var y := 92.0
	var max_rows := 8
	# 左列：箱子 → 背包
	var left_title := _mk_label("木箱里的东西（点一下取回）", FS_LABEL, C_LABEL)
	left_title.position = Vector2(20, 72)
	left_title.size = Vector2(280, 20)
	left_title.clip_text = true
	_chest_panel.add_child(left_title)
	_chest_rows.append(left_title)
	var right_title := _mk_label("背包（点一下存入）", FS_LABEL, C_LABEL)
	right_title.position = Vector2(330, 72)
	right_title.size = Vector2(260, 20)
	right_title.clip_text = true
	_chest_panel.add_child(right_title)
	_chest_rows.append(right_title)
	for i in range(mini(left.size(), max_rows)):
		var k := String(left[i])
		var b := _mk_chest_button("%s x%d   → 取回" % [_zh(k), int(chest_counts.get(k, 0))],
			Vector2(20, y), 280.0)
		b.pressed.connect(_on_chest_take.bind(k))
		_chest_panel.add_child(b)
		_chest_rows.append(b)
		y += 30.0
	var right_y := 92.0
	for i in range(mini(right.size(), max_rows)):
		var k := String(right[i])
		var b := _mk_chest_button("%s x%d   → 存入" % [_zh(k), int(inv_counts.get(k, 0))],
			Vector2(330, right_y), 260.0)
		b.pressed.connect(_on_chest_put.bind(k))
		_chest_panel.add_child(b)
		_chest_rows.append(b)
		right_y += 30.0

	var h := 112.0 + float(maxi(1, mini(maxi(left.size(), right.size()), max_rows))) * 30.0
	_place(_chest_panel, Control.PRESET_CENTER, 0, 0, Vector2(CHEST_W, h))

func _mk_chest_button(text: String, pos: Vector2, w: float) -> Button:
	var b := Button.new()
	b.text = text
	b.position = pos
	b.size = Vector2(w, 28)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.clip_text = true
	b.add_theme_font_size_override("font_size", FS_EMPH)
	b.add_theme_color_override("font_color", C_BODY)
	b.add_theme_stylebox_override("normal", _sb_track())
	b.add_theme_stylebox_override("hover", _sb_key())
	return b

func _on_chest_take(kind: String) -> void:
	if _chest != null and is_instance_valid(_chest) and _chest.has_method("withdraw_to_inventory"):
		var got := int(_chest.call("withdraw_to_inventory", kind))
		if got <= 0:
			notice("取不回来：背包满了")
	_refresh_chest()

func _on_chest_put(kind: String) -> void:
	if _chest != null and is_instance_valid(_chest) and _chest.has_method("deposit_from_inventory"):
		var got := int(_chest.call("deposit_from_inventory", kind))
		if got <= 0:
			notice("存不进去：木箱满了")
	_refresh_chest()


## 刷新配方列表：分组标题 + 每条配方一行两段（名称 16px / 材料 13px）。
## 已经拥有的工具标「已有」并压灰，避免玩家反复选一个造不出来的东西。
## 分组只改显示顺序：_craft_ids 与 _craft_rows 在同一遍循环里生成，
## 键盘选中下标永远指向同一件 —— 两边各自从 TOOL_DEFS 拼顺序会按回车造错东西。
func _refresh_craft() -> void:
	if _craft_panel == null or _craft_list == null:
		return
	if _tools == null or not is_instance_valid(_tools):
		_tools = get_tree().get_first_node_in_group(&"tools")
	for child in _craft_list.get_children():
		_craft_list.remove_child(child)
		child.queue_free()
	_craft_rows.clear()
	_craft_ids.clear()
	if _tools == null:
		_layout_craft_panel(0.0)
		return

	var defs: Dictionary = {}
	if _tools.get_script() != null:
		var m: Dictionary = _tools.get_script().get_script_constant_map()
		if m.has("TOOL_DEFS"):
			defs = m["TOOL_DEFS"]
	# 三个分区：能拿在手上的工具、六位护甲、容器与耗材。
	var groups := [
		{"title": "工具与武器", "ids": []},
		{"title": "护甲", "ids": []},
		{"title": "容器与耗材", "ids": []},
	]
	for id in defs:
		var def: Dictionary = defs[id]
		var g := 0
		if String(def.get("slot", "")) != "":
			g = 1
		elif not bool(def.get("equip", true)):
			g = 2
		(groups[g]["ids"] as Array).append(id)

	var rw := CRAFT_W - 60.0
	var total_h := 0.0
	for group in groups:
		var ids: Array = group["ids"]
		if ids.is_empty():
			continue
		total_h += _add_craft_group(String(group["title"]), rw)
		for id in ids:
			total_h += _add_craft_row(String(id), defs[id], rw)
	_craft_sel = clampi(_craft_sel, 0, maxi(0, _craft_ids.size() - 1))
	_craft_apply_sel()
	_layout_craft_panel(total_h)
	_scroll_craft_sel()

## 分区标题：铜色小字，只负责断开「工具 / 护甲 / 耗材」三段，不参与选择。
func _add_craft_group(title: String, rw: float) -> float:
	var head := _mk_label(title, FS_LABEL, C_GOLD)
	head.custom_minimum_size = Vector2(rw, CRAFT_GROUP_H)
	head.size = Vector2(rw, CRAFT_GROUP_H)
	head.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	head.clip_text = true
	_craft_list.add_child(head)
	return CRAFT_GROUP_H + 2.0

## 一行两段：上行名称（16px），下行材料表（13px）。缺的那一样单独暖红，
## 整行不再用一个颜色含混地表示「缺料 / 缺工作台 / 已有」三种状态。
func _add_craft_row(id: String, def: Dictionary, rw: float) -> float:
	var idx := _craft_rows.size()
	var row := Control.new()
	row.name = "Row%d" % idx
	row.custom_minimum_size = Vector2(rw, CRAFT_ROW_H)
	row.size = Vector2(rw, CRAFT_ROW_H)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_craft_list.add_child(row)

	var nm := _mk_label("", CRAFT_NAME_FS, C_BODY)
	nm.name = "Name"
	nm.position = Vector2(10, 2)
	nm.size = Vector2(rw - 20.0, 24)
	nm.clip_text = true
	nm.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.add_child(nm)

	var cost_row := HBoxContainer.new()
	cost_row.name = "Cost"
	cost_row.position = Vector2(10, 26)
	cost_row.size = Vector2(rw - 20.0, 19)
	cost_row.add_theme_constant_override("separation", 12)
	cost_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(cost_row)

	var owned := false
	if _tools.has_method("has_tool"):
		owned = bool(_tools.call("has_tool", id))
	var can := not owned
	var cost: Dictionary = def.get("cost", {})
	for k in cost:
		var need := int(cost[k])
		var have := 0
		if _inv != null and _inv.has_method("count_of"):
			have = int(_inv.call("count_of", k))
		if have < need:
			can = false
		var part := _mk_label("%s %d/%d" % [_zh(String(k)), have, need],
			CRAFT_COST_FS, C_LABEL)
		part.clip_text = true
		part.custom_minimum_size = Vector2(_text_w(part.text, CRAFT_COST_FS) + 4.0, 18)
		if owned:
			part.add_theme_color_override("font_color", C_DIM)
		elif have < need:
			part.add_theme_color_override("font_color", C_CRAFT_LACK)
		cost_row.add_child(part)

	# 工作台门槛必须写进面板，但**不能顶掉材料表**：craft() 里 bench 判定排在
	# 材料之前，站得远远的按回车会失败且一分材料不扣。只显示「需靠近工作台」
	# 而不显示「木头 1/1」，玩家既不知道缺什么、也不知道走到工作台后还差什么。
	var need_bench := bool(def.get("bench", false))
	var bench_ok := true
	if need_bench:
		bench_ok = _bench_in_reach()
		if not bench_ok:
			can = false
		var tag := _mk_label("需靠近工作台" if not bench_ok else "工作台",
			CRAFT_COST_FS, Color(0.66, 0.70, 0.86, 0.88) if not bench_ok else C_DIM)
		tag.clip_text = true
		tag.custom_minimum_size = Vector2(_text_w(tag.text, CRAFT_COST_FS) + 4.0, 18)
		cost_row.add_child(tag)

	_craft_rows.append({
		"row": row,
		"name": nm,
		"id": id,
		"title": String(def.get("name", id)),
		"owned": owned,
		"can": can,
		"bench": need_bench,
		"bench_ok": bench_ok,
	})
	_craft_ids.append(id)
	return CRAFT_ROW_H + 2.0

## 只重写选中态：↑↓ 不重建列表，滚动位置和节点身份都留着，行不会闪。
func _craft_apply_sel() -> void:
	for i in range(_craft_rows.size()):
		var e: Dictionary = _craft_rows[i]
		var nm: Label = e["name"]
		var owned := bool(e["owned"])
		var t := String(e["title"])
		if owned:
			t += "   （已有）"
		# 选中行加箭头前缀：不加高亮的话，↑↓ 按下去看不出选中了哪个，
		# 按回车造出来的是凭空出现的东西。
		if i == _craft_sel:
			t = "▶ " + t
		nm.text = t
		var col := C_BODY
		if owned:
			col = C_DIM
		elif bool(e["bench"]) and not bool(e["bench_ok"]):
			col = Color(0.66, 0.70, 0.86, 0.76)
		elif not bool(e["can"]):
			col = Color(0.78, 0.72, 0.68, 0.86)
		if i == _craft_sel and not owned:
			col = Color(1.0, 0.94, 0.74, 0.98)
		nm.add_theme_color_override("font_color", col)

## 面板高度：内容全展开，但夹在「视口高 - 160」以内；超出的部分交给内容区滚动。
func _layout_craft_panel(content_h: float) -> void:
	if _craft_panel == null:
		return
	var vh := _viewport_h()
	if vh <= 1.0:
		vh = 900.0
	var max_h := maxf(vh - CRAFT_VIEW_MARGIN, CRAFT_MIN_H)
	var h := clampf(CRAFT_HEAD + content_h + 10.0, CRAFT_MIN_H, max_h)
	_place(_craft_panel, Control.PRESET_CENTER, 0, 0, Vector2(CRAFT_W, h))
	var bg := _craft_panel.get_node_or_null("Bg") as Control
	if bg != null:
		bg.size = Vector2(CRAFT_W, h)
	if _craft_scroll != null:
		_craft_scroll.size = Vector2(CRAFT_W - 40.0, maxf(h - CRAFT_HEAD - 10.0, 60.0))

## 键盘选中后把那一行滚进可视区。延后一帧：刚重建的行还没被 VBox 排好位置，
## 当场量它的 rect 会拿到旧坐标。
func _scroll_craft_sel() -> void:
	if _craft_scroll == null:
		return
	if _craft_sel < 0 or _craft_sel >= _craft_rows.size():
		return
	var row = (_craft_rows[_craft_sel] as Dictionary).get("row")
	if row != null and is_instance_valid(row):
		_craft_scroll.call_deferred("ensure_control_visible", row)

## 站在工作台范围内吗？直接问 tools.gd，不在这里重复算距离——
## 两边各算一份的话，玩家可能在面板上看到「可以」，按回车却被拒。
func _bench_in_reach() -> bool:
	if _tools != null and is_instance_valid(_tools) and _tools.has_method("_near_workbench"):
		return bool(_tools.call("_near_workbench"))
	return false

## 全屏手册打开时调用：只收起，不重新打开。制作面板的选中项/滚动位置保留。
func close_craft() -> void:
	if not _craft_open:
		return
	_craft_open = false
	if _craft_panel != null:
		_craft_panel.visible = false

func is_craft_open() -> bool:
	return _craft_open

func _toggle_craft() -> void:
	_craft_open = not _craft_open
	if _craft_panel != null:
		_craft_panel.visible = _craft_open
	if _craft_open:
		_refresh_craft()
	_sfx("ui_open" if _craft_open else "ui_close")

## UI 音：开面板一声、合上倒过来一声。没有 audio 系统时静默。
func _sfx(id: String) -> void:
	var a := get_tree().get_first_node_in_group(&"audio")
	if a != null and a.has_method("play"):
		a.play(id)

## 制作当前选中项。选中项用 _craft_ids（＝面板分组后的显示顺序），
## 不再临时从 TOOL_DEFS 拼一份 —— 两份顺序一旦不同，第 N 行会造出别的东西。
func _craft_selected() -> void:
	if _tools == null or not is_instance_valid(_tools):
		return
	if _craft_ids.is_empty():
		return
	_craft_sel = clampi(_craft_sel, 0, _craft_ids.size() - 1)
	var id := String(_craft_ids[_craft_sel])
	# 失败要说一句话。tools.gd 内部已经把具体原因 push 到 notice（「需要靠近工作台」
	# 「材料不足」），HUD 那条反馈行会显示出来；这里不再重复造一层状态。
	var ok := bool(_tools.call("craft", id))
	if not ok:
		_refresh_craft()
		return
	_refresh_craft()

## 低血暗角：一个整屏 ColorRect + 径向渐隐 shader。只在 hp<20% 时由 _tick_stat_fx 抬 alpha，
## 平时 alpha=0，不额外占绘制开销。
func _build_vignette() -> void:
	var rect := ColorRect.new()
	rect.name = "LowHpVignette"
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var sh := Shader.new()
	sh.code = """shader_type canvas_item;
uniform vec4 tint : source_color = vec4(0.55, 0.06, 0.04, 1.0);
uniform float alpha = 0.0;
void fragment() {
	vec2 p = (UV - vec2(0.5)) * vec2(1.0, 0.78);
	float d = length(p);
	float v = smoothstep(0.30, 0.72, d);
	COLOR = vec4(tint.rgb, v * alpha);
}
"""
	_vignette_mat = ShaderMaterial.new()
	_vignette_mat.shader = sh
	_vignette_mat.set_shader_parameter("alpha", 0.0)
	rect.material = _vignette_mat
	_root.add_child(rect)

## 死亡遮罩：全屏暗红 + 居中两行字。放在 _root 最后一个子节点，压住所有常驻 UI。
## 不复用低血暗角：暗角是「边缘提示」，死亡需要整屏压暗 + 明确的操作指引。
func _build_death() -> void:
	_death = ColorRect.new()
	_death.name = "DeathOverlay"
	_death.color = Color(0.05, 0.012, 0.012, 0.76)
	_death.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_death.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_death.visible = false
	_root.add_child(_death)

	var vb := VBoxContainer.new()
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", 12)
	_death.add_child(vb)

	var title := _mk_label("你倒下了", 36, Color(0.96, 0.86, 0.74, 1.0), true)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(title)

	var sub := _mk_label("按 R 在营地重生", FS_EMPH, C_LABEL)
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(sub)

## 受击红晕：damaged 信号每来一次就把脉冲拉满，_tick_stat_fx 里衰减。
## 无敌帧保证同一段连续伤害只触发一次，不会闪成频闪灯。
func _on_damaged(_amount: float, _cause: String) -> void:
	_hurt_pulse = 1.0

func _on_died() -> void:
	if _death != null:
		_death.visible = true

## 死亡时用 _input 而不是 _unhandled_input：R 同时是采集键，
## 走 unhandled 会和 interactor 抢同一次按键。
func _input(event: InputEvent) -> void:
	if _death == null or not _death.visible:
		return
	if event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo and k.physical_keycode == KEY_R:
			_respawn()
			get_viewport().set_input_as_handled()

func _respawn() -> void:
	if _survival != null and _survival.has_method("revive"):
		_survival.call("revive")
	var p := get_tree().get_first_node_in_group(&"player")
	if p == null and is_inside_tree():
		var sc := get_tree().current_scene
		if sc != null:
			p = sc.get_node_or_null("Player")
	if p != null and p.has_method("respawn"):
		p.call("respawn")
	if _death != null:
		_death.visible = false

## 底栏只剩两段：九格工具 + 负重。血/饥饿/口渴三条坐在工具条上方
## （见 _build_gauges），体温独立到右上角温度计（见 _build_thermometer）。
func _build_bottombar() -> void:
	var bar := BarPlate.new()
	bar.name = "BottomBar"
	bar.belt_x = COL_BELT
	bar.slot = BELT_SLOT
	bar.gap = BELT_GAP
	bar.slot_y = SLOT_Y
	bar.slots = _belt_order().size()
	bar.div_h = 0.0
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(bar)
	_place(bar, Control.PRESET_CENTER_BOTTOM, 0, BAR_DY, Vector2(BAR_W, BAR_H))
	_belt_panel = bar
	_build_belt_into(bar, Vector2(COL_BELT, SLOT_Y))

## 三组状态条：血 / 饥饿 / 口渴，坐在九格工具条正上方 10px。
## 左列血，右列饥饿；口渴单独在左列上一层。体温已移到右上角温度计。
## 每组 10 格、格内按百分比填；不画底板、不画轨道——裸形状直接坐在世界上。
func _build_gauges() -> void:
	var w := CellRow.ROW_W
	# 两列各 280，中间留 12：左列左沿对齐工具条左沿，右列右沿对齐右沿。
	var col_dx := (BAR_W - w) * 0.5
	var row_dy := BAR_DY - BAR_H - 10.0
	var rows := [
		["hp", CellRow.SHAPE_HEART, -col_dx, row_dy],
		["hunger", CellRow.SHAPE_FOOD, col_dx, row_dy],
		["thirst", CellRow.SHAPE_WATER, -col_dx, row_dy - CellRow.ROW_H - 4.0],
	]
	for e in rows:
		var row := CellRow.new()
		row.name = "Gauge_" + String(e[0])
		row.shape = int(e[1])
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.size = Vector2(w, CellRow.ROW_H)
		_root.add_child(row)
		_place(row, Control.PRESET_CENTER_BOTTOM, float(e[2]), float(e[3]), Vector2(w, CellRow.ROW_H))
		_gauges[String(e[0])] = row

## 右上角体温计：数字 + 纵向 30–42℃ 玻璃管。放在小地图正下方，避开时刻/地点两行字。
func _build_thermometer() -> void:
	var box := Control.new()
	box.name = "TempGauge"
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(box)
	_place(box, Control.PRESET_TOP_RIGHT, -16, 154, Vector2(84, 252))

	_temp_label = _mk_label("37.0℃", FS_EMPH, C_EMPH, true)
	_temp_label.name = "TempValue"
	_temp_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_temp_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_temp_label.position = Vector2(0, 0)
	_temp_label.size = Vector2(84, 26)
	box.add_child(_temp_label)

	var thermo := TempThermometer.new()
	thermo.name = "Tube"
	thermo.vertical = true
	thermo.position = Vector2(4, 30)
	thermo.size = Vector2(76, 220)
	thermo.label_size = 10
	box.add_child(thermo)
	_temp_thermo = thermo

## 工具格底：未选中是「板上挖出来的孔」，选中换成被铜光照到的暖炭 + 2px 黄铜框。
## 2px 是硬要求：工程整体 0.8 等比缩放，1px 描边落到 0.8px 会糊成一圈灰。
func _cell_sb(on: bool) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = C_CELL_ON if on else C_CELL_BG
	# 格子保持直角：圆的是底板，不是格——方格九连排才读得出「槽位」，
	# 格子再圆就和底板抢造型。
	sb.set_corner_radius_all(0)
	sb.set_border_width_all(2 if on else 0)
	sb.border_color = C_CELL_FRAME if on else Color(0, 0, 0, 0)
	return sb

# ================================================================ StyleBox 工厂
## 面板底：全 HUD 唯一的面板样式。零圆角、无描边，一层暖炭色熟纸 + 短影。
##
## 第二轮之前这里是"近黑 + 四边包框 + 每块都顶一道黄铜线"。六个面板叠出六张
## 一模一样的贴纸，是这一屏最丑的地方。现在面板只负责"把字从草地上托起来"，
## 需要强调的块自己另加一条线（左上/状态条的书签线），不再由面板统一定额发一条。
##
## dense 给真正的浮层（背包 / 制作 / 木箱）用：它们要盖住世界，不能透。
##
## 任务板的薄纸：只有 0.32 的透明度。
## 380×78 的不透明深纸压在左上角，比屏上任何东西都重——眼睛先落在「那块黑板」
## 上，而不是任务那行字。薄纸只负责把草地压下去一点，字靠 3px 描边站住，
## 框靠 QuestFrame 的铜线站住。alpha 由调用方给，缺省 0.30。
func _sb_card(a := 0.30) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(C_PANEL_BG.r, C_PANEL_BG.g, C_PANEL_BG.b, a)
	sb.set_corner_radius_all(0)
	return sb

func _sb_panel(dense := false) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(C_PANEL_BG.r, C_PANEL_BG.g, C_PANEL_BG.b, 0.96 if dense else C_PANEL_BG.a)
	sb.set_corner_radius_all(0)
	# 小板一道 1px 板沿（底栏那类大板是 2px）。同一道边线让右上信息板和底栏像同一套板，
	# 而不是「一块有框的底板 + 一块没框的贴纸」。
	sb.set_border_width_all(1)
	sb.border_color = Color(C_BAR_EDGE.r, C_BAR_EDGE.g, C_BAR_EDGE.b, 0.55)
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	# 影子要短、要贴近：浮层的边界靠影子交代，靠"深一档的底色"交代不出来。
	sb.shadow_color = Color(0, 0, 0, 0.30 if dense else 0.26)
	sb.shadow_size = 10 if dense else 6
	sb.shadow_offset = Vector2(0, 3)
	return sb

## 轨道：一条压暗的细槽，不带描边也不带圆角。
## 原来的 9px 圆角 + 1px 亮边是"玻璃管仪表"，四条并排像调试面板。
## 现在压成 6px 的实心线，读数靠右侧数字，条只负责"还剩多少"的余光判断。
func _sb_track() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = C_TRACK_BG
	sb.set_corner_radius_all(0)
	sb.set_border_width_all(0)
	return sb

## 槽内填充：零圆角实心。和轨道之间留 1px 缝即可。
func _sb_fill(col: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = col
	sb.set_corner_radius_all(0)
	return sb

## 填充顶部高光：已停用（C_HL 的 alpha 为 0）。
func _sb_hl() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = C_HL
	sb.set_corner_radius_all(0)
	return sb

## 键帽：只留一条下边线，不做小方块。
## 一屏五个小方块，像给每个键都配了一个按钮；下划线只是"这是键位"，安静得多。
func _sb_key() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0)
	sb.set_corner_radius_all(0)
	sb.border_width_bottom = 1
	sb.border_color = Color(C_GOLD.r, C_GOLD.g, C_GOLD.b, 0.45)
	sb.content_margin_left = 2
	sb.content_margin_right = 2
	return sb

## 圆角色点 / 指示灯。
func _sb_dot(col: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = col
	sb.set_corner_radius_all(0)
	return sb

## 胶囊：圆角 = 高度的一半（_pill_set 里按实际高度回写），左右 14 上下 6。
func _sb_pill(edge: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.072, 0.064, 0.051, 0.72)
	sb.set_corner_radius_all(0)
	sb.border_width_left = 2
	sb.border_width_top = 0
	sb.border_width_right = 0
	sb.border_width_bottom = 0
	sb.border_color = edge
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	sb.shadow_color = Color(0, 0, 0, 0.30)
	sb.shadow_size = 4
	sb.shadow_offset = Vector2(0, 2)
	return sb

## 按锚点摆一个控件。dx/dy 是「离锚点角的距离」，不是屏幕绝对坐标。
##
## 为什么不用 position：带锚点的控件写 position 时，Godot 用
## `offset = position - anchor * parent_size` 反推 offset。HUD 是在
## `_build()` 里建的，那时 `_root` 的 parent size 可能是 0、也可能是已经 layout 完的
## 1600 —— 同一个 Vector2(-306, 12) 于是变成偏移 -306 或 -1906，面板直接飞出屏幕。
## 先 size、再 preset、最后四个 offset 一起平移，anchor * parent 项被抵消，
## 两种时序下结果一致。
func _place(c: Control, preset: int, dx: float, dy: float, sz := Vector2.ZERO) -> void:
	if sz == Vector2.ZERO:
		sz = c.size
	c.size = sz
	# PRESET_MODE_KEEP_SIZE 不能省：默认的 MINSIZE 会把 size 重新压成最小尺寸
	# （此时控件还没进布局，min 是 0），右锚点面板于是变成 offset_left==offset_right
	# 的零宽框，再被 custom_minimum_size 撑回 292 时只往右长 —— 面板又跑出屏幕。
	c.set_anchors_and_offsets_preset(preset, Control.PRESET_MODE_KEEP_SIZE, 0)
	c.offset_left += dx
	c.offset_right += dx
	c.offset_top += dy
	c.offset_bottom += dy

## 建一个带统一底样式的面板（Control 子类，不吃鼠标事件）。
func _mk_panel(nm: String, sz: Vector2, preset: int, dx: float, dy: float) -> Panel:
	var p := Panel.new()
	p.name = nm
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_theme_stylebox_override("panel", _sb_panel())
	p.custom_minimum_size = sz
	_root.add_child(p)
	_place(p, preset, dx, dy, sz)
	return p

## 建一个胶囊（中央浮层用）。内容 Label 由调用方 add_child 进来，宽度由 _pill_set 定。
func _mk_pill(nm: String, preset: int, dx: float, dy: float, edge: Color) -> Panel:
	var p := Panel.new()
	p.name = nm
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_theme_stylebox_override("panel", _sb_pill(edge))
	_root.add_child(p)
	_place(p, preset, dx, dy, Vector2(120, 26))
	return p

## 按文字长度给胶囊定宽，并把圆角回写成「高度的一半」——
## 胶囊之所以是胶囊，靠的就是半径跟着高度走，写死半径的话换个字号就变圆角方块。
func _pill_set(panel: Panel, label: Label, text: String, fs: int, dy: float) -> void:
	if panel == null or label == null:
		return
	if label.text != text:
		label.text = text
	var h := float(fs) + 13.0
	var w := clampf(_text_w(text, fs) + 28.0, 72.0, 760.0)
	label.position = Vector2.ZERO
	label.size = Vector2(w, h)
	_place(panel, Control.PRESET_CENTER_BOTTOM, 0, dy, Vector2(w, h))
	var sb := panel.get_theme_stylebox("panel") as StyleBoxFlat
	if sb != null:
		sb.set_corner_radius_all(0)

## 视口宽度（像素）。CanvasLayer 没有 get_viewport_rect()，
## 要走 get_viewport().get_visible_rect()。无头模式/首帧时可能只有 64×64，
## 调用方自己决定怎么兜底。
func _viewport_w() -> float:
	var vp := get_viewport()
	if vp == null:
		return 0.0
	return vp.get_visible_rect().size.x

## 视口高度（像素）。制作面板要把高度夹在「视口高 - 160」，和宽度同一套兜底。
func _viewport_h() -> float:
	var vp := get_viewport()
	if vp == null:
		return 0.0
	return vp.get_visible_rect().size.y

## 估算一行文字的像素宽。用「ASCII 半宽 / 中日韩全宽」的保守近似，
## 不用 Font.get_string_size：默认字体没有中日韩字形，量出来的是豆腐块宽度，
## 和真实渲染（走系统字体回退）差得更多。估算只影响胶囊/面板的宽度，cut 掉几个像素没人看得出来。
func _text_w(t: String, fs: int) -> float:
	var w := 0.0
	for i in range(t.length()):
		if t.unicode_at(i) < 0x2E80:
			w += float(fs) * 0.56
		else:
			w += float(fs) * 1.0
	return w

## 状态刷新：只改「值真的变了」的那几条（size 与 text 赋值都会触发重排+重绘）。
func _on_stats_changed(hp: float, hunger: float, thirst: float, warmth: float) -> void:
	_apply_gauge("hp", hp, true)
	_apply_gauge("hunger", hunger, false)
	_apply_gauge("thirst", thirst, false)
	_set_temp(warmth)
	_refresh_zone()

## 右上角温度计：数字直接写 ℃，玻璃管按 30–42℃ 落点。
func _set_temp(t: float) -> void:
	var nv := clampf(t, 22.0, 43.0)
	_temp_value = nv
	var danger := nv < 34.0 or nv > 39.5
	if _temp_label != null:
		_temp_label.text = "%.1f℃" % nv
		_temp_label.add_theme_color_override("font_color",
			Color(C_ALERT.r, C_ALERT.g, C_ALERT.b, 0.99) if danger else C_EMPH)
	if _temp_thermo != null:
		_temp_thermo.call("set_temperature", nv)
		_temp_thermo.call("set_alert", danger)

## hp/饥饿/口渴本来就是 0~100，原样返回。
func _gauge_value(_key: String, v: float) -> float:
	return v

## 属性缺失时的兜底：体温是 37℃，其余三条仍是 0~100 的 100。
func _stat_default(key: String) -> float:
	return 37.0 if key == "warmth" else 100.0

## 三条十格条共用一套写入。白闪只给血：饥饿口渴是每分钟掉零点几，
## 每次变化都闪一下就等于整排一直在闪，反而看不出「挨打」。
func _apply_gauge(key: String, v: float, flash_on_drop: bool) -> void:
	var row: CellRow = _gauges.get(key, null)
	if row == null:
		return
	var nv := clampf(v, 0.0, row.max_value)
	if flash_on_drop and nv < row.value - 0.01:
		row.flash = 0.18
	row.value = nv
	row.alert = _gauge_alert(key, nv)
	row.queue_redraw()

## 低值阈值和 _tick_warn 的文案口径一致：血 25、饥饿/口渴 12。
## 四条状态条用同一个阈值函数，避免「文字在喊、条子不亮」。
func _gauge_alert(key: String, v: float) -> bool:
	match key:
		"hp":
			return v > 0.0 and v <= 25.0
		"hunger", "thirst":
			return v <= 12.0
	return false

func _refresh_zone() -> void:
	if _zone_line == null or _survival == null:
		return
	if not _survival.has_method("zone_label"):
		return
	var z := String(_survival.call("zone_label"))
	if z.is_empty():
		z = "野外"
	_zone_name = z
	_refresh_meta()

## 地域名只在「换区」时改：zone_label() 每帧取一次，但文本没变就不写。
## 视角那一截（第三人称 / 第一人称）已经撤了，这里不再拼「· 」。
func _refresh_meta() -> void:
	if _zone_line == null:
		return
	var txt := _zone_name
	if txt == _last_zone:
		return
	_last_zone = txt
	_zone_line.text = txt

## 受击白闪：把填充色短暂拉到近白，再在 0.18s 内退回「当前该有的颜色」
## （低血时退回的是危险红，不是满血的那种亮红）。
## 呼吸只留给屏幕暗角：形状本身不透明，做 alpha 呼吸就变成半透明了。
func _tick_stat_fx(delta: float) -> void:
	_hurt_pulse = maxf(0.0, _hurt_pulse - delta * 2.2)
	# 十格条：白闪自己衰减；任意一条进入低值就每帧重画，靠轮廓色呼吸提醒
	# （不是 alpha 呼吸 —— 形状本身不透明，做半透明会变成另一种材质）。
	for k in _gauges:
		var r: CellRow = _gauges[k]
		if r.flash > 0.0:
			r.flash = maxf(0.0, r.flash - delta)
			r.queue_redraw()
		elif r.alert:
			r.queue_redraw()
	# 温度计警示圈也在呼吸：只在失温/过热时每帧重画这一个控件
	if _temp_thermo != null and bool(_temp_thermo.get("alert")):
		_temp_thermo.queue_redraw()
	var ph := fmod(Time.get_ticks_msec() * 0.002, 1.0)  # 2 Hz
	if _vignette_mat != null:
		var hp := _stat_value("hp")
		var va := 0.0
		if hp < 20.0:
			va = (0.06 + 0.06 * (0.5 - 0.5 * cos(TAU * ph))) * clampf((20.0 - hp) / 20.0, 0.4, 1.0)
		# 受击脉冲取较大值：低血时挨打会明显亮一下，满血挨打也能看见边缘一闪
		va = maxf(va, _hurt_pulse * 0.32)
		_vignette_mat.set_shader_parameter("alpha", va)

## 兜底轮询：survival 可能比 HUD 晚进树，信号连不上。
## 每 0.5s 检查一次「没连上就找、找到了就连」；连上之后靠信号，不再每帧读属性。
func _tick_stats() -> void:
	if _survival == null or not is_instance_valid(_survival):
		_survival = get_tree().get_first_node_in_group(&"survival")
		if _survival == null:
			return
	# 连接检查放在「找到之后」而不是「首次找到」里面：_bind_systems 可能已经
	# 先连了 changed，那样这里就永远进不去首次分支，damaged/died 会一直没连上。
	if _survival.has_signal(&"changed") and not _survival.is_connected(&"changed", _on_stats_changed):
		_survival.connect(&"changed", _on_stats_changed)
	if _survival.has_signal(&"damaged") and not _survival.is_connected(&"damaged", _on_damaged):
		_survival.connect(&"damaged", _on_damaged)
	if _survival.has_signal(&"died") and not _survival.is_connected(&"died", _on_died):
		_survival.connect(&"died", _on_died)
	if _survival.has_method("is_dead") and bool(_survival.call("is_dead")):
		_on_died()
	# 信号不一定补发：读档进来 43 血时不会发 changed，这里每次轮询把四条都校一遍。
	# 只有数值真变了才重画，0.5s 的空转不留开销。
	for k in _gauges:
		var r: CellRow = _gauges[k]
		var raw := _float_prop(_survival, String(k), _stat_default(String(k)))
		var nv := clampf(_gauge_value(String(k), raw), 0.0, r.max_value)
		var al := _gauge_alert(String(k), nv)
		if absf(nv - r.value) > 0.01 or al != r.alert:
			r.value = nv
			r.alert = al
			r.queue_redraw()
	var wt := _float_prop(_survival, "warmth", 37.0)
	if absf(wt - _temp_value) > 0.01:
		_set_temp(wt)
	if _survival.has_method("status_line"):
		return
	# 没有 status_line 的实现也要能把条画出来：直接读属性
	_on_stats_changed(
		_float_prop(_survival, "hp", 100.0),
		_float_prop(_survival, "hunger", 100.0),
		_float_prop(_survival, "thirst", 100.0),
		_float_prop(_survival, "warmth", 37.0))

func _float_prop(n: Node, p: String, dflt: float) -> float:
	var v = n.get(p)
	if v == null:
		return dflt
	return float(v)

# ---------------------------------------------------------------- 工具腰带
## 顺序真相源同背包页：tools.gd 的 CYCLE_ORDER。取不到才用本地兜底。
func _belt_order() -> Array:
	if _tools != null and is_instance_valid(_tools) and _tools.get_script() != null:
		var m: Dictionary = _tools.get_script().get_script_constant_map()
		var v = m.get("CYCLE_ORDER", null)
		if v is Array and not (v as Array).is_empty():
			return v
	return BELT_FALLBACK

## 九格工具条，画在底栏中段。格子只有一档底色（比底板亮一点），
## 格与格之间由底板画的 1px 深线分开——九格各垫一块亮底就是九张瓷砖，
## 一条带上才读得出「这是一整排」。手上这件换成亮底 + 2px 白框。
func _build_belt_into(host: Control, origin: Vector2) -> void:
	var order := _belt_order()
	var n := order.size()
	for i in range(n):
		var id := String(order[i])
		var p := Panel.new()
		p.name = "Slot_" + id
		p.position = origin + Vector2(i * (BELT_SLOT + BELT_GAP), 0)
		p.size = Vector2(BELT_SLOT, BELT_SLOT)
		p.mouse_filter = Control.MOUSE_FILTER_IGNORE
		p.add_theme_stylebox_override("panel", _cell_sb(false))
		host.add_child(p)
		# 槽底内沿：下/右两道 1px 假亮线，格子才像挖出来的孔，而不是贴上去的深方块
		var inner := SlotInner.new()
		inner.name = "Inner"
		inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
		inner.size = Vector2(BELT_SLOT, BELT_SLOT)
		p.add_child(inner)
		# 微光：与手册页同一条产线（craft_glow/<id>.png 剪影外发光），盒子 38/0.8=47.5，
		# 比图标各外扩 4.75。ADD 只加光，44 px 格子的底色不会被改。
		var gl := TextureRect.new()
		gl.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		gl.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		gl.size = Vector2(BELT_GLOW, BELT_GLOW)
		var pic := (BELT_SLOT - BELT_ICON) * 0.5
		gl.position = Vector2(pic - (BELT_GLOW - BELT_ICON) * 0.5, pic - (BELT_GLOW - BELT_ICON) * 0.5)
		var gp := ItemDB.glow_path(id)
		if gp != "":
			gl.texture = load(gp) as Texture2D
		# 取不到贴图就留 null：_tick_belt 判 texture != null，这格永远不亮
		gl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		gl.modulate = Color(1.0, 0.93, 0.80, 0.24)
		var gm := CanvasItemMaterial.new()
		gm.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
		gl.material = gm
		gl.visible = false
		p.add_child(gl)
		var gtw := gl.create_tween().set_loops()
		gtw.tween_property(gl, "modulate:a", 0.42, 1.9).set_trans(Tween.TRANS_SINE)
		gtw.tween_property(gl, "modulate:a", 0.24, 2.2).set_trans(Tween.TRANS_SINE)
		var ic := UIWidgets.icon_node(id, Vector2(BELT_ICON, BELT_ICON))
		ic.position = Vector2(pic, pic)
		# 建出来先按「没有」压暗：tools 还没进树时 _tick_belt 拿不到 has_tool，
		# 若默认给亮色，九格会先亮一下再变暗（第一帧的闪烁比读错状态更难受）。
		ic.modulate = C_ICON_DIM
		p.add_child(ic)
		_belt_slots[id] = {"panel": p, "icon": ic, "glow": gl, "inner": inner}
	# 键位不挂在每一格下面：九格里 2,2 / 5,5,5 / 3,3,3 / 4 四组重复数字，看着像渲染坏了。
	# 同一组只写一个数字，锚在该组第一格的正下方——按 5 是「装最好的镐」，
	# 一格一个 5 反而是错的。
	_belt_keys.clear()
	var i := 0
	while i < n:
		var key := String(BELT_HOTKEY.get(String(order[i]), ""))
		var j := i
		while j + 1 < n and String(BELT_HOTKEY.get(String(order[j + 1]), "")) == key:
			j += 1
		var x0 := origin.x + i * (BELT_SLOT + BELT_GAP)
		# 键位和手册入口的键位同一档 13px：九格角落里的数字不再比页签键大一圈。
		var kl := _mk_label(key, FS_LABEL, C_KEY_OFF, true)
		kl.name = "Key_" + key
		# 键位进格内左上角：底栏没有板之后，挂在格子下面的一行小字没有依托，
		# 直接落进草地。编号写在格子里，九格就是九个带编号的方块。
		kl.position = Vector2(x0 + 5.0, 1.0)
		kl.size = Vector2(BELT_SLOT - 10.0, 19.0)
		kl.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		host.add_child(kl)
		_belt_keys.append({"label": kl, "key": key})
		i = j + 1
	# 空的签名 = 「和初值相同」，而初值本来就是空串：一件都没有的存档进来，
	# _tick_belt 会判成「没变化」直接跳过，九格就停在建节点时的状态。
	# 拿一个不可能出现的哨兵值，保证第一次一定刷一遍。
	_belt_sig = "<init>"

## 每帧只比签名：拥有集合 + 当前装备没变就什么都不做。
## 九格重建一次要 new 九个 TextureRect，逐帧做会把 HUD 变成性能问题。
func _tick_belt() -> void:
	if _belt_panel == null or _belt_slots.is_empty():
		return
	if _tools == null or not is_instance_valid(_tools):
		_tools = get_tree().get_first_node_in_group(&"tools")
		if _tools == null:
			return
	var eq := String(_tools.get("equipped") if _tools.get("equipped") != null else "")
	var sig := eq
	for id in _belt_slots:
		if bool(_tools.call("has_tool", String(id))):
			sig += "|" + String(id)
	if sig == _belt_sig:
		return
	_belt_sig = sig
	var pic := (BELT_SLOT - BELT_ICON) * 0.5
	var pad := (BELT_GLOW - BELT_ICON) * 0.5
	for id in _belt_slots:
		var sid := String(id)
		var slot: Dictionary = _belt_slots[sid]
		var p: Panel = slot["panel"]
		var ic: Control = slot["icon"]
		var gl: TextureRect = slot.get("glow")
		var inner: SlotInner = slot.get("inner")
		var has := bool(_tools.call("has_tool", sid))
		var on: bool = eq == sid
		p.add_theme_stylebox_override("panel", _cell_sb(on))
		ic.modulate = Color(1, 1, 1, 1) if has else C_ICON_DIM
		# 选中那把从槽里抽出 2px：手上那件是「握着」的东西，比一格亮底更有实体感。
		# 只抽 2：图标 46 在 52 格里上下各留 3，抽多了会贴死格沿、看着像没对齐。
		var lift := -2.0 if on else 0.0
		ic.position = Vector2(pic, pic + lift)
		if gl != null and gl.texture != null:
			gl.visible = has
			gl.position = Vector2(pic - pad, pic - pad + lift)
		if inner != null:
			inner.lit = 1.0 if on else 0.0
			inner.queue_redraw()
	# 当前件所在的键位组提到亮铜，其余暗铜（深板上强调靠「更亮」，和浅板那套正好反过来）。
	for entry in _belt_keys:
		var kl: Label = entry["label"]
		var lit := eq != "" and String(BELT_HOTKEY.get(eq, "")) == String(entry["key"])
		kl.add_theme_color_override("font_color", C_KEY_ON if lit else C_KEY_OFF)

## 建造模式切换的一条短提示。
## 「建造 X · 左键放置」原来常驻在左上角第一行，随手持件一起撤掉；改成切模式时
## 走中下 notice 弹一次 —— 常驻写法的问题是玩家退出建造后那行字还赖着不走。
func _on_build_mode(kind: String) -> void:
	if kind.is_empty():
		_on_notice("退出建造")
		return
	_on_notice("建造 %s · 左键放置" % _zh(kind))

## 任务目标行：主体一行、提示一行。任务系统没接上时整块隐藏。
## 现在是左上那一整块纸（面板 + 铜框 + 小标题 + 两行）跟着显隐 ——
## 只隐两行字的话，左上会剩一块 380×92 的空纸，比什么都不显示更碍眼。
func _tick_quest() -> void:
	if _quest_line == null:
		return
	if _quest == null or not is_instance_valid(_quest):
		_quest = get_tree().get_first_node_in_group(&"quest")
		if _quest == null:
			if _top_left != null:
				_top_left.visible = false
			return
	var txt := ""
	if _quest.has_method("current_text"):
		txt = String(_quest.call("current_text"))
	var tip := ""
	if _quest.has_method("current_tip"):
		tip = String(_quest.call("current_tip"))
	var key := ""
	if _quest.has_method("current_key"):
		key = String(_quest.call("current_key"))
	if txt != _last_quest:
		_last_quest = txt
		_quest_line.text = txt
		_quest_line.visible = not txt.is_empty()
		_fit_task_w()
	if tip != _last_quest_tip:
		_last_quest_tip = tip
		_quest_tip.text = tip
		_quest_tip.visible = not tip.is_empty()
		_fit_task_w()
	if key != _last_quest_key:
		_last_quest_key = key
		_apply_quest_key(key)
		_fit_task_w()
	# 一块空纸不如不挂（换任务/验收的间隙里 txt 会空一两帧）
	if _top_left != null and _top_left.visible != (not txt.is_empty()):
		_top_left.visible = not txt.is_empty()

## 键位小片：右上角一枚 20 px 高的铜框片，只写 [B] / [T] / [E]。
## 动作句留在提示行里，两者分开之后提示换行也不会把键位吃掉。
func _apply_quest_key(key: String) -> void:
	if _quest_key_chip == null or _quest_key == null:
		return
	var has := not key.is_empty()
	_quest_key_chip.visible = has
	_quest_key.text = "[%s]" % key if has else ""
	if not has:
		return
	var w := _text_w(_quest_key.text, FS_LABEL) + 16.0
	_quest_key_chip.size = Vector2(w, 20)
	_quest_key.size = Vector2(w, 20)
	var card_w := TL_TASK_W
	if _top_left != null and _top_left.size.x > 1.0:
		card_w = _top_left.size.x
	_quest_key_chip.position = Vector2(card_w - 12.0 - w, 4.0)

## 任务板宽度按内容收：固定 380 时「收集 4 块木头」这类短任务右边会空出 130px，
## 左边距 12、右边距 130 的装裱看着就是没排过。夹在 340~460：
## 340 是两条短行（任务 + 提示）的下限，460 是长句的上限，再长就交给两行换行。
## 提示是 autowrap，get_minimum_size().x 只剩「最长单词」那么宽，必须自己按字数估。
func _fit_task_w() -> void:
	if _top_left == null or _quest_line == null or _quest_tip == null:
		return
	var tw := maxf(_quest_line.get_minimum_size().x,
		minf(_text_w(_quest_tip.text, FS_LABEL), 460.0 - 26.0))
	var w := clampf(tw + 26.0, 340.0, 460.0)
	if absf(_top_left.size.x - w) < 1.0:
		_fit_task_key(w)
		return
	_place(_top_left, Control.PRESET_TOP_LEFT, 22, 12, Vector2(w, TL_TASK_H))
	for lbl in [_quest_cap, _quest_line, _quest_tip]:
		if lbl != null:
			(lbl as Label).size.x = w - 24.0
	# 铜框是 panel 的子节点，尺寸不会跟着父节点走（它按自己的 size 画）
	var qf := _top_left.get_node_or_null("QuestFrame")
	if qf != null:
		(qf as Control).size = Vector2(w, TL_TASK_H)
	_fit_task_key(w)

func _fit_task_key(w: float) -> void:
	if _quest_key_chip == null or not _quest_key_chip.visible:
		return
	_quest_key_chip.position.x = w - 12.0 - _quest_key_chip.size.x

## 背包面板：5 列 × 动态行数（容量 20 → 4 行，扩容到 30 → 6 行）。
## 不做图标（项目里没有道具贴图），用文字格最不容易缺资源。
func _build_panel() -> void:
	_panel = Control.new()
	_panel.name = "BagPanel"
	_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.visible = false
	_root.add_child(_panel)

	# 底板 / 规则线 / 标题 / 关闭提示都存起来：容量变化时要跟着改尺寸
	_panel_bg = Panel.new()
	_panel_bg.name = "Bg"
	_panel_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel_bg.add_theme_stylebox_override("panel", _sb_panel())
	_panel.add_child(_panel_bg)

	_panel_rule = ColorRect.new()
	_panel_rule.color = Color(C_GOLD.r, C_GOLD.g, C_GOLD.b, 0.55)
	_panel_rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_child(_panel_rule)

	_panel_title = _mk_label("背包", 18, C_EMPH, true)
	_panel_title.position = Vector2(20, 10)
	_panel_title.size = Vector2(300, 28)
	_panel.add_child(_panel_title)

	_close_hint = _mk_label("[I] 关闭", FS_BODY, C_LABEL)
	_close_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_close_hint.size = Vector2(92, 22)
	_close_hint.clip_text = true
	_panel.add_child(_close_hint)

	_panel_grid = GridContainer.new()
	_panel_grid.name = "Slots"
	_panel_grid.columns = SLOT_COLS
	_panel_grid.position = Vector2(20, 48)
	_panel_grid.add_theme_constant_override("h_separation", 8)
	_panel_grid.add_theme_constant_override("v_separation", 8)
	_panel_grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_child(_panel_grid)

	_slots.clear()
	_ensure_slots(_cap)
	_layout_panel()

## 按容量补齐格子。只增不减：容量从 30 掉回 20 时多出来的格子留空即可，
## 反复增删会把 Control 的兄弟顺序搅乱（GridContainer 靠顺序排格）。
func _ensure_slots(n: int) -> void:
	n = maxi(n, SLOT_COLS)
	if _slots.size() >= n:
		return
	for i in range(_slots.size(), n):
		var slot := Control.new()
		slot.custom_minimum_size = Vector2(SLOT_SIZE, SLOT_SIZE)
		slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var cell := ColorRect.new()
		cell.color = Color(0.10, 0.12, 0.15, 0.70)
		cell.size = Vector2(SLOT_SIZE, SLOT_SIZE)
		cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
		slot.add_child(cell)
		var nm := _mk_label("", FS_BODY, C_BODY)
		nm.position = Vector2(6, 6)
		nm.size = Vector2(SLOT_SIZE - 12, 22)
		nm.clip_text = true
		slot.add_child(nm)
		var ct := _mk_label("", FS_EMPH, Color(1.0, 0.94, 0.74, 0.96), true)
		ct.position = Vector2(6, SLOT_SIZE - 28)
		ct.size = Vector2(SLOT_SIZE - 12, 24)
		ct.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		ct.clip_text = true
		slot.add_child(ct)
		_panel_grid.add_child(slot)
		_slots.append([cell, nm, ct])

## 面板尺寸随格数走：写死 472×392 在容量扩到 30 后会把最后一行切掉。
func _layout_panel() -> void:
	var rows := int(ceil(float(_slots.size()) / float(SLOT_COLS)))
	var w := 20.0 * 2.0 + SLOT_COLS * SLOT_SIZE + (SLOT_COLS - 1) * 8.0
	var h := 48.0 + rows * SLOT_SIZE + (rows - 1) * 8.0 + 18.0
	# 必须走 _place 而不是 `position = Vector2(-w/2, -h/2)`：本函数在 _build() 里被调，
	# 那时 _root 还没 layout（size 为 0），Control.position 的 setter 按「anchor*parent_size」
	# 反推 offset，父级尺寸为 0 时推出来的 offset 少了 -800，等父级铺开到 1600 后
	# 面板就整体贴在屏幕左上角并溢出（实测 --bag 截图可见）。
	_place(_panel, Control.PRESET_CENTER, 0, 0, Vector2(w, h))
	_panel_bg.size = Vector2(w, h)
	# 规则线要贴着标题下沿（标题在 y=10、高 28），否则它会停在面板原点、
	# 压在最上面那圈描边上，看起来像「面板没有分隔线」。
	_panel_rule.position = Vector2(20, 42)
	_panel_rule.size = Vector2(w - 40.0, 1)
	_close_hint.position = Vector2(w - 20.0 - 92.0, 16)

## 全屏手册打开时调用：只收起旧背包，避免两层物品栏叠在一起。
func close_bag() -> void:
	if not _panel_open:
		return
	_panel_open = false
	if _panel != null:
		_panel.visible = false

func is_bag_open() -> bool:
	return _panel_open

## 背包开关：只切可见性并刷新一次，不做暂停——玩家开着背包也能走，避免「像卡死」。
func _toggle_panel() -> void:
	_panel_open = not _panel_open
	if _panel != null:
		_panel.visible = _panel_open
	if _panel_open:
		_refresh_panel()
	_sfx("ui_open" if _panel_open else "ui_close")

func _refresh_panel() -> void:
	if _panel == null:
		return
	var order := _order_kinds(_counts_cache)
	var total := 0
	for k in order:
		total += int(_counts_cache.get(k, 0))
	_panel_title.text = "背包   %d/%d" % [total, _cap]
	for i in range(_slots.size()):
		var s: Array = _slots[i]
		var cell: ColorRect = s[0]
		var nm: Label = s[1]
		var ct: Label = s[2]
		if i < order.size():
			var k := String(order[i])
			nm.text = _zh(k)
			ct.text = "x%d" % int(_counts_cache.get(k, 0))
			cell.color = Color(0.20, 0.23, 0.26, 0.80)
		else:
			nm.text = ""
			ct.text = ""
			cell.color = Color(0.10, 0.12, 0.15, 0.70)

## 排序：浆果、蘑菇固定在前两格，其余按名字排——格子位置稳定，玩家不用重新找。
func _order_kinds(counts: Dictionary) -> Array:
	var order: Array = []
	for k in counts:
		if int(counts[k]) > 0:
			order.append(k)
	order.sort()
	var berry_i := order.find("berries")
	if berry_i > 0:
		order.remove_at(berry_i)
		order.push_front("berries")
	var shroom_i := order.find("mushrooms")
	if shroom_i > 1:
		order.remove_at(shroom_i)
		order.insert(1, "mushrooms")
	return order

## outlined = true 时加 1~2px 深色描边。只给数值/强调用：
## 正文也加描边的话，10px 的中文会被描边糊掉，读起来比不加更累。
func _mk_label(text: String, size: int, col: Color, outlined := false) -> Label:
	var l := Label.new()
	l.text = text
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	l.add_theme_color_override("font_outline_color", C_OUTLINE)
	l.add_theme_constant_override("outline_size", 2 if outlined else 0)
	return l

func _on_changed(counts: Dictionary, _total: int, capacity: int) -> void:
	var cap_changed := capacity != _cap
	_cap = maxi(1, capacity)
	_counts_cache = counts.duplicate()
	var t := 0
	var order := _order_kinds(counts)
	for k in order:
		t += int(counts[k])
	# 底栏不再显示容量读数：容量跟着行囊走，只在背包页（I）标题旁说一次。
	# 容量变了（tools.gd 扩容 20→30）：补格子并重排面板尺寸。
	# 必须在「面板开着才刷新」之前处理，否则扩完容的第一次打开仍只有 20 格。
	if cap_changed and _panel_grid != null:
		_ensure_slots(_cap)
		_layout_panel()
	# 面板开着的时候才重排格子：关着也刷一遍是白费，且会打断玩家的阅读
	if _panel_open:
		_refresh_panel()
	# 制作面板同理：材料数变了（采到木头/造掉木头）要立刻反映「够/不够」
	if _craft_open:
		_refresh_craft()

## 物品中文名。新增物品必须在这里登记——
## 漏登记的表现不是报错，而是背包里赫然写着英文 "cooked_meat"，玩家以为是漏翻。
const ZH_ITEMS := {
	"berries": "浆果",
	"mushrooms": "蘑菇",
	"wood": "木头",
	"flint": "燧石",
	"torch": "火把",
	"rope": "绳子",
	"meat": "生肉",
	"raw_meat": "生肉",
	"cooked_meat": "熟肉",
	"cooked_mushroom": "烤蘑菇",
	"backpack": "行囊",
	"big_backpack": "大行囊",
	"pumpkin": "南瓜",
	"carrot": "胡萝卜",
	"bread": "面包",
	"herb": "草药",
	# 2026-11-21 石族 v2：矿石产物（背包/提示共用）
	"iron_ore": "铁矿石",
	"coal": "煤块",
	# 玻璃原：盆缘黑曜石露头
	"obsidian": "黑曜石",
	# 2026-11-23 冶炼线：铁锭与铁器
	"iron_ingot": "铁锭",
	"fiber": "植纤维",
	"clay": "黏土",
	# 割草的稀少掉落（2026-12-04）：鸡肋道具，用途待定，先保证背包里不显示英文键
	"grass_seed": "草籽",
	# 雪块：雪线的本地水解原料（挖 rocks/snow_patch 得到）
	"snow": "雪块",
	# 兽皮：容器的唯一来源（鹿 1 / 猪 2 / 狼 1）。漏登记就会在背包里显示 "hide"。
	"hide": "兽皮",
	"frost_resin": "霜脂",
	"hot_stone": "热石",
	# 工具（背包与手持提示共用这套名字）
	"stone_axe": "石斧",
	"stone_pickaxe": "石镐",
	"iron_pickaxe": "铁镐",
	"spear": "长矛",
	"iron_axe": "铁斧",
	"iron_spear": "铁矛",
	# 容器。这两个不进口手循环（equip:false），但会出现在背包与合成面板里。
	"waterskin": "兽皮袋",
	"clay_pot": "陶罐",
	# 建筑
	"campfire": "篝火",
	"shelter": "棚屋",
	"chest": "储物箱",
	"fence": "围栏",
	"workbench": "工作台",
	"furnace": "石炉",
	"": "空手",
}

func _zh(k: String) -> String:
	# 本表没登记就回落到 ItemDB 的中文名：HUD 上出现 "frost_resin" 这种
	# 英文 id 是最刺眼的一类漏翻，而不该靠"记得来这张表里补一行"来防。
	if ZH_ITEMS.has(k):
		return String(ZH_ITEMS[k])
	if ItemDB != null:
		return String(ItemDB.item_name(k))
	return k

## 准星只在第一/第三人称显示；固定斜视下玩家用鼠标点选，画十字反而误导。
## 视角档位从 World/IsoCamera 的 mode 读（0=iso 1=third 2=first）。
func _tick_cross() -> void:
	if _cross == null:
		return
	if _iso_cam == null:
		var host := get_parent()
		if host != null:
			_iso_cam = host.get_node_or_null("IsoCamera")
		if _iso_cam == null:
			return
	var mv = _iso_cam.get("mode")
	if mv == null:
		return
	var m := int(mv)
	if m == _last_view:
		return
	_last_view = m
	# 融合改造后两档都用屏幕中心准星（第三人称也靠鼠标转视角），准星常显。
	# 视角名不再写进 HUD：左上地点行只报生态区，人称从画面本身就看得出来。
	_cross.visible = true

## I 开关背包、Esc 关面板。HUD 用 _unhandled_input 而不是 _input：
## 玩家在打字/Debug 控制台里敲 I 时不该弹背包。
func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var k := event as InputEventKey
	if not k.pressed or k.echo:
		return
	# 木箱面板开着时，E/Esc 都只负责关箱；否则 E 会再次落到 interactor，
	# 同一个键在「关 UI」和「再开箱」之间来回打架。
	if _chest_open and (k.physical_keycode == KEY_E or k.physical_keycode == KEY_ESCAPE):
		_close_chest()
		get_viewport().set_input_as_handled()
		return
	if k.physical_keycode == KEY_I:
		_toggle_panel()
		get_viewport().set_input_as_handled()
	elif k.physical_keycode == KEY_G:
		_toggle_craft()
		get_viewport().set_input_as_handled()
	elif _craft_open and k.physical_keycode == KEY_UP:
		_craft_sel = maxi(0, _craft_sel - 1)
		_craft_apply_sel()
		_scroll_craft_sel()
		get_viewport().set_input_as_handled()
	elif _craft_open and k.physical_keycode == KEY_DOWN:
		_craft_sel = mini(maxi(0, _craft_rows.size() - 1), _craft_sel + 1)
		_craft_apply_sel()
		_scroll_craft_sel()
		get_viewport().set_input_as_handled()
	elif _craft_open and (k.physical_keycode == KEY_ENTER or k.physical_keycode == KEY_KP_ENTER):
		_craft_selected()
		get_viewport().set_input_as_handled()
	elif k.physical_keycode == KEY_ESCAPE and _craft_open:
		_toggle_craft()
		get_viewport().set_input_as_handled()
	elif k.physical_keycode == KEY_ESCAPE and _panel_open:
		_toggle_panel()
		get_viewport().set_input_as_handled()

func _process(delta: float) -> void:
	_tick_clock()
	_tick_cross()
	_tick_belt()
	_tick_quest()
	# 生存条兜底轮询：信号没连上时每 0.5s 自查一次（见 _tick_stats 注释）
	_stat_poll += delta
	if _stat_poll >= 0.5:
		_stat_poll = 0.0
		_tick_stats()
	_tick_stat_fx(delta)
	_tick_warn()
	_tick_cook()
	_tick_notice(delta)
	_tick_dim(delta)
	_tick_prompt()
	# 手册入口行位置跟视口走。只在窗口尺寸真的变了才重排（每帧重排会打断布局）。
	var vw := _viewport_w()
	if absf(vw - _last_vw) > 0.5:
		_last_vw = vw
		_layout_hint()
	# 制作面板的高度上限跟着视口高走：窗口变矮时要重新夹一次，否则面板下沿会出屏。
	var vh := _viewport_h()
	if absf(vh - _last_vh) > 0.5:
		_last_vh = vh
		if _craft_open:
			_refresh_craft()

## 夜间整层压暗。
## 实心底板最大的副作用是夜里发光：环境光已经压到 0.35，它还是白天那块亮度，
## 在画面上比世界本身更亮，读起来像贴了一张纸。这里按夜色给整层乘一个系数，
## 白天 1.0、深夜 0.60 —— 和 mock 里 0.60 的口径一致。
## 只乘 RGB，alpha 保持 1：这是「调色」，不是把板子做成半透明。
func _tick_dim(delta: float) -> void:
	_dim_t += delta
	if _dim_t < 0.20:
		return
	_dim_t = 0.0
	var dn := get_tree().get_first_node_in_group(&"day_night")
	var t := 0.5
	if dn != null:
		t = float(dn.get("t"))
	var night := 0.0
	if t < 0.25:
		night = clampf(inverse_lerp(0.25, 0.15, t), 0.0, 1.0)
	elif t > 0.75:
		night = clampf(inverse_lerp(0.75, 0.85, t), 0.0, 1.0)
	var k := 1.0 - 0.40 * night
	if absf(k - _dim) < 0.004:
		return
	_dim = k
	if _root != null:
		_root.modulate = Color(k, k, k, 1.0)

## 操作反馈：收到 notice 后显示 2.2 秒，最后 0.6 秒淡出。
## 淡出而不是硬消失——硬消失会让人怀疑自己有没有看错。
func _tick_notice(delta: float) -> void:
	if _notice_line == null or _notice_pill == null:
		return
	if _notice_t <= 0.0:
		if _notice_pill.visible:
			_notice_pill.visible = false
			_notice_pill.modulate.a = 0.0
		return
	_notice_t = maxf(0.0, _notice_t - delta)
	var a := 1.0
	if _notice_t < 0.6:
		a = _notice_t / 0.6
	_notice_pill.visible = true
	_notice_pill.modulate.a = a
	if _notice_t <= 0.0:
		_notice_pill.modulate.a = 0.0
		_notice_pill.visible = false

## 烹饪进度：C 开锅后显示「烤蘑菇 42%」，结束后自动消失。
## 走 _cooking 的 progress()/current_recipe()，不自己算时间——
## 玩家中途走远会被 cooking 自己取消，HUD 只需要照实反映。
func _tick_cook() -> void:
	if _cook_line == null or _cook_pill == null:
		return
	if _cooking == null or not is_instance_valid(_cooking):
		_cooking = get_tree().get_first_node_in_group(&"cooking")
		if _cooking == null:
			if not _last_cook.is_empty():
				_last_cook = ""
				_cook_line.text = ""
				_cook_pill.visible = false
			return
	var busy := false
	if _cooking.has_method("is_cooking"):
		busy = bool(_cooking.call("is_cooking"))
	if not busy:
		if not _last_cook.is_empty():
			_last_cook = ""
			_cook_line.text = ""
			_cook_pill.visible = false
		return
	var rid := ""
	if _cooking.has_method("current_recipe"):
		rid = String(_cooking.call("current_recipe"))
	var p := 0.0
	if _cooking.has_method("progress"):
		p = float(_cooking.call("progress"))
	# progress() 契约上是 0..1；万一实现改成 0..100 也不至于显示 "4200%"
	if p > 1.0:
		p = p / 100.0
	p = clampf(p, 0.0, 1.0)
	var txt := "烹饪 %s %d%%" % [_zh(rid), int(round(p * 100.0))]
	if txt == _last_cook:
		return
	_last_cook = txt
	_pill_set(_cook_pill, _cook_line, txt, FS_BODY, DY_COOK)
	_cook_pill.visible = true

## 濒死警告：任意一项生存值触底时在准星上方亮一行。
## 只在「真的有事」时出现——常亮一行警告等于没有警告。
##
## 不要直接贴 survival.status_line()：它永远返回完整一行（「HP 100 | 饥饿 100 …
## (正常)」），拿它当警告等于把左上那四条状态条又抄一遍，还顶在屏幕正中，
## 满血满饱时也在喊，玩家第一次看到就会认定这行是装饰、从此不再读它。
## 所以这里自己按数值判，只在真的低到危险时才出字。
func _tick_warn() -> void:
	if _warn == null or _warn_pill == null:
		return
	if _survival == null or not is_instance_valid(_survival):
		_hide_warn()
		return
	var parts: Array = []
	var hp := _stat_value("hp")
	var hunger := _stat_value("hunger")
	var thirst := _stat_value("thirst")
	var warmth := _stat_value("warmth")
	if hp > 0.0 and hp <= 25.0:
		parts.append("重伤")
	if warmth <= 34.0:
		parts.append("失温 快找火源")
	elif warmth >= 39.5:
		parts.append("体温过高 找阴凉")
	if thirst <= 12.0:
		parts.append("脱水 去河边喝")
	if hunger <= 12.0:
		parts.append("饥饿 吃点东西")
	var dead := false
	if _survival.has_method("is_dead"):
		dead = bool(_survival.call("is_dead"))
	if dead:
		parts = ["你倒下了"]
	var line := "  ".join(parts)
	if line == _last_warn:
		return
	_last_warn = line
	if line.is_empty():
		_warn.text = ""
		_warn_pill.visible = false
		return
	_pill_set(_warn_pill, _warn, line, FS_BODY, DY_WARN)
	_warn_pill.visible = true

## 读当前某条状态的数值。直接从 survival 读属性而不是回头解析 Label 文本：
## 标签里是 "%.0f" 四舍五入过的字符串，拿它和 12 这种阈值比会差出一整点。
func _stat_value(key: String) -> float:
	if _survival != null and is_instance_valid(_survival):
		return _float_prop(_survival, key, _stat_default(key))
	return _stat_default(key)

func _hide_warn() -> void:
	if _last_warn.is_empty():
		return
	_last_warn = ""
	_warn.text = ""
	_warn_pill.visible = false

func _tick_prompt() -> void:
	if _interactor == null or _prompt == null:
		return
	var tip := ""
	if _interactor.has_method("get_target_prompt"):
		tip = String(_interactor.call("get_target_prompt"))
	if tip.length() > PROMPT_MAX:
		tip = tip.substr(0, PROMPT_MAX) + "…"
	if tip == _last_tip:
		return
	_last_tip = tip
	if tip.is_empty():
		_prompt.text = ""
		_prompt_pill.visible = false
		return
	_pill_set(_prompt_pill, _prompt, tip, FS_EMPH, DY_PROMPT)
	_prompt_pill.visible = true

## 把 day_night 的 t∈[0,1) 翻成「21:40」这种可读时刻。
## 映射按 day_night.gd 的 KEYS 表来：t=0 午夜、0.25 日出、0.5 正午、0.75 日落。
## 用一天 24 h 直接乘不够准（0.25 应该是 6:00，而真实脚本里那段是黎明偏早），
## 所以这里只做**语义对齐**：0→00:00、0.25→06:00、0.5→12:00、0.75→18:00。
func _tick_clock() -> void:
	if _clock == null:
		return
	if _dn == null:
		_dn = get_tree().get_first_node_in_group(&"day_night")
		if _dn == null:
			return
	var tt: float = _dn.get("t")
	var mins := int(round(tt * 1440.0)) % 1440
	var hh := mins / 60
	var mm := mins % 60
	var s := "%02d:%02d" % [hh, mm]
	# 夜段（18:00–06:00）换个色，读一眼就知道「天要黑了」。
	# 前缀不用 ☀/☾ —— 默认字体里没有这两个码位，夜里会渲染成豆腐块，
	# 用汉字「昼/夜」最稳（HUD 本来就有中文）。
	var night := tt >= 0.75 or tt < 0.25
	# 季节前缀（day_night 的 season_name()）：读一眼就知道现在是什么季节。
	# 汉字「春夏秋冬」比图标稳——默认字体没有 ❄/🍂 这类码位，会渲染成豆腐块。
	var season := ""
	if _dn.has_method("season_name"):
		season = str(_dn.call("season_name")) + " "
	var txt := season + ("夜 " if night else "昼 ") + s
	if txt == _last_clock:
		return
	_last_clock = txt
	_clock.text = txt
	# 夜里只压一点点亮度：时刻是右上唯一的主数值，压太狠就和天气名同级了。
	_clock.add_theme_color_override("font_color",
		Color(0.82, 0.88, 1.0, 0.95) if night else C_EMPH)
