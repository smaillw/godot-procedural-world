# P1 石镐/铁镐与矿石工具门槛 实现记录

> 状态：**P1 的镐线已落地并通过无头测试、真实世界交互日志与 1600/1280 实拍**。日期：2026-11-23。
> 本轮范围：补两把真实镐、把矿石从“徒手可挖”改成有工具门槛、同步背包/图鉴/角色/制作入口；**没有**把 `G` 制作面板并入菜单，也**没有**做物品点击装备/食用。
> 上一阶段：`docs/UI_P0_IMPLEMENTATION.md`；规划：`docs/UI_MENU_PLAN.md`。

---

## 1. 这一轮做了什么

- `ItemDB` 从 23 条扩到 **25 条**，工具从 5 件扩到 **7 件**：`stone_axe, iron_axe, stone_pickaxe, iron_pickaxe, torch, spear, iron_spear`。
- `tools.gd` 新增两把镐的真实配方、制作后自动装备、铁镐替换手上石镐、数字键 `5` 切最佳镐、`mine_multiplier()`。
- `harvestable.gd` 新增 `tool_gate`：矿石空手/拿斧/拿矛时不能采，提示“需要石镐”；拿石镐/铁镐才能读条。
- `world_gen.gd` 的铁矿、煤矿节点 meta 都写入 `"tool_gate": ["stone_pickaxe", "iron_pickaxe"]`，不是只在测试里手搓。
- 第一人称手持模型新增石镐/铁镐：木柄、弯镐头、两道绑绳；铁镐额外有亮钢窄脊。手部只挂当前相机 `IsoCamera/IsoCam`，第三人称隐藏。
- UI 同步：背包工具腰带 7 格、`已制作 5/7`、图鉴工具 `5/7`、角色主手“伤害 2.5 · 采矿 1.0×”、工具详情“采矿 X.X×”。
- 修复了首轮 P1 实拍暴露的两个 UI bug：
  - `bag_page.gd` 腰带文字写死 `5/5`，改为 `TOOL_ORDER.size()`；
  - `character_page.gd` 主手伤害错误读 `ItemDB`（工具条目没有 `damage`），改为读 `tools.tool_def()`。

---

## 2. 目录与配方口径

### 2.1 物品 25 条

| 分类 | 数量 | 条目 |
|---|---:|---|
| 工具 | 7 | `stone_axe` 石斧、`iron_axe` 铁斧、`stone_pickaxe` 石镐、`iron_pickaxe` 铁镐、`torch` 火把、`spear` 长矛、`iron_spear` 铁矛 |
| 材料 | 10 | `wood` 木头、`flint` 燧石、`fiber` 植物纤维、`rope` 绳子、`clay` 黏土、`hide` 兽皮、`snow` 雪块、`iron_ore` 铁矿石、`coal` 煤块、`iron_ingot` 铁锭 |
| 食物 | 5 | `berries` 浆果、`mushrooms` 蘑菇、`meat` 生肉、`cooked_meat` 熟肉、`cooked_mushroom` 烤蘑菇 |
| 容器 | 3 | `backpack` 行囊、`waterskin` 兽皮袋、`clay_pot` 陶罐 |

两把镐都复用已有 `pick` 图标模板，只换 palette：石镐暖灰、铁镐冷青灰。没有为两把镐新增贴图。

### 2.2 配方与数值

| id | 名称 | 配方 | 工作台 | chop | damage | mine |
|---|---|---|---|---:|---:|---:|---:|
| `stone_pickaxe` | 石镐 | 木 2 + 燧石 2 + 绳子 1 | 是 | 1.0 | 2.5 | 1.0 |
| `iron_pickaxe` | 铁镐 | 木 2 + 铁锭 2 + 绳子 1 | 是 | 1.0 | 3.5 | 1.5 |

- `TOOL_DEFS` 现 **11 条**：7 件工具 + 3 件容器 + 绳子。
- `CYCLE_ORDER` 现 **7 件**：石斧 → 铁斧 → 石镐 → 铁镐 → 火把 → 长矛 → 铁矛。
- 快捷键：`1` 空手、`2` 最佳斧、`3` 最佳矛、`4` 火把、`5` 最佳镐、`T` 循环。
- `_best_pickaxe_id()`：有铁镐返回铁镐，否则石镐；`5` 不会在没做镐时硬塞一把不存在的工具。
- 铁镐制作成功后，若手上正拿石镐，`upgrade_swap` 直接换成铁镐；没有石镐则按普通新工具自动装备。

> 这些成本、`mine=1.5` 和“铁矿/煤矿都强制石镐”目前仍是**闭环候选口径**，用户尚未最终拍板；如果改数值，只动 `TOOL_DEFS` 和矿石 meta 的 `hold_time`，UI 会跟着 TOOL_DEFS 刷新。

---

## 3. 矿石工具门槛

### 3.1 数据来源

`world_gen.gd` 两处矿石生成都写入：

```gdscript
"tool_gate": ["stone_pickaxe", "iron_pickaxe"]
```

`harvestable.gd` 的 `setup()` 同时接受 **String** 和 **Array** 两种写法；空数组或没有 `tool_gate` 表示徒手可采。这样旧存档/旧场景里的浆果、草、纤维不受影响。

### 3.2 判定与提示

`gate_open(actor)` 只读 `tools.equipped`，不会因为背包里“拥有”镐就放行；必须拿在手上。

提示优先级：

1. 已采空 → `（已采空）`
2. 门槛不足 → `需要石镐`
3. 正在读条 → 百分比
4. 背包已满 → `背包已满`
5. 正常 → `开采 铁矿石`

`can_interact`、`get_prompt`、`_on_interact`、`quick_harvest`、`_process` 读条中途、`_finish_hold` 结算前都会检查门槛。读条到一半切空手会立即取消，不产出矿石。

### 3.3 读条时长

矿石 meta 仍写 `hold_time=2.2`，但实际时长改为：

```text
effective_hold_time = hold_time / mine_multiplier()
```

- 空手/斧/矛：`mine_multiplier()=0`，门槛直接拦下，不会走到读条。
- 石镐：`2.2 / 1.0 = 2.2 s`。
- 铁镐：`2.2 / 1.5 ≈ 1.4667 s`。

没有按工具重复写死时长，后续调 `mine` 不会和 UI 脱节。

### 3.4 为什么两种矿都只要求石镐

铁矿、煤矿使用同一门槛 `["stone_pickaxe", "iron_pickaxe"]`。铁镐只加速，不是开采铁矿的硬门槛。这样避免：

```text
铁镐需要铁锭 → 铁锭需要铁矿 → 铁矿需要铁镐
```

的死锁。若以后要增加“某矿必须铁镐”，应同时给出不依赖该矿的铁镐获取路径，否则会重新制造死锁。

---

## 4. 第一人称镐模型

### 4.1 挂载

- `HAND_PATH = "IsoCamera/IsoCam"`：手持模型必须挂当前第一人称相机，不是 `Player/Head/Camera3D`。
- `HAND_POS = Vector3(0.30, -0.34, -1.15)`：0.6 m 级工具在 60° FOV 下约占屏宽 25%–30%，不遮住交互目标。
- `HAND_SCALE = 0.16`：手部根节点整体缩小；所有 `_hand_box` / `_hand_prism` / `_hand_sphere` 内部用 `size / HAND_SCALE`、`pos / HAND_SCALE` 抵消。
- `_hand_root.visible = _is_first_person()`；火把光也单独按第一人称显隐。

### 4.2 几何迭代

最初镐头是“中央方块 + 两根水平横梁 + 两端小方块端头”，实拍读成 **双头锤**。随后改成 7 环连续锥形弯镐头，但又经历两次实拍修正：

1. **第一版弯镐头不可见**：网格按米建，却忘了手部根节点缩了 `0.16`，0.45 m 镐头只剩 7 cm，被木柄挡住。修复：镐头 `scale = Vector3.ONE / HAND_SCALE`，位置归零。
2. **第二版读成蘑菇帽**：中心半高 5.5 cm、端头 6 mm，侧视是一顶盖在柄上的圆顶。修复：中心半高压到 2.0 cm + 端头 0.4 cm，半深压到 1.6 cm + 端头 0.6 cm；端头从中心 y=0.355 下垂到 y=0.300，侧视变成一条细弯镐。

最终尺寸：

- 镐头 7 个截面，石镐长 0.45 m、铁镐 0.50 m；中心 y≈0.355，端头 y=0.300。
- 中心厚约 4.8 cm，端头 8 mm；中心深约 4.4 cm，端头 1.2 cm。
- 柄长 0.64 m，中心 y=0.04，顶端 0.36 m，真正插进镐头；两道绑绳在 y=0.27 / 0.21。
- 石镐：暖灰石质镐头；铁镐：暗蓝灰镐头 + 0.46 m 亮钢窄脊 `PickEdge`。
- 镐头与窄脊都开 `CULL_DISABLED`，避免曲面条带在端头翻面时缺块。
- 手部网格是纯装饰：不碰撞、不烘焙、不投影（`cast_shadow` 关闭）。

---

## 5. UI 同步

| 位置 | P1 变化 |
|---|---|
| 背包页工具腰带 | `TOOL_ORDER` 7 件；文字 `已制作 %d/%d · 手上：%s`，分母不再写死 5 |
| 图鉴页 | 25 条；工具 `5/7`（已获得 5 件）；工具详情在 `def.has("mine")` 时多一行“采矿 X.X×” |
| 角色页主手 | 名称/图标取 `ItemDB`，伤害/采矿取 `tools.tool_def()`；石镐显示“伤害 2.5 · 采矿 1.0×” |
| 制作面板 | 仍由 `TOOL_DEFS` 动态遍历，11 行；石镐/铁镐配方与“（工作台）”可见 |
| HUD | `ZH_ITEMS` 增加“石镐/铁镐”；底部键位提示 `1-5 装备` |
| 任务提示 | t8 提示改为“先在工作台做石镐并按 5 拿在手上挖矿；靠近石炉按 E：2 铁矿 + 1 煤，等 8 秒”；t9 补“铁锭够也可以先做铁镐”。步数仍是 t1–t9，不新增任务步 |

`G` 制作面板仍是独立面板；本轮没有并入菜单第四页，也没有让 `ItemDB` 提供配方。

---

## 6. 验证

### 6.1 镐/门槛无头测试

```powershell
& 'D:\游戏\tools\godot\Godot_v4.7.2-stable_win64_console.exe' --headless --path 'D:\游戏\建模\godot' --script res://tools_scratch/test_pickaxe.gd
```

结果：`[pick-test] ALL PASS`，**51 条 PASS / 0 FAIL**。覆盖：

- 无工作台造镐失败且不扣材料；有工作台后石镐/铁镐配方、材料扣除、自动装备、铁镐升级换装。
- 石镐 `mine=1.0/damage=2.5`、铁镐 `mine=1.5/damage=3.5`；镐不是斧。
- `TOOL_DEFS` 11 条、`CYCLE_ORDER` 7 件、`5` 切最佳镐。
- 矿石空手/拿斧时 gate 关闭，提示“需要石镐”，`quick_harvest` 返回 false 且不启动读条。
- 石镐 2.2 s 结算铁矿；铁镐 1.4667 s；1.6 s 时石镐未完成，切铁镐后 0.1 s 完成。
- 读条中途切空手立即取消且不产出。
- 浆果无门槛空手可采；`tool_gate` 写成 String 也认。

日志：`D:\游戏\_shots\ui_p1\test_pickaxe.log`。

### 6.2 UI 无头回归

```powershell
& 'D:\游戏\tools\godot\Godot_v4.7.2-stable_win64_console.exe' --headless --path 'D:\游戏\建模\godot' --script res://tools_scratch/test_ui.gd
```

结果：`ALL PASS tool_count=8`。关键读数：

- `db=25 cats={ "tool": 7, "material": 10, "food": 5, "container": 3 }`
- `counts=12 total=28 cap=30 tools=["stone_axe","stone_pickaxe","iron_pickaxe","torch","spear","backpack","waterskin","clay_pot"]`
- 新增两条 UI 回归断言：腰带文字以 `已制作 5/7` 开头；角色主手（石镐）显示 `伤害 2.5` 且含 `采矿 1.0×`。这两条在修复前会失败。
- `I/J/P/Esc/G/B` 输入互斥与快捷键交接仍 PASS。

日志：`D:\游戏\_shots\ui_p1\test_ui_p1.log`。

### 6.3 冶炼线回归

```powershell
& 'D:\游戏\tools\godot\Godot_v4.7.2-stable_win64_console.exe' --headless --path 'D:\游戏\建模\godot' --script res://tools_scratch/test_smelt.gd
```

结果：`[test] ALL PASS`，**33 条 PASS / 0 FAIL**。石炉生成/交互/烧炼/取锭/存读档、铁斧、铁矛均未受 P1 影响。

日志：`D:\游戏\_shots\ui_p0\test_smelt_p1.log`。

### 6.4 真实世界矿脉验证

`tools_scratch/shot_pickaxe.gd` 加载完整 `world.tscn`，实际跑到铁矿区（不是手搓假节点）。最新日志：

```text
[pick-shot] ore=@Node3D@3345 gate=["stone_pickaxe", "iron_pickaxe"] prompt=需要石镐
[pick-shot] first-person mode=1 equipped= prompt=需要石镐
[pick-shot] hand_root=<null> attach=<null> isocam=IsoCam target_prompt=需要石镐 hud_tip=需要石镐
[pick-shot] first-person mode=1 equipped=stone_pickaxe prompt=开采 铁矿石
[pick-shot] hand_root=ToolHand attach=IsoCam isocam=IsoCam target_prompt=开采 铁矿石 hud_tip=开采 铁矿石
[pick-shot] DONE fail=0
```

说明：

- `gate` 是真实节点 meta，不是测试脚本临时写的；
- 空手与石镐的 prompt/HUD tip 都一致；
- 手部根节点确实挂在 `IsoCam` 上；
- `fail=0`，没有脚本异常。

日志：`D:\游戏\_shots\ui_p1\shot_pickaxe.log`。

### 6.5 实拍

1600×900：

| 文件 | 内容 | 状态 |
|---|---|---|
| `P1_1_bag_1600x900.png` | 背包分类 `全部 17`、工具腰带 `已制作 5/7 · 手上：石镐` | 已复查，文字修复后 |
| `P1_2_catalog_1600x900.png` | 图鉴 25 条、工具 5/7、建造 6 卡 | 已复查 |
| `P1_3_character_1600x900.png` | 角色主手石镐、`伤害 2.5 · 采矿 1.0×` | 已复查，数值修复后 |
| `P1_4_craft_panel_1600x900.png` | 制作面板 11 行，石镐/铁镐配方可见 | 已复查 |
| `P1_5_stone_pickaxe_ore_1600x900.png` | 第一人称石镐 + 铁矿 + `开采 铁矿石` | 已复查，细弯镐头 |
| `P1_6_no_pickaxe_ore_1600x900.png` | 第一人称空手 + 铁矿 + `需要石镐` | 已复查 |
| `P1_7_iron_pickaxe_ore_1600x900.png` | 第一人称铁镐 + 铁矿 + `开采 铁矿石` | 已复查，铁镐暗蓝灰 + 亮脊 |
| `P1_8_pickaxe_pair_1600x900.png` | 深色背板双镐展台 | 已复查，不再读成双头锤 |

1280×720：

- `P1_1_bag_1280x720.png`
- `P1_2_catalog_1280x720.png`
- `P1_3_character_1280x720.png`

三页均未裁切，腰带文字与主手数值正常。

---

## 7. 已知边界 / 待拍板

1. **配方和数值待拍板**：石镐/铁镐成本、铁镐 `mine=1.5`、铁矿/煤矿都强制石镐、是否新增“做石镐”任务步，用户都尚未最终确认；当前按闭环候选写入。
2. **图鉴截图是演示数据**：`全部 20/25`、`工具 5/7`、`负重 28/30` 是截图种子；不是玩家初始存档。
3. **角色页任务仍是 t7**：截图脚本沿用 P0 的 `_step=6`（t7 建造石炉），所以角色页显示“建造一座石炉”，这和“已经拿石镐”不矛盾，但也不是 P1 的 t8 任务状态；实际游戏会按任务事件推进。
4. **`G` 制作面板仍是独立面板**：没有并入菜单第四页，也没有物品点击装备/食用；这些属于 P1 后续，不在本轮。
5. **镐图标是程序化原型**：与斧图标共用 `pick/axe` 模板语义，只靠轮廓和 palette 区分；换手绘贴图不需要改布局。
6. **手部模型只做第一人称装饰**：不参与碰撞、攻击判定或世界掉落；实际采矿判定走 `tools.equipped`。
7. **无头测试有引擎级泄漏警告**：`test_ui` 在 headless/dummy renderer 下会打印 RID/ObjectDB 泄漏，退出码仍为 0、断言全 PASS；这是世界加载路径既有现象，不是 P1 新增玩法结果。
8. **未回归斧/矛/火把的第一人称实拍**：`HAND_PATH` 改到 `IsoCamera/IsoCam` 后，本轮只实拍了镐；斧/矛/火把的第三人称显隐与第一人称位置应按同一路径工作，但还没有单独截图。

---

## 8. 回滚与下一步

### 回滚

P1 前的基线备份（后缀 `.bak-p1-20261123`）：

- `scripts/play/tools.gd`
- `scripts/play/hud.gd`
- `scripts/play/harvestable.gd`
- `scripts/play/quest.gd`
- `scripts/world_gen.gd`
- `scripts/ui/item_db.gd`
- `scripts/ui/bag_page.gd`
- `scripts/ui/character_page.gd`
- `scripts/ui/menu_ui.gd`

回滚只覆盖这 9 个文件；P1 新增的 `test_pickaxe.gd`、`shot_pickaxe.gd` 和截图目录可保留。

### 下一步建议

1. 让用户对配方/数值拍板；如果改 `mine`，只改 `TOOL_DEFS`，读条与 UI 会自动跟随。
2. 把 `G` 制作面板并入菜单“制作”页，配方统一由 `ItemDB`/`TOOL_DEFS` 提供，避免两套列表漂移。
3. 补斧/矛/火把的第一人称实拍回归；确认 `HAND_PATH` 改动对全部手持物一致。
4. 若要让煤矿/铁矿有层级差异，先设计“不依赖该矿的铁镐获取路径”，再考虑“某矿必须铁镐”，避免死锁。
