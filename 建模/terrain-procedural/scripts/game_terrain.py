"""地形设计验证 — 三层地形 · 异世界饥荒描边风 · 纯 bpy 管线。

仅验证地形形态本身，不含树/草/岩石等素材：
  生活层：平坦台地（顶面平整，叠加建造网格验证可建性）
  冒险层：台阶化高台地 + 垂直断崖 + 土坡坡道 + 无坡道的孤立岩台
  水  体：沙岸 / 浅水 / 深水分层
  布景层：不规则低模远山（雾色空气透视，无描边，纯天际线）

运行
====
    blender --background --factory-startup --python game_terrain.py -- 11 \
        --render "../previews/terrain.png" [--export "../exports/terrain.glb"]

种子画廊（批量验证 + 缩略图浏览）
====
    blender --background --factory-startup --python game_terrain.py -- \
        --gallery 24 [--out "../previews/gallery"]
"""

import json
import math
import os
import random
import sys
import time

import bpy
import bmesh
from mathutils import Vector

# ================================================================ 材质

def make_mat(name, color, rough=0.9, emission=None, emission_strength=0.0,
             unlit=False):
    if len(color) == 3:
        color = (*color, 1.0)
    if emission is not None and len(emission) == 3:
        emission = (*emission, 1.0)
    m = bpy.data.materials.get(name) or bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    if unlit:
        # 恒定色：不受任何光照，做远山空气透视剪影
        for n in list(nt.nodes):
            nt.nodes.remove(n)
        em = nt.nodes.new("ShaderNodeEmission")
        out = nt.nodes.new("ShaderNodeOutputMaterial")
        em.inputs["Color"].default_value = color
        em.inputs["Strength"].default_value = 1.0
        nt.links.new(em.outputs["Emission"], out.inputs["Surface"])
        return m
    bsdf = nt.nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = color
    bsdf.inputs["Roughness"].default_value = rough
    if emission is not None:
        bsdf.inputs["Emission Color"].default_value = emission
        bsdf.inputs["Emission Strength"].default_value = emission_strength
    return m


def build_materials():
    mats = dict(
        grass=make_mat("TER_Grass", (0.37, 0.40, 0.26), 0.95),
        grass_high=make_mat("TER_GrassHigh", (0.34, 0.38, 0.27), 0.95),
        soil=make_mat("TER_Soil", (0.43, 0.33, 0.22), 0.98),
        soil_deep=make_mat("TER_SoilDeep", (0.34, 0.26, 0.19), 1.0),
        sand=make_mat("TER_Sand", (0.63, 0.56, 0.41), 0.95),
        water_shallow=make_mat("TER_WaterShallow", (0.22, 0.43, 0.48), 0.6),
        water_deep=make_mat("TER_WaterDeep", (0.10, 0.22, 0.32), 0.6),
        # 远山：纯 unlit 雾色，不受太阳打亮，做空气透视剪影
        mountain=make_mat("TER_Mountain", (0.40, 0.46, 0.54), unlit=True),
        mountain_far=make_mat("TER_MountainFar", (0.56, 0.60, 0.67),
                              unlit=True),
        path=make_mat("TER_Path", (0.56, 0.47, 0.30), 0.95),
        grid=make_mat("TER_Grid", (0.15, 0.12, 0.08, 1.0), 1.0),
    )
    outline = make_mat("TER_Outline", (0.025, 0.022, 0.02, 1.0), 1.0,
                       emission=(0.025, 0.022, 0.02, 1.0), emission_strength=1.0)
    outline.use_backface_culling = True
    mats["outline"] = outline
    return mats


# ================================================================ 场景清理

def clear_scene():
    for obj in list(bpy.data.objects):
        bpy.data.objects.remove(obj, do_unlink=True)
    for coll in (bpy.data.meshes, bpy.data.curves, bpy.data.materials,
                 bpy.data.lights, bpy.data.cameras):
        for block in list(coll):
            coll.remove(block)


# ================================================================ 几何工具

def _new_obj(name, verts, faces, mat_groups):
    """mat_groups: [(mat, [face_tuple...]), ...] 按 faces 追加顺序分组。"""
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(verts, [], faces)
    mesh.update()
    fi = 0
    for mat, flist in mat_groups:
        slot = len(mesh.materials)
        mesh.materials.append(mat)
        for _ in flist:
            mesh.polygons[fi].material_index = slot
            fi += 1
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    return obj


def outline_ring(rng, r, n, jitter, rot=0.0):
    """不规则水平多边形轮廓（逆时针）。"""
    pts = []
    for i in range(n):
        a = rot + 2.0 * math.pi * i / n + rng.uniform(-1, 1) * math.pi / n * jitter
        rr = r * rng.uniform(1.0 - jitter, 1.0 + jitter)
        pts.append((math.cos(a) * rr, math.sin(a) * rr))
    return pts


def add_hull(obj, outline_mat, width):
    """通用 Inverted Hull：支持对象已有多个材质槽，描边壳追加到末槽。"""
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    bm.normal_update()
    verts = [v.co.copy() for v in bm.verts]
    n = len(verts)
    hull_verts = [v.co.copy() + v.normal.copy() * width for v in bm.verts]
    faces = [[v.index for v in f.verts] for f in bm.faces]
    hull_faces = [list(reversed(f)) for f in faces]
    bm.free()

    mesh = bpy.data.meshes.new(obj.data.name + "_h")
    mesh.from_pydata(verts + hull_verts, [],
                     faces + [tuple(i + n for i in f) for f in hull_faces])
    mesh.update()
    for m in obj.data.materials:
        mesh.materials.append(m)
    slot = len(mesh.materials)
    mesh.materials.append(outline_mat)
    for i in range(len(faces), len(mesh.polygons)):
        mesh.polygons[i].material_index = slot

    old = obj.data
    obj.data = mesh
    if old.users == 0:
        bpy.data.meshes.remove(old)
    return obj


# ================================================================ 地形构件

def plateau(name, rng, cx, cy, r, top_z, base_z, top_mat, side_mat,
            n=28, jitter=0.10, rot=0.0):
    """台阶化台地：水平顶面（平整可建）+ 垂直断崖侧壁。"""
    ring = outline_ring(rng, r, n, jitter, rot)
    verts, top_f, side_f = [], [], []
    for x, y in ring:
        verts.append((x, y, top_z))
    for x, y in ring:
        verts.append((x, y, base_z))
    ctop = len(verts)
    verts.append((0.0, 0.0, top_z))
    for i in range(n):
        j = (i + 1) % n
        top_f.append((ctop, i, j))
        # 外侧法线绕序
        side_f.append((i, i + n, j + n, j))
    obj = _new_obj(name, verts, top_f + side_f,
                   [(top_mat, top_f), (side_mat, side_f)])
    obj.location = (cx, cy, 0.0)
    return obj


def ramp(name, cx, cy, angle, length, width, z0, z1, top_mat, side_mat):
    """楔形土坡：连接两级台地，斜面可行走。

    angle 为坡道上行方向（从低端指向高端）。
    """
    ca, sa = math.cos(angle), math.sin(angle)

    def wp(lx, ly, z):
        return (cx + lx * ca - ly * sa, cy + lx * sa + ly * ca, z)

    w = width * 0.5
    verts = [
        wp(0, -w, z0), wp(0, w, z0),          # 0,1 低端顶
        wp(length, -w, z1), wp(length, w, z1),  # 2,3 高端顶
        wp(0, -w, z0 - 0.1), wp(0, w, z0 - 0.1),  # 4,5 低端底
        wp(length, -w, z1 - 0.6), wp(length, w, z1 - 0.6),  # 6,7 高端底
    ]
    top = [(0, 2, 3, 1)]
    side_l = [(0, 4, 6, 2)]
    side_r = [(1, 3, 7, 5)]
    low = [(0, 1, 5, 4)]
    high = [(2, 6, 7, 3)]
    bottom = [(4, 6, 7, 5)]
    groups = [(top_mat, top), (side_mat, side_l + side_r + low + high + bottom)]
    return _new_obj(name, verts, top + side_l + side_r + low + high + bottom,
                    groups)


def disc(name, rng, cx, cy, r, z, mat, n=40, jitter=0.0, rot=0.0):
    """水平贴片圆盘（沙岸/水面用，靠微小高差避免互插闪烁）。"""
    ring = outline_ring(rng, r, n, jitter, rot)
    return disc_from_ring(name, ring, 1.0, z, mat, cx, cy)


def disc_from_ring(name, ring, scale, z, mat, cx=0.0, cy=0.0):
    """同一轮廓嵌套缩放（保证沙岸/浅水/深水边缘宽度均匀、无星芒尖角）。"""
    verts = [(x * scale + cx, y * scale + cy, z) for x, y in ring]
    n = len(ring)
    center = len(verts)
    verts.append((cx, cy, z))
    faces = [(center, i, (i + 1) % n) for i in range(n)]
    return _new_obj(name, verts, faces, [(mat, faces)])


def mountain(name, rng, cx, cy, r, h, mat, n=9, jitter=0.22, rot=0.0):
    """布景层低模远山：底环 + 错缝中脊环 + 偏顶，崎岖山脊剪影（无描边）。"""
    n2 = max(6, n - 2)
    base = outline_ring(rng, r, n, jitter, rot)
    mid = outline_ring(rng, r * rng.uniform(0.34, 0.48), n2,
                       jitter * 0.9, rot + math.pi / n)
    mx, my = rng.uniform(-r * 0.10, r * 0.10), rng.uniform(-r * 0.10, r * 0.10)
    zmid = h * rng.uniform(0.62, 0.74)

    verts = [(x, y, -0.5) for x, y in base]
    i_mid = len(verts)
    for x, y in mid:
        verts.append((x + mx, y + my, zmid))
    apex = len(verts)
    verts.append((mx + rng.uniform(-r * 0.18, r * 0.18),
                  my + rng.uniform(-r * 0.18, r * 0.18),
                  h * rng.uniform(0.95, 1.06)))
    faces = []
    # 底环 → 中脊环（两环顶点数不同，做扇形桥接）
    for i in range(n):
        j = (i + 1) % n
        a = i_mid + int(i * n2 / n)
        b = i_mid + int((i + 1) * n2 / n) % n2
        if a == b:
            faces.append((i, j, a))
        else:
            faces.append((i, j, b, a))
    # 中脊环 → 偏顶
    for k in range(n2):
        faces.append((i_mid + k, i_mid + (k + 1) % n2, apex))
    obj = _new_obj(name, verts, faces, [(mat, faces)])
    obj.location = (cx, cy, 0.0)
    obj.visible_shadow = False   # 远山不向场景投阴影
    return obj


def build_grid(cx, cy, size, cell, z, mat):
    """生活层建造网格（2m 一格的扁条带），验证平整顶面网格摆放。"""
    verts, faces = [], []
    half = size * 0.5
    bw = 0.15
    lines = int(round(size / cell)) + 1

    def strip(x0, y0, x1, y1):
        idx = len(verts)
        verts.extend([(x0, y0, z), (x1, y1, z), (x1, y1, z - 0.01),
                      (x0, y0, z - 0.01)])
        faces.append((idx, idx + 1, idx + 2, idx + 3))

    for i in range(lines):
        t = -half + i * cell
        strip(t - bw, -half, t + bw, half)   # 纵向条
        strip(-half, t - bw, half, t + bw)   # 横向条
    obj = _new_obj("TER_BuildGrid", verts, faces, [(mat, faces)])
    obj.location = (cx, cy, 0.0)
    return obj


# ================================================================ 相机灯光

def setup_world():
    w = bpy.context.scene.world or bpy.data.worlds.new("TER_World")
    bpy.context.scene.world = w
    w.use_nodes = True
    nt = w.node_tree
    bg = nt.nodes.get("Background")
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.elements[0].position = 0.0
    ramp.color_ramp.elements[0].color = (0.48, 0.58, 0.74, 1.0)
    ramp.color_ramp.elements[1].position = 1.0
    ramp.color_ramp.elements[1].color = (0.90, 0.85, 0.76, 1.0)
    tex = nt.nodes.new("ShaderNodeTexGradient")
    coord = nt.nodes.new("ShaderNodeTexCoord")
    mapping = nt.nodes.new("ShaderNodeMapping")
    nt.links.new(coord.outputs["Generated"], mapping.inputs["Vector"])
    nt.links.new(mapping.outputs["Vector"], tex.inputs["Vector"])
    nt.links.new(tex.outputs["Color"], ramp.inputs["Fac"])
    nt.links.new(ramp.outputs["Color"], bg.inputs[0])
    bg.inputs[1].default_value = 1.0


def add_camera(name, loc, target, lens=40.0):
    cam_data = bpy.data.cameras.new(name)
    cam_data.lens = lens
    cam_data.clip_start = 0.1
    cam_data.clip_end = 1000.0
    cam = bpy.data.objects.new(name, cam_data)
    bpy.context.scene.collection.objects.link(cam)
    cam.location = loc
    cam.rotation_euler = (Vector(target) - Vector(loc)).to_track_quat(
        '-Z', 'Y').to_euler()
    return cam


def setup_lights():
    sun_data = bpy.data.lights.new("TER_Sun", type="SUN")
    sun_data.energy = 3.6
    sun_data.color = (1.0, 0.92, 0.78)
    sun_data.angle = math.radians(8)
    sun = bpy.data.objects.new("TER_Sun", sun_data)
    sun.rotation_euler = (math.radians(38), 0.0, math.radians(40))
    bpy.context.scene.collection.objects.link(sun)

    fill_data = bpy.data.lights.new("TER_Fill", type="SUN")
    fill_data.energy = 1.0
    fill_data.color = (0.65, 0.76, 1.0)
    fill = bpy.data.objects.new("TER_Fill", fill_data)
    fill.rotation_euler = (math.radians(55), 0.0, math.radians(-140))
    bpy.context.scene.collection.objects.link(fill)


def render(path, cam, res=(1000, 720)):
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    sc = bpy.context.scene
    sc.camera = cam
    engines = [i.identifier for i in
               bpy.types.RenderSettings.bl_rna.properties["engine"].enum_items]
    sc.render.engine = ("BLENDER_EEVEE_NEXT" if "BLENDER_EEVEE_NEXT" in engines
                        else "BLENDER_EEVEE")
    sc.render.resolution_x, sc.render.resolution_y = res
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)
    print(f"[terrain] rendered {path}")


# ================================================================ 布局生成

BASE_R = 44.0   # 基底大平原半径


def ramp_blocked(layout, own_cl, x, y, width):
    """坡道低端落点是否撞上湖 / 其他台地 / 孤立岩台。"""
    for lk in layout["lakes"]:
        if math.hypot(x - lk["cx"], y - lk["cy"]) < lk["r"] * 1.22 + width * 0.5:
            return True
    for c in layout["clusters"]:
        if c is own_cl:
            continue
        lv0 = c["levels"][0]
        if math.hypot(x - lv0["cx"], y - lv0["cy"]) < lv0["r"] + width * 0.5:
            return True
    for iso in layout["isolated"]:
        if math.hypot(x - iso["cx"], y - iso["cy"]) < iso["r"] + width * 0.5:
            return True
    return False


def place_ramp(rng, layout, cl, k):
    """为簇内第 k 级台地找一条贴崖外壁坡道；失败返回 None。

    k=0：向基底平原外侧下台，缓坡，落点避开湖/他簇/孤立岩台。
    k>0：朝支撑台地中心一侧下台（支撑顶面太小，向外必悬空），
         坡长用射线-圆求交按顶面可用空间钳制，允许较陡（约18~29°）。
    """
    lv = cl["levels"][k]
    rise = lv["top_z"] - lv["base_z"]
    width = max(2.6, min(4.2, lv["r"] * 0.36))
    inset = 0.3   # 高端齐缘顶仅嵌 0.3m 防缝，不穿入台地实体
    for _ in range(14):
        if k == 0:
            a = rng.uniform(0, 2 * math.pi)
            length = rise * rng.uniform(3.8, 4.6)
            hx = lv["cx"] + math.cos(a) * (lv["r"] - inset)
            hy = lv["cy"] + math.sin(a) * (lv["r"] - inset)
            lx = hx + math.cos(a) * length
            ly = hy + math.sin(a) * length
            if math.hypot(lx, ly) + width * 0.5 > layout["base_r"] - 2:
                continue
            if ramp_blocked(layout, cl, lx, ly, width):
                continue
        else:
            # 上级台地坡道：支撑顶面被本级台地占去中心，只剩环形"阳台"，"
            # 径向直坡必超界。改沿台地边缘切线/弦向环绕下台（山道式），
            # 扫描高点侧向 × 旋转角 ±65°~115°，取顶面内最长可用弦。"
            sup = cl["levels"][k - 1]
            ox, oy = lv["cx"] - sup["cx"], lv["cy"] - sup["cy"]
            d = math.hypot(ox, oy)
            u_off = (ox / d, oy / d) if d > 1e-3 else (1.0, 0.0)
            r_in = lv["r"] - inset
            lim = sup["r"] * 0.85 - width * 0.5
            best = None
            for side in (1.0, -1.0):
                hx = lv["cx"] + u_off[0] * r_in * side
                hy = lv["cy"] + u_off[1] * r_in * side
                hxs, hys = hx - sup["cx"], hy - sup["cy"]
                h2 = hxs * hxs + hys * hys
                if h2 >= lim * lim:
                    continue
                for sgn in (1, -1):
                    for deg in range(65, 116, 5):
                        t = math.radians(deg * sgn)
                        ca, sa = math.cos(t), math.sin(t)
                        ux = u_off[0] * ca - u_off[1] * sa
                        uy = u_off[0] * sa + u_off[1] * ca
                        # 坡道直线不得切入本级台地（距 lv 心 ≥ r_in-0.35）
                        cross = abs(u_off[0] * uy - u_off[1] * ux)
                        if cross * r_in < r_in - 0.35:
                            continue
                        proj = -(hxs * ux + hys * uy)
                        disc = proj * proj - h2 + lim * lim
                        if disc <= 0:
                            continue
                        max_t = proj + math.sqrt(disc)
                        if best is None or max_t > best[0]:
                            best = (max_t, hx, hy, ux, uy)
            if best is None:
                return None
            max_t, hx, hy, ux, uy = best
            length = min(rise * rng.uniform(2.8, 3.4), max_t * 0.95)
            if length < rise * 1.8:   # 太陡不像土坡
                return None
            lx = hx + ux * length
            ly = hy + uy * length
            if ramp_blocked(layout, cl, lx, ly, width):
                return None
            return {"lx": lx, "ly": ly, "ang": math.atan2(uy, ux),
                    "length": length, "width": width,
                    "z0": lv["base_z"], "z1": lv["top_z"]}
        return {"lx": lx, "ly": ly, "ang": a + math.pi, "length": length,
                "width": width, "z0": lv["base_z"], "z1": lv["top_z"]}
    return None


def pick_build_site(layout):
    """出生区建造网格放最大可建平地（叙事锚点），返回 {cx,cy,size}。"""
    rng = random.Random(12345)   # 采样固定，同一布局结果可复现
    best, best_clear = (0.0, 0.0), 0.0
    for _ in range(240):
        a = rng.uniform(0, 2 * math.pi)
        d = rng.uniform(0, 30)
        x, y = math.cos(a) * d, math.sin(a) * d
        clear = layout["base_r"] - 2 - math.hypot(x, y)
        for lk in layout["lakes"]:
            clear = min(clear, math.hypot(x - lk["cx"], y - lk["cy"])
                        - lk["r"] * 1.22)
        for c in layout["clusters"]:
            lv0 = c["levels"][0]
            clear = min(clear, math.hypot(x - lv0["cx"], y - lv0["cy"])
                        - lv0["r"] * 1.1)
        for iso in layout["isolated"]:
            clear = min(clear, math.hypot(x - iso["cx"], y - iso["cy"])
                        - iso["r"] * 1.1)
        if clear > best_clear:
            best_clear, best = clear, (x, y)
    return {"cx": round(best[0], 1), "cy": round(best[1], 1),
            "size": round(max(0.0, min(12.0, best_clear * 2 - 1.0)), 1)}


def generate_layout(rng):
    """宏观布局随种子生成：台地簇 / 湖 / 孤立岩台 / 远山环 / 建造网格。

    约束：台地簇间、湖与台地间保持最小间距；远山避开相机扇区。
    """
    layout = {"base_r": BASE_R, "clusters": [], "lakes": [],
              "isolated": [], "mountains": [], "build_grid": None}

    # ---- 台地簇：1~3 簇，每簇 1~3 级 ----
    n_clusters = rng.randint(1, 3)
    tries = 0
    while len(layout["clusters"]) < n_clusters and tries < 80:
        tries += 1
        ang = rng.uniform(0, 2 * math.pi)
        d = rng.uniform(9, 24)
        cx, cy = math.cos(ang) * d, math.sin(ang) * d
        r0 = rng.uniform(8.5, 12.5)
        if any(math.hypot(cx - c["levels"][0]["cx"],
                          cy - c["levels"][0]["cy"])
               < r0 + c["levels"][0]["r"] + 6 for c in layout["clusters"]):
            continue
        levels = []
        lx, ly, z, r = cx, cy, 0.0, r0
        for k in range(rng.randint(1, 3)):
            base_z = z
            top_z = z + rng.uniform(1.5, 1.9)
            if k:
                # 上级台地中心可偏移，但须完整落在下级顶面内
                off_max = max(0.0, (levels[-1]["r"] - r) * 0.55)
                a = rng.uniform(0, 2 * math.pi)
                off = rng.uniform(0, off_max)
                lx = levels[-1]["cx"] + math.cos(a) * off
                ly = levels[-1]["cy"] + math.sin(a) * off
            levels.append({"cx": lx, "cy": ly, "r": r,
                           "base_z": round(base_z, 2),
                           "top_z": round(top_z, 2)})
            z, r = top_z, r * rng.uniform(0.5, 0.62)
        layout["clusters"].append({"levels": levels, "ramps": []})

    # ---- 湖：1~2 个 ----
    n_lakes = rng.randint(1, 2)
    tries = 0
    while len(layout["lakes"]) < n_lakes and tries < 80:
        tries += 1
        r = rng.uniform(6.0, 10.5)
        ang = rng.uniform(0, 2 * math.pi)
        d = rng.uniform(0, 22)
        cx, cy = math.cos(ang) * d, math.sin(ang) * d
        ok = d + r * 1.22 < BASE_R - 2
        for c in layout["clusters"]:
            lv0 = c["levels"][0]
            if math.hypot(cx - lv0["cx"], cy - lv0["cy"]) \
                    < r * 1.22 + lv0["r"] + 3:
                ok = False
        for lk in layout["lakes"]:
            if math.hypot(cx - lk["cx"], cy - lk["cy"]) \
                    < (r + lk["r"]) * 1.22 + 4:
                ok = False
        if ok:
            layout["lakes"].append({"cx": cx, "cy": cy, "r": r})

    # ---- 孤立岩台：60% 概率 1 个（无坡道冒险点） ----
    if rng.random() < 0.6:
        tries = 0
        while tries < 40:
            tries += 1
            r = rng.uniform(4.0, 6.5)
            ang = rng.uniform(0, 2 * math.pi)
            d = rng.uniform(12, 30)
            cx, cy = math.cos(ang) * d, math.sin(ang) * d
            ok = d + r < BASE_R - 2
            for c in layout["clusters"]:
                lv0 = c["levels"][0]
                if math.hypot(cx - lv0["cx"], cy - lv0["cy"]) \
                        < r + lv0["r"] + 3:
                    ok = False
            for lk in layout["lakes"]:
                if math.hypot(cx - lk["cx"], cy - lk["cy"]) \
                        < r + lk["r"] * 1.22 + 3:
                    ok = False
            if ok:
                layout["isolated"].append({"cx": cx, "cy": cy, "r": r,
                                           "h": rng.uniform(2.0, 3.4)})
                break

    # ---- 坡道：每级台地一条 ----
    for cl in layout["clusters"]:
        for k in range(len(cl["levels"])):
            rp = place_ramp(rng, layout, cl, k)
            if rp:
                cl["ramps"].append(rp)

    # ---- 远山环：避开相机扇区，-35°~215° 弧线分布 ----
    n_mt = rng.randint(6, 9)
    for i in range(n_mt):
        a = math.radians(-35 + 250 * i / max(1, n_mt - 1)) \
            + rng.uniform(-0.12, 0.12)
        far = rng.random() < 0.45
        d = rng.uniform(60, 76) if far else rng.uniform(48, 58)
        layout["mountains"].append({
            "cx": math.cos(a) * d, "cy": math.sin(a) * d,
            "r": rng.uniform(11, 22),
            "h": rng.uniform(8, 19) * (1.25 if far else 1.0),
            "far": far, "n": rng.randint(8, 11), "rot": rng.uniform(0, 3)})

    layout["build_grid"] = pick_build_site(layout)
    return layout


# ================================================================ 布局验证

def inside_any(layout, x, y):
    for lk in layout["lakes"]:
        if math.hypot(x - lk["cx"], y - lk["cy"]) < lk["r"] * 1.22:
            return True
    for c in layout["clusters"]:
        lv0 = c["levels"][0]
        if math.hypot(x - lv0["cx"], y - lv0["cy"]) < lv0["r"] * 1.08:
            return True
    for iso in layout["isolated"]:
        if math.hypot(x - iso["cx"], y - iso["cy"]) < iso["r"] * 1.08:
            return True
    return False


def validate(layout):
    """体检一个布局，返回指标 dict（合格线见返回值末尾）。"""
    base_area = math.pi * layout["base_r"] ** 2
    water_ratio = sum(math.pi * (lk["r"] * 1.22) ** 2
                      for lk in layout["lakes"]) / base_area

    rng = random.Random(777)   # 采样固定，跨种子可比
    free = total = 0
    for _ in range(1500):
        a = rng.uniform(0, 2 * math.pi)
        d = math.sqrt(rng.uniform(0, 1)) * (layout["base_r"] - 1)
        total += 1
        if not inside_any(layout, math.cos(a) * d, math.sin(a) * d):
            free += 1
    buildable = free / total

    violations = 0
    lv0s = [c["levels"][0] for c in layout["clusters"]]
    for i in range(len(lv0s)):
        for j in range(i + 1, len(lv0s)):
            if math.hypot(lv0s[i]["cx"] - lv0s[j]["cx"],
                          lv0s[i]["cy"] - lv0s[j]["cy"]) \
                    < lv0s[i]["r"] + lv0s[j]["r"] + 4:
                violations += 1
    for lk in layout["lakes"]:
        for v in lv0s:
            if math.hypot(lk["cx"] - v["cx"], lk["cy"] - v["cy"]) \
                    < lk["r"] * 1.22 + v["r"] + 2:
                violations += 1
    for i in range(len(layout["lakes"])):
        for j in range(i + 1, len(layout["lakes"])):
            a, b = layout["lakes"][i], layout["lakes"][j]
            if math.hypot(a["cx"] - b["cx"], a["cy"] - b["cy"]) \
                    < (a["r"] + b["r"]) * 1.22 + 2:
                violations += 1

    needed = sum(len(c["levels"]) for c in layout["clusters"])
    placed = sum(len(c["ramps"]) for c in layout["clusters"])
    grid = layout["build_grid"]["size"]
    ok = (buildable >= 0.55 and water_ratio <= 0.18 and violations == 0
          and placed == needed and grid >= 8.0)
    return {"pass": ok, "buildable": round(buildable, 3),
            "water": round(water_ratio, 3),
            "clusters": len(layout["clusters"]), "plateaus": needed,
            "ramps": f"{placed}/{needed}", "ramps_ok": placed == needed,
            "violations": violations, "grid": grid}


# ================================================================ 世界建造

def build_world(rng, mats, layout):
    """按布局 dict 建造全部地形构件。"""
    # 布景层：远山（无描边、雾色）
    for i, m in enumerate(layout["mountains"]):
        mountain(f"TER_Mt{i}", rng, m["cx"], m["cy"], m["r"], m["h"],
                 mats["mountain_far" if m["far"] else "mountain"],
                 n=m["n"], rot=m["rot"])

    # 生活层：基底大平原
    base = plateau("TER_Base", rng, 0, 0, layout["base_r"], 0.0, -4.0,
                   mats["grass"], mats["soil_deep"], n=64, jitter=0.04)
    add_hull(base, mats["outline"], 0.14)

    # 冒险层：台地簇 + 坡道
    for ci, cl in enumerate(layout["clusters"]):
        for li, lv in enumerate(cl["levels"]):
            n = max(20, int(lv["r"] * 2.6))
            p = plateau(f"TER_C{ci}L{li}", rng, lv["cx"], lv["cy"], lv["r"],
                        lv["top_z"], lv["base_z"], mats["grass_high"],
                        mats["soil"], n=n, jitter=0.10,
                        rot=rng.uniform(0, 3))
            add_hull(p, mats["outline"], 0.13)
        for ri, rp in enumerate(cl["ramps"]):
            obj = ramp(f"TER_C{ci}R{ri}", rp["lx"], rp["ly"], rp["ang"],
                       rp["length"], rp["width"], rp["z0"], rp["z1"],
                       mats["path"], mats["soil"])
            add_hull(obj, mats["outline"], 0.1)

    # 孤立岩台
    for ii, iso in enumerate(layout["isolated"]):
        p = plateau(f"TER_Iso{ii}", rng, iso["cx"], iso["cy"], iso["r"],
                    iso["h"], 0.0, mats["grass_high"], mats["soil_deep"],
                    n=22, jitter=0.16, rot=rng.uniform(0, 3))
        add_hull(p, mats["outline"], 0.13)

    # 水体：同一轮廓嵌套的沙岸 / 浅水 / 深水
    for li, lk in enumerate(layout["lakes"]):
        ring = outline_ring(rng, lk["r"], 42, 0.10, rot=rng.uniform(0, 3))
        disc_from_ring(f"TER_Sand{li}", ring, 1.22, 0.02, mats["sand"],
                       lk["cx"], lk["cy"])
        disc_from_ring(f"TER_WaterS{li}", ring, 1.0, 0.05,
                       mats["water_shallow"], lk["cx"], lk["cy"])
        disc_from_ring(f"TER_WaterD{li}", ring, 0.5, 0.07,
                       mats["water_deep"], lk["cx"], lk["cy"])

    # 出生区建造网格
    g = layout["build_grid"]
    if g and g["size"] >= 2.0:
        build_grid(g["cx"], g["cy"], g["size"], 2.0, 0.05, mats["grid"])


# ================================================================ 主流程

def build(seed, render_path=None, export_path=None):
    t0 = time.time()
    rng = random.Random(seed)
    print(f"[terrain] seed={seed}")
    clear_scene()
    mats = build_materials()
    setup_world()
    setup_lights()
    layout = generate_layout(rng)
    build_world(rng, mats, layout)
    print("[metrics] " + json.dumps({"seed": seed, **validate(layout)},
                                    ensure_ascii=False))

    if render_path:
        cam_iso = add_camera("TER_CamIso", (31, -37, 24), (-1, 2, 1.2),
                             lens=36.0)
        cam_wide = add_camera("TER_CamWide", (0, -62, 50), (0, 3, 0.0),
                              lens=42.0)
        base_dir = os.path.dirname(os.path.abspath(render_path))
        base_name = os.path.splitext(os.path.basename(render_path))[0]
        render(os.path.join(base_dir, base_name + "_iso.png"), cam_iso)
        render(os.path.join(base_dir, base_name + "_wide.png"), cam_wide)

    if export_path:
        for obj in list(bpy.context.scene.objects):
            if obj.type in ("CAMERA", "LIGHT"):
                bpy.data.objects.remove(obj, do_unlink=True)
        os.makedirs(os.path.dirname(os.path.abspath(export_path)),
                    exist_ok=True)
        bpy.ops.export_scene.gltf(
            filepath=export_path, export_format="GLB",
            export_apply=True, use_selection=False)
        print(f"[terrain] exported {export_path}")

    print(f"[terrain] done in {time.time() - t0:.1f}s")


# ================================================================ 种子画廊

GALLERY_CSS = """
body{margin:0;background:#161512;color:#e8e2d4;padding:24px;
font:14px/1.5 "Segoe UI",sans-serif}
h1{font-size:20px;margin:0 0 4px}
.summary{color:#9a917e;margin-bottom:20px}
.grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(300px,1fr));
gap:16px}
.card{background:#23211c;border:1px solid #3a362c;border-radius:8px;
overflow:hidden}
.card img{width:100%;display:block;cursor:zoom-in}
.card.bad{border-color:#6b2f26}
.info{padding:10px 12px}
.info b{font-size:15px}
.badge{float:right;padding:1px 10px;border-radius:10px;font-size:12px}
.ok .badge{background:#3d5a2e;color:#cfe8b4}
.bad .badge{background:#6b2f26;color:#f0b7ab}
table{width:100%;border-collapse:collapse;margin-top:6px}
td{padding:1px 0;color:#b8b0a0}
td+td{text-align:right;color:#e8e2d4}
h2{font-size:16px;margin:26px 0 12px;color:#c9bfa8}
"""


def gallery_card(m):
    badge = '<span class="badge">合格</span>' if m["pass"] \
        else '<span class="badge">不合格</span>'
    cls = "ok" if m["pass"] else "bad"
    img = f'seed_{m["seed"]:03d}.png'
    return (
        f'<div class="card {cls}">'
        f'<a href="{img}" target="_blank"><img src="{img}" loading="lazy"></a>'
        f'<div class="info"><b>种子 {m["seed"]}</b>{badge}<table>'
        f'<tr><td>可建平地</td><td>{m["buildable"]:.0%}</td></tr>'
        f'<tr><td>水域占比</td><td>{m["water"]:.0%}</td></tr>'
        f'<tr><td>台地簇 / 台地</td>'
        f'<td>{m["clusters"]} / {m["plateaus"]}</td></tr>'
        f'<tr><td>坡道连通</td><td>{m["ramps"]}</td></tr>'
        f'<tr><td>间距违规</td><td>{m["violations"]}</td></tr>'
        f'<tr><td>出生区网格</td><td>{m["grid"]:.0f} m</td></tr>'
        f'</table></div></div>')


def write_gallery_html(results, out_dir):
    ok = [m for m in results if m["pass"]]
    bad = [m for m in results if not m["pass"]]
    sections = ""
    if ok:
        sections += (f'<h2>合格（{len(ok)}）</h2><div class="grid">'
                     + "".join(gallery_card(m) for m in ok) + "</div>")
    if bad:
        sections += (f'<h2>不合格（{len(bad)}）</h2><div class="grid">'
                     + "".join(gallery_card(m) for m in bad) + "</div>")
    html = ("<!DOCTYPE html><html lang=\"zh-CN\"><head><meta charset=\"utf-8\">"
            "<title>地形种子画廊</title><style>" + GALLERY_CSS + "</style>"
            "</head><body><h1>地形种子画廊</h1>"
            f'<div class="summary">{len(results)} 个种子 · {len(ok)} 合格 · '
            f'{len(bad)} 不合格 — 点击缩略图放大</div>'
            + sections + "</body></html>")
    path = os.path.join(out_dir, "gallery.html")
    with open(path, "w", encoding="utf-8") as f:
        f.write(html)
    print(f"[gallery] wrote {path}")


def run_gallery(n, out_dir):
    """单进程批量：逐种子重建场景、渲小图、收集指标、生成 HTML 画廊。"""
    os.makedirs(out_dir, exist_ok=True)
    results = []
    for i in range(n):
        seed = i + 1
        t0 = time.time()
        rng = random.Random(seed)
        clear_scene()
        mats = build_materials()
        setup_world()
        setup_lights()
        layout = generate_layout(rng)
        build_world(rng, mats, layout)
        m = {"seed": seed, **validate(layout)}
        results.append(m)
        cam = add_camera("TER_CamIso", (31, -37, 24), (-1, 2, 1.2), lens=36.0)
        render(os.path.join(out_dir, f"seed_{seed:03d}.png"), cam,
               res=(512, 384))
        print(f"[gallery] seed={seed} "
              f"{'PASS' if m['pass'] else 'FAIL'} "
              f"buildable={m['buildable']:.0%} water={m['water']:.0%} "
              f"ramps={m['ramps']} viol={m['violations']} "
              f"({time.time() - t0:.1f}s)")
    with open(os.path.join(out_dir, "metrics.json"), "w",
              encoding="utf-8") as f:
        json.dump(results, f, ensure_ascii=False, indent=1)
    write_gallery_html(results, out_dir)
    passed = sum(1 for m in results if m["pass"])
    print(f"[gallery] done: {passed}/{n} passed")


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    seed, render_path, export_path = 11, None, None
    gallery_n, out_dir = None, None
    i = 0
    while i < len(argv):
        a = argv[i]
        if a == "--render" and i + 1 < len(argv):
            render_path, i = argv[i + 1], i + 2
        elif a == "--export" and i + 1 < len(argv):
            export_path, i = argv[i + 1], i + 2
        elif a == "--gallery" and i + 1 < len(argv):
            gallery_n, i = int(argv[i + 1]), i + 2
        elif a == "--out" and i + 1 < len(argv):
            out_dir, i = argv[i + 1], i + 2
        elif a == "--seed" and i + 1 < len(argv):
            seed, i = int(argv[i + 1]), i + 2
        else:
            seed, i = int(a), i + 1
    if gallery_n:
        if not out_dir:
            out_dir = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                   "..", "previews", "gallery")
        run_gallery(gallery_n, os.path.abspath(out_dir))
    else:
        build(seed, render_path=render_path, export_path=export_path)


if __name__ == "__main__":
    main()
