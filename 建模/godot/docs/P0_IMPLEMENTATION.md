# P0 区域闭环实现

> 对应审计：`BIOME_MODEL_CLOSURE_AUDIT.md` 第 6 节 P0。
> 这份文档只记录**已经进代码、已经有日志/实拍证据**的内容；规划、设想、下一轮平衡不写进来。
>
> **2026-11-23 状态更新**：第 1 节「沙漠/旱原水」已整体作废。用户决定删除旱原群落，
> 沙漠 2 处绿洲与矿区 2 处水井全部改为**地形水体**（`_terrain_spots` + 区块水面网格），
> `water_source.gd` 只保留不可见交互 marker。新实现、测试与实拍见
> `docs/P0_WATER_TERRAIN.md`。本文第 1 节的旧「建模水盘/岩缝渗水」描述仅作历史记录。

## 0. 验收摘要

| P0 项 | 落地结果 | 证据 |
|---|---|---|
| 沙漠/矿区本地水 | 沙漠 2 处地形绿洲 + 矿区 2 处地形水井，进入 `water_source` 组，`survival._water_near()` 认它，带容器可按 E 喝水；水源本体不再有建模水盘；绿洲岸线另有湿沙/草环/高草与棕榈，`2.8r` 内不再生成 `rocks/` | `test_water_terrain` ALL PASS；`test_p0` ALL PASS；`P05_oasis_*.png`、`P05_well_*.png` |
| 雪线食物 | `snow` 植被表新增「雪下菌」，可采 `mushrooms`，`amount=2`、`respawn=90 s`；修掉 h>35 把雪线蘑菇全挡掉的旧门禁 | `test_snow_food` PASS；`P0_snow_fungus.png` |
| 棚屋/木箱/栅栏 | 棚屋进 `shelter` 组并真正削减夜/雨体温流失；木箱 12 格真实存取 + HUD 双列面板 + 存档；栅栏进 `barrier` 组，保留物理阻挡 | `test_p0` ALL PASS；`P0_chest_ui.png`、`P0_shelter.png` |
| 任务 t6 | 夜里必须进过 `shelter`，天亮仍在屋檐下才算完成；文案与判定一致 | `test_p0`：`quest id after roof night = t7`；`open-air night does not complete t6` |

最终验证：

- `test_p0.log`：`ALL PASS`。
- `test_ui_p0.log`：`ALL PASS tool_count=9`；`craft entries=20`；世界日志 4 条水源。
- `test_snow_food.log`：`PASS: snow fungus actually spawned`。
- `shot_p0.log`：`DONE fail=0`，五张实拍全部落盘。

---

## 1. 沙漠/旱原本地水

### 1.1 玩家看到什么

- 沙漠里有两处小绿洲：蓝色椭圆水面、沙色围沿、低面数扁石。
- 旱原里有两处岩缝渗水：更小的水盘、土色围沿、石块。
- 靠近水源，准星提示「水源 · 按 E 饮水」；没有容器则提示「需要容器（兽皮袋/陶罐）」。
- 按 E 走 `survival.drink()`：水边 + 容器 → 口渴 +35；容器判定读 `tools` 组的 `has_tool("waterskin"/"clay_pot")`，**不是**读背包计数。这是为了修掉「容器已经装备/持有，但背包里没有计数，被误判成没容器」的问题。

### 1.2 水源不是地形水系

`water_source.gd` 是固定节点，不参与 `is_water_at` 的湖泊/溪流场：

- `setup(kind, radius)` 记录 `oasis` / `seep` 与池面半径。
- `_build_visual()` 只用代码几何：
  - `WaterBottom` 深色圆柱，半径 `pool_radius * 0.96`，`y=0.030`；
  - `WaterSurface` 圆柱，半径 `pool_radius * 0.94`，`y=0.072`，透明、`UNSHADED`；
  - `BankRim` 手搓平面圆环，内径 `pool_radius * 0.94`、外径 `pool_radius + 0.78`，`y=0.082`，`CULL_DISABLED`，避免围沿整圈消失；
  - 7（渗水）/9（绿洲）个低面数扁球石，半径约 0.19，只做视觉。
- 不再放 `TorusMesh`、`qt_rock_b/c`、`qt_tree_palm`、`qt_grass_tall`。原因不是审美，是实拍里这些资产/几何会读成「斜跨水面的木条」或「横躺的苇秆」，见第 5 节。

### 1.3 世界生成顺序与净空

`world_gen.gd` 里水源不是区块生成完才补，而是**在 `_phase_layers()` 的 `_load_scenes()` 之后、区块/群落植被之前**就生成：

- `_build_water_sources()` 开头保存 `rng.state`，结束时 `rng.state = rng_state`。位置只改执行顺序，**不改变地形、树、草、石的既有随机序列**。
- 每处水源把 `[Vector2 中心, pool + 4.5]` 登记进 `_water_source_zones`。
- `_near_water_source(x, z, pad)` 做占地判定：
  - `_place_biome_veg()` 粗筛 +0.8 m；
  - `_place_cell()` 早退 +1.2 m，覆盖全局草/树/倒木/拾取物；
  - `_flush_chunk_batches()` 与 `_flush_batches_impl()` 在读 `recs` 后调用 `_filter_source_recs()`，把水源占地 +2 m 的批量记录直接丢掉。
- `_clear_biome_veg_near()` 清掉已经生成、正好压在池心的 `biome_veg` 节点。

这样做的直接原因：P0 绿洲首轮实拍有一根「横跨水面的木头」。追到最后不是水源脚本，而是 `Chunk_3_4/BatchMerged` 里的 MultiMesh 实例；单株节点清不掉。把水源提前 + 批量记录过滤后，才真正干净。

### 1.4 位置和数值

`_find_source_point()`：96 次尝试，非水、离水 7 m 以上、不在 POI/村落净空、坡度 ≤9°、高度 `WATER_Y+2.2 ~ 33`、`_biome_classify` 命中目标群落。

2026-11-23 最新日志：

```text
[world][water] oasis at (2227.5, 1536.5) h=4.59
[world][water] oasis at (2291.4, 1622.9) h=11.82
[world][water] seep at (2267.2, 1790.8) h=6.50
[world][water] seep at (2400.7, 1742.9) h=3.94
```

池面半径：

| 类型 | 群落 | 池面半径 |
|---|---|---:|
| 绿洲 1 | `desert` | 2.6 m |
| 绿洲 2 | `desert` | 2.3 m |
| 渗水 1 | `steppe` | 1.5 m |
| 渗水 2 | `steppe` | 1.4 m |

### 1.5 限制

- 水源只解决「有水可喝」，**没有**补沙漠/旱原的植物食物、黏土或木料。两区仍是远征区，不是长期定居区。
- 水盘是代码几何，不是新 GLB。近看是「一汪水 + 沙沿」，不是精细绿洲模型；P0 要的是系统闭环，不是资产升级。
- 水源不阻挡玩家，交互靠 `Area3D` + 鼠标射线；玩家可以踩进浅水盘。

---

## 2. 雪线食物

### 2.1 数据

`veg_table.gd` 的 `snow` 行新增：

```gdscript
{"res": "harvest/shroom_full", "p": 0.035, "scale": [0.55, 0.72],
 "water": false, "slope_max": 22.0, "clump": [1, 1],
 "harvest": "mushrooms", "amount": 2, "respawn": 90.0, "tag": "雪下菌"}
```

- 复用既有 `harvest/shroom_full` 模型与两态件，没有新增资产键。
- 可采 `mushrooms`，每丛 `amount=2`，90 s 回。
- 高度门禁的 bug：旧代码 `if h > 35.0 and key.begins_with("harvest/shroom")` 会把所有高海拔蘑菇挡掉；雪线蘑菇在 h>86，永远不可能生成。现在改成 `if h > 35.0 and bid != "snow" and key.begins_with("harvest/shroom")`，只对非雪线生效。

### 2.2 真实生成测试

`tools_scratch/test_snow_food.gd` 不是查表，它把玩家放到一个 h>100 的雪线点，跑一次 `_update_stream`，再数 `biome_veg` 组里的 `harvest/shroom_full` 节点。

最新日志：

```text
[snow-food] snow point = (1723.4, 1016.0) h=101.26
[world][biomeveg] c=(29,15) harvest/shroom_full×1（被避让/坡度/水位挡掉 0 次）
[snow-food] shroom nodes near snow = 1
[snow-food]   at (1810.1, 993.5) h=147.88
[snow-food] PASS: snow fungus actually spawned
```

这说明它是真生成，不是只在表里写了一条。也说明它**稀**：这一片高雪区一次流式加载只找到 1 丛。密度参数是 0.035，但雪线可用格本身少，不能把「表上概率」当成「满山都是」。

### 2.3 取证照的边界

`P0_snow_fungus.png` 里的这丛菌是**取证摆放**，不是实际生成位置；实际生成由上面的测试证明。

前两版为了「看起来像雪线」，先放 `rocks/snow_patch`，放大后变成巨大白色斜面挡住镜头；又改一圈白色薄圆盘，结果像一排浮在坡上的白盘子。最终版**不再铺假雪面**：只用真实高山草甸地表 + 一丛真实的蘑菇模型，背景保留远处的残雪/雪岩。避免「为了让截图好看，把系统事实演成另一回事」。

### 2.4 限制

- 雪线仍没有稳定本地猎物；生物只在出生点 190 m 圈投放一次。
- 雪线没有黏土，陶罐不可能本地做；兽皮袋仍要狩猎。
- 雪下菌是「可再生、应急」食物，不是长期定居粮仓。真要把雪线做成定居区，下一步要么加密度/第二食物行，要么加本地猎物刷新；这一轮没做。

---

## 3. 棚屋 / 木箱 / 栅栏

### 3.1 棚屋：保温 + 屋顶判定

`building.spawn_structure()` 在 `shelter` 根节点上 `set_script(SHELTER)`，并加 `shelter` 组与 `interactable` 组。

`survival.gd`：

- `SHELTER_RADIUS := 3.4`；
- `SHELTER_WARM_CUT := 0.25`；
- `_tick_warmth()` 先算 `loss`，命中 `_shelter_near()` 时 `loss *= 0.25`；
- `_shelter_near()` 用玩家到 `shelter` 组节点的距离 ≤3.4 判定。

这不是「棚屋模型自带 buff」：它只影响夜/雨时的体温流失，白天不额外加温，也不提供睡眠/跳时间。

`test_p0` 实测：

```text
warmth after sheltered 1s = 99.6850000083446
warmth after open 1s = 98.7400000333786
```

棚屋里的流失约为露天的 1/4。

### 3.2 木箱：12 格真实存储

`chest.gd`：

- `CAPACITY := 12`；`items: Dictionary`；
- `store()` 先算 `remaining()`，箱子满了不会吞物品；
- `take()` 只取现有数量；
- `deposit_from_inventory()` 先看箱子能收多少，再扣背包，避免「箱子满却把背包吞了」；
- `withdraw_to_inventory()` 先看背包能接多少，再取箱子，背包满时剩余仍留在箱子里；
- `save_state()` 返回 `{"items": ...}`；`building.save_state()` 增 `chests`，按 `"x|z"` 键保存，重建后 `load_state()` 灌回；
- 组 `chest` + `interactable`，按 E 通过 `hud.toggle_chest()` 打开面板。

`hud.gd` 的木箱面板：

- 左列「木箱里的东西」：点一下取回背包；
- 右列「背包」：点一下存入木箱；
- 面板标题显示 `木箱 N/12`；
- 图标按钮 normal=`_sb_track()`、hover=`_sb_key()`，和其他 HUD 一致。

`test_p0` 实测：

```text
chest deposit wood=12 left=8
PASS chest accepts 12/12
PASS chest returns 12
PASS inventory back to 20
PASS save contains chests
PASS chest items restored
```

`P0_chest_ui.png` 是 12/12 装满、左侧四行（浆果/植纤维/燧石/木头）真实显示；右侧背包重新放了 2 根木头，证明「存取两边都有内容」，不是单向假面板。

### 3.3 栅栏：物理阻挡，明确降级

`building.spawn_structure()` 对 `fence` 加 `barrier` 组，保留原有 `StaticBody3D` 碰撞。

它**没有**防御 AI、没有「围住生物」攻击逻辑；这是明确降级：栅栏的用途是物理阻挡/圈地，不是自动防御墙。图鉴/任务不应把它写成「防御工事」。

`test_p0`：

```text
PASS fence barrier group
PASS fence collision
```

### 3.4 限制

- 棚屋没有睡眠、跳时间、避雨动画；只有「屋檐下保温 + t6 判定」。
- 木箱是 12 件总容量（按物品数量算），不是 12 种类型；同种物品叠在一行。
- 木箱 UI 是点击左右列，不是拖拽；没有排序/搜索。
- 栅栏不防御生物，只挡路。

---

## 4. 任务 t6：文案与判定一致

原审计问题：t6 写「在有屋顶的地方度过一夜」，实际 `_track_night` 只看「入夜后活到天亮」。

现在 `quest.gd`：

- `t6` 文案不变：「在有屋顶的地方度过一夜」；
- `tip` 改为：「建好棚屋，入夜后待在屋檐下，直到天亮」；
- 新增 `_roof_seen`：
  - `t > NIGHT_T` 时若 `_in_shelter()`，置 `_roof_seen = true`；
  - 天亮判定要 `_roof_seen && _in_shelter()`，不是只看活到天亮；
- `_in_shelter()` 用玩家到 `shelter` 组根节点距离 ≤3.4；
- `save_state/load_state` 增 `roof_seen`，读档后不会丢「夜里已经进过屋檐」的事实。

`test_p0` 实测：

```text
PASS night marked roof seen
quest id after roof night = t7
PASS t6 completes under roof
PASS open-air night does not complete t6
```

这四行分别证明：夜里进棚屋会记状态、天亮在棚屋下会完成、露天过夜不会完成。

---

## 5. 这一轮修掉的两个真 bug

### 5.1 绿洲「横跨水面的木头」

它不是水源脚本生成的，而是**群落/全局批量植被**：`Chunk_3_4/BatchMerged` 的 MultiMesh 实例，单株节点清不掉，倒木/枯木的登记点在水盘外、模型横干伸进水面。

解决不是「再删一个模型」，而是三件事一起做：

1. `_build_water_sources()` 提前到 `_load_scenes()` 之后、区块植被之前；
2. `_water_source_zones` 登记占地，`_near_water_source()` 挡住群落植被与全局 `_place_cell`；
3. `_filter_source_recs()` 在批量打包前丢掉水源占地 +2 m 的记录。

同时 `water_source.gd` 删掉 `qt_grass_tall`（该资产近看是一根横躺苇秆），`BankRim` 关闭背面剔除并抬到 `y=0.082`。最终 `P0_oasis.png` / `P0_seep.png` 是干净水盘 + 围沿 + 石块，没有横木。

### 5.2 雪线蘑菇永远为 0

旧门禁：

```gdscript
if h > 35.0 and key.begins_with("harvest/shroom"):
    _veg_breject["shroom_h"] += 1
    continue
```

雪线高度 h>86，蘑菇必然被挡。改成 `bid != "snow"` 才执行该门禁后，`test_snow_food` 才能真的数到 1 丛。这个 bug 不修，表里写再多雪线食物都是假的。

### 5.3 取证照不再铺假雪面

为了让「雪线食物」截图有雪，试过 `rocks/snow_patch` 和白色薄圆盘，结果一个挡镜头、一个像浮空白盘子。最终删掉取证雪面，只保留真实高山草甸 + 真实蘑菇模型，并在文档里明确「菌丛是取证摆放，不是实际生成点」。

---

## 6. 验证命令

```powershell
# P0 数据/功能自检
& "D:\游戏\tools\godot\Godot_v4.7.2-stable_win64_console.exe" `
  --headless --path "D:\游戏\建模\godot" `
  --script res://tools_scratch/test_p0.gd

# UI / 世界冒烟
& "D:\游戏\tools\godot\Godot_v4.7.2-stable_win64_console.exe" `
  --headless --path "D:\游戏\建模\godot" `
  --script res://tools_scratch/test_ui.gd

# 雪线食物真实生成
& "D:\游戏\tools\godot\Godot_v4.7.2-stable_win64_console.exe" `
  --headless --path "D:\游戏\建模\godot" `
  --script res://tools_scratch/test_snow_food.gd

# 五张实拍
& "D:\游戏\tools\godot\Godot_v4.7.2-stable_win64_console.exe" `
  --path "D:\游戏\建模\godot" --resolution 1600x900 `
  --script res://tools_scratch/shot_p0.gd -- --out="D:/游戏/_shots/p0/"
```

---

## 7. 明确没做

- 沙漠/旱原的植物食物、黏土、木料；
- 雪线稳定本地猎物刷新、第二食物行、黏土替代容器；
- 棚屋睡眠/跳时间/避雨动画；
- 木箱拖拽/排序/搜索；
- 栅栏防御 AI；
- 水源精细 GLB 绿洲资产（当前是代码几何）；
- 雪线实际分布密度调优（p=0.035 的实测仍只有 1 丛，下一步再平衡）。

---

## 8. 文件索引

| 文件 | 角色 |
|---|---|
| `scripts/play/water_source.gd` | 水源节点、视觉、交互 Area3D、容器提示 |
| `scripts/world_gen.gd` | 水源选址/提前生成/净空/批量过滤/雪线蘑菇门禁 |
| `scripts/play/survival.gd` | 水边判定、棚屋保温 |
| `scripts/play/chest.gd` | 木箱 12 格数据层 |
| `scripts/play/shelter.gd` | 棚屋组/提示 |
| `scripts/play/building.gd` | 结构挂脚本、组、木箱存档 |
| `scripts/play/quest.gd` | t6 屋顶判定/存档 |
| `scripts/play/veg_table.gd` | 雪下菌行 |
| `scripts/play/hud.gd` | 木箱双列面板 |
| `tools_scratch/test_p0.gd` | P0 无头自检 |
| `tools_scratch/test_snow_food.gd` | 雪线真实生成测试 |
| `tools_scratch/shot_p0.gd` | 五张验收实拍 |
| `_shots/test_p0.log` | ALL PASS |
| `_shots/test_ui_p0.log` | ALL PASS |
| `_shots/test_snow_food.log` | PASS |
| `_shots/shot_p0.log` | DONE fail=0 |
