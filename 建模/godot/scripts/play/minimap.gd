# -*- coding: utf-8 -*-
## 右上角圆形小地图。
##
## 为什么用 Control + 自绘而不是 SubViewport：
##   1. 工程要能在 --headless 下跑（验证/CI），SubViewport 在无渲染器时拿不到纹理；
##   2. 一张 168px 的地图开一个 3D 视口要额外走一遍完整渲染管线，成本远高于
##      900 次噪声查询 —— 本机实测小地图的瓶颈从来是采样，不是绘制。
##
## 性能结构（这是本文件最重要的部分）：
##   _process 每帧只做三件廉价的事：比距离、比计时器、比「光点集合签名」。
##   - 地形采样（900 次 terrain_height_at）只在「玩家走了 > 3m」或「满 0.5s」才做，
##     结果落在 _heights 里，_draw 直接读缓存 —— 不缓存的话 60fps 下每秒 5.4 万次
##     噪声调用，光小地图就能吃掉一整帧。
##   - _draw 只在真的需要时才被 queue_redraw 唤出，绝不每帧无条件重绘。
extends CanvasLayer

## 地图直径（像素）。128 是「贴住右上角、不抢右上天卡」的尺寸：
## 152 时圆图比旁边 300 宽的天气任务卡还高，一眼先看到地图而不是任务。
const MAP_D := 128.0
## 距屏幕右/上边缘的留白。小地图贴右上角，天气任务卡排在它左边（见 hud.gd 的 -156）。
const MAP_PAD := 16.0
## 顶部留白：圆图与右上卡片同一排，顶边都从 16 起。
const MAP_TOP := 16.0
## 极坐标采样：环数 × 扇区数。整张图从圆心向外一圈圈铺——
## 方格铺满圆盘时，边缘只能靠「少画几格」去逼近，128 的图上会看成一圈齿轮；
## 按环/扇区采，每一圈的边界本来就是圆的。12×48 = 576 次采样，比 30×30 的 900 次还省。
const RINGS := 12
const SECTORS := 48
## 1.0 倍率下的采样半径（米）。按契约 45m。
const SAMPLE_R := 45.0
## M 键循环的缩放档位。1.6 倍时半径变 72m，格子数不变 → 单格 4.3m。
const ZOOM_LEVELS := [1.0, 1.6]


## 地形缓存的重算间隔（秒）。0.5s 是「看得出在动」与「不掉帧」的分界。
const TERRAIN_STEP := 0.5
## 玩家位移超过这个距离就立刻重算（不然快速跑动时地图会滞后到离谱）
const MOVE_EPS := 3.0
## 光点/重绘的节流间隔。0.2s ≈ 5Hz，比这更快人眼也分辨不出来。
const REDRAW_STEP := 0.2

## 配色（与场景整体偏冷的自然色调一致）
const C_BG := Color(0.125, 0.115, 0.100)
const C_RING := Color(0.600, 0.580, 0.540)
## 地图外圈：这不是一块贴在屏幕上的圆，是一只钉在营地里的铜边罗盘。
## 三层边 = 深沿（压进画面）→ 木/铜框（有厚度）→ 内亮线（框被光打到的那一侧）。
const C_RIM := Color(0.300, 0.248, 0.190)
const C_RIM_HI := Color(0.706, 0.584, 0.362)
## 玩家指针：整张图唯一的黄铜，和状态栏/装备栏的框同一种金属
const C_NEEDLE := Color(0.960, 0.818, 0.455)
const C_WATER := Color(0.22, 0.30, 0.36)
## 浅水：水位以下 0.45 m 内单独一档，岸线才有一条可读的亮边
const C_SHALLOW := Color(0.30, 0.40, 0.46)
## 陆地按这一屏自己的最低/最高高度连续取色：平原、缓坡、山脊各有各的色，
## 不会因为出生点在海拔十几米而整张图压成一个平色。
const C_LAND_LO := Color(0.170, 0.195, 0.140)
const C_LAND_HI := Color(0.360, 0.390, 0.250)
const C_STEEP := Color(0.085, 0.100, 0.072)

const C_PLAYER := Color(0.965, 0.945, 0.885)
const C_CAMP := Color(1.00, 0.55, 0.18)
## 草原切片「风语石环」：青绿菱形（完成前也画，作为引导；完成后不变色，
## 环内保温是给玩家的奖励，地图上不该再提示「有事可做」）。
const C_RING := Color(0.18, 0.82, 0.72)
const C_DEER := Color(0.545, 0.520, 0.400)
const C_BOAR := Color(0.52, 0.38, 0.24)
const C_WOLF := Color(0.85, 0.24, 0.22)

# ---------------------------------------------------------------- 标记画法
## 形状说「类别」，颜色只说「具体是哪一个」—— 不能只靠色相区分：
##   玩家    箭头（唯一有朝向的标记）
##   篝火    火焰（有尖顶的 6 边形）
##   自建物  方块：棚屋=方块+尖顶 / 木箱=方块+中缝 / 栅栏=空心方块
##   鹿      空心圆环
##   野猪    实心圆
##   狼      倒三角（短、朝下，和玩家的大箭头区分）
##   石环    空心菱形 + 圆心点
##   切片    实心菱形
##   过渡带  骨白短线（不占任何群落色）
##
## 描边统一 1.5px：1600×900 再乘 0.8 后约 1.2px，仍是一条连续的线；
## 之前 1.0 的菱形描边在缩放后只剩 0.8px，读起来像脏边而不是轮廓。
const MARK_LINE := 1.5
const MARK_OUTLINE := Color(0.045, 0.040, 0.032, 0.94)
## 群落过渡带：骨白点。故意不用「下一个群落的颜色」—— 那会变成第二套色相编码。
const C_TRANS := Color(0.740, 0.700, 0.580, 0.62)
## 过渡带采样：16 个方向 × 2 圈，每次只扫一圈（1.0s 一圈）。
## 一次 biome_at ≈ 26 次 ground_h，16 次/秒 ≈ 416 次 ground_h/秒，
## 只有地形缓存（≈1150 次/秒）的四成，而且摊在每帧，不会像整圈重采样那样顶一下。
const TRANS_DIRS := 16
const TRANS_RINGS := [0.55, 0.90]
const TRANS_STEP := 1.0

## 水面判定容差：地形高度贴着水面时算水（滩涂不该显示成草地色）
const WATER_EPS := 0.05
## 陡坡阈值（相邻格高差 > 0.9m）
const STEEP_D := 0.9

# ================================================================ 区域名横幅
## 横幅挂在同一个 CanvasLayer 下（layer=9 已被小地图占用）。再开一层只会让
## 「HUD(10) 永远在最上」这条唯一的层级约定多出一个不确定因素。
## 纵向落点：控件顶边 95px（1080p 基准）。
## draw_string 的 y 是**基线**不是顶边，所以全部数值都从 ascent/descent 反推
## （fallback 字体 Open Sans SemiBold：ascent@30=33，descent@30=9，
## ascent@14=15，descent@14=5 —— 这些是用和报告同一个探针实测出来的）：
##   主标题基线 = 95 + 28 = 123 → 行盒 y ∈ [90, 132]
##   副标题基线 = 95 + 46 = 141 → 行盒 y ∈ [126, 146]
## 主标题行盒顶正好压在 90，落在约定的 90~130 带里。
## 副标题必然越过 130：30px 主标题的行盒本身就有 42px 高，两行文字塞不进
## 40px 的带子，这是排版事实，不是偏差。
##
## 为什么横向不会撞 HUD（按 hud.gd 里的真实常量在 1920 宽下算的）：
##   左上：视角(18,14,280×22) / 工具(18,38,320×22) / 状态条(18,64,200×92)
##         → 占 x ∈ [18, 338]，y ∈ [14, 156]
##   右上：天气左沿 1920-330=1590（170 宽）、时钟左沿 1920-152=1768，
##         y ∈ [14, 82]（含任务行 1598~1902 与任务提示）
##   小地图自身 x ∈ [1736, 1904]，y ∈ [16, 184]
## 横幅控件铺满整宽、文字用 HORIZONTAL_ALIGNMENT_CENTER 居中，最宽的一行
## 副标题 140px → x ∈ [890, 1030]。离左上那一列右沿 338 还有 552px，
## 离右上那一簇的左沿 1590 还有 560px —— 纵向虽然和它们同高，横向完全错开。
const BANNER_Y := 95.0
const BANNER_H := 64.0
const BANNER_TITLE_Y := 28.0
const BANNER_SUB_Y := 46.0
const BANNER_RULE_Y := 55.0

## 淡入 / 停留 / 淡出。0.4+2.5+0.6 = 3.5s：够读完两行，又不至于赖在屏幕上。
const FADE_IN := 0.4
const HOLD_TIME := 2.5
const FADE_OUT := 0.6
## 区域检测间隔。每帧算 _biome_id 要做 5 次噪声，0.25s 一次已经跟得上走路速度
## （最快 5.2m/s 也只挪 1.3m），再密没有意义。
const REGION_STEP := 0.25

const TITLE_SIZE := 30
const SUB_SIZE := 14

## 区域名 → [主标题, 副标题]。副标题按 world_gen 的 CREATURE_MIX 写：
## verdant 鹿鹿猪 / ember 猪猪鹿 / glowmoon 狼鹿狼 / amethyst 狼猪 / blossom 鹿鹿猪。
const REGION_TEXT := {
	"verdant": ["苍翠之地", "鹿群与浆果的故乡"],
	"ember": ["焰秋坡", "野猪横行的红土缓坡"],
	"glowmoon": ["蓝月林", "夜半狼嚎的白桦林"],
	"amethyst": ["紫晶崖", "晶簇投下狼影的崖壁"],
	"blossom": ["花见原", "樱落时鹿蹄轻踏的草原"],
}

const C_TITLE := Color(0.96, 0.91, 0.76)
const C_SUB := Color(0.80, 0.74, 0.56)
## 描边：横幅压在天空上，纯浅色字会被亮云吃掉。用深色描边代替底板，
## 既保证可读性，又不给画面加一块突兀的方块。
const C_OUTLINE := Color(0.03, 0.04, 0.03)

## 内嵌画布：只有挂了脚本的 Control 才有 _draw()，所以不能直接用 Control.new()
class MapCanvas extends Control:
	## 回调到宿主。用 weak 引用会更严谨，但 CanvasLayer 与小地图同生共死，
	## 小地图没了这个 Control 也没了，不必再绕一层。
	var host: Node = null

	func _draw() -> void:
		if host != null:
			host.call("_draw_map", self)


## 横幅画布：独立于小地图的 Control，只有这样它才能水平居中于整屏
## （小地图那个 Control 只有 168px 宽，右对齐，坐标系完全不同）。
class BannerCanvas extends Control:
	var host: Node = null

	func _draw() -> void:
		if host != null:
			host.call("_draw_banner", self)


var _canvas: MapCanvas = null
## 地形高度缓存（CELLS × CELLS）。PackedFloat32Array 比 Array[float] 省 8 倍内存，
## 而且 _draw 里按下标读不会触发装箱。
var _heights := PackedFloat32Array()
var _cache_center := Vector3(1e20, 0.0, 0.0)   # 一个不可能的位置 → 首帧必定重建
var _cache_r := SAMPLE_R
# 夜间整层压暗（与 HUD 同一套系数，见 hud.gd 的 _tick_dim）
var _dim := 1.0
var _dim_t := 0.0
var _terrain_t := 1e20                          # 同理，首帧立刻采样
var _redraw_t := 1e20
var _zoom_idx := 0

var _player: Node3D = null
var _water_y := -0.42
var _water_queried := false
## 上一帧的光点签名，用来判断「集合/位置变了，要重绘」
var _sig := 0
## 群落过渡带缓存：1 = 该方向/圈层与玩家所在群落不同。按圈层分批扫描。
var _trans := PackedByteArray()
var _trans_t := 1e20
var _trans_ring := 0
var _biome_here := ""

# ---------------------------------------------------------------- 横幅状态
var _banner: BannerCanvas = null
## 当前所在生态区 id（"verdant" 等）。空串 = 未知（无 world_gen / 尚无定位）。
var _region := ""
## 已经播过横幅的那一个区。和 _region 分开存：_region 是「我在哪」，
## _last_region 是「我上次为哪个区弹过」，两者相等才不弹。
var _last_region := ""
var _region_t := 0.0
var _banner_phase := 0   # 0=隐藏 1=淡入 2=停留 3=淡出
var _banner_t := 0.0
var _banner_title := ""
var _banner_sub := ""
## 读档后的第一次定位只做静默对齐，不弹横幅。原因见 load_state 的注释：
## 存档里的 last_region 与读档后的实际位置完全可能对不上（存档把玩家送回了
## 出生点、或玩家在别的区存的档），直接比较就会在读档 0.25s 后糊玩家一脸标题。
var _region_suppress := false

func _ready() -> void:
	add_to_group(&"minimap")
	# 9：低于 HUD 的 10，玩家真挨打时血条要压在小地图上面
	layer = 9
	_heights.resize(RINGS * SECTORS)
	_heights.fill(NAN)
	_trans.resize(TRANS_DIRS * TRANS_RINGS.size())
	_trans.fill(0)

	_canvas = MapCanvas.new()
	_canvas.name = "Canvas"
	_canvas.host = self
	# 小地图不吃鼠标：否则右上角点一下就吞掉一次交互点击
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.size = Vector2(MAP_D, MAP_D)
	add_child(_canvas)

	_banner = BannerCanvas.new()
	_banner.name = "RegionBanner"
	_banner.host = self
	_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_banner.visible = false       # 没有区域时连绘制调用都省了
	_banner.size = Vector2(10.0, BANNER_H)
	add_child(_banner)

	var vp := get_viewport()
	if vp != null:
		vp.size_changed.connect(_layout)
	_layout()

func _layout() -> void:
	if _canvas == null:
		return
	var vp := get_viewport()
	if vp == null:
		return
	var w := vp.get_visible_rect().size.x
	var h := vp.get_visible_rect().size.y
	# 右上角：贴右缘留 16px。纵向用 MAP_TOP 避开 HUD 文字区（见常量注释）。
	# 下限夹到 MAP_PAD：视口比地图还窄时（无头模式下 root.size 只有 64×64，
	# 真实窗口被拖到很窄时同理），不夹就会算出负数 x，整张地图滑到屏幕外看不见。
	# 纵向同理：窗口矮到放不下 96+168 时，退回到尽量靠上但不越过 MAP_PAD。
	var top := MAP_TOP
	if h - MAP_D - MAP_PAD < top:
		top = maxf(MAP_PAD, h - MAP_D - MAP_PAD)
	_canvas.position = Vector2(maxf(MAP_PAD, w - MAP_D - MAP_PAD), top)
	_canvas.queue_redraw()

	if _banner != null:
		# 横幅横跨整屏再居中，而不是「放在屏幕中央某个小控件里」——
		# 这样窗口一拉伸，文字始终在视觉中线上，不用跟着算偏移。
		var bh := vp.get_visible_rect().size.y
		var wide := maxf(w, 320.0)
		_banner.size = Vector2(wide, BANNER_H)
		# 视口比横幅还矮时（无头 64×64）别把 y 算成负数或把标题顶出屏幕
		_banner.position = Vector2((w - wide) * 0.5, minf(BANNER_Y, maxf(0.0, bh - BANNER_H)))
		_banner.queue_redraw()

# ================================================================ 每帧节流
func _process(delta: float) -> void:
	_tick_dim(delta)
	var pl := _get_player()
	var ppos := pl.global_position if pl != null else Vector3.ZERO

	_terrain_t += delta
	_redraw_t += delta
	if pl != null and ppos.distance_to(_cache_center) > MOVE_EPS:
		_rebuild_terrain(ppos, true)
	elif _terrain_t >= TERRAIN_STEP:
		_rebuild_terrain(ppos, false)
	_tick_transition(delta, pl, ppos)

	# 只有「该重绘」才 queue_redraw：小地图 95% 的帧什么都不做
	var sig := _signature(pl, ppos)
	if sig != _sig or _redraw_t >= REDRAW_STEP:
		_sig = sig
		_redraw_t = 0.0
		_canvas.queue_redraw()

	# 区域检测：0.25s 一次。没有玩家（无头/换场景）就不查，也不要弹横幅。
	_region_t += delta
	if _region_t >= REGION_STEP:
		_region_t = 0.0
		if pl != null:
			_check_region(ppos)
	_tick_banner(delta)

## 夜间压暗：地图是全屏最亮的一块实心色，夜里不压会像一颗发光的灯。
## 只乘 RGB，alpha 不动 —— 调色，不是半透明。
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
	if _canvas != null:
		_canvas.modulate = Color(k, k, k, 1.0)

# ================================================================ 群落过渡带
## 每次只扫一圈（16 个方向），1.0s 一圈：两圈 2s 内画完，成本约 416 次 ground_h/秒，
## 摊在每帧里不会像「整圈一次重采样」那样顶出一帧卡顿。
## biome_at 是 world_gen 的公开接口（8 群落），和生态区横幅用的 _biome_id 不是同一套。
func _tick_transition(delta: float, pl: Node3D, ppos: Vector3) -> void:
	if pl == null:
		return
	_trans_t += delta
	if _trans_t < TRANS_STEP:
		return
	_trans_t = 0.0
	var sc := _scene()
	if sc == null or not sc.has_method("biome_at"):
		# 换场景/脚本化测试：清掉上一张图的点，别把旧过渡带留在新地图上
		for i in _trans.size():
			_trans[i] = 0
		if _canvas != null:
			_canvas.queue_redraw()
		return
	# 玩家脚下的群落每圈都重取：一次分类相对 16 个方向采样很便宜，
	# 但隔 2s 才更新的话，跨区之后过渡带会整圈反向。
	_biome_here = String(sc.call("biome_at", ppos.x, ppos.z))
	var ring := _trans_ring % TRANS_RINGS.size()
	_trans_ring = (ring + 1) % TRANS_RINGS.size()
	var rad := _cur_radius() * float(TRANS_RINGS[ring])
	var base := ring * TRANS_DIRS
	for k in TRANS_DIRS:
		var a := TAU * float(k) / float(TRANS_DIRS)
		var bid := String(sc.call("biome_at",
			ppos.x + cos(a) * rad, ppos.z + sin(a) * rad))
		_trans[base + k] = 0 if bid == _biome_here else 1
	if _canvas != null:
		_canvas.queue_redraw()

# ================================================================ 区域横幅
## 取当前生态区。_biome_id 是 world_gen 的下划线私有方法，但它是目前唯一
## 能拿到「区」的入口（没有公开别名）。has_method 判空后调用，取不到就
## 返回空串 —— 静默不弹，绝不在无头测试里 push_error。
func _query_region(pos: Vector3) -> String:
	var sc := _scene()
	if sc == null or not sc.has_method("_biome_id"):
		return ""
	var v = sc.call("_biome_id", pos.x, pos.z)
	if v == null:
		return ""
	return String(v)

## 跨区才弹。同一区反复经过不重复弹；离开再回来才算新的一次。
## 开局第一次定位也算「跨入」—— _last_region 初值是空串，与任何真实区都不同。
func _check_region(pos: Vector3) -> void:
	var id := _query_region(pos)
	if id.is_empty():
		return
	_region = id
	if _region_suppress:
		# 读档后的第一次定位：只把 _last_region 对齐到实际所站的区，不弹。
		# 不做这一步的话，存档记的是 A 区、读档却站在 B 区，0.25s 后就会
		# 凭空弹一条 B 区的标题 —— 玩家并没有「走进」B 区。
		_region_suppress = false
		_last_region = id
		return
	if id == _last_region:
		return
	_last_region = id
	_show_banner(id)

func _show_banner(id: String) -> void:
	var t: Array = REGION_TEXT.get(id, [])
	if t.size() < 2:
		return        # 未知区（未来新加的生态）不弹，而不是弹一个空标题
	_banner_title = String(t[0])
	_banner_sub = String(t[1])
	_banner_phase = 1
	_banner_t = 0.0
	if _banner != null:
		_banner.visible = true
		_banner.queue_redraw()

## 状态机：淡入 → 停留 → 淡出 → 隐藏。
## 用「阶段 + 阶段内计时」而不是一条总计时再算 alpha，是为了让三段时长
## 可以各自调（比如以后想让停留变 4s），不用重算别的段的边界。
##
## 关键：一次 tick 必须能把多段走完（left 余量往下传）。
## 真实帧 delta 只有 0.016，但一旦发生一次长卡顿（加载区块能卡 100+ ms），
## 单段推进就会让横幅多赖一整个阶段 —— 淡入卡一下，内容就少显示 0.4s。
func _tick_banner(delta: float) -> void:
	if _banner_phase == 0:
		return
	var left := delta
	# 上限 4 次：三个阶段的正常切换最多 3 次，多出来的一定是逻辑出错，
	# 宁可少推进也不要在这里死循环。
	var guard := 0
	while left > 0.0 and _banner_phase != 0 and guard < 4:
		guard += 1
		var need := FADE_IN
		match _banner_phase:
			2:
				need = HOLD_TIME
			3:
				need = FADE_OUT
		var rest := need - _banner_t
		if left < rest:
			_banner_t += left
			left = 0.0
		else:
			left -= rest
			_banner_t = 0.0
			match _banner_phase:
				1:
					_banner_phase = 2
				2:
					_banner_phase = 3
				3:
					_banner_phase = 0
					if _banner != null:
						_banner.visible = false
	if _banner != null and _banner_phase != 0:
		_banner.queue_redraw()

## 横幅当前的透明度。0 表示本该不可见。
func _banner_alpha() -> float:
	match _banner_phase:
		1:
			return clampf(_banner_t / FADE_IN, 0.0, 1.0)
		2:
			return 1.0
		3:
			return clampf(1.0 - _banner_t / FADE_OUT, 0.0, 1.0)
	return 0.0

## 光点签名：把「玩家位置 + 三类光点数量」揉成一个数。
## 数量变了说明有篝火被点着/建筑被拆/生物生灭；位置变化由 0.2s 定时兜住。
func _signature(pl: Node3D, ppos: Vector3) -> int:
	var n := 0
	n += get_tree().get_nodes_in_group(&"campfire").size() * 7
	n += get_tree().get_nodes_in_group(&"structure").size() * 13
	n += get_tree().get_nodes_in_group(&"creature").size() * 29
	if pl != null:
		n += int(ppos.x * 4.0) * 131 + int(ppos.z * 4.0) * 17
		n += int(pl.rotation.y * 8.0) * 3
	return n

func _get_player() -> Node3D:
	if _player != null and is_instance_valid(_player) and _player.is_inside_tree():
		return _player
	_player = null
	var sc := get_tree().current_scene
	if sc != null:
		var n := sc.get_node_or_null("Player")
		if n is Node3D:
			_player = n as Node3D
	return _player

func _scene() -> Node:
	# 优先 current_scene；但 shot_scene / 测试脚本是把 world.tscn 实例化后当子节点挂，
	# 这时 current_scene 是外层容器、没有地形契约方法，小地图会整块空掉（只剩底圈）。
	# 回退到 world_gen 组，让「截图里的小地图」和真机一致。
	var sc := get_tree().current_scene
	if sc != null and sc.has_method("terrain_height_at"):
		return sc
	var g := get_tree().get_first_node_in_group(&"world_gen")
	if g != null:
		return g
	return sc

func _water_line() -> float:
	if not _water_queried:
		_water_queried = true
		var sc := _scene()
		if sc != null and sc.has_method("water_level"):
			_water_y = float(sc.call("water_level"))
	return _water_y

# ================================================================ 地形缓存
func _cur_radius() -> float:
	return SAMPLE_R * float(ZOOM_LEVELS[_zoom_idx])

## 按「环心 + 扇区中线」采样：每一圈的边界天生是圆弧，不用再想办法遮台阶。
## 每环每扇区一个采样点，索引 i = ring * SECTORS + sec。
func _rebuild_terrain(center: Vector3, forced: bool) -> void:
	var sc := _scene()
	if sc == null or not sc.has_method("terrain_height_at"):
		# 没有地形查询（脚本化测试 / 换场景）就留空，不要 push_error 刷屏
		_cache_center = center
		_terrain_t = 0.0
		return
	var r := _cur_radius()
	var i := 0
	for ring in RINGS:
		var rr := r * (float(ring) + 0.5) / float(RINGS)
		for sec in SECTORS:
			var a := TAU * (float(sec) + 0.5) / float(SECTORS)
			_heights[i] = float(sc.call("terrain_height_at",
				center.x + cos(a) * rr, center.z + sin(a) * rr))
			i += 1
	_cache_center = center
	_cache_r = r
	_terrain_t = 0.0
	if forced:
		_sig = _sig + 1   # 地形变了也要重绘（玩家位置可能没动，但地形缓存换了）

# ================================================================ 绘制
func _draw_map(c: Control) -> void:
	var ctr := Vector2(MAP_D * 0.5, MAP_D * 0.5)
	var rad := MAP_D * 0.5
	# 实心圆底：不透明，草地纹理和树干剪影才穿不进来。
	c.draw_circle(ctr, rad, C_BG)
	_draw_terrain(c, ctr, rad)
	# 过渡带压在地形上、标记下：它是地形信息，不该盖住篝火和生物
	_draw_transition(c, ctr, rad)
	# 圆边收口：极坐标采样本身就铺到了 rad，这里只用 2.4px 底色把最外那圈的
	# 亚像素缝压掉，再压 1px 细环。不需要再「遮台阶」——没有台阶可遮。
	c.draw_arc(ctr, rad - 1.2, 0.0, TAU, 96, C_BG, 2.4, true)
	# 内侧暗角：贴边压三档暗。地形铺满到 rad 时圆是一块「贴纸」，
	# 往里凹一档之后，四边的地形才退到框后面去。
	for i in 3:
		c.draw_arc(ctr, rad - 4.6 - float(i) * 2.2, 0.0, TAU, 96,
			Color(0.0, 0.0, 0.0, 0.085 - 0.022 * float(i)), 2.4, true)
	# 三层收口（外→内）：深沿 1.4 / 铜框 2.0 / 内亮 1.0。
	# 单一道 1px 细环读起来是「截图裁了一个圆」，三层才读得出「有厚度的物件」。
	c.draw_arc(ctr, rad - 0.5, 0.0, TAU, 96, C_OUTLINE, 1.4, true)
	c.draw_arc(ctr, rad - 2.4, 0.0, TAU, 96, C_RIM, 2.0, true)
	c.draw_arc(ctr, rad - 3.9, 0.0, TAU, 96, C_RIM_HI, 1.0, true)
	# 四向刻点：把「上」钉死在正上方。四个点比一圈刻度便宜，也比指北针好读。
	# 试过在四个斜向补小刻/小点：128px 上根本读不出来，还会和鹿、狼的色点混成一片。
	for d: Vector2 in [Vector2(0.0, -1.0), Vector2(1.0, 0.0), Vector2(0.0, 1.0), Vector2(-1.0, 0.0)]:
		var pn: Vector2 = ctr + d * (rad - 2.4)
		c.draw_circle(pn, 1.8, C_RIM_HI)
		c.draw_circle(pn - d * 0.6, 1.0, Color(1.0, 0.95, 0.82, 0.85))
	_draw_blips(c, ctr, rad)
	# 缩放档位提示（只在放大时显示，1.0 时不需要占地方）
	if _zoom_idx != 0:
		var f := ThemeDB.fallback_font
		if f != null:
			c.draw_string(f, Vector2(ctr.x - 12.0, MAP_D - 5.0), "×%.1f" % float(ZOOM_LEVELS[_zoom_idx]),
				HORIZONTAL_ALIGNMENT_CENTER, 24.0, 10, C_RING)

func _draw_terrain(c: Control, ctr: Vector2, rad: float) -> void:
	var wy := _water_line()
	# ---- 先把这一屏的陆地高差量出来 ----
	# 按本屏自己的最低/最高取色：平原、缓坡、山脊就各自有各自的色，
	# 不会因为出生点常年在水平线以上十几米，整张图都是最高一档的同一种颜色。
	var hmin := 1e9
	var hmax := -1e9
	for i in _heights.size():
		var hv: float = _heights[i]
		if is_nan(hv) or hv <= wy + WATER_EPS:
			continue
		hmin = minf(hmin, hv)
		hmax = maxf(hmax, hv)
	# 地图原点始终是玩家，但缓存是按「上次采样中心」采的。玩家走进 3m 触发重算之前
	# 两者是不同的点：不补这个偏移，地形就会整体滞后最多 3m，看起来像地图在脚下滑。
	var pl := _get_player()
	var ppm := rad / _cache_r
	var bx: float = _cache_center.x
	var bz: float = _cache_center.z
	if pl != null:
		bx = pl.global_position.x
		bz = pl.global_position.z
	var off := Vector2((_cache_center.x - bx) * ppm, (_cache_center.z - bz) * ppm)
	var o := ctr + off
	var step_r := rad / float(RINGS)
	var step_a := TAU / float(SECTORS)
	for ring in RINGS:
		# 每块往外多铺 0.7px、左右各多铺 0.06 个扇区：环之间不留缝，
		# 露出来的底色会像一圈圈同心网格。
		var r0 := maxf(0.0, float(ring) * step_r - 0.7)
		var r1 := float(ring + 1) * step_r + 0.7
		if ring == RINGS - 1:
			r1 = rad + 0.1
		for sec in SECTORS:
			var i := ring * SECTORS + sec
			var h := _heights[i]
			if is_nan(h):
				continue
			var a0 := float(sec) * step_a - step_a * 0.06
			var a1 := float(sec + 1) * step_a + step_a * 0.06
			var col: Color
			if h <= wy + WATER_EPS:
				# 贴岸的一档水色更亮：纯色水面读不出岸线走向
				col = C_SHALLOW if h > wy - 0.45 else C_WATER
			else:
				# 一屏之内几乎没有高差（平原 / 台地）时不要压到最深那档，否则整张图
				# 会黑成一个洞。没有起伏就按「开阔地」给最亮一档。
				var t := 1.0
				if hmax - hmin > 0.6:
					t = clampf((h - hmin) / (hmax - hmin), 0.0, 1.0)
				col = C_LAND_LO.lerp(C_LAND_HI, t)
			# 陡坡：和内侧那一环比。环是同心圆，坡度本来就沿半径方向读。
			if ring > 0:
				var hin: float = _heights[i - SECTORS]
				if not is_nan(hin) and absf(h - hin) > STEEP_D:
					col = col.lerp(C_STEEP, 0.65)
			var d0 := Vector2(cos(a0), sin(a0))
			var d1 := Vector2(cos(a1), sin(a1))
			if ring == 0:
				# 最内环要铺到圆心：四边形的内边会落到负半径、自交，三角化会直接失败。
				c.draw_colored_polygon(PackedVector2Array([o, o + d0 * r1, o + d1 * r1]), col)
			else:
				c.draw_colored_polygon(PackedVector2Array([
					o + d0 * r0, o + d1 * r0, o + d1 * r1, o + d0 * r1]), col)

## 群落过渡带：在「这一圈的这一方向已经换群落」的位置画一道 4px 切向短线。
## 16 个方向足够看出过渡带走向；短线比圆点更像「边界」，也不会和生物圆点混淆。
func _draw_transition(c: Control, ctr: Vector2, rad: float) -> void:
	if _trans.size() < TRANS_DIRS * TRANS_RINGS.size():
		return
	for ri in TRANS_RINGS.size():
		var rr := rad * float(TRANS_RINGS[ri])
		var base := ri * TRANS_DIRS
		for k in TRANS_DIRS:
			if _trans[base + k] == 0:
				continue
			var a := TAU * float(k) / float(TRANS_DIRS)
			var dv := Vector2(cos(a), sin(a))
			var tv := Vector2(-dv.y, dv.x)
			var p := ctr + dv * rr
			c.draw_line(p - tv * 2.0, p + tv * 2.0, C_TRANS, MARK_LINE, true)

## 篝火：6 点火焰轮廓（上尖下圆），和「圆点=生物」彻底分开。
func _draw_flame(c: Control, p: Vector2, s: float, col: Color) -> void:
	var pts := PackedVector2Array([
		p + Vector2(0.0, -s),
		p + Vector2(s * 0.68, -s * 0.22),
		p + Vector2(s * 0.42, s * 0.46),
		p + Vector2(0.0, s * 0.72),
		p + Vector2(-s * 0.42, s * 0.46),
		p + Vector2(-s * 0.68, -s * 0.22),
	])
	c.draw_colored_polygon(pts, col)
	pts.append(pts[0])
	c.draw_polyline(pts, MARK_OUTLINE, MARK_LINE, true)

## 自建建筑：统一方块。子类型只加细节，不再用「圆点换颜色」。
func _draw_structure(c: Control, p: Vector2, kind: String, col: Color) -> void:
	var h := 2.6
	var rect := Rect2(p - Vector2(h, h), Vector2(h * 2.0, h * 2.0))
	if kind == "fence":
		# 栅栏：只留框，说明它是「围起来」而不是「一间屋」
		c.draw_rect(rect, col, false, MARK_LINE, true)
		return
	c.draw_rect(rect, col, true)
	if kind == "shelter":
		# 棚屋：方块上加一个 7px 宽尖顶
		var roof := PackedVector2Array([
			p + Vector2(-h - 0.4, -h + 0.6),
			p + Vector2(0.0, -h - 2.2),
			p + Vector2(h + 0.4, -h + 0.6),
		])
		c.draw_colored_polygon(roof, col)
		roof.append(roof[0])
		c.draw_polyline(roof, MARK_OUTLINE, MARK_LINE, true)
	c.draw_rect(rect, MARK_OUTLINE, false, MARK_LINE, true)
	if kind == "chest":
		# 木箱：方块中间一道横缝（箱盖）
		c.draw_line(p + Vector2(-h + 0.4, 0.0), p + Vector2(h - 0.4, 0.0),
			MARK_OUTLINE, 1.0, true)

## 生物：鹿=空心圆环、野猪=实心圆、狼=倒三角。
func _draw_creature(c: Control, p: Vector2, kind: String, col: Color) -> void:
	match kind:
		"boar":
			c.draw_circle(p, 2.3, col)
			c.draw_arc(p, 2.3, 0.0, TAU, 16, MARK_OUTLINE, MARK_LINE, true)
		"wolf":
			var tri := PackedVector2Array([
				p + Vector2(-3.0, -2.4), p + Vector2(3.0, -2.4), p + Vector2(0.0, 3.2)])
			c.draw_colored_polygon(tri, col)
			tri.append(tri[0])
			c.draw_polyline(tri, MARK_OUTLINE, MARK_LINE, true)
		_:
			# 鹿（以及未来未登记的温顺生物）：空心圆环，轮廓本身就是形状
			c.draw_arc(p, 2.5, 0.0, TAU, 16, col, MARK_LINE, true)

func _draw_blips(c: Control, ctr: Vector2, rad: float) -> void:
	var r := _cache_r
	var ppm := rad / r
	var pl := _get_player()
	var base := _cache_center
	if pl != null:
		base = pl.global_position

	# ---- 篝火（先画，压在地形上但在建筑之下）：火焰形，不是圆点
	for n in get_tree().get_nodes_in_group(&"campfire"):
		if not (n is Node3D):
			continue
		if not _camp_lit(n):
			continue
		# 显式写 Variant：本工程的 project.godot 把 INFERRED_DECLARATION 当错误，
		# 而 _to_map 正常返回 Vector2、越界返回 null，推断不出具体类型。
		var p: Variant = _to_map((n as Node3D).global_position, base, ctr, ppm)
		if p == null or (p as Vector2).distance_to(ctr) > rad - 3.0:
			continue
		_draw_flame(c, p as Vector2, 4.4, C_CAMP)

	# ---- 风语石环（草原切片地标）：空心菱形 + 圆心点。
	# 空心的「环」和实心的「切片」靠填充区分，不只靠青绿/群落色。
	for n in get_tree().get_nodes_in_group(&"plains_ring"):
		if not (n is Node3D):
			continue
		var rp: Variant = _to_map((n as Node3D).global_position, base, ctr, ppm)
		if rp == null or (rp as Vector2).distance_to(ctr) > rad - 4.0:
			continue
		var rc := rp as Vector2
		var rs := 4.8
		var dia := PackedVector2Array([
			rc + Vector2(0.0, -rs), rc + Vector2(rs, 0.0),
			rc + Vector2(0.0, rs), rc + Vector2(-rs, 0.0),
		])
		c.draw_colored_polygon(dia, Color(C_RING.r, C_RING.g, C_RING.b, 0.18))
		dia.append(dia[0])
		c.draw_polyline(dia, C_RING, MARK_LINE, true)
		c.draw_circle(rc, 1.0, C_RING)

	# ---- 群落切片地标（湖/林/山/雪/沙/矿）：实心菱形按群落配色。
	# 门闩没开的片不画：地标确实在世界里，但引导只在玩家踏进群落之后才出现。
	var wg := get_tree().get_first_node_in_group(&"world_gen")
	for n in get_tree().get_nodes_in_group(&"slice_marker"):
		if not (n is Node3D):
			continue
		var bid := String(n.get_meta("biome", ""))
		if bid.is_empty():
			continue
		if wg != null and wg.has_method("slice_active") \
				and not bool(wg.call("slice_active", bid)):
			continue
		var sp: Variant = _to_map((n as Node3D).global_position, base, ctr, ppm)
		if sp == null or (sp as Vector2).distance_to(ctr) > rad - 4.0:
			continue
		var sc := sp as Vector2
		var ss := 4.4
		var sd := PackedVector2Array([
			sc + Vector2(0.0, -ss), sc + Vector2(ss, 0.0),
			sc + Vector2(0.0, ss), sc + Vector2(-ss, 0.0),
		])
		var scol: Color = n.get_meta("color", Color.WHITE)
		c.draw_colored_polygon(sd, scol)
		sd.append(sd[0])
		c.draw_polyline(sd, MARK_OUTLINE, MARK_LINE, true)

	# ---- 建筑：统一方块；棚屋加尖顶、木箱加中缝、栅栏只留空心框。
	# 篝火已经在 campfire 组里画成火焰，这里跳过，避免同一个坐标叠两个标记。
	for n in get_tree().get_nodes_in_group(&"structure"):
		if not (n is Node3D):
			continue
		var p: Variant = _to_map((n as Node3D).global_position, base, ctr, ppm)
		if p == null or (p as Vector2).distance_to(ctr) > rad - 2.5:
			continue
		var kind := String(n.get_meta("kind", ""))
		if kind.is_empty() and n.has_method("kind"):
			kind = String(n.call("kind"))
		var col := Color(0.62, 0.66, 0.66)
		match kind:
			"shelter":
				col = Color(0.34, 0.78, 0.82)   # 青
			"chest":
				col = Color(0.92, 0.80, 0.30)   # 黄
			"campfire":
				# 点着时由 campfire 组画火焰；没点着时这里画一枚压暗火苗，
				# 否则「我造的篝火在哪」会从地图上消失。两处不会同帧重复画。
				var cf: Node = n.get_node_or_null("Campfire")
				if cf != null and _camp_lit(cf):
					continue
				_draw_flame(c, p as Vector2, 4.4, Color(C_CAMP.r, C_CAMP.g, C_CAMP.b, 0.42))
				continue
			"fence":
				col = Color(0.60, 0.60, 0.58)   # 灰
		_draw_structure(c, p as Vector2, kind, col)

	# ---- 生物：鹿=空心圆环、野猪=实心圆、狼=倒三角。
	# 三种形状 + 三种颜色，色弱玩家也能从轮廓分出「会不会咬人」。
	for n in get_tree().get_nodes_in_group(&"creature"):
		if not (n is Node3D):
			continue
		var n3 := n as Node3D
		# 影狼白天被藏起来（visible=false），地图上也不该留一个红点
		if not n3.visible:
			continue
		if n3.has_method("is_dead") and bool(n3.call("is_dead")):
			continue
		var p: Variant = _to_map(n3.global_position, base, ctr, ppm)
		if p == null or (p as Vector2).distance_to(ctr) > rad - 2.0:
			continue
		var kind := ""
		if n3.has_method("kind"):
			kind = String(n3.call("kind"))
		else:
			kind = String(n3.get("_kind"))
		var col := C_DEER
		match kind:
			"boar":
				col = C_BOAR
			"wolf":
				col = C_WOLF
		_draw_creature(c, p as Vector2, kind, col)

	# ---- 玩家：白色三角，朝向跟着 Player.rotation.y
	# 本工程的模型 +Z 是「脸」，所以世界方向 (sin ry, cos ry) 直接就是屏幕 (x, y)。
	# 注意小地图的 +y 是屏幕向下，对应世界 +z —— 与俯视一致，不翻转。
	var ang := 0.0
	if pl != null:
		ang = pl.rotation.y
	var dir := Vector2(sin(ang), cos(ang))
	var perp := Vector2(-dir.y, dir.x)
	var tri := PackedVector2Array([
		ctr + dir * 9.0,
		ctr - dir * 3.4 + perp * 4.0,
		ctr - dir * 3.4 - perp * 4.0,
	])
	# 铜针 + 深描边：白三角在浅色草地上会「陷」进去，和地图底色也拉不开。
	# 描边用同心放大 1.5（和全图 MARK_LINE 同一档），比逐边偏移简单，
	# 也不会在小尺寸上把尖角磨圆。
	var tri_ol := PackedVector2Array([
		ctr + dir * 10.5,
		ctr - dir * 4.9 + perp * 5.5,
		ctr - dir * 4.9 - perp * 5.5,
	])
	c.draw_colored_polygon(tri_ol, C_OUTLINE)
	c.draw_colored_polygon(tri, C_NEEDLE)
	# 针尖一枚高光点：6px 的三角不加这一下，读起来是一块色板而不是有朝向的针
	c.draw_circle(ctr + dir * 5.6, 1.1, Color(1.0, 0.95, 0.84, 0.92))

## 横幅绘制。控件本身就是整屏宽，所以 draw_string 的 HORIZONTAL_ALIGNMENT_CENTER
## 配宽度 = 控件宽，天然就是屏幕水平居中 —— 不用手算文字宽度做偏移
## （手算的偏移在换字号或换字体后会立刻错位）。
func _draw_banner(c: Control) -> void:
	if _banner_phase == 0:
		return
	var a := _banner_alpha()
	if a <= 0.001:
		return
	var f := ThemeDB.fallback_font
	if f == null:
		return
	var w := c.size.x
	var ct := Color(C_TITLE.r, C_TITLE.g, C_TITLE.b, C_TITLE.a * a)
	var cs := Color(C_SUB.r, C_SUB.g, C_SUB.b, C_SUB.a * a)
	var co := Color(C_OUTLINE.r, C_OUTLINE.g, C_OUTLINE.b, 0.75 * a)

	# 描边：同一段文字先画 8 个方向的偏移再画本体。
	# 比开 Label 的 outline 省一个节点，也避免 Label 自带的最小尺寸影响布局。
	for off in [Vector2(-1, 0), Vector2(1, 0), Vector2(0, -1), Vector2(0, 1),
			Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1)]:
		c.draw_string(f, Vector2(0.0, BANNER_TITLE_Y) + (off as Vector2) * 1.5,
			_banner_title, HORIZONTAL_ALIGNMENT_CENTER, w, TITLE_SIZE, co)
	c.draw_string(f, Vector2(0.0, BANNER_TITLE_Y), _banner_title,
		HORIZONTAL_ALIGNMENT_CENTER, w, TITLE_SIZE, ct)

	# 副标题只用一层柔和的描边，否则小字加 8 向描边会糊成一团
	c.draw_string(f, Vector2(0.0, BANNER_SUB_Y + 1.0), _banner_sub,
		HORIZONTAL_ALIGNMENT_CENTER, w, SUB_SIZE, co)
	c.draw_string(f, Vector2(0.0, BANNER_SUB_Y), _banner_sub,
		HORIZONTAL_ALIGNMENT_CENTER, w, SUB_SIZE, cs)

	# 一条短横线把两行隔开，顺便给「这是标题条」一个视觉落点
	var hw := 46.0
	c.draw_line(Vector2(w * 0.5 - hw, BANNER_RULE_Y), Vector2(w * 0.5 + hw, BANNER_RULE_Y),
		Color(C_RING.r, C_RING.g, C_RING.b, 0.5 * a), 1.5, true)

## 世界坐标 → 地图像素。返回 null 表示「不值得算」（非 Node3D / 无位置）。
func _to_map(w: Vector3, base: Vector3, ctr: Vector2, ppm: float) -> Variant:
	var dx := (w.x - base.x) * ppm
	var dz := (w.z - base.z) * ppm
	# 先做粗筛：超出采样半径的一律不画（也顺手省掉后面的距离计算）
	var lim := _cache_r * ppm
	if absf(dx) > lim + 4.0 or absf(dz) > lim + 4.0:
		return null
	return Vector2(ctr.x + dx, ctr.y + dz)

func _camp_lit(n: Node) -> bool:
	if n.has_method("is_lit"):
		return bool(n.call("is_lit"))
	var v = n.get("_lit")
	if v is bool:
		return v
	return false

# ================================================================ 输入
## M 键：1.0 ↔ 1.6 缩放。
## 用 physical_keycode 直接判而不是新加 InputMap 动作 —— 契约要求
## 「禁止新增 InputMap」，而且 M 是小地图自己的键，不该污染全局输入表。
func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var k := event as InputEventKey
	if not k.pressed or k.echo:
		return
	if k.physical_keycode != KEY_M:
		return
	_zoom_idx = (_zoom_idx + 1) % ZOOM_LEVELS.size()
	# 半径变了必须重采样，并把 _cache_center 打回脏值让 _process 下一帧立刻重建
	_cache_center = Vector3(1e20, 0.0, 0.0)
	_terrain_t = 1e20
	# 过渡带按旧半径采的，缩放后立即作废，下一帧重扫第一圈
	_trans_t = 1e20
	_trans_ring = 0
	_trans.fill(0)
	var pl := _get_player()
	_rebuild_terrain(pl.global_position if pl != null else Vector3.ZERO, true)
	_canvas.queue_redraw()
	get_viewport().set_input_as_handled()

# ================================================================ 对外查询（存档/HUD 可能要用）
func zoom() -> float:
	return float(ZOOM_LEVELS[_zoom_idx])

func save_state() -> Dictionary:
	return {"zoom": _zoom_idx, "last_region": _last_region}

func load_state(d: Dictionary) -> void:
	if d.is_empty():
		return
	_zoom_idx = clampi(int(d.get("zoom", 0)), 0, ZOOM_LEVELS.size() - 1)
	# 只恢复「上一个区」这份记忆，绝不因此补弹横幅：读档瞬间画面还在重建，
	# 一条「苍翠之地」盖上来纯属打扰。玩家真走出去再走回来，自然还会弹。
	_last_region = String(d.get("last_region", ""))
	_region = _last_region
	_region_suppress = true
	_banner_phase = 0
	_banner_t = 0.0
	if _banner != null:
		_banner.visible = false
	_cache_center = Vector3(1e20, 0.0, 0.0)
	_terrain_t = 1e20
	_trans_t = 1e20
	_trans_ring = 0
	_trans.fill(0)
	if _canvas != null:
		_canvas.queue_redraw()
