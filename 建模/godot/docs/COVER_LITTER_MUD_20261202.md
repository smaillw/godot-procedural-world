# 地表覆盖设计：林下落叶层 / 湿泥滩泥壳（2026-12-02）

> 本轮只做 **林地落叶层** 与 **湿泥滩湿泥壳** 两类覆盖的独立模块和独立资产。
> 目标覆盖率直接读 `scripts/play/cover_rules.gd` 的 `leaf` / `mud` 模块；
> **没有改 `world_gen.gd`**，`QUAD_ALIAS` / mask / MultiMesh 的正式集成留到下一轮统一做。
>
> 先看两张铺装图：
>
> ![林下落叶 20×20m 铺装](cover_litter_20261202/cover_litter_layout.png)
>
> ![湿泥滩 20×8m 岸带铺装](cover_mud_20261202/cover_mud_layout.png)
>
> 七件资产对照：[COVER_LITTER_MUD_20261202_contact.png](COVER_LITTER_MUD_20261202_contact.png)

---

## 0. 结论

| 项 | 林下落叶层 | 湿泥滩泥壳 |
|---|---|---|
| 覆盖模块 | `cover_rules.gd` → `forest.leaf = 0.55` | `cover_rules.gd` → `lake.mud = 0.02`（biome 口径） |
| 局部目标 | 0.55（不额外除 mask；林地 mask 由 `weight` 乘） | 0.02 ÷ 岸带占比 0.05 = **0.40** |
| 实际覆盖率 | 0.565（含枯枝/腐叶堆） | 0.407 名义；60×3m 探针 0.386 |
| 铺装 | 3.2 m 方格接受，毯垫 55/45 两版随机 | 按面积算槽位，湿/干壳 67/33，0.45 概率插踩踏痕 |
| 单件面数 | 毯垫 296/312，枯枝 76，腐叶堆 118 | 湿壳 294，干壳 192，踩踏 78 |
| 60×60 m 块 | **453 实例 / 92,926 tri** | **240 实例 / 53,520 tri**（5% 岸带） |
| 每 100 m² | 12.1 实例 / 2,546 tri（25.5 tri/m²） | 7.6 实例 / 1,549 tri（15.5 tri/m²，岸带内） |
| 颜色绑定 | 资产中性暖棕，实例乘树种/季节/湿度 tint | 资产直接用色板 F 湿泥色，实例只做雨天/踩踏微调 |
| 资产 | `assets/quad/qt_cover_litter_*.glb` | `assets/quad/qt_cover_mud_*.glb` |

两个模块都按上一轮 `cover_gravel.gd` / `cover_scree.gd` / `cover_snow.gd` 的接口写：
`ASSETS` + `target_coverage()` + `coverage_estimate()` + `budget_per_100m2()` +
`design_check()` + `make_material()` + `layout()`。下一轮集成可以直接照抄调用方式。

---

## 1. 文件边界

新增（全部独立文件，未改动既有资产/脚本）：

| 路径 | 作用 |
|---|---|
| `scripts/play/cover_litter.gd` | 落叶层模块：目标覆盖率、密度、颜色绑定、`layout()` |
| `scripts/play/cover_mud.gd` | 湿泥壳模块：岸带局部目标、密度、颜色绑定、`layout()` |
| `assets/quad/qt_cover_litter_mat_a.glb` | 落叶毯垫 A，3.50×3.06×0.08 m，296 tri |
| `assets/quad/qt_cover_litter_mat_b.glb` | 落叶毯垫 B，3.78×3.03×0.08 m，312 tri |
| `assets/quad/qt_cover_litter_twigs.glb` | 枯枝束，1.00×0.61×0.08 m，76 tri |
| `assets/quad/qt_cover_litter_rot.glb` | 腐叶堆，0.94×0.76×0.08 m，118 tri |
| `assets/quad/qt_cover_mud_shell_wet.glb` | 湿泥壳，3.40×2.42×0.07 m，294 tri |
| `assets/quad/qt_cover_mud_shell_dry.glb` | 干泥壳，3.58×2.56×0.09 m，192 tri |
| `assets/quad/qt_cover_mud_tread.glb` | 踩踏痕，0.95×0.70×0.05 m，78 tri |
| `../../cover-procedural/scripts/build_cover_assets.py` | Blender 生成器（独立工程目录） |
| `../../cover-procedural/scripts/make_contact_sheet.py` | 七件资产对照表 |
| `tools_scratch/_shot_cover_litter_mud.gd` | 引擎内铺装/单件预览 |
| `tools_scratch/probe_cover_litter_mud.gd` | 60×60 块实例/面数探针 |
| `docs/cover_litter_20261202/` | 落叶单件 + 铺装 + 俯视 PNG |
| `docs/cover_mud_20261202/` | 泥壳单件 + 铺装 + 俯视 PNG |

未改：`world_gen.gd`、`cover_rules.gd`、`assets/quad` 里已有的任何文件。

---

## 2. 覆盖率怎么落

### 2.1 落叶层

`cover_rules.gd` 给的是 biome 面积口径：

```
forest.leaf = 0.55
plain.leaf  = 0.02
```

林地内部还有树冠投影、林缘、小径、水边，这些由集成层的 `surface.weight` /
`surface.blocked` 乘掉；模块本身不再二次除 mask，避免把「0.55」又缩一遍。

毯垫有效面积：

```
BED_SIZE  = 3.5 m
BED_FILL  = 0.66
bed_area  = 3.5 × 3.5 × 0.66 = 8.085 m²
CELL_STEP = 3.2 m
cell_area = 10.24 m²
accept    = 0.55 × 10.24 / 8.085 = 0.697
```

即每个 3.2 m 格有 69.7% 概率放一块毯垫，毯垫本身再按 55/45 随机 A/B 版。
枯枝（0.50）和腐叶堆（0.28）是毯垫的**附加件**，不单独占格。
三项合起来实际覆盖率 **0.565**，比 0.55 高 1.5 个百分点，属于可接受溢出。

`plain` 的 0.02 走同一套公式，accept = 0.025，约每 400 m² 才有一块毯垫，
不会把草原误铺成林地。

### 2.2 湿泥滩

`cover_rules.gd` 给的是 biome 口径的 `lake.mud = 0.02`。湿泥滩不是完整 biome，
只是水域边的一条窄带，所以必须先换算成岸带局部目标：

```
local = clamp(target_biome / mask_fraction, 0, 1)
mask_fraction = 岸带面积 / biome 面积
```

默认 `MASK_FRACTION = 0.05`（岸带约占 biome 5%）：

```
local = 0.02 / 0.05 = 0.40
```

也就是说：**全局仍只占 biome 的 2%，但岸带内是 40% 的泥壳覆盖**。
岸带越窄（mask 越小），局部越连续；例如 3% 岸带 → 局部 0.67。
`cover_mud.gd` 提供 `mask_fraction(band_area, biome_area)` 让集成层直接算。

`forest.mud = 0.02` 同理，适用于林地水塘边；`desert.mud = 0.08` / `mine.mud = 0.10`
不是湿泥滩，仍由上一轮 `cover_scree.gd` 的 `trod` 处理，本模块不抢。

---

## 3. 形态

### 3.1 落叶层（`cover_litter.gd`）

- **毯垫 A/B**：两层薄底盘 + 22~24 片大叶（0.30~0.55 m，1 quad/2 tri）
  + 7 片中脊抬起的折叶（4 quad/8 tri）+ 4~5 根细方块枯枝。
  A 版 22 平叶 + 7 折叶 + 4 枝，B 版 24 + 7 + 5，B 版轮廓更横、更密。
  一部分叶片伸出底盘，压住「棕色圆饼」感；所有叶面都抬到第二层顶面之上，
  俯视先读到叶片和枯枝，再读到暗色底盘。
- **枯枝束**：6 根交叉枯枝 + 2 片残叶，1.0×0.6 m；专门补在毯垫边缘，
  打散 3.2 m 网格的重复感。
- **腐叶堆**：0.9×0.8 m 暗湿小丘，8 片折叶 + 2 片浅色湿斑；只在 28% 的毯垫内出现。

### 3.2 湿泥壳（`cover_mud.gd`）

- **湿壳**：三层错位泥板——外干缘（y≈3 cm）→ 半干层（y≈4.2 cm）→ 湿心（y≈5.2 cm）。
  湿心顶面铺 4 排 × 2 段断开的细泥纹（不是一根根直棍）、4 条水膜亮片、2 组浅踩踏暗斑。
- **干壳**：两层干板 + 6 条随机起点、两段折线的细裂纹 + 4 片翘边 + 3 个干泥薄楔。
- **踩踏痕**：两组脚印（脚跟/脚掌/脚尖各 1 quad）+ 翻泥脊，0.95×0.70 m；
  按 0.45 概率插在壳间，朝向跟 `shore_yaw`。

资产局部 **+X = 干侧**，实例按岸法线对齐（`shore_yaw ± 0.18 rad`），
不能像落叶那样全随机，否则干湿色阶会逆着水线。

---

## 4. 几何与面数预算

全部四边形、平直着色、单材质、顶点色 `COLOR_0`（线性），
与 `quad-procedural` 的 qt 资产同管线。单件上限沿用上一轮地被的 **≤ 320 tri**。

| 资产 | 包围盒 (m) | min.y | max.y | quads | tri | 预算 |
|---|---|---:|---:|---:|---:|---|
| `qt_cover_litter_mat_a` | 3.50 × 3.06 | 0 | 0.080 | 148 | **296** | ✅ |
| `qt_cover_litter_mat_b` | 3.78 × 3.03 | 0 | 0.082 | 156 | **312** | ✅ |
| `qt_cover_litter_twigs` | 1.00 × 0.61 | 0 | 0.077 | 38 | **76** | ✅ |
| `qt_cover_litter_rot` | 0.94 × 0.76 | 0 | 0.083 | 59 | **118** | ✅ |
| `qt_cover_mud_shell_wet` | 3.40 × 2.42 | 0 | 0.067 | 147 | **294** | ✅ |
| `qt_cover_mud_shell_dry` | 3.58 × 2.56 | 0 | 0.077 | 96 | **192** | ✅ |
| `qt_cover_mud_tread` | 0.95 × 0.70 | 0 | 0.039 | 39 | **78** | ✅ |

原点水平居中、`min.y = 0` 已烘死；集成时只按「原点 + sink」贴地，
不需要再查包围盒。

---

## 5. 密度与落位

### 落叶层

| 参数 | 值 | 说明 |
|---|---|---|
| `CELL_STEP` | 3.2 m | 毯垫 3.5 m，约 9% 重叠，减少孤岛感 |
| `BED_SIZE` / `BED_FILL` | 3.5 m / 0.66 | 单块有效 8.085 m² |
| 毯垫 scale | 0.92~1.08 | 随机 yaw 0~2π |
| 毯垫 sink | 0.020 m | |
| 枯枝概率 / scale / sink | 0.50 / 0.85~1.20 / 0.012 | 毯垫边缘 ±1.1 m |
| 腐叶堆概率 / scale / sink | 0.28 / 0.85~1.15 / 0.015 | 毯垫内 ±0.85 m |
| 坡限 | 毯垫 24°，附加件 28° | 陡坡只留少量枯枝/腐叶堆 |

### 湿泥壳

| 参数 | 值 | 说明 |
|---|---|---|
| 槽位 | `round(area × local / bed_area)` | 窄带直接按面积算，不依赖 3.6 m 方格 |
| `bed_area` | 3.4 × 3.4 × 0.66 = 7.630 m² | 湿/干共用名义面积 |
| 湿/干权重 | 0.67 / 0.33 | |
| 壳 scale | 0.88~1.10 | yaw = `shore_yaw ± 0.18` |
| 壳 sink | 0.012 m | |
| 踩踏概率 / scale / sink | 0.45 / 0.85~1.20 / 0.008 | 只插在坡 ≤16° 的壳上 |
| 坡限 | 壳 18°，踩踏 16° | |
| `MASK_FRACTION` | 0.05 | 可在 `surface.mask_fraction` 覆盖 |

> 窄带说明：60×3 m 带如果还用世界对齐 3.6 m 方格，格心会落在带外，
> 实测只剩 4 个实例。`cover_mud.layout()` 因此改成「按面积算槽位 + rect 锚定抖动网格」，
> 3 m 宽带也能稳定铺到局部目标。集成时建议对相邻 chunk 用**重叠 1 格**的 rect 调用，
> 避免带边缘被裁。

---

## 6. 实例与面数估算

以下均为 `tools_scratch/probe_cover_litter_mud.gd` 实测（平地、权重 1、seed 固定）：

### 6.1 落叶层（forest，目标 0.55）

60×60 m 块（3,600 m²）：

```
instances = 453        tris = 92,926        coverage = 0.565
mat_a 145 / mat_b 99 / twigs 132 / rot 77
```

换算：

| 面积 | 实例 | tri |
|---|---:|---:|
| 100 m² | 12.1 | 2,546 |
| 64×64 m（4,096 m²） | 496 | 104,278 |
| 100×100 m（10,000 m²） | 1,211 | 254,585 |
| 60×60 m（3,600 m²） | 453 | 92,926 |

`plain` 目标 0.02：每 100 m² 约 **0.44 实例 / 88 tri**，60×60 块约 16 实例 / 3,150 tri。
即草原上几乎看不到落叶，只有零星几块。

### 6.2 湿泥壳（lake，biome 0.02 / 岸带 0.40）

60×3 m 岸带（180 m²，mask 0.05）：

```
instances = 12        tris = 2,676        coverage = 0.386
wet 7 / dry 2 / tread 3
```

按 5% 岸带折算到 60×60 m biome（3,600 m²）：

```
instances = 240        tris = 53,520
```

名义每 100 m² 岸带：**7.6 实例 / 1,549 tri / 15.5 tri/m²**。
100×100 m biome（岸带 500 m²）约 **38 实例 / 7,744 tri**。

### 6.3 与上一轮地被的量级对比

| 覆盖 | 60×60 m 块 tri | 相对满草毯（≈55 万） | 备注 |
|---|---:|---:|---|
| 满草毯 | ≈550,000 | 100% | 上一轮基线 |
| 雪壳 | ≈160,000 | 29% | 上一轮 |
| **林下落叶** | **92,926** | **17%** | 0.55 覆盖 |
| **湿泥滩泥壳** | **53,520** | **10%** | 5% 岸带、局部 0.40 |

落叶比雪壳更轻，因为毯垫是 3.5 m 级的大块，实例数只有 453；
泥壳更轻，因为岸带面积本身只占 biome 的 5%。

---

## 7. 颜色绑定

### 7.1 落叶层

资产只烘「中性暖棕 + 明暗」，不烘死某个树种。`COLOR_BIND` 语义 → 色板键：

| 语义 | 色板键 | 线性 RGB |
|---|---|---|
| `mat_dark` | `litter_d` | 0.061, 0.038, 0.019 |
| `mat_mid` | `litter` | 0.147, 0.087, 0.042 |
| `mat_light` / `leaf_warm` | `litter_l` / `leaf_warm` | 0.258, 0.153, 0.072 / 0.262, 0.144, 0.060 |
| `leaf_pale` | `leaf_pale` | 0.397, 0.231, 0.105 |
| `leaf_dark` / `rot` | `litter_rot` | 0.040, 0.030, 0.017 |
| `twig` / `twig_dark` | `twig` / `twig_d` | 0.107, 0.063, 0.033 / 0.048, 0.030, 0.015 |

实例 tint（`tint_for(dominant, season, wetness)`）：

| 优势树种 | tint | 读感 |
|---|---|---|
| oak / verdant | 1.00, 0.97, 0.88 / 0.96, 1.00, 0.90 | 中性暖褐 / 微绿 |
| birch | 1.06, 1.02, 0.92 | 偏亮黄褐 |
| cherry / blossom | 1.10, 0.84, 0.90 / 1.12, 0.86, 0.93 | 偏粉 |
| conifer / snowpine | 0.86, 0.90, 0.80 / 0.84, 0.90, 0.86 | 偏冷褐 |
| amethyst / glowmoon | 0.96, 0.88, 1.04 / 0.92, 0.96, 1.02 | 偏冷紫蓝 |
| 季节 autumn | × 1.14, 0.94, 0.76 | 暖黄 |
| 湿度 wetness | lerp 到 0.74, 0.78, 0.82 | 湿腐叶压暗偏冷 |

上界压到 1.25，避免过曝；预览用的是 oak + autumn + wetness 0.18。

### 7.2 湿泥壳

资产直接用温带生存色板 F 的泥色（线性）：

| 语义 | 色板键 | 线性 RGB | 用途 |
|---|---|---|---|
| `wet_core` | `wet_core` | 0.042, 0.026, 0.017 | 湿心 |
| `damp` | `damp` | 0.089, 0.056, 0.032 | 半干层 |
| `dry_rim` | `dry_rim` | 0.150, 0.100, 0.060 | 外干缘 |
| `ripple_light` | `light` | 0.209, 0.136, 0.080 | 水膜/翘边 |
| `crack_dark` | `dark` | 0.024, 0.015, 0.010 | 裂纹/踩踏暗部 |
| `tread_dark` | `tread` | 0.105, 0.078, 0.052 | 踩踏痕 |

实例 tint 只做小修正：

| 层 | tint | 粗糙度 |
|---|---|---|
| wet | 0.94, 0.98, 1.03 | 0.72（雨天 0.58） |
| dry | 1.04, 1.00, 0.95 | 0.92 |
| tread | 0.76, 0.79, 0.84 | 0.66（雨天 0.58） |

雨天统一再乘 `RAIN_TINT = 0.90, 0.94, 0.99`。
**颜色方向由几何保证**：+X 干侧、-X 湿侧；实例只转 `shore_yaw`，不做全随机 yaw。

---

## 8. 实现契约（下一轮集成直接照这个接）

### 8.1 模块 API

两个模块都提供：

```gdscript
const RULES := preload("res://scripts/play/cover_rules.gd")
const ASSETS := {...}                 # key → {path, tri, size, kind}
const COLOR_BIND := {...}             # 语义 → 色板键

static func target_coverage(biome := "forest") -> float
static func bed_area() -> float
static func accept_probability(biome := "forest") -> float
static func coverage_estimate(biome := "forest") -> float
static func budget_per_100m2(biome := "forest") -> Dictionary
static func estimate_for_area(area_m2, biome := "forest") -> Dictionary
static func design_check(biome := "forest") -> Dictionary
static func load_scene(key: String) -> PackedScene
static func make_material() -> StandardMaterial3D
static func tint_for(...) -> Color
static func layout(rect: Rect2, seed: int, surface := {}) -> Array
```

`layout()` 返回描述数组，不建节点：

```gdscript
{ "res": "mat_a", "kind": "bed", "layer": "leaf",
  "x": 12.3, "y": 0.71, "z": -4.5,
  "yaw": 2.13, "scale": 1.04, "tint": Color(1.05, 0.95, 0.82, 1) }
```

`surface` 可选回调：

| 键 | 签名 | 用途 |
|---|---|---|
| `ground_y` | `(x, z) -> float` | 地面高度 |
| `weight` | `(x, z) -> float` | 林地/岸带 mask，0..1 |
| `slope` | `(x, z) -> float` | 坡度（度） |
| `blocked` | `(x, z) -> bool` | 小径/水边/建筑 |
| `tint` | `(x, z) -> Color` | 逐实例乘子（可含树种色） |
| `shore_yaw` | `(x, z) -> float` | 泥壳专用：+X = 干侧 |
| `mask_fraction` | `float` | 泥壳专用：岸带面积占比，默认 0.05 |
| `season_wet` | `float` | 泥壳专用：雨天压暗/压光 |

### 8.2 集成时要做的（本轮不做）

1. `world_gen.gd` 的 `QUAD_ALIAS` 增加 7 个键：
   `cover_litter_mat_a/b`、`cover_litter_twigs`、`cover_litter_rot`、
   `cover_mud_wet/dry`、`cover_mud_tread`。
2. 落叶：在 forest / plain 的地被 pass 里调 `cover_litter.layout(rect, seed, surface)`；
   `surface.weight` 用树冠投影 × 林缘羽化，`blocked` 压掉小径与水面 0.8 m 内。
3. 泥壳：只在 lake / forest 岸带调 `cover_mud.layout(rect, seed, surface)`；
   `mask_fraction = band_area / biome_area`，`shore_yaw` 取水线外法线；
   对相邻 chunk 用重叠 1 格的 rect，避免带边缘裁切。
4. 每个 `res` 建一张 MultiMesh（7 张），`material_override` 用
   `mod.make_material()`，`albedo_color` 取 `it.tint`；`cast_shadow = OFF`。
5. 距离 LOD：>45~55 m 只保留毯垫/湿壳，不铺枯枝/腐叶堆/踩踏痕；
   或按 chunk 距离整层跳过。

---

## 9. 风险与后续

- **重复感**：毯垫只有 A/B 两版；3.2 m 格 + 随机 yaw/scale 能压住大部分，
  但大面积林地仍可能看出循环。后续可加 C 版（纯枯枝+腐叶）或把 A/B 做 4 向旋转变体。
- **窄带接缝**：`cover_mud.layout()` 锚在 rect 上，单独 chunk 生成时带边缘可能被裁；
  集成时用重叠 rect，或对整条岸带一次性 layout。
- **覆盖率离散**：60×3 m 带实测 0.386，名义 0.407；9 个槽位的离散导致 ±3 个百分点，
  属正常。需要更贴目标时，把小面积 rect 的 slots 改成概率取整（保留小数期望）。
- **泥壳辨识度**：泥色与岸滩地面接近，靠干缘、细泥纹、踩踏暗斑区分。
  如果实机偏平，可把外干缘再抬 1~2 cm，或把 `dry_rim` 提亮 5%。
- **落叶可读性**：单叶已放大到 0.30~0.55 m，近景能读成叶片；远景仍会退成色块，
  靠物种 tint、枯枝/腐叶堆和底盘明度差建立层次。若镜头更近，可再加一版
  「大叶 + 叶脉折面」的 hero 资产。
