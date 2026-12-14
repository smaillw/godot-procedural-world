"""材料 / 食物图标产线（2026-11-24 并线）。

背景：工程里长期有两套图标——assets/icons/craft/*.png 是 Blender 三渲二，
item_icon.gd 是 48 px 程序绘制。两套的透视、描边、明度都不一样，背包页和
制作页放在一起就打架。本脚本把**剩下的材料/食物**也拉进 craft_models.py
那一套相机与布光，从此图标只有一条产线：

    同一个 QB 四边形建模 → 同一个 icon_render（正交 / yaw 34 / pitch 18 / 双灯）
    → 同一个 icon_finish.py 后处理（统一留白 + 描边）

产物：
    assets/items/item_<id>.glb      （可选，--glb；图标与实物同源）
    assets/icons/craft/<id>.png     （256×256 透明底，和工具图标同目录同口径）

运行：
    blender --background --factory-startup --python item_icons.py -- --all
    blender ... -- --only wood,flint --glb
"""
import math
import os
import random
import sys

import bpy

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import craft_models as CM  # noqa: E402  同目录，复用色板/图元/图标相机

Q = CM.Q
boxc, box, beam, hexa = CM.boxc, CM.box, CM.beam, CM.hexa
frustum, ngon_frustum = CM.frustum, CM.ngon_frustum
sh = CM.sh
TAU = CM.TAU

ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
ONLY = [x.strip() for x in CM.arg("--only", "").split(",") if x.strip()]
DO_GLB = "--glb" in ARGS
ITEMDIR = CM.arg("--itemdir", r"D:\游戏\建模\godot\assets\items")
os.makedirs(ITEMDIR, exist_ok=True)


# ---------------------------------------------------------------- 材料
def build_wood(b):
    """两段原木：断面年轮是「木头」在 32 px 下唯一读得出的特征。"""
    for i, (x, y, z, ln) in enumerate(((-0.06, 0.075, 0.02, 0.44),
                                       (0.07, 0.205, -0.03, 0.36))):
        r = 0.075 if i == 0 else 0.062
        beam(b, (x - ln * 0.5, y, z), (x + ln * 0.5, y, z), r,
             CM.C_WOOD if i == 0 else CM.C_WOOD_D)
        for sx in (-1, 1):
            boxc(b, x + sx * ln * 0.5, y, z, 0.014, r * 1.85, r * 1.85, CM.C_WOOD_L)
            boxc(b, x + sx * (ln * 0.5 + 0.008), y, z, 0.006, r * 0.9, r * 0.9,
                 CM.C_WOOD_D)
    # 树皮裂纹：两道深色窄条，避免读成两根光棍
    boxc(b, -0.06, 0.148, 0.02, 0.40, 0.012, 0.020, CM.C_WOOD_D)
    boxc(b, 0.07, 0.262, -0.03, 0.32, 0.010, 0.018, CM.C_WOOD_D)
    # 第二轮：一小片苔藓（2 quad）+ 一道新裂口
    for rot in (0.0, math.pi * 0.5):
        dx, dz = math.cos(rot), math.sin(rot)
        b.quad(b.v(0.055 - dx * 0.040, 0.155, 0.04 - dz * 0.040),
               b.v(0.055 - dz * 0.018, 0.159, 0.04 + dx * 0.018),
               b.v(0.055 + dx * 0.040, 0.155, 0.04 + dz * 0.040),
               b.v(0.055 + dz * 0.018, 0.159, 0.04 - dx * 0.018),
               CM.C_LEAF if rot == 0.0 else CM.C_MUSH_D)
    boxc(b, -0.11, 0.076, 0.065, 0.14, 0.010, 0.012, CM.C_WOOD_D)


def _crescent(b, cy, Ro, d, A, n, zt, col, ang=0.0):
    """月牙形薄片：外弧半径 Ro（圆心 (0, cy)），内弧圆心上移 d，两端在 ±A 处收成尖；
    沿 z 挤出 ±zt。ang 把整片绕 (0, cy) 在 x-y 平面内转一个角度。

    月牙 = 外圆盘减去一个上移的内圆盘，所以外弧是「厚背」、内弧是「薄刃」，
    剪影天生带一个明显内凹的弯钩 —— 这是燧石片和别的圆石头最不一样的地方。
    """
    Ri = math.sqrt((Ro * math.sin(A)) ** 2 + (d + Ro * math.cos(A)) ** 2)
    B = math.atan2(Ro * math.sin(A), d + Ro * math.cos(A)) * 0.97
    ca, sa = math.cos(ang), math.sin(ang)

    def rot(x, y):
        dx, dy = x, y - cy
        return (dx * ca - dy * sa, cy + dx * sa + dy * ca)

    outer, inner = [], []
    for i in range(n + 1):
        t = i / n
        a = -A + 2.0 * A * t
        bb = -B + 2.0 * B * t
        outer.append(rot(Ro * math.sin(a), cy - Ro * math.cos(a)))
        inner.append(rot(Ri * math.sin(bb), cy + d - Ri * math.cos(bb)))
    for i in range(n):
        o0, o1, i0, i1 = outer[i], outer[i + 1], inner[i], inner[i + 1]
        hexa(b, [
            (o0[0], o0[1], -zt), (o1[0], o1[1], -zt),
            (i1[0], i1[1], -zt), (i0[0], i0[1], -zt),
            (o0[0], o0[1], zt), (o1[0], o1[1], zt),
            (i1[0], i1[1], zt), (i0[0], i0[1], zt),
        ], col)


def build_flint(b):
    """燧石：月牙形打制石片（2026-12-11 剪影体检 P1）。

    原来是一块斜立的厚板 + 一条亮边 + 一个小方块：front 视图实心度 0.948 / 占框 0.726 /
    折线 7 —— 轮廓几乎等于凸包，32 px 下和黏土、矿石分不开。
    改成月牙形石片：外弧厚背、内弧薄刃，剪影是一个明显内凹的弯月。
    """
    # 月牙做窄做弯：内弧圆心上移量从 0.12 加大到 0.15，内凹更深，
    # 原来 Ro 0.17 的宽月牙在 q34 下读成一只碗。
    _crescent(b, 0.15, 0.150, 0.15, 1.52, 6, 0.050, CM.C_STONE)
    # 刃口亮边：内弧一侧再叠一条更窄的浅色月牙。
    # 参数保证它整体落在本体之内（只在 z 上多露 2 mm 避免共面，不改剪影）。
    _crescent(b, 0.15, 0.122, 0.12, 1.10, 6, 0.052, CM.C_STONE_L)


def build_fiber(b):
    """纤维束：一把干草，中间一道绳箍。"""
    for i in range(7):
        a = -0.34 + i * 0.11
        x = math.sin(a) * 0.055
        beam(b, (x, 0.02, math.cos(a) * 0.03),
             (x + math.sin(a) * 0.10, 0.34, math.cos(a) * 0.05),
             0.014, CM.C_FIBER if i % 2 else CM.C_ROPE)
    boxc(b, 0.0, 0.13, 0.0, 0.13, 0.035, 0.10, CM.C_FIBER_D)
    boxc(b, 0.0, 0.145, 0.0, 0.135, 0.010, 0.105, CM.C_ROPE)


def build_clay(b):
    """黏土：切下来的一块湿泥 —— 矮泥板上立着半边高泥块（2026-12-11 剪影体检 P1）。

    原来是三层叠起来的八边形锥台：正面看就是一个圆顶，实心度 0.945 / 占框 0.725，
    和铁矿石（IoU 0.908）在 32 px 下几乎分不开。
    改成 L 形：正面是「矮板 + 左半边高块」，内角是一道明显的内凹；高块比底板窄，
    侧视也变成台阶而不是整块矩形（试过纯楔形，q34 视图仍然是凸的，被判成团块）。
    """
    # 底层泥饼：一团压扁的湿泥，轮廓是圆的（原来是一块 0.33×0.06 的方板，读成木板）
    b.lump((0.000, 0.024, 0.000), 0.190, random.Random(21), res=2, squash=0.30,
           amp=0.20, col_top=CM.C_CLAY_D, col_bot=CM.C_CLAY_D)
    # 左半边立着的一团高泥：正面看左边高、右边矮，中间一道明显内凹 → L 形
    b.lump((-0.085, 0.072, 0.000), 0.115, random.Random(22), res=2, squash=1.50,
           amp=0.18, col_top=CM.C_CLAY, col_bot=CM.C_CLAY)
    # 右端一小团刚抹上去的湿泥：压在泥饼上，不占 L 的内角
    b.lump((0.118, 0.046, 0.030), 0.062, random.Random(23), res=1, squash=0.80,
           amp=0.20, col_top=CM.C_CLAY_L, col_bot=CM.C_CLAY)
    # 泥饼上压一道手指刮痕（落在泥饼轮廓之内，不改剪影）
    boxc(b, 0.020, 0.078, -0.040, 0.150, 0.008, 0.014, CM.C_CLAY_D)
    # 第二轮：两个拇指压坑（1 quad/个）
    for (dx, dz, s) in ((-0.030, 0.100, 0.030), (0.135, -0.040, 0.022)):
        b.quad(b.v(dx - s, 0.083, dz - s * 0.6), b.v(dx + s, 0.083, dz - s * 0.6),
               b.v(dx + s * 0.7, 0.089, dz + s * 0.6),
               b.v(dx - s * 0.7, 0.089, dz + s * 0.6), CM.C_CLAY_D)


def build_hide(b):
    """兽皮：摊开的整张皮。2026-11-24 重做——原来是一块方板，
    32 px 下和木板/木箱分不开。改成中间宽、四角伸出腿片的兽形轮廓，
    再压一道浅色脊背毛，剪影一眼是「皮」而不是「板」。"""
    hexa(b, [
        (-0.20, 0.02, -0.13), (0.18, 0.03, -0.16),
        (0.22, 0.05, 0.15), (-0.17, 0.04, 0.18),
        (-0.20, 0.085, -0.13), (0.18, 0.095, -0.16),
        (0.22, 0.115, 0.15), (-0.17, 0.105, 0.18),
    ], CM.C_HIDE)
    # 四条腿片：打破矩形轮廓
    for sx in (-1, 1):
        for sz in (-1, 1):
            boxc(b, sx * 0.24, 0.055, sz * 0.20, 0.13, 0.055, 0.10, CM.C_HIDE_D)
    # 脊背毛：中间一条浅色，两侧压深边
    boxc(b, 0.0, 0.115, 0.0, 0.16, 0.025, 0.30, CM.C_HIDE_L)
    boxc(b, -0.14, 0.10, 0.0, 0.05, 0.02, 0.28, CM.C_HIDE_D)
    boxc(b, 0.15, 0.10, 0.0, 0.05, 0.02, 0.28, CM.C_HIDE_D)
    # 第二轮：三簇翘起的鬃毛（1 quad/簇），只加边缘层次
    for (fx, fz, s) in ((-0.19, 0.05, 0.035), (0.18, -0.04, 0.030),
                        (0.02, 0.16, 0.026)):
        b.quad(b.v(fx - s, 0.108, fz - s * 0.5),
               b.v(fx + s, 0.104, fz - s * 0.5),
               b.v(fx + s * 0.4, 0.120, fz + s * 0.4),
               b.v(fx - s * 0.4, 0.116, fz + s * 0.4), CM.C_HIDE_L)


def build_snow(b):
    """雪块：压实的雪，顶面亮、侧面冷灰。

    2026-12-09（剪影体检 P0#6）：原来是一个 0.34×0.18×0.30 的方盒 + 两块 3cm 小凸起，
    占框 0.952、折线 8、实心度 0.975 —— 四视图都是带小缺口的实心矩形，读成砖头/铁锭。
    现在改成**三团堆叠的雪**（lump 立方体球 + 噪声起伏）：
      * 底下一大团压实雪（半径 0.15，压扁 0.62），轮廓是圆的而不是方的；
      * 上面叠一团小雪球（半径 0.085）并偏到一侧 —— 堆雪的特征；
      * 一侧挖出**勺痕**（少一瓣的扇面盖），打破左右对称。
    总高 0.25（原来 0.18），占框从 0.95 降到 0.7 以下，四视图不再都是矩形。
    """
    import random as _r
    b.lump((0.0, 0.085, 0.0), 0.150, _r.Random(31), res=3, squash=0.62,
           amp=0.22, col_top=CM.C_SNOW, col_bot=CM.C_SNOW_D)
    # 上面叠的一团小雪球：偏到左后侧，堆雪的特征。
    # **必须压在底座顶面之内**（底座顶 ≈ 0.085 + 0.150×0.62 = 0.178，小雪球底 0.200-0.070 = 0.130），
    # 第一版把中心放在 0.200、半径 0.088×0.80，两团之间留了缝，剪影断成上下两块。
    b.lump((-0.045, 0.165, -0.030), 0.088, _r.Random(7), res=2, squash=0.80,
           amp=0.20, col_top=CM.C_SNOW, col_bot=CM.C_SNOW_D)
    # 勺痕：右下角压一块深色雪，底座那一侧被舀低一截（压在底座内部，不探出轮廓）
    b.lump((0.105, 0.045, 0.085), 0.070, _r.Random(13), res=2, squash=0.55,
           amp=0.16, col_top=CM.C_SNOW_D, col_bot=CM.C_SNOW_D)
    # 阴面：两团雪全是纯白时叠在一起看不出体积，压两块冷灰把明暗交界点出来。
    # 四角到轴心距离必须 < 底座半径 0.15，否则会从轮廓里探出来。
    boxc(b, 0.030, 0.095, 0.098, 0.100, 0.038, 0.018, CM.C_SNOW_D)
    boxc(b, -0.082, 0.075, 0.072, 0.050, 0.040, 0.018, CM.C_SNOW_D)


def build_frost_resin(b):
    """霜脂：冷地凝脂，一滴立着的半透青蓝脂 + 往一侧淌下去的一条垂滴（2026-12-11 剪影体检 P1）。

    原来是两层六边形锥台叠成的矮胖块：front 视图实心度 0.969 / 占框 0.742 / 折线 6，
    轮廓几乎等于凸包。改成**细高水滴**：尖顶 + 圆腹，侧面拖一条垂滴尾巴，
    剪影变成「水滴 + 尾巴」，占框掉到 0.5 以下，也和圆石头们拉开了长宽比。
    """
    ngon_frustum(b, 0.0, 0.0, 0.00, 0.10, 0.085, 0.105, CM.C_FROST, 8)
    ngon_frustum(b, 0.0, 0.0, 0.10, 0.21, 0.105, 0.070, CM.C_FROST, 8)
    ngon_frustum(b, 0.0, 0.0, 0.21, 0.34, 0.070, 0.010, CM.C_FROST_L, 8)
    # 垂滴：从圆腹右下淌到地面，末端结一小滴。
    # **根部必须埋在主体内、末端小球必须与主体半径重叠** —— 第一版末端放在 x=0.178、
    # 主体底部半径只有 0.085，中间留了 6 cm 的空，剪影断成两块，看着像悬浮碎片。
    beam(b, (0.070, 0.110, 0.020), (0.112, 0.022, 0.045), 0.030, CM.C_FROST_L)
    b.lump((0.118, 0.030, 0.045), 0.050, random.Random(9), res=1, squash=0.62,
           amp=0.15, col_top=CM.C_FROST_L, col_bot=CM.C_FROST)
    # 高光：贴在脂面上（不探出剪影）
    boxc(b, -0.045, 0.150, -0.085, 0.040, 0.090, 0.018, CM.C_FROST_L)


def build_heat_stone(b):
    """热石：被烧裂的黑石 —— 一大一小两瓣，裂口里透出暖光（2026-12-11 剪影体检 P1）。

    原来是两层七边形锥台叠成的圆台：q34 视图实心度 0.953 / 占框 0.800 / 折线 10，
    轮廓几乎等于凸包。改成**裂成两瓣**：大瓣 + 小瓣在底部相连，顶部留一道 V 形裂口，
    剪影从「一个圆台」变成「两个错落的石头」。
    """
    b.lump((-0.115, 0.063, 0.0), 0.145, random.Random(41), res=2, squash=1.00,
           amp=0.16, col_top=CM.C_STONE_W, col_bot=CM.C_STONE_D)
    b.lump((0.120, 0.036, 0.0), 0.095, random.Random(42), res=2, squash=0.90,
           amp=0.16, col_top=CM.C_STONE_W, col_bot=CM.C_STONE_D)
    # 裂口里的暖光：一道下宽上尖的竖楔，**沉在两瓣之间的缺口里**（不是贴在表面）。
    # 第一版楔形 z 向 ±0.070、正好和石头表面齐平，渲出来像一块橙色贴纸；
    # 这里把它做窄、压低，藏在裂口深处，只从缝里透出来。
    hexa(b, [
        (0.022, 0.030, -0.045), (0.066, 0.030, -0.045),
        (0.052, 0.092, -0.045), (0.036, 0.092, -0.045),
        (0.022, 0.030, 0.045), (0.066, 0.030, 0.045),
        (0.052, 0.092, 0.045), (0.036, 0.092, 0.045),
    ], CM.C_FLAME)
    # 楔心一道更亮的芯（比外圈窄，同样沉在缝里）
    hexa(b, [
        (0.034, 0.034, -0.048), (0.054, 0.034, -0.048),
        (0.046, 0.078, -0.048), (0.042, 0.078, -0.048),
        (0.034, 0.034, 0.048), (0.054, 0.034, 0.048),
        (0.046, 0.078, 0.048), (0.042, 0.078, 0.048),
    ], CM.C_FLAME_L)


def _blade(b, bx, by, tx, ty, wb, wt, zt, col):
    """一片石刃：从 (bx, by) 伸到 (tx, ty)，根部半宽 wb、尖端半宽 wt，沿 z 挤出 ±zt。"""
    dx, dy = tx - bx, ty - by
    L = math.hypot(dx, dy) or 1.0
    nx, ny = -dy / L, dx / L
    p = [(bx + nx * wb, by + ny * wb), (bx - nx * wb, by - ny * wb),
         (tx - nx * wt, ty - ny * wt), (tx + nx * wt, ty + ny * wt)]
    hexa(b, [(x, y, -zt) for x, y in p] + [(x, y, zt) for x, y in p], col)


def build_obsidian(b):
    """黑曜石：三片扇形展开的黑玻璃碎片（2026-12-11 剪影体检 P1）。

    原来是一块斜立的厚片 + 一条亮边 + 一个小方块：front 视图实心度 1.001 / 占框 0.738 /
    折线 5 —— 轮廓就是一块板。改成**三片扇形**：中间最高、两侧一高一低，
    剪影自带两道深缺口，也和燧石（月牙）拉开了形状。
    """
    # 底座：把三片刃焊在一起，也压住刃根。
    # 原来是一块 C_OBSIDIAN_D 的方盒，和刃同为近黑色，整件读成一个黑疙瘩、看不出层次；
    # 改成**灰色石台**（六边形矮台，比刃亮两档），刃才读得出来是插在石头上的黑玻璃。
    ngon_frustum(b, 0.0, 0.0, 0.0, 0.048, 0.118, 0.100, CM.C_STONE_D, 6)
    _blade(b, 0.000, 0.030, 0.020, 0.300, 0.050, 0.010, 0.045, CM.C_OBSIDIAN)
    _blade(b, -0.030, 0.030, -0.190, 0.220, 0.042, 0.008, 0.040, CM.C_OBSIDIAN)
    _blade(b, 0.030, 0.030, 0.200, 0.170, 0.042, 0.008, 0.040, CM.C_OBSIDIAN)
    # 贝壳断口的冷灰亮边：压在中间那片刃的正面（落在刃的轮廓之内，不改剪影）
    _blade(b, 0.010, 0.050, 0.022, 0.280, 0.012, 0.004, 0.050, CM.C_GLASS_EDGE)


def build_iron_ore(b):
    """铁矿石：灰岩块里长出三根锈红矿晶（2026-12-11 剪影体检 P1）。

    原来是两层七边形锥台 + 三颗贴在侧面的小矿粒：q34 视图实心度 0.961 / 占框 0.786 /
    折线 7 —— 矿粒不探出轮廓，剪影就是一个圆台，和黏土（IoU 0.908）分不开。
    改成**矿晶从岩块里斜着长出来**：三根高低错落的棱柱，剪影自带三根尖刺。
    """
    b.lump((0.000, 0.058, 0.000), 0.140, random.Random(51), res=2, squash=0.95,
           amp=0.22, col_top=CM.C_STONE, col_bot=CM.C_STONE_D)
    # 三根矿晶：从岩块里斜着长出来，高低错落（根部埋在岩块内，保证连成一体）。
    # 颜色从土棕（C_CLAY）改成**金属蓝灰** —— 棕色棱柱在 32 px 下读成三根木棍。
    beam(b, (0.030, 0.080, 0.000), (0.155, 0.265, 0.020), 0.030, CM.C_IRON)
    beam(b, (-0.045, 0.080, -0.020), (-0.140, 0.235, -0.040), 0.026, CM.C_IRON_D)
    beam(b, (0.000, 0.100, 0.030), (0.020, 0.300, 0.055), 0.024, CM.C_IRON_L)
    # 每根晶上压一道受光面（贴在晶体内，不改剪影）
    beam(b, (0.040, 0.120, 0.026), (0.146, 0.250, 0.036), 0.012, CM.C_IRON_L)
    beam(b, (-0.055, 0.120, -0.006), (-0.130, 0.222, -0.026), 0.010, CM.C_IRON)
    # 岩块上两块锈斑：把「铁」这个字点出来（压在岩块内，不改剪影）。
    # 位置按岩块半径 0.14 反算过：四角到轴心距离必须 < 0.14，否则会从轮廓里探出来。
    boxc(b, 0.040, 0.068, -0.086, 0.050, 0.026, 0.024, CM.C_MEAT_D)
    boxc(b, -0.050, 0.060, -0.086, 0.046, 0.024, 0.024, CM.C_MEAT_D)


def build_coal(b):
    """煤：三块黑亮多面体，棱上一条冷高光。"""
    for i, (x, y, z, r) in enumerate(((-0.09, 0.07, 0.03, 0.11),
                                      (0.08, 0.06, -0.04, 0.09),
                                      (0.0, 0.17, 0.02, 0.08))):
        ngon_frustum(b, x, z, y - r * 0.6, y + r * 0.7, r, r * 0.65, CM.C_COAL, 6)
        boxc(b, x - r * 0.3, y + r * 0.5, z - r * 0.55, r * 0.7, 0.012, 0.015,
             CM.C_STONE)


def build_iron_ingot(b):
    """铁锭：两块错开叠放。原来是整块梯形板 + 一条亮条，32 px 读成灰砖；
    叠两块之后剪影自带「锭」的层次，顶面留一块亮钢当受光面。"""
    def ingot(cx, y0, cz, hx, hz, h, col, top, taper=0.86):
        hexa(b, [
            (cx - hx, y0, cz - hz), (cx + hx, y0, cz - hz),
            (cx + hx * taper, y0 + h, cz - hz * taper), (cx - hx * taper, y0 + h, cz - hz * taper),
            (cx - hx, y0, cz + hz), (cx + hx, y0, cz + hz),
            (cx + hx * taper, y0 + h, cz + hz * taper), (cx - hx * taper, y0 + h, cz + hz * taper),
        ], col)
        boxc(b, cx, y0 + h + 0.004, cz, hx * 1.72, 0.011, hz * 1.50, top)
    ingot(-0.055, 0.0, 0.015, 0.175, 0.078, 0.078, CM.C_IRON, CM.C_IRON_L)
    ingot(0.050, 0.072, -0.020, 0.150, 0.068, 0.072, CM.C_IRON, CM.C_IRON_L)
    # 压印：顶面上一道深色短杠，近看不是一块塑料
    boxc(b, 0.052, 0.152, -0.020, 0.070, 0.008, 0.014, CM.C_IRON_D)
    boxc(b, -0.058, 0.086, 0.015, 0.080, 0.008, 0.012, CM.C_IRON_D)


# ---------------------------------------------------------------- 食物
def build_berries(b):
    """浆果：三颗红果 + 一片叶，32 px 下靠色相和圆轮廓识别。"""
    for x, y, z, r in ((-0.09, 0.09, 0.02, 0.085),
                       (0.08, 0.08, -0.03, 0.075),
                       (0.0, 0.20, 0.03, 0.070)):
        ngon_frustum(b, x, z, y - r, y + r * 0.2, r * 0.8, r, CM.C_BERRY, 8)
        ngon_frustum(b, x, z, y + r * 0.2, y + r, r, r * 0.35, CM.C_BERRY, 8)
        boxc(b, x - r * 0.35, y + r * 0.45, z - r * 0.6, r * 0.4, r * 0.3, 0.012,
             CM.C_BERRY_L)
    # 2026-12-14：原箱式大叶在 45° 下与果柄脱开，读成悬空绿板，删除；
    # 叶面改由果顶两片交叉萼片承担。
    boxc(b, 0.02, 0.28, 0.02, 0.02, 0.05, 0.02, CM.C_MUSH_D)
    # 第二轮：中间那颗的交叉萼片（2 quad）+ 一片小托叶（1 quad）
    for rot in (0.0, math.pi * 0.5):
        dx, dz = math.cos(rot), math.sin(rot)
        b.quad(b.v(0.0 - dx * 0.045, 0.272, 0.03 - dz * 0.045),
               b.v(0.0 - dz * 0.020, 0.286, 0.03 + dx * 0.020),
               b.v(0.0 + dx * 0.045, 0.272, 0.03 + dz * 0.045),
               b.v(0.0 + dz * 0.020, 0.286, 0.03 - dx * 0.020),
               CM.C_LEAF if rot == 0.0 else CM.C_MUSH_D)
    # 2026-12-14：原箱式大叶悬空，撤掉；改从果柄基部伸出一片 2-quad 小托叶。
    b.quad(b.v(0.010, 0.266, 0.018), b.v(0.028, 0.272, 0.028),
           b.v(0.078, 0.248, 0.040), b.v(0.058, 0.244, 0.030), CM.C_LEAF)
    b.quad(b.v(0.010, 0.266, 0.018), b.v(0.058, 0.244, 0.030),
           b.v(0.064, 0.240, 0.018), b.v(0.020, 0.260, 0.010), CM.C_LEAF)



def build_mushrooms(b):
    """蘑菇：两朵，伞盖 + 短柄；熟食版换深色。"""
    _mush_pair(b, CM.C_MUSH, CM.C_MUSH_D, CM.C_BONE)


def build_cooked_mushroom(b):
    _mush_pair(b, CM.C_MEAT_COOK, CM.C_MUSH_D, CM.C_BONE, cooked=True)


def _partial_frustum(b, x, z, y0, y1, r0, r1, col, n=8, skip=(), shade=0.16):
    """缺瓣锥台：ngon_frustum 的变体，skip 里的扇面不出面 —— 用来做「咬掉一角」的盖缘。
    ngon_frustum 是整圈封口的，做不出缺口，所以熟蘑菇的伞盖用它。"""
    a = []
    c = []
    for i in range(n):
        ang = TAU * i / n
        a.append(b.v(x + math.cos(ang) * r0, y0, z + math.sin(ang) * r0))
        c.append(b.v(x + math.cos(ang) * r1, y1, z + math.sin(ang) * r1))
    for i in range(n):
        if i in skip:
            continue
        j = (i + 1) % n
        mid = TAU * (i + 0.5) / n
        b.quad(a[i], c[i], c[j], a[j], sh(col, 0.82 + shade * abs(math.cos(mid))))


def _mush_pair(b, cap, cap_d, stem, cooked=False):
    """2026-12-09（剪影体检 P0#2：生/熟蘑菇 IoU 0.994，四视图完全重合 ——
    熟版只换了颜色 + 一条 1.2cm 的黑条，探不出剪影）。
    熟蘑菇按「烤塌了」改轮廓：
      * 伞盖**压扁**（高 0.06 → 0.036）并加宽（半径 ×1.12），烤过的菌盖会塌下去；
      * 菌柄**缩短**（0.14 → 0.09）—— 烤干后柄会缩；
      * 大朵那一只**咬掉一个缺口**（盖缘缺一角），熟食的轮廓特征；
      * 整体总高从 0.26 降到约 0.19，与生蘑菇差 27%。
    """
    if cooked:
        for x, z, s in ((-0.08, 0.02, 1.0), (0.09, -0.03, 0.78)):
            # 菌柄：上细下粗的六棱台（原来是方柱，四视图都是矩形，读成木桩）
            ngon_frustum(b, x, z, 0.0, 0.09 * s, 0.036 * s, 0.026 * s, stem, 6)
            if s > 0.9:
                # 大朵：伞盖**缺一瓣**（只出 7/8 扇面），熟食的轮廓特征
                _partial_frustum(b, x, z, 0.085 * s, 0.118 * s, 0.146 * s, 0.130 * s,
                                 cap_d, 8, skip=(5, 6))
                _partial_frustum(b, x, z, 0.118 * s, 0.150 * s, 0.130 * s, 0.052 * s,
                                 cap, 8, skip=(5, 6))
            else:
                # 伞盖压扁加宽：两段都矮，盖缘更外张
                ngon_frustum(b, x, z, 0.085 * s, 0.118 * s, 0.146 * s, 0.130 * s, cap_d, 8)
                ngon_frustum(b, x, z, 0.118 * s, 0.150 * s, 0.130 * s, 0.052 * s, cap, 8)
            # 烤痕：压在盖面上（探不出剪影）
            boxc(b, x, 0.128 * s, z - 0.05 * s, 0.10 * s, 0.010, 0.02, CM.C_SOOT)
        return
    for x, z, s in ((-0.08, 0.02, 1.0), (0.09, -0.03, 0.78)):
        ngon_frustum(b, x, z, 0.0, 0.14 * s, 0.036 * s, 0.026 * s, stem, 6)
        # 第二轮：盖下菌环，六棱薄圈（6 quad / 12 tri / 朵）
        ngon_frustum(b, x, z, 0.116 * s, 0.130 * s, 0.052 * s, 0.042 * s, stem, 6)
        ngon_frustum(b, x, z, 0.13 * s, 0.20 * s, 0.13 * s, 0.115 * s, cap_d, 8)
        ngon_frustum(b, x, z, 0.20 * s, 0.26 * s, 0.115 * s, 0.045 * s, cap, 8)
        boxc(b, x - 0.04 * s, 0.235 * s, z - 0.05 * s, 0.035 * s, 0.012, 0.02,
             CM.C_BONE)


def build_meat(b):
    """生肉：带骨腿肉 —— 一块起伏的肉团 + 一根斜着伸出去的长骨（2026-12-11 剪影体检 P1）。

    已发布的那版是「梯形方砖 + 直骨头」，读成锤子；脚本里有一版没发布的重做（肉团换成
    cube-sphere），但骨头偏短、肉团和骨头之间没有「脖子」，q34 视图实心度 0.964 /
    占框 0.830 —— 轮廓仍然接近凸包。这里把骨头加长抬高，让两者之间出现一道明显内凹。
    """
    b.lump((0.000, 0.070, 0.000), 0.150, random.Random(11), res=2, squash=0.95,
           amp=0.26, col_top=CM.C_MEAT, col_bot=CM.C_MEAT_D)
    # 骨头：从肉团右上斜着伸出去，末端两颗关节球。
    # 两球必须**沿骨头垂直方向并排** —— 第一版摆在 (0.335,0.315)/(0.295,0.345)，
    # 正好是骨头方向的对角线，渲出来像个十字架。
    beam(b, (0.050, 0.120, 0.010), (0.320, 0.300, 0.020), 0.016, CM.C_BONE)
    b.lump((0.303, 0.325, 0.020), 0.034, random.Random(5), res=1, amp=0.10,
           col_top=CM.C_BONE, col_bot=CM.C_BONE)
    b.lump((0.337, 0.275, 0.020), 0.034, random.Random(6), res=1, amp=0.10,
           col_top=CM.C_BONE, col_bot=CM.C_BONE)
    # 肉团上一道肥膘（压在肉团内，不改剪影）
    boxc(b, -0.030, 0.150, -0.050, 0.130, 0.022, 0.030, CM.C_BONE)
    # 第二轮：第二道细膘 + 一处筋膜凹口（都压在肉团表面内）
    boxc(b, 0.032, 0.112, 0.055, 0.095, 0.014, 0.022, CM.C_BONE)
    boxc(b, 0.070, 0.080, -0.080, 0.040, 0.012, 0.018, CM.C_MEAT_D)


def build_cooked_meat(b):
    """熟肉：烤串 —— 三块肉串在一根签子上（2026-12-11 剪影体检 P1）。

    原来和生肉共用同一个 _meat_body，只换颜色 + 两条不探出剪影的烤痕，所以两件归一化后
    IoU 0.919，完全分不开。改成**烤串**：一根斜签子穿过三块肉，剪影是「一根长签 + 三个
    疙瘩」，和带骨腿肉一眼分开。
    """
    beam(b, (-0.220, 0.040, 0.000), (0.240, 0.300, 0.000), 0.012, CM.C_WOOD)
    for i, t in enumerate((0.25, 0.50, 0.75)):
        x = -0.220 + 0.460 * t
        y = 0.040 + 0.260 * t
        b.lump((x, y, 0.000), 0.070, random.Random(60 + i), res=2, squash=0.95,
               amp=0.20, col_top=CM.C_MEAT_COOK, col_bot=CM.C_MUSH_D)
        # 烤痕：压在肉块顶上（落在肉块轮廓之内，不探出剪影）
        boxc(b, x, y + 0.045, -0.020, 0.028, 0.012, 0.020, CM.C_SOOT)


ITEMS = {
    "wood": build_wood,
    "flint": build_flint,
    "fiber": build_fiber,
    "clay": build_clay,
    "hide": build_hide,
    "snow": build_snow,
    "frost_resin": build_frost_resin,
    "heat_stone": build_heat_stone,
    "obsidian": build_obsidian,
    "iron_ore": build_iron_ore,
    "coal": build_coal,
    "iron_ingot": build_iron_ingot,
    "berries": build_berries,
    "mushrooms": build_mushrooms,
    "meat": build_meat,
    "cooked_meat": build_cooked_meat,
    "cooked_mushroom": build_cooked_mushroom,
}


def run_item(key):
    fn = ITEMS.get(key)
    if fn is None:
        print("[skip] unknown item", key)
        return
    CM.reset_scene()
    b = Q.QB()
    fn(b)
    ob = Q.build("item_" + key, b)
    if DO_GLB:
        glb = os.path.join(ITEMDIR, "item_%s.glb" % key)
        ok = Q.export_glb(glb, [ob])
        print("[export] %-16s ok=%s quads=%d" % (key, ok, len(b.q)))
    CM.icon_render([ob], os.path.join(CM.ICONDIR, key + ".png"), pitch=18.0)
    print("[icon] %-16s quads=%d" % (key, len(b.q)))


def main():
    keys = ONLY if ONLY else list(ITEMS.keys())
    for k in keys:
        run_item(k)
    print("[done] items=", len(keys), "icons=", CM.ICONDIR)


if __name__ == "__main__":
    main()