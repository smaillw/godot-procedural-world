# 护甲 3D 资产契约（2026-12-15）

本轮新增 24 件护甲独立 GLB（6 部位 × 4 档）+ 24 张图标 + 预览 + 本契约。
只动资产，不改任何 gameplay 代码、不改 `进度总表.md`。

## 1. 命名与路径

| 内容 | 路径 | 命名 |
| --- | --- | --- |
| 模型 | `建模/godot/assets/craft/` | `craft_armor_<slot>_<tier>.glb` |
| 图标 | `建模/godot/assets/icons/craft/` | `craft_armor_<slot>_<tier>.png`（256×256，透明底，无描边） |
| 预览 | `建模/craft-procedural/previews/equipment_20261215/` | 同名 `.png` + `sheet_<slot>.png` + `sheet_all_128.png` |
| 生成脚本 | `建模/craft-procedural/scripts/` | `craft_armor_models.py`（Blender）/ `craft_armor_icons.py`（PIL） |
| 实测数据 | `建模/craft-procedural/` | `equipment_build_20261215.json` / `equipment_validate_20261215.json` |

`slot` ∈ `head / body / shoulders / arms / belt / legs`（= `tools.gd` 的 `ARMOR_SLOTS` 顺序），
`tier` ∈ `straw / hide / iron / obsidian`。

### 与物品 ID 的对应（`item_db.gd`）

| slot | straw | hide | iron | obsidian |
| --- | --- | --- | --- | --- |
| head | `straw_hood` | `hide_hood` | `iron_helm` | `obsidian_helm` |
| body | `straw_vest` | `hide_vest` | `iron_vest` | `obsidian_vest` |
| shoulders | `straw_pads` | `hide_pads` | `iron_pads` | `obsidian_pads` |
| arms | `straw_bracers` | `hide_bracers` | `iron_bracers` | `obsidian_bracers` |
| belt | `straw_belt` | `hide_belt` | `iron_belt` | `obsidian_belt` |
| legs | `straw_wraps` | `hide_wraps` | `iron_wraps` | `obsidian_wraps` |

## 2. 坐标与挂点契约

模型空间 = **角色模型空间**：Y 向上、原点在脚底、+Z 为正前、1 单位 = 1 米
（与 `cartoon_survivor.gd` 一致；导出时 `export_yup=True`，GLB 内 Y 仍是高度）。

约定：

1. **每件 GLB 的原点就是该部位的挂点**，几何已经相对挂点烘好；挂载只需设 `position`，
   `rotation = (0,0,0)`、`scale = (1,1,1)`。
2. 静止姿势的角度（躯干前倾 2.5°、手臂外张 9°/前压 4°、腿外旋 5°、腿缩放 0.906）已烘进几何，
   所以挂点旋转为零，不需要再补偿。
3. 挂点都在**模型根空间**，**不要**把这几件直接挂到带缩放的节点上
   （`Head` 节点带 `(1.27, 1.25, 1.25)` 缩放，直接挂会被拉大）。

| slot | 挂点位置（模型空间，米） | 依据 |
| --- | --- | --- |
| head | `(0.000, 1.105, 0.030)` | `CHIN_Y` 1.105 + 头节点 z 0.030（头/颈枢轴，转头绕它最自然） |
| body | `(0.000, 0.575, 0.000)` | `HIP_Y` 0.575，躯干根 |
| shoulders | `(0.000, 0.999, 0.023)` | 骨盆 + `SHOULDER_LOCAL_Y` 0.425 经 2.5° 躯干前倾 |
| arms | `(0.000, 0.749, 0.044)` | 肩线沿手臂轴 0.255 到肘线 |
| belt | `(0.000, 0.575, 0.000)` | 骨盆中心（腰封绕它一圈） |
| legs | `(0.000, 0.575, 0.000)` | 髋线中心（跨在两条腿上） |

成对件（shoulders / arms / legs）的单侧子挂点，供以后挂到 `ArmL/ArmR`、`LegL/LegR` 用：

| slot | L | R |
| --- | --- | --- |
| shoulders | `(-0.180, 0.999, 0.023)` | `(0.180, 0.999, 0.023)` |
| arms | `(-0.220, 0.749, 0.044)` | `(0.220, 0.749, 0.044)` |
| legs | `(-0.095, 0.575, -0.008)` | `(0.095, 0.575, -0.008)` |

朝向：所有件正面朝 +Z、上方朝 +Y；成对件左右镜像（x 分量取反）。

## 3. 包围盒（实测，模型空间，米）

| slot | x | y（高度） | z（-后 / +前） | 4 档最大偏差 | tri/件 |
| --- | --- | --- | --- | --- | --- |
| head | -0.256 … 0.256 | 0.075 … 0.488 | -0.206 … 0.194 | 9.5 mm（铁：护鼻前伸） | 584–732 |
| body | -0.206 … 0.206 | 0.044 … 0.528 | -0.146 … 0.170 | 8.1 mm（黑曜石：胸口棱面） | 496–616 |
| shoulders | -0.301 … 0.301 | -0.121 … 0.053 | -0.101 … 0.112 | 0.6 mm | 840–1080 |
| arms | -0.308 … 0.308 | -0.230 … 0.008 | -0.062 … 0.079 | 0.0 mm | 608–768 |
| belt | -0.231 … 0.231 | -0.140 … 0.060 | -0.181 … 0.198 | 3.0 mm | 432–472 |
| legs | -0.187 … 0.187 | -0.476 … -0.015 | -0.098 … 0.088 | 8.0 mm | 1088–1336 |

同部位 4 档共用同一套骨架与包络：共有核心件定包络，档位细节只在包络内外 ≤ 10 mm 做，
所以换档不跳位。每件都是纯四边形 + 逐面顶点色 + 平直着色，无贴图（UV 为空占位属性），
材质沿用产线统一的 `QuadVCOL`（`metallic 0` / `roughness 0.92` / `doubleSided`）。

## 4. 四档配色（sRGB，全部取自既有条目，未新增色板）

| tier | body（主体） | trim（收边） | accent（高光/点缀） | 来源 |
| --- | --- | --- | --- | --- |
| straw | 0.47, 0.40, 0.245 | 0.29, 0.23, 0.135 | 0.82, 0.75, 0.52 | `cartoon_survivor.ARMOR_TIERS.straw` main/dark + `item_db.straw_hood` palette[2] |
| hide | 0.34, 0.215, 0.13 | 0.18, 0.105, 0.065 | 0.70, 0.51, 0.34 | `ARMOR_TIERS.hide` + `item_db.hide_hood` palette[2] |
| iron | 0.26, 0.29, 0.33 | 0.15, 0.17, 0.20 | 0.74, 0.78, 0.83 | `ARMOR_TIERS.iron` + `item_db.iron_vest` palette[2] |
| obsidian | 0.095, 0.09, 0.125 | 0.19, 0.18, 0.25 | 0.55, 0.42, 0.70 | `ARMOR_TIERS.obsidian` main/dark（dark 就是玻璃亮边）+ `item_db.obsidian_*` palette[2] |

草编的编织带用「body × 1.32」提亮一级（不新增色板条目，只做明度分级），
绳结沿用 `cartoon_survivor.ROPE`。四档在 128 px 下仍可一眼分开：
草=暖黄、皮=深棕、铁=冷灰、黑曜石=近黑 + 紫边。

## 5. 图标与预览

- 图标 256×256、RGBA 透明底、**无描边**、内容长边占 86%、居中；
  提亮沿用 `icon_finish.py` 的 `LIFT_GAMMA 0.90 / LIFT_GAIN 1.10`（与既有 53 张同亮度）。
  注意：既有图标是「2 px 描边」口径，本轮按需求做成无描边，两者风格不同，属预期。
- `item_db.icon_path()` 会优先取 `assets/icons/craft/<id>.png`，所以只要按物品 ID 改个名即可复用；
  本轮文件名是 `craft_armor_<slot>_<tier>.png`（资产口径），没有动 `item_db` 的映射。
- 预览：`previews/equipment_20261215/craft_armor_<slot>_<tier>.png`（780²，带地面）；
  对照图 `sheet_<slot>.png`（4 档一排）/ `sheet_all_128.png`（6×4 总览）。

## 6. 重建与校验

```bash
blender --background --factory-startup \
  --python 建模/craft-procedural/scripts/craft_armor_models.py -- --all --icons --preview \
  --outdir    建模/godot/assets/craft \
  --icondir   建模/godot/assets/icons/craft \
  --prevdir   建模/craft-procedural/previews/equipment_20261215

python3 建模/craft-procedural/scripts/craft_armor_icons.py      # 图标收口（需 PIL，无描边）
blender ... craft_armor_models.py -- --all --verify               # GLB 重导入校验
```

本轮实测：Blender **4.5.0** headless（`--background --factory-startup`）重建 24 件，
再逐件 `bpy.ops.import_scene.gltf` 回读：**24/24 导入通过**，`COLOR_0` 顶点色齐全，
节点无平移（原点即挂点），包围盒与上表一致。

## 7. 未做与已知偏差

- **没有做引擎内验证**：本机没有 Godot 4.7.2，`assets/craft/` 里既有的 GLB 是带 `.import` 的，
  新增 24 件目前**缺 `.import`**，需要在装了 Godot 的环境里跑一次 `godot --headless --import` 才会出现在资源库。
- 未改任何 gameplay 代码；角色身上的甲片仍由 `cartoon_survivor.gd` 程序化生成，这 24 件是独立资产。
- 记录一处既有不一致（**本轮不修**）：`player_gear.gd` 的 `TIERS` 只有 straw/hide/iron 三档，
  `TIERS.get(tier, TIERS["straw"])` 会把 obsidian 回落成草编色；而 `cartoon_survivor.ARMOR_TIERS` 是 4 档。
  另外 `player_gear.gd` 的头部甲片盒子按「头宽 ±0.075 / 发顶 1.42」摆，和当前素体（头半宽 0.23、发顶 1.52）对不上，
  疑似旧尺寸残留——这属于代码侧问题，按本轮约定不动。
