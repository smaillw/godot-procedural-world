# 角色风格 C：版画 / 线描（3–5 天试水记录）

日期：2026-11-27
工程：`D:\游戏\建模\godot`（Godot 4.7.2）

## 1. 结论先行

- **路线成立**：限量色 + 墨线 + 方形硬边，在 4.5 m 机位能读成「印刷海报」，不是贴图糊在盒子上。
- **推荐配置**：方形几何（`square_geo=true`）+ 木刻图集（`char_caveman_wood.png`）+ `character_wood.gdshader` 的 mode 0（三阶：纸白 / 赭石 / 墨）+ 3.2 px 反壳描边。记为 **D**。
- **不推荐**：圆角 0.012 + 反壳描边（E），圆角转角处描边锯齿/重影；世界坐标 shader 排线（B/C），4.5 m 下不可读。

## 2. 管线

1. `tools_scratch/make_wood_skin.py`
   - 读 `assets/tex/char_caveman_skin.png`（512×512 RGBA）
   - 6 色固定盘做 RGB 最近色量化：墨 / 深褐 / 兽皮 / 中赭 / 皮肤 / 纸白
   - 原图灰度 `FIND_EDGES`（阈值 26）+ `MaxFilter(3)` 得边界，涂墨色
   - 输出 `assets/tex/char_caveman_wood.png`，alpha 保留（斗篷撕边继续靠 alpha cut）
2. `shaders/character_wood.gdshader` mode 0
   - `col = c_paper`；`lum<0.740 → c_mid`（赭石皮肤）；`lum<0.450 → c_ink`（头发/兽皮/腰带）
   - `ALBEDO = pow(col, 2.2)`，另叠 2% 纸纹
3. `tools_scratch/caveman_round_model.gd` style 7/9
   - style 7 = 木刻图集 + 方形 + 3.2 px；style 9 = 原始图集 + 方形 + 3.2 px（对照）
4. `tools_scratch/style_probe.tscn` 出 0/35/90/145/walk35/head 六张

## 3. 已验证的死路

- **shader 世界坐标排线**：`hatch_freq` 24–34、线宽 1 cm，在 4.5 m 机位只有约 1 px。
  - 全身按亮度加权 → 读成砂纸噪点；
  - 只压背光面 → 3/4 视角看不到线；
  - 把主光翻到右前 → 暗面仍太窄。
- **图集里加白色阴刻短线**：512 图集上画 569 条纸白短划，近景像撒盐/划痕，远景消失。已移除。
- **圆角 + 反壳描边**：0.012 圆角的转角处出现 1 px 锯齿/重影，不如方形干净。

## 4. 与概念图的差距（下一轮可做）

| 概念图 | 当前 D | 处理建议 |
| --- | --- | --- |
| 白/奶油色毛皮胸甲 | 黑色兽皮胸兜 | 图集按 UV 区域把前胸兽皮改纸白，并加墨色短排线 |
| 披风背面赭石几何纹 | 纯黑背面 | 图集背面区域加赭石符号（低成本、辨识度高） |
| 全身排线阴影 | 纯平涂 | 只在小面积暗部（腋下/大腿内侧）画短排线，别做全身 |
| 发束/胡须 | 黑色块 | 头发几何壳仍未拍板；可先在贴图上刻 3–4 道纸白分缕 |

## 5. 待拍板

1. 主方案选 **D（带图集内线）** 还是 **F（纯平涂，更干净）**。
2. 兽皮保持**纯黑**（对比强、剪影清楚）还是提亮成褐色（层次多、但远景会糊）。
3. 是否追加「披风背面赭石纹」这一项（约半天）。

## 6. 复现命令

```powershell
python 'D:\游戏\建模\godot\tools_scratch\make_wood_skin.py'
& 'D:\游戏\tools\godot\Godot_v4.7.2-stable_win64_console.exe' --headless --path 'D:\游戏\建模\godot' --import
& 'D:\游戏\tools\godot\Godot_v4.7.2-stable_win64_console.exe' --path 'D:\游戏\建模\godot' 'tools_scratch/style_probe.tscn'
python 'D:\游戏\建模\godot\tools_scratch\compose_wood.py'
```
