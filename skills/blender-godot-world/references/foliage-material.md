# 叶簇贴图与面片材质配方

这份是**正面做法** —— 一个可用的完整方案，而不是坑的清单。

---

## 一、程序化叶簇贴图

### 1.1 为什么不用实体几何

实测结论：**实体锥体/球冠做不出"树冠茂密"**。

* 锥形针叶树**底部收窄**，正下方本来就盖不住
* 实体要"盖上"必须真的**互相穿插**，穿插多了几何互相打架、看起来更假
* 而真实森林的郁闭感来自**大量可以互相重叠的 alpha 裁切面片**：
  边缘是碎的、有孔隙，光能透过去

**而且面片极省**：一块大叶面只占 **2 个三角面**。

### 1.2 五个设计决定

| 决定 | 原因 |
|---|---|
| **alpha 硬阈值化** | 引擎用 alpha 裁切（不是混合）。软渐变会被切成锯齿。**4 倍超采样后把 alpha 阈值化** |
| **轮廓加角向噪声** | 干净的圆轮廓一眼就是"贴了张圆贴纸"。用几条低频瓣叠加扰动边界 |
| **径向密度用 `r^0.55`** | 把叶子往中心压，中心密到看不见后面 —— **面片是平的，中心有洞会"穿透"** |
| **明暗画进贴图** | 面片没有体积明暗。朝上偏亮偏黄、朝下偏暗偏蓝 —— 这是"密集感"的一大半 |
| **sRGB 与线性对齐** | 调色板里的基色是**线性**值，贴图是 **sRGB** 字节。两边要换算对齐，否则混在一起会跳色 |

### 1.3 两种贴图，用途不同

| 类型 | 特征 | 用途 |
|---|---|---|
| **簇状**（中心一团） | 有中心、密、轮廓碎 | **小面片**（枝头叶簇）。单片就是一团叶子 |
| **平铺**（无缝） | 均匀密布、**没有中心** | **大面积叶面**（UV 重复铺开）|

**平铺贴图必须无缝**：每片叶子在 **3×3 个偏移位置**各画一遍，
超过边界的画到对面 → 四边天然接续。
用簇状贴图去平铺会出现**可见的网格重复**。

### 1.4 针叶要有"枝团"，不能只画细针

第一版我画了一根根细针，实测**不透明像素只有 3.4%** ——
那是几根毛，不是针叶簇，做出来的树冠等于没有。

**真实针叶枝条是"一个有厚度的团"，边缘才有散开的针。**
分两层画：
1. **实心锥形枝团**（挡光）
2. **边缘散针**（把轮廓打碎）

改完覆盖率 3.4% → **28%**。

### 1.5 覆盖率参考值

| 类型 | 目标不透明像素 |
|---|---|
| 阔叶簇 | 60~70% |
| 灌木 | 55~65% |
| 针叶枝团 | 25~35% |
| 平铺（无缝） | 50~65% |

### 1.6 尺度公式（最容易漏）

```
叶子的世界尺寸 = (叶面宽度 ÷ UV 重复次数) × 叶子在贴图里占的比例
```

**每次做新贴图都算一遍。** 目标参考值：

| 用途 | 世界尺寸/片 |
|---|---|
| 森林阔叶/针叶 | **10~20cm** |
| 灌木 | 5~12cm |
| 蕨类小羽片 | 3~8cm |

### 1.7 法线贴图（从 alpha 推）

把贴图的 **alpha 当高度场**：3×3 均值平滑 → 中心差分求梯度 → 写成切空间法线。

```python
h = alpha / 255.0
# 平滑（避免硬裁切边缘产生刀锋状法线）
hs = 3x3 均值(h)
gx[:, 1:-1] = (hs[:, 2:] - hs[:, :-2]) * 0.5
gy[1:-1, :] = (hs[2:, :] - hs[:-2, :]) * 0.5
nx, ny, nz = -gx*strength, -gy*strength, 1.0
# 归一化后映到 [0,1] 存成 RGB
```

---

## 二、面片几何

### 2.1 一块叶面的两个基向量

```python
# tilt=0 时：叶面**水平平铺**（不是竖墙！）
for (sx, sy) in ((-hw,-hd), (hw,-hd), (hw,hd), (-hw,hd)):
    verts.append((px + sx*ca - sy*sa*cp,      # ca,sa = cos/sin(yaw)
                  py + sx*sa + sy*ca*cp,      # cp,sp = cos/sin(tilt)
                  pz + sy*sp + dg))           # dg = 边缘下垂量
```

* `sx` 沿水平方向 `(cos yaw, sin yaw)`
* `sy` 沿"另一个水平方向"再抬 `tilt`：`(-sin·cos, cos·cos, sin)`
* `dg` 让四周略垂 —— 纯平板看起来像塑料

### 2.2 多层叶幕的参数

| 参数 | 值 | 说明 |
|---|---|---|
| 层数 | **12~14**（树冠 20m 高）| 层距约 1.6m。4~5 层会漏光成"托盘" |
| 高度抖动 | **±0.55 层距** | 不交错就会排成整齐的行 |
| 每层片数 | 6~8 | |
| 单块尺寸 | 冠半径 × 1.15~1.85 | |
| 倾角 | ±0.22~0.30 rad | 太大就不像"平铺"了 |

### 2.3 整棵树一个 mesh

**不要一张面片建一个对象。** 一次 `from_pydata` 写入全部顶点/面/UV。

实测：对象数 18607 → 7177，单块 **171s → 19s**。

---

## 三、材质（Blender 侧）

```python
mat = bpy.data.materials.new(name)
mat.use_nodes = True
bsdf = mat.node_tree.nodes["Principled BSDF"]

img = bpy.data.images.load(path, check_existing=True)
img.pack()                                   # 打包进 .blend / .glb

n = mat.node_tree.nodes.new("ShaderNodeTexImage")
n.image = img
n.interpolation = "Linear"                   # **不要用 Closest**
nt.links.new(n.outputs["Color"], bsdf.inputs["Base Color"])
nt.links.new(n.outputs["Alpha"], bsdf.inputs["Alpha"])

# 法线图
nmap = mat.node_tree.nodes.new("ShaderNodeNormalMap")
nt.links.new(ntex.outputs["Color"], nmap.inputs["Color"])
nt.links.new(nmap.outputs["Normal"], bsdf.inputs["Normal"])

mat.use_backface_culling = False             # **面片必须双面**
mat.alpha_threshold = 0.5
```

导出 glTF 后**在文件层**把 alphaMode 改成 `MASK`（见 pitfalls.md §2.1）。

---

## 四、着色器（Godot 侧）

```glsl
shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx, alpha_to_coverage;

uniform vec4 albedo_color : source_color = vec4(1.0);
uniform sampler2D albedo_tex : source_color, hint_default_white;
uniform sampler2D normal_tex : hint_normal;
uniform bool use_tex = false;                // **必须显式开关**
uniform bool use_normal = false;
uniform float up_bias_amount : hint_range(0.0, 1.0) = 0.65;
uniform float normal_strength : hint_range(0.0, 2.0) = 0.9;

void fragment() {
    // 1) 叶片法线朝"上方"（叶片薄且半透，两面都收天空光）
    vec3 nb = normalize(mix(NORMAL, vec3(0.0, 1.0, 0.0), up_bias_amount));
    // 2) 叠加法线图扰动（顺序：先天光、后细节）
    if (use_normal) {
        vec3 nm = texture(normal_tex, UV).rgb * 2.0 - 1.0;
        nb = normalize(nb + (TANGENT * nm.x + BINORMAL * nm.y) * normal_strength);
    }
    NORMAL = nb;

    ALBEDO = albedo_color.rgb;
    ROUGHNESS = 0.62;                        // 叶片有蜡质层，半光泽
    SPECULAR = 0.28;

    if (use_tex) {
        vec4 t = texture(albedo_tex, UV);
        if (t.a < 0.5) { discard; }
        ALBEDO *= t.rgb;
        // 按叶面明暗微调粗糙度，避免整片叶幕同质
        float lum = dot(t.rgb, vec3(0.299, 0.587, 0.114));
        ROUGHNESS = clamp(0.78 - lum * 0.34, 0.35, 0.85);
    }

    // 透光近似：背面朝光时给一点暖绿自发光
    if (!FRONT_FACING) {
        float facing = abs(dot(normalize(NORMAL), normalize(VIEW)));
        EMISSION += vec3(0.16, 0.20, 0.09) * (0.45 + 0.55 * (1.0 - facing));
    }
}
```

### 风的顶点位移（可选）

```glsl
void vertex() {
    vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
    // 高度权重：下部不动，越往上摆得越厉害
    float h = clamp((VERTEX.y - height_ref) / height_span, 0.0, 1.0);
    h = h * h;
    vec2 dir = normalize(wind_dir);          // 默认值必须是**非零**向量
    float along = dot(wp.xz, dir);
    float gust = sin(along * gust_scale - TIME * gust_speed) * 0.5 + 0.5;
    float amt = wind_strength * h * (0.30 + 1.10 * gust);
    VERTEX.x += dir.x * amt;
    VERTEX.z += dir.y * amt;
    VERTEX.y -= abs(amt) * 0.10;             // 被压弯
}
```

**注意**：`wind_dir` 的默认值**不能是零向量** —— `normalize(vec2(0))` 会是 NaN，
顶点坐标变 NaN 后三角形退化，**什么都渲染不出来**。

**更好的做法**：用**顶点色**记录风的权重（trunk=0 → tips=1），
而不是用世界 Y —— 树长在不同海拔时，世界 Y 的权重会不一致。

---

## 五、贴图接入引擎的检查表

```
[ ] 采样器 magFilter = 9729 (LINEAR)、minFilter = 9987 (LINEAR_MIPMAP_LINEAR)
[ ] glTF alphaMode = MASK，cutoff = 0.5，doubleSided = true
[ ] shader render_mode 含 cull_disabled
[ ] shader 有 use_tex 显式开关，且 CPU 侧只在贴图非空时置 true
[ ] shader 显式采样 albedo_tex（自定义 shader 不会自动用材质贴图）
[ ] 贴图已 pack（否则 glb 里没有图）
[ ] 导出前的清理函数**没有**断开有贴图材质的 Base Color 连接
```
