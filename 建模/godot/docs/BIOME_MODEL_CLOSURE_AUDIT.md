# 区域—建模—基础闭环审计（2026-11-23）

> **2026-11-23 回填**：P0 四项已从「建议」落成代码并跑过 `test_p0` / `test_snow_food` / `test_ui` / `shot_p0`。实现细节和逐条证据见 `docs/P0_IMPLEMENTATION.md`，五图验收见 `_shots/p0/P0_accept_sheet.png`。本文件保留原审计口径，但结论、5.2/5.3 矩阵和第 6 节已按代码事实回填；规划仍不算已实现。
>
> **2026-11-23 水体增补**：`steppe` 已删除，`mine` 升为 tier3 独立群落；沙漠 2 处绿洲、矿区 2 处水井改为地形水体，旧「2 处绿洲 + 2 处岩缝渗水」与「建模水盘」描述作废。新实现与证据见 `docs/P0_WATER_TERRAIN.md`。
>
> **2026-11-24 遗迹模型下线**：`world_gen.gd` 新增 `CIV_MODELS=false`，`_build_civs_in_chunk()` 直接返回，拱门/方尖碑/石圈/铺地/散石等人工遗迹构件不再生成；台地/峡谷/沙下城地貌保留。4 个专属遗迹 GLB（`qt_pillar` / `qt_arch` / `qt_obelisk` / `qt_ruin_floor`）已从 `assets/quad` 删除，备份在 `D:\游戏\_backups\godot_ruin_assets_20261124`。本文件里“4 个遗迹构件 GLB 都在资产库”是下线前的库存事实，已作废。
>
> **2026-12-07 数值口径**：`warmth_k` 已删除，体温改用 `temp_day/temp_night` 摄氏度；本文件旧表中的 `warmth_k` 仅作历史审计，当前以 `biome_table.gd` 为准。

## 0. 结论先行

- **实际运行的是 7 个群落，不是设计稿里的 9 个。** 台地/峡谷并入 `highland`，绯樱谷地并入 `forest`；当前为 `lake/plain/forest/highland/snow/desert/mine`，`steppe` 已删除，`mine` 作为 tier3 独立群落。
- **出生带的“生存→制作→建造→冶炼”闭环成立。** 出生点只可能是湖畔/草原/密林；60 m 内有水，60 m 圈保证木 12、燧石 6、纤维 10，112 m 圈保证黏土 3；20 条合成、石炉冶炼、铁器升级都有代码与测试证据。
- **“七个区域各自基础自给”仍不成立，但 P0 的最小水/食物/建筑断点已补。** 湖畔/草原/密林成立；高山半闭环；雪线 P0 后“有可采雪下菌”，但实测很稀；沙漠/矿区 P0 后有 2 处地形绿洲、2 处地形水井可反复喝，但仍没有各自完整的植物食物/黏土/木料闭环，仍偏远征区。
- **建模映射本身基本完整。** 13 个群落专项植被键全部有 GLB 映射；11 个树种共用 6 个树 GLB；56 个块面 GLB（原 60，2026-11-24 删除 4 个遗迹构件）、18 个成品 `craft_*`、3 个生物 GLB 都在资产库。缺的不是“模型文件”，而是区域食物/黏土、雪线猎物、棚屋睡眠等更深的系统闭环；P0 已先补最小水/建筑/t6。
- **建筑功能在 P0 后补齐了棚屋和木箱；栅栏是明确降级。** 棚屋进 `shelter` 组，夜/雨体温流失压到 1/4，并参与 t6 屋顶判定；木箱 12 格真实存取 + HUD 双列面板 + 存档；栅栏只有 `barrier` 组和物理碰撞，不假装有防御 AI。任务 t6 已改成“夜里进过 shelter，天亮仍在屋檐下”。

---

## 1. 审计口径

本审计只把**代码里实际生成、实际可交互的内容**算作已实现；`BIOME_RESOURCES.md`、`BIOME_DESIGN_V2.md` 里的“待做/规划”章节不算。

“基础闭环”拆成四层看：

1. **出生即可活**：水、食物、火/保暖、容器。
2. **就地取材能重建**：木、燧石、纤维、黏土/兽皮，足够做斧、镐、容器、工作台、石炉。
3. **制作→建造→冶炼有真实系统**：配方、门槛、产出、消耗都能跑通。
4. **任务文案与判定一致**：HUD 说的目标和代码实际检查的目标一致。

---

## 2. 当前区域

### 2.1 七个群落

| id | 中文 | tier | thirst_k | warmth_k（旧） | food_k | 判定/地形 |
|---|---|---:|---:|---:|---:|---|
| `lake` | 湖畔湿地 | 1 | 0.85 | 1.00 | 1.20 | 水体 + 沙滩 + 湿地；芦苇/湿生蕨/蘑菇 |
| `plain` | 苍翠草原 | 1 | 1.00 | 1.00 | 1.00 | 默认低地草原；高草/灌木/浆果 |
| `forest` | 密林/谷地 | 2 | 0.95 | 1.05 | 1.25 | 林分掩膜；绯樱谷地并入此档 |
| `highland` | 高山/台地/峡谷 | 3 | 1.10 | 1.35 | 0.80 | `h > 42`；紫晶台地/峡谷作为宿主地形上的地标，不单独成群落 |
| `snow` | 雪线 | 4 | 1.20 | 1.80 | 0.60 | `h > 86`；雪松/雪下枯草/残雪/雪下菌 |
| `desert` | 沙漠 | 4 | 1.45 | 0.88 | 0.35 | 沙漠椭圆内且 `h < 26`；沙面/仙人掌/两处绿洲 |
| `steppe` | 旱原 | 3 | 1.18 | 1.00 | 0.70 | 沙漠椭圆外环、`h < 34`；枯草/旱生灌木/枯木/两处渗水 |

判定顺序（`world_gen.gd _biome_classify_hs`）：

1. `h > 86` → `snow`
2. 沙漠椭圆 `dt < 1.02` 且 `h < 26` → `desert`
3. `_water_within(x,z,6.0)` → `lake`
4. `dt < 1.72` 且 `h < 34` → `steppe`
5. `_grove_mask > 0.45` → `forest`
6. `h > 42` → `highland`
7. 否则 `plain`

### 2.2 出生点限制

`_pick_spawn` 的条件是：非水、坡度 ≤9°、高度 `WATER_Y+1.2 ~ 34`、`tier <= 2`、60 m 内有水、不在 POI/营地净空。

所以**默认出生只可能是 `lake` / `plain` / `forest`**。沙漠、旱原、高山、雪线不会作为出生群落；P0 后沙漠/旱原已有本地固定水源，但仍缺植物食物/黏土/木料，雪线食物仍很稀，所以这条出生限制继续保留。

### 2.3 非群落叠加层

这些不是独立群落，但属于“当前有的区域/地点”：

- **出生营地**：绑在出生点附近的村庄道具/寨墙/篝火/晾架/烤架/木桥；加 60 m 木/燧石/纤维保底圈与 112 m 黏土保底圈。
- **矿区/岩带**：岩石与矿石的主分布区；`MINE_ROCK_TYPES` 在矿区内生效。矿区外仍有低概率散石，但密度远低于矿区，不能当作区域石材保证。
- **文明遗址**：8 类 `CIV_SITES`，按落点地形匹配；`_civ_guaranteed` 保证世界至少有一处。
- **瀑布**：`props/fall → qt_fall`，出生构图的一部分。
- **洞穴**：只有 `CAVE_PLAN.md` 规划，代码未落地。

---

## 3. 建模总账

### 3.1 分层

| 层 | 实际内容 | 说明 |
|---|---|---|
| 地形 | 程序网格 + 地面 shader | 不是 GLB；高度/湿度/坡度/岩性现场求值 |
| 块面资产 | `assets/quad/` 60 个 GLB | 树、草、蕨、芦苇、石、矿、采集物、生物、遗迹件混放；不是 60 个都在当前群落使用 |
| 成品制作物 | `assets/craft/` 18 个 GLB | 7 工具 + 4 容器 + 绳 + 6 建筑 |
| 图标 | `assets/icons/craft/` 18 张 | 只服务 UI |
| 遗迹巨构 | 程序化盒/柱 | `gate_60`、`obelisk_40`、`ring_pillars`、`fallen_block`、`mesa_stele`、`sunken_bell` 不是 GLB |
| 遗迹构件 | `qt_pillar` / `qt_arch` / `qt_obelisk` / `qt_ruin_floor` | **已删除**（2026-11-24，备份 `D:\游戏\_backups\godot_ruin_assets_20261124`）；残件另用 `qt_rock_b/c` |

### 3.2 树木/灌木：11 个树资源键 + 2 个灌木键，共用 6 个树 GLB + 1 个灌木 GLB

| 生态种 | 实际 GLB | 备注 |
|---|---|---|
| `oak` / `verdant` / `cherry` / `blossom` / `amethyst` | `qt_tree_broad` | 紫晶/绯樱靠材质与缩放区分，不单独建件 |
| `conifer` | `qt_tree_conifer` | 针叶 |
| `snowpine` | `qt_tree_conifer` | 雪原专属叶色适应，旧 `qt_tree_snowpine` 已停用 |
| `birch` | `qt_tree_birch` | 桦 |
| `palm` | `qt_tree_palm` | 棕榈 |
| `glowmoon` | `qt_tree_giant` | 巨树/月辉 |
| `dead` | `qt_tree_snag` | 枯木 |
| `shrub` / `shrub_conifer` | `qt_shrub_conifer` | 两个灌木键当前都挂针叶矮灌；旧 `qt_shrub`（三瓣圆钝苔石造型）已不作为灌木使用 |

所有有碰撞的树进 `tree` 组，`chop_hp=3.0`；砍倒掉 3 木头，必须拿斧，石斧 2.4×、铁斧 3.6×。当前 7 个群落白名单实际用到其中 9 个键（`dead` / `blossom` 只在资产映射里，不参与当前白名单）。

### 3.3 群落专项植被：24 条规则，13 个唯一资源键

`veg_table.gd` 是唯一真源，`world_gen` 只照表执行。13 个键全部有 `QUAD_ALIAS` 映射：

```text
harvest/fiber_full      -> qt_harvest_fiber_full
harvest/berry_full      -> qt_harvest_berry_full
harvest/shroom_full     -> qt_harvest_shroom_full
grass/dry               -> qt_grass_dry
grass/high              -> qt_grass_dry
shrubs/shrub            -> qt_shrub_conifer
shrubs/shrub_conifer    -> qt_shrub_conifer
deadwood/snag           -> qt_tree_snag
desert/cactus           -> qt_cactus
trees/snowpine          -> qt_tree_conifer
water/reeds_green       -> qt_reeds_dry
ferns/fern              -> qt_fern
ferns/fern_tall         -> qt_fern_tall
```

注意：`water/reeds_green` 实际挂的是干苇件 `qt_reeds_dry`，靠材质染色读成绿苇；`shrubs/shrub` 也挂针叶矮灌 `qt_shrub_conifer`，不是旧 `qt_shrub`。两者都不是缺模型，而是共用件。

静态核对结果：`VEG_UNIQUE=13`、`UNMAPPED=0`、`MISSING_FILE=0`；13 个键全部能在 `assets/quad/` 找到对应 GLB。

### 3.4 草/地被/岩石/矿/生物

- **草**：`grass/lush → qt_grass`、`grass/dry|high|frost → qt_grass_dry`、`meadow_* → qt_grass_tall`。
- **地面补丁**：`qt_patch_dirt`、`qt_patch_gravel`、`qt_patch_moss`。
- **低地岩组** `ROCKS_LOW`：mossy / cobble / pebble / boulder / block。
- **高地岩组** `ROCKS_HIGH`：shale / rubble / crag / block / crystal / cliff_slab / scree_pile / snow_patch。
- **矿区岩组** `MINE_ROCK_TYPES`：boulder / block / crag / rubble / shale / cliff_slab / scree_pile。
- **岩石/矿主要收进矿区。** 2026-11-23 起普通石密度大幅下调：矿区外只剩低概率散石（基础项 `0.012`，再乘 `0.40`），矿区内才按 `MINE_ROCK_TYPES` 加密；铁矿区偏高山/雪线，煤矿区偏森林/草原。所以“某区域有某套岩石”不是按群落保证的，而是看矿区落点和当地高度。水岸另有 `rocks/cliff`。
- **岩型 → GLB**：boulder/wall/cliff→`qt_rock_a`；pebble/cobble/gravel/ruin_base/stone_circle/broken_arch/broken_obelisk→`qt_rock_b`；mossy/rubble/shale/crystal/ore→`qt_rock_c`；crag→`qt_rock_d`；block→`qt_rock_e`；`qt_cliff_slab`、`qt_scree_pile`、`qt_snow_patch`、`qt_iron_ore`、`qt_coal_ore` 各自独立。
- **矿**：`qt_iron_ore`、`qt_coal_ore`；铁矿 `h 30~110`（矿区选址实际 `34~100`），煤 `h 10~60`（矿区选址实际 `10~54`）；都要石镐/铁镐。
- **生物**：`qt_char_deer`、`qt_char_boar`、`qt_char_wolf`；配额 deer 14 / boar 8 / wolf 4，总上限 26。玩家是 `qt_hero`，不属于群落资产。

### 3.5 采集物/拾取物/容器

- 采集两态：`qt_harvest_{fiber,berry,shroom}_{full,depleted}`。
- 地上拾取：`qt_item_log`、`qt_item_flint`、`qt_item_fiber`、`qt_item_berry`、`qt_item_mushroom`。
- 黏土坑：`qt_clay_pit`；陶罐成品：`qt_clay_pot`。世界拾取物 `items/pot` 仍映射 `qt_clay_pot`，但陶罐实际由制作产出，不在世界撒。
- 倒木/枯枝：`qt_deadwood`（`deadwood/log`、`branch_pile` 等）；和 `deadwood/snag → qt_tree_snag` 是两个不同模型。

### 3.6 18 个成品制作物

- 工具 7：`craft_stone_axe`、`craft_iron_axe`、`craft_stone_pickaxe`、`craft_iron_pickaxe`、`craft_torch`、`craft_spear`、`craft_iron_spear`
- 容器 4：`craft_backpack`、`craft_big_backpack`、`craft_waterskin`、`craft_clay_pot`
- 材料 1：`craft_rope`
- 建筑 6：`craft_campfire`、`craft_shelter`、`craft_chest`、`craft_fence`、`craft_workbench`、`craft_furnace`

这 18 件是**玩家产物**，不按群落换模型；任何区域做出来都是同一个 GLB。第一人称的镐仍是 P1 代码模型，斧/矛走 GLB。

出生营地另有村庄道具（寨墙段/角件/门扇/梯/桥）与旧篝火 `qt_fire`；它们不是玩家建造物，不计入 18 件制作物。

---

## 4. 区域 → 建模矩阵

### 4.1 树木 + 专项植被 + 可采集物

| 区域 | 树木白名单 → 实际 GLB | 专项植被 → 实际 GLB | 可采集食物/纤维 |
|---|---|---|---|
| 湖畔湿地 `lake` | glowmoon→`qt_tree_giant`；palm→`qt_tree_palm`；birch→`qt_tree_birch`；conifer→`qt_tree_conifer` | 绿苇→`qt_reeds_dry`；湿生蕨→`qt_fern`；高草→`qt_harvest_fiber_full`；蘑菇→`qt_harvest_shroom_full`；睡莲→`qt_lily_pad` / `qt_lily_flower` | 纤维 1/45 s；蘑菇 2/75 s；芦苇/蕨/睡莲纯装饰 |
| 苍翠草原 `plain` | oak/verdant/cherry→`qt_tree_broad`；birch→`qt_tree_birch`；glowmoon→`qt_tree_giant`；palm→`qt_tree_palm` | 高草→`qt_harvest_fiber_full`；灌木→`qt_shrub_conifer`；浆果→`qt_harvest_berry_full` | 纤维 1/45 s；浆果 2/90 s |
| 密林/谷地 `forest` | oak/verdant/cherry/amethyst→`qt_tree_broad`；birch→`qt_tree_birch`；glowmoon→`qt_tree_giant`；conifer→`qt_tree_conifer` | 高草→`qt_harvest_fiber_full`；蕨→`qt_fern`；蘑菇→`qt_harvest_shroom_full` | 纤维 1/45 s；蘑菇 2/75 s |
| 高山/台地/峡谷 `highland` | oak/verdant/amethyst→`qt_tree_broad`；birch→`qt_tree_birch`；conifer→`qt_tree_conifer` | 高山高草→`qt_harvest_fiber_full`；针叶灌→`qt_shrub_conifer`；高蕨→`qt_fern_tall`；浆果→`qt_harvest_berry_full` | 纤维 1/60 s；浆果 2/120 s |
| 雪线 `snow` | snowpine→`qt_tree_conifer`（雪原叶色适应） | 雪下枯草→`qt_grass_dry`；针叶灌→`qt_shrub_conifer`；枯木→`qt_tree_snag`（缩放 0.001 隐藏）；雪下菌→`qt_harvest_shroom_full` | 纤维 1/90 s；雪下菌 2/90 s（实测高雪区只 1 丛，稀） |
| 沙漠 `desert` | 无树 | 仙人掌→`qt_cactus`（`harvest=""`、碰撞 0.34）；枯木→`qt_tree_snag` | 无可采集植被；仙人掌/枯木纯装饰 |
| 旱原 `steppe` | 无树 | 枯草→`qt_grass_dry`；旱生灌木→`qt_shrub_conifer`；枯木→`qt_tree_snag` | 纤维 1/120 s；枯木装饰 |

草密度：plain/lake 1.00、forest 0.55、highland 0.50、snow 0.08、steppe 0.42、desert 0.02。草型走 lush/dry/high/frost 四套，实际只复用 `qt_grass`、`qt_grass_dry`、`qt_grass_tall` 三个 GLB。

所有区域共用、不重复列在每行的模型：地面补丁 `qt_patch_dirt/gravel/moss`；草族三件；矿区岩组（矿区为主，矿区外低概率散石）；采集两态六件；拾取物五件；黏土坑/陶罐；生物三件；玩家 `qt_hero`；18 件 `craft_*`。上表只列各群落的**专属/特征件**。

### 4.2 岩石/矿 + 生物 + 地标

| 区域 | 岩石/矿（矿区为主；矿区外低概率散石） | 生物（当前只出生点 190 m 圈投放） | 地标 |
|---|---|---|---|
| 湖畔湿地 `lake` | 矿区不保证落入；若落煤矿区则低地岩组；矿区外低概率散石 | 鹿、野猪（湿地/低地） | `lake_cult`：环柱 + 40 m 方尖碑 |
| 苍翠草原 `plain` | 可能落煤矿区（低地岩组）；矿区外低概率散石 | 鹿、野猪 | `ring_builders`：环柱 + 方尖碑 + 60 m 门 |
| 密林/谷地 `forest` | 可能落煤矿区（低地岩组，局部山脊转高地组）；矿区外低概率散石 | 鹿、野猪 | `forest_fey`：无巨构，只有石圈/土堆/小径尺度遗迹 |
| 高山/台地/峡谷 `highland` | 主要可能落铁矿区（高地岩组 + 残雪）；矿区外低概率散石/残雪 | 鹿、狼（高处/干处） | `mountain_city`：60 m 门 + 方尖碑；`mesa_altar`：矮碑；`ribs`：沉钟 |
| 雪线 `snow` | 可能落铁矿区（高地岩组 + 残雪）；矿区外低概率散石/残雪 | 鹿、狼（若在 190 m 圈内） | 无专属文明类型；高地岩组/残雪为主 |
| 沙漠 `desert` | 通常无矿区（铁矿要求 h≥34，煤矿偏林缘/草原）；沙区散石被 barren 压低 | 鹿（若在 190 m 圈内） | `buried_city`：半埋 60 m 门 + 倒块 |
| 旱原 `steppe` | 通常无矿区；矿区外低概率散石 | 鹿、野猪、狼（若在 190 m 圈内） | `sunken_city`：倒块 + 方尖碑 + 环柱 |

说明：

- 地标不是每个区块都有；`CIV_SITES` 按落点地形评分，森林类型没有巨构。
- 巨构 `gate_60` / `ring_pillars` / `fallen_block` / `mesa_stele` / `sunken_bell` 是 `_build_giant` 程序化盒/柱，不是 GLB；`qt_pillar` / `qt_arch` / `qt_obelisk` / `qt_ruin_floor` 是已删除的遗迹 GLB 构件（2026-11-24 下线）。
- 生物不是按群落铺满全图。`_spawn_creatures()` 只在出生点周围 `CREATURE_HALF=190 m` 的圈里投放一次，不随区块流式补生；远离出生点的雪线/沙漠/旱原大概率没有本地猎物。这是比“某区域食物少”更硬的断点。

---

## 5. 基础闭环矩阵

### 5.1 全局出生带：成立

已验证事实：

- `test_ui`：`craft entries=20`、`total=28 cap=45`、四页 visible、`tool_count=9`，ALL PASS。
- `test_pickaxe`：ALL PASS（空手采浆果、石镐门槛、铁镐拒绝/接受、按 5 装备）。
- `test_smelt`：ALL PASS（2 铁矿 + 1 煤 → 1 铁锭，8 s）。
- `shot_craft`：`DONE fail=0`；`GLB=18`、`ICON=18`。

出生带闭环链：

```text
出生（lake/plain/forest，60 m 有水）
  → 60 m 圈保底：木12 / 燧石6 / 纤维10
  → 112 m 圈保底：黏土3
  → 石斧（木1+燧石1+绳1）
  → 篝火（木3，点燃再1木）
  → 容器（陶罐 黏土3+纤维1 / 兽皮袋 兽皮2+纤维1）
  → 喝水（水边+容器；篝火6 m+容器+雪块；生啃雪）
  → 食物（浆果/蘑菇+8；熟肉+30；烤蘑菇+14）
  → 工作台（木6+燧石2）
  → 石镐（木2+燧石2+绳1）
  → 石炉（木8+燧石6）
  → 2铁+1煤 → 铁锭
  → 铁斧/铁镐（铁锭2+木/绳）
```

这条链是成立的；它也是当前唯一被测试和实拍验证过的“基础闭环”。

数值口径：水边喝水 +35（必须有容器）；篝火化雪 +35（容器 + 雪块）；生啃雪 +12 口渴、−8 体温。浆果/蘑菇 +8 饥饿；熟肉 +30；烤蘑菇 +14；生肉 +12。口渴/饥饿/失温归零后每 2 s 掉血；当时雪线 `warmth_k=1.8`、失温缓冲约 30 s；当前已改为摄氏度模型、40 s。

注意验证边界：以上自动化证据覆盖 UI、工具门槛、冶炼；**没有逐群落的生存模拟测试**。区域闭环的结论来自代码路径审计，不是“每个群落都实际跑了一夜”的实机结论。

### 5.2 逐区域：P0 后仍未全部自给

| 区域 | 水 | 食物 | 木/纤维/黏土 | 容器/保暖 | 判定 |
|---|---|---|---|---|---|
| 湖畔 `lake` | 水体直接喝（需容器） | 蘑菇 + 鹿/猪（若近出生圈） | 木/纤维稳定；黏土靠岸线 | 陶罐或兽皮袋；篝火 | ✅ 基础自给 |
| 草原 `plain` | 60 m 内水体（出生校验保证） | 浆果 + 鹿/猪 | 木/纤维稳定；黏土靠岸线 | 同上 | ✅ 基础自给 |
| 密林 `forest` | 溪/河；出生校验保证 60 m 有水 | 蘑菇 + 鹿/猪 | 木/纤维稳定；黏土靠岸线 | 同上 | ✅ 基础自给（单片林可能离水远） |
| 高山 `highland` | 溪流或残雪（均非保证）；岩缝渗水未做 | 浆果 + 鹿/狼（若近出生圈） | 木/纤维有；黏土无稳定来源 | 陶罐难；兽皮袋可走狩猎 | ⚠️ 半闭环 |
| 雪线 `snow` | 残雪（非保证）+ 火 + 容器；或生啃雪（降温） | 雪下菌 2/90 s（P0 新增；实测只 1 丛，稀） + 鹿/狼（可能不在 190 m 圈） | 雪松可砍；纤维极稀；无黏土 | 陶罐不可能本地做；兽皮袋靠狩猎 | ⚠️ P0 补了食物，仍只是极限可活；长期定居不成立 |
| 沙漠 `desert` | **2 处绿洲（P0 固定水源，可反复喝）** | 无植物食物；鹿可能不在圈内 | 无树、无高草；只有低概率散件 | 黏土无；兽皮袋需兽皮/纤维 | ❌ P0 修了水，食物/黏土/木料仍无；远征区 |
| 旱原 `steppe` | **2 处岩缝渗水（P0 固定水源，可反复喝）** | 无植物食物；鹿/猪/狼可能不在圈内 | 无树；枯草可采纤维；黏土无 | 兽皮袋需狩猎；陶罐不可能本地做 | ❌ P0 修了水，食物/黏土/木料仍无；远征区 |

### 5.3 功能建筑：P0 后棚屋/木箱有真实功能

| 建筑 | 当前真实功能 | 状态 |
|---|---|---|
| 篝火 `campfire` | 点燃/熄灭、6 m 取暖、烹饪、光照 | ✅ 系统闭环 |
| 工作台 `workbench` | 工具/容器制作门槛，靠近判定 | ✅ 系统闭环 |
| 石炉 `furnace` | 2 铁 + 1 煤 → 铁锭，8 s，有火光 | ✅ 系统闭环 |
| 棚屋 `shelter` | 进 `shelter` 组；夜/雨体温流失 ×0.25；按 E 有屋檐提示；参与 t6 屋顶判定 | ✅ P0 功能（保温+屋顶；无睡眠/跳时间） |
| 木箱 `chest` | 12 格真实 `items`；左列取回/右列存入的 HUD 双列面板；按 `x\|z` 存档/读回 | ✅ P0 功能（12 件总量，非 12 种类型） |
| 栅栏 `fence` | `barrier` 组 + 原有物理碰撞 | ✅ 明确降级（只挡路，不防御生物） |

任务链第 5 步“建造一处避雨棚”仍由 `shelter_built` 事件触发。第 6 步已经不再只看“活到天亮”：`_track_night` 在 `t > NIGHT_T` 时若 `_in_shelter()` 就记 `_roof_seen`，天亮时必须 `_roof_seen && _in_shelter()`。露天过夜不会完成 t6，`test_p0` 有反向用例。

---

## 6. 断点清单（按优先级）

### P0：已回填（2026-11-23）

1. **沙漠/旱原补水 — ✅ 已实现**
   - 方案 A 落地：2 处绿洲（`desert`）+ 2 处岩缝渗水（`steppe`）。
   - `scripts/play/water_source.gd` 是固定水源节点；`survival._water_near()` 扫 `water_source` 组，`drink()` 仍要求 `waterskin` / `clay_pot`。
   - `world_gen._build_water_sources()` 在区块植被之前生成，登记 `_water_source_zones`，并用 `_filter_source_recs()` 把水源占地 +2 m 的批量植被丢掉；这修掉了首轮实拍“横跨水面的木头”。
   - 限制：只解决水，不解决沙漠/旱原的植物食物、黏土、木料。两区仍是远征区。

2. **雪线食物 — ✅ 已实现（稀）**
   - `veg_table.gd` 的 `snow` 行新增 `harvest/shroom_full`：`p=0.035`、`amount=2`、`respawn=90 s`、tag「雪下菌」。
   - 修掉旧门禁：`if h > 35.0 and bid != "snow" and key.begins_with("harvest/shroom")`，否则 h>86 的雪线蘑菇永远生成 0。
   - `test_snow_food` 真实统计：雪线 h=101.26 采样，找到 1 丛 `harvest/shroom_full`，位置 h=147.88，PASS。
   - 限制：只有 1 丛，不是稳定粮仓；雪线仍无本地猎物/黏土，长期定居不成立。

3. **棚屋/木箱/栅栏 — ✅ 已实现（栅栏明确降级）**
   - 棚屋：`shelter.gd` + `shelter` 组；`SHELTER_RADIUS=3.4`、`SHELTER_WARM_CUT=0.25`；夜/雨体温流失压到 1/4。`test_p0` 实测棚屋 1 s 后 99.685、露天 98.740。
   - 木箱：`chest.gd` 12 格真实 `items`；HUD 左列取回/右列存入；`building.save_state()` 增 `chests` 并按 `x|z` 读回。`test_p0` 实测存 12/12、背包剩 8、取回 12、背包回 20、存档重建后物品仍在。
   - 栅栏：`barrier` 组 + 原有物理碰撞；不实现防御 AI，也不把它写成防御工事。

4. **任务 t6 文案与判定 — ✅ 已一致**
   - t6 文案保留「在有屋顶的地方度过一夜」，tip 改为「建好棚屋，入夜后待在屋檐下，直到天亮」。
   - `_track_night()` 在夜里进过 `shelter` 记 `_roof_seen`；天亮必须 `_roof_seen && _in_shelter()`；`_in_shelter()` 距离 ≤3.4。
   - `test_p0`：`quest id after roof night = t7`、`open-air night does not complete t6`。

### P1：区域体验/资源闭环

5. **生物按区块补生**
   - 现在 `_spawn_creatures` 只在出生点 190 m 圈投放一次；远端群落没有本地猎物。
   - 要么按区块流式补生，要么把“猎物”从区域自给口径里删掉。
6. **黏土替代**
   - 雪线/沙漠/旱原没有河岸黏土；陶罐不可能本地做。可给兽骨/木碗等低档容器，或明确“必须带容器”。
7. **芦苇/仙人掌/枯木的用途**
   - 芦苇 `harvest=""`、仙人掌 `harvest=""`、枯木 `harvest=""`；目前只是识别度模型。
   - 芦苇可接编席/盖顶，仙人掌可接储水，枯木可接引火，才算资源闭环。

### P2：内容扩展

8. **洞穴**：只有 `CAVE_PLAN.md`，代码未落地。
9. **遗迹交互**：巨构/遗迹目前是视觉地标，没有可交互的门/碑/沉钟。
10. **旧形状/旧房屋/菌群资产**：`qt_shrub`（旧三瓣苔石造型，已不作为灌木）、`qt_hut_cottage`、`qt_hut_long`、`qt_shed`、`qt_totem`、`qt_mushroom_cluster` 在资产库，但当前世界生成未启用或已换映射；不要把它们算进区域闭环。

---

## 7. 一句话回答

**“当前有 7 个群落；树/草/灌木/蕨/芦苇/仙人掌/枯木/生物/遗迹都有对应建模，13 个专项植被键全部有 GLB 映射，没有缺模型；岩石/矿以两个矿区为主，矿区外只有低概率散石。基础闭环只在出生带（湖畔/草原/密林）成立；P0 后沙漠/旱原有本地固定水源、雪线有可采但很稀的雪下菌、棚屋有保温和屋顶判定、木箱有 12 格真实存储、t6 与判定一致；沙漠/旱原仍缺食物/黏土/木料，雪线长期定居仍不成立，栅栏只做物理阻挡。”**

---

## 8. 证据索引

- 群落/系数：`scripts/play/biome_table.gd`
- 专项植被：`scripts/play/veg_table.gd`
- 树木白名单/草密度/岩组/矿/生物/出生点：`scripts/world_gen.gd`
  - `TREE_BIOME` 约 77 行
  - `GRASS_BIOME` 约 91 行
  - `ROCKS_LOW/HIGH` 约 101 行
  - `QUAD_ALIAS` 约 803 行
  - `_biome_classify_hs` 约 2851 行
  - `_pick_spawn` 约 2913 行
  - `_spawn_creatures` 约 19838 行
  - `_spawn_chunk_resources` 约 19648 行
- 水/食物/容器：`scripts/play/survival.gd`
- P0 水源：`scripts/play/water_source.gd`、`scripts/world_gen.gd` 的 `_build_water_sources()` / `_water_source_zones` / `_filter_source_recs()`
- P0 建筑：`scripts/play/shelter.gd`、`scripts/play/chest.gd`、`scripts/play/building.gd`
- P0 任务：`scripts/play/quest.gd`（t6 与 `_track_night()` / `_in_shelter()`）
- P0 雪线食物：`scripts/play/veg_table.gd` 的 snow 行、`scripts/world_gen.gd` 的雪线蘑菇门禁
- P0 测试/实拍：`_shots/test_p0.log`、`_shots/test_ui_p0.log`、`_shots/test_snow_food.log`、`_shots/shot_p0.log`、`_shots/p0/P0_accept_sheet.png`
- 采集/拾取：`scripts/play/harvestable.gd`、`scripts/play/item_pickup.gd`
- 生物掉落：`scripts/ai/creature.gd`
- P2 模型：`assets/craft/*.glb`、`assets/icons/craft/*.png`
- P2 验证：`_shots/craft_p2/test_ui_p2_final.log`、`test_pickaxe_p2_final.log`、`test_smelt_p2_final.log`、`shot_craft6.log`
