# P2 实现文档：合成清单 · 成品建模 · 采集/制作图标

- 日期：2026-11-23
- 工程：`D:\游戏\建模\godot`
- Godot：4.7.2 stable（`D:\游戏\tools\godot\Godot_v4.7.2-stable_win64_console.exe`）
- 主题：在地形与地面配色已完工的前提下，补齐真实可闭环的合成清单，并为成品制作 3D 模型、透明图标、世界挂载与第一人称/第三人称展示。
- **2026-11-24 后续增量**：玻璃原接入黑曜石镐 + 黑曜石矛，当前合成清单 23 条、物品目录 31 条、工具腰带 9 件；本文的数字是 P2 当日快照，最新口径见 `P1_GLASS_FIELD.md` §3.2。

---

## 1. 范围与边界

本次只做“当前系统能闭环”的内容：

- 合成清单 20 条：全部能在现有 `tools.gd` / `building.gd` / `cooking.gd` 里走到产物，不做空壳配方。
- 新增大行囊 `big_backpack`：`兽皮 4 + 绳 3 + 纤维 2`，前置必须已有行囊，工作台制作，负重上限 30 → 45。
- 18 个成品 GLB：12 件工具/容器/材料 + 6 种建筑。
- 18 张 256×256 透明图标：与 GLB 同名，制作页/图鉴/背包可直接复用。
- 世界接入：六种建筑加载 GLB；斧/矛第一人称挂手；大行囊/行囊/兽皮袋/陶罐第三人称挂件。
- 四页实拍：1600×900 与 1280×720；制作页最后一行溢出已修复。

**明确没做**：护甲、弓、木箱存储、石墙、独立装备槽、把 `G` 制作面板并入制作页。它们缺少战斗/存储/装备系统支撑，加进去就是空壳。

---

## 2. 合成清单（20 条）

数据源：`scripts/ui/craft_db.gd`。不重抄数值：

- 工具从 `tools.all_tool_defs()` 读；
- 建造从 `building.all_build_defs()` 读；
- 烹饪从 `cooking.all_recipes()` 读。

分类：`all / tool / container / material / building / food`。

| 分类 | 数量 | 条目 |
|---|---:|---|
| 工具 | 7 | 石斧、铁斧、石镐、铁镐、火把、长矛、铁矛 |
| 容器 | 4 | 行囊、大行囊、兽皮袋、陶罐 |
| 材料 | 1 | 绳子 |
| 建造 | 6 | 篝火、棚屋、木箱、栅栏、工作台、石炉 |
| 烹饪 | 2 | 熟肉、烤蘑菇 |
| **合计** | **20** | |

排序常量：

- `TOOL_ORDER`：`stone_axe, iron_axe, stone_pickaxe, iron_pickaxe, torch, spear, iron_spear, backpack, big_backpack, waterskin, clay_pot, rope`
- `BUILD_ORDER`：`campfire, shelter, chest, fence, workbench, furnace`
- `COOK_ORDER`：`meat, mushrooms`

### 大行囊

| 项 | 值 |
|---|---|
| id | `big_backpack` |
| 名称 | 大行囊 |
| 成本 | 兽皮 4 + 绳 3 + 纤维 2 |
| 前置 | 必须已拥有 `backpack` |
| 制作点 | 工作台 |
| 容量 | 45（行囊 30，无容器 20） |
| 装备行为 | 不占手、不占装备槽，仍走背部容器槽 |
| 第三人称 | 可见，挂在 `Player/PlayerModel` 下 |

`tools.gd` 的容量链：

```gdscript
const BACKPACK_CAPACITY := 30
const BIG_BACKPACK_CAPACITY := 45
```

`bag_capacity()` 按“大行囊 → 行囊 → 无容器”返回 45 / 30 / 20。`_expand_bag(cap)` 取 `maxi(_bag_target, cap)`，先做行囊再做大行囊不会把 45 降回 30。

---

## 3. 制作页

- `scripts/ui/craft_page.gd`
- 布局：左侧分类栏、中间 3 列配方卡、右侧详情。
- 卡片：196×72；图标 40×40；3 列 × 7 行可容纳 20 条。
- 第一版 `CARD_H=78` 时最后一行“熟肉/烤蘑菇”溢出页面；改为 72 后 1600×900 与 1280×720 均完整显示。
- 卡片图标优先 `CraftDB.model_icon(id)` → `res://assets/icons/craft/<id>.png`；缺图回退 `ItemIcon`。
- 右侧详情显示：名称、分类、描述、配方、入口（`G 制作`/建造模式/篝火）、地点、产出、状态、用法。

菜单接入 `scripts/ui/menu_ui.gd`：

- `PAGE_IDS = ["bag", "catalog", "craft", "character"]`
- 导航 4 × 146，起点 328，总宽 612
- `K` 打开/关闭“制作”页；`Esc` 返回
- `_bind_services` 增加 `cooking` 组；新增 `get_cooking()`
- `_read_cmdline` 支持 `--menu=craft`

---

## 4. 数据层与 UI 接入

| 文件 | 改动 |
|---|---|
| `scripts/ui/item_db.gd` | 26 条物品；`ORDER` 插入 `big_backpack`；分类 工具 7 / 材料 10 / 食物 5 / 容器 4 |
| `scripts/ui/item_icon.gd` | 新增 `backpack_big` 模板与 `_backpack_big()` 绘制 |
| `scripts/ui/character_page.gd` | 背部槽优先“大行囊 / 负重上限 45”，否则行囊 30，否则未制作 |
| `scripts/ui/bag_page.gd` | 工具腰带当前显示 9 件战斗/工具；大行囊不进腰带，分母 9 |
| `scripts/ui/catalog_page.gd` | 顶部注释改“26 个真实物品 + 6 张建造配方卡”；列表按 `ItemDB.ORDER` 自动 26 |
| `scripts/play/hud.gd` | `ZH_ITEMS` 增加 `"big_backpack": "大行囊"` |
| `scripts/ui/menu_ui.gd` | 四页导航、K 键、cooking getter、cmdline `--menu=craft` |
| `scripts/play/tools.gd` | `big_backpack` 定义、容量、前置检查、`all_tool_defs()`、`bag_capacity()` |
| `scripts/play/building.gd` | 六种建筑 GLB、顶点色材质、石炉火光拆分、棚屋碰撞同步 |
| `scripts/play/cooking.gd` | `all_recipes()` 供制作页读取 |

`tools.gd` 的关键行为：

- `add_tool("big_backpack")` → `_expand_bag(45)`
- `craft()` 对大行囊单独提示“负重 45”
- `craft()` 新增 `requires` 前置检查；没有行囊不能直接做大行囊
- `_bag_pending` + `_bag_target` 处理“制作完成前的延迟入包”
- `_owned` 实际是 **Array**，测试里要 `var owned: Array = tools.get("_owned")` 再 `erase`

---

## 5. 模型与图标产线

生成器：`D:\游戏\建模\craft-procedural\scripts\craft_models.py`

- 纯四边形（`quad_lib`）
- 逐面顶点色、平直着色
- Y-up；原点在脚底或握点中心；单位米
- 导出 GLB 后由 Godot 导入；材质在运行时统一 `vertex_color_use_as_albedo=true`、`vertex_color_is_srgb=false`
- 图标：Blender 离屏相机渲染 256×256 RGBA；背景透明
- 预览：带地面/灯光的 Blender 场景，便于检查轮廓

### 18 件成品

| 类别 | id |
|---|---|
| 工具 | `stone_axe`、`iron_axe`、`stone_pickaxe`、`iron_pickaxe`、`torch`、`spear`、`iron_spear` |
| 容器 | `backpack`、`big_backpack`、`waterskin`、`clay_pot` |
| 材料 | `rope` |
| 建造 | `campfire`、`shelter`、`chest`、`fence`、`workbench`、`furnace` |

输出路径：

- GLB：`D:\游戏\建模\godot\assets\craft\craft_*.glb`
- 图标：`D:\游戏\建模\godot\assets\icons\craft\*.png`
- 预览：`D:\游戏\建模\craft-procedural\previews\*.png`

最新几何量（日志可查）：

| 模型 | quads | 字节 |
|---|---:|---:|
| 石斧 | 60 | 10.5 KB |
| 营火 | 162 | 26.4 KB |
| 棚屋 | 318 | 50.8 KB |
| 陶罐 | 78 | 13.3 KB |

### 采集/资源图标边界

采集资源（木头、石头、燧石、纤维、兽皮、铁矿、煤矿、浆果、蘑菇、生肉）是世界里的真实树/矿/草/动物，不需要再做一个独立“采集模型”；它们的物品图标继续用 P0 已验收的 `ItemIcon` 程序绘制。本次 18 张 3D 图标只覆盖“能制作出来的成品”，避免为资源再造一套与场景不一致的模型。

---

## 6. 世界接入

### 六种建筑

`scripts/play/building.gd`：

- `CRAFT_DIR = "res://assets/craft"`
- `BUILD_MODELS`：`campfire → craft_campfire`、`shelter → craft_shelter`、`chest → craft_chest`、`fence → craft_fence`、`workbench → craft_workbench`、`furnace → craft_furnace`
- `_build_shape(root, k, mat)` 先 `_attach_model(root, k, mat)`，成功直接返回；失败回退旧体块
- `_attach_model` 每个实例独立 `StandardMaterial3D`：顶点色、`roughness=0.96`、`metallic=0`、`specular` 关闭、背面剔除
- 石炉模型挂上后，`mat == null` 再 `_build_furnace_effects(root)` 挂 `MouthGlow / Ingot / FireLight`；预览不挂火光
- 棚屋碰撞：柱距 1.45、柱高 1.80、柱截面 0.22、柱心 y=0.90；屋顶碰撞 3.60×0.20×3.40、y=1.86

成本与体量：

| 建筑 | 成本 | 高 / 半径 |
|---|---|---:|
| 篝火 | 木 3 | 0.55 / 1.1 |
| 棚屋 | 木 8 | 2.1 / 1.9 |
| 木箱 | 木 6 | 0.62 / 0.6 |
| 栅栏 | 木 2 | 1.15 / 1.1 |
| 工作台 | 木 6 + 燧石 2 | 0.95 / 0.9 |
| 石炉 | 木 8 + 燧石 6 | 2.55 / 1.2 |

### 工具第一人称

`scripts/play/tools.gd`：

- `TOOL_MODELS` 只接：`stone_axe → craft_stone_axe`、`iron_axe → craft_iron_axe`、`spear → craft_spear`、`iron_spear → craft_iron_spear`
- `_mount_tool_model(root, id)`：GLB 挂 `HandRoot`，`inst.scale = 1/HAND_SCALE` 抵消手部根 0.16 缩放；材质统一顶点色、关闭阴影
- 石镐/铁镐仍走 P1 的 `_build_pickaxe`（7 环弯镐头）；火把仍走 `_build_torch`
- 长矛 1.35 m，第一人称加 `rotation_degrees = Vector3(-38, 0, -22)`：X 轴前压让矛尖落回画面，Z 轴横摆避免“顺着矛身看”仍像竖杆
- `HAND_PATH = "IsoCamera/IsoCam"`；`HAND_POS = (0.30, -0.34, -1.15)`；`HAND_SCALE = 0.16`

### 玩家第三人称挂件

`_refresh_player_gear()` 每 0.5 秒重试；签名为 `big/backpack + waterskin + clay pot`；变化时清旧 `PlayerGear`，在 `Player/PlayerModel` 下重建。

最新挂点：

| 容器 | 位置 | yaw | scale |
|---|---|---:|---:|
| 大行囊 | `(0.0, 0.64, -0.27)` | `PI` | 0.92 |
| 行囊 | `(0.0, 0.72, -0.24)` | `PI` | 0.92 |
| 兽皮袋 | `(0.29, 0.42, -0.12)` | `PI*0.5` | 0.65 |
| 陶罐 | `(-0.29, 0.41, -0.12)` | `-PI*0.5` | 0.65 |

按模型高度取中点，不再“模型底部贴 y=0.96”，避免大件盖住头。

---

## 7. 三轮资产返工记录

| 问题 | 处理 | 结果 |
|---|---|---|
| 石斧头像厚板/锤子 | `wedge_x` 改自定义 `hexa` 楔形；厚背薄刃、前缘上下张开、亮石刃口 | 60 quads；图标可读为石斧，仍偏大 |
| 陶罐像方盒叠块 | 新增 `ngon_frustum()` 10 边锥台；五段收腰、鼓腹、收颈、口沿、深绳纹、双耳 | 78 quads；预览/图标明显是陶罐 |
| 营火图标只有石圈 | 加 `C_SOOT` 灰烬床 + 6 粒余烬；图标额外挂仅渲染、不导出的火焰对象 `build_icon_flame` | GLB 仍无火焰，世界由 `campfire.gd` 运行时点火；图标有橙色火焰，但偏锥形 |
| 棚屋正面全黑/像桌子 | 屋面改中棕、后墙改兽皮、两侧兽皮挡风、前檐横梁、屋面木条；再把木条抬到屋面表层，新增茅草苫片与檐口垂草 | 318 quads；世界轮廓明显是茅草顶棚屋，仍保留低多边形“棚架”感 |
| 长矛图标竖直细杆 | 图标渲染时临时绕 Blender Y 轴转 48°，GLB 不变 | `spear.png` / `iron_spear.png` 斜向可读 |
| 玩家容器挂件盖头 | 改为按模型高度取中点；大行囊 y=0.64、行囊 y=0.72 | 第三人称背面可见，不盖头 |
| 长矛第一人称竖直 | 先只加 X -52°，投影仍是竖杆；再补 Z -22° | 斜握长矛，矛尖入画 |
| 制作页最后一行溢出 | `CARD_H` 78 → 72；图标 40×40；文字上移 | 1600/1280 均完整 |

---

## 8. 验证

### 无头测试

最终日志：

- `D:\游戏\_shots\craft_p2\test_ui_p2_final.log` → **ALL PASS**
  - `page=bag/catalog/craft/character visible=true`
  - `craft entries=20`
  - `counts=12 total=28 cap=45 tools=[...]`
  - `ALL PASS tool_count=9`
- `D:\游戏\_shots\craft_p2\test_pickaxe_p2_final.log` → **ALL PASS**
- `D:\游戏\_shots\craft_p2\test_smelt_p2_final.log` → **ALL PASS**

命令：

```powershell
& $g --headless --path D:\游戏\建模\godot --script res://tools_scratch/test_ui.gd
& $g --headless --path D:\游戏\建模\godot --script res://tools_scratch/test_pickaxe.gd
& $g --headless --path D:\游戏\建模\godot --script res://tools_scratch/test_smelt.gd
```

首次跑新 `class_name` 前必须：

```powershell
& $g --headless --path D:\游戏\建模\godot --editor --quit
```

否则 `CraftDB` 会报未声明。

### 实拍

```powershell
# 四页 1600×900
& $g --path D:\游戏\建模\godot --resolution 1600x900 `
  --script res://tools_scratch/shot_ui.gd `
  -- --out=D:/游戏/_shots/craft_p2/ --prefix=P2 --w=1600 --h=900

# 四页 1280×720
& $g --path D:\游戏\建模\godot --resolution 1280x720 `
  --script res://tools_scratch/shot_ui.gd `
  -- --out=D:/游戏/_shots/craft_p2/ --prefix=P2 --w=1280 --h=720

# 建筑/玩家/第一人称
& $g --path D:\游戏\建模\godot --resolution 1600x900 `
  --script res://tools_scratch/shot_craft.gd -- --out=D:/游戏/_shots/craft_p2/
```

最终 `shot_craft` 日志末尾 `[craft-shot] DONE fail=0`；测试日志均有 `ALL PASS`。

### 验收文件

| 文件 | 内容 |
|---|---|
| `D:\游戏\_shots\craft_p2\P2_ui_sheet_1600.png` | 四页 1600×900 拼图 |
| `D:\游戏\_shots\craft_p2\P2_ui_sheet_1280.png` | 四页 1280×720 拼图 |
| `D:\游戏\_shots\craft_p2\P2_icon_sheet_18.png` | 18 张透明图标 + 中文名 |
| `D:\游戏\_shots\craft_p2\P2_model_sheet_18.png` | 18 件 GLB 预览 |
| `D:\游戏\_shots\craft_p2\P2_buildings_sheet.png` | 六建筑全景/棚屋/石炉白天/石炉点火 |
| `D:\游戏\_shots\craft_p2\P2_gear_sheet.png` | 大行囊/小行囊/第一人称斧/矛/镐 |
| `D:\游戏\_shots\craft_p2\P2_3_craft_1600x900.png` | 制作页终版（20 条全在页内） |

---

## 9. 已知限制与待拍板

1. **大行囊成本未拍板**：`兽皮 4 + 绳 3 + 纤维 2`、容量 45，是否符合中后期节奏，需要用户确认。
2. **石斧刃仍偏大**：图标已能读成石斧，但和真实石斧比例仍有差距。
3. **营火图标火焰偏锥形**：图标有火，但离“跳动的火苗”还有距离；世界里的火由 `campfire.gd` 运行时生成，不是 GLB 自带。
4. **棚屋仍偏“棚架”**：已从全黑板/桌子改成四柱 + 兽皮挡墙 + 茅草苫顶，但低多边形轮廓仍偏轻；若要更像“能住人的屋”，需要加更陡的坡顶或更多围合，且必须同步 `building.gd` 的棚屋碰撞。
5. **P1 未决**：石镐/铁镐成本、铁镐 `mine=1.5`、两种矿是否都只要求石镐、是否新增“做石镐”任务步，仍未拍板。
6. **旧未完成项**：`G` 制作面板是否并入制作页、物品点击装备/食用、斧/矛/火把第一人称单独回归，仍未做。
7. **旧资产未复用**：`house-procedural` 的 `campfire.glb/fence.glb/hut_*` 没有接；P2 选择自己生成 quad 风 GLB，避免风格断裂。

---

## 10. 回滚

| 内容 | 备份 |
|---|---|
| P2 代码/数据/测试 | `.bak-p2-20261123` |
| 模型生成脚本 + GLB + 图标 | `.bak-p2-20261123b` |
| P1 基线 | `.bak-p1-20261123` |
| P0 UI 基线 | `.bak-ui-p0-20261123` |

备份位置：

- `D:\游戏\建模\craft-procedural\scripts\craft_models.py.bak-p2-20261123b`
- `D:\游戏\_backups\godot_bak_20261124\assets_craft.bak-p2-20261123b`
- `D:\游戏\_backups\godot_bak_20261124\assets_icons_craft.bak-p2-20261123b`
- `D:\游戏\_backups\godot_bak_20261124\scripts\`（各 `.gd` 的 `.bak-p2-20261123`）

（2026-11-24 清理：以上工程内备份已移出 `res://`，避免被 Godot 重复导入产生 UID 警告。）
