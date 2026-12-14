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
    # 第二轮：柄正面 3 道细木纹（3 quad / 6 tri）。贴在柄面 +0.6 mm，
    # 不改包围盒；让所有工具的手柄近看不是一根纯色方棍。
    for i, gx in enumerate((-0.007, 0.0, 0.007)):
        gy0 = y0 + 0.075 + i * 0.010
        gy1 = gy0 + 0.085 + (i % 2) * 0.020
        b.quad(b.v(gx - 0.0017, gy0, hw + 0.0006),
               b.v(gx + 0.0017, gy0, hw + 0.0006),
               b.v(gx + 0.0017, gy1, hw + 0.0006),
               b.v(gx - 0.0017, gy1, hw + 0.0006), sh(col, 0.78))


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
    # 第二轮：前盖 4 针缝线 + 2 片补丁（贴面 quad，不改包围盒）
    fz = d * 0.5 + 0.024
    for i in range(4):
        sx = -w * 0.27 + i * (w * 0.18)
        b.quad(b.v(sx - 0.008, h - 0.105, fz), b.v(sx + 0.008, h - 0.105, fz),
               b.v(sx + 0.008, h - 0.083, fz), b.v(sx - 0.008, h - 0.083, fz),
               C_FIBER)
    for (px, py, pw, ph, k) in ((-w * 0.20, h * 0.48, 0.055, 0.045, 0.92),
                                 (w * 0.22, h * 0.40, 0.042, 0.036, 0.84)):
        b.quad(b.v(px - pw, py - ph, d * 0.5 + 0.0015),
               b.v(px + pw, py - ph, d * 0.5 + 0.0015),
               b.v(px + pw * 0.86, py + ph, d * 0.5 + 0.0015),
               b.v(px - pw * 0.86, py + ph, d * 0.5 + 0.0015),
               sh(C_HIDE_L, k))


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
    # 第二轮：正面 3 针缝线 + 一枚骨扣（都在原有轮廓内）
    for i in range(3):
        yy = 0.115 + i * 0.050
        zz = (0.190, 0.181, 0.168)[i]
        b.quad(b.v(-0.045, yy, zz), b.v(0.045, yy, zz),
               b.v(0.045, yy + 0.007, zz), b.v(-0.045, yy + 0.007, zz),
               C_FIBER_D)
    boxc(b, 0.058, 0.300, -0.150, 0.034, 0.042, 0.022, C_BONE)


def build_pot(b):
    # 陶罐：10 边锥台，底座、鼓腹、收颈、口沿；方口会读成木箱，圆口才像陶器
    ngon_frustum(b, 0.0, 0.0, 0.00, 0.04, 0.105, 0.140, C_CLAY_D, 10)
    ngon_frustum(b, 0.0, 0.0, 0.04, 0.19, 0.140, 0.190, C_CLAY, 10)
    ngon_frustum(b, 0.0, 0.0, 0.19, 0.30, 0.190, 0.155, C_CLAY, 10)
    ngon_frustum(b, 0.0, 0.0, 0.30, 0.36, 0.155, 0.115, C_CLAY_L, 10)
    ngon_frustum(b, 0.0, 0.0, 0.36, 0.395, 0.115, 0.140, C_CLAY_D, 10)
    # 口沿下的一道深绳纹
    ngon_frustum(b, 0.0, 0.0, 0.312, 0.326, 0.132, 0.132, C_CLAY_D, 10, 0.02)
    # 2026-12-14 第二轮：双耳改成低位小泥鋬（内缘埋进胎体，外缘到 ±0.198），
    # 既保留 0.40 m 总宽，又不在 45° 下读成悬空木块。
    for sx in (-1, 1):
        boxc(b, sx * 0.172, 0.228, 0.0, 0.052, 0.075, 0.048, C_CLAY_D)
    # 2026-12-14 第二轮：原 y=0.18 的 0.30 见方浅色板在 45° 下四角穿出胎体，
    # 读成一块横插进罐子的木片；删除，保留口沿下的深绳纹即可。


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
    # 第二轮：内孔两缕翘起的绳头（1 quad/缕），给盘绳一个「活的」细节
    for (a, rr, k) in ((1.20, 0.060, 0.92), (4.35, 0.052, 0.82)):
        ca, sa = math.cos(a), math.sin(a)
        b.quad(b.v(ca * rr - sa * 0.008, 0.070, sa * rr + ca * 0.008),
               b.v(ca * rr + sa * 0.008, 0.070, sa * rr - ca * 0.008),
               b.v(ca * (rr + 0.040) + sa * 0.003, 0.052, sa * (rr + 0.040) - ca * 0.003),
               b.v(ca * (rr + 0.040) - sa * 0.003, 0.052, sa * (rr + 0.040) + ca * 0.003),
               sh(C_FIBER, k))


# ================================================================ 建筑
def build_campfire(b):
    # 灰烬床：先铺一层黑灰，再把围石压上去；没有这层，空火塘只是一圈石头
    boxc(b, 0.0, 0.035, 0.0, 0.92, 0.05, 0.92, C_SOOT)
    # 8 块围石：用带缺口的八块方块即可
    for i in range(8):
        a = TAU * i / 8.0
        x, z = math.cos(a) * 0.68, math.sin(a) * 0.68
        boxc(b, x, 0.10, z, 0.34, 0.20, 0.26, C_STONE_W if i % 2 else C_STONE)
        boxc(b, x, 0.20, z, 0.22, 0.06, 0.18, C_STONE_L)
    # 三根交叉木
    for i in range(3):
        a = TAU * i / 3.0 + 0.35
        beam(b, (math.cos(a) * 0.32, 0.10, math.sin(a) * 0.32),
             (math.cos(a + 2.6) * 0.32, 0.24, math.sin(a + 2.6) * 0.32),
             0.045, C_WOOD_D if i % 2 else C_WOOD)
    # 余烬：几粒暖色小方块，白天也能看出这是火塘而不是石堆
    for i in range(6):
        a = TAU * i / 6.0 + 0.2
        x, z = math.cos(a) * 0.25, math.sin(a) * 0.25
        boxc(b, x, 0.072, z, 0.07, 0.025, 0.05, C_FLAME if i % 2 else C_FLAME_L)
    # 中央炭床
    boxc(b, 0.0, 0.06, 0.0, 0.38, 0.06, 0.38, C_SOOT)


def build_shelter(b):
    hw = 1.45
    # 四根立柱 + 柱头
    for sx in (-1, 1):
        for sz in (-1, 1):
            boxc(b, sx * hw, 0.9, sz * hw, 0.14, 1.8, 0.14, C_WOOD)
            boxc(b, sx * hw, 1.76, sz * hw, 0.18, 0.06, 0.18, C_WOOD_D)
    # 前低后高的整块斜顶：不是几块悬空板，而是一块有厚度的屋面
    roof_pts = [(-hw - 0.35, 1.78, -hw - 0.25), (hw + 0.35, 1.78, -hw - 0.25),
                (hw + 0.35, 1.54, hw + 0.25), (-hw - 0.35, 1.54, hw + 0.25)]
    # 上表面整体抬高 0.12，形成屋面厚度；改用中棕木色，阴影里不会死黑
    top = [(p[0], p[1] + 0.12, p[2]) for p in roof_pts]
    hexa(b, roof_pts + top, C_WOOD, face_shade=(0.70, 1.00, 1.22, 0.82, 1.18, 0.62))
    # 三根顺坡屋梁（沿 X 方向），让屋面读成木构而不是一块板
    for i, z in enumerate((-hw + 0.15, 0.0, hw - 0.15)):
        y = 1.78 - (z + hw + 0.25) / (2 * hw + 0.50) * 0.24 + 0.16
        beam(b, (-hw - 0.30, y, z), (hw + 0.30, y, z), 0.045,
             C_WOOD_L if i == 1 else C_WOOD)
    # 顺坡细木条：把一大块平屋面切成可读的树枝/木板顶，近看不再像桌面
    for i, x in enumerate((-1.10, -0.66, -0.22, 0.22, 0.66, 1.10)):
        beam(b, (x, 1.92, -hw - 0.22), (x, 1.68, hw + 0.22), 0.026,
             C_WOOD_L if i % 2 else C_WOOD)
    # 茅草/干草苫片：铺满屋面上半，木梁只在檐口露头。
    # 只有木格子时，整座建筑会读成“桌子/棚架”；有苫片才有“能住人”的顶。
    for i, z in enumerate((-1.48, -1.11, -0.74, -0.37, 0.0, 0.37, 0.74, 1.11, 1.48)):
        y = 1.78 - (z + hw + 0.25) / (2 * hw + 0.50) * 0.24 + 0.155
        color = C_FIBER if i % 2 == 0 else C_ROPE
        if i in (0, 8):
            color = C_FIBER_D
        boxc(b, 0.0, y, z, 2.64, 0.030, 0.34, color)
    # 后墙：三块兽皮/木板拼接（2026-12-09 改半高，见下）
    for i, x in enumerate((-0.92, 0.0, 0.92)):
        boxc(b, x, 0.48, -hw - 0.04, 0.84, 0.78, 0.055, C_HIDE)
        boxc(b, x, 0.89, -hw - 0.05, 0.88, 0.06, 0.07, C_WOOD_D)
    # 两侧围挡（2026-11-24 补围合）：原来只在 z≈0.18 挂一块 1.55 m 宽的皮，
    # 侧看能直接穿到对面，整座读成「四柱撑一块顶」的棚架。
    # 现在从后沿一直围到门框前，只留正面开口；两片之间压一道木压条。
    for sx in (-1, 1):
        for cz, dz in ((-0.92, 1.06), (0.16, 1.10)):
            boxc(b, sx * (hw + 0.055), 0.45, cz, 0.05, 0.82, dz, C_HIDE_D)
        boxc(b, sx * (hw + 0.085), 0.88, -0.38, 0.035, 0.06, 2.20, C_WOOD)
        boxc(b, sx * (hw + 0.085), 0.42, -0.38, 0.035, 0.05, 2.20, C_WOOD_D)
        # 门口两侧的短挡片：正面看进去有「墙」，而不是两根光柱
        boxc(b, sx * (hw - 0.28), 0.42, hw + 0.02, 0.52, 0.76, 0.05, C_HIDE)
    # 抬高地板：脚下一整块木板，把「棚」和「凉亭」区分开
    boxc(b, 0.0, 0.045, -0.10, 2.86, 0.09, 2.70, C_WOOD_D)
    for i, x in enumerate((-1.02, -0.34, 0.34, 1.02)):
        boxc(b, x, 0.095, -0.10, 0.62, 0.02, 2.66, C_WOOD if i % 2 else C_WOOD_L)
    # 两侧斜撑
    for sz in (-1, 1):
        beam(b, (-hw, 0.35, sz * (hw + 0.06)), (-hw - 0.32, 1.70, sz * (hw + 0.06)),
             0.05, C_WOOD_D)
        beam(b, (hw, 0.35, sz * (hw + 0.06)), (hw + 0.32, 1.70, sz * (hw + 0.06)),
             0.05, C_WOOD_D)
    # 门口地席
    boxc(b, 0.0, 0.015, 0.15, 2.4, 0.03, 2.2, C_FIBER_D)
    # 屋面压脊：两根短木压住顶沿
    for z in (-hw - 0.20, hw + 0.20):
        boxc(b, 0.0, 1.93, z, 2.9, 0.06, 0.10, C_WOOD_D)
    # 开口前檐：一根横梁，让“门”有上沿，而不是三根悬空柱
    boxc(b, 0.0, 1.50, hw + 0.22, 2.92, 0.08, 0.10, C_WOOD_D)
    # 檐口垂草：从上往下挂一排长短不一的干草，打断“桌面”轮廓
    for i, x in enumerate((-1.22, -0.86, -0.50, -0.14, 0.22, 0.58, 0.94, 1.30)):
        h = 0.10 + (i % 3) * 0.035
        boxc(b, x, 1.49 - h * 0.5, hw + 0.20, 0.13, h, 0.035,
             C_ROPE if i % 2 else C_FIBER)

def build_chest(b):
    boxc(b, 0.0, 0.30, 0.0, 0.82, 0.60, 0.55, C_WOOD)
    boxc(b, 0.0, 0.62, 0.0, 0.88, 0.10, 0.61, C_WOOD_D)
    # 三道铁箍
    for x in (-0.28, 0.0, 0.28):
        boxc(b, x, 0.30, 0.285, 0.045, 0.60, 0.012, C_IRON_D)
        boxc(b, x, 0.63, 0.31, 0.050, 0.08, 0.012, C_IRON)
    # 锁扣 + 提手
    boxc(b, 0.0, 0.48, 0.30, 0.10, 0.14, 0.05, C_IRON_D)
    boxc(b, 0.0, 0.48, 0.33, 0.06, 0.06, 0.02, C_STEEL)
    boxc(b, 0.0, 0.73, 0.0, 0.14, 0.035, 0.035, C_WOOD_D)


def build_fence(b):
    # 2 m 长，沿 Z 向；两根立柱 + 三根横杆
    for z in (-0.9, 0.9):
        boxc(b, 0.0, 0.58, z, 0.14, 1.16, 0.14, C_WOOD)
        boxc(b, 0.0, 1.12, z, 0.17, 0.06, 0.17, C_WOOD_D)
    for y in (0.32, 0.68, 1.02):
        boxc(b, 0.0, y, 0.0, 0.08, 0.10, 2.0, C_WOOD_D if y != 0.68 else C_WOOD)
    # 斜撑：一根短木
    beam(b, (0.0, 0.10, -0.7), (0.0, 0.55, 0.7), 0.035, C_WOOD_D)


def build_workbench(b):
    # 0.9 × 0.9 台面，0.95 高；四条腿 + 横撑
    boxc(b, 0.0, 0.90, 0.0, 0.92, 0.10, 0.92, C_WOOD)
    for sx in (-1, 1):
        for sz in (-1, 1):
            boxc(b, sx * 0.37, 0.43, sz * 0.37, 0.12, 0.84, 0.12, C_WOOD_D)
    for z in (-0.37, 0.37):
        boxc(b, 0.0, 0.28, z, 0.72, 0.07, 0.07, C_WOOD_D)
    for x in (-0.37, 0.37):
        boxc(b, x, 0.28, 0.0, 0.07, 0.07, 0.72, C_WOOD_D)
    # 台面工具：石凿 + 石料 + 木槌
    boxc(b, 0.16, 0.975, 0.10, 0.30, 0.05, 0.07, C_STONE, )
    boxc(b, 0.30, 0.975, 0.10, 0.10, 0.07, 0.07, C_WOOD_D)
    boxc(b, -0.20, 0.985, -0.14, 0.13, 0.10, 0.13, C_STONE_D)
    boxc(b, -0.20, 1.045, -0.14, 0.08, 0.06, 0.08, C_STONE_L)
    # 台沿：前侧一条深色挡木
    boxc(b, 0.0, 0.955, 0.44, 0.86, 0.06, 0.04, C_WOOD_D)


def build_furnace(b):
    # 基座 + 散石
    boxc(b, 0.0, 0.14, 0.0, 1.60, 0.28, 1.60, C_STONE_D)
    for sx in (-1, 1):
        for sz in (-1, 1):
            boxc(b, sx * 0.86, 0.08, sz * 0.62, 0.30, 0.16, 0.24,
                 C_STONE_W if (sx * sz) > 0 else C_STONE)
    # 炉身 + 四角壁柱
    boxc(b, 0.0, 1.02, 0.0, 1.18, 1.50, 1.18, C_STONE)
    for sx in (-1, 1):
        for sz in (-1, 1):
            boxc(b, sx * 0.585, 0.98, sz * 0.585, 0.22, 1.36, 0.22, C_STONE_W)
    # 两道石缝
    for y in (0.62, 1.30):
        boxc(b, 0.0, y, 0.0, 1.30, 0.07, 1.30, C_STONE_D)
    # 肩/烟囱/顶盖
    boxc(b, 0.0, 1.88, 0.0, 1.34, 0.22, 1.34, C_STONE_W)
    boxc(b, 0.0, 2.20, 0.0, 0.46, 0.55, 0.46, C_STONE)
    boxc(b, 0.0, 2.50, 0.0, 0.58, 0.10, 0.58, C_STONE_D)
    # 炉口 + 门柱 + 灰坑
    boxc(b, 0.0, 0.84, 0.60, 0.62, 0.60, 0.10, C_SOOT)
    boxc(b, 0.0, 1.18, 0.61, 0.82, 0.10, 0.12, C_STONE_W)
    for sx in (-1, 1):
        boxc(b, sx * 0.38, 0.86, 0.61, 0.10, 0.62, 0.10, C_STONE_W)
    boxc(b, 0.0, 0.33, 0.61, 0.46, 0.16, 0.10, C_SOOT)
    # 正面三块浅色门楣石，强调“炉口”
    for x in (-0.22, 0.0, 0.22):
        boxc(b, x, 1.09, 0.665, 0.18, 0.07, 0.035, C_STONE_L)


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




