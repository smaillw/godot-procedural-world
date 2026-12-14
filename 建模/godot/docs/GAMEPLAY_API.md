# 玩法系统接口契约（冻结版 · 2026-11-04）

本文件是各系统之间的**唯一**约定。任何新脚本必须遵守，不得改动已有约定。

## 0. 环境

- 工程根：`D:\游戏\建模\godot`
- Godot 4.7.2，执行文件 `D:\游戏\tools\godot\Godot_v4.7.2-stable_win64_console.exe`
- 无头验证：`& $g --headless --path "D:\游戏\建模\godot" --quit-after 150 -- --no-stream`
- 主场景 `res://scenes/world.tscn`
- 音频：优先播放 `res://assets/audio/<id>.wav`（2026-11-27 音效试听包），没有同名资源时回落到程序化合成；两条路径都不需要外部插件。
- 代码风格：`snake_case`，中文注释，尽量零外部依赖；**节点全部用代码构建**，不改 .tscn 以外的资源。

## 1. 发现机制（唯一合法方式）

服务节点按 **group** 发现，禁止硬编码节点路径：

```gdscript
var svc := get_tree().get_first_node_in_group(&"survival")
if svc != null and svc.has_method("damage"):
    svc.call("damage", 12.0, "wolf")
```

调用其它系统时**必须**先判 `has_method`，缺失即静默降级（日志最多一次 `push_warning`）。

组名固定：

| group | 脚本 | 说明 |
|---|---|---|
| `inventory` | `scripts/play/inventory.gd`（已有） | `add(kind,n)->int` `take(kind,n)->int` `count_of(kind)->int` `total()` `remaining()` |
| `day_night` | `scripts/day_night.gd`（已有） | `t:float` `days:float` `weather:String` `season_name()` `rain_intensity()` |
| `campfire` | `scripts/play/campfire.gd`（已有） | 已点燃的篝火；`is_lit()` 由本次新增 |
| `survival` | `scripts/play/survival.gd`（本次） | 生存属性 |
| `tools` | `scripts/play/tools.gd`（本次） | 工具/装备 |
| `building` | `scripts/play/building.gd`（本次） | 建造 |
| `quest` | `scripts/play/quest.gd`（本次） | 任务 |
| `audio` | `scripts/audio_manager.gd`（本次） | 音效 |
| `save` | `scripts/save_system.gd`（本次） | 存档 |
| `minimap` | `scripts/play/minimap.gd`（本次） | 小地图 |
| `creature` | `scripts/ai/creature.gd`（本次） | 生物 |
| `interactable` | 已有 | 所有可交互物 |

## 2. survival（scripts/play/survival.gd）

```gdscript
signal changed(hp: float, hunger: float, thirst: float, warmth: float)
signal damaged(amount: float, cause: String)
signal died()

var hp: float     # 0..100
var hunger: float # 0..100（100=饱）
var thirst: float # 0..100
var warmth: float # 0..100（100=暖）

func damage(amount: float, cause: String = "") -> void
func heal(amount: float) -> void
func eat(kind: String, n: int = 1) -> bool   # 从 inventory 扣，成功回饥饿
func drink() -> bool                          # 在水边调用
func add_warmth(v: float) -> void
func starving() -> bool
func is_dead() -> bool
func status_line() -> String                  # 供 HUD 调试
```

## 3. tools（scripts/play/tools.gd）

```gdscript
signal changed(equipped: String)

var equipped: String   # "" | "stone_axe" | "torch" | "spear"

func has_tool(id: String) -> bool
func add_tool(id: String) -> bool    # 已拥有返回 false
func equip(id: String) -> void       # 传 "" 表示空手
func chop_multiplier() -> float      # 空手 1.0 / 石斧 2.4
func torch_lit() -> bool             # 装备火把时为 true
```

### 3.1 护甲（2026-11-28 追加）

护甲是 `TOOL_DEFS` 里带 `slot` 字段的条目（`equip: false`），进 `_owned` 即算穿着，
**不需要新的组或新节点**：

```gdscript
func is_armor(id: String) -> bool
func armor_piece(slot: String) -> String   # "head" | "body" | "legs"；同部位取护甲值最高的，没有返回 ""
func armor_total() -> float                # 三位合计（不叠加）
func armor_reduction() -> float            # 0..1，A/(A+ARMOR_K)，ARMOR_K=12
```

`survival.damage(amount, cause)` 现在按 cause 分流：`"starving" | "dehydrated" | "cold"`
三种环境伤害**不打折**，其余（`"creature"`、生物 id）按 `tools.armor_reduction()` 打折。
任何人新加伤害来源时必须回答一句：这是不是「环境」——是就传那三个 cause 之一。

## 4. building（scripts/play/building.gd）

```gdscript
signal mode_changed(kind: String)   # "" 表示退出建造
signal placed(kind: String, pos: Vector3)

func toggle_mode(kind: String) -> void   # "campfire" | "shelter" | "chest" | "fence"
func placing() -> bool
func placed_count(kind: String) -> int
```

建筑完成体加组 `structure`，并设 meta `kind`。

## 5. quest（scripts/play/quest.gd）

```gdscript
signal objective_changed(text: String, tip: String)
signal quest_completed(id: String)

func notify(event: String, data: Dictionary = {}) -> void
func current_text() -> String   # 当前目标一行，空串表示无
func current_tip() -> String
```

事件名固定：`wood_got` `campfire_lit` `ate_food` `shelter_built` `survived_night` `axe_crafted`。

## 6. audio（scripts/audio_manager.gd）

```gdscript
func play(id: String, pos: Vector3 = Vector3.ZERO, vol_db: float = 0.0) -> void
func set_music(on: bool) -> void
```

`id` 固定清单：`step_grass` `step_wood` `harvest` `pickup` `chop` `craft` `build` `fire_light`
`eat` `drink` `hurt` `death` `ui_open` `ui_close` `quest` `wolf` `deer` `boar`
环境/BGM 由模块自己在 `_process` 里管理。每个 id 有同名 wav 时播 wav，没有时用 `SFX` 配方现算。

## 7. save（scripts/save_system.gd）

```gdscript
func save_game(slot: int = 0) -> bool
func load_game(slot: int = 0) -> bool
func has_save(slot: int = 0) -> bool
```

存档路径 `user://saves/slot_<n>.json`。只存**可序列化状态**：
- 玩家位置/朝向（`Player`）
- inventory `counts`
- survival 四项
- tools 已拥有与装备
- 已建建筑（`structure` 组：kind + transform）
- 篝火（`campfire` 组：`save_state()` 已有）
- day_night `t` `days` `weather`

各系统需提供 `save_state()->Dictionary` / `load_state(d:Dictionary)`；缺失时就跳过，不报错。

## 8. minimap（scripts/play/minimap.gd）

自建 `CanvasLayer`（`layer = 9`，低于 HUD 的 10）。右上角圆形小地图。
读地形高度：`world_gen` 有 `ground_h(x,z)`；另提供别名 `terrain_height_at(x,z)`。

## 9. creature（scripts/ai/creature.gd）

```gdscript
func setup(kind: String) -> void   # "deer" | "boar" | "wolf"
```

由 `world_gen` 实例化后 `add_child` 之前调用 `setup`（与 campfire/harvestable 同套路）。
加组 `creature`。受伤调 `survival.damage()`，玩家攻击走 `interactor` 的 `interact` 链路或 `tools.equipped`。

## 10. 世界查询（由 Lead 在 world_gen.gd 提供）

```gdscript
var wg := get_tree().current_scene            # = World 节点
wg.call("terrain_height_at", x, z)            # float，地表高度（= ground_h 的别名）
wg.call("is_water_at", x, z)                  # bool，该点是否水面/浅滩
```

树木：`world_gen` 给每棵有碰撞的树 `add_to_group(&"tree")` 并 `set_meta(&"chop_hp", 3.0)`。
树的可碰撞体是**树节点的子节点 StaticBody3D**，所以射线命中后要 `get_parent()` 再判组。

砍树不新增每树节点：`tools.gd` 自己从 `IsoCamera` 取 `aim_point()` 做射线，命中后
向上找 `in_group("tree")` 的祖先，扣 `chop_hp`，归零则该树倒下并给木头。

## 11. 输入约定（不要改 project.godot）

所有新键位用 `_unhandled_input` + `event.physical_keycode` 直判，禁止新增 InputMap 动作：

| 键 | 归属 | 作用 |
|---|---|---|
| `B` | building | 切建造模式（循环 campfire→shelter→chest→fence→退出） |
| `F` | survival | 喝水 / 吃东西快捷（优先喝水） |
| `T` | tools | 切工具（空手→石斧→火把→长矛） |
| `M` | minimap | 放大地图开关 |
| `F5` / `F9` | save | 存 / 读 |
| 鼠标左键 | tools | 已装备石斧时砍树 |

已有的 `interact`(E/左键)、`I`(背包)、`R`(就近)、`Q`(画质)、`V`(视角) 保持不动。

## 12. 改动纪律

- **只改自己负责的文件**。`world.tscn` / `world_gen.gd` / `hud.gd` 由 Lead 独占。
- 新增文件必须能被 `--headless --quit-after` 跑通（无解析错误、无 `push_error`）。
- 不要在 `_ready()` 里 `await` 阻塞主链。
