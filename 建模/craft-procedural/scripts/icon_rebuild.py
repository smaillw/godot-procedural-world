# -*- coding: utf-8 -*-
"""统一道具图标重绘产线（2026-12-16）。

为什么另开一条而不是继续用 craft_models.icon_render：
  旧产线（icon_finish.py）在渲染后统一加 2 px 深色描边、并把内容拉到 86%，
  和本轮规范冲突（无描边 / 主体约 78% / 3-4 视角 45° / 暖色统一光位）。
  这里只换「相机 + 布光 + 取景」，模型仍走 craft_models / item_icons 的
  同一套 QB 四边形建模与色板 —— 图标与实物同源，不产生第二套美术。

角色分工：
  * 本脚本（Blender）：建模 → 512×512 透明底渲染 → 写 --rawdir 原始图；
  * icon_post.py（纯 Python + Pillow）：下采样到 256、出 320 微光、校验安全边。

覆盖范围：ItemDB.ITEMS 全部 55 条
  - 31 件有 3D 资产的道具：工具 9 + 容器/耗材 5 + 材料 12 + 食物 5；
  - 24 件护甲：工程里没有独立 GLB（tools.gd 的 armor 是运行时代码挂片），
    按用户「缺失模型用现有几何补」的要求，这里用同一套图元现搭几何、只出图标。

运行：
  blender -b --factory-startup --python icon_rebuild.py -- --all
  blender ... -- --only straw_hood,stone_axe
"""
import json
import math
import os
import sys

import bpy
from mathutils import Matrix, Quaternion, Vector

HERE = os.path.dirname(os.path.abspath(__file__))
MOD = os.path.normpath(os.path.join(HERE, ".."))          # 建模
CRAFT = os.path.normpath(os.path.join(MOD, ".."))         # 建模
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.normpath(os.path.join(
    CRAFT, "quad-procedural", "scripts")))

# item_icons / craft_models 在 import 时按 Windows 路径建目录，
# 把 cwd 挪到临时区，免得在仓库里长出一个叫 "D:\..." 的怪目录。
os.makedirs("/tmp/iconwork/cwd", exist_ok=True)
os.chdir("/tmp/iconwork/cwd")

import quad_lib as Q          # noqa: E402
import craft_models as CM     # noqa: E402
import item_icons as II       # noqa: E402

ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []


def arg(name, default=None):
    if name in ARGS:
        i = ARGS.index(name)
        if i + 1 < len(ARGS):
            return ARGS[i + 1]
    return default


ONLY = [x.strip() for x in arg("--only", "").split(",") if x.strip()]
RAWDIR = arg("--rawdir", "/tmp/iconwork/raw512")
RES = int(arg("--res", "512"))
# 主体（最大边）占画布的比例。0.80 ≈ 四周各留 10% ≈ 256 图 26 px 安全边。
FILL = float(arg("--fill", "0.80"))
os.makedirs(RAWDIR, exist_ok=True)

# ================================================================ 护甲材质
# 四档档位色：与 ItemDB.ITEMS 里各护甲条目的 palette 同族（sRGB 近似），
# 但走 Q.hexc 转线性，保证和工具/材料同一条色彩空间。
TIERS = {
    "straw":    dict(body=Q.hexc("#A8945E"), dark=Q.hexc("#6B5938"),
                     light=Q.hexc("#D1BF85")),
    "hide":     dict(body=Q.hexc("#8C613D"), dark=Q.hexc("#543621"),
                     light=Q.hexc("#B38257")),
    "iron":     dict(body=Q.hexc("#7C8795"), dark=Q.hexc("#424A57"),
                     light=Q.hexc("#C5CED8")),
    "obsidian": dict(body=Q.hexc("#38323F"), dark=Q.hexc("#191620"),
                     light=Q.hexc("#8C6BB3")),
}
# 同一部位跨档的相对体量：胸甲最大、腰带最窄。渲染取景按它乘系数，
# 这样「同档材质/同类物品保持相对比例」不是靠肉眼，而是公式里的常数。
SLOT_REL = {"body": 1.00, "legs": 0.97, "head": 0.96,
            "shoulders": 0.95, "arms": 0.94, "belt": 0.94}
# 单件内部还要按档位分体量：铁/黑曜石比草编厚一圈。
TIER_REL = {"straw": 1.00, "hide": 1.00, "iron": 1.00, "obsidian": 1.00}


# ---------------------------------------------------------------- 护甲图元
def ring(b, y0, y1, r0, r1, col, n=10, shade=0.16):
    """无盖锥台环。r1 收到 1 mm 时等于封顶，头顶不会留一个透明洞。"""
    CM.ngon_frustum(b, 0.0, 0.0, y0, y1, r0, r1, col, n, shade)


def ring_x(b, x, y0, y1, r0, r1, col, n=8, shade=0.16):
    CM.ngon_frustum(b, x, 0.0, y0, y1, r0, r1, col, n, shade)


def plate(b, y0, y1, xb0, xb1, xt0, xt1, zc, t, col):
    """梯形板：底边 xb0..xb1、顶边 xt0..xt1（随高度收分），厚 t 沿 Z。"""
    CM.hexa(b, [(xb0, y0, zc - t * 0.5), (xb1, y0, zc - t * 0.5),
                (xt1, y1, zc - t * 0.5), (xt0, y1, zc - t * 0.5),
                (xb0, y0, zc + t * 0.5), (xb1, y0, zc + t * 0.5),
                (xt1, y1, zc + t * 0.5), (xt0, y1, zc + t * 0.5)], col)


def face_slab(b, yc, rad, w, h, d, col, az=55.0):
    """朝相机那一侧的薄板（法向绕 Y 转到 az 方位）。

    头部护具的「脸/眼缝」用它：相机固定 45° 方位，纯正面贴片会被压成一条缝，
    所以这里让贴片法向取 55°，读成一块正对镜头的暗面，而不是贴在侧面的一条边。
    """
    a = math.radians(az)
    nx, nz = math.cos(a), math.sin(a)
    tx, tz = -nz, nx

    def P(u, y, n):
        return (nx * rad + tx * u + nx * n, y, nz * rad + tz * u + nz * n)

    hw, hh, hd = w * 0.5, h * 0.5, d * 0.5
    CM.hexa(b, [P(-hw, yc - hh, -hd), P(hw, yc - hh, -hd),
                P(hw, yc - hh, hd), P(-hw, yc - hh, hd),
                P(-hw, yc + hh, -hd), P(hw, yc + hh, -hd),
                P(hw, yc + hh, hd), P(-hw, yc + hh, hd)], col)


# ---- 头部四档：草编软帽 / 兽皮帽 / 铁盔 / 黑曜石盔 ----
def build_cap_hood(b, M):
    """草编头巾：软圆顶 + 后颈披布 + 面部开口（暗面 + 浅色缝边）。"""
    ring(b, 0.000, 0.075, 0.238, 0.232, M["dark"], 10)
    ring(b, 0.075, 0.260, 0.232, 0.212, M["body"], 10)
    ring(b, 0.260, 0.355, 0.212, 0.130, M["body"], 10)
    ring(b, 0.355, 0.410, 0.130, 0.001, M["light"], 10)
    CM.boxc(b, 0.0, 0.020, -0.205, 0.300, 0.100, 0.055, M["dark"])
    # 面部开口：浅色缝边在里、暗面在外，读成「罩住了脸」
    face_slab(b, 0.165, 0.220, 0.245, 0.185, 0.030, M["light"])
    face_slab(b, 0.165, 0.232, 0.200, 0.150, 0.045, M["dark"])


def build_cap_fur(b, M):
    """兽皮帽：毛边头圈 + 两片护耳 + 面部开口。"""
    ring(b, 0.000, 0.070, 0.250, 0.245, M["light"], 10)
    ring(b, 0.070, 0.245, 0.240, 0.212, M["body"], 10)
    ring(b, 0.245, 0.350, 0.212, 0.120, M["body"], 10)
    ring(b, 0.350, 0.405, 0.120, 0.001, M["body"], 10)
    for sx in (-1, 1):
        CM.boxc(b, sx * 0.198, 0.030, 0.010, 0.070, 0.185, 0.195, M["dark"])
        CM.boxc(b, sx * 0.198, 0.015, 0.010, 0.082, 0.030, 0.205, M["light"])
    face_slab(b, 0.170, 0.214, 0.250, 0.190, 0.030, M["light"])
    face_slab(b, 0.170, 0.226, 0.205, 0.155, 0.045, M["dark"])


def build_cap_helm(b, M):
    """铁盔：圆顶 + 眉脊 + 短鼻梁护条 + 铆钉 + 面甲开口。"""
    ring(b, 0.000, 0.090, 0.235, 0.230, M["dark"], 10)
    ring(b, 0.090, 0.250, 0.230, 0.215, M["body"], 10)
    ring(b, 0.250, 0.340, 0.215, 0.140, M["body"], 10)
    ring(b, 0.340, 0.410, 0.140, 0.001, M["body"], 10)
    face_slab(b, 0.150, 0.222, 0.270, 0.150, 0.035, M["dark"])
    face_slab(b, 0.232, 0.216, 0.285, 0.052, 0.040, M["light"])   # 眉脊
    face_slab(b, 0.075, 0.230, 0.060, 0.170, 0.040, M["light"])   # 鼻梁护条
    for sx in (-1, 1):
        CM.boxc(b, sx * 0.130, 0.115, 0.196, 0.036, 0.036, 0.036, M["light"])


def build_cap_glass(b, M):
    """黑曜石盔：六面硬壳 + 中脊玻璃断口 + 眼缝。"""
    ring(b, 0.000, 0.085, 0.235, 0.230, M["dark"], 6, 0.10)
    ring(b, 0.085, 0.245, 0.230, 0.212, M["body"], 6, 0.10)
    ring(b, 0.245, 0.345, 0.212, 0.130, M["body"], 6, 0.10)
    ring(b, 0.345, 0.420, 0.130, 0.001, M["body"], 6, 0.10)
    CM.boxc(b, 0.0, 0.315, 0.0, 0.070, 0.080, 0.365, M["light"])
    face_slab(b, 0.165, 0.224, 0.290, 0.062, 0.040, M["dark"])    # 眼缝
    face_slab(b, 0.200, 0.220, 0.310, 0.026, 0.045, M["light"])   # 眼缝上沿玻璃


# ---- 躯干：三段收分胸甲（腰宽 → 胸 → 肩坡），段间暗缝读成甲片 ----
def build_vest(b, M):
    """胸甲：前胸三段收分板 + 后背板 + 腰侧扣 + 两条过肩短带。
    板段之间留 1.4 cm 暗缝，剪影是「窄腰宽肩」，不做成一个方箱。"""
    front = [(0.070, 0.245, 0.200, 0.198),
             (0.245, 0.360, 0.198, 0.170),
             (0.360, 0.462, 0.170, 0.098)]
    for (y0, y1, w0, w1) in front:
        plate(b, y0, y1, -w0, w0, -w1, w1, 0.148, 0.062, M["body"])
        CM.boxc(b, 0.0, y1 - 0.007, 0.148, w1 * 2 + 0.006, 0.014, 0.070, M["dark"])
    plate(b, 0.070, 0.462, -0.200, 0.200, -0.100, 0.100, -0.148, 0.062, M["body"])
    for sx in (-1, 1):
        CM.boxc(b, sx * 0.198, 0.135, 0.0, 0.048, 0.150, 0.250, M["dark"])
        CM.boxc(b, sx * 0.092, 0.452, 0.0, 0.090, 0.048, 0.250, M["body"])
    # 开襟：上沿中段压暗
    CM.boxc(b, 0.0, 0.448, 0.148, 0.150, 0.036, 0.066, M["dark"])


# ---- 腿 / 肩 / 臂 / 腰 ----
def build_legs(b, M):
    for sx in (-1, 1):
        x = sx * 0.118
        ring_x(b, x, 0.020, 0.190, 0.105, 0.115, M["body"], 8)
        ring_x(b, x, 0.190, 0.420, 0.115, 0.128, M["body"], 8)
        ring_x(b, x, 0.420, 0.470, 0.128, 0.108, M["dark"], 8)
        CM.boxc(b, x, 0.285, 0.122, 0.115, 0.115, 0.046, M["light"])


def build_pads(b, M):
    for sx in (-1, 1):
        x = sx * 0.180
        ring_x(b, x, 0.060, 0.105, 0.185, 0.180, M["dark"], 8)
        ring_x(b, x, 0.105, 0.290, 0.178, 0.130, M["body"], 8)
        ring_x(b, x, 0.290, 0.345, 0.130, 0.072, M["body"], 8)
        ring_x(b, x, 0.345, 0.380, 0.072, 0.001, M["body"], 8)
        CM.boxc(b, x, 0.055, 0.136, 0.095, 0.055, 0.045, M["light"])


def build_bracers(b, M):
    for sx in (-1, 1):
        x = sx * 0.170
        ring_x(b, x, 0.020, 0.110, 0.080, 0.090, M["dark"], 8)
        ring_x(b, x, 0.110, 0.330, 0.090, 0.100, M["body"], 8)
        ring_x(b, x, 0.330, 0.385, 0.100, 0.088, M["light"], 8)


def build_belt(b, M):
    ring(b, 0.100, 0.240, 0.290, 0.290, M["body"], 12)
    ring(b, 0.100, 0.132, 0.299, 0.299, M["dark"], 12)
    ring(b, 0.208, 0.240, 0.299, 0.299, M["light"], 12)
    ring(b, 0.100, 0.240, 0.262, 0.262, M["dark"], 12)
    CM.boxc(b, 0.0, 0.170, 0.278, 0.120, 0.115, 0.045, M["light"])
    CM.boxc(b, 0.0, 0.170, 0.302, 0.052, 0.052, 0.020, M["dark"])
    CM.boxc(b, 0.080, 0.015, 0.272, 0.078, 0.190, 0.035, M["dark"])
    CM.boxc(b, 0.080, 0.095, 0.290, 0.082, 0.030, 0.020, M["light"])


# ---- 档位细节：必须落在剪影或明度上，不能只换颜色 ----
def detail_straw(b, slot, M):
    if slot == "body":
        for yy, ww in ((0.108, 0.196), (0.180, 0.193), (0.290, 0.180), (0.400, 0.130)):
            CM.boxc(b, 0.0, yy, 0.182, ww * 2, 0.026, 0.022, M["light"])
        for sx in (-1, 1):
            CM.boxc(b, sx * 0.150, 0.180, 0.184, 0.022, 0.230, 0.020, M["dark"])
    elif slot == "head":
        for yy, rr in ((0.108, 0.232), (0.170, 0.223), (0.228, 0.216)):
            ring(b, yy, yy + 0.022, rr, rr, M["light"], 10)
    elif slot == "belt":
        for yy in (0.126, 0.190):
            ring(b, yy, yy + 0.022, 0.296, 0.296, M["light"], 12)
    elif slot == "legs":
        for sx in (-1, 1):
            for yy, rr in ((0.095, 0.120), (0.235, 0.130), (0.375, 0.136)):
                ring_x(b, sx * 0.118, yy, yy + 0.024, rr, rr, M["light"], 8)
    elif slot == "arms":
        for sx in (-1, 1):
            for yy, rr in ((0.150, 0.094), (0.250, 0.100)):
                ring_x(b, sx * 0.170, yy, yy + 0.024, rr, rr, M["light"], 8)
    elif slot == "shoulders":
        for sx in (-1, 1):
            ring_x(b, sx * 0.180, 0.200, 0.224, 0.156, 0.156, M["light"], 8)


def detail_hide(b, slot, M):
    if slot == "body":
        CM.boxc(b, 0.0, 0.442, 0.182, 0.230, 0.040, 0.030, M["light"])   # 领口毛边
        for i in range(3):
            CM.boxc(b, -0.100 + i * 0.100, 0.230, 0.182, 0.018, 0.170, 0.020,
                    M["dark"])
        for sx in (-1, 1):
            CM.boxc(b, sx * 0.170, 0.110, 0.180, 0.040, 0.170, 0.022, M["light"])
    elif slot == "head":
        ring(b, 0.066, 0.092, 0.256, 0.256, M["dark"], 10)
    elif slot == "belt":
        ring(b, 0.150, 0.176, 0.298, 0.298, M["light"], 12)
    elif slot == "legs":
        for sx in (-1, 1):
            ring_x(b, sx * 0.118, 0.260, 0.286, 0.134, 0.134, M["light"], 8)
    elif slot == "arms":
        for sx in (-1, 1):
            ring_x(b, sx * 0.170, 0.200, 0.226, 0.104, 0.104, M["light"], 8)
    elif slot == "shoulders":
        for sx in (-1, 1):
            ring_x(b, sx * 0.180, 0.120, 0.146, 0.186, 0.186, M["light"], 8)


def detail_iron(b, slot, M):
    if slot == "body":
        for sx in (-1, 1):
            for i in range(3):
                for j in (-1, 1):
                    CM.boxc(b, sx * 0.085 * j, 0.128 + i * 0.115, 0.184, 0.036, 0.036,
                            0.026, M["light"])
        CM.boxc(b, 0.0, 0.448, 0.186, 0.230, 0.030, 0.024, M["light"])
    elif slot == "head":
        for sx in (-1, 1):
            CM.boxc(b, sx * 0.118, 0.050, 0.196, 0.034, 0.034, 0.034, M["light"])
    elif slot == "legs":
        for sx in (-1, 1):
            for yy, rr in ((0.090, 0.124), (0.230, 0.134), (0.370, 0.140)):
                ring_x(b, sx * 0.118, yy, yy + 0.028, rr, rr, M["dark"], 8)
    elif slot == "arms":
        for sx in (-1, 1):
            ring_x(b, sx * 0.170, 0.200, 0.226, 0.104, 0.104, M["dark"], 8)
    elif slot == "shoulders":
        for sx in (-1, 1):
            ring_x(b, sx * 0.180, 0.190, 0.216, 0.160, 0.160, M["dark"], 8)
    elif slot == "belt":
        for i in range(5):
            CM.boxc(b, -0.170 + i * 0.085, 0.170, 0.294, 0.030, 0.100, 0.018,
                    M["light"])


def detail_obsidian(b, slot, M):
    if slot == "body":
        for yy, ww in ((0.150, 0.200), (0.260, 0.190), (0.380, 0.150)):
            CM.boxc(b, 0.0, yy, 0.184, ww * 2, 0.020, 0.026, M["light"])
    elif slot == "head":
        CM.boxc(b, 0.0, 0.058, 0.0, 0.400, 0.024, 0.400, M["light"])
    elif slot == "legs":
        for sx in (-1, 1):
            CM.boxc(b, sx * 0.118, 0.150, 0.128, 0.028, 0.240, 0.022, M["light"])
    elif slot == "arms":
        for sx in (-1, 1):
            CM.boxc(b, sx * 0.170, 0.175, 0.104, 0.026, 0.200, 0.022, M["light"])
    elif slot == "shoulders":
        for sx in (-1, 1):
            CM.boxc(b, sx * 0.180, 0.180, 0.132, 0.028, 0.170, 0.022, M["light"])
    elif slot == "belt":
        for i in range(4):
            CM.boxc(b, -0.140 + i * 0.095, 0.170, 0.296, 0.022, 0.095, 0.016,
                    M["light"])


HEAD_BY_TIER = {"straw": build_cap_hood, "hide": build_cap_fur,
                "iron": build_cap_helm, "obsidian": build_cap_glass}
ARMOR = {"body": build_vest, "legs": build_legs, "shoulders": build_pads,
         "arms": build_bracers, "belt": build_belt}
SLOT_OF = {"hood": "head", "helm": "head", "vest": "body", "wraps": "legs",
           "pads": "shoulders", "bracers": "arms", "belt": "belt"}
DETAILS = {"straw": detail_straw, "hide": detail_hide,
           "iron": detail_iron, "obsidian": detail_obsidian}


def armor_objs(key):
    tier, part = key.split("_", 1)
    slot = SLOT_OF[part]
    M = TIERS[tier]
    b = Q.QB()
    if slot == "head":
        HEAD_BY_TIER[tier](b, M)
    else:
        ARMOR[slot](b, M)
    DETAILS[tier](b, slot, M)
    ob = Q.build("armor_" + key, b)
    return [ob], SLOT_REL[slot] * TIER_REL[tier]


# ================================================================ 场景 / 渲染
def reset_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def scene_bounds(objs):
    mn = Vector((1e9, 1e9, 1e9))
    mx = Vector((-1e9, -1e9, -1e9))
    for o in objs:
        for v in o.data.vertices:
            w = o.matrix_world @ v.co
            mn = Vector((min(mn[i], w[i]) for i in range(3)))
            mx = Vector((max(mx[i], w[i]) for i in range(3)))
    return mn, mx


def render_icon(objs, path, rel=1.0, roll=0.0, turn=0.0):
    """正交 + 暖主光/冷补光，按投影包围盒把主体压到 FILL*rel（上限 0.90）。

    turn：绕模型竖轴（Y）转「朝哪一面给镜头」，相机与灯光都不动 ——
    所以同批图标的光位仍然一致，只是件本身的正面换了。
    """
    mn, mx = scene_bounds(objs)
    ctr = (mn + mx) * 0.5
    size = max(mx[i] - mn[i] for i in range(3)) or 1.0
    if turn:
        mw = (Matrix.Translation(ctr) @ Quaternion((0.0, 1.0, 0.0), math.radians(turn)).to_matrix().to_4x4()
              @ Matrix.Translation(-ctr))
        for o in objs:
            o.matrix_world = mw @ o.matrix_world
        bpy.context.view_layer.update()
        mn, mx = scene_bounds(objs)
        ctr = (mn + mx) * 0.5

    yaw, pitch = math.radians(45.0), math.radians(22.0)
    d = size * 4.0
    loc = Vector((ctr.x + d * math.cos(pitch) * math.sin(yaw),
                  ctr.y - d * math.cos(pitch) * math.cos(yaw),
                  ctr.z + d * math.sin(pitch)))
    quat = (ctr - loc).to_track_quat("-Z", "Y")
    # roll：绕视线轴转画幅（不改 3/4 视角本身），长杆类专用
    if roll:
        quat = quat @ Quaternion((0.0, 0.0, 1.0), math.radians(roll))
    right = quat @ Vector((1, 0, 0))
    up = quat @ Vector((0, 1, 0))

    us, vs = [], []
    for o in objs:
        for v in o.data.vertices:
            w = o.matrix_world @ v.co - ctr
            us.append(w.dot(right))
            vs.append(w.dot(up))
    eu, ev = max(us) - min(us), max(vs) - min(vs)
    ext = max(eu, ev)
    loc += right * ((max(us) + min(us)) * 0.5) + up * ((max(vs) + min(vs)) * 0.5)

    cam = bpy.data.objects.new("IconCam", bpy.data.cameras.new("IconCam"))
    bpy.context.scene.collection.objects.link(cam)
    bpy.context.scene.camera = cam
    cam.data.type = "ORTHO"
    target = min(0.90, FILL * rel)
    cam.data.ortho_scale = ext / target
    cam.data.clip_start = 0.01
    cam.data.clip_end = size * 12.0
    cam.location = loc
    cam.rotation_euler = quat.to_euler()

    # 暖主光（相机左上前）+ 冷补光（右后下），两灯固定在世界里，
    # 所以同一批资产的高光落在同一个方位角上。
    kd = bpy.data.lights.new("IconKey", type="SUN")
    kd.energy = 3.1
    kd.angle = math.radians(9)
    kd.color = (1.0, 0.87, 0.71)
    ko = bpy.data.objects.new("IconKey", kd)
    bpy.context.scene.collection.objects.link(ko)
    ko.rotation_euler = (math.radians(50), 0, math.radians(34))

    fd = bpy.data.lights.new("IconFill", type="SUN")
    fd.energy = 0.85
    fd.angle = math.radians(46)
    fd.color = (0.66, 0.78, 1.0)
    fo = bpy.data.objects.new("IconFill", fd)
    bpy.context.scene.collection.objects.link(fo)
    fo.rotation_euler = (math.radians(-46), 0, math.radians(-142))

    w = bpy.data.worlds.new("IconW")
    bpy.context.scene.world = w
    w.use_nodes = True
    bg = w.node_tree.nodes["Background"]
    bg.inputs[0].default_value = (0.36, 0.42, 0.50, 1)
    bg.inputs[1].default_value = 0.42

    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = int(arg("--samples", "40"))
    sc.cycles.use_denoising = True
    sc.cycles.max_bounces = 4
    sc.cycles.diffuse_bounces = 2
    sc.cycles.glossy_bounces = 2
    sc.render.film_transparent = True
    sc.render.resolution_x = RES
    sc.render.resolution_y = RES
    sc.render.resolution_percentage = 100
    sc.render.image_settings.file_format = "PNG"
    sc.render.image_settings.color_mode = "RGBA"
    sc.render.image_settings.color_depth = "8"
    sc.view_settings.view_transform = "Standard"
    sc.view_settings.look = "None"
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)
    return {"extent": round(ext, 4), "target_fill": round(target, 3),
            "ortho": round(cam.data.ortho_scale, 4)}


# ================================================================ 清单
TOOLS = ["stone_axe", "iron_axe", "stone_pickaxe", "iron_pickaxe",
         "obsidian_pickaxe", "torch", "spear", "iron_spear", "obsidian_spear",
         "backpack", "big_backpack", "waterskin", "clay_pot", "rope"]
ITEMS_3D = list(II.ITEMS.keys())
ARMOR_KEYS = [f"{t}_{p}" for t in ("straw", "hide", "iron", "obsidian")
              for p in ("hood", "helm", "vest", "wraps", "pads", "bracers", "belt")
              if not (p == "hood" and t in ("iron", "obsidian"))
              and not (p == "helm" and t in ("straw", "hide"))]
# 单件相对体量：同族内部不拉平（大行囊略大于行囊等）
REL = {"backpack": 0.94, "big_backpack": 1.00, "clay_pot": 0.96,
       "waterskin": 0.96, "rope": 0.96}
# 长杆工具在方图里竖着只剩一根线：绕视线轴滚 35°，剪影斜着吃满画幅。
# 这只是画幅内旋转，3/4 视角（yaw 45 / pitch 22）没变。
ROLL = {"spear": 35.0, "iron_spear": 35.0, "obsidian_spear": 35.0, "flint": -20.0}
# 朝向：绕模型竖轴（Y）转多少度才把「该看的那一面」给镜头（相机/灯光都不动）。
# wood 的端面年轮朝 ±X，不转只看到两个棕色纸箱；fiber 的绳箍是横板，正对读成横杆。
TURN = {"wood": 30.0, "flint": 75.0, "fiber": 45.0}
# 扫参用：--turn / --roll 覆盖本次渲染的全部件（只用于选角度，不进最终参数）
TURN_OVERRIDE = arg("--turn", "")
ROLL_OVERRIDE = arg("--roll", "")

# 外部 GLB 源（feet 4 件）：--glb-map <feet_map.json> 时按 item_id 导入 GLB 渲染。
# 只有显式给 --glb-map 才生效，默认 55 件走建模分支，绝不被这批覆盖。
# feet 比腿甲（0.97）再小一档：鞋是六部位里最贴地的件。
FEET_REL = 0.96
GLB_MAP = {}
_gm = arg("--glb-map", "")
if _gm:
    _gd = arg("--glb-dir", os.path.dirname(os.path.abspath(_gm)))
    for _it in json.load(open(_gm, encoding="utf-8"))["items"]:
        GLB_MAP[_it["item_id"]] = os.path.join(_gd, _it["source_glb"])


def build_glb_objs(path):
    """导入外部 GLB 作为图标源：材质/顶点色原样带入，只借用本文件的相机与布光。"""
    bpy.ops.import_scene.gltf(filepath=path)
    objs = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    if not objs:
        raise RuntimeError("GLB 里没有网格: " + path)
    # glTF 导入会给物体挂 +90°X 的轴向修正；取景/取景都按 matrix_world 算，无需另纠
    bpy.context.view_layer.update()
    return objs, FEET_REL



def build_objs(key):
    if key in GLB_MAP:
        return build_glb_objs(GLB_MAP[key])
    if key in ARMOR_KEYS:
        return armor_objs(key)
    rel = REL.get(key, 1.0)
    if key in TOOLS:
        stem, fn, flag = CM.MODELS[key]
        b = Q.QB()
        fn(b) if flag is None else fn(b, flag)
        objs = [Q.build(stem, b)]
        if key == "torch":
            fb = Q.QB()
            CM.build_torch_flame(fb)
            objs.append(Q.build("TorchFlame", fb))
        return objs, rel
    fn = II.ITEMS[key]
    b = Q.QB()
    fn(b)
    return [Q.build("item_" + key, b)], rel


def main():
    if ONLY:
        keys = ONLY
    elif GLB_MAP:
        keys = list(GLB_MAP.keys())
    else:
        keys = TOOLS + ITEMS_3D + ARMOR_KEYS
    log = []
    for k in keys:
        reset_scene()
        try:
            objs, rel = build_objs(k)
        except Exception as exc:
            print("[FAIL]", k, exc)
            raise
        info = render_icon(objs, os.path.join(RAWDIR, k + ".png"), rel,
                           roll=float(ROLL_OVERRIDE) if ROLL_OVERRIDE else ROLL.get(k, 0.0),
                           turn=float(TURN_OVERRIDE) if TURN_OVERRIDE else TURN.get(k, 0.0))
        info["id"] = k
        info["rel"] = rel
        info["tris"] = int(sum(len(o.data.polygons) * 2 for o in objs))
        log.append(info)
        print("[icon] %-20s tris=%-5d fill=%.3f" % (k, info["tris"], info["target_fill"]))
    with open(os.path.join(RAWDIR, "_log.json"), "w") as f:
        json.dump(log, f, ensure_ascii=False, indent=1)
    print("[done] icons=", len(keys), "raw=", RAWDIR)


if __name__ == "__main__":
    main()
