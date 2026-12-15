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
4. **运行时挂载（2026-12-15 接入轮）**：`cartoon_survivor.gd` 用「节点静止变换的逆 × 挂点平移」
   作为挂载变换——Head 的缩放被逆变换抵消，转头/摆臂/屈膝时甲片跟着关节走。
   成对件（shoulders / arms / legs）是一整张跨左右两侧的网格，运行时按三角形重心 x 分给
   `ArmL/R`、`ElbowL/R`、`LegL/R`；腿再按静止膝线 y（≈ 0.316）切成大腿段与「小腿+靴」。
   裁剪只重写索引缓冲，顶点 / 法线 / 顶点色原样保留，所以四档配色不受影响。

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
| head | -0.256 … 0.256 | 0.075 … 0.483 | -0.208 … 0.192 | 7.0 mm（黑曜石：叠甲外扩） | 548–928 |
| body | -0.207 … 0.207 | 0.045 … 0.528 | -0.148 … 0.170 | 9.0 mm（黑曜石：叠甲外扩） | 420–800 |
| shoulders | -0.301 … 0.301 | -0.112 … 0.052 | -0.101 … 0.112 | 0.6 mm | 848–1344 |
| arms | -0.309 … 0.309 | -0.230 … 0.008 | -0.062 … 0.080 | 1.0 mm | 576–968 |
| belt | -0.231 … 0.231 | -0.140 … 0.060 | -0.180 … 0.195 | 3.0 mm | 360–732 |
| legs | -0.185 … 0.185 | -0.476 … -0.016 | -0.096 … 0.085 | 5.0 mm | 1080–1576 |

同部位 4 档共用同一套骨架与包络：共有核心件定包络，档位细节只在包络内外 ≤ 10 mm 做，
所以换档不跳位。每件都是纯四边形 + 逐面顶点色 + 平直着色，无贴图（UV 为空占位属性），
材质沿用产线统一的 `QuadVCOL`（`metallic 0` / `roughness 0.92` / `doubleSided`）。

### 3.1 档位递进（2026-12-15 重做：低档→高档，面数与零件数严格递增）

| slot | 草编 straw（最粗朴） | 兽皮 hide | 铁 iron | 黑曜石 obsidian（最精致） |
| --- | --- | --- | --- | --- |
| head | 548　1 道宽编箍 + 3 撮毛边 | 680　两侧叠片护耳 + 一圈缝线 | 796　2 道锻打倒角 + 护颊板 + 顶脊 + 2 加强筋 + 8 铆钉 | 928　3 层叠甲 + 2 道抛光倒角 + 4 块棱面 + 6 条紫嵌线 + 4 角包片 |
| body | 420　1 道横编箍 + 前腰结 | 528　毛领叠片 + 缝线 + 前后下摆皮片 + 骨扣 | 648　3 条竖锻缝 + 护喉圈 + 龙骨 + 2 倒角箍 + 4 铆钉 | 800　前后菱形嵌板 + 3 层叠甲 + 2 抛光倒角 + 4 条侧嵌线 + 6 铆点 |
| shoulders | 848　每片 1 道粗编箍 | 920　叠层皮革贴片 + 缝线 + 皮条 + 骨扣 | 1128　上/下两道锻打倒角 + 加强筋 + 4 铆钉 | 1344　3 层叠片 + 2 道抛光倒角 + 2 条紫嵌线 + 角包片 |
| arms | 576　每只 1 道麻绳箍 | 664　腕口叠皮 + 缝线 + 皮条 + 骨扣 | 800　肘口/腕口两道倒角 + 前臂龙骨 + 6 铆钉 | 968　3 层叠片 + 2 道抛光倒角 + 2 条紫嵌线 + 端头包片 |
| belt | 360　1 道粗编腰带 + 绳结 | 480　腰带箍 + 3 片叠皮 + 骨扣 + 4 处缝线 | 592　4 段甲叶 + 2 道倒角 + 腰扣 + 4 铆钉 + 2 竖筋 | 732　4 段叠层甲叶 + 3 道抛光倒角 + 棱面 + 4 铆点 + 2 紫嵌线 |
| legs | 1080　每腿 1 道麻绳箍 + 压条 | 1264　膝下叠片 + 缝线 + 皮条 + 骨扣 + 踝部缝线 | 1392　大腿/小腿各 1 道倒角 + 前后龙骨 + 4 铆钉 + 膝口压边 | 1576　大腿 3 层 + 小腿 2 层叠片 + 2 道抛光倒角 + 膝前棱面 + 紫嵌线 + 踝包片 |

递进规则（重建时必须守住，避免倒挂）：

1. 同部位 `tri(straw) < tri(hide) < tri(iron) < tri(obsidian)`，相邻档步长 ≥ 6%；
   最高档为最低档的 1.45–2.0 倍。
2. 零件数同样单调：草编 2–3 件（箍 + 毛边/绳结）→ 兽皮 + 叠片 + 缝线 → 铁 + 倒角 + 铆钉 + 筋
   → 黑曜石 + 多层叠甲 + 抛光倒角 + 玻璃嵌线 + 包片。
3. 「倒角」只出现在铁与黑曜石（`bevel_ring` / `bevel_tube` 3 段截面）；
   「缝线」只出现在草编（粗结）与兽皮（细缝）；玻璃紫边只出现在黑曜石。低档不得借用高档的收边语言。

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
- 图标随档位重出：草编只看得见一道编箍 + 毛边，兽皮多出叠片与缝点，铁多出倒角/铆钉，
  黑曜石能看出多层叠甲与紫玻璃边——128 px 下四档按「细节密度」也能分开，不只靠颜色。
- 图标是按**资产口径**命名的（`craft_armor_<slot>_<tier>.png`），和物品 ID 不同名；
  `item_db.gd` 的 `ARMOR_ICON` 表把 24 个物品 ID 显式映射到这些文件名，`icon_path()` 命中即返回，
  没命中才走原来的 `craft3d/<id>.png` → `craft/<id>.png`。既有 53 张描边图标一个字节都没动。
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

档位递进已按 3.1 校验（2026-12-15 重做后）：每部位 4 档 tri 严格递增、相邻步长 ≥ 6%——

```
head       548 <  680 <  796 <  928
body       420 <  528 <  648 <  800
shoulders  848 <  920 < 1128 < 1344
arms       576 <  664 <  800 <  968
belt       360 <  480 <  592 <  732
legs      1080 < 1264 < 1392 < 1576
```

无任何一档出现「低档比高档更细」的倒挂。

## 7. 未做与已知偏差

- **没有做引擎内验证**：本机没有 Godot 4.7.2，`assets/craft/` 里既有的 GLB 是带 `.import` 的，
  新增 24 件目前**缺 `.import`**，需要在装了 Godot 的环境里跑一次 `godot --headless --import` 才会出现在资源库。
- **已接入引擎（2026-12-15 接入轮）**：`cartoon_survivor.gd` 的 `apply_loadout / set_slot_armor` 按
  slot + tier 加载 `craft_armor_<slot>_<tier>.glb`，只显示已装备部位、未装备隐藏；
  GLB 缺失（未导入 / 资源被清）时自动回退 `cartoon_survivor.gd` 里的程序化甲片，不会空位或崩。
  24 张图标经 `item_db.gd` 的 `ARMOR_ICON` 显式映射接进物品 / 装备 UI，既有 53 张描边图标未动。
- 已修（同轮）：`player_gear.gd` 的 `TIERS` 补齐 `obsidian`（四档配色与 `cartoon_survivor.ARMOR_TIERS`
  一一对齐，黑曜石不再回落成草编色）；头部甲片盒子按头半宽 0.230 / 发顶 1.52 / 头枢轴 1.105 重摆。
