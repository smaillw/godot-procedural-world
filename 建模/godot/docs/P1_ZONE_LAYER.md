# P1 五片之地：Zone 层与地图（2026-12-07 代码口径）

> 当前唯一真源：`scripts/play/zone_table.gd` + `world_gen._zone_sample_for()`。
> 本文与代码冲突时以代码为准；旧版 `warmth_k`、120 m 全过渡带、`final_k` 钳制、冷地多边形均已作废。
> 设计初值均标注；未经过真人试玩，不当作已平衡数值。

## 1. 本轮裁决

1. **五片之地是玩法层，不是五种新地形，也不承担文明/神话设定。** 现有 7 个群落 `lake / plain / forest / highland / snow / desert / mine` 继续负责地形、植被、岩石、水面和配色；zone 只叠生存系数、温度修正、机制、地标、HUD。
2. **不改生成结果。** `ground_h()`、`_biome_classify()`、树/石/草、水面、`biome_sample()` 的生成口径不动；zone 不参与 worldgen 采样。
3. **首版五片是五个地标区，不是五块大陆。** 用现有地图上的出生地、两片绿洲、两座矿井、雪线高原验证“zone 层 + 一个机制”；要扩成五块大陆，另开地图生产任务。

## 2. 五片映射（代码当前值）

| zone | 群落/锚点 | 优先级 | `k_thirst` | `temp_delta` | 边界/过渡 |
|---|---|---:|---:|---:|---|
| 丰饶地 fertile | plain / forest，出生点 240 m 内 | 1 | 0.95 | 0℃ | 120 m 淡出 |
| 光地 light | desert，绿洲外围 420 m 内 | 2 | 1.05 | +2℃ | 硬切 |
| 冷地 cold | 全部 `snow` 群落 | 3 | 0.90 | -6℃ | 硬切，无多边形 |
| 路地 road | 铁矿井、煤矿井各 260 m | 4 | 1.05 | 0℃ | 100 m 淡出 |
| 水地 water | 全部 `lake` 群落 + 绿洲/水井局部水面 | 5 | 0.85 | -2℃ | 硬切 |

- **`k.y` 是旧 `warmth_k` 遗留字段，已不参与体温计算**；体温看 `temp_delta`。改系数只改 `zone_table.gd`。
- **`k_food` 不纳入 zone。** 食物系数只属于群落，避免 zone 与 biome 两层相乘。
- **水地的 180 m 半径是遗留字段，实际边界不是 180 m。** 代码判据是“`biome == lake` 或靠近绿洲/水井水面”，整片湖都算水地。
- **冷地不是多边形，也不是 120 m 过渡。** 代码判据是 `biome == snow` 硬切；`radius=0 / fade=0`。
- **路地只认两座矿井圈，不包含整个 highland。** 旧版“路地 = highland/mine”作废。
- **冷地温度**：雪线夜间 -14℃，叠冷地 -6℃，合计 -20℃；这是“无火必死”的真实口径，不再用 `1.26/s` 倍率公式。

## 3. 边界、优先级与公式

- **优先级**：水地 5 > 路地 4 > 冷地 3 > 光地 2 > 丰饶地 1 > neutral。重叠区只取最高优先级，避免一个点同时吃两套 zone 系数。
- **过渡公式**：`zone_k = lerp(Vector2.ONE, target_k, w)`；`w` 在区内为 1、区外为 0，只有丰饶地/路地有 120/100 m 淡出。
- **生存结算**：`survival.k.x = biome.thirst_k * zone_k.x`；`temp_day/temp_night = biome 温度 + zone.temp_delta * w`。zone 只乘口渴，不乘食物、不乘旧 `warmth_k`。
- **没有 `[0.70, 2.20]` 钳制。** 当前实际范围：口渴最高 `1.45 × 1.05 = 1.5225`，最低 `0.85 × 0.90 = 0.765`。如果以后加钳制，必须同步改本文。
- **禁止** zone A、zone B、biome 三层同时相乘；代码只取一个最高优先级 zone。

## 4. 数据接口

- `zone_table.gd` 是 zone 的唯一真源：label、priority、k、temp_delta、radius、fade。
- `world_gen.zone_at(x,z)` 与 `zone_sample(x,z)` 负责空间查询；zone 数据不参与 `ground_h`。
- `world_gen.biome_sample()` 保持原样，供生成/出生/植被使用；`survival_sample()` 返回 `biome_k * zone_k` 与温度修正，只给 `survival.gd`。
- `survival.gd` 读 `survival_sample()`；HUD 只多显示一个 zone 名，不改生存条结构。
- **zone id 会以 `visited_zones` 的 key 进 `world_state` 存档**；旧版“zone id 不写存档”作废。发现/点亮等任务状态仍进 quest。

## 5. P0 / P1 范围

- **P0（已完成）**：zone 表 + `zone_at/zone_sample` + `survival_sample` + HUD 显示 + 5 个锚点校验。不做五个机制。
- **P1（已完成）**：冷地垂直切片，见 `P1_COLD_SLICE.md`。
- **P2 backlog**：光地夜光/灯、水地筏/渔、路地路标/快旅、丰饶地藤蔓/熟土；不并行开工。
- **不在本轮**：过渡带 10 组组合、侵蚀、腐坏、荧光兽、固定结局。

## 6. P0 验收

1. 5 个锚点分别返回 fertile / water / light / road / cold；同一点重复采样结果一致。
2. **只有丰饶地/路地**存在 `w≈0.5` 的边界中点；水/光/冷是硬切，区内 `w=1`、区外 `w=0`。
3. 现有 `test_biome_p05`、`test_water_stream`、`test_p0`、`test_ui` 全过；树/草/岩石计数与改动前一致。
4. `biome_sample()` 在 5 个锚点的返回值与改动前逐项一致（zone 不污染生成采样）。
5. HUD 只在进入/离开 zone 时更新一次，不逐帧采样。

## 7. B 方案：无终局

- 取消固定结局与四选一；不设制作名单、最终选择、通关画面。
- t1–t9 只做教学；t9 完成后直接进入沙盒。
- 旧文明只作为地质/材料：没有神秘层、可读文本、NPC、古代 AI 或“真相”。
- 详细约束见 `WORLD_SETTING.md` 与 `P1_OPEN_SANDBOX.md`。
