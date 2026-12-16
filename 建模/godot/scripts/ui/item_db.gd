# -*- coding: utf-8 -*-
## 物品目录：UI 的唯一名称 / 分类 / 图标 / 说明来源。
##
## 数值与成本仍以 tools.gd / building.gd / survival.gd 为权威；这里只持有
## “玩家看得见的那一层”，避免 HUD、拾取提示、菜单各自维护一份中文名。
## 目录只放当前**真有来源**的 31 条；pumpkin / carrot / bread / herb 不进来。
class_name ItemDB
extends RefCounted

const CATEGORIES := [
	{"id": "all", "name": "全部"},
	{"id": "tool", "name": "工具"},
	{"id": "armor", "name": "护甲"},
	{"id": "material", "name": "材料"},
	{"id": "food", "name": "食物"},
	{"id": "container", "name": "容器"},
	{"id": "building", "name": "建造"},
]

## 顺序就是图鉴的显示顺序：工具→护甲→材料→食物→容器。
const ORDER := [
	"stone_axe", "iron_axe", "stone_pickaxe", "iron_pickaxe", "obsidian_pickaxe", "torch", "spear", "iron_spear", "obsidian_spear",
	"straw_hood", "hide_hood", "iron_helm", "obsidian_helm",
	"straw_vest", "hide_vest", "iron_vest", "obsidian_vest",
	"straw_pads", "hide_pads", "iron_pads", "obsidian_pads",
	"straw_bracers", "hide_bracers", "iron_bracers", "obsidian_bracers",
	"straw_belt", "hide_belt", "iron_belt", "obsidian_belt",
	"straw_wraps", "hide_wraps", "iron_wraps", "obsidian_wraps",
	"straw_shoes", "hide_shoes", "iron_shoes", "obsidian_shoes",
	"wood", "flint", "fiber", "rope", "clay", "hide", "snow",
	"frost_resin", "heat_stone", "obsidian",
	"iron_ore", "coal", "iron_ingot",
	"berries", "mushrooms", "meat", "cooked_meat", "cooked_mushroom",
	"backpack", "big_backpack", "waterskin", "clay_pot",
]

const ALIASES := {
	"berry": "berries",
	"mushroom": "mushrooms",
	"raw_meat": "meat",
	"meat_raw": "meat",
	"meat_cooked": "cooked_meat",
	"mushroom_cooked": "cooked_mushroom",
	"snow_block": "snow",
	"fibre": "fiber",
}

const SHORT := {
	"wood": "木", "flint": "燧", "fiber": "纤维", "rope": "绳",
	"clay": "黏土", "hide": "皮", "snow": "雪", "iron_ore": "铁矿",
	"coal": "煤", "iron_ingot": "铁锭",
	"frost_resin": "霜脂", "heat_stone": "热石", "obsidian": "黑曜",
	"obsidian_pickaxe": "黑镐",
	"obsidian_spear": "黑矛",
	"straw_hood": "草巾", "straw_vest": "草胸", "straw_wraps": "草腿",
	"hide_hood": "皮帽", "hide_vest": "皮甲", "hide_wraps": "皮腿", "iron_vest": "铁鳞",
	"iron_helm": "铁盔", "iron_wraps": "铁腿",
	"straw_pads": "草肩", "hide_pads": "皮肩", "iron_pads": "铁肩", "obsidian_pads": "黑肩",
	"straw_bracers": "草臂", "hide_bracers": "皮臂", "iron_bracers": "铁臂", "obsidian_bracers": "黑臂",
	"straw_belt": "草腰", "hide_belt": "皮腰", "iron_belt": "铁腰", "obsidian_belt": "黑腰",
	"straw_shoes": "草鞋", "hide_shoes": "皮靴", "iron_shoes": "铁靴", "obsidian_shoes": "黑靴",
	"obsidian_helm": "黑盔", "obsidian_vest": "黑甲", "obsidian_wraps": "黑腿",
}

## palette 的第一个颜色是主体，第二个是暗部，第三个是高光/点缀。
const ITEMS := {
	"stone_axe": {
		"name": "石斧", "cat": "tool", "owner": "tools", "icon": "axe",
		"palette": [Color(0.54, 0.55, 0.56), Color(0.30, 0.32, 0.34), Color(0.44, 0.27, 0.15)],
		"desc": "燧石刃绑在木柄上，砍树的效率是空手的两倍多。",
		"source": "工作台制作：木 1 + 燧石 1 + 绳 1",
		"use": "装备后砍树；伤害 3.0，砍树倍率 2.4。",
	},
	"iron_axe": {
		"name": "铁斧", "cat": "tool", "owner": "tools", "icon": "axe",
		"palette": [Color(0.55, 0.59, 0.65), Color(0.23, 0.26, 0.30), Color(0.45, 0.28, 0.15)],
		"desc": "铁刃斧。和石斧同一套动作，但砍树与伤害都更狠。",
		"source": "工作台制作：木 1 + 铁锭 2 + 绳 1",
		"use": "装备后砍树；伤害 4.5，砍树倍率 3.6。",
	},
	"stone_pickaxe": {
		"name": "石镐", "cat": "tool", "owner": "tools", "icon": "pick",
		"palette": [Color(0.54, 0.55, 0.56), Color(0.30, 0.32, 0.34), Color(0.44, 0.27, 0.15)],
		"desc": "燧石尖绑在木柄上的凿石工具；没有它，矿石节点敲不动。",
		"source": "工作台制作：木 2 + 燧石 2 + 绳 1",
		"use": "拿在手上才能开采铁矿/煤矿；伤害 2.5，采矿速度 1.0×。",
	},
	"iron_pickaxe": {
		"name": "铁镐", "cat": "tool", "owner": "tools", "icon": "pick",
		"palette": [Color(0.55, 0.59, 0.65), Color(0.23, 0.26, 0.30), Color(0.45, 0.28, 0.15)],
		"desc": "铁头镐。采矿更快，伤害也比石镐高；铁器线里唯一能回矿区的工具。",
		"source": "工作台制作：木 2 + 铁锭 2 + 绳 1",
		"use": "拿在手上开采铁矿/煤矿；伤害 3.5，采矿速度 1.5×。",
	},
	"obsidian_pickaxe": {
		"name": "黑曜石镐", "cat": "tool", "owner": "tools", "icon": "pick",
		"palette": [Color(0.05, 0.055, 0.07), Color(0.02, 0.02, 0.03), Color(0.30, 0.35, 0.44)],
		"desc": "玻璃原的黑玻璃打成薄镐头，刃口像贝壳断口；比铁镐轻、比铁镐快。",
		"source": "工作台制作：木 2 + 黑曜石 3 + 绳 1；需要先有铁镐。",
		"use": "拿在手上开采铁矿/煤矿/黑曜石；伤害 4.5，采矿速度 2.0×。",
	},
	"torch": {
		"name": "火把", "cat": "tool", "owner": "tools", "icon": "torch",
		"palette": [Color(0.40, 0.25, 0.13), Color(0.87, 0.47, 0.15), Color(1.0, 0.86, 0.45)],
		"desc": "木柄缠纤维，顶端烧着一团小火。",
		"source": "工作台制作：木 1 + 纤维 1",
		"use": "装备后照亮周围；砍树倍率 1.0，伤害 1.0。",
	},
	"spear": {
		"name": "长矛", "cat": "tool", "owner": "tools", "icon": "spear",
		"palette": [Color(0.48, 0.30, 0.16), Color(0.55, 0.56, 0.58), Color(0.72, 0.73, 0.74)],
		"desc": "长木柄绑燧石尖，适合和狼、鹿保持距离。",
		"source": "工作台制作：木 2 + 燧石 1 + 绳 1",
		"use": "装备后近战；伤害 5.0，砍树倍率 1.3。",
	},
	"iron_spear": {
		"name": "铁矛", "cat": "tool", "owner": "tools", "icon": "spear",
		"palette": [Color(0.48, 0.30, 0.16), Color(0.48, 0.53, 0.60), Color(0.82, 0.84, 0.87)],
		"desc": "铁尖长矛，是当前伤害最高的一档武器。",
		"source": "工作台制作：木 2 + 铁锭 2 + 绳 1",
		"use": "装备后近战；伤害 8.0，攻击距离 4.0 m，砍树倍率 1.3。",
	},
	"obsidian_spear": {
		"name": "黑曜石矛", "cat": "tool", "owner": "tools", "icon": "spear",
		"palette": [Color(0.05, 0.055, 0.07), Color(0.02, 0.02, 0.03), Color(0.30, 0.35, 0.44)],
		"desc": "黑玻璃矛尖，刃口比铁矛更薄；近战伤害是全工具线最高的一档。",
		"source": "工作台制作：木 2 + 黑曜石 3 + 绳 1；需要先有铁矛。",
		"use": "装备后近战；伤害 11.0，攻击距离 4.2 m，砍树倍率 1.4。",
	},
	"wood": {
		"name": "木头", "cat": "material", "owner": "inventory", "icon": "log",
		"palette": [Color(0.43, 0.28, 0.15), Color(0.28, 0.18, 0.10), Color(0.61, 0.43, 0.24)],
		"desc": "建筑、工具与火堆的通用骨架。",
		"source": "地上的木堆、倒木与树枝堆拾取；石斧砍树产量更高。",
		"use": "建造与制作材料。",
	},
	"flint": {
		"name": "燧石", "cat": "material", "owner": "inventory", "icon": "flint",
		"palette": [Color(0.58, 0.60, 0.62), Color(0.34, 0.37, 0.40), Color(0.84, 0.85, 0.86)],
		"desc": "敲得出锋利边缘的硬石，石器与石炉都靠它。",
		"source": "河滩、山脊的碎石与石块拾取。",
		"use": "石斧、长矛、工作台、石炉的材料。",
	},
	"fiber": {
		"name": "植纤维", "cat": "material", "owner": "inventory", "icon": "fiber",
		"palette": [Color(0.42, 0.57, 0.25), Color(0.24, 0.35, 0.14), Color(0.69, 0.75, 0.42)],
		"desc": "从草丛与灌木上扯下来的细长纤维。",
		"source": "林缘、草地的纤维丛采集。",
		"use": "编绳子、绑工具、制作容器。",
	},
	"rope": {
		"name": "绳子", "cat": "material", "owner": "inventory", "icon": "rope",
		"palette": [Color(0.67, 0.56, 0.37), Color(0.42, 0.34, 0.21), Color(0.82, 0.71, 0.48)],
		"desc": "两股植纤维搓成，工具和行囊的绑定件。",
		"source": "制作：植纤维 2。",
		"use": "石斧、长矛、铁器、行囊的材料。",
	},
	"clay": {
		"name": "黏土", "cat": "material", "owner": "inventory", "icon": "clay",
		"palette": [Color(0.67, 0.42, 0.27), Color(0.42, 0.25, 0.15), Color(0.82, 0.59, 0.39)],
		"desc": "河岸泥滩里挖出的湿泥，能烧成陶罐。",
		"source": "河岸的黏土坑采集。",
		"use": "陶罐的材料。",
	},
	"hide": {
		"name": "兽皮", "cat": "material", "owner": "inventory", "icon": "hide",
		"palette": [Color(0.62, 0.45, 0.30), Color(0.38, 0.26, 0.16), Color(0.78, 0.62, 0.43)],
		"desc": "鹿、猪、狼身上剥下来的皮，能缝成水袋。",
		"source": "狩猎鹿、猪、狼掉落。",
		"use": "兽皮袋的材料。",
	},
	"snow": {
		"name": "雪块", "cat": "material", "owner": "inventory", "icon": "snow",
		"palette": [Color(0.91, 0.94, 0.98), Color(0.62, 0.70, 0.80), Color(1, 1, 1)],
		"desc": "雪线残雪挖下来的雪块，可以直接啃来解渴。",
		"source": "高海拔雪线的残雪堆采集。",
		"use": "生啃：口渴 +12，体温 -1.2℃；也可作为雪地水源。",
	},
	"frost_resin": {
		"name": "霜脂", "cat": "material", "owner": "inventory", "icon": "resin",
		"palette": [Color(0.76, 0.38, 0.12), Color(0.40, 0.18, 0.05), Color(0.96, 0.66, 0.24)],
		"desc": "冷地针叶树伤口凝出的琥珀色树脂，冷天不冻硬，烧起来慢。",
		"source": "冷地霜脂树采集；每棵 1 份，240 秒回填。",
		"use": "热石的原料：2 霜脂 + 1 燧石。",
	},
	"heat_stone": {
		"name": "热石", "cat": "material", "owner": "inventory", "icon": "heat_stone",
		"palette": [Color(0.44, 0.42, 0.38), Color(0.24, 0.23, 0.21), Color(0.95, 0.55, 0.22)],
		"desc": "霜脂裹着燧石压成的保温块，烧得慢，能揣在怀里走一段路。",
		"source": "制作：霜脂 2 + 燧石 1。",
		"use": "右键使用：90 秒内体温 +0.06℃/秒（约 +5.4℃）；与火/泉取最高值，不叠加。",
	},
	"obsidian": {
		"name": "黑曜石", "cat": "material", "owner": "inventory", "icon": "obsidian",
		"palette": [Color(0.11, 0.12, 0.16), Color(0.03, 0.03, 0.05), Color(0.38, 0.47, 0.62)],
		"desc": "玻璃原盆缘的黑玻璃质石块，断口像贝壳，比燧石更硬。",
		"source": "玻璃原黑曜石露头开采；每处 2 块，480 秒回填。需要装备石镐、铁镐或黑曜石镐。",
		"use": "黑曜石工具线的原料：黑曜石镐（木 2 + 黑曜石 3 + 绳 1）或黑曜石矛（木 2 + 黑曜石 3 + 绳 1）；也可留作储备。",
	},
	"iron_ore": {
		"name": "铁矿石", "cat": "material", "owner": "inventory", "icon": "ore",
		"palette": [Color(0.58, 0.40, 0.32), Color(0.32, 0.24, 0.21), Color(0.78, 0.46, 0.29)],
		"desc": "带锈红斑的矿石，必须在石炉里才能炼成铁。",
		"source": "矿区铁矿石节点开采；需要装备石镐或铁镐。",
		"use": "石炉冶炼：2 铁矿石 + 1 煤 → 1 铁锭。",
	},
	"coal": {
		"name": "煤块", "cat": "material", "owner": "inventory", "icon": "coal",
		"palette": [Color(0.16, 0.17, 0.19), Color(0.07, 0.08, 0.09), Color(0.35, 0.37, 0.40)],
		"desc": "烧起来久、烟少的黑石，石炉的燃料。",
		"source": "矿区煤矿节点开采；需要装备石镐或铁镐。",
		"use": "石炉燃料；冶炼一份铁锭消耗 1 块。",
	},
	"iron_ingot": {
		"name": "铁锭", "cat": "material", "owner": "inventory", "icon": "ingot",
		"palette": [Color(0.62, 0.65, 0.70), Color(0.34, 0.38, 0.44), Color(0.88, 0.90, 0.93)],
		"desc": "铁矿石与煤在石炉里炼成的金属锭，铁器的唯一原料。",
		"source": "石炉冶炼：2 铁矿石 + 1 煤，8 秒。",
		"use": "铁斧、铁矛的材料。",
	},
	"berries": {
		"name": "浆果", "cat": "food", "owner": "inventory", "icon": "berry",
		"palette": [Color(0.62, 0.15, 0.20), Color(0.35, 0.08, 0.12), Color(0.86, 0.35, 0.32)],
		"desc": "灌木上的小浆果，应急补水比填肚子更在行。",
		"source": "浆果灌木采集。",
		"use": "右键食用：饥饿 +8，口渴 +12。",
	},
	"mushrooms": {
		"name": "蘑菇", "cat": "food", "owner": "inventory", "icon": "mushroom",
		"palette": [Color(0.72, 0.55, 0.33), Color(0.42, 0.29, 0.17), Color(0.92, 0.80, 0.57)],
		"desc": "林下腐殖土里长出的蘑菇，烤过之后更顶饱。",
		"source": "林下蘑菇丛采集。",
		"use": "右键食用：饥饿 +8，口渴 +5；篝火烹饪后变烤蘑菇。",
	},
	"meat": {
		"name": "生肉", "cat": "food", "owner": "inventory", "icon": "meat",
		"palette": [Color(0.66, 0.24, 0.22), Color(0.39, 0.12, 0.12), Color(0.83, 0.46, 0.36)],
		"desc": "刚打下来的兽肉，生吃能解一点渴，但不顶饱。",
		"source": "狩猎鹿、猪掉落。",
		"use": "右键食用：饥饿 +12，口渴 +9；篝火烹饪后变熟肉。",
	},
	"cooked_meat": {
		"name": "熟肉", "cat": "food", "owner": "inventory", "icon": "meat_cooked",
		"palette": [Color(0.52, 0.29, 0.17), Color(0.29, 0.14, 0.08), Color(0.75, 0.49, 0.28)],
		"desc": "火上烤过的兽肉，一顿正经正餐。",
		"source": "篝火烹饪：生肉 1，8 秒。",
		"use": "右键食用：饥饿 +30，口渴 +2；烤过之后几乎不补水。",
	},
	"cooked_mushroom": {
		"name": "烤蘑菇", "cat": "food", "owner": "inventory", "icon": "mushroom_cooked",
		"palette": [Color(0.57, 0.38, 0.20), Color(0.30, 0.19, 0.10), Color(0.83, 0.64, 0.37)],
		"desc": "篝火烤软的蘑菇，比生吃多出七成饱腹。",
		"source": "篝火烹饪：蘑菇 2，6 秒。",
		"use": "右键食用：饥饿 +14，口渴 +1.5。",
	},
	"backpack": {
		"name": "行囊", "cat": "container", "owner": "tools", "icon": "backpack",
		"palette": [Color(0.48, 0.34, 0.21), Color(0.29, 0.20, 0.12), Color(0.72, 0.56, 0.36)],
		"desc": "兽皮与绳子缝成的背袋，把负重上限从 20 提到 30。",
		"source": "工作台制作：绳 2 + 燧石 1。",
		"use": "穿戴在背包行囊位；初始 20 → 30，不占主手。",
	},
	"big_backpack": {
		"name": "大行囊", "cat": "container", "owner": "tools", "icon": "backpack_big",
		"palette": [Color(0.50, 0.35, 0.22), Color(0.29, 0.19, 0.11), Color(0.78, 0.61, 0.40)],
		"desc": "在小行囊外加侧袋和铺盖卷，负重上限从 30 提到 45。",
		"source": "工作台制作：兽皮 4 + 绳 3 + 纤维 2；必须先有行囊。",
		"use": "穿戴在背包行囊位；替换小行囊，初始 20 → 45，不占主手。",
	},
	"waterskin": {
		"name": "兽皮袋", "cat": "container", "owner": "inventory", "icon": "waterskin",
		"palette": [Color(0.58, 0.43, 0.28), Color(0.34, 0.24, 0.15), Color(0.78, 0.61, 0.42)],
		"desc": "兽皮缝的水袋，是离开河岸后仍能喝水的第一档容器。",
		"source": "工作台制作：兽皮 2 + 纤维 1。",
		"use": "随身道具；放在背包里即可，水边蓄水，离水口渴低时自动喝。",
	},
	"clay_pot": {
		"name": "陶罐", "cat": "container", "owner": "inventory", "icon": "pot",
		"palette": [Color(0.67, 0.42, 0.27), Color(0.41, 0.24, 0.14), Color(0.84, 0.61, 0.41)],
		"desc": "黏土烧成的储水罐，和兽皮袋二选一即可解决喝水。",
		"source": "工作台制作：黏土 3 + 纤维 1。",
		"use": "随身道具；放在背包里即可，水边蓄满一次，离水口渴低时自动喝。",
	},
	# ---- 护甲（2026-11-28）：头/身/腿 三位，草编 → 兽皮 → 铁鳞 ----
	# cat 用独立的 "armor"：制作页里自成一栏，背包页也按这一栏排。
	"straw_hood": {
		"name": "草编头巾", "cat": "armor", "owner": "tools", "icon": "armor_head",
		"palette": [Color(0.66, 0.58, 0.38), Color(0.42, 0.35, 0.22), Color(0.82, 0.75, 0.52)],
		"desc": "一圈编紧的草绳压住头发，挡不住刀口，但能挡树枝和爪子。",
		"source": "工作台制作：纤维 3 + 绳 1。",
		"use": "被动穿着；护甲 +1（头部）。",
	},
	"straw_vest": {
		"name": "草编护胸", "cat": "armor", "owner": "tools", "icon": "armor_body",
		"palette": [Color(0.64, 0.56, 0.36), Color(0.40, 0.33, 0.20), Color(0.80, 0.73, 0.50)],
		"desc": "前后两片草帘用绳子串起来，是最早能穿在身上的一层。",
		"source": "工作台制作：纤维 5 + 绳 2。",
		"use": "被动穿着；护甲 +2（躯干）。",
	},
	"straw_wraps": {
		"name": "草编绑腿", "cat": "armor", "owner": "tools", "icon": "armor_legs",
		"palette": [Color(0.66, 0.58, 0.38), Color(0.42, 0.35, 0.22), Color(0.80, 0.73, 0.50)],
		"desc": "从小腿缠到膝盖的草绳，穿过灌丛时少挨几道划伤。",
		"source": "工作台制作：纤维 3 + 绳 1。",
		"use": "被动穿着；护甲 +1（腿部）。",
	},
	"hide_hood": {
		"name": "兽皮帽", "cat": "armor", "owner": "tools", "icon": "armor_head",
		"palette": [Color(0.55, 0.38, 0.24), Color(0.33, 0.21, 0.13), Color(0.70, 0.51, 0.34)],
		"desc": "一整块鹿皮扣在头上，耳侧留着毛边；狼咬下来会打滑。",
		"source": "工作台制作：兽皮 2 + 纤维 1；必须先做草编头巾。",
		"use": "被动穿着；护甲 +2（头部），同一位只算最高那件。",
	},
	"hide_vest": {
		"name": "兽皮甲", "cat": "armor", "owner": "tools", "icon": "armor_body",
		"palette": [Color(0.52, 0.35, 0.22), Color(0.30, 0.19, 0.12), Color(0.68, 0.49, 0.32)],
		"desc": "四张兽皮缝成的前后甲，肩缝用皮条编过；这是打猎能换来的第一层硬防护。",
		"source": "工作台制作：兽皮 4 + 绳 2；必须先做草编护胸。",
		"use": "被动穿着；护甲 +4（躯干）。",
	},
	"hide_wraps": {
		"name": "兽皮护腿", "cat": "armor", "owner": "tools", "icon": "armor_legs",
		"palette": [Color(0.53, 0.36, 0.23), Color(0.31, 0.20, 0.12), Color(0.68, 0.50, 0.33)],
		"desc": "包到膝盖的皮筒，用皮条系紧；跑过石滩时不再划破小腿。",
		"source": "工作台制作：兽皮 3 + 绳 1；必须先做草编绑腿。",
		"use": "被动穿着；护甲 +2（腿部）。",
	},
	"iron_vest": {
		"name": "铁鳞甲", "cat": "armor", "owner": "tools", "icon": "armor_body",
		"palette": [Color(0.50, 0.54, 0.60), Color(0.26, 0.29, 0.34), Color(0.74, 0.78, 0.83)],
		"desc": "铁片缝在皮甲内衬上，走动时像鱼鳞一样相互压住；整条护甲线的终点。",
		"source": "工作台制作：铁锭 3 + 兽皮 3 + 绳 2；必须先做兽皮甲。",
		"use": "被动穿着；护甲 +7（躯干），全套顶配约 52% 减伤。",
	},
	"iron_helm": {
		"name": "铁盔", "cat": "armor", "owner": "tools", "icon": "armor_head",
		"palette": [Color(0.50, 0.54, 0.60), Color(0.26, 0.29, 0.34), Color(0.74, 0.78, 0.83)],
		"desc": "铁板敲成的圆顶盔，带护颊和后颈甲，鼻梁前还压了一根铁条。",
		"source": "工作台制作：铁锭 2 + 兽皮 1 + 绳 1；必须先做兽皮帽。",
		"use": "被动穿着；护甲 +3（头部），同一位只算最高那件。",
	},
	"iron_wraps": {
		"name": "铁护腿", "cat": "armor", "owner": "tools", "icon": "armor_legs",
		"palette": [Color(0.50, 0.54, 0.60), Color(0.26, 0.29, 0.34), Color(0.74, 0.78, 0.83)],
		"desc": "铁片包住大腿和小腿，膝盖用皮条系紧；踢到石头先疼的是铁不是腿。",
		"source": "工作台制作：铁锭 2 + 兽皮 1 + 绳 1；必须先做兽皮护腿。",
		"use": "被动穿着；护甲 +3（腿部）。",
	},
	# ---- 护甲扩位（2026-11-29）：肩 / 臂 / 腰 三位 + 黑曜石档 ----
	"straw_pads": {
		"name": "草编护肩", "cat": "armor", "owner": "tools", "icon": "armor_shoulders",
		"palette": [Color(0.66, 0.58, 0.38), Color(0.42, 0.35, 0.22), Color(0.82, 0.75, 0.52)],
		"desc": "两块编草垫搭在肩上，背柴时压肩的疼能缓一点；抬手会跟着走。",
		"source": "工作台制作：纤维 4 + 绳 1。",
		"use": "被动穿着；护甲 +0.5（肩部）。",
	},
	"straw_bracers": {
		"name": "草编护臂", "cat": "armor", "owner": "tools", "icon": "armor_arms",
		"palette": [Color(0.66, 0.58, 0.38), Color(0.42, 0.35, 0.22), Color(0.82, 0.75, 0.52)],
		"desc": "从肘缠到腕的草绳，拨灌丛、掰树枝时少划几道口子。",
		"source": "工作台制作：纤维 3 + 绳 1。",
		"use": "被动穿着；护甲 +0.4（臂部）。",
	},
	"straw_belt": {
		"name": "草编腰带", "cat": "armor", "owner": "tools", "icon": "armor_belt",
		"palette": [Color(0.66, 0.58, 0.38), Color(0.42, 0.35, 0.22), Color(0.82, 0.75, 0.52)],
		"desc": "几股草绳拧成的腰带，把腰布勒住，跑起来不会一直往下滑。",
		"source": "工作台制作：纤维 3 + 绳 1。",
		"use": "被动穿着；护甲 +0.3（腰部）。",
	},
	"hide_pads": {
		"name": "兽皮护肩", "cat": "armor", "owner": "tools", "icon": "armor_shoulders",
		"palette": [Color(0.55, 0.38, 0.24), Color(0.33, 0.21, 0.13), Color(0.70, 0.51, 0.34)],
		"desc": "整张鹿皮对折搭在肩上，留着毛面朝外；狼从背后扑下来会先咬到皮。",
		"source": "工作台制作：兽皮 3 + 绳 2；必须先做草编护肩。",
		"use": "被动穿着；护甲 +1.0（肩部）。",
	},
	"hide_bracers": {
		"name": "兽皮护臂", "cat": "armor", "owner": "tools", "icon": "armor_arms",
		"palette": [Color(0.53, 0.36, 0.23), Color(0.31, 0.20, 0.12), Color(0.68, 0.50, 0.33)],
		"desc": "包住小臂的皮筒，挡刀时把手往里收一点，刃口就咬不实。",
		"source": "工作台制作：兽皮 2 + 绳 1；必须先做草编护臂。",
		"use": "被动穿着；护甲 +0.8（臂部）。",
	},
	"hide_belt": {
		"name": "兽皮腰带", "cat": "armor", "owner": "tools", "icon": "armor_belt",
		"palette": [Color(0.53, 0.36, 0.23), Color(0.31, 0.20, 0.12), Color(0.68, 0.50, 0.33)],
		"desc": "一条厚皮勒带，挂着石斧也不往下坠；比草绳耐得住汗。",
		"source": "工作台制作：兽皮 2 + 绳 1；必须先做草编腰带。",
		"use": "被动穿着；护甲 +0.6（腰部）。",
	},
	"iron_pads": {
		"name": "铁肩甲", "cat": "armor", "owner": "tools", "icon": "armor_shoulders",
		"palette": [Color(0.50, 0.54, 0.60), Color(0.26, 0.29, 0.34), Color(0.74, 0.78, 0.83)],
		"desc": "两片敲弯的铁板扣在肩上，抬臂时跟着大臂转，不会卡住脖子。",
		"source": "工作台制作：铁锭 2 + 兽皮 2 + 绳 1；必须先做兽皮护肩。",
		"use": "被动穿着；护甲 +1.6（肩部）。",
	},
	"iron_bracers": {
		"name": "铁臂甲", "cat": "armor", "owner": "tools", "icon": "armor_arms",
		"palette": [Color(0.50, 0.54, 0.60), Color(0.26, 0.29, 0.34), Color(0.74, 0.78, 0.83)],
		"desc": "前臂一圈铁筒，握矛时当护腕用；被箭擦过只留一道白痕。",
		"source": "工作台制作：铁锭 2 + 兽皮 1 + 绳 1；必须先做兽皮护臂。",
		"use": "被动穿着；护甲 +1.2（臂部）。",
	},
	"iron_belt": {
		"name": "铁腰带", "cat": "armor", "owner": "tools", "icon": "armor_belt",
		"palette": [Color(0.50, 0.54, 0.60), Color(0.26, 0.29, 0.34), Color(0.74, 0.78, 0.83)],
		"desc": "一圈铁带扣在胯上，把胸甲下摆压住；弯腰时甲片不会顶着肚子。",
		"source": "工作台制作：铁锭 1 + 兽皮 1 + 绳 1；必须先做兽皮腰带。",
		"use": "被动穿着；护甲 +0.8（腰部）。",
	},
	"obsidian_helm": {
		"name": "黑曜石头盔", "cat": "armor", "owner": "tools", "icon": "armor_head",
		"palette": [Color(0.22, 0.21, 0.26), Color(0.10, 0.095, 0.13), Color(0.55, 0.42, 0.70)],
		"desc": "黑曜石片嵌进铁盔，敲下来是一层玻璃壳；光一照像湿的。",
		"source": "工作台制作：黑曜 4 + 铁锭 2 + 绳 1；必须先做铁盔。",
		"use": "被动穿着；护甲 +4.0（头部）。",
	},
	"obsidian_vest": {
		"name": "黑曜石甲", "cat": "armor", "owner": "tools", "icon": "armor_body",
		"palette": [Color(0.22, 0.21, 0.26), Color(0.10, 0.095, 0.13), Color(0.55, 0.42, 0.70)],
		"desc": "黑曜石片一层压一层贴在铁甲上，刃口崩在上面会直接崩掉一截。",
		"source": "工作台制作：黑曜 6 + 铁锭 3 + 绳 2；必须先做铁鳞甲。",
		"use": "被动穿着；护甲 +8.5（躯干），七位同档另有套装加成。",
	},
	"obsidian_wraps": {
		"name": "黑曜石护腿", "cat": "armor", "owner": "tools", "icon": "armor_legs",
		"palette": [Color(0.22, 0.21, 0.26), Color(0.10, 0.095, 0.13), Color(0.55, 0.42, 0.70)],
		"desc": "膝盖到脚踝的黑曜石片，走碎石坡时不再怕割开小腿。",
		"source": "工作台制作：黑曜 5 + 铁锭 2 + 绳 1；必须先做铁护腿。",
		"use": "被动穿着；护甲 +4.0（腿部）。",
	},
	"obsidian_pads": {
		"name": "黑曜石护肩", "cat": "armor", "owner": "tools", "icon": "armor_shoulders",
		"palette": [Color(0.22, 0.21, 0.26), Color(0.10, 0.095, 0.13), Color(0.55, 0.42, 0.70)],
		"desc": "肩头两层黑曜石叠成的斜面，重击会顺着斜面滑开。",
		"source": "工作台制作：黑曜 3 + 铁锭 2 + 绳 1；必须先做铁肩甲。",
		"use": "被动穿着；护甲 +2.0（肩部）。",
	},
	"obsidian_bracers": {
		"name": "黑曜石护臂", "cat": "armor", "owner": "tools", "icon": "armor_arms",
		"palette": [Color(0.22, 0.21, 0.26), Color(0.10, 0.095, 0.13), Color(0.55, 0.42, 0.70)],
		"desc": "前臂一圈黑曜石镶片，看着像袖口，其实是挡刃的一层玻璃。",
		"source": "工作台制作：黑曜 3 + 铁锭 1 + 绳 1；必须先做铁臂甲。",
		"use": "被动穿着；护甲 +1.6（臂部）。",
	},
	"obsidian_belt": {
		"name": "黑曜石腰带", "cat": "armor", "owner": "tools", "icon": "armor_belt",
		"palette": [Color(0.22, 0.21, 0.26), Color(0.10, 0.095, 0.13), Color(0.55, 0.42, 0.70)],
		"desc": "黑曜石磨成的腰扣，压着整套甲的下摆；扣上时会有一下脆响。",
		"source": "工作台制作：黑曜 2 + 铁锭 1 + 绳 1；必须先做铁腰带。",
		"use": "被动穿着；护甲 +1.0（腰部）。",
	},
	# ---- 脚（2026-12-15 从腿甲拆出的独立槽，成对渲染、挂 FootL/FootR）----
	"straw_shoes": {
		"name": "草鞋", "cat": "armor", "owner": "tools", "icon": "armor_feet",
		"palette": [Color(0.66, 0.58, 0.38), Color(0.42, 0.35, 0.22), Color(0.82, 0.75, 0.52)],
		"desc": "整只脚用草绳裹住，鞋底压了一层编草；比光脚少挨碎石划口。",
		"source": "工作台制作：纤维 2 + 绳 1。",
		"use": "被动穿着；护甲 +0.3（脚部）。",
	},
	"hide_shoes": {
		"name": "皮靴", "cat": "armor", "owner": "tools", "icon": "armor_feet",
		"palette": [Color(0.53, 0.36, 0.23), Color(0.31, 0.20, 0.12), Color(0.70, 0.51, 0.34)],
		"desc": "整只脚包进软皮，踝口用皮条收紧；踩过雪地不再冻裂脚跟。",
		"source": "工作台制作：兽皮 2 + 绳 1；必须先做草鞋。",
		"use": "被动穿着；护甲 +0.6（脚部）。",
	},
	"iron_shoes": {
		"name": "铁靴", "cat": "armor", "owner": "tools", "icon": "armor_feet",
		"palette": [Color(0.50, 0.54, 0.60), Color(0.26, 0.29, 0.34), Color(0.74, 0.78, 0.83)],
		"desc": "铁片包住脚背与脚跟，鞋头压了一层护片；踢到石头先疼的是铁。",
		"source": "工作台制作：铁锭 1 + 兽皮 1 + 绳 1；必须先做皮靴。",
		"use": "被动穿着；护甲 +0.8（脚部）。",
	},
	"obsidian_shoes": {
		"name": "黑曜石靴", "cat": "armor", "owner": "tools", "icon": "armor_feet",
		"palette": [Color(0.22, 0.21, 0.26), Color(0.10, 0.095, 0.13), Color(0.55, 0.42, 0.70)],
		"desc": "叠层黑曜石压成的靴，趾前与鞋跟各收一道玻璃包边；整套甲的最后一块。",
		"source": "工作台制作：黑曜 2 + 铁锭 1 + 绳 1；必须先做铁靴。",
		"use": "被动穿着；护甲 +1.0（脚部）。",
	},
}

static func canonical(id: String) -> String:
	var k := String(id)
	return String(ALIASES.get(k, k))

## 图标唯一入口（2026-11-24 两套并一套）。
## 全工程只有这一条产线：craft_models.py / item_icons.py 用同一台正交相机、
## 同一组双灯渲 256 透明底，再由 icon_finish.py 统一留白与 2 px 描边。
## item_icon.gd 的程序绘制退化为**资源缺失时的兜底**，不再是第二套风格。
## 建造件（营火/棚屋/木箱…）不在 ITEMS 里，但同样有图，所以这里不做 has() 拦截。
const ICON_DIR := "res://assets/icons/craft"
## 描形渲染台重制版：剪影挤出 + 顶面投影原画 + 统一噪声/边缘材质。
## 取图顺序：先重制版，缺失再退回 Blender 原渲；两条线并存，随时可整批回滚。
const ICON_DIR3D := "res://assets/icons/craft3d"

## 护甲图标（2026-12-15）：28 件护甲 GLB 的图标按资产口径命名（craft_armor_<slot>_<tier>），
## 和物品 ID 不同名，这里显式映射一次。既有 53 张描边图标一律不动——护甲这 28 张是
## 256×256 透明底无描边的新口径，按需在 icon_path() 里优先返回。
const ARMOR_ICON := {
	"straw_hood": "craft_armor_head_straw", "hide_hood": "craft_armor_head_hide",
	"iron_helm": "craft_armor_head_iron", "obsidian_helm": "craft_armor_head_obsidian",
	"straw_vest": "craft_armor_body_straw", "hide_vest": "craft_armor_body_hide",
	"iron_vest": "craft_armor_body_iron", "obsidian_vest": "craft_armor_body_obsidian",
	"straw_pads": "craft_armor_shoulders_straw", "hide_pads": "craft_armor_shoulders_hide",
	"iron_pads": "craft_armor_shoulders_iron", "obsidian_pads": "craft_armor_shoulders_obsidian",
	"straw_bracers": "craft_armor_arms_straw", "hide_bracers": "craft_armor_arms_hide",
	"iron_bracers": "craft_armor_arms_iron", "obsidian_bracers": "craft_armor_arms_obsidian",
	"straw_belt": "craft_armor_belt_straw", "hide_belt": "craft_armor_belt_hide",
	"iron_belt": "craft_armor_belt_iron", "obsidian_belt": "craft_armor_belt_obsidian",
	"straw_wraps": "craft_armor_legs_straw", "hide_wraps": "craft_armor_legs_hide",
	"iron_wraps": "craft_armor_legs_iron", "obsidian_wraps": "craft_armor_legs_obsidian",
	"straw_shoes": "craft_armor_feet_straw", "hide_shoes": "craft_armor_feet_hide",
	"iron_shoes": "craft_armor_feet_iron", "obsidian_shoes": "craft_armor_feet_obsidian",
}

static func icon_path(id: String) -> String:
	var k := canonical(id)
	if k == "":
		return ""
	# 2026-12-16：新图标产线（55 张）落在 craft3d/<item_id>.png，优先按 id 命中；
	# 旧 craft 的 craft_armor_<slot>_<tier> 只做兜底（目前只有 4 件鞋还没有新图）。
	var p3 := "%s/%s.png" % [ICON_DIR3D, k]
	if ResourceLoader.exists(p3):
		return p3
	var pa := String(ARMOR_ICON.get(k, ""))
	if pa != "":
		var fa := "%s/%s.png" % [ICON_DIR, pa]
		if ResourceLoader.exists(fa):
			return fa
	var p := "%s/%s.png" % [ICON_DIR, k]
	return p if ResourceLoader.exists(p) else ""

## 物品微光：按图标剪影烘出的一张外发光（320 画布 = 256 图标 + 32 边距）。
## 绘制时盒子取 icon 尺寸 * 1.25、左上各退 0.1 个盒子，就能和图标严丝合缝对齐。
const GLOW_DIR := "res://assets/icons/craft_glow"
## 重制版的微光按新剪影重烘，保证发光圈和图标严丝合缝
const GLOW_DIR3D := "res://assets/icons/craft3d_glow"

static func glow_path(id: String) -> String:
	var k := canonical(id)
	if k == "":
		return ""
	var p3 := "%s/%s.png" % [GLOW_DIR3D, k]
	if ResourceLoader.exists(p3):
		return p3
	var p := "%s/%s.png" % [GLOW_DIR, k]
	return p if ResourceLoader.exists(p) else ""

static func has_icon(id: String) -> bool:
	return icon_path(id) != ""

static func get_item(id: String) -> Dictionary:
	var k := canonical(id)
	var d: Dictionary = ITEMS.get(k, {})
	return d.duplicate(true)

static func has(id: String) -> bool:
	return ITEMS.has(canonical(id))

static func item_name(id: String) -> String:
	var d := get_item(id)
	return String(d.get("name", canonical(id)))

static func category(id: String) -> String:
	return String(get_item(id).get("cat", ""))

static func short(id: String) -> String:
	return String(SHORT.get(canonical(id), item_name(id)))

static func all_ids() -> Array:
	return ORDER.duplicate()

static func ids_in(cat: String) -> Array:
	if cat == "all":
		return ORDER.duplicate()
	var out: Array = []
	for id in ORDER:
		if category(id) == cat:
			out.append(id)
	return out

static func category_name(cat: String) -> String:
	for c in CATEGORIES:
		if String(c["id"]) == cat:
			return String(c["name"])
	return cat

static func count_by_category(owned_ids: Array) -> Dictionary:
	var out := {"all": 0, "tool": 0, "material": 0, "food": 0, "container": 0}
	var seen := {}
	for raw in owned_ids:
		var id := canonical(String(raw))
		if not ITEMS.has(id) or seen.has(id):
			continue
		seen[id] = true
		var c := category(id)
		out["all"] = int(out["all"]) + 1
		if out.has(c):
			out[c] = int(out[c]) + 1
	return out

static func totals_by_category() -> Dictionary:
	var out := {"all": 0, "tool": 0, "material": 0, "food": 0, "container": 0}
	for id in ORDER:
		var c := category(id)
		out["all"] = int(out["all"]) + 1
		if out.has(c):
			out[c] = int(out[c]) + 1
	return out

static func owned_signature(owned_ids: Array) -> String:
	return "|".join(PackedStringArray(owned_ids.map(func(x): return canonical(String(x)))))

## 某条物品是否被玩家拥有。owner=tools 的条目不进口袋 counts，
## 必须问 tools.has_tool；行囊/护甲仍走这条路，兽皮袋与陶罐已改成
## owner=inventory，和普通材料一样按背包数量判断。
static func is_owned(id: String, inventory: Node, tools: Node) -> bool:
	var k := canonical(id)
	if k == "":
		return false
	if inventory == null or tools == null:
		return false
	var owner := String(get_item(k).get("owner", "inventory"))
	if owner == "tools":
		return bool(tools.call("has_tool", k))
	if inventory.has_method("count_of"):
		return int(inventory.call("count_of", k)) > 0
	return false
