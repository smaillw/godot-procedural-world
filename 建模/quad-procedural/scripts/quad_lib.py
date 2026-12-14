"""Quad-block 简约风格构建库：纯四边形拓扑 + 逐面顶点色 + 硬边平直着色。"""
import bpy, math
from mathutils import Vector


def hexc(h, mul=1.0):
    h = h.lstrip("#")
    s = [int(h[i:i + 2], 16) / 255.0 for i in (0, 2, 4)]
    lin = [(c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4) for c in s]
    return tuple(min(1.0, c * mul) for c in lin)


class QB:
    """以 Y 为高度的建模坐标；v() 统一旋转到 Blender 的 Z-up（绕 X 轴 +90°，保右手序，不改绕向）。"""

    def __init__(self):
        self.pos = []
        self.q = []
        # 逐面法线偏置（2026-11-08）：{quad 下标: Blender 坐标法线}。
        # 只改导出的顶点法线，不动几何/剪影，用来消同一件上两相邻面的受光硬台阶。
        self.nbias = {}

    def bias_normal(self, qi, n):
        self.nbias[qi] = tuple(n)

    def v(self, x, y, z):
        # (x, y_height, z_depth) -> Blender (x, -z, y)
        self.pos.append((x, -z, y))
        return len(self.pos) - 1

    def quad(self, a, b, c, d, col, uv=None):
        # uv：可选的逐角 UV（4 个 (u, v)），用于着色器在片元里算「到叶缘的屏幕距离」。
        # 不传则该 quad 的 UV 全 0，行为与旧资产完全一致。
        self.q.append((a, b, c, d, tuple(col), uv))

    def boxin(self, o, u, v, n, u0, u1, v0, v1, t0, t1, col):
        def P(uu, vv, tt):
            return (o[0] + u[0] * uu + v[0] * vv + n[0] * tt,
                    o[1] + u[1] * uu + v[1] * vv + n[1] * tt,
                    o[2] + u[2] * uu + v[2] * vv + n[2] * tt)
        i = [self.v(*P(u0, v0, t0)), self.v(*P(u1, v0, t0)),
             self.v(*P(u1, v1, t0)), self.v(*P(u0, v1, t0)),
             self.v(*P(u0, v0, t1)), self.v(*P(u1, v0, t1)),
             self.v(*P(u1, v1, t1)), self.v(*P(u0, v1, t1))]
        for f in ([0, 3, 2, 1], [4, 5, 6, 7], [0, 1, 5, 4],
                  [3, 7, 6, 2], [0, 4, 7, 3], [1, 2, 6, 5]):
            self.quad(i[f[0]], i[f[1]], i[f[2]], i[f[3]], col)

    def box(self, x0, y0, z0, x1, y1, z1, col):
        self.boxin((x0, y0, z0), (1, 0, 0), (0, 1, 0), (0, 0, 1),
                   0, x1 - x0, 0, y1 - y0, 0, z1 - z0, col)

    def frustum(self, x, z, y0, y1, r0, r1, col):
        A = [(-r0, -r0), (r0, -r0), (r0, r0), (-r0, r0)]
        a = [self.v(x + ax, y0, z + az) for ax, az in A]
        c = [self.v(x + ax, y1, z + az) for ax, az in A]
        for i in range(4):
            j = (i + 1) % 4
            self.quad(a[i], c[i], c[j], a[j], col)
        self.quad(a[0], a[3], a[2], a[1], col)
        self.quad(c[0], c[1], c[2], c[3], col)

    def beam(self, p0, p1, hw, col, up=(0, 1, 0)):
        d = [p1[i] - p0[i] for i in range(3)]
        L = math.sqrt(sum(c * c for c in d)) or 1e-6
        u = tuple(c / L for c in d)
        n = (u[1] * up[2] - u[2] * up[1],
             u[2] * up[0] - u[0] * up[2],
             u[0] * up[1] - u[1] * up[0])
        nl = math.sqrt(sum(c * c for c in n)) or 1e-6
        n = tuple(c / nl for c in n)
        v = (n[1] * u[2] - n[2] * u[1], n[2] * u[0] - n[0] * u[2],
             n[0] * u[1] - n[1] * u[0])
        self.boxin(p0, u, v, n, 0, L, -hw, hw, -hw, hw, col)

    def plate(self, x, y, z, w, h, nrm, col, roll=0.0):
        nx, ny, nz = nrm
        L = math.sqrt(nx * nx + ny * ny + nz * nz) or 1
        nx, ny, nz = nx / L, ny / L, nz / L
        up = (0, 1, 0) if abs(ny) < 0.9 else (1, 0, 0)
        t = (up[1] * nz - up[2] * ny, up[2] * nx - up[0] * nz, up[0] * ny - up[1] * nx)
        tl = math.sqrt(sum(c * c for c in t)) or 1
        t = tuple(c / tl for c in t)
        b = (ny * t[2] - nz * t[1], nz * t[0] - nx * t[2], nx * t[1] - ny * t[0])
        cs, sn = math.cos(roll), math.sin(roll)
        t2 = tuple(t[i] * cs + b[i] * sn for i in range(3))
        b2 = tuple(b[i] * cs - t[i] * sn for i in range(3))
        hw, hh = w * 0.5, h * 0.5

        def P(a, c):
            return (x + t2[0] * a + b2[0] * c, y + t2[1] * a + b2[1] * c,
                    z + t2[2] * a + b2[2] * c)
        i = [self.v(*P(-hw, -hh)), self.v(*P(hw, -hh)),
             self.v(*P(hw, hh)), self.v(*P(-hw, hh))]
        self.quad(i[0], i[1], i[2], i[3], col)

    def frond(self, cx, cy, cz, ang, pitch, ln, hw, col, wobble=0.18, rng=None):
        """棕榈叶：从叶心出发、按 pitch 仰起后沿弧线下垂的一根弯曲叶片。
        由 3 段渐窄的薄板（beam）拼成，末端一小片亮色叶尖。
        pitch：初始仰角（弧度），1.3≈近垂直的新叶，0.5≈平展的老叶。"""
        def sh2(c, k):
            return tuple(min(1.0, x * k) for x in c)
        rng = rng or random
        ca, sa = math.cos(ang), math.sin(ang)
        cp, sp = math.cos(pitch), math.sin(pitch)
        # 段参数：(径向比例, 高度系数, 宽度系数, 颜色提亮)
        # 高度系数先正后负：叶先沿 pitch 仰起，过中段后重力下垂。
        segs = [(0.36, 1.00, 1.00, 1.00), (0.66, 0.35, 0.78, 1.06),
                (1.00, -0.45, 0.55, 1.14)]
        px, py, pz = cx, cy, cz
        ex, ey, ez = cx, cy, cz
        for i, (r_k, h_k, w_k, c_k) in enumerate(segs):
            ex = cx + ca * ln * r_k
            ez = cz + sa * ln * r_k
            ey = cy + sp * ln * 0.42 * h_k
            self.beam((px, py, pz), (ex, ey, ez), hw * w_k, sh2(col, c_k))
            px, py, pz = ex, ey, ez
        # 叶尖小亮片：顺着末段方向摆一片薄板。
        # ③ 原来放在末段端点之外 10 cm + 下移 4 cm 处，整片叶尖与叶身分离
        # （island_check 实测 19 片、间隙 25~68 mm）。现在中心压到末段端点上，
        # 薄板横切末段截面 → 与叶身实体相交，接缝是"叶尖从叶身里伸出来"。
        self.plate(px + ca * 0.03, py - 0.01, pz + sa * 0.03,
                   hw * 1.4, 0.30, (ca * 0.55, -0.80, sa * 0.55),
                   sh2(col, 1.24), roll=ang + math.pi * 0.5)
        return (ex, ey, ez)

    def weld(self, eps=1e-5):
        """就地焊接重合顶点（保留逐面颜色，故只做索引去重）。"""
        key = {}
        remap = [0] * len(self.pos)
        newp = []
        for i, p in enumerate(self.pos):
            k = (round(p[0] / eps), round(p[1] / eps), round(p[2] / eps))
            j = key.get(k)
            if j is None:
                j = len(newp)
                key[k] = j
                newp.append(p)
            remap[i] = j
        self.pos = newp
        self.q = [(remap[q[0]], remap[q[1]], remap[q[2]], remap[q[3]], q[4], *q[5:])
                  for q in self.q]
        return self

    def qcentroid(self, i):
        a, b_, c, d = self.q[i][:4]
        ps = [self.pos[a], self.pos[b_], self.pos[c], self.pos[d]]
        return (sum(p[0] for p in ps) * 0.25,
                sum(p[1] for p in ps) * 0.25,
                sum(p[2] for p in ps) * 0.25)

    def recolor_height(self, i0, y0, y1, c0, c1, i1=None):
        """按四边形质心高度在 c0→c1 之间插值（建模坐标的高度是局部 y）。"""
        i1 = len(self.q) if i1 is None else i1
        span = (y1 - y0) or 1.0
        for i in range(i0, i1):
            a, b_, c, d, _c0, *rest = self.q[i]
            y = (self.pos[a][2] + self.pos[b_][2] + self.pos[c][2] + self.pos[d][2]) * 0.25
            t = max(0.0, min(1.0, (y - y0) / span))
            col = tuple(c0[k] + (c1[k] - c0[k]) * t for k in range(3))
            self.q[i] = (a, b_, c, d, col, *rest)
        return self

    def jitter(self, i0, rng, amt=0.10, i1=None):
        """逐四边形明度抖动：造出参考图那种块面明度分层。"""
        i1 = len(self.q) if i1 is None else i1
        for i in range(i0, i1):
            a, b_, c, d, col, *rest = self.q[i]
            k = 1.0 + rng.uniform(-amt, amt)
            self.q[i] = (a, b_, c, d, tuple(min(1.0, v * k) for v in col), *rest)
        return self

    def lump(self, center, radius, rng, res=3, squash=1.0, amp=0.30, col_top=None, col_bot=None):
        """立方体球（cube-sphere）：纯四边形，径向噪声起伏 → 巨石/隆起。"""
        cx, cy, cz = center
        base = col_top or (0.2, 0.2, 0.2)
        bot = col_bot or base
        # self.pos 里存的是 Blender 空间坐标 self.v(x, y, z) -> (x, -z, y)，
        # 而 center 是建模空间的。下面算「面朝外」用的法线 / 面心都取自 self.pos，
        # 所以 center 必须做同一套映射，否则 y/z 对调让 outward 的符号变得随机
        # （实测树冠约 36% 的四边形因此绕向朝内，cull_back 下被剔除 → 碎成破面）。
        cbx, cby, cbz = cx, -cz, cy

        def noise(u, v, w):
            return (math.sin(u * 2.7 + 1.3) * math.cos(v * 3.1 - 0.7) * math.sin(w * 2.2 + 2.1)
                    + 0.55 * math.sin(u * 5.3 - 0.4) * math.sin(v * 5.9 + 1.1)
                    + 0.30 * math.cos(w * 7.7 + 0.9) * math.cos(u * 6.1))

        faces = [((1, 0, 0), (0, 1, 0), (0, 0, 1)),
                 ((-1, 0, 0), (0, 0, 1), (0, 1, 0)),
                 ((0, 1, 0), (0, 0, 1), (1, 0, 0)),
                 ((0, -1, 0), (1, 0, 0), (0, 0, 1)),
                 ((0, 0, 1), (1, 0, 0), (0, 1, 0)),
                 ((0, 0, -1), (0, 1, 0), (1, 0, 0))]
        grid = []
        for nrm, ua, va in faces:
            rows = []
            for iv in range(res + 1):
                row = []
                for iu in range(res + 1):
                    su = (iu / res) * 2.0 - 1.0
                    sv = (iv / res) * 2.0 - 1.0
                    x = nrm[0] + ua[0] * su + va[0] * sv
                    y = nrm[1] + ua[1] * su + va[1] * sv
                    z = nrm[2] + ua[2] * su + va[2] * sv
                    L = math.sqrt(x * x + y * y + z * z) or 1.0
                    x, y, z = x / L, y / L, z / L
                    k = 1.0 + amp * noise(x, y, z)
                    px = cx + x * radius * k
                    py = cy + y * radius * squash * k
                    pz = cz + z * radius * k
                    if py < cy - radius * squash * 0.42:
                        py = cy - radius * squash * 0.42
                    row.append(self.v(px, py, pz))
                rows.append(row)
            grid.append(rows)
        for rows in grid:
            for iv in range(res):
                for iu in range(res):
                    p0 = self.pos[rows[iv][iu]]
                    p1 = self.pos[rows[iv][iu + 1]]
                    p2 = self.pos[rows[iv + 1][iu + 1]]
                    p3 = self.pos[rows[iv + 1][iu]]
                    # 面法线朝外判定，保证绕向一致
                    ax = (p1[0] - p0[0], p1[1] - p0[1], p1[2] - p0[2])
                    bx = (p3[0] - p0[0], p3[1] - p0[1], p3[2] - p0[2])
                    nx = ax[1] * bx[2] - ax[2] * bx[1]
                    ny = ax[2] * bx[0] - ax[0] * bx[2]
                    nz = ax[0] * bx[1] - ax[1] * bx[0]
                    mx = (p0[0] + p1[0] + p2[0] + p3[0]) * 0.25
                    my = (p0[1] + p1[1] + p2[1] + p3[1]) * 0.25
                    mz = (p0[2] + p1[2] + p2[2] + p3[2]) * 0.25
                    outward = nx * (mx - cbx) + ny * (my - cby) + nz * (mz - cbz)
                    if outward < 0.0:
                        self.quad(rows[iv][iu], rows[iv + 1][iu],
                                  rows[iv + 1][iu + 1], rows[iv][iu + 1], base)
                    else:
                        self.quad(rows[iv][iu], rows[iv][iu + 1],
                                  rows[iv + 1][iu + 1], rows[iv + 1][iu], base)
        return self


def qmat(name="QuadVCOL", rough=0.92):
    m = bpy.data.materials.get(name)
    if m:
        return m
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    bsdf = nt.nodes["Principled BSDF"]
    bsdf.inputs["Roughness"].default_value = rough
    bsdf.inputs["Metallic"].default_value = 0.0
    vc = nt.nodes.new("ShaderNodeVertexColor")
    vc.layer_name = "Col"
    nt.links.new(vc.outputs["Color"], bsdf.inputs["Base Color"])
    return m


def build(name, b, m=None):
    me = bpy.data.meshes.new(name)
    me.from_pydata(b.pos, [], [q[:4] for q in b.q])
    me.update()
    for p in me.polygons:
        p.use_smooth = False
    ca = me.color_attributes.new(name="Col", type='FLOAT_COLOR', domain='CORNER')
    for poly, q in zip(me.polygons, b.q):
        c = q[4]
        # 2026-12-02 七轮：支持逐 loop 颜色/alpha（草叶描边用 alpha=0 标记叶缘）。
        # 普通 quad 仍传 (r,g,b) 或 (r,g,b,a)，行为不变。
        if len(c) == 4 and isinstance(c[0], (tuple, list)):
            for li, cc in zip(poly.loop_indices, c):
                ca.data[li].color = (cc[0], cc[1], cc[2],
                                     cc[3] if len(cc) > 3 else 1.0)
        else:
            a = c[3] if len(c) > 3 else 1.0
            for li in poly.loop_indices:
                ca.data[li].color = (c[0], c[1], c[2], a)
    try:
        me.color_attributes.active_color = ca
    except Exception:
        pass
    # UV 层（2026-12-04）：只有显式传 uv 的 quad 才有非零 UV，其余全 0。
    # 用途：草叶把「跨叶宽 0..1」写进 UV.x，着色器用 fwidth 换算成屏幕像素，
    # 画出恒定像素宽的叶缘轮廓线 —— 轮廓由着色器负责，不靠建模（不烘反壳/顶点色）。
    uvl = me.uv_layers.new(name="UVMap")
    for poly, q in zip(me.polygons, b.q):
        uv = q[5] if len(q) > 5 else None
        if uv:
            for li, t in zip(poly.loop_indices, uv):
                uvl.data[li].uv = (t[0], t[1])
        else:
            for li in poly.loop_indices:
                uvl.data[li].uv = (0.0, 0.0)
    if b.nbias:
        loops = []
        for pi, poly in enumerate(me.polygons):
            n = b.nbias.get(pi)
            if n is None:
                n = poly.normal
            L = math.sqrt(sum(t * t for t in n)) or 1.0
            nv = (n[0] / L, n[1] / L, n[2] / L)
            loops.extend([nv] * len(poly.loop_indices))
        try:
            me.normals_split_custom_set(loops)
        except Exception as exc:      # Blender 版本差异：失败就退回纯平直着色
            print("[nbias] custom normals failed:", exc)
    ob = bpy.data.objects.new(name, me)
    bpy.context.collection.objects.link(ob)
    ob.data.materials.append(m or qmat())
    return ob


def export_glb(path, objs):
    bpy.ops.object.select_all(action='DESELECT')
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    base = dict(filepath=path, export_format='GLB', use_selection=True,
                export_apply=True, export_yup=True)
    for extra in ({"export_vertex_color": "MATERIAL", "export_all_vertex_colors": True},
                  {"export_vertex_color": "ACTIVE"},
                  {"export_colors": True},
                  {}):
        try:
            bpy.ops.export_scene.gltf(**base, **extra)
            return True
        except TypeError:
            continue
    return False


def preview(png, objs, res=(880, 1080), yaw=34.0, pitch=16.0, dist=2.55, lens=52.0):
    sc = bpy.context.scene
    # 清掉上一次预览留下的相机/太阳/地面，避免相互污染
    for o in list(bpy.data.objects):
        if o.name.startswith(("Cam", "Sun", "Fill", "PrevGround")) and o not in objs:
            bpy.data.objects.remove(o, do_unlink=True)
    # bound_box 是本地缓存，装 scene 后不重算就会取到错包围盒（取景全歪）；
    # 直接按世界坐标顶点算，并强制刷新一次 depsgraph。
    bpy.context.view_layer.update()
    mn = [1e9] * 3
    mx = [-1e9] * 3
    for o in objs:
        om = o.matrix_world
        for v in o.data.vertices:
            w = om @ v.co
            for i in range(3):
                mn[i] = min(mn[i], w[i])
                mx[i] = max(mx[i], w[i])
    ctr = [(mn[i] + mx[i]) * 0.5 for i in range(3)]
    size = max(mx[i] - mn[i] for i in range(3)) or 1.0
    cam = bpy.data.objects.new("Cam", bpy.data.cameras.new("Cam"))
    sc.collection.objects.link(cam)
    sc.camera = cam
    cam.data.lens = lens
    d = size * dist
    el = math.radians(pitch)
    ang = math.radians(yaw)
    cam.location = (ctr[0] + d * math.cos(el) * math.sin(ang),
                    ctr[1] - d * math.cos(el) * math.cos(ang),
                    ctr[2] + d * math.sin(el))
    cam.rotation_euler = (Vector(ctr) - cam.location).to_track_quat('-Z', 'Y').to_euler()
    sd = bpy.data.lights.new("Sun", type='SUN')
    sd.energy = 3.4
    sd.angle = math.radians(2.5)
    so = bpy.data.objects.new("Sun", sd)
    sc.collection.objects.link(so)
    so.rotation_euler = (math.radians(54), 0, math.radians(38))
    # 补一盏弱天光补光 + 提亮背景：纯 SUN 下背面全黑，预览读不出形状。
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
    for eng in ("BLENDER_EEVEE_NEXT", "BLENDER_EEVEE", "CYCLES"):
        try:
            sc.render.engine = eng
            break
        except Exception:
            continue
    sc.render.filepath = png
    bpy.ops.render.render(write_still=True)
