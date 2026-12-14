"""针叶树 5 个设计变体（测试资产，不改动正式资产/游戏代码）。

用法：
  blender.exe --background --factory-startup --python _conifer_variants.py

输出：
  D:\\游戏\\_shots\\conifer\\v1.glb ... v5.glb
  D:\\游戏\\_shots\\conifer_row.png  （5 棵并排，3/4 视角）
  D:\\游戏\\_shots\\conifer_sil.png  （低角度逆光剪影）

约束：纯四边形 / 逐面顶点色 / 平直着色 / 无 UV / 无贴图；
      一个结构面一个色块；明度只用 0.72 / 1.00 / 1.14 三档；脚底 y=0。
"""
import sys, os, math, random
import bpy
from mathutils import Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import quad_lib as Q

OUT_DIR = r"D:\游戏\_shots\conifer"
PNG_ROW = r"D:\游戏\_shots\conifer_row.png"
PNG_SIL = r"D:\游戏\_shots\conifer_sil.png"
os.makedirs(OUT_DIR, exist_ok=True)

# ── 与 build_quad_set.py 完全相同的色板（不改色，只做变体对比）──────────
C_BARK_D = Q.hexc("#33291F")
C_BARK = Q.hexc("#57422F")
C_LEAF_D = Q.hexc("#27463A")
C_LEAF = Q.hexc("#3C6B4C")
C_LEAF_L = Q.hexc("#64975C")

D, F, L = 0.72, 1.00, 1.14


def sh(c, k):
    return tuple(min(1.0, x * k) for x in c)


def _slab(b, cx, cz, y0, y1, r0, r1, yaw, col, dx=0.0, dz=0.0):
    """同 build_quad_set.slab：带旋向的矩形台（树干用），上下分档。"""
    cs, sn = math.cos(yaw), math.sin(yaw)

    def ring(y, a, ox, oz):
        return [b.v(cx + ox + cs * pa * a - sn * pc * a,
                    y,
                    cz + oz + sn * pa * a + cs * pc * a)
                for (pa, pc) in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
    lo, hi = ring(y0, r0, 0.0, 0.0), ring(y1, r1, dx, dz)
    for i in range(4):
        j = (i + 1) % 4
        b.quad(lo[i], hi[i], hi[j], lo[j],
               sh(col, 0.74 if i == 1 else (1.16 if i == 3 else F)))
    b.quad(lo[0], lo[3], lo[2], lo[1], sh(col, 0.50))
    b.quad(hi[0], hi[1], hi[2], hi[3], sh(col, 1.26))


def _trunk(b, H, r_bot=0.30):
    """V1 同款树干：4 段收分 + 深浅相间竖条，只到 H。"""
    trunk = [(-0.42, H * 0.22, r_bot, r_bot * 0.80),
             (H * 0.22, H * 0.51, r_bot * 0.80, r_bot * 0.53),
             (H * 0.51, H * 0.81, r_bot * 0.53, r_bot * 0.20),
             (H * 0.81, H, r_bot * 0.20, r_bot * 0.10)]
    for i, (y0, y1, r0, r1) in enumerate(trunk):
        _slab(b, 0.04 * i, -0.03 * i, y0, y1, r0, r1, 0.10, C_BARK_D)
        _slab(b, 0.04 * i + 0.05, -0.03 * i, y0 + 0.1, y1 - 0.15,
              r0 * 0.62, r1 * 0.62, 0.10 + 0.785 * (i % 2) + i * 0.3,
              sh(C_BARK, 1.06 if i % 2 else 0.92), dx=0.02)


# ══════════════════════════════════════════════════════════════════
# V1 现状对照：结构与色完全照搬 build_tree_conifer（seed=17）
# ══════════════════════════════════════════════════════════════════
def build_v1(seed=17):
    rng = random.Random(seed)
    b = Q.QB()
    H = 10.1
    trunk = [(-0.42, 2.2, 0.30, 0.24), (2.2, 5.2, 0.24, 0.16),
             (5.2, 8.2, 0.16, 0.06), (8.2, H, 0.06, 0.03)]
    for i, (y0, y1, r0, r1) in enumerate(trunk):
        _slab(b, 0.04 * i, -0.03 * i, y0, y1, r0, r1, 0.10, C_BARK_D)
        _slab(b, 0.04 * i + 0.05, -0.03 * i, y0 + 0.1, y1 - 0.15,
              r0 * 0.62, r1 * 0.62, 0.10 + 0.785 * (i % 2) + i * 0.3,
              sh(C_BARK, 1.06 if i % 2 else 0.92), dx=0.02)
    _slab(b, 0.05, 0.0, 3.4, 4.3, 0.09, 0.05, 2.2, sh(C_BARK, 1.10), dx=1.0, dz=0.30)
    _slab(b, 0.09, 0.02, 5.6, 6.3, 0.07, 0.04, 4.1, sh(C_BARK, 1.10), dx=-0.85, dz=0.22)
    layers = [(2.3, 2.55, 2.62), (4.4, 2.15, 2.30), (6.2, 1.55, 1.72),
              (8.3, 0.75, 1.00)]
    for li, (cy, r_in, r_out) in enumerate(layers):
        n = 7 + li * 2
        col = sh(C_LEAF_D, 0.95 + (cy / H) * 0.34)
        for k in range(n):
            a = math.tau * k / n + li * 0.55 + rng.uniform(-0.10, 0.10)
            ca, sa = math.cos(a), math.sin(a)
            rad = r_out * rng.uniform(0.92, 1.06)
            droop = rng.uniform(0.22, 0.40)
            hw = rng.uniform(0.10, 0.16)
            mid = r_in + (rad - r_in) * 0.55
            b.beam((ca * r_in * 0.30, cy + 0.10, sa * r_in * 0.30),
                   (ca * mid, cy + 0.02, sa * mid), hw, sh(col, 1.04))
            b.beam((ca * mid, cy + 0.02, sa * mid),
                   (ca * rad, cy - droop, sa * rad), hw * 0.78, sh(col, 0.92))
            b.beam((ca * rad, cy - droop, sa * rad),
                   (ca * (rad + 0.30), cy - droop - 0.12,
                    sa * (rad + 0.30)), hw * 0.40, sh(col, 1.20))
            if k % 2 == 0:
                a2 = a + rng.uniform(0.35, 0.7) * (1 if k % 4 else -1)
                c2, s2 = math.cos(a2), math.sin(a2)
                r2 = mid * rng.uniform(0.55, 0.75)
                b.beam((ca * mid, cy + 0.02, sa * mid),
                       (c2 * r2, cy - droop * 0.6, s2 * r2), hw * 0.55, sh(col, 0.98))
    b.weld(1e-4)
    return b, H


# ══════════════════════════════════════════════════════════════════
# 露干测试：树干统一改成「根盘 + 逐段交替树皮」，A/B/C 只改露干高度
# ══════════════════════════════════════════════════════════════════
def _trunk_v2(b, H, r_bot=0.34, r_top=0.16):
    """树干：底 0.34 收到 0.16；根盘外扩 1.35×、高 0.25 m 压进地面；
    树皮按高度分段、C_BARK_D / C_BARK 交替，每段一整色；顶梢 0.55 m 收尖，
    避免树冠上方露出一截平头树桩。"""
    _slab(b, 0.0, 0.0, -0.06, 0.20, r_bot * 1.35, r_bot * 1.05, 0.10, C_BARK_D)
    top_cut = H - 0.55

    def r_at(y):
        if y <= top_cut:
            return r_bot + (r_top - r_bot) * (y / top_cut)
        return r_top + (0.06 - r_top) * ((y - top_cut) / 0.55)

    cuts = [0.20, H * 0.24, H * 0.48, H * 0.72, top_cut, H]
    for i in range(5):
        y0, y1 = cuts[i], cuts[i + 1]
        _slab(b, 0.0, 0.0, y0, y1, r_at(y0), r_at(y1), 0.0,
              C_BARK_D if i % 2 == 0 else C_BARK)


# ══════════════════════════════════════════════════════════════════
# V2 密层锥：8 层 / 每层 9~11 根 / 粗枝 + 大下垂，层间竖向搭接
# reveal = 露干高度；整条叶层带上移、最下层枝条缩短，总高 9.6 / 冠幅 5.4 不变
# ══════════════════════════════════════════════════════════════════
def build_v2(reveal=1.2, seed=202):
    rng = random.Random(seed)
    b = Q.QB()
    H = 9.6
    _trunk_v2(b, H)

    y_bot = reveal + 0.35
    y_top = 8.85
    step = (y_top - y_bot) / 7.0
    r_base = [0.55 + 2.05 * (1.0 - li / 7.0) ** 0.92 for li in range(8)]
    if reveal > 1.5:
        # 叶层带压紧后，把最下两层重排：底枝缩短、次层撑住 5.4 m 冠幅
        radii = [r_base[0] * 0.88, r_base[1] * 1.12] + r_base[2:]
    else:
        radii = r_base
    bands = [C_LEAF_D] * 3 + [C_LEAF] * 3 + [C_LEAF_L] * 2

    for li in range(8):
        cy = y_bot + li * step
        r_out = radii[li]
        n = 11 - li // 3
        base = bands[li]
        for k in range(n):
            a = math.tau * k / n + li * 0.47 + rng.uniform(-0.09, 0.09)
            ca, sa = math.cos(a), math.sin(a)
            rad = r_out * rng.uniform(0.94, 1.06)
            droop = rng.uniform(0.25, 0.40)
            hw = rng.uniform(0.16, 0.22)
            mid = rad * 0.48
            # 枝基抬一点、枝梢压下去 → 层与层在竖向上互相搭接
            b.beam((ca * 0.10, cy + 0.26, sa * 0.10),
                   (ca * mid, cy + 0.06, sa * mid), hw, sh(base, F))
            b.beam((ca * mid, cy + 0.06, sa * mid),
                   (ca * rad, cy - droop, sa * rad), hw * 0.82, sh(base, L))

    # 顶尖：一撮小枝把锥尖收住
    for k in range(5):
        a = math.tau * k / 5 + 0.3
        ca, sa = math.cos(a), math.sin(a)
        b.beam((ca * 0.05, 9.0, sa * 0.05), (ca * 0.34, 8.62, sa * 0.34),
               0.14, sh(C_LEAF_L, F))
    b.weld(1e-4)
    return b, H


# ══════════════════════════════════════════════════════════════════
# V3 实心锥台：6 段八棱台，段间 0.06 m 外扩叠瓦，三档色
# ══════════════════════════════════════════════════════════════════
def _oct(b, y, r, rot):
    return [b.v(math.cos(rot + i * math.pi * 0.25) * r, y,
                math.sin(rot + i * math.pi * 0.25) * r) for i in range(8)]


_SUN_H = (0.587, 0.810)   # 太阳水平方向（模型 x, z），与 preview_set 的 36° 方位一致


def _side_k(i, rot):
    phi = rot + (i + 0.5) * math.pi * 0.25
    d = math.cos(phi) * _SUN_H[0] + math.sin(phi) * _SUN_H[1]
    return L if d > 0.55 else (F if d > -0.20 else D)


def _cap(b, y, r, rot, col, up=True):
    """八边形封顶：中心 + 每 2 条边一片，4 个四边形铺满，不留三角面。"""
    o = _oct(b, y, r, rot)
    c = b.v(0, y, 0)
    for q in range(4):
        i0, i1, i2 = (2 * q) % 8, (2 * q + 1) % 8, (2 * q + 2) % 8
        if up:
            b.quad(c, o[i2], o[i1], o[i0], col)
        else:
            b.quad(c, o[i0], o[i1], o[i2], col)


def _cone_stack(b, ys, rs, bands):
    """八棱锥台叠瓦：每段底环外扩 0.06 造檐口；段侧按朝向分三档明度。"""
    rot = math.pi / 8.0
    for si in range(len(ys) - 1):
        y0, y1 = ys[si], ys[si + 1]
        r0, r1 = rs[si], rs[si + 1]
        lip = 0.06 if si > 0 else 0.0
        lo = _oct(b, y0, r0 + lip, rot)
        hi = _oct(b, y1, r1, rot)
        base = bands[si]
        for i in range(8):
            j = (i + 1) % 8
            b.quad(lo[i], hi[i], hi[j], lo[j], sh(base, _side_k(i, rot)))
        if lip:
            inner = _oct(b, y0, r0, rot)
            for i in range(8):
                j = (i + 1) % 8
                b.quad(inner[i], lo[i], lo[j], inner[j], sh(base, D))
    _cap(b, ys[-1], rs[-1], rot, sh(C_LEAF_L, L), up=True)
    _cap(b, ys[0], rs[0], rot, sh(bands[0], D), up=False)


def build_v3(seed=303):
    b = Q.QB()
    H = 10.0
    _trunk(b, H, 0.42)
    ys = [1.00, 2.52, 4.03, 5.52, 7.02, 8.50, 10.00]
    rs = [2.50, 2.13, 1.78, 1.42, 1.06, 0.70, 0.35]
    bands = [C_LEAF_D, C_LEAF_D, C_LEAF, C_LEAF, C_LEAF_L, C_LEAF_L]
    _cone_stack(b, ys, rs, bands)
    b.weld(1e-4)
    return b, H


# ══════════════════════════════════════════════════════════════════
# V4 云杉窄冠：H=8.5 / 冠幅 3.2 / 7 层 × 7 根 Y 形分叉枝 / 下垂 0.45
# 本轮：露干 2.0 m，叶层带整体上移，总高不变
# ══════════════════════════════════════════════════════════════════
def build_v4(reveal=2.0, seed=404):
    rng = random.Random(seed)
    b = Q.QB()
    H = 8.5
    _trunk_v2(b, H, 0.30, 0.14)
    y_bot = reveal + 0.35
    step = (7.78 - y_bot) / 6.0
    bands = [C_LEAF_D, C_LEAF_D, C_LEAF, C_LEAF, C_LEAF, C_LEAF_L, C_LEAF_L]
    for li in range(7):
        cy = y_bot + li * step
        t = li / 6.0
        r_out = 0.40 + 1.20 * (1.0 - t) ** 0.90
        base = bands[li]
        for k in range(7):
            a = math.tau * k / 7 + li * 0.62 + rng.uniform(-0.08, 0.08)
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
                       (c2 * tipr, cy - droop, s2 * tipr),
                       0.12, sh(base, L))
    for k in range(5):
        a = math.tau * k / 5 + 0.2
        ca, sa = math.cos(a), math.sin(a)
        b.beam((ca * 0.04, 8.05, sa * 0.04), (ca * 0.30, 7.70, sa * 0.30),
               0.11, sh(C_LEAF_L, F))
    b.weld(1e-4)
    return b, H


# ══════════════════════════════════════════════════════════════════
# V5 折中：下 3 段实心锥台（1.0~5.5）+ 上 4 层密枝（5.5~9.4）
# ══════════════════════════════════════════════════════════════════
def build_v5(seed=505):
    rng = random.Random(seed)
    b = Q.QB()
    H = 9.4
    _trunk(b, H, 0.42)
    _cone_stack(b, [1.00, 2.50, 4.00, 5.50], [2.50, 2.08, 1.70, 1.32],
                [C_LEAF_D, C_LEAF_D, C_LEAF])

    tucks = [(5.45, 1.85, 9), (6.45, 1.55, 9), (7.45, 1.20, 9), (8.42, 0.80, 9)]
    bands = [C_LEAF, C_LEAF, C_LEAF_L, C_LEAF_L]
    for li, (cy, r_out, n) in enumerate(tucks):
        base = bands[li]
        for k in range(n):
            a = math.tau * k / n + li * 0.5 + rng.uniform(-0.08, 0.08)
            ca, sa = math.cos(a), math.sin(a)
            rad = r_out * rng.uniform(0.94, 1.06)
            droop = rng.uniform(0.24, 0.36)
            hw = rng.uniform(0.15, 0.20)
            mid = rad * 0.48
            b.beam((ca * 0.10, cy + 0.22, sa * 0.10),
                   (ca * mid, cy + 0.05, sa * mid), hw, sh(base, F))
            b.beam((ca * mid, cy + 0.05, sa * mid),
                   (ca * rad, cy - droop, sa * rad), hw * 0.82, sh(base, L))
    for k in range(5):
        a = math.tau * k / 5 + 0.15
        ca, sa = math.cos(a), math.sin(a)
        b.beam((ca * 0.04, 9.05, sa * 0.04), (ca * 0.30, 8.72, sa * 0.30),
               0.12, sh(C_LEAF_L, F))
    b.weld(1e-4)
    return b, H


# ══════════════════════════════════════════════════════════════════
# 场景 / 相机 / 渲染
# ══════════════════════════════════════════════════════════════════
def _clear(all_objects=False):
    for o in list(bpy.data.objects):
        if all_objects or o.name.startswith(("Cam", "Sun", "SilBack", "SilFloor",
                                              "PrevGround")):
            bpy.data.objects.remove(o, do_unlink=True)


def _world(col, strength):
    w = bpy.data.worlds.get("W")
    if w is None:
        w = bpy.data.worlds.new("W")
    bpy.context.scene.world = w
    w.use_nodes = True
    bg = w.node_tree.nodes["Background"]
    bg.inputs[0].default_value = (col[0], col[1], col[2], 1)
    bg.inputs[1].default_value = strength


def _sun():
    sd = bpy.data.lights.new("Sun", type='SUN')
    sd.energy = 3.6
    sd.angle = math.radians(3.0)
    sd.color = (1.0, 0.96, 0.90)
    so = bpy.data.objects.new("Sun", sd)
    bpy.context.scene.collection.objects.link(so)
    so.rotation_euler = (math.radians(52), 0, math.radians(36))
    return so


def _cam(target, dist, yaw_deg, elev_deg, lens=32.0):
    cam = bpy.data.objects.new("Cam", bpy.data.cameras.new("Cam"))
    bpy.context.scene.collection.objects.link(cam)
    bpy.context.scene.camera = cam
    cam.data.lens = lens
    el, ang = math.radians(elev_deg), math.radians(yaw_deg)
    cam.location = (target[0] + dist * math.cos(el) * math.sin(ang),
                    target[1] - dist * math.cos(el) * math.cos(ang),
                    target[2] + dist * math.sin(el))
    cam.rotation_euler = (Vector(target) - cam.location).to_track_quat('-Z', 'Y').to_euler()
    return cam


def _plane(name, loc, sx, sy, col, emit=False, facing=None):
    bpy.ops.mesh.primitive_plane_add(size=1.0, location=loc)
    ob = bpy.context.object
    ob.name = name
    ob.scale = (sx, sy, 1)
    if emit:
        m = bpy.data.materials.new(name)
        m.use_nodes = True
        nt = m.node_tree
        nt.nodes.clear()
        out = nt.nodes.new("ShaderNodeOutputMaterial")
        em = nt.nodes.new("ShaderNodeEmission")
        em.inputs["Color"].default_value = (col[0], col[1], col[2], 1)
        em.inputs["Strength"].default_value = 1.0
        nt.links.new(em.outputs[0], out.inputs["Surface"])
    else:
        m = bpy.data.materials.new(name)
        m.use_nodes = True
        bsdf = m.node_tree.nodes["Principled BSDF"]
        bsdf.inputs["Base Color"].default_value = (col[0], col[1], col[2], 1)
        bsdf.inputs["Roughness"].default_value = 1.0
    if facing is not None:
        ob.rotation_euler = (Vector(facing) - Vector(loc)).to_track_quat('Z', 'Y').to_euler()
    ob.data.materials.append(m)
    return ob


def _render(path):
    sc = bpy.context.scene
    sc.render.resolution_x, sc.render.resolution_y = 1920, 1080
    sc.render.resolution_percentage = 100
    sc.render.image_settings.file_format = 'PNG'
    sc.render.film_transparent = False
    for eng in ("BLENDER_EEVEE_NEXT", "BLENDER_EEVEE", "CYCLES"):
        try:
            sc.render.engine = eng
            break
        except Exception:
            continue
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)
    print(f"[render] {path}")


def render_row(path):
    _clear()
    _world((0.30, 0.32, 0.36), 0.55)    # 与 preview_set.py 一致
    _sun()                              # 52° / 36°，3.6 W
    _plane("PrevGround", (0, 0, -0.004), 300, 300, (0.10, 0.11, 0.10))
    _cam((0, 0, 4.70), 30.0, 16.0, 12.0, 32.0)
    _render(path)


def render_sil(path):
    _clear()
    # 逆光剪影：只留环境微亮，树正面压黑；天空/地面用同一套配色做纯色背景板
    _world((0.30, 0.32, 0.36), 0.05)
    _sun()
    cam = _cam((0, 0, 4.60), 30.0, 196.0, 5.0, 32.0)
    back = Vector(cam.location) + (Vector((0, 0, 4.0)) - Vector(cam.location)) * 1.8
    _plane("SilBack", tuple(back), 140, 70, (0.78, 0.82, 0.88), emit=True,
           facing=tuple(cam.location))
    _plane("SilFloor", (0, 0, -0.002), 400, 400, (0.24, 0.26, 0.24), emit=True)
    _render(path)


def render_trunk_row(path):
    """A/B/C/V4 一排：距离 28 m、仰角 12°，灯光/天空/地面同上一轮。"""
    _clear()
    _world((0.30, 0.32, 0.36), 0.55)
    _sun()
    _plane("PrevGround", (0, 0, -0.004), 300, 300, (0.10, 0.11, 0.10))
    _cam((0, 0, 4.70), 28.0, 16.0, 12.0, 34.0)
    _render(path)


def render_eye(path):
    """站在 B / C 中间，1.7 m 视高、距中点 9 m、平视。"""
    _clear()
    _world((0.30, 0.32, 0.36), 0.55)
    _sun()
    _plane("PrevGround", (0, 0, -0.004), 300, 300, (0.10, 0.11, 0.10))
    _cam((0, 0, 1.70), 9.0, 0.0, 0.0, 30.0)
    _render(path)


# ══════════════════════════════════════════════════════════════════
# 主流程（本轮：露干三档 + 窄冠 V4）
# ══════════════════════════════════════════════════════════════════
_clear(all_objects=True)
MAT = Q.qmat("QuadVCOL", rough=0.94)

PNG_TROW = r"D:\游戏\_shots\conifer_trunk_row.png"
PNG_TEYE = r"D:\游戏\_shots\conifer_trunk_eye.png"

BUILDERS = [("A 露干1.2", lambda: build_v2(1.2)),
            ("B 露干2.2", lambda: build_v2(2.2)),
            ("C 露干3.0", lambda: build_v2(3.0)),
            ("V4 露干2.0", lambda: build_v4(2.0))]

made = []
print("=" * 78)
for key, fn in BUILDERS:
    b, H = fn()
    qn = len(b.q)
    xs = [p[0] for p in b.pos]
    hs = [p[2] for p in b.pos]     # b.pos = (x, -z, y_height)
    zs = [p[1] for p in b.pos]
    w, d = max(xs) - min(xs), max(zs) - min(zs)
    ymin, ymax = min(hs), max(hs)
    print(f"[{key}] tris={qn * 2:5d} quads={qn:4d} verts={len(b.pos):5d} "
          f"size W×H×D = {w:.2f}×{ymax - ymin:.2f}×{d:.2f}  "
          f"foot_y={ymin:+.2f} top={ymax:.2f}")
    ob = Q.build(f"qt_conifer_{key.split()[0]}", b, MAT)
    made.append((key, ob))
print("=" * 78)

# 间距 6 m，左→右：A B C V4
for i, (key, ob) in enumerate(made):
    ob.location = ((i - 1.5) * 6.0, 0.0, 0.0)

render_trunk_row(PNG_TROW)
render_eye(PNG_TEYE)

print("[order] 左→右：A(1.2) B(2.2) C(3.0) V4(2.0)")
print(f"[done] png={PNG_TROW} ; {PNG_TEYE}")
