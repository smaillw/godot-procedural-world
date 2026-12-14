# P3 · UI / 图标 / 工具建模 / 使用链路 改造实录（2026-11-24）

工程 `D:\游戏\建模\godot`，Godot 4.7.2。四项任务全部落地，三项回归 ALL PASS。
**未改**：玩法数值、资源键、存档结构、键位；未加任何空系统。

---

## 1. 改了什么

### 1.1 UI（四页 + HUD）

| 文件 | 改动 |
|---|---|
| `ui_theme.gd` | 新增四态色（HOVER / PRESS / DISABLED）、间距刻度 SP_XS..SP_XL、语义色 OWNED / UNMADE；新增 `apply_states()` 与 `empty_hint()` 两个唯一入口 |
| `ui_widgets.gd` | 重写。`icon_node()` / `set_icon()` 统一图标；`item_slot()` 支持 owned / equipped / unmade / locked 四态 + "手上/有"胶囊 + 右下角快捷键 |
| `craft_page.gd` | 卡 72→76 高、图标 40→48；每卡加三态角标；**补 ScrollContainer**（23 条 8 行原来被裁在面板外）；空态提示；rail 走 apply_states |
| `bag_page.gd` | 腰带顺序改读 `tools.CYCLE_ORDER`；三态；rail 统一；详情图标走统一产线 |
| `catalog_page.gd` / `character_page.gd` | 所有 ItemIcon 直用处改走 `UIWidgets`，四态统一 |
| `hud.gd` | 左下新增九格工具腰带（38px 格 / 4 间距 / 52 条高），当前件金边；每帧签名比对刷新，不重建节点 |

滚动区高度取行距 84 的整数倍（6 行 = 504），1600 与 1280 都是干净的 6 整行，末行不切半张卡。

### 1.2 图标：两套并一套

原缺口不是"工具图标两套"，而是**工具/容器/建造 18 件有 3D 图标，材料/食物 17 件只有 48px 程序绘制**，同一排里两种脸。

- 新建 `item_icons.py`：17 个材料/食物建模，import `craft_models` 复用同一色板、同一 `icon_render`（正交相机 yaw34 / 双 SUN 灯）。
- 新建 `icon_finish.py`：统一留白（长边 86%）+ 2px 深色描边，输出 128 / 48 / 32 三档对照图。
- `ItemDB.icon_path(id)` 成为 Godot 侧唯一图标入口；`item_icon.gd` 降级为缺失兜底。
- 最终 **37 件全部同产线**。两轮 32px 目视检查后修了三处：矛柄 0.017→0.021 且矛尖加大（原来细如发丝）、营火主焰 0.53→0.82m（原来 32px 只剩一圈石头）、图标 pitch 改按件查表。

### 1.3 工具建模

| 件 | 改动 |
|---|---|
| 石斧 | 刃 0.20m 高 × 0.16m 外伸 → **0.125 × 0.13**，刃背压块同步收窄（柄 0.66m 不变） |
| 火把 | 火焰从两只对称圆锥 → 六棱宽底 + 偏心上段 + 侧焰，与图标火焰同语言；**火焰单独导出为 `TorchFlame` 节点** |
| 棚屋 | 补两侧全深兽皮围挡（1.06 / 1.10m）+ 上下压条 + 门口短挡片 + 抬高木地板，从"棚架"变成有围合的棚屋 |
| 镐 / 火把手持 | GLB 本来就在 `assets/craft`，缺的是**第一人称没接**。`TOOL_MODELS` 扩到 9 件全 GLB，`_refresh_gear` 改为"先试 GLB，失败才兜底" |
| 新增 | `craft_obsidian_pickaxe.glb` / `craft_obsidian_spear.glb` |
| 握点 | 新增 `HAND_MOUNT` 表，矛 / 镐 / 火把各有姿态，其余零姿态由手部根统一给斜握；兜底件套同一张表 |

`HAND_POS` / `HAND_SCALE` / 碰撞与尺寸口径未动。

### 1.4 使用链路

- **制作即上手**：所有可手持件做完直接装备（原来只在"空手"或"同类升级"时才换），播报改为「制作了X · 已上手」。
- **T 顺序**：`CYCLE_ORDER` 重排为 斧 → 镐 → 矛 → 火把，HUD 腰带与背包页读同一份。
- **切换不断动作**：`_swing_until` 记录剩余挥动时间，重建手部后补续。
- **不重复播报**：`_emit_notice` 加 0.9s 同文去重。
- **命中反馈**：`_hit_feedback` 给被击节点 0.06 + 0.10s 缩放脉冲（meta 防叠加，Tween 绑在被击节点上，树倒即失效）；砍倒播报「树倒了 · 木 +N」。
- **容器挂点**：行囊 y 0.72→0.50、大行囊 y 0.64→0.33 / scale 0.92→0.88（按贴图版原始人肩线 1.02、头底 1.08 倒推）。

---

## 2. 验收结果

### 2.1 回归（exit=0）

```
test_ui      ALL PASS  tool_count=9   （db=31 / craft entries=23 / 腰带「已制作 5/9」/ 伤害 2.5 / 采矿 1.0×）
test_pickaxe ALL PASS
test_smelt   ALL PASS
```

工程 `--headless --editor --quit` 零错误，37 个 PNG 全部生成 `.import`。

### 2.2 使用链路实测（`tools_scratch/test_flow.gd`，两套工程各跑一次）

| 指标 | 改前 | 改后 |
|---|---|---|
| 空手做石斧后手上就是它 | 是 | 是（持平，改造前就有） |
| **手持火把时做石斧后手上就是它** | 否，仍是火把 | **是** |
| 上条额外需要的 T 次数 | 2 | **0** |
| T：石斧 → 石镐 | 2 | 2 |
| T：石镐 → 火把 | 3 | 6（改走 4 键，1 次） |
| T：石斧 → 长矛 | 6 | 5 |
| 手持模型（石镐 / 火把 / 黑曜石镐） | 代码拼装 | **GLB** |
| 切换打断挥动 | 打断 | **补续** |
| 同一句话连发 5 次的实际播报 | 5 次 | **1 次** |

**「做出石斧 → 砍下第一棵树」**：空手起步 4 次按键（两套相同）；手上拿着火把时 **7 → 4 次按键**，约 2.4s → 1.4s（秒数按 0.35s/次操作节拍估算）。
**「任一工具切换 ≤1 次按键」**：由数字键保证 —— 2 斧 / 3 矛 / 4 火把 / 5 镐，键位未改。T 是兜底循环，火把归到末组后 T 距离变长，属有意取舍。

### 2.3 截图

`D:\游戏\_shots\ui_p3\` 下四套，每套机位、光照、存档状态完全一致：

- `before_1600/` `before_1280/` 各 16 张
- `after_1600/` `after_1280/` 各 24 张（九件工具第一人称静态 + 挥动帧）
- `compare_1600/` `compare_1280/` 各 6 张并排对照
- `sheet_icon_vs_tool.png`（9 件工具：128 图标 / 32 图标 / 第一人称实拍裁切）
- `sheet_icon_vs_item.png`（28 件其余：图标两档 + GLB 路径）
- `icons_128.png` / `icons_48.png` / `icons_32_check.png`
- `flow_before_after.png`（步骤图 + 实测数字表）

1600 与 1280 两套均无裁切：制作页 6 整行 + 滚动提示，腰带与中央胶囊在 1280 宽下不重叠。

**注意**：`after_*` 两套是**第一轮**视觉。用户看后判定"AI 味重、太普通"，遂有第二轮视觉升级，
现行视觉以下面 §5 与 `_shots\ui_v2*` 为准；`after_*` 保留作第二轮的对照基线。

### 2.4 before 基线的取证口径（重要）

工程**无 git**。before 工程 `D:\游戏\建模\_ui_before` 由以下方式重建，不是真实历史快照的完整还原：

- 同日改造前快照（`_backups\godot_obsidian_spear_final_20261124\`，18:25–18:36）：`tools.gd` / `bag_page.gd` / `item_db.gd` —— **精确**
- 同日早间快照（`.bak-zone-20261124\`，11:07）：`hud.gd` —— 近似
- 11-23 快照：`catalog_page.gd` / `character_page.gd` —— 近似
- `craft_page.gd`：按已知旧参数反向补丁（卡 72 / 图标 40 / 无滚动 / 无角标）—— 重建
- `ui_widgets.gd`：图标解析改回"有 3D 图走 3D，否则 ItemIcon"的旧逻辑 —— 重建
- 旧 18 图标与旧 18 GLB 从 `_backups\godot_bak_20261124\*.bak-p2-20261123b\` 覆盖，新增 `assets/items/` 移除

对比结论中涉及工具链路、手持模型、播报、挥动的数字，全部来自**精确快照**，可信；涉及图鉴页/角色页的视觉差异属近似基线，仅供参考。

---

## 3. 复现命令

```powershell
# 图标与模型（顺序执行）
& 'C:\Program Files\Blender Foundation\Blender 4.5\blender.exe' --background --factory-startup `
  --python 'D:\游戏\建模\craft-procedural\scripts\craft_models.py' -- --icons
& 'C:\Program Files\Blender Foundation\Blender 4.5\blender.exe' --background --factory-startup `
  --python 'D:\游戏\建模\craft-procedural\scripts\item_icons.py' -- --glb
python 'D:\游戏\建模\craft-procedural\scripts\icon_finish.py'

# 回归
$g='D:\游戏\tools\godot\Godot_v4.7.2-stable_win64_console.exe'
foreach ($t in 'test_ui','test_pickaxe','test_smelt','test_flow') {
  & $g --headless --path 'D:\游戏\建模\godot' --script "res://tools_scratch/$t.gd"
}

# 截图（out 末尾必须带反斜杠）
& $g --path 'D:\游戏\建模\godot' --resolution 1600x900 `
  --script res://tools_scratch/shot_ui_p3.gd -- --out='D:\游戏\_shots\ui_p3\after_1600\' --w=1600 --h=900

# 对照图
python 'D:\游戏\建模\craft-procedural\scripts\icon_model_sheet.py'
python 'D:\游戏\建模\craft-procedural\scripts\compare_shots.py'
python 'D:\游戏\建模\craft-procedural\scripts\flow_diagram.py'
```

---

## 4. 已知取舍与遗留

1. **T 到火把变远**（3→6）：为把火把归入末组。数字键 4 一键直达，实际成本更低。若后续觉得别扭，可把 `CYCLE_ORDER` 改成与数字键同序（斧2 矛3 火把4 镐5），但会打散"按用途分组"。
2. **腰带格内快捷键序非单调**（2,2,5,5,5,3,3,3,4）：分组顺序与键位编号本来就不一致，键位不改的前提下无法两全。
3. **黑曜石镐/矛的第一人称**已接 GLB，但挥动动作沿用镐/矛的通用动作，未做专属动作。
4. `item-procedural/scripts/game_item.py` 是另一套材质风格的旧物品生成器，**已否决混用**（会生出第三套图标风格）。

---

## 5. 第二轮：视觉高级化「田野手记」（同日）

### 5.1 为什么改

用户看第一轮 `cmp_page_craft.png` 后的判断是"AI 味重而且太普通"。拆开看，味来自五处：
冷蓝灰底、四边包框圆角矩形、每样东西一张同构卡片、右下角状态胶囊、满屏解释性小字
（"清单不写入背包；材料够不够由原系统判"、"选中物品只看信息；P0 不提供刷物品"），
再加上 11/13/15 三档字号挤在一起没有层级。这些是通用后台仪表盘的做法，不是生存手册的做法。

### 5.2 改了什么（纯视觉，玩法零改动）

| 文件 | 改动 |
|---|---|
| `ui_theme.gd` | 整体重写：暖炭黑纸面 + 骨白字 + 黄铜；`flat()` radius 一律按 0；新增 `edged()` / `tracked()` / `add_grain()` / `inner_shade()` / `style_scroll()`；四态重写；字号拉到七档 |
| `menu_ui.gd` | 纸纹 + 顶边 2px 黄铜线；标题 32px；页签改纯文字 + 黄铜下划线；关闭按钮改一行小字"ESC 合上"；副标题砍成"第 N 天 · 季 · 世界不暂停" |
| `craft_page.gd` | 整体重写：三列卡片网格 → 单列索引（行高 44）+ 右侧编辑式版面；材料改大数字块；删全部解释小字 |
| `ui_widgets.gd` | `item_slot` 去黑纱去"未制作"文字，改图标/名字压暗；删 `_badge()` 胶囊，换 `_dot()` 4px 方点；数量 `x2` → `2` |
| `bag_page.gd` | 去框改竖线分栏；段标题 tracked；删两句开发向说明；详情改 112px 图标 + `FS_H2` 名 + 底部黄铜短线 |
| `catalog_page.gd` | 去框 + 两条竖线；**修真实排版 bug**（31 件排 4 行但网格只给 3 行高，末行压在建造区上）；格子去描边；详情改编辑式版面；删三条左栏注释与"默认只读"说明 |
| `character_page.gd` | 三栏去框；装备卡改无框条目 + 左侧黄铜短线（只在装着东西时出现）；删四句开发向注释；3D 预览底色从冷黑改到贴齐纸面 |
| `hud.gd` | 腰带格永远透明，当前件靠图标下方 32×2 黄铜短线；快捷键移到图标正下方；全套配色改暖；面板零圆角只留顶边 1px 黄铜线；提示条零圆角只留左边 2px 语义色线 |

### 5.3 过程中修掉的三个真问题

1. **图鉴末行压建造区**：网格固定高 270 只够 3 行，而"全部"有 31 件 = 4 行。改网格 `y 166 / h 354`，建造区下移到 `536 / 560`，小卡 76→62。
2. **空格子永远是纯黑**：空格子是 `disabled` 的，走 disabled 样式而不是 normal，所以调 `SLOT_EMPTY` 一直没生效。在 `apply_states` 里为 `slot + empty` 单独覆盖 disabled 样式后才真正生效。
3. **滚动条出戏**：Godot 默认浅灰粗条不属于这套语言，`style_scroll()` 改 3px 无槽暗铜。

### 5.4 验收

- 编译零 SCRIPT ERROR / Parse Error。
- `test_ui` / `test_pickaxe` / `test_smelt` 三项 exit=0，ALL PASS（`tool_count=9`）。
- 1600×900 与 1280×720 两套各 24 张，`DONE fail=0`，逐张目视无裁切、无重叠。
- 玩法数值 / 资源键 / 存档 / 键位**一个字没动**。

### 5.5 产物

- `_shots\ui_v2\`（1600×900，24 张） / `_shots\ui_v2_1280\`（1280×720，24 张）
- `_shots\ui_v2_compare\1600\` 与 `\1280\` 各 5 张并排对照（左＝第一轮，右＝田野手记）
- 对照图脚本：`建模\craft-procedural\scripts\compare_visual_v2.py`
- 现行视觉规范：`UI_P3_VISUAL_SPEC.md`（已整体更新到第二轮口径）

### 5.6 遗留

- 方向由助手自主拍板，用户尚未表态。若要换方向，改动集中在 `ui_theme.gd`（色板/形状）与 `craft_page.gd`（版面）两处，其余页是跟随改动。
- 背包页空格子现在只比纸面亮一档，弱光屏上几乎看不出格位；容量数字在副标题里仍然准确。

## 6. 第三轮 HUD：六块贴纸并成一条底栏（2026-11-25）

### 6.1 为什么改

用户贴了第二轮 HUD 的截图，只说了四个字：「优化这个界面，太丑」。丑的根因不是配色，是**结构**：左上三列标签、右上天气卡、左下九格工具带、左下负重、中下四维状态、左下键位——六块尺寸各异的近黑方块，视线要在屏幕底部来回跳三次，键位还压在工具带下面。

用户随后点名：「工具栏不能和血条什么的合并像我的世界那样吗」。《我的世界》快捷栏好读的原因：一条横条，左边血量、右边饥饿、中间九格，全在同一条水平线上。照此把 HUD 收成「底部一条栏 + 两个角」。

### 6.2 改了什么

| 文件 | 改动 |
| --- | --- |
| `hud.gd` | 新增 `_build_bottombar()`：`740×92` 一块 `BottomBar`（底边距屏 16），左＝四条状态（`_build_stats_into`）、中＝九格（`_build_belt_into`）、右＝负重（`_build_load_into`）。删掉独立的 `Stats` / `ToolBlock` 两块板与「浆果 2 · 黏土 2 · …」摘要行。 |
| `hud.gd` | 左上改成两行：20px 手持件 + 一行 `地域 · 视角`（原三行 12/20/11 挤在一起，两行 11px 贴太近）。`TL_H 66→58`、`TL_W_MIN 150→132`。 |
| `hud.gd` | 右上卡片从 `-196` 改为 `-18` 贴右边缘，小地图降到它正下方（`MAP_TOP 96→108`），右上角成一列而不是留一块空角。 |
| `hud.gd` | 九格 `42→44`、图标 `38`，每格恢复 1px 亮框（透明格在一条黑带上分不清边界）；键位数字每组只写一次并用细线括住（`2/5/3/4`），当前件黄铜框。 |
| `hud.gd` | 状态条 `132→86`、去掉 25/50/75% 刻度线（刻度画在填充上会把平条切成四段）、去掉四枚像素图标（和左栏两字标签重复）。 |
| `minimap.gd` | `MAP_D 168→152`；配色改绿（原来按「离水面米数/16m」取色，出生点常年落在最高一档，整张图一块平色），改成按本屏 `hmin~hmax` 归一化；圆边锯齿用「格心 + 0.707 格」裁切 + 4.5px 底色环抹平；加十字准线。 |
| `hud.gd` | 键位行：底栏居中后右侧只剩 `(屏宽-740)/2`，贴底会压住负重段——放不下就抬到底栏上方；`_ready` 里 `_layout_hint.call_deferred()` 等中文字体回退生效后按真实宽度重排。 |

### 6.3 验收

- `test_ui` / `test_pickaxe` / `test_smelt` 三项 ALL PASS（HUD 只是重排节点，断言未动）。
- 1600×900 与 1280×720 各 24 张重拍，`DONE fail=0`；`_bar_probe.gd` 打印 `BottomBar` 与 `Hint` 矩形，收起/展开两态 `overlap=false`、`hint in view=true`。
- 玩法数值 / 资源键 / 存档 / 键位一个字没动。

### 6.4 产物

- `_shots\ui_v2\`（1600，24 张）/ `_shots\ui_v2_1280\`（1280，24 张）
- `_shots\ui_v2_compare\hud_bar_before_after.png`（改前/改后上下对照）
- `tools_scratch\_bar_probe.gd`（版式探针：底栏与键位行的矩形和相交判定）

## 7. 第四轮 HUD：实心底板 + 形状状态 + 128 实心地图（2026-11-25）

### 7.1 为什么改

第三轮那条 `740×92` 底栏仍然是半透黑压在草地上：树干剪影会从栏内穿过去，四条状态是四根细横条，读不出"掉了一格"。用户先贴了一份《饥荒风实体形状填充状态栏 + 紧凑极简 HUD》的设计文档要评审，评审完说"ok"，然后拿 mock 迭代了三版（A/B/C 半透方案 → D 细化 → E 实心底板）。A/B 当场判死：A 按原文口径 7% 淡灰格底 + 1px 30% 框，九格在亮草地上基本消失；B 每格自带 22% 黑底，读成九块瓷砖。C 九格共用一条细条成立，但**用户明确否掉透明**（原话「别用透明，」），最终定为 E：状态 + 九格 + 负重收进一块 `760×74` 实心底板。

### 7.2 改了什么

| 文件 | 改动 |
| --- | --- |
| `hud.gd` | 常量段整体改写：`BAR_W 760 / BAR_H 74 / BAR_DY -22 / COL_STAT 18 / COL_BELT 212 / COL_LOAD 642 / DIV_X 630 / BELT_SLOT 44 / SLOT_Y 10 / STAT_ICON 36 / NUM_Y 56` + 新色板 `C_BAR_BG / C_BAR_EDGE / C_CELL_BG / C_CELL_ON / C_CELL_RULE / C_CELL_FRAME`。 |
| `hud.gd` | 新增内嵌类 `BarPlate`（自绘底板 + 2px 描边 + 8 条格间缝 + 负重竖隔）与 `ShapeIcon`（贴掩膜）——底板不再用 `StyleBox`，因为它要按格位画缝。 |
| `hud.gd` | 状态改四形状（`STAT_SHAPES`：心 `bands 4`、胃/水滴/温度计按液面），`_stat_tex` 运行时读掩膜、按 bbox 求 `y0/y1`，`STAT_SHADER` 沿 `uv.y` 分界填 `c_fill`；`_apply_stat` 只写 `level` + 掉血 flash。删掉状态 alpha 呼吸与 `_update_accent`。 |
| `hud.gd` | 九格：格自带 `_cell_sb(false)` 底、选中格换 `Frame` 2px 白框（原先误用填充矩形当描边，4 边厚度不一致）、键位数字锚组首格正下方、`_belt_sig = "<init>"` 保证首刷。 |
| `hud.gd` | 负重压成单行 `背包 0/20`（11px，去轨道），`_on_changed` 只更新该文本。 |
| `hud.gd` | 左上撤掉面板改两行描边字（`TL_H 58→40`，描边 3px/0.92）；右上卡 `dx -18→-156` 给小地图让位；浮层栈整体下压（`DY_COOK -140 / DY_WARN -172 / DY_NOTICE -206 / DY_PROMPT -252`）。 |
| `hud.gd`/`minimap.gd` | 新增 `_tick_dim`：按 `DayNight.t` 把整层乘 `1.0→0.60`（只乘 RGB，alpha 恒 1）。实心底板在夜景里本来比世界更亮，必须压。 |
| `minimap.gd` | `MAP_D 128`；`CELLS 26` 网格改成极坐标 `RINGS 12 × SECTORS 48` 采样 —— 方格铺圆盘只能靠"少画几格"逼近，128 下必留 3–5px 咬边；极坐标每环边界本来就是弧。最内环用三角扇（四边形内边落到负半径会自交，`triangulation failed`）。 |
| `minimap.gd` | 色板改 `C_BG/C_RING/C_WATER/C_SHALLOW/C_LAND_LO/C_LAND_HI/C_STEEP`；删光晕、N 字、四向刻度、十字准线、半程环；收口从 3.75px 底色弧改成 2.4px 底色 + 1px 细环。 |
| 新增资源 | `assets/icons/stat/{heart,stomach,water,thermo}.png`（144×144 掩膜，R=内部 / G=1px 环 / A=255，4 倍超采样 + MaxFilter(41) 求环后 LANCZOS 缩回）。 |

### 7.3 过程中修掉的真问题

- **填充按图形 bbox 归一**：按整张画布归一时，82% 的心显示成满格、34% 的胃显示成半满。
- **shader 把 `COLOR.a` 硬写 1.0**：整个 36×36 方块被涂成填充色；改 `clamp(m_in + m_ln, 0, 1)`。
- **空腔与底板同色**：液面边界读不出来，提到 `(0.215,0.185,0.180)` 一档浅褐。
- **给地图控件挂 canvas_item 圆形裁切 shader** → 整张图变成虚线方格方块，原因未查明，已整体回退；不要再走这条路。
- **极坐标最内环四边形自交** → 每帧 48 条 `Invalid polygon data, triangulation failed`，改三角扇。
- `_top_left` 声明是 `Panel` 而赋值 `Control` → 运行时类型报错，改 `var _top_left: Control`。

### 7.4 验收

- `test_ui` ALL PASS `tool_count=9`、`test_pickaxe` ALL PASS、`test_smelt` ALL PASS、`test_flow` `DONE`（失败项 0）。
- 1600×900 与 1280×720 各 24 张重拍，`DONE fail=0`。
- 底栏像素与 mock 逐点一致（`(430,820)=(25,22,19)`、`(455,830)=(199,74,69)`）；1280 下底板实测 704px 宽，与 `mock_e_1280_day.png` 同宽同版式。
- 玩法数值 / 资源键 / 存档 / 键位一个字没动。

### 7.5 产物

- `_shots\ui_v3\`（1600，24 张）/ `_shots\ui_v3_1280\`（1280，24 张）
- `_shots\mock_vs_real_bar.png`（mock 与实机底栏 2x 上下对照）
- `_shots\mock_hud\` 全套 A–E 版 mock；`_shots\mock\masks\` 四张掩膜源
- `tools_scratch\_hud_check.gd`（全屏目检，`--t/--out/--w/--h`）、`_map_probe.gd`（地图高度缓存探针）
- 改前基线 `_shots\_pre_e\hud.gd.bak` / `minimap.gd.bak`

## 8. 第五轮：物品建模、图标提亮、状态 v2、手册可点（2026-11-25）

### 8.1 四条要求

用户一口气提了四条：① 改物品**建模**本身（原话「长矛形状不对，斧子朝向不对等等」——不是图标）；② 制作/角色页构图重排，并且**能点开**而不是必须按键；③ 底栏状态图案；④ 全部物品图标提亮。

### 8.2 建模（`craft-procedural/scripts`）

| 件 | 原来的病 | 现在 |
| --- | --- | --- |
| 斧 | 一块等厚方板 + 小方块，剪影对称，读成锤子；刃朝哪边看不出来 | 斧眼包柄 + 刃从 6 cm 收到 4 mm（`blade()` 外张刃片）+ 斧背配重 + 刃口亮边，只留斧眼下方一道纤维箍 |
| 镐 | 一根方棒两端各粘一块白方块，读成"两头带把手的轭" | 整条头改成连续收尖的弯条（`arc_bar()`）+ 前侧亮弧，柄口一道箍，两端白方块与头顶浅箍全删 |
| 矛 | 柄 1.4 m、矛头 0.25 m、最宽 5.8 cm，32 px 图标里只剩一个灰点 | 柄 1.21 m；刃 0.30 m，最宽点放在刃长 1/3（10.8 cm × 2.2 cm），三段落收尖 + 中线亮脊。第一版 14.8 × 3.8 cm 正面看是桨，收窄收薄后才成刃 |
| 火把 | 缠布是方盒 | 八边锥台缠布 + 三段收尖主焰 + 侧舌 + 亮内焰 |
| 铁锭 | 一块砖 | 两块错开叠放的梯形锭 + 两道压印 |
| 生肉/熟肉 | 肉是方块、骨头浮在顶上像插两根棍 | 共用一个 `_meat_body()`：`lump()` 起噪的肉团 + 右上斜出的骨 + 两个关节球；熟肉三道烤痕压进肉面 |

新增图元（`craft_models.py`，按 hexa 8 点约定 pts0-3 正面 z-、pts4-7 背面 z+）：`blade(x_in,x_out,y0i,y1i,y0o,y1o,t_in,t_out,col)`、`prism(y0,y1,hx0,hz0,hx1,hz1,col)`、`arc_bar(pts,hs,ts,col,zc=0)`。

### 8.3 图标提亮

`icon_finish.py` 加 `LIFT_GAMMA 0.90 / LIFT_GAIN 1.10` 与 `lift()`（对 RGB 建 LUT、alpha 原样）：0.2→0.26、0.5→0.59、0.85→0.95，只提内容不碰描边。`normalize()` 在 paste 前调用。HUD 里"未拥有"那档同时从 `(0.58,0.55,0.50,0.72)` 提到 `C_ICON_DIM (0.74,0.71,0.67,0.90)`——九格在实心底板上原本只剩一层灰影。

### 8.4 状态四形状 v2

`tools_scratch/_gen_stat_masks.py`（144 px、4× 超采样）：胃改成贲门管 + 左上胃底 + 右下胃体 + 幽门收口四图元并集；水滴尖更尖；温度计管身 32、球 56；心 x 放宽 1.06。**新增 B 通道=受光面**（内容 bbox 左上 28%/22% 为光源、blur 1.6、乘 0.80），`STAT_SHADER` 在 `mix(c_empty,c_fill,k)` 后加 `rgb *= 1.0 + 0.40 * t.b`；描边从 2 px 加粗到 **4 px @144**（缩到 36 px 正好 1 px 屏宽）。

### 8.5 手册可点 + 构图

- 新增 `HandbookEntry`（`hud.gd`）：底栏右上角一行 `背包 I 图鉴 J 制作 K 角色 P` 四枚按钮，底样与底栏同族，悬停边框转黄铜；点 `pressed → _open_handbook(page) → MenuUI.open_page(page)`。键位行同时去掉重复的 `I 背包`（键帽已进按钮）。1280 下整行抬到底栏上方。
- **真 bug：手册页签原来点不动**。`_page_host` 铺满 `1240×720` 且 `mouse_filter = PASS`、又在 `nav` 之后建树，页头整条被 `Pages` 抢走——点「制作 K」命中的是 `Pages`（`root.gui_get_hovered_control()` 实测）。改 `IGNORE` 后命中按钮，四个页签全部可点（父级 IGNORE 不影响页面内按钮）。另给 `nav`/`close` 补 `z_index = 2`。
- 制作页：112 px 图标加 `124×124` 砖座（裸贴图浮着像贴纸）；材料块从「三列大数字」改成「行式表」——20 px 图标 + 名称 + 右对齐 `已有 / 需要`，缺料转 `(0.76,0.42,0.34)`；索引行成本串 `FS_TINY→FS_SMALL`、`DIM→MUTED`。
- 角色页：三栏竖线从 588 收到 512（内容实高，原来线一直拉到页脚、中栏底下空 230）；装备三卡 164/278 → 210/370 均匀铺开；四条状态条 8→10 高、条前加 3 px 色块；四行间距 52→62，负重/任务/世界跟着下移，三栏落点对齐。

### 8.6 验收

- 编译 `--headless --editor --quit` 无 `SCRIPT ERROR`；
- `test_ui` ALL PASS `tool_count=9`、`test_pickaxe` ALL PASS、`test_smelt` ALL PASS、`test_flow` `DONE`（M1a/M1b/M3/M4/M5 数值与改前一致）；
- 点击链路 `probe_hb_click.gd`：入口四钮 rect 全在底栏之外、点「制作 K」开 `craft`、页签点「角色 P」切 `character`，`fail=0`；
- 1600×900 / 1280×720 各 24 张重拍 `DONE fail=0`；
- 玩法数值 / 资源键 / 存档 / 键位未动。

### 8.7 产物

- `_shots\ui_v4\`（1600，24 张）/ `_shots\ui_v4_1280\`（1280，24 张）
- `_shots\_tools_now.png | _tools_new.png`、`_items_new.png`、`_icons_now.png`、`_spear_icons_128.png | _spear_icons_32.png`
- `_shots\_stat_v2.png`、`_v2_stats.png`、`_v2_bar.png`、`hud_v2_check.png`
- 脚本：`_patch_tools_20261125.py`、`_patch_items_20261125.py`、`_patch_menu_click.py`、`_patch_pages_20261125.py`、`_gen_stat_masks.py`、`_hud_check.gd`、`_shot_pages.gd`、`probe_hb_click.gd`、`probe_tab_click.gd`、`probe_hit.gd`

## 9. 第六轮：生存面板重排、物品微光、五枚状态图标（2026-11-25）

### 9.1 三条要求

① 生存状态面板「太过粗糙」；② 物品栏物品要微光；③ 生命/饱食/水分/温度/生存各出单独图标并**抠图**（透明底），替换现有的。

### 9.2 图标族（`tools_scratch/_gen_stat_icons.py`，一次出两套 + 一张贴图）

| 产物 | 路径 | 规格 |
| --- | --- | --- |
| 彩色抠图 ×5 | `assets/icons/stat_icon/{heart,food,water,thermo,survival}.png` | 256×256 透明底；基色 + 左上柔光(+0.45) + 右下背光(−0.22) + 深色描边 `(12,13,17)`（4.2% 边长）+ 左上内缘亮线 `(255,240,214)` |
| HUD 掩膜 ×4 | `assets/icons/stat/{heart,food,water,thermo}.png` | 144×144；R=内部 / G=描边+细节 / B=受光面 / A=255；环宽 4 px@144 |
| 物品微光 | `assets/icons/craft_glow/<id>.png`（37 张） | 320×320 = 图标 256 + 32 边距；剪影 MaxFilter 31 → 高斯 9 → gamma 1.35；RGB `(255,238,214)`、A=强度 |

形状迭代（每次都在 32 px 档看过）：

- 饱食：胃形（贲门管+胃底+胃体+幽门）在 36 px 下读成"一个带鸡腿的豆子"→ 改**碗**。碗试了三版：口沿窄于腹腔＝罐子；口沿宽＋整颗椭圆腹腔＝蘑菇（椭圆在 32 px 只剩一个球）；定稿**口沿宽 + 碗腹半圆**——口沿 `[3,28]-[97,44]` r6，碗腹 `pieslice [8,-24]-[92,104]`（平边压在口沿底 4 单位，向下收）。两图元重叠不足时只靠 4.2% 描边补缝会在碗口留一道暗线。文件名同步 `stomach`→`food`，`hud.gd` 的 `STAT_SHAPES` 与 `STAT_MASK_DIR` 已改。
- 温度计：管身 18→22、球 40→44、刻度宽 9→18。原尺寸缩到 32 px 只剩一根细棍，刻度全糊。
- 生存：先做"三柴+火"（缩到 26 px 读成蜡烛）→ 试"双尖多边形"（读成两块菱形）→ 定稿**单枚右倾橙泪滴**（`apex (57,4)`、圆 `c (48,64) r 22`），只用于页头徽标（26 px），不进 HUD。

### 9.3 生存面板重排（`character_page.gd`）

右栏 panel (780,94) 440×610。页头 `_section_icon(right,(16,8),26,"survival")`，标题移到 x48。

四行 + 负重行（y = 56 / 106 / 156 / 206 / 262，行高 50）：

```
图标 32 @x16  →  名称 x56  →  190×12 轨道 @x110  →  读数右对齐 304..424
```

- 轨道：`bg (0,0,0,0.38)`；填充顶上 3 px 亮边 `color.lightened(0.45)`（`border_width_top=3`）；管内 25/50/75 三道 1 px 刻度 `(0,0,0,0.30)`。
- 负重行并入同构（无图标，名称仍落 x56 与四条对齐）；读数改「28/45」，不再写「负重」二字——左栏已有标题。
- 文案：饥饿→**饱食**、口渴→**水分**（跟用户用词走）。容器空态的解释句「至少做一个兽皮袋/陶罐才能离水喝水」删成「未拥有」；已拥有态两个容器图标从叠在 x0 改为 30 px 排开。

### 9.4 物品微光（`ui_widgets.gd`）

第一版是 `assets/ui/glow.png` 的**径向圆斑**（76×76、`v**2.2`）。问题：圆斑是「垫在物体下面的一团光」，缩略图里只从图标底边漏出来，读成底部打光——用户原话「不是底部加光」。

改成**剪影外发光**：`tools_scratch/_gen_item_glow.py` 对每个物品图标取 alpha → `MaxFilter 31` 膨胀 → `GaussianBlur 9` → `gamma 1.35` 收尾，烘成 `assets/icons/craft_glow/<id>.png`（320 画布 = 256 图标 + 每边 32 边距）。绘制时盒子 `ICON_BOX*1.25 = 60`、左上各退 `0.1*60 = 6`，与图标严丝合缝对齐；正交投影下这层光是沿物体轮廓走的一圈，缩略图里也读得出「这件东西在发光」。

- 手册格子（`item_slot()`）：`GLOW_BOX 60`、`BLEND_MODE_ADD`、`modulate (1.0,0.93,0.80)`，alpha 呼吸 0.20↔0.34（1.7 s / 2.0 s）。
- HUD 底栏九格（`hud.gd:_build_belt_into`）：盒子 `BELT_GLOW 47.5`（= 38/0.8）、alpha 呼吸 0.24↔0.42（1.9 s / 2.2 s），`_tick_belt` 里按 `has_tool` 切 `visible` —— 未拥有的格子不发光，顺带把「拥有 / 未拥有」也读出来了。
- 用**加色混合**而不是透明度叠层：只加光，格子底色不变，与「不要用透明度」的旧约束不冲突。locked / 空格不加。

呼吸的低谷压在 0.20 以上：低谷压到 0.10 时，随机时刻截一张图经常整排全黑，看着像没做。

### 9.5 踩坑：TextureRect 的最小尺寸

`TextureRect` 默认 `expand_mode=EXPAND_KEEP_SIZE`，**最小尺寸等于贴图尺寸**。先赋 `texture`（256）再赋 `size = 32`，`size` 会被最小尺寸卡回 256——实测整页糊成一张巨图。正确顺序：

```gdscript
ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
ic.size = Vector2(sz, sz)
ic.position = pos
ic.texture = load(...)          # 最后挂
```

（`UIWidgets.icon_node()` 里顺序恰好是对的，所以一直没暴露。）

### 9.6 验收

- 编译无 `SCRIPT ERROR`；`test_ui` ALL PASS `tool_count=9`、`test_pickaxe` / `test_smelt` ALL PASS、`test_flow` `DONE`（M1a/M1b/M2/M3/M4/M5 数值与改前一致）。
- 32 px 档目检：心 / 碗 / 水滴 / 温度计四枚可辨，与手持模型同族（深描边 + 左上亮线）。
- HUD 36 px 档：四形状填色、读数分离，1600/1280 均不裁切。
- 微光：背包腰带九格（已拥有 8 格有光、未拥有 4 格无光）、图鉴 31 格逐格呼吸，锁定格跳过。
- 玩法数值 / 资源键 / 存档 / 键位未动；未新增第五项数值（「生存」只作页头徽标）。

### 9.7 产物

- `_shots\ui_v4\`（1600，24 张）/ `_shots\ui_v4_1280\`（1280，24 张）已整体重拍
- `_shots\_stat_icons_v3.png`（140 px + 32 px 平铺）、`_statbar3_crop.png`（HUD 状态段 4×）、`_bag_belt.png` / `_bag_grid.png`（微光 2×/3×）、`_pages\page_*.png`（四页）
- `_shots\_glow_probe.png`（四档合成：96/96·96/120 峰值与低谷·48/60·38/48）、`_bag_belt2.png` / `_belt8_4x.png`（底栏九格 4×）
- 脚本：`_gen_stat_icons.py`、`_gen_item_glow.py`（37 张剪影微光）、`_patch_statpanel_20261125.py`（本轮全量改写）

## 10. 第八轮：状态读数改成「圆盘 + 药丸槽 + 数字」（2026-11-25）

### 10.1 为什么换

第七轮试过四图标块（判「太过粗糙」）、四版条形（判「不够独特」）、罗盘（用户改口「不是长条也不是圈」）。中间做过一版「图标 16 + 三位数字 + 4 px 细槽」，用户拿参照图定稿：**圆盘坐图标、圆头药丸槽装数值、数字压在槽右端**。这一版同时满足三件事——认项（圆盘色与图标）、趋势（槽的填充）、准值（数字）。

### 10.2 版式

- 2×2 排：每项 92×26，列距 94、行距 28，起点 (18, 9)；末列右沿 204，离腰带（212）8 px。
- 每项三件：圆盘 26（内含 18 px 字形，居中，左上退 4）→ 药丸槽 64×22（起点 x=28，垂直居中）→ 数字 14 px 带 2 px 深描边、右对齐、右端留 6 px。
- 图标换成 `assets/icons/stat_glyph/`（heart / food / water / thermo，128 px）：同色系亮色、同色系压暗描边、左上一点高光；缩到 18 px 仍分得清，不像第六轮那套深黑描边抠图那样在暗盘上糊成一团。
- 顺序即 `STAT_SHAPES` 的键：`hp / hunger / thirst / warmth` = 左上 / 右上 / 左下 / 右下。

### 10.3 颜色与反馈

- 圆盘三层：外圈（压暗 0.62）→ 盘面（压暗 0.46）→ 内沿亮边（提亮 0.30）；外面再压一道 1.2 px 暗线把它嵌进板面，内侧一道暗影、上沿一道 0.12 白的受光弧。
- 字形与盘面同色系：字形比盘面亮、描边比字形暗，所以「亮字形 + 暗盘」是一套色而不是两个贴纸。
- 药丸槽三层：外框（压暗 0.88）→ 槽底（压暗 0.78 混炭色，上沿一道 0.28 黑的内影）→ 填充（压暗 0.28）。填充里再点三笔：上沿 0.12 白受光、下沿 0.20 黑内影、右端 1 px 亮线当液面。
- 填充宽度＝数值比例；小于一个圆头直径时退回成一枚圆点，如实表达「见底」。
- 数字常色 `C_STAT_NUM`（0.82/0.80/0.76）；低于 40% 起渐变、低于 10% 全红（`clampf((0.4 - t) / 0.3, 0, 1)`）。改用 `add_theme_color_override("font_color")`，不走 modulate。
- 掉血（数值下降）触发 0.18 s 白闪：只提亮填充，不动数字与圆盘。`_tick_stat_fx` 按 delta 衰减。

### 10.4 实现与坑

- 新增内层类 `StatBar extends Control`：`_draw` 画圆盘与药丸槽，`_pill()` 用临时 `StyleBoxFlat` 拿圆角（只在数值变化/闪白时重绘，开销可忽略）。
- 图标与数字是它的子节点：`TextureRect` 必须先 `expand_mode / stretch_mode` → 再 `size` → 最后 `texture`，否则 256 源图把 16 px 顶回去。
- 内层类不能引用外层常量，圆盘/药丸尺寸写成类内 `const`，建表处用 `StatBar.DISC` / `StatBar.PILL_X` 引用。

### 10.5 验收

- 编译无 `SCRIPT ERROR`；`test_ui` ALL PASS `tool_count=9`、`test_pickaxe` / `test_smelt` ALL PASS、`test_flow` DONE。
- 满值帧与低值帧（hp 18 / 饱食 62 / 水分 74 / 体温 41）各拍一张：圆盘四色可辨、三位数字不越界、填充比例与数字对得上、见底时退成圆点。
- 1600 / 1280 两档整套重拍 `fail=0`，不裁切。玩法数值 / 资源键 / 存档 / 键位未动。

### 10.6 废弃

- `class StatDial`（罗盘）、`class StatSlot`（细槽条）、`DIAL_BOX`、`_stat_dial` 均已删。
- `ShapeIcon` / `STAT_SHADER` / `STAT_MASK_DIR` 与 `assets/icons/stat/*.png`（四张 144 掩膜）自第六轮起无引用，文件保留但不参与绘制。
