class_name OutlinePreset
extends RefCounted
## A 档描边参数的唯一真相源（2026-11-08 起为管线默认）。
##
## 世界场景（scenes/world.tscn 的 OutlinePass 节点）与六视图取证（tools_scratch/six_view.gd）
## 都从这里取参数，不在各脚本里各写一套。要调柔和度只改本文件。
##
## 三档：
##   SOFT    —— 软档，管线默认。线宽按资产尺寸收细、阈值按尺寸抬、墨色随亮度。
##   LEGACY  —— 改前的硬档（1.35 px / 阈值 0.055 / 常量近黑墨色，等价 world.tscn 未挂
##              OutlinePass 时代的观感）。OutlinePass.style = 1 即一键回退。
##   WORLD   —— 软档的世界内版本。全屏只有一道 pass，不能按件给尺寸，
##              所以阈值取单档、max_dist 放到 80 m（只描近中景，远景自动淡出）。

enum Style { SOFT = 0, LEGACY = 1 }

## 旧硬档 = scripts/outline_pass.gd 改动前的导出默认值，原样搬来作回退基线。
const LEGACY := {
	"px": 1.35,
	"threshold": 0.055,
	"strength": 0.72,
	"edge_color": Color(0.075, 0.055, 0.045),
	"ink_floor": 1.0,      # 恒定墨色：不随亮度变化
	"ink_hi": 1.0,
	"max_dist": 220.0,
}

## 软档的共用值（三个尺寸段只差线宽/阈值/描边距离）。
const SOFT_STRENGTH := 0.62
const SOFT_EDGE_COLOR := Color(0.085, 0.066, 0.052)
const SOFT_INK_FLOOR := 0.28    # 暗部墨线压到基本色的 28%
const SOFT_INK_HI := 0.95       # 亮部略提，但不到 1.0，避免纯黑边

## 尺寸段（按单件 AABB 最大边，单位 m）。数值 = 本轮对照样例实拍调定：
##   草 0.90 px / 0.085（小件只留外轮廓）  岩 0.95 px / 0.062（硬面多，线略粗）
##   树 0.85 px / 0.100（大件阈值最高、线最细，防内部碎线）
const SOFT_BANDS := [
	{"max_dim": 0.80, "px": 0.80, "threshold": 0.085, "max_dist": 12.0},
	{"max_dim": 2.80, "px": 0.85, "threshold": 0.062, "max_dist": 24.0},
	{"max_dim": 1.0e9, "px": 0.75, "threshold": 0.100, "max_dist": 50.0},
]

## 世界内预设：近中景一棵 4.5 m 的树上阈值 0.100 会把树叶内部全抹平，
## 所以单档取 0.082（略低于大件档，保住叶团轮廓），线宽取 1.50。
##
## 2026-11-12 线宽统一（饥荒规格 STYLE_SPEC_DONTSTARVE.md 第 1 章）：
##   0.90 px / 0.070 在 1280×720 实机只有约 1 px，MSAA 4X 解析后树冠轮廓
##   读成「没有黑线」；角色反壳 2.4 px 与世界线比值 2.67 也超出规格的
##   [1.0, 1.8] 区间。
##
## edge_px 不等于屏幕线宽：单进程扫描（tools_scratch/probe_outline_width.gd，
## 30 m 同机位）实测 0.90 / 1.30 逐像素同级，1.50 才是第一档可感知加粗
## （墨量 +20%，天空-树冠交界暗带 2.51→3.06 px），1.70 与 2.00 同级（+39%）。
## 因此取 1.50：比值 2.20 / 1.50 = 1.47，落在 [1.0, 1.8] 内。
##
## threshold 0.070 → 0.082 是加粗的配套：线宽上去后若阈值不动，
## 树冠内部小面之间的弱深度台阶会被一起描黑；抬阈值等于「只留更强的深度断口」，
## 实测抹掉约 5% 的弱线（弱线多为叶团内部的假边），主轮廓不受影响。
const WORLD := {
	"px": 1.50,
	# P0 成像层：世界档只保留主轮廓，减弱树冠内部与草簇内部的碎线；
	# 阈值 0.082 → 0.088、强度 0.62 → 0.60，远景距离 80 → 65 m（规格：>50 m 淡出）。
	"threshold": 0.105,
	"strength": 0.60,
	"edge_color": SOFT_EDGE_COLOR,
	"ink_floor": SOFT_INK_FLOOR,
	"ink_hi": SOFT_INK_HI,
	"max_dist": 65.0,
}

## 角色 / 生物专用一档（2026-11-10 起）。不走全屏 pass，而是
## scripts/char_outline.gd 给每件角色挂一层反壳，所以这条只影响角色。
##
## 为什么是 2.2 px（2026-11-12 线宽统一后）：
##   * 世界档抬到 1.50 px 后，角色不再需要 2.4 px 才能「比环境重一档」：
##     2.20 / 1.50 = 1.47，正好落在规格 [1.0, 1.8] 的中段；
##   * 2.4 px 时比值 2.67，角色在近景读作「贴纸黑边」，2.2 px 仍足以在
##     6 m 看清倒角面，同时线不再抢主体；
##   * 反壳 shader 在 cov<0.20 时 discard、ALBEDO 恒不透明，实测不会出现
##     半透明灰边，风险只有「断成点线」；1.5 px 世界档的碎片块反而更少；
##   * max_dist 40 m 是硬切（fragment 里 discard，没有渐隐）：40 m 内满宽
##     2.2 px，越过 40 m 立即交给世界 depth pass 的 1.50 px，跳变 0.7 px
##     已在肉眼下不可分辨（改前是 2.4 → 0.9 的 1.5 px 跳变）。
const CHARACTER := {
	# 2026-12-06：2.20 → 3.00。生物走的是「饥荒式粗墨线」，而且世界档的 depth pass
	# 当前是关着的（OutlinePass.enabled=false），场景里只有角色这一条线，
	# 不存在「角色线比世界线重太多」的观感问题；2.2 px 在 7.4 m 机位下只有约 1 px，
	# 读成没有线。玩家素体自己写 width_px（3.4→2.5），不受这一档影响。
	"px": 3.00,
	"ink": SOFT_EDGE_COLOR,
	"max_dist": 40.0,
	# ---- 手绘墨线（2026-12-06）----
	# 线宽抖动：匀线读成「机器描的边」，粗细不匀才像笔尖压出来的。
	# 下缘加重：朝下的面线更粗 —— 饥荒的墨线在下缘/暗侧明显更重。
	# 两项都是 0 时完全回到改前的匀线观感。
	"wobble": 0.30,
	"under_bias": 0.35,
}


static func character_preset() -> Dictionary:
	return CHARACTER.duplicate()


static func soft_for_size(max_dim: float) -> Dictionary:
	## 单件取证用：按资产 AABB 最大边选尺寸段。
	for band in SOFT_BANDS:
		if max_dim < float(band["max_dim"]):
			return {
				"px": float(band["px"]),
				"threshold": float(band["threshold"]),
				"strength": SOFT_STRENGTH,
				"edge_color": SOFT_EDGE_COLOR,
				"ink_floor": SOFT_INK_FLOOR,
				"ink_hi": SOFT_INK_HI,
				"max_dist": float(band["max_dist"]),
			}
	return WORLD.duplicate()


static func world_preset() -> Dictionary:
	return WORLD.duplicate()


static func legacy() -> Dictionary:
	return LEGACY.duplicate()
