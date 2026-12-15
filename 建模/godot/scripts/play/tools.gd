# -*- coding: utf-8 -*-
## 工具与装备 —— 石斧 / 火把 / 长矛的「拥有 → 装备 → 表现 → 使用」四段。
##
## 为什么手部模型是代码里拼出来的盒子：
##   工程里没有任何工具/手部资源（GAMEPLAY_API.md §0「无外部资源」），
##   而手是「我现在拿着什么」最直接的反馈，所以用 Box/Prism/Sphere 现搭，
##   挂在 Player/Head/Camera3D 下面；取不到就静默跳过（--script 验证、世界未生成完
##   都会走到这条路径，绝不能报错或阻塞主链）。
##
## 为什么砍树由本系统自己打射线：
##   契约 §10 写明「树的可碰撞体是树节点的子节点 StaticBody3D」，
##   而 interactor 只认 interactable 组 —— 树是资源不是交互物。于是这里从
##   IsoCamera.aim_point() 取屏幕中心、screen_ray() 取射线，独立命中与扣血。
##
## 对外调用一律 group + has_method（inventory / quest / audio），缺失即静默降级。

extends Node

## 装备变化（HUD 订阅它刷新「手持」文字/图标；契约 §3）
signal changed(equipped: String)
## 契约外的一行短提示（"需要石斧"/"材料不足"…）。HUD 可选订阅，
## 不订阅也不会出错 —— 契约里没有专门的提示通道，但又不能对玩家静默失败。
signal notice(text: String)

## 工具表。cost 是背包里的种类名（木头 wood / 燧石 flint / 绳子 rope / 植纤维 fiber），
## chop 是砍树倍率里它自己的那一档（火把不能砍树，值只是占位）。
##
## 三个布尔字段各自回答一个问题：
##   equip=false      —— 「能造，但不是拿在手上的东西」（行囊改负重、绳子是材料）。
##                       它决定 T 键能不能切到、以及要不要建手部几何。
##   bench=true       —— 「必须站在工作台旁边才能做」。这条是整条线的进度闸门：
##                       没有它，玩家 30 秒就能凭空手搓出石斧、长矛、行囊，到顶了。
##   consumable=true  —— 「做出来是进背包的耗材，不是一件永久工具」。
##                       绳子必须带走这个标记：进 _owned 的话，编完第一根
##                       has_tool("rope") 就恒为真，craft() 从此一直回「已经有绳子了」，
##                       而石斧+长矛+行囊一共要 5 根绳 —— 整条线直接死掉。
const TOOL_DEFS := {
	"stone_axe": {"name": "石斧", "cost": {"wood": 1, "flint": 1, "rope": 1}, "chop": 2.4, "damage": 3.0, "attack_cd": 1.25, "bench": true},
	"torch": {"name": "火把", "cost": {"wood": 1, "fiber": 1}, "chop": 1.0, "damage": 1.0, "attack_cd": 0.60, "bench": true},
	"spear": {"name": "长矛", "cost": {"wood": 2, "flint": 1, "rope": 1}, "chop": 1.3, "damage": 5.0, "reach": 3.8, "attack_cd": 0.72, "bench": true},
	# 铁器第一档（2026-11-23）：石炉把 2 铁矿石 + 1 煤 烧成 1 铁锭，
	# 2 铁锭 = 一把铁器。数值刻意「同项严格优于石器」而不是另开赛道：
	#   铁斧 chop 3.6 / damage 4.5（石斧 2.4 / 3.0）
	#   铁矛 damage 8.0（长矛 5.0），chop 保持 1.3（矛本来就不是砍树的）
	# 铁斧仍是斧、铁矛仍是矛，玩家用 2/3 快捷键切换时手感不漂。
	"iron_axe": {"name": "铁斧", "cost": {"wood": 1, "iron_ingot": 2, "rope": 1}, "chop": 3.6, "damage": 4.5, "attack_cd": 1.11, "bench": true},
	"iron_spear": {"name": "铁矛", "cost": {"wood": 2, "iron_ingot": 2, "rope": 1}, "chop": 1.3, "damage": 8.0, "reach": 4.0, "attack_cd": 0.70, "bench": true},
	# 黑曜石矛（2026-11-24）：黑曜石的第二条制作链，走武器线而不是建材线。
	# 玻璃质矛尖比铁矛更薄、更锋利，但仍是同一套近战动作；3 黑曜石是第二趟
	# 玻璃原的产出，和黑曜石镐合计正好 6 块 = 一轮三处节点全采。
	"obsidian_spear": {"name": "黑曜石矛", "cost": {"wood": 2, "obsidian": 3, "rope": 1}, "chop": 1.4, "damage": 11.0, "reach": 4.2, "attack_cd": 0.68, "bench": true, "requires": "iron_spear"},
	# 镐（2026-11-23 P1）：矿石节点的硬门槛。石镐用燧石尖，铁镐用铁头；
	# mine 是采矿读条倍率（harvestable.gd 用它把 2.2 s 压到 1.5 s 左右），
	# 不参与砍树——镐不是斧，_is_axe() 仍只认斧类。
	"stone_pickaxe": {"name": "石镐", "cost": {"wood": 2, "flint": 2, "rope": 1}, "chop": 1.0, "damage": 2.5, "mine": 1.0, "attack_cd": 0.83, "bench": true},
	"iron_pickaxe": {"name": "铁镐", "cost": {"wood": 2, "iron_ingot": 2, "rope": 1}, "chop": 1.0, "damage": 3.5, "mine": 1.5, "attack_cd": 0.83, "bench": true},
	# 黑曜石镐（2026-11-24）：玻璃原黑曜石的第一条制作链出口。
	# 不新增矿种门槛——黑曜石节点仍可由石镐/铁镐开采，黑曜石镐只是
	# 采矿速度的终点（2.0×）和一件能打的镐子；否则「要黑曜石镐才能采黑曜石」
	# 会把 3 块黑曜石锁成死循环。3 黑曜石 = 半趟玻璃原的产出。
	"obsidian_pickaxe": {"name": "黑曜石镐", "cost": {"wood": 2, "obsidian": 3, "rope": 1}, "chop": 1.0, "damage": 4.5, "mine": 2.0, "attack_cd": 0.83, "bench": true, "requires": "iron_pickaxe"},
	"backpack": {"name": "行囊", "cost": {"rope": 2, "flint": 1}, "chop": 1.0, "equip": false, "bench": true},
	# 大行囊（2026-11-23 P2）：行囊的唯一升级，走同一条制作线但必须先有行囊。
	# 不做成“新装备槽”，只把背部容器从 30 提到 45；模型也换更大的背袋，
	# 这样玩家在第三人称能直接看出升级，而不是只看到 UI 数字。
	"big_backpack": {"name": "大行囊", "cost": {"hide": 4, "rope": 3, "fiber": 2}, "chop": 1.0, "equip": false, "bench": true, "requires": "backpack", "capacity": 45},
	# v22 最小闭环：黏土的第一个出口。2026-11-30 起容器是背包里的随身道具：
	# 不占主手、不占装备位，做出来直接进 inventory；喝水逻辑通过 has_tool()
	# 兼容查背包，所以 survival 不需要知道它存在哪个系统。
	"clay_pot": {"name": "陶罐", "cost": {"clay": 3, "fiber": 1}, "chop": 1.0, "equip": false, "bench": true, "bag_item": true},
	# 容器第一档（2026-11-20 口径：没有容器不能喝水）。
	# 兽皮袋＝狩猎产物，**不依赖黏土**：黏土只在河岸泥滩有，雪线/旱原挖不到，
	# 所以这一档是"任何群落都能拿到"的保底容器。鹿掉 1 张皮、猪掉 2 张，2 张起做。
	"waterskin": {"name": "兽皮袋", "cost": {"hide": 2, "fiber": 1}, "chop": 1.0, "equip": false, "bench": true, "bag_item": true},
	"rope": {"name": "绳子", "cost": {"fiber": 2}, "chop": 1.0, "equip": false, "consumable": true},
	# 冷地热石：冷地霜脂 + 燧石压成的保温耗材，右键触发 90 s +0.8/s。
	# 不进口手循环、不占装备位；和绳子一样是 consumable，做多少个都行。
	"heat_stone": {"name": "热石", "cost": {"frost_resin": 2, "flint": 1}, "chop": 1.0, "equip": false, "consumable": true},
	# ---- 护甲（2026-11-28 三档三位 → 2026-11-29 扩到四位六档位）----
	# 和行囊一样是「被动装备」：equip=false 不进口手循环，进 _owned 即算穿着；
	# 同一位上拥有多件时只取护甲值最高的那件（armor_piece()），不叠加。
	# 2026-11-29 扩位：头 / 身 / 腿 之外补 肩(shoulders) / 臂(arms) / 腰(belt)，
	# 对应新素体六段甲片（肩甲跟大臂转、臂甲挂肘、腰带扣胯），实机会真的长在身上。
	# 数值（七位合计，含鞋）：草编 5.5 ≈ 33%，兽皮 11.0 ≈ 50%，铁鳞 17.4 ≈ 61%，
	# 黑曜石 22.1 ≈ 67%（另加套装加成后 6.0 / 12.0 / 18.9 / 24.1）。
	# 七位同档另给套装加成（+0.5 / +1.0 / +1.5 / +2.0），鼓励凑整套而不是只堆胸甲。
	# 减伤只挡战斗伤害（见 survival.damage），饿/渴/冷照样穿透。
	"straw_hood": {"name": "草编头巾", "cost": {"fiber": 3, "rope": 1}, "chop": 1.0, "equip": false, "bench": true, "slot": "head", "armor": 1.0},
	"straw_vest": {"name": "草编护胸", "cost": {"fiber": 5, "rope": 2}, "chop": 1.0, "equip": false, "bench": true, "slot": "body", "armor": 2.0},
	"straw_wraps": {"name": "草编绑腿", "cost": {"fiber": 3, "rope": 1}, "chop": 1.0, "equip": false, "bench": true, "slot": "legs", "armor": 1.0},
	"straw_pads": {"name": "草编护肩", "cost": {"fiber": 4, "rope": 1}, "chop": 1.0, "equip": false, "bench": true, "slot": "shoulders", "armor": 0.5},
	"straw_bracers": {"name": "草编护臂", "cost": {"fiber": 3, "rope": 1}, "chop": 1.0, "equip": false, "bench": true, "slot": "arms", "armor": 0.4},
	"straw_belt": {"name": "草编腰带", "cost": {"fiber": 3, "rope": 1}, "chop": 1.0, "equip": false, "bench": true, "slot": "belt", "armor": 0.3},
	"hide_hood": {"name": "兽皮帽", "cost": {"hide": 2, "fiber": 1}, "chop": 1.0, "equip": false, "bench": true, "slot": "head", "armor": 2.0, "requires": "straw_hood"},
	"hide_vest": {"name": "兽皮甲", "cost": {"hide": 4, "rope": 2}, "chop": 1.0, "equip": false, "bench": true, "slot": "body", "armor": 4.0, "requires": "straw_vest"},
	"hide_wraps": {"name": "兽皮护腿", "cost": {"hide": 3, "rope": 1}, "chop": 1.0, "equip": false, "bench": true, "slot": "legs", "armor": 2.0, "requires": "straw_wraps"},
	"hide_pads": {"name": "兽皮护肩", "cost": {"hide": 3, "rope": 2}, "chop": 1.0, "equip": false, "bench": true, "slot": "shoulders", "armor": 1.0, "requires": "straw_pads"},
	"hide_bracers": {"name": "兽皮护臂", "cost": {"hide": 2, "rope": 1}, "chop": 1.0, "equip": false, "bench": true, "slot": "arms", "armor": 0.8, "requires": "straw_bracers"},
	"hide_belt": {"name": "兽皮腰带", "cost": {"hide": 2, "rope": 1}, "chop": 1.0, "equip": false, "bench": true, "slot": "belt", "armor": 0.6, "requires": "straw_belt"},
	"iron_vest": {"name": "铁鳞甲", "cost": {"iron_ingot": 3, "hide": 3, "rope": 2}, "chop": 1.0, "equip": false, "bench": true, "slot": "body", "armor": 7.0, "requires": "hide_vest"},
	"iron_helm": {"name": "铁盔", "cost": {"iron_ingot": 2, "hide": 1, "rope": 1}, "chop": 1.0, "equip": false, "bench": true, "slot": "head", "armor": 3.0, "requires": "hide_hood"},
	"iron_wraps": {"name": "铁护腿", "cost": {"iron_ingot": 2, "hide": 1, "rope": 1}, "chop": 1.0, "equip": false, "bench": true, "slot": "legs", "armor": 3.0, "requires": "hide_wraps"},
	"iron_pads": {"name": "铁肩甲", "cost": {"iron_ingot": 2, "hide": 2, "rope": 1}, "chop": 1.0, "equip": false, "bench": true, "slot": "shoulders", "armor": 1.6, "requires": "hide_pads"},
	"iron_bracers": {"name": "铁臂甲", "cost": {"iron_ingot": 2, "hide": 1, "rope": 1}, "chop": 1.0, "equip": false, "bench": true, "slot": "arms", "armor": 1.2, "requires": "hide_bracers"},
	"iron_belt": {"name": "铁腰带", "cost": {"iron_ingot": 1, "hide": 1, "rope": 1}, "chop": 1.0, "equip": false, "bench": true, "slot": "belt", "armor": 0.8, "requires": "hide_belt"},
	# 黑曜石档铺满七位（含鞋），代价是黑曜石 + 铁锭；它不再是「缺位」的档，
	# 而是整套的终点——玩家要凑齐 7/7 才能吃到 +2.0 套装加成。
	"obsidian_helm": {"name": "黑曜石头盔", "cost": {"obsidian": 4, "iron_ingot": 2, "rope": 1}, "chop": 1.0, "equip": false, "bench": true, "slot": "head", "armor": 4.0, "requires": "iron_helm"},
	"obsidian_vest": {"name": "黑曜石甲", "cost": {"obsidian": 6, "iron_ingot": 3, "rope": 2}, "chop": 1.0, "equip": false, "bench": true, "slot": "body", "armor": 8.5, "requires": "iron_vest"},
	"obsidian_wraps": {"name": "黑曜石护腿", "cost": {"obsidian": 5, "iron_ingot": 2, "rope": 1}, "chop": 1.0, "equip": false, "bench": true, "slot": "legs", "armor": 4.0, "requires": "iron_wraps"},
	"obsidian_pads": {"name": "黑曜石护肩", "cost": {"obsidian": 3, "iron_ingot": 2, "rope": 1}, "chop": 1.0, "equip": false, "bench": true, "slot": "shoulders", "armor": 2.0, "requires": "iron_pads"},
	"obsidian_bracers": {"name": "黑曜石护臂", "cost": {"obsidian": 3, "iron_ingot": 1, "rope": 1}, "chop": 1.0, "equip": false, "bench": true, "slot": "arms", "armor": 1.6, "requires": "iron_bracers"},
	"obsidian_belt": {"name": "黑曜石腰带", "cost": {"obsidian": 2, "iron_ingot": 1, "rope": 1}, "chop": 1.0, "equip": false, "bench": true, "slot": "belt", "armor": 1.0, "requires": "iron_belt"},
	# ---- 脚（2026-12-15 从 legs 拆出的独立槽）----
	# 腿甲只做绑腿/膝甲，鞋单独成对、运行时挂 FootL/FootR。
	# 护甲值取同档现有部位的最低值（草 0.3 / 皮 0.6 / 铁 0.8 / 黑曜 1.0），
	# 不重排旧 24 件；成本对齐同档最低位配方，沿用同档 requires 链。
	"straw_shoes": {"name": "草鞋", "cost": {"fiber": 2, "rope": 1}, "chop": 1.0, "equip": false, "bench": true, "slot": "feet", "armor": 0.3},
	"hide_shoes": {"name": "皮靴", "cost": {"hide": 2, "rope": 1}, "chop": 1.0, "equip": false, "bench": true, "slot": "feet", "armor": 0.6, "requires": "straw_shoes"},
	"iron_shoes": {"name": "铁靴", "cost": {"iron_ingot": 1, "hide": 1, "rope": 1}, "chop": 1.0, "equip": false, "bench": true, "slot": "feet", "armor": 0.8, "requires": "hide_shoes"},
	"obsidian_shoes": {"name": "黑曜石靴", "cost": {"obsidian": 2, "iron_ingot": 1, "rope": 1}, "chop": 1.0, "equip": false, "bench": true, "slot": "feet", "armor": 1.0, "requires": "iron_shoes"},
}
## T 键循环顺序（2026-11-24 重排）：空手 → 斧 → 镐 → 矛 → 火把 → 空手。
## 按**用途**分组，同族内按获取先后（石→铁→黑曜石），火把排最后：
## 它是照明不是武器，夹在镐和矛中间会让「换把武器」多按两次。
## 只在已拥有的工具里跳；数字键 2/3/4/5 直接切斧/矛/火把/镐。
## 这份顺序是工具 UI 的唯一真相源：背包页腰带按它排，制作页按它分组。
const CYCLE_ORDER := ["stone_axe", "iron_axe", "stone_pickaxe", "iron_pickaxe", "obsidian_pickaxe", "spear", "iron_spear", "obsidian_spear", "torch"]
## 工作台判定半径（米）。5.0 是「站在工作台这一片就能用工」的距离：
## 比建造吸附的 2 m 宽得多，否则玩家每次做东西都要精确站在某个格子上。
const BENCH_RADIUS := 5.0
## 初始负重上限（见 inventory.gd 的 @export capacity 默认值）。
## 角色页把「初始 20 + 行囊加成」拆开显示，不再只报一个总数。
const BASE_BAG_CAPACITY := 20
## 织出行囊后的负重上限（原 20）
const BACKPACK_CAPACITY := 30
## 大行囊的负重上限。数值不是线性翻倍：30→45 够装下一趟冶炼/建造，
## 又不至于让背包变成无底洞；想再加只能走以后真正的容器系统。
const BIG_BACKPACK_CAPACITY := 45
## 护甲的七个位（定义在 TOOL_DEFS 里，用 slot 字段归类）。顺序 = 角色页图标顺序，
## 从上到下：头 / 身 / 肩 / 臂 / 腰 / 腿 / 脚。
## 脚（feet）是 2026-12-15 从 legs 拆出的独立槽：腿甲只做绑腿/膝甲，鞋单独一对。
const ARMOR_SLOTS := ["head", "body", "shoulders", "arms", "belt", "legs", "feet"]
const ARMOR_SLOT_NAMES := {"head": "头", "body": "身", "shoulders": "肩", "arms": "臂", "belt": "腰", "legs": "腿", "feet": "脚"}
## 七位同档的套装加成：铁鳞 +1.5、黑曜石 +2.0。凑整套而不是只堆胸甲。
## 只要求「七位都在、且前缀同档」，允许混不同档的单件——那是玩家自己的取舍。
## 旧档兼容见 armor_set_tier()：六位同档且 feet 为空时按 legacy full set 保留加成。
const ARMOR_SET_BONUS := {"straw": 0.5, "hide": 1.0, "iron": 1.5, "obsidian": 2.0}
## 减伤曲线：red = A / (A + ARMOR_K)。K=12 时 4 点≈25%、8 点≈40%、11 点≈48%，
## 用除法而不是线性扣减：低档有感、顶配也不会变成无敌（再叠也到不了 60%）。
const ARMOR_K := 12.0
## 空手倍率
const BASE_CHOP := 1.0
## 空手近战伤害。武器伤害见 TOOL_DEFS.damage（石斧 3 / 长矛 5）。
const BASE_DAMAGE := 1.0
## 默认近战判定距离（米）。比砍树的 6 m 短：否则斜视下能隔着半个林子捅狼。
## 具体工具可用 TOOL_DEFS.reach 覆盖；矛是长兵，默认 3.2 只给斧/镐/火把/空手。
const ATTACK_REACH := 3.2
## 默认攻击间隔（秒）。Minecraft Java 的空手 attack_speed=4.0，换算 0.25 s；
## 具体工具用 TOOL_DEFS.attack_cd 覆盖：斧 1.25/1.11 s、镐 0.83 s、矛 0.72/0.70/0.68 s。
## 这是**出手间隔**，和下面 0.30 s 左右的挥动动画不是一回事。
const ATTACK_CD := 0.25
## 砍树射线长度（米）。3 m 树半径 + 玩家站位余量，6 m 足够且不会隔着林子点到远处
const CHOP_REACH := 6.0

## 火把光源（数值按契约/需求给死：夜里要一眼看出差别）
const TORCH_COLOR := Color(1.0, 0.72, 0.42)
const TORCH_RANGE := 9.0
const TORCH_ENERGY := 2.2

## 手部挂载点。相机 near=0.05，1.15 m 前方、0.16 缩放的模型不会被近裁剪切掉。
## y 取 -0.44：比 MC 的 -0.52 略高，让拳头与前臂从画面下缘露出来；
## 原 -0.34 时镐在挥动抬臂相位会把镐头顶出画面上沿。
const HAND_PATH := "IsoCamera/IsoCam"
const HAND_POS := Vector3(0.30, -0.33, -1.15)
const HAND_SCALE := 0.16
## 工具 GLB 相对真实尺寸的放大系数。手和手臂不跟着放大，只放大握着的工具；
## 握点仍在柄原点，所以放大后不会把手整体顶离掌心。
const TOOL_SCALE := 1.00
## P2/P3 工具模型：**九件手持工具全部走真实尺寸 GLB**（2026-11-24）。
## 原先只有斧/矛接了 GLB，镐与火把是 _build_pickaxe / _build_torch 现拼的，
## 于是「图标里那把」和「手上这把」是两套脸。现在 GLB 是唯一来源，
## 程序化几何只在资源缺失时兜底（headless / 资产没导入）。
const CRAFT_DIR := "res://assets/craft"
const TOOL_MODELS := {
	"stone_axe": "craft_stone_axe", "iron_axe": "craft_iron_axe",
	"stone_pickaxe": "craft_stone_pickaxe", "iron_pickaxe": "craft_iron_pickaxe",
	"obsidian_pickaxe": "craft_obsidian_pickaxe",
	"spear": "craft_spear", "iron_spear": "craft_iron_spear",
	"obsidian_spear": "craft_obsidian_spear",
	"torch": "craft_torch",
}
## 统一握点表：所有手持件共用 HAND_POS / HAND_SCALE，只有**朝向**按件型分档。
## 参考 Minecraft Java `item/handheld` 的 firstperson_righthand：
##   rotation [0,-90,25] / translation [1.13,3.2,1.13] / scale .68
## 本作相机/手部根坐标系不同，不能直接抄四元数，只取「斜握、头朝左上、手在右下」
## 的比例关系；每件工具单独给 rot/pos，避免斧/镐/矛都笔直插在屏幕中间。
const HAND_ROOT_ROT := Vector3(-6.0, -14.0, 4.0)
## 第一人称方块手臂：只做「手握在柄上」的可读性，不建骨骼。
## 手根在相机右下，前臂朝屏幕右下伸；拳头的朝向仍由 HAND_MOUNT 决定。
const ARM_SKIN := Color(0.80, 0.56, 0.39)
const ARM_SKIN_DARK := Color(0.64, 0.43, 0.30)
const ARM_SLEEVE := Color(0.42, 0.38, 0.30)
const ARM_CUFF := Color(0.30, 0.26, 0.21)
const ARM_DIR := Vector3(0.58, -0.68, 0.18)
const HAND_MOUNT_DEFAULT := {"rot": Vector3.ZERO, "pos": Vector3.ZERO}
const HAND_MOUNT := {
	# 斧：斧刃 GLB 原始朝 +X（右）。Y>90 把刃翻到左侧，148° 时刃口朝左前上、
	# 楔形斜读（130~140 宽面还朝镜头、175 侧过头读不出斧形）；Z 取负值让
	# 柄底落到右下、斧头抬向左上（正 Z 会把手柄推成竖直/反斜）。
	# 最终读感 = MC 手持斧：刃朝左上、手柄从右下斜握。
	# pos 再往右下让一点：旧值斧刃左缘正好压住准星，右移后准星从斧头右侧过。
	"stone_axe": {"rot": Vector3(-16.0, 148.0, -30.0), "pos": Vector3(0.40, -0.25, 0.0)},
	"iron_axe": {"rot": Vector3(-16.0, 148.0, -30.0), "pos": Vector3(0.40, -0.25, 0.0)},
	# 矛：长件不能像短斧那样立起来；前倾 + 横摆，矛尖从右上斜出。
	# X 前倾决定「刺击姿态」的读感：30° 时矛几乎竖直立在脸旁，40° 才看得
	# 出矛尖指向准星前方；Z 让矛身从竖直线往右倒一点，柄握在画面右下。
	"spear": {"rot": Vector3(-50.0, -14.0, -16.0), "pos": Vector3(0.06, -0.04, 0.0)},
	"iron_spear": {"rot": Vector3(-50.0, -14.0, -16.0), "pos": Vector3(0.06, -0.04, 0.0)},
	"obsidian_spear": {"rot": Vector3(-50.0, -14.0, -16.0), "pos": Vector3(0.06, -0.04, 0.0)},
	# 火把：接近竖直，但带一点向外的斜度，别和准星抢中心。
	"torch": {"rot": Vector3(-8.0, -20.0, 8.0), "pos": Vector3(0.02, -0.06, 0.0)},
	# 镐头 GLB 沿 X 展开、柄沿 Y。Y=-45° 让镐头朝镜头留出宽面；
	# 更侧的角度在 MC 挥动中段会读成一根细棍。Z 取负值让柄底落到右下、镐头抬向左上。
	# 注意 pos 是手部根的局部单位（根 scale=HAND_SCALE），0.34 ≈ 0.054 m。
	"stone_pickaxe": {"rot": Vector3(-20.0, -45.0, -20.0), "pos": Vector3(0.32, -0.44, 0.0)},
	"iron_pickaxe": {"rot": Vector3(-20.0, -45.0, -20.0), "pos": Vector3(0.32, -0.44, 0.0)},
	"obsidian_pickaxe": {"rot": Vector3(-20.0, -45.0, -20.0), "pos": Vector3(0.32, -0.44, 0.0)},
}
## 第一人称动作表：**攻击 / 砍树 / 挖矿 / 采集** 的视觉动作统一走 MC 的
## `ItemInHandRenderer` 挥动，不再按工具族拼不同关键帧。Minecraft Java 的
## `LivingEntity` 挥动周期是 6 tick = 0.30 s；动作时长与攻击间隔 attack_cd 分离，
## 攻击间隔仍按工具族由 TOOL_DEFS.attack_cd 决定。
## key = 工具族，不是具体 id；kind 仅保留给第三人称/逻辑分支，第一人称不再读它做姿势。
const ACTION_TABLE := {
	"hand": {
		"attack": {"kind": "punch", "time": 0.30},
		"gather": {"kind": "gather", "time": 0.30},
		"use": {"kind": "use", "time": 0.45},
	},
	"axe": {
		"attack": {"kind": "sweep", "time": 0.30},
		"wood": {"kind": "chop", "time": 0.30},
		"gather": {"kind": "gather", "time": 0.30},
		"use": {"kind": "use", "time": 0.45},
	},
	"pick": {
		"attack": {"kind": "pick_stab", "time": 0.30},
		"mine": {"kind": "mine", "time": 0.30},
		"gather": {"kind": "gather", "time": 0.30},
		"use": {"kind": "use", "time": 0.45},
	},
	"spear": {
		"attack": {"kind": "thrust", "time": 0.30},
		"gather": {"kind": "gather", "time": 0.30},
		"use": {"kind": "use", "time": 0.45},
	},
	"torch": {
		"attack": {"kind": "swing", "time": 0.30},
		"gather": {"kind": "gather", "time": 0.30},
		"use": {"kind": "use", "time": 0.45},
	},
}
## MC Java 1.20.1 `ItemInHandRenderer` 的挥动参数（右臂，i=1）：
##   applySwingOffset: f=sin(s²π); g=sin(√sπ)
##   rotate Y 45+f*-20 → Z g*-20 → X g*-80 → Y -45
##   普通物品 fallback 额外平移 (-0.4g, 0.2sin(√s·2π), -0.2sin(sπ))
## 原版 `getAttackAnim` 是线性 0→1，故这里用 tween_method 线性推相位，不能再套 EASE_OUT。
const MC_SWING_TIME := 0.30
const MC_SWING_TICKS := 6
## MC 的单位是 block；本作相机到手的距离/模型尺寸已按现有画面校准。
const MC_SWING_TRANSLATE_SCALE := 0.55
## 原版角度是按“手臂在 .72 m 前方、手持扁平物品”调的；本项目是 3D 长工具且
## 手根在 1.15 m 前方，原角度会把斧头甩出画面。角度按 0.55 缩放只改幅度，
## 不改 sin 曲线和旋转顺序。
const MC_SWING_ANGLE_SCALE := 0.55
## 换手：原版 applyEquipOffset 的 y 位移 -0.6 × equipProgress。
## 原版 mainHandHeight 每 tick 变化 0.4，1→0 约 3 tick = 0.15 s。
const MC_EQUIP_TIME := 0.15
const MC_EQUIP_DROP := -0.6
## 吃喝的 MC 原版读条：食物 1.6 s、药水 3.0 s。这里先作为参数记录，
## 输入层还没改成「右键按住 + 中断」，所以暂时不接进 survival。
const MC_FOOD_USE_TIME := 1.6
const MC_POTION_USE_TIME := 3.0
## 手部只在第一人称出现：第三人称下它会浮在角色脸前，比没有还怪
const VIEW_FIRST := 1

const WOOD_COLOR := Color(0.42, 0.28, 0.17)
const WOOD_DARK := Color(0.30, 0.20, 0.13)
const STONE_COLOR := Color(0.55, 0.56, 0.58)
const IRON_COLOR := Color(0.38, 0.41, 0.46)
const IRON_DARK := Color(0.22, 0.24, 0.28)
const IRON_EDGE := Color(0.68, 0.70, 0.74)

## 契约 §3 的公开状态
var equipped: String = ""

var _owned: Array = []
## 手部根节点 / 火把灯（都是相机的临时子节点，切装备时整体重建）
var _hand_root: Node3D = null
var _torch_light: OmniLight3D = null
var _attach: Node3D = null
var _iso_cam: Node3D = null
var _flicker := 0.0
var _attach_retry := 0.0
## 近战冷却（秒）。命中判定通过才置，冷却中不消耗点击。
var _atk_cd := 0.0
## 第一人称出手动作：手部根在 _refresh_gear 时记下静止位姿；
## Tween 只改这一层，工具几何本身仍是静止子节点。
var _attack_tween: Tween = null
## 换手落手动画：只改 _equip_progress，和挥动 Tween 共用 _apply_mc_swing。
var _equip_tween: Tween = null
var _equip_progress := 0.0
## MC 挥动相位 0..1；0 和 1 都精确回到静止位。
var _swing_phase := 0.0
## 当前这一击的结束时刻（毫秒）。切工具时用它判断「动作还在半空中」，
## 重建手部后把挥动续上，见 equip()。
var _swing_until := 0
## 当前动作类型（attack/wood/mine/gather/use）。切工具时用它续上同一个动作，
## 而不是把「砍树砍到一半」续成攻击。
var _current_action := "attack"
## 按住采集的循环动作：镐挖矿 / 徒手采集各自有节奏，松手立即停。
var _hold_action_active := false
var _hold_action_kind := ""
var _hold_action_next := 0
var _hand_rest_pos := HAND_POS
var _hand_rest_rot := HAND_ROOT_ROT
var _hand_rest_basis := Basis()
## 玩家身上的容器模型（背部行囊 / 腰侧兽皮袋、陶罐）。第三人称可见，
## 第一人称随 PlayerModel 一起隐藏；重建用签名判断，避免每帧删节点。
var _gear_root: Node3D = null
var _gear_sig := ""
var _gear_retry := 0.0
## 行囊扩容还没落到 inventory 上（读档时 inventory 可能尚未进树），_process 低频重试
var _bag_pending := false
var _bag_retry := 0.0
## 待落地的容量目标。两档行囊可能在同一帧连续补发，必须记住“最终要扩到多少”，
## 不能重试时一律写 30，否则大行囊会被读档路径悄悄降回小行囊。
var _bag_target := 20

func _ready() -> void:
	add_to_group(&"tools")

func _process(delta: float) -> void:
	_atk_cd = maxf(0.0, _atk_cd - delta)
	_tick_hold_action()
	# 火把光轻微跳动：恒定能量的点光在夜里像一盏 LED，不像火
	if _torch_light != null and is_instance_valid(_torch_light):
		_flicker += delta
		var f := 0.94 + 0.06 * sin(_flicker * 9.3) + 0.03 * sin(_flicker * 21.7)
		_torch_light.light_energy = TORCH_ENERGY * f
	if _hand_root != null and not is_instance_valid(_hand_root):
		_hand_root = null
	# 装备了但手还没挂上（世界生成晚于本节点 _ready）：低频重试，别每帧 get_node
	if equipped != "" and _hand_root == null:
		_attach_retry -= delta
		if _attach_retry <= 0.0:
			_attach_retry = 0.5
			_refresh_gear()
	var first_person := _is_first_person()
	if _hand_root != null and is_instance_valid(_hand_root):
		_hand_root.visible = first_person
	if not first_person:
		# 第三人称看不到手部，别让 Tween 继续空转。
		_kill_attack_motion()
	# 火把光不在 _hand_root 下面（它挂相机是为了不跟随手部缩放），
	# 所以必须单独按视角隐藏；否则第三人称背后会亮着一团看不见的火。
	if _torch_light != null and is_instance_valid(_torch_light):
		_torch_light.visible = _is_first_person()
	# 读档早于 inventory 就绪是常态（节点顺序/加载先后不定）。这里不阻塞等待，
	# 只是把「扩容还没生效」这件事挂起来，每 0.5 s 试一次，直到成功为止 ——
	# 漏掉的后果很具体：背包里 30 件东西，上限却停在 20。
	if _bag_pending:
		_bag_retry -= delta
		if _bag_retry <= 0.0:
			_bag_retry = 0.5
			var inv := _inventory()
			if inv != null and inv.has_method("expand_to"):
				inv.call("expand_to", _bag_target)
				_bag_pending = false
	# 第三人称容器模型：PlayerModel 可能晚于本节点出现，低频重试；
	# 签名只在拥有集合变化时重建，不因镜头移动抖动。
	_gear_retry -= delta
	if _gear_retry <= 0.0:
		_gear_retry = 0.5
		_refresh_player_gear()

func _is_first_person() -> bool:
	var iso := _iso_camera()
	if iso == null:
		return true
	var m = iso.get("mode")
	if m == null:
		return true
	return int(m) == VIEW_FIRST

# ---------------------------------------------------------------- 契约 §3 的 API
## 工具/护甲/行囊看 _owned；兽皮袋、陶罐这类 bag_item 看背包。
## 这样 survival 的 has_tool("waterskin") 不用改，也不会把容器再算成一件装备。
func has_tool(id: String) -> bool:
	if _owned.has(id):
		return true
	var def: Dictionary = TOOL_DEFS.get(id, {})
	if bool(def.get("bag_item", false)):
		var inv := _inventory()
		if inv != null and inv.has_method("count_of"):
			return int(inv.call("count_of", id)) > 0
	return false

## UI 只读快照：不要把 _owned 的引用直接交出去，否则菜单误 append 会污染存档。
func owned_tools() -> Array:
	return _owned.duplicate()

## UI 详情用：返回 TOOL_DEFS 的副本；未知 id 返回空字典，不伪造数值。
func tool_def(id: String) -> Dictionary:
	var d: Dictionary = TOOL_DEFS.get(id, {})
	return d.duplicate(true)

## 制作清单用：整张表的深拷贝。UI 只读，避免把 const 字典的引用交出去。
func all_tool_defs() -> Dictionary:
	return TOOL_DEFS.duplicate(true)

## 当前背包上限（由已拥有的行囊推导，不读 inventory 的内部值）。
func bag_capacity() -> int:
	if _owned.has("big_backpack"):
		return BIG_BACKPACK_CAPACITY
	if _owned.has("backpack"):
		return BACKPACK_CAPACITY
	return BASE_BAG_CAPACITY

## 角色页拆容量用：基础 20，行囊/大行囊只提供差额。
func bag_capacity_base() -> int:
	return BASE_BAG_CAPACITY

## 当前穿在背上的那一件：大行囊优先，其次小行囊，空手返回 ""。
func equipped_backpack() -> String:
	if _owned.has("big_backpack"):
		return "big_backpack"
	if _owned.has("backpack"):
		return "backpack"
	return ""

## 已拥有返回 false（契约 §3）；未知 id 也返回 false，不往背包/存档里塞脏数据
func add_tool(id: String) -> bool:
	if not TOOL_DEFS.has(id):
		return false
	var def: Dictionary = TOOL_DEFS[id]
	# 容器/随身道具不进 _owned：调试发放也走背包，免得出现「背包里有、装备栏也有」两套账。
	if bool(def.get("bag_item", false)):
		var bag := _inventory()
		if bag == null or not bag.has_method("add"):
			return false
		var got := int(bag.call("add", id, 1))
		if got > 0:
			changed.emit(equipped)
			return true
		return false
	if _owned.has(id):
		return false
	_owned.append(id)
	# 直接发放也得真的起作用：debug 给道具 / 读档补发走的都是这条路，
	# 只记进 _owned 而不扩容量，玩家会拿到一个「有行囊但装不下」的假状态。
	if id == "backpack":
		_expand_bag()
	elif id == "big_backpack":
		_expand_bag(BIG_BACKPACK_CAPACITY)
	changed.emit(equipped)
	return true

## 传 "" 表示空手。未拥有的工具不装备（否则存档读回来会出现「拿着没做出来的斧头」）
func equip(id: String) -> void:
	if id != "" and not _owned.has(id):
		_emit_notice("还没做出%s" % _tool_name(id))
		return
	# 行囊是可造物但不是装备：它没有手部几何，也不参与 T 键循环。
	# 不在这里挡住的话，equip("backpack") 会让 equipped 变成一件"看不见也切不出去"的
	# 状态（CYCLE_ORDER 里没有它，T 键只能跳到 ring 里已有项，可能永远离开不了它）。
	if id != "" and not _is_equippable(id):
		_emit_notice("%s不是拿在手上的东西" % _tool_name(id))
		return
	if id == equipped:
		return
	# 切换不打断动作：挥砍进行中换工具时，手部根会被重建，Tween 随之作废。
	# 记下这一击还剩多少，重建后把动作续上，玩家看到的是「换了把家伙继续砍」，
	# 而不是手举到一半突然僵住。攻击冷却 _atk_cd 本来就不重置，这里只补视觉。
	var swing_left := _swing_until - Time.get_ticks_msec()
	equipped = id
	_refresh_gear()
	# 第三人称武器跟手重建；签名里带 equipped，这里会真正重挂
	_refresh_player_gear()
	_start_equip_motion()
	_play("equip")
	if swing_left > 60 and _is_first_person():
		# 换工具时续的是「剩余时间」，不是重开一整套动作；
		# 否则半空换斧会把已经挥掉的 0.2 s 又补回来。
		play_action(_current_action, float(swing_left) / 1000.0)
	changed.emit(equipped)

## 能拿在手上、会出手部几何、会进 T 键循环的东西
func _is_equippable(id: String) -> bool:
	var def: Dictionary = TOOL_DEFS.get(id, {})
	return bool(def.get("equip", true))


# ---------------------------------------------------------------- 护甲
## 这件东西是不是护甲（有 slot 字段就是）
func is_armor(id: String) -> bool:
	return TOOL_DEFS.has(id) and (TOOL_DEFS[id] as Dictionary).has("slot")

## 某一位上「正在穿」的那件：已拥有里护甲值最高的，没有就返回 ""。
## 不做手动穿脱：护甲和行囊一样是拥有即生效，省掉一套拖拽/点击的 UI，
## 也就不会出现「库存里有甲却没穿上」的隐形坑。
func armor_piece(slot: String) -> String:
	var best := ""
	var best_v := -1.0
	for id in _owned:
		var d: Dictionary = TOOL_DEFS.get(String(id), {})
		if String(d.get("slot", "")) != slot:
			continue
		var v := float(d.get("armor", 0.0))
		if v > best_v:
			best_v = v
			best = String(id)
	return best

## 七位的护甲值合计 + 套装加成（1 件/位，同件不叠加）
func armor_total() -> float:
	var t := 0.0
	for slot in ARMOR_SLOTS:
		var id := armor_piece(slot)
		if id != "":
			t += float((TOOL_DEFS[id] as Dictionary).get("armor", 0.0))
	t += _armor_set_bonus()
	return t

## 七位是否同档：全都有甲且前缀一致时返回该档，否则 ""。角色页据此显示「套装」。
## 旧档兼容（legacy full set）：头/身/肩/臂/腰/腿六位同档、feet 为空时也返回该档——
## 2026-12-15 拆出鞋槽之前的老存档没有鞋 ID，不能让玩家读档后凭空掉一档套装加成。
## 一旦装上鞋，就按严格 7/7 规则判定。
func armor_set_tier() -> String:
	var tier := ""
	for slot in ARMOR_SLOTS:
		var id := armor_piece(slot)
		if id == "":
			# 只有 feet 允许缺：缺鞋 = 旧档整套（六位同档）仍算套装
			if slot == "feet":
				continue
			return ""
		var t := String(id).split("_")[0]
		if tier == "":
			tier = t
		elif tier != t:
			return ""
	return tier

## 当前套装是不是「旧档整套」（六位同档但没鞋）。UI 用它标注加成来源。
func armor_set_legacy() -> bool:
	if armor_piece("feet") != "":
		return false
	return armor_set_tier() != ""

func _armor_set_bonus() -> float:
	var tier := armor_set_tier()
	if tier == "":
		return 0.0
	return float(ARMOR_SET_BONUS.get(tier, 0.0))

## 套装加成的护甲点数（角色页要显示「加成了多少」，不是只写「已生效」）
func armor_set_bonus() -> float:
	return _armor_set_bonus()

## 当前穿戴汇总 {slot: id}：给模型/预览一次性刷全身甲用（缺位不写进去）
func armor_loadout() -> Dictionary:
	var d := {}
	for slot in ARMOR_SLOTS:
		var id := armor_piece(slot)
		if id != "":
			d[slot] = id
	return d

## 战斗减伤系数 0..1：A/(A+K)。护甲为 0 时返回 0，调用方不用自己判空。
func armor_reduction() -> float:
	var a := armor_total()
	if a <= 0.0:
		return 0.0
	return a / (a + ARMOR_K)

## 空手 1.0 / 石斧 2.4 / 长矛 1.3
func chop_multiplier() -> float:
	if equipped == "":
		return BASE_CHOP
	var def: Dictionary = TOOL_DEFS.get(equipped, {})
	return float(def.get("chop", BASE_CHOP))

## 当前武器的近战伤害：空手 1 / 石斧 3 / 长矛 5 / 火把 1
func attack_damage() -> float:
	if equipped == "":
		return BASE_DAMAGE
	var def: Dictionary = TOOL_DEFS.get(equipped, {})
	return float(def.get("damage", BASE_DAMAGE))

## 当前武器的近战判定距离（米）。没有 reach 字段的斧/镐/火把用全局默认。
func attack_reach() -> float:
	if equipped == "":
		return ATTACK_REACH
	return attack_reach_for(equipped)

func attack_reach_for(id: String) -> float:
	var def: Dictionary = TOOL_DEFS.get(id, {})
	return float(def.get("reach", ATTACK_REACH))

## 当前武器的攻击间隔（秒）。没有 attack_cd 字段的工具用全局默认。
func attack_cooldown() -> float:
	if equipped == "":
		return ATTACK_CD
	return attack_cooldown_for(equipped)

func attack_cooldown_for(id: String) -> float:
	var def: Dictionary = TOOL_DEFS.get(id, {})
	return float(def.get("attack_cd", ATTACK_CD))

## 采矿读条倍率：只有镐有 "mine" 字段。空手/斧/矛返回 0，
## 采集物据此判定「没有采矿工具」；镐返回 1.0/1.5，读条按它缩短。
func mine_multiplier() -> float:
	if equipped == "":
		return 0.0
	var def: Dictionary = TOOL_DEFS.get(equipped, {})
	return float(def.get("mine", 0.0))

## 工具族：动作表按族共用，避免每加一把铁/黑曜石工具就复制三份动作参数。
func tool_family(id: String) -> String:
	if _is_axe(id):
		return "axe"
	if _is_pickaxe(id):
		return "pick"
	if id == "spear" or id == "iron_spear" or id == "obsidian_spear":
		return "spear"
	if id == "torch":
		return "torch"
	return "hand"

## 公开给测试/UI：某个工具执行某个动作时的视觉时长与动作种类。
func action_kind_for(id: String, action: String) -> String:
	var prof := _action_profile(id, action)
	return String(prof.get("kind", "swing"))

func action_time_for(id: String, action: String) -> float:
	var prof := _action_profile(id, action)
	return float(prof.get("time", 0.30))

func _action_profile(id: String, action: String) -> Dictionary:
	var fam := tool_family(id)
	var table: Dictionary = ACTION_TABLE.get(fam, ACTION_TABLE["hand"])
	var fallback: Dictionary = (table.get("attack") as Dictionary)
	return (table.get(action, fallback) as Dictionary).duplicate()

## 第一人称/第三人称共用的动作入口。duration<=0 时取动作表里的默认时长。
## 攻击、砍树、挖矿、采集都用它；同一时刻只允许一个 Tween。
func play_action(action: String, duration: float = -1.0) -> void:
	var prof := _action_profile(equipped, action)
	var total := duration if duration > 0.0 else float(prof.get("time", 0.30))
	_current_action = action
	_swing_until = Time.get_ticks_msec() + int(total * 1000.0)
	_swing_player_model(total)
	if not _is_first_person():
		return
	if _hand_root == null or not is_instance_valid(_hand_root):
		return
	# 每次起手都从精确静止位姿开始，连续点击不会让角度/位置累积漂移。
	_kill_attack_motion()
	_swing_phase = 0.0
	_apply_mc_swing()
	var t := create_tween()
	t.tween_method(Callable(self, "_set_swing_phase"), 0.0, 1.0, total)
	_attack_tween = t

## MC 挥动相位驱动：0 起手、1 收势。tween 线性推 s，曲线本身由 sin 项负责。
func _set_swing_phase(s: float) -> void:
	_swing_phase = clampf(s, 0.0, 1.0)
	_apply_mc_swing()

## 公开给逐相位截图/测试：停掉当前挥动 Tween，手动把相位钉在 s。
func set_mc_swing_phase(s: float) -> void:
	if _attack_tween != null:
		if _attack_tween.is_valid():
			_attack_tween.kill()
		_attack_tween = null
	_swing_phase = clampf(s, 0.0, 1.0)
	_apply_mc_swing()

## MC `ItemInHandRenderer` 右臂、普通物品 fallback 的平移 + applySwingOffset。
## 这里把手部根（手）作为旋转原点；工具几何仍挂在它下面，等于原版先平移手再转。
func _apply_mc_swing() -> void:
	if _hand_root == null or not is_instance_valid(_hand_root):
		return
	var s := _swing_phase
	var f := sin(s * s * PI)
	var g := sin(sqrt(s) * PI)
	var h := sin(sqrt(s) * TAU)
	var j := sin(s * PI)
	# 原版是 translate(i*n, m, fxxx)，i=1（右手）。
	var off := Vector3(-0.4 * g, 0.2 * h, -0.2 * j) * MC_SWING_TRANSLATE_SCALE
	var equip_y := MC_EQUIP_DROP * _equip_progress
	_hand_root.position = _hand_rest_pos + off + Vector3(0.0, equip_y, 0.0)
	# 原版旋转顺序：Y(45+f*-20) → Z(g*-20) → X(g*-80) → Y(-45)。
	var ay := (45.0 + f * -20.0) * MC_SWING_ANGLE_SCALE
	var az := (g * -20.0) * MC_SWING_ANGLE_SCALE
	var ax := (g * -80.0) * MC_SWING_ANGLE_SCALE
	var ay2 := -45.0 * MC_SWING_ANGLE_SCALE
	var swing_b := Basis(Vector3(0, 1, 0), deg_to_rad(ay))
	swing_b = swing_b * Basis(Vector3(0, 0, 1), deg_to_rad(az))
	swing_b = swing_b * Basis(Vector3(1, 0, 0), deg_to_rad(ax))
	swing_b = swing_b * Basis(Vector3(0, 1, 0), deg_to_rad(ay2))
	_hand_root.basis = swing_b * _hand_rest_basis

## 换手落手：MC applyEquipOffset 的 -0.6 y 位移，0.15 s 抬回。
func _start_equip_motion() -> void:
	if _equip_tween != null:
		if _equip_tween.is_valid():
			_equip_tween.kill()
		_equip_tween = null
	if _hand_root == null or not is_instance_valid(_hand_root):
		return
	_equip_progress = 1.0
	_apply_mc_swing()
	var t := create_tween()
	t.tween_method(Callable(self, "_set_equip_progress"), 1.0, 0.0, MC_EQUIP_TIME)
	_equip_tween = t

func _set_equip_progress(p: float) -> void:
	_equip_progress = clampf(p, 0.0, 1.0)
	_apply_mc_swing()

## 按住采集的循环驱动：harvestable.gd 每帧调 true，松手/走远/采完调 false。
## 镐挖矿用 "mine"（0.30 s 一次）；徒手/摘果用 "gather"（0.30 s）。
## 循环周期 = 动作时长本身，保证每次动作完整回到静止位再起下一次。
func set_hold_action(active: bool, kind: String = "mine") -> void:
	if not active:
		if _hold_action_active:
			_hold_action_active = false
			_hold_action_kind = ""
			_kill_attack_motion()
		return
	if kind == "mine" and not _is_pickaxe(equipped):
		kind = "gather"
	if not _hold_action_active or _hold_action_kind != kind:
		_hold_action_active = true
		_hold_action_kind = kind
		_hold_action_next = 0
	_tick_hold_action()

## 按住采集的时钟。harvestable 每帧会调 set_hold_action(true)，
## 同时 Tools 自己也兜底推进，避免某一帧上游没调就停住。
func _tick_hold_action() -> void:
	if not _hold_action_active:
		return
	if _hold_action_kind == "mine" and not _is_pickaxe(equipped):
		_hold_action_kind = "gather"
	var now := Time.get_ticks_msec()
	if now < _hold_action_next:
		return
	var total := action_time_for(equipped, _hold_action_kind)
	play_action(_hold_action_kind, total)
	_hold_action_next = now + int(total * 1000.0)

func torch_lit() -> bool:
	return equipped == "torch"

## 数字键 2/3 的「同类里最好的一把」：做了铁斧/铁矛之后，玩家按 2/3
## 还切回石器会以为升级没生效。没做铁器时仍回到石斧/长矛（未拥有由 equip 提示）。
func _best_axe_id() -> String:
	return "iron_axe" if _owned.has("iron_axe") else "stone_axe"

func _best_spear_id() -> String:
	if _owned.has("obsidian_spear"):
		return "obsidian_spear"
	return "iron_spear" if _owned.has("iron_spear") else "spear"

func _best_pickaxe_id() -> String:
	if _owned.has("obsidian_pickaxe"):
		return "obsidian_pickaxe"
	return "iron_pickaxe" if _owned.has("iron_pickaxe") else "stone_pickaxe"

## 判断「手上这把是不是斧」：砍树门槛只看能力，不写死 stone_axe。
## 铁斧砍树时若仍走石斧字符串判断，升级后反而砍不了树 —— 这是最容易漏的一处。
func _is_axe(id: String) -> bool:
	return id == "stone_axe" or id == "iron_axe"

func _is_pickaxe(id: String) -> bool:
	return id == "stone_pickaxe" or id == "iron_pickaxe" or id == "obsidian_pickaxe"

## 旧版粗分类，只给旧测试/截图脚本兼容用；真实动作由 play_action() 的 kind 决定：
## 斧攻击 sweep、镐攻击 pick_stab、矛 thrust，镐挖矿 mine、采集 gather。
func _attack_motion_kind() -> String:
	if equipped == "spear" or equipped == "iron_spear" or equipped == "obsidian_spear":
		return "thrust"
	if _is_pickaxe(equipped):
		return "pick"
	if _is_axe(equipped):
		return "chop"
	return "swing"

func _tool_name(id: String) -> String:
	var def: Dictionary = TOOL_DEFS.get(id, {})
	return String(def.get("name", id))

## T 键循环：空手 → 石斧 → 火把 → 长矛 → 空手，只在已拥有的工具里跳。
## 环里必须显式包含空手：只按 CYCLE_ORDER 取模的话，工具集齐后会永远
## 在三件工具之间打转，再也回不到空手（第一版就是这么错的）。
func cycle() -> void:
	var ring: Array = [""]
	for id in CYCLE_ORDER:
		if _owned.has(id):
			ring.append(id)
	if ring.size() <= 1:
		_emit_notice("还没有任何工具")
		return
	var idx := ring.find(equipped)
	var next := String(ring[0]) if idx < 0 else String(ring[(idx + 1) % ring.size()])
	equip(next)

# ---------------------------------------------------------------- 输入
func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo:
			# 1–4 直接切空手/斧/矛/火把：比 T 循环少按几下，也方便打起来时盲切。
			# 未拥有的工具由 equip() 统一提示，不在这里重复判。
			match k.physical_keycode:
				KEY_1:
					equip("")
				KEY_2:
					equip(_best_axe_id())
				KEY_3:
					equip(_best_spear_id())
				KEY_4:
					equip("torch")
				KEY_5:
					equip(_best_pickaxe_id())
				KEY_T:
					cycle()
				_:
					return
			get_viewport().set_input_as_handled()
		return
	if not (event is InputEventMouseButton):
		return
	var mb := event as InputEventMouseButton
	# 左键先判生物、再判树（契约 §11 的砍树行为不变）。
	# 只在真的命中/真的挡下来时才消费这次点击，
	# 否则会把 interactor 的 E/左键交互也一起吃掉。
	if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
		_try_attack()

## 每割掉一株草掉一颗「草籽」的概率。6% → 一次割草（最多 10 株）期望 0.6 颗：
## 稀少、经常空手，但草到处都有所以总量够用（2026-12-04 用户口径：鸡肋、掉落稀少、
## 属于额外玩法）。
const GRASS_SEED_P := 0.06

## 割草（BIOME_VEG §3.2）：把落点附近 2.4 m 内的短草清掉。
## 2026-12-04 用户口径「草作为一种常见资源来获得」：割草不再空手 —— 按株数掷
## GRASS_SEED_P 掉「草籽」，进背包走 inventory.add（返回实际接收量，背包满就是 0）。
## 返回是否真的清到——清到才提示，没草时不吭声（否则对着空地也弹"割草"很吵）。
func _try_clear_grass(at: Vector3) -> bool:
	var wg := get_tree().get_first_node_in_group(&"world_gen")
	if wg == null or not wg.has_method("clear_grass_at"):
		return false
	var n: int = int(wg.call("clear_grass_at", at, 2.4, 10))
	if n <= 0:
		return false
	var seeds := 0
	for i in range(n):
		if randf() < GRASS_SEED_P:
			seeds += 1
	if seeds > 0:
		var inv := _inventory()
		if inv != null and inv.has_method("add"):
			seeds = int(inv.call("add", "grass_seed", seeds))
	if seeds > 0:
		_emit_notice("割草时捡到 %d 颗草籽" % seeds)
	else:
		_emit_notice("割掉了一片草")
	return true

func _try_attack() -> void:
	var iso := _iso_camera()
	if iso == null or not iso.has_method("aim_point") or not iso.has_method("screen_ray"):
		return
	var ray: Array = iso.call("screen_ray", iso.call("aim_point"))
	if ray.size() < 2:
		return
	var from: Vector3 = ray[0]
	var dir: Vector3 = ray[1]
	if dir.length_squared() < 0.0001:
		return
	var vp := get_viewport()
	if vp == null:
		return
	var space := vp.world_3d.direct_space_state
	if space == null:
		return
	var q := PhysicsRayQueryParameters3D.create(from, from + dir.normalized() * CHOP_REACH)
	q.collide_with_bodies = true
	q.collide_with_areas = false
	# 层 1 = 地形/树/建筑，层 4 = 生物（creature.gd 的 LAYER）。
	# 只查 1 的话射线会直接穿过动物，左键永远打不到东西。
	q.collision_mask = 1 | 4
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		# 射线同不到东西（对着天空/远处的空）：落点按视野前方 2.2 m 兜底，
			# 这样"低头割脚边的草"不用非得把准星压在草上——草没有碰撞体，压不住。
		# 空挥/割草：用「采集」的向前够—回拉，而不是攻击的横扫。
		play_action("gather")
		_try_clear_grass(from + dir.normalized() * 2.2)
		return
	# ---- 生物优先：没打中生物才落到砍树逻辑
	var beast := _find_group_ancestor(hit["collider"], &"creature")
	if beast != null:
		var p := _player()
		if p == null:
			return
		if p.global_position.distance_to((beast as Node3D).global_position) > attack_reach():
			return
		vp.set_input_as_handled()
		if _atk_cd > 0.0:
			return
		_atk_cd = attack_cooldown()
		play_action("attack")
		_play("chop", (beast as Node3D).global_position)
		if beast.has_method("hurt"):
			beast.call("hurt", attack_damage(), p.global_position)
		return
	var tree := _find_group_ancestor(hit["collider"], &"tree")
	if tree == null:
		# 没打到生物、也没打到树 ⇒ 这次左键是"对着地面"：割一片短草。
		# 草只负责清（不掉落），纤维要从独立高草上采——这是两件不同的事。
		play_action("gather")
		# 对着空地挥一下：只有风声（挥空），没有撞击声
		_play("swing")
		_try_clear_grass(hit["position"])
		return
	# 命中树就算「点中树了」，下面的拒绝都要消费点击：否则同一帧
	# interactor 会把这次左键当成「交互」再走一遍，行为不可预期。
	vp.set_input_as_handled()
	if not _is_axe(equipped):
		_emit_notice("需要斧")
		play_action("attack")
		_play("swing")
		return
	play_action("wood")
	var hp := float(tree.get_meta(&"chop_hp", 3.0))
	hp -= chop_multiplier()
	tree.set_meta(&"chop_hp", hp)
	var tree_pos: Vector3 = (tree as Node3D).global_position
	_play("chop", tree_pos)
	# 命中反馈：树身抖一下。原来每砍一下只有音效，画面纹丝不动，
	# 玩家分不清「砍中了但没倒」和「压根没砍中」。
	_hit_feedback(tree as Node3D)
	if hp > 0.0:
		return
	_fell_tree(tree, tree_pos)

## 命中抖动：只脉冲缩放，0.16 s 内回到原值。
## Tween 绑在被击节点上（n.create_tween），树倒下被 free 时动画自动作废，
## 不会留下指向已释放对象的 Tween。同一棵树连击时不叠加。
func _hit_feedback(n: Node3D) -> void:
	if n == null or not is_instance_valid(n) or n.has_meta(&"hit_shaking"):
		return
	n.set_meta(&"hit_shaking", true)
	var base: Vector3 = n.scale
	var t := n.create_tween()
	t.tween_property(n, "scale", base * Vector3(1.05, 0.95, 1.05), 0.06)
	t.tween_property(n, "scale", base, 0.10)
	t.finished.connect(_clear_hit_flag.bind(n))

func _clear_hit_flag(n: Node3D) -> void:
	if is_instance_valid(n) and n.has_meta(&"hit_shaking"):
		n.remove_meta(&"hit_shaking")

## 砍倒一棵树掉落多少木头。棚屋要 8 根、工作台要 6 根，一棵树给 2 根的话
## 造一座棚屋要砍 4 棵 —— 节奏慢到玩家会以为砍树没生效。
const WOOD_PER_TREE := 3

## 树倒：给木头、放音效、销毁节点。木头是「砍倒才给」，不是每砍一下就给。
func _fell_tree(tree: Node, tree_pos: Vector3) -> void:
	var inv := _inventory()
	var got := 0
	if inv != null and inv.has_method("add"):
		got = int(inv.call("add", "wood", WOOD_PER_TREE))
	# 阈值必须跟着产量走：写死 2 的话，背包只剩 1~2 格时 add() 返回 2 会被
	# 当成「没拿到」，白砍一棵树。
	if got < WOOD_PER_TREE:
		_emit_notice("背包放不下木头了")
	else:
		# 砍倒这件事必须说出来：树是「砍倒才给木头」，不报数的话
		# 玩家只看到树没了，不知道背包里多了几根。
		_emit_notice("树倒了 · 木 +%d" % got)
	if is_instance_valid(tree):
		# 树由 world_gen 创建，再生也交给它：保留节点、隐藏并关碰撞，
		# TREE_REGROW_TIME 后原地长回来。没有 world_gen 时才退回直接销毁。
		var wg := get_tree().get_first_node_in_group(&"world_gen")
		var handed := false
		if wg != null and wg.has_method("fell_tree"):
			handed = bool(wg.call("fell_tree", tree))
		if not handed:
			tree.queue_free()

## 射线命中 → 向上找指定组的祖先（树的可碰撞体是树节点的子节点 StaticBody3D）
func _find_group_ancestor(hit: Variant, group: StringName) -> Node:
	var n := hit as Node
	while n != null:
		if n.is_in_group(group):
			return n
		n = n.get_parent()
	return null

# ---------------------------------------------------------------- 制作
## 检查材料 → 扣材料 → 入库 → 推任务。失败不亏材料（中途被别的系统抢走会退回去）。
##
## 判定顺序是刻意的：工作台 → 已拥有 → 材料。
## 把 bench 放在材料之前，是为了让「你离工作台太远」这个更根本的原因先说出来 ——
## 否则站得远远的又没木头，玩家拿到的提示是「材料不足」，跑去砍了木头回来
## 还是做不出来，白跑一趟才知道是要找工作台。
func craft(id: String) -> bool:
	if not TOOL_DEFS.has(id):
		return false
	var def: Dictionary = TOOL_DEFS[id]
	var consumable := bool(def.get("consumable", false))
	var bag_item := bool(def.get("bag_item", false))
	# 耗材/随身道具不查「已拥有」：绳子要做 5 根，容器可以补第二个；
	# 进 _owned 就等于只能做一个，背包里也永远看不到第二件。
	if not consumable and not bag_item and _owned.has(id):
		_emit_notice("已经有%s了" % _tool_name(id))
		return false
	# 升级件的硬前置：大行囊必须先有行囊。提示放在工作台/材料之前，
	# 否则玩家会先跑去凑兽皮，回来才被告知“还缺前置”。
	var req := String(def.get("requires", ""))
	if req != "" and not _owned.has(req):
		_emit_notice("需要先做%s" % _tool_name(req))
		return false
	if bool(def.get("bench", false)) and not _near_workbench():
		# 注意这里**不扣材料**：先扣再判会让玩家在原地反复点、材料凭空消失
		_emit_notice("需要靠近工作台")
		return false
	var inv := _inventory()
	if inv == null or not inv.has_method("count_of") or not inv.has_method("take"):
		return false
	var cost: Dictionary = def["cost"]
	for k in cost:
		if int(inv.call("count_of", k)) < int(cost[k]):
			_emit_notice("材料不足")
			return false
	var paid := {}
	for k in cost:
		var want := int(cost[k])
		var got := int(inv.call("take", k, want))
		paid[k] = got
		if got < want:
			if inv.has_method("add"):
				for kk in paid:
					inv.call("add", kk, int(paid[kk]))
			_emit_notice("材料不足")
			return false
	_play("craft")
	# 随身道具（兽皮袋/陶罐）走到这里就结束：产物进背包，不写 _owned、不碰 equipped。
	# 背包满时把材料退回去，避免「花了皮和纤维但东西没拿到」。
	if bag_item:
		var got := 0
		if inv.has_method("add"):
			got = int(inv.call("add", id, 1))
		if got <= 0:
			if inv.has_method("add"):
				for kk in paid:
					inv.call("add", kk, int(paid[kk]))
			_emit_notice("背包已满")
			return false
		changed.emit(equipped)
		_emit_notice("做好了%s · 放进背包" % _tool_name(id))
		return true
	# 耗材走到这里就结束：产物进背包、不写 _owned、不碰 equipped。
	# 这一步必须**在** _owned.append 之前分开，否则绳子做一根就永久占住 id。
	if consumable:
		if inv.has_method("add"):
			inv.call("add", id, 1)
		changed.emit(equipped)
		_emit_notice("做好了%s" % _tool_name(id))
		return true
	_owned.append(id)
	# 行囊不是装备：它把负重上限从 20 提到 30。
	# 放在自动装备之前、并且提前 return 掉装备分支，否则「空手时织行囊」
	# 会把 equipped 设成 "backpack"，手部几何与 T 键循环都会乱。
	if id == "backpack":
		_expand_bag(BACKPACK_CAPACITY)
		changed.emit(equipped)
		_emit_notice("行囊织好了，负重上限 %d" % BACKPACK_CAPACITY)
		return true
	if id == "big_backpack":
		_expand_bag(BIG_BACKPACK_CAPACITY)
		changed.emit(equipped)
		_emit_notice("大行囊做好了，负重上限 %d" % BIG_BACKPACK_CAPACITY)
		return true
	# 造出来就上手（2026-11-24 扩到**全部**手持件）：原来只在空手或
	# 「同类石→铁升级」时才自动装备，于是手上拿着火把做石斧，做完还得自己按 2，
	# 玩家看着「制作了石斧」的提示去砍树，结果仍是火把 1.0 倍速。
	# 制作本身就是一次明确的操作，做完直接把新家伙塞进手里最省事；
	# 容器/耗材（行囊、陶罐、绳子、热石）不进口手循环，保持原样。
	if _is_equippable(id):
		equipped = id
		_refresh_gear()
		# 造出来即上手：第三人称也立刻换上新家伙，不等 0.5 s 的低频重试
		_refresh_player_gear()
	# 契约 §5：石斧推进新手斧；铁斧推进冶炼链的最后一步
	if id == "stone_axe":
		_quest_notify("axe_crafted")
	if id == "iron_axe":
		_quest_notify("iron_axe_crafted")
	changed.emit(equipped)
	_emit_notice("制作了%s · 已上手" % _tool_name(id) if equipped == id
			else "制作了%s" % _tool_name(id))
	return true

# ---------------------------------------------------------------- 手部与光照
## 切装备时整体重建：三件工具形状完全不同，做「显隐 + 换材质」反而要三份节点常驻
func _refresh_gear() -> void:
	_drop_gear()
	if equipped == "":
		return
	if equipped == "torch":
		_mount_torch()
	_ensure_attach()
	if _attach == null:
		# 没有第一人称相机（headless 验证 / 世界还没生成完）：静默跳过，状态照常成立
		return
	var root := Node3D.new()
	root.name = "ToolHand"
	root.position = HAND_POS
	root.scale = Vector3.ONE * HAND_SCALE
	# 整体歪一点：正对镜头的盒子一眼就是「贴片」，斜着才像被手握着的。
	# 件型差异（长矛前倾、火把微立）在 HAND_MOUNT 里，不再散在这里。
	root.rotation_degrees = HAND_ROOT_ROT
	_attach.add_child(root)
	_hand_rest_pos = root.position
	_hand_rest_rot = root.rotation_degrees
	_hand_rest_basis = root.basis
	_hand_root = root
	_build_first_person_hand(root, equipped)
	_swing_phase = 0.0
	_equip_progress = 0.0
	if _mount_tool_model(root, equipped):
		return
	# 资源缺失兜底：程序化几何同样套 HAND_MOUNT，保证兜底件和 GLB 的握姿一致
	var fb := Node3D.new()
	fb.name = "ToolFallback"
	fb.scale = Vector3.ONE * TOOL_SCALE
	var m: Dictionary = HAND_MOUNT.get(equipped, HAND_MOUNT_DEFAULT)
	fb.rotation_degrees = m.rot
	fb.position = m.pos
	root.add_child(fb)
	_build_fallback(fb, equipped)

## 第一人称手臂。拳头的局部 Y 与工具柄对齐，前臂朝屏幕右下伸；
## 整条手臂挂在 ToolHand 下，所以 MC 挥动、换手落手都会带着它一起走。
func _build_first_person_hand(root: Node3D, id: String) -> void:
	var m: Dictionary = HAND_MOUNT.get(id, HAND_MOUNT_DEFAULT)
	var mount_pos: Vector3 = m["pos"]
	var mount_rot: Vector3 = m["rot"]
	var skin := _mat_solid(ARM_SKIN)
	var skin_dark := _mat_solid(ARM_SKIN_DARK)
	var sleeve := _mat_solid(ARM_SLEEVE)
	var cuff := _mat_solid(ARM_CUFF)
	# 握点：与工具 GLB 共用同一个 mount，掌心正好落在柄的原点。
	var grip := Node3D.new()
	grip.name = "ToolGrip"
	grip.position = mount_pos
	grip.rotation_degrees = mount_rot
	grip.scale = Vector3.ONE * (1.0 / HAND_SCALE)
	root.add_child(grip)
	_meter_box(grip, Vector3(0.110, 0.105, 0.110), Vector3.ZERO, skin)
	_meter_box(grip, Vector3(0.094, 0.078, 0.094), Vector3(0.0, -0.020, -0.008), skin_dark)
	# 简化握持手：只保留一整块拳头，不再做独立指节和拇指，低多边形下更干净。
	# 前臂单独建在 root 下，方向固定在屏幕右下，不随工具柄的朝向扭。
	var arm := Node3D.new()
	arm.name = "FirstPersonArm"
	arm.position = mount_pos
	arm.basis = Basis.looking_at(ARM_DIR.normalized(), Vector3.UP)
	arm.scale = Vector3.ONE * (1.0 / HAND_SCALE)
	root.add_child(arm)
	_meter_box(arm, Vector3(0.115, 0.115, 0.270), Vector3(0.0, 0.0, -0.135), skin)
	_meter_box(arm, Vector3(0.128, 0.128, 0.020), Vector3(0.0, 0.0, -0.215), cuff)
	# 袖口只留一小截布边，避免长长的布袖在斜握时读成另一块木板。
	_meter_box(arm, Vector3(0.130, 0.130, 0.040), Vector3(0.0, 0.0, -0.285), sleeve)

## 程序化兜底件。正常流程走不到这里——九件工具都有 GLB；
## 留着是为了 headless 验证和资产没导入时手上不至于空空如也。
func _build_fallback(root: Node3D, id: String) -> void:
	match id:
		"stone_axe":
			_build_axe(root, false)
		"iron_axe":
			_build_axe(root, true)
		"stone_pickaxe":
			_build_pickaxe(root, false)
		"iron_pickaxe":
			_build_pickaxe(root, true)
		"obsidian_pickaxe":
			_build_pickaxe(root, true, true)
		"torch":
			_build_torch(root)
		"spear":
			_build_spear(root, false)
		"iron_spear":
			_build_spear(root, true)
		"obsidian_spear":
			_build_spear(root, true, true)

func _drop_gear() -> void:
	_kill_attack_motion()
	if _equip_tween != null:
		if _equip_tween.is_valid():
			_equip_tween.kill()
		_equip_tween = null
	_equip_progress = 0.0
	_detach_free(_hand_root)
	_hand_root = null
	_detach_free(_torch_light)
	_torch_light = null

## 切装备/退出第一人称时先停 Tween：手部根马上要被 free，
## 让 Tween 继续持有它会报「目标已释放」。
func _kill_attack_motion() -> void:
	if _attack_tween != null:
		if _attack_tween.is_valid():
			_attack_tween.kill()
		_attack_tween = null
	# 中途停下也要把姿态收回静止位（若正在换手，保留落手位移），
	# 否则切回第一人称会看到半挥的手。
	if _hand_root != null and is_instance_valid(_hand_root):
		_swing_phase = 0.0
		_apply_mc_swing()

## 兼容旧测试/旧截图脚本的入口：默认攻击动作。
func _begin_attack_motion() -> void:
	play_action("attack")

## 把真实尺寸的工具 GLB 挂到手部根下。手部根整体缩了 HAND_SCALE，
## 所以模型子节点要先放大 1/HAND_SCALE，最终才是米制尺寸；
## 顶点色是模型唯一颜色来源，导入后必须显式打开，否则会读成灰白。
func _mount_tool_model(root: Node3D, id: String) -> bool:
	if not TOOL_MODELS.has(id):
		return false
	var path := "%s/%s.glb" % [CRAFT_DIR, String(TOOL_MODELS[id])]
	if not ResourceLoader.exists(path):
		return false
	var packed := load(path) as PackedScene
	if packed == null:
		return false
	var inst := packed.instantiate() as Node3D
	if inst == null:
		return false
	inst.name = "ToolModel"
	inst.scale = Vector3.ONE * (TOOL_SCALE / HAND_SCALE)
	# 握点/朝向统一查表：长矛前倾 38°、横摆 22°，否则 1.4 m 的矛身会顶出屏幕；
	# 短件用默认零姿态，由手部根那层统一给斜握角。
	var m: Dictionary = HAND_MOUNT.get(id, HAND_MOUNT_DEFAULT)
	inst.rotation_degrees = m.rot
	inst.position = m.pos
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = false
	mat.roughness = 0.9
	mat.metallic = 0.0
	mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	# 低多边形工具 GLB 有单面片（斧刃、镐尖尤其明显）。默认 CULL_BACK 在
	# 转到背面时会剔掉整块面，读成“透视/空心”；手持件统一双面渲染。
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	for node in inst.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		# 火把的火焰在 GLB 里是独立节点 TorchFlame，只有它给自发光。
		# 整支共用一个顶点色材质的话火苗不会亮，夜里就只剩一根橙棍子。
		if id == "torch" and String(mi.name).contains("Flame"):
			var fm := StandardMaterial3D.new()
			fm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			fm.albedo_color = Color(1.0, 0.66, 0.20)
			fm.emission_enabled = true
			fm.emission = Color(1.0, 0.58, 0.18)
			fm.emission_energy_multiplier = 5.0
			fm.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
			mi.material_override = fm
	root.add_child(inst)
	return true

## 把已拥有的容器/护甲做成玩家身上的可见件。没有 PlayerModel（headless）时静默跳过；
## 模型统一用顶点色材质，避免 GLB 在 Godot 里读成灰白。
## 护甲两条路：新素体（simple_survivor）自带六段甲片 → apply_loadout() 显隐+换档；
## 旧 GLB 模型没有这个接口，保持「实机不挂甲」（角色页预览仍由 PlayerGear 画）。
func _refresh_player_gear() -> void:
	var p := _player()
	if p == null:
		return
	var model := p.get_node_or_null("PlayerModel") as Node3D
	if model == null:
		return
	var sig := ""
	if _owned.has("big_backpack"):
		sig += "B"
	elif _owned.has("backpack"):
		sig += "b"
	if has_tool("waterskin"):
		sig += "w"
	if has_tool("clay_pot"):
		sig += "p"
	var native_armor := model.has_method("apply_loadout")
	var lo := armor_loadout()
	for slot in ARMOR_SLOTS:
		sig += "|" + String(slot) + ":" + String(lo.get(slot, ""))
	# 主手件也由 PlayerGear 挂到手锚点，换武器必须触发重建
	sig += "|eq:" + equipped
	if sig == _gear_sig:
		if native_armor:
			return
		if _gear_root != null and is_instance_valid(_gear_root):
			return
	_gear_sig = sig
	if native_armor:
		model.call("apply_loadout", lo)
	if _gear_root != null and is_instance_valid(_gear_root):
		_gear_root.queue_free()
	# 统一交给 PlayerGear：它内部先按 1/scale 抵消，坐标一律按米写。
	# 护甲走原生 apply_loadout（上面），这里只挂容器 + 主手武器；
	# 武器挂到模型的 HandAnchor 上，第三人称跑动/出招会跟手走。
	_gear_root = PlayerGear.build(model, self, {"armor": false, "weapon": equipped != ""})
	if _gear_root != null:
		_gear_root.name = "PlayerGear"

func _ensure_attach() -> void:
	if _attach != null and is_instance_valid(_attach) and _attach.is_inside_tree():
		return
	_attach = null
	# 不在树里时 get_tree() 返回 null（--script 验证、节点刚 new 出来都会这样），
	# 必须先判 is_inside_tree()，否则取 current_scene 会直接抛「null instance」
	if not is_inside_tree():
		return
	var cs := get_tree().current_scene
	if cs == null:
		return
	_attach = cs.get_node_or_null(HAND_PATH) as Node3D

func _mount_torch() -> void:
	_ensure_attach()
	if _attach == null:
		return
	var l := OmniLight3D.new()
	l.name = "TorchLight"
	l.light_color = TORCH_COLOR
	l.omni_range = TORCH_RANGE
	# 手电筒式的光不该有硬衰减：1.2 让近处不过曝、9 m 边缘还留一点余晖
	l.omni_attenuation = 1.2
	l.light_energy = TORCH_ENERGY
	l.light_specular = 0.2
	# 不投阴影：跟手移动的光源投阴影会让整屏阴影每帧重算，夜里直接掉帧
	l.shadow_enabled = false
	l.position = Vector3(0.22, -0.10, -0.42)
	_attach.add_child(l)
	_torch_light = l

# ---- 五件工具的程序化几何（尺寸一律按「米」写，_hand_box 内部换算成挂点单位）----
## 石斧/铁斧共用挥砍骨架，但**铁斧头不是石斧棱柱换个颜色**：
## 棱柱两块斜面收成一个尖，近看像石矛；铁斧改成「斧脑 + 方刃 + 亮刃口」的锻打件，
## 才能一眼看出它是金属加工的。两把的握点高度、柄长保持一致，挥砍手感不漂。
func _build_axe(root: Node3D, iron: bool = false) -> void:
	var wood := _mat_solid(WOOD_DARK if iron else WOOD_COLOR)
	_hand_box(root, Vector3(0.045, 0.60, 0.045), Vector3(0.0, 0.05, 0.0), wood)
	if iron:
		# 斧脑（套在柄上的厚块）+ 前伸的方刃 + 一条更亮的刃口
		_hand_box(root, Vector3(0.065, 0.19, 0.065), Vector3(0.0, 0.33, 0.0),
			_mat_solid(IRON_DARK))
		var head := _hand_box(root, Vector3(0.18, 0.15, 0.062),
			Vector3(0.075, 0.33, -0.008), _mat_iron())
		head.rotation_degrees = Vector3(0.0, 0.0, -8.0)
		var edge := _hand_box(root, Vector3(0.030, 0.17, 0.066),
			Vector3(0.175, 0.33, -0.008), _mat_steel_edge())
		edge.rotation_degrees = Vector3(0.0, 0.0, -8.0)
		# 斧背的短配重块：只有前刃会像一把菜刀
		_hand_box(root, Vector3(0.055, 0.11, 0.060), Vector3(-0.052, 0.33, -0.008),
			_mat_solid(IRON_DARK))
	else:
		# 石刃用棱柱：两面收成一个楔形，比小盒子像「磨过的石头」
		var blade := _hand_prism(root, Vector3(0.17, 0.15, 0.07),
			Vector3(0.0, 0.33, -0.02), _mat_solid(STONE_COLOR))
		blade.rotation_degrees = Vector3(0.0, 0.0, -14.0)
	# 绑绳：两圈细深色方块，让刃和柄「连着」而不是浮着
	_hand_box(root, Vector3(0.075, 0.03, 0.075), Vector3(0.0, 0.26, 0.0), _mat_solid(WOOD_DARK))
	_hand_box(root, Vector3(0.075, 0.03, 0.075), Vector3(0.0, 0.20, 0.0), _mat_solid(WOOD_DARK))

## 镐：直立柄 + 一条真正连续的弯镐头（不是两根横梁+方块端头）。
## 镐头用一个 7 环的锥形条带网格：中段厚、两端收成尖并下垂，
## 侧视是一条新月，正对镜头也不会读成锤子。石镐磨石、铁镐锻打，
## 靠材质与长度区分；两者的握点/柄长保持一致。
func _build_pickaxe(root: Node3D, iron: bool = false, obsidian: bool = false) -> void:
	var handle := _mat_solid(WOOD_DARK if (iron or obsidian) else WOOD_COLOR)
	# 柄比斧柄略长，顶端要真正插进镐头里；否则薄镐头会像一顶悬空的帽子。
	_hand_box(root, Vector3(0.042, 0.64, 0.042), Vector3(0.0, 0.04, 0.0), handle)
	var head := MeshInstance3D.new()
	head.name = "PickHead"
	head.mesh = _pick_head_mesh(0.52 if obsidian else (0.50 if iron else 0.45))
	# 手部根节点整体缩了 HAND_SCALE；镐头网格是按米建的，必须反向放大回来，
	# 否则 0.45 m 的镐头只剩 7 cm，会被柄完全挡住。网格里已经烘进了 y≈0.355 的
	# 抬头高度，所以这里位置归零，不能重复偏移。
	head.scale = Vector3.ONE / HAND_SCALE
	# 曲面条带的三角绕序按截面推容易在两端翻面；工具是纯装饰件，
	# 直接双面渲染最稳，也避免玩家在某些角度看到镐头缺一块。
	var hm := _mat_obsidian() if obsidian else (_mat_iron() if iron else _mat_solid(STONE_COLOR))
	hm.cull_mode = BaseMaterial3D.CULL_DISABLED
	head.material_override = hm
	head.position = Vector3.ZERO
	root.add_child(head)
	# 铁镐压一条亮钢脊；黑曜石镐压一条冷灰玻璃脊，近看才不是一整块黑。
	if iron or obsidian:
		var ridge := MeshInstance3D.new()
		ridge.name = "PickEdge"
		ridge.mesh = _pick_head_mesh(0.50 if obsidian else 0.46, 0.010)
		var rm := _mat_glass_edge() if obsidian else _mat_steel_edge()
		rm.cull_mode = BaseMaterial3D.CULL_DISABLED
		ridge.material_override = rm
		ridge.scale = Vector3.ONE / HAND_SCALE
		ridge.position = Vector3(0.0, 0.0, -0.012 / HAND_SCALE)
		root.add_child(ridge)
	# 两道缠绳：和斧子一样，证明镐头确实绑在木柄上
	_hand_box(root, Vector3(0.068, 0.028, 0.068), Vector3(0.0, 0.27, 0.0), _mat_solid(WOOD_DARK))
	_hand_box(root, Vector3(0.068, 0.028, 0.068), Vector3(0.0, 0.21, 0.0), _mat_solid(WOOD_DARK))

## 镐头网格：沿 X 轴 7 个截面，每截面 4 个角；两端收尖、整体轻微下垂。
## 用 SurfaceTool 而不是拼 7 个 BoxMesh：拼盒子必然出现方块端头，远看就是锤子。
func _pick_head_mesh(length: float, thin: float = 0.0) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := 7
	var rings: Array = []
	var half_l := length * 0.5
	var vcount := 0
	for i in range(n):
		var t := float(i) / float(n - 1)
		var x := lerpf(-half_l, half_l, t)
		var q := absf(x) / half_l
		# 中心最高、两端下垂；厚度压到 4 cm 级，侧视才是一条弯镐，
		# 而不是一顶盖在柄上的蘑菇帽。端头收成 8 mm。
		var y := 0.355 - 0.055 * pow(q, 1.45)
		var hh := 0.020 * (1.0 - pow(q, 1.65)) + 0.004
		var hz := (0.016 * (1.0 - pow(q, 1.35)) + 0.006)
		if thin > 0.0:
			hh = thin
			hz = 0.006
		var ring: Array = []
		st.add_vertex(Vector3(x, y + hh, -hz)); ring.append(vcount); vcount += 1
		st.add_vertex(Vector3(x, y + hh, hz)); ring.append(vcount); vcount += 1
		st.add_vertex(Vector3(x, y - hh, hz)); ring.append(vcount); vcount += 1
		st.add_vertex(Vector3(x, y - hh, -hz)); ring.append(vcount); vcount += 1
		rings.append(ring)
	for i in range(n - 1):
		var a: Array = rings[i]
		var b: Array = rings[i + 1]
		for e in range(4):
			var e2 := (e + 1) % 4
			st.add_index(a[e]); st.add_index(b[e]); st.add_index(b[e2])
			st.add_index(a[e]); st.add_index(b[e2]); st.add_index(a[e2])
	st.add_vertex(Vector3(-half_l, 0.300, 0.0))
	var cap_l := vcount
	vcount += 1
	for e in range(4):
		var e2 := (e + 1) % 4
		st.add_index(cap_l); st.add_index((rings[0] as Array)[e2]); st.add_index((rings[0] as Array)[e])
	st.add_vertex(Vector3(half_l, 0.300, 0.0))
	var cap_r := vcount
	vcount += 1
	for e in range(4):
		var e2 := (e + 1) % 4
		st.add_index(cap_r); st.add_index((rings[n - 1] as Array)[e]); st.add_index((rings[n - 1] as Array)[e2])
	st.generate_normals()
	return st.commit()

func _build_torch(root: Node3D) -> void:
	_hand_box(root, Vector3(0.05, 0.44, 0.05), Vector3(0.0, 0.0, 0.0), _mat_solid(WOOD_COLOR))
	# 顶端自发光小球：glow 开着（world.tscn 的 Environment），超过阈值会自己晕开
	_hand_sphere(root, 0.058, Vector3(0.0, 0.25, 0.0), _mat_flame())

func _build_spear(root: Node3D, iron: bool = false, obsidian: bool = false) -> void:
	_hand_box(root, Vector3(0.035, 1.35, 0.035), Vector3(0.0, 0.12, 0.0),
		_mat_solid(WOOD_DARK if (iron or obsidian) else WOOD_COLOR))
	var tip_mat: Material = _mat_obsidian() if obsidian else (_mat_iron() if iron else _mat_solid(STONE_COLOR))
	var tip_size := Vector3(0.105, 0.36, 0.060) if obsidian else (Vector3(0.090, 0.32, 0.052) if iron else Vector3(0.075, 0.26, 0.05))
	var tip := _hand_prism(root, tip_size, Vector3(0.0, 0.87, 0.0), tip_mat)
	tip.rotation_degrees = Vector3(180.0, 0.0, 0.0)
	if iron or obsidian:
		# 套筒与两道缠箍：没有它们，长矛会像「石尖换成铁尖」的临时改装。
		var socket_mat: Material = _mat_solid(IRON_DARK if iron else WOOD_DARK)
		_hand_box(root, Vector3(0.052, 0.11, 0.052), Vector3(0.0, 0.69, 0.0),
			socket_mat)
		_hand_box(root, Vector3(0.055, 0.026, 0.055), Vector3(0.0, 0.62, 0.0),
			socket_mat)
		_hand_box(root, Vector3(0.055, 0.026, 0.055), Vector3(0.0, 0.58, 0.0),
			socket_mat)
		# 黑曜石矛的箍用冷灰玻璃，铁矛用亮钢；这是两者近景最容易读出的差别。
		var band_mat: Material = _mat_glass_edge() if obsidian else _mat_steel_edge()
		_hand_box(root, Vector3(0.060, 0.018, 0.060), Vector3(0.0, 0.745, 0.0), band_mat)

func _mat_solid(col: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = 0.9
	# 手部模型离相机很近，镜面高光会把塑料感放大
	m.metallic = 0.0
	return m

## 铁器材质：中等金属度 + 较低粗糙度。albedo 压到冷青灰，
## 与暖灰的石刃区分开；metallic 不能给满 —— 没有环境反射贴图时会黑成一块炭。
func _mat_iron() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = IRON_COLOR
	m.metallic = 0.50
	m.roughness = 0.31
	return m

## 刃口/箍的亮钢：比斧身亮两档，靠太阳高光把「磨过」这一层读出来
func _mat_steel_edge() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = IRON_EDGE
	m.metallic = 0.62
	m.roughness = 0.22
	return m

## 黑曜石镐头：近黑玻璃质，保留一点冷灰高光；不用纯黑，否则手部近景
## 只剩一块剪影，镐头的弯月形会读不出来。
func _mat_obsidian() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.045, 0.050, 0.065)
	m.metallic = 0.05
	m.roughness = 0.38
	return m

## 黑曜石刃脊：比镐头亮一档的冷灰，给黑玻璃一条可读的薄刃。
func _mat_glass_edge() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.30, 0.35, 0.44)
	m.metallic = 0.30
	m.roughness = 0.30
	return m

func _mat_flame() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(1.0, 0.55, 0.20)
	m.emission_enabled = true
	m.emission = Color(1.0, 0.62, 0.22)
	m.emission_energy_multiplier = 3.2
	m.roughness = 1.0
	return m

func _meter_box(parent: Node3D, size_m: Vector3, pos_m: Vector3, mat: Material) -> MeshInstance3D:
	var bm := BoxMesh.new()
	bm.size = size_m
	return _meter_mesh(parent, bm, pos_m, mat)

func _meter_mesh(parent: Node3D, mesh: Mesh, pos_m: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos_m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.set_meta(&"no_outline", true)
	parent.add_child(mi)
	return mi

func _hand_box(parent: Node3D, size_m: Vector3, pos_m: Vector3, mat: Material) -> MeshInstance3D:
	var bm := BoxMesh.new()
	bm.size = size_m / HAND_SCALE
	return _hand_mesh(parent, bm, pos_m, mat)

func _hand_prism(parent: Node3D, size_m: Vector3, pos_m: Vector3, mat: Material) -> MeshInstance3D:
	var pm := PrismMesh.new()
	pm.size = size_m / HAND_SCALE
	return _hand_mesh(parent, pm, pos_m, mat)

func _hand_sphere(parent: Node3D, radius_m: float, pos_m: Vector3,
		mat: Material) -> MeshInstance3D:
	var sm := SphereMesh.new()
	sm.radius = radius_m / HAND_SCALE
	sm.height = radius_m * 2.0 / HAND_SCALE
	# 火把火焰球是纯装饰：10x6 段对 0.058 m 半径毫无收益，6x3 视觉无差且省 2/3 面
	sm.radial_segments = 6
	sm.rings = 3
	return _hand_mesh(parent, sm, pos_m, mat)

func _hand_mesh(parent: Node3D, mesh: Mesh, pos_m: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos_m / HAND_SCALE
	# 手部是纯装饰：不参与碰撞与烘焙，也不该被 outline_pass 描边（会糊成黑块）
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi

# ---------------------------------------------------------------- 存档（契约 §7）
func save_state() -> Dictionary:
	# backpack 与 _owned 里的 "backpack" 是冗余的，但单独存一份是必要的：
	# 老版本存档没有这条键，而 inventory.capacity 本身**不入档**（inventory 是
	# 另一个系统的文件，我改不动它的存档格式）。读档时靠这个布尔把 30 补回来，
	# 否则玩家背包里有 30 件东西、上限却退回 20，直接超重。
	# 2026-11-30 起再存一份 bag_capacity：大行囊的 45 也能在旧流程里恢复。
	return {
		"owned": _owned.duplicate(),
		"equipped": equipped,
		"backpack": _owned.has("backpack"),
		"big_backpack": _owned.has("big_backpack"),
		"bag_capacity": bag_capacity(),
	}

func load_state(d: Dictionary) -> void:
	var saved_v = d.get("owned", [])
	var saved: Array = saved_v if saved_v is Array else []
	var saved_cap := int(d.get("bag_capacity", 0))
	if saved_cap <= 0:
		if saved.has("big_backpack"):
			saved_cap = BIG_BACKPACK_CAPACITY
		elif saved.has("backpack") or bool(d.get("backpack", false)):
			saved_cap = BACKPACK_CAPACITY
	# 先把容量撑起来再迁移随身道具：旧档里的兽皮袋/陶罐如果赶在扩容前入包，
	# 背包已经装满时会无处可放。
	if saved_cap > 0:
		_expand_bag(saved_cap)
	_owned.clear()
	for v in saved:
		var id := String(v)
		if not TOOL_DEFS.has(id) or _owned.has(id):
			continue
		var def: Dictionary = TOOL_DEFS[id]
		# 旧档把这些容器写在 tools.owned 里；读档时迁到背包。
		# 万一背包已满而放不进去，保留在 _owned 里，至少喝水功能不会丢。
		if bool(def.get("bag_item", false)):
			var inv := _inventory()
			if inv != null and inv.has_method("add"):
				var got := int(inv.call("add", id, 1))
				if got > 0:
					continue
		_owned.append(id)
	# 老档可能只有 backpack:true 而没有把 id 写进 owned（比如手工改过的档），
	# 反过来补齐，保证「有布尔就有物品」这一不变量始终成立。
	if bool(d.get("backpack", false)) and not _owned.has("backpack"):
		_owned.append("backpack")
	if bool(d.get("big_backpack", false)) and not _owned.has("big_backpack"):
		_owned.append("big_backpack")
	var eq := String(d.get("equipped", ""))
	# 存档里可能带着一件「没有的装备」（旧档/手改档）：宁可变空手，也不要拿不存在的工具
	equipped = eq if ((_owned.has(eq) and _is_equippable(eq)) or eq == "") else ""
	if _owned.has("big_backpack"):
		_expand_bag(BIG_BACKPACK_CAPACITY)
	elif _owned.has("backpack"):
		_expand_bag()
	_refresh_gear()
	changed.emit(equipped)

## 把负重上限提到指定值。inventory 可能还没进树（本节点 _ready 早于它 / 读档顺序不定），
## 所以既不假设能找到，也不假设第一次就能找到 —— 交给 _process 低频重试。
func _expand_bag(cap: int = BACKPACK_CAPACITY) -> void:
	_bag_target = maxi(_bag_target, cap)
	var inv := _inventory()
	if inv != null and inv.has_method("expand_to"):
		inv.call("expand_to", _bag_target)
		_bag_pending = false
		return
	_bag_pending = true

# ---------------------------------------------------------------- 外部服务（全部软引用）
## 工作台判定：遍历 workbench 组，任一在 BENCH_RADIUS 内即视为「站在工作台边」。
## 为什么用组扫描而不是缓存一个引用：工作台是玩家自己造/拆的，缓存必然过期；
## 全图工作台个数个位数，每帧不做、只在 craft() 里扫一次，代价可以忽略。
## 必须在 craft() 里现判而不能在 _process 里缓存布尔 —— 玩家可能在做东西的
## 同一帧才刚走开，缓存值会让「已经走远了却还能做」。
func _near_workbench() -> bool:
	if not is_inside_tree():
		return false
	var p := _player()
	# 拿不到玩家位置就没有「附近」可言，返回 false（保守）。
	# 正常游戏里 _player() 总能拿到 —— 它退到 current_scene 的 Player 节点。
	if p == null:
		return false
	var ppos := p.global_position
	for node in get_tree().get_nodes_in_group(&"workbench"):
		var n3 := node as Node3D
		if n3 == null or not is_instance_valid(n3):
			continue
		if n3.global_position.distance_to(ppos) <= BENCH_RADIUS:
			return true
	return false

## 玩家位置。先查组（截图脚本/测试把 world 当子节点挂时 current_scene 不是 world），
## 找不到再退回 current_scene 的 Player 节点。
## 让第三人称角色抬手挥一下（模型自己带 swing()，旧 glb 没有该方法则静默跳过）
func _swing_player_model(duration: float = -1.0) -> void:
	var p := _player()
	if p == null:
		return
	var m := p.get_node_or_null("PlayerModel")
	if m == null or not m.has_method("swing"):
		return
	# 主角模型不止 QChar 一套（caveman/explorer/simple_survivor 的 swing() 没有参数）。
	# 先看脚本方法签名，避免给旧模型传 duration 时直接报参数数量错误。
	var takes_duration := false
	var scr = m.get_script()
	if scr != null:
		for md in scr.get_script_method_list():
			if String(md.get("name", "")) == "swing":
				takes_duration = (md.get("args", []) as Array).size() > 0
				break
	if takes_duration:
		m.call("swing", duration)
	else:
		m.call("swing")

func _player() -> Node3D:
	if not is_inside_tree():
		return null
	var g := get_tree().get_first_node_in_group(&"player")
	if g is Node3D:
		return g as Node3D
	var cs := get_tree().current_scene
	if cs == null:
		return null
	return cs.get_node_or_null("Player") as Node3D

func _inventory() -> Node:
	if not is_inside_tree():
		return null
	return get_tree().get_first_node_in_group(&"inventory")

func _iso_camera() -> Node3D:
	if _iso_cam != null and is_instance_valid(_iso_cam):
		return _iso_cam
	if not is_inside_tree():
		return null
	var cs := get_tree().current_scene
	if cs == null:
		return null
	_iso_cam = cs.get_node_or_null("IsoCamera") as Node3D
	return _iso_cam

func _play(id: String, pos: Vector3 = Vector3.ZERO) -> void:
	if not is_inside_tree():
		return
	# 第三人称手臂动作由 play_action() 统一驱动（攻击/砍树/挖矿/采集各走自己的时长），
	# 这里只负责音频，避免同一次挥击被 swing 两次。
	var a := get_tree().get_first_node_in_group(&"audio")
	if a != null and a.has_method("play"):
		a.call("play", id, pos)

func _quest_notify(event: String, data: Dictionary = {}) -> void:
	if not is_inside_tree():
		return
	var q := get_tree().get_first_node_in_group(&"quest")
	if q != null and q.has_method("notify"):
		q.call("notify", event, data)

## 播报去重：同一句话 0.9 s 内只说一次。
## 连点左键砍不动的树、或按住 T 连切时，原来会把「需要斧」「材料不足」
## 刷成一串重叠提示，把真正有用的那条挤掉。
var _last_notice := ""
var _last_notice_ms := 0

func _emit_notice(t: String) -> void:
	var now := Time.get_ticks_msec()
	if t == _last_notice and now - _last_notice_ms < 900:
		return
	_last_notice = t
	_last_notice_ms = now
	notice.emit(t)

## 显式释放：queue_free() 对「还没进树」的节点是空操作（会漏），孤立节点必须 free()
func _free_node(n: Node) -> void:
	if n == null or not is_instance_valid(n):
		return
	if n.is_inside_tree():
		n.queue_free()
	else:
		n.free()

## 先摘再放：queue_free() 要到帧末才真正移除，而名字分配是同帧立刻做的。
## 不 remove_child 就换装备，新挂上去的节点会被引擎改名成 ToolHand2/ToolHand3…
## （第一版就踩了：切一次火把，get_node("ToolHand") 就再也找不到了）。
func _detach_free(n: Node) -> void:
	if n == null or not is_instance_valid(n):
		return
	var parent := n.get_parent()
	if parent != null:
		parent.remove_child(n)
		n.free()
	else:
		if n.is_inside_tree():
			n.queue_free()
		else:
			n.free()
