# 群落专项植被（BIOME_VEG）

> **2026-11-23 状态更新**：`steppe` 已从 `veg_table.gd` 删除，本文所有「旱原」植被/实测段落均作废；
> 旧旱原地形改判 `desert`，矿区升级为 `mine` tier3 独立群落（矿区植被按 `mine` 行执行）。
> 当前群落为 `lake/plain/forest/highland/snow/desert/mine`。
>
> 用户口径（2026-11-20 原话）：「对区域植被做专项建模，比如沼泽就是芦苇，沙漠就是仙人掌，
> 就跟草一样，草地的草像我的世界里的一样可以清理，这里先设置不掉落东西，然后独立的高草
> 收集纤维，反正各种场景都有合理的资源配置以及放置」。
>
> 本文是这一条的**设定 + 实现 + 实测**。改数值只改 `scripts/play/veg_table.gd`，
> 不要散到 `world_gen.gd` 的散布大循环里（原因见 §2）。

---

## 1. 每个群落长什么（表 = 唯一真源）

`scripts/play/veg_table.gd : ROWS`，一个群落一个数组，落点由 `world_gen._place_biome_veg()` 执行。

| 群落 id | 中文 | 植物（tag / res） | 每格命中率 p | 成丛 | 可收集 |
|---|---|---|---|---|---|
| `plain` | 苍翠草原 | 高草 `harvest/fiber_full` | 0.055 | 1~3 | **纤维 ×1**，45 s |
| `plain` | 同上 | 灌木 `shrubs/shrub` | 0.080 | 1~2 | 否（纯装饰，挡视线不挡路） |
| `plain` | 同上 | 浆果丛 `harvest/berry_full` | 0.012 | 1 | **浆果 ×2**，90 s |
| `desert` | 旱原沙丘 | 仙人掌 `desert/cactus` | 0.10 | 1 | 暂不可采（水解未接） |
| `desert` | 同上 | 枯草 `grass/dry` | 0.020 | 1~2 | **纤维 ×1**，120 s |
| `desert` | 同上 | 枯木桩 `deadwood/snag` | 0.007 | 1 | 否（批量装饰） |
| `snow` | 雪线 | 雪下枯草 `grass/high` | 0.010 | 1~2 | **纤维 ×1**，90 s |
| `snow` | 同上 | 雪线针叶灌 `shrubs/shrub_conifer` | 0.018 | 1 | 否 |
| `snow` | 同上 | 枯木桩 `deadwood/snag` | 0.006 | 1 | 否 |
| `lake` | 湖畔湿地/沼泽 | 芦苇 `water/reeds_green` | 0.52 | 3~6 | 暂不可采（编席链未做） |
| `lake` | 同上 | 高草 `harvest/fiber_full` | 0.030 | 1~2 | **纤维 ×1**，45 s |
| `lake` | 同上 | 湿生蕨 `ferns/fern` | 0.050 | 1~2 | 否 |
| `lake` | 同上 | 蘑菇 `harvest/shroom_full` | 0.020 | 1 | **蘑菇 ×2**，75 s |
| `forest` | 密林 | 高草 `harvest/fiber_full` | 0.035 | 1~2 | **纤维 ×1**，45 s |
| `forest` | 同上 | 蕨 `ferns/fern` | 0.060 | 1~2 | 否 |
| `forest` | 同上 | 蘑菇 `harvest/shroom_full` | 0.016 | 1~2 | **蘑菇 ×2**，75 s |
| `highland` | 高山 | 高山高草 `harvest/fiber_full` | 0.018 | 1~2 | **纤维 ×1**，60 s |
| `highland` | 同上 | 针叶矮灌 `shrubs/shrub_conifer` | 0.020 | 1 | 否 |
| `highland` | 同上 | 高蕨 `ferns/fern_tall` | 0.020 | 1~2 | 否 |
| `highland` | 同上 | 高山浆果 `harvest/berry_full` | 0.010 | 1 | **浆果 ×2**，120 s |

**一句话版（用户口径）**：草原 = 短草（全局批量层）+ 高草 + 灌木 + 浆果；
密林 = 高草 + 蕨 + 蘑菇；湖畔 = 芦苇 + 高草 + 湿生蕨 + 蘑菇；
高山 = 高草 + 针叶灌 + 高蕨 + 浆果；雪线 = 枯草 + 针叶灌 + 枯木桩；旱原 = 仙人掌 + 枯草 + 枯木桩。

> 短草不是这张表的：它由 `_build_chunk_grass()` 全图批量铺（lush/dry/high 按高度湿度分），
> 每个陆地群落都有。专项表只负责"补上各群落的标志物与可收集物"。

候选格：`VEG_CELL = 3.0 m`，格内 ±1.28 m 抖动。群落判定按 `BIOME_CELL = 12 m` 采样一次
（`biome_at()` 一次要走 26 次 `ground_h`，逐格判会贵 25 倍；12 m 对"群落级"配置足够）。
> 副作用（已知）：12 m 粗判会把边界一两格的物种"借"给邻格，实测 `stray=0`（仙人掌/芦苇没长错），
> 但"草原纤维出现在旱原边"这类边界混生是正常的，截图里看到不必当 bug。

### 为什么短草不掉落、纤维只从高草来
用户的原话是「先设置不掉落东西，然后独立的高草收集纤维」。这其实是**两条规则**：
1. 草地那种成片短草（`grass/lush|dry|high`，批量层）——左键可清，**不给任何东西**；
2. 纤维是**独立实体**（`harvest/fiber_full` 两态件），站上去按 E 采，给 1 根、45 s 长回。

技术上这也是一条硬边界：短草在 MultiMesh 里（没有节点、挂不上 interactable），
高草必须逐实例（`_spawn_model(..., allow_batch=false)`），否则永远采不到。
v2 把同一条边界用在了雪线/旱原枯草上（`grass/high`、`grass/dry` 现在是可采的两态件）。

---

## 2. 为什么单开一遍，而不是塞进散布大循环

`_place_chunk_cells()` 里那条两千行的循环用的是**共享 `rng`**。往里加一次 `randf()`，
后面所有树/石/草/浆果的布点会整体重掷——同一 seed 的地图直接变样（这轮之前刚被
"多一个黏土坑就把物种重掷"坑过一次）。

所以 `_place_biome_veg()` 是**独立一遍**：

- 独立 RNG：`vr.seed = hash([SEED, chunk_x, chunk_y, 0x564547])`，**不读不写** `rng.state`；
- 调用点：`_build_chunk()` 里 `await _build_chunk_grass(rect)` 之后、`_flush_chunk_batches()` 之前
  （此时 `_tree_pts/_rock_pts/_item_pts/_shrub_pts` 已是最终态，避让才准；落点还会进同一批 flush）；
- 避让复用 `_spot_ok()`：和既有散布**同一套**间距口径，不会长进树心里；
- 只有 `lod == 0` 的区块执行（和草一致）。

## 3. 短草清理（"像我的世界一样"）

问题：草是 MultiMesh 实例，`find_children` 数不到、没有碰撞体，点不到也反查不了坐标。

做法（`world_gen.gd`）：

1. `_flush_chunk_batches()` 建草批次时，把每株的落点抄进 `mmi.meta["clear_pos"]`（`PackedVector3Array`），
   同时记 `clear_aabb`（区块包围盒）与 `clear_hidden`（已割集合）。
   **排除** `grass/seam3d`（地形缝合补丁，割了会露缝）与 `grass/meadow_*`（大草甸装饰层）。
2. `clear_grass_at(pos, radius, limit)`：按水平距离找最近的几株，把实例 transform 的
   `origin.y -= 1000`（藏到地下；不用零缩放，零缩放会让法线退化，个别驱动出 NaN）。
3. 割完把 `mmi.custom_aabb` 复位成 `clear_aabb`——否则 AABB 会被"1000 m 外的那株"撑大，
   整块草的视锥剔除失效（一割草，全图草批次常驻渲染）。
4. 入口：`tools.gd._try_attack()`。左键先判生物、再判树；两者都没有才割草
   （射线打空时用"视野前方 2.2 m"兜底）。割到才提示"割掉了一片草"，没草不吭声。

**当前不持久化**：割掉的草在区块重载/读档后会长回来。属已知取舍（草不是资源，是地面装饰）。

## 4. 仙人掌建模（自建件）

资产库里**没有仙人掌**（`assets/quad` 61 个 glb 里没有），所以按石头/树的模板自己生成：
`tools_scratch/make_cactus.py`（纯 stdlib + 手写 GLB），输出 `assets/quad/qt_cactus.glb`，
再让 Godot `--import` 一遍才会被 `_scenes` 认到。

迭代记录（每一版都有实机截图取证，不是"感觉差不多"）：

| 版本 | 改了什么 | 截图结论 |
|---|---|---|
| v1 | 8 边柱 + 两只手臂；法线用"三角形质心 vs 原点"猜朝向 | 浅薄荷色透光石柱，手臂几乎看不出 |
| v2 | 法线改成**显式朝外**；压暗绿色；加棱沟 | 颜色仍偏白，表面迷彩 |
| v3 | 主干收细、手臂拉远 | 手臂读出来了，但暗面全是藏青 |
| v4 | 关掉 desert 的做旧纹理；反照率提亮；`COLOR_GRADE["qt_cactus"]` 压蓝 | 绿色对了，手臂像"钉在柱子上的木板" |
| v5 | 肘缩到 0.16 m | 手臂缩回主干里，读成绿柱子 |
| v6 | 肘 0.28 m、臂柱 ±0.55 | 仍时有时无 |
| **v7（定稿）** | **两只手改成 90°（+X / -Z）** | 任意视角至少一只手横出剪影，识别成立 |

v7 的真因值得记：v3~v6 一直在调长度，但问题是**两只手臂长在同一条直线上（±X）**，
而仙人掌落地是随机 yaw——镜头一转到手臂轴线方向，两只手同时被主干挡住。
改成 90° 后不依赖朝向。包围盒 `x ±0.74 / y 0~2.30 / z -0.74~0.45`。

另外两个坑（都在 `world_gen.gd` 里修掉）：
- `_detail_spec("desert/…")` 默认落到 `["stone", 1.3]`，三平面石斑把整根染成迷彩；
  已改成 `["leaf", 1.15]`，并在 `_fix_mesh_vcol()` 里对 `desert/` **跳过做旧纹理**
  （仙人掌靠棱与剪影识别，纹理只会糊掉棱沟）。
- 天空蓝环境光把暗面压成海军蓝：`COLOR_GRADE["qt_cactus"] = (1.22, 1.10, 0.72)` 只压蓝通道。

## 5. 实测（`tools_scratch/probe_biome_veg.gd`）

默认出生（1846,1312）用 `--player-at=2074,1468` 走到旱原腹地，6 个区块内：

```
biome_veg_counts = { "harvest/fiber_full": 37, "desert/cactus": 47 }
veg_total(含批量) = { "harvest/fiber_full": 37, "water/reeds_green": 6,
                      "desert/cactus": 47, "grass/dry": 18 }
stray（长错群落）= 0
tall_grass yield=fiber amount=1 respawn=45.0s dist=3.2
clear_grass_at(...) -> 10 株
grass_batches=10 instances=18400 max_aabb_diag=106.4
missing_scenes = []
```

- `stray = 0`：仙人掌只出现在 `biome_at()=="desert"` 的格子上，芦苇只出现在 `lake` 上；
- `missing_scenes = []`：`qt_cactus.glb` 已被正确 import 并进 `_scenes`；
- `max_aabb_diag = 106.4`（≈60 m 区块对角线 + grow），没有出现"割草把 AABB 撑到 1000 m"；
- 单块旱原 `cactus = 13~23`，平均约 20 m 一株——能当路标，又不至于走不动。

截图：`tools_scratch/_cactus_close7.png`（仙人掌近景，v7 定稿）。

### 5.1 v2（每群落 2~4 种）实测

`tools_scratch/probe_biome_veg.gd` 的 `--probe-biomeveg` 现在会打两张表：
`veg_by_biome`（放置侧累计，含批量件）和 `collectible_by_biome`（读每个 Harvestable 的 `yield_kind`）。

**真世界（默认出生，`--player-at=2074,1468`，6 个区块）**：

```
biome_veg_counts = { "harvest/fiber_full": 40, "harvest/berry_full": 1,
                     "harvest/shroom_full": 4, "desert/cactus": 52, "grass/dry": 8 }
veg_total(含批量) = { "shrubs/shrub": 14, "harvest/fiber_full": 40, "harvest/berry_full": 1,
                      "ferns/fern": 13, "harvest/shroom_full": 4, "water/reeds_green": 10,
                      "desert/cactus": 52, "grass/dry": 8, "deadwood/snag": 2 }
veg_by_biome = { plain|shrub 14, plain|fiber 23, plain|berry 1,
                 forest|fiber 17, forest|fern 13, forest|shroom 4,
                 lake|reeds 10,
                 desert|cactus 52, desert|dry 8, desert|snag 2 }
collectible_by_biome = { plain|fiber 20, plain|berries 1,
                          forest|fiber 20, forest|mushrooms 4,
                          desert|fiber 8 }
stray = 0    missing_scenes = []    tall_grass yield=fiber amount=1 respawn=45.0s
```

**每群落各跑一块 60×60（`--veg-force` 只借表、不改地形，用来把"表里有"变成"落得下"）**：

| 群落 | 实际落点（60×60 内） | 结论 |
|---|---|---|
| `plain` | 灌木 32、高草 30、浆果 4 | 3 种植物，2 类可收集（纤维/浆果） |
| `forest` | 高草 9、蕨 27、蘑菇 3 | 3 种，2 类可收集（纤维/蘑菇） |
| `lake` | 芦苇 168、湿生蕨 1、蘑菇 1、高草 1 | 4 种，2 类可收集（纤维/蘑菇） |
| `highland` | 针叶灌 8、高蕨 4、浆果 2、高草 4 | 4 种，2 类可收集（纤维/浆果） |
| `snow` | 针叶灌 6、枯草 2 | 2 种（枯木桩 p=0.006，本块随机没出）；枯草可采纤维 |
| `desert` | 仙人掌 41、枯草 1、枯木桩 1 | 3 种；枯草可采纤维（120 s），仙人掌仍不可采 |

> `--veg-force` 的区块绕过"树下校验"（否则探针跑在未建树的远区块会全是 0），
> 所以 force 表的蕨/蘑菇数比真世界高；真实分布看上面 `veg_by_biome`。

### 5.2 群落归属硬校验（2026-11-21）

用户指出「不要在不合适的群落使用不正确的植被」，于是把"选表"和"落点"拆成两道：

1. **落点回判**（`_place_biome_veg`）：`_veg_biome_at` 的 12 m 粗网格只负责选表；
   命中规则后，用该点已算好的 `h/slope` 走 `_biome_classify_hs()` 再判一次，
   与表群落不一致就记 `boundary` 拒绝。代价只有每候选格一次分类（不再多算 26 次 ground_h）。
2. **全局采集物门禁**（`_place_chunk_cells` 的 `_harvest_roll` 分支）：
   蘑菇只留 `forest/lake`，浆果只留 `plain/forest/highland/lake`（旱原/雪线一律不长）。
   之前草原截图里的红白蘑菇就是这条全域掷骰漏出来的，现在没了。
3. **林下件树下校验**：`forest` 的蕨/蘑菇要求 6 m 内至少一棵树（`_tree_count_near`）。
   `_grove_mask>0.45` 是连续密度场，林缘空地也会满足，光靠它会把蕨铺到开阔草坡上。
4. **全局蕨**同样只留 `forest/lake`，且 forest 要过"6 m 内有树"。

实测：`stray=0`；`collectible_by_biome` 里不再出现 `plain|mushrooms` / `desert|berries`；
真世界蕨从 29 → 13、蘑菇 6 → 4（被树下校验筛掉的是空地上的）。
探针新增 `wrong_biome_veg` 审计（按 `VegTable.ROWS` 反推每种资源允许的群落，
逐个检查带 meta 的节点与全局采集物）：当前 **0/0**。

> 副作用要说明白：全局采集物/蕨的门禁在 `_place_chunk_cells` 里，会改变共享 `rng` 的
> 消耗次数，**同 seed 的树/石/草散布会重掷**（地形高度不变，但布点与旧版不同）。
> 这是为了"不长错东西"付的代价；如果必须保住旧布点，只能改成"先照旧生成、再删除错误件"，
> 那条更重、也更容易删出空洞，所以没选。

**截图**：`_v2_plain6.png`（草原内部：短草+灌木，无蘑菇）、`_v2_forest2.png`（树下的蘑菇，空地不再铺蕨）、
`_v2_lake.png`（岸线芦苇+蘑菇+湿生蕨）。

### 5.3 短草与乔木也按群落分（2026-11-21 追加）

前一版只管「群落专项件」，短草和乔木仍是全图一套，结果五个群落的地被/树种读起来一样。
这轮补了两张表，都在 `world_gen.gd`：

**短草**（`GRASS_BIOME` + `_grass_biome()`，按 `h / 干旱度 / 林分噪声` 判群落，不探水）：

| 群落 | 覆盖倍率 | 草型 |
|---|---|---|
| 草原 | 1.00 | 干湿噪声（lush/dry 交错） |
| 密林 | 0.55 | 阴湿处 lush，极干处 dry |
| 湖畔 | 1.00 | 湿草，基本 lush |
| 高山 | 0.50 | 一律 `grass/high` |
| 雪线 | 0.08 | `grass/high` 零星 |
| 旱原 | 0.12 | 一律 `grass/dry` |

关键改动：均匀毯 v11 原来把 `chance` 重映射到 `[0.72,1]`，等于把地形覆盖率抹平；
现在重映射之后再乘群落倍率，密度差才真正落地。近景草簇（`_place_cell`）和草甸补丁
（`grass/meadow_*`）也吃同一张表，否则远景光了、走到跟前又被填满。
旱原的 S1 贴片只留土/砾，不长苔；雪线不铺贴片。

**乔木**（`TREE_BIOME` + `_pick_tree_biome()`）：先过 `TREE_SITES` 的海拔/湿度/坡度适生度，
再过群落白名单；白名单为空（旱原）就跳过，不再从全表乱抽一棵补位。
白名单用的是 `TREE_SITES` 的**硬区间**（不带 8 m / 0.12 / 10° 羽化）——
否则橡树靠羽化能长到 53 m 的高山，读起来还是「高山上有阔叶」。

| 群落 | 允许树种 |
|---|---|
| 草原 | 橡树、青翠、桦、樱、月光树、柳、棕榈 |
| 密林 | 橡/青翠/桦/樱/紫晶/月光/针叶/云杉（仍由 520 m 林分优势种决定） |
| 湖畔 | 柳、月光树、棕榈、桦、针叶、云杉（水岸林带强制走这张表） |
| 高山 | 橡/青翠（仅下限 42–45）、桦、紫晶、针叶、云杉 |
| 雪线 | 只认雪松 `snowpine` |
| 旱原 | 无 |

**实测**（`_bveg_probe23_highland.log` / `_bveg_probe21_desert.log`，新增
`grass_by_biome`、`grass_cells_by_biome`、`grass_accept_rate`、`tree_by_biome`）：

- 短草接受率：草原 `0.90/0.93`、密林 `0.49/0.51`、高山 `0.48`、雪线 `0.08`、旱原 `0.11`。
- 乔木分布：`highland|birch 12, highland|spruce 3`、`snow|snowpine 1`、
  `plain|birch 36 / palm 2 / willow 4 / cherry 2`、
  `forest|birch 48 / glowmoon 2 / conifer 4 / spruce 5 / cherry 2`、
  `lake|willow 1 / glowmoon 1 / birch 1`；`tree_wrong_biome=0`。
- 旧审计仍全绿：`stray=0`、`wrong_biome_veg=0`、`missing_scenes=[]`。

**截图**：`_v3_plain.png`（草原：短绿草）、`_v3_forest.png`（林缘空地：草明显变稀）、
`_v3_highland2.png`（高山：成片 `grass/high` 枯黄草）、`_v3_snow.png`（雪线：几乎无草）、
`_v3_desert.png`（旱原：点状干草）。

> 代价：树的抽种从"适生池"改成"适生池 ∩ 白名单"，被白名单筛掉的种会少消耗/多消耗
> 一两次 `rng`，**同 seed 的树位会再重掷一次**。草这边没有新增 `rng` 调用，
> 只是把逐株的草型判定提到逐格（同一格同型），草位不变。


## 6. 调试开关（都写在 `--` 之后，否则静默失效）

| 开关 | 作用 |
|---|---|
| `-- --veg-force=desert` | 放置时强制按该群落取表（**只借植被，不改地形/群落判定**；截图会"草地长仙人掌"，别当证据） |
| `-- --player-at=x,z` | 把玩家挪到任意位置（y 自动贴地），用来去旱原/雪线取景 |
| `-- --no-autosave` | 关自动存档（截图/探针必带，别污染 user:// 存档） |

**不要用"改出生点"的方式去某个群落**：本工程的地形与旱原/山体/雪线全部是
**相对 `SPAWN_XZ` 的偏移**（`DESERT_C` 等常量），改出生点=整张图平移。
这轮就在这上面浪费了两次截图（(2074,1468) 从旱原腹地变成湖面）。
正确做法是出生点不动、只挪玩家（`--player-at`）。

## 7. 还没做（按优先级）

1. **芦苇可采**：芦苇现在只是沼泽的"识别物"，还不能割（用途是编席/盖顶，产业链没做）。
   它的采集还要单独设计"割一丛给几根、是否留茬"。
2. **仙人掌水解**：BIOME_DESIGN_V2 §4.3 说仙人掌 +25 水，本轮只做了"看得见、挡得住"，
   采集与 +25 水解还没接（这也是 D3/D4 出生配额仍锁 ≤2 档的原因之一）。
3. **雪线/旱原的专属可收集**：v2 只把枯草接成了纤维（基本资源，不算"独有"）；
   雪块、岩缝渗水这类"群落独有"仍按旧口径**不做经济层**，等用户拍板。
4. **草清理持久化**：割草不写档，重载即恢复。
5. **数值手感**：草原灌木 p=0.080、密林蕨 0.060 是按"每区块 400 格"推的，
   实机看密度已经比 v1 明显（见 `_v2_plain6.png`），再密就会挡视线；改表即可，不动代码。
