# P0.5 地形水体：绿洲 / 矿区水井

> 2026-11-23。本文只记录**已经进代码、有日志/实拍**的内容，不写未做的规划。
> 旧 `P0_IMPLEMENTATION.md` 第 1 节的「建模水盘 + 旱原渗水」已作废，以此文为准。

## 用户口径

- 沙漠 **2 处绿洲**，必须是**地形挖出来的小湖**，不是 `water_source.gd` 的建模水盘。
- **旱原（steppe）直接删除**，它与沙漠生态定位冲突。
- **矿区升级为与旱原同等级的独立群落**（tier3），不再只是旱原上的矿点叠加层。
- 矿区 **2 处水源**用**地形水井**，同样不是建模水面。
- 补水的物理反馈：**能下水游泳、能游到岸上**。

## 1. 群落改动

| 项 | 改动 |
|---|---|
| `scripts/play/biome_table.gd` | 删除 `steppe` 行；当前 7 个群落：`lake/plain/forest/highland/snow/desert/mine`；`mine tier=3, thirst_k=1.18, temp_day=16, temp_night=14, food_k=0.70`，与旧旱原同档 |
| `scripts/play/veg_table.gd` | 删除整个 `"steppe"` 植被块；雪线/沙漠规则保持不变 |
| `scripts/world_gen.gd` `_biome_classify_hs()` | 所有 `steppe` 返回删除；旧旱原外环 `dt<1.72 && h<34` 改判 `desert`；有矿区强度处先判 `mine` |
| `_grass_biome()` / `_grass_key_biome()` | 草地、草种表里的 `steppe` 改为 `mine` / `desert`；`TREE_BIOME` 增 `mine: []`，`GRASS_BIOME` 增 `mine: 0.02` |
| 实测 | 旧旱原采样点 `(2166,1752)` → `desert`；铁矿 `(2248,1274)` → `mine`；煤矿 `(1483,1398)` → `mine` |

## 2. 地形固定水体

### 2.1 数据表

`world_gen.gd` 新增：

- `_terrain_spots: Array`：固定水体描述（`t/p/r/h/y/dh/a/kind`）。
- `_pick_terrain_water()`：在 `_phase_layers()` 中、`_pick_mine_zones()` 之后调用；保存/恢复 `rng.state`，避免绿洲选址改变树/草/石布点。
- `_register_terrain_water(p, radius, type, kind)`：量基高、量 8 方向外圈、定局部水位、写入表并登记 `_water_source_zones`。
- `_spot_at()` 先扫 `_terrain_spots`；固定水体按 `distance < r*1.45` 命中，再走原 700 m 随机景点格。

### 2.2 坐标与水位（当前实际运行值）

| 水体 | 中心 | 半径 | 水位 y | 中心地面 | 外圈 1.15r 范围 |
|---|---|---|---|---|---|
| 绿洲 1 | `(2244.9, 1652.5)` | 12.0 | 3.00 | 1.50 | 5.20–7.48 |
| 绿洲 2 | `(2334.5, 1722.1)` | 12.0 | 5.11 | 3.61 | 7.11–9.37 |
| 铁矿水井 | `(2265.8, 1298.4)` | 3.2 | 62.34 | 60.99 | 62.25–64.80 |
| 煤矿水井 | `(1467.2, 1373.4)` | 3.2 | 9.46 | 8.11 | 10.12–10.82 |

- 绿洲水位：`min(base_h - 3.2, rim_lo - 2.0)`，中心挖深 1.5 m。
- 水井水位：`base_h - 1.05`，中心挖深 1.35 m；不再用「中心-3.2」的深坑公式。
- 水井半径由首版 4.4 收到 **3.2**（2026-11-23），井口可见水面约 5–6 m，读成矿区的井而不是小池塘。
- 四口水体中心实测 `is_water_at()` 全为真，外圈 `1.3r` 地面均高于水位。

### 2.3 地形形态

`_spot_delta()` 的两类固定水体：

- **type 5 绿洲**：中心水深 1.5 m 的碗形湖；`0.90→1.40r` 压一圈水面上 0.55 m 的浅滩，并把盆缘高土坎削平；`0.92→1.24r` 再补 0.45 m 砂脊，压住水面网格边缘，避免漏出蓝色水洼。
- **type 6 水井**：中心水深 1.35 m；`0.70→1.08r` 缓岸坡；`0.94→1.40r` 削出井台（高侧削平、低侧垫平）；`0.96→1.32r` 再加 0.55 m 土唇，读成一口有井沿的水井。

水面高度与水深的直接结果：

- 绿洲中心水深 1.5 m → 玩家落水会进入 `swimming`。
- 水井中心水深 1.35 m → 也能触发 `swimming`，但井口不再是一口黑色的深竖井。

### 2.4 水面网格

`_build_spot_water(rect, parent)`：

- 固定水体不再走 2 m 方格采样；只由**水体中心所在区块**调用 `_build_fixed_water_disc()` 一次生成整块圆盘。
- 圆盘边数：半径 ≥10 m 用 72 边，否则 48 边；径向 `ceil(r*0.8)` 圈。
- 圆盘边界跟随 `_spot_delta` 的 25 m 噪声半径（±14%）的 `0.94`，防止水盘超出盆缘。
- 顶点色 R 通道烘焙该点水深，共用 `_make_water_material()` 的水深着色/泡沫逻辑；固定小水体改用 `_make_fixed_water_material()`：浅色 `(0.24,0.50,0.50)`、深色 `(0.10,0.28,0.30)`、`base_alpha=0.82`、`SPECULAR=0.0`、`ROUGHNESS=0.85`、`EMISSION=alb*0.18`，避免盆底阴影里读成黑玻璃或亮镜面。
- **中心扇面绕序**：`_build_fixed_water_disc()` 圆心三角形原为 `[0,b,c]`，在 XZ 平面是背面；水材质 `cull_disabled` 仍会画，但受光路径与外圈正面不同，俯视会在池心读出一块约 2 m 的浅色椭圆。2026-11-23 已改为 `[0,c,b]`，池心恢复均匀。
- 节点名 `SpotWater`，挂在区块容器下；不是 `water_source` 的子节点。
- 随机景点（瀑口潭/山肩悬湖）仍保留原 2 m 网格逻辑；`t>=5` 的固定 spot 在网格循环里跳过。

### 2.5 水源交互

`scripts/play/water_source.gd` 已重写为**无 Mesh marker**：

- 不再生成 `WaterBottom` / `WaterSurface` / `BankRim` / 石块。
- `_ready()` 只加入 `water_source` / `interactable` 组，并建一个不可见 `Area3D`（`SphereShape3D radius=2.0`，`monitoring=false`）。
- `setup(kind, radius)` 保存 `source_kind`（`oasis` / `well`）。
- `get_prompt()`：有容器时「绿洲/水井 · 按 E 饮水」，无容器时「需要容器（兽皮袋/陶罐）」。
- `_on_interact()` 调 `survival.drink()`，失败走提示。
- `_build_water_sources()` 遍历 `_terrain_spots`，在岸上 `p + dir*radius*1.22` 建 marker；每个 marker 仍清 `radius+4.5` 的植被净空。

当前 marker：

- `oasis marker (2257.4, 1660.2) h=3.64`
- `oasis marker (2347.0, 1729.8) h=5.74`
- `well marker (2269.1, 1300.5) h=63.27`
- `well marker (1470.5, 1375.5) h=10.86`

## 3. 游泳 / 上岸

复用 `scripts/player.gd` 既有游泳系统，没有另写一套：

- `SWIM_DEPTH=1.2`、`SWIM_FEET=1.15`、`SWIM_SPEED=3.0`、`SWIM_UP=3.0`、`SWIM_DOWN=2.2`。
- `_update_swim()` 用 `water_level_at` + `terrain_height_at` 判 `(wl-gh)>1.2 and p.y<wl-0.45`。
- 游泳时脚底回正到 `_water_y-SWIM_FEET`；岸坡 `floor_max_angle=50°`，可走/游上岸。

`tools_scratch/test_water_terrain.gd` 用真实物理帧验证：

- 池心落水 `swimming=true`；
- 按 `move_forward` 朝岸边游，退出 `swimming` 后 `pos.y >= ground-0.15`。
- 最新日志 `after swim pos=(2251.9,1.9,1656.8) ground=1.84 swimming=false dist=8.2`。

## 4. 植被 / 矿脉避让

- `_water_source_zones` 半径 `r+4.5`，群落植被、批量草和单株资产都不长进池心。
- `_place_mine_vein()` 加 `if _is_water(x,z): continue`，矿脉/寄主岩不会长进井水面。
- 绿洲岸线已做**湿沙 → 草地 → 高草/芦苇**三层生态，见 4.1；水井岸上仍以矿土和通用植被为主。

### 4.1 绿洲岸线生态

- `_oasis_at(x,z)`：只对 `_terrain_spots` 的 `kind=="oasis"` 生效，命中半径 `r*1.72`，返回最近绿洲水体。
- `_ground_color()`：在原水位泥带之后加绿洲覆盖：
  - `ring = 1-smoothstep(1.02,1.55,d/r)`；
  - `wet_band = 1-smoothstep(0.15,0.85,h-wy)`，湿沙色 `(0.50,0.42,0.28)`；
  - `green_band = smoothstep(0.30,1.35,h-wy)*(1-smoothstep(2.8,4.2,h-wy))`，草绿色 `(0.28,0.45,0.19)`。
  只改顶点色，不改地形/水形，所以绿洲仍是一整块地形挖出的碗。
- `_grass_biome()`：命中 `_oasis_at` 返回 `lake`，`GRASS_BIOME["lake"]=1.0`，岸带按湖畔湿草满铺；`_ground_veg_ok()` 对绿洲内 `h > wy+0.08` 提前放行，绕过沙原 fam5 与全局水线泥带门禁。
- `_build_water_plants()` 新增绿洲分支：`oasis_reeds < 60`、`h-wl < 1.20`、`_oasis_at` 非空；每点 2–4 株 `water/reeds_green|reeds_dry`（缩放 1.30–1.70），并按 55% 概率补一丛 `grass/meadow_lush`（缩放 1.60–2.10）。
- `grass/meadow_lush` 的单实例节点没有 `INSTANCE_CUSTOM`，原草 shader 的 `abs_pal=1` 会把缺省 0 读成黑色；这里用 `_oasis_grass_node_material()` 挂一张朴素双面草绿 `StandardMaterial3D`，只服务绿洲岸线，不改全局草材质。
- 实拍结果：`P05_oasis_2244_1652.png`、`P05_oasis_2334_1722.png` 里绿洲已从“沙碗”变成明显的湿沙环 + 草绿岸 + 水边直立高草/苇丛剪影。

### 4.2 绿洲棕榈与禁石

- `_build_oasis_palm_ring(rect)` 在 `_build_water_plants()` 末尾调用，只在 LOD0 区块执行：沿每片绿洲 `1.18–1.68r` 的岸环取 16 个候选点，最多留 6 棵 `trees/palm`，缩放 0.80–1.12，带 `0.45 m` 树干碰撞并登记 `_tree_pts`。树落在各自区块容器里，区块卸载时一起走，不复制到别的区块。
- 当前实拍：绿洲 1 落 6 棵、绿洲 2 落 4 棵；棕榈是低面数 `qt_tree_palm`，近景是硬叶剪影，不是照片级椰树。
- **岩石**：用户口径“绿洲不要加岩石”。`_spawn_model()` 对所有 `res.begins_with("rocks/")` 且 `_oasis_at(x,z,2.8)` 命中的调用直接返回 `null`，不依赖某条散布分支自己记得判；大石与碎石两条散布分支也各自加了 `_oasis_at(...).is_empty()` 门禁。实拍里原先岸边两块大石和前方一块圆石已消失，湖岸只剩湿沙/草/棕榈/苇丛。
- 石柱/岩群仍可在绿洲 2.8r 外的沙漠地貌出现；这次只清绿洲本体，不改全图岩石分布。

### 4.3 绿洲沙洲

- 每片绿洲在 `p + (-0.35r, +0.22r)` 留一块**偏西北的沙洲**；只把 `0.27r` 的小圈抬到水位上方 `0.45 m`（`25 m` 噪声 ±0.08 m），中央仍是水，不挡取水点与游泳入水。
- `_spot_delta` 的 type 5 用**绝对目标高度** `wy + 0.45` 抬沙洲，再叠在已挖深的 `bowl5` 上，避免沙洲高度随岸坡漂移；沙洲外缘 `id 0.15→1.0` 平滑回落到湖底。
- `_build_oasis_island()` 只在包含沙洲中心的 LOD0 区块执行：一株 `0.74` 倍棕榈 + 3 丛 `water/reeds_green`；不使用 rng，重建区块构图不变。**不加岩石**，遵守“绿洲不要加岩石”的口径。
- 实拍：`P05_stream_oasis_2244_1652.png` 沙洲在左岸、带矮棕榈；`P05_stream_oasis_2334_1722.png` 同样有沙洲落点。沙洲高度实测 3.41 / 5.53 m，对应水位 3.00 / 5.11 m，均在水上且 `is_water_at=false`。
- `test_water_terrain.gd` 新增两条断言：沙洲高于水面 0.20 m、沙洲不是水；原有“中心是水/能游泳/能上岸”仍全部 PASS。

## 5. 验证

| 测试 | 结果 | 日志 |
|---|---|---|
| `test_water_terrain.gd` | ALL PASS，`DONE fail=0`：4 个体、中心是盆地/水、绿洲/水井有 `SpotWater`、游泳入水、游到岸上退出 | `D:\游戏\_shots\test_water_terrain_perf2.log` |
| `test_water_stream.gd` | ALL PASS，`DONE fail=0`：先在绿洲外 80 m 等正常 `_stream_tick` 建 5×5，再走到中心；center chunk 有 `SpotWater`、无建模 `WaterSurface/BankRim`、中心仍是地形水 | `D:\游戏\_shots\test_water_stream_perf2.log` |
| `shot_oasis_stream.gd` | `DONE fail=0`：正常流式（非局部预建）拍绿洲。**优化后**绿洲 1：25 块队列 **16,688 ms / 1,596 帧**，中心细节 **8,506 ms / 831 帧**，LOD0 中心块 `qt_tree_palm=7`、`qt_grass=18`；绿洲 2：**9,819 ms / 992 帧**，中心 **1,424 ms / 149 帧**，`qt_tree_palm=5`、`qt_grass=12`。两张主图 + `_NOGRASS` A/B | `D:\游戏\_shots\shot_oasis_stream_perf2_final.log`；`P05_stream_oasis_*.png` |
| `test_biome_p05.gd` | `DONE fail=0`：无 steppe、旧旱原采样判 desert、两矿区中心判 mine、两水井判 mine | `D:\游戏\_shots\test_biome_p05_perf2.log` |
| `test_p0.gd` | `ALL PASS`：水源 marker 无 `WaterSurface/BankRim`、饮水/容器门槛、木箱/棚屋/t6 回归 | `D:\游戏\_shots\test_p0_perf2.log` |
| `test_ui.gd` | `ALL PASS tool_count=9`；`craft entries=20` | `D:\游戏\_shots\test_ui_perf2.log` |

实拍：

- `D:\游戏\_shots\p05\P05_oasis_2244_1652.png`：绿洲 1，6 棵棕榈 + 草绿岸，`2.8r` 内无 `rocks/`。
- `D:\游戏\_shots\p05\P05_oasis_2334_1722.png`：绿洲 2，4 棵棕榈 + 草绿岸，`2.8r` 内无 `rocks/`。
- `D:\游戏\_shots\p05\P05_stream_oasis_2244_1652.png`：正常流式实拍，7 棵棕榈。
- `D:\游戏\_shots\p05\P05_stream_oasis_2334_1722.png`：正常流式实拍，5 棵棕榈。
- `D:\游戏\_shots\scene_island\P05_stream_oasis_2244_1652.png`：加入沙洲后的正常流式实拍，绿洲 1 沙洲 + 矮棕榈。
- `D:\游戏\_shots\scene_island\P05_stream_oasis_2334_1722.png`：加入沙洲后的正常流式实拍，绿洲 2 沙洲落点。
- `D:\游戏\_shots\p05\P05_well_2265_1298.png`
- `D:\游戏\_shots\p05\P05_well_1467_1373.png`

截图脚本 `tools_scratch/shot_water.gd` 用 `_stream_on=false` + 手动建目标周围 3×3 区块（中心块升到 LOD0 以带入岸线细节），只验证水体/岸线本身；不是正常游玩流式的性能验收。

## 6. 已知边界

- 水面中心浅色椭圆已定位并修复：不是漂浮模型，是 `_build_fixed_water_disc()` 圆心扇面绕序 `[0,b,c]` 造成背面受光；已改为 `[0,c,b]`，`P05_diag_water_on.png` 池心均匀。固定水材质现在是 `SPECULAR=0.0 / ROUGHNESS=0.85 / EMISSION=0.18`。
- 水井是地形井台+土唇，不是石砌井圈 GLB；符合「地形形成的而不是建模」的口径。当前井半径 3.2，可见水口约 5–6 m。
- 绿洲岸线高草使用朴素双面草绿材质，不是全局草 shader 的逐实例色板；近看是低面数直叶，不是照片级芦苇。`water/reeds_green` 仍映射到 `qt_reeds_dry`，近景可能读成横躺枯苇，属于资产名不副实的既有问题。
- 绿洲棕榈是程序化 `trees/palm`，每片最多 6 棵；局部预建实拍绿洲 1 为 6、绿洲 2 为 4；正常流式重建后为 7、5（落点受岸坡/水面/树距及区块顺序影响，不保证两片一样密）。
- `rocks/` 在绿洲 `2.8r` 内被 `_spawn_model()` 统一拦截；这是资源名前缀级门禁，不是只删某两张截图里的三块石头。
- 正常流式已在 `shot_oasis_stream.gd` 实拍并计时：**优化后**绿洲 1 的 25 块队列 **16,688 ms / 1,596 帧**，中心细节 **8,506 ms / 831 帧**；绿洲 2 为 **9,819 ms / 992 帧** 和 **1,424 ms / 149 帧**（最初基线分别是 21,332 / 10,906、13,986 / 1,900）。这是窗口化 1600×900 的真实主线程流式耗时，**仍偏慢**；当前瓶颈是 LOD0 的草/群落植被构建（单块约 1.25 s），不是 `ground_h` 重复求值。
- 2026-11-23 第一档油耗优化：① `ground_h` 对“x/z 恰为整数”的 1 m 格点做精确 double 缓存（只命中区块网格点，不插值，生成结果逐位不变；上限 400k 防无限世界涨内存）；② `_spawn_pad` 在 `d > 62+14+30` 时直接返回，省一次噪声；③ LOD1 不跑采集物分支，`poi05` 与只在草毯分支使用的 `_dominant_tree` 改为惰性计算。试过 LOD1 补 61×61 节点表和缩小 `GC_HALO`，均无净收益，已回退。
- 2026-11-23 第二档流式优化（生成结果不变）：① `_min_ground` / `_site` / `_water_within` / `_near_water` 的四/八方向 `cos/sin` 改为 `_init` 里预生成表，角度表达式与原代码逐字相同，落点逐位一致；② `_spot_at` 对同一 700 m 格缓存“3×3 景点格全空”，格内点直接返回空结果，不再每点 9 次 `_spot_cell`；③ `_forest_anchor` 的抖动锚点按 520 m 格缓存，`_forest_cell` 每次 9 个锚点不再重复算 hash。**试过 LOD1 惰性 `site/dens/grove/rocky`：树上计数从 36→34，已回退，不保留。**
- 优化后 5 项回归仍全过：`test_water_terrain` / `test_water_stream` / `test_biome_p05` / `test_p0` / `test_ui`；日志为 `test_*_perf2.log`。
- 岸坡上的白色细片与黑三角做过 A/B：隐藏 `qt_grass`、`GrassSeam`、`qt_item` 后白色细片仍在，且诊断遍历 30 m 内没有任何 `rocks/` 节点；因此它们不是新加岩石，也不是草叶主体，暂判为地形三角/贴地受光残片，未做正式修复。
- 绿洲棕榈/高草只在 LOD0 区块生成，LOD1→LOD0 时会有一次细节补入；当前没有专门的淡入，进近时可能看到树/草跳出。
- 截图脚本 `shot_water.gd` 仍用 `_stream_on=false` + 手动 3×3 局部预建，只为了让画面稳定、不出现流式空洞；它不是正常游玩流式的性能证据。正常流式证据见 `shot_oasis_stream.gd`。
- 回滚备份：`D:\游戏\建模\godot\scripts\.bak-water-20261123b`（6 文件）、`.bak-p0-20261123`。

## 7. 复跑命令

```powershell
& "D:\游戏\tools\godot\Godot_v4.7.2-stable_win64_console.exe" --headless --path "D:\游戏\建模\godot" `
  --script res://tools_scratch/test_water_terrain.gd

& "D:\游戏\tools\godot\Godot_v4.7.2-stable_win64_console.exe" --path "D:\游戏\建模\godot" `
  --resolution 1600x900 --script res://tools_scratch/shot_water.gd -- --out=D:/游戏/_shots/p05/

& "D:\游戏\tools\godot\Godot_v4.7.2-stable_win64_console.exe" --path "D:\游戏\建模\godot" `
  --resolution 1600x900 --script res://tools_scratch/shot_oasis_stream.gd -- --out=D:/游戏/_shots/p05/
```
