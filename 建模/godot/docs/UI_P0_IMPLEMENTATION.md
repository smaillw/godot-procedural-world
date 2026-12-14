# P0 生存手册 UI 实现记录

> 状态：**P0 UI 壳、物品目录、背包页、图鉴页、角色页已落地并通过无头校验与实拍**。日期：2026-11-23。
> 本阶段只做界面与只读目录；没有改动采集、制作、建造、冶炼的数值规则。
> 规划原文：`docs/UI_MENU_PLAN.md`。

---

## 1. 这一轮做了什么

- 新增全屏《生存手册》菜单：顶部 `背包 / 图鉴 / 角色`，`I / J / P` 切换，`Esc` 关闭。
- 背包页拆成两个真实来源：
  - **工具腰带**：读 `tools.gd` 的 `owned_tools()`，5 格，显示已制作/未制作、当前装备。
  - **背包格**：读 `inventory.counts`，9 列 × 4 行，按负重 `total/capacity` 显示；容器和工具不混入。
- 图鉴页：23 个真实物品 + 6 个建造配方，分类栏 `全部 / 工具 / 材料 / 食物 / 容器 / 建造`，搜索，未获得压暗，右侧详情；P0 默认只读。
- 角色页：SubViewport 复用 `CavemanTexModel` 待机预览；主手、背部行囊、容器三个真实槽位；生存四轴、负重、世界状态、当前任务。
- 新增 `ItemDB` 作为 UI 唯一目录，统一名称、分类、别名、短名、来源、用途；旧 `hud.gd` 的中文名表与旧背包面板不删，保留兼容。
- 输入互斥：打开菜单时收起 HUD/小地图、释放鼠标、停角色物理与未处理输入，世界时间继续；关闭后恢复。`G/B` 关闭菜单后把这次按键留给原制作/建造系统。

---

## 2. 目录口径

### 物品 23 条

| 分类 | 数量 | 条目 |
|---|---:|---|
| 工具 | 5 | `stone_axe` 石斧、`iron_axe` 铁斧、`torch` 火把、`spear` 长矛、`iron_spear` 铁矛 |
| 材料 | 10 | `wood` 木头、`flint` 燧石、`fiber` 植物纤维、`rope` 绳子、`clay` 黏土、`hide` 兽皮、`snow` 雪块、`iron_ore` 铁矿石、`coal` 煤块、`iron_ingot` 铁锭 |
| 食物 | 5 | `berries` 浆果、`mushrooms` 蘑菇、`meat` 生肉、`cooked_meat` 熟肉、`cooked_mushroom` 烤蘑菇 |
| 容器 | 3 | `backpack` 行囊、`waterskin` 兽皮袋、`clay_pot` 陶罐 |

### 建造 6 条

`campfire` 篝火、`shelter` 棚屋、`chest` 木箱、`fence` 栅栏、`workbench` 工作台、`furnace` 石炉。

### 刻意不进的死条目

`pumpkin` / `carrot` / `bread` / `herb` 没有产出、农田、烘焙或草药系统；只从 UI 目录隐藏，不删除底层数值，避免旧存档丢物品。

### 别名归一

`berry → berries`、`mushroom → mushrooms`、`raw_meat / meat_raw → meat`、`meat_cooked → cooked_meat`、`mushroom_cooked → cooked_mushroom`、`snow_block → snow`、`fibre → fiber`。

> 世界产物键的规范值是 `snow`，`snow_block` 只做别名，避免图鉴出现两个雪块。

---

## 3. 代码落点

新增 `/ scripts/ui/`：

- `ui_theme.gd`：暗色暖金主题、字号、圆角、按钮/面板/轨道样式。
- `item_db.gd`：23 条目录与别名。
- `item_icon.gd`：48×48 程序化图标，覆盖工具/材料/食物/容器/建造。
- `ui_widgets.gd`：统一物品格按钮、空槽、成本文本。
- `bag_page.gd`：工具腰带 + 负重背包格 + 右侧详情。
- `catalog_page.gd`：搜索 + 分类 + 23 格 + 6 建造卡 + 只读详情。
- `character_page.gd`：独立世界 SubViewport + 三装备位 + 生存/世界/任务。
- `menu_ui.gd`：全屏壳、导航、页面切换、输入互斥、HUD/鼠标/角色锁定。

修改：

- `scripts/play/tools.gd`：新增 `owned_tools()` 只读快照、`tool_def()` 副本。
- `scripts/play/survival.gd`：新增 `food_info(kind)`，返回归一化饥饿/口渴值。
- `scripts/play/building.gd`：新增 `build_defs()` 只读快照、`exit_build_mode()`；恢复 `placed_count()` 原逻辑。
- `scripts/play/hud.gd`：新增 `close_craft()` / `is_craft_open()` / `close_bag()` / `is_bag_open()`，供菜单收起旧 UI。
- `scenes/world.tscn`：新增 `MenuUI` CanvasLayer（layer 20），`load_steps 25`。

备份：`*.bak-ui-p0-20261123` 在对应文件目录。

---

## 4. 验证

### 无头 UI 冒烟

```powershell
& 'D:\游戏\tools\godot\Godot_v4.7.2-stable_win64_console.exe' --headless --path 'D:\游戏\建模\godot' --script res://tools_scratch/test_ui.gd
```

结果：

- `db=23 cats={tool:5, material:10, food:5, container:3}`
- 三页均可打开、可切换
- `counts=12 total=28 cap=30`；工具 6 件在 `owned_tools`，没有污染 `inventory.counts`
- `I` 打开菜单、`J` 切图鉴、`I` 切回、`Esc` 关闭
- 打开时 HUD 隐藏、玩家物理停止；关闭后 HUD 与玩家物理恢复
- 菜单里按 `B` 先关手册并进入建造模式；菜单外按 `G` 正常打开制作面板
- `ALL PASS`

### 冶炼线回归

```powershell
& 'D:\游戏\tools\godot\Godot_v4.7.2-stable_win64_console.exe' --headless --path 'D:\游戏\建模\godot' --script res://tools_scratch/test_smelt.gd
```

结果：`ALL PASS`，冶炼、铁斧/铁矛、石炉存读档未受影响。

### 实拍

`tools_scratch/shot_ui.gd`，真实 `world.tscn` 背景 + 造好的演示数据（`test_ui.gd` 同样口径）。

```powershell
& 'D:\游戏\tools\godot\Godot_v4.7.2-stable_win64_console.exe' --path 'D:\游戏\建模\godot' --resolution 1600x900 --script res://tools_scratch/shot_ui.gd -- --out=D:/游戏/_shots/ui_p0/ --w=1600 --h=900
```

输出：

- `P0_1_bag_1600x900.png`
- `P0_2_catalog_1600x900.png`
- `P0_3_character_1600x900.png`
- 1280×720 同三页，用于验证缩放不裁切

---

## 5. 已知边界 / 不是 bug 的差异

1. **演示数据是造的**：截图里 `负重 28/30`、12 种物品、3/5 工具、3/3 容器，是为了让三页都有内容；不是玩家初始存档。真实初始是空背包。
2. **季节是实际世界值**：截图显示 `第 12 天 · 夏 · 晴`，而不是线框图的“春”；菜单读的是 `day_night` 真实状态，没有为了截图写死春天。
3. **图标是程序化原型**：48×48 代码绘制，能分辨形状与类别，不是最终手绘。后续换贴图不改变布局。
4. **角色预览是独立世界**：黑色背景是为了让人像边缘干净；没有加地面/背景板。
5. **P0 只读**：图鉴点物品只换详情，不放入背包；`--creative` 开发开关没有实现。
6. **P1 才补镐**：石镐/铁镐、矿石工具门槛、`G` 制作并入菜单、物品动作都未做。P0 不声称“补全了所有缺口”，只补全了 **23 个真实条目的 UI 信息**。

---

## 6. 下一阶段建议

1. P1：新增石镐/铁镐两件真实道具 + 矿石节点工具判定；再让两个镐出现在图鉴和工具腰带。
2. P1：把 `G` 制作面板并入菜单“制作”页，或让两边共用 `ItemDB` 配方。
3. P1：旧 HUD 物品名表逐步改为读 `ItemDB`，避免三份中文名漂移。
4. P2：护甲/衣物槽、木箱存储、铲/刀/弓、农业；每项先有真实系统再接 UI。
