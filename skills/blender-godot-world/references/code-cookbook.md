# 代码手册

**可直接抄用的完整实现。** 每段都标了它解决什么、以及在哪个环节用。

环境前提：Blender 4.5 headless（`--background --factory-startup --python`）、
Godot 4.7、Python 3（Pillow + numpy）。

---

## 1. 剖析器（每次优化前先跑这个）

```python
import time

class Prof:
    """阶段计时。用法： with p.stage("合并"): ... """
    def __init__(self):
        self.T = {}

    class _S:
        def __init__(self, p, k): self.p, self.k, self.t0 = p, k, time.time()
        def __enter__(self): return self
        def __exit__(self, *a):
            self.p.T[self.k] = self.p.T.get(self.k, 0.0) + (time.time() - self.t0)

    def stage(self, k): return Prof._S(self, k)

    def report(self):
        tot = sum(self.T.values()) or 1.0
        for k, v in sorted(self.T.items(), key=lambda kv: -kv[1]):
            print("  %-22s %7.2fs  %5.1f%%" % (k, v, 100.0 * v / tot))
        print("  %-22s %7.2fs" % ("合计", tot))
```

```python
p = Prof()
with p.stage("地形网格"): build_chunk_mesh(...)
with p.stage("野外散布"): scatter_wild(...)
with p.stage("合并"):     merge_meshes_by_material(chunk=22.0)
p.report()
```

> 实测价值：这一步发现"合并占总耗时 91.7%"，而所有其它阶段加起来只有 4.4%。

---

## 2. 批量删除（6.4 倍加速，一行改动）

```python
# ❌ 错：逐个删除是 O(n²)
# bpy.data.objects.remove() 每调用一次就触发一次 depsgraph 更新
# 实测 7611 个对象逐个删要 110 秒（占单块总耗时 92%）
for o in objs:
    bpy.data.objects.remove(o, do_unlink=True)


# ✅ 对：批量删除
def purge_objects(objs):
    """批量删除对象，并回收已无引用的 mesh。"""
    doomed_mesh = [o.data for o in objs if o.data is not None]
    bpy.data.batch_remove(objs)
    free = [m for m in doomed_mesh if m.users == 0]
    if free:
        bpy.data.batch_remove(free)
```

---

## 3. 多零件 → 单 mesh（9 倍加速）

**核心原则：不要一张面片建一个 Blender 对象。**

```python
def build_multi_mesh(name, parts, part_tag):
    """把一堆 (verts, faces, uvs) 合成**一个** mesh 对象。

    parts: [ (verts, faces, uvs), ... ]
      verts: [(x,y,z), ...]                   世界坐标
      faces: [(i,j,k[,l]), ...]               本零件内的索引
      uvs:   [(u,v), ...]                     长度必须等于本零件所有 loop 数
    """
    verts, faces, uvs = [], [], []
    for (pv, pf, puv) in parts:
        base = len(verts)
        verts.extend(pv)
        for f in pf:
            faces.append(tuple(base + i for i in f))
        uvs.extend(puv)

    me = bpy.data.meshes.new(name)
    me.from_pydata(verts, [], faces)
    me.validate(verbose=False)
    if uvs and len(uvs) == len(me.loops):
        ul = me.uv_layers.new(name="UVMap")
        for k, uv in enumerate(uvs):
            ul.data[k].uv = uv
    me.update()

    o = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(o)
    kit.tag(o, part_tag)
    return o
```

**用法**（叶簇面片：一棵树 60~90 张面片 → 1 个对象）：

```python
parts = []
for ...:
    h = size * 0.5
    ca, sa = math.cos(yaw), math.sin(yaw)
    cp, sp = math.cos(pitch), math.sin(pitch)
    v = [(px + sx*ca - sy*sa*cp, py + sx*sa + sy*ca*cp, pz + sy*sp)
         for (sx, sy) in ((-h,-h), (h,-h), (h,h), (-h,h))]
    parts.append((v, [(0, 1, 2, 3)], [(uo,uo), (1-uo,uo), (1-uo,1-uo), (uo,1-uo)]))
objs.append(build_multi_mesh("tree_cards", parts, "leaf_card_tile"))
```

---

## 4. 保留 UV 的合并（丢 UV 会让贴图材质全废）

```python
def merge_by_material(objs, chunk=22.0):
    """按 (子块 × 材质) 合并。

    **必须一并搬 UV。** 只搬顶点和面的话，新网格的 UV 全是 (0,0)，
    采样到贴图角落的透明像素，alpha 裁切会把每一片都丢掉 ——
    表现为"只有不透明的东西能看见"。
    """
    bpy.context.view_layer.update()   # ← 必须！否则 matrix_world 是旧值

    groups = {}
    for o in objs:
        if o.type != "MESH" or not o.data.materials:
            continue
        p = o.matrix_world.translation
        key = (int(p.x // chunk), int(p.y // chunk),
               o.data.materials[0].name)
        groups.setdefault(key, []).append(o)

    made = 0
    for (gx, gy, mname), group in groups.items():
        verts, faces, uvs = [], [], []
        for o in group:
            me = o.data
            base = len(verts)
            mw = o.matrix_world
            for v in me.vertices:
                p = mw @ v.co
                verts.append((p.x, p.y, p.z))
            uvl = me.uv_layers.active              # ← UV
            for poly in me.polygons:
                faces.append(tuple(base + i for i in poly.vertices))
                if uvl is not None:
                    for li in poly.loop_indices:
                        uvs.append((uvl.data[li].uv[0], uvl.data[li].uv[1]))
                else:
                    for _ in poly.loop_indices:
                        uvs.append((0.0, 0.0))

        if not verts:
            continue
        # 把网格放到自己的几何中心，顶点改成相对坐标。
        # 必须做：块在世界里位于 (-880, 560) 这种远处，
        # 如果节点留在原点而顶点在几百米外，渲染器按 AABB 剔除时会判成不可见。
        cx = sum(v[0] for v in verts) / len(verts)
        cy = sum(v[1] for v in verts) / len(verts)
        cz = sum(v[2] for v in verts) / len(verts)
        verts = [(v[0]-cx, v[1]-cy, v[2]-cz) for v in verts]

        me = bpy.data.meshes.new(f"M_{gx}_{gy}_{mname}")
        me.from_pydata(verts, [], faces)
        me.validate(verbose=False)
        if uvs and len(uvs) == len(me.loops):
            ul = me.uv_layers.new(name="UVMap")
            for k, uv in enumerate(uvs):
                ul.data[k].uv = uv
        me.update()
        no = bpy.data.objects.new(me.name, me)
        bpy.context.scene.collection.objects.link(no)
        no.location = (cx, cy, cz)
        no.data.materials.append(bpy.data.materials[mname])
        made += 1

    purge_objects([o for g in groups.values() for o in g])
    return made
```

---

## 5. 分片并行生成

**Blender 侧命令**（在生成器里加分片）：

```python
if "shard" in args:
    k = args.index("shard")
    i, n = int(args[k+1]), int(args[k+2])
    chunks = [c for j, c in enumerate(chunks) if j % n == i]
```

**驱动脚本**（PowerShell，纯 ASCII 避免编码坑）：

```powershell
param(
    [string]$RegionId = "ailin_woods",
    [int]$Limit = 40,
    [int]$JobCount = 4,
    [string]$BlenderExe = "C:\Program Files\Blender Foundation\Blender 4.5\blender.exe"
)
$BuildScript = Join-Path $PSScriptRoot "chunk_build.py"
$ProjectRoot = Split-Path $PSScriptRoot -Parent

$procs = @()
for ($i = 0; $i -lt $JobCount; $i++) {
    $procs += Start-Process -FilePath $BlenderExe -PassThru -WindowStyle Hidden -ArgumentList @(
        "--background", "--factory-startup", "--python", $BuildScript,
        "--", "region", $RegionId, "$Limit", "shard", "$i", "$JobCount"
    )
}
$procs | Wait-Process
```

> 路径从 `$PSScriptRoot` 推导，不要硬编码 ——
> Windows PowerShell 在没有 BOM 时按系统 ANSI 读 `.ps1`，中文路径会变乱码并解析失败。

---

## 6. 哈希增量重建

```python
import hashlib, json, os

PART_DEPS = {
    "terrain": ["world_data.py", "terrain.py", "chunk_gen.py"],
    # 地形模块**必须同时在这里**：内容是放在地形上的（用高度函数定位）
    "content": ["world_data.py", "terrain.py", "kit.py", "flora_forest.py",
                "leaf_cards.py", "chunk_gen.py"],
}

_MOD = {}

def _file_hash(fn, root):
    if fn not in _MOD:
        p = os.path.join(root, fn)
        try:
            _MOD[fn] = hashlib.sha1(open(p, "rb").read()).hexdigest()
        except OSError:
            _MOD[fn] = "missing"
    return _MOD[fn]


def part_hash(world, cx, cy, part, root, chunk, res):
    h = hashlib.sha1()
    h.update(f"{world['name']}|{cx}|{cy}|{part}|{chunk}|{res}".encode())
    for fn in PART_DEPS[part]:
        h.update(_file_hash(fn, root).encode())
    return h.hexdigest()[:16]


def load_stamp(d):
    p = os.path.join(d, "stamp.json")
    if not os.path.exists(p):
        return {}
    try:
        return json.load(open(p, encoding="utf-8"))
    except (OSError, ValueError):
        return {}
```

**在导出函数里用**：

```python
stamp = load_stamp(d)
h_t = part_hash(world, cx, cy, "terrain", ART, CHUNK, RES)
h_c = part_hash(world, cx, cy, "content", ART, CHUNK, RES)

need_terrain = force or stamp.get("terrain") != h_t or not os.path.exists(g_terrain)
need_content = force or stamp.get("content") != h_c or not os.path.exists(g_content)
```

> ⚠️ **依赖表漏模块的后果**：哈希不变 → 判定无需重建 → 重建只要 1 秒，
> 看起来像成功，实际改动完全没生效。

---

## 7. 导出后改 glTF 的 alphaMode

Blender 4.2+ 设不了材质的混合模式，所以**在文件层改**。

```python
def patch_alpha_mask(path, prefixes=("DS_leaf_card",), cutoff=0.5):
    """把 GLB 里指定材质的 alphaMode 改成 MASK。

    GLB 结构：12 字节头（magic/version/length）+ 分块
              每块 = 4 字节长度 + 4 字节类型 + 数据
              JSON 块用空格补齐到 4 字节对齐，BIN 块补零
    """
    data = bytearray(open(path, "rb").read())
    if len(data) < 20 or data[0:4] != b"glTF":
        return 0
    jlen = int.from_bytes(data[12:16], "little")
    if data[16:20] != b"JSON":
        return 0
    doc = json.loads(bytes(data[20:20 + jlen]).decode("utf-8"))

    n = 0
    for m in doc.get("materials", []):
        if any(m.get("name", "").startswith(p) for p in prefixes):
            m["alphaMode"] = "MASK"
            m["alphaCutoff"] = cutoff
            m["doubleSided"] = True
            n += 1
    if n == 0:
        return 0

    new_json = json.dumps(doc, separators=(",", ":")).encode("utf-8")
    new_json += b" " * ((4 - len(new_json) % 4) % 4)
    rest = bytes(data[20 + jlen:])

    out = bytearray()
    out += b"glTF"
    out += (2).to_bytes(4, "little")
    out += (12 + 8 + len(new_json) + len(rest)).to_bytes(4, "little")
    out += len(new_json).to_bytes(4, "little") + b"JSON" + new_json
    out += rest
    open(path, "wb").write(out)
    return n
```

**顺便可以在这里校验采样器**（排查闪烁）：

```python
def check_sampler(path):
    """magFilter 9729=LINEAR 9728=NEAREST; minFilter 9987=LINEAR_MIPMAP_LINEAR"""
    data = open(path, "rb").read()
    jlen = int.from_bytes(data[12:16], "little")
    doc = json.loads(data[20:20 + jlen].decode("utf-8"))
    for s in doc.get("samplers", []):
        print("magFilter=%s minFilter=%s" % (s.get("magFilter"), s.get("minFilter")))
```

---

## 8. 程序化叶簇贴图（Pillow + numpy）

```python
import math, random
import numpy as np
from PIL import Image, ImageDraw

SS, SIZE = 4, 512          # 4 倍超采样
GREENS = [(108,146,104), (128,162,112), (86,122,92),
          (146,168,108), (68,100,78), (96,132,96)]

def _leaf_poly(cx, cy, length, width, ang, n=9, curl=0.0):
    """杏仁形叶片。curl 让叶尖侧弯（完全对称的叶子看起来像塑料）。"""
    pts, ca, sa = [], math.cos(ang), math.sin(ang)
    for side in (1, -1):
        rng_ = range(n) if side == 1 else range(n - 1, -1, -1)
        for k in rng_:
            t = k / (n - 1)
            w = width * math.sin(math.pi * t) ** 0.85
            bend = curl * (t ** 2) * length
            x, y = -length * 0.5 + length * t, side * w * 0.5 + bend
            pts.append((cx + x*ca - y*sa, cy + x*sa + y*ca))
    return pts


def make_seamless_tile(seed=0, dense=(1500, 1900), lmin=0.022, lmax=0.042):
    """**无缝平铺**叶贴图。

    要点：
      * 均匀密布、**没有中心** —— 中心团簇的贴图重复会出现可见网格
      * 每片叶子在 3×3 个偏移位置各画一遍，超边界的画到对面 → 四边接续
      * 叶子要**小**（占画布 2.2%~4.2%），配合 uv_rep 才得到 10~20cm 的世界尺寸
    """
    rng = random.Random(seed)
    S = SIZE * SS
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    def pick():
        r, g, b = GREENS[rng.randrange(len(GREENS))]
        j = rng.randint(-10, 10)
        return (max(0,min(255,r+j)), max(0,min(255,g+j)), max(0,min(255,b+j)), 255)

    for _ in range(rng.randint(*dense)):
        px, py = rng.uniform(0, S), rng.uniform(0, S)
        L = S * rng.uniform(lmin, lmax)
        la = rng.uniform(0, math.tau)
        for ox in (-S, 0, S):
            for oy in (-S, 0, S):
                x2, y2 = px + ox, py + oy
                if x2 < -L or x2 > S + L or y2 < -L or y2 > S + L:
                    continue
                d.polygon(_leaf_poly(x2, y2, L, L*0.46, la,
                                     curl=rng.uniform(-0.15, 0.15)), fill=pick())

    img = img.resize((SIZE, SIZE), Image.LANCZOS)
    a = np.asarray(img).astype(np.int16)
    a[..., 3] = np.where(a[..., 3] >= 128, 255, 0)   # **alpha 硬阈值化**
    a[a[..., 3] == 0] = 0                            # 透明处 RGB 清零，避免边缘黑边
    return Image.fromarray(a.astype(np.uint8), "RGBA")


def make_normal(im, strength=2.6):
    """从 alpha 当高度场推法线图 —— 叶面是平面，立体感必须补进材质。"""
    h = np.asarray(im).astype(np.float32)[..., 3] / 255.0
    k = np.ones((3, 3), np.float32) / 9.0
    hp = np.pad(h, 1, mode="edge")
    hs = np.zeros_like(h)
    for dy in range(3):
        for dx in range(3):
            hs += k[dy, dx] * hp[dy:dy+h.shape[0], dx:dx+h.shape[1]]
    gx, gy = np.zeros_like(hs), np.zeros_like(hs)
    gx[:, 1:-1] = (hs[:, 2:] - hs[:, :-2]) * 0.5
    gy[1:-1, :] = (hs[2:, :] - hs[:-2, :]) * 0.5
    nx, ny, nz = -gx*strength, -gy*strength, np.ones_like(hs)
    ln = np.sqrt(nx*nx + ny*ny + nz*nz) + 1e-6
    rgb = np.stack([(nx/ln*0.5+0.5)*255, (ny/ln*0.5+0.5)*255, (nz/ln*0.5+0.5)*255], -1)
    return Image.fromarray(np.clip(rgb, 0, 255).astype(np.uint8), "RGB")
```

**尺度校验（每次都要算）**：

```python
def leaf_world_size(sheet_width_m, uv_rep, leaf_frac_in_tex):
    """叶子在世界里的实际尺寸。目标 0.10~0.20 m。"""
    return (sheet_width_m / uv_rep) * leaf_frac_in_tex
# 例：20m / 5 / 0.035 ≈ 0.14 m ✓
```

---

## 9. 水平平铺的叶面几何

```python
def leaf_sheet_verts(px, py, pz, w, d, yaw, tilt, droop):
    """一块叶面。**tilt=0 时水平平铺**（不是竖墙）。

    sx 沿水平方向 (cos yaw, sin yaw)
    sy 沿"另一个水平方向"再抬 tilt：(-sin·cos, cos·cos, sin)
    droop 让四周略垂 —— 纯平板看起来像塑料
    """
    hw, hd = w * 0.5, d * 0.5
    ca, sa = math.cos(yaw), math.sin(yaw)
    cp, sp = math.cos(tilt), math.sin(tilt)
    out = []
    for (sx, sy) in ((-hw,-hd), (hw,-hd), (hw,hd), (-hw,hd)):
        dg = -droop * ((abs(sx)/hw)**2 + (abs(sy)/hd)**2) * 0.5
        out.append((px + sx*ca - sy*sa*cp,
                    py + sx*sa + sy*ca*cp,
                    pz + sy*sp + dg))
    return out
```

**多层叶幕的参数**（树冠 20m 高）：

```python
layers   = 12          # 层距约 1.6m；4~5 层会漏光成"托盘"
z_jitter = 0.55        # × 层距 —— 不交错就排成整齐的行
per_layer = 6
size_mul  = (1.15, 1.85)   # × 冠半径
tilt_max  = 0.30       # rad
uv_rep    = 5.0
```

---

## 10. 面片着色器（完整）

```glsl
shader_type spatial;
// cull_disabled 是叶簇面片的**必需项**：面片是单面四边形，
// 用 cull_back 时仰视看到背面 → 整棵树的叶片全不可见。
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx, alpha_to_coverage;

uniform vec4  albedo_color : source_color = vec4(1.0);
uniform sampler2D albedo_tex : source_color, hint_default_white;
uniform sampler2D normal_tex : hint_normal;
// 未绑定的 sampler2D 返回**透明黑**，不是 hint_default_white。
// 所以必须由 CPU 侧显式告知"用不用贴图"。
uniform bool  use_tex = false;
uniform bool  use_normal = false;
uniform float up_bias_amount : hint_range(0.0, 1.0) = 0.65;
uniform float normal_strength : hint_range(0.0, 2.0) = 0.9;

// 风的参数。**wind_dir 默认值不能是零向量** ——
// normalize(vec2(0)) 是 NaN，顶点坐标变 NaN 后三角形退化，什么都渲染不出来。
uniform vec2  wind_dir = vec2(0.86, 0.51);
uniform float wind_strength : hint_range(0.0, 2.0) = 0.42;
uniform float gust_scale = 0.017;
uniform float gust_speed = 0.75;
uniform float height_ref = -5.0;
uniform float height_span = 11.0;

void vertex() {
    vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
    float h = clamp((VERTEX.y - height_ref) / height_span, 0.0, 1.0);
    h = h * h;                                   // 下部不动，越往上摆得越厉害
    vec2 dir = normalize(wind_dir);
    float along = dot(wp.xz, dir);
    float gust = sin(along * gust_scale - TIME * gust_speed) * 0.5 + 0.5;
    float gust2 = sin(along * gust_scale * 2.3 - TIME * gust_speed * 1.7 + 1.7) * 0.5 + 0.5;
    gust = gust * 0.65 + gust2 * 0.35;
    float amt = wind_strength * h * (0.30 + 1.10 * gust);
    VERTEX.x += dir.x * amt;
    VERTEX.z += dir.y * amt;
    VERTEX.y -= abs(amt) * 0.10;                 // 被压弯
}

void fragment() {
    // 叶片法线朝"上方"：叶片薄且半透，两面都在接收天空漫射光。
    // （试过"背面翻转法线"—— 那是错的：翻转后法线指向地面，反而更黑）
    vec3 nb = normalize(mix(NORMAL, vec3(0.0, 1.0, 0.0), up_bias_amount));
    // 叠加法线扰动。**顺序**：先天光、后细节
    if (use_normal) {
        vec3 nm = texture(normal_tex, UV).rgb * 2.0 - 1.0;
        nb = normalize(nb + (TANGENT * nm.x + BINORMAL * nm.y) * normal_strength);
    }
    NORMAL = nb;

    ALBEDO = albedo_color.rgb;
    ROUGHNESS = 0.62;                            // 叶片有蜡质层，半光泽
    SPECULAR = 0.28;

    if (use_tex) {
        vec4 t = texture(albedo_tex, UV);
        if (t.a < 0.5) { discard; }
        ALBEDO *= t.rgb;
        float lum = dot(t.rgb, vec3(0.299, 0.587, 0.114));
        ROUGHNESS = clamp(0.78 - lum * 0.34, 0.35, 0.85);
    }
    if (!FRONT_FACING) {                         // 透光近似
        float f = abs(dot(normalize(NORMAL), normalize(VIEW)));
        EMISSION += vec3(0.16, 0.20, 0.09) * (0.45 + 0.55 * (1.0 - f));
    }
}
```

**GDScript 侧必须显式传贴图与开关**：

```gdscript
func _wind_material(key: String, src: Material) -> ShaderMaterial:
    if _wind_mats.has(key):
        return _wind_mats[key]
    var sm := ShaderMaterial.new()
    sm.shader = WIND_SHADER
    var col := Color(0.28, 0.34, 0.20)
    var tex: Texture2D = null
    var ntex: Texture2D = null
    if src is StandardMaterial3D:
        var s := src as StandardMaterial3D
        col = s.albedo_color
        tex = s.albedo_texture
        ntex = s.normal_texture
    sm.set_shader_parameter("albedo_color", col)
    sm.set_shader_parameter("wind_strength", wind_strength)
    if tex != null:
        sm.set_shader_parameter("albedo_tex", tex)
        sm.set_shader_parameter("use_tex", true)   # ← 必须显式
    else:
        sm.set_shader_parameter("use_tex", false)
    if ntex != null:
        sm.set_shader_parameter("normal_tex", ntex)
        sm.set_shader_parameter("use_normal", true)
    else:
        sm.set_shader_parameter("use_normal", false)
    _wind_mats[key] = sm
    return sm
```

---

## 11. Godot：分块加载 + 只由地形提供碰撞

```gdscript
const SOLID_MATS := ["DS_ground", "DS_terrain", "DS_road", "DS_sand_flat"]

func _load_chunk(k: Vector2i) -> void:
    var dir := "%s/c_%d_%d" % [CHUNK_ROOT, k.x, k.y]
    var holder := Node3D.new()
    holder.name = "chunk_%d_%d" % [k.x, k.y]
    holder.position = Vector3.ZERO      # 顶点已是世界坐标 → 无接缝
    add_child(holder)

    var got := false
    for part in ["terrain", "content"]:
        var p := "%s/%s.glb" % [dir, part]
        if not ResourceLoader.exists(p):
            continue
        var packed: PackedScene = load(p)
        if packed == null:
            continue
        var n: Node3D = packed.instantiate()
        n.name = part
        holder.add_child(n)
        got = true
        if enable_wind:
            _apply_wind(n)
        # **碰撞只由地形提供。** 给几千个植被网格建 trimesh
        # 会让三角面从 1.3 万/块 涨到 300 万（跨 24 块），直接把 move_and_slide 压垮。
        if enable_collision and part == "terrain":
            _build_collision(n)
    if got:
        _loaded[k] = holder
```

```gdscript
func _build_collision(root: Node) -> void:
    """每块建**一个**合并的 ConcavePolygonShape3D（世界空间三角面）。"""
    var faces := PackedVector3Array()
    for mi in _all_mesh_instances(root):
        if not _is_solid_mat(_mat_key(mi)):
            continue
        var mesh := mi.mesh
        var xf := mi.global_transform
        for s in mesh.get_surface_count():
            var arr := mesh.surface_get_arrays(s)
            var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
            var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
            if idx.is_empty():
                continue
            var i := 0
            while i + 2 < idx.size():
                faces.append(xf * vs[idx[i]])
                faces.append(xf * vs[idx[i + 1]])
                faces.append(xf * vs[idx[i + 2]])
                i += 3
    if faces.is_empty():
        return
    var shape := ConcavePolygonShape3D.new()
    shape.set_faces(faces)
    var cs := CollisionShape3D.new()
    cs.shape = shape
    root.add_child(cs)
```

---

## 12. Godot：世界空间 AABB 诊断

**局部 AABB 会让你把相机放错。** 我用它定位过两次问题。

```gdscript
func print_world_aabb(inst: Node3D) -> void:
    var bb := AABB()
    var first := true
    for mi in _all_mesh_instances(inst):
        # get_aabb() 是**局部**的；必须乘 global_transform 才是世界空间
        var a: AABB = mi.global_transform * mi.get_aabb()
        if first:
            bb = a
            first = false
        else:
            bb = bb.merge(a)
    print("[aabb] pos=", bb.position, " 顶=", bb.position.y + bb.size.y)
```

---

## 13. 独立验收相机（仰视 / 俯瞰）

游戏里的 `pitch` 会被钳制，第三人称枢轴仰角一大就转到地下。
**验收要用独立的自由相机。**

```gdscript
func _setup_under(args: PackedStringArray) -> bool:
    """从树下往上看。**必须自己关雾** —— 否则上方全是雾，叶幕糊白。"""
    var env: Environment = ($"../WorldEnvironment" as WorldEnvironment).environment
    if env:
        env.fog_enabled = false
        env.ambient_light_energy = 0.32
    for n in ($"../DayNight" as Node3D).get_children():
        if n is DirectionalLight3D:
            n.light_energy = maxf(n.light_energy, 1.6)

    var h := 0.0
    var dx := 0.0
    var dz := 0.0
    for a in args:
        if a.begins_with("--under="): h = a.substr(8).to_float()
        elif a.begins_with("--dx="):  dx = a.substr(5).to_float()
        elif a.begins_with("--dz="):  dz = a.substr(5).to_float()
    if h <= 0.0:
        return false

    # **不要用射线找地面高度**：_ready() 在第 1 帧执行，
    # 而分块与碰撞体是之后若干帧才流式加载的，此刻射线打不到任何东西。
    var pc: Vector3 = player.global_position + Vector3(dx, 0.0, dz)
    var cam := Camera3D.new()
    cam.fov = 80.0
    cam.near = 0.3
    cam.far = 20000.0
    add_child(cam)
    cam.position = pc + Vector3(0.0, h, 0.0)
    cam.rotation_degrees = Vector3(62.0, 0.0, 0.0)
    cam.current = true
    return true
```

---

## 14. 单件孤立验证台（Blender）

**最小验证单位是"一个构件"，不是"一个区域"。**
实测：铺 35 块要 **103 分钟**；单件验证 **约 10 秒**。

```python
def preview_one(build_fn, name, dist=100.0, azimuth=35.0):
    """只构建一个构件，打印实际尺寸，渲一张图。

    打印尺寸比看图更早、更准地告诉你"这个构件不对" ——
    实测：展幅 19.2m 这个数字让我立刻知道树冠是根柱子（比例 3:1）。
    """
    objs = build_fn(seed=7)

    xs, ys, zs = [], [], []
    for o in objs:
        o.data.update()
        for v in o.data.vertices:
            p = o.matrix_world @ v.co
            xs.append(p.x); ys.append(p.y); zs.append(p.z)
    print(f"[iso] 构件数 {len(objs)}  顶点 {len(xs)}")
    print(f"[iso] 高 {max(zs):.1f}m  水平展幅 "
          f"{max(xs)-min(xs):.1f} x {max(ys)-min(ys):.1f} m")

    setup_camera_and_light(max(zs), dist, azimuth)   # 斜上方看全株
    bpy.context.scene.render.filepath = os.path.join(OUT, name + ".png")
    bpy.ops.render.render(write_still=True)
```

---

## 15. 依赖表自检

```python
def check_deps(art_root):
    """检查依赖表里的文件是否都存在。
    漏文件会导致"改了代码，重建只要 1 秒"这种**假命中**。"""
    missing = []
    for part, files in PART_DEPS.items():
        for fn in files:
            if not os.path.exists(os.path.join(art_root, fn)):
                missing.append((part, fn))
    if missing:
        for p, f in missing:
            print(f"[deps] 缺失: {p} -> {f}")
    return missing
```
