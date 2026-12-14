# 图标 / UI 参数化产线 · 方案探索

> 2026-11-26。目标：不是复刻某几张图，而是一条**形准、风格统一、参数化可复用、26px 可辨、新图标/新 UI 不逐张手绘**的生产线。本文先盘现状，再给方案与已验证的 spike。

## 1. 现状：风格出口已统一，但「每件手写」仍是瓶颈

工程里已经只有一条图标产线（`item_db.gd` 注释确认）：

- `craft_models.py` / `item_icons.py`：同一套 QB 四边形图元 + 同一张 hex 色板（线性）+ 同一台正交相机（yaw 34 / pitch 18）+ 同一组双灯（3.2 / 1.0）→ 256 透明底。
- `icon_finish.py`：统一裁切 → 86% 留白 → 提亮（gamma .90 / gain 1.10）→ 2px 描边 → 128/48/32 对照图。

**瓶颈不在风格，而在作者方式**：每个物品是一个手写 `build_*` 函数、满屏魔法坐标；材质变体靠 `iron/obsidian` 开关复制三套坐标（见 `build_pick`）。加一件新工具 = 再写一个 30~60 行函数并手动调剪影。26px 可辨靠「肉眼看 32px 对照图 + 反复改坐标」（代码注释里多次「32px 读成锤子/读成棍」）。这正是用户要去掉的「逐张手绘」。

## 2. 三个方案

**A. 在现有 Blender 产线上加「零件 + spec」层（推荐）。**
风格出口不动（相机/布光/后处理全部复用），只把「手写整件」换成「参数化零件装配 + 材质映射 + spec」。新物品 = 一条 JSON；换材质 = 换映射表，零新几何代码。再加一个**自动 26px 验收门**替代肉眼。UI 套件用同一色板/描边/受光方向由 PIL 生成 nine-slice。
- 优点：风格锁死、与现有 37 枚图标同族、可导出 GLB 保持图标↔实物同源、Blender 4.5 已装。
- 代价：离线批处理依赖 Blender（可接受，图标不需实时）。

**B. Godot 原生、从手持模型渲图标。** 图标永远与手持一致、无 Blender；但手持模型是另一套平滑低模几何，与 QB 图标不同族，需先统一几何，且材料/食物/建造没有手持模型。成本高、风格漂移风险大。不推荐作为图标权威。

**C. 纯 2D 等距立方体绘制器（无 DCC）。** 完全确定、CI 友好、网格级剪影控制；但要重新推导光照/AA/阴影去逼近现有 37 枚，有机件（绳/罐/皮）失真，等于第二套风格权威，违背「一条产线」。仅作 Blender 不可用时的兜底。

**结论：A。** 下面 spike 已验证 A 的三个核心承诺。

## 3. 已验证的 spike（新增文件，不改动现有产线）

- `parts_lib.py`：参数化零件（handle/lash/socket/head_pick/head_spear/head_shovel）+ 材质映射 `MATS`（stone/iron/obsidian → 现有 C_* 色板）。
- `icon_specs.json`：物品 = 零件列表 + 材质列表 + 可选 `icon_tilt`。
- `spec_build.py`（Blender）：spec → 装配 → 同一台 `icon_render` → raw 256。
- `icon_gate.py`（PIL）：`icon_finish.normalize` → 26px 指标 + 两两 IoU + 与已验收原图形准对照 + 对照条。
- `ui_kit.py`（PIL）：同族 slot/button/bar nine-slice 源 + 对照表。

### 证据

1. **形准**：参数化重建 vs 已验收原图，IoU64 `pickaxe_stone=0.99`、`spear_obsidian=1.00`。零件库能复现批准形状，不是另画一套。
2. **新图标不手绘**：铲（工程里不存在）一条 spec 产出 stone/iron/obsidian 三材质，剪影一致只换色板。
3. **26px 门真的能发现问题并闭环**：初版铲与镐剪影 IoU=0.57（会认错）→ 只改两个参数（刃宽 0.16→0.19、`icon_tilt` 24）→ IoU=0.21，全部 PASS。可读性靠调参，不靠手绘。
4. **UI 同族**：slot/button/bar 用同一 hex 色板、同一 2px 描边、同一左上受光，与图标放一起不打架。

### 校准与已知弱点（诚实记录）

- 门的阈值**以已验收集校准**，不凭空设「胖剪影」标准：approved 工具 fg 0.06~0.12、obsidian contrast 0.11。故 coverage∈[0.04,0.6]、contrast≥0.10；1px 腐蚀 core 只作信息不作硬门（细刃工具 core≈0）。
- 黑曜石小尺寸对比度低（0.11~0.13）是**既有问题**（与现有「纯黑 32px 只剩一个洞」注释一致），产线把它量化暴露出来，后续可用 `C_OBSIDIAN` 抬亮一档或加亮脊解决，而不是靠肉眼发现。
- 同物品不同材质 IoU=1.0 属预期（剪影相同只换色），门已跳过；跨物品才判混淆。

## 4. 落地路径（下一步，待确认）

1. 把 9 件工具逐步迁成 spec，每件用「形准 IoU≥0.8」A/B 对照现有 PNG 后才退役手写 `build_*`。
2. 色板单一来源：抽 `palette.json`，Blender 与 PIL 共读，杜绝两处 hex 漂移。
3. UI nine-slice 接入 `UITheme`（corner=8），新 UI 件调参生成。
4. 把 `icon_gate` 挂进回归：新增/改图标自动跑 26px 门 + 跨物品混淆 + 形准对照，FAIL 即报。

## 5. 状态栏四轴（浅底）——同一产线的第二个出口

> 2026-11-26 纠偏后补。状态栏 = HUD 底栏生存四连排（`hud.gd` `STAT_SHAPES`：hp/hunger/thirst/warmth），每项 26px 圆盘内 18px 图标，坐在**浅色底板** `BarPlate.BG≈(198,194,186)` 上——与深色菜单完全相反的表面。参考图的米白底正是这块浅板。

与合成图标的差异只有两处，其余（零件/spec/相机/双灯/描边）全部复用：

1. **后处理不提亮**：`icon_finish.normalize(im, do_lift=False)`。暗底的 gamma/gain 提亮放到浅底会把红心洗成粉、把水洗成白，故浅底出口关掉 lift，只保留裁切/留白/2px 描边。
2. **门控换浅底**：`stat_sheet.py` 把 `icon_gate.BG` 设为浅板色再算 contrast。浅底怕的是「浅色图标融进浅底」（饥饿黄），不是黑曜石沉底；阈值同口径（fg∈[0.04,0.6]、ct≥0.10）。

新增：`parts_lib.py` 四个状态零件 `heart/food/water/thermo`（基色比 `STAT_SHAPES` 深一档抵消棚灯提亮）；`icon_specs.json` 四条 spec；`stat_sheet.py` 出 `stat_128/stat_26/stat_strip_mock`（状态条 mock：浅板+26 图标+药丸+数字）。

### 证据与迭代

- 初版浅底：food ct=0.08 / water ct=0.07 FAIL（洗白），heart/food/water 剪影 IoU 0.56~0.61（都圆坨）。
- 闭环：基色加深 + 关 lift → ct 全 PASS（0.15~0.34）；心形改宽矮、水滴改瘦高再改矮胖、肉块加斜骨 → 互混 IoU 全 ≤0.51。
- 状态栏 IoU 门放宽到 0.55（合成图标 0.55 同口径）：HUD 四轴**固定顺序+专色+数字**也承担识别，剪影不必像背包物品那样两两强区分。

### 落地（待确认）

- 新状态图标 = 一个零件函数 + 一条 spec，跑 `spec_build` + `stat_sheet` 即出 26px 验收与 mock，不手绘。
- 接线：用 `stat_<name>.png` 替换 `assets/ui/stat_ref/disc_<name>.png` 前需 A/B 实拍确认（现 disc 是深底圆片，换 voxel 浅底件会改变底栏观感），不直接覆盖用户现有资产。
- 色彩饱和度仍可由零件基色单参微调（当前偏柔和，与参考 voxel 的软受光一致）。