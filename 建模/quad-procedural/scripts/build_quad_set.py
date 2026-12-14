"""简约块面风格 · 全资产集生成器（v3）。

约束（对齐参考视频的画法）：
  * 纯四边形：from_pydata 只喂 4 顶点环，无三角化、无 Subdivision、无 Boolean
  * 逐面顶点色：per-loop FLOAT_COLOR，domain=CORNER，一面一色
  * 全平直着色：use_smooth=False，不碰 Auto Smooth
  * 零贴图 / 零 UV / 零法线贴图

用法：
  blender.exe --background --factory-startup --python build_quad_set.py -- --export <dir> [--only tree_a]

风格规则（写进 quad-style-spec.md）：
  1. 一个结构面 = 一个色块，界面上不画缝、不描边
  2. 明度只分 3 档（背光 0.58 / 正面 1.00 / 受光 1.24），不逐面随机抖动
     —— 数值以本文件的三档明度常量 `D, F, L` 为准，别处引用一律核对它
  3. 剪影优先：远看 20 m 能认出类别
  4. 三角预算（唯一真相源：docs/建模管线-2026-11-07/01-风格与几何契约.md §6）：
     树 ≤2000、建筑 ≤2200、石/遗迹 ≤400、地被 ≤320、单件道具 ≤180、
     采集 ≤520、火 ≤420、动物 ≤520
  5. 建模坐标 Q.QB 以 y 为高度、原点在脚底中心（y=0 是地面），导出时自动转 Z-up
  6. 新色一律 Q.hexc("#RRGGBB") 且先做去饱和，保持与既有色板同族

v18 新增 9 件（2026-11-06）：tree_snowpine / tree_cypress / shrub_conifer /
fern_tall / grass_dry / mushroom_cluster / cliff_slab / scree_pile / snow_patch
—— 全部沿用上面的四分面 + 逐面顶点色 + 三档明度约束，不引入三角面/布尔/细分。
"""
import sys, os, math, random
import bpy
from mathutils import Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import quad_lib as Q

ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []


def arg(name, default=None):
    if name in ARGS:
        i = ARGS.index(name)
        if i + 1 < len(ARGS):
            return ARGS[i + 1]
    return default


EXPORT_DIR = arg("--export", r"D:\游戏\建模\godot\assets\quad")
# 2026-12-14：可选逐件预览。给了 --preview 就在每件建完后紧跟着渲一张
# （同一 Blender 进程里渲染，省一次启动；其余对象临时 hide_render 掉）。
PREVIEW_DIR = arg("--preview", "")
ONLY = arg("--only", "")
# 支持逗号列表（--only arch,hut_cottage,shed）：一次 Blender 进程重建一组，
# 比逐个 --only 起 6 次启动省一半时间（每次启动都要重新编译着色器节点）。
ONLY_KEYS = [k.strip() for k in ONLY.split(",") if k.strip()]
os.makedirs(EXPORT_DIR, exist_ok=True)

# ══════════════════════════════════════════════════════════════════
# 色板（46 色 / 20 组阶梯，全部先去饱和再分档）
#   木 3 · 冷石 3 · 暖石 3 · 苔痕 2 · 屋顶 2 · 灰泥 1 · 叶 3 · 土草 2 · 光 1
#   布 1 · 浆果 1 · 兽毛 4 · 遗迹石灰 3 · 雪 2 · 水+泡沫 4 · 菌盖 1 · 枯草 3
#   樱花 3 · 桦皮 1 · 池杉 3
# ══════════════════════════════════════════════════════════════════
C_BARK_D = Q.hexc("#33291F")
C_BARK = Q.hexc("#57422F")
C_BARK_L = Q.hexc("#8A6B4A")
C_STONE_D = Q.hexc("#4E4E5C")
C_STONE = Q.hexc("#767585")
C_STONE_L = Q.hexc("#A3A1AE")
# v9j：石族暖色（等线性相对亮度替换，只搬色相 240->34，明暗阶梯一分不改）。
# 单独起一族而不是直接改 C_STONE_*：C_STONE_L 还被 build_totem 拿去画神像的
# 两只眼睛（:883/:884）和两条手臂（:890），那是"石色"以外的人脸识别点，
# 一起暖化会让眼睛变成木头色、整张脸读成空白。
C_STONE_W_D = Q.hexc("#564E43")   # <- #4E4E5C  lum 0.078412 -> 0.078325 (-0.11%)
C_STONE_W = Q.hexc("#887358")     # <- #767585  lum 0.182676 -> 0.182003 (-0.37%)
C_STONE_W_L = Q.hexc("#B79F7F")   # <- #A3A1AE  lum 0.363323 -> 0.363959 (+0.18%)
# v19：石面苔痕（灰绿，低饱和）。只在顶面/背阴面点一两片，
# 用来把「一堆方块」读成「长了东西的石头」——不用改石材本身明度。
# 第一版 #7C8464 在实机补光下偏鲜绿、读成「贴了一张绿纸」，这里再压灰一档。
C_LICHEN = Q.hexc("#767C61")
C_LICHEN_D = Q.hexc("#5A6049")
# 屋面（2026-11-07 A-01 改暖）：原 #4B5566/#333A48 色相 218°，是建筑上唯一的冷相、
# 也是面积最大的色块，100 m 外先看到一片蓝屋顶。现改为暖土族：
#   主坡 #75634C 色相 34°、饱和 0.21、sRGB 亮度 0.40；地面土色 C_SOIL 亮度 0.33
#   → 屋面比土色亮 +20%（脊/檐 #4F4536 亮度 0.27，比土色暗 -17%），三个值夹着土色，
#   远看屋面和地面同属一段明度；与墙 C_PLASTER（0.86）留 2.2 倍差，墙不会被屋顶吃掉。
C_ROOF_D = Q.hexc("#4F4536")
C_ROOF = Q.hexc("#75634C")
C_PLASTER = Q.hexc("#E6D9C2")
C_LEAF_D = Q.hexc("#27463A")
C_LEAF = Q.hexc("#3C6B4C")
C_LEAF_L = Q.hexc("#64975C")
C_SOIL = Q.hexc("#6A5138")
C_GRASS = Q.hexc("#5C7F35")
C_LIT = Q.hexc("#FFB86B")
C_CLOTH = Q.hexc("#A87C55")
C_BERRY = Q.hexc("#B0392F")  # 浆果专用红：C_LIT 暖橙在实机偏棕，果/枝分不开
# 狼/兽毛暖灰（v15）：原 C_STONE 家族 hue=240-249 落在 spec_audit G14 的
# 180-300 违禁带里，狼 85.1% 顶点被判冷紫。这四色色相≈33 度、明度与旧的
# 完全相等（dL<1e-4），换上去只动色温不动明暗。改石族时可复用这一族。
C_FUR_D = Q.hexc("#56514A")   # 暗部（原 sh(C_STONE_D,1.06) 等明度）
C_FUR = Q.hexc("#78746E")     # 主色（原 sh(C_STONE,0.96) 等明度）
C_FUR_L = Q.hexc("#7F7B77")   # 亮部（原 sh(C_STONE,1.10) 等明度）
# 遗迹石灰（v17）：比自然石族更浅、更灰一档，靠明度与色温差把「人造」从
# 天然岩石里分出来。色相仍在暖区（35~40°），避开 spec_audit G14 的 180~300 违禁带。
C_RUIN_D = Q.hexc("#665F55")   # 暗部 / 缝隙 / 底板
C_RUIN = Q.hexc("#948C7F")     # 石板主体
C_RUIN_L = Q.hexc("#BAB1A1")   # 断裂面 / 顶面
C_FUR_M = Q.hexc("#59544E")   # 吻部/细节（原 sh(C_STONE_D,1.15) 等明度）
# v18 新增件专用（全部低饱和，与既有叶/石/菌族同温）
C_SNOW = Q.hexc("#DCE6EC")      # 枝头积雪（偏冷白）
C_SNOW_P = Q.hexc("#E8F0F4")    # 地面残雪（比枝头雪再亮一档）
C_WATER_D = Q.hexc("#3E6B78")   # 瀑布上层水（背光、深）
C_WATER = Q.hexc("#5E93A0")     # 瀑布中段水
C_WATER_L = Q.hexc("#8FBFC6")   # 瀑布落底水（透亮）
C_FOAM = Q.hexc("#D5E6E9")      # 底部泡沫 / 水花
C_SHROOM = Q.hexc("#A8452F")    # 菌盖砖红（去饱和后的红，配 C_BERRY 做少数变体）
C_DRY_D = Q.hexc("#8E7A43")     # 枯草底段
C_DRY_M = Q.hexc("#B8A05E")     # 枯草中段
C_DRY_L = Q.hexc("#D6C080")     # 枯草尖
# v19 四棵树改版专用：樱花花瓣三档 + 白桦树皮（色板里原有的都是叶绿/暖灰，无粉/冷白）
C_PETAL_D = Q.hexc("#B98D97")   # 花团背光面
C_PETAL = Q.hexc("#D9B6BE")     # 花团正面
C_PETAL_L = Q.hexc("#F0D8DC")   # 花团受光面
# v20 S2：原 #D9D8CC 色相 60°、偏冷偏绿，实机补光下十根一屏读成水泥柱。
# 改 #E2DAC8：色相 40°、饱和 0.11，往暖白/灰白挪一档，与 C_PLASTER 的墙白
# 仍差 1.05 倍亮度（不会和房屋墙面混）。
C_BIRCH = Q.hexc("#E2DAC8")     # 白桦白干（暖白，比 C_PLASTER 略暗）
# v20 池杉（湖岸树种）专用：比针叶树的 C_LEAF_D 浅、偏黄绿，远看颜色先分家
C_CYP_D = Q.hexc("#5C7B45")     # 底层 / 背光叶扇
C_CYP = Q.hexc("#7E9C5E")       # 中层叶扇
C_CYP_L = Q.hexc("#9DB877")     # 上层受光叶扇
# v22 最小闭环补件：黏土 / 陶器。湿黏土比 C_SOIL 更灰、更冷一档，
# 才能和「普通褐色泥地」分开；陶器用低饱和赤陶，别抢浆果的红。
C_CLAY_D = Q.hexc("#4F4337")
C_CLAY = Q.hexc("#6E5B49")
C_CLAY_L = Q.hexc("#8C7459")
C_POT_D = Q.hexc("#75503A")
C_POT = Q.hexc("#A87354")
C_POT_L = Q.hexc("#C69572")
# 脚下微地形小件专用土色（2026-12-05）：橄榄褐。线性 (0.125, 0.112, 0.070)
# → H49 / S0.44 / V0.39。C_SOIL 的暖棕 H30 压在 H87 的草地上色相差 57°，
# 实测读成"草地上贴了一块红泥"；挪到 H49、明度比地面暗一档才像"从草里露出的土"。
C_SOIL_G = (0.125, 0.112, 0.070)


def sh(c, k):
    return tuple(min(1.0, x * k) for x in c)


# 矿石两族（2026-12-14）：**不新增色板条目**，全部由既有 C_* 经 sh() 派生，
# 保持「改色只改上面 C_* 块」这条契约。
#   铁：锈红 = C_POT_D（H22 赤陶）三档——比石头的 H34 暖、比 C_BERRY 灰，
#       在暖灰石体上靠色相分家，不靠明度抢眼（world_gen 还给一层暖褐乘子压橙）。
#   煤：近黑 = C_STONE_W_D 三档压暗——同族色相 33°，只走明度，不引入新的冷相。
C_IRON_D = sh(C_POT_D, 0.72)
C_IRON = sh(C_POT_D, 1.28)
C_IRON_L = sh(C_POT_D, 1.72)
C_COAL_D = sh(C_STONE_W_D, 0.40)
C_COAL = sh(C_STONE_W_D, 0.58)
C_COAL_L = sh(C_STONE_W_D, 0.80)


def _center_xz(b):
    """把 bbox 的水平中心平移到原点（G8），y 一律不动。

    只做刚性平移，不改任何顶点相对关系，所以造型与 min.y 落地/埋深都不受影响。
    注意 b.pos 内部存的是 (x, -z, y)：世界 z 要取反，故平移量加在 p[1] 上。
    """
    xs = [p[0] for p in b.pos]
    zs = [-p[1] for p in b.pos]
    dx = (min(xs) + max(xs)) * 0.5
    dz = (min(zs) + max(zs)) * 0.5
    b.pos = [(p[0] - dx, p[1] + dz, p[2]) for p in b.pos]


# 三档明度（背光 / 正面 / 受光）
D, F, L = 0.58, 1.00, 1.24


def hexa(b, pts, col, face_shade=(0.72, 1.00, 1.20, 0.86, 1.30, 0.64)):
    """不规则六面体：8 角点 → 6 四边形（硬边块）。

    绕序（2026-11-07 Q-01 修正）：原先 6 个面全部朝内，岩石 / 崖板 / 雪片 / 棚屋
    在 CULL_BACK 下看不到外表面（只看到内壁）。逐面手算外法线后把每个四边环反过来，
    现在底(-Y) 顶(+Y) 前(-Z) 后(+Z) 左(-X) 右(+X) 全部朝外。
    注意 face_shade 与 faces 一一对应，换序时不要动两者的配比。
    """
    v = [b.v(*p) for p in pts]
    faces = [(1, 2, 3, 0), (7, 6, 5, 4), (4, 5, 1, 0),
             (2, 6, 7, 3), (3, 7, 4, 0), (5, 6, 2, 1)]
    for f, k in zip(faces, face_shade):
        b.quad(v[f[0]], v[f[1]], v[f[2]], v[f[3]], sh(col, k))


def block_pts(cx, cz, y0, y1, rx, rz, yaw, rng, jag=0.18, lean=(0.0, 0.0), top=1.0):
    cs, sn = math.cos(yaw), math.sin(yaw)
    out = []
    for (sx, sz, yy, tp, ln) in ((-1, -1, y0, 1.0, 0.0), (1, -1, y0, 1.0, 0.0),
                                 (1, 1, y0, 1.0, 0.0), (-1, 1, y0, 1.0, 0.0),
                                 (-1, -1, y1, top, 1.0), (1, -1, y1, top, 1.0),
                                 (1, 1, y1, top, 1.0), (-1, 1, y1, top, 1.0)):
        jx = rng.uniform(-jag, jag) * rx
        jz = rng.uniform(-jag, jag) * rz
        jy = rng.uniform(-jag, jag) * (y1 - y0) * 0.28
        lx = rx * sx * tp + jx + lean[0] * ln
        lz = rz * sz * tp + jz + lean[1] * ln
        out.append((cx + cs * lx - sn * lz, yy + jy, cz + sn * lx + cs * lz))
    return out


def slab(b, cx, cz, y0, y1, r0, r1, yaw, col, dx=0.0, dz=0.0, r0z=None, r1z=None):
    """带旋向的矩形台（6 面）：树干 / 树冠瓣 / 台基。上下各按明度分档。"""
    cs, sn = math.cos(yaw), math.sin(yaw)
    a0, c0 = r0, (r0 if r0z is None else r0z)
    a1, c1 = r1, (r1 if r1z is None else r1z)

    def ring(y, aa, cc, ox, oz):
        return [b.v(cx + ox + cs * pa * aa - sn * pc * cc,
                    y,
                    cz + oz + sn * pa * aa + cs * pc * cc)
                for (pa, pc) in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
    lo, hi = ring(y0, a0, c0, 0.0, 0.0), ring(y1, a1, c1, dx, dz)
    for i in range(4):
        j = (i + 1) % 4
        # 左右两个朝向用不同明度 → 读作受光/背光面
        b.quad(lo[i], hi[i], hi[j], lo[j], sh(col, 0.74 if i in (1,) else (1.16 if i == 3 else F)))
    b.quad(lo[0], lo[3], lo[2], lo[1], sh(col, 0.50))
    b.quad(hi[0], hi[1], hi[2], hi[3], sh(col, 1.26))


# ══════════════════════════════════════════════════════════════════
# 树：4 变体（阔叶 / 针叶 / 幼树 / 枯木）
# ══════════════════════════════════════════════════════════════════
def _tree_axis(lean, bend, t):
    """树干轴线：x 单向倾（t^1.4，上段弯得更快），z 一个很浅的 S。
    偏移都压在 0.1 m 量级，只做「不是直筒」的暗示，不改整体量级。"""
    return lean * (t ** 1.40), bend * math.sin(math.pi * t * 1.10)


def _tree_trunk8(b, height, r_bot, r_top, y0=-0.45, segs=5, seg=8,
                 lean=0.0, bend=0.0, flare=1.0, flare_h=0.24, cols=None,
                 top_cap=False):
    """八棱回转树干：逐段 revolve，段心按轴线偏移 → 可见的弯干。

    八棱外接半径取「方台半宽 × 1.06」：八棱边中点比方台窄、角点比方台宽，
    乘 1.06 后平均直径与原方台一致，所以干不会变粗。段间不缝合，接缝的
    错台读作树节；顶底不封盖（底埋地、顶被树冠或断口压住）。
    """
    k = 1.06
    span = max(1e-6, height - y0)

    def r_at(y):
        t = max(0.0, min(1.0, (y - y0) / span))
        return (r_bot + (r_top - r_bot) * t) * k

    y_start = y0
    if flare > 1.001:
        revolve(b, [(y0, r_at(y0) * flare), (y0 + flare_h, r_at(y0 + flare_h))],
                sh(cols[0] if cols else C_BARK, 0.92), seg=seg)
        y_start = y0 + flare_h
    for i in range(segs):
        ya = y_start + (height - y_start) * i / segs
        yb = y_start + (height - y_start) * (i + 1) / segs
        # 段底向下压 3.5 cm 压进下一段：圆心错开的接缝因此不会漏出内腔
        if i > 0 or y_start > y0 + 1e-6:
            ya -= 0.035
        xa, za = _tree_axis(lean, bend, (ya - y0) / span)
        xb, zb = _tree_axis(lean, bend, (yb - y0) / span)
        revolve(b, [(ya, r_at(ya)), (yb, r_at(yb))],
                cols[i] if cols else C_BARK, seg=seg,
                cx=(xa + xb) * 0.5, cz=(za + zb) * 0.5)
    tx, tz = _tree_axis(lean, bend, 1.0)
    if not top_cap:
        return tx, tz, r_top * k
    # 顶面封盖（2026-11-08 评审 13）：原来顶环不封，俯视直接看进管腔，
    # 近黑的内部圆面紧贴棕色树皮侧面、中间没有任何过渡。补一个 4 quad 的
    # 扇形顶盖（与 _prism 端盖同绕序），色取顶段树皮压 0.82，读作顶梢断面。
    ccx, ccz = (xa + xb) * 0.5, (za + zb) * 0.5
    rr = r_at(height)
    cap = []
    for i in range(seg):
        a = math.tau * (i + 0.5) / seg
        cap.append(b.v(ccx + math.sin(a) * rr, height, ccz + math.cos(a) * rr))
    ci = b.v(ccx, height, ccz)
    cap_col = sh(cols[-1] if cols else C_BARK, 0.82)
    for i in range(0, seg, 2):
        b.quad(cap[i], cap[(i + 1) % seg], cap[(i + 2) % seg], ci, cap_col)
    return tx, tz, r_top * k


def _tree_disc(b, y, r_out, col, cx=0.0, cz=0.0, r_in=0.30, rise=0.20,
               drop=0.24, seg=8, col_up=None, scallop=0.045, cap=False,
               soft=False):
    """压扁的八棱叶盘：内圈高、外圈低、盘底再向内下收成锥 → 一层塔冠的「屋檐」。

    kr 让盘缘一齿一齿（±4.5%），远看是针叶的毛边；盘面由 revolve 按朝向分档，
    所以是弧面而不是一块八边形平板。底面是锥形收向树心（不是敞口的环），
    轴心留的小口被树干穿过，从下往上看不会看穿。

    2026-11-08 复核 B9：最顶层那圈的小口正好在干顶断面上方 2 cm，俯视时
    透过 0.30×r 的洞看到的是树皮色的干顶盖（6×6 px 红褐点）。给最顶层加
    `cap=True`，用顶环 4 个 quad 扇到中心封口（色 = 该层叶色），把干顶盖住。

    soft=True（2026-11-08 B 档剪影软化）：盘缘那条 90° 折棱（y+0.02 处
    两层锥面直接对折）拆成 2 cm 高、4 cm 深的倒角带 —— 在盘缘下方 18 mm
    加一环 0.985·r 的过渡环，折角摊到两条短边上。剪影从「屋檐刃口」变成
    「一圈微圆的唇」。每盘 +1 圈 = +8 quad = +16 tri。
    """
    c = col_up if col_up else col
    if soft:
        rings = [(y - drop, r_out * 0.12), (y + 0.004, r_out * 0.985),
                 (y + 0.022, r_out), (y + rise, r_out * r_in)]
        cols = [sh(col, 0.86), sh(col, 0.95), c]
    else:
        rings = [(y - drop, r_out * 0.12), (y + 0.02, r_out),
                 (y + rise, r_out * r_in)]
        cols = [sh(col, 0.86), c]
    revolve(b, rings, col, seg=seg, cx=cx, cz=cz, cols=cols,
            kr=lambda i: 1.0 + (scallop if i % 2 else -scallop * 0.55),
            cap_top=sh(c, 1.02) if cap else None)


def _tree_needle_layers(b, rng, y_bot, y_top, radii, bands, snow=False, seg=8,
                        soft=False):
    """针叶冠：每层 = 一圈八棱叶盘 + 7 束下垂针簇（两段 beam）。

    叶盘给「层叠塔冠」的弧线轮廓，针簇给剪影的毛边：只有盘像蛋糕，只有枝
    又回到旧版的一团刺；两者叠在一起既圆又有针叶感。针簇半径取盘的 1.00~1.05×，
    外沿永远有参差的针尖先破出去。

    soft=True 时叶盘盘缘倒角（见 `_tree_disc`），针簇不动。
    """
    n_layers = len(radii)
    step = (y_top - y_bot) / max(1.0, n_layers - 1.0)
    for li, r_out in enumerate(radii):
        cy = y_bot + li * step
        base = bands[li]
        _tree_disc(b, cy, r_out * 0.99, base, seg=seg,
                   col_up=C_SNOW if (snow and li >= 4) else None,
                   cap=(li == n_layers - 1), soft=soft)
        for kk in range(7):
            a = math.tau * kk / 7 + li * 0.47 + rng.uniform(-0.08, 0.08)
            ca, sa = math.cos(a), math.sin(a)
            rad = r_out * rng.uniform(1.00, 1.05)
            mid = rad * 0.52
            droop = rng.uniform(0.28, 0.40)
            hw = rng.uniform(0.15, 0.20)
            b.beam((ca * 0.10, cy + 0.22, sa * 0.10),
                   (ca * mid, cy + 0.05, sa * mid), hw, sh(base, F))
            b.beam((ca * mid, cy + 0.05, sa * mid),
                   (ca * rad, cy - droop, sa * rad), hw * 0.82, sh(base, L))
            if snow and li >= 4 and kk % 3 != 0:
                _snow_cap(b, (ca * mid, cy + 0.05 + hw * 0.9, sa * mid),
                          (ca * rad, cy - droop + hw * 0.62, sa * rad),
                          hw * 1.55, rng.uniform(0.06, 0.09), C_SNOW)


def tree_body(rng, height=8.0, segs=4, r_bot=0.42, r_top=0.13, lean=0.10,
              buttress=True):
    """八棱收分弯干：segs 段 revolve，段心按轴线偏移。
    返回 (b, 顶端位置, 顶端半径, 分叉高度)。
    buttress=False 时不做板根（细干树种如桦树用）。"""
    b = Q.QB()
    fork_y = height * 0.52
    # 底部段（2026-11-07 B-01）：原 C_BARK_D 整段近黑，改为树皮主色压 0.94
    # （一个明度档以内）；真正的地面接触交给下面 5 cm 的暗接缝环。
    cols = [sh(C_BARK, 0.94) if i / segs < 0.16 else (C_BARK if i / segs < 0.55 else C_BARK_L)
            for i in range(segs)]
    tx, tz, top = _tree_trunk8(b, height, r_bot, r_top, y0=-0.45, segs=segs,
                               lean=lean, bend=0.06, cols=cols)
    # 板根：4 根贴地斜撑（保留方台，作为块面语言与弧干的对撞；细干树种可关）
    if buttress:
        for i in range(4):
            a = i * math.tau * 0.25 + math.pi * 0.28
            ex, ez = math.cos(a), math.sin(a)
            slab(b, ex * r_bot * 1.15, ez * r_bot * 1.15, -0.40, 0.34, r_bot * 0.52, r_bot * 0.30, a,
                 sh(C_BARK, 0.86), dx=ex * 0.20, dz=ez * 0.20,
                 r0z=r_bot * 0.86, r1z=r_bot * 0.52)
    # 地面接触接缝：5 cm 高的暗环（贴在树干外 1 cm），只压接触线
    revolve(b, [(-0.45, r_bot * 1.09), (-0.40, r_bot * 1.08)],
            sh(C_BARK, 0.62), seg=8)
    return b, Vector((tx, -0.45, tz)), top, fork_y


def add_limbs(b, rng, fork_y, top_r, n=4, spread=1.7, rise=1.5):
    """主枝：3 段 beam 拼一根向上外扬的弧（径向与抬升各自非线性、方位微转）。

    方断面保留在块面语言里，弧线由 3 段渐变换向给出；末段收细，
    枝梢因此有「扬起来」的收势。返回枝端列表。
    """
    tips = []
    for i in range(n):
        a = i * math.tau / n + rng.uniform(-0.20, 0.20)
        rad = spread * rng.uniform(0.84, 1.12)
        rise_l = rise * rng.uniform(0.84, 1.10)
        turn = rng.uniform(-0.18, 0.14)
        base_y = fork_y - 0.30
        top_y = fork_y + rise_l
        rr0 = top_r * 1.05
        # 径向进度 s 与抬升进度 h：h 越到后段涨得越快 → 先斜出、后上翘
        s_prog = (0.00, 0.30, 0.64, 1.00)
        h_prog = (0.00, 0.24, 0.60, 1.00)
        w_prog = (1.34, 1.08, 0.82, 0.58)
        p = []
        for k in range(4):
            aa = a + turn * s_prog[k]
            rr = rr0 + (rad - rr0) * s_prog[k]
            p.append((math.cos(aa) * rr,
                      base_y + (top_y - base_y) * h_prog[k],
                      math.sin(aa) * rr))
        for k in range(3):
            b.beam(p[k], p[k + 1], top_r * w_prog[k],
                   sh(C_BARK, 0.98 + 0.10 * k))
        tips.append(p[-1])
    return tips


def canopy_lobes(b, rng, lobes, amp=0.24, res=2, shell=10, shell_k=0.50):
    """冠：每团 = 1 个内芯球 + shell 个外壳球（方案 E「球簇」）。

    内芯用 res=2（每面 2×2 格、接近球）撑住体积，半径取 0.86 团径、起伏压到
    0.15 以内，所以团心本身就是一个圆球而不是带棱的块。外壳球按斐波那契球面
    均布、球心只内收 36~60%、半径放大到 0.80~1.10 倍：它们贴着内芯长，
    轮廓读作「一串大小不一的鼓包」，而不是散开的碎块或尖刺。
    外壳用 res=1（6 面）：它们小且嵌在内芯里，看不出是方块，还省一半三角。
    """
    core_res = 2 if res > 2 else res
    for (cx, cy, cz, rad, sq, col) in lobes:
        b.lump((cx, cy, cz), rad * 0.86, rng, res=core_res,
               squash=sq * 0.96, amp=min(0.15, amp),
               col_top=sh(col, 0.94), col_bot=sh(col, 0.72))
        for k in range(shell):
            # 斐波那契球面：t 均匀铺开 + 黄金角，避免出现明显的环带
            t = (k + rng.uniform(0.15, 0.85)) / shell
            uy = 1.0 - 2.0 * t
            rxy = math.sqrt(max(0.0, 1.0 - uy * uy))
            ph = k * 2.399963 + rng.uniform(-0.35, 0.35)
            ux, uz = math.cos(ph) * rxy, math.sin(ph) * rxy
            rr = rad * shell_k * rng.uniform(0.80, 1.10)
            g = rng.uniform(0.36, 0.60)
            c2 = sh(col, 0.90 + 0.30 * (0.5 + 0.5 * uy))
            b.lump((cx + ux * rad * g, cy + uy * rad * sq * g,
                    cz + uz * rad * g), rr, rng, res=1,
                   squash=rng.uniform(0.86, 1.04), amp=0.16,
                   col_top=c2, col_bot=sh(col, 0.70))
    b.weld(1e-4)
    return b


def _canopy_relief(b, start, rng, lobes, base_y=6.0):
    """树冠的细尺度层次：按朝向与高度统一分色。

    不对每一面随机抖动——那会把整棵树打碎成斑点。这里只给受光的上表面
    加亮、底面压低；颗粒感本身由 canopy_lobes 的外壳球提供，这里只补一层
    宏观的明暗梯度（0.86~1.08），避免把球簇各自的明暗差异压平。
    """
    for i in range(start, len(b.q)):
        a, b_, c, d, col = b.q[i]
        p = [b.pos[j] for j in (a, b_, c, d)]
        # Blender 空间是 (x, depth, height)
        cy = sum(v[2] for v in p) * 0.25
        top = max(lobes, key=lambda l: l[1] + l[3] * l[4])
        t = max(0.0, min(1.0, (cy - base_y) / max(0.1, top[1] + top[3] * top[4] - base_y)))
        dx, dz = p[1][0] - p[0][0], p[1][1] - p[0][1]
        ex, ez = p[3][0] - p[0][0], p[3][1] - p[0][1]
        dy, ey = p[1][2] - p[0][2], p[3][2] - p[0][2]
        ny = dz * ex - dx * ez
        ny = abs(ny) / max(1e-6, math.sqrt(dx * dx + dy * dy + dz * dz))
        k = 0.86 + 0.22 * t + (0.06 if ny > 0.45 else -0.03)
        b.q[i] = (a, b_, c, d, tuple(min(1.0, v * k) for v in col))


def build_tree_broad(seed=7):
    """阔叶树：八棱弯干 + 四根上扬弧枝 + 贴合紧密的球簇冠。"""
    rng = random.Random(seed)
    b, top_pos, top_r, fork_y = tree_body(
        rng, height=6.9, segs=5, r_bot=0.39, r_top=0.13, lean=0.18)
    add_limbs(b, rng, fork_y, top_r, n=4, spread=1.9, rise=1.8)
    start = len(b.q)
    lobes = [
        # (x, height, z, radius, squash, base color)
        (0.00, 6.10, 0.00, 2.05, 0.92, C_LEAF_D),
        (1.72, 6.72, 0.55, 1.52, 0.98, C_LEAF),
        (-1.64, 6.68, -0.60, 1.50, 1.00, C_LEAF),
        (0.42, 6.65, 1.58, 1.36, 0.88, C_LEAF),
        (-0.36, 7.05, -1.48, 1.38, 0.96, C_LEAF),
        (0.58, 7.88, 0.16, 1.32, 1.00, C_LEAF_L),
        (-0.30, 8.30, 0.10, 1.04, 0.96, C_LEAF_L),
    ]
    canopy_lobes(b, rng, lobes, amp=0.24, res=3, shell=11)
    _canopy_relief(b, start, rng, lobes)
    b.weld(1e-4)
    return b, "qt_tree_broad"


def _conifer_trunk(b, H, r_bot=0.34, r_top=0.16):
    """锥形树干：底 r_bot 收到 r_top，根盘外扩 1.35×、高 0.25 m 压进地面；
    树皮 C_BARK 与 0.88 暗档逐段交替，每段一整色（不用 C_BARK_D，避免近黑硬带）。"""
    slab(b, 0.0, 0.0, -0.06, 0.20, r_bot * 1.35, r_bot * 1.05, 0.10, sh(C_BARK, 0.88))
    top_cut = H - 0.55

    def r_at(y):
        if y <= top_cut:
            return r_bot + (r_top - r_bot) * (y / top_cut)
        return r_top + (0.06 - r_top) * ((y - top_cut) / 0.55)

    cuts = [0.20, H * 0.24, H * 0.48, H * 0.72, top_cut, H]
    for i in range(5):
        slab(b, 0.0, 0.0, cuts[i], cuts[i + 1], r_at(cuts[i]), r_at(cuts[i + 1]),
             0.0, sh(C_BARK, 0.88) if i % 2 == 0 else C_BARK)


def _conifer_crown(b, rng, H, reveal, rmax, bands, snow=False):
    """8 层密枝锥：叶层带自 reveal+0.35 起、层间竖向搭接；
    rmax 为冠幅半宽；snow=True 时最上 4 层枝条上表面压薄雪。"""
    y_bot = reveal + 0.35
    y_top = H - 0.75
    step = (y_top - y_bot) / 7.0
    k_r = rmax / 2.611
    rb = [0.55 + 2.05 * (1.0 - li / 7.0) ** 0.92 for li in range(8)]
    radii = [rb[0] * 0.88 * k_r, rb[1] * 1.12 * k_r] + [r * k_r for r in rb[2:]]
    for li in range(8):
        cy = y_bot + li * step
        r_out = radii[li]
        n = 11 - li // 3
        base = bands[li]
        for kk in range(n):
            a = math.tau * kk / n + li * 0.47 + rng.uniform(-0.09, 0.09)
            ca, sa = math.cos(a), math.sin(a)
            rad = r_out * rng.uniform(0.94, 1.06)
            droop = rng.uniform(0.25, 0.40)
            hw = rng.uniform(0.16, 0.22)
            mid = rad * 0.48
            b.beam((ca * 0.10, cy + 0.26, sa * 0.10),
                   (ca * mid, cy + 0.06, sa * mid), hw, sh(base, F))
            b.beam((ca * mid, cy + 0.06, sa * mid),
                   (ca * rad, cy - droop, sa * rad), hw * 0.82, sh(base, L))
            if snow and li >= 4 and kk % 5 != 0:
                _snow_cap(b, (ca * mid, cy + 0.06 + hw * 0.9, sa * mid),
                          (ca * rad, cy - droop + hw * 0.62, sa * rad),
                          hw * 1.50, rng.uniform(0.06, 0.09), C_SNOW)
    # 顶尖：一撮小枝把锥尖收住
    ty = H - 0.60
    for kk in range(5):
        a = math.tau * kk / 5 + 0.3
        ca, sa = math.cos(a), math.sin(a)
        b.beam((ca * 0.05, ty, sa * 0.05), (ca * 0.34, ty - 0.38, sa * 0.34),
               0.14, sh(bands[-1], F))


def build_tree_conifer(seed=202):
    """针叶树（B 档）：8 层密枝、总高 9.6、冠幅 5.36、露干 2.2 m、根盘压地。

    曲线：八棱回转干 + 每层一圈压扁八棱叶盘（层叠塔冠），针簇只做剪影毛边。
    """
    rng = random.Random(seed)
    b = Q.QB()
    H = 9.6
    # 评审 13：干顶收到冠顶内侧（原 H=9.6 高出冠顶 0.55 m，俯视露一截管口）
    _tree_trunk8(b, H - 0.57, 0.34, 0.16, y0=-0.06, segs=5, lean=0.05, flare=1.35,
                 cols=[sh(C_BARK, 0.88), C_BARK, sh(C_BARK, 0.94),
                       C_BARK, sh(C_BARK, 1.06)], top_cap=True)
    # ① 颜色按零件分配 → 单一叶色族：下三层只压 8%、上两层只提 8%，
    # 相邻层差 < 1 档（1.24×）；旧版 D/F/L 三族硬切 = 相邻层 1.69×。
    bands = [sh(C_LEAF, 0.92)] * 3 + [C_LEAF] * 3 + [sh(C_LEAF, 1.08)] * 2
    rb = [0.55 + 2.05 * (1.0 - li / 7.0) ** 0.92 for li in range(8)]
    radii = [rb[0] * 0.88, rb[1] * 1.12] + rb[2:]
    _tree_needle_layers(b, rng, 2.55, H - 0.75, radii, bands, soft=True)
    # 顶尖：一撮小枝把锥尖收住
    ty = H - 0.60
    for kk in range(5):
        a = math.tau * kk / 5 + 0.3
        ca, sa = math.cos(a), math.sin(a)
        b.beam((ca * 0.05, ty, sa * 0.05), (ca * 0.32, ty - 0.38, sa * 0.32),
               0.12, sh(C_LEAF, 1.08))
    b.weld(1e-4)
    _center_xz(b)
    return b, "qt_tree_conifer"


def build_tree_spruce(seed=404):
    """云杉：窄冠 3.17、总高 8.5、露干 2.0；7 层八棱叶盘 + 每层 5 根 Y 形下垂枝。"""
    rng = random.Random(seed)
    b = Q.QB()
    H = 8.5
    _tree_trunk8(b, H - 0.57, 0.30, 0.14, y0=-0.06, segs=5, lean=0.04, flare=1.30,
                 cols=[sh(C_BARK, 0.88), C_BARK, sh(C_BARK, 0.94),
                       C_BARK, sh(C_BARK, 1.06)], top_cap=True)
    y_bot = 2.35
    step = (7.78 - y_bot) / 6.0
    # ① 同 conifer：单叶色族，层间只差 6~10%，不再用 D/F/L 三族分段
    bands = ([sh(C_LEAF, 0.90)] * 2 + [C_LEAF] * 3
             + [sh(C_LEAF, 1.06)] * 2)
    for li in range(7):
        cy = y_bot + li * step
        r_out = 0.40 + 1.20 * (1.0 - li / 6.0) ** 0.90
        base = bands[li]
        _tree_disc(b, cy - 0.06, r_out, base, r_in=0.34, rise=0.16, drop=0.20,
                   soft=True)
        for kk in range(5):
            a = math.tau * kk / 5 + li * 0.62 + rng.uniform(-0.08, 0.08)
            ca, sa = math.cos(a), math.sin(a)
            rad = r_out * rng.uniform(0.95, 1.04)
            droop = 0.45 * rng.uniform(0.85, 1.10)
            mid = rad * 0.55
            b.beam((ca * 0.08, cy + 0.16, sa * 0.08),
                   (ca * mid, cy + 0.04, sa * mid), 0.17, sh(base, F))
            for s in (-1, 1):
                a2 = a + s * rng.uniform(0.28, 0.38)
                c2, s2 = math.cos(a2), math.sin(a2)
                tipr = rad * rng.uniform(0.86, 1.00)
                b.beam((ca * mid, cy + 0.04, sa * mid),
                       (c2 * tipr, cy - droop, s2 * tipr), 0.12, sh(base, L))
    for kk in range(5):
        a = math.tau * kk / 5 + 0.2
        ca, sa = math.cos(a), math.sin(a)
        b.beam((ca * 0.04, 8.05, sa * 0.04), (ca * 0.30, 7.70, sa * 0.30),
               0.11, sh(C_LEAF, 1.06))
    b.weld(1e-4)
    return b, "qt_tree_spruce"



def _snow_cap(b, p0, p1, hw, th, col):
    """压在枝条上表面的一片薄雪：沿枝向的长扁盒（6 quad）。

    p0/p1 取枝条上下表面的外侧两点，盒子的“厚度”沿世界竖直方向量，
    所以落在斜枝上也是一层等厚的雪，而不是跟着枝条一起倾斜的斜块。
    """
    d = (p1[0] - p0[0], p1[1] - p0[1], p1[2] - p0[2])
    L = math.sqrt(sum(c * c for c in d)) or 1e-6
    u = tuple(c / L for c in d)
    h = math.hypot(u[0], u[2]) or 1e-6
    n = (-u[2] / h, 0.0, u[0] / h)          # 水平侧向
    b.boxin(p0, u, (0.0, 1.0, 0.0), n, 0.0, L, 0.0, th, -hw, hw, col)


def build_tree_snowpine(seed=67):
    """雪压针叶树：与针叶树同构（8 层叶盘、露干 2.2），总高 7.8、冠幅 4.4；
    积雪不再是闭合白环：每层拆成 3~4 段不等长弧（段间留 20~40° 缺口），
    外沿向下翻 3 cm 成雪檐，自下而上覆盖变多、顶两层仍留叶尖；
    顶面压到 0.96、只有最上层接近纯白，针叶偏冷深绿。"""
    rng = random.Random(seed)
    b = Q.QB()
    H = 7.8
    _tree_trunk8(b, H - 0.57, 0.30, 0.14, y0=-0.06, segs=5, lean=0.04, flare=1.30,
                 cols=[sh(C_BARK, 0.88), C_BARK, sh(C_BARK, 0.94),
                       C_BARK, sh(C_BARK, 1.06)], top_cap=True)
    bands = ([sh(C_LEAF_D, 0.92)] * 3 + [C_LEAF_D] * 3
             + [sh(C_LEAF_D, 1.12)] * 2)
    k_r = 2.09 / 2.611
    rb = [0.55 + 2.05 * (1.0 - li / 7.0) ** 0.92 for li in range(8)]
    radii = [rb[0] * 0.88 * k_r, rb[1] * 1.12 * k_r] + [r * k_r for r in rb[2:]]
    y_bot, y_top = 2.55, H - 0.75
    _tree_needle_layers(b, rng, y_bot, y_top, radii, bands, soft=True)
    # 逐层积雪：每层拆成 3~4 段互不相连的弧，段间留 20~40° 缺口，
    # 段长不等；外沿再向下翻 3 cm 成雪檐 —— 不再是一圈圈叠起来的白环。
    step = (y_top - y_bot) / 7.0
    # ① 雪只留一个材质色，三档压到 0.80 / 0.92 / 0.96：仍是同一族雪，
    # 不再出现「绿冠上贴白块」的两级反差（旧版最亮档 ×1.00 + 顶面加成会削顶成纯白）
    snow_top = sh(C_SNOW, 0.92)     # 雪顶面：压一档，避免整片过曝
    snow_hi = sh(C_SNOW, 0.96)      # 只给最上层顶面
    snow_side = sh(C_SNOW, 0.80)    # 向下翻的雪檐 / 端面
    # 层号: (弧段数, 缺口度数, 各段长度权重)
    snow_cfg = {
        2: (4, 39.0, (1.10, 1.04, 0.96, 0.84)),
        3: (3, 35.0, (1.24, 1.06, 0.90)),
        4: (3, 31.0, (1.28, 1.10, 0.92)),
        5: (3, 27.0, (1.30, 1.16, 0.96)),
        6: (3, 23.0, (1.34, 1.18, 1.00)),
        7: (3, 21.0, (1.36, 1.20, 1.04)),
    }
    cos_half = math.cos(math.pi / 8.0)
    for li, r_out in enumerate(radii):
        cfg = snow_cfg.get(li)
        if not cfg:
            continue
        n_arc, gap_deg, wts = cfg
        cy = y_bot + li * step
        rd = r_out * 0.99                       # 与 _tree_disc 的盘缘半径一致
        y_rim = cy + 0.02                       # 盘缘（最宽处）高度
        r_in = 0.40                             # 只盖盘面外侧 60%
        y_in = y_rim + 0.20 * (1.0 - r_in) / 0.70
        gap = math.radians(gap_deg + rng.uniform(-1.0, 1.0))
        span = math.tau - n_arc * gap
        wsum = sum(wts)
        a = rng.uniform(0.0, math.tau) + li * 0.37   # 每层错开方位
        top_col = snow_hi if li >= 7 else snow_top

        def rim_r(ang):
            """八棱盘缘的径向距离：贴合八角形的直边，按外接圆摆会悬空。"""
            d = (ang - math.pi / 8.0) % (math.pi / 4.0)
            if d > math.pi / 8.0:
                d = math.pi / 4.0 - d
            return rd * cos_half / math.cos(d) * 0.995

        def station(ang):
            ro = rim_r(ang)
            ca, sa = math.cos(ang), math.sin(ang)
            return [b.v(ca * ro, y_rim - 0.004, sa * ro),                # 外底：垂到盘缘下
                    b.v(ca * ro, y_rim + 0.026, sa * ro),                # 外顶
                    b.v(ca * ro * r_in, y_in + 0.020, sa * ro * r_in),   # 内顶
                    b.v(ca * ro * r_in, y_in - 0.010, sa * ro * r_in)]   # 内底：沉 1 cm

        for s in range(n_arc):
            ln = span * wts[s] / wsum
            pts = [station(a), station(a + ln * 0.5), station(a + ln)]
            for t in range(2):
                u, v = pts[t], pts[t + 1]
                b.quad(u[1], u[2], v[2], v[1], top_col)     # 顶面
                b.quad(u[0], u[1], v[1], v[0], snow_side)   # 外沿向下翻的雪檐
            b.quad(pts[0][0], pts[0][3], pts[0][2], pts[0][1], snow_side)  # 起始端封口
            b.quad(pts[2][0], pts[2][1], pts[2][2], pts[2][3], snow_side)  # 末端封口
            a += ln + gap
    ty = H - 0.60
    for kk in range(5):
        a = math.tau * kk / 5 + 0.3
        ca, sa = math.cos(a), math.sin(a)
        b.beam((ca * 0.05, ty, sa * 0.05), (ca * 0.30, ty - 0.36, sa * 0.30),
               0.12, sh(sh(C_LEAF_D, 1.12), F))
    b.weld(1e-4)
    _center_xz(b)
    return b, "qt_tree_snowpine"


def build_tree_cypress(seed=79):
    """池杉 / 水杉：12 m 八棱主干，10 层水平轮生枝 + 每层一圈八棱叶檐，
    每枝一把扁平羽状叶扇（2 档 × 左右各 1 片小薄板，拼出锯齿状叶序）。
    基部 4 条低矮楔形板根 + 6 个膝根。
    叶色比针叶树浅、偏黄绿；靠塔形剪影 + 浅色叶与 conifer/spruce 分家。"""
    rng = random.Random(seed)
    b = Q.QB()
    H = 12.0
    _tree_trunk8(b, H, 0.30, 0.10, y0=-0.06, segs=7, lean=0.03, flare=1.30,
                 cols=[sh(C_BARK, 0.88), C_BARK, sh(C_BARK, 0.94), C_BARK,
                       sh(C_BARK, 0.94), C_BARK, sh(C_BARK, 1.06)])
    # 4 条低矮楔形板根：内端高 0.35~0.50、外端贴地收薄，顶面随根势外倾
    for i in range(4):
        a = math.tau * i / 4 + 0.55 + rng.uniform(-0.10, 0.10)
        ca, sa = math.cos(a), math.sin(a)
        ta, tz = -sa, ca
        hw = rng.uniform(0.125, 0.175)
        r0, r1 = 0.20, 0.20 + rng.uniform(0.90, 1.30)
        h = rng.uniform(0.32, 0.45)
        pts = [
            (ca * r0 - ta * hw, -0.05, sa * r0 - tz * hw),
            (ca * r1 - ta * hw, -0.05, sa * r1 - tz * hw),
            (ca * r1 + ta * hw, -0.05, sa * r1 + tz * hw),
            (ca * r0 + ta * hw, -0.05, sa * r0 + tz * hw),
            (ca * r0 - ta * hw * 0.78, h, sa * r0 - tz * hw * 0.78),
            (ca * r1 - ta * hw * 0.22, 0.02, sa * r1 - tz * hw * 0.22),
            (ca * r1 + ta * hw * 0.22, 0.02, sa * r1 + tz * hw * 0.22),
            (ca * r0 + ta * hw * 0.78, h, sa * r0 + tz * hw * 0.78),
        ]
        hexa(b, pts, C_BARK)
    # 膝根：露出地面 0.15~0.25 m 的小墩
    for i in range(6):
        a = math.tau * i / 6 + 0.2
        rr = rng.uniform(0.72, 1.15)
        # 膝根（2026-11-07 B-01）：原 C_BARK_D 让 6 个墩子在底部读成黑块，改回树皮主色
        b.lump((math.cos(a) * rr, 0.05, math.sin(a) * rr), rng.uniform(0.16, 0.24),
               rng, res=1, squash=0.65, amp=0.24,
               col_top=C_BARK, col_bot=sh(C_BARK, 0.86))
    bands = [C_CYP_D, C_CYP_D, C_CYP, C_CYP, C_CYP, C_CYP,
             C_CYP_L, C_CYP_L, C_CYP_L, C_CYP_L]
    for li in range(10):
        cy = 3.05 + li * 0.90
        r_out = 0.58 + 1.40 * (1.0 - li / 9.0) ** 0.85
        n = 8 - li // 3
        base = bands[li]
        # 每层一圈八棱叶檐：先把轮生枝的「圆」画出来，枝条再往外破
        _tree_disc(b, cy - 0.16, r_out * 0.96, base, r_in=0.30,
                   rise=0.18, drop=0.18, scallop=0.055, soft=True)
        for k in range(n):
            a = math.tau * k / n + li * 0.55 + rng.uniform(-0.09, 0.09)
            ca, sa = math.cos(a), math.sin(a)
            r1 = r_out * rng.uniform(0.93, 1.02)
            # 轮生枝
            b.beam((ca * 0.10, cy + 0.10, sa * 0.10),
                   (ca * r1 * 0.70, cy + 0.02, sa * r1 * 0.70), 0.058, sh(base, 0.94))
            # 羽状叶扇：沿枝两档、每档左右各一片小薄板，形成锯齿状叶序
            for (rf, side, w, h, ny, ck) in ((0.52, -0.52, 0.52, 0.34, 0.70, 1.00),
                                             (0.52, 0.52, 0.52, 0.34, 0.70, 0.99),
                                             (0.84, -0.40, 0.46, 0.31, 0.60, 1.10),
                                             (0.84, 0.40, 0.46, 0.31, 0.60, 1.09)):
                b.plate(ca * r1 * rf, cy - 0.05, sa * r1 * rf, w, h,
                        (ca * 0.95, ny, sa * 0.95),
                        sh(base, ck), roll=a + math.pi * 0.5 + side)
    # 塔尖
    for k in range(4):
        a = math.tau * k / 4 + 0.3
        ca, sa = math.cos(a), math.sin(a)
        b.plate(ca * 0.20, 11.72 + (k % 2) * 0.10, sa * 0.20, 0.34, 0.46,
                (ca * 0.55, 0.55, sa * 0.55), sh(C_CYP_L, 1.06), roll=a)
    b.weld(1e-4)
    return b, "qt_tree_cypress"


def build_tree_young(seed=23):
    """樱花树：八棱弯干、1.6 m 分 3 根上扬弧枝，6 团横向铺开的花云
    （冠幅 5.13 × 高 5.78）；花团在函数内按顶/侧/底三档重新压暗，
    相邻团基准明度 0.84~0.96 错开，每团只留 1~2 个亮粉高光面。"""
    rng = random.Random(seed)
    b, top_pos, top_r, fork_y = tree_body(
        rng, height=4.4, segs=4, r_bot=0.20, r_top=0.075, lean=0.10)
    add_limbs(b, rng, 1.6, top_r, n=3, spread=1.45, rise=1.55)
    # 2026-11-08 复核 B10：原 _cherry_branches 在每根主枝上端再立一根细杆
    # （0.046→0.012 m），端头始终悬在花团外 0.4~1.0 cm，6_front / 4_three_quarter
    # 两个视角都读到「近黑褐细杆、顶端悬空」。花团已经把主枝上端包住，
    # 这根杆没有接点、也不再提供任何结构，整段删除（函数一并移除）。
    # 团参数：(x, 高度, z, 半径, 压扁, 基准明度, 外壳球数)
    specs = [
        (-1.62, 3.55, -0.25, 1.30, 0.50, 0.92, 9),
        (1.60, 3.62, 0.30, 1.28, 0.50, 0.86, 9),
        (0.02, 4.05, 0.62, 1.36, 0.54, 0.96, 9),
        (0.10, 4.80, -0.25, 0.98, 0.58, 0.88, 9),
        # 补密：后侧与左上各填一团中小球，把空隙撑成饱满的穹顶
        (0.10, 3.55, -0.95, 1.04, 0.52, 0.84, 6),
        (-0.85, 4.45, -0.60, 0.92, 0.56, 0.94, 6),
    ]
    ranges = []
    for (cx, cy, cz, rad, sq, bk, shell) in specs:
        i0 = len(b.q)
        canopy_lobes(b, rng, [(cx, cy, cz, rad, sq, C_PETAL)],
                     amp=0.22, res=2, shell=shell)
        ranges.append((i0, len(b.q), rad, bk))
    # 花团重新配色：顶面 sh(C_PETAL, bk)（≈0.94）、侧面再压 8%、
    # 底面 C_PETAL_D ×0.98；不再走整体提亮的 _canopy_relief，避免过曝糊团。
    for (i0, i1, rad, bk) in ranges:
        top_c = sh(C_PETAL, bk)
        side_c = sh(C_PETAL, bk * 0.92)
        bot_c = sh(C_PETAL_D, bk * 0.98)
        cand = []
        for qi in range(i0, i1):
            a, b_, c, d, _ = b.q[qi]
            p0, p1, p2, p3 = b.pos[a], b.pos[b_], b.pos[c], b.pos[d]
            ax = (p1[0] - p0[0], p1[1] - p0[1], p1[2] - p0[2])
            bx = (p3[0] - p0[0], p3[1] - p0[1], p3[2] - p0[2])
            nx = ax[1] * bx[2] - ax[2] * bx[1]
            ny = ax[2] * bx[0] - ax[0] * bx[2]
            nz = ax[0] * bx[1] - ax[1] * bx[0]
            up = nz / (math.sqrt(nx * nx + ny * ny + nz * nz) or 1e-6)
            if up > 0.30:
                col = top_c
                cand.append((up, (p0[2] + p1[2] + p2[2] + p3[2]) * 0.25,
                             qi, (a, b_, c, d)))
            elif up < -0.22:
                col = bot_c
            else:
                col = side_c
            b.q[qi] = (a, b_, c, d, col)
        # 每团 1~2 个亮粉高光点：取最朝上的面，且彼此不共边
        cand.sort(key=lambda t: (-t[0], -t[1]))
        need = 2 if rad >= 1.2 else 1
        used, lit = set(), 0
        for (_up, _yy, qi, vv) in cand:
            if used.intersection(vv):
                continue
            a, b_, c, d, _ = b.q[qi]
            b.q[qi] = (a, b_, c, d, sh(C_PETAL_L, 0.92))
            used.update(vv)
            lit += 1
            if lit >= need:
                break
    b.weld(1e-4)
    _center_xz(b)
    return b, "qt_tree_young"


def build_tree_snag(seed=29):
    """枯立木（R-05 2026-11-07 重做）：统一棕族 + 主断口 63% + 尖劈断枝。

    盲评三条改法：
      1) 原来按 y 分段换色（<0.6 压暗 / <3.0 主色 / >=3.0 C_BARK_L），下段近黑、
         上段突然米色、分界是一条水平直线。现在全树只用 C_BARK + C_BARK_L 两级，
         且不按高度分区：主干与侧枝一律 C_BARK，C_BARK_L 只出现在断口木茬上；
      2) 暗部只压「树皮裂缝」和「枝根」两处，不再给整段树干涂深色；
      3) 主断口从顶端挪到 2.70 m（最终总高 4.31 m 的 63%），原来是 5 根斜切平板，
         现改为 6 根长短不一的尖劈（两段收径 + 3.6 cm 收口）；
      4) 侧枝 30~50% 收径、末端向下垂，端头用两段尖劈替代原来的平口截板。
    """
    rng = random.Random(seed)
    b = Q.QB()
    HB = 2.70          # 主断口高度
    k = 1.06

    def r_trunk(y):
        return 0.34 - (y + 0.35) * (0.125 / 3.05)

    # ---- 主干：四段八棱，整段同色（明暗只由 revolve 的朝向光决定，不做高度分区）
    segs = [(-0.35, 0.60, 0.340, 0.315, 0.000, 0.000),
            (0.60, 1.40, 0.315, 0.280, 0.030, 0.010),
            (1.40, 2.15, 0.280, 0.245, 0.080, -0.020),
            (2.15, HB, 0.245, 0.215, 0.140, -0.050)]
    for i, (y0, y1, r0, r1, cx, cz) in enumerate(segs):
        ya = y0 - (0.035 if i else 0.0)
        revolve(b, [(ya, r0 * k), (y1, r1 * k)], C_BARK, seg=8, cx=cx, cz=cz)

    # ---- 树皮裂缝：4 条窄竖条。
    # ③ 原先是零厚度的贴面单板，中心放在 r*1.06+5 mm 上：八棱面在棱边上正好
    # 1.06r、在棱面中点只有 0.98r，所以四条里有三条悬空 1~3 cm（island_check
    # 抓到一条 19 mm）。现在改成 2.7 cm 厚的窄块，内端埋到 0.90r（在棱面之内），
    # 外端仍是原来的 r*1.06+5 mm —— 裂缝变成"从干体里凸出来的一道棱"。
    for (yy, ang, hh) in ((0.75, 0.55, 0.62), (1.35, 2.35, 0.50),
                          (1.95, 4.10, 0.46), (2.35, 1.05, 0.34)):
        ca, sa = math.cos(ang), math.sin(ang)
        r_in = r_trunk(yy) * k * 0.90
        r_out = r_trunk(yy) * k + 0.005
        b.boxin((ca * r_in, yy, sa * r_in), (-sa, 0.0, ca), (0.0, 1.0, 0.0),
                (ca, 0.0, sa), -0.05, 0.05, -hh * 0.5, hh * 0.5,
                0.0, r_out - r_in, sh(C_BARK, 0.80))

    # ---- 主断口：6 根长短不一的尖劈（两段收径 + 3.6 cm 收口，顶端是尖不是平口）
    splinters = ((0.55, 1.62, 0.13), (1.60, 1.18, 0.16), (2.70, 0.72, 0.19),
                 (3.85, 1.02, 0.12), (4.95, 0.58, 0.17), (5.70, 1.34, 0.14))
    for i, (ang, ln, lean) in enumerate(splinters):
        ca, sa = math.cos(ang), math.sin(ang)
        r0 = 0.115 * (1.0 if i % 2 else 0.88)
        p0 = (ca * 0.150, HB - 0.10, sa * 0.150)
        p1 = (p0[0] + ca * lean, HB - 0.10 + ln * 0.55, p0[2] + sa * lean)
        p2 = (p1[0] + ca * lean * 1.6, p1[1] + ln * 0.45, p1[2] + sa * lean * 1.6)
        col = C_BARK_L if i in (1, 4) else C_BARK
        b.beam(p0, p1, r0, col)
        b.beam(p1, p2, r0 * 0.52, col)
        b.beam(p2, (p2[0] + ca * 0.10, p2[1] + 0.16, p2[2] + sa * 0.10),
               r0 * 0.16, col)

    # ---- 侧枝：3 根，30~50% 收径 + 末端下垂，端头两段尖劈（无平口截板）
    branches = ((0.75, 1.55, 1.05, 0.105, 0.10),
                (2.40, 1.95, 0.86, 0.090, -0.16),
                (4.20, 1.10, 0.62, 0.070, 0.22))
    for (ang, y0, ln, r0, kink) in branches:
        ca, sa = math.cos(ang), math.sin(ang)
        rr = r_trunk(y0) * k * 0.85
        p0 = (ca * rr, y0, sa * rr)
        p1 = (ca * ln * 0.42, y0 + ln * 0.20, sa * ln * 0.42)
        a2 = ang + kink
        c2, s2 = math.cos(a2), math.sin(a2)
        p2 = (c2 * ln * 0.78, y0 + ln * 0.14, s2 * ln * 0.78)
        p3 = (c2 * ln * 1.00, y0 - ln * 0.06, s2 * ln * 1.00)
        # 枝根：比枝身深一档的一小段（暗部只压枝根）
        b.beam(p0, (p0[0] + ca * 0.09, y0 + 0.01, p0[2] + sa * 0.09),
               r0 * 1.22, sh(C_BARK, 0.80))
        b.beam(p0, p1, r0, C_BARK)
        b.beam(p1, p2, r0 * 0.72, C_BARK)
        b.beam(p2, p3, r0 * 0.48, C_BARK)
        # 端头：两根向下岔开的尖劈，替掉原来的斜切平板
        for (da, ln2) in ((-0.26, 0.30), (0.20, 0.24)):
            cc, ss = math.cos(a2 + da), math.sin(a2 + da)
            q1 = (p3[0] + cc * ln2 * 0.55, p3[1] - ln2 * 0.55,
                  p3[2] + ss * ln2 * 0.55)
            q2 = (q1[0] + cc * ln2 * 0.45, q1[1] - ln2 * 0.55,
                  q1[2] + ss * ln2 * 0.45)
            b.beam(p3, q1, r0 * 0.42, C_BARK_L)
            b.beam(q1, q2, r0 * 0.16, C_BARK_L)

    # ---- 根部扩张：五块矮板根，颜色与树干一致（不是黑底座）
    for i in range(5):
        a = i * math.tau * 0.2 + 0.5
        ex, ez = math.cos(a), math.sin(a)
        slab(b, ex * 0.30, ez * 0.30, -0.35, 0.28, 0.13, 0.07, a,
             sh(C_BARK, 0.98), dx=ex * 0.14, dz=ez * 0.14,
             r0z=0.20, r1z=0.09)
    # 地面接触接缝：4 cm 高的暗环（贴干外 1 cm），替代整段涂黑
    revolve(b, [(-0.36, 0.315), (-0.32, 0.312)], sh(C_BARK, 0.62), seg=8)
    # 轴心归零（G8）：三根侧枝朝不同方向外伸，bbox 中心被推到 x=+0.11 z=+0.08，
    # 整体平移回中心；树干本身有 0.14 m 弯折，所以不能只按干轴对齐。
    xs = [p[0] for p in b.pos]
    zs = [-p[1] for p in b.pos]
    dx = (min(xs) + max(xs)) * 0.5
    dz = (min(zs) + max(zs)) * 0.5
    b.pos = [(p[0] - dx, p[1] + dz, p[2]) for p in b.pos]
    b.weld(1e-4)
    return b, "qt_tree_snag"


def build_tree_palm(seed=53):
    """棕榈树：八棱弯干（10 段，节状的错台读作叶痕环）+ 顶部一圈下垂棕榈叶。"""
    rng = random.Random(seed)
    b = Q.QB()
    H = 7.4
    # 弯干：10 段八棱 revolve，段心按 x = 1.05·t^1.7 前倾、z 微 S 弯；
    # 顶端必须落在 x=1.05（叶冠轴心），否则树冠会偏出干心。
    n_seg = 10

    def r_at(t):
        return (0.24 + (0.095 - 0.24) * t) * 1.06
    for i in range(n_seg):
        t0, t1 = i / n_seg, (i + 1) / n_seg
        ta = t0 - (0.035 / H if i else 0.0)
        tm = (t0 + t1) * 0.5
        cx = 1.05 * (tm ** 1.70)
        cz = 0.10 * math.sin(math.pi * tm)
        # 干底（2026-11-07 B-01）：原 C_BARK_D 涂了 2 段（1.48 m）近黑，改为树皮主色压 0.94
        col = sh(C_BARK, 0.94) if i < 2 else (C_BARK if i < 7 else C_BARK_L)
        revolve(b, [(H * ta, r_at(ta)), (H * t1, r_at(t1))], col, seg=8,
                cx=cx, cz=cz)
    # 地面接触接缝：5 cm 高的暗环（贴干外 1 cm），替代原来的 2 段涂黑
    revolve(b, [(-0.05, r_at(0.0) * 1.02), (0.03, r_at(0.0) * 1.01)],
            sh(C_BARK, 0.62), seg=8)
    # 叶冠：两层 frond，外圈 8 片平展下垂（pitch 0.5）、内圈 5 片更陡（0.95），
    # 顶心 3 片新叶近垂直；叶片薄（hw 0.10~0.14）才有「叶」的观感。
    tx, tz = 1.05, 0.0
    col_a, col_b = C_LEAF, sh(C_LEAF_L, 1.06)
    for k in range(11):
        a = math.tau * k / 11.0 + 0.2
        b.frond(tx, H - 0.20, tz, a, 0.50, rng.uniform(2.6, 3.1),
                0.20, col_a, rng=rng)
    # 中层：略陡、略短，填外圈之间的空隙
    for k in range(8):
        a = math.tau * k / 8.0 + 0.55
        b.frond(tx, H + 0.02, tz, a, 0.78, rng.uniform(1.9, 2.4),
                0.17, sh(col_a, 0.94), rng=rng)
    for k in range(5):
        a = math.tau * k / 5.0 + 0.9
        b.frond(tx, H + 0.10, tz, a, 0.95, rng.uniform(1.5, 1.9),
                0.14, col_b, rng=rng)
    for k in range(3):
        a = math.tau * k / 3.0
        b.frond(tx, H + 0.18, tz, a, 1.35, 1.2, 0.10,
                sh(C_LEAF_L, 1.12), rng=rng)
    # 树干顶部一节浅色叶柄环（八棱，套在干上；圆心跟着弯干的轴线走，不浮空）。
    tx_ring = 1.05 * (((H - 0.60) / H) ** 1.70)
    tz_ring = 0.10 * math.sin(math.pi * (H - 0.60) / H)
    revolve(b, [(H - 0.75, 0.143), (H - 0.45, 0.122)], sh(C_BARK_L, 1.12),
            seg=8, cx=tx_ring, cz=tz_ring)
    # 叶心补两团小球：叶柄交汇处原本是空的，从下方看得见树干断面；
    # 塞两团小叶心（比外圈叶短）把顶封住，同时给叶片一个落点。
    for k, (dy, rr) in enumerate(((0.10, 0.42), (0.34, 0.30))):
        b.lump((tx, H + dy, tz), rr, rng, res=1, squash=0.72, amp=0.16,
               col_top=sh(C_LEAF_L, 1.10), col_bot=sh(C_LEAF, 0.86))
    b.weld(1e-4)
    _center_xz(b)
    return b, "qt_tree_palm"


_BIRCH_SIDE = ((1.0, 0.0), (0.0, 1.0), (-1.0, 0.0), (0.0, -1.0))


def _birch_trunk(b, rng, H, r_bot, r_top):
    """白干 + 深色横斑：白段之间偶尔插一段短深环，白段表面再贴 1~4 条短暗斑
    （plate 单面片，不叠第二个方台 —— 叠方台会让黑纹的角从白底穿出来）。"""
    y = -0.40
    i = 0
    xo = 0.0
    while y < H:
        t0 = (y + 0.40) / (H + 0.40)
        dark = (i % 5 == 3)
        seg_h = rng.uniform(0.08, 0.14) if dark else rng.uniform(0.72, 1.02)
        y1 = min(H, y + seg_h)
        t1 = (y1 + 0.40) / (H + 0.40)
        r0 = r_bot + (r_top - r_bot) * t0
        r1 = r_bot + (r_top - r_bot) * t1
        col = sh(C_BARK_D, 1.10) if dark else sh(C_BIRCH, rng.uniform(0.94, 1.02))
        slab(b, xo, 0.0, y, y1, r0, r1, 0.0, col)
        if not dark:
            rm = (r0 + r1) * 0.5
            ym = (y + y1) * 0.5
            for side in range(4):
                if rng.random() < 0.55:
                    nx, nz = _BIRCH_SIDE[side]
                    w = min(0.30, rm * 2.2) * rng.uniform(0.55, 0.95)
                    h = rng.uniform(0.045, 0.085)
                    b.plate(xo + nx * (rm + 0.005), ym + rng.uniform(-0.18, 0.18),
                            nz * (rm + 0.005), w, h, (nx, 0.0, nz), C_BARK_D)
        xo += rng.uniform(-0.006, 0.006) if not dark else 0.0
        y = y1
        i += 1


def _birch_twigs(b, tips, droop=0.42):
    """枝梢下垂 + 末端一小撮亮叶。"""
    for (tx, ty, tz) in tips:
        ex, ez = tx * 1.06, tz * 1.06
        b.beam((tx, ty, tz), (ex, ty - droop, ez), 0.030, sh(C_BARK_D, 1.08))
        b.lump((ex, ty - droop - 0.06, ez), 0.17, random.Random(int(tx * 997) & 7),
               res=1, squash=0.90, amp=0.18,
               col_top=sh(C_LEAF_L, 1.06), col_bot=sh(C_LEAF, 0.86))


_BIRCH_Y0 = -0.40          # 树干最低点（min.y，与旧版一致，PIVOT 表不动）
_BIRCH_FLARE_H = 0.70      # 根部收分高度


def _birch_r(y, H, r_bot, r_top):
    """白干半径剖面：t^0.82 让下段收得快（不是通直等径的圆管），
    最下 0.70 m 再叠一层根部收分（喇叭裙，底径 1.85×）。

    2026-11-08 P1-1：再叠一层 ±5.5% 的低频径向起伏（周期约 1.6 m）。
    这不改近景的白/黑分色，只让侧影不是一根光滑等径的圆管；15~20 m 处
    起伏本身约 1~2 px，真正起作用的是它把相邻段的接缝错开，抗锯齿后
    不会平均成一条笔直的亮边。"""
    t = max(0.0, min(1.0, (y - _BIRCH_Y0) / (H - _BIRCH_Y0)))
    r = r_bot + (r_top - r_bot) * (t ** 0.82)
    r *= 1.0 + 0.055 * math.sin((y - _BIRCH_Y0) * 3.9 + 0.7)
    if y < _BIRCH_Y0 + _BIRCH_FLARE_H:
        f = (_BIRCH_Y0 + _BIRCH_FLARE_H - y) / _BIRCH_FLARE_H
        r *= 1.0 + 0.85 * (f ** 1.7)
    return r


def _birch_axis(t):
    """主干轴线：整干外倾 0.26 m + 一段 ±0.10 m 的 S 弯（t 从底到顶）。
    0.10 m 的外倾在 8.45 m 上只有 0.7°，远看仍是一根直管；0.26 m 才够让
    不同旋转角度的实例在剪影上分家。"""
    return (0.26 * (t ** 1.6), 0.10 * math.sin(math.pi * (t * 1.18 + 0.02)))


def build_tree_birch(seed=59):
    """桦树：八棱白干横斑、3.4 m 分 4 根上扬弧枝、4 团疏冠错落
    （冠幅 3.59 × 高 8.9）。

    2026-11-08 S2 改版（盲评：冷蓝白 + 等高黑带 + 通直等径 + 无根部收分，
    一屏十根读作路灯杆）：
      1) 白干不再等径：半径走 t^0.82，底部 0.70 m 追加 1.85× 根部收分；
      2) 主干带 0.26 m 外倾 + 0.10 m 的 S 弯，八棱环逐段平移，远看不再是一根直管；
      3) 黑带不再「每 5 段一条」等距：按高度分档取概率（下部 0.52 / 中段 0.28 /
         上部 0.16），宽度 0.05~0.19 m 随机，且两条黑带之间至少隔一段白；
      4) 树皮色 C_BIRCH 从冷白 #D9D8CC 改暖白 #E2DAC8，深色斑明度也随机 1.02~1.18；
      5) 根部三条矮脊贴地外趴 + 最下 0.26 m 强制灰黑，脚踝破开「圆管直插地面」；
      6) 2.15 / 4.35 m 各留一根断枝残桩，剪影上多两个破口；树冠补一团 4.55 m 的
         低层叶，白干占全高的比例从 61% 降到 45%。

    2026-11-08 P1-1（复评：15~20 m 外色差被雾 + 抗锯齿抹平，仍读作浅白柱）：
      7) 先排除「远景 LOD 补偿」：FAR_HOLE = 150 m，15~20 m 这一段画的仍是本 GLB，
         远景低模树的 tint 根本不在画面上；调远景色只会改 150 m 外，改不到这里。
         也不动全局雾（S4 已按硬光调过，20 m 处雾混合只有约 11%，不是主因）；
      8) 树冠补两团低叶（3.30 / 3.88 m，半径 1.02 / 0.92），冠底从 3.7 m 压到 2.5 m，
         裸干占比 45% → 29%。这是 20 m 处最有效的一档：白柱长度直接少 1.2 m；
      9) 白段插入 30% 概率的整段暖灰（0.76×C_BIRCH，段长 0.4~1.2 m）。这是低频值变化，
         抗锯齿抹不掉；近景读作桦树的老灰皮，不是把整根树加深；
     10) 白干半径叠 ±5.5% 低频起伏（周期 1.6 m），侧影不再是光滑等径圆管；
     11) 黑带中下段宽度上限 0.19 → 0.24 m（20 m 处约 8 px），不再被平均成灰。
    """
    rng = random.Random(seed)
    b = Q.QB()
    H = 8.45
    # 白干：八棱 revolve 沿高度分段，白段之间插短深环；
    # 皮孔改成贴合八棱面的细长薄板（贴在每个面的中线上，不会从白底穿出）。
    y = _BIRCH_Y0
    prev_dark = False
    while y < H:
        t0 = (y - _BIRCH_Y0) / (H - _BIRCH_Y0)
        # 黑带：位置与宽度都随机，下部密、上部疏（幼树皮本来就下半截发黑）
        p_dark = 0.52 if t0 < 0.22 else (0.28 if t0 < 0.60 else 0.16)
        dark = (not prev_dark) and rng.random() < p_dark
        if y < _BIRCH_Y0 + 0.26:
            dark = True      # 幼桦最下 0.26 m 本来就是灰黑，脚踝不再是一截白管
        # P1-1：黑带下限 0.05→0.07、中下段上限 0.19→0.24。20 m 处 0.24 m ≈ 8 px，
        # 抗锯齿后仍能读成一段黑，而不是被平均成灰白。
        seg_h = rng.uniform(0.07, 0.24 if t0 < 0.55 else 0.16) if dark \
            else rng.uniform(0.40, 1.20)
        # 根部 0.70 m 内切成短段：收分落在 4~5 道环上而不是一级台阶
        if y < _BIRCH_Y0 + _BIRCH_FLARE_H:
            seg_h = min(seg_h, 0.13)
        y1 = min(H, y + seg_h)
        t1 = (y1 - _BIRCH_Y0) / (H - _BIRCH_Y0)
        r0 = _birch_r(y, H, 0.20, 0.058) * 1.06
        r1 = _birch_r(y1, H, 0.20, 0.058) * 1.06
        x0, z0 = _birch_axis(t0)
        x1, z1 = _birch_axis(t1)
        xm, zm = (x0 + x1) * 0.5, (z0 + z1) * 0.5
        if dark:
            col = sh(C_BARK_D, rng.uniform(1.02, 1.18))
        else:
            # P1-1 低频灰度斑：整段（0.4~1.2 m）换暖灰，而不是把白基色整体压深。
            # 20 m 外平均亮度因此比纯白管低一档，近景仍是一根白干 + 几段灰褐老皮
            # （桦树本来就这样），不违反「白桦是白的」这一读法。
            g = 0.76 if rng.random() < 0.30 else rng.uniform(0.93, 1.03)
            col = sh(C_BIRCH, g)
        revolve(b, [(y, r0), (y1, r1)], col, seg=8, cx=xm, cz=zm)
        if not dark:
            rm = (r0 + r1) * 0.5
            ym = (y + y1) * 0.5
            for side in range(8):
                if rng.random() < 0.42:
                    a = (side + 0.5) / 8.0 * math.tau
                    nx, nz = math.cos(a), math.sin(a)
                    w = rm * 0.70 * rng.uniform(0.55, 0.95)
                    h = rng.uniform(0.045, 0.085)
                    # 八棱的面心到轴只有 r·cos(22.5°)，板要贴在这个半径上
                    rad_p = rm * 0.924 + 0.004
                    b.plate(xm + nx * rad_p, ym + rng.uniform(-0.18, 0.18),
                            zm + nz * rad_p, w, h, (nx, 0.0, nz), C_BARK_D)
        prev_dark = dark
        y = y1
    # 根部三条矮脊：贴地外趴，破开「圆管直插地面」的脚踝剪影
    for i in range(3):
        a = i * math.tau / 3.0 + 0.55
        ex, ez = math.cos(a), math.sin(a)
        rot_block(b, ex * 0.24, 0.01, ez * 0.24, 0.12, 0.15, 0.26, a,
                  0.28, rng.uniform(-0.10, 0.10), sh(C_BIRCH, 0.86), rng, jag=0.20)
    # 两根断枝残桩：2.15 / 4.35 m 处斜出 0.3 m，剪影上多两个破口
    for (yy, ang, ln) in ((2.15, 0.9, 0.34), (4.35, 3.6, 0.30)):
        ax, az = _birch_axis((yy - _BIRCH_Y0) / (H - _BIRCH_Y0))
        rr = _birch_r(yy, H, 0.20, 0.058) * 1.06
        ox, oz = math.cos(ang) * rr * 0.7, math.sin(ang) * rr * 0.7
        b.beam((ax + ox, yy, az + oz),
               (ax + math.cos(ang) * (rr + ln), yy + 0.10, az + math.sin(ang) * (rr + ln)),
               0.052, sh(C_BARK_D, 1.05))
    tips = add_limbs(b, rng, 3.40, 0.090, n=4, spread=1.05, rise=2.40)
    for (tx, ty, tz) in tips:
        b.beam((tx, ty, tz), (tx * 1.04, ty + 1.05, tz * 1.04), 0.042, C_BARK_D)
    _birch_twigs(b, [(t[0] * 1.02, t[1] + 1.00, t[2] * 1.02) for t in tips])
    start = len(b.q)
    lobes = [
        # P1-1：树冠下探到 2.5 m（原最低 3.7 m），裸干占全高从 45% 降到 29%。
        # 15~20 m 处白干不再是「一根亮柱顶着一小撮叶」，而是「叶团包住上半截」。
        (-0.10, 3.30, 0.18, 1.02, 0.78, C_LEAF_D),
        (0.82, 3.88, -0.32, 0.92, 0.80, C_LEAF),
        (-0.16, 4.55, 0.32, 0.98, 0.74, C_LEAF_D),
        (-1.05, 5.95, -0.25, 1.12, 0.90, C_LEAF),
        (1.08, 6.45, 0.30, 1.08, 0.90, C_LEAF_D),
        (-0.30, 7.25, 0.55, 1.02, 0.90, C_LEAF),
        (0.40, 8.00, -0.15, 0.92, 0.94, C_LEAF_L),
    ]
    canopy_lobes(b, rng, lobes, amp=0.22, res=2, shell=8)
    _canopy_relief(b, start, rng, lobes, base_y=2.70)
    b.weld(1e-4)
    _center_xz(b)
    return b, "qt_tree_birch"


def _giant_buttress(b, rng):
    """4 条板根：贴地外扩 1.4 m、高 1.45 m，两段折线。"""
    for i in range(4):
        a = math.tau * i / 4.0 + 0.45 + rng.uniform(-0.08, 0.08)
        ex, ez = math.cos(a), math.sin(a)
        slab(b, ex * 0.55, ez * 0.55, -0.35, 0.42, 0.62, 0.46, a,
             sh(C_BARK_D, 1.05), dx=ex * 0.38, dz=ez * 0.38,
             r0z=0.86, r1z=0.58)
        slab(b, ex * 0.93, ez * 0.93, 0.42, 1.45, 0.46, 0.22, a, C_BARK,
             dx=ex * 0.16, dz=ez * 0.16, r0z=0.58, r1z=0.32)


def _giant_limbs(b, rng, n, spread, rise, y_fork=6.1):
    tips = add_limbs(b, rng, y_fork, 0.30, n=n, spread=spread, rise=rise)
    for (tx, ty, tz) in tips:
        b.beam((tx * 0.92, ty - 0.10, tz * 0.92), (tx * 1.20, ty + 0.85, tz * 1.20),
               0.075, sh(C_BARK, 1.04))
    return tips


def _giant_tier(lobes, rng, n, y, r_ring, rad, sq, col, a0, jit=0.10):
    for k in range(n):
        a = math.tau * k / n + a0 + rng.uniform(-jit, jit)
        lobes.append((math.cos(a) * r_ring, y + rng.uniform(-0.25, 0.25),
                      math.sin(a) * r_ring, rad * rng.uniform(0.94, 1.06), sq, col))


def build_tree_giant(seed=37):
    """巨树：八棱弯干、4 条方台板根、6 m 起 4 根上扬弧枝、4 个高度层铺到 15.5 m
    （冠幅 10.1 × 高 16.6）。球簇外壳减到 5 颗、单颗放大，保证 ≤2000 tri 仍不漏芯。"""
    rng = random.Random(seed)
    b, top_pos, top_r, fork_y = tree_body(
        rng, height=15.25, segs=7, r_bot=0.86, r_top=0.20, lean=0.16, buttress=False)
    _giant_buttress(b, rng)
    _giant_limbs(b, rng, 4, 3.20, 3.05)
    start = len(b.q)
    lobes = []
    _giant_tier(lobes, rng, 4, 6.95, 4.05, 1.72, 0.62, C_LEAF_D, 0.35, 0.10)
    _giant_tier(lobes, rng, 4, 9.55, 3.70, 1.60, 0.64, C_LEAF, 0.95, 0.10)
    _giant_tier(lobes, rng, 3, 11.95, 2.75, 1.50, 0.70, C_LEAF, 0.15, 0.12)
    _giant_tier(lobes, rng, 2, 13.95, 1.65, 1.35, 0.78, C_LEAF_L, 0.60, 0.10)
    lobes.append((0.10, 15.05, 0.15, 1.15, 0.86, C_LEAF_L))
    canopy_lobes(b, rng, lobes, amp=0.18, res=2, shell=5, shell_k=0.56)
    _canopy_relief(b, start, rng, lobes, base_y=6.0)
    b.weld(1e-4)
    _center_xz(b)
    return b, "qt_tree_giant"


# ══════════════════════════════════════════════════════════════════
# 屋：3 变体（cottage / longhouse / shed）
# ══════════════════════════════════════════════════════════════════
def build_hut(seed=3, name="qt_hut_cottage", WX=1.45, WZ=1.12, W0=0.26, W1=1.82,
              RIDGE=3.10, OVX=0.55, OVZ=0.24, windows=True, chimney=True, door_x=0.0,
              batten=True, door_w=0.47, door_top=None, porch_x=0.44, porch_y=1.42,
              rail_ys=None, porch_w=None):
    """双坡顶小屋：石基 + 灰泥墙 + 半木构 + 曲面大出檐。

    曲线只加在人眼最先读到的三处，墙体仍是硬边块面（风格约束）：
      * 屋顶：每坡折 3 段逼近凹弧（脊陡檐缓）。之前是两片直板，远看就是
        「倒扣的书」；山墙顶边必须跟着这条弧走，否则直三角会从瓦面上顶出来。
      * 烟囱：八棱圆柱 + 外翻烟帽 + 内收烟道，替掉原来的方盒子。
      * 门：半圆券 + 券石；门洞用暗色半圆盘填住，拱洞里不能透出灰泥墙。
    """
    rng = random.Random(seed)
    b = Q.QB()
    EAVE = W1 + 0.06
    DX = WX + OVX
    DROP = RIDGE - EAVE

    def ry(xa):
        """瓦面高度：xa 是离脊水平距离。

        指数 0.72 → 一半跨距处比直线低 13 cm，侧视能一眼看出「弧」；
        0.85 只低 7 cm，等于白折三段。
        """
        return RIDGE - DROP * (min(1.0, xa / DX) ** 0.72)

    b.box(-WX - 0.10, -0.12, -WZ - 0.10, WX + 0.10, 0.17, WZ + 0.10, C_STONE_W_D)
    for i in range(4):
        z = -WZ - 0.10 + (i + 0.5) * 2 * (WZ + 0.10) / 4.0
        for sx in (-1, 1):
            b.box(sx * (WX + 0.06), 0.17, z - 0.24, sx * (WX + 0.17), W0 + 0.03, z + 0.24,
                  sh(C_STONE_W, 0.92 if i % 2 else 1.02))

    b.box(-WX, W0, -WZ, WX, W1, WZ, C_PLASTER)

    # 四角柱 + 三道横槛 + 竖棂
    for sx in (-1, 1):
        for sz in (-1, 1):
            b.box(sx * WX - 0.085, W0, sz * WZ - 0.085, sx * WX + 0.085, W1, sz * WZ + 0.085, C_BARK_D)
    for y in (rail_ys if rail_ys is not None else (W0 + 0.13, (W0 + W1) * 0.5, W1 - 0.12)):
        b.box(-WX, y - 0.07, -WZ - 0.07, WX, y + 0.07, -WZ + 0.02, C_BARK)
        b.box(-WX, y - 0.07, WZ - 0.02, WX, y + 0.07, WZ + 0.07, C_BARK)
        b.box(-WX - 0.07, y - 0.07, -WZ, -WX + 0.02, y + 0.07, WZ, C_BARK)
        b.box(WX - 0.02, y - 0.07, -WZ, WX + 0.07, y + 0.07, WZ, C_BARK)
    for sx in (-1, 1):
        for zz in (-0.62, 0.62):
            b.box(sx * WX - 0.055, W0, zz - 0.055, sx * WX + 0.055, W1, zz + 0.055, C_BARK)
        b.beam((sx * WX, W0 + 0.30, -0.80), (sx * WX, W1 - 0.20, 0.62), 0.048, C_BARK)

    # 山墙：顶边跟着瓦面弧线折 6 段（直三角会从弧屋顶里顶出来）
    xs = [-WX, -WX * 0.66, -WX * 0.33, 0.0, WX * 0.33, WX * 0.66, WX]
    for sz in (-1, 1):
        zf = sz * WZ - (0.075 if sz < 0 else 0.0)
        zb = sz * WZ + (0.0 if sz < 0 else 0.075)
        for k in range(len(xs) - 1):
            xa, xb = xs[k], xs[k + 1]
            ya = max(W1, ry(abs(xa)) - 0.05)
            yb = max(W1, ry(abs(xb)) - 0.05)
            if ya <= W1 + 1e-4 and yb <= W1 + 1e-4:
                continue
            pa, pb = b.v(xa, W1, zf), b.v(xb, W1, zf)
            pc, pd = b.v(xb, yb, zf), b.v(xa, ya, zf)
            qa, qb = b.v(xa, W1, zb), b.v(xb, W1, zb)
            qc, qd = b.v(xb, yb, zb), b.v(xa, ya, zb)
            col = sh(C_PLASTER, 1.0 if sz < 0 else 0.93)
            b.quad(pa, pd, pc, pb, col)             # 朝 -Z
            b.quad(qa, qb, qc, qd, sh(col, 0.92))   # 朝 +Z

    # 门（前山墙 -Z）：矩形门扇 + 半圆券
    # door_top 给定时按「门洞总高（含券）」反推矩形段高度与券半径 —— 长屋要 0.8×1.6 的门洞
    if door_top is None:
        DH = W0 + 0.80          # 门扇矩形段顶（券脚高度）
        DR = 0.235              # 券内半径 = 门扇半宽
    else:
        DR = door_w * 0.5
        DH = door_top - DR
    hw_d = door_w * 0.5
    b.box(door_x - hw_d - 0.05, W0, -WZ - 0.10, door_x + hw_d + 0.05, DH, -WZ + 0.01, C_BARK_D)
    b.box(door_x - hw_d, W0 + 0.03, -WZ - 0.125, door_x + hw_d, DH - 0.01,
          -WZ - 0.095, sh(C_BARK, 0.80))
    half_disc(b, door_x, DH - 0.01, -WZ - 0.125, DR + 0.012, 8, sh(C_BARK, 0.80))
    b.box(door_x - 0.020, W0 + 0.06, -WZ - 0.135, door_x + 0.020, W0 + 0.66,
          -WZ - 0.120, C_LIT)
    b.box(door_x + 0.09, W0 + 0.36, -WZ - 0.150, door_x + 0.155, W0 + 0.41,
          -WZ - 0.120, C_STONE_W_L)
    # 券石：内 0.235 / 外 0.315，8 段，前后错开一档明度
    arch_ring(b, door_x, DH - 0.01, -WZ - 0.072, DR, DR + 0.08, 0.11, 8,
              sh(C_STONE_W_L, 1.02))

    # 窗（2026-11-08 评审 3：原 cx=(-0.80, 0.62) 不对称，右窗左缘 0.33 被
    # x=0.44 的门廊柱遮掉一截，于是右窗量出来更窄、且落在柱影里偏暗。
    # 改成 ±0.80 镜像，两窗的框、玻璃、竖棂、窗台全部同尺寸同受光。）
    if windows:
        for cx in (-0.80, 0.80):
            if abs(cx - door_x) < 0.45:
                continue
            w, h = 0.46, 0.52
            cy = (W0 + W1) * 0.5 + 0.02
            b.box(cx - w * 0.5 - 0.06, cy - h * 0.5 - 0.06, -WZ - 0.09,
                  cx + w * 0.5 + 0.06, cy + h * 0.5 + 0.06, -WZ + 0.01, C_BARK_D)
            b.box(cx - w * 0.5, cy - h * 0.5, -WZ - 0.075, cx + w * 0.5, cy + h * 0.5, -WZ - 0.060, C_LIT)
            b.box(cx - 0.028, cy - h * 0.5, -WZ - 0.095, cx + 0.028, cy + h * 0.5, -WZ - 0.055, C_BARK_D)
            b.box(cx - w * 0.5 - 0.10, cy - h * 0.5 - 0.11, -WZ - 0.13,
                  cx + w * 0.5 + 0.10, cy - h * 0.5 - 0.03, -WZ + 0.01, C_BARK)

    # 屋顶：每坡折 3 段逼近凹弧（脊陡檐缓），段间微叠避免接缝漏光
    hz = WZ + OVZ
    ts = (0.0, 0.30, 0.62, 1.0)
    for sx in (-1, 1):
        tcol = C_ROOF if sx > 0 else sh(C_ROOF, 1.05)
        for k in range(3):
            x0, x1 = sx * DX * ts[k], sx * DX * ts[k + 1]
            y0, y1 = ry(DX * ts[k]), ry(DX * ts[k + 1])
            vx, vy = x1 - x0, y1 - y0
            ln = math.hypot(vx, vy)
            u = (0, 0, 1)
            v = (vx / ln, vy / ln, 0)
            n = (-v[1], v[0], 0)
            ctr = ((x0 + x1) * 0.5, (y0 + y1) * 0.5, 0.0)
            # 由脊到檐逐段压暗一档：弧面必须每折不同色，否则折线又摊平了
            b.boxin(ctr, u, v, n, -hz, hz, -ln * 0.5 - 0.012, ln * 0.5 + 0.012,
                    -0.075, 0.075, sh(tcol, (1.06, 1.00, 0.94)[k]))
            # 横向压条（2026-11-07 R-02）：长屋上这三道凸起读成「覆了一层塑料膜的鼓包」，
            # 长屋关掉（batten=False），小屋保留当作檩条。
            if batten:
                for zz in (-hz + 0.24, 0.0, hz - 0.24):
                    b.boxin(ctr, u, v, n, zz - 0.068, zz + 0.068,
                            -ln * 0.5, ln * 0.5, 0.065, 0.112, sh(C_ROOF, 0.88))
        # 檐口封板（沿最后一折角度）：厚度 0.17 m，读得出「屋顶是一块板」而不是一张纸
        x0, x1 = sx * DX * ts[2], sx * DX
        y0, y1 = ry(DX * ts[2]), ry(DX)
        vx, vy = x1 - x0, y1 - y0
        ln = math.hypot(vx, vy)
        v = (vx / ln, vy / ln, 0)
        n = (-v[1], v[0], 0)
        b.boxin((x1, y1 - 0.05, 0.0), (0, 0, 1), v, n,
                -hz, hz, -0.06, 0.06, -0.11, 0.06, C_ROOF_D)
    b.box(-0.16, RIDGE - 0.06, -hz - 0.03, 0.16, RIDGE + 0.06, hz + 0.03, C_ROOF_D)

    if chimney:
        # 圆柱烟囱：八棱 + 两段收分 + 外翻烟帽 + 内收暗烟道
        cxp, czp = 0.86, -0.02
        revolve(b, [(RIDGE - 0.92, 0.205), (RIDGE + 0.30, 0.19),
                    (RIDGE + 0.42, 0.20), (RIDGE + 0.50, 0.245),
                    (RIDGE + 0.56, 0.225)],
                C_STONE_W, seg=8, cx=cxp, cz=czp, rng=rng, jag=0.02)
        revolve(b, [(RIDGE + 0.56, 0.225), (RIDGE + 0.53, 0.125)],
                sh(C_STONE_W_D, 0.72), seg=8, cx=cxp, cz=czp)

    # 圆门槛 + 门廊圆木柱
    revolve(b, [(-0.16, 0.34), (-0.06, 0.38), (0.06, 0.34)],
            C_STONE_W, seg=10, cx=door_x, cz=-WZ - 0.16)
    for sx in (-1, 1):
        revolve(b, [(0.10, 0.062), (porch_y - 0.52, 0.052), (porch_y - 0.06, 0.046)],
                C_BARK_D, seg=6, cx=sx * porch_x, cz=-WZ - 0.39)
    pw = porch_x + 0.08 if porch_w is None else porch_w
    b.boxin((0.0, porch_y, -WZ - 0.39), (1, 0, 0), (0, 1, 0), (0, 0, 1),
            -pw, pw, -0.06, 0.06, -0.11, 0.11, C_ROOF_D)
    b.weld(1e-4)
    _center_xz(b)
    return b, name


def build_hut_long(seed=5):
    """长屋：加长进深、一门到顶、无檩条。

    2026-11-07 R-02 重做（盲评：3.2 m 里屋顶占九成、只有一圈细梁、没门没窗、
    像撑开的雨棚、屋面上有塑料膜状横向鼓包）：
      * 横向压条全部去掉（batten=False），屋面只留折板的逐段明度；
      * 门洞放大到 0.8 m 宽 × 1.6 m 高（矩形 1.20 + 半圆券 0.40），开在前山墙正中；
      * 檐口封板厚 0.17 m（0.12~0.15 要求的上沿），墙段 0.94 m 高、四角柱外露。
    2026-11-07 S6 再改（实机实测 4.72×2.42×3.18，比 cottage 更矮更短，「长屋」名不
    副实）：进深 WZ 2.05→3.30（屋身 4.1→6.6 m），檐高 1.16→1.35、脊 2.20→2.55
    （仍低于 cottage 的 3.82 m，读作「长而低的长屋」而不是大房子）；前脸补两扇窗，
    否则 6.6 m 长的侧面只有一条空白墙。门洞 1.6 m 高仍要求脊 ≥2.2，2.55 有余量。
    """
    b, name = build_hut(seed=seed, name="qt_hut_long", WX=1.24, WZ=3.30, W0=0.20, W1=1.35,
                        RIDGE=2.55, OVX=0.26, OVZ=0.02, windows=True, chimney=False,
                        door_x=0.0, batten=False, door_w=0.80, door_top=1.60,
                        porch_x=0.52, porch_y=1.72, porch_w=0.60, rail_ys=(1.02,))
    # 轴心已在 build_hut 末尾统一归零（G8），这里不再重复平移。
    return b, name


def build_shed(seed=9):
    """棚屋：单坡曲面顶 + 圆木立柱 + 两级石台基。

    曲线放在「棚」和「屋」的差别上：单坡顶折 3 段做成前陡后缓的弧，
    立柱换成八棱圆木并加一圈石箍——否则它跟小屋是同一套方盒子。
    """
    rng = random.Random(seed)
    b = Q.QB()
    WX, WZ = 1.30, 1.05
    W0, WH, WB = 0.22, 1.62, 2.30
    # 两级台基（下大上小，切角收边）
    hexa(b, block_pts(0.0, 0.0, -0.10, 0.06, WX + 0.14, WZ + 0.14, 0.0, rng,
                      jag=0.02, top=0.94), C_STONE_W_D)
    hexa(b, block_pts(0.0, 0.0, 0.06, 0.16, WX + 0.08, WZ + 0.08, 0.0, rng,
                      jag=0.02, top=0.97), C_STONE_W)
    # 后墙与两侧（前脸敞开）
    b.box(-WX, W0, WZ - 0.16, WX, WH, WZ, C_PLASTER)
    # 两侧墙：原来左墙 x=[-1.40,-1.28]、右墙 x=[1.20,1.28]（-0.10 没乘 sx），
    # 左墙比右墙厚 4 cm 且外皮多出 12 cm。顺手按 x=±WX 对称重写。
    for sx in (-1, 1):
        xa, xb = sx * WX, sx * (WX + 0.08)
        b.box(min(xa, xb), W0, -WZ, max(xa, xb), WH, WZ, C_PLASTER)
    # 立柱：八棱圆木 + 柱脚石箍
    # 2026-11-08 复核 N1：原来柱心在 (±1.28, -1.00)，石箍半径 0.112 —— 箍的
    # 外缘 (±1.392) 穿过侧墙外皮 (±1.38)，前缘 (-1.112) 又伸出墙前立面 (-1.05)，
    # 于是 5_left / 4_right 的墙脚各读出一枚米色三角尖凸。现在柱心退到
    # (±(WX-0.125), -WZ+0.12) = (±1.175, -0.93)、箍半径收到 0.108，箍的
    # 水平范围 ±1.283 < 墙内皮 1.30、z 范围 -1.038 > 墙前立面 -1.05，
    # 整圈箍都落在侧墙体内侧（侧面不可见）；石箍同时抬到 0.36~0.45 ——
    # 坐在檐梁顶面之上，不再陷进梁里留半截在墙脚缝里。柱脚下端压到 0.15，
    # 插进台基顶面 0.16 以下 1 cm，杜绝悬空。
    for sx in (-1, 1):
        px = sx * (WX - 0.125)
        pz = -WZ + 0.12
        revolve(b, [(0.15, 0.085), (W0 + 0.12, 0.074), (WB - 0.12, 0.066),
                    (WB, 0.072)],
                C_BARK_D, seg=8, cx=px, cz=pz, rng=rng, jag=0.03)
        revolve(b, [(0.36, 0.108), (0.45, 0.096)],
                sh(C_STONE_W, 0.96), seg=8, cx=px, cz=pz)
    b.box(-WX, W0, -WZ - 0.02, WX, W0 + 0.14, -WZ + 0.13, C_BARK)
    # 单坡曲面顶（前高后低）：折 3 段，前段陡、后段缓
    hz = (WZ * 2 + 0.5) * 0.5
    hw = WX + 0.34

    def zy(t):
        zz = -hz + 2.0 * hz * t
        yy = WH + (WB - WH) * ((1.0 - t) ** 0.72)
        return zz, yy
    ts = (0.0, 0.36, 0.70, 1.0)
    for k in range(3):
        z0, y0 = zy(ts[k])
        z1, y1 = zy(ts[k + 1])
        dz, dy = z1 - z0, y1 - y0
        ln = math.hypot(dz, dy)
        v = (0.0, dy / ln, dz / ln)
        n = (0.0, dz / ln, -dy / ln)
        ctr = (0.0, (y0 + y1) * 0.5, (z0 + z1) * 0.5)
        b.boxin(ctr, (1, 0, 0), v, n, -hw, hw, -ln * 0.5 - 0.012, ln * 0.5 + 0.012,
                -0.07, 0.07, sh(C_ROOF, (1.05, 0.99, 0.93)[k]))
        for xx in (-hw * 0.55, 0.0, hw * 0.55):
            b.boxin(ctr, (1, 0, 0), v, n, xx - 0.068, xx + 0.068,
                    -ln * 0.5, ln * 0.5, 0.06, 0.105, sh(C_ROOF, 0.88))
    # 侧墙上沿到屋面底的三角填板（2026-11-08 评审 1：5_left (0.45,0.40)、
    # 4_right (0.55,0.43) 能透过这条缝看到背景/内壁）。屋面从后墙 1.62 m 抬到
    # 前柱 2.30 m，墙只砌到 WH，以前这里是一条前后贯通的开口；现在按屋面的三段
    # 折线逐段补满，内外两面各一片，避免从正面敞口看进来时背面被剔除。
    for sx in (-1, 1):
        x_out, x_in = sx * (WX + 0.08), sx * WX
        for k in range(3):
            z0, y0 = zy(ts[k])
            z1, y1 = zy(ts[k + 1])
            dz, dy = z1 - z0, y1 - y0
            ln = math.hypot(dz, dy)
            # 屋面法向 (0, dz/ln, -dy/ln)，t=-0.07 是下表面
            u0 = y0 - 0.07 * dz / ln
            u1 = y1 - 0.07 * dz / ln
            if u0 <= WH + 1e-4 and u1 <= WH + 1e-4:
                continue
            for xx in (x_out, x_in):
                pa = b.v(xx, WH, z0)
                pb = b.v(xx, WH, z1)
                pc = b.v(xx, u1, z1)
                pd = b.v(xx, u0, z0)
                face = sx if xx == x_out else -sx
                if face > 0:
                    b.quad(pa, pd, pc, pb, C_PLASTER)
                else:
                    b.quad(pa, pb, pc, pd, sh(C_PLASTER, 0.92))
    # 棚内货架
    b.box(-WX + 0.16, 0.62, WZ - 0.62, WX - 0.16, 0.70, WZ - 0.22, C_BARK)
    for i in range(3):
        b.box(-WX + 0.28 + i * 0.55, 0.70, WZ - 0.55, -WX + 0.50 + i * 0.55, 0.96, WZ - 0.30,
              sh(C_CLOTH, 0.90 + 0.10 * i))
    b.weld(1e-4)
    return b, "qt_shed"


# ══════════════════════════════════════════════════════════════════
# 石：5 变体 + 2 矿石（2026-12-14 石材优化轮）
#
# 造型语言换掉「一圈竖壁八棱柱」：`_rock_form()` 用**多层不规则环**立骨——
#   · 每环半径独立（0.98~1.06 起腰、0.84~0.90 收肩、0.55~0.68 收顶），不是棱柱；
#   · 每环带自己的偏航扭转（twist）与水平漂移（drift），竖棱断成折线；
#   · 环高逐点抖动 → 层理不是水平线；
#   · 顶环逐点起伏 + 偏心内环封口 → 斜断口，不是水平圆台。
# 再加「主瓣 70% / 肩瓣 20% / 碎屑 10%」的体量分配，避免等大方块。
#
# `_moss_cap()` 是苔藓层：顶面薄壳 + 外沿厚度唇 + 沿背光侧溢流的锯齿下缘，
# 三档明度（C_LICHEN_D 阴缘 / C_LICHEN 主体 / sh(C_LICHEN,1.16) 受光面），
# 覆盖的是「石头的肩与顶」，不是贴一张绿纸片。
# ══════════════════════════════════════════════════════════════════
def _quad_cap(b, ring, center, col_fn, up=True):
    """四边面扇形封口：每片 =（中心, p_i, p_i+1, p_i+2），隔一取一次。

    2026-12-14：原来用「4 点内环 + 风车」，相邻两片会在内环那条边上重叠，
    Cycles/Godot 里看到的是 z-fighting 的黑三角（旧 qt_patch_* 就有这个缺陷）。
    这里改成不重叠的披萨扇形：seg 必须是偶数，n/2 片铺满顶面。
    """
    n = len(ring)
    assert n % 2 == 0, f"扇形封口要求偶数棱：{n}"
    for i in range(0, n, 2):
        a, bb, c = ring[i], ring[(i + 1) % n], ring[(i + 2) % n]
        if up:
            b.quad(center, a, bb, c, col_fn(i))
        else:
            b.quad(center, c, bb, a, col_fn(i))


def _fit_bbox(b, xr=None, yr=None, zr=None):
    """把整件按轴缩/移到目标包围盒（与 ROCKS.md 的 fit() 同一口径）。

    world_gen 的 `ROCK_BBOX` / `ROCK_RADIUS` / `_rock_y()` 埋深全按这套数算，
    造型可以逐轮换，外轮廓必须逐轴一致；偏差锁在 ±1 mm。
    """
    xs = [p[0] for p in b.pos]
    zs = [-p[1] for p in b.pos]
    ys = [p[2] for p in b.pos]

    def axis(vals, tgt):
        if tgt is None:
            return lambda v: v
        lo, hi = min(vals), max(vals)
        k = (tgt[1] - tgt[0]) / ((hi - lo) or 1.0)
        return lambda v: tgt[0] + (v - lo) * k

    fx, fy, fz = axis(xs, xr), axis(ys, yr), axis(zs, zr)
    pts = [(fx(p[0]), fy(p[2]), fz(-p[1])) for p in b.pos]
    b.pos = [(x, -z, y) for (x, y, z) in pts]
    return b


def _ring_band(b, cx, cz, y0, y1, rx, rz, yaw, rng, col, seg=8,
               profile=((0.00, 1.00), (0.22, 1.06), (0.50, 1.01),
                        (0.76, 0.88), (1.00, 0.62)),
               twist=0.16, drift=0.045, lean=(0.0, 0.0), jag=0.09,
               top_var=0.10, cry=0.16, tone=1.0, base_k=0.90, rise=0.012):
    """不规则环带岩体（封闭）：平底 → 多层腰环 → 参差顶环 → 偏心内环断口。

    返回 (rings, ys)：rings 是逐环顶点索引表（建模序，0 为底环），供 `_moss_cap`
    在同一套骨架上贴苔。纯四边形：侧壁 (lo_i, hi_i, hi_j, lo_j)，
    顶盖 (inner_k, top_i, top_j, inner_k+1) + 中心 1 quad，与 `_patch_blob` 同构。
    """
    cs, sn = math.cos(yaw), math.sin(yaw)
    # 列向抖动只抽一次，但每环再叠 40% 独立抖动：全共用会让侧壁变成「一圈平行竖棱」
    # （就是圆饼/方糖的病根）；独立抖动让上下两环的棱错开，读作碎开的岩面。
    cols = [(i / seg * math.tau, 1.0 + rng.uniform(-jag, jag)) for i in range(seg)]
    # 单向隆起：一侧外鼓、对侧略平，避免正圆截面
    bulge_a = rng.uniform(0.0, math.tau)
    rings, ys = [], []
    n = len(profile)
    for k, (t, rs) in enumerate(profile):
        yy = y0 + (y1 - y0) * t
        if 0 < k < n - 1:
            yy += rng.uniform(-1.0, 1.0) * 0.022 * (y1 - y0)
        tw = twist * (t - 0.5)
        c2, s2 = math.cos(tw), math.sin(tw)
        ox = lean[0] * t + drift * rng.uniform(-1.0, 1.0)
        oz = lean[1] * t + drift * rng.uniform(-1.0, 1.0)
        # 顶环的径向抖动收 45%：收口处再炸毛就成了「碎尖」，不是断口
        jk = 1.0 if k < n - 1 else 0.55
        row = []
        for i, (a, jr) in enumerate(cols):
            jrr = 1.0 + (jr - 1.0) * jk
            jrr += rng.uniform(-jag, jag) * 0.40
            jrr *= 1.0 + 0.10 * math.cos(a - bulge_a)
            lx = math.cos(a) * rx * rs * jrr
            lz = math.sin(a) * rz * rs * jrr
            dy = rng.uniform(-top_var, top_var) * (y1 - y0) if k == n - 1 else 0.0
            row.append(b.v(cx + ox + c2 * lx - s2 * lz, yy + dy,
                           cz + oz + s2 * lx + c2 * lz))
        rings.append(row)
        ys.append(yy)
    # 侧壁：按朝向取明度（沿用 revolve 的 0.74~1.24），底环压一档读接触阴影
    side_q = []
    for k in range(len(rings) - 1):
        lo, hi = rings[k], rings[k + 1]
        band = []
        for i in range(seg):
            j = (i + 1) % seg
            a = (i + 0.5) / seg * math.tau
            lit = 0.74 + 0.50 * (0.5 + 0.5 * math.cos(a - 3.927))
            if k == 0:
                lit *= base_k
            band.append(len(b.q))
            b.quad(lo[i], hi[i], hi[j], lo[j], sh(col, lit * tone))
        side_q.append(band)
    # 底封口（朝下，反向绕序）：地面永远看不到，但不封会数出负体积
    def _wpt(vi):
        # b.pos 存 (x, -z, y)，这里统一还原成建模序 (x, 高度, 深度)
        p = b.pos[vi]
        return (p[0], p[2], -p[1])

    bmn = [_wpt(v) for v in rings[0]]
    bcx = sum(p[0] for p in bmn) / seg
    bcz = sum(p[2] for p in bmn) / seg
    c_b = b.v(bcx, y0, bcz)
    _quad_cap(b, rings[0], c_b, lambda i: sh(col, 0.58 * tone), up=False)
    # 顶盖：顶环 → 偏心内环 → 中心，逐片倾角不同 = 断口面
    top = rings[-1]
    tm = [_wpt(v) for v in top]
    tcx = sum(p[0] for p in tm) / seg
    tcz = sum(p[2] for p in tm) / seg
    cy = sum(p[1] for p in tm) / seg + (y1 - y0) * rise
    # 顶盖：中心点偏心 + 逐片朝向明度；中心抬高 1~3 cm，断口中心不会凹成坑
    top_cy = max(p[1] for p in tm) * 0.5 + cy * 0.5 + (y1 - y0) * 0.02
    c_t = b.v(tcx + drift * rng.uniform(-1.0, 1.0),
              top_cy,
              tcz + drift * rng.uniform(-1.0, 1.0))
    cap_q = []
    for i in range(0, seg, 2):
        a = (i + 1.0) / seg * math.tau
        lit = 0.86 + 0.42 * (0.5 + 0.5 * math.cos(a - 3.927))
        cap_q.append(len(b.q))
        b.quad(c_t, top[i], top[(i + 1) % seg], top[(i + 2) % seg],
               sh(col, lit * tone))
    cap_c = cap_q[0]
    return rings, {"side": side_q, "cap": cap_q, "cap_c": cap_c}


def _moss_paint(b, rings, recs, rng, sector, col_d=C_LICHEN_D, col=C_LICHEN,
                drop=2):
    """苔藓覆盖：**直接改石头自己的面**，只在苔缘加一圈 1.2 cm 的苔唇。

    2026-12-14 第二轮：原先做的是「苔壳」（另建一层贴面壳）。壳面与石头顶环
    共面/相交，导出后到处是「苔上破洞」——因为壳与石头的参差断口互相穿插。
    现在改成：顶盖 + 顶带整圈改成苔色（受光面亮一档、背光面暗一档），
    再在 `sector` 这一侧按列随机下探 0~`drop` 个带；每列最低那圈苔的**下缘**
    加一片向外+向下 1.2 cm 的苔唇 —— 苔的厚度、覆盖层次、碎边都在这一圈上，
    且完全不与石头争面。苔是「石头的上半身长了苔」，不是贴上去的绿片。
    """
    side = recs["side"]
    n = len(rings[-1])
    nb = len(side)
    # 逐列最深的苔带：sector 内 1~drop，sector 外 0~1 —— 苔缘因此是阶梯碎边，
    # 而不是沿环线的一条水平绿带（那是「刷了漆」，不是「长了苔」）
    i0, i1 = sector
    deep = [0] * n
    # 1~2 列顶盖留秃斑（只秃顶盖，不秃侧壁 —— 侧壁留秃会成一条竖直色带）
    bare = set()
    for _ in range(rng.randint(1, 2)):
        c = rng.randrange(n)
        if not (i0 <= c <= i1):
            bare.add(c)
    for i in range(n):
        # 顶带整圈盖苔，再约 45% 的列下探一带：下缘围一圈走成阶梯，
        # 不会变成「一条水平的绿边」；也不会一路绿到地面（低石会读成绿块）
        deep[i] = 0 if rng.random() > 0.45 else 1
        deep[i] = min(deep[i], nb - 1, max(0, drop))
    # 顶盖整片：沿用逐片朝向明度，只换色相/明度档（C_LICHEN 族）；秃斑列跳过
    # 顶盖是披萨扇形：每片覆盖 2 个扇区（列 i, i+1, i+2），三列都不秃才盖苔
    for cidx, qi in enumerate(recs["cap"]):
        cols3 = [(cidx * 2 + t) % n for t in (0, 1, 2)]
        if sum(1 for cc in cols3 if cc in bare) >= 2:
            continue
        a, bb, c, d, _old, uv = b.q[qi]
        lit = 0.86 + 0.42 * (0.5 + 0.5 * math.cos((cidx * 2 + 1 + 0.5) / n * math.tau - 3.927))
        b.q[qi] = (a, bb, c, d, sh(col, lit * 1.02), uv)
    # 顶带整圈 + 逐列下探：`deep` 从顶往下数（0 = 最上一带）
    for k in range(nb):
        for i in range(n):
            if k > deep[i]:
                continue
            qi = side[nb - 1 - k][i]
            a, bb, c, d, _old, uv = b.q[qi]
            lit = 0.74 + 0.50 * (0.5 + 0.5 * math.cos((i + 0.5) / n * math.tau - 3.927))
            base = col if k == 0 else (sh(col, 0.96) if k == 1 else col_d)
            b.q[qi] = (a, bb, c, d, sh(base, lit), uv)
    # 苔唇：每列最低那圈苔的下缘，向外 1.2 cm、向下 1.0 cm
    def wpt(vi):
        p = b.pos[vi]
        return (p[0], p[2], -p[1])
    pts = [wpt(v) for v in rings[-1]]
    cx = sum(p[0] for p in pts) / n
    cz = sum(p[2] for p in pts) / n
    for i in range(n):
        j = (i + 1) % n
        lo = rings[nb - deep[i]]
        a_i, a_j = wpt(lo[i]), wpt(lo[j])
        out = []
        for (x, y, z) in (a_i, a_j):
            dx, dz = x - cx, z - cz
            L = math.hypot(dx, dz) or 1.0
            out.append(b.v(x + dx / L * 0.012, y - 0.010, z + dz / L * 0.012))
        b.quad(lo[i], out[0], out[1], lo[j], sh(col_d, 0.88))
    return deep


def build_rock_a(seed=11):
    """巨砾（2026-12-14 重做）：主瓣 70% + 肩瓣 20% + 顶楔 10%，肩顶挂苔。

    旧版是 4 块 jag 盒子直接叠，轮廓圆、层次弱。这一版按「主-次-角」三层组织：
    底层主石压低并带 5° 倾斜（读重力）、上层岩块偏后错位（读高度）、
    左侧一块板岩斜靠（给结构线），碎屑收边，顶面两片苔痕做色相锚点。

    2026-11-08 S5 改版（盲评：平铺像铺路石、高宽比 1.71/2.64 = 0.65 偏扁）：
      1) 主石占地不变（1.96 × 1.68 m），顶面 0.60 → 0.64；
      2) 中层岩块顶 1.16 → 1.30，偏后 0.34 m、反手转 33°，主石与中层之间
         出现一道侧向台阶，不再读成「两块平叠的板」；
      3) 新增顶层盖石（0.50 × 0.36 × 0.38 半宽），带 13° 侧倾压在中层上，
         顶面是斜切面，既不水平也不正对镜头；
      4) 总高 -0.52 ~ 1.88 m，高宽比 0.91（原 0.65）。

    2026-11-08 P1-3（复评：顶面仍偏大 —— 主石 0.92 m 高那圈台面是一块
    1.1 × 0.94 m 的近水平大板，平视/俯视都先看到它）：
      1) 第一版把 taper 收到 0.34 试过，结果整体变锥子（侧壁成了四个大三角），
         所以最终不走强收分；
      2) 顶面靠三件事变小：中层（0.64 × 0.54）偏右后错位 0.30 m 压在主石顶面上，
         只露一圈 0.10~0.18 m 的窄岩肩；顶块再偏左前错位 0.16 m；
      3) 每层 top_var 0.24 / 0.20 / 0.18 + 顶环错位，顶面是倾斜断口，
         不是正对镜头的水平面；
      4) 层高 1.06 / 1.72 / 2.10，总高 -0.52 ~ 约 2.28 m，高宽比约 1.04；
      5) 苔痕跟着收进顶环半径内（0.17 / 0.14），否则会悬空。

    2026-12-14 石材优化轮（用户口径：形体更自然，别是方糖/圆饼/等大方块；
    苔石要有覆盖层次与边缘过渡）：几何换 `_ring_band` 多层不规则环，
    体量按 主瓣 70% / 肩瓣 20% / 顶楔 + 碎屑 10% 组织；苔藓改 `_moss_cap`
    ——顶面薄壳 + 外沿厚度唇 + 前侧锯齿溢流，包围盒逐轴锁死不变。
    """
    rng = random.Random(seed)
    b = Q.QB()
    # 主瓣（≈70%）：占地 1.00 × 0.86 半宽；腰环 1.02、肩环 0.84、顶环 0.52，
    # 逐环扭转 0.24 rad + 单向隆起 → 侧壁是折线、截面不是圆
    mr, mrec = _ring_band(b, 0.0, 0.0, -0.52, 1.56, 1.00, 0.86, 0.30, rng, C_STONE_W,
                       seg=8, profile=((0.00, 1.00), (0.18, 1.02), (0.46, 0.96),
                                       (0.72, 0.84), (1.00, 0.52)),
                       twist=0.24, drift=0.050, lean=(0.10, -0.08), jag=0.11,
                       top_var=0.14, cry=0.22, base_k=0.88)
    # 肩瓣（≈20%）：贴主瓣右后肩、探出主瓣轮廓 0.3 m，顶 1.00
    _ring_band(b, 0.80, 0.28, 0.05, 1.00, 0.52, 0.44, -0.55, rng,
               sh(C_STONE_W, 0.97), seg=8,
               profile=((0.00, 1.00), (0.34, 1.02), (0.72, 0.88), (1.00, 0.55)),
               twist=-0.28, drift=0.045, lean=(-0.06, 0.10), jag=0.12,
               top_var=0.14, cry=0.24, base_k=0.90)
    # 顶楔（≈7%）：压在主瓣顶的偏心断口上，反手转，顶 2.04
    _ring_band(b, -0.32, -0.10, 1.32, 2.04, 0.42, 0.34, 0.95, rng,
               sh(C_STONE_W, 1.05), seg=6,
               profile=((0.00, 1.00), (0.46, 0.94), (1.00, 0.55)),
               twist=0.34, drift=0.035, lean=(0.08, -0.06), jag=0.14,
               top_var=0.16, cry=0.26, base_k=0.92)
    # 前缘断块（≈3%）：半埋在主瓣脚前，顶面 0.55 收口 —— 是块，不是立板
    hexa(b, block_pts(-0.92, -0.34, -0.14, 0.20, 0.34, 0.30, 0.55, rng,
                      jag=0.34, top=0.78), sh(C_STONE_W_D, 1.10))
    # 碎屑：三块同色，收住落地线（顶面 0.55 收口，不读作方盒）
    for i in range(3):
        a = rng.uniform(0, math.tau)
        r = rng.uniform(0.98, 1.22)
        s = rng.uniform(0.11, 0.16)
        hexa(b, block_pts(math.cos(a) * r, math.sin(a) * r, -0.10, s * 1.5, s, s * 0.86,
                          a, rng, jag=0.34, top=0.80),
             sh(C_STONE_W, 0.94))
    # 苔藓：主瓣顶面整片 + 前侧（列 1~4）顺壁下挂 1.3 个环距
    _moss_paint(b, mr, mrec, rng, (1, 4), drop=3)
    # 包围盒逐轴锁死（ROCK_BBOX / ROCK_RADIUS / _rock_y 的埋深全靠它）
    _fit_bbox(b, xr=(-1.260, 1.260), yr=(-0.520, 2.120), zr=(-1.150, 1.150))
    return b, "qt_rock_a"


def build_rock_b(seed=31):
    """矮宽石：左右两半错开 + 顶面盖石，读作「裂开的一块」。

    旧版三块横叠，侧面看是一排盒子。这一版让左右两块沿中缝错开 6 cm、
    各自朝外倾 4°，中缝因此出现一道暗线；顶面压一块盖石把缝盖住一半。

    2026-11-08 S5 改版（盲评：平铺像铺路石，高宽比 1.08/2.13 = 0.50 最扁）：
      1) 左右两半顶 0.50 / 0.42 → 0.86 / 0.74，中缝高差 0.12 m；
      2) 盖石改成 0.52 × 0.30 × 0.42 半宽、19° 侧倾斜压在中缝上（0.76~1.46），
         顶面斜切，不再是一块水平盖板；
      3) 竖直裂隙楔石已在复核 N5 整段删除（它是可见的竖直薄板）；
      4) 总高 -0.30 ~ 1.46 m，高宽比 0.84（原 0.50）。

    2026-11-08 P1-3（复评：平视仍略扁 —— 三块岩体的顶面各是一块接近水平的
    宽板，1.84 m 的高度里约 0.9 m² 的顶面正对上方）：
      1) 先试过 taper 0.30/0.36，结果是两根尖锥 + 一片鱼鳍，弃用；
      2) 最终收分 0.62 / 0.66 / 0.55：侧壁几乎竖直，顶面靠 top_var
         0.20 / 0.18 / 0.22 和顶环错位变成斜脊；
      3) 两半顶 1.06 / 0.84，盖石 0.62~1.46，盖石顶环比两半小，
         平视时最高的是一条斜脊，不是两张台面；
      4) 裂隙楔石高度压到 0.72 以下，不再戳出盖石形成鱼鳍；
      5) 总高 -0.30 ~ 约 1.70 m，高宽比约 1.08（原 0.84）。

    2026-12-14 石材优化轮：两半改 `_ring_band`（腰环外鼓、顶环收 0.64），
    中缝靠「两环偏航相反 + 左高右低」形成，盖石压顶成斜脊；包围盒锁死不变。
    """
    rng = random.Random(seed)
    b = Q.QB()
    # 左半（主，≈55%）：腰环外鼓 1.06、顶环 0.66，朝 -X 倾 5°
    _ring_band(b, -0.40, 0.06, -0.30, 1.10, 0.46, 0.74, 0.12, rng, C_STONE_W,
               seg=8, profile=((0.00, 1.00), (0.26, 1.06), (0.58, 0.98), (1.00, 0.66)),
               twist=0.30, drift=0.045, lean=(-0.10, 0.05), jag=0.10,
               top_var=0.13, cry=0.20, base_k=0.89)
    # 右半（次，≈30%）：低 0.16 m、反手扭 -0.30，中缝因此错开 6 cm
    _ring_band(b, 0.40, -0.06, -0.30, 0.94, 0.44, 0.70, -0.10, rng,
               sh(C_STONE_W, 0.96), seg=8,
               profile=((0.00, 1.00), (0.30, 1.05), (0.62, 0.96), (1.00, 0.62)),
               twist=-0.32, drift=0.040, lean=(0.10, -0.05), jag=0.10,
               top_var=0.12, cry=0.22, base_k=0.90)
    # 盖石（≈12%）：偏心压在中缝右前，顶 1.44，收 0.56 → 平视看到一条斜脊
    cr, crec = _ring_band(b, 0.02, -0.12, 0.58, 1.44, 0.40, 0.32, 0.42, rng,
                       sh(C_STONE_W, 1.04), seg=6,
                       profile=((0.00, 1.00), (0.40, 0.98), (1.00, 0.56)),
                       twist=0.40, drift=0.035, lean=(0.16, 0.12), jag=0.13,
                       top_var=0.15, cry=0.24, base_k=0.92)
    # 前后楔石：收住长轴两端（顶面收口 0.55，不做竖直薄板）
    hexa(b, block_pts(-0.76, -0.20, -0.30, 0.30, 0.28, 0.24, 0.60, rng,
                      jag=0.34, top=0.78), sh(C_STONE_W_D, 1.08))
    hexa(b, block_pts(0.74, -0.18, -0.30, 0.26, 0.26, 0.24, -0.50, rng,
                      jag=0.34, top=0.78), sh(C_STONE_W, 1.06))
    # 苔藓：盖石顶一小片 + 左半肩部一小片（两块不连成一条绿带）
    _moss_paint(b, cr, crec, rng, (0, 2), drop=2)
    _fit_bbox(b, xr=(-0.980, 0.980), yr=(-0.300, 1.490), zr=(-0.840, 0.840))
    return b, "qt_rock_b"


def build_rock_c(seed=37):
    """堆叠巨石：主块 70% + 次块 20% + 碎石 10%，三块互成 20°。

    2026-11-07 R-03 重做（盲评：方箱加浅色平板、中间有接缝，读成纸箱或垃圾桶）：
      1) 删掉原来的「石脉」水平亮板和顶部小盖板 —— 那两块平板就是纸箱的封口带；
      2) 改成 2 块有体量的岩体拼合：主块 1.35 × 0.95 × 0.85 m（体积 70%），
         次块 0.72 × 0.60 × 0.60 m（体积 20%）绕竖轴错开 21° 压在顶后，
         两块顶面高差 0.40 m；碎石 10% 散在脚边；
      3) 最宽方向水平放置（1.35 宽 > 0.95 高），不再是「立石」；
      4) 八棱台本身即倒角：主块单边切角 5.1 cm、次块（seg=6）4.8 cm，顶部用
         `_fractured_mass` 的参差断裂面收口，没有 90° 的顶棱；
      5) 底部埋 0.25 m（`min.y = -0.25`）。

    2026-12-14 石材优化轮：`rocks/mossy` 就挂这一件（低地 44% 权重），所以这一轮
    把它做成**苔石本体**：主瓣低楔 + 肩瓣 + 两片碎屑；苔藓走 `_moss_cap`
    ——顶面薄壳（三档明度）+ 外沿厚度唇 + 前侧（列 2~5）溢流到腰环的锯齿下缘，
    覆盖面积约占可见顶面 60%，边缘是一条碎边而不是一条直线。包围盒锁死不变。
    """
    rng = random.Random(seed)
    b = Q.QB()
    # 主瓣（≈70%）：低楔，腰环 1.02、顶环 0.52，前低后高（lean 朝 +Z）
    mr, mrec = _ring_band(b, 0.0, 0.0, -0.25, 0.70, 0.70, 0.76, 0.10, rng, C_STONE_W,
                       seg=8, profile=((0.00, 1.00), (0.24, 1.02), (0.56, 0.94),
                                       (1.00, 0.52)),
                       twist=0.26, drift=0.040, lean=(0.04, 0.10), jag=0.12,
                       top_var=0.15, cry=0.24, base_k=0.88)
    # 肩瓣（≈22%）：偏右后、探出主瓣 0.14 m，顶 1.08 —— 读作「一块带肩的苔石」
    sr, srec = _ring_band(b, 0.44, 0.16, 0.38, 1.08, 0.40, 0.36, 0.47, rng,
                       sh(C_STONE_W, 1.05), seg=6,
                       profile=((0.00, 1.00), (0.42, 0.96), (1.00, 0.52)),
                       twist=-0.30, drift=0.030, lean=(-0.03, 0.05), jag=0.13,
                       top_var=0.15, cry=0.26, base_k=0.90)
    # 碎屑（≈8%）：两片收住落地线，同色、顶面收口
    for i in range(2):
        a = 1.1 + i * 2.3 + rng.uniform(-0.2, 0.2)
        r = rng.uniform(0.62, 0.80)
        s = rng.uniform(0.14, 0.18)
        hexa(b, block_pts(math.cos(a) * r, math.sin(a) * r * 0.92, -0.10, s * 0.90,
                          s * 1.25, s * 0.95, a, rng, jag=0.34, top=0.80),
             sh(C_STONE_W, 0.92))
    # 苔藓：主瓣顶整片 + 前侧顺壁下挂 1.6 个环距（覆盖到腰环，读作「整块石头长了苔」），
    # 肩瓣顶再压一片小的，两片在轮廓上断开、不连成一条绿带
    _moss_paint(b, mr, mrec, rng, (2, 5), drop=3)
    _moss_paint(b, sr, srec, rng, (0, 2), drop=2)
    _fit_bbox(b, xr=(-0.830, 0.830), yr=(-0.250, 1.120), zr=(-0.870, 0.870))
    return b, "qt_rock_c"


def rot_block(b, cx, cy, cz, rx, ry, rz, yaw, pitch, roll, col, rng, jag=0.12):
    """任意三轴旋转的块石：8 角点 → 6 四边形，逐面按明度分三档。

    比 hexa/block_pts 多出 pitch/roll 两个自由度——碎石坡要「每块都歪着」
    才不像一摞盒子；逐面 face_shade 与 hexa 完全一致，风格不跑。
    """
    cs, sn = math.cos(yaw), math.sin(yaw)
    cp, sp = math.cos(pitch), math.sin(pitch)
    cr, sr = math.cos(roll), math.sin(roll)
    pts = []
    for (sx, sy, sz) in ((-1, -1, -1), (1, -1, -1), (1, 1, -1), (-1, 1, -1),
                         (-1, -1, 1), (1, -1, 1), (1, 1, 1), (-1, 1, 1)):
        lx = rx * sx * (1.0 + rng.uniform(-jag, jag))
        ly = ry * sy * (1.0 + rng.uniform(-jag, jag))
        lz = rz * sz * (1.0 + rng.uniform(-jag, jag))
        x1 = lx * cr - ly * sr
        y1 = lx * sr + ly * cr
        x2 = x1 * cp - lz * sp
        z2 = x1 * sp + lz * cp
        pts.append((cx + x2 * cs - z2 * sn, cy + y1, cz + x2 * sn + z2 * cs))
    v = [b.v(*p) for p in pts]
    faces = [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4),
             (3, 7, 6, 2), (0, 4, 7, 3), (1, 2, 6, 5)]
    for f, k in zip(faces, (0.72, 1.00, 1.20, 0.86, 1.30, 0.64)):
        b.quad(v[f[0]], v[f[1]], v[f[2]], v[f[3]], sh(col, k))


def _mass_soft(b, cx, cz, y0, y1, rx, rz, yaw, col, rng, seg=8,
               top_var=0.16, jag=0.09, inner=0.18, lean=(0.0, 0.0),
               taper=1.0, bulge=1.045, chamfer=0.030, waist=True):
    """`_fractured_mass` 的 B 档（剪影软化）版本：多一圈腰环 + 顶棱倒角。

    * 侧壁拆成 底→腰→肩 两段：腰环外扩 4.5% 且 y 有 ±3.5% 的抖动，
      原来那条 0.9~1.2 m 的笔直竖棱断成两段带弧的短边；
    * 顶部不再是一条棱直接翻到断口面：在 y1−3 cm 处留一圈满径环，
      再收到 0.94·taper 的顶环 —— 3 cm 高、1.5~4 cm 深的倒角带；
    * 顶面仍是 8 片参差断口 + 中心封口，色阶公式原样沿用。

    每块 +2 圈（腰环 + 倒角环）= +4·seg tri（8 棱 +32 / 6 棱 +24）。
    waist=False 是「半 B」：只保留顶棱倒角、不加腰环，每块 +2·seg tri（8 棱 +16）。
    """
    cs, sn = math.cos(yaw), math.sin(yaw)
    span = y1 - y0
    ym = y0 + span * 0.52
    # 每列只抽一次 jag（与基线一致）：各环共用同一个径向抖动，
    # 竖棱才对得齐、bbox 也只在腰环那 2% 上变一点。
    cols_j = [(i / seg * math.tau, 1.0 + rng.uniform(-jag, jag))
              for i in range(seg)]
    rings = []
    band_spec = [(y0, 1.00, 0.0), (ym, bulge, 0.035), (y1 - chamfer, taper, 0.0)]
    if not waist:
        band_spec = [band_spec[0], band_spec[2]]
    for (yy, sc, jit) in band_spec:
        # lean 按高度比例分摊到每一环：基线是「一圈墙从底直接斜到顶」，
        # 若只有顶环吃 lean，倒角带就变成一块 3 cm 高、20 cm 宽的几乎水平的
        # 薄檐 —— 剪影上是一根横着翘出去的尖刺，比原版更硬。
        t = max(0.0, min(1.0, (yy - y0) / span))
        lx0, lz0 = lean[0] * t, lean[1] * t
        row = []
        for i, (a, jr) in enumerate(cols_j):
            lx, lz = math.cos(a) * rx * jr * sc, math.sin(a) * rz * jr * sc
            if jit:
                sc2 = 1.0 + rng.uniform(-0.02, 0.02)
                lx, lz = lx * sc2, lz * sc2
            dy = rng.uniform(-jit, jit) * span if jit else 0.0
            row.append(b.v(cx + lx0 + cs * lx - sn * lz, yy + dy,
                           cz + lz0 + sn * lx + cs * lz))
        rings.append(row)
    # 顶环：参差顶边 + lean 偏移 + 倒角内收 6%
    raw = []
    for i, (a, jr) in enumerate(cols_j):
        jr_t = 1.0 + (jr - 1.0) * 0.55
        lx = math.cos(a) * rx * jr_t * taper * 0.94
        lz = math.sin(a) * rz * jr_t * taper * 0.94
        raw.append((lx, lz, y1 + rng.uniform(-top_var, top_var) * 0.75))
    tyv = [r[2] for r in raw]
    limit = 0.11
    for _ in range(6):
        for i in range(seg):
            j, k = (i + 1) % seg, (i - 1) % seg
            hi = max(tyv[j], tyv[k]) - limit
            lo = min(tyv[j], tyv[k]) + limit
            tyv[i] = min(max(tyv[i], lo), hi)
    # 下界：顶环必须仍高于肩环（y1−chamfer）。压坡时若整圈被压到肩环以下，
    # 侧壁最后一段就成了倒扣的漏斗、顶盖落到边沿之下 —— 俯视会直接看进空腔。
    floor_y = y1 - chamfer + 0.020
    tyv = [max(v, floor_y) for v in tyv]
    top, tops = [], []
    for i in range(seg):
        lx, lz, _ = raw[i]
        ty = tyv[i]
        top.append(b.v(cx + lean[0] + cs * lx - sn * lz, ty,
                       cz + lean[1] + sn * lx + cs * lz))
        tops.append(ty)
    rings.append(top)
    # 侧壁：按朝向取明度（沿用 revolve 的 0.74~1.24 公式）
    last_band = len(rings) - 2
    for band in range(len(rings) - 1):
        lo, hi = rings[band], rings[band + 1]
        for i in range(seg):
            j = (i + 1) % seg
            a = (i + 0.5) / seg * math.tau
            lit = 0.74 + 0.50 * (0.5 + 0.5 * math.cos(a - 3.927))
            if band == last_band:
                lit = min(1.24, lit + 0.12)   # 倒角面朝上，亮一档
            b.quad(lo[i], hi[i], hi[j], lo[j], sh(col, lit))
    # 顶盖中心抬到整圈最高点之上 3.5 cm：倒角带把顶边压成了一圈略高的"唇"，
    # 若盖心只比平均高一点，太阳会从唇上把阴影投到盖面上，俯视读成一个凹坑。
    cy = max(tops) + 0.035
    ctr = []
    for i in range(seg):
        a = i / seg * math.tau
        ctr.append(b.v(
            cx + lean[0] + cs * math.cos(a) * rx * inner * taper
            - sn * math.sin(a) * rz * inner * taper,
            cy,
            cz + lean[1] + sn * math.cos(a) * rx * inner * taper
            + cs * math.sin(a) * rz * inner * taper))
    for i in range(seg):
        j = (i + 1) % seg
        k = 0.86 + 0.42 * (0.5 + 0.5 * math.cos((i + 0.5) / seg * math.tau - 3.927))
        b.quad(top[i], top[j], ctr[j], ctr[i], sh(col, k))
    ccx = sum(b.pos[v][0] for v in ctr) / seg
    ccy = sum(-b.pos[v][1] for v in ctr) / seg
    ccz = sum(b.pos[v][2] for v in ctr) / seg
    ci = b.v(ccx, ccz, ccy)
    for i in range(0, seg, 2):
        b.quad(ci, ctr[(i + 2) % seg], ctr[(i + 1) % seg], ctr[i],
               sh(col, 0.72))


def _fractured_mass(b, cx, cz, y0, y1, rx, rz, yaw, col, rng,
                    seg=8, top_var=0.16, jag=0.09, inner=0.18, lean=(0.0, 0.0),
                    taper=1.0, soft=True):
    """厚实整块岩体：八棱侧壁 + 参差顶环 + 8 片不同倾角的断裂顶面。

    2026-11-07 R-01：旧 cliff_slab 是 5 片 8~12 cm 的薄板立着、顶边水平切平，
    2.7 m 的崖体读成「五块夹板」。这里改成一个有体量的整块：
      * 侧壁逐面按朝向取明度（沿用 revolve 的 0.74~1.24），读得出前后厚度；
      * 顶环每个顶点独立起伏 ±top_var → 顶边不再是一条水平线；
      * 顶面从参差顶环收到中心小八边形，8 片各自倾角不同 = 断裂面，
        完全替代原来 `block_pts(top=1.0)` 的水平封顶；
      * lean 把顶环整体平移 → 斜插的次岩体（顶部错开，读作被顶起来的岩板）。
    2026-11-08 S5：新增 taper（顶环水平半径系数）。0.72 的收分让侧壁变成
    有坡度的崖面，而不是一圈垂直的八棱柱立面。

    soft=True（2026-11-08 B 档默认）：走 `_mass_soft`（腰环 + 顶棱倒角），每块 +16 tri。
    scree_pile 预算 388/400，显式传 soft=False 停在 A 单档。
    """
    if soft:
        _mass_soft(b, cx, cz, y0, y1, rx, rz, yaw, col, rng, seg=seg,
                   top_var=top_var, jag=jag, inner=inner, lean=lean, taper=taper)
        return
    cs, sn = math.cos(yaw), math.sin(yaw)
    lo, hi, tops = [], [], []
    for i in range(seg):
        a = i / seg * math.tau
        jr = 1.0 + rng.uniform(-jag, jag)
        lx, lz = math.cos(a) * rx * jr, math.sin(a) * rz * jr
        ty = y1 + rng.uniform(-top_var, top_var)
        lo.append(b.v(cx + cs * lx - sn * lz, y0, cz + sn * lx + cs * lz))
        hx, hz = cs * lx * taper - sn * lz * taper, sn * lx * taper + cs * lz * taper
        hi.append(b.v(cx + lean[0] + hx, ty, cz + lean[1] + hz))
        tops.append(ty)
    for i in range(seg):
        j = (i + 1) % seg
        a = (i + 0.5) / seg * math.tau
        lit = 0.74 + 0.50 * (0.5 + 0.5 * math.cos(a - 3.927))
        b.quad(lo[i], hi[i], hi[j], lo[j], sh(col, lit))
    cy = sum(tops) / seg + 0.015
    ctr = []
    for i in range(seg):
        a = i / seg * math.tau
        ctr.append(b.v(cx + lean[0] + cs * math.cos(a) * rx * inner * taper - sn * math.sin(a) * rz * inner * taper,
                       cy,
                       cz + lean[1] + sn * math.cos(a) * rx * inner * taper + cs * math.sin(a) * rz * inner * taper))
    for i in range(seg):
        j = (i + 1) % seg
        k = 0.86 + 0.42 * (0.5 + 0.5 * math.cos((i + 0.5) / seg * math.tau - 3.927))
        b.quad(hi[i], hi[j], ctr[j], ctr[i], sh(col, k))
    # 中心小八边形封口（2026-11-08 复核 N4）。原来 hi→ctr 只是一圈环带，
    # ctr 围出的中心八边形是**敞口**：5 块岩体在 1_top 各留下一个直径 1.5~3%
    # 的深褐圆面（≈#5B4A32），实际是透过洞口看到的内壁/背景。这里用 4 个 quad
    # 把 ctr 扇到中心点封上，中心与环点同高（不再抬高 8 mm：抬高会在
    # 正中聚出一个亮点，放大后又是一枚小圆斑）。
    # 颜色取 sh(col, 0.72)：封口面接近水平、受光比周围倾斜断口面足得多，
    # 实测 1.02 → 203、0.86 → 192、0.78 → 185，周围断口面 171~178；
    # 0.72 才压回同一明度，不读成「石尖上贴了一枚浅色圆片」。
    # 每块 +4 quad = +8 tri。
    ccx = sum(b.pos[v][0] for v in ctr) / seg
    ccy = sum(-b.pos[v][1] for v in ctr) / seg
    ccz = sum(b.pos[v][2] for v in ctr) / seg
    ci = b.v(ccx, ccz, ccy)
    # 绕序：导出时 z 轴取反（Blender Z-up → glTF Y-up），模型坐标里算出来的
    # 「逆时针」到 glTF 里正好反过来。这里用 (中心, i+2, i+1, i) 才是朝外的
    # 那一侧；用 (i, i+1, i+2, 中心) 会被背面剔除，洞口看到暗腔。
    # 每个 quad 盖两个扇区（i→i+1→i+2），8 棱共 4 块，不留缝。
    for i in range(0, seg, 2):
        b.quad(ci, ctr[(i + 2) % seg], ctr[(i + 1) % seg], ctr[i], sh(col, 0.72))


def build_cliff_slab(seed=83):
    """崖壁露头：3 块有体量的岩体叠成有收分的崖柱 + 4 块基脚碎石。

    2026-11-07 R-01 重做（盲评：5 块 8~12 cm 薄板立着、顶边水平切平、两块几乎共面，
    2.7 m 的悬崖完全读成夹板）。这一版：
      1) 只有 2 块主岩体：主块 1.6 × 1.75 × 0.8 m（半宽 0.80 / 0.40）立在地面，
         次块 0.9 × 0.7 × 0.5 m 转 20°、从主块后上方斜插出去（顶端错开 0.14 m）；
         厚度比 0.8 : 1.75 = 1 : 2.2，远厚于 1 : 6 的薄板线；
      2) 顶面由 `_fractured_mass` 的 8 片参差断裂面代替水平切平；
      3) 底部埋 0.15 m（`min.y = -0.15`），基脚碎石压住接触线；
      4) 同一石材只用两级明度：主岩体 `C_STONE_W`、碎石 `C_STONE_W_D`。

    2026-11-08 S5 改版（盲评：草地上的崖壁件像纸箱 —— 侧壁是一圈垂直八棱面、
    顶面三片水平大平面）：
      1) 主岩体加 taper=0.72 的上部收分，侧壁变成有坡的崖面而不是直立箱壁；
      2) 原「次岩体」拆成中层（1.38~2.16，转 30°、顶环错 0.14 m）与顶块
         （2.00~2.52，反向转 -19°、收分到 0.62）两截，三层各自不同倾角；
      3) 总高 -0.15 ~ 2.62 m（原 1.96），高宽比 1.55（原 0.93）。

    2026-12-14 石材优化轮：三层改 `_ring_band`（腰环外鼓 + 肩环收 + 逐层扭转），
    中缝是折线不是一圈竖壁；包围盒锁死 x[-0.88,0.88] y[-0.15,2.55] z[-0.55,0.55]。
    """
    rng = random.Random(seed)
    b = Q.QB()
    # 主柱（≈62%）：1.6 宽 × 1.87 高 × 0.88 深，腰环 1.05、肩环 0.90、顶环 0.72
    _ring_band(b, 0.0, 0.0, -0.15, 1.72, 0.80, 0.44, 0.10, rng, C_STONE_W,
               seg=8, profile=((0.00, 1.00), (0.20, 1.05), (0.48, 1.00),
                               (0.76, 0.90), (1.00, 0.72)),
               twist=0.20, drift=0.045, lean=(0.05, 0.04), jag=0.08,
               top_var=0.10, cry=0.18, base_k=0.90)
    # 中层（≈26%）：错开 30°、顶部再错 0.10 m，把单根柱子断成两截
    _ring_band(b, 0.14, 0.08, 1.40, 2.24, 0.52, 0.34, 0.52, rng, C_STONE_W,
               seg=8, profile=((0.00, 1.00), (0.36, 1.03), (0.72, 0.92), (1.00, 0.70)),
               twist=0.28, drift=0.035, lean=(0.10, 0.10), jag=0.10,
               top_var=0.11, cry=0.20, base_k=0.92)
    # 顶块（≈12%）：反向倾 -19°、再收 0.56，顶端 2.55
    _ring_band(b, -0.05, -0.06, 2.10, 2.55, 0.36, 0.26, -0.34, rng,
               sh(C_STONE_W, 1.05), seg=6,
               profile=((0.00, 1.00), (0.44, 0.96), (1.00, 0.56)),
               twist=-0.34, drift=0.030, lean=(0.06, -0.04), jag=0.13,
               top_var=0.13, cry=0.24, base_k=0.93)
    # 基脚碎石：约 10% 体量，压住岩体与地面的接缝（只在前后两侧，保住左右的长轴剪影）
    for i in range(4):
        a = (0.6 if i % 2 == 0 else math.pi - 0.6) + (0.55 if i > 1 else 0.0)
        r = rng.uniform(0.52, 0.68)
        s = rng.uniform(0.13, 0.19)
        rot_block(b, math.cos(a) * r, s * 0.40, math.sin(a) * r * 0.86,
                  s * rng.uniform(1.3, 1.7), s * 0.78, s * rng.uniform(0.9, 1.2), a,
                  rng.uniform(-0.3, 0.3), rng.uniform(-0.25, 0.25),
                  C_STONE_W_D, rng, jag=0.24)
    # 这里不放苔痕：顶面本身就是断裂面，贴苔会悬在断口边读成「挂了一块绿牌子」。
    _fit_bbox(b, xr=(-0.880, 0.880), yr=(-0.150, 2.550), zr=(-0.550, 0.550))
    return b, "qt_cliff_slab"


def build_scree_pile(seed=89):
    """碎石坡堆：14 块由大到小叠成锥，占地 2.1 m、高 1.8 m。

    旧版 11 块大小接近（r 0.18~0.28）且全是冷紫色，读成「一摞骰子」。
    这一版按真实碎石坡的粒度级配：底部 4 块大、腰部 6 块中、顶上 4 块碎屑，
    色族统一到暖石，只靠明暗与旋转区分。

    2026-11-08 S5 改版（盲评：草地上的碎石坡像纸箱 —— 2.78 m 宽只有 1.25 m 高，
    顶上 4 块接近水平的方盒）：
      1) 占地收到 2.1 m，顶高 1.24 → 1.78（高宽比 0.85，原 0.45）；
      2) 底部 4 块加高到半高 0.42（原 0.34），坡脚因此有厚度；
      3) 顶部 4 块倾角上限 0.5 → 0.75 rad，大面不再水平朝上；
      4) 新增顶石（半宽 0.13/0.20，中心 1.52），把锥尖补完。

    2026-12-14 石材优化轮：真的按「粒度级配」重排 —— 坡脚 4 块大渣用
    `_ring_band`（三环、顶环 0.58，逐块偏航/倾角不同），腰部 5 块中渣用
    `rot_block` 三轴歪放，坡顶 1 块锥尖 + 5 块碎屑，另加 1 块锚石压接触线；
    锥尖顶面挂一小片苔。包围盒锁死 x±1.091 y[-0.08,1.745] z±1.235。
    """
    rng = random.Random(seed)
    b = Q.QB()
    tones = (C_STONE_W_D, C_STONE_W, C_STONE_W_L)
    # 主体（≈55%）：一座**整块**的低锥堆（不是九块分开放 —— 分开摆会在坡面上
    # 留出一圈圈透地缝，俯视读作「摆了一地石头」）。四环立骨，顶环 0.42、顶边
    # 起伏 0.18，坡面因此是碎断口。
    rings, recs = _ring_band(b, 0.0, 0.0, -0.08, 1.70, 0.88, 0.94, 0.20, rng,
                             C_STONE_W, seg=8,
                             profile=((0.00, 1.00), (0.22, 1.02), (0.50, 0.86),
                                      (0.76, 0.66), (1.00, 0.42)),
                             twist=0.26, drift=0.055, lean=(0.04, 0.03), jag=0.15,
                             top_var=0.18, cry=0.26, base_k=0.88)
    # 坡脚 6 块大渣（≈35%）：一半埋进主堆，把锥面切成不规则的台阶，
    # 同时把占地撑到 2.18 × 2.47（ROCK_RADIUS / ROCK_BBOX 的既有值）
    for i in range(6):
        a = i * math.tau / 6.0 + rng.uniform(-0.18, 0.18)
        rr = rng.uniform(0.80, 0.98)
        rx = rng.uniform(0.40, 0.50)
        rz = rx * rng.uniform(0.82, 0.94)
        hy = rng.uniform(0.28, 0.42)
        cy = rng.uniform(0.26, 0.46)
        _ring_band(b, math.cos(a) * rr, math.sin(a) * rr, cy - hy, cy + hy,
                   rx, rz, rng.uniform(0.0, math.tau), rng, tones[i % 3], seg=6,
                   profile=((0.00, 1.00), (1.00, 0.68)),
                   twist=rng.uniform(-0.36, 0.36), drift=0.045,
                   lean=(rng.uniform(-0.06, 0.06), rng.uniform(-0.06, 0.06)),
                   jag=0.17, top_var=0.16, cry=0.26, base_k=0.86)
    # 坡面 4 片碎渣（≈10%）：半埋在主堆上，碎边不规则但不悬空
    for i in range(4):
        a = rng.uniform(0.0, math.tau)
        rr = rng.uniform(0.18, 0.50)
        s = rng.uniform(0.13, 0.19)
        yy = 1.30 - rr * 0.85 + rng.uniform(-0.06, 0.06)
        hexa(b, block_pts(math.cos(a) * rr, math.sin(a) * rr, yy - s * 0.5,
                          yy + s * 0.35, s * 1.25, s, a, rng, jag=0.34, top=0.80),
             tones[(i + 1) % 3])
    # 锚石：坡脚一块扁长石横卧，压住整堆的接触线
    hexa(b, block_pts(-0.30, 0.86, -0.04, 0.30, 0.52, 0.30, 0.42, rng,
                      jag=0.24, top=0.80), sh(C_STONE_W_D, 0.94))
    # 矿渣堆不整片盖苔（整片盖会把锥堆读成一座绿色小丘），只给顶面两列点苔
    for qi in (recs["cap"][0], recs["cap"][1], recs["cap"][2]):
        _repaint(b, qi, C_LICHEN, C_STONE_W)
    _fit_bbox(b, xr=(-1.091, 1.091), yr=(-0.080, 1.745), zr=(-1.235, 1.235))
    return b, "qt_scree_pile"


def build_rock_d(seed=97):
    """高角砾（`rocks/crag`，2026-12-14）：山脊 / 雪线的竖高剪影。

    2.20 × 3.30 × 1.80，底面 -0.30、顶 3.00。旧件是 8 棱柱上下两截，
    这一版用 `_ring_band` 六环立骨：腰环外鼓、肩环 0.94、顶环 0.56，
    逐环扭转 0.34 rad 并整体朝 -X/-Z 倾 → 侧棱是折线，读作被抬起的岩脊；
    上段岩块反手转、偏后错位，顶针再收 0.44，避免「一根方尖柱」。
    """
    rng = random.Random(seed)
    b = Q.QB()
    # 主柱（≈72%）：六环，0.16/0.40 处外鼓，0.84 收肩
    _ring_band(b, 0.0, 0.0, -0.30, 2.42, 0.74, 0.58, 0.12, rng, C_STONE_W,
               seg=8, profile=((0.00, 1.00), (0.16, 1.06), (0.40, 1.02),
                               (0.64, 0.94), (0.84, 0.78), (1.00, 0.56)),
               twist=0.36, drift=0.050, lean=(0.16, -0.12), jag=0.09,
               top_var=0.10, cry=0.18, base_k=0.88)
    # 上段（≈20%）：反手转、右后探出主柱 0.2 m，**下部埋进主柱**（1.70 起），顶 2.80
    _ring_band(b, 0.46, 0.14, 1.70, 2.80, 0.42, 0.34, 0.62, rng,
               sh(C_STONE_W, 1.03), seg=6,
               profile=((0.00, 1.00), (0.40, 0.96), (1.00, 0.52)),
               twist=-0.40, drift=0.035, lean=(0.10, 0.08), jag=0.12,
               top_var=0.12, cry=0.22, base_k=0.91)
    # 顶针（≈5%）：再收 0.44，往 -X 反倾，底部压进主柱顶（2.26），顶端 3.00
    _ring_band(b, -0.10, -0.02, 2.26, 3.00, 0.24, 0.20, -0.30, rng,
               sh(C_STONE_W, 1.06), seg=6,
               profile=((0.00, 1.00), (0.46, 0.90), (1.00, 0.44)),
               twist=-0.30, drift=0.025, lean=(-0.05, 0.03), jag=0.14,
               top_var=0.13, cry=0.26, base_k=0.93)
    # 坡脚碎石（≈3%）：沿 -Z 侧压住接触线，不绕一整圈（保住竖高剪影）
    for i in range(3):
        a = 0.9 + i * 0.85 + rng.uniform(-0.2, 0.2)
        r = rng.uniform(0.58, 0.74)
        s = rng.uniform(0.13, 0.17)
        hexa(b, block_pts(math.cos(a) * r, math.sin(a) * r * 0.92, -0.16, s * 0.8,
                          s * 1.15, s * 0.95, a, rng, jag=0.34, top=0.80),
             C_STONE_W_D)
    # 雪线件不挂苔：雪盖按面法线走 shader，贴苔会在雪面上一块绿斑
    _fit_bbox(b, xr=(-1.100, 1.100), yr=(-0.300, 3.000), zr=(-0.900, 0.900))
    return b, "qt_rock_d"


def build_rock_e(seed=101):
    """平顶岩台（`rocks/block`，2026-12-14）：低地平顶角砾，2.10 × 1.27 × 1.70。

    旧件是「一块圆饼压一块方糖」。这一版：主台用 `_ring_band` 四环，顶环收到
    0.88 但顶边逐点起伏 0.10（断口不是水平面）；台上再压一块反手转的上台，
    偏右前错位 0.36 m，把本来正对镜头的大平台切成两阶；脚边两块碎屑收线。
    """
    rng = random.Random(seed)
    b = Q.QB()
    # 主台（≈64%）：低而宽，seg=7（奇数棱，避免正圆），顶环 0.78 + 顶边起伏 0.16
    # —— 顶面是「断开的石板」，不是一块圆桌面
    _ring_band(b, 0.0, 0.0, -0.22, 0.64, 0.94, 0.72, 0.16, rng, C_STONE_W,
               seg=8, profile=((0.00, 1.00), (0.42, 1.02),
                               (0.74, 0.94), (1.00, 0.78)),
               twist=0.22, drift=0.050, lean=(0.04, 0.03), jag=0.12,
               top_var=0.16, cry=0.30, base_k=0.89)
    # 上台（≈26%）：反手转 -20°、右前探出主台 0.2 m，顶 0.98，把平台断成两阶
    _ring_band(b, 0.52, -0.28, 0.36, 0.98, 0.46, 0.40, -0.35, rng,
               sh(C_STONE_W, 1.04), seg=6,
               profile=((0.00, 1.00), (0.46, 0.98), (1.00, 0.62)),
               twist=-0.35, drift=0.030, lean=(-0.04, 0.05), jag=0.13,
               top_var=0.15, cry=0.28, base_k=0.91)
    # 断块（≈6%）：压在左后肩，斜 12°，把大平台再切一刀
    hexa(b, block_pts(-0.52, 0.34, 0.34, 0.72, 0.40, 0.34, 0.7, rng,
                      jag=0.26, top=0.78, lean=(0.10, 0.06)),
         sh(C_STONE_W, 1.02))
    # 碎屑（≈4%）：两块，同色，收住落地线
    for i in range(2):
        a = 2.1 + i * 2.0 + rng.uniform(-0.25, 0.25)
        r = rng.uniform(0.72, 0.90)
        s = rng.uniform(0.14, 0.18)
        hexa(b, block_pts(math.cos(a) * r, math.sin(a) * r * 0.88, -0.12, s * 0.86,
                          s * 1.20, s * 0.95, a, rng, jag=0.34, top=0.80),
             sh(C_STONE_W, 0.94))
    _fit_bbox(b, xr=(-1.050, 1.050), yr=(-0.220, 1.050), zr=(-0.850, 0.850))
    return b, "qt_rock_e"


# ══════════════════════════════════════════════════════════════════
# 矿石：铁（锈红晶柱）/ 煤（近黑低块）
#
# 2026-12-14：这两件在原仓库里**没有生成器**（assets/quad 有 GLB、world_gen 有
# rocks/iron_ore / rocks/coal_ore 别名和 _place_ores 分布，但 quad-procedural
# 里查不到对应 build 函数）。这一版按同一套四边面契约补上源：
#   · 外壳都是普通暖石环带（与石族同一骨架），矿只长在壳上；
#   · 颜色不新增色板条目，全部由 C_POT_D / C_STONE_W_D 经 sh() 派生（见色板块）；
#   · 包围盒逐轴沿用 ROCK_BBOX / ROCK_RADIUS 的既有值，world_gen 不用改一行。
# ══════════════════════════════════════════════════════════════════
def _repaint(b, qi, col, base_col):
    """把某个面换到另一族色，但保留它的朝向明度（色块分离不丢）。"""
    a, bb, c, d, old, uv = b.q[qi]
    l = (old[0] / base_col[0]) if base_col[0] else 1.0
    b.q[qi] = (a, bb, c, d, sh(col, min(1.45, l)), uv)


def build_iron_ore(seed=211):
    """铁矿露头：暖石壳 + 4 根锈红晶柱 + 壳面锈染，1.70 × 1.43 × 1.56。

    2026-12-14：原仓库没有这一件的生成器（只有 GLB 与 world_gen 别名）。
    这一版不再用「贴片」表现锈——贴片在低模上就是一块翘起来的板；
    改成**把壳的若干面染成锈色**（保留朝向明度），锈是「渗在石头里」的；
    晶柱加粗到 0.14~0.20 半径、收分 0.30（不做牙齿状尖刺），四根高低错落。
    """
    rng = random.Random(seed)
    b = Q.QB()
    base = sh(C_STONE_W, 0.98)
    _, hrec = _ring_band(b, 0.0, 0.0, -0.18, 0.76, 0.78, 0.66, 0.10, rng, base,
                         seg=8, profile=((0.00, 1.00), (0.28, 1.04),
                                         (0.62, 0.96), (1.00, 0.66)),
                         twist=0.26, drift=0.050, lean=(0.05, -0.04), jag=0.13,
                         top_var=0.14, cry=0.24, base_k=0.88)
    # 锈染：靠上两带的约 40% 的面，两档锈红交替
    for k in (len(hrec["side"]) - 1, len(hrec["side"]) - 2):
        for i in range(8):
            if rng.random() < 0.32:
                _repaint(b, hrec["side"][k][i],
                         C_IRON if (i + k) % 2 else C_IRON_D, base)
    # 4 根晶柱：粗、矮、外倾不同；seg=4/5 交替，避免同款栅栏
    for i, (x, z, y0, y1, r, tw, sg) in enumerate(
            ((-0.30, -0.22, 0.50, 1.25, 0.165, 0.22, 4),
             (0.12, -0.30, 0.46, 1.05, 0.125, -0.16, 4),
             (0.34, 0.14, 0.52, 1.16, 0.140, 0.30, 4),
             (-0.06, 0.26, 0.48, 0.95, 0.110, -0.26, 4))):
        _ring_band(b, x, z, y0, y1, r, r * 0.88, tw, rng,
                   C_IRON_L if i % 2 == 0 else C_IRON, seg=sg,
                   profile=((0.00, 1.00), (0.52, 0.88), (1.00, 0.30)),
                   twist=tw * 0.7, drift=0.008, lean=(tw * 0.10, 0.0), jag=0.15,
                   top_var=0.10, cry=0.24, base_k=0.84)
    # 碎屑：两块，石色，收住落地线
    for i in range(2):
        a = 1.4 + i * 2.6 + rng.uniform(-0.3, 0.3)
        r = rng.uniform(0.66, 0.82)
        s = rng.uniform(0.12, 0.16)
        hexa(b, block_pts(math.cos(a) * r, math.sin(a) * r * 0.9, -0.14, s * 0.62,
                          s * 1.20, s * 0.98, a, rng, jag=0.32, top=0.92),
             sh(C_STONE_W, 0.94))
    _fit_bbox(b, xr=(-0.850, 0.850), yr=(-0.180, 1.250), zr=(-0.780, 0.780))
    return b, "qt_iron_ore"


def build_coal_ore(seed=223):
    """煤矿露头：低矮近黑岩块 + 煤面 + 石色碎块，1.76 × 1.28 × 1.56。

    2026-12-14：原仓库没有生成器。旧 GLB 是「深色顶冠压在浅石壳上」，
    低模下读成一顶帽子；这一版把**壳体本身**做成煤（近黑 C_COAL 族），
    再把 3~4 个面染回暖石做「夹石」，脚边三块石色碎屑给出明暗对比。
    """
    rng = random.Random(seed)
    b = Q.QB()
    base = sh(C_COAL, 1.18)
    _, hrec = _ring_band(b, 0.0, 0.0, -0.18, 0.92, 0.82, 0.70, 0.12, rng, base,
                         seg=8, profile=((0.00, 1.00), (0.30, 1.03), (0.62, 0.95),
                                         (0.84, 0.86), (1.00, 0.62)),
                         twist=0.24, drift=0.050, lean=(0.05, 0.05), jag=0.13,
                         top_var=0.15, cry=0.26, base_k=0.90)
    # 夹石：壳体本身是近黑煤（base），把约 3 成的面染回暖石 —— 明暗对比在
    # 「黑底上的浅夹石」，而不是「棕底上的黑斑」（后者低模下整块读成棕石头）
    for k in range(len(hrec["side"])):
        for i in range(8):
            if rng.random() < 0.30:
                _repaint(b, hrec["side"][k][i],
                         sh(C_STONE_W_D, 0.92) if (i + k) % 3 else C_COAL_L, base)
    # 3 块石色围岩碎屑：与黑体形成明暗对比，同时压住接触线
    for i in range(3):
        a = 0.6 + i * 2.1 + rng.uniform(-0.25, 0.25)
        r = rng.uniform(0.62, 0.84)
        s = rng.uniform(0.13, 0.17)
        hexa(b, block_pts(math.cos(a) * r, math.sin(a) * r * 0.9, -0.16, s * 0.62,
                          s * 1.25, s * 0.98, a, rng, jag=0.32, top=0.92),
             sh(C_STONE_W, 0.96))
    _fit_bbox(b, xr=(-0.880, 0.880), yr=(-0.180, 1.100), zr=(-0.780, 0.780))
    return b, "qt_coal_ore"


def build_snow_patch(seed=97):
    """残雪块：3 片扁而宽的雪板错位叠成不规则雪堆，宽约 3.0 m、厚 0.15 m。

    旧版用「外圈 + 内圈 + 中心方片」拼顶面，斜看时中心的方片会翻面露出一个
    方形暗块。四边面拓扑没法做三角扇，所以这一版改用三片不同朝向、不同尺寸的
    薄雪板错位叠压——轮廓是自然的，而且每一步都是封闭六面体，不存在翻面。
    """
    rng = random.Random(seed)
    b = Q.QB()
    # (cx, cz, 半宽, 半深, 底高, 顶高, 偏航)
    # 三片板按「外低内高」叠：只压平会读成一张白纸，抬 3~4 cm 才有雪堆的厚度。
    parts = [(0.00, 0.00, 1.50, 1.28, 0.020, 0.115, rng.uniform(0.0, 0.4)),
             (0.46, 0.34, 1.06, 0.94, 0.030, 0.145, 1.05),
             (-0.52, -0.30, 0.86, 0.78, 0.035, 0.152, 2.20)]
    # 底板用偏灰的 C_SNOW（纯白在补光下会过曝成一片死白），上层才用亮雪
    # ① 雪也只用一个色族，且把最亮档压到 0.92：旧版 C_SNOW_P×1.02 再乘
    # face_shade 的 1.30 侧面会被削到 #FFFFFF（38.9% 顶点纯白，G14 过曝警报）
    tones = ((C_SNOW, 0.90), (C_SNOW, 0.92), (C_SNOW_P, 0.92))
    for i, (x, z, rx, rz, y0, y1, yaw) in enumerate(parts):
        hexa(b, block_pts(x, z, y0, y1, rx, rz, yaw, rng, jag=0.12, top=1.0),
             sh(tones[i][0], tones[i][1]),
             face_shade=(0.74, 1.00, 1.12, 0.86, 1.14, 0.66))
    _center_xz(b)
    return b, "qt_snow_patch"


def _patch_blob(b, cx, cz, rx, rz, yaw, y0, y1, top_col, side_col,
                rng, jag=0.075, seg=8, inner=0.46):
    """不规则多边形地面薄板（八边形，角点半径 ±jag 抖动）。

    为什么不用矩形：俯视下矩形贴片永远是「一张卡片」，三层错位更像叠了两张纸。
    八边形 + 角点抖动得到自然轮廓；顶面用「外环 → 4 点内环」的 quad 带
    + 中心 1 个 quad 封口，全程无三角面（17 quad / 34 tri）。

    绕序：外环按角度**递减**排列（与 QB.frustum 的 A 环同向），
    顶面与侧壁都朝外，cull_back 下不露内壁。
    """
    step = math.tau / seg
    outer = []
    for i in range(seg):
        a = yaw - i * step
        k = 1.0 + rng.uniform(-jag, jag)
        outer.append((cx + math.cos(a) * rx * k, cz + math.sin(a) * rz * k))
    n4 = seg // 2
    quad_pts = [outer[2 * k] for k in range(n4)]

    # ② 顶缘倒角：侧壁先走到 y1-2 cm 的全宽环（lip），再斜收 2 cm 到顶面
    # （hi）。每层多 8 quad = 16 tri，换来侧视有 2 cm 斜切边而不是纸片切口。
    ip = [(cx + (p[0] - cx) * 0.965, cz + (p[1] - cz) * 0.965) for p in outer]
    lo = [b.v(p[0], y0, p[1]) for p in outer]
    lip = [b.v(p[0], y1 - 0.020, p[1]) for p in outer]
    hi = [b.v(p[0], y1, p[1]) for p in ip]
    quad_pts = [ip[2 * k] for k in range(n4)]
    # 2026-12-14：顶面改用「披萨扇形」= seg/2 片（中心 + p_i + p_i+1 + p_i+2）。
    # 原来的「4 点内环 + 风车」相邻两片在内环那条边上重叠，Cycles 里是黑三角
    # （旧 qt_patch_* 出厂件就有这个缺陷，俯视一眼能看到一圈黑三角）。
    ctr_q = b.v(cx, y1, cz)
    for i in range(0, seg, 2):
        b.quad(ctr_q, hi[i], hi[(i + 1) % seg], hi[(i + 2) % seg], top_col)
    for i in range(seg):
        j = (i + 1) % seg
        b.quad(lip[i], lip[j], hi[j], hi[i], side_col)     # 倒角带
        b.quad(lo[i], lo[j], lip[j], lip[i], side_col)     # 侧壁


def _patch_slab(b, cx, cz, hw, hd, yaw, y0, y1, top_col, side_col,
                corner=(1.0, 1.0, 1.0, 1.0)):
    """小碎块（土坷垃 / 苔垫 / 石子）：顶面 + 四侧壁，不封底 → 5 quad / 10 tri。

    只给 <0.3 m 的装饰件用：这个尺寸下看不出轮廓是四边还是八边，
    但半宽半深比例接近 1:1，环序与 QB.box 一致，顶面 +Y、四侧朝外。
    """
    cs, sn = math.cos(yaw), math.sin(yaw)
    ring = ((-1.0, -1.0), (-1.0, 1.0), (1.0, 1.0), (1.0, -1.0))

    def P(i, y):
        sx, sz = ring[i]
        lx, lz = sx * hw * corner[i], sz * hd * corner[i]
        return b.v(cx + cs * lx - sn * lz, y, cz + sn * lx + cs * lz)

    lo = [P(i, y0) for i in range(4)]
    hi = [P(i, y1) for i in range(4)]
    for i in range(4):
        j = (i + 1) % 4
        b.quad(lo[i], lo[j], hi[j], hi[i], side_col)
    b.quad(hi[0], hi[1], hi[2], hi[3], top_col)


# 三层八边形薄板（cx, cz, 半宽, 半深, 偏航, 底高, 顶高）。
# 主层撑满 ~4.4×3.7 m（旧件包围盒 4.6×3.9，world_gen 的缩放下限就是照这个调的），
# 另两层同心偏转、只在中段露出一圈 → 读作「中心换了一档色」，不是压了张卡。
# ② 2026-11-07：三层原为 2.6 / 2.8 / 2.8 cm 的薄饼，侧视读成三张卡纸。
# 顶面抬到 4.6 / 8.0 / 11.2 cm（可见侧带 4.6 / 3.4 / 3.2 cm），
# 每层再加 2 cm 倒角（_patch_blob），整件厚 11.2 cm。min.y 仍是 0。
_PATCH_LAYERS = (
    (0.00, 0.00, 2.20, 1.86, 0.06, 0.000, 0.046),
    (0.20, 0.15, 1.58, 1.32, 0.75, 0.012, 0.080),
    (-0.26, -0.20, 1.02, 0.86, 1.55, 0.026, 0.112),
)


def _patch_base(b, rng, tones):
    """铺三层八边形薄板，返回层表（供 _patch_top_at 查局部顶面高度）。"""
    for (cx, cz, rx, rz, yaw, y0, y1), (top_col, side_col) in zip(_PATCH_LAYERS, tones):
        _patch_blob(b, cx, cz, rx, rz, yaw, y0, y1, top_col, side_col, rng)
    return _PATCH_LAYERS


def _patch_top_at(x, z, layers):
    """某点落在哪一层上 → 返回该层顶高（0 表示在贴片之外）。

    八边形的内切半径是外接的 cos(22.5°)=0.924，再留一点余量取 0.86，
    宁可在边缘少放几颗石子，也不要让石子悬空。
    """
    top = 0.0
    for (cx, cz, rx, rz, yaw, y0, y1) in layers:
        dx, dz = x - cx, z - cz
        cs, sn = math.cos(yaw), math.sin(yaw)
        lx = cs * dx + sn * dz      # 逆旋转回层内坐标
        lz = -sn * dx + cs * dz
        if (lx / rx) ** 2 + (lz / rz) ** 2 <= 0.86 ** 2:
            top = max(top, y1)
    return top


def _patch_scatter(rng, n, rx=1.86, rz=1.52):
    """在贴片内撒点：r^0.55 让点偏外圈（中心两三层的暗边已经够碎）。"""
    for _ in range(n):
        a = rng.uniform(0.0, math.tau)
        r = rng.uniform(0.0, 1.0) ** 0.55
        yield math.cos(a) * r * rx, math.sin(a) * r * rz


def build_patch_dirt(seed=163):
    """裸土斑：三层褐板 + 8 块土坷垃，约 4.4×3.7 m、厚 11.2 cm（② 2026-11-07 由 5.4 cm 加厚）。

    土色用 C_SOIL 族（暖棕），在灰绿草地（GROUND_PALETTES[3] md）上靠色相分开，
    不靠明度压暗 —— 旧件是深橄榄绿（G 高于 R），远看和草地糊成一片。
    """
    rng = random.Random(seed)
    b = Q.QB()
    layers = _patch_base(b, rng, (
        (sh(C_SOIL, 0.84), sh(C_SOIL, 0.66)),
        (sh(C_SOIL, 0.94), sh(C_SOIL, 0.76)),
        (sh(C_SOIL, 1.04), sh(C_SOIL, 0.84)),
    ))

    for x, z in _patch_scatter(rng, 8):
        y0 = _patch_top_at(x, z, layers) - 0.005
        r = rng.uniform(0.075, 0.165)
        h = rng.uniform(0.030, 0.045)   # ② 土坷垃给 3~4.5 cm 高，不再是 1~2 cm 薄片
        _patch_slab(b, x, z, r, r * rng.uniform(0.72, 1.0),
                    rng.uniform(0.0, math.tau), y0, y0 + h,
                    sh(C_SOIL, 0.96), sh(C_SOIL, 0.56),   # ① 坷垃同色（旧版 0.68~1.14 随机）
                    tuple(rng.uniform(0.78, 1.0) for _ in range(4)))
    _center_xz(b)
    return b, "qt_patch_dirt"


def build_patch_moss(seed=167):
    """苔痕：三层灰绿板 + 8 团苔垫，尺寸与裸土斑一致。

    底色用 C_LICHEN 族（灰绿、低饱和，和石板上的苔同源），在草地 md 上只暗一档，
    不会读成一块荧光绿；苔垫里掺 3 团 C_LEAF_L 亮绿，才有「活的」层次。
    """
    rng = random.Random(seed)
    b = Q.QB()
    layers = _patch_base(b, rng, (
        (C_LICHEN_D, sh(C_LICHEN_D, 0.80)),
        (C_LICHEN, sh(C_LICHEN, 0.82)),
        (sh(C_LICHEN, 1.06), sh(C_LICHEN, 0.90)),
    ))

    for i, (x, z) in enumerate(_patch_scatter(rng, 8)):
        y0 = _patch_top_at(x, z, layers) - 0.005
        r = rng.uniform(0.11, 0.22)
        h = rng.uniform(0.032, 0.048)   # ② 苔垫 3~5 cm 高
        col = C_LEAF_L if i % 8 < 5 else (C_LICHEN if i % 2 else sh(C_LICHEN, 1.20))
        yaw = rng.uniform(0.0, math.tau)
        _patch_slab(b, x, z, r, r * rng.uniform(0.70, 1.0),
                    yaw, y0, y0 + h,
                    col, sh(col, 0.74),   # ① 同色（旧版每团再随机 ±6%）
                    tuple(rng.uniform(0.80, 1.0) for _ in range(4)))
        # 2026-12-14：苔垫再叠一层 0.45 半径的小台（+10 tri），垫顶不是一块平饼。
        # 只给前 4 团加：patch 预算 352，8 团全加会到 374。
        # 注：world_gen 对 patch/moss 关掉了顶点色（flat albedo），所以这层
        # 抬高的意义在**几何轮廓**——侧视能看到垫子是鼓起来的，不是贴纸。
        if i < 4:
            _patch_slab(b, x + r * 0.10, z - r * 0.08, r * 0.45, r * 0.38,
                        yaw + 0.5, y0 + h - 0.004, y0 + h + 0.020,
                        sh(col, 0.96), sh(col, 0.70),
                        tuple(rng.uniform(0.82, 1.0) for _ in range(4)))
    # 包围盒锁死到旧值（P1 层高 4.6/8.0/11.2 cm 那套数）：加了苔垫小台后会高 2 cm，
    # 这里逐轴压回去，落位表 / world_gen 的贴地高度不用动
    _fit_bbox(b, xr=(-2.196, 2.196), yr=(0.000, 0.144), zr=(-1.890, 1.890))
    return b, "qt_patch_moss"


def build_patch_gravel(seed=173):
    """碎石滩：三层灰石板 + 16 颗石子，尺寸与裸土斑一致。

    河道两岸用这件（patch/gravel），所以石头走 C_RUIN 冷灰族、只掺少量
    C_STONE_W_L 暖亮石子提点。旧版每一颗都是近白，俯视像撒了一地纸屑。
    """
    rng = random.Random(seed)
    b = Q.QB()
    layers = _patch_base(b, rng, (
        (sh(C_RUIN, 0.80), sh(C_RUIN, 0.60)),
        (sh(C_RUIN, 0.90), sh(C_RUIN, 0.70)),
        (C_RUIN, sh(C_RUIN, 0.80)),
    ))

    # ① 石子只留冷灰一族（旧版掺 C_STONE_W_L 暖亮石 + 每颗 ±7% 随机）
    pebble_cols = (C_RUIN_L, C_RUIN, sh(C_RUIN_D, 1.08))
    # 2026-12-14：石子分两档粒度（旧版 6~14 cm 一个尺寸，俯视像撒了同一批棋子）：
    # 12 颗 4~8 cm 的细砾 + 6 颗 8~13 cm 的粗石，粗石略陷、细石略浮。
    for i, (x, z) in enumerate(_patch_scatter(rng, 18, 1.92, 1.60)):
        y0 = _patch_top_at(x, z, layers) - 0.006
        if i % 3 == 0:
            r = rng.uniform(0.080, 0.130)
            h = rng.uniform(0.038, 0.052)
            y0 -= 0.006
        else:
            r = rng.uniform(0.040, 0.078)
            h = rng.uniform(0.022, 0.036)
        col = pebble_cols[i % len(pebble_cols)]
        _patch_slab(b, x, z, r, r * rng.uniform(0.66, 1.0),
                    rng.uniform(0.0, math.tau), y0, y0 + h,
                    col, sh(col, 0.64),
                    tuple(rng.uniform(0.70, 1.0) for _ in range(4)))
    # 旧件本来就是偏心 3 cm（未做 _center_xz），这里按旧包围盒原样锁回去
    _fit_bbox(b, xr=(-2.199, 2.138), yr=(0.000, 0.147), zr=(-1.934, 1.958))
    return b, "qt_patch_gravel"


def _ground_ring(b, r, y, seg, cx, cz, ph, jit=0.0, rng=None, sy=1.0):
    """贴地小件的环：seg 边、半径 r、高 y，可选径向抖动。

    返回 (顶点索引列表, 点坐标列表)。抖动让多边形轮廓不是正圆——
    正六边形俯视一眼就认出是"程序生成的"。
    """
    ids, pts = [], []
    for i in range(seg):
        a = ph + i / seg * math.tau
        rr = r * (1.0 + (rng.uniform(-jit, jit) if rng else 0.0))
        x, z = cx + math.cos(a) * rr, cz + math.sin(a) * rr * sy
        ids.append(b.v(x, y, z))
        pts.append((x, y, z))
    return ids, pts


def _ground_band(b, lo, hi, col, k=1.0, lit_amp=0.50, lit_base=0.74):
    """两环之间的一圈四边形，按朝向分受光/背光（多边形风格的明暗块面）。"""
    seg = len(lo)
    for i in range(seg):
        j = (i + 1) % seg
        a = (i + 0.5) / seg * math.tau
        lit = lit_base + lit_amp * (0.5 + 0.5 * math.cos(a - 3.927))
        b.quad(lo[i], hi[i], hi[j], lo[j], sh(col, lit * k))


def build_hummock(seed=191):
    """小土包（2026-12-05 用户口径「脚下的小土坑、突起的这种，整体还是平地」）：
    0.74 m 宽、0.20 m 高的低多边形土包，6 边 × 3 段 + 顶盖 = 14 quad / 28 tri。

    地面纯平涂后，脚下细节交给这类贴地小件（走 MultiMesh 散布），不再靠纹理。
    颜色用 C_SOIL_G（橄榄褐）：C_SOIL 的暖棕（H30）压在 H87 的草地上色相差 57°，
    实测读成"草地上贴了一块红泥"；往橄榄褐挪到 H49、明度比地面暗一档，
    才像"从草里露出来的土"。
    """
    rng = random.Random(seed)
    b = Q.QB()
    seg = 6
    r0, _ = _ground_ring(b, 0.37, -0.02, seg, 0, 0, 0.21, 0.10, rng)
    r1, _ = _ground_ring(b, 0.29, 0.085, seg, 0, 0, 0.42, 0.12, rng)
    r2, _ = _ground_ring(b, 0.15, 0.165, seg, 0, 0, 0.10, 0.14, rng)
    _ground_band(b, r0, r1, sh(C_SOIL_G, 0.78), 1.00)
    _ground_band(b, r1, r2, sh(C_SOIL_G, 0.90), 1.00)
    # 顶盖：六边形拆 2 个 quad，法线朝 +Y（顶点序 0,3,2,1 / 0,5,4,3）
    b.quad(r2[0], r2[3], r2[2], r2[1], sh(C_SOIL_G, 1.04))
    b.quad(r2[0], r2[5], r2[4], r2[3], sh(C_SOIL_G, 0.96))
    _center_xz(b)
    return b, "qt_hummock"


def build_pit(seed=193):
    """小土坑（2026-12-05）：0.90 m 宽的浅坑，6 边 × 3 段 + 底盖 = 20 quad / 40 tri。

    **坑不能真的沉到地面以下** —— 地面是不透明的地形网格，碗壁沉下去会被整片挡住。
    做法是「一圈土埂围着一块凹地」：埂顶比地面高 5.5 cm，坑底仍贴在地面之上
    （+0.8 cm）。玩家看到的是埂的受光外坡、背光内坡和一块暗的坑底，读起来就是坑。
    """
    rng = random.Random(seed)
    b = Q.QB()
    seg = 6
    r0, _ = _ground_ring(b, 0.45, -0.02, seg, 0, 0, 0.35, 0.09, rng)
    r1, _ = _ground_ring(b, 0.36, 0.055, seg, 0, 0, 0.52, 0.11, rng)
    r2, _ = _ground_ring(b, 0.23, 0.008, seg, 0, 0, 0.18, 0.12, rng)
    _ground_band(b, r0, r1, sh(C_SOIL_G, 0.86), 1.00)   # 埂的外坡（受光）
    _ground_band(b, r1, r2, sh(C_SOIL_G, 0.62), 1.00)   # 埂的内坡（背光，压暗）
    # 坑底：六边形拆 2 个 quad，法线朝 +Y
    b.quad(r2[0], r2[3], r2[2], r2[1], sh(C_SOIL_G, 0.50))
    b.quad(r2[0], r2[5], r2[4], r2[3], sh(C_SOIL_G, 0.46))
    _center_xz(b)
    return b, "qt_pit"


def build_soil_patch(seed=195):
    """裸土片（2026-12-05）：1.24 m 宽、2.2 cm 厚的不规则六边形薄片，8 quad / 16 tri。

    脚下三类小件之一（另两个是 hummock / pit）。薄片本身几乎不改变地面轮廓，
    作用是「把一块草皮掀掉露出土」——纯色块，靠色相和明度差读出来。
    颜色比 hummock/pit 亮一档（同一族 C_SOIL_G），因为它是平面受光。
    """
    rng = random.Random(seed)
    b = Q.QB()
    seg = 6
    r0, _ = _ground_ring(b, 0.62, -0.012, seg, 0, 0, 0.30, 0.22, rng, sy=0.74)
    r1, _ = _ground_ring(b, 0.52, 0.022, seg, 0, 0, 0.51, 0.20, rng, sy=0.74)
    _ground_band(b, r0, r1, sh(C_SOIL_G, 0.92), 1.00, lit_amp=0.22)
    # 顶盖：六边形拆 2 个 quad，法线朝 +Y（顶点序 0,3,2,1 / 0,5,4,3）
    b.quad(r1[0], r1[3], r1[2], r1[1], sh(C_SOIL_G, 1.10))
    b.quad(r1[0], r1[5], r1[4], r1[3], sh(C_SOIL_G, 1.02))
    _center_xz(b)
    return b, "qt_soil_patch"


def build_pebbles(seed=197):
    """碎石簇（2026-12-05）：5 颗四棱台小石子散在 0.7 m 内，30 quad / 60 tri。

    石子走 C_RUIN 冷灰族（与 patch/gravel 同源），在 H87 的草地上靠「无色相」区分
    ——土是橄榄褐、石是冷灰，两者在色相环上分得开，不会糊成一片。
    每颗石子一个明度档（0.80 / 1.00 / 1.14 轮转），簇内才有深浅。
    """
    rng = random.Random(seed)
    b = Q.QB()
    cols = (sh(C_RUIN, 0.80), C_RUIN, sh(C_RUIN, 1.14))
    for i in range(5):
        a = rng.uniform(0.0, math.tau)
        d = rng.uniform(0.02, 0.30)
        x, z = math.cos(a) * d, math.sin(a) * d
        r = rng.uniform(0.060, 0.120)
        b.frustum(x, z, -0.012, r * rng.uniform(0.62, 0.90), r, r * 0.52,
                  cols[i % len(cols)])
    _center_xz(b)
    return b, "qt_pebbles"


def build_ruin_floor(seed=277):
    """遗迹铺地：八棱台座 + 十字形石板（四角留空），板间留缝、随机缺板。

    旧版是一张「方毯」——方形底板 + 3×3 方砖，摆在草坡上就是一个盒子。
    这一版台座改成八棱（四角切掉），台座上沿再内收 7% 做倒角，阴影落在
    斜面上；铺地只铺中心 + 四条边，四角露台座，边界读作八边形而不是直角。
    """
    rng = random.Random(seed)
    b = Q.QB()
    # 八棱台座：下沿外撇、上沿内收；顶面由 8 个长条面收成中心小孔（被中板压住）
    revolve(b, [(-0.16, 2.62), (-0.085, 2.80), (0.010, 2.72),
                (0.034, 2.56), (0.040, 0.04)],
            sh(C_RUIN_D, 0.80), seg=8, rng=rng, jag=0.008)
    # 石板：十字布局，每块独立抖动位置/尺寸/高度/色阶
    cell = 1.78
    plates = []
    for iz in range(-1, 2):
        for ix in range(-1, 2):
            if ix != 0 and iz != 0:
                continue                      # 四角留空 = 八棱台座的切面
            if rng.random() < 0.18:
                continue                      # 缺板
            cx = ix * cell + rng.uniform(-0.08, 0.08)
            cz = iz * cell + rng.uniform(-0.08, 0.08)
            hx = rng.uniform(0.70, 0.84)
            hz = rng.uniform(0.70, 0.84)
            y0 = rng.uniform(-0.12, -0.04)
            y1 = rng.uniform(0.05, 0.13)
            yaw = rng.uniform(-0.10, 0.10)
            tone = rng.uniform(1.00, 1.16)
            col = sh(C_RUIN, tone) if rng.random() < 0.62 else sh(C_RUIN_L, tone * 0.94)
            hexa(b, block_pts(cx, cz, y0, y1, hx, hz, yaw, rng,
                              jag=0.09, top=rng.uniform(0.88, 0.98)), col)
            plates.append((cx, cz, y1, hx * 0.42, hz * 0.42, yaw))
    # 苔痕：挑两块石板顶面点苔 + 两块空角里补两片（遗迹「荒了」的证据）
    for _ in range(2):
        cx, cz, y1, hw, hd, yaw = plates[rng.randrange(len(plates))]
        hexa(b, block_pts(cx + rng.uniform(-0.16, 0.16), cz + rng.uniform(-0.16, 0.16),
                          y1 - 0.004, y1 + 0.012, hw, hd, yaw, rng,
                          jag=0.34, top=1.0),
             C_LICHEN if rng.random() < 0.5 else C_LICHEN_D)
    for (cx, cz) in ((1.30, -1.30), (-1.30, 1.30)):
        hexa(b, block_pts(cx + rng.uniform(-0.12, 0.12), cz + rng.uniform(-0.12, 0.12),
                          0.042, 0.058, rng.uniform(0.24, 0.34), rng.uniform(0.22, 0.30),
                          rng.uniform(0.0, math.tau), rng, jag=0.32, top=1.0),
             sh(C_LICHEN_D, 0.94))
    # 四角空处补塌落石：露出的台座不能是四块光板，否则读作「缺了砖」
    for (cx, cz) in ((1.62, 1.62), (-1.62, 1.62), (1.62, -1.62), (-1.62, -1.62)):
        s = rng.uniform(0.16, 0.26)
        rot_block(b, cx + rng.uniform(-0.16, 0.16), s * 0.55,
                  cz + rng.uniform(-0.16, 0.16), s, s * 0.62, s * 1.15,
                  rng.uniform(0.0, math.tau), rng.uniform(-0.2, 0.2),
                  rng.uniform(-0.2, 0.2),
                  sh(C_RUIN_D, rng.uniform(1.02, 1.22)), rng, jag=0.26)
    # 碎石：压住缝隙与缺板，把「方砖」的规整感打散
    for i in range(6):
        a = rng.uniform(0, math.tau)
        r = rng.uniform(1.05, 2.70)
        s = rng.uniform(0.10, 0.24)
        hexa(b, block_pts(math.cos(a) * r, math.sin(a) * r,
                          -0.08, s * rng.uniform(0.7, 1.3), s, s * rng.uniform(0.7, 1.05),
                          a, rng, jag=0.28, top=0.68),
             sh(C_RUIN_D, 1.04))   # ① 碎石同色（旧版每块 0.92~1.18 随机）
    return b, "qt_ruin_floor"


def build_arch(seed=211):
    """遗迹拱门：圆柱列 + 钟形柱头 + 半圆拱券 + 拱心石，内净空 1.3 x 2.4 m。

    上一版是两根方柱 + 一根方横梁，远看就是「门框」。这一版把拱拆成三件：
      * 柱：柱础（12 棱）→ 圆环线脚 → 微收分凹槽柱身 → 钟形柱头 → 方顶板
      * 券：半圆环带（内 0.62 / 外 1.02）14 段，券底压暗——拱洞必须是黑的，
        亮着就成「堵了一块石头」
      * 拱心石：略凸出券背，打断圆弧，读作「砌上去的最后一块」
    券脚坐在柱顶板上，总高 2.92 m 与旧版一致。
    """
    rng = random.Random(seed)
    b = Q.QB()
    for sx in (-1.0, 1.0):
        cx = sx * 0.95
        # 柱础：八棱台，底大顶小（12 棱在 0.9 m 宽上已经读不出棱，白花三角）
        # ① 柱础/柱身/券石统一暖石族，只差 ≤1 档（旧版 础 W_D 与身 W_L 差 2.4×）
        revolve(b, [(-0.18, 0.46), (-0.10, 0.48), (0.02, 0.42), (0.10, 0.36)],
                sh(C_STONE_W, 0.88), seg=8, cx=cx, cz=0.0, rng=rng, jag=0.02)
        # 圆环线脚
        revolve(b, [(0.10, 0.34), (0.14, 0.40), (0.18, 0.42), (0.22, 0.34)],
                C_STONE_W, seg=10, cx=cx, cz=0.0, rng=rng, jag=0.015)
        # 凹槽柱身：下粗上细（entasis），奇数段内凹 2.5%
        revolve(b, [(0.22, 0.315), (0.62, 0.305), (1.04, 0.295), (1.52, 0.285)],
                C_STONE_W, seg=12, cx=cx, cz=0.0, rng=rng, jag=0.008,
                kr=lambda i: 1.0 if i % 2 == 0 else 0.975)
        # 钟形柱头
        revolve(b, [(1.52, 0.285), (1.58, 0.30), (1.64, 0.34), (1.70, 0.40)],
                sh(C_STONE_W, 1.08), seg=12, cx=cx, cz=0.0, rng=rng, jag=0.006)
        # 方顶板（券脚坐在这上面）；③ 收进 4 cm 与柱头同宽，别读成架空的一块板
        hexa(b, block_pts(cx, 0.0, 1.70, 1.82, 0.40, 0.40, 0.0, rng,
                          jag=0.02, top=0.98), sh(C_STONE_W, 1.06))
    # 半圆券：内 0.62 / 外 1.02，厚 0.54，券脚 1.82
    arch_ring(b, 0.0, 1.82, 0.0, 0.62, 1.02, 0.54, 14,
              C_STONE_W, cols=[sh(C_STONE_W, 1.04) if k % 2 else sh(C_STONE_W, 0.98)
                               for k in range(14)])
    # 拱心石：跨在券背正中，向外凸 4 cm
    hexa(b, block_pts(0.0, 0.0, 2.70, 2.92, 0.13, 0.30, 0.0, rng,
                      jag=0.05, top=0.86), sh(C_STONE_W, 1.10))
    # 2026-11-08 复核 N3：原来左柱脚旁压着一块落地残石（-0.42, 0.55），它和
    # 柱础之间留了 1~2 cm 缝、轮廓又与拱顶楔石同形，四个平视视角都读成一块
    # 「孤立梯形块」。残石的叙事不值得这块缺口，整块删除。
    b.weld(1e-4)
    return b, "qt_arch"


def revolve(b, rings, col, seg=12, cx=0.0, cz=0.0, cols=None, kr=None,
            jag=0.0, rng=None, cap_top=None):
    """回转体（全四边形）：rings = [(y, r), ...] 自下而上，绕竖轴等分 seg 段。

    这是「曲线」的唯一来源：方盒拼不出圆，但一圈环带可以。
      * kr(i) 返回第 i 段的半径系数——seg=8 + 对角 1.12 就是「切了角的方柱」；
        柱身用 seg=12 + 奇数段 0.975 就是凹槽（fluting）。
      * cols 可给逐段颜色（铭文带、柱头要用比柱身亮一档的石头）。
      * 主光在 -x/-z 方向，所以每个面按自己的朝向取明度（0.74~1.24），
        圆面才有圆柱的明暗过渡，否则整圈同色仍是「一根管」。
      * 顶/底不封盖：半径收到 0.02 或由上层构件压住（顶板/柱础/石板），
        6 cm 的小孔从任何正常视角都看不到。
    """
    rows = []
    for k, (y, r) in enumerate(rings):
        row = []
        for i in range(seg):
            a = i / seg * math.tau
            rr = r * (kr(i) if kr else 1.0)
            if rng is not None and jag:
                rr *= 1.0 + rng.uniform(-jag, jag)
            row.append(b.v(cx + math.cos(a) * rr, y, cz + math.sin(a) * rr))
        rows.append(row)
    for k in range(len(rows) - 1):
        lo, hi = rows[k], rows[k + 1]
        c = cols[k] if cols else col
        for i in range(seg):
            j = (i + 1) % seg
            a = (i + 0.5) / seg * math.tau
            lit = 0.74 + 0.50 * (0.5 + 0.5 * math.cos(a - 3.927))
            b.quad(lo[i], hi[i], hi[j], lo[j], sh(c, lit))
    # 顶环封口（2026-11-08 复核 N6）：顶环半径收到 0.05r 但仍是个洞，俯视时
    # 洞里露出下面的菌柄端面（米白），读成「菌盖中心一块非红系小面」。
    # 用与顶段同色的 4~5 个 quad 把顶环扇到中心点封上（seg 偶数时全覆盖）。
    if cap_top is not None and seg > 2:
        row = rows[-1]
        ccx = sum(b.pos[v][0] for v in row) / seg
        ccz = sum(-b.pos[v][1] for v in row) / seg
        ccy = sum(b.pos[v][2] for v in row) / seg
        ci = b.v(ccx, ccy, ccz)
        # 绕序 (i, i+1, i+2, 中心)：与 _tree_trunk8 顶盖同序，法线朝上。
        for i in range(0, seg, 2):
            b.quad(row[i], row[(i + 1) % seg], row[(i + 2) % seg], ci, cap_top)


def arch_ring(b, cx, cy, cz, r_in, r_out, depth, seg, col, cols=None, dark=0.60):
    """半圆拱券（全四边形）：XY 平面上的环带沿 Z 挤出 depth。

    每段 4 个面：前环带 / 后环带 / 券背（外弧）/ 券底（内弧）。
      * 券底固定压到 dark：拱洞内侧永远晒不到太阳，亮着会读成「堵了块石头」。
      * cols 可按段给色，用来做券石交替；不给则整券同色。
      * 两端（0 与 π）是敞口，必须由柱头/顶板压住——拱门按这个前提设计。
    """
    zf, zb = cz - depth * 0.5, cz + depth * 0.5
    rows = []
    for k in range(seg + 1):
        a = math.pi * k / seg
        ca, sa = math.cos(a), math.sin(a)
        rows.append((b.v(cx + ca * r_in, cy + sa * r_in, zf),
                     b.v(cx + ca * r_out, cy + sa * r_out, zf),
                     b.v(cx + ca * r_out, cy + sa * r_out, zb),
                     b.v(cx + ca * r_in, cy + sa * r_in, zb)))
    for k in range(seg):
        fi, fo, ob, ib = rows[k]
        gi, go, gb, ib2 = rows[k + 1]
        a = math.pi * (k + 0.5) / seg
        c = cols[k] if cols else col
        # 券背是唯一的弧面：按朝向取明度，否则整圈同色仍是「一块板」
        lit = 0.78 + 0.42 * (0.5 + 0.5 * math.cos(a - 3.927))
        b.quad(fi, gi, go, fo, sh(c, 1.00 + (0.04 if k % 2 else -0.04)))  # 前环带 -Z
        b.quad(ib, ob, gb, ib2, sh(c, 0.80))                              # 后环带 +Z
        b.quad(fo, go, gb, ob, sh(c, lit))                                # 券背
        b.quad(fi, ib, ib2, gi, sh(c, dark))                              # 券底


def half_disc(b, cx, cy, cz, r, seg, col):
    """半圆盘（全四边形）：填门洞/窗洞用，法线朝 -Z。

    从中心 2 cm 的小圆到半径 r 的一圈环带；中心留的 2 cm 小孔在暗色门板上
    看不出来，换成三角扇会破坏「纯四边形」约束。
    """
    rows = []
    for k in range(seg + 1):
        a = math.pi * k / seg
        ca, sa = math.cos(a), math.sin(a)
        rows.append((b.v(cx + ca * 0.02, cy + sa * 0.02, cz),
                     b.v(cx + ca * r, cy + sa * r, cz)))
    for k in range(seg):
        pi, po = rows[k]
        qi, qo = rows[k + 1]
        b.quad(pi, qi, qo, po, col)


def build_obelisk(seed=223):
    """方尖碑：三级方台基座 + 八棱倒角碑身 + 外凸铭文带 + 弧线收尖，总高 3.18 m。

    碑身不再是四棱柱：横截面按 45° 切角（对角半径 ×1.12），四个角变成四对窄面，
    侧光下每条棱都有一条亮边——读作「凿过的石头」而不是「一个盒子」。
    收尖也不是一根直线锥：2.72→3.18 之间半径 0.330/0.250/0.165/0.085/0.020
    递减，得到向上加速收拢的弧线轮廓，远看是尖，近看是弧。
    """
    rng = random.Random(seed)
    b = Q.QB()
    # ① 三级基座与碑身同属一个暖石族，只差 ≤1 档：旧版基座 W_D×0.90 与
    # 碑身 W_L 差了 2.4×（2 档），读成「冷灰座 + 米白柱」
    tiers = [(-0.10, 0.16, 0.82, 0.98, sh(C_STONE_W, 0.86)),
             (0.16, 0.38, 0.66, 0.96, sh(C_STONE_W, 0.92)),
             (0.38, 0.56, 0.52, 0.94, sh(C_STONE_W, 0.98))]
    for (y0, y1, r, top, col) in tiers:
        hexa(b, block_pts(0.0, 0.0, y0, y1, r, r, 0.0, rng, jag=0.04, top=top), col)
    # 碑身一次回转完成：下段 → 铭文带（外凸 0.02）→ 直身段 → 直线收尖
    # 收尖段的斜率必须恒定（0.386→0.02 线性），斜率递增会读成子弹头
    prof = [(0.56, 0.420), (1.20, 0.412), (1.28, 0.432), (1.40, 0.410),
            (2.20, 0.398), (2.62, 0.386), (2.80, 0.268), (3.00, 0.138),
            (3.10, 0.072), (3.180, 0.020)]
    cols = [sh(C_STONE_W, 1.00), sh(C_STONE_W, 1.00), sh(C_STONE_W, 1.06),
            sh(C_STONE_W, 1.02), sh(C_STONE_W, 1.02), sh(C_STONE_W, 1.04),
            sh(C_STONE_W, 1.04), sh(C_STONE_W, 1.06), sh(C_STONE_W, 1.08)]
    revolve(b, prof, None, seg=8, cols=cols,
            kr=lambda i: 1.0 if i % 2 == 0 else 1.12)
    # 基座四周碎石
    for i in range(4):
        a = i * math.tau / 4 + rng.uniform(-0.3, 0.3)
        r = rng.uniform(0.86, 0.98)
        s = rng.uniform(0.10, 0.16)
        rot_block(b, math.cos(a) * r, s * 0.45, math.sin(a) * r,
                  s, s * 0.8, s * 1.1, a,
                  rng.uniform(-0.3, 0.3), rng.uniform(-0.3, 0.3),
                  sh(C_STONE_W, 0.94), rng, jag=0.24)
    # 轴心归零（G8）：四块碎石的角度/半径都吃 rng，色板改动一旦改变随机流，
    # bbox 中心就会漂（实测 x=-0.09 z=-0.05）。这里做一次刚性平移。
    _center_xz(b)
    return b, "qt_obelisk"


def build_pillar(seed=227):
    """断柱：方柱础 + 圆环线脚 + 12 棱凹槽柱身（带 entasis）+ 钟形柱头
    + 方形顶板 + 斜断残石 + 柱脚碎屑，总高约 2.2 m。

    柱子必须是真的圆，方盒拼不出柱式：柱身分 12 面、奇数面内凹 2.5% 读出
    凹槽；半径自 0.315 收到 0.284，并在下 1/3 微微鼓出（entasis），
    侧光下环面自己就有明暗过渡。柱础与顶板保持方形——方基压圆柱，
    是古典柱式的读法，也是这套方块风格里「曲线和方块并存」的地方。
    """
    rng = random.Random(seed)
    b = Q.QB()
    # 方形柱础
    hexa(b, block_pts(0.0, 0.0, -0.11, 0.05, 0.50, 0.50, 0.02, rng,
                      jag=0.04, top=0.97), sh(C_STONE_W_D, 1.04))
    # 圆环线脚（torus）：先涨到 0.412 再收回，正面读到一道圆鼓
    revolve(b, [(0.040, 0.318), (0.070, 0.400), (0.110, 0.412),
                (0.165, 0.383), (0.226, 0.318)],
            C_STONE_W, seg=12, rng=rng, jag=0.005)
    # 柱身：12 面 + 凹槽 + entasis（下 1/3 略鼓）
    revolve(b, [(0.226, 0.316), (0.600, 0.312), (1.000, 0.304),
                (1.420, 0.296), (1.880, 0.286)],
            C_STONE_W_L, seg=12, rng=rng, jag=0.004,
            kr=lambda i: 1.0 if i % 2 == 0 else 0.975)
    # 钟形柱头（echinus）：0.286 外扩到 0.40，侧面看是外翻的弧
    revolve(b, [(1.880, 0.286), (1.930, 0.302), (1.990, 0.342),
                (2.040, 0.392), (2.060, 0.400)],
            sh(C_STONE_W_L, 1.04), seg=12, rng=rng, jag=0.004)
    # 方形顶板（abacus）
    # 2026-11-08 评审 7：原来顶板上还平放一块 0.22×0.19、倾斜 0.70 的深灰残石，
    # 俯视读成「方板上又压了一块深色小板」，且与浅米柱身不同族（M3）。整块删除，
    # 让柱头以完整的方形顶板收口；断柱的叙事交给柱脚碎屑。
    hexa(b, block_pts(0.0, 0.0, 2.06, 2.14, 0.44, 0.44, 0.10, rng,
                      jag=0.03, top=0.99), sh(C_STONE_W_L, 1.08))
    # 柱脚碎屑
    for i in range(3):
        a = rng.uniform(0, math.tau)
        r = rng.uniform(0.56, 0.70)
        s = rng.uniform(0.08, 0.14)
        rot_block(b, math.cos(a) * r, s * 0.5, math.sin(a) * r,
                  s, s * 0.8, s * 1.1, a,
                  rng.uniform(-0.3, 0.3), rng.uniform(-0.3, 0.3),
                  sh(C_STONE_W_D, 1.10), rng, jag=0.24)
    # 轴心归零（G8）：删掉顶上那块斜残石后，柱脚三块碎屑的 rng 角度让 bbox
    # 中心漂到 x=+0.09。这里做一次刚性平移（与 obelisk 同一处理）。
    _center_xz(b)
    return b, "qt_pillar"


# ══════════════════════════════════════════════════════════════════
# 植被：草簇 / 灌木 / 蕨 / 花毯 / 枯木
# ══════════════════════════════════════════════════════════════════
# ---- v21 地被曲线化辅助（只给下面 9 个植被 builder 用）----
def _plant_lobe(b, c, r, rng, col, res=2, sq=0.70, amp=0.24,
                c_bot=None, c_top=None):
    """一团叶球 = lump 圆块 + 高度渐变（不逐面随机抖动）。"""
    i0 = len(b.q)
    b.lump(c, r, rng, res=res, squash=sq, amp=amp, col_top=col)
    b.recolor_height(i0, c[1] - r * sq, c[1] + r * sq,
                     sh(col, 0.62) if c_bot is None else c_bot,
                     sh(col, 1.16) if c_top is None else c_top)
    return i0


def _sample_poly(pts, t):
    """在 [(t0,v0),(t1,v1)...] 折线上按 t 线性取样（B 档给叶片加密折点用）。"""
    for i in range(len(pts) - 1):
        t0, v0 = pts[i]
        t1, v1 = pts[i + 1]
        if t <= t1 + 1e-9:
            d = t1 - t0
            return v0 if d <= 1e-9 else v0 + (v1 - v0) * (t - t0) / d
    return pts[-1][1]


def _plant_blade(b, x, z, h, w, ox, oz, col, y0=-0.04, cols=None, wp=None,
                 ky=None, soft=False, tip=0.84):
    """一片弯草叶：3 段折线（每段 1 quad），宽度自根向尖递减。

    (ox, oz) = 叶尖相对叶根的水平位移。横向按 t**1.55 加速外偏（先立后倒），
    高度按 [0, ky0, ky1, tip] 先到顶再压回 tip 比例（叶尖下垂）；两段叠起来
    是一条外弯的弧，不再是斜放的直板。最高点仍是 h，落地高度不变。
    ky = (中段折点, 上段折点) 占 h 的比例，由调用方按叶片给不同值 —— 见
    build_grass 里关于「同一高度成带」的说明。
    tip = 叶尖高度占 h 的比例（0.84 是老草簇的垂度；地毯草给 0.38~0.62，
    叶尖压到地面附近，整片读作铺开的草毯而不是立着的一丛）。

    soft=True（2026-11-08 B 档剪影软化）：4 个折点加密到 5 个（+1 quad = +2 tri），
    新折点按原折线**等值取样**，所以最高点（t=0.78 的 ky1）与叶尖、叶根位置
    一位不动 —— 只把长直段拆成两段微弧，剪影从「一根斜板」变成连续弯。
    """
    L = math.hypot(ox, oz)
    px, pz = (-oz / L, ox / L) if L > 1e-6 else (1.0, 0.0)
    # 2026-12-02 叶形：根宽、腰厚、梢略钝（旧版梢端只剩 10%，远看是一根针）。
    # 折线仍是 3 段，只调宽度剖面，不新增三角。
    prof = wp or (1.0, 0.70, 0.42, 0.16)
    c3 = cols or (sh(col, 0.86), sh(col, 0.98), sh(col, 1.09))
    k0, k1 = ky or (0.56, 1.00)
    # 叶尖垂度：老草簇 16%（0.84），地毯草给到 38%~62%，叶尖几乎贴地。
    stops = ((0.0, 0.0), (0.42, k0), (0.78, k1), (1.0, tip))
    if soft:
        ts = (0.0, 0.26, 0.50, 0.78, 1.0)
        stops = tuple((t, _sample_poly(stops, t)) for t in ts)
        prof = tuple(_sample_poly(tuple(zip((0.0, 0.42, 0.78, 1.0), prof)), t)
                     for t in ts)
        if len(c3) == 3:
            c3 = (c3[0], c3[1], c3[1], c3[2])
    prev = None
    for k in range(len(stops)):
        t, hy = stops[k]
        # 外偏指数 1.8 → 1.55：根部再立一点、外段更快倒出去，弧线更饱满。
        bx = x + ox * (t ** 1.55)
        bz = z + oz * (t ** 1.55)
        by = y0 + (h - y0) * hy
        wi = w * prof[k]
        a = b.v(bx - px * wi, by, bz - pz * wi)
        c = b.v(bx + px * wi, by, bz + pz * wi)
        if prev is not None:
            b.quad(prev[0], prev[1], c, a, c3[k - 1])
        prev = (a, c)


def _plant_blade_dry(b, x, z, h, w, ox, oz, cols, ky=None, soft=False, tip=0.84):
    """枯草叶：同样 3 段折线，保留底/中/尖三段色（宽度按老比例递减）。

    soft=True 时在第 3、4 段之间插一档 cols[1]→cols[2] 的中间色（55 级奶油
    段差摊成 ~30+25 两级），折点仍是原曲线等值取样，最高点不动。
    """
    if soft and len(cols) == 3:
        mid = tuple(a + (b - a) * 0.45 for a, b in zip(cols[1], cols[2]))
        cols = (cols[0], cols[1], mid, cols[2])
    _plant_blade(b, x, z, h, w, ox, oz, cols[-1], y0=-0.03, cols=cols,
                 wp=(1.0, 0.78, 0.36, 0.075) if soft else (1.0, 0.80, 0.50, 0.14),
                 ky=ky, soft=soft, tip=tip)


def _plant_rosette(b, x, z, r1, w, col, rng, n=3, y=0.045, lift=0.075,
                   phase=0.0):
    """贴地交叉叶：n 片从叶心向外平展的窄楔，正反各一个 quad（2×2 tri）。

    2026-12-02「每丛交叉面数」：竖着的叶片在俯视（实机上空 40 m 的小地图机位）
    和远景里投影面积≈0，整丛几乎消失。加这几片近水平的底叶，任何视角都留一块
    草的足迹，同时从侧面看是贴地的叶裙，不破坏「一丛」的剪影。
    正反两份几何代替 double_sided：不增加材质/渲染状态，也不放大片元数。
    """
    for i in range(n):
        a = phase + math.tau * float(i) / float(n) + rng.uniform(-0.16, 0.16)
        ca, sa = math.cos(a), math.sin(a)
        px, pz = -sa, ca
        r0 = 0.02
        w0, w1 = w, w * 0.55
        y0, y1 = y, y + lift
        a0 = b.v(x + ca * r0 - px * w0, y0, z + sa * r0 + pz * w0)
        a1 = b.v(x + ca * r0 + px * w0, y0, z + sa * r0 - pz * w0)
        c0 = b.v(x + ca * r1 - px * w1, y1, z + sa * r1 + pz * w1)
        c1 = b.v(x + ca * r1 + px * w1, y1, z + sa * r1 - pz * w1)
        b.quad(a0, a1, c1, c0, sh(col, 0.90))
        b.quad(c0, c1, a1, a0, sh(col, 1.04))


def _plant_frond(b, ang, ln, rise, drop, col, pairs=5, hw=0.015,
                 blade=0.26, y0=0.0, fold=False, rachis=True, roll=False,
                 tip_cap=False, cap_min_j=0):
    """一片蕨叶：两段折线叶轴（先扬后俯）+ 沿弧线排布的宽羽片，末端两折下垂。

    叶轴中段抬到 rise、末段压到 rise-drop，整片叶是"拱起再垂下"的弧。羽片不再
    是沿叶轴 4 cm 宽的窄板（侧看只剩线条），而是按相邻羽片间距 S 定宽的叶幕：
    基部 1.25S、中部 1.45S、梢部 0.50S，相邻羽片重叠 20~31%，连成羽状绿叶。
    每片羽片两折：根→中段接近平展（受光 1.05），中→梢段下垂（背面 0.72）。
    """
    ca, sa = math.cos(ang), math.sin(ang)
    latx, latz = -sa, ca
    p0 = (ca * 0.05, y0, sa * 0.05)
    p1 = (ca * ln * 0.52, rise, sa * ln * 0.52)
    p2 = (ca * ln, rise - drop, sa * ln)
    # 叶轴比羽片窄、色更深：只改明度，位置/粗细保持原值（min y 逐位不变）
    if rachis:
        b.beam(p0, p1, hw, sh(col, 0.78))
        b.beam(p1, p2, hw * 0.72, sh(col, 0.86))
    pts = []
    for j in range(pairs):
        # 羽片分布在整个叶轴 8%~100%（原来 24%~80%，顶段叶轴裸露，读成梯子顶横杆）
        t = 0.08 + 0.92 * (j / max(pairs - 1, 1))
        if t <= 0.52:
            u = t / 0.52
            sx = p0[0] + (p1[0] - p0[0]) * u
            sy = p0[1] + (p1[1] - p0[1]) * u
            sz = p0[2] + (p1[2] - p0[2]) * u
        else:
            u = (t - 0.52) / 0.48
            sx = p1[0] + (p2[0] - p1[0]) * u
            sy = p1[1] + (p2[1] - p1[1]) * u
            sz = p1[2] + (p2[2] - p1[2]) * u
        pts.append((sx, sy, sz))
    for j, (sx, sy, sz) in enumerate(pts):
        # 相邻羽片沿叶轴的实际弧长间距（末片沿用前一段）
        k = min(j, pairs - 2) if pairs > 1 else -1
        if k >= 0:
            dx = pts[k + 1][0] - pts[k][0]
            dy = pts[k + 1][1] - pts[k][1]
            dz = pts[k + 1][2] - pts[k][2]
            sgap = math.sqrt(dx * dx + dy * dy + dz * dz)
        else:
            sgap = 0.12
        t = 0.08 + 0.92 * (j / max(pairs - 1, 1))
        bl = blade * (1.0 - 0.42 * t)
        dr = 0.05 + 0.20 * t
        off = 0.0015 if j % 2 else -0.0015   # 相邻羽片错开 3 mm，重叠处不打架
        # 2026-11-08 评审 4：羽片宽度原来只沿水平方向 (ca, sa) 展开，而叶轴是
        # 向上拱的，于是相邻羽片之间留出 dy 高的横向缝，整片叶读成「竖杆 + 一排
        # 横杆」的梯子，顶段还高出叶簇。这里改用叶轴的三维切线展开根/中/梢
        # 宽度，羽片沿弧线连续拼接，把叶轴完全包住。
        j0, j1 = max(j - 1, 0), min(j + 1, pairs - 1)
        tx3 = pts[j1][0] - pts[j0][0]
        ty3 = pts[j1][1] - pts[j0][1]
        tz3 = pts[j1][2] - pts[j0][2]
        tl3 = math.sqrt(tx3 * tx3 + ty3 * ty3 + tz3 * tz3) or 1.0
        tx3, ty3, tz3 = tx3 / tl3, ty3 / tl3, tz3 / tl3
        # 2026-11-08 复核 A5：梢端半宽 0.14S→0.30S。羽片是「根宽梢窄」的三角，
        # 梢端只有 1 cm 时侧视投影不足 1 px，MSAA 把它混成一根浅绿发丝
        # （3_right 三根、其中一根完全落在背景里）。加宽梢端让任何视角的
        # 投影都至少有 2~3 px 的实体宽度，不新增三角。
        # 根边半宽 0.62S：相邻羽片沿切线互相压住即可（拧转还会再补一层接触）。
        # 试过 0.88S 让末对羽片也咬合，但整片羽叶会连成平板，读作"宽叶菜"，
        # 所以退回 0.62S，悬空改由拧转的几何接触解决。
        wr, wt = 0.62 * sgap, 0.30 * sgap
        # 羽片沿叶轴密排，根边只沿切线占 1.24S（不朝叶轴方向长高），
        # 不再形成 19 cm 高的纵向鳍片（那正是上一版俯视看到的「顶横杆 + 小方孔」）。
        for s in (-1.0, 1.0):
            ex = sx + latx * bl * s + ca * bl * 0.30
            ez = sz + latz * bl * s + sa * bl * 0.30
            ey = sy + 0.012 - dr + off
            A0 = (sx - tx3 * wr, max(0.0, sy + 0.012 - ty3 * wr + off), sz - tz3 * wr)
            B0 = (sx + tx3 * wr, max(0.0, sy + 0.012 + ty3 * wr + off), sz + tz3 * wr)
            # 2026-11-08 复核 A5 三次：折脊方案本身会造出「悬空亮线」——
            # 脊线比叶面高 28 mm，正对脊线时只剩那一根 1 px 亮边。
            # 改为整片羽叶绕长轴交替拧 ±31.5°（相邻羽片反相）：羽叶仍是
            # 单个 quad，但平面不再和叶轴共面。取到 31.5° 而不是 12~23°，
            # 是因为相机 pitch=10°，小角度时仍有羽片平面与视线夹角趋近 0；
            # 31.5° 时侧视投影宽度 ≈ 2×0.3S×sin31.5° ≈ 1.4 cm（≥10 px）。
            sgn = 1.0 if (j % 2 == 0) else -1.0
            ey_r = ey + (math.sin(0.55 * sgn) * bl * s if roll else 0.0)
            A2 = (ex - tx3 * wt, max(0.0, ey_r - ty3 * wt), ez - tz3 * wt)
            B2 = (ex + tx3 * wt, max(0.0, ey_r + ty3 * wt), ez + tz3 * wt)
            if fold:
                M0 = ((A0[0] + A2[0]) * 0.5, (A0[1] + A2[1]) * 0.5 + 0.028,
                      (A0[2] + A2[2]) * 0.5)
                M1 = ((B0[0] + B2[0]) * 0.5, (B0[1] + B2[1]) * 0.5 + 0.028,
                      (B0[2] + B2[2]) * 0.5)
                a0, b0, a2, b2, m0, m1 = [b.v(*p) for p in (A0, B0, A2, B2, M0, M1)]
                c1 = sh(col, 1.02)
                c2 = sh(col, 0.96)
                if s > 0:
                    b.quad(a0, m0, m1, b0, c1)
                    b.quad(m0, a2, b2, m1, c2)
                else:
                    b.quad(a0, b0, m1, m0, c1)
                    b.quad(m0, m1, b2, a2, c2)
                continue
            a0, b0, a2, b2 = [b.v(*p) for p in (A0, B0, A2, B2)]
            if s > 0:
                b.quad(a0, a2, b2, b0, sh(col, 1.02))
            else:
                b.quad(a0, b0, b2, a2, sh(col, 1.02))
            if tip_cap and j >= cap_min_j:
                # 2026-11-08 复核 A5 收尾：羽片梢端补一块**端面** quad。
                # 病根：羽片是薄板，视线一旦沿羽片长轴看过去（0 号蕨叶的羽片
                # 横向正好落在 90° 视线上），整片羽叶的投影宽度趋于 0，MSAA
                # 把它混成隔几个像素一个点的虚线（3_right 两条、6_left 一条）。
                # 单靠把梢边加宽或拧转都无效——平面薄板在任何"沿板面看"的
                # 方向上都必然退化成线，只有立一块垂直于长轴的面才行。
                # 接法：端面**共用羽叶梢边的 A2/B2 两个顶点**，不是独立浮块，
                # 所以 island_check 不会把它算成隔离部件；法线沿 ±XZ 朝外、
                # 垂直于羽片长轴，正对那条视线时看到的是 2×wt 宽、0.9wt 高
                # 的实心面（≈27×12 px），虚线消失。
                tc = 0.9 * wt
                a3 = b.v(A2[0], A2[1] + tc, A2[2])
                b3 = b.v(B2[0], B2[1] + tc, B2[2])
                # 明度压 0.86（比叶面 1.02 暗一档）：端面读作叶尖的折边，
                # 不新增亮色/高饱和色，避免"把缺陷从看不见变成显眼"。
                if s > 0:
                    b.quad(a2, b2, b3, a3, sh(col, 0.86))
                else:
                    b.quad(a2, a3, b3, b2, sh(col, 0.86))


def _plant_cap(b, cx, cy, cz, r, h, col, seg=8):
    """菌盖：八棱回转的半球 + 外翻下垂盖缘（4 圈环带 = 32 quad）。

    rings 自下而上：盖缘先收到 0.92r，**再向内收到 0.18r 并压到柄顶下方**
    （这一步是 ③ 的补丁：原来盖底是敞口环，盖缘与柄在半径方向差 7 cm，
    整朵盖子在几何上是一顶悬空的帽子，island_check 实测浮空 7~18 mm），
    第二圈最宽 1.00r，再收到 0.72r / 0.12r —— 侧面读作"扣在柄上的伞"，
    底面多出来的一圈环带读作菌褶，同时与柄身实体相交。
    """
    revolve(b, [(cy - h * 0.20, r * 0.18), (cy - h * 0.12, r * 0.92),
                (cy + h * 0.10, r * 1.00),
                (cy + h * 0.62, r * 0.72), (cy + h, r * 0.12)],
            None, seg=seg, cx=cx, cz=cz,
            cols=[sh(col, 0.72), sh(col, 0.90), col, sh(col, 1.00)])


def _plant_tilt(b, i0, cx, cy, cz, ax, az, ang):
    """把 i0 之后的四边形绕水平轴 (ax, 0, az) 转过 ang（蘑菇的"斜"）。"""
    L = math.hypot(ax, az) or 1.0
    ax, az = ax / L, az / L
    ca, sa = math.cos(ang), math.sin(ang)
    seen = set()
    for qi in range(i0, len(b.q)):
        for vi in b.q[qi][:4]:
            if vi in seen:
                continue
            seen.add(vi)
            X, NZ, BY = b.pos[vi]
            Z = -NZ
            rx, ry, rz = X - cx, BY - cy, Z - cz
            dot = rx * ax + rz * az
            ux, uz = rx - dot * ax, rz - dot * az
            X2 = cx + dot * ax + ux * ca - az * ry * sa
            Y2 = cy + ry * ca + (az * ux - ax * uz) * sa
            Z2 = cz + dot * az + uz * ca + ax * ry * sa
            b.pos[vi] = (X2, -Z2, Y2)


def _plant_skew_end(b, ids, p0, p1, w, k):
    """把端面 ids（一圈环点，可含中心点）沿轴向按在 w 上的投影错位 → 斜切断口。"""
    u = [p1[i] - p0[i] for i in range(3)]
    L = math.sqrt(sum(c * c for c in u)) or 1e-6
    u = [c / L for c in u]
    pts = [(b.pos[i][0], b.pos[i][2], -b.pos[i][1]) for i in ids]
    cen = [sum(pt[j] for pt in pts) / len(pts) for j in range(3)]
    for n, i in enumerate(ids):
        d = sum((pts[n][j] - cen[j]) * w[j] for j in range(3))
        X = pts[n][0] + u[0] * d * k
        Y = pts[n][1] + u[1] * d * k
        Z = pts[n][2] + u[2] * d * k
        b.pos[i] = (X, -Z, Y)


def blade_quad(b, x, z, h, w, lean, col):
    """一片草叶 = 1 个四边形（底宽顶尖）。"""
    a = b.v(x - w, -0.04, z)
    c = b.v(x + w, -0.04, z)
    d = b.v(x + lean * h * 0.5, h, z + lean * h * 0.30)
    e = b.v(x - w * 0.34 + lean * h * 0.5, h, z + lean * h * 0.30)
    b.quad(a, c, d, e, col)


def blade_dry_quad(b, x, z, h, w, lean, cols):
    """枯草叶：同一片叶分底/中/尖三段（3 quad），颜色按段硬切。"""
    c0, c1, c2 = cols
    stops = ((0.0, w), (0.45, w * 0.80), (0.78, w * 0.50), (1.0, w * 0.14))
    cols3 = (c0, c1, c2)
    for i in range(3):
        y0, w0 = stops[i]
        y1, w1 = stops[i + 1]
        ox0, oz0 = lean * h * y0 * 0.6, lean * h * y0 * 0.30
        ox1, oz1 = lean * h * y1 * 0.6, lean * h * y1 * 0.30
        a = b.v(x - w0 + ox0, y0 * h - 0.03, z + oz0)
        c = b.v(x + w0 + ox0, y0 * h - 0.03, z + oz0)
        d = b.v(x + w1 + ox1, y1 * h, z + oz1)
        e = b.v(x - w1 + ox1, y1 * h, z + oz1)
        b.quad(a, c, d, e, cols3[i])


def _plant_erect_blade(b, x, z, h, w, lean, col, ang=0.0, y=0.0, tip_w=0.45,
                       tip_dx=0.0, tip_dz=0.0):
    """草簇直立宽叶（2 quad / 4 tri），叶缘 alpha=0 供 shader 压暗描边。

    叶宽沿主方向 d（x/z），叶面法线 = p（ang=0 时 +Z）。两半共享中缝：
    外缘 alpha=0（压暗）、中缝 alpha=1（保持草色）；叶尖宽度 tip_w×w。
    lean 是沿 d 的叶尖位移（扇形散开），tip_dx/tip_dz 是全簇共享的额外地偏移
    （统一风向，让所有叶尖朝同一侧倒）。
    绕序：左半 (根左→根中→尖中→尖左)，右半 (根中→根右→尖右→尖中)，
    两半法线都 = +p。
    """
    ca, sa = math.cos(ang), math.sin(ang)
    w2 = w * tip_w
    lx, lz = x - ca * w, z - sa * w
    rx, rz = x + ca * w, z + sa * w
    tx, tz = x + ca * lean + tip_dx, z + sa * lean + tip_dz
    tlx, tlz = tx - ca * w2, tz - sa * w2
    trx, trz = tx + ca * w2, tz + sa * w2
    i_rl = b.v(lx, y, lz)
    i_rc = b.v(x, y, z)
    i_rr = b.v(rx, y, rz)
    i_tc = b.v(tx, y + h, tz)
    i_tl = b.v(tlx, y + h, tlz)
    i_tr = b.v(trx, y + h, trz)
    c_edge = (col[0], col[1], col[2], 0.0)
    c_mid = (col[0], col[1], col[2], 1.0)
    b.quad(i_rl, i_rc, i_tc, i_tl, [c_edge, c_mid, c_mid, c_edge])
    b.quad(i_rc, i_rr, i_tr, i_tc, [c_mid, c_edge, c_edge, c_mid])


def _erect_clump(seed, n, h, col_fn, max_r=0.110):
    """常规草簇（2026-12-03 十轮）：共根扇形草丛 —— 一簇读成一团，不是一排叶。

    与八轮（叶片分散站在 0.10 m 圆盘上）的区别：
      * 所有叶片的**叶根收拢**在 1.5 cm 的小圆里，基宽 7~9.4 cm 互相叠合
        → 草丛下半截是一个实心整体，不再读成「一片一片独立的叶子」；
      * 叶片沿各自的径向外倒（外圈倒得多、内圈近乎直立），只有叶尖散开，
        整个簇的外轮廓是一把从一点长出来的草；
      * 全簇再叠加同一个 +X 风向位移，扇形朝同一侧梳，方向仍然统一；
      * 高度分三档（1.0 / 0.78 / 0.55 h）交错，长叶之间夹短叶 → 叶尖参差；
      * 叶缘 alpha=0 供 shader 描边，簇内叶与叶在上半段仍有分界。
        每片 2 quad / 4 tri。
    """
    rng = random.Random(seed)
    b = Q.QB()
    count = max(8, n)
    root_r = 0.015          # 共根：叶根都收在这点小圆里
    wind = h * 0.12         # 全簇统一风向位移（+X）
    # 三档高度：长 / 中 / 短交错，避免整簇齐头
    h_tiers = (1.00, 0.78, 0.55)
    for k in range(count):
        t = (k + 0.5) / float(count)
        a = k * 2.399963229728653 + rng.uniform(-0.15, 0.15)
        ca, sa = math.cos(a), math.sin(a)
        rr = root_r * math.sqrt(t)
        x = ca * rr
        z = sa * rr
        tier = h_tiers[int(((k * 37 + 11) % 97) / 97.0 * 3.0) % 3]
        hh = h * (0.55 + 0.45 * (1.0 - t)) * tier * rng.uniform(0.95, 1.05)
        w = 0.030 + 0.010 * (((k * 29 + 5) % 11) / 10.0)
        # 径向外倒：内圈近直立，外圈倒得最多 → 扇形
        lean = hh * (0.08 + 0.42 * t)
        _plant_erect_blade(b, x, z, hh, w, lean, col_fn(k, rng), ang=a,
                           tip_w=0.18, tip_dx=wind)
    return b


def _clump_blade(b, x, z, h, w, ang, lean, col, y0=-0.03, droop=0.0, segs=3):
    """大草丛单叶：根 → 中 → 尖多段外拱成弯叶（segs=3 → 3 quad / 6 tri）。

    叶宽沿切向（垂直于外倒方向 ang），叶面因此朝外上方；根在 (x,y0,z)，
    沿 ang 外倒 lean 米、抬高 h 米。droop（0..1）越大，叶尖越往下挂：
    内圈直立叶 droop≈0（叶尖最高），外圈叶 droop→1（叶尖低于中段）。
    顶点色沿叶长四档：根 0.70 → 0.88 → 1.02 → 尖 1.12。

    UV.x = 跨叶宽坐标（左缘 0 → 右缘 1），UV.y = 沿叶长（根 0 → 尖 1）。
    着色器靠 UV.x + fwidth 画恒定像素宽的叶缘墨线（2026-12-04）；每段 quad 各自
    跨满 0→1，所以只有叶的两条长边出线，中间接缝不出线。

    注意：glTF 导出把 COLOR_0 写成 **VEC3**，alpha 到不了 Godot，所以任何靠
    COLOR.a 的机制（叶缘描边、逐叶随机）在这批资产上都不生效；逐叶差异只能烘进 RGB。
    """
    ca, sa = math.cos(ang), math.sin(ang)
    px, pz = -sa, ca
    if segs >= 3:
        # (高度比, 外倒比, 宽度比, 明度)
        secs = ((0.00, 0.00, 1.00, 0.62),
                (0.42, 0.20, 0.90, 0.86),
                (0.74 - 0.08 * droop, 0.60, 0.62, 1.04),
                (1.00 - 0.42 * droop, 1.00, 0.16, 1.16))
        vfrac = (0.0, 0.36, 0.72, 1.0)
    else:
        # 多边形风格（2026-12-04 用户口径「去掉黑线轮廓线，走多边形风格」）：墨线
        # 关掉后叶片只能靠块面明暗分出来，所以明度档从 0.70/0.96/1.12 拉到
        # 0.62/0.92/1.18 —— 根暗、尖亮，两段之间的折面就是一条明暗交界线。
        secs = ((0.00, 0.00, 1.00, 0.62),
                (0.62 - 0.10 * droop, 0.42, 0.80, 0.92),
                (1.00 - 0.30 * droop, 1.00, 0.18, 1.18))
        vfrac = (0.0, 0.55, 1.0)
    rings = []
    for (hk, lk, wk, ck) in secs:
        cx, cz = x + ca * lean * lk, z + sa * lean * lk
        ww = w * wk
        cc = tuple(min(1.0, c * ck) for c in col)
        rings.append((b.v(cx - px * ww, y0 + h * hk, cz - pz * ww),
                      b.v(cx + px * ww, y0 + h * hk, cz + pz * ww), cc))
    for i in range(len(rings) - 1):
        (a0, a1, ca_), (m0, m1, cm_) = rings[i], rings[i + 1]
        v0, v1 = vfrac[i], vfrac[i + 1]
        b.quad(a0, a1, m1, m0, [ca_, ca_, cm_, cm_],
               uv=[(0.0, v0), (1.0, v0), (1.0, v1), (0.0, v1)])


def _clump_scatter(seed, n, h, r_max=0.60, w_rng=(0.034, 0.052), base=None,
                   root_r=0.035, tall_k=0.30, segs=3, root_disc=True):
    """大草丛（2026-12-04，用户口径「不做草皮，做大草丛，草丛是那种普通的草」）：
    n 片细长宽叶共根扇形外倒，叶尖外拱下挂。

    与草皮（每根叶自己一个根、铺满圆盘）相反：
      * 所有叶根收在 root_r 的小圆里，基宽互相叠合 → 下半截是一个实心草团，
        不是散叶；一株就是一个剪影，占一大片；
      * 内圈叶高、近直立，外圈叶矮、倒得多且叶尖下挂 → 外轮廓是一把从一点
        长出来的普通草，不是剑麻那种直刺，也不是十字面片；
      * 每片叶 segs 段外拱（近景 3 quad / 6 tri）→ 弯叶有弧度；
      * 叶宽沿切向 + UV.x 跨叶宽 → 着色器叶缘墨线照旧可用（线条不靠建模）。
    2026-12-05 加土色根座（root_disc）：草从一小块土里长出来 —— 没有它草是直接
    戳在草地上的，和土包/坑/裸土片放在一起时像贴上去的。8 quad / 16 tri。
    """
    rng = random.Random(seed)
    b = Q.QB()
    c0 = base or C_GRASS
    if root_disc:
        seg = 6
        d0, _ = _ground_ring(b, 0.20, -0.012, seg, 0, 0, 0.37, 0.16, rng)
        d1, _ = _ground_ring(b, 0.145, 0.014, seg, 0, 0, 0.12, 0.14, rng)
        _ground_band(b, d0, d1, sh(C_SOIL_G, 0.90), 1.00, lit_amp=0.22)
        # 顶盖：六边形拆 2 个 quad，法线朝 +Y（顶点序 0,3,2,1 / 0,5,4,3）
        b.quad(d1[0], d1[3], d1[2], d1[1], sh(C_SOIL_G, 1.04))
        b.quad(d1[0], d1[5], d1[4], d1[3], sh(C_SOIL_G, 0.96))
    for k in range(n):
        t = (k + 0.5) / float(n)
        a = k * 2.399963229728653 + rng.uniform(-0.22, 0.22)
        rr = root_r * math.sqrt(t)
        x = math.cos(a) * rr
        z = math.sin(a) * rr
        # 内圈高、外圈矮；再叠三档高度交错，长叶之间夹短叶 → 叶尖参差。
        tier = (1.00, 0.86, 0.72)[int(((k * 37 + 11) % 97) / 97.0 * 3.0) % 3]
        hh = h * (1.0 - tall_k * t) * tier * rng.uniform(0.95, 1.05)
        lean = r_max * (0.10 + 0.90 * (t ** 0.85))
        w = rng.uniform(w_rng[0], w_rng[1])
        col = sh(c0, rng.uniform(0.92, 1.10))
        # 约两成叶再压一档，给草团内部留出深浅变化。选叶走黄金比低差异序列
        # （不消耗 rng → 几何与配色分布不变）。压暗只动明度 → 色相/饱和度不变。
        if (k * 0.6180339887) % 1.0 < 0.20:
            col = (col[0] * 0.80, col[1] * 0.80, col[2] * 0.80)
        _clump_blade(b, x, z, hh, w, a, lean, col, droop=t, segs=segs)
    return b


def build_grass(seed=41, n=9, h=0.62):
    """常规大草丛：9 片宽叶 × 2 段 = 36 tri，一株覆盖约 1 m²。

    2026-12-04 多边形风格：墨线关掉后 16 片窄叶会糊成一团（原来靠线分叶），
    改成少而宽（半宽 5.5~8 cm）+ 两段硬折面，叶片靠块面明暗分出来。
    """
    b = _clump_scatter(seed, n, h, r_max=0.60, w_rng=(0.055, 0.080), segs=2)
    return b, "qt_grass"


def build_grass_tall(seed=43):
    """高草丛（草甸层）：8 片宽叶 × 2 段 = 32 tri，更高更散。"""
    b = _clump_scatter(seed, 8, 0.88, r_max=0.66, w_rng=(0.060, 0.085), segs=2)
    return b, "qt_grass_tall"


def build_grass_lod(seed=46):
    """远景草（LOD1）：5 片宽叶 × 2 段 = 20 tri，叶宽加一档保住远景覆盖率。"""
    b = _clump_scatter(seed, 5, 0.58, r_max=0.55, w_rng=(0.075, 0.105), segs=2)
    return b, "qt_grass_lod"


def _lawn_quad_blade(b, x, y, z, ang, ln, h, w, col):
    """草毯用单 quad 短叶（2 tri）：根在 (x,y,z)，沿 ang 外倒 ln 米、抬高 h 米。

    与 _plant_blade 的三段折叶不同：这里只留一片贴地薄片，供「草毯面」上的
    高频碎叶与边沿碎叶使用。绕序按「根左→根右→尖右→尖左」，法线朝上，
    cull_back 下从上方/斜上方可见。
    """
    ca, sa = math.cos(ang), math.sin(ang)
    px, pz = -sa, ca
    tx, tz = x + ca * ln, z + sa * ln
    # 2026-12-02 三轮：叶尖收成尖（0.74 → 0.30）——单 quad 的草茬要读成「叶」
    # 而不是「深色小木片」，靠的就是这个尖角剪影；宽度不再靠叶尖撑。
    w1 = w * 0.30
    a = b.v(x - px * w, y, z - pz * w)
    c = b.v(x + px * w, y, z + pz * w)
    d = b.v(tx + px * w1, y + h, tz + pz * w1)
    e = b.v(tx - px * w1, y + h, tz - pz * w1)
    b.quad(a, c, d, e, col)


def _lawn_erect_blade(b, x, y, z, ang, h, w, lean, col):
    """草毯用直立单叶（1 quad / 2 tri）：宽度沿主方向，叶面法线朝 ±p。

    与 _lawn_quad_blade 的区别：宽度沿主方向（不是垂直主方向），叶片立起来，
    叶面朝向相机的 p 方向；倾角只有 3~8°，单根叶是清晰竖线，不再平摊贴地。
    绕序：根左→根右→尖右→尖左，法线 = +p（ang=0 时 +Z）。
    """
    ca, sa = math.cos(ang), math.sin(ang)
    a = b.v(x - ca * w, y, z - sa * w)
    c = b.v(x + ca * w, y, z + sa * w)
    tx = x + ca * lean
    tz = z + sa * lean
    w2 = w * 0.28
    d = b.v(tx + ca * w2, y + h, tz + sa * w2)
    e = b.v(tx - ca * w2, y + h, tz - sa * w2)
    b.quad(a, c, d, e, col)


def build_lawn(seed=47):
    """连续草毯地砖（2026-12-02 六轮）：2.2×2.2 m 草皮面 + 直立成排草叶。

    这一版把叶片从「平摊笔触」改成「垂直地面的单根竖叶」：
      * 叶宽沿主方向、叶面法线朝 p；实例 yaw 固定 12°，砖与砖朝向延续；
      * 叶倾角只有 3~8°（lean 0.05~0.15×h），单根是清晰竖线，不贴地；
      * 6 行 × 18 列规则格，位置 ±8 mm 抖动；叶高/叶宽按行列 sin 走节奏；
      * 底板 7×7 = 98 tri；草叶 108 片 = 216 tri；沿边 12 片 = 24 tri；
        合计 338 tri / 砖（比上一版 362 更低）。
    逐实例色由 world_gen 的 INSTANCE_CUSTOM 给（abs_pal=1，绑定当地地面色）。
    """
    rng = random.Random(seed)
    b = Q.QB()
    n = 7
    half = 1.10
    step = (half * 2.0) / n

    def h_at(i, j):
        if i <= 0 or i >= n or j <= 0 or j >= n:
            return 0.0
        u = float(i) / n
        v = float(j) / n
        n1 = 0.5 + 0.5 * math.sin(u * math.tau + 0.7) * math.cos(v * math.tau - 0.4)
        n2 = 0.5 + 0.5 * math.sin(u * math.tau * 2.3 + 2.1) * math.sin(v * math.tau * 2.7 - 1.3)
        return 0.025 + 0.055 * (0.66 * n1 + 0.34 * n2)

    # ---- 底板：7×7 格子。绕序 (i,j)→(i,j+1)→(i+1,j+1)→(i+1,j)，法线朝上 ----
    idx = []
    for j in range(n + 1):
        row = []
        for i in range(n + 1):
            row.append(b.v(-half + step * i, h_at(i, j), -half + step * j))
        idx.append(row)
    for j in range(n):
        for i in range(n):
            hy = (h_at(i, j) + h_at(i + 1, j) + h_at(i, j + 1) + h_at(i + 1, j + 1)) * 0.25
            col = sh(C_GRASS, 0.84 + 0.20 * (hy / 0.08))
            b.quad(idx[j][i], idx[j + 1][i], idx[j + 1][i + 1], idx[j][i + 1], col)

    # ---- 直立草叶：6 行 × 18 列，全部朝局部 +X，偏航 ±5° ----
    # 行距 0.34 m、列距 0.113 m；叶宽 2.6~4.6 cm < 列距 → 每根都能单独读出来。
    rows, cols = 6, 18
    for r in range(rows):
        for c in range(cols):
            v = -1.02 + (r + 0.5) * (2.04 / rows)
            u = -1.02 + (c + 0.5) * (2.04 / cols)
            u += rng.uniform(-0.008, 0.008)
            v += rng.uniform(-0.008, 0.008)
            gi = int(round((u + half) / step))
            gj = int(round((v + half) / step))
            gi = max(0, min(n, gi))
            gj = max(0, min(n, gj))
            by = h_at(gi, gj) + 0.004
            ang = rng.uniform(-0.087, 0.087)          # ±5°
            ph = r * 1.7 + c * 0.43
            bh = 0.205 + 0.038 * math.sin(ph) + rng.uniform(-0.006, 0.006)
            bw = 0.018 + 0.005 * math.sin(ph + 1.7) + rng.uniform(-0.0015, 0.0015)
            # 3~8° 的极轻前倾：远看仍是竖线，近看有统一方向的「叶尖指向」。
            lean = bh * (0.10 + 0.05 * math.sin(ph + 0.5))
            _lawn_erect_blade(b, u, by, v, ang, bh, bw, lean,
                              sh(C_GRASS, 0.94 + 0.08 * math.sin(ph + 2.0)))

    # ---- 沿边：12 片直立单叶，接住砖边并延续行方向 ----
    for k in range(12):
        side = k % 4
        f = (float(k // 4) + 0.5) / 3.0
        if side == 0:
            x, z = -1.04 + 2.08 * f, -1.03
        elif side == 1:
            x, z = 1.03, -1.04 + 2.08 * f
        elif side == 2:
            x, z = 1.04 - 2.08 * f, 1.03
        else:
            x, z = -1.03, 1.04 - 2.08 * f
        bh = rng.uniform(0.16, 0.22)
        _lawn_erect_blade(b, x, 0.0, z, rng.uniform(-0.07, 0.07),
                          bh, rng.uniform(0.014, 0.021),
                          bh * rng.uniform(0.08, 0.16), sh(C_GRASS, 0.90))
    return b, "qt_lawn"


def _bias_face_to_sun_h(b, qi, sun_h):
    """把第 qi 个 quad 的面法线绕竖直轴转到太阳水平方位（俯仰分量不变）。

    2026-11-08 缺陷回收专用：只写顶点法线，不动几何、不动剪影、不动全局光照。
    模型的竖直轴是 y（b.pos 里存的是 Blender 坐标 (x, -z, y)）。
    sun_h 是太阳入射方向在模型 xz 平面的投影（已归一化）。
    """
    q = b.q[qi]
    p0, p1, p2 = b.pos[q[0]], b.pos[q[1]], b.pos[q[2]]
    u = [p1[k] - p0[k] for k in range(3)]
    v = [p2[k] - p0[k] for k in range(3)]
    n = [u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2],
         u[0] * v[1] - u[1] * v[0]]
    L = math.sqrt(sum(t * t for t in n)) or 1.0
    n = [t / L for t in n]
    nm = (n[0], n[2], -n[1])          # Blender -> 模型
    hl = math.hypot(nm[0], nm[2])
    m = (sun_h[0] * hl, nm[1], sun_h[1] * hl)
    b.bias_normal(qi, (m[0], -m[2], m[1]))   # 模型 -> Blender


def _quad_normal(b, qi):
    """按 b.q 的绕向取第 qi 个 quad 的面法线（Blender 坐标）。"""
    p0, p1, p2 = b.pos[b.q[qi][0]], b.pos[b.q[qi][1]], b.pos[b.q[qi][2]]
    u = [p1[k] - p0[k] for k in range(3)]
    v = [p2[k] - p0[k] for k in range(3)]
    n = [u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2],
         u[0] * v[1] - u[1] * v[0]]
    L = math.sqrt(sum(t * t for t in n)) or 1.0
    return tuple(t / L for t in n)


def _frame_split_cap(b, qi, inset=0.74):
    """把细秆变径处的水平盖面拆成「4 条边条 + 1 个中心面」。

    2026-11-08 缺陷回收（5_left 0.460,0.472 的 1 px 折面亮线）：下段秆半宽 0.009、
    上段秆 0.007，接缝盖面沿四周露出约 2 mm，正对太阳（sun dot 0.86）读成一条亮线。
    单面偏置只能取两侧邻面亮度的中间值（残差 ±21 级）且随视角反转，压不下去。
    这里把盖面按四条边拆开：每条边条继承**跨这条边的那个侧面**的法线（色也相同），
    于是边条与相邻侧面渲染值完全一致，亮线消失；拆成 4 条边条而不是 2 条，是因为
    方形截面的四条边在任一视角都会露出两条（相邻而非相对），2 条盖不住。
    中心面缩到 0.74（半径 6.7 mm < 上段秆 7 mm）藏在上段秆截面之下。
    """
    ids = list(b.q[qi][:4])
    col = b.q[qi][4]
    P = [Vector(b.pos[i]) for i in ids]
    C = (P[0] + P[1] + P[2] + P[3]) / 4.0
    nb = []
    for k in range(4):
        e = {ids[k], ids[(k + 1) % 4]}
        nk = None
        for j, qq in enumerate(b.q):
            if j != qi and e.issubset(set(qq[:4])):
                nk = _quad_normal(b, j)
                break
        nb.append(nk)
    inner = []
    for p in P:
        b.pos.append(tuple(C + (p - C) * inset))
        inner.append(len(b.pos) - 1)
    for k in range(4):
        qu = (ids[k], ids[(k + 1) % 4], inner[(k + 1) % 4], inner[k], col)
        if k == 0:
            b.q[qi] = qu
            if nb[k]:
                b.bias_normal(qi, nb[k])
        else:
            b.q.append(qu)
            if nb[k]:
                b.bias_normal(len(b.q) - 1, nb[k])
    b.q.append((inner[0], inner[1], inner[2], inner[3], col))


def build_grass_dry(seed=45):
    """干草丛：9 片宽叶 × 2 段 = 36 tri（多边形风格，与 qt_grass 同规格）。"""
    b = _clump_scatter(seed, 9, 0.56, r_max=0.56, w_rng=(0.055, 0.078),
                       base=C_DRY_M, segs=2)
    return b, "qt_grass_dry"


def build_shrub(seed=47):
    """灌木：6 团叶球叠成一体——中心大球 + 顶部冠球 + 左右侧球 + 前后小球。

    旧版是 3 团压扁块，块与块之间断得开，斜视下读成"三块石头"。这一版用
    lump 曲面球簇：中心球把体量撑起来，冠球抬出圆顶，侧球把冠幅推到 1.55 m，
    前后小球补出进深；每球按高度做暗→亮的渐变，底部球压到 -0.022 贴地。
    """
    rng = random.Random(seed)
    b = Q.QB()
    # (中心x, 中心高, 中心z, 半径, 压扁, 色, res)
    lobes = ((0.00, 0.1271, 0.00, 0.50, 0.71, C_LEAF, 2),
             (0.03, 0.420, 0.02, 0.34, 0.60, C_LEAF_L, 2),
             (0.46, 0.155, 0.10, 0.38, 0.62, C_LEAF_D, 2),
             (-0.44, 0.170, -0.12, 0.37, 0.63, C_LEAF, 2),
             # 2026-11-08 评审 15：后/前两团原为 res=1（每面 1 格 = 立方体），
             # 在叶团表面露出矩形顶面和平直侧边（左 (0.30,0.51)、右 (0.71,0.53)、
             # 下缘 (0.47,0.70)）。改 res=2，与其余四团同精度。
             (0.04, 0.135, -0.40, 0.32, 0.58, C_LEAF_D, 2),
             (-0.08, 0.128, 0.39, 0.29, 0.56, C_LEAF_L, 2))
    for (cx, cy, cz, rad, sq, col, res) in lobes:
        # 叶球底（2026-11-07 B-01）：默认渐变底 0.62 在斜视下把整丛底部压成黑团，
        # 这里单独抬到 0.70（仍在一个明度档内），只有最底一圈还留暗。
        _plant_lobe(b, (cx, cy, cz), rad, rng, col, res=res, sq=sq,
                    c_bot=sh(col, 0.70))
    b.weld(1e-4)
    return b, "qt_shrub"


def build_fern(seed=53):
    """蕨：5 片拱起后下垂的蕨叶——两段折线叶轴 + 每片 8 对折脊羽片。

    旧版羽片是沿叶轴 4 cm 宽的窄板，正视只剩叶轴线条，整丛读成铁丝骨架。
    羽片按相邻间距 S 做宽：基部 1.25S、中部 1.45S、梢部 0.50S，相邻羽片
    重叠 20~31%，连成连续的羽状叶幕。

    2026-11-08 复核 N2：羽片由 1 个 quad 改成沿长轴对折的 2 个 quad，
    侧视不再退化成 1 px 细丝；羽片对数 10→8、叶轴梁不再单独画（羽片根边
    已沿切线互相压住、两侧共用同一条根边，叶轴被完全包住）。

    2026-11-08 复核 A5 收尾：上一版靠「整片羽叶绕长轴交替拧 31.5°」把羽片
    从平面掰成扭曲面，仍留下 2 处 <2 px 点状虚线（梢角一带）。实测投影探针
    定位到：虚线是 0 号蕨叶的羽片被 90° 相机**沿根边方向**看过去，
    整片羽叶退化成 132 px 长的一条线。端面只挡得住「沿长轴」那条视线，
    挡不住「沿根边」这条，所以两件事一起做：
      · 保留 roll 拧转（正是它让羽片不再是平面薄板，沿根边看时投影有宽度）；
      · 每片羽叶再在梢边加一块端面 quad（tip_cap=True，见 _plant_frond），
        管住沿长轴那条视线；
      · 端面只加在外侧 4 对羽片上（cap_min_j=4，也就是真正会探出轮廓的
        梢端），内侧 4 对保持单 quad：
        5 × 8 × 2 = 80 片羽叶 + 40 块端面 = 120 quad = **240 tri**，
        低于地被 320 上限（余量 80）。羽片对数与宽度都不动，造型不变。
    """
    rng = random.Random(seed)
    b = Q.QB()
    # 2026-11-08 复核 A5 收尾：整株再绕竖轴 +9°（0.157 rad）。原因是 5 片蕨叶
    # 按 72° 均布、相机按 0/90/180/270 四向布置，原相位下 1 号叶（89.2°）的
    # 羽片平面与 90° 视线、其横向与 180° 视线各只差 0.8°，羽片投影宽度趋 0，
    # 沿叶片边缘只剩几个像素的点状虚线。转 9° 后最坏偏角 8.2°，投影宽度
    # ≈ W·sin8.2° ≈ 7 px，不再出现亚像素边。蕨类是辐射对称的丛生件，
    # 整体相位不影响造型，只是躲开"正对叶片平面"的机位。
    for i in range(5):
        a = i * math.tau / 5.0 + 0.3 + 0.157
        ln = rng.uniform(0.55, 0.80)
        _plant_frond(b, a, ln, 0.600, 0.145,
                     C_LEAF if i % 2 else C_LEAF_L,
                     pairs=8, hw=0.015, blade=0.24, y0=0.0078,
                     fold=False, rachis=False, roll=True,
                     tip_cap=True, cap_min_j=4)
    _center_xz(b)
    return b, "qt_fern"


def build_shrub_conifer(seed=73):
    """针叶矮灌：6 个交叠的不规则叶团堆成一丛，贴地、冠幅大于高度。

    v18 版是 3 层同心八棱台，层间侧壁露在外面 → 一摞塑料盘 / 小圣诞树，且悬空 4.4 cm。
    改成同心层会一直是「台阶」，所以换结构：不再画一圈圈同心环，而是用 6 个大小、
    位置、相位各不相同的**叶团**互相交叠，只在地面留一个共用的贴地底面。
    ①贴地：每个叶团的最底环都在 y=0，min.y = 0（原 0.0441 悬空）；
    ②叶团：低环(y0,r) → 中环(0.46h, 0.84r) → 顶环(0.82h, 0.40r) → 收成小尖，
       逐顶点半径抖动 ±14.5%、高度 ±1.8 cm，任何一环都不是正圆；
    ③叠放：中心一团最高（0.72 m），四周 4 团 0.43~0.55 m，前侧再压 1 团 0.34 m，
       冠幅 0.85 m / 总高 0.72 m，宽高比 1.18，读作「灌」；
    ④外沿 6 束短针打破圆边，方向沿团心外法线再偏一点。（2026-11-08 评审 2 已删）
    6 团 × 3 环带 × 8 = 144 quad + 6 束针叶 12 quad = 156 quad = 312 tri（历史值；
    2026-11-08 评审 2 后为 6 团 × 3 环带 × 6 + 6 盖 × 2 = 120 quad = 240 tri）。
    """
    rng = random.Random(seed)
    b = Q.QB()
    # 2026-11-08 评审 2（5 个锥顶敞口 + 交接处细三角片穿出）：
    #   ① seg 8→6：腾出三角预算给顶盖，且六棱锥的顶面更小；
    #   ② 每个叶团顶环从 r=0.06 收到 0.02，并用 2 个 quad 封盖（原来顶环是敞口，
    #      俯视能看到环状开口和内部暗面）；
    #   ③ 删掉 6 束「短针」—— 它们就是交接处穿出的细三角片，且两侧透背景；
    #   ④ 中层/顶环半径 0.84/0.52 → 0.90/0.62，相邻叶团多交叠 6~10%，
    #      消除锥体之间的透背景缝。
    # 6 团 × 3 环带 × 6 = 108 quad + 6 盖 × 2 = 120 quad = 240 tri（预算 320）。
    seg = 6

    def ring(y, r, jit=0.0, yjit=0.0, ox=0.0, oz=0.0, phase=0.0):
        ids, pts = [], []
        for i in range(seg):
            a = phase + i / seg * math.tau
            rr = r * (1.0 + rng.uniform(-jit, jit))
            yy = y + (rng.uniform(-yjit, yjit) if yjit else 0.0)
            x, z = ox + math.cos(a) * rr, oz + math.sin(a) * rr
            pts.append((x, yy, z))
            ids.append(b.v(x, yy, z))
        return ids, pts

    def band(lo, hi, col, k=1.0):
        for i in range(seg):
            j = (i + 1) % seg
            a = (i + 0.5) / seg * math.tau
            lit = 0.74 + 0.50 * (0.5 + 0.5 * math.cos(a - 3.927))
            b.quad(lo[i], hi[i], hi[j], lo[j], sh(col, lit * k))

    # 叶团表：圆心 (cx, cz)、底面半径 r、目标高 h、相位
    CLUMPS = (
        (0.000, 0.000, 0.255, 0.720, 0.00),
        (0.205, 0.060, 0.215, 0.500, 0.37),
        (-0.190, 0.105, 0.205, 0.455, -0.28),
        (0.055, -0.220, 0.225, 0.545, 0.71),
        (-0.070, 0.205, 0.200, 0.430, -0.62),
        (0.235, -0.155, 0.165, 0.345, 0.19),
    )
    for (cx, cz, r, h, ph) in CLUMPS:
        # 最底环不给高度抖动，保证整件 min.y 恰为 0
        r0 = ring(0.000, r, 0.145, 0.000, cx, cz, ph)[0]
        r1 = ring(h * 0.46, r * 0.90, 0.145, 0.018, cx, cz, ph + 0.14)[0]
        r2 = ring(h * 0.80, r * 0.62, 0.150, 0.014, cx, cz, ph - 0.11)[0]
        r3 = ring(h, 0.020, 0.20, 0.000, cx, cz, ph + 0.05)[0]
        # 底层叶团（2026-11-07 B-01）：0.96 的压暗取消，最下段只比中层暗一档
        band(r0, r1, C_LEAF_D, 1.00)
        band(r1, r2, C_LEAF, 1.10)
        band(r2, r3, C_LEAF, 1.18)
        # 顶盖：六边形拆 2 个 quad，法线朝 +Y（顶点序 0,3,2,1 / 0,5,4,3）
        b.quad(r3[0], r3[3], r3[2], r3[1], sh(C_LEAF, 1.18))
        b.quad(r3[0], r3[5], r3[4], r3[3], sh(C_LEAF, 1.18))

    # 水平居中（G8）：抖动会让 bbox 中心偏出 5 cm，最后统一平移回来
    xs = [p[0] for p in b.pos]
    zs = [p[1] for p in b.pos]
    mx = (min(xs) + max(xs)) * 0.5
    mz = (min(zs) + max(zs)) * 0.5
    b.pos = [(x - mx, z - mz, y) for (x, z, y) in b.pos]
    return b, "qt_shrub_conifer"


def build_fern_tall(seed=77):
    """高蕨：5 片"先扬后俯"的宽羽蕨叶，每片两段折线叶轴 + 5 对两折羽片。

    旧版 7 片薄羽叶正视仍是 7 根骨架：羽片只有 4 cm 宽、还朝下单面，几乎看不见。
    这一版减到 5 片但每片做满宽羽片（基部 1.25S、中部 1.45S、梢部 0.50S，相邻
    重叠 20~31%），羽片两折（平展 1.05 / 下垂 0.72），远看是 5 片耷拉下来的
    羽状大叶；5×5 对共 320 tri，总高仍由叶轴 p1 决定（1.20 m，原 1.209 m）。
    """
    rng = random.Random(seed)
    b = Q.QB()
    n = 5
    for i in range(n):
        a = math.tau * i / n + rng.uniform(-0.10, 0.10)
        ln = rng.uniform(0.62, 0.72)
        tip = 1.30 * rng.uniform(0.95, 1.0)
        col = C_LEAF_L if i % 2 == 0 else C_LEAF
        _plant_frond(b, a, ln, tip * 0.93, tip * 0.34, col,
                     pairs=5, hw=0.022, blade=0.28, y0=0.0264)
    return b, "qt_fern_tall"


def build_mushroom_cluster(seed=79):
    """菌群：5 朵蘑菇，菌柄六棱细圆台、菌盖八棱球冠；一正一斜。

    旧版盖径 0.41 m 而总高只有 0.34 m，读成压扁的飞碟。这一版把盖径收到
    0.20~0.24 m，盖高/盖半径 = 0.925（近半球，鼓度足够）；盖整体上移 0.022 m，
    柄多露出 0.021~0.025 m，菌柄与倾倒角保持原值（min y 逐位不变）。
    最大盖顶 0.338 m，总高 0.343 m（原 0.346 m，-0.9%）。
    """
    rng = random.Random(seed)
    b = Q.QB()
    # (x, z, 柄高, 柄径基准, 盖色, 倾倒角, 盖半径)
    spots = [(0.00, 0.02, 0.22, 0.16, C_SHROOM, 0.00, 0.120),
             (0.17, 0.12, 0.15, 0.12, C_SHROOM, 0.00, 0.105),
             (-0.15, 0.09, 0.18, 0.14, C_SHROOM, 0.00, 0.110),
             (0.08, -0.18, 0.12, 0.10, C_BERRY, -0.22, 0.100),
             (-0.14, -0.15, 0.14, 0.11, C_SHROOM, 0.33, 0.100)]
    for (x, z, h, r, col, tilt, cr) in spots:
        lx, lz = rng.uniform(-0.03, 0.03), rng.uniform(-0.03, 0.03)
        i0 = len(b.q)
        # 柄：6 棱细圆台（底半径 0.28r、顶 0.22r），根部压到 +0.005
        revolve(b, [(0.005, r * 0.28), (h, r * 0.22)], sh(C_PLASTER, 0.94),
                seg=6, cx=x, cz=z)
        # 盖：球冠 h/r=0.925；上移 0.022 让柄多露一截
        _plant_cap(b, x + lx, h + 0.007, z + lz, cr, cr * 0.925, col)
        if tilt:
            d = math.hypot(x, z) or 1.0
            _plant_tilt(b, i0, x, 0.006, z, -z / d, x / d, tilt)
    b.weld(1e-4)
    _center_xz(b)
    return b, "qt_mushroom_cluster"


def _chamfer_ends(pts, radii, inset=0.022, shrink=0.86, start=True, end=True):
    """给扫掠管的端面加一圈倒角环（B 档剪影软化，2026-11-08）。

    端面的**轴向位置保持原位**（bbox / 落地高度逐位不变），只在端环内侧
    inset 处插一圈满径环，端环自身缩到 shrink —— 平切端变成 2.2 cm 的锥形收口，
    剪影上不再是「一刀切的圆片」，而是收进去的圆头。每端 +seg quad（8 棱 +16 tri）。
    """
    P, R = [tuple(p) for p in pts], list(radii)
    outP, outR = [], []
    if start:
        d = _char_dir([P[1][k] - P[0][k] for k in range(3)])
        outP.append(P[0]); outR.append(R[0] * shrink)
        outP.append(tuple(P[0][k] + d[k] * inset for k in range(3)))
        outR.append(R[0])
        body = list(range(1, len(P)))
    else:
        body = list(range(len(P)))
    for i in body:
        outP.append(P[i]); outR.append(R[i])
    if end:
        d = _char_dir([P[-1][k] - P[-2][k] for k in range(3)])
        outR[-1] = R[-1] * shrink
        outP.insert(len(outP) - 1,
                    tuple(P[-1][k] - d[k] * inset for k in range(3)))
        outR.insert(len(outR) - 1, R[-1])
    return outP, outR


def build_deadwood(seed=61):
    """倒木堆：两根弯圆木 + 一根横搭弯木 + 断桩，风化灰褐色。

    旧版圆木是直的八/六棱柱、枝杈一根直梁，读成"几根木条"。这一版：
    ①两根地木各拆成两段折线（中段下沉 1.4 cm、平面内弓 7 cm），是"被压弯的
      风倒木"；②横搭木同样两段带弧；③断面一律八棱、八角封盖；④枝杈用两段
    beam 折出弯，端面沿轴斜切（_plant_skew_end）；⑤断桩顶改成斜面锯口。
    三角 288，落地高度与最高点仍在原值。
    """
    rng = random.Random(seed)
    b = Q.QB()
    base = tuple(C_BARK[i] * 0.74 + C_STONE_W_D[i] * 0.26 for i in range(3))
    c_mid = sh(base, 1.00)
    cut = sh(base, 0.74)
    cut_d = sh(base, 0.62)
    rind = sh(C_BARK, 1.04)
    # 2026-11-08 复核 N7：苔团原来用 C_LEAF/C_LEAF_D（叶族），在 2_back 的
    # 两木阴影夹缝里露出一块 6×6 px 高饱和绿点 ≈#2E7F5A，木头族里没有这个色。
    # 改成石材苔痕 C_LICHEN/C_LICHEN_D 族（灰绿、低饱和、与石板苔同源），
    # 贴在树皮上只暗一档，不再跳出木色族。
    moss_t = sh(C_LICHEN, 0.92)
    moss_b = sh(C_LICHEN, 1.00)

    def groove(i0, n, idx, k):
        for j in idx:
            qi = i0 + (j % n)
            a, qb, c, d, col = b.q[qi]
            b.q[qi] = (a, qb, c, d, sh(col, k))

    # 地木 A：沿 X 三段连续扫掠（中间一点下沉 + 向 +z 弓出）
    # 2026-11-08 复核 B8：两段 _prism 各自带独立端盖与逐顶点抖动，插接后
    # 5_front 仍有一条贯通上下的明暗台阶（左 #B89C80 / 右 #B09279，差 3% =
    # 两段 groove 系数 0.78/0.80 不一致 + jag 让直径差 3 px），2_back 还有
    # 1 px 深色斜线（插进去那段的外露端盖棱）。这里改成一根连续扫掠：
    # 一个环只算一次半径、一次抖动，接缝在几何上不存在；凹槽对两条环带
    # (2,6)/(10,14) 用同一个系数 0.79，明暗不再跳。
    i0 = len(b.q)
    v0 = len(b.pos)
    # 2026-11-08 预算 +10% 后补进 B 档：两个端面各加一圈 2.2 cm 倒角环
    # （端面位置不动，见 `_chamfer_ends`），平切端收成锥形圆头，+32 tri。
    _a_pts, _a_rad = _chamfer_ends(
        ((-0.930, 0.166, -0.062), (0.020, 0.162, 0.043), (0.930, 0.176, 0.014)),
        (0.158, 0.151, 0.130))
    _char_tube(b, _a_pts, _a_rad, c_mid, seg=8,
               cap0=True, cap1=True, cap0_col=cut, cap1_col=cut_d, cap_k=1.0)
    # 倒角环插在两端 → 两条主体环带整体后移一段，凹槽索引同步 +8
    groove(i0, 32, (10, 14, 18, 22), 0.79)
    # +X 断口：端面沿轴按高度错位 → 斜切（顶点顺序：5 环 × 8，端盖复用环点，无中心点）
    # 倒角环加在两端后末环由 v0+16 后移到 v0+32，索引同步更新。
    _plant_skew_end(b, [v0 + 32 + k for k in range(8)],
                    (-0.040, 0.162, 0.036), (0.930, 0.176, 0.014),
                    (0.0, 1.0, 0.0), 0.30)

    # 地木 B：向后斜铺，八棱
    i0 = len(b.q)
    _prism(b, (-0.610, 0.142, 0.352), (0.815, 0.132, 0.432), 0.136, 0.112, 8,
           c_mid, rng=rng, jag=0.05, col0=cut_d, col1=cut, shade=0.97)
    groove(i0, 8, (1, 4), 0.80)

    # 横搭木 C：压在 A 上，一整根连续扫掠（中段下弓）。
    # 2026-11-08 复核 B1：3 站位时中心线在中站位折 8°，_char_frames 逐环旋转
    # 截面基 → 下轮廓在共享中环处换斜率，5_front 在 x≈0.506 留 25 级硬跳 +
    # 2~3 px 顶棱错台。这里把中心线改成过同样三点的二次曲线，按 t=0/¼/½/¾/1
    # 采样 5 个站位：端点和中点位置一位不动（c(0)=P0、c(½)=P1、c(1)=P2），
    # 折角从 8° 摊到每环 ~2°，台阶落到亚像素；半径沿同一曲线线性插值。
    # 新增的 2 圈截面接在原有两条母线的四等分处，不新增任何端盖或插接面。
    P0, P1, P2 = (-0.735, 0.312, 0.398), (0.032, 0.288, 0.132), \
                 (0.700, 0.300, -0.196)
    ctrl = tuple(2.0 * P1[i] - (P0[i] + P2[i]) * 0.5 for i in range(3))

    def _c_at(t):
        a, bb, cc = (1.0 - t) ** 2, 2.0 * (1.0 - t) * t, t * t
        return tuple(a * P0[i] + bb * ctrl[i] + cc * P2[i] for i in range(3))
    i0 = len(b.q)
    # 横搭木只给 +X 端（朝向主视、压在断桩那一侧）加倒角环，+16 tri
    _c_pts, _c_rad = _chamfer_ends(
        tuple(_c_at(t) for t in (0.0, 0.25, 0.5, 0.75, 1.0)),
        (0.122, 0.1175, 0.113, 0.1075, 0.102), start=False, end=True)
    _char_tube(b, _c_pts, _c_rad, c_mid, seg=8,
               cap0=True, cap1=True, cap0_col=cut, cap1_col=cut_d, cap_k=1.0)
    # 倒角环加在末端 → 前 4 段的凹槽索引不变
    groove(i0, 40, (0, 3, 8, 11, 16, 19, 24, 27), 0.81)

    # 断桩：八棱，顶端斜面锯口
    i0 = len(b.q)
    v0 = len(b.pos)
    _prism(b, (-0.800, 0.0, 0.362), (-0.786, 0.565, 0.346),
           0.156, 0.124, 8, c_mid, rng=rng, jag=0.035, col0=cut_d, col1=cut,
           shade=0.94)
    groove(i0, 8, (2, 5), 0.82)
    _plant_skew_end(b, [v0 + 8 + k for k in range(8)] + [v0 + 16],
                    (-0.800, 0.0, 0.362), (-0.786, 0.565, 0.346),
                    (1.0, 0.0, 0.0), 0.34)

    # 枝杈：一根连续的四棱变径管（3 站位，肘部共享环），末端斜切断口。
    # 2026-11-08 复核 B1：原来两段 b.beam 在肘部 (0.462,0.330,0.104) 各带端盖，
    # 第一段的端盖从横搭木 C 的轮廓外露出一个竖直"小耳朵"，2_back 在 x≈0.644
    # 读到 30 级台阶（复核判为"上圆木端盖交界"）。改成一根扫掠后肘部只有共享
    # 环、端盖整段删除；起端 cap0 埋在地木 A 内（半径 0.15 > 起点偏心 0.10），
    # 梢端 cap1 与 _plant_skew_end 共用最后 4 个环点，斜切口仍是同一个四边形。
    v0 = len(b.pos)
    _char_tube(b, ((0.330, 0.262, 0.010), (0.462, 0.330, 0.104),
                   (0.474, 0.404, 0.212)),
               (0.032, 0.024, 0.018), rind, seg=4, rot=math.pi * 0.25,
               cap0=True, cap1=True, cap1_col=rind)
    _plant_skew_end(b, [v0 + 8 + k for k in range(4)],
                    (0.462, 0.330, 0.104), (0.474, 0.404, 0.212),
                    (0.0, 1.0, 0.0), 0.45)
    b.beam((-0.792, 0.470, 0.352), (-0.888, 0.545, 0.300), 0.028, rind)

    # 苔藓：两团贴在上层树皮（球块 + 高度渐变）
    for (mx, mz, my, mr, res) in ((0.268, 0.036, 0.300, 0.098, 2),
                                  (-0.436, 0.354, 0.284, 0.082, 1)):
        _plant_lobe(b, (mx, my, mz), mr, rng, moss_b, res=res, sq=0.40,
                    amp=0.30, c_bot=moss_b, c_top=moss_t)

    # G8: horizontal pivot must sit at the origin (world_gen yaws/tiles this
    # prop).  b.pos stores (x, -z, y), so modelling z is -pos[1].
    xs = [p[0] for p in b.pos]
    zs = [-p[1] for p in b.pos]
    dx = -(min(xs) + max(xs)) * 0.5
    dz = -(min(zs) + max(zs)) * 0.5
    if abs(dx) > 1e-6 or abs(dz) > 1e-6:
        b.pos = [(p[0] + dx, p[1] - dz, p[2]) for p in b.pos]

    return b, "qt_deadwood"


# ══════════════════════════════════════════════════════════════════
# 道具：篝火 / 图腾
# ══════════════════════════════════════════════════════════════════
def build_fire(seed=73):
    """篝火（v22）：沿圆弧手垒的石圈 + 交叉柴 + 灰白炭床 + 橙红余烬。

    火苗不建模：campfire.gd 的粒子负责火焰，模型里的几何火舌在实机光照下
    只会读成"烧焦的木头"，和炭床糊成一团。这里把火舌整段删掉，中央改成
    炭床：外圈一圈低矮的灰白炭块、中心几块深色炭，再点三粒 C_LIT 亮档的
    余烬，给粒子留一个"刚烧过"的暖色核心。石圈的角度/半径/y 参数与 rng
    取数顺序原样保留（最低点 -0.072 不变），最高点仍是交叉柴梢（0.484）。
    约 162 quad = 324 tri。
    """
    rng = random.Random(seed)
    b = Q.QB()
    # 石圈：角度 / 半径 / 尺寸各自抖动，y 参数保持原样
    for i in range(9):
        a = i * math.tau / 9.0 + 0.085 * math.sin(i * 2.1)
        r = 0.615 + 0.035 * math.cos(i * 1.7)
        rx = 0.118 + 0.008 * ((i * 5) % 3)
        rz = 0.108 + 0.014 * ((i * 3) % 2)
        # ① 九块石圈同一个暖石色（旧版每块 0.94~1.12 随机 + 三块 W_L，
        # 俯视像一圈不同材质的白石头），明暗交给 face_shade
        hexa(b, block_pts(math.cos(a) * r, math.sin(a) * r, -0.06, 0.16,
                          rx, rz, a + 0.18 * math.cos(i * 1.3), rng,
                          jag=0.20, top=0.76),
             C_STONE_W)
    # 交叉柴（最高点在这里，端点与轴径保持原样）
    for i in range(4):
        a = i * math.tau / 4.0 + 0.4
        b.beam((math.cos(a) * 0.52, 0.10, math.sin(a) * 0.52),
               (math.cos(a) * 0.06, 0.44, math.sin(a) * 0.06), 0.055, C_BARK_D)
    # 炭床底层：压扁的浅灰余灰，比炭块低一头
    b.lump((0.0, 0.052, 0.0), 0.148, rng, res=1, squash=0.40, amp=0.22,
           col_top=sh(C_RUIN, 0.94), col_bot=sh(C_RUIN_D, 0.86))
    # 外圈：7 块低矮的灰白炭，压在余灰边上（明度错开，俯视读得出一圈）
    for i in range(7):
        a = i * math.tau / 7.0 + 0.30
        rr = 0.116 + 0.008 * math.cos(i * 2.3)
        s = 0.036 + 0.004 * (i % 3)
        hexa(b, block_pts(math.cos(a) * rr, math.sin(a) * rr, 0.030, 0.084,
                          s, s * 0.82, a + 0.45, rng, jag=0.24, top=0.55),
             sh(C_RUIN, 0.92))
    # 中心：3 块深色炭，略高出余灰
    for (cx, cz, s, k) in ((0.052, 0.018, 0.040, 0.96),
                           (-0.046, 0.040, 0.034, 1.04),
                           (0.004, -0.056, 0.030, 0.88)):
        hexa(b, block_pts(cx, cz, 0.086, 0.124, s, s * 0.80, cx * 5.0, rng,
                          jag=0.22, top=0.46), sh(C_BARK_D, k))
    # 余烬：3 小块 C_LIT 亮档，体积小、贴着炭床，远看是暖色点
    for (cx, cz, s, k) in ((0.010, 0.002, 0.030, 1.00),
                           (-0.034, -0.026, 0.024, 1.15),
                           (0.038, -0.030, 0.020, 1.06)):
        hexa(b, block_pts(cx, cz, 0.112, 0.136, s, s * 0.86,
                          cx * 4.0 + 0.4, rng, jag=0.16, top=0.55),
             sh(C_LIT, k))
    return b, "qt_fire"


def build_totem(seed=83):
    """图腾柱：三段鼓腹圆木 + 环形箍 + 圆眼 + 弯角 + 布幡。

    旧版是三个方盒叠起来贴五官，正面像「抽屉柜」。改成圆木之后，
    面具的五官才有「刻在一根柱子上」的感觉；横截面用 8 棱，侧面一道亮边。
    """
    rng = random.Random(seed)
    b = Q.QB()
    # 柱础：八棱石台（下大上小）
    revolve(b, [(-0.16, 0.33), (-0.06, 0.37), (0.06, 0.34), (0.20, 0.245)],
            C_BARK_D, seg=8, rng=rng, jag=0.02)
    y = 0.20
    for i in range(3):
        h = 0.62
        w = 0.245 - i * 0.014
        col = sh(C_BARK, 0.92 + 0.10 * i)
        # 段身：腰鼓（中段最粗），顶端收进下一节
        revolve(b, [(y, w * 0.96), (y + h * 0.30, w), (y + h * 0.70, w * 0.99),
                    (y + h * 0.94, w * 0.92), (y + h, w * 0.88)],
                col, seg=8, rng=rng, jag=0.012)
        # 环形箍：每段顶一圈外凸的刻纹带
        revolve(b, [(y + h - 0.07, w * 0.90), (y + h - 0.045, w * 1.09),
                    (y + h - 0.01, w * 0.94)],
                sh(C_BARK_L, 0.90 + 0.08 * i), seg=8)
        # 眉脊：压在眼睛上方，给面部一条横向的阴影线
        b.box(-w * 0.80, y + h * 0.66, -w * 1.10, w * 0.80, y + h * 0.76, -w * 0.88,
              C_BARK_D)
        # 眼：小圆块（6 面 lump），比方片更像眼眶里的珠子
        for sx in (-1, 1):
            b.lump((sx * w * 0.42, y + h * 0.50, -w * 0.92), w * 0.25, rng,
                   res=1, squash=0.85, amp=0.10,
                   col_top=C_STONE_W_L, col_bot=C_STONE_W)   # ① 暖石眼，不再用冷灰 C_STONE_L
        # 鼻梁 / 嘴缝
        b.box(-w * 0.15, y + h * 0.26, -w * 1.16, w * 0.15, y + h * 0.56, -w * 0.74,
              sh(C_BARK_L, 1.02))
        b.box(-w * 0.52, y + h * 0.08, -w * 1.04, w * 0.52, y + h * 0.20, -w * 0.82,
              C_BARK_D)
        # 2026-12-09（剪影体检 P0#7）：原来每段之间留 2cm 空隙（y += h + 0.02），
        # 而 revolve 不封口 —— 柱身被两道横向白缝切成三截，碎块 3 / 最大块 0.490。
        # 现在段与段**几何相接**（下一段首站正好接在上一段末站的高度上），
        # 接缝处由上面那道环形箍压住，读成「有意分段的收腰环」而不是漏缝。
        y += h
    # 顶饰：三折弯角（折线逼近弧线），由粗到细，末端向内收
    for sx in (-1, 1):
        pts = [(sx * 0.14, y - 0.04, 0.0), (sx * 0.30, y + 0.14, 0.04),
               (sx * 0.41, y + 0.32, 0.10), (sx * 0.44, y + 0.50, 0.05)]
        for k in range(3):
            b.beam(pts[k], pts[k + 1], (0.058, 0.046, 0.034)[k], C_STONE_W_L)
    # 两侧木雕翼：外缘斜掠（上缘平、下缘收），比两块方板更像「雕出来的翅膀」
    # ③ 翼根 x 从 0.26 收到 0.17：柱身此处八棱外接半径约 0.21，在翼面所在的
    # z=±0.055 平面上，棱面只到 x≈0.187，原翼根整个悬在柱外 8.2 mm。
    # 现在翼根插进柱体，接缝是「翼从柱子里长出来」而不是「贴在旁边」。
    for sx in (-1, 1):
        rt = (sx * 0.17, 1.96, 0.0)     # 根上
        rb = (sx * 0.17, 1.56, 0.0)     # 根下
        mt = (sx * 0.60, 1.80, 0.0)     # 中上
        mb = (sx * 0.60, 1.52, 0.0)     # 中下
        tp = (sx * 0.86, 1.44, 0.0)     # 翼尖
        lo = (sx * 0.80, 1.30, 0.0)     # 翼尖下缘
        # ② 两片 11 cm 间距的平面原来没有侧缘，侧视是两张悬空的布片；
        # 现在沿六边形轮廓补 6 条侧缘把它们连成一块有厚度的板（每翼 +6 quad = 12 tri）
        q1, q2 = (rt, mt, mb, rb), (mt, tp, lo, mb)
        if sx < 0:                      # 镜像会把绕序翻过来，这里手动倒置
            q1, q2 = q1[::-1], q2[::-1]
        for zz, tone in ((-0.055, 1.00), (0.055, 0.82)):
            def P(p, z=zz):
                return b.v(p[0], p[1], z)
            b.quad(P(q1[0]), P(q1[1]), P(q1[2]), P(q1[3]), sh(C_CLOTH, tone))
            b.quad(P(q2[0]), P(q2[1]), P(q2[2]), P(q2[3]), sh(C_CLOTH, tone * 0.94))
        # 侧缘：沿翼的六边形轮廓把前后两面缝起来（上缘 2 段 + 下缘 2 段）
        outline = [rt, mt, tp, lo, mb, rb]
        for k in range(len(outline)):
            p, q = outline[k], outline[(k + 1) % len(outline)]
            a = b.v(p[0], p[1], -0.055)
            c = b.v(p[0], p[1], 0.055)
            d = b.v(q[0], q[1], 0.055)
            e = b.v(q[0], q[1], -0.055)
            if sx < 0:
                b.quad(a, e, d, c, sh(C_CLOTH, 0.88))
            else:
                b.quad(a, c, d, e, sh(C_CLOTH, 0.88))
    return b, "qt_totem"


# ==================================================================
# Items + harvest two-state assets (decision doc 2026-11-04, steps 4-5)
# Hard budget (v4, 2026-11-05 去方块感): item <= 160 tri, harvest <= 480 tri.
#   v2 的 56/240 只够下一个方盒主体 + 几颗果，iso 俯视下读作“方块堆”；v3 改用 lump 圆块 + 体积渐变，以 82~284 tri 换取可读剪影。
# Counts are exact by construction: hexa = 6 quads (12 tri), beam/box = 6
# quads, blade_quad/plate = 1 quad (2 tri), lump(res=1) = 6 quads.
# 为什么放宽：旧上限 40/120 只够“4 块压扁六面体 + 几颗浆果”，iso 视角下剪影读作方块堆；
# 新主体 132 tri 把叶团托离地面并加两层冠，仍只有旧富模
# qt_bush_berry（646 tri）的 1/3。
# ==================================================================
# --------------------------------------------------------------- v3 helpers
# 造型原则：方盒 hexa 只用于硬边小碎块；主体一律用 lump 圆块 + 体积渐变，
# 因为 iso 俯视下 6 面平涂的盒子会被读成"方块堆"，这是上一版被批粗糙的根因。


def _blob(b, center, radius, rng, res=1, squash=1.0, amp=0.30,
          c_bot=None, c_top=None, jit=0.09):
    """圆块：lump + 高度渐变 + 面间微抖。

    注意 quad_lib.lump() 的 col_bot 是死参数（循环里只用 col_top），
    所以体积渐变必须事后用 recolor_height 补，否则整块是单色。
    """
    cx, cy, cz = center
    i0 = len(b.q)
    b.lump(center, radius, rng, res=res, squash=squash, amp=amp,
           col_top=c_top if c_top is not None else (c_bot or (0.2, 0.2, 0.2)))
    if c_bot is not None and c_top is not None:
        half = radius * squash * 0.95
        b.recolor_height(i0, cy - half, cy + half, c_bot, c_top)
    if jit:
        b.jitter(i0, rng, amt=jit)
    return i0


def _basis(d):
    """给定轴向量，返回与之正交的 u, v（满足 u x v = d 归一化）。"""
    ln = math.sqrt(d[0] * d[0] + d[1] * d[1] + d[2] * d[2]) or 1.0
    d = (d[0] / ln, d[1] / ln, d[2] / ln)
    ref = (0.0, 1.0, 0.0) if abs(d[1]) < 0.92 else (1.0, 0.0, 0.0)
    u = (ref[1] * d[2] - ref[2] * d[1],
         ref[2] * d[0] - ref[0] * d[2],
         ref[0] * d[1] - ref[1] * d[0])
    ul = math.sqrt(u[0] * u[0] + u[1] * u[1] + u[2] * u[2]) or 1.0
    u = (u[0] / ul, u[1] / ul, u[2] / ul)
    v = (d[1] * u[2] - d[2] * u[1],
         d[2] * u[0] - d[0] * u[2],
         d[0] * u[1] - d[1] * u[0])
    return d, u, v


def _ring(c, u, v, r, n, rng=None, jag=0.0):
    pts = []
    for i in range(n):
        a = 2.0 * math.pi * (i + 0.5) / n
        rr = r * (1.0 + (rng.uniform(-jag, jag) if (rng is not None and jag > 0.0) else 0.0))
        ca, sa = math.cos(a) * rr, math.sin(a) * rr
        pts.append((c[0] + u[0] * ca + v[0] * sa,
                    c[1] + u[1] * ca + v[1] * sa,
                    c[2] + u[2] * ca + v[2] * sa))
    return pts


def _prism(b, p0, p1, r0, r1, n, col, rng=None, jag=0.0,
           col0=None, col1=None, shade=0.92, caps=True):
    """n 棱柱：侧 n 面 + 两端盖各 n/2 面（n 为偶数时），八棱柱=16 quad=32 tri。"""
    d, u, v = _basis((p1[0] - p0[0], p1[1] - p0[1], p1[2] - p0[2]))
    lo = [b.v(*q) for q in _ring(p0, u, v, r0, n, rng, jag)]
    hi = [b.v(*q) for q in _ring(p1, u, v, r1, n, rng, jag)]
    for i in range(n):
        j = (i + 1) % n
        k = shade * (1.0 + 0.22 * math.cos(2.0 * math.pi * (i + 0.5) / n))
        b.quad(lo[i], lo[j], hi[j], hi[i], sh(col, k))
    if caps and n % 2 == 0:
        c0 = col0 if col0 is not None else sh(col, 0.72)
        c1 = col1 if col1 is not None else sh(col, 0.86)
        ci1 = b.v(*p1)
        ci0 = b.v(*p0)
        for i in range(0, n, 2):
            i2 = (i + 2) % n
            b.quad(hi[i], hi[(i + 1) % n], hi[i2], ci1, c1)
            b.quad(lo[i], ci0, lo[i2], lo[(i + 1) % n], c0)



def _rot_y(b, i0, ang, cx, cz):
    """把 [i0, 末尾) 的四边形绕建模竖轴 (cx, cz) 旋转 ang。

    b.pos 存的是 Blender 空间 (x, -z, y)，所以要先换算再转回去。
    """
    ca, sa = math.cos(ang), math.sin(ang)
    cy = -cz
    seen = set()
    for qi in range(i0, len(b.q)):
        for vi in b.q[qi][:4]:
            if vi in seen:
                continue
            seen.add(vi)
            x, y, z = b.pos[vi]
            dx, dy = x - cx, y - cy
            b.pos[vi] = (cx + dx * ca + dy * sa, cy + dy * ca - dx * sa, z)


def _facet(b, i0, i1, rng, amt=0.14):
    """Give every quad a slightly different shade.

    ``hexa`` gets its volume from its per-face face_shade ramp (0.64-1.30);
    ``lump`` colours a whole blob almost uniformly, so a res=2 blob renders
    as one flat-shaded rock with no internal articulation.  Jittering each
    face's colour costs zero triangles and is what makes the clumps read as
    foliage instead of carved stone.
    """
    for qi in range(i0, i1):
        a1, b1, c1, d1, col = b.q[qi]
        f = rng.uniform(1.0 - amt, 1.0 + amt)
        b.q[qi] = (a1, b1, c1, d1, tuple(min(1.0, v * f) for v in col))


def _clump(b, c, r, rng, col, res=2, squash=1.0, amp=0.26,
           c_bot=None, c_top=None, jit=0.09, yaw=None):
    """一团结块 = lump 圆块 + 高度渐变 + 随机朝向。

    lump() 内部 noise 不吃 rng，同参数两次调用形状完全一样且朝轴对齐 —— v3 就是
    十几个一模一样、同朝向的方块堆在一起才读成"纸箱堆"。逐团随机 yaw 是必须的。
    """
    cx, cy, cz = c
    i0 = len(b.q)
    b.lump(c, r, rng, res=res, squash=squash, amp=amp, col_top=col)
    half = r * squash
    b.recolor_height(i0, cy - half, cy + half,
                     sh(col, 0.62) if c_bot is None else c_bot,
                     sh(col, 1.15) if c_top is None else c_top)
    _rot_y(b, i0, rng.uniform(0.0, math.tau) if yaw is None else yaw, cx, cz)
    b.jitter(i0, rng, amt=jit)
    _facet(b, i0, len(b.q), rng, 0.14)
    return len(b.q)


def _berry(b, cx, cy, cz, r, rng, col):
    """一颗浆果：两块压扁的小六面体叠成球（12 quad = 24 tri）。

    v5 之前用 lump(res=1)，那是 6 quad 的正方体，出图读作"红方糖"。
    下块底略收、腰最宽，上块从腰起收到 0.42r 的顶 → 轮廓是球不是锥帽。
    """
    yaw = rng.uniform(0.0, math.tau)
    hexa(b, block_pts(cx, cz, cy - r * 0.90, cy + r * 0.10,
                      r * 0.86, r * 0.86, yaw, rng, jag=0.08, top=1.03),
         sh(col, 0.78))
    hexa(b, block_pts(cx, cz, cy + r * 0.06, cy + r * 0.94,
                      r * 0.92, r * 0.92, yaw + 0.55, rng, jag=0.08, top=0.42),
         sh(col, 1.22))


def _cap(b, cx, cy, cz, r, h, rng, col):
    """One mushroom cap: dome + rim, two squashed hexas = 12 quads."""
    hexa(b, block_pts(cx, cz, cy, cy + h * 0.70, r, r * 0.92,
                      rng.uniform(0.0, 3.0), rng, jag=0.10, top=0.74), col)
    hexa(b, block_pts(cx, cz, cy + h * 0.60, cy + h * 1.00, r * 0.74, r * 0.68,
                      rng.uniform(0.0, 3.0), rng, jag=0.16, top=0.40),
         sh(col, 1.20))


def _stem(b, x, z, h, lean_x, lean_z, hw=0.020, col=None):
    """One woody stem from the ground up to h, 6 quads."""
    b.beam((x, 0.0, z), (x + lean_x, h, z + lean_z), hw,
           col if col is not None else sh(C_BARK_D, 1.04), up=(0, 0, 1))


def _harvest_body(b, rng=None, ys=1.0):
    """Bush mass: 3 stems + 6 overlapping leaf blocks + 2 crown lumps.

    18 + 36 + 12 = 66 quads = 132 tri, shared by the _full and _depleted
    variants so the footprint matches exactly.  ``ys`` scales only the Y
    axis (y0/y1 and, because block_pts() derives jy from (y1-y0), the
    vertical jitter with it).  X/Z radii and the horizontal jitter are
    untouched, and the number of rng draws is unchanged, so any ``ys``
    yields a *bit-identical* XZ footprint: the depleted variant can be
    squashed to ~70% height while still standing on exactly the same
    ground.

    The body owns a *private* fixed-seed RNG instead of using the caller's:
    block_pts() jitters every corner by +/-jag*rx, so sharing the caller's
    stream made the two variants differ by up to jag*0.30 = 5.4% of the
    horizontal extent (measured 5.30% x / 6.33% z) even though the code is
    the same. A fixed stream makes both variants bit-identical here.

    Compared with the original four-stack version this adds visible woody
    stems (the leaf mass is now *lifted* off the ground instead of sitting
    on it), a two-tier crown and two lumpy top clusters, so the silhouette
    reads as a bush rather than as a pile of blocks.
    """
    rng = random.Random(941)
    for (x, z, h, lx, lz) in ((0.040, -0.020, 0.500, 0.10, -0.07),
                              (-0.140, 0.075, 0.430, -0.11, 0.09),
                              (0.150, 0.115, 0.390, 0.13, 0.09)):
        _stem(b, x, z, h * ys, lx, lz)
    for (cx, cz, y0, y1, rx, rz, yaw, top, col) in (
        (0.000, 0.000, 0.000, 0.440, 0.290, 0.270, 0.25, 0.66, C_LEAF_D),
        (0.215, 0.095, 0.100, 0.400, 0.205, 0.190, -0.35, 0.62, C_LEAF),
        (-0.205, -0.085, 0.090, 0.420, 0.200, 0.185, 0.72, 0.60, C_LEAF),
        (0.020, -0.215, 0.060, 0.360, 0.185, 0.175, 1.15, 0.58, C_LEAF_D),
        (0.115, 0.180, 0.260, 0.505, 0.150, 0.140, 0.48, 0.62, C_LEAF_L),
        (-0.130, 0.105, 0.280, 0.470, 0.140, 0.135, -0.62, 0.60, C_LEAF_L),
    ):
        hexa(b, block_pts(cx, cz, y0 * ys, y1 * ys, rx, rz, yaw, rng,
                          jag=0.16, top=top), col)
    b.lump((0.045, 0.450 * ys, 0.020), 0.150, rng, res=1, squash=0.62, amp=0.20,
           col_top=sh(C_LEAF_L, 1.02), col_bot=sh(C_LEAF_D, 0.92))
    b.lump((-0.170, 0.410 * ys, -0.060), 0.120, rng, res=1, squash=0.58, amp=0.22,
           col_top=C_LEAF, col_bot=sh(C_LEAF_D, 0.90))


# ---- A group: carried items, <= 56 tri each -----------------------

def _berry_body(b, rng=None, ys=1.0):
    """浆果丛主体（v4）：圆块叶团 + 木质茎 + 贴地叶尖。

    ys 只乘建模高度 y，x/z 与 rng 消耗序列都不变 → 两态 AABB 的 x/z 位级一致。
    """
    rng = random.Random(941)

    def Y(v):
        return v * ys

    # 木质主茎：三根从地面散开（竖直枝必须显式 up=(0,0,1)）
    for (sx, sz, lx, lz, h) in ((-0.055, 0.020, -0.075, 0.045, 0.300),
                                (0.060, -0.030, 0.080, -0.040, 0.275),
                                (0.005, 0.065, 0.010, 0.095, 0.235)):
        b.beam((sx, 0.0, sz), (sx + lx, Y(h), sz + lz), 0.016,
               sh(C_BARK_D, 1.08), up=(0, 0, 1))

    # 五个主叶团：res=2 的立方球，半径/压缩比/明度全不同
    main = ((0.000, 0.300, 0.000, 0.185, 0.80, 1.00, C_LEAF),
            (-0.240, 0.238, 0.055, 0.165, 0.84, 0.92, C_LEAF_D),
            (0.232, 0.252, -0.048, 0.158, 0.82, 1.08, C_LEAF_L),
            (0.048, 0.206, 0.248, 0.150, 0.80, 0.96, C_LEAF),
            (-0.052, 0.196, -0.252, 0.148, 0.78, 1.04, C_LEAF_D))
    for (cx, cy, cz, r, sq, k, col) in main:
        _clump(b, (cx, Y(cy), cz), r, rng, sh(col, k), res=2, squash=sq, amp=0.26,
               c_bot=sh(col, 0.56 * k), c_top=sh(col, 1.18 * k))

    # 三个外沿小团：压低、缩小，把圆球轮廓打散成不规则冠幅
    edge = ((0.252, 0.150, 0.228, 0.112, 0.72),
            (-0.258, 0.146, -0.204, 0.108, 0.70),
            (0.012, 0.140, -0.286, 0.100, 0.66))
    for (cx, cy, cz, r, sq) in edge:
        _clump(b, (cx, Y(cy), cz), r, rng, sh(C_LEAF_D, 0.94), res=2, squash=sq,
               amp=0.22, c_bot=sh(C_LEAF_D, 0.50), c_top=sh(C_LEAF, 1.06))

    # 贴地叶尖已删除：单片 blade_quad 立在冠外会被读成"地上小绿旗"。


# ---- v21「曲线语言」道具/采集物辅助：纯 quad，不引入三角/平滑 ----

def _prop_berry_ball(b, cx, cy, cz, r, col, seg=6, cheap=False):
    """一颗圆果：绕竖轴的小回转体（腰最宽、顶部压出一圈小凹）。

    cheap=True 时只留 2 圈环带（12 quad = 24 tri），给采集丛里数量多的果用；
    False 时 3 圈环带（18 quad = 36 tri），给手持道具用。
    """
    if cheap:
        rings = ((cy - r * 0.90, r * 0.12),
                 (cy + r * 0.02, r * 1.00),
                 (cy + r * 0.92, r * 0.12))
    else:
        rings = ((cy - r * 0.94, r * 0.06),
                 (cy - r * 0.28, r * 0.90),
                 (cy + r * 0.52, r * 0.86),
                 (cy + r * 0.94, r * 0.12))
    revolve(b, rings, col, seg=seg, cx=cx, cz=cz)


def _prop_cap(b, cx, cy, cz, r, h, col, seg=8):
    """菌盖：鼓起的半球顶 + 内收的盖沿。

    最宽处抬到底沿之上 12%h，底沿收到 0.45r —— 从侧面看盖沿是往里卷的，
    不再是一圈向外翻的平板边。h/r >= 1.0，剪影比扁盖高。

    ③ 最下面加一圈 0.18r 的菌褶环并压到柄中段之下：原来的底沿是 0.45r 的敞口，
    与柄顶（约 0.32r）在半径方向差 1.4~4.7 mm，两件在几何上互不相交
    （island_check 在 1 mm 容差下抓到 item_mushroom 的两朵盖）。
    """
    rings = ((cy - h * 0.14, r * 0.18),
             (cy, r * 0.45),
             (cy + h * 0.12, r * 1.00),
             (cy + h * 0.56, r * 0.78),
             (cy + h * 1.00, r * 0.10))
    revolve(b, rings, col, seg=seg, cx=cx, cz=cz)


def _prop_stem(b, cx, cz, y0, y1, r0, r1, col, seg=6):
    """细圆台菌柄：上下分别插进菌盖与地面，不封盖。"""
    revolve(b, ((y0, r0), (y1, r1)), col, seg=seg, cx=cx, cz=cz)


def _prop_cut_stump(b, cx, cz, y0, h, r0, r1, tilt, col, cut_col, seg=6):
    """断菌柄桩：两圈侧壁 + 斜切顶面扇形封口，断口露出浅色菌肉。"""
    def _row(y, r, slope=0.0):
        out = []
        for i in range(seg):
            a = i / seg * math.tau
            x, z = cx + math.cos(a) * r, cz + math.sin(a) * r
            out.append(b.v(x, y + slope * (x - cx), z))
        return out
    lo = _row(y0, r0)
    mid = _row(y0 + h * 0.62, (r0 + r1) * 0.52)
    top = _row(y0 + h, r1, tilt)
    for k in range(seg):
        j = (k + 1) % seg
        lit = 0.76 + 0.44 * (0.5 + 0.5 * math.cos(k / seg * math.tau - 3.927))
        b.quad(lo[k], mid[k], mid[j], lo[j], sh(col, lit))
        b.quad(mid[k], top[k], top[j], mid[j], sh(col, lit * 1.04))
    ci = b.v(cx, sum(b.pos[v][2] for v in top) / seg, cz)
    for k in range(0, seg, 2):
        b.quad(top[k], ci, top[(k + 2) % seg], top[(k + 1) % seg], cut_col)


def _prop_bush(b, ys=1.0, base=-0.0004):
    """浆果丛共用主体：折线弯枝 + 五团叶。ys 只压高度，XZ 位级不变。"""
    rng = random.Random(941)

    def Y(v):
        return v * ys

    # 木质枝：两段折线，中段外弯（曲线语言），梢头伸进冠内
    for (p0, p1, p2, hw0, hw1) in (
            ((-0.055, base, 0.020), (-0.090, Y(0.165), 0.055),
             (-0.078, Y(0.300), 0.090), 0.016, 0.011),
            ((0.060, base, -0.030), (0.100, Y(0.150), -0.055),
             (0.112, Y(0.275), -0.098), 0.015, 0.010)):
        b.beam(p0, p1, hw0, sh(C_BARK_D, 1.08), up=(0, 0, 1))
        b.beam(p1, p2, hw1, sh(C_BARK_D, 1.04), up=(0, 0, 1))
    b.beam((0.005, base, 0.065), (0.018, Y(0.240), 0.120), 0.012,
           sh(C_BARK_D, 1.06), up=(0, 0, 1))

    _clump(b, (0.000, Y(0.265), 0.000), 0.185, rng, C_LEAF, res=2, squash=0.90,
           amp=0.26, c_bot=sh(C_LEAF_D, 0.92), c_top=sh(C_LEAF_L, 1.02))
    _clump(b, (-0.255, Y(0.215), 0.055), 0.145, rng, C_LEAF_D, res=2, squash=0.84,
           amp=0.24, c_bot=sh(C_LEAF_D, 0.78), c_top=sh(C_LEAF, 1.02))
    _clump(b, (0.255, Y(0.222), -0.050), 0.135, rng, C_LEAF_L, res=1, squash=0.82,
           amp=0.24, c_bot=sh(C_LEAF_D, 0.86), c_top=sh(C_LEAF_L, 1.08))
    _clump(b, (0.030, Y(0.198), 0.262), 0.140, rng, C_LEAF, res=1, squash=0.78,
           amp=0.24, c_bot=sh(C_LEAF_D, 0.84), c_top=sh(C_LEAF, 1.06))
    _clump(b, (-0.030, Y(0.196), -0.265), 0.140, rng, C_LEAF_D, res=1, squash=0.76,
           amp=0.24, c_bot=sh(C_LEAF_D, 0.80), c_top=sh(C_LEAF, 1.04))


def _prop_flame(b, cx, cz, ang, y0, h, w0, curl, col, seg=3):
    """弧形火舌：seg 段渐窄薄板，沿高度侧向卷曲、向上收尖（每段 6 quad）。"""
    pts = []
    for i in range(seg + 1):
        t = i / seg
        rad = 0.17 * (1.0 - t) + 0.03 * t
        aa = ang + curl * t * t
        pts.append((cx + math.cos(aa) * rad,
                    y0 + h * (t ** 0.85),
                    cz + math.sin(aa) * rad))
    for i in range(seg):
        p0, p1 = pts[i], pts[i + 1]
        dx, dy, dz = p1[0] - p0[0], p1[1] - p0[1], p1[2] - p0[2]
        ln = math.sqrt(dx * dx + dy * dy + dz * dz) or 1e-6
        d = (dx / ln, dy / ln, dz / ln)
        s = (d[1], -d[0], 0.0)                       # cross(d, +Z)
        sl = math.sqrt(s[0] ** 2 + s[1] ** 2) or 1e-6
        s = (s[0] / sl, s[1] / sl, 0.0)
        n = (d[1] * s[2] - d[2] * s[1],
             d[2] * s[0] - d[0] * s[2],
             d[0] * s[1] - d[1] * s[0])
        f = i / max(1, seg - 1)
        w = w0 * (1.0 - 0.80 * f)
        th = 0.0024 + 0.0020 * (1.0 - 0.40 * f)
        b.boxin(p0, d, s, n, 0.0, ln * 1.04, -w, w, -th, th,
                sh(col, 0.96 + 0.10 * i))


def build_item_log(b, rng=None):
    """一截被斧头劈开过的原木（v13c）。

    读成"柴"而不是"方料"靠五件事：

    1) 比例先对：长 0.388 m、最大直径 0.126 m（约 3.1:1）。v12 是 0.39/0.19
       的 2:1，无论怎么加细节都像枕木。
    2) 不平行的四段轴心 + 24% 收分：A(粗端) -> P1 -> P2(腰，上弓 6 mm) ->
       C(斧劈端，细 24%)。侧影是弯的、上粗下细，不是等径柱；侧面不开横沟。
    3) +X 端是斧劈新鲜切面：末端环先按约 11 度倾角沿轴位移，再向内收两圈
       (0.66 / 0.30) 并扇形封心。三档明度由外向内递亮：树皮截面(褐) -> 新木
       (浅黄白) -> 髓心(最亮)。同心环贴八边形轮廓，不是方框。
    4) -X 端是粗糙树皮断口：环顶点沿轴随机推出 1~14 mm + 横向抖动，扇形封心
       并向内凹 10 mm，逐面抖动明度。两端"新 / 旧"对比明确。
    5) 只留两道细长纵向树皮裂贴在面心（不透到端盖）；苔藓已整段删除（复核 N8：
       亮绿 #3FAE62 的 lump 不属于木材质族、且伸出轮廓）；断枝是从侧面根部
       斜出的五棱短锥 + 两片断口木刺；地面碎屑已删（复核 11）。
    6) v21：顶棱那一整列树皮被抽掉，沿轴开一道纵向剖口 —— 浅色长纤维劈开面
       + 两侧内收的树皮壁，两端各一片封口（跟随斧劈斜面倾斜），俯视才读得出
       「劈开的一截柴」而不是圆木；封口是为了不让开口透到内腔。

    预算 88 quad = 176 tri（item 硬上限 180）。
    """
    rng = random.Random(7331)

    # 四段轴心：A = -X 树皮断口端，C = +X 斧劈端；腰部上弓并侧偏
    A = (-0.172, 0.052, -0.004)
    P1 = (-0.062, 0.063, 0.006)
    P2 = (0.055, 0.065, 0.008)
    C = (0.170, 0.041, -0.003)
    KNOB = (A, P1, P2, C)
    RADK = (0.066, 0.0645, 0.056, 0.043)     # 直径 0.132 -> 0.086，收 35%
    N = 8
    FC = math.cos(math.pi / N)               # 八边形"内切半径 / 外接半径"

    d, u, v = _basis((C[0] - A[0], C[1] - A[1], C[2] - A[2]))

    def _axis(t):
        f = t * 3.0
        k = min(2, int(f))
        p, q = KNOB[k], KNOB[k + 1]
        g = f - k
        return (p[0] + (q[0] - p[0]) * g,
                p[1] + (q[1] - p[1]) * g,
                p[2] + (q[2] - p[2]) * g)

    def _rad(t):
        f = t * 3.0
        k = min(2, int(f))
        return RADK[k] + (RADK[k + 1] - RADK[k]) * (f - k)

    def _surf(t, ang, out=0.0):
        """轴参数 t、角度 ang 处的环顶点（距轴 _rad+r 处）与径向单位法线。"""
        c = _axis(t)
        rr = _rad(t) + out
        ca, sa = math.cos(ang), math.sin(ang)
        pt = (c[0] + u[0] * rr * ca + v[0] * rr * sa,
              c[1] + u[1] * rr * ca + v[1] * rr * sa,
              c[2] + u[2] * rr * ca + v[2] * rr * sa)
        nr = (u[0] * ca + v[0] * sa, u[1] * ca + v[1] * sa, u[2] * ca + v[2] * sa)
        return pt, nr, rr

    def _face(t, ang, out=0.0):
        """同一角度上的"面心"点：半径是 rr*FC 而不是 rr，贴片必须挂在这里。"""
        c = _axis(t)
        rr = _rad(t)
        ca, sa = math.cos(ang), math.sin(ang)
        nr = (u[0] * ca + v[0] * sa, u[1] * ca + v[1] * sa, u[2] * ca + v[2] * sa)
        rp = rr * FC + out
        pt = (c[0] + nr[0] * rp, c[1] + nr[1] * rp, c[2] + nr[2] * rp)
        return pt, nr, rr

    def _mv(vi, ax, ay, az):
        """给顶点加"建模坐标"位移 (ax, ay, az)；b.pos 存的是 (x, -z, y)。"""
        px, py, pz = b.pos[vi]
        b.pos[vi] = (px + ax, py - az, pz + ay)

    def _lat(vi, org):
        """把顶点相对 org 分解成 (沿轴 ax, u 分量 lu, v 分量 lv)。

        b.pos 存 (x, -z, y)，所以建模位移是 (px-ox, pz-oy, -py-oz)：
        第三个分量要取负，不能把 stored-y 当建模 y 用。
        """
        px, py, pz = b.pos[vi]
        ox, oy, oz = px - org[0], pz - org[1], -py - org[2]
        return (ox * d[0] + oy * d[1] + oz * d[2],
                ox * u[0] + oy * u[1] + oz * u[2],
                ox * v[0] + oy * v[1] + oz * v[2])

    bark = sh(C_BARK, 1.02)
    pale = tuple(C_BARK_L[i] * 0.62 + C_PLASTER[i] * 0.38 for i in range(3))

    # ---- 四段环（逐顶点半径抖动 3%，读作粗糙树皮而不是车床件）
    rings = []
    for ti in (0.0, 1.0 / 3.0, 2.0 / 3.0, 1.0):
        row = []
        rr0 = _rad(ti)
        for k in range(N):
            ang = 2.0 * math.pi * (k + 0.5) / N
            jit = rr0 * rng.uniform(-0.030, 0.030)
            row.append(b.v(*_surf(ti, ang, jit)[0]))
        rings.append(row)

    # ---- 柱体：三个 8 边带；逐面明度按 cos 做受光/背光，硬块面
    i0 = len(b.q)
    for band in range(3):
        lo, hi = rings[band], rings[band + 1]
        for k in range(N):
            if k == 1:
                continue          # 顶棱这一列留给纵向剖口
            j = (k + 1) % N
            kk = 0.99 * (1.0 + 0.13 * math.cos(2.0 * math.pi * (k + 0.5) / N))
            b.quad(lo[k], lo[j], hi[j], hi[k], sh(bark, kk))
    _facet(b, i0, len(b.q), rng, 0.08)

    # ---- 纵向剖开（v21）：沿顶棱抽掉一列树皮，露出浅色芯材的长纤维面
    t0, t1 = 0.0, 1.0

    def _floor(t, side):
        c = _axis(t)
        rr = _rad(t)
        return (c[0] + u[0] * rr * 0.34 * side + v[0] * rr * 0.70,
                c[1] + u[1] * rr * 0.34 * side + v[1] * rr * 0.70,
                c[2] + u[2] * rr * 0.34 * side + v[2] * rr * 0.70)

    fL0 = b.v(*_floor(t0, 1.0))
    fR0 = b.v(*_floor(t0, -1.0))
    fL1 = b.v(*_floor(t1, 1.0))
    fR1 = b.v(*_floor(t1, -1.0))
    # 两侧上沿直接复用环顶点（= 被抽掉那一列的两条边），后端封口随斧劈面一起
    # 沿轴倾斜，所以 x 端不会和张开的顶面裂出缝
    eL0, eR0 = rings[0][1], rings[0][2]
    eL1, eR1 = rings[3][1], rings[3][2]
    b.quad(fL0, fR0, fR1, fL1, sh(pale, 0.98))          # 劈开面（长纤维）
    b.quad(eL0, fL0, fL1, eL1, sh(C_BARK, 1.12))        # 左树皮壁
    b.quad(eR0, eR1, fR1, fR0, sh(C_BARK, 1.12))        # 右树皮壁
    b.quad(eL1, fL1, fR1, eR1, sh(pale, 0.84))          # +X 端封口（朝槽内）
    b.quad(eL0, eR0, fR0, fL0, sh(pale, 0.80))          # -X 端封口（朝槽内）

    # ---- +X 斧劈面：末端环整体摆到倾斜平面上（倾角约 11 度），再向内收两圈
    top = list(rings[3])
    tan_phi = 0.20
    for vi in top:
        _, _, lv = _lat(vi, C)
        tt = tan_phi * lv
        _mv(vi, d[0] * tt, d[1] * tt, d[2] * tt)

    def _shrink(verts, s):
        """环沿横向收缩到 s 倍；轴向位置（也就是切面倾角）保持不变。"""
        outv = []
        for vi in verts:
            ax, lu, lv = _lat(vi, C)
            outv.append(b.v(C[0] + d[0] * ax + u[0] * lu * s + v[0] * lv * s,
                            C[1] + d[1] * ax + u[1] * lu * s + v[1] * lv * s,
                            C[2] + d[2] * ax + u[2] * lu * s + v[2] * lv * s))
        return outv

    r1 = _shrink(top, 0.66)
    r2 = _shrink(top, 0.32)
    r3 = _shrink(top, 0.13)
    for k in range(N):
        j = (k + 1) % N
        b.quad(top[k], top[j], r1[j], r1[k], sh(C_BARK, 1.24))     # 树皮截面
        b.quad(r1[k], r1[j], r2[j], r2[k], sh(pale, 0.92))         # 新木
        b.quad(r2[k], r2[j], r3[j], r3[k], sh(pale, 1.08))         # 年轮（心材）
    # b.pos 存 (x, -z, y)：取回建模坐标是 (0, 2, -1)
    cxs = sum(b.pos[vi][0] for vi in r3) / N
    cys = sum(b.pos[vi][2] for vi in r3) / N
    czs = sum(-b.pos[vi][1] for vi in r3) / N
    ci = b.v(cxs + d[0] * 0.003, cys + d[1] * 0.003, czs + d[2] * 0.003)
    for k in range(0, N, 2):
        b.quad(r3[k], r3[(k + 1) % N], r3[(k + 2) % N], ci, sh(pale, 1.16))

    # ---- -X 树皮断口：环顶点沿轴随机推出 + 横向抖，扇形封心并内凹
    lo0 = rings[0]
    i1 = len(b.q)
    for vi in lo0:
        push = rng.uniform(0.001, 0.014)
        wob = rng.uniform(-0.004, 0.004)
        _mv(vi, -d[0] * push - u[0] * wob,
            -d[1] * push - u[1] * wob,
            -d[2] * push - u[2] * wob)
    ciA = b.v(A[0] - d[0] * 0.010, A[1] - d[1] * 0.010, A[2] - d[2] * 0.010)
    for k in range(0, N, 2):
        b.quad(lo0[k], ciA, lo0[(k + 2) % N], lo0[(k + 1) % N], sh(C_BARK_D, 0.92))
    _facet(b, i1, len(b.q), rng, 0.26)

    # ---- 纵向树皮裂（2026-11-08 评审 11：整段删除）
    # 原来这 3 片是 4 mm 宽、C_BARK_D×0.5 的平贴片，渲出来就是三条 2 px 纯黑直线，
    # 走向不沿任何棱，读作「画上去的黑线」而不是树皮裂。树皮明暗已由 band 的
    # cos 分档 + _facet 抖动给出，不再另贴细线。

    # ---- 苔藓：整段删除（2026-11-08 复核 N8）。
    # 那两团 lump 的 res=1 在 800 px 里是可见的立方体顶/侧面，颜色 C_LEAF
    # ≈#3FAE62 属于叶族、不在木头族里，且 (-0.023) 半埋量只够压住 6 mm，
    # 6_left 视角下缘仍伸出圆木轮廓、和木段之间露出背景灰。它不是接在
    # 任何木段结构上的几何，删掉不影响「劈开的一截柴」的读法。

    # ---- 断枝：从侧上方根部斜出的五棱短锥（0.015 -> 0.004，无端盖 = 断口是通的）
    b0 = (-0.126, A[1] + 0.030, A[2] + 0.036)
    b1 = (-0.166, A[1] + 0.092, A[2] + 0.082)
    _prism(b, b0, b1, 0.019, 0.0045, 5, sh(C_BARK, 1.10),
           rng=rng, jag=0.16, caps=False)
    # 断口木刺：法线必须垂直于枝干（贴着枝干铺开），若拿枝干方向当法线，
    # 两片就变成横在枝尖上的"T"形隔板，读作一个小平台而不是断口。
    tl = math.sqrt((b1[0] - b0[0]) ** 2 + (b1[1] - b0[1]) ** 2 + (b1[2] - b0[2]) ** 2)
    tw = ((b1[0] - b0[0]) / tl, (b1[1] - b0[1]) / tl, (b1[2] - b0[2]) / tl)
    sx, sy, sz = -tw[1], tw[0], 0.0
    sl = math.sqrt(sx * sx + sy * sy) or 1.0
    sp = (sx / sl, sy / sl, 0.42)
    pl = math.sqrt(sp[0] ** 2 + sp[1] ** 2 + sp[2] ** 2)
    sp = (sp[0] / pl, sp[1] / pl, sp[2] / pl)
    for (ln, wd, m, k, side) in ((0.021, 0.0055, 1.08, -0.006, 0.0042),
                                 (0.015, 0.0042, 0.90, -0.013, -0.0036)):
        cx = b1[0] + tw[0] * k + sp[0] * side
        cy = b1[1] + tw[1] * k + sp[1] * side
        cz = b1[2] + tw[2] * k + sp[2] * side
        b.plate(cx, cy, cz, ln, wd, sp, sh(C_BARK, m))

    # ---- 碎木屑（2026-11-08 评审 11：整段删除）
    # 原来 +X 端外侧压着一块楔形角料 + 一片浅色薄片，两者都不与木段相交，
    # 在 3_right / 5_front / 2_back 里就是「脱离木段、贴在地面的浅米色小片」。
    # 劈开的叙事已经由纵向剖口 + 斧劈断面（新木/年轮三档）表达，碎屑不再保留。


def build_item_flint(b, rng=None):
    """一块燧石（v21）：八面体切角 —— 上下两个尖 + 一圈八棱腰 + 两处崩口。

    方盒改成「双锥 + 八棱腰」：腰最宽、上下各收成尖，侧面一圈 8 个硬面；
    正面几块按角度取明度、背面整圈压暗当风化皮层；两处崩口换成更亮的
    斜切面，俯视能读出新打下来的石片，而不是河滩上的方砾。
    """
    rng = random.Random(5051)
    seg = 8

    def _ring(y, cx, cz, r, jag=0.0):
        out = []
        for i in range(seg):
            a = i / seg * math.tau
            rr = r * (1.0 + (rng.uniform(-jag, jag) if jag else 0.0))
            out.append(b.v(cx + math.cos(a) * rr, y, cz + math.sin(a) * rr))
        return out

    lo = _ring(0.020, 0.004, 0.000, 0.058, 0.07)
    mid = _ring(0.060, 0.002, 0.002, 0.092, 0.09)
    up = _ring(0.094, 0.008, -0.004, 0.048, 0.06)
    bot = b.v(-0.002, -0.008, 0.002)
    tip = b.v(0.014, 0.115, -0.010)

    def _band(lo_row, hi_row, boost, chips):
        for i in range(seg):
            j = (i + 1) % seg
            a = (i + 0.5) / seg * math.tau
            lit = 0.76 + 0.44 * (0.5 + 0.5 * math.cos(a - 3.927))
            base = C_STONE_W_D if math.cos(a - 0.785) > 0.35 else C_STONE_W
            c = sh(base, lit + boost)
            if i in chips:                      # 崩口：一块更亮的新茬斜切面
                c = sh(C_STONE_W_L, 1.16)
            b.quad(lo_row[i], hi_row[i], hi_row[j], lo_row[j], c)

    _band(lo, mid, 0.00, (2,))
    _band(mid, up, 0.02, (6,))
    for k in range(0, seg, 2):
        b.quad(lo[k], lo[(k + 1) % seg], lo[(k + 2) % seg], bot,
               sh(C_STONE_W_D, 0.90))
        # ① 顶锥与腰身同属一个暖石族，只提 4%（旧版 W_L×1.02 与 W_D 差 3 档）
        b.quad(up[k], tip, up[(k + 2) % seg], up[(k + 1) % seg],
               sh(C_STONE_W, 1.04))

    # ③ 原「崩口碎屑」两块（x=±0.13、底面悬空 2 cm）无处插接，直接删除：
    # 崩口本身已经由腰部的亮斜切面表达，碎屑不参与造型


def build_item_berry(b, rng=None):
    """一小截带果的断枝（v21）：斜放主枝 + 两分叉 + 三颗回转球果 + 两片叶。

    果从「两块方糖叠球」换成 seg=6 的小回转体：下收、腰最宽、顶部一圈小环
    压出凹点，轮廓是球不是锥帽；枝与叶保持原来的块面读法。
    """
    rng = random.Random(3301)

    # 主枝：斜放的一截断枝，果挂在梢上（不再是"从地里长出的三根竖杆"）
    b.beam((-0.058, 0.012, 0.026), (0.052, 0.062, -0.014), 0.0075,
           sh(C_BARK_D, 1.14), up=(0, 0, 1))
    b.beam((-0.014, 0.030, 0.014), (-0.034, 0.064, 0.042), 0.0055,
           sh(C_BARK_D, 1.04), up=(0, 0, 1))
    b.beam((0.024, 0.046, -0.004), (0.016, 0.050, -0.046), 0.0050,
           sh(C_BARK_D, 1.00), up=(0, 0, 1))

    # 三颗果：球状回转体，中心间距 >= 2r，避免糊成一团红
    for (cx, cy, cz, r) in ((0.058, 0.060, -0.018, 0.027),
                            (-0.040, 0.076, 0.046, 0.025),
                            (0.012, 0.046, -0.050, 0.024)):
        _prop_berry_ball(b, cx, cy, cz, r, C_BERRY, seg=6)

    # 两片小叶：小六面体，不用 blade_quad（俯视下平片读作"绿旗"）
    for (lx, ly, lz, lr, k) in ((-0.064, 0.028, 0.030, 0.019, 1.06),
                                (0.042, 0.072, 0.012, 0.016, 1.14)):
        hexa(b, block_pts(lx, lz, ly - lr * 0.30, ly + lr * 0.40, lr, lr,
                          rng.uniform(0.0, math.tau), rng, jag=0.26, top=0.52),
             sh(C_LEAF, k))


def build_item_mushroom(seed=149):
    """两朵蘑菇（一高一矮）+ 3 片贴地碎叶（P2 返工）。

    用户反馈「菌盖偏大偏扁」，这版把盖径收到 0.037（原 0.045，-18%），
    盖高抬到 0.055（原 0.048，+15%），h/r 从 1.07 提到 1.49 —— 侧面看是
    「伞」不是「飞碟」。菌柄同步收细（0.020→0.018 / 0.013→0.0125），
    露出地面的长度保持盖径的 0.58。两朵高差保留（顶 0.103 / 0.058）。
    约 62 quad = 124 tri。
    """
    rng = random.Random(seed)
    b = Q.QB()
    _prop_stem(b, 0.0, 0.0, -0.004, 0.050, 0.018, 0.0125,
               sh(C_PLASTER, 0.78), seg=6)
    _prop_cap(b, 0.0, 0.048, 0.0, 0.037, 0.055, sh(C_CLOTH, 0.86), seg=8)
    _prop_stem(b, 0.058, 0.028, -0.004, 0.031, 0.0105, 0.0075,
               sh(C_PLASTER, 0.72), seg=6)
    _prop_cap(b, 0.058, 0.030, 0.028, 0.0215, 0.032, sh(C_CLOTH, 0.94), seg=8)
    # ③ 原 3 片贴地碎叶（单面 blade_quad、无茎、离菌柄 5.5 cm）已删除：
    # 俯视下就是三片悬空的深绿三角，删掉反而更像「一朵蘑菇立在地上」
    return b, "qt_item_mushroom"


# ── v22 最小闭环补件（纤维 / 黏土 / 陶罐） ──────────────────────
def build_item_fiber(b, rng=None):
    """一束植纤维（v22）：6 根切齐的干草秆 + 中段扎带，高约 0.30 m。

    资源与模型一对一：这束只出现在「纤维」拾取点，外观是收割后捆好的干草，
    与地上的倒木/碎石/蘑菇在剪影上不相混。48 quad = 96 tri，item 预算 180。
    """
    rng = random.Random(8201)
    for i in range(6):
        a = math.tau * i / 6 + rng.uniform(-0.10, 0.10)
        r0 = rng.uniform(0.006, 0.022)
        x0, z0 = math.cos(a) * r0, math.sin(a) * r0
        h = rng.uniform(0.24, 0.30)
        lean = rng.uniform(0.18, 0.30) * h
        x1, z1 = x0 + math.cos(a) * lean, z0 + math.sin(a) * lean
        col = C_DRY_M if i % 2 == 0 else C_DRY_L
        b.beam((x0, 0.0, z0), (x1, h, z1), 0.0034, sh(col, 0.96))
    # 扎带：中段一圈八棱草绳，半径按秆束收拢后的实际外径给，别让它悬空
    band_rings = [(0.098, 0.056), (0.116, 0.054)]
    revolve(b, band_rings, sh(C_DRY_D, 1.02), seg=8, cap_top=sh(C_DRY_D, 0.96))
    return b, "qt_item_fiber"


def build_harvest_fiber_full(b, rng=None):
    """可采植纤维丛（v22）：13 片窄高干草 + 6 根穗头，高约 0.62 m。

    繁殖体是「高而窄的干草」，不是贴地绿草：远看比 meadow 草高一截、
    颜色偏禾秆黄，玩家能把「能采纤维的丛」和装饰草分开。260 tri。
    """
    rng = random.Random(8219)
    b.frustum(0.0, 0.0, 0.0, 0.030, 0.060, 0.048, sh(C_SOIL, 0.92))
    for i in range(13):
        a = math.tau * (i + rng.uniform(-0.18, 0.18)) / 13
        rad = rng.uniform(0.015, 0.080)
        h = rng.uniform(0.48, 0.68)
        ox = math.cos(a) * rng.uniform(0.06, 0.16)
        oz = math.sin(a) * rng.uniform(0.06, 0.16)
        cols = (C_DRY_D, C_DRY_M, C_DRY_L) if i % 3 else (C_LEAF_D, C_GRASS, C_DRY_M)
        _plant_blade_dry(b, math.cos(a) * rad, math.sin(a) * rad, h, 0.017,
                         ox, oz, cols, ky=(0.58, 1.00), soft=True)
    # 6 根穗头：细茎 + 顶端窄穗，给剪影一个明确的「禾本科」识别点
    for i in range(6):
        a = math.tau * (i + 0.4) / 6 + rng.uniform(-0.2, 0.2)
        rad = rng.uniform(0.025, 0.075)
        x, z = math.cos(a) * rad, math.sin(a) * rad
        h = rng.uniform(0.54, 0.66)
        tx, tz = x * 1.40, z * 1.40
        b.beam((x, 0.0, z), (tx, h, tz), 0.0032, sh(C_DRY_M, 0.90))
        b.frustum(tx, tz, h - 0.060, h, 0.010, 0.0045, sh(C_DRY_L, 1.06))
    return b, "qt_harvest_fiber_full"


def build_harvest_fiber_depleted(b, rng=None):
    """采完的纤维茬（v22）：6 根 0.10~0.14 m 断茬 + 土丘，48 tri。

    2026-12-09（剪影体检 P0#8）：原来只有 6 根 10~14cm 的细断茬 + 一个 7cm 土丘，
    包围盒 0.14×0.14×0.14、顶视占框 1.000 —— 接近占位件，与满果版
    （0.33×0.71 m 草束）差得太远，采空后像凭空消失。
    现在改成**草茬束**：9 片斜剪口的断草叶（0.24~0.34 m）+ 土丘，
    宽度 0.30 m 量级，剪影读成「被割过的一丛草茬」而不是一个方块。
    """
    rng = random.Random(8231)
    # 土丘：做成两级圆缓土包。原来只有一块 3cm 高的扁盘，q34 下渲出来像一块木板托着草茬。
    b.frustum(0.0, 0.0, 0.0, 0.030, 0.100, 0.086, sh(C_SOIL, 0.90))
    b.frustum(0.0, 0.0, 0.030, 0.058, 0.086, 0.052, sh(C_SOIL, 0.96))
    # 断茬：14 根（原来 9 根）。半径从 0.0085 收到 0.0055 —— 原来又粗又直，
    # 在 q34 下像一排木棍插在板上；现在细、高矮差更大、外张更明显，
    # 顶端再加一小截浅色切口，读成「割断的草茬」。
    for i in range(14):
        a = math.tau * (i + 0.35) / 14
        rad = rng.uniform(0.018, 0.092)
        x, z = math.cos(a) * rad, math.sin(a) * rad
        h = rng.uniform(0.15, 0.34)
        lean = rng.uniform(0.05, 0.16)
        ox, oz = math.cos(a) * lean, math.sin(a) * lean
        b.beam((x, -0.005, z), (x + ox, h, z + oz), 0.0055,
               sh(C_DRY_D, 0.92 + 0.06 * (i % 3)), up=(0, 0, 1))
        t = 0.93
        b.beam((x + ox * t, h * t, z + oz * t), (x + ox, h, z + oz), 0.0060,
               sh(C_DRY_L, 1.06), up=(0, 0, 1))
    # 地上散落三片割下来的干叶：采过的痕迹
    for (ax, az, bx, bz) in ((-0.150, 0.040, -0.075, 0.105),
                             (0.060, -0.140, 0.150, -0.085),
                             (-0.060, -0.150, 0.020, -0.110)):
        b.beam((ax, 0.006, az), (bx, 0.006, bz), 0.0045, sh(C_DRY_M, 0.95), up=(0, 0, 1))
    return b, "qt_harvest_fiber_depleted"


def build_clay_pit(b, rng=None):
    """黏土坑（v22）：干土外圈 + 8 个土埂 + 深色湿黏土坑心 + 2 块黏土团。

    读成「坑」靠三层：外圈亮干土、内圈暗湿泥、中间几块可挖的黏土团。
    普通 patch/dirt 只是一块平贴片，不能作为可挖点的唯一视觉。约 280 tri。
    """
    rng = random.Random(8243)
    # 外圈：一圈发亮的干土台面，把坑口框出来（比周围地面亮一档）
    revolve(b, [(0.020, 0.760), (0.046, 0.740)], sh(C_SOIL, 1.16),
              seg=8, cap_top=sh(C_SOIL, 1.10))
    # 坑心：湿黏土的深色八边形，比埂顶低 10~15 cm，读成真正的凹坑
    revolve(b, [(0.042, 0.520), (0.062, 0.500)], sh(C_CLAY_D, 0.68),
              seg=8, cap_top=sh(C_CLAY_D, 0.62))
    # 土埂：8 段高台，围住坑口；高度有起伏，避免像机器挖的圆坑
    for i in range(8):
        a = math.tau * (i + 0.5) / 8
        rad = 0.640
        x, z = math.cos(a) * rad, math.sin(a) * rad
        h = rng.uniform(0.155, 0.220)
        rr = rng.uniform(0.080, 0.110)
        b.frustum(x, z, 0.010, h, rr, rr * 0.66,
                  sh(C_SOIL, 1.02 + 0.12 * ((i * 5) % 3) / 2.0))
    # 3 块刚挖出的湿黏土团：大、亮、露出埂口，才是「可挖」的主信号
    for k, (cx, cz, r, hh) in enumerate((
            (0.20, -0.12, 0.145, 0.200),
            (-0.16, 0.16, 0.115, 0.165),
            (0.04, 0.22, 0.080, 0.125))):
        revolve(b, [(0.050, r), (0.050 + hh * 0.58, r * 0.88), (0.050 + hh, r * 0.40)],
                  sh(C_CLAY_L if k < 2 else C_CLAY, 1.04), seg=8,
                  cx=cx, cz=cz, cap_top=sh(C_CLAY_L, 1.14))
    return b, "qt_clay_pit"


def build_clay_pot(b, rng=None):
    """陶罐（v22）：鼓腹、收颈、翻唇，高 0.29 m，约 176 tri。

    黏土的第一个正向去处（装水/煮食）。低饱和赤陶色，与浆果红分开；
    口沿留一圈深色内壁，近看不会读成「实心疙瘩」。
    """
    rings = ((0.000, 0.055), (0.030, 0.105), (0.100, 0.135),
             (0.175, 0.120), (0.235, 0.080), (0.270, 0.086), (0.292, 0.090))
    revolve(b, rings, sh(C_POT, 1.00), seg=8, cap_top=None)
    # 罐底封口
    revolve(b, [(0.000, 0.056), (0.014, 0.050)], sh(C_POT_D, 0.94),
              seg=8, cap_top=sh(C_POT_D, 0.92))
    # 口沿内壁：低一圈的暗赤陶，俯视能看出「口是开的」
    revolve(b, [(0.292, 0.089), (0.268, 0.062)], sh(C_POT_D, 0.88),
              seg=8, cap_top=sh(C_POT_D, 0.80))
    # 腹部两道浅色弦纹，给回转体一点手工感
    revolve(b, [(0.120, 0.1335), (0.132, 0.1330)], sh(C_POT_L, 1.02),
              seg=8, cap_top=None)
    revolve(b, [(0.196, 0.1095), (0.208, 0.1060)], sh(C_POT_L, 1.02),
              seg=8, cap_top=None)
    return b, "qt_clay_pot"


def build_harvest_berry_full(b, rng=None):
    """野生浆果丛（v24）：细枝放射 + 互生小叶 + 成串垂果，不再是绿方块堆。

    6 根枝从根部散开，每根 3 段折线（先外展到 0.22、再向上收进冠内），
    根径 0.022、梢径 0.010；每根 3 片互生小叶，2 quad 折板（长 0.07~0.086、
    宽 0.032~0.036、叶尖下压 0.2L），半面亮半面暗。果 7 颗 seg=6 小回转体：
    两串各 3 颗垂在枝下、1 颗单挂；底面环带 0.78、顶面环带 1.10，果柄细
    0.008 且更暗。108 枝 + 36 叶 + 84 果 + 18 柄 = 246 quad = 492 tri。
    min y 逐位锁在 -0.006693（导出不烘焙，直接决定贴地）。
    """
    GROUND = -0.006692914680446561
    ANG = (0.35, 1.18, 2.02, 2.84, 3.72, 4.68)
    HW = (0.0110, 0.0082, 0.0064, 0.0050)
    P = []
    for a in ANG:
        ca, sa = math.cos(a), math.sin(a)
        pts = ((ca * 0.020, 0.000, sa * 0.020),
               (ca * 0.125, 0.105, sa * 0.125),
               (ca * 0.222, 0.245, sa * 0.222),
               (ca * 0.185, 0.386, sa * 0.185))
        P.append(pts)
        for i in range(3):
            b.beam(pts[i], pts[i + 1], HW[i],
                   sh(C_BARK, 0.96 if i == 0 else (0.92 if i == 1 else 0.88)),
                   up=(0, 0, 1))

    # 互生小叶：每根枝 3 片，左右交替，2 quad 折板
    for k, pts in enumerate(P):
        for j in range(3):
            if j == 0:
                t, pa, pb = 0.30, pts[1], pts[2]
            elif j == 1:
                t, pa, pb = 1.00, pts[1], pts[2]
            else:
                t, pa, pb = 0.55, pts[2], pts[3]
            px = pa[0] + (pb[0] - pa[0]) * t
            py = pa[1] + (pb[1] - pa[1]) * t
            pz = pa[2] + (pb[2] - pa[2]) * t
            side = 1.0 if (k + j) % 2 == 0 else -1.0
            la = ANG[k] + side * 0.98
            ln = 0.070 + 0.008 * ((k + j) % 3)
            hw = 0.016 + 0.002 * ((k * 2 + j) % 2)
            dx, dz = math.cos(la), math.sin(la)
            bx, bz = px + dx * 0.008, pz + dz * 0.008
            tx, tz = bx + dx * ln, bz + dz * ln
            ty = py - ln * 0.20
            sx, sz = -dz * hw, dx * hw
            lb = b.v(bx - sx, py + 0.001, bz - sz)
            mb = b.v(bx, py + 0.004, bz)
            rb = b.v(bx + sx, py + 0.001, bz + sz)
            lt = b.v(tx - sx * 0.45, ty, tz - sz * 0.45)
            mt = b.v(tx, ty + 0.003, tz)
            rt = b.v(tx + sx * 0.45, ty, tz + sz * 0.45)
            b.quad(lb, mb, mt, lt, sh(C_LEAF_L, 1.02))
            b.quad(mb, rb, rt, mt, sh(C_LEAF_D, 0.94))

    # 果：两串 3 颗 + 1 颗单挂，果柄细 0.008、更暗
    for (k, n) in ((1, 3), (3, 3), (5, 1)):
        pa, pb = P[k][1], P[k][2]
        qx, qy, qz = (pa[0] + (pb[0] - pa[0]) * 0.72,
                      pa[1] + (pb[1] - pa[1]) * 0.72,
                      pa[2] + (pb[2] - pa[2]) * 0.72)
        ca, sa = math.cos(ANG[k]), math.sin(ANG[k])
        drop = 0.010 if n == 1 else 0.020
        b.beam((qx, qy, qz), (qx, qy - drop, qz), 0.004,
               sh(C_BARK, 0.74), up=(0, 0, 1))
        for m in range(n):
            r = 0.019 + 0.0025 * ((k + m) % 3)
            by = qy - drop - r * 0.55 - m * r * 1.30   # ③ 原 1.62r：相邻两颗在 3.7/5.4 mm 处悬空
            revolve(b, ((by - r * 0.96, r * 0.14),
                        (by - r * 0.10, r * 1.00),
                        (by + r * 0.96, r * 0.12)),
                    None, seg=6, cx=qx + ca * 0.012 * m, cz=qz + sa * 0.012 * m,
                    cols=(sh(C_BERRY, 0.78), sh(C_BERRY, 1.10)))

    # 果串团块（2026-12-09，剪影体检 P0#4）：满果与采空原本 IoU 0.918 ——
    # 采空版用的是同一副枝/叶骨架只去掉果子，而单颗果子半径只有 1.9~2.4cm
    # 且垂在枝下，剪影里根本探不出来，玩家无法从轮廓判断这丛还能不能采。
    # 这里在冠顶加三团**大果串**：半径 5~6cm 的球团，探出枝叶骨架之外。
    #
    # 2026-12-14：单个大球渲出来像挂了三个红灯笼（太圆太规整、看不出是浆果）。
    # 改成**每串 3 颗小果堆成的果串**（上 2 + 下 1），整体外廓和原来的大球相当，
    # 但能看出是一颗一颗的浆果。面数按 480 tri 预算收敛：3 串 × 3 颗 × seg6 × 2 环带。
    for (k, rr, yy) in ((0, 0.058, 0.300), (2, 0.052, 0.330), (4, 0.060, 0.285)):
        ca, sa = math.cos(ANG[k]), math.sin(ANG[k])
        cx, cz = ca * 0.150, sa * 0.150
        br = rr * 0.56          # 单颗果半径
        dx, dz = -sa, ca        # 果串横向（垂直于枝的径向）
        for (ox, oy) in ((br * 0.86, 0.0), (-br * 0.86, 0.0), (0.0, -br * 1.55)):
            revolve(b, ((yy + oy - br * 0.96, br * 0.16),
                        (yy + oy - br * 0.10, br * 1.00),
                        (yy + oy + br * 0.96, br * 0.14)),
                    None, seg=6, cx=cx + dx * ox, cz=cz + dz * ox,
                    cols=(sh(C_BERRY, 0.74), sh(C_BERRY, 1.08)))
        # 果串顶上一小簇叶子盖住上沿，让它读成「果串」而不是「挂了几个球」
        for m in range(3):
            la = ANG[k] + m * 2.094
            lx, lz = math.cos(la), math.sin(la)
            b.quad(b.v(cx, yy + rr * 0.85, cz),
                   b.v(cx + lx * rr * 0.9, yy + rr * 0.45, cz + lz * rr * 0.9),
                   b.v(cx + lx * rr * 1.25, yy + rr * 0.20, cz + lz * rr * 1.25),
                   b.v(cx + lx * rr * 0.35, yy + rr * 0.75, cz + lz * rr * 0.35),
                   sh(C_LEAF_D, 0.90))
        # 果串顶上一小簇叶子盖住团块上沿，让它读成「果串」而不是「挂了三个球」
        for m in range(3):
            la = ANG[k] + m * 2.094
            lx, lz = math.cos(la), math.sin(la)
            b.quad(b.v(cx, yy + rr * 1.05, cz),
                   b.v(cx + lx * rr * 0.9, yy + rr * 0.55, cz + lz * rr * 0.9),
                   b.v(cx + lx * rr * 1.25, yy + rr * 0.30, cz + lz * rr * 1.25),
                   b.v(cx + lx * rr * 0.35, yy + rr * 0.95, cz + lz * rr * 0.35),
                   sh(C_LEAF_D, 0.90))

    # 整体对齐到旧版 min y（逐位一致）
    lo = min(p[2] for p in b.pos)
    dy = GROUND - lo
    if abs(dy) > 1e-12:
        b.pos = [(x, y, z + dy) for (x, y, z) in b.pos]
    i = min(range(len(b.pos)), key=lambda n: b.pos[n][2])
    x, zz, _ = b.pos[i]
    b.pos[i] = (x, zz, GROUND)
    # 地面接触接缝（2026-11-07 B-01）：1.4 cm 高的暗根盘，只压接触线，
    # 替代原来「整根枝都涂成 C_BARK_D」的做法；加在对齐之后，min y 不变。
    b.frustum(0.0, 0.0, GROUND, GROUND + 0.014, 0.085, 0.062, sh(C_BARK, 0.62))


def build_harvest_berry_depleted(b, rng=None):
    """采空后的浆果丛（v24）：同一副枝/叶骨架，只去掉果子。

    枝的 6 组坐标、3 段折线、互生叶公式与 full 逐字一致（同一株），
    只少 2 片叶（枝 4/5 的第 3 片），果位留下 4 根 1 cm 细枝头。
    108 枝 + 32 叶 + 24 柄 = 164 quad = 328 tri；轮廓与满态一致，
    min y 逐位锁在 -0.008905。

    2026-12-09（剪影体检 P0#4）：满果/采空 IoU 0.918，玩家无法从轮廓判断能否采。
    现在采空版**整体收矮**：枝梢高度 0.386 → 0.285（-26%）、外展 0.222 → 0.170，
    枝叶明显比满果版低一截 —— 采空后枝条被压回去，是自然现象。
    配合满果版新增的三团大果串（满果高 0.40 / 采空高 0.29），轮廓差远超 25%。
    """
    GROUND = -0.008905093783537803
    ANG = (0.35, 1.18, 2.02, 2.84, 3.72, 4.68)
    HW = (0.0110, 0.0082, 0.0064, 0.0050)
    P = []
    for a in ANG:
        ca, sa = math.cos(a), math.sin(a)
        pts = ((ca * 0.020, 0.000, sa * 0.020),
               (ca * 0.105, 0.080, sa * 0.105),
               (ca * 0.170, 0.185, sa * 0.170),
               (ca * 0.150, 0.285, sa * 0.150))
        P.append(pts)
        for i in range(3):
            b.beam(pts[i], pts[i + 1], HW[i],
                   sh(C_BARK, 0.96 if i == 0 else (0.92 if i == 1 else 0.88)),
                   up=(0, 0, 1))

    for k, pts in enumerate(P):
        for j in range(3):
            if k >= 4 and j == 2:
                continue
            if j == 0:
                t, pa, pb = 0.30, pts[1], pts[2]
            elif j == 1:
                t, pa, pb = 1.00, pts[1], pts[2]
            else:
                t, pa, pb = 0.55, pts[2], pts[3]
            px = pa[0] + (pb[0] - pa[0]) * t
            py = pa[1] + (pb[1] - pa[1]) * t
            pz = pa[2] + (pb[2] - pa[2]) * t
            side = 1.0 if (k + j) % 2 == 0 else -1.0
            la = ANG[k] + side * 0.98
            # 2026-12-14：采空版原本叶子和满果版逐字一致，但满果版有果串团块顶着、
            # 叶子只是陪衬；采空后没有果，叶子成了唯一的内容 —— 原来的叶几乎水平
            # （只下垂 0.2L）、半宽只有 1.6cm，在 q34 下侧过来只剩几根细绿线，
            # 整丛看着光秃秃不像植物。这里把叶加宽到 2.3cm、加长到 8.5cm 并下垂
            # 0.42L，让它读成「一片片垂着的叶子」。
            ln = 0.085 + 0.008 * ((k + j) % 3)
            hw = 0.023 + 0.002 * ((k * 2 + j) % 2)
            dx, dz = math.cos(la), math.sin(la)
            bx, bz = px + dx * 0.008, pz + dz * 0.008
            tx, tz = bx + dx * ln, bz + dz * ln
            ty = py - ln * 0.42
            sx, sz = -dz * hw, dx * hw
            lb = b.v(bx - sx, py + 0.001, bz - sz)
            mb = b.v(bx, py + 0.004, bz)
            rb = b.v(bx + sx, py + 0.001, bz + sz)
            lt = b.v(tx - sx * 0.45, ty, tz - sz * 0.45)
            mt = b.v(tx, ty + 0.003, tz)
            rt = b.v(tx + sx * 0.45, ty, tz + sz * 0.45)
            b.quad(lb, mb, mt, lt, sh(C_LEAF_L, 1.02))
            b.quad(mb, rb, rt, mt, sh(C_LEAF_D, 0.94))

    # 果没了，枝下留 4 根 1 cm 的细枝头（与满态果柄同位）
    for (k, drop) in ((1, 0.011), (3, 0.011), (5, 0.011), (0, 0.010)):
        pa, pb = P[k][1], P[k][2]
        qx, qy, qz = (pa[0] + (pb[0] - pa[0]) * 0.72,
                      pa[1] + (pb[1] - pa[1]) * 0.72,
                      pa[2] + (pb[2] - pa[2]) * 0.72)
        b.beam((qx, qy, qz), (qx, qy - drop, qz), 0.004,
               sh(C_BARK, 0.74), up=(0, 0, 1))

    lo = min(p[2] for p in b.pos)
    dy = GROUND - lo
    if abs(dy) > 1e-12:
        b.pos = [(x, y, z + dy) for (x, y, z) in b.pos]
    i = min(range(len(b.pos)), key=lambda n: b.pos[n][2])
    x, zz, _ = b.pos[i]
    b.pos[i] = (x, zz, GROUND)
    # 地面接触接缝（2026-11-07 B-01）：1.4 cm 高的暗根盘，只压接触线，
    # 替代原来「整根枝都涂成 C_BARK_D」的做法；加在对齐之后，min y 不变。
    b.frustum(0.0, 0.0, GROUND, GROUND + 0.014, 0.085, 0.062, sh(C_BARK, 0.62))



def build_harvest_shroom_full(seed=173):
    """野生菌丛（v24）：4 朵高矮不一的蘑菇，叶冠已全部删除。

    主体只有蘑菇：总高 0.203 / 0.319 / 0.435 / 0.580（0.35/0.55/0.75/1.00），
    各自从根部外倾 9~15°。盖 seg=10、3 圈环带：内圈向下的暗带是菌褶（不是
    画的褶），盖缘一档浅、盖顶一档深（同色相两档明度）；幼菇半球、成熟菇
    平凸、最老那朵盖缘微上翻。柄 seg=8、两段折线微弯，基部菌托是柄中段的
    1.35 倍，米白偏暖。地面只剩 1.8 cm 苔藓环带 + 3 片枯叶，不构成冠。
    盖 120 + 柄 64 + 苔 16 + 叶 3 = 203 quad = 406 tri；min y 仍是 -0.04。
    """
    rng = random.Random(seed)
    b = Q.QB()
    GROUND = -0.040
    # (x, z, 总高, 盖半径, 盖型 0 幼 / 1 成熟 / 2 老, 倾角, 倾向, 柄中段偏移)
    specs = ((0.005, -0.010, 0.580, 0.125, 2, 9.0, 0.62, 0.011),
             (-0.155, 0.075, 0.435, 0.098, 1, 12.0, 3.62, 0.009),
             (0.150, -0.080, 0.319, 0.075, 1, 10.0, 5.30, 0.007),
             (-0.090, -0.155, 0.203, 0.052, 0, 15.0, 1.92, 0.005))
    for (cx, cz, total, cr, kind, tdeg, da, bend) in specs:
        tilt = math.radians(tdeg)
        # 倾斜后竖直投影仍是 0.35/0.55/0.75/1.0；bend*sin 补回盖心横移的落差
        total = (total + bend * math.sin(tilt)) / math.cos(tilt)
        ch = cr * (0.92 if kind == 0 else (0.60 if kind == 1 else 0.54))
        yb = GROUND + total - ch
        mid_r = cr * 0.30
        base_r = mid_r * 1.35
        stem_top = yb + ch * 0.10 + 0.012   # ③ +12 mm：柄顶伸进盖底的菌褶锥里，
        #                                      否则两份多边形在 0.1 mm 级擦边、实际互不相交
        y_mid = GROUND + (stem_top - GROUND) * 0.42
        dx, dz = math.cos(da), math.sin(da)
        i0 = len(b.q)
        # 柄：一整根三段变径回转体（2026-11-08 评审 9）。
        # 原先是两段独立 revolve：中段颜色 0.86 → 1.00 硬切，上段圆心又横移
        # bend（5~11 mm），交界因此是一条横贯的换色直线 + 右侧轮廓 1~2 px 台阶，
        # 四根柄全被读成「中段断成两截」。现在同一圆心、同一色、半径连续，
        # 弯曲交给整朵的 _plant_tilt，不再在柄内部留接缝。
        revolve(b, ((GROUND - 0.004, base_r), (y_mid, mid_r),
                    (stem_top, cr * 0.30 * 0.86)),
                sh(C_PLASTER, 0.94), seg=8, cx=cx, cz=cz)
        # 盖：内圈暗带（菌褶）→ 盖缘浅 → 盖顶深
        if kind == 0:
            rings = ((yb + ch * 0.12, cr * 0.14), (yb, cr * 0.88),
                     (yb + ch * 0.46, cr * 0.74), (yb + ch * 1.00, cr * 0.05))
        elif kind == 1:
            rings = ((yb + ch * 0.18, cr * 0.14), (yb, cr * 0.97),
                     (yb + ch * 0.30, cr * 0.90), (yb + ch * 1.00, cr * 0.05))
        else:
            rings = ((yb + ch * 0.22, cr * 0.14), (yb, cr * 0.86),
                     (yb + ch * 0.15, cr * 1.02), (yb + ch * 0.98, cr * 0.05))
        revolve(b, rings, None, seg=10, cx=cx + dx * bend, cz=cz + dz * bend,
                cols=(sh(C_BARK_L, 0.60), sh(C_SHROOM, 1.08),
                      sh(C_SHROOM, 0.82)),
                cap_top=sh(C_SHROOM, 0.82))
        # 整朵从根部倾斜（8~15°），轴取倾向的垂线
        _plant_tilt(b, i0, cx, GROUND, cz, dz, -dx, tilt)

    # 地面衔接：1.8 cm 苔藓/落叶薄层（不规则环带）+ 3 片枯叶，不做冠
    revolve(b, ((GROUND, 0.168), (GROUND + 0.018, 0.142),
                (GROUND + 0.013, 0.020)),
            sh(C_LEAF_D, 0.88), seg=8, cx=0.010, cz=-0.030,
            jag=0.24, rng=rng)
    for (lx, lz, lw, lh, roll) in ((0.092, 0.088, 0.058, 0.032, 0.45),
                                   (-0.118, -0.022, 0.052, 0.028, -0.80),
                                   (0.018, -0.140, 0.046, 0.026, 1.20)):
        b.plate(lx, GROUND + 0.019, lz, lw, lh, (0.20, 0.96, -0.14),
                sh(C_DRY_D, 0.94), roll=roll)

    for i, p in enumerate(b.pos):
        if p[2] < GROUND:
            b.pos[i] = (p[0], p[1], GROUND)
    return b, "qt_harvest_shroom_full"


def build_harvest_shroom_depleted(seed=177):
    """采空后的菌丛（v24）：同一株的 4 个断桩 + 同款苔藓基座，无叶冠。

    桩位与满态逐一相同，直径也用满态的菌柄：基部是菌托（中段 1.35 倍），
    断口斜切朝上、截面露出米白菌肉，绝不残留菌盖。4×20 + 苔 16 + 叶 2
    = 98 quad = 196 tri；min y 仍是 -0.014958。
    """
    rng = random.Random(seed)
    b = Q.QB()
    GROUND = -0.014958261551982419
    # (x, z, 断桩高, 盖半径基准, 倾角, 倾向)
    specs = ((0.005, -0.010, 0.214, 0.125, 9.0, 0.62),
             (-0.155, 0.075, 0.162, 0.098, 12.0, 3.62),
             (0.150, -0.080, 0.113, 0.075, 10.0, 5.30),
             (-0.090, -0.155, 0.068, 0.052, 15.0, 1.92))
    for (cx, cz, h, cr, tdeg, da) in specs:
        mid_r = cr * 0.30
        dx, dz = math.cos(da), math.sin(da)
        i0 = len(b.q)
        _prop_cut_stump(b, cx, cz, GROUND, h, mid_r * 1.35, mid_r * 0.98, 0.36,
                        sh(C_PLASTER, 0.84), sh(C_PLASTER, 1.06), seg=8)
        _plant_tilt(b, i0, cx, GROUND, cz, dz, -dx, math.radians(tdeg))

    revolve(b, ((GROUND, 0.168), (GROUND + 0.018, 0.142),
                (GROUND + 0.013, 0.020)),
            sh(C_LEAF_D, 0.80), seg=8, cx=0.010, cz=-0.030,
            jag=0.24, rng=rng)
    for (lx, lz, lw, lh, roll) in ((0.092, 0.086, 0.054, 0.030, 0.40),
                                   (-0.116, -0.020, 0.048, 0.026, -0.75)):
        b.plate(lx, GROUND + 0.019, lz, lw, lh, (0.20, 0.96, -0.14),
                sh(C_DRY_D, 0.86), roll=roll)

    for i, p in enumerate(b.pos):
        if p[2] < GROUND:
            b.pos[i] = (p[0], p[1], GROUND)
    return b, "qt_harvest_shroom_depleted"


# ---- 生物：Minecraft 风轴对齐方块（v8，每件 <= 200 tri）----
# 工程约定（godot/scripts/ai/creature.gd:460-461 原文）：
#   "本脚本的模型把头和吻部建在 +Z，所以 rotation.y = atan2(dir.x, dir.z)"
# 所以三只动物的正前方统一是 +Z，上是 +Y，脚底落在 y=0，原点在四脚落地点的中心。
# 造型纪律：全部轴对齐长方体，不用 lump、不做侧倾收分；体积感只靠 hexa 的
# face_shade 六面明暗差。不对称靠"每根腿/每只耳各自的坐标和尺寸都略有不同"，
# 而不是靠整块旋转 —— 旋转会把方块变成平行四边形，MC 感立刻消失。


def _axbox(b, cx, cz, y0, y1, hx, hz, col, top=1.0, ox=0.0, oz=0.0,
           yaw=0.0, fs=(0.72, 1.00, 1.20, 0.86, 1.30, 0.64)):
    """一个严格轴对齐的长方体。top 缩放顶面，ox/oz 平移顶面（做斜颈/斜尾）。

    yaw 只给耳朵、獠牙、鬃毛、尾巴这类小块用；身体/头/腿一律 yaw=0。
    """
    cs, sn = math.cos(yaw), math.sin(yaw)
    pts = []
    for (sx, sz, yy, tp, ax, az) in (
            (-1, -1, y0, 1.0, 0.0, 0.0), (1, -1, y0, 1.0, 0.0, 0.0),
            (1, 1, y0, 1.0, 0.0, 0.0), (-1, 1, y0, 1.0, 0.0, 0.0),
            (-1, -1, y1, top, ox, oz), (1, -1, y1, top, ox, oz),
            (1, 1, y1, top, ox, oz), (-1, 1, y1, top, ox, oz)):
        if tp == 1.0:
            lx, lz = hx * sx, hz * sz
        else:
            lx, lz = hx * sx * tp + ax, hz * sz * tp + az
        pts.append((cx + cs * lx - sn * lz, yy, cz + sn * lx + cs * lz))
    hexa(b, pts, col, fs)


def _eye(b, x, y, z, sgn, col, w=0.026, h=0.019):
    """一只眼睛：贴在头面外侧的深色小方块，向外凸 3 mm（不凹进去、无 z-fighting）。"""
    b.plate(x + sgn * 0.003, y, z, w, h, (sgn, 0, 0), col)


def _mane_ridge(b, peaks, y0, hw, hz, col):
    """背脊鬃：连续锯齿脊线，相邻峰点之间是一段斜脊，没有平顶、没有竖断口。

    2026-11-08 评审 12：旧版每个峰是 z∈[cz-hz, cz+hz] 的等宽平顶，
    6 个峰各自成块 → 侧视/俯视是 5 个等尺寸矩形台阶，最高一级垂直下断。
    现在把脊线做成过所有峰点的折线：每段 2 个 quad，峰与峰之间线性过渡，
    轮廓是一排斜向的毛簇，不再有水平顶面和竖直立面。
    """
    for i in range(len(peaks) - 1):
        (z0, ya), (z1, yb_) = peaks[i], peaks[i + 1]
        l0 = b.v(-hw, y0, z0)
        l1 = b.v(-hw, y0, z1)
        r0 = b.v(hw, y0, z0)
        r1 = b.v(hw, y0, z1)
        p0 = b.v(0.0, ya, z0)
        p1 = b.v(0.0, yb_, z1)
        b.quad(l0, l1, p1, p0, sh(col, 0.86))
        b.quad(r1, r0, p0, p1, sh(col, 1.10))


# ── 曲线件公共工具（纯 quad：沿折线扫 N 棱变径截面） ──────────────
_CH_LIGHT = (-0.72, 0.22, -0.66)


def _char_dir(p):
    L = math.sqrt(p[0] * p[0] + p[1] * p[1] + p[2] * p[2]) or 1e-9
    return (p[0] / L, p[1] / L, p[2] / L)


def _char_frames(pts, ref):
    """折线每点一组截面基 (u, v)：v = t × u，保证扫出的 quad 绕序恒朝外。

    ref 是「截面长轴」的参考方向；左右镜像的肢体各自独立建面，
    不需要手动倒绕序（轨道始终用同一套右手基）。
    """
    n = len(pts)
    tan = []
    for i in range(n):
        if i == 0:
            d = [pts[1][k] - pts[0][k] for k in range(3)]
        elif i == n - 1:
            d = [pts[-1][k] - pts[-2][k] for k in range(3)]
        else:
            d = [pts[i + 1][k] - pts[i - 1][k] for k in range(3)]
        tan.append(_char_dir(d))
    out = []
    for t in tan:
        d = t[0] * ref[0] + t[1] * ref[1] + t[2] * ref[2]
        u = [ref[k] - t[k] * d for k in range(3)]
        if u[0] * u[0] + u[1] * u[1] + u[2] * u[2] < 1e-8:
            alt = (0.0, 0.0, 1.0) if abs(t[2]) < 0.9 else (1.0, 0.0, 0.0)
            d = t[0] * alt[0] + t[1] * alt[1] + t[2] * alt[2]
            u = [alt[k] - t[k] * d for k in range(3)]
        u = _char_dir(u)
        v = (t[1] * u[2] - t[2] * u[1], t[2] * u[0] - t[0] * u[2],
             t[0] * u[1] - t[1] * u[0])
        out.append((u, v))
    return out


def _char_cap(b, row, col, seg, flip=False, k=0.94):
    """把一圈 seg 顶点用 seg/2-1 个 quad 封成平面盖（不产生三角）。

    8 棱 -> 3 quad（0-1-2-3 / 3-4-5-6 / 6-7-0-3）；6 棱 -> 2；4 棱 -> 1。
    """
    idx = list(range(seg))
    while len(idx) > 4:
        q = idx[:4]
        if flip:
            b.quad(row[q[3]], row[q[2]], row[q[1]], row[q[0]], sh(col, k))
        else:
            b.quad(row[q[0]], row[q[1]], row[q[2]], row[q[3]], sh(col, k))
        idx = [idx[3]] + idx[4:] + [idx[0]]
    q = idx
    if flip:
        b.quad(row[q[3]], row[q[2]], row[q[1]], row[q[0]], sh(col, k))
    else:
        b.quad(row[q[0]], row[q[1]], row[q[2]], row[q[3]], sh(col, k))


def _char_tube(b, pts, radii, col, seg=8, cols=None, top=None, bot=None,
               ref=(0.0, 1.0, 0.0), rot=0.0, cap0=False, cap1=False,
               cap0_col=None, cap1_col=None, cap_k=0.94):
    """沿折线的 N 棱变径管（纯四边形）：躯干 / 腿 / 颈 / 头 / 吻 / 尾共用。

    * pts[i] 是截面中心；radii[i] = (r_u, r_v) 或标量，沿 (u, v) 两轴。
    * 面明度按截面法线取（0.94 ± 0.32），顶面 / 底面可换色做「背深腹浅」。
    * 端盖默认不开（藏进邻接体块）；需要露出的那一端用 cap0/cap1 封平。
    """
    frames = _char_frames(pts, ref)
    rows = []
    for i, p in enumerate(pts):
        u, v = frames[i]
        r = radii[i]
        ru, rv = (r, r) if isinstance(r, (int, float)) else (r[0], r[1])
        row = []
        for k in range(seg):
            a = math.tau * k / seg + rot
            ca, sa = math.cos(a), math.sin(a)
            row.append(b.v(p[0] + u[0] * ca * ru + v[0] * sa * rv,
                           p[1] + u[1] * ca * ru + v[1] * sa * rv,
                           p[2] + u[2] * ca * ru + v[2] * sa * rv))
        rows.append(row)
    for i in range(len(rows) - 1):
        lo, hi = rows[i], rows[i + 1]
        u, v = frames[i]
        c = cols[i] if cols else col
        for k in range(seg):
            j = (k + 1) % seg
            a = math.tau * (k + 0.5) / seg + rot
            ca, sa = math.cos(a), math.sin(a)
            nx = u[0] * ca + v[0] * sa
            ny = u[1] * ca + v[1] * sa
            nz = u[2] * ca + v[2] * sa
            nl = math.sqrt(nx * nx + ny * ny + nz * nz) or 1e-9
            n = (nx / nl, ny / nl, nz / nl)
            cc = c
            if top is not None and n[1] > 0.52:
                cc = top
            elif bot is not None and n[1] < -0.52:
                cc = bot
            d = (n[0] * _CH_LIGHT[0] + n[1] * _CH_LIGHT[1] + n[2] * _CH_LIGHT[2])
            b.quad(lo[k], lo[j], hi[j], hi[k], sh(cc, 0.94 + 0.32 * d))
    if cap0:
        _char_cap(b, rows[0], cap0_col or col, seg, True, cap_k)
    if cap1:
        _char_cap(b, rows[-1], cap1_col or col, seg, False, cap_k)


def build_char_deer(b, rng=None):
    """鹿（v16）：桶形躯干 + 加粗四腿（膝折/暗蹄）+ 楔形头 + 宽幅分叉鹿角 + 上翘短尾。

    块面约束不变（纯 quad / 逐面单色 / 平直硬边），曲线全部来自截面数：
      * 躯干沿 +Z 取 5 个八边形椭圆截面：臀鼓、腰收、胸最高、前端收口；
      * 四条腿 5 截面（髋/膝/踝/蹄顶/蹄底），腿径 ×1.3、膝处转折，
        末段 0.068 m 是比腿径宽 15% 的暗色蹄，蹄底严格贴 y=0；
      * 全身最高点仍是鹿角（角尖 1.032，总高 +2.7%）：
        主枝 3 段「上 -> 外 -> 后掠」、1/3 处向上分叉，根部 Ø0.040、末端收尖；
      * 颈 3 截面、头 4 截面（后宽前窄）、吻 2 截面，都是局部轴上的短桶；
      * 耳 / 鹿角 / 尾是 4 棱细管折线；尾两段向后上方翘起。
    脚底仍严格 y=0；身长 ~0.75 m。
    """
    fur = sh(C_CLOTH, 0.92)
    fur_l = sh(C_CLOTH, 1.16)
    fur_d = sh(C_CLOTH, 0.72)
    hoof = sh(C_BARK_D, 0.82)
    antler = sh(C_PLASTER, 0.84)
    antler_d = sh(C_PLASTER, 0.64)
    antler_l = sh(C_PLASTER, 0.98)

    # 腿：髋 -> 膝 -> 踝 -> 蹄顶 -> 蹄底（末段 0.068 m 全暗色蹄，底环严格 y=0）
    for (sx, lx, lz, y_hip, y_knee, r_hip, r_dep) in (
            (-1.0, 0.106, 0.172, 0.352, 0.205, 0.052, 0.053),
            (1.0, 0.106, 0.172, 0.352, 0.202, 0.051, 0.052),
            (-1.0, 0.110, -0.180, 0.348, 0.196, 0.056, 0.058),
            (1.0, 0.110, -0.176, 0.348, 0.199, 0.055, 0.057)):
        x = sx * lx
        _char_tube(b, [(x, y_hip, lz), (x, y_knee, lz + 0.012),
                       (x, 0.110, lz + 0.004), (x, 0.068, lz + 0.010),
                       (x, 0.0, lz + 0.010)],
                   [(r_hip, r_dep), (r_hip * 0.77, r_dep * 0.79),
                    (0.025, 0.026), (0.029, 0.030), (0.029, 0.030)],
                   fur_d, seg=6, cols=[fur_d, fur_d, fur_d, hoof],
                   ref=(1.0, 0.0, 0.0), cap0=True)

    # 躯干：横躺的八棱桶（u=+Y 为半高，v=-X 为半宽）
    _char_tube(b, [(0.0, 0.498, -0.248), (0.0, 0.493, -0.192),
                   (0.0, 0.486, -0.026), (0.0, 0.498, 0.136),
                   (0.0, 0.510, 0.208)],
               [(0.115, 0.090), (0.176, 0.136), (0.170, 0.121),
                (0.188, 0.146), (0.150, 0.110)],
               fur, seg=8, top=fur_d, bot=fur_l, cap0=True, cap1=True)

    # 颈：根部埋进胸腔，向上前弯
    _char_tube(b, [(0.0, 0.548, 0.118), (0.0, 0.672, 0.155),
                   (0.0, 0.792, 0.198)],
               [(0.072, 0.080), (0.066, 0.074), (0.082, 0.090)],
               fur, seg=6, top=fur_d, bot=fur_l, ref=(1.0, 0.0, 0.0))

    # 头：八棱短桶，后宽前窄；后口径封平（露在颈外）
    # ③ 前端截面从 (0.064, 0.078) 收到 (0.042, 0.050)：原来吻部（六棱 Ø0.09）
    # 是从这个敞口里"穿出去"的，两张管壁在半径方向差 9 mm，几何上互不相交，
    # island_check 报吻部孤立。收口后吻部基环比头的前口大 6~8 mm，两者实打实咬住。
    _char_tube(b, [(0.0, 0.858, 0.150), (0.0, 0.862, 0.236),
                   (0.0, 0.858, 0.318), (0.0, 0.850, 0.372)],
               [(0.086, 0.082), (0.094, 0.101), (0.084, 0.100),
                (0.042, 0.050)],
               fur, seg=8, top=fur_d, bot=fur_l, cap0=True)

    # 口鼻：两截收分，鼻头压深；基环往后埋到 z=0.338 并加粗到 (0.058, 0.070)，
    # 让它在头的收口处（z=0.372 时约 0.048/0.058）明确包住头的前缘
    _char_tube(b, [(0.0, 0.846, 0.338), (0.0, 0.832, 0.418)],
               [(0.058, 0.070), (0.034, 0.042)],
               fur_l, seg=6, cap1=True, cap1_col=sh(C_BARK_D, 1.10))

    # 耳朵：4 棱薄刃折线，向外张开
    for sx in (-1.0, 1.0):
        _char_tube(b, [(sx * 0.074, 0.898, 0.246), (sx * 0.092, 0.942, 0.238),
                       (sx * 0.110, 0.970, 0.226)],
                   [(0.030, 0.011), (0.025, 0.009), (0.006, 0.004)],
                   fur_d, seg=4, ref=(0.0, 0.0, 1.0), rot=math.pi * 0.25)

    # 鹿角：主枝 3 段「上 -> 外 -> 后掠」，1/3 处向上分叉；根部 Ø0.040、末端收尖
    # 2026-11-08 评审 17：4 棱 + 0.020→0.005 的半径在 4_back 只有 1~2 px 宽，
    # 从 2_top 看正反两面同形，读成一次性薄片。现在 6 棱、半径 0.030→0.010，
    # 每个截面有 3 组不同朝向的面，俯视也能读出棱柱体积。
    for sx in (-1.0, 1.0):
        a0 = (sx * 0.045, 0.905, 0.204)
        a1 = (sx * 0.072, 0.998, 0.198)
        a2 = (sx * 0.140, 1.020, 0.166)
        a3 = (sx * 0.212, 1.012, 0.100)
        _char_tube(b, [a0, a1, a2, a3],
                   [(0.034, 0.034), (0.028, 0.028), (0.020, 0.020),
                    (0.011, 0.011)],
                   antler, seg=6, cols=[antler_d, antler, antler_l],
                   ref=(0.0, 0.0, 1.0))
        _char_tube(b, [a1, (sx * 0.088, 1.026, 0.224),
                       (sx * 0.100, 1.029, 0.250)],
                   [(0.023, 0.023), (0.016, 0.016), (0.008, 0.008)],
                   antler, seg=4, cols=[antler, antler_l],
                   ref=(0.0, 0.0, 1.0))

    # 尾：短尾两段向后上方翘起（亮色，臀后可见）
    _char_tube(b, [(0.0, 0.578, -0.230), (0.0, 0.636, -0.300),
                   (0.0, 0.690, -0.336)],
               [(0.030, 0.024), (0.024, 0.019), (0.009, 0.007)],
               fur_l, seg=4, ref=(1.0, 0.0, 0.0), cap1=True)


def build_char_boar(b, rng=None):
    """野猪（v22）：按参考图从零重做。

    2026-12-09 第六轮。参考图要点：圆滚暖橙棕身体、头与身体连成一体（没有细颈）、
    大而圆的粉色鼻盘带两个深色鼻孔、嘴下一道深色嘴线、小三角耳立在头顶两侧、
    背上一排圆鼓的鬃包、短粗直腿配深色蹄、表面干净无条纹。

    结构：
      · 躯干 6 环 8 棱，腹线在中部下垂、肩隆处背线最高；顶亮底暗两档。
      · 头 5 环 8 棱，颈根直接埋在胸里（不做细颈），腮帮环横向最宽，
        眉弓环最高、面部环收小。
      · 吻 3 环 6 棱，末端略外扩成鼻盘；**两个鼻孔是独立的小暗块**，贴在鼻盘面上。
      · 下颌一块深色，比上吻短一截，读成嘴线。
      · 耳：小三角片，根在头顶两侧、尖向外上方（参考图是立耳）。
      · 鬃：5 个独立圆鼓包（4 棱小台 + 顶盖），沿背脊排开，高出背线 3.5 cm。
      · 四肢：单管 5 环（上粗下细，末端外扩成蹄），蹄段单独一档深色。
        腿必须是**一个连通体**且蹄底贴地，否则 creature.gd 认不出 4 条腿会退回程序化拼装。
      · 尾：4 环小卷尾。

    配色（参考图取色）：body #C8793A / 暗 #8F4E22 / 亮 #DDA05A，
    鼻盘 #D88850、鼻孔 #3A1F14、嘴线 #5A2E18、鬃 #A65E2A、蹄 #3A2015。
    脚底 y=0；quads=255 / tris=510（动物预算 <=520）。
    """
    c_body = sh(Q.hexc("#C8793A"), 1.00)
    c_body_d = sh(Q.hexc("#8F4E22"), 1.00)
    c_body_l = sh(Q.hexc("#DDA05A"), 1.00)
    c_snout = sh(Q.hexc("#D88850"), 1.00)
    c_nose = sh(Q.hexc("#C4703E"), 1.00)
    c_nostril = sh(Q.hexc("#3A1F14"), 1.00)
    c_mouth = sh(Q.hexc("#5A2E18"), 1.00)
    c_mane = sh(Q.hexc("#A65E2A"), 1.00)
    c_hoof = sh(Q.hexc("#3A2015"), 1.00)

    # ── 躯干：6 环 8 棱圆桶 ──
    _char_tube(b, [(0.0, 0.330, -0.300), (0.0, 0.330, -0.210),
                   (0.0, 0.325, -0.040), (0.0, 0.335, 0.110),
                   (0.0, 0.340, 0.210), (0.0, 0.345, 0.270)],
               [(0.115, 0.130), (0.175, 0.190), (0.195, 0.210),
                (0.195, 0.205), (0.170, 0.180), (0.140, 0.150)],
               c_body, seg=8, top=c_body_l, bot=c_body_d,
               cap0=True, cap1=True)

    # ── 头：颈根 -> 腮帮（最宽）-> 颅 -> 眉弓 -> 面部 ──
    _char_tube(b, [(0.0, 0.345, 0.240), (0.0, 0.350, 0.320),
                   (0.0, 0.355, 0.400), (0.0, 0.350, 0.470),
                   (0.0, 0.330, 0.530)],
               [(0.150, 0.160), (0.160, 0.185), (0.155, 0.175),
                (0.135, 0.150), (0.100, 0.115)],
               c_body, seg=8, top=c_body_l, bot=c_body_d)

    # ── 吻：3 环，末端略外扩成鼻盘 ──
    _char_tube(b, [(0.0, 0.318, 0.510), (0.0, 0.310, 0.570),
                   (0.0, 0.305, 0.615)],
               [(0.085, 0.095), (0.072, 0.084), (0.076, 0.092)],
               c_snout, seg=6, cap1=True, cap1_col=c_nose)

    # ── 鼻孔：两个独立小暗块，贴在鼻盘面上 ──
    for sx in (-1.0, 1.0):
        _char_tube(b, [(sx * 0.030, 0.308, 0.606), (sx * 0.032, 0.308, 0.622)],
                   [(0.016, 0.024), (0.013, 0.020)],
                   c_nostril, seg=4, ref=(0.0, 1.0, 0.0), cap1=True)

    # ── 下颌：深色嘴线，比上吻短一截 ──
    _char_tube(b, [(0.0, 0.270, 0.500), (0.0, 0.262, 0.580)],
               [(0.050, 0.058), (0.014, 0.016)],
               c_mouth, seg=4, ref=(0.0, 1.0, 0.0))

    # ── 耳：小三角片，根在头顶两侧、尖向外上方 ──
    for sx in (-1.0, 1.0):
        _char_tube(b, [(sx * 0.105, 0.470, 0.420), (sx * 0.165, 0.560, 0.440)],
                   [(0.050, 0.016), (0.010, 0.005)],
                   c_body_d, seg=4, ref=(1.0, 0.0, 0.35))

    # ── 四肢：单管 5 环，上粗下细，末端外扩成深色蹄 ──
    for (sx, lx, lz) in ((-1.0, 0.105, 0.150), (1.0, 0.105, 0.148),
                         (-1.0, 0.110, -0.180), (1.0, 0.110, -0.178)):
        x = sx * lx
        _char_tube(b, [(x, 0.210, lz), (x, 0.120, lz), (x, 0.058, lz),
                       (x, 0.050, lz), (x, 0.0, lz)],
                   [(0.070, 0.074), (0.062, 0.066), (0.056, 0.060),
                    (0.060, 0.064), (0.062, 0.068)],
                   c_body_d, seg=6,
                   cols=[c_body_d, c_body_d, c_body_d, c_hoof],
                   ref=(1.0, 0.0, 0.0), cap1=True)

    # ── 鬃：5 个圆鼓包沿背脊排开 ──
    for (mz, my) in ((0.090, 0.528), (0.010, 0.523), (-0.070, 0.517),
                     (-0.150, 0.510), (-0.230, 0.490)):
        _char_tube(b, [(0.0, my - 0.020, mz), (0.0, my + 0.035, mz)],
                   [(0.030, 0.030), (0.014, 0.014)],
                   c_mane, seg=4, ref=(1.0, 0.0, 0.0), cap1=True)

    # ── 尾：小卷尾 ──
    _char_tube(b, [(0.0, 0.400, -0.290), (0.0, 0.385, -0.340),
                   (0.010, 0.420, -0.360), (0.020, 0.445, -0.335)],
               [(0.018, 0.016), (0.014, 0.013), (0.011, 0.010),
                (0.005, 0.004)],
               c_body_d, seg=4, ref=(1.0, 0.0, 0.0))
    _center_xz(b)

def build_char_wolf(b, rng=None):
    """狼（v12）：细长桶身 + 加粗四腿（膝折/暗爪）+ 尖吻楔头 + 三段蓬尾。

    躯干 5 个八边形截面（臀窄、腰收、胸最深），腿 5 截面
    （髋/膝/踝/爪顶/爪底），腿径 ×1.3、末段 0.058 m 暗爪；
    颈 3 截面、头 4 截面、吻 3 截面收成尖吻；耳是 4 棱薄刃；
    尾 3 段（下垂 -> 后伸 -> 上翘），中段最粗；胸口一小撮垂毛。
    脚底 y=0；耳尖 ~0.722 m，身长 ~0.75 m。
    """
    coat = C_FUR
    coat_m = C_FUR_L
    coat_d = C_FUR_D
    paw = sh(C_FUR_D, 0.68)

    # 腿：髋 -> 膝 -> 踝 -> 爪顶 -> 爪底（末段 0.058 m 全暗色爪，底环严格 y=0）
    for (sx, lx, lz, y_knee, r0, r1) in (
            (-1.0, 0.090, 0.150, 0.142, 0.042, 0.041),
            (1.0, 0.090, 0.146, 0.139, 0.041, 0.042),
            (-1.0, 0.092, -0.152, 0.138, 0.043, 0.042),
            (1.0, 0.090, -0.148, 0.141, 0.042, 0.041)):
        x = sx * lx
        _char_tube(b, [(x, 0.272, lz), (x, y_knee, lz + 0.010),
                       (x, 0.086, lz + 0.002), (x, 0.058, lz + 0.008),
                       (x, 0.0, lz + 0.008)],
                   [(r0, r1), (r0 * 0.75, r1 * 0.78),
                    (0.022, r1 * 0.55), (0.0255, r1 * 0.64),
                    (0.0255, r1 * 0.64)],
                   coat_d, seg=6, cols=[coat_d, coat_d, coat_d, paw],
                   ref=(1.0, 0.0, 0.0), cap0=True)

    # 躯干：细长八棱桶，胸口最深、腰略收
    _char_tube(b, [(0.0, 0.368, -0.250), (0.0, 0.362, -0.198),
                   (0.0, 0.352, -0.028), (0.0, 0.366, 0.122),
                   (0.0, 0.380, 0.196)],
               [(0.088, 0.070), (0.132, 0.100), (0.124, 0.093),
                (0.148, 0.105), (0.112, 0.080)],
               coat, seg=8, top=coat_d, bot=coat_m, cap0=True, cap1=True)

    # 颈：短而上探，根部压在胸背里
    _char_tube(b, [(0.0, 0.430, 0.104), (0.0, 0.530, 0.150),
                   (0.0, 0.615, 0.198)],
               [(0.075, 0.078), (0.062, 0.066), (0.066, 0.070)],
               coat, seg=6, top=coat_d, bot=coat_m, ref=(1.0, 0.0, 0.0))

    # 头：八棱桶，额宽吻窄；后口封平
    _char_tube(b, [(0.0, 0.602, 0.174), (0.0, 0.614, 0.246),
                   (0.0, 0.610, 0.320), (0.0, 0.598, 0.360)],
               [(0.062, 0.060), (0.074, 0.074), (0.062, 0.070),
                (0.044, 0.058)],
               coat, seg=8, top=coat_d, bot=coat_m, cap0=True)

    # 吻：三截收成尖，鼻头压深
    _char_tube(b, [(0.0, 0.598, 0.342), (0.0, 0.590, 0.392),
                   (0.0, 0.582, 0.418)],
               [(0.042, 0.054), (0.030, 0.040), (0.016, 0.024)],
               C_FUR_M, seg=6, cap1=True, cap1_col=sh(C_BARK_D, 1.05))

    # 耳朵：竖立的 4 棱薄刃，略向外张
    for sx in (-1.0, 1.0):
        _char_tube(b, [(sx * 0.040, 0.662, 0.232), (sx * 0.048, 0.694, 0.222),
                       (sx * 0.053, 0.718, 0.212)],
                   [(0.032, 0.012), (0.025, 0.009), (0.006, 0.004)],
                   coat_d, seg=4, ref=(0.0, 0.0, 1.0), rot=math.pi * 0.25)

    # 尾：三段蓬松尾，加粗下垂 -> 后伸 -> 末端上翘，中段最粗
    _char_tube(b, [(0.0, 0.428, -0.212), (0.006, 0.372, -0.302),
                   (0.012, 0.276, -0.350), (0.020, 0.306, -0.390)],
               [(0.030, 0.034), (0.044, 0.050), (0.034, 0.040),
                (0.010, 0.012)],
               coat_d, seg=4, ref=(1.0, 0.0, 0.0), cap1=True)

    # 胸毛：一小撮向前下方垂
    _char_tube(b, [(0.0, 0.480, 0.176), (0.0, 0.420, 0.202)],
               [(0.052, 0.042), (0.030, 0.026)],
               coat_m, seg=4, ref=(1.0, 0.0, 0.0), cap0=True, cap1=True)


def build_hero(b, rng=None):
    """主角（v17）：1.72 m 流浪者剪影 —— 兜帽 + 围巾 + 斜挎包，脚底严格 y=0。

    现实结构先立，再套 quad 语言：
      * 腿 = 髋/膝/踝三截面，裤管塞进靴口；
      * 靴 = 方底 + 前伸鞋头（0.15 m，能读出「朝 +Z」）；
      * 躯干 = 胯窄 → 胸宽 → 肩收的四截面八棱柱，背深腹浅靠 top/bot 换色；
      * 兜帽 = 从后颈沿弧线收到尖的三截面管，正面留出脸；
      * 围巾（C_BERRY）+ 斜挎带（C_BARK）是唯一的暖色焦点，其余全部低饱和。

    不加眼睛/手指这类 <0.2 m 的细节：47.5 px/m 下不足 2 px，是噪声不是信息。
    """
    skin = C_CLOTH
    coat = C_LICHEN
    pants = C_STONE_W_D
    # 靴色（2026-11-07 B-01）：原 C_BARK_D 让整只鞋在底部读成纯黑，改回树皮主色；
    # 接地感交给 y=0~1.4 cm 的暗鞋沿（只比鞋底外扩 4 mm）。
    boot = C_BARK
    leather = C_BARK
    pack = C_SOIL
    accent = C_BERRY

    # ---- 腿：左右各 3 截面，膝略前顶
    for s in (-1.0, 1.0):
        x = 0.098 * s
        _char_tube(b, [(x, 0.88, 0.0), (x * 1.04, 0.48, 0.018), (x * 1.06, 0.15, 0.004)],
                   [0.080, 0.064, 0.054], pants, seg=6,
                   ref=(0.0, 0.0, 1.0), top=sh(pants, 1.08), bot=sh(pants, 0.88))

    # ---- 靴：方底 + 前伸鞋头 + 靴口
    for s in (-1.0, 1.0):
        x = 0.104 * s
        b.box(x - 0.062, 0.0, -0.072, x + 0.062, 0.135, 0.085, sh(boot, 0.92))
        b.box(x - 0.054, 0.012, 0.085, x + 0.054, 0.082, 0.148, sh(boot, 1.04))
        b.frustum(x, 0.0, 0.125, 0.190, 0.066, 0.072, sh(boot, 1.10))
        # 鞋底接缝：1.4 cm 高的暗沿，外扩 4 mm 露出一点点
        b.box(x - 0.066, 0.0, -0.076, x + 0.066, 0.014, 0.089, sh(boot, 0.62))

    # ---- 骨盆
    _char_tube(b, [(0.0, 0.80, 0.0), (0.0, 0.90, 0.0)],
               [(0.098, 0.142), (0.104, 0.150)], pants, seg=8,
               ref=(0.0, 0.0, 1.0), cap0=True, cap0_col=sh(pants, 0.80))

    # ---- 腰带
    b.frustum(0.0, 0.0, 0.895, 0.945, 0.152, 0.150, sh(leather, 0.88))

    # ---- 躯干：胯窄 → 胸宽 → 肩收
    _char_tube(b, [(0.0, 0.93, 0.0), (0.0, 1.06, 0.006), (0.0, 1.20, 0.010), (0.0, 1.30, 0.004)],
               [(0.104, 0.144), (0.116, 0.162), (0.124, 0.174), (0.118, 0.166)],
               coat, seg=8, ref=(0.0, 0.0, 1.0),
               top=sh(coat, 1.08), bot=sh(coat, 0.82))

    # ---- 手臂：肩 → 肘 → 腕，袖管比躯干暗一档，3/4 视角下能分出胳膊
    for s in (-1.0, 1.0):
        _char_tube(b,
                   [(0.190 * s, 1.292, 0.004), (0.222 * s, 1.070, 0.030), (0.234 * s, 0.862, 0.058)],
                   [0.062, 0.051, 0.044], coat, seg=6, ref=(0.0, 0.0, 1.0),
                   cols=[sh(coat, 0.90), sh(coat, 0.84)],
                   top=sh(coat, 0.96), bot=sh(coat, 0.78))
        # 手：短方掌，指尖朝下前方
        _char_tube(b, [(0.236 * s, 0.862, 0.060), (0.240 * s, 0.782, 0.076)],
                   [(0.048, 0.042), (0.038, 0.033)], skin, seg=6,
                   ref=(0.0, 0.0, 1.0), cap1=True, cap1_col=sh(skin, 0.92))

    # ---- 围巾：脖根一圈 + 胸前一截垂布
    b.frustum(0.0, 0.004, 1.295, 1.372, 0.118, 0.138, accent)
    b.plate(0.030, 1.245, 0.126, 0.062, 0.150, (0.0, 0.06, 1.0), sh(accent, 0.90), 0.22)

    # ---- 颈 + 头
    _char_tube(b, [(0.0, 1.300, 0.006), (0.0, 1.380, 0.012)],
               [0.058, 0.056], skin, seg=6, ref=(0.0, 0.0, 1.0))
    _char_tube(b,
               [(0.0, 1.392, 0.014), (0.0, 1.478, 0.026), (0.0, 1.556, 0.020), (0.0, 1.618, 0.006)],
               [(0.088, 0.082), (0.101, 0.094), (0.098, 0.090), (0.070, 0.064)],
               skin, seg=8, ref=(0.0, 0.0, 1.0),
               top=sh(skin, 1.06), bot=sh(skin, 0.86),
               cap0=True, cap0_col=sh(skin, 0.86), cap1=True, cap1_col=sh(skin, 0.98))

    # ---- 眉骨阴影：③ 删除。它是一张零厚度暗片，浮在脸前 3.7 mm（中心）到
    # 3.8 cm（两侧）之间，几何上没有来源；脸上的暗面改由头体的 bot/top 与兜帽
    # 投影承担。删除后 hero 少 2 tri，脸部的明暗层次不变（1.7 m 视高下不可辨）。

    # ---- 兜帽：从后颈包到耳侧再收到尖，正面让开脸
    _char_tube(b,
               [(0.0, 1.372, -0.032), (0.0, 1.512, -0.058), (0.0, 1.632, -0.030), (0.0, 1.706, 0.012)],
               [(0.132, 0.126), (0.124, 0.118), (0.088, 0.084), (0.024, 0.022)],
               coat, seg=8, ref=(0.0, 0.0, 1.0),
               top=sh(coat, 1.10), bot=sh(coat, 0.80),
               cap1=True, cap1_col=sh(coat, 1.06))

    # ---- 斜挎带：左肩 → 右胯
    b.beam((-0.150, 1.292, 0.118), (0.126, 0.940, 0.128), 0.022, sh(leather, 0.92))
    b.beam((-0.150, 1.292, -0.098), (0.126, 0.940, -0.112), 0.020, sh(leather, 0.80))

    # ---- 挎包：右胯外侧的方袋 + 袋盖
    b.box(0.108, 0.842, -0.048, 0.226, 0.986, 0.086, sh(pack, 0.94))
    b.box(0.104, 0.972, -0.056, 0.230, 1.010, 0.092, sh(pack, 1.08))
    b.box(0.176, 0.900, 0.086, 0.204, 0.934, 0.098, sh(leather, 0.94))

    return b, "qt_hero"


def build_fall(b, seed=211):
    """瀑布（R-04 2026-11-07 重做）：岩体三级台阶 + 水从岩顶翻过。

    尺寸必须保持 y=[-0.288, 2.44]（实测值），因为 world_gen 用
    「顶 = 南岸台面 1.6」反推 pos_y = -1.28，换高度会让瀑布接不上台缘。

    盲评五条改法：
      1) 出水口抬到岩唇上方：岩唇顶 2.38、水面 2.44，水先在顶面铺一段
         （z -0.40~0.16）再翻过岩唇前沿折下 —— 不再从压顶梁下面凭空冒出来；
      2) 水帘两段不同透度：上段 C_WATER（#5E93A0、更实），下段 C_WATER_L
         （#8FBFC6、更透更浅），落到底再换泡沫；
      3) 下摆 4 条长短不一的水舌（y 0.02~0.44）打散底边直线；
      4) 泡沫拆 5 个圆钝水瓣（revolve 八棱穹顶，直径 0.38~0.60 m），
         底带用 C_WATER_L×0.88 的蓝灰阴影打底，顶带 C_FOAM×0.82 —— 不是纯白平板；
      5) 删掉侧面米色贴片：岩体只用 C_STONE_W / C_STONE_W_D 两个明度层，
         岩唇也不再拿 C_STONE_W_L 提亮（原来那块亮米色搁板是「贴片」读感的来源）；
      6) 岩体由一整块方块改为下宽上窄的三级台阶（宽 1.36 / 1.16 / 0.98，
         高 1.10 / 1.80 / 2.38），正面剪影成阶梯而不是方框。

    注：岩体左右半宽 1.40、前后 0.94，与原来 1.36×0.94 基本一致，
        不影响 world_gen 里 fall 的摆放（只按 y 与缩放对齐）。
    """
    wm, wl, foam = C_WATER, C_WATER_L, C_FOAM
    sd, st = C_STONE_W_D, C_STONE_W

    # ---- 岩体：下宽上窄的三级台阶 —— 正面剪影是阶梯，不再是一个方框
    b.box(-1.36, -0.288, -1.06, 1.36, 1.10, 0.10, sh(sd, 1.02))
    b.box(-1.16, 1.02, -1.00, 1.16, 1.80, 0.04, sh(st, 0.88))
    b.box(-0.98, 1.72, -0.92, 0.98, 2.38, -0.02, sh(st, 0.96))

    # ---- 顶部两侧碎岩：把岩唇顶边打成高低不齐，避免一道水平直线
    b.box(-1.16, 1.94, -0.86, -0.76, 2.36, -0.16, sh(sd, 1.00))
    b.box(0.74, 2.02, -0.80, 1.06, 2.34, -0.22, sh(sd, 0.96))

    # ---- 岩唇：只比水帘宽 10 cm、压到石材本色 —— 不再读成米色搁板
    b.box(-0.98, 2.26, -0.46, 0.98, 2.38, 0.06, sh(st, 0.98))

    # ---- 水从岩顶翻过：顶面水片越过岩唇前沿（z=0.06）再折下
    b.box(-0.86, 2.38, -0.40, 0.86, 2.44, 0.16, sh(wm, 0.98))

    # ---- 水帘：一整片同厚水幕（前后同一 z 平面，左右同一宽度）
    # 2026-11-08 评审 16：原来是两个 box：上段 y1.34~2.44 / z0.14~0.22 / x±0.84，
    # 下段 y0.16~1.36 / z0.20~0.30 / x±0.90。正面在 y≈1.35 是一条贯通全宽的
    # 换色直线，侧面同高度有 6~8 cm 台阶 + 6 cm 宽度差。现在水体是一整块，
    # 「上实下透」只画在正面的 9 段竖条上，竖条之间共用一条起伏的边界折线，
    # 侧面是完整一片、无错位。
    b.box(-0.90, 0.16, 0.14, 0.90, 2.44, 0.30, sh(wm, 0.98))
    zf = 0.301
    xs = (-0.90, -0.70, -0.50, -0.30, -0.10, 0.10, 0.30, 0.50, 0.70, 0.90)
    # 换色边界是一条过 10 个点的折线（±5 cm 起伏），每段都斜着走：
    # 既没有一段能贯通全宽，也不会排成整齐的「城垛」。
    ys = (1.36, 1.41, 1.35, 1.44, 1.38, 1.43, 1.34, 1.45, 1.37, 1.40)
    # 2026-11-08 复核 B12：上段 C_WATER 与下段 C_WATER_L 仍是两块平涂直接
    # 相接（109,168,185 → 162,205,214，一步 53/255）。这里把水帘拆成 4 条
    # 色带，按 C_WATER→C_WATER_L 线性插值 0 / 0.45 / 0.78 / 1.00，
    # 并在同一条折线上再叠一条偏移 0.18~0.26 m 的第二折线：两条边界错开，
    # 单步色差降到 ~18/255，且没有任何一条边界横贯全宽。
    # 复核 B12 二次：4 条带仍是 4 个台阶（每步 ~19/255），只是边界成了锯齿。
    # 改成 6 条带、按 t=0/0.2/0.4/0.6/0.8/1.0 线性插值（单步 ~10/255），
    # 每条竖条的步高还各自不同（0.10~0.15 m），相邻竖条的台阶高度不齐，
    # 横向连不成一条线 —— 远看是一段渐变，不是一条换色线。
    hstep = (0.11, 0.14, 0.10, 0.15, 0.12, 0.13, 0.10, 0.14, 0.11, 0.15)
    tvals = (0.00, 0.20, 0.40, 0.60, 0.80, 1.00)
    cols_k = [tuple(wl[c] * (1.0 - t) + wm[c] * t for c in range(3))
              for t in tvals]
    for i in range(9):
        x0, x1 = xs[i], xs[i + 1]
        ya, yb = ys[i], ys[i + 1]
        ha, hb = hstep[i], hstep[i + 1]
        pa = [0.16] + [ya + k * ha for k in range(1, 6)] + [2.44]
        pb = [0.16] + [yb + k * hb for k in range(1, 6)] + [2.44]
        for k in range(6):
            b.quad(b.v(x0, pa[k], zf), b.v(x1, pb[k], zf),
                   b.v(x1, pb[k + 1], zf), b.v(x0, pa[k + 1], zf),
                   cols_k[k])

    # ---- 下摆：4 条长短不一的水舌，打散底边直线
    for (x, y0, w) in ((-0.70, 0.10, 0.13), (-0.24, 0.02, 0.11),
                       (0.30, 0.14, 0.10), (0.72, 0.06, 0.12)):
        b.box(x - w, y0, 0.24, x + w, 0.44, 0.36, sh(wl, 1.08))

    # ---- 落底泡沫：5 个圆钝水瓣（八棱穹顶），底带蓝灰阴影、顶带压暗的自色
    for (x, z, r, h) in ((-0.80, 0.30, 0.20, 0.15), (-0.40, 0.38, 0.26, 0.19),
                         (0.00, 0.30, 0.30, 0.21), (0.40, 0.38, 0.25, 0.18),
                         (0.80, 0.30, 0.19, 0.14)):
        revolve(b, [(-0.16, r), (h * 0.52, r * 0.88), (h, r * 0.10)],
                sh(foam, 0.82), seg=8, cx=x, cz=z,
                cols=[sh(wl, 0.88), sh(foam, 0.82)])

    # ---- 底部湿岩（泡沫两侧各压一块，把落点收进岩缝）
    b.box(-1.40, -0.288, 0.10, -1.10, 0.30, 0.56, sh(sd, 0.92))
    b.box(1.10, -0.288, 0.10, 1.40, 0.26, 0.52, sh(sd, 0.94))

    _center_xz(b)
    return b, "qt_fall"


# ── 水岸：芦苇（P4，无源资产补建） ───────────────────────────────
def _reed_blade(b, x, z, h, w, ang, lean, cols, soft=False):
    """一根芦苇叶：3 段渐窄的直立薄片。

    ang 是**向外**的方位：叶面横向取它的垂直方向 (-sin, cos)，前倾也朝外。
    这样每片叶既散开又外倾，整丛才会像芦苇而不是一束直棍；
    与 blade_dry_quad 的差别就是这片叶可以朝任意方位倒。

    soft=True（B 档）：折点 4→5，按原折线等值取样（+1 quad = +2 tri），
    最矮/最高的叶尖高度都不变，只把直的叶身拆成两段弧。
    """
    ca, sa = math.cos(ang), math.sin(ang)
    ux, uz = -sa, ca
    stops = ((0.0, 1.0), (0.40, 0.80), (0.74, 0.48), (1.0, 0.10))
    if soft:
        ts = (0.0, 0.20, 0.40, 0.74, 1.0)
        stops = tuple((t, _sample_poly(stops, t)) for t in ts)
        cols = (cols[0], cols[0], cols[1], cols[2])
    for i in range(len(stops) - 1):
        t0, k0 = stops[i]
        t1, k1 = stops[i + 1]
        ox0, oz0 = ca * lean * h * t0 * 0.55, sa * lean * h * t0 * 0.55
        ox1, oz1 = ca * lean * h * t1 * 0.55, sa * lean * h * t1 * 0.55
        a = b.v(x - ux * w * k0 + ox0, t0 * h, z - uz * w * k0 + oz0)
        c = b.v(x + ux * w * k0 + ox0, t0 * h, z + uz * w * k0 + oz0)
        d = b.v(x + ux * w * k1 + ox1, t1 * h, z + uz * w * k1 + oz1)
        e = b.v(x - ux * w * k1 + ox1, t1 * h, z - uz * w * k1 + oz1)
        b.quad(a, c, d, e, cols[i])


def build_reeds_green(seed=191):
    """绿芦苇：24 片三段叶 + 底部土丘，冠幅 0.64 m、高 1.20 m（对齐旧件）。

    旧件 468 tri；这里 24×6 + 12 = **156 tri**。片数没减多少，但从「同一平面
    平行排开」改成「三圈按方位角散开 + 向外倾」，环视任意角度都有叶面朝向镜头。
    """
    rng = random.Random(seed)
    b = Q.QB()
    cols = (C_LEAF_D, C_LEAF, C_LEAF_L)
    b.frustum(0.0, 0.0, 0.0, 0.055, 0.115, 0.095, sh(C_SOIL, 0.90))

    rings = ((6, 0.84, 1.24, 0.030, 0.080), (9, 0.62, 0.96, 0.080, 0.130),
             (9, 0.38, 0.72, 0.130, 0.200))
    for n, h0, h1, r0, r1 in rings:
        for i in range(n):
            a = math.tau * (i + rng.uniform(-0.18, 0.18)) / n
            rad = rng.uniform(r0, r1)
            _reed_blade(b, math.cos(a) * rad, math.sin(a) * rad,
                        rng.uniform(h0, h1), rng.uniform(0.024, 0.036),
                        a + rng.uniform(-0.30, 0.30), rng.uniform(0.10, 0.32),
                        cols, soft=True)
    return b, "qt_reeds_green"


def build_reeds_dry(seed=197):
    """枯芦苇：16 片枯叶 + 8 根香蒲（茎 + 蒲棒），高 1.43 m（对齐旧件）。

    旧件 612 tri，超 320 预算 91%；这里 16×6 + 8×12 + 8×12 + 12 = **300 tri**。
    剪影靠 8 根蒲棒立住（深棕柱头是唯一的识别点），不再靠叶片数量堆。
    """
    rng = random.Random(seed)
    b = Q.QB()
    cols = (C_DRY_D, C_DRY_M, C_DRY_L)
    b.frustum(0.0, 0.0, 0.0, 0.050, 0.105, 0.085, sh(C_SOIL, 0.90))

    for i in range(16):
        a = math.tau * (i + rng.uniform(-0.25, 0.25)) / 16
        rad = rng.uniform(0.045, 0.170)
        _reed_blade(b, math.cos(a) * rad, math.sin(a) * rad,
                    rng.uniform(0.80, 1.32), rng.uniform(0.020, 0.032),
                    a + rng.uniform(-0.35, 0.35), rng.uniform(0.10, 0.26), cols,
                    soft=True)

    for i in range(8):
        a = math.tau * (i + 0.35) / 8 + rng.uniform(-0.30, 0.30)
        rad = rng.uniform(0.060, 0.215)
        x, z = math.cos(a) * rad, math.sin(a) * rad
        h = rng.uniform(1.06, 1.46)
        tx, tz = x * 1.16, z * 1.16
        b.beam((x, 0.0, z), (tx, h - 0.02, tz), 0.0075, sh(C_DRY_M, 0.88))
        b.frustum(tx, tz, h - 0.19, h - 0.01, 0.018, 0.024, sh(C_BARK, 0.94))
    return b, "qt_reeds_dry"


# ── 水岸：睡莲（P5，无源资产补建） ───────────────────────────────
def _lily_disc(b, cx, cz, rx, rz, y0, y1, ang, col, rng, seg=8, notch=True):
    """睡莲叶：八边形扁盘（顶面 = 外环 8 + 中心 1 quad，侧壁 8 quad）。

    缺口只在一角把顶点半径收到 0.55 → 俯视是一条 V 形裂口，睡莲的识别点。
    绕序同 _patch_blob：外环按角度递减，顶面 +Y、侧壁朝外。
    """
    step = math.tau / seg
    outer = []
    for i in range(seg):
        a = ang - i * step
        k = 1.0 + rng.uniform(-0.09, 0.09)
        if notch and i == 0:
            k *= 0.55
        elif notch and i == 1:
            k *= 0.82
        outer.append((cx + math.cos(a) * rx * k, cz + math.sin(a) * rz * k))
    n4 = seg // 2
    qp = [outer[2 * k] for k in range(n4)]
    lo = [b.v(p[0], y0, p[1]) for p in outer]
    hi = [b.v(p[0], y1, p[1]) for p in outer]
    mid = [b.v(cx + (p[0] - cx) * 0.46, y1, cz + (p[1] - cz) * 0.46) for p in qp]
    for i in range(seg):
        b.quad(mid[i // 2], hi[i], hi[(i + 1) % seg], mid[(i // 2 + 1) % n4], col)
    b.quad(mid[0], mid[1 % n4], mid[2 % n4], mid[3 % n4], sh(col, 1.06))
    for i in range(seg):
        j = (i + 1) % seg
        b.quad(lo[i], lo[j], hi[j], hi[i], sh(col, 0.78))


def _lily_blossom(b, cx, cz, y0, r, rng):
    """睡莲花：两圈花瓣（外 6 / 内 5）+ 深粉花心，共 24 tri。

    花瓣是单片 quad 的锥形薄片：底窄尖宽、按仰角向外张开 ——
    iso 视角下能同时看到外圈的侧花瓣和内圈的顶花瓣，不会读成一个粉团。
    """
    for ring, n, ln, wd, tilt, col in ((0, 6, r, r * 0.50, 0.42, C_PETAL_D),
                                       (1, 5, r * 0.64, r * 0.42, 1.22, C_PETAL)):
        for i in range(n):
            a = math.tau * (i + 0.5 * ring) / n + rng.uniform(-0.10, 0.10)
            ca, sa = math.cos(a), math.sin(a)
            ux, uz = -sa, ca
            by = y0 + (0.0 if ring == 0 else 0.012)
            ty = by + math.sin(tilt) * ln
            hor = math.cos(tilt) * ln
            b0 = b.v(cx + ux * wd * 0.30, by, cz + uz * wd * 0.30)
            b1 = b.v(cx - ux * wd * 0.30, by, cz - uz * wd * 0.30)
            t1 = b.v(cx + ca * hor - ux * wd * 0.55, ty, cz + sa * hor - uz * wd * 0.55)
            t0 = b.v(cx + ca * hor + ux * wd * 0.55, ty, cz + sa * hor + uz * wd * 0.55)
            b.quad(b0, b1, t1, t0, sh(col, rng.uniform(0.90, 1.08)))
    b.frustum(cx, cz, y0 + 0.006, y0 + 0.026, r * 0.22, r * 0.14, sh(C_PETAL_D, 1.10))


def build_lily_pad(seed=223):
    """睡莲叶：3 片扁盘浮在水面，0.47×0.37 m、厚 4 mm（对齐旧件 y=[0.003,0.017]）。

    min.y 保持 0.003 —— 运行时 `WATER_Y + 0.03` 摆放，叶子本来就要浮在水上，
    不能烘到 0（否则等于把整片叶埋进水面 3 cm）。
    """
    rng = random.Random(seed)
    b = Q.QB()
    pads = ((0.000, 0.000, 0.205, 0.170, 0.0035, 0.10, C_LEAF),
            (-0.135, 0.095, 0.150, 0.128, 0.0080, 1.55, sh(C_LEAF, 1.12)),
            (0.125, -0.090, 0.132, 0.112, 0.0120, 3.35, sh(C_LEAF, 0.90)))
    for cx, cz, rx, rz, y, ang, col in pads:
        _lily_disc(b, cx, cz, rx, rz, y, y + 0.040, ang, col, rng)   # ② 4 mm → 4 cm
    return b, "qt_lily_pad"


def build_lily_flower(seed=229):
    """睡莲花：同款 3 片叶 + 2 朵花，0.47×0.50 m、高 0.068 m（对齐旧件）。

    花只开在最大的两片叶上（花心 0.03~0.07 m），第三片叶保持空叶 ——
    一丛全开花会读成「一捧粉色」，留一片空叶反而更像水生植物。
    """
    rng = random.Random(seed)
    b = Q.QB()
    pads = ((0.000, 0.000, 0.205, 0.170, 0.0035, 0.10, C_LEAF),
            (-0.140, 0.100, 0.155, 0.130, 0.0080, 1.55, sh(C_LEAF, 1.12)),
            (0.130, -0.095, 0.130, 0.110, 0.0120, 3.35, sh(C_LEAF, 0.90)))
    for cx, cz, rx, rz, y, ang, col in pads:
        _lily_disc(b, cx, cz, rx, rz, y, y + 0.040, ang, col, rng)   # ② 4 mm → 4 cm

    # ② 叶顶抬到 4 cm，花必须坐在新叶面上（原来 0.008/0.012 会被叶子吞掉）
    _lily_blossom(b, 0.02, 0.01, 0.044, 0.072, rng)
    _lily_blossom(b, -0.15, 0.11, 0.048, 0.055, rng)
    return b, "qt_lily_flower"


# ══════════════════════════════════════════════════════════════════
# 主流程
# ══════════════════════════════════════════════════════════════════
def _mk(fn, name):
    """v4 的 builder 改成 (b, rng) 形参，这里把它适配成 BUILDERS 要的 factory。"""
    b = Q.QB()
    fn(b)
    return b, name


def _preview_glb(png, glb, res=(760, 880), yaw=34.0, pitch=16.0, dist=2.45):
    """把导出的 .glb 重新导入后单件渲一张：验的是交付件（面数/绕序/顶点色）。"""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=glb)
    obs = [o for o in bpy.context.scene.objects if o.type == 'MESH']
    if not obs:
        print(f"[preview] {glb} 导入后没有网格")
        return
    _preview_one(png, obs, res=res, yaw=yaw, pitch=pitch, dist=dist)


def _preview_one(png, objs, res=(760, 880), yaw=34.0, pitch=16.0, dist=2.45):
    """单件预览：只渲目标件（其余 hide_render），CYCLES 固定 24 采样。

    `Q.preview()` 会先尝试 EEVEE；本机 headless 无 GPU，赋值得通但渲染会失败，
    且默认 64 采样在 880² 上要几分钟。这里直接钉死 CYCLES + 低采样，
    只为「形态/绕序/明暗」判读，不做成品出图。
    """
    if not isinstance(objs, (list, tuple)):
        objs = [objs]
    sc = bpy.context.scene
    for o in list(bpy.data.objects):
        if o.name.startswith(("Cam", "Sun", "Fill", "PrevGround")):
            bpy.data.objects.remove(o, do_unlink=True)
    for o in bpy.data.objects:
        if o.type == 'MESH':
            o.hide_render = o not in objs
    bpy.context.view_layer.update()
    mn, mx = [1e9] * 3, [-1e9] * 3
    for ob in objs:
        for v in ob.data.vertices:
            w = ob.matrix_world @ v.co
            for i in range(3):
                mn[i] = min(mn[i], w[i])
                mx[i] = max(mx[i], w[i])
    ctr = [(mn[i] + mx[i]) * 0.5 for i in range(3)]
    size = max(mx[i] - mn[i] for i in range(3)) or 1.0
    cam = bpy.data.objects.new("Cam", bpy.data.cameras.new("Cam"))
    sc.collection.objects.link(cam)
    sc.camera = cam
    cam.data.lens = 52.0
    d = size * dist
    el, ang = math.radians(pitch), math.radians(yaw)
    cam.location = (ctr[0] + d * math.cos(el) * math.sin(ang),
                    ctr[1] - d * math.cos(el) * math.cos(ang),
                    ctr[2] + d * math.sin(el))
    cam.rotation_euler = (Vector(ctr) - cam.location).to_track_quat('-Z', 'Y').to_euler()
    sd = bpy.data.lights.new("Sun", type='SUN')
    sd.energy = 3.4
    sd.angle = math.radians(3.0)
    so = bpy.data.objects.new("Sun", sd)
    sc.collection.objects.link(so)
    so.rotation_euler = (math.radians(54), 0, math.radians(38))
    fd = bpy.data.lights.new("Fill", type='SUN')
    fd.energy = 1.1
    fd.angle = math.radians(45.0)
    fo = bpy.data.objects.new("Fill", fd)
    sc.collection.objects.link(fo)
    fo.rotation_euler = (math.radians(-52), 0, math.radians(-135))
    w = bpy.data.worlds.new("W")
    sc.world = w
    w.use_nodes = True
    bg = w.node_tree.nodes["Background"]
    bg.inputs[0].default_value = (0.42, 0.47, 0.52, 1)
    bg.inputs[1].default_value = 1.0
    bpy.ops.mesh.primitive_plane_add(size=size * 14,
                                     location=(ctr[0], ctr[1], mn[2] - 0.004))
    gp = bpy.context.object
    gp.name = "PrevGround"
    gm = bpy.data.materials.new("Ground")
    gm.use_nodes = True
    gb = gm.node_tree.nodes["Principled BSDF"]
    gb.inputs["Base Color"].default_value = (0.30, 0.33, 0.30, 1)
    gb.inputs["Roughness"].default_value = 1.0
    gp.data.materials.append(gm)
    sc.render.resolution_x, sc.render.resolution_y = res
    sc.render.image_settings.file_format = 'PNG'
    sc.render.engine = 'CYCLES'
    sc.cycles.samples = 24
    sc.cycles.use_denoising = True
    sc.render.filepath = png
    bpy.ops.render.render(write_still=True)


# 逐件预览机位（pitch, yaw）：贴地件俯视、竖高件平视
PREVIEW_CFG = {
    "patch_moss": (44.0, 36.0), "patch_gravel": (44.0, 36.0),
    "patch_dirt": (44.0, 36.0), "pebbles": (28.0, 34.0),
    "scree_pile": (26.0, 34.0), "rock_e": (22.0, 34.0),
}


BUILDERS = [
    ("tree_broad", build_tree_broad),
    ("tree_conifer", build_tree_conifer),
    ("tree_spruce", build_tree_spruce),
    ("tree_young", build_tree_young),
    ("tree_snag", build_tree_snag),
    ("tree_giant", build_tree_giant),
    ("tree_palm", build_tree_palm),
    ("tree_birch", build_tree_birch),
    ("tree_snowpine", build_tree_snowpine),
    ("tree_cypress", build_tree_cypress),
    ("hut_cottage", lambda: build_hut(seed=3)),
    ("hut_long", build_hut_long),
    ("shed", build_shed),
    ("rock_a", build_rock_a),
    ("rock_b", build_rock_b),
    ("rock_c", build_rock_c),
    ("ruin_floor", build_ruin_floor),
    ("arch", build_arch),
    ("obelisk", build_obelisk),
    ("pillar", build_pillar),
    ("grass", build_grass),
    ("grass_dry", build_grass_dry),
    ("grass_tall", build_grass_tall),
    # 2026-12-02 远景草（LOD1）：只在 GRASS_LOD_NEAR 之外替代近景网格。
    ("grass_lod", build_grass_lod),
    # 2026-12-02 连续草毯砖（272 tri / 2.2 m 砖）：近景基底，铺满地面、互相搭接。
    ("lawn", build_lawn),
    ("shrub", build_shrub),
    ("shrub_conifer", build_shrub_conifer),
    ("fern", build_fern),
    ("fern_tall", build_fern_tall),
    ("mushroom_cluster", build_mushroom_cluster),
    ("cliff_slab", build_cliff_slab),
    ("scree_pile", build_scree_pile),
    ("rock_d", build_rock_d),
    ("rock_e", build_rock_e),
    ("iron_ore", build_iron_ore),
    ("coal_ore", build_coal_ore),
    ("snow_patch", build_snow_patch),
    ("patch_dirt", build_patch_dirt),
    ("patch_moss", build_patch_moss),
    ("patch_gravel", build_patch_gravel),
    # 脚下微地形小件（2026-12-05）：地面纯平涂后由几何提供脚下细节
    ("hummock", build_hummock),
    ("pit", build_pit),
    ("soil_patch", build_soil_patch),
    ("pebbles", build_pebbles),
    ("deadwood", build_deadwood),
    ("fire", build_fire),
    ("totem", build_totem),
    # ---- items (A group, <= 160 tri) + harvest two-state (B group, <= 480 tri)
    ("item_log", lambda: _mk(build_item_log, "qt_item_log")),
    ("item_flint", lambda: _mk(build_item_flint, "qt_item_flint")),
    ("item_berry", lambda: _mk(build_item_berry, "qt_item_berry")),
    ("item_mushroom", build_item_mushroom),
    # ---- v22 最小闭环补件：纤维 / 黏土 / 陶罐
    ("item_fiber", lambda: _mk(build_item_fiber, "qt_item_fiber")),
    ("harvest_fiber_full", lambda: _mk(build_harvest_fiber_full, "qt_harvest_fiber_full")),
    ("harvest_fiber_depleted", lambda: _mk(build_harvest_fiber_depleted, "qt_harvest_fiber_depleted")),
    ("clay_pit", lambda: _mk(build_clay_pit, "qt_clay_pit")),
    ("clay_pot", lambda: _mk(build_clay_pot, "qt_clay_pot")),
    ("harvest_berry_full", lambda: _mk(build_harvest_berry_full, "qt_harvest_berry_full")),
    ("harvest_berry_depleted", lambda: _mk(build_harvest_berry_depleted, "qt_harvest_berry_depleted")),
    ("harvest_shroom_full", build_harvest_shroom_full),
    ("harvest_shroom_depleted", build_harvest_shroom_depleted),
    # ---- v8：Minecraft 风动物（每件 <= 200 tri，+Z 为正前方）
    ("hero", lambda: _mk(build_hero, "qt_hero")),
    ("fall", lambda: _mk(build_fall, "qt_fall")),
    ("reeds_green", build_reeds_green),
    ("reeds_dry", build_reeds_dry),
    ("lily_pad", build_lily_pad),
    ("lily_flower", build_lily_flower),
    ("char_deer", lambda: _mk(build_char_deer, "qt_char_deer")),
    ("char_boar", lambda: _mk(build_char_boar, "qt_char_boar")),
    ("char_wolf", lambda: _mk(build_char_wolf, "qt_char_wolf")),
]

bpy.ops.object.select_all(action='SELECT')
bpy.ops.object.delete()
MAT = Q.qmat("QuadVCOL", rough=0.94)

# G7 那轮把下面这些资产的 bbox.min.y 烘成了 0，world_gen.PIVOT_OFFSET 再按
# 「GLB 底在 0」回加原始埋深。后来的重建没有补这笔平移，同一条运行路径上就同时
# 存在「0 基准」和「原始基准」两种 GLB，树/草会凭空多沉 2~45 cm。这里显式烘回来。
BAKE_MINY_ZERO = {
    "qt_tree_broad", "qt_tree_snag",
    "qt_grass", "qt_grass_tall", "qt_shrub",
    "qt_item_mushroom", "qt_harvest_shroom_full",
    "qt_patch_dirt", "qt_patch_moss", "qt_patch_gravel",
    "qt_reeds_green", "qt_reeds_dry",
}

made = []
for key, fn in BUILDERS:
    if ONLY_KEYS and key not in ONLY_KEYS:
        continue
    b, name = fn()
    if name in BAKE_MINY_ZERO:
        my = min(p[2] for p in b.pos)
        b.pos = [(x, y, z - my) for (x, y, z) in b.pos]
    ob = Q.build(name, b, MAT)
    qn = len(b.q)
    # 2026-12-14：真实三角面按**建成后的多边形**数（重复索引的 quad 会被
    # from_pydata 退化成三角面，理论值 qn*2 会虚报），顺手把退化件单独报出来。
    tri_real = sum(len(p.vertices) - 2 for p in ob.data.polygons)
    bad = sum(1 for p in ob.data.polygons if len(p.vertices) != 4)
    mn = [min(p[i] for p in b.pos) for i in range(3)]
    mx = [max(p[i] for p in b.pos) for i in range(3)]
    print(f"[build] {key:12s} quads={qn:5d} tris={tri_real:5d} verts={len(b.pos):6d} "
          f"size=({mx[0]-mn[0]:.2f},{mx[2]-mn[2]:.2f},{mx[1]-mn[1]:.2f}) "
          f"y=[{mn[2]:.3f},{mx[2]:.3f}] half=({(mx[0]-mn[0])*0.5:.2f},{(mx[1]-mn[1])*0.5:.2f})"
          + (f"  ⚠退化{ bad }面" if bad else ""))
    made.append((key, name, ob))

for key, name, ob in made:
    glb = os.path.join(EXPORT_DIR, name + ".glb")
    ok = Q.export_glb(glb, [ob])
    s = os.path.getsize(glb) if os.path.exists(glb) else 0
    print(f"[export] {glb} ok={ok} bytes={s}")

# 预览单独一轮：**导出的 .glb 重新导入**再渲，验的就是交付件本身
# （2026-12-14：之前渲的是内存里的网格，导出掉了面也看不出来）
if PREVIEW_DIR and made:
    os.makedirs(PREVIEW_DIR, exist_ok=True)
    for key, name, _ob in made:
        png = os.path.join(PREVIEW_DIR, name + ".png")
        _pt, _py = PREVIEW_CFG.get(key, (16.0, 34.0))
        _preview_glb(png, os.path.join(EXPORT_DIR, name + ".glb"),
                     yaw=_py, pitch=_pt)
        print(f"[preview] {png}")

print(f"[done] assets={len(made)} dir={EXPORT_DIR}")
