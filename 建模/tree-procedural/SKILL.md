---
name: world-tree-procedural
description: Blender 程序化生成游戏小树（异世界风 · 饥荒粗黑描边 · 纯 bpy 管线）。含 5 种异世界变体（与草簇一一配套）与 6 种现实树种（松/柳/橡/白桦/樱/棕榈，各带专属树形与叶片技术），核心技术为空间殖民算法 + 管道模型 + Inverted Hull 反壳描边 + 顶点色 COLOR_0 + MeshBatch 批处理合并。当需要生成/优化程序化小树、风格化描边树、现实树种、或复用树管线共享设施（供其它建模使用）时调用。
---

# 小树程序化生成系统

纯 bpy 管线，零外部插件、零手绘贴图。与 `world-grass-procedural` 同一套技术栈
（Inverted Hull 反壳描边 + 批处理合并 + 种子驱动 + 全 mesh 输出），尺度缩到游戏单位
（2~6m 小树）。

单一脚本 `scripts/game_tree.py`，两条产出线：

- **异世界变体**（`--variant`）：5 种，与 5 种草簇一一配套（苍翠 / 焰秋 / 蓝月灵树 /
  紫晶树 / 绯樱），走「空间殖民树冠 + icosphere 叶团 + 异世界装饰」这条主线。
- **现实树种**（`--species`）：6 种，参考真实树形各配一套生成方案
  （松 / 柳 / 橡 / 白桦 / 樱 / 棕榈），复用上面的调色板与材质，树形与叶片技术不同。

> 历史：本管线从 `world_tree.py`（80m 世界树）派生后尺度缩到游戏单位；
> 早期现实树种实验脚本 `foliage_test.py` 已整体并入本脚本的 SPECIES 注册表。

## 何时使用

- 程序化生成风格化 / 卡通 / 饥荒风小树；现实树种（松柳橡桦樱棕）
- 需要 `.glb` 内置描边几何（Inverted Hull）、饥荒风粗黑描边
- 需要纯 bpy、零 `bpy.ops`（除渲染/导出）的 context-free 建模管线
- **其它建模脚本需要复用树管线的共享设施**（见「共享设施」章节）

## 快速使用

```powershell
$B = "C:\Program Files\Blender Foundation\Blender 4.5\blender.exe"

# 批量渲染预览：5 异世界变体 + 6 现实树种，共 11 张（写 tree-procedural\previews\tree_<key>.png）
& $B --background --factory-startup --python "tree-procedural\scripts\game_tree.py" -- --all

# 单异世界变体导出 .glb（seed 缺省 1）
& $B --background --factory-startup --python "tree-procedural\scripts\game_tree.py" -- --variant glowmoon 7 --export out.glb

# 单现实树种导出 .glb
& $B --background --factory-startup --python "tree-procedural\scripts\game_tree.py" -- --species pine 3 --export out.glb

# scale 档位：1.6x 乔木层 / 2.4x 优势木层（森林垂直分层）
& $B --background --factory-startup --python "tree-procedural\scripts\game_tree.py" -- --variant verdant 1 --scale 1.6 --export tall.glb
```

参数：`--all` / `--variant <key>` / `--species <key>` / `--seed <n>` /
`--render <png>` / `--export <glb>` / `--outdir <dir>` / `--scale <float>`。

- `--all` 依次构建 **5 变体 + 6 树种**；`--variant X` / `--species Y` 可与 `--all`
  搭配只跑其中一个。
- 批量种子固定 `seed + idx*101`（idx = 声明顺序：先 5 变体，后 6 树种），
  与 `godot/tools/export_all.py` 的 MANIFEST 完全一致。

## 核心技术栈

| 技术 | 作用 | 关键函数 |
|---|---|---|
| **空间殖民算法** (Runions 2007) | 树冠自然填充，不同种子形态差异大 | `space_colonization()` |
| **管道模型** (Pipe Model) | 枝干粗细自然过渡：r² = Σ(child r²) | `space_colonization()` 内 |
| **Bezier 曲线 + bevel** | 枝干管状几何，radius 控制粗细渐变 | `CurveBatch`, `make_trunk` |
| **Inverted Hull 反壳描边** | `.glb` 内置黑边，饥荒风核心 | `add_inverted_hull()` |
| **顶点色色彩噪声** | 树干/叶团色调微差，破单调；导出为 glTF `COLOR_0` | `_apply_vcol()` + `_add_vcol_mul()` |
| **批处理合并** | 同材质几何合并为 1 对象，性能从千对象降至个位数 | `MeshBatch`, `CurveBatch` |
| **专属树形构建器** | 松（轮生枝）/ 棕榈（放射叶枝）非空间殖民树形 | `_build_pine()` / `_build_palm()` |
| **多叶片技术** | 叶团 / 棱面块 / 卡片扇 / 单叶散布 | `_grow_leaves` / `_leaves_faceted` / `_leaves_cards` / `_leaves_scatter` |
| **程序化树皮噪声** | 双频 Noise → Bump，无贴图凹凸（仅影响 Blender 预览） | `_add_bark_noise()` |
| **Icosphere / 低模球** | 叶子用二十面体球，无 UV 球两极汇聚 | `icosphere_geo()`, `add_icosphere()` |
| **种子驱动** | 同 seed 复现，跨窗口一致 | `random.Random(seed)` |

## 流水线

```
参数(变体 shape 覆盖 + 树种 form 覆盖) → 场景清理 → 材质(树皮噪声/顶点色/描边)
  → 主干曲线 + 板根 → 分支（空间殖民 或 专属 builder）
  → 叶片(按 foliage 分派) → 装饰(果实/晶体) → 苔藓
  → 曲线转 mesh → 反壳描边(叶团按 hull 决定) → 量尺寸
  → 相机灯光 → 渲染预览 / 导出 .glb
```

## 关键参数（`BASE_PARAMS` 字典）

| 参数 | 默认 | 说明 |
|---|---|---|
| `trunk_h` | 4.2 | 主干高度(m)；可配合 `scale` 档位系统获得森林垂直分层 |
| `trunk_bevel` / `trunk_bevel_res` | 0.16 / 3 | 主干管半径 / 管边数（游戏资产取低模） |
| `amp` | (0.16, 0.07, 0.03) | 三频正弦扭曲振幅 |
| `n_roots` / `root_bevel` | 6 / 0.10 | 根部撑脚数量 / 管半径 |
| `sc.n_attractors` | 170 | 空间殖民吸引子数（树冠密度） |
| `sc.influence_dist` / `sc.kill_dist` | 1.5 / 0.40 | 吸引子影响半径 / 杀死半径 |
| `sc.step` / `sc.up_bias` / `sc.gravity` | 0.26 / 0.22 / 0.035 | 生长步长 / 向上偏置 / 重力下垂 |
| `branch_start` | 0.55 | 分枝起点（主干高度比例，避免光秃长干） |
| `leaf_r` / `leaf_sub` | (0.16, 0.32) / 0.05 | 叶团半径范围 / 叶团散布系数（已加大保证树冠饱满） |
| `canopy_dx/dy/dz` | 0.50 / 0.50 / **0.52** | 树冠椭球半径（相对 trunk_h 比例，已从 0.40 调大） |
| `canopy_lift` | **0.14** | 树冠中心相对主干顶的抬升比例（已从 0.08 上提，避免树冠贴顶成盘） |
| `color_noise_amp` / `color_noise_scale` | **0.14** / 5.0 | **顶点色噪声**：亮度扰动幅度(±) / 频率 |
| `outline_bark` / `outline_leaf` / `outline_moss` | 0.013 / 0.013 / 0.006 | 树干 / 叶团 / 苔藓描边宽度(m)；scale 放大时用 s^0.7 非线性避免大树描边过粗 |
| `leaf_droop` | 0.0 | scatter 叶片的额外下垂量（柳树用 0.45） |
| `card_l` | (0.42, 0.64) | cards 叶片长度范围(m)（樱花覆写为 0.34~0.52） |
| `scale` | 1.0 | **高度档位系统**：1.0 亚乔木(4.5~8m) / 1.6 乔木(7~13m) / 2.4 优势木(10~20m)；`_apply_scale()` 等比放大 trunk_h/bevel/root_bevel/amp/leaf_r/sc 距离参数，outline s^0.7 非线性，比例参数不变 |

变体用 `shape=dict(...)`、树种用 `form=dict(...)`（含 `sc=dict(...)` 子覆盖）
覆盖任意基础参数，优先级高于 BASE_PARAMS。

## 变体表

异世界变体（`--variant`，5 种，与草簇同名同序）：

| key | 名称 | 特点 | 装饰 |
|---|---|---|---|
| `verdant` | 苍翠阔叶 | 基础配置 | — |
| `ember` | 焰秋 | 暖橙叶、矮宽冠 | — |
| `glowmoon` | 蓝月灵树 | 青蓝叶、发光叶+果实 | 发光果实×22 |
| `amethyst` | 紫晶树 | 高干、嵌紫晶碎片 | 晶体×14 |
| `blossom` | 绯樱 | 粉叶、宽冠 | — |

现实树种（`--species`，6 种）：

| key | 名称 | 调色板 | 树形 builder | 叶片技术 | 描边 |
|---|---|---|---|---|---|
| `pine` | 松树 | pine（深绿） | `pine`：主干 7 层轮生枝圈，下层下垂 / 上层上翘 | 枝上 icosphere 针叶团 | 是 |
| `willow` | 柳树 | verdant | `sc`：高重力垂枝 | `scatter` 细叶帘幕（`leaf_droop=0.45`） | 否（卡片） |
| `oak` | 橡树 | ember | `sc`：短粗干 + 宽扁冠 | `faceted` 棱面碎块叶团 | 是 |
| `birch` | 白桦 | birch（白干） | `sc`：细干窄椭圆冠 | `sphere` 小叶团疏布 | 是 |
| `cherry` | 樱花树 | blossom | `sc`：伞形宽冠 | `cards` 粉色叶卡片扇 | 否（卡片） |
| `palm` | 棕榈 | palm | `palm`：主干顶端 9 根放射叶枝 | 沿枝两侧铺羽状叶卡片 | 否（卡片） |

## 硬约束（不可违反）

1. **全程不调用 `bpy.ops`**（除 `render.render` / `export_scene.gltf`），避免 context 依赖
2. **导出 `.glb` 必须内置 Inverted Hull 描边几何**（描边壳与原 mesh 共对象的第二材质槽）
3. **开放面片叶片（`cards` / `scatter`）绝不能加反壳描边**：卡片是单层开放面，加反壳会
   沿边缘外扩成黑边糊片 → 树种注册表里必须 `hull=False`；只有闭合体（icosphere 叶团）
   才可加反壳
4. **曲线必须全部 `curves_to_mesh()` 转 mesh**，无 curve 对象残留
5. **顶点色在导出前任何重建 mesh 的步骤都必须补回**（见踩坑 #3）
6. **去饱和大地色系；发光用小面积高发光点**（避免强日光预览下大面积发光洗白）
7. **亚乔木层高度 4.5~8m**，与草簇/石材比例协调；通过 `scale` 档位系统可生成 1.6x 乔木层(7~13m) / 2.4x 优势木层(10~20m)，制造森林垂直层次；地面仅预览用，导出前剔除

## 踩坑记录

1. **Inverted Hull 背面剔除方向**：描边壳法线已翻转，描边材质必须 `use_backface_culling = True`
   才会只渲染外层黑边；设为 False 会让描边覆盖整个表面。
2. **`Object.data` 不能跨类型赋值**：曲线转 mesh 必须新建 mesh 对象替换，不能直接
   `obj.data = new_mesh`。
3. **`add_inverted_hull()` 会重建 mesh，导致顶点色层丢失**：它把本体面 + 描边壳
   `from_pydata` 成新 mesh，若不显式补回 `Col`，材质读不到顶点色 → 整片渲染成黑。
   已在函数内复制 `prev_cols` 并在新 mesh 上重建 `Col`（本体顶点沿用原色，描边顶点给白）。
4. **glTF 导出器不导出程序化材质噪声节点**（Noise Texture / Bump）：树皮噪声只影响
   Blender 预览；要让色调微差随 `.glb` 生效，**必须走顶点色 COLOR_0**（本项目已采用）。
5. **手写的 `sphere_geo` 面绕序必须朝外（四边形 `(a,d,c,b)`）**：绕序朝内时 EEVEE 渲染
   会自动翻转背面法线、外观无异常；但 Inverted Hull 沿 bmesh 顶点法线外扩，绕序朝内 →
   描边壳被缩进体内 → **描边彻底不渲染**（苔藓/果实曾长期无描边而不自知）。
   `icosphere_geo` / `octa_geo` 绕序本就朝外，不受影响。
6. **空间殖民吸引子必须避开主干轴线**（`math.hypot(a.x, a.y) < 0.50` 则剔除）：否则吸引子
   在树干中段采样会导致树干鼓包、光秃长干。
7. **树干中段「光秃长干」**：`branch_start` 取主干中上段；树冠生成还需主干轴桥接兜底
   （初始节点附近无点火吸引子时补桥接点），避免部分种子出现无树冠异常。
8. **大冠树（橡/柳/樱）粗枝起点贴近主干会在树干上留生硬的粗枝疙瘩**：属正常表现，
   若需弱化可抬高 `branch_start` 或减小 `trunk_bevel`。

## 共享设施（供其它建模复用）

`game_tree.py` 除作为生成器外，也是一份可复用的**程序化建模公共设施**。
其它建模脚本（石材 / 房屋 / 地形 / 道具）可按下述方式直接复用，
避免各窗口重复造轮子：

| 设施 | 说明 |
|---|---|
| `MeshBatch(vcol_amp, vcol_scale)` | 同材质几何批合并（`add()` → `flush()`），可选写入 `Col` 顶点色（COLOR_0） |
| `CurveBatch(name, bevel_res)` | 同材质 Bezier 曲线合并（`add(points, radii)` → `finish(mat)`） |
| `curves_to_mesh(curve_obj)` | 曲线对象 → mesh 对象（`to_mesh` + bmesh，不用 bpy.ops） |
| `add_inverted_hull(obj, mat, width)` | 给任意 mesh 对象加 Inverted Hull 描边壳（含顶点色保留） |
| `space_colonization(rng, origin, center, size, curves)` | 空间殖民 + 管道模型，返回叶点 |
| `make_trunk(rng, curves)` / `make_roots(rng, curves)` | 扭曲主干 / 板根曲线 |
| `sphere_geo(lat, lon)` / `icosphere_geo(subdiv)` / `octa_geo()` | 低模球 / 二十面体球 / 八面体几何 |
| `make_mat(name, color, rough, emission, emission_strength)` | Principled 纯色/发光材质 |
| `_apply_vcol(mesh, amp, scale, off)` / `_add_vcol_mul(mat)` | 写入 / 消费顶点色层（COLOR_0） |
| `_measure_scene()` | 量取场景尺寸（跳过地面），返回 `(maxz, span_xy, n_vert)` |
| `_render_and_export(mats, mesh, maxz, span, render, export)` | 预览渲染 + 导出 `.glb`（自动剔除相机/灯光/地面） |
| `clear_scene()` / `render_preview(path, res)` | 场景清理 / EEVEE 渲染 |
| `add_ground(mats, mesh, radius)` / `setup_camera_lights(bbox_z, span_xy)` | 预览地面 / 取景相机 + 双太阳灯 + 渐变天光 |

**动态导入方式**（`sys.path` 注入后 `import game_tree`）：

```python
import sys, os
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__))))
import game_tree as gt

mesh = gt.MeshBatch(gt.BASE_PARAMS["color_noise_amp"], gt.BASE_PARAMS["color_noise_scale"])
v, f = gt.icosphere_geo(subdiv=1)
mesh.add(gt.make_mat("X", (0.3, 0.4, 0.2)), v, f, loc=(0, 0, 1.0))
```

## 导出 .glb

生成后所有几何均为 mesh 对象，脚本已内置导出（自动移除相机 / 灯光 / 地面）：

```python
bpy.ops.export_scene.gltf(filepath="out.glb", export_format="GLB",
                          export_apply=True, use_selection=False)
```

描边几何已内置于各对象第二材质槽，导出时一并包含。
批量导出与 Godot 导入由 `godot/tools/export_all.py`（MANIFEST 的 `trees` 类，含 5 变体 +
6 树种）与 `godot/tools/sync.py` 统一处理；**新增变体/树种时需同步更新 MANIFEST 与
`check_imports.gd` 的 PATHS**，并按 `SYNC.md` 协议追加一行 `trees` 同步请求。
