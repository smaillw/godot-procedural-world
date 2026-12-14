---
name: world-grass-procedural
description: Blender 程序化生成游戏地面植被与地被道具——草簇、大面积草地、可采集植物、单株灌木、蕨类地被、倒木枯木、水面植物、落叶花瓣地毯（异世界风 · 饥荒粗黑描边 · 纯 bpy 管线）。8 个脚本 40 种资产，核心技术为 Inverted Hull 反壳描边、两列长轴扭转 ribbon 叶片、顶点级 fBm 噪声点、顶点色色彩噪声、MeshBatch 批处理合并。当需要生成/优化程序化植被地被类资产，或复用草管线共享设施（供其它建模使用）时调用。
---

# 草簇与采集植物程序化生成系统

纯 bpy 管线，零外部插件、零手绘贴图。与 `world-tree-procedural` 同一套技术栈
（Inverted Hull 反壳描边 + 批处理合并 + 种子驱动 + 全 mesh 输出），尺度缩到游戏单位。

8 个脚本：

- `scripts/game_grass.py` — 5 种草簇（装饰世界用），尺度 0.3~1.0m；**同时是共享设施库**
- `scripts/game_meadow.py` — 5 种大面积装饰草地（成片铺陈用），半径 ≈2.2m，
  连片灌木短枝交叠成低灌冠 + 高挑草簇穿插点缀，顶部用 `importlib` 导入 `game_grass` 复用整条草管线
- `scripts/game_harvest.py` — 5 种可采集资源植物（采集前/后双状态），
  顶部用 `importlib` 导入 `game_grass` 复用整条草管线
- `scripts/game_shrub.py` — 5 种单株灌木 1~1.5m（中层填充，林地边缘散布），
  叶团 blob + 枝干 stem_geo，复用草管线
- `scripts/game_fern.py` — 5 种蕨类/阔叶地被 0.3~0.6m（贴地破开绿毯，树荫下成片），
  羽状放射蕨叶 + 阔叶地被，复用草管线
- `scripts/game_deadwood.py` — 5 种倒木/断木/树桩/枯枝堆（林地地面叙事），
  ring_tube 圆管 + jag_endcap 撕裂断口 + 苔斑
- `scripts/game_water.py` — 5 种水面植物（芦苇丛/睡莲/浮萍，水面即 z=0），
  缺口浮叶 lily_pad + 穗头苇秆，复用草管线
- `scripts/game_carpet.py` — 5 种落叶/花瓣/苔毯贴地 mesh（生态区铺面，半径 1.25m），
  噪声播撒 + 团簇牵引 + 专用 GC_PetalA/B 材质

## 何时使用

- 程序化生成风格化草簇 / 灌木 / 可采集植物
- 需要 `.glb` 内置描边几何（Inverted Hull）、饥荒风粗黑描边
- 需要采集前 / 采集后双状态模型（游戏内直接切换模型）
- **其它建模脚本需要复用草管线的共享设施**（见「共享设施」章节）

## 快速使用

```powershell
$B = "C:\Program Files\Blender Foundation\Blender 4.5\blender.exe"

# 5 种草簇批量渲染预览
& $B --background --factory-startup --python "grass-procedural\scripts\game_grass.py" -- --all

# 单变体导出 .glb（seed 缺省 1）
& $B --background --factory-startup --python "grass-procedural\scripts\game_grass.py" -- --variant glowmoon 7 --export out.glb

# 采集植物双状态对比图（左=采集前，右=采集后）
& $B --background --factory-startup --python "grass-procedural\scripts\game_harvest.py" -- --variant berry --render cmp.png

# 采集植物单状态导出 .glb
& $B --background --factory-startup --python "grass-procedural\scripts\game_harvest.py" -- --variant shroom --state full --export shroom_full.glb

# 大面积装饰草地：5 种批量渲染预览
& $B --background --factory-startup --python "grass-procedural\scripts\game_meadow.py" -- --all

# 单变体导出 .glb（可加 --radius 调整半径，缺省 2.2m）
& $B --background --factory-startup --python "grass-procedural\scripts\game_meadow.py" -- --variant glowmoon 7 --export meadow_glowmoon.glb

# 单株灌木 / 蕨类地被：批量渲染预览（--all --variant X 组合可只渲一个）
& $B --background --factory-startup --python "grass-procedural\scripts\game_shrub.py" -- --all
& $B --background --factory-startup --python "grass-procedural\scripts\game_fern.py" -- --all

# 倒木 / 水面植物 / 落叶地毯：单变体渲染（注意 Blender 脚本异常退出码仍为 0，需看日志）
& $B --background --factory-startup --python "grass-procedural\scripts\game_deadwood.py" -- --variant broken_log 102 --render previews\deadwood_broken_log.png
& $B --background --factory-startup --python "grass-procedural\scripts\game_water.py" -- --variant lily_glow 304 --render previews\water_lily_glow.png
& $B --background --factory-startup --python "grass-procedural\scripts\game_carpet.py" -- --all
```

参数：`--all` / `--variant <key>` / `--seed <n>` / `--state full|depleted`（仅 harvest）/
`--radius <m>`（仅 meadow）/ `--render <png>` / `--export <glb>` / `--outdir <dir>`。

## 核心技术栈

| 技术 | 作用 | 关键函数 |
|---|---|---|
| **Inverted Hull 反壳描边** | `.glb` 内置黑边，饥荒风核心 | `add_inverted_hull()` |
| **两列平 ribbon + 长轴扭转** | 叶片无纸片感、无折棱撕裂黑纹 | `blade_geometry()` |
| **顶点级 fBm 噪声点** | 叶片中线扰动，形态不规整更自然；**可随 glb 导出** | `blade_geometry()` 内 `noise.noise_vector` |
| **顶点色色彩噪声** | 叶片色调/明暗微差，破单调；导出为 glTF `COLOR_0` | `blade_colors()` + `_add_vcol_mul()` |
| **MeshBatch 批处理合并** | 同材质几何合并为 1 对象 | `MeshBatch` |
| **单顶点锥形收口** | 叶基/叶尖收口，避免顶点重合描边黑叉尖 | `blade_geometry()` 内 |
| **低模圆钝点缀** | 花/花芯/晶簇/光珠 | `add_flower` / `add_glow_bead` / `add_crystal_cluster` |
| **圆台管 / 穹顶 / 抖动球** | 茎秆 / 菌盖 / 灌木叶团 | `tube_geo` / `dome_geo` / `blob_geo` |
| **种子驱动** | 同 seed 复现，跨窗口一致 | `random.Random(seed)` |

## 流水线

```
参数(变体 + shape 覆盖) → 场景清理 → 材质(含描边)
  → 叶片几何(弧弯/下垂/扭转 + 顶点噪声) → 簇/株组装(花/光珠/晶簇/叶团/茎)
  → 反壳描边 → 量尺寸 → 相机灯光 → 渲染预览 / 导出 .glb
```

## 关键参数（`BASE_PARAMS` 字典）

| 参数 | 默认 | 说明 |
|---|---|---|
| `h_range` | (0.50, 0.80) | 叶长范围(m)，内层直叶取上限 |
| `n_blades` | (20, 28) | 每簇叶片数 |
| `width` | 0.011 | 叶片最大半宽(m) |
| `segs` | 7 | 叶片沿长度分段 |
| `bend` / `droop` / `sway` | 0.18 / 0.08 / 0.04 | 弧弯 / 叶尖下垂 / S 形摆动（相对叶长） |
| `twist` | 0.70 | 叶尖绕长轴最大扭转角(弧度) |
| `max_tilt` / `h_falloff` | 0.62 / 0.42 | 外层叶最大倾角 / 高度衰减 |
| `base_spread` / `base_sink` | 0.030 / 0.03 | 叶基散布半径 / 下沉埋地深度(m) |
| `noise_amp` / `noise_scale` | 0.012 / 9.0 | **几何噪声点**幅度(m) / 频率；基部权重 0、向叶尖渐强 |
| `color_noise_amp` / `color_noise_scale` | 0.12 / 12.0 | **色彩噪声**：顶点亮度扰动幅度(倍数) / 频率 |
| `color_jitter` | 0.06 | 单叶整体基础色调随机抖动(每通道 ±) |
| `blade2_p` / `accent_p` | 0.22 / 0.0 | 次色叶 / 点缀色叶比例 |
| `outline_blade` / `outline_deco` | 0.0028 / 0.0035 | 叶 / 花描边宽度(m) |

变体可用 `shape=dict(...)` 覆盖任意基础参数（优先级最高）。

## 变体表

草簇（`game_grass.py`，5 种，与小树一一配套）：

| key | 名称 | 特点 |
|---|---|---|
| `verdant` | 苍翠禾草 | 基础配置 |
| `ember` | 焰秋枯草 | 大幅扭转/下垂、暖橙点缀 |
| `glowmoon` | 蓝月光草 | 高挑、青蓝、发光叶尖珠 |
| `amethyst` | 紫晶草簇 | 矮壮、嵌紫晶簇 |
| `blossom` | 绯花草簇 | 顶生绯花 |

大面积装饰草地（`game_meadow.py`，5 种，与草簇/小树同名同序，GODOT 名 `meadow_<key>`）：

| key | 名称 | 点缀 / 风格 |
|---|---|---|
| `verdant` | 苍翠草地 | 穗头 + 稀有小花；基准草甸 |
| `ember` | 焰秋草地 | 多穗头；大幅扭转下垂、暖橙枯草、更外披 |
| `glowmoon` | 蓝月草地 | 发光叶尖珠；显著高挑、青蓝 |
| `amethyst` | 紫晶草地 | 嵌紫晶簇；矮壮、宽叶、灰绿 |
| `blossom` | 绯花草地 | 多数绯花；中高、宽叶 |

**草地生成算法**（`game_meadow.py`）：把 `cluster_step` 网格点做抖动后按
「密度噪声（团簇/空地）× 径向软边渐隐 × 轮廓噪声抖动」接受，每个接受点按
`bush_ratio=0.85` 判定播撒**灌木短枝**（`add_sprig`）或**独立草簇**（15% 穿插）。
灌木短枝：微倾主轴上每节对生 2 枚菱形小叶（`leaf_geo`，4 顶点 2 三角形、微弓无折脊），
近平展倾角（tilt 0.7~1.45）+ 顶叶渐小，密集播撒后相邻枝交叠连成低灌冠；
较高枝补一根细茎（`stem_geo`）防止叶隙露悬浮。穿插草簇仅从 `GRASS_KEYS`
（`fine/tall/sway` 高挑草种）抽取且叶片数减至 2~5 片，形成「低灌冠 + 草穗」两层结构。
点缀（`decor`）按概率独立触发：穗头（`add_seed_head`，仅挂草簇，灌木 `allow_seed=False`）/
发光珠 / 小花 / 紫晶（后三者两层均可挂）。
配色取自同名草簇（`VARIANTS[key]["src"]`），但 **`blade2`/`accent` 在 meadow 层覆写**
拉开明度差；另有 `patch_p` 簇级色块（整簇偏 blade2/accent）与低频大振幅色彩噪声
（`color_noise_amp=0.20 / color_noise_scale=7.0`）形成成片色斑 —— 高对比关键。
预览用 `AgX - Medium High Contrast` + 曝光 -0.3 + 日光 2.4 防洗白（不影响导出资产）。

采集植物（`game_harvest.py`，5 种 × `full`/`depleted` 双状态）：

| key | 名称 | 采集前 → 采集后 |
|---|---|---|
| `berry` | 赤珠丛 | 挂满红浆果 → 摘空枯黄 |
| `shroom` | 荧光菇簇 | 发光伞盖菇群 → 只剩矮根茬 |
| `crystalreed` | 晶穗苇 | 紫晶穗高苇 → 割剩短茬 |
| `nectar` | 蜜露花 | 大花+侧蕾 → 垂头残茎 |
| `bulb` | 露光球茎 | 半埋发光球茎+叶 → 拔走留坑 |

单株灌木（`game_shrub.py`，5 种，GODOT 名 `shrub_<key>`，高 1~1.5m）：

| key | 名称 | 特点 |
|---|---|---|
| `verdant` | 苍翠灌木 | 多叶团圆冠，基准灌木 |
| `ember` | 焰秋灌木 | 暖橙叶团、枝形外披 |
| `glowmoon` | 蓝月灌木 | 青蓝叶团 + 发光叶尖珠 |
| `amethyst` | 紫晶灌木 | 灰绿叶团 + 嵌紫晶簇 |
| `blossom` | 绯花灌木 | 绿冠顶生绯花 |

蕨类/阔叶地被（`game_fern.py`，5 种，GODOT 名 `fern_<key>`，高 0.3~0.6m）：
`verdant/ember/glowmoon/amethyst/blossom` 与小树同名同序。蕨株为羽状放射叶
（主轴 tilt 0.55~1.05 放射下垂 + 对生羽片），blossom 变体混入开花阔叶地被；
阔叶材质克隆为 `GC_Broad*`（描边按材质名分发，宽度 0.0075 远大于蕨叶 0.0030）。

倒木/枯木（`game_deadwood.py`，5 种）：

| key | 名称 | 特点 |
|---|---|---|
| `log` | 倒木 | 横放枯干、两端撕裂断口、梢端下垂落地 |
| `broken_log` | 断木 | 中段折断两截，分段贴地、断口错位悬空 |
| `stump` | 树桩 | 直立短桩 + 木色锯齿断口 + 外张根 |
| `log_mossy` | 苔藓倒木 | 倒木 + 顶面苔斑（7~10 簇） |
| `branch_pile` | 枯枝堆 | 弯弓粗枝 + 散布细枝交叉堆叠 |

水面植物（`game_water.py`，5 种，水面即 z=0，茎基下沉 0.14m）：

| key | 名称 | 特点 |
|---|---|---|
| `reeds_green` | 苍翠芦苇 | 14~20 秆、50% 挂穗、2~4 垂叶 |
| `reeds_dry` | 枯黄芦苇 | 枯黄配色 + 絮色提亮穗头 |
| `lily_blossom` | 绯花睡莲 | 缺口浮叶 + 五瓣花（≤2 朵） |
| `lily_glow` | 蓝月光莲 | 青蓝浮叶 + 叶心光珠（emission 压到 3.0 防洗白） |
| `duckweed` | 浮萍 | 3~5 团簇 ×12~20 片 + 散叶 |

落叶/花瓣地毯（`game_carpet.py`，5 种，贴地 mesh，半径 1.25m，650~850 片）：

| key | 名称 | 铺面内容 |
|---|---|---|
| `petals_blossom` | 绯樱花瓣毯 | 绯粉花瓣，铺绯樱古谷地 |
| `leaves_ember` | 焰秋落叶毯 | 橙褐落叶 + 细枯枝，铺焰秋旱原 |
| `petals_glowmoon` | 蓝月光瓣毯 | 蓝白花瓣 + 发光点缀 |
| `leaves_verdant` | 苍翠落叶毯 | 黄绿落叶，铺苍翠林地 |
| `moss_amethyst` | 紫晶苔毯 | 暗绿苔 + 紫晶碎晶，铺高台 |

## 硬约束（不可违反）

1. **全程不调用 `bpy.ops`**（除 `render.render` / `export_scene.gltf`），避免 context 依赖
2. **导出 `.glb` 必须内置 Inverted Hull 描边几何**（描边壳与原 mesh 共对象的第二材质槽）
3. **草叶纤细，描边宽度远小于树叶**（`outline_blade=0.0028`），否则叶片被黑边吞没
4. **叶基必须下沉埋地**（`base_sink`），遮住簇心叶片汇聚的黑块
5. **去饱和大地色系；发光用小面积高发光点**（避免强日光预览下大面积发光洗白）
6. **草簇尺度控制 0.3~1.0m**，与树/石材比例协调；草地铺面半径 ≈2.2m（跨度 4~5m），
   单片控制在 ~50k 顶点内（含描边壳），便于在 Godot 中少量大面积铺陈

## 踩坑记录

1. **草叶不能用带 V 形折脊的三列 ribbon**：折棱处平滑法线 + 描边外扩会撕裂出「竹节」黑纹；
   改用**两列平 ribbon + 沿长轴连续扭转（twist）**，既无纸片感又无黑纹。
2. **叶基/叶尖必须单顶点锥形收口**：宽度直接收到 0 会因顶点重合产生描边黑叉尖；
   叶基再下沉埋地遮住簇心汇聚黑块。
3. **花芯/花瓣用压扁低模球**（`sphere_geo(lat=2, lon=5/6)`）圆钝可爱；
   八面体做花芯会有尖刺穿透瓣缝露出黑角。
4. **变体顶层的 `blade2_p` / `accent_p` 需显式并入运行参数**（`p.update`），否则点缀色叶比例不生效。
5. **大面积发光材质在强日光预览下必洗白**（sun 4.2 + AgX）→ 采用「深色本体 + 小面积高发光点」。
6. **glTF 导出器不导出程序化材质噪声节点**（Noise Texture / Bump）：材质噪声只影响 Blender 预览；
   要让噪声随 `.glb` 生效，**必须做在几何顶点上**（本项目已采用顶点级噪声点方案）。
7. **色彩噪声必须走顶点色（COLOR_0）**：材质里塞 Noise Texture 不会导出；正确做法是
   `MeshBatch` 写入 POINT 域 `Col` 顶点色 + 叶片材质 `顶点色 × 本色`（`_add_vcol_mul`），
   导出即 glTF `COLOR_0`。顶点色在**导出前**任何重建 mesh 的步骤都必须补回。
8. **`add_inverted_hull()` 会重建 mesh，导致顶点色层丢失**：它把本体面 + 描边壳
   `from_pydata` 成新 mesh，若不显式补回 `Col`，叶片材质读不到顶点色 → **整片草渲染成黑色**。
   已在函数内复制 `prev_cols` 并在新 mesh 上重建 `Col`（本体顶点沿用原色，描边顶点给白）。
9. **盒体/板状几何 6 个面顶点顺序必须严格朝外**：`_slab_geo` / `_box_geo` 若顶点顺序错误
   （如法线朝内），Inverted Hull 判定为背面 → 渲染成黑色。正确顺序：顶面 `(4,5,6,7)` 朝上、
   底面 `(3,2,1,0)` 朝下、前侧 `(0,1,5,4)` 朝前、右侧 `(1,2,6,5)` 朝右、
   后侧 `(2,3,7,6)` 朝后、左侧 `(3,0,4,7)` 朝左。
10. **多层堆叠结构必须消除层间缝隙**：板岩/石墙等多层几何，层间重叠需 ≥85%（`z += h * 0.85~0.92`），
    缝隙过大会看到下一层底面的背面（黑色描边）。同时底面必须存在（不能省），否则缝隙处露黑。
11. **石材顶点色噪声幅度应小于草叶**：石材 ±8%（`factor = 1.0 + n * 0.08`），草叶 ±12%；
    石材更沉稳，避免颜色变化过于明显破坏石材质感。
12. **手写的 `sphere_geo` 面绕序必须朝外（四边形 `(a,d,c,b)`）**：EEVEE 渲染会自动翻转背面
    法线，绕序朝内时基础外观看不出任何异常；但 Inverted Hull 是沿 bmesh 顶点法线外扩，
    绕序朝内 → 描边壳被缩进基础几何内部 → **描边彻底不渲染**（只在凹陷/穿插处露出黑斑）。
    该缺陷曾长期潜伏（草花瓣/花芯、采集植物浆果/球茎均无描边而不自知），道具窗口
    2026-10-14 实证定位。`octa_geo` / `tube_geo` / `dome_geo` 绕序本就朝外，不受影响。
    推论：任何「逐顶点独立随机抖动」的球体还要防止极点重合顶点被抖散成尖刺
    （改用按顶点坐标算的位置相关抖动，重合顶点得到同一抖动值，保持水密）。
13. **反壳描边必须按材质名分发，不能按对象名**：`MeshBatch.flush()` 后对象名全是
    `GC_M_<材质名>`（如 `GC_M_GC_Blade`），`"Fern" in obj.name` 永远 False。
    跨类别共用一套基础材质但需要不同描边宽度时（蕨叶 0.0030 vs 阔叶 0.0075），
    用**克隆材质**改名（`GC_Broad*`）再按 `obj.data.materials[0].name` 分发。
14. **多段资产（断木）必须分段贴地**：整体只按全局最低点贴地时，第二段的最低点
    不在地面 → 整段悬浮。每段独立下落 `dz_si = base_z - minz_si`，且下移量必须
    **同步折进 segs 的 off**，否则后续断枝桩/苔斑的锚点仍用旧坐标。
15. **横放资产的轴向要避开预览视线**：相机固定在方位角 20°（视线方位 200°），
    倒木轴 azimuth 与 200° 平行时端面正对镜头。判定用 `abs(sin(az - 200°)) < 0.55`
    （对称覆盖同轴与反轴两个方向），命中即转 90°。贴地薄片资产（地毯/浮萍）则相反，
    需要**俯视机位**覆盖默认低机位，否则压成一条线。
16. **Blender 后台脚本异常时退出码仍为 0**：`KeyError` 等崩溃只打 Traceback，
    后台任务照样报 successed，磁盘上留着旧版预览图极易误判「已渲染」。
    判定渲染成功必须 grep 日志中的 `rendered <path>` 行，或核对 png 的 LastWriteTime。
17. **发光珠洗白**：emission 6.0 的光珠只要稍大（scale>1）就在日光预览下成纯白圆顶；
    大尺寸光珠需把该变体的 Emission Strength 压到 ~3.0 保住色相、并缩小珠径。

## 共享设施（供其它建模复用）

`game_grass.py` 除作为生成器外，也是一份可复用的**程序化建模公共设施**。
其它建模脚本（树 / 石材 / 房屋 / 地形 / 道具）可按下述方式直接复用，
避免各窗口重复造轮子：

| 设施 | 说明 |
|---|---|
| `MeshBatch` | 同材质几何批合并（`add()` → `flush()`），性能从千对象降到个位数 |
| `ColoredMeshBatch` | 支持顶点色的批合并（`rock.py` 实现），写入 `Col` 层随 glb 导出为 `COLOR_0` |
| `add_inverted_hull(obj, mat, width)` | 给任意 mesh 对象加 Inverted Hull 描边壳 |
| `blade_geometry(rng, h, width, p)` | 叶片 ribbon 几何（含顶点噪声点），返回 `(verts, faces, path)` |
| `transform_points(verts, tilt, azimuth)` | 先绕 Y 外倾、再绕 Z 转方位角 |
| `sphere_geo(lat, lon)` / `octa_geo()` | 低模球 / 八面体基础几何 |
| `make_mat(name, color, rough, emission, emission_strength)` | Principled 纯色/发光材质 |
| `clear_scene()` / `render_preview(path, res)` | 场景清理 / EEVEE 渲染 |
| `add_ground(mats, mesh, radius)` | 预览用大扁圆盘地面 |
| `setup_camera_lights(bbox_z, span_xy)` | 紧凑取景相机 + 双太阳灯 + 渐变天光 |
| `_box_geo(w, d, h)` / `_slab_geo(w, d, h)` | 盒体 / 板状几何（6 面法线朝外，见踩坑 #9） |

**动态导入方式**（同 `game_harvest.py` 顶部写法，无需改 sys.path）：

```python
import importlib.util, os
_HERE = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location(
    "game_grass", os.path.join(_HERE, "..", "grass-procedural", "scripts", "game_grass.py"))
gg = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(gg)

mesh = gg.MeshBatch()
v, f, _ = gg.blade_geometry(rng, 0.5, 0.011, dict(segs=6, bend=0.3, droop=0.1, sway=0.05, twist=0.7))
```

**通用程序化生成模式**（从石材建模提炼，跨资产类型复用）：

| 模式 | 场景 | 实现要点 |
|---|---|---|
| **聚集分布** | 晶簇 / 花丛 / 灌木叶团 | 先确定簇中心，每簇 3~5 个元素围绕中心随机偏移，避免完全随机分散 |
| **BFS 相邻面扩散** | 矿脉 / 裂痕 / 藤蔓路径 | 从种子面开始，优先选择共享边且法线方向相近的相邻面扩散，形成连续脉络；随机分叉增加分支感 |
| **分层堆叠** | 卵石堆 / 瓦砾 / 垃圾堆 | 底层元素滚落半埋，中层卡住，上层堆叠；每颗独立旋转+倾斜，模拟重力自然堆叠 |
| **长条结构微弯曲** | 石墙 / 围栏 / 河道 | 沿长度方向施加正弦/余弦偏移，振幅 5%~15% 总长，制造自然弯曲感 |
| **环形排列向内倾斜** | 石圈 / 祭坛 / 防御工事 | N 个元素等距排布于圆周，每个朝向圆心倾斜 5%~15%，底部半埋 |
| **边缘磨损收缩** | 石阶 / 残碑 / 老旧建筑 | 顶部顶点向中心收缩 2%~6%，模拟风化/侵蚀 |

**可移植的「噪声点」片段**（任何「中心线 + 顶点」几何都可套用）：

```python
from mathutils import noise
# centers: 中心线点列；amp: 幅度；scale: 频率；off: 随机相位偏移
for i, c in enumerate(centers):
    t = i / n                      # 基部权重 0 保持扎根，向尖端渐强
    centers[i] = c + noise.noise_vector(c * scale + off) * (amp * t ** 0.9)
```

> 注意：`noise.noise_vector` 是确定性函数，配合固定 `random.Random(seed)` 可保证
> 「同 seed → 同结果」，满足跨窗口同步（`SYNC.md`）的固定种子要求。
> 传入的参数字典若不含 `noise_amp`，`blade_geometry` 经 `p.get("noise_amp", 0.0)`
> 默认关闭噪声，因此共用该函数不会互相污染。

## 导出 .glb

生成后所有几何均为 mesh 对象，脚本已内置导出（自动移除相机 / 灯光 / 地面）：

```python
bpy.ops.export_scene.gltf(filepath="out.glb", export_format="GLB",
                          export_apply=True, use_selection=False)
```

描边几何已内置于各对象第二材质槽，导出时一并包含。
批量导出与 Godot 导入由 `godot/tools/export_all.py`（MANIFEST 中的 `grass` /
`harvest` / `shrubs` / `ferns` / `deadwood` / `water` / `carpet` 等类别）与
`godot/tools/sync.py` 统一处理，新增变体时需同步更新 MANIFEST 与
`check_imports.gd` 的 PATHS。
