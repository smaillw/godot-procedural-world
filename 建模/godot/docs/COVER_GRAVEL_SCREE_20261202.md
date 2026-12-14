# 高原砾石 / 矿区裸地覆盖设计（2026-12-02）

## 0. 交付边界

本轮只做两类地表覆盖的**独立资产 + 独立模块 + 预览 + 预算**，不碰 `scripts/world_gen.gd`。集成（区块生成、MultiMesh、剔除、LOD）留到下一轮统一做。

| 类型 | 模块 | 独立资产 | 预览 |
|---|---|---|---|
| 高原砾石 | `scripts/play/cover_gravel.gd` | `assets/quad/qt_cover_gravel_*.glb` ×4 | `docs/cover_gravel_20261202/` |
| 矿区裸地 | `scripts/play/cover_scree.gd` | `assets/quad/qt_cover_scree_*.glb` ×5 | `docs/cover_scree_20261202/` |

生成器：

- `tools_scratch/make_cover_gravel.py`
- `tools_scratch/make_cover_scree.py`
- 预览：`tools_scratch/_shot_cover_preview.gd`

目标覆盖率不写死在模块里：两个模块都 `preload("res://scripts/play/cover_rules.gd")`，直接读取：

```gdscript
highland.gravel = 0.30
mine.gravel     = 0.45   # 矿渣碎屑层 slag
mine.mud        = 0.10   # 踩踏土痕层 trod
```

修改 `cover_rules.gd` 后，模块里的接受概率会跟着重算；`design_check()` 会打印实际覆盖率用于对表。

---

## 1. 形态设计

### 1.1 高原砾石（highland · gravel 0.30）

口径：**大小混级、密集压地、夹少量大石块**。

| 资产 | 形态 | 用法 |
|---|---|---|
| `qt_cover_gravel_bed_a` | 2.36×2.36 m 压实砾石床。11×11 抖动格点组成约 60 个细砾格胞（每个格胞一个颜色、±1 cm 高差），上面叠 8 颗 10~24 cm 混级石 + 10 颗边缘石 | 主铺装单元，占床数 55% |
| `qt_cover_gravel_bed_b` | 同上，12×12 格点约 77 个格胞 + 8 颗混级石 + 12 颗边缘石，轮廓和石组不同 | 主铺装单元，占床数 45% |
| `qt_cover_gravel_scatter` | 1.24×1.24 m 石簇，9 颗 8~19 cm 碎石 | 床边缘打散 2.36 m 网格重复 |
| `qt_cover_gravel_boulder` | 0.68×0.62×0.56 m 大石块，带一块脚边小石 | 只压在床内，约 30% 的床出现一颗 |

读法：细砾面负责“密集压地”，大石负责“大小混级”的粗端；边缘石故意压到 0.98~1.16R，把圆盘轮廓咬碎。床整体压地 1 cm，大石压地 3 cm。

### 1.2 矿区裸地（mine · gravel 0.45 + mud 0.10）

口径：**碎渣、锈色、踩出的土痕**。

| 资产 | 形态 | 用法 |
|---|---|---|
| `qt_cover_scree_bed_a` | 2.20×2.20 m 矿渣裸地单元。11×11 抖动格点碎渣面（约 58 个格胞，锈/铁/煤色、±1 cm 高差）+ 8 块 8~20 cm 渣块 + 10 块边缘碎渣 | 主铺装单元，占床数 55% |
| `qt_cover_scree_bed_b` | 12×12 格点约 77 个格胞 + 8 块大渣 + 12 块边缘渣 | 主铺装单元，占床数 45% |
| `qt_cover_scree_shard` | 1.16×1.16 m 渣屑簇，9 块 7~17 cm 碎渣 | 床边缘、坡脚，打散网格重复 |
| `qt_cover_scree_chunk` | 0.80×0.72×0.27 m 大块矿渣/煤矸（3 块拼成） | 少量近景识别点 |
| `qt_cover_scree_trod` | 2.84×1.44 m 踩踏痕迹簇：8 个浅土痕 + 3 道拖痕 + 4 处锈渍 + 3 块小土屑；土痕之间直接露地面 | mine.mud 0.10 的落点 |

读法：碎渣面负责“碎渣、锈色”，深色煤矸/铁灰给近景对比；`trod` 不做整块底盘，远看是一条被踩出来的土路，近看是零散浅坑，不会变成浅色圆饼。

---

## 2. 几何与面数

全部资产：平直着色、无 UV、单材质、颜色只走 `COLOR_0`。下表为 GLB 实测（生成器打印）：

### 2.1 高原砾石

| 资产 | tri | verts | 包围盒 L×W×H / m | 最大单面 / m² | 朝上面占比 | GLB |
|---|---:|---:|---|---:|---:|---:|
| bed_a | 422 | 1266 | 2.36×2.36×0.17 | 0.0396 | 64% | 50.5 KB |
| bed_b | 475 | 1425 | 2.36×2.36×0.17 | 0.0348 | 64% | 56.8 KB |
| scatter | 159 | 477 | 1.24×1.24×0.16 | 0.0185 | 25% | 19.7 KB |
| boulder | 57 | 171 | 0.68×0.62×0.56 | 0.0443 | 3% | 7.8 KB |

### 2.2 矿区裸地

| 资产 | tri | verts | 包围盒 L×W×H / m | 最大单面 / m² | 朝上面占比 | GLB |
|---|---:|---:|---|---:|---:|---:|
| bed_a | 413 | 1239 | 2.20×2.20×0.16 | 0.0361 | 60% | 49.5 KB |
| bed_b | 475 | 1425 | 2.20×2.20×0.16 | 0.0343 | 61% | 56.7 KB |
| shard | 156 | 468 | 1.16×1.16×0.16 | 0.0207 | 15% | 19.4 KB |
| chunk | 48 | 144 | 0.80×0.72×0.27 | 0.0681 | 10% | 6.7 KB |
| trod | 249 | 747 | 2.84×1.44×0.05 | 0.0501 | 92% | 30.3 KB |

设计意图：床不是“一块大平板”，而是约 58~77 个 20~30 cm 的格胞拼出的细砾/碎渣面。最大单面压到 0.04 m² 左右，避免近景出现一整块大三角。

### 2.3 每 100 m² 预算（`design_check()` 实测）

| 指标 | 高原砾石 | 矿区裸地 |
|---|---:|---:|
| beds / 100 m² | 7.48 | 13.28 |
| scatter 或 shard / 100 m² | 4.11 | 6.64 |
| boulder 或 chunk / 100 m² | 2.24 | 3.32 |
| trod / 100 m² | — | 4.00 |
| **实例合计 / 100 m²** | **13.84** | **27.24** |
| **三角面 / 100 m²** | **4,118** | **8,048** |
| 三角面 / m² | 41.2 | 80.5 |

60 m 区块（3,600 m²）全部落在对应生境时的**最坏值**：

| 覆盖 | 实例 | 三角面 |
|---|---:|---:|
| 高原砾石 | ~498 | ~148 k |
| 矿区裸地 | ~981 | ~290 k |

这是“整块 60 m 全是该生境”的上界，不是常态。实际区块会被 `mine_strength` / 高原权重羽化，且应配合区块剔除和远距 LOD 使用。

---

## 3. 密度与落位

### 3.1 覆盖率反解

覆盖率 `C`、格距 `s`、床有效面积 `A_bed` 的关系：

```text
accept = C × s² / A_bed
actual = accept × A_bed / s²
```

| 层 | 格距 s | 床/簇有效面积 | 目标 C | 接受概率 | 实际 C |
|---|---:|---:|---:|---:|---:|
| highland.gravel | 2.6 m | 2.36²×0.72 = 4.010 m² | 0.30 | 0.5057 | 0.300 |
| mine.gravel（slag） | 2.4 m | 2.20²×0.70 = 3.388 m² | 0.45 | 0.7651 | 0.450 |
| mine.mud（trod） | 5.0 m | 2.5 m²（受扰动足迹，非几何面积） | 0.10 | 1.0000 | 0.100 |

`trod` 的 2.5 m² 是“踩踏带足迹”（2.84×1.44 m 包围盒里约 61%），不是 8 个土痕的几何面积；这样 10% 覆盖率对应每 5 m 一格一个土痕簇，视觉上是一条被踩出来的路，而不是 10% 地面被一整块土饼盖住。

### 3.2 落位参数

高原砾石：

- 2.6 m 方格，格内抖动 ±0.62 m；床 `yaw` 随机、`scale` 0.94~1.08、压地 1.0 cm。
- 床内：scatter 概率 0.55，偏移 ±0.85 m，`scale` 0.72~1.10，压地 0.6 cm。
- 床内：boulder 概率 0.30，偏移 ±0.70 m，`scale` 0.82~1.22，压地 3.0 cm。
- 坡度：床 ≤18°，scatter ≤24°，boulder ≤24°；陡坡只保留少量石簇（scatter 概率 ×0.5）。

矿区裸地：

- 2.4 m 方格，格内抖动 ±0.58 m；床 `yaw` 随机、`scale` 0.94~1.08、压地 1.0 cm。
- shard 概率 0.50，偏移 ±0.80 m，`scale` 0.70~1.10，压地 0.6 cm。
- chunk 概率 0.25，偏移 ±0.62 m，`scale` 0.80~1.25，压地 2.0 cm。
- trod 5.0 m 方格，偏移 ±1.10 m，`scale` 0.86~1.10，压地 0.8 cm；可选 `path_yaw` 回调控制沿路方向。
- 坡度：床 ≤20°，shard/chunk ≤26°，trod ≤14°；陡坡只保留 shard（概率 ×0.6）。

两个模块的 `layout(rect, seed, surface)` 都接受可选回调：

```gdscript
ground_y(x, z) -> float
weight(x, z)   -> float   # 0..1 生境权重/羽化
slope(x, z)    -> float   # 度
blocked(x, z)  -> bool    # 水/道路/建筑占位
tint(x, z)     -> Color   # 逐实例乘子
path_yaw(x,z)  -> float   # 仅 scree.trod
```

返回 `[{res, kind, layer, x, y, z, yaw, scale, tint}, ...]`，不建节点，集成层可以直接喂 MultiMesh。

---

## 4. 颜色绑定

顶点色为**线性**，生成器按面写 `COLOR_0`；模块里的 `COLOR_BIND` 是语义契约，集成层不需要猜颜色。

### 4.1 高原砾石色板

| 语义 | 色板键 | 线性 RGB | 用途 |
|---|---|---|---|
| 细砾暗缝 | `crevice` | 0.058, 0.050, 0.042 | 格胞缝隙、床侧裙边 |
| 中性砾 | `mid` | 0.205, 0.196, 0.180 | 细砾面、主石 |
| 亮砾 | `light` | 0.292, 0.278, 0.252 | 顶面高光、少数亮石 |
| 暗砾 | `dark` | 0.128, 0.122, 0.112 | 阴影石、格胞暗面 |
| 暖砾 | `warm` | 0.238, 0.205, 0.162 | 大石块、少量暖色石 |

绑定规则：细砾格胞从 `mid/light/dark/warm` 按权重取色并做 ×0.86~1.14 明度抖动；大石顶面 ×1.08、侧面 0.78~1.08 渐变、底环 ×0.70；床侧裙边 `crevice×0.62`。

### 4.2 矿区裸地色板

| 语义 | 色板键 | 线性 RGB | 用途 |
|---|---|---|---|
| 压实细土 | `fines_dark` | 0.056, 0.043, 0.030 | 碎渣面暗底 |
| 锈渍细土 | `fines_stain` | 0.108, 0.055, 0.028 | 细土中的锈斑 |
| 主锈 | `rust_a` | 0.300, 0.132, 0.055 | 45% 渣块 |
| 暗锈 | `rust_b` | 0.192, 0.082, 0.038 | 25% 渣块 |
| 锈高光 | `rust_hi` | 0.382, 0.188, 0.078 | 少量锈斑 |
| 铁灰 | `iron` | 0.118, 0.100, 0.086 | 20% 渣块 |
| 煤矸黑 | `coal` | 0.048, 0.047, 0.045 | 10% 渣块、深色碎点 |
| 压实土 | `soil_trod` | 0.155, 0.118, 0.080 | 土痕主体 |
| 深色鞋印 | `soil_trod_dk` | 0.085, 0.062, 0.042 | 8 个浅土痕中的深色鞋印 |
| 锈渍边 | `rust_stain` | 0.195, 0.100, 0.050 | 土痕附近锈斑 |

绑定规则：碎渣面每格胞从 `rust_a/rust_b/rust_hi/iron/coal/fines_dark` 取色并做 ×0.84~1.14 明度抖动；渣块顶面 ×1.10、侧面 0.76~1.08、底环 ×0.68；trod 深色鞋印约占 1/3，其余为压实土，锈斑独立小片不铺整圈。

### 4.3 材质

两个模块都提供：

```gdscript
static func make_material() -> StandardMaterial3D
```

参数：`vertex_color_use_as_albedo = true`、`vertex_color_is_srgb = false`、`roughness = 1.0`、`metallic = 0.0`、`SPECULAR_DISABLED`、`CULL_BACK`。

**集成注意**：`world_gen.gd` 现有 `_make_rock_noise_material()` 会对顶点色做 `50% 去饱和 + 0.09 中性提亮`。这套公式适合大块岩石，但会把砾石暗缝提亮、把锈色洗灰。覆盖层建议：

1. 优先走模块自带材质；或
2. 复制岩石材质时把 `add_floor` 降到 0.02~0.03、去饱和降到 0.25~0.35；或
3. 只对 boulder/chunk 用岩石材质，bed 用覆盖材质。

逐实例 `tint` 是灰度 0.92~1.08 乘子，给 MultiMesh 的 `instance_color` 用，不要逐实例复制材质。

---

## 5. 预览

预览为 20×20 m 铺装 + 高角度俯视 + 单件近景，16:9 / 1600×900，天光 + 平行光 + 平坦生境底色，材质为模块自带顶点色材质（非最终岩石材质）。

### 5.1 高原砾石

![高原砾石 20×20 m 铺装](cover_gravel_20261202/qt_cover_gravel_layout.png)

![高原砾石俯视](cover_gravel_20261202/qt_cover_gravel_top.png)

| 单件 | 预览 |
|---|---|
| bed_a | ![bed_a](cover_gravel_20261202/qt_cover_gravel_bed_a.png) |
| bed_b | ![bed_b](cover_gravel_20261202/qt_cover_gravel_bed_b.png) |
| scatter | ![scatter](cover_gravel_20261202/qt_cover_gravel_scatter.png) |
| boulder | ![boulder](cover_gravel_20261202/qt_cover_gravel_boulder.png) |

### 5.2 矿区裸地

![矿区裸地 20×20 m 铺装](cover_scree_20261202/qt_cover_scree_layout.png)

![矿区裸地俯视](cover_scree_20261202/qt_cover_scree_top.png)

| 单件 | 预览 |
|---|---|
| bed_a | ![bed_a](cover_scree_20261202/qt_cover_scree_bed_a.png) |
| bed_b | ![bed_b](cover_scree_20261202/qt_cover_scree_bed_b.png) |
| shard | ![shard](cover_scree_20261202/qt_cover_scree_shard.png) |
| chunk | ![chunk](cover_scree_20261202/qt_cover_scree_chunk.png) |
| trod | ![trod](cover_scree_20261202/qt_cover_scree_trod.png) |

---

## 6. 性能预算与集成建议

本轮不集成，但预算按“可直接接 MultiMesh”的口径给：

1. **按资产分 MultiMesh，按区块建批**。不要逐实例 `MeshInstance3D`；预览脚本是逐节点，只用于看图。
2. **实例颜色走 `instance_color`**，就是 `layout()` 返回的 `tint`；材质只建一份。
3. **无碰撞**：全部覆盖件不参与物理；大石如果要做碰撞，由集成层单独挑 `kind == "boulder"` 的大件，按概率加静态碰撞体。
4. **距离淡出**：建议 28 m 开始降非主件（scatter/shard/chunk/boulder/trod），60 m 只留 bed；`layout()` 已把每件拆成 `kind/layer`，方便按距离过滤。
5. **远距 LOD（建议下一轮加）**：bed 可做 7×7 格点 + 6 颗大石 + 6 颗边缘石的简化版，约 220~260 tri/件，相对现有 bed 省约 45~50%。本次未生成 LOD 资产，避免资产表过早膨胀。
6. **区块最坏值**见 2.3：60 m 全高原砾石约 148 k tri，全矿区裸地约 290 k tri；实际应按 `CHUNK_DETAIL_RADIUS`、生境权重和距离淡出控制。
7. **坡度拒绝**已内置：床 18°/20°，散件 24°/26°，trod 14°；坡上不会出现翘边的刚体平面。
8. **trod 重叠**：scree 的 trod 与 slag 独立落位，预览里会盖在渣床上形成“踩出来的土路”。如果集成层希望土路只出现在渣床缝隙，可在 `blocked` 回调里用“当前格已有 slag 床”做排除；本轮不强制。

---

## 7. 自检与复现

`design_check()` 实测（Godot 4.7.2，headless）：

```text
GRAVEL  target 0.30 → actual 0.300  accept 0.5057  bed_area 4.010 m²
        13.84 inst / 100 m²  4,118 tri / 100 m²
SCREE   target 0.45 + 0.10 → actual 0.550  accept 0.7651  trod_accept 1.000
        27.24 inst / 100 m²  8,048 tri / 100 m²
```

20×20 m 铺装实测：

```text
GRAVEL  58 inst / 17,676 tri    (bed 33, scatter 15, boulder 10)
SCREE  104 inst / 30,639 tri    (bed 51, shard 25, chunk 12, trod 16)
```

复现命令（在 `建模/godot` 下）：

```powershell
python tools_scratch/make_cover_gravel.py
python tools_scratch/make_cover_scree.py

& "D:\游戏\tools\godot\Godot_v4.7.2-stable_win64_console.exe" `
  --headless --path "D:\游戏\建模\godot" --import

& "D:\游戏\tools\godot\Godot_v4.7.2-stable_win64_console.exe" `
  --path "D:\游戏\建模\godot" `
  --script res://tools_scratch/_shot_cover_preview.gd --resolution 1600x900
```

模块自检可直接调用：

```gdscript
var g := preload("res://scripts/play/cover_gravel.gd")
var s := preload("res://scripts/play/cover_scree.gd")
print(g.design_check())
print(s.design_check())
```

---

## 8. 本轮未做

- 未改 `world_gen.gd`，未接区块生成/MultiMesh/剔除。
- 未生成远距 LOD 资产（只给了建议面数）。
- 未做碰撞、可采集资源、季节/生境 shader 的运行时绑定。
- 未把 `cover_rules.gd` 的 `zone_texture_lut` 接进覆盖材质；材质绑定按第 4.3 节执行。
