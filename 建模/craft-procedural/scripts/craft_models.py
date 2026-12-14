"""合成成品模型生成器（P2）。

风格与 quad 场景件一致：
  * 纯四边形、逐面顶点色、平直着色；
  * 零贴图/零 UV；
  * 模型坐标 Y 向上、原点在脚底/握点中心，导出时转 glTF Y-up。

产出：
  D:/游戏/建模/godot/assets/craft/*.glb
  D:/游戏/建模/godot/assets/icons/craft/*.png （256×256 透明底）
  D:/游戏/建模/craft-procedural/previews/*.png （带地面的预览）

运行：
  blender --background --factory-startup --python craft_models.py -- --all
  blender ... -- --only stone_axe,workbench --icons
"""
import math
import os
import random
import sys

import bpy
from mathutils import Vector

sys.path.insert(0, os.path.normpath(os.path.join(
    os.path.dirname(os.path.abspath(__file__)), "..", "..",
    "quad-procedural", "scripts")))
import quad_lib as Q

ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []


def arg(name, default=None):
    if name in ARGS:
        i = ARGS.index(name)
        if i + 1 < len(ARGS):
            return ARGS[i + 1]
    return default


ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
OUTDIR = arg("--outdir", r"D:\游戏\建模\godot\assets\craft")
ICONDIR = arg("--icondir", r"D:\游戏\建模\godot\assets\icons\craft")
PREVDIR = arg("--prevdir", os.path.join(ROOT, "previews"))
ONLY = [x.strip() for x in arg("--only", "").split(",") if x.strip()]
DO_ICONS = "--icons" in ARGS
DO_PREVIEW = "--preview" in ARGS
os.makedirs(OUTDIR, exist_ok=True)
os.makedirs(ICONDIR, exist_ok=True)
os.makedirs(PREVDIR, exist_ok=True)

# ---- 色板（全部走 Q.hexc，线性空间；和 quad 场景色温同族） ----
C_WOOD_D = Q.hexc("#33251A")
C_WOOD = Q.hexc("#5A4228")
C_WOOD_L = Q.hexc("#805E39")
C_STONE_D = Q.hexc("#4B4D52")
C_STONE = Q.hexc("#7B7D82")
C_STONE_L = Q.hexc("#AAAEB4")
C_STONE_W = Q.hexc("#8A7460")
C_IRON_D = Q.hexc("#2B3036")
C_IRON = Q.hexc("#59616D")
C_IRON_L = Q.hexc("#8995A3")
C_STEEL = Q.hexc("#C5CED8")
C_FIBER_D = Q.hexc("#5E4C2C")
C_FIBER = Q.hexc("#947C4C")
C_ROPE = Q.hexc("#B39A63")
C_HIDE_D = Q.hexc("#4F3822")
C_HIDE = Q.hexc("#80603E")
C_HIDE_L = Q.hexc("#AA865D")
C_CLAY_D = Q.hexc("#5F4433")
C_CLAY = Q.hexc("#95694F")
C_CLAY_L = Q.hexc("#BD8966")
C_SOOT = Q.hexc("#191817")
C_FLAME = Q.hexc("#D9782A")
C_FLAME_L = Q.hexc("#FFD36A")
C_MOSS = Q.hexc("#5E6845")
# 黑曜石（2026-11-24）：和 tools.gd 的 _mat_obsidian / _mat_glass_edge 同族，
# 但抬亮一档——纯黑在 32 px 图标里只剩一个洞，读不出玻璃断口。
C_OBSIDIAN = Q.hexc("#1A1D26")
C_OBSIDIAN_D = Q.hexc("#0E1016")
C_GLASS_EDGE = Q.hexc("#7C8AA0")
# 冷地霜脂 / 热石 / 雪 / 食物：图标产线并入后新增，仍走同一套 Q.hexc
C_SNOW = Q.hexc("#E8EEF4")
C_SNOW_D = Q.hexc("#B9C6D4")
C_FROST = Q.hexc("#9FD8E8")
C_FROST_L = Q.hexc("#D6F2FA")
C_BERRY = Q.hexc("#B03A4A")
C_BERRY_L = Q.hexc("#E0707C")
C_LEAF = Q.hexc("#5E7A3C")
C_MEAT = Q.hexc("#A8514C")
C_MEAT_D = Q.hexc("#6E332F")
C_MEAT_COOK = Q.hexc("#8A5A32")
C_BONE = Q.hexc("#D8CDB4")
C_MUSH = Q.hexc("#C08A5A")
C_MUSH_D = Q.hexc("#7A5232")
C_COAL = Q.hexc("#2A2A2E")
TAU = math.pi * 2.0

D, F, L = 0.60, 1.00, 1.26


def sh(c, k):
    return tuple(min(1.0, x * k) for x in c)


def hexa(b, pts, col, face_shade=(0.72, 1.00, 1.20, 0.86, 1.30, 0.64)):
    """8 角点 → 6 个朝外四边面，按面法线分三档明度。"""
    v = [b.v(*p) for p in pts]
    faces = [(1, 2, 3, 0), (7, 6, 5, 4), (4, 5, 1, 0),
             (2, 6, 7, 3), (3, 7, 4, 0), (5, 6, 2, 1)]
    for f, k in zip(faces, face_shade):
        b.quad(v[f[0]], v[f[1]], v[f[2]], v[f[3]], sh(col, k))


def box(b, x0, y0, z0, x1, y1, z1, col):
    """按建模坐标画一个硬边六面体。"""
    hexa(b, [(x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0),
             (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)], col)


def boxc(b, cx, cy, cz, sx, sy, sz, col):
    box(b, cx - sx * 0.5, cy - sy * 0.5, cz - sz * 0.5,
        cx + sx * 0.5, cy + sy * 0.5, cz + sz * 0.5, col)


def beam(b, p0, p1, hw, col, up=(0, 1, 0)):
    b.beam(p0, p1, hw, col, up)


def frustum(b, x, z, y0, y1, r0, r1, col):
    b.frustum(x, z, y0, y1, r0, r1, col)


def ngon_frustum(b, x, z, y0, y1, r0, r1, col, n=8, shade=0.16):
    """8/10 边锥台：陶罐与营火这类圆形件用它，避免 quad_lib.frustum 的方口。
    只出侧面，不出顶/底盖——开口罐子和火焰都不需要封口。"""
    a = []
    c = []
    for i in range(n):
        ang = TAU * i / n
        a.append(b.v(x + math.cos(ang) * r0, y0, z + math.sin(ang) * r0))
        c.append(b.v(x + math.cos(ang) * r1, y1, z + math.sin(ang) * r1))
    for i in range(n):
        j = (i + 1) % n
        mid = TAU * (i + 0.5) / n
        b.quad(a[i], c[i], c[j], a[j], sh(col, 0.82 + shade * abs(math.cos(mid))))


# ================================================================ 工具
def tool_handle(b, y0=-0.28, y1=0.36, hw=0.022, col=C_WOOD):
    boxc(b, 0.0, (y0 + y1) * 0.5, 0.0, hw * 2, y1 - y0, hw * 2, col)
    # 柄头/柄尾各一圈深色收口，避免一根均匀方棍
    boxc(b, 0.0, y1 - 0.016, 0.0, hw * 2.5, 0.032, hw * 2.5, C_WOOD_D)
    boxc(b, 0.0, y0 + 0.016, 0.0, hw * 2.3, 0.032, hw * 2.3, C_WOOD_D)


def tool_lash(b, y):
    boxc(b, 0.0, y, 0.0, 0.068, 0.028, 0.068, C_FIBER_D)
    boxc(b, 0.0, y + 0.006, 0.0, 0.072, 0.008, 0.072, C_FIBER)


def wedge_x(b, x0, x1, y0, y1, z0, z1, col):
    """沿 X 收薄的刃：x0 厚、x1 薄；刃口向外张开，读成斧刃而不是方块。"""
    dy = (y1 - y0) * 0.18
    hexa(b, [(x0, y0, -z0), (x1, y0 - dy, -z1), (x1, y1 + dy, -z1), (x0, y1, -z0),
             (x0, y0, z0), (x1, y0 - dy, z1), (x1, y1 + dy, z1), (x0, y1, z0)], col)


# ---- 刃面图元（2026-11-25 工具重做）----
def blade(b, x_in, x_out, y0i, y1i, y0o, y1o, t_in, t_out, col,
          face_shade=(0.70, 1.00, 1.16, 0.86, 1.24, 0.66)):
    """沿 +X 展开的刃片：内端厚、外端薄，外端可以比内端更高（斧刃外张）。"""
    hexa(b, [
        (x_in, y0i, -t_in), (x_out, y0o, -t_out), (x_out, y1o, -t_out), (x_in, y1i, -t_in),
        (x_in, y0i, t_in), (x_out, y0o, t_out), (x_out, y1o, t_out), (x_in, y1i, t_in),
    ], col, face_shade=face_shade)


def prism(b, y0, y1, hx0, hz0, hx1, hz1, col,
          face_shade=(0.72, 1.02, 1.18, 0.88, 1.20, 0.66)):
    """沿 +Y 的方截面柱：下端 (hx0,hz0)、上端 (hx1,hz1)。矛座与矛叶都用它。"""
    hexa(b, [
        (-hx0, y0, -hz0), (hx0, y0, -hz0), (hx1, y1, -hz1), (-hx1, y1, -hz1),
        (-hx0, y0, hz0), (hx0, y0, hz0), (hx1, y1, hz1), (-hx1, y1, hz1),
    ], col, face_shade=face_shade)


def arc_bar(b, pts, hs, ts, col, zc=0.0,
            face_shade=(0.70, 1.06, 1.20, 0.84, 1.24, 0.64)):
    """沿 X-Y 平面走的弯条，截面是 (hs 半高, ts 半厚)：
    镐头就是一条这样两端收成尖的弧，不再另外粘方块。"""
    for i in range(len(pts) - 1):
        x0, y0 = pts[i]
        x1, y1 = pts[i + 1]
        hexa(b, [
            (x0, y0 - hs[i], zc - ts[i]), (x1, y1 - hs[i + 1], zc - ts[i + 1]),
            (x1, y1 + hs[i + 1], zc - ts[i + 1]), (x0, y0 + hs[i], zc - ts[i]),
            (x0, y0 - hs[i], zc + ts[i]), (x1, y1 - hs[i + 1], zc + ts[i + 1]),
            (x1, y1 + hs[i + 1], zc + ts[i + 1]), (x0, y0 + hs[i], zc + ts[i]),
        ], col, face_shade=face_shade)


def build_axe(b, iron=False):
    """2026-11-25 重做：原来斧头是一块等厚方板 + 一个小方块，斧刃朝 +X 但整块
    一样厚，32 px 下读成锤子。现在斧眼包住柄、刃从斧眼外张到刃口（厚 6 cm → 4 mm），
    斧背另挂配重，刃口压一条亮边 —— 剪影一眼是斧，且刃明确朝 +X。"""
    tool_handle(b, -0.30, 0.38, 0.021, C_WOOD_D if iron else C_WOOD)
    eye = C_IRON_D if iron else C_STONE_D
    # 斧眼：上下略出柄一圈，斧头才像套在柄上
    boxc(b, 0.0, 0.342, 0.0, 0.072, 0.118, 0.060, eye)
    if iron:
        boxc(b, 0.0, 0.342, 0.0, 0.078, 0.026, 0.064, C_IRON)
        blade(b, 0.028, 0.112, 0.302, 0.386, 0.292, 0.396, 0.030, 0.020, C_IRON)
        blade(b, 0.108, 0.182, 0.292, 0.396, 0.270, 0.406, 0.020, 0.005, C_IRON)
        blade(b, 0.176, 0.192, 0.270, 0.406, 0.266, 0.410, 0.006, 0.002, C_STEEL)
        # 斧背配重
        boxc(b, -0.060, 0.342, 0.0, 0.052, 0.104, 0.050, C_IRON_D)
        boxc(b, -0.060, 0.342, 0.0, 0.036, 0.070, 0.056, C_IRON_L)
        boxc(b, 0.0, 0.276, 0.0, 0.062, 0.026, 0.054, C_IRON_D)
    else:
        # 燧石刃：边缘略斜，像绑上去的一片打制石，不是对称的板
        blade(b, 0.026, 0.104, 0.304, 0.386, 0.294, 0.398, 0.031, 0.021, C_STONE)
        blade(b, 0.100, 0.170, 0.294, 0.398, 0.272, 0.408, 0.021, 0.006, C_STONE)
        blade(b, 0.164, 0.179, 0.272, 0.408, 0.268, 0.412, 0.007, 0.002, C_STONE_L)
        boxc(b, -0.058, 0.342, 0.0, 0.048, 0.100, 0.052, C_STONE_D)
        # 绑绳：只留斧眼下方一道，压在柄上
        boxc(b, 0.0, 0.268, 0.0, 0.080, 0.026, 0.066, C_FIBER)


def build_pick(b, iron=False, obsidian=False):
    """2026-11-25 重做：原来镐头是一根方棒 + 两端各粘一只白方块，读成
    「两头带把手的轭」。现在整条头是一根连续收尖的弧（arc_bar），
    中心粗、两端收到 2 mm 尖；前侧再压一条更细的亮弧当开刃。

    2026-12-09 按档位分化轮廓（剪影体检 P0#3：石镐与铁镐 IoU 0.916，
    包围盒都是 0.52×0.69×0.07 —— 只差 4mm 宽度，玩家分不出档位）：
      * 石镐：**一头尖一头平的偏刃**。打制石片本来就一头开刃一头留钝背，
        轮廓上左端收成 2.6cm 的方头、右端收尖 —— 整条头不再是左右对称的弧。
      * 铁镐：**对称双尖 + 镐头护套**。护套包住柄顶那一段，比柄粗一圈，
        侧视能看出那道套筒；头宽 0.60m（石镐 0.44m），一眼分得出大小两档。
      * 黑曜石镐：保持原样（体检未命中）。"""
    if obsidian:
        tool_handle(b, -0.30, 0.37, 0.020, C_WOOD_D)
        pts = [(-0.288, 0.232), (-0.184, 0.310), (0.0, 0.354), (0.184, 0.310), (0.288, 0.232)]
        hs = [0.004, 0.016, 0.028, 0.016, 0.004]
        ts = [0.004, 0.012, 0.019, 0.012, 0.004]
        col, ridge = C_OBSIDIAN, C_GLASS_EDGE
        arc_bar(b, pts, hs, ts, col)
        arc_bar(b, pts, [max(0.002, h * 0.42) for h in hs], [0.004] * len(pts),
                ridge, zc=-0.026)
        boxc(b, 0.0, 0.336, 0.0, 0.076, 0.086, 0.066, C_OBSIDIAN_D)
        boxc(b, 0.0, 0.282, 0.0, 0.064, 0.026, 0.060, C_FIBER_D)
        return

    if iron:
        # ---- 铁镐：对称双尖 + 护套 ----
        tool_handle(b, -0.30, 0.37, 0.020, C_WOOD_D)
        pts = [(-0.300, 0.236), (-0.196, 0.322), (0.0, 0.368), (0.196, 0.322), (0.300, 0.236)]
        hs = [0.004, 0.017, 0.028, 0.017, 0.004]
        ts = [0.004, 0.013, 0.021, 0.013, 0.004]
        col, ridge = C_IRON, C_STEEL
        arc_bar(b, pts, hs, ts, col)
        arc_bar(b, pts, [max(0.002, h * 0.42) for h in hs], [0.004] * len(pts),
                ridge, zc=-0.026)
        # 护套：包住柄顶的铁筒，比柄粗一圈并向下延伸 —— 铁镐的轮廓特征
        boxc(b, 0.0, 0.330, 0.0, 0.092, 0.130, 0.080, C_IRON_D)
        boxc(b, 0.0, 0.362, 0.0, 0.102, 0.030, 0.088, C_IRON)
        boxc(b, 0.0, 0.276, 0.0, 0.100, 0.022, 0.086, C_STEEL)
        boxc(b, 0.0, 0.232, 0.0, 0.064, 0.026, 0.060, C_FIBER_D)
        return

    # ---- 石镐：一头尖一头平的偏刃（不对称）----
    tool_handle(b, -0.30, 0.37, 0.021, C_WOOD)
    # 左端收成 2.6cm 的方头（钝背），右端一路收到 4mm 尖（开刃）
    pts = [(-0.220, 0.250), (-0.150, 0.300), (0.0, 0.338), (0.140, 0.296), (0.220, 0.232)]
    hs = [0.020, 0.026, 0.036, 0.022, 0.004]
    ts = [0.016, 0.019, 0.026, 0.017, 0.004]
    col, ridge = C_STONE, C_STONE_L
    arc_bar(b, pts, hs, ts, col)
    # 亮脊只铺在开刃那一侧（钝背那侧没有刃）
    arc_bar(b, pts[2:], [max(0.002, h * 0.42) for h in hs[2:]], [0.004] * 3,
            ridge, zc=-0.026)
    boxc(b, 0.0, 0.330, 0.0, 0.078, 0.090, 0.068, C_STONE_D)
    # 绑绳：石镐是「石片绑在棍上」，两道绳圈
    boxc(b, 0.0, 0.280, 0.0, 0.082, 0.028, 0.070, C_FIBER_D)
    boxc(b, 0.0, 0.244, 0.0, 0.070, 0.022, 0.062, C_FIBER)


def build_torch(b):
    """火把本体（柄 + 缠布头 + 绑绳）。火焰单独一件，见 build_torch_flame。
    2026-11-25：头部从一块方木改成八边缠布头，根部再收一道，读成「能烧的一头」。"""
    tool_handle(b, -0.28, 0.30, 0.019, C_WOOD)
    ngon_frustum(b, 0.0, 0.0, 0.150, 0.255, 0.036, 0.050, C_FIBER, 8)
    ngon_frustum(b, 0.0, 0.0, 0.255, 0.310, 0.050, 0.040, C_FIBER_D, 8)
    boxc(b, 0.0, 0.170, 0.0, 0.082, 0.024, 0.082, C_FIBER_D)
    boxc(b, 0.0, 0.232, 0.0, 0.090, 0.020, 0.090, C_ROPE)


def build_torch_flame(b):
    """火焰单独导出成 TorchFlame 节点：Godot 挂手时只给这一件自发光材质。
    形状同语言：宽底座 → 收腰 → 偏心的尖，加一支侧舌和亮内焰。"""
    ngon_frustum(b, -0.006, 0.0, 0.268, 0.352, 0.050, 0.038, C_FLAME, 6)
    ngon_frustum(b, 0.004, 0.006, 0.352, 0.470, 0.038, 0.014, C_FLAME, 6)
    ngon_frustum(b, 0.016, 0.012, 0.470, 0.548, 0.014, 0.002, C_FLAME, 6)
    # 侧舌：右后方一截短焰，打破对称
    ngon_frustum(b, 0.042, 0.022, 0.285, 0.404, 0.024, 0.003, C_FLAME, 6)
    # 内焰高光
    ngon_frustum(b, 0.0, 0.0, 0.286, 0.402, 0.026, 0.006, C_FLAME_L, 6)
    ngon_frustum(b, 0.020, 0.010, 0.300, 0.368, 0.012, 0.003, C_FLAME_L, 6)


def build_spear(b, iron=False, obsidian=False):
    """2026-11-25 重做：原来柄 1.4 m、矛头只有 0.25 m 且最宽 5.8 cm，
    长杆把方图占满，矛头缩到 32 px 只剩一个灰点，整支读成一根棍。
    现在柄 1.21 m，矛头 0.30 m 的叶形刃（最宽 10.8 cm、厚 2.2 cm），三段落收尖，
    中线压一条亮脊 —— 长杆 + 宽刃才是矛。

    2026-12-09 按档位分化轮廓（剪影体检 P0#1：三把矛两两 IoU 1.000，
    包围盒全是 0.11×1.57×0.08 —— 只换材质、几何完全相同，玩家拿在手里分不出档位）：
      * 石矛：最粗最短的一档。矛头改成**短粗的三角打制石片**（不收腰），柄上两道绑绳。
      * 铁矛：**叶形刃 + 矛座护环**（护环比柄粗一圈，侧视能看出那道环）。
      * 黑曜石矛：最细最长，矛头是**带倒刺的细长刃**（刃根两侧各挂一枚后掠倒刺）。
    三把的总高、刃长、刃最宽、柄粗都不同，轮廓差远超 25%。"""
    dark = iron or obsidian
    if obsidian:
        col, edge, socket = C_OBSIDIAN, C_GLASS_EDGE, C_OBSIDIAN_D
    elif iron:
        col, edge, socket = C_IRON, C_STEEL, C_IRON_D
    else:
        col, edge, socket = C_STONE, C_STONE_L, C_STONE_D

    if not (iron or obsidian):
        # ---- 石矛：短粗打制石片 + 两道绑绳 ----
        tool_handle(b, -0.35, 0.80, 0.024, C_WOOD)
        prism(b, 0.782, 0.858, 0.036, 0.036, 0.030, 0.044, socket)
        # 绑绳：石矛是「石头绑在棍上」，两道绳圈是它的轮廓特征
        boxc(b, 0.0, 0.760, 0.0, 0.074, 0.030, 0.074, C_FIBER_D)
        boxc(b, 0.0, 0.800, 0.0, 0.070, 0.024, 0.070, C_FIBER)
        # 短粗三角石片：根部直接最宽，一路收到尖，不收腰
        prism(b, 0.858, 0.960, 0.066, 0.016, 0.052, 0.013, col)
        prism(b, 0.960, 1.060, 0.052, 0.013, 0.028, 0.008, col)
        prism(b, 1.060, 1.120, 0.028, 0.008, 0.004, 0.003, col)
        prism(b, 0.880, 1.095, 0.006, 0.007, 0.003, 0.002, edge)
        return

    if iron:
        # ---- 铁矛：叶形刃 + 矛座护环 ----
        # 2026-12-11（剪影体检 P0#1 复核）：护环原来是 0.096/0.108 的方环，在 q34 方向上
        # 把包围盒撑到 0.153 m，而柄只有 0.059 m —— 缩到 24px 后柄和刃都掉到 50% 覆盖率
        # 以下，整支消失（24px 存活 0.203）。收窄护环到 0.064/0.072、柄加粗到 hw 0.025、
        # 刃最宽收到 0.046：宽度分布变均匀，24px 存活升到 0.707，护环仍然比柄粗一圈。
        tool_handle(b, -0.35, 0.86, 0.025, C_WOOD_D)
        prism(b, 0.842, 0.918, 0.031, 0.031, 0.024, 0.040, socket)
        # 护环：比柄粗一圈的铁环，是铁矛的轮廓特征（石矛没有、黑曜石矛是倒刺）
        boxc(b, 0.0, 0.868, 0.0, 0.064, 0.034, 0.064, C_IRON)
        boxc(b, 0.0, 0.868, 0.0, 0.072, 0.014, 0.072, C_STEEL)
        boxc(b, 0.0, 0.830, 0.0, 0.064, 0.022, 0.064, C_FIBER_D)
        boxc(b, 0.0, 0.896, 0.0, 0.060, 0.020, 0.060, C_FIBER)
        # 叶形刃：三段落。最宽点放在刃长的 1/3 处（不是根部），
        # 根部先收 3.4 cm 再张开 —— 从根就最宽的话，正面看是一把桨。
        prism(b, 0.918, 1.020, 0.034, 0.011, 0.046, 0.014, col)
        prism(b, 1.020, 1.120, 0.046, 0.014, 0.034, 0.010, col)
        prism(b, 1.120, 1.222, 0.022, 0.009, 0.003, 0.002, col)
        prism(b, 0.940, 1.198, 0.005, 0.006, 0.003, 0.002, edge)
        return

    # ---- 黑曜石矛：最细最长，带倒刺的细长刃 ----
    # 2026-12-11（剪影体检 P0#1 复核）：倒刺原来外伸到 ±0.088，把 q34 包围盒撑到 0.136 m，
    # 而刃只有 0.072 m、柄 0.038 m —— 缩到 24px 后刃和柄全消失（24px 存活 0.164）。
    # 倒刺收到 ±0.060、刃最宽加到 0.038、柄加粗到 hw 0.023：24px 存活升到 0.728，
    # 倒刺仍然是它独有的轮廓特征（铁矛是护环、石矛是绑绳）。
    tool_handle(b, -0.38, 0.92, 0.023, C_WOOD_D)
    prism(b, 0.902, 0.980, 0.028, 0.028, 0.022, 0.034, socket)
    boxc(b, 0.0, 0.920, 0.0, 0.060, 0.022, 0.060, C_FIBER_D)
    boxc(b, 0.0, 0.954, 0.0, 0.056, 0.018, 0.056, C_FIBER)
    # 细长刃：最宽 7.6 cm（铁矛 9.2 cm、石矛 13.2 cm），长度 0.36 m（铁矛 0.30 m）
    prism(b, 0.980, 1.100, 0.030, 0.010, 0.038, 0.011, col)
    prism(b, 1.100, 1.250, 0.038, 0.011, 0.025, 0.007, col)
    prism(b, 1.250, 1.340, 0.025, 0.007, 0.003, 0.002, col)
    prism(b, 1.000, 1.315, 0.004, 0.005, 0.002, 0.002, edge)
    # 倒刺：刃根两侧各一枚后掠的尖，是黑曜石矛的轮廓特征
    for sx in (-1, 1):
        hexa(b, [
            (sx * 0.030, 1.020, -0.008), (sx * 0.060, 0.958, -0.004),
            (sx * 0.060, 0.972, 0.004), (sx * 0.030, 1.062, 0.008),
            (sx * 0.030, 1.020, 0.008), (sx * 0.060, 0.958, 0.004),
            (sx * 0.060, 0.972, -0.004), (sx * 0.030, 1.062, -0.008),
        ], col)


# ================================================================ 容器
def build_backpack(b, big=False):
    if big:
        w, d, h = 0.52, 0.34, 0.66
    else:
        w, d, h = 0.40, 0.26, 0.48
    # 主袋
    boxc(b, 0.0, h * 0.5, 0.0, w, h, d, C_HIDE)
    # 前盖/上盖
    boxc(b, 0.0, h + 0.025, 0.015, w + 0.03, 0.07, d + 0.03, C_HIDE_D)
    boxc(b, 0.0, h - 0.065, d * 0.5 + 0.005, w * 0.86, 0.11, 0.035, C_HIDE_L)
    # 背带
    for sx in (-1, 1):
        boxc(b, sx * w * 0.28, h * 0.55, -d * 0.5 - 0.018, 0.055, h * 0.78, 0.028, C_WOOD_D)
    # 侧袋
    if big:
        for sx in (-1, 1):
            boxc(b, sx * (w * 0.5 + 0.055), h * 0.46, 0.0, 0.10, 0.30, d * 0.8, C_HIDE_D)
            boxc(b, sx * (w * 0.5 + 0.055), h * 0.62, 0.0, 0.11, 0.08, d * 0.84, C_HIDE_L)
        # 顶部卷铺盖
        boxc(b, 0.0, h + 0.105, 0.0, w + 0.10, 0.11, 0.16, C_FIBER)
        boxc(b, 0.0, h + 0.105, 0.0, w + 0.12, 0.04, 0.18, C_FIBER_D)
    else:
        # 前小袋 + 骨扣
        boxc(b, 0.0, h * 0.30, d * 0.5 + 0.035, w * 0.50, 0.16, 0.07, C_HIDE_L)
        boxc(b, 0.0, h * 0.62, d * 0.5 + 0.075, 0.035, 0.07, 0.025, C_STONE_L)
    # 顶部提手
    boxc(b, 0.0, h + 0.075, 0.0, 0.12, 0.035, 0.035, C_WOOD_D)


def build_waterskin(b):
    """皮水袋：八棱鼓腹 + 收颈 + 木塞 + 两道皮背带。

    旧版是三个方台叠成的「木箱 + 木塞」，方口方底在 45° 图标里读成箱子。
    改成 8 棱回转体：底小、腹最鼓、肩收、颈细；两条缝线压进胎体而不是
    横着贴两根深色方条；背带贴着腹面走，不再悬空 2 cm。
    """
    # 皮囊：底 → 鼓腹 → 肩 → 颈口
    ngon_frustum(b, 0.0, 0.0, 0.000, 0.070, 0.100, 0.150, C_HIDE_D, 8)
    ngon_frustum(b, 0.0, 0.0, 0.070, 0.205, 0.150, 0.190, C_HIDE, 8)
    ngon_frustum(b, 0.0, 0.0, 0.205, 0.300, 0.190, 0.135, C_HIDE, 8)
    ngon_frustum(b, 0.0, 0.0, 0.300, 0.355, 0.135, 0.082, C_HIDE_L, 8)
    # 颈口与木塞
    ngon_frustum(b, 0.0, 0.0, 0.355, 0.428, 0.055, 0.047, C_HIDE_L, 6)
    boxc(b, 0.0, 0.438, 0.0, 0.072, 0.026, 0.072, C_WOOD_D)
    # 两道缝线：与腹面同径的暗线，不是外贴方条
    ngon_frustum(b, 0.0, 0.0, 0.102, 0.114, 0.166, 0.166, C_FIBER_D, 8, 0.10)
    ngon_frustum(b, 0.0, 0.0, 0.264, 0.276, 0.158, 0.158, C_FIBER_D, 8, 0.10)
    # 背带：沿腹面斜挂，两端压在肩/底
    for sz in (-1, 1):
        beam(b, (-0.085, 0.060, sz * 0.168), (0.085, 0.315, sz * 0.140),
             0.024, C_FIBER_D)
        beam(b, (0.085, 0.315, sz * 0.140), (-0.040, 0.402, sz * 0.060),
             0.020, C_FIBER)


def build_pot(b):
    # 陶罐：10 边锥台，底座、鼓腹、收颈、口沿；方口会读成木箱，圆口才像陶器
    ngon_frustum(b, 0.0, 0.0, 0.00, 0.04, 0.105, 0.140, C_CLAY_D, 10)
    ngon_frustum(b, 0.0, 0.0, 0.04, 0.19, 0.140, 0.190, C_CLAY, 10)
    ngon_frustum(b, 0.0, 0.0, 0.19, 0.30, 0.190, 0.155, C_CLAY, 10)
    ngon_frustum(b, 0.0, 0.0, 0.30, 0.36, 0.155, 0.115, C_CLAY_L, 10)
    ngon_frustum(b, 0.0, 0.0, 0.36, 0.395, 0.115, 0.140, C_CLAY_D, 10)
    # 口沿下的一道深绳纹
    ngon_frustum(b, 0.0, 0.0, 0.312, 0.326, 0.132, 0.132, C_CLAY_D, 10, 0.02)
    # 双耳 / 绳纹
    for sx in (-1, 1):
        boxc(b, sx * 0.175, 0.25, 0.0, 0.045, 0.10, 0.05, C_CLAY_D)
    boxc(b, 0.0, 0.18, 0.0, 0.30, 0.012, 0.30, C_CLAY_L)


def build_rope(b):
    """盘绳：内外两圈八段盘绳 + 三根捆扎绳头。

    旧版是一圈 12 段方条围着一块 16 cm 的深色方芯，俯视像「木框里放了块砖」。
    现在：
      * 去掉方芯，中心留空，读成盘起来的绳圈；
      * 外圈 r=0.19、内圈 r=0.115，两圈错开半段，绳股颜色交替；
      * 每段上下错 6 mm，相邻段互相压住，像一圈圈盘起来的绳；
      * 三根短绳头横搭在圈上，交代「捆好的一盘」。
    """
    # 12 段外圈 + 8 段内圈：段长缩到 7~10 cm，绳股才盘得圆；
    # 半宽 1.3 cm（绳径 2.6 cm），比旧版 5.2 cm 的方条细一半。
    for ring, (r, hw, y, n) in enumerate(((0.190, 0.013, 0.022, 12),
                                          (0.115, 0.012, 0.048, 8))):
        for i in range(n):
            a0 = TAU * i / n + ring * 0.22
            a1 = TAU * (i + 1) / n + ring * 0.22
            yy = y + (0.005 if (i + ring) % 2 == 0 else -0.003)
            p0 = (math.cos(a0) * r, yy, math.sin(a0) * r)
            p1 = (math.cos(a1) * r, yy, math.sin(a1) * r)
            col = C_ROPE if (i + ring) % 2 == 0 else C_FIBER
            beam(b, p0, p1, hw, col, up=(0, 1, 0))
    # 两道细捆绳：横跨外圈，压住盘绳；旧版三根粗梁从圈外一直搭到圈心，
    # 俯视像三块木板，反而看不出是绳。
    for a in (0.55, 3.70):
        ca, sa = math.cos(a), math.sin(a)
        beam(b, (ca * 0.212, 0.040, sa * 0.212),
             (ca * 0.070, 0.038, sa * 0.070), 0.010, C_FIBER_D)


# ================================================================ 建筑
def _rnd(i, k):
    """确定性抖动（不引 random，保证每次重建网格一致）。返回 [0,1)。"""
    return (math.sin(i * 12.9898 + k * 78.233) * 43758.5453) % 1.0


def block(b, cx, cz, ang, hx, hz, y0, y1, col, top_k=0.76, lean=0.0,
          face_shade=(0.76, 0.92, 0.70, 1.00, 0.86, 1.16), twist=0.0):
    """绕 Y 转开的一块石头/炭块：底面 (hx,hz)，顶面收分 top_k、再扭 twist、
    并沿径向外倾 lean。

    围石和灰烬铺面都用它 —— 轴对齐的方块一圈摆开会读成「砌的砖」，
    转开 + 收分 + 顶面扭一个角度之后，棱线不再平行，才像捡来的石头。"""
    ca, sa = math.cos(ang), math.sin(ang)
    cb, sb = math.cos(ang + twist), math.sin(ang + twist)

    def P(u, v, y, c, s, off=0.0):
        return (cx + u * c - v * s - sa * off, y, cz + u * s + v * c + ca * off)
    hx1, hz1 = hx * top_k, hz * top_k
    hexa(b, [
        P(-hx, -hz, y0, ca, sa), P(hx, -hz, y0, ca, sa),
        P(hx, hz, y0, ca, sa), P(-hx, hz, y0, ca, sa),
        P(-hx1, -hz1, y1, cb, sb, lean), P(hx1, -hz1, y1, cb, sb, lean),
        P(hx1, hz1, y1, cb, sb, lean), P(-hx1, hz1, y1, cb, sb, lean),
    ], col, face_shade=face_shade)


def ngon_dish(b, cx, cz, r0, r1, y0, y1, col, n=10, shade=0.14):
    """n 边浅盘：侧面 + 顶盖。顶盖用 n/2 个四边形从 0 号点扇拼（不产生三角），
    灰烬床这类圆形铺面用它 —— 方片四角会从石缝里戳出来。"""
    lo = [b.v(cx + math.cos(TAU * i / n) * r0, y0, cz + math.sin(TAU * i / n) * r0)
          for i in range(n)]
    hi = [b.v(cx + math.cos(TAU * i / n) * r1, y1, cz + math.sin(TAU * i / n) * r1)
          for i in range(n)]
    for i in range(n):
        j = (i + 1) % n
        k = 0.84 + shade * abs(math.cos(TAU * (i + 0.5) / n))
        b.quad(lo[i], hi[i], hi[j], lo[j], sh(col, k))
    for k in range(0, n - 2, 2):
        b.quad(hi[0], hi[k + 1], hi[k + 2], hi[k + 3], sh(col, 1.08))


def cbox(b, x0, y0, z0, x1, y1, z1, col, cap_col, cap_axis="x",
         shades=(0.72, 1.00, 1.20, 0.86, 1.30, 0.64)):
    """六面体，但指定轴的两端面换成另一种颜色：原木烧焦的端面用它，
    不必再叠两块贴片。面序与 hexa 一致。"""
    v = [b.v(*p) for p in (
        (x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0),
        (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1))]
    faces = [(1, 2, 3, 0), (7, 6, 5, 4), (4, 5, 1, 0),
             (2, 6, 7, 3), (3, 7, 4, 0), (5, 6, 2, 1)]
    caps = (3, 4) if cap_axis == "x" else (2, 5)
    for fi, (f, k) in enumerate(zip(faces, shades)):
        c = sh(cap_col if fi in caps else col, k)
        b.quad(v[f[0]], v[f[1]], v[f[2]], v[f[3]], c)


def build_campfire(b):
    """篝火（2026-12-14 重做）。

    旧版是「8 块同尺寸方砖 + 3 根悬空交叉方木」：石头一样大、木头离地 0.1 m
    交叉成星形，俯视读成一圈砌好的砖。现在按「先像现实」重摆：

      * 灰烬床两层：底层黑灰、上层绕 Y 转 21° 的浅灰烬，边缘压进石缝，
        不再是一块能看见四个直角的黑板。
      * 围石 10 块：半径 0.60~0.69、宽窄/高矮/朝向全不同，顶面收分并沿
        径向外倾，其中两块埋进地里 —— 一圈石头读起来是「捡来的」。
      * 柴 4 根按井字叠放（下二沿 X、上二沿 Z），端面单独烧成炭黑；
        另有一根斜插进火心的半烧木 + 3 根引火细枝。
      * 余烬 12 粒，大小/颜色三档，不按环形对称排。

    外径仍 1.70、总高 0.25（campfire.gd 的火焰从 0.18 m 起、灯在 0.55 m，
    都还在火堆上方；BUILD_DEFS 的 1.1 m / 0.55 m 不受影响）。"""
    # ---- 灰烬床：十边形浅盘（外圈暗灰炭屑、内圈浅灰烬），不再有方片四角戳出石缝 ----
    ngon_dish(b, 0.0, 0.0, 0.420, 0.400, -0.004, 0.010, sh(C_STONE_D, 0.95))
    ngon_dish(b, 0.0, 0.0, 0.370, 0.350, 0.000, 0.015, sh(C_STONE, 0.92))
    # 中央炭床：压在原木底下，从柴缝里透出来
    block(b, 0.01, -0.01, 0.8, 0.245, 0.230, 0.010, 0.022, C_SOOT, 0.92, 0.0)

    # ---- 围石 10 块 + 2 块小石：扁、宽、强收分 + 顶面扭角，部分埋进地里 ----
    for i in range(10):
        a = TAU * i / 10.0 + 0.31 + (_rnd(i, 1) - 0.5) * 0.10
        r = 0.625 + _rnd(i, 2) * 0.060
        hx = 0.155 + _rnd(i, 3) * 0.050
        hz = 0.090 + _rnd(i, 4) * 0.030
        y0 = -0.028 if _rnd(i, 5) < 0.35 else -0.006
        y1 = 0.070 + _rnd(i, 6) * 0.100
        col = (C_STONE, C_STONE_D, C_STONE, C_STONE_W)[i % 4]
        block(b, math.cos(a) * r, math.sin(a) * r, a, hx, hz, y0, y1,
              sh(col, 0.94 + _rnd(i, 7) * 0.14), 0.56 + _rnd(i, 8) * 0.16,
              0.018 + _rnd(i, 9) * 0.024, twist=(_rnd(i, 10) - 0.5) * 0.44)
    # 两块小石卡在大石缝里，让石圈不至于像等分的护栏
    for i, a in enumerate((0.86, 3.95)):
        r = 0.625 + _rnd(i, 21) * 0.020
        block(b, math.cos(a) * r, math.sin(a) * r, a, 0.070, 0.058,
              -0.010, 0.055 + _rnd(i, 22) * 0.030, sh(C_STONE_D, 1.12),
              0.72, 0.0, twist=0.25)

    # ---- 柴堆：下二沿 X 并排，第三根沿 Z 压在上面 ----
    for i, (zc, yb) in enumerate(((-0.150, 0.024), (0.150, 0.020))):
        cbox(b, -0.330, yb, zc - 0.048, 0.330, yb + 0.078, zc + 0.048,
             sh(C_WOOD, 1.02 if i == 0 else 0.88), C_SOOT, "x",
             shades=(0.74, 1.00, 1.18, 0.90, 1.26, 0.90))
    cbox(b, -0.026, 0.094, -0.262, 0.070, 0.170, 0.262,
         sh(C_WOOD_D, 1.10), C_SOOT, "z",
         shades=(0.74, 1.00, 1.18, 0.90, 1.26, 0.96))
    # 斜插进火心的半烧木：另一根从石缝搭到柴堆顶，交代「有人刚拨过火」
    beam(b, (0.435, 0.040, 0.330), (0.010, 0.158, 0.020), 0.030, C_WOOD_D)
    # 引火细枝：从石缝斜插到柴堆下
    for i, a in enumerate((0.72, 2.42, 4.60)):
        beam(b, (math.cos(a) * 0.470, 0.030, math.sin(a) * 0.470),
             (math.cos(a + 0.55) * 0.105, 0.096, math.sin(a + 0.55) * 0.105),
             0.014, C_WOOD if i == 1 else C_FIBER_D)

    # ---- 余烬：10 粒，半径 0.16~0.50 散开，白天也能读出这是火塘 ----
    for i in range(10):
        a = TAU * i / 10.0 + 0.17 + (_rnd(i, 11) - 0.5) * 0.30
        r = 0.16 + _rnd(i, 12) * 0.34
        s = 0.030 + _rnd(i, 13) * 0.038
        y = 0.014 + _rnd(i, 14) * 0.010
        col = (C_FLAME_L, C_FLAME, sh(C_FLAME, 0.62))[i % 3]
        block(b, math.cos(a) * r, math.sin(a) * r, a * 1.9, s, s * 0.78,
              y - 0.006, y + 0.012, col, 0.82, 0.0,
              face_shade=(0.80, 1.00, 0.72, 1.06, 0.90, 1.24))


def build_shelter(b):
    """棚屋（2026-12-14 重做）。

    旧版在预览里读成「四根柱子撑一块桌板」：屋面只有约 4° 坡度、苫片像格子布、
    侧墙是两片悬空深色板、柱头与屋面之间有缝。现在按「先像现实」重立结构：

      * 双坡茅草顶：脊 2.04 / 檐 1.62（坡度 ≈14°，旧版 4°）。屋面由 4 道错缝
        苫片叠成，每道再横向切成 4 捆、逐捆抬高 1.2 cm、檐口多探 5 cm ——
        近看是「一捆捆草压着上一捆」，远看剪影先读出屋顶而不是桌面。
      * 4 根立柱落在石础上（不再是悬空的方棍插进地里），柱顶一圈圈梁，
        4 根角撑从柱身斜撑到圈梁，屋面有明确的受力路径。
      * 后墙与两侧墙改成竖板从地面砌到屋面下沿：每块板的顶边按坡线算，
        山墙三角自然被封住，不再有「从侧面看穿到对面」的缝。
      * 正面留 0.98 m 门洞：两根门柱 + 门楣 + 门侧短墙 + 檐口垂草，
        门里挂卷起的兽皮帘、门口铺地席 —— 一眼是能住人的棚。
      * 屋后堆一小垛柴火，交代「这里有人住」。

    占地 3.60×3.40、柱距 1.45（= building.gd 碰撞体）、地台 0.09 全部沿用旧版；
    总高 1.96 → 2.09（仍低于 BUILD_DEFS 的 2.1）。"""
    hw = 1.45                    # 柱距：building.gd 的碰撞体就按这个值
    postw = 0.15
    ridge_y, eave_y = 1.94, 1.56     # 脊 / 檐口顶面
    eave_z, roof_hx = 1.66, 1.80
    DZ, DROP = eave_z, ridge_y - eave_y
    post_top = 1.48

    def rofy(z):
        """屋面顶面高度：凹弧（指数 0.72），脊陡檐缓 —— 与房子屋面同一套曲线。"""
        return ridge_y - DROP * (min(1.0, abs(z) / DZ) ** 0.72)

    def wall_top(z):
        """墙板顶边：贴在屋面下沿（板顶埋进屋面 2~4 cm，接缝不透光）。"""
        return rofy(z) - 0.10

    def plank_col(i):
        """竖板色阶：同族木色小步抖动，不再三色等高交替成「糖果条纹」。"""
        return sh(C_WOOD, (1.04, 0.92, 1.10, 0.97)[i % 4])

    # ---- 石础 + 立柱 ----
    for sx in (-1, 1):
        for sz in (-1, 1):
            boxc(b, sx * hw, 0.05, sz * hw, 0.24, 0.10, 0.24, C_STONE_D)
            boxc(b, sx * hw, post_top * 0.5, sz * hw, postw, post_top, postw, C_WOOD)
            # 柱头：比柱身粗一圈的深色箍，柱子不再是一根等宽方棍
            boxc(b, sx * hw, post_top - 0.05, sz * hw, 0.175, 0.07, 0.175, C_WOOD_D)

    # ---- 圈梁（柱顶三面）+ 角撑（正面不封，留出 2.0 m 开口）----
    boxc(b, 0.0, 1.42, -hw, 2 * hw + postw, 0.10, 0.12, C_WOOD_D)
    for sx in (-1, 1):
        boxc(b, sx * hw, 1.42, 0.0, 0.12, 0.10, 2 * hw + postw, C_WOOD_D)
    for sx in (-1, 1):
        for sz in (-1, 1):
            beam(b, (sx * hw, 0.98, sz * (hw - 0.02)),
                 (sx * (hw - 0.52), 1.42, sz * (hw - 0.02)), 0.042, C_WOOD)
    # 脊檩：两坡在脊线下的受力件，棚内抬头能看到它托住屋面
    boxc(b, 0.0, 1.82, 0.0, 2.70, 0.09, 0.10, C_WOOD_D)

    # ---- 屋面：双坡三段折弧 + 厚檐口封板 ----
    # 沿用仓库里房子（build_quad_set.build_hut）验证过的屋面语言：
    #   ① 凹弧曲线（指数 0.72，脊陡檐缓）—— 两片直板远看就是倒扣的盒子；
    #   ② 每坡沿曲线切成 5 道草苫，每道向外错落 2.2 cm：错台端面自己成一条暗线；
    #   ③ 檐口一块 0.16 m 厚的封板，屋檐读作「一块板」而不是一张纸。
    # 与瓦顶的差别只在骨料（C_FIBER / C_ROPE 沿坡深浅交替）和脊上那根压草梁。
    courses = ((0.00, 0.24), (0.20, 0.46), (0.42, 0.68), (0.64, 0.88), (0.84, 1.00))
    course_cols = (C_FIBER, C_ROPE, sh(C_FIBER, 0.96), C_ROPE, sh(C_FIBER, 1.04))
    for sz in (-1, 1):
        for ci, (a, b_) in enumerate(courses):
            z0, z1 = sz * DZ * a, sz * DZ * b_
            drop = 0.022 * ci
            y0 = rofy(DZ * a) - drop
            y1 = rofy(DZ * b_) - drop
            if z0 < z1:
                za, ya, zb, yb = z0, y0, z1, y1
            else:
                za, ya, zb, yb = z1, y1, z0, y0
            bl = [(-roof_hx, ya - 0.075, za), (roof_hx, ya - 0.075, za),
                  (roof_hx, yb - 0.10, zb), (-roof_hx, yb - 0.10, zb)]
            tl = [(-roof_hx, ya, za), (roof_hx, ya, za),
                  (roof_hx, yb, zb), (-roof_hx, yb, zb)]
            hexa(b, bl + tl, course_cols[ci],
                 face_shade=(0.60, 1.00, 0.46, 1.20, 1.22, 0.56))
        # 山墙封檐板：沿坡线包住 5 道草苫的端头，檐口不再露出一排台阶端面
        for ci2, (a2, b2) in enumerate(courses):
            z0, z1 = sz * DZ * a2, sz * DZ * b2
            d2 = 0.022 * ci2
            y0 = rofy(DZ * a2) - d2
            y1 = rofy(DZ * b2) - d2
            if z0 < z1:
                za, ya, zb, yb = z0, y0, z1, y1
            else:
                za, ya, zb, yb = z1, y1, z0, y0
            for sx in (-1, 1):
                xa = min(sx * (roof_hx - 0.07), sx * (roof_hx + 0.004))
                xb = max(sx * (roof_hx - 0.07), sx * (roof_hx + 0.004))
                bl = [(xa, ya - 0.13, za), (xb, ya - 0.13, za),
                      (xb, yb - 0.13, zb), (xa, yb - 0.13, zb)]
                tl = [(xa, ya + 0.04, za), (xb, ya + 0.04, za),
                      (xb, yb + 0.04, zb), (xa, yb + 0.04, zb)]
                hexa(b, bl + tl, C_WOOD_D)
        # 檐口：竖直封边（不做随坡斜板 —— 曲线到檐口已接近水平，
        # 斜板会变成一片伸出去的「翅膀」），0.15 m 高，屋檐有厚度
        y_e = rofy(DZ) - 0.088
        boxc(b, 0.0, y_e - 0.055, sz * (DZ + 0.035), 2 * roof_hx, 0.15, 0.07,
             C_FIBER_D)
    # 椽头：从圈梁伸到檐外的一排小梁。没有它，出檐 0.35 m 的屋面
    # 从端头看就是一块悬空的「搁板」；有了椽头，出檐才有受力解释。
    for sz in (-1, 1):
        for x in (-1.26, -0.63, 0.0, 0.63, 1.26):
            beam(b, (x, rofy(1.44) - 0.205, sz * 1.44),
                 (x, rofy(DZ) - 0.225, sz * (DZ + 0.02)), 0.032, C_WOOD_D)
    # 屋脊压草：压脊梁 + 两端短草束（梁底埋进屋面，不悬空）
    boxc(b, 0.0, ridge_y + 0.005, 0.0, 2 * roof_hx, 0.10, 0.26, C_FIBER_D)
    for sx in (-1, 1):
        # 脊端压草束：与压脊梁同高，不外凸成「两只耳朵」
        boxc(b, sx * (roof_hx - 0.14), ridge_y - 0.015, 0.0, 0.28, 0.10, 0.24,
             C_ROPE)

    # ---- 后墙：竖板砌到地面 ----
    bx0, bx1 = -1.36, 1.36
    n = 8
    w = (bx1 - bx0) / n
    btop = wall_top(hw)
    for i in range(n):
        x0 = bx0 + i * w + 0.008
        x1 = bx0 + (i + 1) * w - 0.008
        boxc(b, (x0 + x1) * 0.5, btop * 0.5, -hw,
             x1 - x0, btop, 0.055, plank_col(i))
    # 后墙两块兽皮补丁：木板上挂皮子，色块分开、不像一整面墙纸
    for x in (-0.86, 0.42):
        boxc(b, x, 0.74, -hw - 0.045, 0.72, 0.60, 0.02, C_HIDE)
        boxc(b, x, 1.05, -hw - 0.05, 0.76, 0.035, 0.03, C_HIDE_D)
    # 后墙两道压条：把竖板切成三段，近看有「板 + 压条」的构造
    for y in (0.50, 1.00):
        boxc(b, 0.0, y, -hw - 0.035, 2.70, 0.055, 0.03, C_WOOD_D)

    # ---- 两侧墙：竖板，板顶随坡线（山墙三角由板高自然封住）----
    for sx in (-1, 1):
        sz0, sz1 = -1.38, 1.38
        m = 9
        w = (sz1 - sz0) / m
        for i in range(m):
            z0 = sz0 + i * w + 0.008
            z1 = sz0 + (i + 1) * w - 0.008
            zc = (z0 + z1) * 0.5
            top = wall_top(max(abs(z0), abs(z1)))
            boxc(b, sx * hw, top * 0.5, zc,
                 0.055, top, z1 - z0, plank_col(i + (0 if sx < 0 else 2)))
        for y in (0.50, 1.00):
            boxc(b, sx * (hw + 0.035), y, -0.02, 0.03, 0.055, 2.72, C_WOOD_D)

    # ---- 正立面：只留两根门侧短墙 + 檐下横梁，中间 2.0 m 开口 ----
    for sx in (-1, 1):
        for i in range(2):
            xa = sx * (1.02 + i * 0.19)
            xb = sx * (1.02 + i * 0.19 + 0.17)
            top = wall_top(hw) - 0.01
            boxc(b, (xa + xb) * 0.5, top * 0.5, hw,
                 0.17, top, 0.055, plank_col(i + 1))
    # 檐下横梁：正面开口的上沿，压住门侧短墙
    boxc(b, 0.0, 1.46, hw + 0.01, 2.74, 0.05, 0.07, C_WOOD_D)
    # 卷起的兽皮帘：挂在开口右侧，随时可以放下来挡风
    boxc(b, 1.02, 1.36, hw - 0.07, 0.34, 0.11, 0.09, C_HIDE)
    for dz in (-0.02, 0.02):
        boxc(b, 1.02, 1.36 + dz, hw - 0.07, 0.36, 0.02, 0.10, C_HIDE_D)

    # ---- 抬高地板：把「棚」和「凉亭」区分开 ----
    boxc(b, 0.0, 0.045, -0.06, 2.80, 0.09, 2.50, C_WOOD_D)
    for i, x in enumerate((-1.02, -0.34, 0.34, 1.02)):
        boxc(b, x, 0.100, -0.06, 0.64, 0.02, 2.46, sh(C_WOOD, (1.06, 0.94)[i % 2]))
    # 铺盖：棚里有一卷兽皮垫，读起来是「住人的地方」而不是空坪
    boxc(b, -0.62, 0.155, -0.92, 1.10, 0.09, 0.72, C_HIDE)
    boxc(b, -0.62, 0.215, -1.24, 1.06, 0.10, 0.22, C_HIDE_D)
    boxc(b, 0.72, 0.19, -0.62, 0.30, 0.20, 0.30, C_WOOD_D)
    # 门口地席
    boxc(b, 0.0, 0.018, eave_z - 0.14, 1.40, 0.03, 0.44, C_FIBER_D)

    # ---- 屋后柴垛：三根横柴 + 两根斜柴 ----
    for i, yy in enumerate((0.13, 0.13, 0.30)):
        beam(b, (-1.10, yy, -1.62), (-0.32, yy, -1.62), 0.055,
             C_WOOD if i % 2 else C_WOOD_D, up=(0, 0, 1))
    for i, x in enumerate((-1.02, -0.58)):
        beam(b, (x, 0.06, -1.58), (x - 0.06, 0.62, -1.46), 0.045, C_WOOD_D)

def strip_x(b, x0, x1, pts, t, col, lift=0.0):
    """沿 X 扫一条连续薄带（箱盖铁箍这种要拐过棱线的件）。

    剖面点按相邻两段的平均法线外推，拐点处内外两层共用同一批点，
    所以翻过拱顶时不会出现豁口 —— 若按每段各推一次，转角就会裂成锯齿。"""
    n = len(pts)
    seg = []
    for i in range(n - 1):
        dy = pts[i + 1][0] - pts[i][0]
        dz = pts[i + 1][1] - pts[i][1]
        L = math.hypot(dy, dz) or 1.0
        seg.append((dz / L, -dy / L))
    vn = []
    for i in range(n):
        if i == 0:
            v = seg[0]
        elif i == n - 1:
            v = seg[-1]
        else:
            ay, az = seg[i - 1][0] + seg[i][0], seg[i - 1][1] + seg[i][1]
            L = math.hypot(ay, az) or 1.0
            v = (ay / L, az / L)
        vn.append(v)
    base = [(pts[i][0] + vn[i][0] * lift, pts[i][1] + vn[i][1] * lift) for i in range(n)]
    top = [(base[i][0] + vn[i][0] * t, base[i][1] + vn[i][1] * t) for i in range(n)]
    for i in range(n - 1):
        a0, a1 = base[i], base[i + 1]
        c0, c1 = top[i], top[i + 1]
        hexa(b, [
            (x0, a0[0], a0[1]), (x1, a0[0], a0[1]), (x1, a1[0], a1[1]), (x0, a1[0], a1[1]),
            (x0, c0[0], c0[1]), (x1, c0[0], c0[1]), (x1, c1[0], c1[1]), (x0, c1[0], c1[1]),
        ], col)


def plate_x(b, x0, x1, y0, z0, y1, z1, t, col, lift=0.0):
    """沿 X 扫一段薄板：剖面从 (y0,z0) 到 (y1,z1)，厚度 t 沿外法线，
    可整体抬离底面 lift（铁箍压在本体上时靠它避开共面闪面）。"""
    dy, dz = y1 - y0, z1 - z0
    n = math.hypot(dy, dz) or 1.0
    ny, nz = dz / n, -dy / n
    y0, z0 = y0 + ny * lift, z0 + nz * lift
    y1, z1 = y1 + ny * lift, z1 + nz * lift
    hexa(b, [
        (x0, y0, z0), (x1, y0, z0), (x1, y1, z1), (x0, y1, z1),
        (x0, y0 + ny * t, z0 + nz * t), (x1, y0 + ny * t, z0 + nz * t),
        (x1, y1 + ny * t, z1 + nz * t), (x0, y1 + ny * t, z1 + nz * t),
    ], col)


def build_chest(b):
    """木箱（2026-12-14 重做）。

    旧版是「一个方箱 + 一块薄盖 + 三道贴片铁条」，盖子是一条平木板、
    铁条只贴在正面，从任何角度都没有「能锁上的箱子」的结构。现在：

      * 箱体 2 层横板（板缝上下错开）+ 四角立柱，箱底两条滑木离地；
      * 盖是三折拱（前坡 / 顶面 / 后坡），盖沿外扩压住箱口；
      * 两道铁箍从上盖翻过、沿盖坡落到箱体正面，另加 8 块角铁；
      * 正面锁扣 + 挂锁，两侧绳提手。
      * 占地与高度仍沿用碰撞盒（0.86×0.72×0.61@0.36）。"""
    hx, hz = 0.405, 0.295          # 箱体外皮
    y0, y1 = 0.055, 0.555          # 箱体上下沿
    # ---- 箱底两条滑木：让箱子离地，正面看得到底缝 ----
    for z in (-0.175, 0.175):
        boxc(b, 0.0, 0.024, z, 0.820, 0.048, 0.085, C_WOOD_D)
    # ---- 箱体：前后 2 层横板 + 左右各 2 块侧板（板缝错开半层）----
    rows = ((y0, 0.305), (0.305, y1))
    for i, (ya, yb_) in enumerate(rows):
        boxc(b, 0.0, (ya + yb_) * 0.5, hz - 0.018, 2 * hx - 0.02, yb_ - ya - 0.006,
             0.036, sh(C_WOOD, 1.04 if i == 0 else 0.92))
        boxc(b, 0.0, (ya + yb_) * 0.5, -hz + 0.018, 2 * hx - 0.02, yb_ - ya - 0.006,
             0.036, sh(C_WOOD, 0.90 if i == 0 else 1.02))
    for sx in (-1, 1):
        for i, (ya, yb_) in enumerate(((y0, 0.235), (0.235, 0.400), (0.400, y1))):
            boxc(b, sx * (hx - 0.018), (ya + yb_) * 0.5, 0.0, 0.036,
                 yb_ - ya - 0.006, 2 * hz - 0.02,
                 sh(C_WOOD, 0.96 if (i + (sx > 0)) % 2 else 1.06))
    # ---- 四角立柱：包住板端，箱角不再是一条缝 ----
    for sx in (-1, 1):
        for sz in (-1, 1):
            boxc(b, sx * (hx - 0.022), (y0 + y1) * 0.5, sz * (hz - 0.022),
                 0.052, y1 - y0 + 0.02, 0.052, C_WOOD_D)
    # ---- 盖沿：外扩压住箱口 ----
    boxc(b, 0.0, 0.578, 0.0, 0.868, 0.046, 0.634, C_WOOD_D)
    # ---- 三折拱盖：前坡 / 顶面 / 后坡（剖面沿 X 扫出，端面用四边形封）----
    lid = [(-0.317, 0.601), (-0.317, 0.648), (-0.132, 0.724),
           (0.132, 0.724), (0.317, 0.648), (0.317, 0.601)]
    xl, xr = -0.434, 0.434
    for i in range(len(lid) - 1):
        plate_x(b, xl, xr, lid[i][1], lid[i][0], lid[i + 1][1], lid[i + 1][0],
                0.012, sh(C_WOOD_L, 0.96 if i % 2 == 0 else 0.88))
    for xi, x in enumerate((xl, xr)):
        seq = lid if xi else list(reversed(lid))
        for k in (0, 3):
            p = [seq[k % 6], seq[(k + 1) % 6], seq[(k + 2) % 6], seq[(k + 3) % 6]]
            b.quad(*[b.v(x, q[1], q[0]) for q in p], sh(C_WOOD, 0.86))
    # ---- 两道铁箍：翻过盖顶、沿坡落到箱体正面 ----
    for x in (-0.195, 0.195):
        strip_x(b, x - 0.028, x + 0.028,
                [(lid[i][1], lid[i][0]) for i in range(len(lid))],
                0.010, C_IRON_D, lift=0.013)
        boxc(b, x, 0.335, hz + 0.004, 0.056, 0.44, 0.012, C_IRON_D)
        boxc(b, x, 0.335, hz + 0.010, 0.040, 0.030, 0.006, C_IRON)
        boxc(b, x, 0.335, -hz - 0.004, 0.056, 0.44, 0.012, C_IRON_D)
        boxc(b, x, 0.578, 0.0, 0.056, 0.040, 0.640, C_IRON_D)
    # ---- 角铁：四个上角 + 四个下角 ----
    for sx in (-1, 1):
        for sz in (-1, 1):
            boxc(b, sx * (hx - 0.010), 0.520, sz * (hz - 0.010), 0.070, 0.070, 0.022,
                 C_IRON_D)
            boxc(b, sx * (hx - 0.010), 0.095, sz * (hz - 0.010), 0.062, 0.062, 0.022,
                 C_IRON_D)
    # ---- 锁扣 + 挂锁：搭扣从盖沿翻下来，锁体挂在下面 ----
    boxc(b, 0.0, 0.545, hz + 0.014, 0.084, 0.150, 0.014, C_IRON_D)
    boxc(b, 0.0, 0.462, hz + 0.030, 0.054, 0.076, 0.040, C_IRON)
    boxc(b, 0.0, 0.508, hz + 0.030, 0.022, 0.032, 0.014, C_STEEL)
    # ---- 两侧绳提手：两根短绳座 + 一道绳环，都贴住箱侧 ----
    for sx in (-1, 1):
        boxc(b, sx * (hx + 0.007), 0.335, 0.0, 0.014, 0.024, 0.150, C_ROPE)
        for dz in (-0.075, 0.075):
            boxc(b, sx * (hx + 0.006), 0.335, dz, 0.020, 0.044, 0.028, C_FIBER_D)


def build_fence(b):
    """栅栏（2026-12-14 重做）。

    旧版是「两根方柱 + 三根横杆 + 一根斜撑」：柱子是直上直下的方棍，
    横杆直接穿过去、没有连接方式，近看是三道悬空的板。
    现在按「先像现实」补：

      * 立柱改成长方柱 + 削角柱头（上收 0.075），柱脚略粗，立得稳；
      * 三道横杆上下不等距（0.26 / 0.60 / 0.94），杆与柱的每个交点都缠
        两道草绳 —— 原木栅栏真正的连接方式就是绑，不是钉；
      * 另加两根短斜撑（前后各一）顶住中杆，整段不再是「一片纸」。
      * 仍沿 Z 向 2.0 m、总高 1.16，与 `building.gd` 的 0.16×1.15×1.9 对齐。"""
    # ---- 立柱：柱脚略粗、柱头削角 ----
    for z in (-0.9, 0.9):
        hexa(b, [
            (-0.072, 0.0, z - 0.072), (0.072, 0.0, z - 0.072),
            (0.060, 1.100, z - 0.060), (-0.060, 1.100, z - 0.060),
            (-0.072, 0.0, z + 0.072), (0.072, 0.0, z + 0.072),
            (0.060, 1.100, z + 0.060), (-0.060, 1.100, z + 0.060),
        ], C_WOOD)
        # 削角柱头：四角小锥台，雨水不会顺着方头积在顶面
        hexa(b, [
            (-0.062, 1.098, z - 0.062), (0.062, 1.098, z - 0.062),
            (0.030, 1.160, z - 0.030), (-0.030, 1.160, z - 0.030),
            (-0.062, 1.098, z + 0.062), (0.062, 1.098, z + 0.062),
            (0.030, 1.160, z + 0.030), (-0.030, 1.160, z + 0.030),
        ], C_WOOD_D)
    # ---- 三道横杆：不等距，中间那道压在最前 ----
    for i, (y, thick) in enumerate(((0.260, 0.082), (0.600, 0.090), (0.940, 0.082))):
        boxc(b, 0.0, y, 0.0, 0.072, thick, 2.0,
             sh(C_WOOD_L, 0.96 if i == 1 else 0.86))
    # ---- 绑绳：横杆与立柱的每个交点缠两道草绳 ----
    for z in (-0.9, 0.9):
        for y in (0.260, 0.600, 0.940):
            boxc(b, 0.0, y, z, 0.150, 0.026, 0.150, C_ROPE)
            boxc(b, 0.0, y + 0.030, z, 0.146, 0.014, 0.146, sh(C_FIBER, 0.94))
    # ---- 斜撑：前后各一根，从下柱身斜顶到中杆 ----
    for sx in (-1, 1):
        beam(b, (sx * 0.030, 0.180, -0.74), (sx * 0.030, 0.596, 0.74),
             0.030, C_WOOD_D)


def build_workbench(b):
    """工作台（2026-12-14 重做）。

    旧版是「一块厚桌面 + 四根方腿 + 两个横杆」，桌面上摆一只石凿，远看读成
    一张钉子凳。现在按「先像现实」补结构：

      * 台面 4 条板拼（板间留 5 mm 缝）+ 三边包边木 + 台面下的裙板，
        近看是木工台，不是一整块台板。
      * 四条腿向外八字张开（脚距 0.73 > 肩距 0.67），侧向 + 后向各一道横撑，
        受力读得出来，也更稳。
      * 台面后缘立一段矮靠板（两根立柱 + 一道挂杆）：挂木槌与凿子，
        台面上放石砧、木槌、几条刨花。
      * 台面顶 y=0.95、占地 0.91×0.91、总高 1.08 全部沿用 building.gd 的
        碰撞（台面 0.9×0.10×0.9@0.90、腿 0.78×0.85×0.78@0.425）。"""
    top = 0.95
    # ---- 台面：4 条板，板间 5 mm 缝；三边包边 ----
    for i, zc in enumerate((-0.339, -0.113, 0.113, 0.339)):
        boxc(b, 0.0, top - 0.030, zc, 0.880, 0.060, 0.218,
             sh(C_WOOD_L, 0.98 if i % 2 == 0 else 0.84))
    for sz in (-1, 1):
        boxc(b, 0.0, top - 0.045, sz * 0.442, 0.904, 0.090, 0.028, C_WOOD_D)
    for sx in (-1, 1):
        boxc(b, sx * 0.442, top - 0.045, 0.0, 0.028, 0.090, 0.866, C_WOOD_D)

    # ---- 裙板：台面下一圈，把四条腿连成一体 ----
    for sz in (-1, 1):
        boxc(b, 0.0, 0.838, sz * 0.400, 0.800, 0.070, 0.028,
             sh(C_WOOD_D, 0.92 if sz < 0 else 1.06))
    for sx in (-1, 1):
        boxc(b, sx * 0.400, 0.838, 0.0, 0.028, 0.070, 0.772, sh(C_WOOD_D, 0.96))

    # ---- 四条腿：外八字（脚距 0.73、肩距 0.67），上粗下细 ----
    for sx in (-1, 1):
        for sz in (-1, 1):
            fb = (sx * 0.365, sz * 0.365)
            ft = (sx * 0.335, sz * 0.335)
            hb, ht = 0.041, 0.047
            hexa(b, [
                (fb[0] - hb, 0.0, fb[1] - hb), (fb[0] + hb, 0.0, fb[1] - hb),
                (ft[0] + ht, 0.803, ft[1] - ht), (ft[0] - ht, 0.803, ft[1] - ht),
                (fb[0] - hb, 0.0, fb[1] + hb), (fb[0] + hb, 0.0, fb[1] + hb),
                (ft[0] + ht, 0.803, ft[1] + ht), (ft[0] - ht, 0.803, ft[1] + ht),
            ], sh(C_WOOD, 0.92 if sx * sz > 0 else 1.04))
    # 横撑：两侧各一道 + 后侧一道
    for sx in (-1, 1):
        boxc(b, sx * 0.352, 0.300, 0.0, 0.046, 0.062, 0.600, C_WOOD_D)
    boxc(b, 0.0, 0.300, -0.352, 0.600, 0.062, 0.046, sh(C_WOOD_D, 0.90))
    # 下层搁板：架在两道侧撑上，堆两块备料 —— 台下的空当不再一眼看穿
    boxc(b, 0.0, 0.340, 0.0, 0.660, 0.030, 0.640, sh(C_WOOD, 0.92))
    for i, (zz, w) in enumerate(((-0.10, 0.430), (-0.02, 0.360))):
        boxc(b, 0.02, 0.372 + i * 0.036, zz, w, 0.034, 0.190,
             sh(C_WOOD_L, 0.86 if i == 0 else 0.98))

    # 前裙板上的抽屉：一道浅色抽面 + 木拉手
    boxc(b, 0.0, 0.838, 0.417, 0.330, 0.062, 0.018, sh(C_WOOD_L, 0.90))
    boxc(b, 0.0, 0.838, 0.432, 0.096, 0.026, 0.020, C_WOOD_D)

    # ---- 后缘矮靠板：两立柱 + 挂杆 ----
    for sx in (-1, 1):
        boxc(b, sx * 0.285, 1.010, -0.415, 0.055, 0.120, 0.050, C_WOOD)
    boxc(b, 0.0, 1.058, -0.415, 0.620, 0.040, 0.040, sh(C_WOOD_L, 0.96))
    # 挂着的木楔刀：刃口薄、柄朝上，挂在杆上
    boxc(b, 0.115, 1.020, -0.415, 0.030, 0.090, 0.024, C_WOOD_D)
    boxc(b, 0.115, 0.952, -0.415, 0.062, 0.070, 0.016, sh(C_STONE_L, 0.92))
    # 挂着的凿子：柄 + 刃，斜插在杆缝里
    boxc(b, -0.150, 1.006, -0.415, 0.028, 0.130, 0.028, C_WOOD)
    boxc(b, -0.150, 0.930, -0.415, 0.040, 0.060, 0.020, C_IRON_D)

    # ---- 台面什物：石砧 + 木槌 + 刨花 ----
    boxc(b, -0.205, 0.972, 0.115, 0.230, 0.045, 0.170, C_STONE_D)
    boxc(b, -0.205, 0.996, 0.115, 0.190, 0.014, 0.135, sh(C_STONE, 0.94))
    boxc(b, 0.175, 0.968, 0.205, 0.250, 0.036, 0.046, C_WOOD)
    boxc(b, 0.292, 0.978, 0.205, 0.072, 0.072, 0.092, C_WOOD_D)
    boxc(b, 0.292, 1.010, 0.205, 0.052, 0.016, 0.070, sh(C_WOOD, 1.10))
    # 刨花：三条薄木片，斜向散在台面右前
    for i, (x, z, a) in enumerate(((0.02, 0.330, 0.35), (0.10, 0.300, -0.22),
                                   (-0.08, 0.352, 0.62))):
        boxc(b, x, 0.962, z, 0.170, 0.012, 0.030, sh(C_WOOD_L, 0.96 + 0.08 * i))


def _stone(b, cx, cy, cz, sx, sy, sz, col):
    """砌石用的硬边块：炉身每一块石头直接调它，尺寸各不相同。"""
    boxc(b, cx, cy, cz, sx, sy, sz, col)


def build_furnace(b):
    """石炉（2026-12-14 重做）。

    旧版是「一个石色大方块 + 一块更深的方块当炉口 + 一根细烟囱」：
    没有砌缝、没有拱、炉口只是贴了块黑板，远看是个带烟囱的电冰箱。
    现在按「先像现实」重砌：

      * 炉身三层砌石，每层 4~5 块不等宽的石块、逐层错缝，块间留 1.4 cm 黑缝
        （背后压一层暗芯，缝是黑的而不是透光）；四角逐层压角石；
      * 炉口做成退进去的方洞 + 两侧门柱 + 五块叠涩起拱的拱石，上压一道门楣；
      * 烟囱分两段收分，顶上四块垫石托一块烟帽板，帽下留出烟口；
      * 基座四周散石不规则，其中两块埋进地里。
      * 占地 1.56 见方（= building.gd 碰撞）、总高 2.55 不变；散石伸出到 2.02。"""
    # ---- 基座 + 散石 ----
    boxc(b, 0.0, 0.130, 0.0, 1.600, 0.260, 1.600, C_STONE_D)
    boxc(b, 0.0, 0.245, 0.0, 1.640, 0.040, 1.640, sh(C_STONE, 0.86))
    rubble = ((-0.780, 0.470, 0.34, 0.26), (-0.760, -0.440, 0.30, 0.22),
              (0.780, 0.430, 0.32, 0.24), (0.760, -0.460, 0.28, 0.20),
              (-0.460, 0.620, 0.30, 0.20), (0.500, 0.610, 0.26, 0.18),
              (0.020, -0.620, 0.34, 0.22), (-0.160, 0.630, 0.24, 0.18))
    for i, (x, z, w, h) in enumerate(rubble):
        col = (C_STONE, C_STONE_W, C_STONE_D)[i % 3]
        block(b, x, z, 0.36 * i + 0.2, w * 0.5, w * 0.42, -0.030,
              h + 0.02, sh(col, 0.94 + _rnd(i, 31) * 0.14),
              0.74 + _rnd(i, 32) * 0.12, 0.014, twist=(_rnd(i, 33) - 0.5) * 0.5)

    # ---- 炉身：三层砌石，逐层错缝，块缝压出黑线 ----
    courses = ((0.260, 0.660, 1.300, 4), (0.660, 1.060, 1.256, 5),
               (1.060, 1.440, 1.200, 4))
    for ci, (ya, yb, w, n) in enumerate(courses):
        hw = w * 0.5
        # 暗芯：石块之间的缝看到的是这层，不是透光
        boxc(b, 0.0, (ya + yb) * 0.5, 0.0, w - 0.030, yb - ya, w - 0.030, C_SOOT)
        gap = 0.014
        bw = (w - gap * (n - 1)) / n
        # 后 / 右 / 左三面：整面铺石块
        for f in (1, 2, 3):
            for i in range(n):
                u = -hw + bw * (i + 0.5) + gap * i
                col = sh((C_STONE, C_STONE_D, C_STONE_L, C_STONE,
                          C_STONE_D, C_STONE, C_STONE_W)[(i * 3 + ci + f) % 7],
                         0.92 + _rnd(ci * 40 + f * 7 + i, 41) * 0.16)
                if f == 1:
                    _stone(b, u, (ya + yb) * 0.5, -hw + 0.020, bw, yb - ya - 0.008,
                           0.090, col)
                elif f == 2:
                    _stone(b, hw - 0.020, (ya + yb) * 0.5, u, 0.090, yb - ya - 0.008,
                           bw, col)
                else:
                    _stone(b, -hw + 0.020, (ya + yb) * 0.5, u, 0.090, yb - ya - 0.008,
                           bw, col)
        # 正面：只在炉口两侧各砌一块窄石（炉口、门柱、拱石另行摆放）
        for sx in (-1, 1):
            _stone(b, sx * (hw - 0.085), (ya + yb) * 0.5, hw - 0.020, 0.150,
                   yb - ya - 0.008, 0.090,
                   sh(C_STONE_W if ci % 2 else C_STONE, 0.96 + 0.06 * ci))
        # 角石：四角逐层压一块，比墙面凸出 1 cm
        for sx in (-1, 1):
            for sz in (-1, 1):
                _stone(b, sx * (hw - 0.045), (ya + yb) * 0.5, sz * (hw - 0.045),
                       0.130, yb - ya + 0.010, 0.130,
                       sh(C_STONE_W, 0.96 + 0.08 * ((ci + sx + sz) % 3)))

    # ---- 炉口：退进去的洞 + 两侧门柱 + 五块叠涩拱石 ----
    boxc(b, 0.0, 0.680, 0.520, 0.700, 0.760, 0.150, C_SOOT)
    boxc(b, 0.0, 0.300, 0.505, 0.760, 0.170, 0.070, C_COAL)
    for sx in (-1, 1):
        boxc(b, sx * 0.415, 0.700, 0.640, 0.150, 0.840, 0.110, C_STONE)
        boxc(b, sx * 0.415, 1.080, 0.640, 0.170, 0.070, 0.120, sh(C_STONE, 1.08))
    # 拱石：五块依次抬高，中间一块压顶
    for x, y, w, h in ((0.0, 1.150, 0.240, 0.130), (-0.230, 1.110, 0.230, 0.130),
                       (0.230, 1.110, 0.230, 0.130), (-0.430, 1.055, 0.180, 0.130),
                       (0.430, 1.055, 0.180, 0.130)):
        _stone(b, x, y, 0.635, w, h, 0.100, sh(C_STONE, 1.04))
    # 门楣：压在拱石上，横向一整块
    _stone(b, 0.0, 1.268, 0.630, 1.020, 0.090, 0.110, sh(C_STONE, 1.06))
    # 门楣上方补一层砌石，填到第三层顶（否则门楣以上会露出暗芯变黑洞）
    for i, x in enumerate((-0.375, -0.125, 0.125, 0.375)):
        _stone(b, x, 1.376, 0.615, 0.240, 0.120, 0.095,
               sh(C_STONE_D if i % 2 else C_STONE, 0.96 + 0.04 * i))
    # 炉口上方的烟熏黑带：炉膛反上来的烟，是「用过的炉」
    boxc(b, 0.0, 1.372, 0.668, 0.450, 0.110, 0.012, sh(C_SOOT, 1.7))

    # ---- 肩部收分 + 烟囱两段 + 垫石 + 烟帽 ----
    hexa(b, [
        (-0.600, 1.440, -0.600), (0.600, 1.440, -0.600),
        (0.530, 1.620, -0.530), (-0.530, 1.620, -0.530),
        (-0.600, 1.440, 0.600), (0.600, 1.440, 0.600),
        (0.530, 1.620, 0.530), (-0.530, 1.620, 0.530),
    ], C_STONE_D)
    for i, (ya, yb, w) in enumerate(((1.620, 1.920, 0.500), (1.920, 2.170, 0.450))):
        boxc(b, 0.0, (ya + yb) * 0.5, 0.0, w, yb - ya, w,
             sh(C_STONE, 0.90 if i == 0 else 0.98))
        for sx in (-1, 1):
            for sz in (-1, 1):
                boxc(b, sx * (w * 0.5 - 0.030), (ya + yb) * 0.5, sz * (w * 0.5 - 0.030),
                     0.085, yb - ya - 0.010, 0.085, sh(C_STONE_D, 1.10))
    # 垫石四块：把烟帽托起，帽下留出排烟口
    for sx in (-1, 1):
        for sz in (-1, 1):
            boxc(b, sx * 0.175, 2.196, sz * 0.175, 0.090, 0.052, 0.090, C_STONE_W)
    boxc(b, 0.0, 2.258, 0.0, 0.240, 0.036, 0.240, C_SOOT)
    # 烟帽：外挑的方板 + 顶面一圈浅色
    hexa(b, [
        (-0.415, 2.222, -0.415), (0.415, 2.222, -0.415),
        (0.330, 2.330, -0.330), (-0.330, 2.330, -0.330),
        (-0.415, 2.222, 0.415), (0.415, 2.222, 0.415),
        (0.330, 2.330, 0.330), (-0.330, 2.330, 0.330),
    ], C_STONE_D)
    boxc(b, 0.0, 2.360, 0.0, 0.520, 0.200, 0.520, sh(C_STONE_D, 1.06))
    boxc(b, 0.0, 2.515, 0.0, 0.470, 0.070, 0.470, sh(C_STONE, 0.94))


# ================================================================ 构建与导出
MODELS = {
    "stone_axe": ("craft_stone_axe", build_axe, False),
    "iron_axe": ("craft_iron_axe", build_axe, True),
    "stone_pickaxe": ("craft_stone_pickaxe", build_pick, False),
    "iron_pickaxe": ("craft_iron_pickaxe", build_pick, True),
    "obsidian_pickaxe": ("craft_obsidian_pickaxe",
                         lambda b: build_pick(b, False, True), None),
    "torch": ("craft_torch", build_torch, None),
    "spear": ("craft_spear", build_spear, False),
    "iron_spear": ("craft_iron_spear", build_spear, True),
    "obsidian_spear": ("craft_obsidian_spear",
                       lambda b: build_spear(b, False, True), None),
    "backpack": ("craft_backpack", build_backpack, False),
    "big_backpack": ("craft_big_backpack", build_backpack, True),
    "waterskin": ("craft_waterskin", build_waterskin, None),
    "clay_pot": ("craft_clay_pot", build_pot, None),
    "rope": ("craft_rope", build_rope, None),
    "campfire": ("craft_campfire", build_campfire, None),
    "shelter": ("craft_shelter", build_shelter, None),
    "chest": ("craft_chest", build_chest, None),
    "fence": ("craft_fence", build_fence, None),
    "workbench": ("craft_workbench", build_workbench, None),
    "furnace": ("craft_furnace", build_furnace, None),
}


def reset_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def bounds(objs):
    mn = [1e9, 1e9, 1e9]
    mx = [-1e9, -1e9, -1e9]
    for o in objs:
        for v in o.data.vertices:
            w = o.matrix_world @ v.co
            for i in range(3):
                mn[i] = min(mn[i], w[i])
                mx[i] = max(mx[i], w[i])
    return mn, mx


def build_icon_flame(b):
    """只给图标用的火焰：GLB 不导出它，世界里仍由 campfire.gd 运行时点火。
    2026-11-24：火塘直径 1.36 m，原来火焰只到 0.53 m，缩到 32 px 时
    整张图只剩一圈石头。这里把主焰抬到 0.82 m，让「火」在腰带里也读得出。"""
    # 主焰：宽底座、偏心的上段，避免读成一只对称的交通锥
    ngon_frustum(b, -0.01, 0.0, 0.10, 0.42, 0.165, 0.095, C_FLAME, 6)
    ngon_frustum(b, 0.03, 0.01, 0.40, 0.82, 0.095, 0.006, C_FLAME, 6)
    # 侧焰：从主焰右后方伸出一截，剪影更像火苗
    ngon_frustum(b, 0.105, 0.03, 0.12, 0.52, 0.080, 0.008, C_FLAME, 6)
    # 内焰：亮黄，压在主焰中心
    ngon_frustum(b, 0.0, 0.0, 0.14, 0.46, 0.078, 0.012, C_FLAME_L, 6)
    ngon_frustum(b, 0.070, 0.02, 0.16, 0.38, 0.046, 0.006, C_FLAME_L, 6)


def icon_render(objs, path, res=256, yaw=34.0, pitch=18.0):
    """透明底 256×256 图标：正交相机 + 双灯，不铺地面。"""
    for o in list(bpy.data.objects):
        if o.name.startswith(("IconCam", "IconSun", "IconFill")):
            bpy.data.objects.remove(o, do_unlink=True)
    mn, mx = bounds(objs)
    ctr = [(mn[i] + mx[i]) * 0.5 for i in range(3)]
    size = max(mx[i] - mn[i] for i in range(3)) or 1.0
    cam = bpy.data.objects.new("IconCam", bpy.data.cameras.new("IconCam"))
    bpy.context.scene.collection.objects.link(cam)
    bpy.context.scene.camera = cam
    cam.data.type = "ORTHO"
    cam.data.ortho_scale = size * 1.08
    el = math.radians(pitch)
    ang = math.radians(yaw)
    d = size * 4.0
    cam.location = (ctr[0] + d * math.cos(el) * math.sin(ang),
                    ctr[1] - d * math.cos(el) * math.cos(ang),
                    ctr[2] + d * math.sin(el))
    cam.rotation_euler = (Vector(ctr) - cam.location).to_track_quat("-Z", "Y").to_euler()

    sd = bpy.data.lights.new("IconSun", type="SUN")
    sd.energy = 3.2
    sd.angle = math.radians(4)
    so = bpy.data.objects.new("IconSun", sd)
    bpy.context.scene.collection.objects.link(so)
    so.rotation_euler = (math.radians(54), 0, math.radians(38))
    fd = bpy.data.lights.new("IconFill", type="SUN")
    fd.energy = 1.0
    fd.angle = math.radians(50)
    fo = bpy.data.objects.new("IconFill", fd)
    bpy.context.scene.collection.objects.link(fo)
    fo.rotation_euler = (math.radians(-52), 0, math.radians(-135))

    w = bpy.data.worlds.new("IconW")
    bpy.context.scene.world = w
    w.use_nodes = True
    bg = w.node_tree.nodes["Background"]
    bg.inputs[0].default_value = (0.42, 0.47, 0.52, 1)
    bg.inputs[1].default_value = 0.55
    sc = bpy.context.scene
    sc.render.film_transparent = True
    sc.render.resolution_x = res
    sc.render.resolution_y = res
    sc.render.resolution_percentage = 100
    sc.render.image_settings.file_format = "PNG"
    sc.render.image_settings.color_mode = "RGBA"
    for eng in ("BLENDER_EEVEE_NEXT", "BLENDER_EEVEE", "CYCLES"):
        try:
            sc.render.engine = eng
            break
        except Exception:
            continue
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)


def preview_render(objs, path, res=(780, 780)):
    Q.preview(path, objs, res=res, yaw=34, pitch=16, dist=2.6, lens=55)


def run_one(key):
    if key not in MODELS:
        print("[skip] unknown", key)
        return None
    stem, fn, flag = MODELS[key]
    reset_scene()
    b = Q.QB()
    if flag is None:
        fn(b)
    else:
        fn(b, flag)
    ob = Q.build(stem, b)
    # 火把的火焰单独一件导出：Godot 只给 TorchFlame 自发光材质。
    extra = None
    if key == "torch":
        fb = Q.QB()
        build_torch_flame(fb)
        extra = Q.build("TorchFlame", fb)
    export_objs = [ob] if extra is None else [ob, extra]
    glb = os.path.join(OUTDIR, stem + ".glb")
    ok = Q.export_glb(glb, export_objs)
    size = os.path.getsize(glb) if os.path.exists(glb) else 0
    print(f"[export] {key:14s} -> {glb} ok={ok} bytes={size} quads={len(b.q)}")
    if DO_ICONS:
        ic_objs = list(export_objs)
        flame = None
        long_tool = key in ("spear", "iron_spear", "obsidian_spear")
        if long_tool:
            # 方图里的长矛太细：只在图标里把矛身斜摆，GLB 仍是竖直握持
            ob.rotation_euler = (0.0, math.radians(34), 0.0)
        if key == "campfire":
            fb = Q.QB()
            build_icon_flame(fb)
            flame = Q.build("CampfireFlame", fb)
            ic_objs.append(flame)
        icon_render(ic_objs, os.path.join(ICONDIR, key + ".png"),
                    pitch={"shelter": 24.0, "campfire": 26.0,
                           "fence": 14.0, "workbench": 20.0}.get(key, 18.0))
        if flame is not None:
            bpy.data.objects.remove(flame, do_unlink=True)
        if long_tool:
            ob.rotation_euler = (0.0, 0.0, 0.0)
    if DO_PREVIEW:
        for o in list(bpy.data.objects):
            if o.name.startswith(("IconCam", "IconSun", "IconFill")):
                bpy.data.objects.remove(o, do_unlink=True)
        preview_render([ob], os.path.join(PREVDIR, key + ".png"))
    return ob


def main():
    keys = ONLY if ONLY else list(MODELS.keys())
    for k in keys:
        run_one(k)
    print("[done] models=", len(keys), "out=", OUTDIR)


# 只有被 Blender 直接执行时才跑生成；item_icons.py 会 import 本模块复用
# 同一套色板 / 相机 / 布光，import 时不能触发一轮导出。
if __name__ == "__main__":
    main()




