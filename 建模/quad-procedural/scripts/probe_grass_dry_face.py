"""诊断：定位 qt_grass_dry 在 4_right (0.545,0.302) 处压到的草叶编号。

一次性探针（不入管线）。做法：
  1) 只 import build_quad_set 的色板 / 助手（用 --only __none__ 掐掉模块级构建循环）；
  2) 调 build_grass_dry 建同款几何，Q.build 成 Blender 对象；
  3) 复刻 six_view.gd 的 right 机位（yaw 90 / pitch 10 / FOV 38 / dist=2.35*maxdim）；
  4) 沿该像素的视线做 obj.ray_cast，得到面号 → 叶号（每叶 4 quad，面号//4）；
  5) 打印命中面与邻域各面的法线、与太阳/补光的夹角，判断该给哪片叶偏置。

用法：
  blender.exe --background --factory-startup --python probe_grass_dry_face.py
"""
import sys, os, math
import bpy
from mathutils import Vector

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.argv = [os.path.join(HERE, "build_quad_set.py"), "--", "--only", "__none__"]
import build_quad_set as B
import quad_lib as Q

b, name = B.build_grass_dry()
ob = Q.build(name, b)
me = ob.data

# ---- AABB（Blender 坐标）----
xs = [p[0] for p in b.pos]
ys = [p[1] for p in b.pos]
zs = [p[2] for p in b.pos]
cen = Vector(((min(xs) + max(xs)) * 0.5, (min(ys) + max(ys)) * 0.5,
              (min(zs) + max(zs)) * 0.5))
maxdim = max(max(xs) - min(xs), max(ys) - min(ys), max(zs) - min(zs))
dist = max(0.35, 2.35 * maxdim)

# ---- right 机位（six_view）：glTF dir=(sin(yaw)cos(p), sin(p), -cos(yaw)cos(p))
yaw, pitch = math.radians(90.0), math.radians(10.0)
d_g = (math.sin(yaw) * math.cos(pitch), math.sin(pitch),
       -math.cos(yaw) * math.cos(pitch))
# glTF -> Blender：(x, y, z) -> (x, -z, y)
d_b = Vector((d_g[0], -d_g[2], d_g[1]))
cam = cen + d_b * dist
fwd = (cen - cam).normalized()
up_w = Vector((0.0, 0.0, 1.0))
right = fwd.cross(up_w).normalized()
up = right.cross(fwd).normalized()
tn = math.tan(math.radians(38.0) * 0.5)


def ray(u, v):
    ndx, ndy = 2.0 * u - 1.0, 1.0 - 2.0 * v
    d = (fwd + right * (ndx * tn) + up * (ndy * tn)).normalized()
    return cam, d


# ---- 光照方向（Godot DirectionalLight 沿 -Z 出射）----
def light_dir(rot_deg):
    y = math.radians(rot_deg[1]); x = math.radians(rot_deg[0])
    cy, sy, cx, sx = math.cos(y), math.sin(y), math.cos(x), math.sin(x)
    # Basis = Ry * Rx（Godot 默认 YXZ），第三列 = R@(0,0,1)
    col = (sy * cx, -sx, cy * cx)
    l = (-col[0], -col[1], -col[2])       # 出射方向
    return Vector((l[0], -l[2], l[1])).normalized()   # -> Blender


sun = light_dir((-52.0, -38.0 + 90.0, 0.0))
fill = light_dir((-30.0, 155.0 + 90.0, 0.0))
print("[probe] center", tuple(round(c, 4) for c in cen), "dist", round(dist, 3))
print("[probe] sun_dir(blender)", tuple(round(c, 3) for c in sun))

for (u, v) in ((0.545, 0.302), (0.535, 0.302), (0.555, 0.302),
               (0.545, 0.292), (0.545, 0.312)):
    o, d = ray(u, v)
    hit, loc, nrm, fi = ob.ray_cast(o, d)
    if not hit:
        print("[ray] %.3f,%.3f  miss" % (u, v))
        continue
    leaf = fi // 4 if fi < 52 else -1
    n = nrm.normalized()
    ds = n.dot(-sun)
    df = n.dot(-fill)
    print("[ray] %.3f,%.3f face=%d leaf=%d loc=(%.3f,%.3f,%.3f) n=(%.2f,%.2f,%.2f) "
          "sun=%.2f fill=%.2f" % (u, v, fi, leaf, loc.x, loc.y, loc.z,
                                  n.x, n.y, n.z, ds, df))

print("[map] 暗带横向扫描 v=0.302, u=0.520..0.560")
for i in range(0, 21):
    u = 0.520 + i * 0.002
    o, d = ray(u, 0.302)
    hit, loc, nrm, fi = ob.ray_cast(o, d)
    print("   u=%.3f face=%s h=%.3f" % (u, (fi if hit else "miss"),
                                        (loc.z if hit else -1.0)))
print("[map] 暗带纵向扫描 u=0.545, v=0.270..0.330")
for i in range(0, 13):
    v = 0.270 + i * 0.005
    o, d = ray(u, v)
    hit, loc, nrm, fi = ob.ray_cast(o, d)
    print("   v=%.3f face=%s h=%.3f" % (v, (fi if hit else "miss"),
                                        (loc.z if hit else -1.0)))

print("[faces] quads=%d verts=%d" % (len(b.q), len(b.pos)))
for fi in range(52, min(len(b.q), 112)):
    poly = me.polygons[fi]
    c = poly.center
    n = poly.normal
    print("   f%-3d c=(%.3f,%.3f,%.3f) n=(%.2f,%.2f,%.2f) sun=%.2f"
          % (fi, c.x, c.y, c.z, n.x, n.y, n.z, n.dot(-sun)))


