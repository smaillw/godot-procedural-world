# -*- coding: utf-8 -*-
"""2026-11-25 工具模型重做：斧/镐/矛/火把。

用户的原话是「物品本身建模部分错误，比如长矛形状不对，斧子朝向不对」。
根因不是配色也不是相机，是剪影全靠方块叠出来：

  * 斧头 = 一块等厚方板 + 一个小方块，读成锤子，而且刃口方向不明确；
  * 镐头 = 一根方棒 + 两端各粘一只白方块（0.026×0.078×0.042），读成「两头带把手的轭」；
  * 矛头 = 0.25 m 长、最宽 5.8 cm 的薄片，挂在 1.4 m 的柄上，32 px 只剩一个灰点。

这一版换成三个「截面沿一个方向收薄」的图元：blade（外张的刃片）、
prism（方截面柱，做矛头/矛座）、arc_bar（两头收尖的弯条，做镐头）。
三个图元都按 hexa 的 8 点约定构造：pts0..3 = 正面(z-)，pts4..7 = 背面(z+)。
"""
import io

P = r"D:\游戏\建模\craft-procedural\scripts\craft_models.py"
s = io.open(P, encoding="utf-8").read()


def cut(start, end, new):
    global s
    i = s.index(start)
    j = s.index(end, i)
    print("  cut %d..%d -> %d bytes" % (i, j, len(new)))
    s = s[:i] + new + s[j:]


HELPERS = '''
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


'''

AXE = '''def build_axe(b, iron=False):
    """2026-11-25 重做：原来斧头是一块等厚方板 + 一个小方块，斧刃朝 +X 但整块
    一样厚，32 px 下读成锤子。现在斧眼包住柄、刃从斧眼外张到刃口（厚 6 cm → 4 mm），
    斧背另挂配重，刃口压一条亮边 —— 剪影一眼是斧，且刃明确朝 +X。"""
    tool_handle(b, -0.30, 0.38, 0.021, C_WOOD_D if iron else C_WOOD)
    eye = C_IRON_D if iron else C_STONE_D
    # 斧眼：上下略出柄一圈，斧头才像套在柄上
    boxc(b, 0.0, 0.342, 0.0, 0.072, 0.118, 0.060, eye)
    if iron:
        boxc(b, 0.0, 0.342, 0.0, 0.078, 0.026, 0.064, C_IRON)
        blade(b, 0.028, 0.112, 0.300, 0.392, 0.286, 0.410, 0.030, 0.020, C_IRON)
        blade(b, 0.108, 0.184, 0.286, 0.410, 0.262, 0.438, 0.020, 0.005, C_IRON)
        blade(b, 0.178, 0.194, 0.262, 0.438, 0.258, 0.444, 0.006, 0.002, C_STEEL)
        # 斧背配重
        boxc(b, -0.060, 0.342, 0.0, 0.052, 0.104, 0.050, C_IRON_D)
        boxc(b, -0.060, 0.342, 0.0, 0.036, 0.070, 0.056, C_IRON_L)
        boxc(b, 0.0, 0.276, 0.0, 0.062, 0.026, 0.054, C_IRON_D)
    else:
        # 燧石刃：边缘略斜，像绑上去的一片打制石，不是对称的板
        blade(b, 0.026, 0.104, 0.302, 0.388, 0.290, 0.404, 0.031, 0.021, C_STONE)
        blade(b, 0.100, 0.172, 0.290, 0.404, 0.266, 0.430, 0.021, 0.006, C_STONE)
        blade(b, 0.166, 0.181, 0.266, 0.430, 0.261, 0.437, 0.007, 0.002, C_STONE_L)
        boxc(b, -0.058, 0.342, 0.0, 0.048, 0.100, 0.052, C_STONE_D)
        # 绑绳：刃根压在柄上，两道纤维箍
        boxc(b, 0.0, 0.272, 0.0, 0.080, 0.030, 0.066, C_FIBER)
        boxc(b, 0.0, 0.398, 0.0, 0.070, 0.022, 0.058, C_FIBER)
'''

PICK = '''def build_pick(b, iron=False, obsidian=False):
    """2026-11-25 重做：原来镐头是一根方棒 + 两端各粘一只白方块，读成
    「两头带把手的轭」。现在整条头是一根连续收尖的弧（arc_bar），
    中心粗、两端收到 2 mm 尖；前侧再压一条更细的亮弧当开刃。"""
    tool_handle(b, -0.30, 0.37, 0.020, C_WOOD if not (iron or obsidian) else C_WOOD_D)
    if obsidian:
        pts = [(-0.288, 0.232), (-0.184, 0.310), (0.0, 0.354), (0.184, 0.310), (0.288, 0.232)]
        hs = [0.004, 0.016, 0.028, 0.016, 0.004]
        ts = [0.004, 0.012, 0.019, 0.012, 0.004]
        col, ridge = C_OBSIDIAN, C_GLASS_EDGE
    elif iron:
        pts = [(-0.262, 0.244), (-0.170, 0.314), (0.0, 0.356), (0.170, 0.314), (0.262, 0.244)]
        hs = [0.005, 0.019, 0.030, 0.019, 0.005]
        ts = [0.005, 0.014, 0.022, 0.014, 0.005]
        col, ridge = C_IRON, C_STEEL
    else:
        pts = [(-0.258, 0.238), (-0.168, 0.306), (0.0, 0.350), (0.168, 0.306), (0.258, 0.238)]
        hs = [0.008, 0.024, 0.038, 0.024, 0.008]
        ts = [0.008, 0.017, 0.026, 0.017, 0.008]
        col, ridge = C_STONE, C_STONE_L
    arc_bar(b, pts, hs, ts, col)
    # 亮脊：贴前侧铺一条更细的弧，只在受光面出现
    arc_bar(b, pts, [max(0.002, h * 0.42) for h in hs], [0.004] * len(pts),
            ridge, zc=-0.026)
    socket = C_OBSIDIAN_D if obsidian else (C_IRON_D if iron else C_STONE_D)
    boxc(b, 0.0, 0.336, 0.0, 0.076, 0.086, 0.066, socket)
    boxc(b, 0.0, 0.286, 0.0, 0.062, 0.024, 0.058, C_FIBER_D)
    boxc(b, 0.0, 0.386, 0.0, 0.062, 0.024, 0.058, C_FIBER_D)
'''

SPEAR = '''def build_spear(b, iron=False, obsidian=False):
    """2026-11-25 重做：原来柄 1.4 m、矛头只有 0.25 m 且最宽 5.8 cm，
    长杆把方图占满，矛头缩到 32 px 只剩一个灰点，整支读成一根棍。
    现在柄 1.2 m，矛头 0.30 m 的叶形刃（最宽 11.6 cm），三段落收尖，
    中线压一条亮脊 —— 长杆 + 宽刃才是矛。"""
    dark = iron or obsidian
    tool_handle(b, -0.35, 0.86, 0.019, C_WOOD_D if dark else C_WOOD)
    if obsidian:
        col, edge, socket = C_OBSIDIAN, C_GLASS_EDGE, C_OBSIDIAN_D
    elif iron:
        col, edge, socket = C_IRON, C_STEEL, C_IRON_D
    else:
        col, edge, socket = C_STONE, C_STONE_L, C_STONE_D
    # 矛座：柄顶过渡到刃根
    prism(b, 0.842, 0.918, 0.031, 0.031, 0.024, 0.040, socket)
    boxc(b, 0.0, 0.858, 0.0, 0.064, 0.022, 0.064, C_FIBER_D)
    boxc(b, 0.0, 0.892, 0.0, 0.060, 0.020, 0.060, C_FIBER)
    # 叶形刃：三段落，中段最宽
    prism(b, 0.918, 1.014, 0.012, 0.034, 0.017, 0.058, col)
    prism(b, 1.014, 1.132, 0.017, 0.058, 0.012, 0.042, col)
    prism(b, 1.132, 1.212, 0.010, 0.030, 0.002, 0.003, col)
    # 亮脊：刃中线一条更薄的条，正对镜头时读成开刃
    prism(b, 0.940, 1.186, 0.008, 0.005, 0.003, 0.003, edge)
'''

TORCH = '''def build_torch(b):
    """火把本体（柄 + 缠布头 + 绑绳）。火焰单独一件，见 build_torch_flame。
    2026-11-25：头部从一块方木改成八边缠布头，根部再收一道，读成「能烧的一头」。"""
    tool_handle(b, -0.28, 0.30, 0.019, C_WOOD)
    ngon_frustum(b, 0.0, 0.0, 0.150, 0.255, 0.036, 0.050, C_FIBER, 8)
    ngon_frustum(b, 0.0, 0.0, 0.255, 0.310, 0.050, 0.040, C_FIBER_D, 8)
    boxc(b, 0.0, 0.170, 0.0, 0.082, 0.024, 0.082, C_FIBER_D)
    boxc(b, 0.0, 0.232, 0.0, 0.090, 0.020, 0.090, C_ROPE)
'''

FLAME = '''def build_torch_flame(b):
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
'''

# 1) 图元插在 wedge_x 之后、build_axe 之前
i = s.index("def build_axe(b, iron=False):")
s = s[:i] + HELPERS.lstrip("\n") + s[i:]
print("  insert helpers at", i)
# 2) 斧
cut("def build_axe(b, iron=False):", "def build_pick(", AXE + "\n\n")
# 3) 镐
cut("def build_pick(", "def build_torch(", PICK + "\n\n")
# 4) 矛（先于火把，注意切到「容器」段落）
cut("def build_spear(", "# ================================================================ 容器",
    SPEAR + "\n\n")
# 5) 火把
cut("def build_torch(b):", "def build_torch_flame(", TORCH + "\n\n")
# 6) 火焰
cut("def build_torch_flame(", "def build_spear(", FLAME + "\n\n")

io.open(P, "w", encoding="utf-8", newline="\n").write(s)
print("craft_models.py ->", len(s), "bytes")
