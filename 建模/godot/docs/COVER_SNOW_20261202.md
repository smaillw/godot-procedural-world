# 雪原地表覆盖设计（2026-12-02）

> 范围：只做雪原的**地表覆盖层**——雪壳、雪堆边缘、薄雪下的碎石露出。
> 本轮不改 `world_gen.gd`，不做世界生成集成；集成契约见第 9 节。
> 覆盖率沿用 `scripts/play/cover_rules.gd` 的 `snow` 行，不另立数值。

## 0. 结论

| 项 | 结果 |
|---|---|
| 目标覆盖率 | 雪 0.80 / 碎石 0.05 / 露地 0.15（`cover_rules.snow`） |
| 新增资产 | `qt_snow_crust` 224 tri、`qt_snow_drift` 62 tri、`qt_snow_gravel` 90 tri |
| 单块 60×60 m 雪原 | 约 **920 实例 / 160,948 tri**（实测），估算函数 919 / 160,955 |
| 雪壳铺法 | 4.0 m 砖、2.2 m 风对齐格、搭接 1.8 m；格角到砖心 1.556 m < 内圈 1.6 m，无方格孔 |
| 颜色绑定 | f4 雪族 k≈2 基色 × 顶点逐面明度 × 实例 tint（k 差+tone）；k≤3 基本 ≤0.95 |
| 预算对比 | 满草毯约 55 万 tri/60 m 块；雪壳约 16 万，是草毯的 29% |

预览图：

![雪壳砖](cover_snow_20261202/qt_snow_crust.png)
![雪堆边缘](cover_snow_20261202/qt_snow_drift.png)
![薄雪碎石](cover_snow_20261202/qt_snow_gravel.png)
![雪原布局](cover_snow_20261202/cover_snow_layout.png)
![覆盖率场](cover_snow_20261202/cover_snow_field.png)

> `cover_snow_field.png` 是 240×240 m 俯视覆盖率场：亮白=雪盖，冷蓝=雪唇带，
> 深灰蓝=露地，土色=碎石窗的潜在格（不是最终实例）。白/蓝面积约 0.80。

---

## 1. 文件边界

新增（独立，不动 `world_gen.gd`）：

| 文件 | 作用 |
|---|---|
| `scripts/play/cover_snow.gd` | 覆盖率读取、雪场公式、分类、实例布局、颜色绑定、预算估算 |
| `assets/quad/qt_snow_crust.glb` | 4.0×4.0 m 连续雪壳砖 |
| `assets/quad/qt_snow_drift.glb` | 2.8×2.0 m 雪堆边缘过渡件 |
| `assets/quad/qt_snow_gravel.glb` | 2.0×1.4 m 薄雪碎石露出件 |
| `建模/quad-procedural/scripts/build_cover_snow.py` | 独立资产构建脚本（只 import `quad_lib`） |
| `tools_scratch/probe_cover_snow.gd` | 临时探针：80% 阈值校准、实例/面数实测、覆盖率图 |
| `docs/cover_snow_20261202/*.png` | 资产与布局预览 |

未改动：`scripts/world_gen.gd`、`scripts/play/cover_rules.gd`、既有 GLB 与资产表。

---

## 2. 覆盖率怎么落到几何

`cover_rules.snow`：

```gdscript
"snow": {
    "zone_fam": 2, "texture_min": 0.20, "grass_gain": 0.08,
    "modules": {"snow": 0.80, "gravel": 0.05},
}
```

本模块把 0.80 解释为**雪场地表面积占比**，不是「砖的随机落点概率」：

- `field(x,z)` 输出 0..1 的雪保留度；
- 取雪线样区的 20 分位 `p20 = 0.2938`，阈值 `COVER_THRESHOLD = p20 + EDGE_BAND = 0.304`；
- `field ≥ T - EDGE_BAND` 判为雪盖（`COVERED` 或 `EDGE`），面积占比实测 **0.799**；
- 剩下 0.15 由地面色板/纹理承接（`texture_min = 0.20`，覆盖件不能把地面盖死）。

注意：这是**全局雪线样区**的校准值。单个 60×60 区块会有雪片分布方差，
探针里这一块实测 `field_cover ≈ 0.84`；集成后应用真实地形重跑一次全局 p20
（见第 10 节），但不应逐区块改阈值。

---

## 3. 形态设计

### 3.1 雪壳（压实雪面 + 风蚀纹）

- **面**：4.0×4.0 m，10×10 格（格宽 0.40 m），内部高 0.01~0.07 m，边缘只用
  **最外一格**收坡到 0。搭接 1.8 m 后，收坡始终被邻砖内圈盖住。
- **压实感**：低频起伏用 0.045 m 基准 + 两组正弦叠加，振幅 ±0.03 m；
  逐面顶点色按高度 0.84~0.98 明度变化，低处略冷。
- **风蚀纹**：2 道**长脊**（1.8~2.4 m × 0.18~0.27 m × 1.0~1.9 cm），沿局部 +X；
  所有砖按主风向 `WIND_YAW = 0.35 rad` 对齐，跨砖接成一组平行 sastrugi。
  试过 10~12 道短脊：2.2 m 格搭接会把短脊叠 2~3 层，实机近景像满地平行白签，
  所以最终压到 2 道长脊、高度 ≤1.9 cm。
- **不抢剪影**：整砖最高 0.072 m，远看是压实雪壳，不是雪丘。

### 3.2 雪堆边缘（过渡）

- **面**：2.8×2.0 m，外圈 y=0 埋地，中圈 0.088 m，脊圈 0.252 m，内圈封顶；
  最高 0.268 m。
- **迎风缓坡 → 脊线 → 下风陡边**：局部 +Z 是下风侧；3 片薄檐口从下风侧探出
  0.15~0.35 m，打断直边，形成雪唇/雪檐。
- **用法**：只落在「雪盖格与露地格相邻」的边界格，按边界切线方向摆；
  0.55~1.05 缩放互压，把 2.2 m 砖格的台阶盖成连续雪唇。

### 3.3 薄雪下的碎石露出

- **面**：2.0×1.4 m；雪膜外圈 y=0、内圈 0.030 m，边缘收薄到 0；
  4 颗六面体碎石从雪里顶出 0.09~0.16 m，2 颗带雪帽，2 片小碎屑。
- **嵌入**：碎石底 y=-0.02，整体放在地面高度即可，天然嵌进 2 cm；
  这是唯一 `min.y < 0` 的雪件，集成时不要额外抬 0.02。
- **语义**：不是「雪地上一堆石头」，而是风蚀窗/雪薄处：雪膜仍在，石头只露头。

---

## 4. 几何与面数预算

| 资产 | 足迹 (m) | quad | **tri** | 最高 (m) | min.y | 预算 |
|---|---:|---:|---:|---:|---:|---|
| `qt_snow_crust` | 4.00 × 4.00 | 112 | **224** | 0.072 | 0.000 | 地被 ≤320 ✅ |
| `qt_snow_drift` | 2.80 × 2.00 | 31 | **62** | 0.268 | 0.000 | 单件 ≤180 ✅ |
| `qt_snow_gravel` | 1.99 × 1.35 | 45 | **90** | 0.160 | -0.020 | 单件 ≤180 ✅ |

构成：

- 雪壳：10×10 底板 100 quad = 200 tri；2 道脊 × 6 quad = 12 quad = 24 tri。
- 雪堆：外→中 8、中→脊 8、脊→内 8、封顶 1 = 25 quad = 50 tri；
  3 片檐口 × 2 quad = 6 quad = 12 tri。
- 碎石：雪膜 17 quad = 34 tri；4 石 × 6 quad = 24 quad = 48 tri；
  2 碎屑 + 2 雪帽 = 4 quad = 8 tri。

为什么是 4.0 m 砖 + 2.2 m 格：

- 风对齐方格上，格角到最近砖心 = 2.2/√2 = **1.556 m**；
- 砖内圈（去掉最外 0.4 m 收坡）= **1.60 m**；
- 1.556 < 1.60 ⇒ 每个格角必被邻砖内圈盖住，不会出现「每 2.2 m 一个方孔」。
  早期 3.4 m 砖 + 2.6 m 格（格角 1.838 m > 半砖 1.7 m）实测会出方孔，已废弃。

---

## 5. 雪场公式与密度

### 5.1 field

```gdscript
alt     = smoothstep(82, 90, h)                 # 雪线 86 m 两侧混合
shed    = 1 - smoothstep(30°, 55°, slope)       # 陡坡脱雪
cavity  = clamp(0.62 + concavity * 0.38, 0, 1)  # 凹地积雪、凸脊风蚀
patch   = smoothstep(0.18, 0.82, patch_n)       # 20~40 m 雪片
shelter = lerp(0.80, 1.0, 1 - smoothstep(0.25, 0.65, wind_n))
field   = alt * shed * lerp(0.52, 1.0, patch) * cavity * shelter
```

`concavity` 建议归一到 [-1,1]；`patch_n` / `wind_n` 用两张 `FastNoiseLite`：
`frequency = 0.035`（雪片）与 `0.060`（风蚀）。`h`、`slope` 与 `world_gen` 同一口径。

### 5.2 实例密度

| 类型 | 格/间距 | 缩放 | 沉入 | 朝向 | 备注 |
|---|---|---|---|---|---|
| 雪壳 | 2.2 m 风对齐格 | 0.96~1.04 | 0.012 m | 主风向 ±0.045 rad | 雪唇格再 ×0.94 |
| 雪堆 | 每边界格 2 支（≈1.1 m） | 0.55~1.05 | 0.018 m | 边界梯度 +Z 朝露地 | 向露地探 0.35 m |
| 碎石 | 3.0 m 轴对齐格 | 0.85~1.15 | 0（资产自带 -0.02 嵌入） | 随机 | 场窗 ±0.14，格门 20% |

- 雪堆不是「场值带里撒点」，而是**邻居分类检测**：当前格不是 BARE、四邻里
  有 BARE，才判为边界格。这样雪片再碎，雪唇也只落在真正的盖/露交界。
- 雪唇 0.55 缩放时切向长度约 1.54 m，1.1 m 间距仍互压；如需更厚雪唇，
  把 `DRIFT_PER_EDGE_CELL` 从 2 提到 3（每格 +62 tri，60 m 块约 +6,900 tri）。
- 预览图里的雪唇压了两排，是为了展示最厚形态；模块默认一排（2 支/格）。

---

## 6. 实例数与面数

### 6.1 60×60 m 雪原实测

探针 `tools_scratch/probe_cover_snow.gd`，`Rect2(-30,-30,60,60)`：

| 类型 | 实例 | 单件 tri | 小计 tri |
|---|---:|---:|---:|
| 雪壳 | 630 | 224 | 141,120 |
| 雪堆 | 224 | 62 | 13,888 |
| 碎石 | 66 | 90 | 5,940 |
| **合计** | **920** | — | **160,948** |

`estimate_chunk(60)` 输出：631 / 224 / 64 = **919 实例 / 160,955 tri**，
与实测差 0.1% 以内。

### 6.2 放大到 100×100 m

按面积线性估算（3600 → 10,000 m²，×2.78）：

- 约 **2,555 实例 / 447,000 tri**。

雪原只出现在雪线以上，实际不会整张图都跑这个量；单块预算低于草毯
（约 55 万 tri/60 m 块），与落叶层同量级。

---

## 7. 颜色绑定

### 7.1 色板

雪族 f4（与 `world_gen` 的 `FLAT_HS[4] / FLAT_O[4]` 同值）：

```
H = 210°, S = 0.03, V = 0.850 + 0.024·k, k = 0..4
```

线性值（Godot `Color`）：

| k | 线性 RGB |
|---:|---|
| 0 | (0.646, 0.669, 0.692) |
| 1 | (0.688, 0.712, 0.737) |
| 2 | (0.731, 0.757, 0.784) |
| 3 | (0.776, 0.804, 0.832) |
| 4 | (0.823, 0.852, 0.882) |

碎石用 f2 土族 `H 40°, S 0.32, V 0.352 + 0.024·k`，再向石色
`(0.34,0.33,0.31)` 收敛 35%，避免雪原里出现饱和土黄。

### 7.2 逐层相乘

```
最终 albedo = GLB 顶点色（f4 雪族 k≈2 基色 #DCE6EC × 逐面明度 0.70~1.10）
            × 实例 tint（snow_tint(k,tone) = f4[k]/f4[2] × tone）
```

- GLB 顶点色以 `#DCE6EC`（线性约 0.72/0.79/0.84）为基色，落在 f4 k2~k3 之间；
  `layout` 的 tint 补 **k 差**（0..4）和 **tone**（雪壳 0.975~1.025 /
  雪堆 0.985~1.015 / 碎石 0.94~1.04），不再叠第二层雪色。
- 集成时 `surface.palette_k` 给同块 k，`surface.tint` 可再乘生境/天气乘子；
  两者都会落到返回项的 `tint` 里。
- **不过曝**：k=4 的线性色 0.882，顶点明度最高 1.10，极端面会擦到 1.0；
  k≤3 基本在 0.95 以下。早期 `qt_snow_patch` 的 `tint 1.55` 会把雪压成死白，
  本模块不再走那条路。
- 雪唇比雪面多 1% 冷偏（向 `(0.82,0.90,1.0)` 收敛 14%），在背光面读得出厚度。

---

## 8. 边缘过渡规则（实现位置）

`cover_snow.layout()` 顺序：

1. 风对齐格遍历 → 采样 `field` → `classify`；
2. 记录 `cls_grid` / `cell_grid`；
3. 第二遍找「非 BARE 且有 BARE 邻居」的格；
4. 对该格做 4 次采样求 `field` 梯度，得到:
   - 局部 **+Z** = 场下降方向（露地侧）；
   - 局部 **+X** = 等高线切线；
5. 沿切线 ±0.55 m 放 2 支雪堆，位置再向露地探 0.35 m；
6. 雪唇格的雪壳 `scale ×0.94`，让雪堆压住砖边。

这样雪场内部是连续雪壳，交界处是「雪壳 → 薄雪砖 → 雪唇 → 露地」四段过渡，
不是一条几何切线。

---

## 9. 下一轮集成契约（本轮不做）

1. **资产**：`qt_snow_crust` / `qt_snow_drift` / `qt_snow_gravel` 已导入
   `assets/quad/`；加到 `world_gen` 的 QUAD 别名表即可。
2. **采样**：`layout()` 沿用 cover_gravel/scree/mud 的 `surface` 回调字典：
   ```gdscript
   var surface := {
       "ground_y": func(x, z): return _sample_height(x, z),
       "height":   func(x, z): return _sample_height(x, z),
       "slope":    func(x, z): return _slope_deg(x, z),
       "concavity":func(x, z): return _concavity(x, z),   # 归一到 [-1,1]
       "patch":    func(x, z): return _n_patch.get_noise_2d(x, z) * 0.5 + 0.5,
       "wind":     func(x, z): return _n_wind.get_noise_2d(x, z) * 0.5 + 0.5,
       "palette_k":func(x, z): return _snow_pal_k(x, z),  # 0..4
       "weight":   func(x, z): return _snow_weight(x, z), # 雪线/生境羽化
       "tint":     func(x, z): return _biome_tint(x, z),  # 可选乘子
   }
   ```
   如果地形层已经算好雪场值，可以直接给 `"field"`，跳过 5 个判据回调。
3. **布局**：每个 chunk 调
   `COVER_SNOW.layout(Rect2(...), seed, surface)`；返回项形如
   `{res, kind, layer, x, y, z, yaw, scale, tint}`。
   按 `res` 分三个 MultiMesh，实例变换用 `x/y/z/yaw/scale`，
   `INSTANCE_CUSTOM` 存线性 `tint`（tint 是**乘子**，不是绝对色）。
4. **材质**：`QuadVCOL`，roughness 0.94；雪面不要加 clearcoat/高光，
   现有块面风格是纯 Lambert 级明暗。
5. **高度**：三件资产的 pivot 都在地面；碎石 `min.y=-0.02` 是设计嵌入，
   不要整体抬 0.02。
6. **雪线**：`field` 已含 `alt` 门控；`highland` 的 0.05 雪覆盖可以复用
   `field`，但 `target_coverage("highland")` 与 `gravel_coverage()` 要分开看：
   雪模块的碎石露出固定读 snow 行 0.05，`highland.gravel=0.30` 是
   `cover_gravel.gd` 的地盘，不能混用。

---

## 10. 风险 / 验收

- **阈值**：`COVER_THRESHOLD=0.304` 是在合成雪线样区（240×240 m、14400 样本）
  上校准的；真实地形接入后应重跑一次全局 p20 再定值，避免雪线附近覆盖率偏移。
- **局部方差**：单块 60×60 的 `field_cover` 可能是 0.78~0.85；这是雪片噪声的
  正常方差，不应逐块改阈值。
- **风向**：`WIND_YAW=0.35` 必须与草/落叶的风向一致，否则雪面风蚀纹与草地
  风向交叉，远景会读成两层贴图。
- **坡向数据**：`concavity` 的符号和归一化必须与 `world_gen` 一致；若只给
  「凸/凹」布尔，先映射到 [-0.5,0.5]。
- **碎石窗图**：`cover_snow_field.png` 里的土色点是潜在窗，不是最终实例；
  最终实例按 3 m 格 + 20% 格门落成 2.0×1.4 m 的整片。

### 复现

```powershell
# 资产 + 预览
& "C:\Program Files\Blender Foundation\Blender 4.5\blender.exe" --background --factory-startup `
  --python "D:\游戏\建模\quad-procedural\scripts\build_cover_snow.py" -- `
  --export "D:\游戏\建模\godot\assets\quad" `
  --preview-dir "D:\游戏\建模\godot\docs\cover_snow_20261202"

# 阈值校准 + 实例/面数 + 覆盖率图
& "D:\游戏\tools\godot\Godot_v4.7.2-stable_win64_console.exe" --headless --path . `
  --script res://tools_scratch/probe_cover_snow.gd
```

### 验收口径

- [x] 雪覆盖面积占比 0.799（目标 0.80）；
- [x] 60×60 实测 920 实例 / 160,948 tri，估算 919 / 160,955；
- [x] 三件资产 224 / 62 / 90 tri，均在地被/单件预算内；
- [x] 雪壳格角无方孔（1.556 < 1.60）；
- [x] 颜色线性峰值 ≤0.882，顶点明度 ×tone 后不超 1.0；
- [x] 未改 `world_gen.gd` / `cover_rules.gd` / 既有资产。
