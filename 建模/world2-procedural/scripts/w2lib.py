# -*- coding: utf-8 -*-
"""w2lib — 柔和多面体构建库（峡谷梯田部落世界）

设计约束（沿用本工程既有铁律）：
  * 纯手写顶点，禁用 Subdivision Surface / Boolean / Triangulate
  * 全部四边形面（4 顶点环），三角化交给 Godot
  * 顶点色写 COLOR_0，FLOAT_COLOR / CORNER（per-loop，对齐逐面颜色）
  * 全部 Shade Flat（use_smooth=False），关 Auto Smooth
  * 材质必须 use_backface_culling=True（否则 GLB doubleSided -> Godot CULL_DISABLED）

「柔和」来自三处，不靠细分：
  1. 低段数曲面（球 rings=5..7 / segs=8..12，锥 segs=8..10）
  2. 面明度按法线做天光梯度（QB.shade），硬边靠明度档读出来而不是靠描边
  3. 相邻形体互相咬合（球嵌球、锥穿锥），消掉直棱拼接感
"""

import bpy
import bmesh
import math
import os
import random

TAU = math.pi * 2.0


def hexc(h, mul=1.0):
    """sRGB 十六进制 -> 线性 RGB（Godot/Blender 顶点色都要线性）"""
    h = h.lstrip('#')
    out = []
    for i in range(3):
        c = int(h[i * 2:i * 2 + 2], 16) / 255.0
        c = c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4
        out.append(max(0.0, min(1.0, c * mul)))
    return tuple(out)


def mixcol(a, b, t):
    t = max(0.0, min(1.0, t))
    return (a[0] + (b[0] - a[0]) * t,
            a[1] + (b[1] - a[1]) * t,
            a[2] + (b[2] - a[2]) * t)


def sh(c, k):
    return (max(0.0, min(1.0, c[0] * k)),
            max(0.0, min(1.0, c[1] * k)),
            max(0.0, min(1.0, c[2] * k)))


class QB(object):
    """四边形批处理。建模坐标：x 向右、y 向上、z 向观察者（前方 +z）。"""

    def __init__(self):
        self.pos = []
        self.q = []          # 每项 [i0,i1,i2,i3, color]

    # ---------- 基础 ----------
    def v(self, x, y, z):
        # Blender 是 Z-up：把建模的 (x, 高 y, 深 z) 写成 (x, -z, y)
        self.pos.append((x, -z, y))
        return len(self.pos) - 1

    def _v3(self, p):
        return self.v(p[0], p[1], p[2])

    def quad(self, a, b, c, d, col):
        self.q.append([a, b, c, d, col])

    def _mark(self):
        return len(self.q)

    # ---------- 基础体 ----------
    def qbox(self, x0, y0, z0, x1, y1, z1, col, top=None, bot=None):
        """轴对齐箱（6 面）。top/bot 可单独给顶/底色（读湿土、阴影）。"""
        p = {}
        for sx in (0, 1):
            for sy in (0, 1):
                for sz in (0, 1):
                    p[(sx, sy, sz)] = self.v(
                        x1 if sx else x0,
                        y1 if sy else y0,
                        z1 if sz else z0)
        top = top or col
        bot = bot or sh(col, 0.82)
        self.quad(p[(0, 1, 1)], p[(1, 1, 1)], p[(1, 1, 0)], p[(0, 1, 0)], top)   # +y
        self.quad(p[(0, 0, 0)], p[(1, 0, 0)], p[(1, 0, 1)], p[(0, 0, 1)], bot)   # -y
        self.quad(p[(0, 0, 1)], p[(1, 0, 1)], p[(1, 1, 1)], p[(0, 1, 1)], col)   # +z
        self.quad(p[(1, 0, 0)], p[(0, 0, 0)], p[(0, 1, 0)], p[(1, 1, 0)], col)   # -z
        self.quad(p[(1, 0, 1)], p[(1, 0, 0)], p[(1, 1, 0)], p[(1, 1, 1)], col)   # +x
        self.quad(p[(0, 0, 0)], p[(0, 0, 1)], p[(0, 1, 1)], p[(0, 1, 0)], col)   # -x

    def sball(self, center, radius, rng=None, rings=5, segs=10, squash=1.0,
              amp=0.14, col=None, col_top=None, col_bot=None, phase=0.0):
        """棱面球（UV 球，四边形网格）。半径按噪声起伏 -> 读作柔和石/冠/土丘。"""
        cx, cy, cz = center
        rng = rng or random.Random(7)
        rings = max(3, int(rings))
        segs = max(6, int(segs))
        # 预先算每个 (ring, seg) 的半径扰动，保证相邻面共享顶点 -> 不裂
        rad = []
        for i in range(rings + 1):
            row = []
            for j in range(segs):
                row.append(1.0 + amp * (rng.random() * 2.0 - 1.0))
            rad.append(row)

        grid = []
        for i in range(rings + 1):
            t = float(i) / rings
            phi = math.pi * t                      # 0=顶  pi=底
            sy = math.cos(phi)
            sr = math.sin(phi)
            row = []
            for j in range(segs):
                a = TAU * float(j) / segs + phase
                r = radius * rad[i][j]
                x = cx + math.cos(a) * sr * r
                z = cz + math.sin(a) * sr * r
                y = cy + sy * r * squash
                row.append(self.v(x, y, z))
            grid.append(row)

        if col is None:
            col = hexc('#8A8A94')
        ct = col_top or sh(col, 1.16)
        cb = col_bot or sh(col, 0.62)

        for i in range(rings):
            t0 = float(i) / rings
            t1 = float(i + 1) / rings
            c = mixcol(ct, cb, (t0 + t1) * 0.5)
            for j in range(segs):
                j2 = (j + 1) % segs
                a = grid[i][j]
                b = grid[i][j2]
                cc = grid[i + 1][j2]
                d = grid[i + 1][j]
                if i == 0:
                    # 顶环退化：用极顶点
                    self.quad(a, b, cc, d, c)
                elif i == rings - 1:
                    self.quad(a, b, cc, d, c)
                else:
                    self.quad(a, b, cc, d, c)

    def cone(self, center, r0, r1, y0, y1, segs=9, col=None, rng=None,
             cap_top=True, cap_bot=True, noise=0.0):
        """截锥/锥（segments 边）。r1=0 时顶收敛到一点（用 4 顶点退化面保证四边形）。"""
        cx, cy, cz = center if len(center) == 3 else (center[0], 0.0, center[1])
        rng = rng or random.Random(3)
        segs = max(6, int(segs))
        col = col or hexc('#8A8A94')

        ring0 = []
        ring1 = []
        for j in range(segs):
            a = TAU * float(j) / segs
            n0 = 1.0 + (rng.random() * 2.0 - 1.0) * noise
            n1 = 1.0 + (rng.random() * 2.0 - 1.0) * noise
            ring0.append(self.v(cx + math.cos(a) * r0 * n0, cy + y0,
                                cz + math.sin(a) * r0 * n0))
            ring1.append(self.v(cx + math.cos(a) * r1 * n1, cy + y1,
                                cz + math.sin(a) * r1 * n1))

        base = col
        for j in range(segs):
            j2 = (j + 1) % segs
            c = sh(base, 0.86 + 0.16 * (j % 3) / 2.0)
            self.quad(ring0[j], ring0[j2], ring1[j2], ring1[j], c)

        if cap_bot:
            cbot = self.v(cx, cy + y0, cz)
            for j in range(segs):
                j2 = (j + 1) % segs
                # 三角退化四边形（重复末点）：保持纯四边形拓扑
                self.quad(ring0[j2], ring0[j], cbot, cbot, sh(base, 0.62))
        if cap_top and r1 > 1e-4:
            ctop = self.v(cx, cy + y1, cz)
            for j in range(segs):
                j2 = (j + 1) % segs
                self.quad(ring1[j], ring1[j2], ctop, ctop, sh(base, 1.12))

    def arc_roof(self, cx, cz, half_w, half_d, y_eave, y_ridge,
                 col, segs=7, thick=0.10, ridge_along='x', overhang=0.0,
                 rng=None, taper=0.72, gable=True):
        """弧面双坡顶：沿屋脊方向的圆弧剖面（segs 段折线近似）。
        ridge_along='x' 表示屋脊沿 x 轴，坡向 ±z。"""
        rng = rng or random.Random(11)
        segs = max(3, int(segs))
        hw = half_w + overhang
        hd = half_d + overhang
        rise = y_ridge - y_eave

        def surface(t):
            """t in [-1,1] 沿坡向的参数，返回 (offset, y)。圆弧 y = y_ridge - rise*t^2"""
            off = t * hd
            y = y_ridge - rise * (t * t)
            # 弧面向外撑一点，读作"柔"
            return off, y

        rows = []
        for i in range(segs + 1):
            t = -1.0 + 2.0 * i / segs
            rows.append(t)

        # 上表面
        top_ids = {}
        bot_ids = {}
        for ti, t in enumerate(rows):
            off, y = surface(t)
            nx, ny = 0.0, 1.0
            for s in (0, 1):
                xx = (-hw if s == 0 else hw) if ridge_along == 'x' else (
                    cx + 0.0)
                if ridge_along == 'x':
                    p = (xx, y, cz + off)
                else:
                    p = (cx + off, y, (cz - hw) if s == 0 else (cz + hw))
                top_ids[(ti, s)] = self.v(*p)
                # 底面（厚壳）
                p2 = (p[0], p[1] - thick, p[2])
                bot_ids[(ti, s)] = self.v(*p2)

        ct = col
        cb = sh(col, 0.58)
        for ti in range(segs):
            for s in range(1):
                a = top_ids[(ti, 0)]
                b = top_ids[(ti, 1)]
                c = top_ids[(ti + 1, 1)]
                d = top_ids[(ti + 1, 0)]
                # 沿坡向的明度：越靠檐越亮（受天光）
                t0 = rows[ti]
                k = 1.06 - 0.10 * abs(t0)
                self.quad(a, b, c, d, sh(ct, k))
                # 下表面（反绕向）
                a2 = bot_ids[(ti, 0)]
                b2 = bot_ids[(ti, 1)]
                c2 = bot_ids[(ti + 1, 1)]
                d2 = bot_ids[(ti + 1, 0)]
                self.quad(d2, c2, b2, a2, cb)

        # 两个檐口封边
        for ti in (0, segs):
            a = top_ids[(ti, 0)]
            b = top_ids[(ti, 1)]
            a2 = bot_ids[(ti, 0)]
            b2 = bot_ids[(ti, 1)]
            if ti == 0:
                self.quad(a, a2, b2, b, sh(col, 0.74))
            else:
                self.quad(b, b2, a2, a, sh(col, 0.74))

        # 山墙面（坡向两端的三角形 -> 用 4 顶点退化四边形）
        if gable:
            for ti, flip in ((0, False), (segs, True)):
                y = surface(rows[ti])[1]
                if ridge_along == 'x':
                    # 山墙在 ±x 端
                    for sx in (-1, 1):
                        x = cx + sx * hw
                        p0 = self.v(x, y_eave, cz - hd)
                        p1 = self.v(x, y_eave, cz + hd)
                        p2 = self.v(x, y, cz)
                        if sx < 0:
                            self.quad(p0, p1, p2, p2, sh(col, 0.66))
                        else:
                            self.quad(p1, p0, p2, p2, sh(col, 0.66))

    def lathe(self, profile, segs=10, col=None, cx=0.0, cy=0.0, cz=0.0,
              rng=None, noise=0.0, cap_top=True, cap_bot=False):
        """旋转体：profile = [(r, y), ...] 由下到上。用于陶罐/柱基/圆屋墙。"""
        rng = rng or random.Random(5)
        segs = max(6, int(segs))
        col = col or hexc('#8A8A94')
        rings = []
        for (r, y) in profile:
            row = []
            for j in range(segs):
                a = TAU * float(j) / segs
                n = 1.0 + (rng.random() * 2.0 - 1.0) * noise
                row.append(self.v(cx + math.cos(a) * r * n, cy + y,
                                  cz + math.sin(a) * r * n))
            rings.append(row)

        for i in range(len(rings) - 1):
            for j in range(segs):
                j2 = (j + 1) % segs
                k = 0.88 + 0.14 * ((j + i) % 3) / 2.0
                self.quad(rings[i][j], rings[i][j2], rings[i + 1][j2],
                          rings[i + 1][j], sh(col, k))

        if cap_bot:
            c0 = self.v(cx, cy + profile[0][1], cz)
            for j in range(segs):
                j2 = (j + 1) % segs
                self.quad(rings[0][j2], rings[0][j], c0, c0, sh(col, 0.6))
        if cap_top:
            cn = self.v(cx, cy + profile[-1][1], cz)
            for j in range(segs):
                j2 = (j + 1) % segs
                self.quad(rings[-1][j], rings[-1][j2], cn, cn, sh(col, 1.10))

    def tube(self, pts, radii, sides=6, col=None, rng=None, taper_col=True):
        """沿折线扫掠的管（树干、藤、树根）。pts 为建模坐标三元组。"""
        rng = rng or random.Random(9)
        sides = max(4, int(sides))
        col = col or hexc('#6A5138')
        rings = []
        for i, p in enumerate(pts):
            r = radii[i] if i < len(radii) else radii[-1]
            # 切线
            if i == 0:
                d = (pts[1][0] - p[0], pts[1][1] - p[1], pts[1][2] - p[2])
            elif i == len(pts) - 1:
                d = (p[0] - pts[i - 1][0], p[1] - pts[i - 1][1],
                     p[2] - pts[i - 1][2])
            else:
                d = (pts[i + 1][0] - pts[i - 1][0], pts[i + 1][1] - pts[i - 1][1],
                     pts[i + 1][2] - pts[i - 1][2])
            ln = math.sqrt(d[0] ** 2 + d[1] ** 2 + d[2] ** 2) or 1.0
            d = (d[0] / ln, d[1] / ln, d[2] / ln)
            # 任取正交基
            up = (0.0, 1.0, 0.0)
            if abs(d[1]) > 0.9:
                up = (1.0, 0.0, 0.0)
            ux = (d[1] * up[2] - d[2] * up[1], d[2] * up[0] - d[0] * up[2],
                  d[0] * up[1] - d[1] * up[0])
            un = math.sqrt(ux[0] ** 2 + ux[1] ** 2 + ux[2] ** 2) or 1.0
            ux = (ux[0] / un, ux[1] / un, ux[2] / un)
            uy = (d[1] * ux[2] - d[2] * ux[1], d[2] * ux[0] - d[0] * ux[2],
                  d[0] * ux[1] - d[1] * ux[0])
            row = []
            for j in range(sides):
                a = TAU * float(j) / sides
                row.append(self.v(
                    p[0] + (ux[0] * math.cos(a) + uy[0] * math.sin(a)) * r,
                    p[1] + (ux[1] * math.cos(a) + uy[1] * math.sin(a)) * r,
                    p[2] + (ux[2] * math.cos(a) + uy[2] * math.sin(a)) * r))
            rings.append(row)

        for i in range(len(rings) - 1):
            for j in range(sides):
                j2 = (j + 1) % sides
                k = 0.86 + 0.16 * ((j + i) % 3) / 2.0
                c = sh(col, k) if taper_col else col
                self.quad(rings[i][j], rings[i][j2], rings[i + 1][j2],
                          rings[i + 1][j], c)

    def plate(self, p0, p1, p2, p3, col):
        """任意四点面片（用于叶扇、旗帜、地面拼块）。"""
        a = self._v3(p0)
        b = self._v3(p1)
        c = self._v3(p2)
        d = self._v3(p3)
        self.quad(a, b, c, d, col)

    # ---------- 后处理 ----------
    def shade(self, i0=0, up=0.30, down=0.55, light=(0.42, 0.78, 0.46),
              light_k=0.16, base=0.80):
        """按面法线给逐面明度梯度：天光(ny) + 主光方向。
        这是「柔和」的核心：同一个色，不同朝向读出不同档。"""
        L = light
        for i in range(i0, len(self.q)):
            f = self.q[i]
            a = self.pos[f[0]]
            b = self.pos[f[1]]
            c = self.pos[f[2]]
            # 面法线（Blender 空间）
            e1 = (b[0] - a[0], b[1] - a[1], b[2] - a[2])
            e2 = (c[0] - a[0], c[1] - a[1], c[2] - a[2])
            n = (e1[1] * e2[2] - e1[2] * e2[1],
                 e1[2] * e2[0] - e1[0] * e2[2],
                 e1[0] * e2[1] - e1[1] * e2[0])
            ln = math.sqrt(n[0] ** 2 + n[1] ** 2 + n[2] ** 2) or 1.0
            n = (n[0] / ln, n[1] / ln, n[2] / ln)
            # Blender: +Z 是上
            k = base + up * n[2] - down * max(0.0, -n[2])
            d = max(0.0, n[0] * L[0] + n[1] * L[1] + n[2] * L[2])
            k += light_k * d
            f[4] = sh(f[4], k)

    def weld(self, eps=1e-5):
        """按位置合并顶点（减少顶点数，保留四边形面）。"""
        key = {}
        remap = [0] * len(self.pos)
        newpos = []
        for i, p in enumerate(self.pos):
            k = (round(p[0] / eps), round(p[1] / eps), round(p[2] / eps))
            if k in key:
                remap[i] = key[k]
            else:
                key[k] = len(newpos)
                remap[i] = len(newpos)
                newpos.append(p)
        self.pos = newpos
        for f in self.q:
            f[0] = remap[f[0]]
            f[1] = remap[f[1]]
            f[2] = remap[f[2]]
            f[3] = remap[f[3]]
        # 去掉退化到同一顶点的面
        self.q = [f for f in self.q if len({f[0], f[1], f[2], f[3]}) >= 3]


# ---------- Blender 侧 ----------
def qmat(name="W2VCOL", rough=0.94):
    m = bpy.data.materials.get(name)
    if m:
        return m
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    m.use_backface_culling = True          # 关键：避免 GLB doubleSided
    bsdf = m.node_tree.nodes.get("Principled BSDF")
    if bsdf:
        bsdf.inputs["Roughness"].default_value = rough
        bsdf.inputs["Metallic"].default_value = 0.0
        if "Specular IOR Level" in bsdf.inputs:
            bsdf.inputs["Specular IOR Level"].default_value = 0.18
        vc = m.node_tree.nodes.new("ShaderNodeVertexColor")
        vc.layer_name = "Col"
        m.node_tree.links.new(vc.outputs["Color"], bsdf.inputs["Base Color"])
    return m


def build(name, b, m=None, shade_up=0.30, shade_down=0.52,
          light=(0.42, 0.78, 0.46), light_k=0.16, shade_base=0.80):
    """把 QB 建成 Blender 物体（纯四边形、Shade Flat、per-corner 顶点色）。

    绕向由 bmesh 统一朝外（只翻面，不细分/不三角化/不布尔）；
    然后按最终法线重烘逐面明度 —— 保证明暗与可见面一致。
    """
    me = bpy.data.meshes.new(name)
    faces = [[f[0], f[1], f[2], f[3]] for f in b.q]
    me.from_pydata(b.pos, [], faces)
    me.validate(verbose=False)
    me.update()

    bm = bmesh.new()
    bm.from_mesh(me)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()
    me.update()

    for p in me.polygons:
        p.use_smooth = False

    if m is not None:
        me.materials.append(m)

    col = me.color_attributes.new(name="Col", type='FLOAT_COLOR',
                                  domain='CORNER')
    for i, poly in enumerate(me.polygons):
        src = b.q[i][4] if i < len(b.q) else (0.8, 0.8, 0.8)
        n = poly.normal
        k = shade_base + shade_up * n.z - shade_down * max(0.0, -n.z)
        d = max(0.0, n.x * light[0] + n.y * light[1] + n.z * light[2])
        k += light_k * d
        c = sh(src, k)
        for li in poly.loop_indices:
            col.data[li].color = (c[0], c[1], c[2], 1.0)

    ob = bpy.data.objects.new(name, me)
    bpy.context.collection.objects.link(ob)
    return ob


def export_glb(path, objs):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    bpy.ops.object.select_all(action='DESELECT')
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]

    attempts = [
        dict(export_format='GLB', use_selection=True, export_apply=True,
             export_yup=True, export_vertex_color='MATERIAL',
             export_all_vertex_colors=True),
        dict(export_format='GLB', use_selection=True, export_apply=True,
             export_yup=True, export_vertex_color='ACTIVE'),
        dict(export_format='GLB', use_selection=True, export_apply=True,
             export_yup=True, export_colors=True),
        dict(export_format='GLB', use_selection=True, export_apply=True,
             export_yup=True),
    ]
    last = None
    for kw in attempts:
        try:
            bpy.ops.export_scene.gltf(filepath=path, **kw)
            return path
        except TypeError as e:
            last = e
            continue
    raise last


def preview(png, objs, res=(900, 900), yaw=36.0, pitch=17.0, dist=2.7, lens=52.0,
            sun_energy=3.2, bg=(0.05, 0.062, 0.078)):
    """渲染预览：先清掉旧相机/灯/地面，避免上一次污染。"""
    for o in list(bpy.data.objects):
        if o.name.startswith("Cam") or o.name.startswith("Sun") or \
                o.name.startswith("PrevGround"):
            bpy.data.objects.remove(o, do_unlink=True)

    # 只留目标
    for o in bpy.data.objects:
        if o.type == 'MESH' and o not in objs:
            o.hide_render = True

    # 包围盒
    lo = [1e9, 1e9, 1e9]
    hi = [-1e9, -1e9, -1e9]
    for o in objs:
        for c in o.bound_box:
            w = o.matrix_world @ __import__('mathutils').Vector(c)
            for i in range(3):
                lo[i] = min(lo[i], w[i])
                hi[i] = max(hi[i], w[i])
    ctr = __import__('mathutils').Vector(((lo[0] + hi[0]) / 2,
                                          (lo[1] + hi[1]) / 2,
                                          (lo[2] + hi[2]) / 2))
    span = max(hi[0] - lo[0], hi[1] - lo[1], hi[2] - lo[2], 0.001)

    cam_d = bpy.data.cameras.new("CamD")
    cam_d.lens = lens
    cam = bpy.data.objects.new("Cam", cam_d)
    bpy.context.collection.objects.link(cam)
    r = span * dist
    ry = math.radians(yaw)
    rp = math.radians(pitch)
    cam.location = (ctr.x + math.sin(ry) * math.cos(rp) * r,
                    ctr.y - math.cos(ry) * math.cos(rp) * r,
                    ctr.z + math.sin(rp) * r)
    d = ctr - cam.location
    if d.length < 1e-6:
        d = __import__('mathutils').Vector((0.0, 0.0, -1.0))
    cam.rotation_euler = d.to_track_quat('-Z', 'Y').to_euler()
    bpy.context.scene.camera = cam

    sd = bpy.data.lights.new("SunD", 'SUN')
    sd.energy = sun_energy
    sd.angle = math.radians(6.0)
    sd.color = (1.0, 0.955, 0.90)
    sun = bpy.data.objects.new("Sun", sd)
    bpy.context.collection.objects.link(sun)
    sun.rotation_euler = (math.radians(52), math.radians(6), math.radians(38))

    w = bpy.context.scene.world or bpy.data.worlds.new("W")
    bpy.context.scene.world = w
    w.use_nodes = True
    bgn = w.node_tree.nodes.get("Background")
    if bgn:
        bgn.inputs[0].default_value = (bg[0], bg[1], bg[2], 1.0)
        bgn.inputs[1].default_value = 1.0

    g = bpy.data.meshes.new("PrevGroundM")
    s = span * 3.0
    g.from_pydata([(-s, -s, lo[2] - 0.002), (s, -s, lo[2] - 0.002),
                   (s, s, lo[2] - 0.002), (-s, s, lo[2] - 0.002)], [],
                  [[0, 1, 2, 3]])
    g.update()
    gm = bpy.data.materials.new("PrevGroundMat")
    gm.use_nodes = True
    b2 = gm.node_tree.nodes.get("Principled BSDF")
    if b2:
        b2.inputs["Base Color"].default_value = (0.20, 0.22, 0.20, 1.0)
        b2.inputs["Roughness"].default_value = 1.0
    g.materials.append(gm)
    go = bpy.data.objects.new("PrevGround", g)
    bpy.context.collection.objects.link(go)

    sc = bpy.context.scene
    sc.render.resolution_x = res[0]
    sc.render.resolution_y = res[1]
    sc.render.resolution_percentage = 100
    sc.render.film_transparent = False
    for eng in ('BLENDER_EEVEE_NEXT', 'BLENDER_EEVEE', 'CYCLES'):
        try:
            sc.render.engine = eng
            break
        except Exception:
            continue
    sc.render.filepath = png
    os.makedirs(os.path.dirname(png), exist_ok=True)
    bpy.ops.render.render(write_still=True)
    return png
