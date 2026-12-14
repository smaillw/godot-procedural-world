# -*- coding: utf-8 -*-
## 三种野生生物（鹿 / 野猪 / 狼）的全新程序化模型 —— 2026-12-07 从零重建
##
## 定位
##   * 造型数据 100% 是本文件自己的设计表：与 creature.gd 里已有的四代外形
##     （路径放样 / 轴向放样 / GLB 拆分 / 方块拼装）没有任何几何或参数复用。
##   * 只实现 creature.gd 的**关节协议**（腿/膝/头/尾/耳/眼睑枢轴 + 材质与描边约定），
##     所以步态、眨眼、尾巴、耳朵、受击白闪这些动画代码一行都不用改。
##
## 画风（与主角同一套语言，见 docs/WORLD_ART_LANGUAGE_20261204.md）
##   圆润体块（椭圆截面放样 + 平滑法线）、剪影优先、70/20/10 体量
##   （躯干+头 70% / 四肢+耳尾 20% / 角牙眼鼻蹄 10%）、去饱和大地浊色、
##   平涂色阶 + 暗部排线（creature_body.gdshader）。
##   **无描边**（2026-12-07 定稿，2026-12-09 落地）：反壳通道整条停用，
##   生物靠「比环境亮一档 + 内部 2–3 阶色块」与背景分离。
##   几何里残留的绕序 / 封口 / 截面转 45° 等「为反壳服务」的约定一律保留，
##   它们在无壳时只是无害的保守做法，不再逐条清理。
##
## 造型口径（2026-12-07 第三版：按第 13.1 节「生物气质三型」重做）
##   第二版把三只都做成了「圆桶身 + 短粗腿 + 大圆眼 + 大垂耳」的同一套配方，
##   黑剪影关过不了（三只涂黑后几乎分不开），被判「呆」得没有区分度。
##   这一版只动**剪影与比例**，把三型表的九栏逐栏拉开：
##     * 鹿（友善）：曲线 + 末端全收圆；细长腿（腿长≈肩高 0.76）；颈细可见、头高于背线；
##       躯干收窄无垂腹；耳大而圆软、角缩成桩、尾小；大圆眼靠侧靠后、瞳孔小；吻短上扬。
##     * 野猪（中立）：直线与钝角、末端全钝化；粗短腿（腿长≈肩高 0.42）；圆厚垂腹；
##       肩峰隆起做成**圆弧**；颈粗、头与身等宽；耳小贴、牙不外露、尾细；小眼平视居中；吻平钝。
##     * 狼（邪恶）：斜线与尖角（耳尖 / 吻端 / 牙 / 肩胛尖棱 / 鬃毛 / 爪）；肩高臀低前倾成三角；
##       深胸收腰（胸腰比 1.44）；颈粗短带鬃毛、头低于肩；前腿长直、后腿蓄力弯；
##       耳小而尖前倾、露齿、尾垂蓬；小而窄的眼靠前；吻深不细、略下压；冷暗 + 一处亮色点。
##   表面语言（着色器 / 描边 / 色族 / 关节协议）沿用不变。
##
## 坐标（根空间，未缩放）：+Z 朝头、+Y 向上、+X 为左侧、脚底 y = 0。
## 约定：所有枢轴静止旋转为零，静止造型烘进子网格（动画直接写 rotation.x/z）。
##
## 三角面预算：每只 ≤ 1200（2026-12-07 用户批准，旧上限 520）。实际数值由探针实测。
extends RefCounted

const KIND_INDEX := {"deer": 0, "boar": 1, "wolf": 2}

## 眼睑球冠：半角（弧度）与半径倍率。闭合时绕 Z 转到盖住瞳孔，睁开时掀到外上方。
const LID_HALF := 1.36
const LID_K := 1.10
## 眼球埋进头部表面的比例（越大埋得越深）
const EYE_SINK := 0.38

# ==================================================================== 配色
## 去饱和大地浊色（线性值）。着色器还会再做 28% 去饱和 + 脏色 (0.90,0.86,0.78)，
## 所以这里给的是「比目标略亮略饱和」的作者色。
## 三型的明度阶梯（2026-12-07 第三版）：鹿 暖浅最高 → 野猪 中明度灰褐 → 狼 冷暗最低。
##   * 鹿：腹背明度差最小（对比最低），腿只比身暗一档。
##   * 野猪：腹背明度差最小（中立型不靠明度说话），整体压在中间档。
##   * 狼：整体冷暗，亮色只留给**一处**（眼白）+ 牙（骨色），其余不许出现亮块。
const DEER_COL := {
	"body": Color(0.50, 0.36, 0.22), "spine": Color(0.41, 0.29, 0.18),
	"belly": Color(0.66, 0.56, 0.41), "muzzle": Color(0.60, 0.51, 0.37),
	"leg": Color(0.38, 0.27, 0.17), "knee": Color(0.32, 0.22, 0.14),
	"hoof": Color(0.13, 0.10, 0.09), "bone": Color(0.64, 0.56, 0.43),
	"nose": Color(0.12, 0.09, 0.08), "lid": Color(0.33, 0.23, 0.15),
	"ear": Color(0.52, 0.38, 0.25), "spot": Color(0.76, 0.69, 0.52),
	"tail": Color(0.76, 0.69, 0.52), "sclera": Color(0.74, 0.69, 0.58),
}
## 野猪配色（2026-12-09 按参考图重做，随后改棕色）：棕身 + 浅米色眼周斑 + 浅粉棕鼻盘 + 深色蹄。
## 参考图是低模平涂 + 逐面明暗，所以 _boar() 里把着色器的去饱和 / 脏色 / 毛噪 / 暗部排线全关了，
## 并且整只改用**逐面法线**（棱面感）。这里的线性值就是屏幕上看到的颜色（受光面再乘平涂增益）。
## 配色（2026-12-11 按新参考图重做）：整体深棕灰 —— 参考图主体约 #5A4741，
## 背顶略浅偏暖、腹部与下颌深一档，腿从上到下由深棕压到近黑，蹄是暖灰，鼻盘比吻略浅。
const BOAR_COL := {
	"body": Color(0.102, 0.061, 0.050), "spine": Color(0.148, 0.091, 0.078),
	"belly": Color(0.043, 0.024, 0.020), "head": Color(0.106, 0.066, 0.054),
	"leg": Color(0.040, 0.028, 0.025), "knee": Color(0.026, 0.018, 0.016),
	"hoof": Color(0.300, 0.250, 0.220),
	"snout": Color(0.109, 0.066, 0.055), "nose": Color(0.157, 0.096, 0.078),
	"nostril": Color(0.008, 0.004, 0.003), "mouth": Color(0.008, 0.004, 0.003),
	"patch": Color(0.029, 0.016, 0.015), "mane": Color(0.040, 0.024, 0.020),
	"ear": Color(0.078, 0.046, 0.038), "tail": Color(0.040, 0.024, 0.020),
	"tail_tuft": Color(0.010, 0.005, 0.005),
	"lid": Color(0.022, 0.013, 0.012),
	"sclera": Color(0.640, 0.620, 0.580), "iris": Color(0.030, 0.020, 0.016),
}
const WOLF_COL := {
	"body": Color(0.160, 0.175, 0.215), "spine": Color(0.085, 0.090, 0.115),
	"belly": Color(0.220, 0.230, 0.260), "muzzle": Color(0.200, 0.210, 0.240),
	"leg": Color(0.115, 0.120, 0.145), "knee": Color(0.090, 0.095, 0.115),
	"hoof": Color(0.055, 0.055, 0.062), "bone": Color(0.82, 0.78, 0.64),
	"nose": Color(0.040, 0.035, 0.035), "lid": Color(0.120, 0.125, 0.150),
	"ear": Color(0.105, 0.110, 0.135), "tail": Color(0.140, 0.150, 0.180),
	"tail_tip": Color(0.260, 0.270, 0.300), "sclera": Color(0.80, 0.72, 0.44),
	# 毛簇色（鬃毛 / 肩胛）：介于脊色与体色之间。直接用脊色会让尖簇读成
	# 插在身上的黑片，而不是从身上长出来的毛。
	"tuft": Color(0.125, 0.135, 0.165),
	"claw": Color(0.060, 0.060, 0.066),
}

# ==================================================================== 设计表
## 截面站：[cx, cy, cz, 半宽, 正半径, 负半径]
##   侧轴 = up × 切线；正轴 = 切线 × 侧轴。半宽沿侧轴，正/负半径沿正轴两侧。
##   身体/头：up = +Y，所以「正半径」朝背、「负半径」朝腹。
##   腿/角/牙：up = +Z，所以「正半径」朝前、「负半径」朝后。

# ---- 鹿（友善）：曲线 + 末端全收圆；细长腿、颈细可见、头高于背线、躯干收窄无垂腹
# 脊线水平（背顶 0.935~0.950），肩高 0.95；髋枢轴高 0.72 → 腿长/肩高 = 0.76（规格 0.8）
const DEER_BODY := [
	[0.0, 0.760, -0.420, 0.065, 0.070, 0.075],
	[0.0, 0.770, -0.330, 0.140, 0.135, 0.150],
	[0.0, 0.765, -0.140, 0.170, 0.155, 0.175],
	[0.0, 0.760, 0.060, 0.168, 0.155, 0.170],
	[0.0, 0.755, 0.220, 0.145, 0.150, 0.155],
	[0.0, 0.760, 0.320, 0.100, 0.115, 0.110],
	# 胸口收圆：颈根比胸口窄一圈，这一站把胸口收成一个小圆环再封口，
	# 否则从正面看胸口是一个黑洞
	[0.0, 0.775, 0.355, 0.062, 0.075, 0.085],
]
const DEER_NECK_AT := Vector3(0.0, 0.800, 0.290)
const DEER_NECK := [
	[0.0, 0.800, 0.290, 0.085, 0.090, 0.095],
	[0.0, 0.890, 0.355, 0.066, 0.070, 0.074],
	[0.0, 0.975, 0.400, 0.058, 0.060, 0.064],
]
const DEER_HEAD_AT := Vector3(0.0, 1.020, 0.430)
const DEER_HEAD_ROT := Vector3(0.06, 0.0, 0.0)
const DEER_HEAD := [
	[0.0, 0.000, -0.120, 0.082, 0.080, 0.084],
	[0.0, 0.018, -0.035, 0.120, 0.104, 0.110],
	[0.0, 0.012, 0.045, 0.110, 0.094, 0.100],
	[0.0, 0.006, 0.115, 0.078, 0.068, 0.072],
	[0.0, 0.016, 0.165, 0.056, 0.048, 0.052],
	[0.0, 0.028, 0.190, 0.032, 0.030, 0.030],
]
const DEER_NOSE := [Vector3(0.0, 0.032, 0.200), Vector3(0.030, 0.024, 0.018)]
## 梅花斑贴片：[站下标, 截面角, 沿站展宽, 沿角展宽]。左右各一枚对称（构建时再镜像一份）
const DEER_SPOTS := [
	[1.30, 0.45, 0.20, 0.18],
	[2.20, 0.15, 0.18, 0.16],
	[1.75, 0.95, 0.18, 0.16],
]
## 耳（大而圆软：叶形叶片 + 收圆末端），以耳根为原点；右耳由 _mirror_x 生成
## 叶片厚度不低于 0.018：反壳世界宽度 7.5mm×斜接 1.41≈10.6mm，薄于它的末梢会被壳整片盖黑
const DEER_EAR_L := [
	[0.000, 0.000, 0.000, 0.034, 0.022, 0.022],
	[0.050, 0.050, -0.012, 0.070, 0.024, 0.024],
	[0.095, 0.088, -0.025, 0.076, 0.024, 0.024],
	[0.130, 0.108, -0.034, 0.062, 0.022, 0.022],
	[0.152, 0.115, -0.040, 0.044, 0.018, 0.018],
]
## 角（缩成桩：一对圆头短桩，不分叉），头部坐标系；右侧由 _mirror_x 生成
const DEER_ANTLER_L := [
	[0.050, 0.082, -0.020, 0.026, 0.026, 0.026],
	[0.064, 0.128, -0.030, 0.022, 0.022, 0.022],
	[0.070, 0.156, -0.034, 0.015, 0.015, 0.015],
]
const DEER_LEG := {
	"hip_f": Vector3(0.110, 0.680, 0.180), "knee_f": Vector3(0.110, 0.370, 0.195),
	"foot_f": Vector3(0.110, 0.050, 0.180),
	"hip_b": Vector3(0.115, 0.680, -0.250), "knee_b": Vector3(0.115, 0.370, -0.300),
	"foot_b": Vector3(0.115, 0.050, -0.250),
	"r_hip": 0.062, "r_mid": 0.042, "r_knee": 0.042, "r_shin": 0.034, "r_ankle": 0.036,
	"hoof": Vector3(0.046, 0.0, 0.052),
	"stag": [0.0, 0.0, 0.0, 0.0],
}
const DEER_TAIL_AT := Vector3(0.0, 0.775, -0.425)
## 尾段：[长度, 根半径, 梢半径, 截面站数, 边数]
const DEER_TAIL := [[0.075, 0.038, 0.026, 2, 4]]

# ---- 野猪（2026-12-11 按新参考图重做：深棕灰、棱面低模）
# 参考图要点（2026-12-13 按新参考图的三视图逐项量过一遍）：
#   身体是一根前后都收圆的方桶：背线从肩峰一路下斜到滚圆的臀部，腹线却是一条平线（0.168），
#   腿只露出五分之一身高，是又粗又直的柱子、略向内收，蹄是暖灰色；
#   头与身体连成一体（没有细颈），头是一整块楔形：后段是宽脸颊（几乎和身宽一样宽），
#   往前收成一根粗吻，额头和吻顶之间有一道明显的「额鼻台阶」；吻端是一块大鼻盘，盘面两个竖长鼻孔；
#   吻侧中线一道深色嘴线，绕到吻端下面成一道弧；眼睛很小（深色眼眶 + 一圈眼白 + 黑瞳孔 + 高光），
#   嵌在脸颊前上方；头顶两侧一对厚实的小三角耳，朝外上方；尾巴细，垂在臀后，末端一小撮毛簇。
# 尺寸（根空间，量自参考图三视图，1px = 1.79mm）：
#   肩峰顶 0.809、臀 0.680、臀后端面 z=-0.43；腹线 0.168（平）；鼻尖 z=0.860；
#   身宽 0.60（正视 342px）、头宽 0.52（脸颊）、鼻盘宽 0.22；腿心 x=±0.185、宽 0.145 / 前后 0.17。
# 截面方度（见 _sq_top / _sq_bot）：身体上半 2.4 / 下半 4.5 —— 参考图正视图的腹底是平的，
#   腿是从平底上直直伸出来的；头 3.0 / 2.6 —— 正视图里是一张宽脸，眼位在脸的侧前方。
const BOAR_BODY := [
	[0.0, 0.420, -0.428, 0.110, 0.085, 0.105],
	[0.0, 0.420, -0.400, 0.215, 0.130, 0.170],
	[0.0, 0.420, -0.350, 0.275, 0.185, 0.225],
	[0.0, 0.420, -0.280, 0.297, 0.235, 0.248],
	[0.0, 0.420, -0.180, 0.300, 0.288, 0.252],
	[0.0, 0.420, -0.060, 0.300, 0.335, 0.252],
	[0.0, 0.420, 0.060, 0.300, 0.366, 0.252],
	[0.0, 0.420, 0.188, 0.295, 0.389, 0.252],
	[0.0, 0.420, 0.300, 0.280, 0.378, 0.248],
	[0.0, 0.420, 0.400, 0.250, 0.355, 0.225],
	[0.0, 0.420, 0.470, 0.200, 0.325, 0.190],
	[0.0, 0.420, 0.520, 0.140, 0.300, 0.160],
]
## 颈根接缝：参考图没有脖子，头后段整圈埋在躯干前端里。
## 颈仍保留一小圈（头枢轴协议要求有个不动点），永远埋在躯干与头里。
const BOAR_NECK_AT := Vector3(0.0, 0.490, 0.360)
const BOAR_NECK := [
	[0.0, 0.490, 0.360, 0.060, 0.060, 0.060],
	[0.0, 0.490, 0.420, 0.200, 0.190, 0.190],
]
const BOAR_HEAD_AT := Vector3(0.0, 0.500, 0.400)
const BOAR_HEAD_ROT := Vector3.ZERO
## 头（头部坐标系 = 根空间平移 (-0.50, -0.40)）：一整块楔形，11 站一路收到鼻尖。
## 顶线（根空间）：0.770 → 0.785 → 0.770 → 0.745 → 0.715 → 0.690 → 0.655 → 0.600 → 0.560 → 0.535 → 0.520
##   —— 0.615~0.74 那一段是额鼻台阶，0.74 之后吻顶只有 0.3~0.5 的缓坡。
## 底线（根空间）：0.200 → 0.225 → 0.250 → 0.265 → 0.282 → 0.295 → 0.308 → 0.322 → 0.338 → 0.355 → 0.370
##   —— 下颌线从喉部一路斜着抬到鼻尖，吻的下半就是下唇。
## 半宽：0.250 → 0.262 → 0.262 → 0.235 → 0.200 → 0.172 → 0.150 → 0.134 → 0.122 → 0.114 → 0.108
##   —— 脸颊几乎和身宽（0.30）一样宽，眼位那一站（z≈0.615）收到 0.20，脸面才转得向前。
const BOAR_HEAD := [
	[0.0, -0.015, -0.040, 0.250, 0.285, 0.285],
	[0.0, -0.010, 0.040, 0.262, 0.295, 0.265],
	[0.0, -0.010, 0.110, 0.262, 0.280, 0.240],
	[0.0, -0.013, 0.170, 0.235, 0.258, 0.222],
	[0.0, -0.018, 0.215, 0.200, 0.233, 0.200],
	[0.0, -0.025, 0.260, 0.172, 0.215, 0.180],
	[0.0, -0.035, 0.300, 0.150, 0.190, 0.157],
	[0.0, -0.045, 0.340, 0.134, 0.145, 0.133],
	[0.0, -0.052, 0.380, 0.122, 0.112, 0.110],
	[0.0, -0.057, 0.420, 0.114, 0.092, 0.088],
	[0.0, -0.058, 0.460, 0.108, 0.078, 0.072],
]
## 鼻盘：吻端一块略微外翻的大圆盘（参考图正视图量出来 0.22 宽 × 0.13 高），
## 比吻端截面略大一圈做出盘沿，下面留 2cm 给下唇和嘴线。
const BOAR_NOSE := [
	[0.0, -0.058, 0.446, 0.110, 0.080, 0.074],
	[0.0, -0.058, 0.464, 0.112, 0.082, 0.076],
	[0.0, -0.058, 0.473, 0.104, 0.074, 0.068],
]
## 耳：厚实的小三角耳，根在头顶两侧、尖朝外上方并略向前倾。
## 参考图：耳根在 x≈±0.21 / y≈0.70，耳尖 y≈0.80，侧视宽 0.14、正视宽 0.10。
const BOAR_EAR_L := [
	[0.000, 0.000, 0.000, 0.052, 0.023, 0.023],
	[0.028, 0.050, 0.004, 0.050, 0.022, 0.022],
	[0.055, 0.094, 0.008, 0.036, 0.018, 0.018],
	[0.072, 0.124, 0.012, 0.018, 0.011, 0.011],
]
## 腿：短粗直柱，上粗下细、略向内收；蹄比腿略宽，是一整块暖灰（参考图看不到分趾）。
## 参考图量出来：腿心 x=±0.185、正面宽 0.145、侧面宽 0.17（前后比左右粗一圈，用 k_x 压扁），
## 蹄正面 0.145 / 侧面 0.16。髋枢轴抬到 0.40：躯干半宽只有 0.30，髋再低腿顶会从躯干侧面戳出来。
const BOAR_LEG := {
	"hip_f": Vector3(0.192, 0.400, 0.280), "knee_f": Vector3(0.188, 0.165, 0.283),
	"foot_f": Vector3(0.184, 0.055, 0.280),
	"hip_b": Vector3(0.192, 0.400, -0.275), "knee_b": Vector3(0.188, 0.165, -0.283),
	"foot_b": Vector3(0.184, 0.055, -0.275),
	"r_hip": 0.098, "r_mid": 0.094, "r_knee": 0.090, "r_shin": 0.088, "r_ankle": 0.080,
	"hoof": Vector3(0.076, 0.0, 0.086),
	"k_x": 0.86,
	"k_knee": 0.92,
	"sides": 8,
	"toes": false,
	"stag": [0.0, 0.0, 0.0, 0.0],
}
const BOAR_TAIL_AT := Vector3(0.0, 0.455, -0.428)
const BOAR_TAIL := [[0.095, 0.016, 0.011, 2, 4], [0.045, 0.024, 0.008, 2, 4]]

# ---- 狼（邪恶）：斜线与尖角；肩高臀低前倾成三角、深胸收腰、粗颈鬃毛、露齿、尾垂蓬
# 背顶 0.620 → 0.715 → 0.800（髋，略隆）→ 0.785（背，最低）→ 0.865 → 0.935（肩胛）；
# 腹线 0.505 → 0.485 → 0.450 → 0.410 → 0.385 → 0.375；
# 胸深 0.560 / 腰深 0.375 → 胸腰比 1.49（规格 ≤1.5）；肩高 0.935、臀高 0.800。
# 2026-12-09 优化（剪影反馈「身体结构太僵硬」）：
#   原来背线是一条笔直的斜坡（0.605 → 0.930 单调直线）、腹线是一条水平直线（0.42 → 0.41）、
#   臀端直接平切 —— 整只读成一块斜三角板。改三处：
#   * 背线做成 S 形：肩后陡（0.37）→ 背 / 腰近平（-0.09，髋比背中段略高）→ 臀再陡降（1.11 → 1.46）。
##     肩胛仍是最高点，「肩高臀低、前倾成三角」不变，只是不再是一条直线。
#     （第一版只把斜率摊匀，中段仍是 0.25~0.30 的均匀斜率，剪影里看不出差别，
##       所以又给髋部加了 1.5cm 隆起，让背线出现真正的拐点。）
#   * 腹线从胸口 0.375 一路提到髋部 0.450，做出犬科的「收腰」下划线；
#   * 臀端补一站收圆，不再是刀切的平端。
const WOLF_BODY := [
	[0.0, 0.560, -0.455, 0.050, 0.060, 0.055],
	[0.0, 0.585, -0.390, 0.115, 0.130, 0.100],
	[0.0, 0.620, -0.300, 0.145, 0.180, 0.170],
	[0.0, 0.625, -0.130, 0.165, 0.160, 0.215],
	[0.0, 0.655, 0.060, 0.190, 0.210, 0.270],
	[0.0, 0.690, 0.250, 0.205, 0.245, 0.315],
	[0.0, 0.675, 0.370, 0.165, 0.200, 0.200],
	# 前端收圆：给颈根留出埋入深度，颈从圆肩里长出来。
	[0.0, 0.672, 0.410, 0.115, 0.140, 0.140],
]
## 颈根接缝（2026-12-09 重做）：首站缩成**头枢轴上的一小圈**（半径 ≈4cm），
## 枢轴不动 → 颈根永远埋在躯干里，啃草时整段颈从躯干里伸出去而不是脱出躯干。
## 第二站落在躯干前端圆肩的封口面上，椭圆比圆肩的封口环小一圈（约 6%），
## 10 边形的顶点因此恒在 12 边形封口环内侧，接缝处不再露缝。
const WOLF_NECK_AT := Vector3(0.0, 0.670, 0.360)
const WOLF_NECK := [
	[0.0, 0.670, 0.360, 0.040, 0.045, 0.040],
	[0.0, 0.672, 0.410, 0.108, 0.132, 0.132],
	[0.0, 0.680, 0.445, 0.150, 0.160, 0.170],
	[0.0, 0.690, 0.490, 0.150, 0.155, 0.165],
]
const WOLF_HEAD_AT := Vector3(0.0, 0.690, 0.500)
const WOLF_HEAD_ROT := Vector3(0.30, 0.0, 0.0)
## 头骨在眉弓处最高，到吻部**下一级台阶**（止部）：狼和「马脸」的区别就在这一级。
## 首站（后盖）正半径压到 0.120，保证整个后盖埋在颈根里
const WOLF_HEAD := [
	[0.0, 0.000, -0.180, 0.150, 0.120, 0.150],
	[0.0, 0.022, -0.060, 0.190, 0.168, 0.180],
	[0.0, 0.016, 0.040, 0.178, 0.162, 0.172],
	[0.0, -0.016, 0.120, 0.130, 0.108, 0.140],
	[0.0, -0.022, 0.210, 0.092, 0.082, 0.108],
	[0.0, -0.026, 0.262, 0.040, 0.036, 0.046],
]
const WOLF_NOSE := [Vector3(0.0, -0.012, 0.272), Vector3(0.032, 0.026, 0.020)]
## 露齿：上颌一对獠牙，从吻侧探出下唇线（头部坐标系）
const WOLF_FANG_L := [
	[0.050, -0.100, 0.200, 0.015, 0.015, 0.015],
	[0.055, -0.136, 0.210, 0.009, 0.009, 0.009],
	[0.058, -0.166, 0.218, 0.002, 0.002, 0.002],
]
## 耳（小而尖、前倾），以耳根为原点；末梢留 1cm 钝头，针尖会被反壳整片盖黑
const WOLF_EAR_L := [
	[0.000, 0.000, 0.000, 0.036, 0.020, 0.020],
	[0.020, 0.042, 0.010, 0.040, 0.018, 0.018],
	[0.032, 0.082, 0.026, 0.026, 0.015, 0.015],
	[0.038, 0.112, 0.040, 0.014, 0.011, 0.011],
]
## 肩胛尖棱：肩背最高点上的两根后掠尖簇（根空间，挂 _root —— 肩不跟头转）。
## 邪恶型的肩胛必须是**尖棱**，中立型的肩峰是圆弧。
## 2026-12-09 重做：原来根半径 0.030~0.034、露出表面约 8cm、配色直接用脊色
## （V≈0.09），又细又黑，读成插在背上的「黑色碎玻璃」。现在加粗到 0.05、
## 露出表面收到约 5cm、根部再往躯干里埋 2~3cm，配色换成介于脊色与体色之间的
## 毛簇色 —— 读成从背上长出来的一撮毛，而不是外来的黑片。
## 每根 = [根 x, 根 y, 根 z, 尖 x, 尖 y, 尖 z, 根半径]
const WOLF_SHOULDER := [
	[0.0, 0.880, 0.300, 0.0, 0.962, 0.246, 0.052],
	[0.0, 0.855, 0.200, 0.0, 0.940, 0.148, 0.048],
]
## 鬃毛：颈背三根后掠的尖簇（根空间坐标，挂头枢轴 → 跟着头转）
## 2026-12-09：尖簇原来几乎垂直向上（尖比根高 8.5cm、只后掠 5cm），剪影里读成一排竖着的
## 锯齿。现在压低、加大后掠（高 6.5cm、后掠 7.5cm），读成顺着头颈往后倒的毛。
## 每根 = [根 x, 根 y, 根 z, 尖 x, 尖 y, 尖 z, 根半径]
const WOLF_MANE := [
	[0.0, 0.850, 0.380, 0.0, 0.915, 0.305, 0.048],
	[0.0, 0.835, 0.440, 0.0, 0.900, 0.365, 0.044],
	[0.0, 0.825, 0.495, 0.0, 0.888, 0.422, 0.038],
]
## 腿（2026-12-09 优化，剪影反馈「太僵硬」）：
##   * 前腿原来髋 / 膝 / 蹄三点的 z 几乎相同（0.270 / 0.275 / 0.270），是一条垂直的直柱，
##     读成一根尺子。现在整条腿略向前倾（蹄比髋靠前 2.8cm），上粗下细。
##   * 后腿原来前后腿共用一套半径，大腿和前臂一样细，后腿读成两根直杆拼的 Z。
##     后腿单独给一套半径（`r_*_b`），大腿加粗到 0.130，做出犬科的「后臀大腿」。
##     大腿根环会探出腹线以下，所以上段改为封口（见 _build_legs）。
const WOLF_LEG := {
	"hip_f": Vector3(0.145, 0.560, 0.250), "knee_f": Vector3(0.145, 0.300, 0.258),
	"foot_f": Vector3(0.145, 0.060, 0.278),
	"hip_b": Vector3(0.140, 0.470, -0.300), "knee_b": Vector3(0.140, 0.265, -0.385),
	"foot_b": Vector3(0.140, 0.060, -0.290),
	"r_hip": 0.095, "r_mid": 0.070, "r_knee": 0.062, "r_shin": 0.050, "r_ankle": 0.054,
	"r_hip_b": 0.130, "r_mid_b": 0.082, "r_knee_b": 0.058, "r_shin_b": 0.048, "r_ankle_b": 0.052,
	"cap_up_b": true,
	"hoof": Vector3(0.076, 0.0, 0.088),
	"claws": 3,
	"stag": [0.0, 0.0, 0.0, 0.0],
}
const WOLF_TAIL_AT := Vector3(0.0, 0.545, -0.450)
const WOLF_TAIL := [[0.170, 0.060, 0.085, 3, 5], [0.160, 0.085, 0.030, 3, 5]]

# ==================================================================== 构建状态
var _visual: Node3D
var _root: Node3D
var _opt: Dictionary = {}
var _fur: ShaderMaterial
var _flash_mats: Array = []
var _eye_white_mat: StandardMaterial3D
var _eye_pupil_mat: StandardMaterial3D
var _eye_glint_mat: StandardMaterial3D
var _eye_white_col := Color(0.90, 0.87, 0.78)
var _pupil_col := Color(0.07, 0.06, 0.05)
var _joints: Dictionary = {}
var _legs: Array[Node3D] = []
var _leg_phase: Array[float] = []
var _leg_sign: Array[float] = []
var _leg_amp: Array[float] = []
var _knees: Array[Node3D] = []
var _knee_sign: Array[float] = []
var _head: Node3D
var _tails: Array[Node3D] = []
var _ears: Array[Node3D] = []
var _ear_sign: Array[float] = []
var _lids: Array[Node3D] = []
var _lid_sign: Array[float] = []
var _lid_open: Array[float] = []
var _tail_rest := 0.0
var _tail_rest_k := 0.35
var _graze_k := 1.0
var _head_at := Vector3.ZERO
var _tris := 0
## 逐面法线开关（野猪用）：true 时每个三角形自带一份法线、不做顶点平均，
## 渲染出来是一块一块的棱面（参考图那种低模质感），而不是平滑的圆柱。
var _flat := false
## 截面「方度」（超椭圆指数）：2 = 椭圆，>2 = 圆角矩形。
## 野猪参考图的身体下半截是方的（腹线平、腿从平底上直直伸出来），头也是一张宽脸，
## 所以只给野猪开这个开关；鹿和狼保持 2（椭圆），行为与从前逐位一致。
var _sq_top := 2.0
var _sq_bot := 2.0
## 截面朝向锁：非零时所有站都拿它当切线（截面永远垂直于它），不再用站心切线。
## 野猪的头是一根中心线往下走的楔形，用站心切线的话截面会整体前倾 10° 左右，
## 顶线比站表提前 3~5cm，量出来的轮廓和站表对不上；锁成 +Z 后站表就是轮廓。
## 腿 / 尾 / 耳各有各的走向，用的时候必须置回 ZERO。
var _frame_lock := Vector3.ZERO
# 网格累加器
var _v := PackedVector3Array()
var _vc := PackedColorArray()
var _vh := PackedVector3Array()
var _t := PackedInt32Array()

# ==================================================================== 入口
## opt: shader / tint / kind_index / fur_scale / fur_amp / amp_front
## 返回关节与材质交接表；kind 不认识时返回空字典（调用方回退旧路线）。
func build(kind: String, visual: Node3D, opt: Dictionary = {}) -> Dictionary:
	if visual == null or not KIND_INDEX.has(kind):
		return {}
	_opt = opt
	_visual = visual
	# 眼白按物种取色（见 _eye 的说明：此前三只共用一个默认白）
	var ct := _col_table(kind)
	if ct.has("sclera"):
		_eye_white_col = ct["sclera"]
	_make_mats()
	_root = Node3D.new()
	_root.name = "Model"
	_visual.add_child(_root)
	match kind:
		"deer":
			_deer()
		"boar":
			_boar()
		"wolf":
			_wolf()
	return {
		"ok": true,
		"root": _root,
		"joints": _joints,
		"legs": _legs, "leg_phase": _leg_phase, "leg_sign": _leg_sign, "leg_amp": _leg_amp,
		"knees": _knees, "knee_sign": _knee_sign,
		"head": _head,
		"tails": _tails, "tail_rest": _tail_rest, "tail_rest_k": _tail_rest_k,
		"tail_lift_off": _tail_rest,
		"ears": _ears, "ear_sign": _ear_sign,
		"lids": _lids, "lid_sign": _lid_sign, "lid_open": _lid_open,
		"body_mat": _fur, "flash_mats": _flash_mats,
		"eye_white_mat": _eye_white_mat, "eye_pupil_mat": _eye_pupil_mat,
		"eye_glint_mat": _eye_glint_mat,
		"eye_white_col": _eye_white_col, "pupil_col": _pupil_col,
		"outline_k": 1.0, "graze_k": _graze_k,
		"tris": _tris,
	}

# ==================================================================== 材质
func _col_table(kind: String) -> Dictionary:
	match kind:
		"deer":
			return DEER_COL
		"boar":
			return BOAR_COL
		"wolf":
			return WOLF_COL
	return {}

func _make_mats() -> void:
	var sh := load(String(_opt.get("shader", "res://shaders/creature_body.gdshader"))) as Shader
	_fur = ShaderMaterial.new()
	_fur.shader = sh
	_fur.set_shader_parameter("base_tint", _opt.get("tint", Color.WHITE))
	_fur.set_shader_parameter("kind", int(_opt.get("kind_index", 0)))
	_fur.set_shader_parameter("style", 1)
	# 旧花纹整段关闭：颜色分区（浅腹/深脊/吻/蹄爪/角牙）全部烘在顶点色里。
	_fur.set_shader_parameter("pat_mix", 0.0)
	_fur.set_shader_parameter("grot", 0.0)
	# 本模块的绕序叉积朝外（反壳需要），顶点法线存的是朝内值，引擎翻面后朝外；
	# 这里 flip_nrm=1 让 v_nrm 也回到朝外（花纹已关，仅保持语义一致）。
	_fur.set_shader_parameter("flip_nrm", 1.0)
	_fur.set_shader_parameter("fur_scale", float(_opt.get("fur_scale", 5.5)))
	_fur.set_shader_parameter("fur_amp", float(_opt.get("fur_amp", 0.05)))
	_flash_mats.append(_fur)
	_eye_white_mat = _eye_mat(_eye_white_col)
	_eye_pupil_mat = _eye_mat(_pupil_col)
	_eye_glint_mat = _eye_mat(Color(1.0, 1.0, 1.0))

func _eye_mat(col: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = col
	m.vertex_color_use_as_albedo = false
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m

# ==================================================================== 网格累加器
func _begin() -> void:
	_v = PackedVector3Array()
	_vc = PackedColorArray()
	_vh = PackedVector3Array()
	_t = PackedInt32Array()

## hint = 该顶点期望的**外**法线方向（用来自动定向三角形与法线）
func _vert(p: Vector3, c: Color, hint: Vector3) -> int:
	_v.append(p)
	_vc.append(c)
	_vh.append(hint.normalized() if hint.length_squared() > 1e-12 else Vector3.UP)
	return _v.size() - 1

## 三角形定向：让绕序叉积**朝外**。
## 这是 char_outline.gd 非蒙皮反壳的硬前提 —— 壳的斜接外推方向由绕序叉积解出，
## 叉积朝内时壳会往身体里长，描边整圈消失。代价是可视网格在 Godot 约定下属于背面，
## 所以着色器一律 cull_disabled，且顶点法线给**朝内**（引擎会对背面自动翻转）。
func _tri(a: int, b: int, c: int) -> void:
	var fn := (_v[b] - _v[a]).cross(_v[c] - _v[a])
	if fn.length_squared() < 1e-14:
		return
	if fn.dot(_vh[a] + _vh[b] + _vh[c]) > 0.0:
		_t.append(a)
		_t.append(b)
		_t.append(c)
	else:
		_t.append(a)
		_t.append(c)
		_t.append(b)

func _commit(parent: Node3D, nm: String, mat: Material, tb: Vector3, no_outline: bool) -> MeshInstance3D:
	var nv := _v.size()
	var nrm := PackedVector3Array()
	nrm.resize(nv)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var i := 0
	while i + 2 < _t.size():
		var a := _t[i]
		var b := _t[i + 1]
		var c := _t[i + 2]
		var fn := (_v[b] - _v[a]).cross(_v[c] - _v[a])
		if fn.dot(_vh[a] + _vh[b] + _vh[c]) < 0.0:
			fn = -fn
		if _flat:
			# 逐面法线：每个三角形复制三个顶点、法线整面共用一条。
			# 绕序叉积朝外 → 这层网格在 Godot 约定下是背面，引擎会在片元里把 NORMAL 翻转，
			# 所以这里存朝内的法线（与平滑路线一致）。
			if fn.length_squared() > 1e-14:
				var fnn := -fn.normalized()
				for vi: int in [a, b, c]:
					st.set_normal(fnn)
					st.set_color(_vc[vi])
					st.add_vertex(_v[vi])
			i += 3
			continue
		nrm[a] += fn
		nrm[b] += fn
		nrm[c] += fn
		i += 3
	if not _flat:
		for vi in nv:
			var n := nrm[vi]
			var nn := n.normalized() if n.length_squared() > 1e-12 else _vh[vi]
			# 绕序叉积朝外（反壳需要）→ 这层网格在 Godot 约定下是背面，
			# 引擎会在片元里把 NORMAL 翻转，所以这里存朝内的法线。
			st.set_normal(-nn)
			st.set_color(_vc[vi])
			st.add_vertex(_v[vi])
		for ti in _t:
			st.add_index(ti)
	_tris += _t.size() / 3
	var mi := MeshInstance3D.new()
	mi.name = nm
	mi.mesh = st.commit()
	mi.material_override = mat if mat != null else _fur
	parent.add_child(mi)
	mi.set_instance_shader_parameter(&"part", 0.0)
	mi.set_instance_shader_parameter(&"to_body", tb)
	if no_outline:
		mi.set_meta(&"no_outline", true)
	return mi

# ==================================================================== 几何图元
## 每站的局部坐标架：[侧轴, 正轴]
func _frames(cen: Array[Vector3], up: Vector3) -> Array:
	var out: Array = []
	var n := cen.size()
	for i in n:
		var tg: Vector3
		if i == 0:
			tg = cen[1] - cen[0]
		elif i == n - 1:
			tg = cen[n - 1] - cen[n - 2]
		else:
			tg = cen[i + 1] - cen[i - 1]
		if tg.length_squared() < 1e-10:
			tg = Vector3(0, 0, 1)
		tg = tg.normalized()
		# 截面锁只对「走向本来就和锁同向」的部件生效（身体 / 头 / 鼻盘），
		# 耳 / 腿 / 尾各有各的走向，不能被锁成一片薄片。
		if _frame_lock != Vector3.ZERO and tg.dot(_frame_lock.normalized()) > 0.8:
			tg = _frame_lock.normalized()
		var side := up.cross(tg)
		if side.length_squared() < 1e-6:
			side = Vector3(1, 0, 0).cross(tg)
			if side.length_squared() < 1e-6:
				side = Vector3(0, 1, 0).cross(tg)
		side = side.normalized()
		out.append([side, tg.cross(side).normalized()])
	return out

## 超椭圆截面：a = 截面角，w = 半宽，rp / rn = 正 / 负半径。
## 返回 [x, y, nx, ny]：x 沿侧轴、y 沿正轴，(nx, ny) 是未归一化的外法线分量。
## _sq = 2 时退化成椭圆（与旧行为逐位一致）；_sq > 2 时四角外鼓、上下变平。
func _sect(a: float, w: float, rp: float, rn: float) -> Array:
	var ca := cos(a)
	var sa := sin(a)
	var up := sa >= 0.0
	var r := rp if up else rn
	var sq := _sq_top if up else _sq_bot
	var ex := 2.0 / sq
	var en := 2.0 * (sq - 1.0) / sq
	return [
		signf(ca) * pow(absf(ca), ex) * w,
		signf(sa) * pow(absf(sa), ex) * r,
		signf(ca) * pow(absf(ca), en) / maxf(w, 1e-4),
		signf(sa) * pow(absf(sa), en) / maxf(r, 1e-4),
	]

## 站间插值的表面点与外法线（站坐标系）。u = 站下标（可小数），a = 截面角。
func _surf(stations: Array, up: Vector3, u: float, a: float) -> Array:
	var n := stations.size()
	var cen: Array[Vector3] = []
	var hw: Array[float] = []
	var rp: Array[float] = []
	var rn: Array[float] = []
	for i in n:
		var q: Array = stations[i]
		cen.append(Vector3(float(q[0]), float(q[1]), float(q[2])))
		hw.append(float(q[3]))
		rp.append(float(q[4]))
		rn.append(float(q[5]))
	var fr := _frames(cen, up)
	var i0 := clampi(int(floor(u)), 0, maxi(n - 2, 0))
	var f := clampf(u - float(i0), 0.0, 1.0)
	var i1 := mini(i0 + 1, n - 1)
	var c := cen[i0].lerp(cen[i1], f)
	var side: Vector3 = (fr[i0][0] as Vector3).lerp(fr[i1][0], f)
	var upv: Vector3 = (fr[i0][1] as Vector3).lerp(fr[i1][1], f)
	if side.length_squared() < 1e-8:
		side = fr[i0][0]
	if upv.length_squared() < 1e-8:
		upv = fr[i0][1]
	side = side.normalized()
	upv = upv.normalized()
	var w := lerpf(hw[i0], hw[i1], f)
	var r1 := lerpf(rp[i0], rp[i1], f)
	var r0 := lerpf(rn[i0], rn[i1], f)
	var q := _sect(a, w, r1, r0)
	var p := c + side * float(q[0]) + upv * float(q[1])
	var nrm := (side * float(q[2]) + upv * float(q[3])).normalized()
	return [p, nrm]

## 椭圆截面放样：st = 截面站表；origin = 站坐标系里枢轴的位置（会被减掉）
## phase = 截面起始角（弧度）。4 边截面默认是菱形（顶点落在左右上下），
## 左右两个尖角的斜接长度 = sqrt(hw²+rp²)/rp，薄叶片会到 2.5~3.3 倍，
## 反壳在耳朵上被外推 2cm+，整只耳朵糊成一块墨斑（野猪颈顶那道"黑缝"就是它）。
## phase=PI/4 时 4 个顶点落在矩形四角，斜接恒为 1.41，和身体其他部件同档。
func _sweep(parent: Node3D, nm: String, st: Array, sides: int, up: Vector3, origin: Vector3,
		col: Callable, cap_a: bool, cap_b: bool, mat: Material, no_outline: bool, tb: Vector3,
		phase: float = 0.0) -> MeshInstance3D:
	_begin()
	var n := st.size()
	var cen: Array[Vector3] = []
	for i in n:
		var q: Array = st[i]
		cen.append(Vector3(float(q[0]), float(q[1]), float(q[2])) - origin)
	var fr := _frames(cen, up)
	var base: Array[int] = []
	for i in n:
		var q2: Array = st[i]
		var hw := float(q2[3])
		var rp := float(q2[4])
		var rn := float(q2[5])
		var side: Vector3 = fr[i][0]
		var upv: Vector3 = fr[i][1]
		base.append(_v.size())
		for j in sides:
			var a := TAU * float(j) / float(sides) + phase
			var q := _sect(a, hw, rp, rn)
			var p := cen[i] + side * float(q[0]) + upv * float(q[1])
			_vert(p, col.call(float(i), a), p - cen[i])
	for i in n - 1:
		var b0 := base[i]
		var b1 := base[i + 1]
		for j in sides:
			var j2 := (j + 1) % sides
			_tri(b0 + j, b0 + j2, b1 + j)
			_tri(b0 + j2, b1 + j2, b1 + j)
	if cap_a:
		var ci := _vert(cen[0], col.call(0.0, 0.0), cen[0] - cen[1])
		for j in sides:
			_tri(ci, base[0] + j, base[0] + (j + 1) % sides)
	if cap_b:
		var ce := _vert(cen[n - 1], col.call(float(n - 1), 0.0), cen[n - 1] - cen[n - 2])
		for j in sides:
			_tri(ce, base[n - 1] + j, base[n - 1] + (j + 1) % sides)
	return _commit(parent, nm, mat, tb, no_outline)

## 椭球：sides 边 × rings 纬带（两极各一扇）。三角 = 2*sides + (rings-2)*sides*2
func _ball(parent: Node3D, nm: String, c: Vector3, r: Vector3, sides: int, rings: int,
		col: Color, mat: Material, no_outline: bool, tb: Vector3) -> MeshInstance3D:
	_begin()
	var south := _vert(c + Vector3(0.0, -r.y, 0.0), col, Vector3.DOWN)
	var north := _vert(c + Vector3(0.0, r.y, 0.0), col, Vector3.UP)
	var rows: Array[int] = []
	for k in range(1, rings):
		var lat := -PI * 0.5 + PI * float(k) / float(rings)
		var cy := sin(lat)
		var cr := cos(lat)
		rows.append(_v.size())
		for j in sides:
			var a := TAU * float(j) / float(sides)
			var dir := Vector3(cos(a) * cr, cy, sin(a) * cr)
			var p := c + Vector3(dir.x * r.x, dir.y * r.y, dir.z * r.z)
			_vert(p, col, Vector3(dir.x / maxf(r.x, 1e-4), dir.y / maxf(r.y, 1e-4), dir.z / maxf(r.z, 1e-4)))
	for j in sides:
		_tri(south, rows[0] + j, rows[0] + (j + 1) % sides)
	for k in rows.size() - 1:
		for j in sides:
			var j2 := (j + 1) % sides
			_tri(rows[k] + j, rows[k] + j2, rows[k + 1] + j)
			_tri(rows[k] + j2, rows[k + 1] + j2, rows[k + 1] + j)
	var last := rows[rows.size() - 1]
	for j in sides:
		_tri(north, last + j, last + (j + 1) % sides)
	return _commit(parent, nm, mat, tb, no_outline)

## 贴在椭球表面的球冠（瞳孔 / 高光 / 眼睑）
func _cap(parent: Node3D, nm: String, c: Vector3, r: Vector3, dir: Vector3, half: float, k: float,
		sides: int, col: Color, mat: Material, no_outline: bool, tb: Vector3) -> MeshInstance3D:
	_begin()
	var d := dir.normalized()
	var t1 := d.cross(Vector3.UP)
	if t1.length() < 0.01:
		t1 = d.cross(Vector3.RIGHT)
	t1 = t1.normalized()
	var t2 := d.cross(t1).normalized()
	var sh := sin(half)
	var ch := cos(half)
	var cv := _vert(c + Vector3(d.x * r.x, d.y * r.y, d.z * r.z) * k, col, d)
	var ring := _v.size()
	for j in sides:
		var ph := TAU * float(j) / float(sides)
		var u := d * ch + (t1 * cos(ph) + t2 * sin(ph)) * sh
		_vert(c + Vector3(u.x * r.x, u.y * r.y, u.z * r.z) * k, col, u)
	for j in sides:
		_tri(cv, ring + j, ring + (j + 1) % sides)
	return _commit(parent, nm, mat, tb, no_outline)

## 球面环带（眼眶描边用）：只铺 a0..a1 这一圈，不盖住中间的球冠。
## 眼眶必须是「环」而不是「整顶球冠」—— 球冠垫在眼白底下会被眼白整个盖住，
## 环的内缘藏在眼白下面、外缘埋进脸里，中间露出来的那一圈正好当描边。
func _ring(parent: Node3D, nm: String, c: Vector3, r: Vector3, dir: Vector3, a0: float, a1: float,
		k: float, sides: int, col: Color, mat: Material, no_outline: bool, tb: Vector3) -> MeshInstance3D:
	_begin()
	var d := dir.normalized()
	var t1 := d.cross(Vector3.UP)
	if t1.length() < 0.01:
		t1 = d.cross(Vector3.RIGHT)
	t1 = t1.normalized()
	var t2 := d.cross(t1).normalized()
	var i0 := _v.size()
	for a in [a0, a1]:
		var sh := sin(a)
		var ch := cos(a)
		for j in sides:
			var ph := TAU * float(j) / float(sides)
			var u := d * ch + (t1 * cos(ph) + t2 * sin(ph)) * sh
			_vert(c + Vector3(u.x * r.x, u.y * r.y, u.z * r.z) * k, col, u)
	for j in sides:
		var j2 := (j + 1) % sides
		_tri(i0 + j, i0 + sides + j, i0 + sides + j2)
		_tri(i0 + j, i0 + sides + j2, i0 + j2)
	return _commit(parent, nm, mat, tb, no_outline)


## 平面圆片（鼻孔这类贴花）
## 圆盘 / 椭圆盘：r 为水平半径，ry 为竖直半径（默认 = r，即正圆）。
## 鼻孔用竖椭圆（ry > r）—— 猪鼻孔本来就是竖长的，正圆读成「贴了个圆点」。
func _disc(parent: Node3D, nm: String, c: Vector3, r: float, dir: Vector3, sides: int,
		col: Color, mat: Material, no_outline: bool, tb: Vector3, ry: float = -1.0) -> MeshInstance3D:
	_begin()
	var d := dir.normalized()
	var t1 := d.cross(Vector3.UP)
	if t1.length() < 0.01:
		t1 = d.cross(Vector3.RIGHT)
	t1 = t1.normalized()
	var t2 := d.cross(t1).normalized()
	var rv := r if ry <= 0.0 else ry
	var cv := _vert(c, col, d)
	var ring := _v.size()
	for j in sides:
		var ph := TAU * float(j) / float(sides)
		_vert(c + t1 * (cos(ph) * r) + t2 * (sin(ph) * rv), col, d)
	for j in sides:
		_tri(cv, ring + j, ring + (j + 1) % sides)
	return _commit(parent, nm, mat, tb, no_outline)

## 贴在放样体表面的色斑贴片（梅花斑）
func _patch(parent: Node3D, nm: String, st: Array, up: Vector3, u: float, a: float,
		du: float, da: float, off: float, sides: int, col: Color, tb: Vector3) -> MeshInstance3D:
	_begin()
	var s0 := _surf(st, up, u, a)
	var n0: Vector3 = s0[1]
	var cv := _vert((s0[0] as Vector3) + n0 * off, col, n0)
	var ring := _v.size()
	for j in sides:
		var ph := TAU * float(j) / float(sides)
		var s := _surf(st, up, u + du * cos(ph), a + da * sin(ph))
		var sn: Vector3 = s[1]
		_vert((s[0] as Vector3) + sn * off, col, sn)
	for j in sides:
		_tri(cv, ring + j, ring + (j + 1) % sides)
	return _commit(parent, nm, _fur, tb, true)

# ==================================================================== 配色函数
func _col_flat(c: Color) -> Callable:
	return func(_u: float, _a: float) -> Color:
		return c

## 角度分区：脊（sin≥sp）深、腹（sin≤-bl）浅、其余主色。
## 阈值取 0.8 而不是 0.9：12 边的截面只有 sin=±1 与 ±0.866 两个档，
## 0.9 会让深脊/浅腹各只剩一根棱线，色带窄得看不出分区。
func _col_zoned(c_main: Color, c_spine: Color, c_belly: Color, sp: float = 0.8, bl: float = 0.8) -> Callable:
	return func(_u: float, a: float) -> Color:
		var s := sin(a)
		if s >= sp:
			return c_spine
		if s <= -bl:
			return c_belly
		return c_main

## 头部分区：前段（u≥front）换成吻色，顶部偏深
func _col_head(c_main: Color, c_top: Color, c_muzzle: Color, front: float) -> Callable:
	return func(u: float, a: float) -> Color:
		if u >= front:
			return c_muzzle
		if sin(a) >= 0.8:
			return c_top
		return c_main

func _col_leg(c_leg: Color, c_knee: Color) -> Callable:
	return func(u: float, _a: float) -> Color:
		return c_knee if u > 1.5 else c_leg

func _col_tail(c_main: Color, c_tip: Color, tip_from: float) -> Callable:
	return func(u: float, _a: float) -> Color:
		return c_tip if u >= tip_from else c_main

# ==================================================================== 部件
func _pivot(parent: Node3D, nm: String, pos: Vector3) -> Node3D:
	var n := Node3D.new()
	n.name = nm
	n.position = pos
	parent.add_child(n)
	_joints[nm] = n
	return n

## 躯干：尾端封口、**前端也封口**（颈根比胸口窄一圈时，胸口会露出一个黑洞）。
## 12 边：圆桶身要靠边数撑住，8 边会读成棱柱；野猪这种「圆厚」体型用 16 边。
func _body(st: Array, col: Callable, sides: int = 12) -> void:
	_sweep(_root, "Body", st, sides, Vector3.UP, Vector3.ZERO, col, true, true, null, false, Vector3.ZERO)

## 颈 + 头：头枢轴在脖子根，静止姿态烘进子网格（动画直接写 rotation.x/z）
## 颈**两端都封口**：颈根现在缩在躯干里（见 BOAR_NECK / WOLF_NECK 的说明），
## 封口是为了万一某段姿态下颈根探出躯干，也不会从开口看进网格内部。
func _neck_head(neck_at: Vector3, neck: Array, head_at: Vector3, head_rot: Vector3, head: Array,
		col_neck: Callable, col_head: Callable, head_sides: int = 12) -> Node3D:
	var hp := _pivot(_root, "head", neck_at)
	_head = hp
	_sweep(hp, "Neck", neck, 10, Vector3.UP, neck_at, col_neck, true, true, null, false, neck_at)
	var hf := Node3D.new()
	hf.name = "HeadFrame"
	hf.position = head_at - neck_at
	hf.rotation = head_rot
	hp.add_child(hf)
	_head_at = head_at
	_sweep(hf, "Head", head, head_sides, Vector3.UP, Vector3.ZERO, col_head, true, true, null, false, head_at)
	return hf

## 把截面站表沿 X 镜像（左右对称部件用：耳 / 角 / 牙）
func _mirror_x(st: Array) -> Array:
	var out: Array = []
	for q in st:
		out.append([-float(q[0]), float(q[1]), float(q[2]), float(q[3]), float(q[4]), float(q[5])])
	return out

## 眼睛：眼白球冠 + 瞳孔球冠 + 高光球冠 + 眼睑球冠（眼睑挂在独立枢轴上，绕 Z 转）
## 2026-12-09 重做，三件事：
##   * **眼白按物种取色**。此前三只都用同一个默认白 (0.90,0.87,0.78) —— DEER_COL /
##     BOAR_COL / WOLF_COL 里的 sclera 从来没被读过（旧放样路线读，新模块漏了），
##     所以三只的眼睛长得一模一样，全是近白贴片。现在鹿暖浅、野猪灰暗、狼琥珀，
##     正好对上三型的明度阶梯。
##   * **眼白从整颗球改成只留露出头表面的那一顶球冠**。眼球埋进头里 38%，
##     整球有大半埋在头里白占面数（4×sides），球冠只要 sides 个。
##   * 边数提高让轮廓读成圆而不是多边形；瞳孔半角加大并朝外前方；
##     眼睑颜色压暗一档，把眼白框成「眼睛」而不是「贴纸」。
func _eye(hf: Node3D, head: Array, tag: String, s: float, u: float, a_up: float, r: float,
		pdeg: float, pfwd: float, open_a: float, c_lid: Color, sides: int, glint: bool) -> void:
	var ang := a_up if s > 0.0 else PI - a_up
	var spt := _surf(head, Vector3.UP, u, ang)
	var nrm: Vector3 = spt[1]
	var ec: Vector3 = (spt[0] as Vector3) - nrm * (r * EYE_SINK)
	var er := Vector3(r, r, r)
	# 露出角 = acos(EYE_SINK) ≈ 67.7°；取 80° 留余量（头面是弯的，边角会多吃一点）
	_cap(hf, "EyeWhite" + tag, ec, er, nrm, deg_to_rad(80.0), 1.0, sides,
		_eye_white_col, _eye_white_mat, true, _head_at)
	var pdir := Vector3(0.62 * s, -0.08, pfwd).normalized()
	_cap(hf, "EyePupil" + tag, ec, er, pdir, deg_to_rad(pdeg), 1.04, sides, _pupil_col, _eye_pupil_mat, true, _head_at)
	if glint:
		var gdir := (pdir + Vector3(0.0, 0.22, 0.08) * (pdeg / 30.0)).normalized()
		_cap(hf, "EyeGlint" + tag, ec, er, gdir, deg_to_rad(pdeg * 0.37), 1.07, 6,
			Color(1, 1, 1), _eye_glint_mat, true, _head_at)
	var lp := Node3D.new()
	lp.name = "Lid" + tag
	lp.position = ec
	hf.add_child(lp)
	_cap(lp, "LidMesh" + tag, Vector3.ZERO, er, Vector3.UP, LID_HALF, LID_K, sides,
		c_lid, _fur, false, _head_at + ec)
	lp.rotation.z = s * open_a
	_lids.append(lp)
	_lid_sign.append(s)
	_lid_open.append(open_a)

## 耳朵：枢轴在耳根（头部表面内 3cm），零旋转，动画写 rotation.x / rotation.z
## flat = true：叶片**贴着头皮**（薄轴取耳根处的表面法线），用于野猪那种「小而贴」的耳。
##   立起来的耳（鹿 / 狼）叶片下缘背向镜头，描边壳会在下缘画出一条粗墨带；
##   贴头皮的耳把下缘埋进头里，那条墨带就看不见了。
func _ear(hf: Node3D, head: Array, tag: String, s: float, u: float, a_up: float, path: Array, c: Color,
		flat: bool = false, face: Vector3 = Vector3.ZERO) -> void:
	var ang := a_up if s > 0.0 else PI - a_up
	var spt := _surf(head, Vector3.UP, u, ang)
	var nrm: Vector3 = spt[1]
	var base: Vector3 = (spt[0] as Vector3) - nrm * 0.03
	var ep := _pivot(hf, "ear_" + tag.to_lower(), base)
	# 耳朵的宽面取「斜侧面」：up 用 (s,0,1)，让叶片从侧面和正面都能看出宽度，
	# 只用 +Z 时耳朵从侧面看是一条细刺。
	# **up 必须跟着 s 镜像**：左右耳共用 (1,0,1) 时右耳的宽轴会转到「朝下朝前」，
	# 叶片相对左耳转了 90°，3/4 视角下正好侧对镜头，描边壳把整只耳朵糊成墨块
	# （野猪颈顶那道"黑缝"、鹿的远侧黑耳都是它）。
	# **耳根必须封口**：耳根环只要有一截露在头皮外，描边壳的内壁就会从开口里露出来，
	# 渲染成一块黑斑。
	# **截面转 45°**：4 边截面默认是菱形，薄叶片左右两个尖角的斜接长度会到 2.5~3.3 倍，
	# 反壳被外推 2cm+，整只耳朵糊成墨块。转 45° 后顶点落在矩形四角，斜接恒 1.41；
	# hw/rp/rn 乘 √2 保持外廓不变。
	var epath: Array = []
	for q in path:
		epath.append([q[0], q[1], q[2],
			float(q[3]) * 1.41421, float(q[4]) * 1.41421, float(q[5]) * 1.41421])
	var upv: Vector3 = nrm if flat else Vector3(s, 0, 1)
	if face != Vector3.ZERO:
		# 叶片正面朝向 face（野猪的立耳从正面看是两片三角）
		upv = face
	_sweep(ep, "EarMesh" + tag, epath, 4, upv, Vector3.ZERO, _col_flat(c),
		true, true, null, false, _head_at + base, PI * 0.25)
	_ears.append(ep)
	_ear_sign.append(s)

## 角 / 牙 / 獠牙：四棱细棒，不参与描边
## cap_tip：末端封不封口。獠牙尖梢半径只有 2mm，封口那 4 个三角看不出来。
func _rod(hf: Node3D, nm: String, path: Array, c: Color, sides: int = 4, no_outline: bool = true,
		cap_tip: bool = true) -> void:
	_sweep(hf, nm, path, sides, Vector3(0, 0, 1), Vector3.ZERO, _col_flat(c), false, cap_tip, null, no_outline, _head_at)

## 尖簇 / 爪：一根从 base 收尖到 tip 的四棱锥（末端半径 0.003）。base / tip 用**父节点
## 所在坐标系**的坐标，origin 是该坐标系的枢轴位置（与 _sweep 一致，会被减掉）。
## 邪恶型的「尖角」语言全靠它：鬃毛簇、爪。
## mid_k：中段半径倍率。0.45 是针状（爪），0.62 更接近一撮毛（鬃毛 / 肩胛）。
## cap_tip：末端封不封口。尖梢半径只有 3mm，封口那 4 个三角看不出来，
##   默认不封 —— 狼身上 17 根尖簇（12 爪 + 2 肩胛 + 3 鬃毛）省下 68 个三角。
func _spike(parent: Node3D, nm: String, base: Vector3, tip: Vector3, r: float, c: Color,
		origin: Vector3, tb: Vector3, no_outline: bool = false,
		mid_k: float = 0.45, cap_tip: bool = false) -> void:
	var st := [
		[base.x, base.y, base.z, r, r, r],
		[lerpf(base.x, tip.x, 0.55), lerpf(base.y, tip.y, 0.55), lerpf(base.z, tip.z, 0.55),
			r * mid_k, r * mid_k, r * mid_k],
		[tip.x, tip.y, tip.z, 0.003, 0.003, 0.003],
	]
	# up 不能与尖簇方向平行（否则侧轴退化），取与方向夹角更大的那个轴
	var d := (tip - base).normalized()
	var up := Vector3.UP if absf(d.dot(Vector3.UP)) < 0.85 else Vector3.RIGHT
	_sweep(parent, nm, st, 4, up, origin, _col_flat(c), false, cap_tip, null, no_outline, tb)

## 四条腿：髋枢轴 + 膝枢轴（挂在上段里），蹄/爪从膝枢轴落地到 y=0
func _build_legs(L: Dictionary, c_leg: Color, c_hoof: Color, c_knee: Color, c_claw: Color = Color(0.06, 0.06, 0.066)) -> void:
	var stag: Array = L["stag"]
	var hoof: Vector3 = L["hoof"]
	# 腿的边数：默认 6；粗腿（野猪）用 8，6 边会读成棱柱
	var sides := int(L.get("sides", 6))
	# 左右方向的压扁系数：野猪的腿从正面看比侧面窄一圈（0.145 对 0.17）
	var kx := float(L.get("k_x", 1.0))
	# 小腿顶端（埋在膝关节里那一截）相对膝盖的粗细：默认收一点，野猪要一整根柱子所以收到 0.92
	var kk := float(L.get("k_knee", 0.85))
	for quad in [[1.0, 1.0], [-1.0, 1.0], [1.0, -1.0], [-1.0, -1.0]]:
		var sx: float = quad[0]
		var sz: float = quad[1]
		var left := sx > 0.0
		var front := sz > 0.0
		var nm := "leg_%s%s" % ["f" if front else "b", "l" if left else "r"]
		var mirror := Vector3(sx, 1.0, 1.0)
		var hip: Vector3 = (L["hip_f"] if front else L["hip_b"]) * mirror
		var knee: Vector3 = (L["knee_f"] if front else L["knee_b"]) * mirror
		var foot: Vector3 = (L["foot_f"] if front else L["foot_b"]) * mirror
		# 后腿可以用单独一套半径（`r_*_b`），缺省时回落到前腿那套
		var rt := float(L["r_hip"] if front else L.get("r_hip_b", L["r_hip"]))
		var rm := float(L["r_mid"] if front else L.get("r_mid_b", L["r_mid"]))
		var rk := float(L["r_knee"] if front else L.get("r_knee_b", L["r_knee"]))
		var rs := float(L["r_shin"] if front else L.get("r_shin_b", L["r_shin"]))
		var ra := float(L["r_ankle"] if front else L.get("r_ankle_b", L["r_ankle"]))
		var dz := float(stag[(0 if front else 2) + (0 if left else 1)])
		hip.z += dz
		knee.z += dz
		foot.z += dz
		var j := _pivot(_root, nm, hip)
		var up_path := [
			[hip.x, hip.y + 0.055, hip.z, rt * 0.80 * kx, rt * 0.80, rt * 0.85],
			[lerpf(hip.x, knee.x, 0.50), lerpf(hip.y, knee.y, 0.50), lerpf(hip.z, knee.z, 0.50), rm * kx, rm, rm],
			[knee.x, knee.y, knee.z, rk * kx, rk, rk],
		]
		# 上段封口只给后腿（`cap_up_b`）：狼的后腿大腿加粗后根环会探出腹线以下，
		# 开口会从腹下看进腿里；前腿与鹿 / 野猪的腿根环都埋在躯干里，封口是白占面数。
		var cap_up := (not front) and bool(L.get("cap_up_b", false))
		_sweep(j, nm + "_up", up_path, sides, Vector3(0, 0, 1), hip, _col_leg(c_leg, c_knee),
			cap_up, false, null, false, hip)
		var kn := _pivot(j, nm + "_knee", knee - hip)
		var dn_path := [
			[knee.x, knee.y + 0.025, knee.z, rk * kk * kx, rk * kk, rk * kk],
			[lerpf(knee.x, foot.x, 0.35), lerpf(knee.y, foot.y, 0.35), lerpf(knee.z, foot.z, 0.35), rs * kx, rs, rs],
			[foot.x, foot.y, foot.z, ra * kx, ra, ra],
		]
		_sweep(kn, nm + "_dn", dn_path, sides, Vector3(0, 0, 1), knee, _col_flat(c_leg),
			false, false, null, false, knee)
		var hf_path := [
			[foot.x, foot.y + 0.020, foot.z, hoof.x * 0.70, hoof.z * 0.70, hoof.z * 0.70],
			[foot.x, 0.0, foot.z + 0.008, hoof.x, hoof.z, hoof.z],
		]
		_sweep(kn, nm + "_hoof", hf_path, sides, Vector3(0, 0, 1), knee, _col_flat(c_hoof),
			false, true, null, false, knee)
		# 分趾蹄（野猪）：蹄前端并排两个小趾，读成两瓣蹄
		if bool(L.get("toes", false)):
			for ts in [-1.0, 1.0]:
				var tc := Vector3(foot.x + ts * hoof.x * 0.42, 0.030, foot.z + hoof.z * 0.52)
				_ball(kn, "%s_toe%d" % [nm, 0 if ts < 0.0 else 1], tc - knee,
					Vector3(hoof.x * 0.46, 0.034, hoof.z * 0.52), 8, 4, c_hoof, null, false, knee)
		# 爪（邪恶型专用）：蹄/爪前端一排小尖锥，落在地上而不是踮脚
		var ncl := int(L.get("claws", 0))
		for ci in ncl:
			var t := 0.0 if ncl == 1 else (float(ci) / float(ncl - 1) - 0.5) * 2.0
			var cb := Vector3(foot.x + t * hoof.x * 0.55, 0.032, foot.z + hoof.z * 0.62)
			var ct := Vector3(foot.x + t * hoof.x * 0.72, 0.004, foot.z + hoof.z * 1.28)
			_spike(kn, "%s_claw%d" % [nm, ci], cb, ct, 0.015, c_claw, knee, knee, true)
		_legs.append(j)
		_leg_phase.append(0.0 if front == left else PI)
		_leg_sign.append(signf(sx))
		_leg_amp.append(float(_opt.get("amp_front", 0.78)) if front else 1.0)
		_knees.append(kn)
		_knee_sign.append(1.0 if front else -1.0)

## 尾巴：枢轴链，每段几何从枢轴向 -Z 延伸；静止下垂由动画按 tail_rest 写入。
## col0 可选：根段单独用一套配色（多段尾只在末段上白梢，根段保持主色）
func _tail(at: Vector3, segs: Array, rest: float, rest_k: float, col: Callable, col0: Callable = Callable()) -> void:
	_tail_rest = rest
	_tail_rest_k = rest_k
	var parent := _root
	var pos := at
	for i in segs.size():
		var sg: Array = segs[i]
		var ln := float(sg[0])
		var r0 := float(sg[1])
		var r1 := float(sg[2])
		var nst := int(sg[3])
		var sides := int(sg[4])
		var tp := _pivot(parent, "tail_%d" % i, pos)
		var path: Array = []
		if nst >= 3:
			path = [
				[0.0, 0.0, 0.020, r0 * 0.85, r0 * 0.85, r0 * 0.85],
				[0.0, 0.0, -ln * 0.50, lerpf(r0, r1, 0.5), lerpf(r0, r1, 0.5), lerpf(r0, r1, 0.5)],
				[0.0, 0.0, -ln, r1, r1, r1],
			]
		else:
			path = [
				[0.0, 0.0, 0.020, r0, r0, r0],
				[0.0, 0.0, -ln, r1, r1, r1],
			]
		var cc: Callable = col0 if (i == 0 and col0.is_valid()) else col
		_sweep(tp, "TailMesh%d" % i, path, sides, Vector3.UP, Vector3.ZERO, cc,
			false, true, null, false, at)
		_tails.append(tp)
		parent = tp
		pos = Vector3(0.0, 0.0, -ln)

# ==================================================================== 鹿
func _deer() -> void:
	var C: Dictionary = DEER_COL
	_body(DEER_BODY, _col_zoned(C["body"], C["spine"], C["belly"]))
	var si := 0
	for sp in DEER_SPOTS:
		# 每枚斑点左右各贴一份（截面角镜像），保持全身对称
		for a in [float(sp[1]), PI - float(sp[1])]:
			_patch(_root, "Spot%d" % si, DEER_BODY, Vector3.UP, float(sp[0]), a,
				float(sp[2]), float(sp[3]), 0.005, 4, C["spot"], Vector3.ZERO)
			si += 1
	var hf := _neck_head(DEER_NECK_AT, DEER_NECK, DEER_HEAD_AT, DEER_HEAD_ROT, DEER_HEAD,
		_col_zoned(C["body"], C["spine"], C["belly"]),
		_col_head(C["body"], C["spine"], C["muzzle"], 3.4))
	_ball(hf, "Nose", DEER_NOSE[0], DEER_NOSE[1], 6, 3, C["nose"], null, false, _head_at)
	# 大而圆的两只眼：靠侧（a_up 小）靠后（u 小）、瞳孔小、眼睑全睁 —— 友善型的「无害」信号
	_eye(hf, DEER_HEAD, "L", 1.0, 0.95, 0.32, 0.050, 24.0, 0.42, 0.85, C["lid"], 14, true)
	_eye(hf, DEER_HEAD, "R", -1.0, 0.95, 0.32, 0.050, 24.0, 0.42, 0.85, C["lid"], 14, true)
	# 耳大而圆软（叶形 + 收圆末端）
	_ear(hf, DEER_HEAD, "L", 1.0, 0.35, 1.05, DEER_EAR_L, C["ear"])
	_ear(hf, DEER_HEAD, "R", -1.0, 0.35, 1.05, _mirror_x(DEER_EAR_L), C["ear"])
	# 角缩成桩：一对圆头短桩，不分叉
	_rod(hf, "AntlerL", DEER_ANTLER_L, C["bone"], 6, true)
	_rod(hf, "AntlerR", _mirror_x(DEER_ANTLER_L), C["bone"], 6, true)
	_build_legs(DEER_LEG, C["leg"], C["hoof"], C["knee"])
	_tail(DEER_TAIL_AT, DEER_TAIL, -0.35, 0.35, _col_flat(C["tail"]))
	# 头抬到背线以上之后，啃草要压得比第二版更多：1.17 rad ≈ 67°，仍在 80° 折颈线以内
	_graze_k = 2.6

# ==================================================================== 野猪
## 沿放样体表面铺一条带子：samples = [[u, a], ...] 是路径中线，w 是带宽（米），
## off 是沿**真实法线**（对 u / 角度差分）抬起的高度。每个采样点沿「路径切向 × 法线」向两侧展开，
## 两头按 sin 收尖。用在嘴线这种要贴着弧面走的东西上 —— 平面圆片在楔形头上会悬在前面。
func _ribbon(parent: Node3D, nm: String, st: Array, samples: Array, w: float, off: float, col: Color) -> void:
	_begin()
	var n := samples.size()
	var rows: Array = []
	for i in n:
		var u := float(samples[i][0])
		var a := float(samples[i][1])
		var p: Vector3 = _surf(st, Vector3.UP, u, a)[0]
		var pu: Vector3 = _surf(st, Vector3.UP, u + 0.05, a)[0]
		var pa: Vector3 = _surf(st, Vector3.UP, u, a + 0.05)[0]
		var nrm := (pa - p).cross(pu - p).normalized()
		var i0 := maxi(i - 1, 0)
		var i1 := mini(i + 1, n - 1)
		var q0: Vector3 = _surf(st, Vector3.UP, float(samples[i0][0]), float(samples[i0][1]))[0]
		var q1: Vector3 = _surf(st, Vector3.UP, float(samples[i1][0]), float(samples[i1][1]))[0]
		var sd := nrm.cross(q1 - q0).normalized()
		var ww := w * 0.5 * (0.30 + 0.70 * sin(PI * float(i) / float(n - 1)))
		rows.append([_vert(p - sd * ww + nrm * off, col, nrm), _vert(p + sd * ww + nrm * off, col, nrm)])
	for i in n - 1:
		var r0: Array = rows[i]
		var r1: Array = rows[i + 1]
		_tri(r0[0], r0[1], r1[1])
		_tri(r0[0], r1[1], r1[0])
	_commit(parent, nm, null, _head_at, true)


## 把「小球上的方向 d」换算成大球上**横向偏移相同**的方向。
## 眼睛嵌进头里之后球半径变大，同样的角度在大球上会偏出去老远（瞳孔直接飞出眼睛）。
func _dir_keep_offset(n: Vector3, d: Vector3, k: float) -> Vector3:
	var lat := d - n * d.dot(n)
	return (n + lat * k).normalized()


## 嘴线（头部表面上的路径，[u, a]）：从左颊沿吻侧中线往前，到吻端下面绕成一道弧，再回到右颊。
## u=6 是吻根（z 0.324），u=9.85 贴着吻端封口；a 是截面角（0 = 侧面，-π/2 = 正下）。
const BOAR_MOUTH := [
	[6.00, 0.02], [6.60, 0.05], [7.30, 0.06], [8.00, 0.02], [8.70, -0.10], [9.30, -0.28],
	[9.65, -0.50], [9.80, -0.78], [9.85, -1.05], [9.85, -1.31], [9.85, -1.5708],
	[9.85, -1.832], [9.85, -2.09], [9.80, -2.36], [9.65, -2.64], [9.30, -2.86],
	[8.70, -3.04], [8.00, -3.16], [7.30, -3.20], [6.60, -3.19], [6.00, -3.16],
]


## 把「眼睛切平面上的点 q」投到头部表面上，返回 [表面点, 外法线]。
## 只在截面锁成 +Z（野猪的头）时准确：站下标按 z 线性插值，截面角按超椭圆反解。
func _head_project(head: Array, q: Vector3) -> Array:
	var n := head.size()
	var u := 0.0
	for i in n - 1:
		var z0 := float(head[i][2])
		var z1 := float(head[i + 1][2])
		if q.z <= z1:
			u = float(i) + clampf((q.z - z0) / maxf(z1 - z0, 1e-6), 0.0, 1.0)
			break
		u = float(n - 1)
	var i0 := clampi(int(floor(u)), 0, n - 2)
	var f := u - float(i0)
	var cy := lerpf(float(head[i0][1]), float(head[i0 + 1][1]), f)
	var hw := lerpf(float(head[i0][3]), float(head[i0 + 1][3]), f)
	var rp := lerpf(float(head[i0][4]), float(head[i0 + 1][4]), f)
	var rn := lerpf(float(head[i0][5]), float(head[i0 + 1][5]), f)
	var dy := q.y - cy
	var r := rp if dy >= 0.0 else rn
	var ex := (_sq_top if dy >= 0.0 else _sq_bot) * 0.5
	var a := atan2(signf(dy) * pow(absf(dy) / maxf(r, 1e-4), ex),
		signf(q.x) * pow(absf(q.x) / maxf(hw, 1e-4), ex))
	return _surf(head, Vector3.UP, u, a)


## 参考图的眼睛：很小 —— 深色眼眶 + 一圈眼白 + 黑瞳孔 + 一点高光，四层球冠叠在一颗浅穹顶上。
## r 是**眼眶外缘**的半径：眼白占 0.66r、瞳孔 0.40r（参考图量出来就是白环套黑点）。
## 眼球球半径取 r 的 2.9 倍、球心埋在脸下，只从脸面鼓出 4mm 的浅穹顶（眼睛是嵌在头里的）。
func _boar_eye(hf: Node3D, head: Array, tag: String, s: float, u: float, a_up: float, r: float, C: Dictionary) -> void:
	var ang := a_up if s > 0.0 else PI - a_up
	# 眼球轴线取**真实表面法线**（对 u / 角度做差分）：_surf 给的法线只算截面椭圆、
	# 不含楔形头往前收窄的倾斜。
	var p0: Vector3 = _surf(head, Vector3.UP, u, ang)[0]
	var pu: Vector3 = _surf(head, Vector3.UP, u + 0.15, ang)[0]
	var pa: Vector3 = _surf(head, Vector3.UP, u, ang + 0.15)[0]
	var nrm := (pa - p0).cross(pu - p0).normalized()
	# 眼眶环带是球面上的一条带子，只有「球面高出脸面」的那一截露得出来。
	# 眼球轴线必须贴着真实法线：轴线往前掰一点，球心就跟着往前挪，
	# 前侧那一截环带会整圈翘出脸面（渲染出来就是一大块黑眼罩）。
	# 现在的头是方脸，真实法线本身就朝前 38°，所以只留 2° 的余量。
	var axis := (nrm + Vector3(0.0, 0.0, 0.035)).normalized()
	var re := r * 2.9
	var a_cut := asin(r / re)
	# 球心要**再往脸里埋 4mm**：这样球面在脸面的切平面上刚好在半径 r 处收口，
	# 眼眶外缘就是 r（脸面是凸的，埋浅一点环带会一路翘到 0.06 之外，变成一块黑眼罩）。
	var ec: Vector3 = p0 - axis * (re * cos(a_cut) + 0.004)
	var er := Vector3(re, re, re)
	var k := r / re
	var a_scl := asin(0.66 * r / re)
	# 眼眶环带：内缘接眼白球冠的边（在眼球球面上），外缘**贴在脸面上**（按头部表面取点）。
	# 不能整条都铺在眼球球面上：脸面在眼睛上方（头的圆角处）弯得比眼球快，
	# 球面环带的外缘会从那一侧翘出来，渲染成一大块黑眼罩。
	_begin()
	var t1 := axis.cross(Vector3.UP).normalized()
	var t2 := axis.cross(t1).normalized()
	var rin := _v.size()
	for j in 16:
		var ph := TAU * float(j) / 16.0
		var ud := axis * cos(a_scl) + (t1 * cos(ph) + t2 * sin(ph)) * sin(a_scl)
		_vert(ec + ud * (re * 1.004), C["lid"], ud)
	var rout := _v.size()
	for j in 16:
		var ph := TAU * float(j) / 16.0
		var pr := _head_project(head, p0 + (t1 * cos(ph) + t2 * sin(ph)) * r)
		var sp: Vector3 = pr[0]
		var sn: Vector3 = pr[1]
		# 往下埋 3mm：12 边的截面是折线，脸面在棱线之间比光滑面低，埋一点环带外缘才不会悬空
		_vert(sp - sn * 0.003, C["lid"], sn)
	for j in 16:
		var j2 := (j + 1) % 16
		_tri(rin + j, rout + j, rout + j2)
		_tri(rin + j, rout + j2, rin + j2)
	_commit(hf, "EyeRim" + tag, _fur, _head_at, true)
	_cap(hf, "EyeWhite" + tag, ec, er, axis, a_scl, 1.0, 16, C["sclera"], _eye_white_mat, true, _head_at)
	var pdir := _dir_keep_offset(axis, (axis + Vector3(0.0, 0.0, 0.10)).normalized(), k)
	_cap(hf, "EyePupil" + tag, ec, er, pdir, asin(0.40 * r / re), 1.02, 12, _pupil_col, _eye_pupil_mat, true, _head_at)
	var gdir := _dir_keep_offset(axis, (axis + Vector3(-0.18, 0.20, 0.14)).normalized(), k)
	_cap(hf, "EyeGlint" + tag, ec, er, gdir, asin(0.11 * r / re), 1.04, 8, Color(1, 1, 1), _eye_glint_mat, true, _head_at)
	# 眼睑（眨眼协议）：睁眼时整顶埋进头里，眨眼时由 creature.gd 转到 LID_SHUT 把眼盖住。
	var lp := Node3D.new()
	lp.name = "Lid" + tag
	lp.position = ec
	hf.add_child(lp)
	_cap(lp, "LidMesh" + tag, Vector3.ZERO, er, Vector3.UP, deg_to_rad(60.0), LID_K, 12,
		C["lid"], _fur, false, _head_at + ec)
	lp.rotation.z = s * 1.854
	_lids.append(lp)
	_lid_sign.append(s)
	_lid_open.append(1.854)


func _boar() -> void:
	var C: Dictionary = BOAR_COL
	# 参考图是棱面低模：关掉毛噪 / 暗部排线 / 去饱和 / 脏色（只动野猪，不影响鹿和狼），
	# 并整只改用**逐面法线**，渲染成一块一块的棱面。
	_flat = true
	_fur.set_shader_parameter("base_tint", Color.WHITE)
	_fur.set_shader_parameter("fur_amp", 0.0)
	_fur.set_shader_parameter("hatch_amt", 0.0)
	_fur.set_shader_parameter("desat", 0.0)
	_fur.set_shader_parameter("dirt", Vector3(1.0, 1.0, 1.0))
	# 瞳孔比通用值再黑一档（参考图是纯黑点）
	_pupil_col = Color(0.012, 0.009, 0.008)
	_eye_pupil_mat = _eye_mat(_pupil_col)
	# 截面方度：身体上半是椭圆（参考图背视图的上背轮廓就是椭圆），
	# 下半截是方的（平腹，腿从平底上直直伸出来）；头是一张宽脸；截面锁成 +Z，站表就是轮廓
	_sq_top = 2.0
	_sq_bot = 4.5
	_frame_lock = Vector3(0, 0, 1)
	_body(BOAR_BODY, _col_zoned(C["body"], C["spine"], C["belly"]), 12)
	var hf := _neck_head(BOAR_NECK_AT, BOAR_NECK, BOAR_HEAD_AT, BOAR_HEAD_ROT, BOAR_HEAD,
		_col_zoned(C["body"], C["spine"], C["belly"]),
		_col_zoned(C["head"], C["spine"], C["belly"]), 12)
	_sq_top = 3.0
	_sq_bot = 2.6
	# 鼻盘（前端封口）+ 两个竖长鼻孔（参考图：鼻孔在 ±0.045，竖椭圆 0.029 × 0.036）
	_sweep(hf, "NoseDisc", BOAR_NOSE, 12, Vector3.UP, Vector3.ZERO, _col_flat(C["nose"]),
		false, true, null, false, _head_at)
	_disc(hf, "NostrilL", Vector3(0.045, -0.060, 0.474), 0.015, Vector3(0, 0, 1), 10,
		C["nostril"], null, true, _head_at, 0.020)
	_disc(hf, "NostrilR", Vector3(-0.045, -0.060, 0.474), 0.015, Vector3(0, 0, 1), 10,
		C["nostril"], null, true, _head_at, 0.020)
	# 嘴线：沿吻侧中线、绕到吻端下面的一道弧
	_ribbon(hf, "Mouth", BOAR_HEAD, BOAR_MOUTH, 0.012, 0.005, C["mouth"])
	# 眼（左右对称）：参考图量出来眼心在 z≈0.615 / y≈0.574 / x≈±0.19 —— 就在额鼻台阶后面那一站
	for s in [1.0, -1.0]:
		var tag := "L" if s > 0.0 else "R"
		_boar_eye(hf, BOAR_HEAD, tag, s, 4.0, 0.25, 0.045, C)
	# 耳：宽面取斜侧面（不传 face），正面和侧面都看得出宽度
	_ear(hf, BOAR_HEAD, "L", 1.0, 2.2, 0.71, BOAR_EAR_L, C["ear"])
	_ear(hf, BOAR_HEAD, "R", -1.0, 2.2, 0.71, _mirror_x(BOAR_EAR_L), C["ear"])
	_sq_top = 2.0
	_sq_bot = 2.0
	_frame_lock = Vector3.ZERO
	_build_legs(BOAR_LEG, C["leg"], C["hoof"], C["knee"])
	# 尾巴垂在臀后：根段静止角 -1.20 rad（朝下略靠后），末段毛簇再顺着垂 0.40 rad
	_tail(BOAR_TAIL_AT, BOAR_TAIL, -1.20, 0.33, _col_flat(C["tail_tuft"]), _col_flat(C["tail"]))
	_graze_k = 1.4

# ==================================================================== 狼
func _wolf() -> void:
	var C: Dictionary = WOLF_COL
	_body(WOLF_BODY, _col_zoned(C["body"], C["spine"], C["belly"]))
	# 肩胛尖棱：肩背最高点上的两根后掠尖簇（中立型的肩峰是圆弧，邪恶型必须是尖棱）
	var si := 0
	for m in WOLF_SHOULDER:
		_spike(_root, "Shoulder%d" % si, Vector3(float(m[0]), float(m[1]), float(m[2])),
			Vector3(float(m[3]), float(m[4]), float(m[5])), float(m[6]), C["tuft"],
			Vector3.ZERO, Vector3.ZERO, false, 0.62)
		si += 1
	var hf := _neck_head(WOLF_NECK_AT, WOLF_NECK, WOLF_HEAD_AT, WOLF_HEAD_ROT, WOLF_HEAD,
		_col_zoned(C["body"], C["spine"], C["belly"]),
		_col_head(C["body"], C["spine"], C["muzzle"], 3.0))
	# 鬃毛：颈背三根后掠尖簇，挂在头枢轴上跟着头转
	var mi := 0
	for m in WOLF_MANE:
		_spike(_head, "Mane%d" % mi, Vector3(float(m[0]), float(m[1]), float(m[2])),
			Vector3(float(m[3]), float(m[4]), float(m[5])), float(m[6]), C["tuft"],
			WOLF_NECK_AT, WOLF_NECK_AT, false, 0.62)
		mi += 1
	_ball(hf, "Nose", WOLF_NOSE[0], WOLF_NOSE[1], 6, 3, C["nose"], null, false, _head_at)
	# 露齿：上颌一对獠牙探出下唇线（耳尖 / 吻端之外的第三处尖）
	_rod(hf, "FangL", WOLF_FANG_L, C["bone"], 4, true, false)
	_rod(hf, "FangR", _mirror_x(WOLF_FANG_L), C["bone"], 4, true, false)
	# 小而窄的眼、靠前；不给高光（呆相信号），眼白就是那处亮色点。
	_eye(hf, WOLF_HEAD, "L", 1.0, 1.85, 0.42, 0.024, 22.0, 0.85, 0.20, C["lid"], 10, false)
	_eye(hf, WOLF_HEAD, "R", -1.0, 1.85, 0.42, 0.024, 22.0, 0.85, 0.20, C["lid"], 10, false)
	# 耳小而尖、前倾
	_ear(hf, WOLF_HEAD, "L", 1.0, 0.45, 1.00, WOLF_EAR_L, C["ear"])
	_ear(hf, WOLF_HEAD, "R", -1.0, 0.45, 1.00, _mirror_x(WOLF_EAR_L), C["ear"])
	_build_legs(WOLF_LEG, C["leg"], C["hoof"], C["knee"], C["claw"])
	# 只有末段上浅梢：根段保持主色，否则两段交界处会多出一圈亮环
	# rest_k 0.30 → 0.55：两段的静止角差从 0.30 rad 拉到 0.55 rad，
	# 尾巴从「一根直棍」变成带弧的下垂（剪影反馈「太僵硬」）。
	_tail(WOLF_TAIL_AT, WOLF_TAIL, -1.00, 0.55, _col_tail(C["tail"], C["tail_tip"], 2.0),
		_col_flat(C["tail"]))
	_graze_k = 1.3
