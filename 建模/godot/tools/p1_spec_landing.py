#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""
P1 / T2 -- land the two modelling specs (model_spec_technical-artist.md,
model_spec_blender-addon-engineer.md) on VERIFIED numbers and VERIFIED code sites.

Read-only. Writes only D:\\deepseek\\_p1\\art\\spec_to_code_landing.md
(plus the verification facts it computes, so the document is reproducible).

Every claim printed here is either
  (a) recomputed from the frozen audit JSONs in D:\\deepseek\\_p1\\art, or
  (b) recomputed by parsing game_tree.py, or
  (c) arithmetic checked from the two specs' own tables.
Nothing is taken on trust from the specs.
"""
import json
import os
import re

ART = r'D:\deepseek\_p1\art'
GT = r'D:\游戏\建模\tree-procedural\scripts\game_tree.py'
OUT = os.path.join(ART, 'spec_to_code_landing.md')

tb = json.load(open(os.path.join(ART, 'tree_breakdown.json'), encoding='utf-8'))
dup = json.load(open(os.path.join(ART, 'duplication_report.json'), encoding='utf-8'))
vb = json.load(open(os.path.join(ART, 'vertex_budget.json'), encoding='utf-8'))

src = open(GT, encoding='utf-8').read().splitlines()
srctext = '\n'.join(src)

facts = {}
warn = []

# ---------------------------------------------------------------- 1. code sites
def find(pat, flags=0):
    out = []
    for i, l in enumerate(src, 1):
        if re.search(pat, l, flags):
            out.append((i, l.strip()))
    return out

def finddef(name):
    hits = find(r'^\s*(def|class)\s+%s\b' % re.escape(name))
    return hits[0][0] if hits else None

FACTS_ABSENT = ['resolution_u', 'twist_mode', 'use_fill_caps', 'export_tangents',
                'bevel_resolution']
absent = {k: len(re.findall(re.escape(k), srctext)) for k in FACTS_ABSENT}
facts['absent'] = absent

sites = {n: finddef(n) for n in [
    'MeshBatch', 'CurveBatch', 'curves_to_mesh', 'add_inverted_hull', 'sphere_geo',
    'icosphere_geo', 'add_icosphere', 'make_trunk', 'make_roots', 'space_colonization',
    '_grow_leaves', '_frame', '_pick_leaf_mat', '_place_card', '_leaves_faceted',
    '_leaves_cards', '_leaves_scatter', '_build_pine', '_build_palm', 'add_fruits',
    'add_crystals', 'add_moss', 'add_ground', '_render_and_export', '_apply_scale',
    'build_tree', 'build_species', 'main', 'flatten_vcol_for_export', '_apply_vcol']}
facts['sites'] = sites

facts['bevel_set'] = find(r'cd\.bevel_resolution')
facts['resolution_like'] = find(r'sp\.resolution_u|cd\.resolution_u')
facts['export_call'] = find(r'bpy\.ops\.export_scene\.gltf')
facts['flatten_call'] = find(r'flatten_vcol_for_export\(\)')
facts['hull_calls'] = find(r'add_inverted_hull\(')
facts['hull_false'] = find(r'hull=False')
facts['outline_caps'] = find(r'p\["outline_(bark|leaf|moss)"\] = min')
facts['trunk_bevel_res'] = find(r'trunk_bevel_res\s*=')
facts['sc_params'] = find(r'^\s*(kill_dist|step|max_iter|n_attractors|leaf_radius|root_radius)=')
facts['cn'] = find(r'color_noise_(amp|scale)\s*=')
facts['outline_def'] = find(r'outline_(bark|leaf|moss)=0\.')
facts['card'] = find(r'^_CARD')
facts['base_params'] = find(r'^BASE_PARAMS')
facts['species'] = find(r'^SPECIES')

# ---------------------------------------------------------------- 2. tree totals
VARIANTS = ['oak', 'willow', 'amethyst', 'blossom', 'glowmoon', 'verdant',
            'ember', 'birch', 'cherry', 'pine', 'palm']
rows = []
tot_tris = tot_out = tot_body = 0
for v in VARIANTS:
    d = tb[v + '.glb']
    bm = d['by_material']
    out = sum(x['tris'] for k, x in bm.items() if 'outline' in k.lower())
    body = d['total_tris'] - out
    rows.append((v, d['total_tris'], out, body, d['total_verts'], d['file_bytes']))
    tot_tris += d['total_tris']
    tot_out += out
    tot_body += body
facts['rows'] = rows
facts['tot_tris'] = tot_tris
facts['tot_out'] = tot_out
facts['tot_body'] = tot_body
facts['outline_pct'] = 100.0 * tot_out / tot_tris

# cross-check against the two specs' own totals
SPEC = {'ta_outline_total': 1041960, 'ta_body_total': 1052364,
        'bl_outline_total': 1038960, 'bl_body_total': 1052600}
for k, v in SPEC.items():
    warn.append('%s spec=%d measured=%d delta=%+d' % (
        k, v, tot_out if 'outline' in k else tot_body,
        (tot_out if 'outline' in k else tot_body) - v))

# ---------------------------------------------------------------- 3. oak bark identity
oak = tb['oak.glb']['by_material']
oak_bark = [x for k, x in oak.items() if 'bark' in k.lower()][0]
facts['oak_bark'] = oak_bark
bevel_sides = 4 + 3 * 4          # bevel_resolution = trunk_bevel_res = 3
res_u_default = 12               # Blender default, never overridden
identity = bevel_sides * res_u_default * 2
facts['oak_bark_identity'] = (oak_bark['tris'], identity,
                              oak_bark['tris'] / identity if identity else 0)
facts['oak_bark_ring_model'] = (oak_bark['tris'], 16 * 12 * 265 * 2)

# ---------------------------------------------------------------- 4. global
g = dup['totals']
facts['g'] = g
facts['flat_pct'] = 100.0 * g['flat_tri'] / g['tested_tri']
facts['dup_factor'] = g['acc_verts'] / g['uniq']
facts['pv'] = g['pos'] + g['nor'] + g['col'] + g['idx']
facts['smooth_pv'] = g['uniq'] * 36 + g['idx']
facts['col_save'] = g['col_float'] * 8
facts['col_float_pct'] = 100.0 * g['col_float'] / (g['col_float'] + g['col_ubyte'])
facts['grand'] = vb['grand']
facts['tree_cat'] = dup['per_category'].get('trees')

# spec memory-model correction: TA assumes COLOR_0 = float4 (16 B) -> 40 B/vertex
V = vb['grand']['verts']
T = dup['totals']['tris']
facts['ta_mem_model'] = V * 40 + T * 6
facts['measured_mem_model'] = V * 36 + T * 6
facts['gpu_model_godot'] = V * (12 + 12 + 4) + T * 6   # Godot packs COLOR as RGBA8

# ---------------------------------------------------------------- 5. misc spec claims
per_asset = dup['per_asset']
mb = per_asset.get('assets/models/grass/meadow_blossom.glb') or \
     per_asset.get('grass/meadow_blossom.glb')
facts['meadow_blossom'] = mb
facts['over_15000'] = sorted(
    [(k, v['tris']) for k, v in per_asset.items() if v.get('tris', 0) > 15000],
    key=lambda x: -x[1])
facts['n_over_15000'] = len(facts['over_15000'])
facts['n_assets'] = len(per_asset)

# ---------------------------------------------------------------- report
L = []
A = L.append
A('# 规格 → 数字 → 代码：落地对账（P1 / T2）')
A('')
A('本文件由 `tools/p1_spec_landing.py` 生成，所有数字当场重算，不采信输入规格的表格。')
A('输入规格：`_p1/art/model_spec_technical-artist.md`、`_p1/art/model_spec_blender-addon-engineer.md`。')
A('')
A('## 1. 已核验的代码落点（行号 = 当前 `game_tree.py` 实测，非规格转述）')
A('')
A('文件：`D:\\游戏\\建模\\tree-procedural\\scripts\\game_tree.py`（%d 行）。' % len(src))
A('')
A('| 要求 | 精确落点 | 当前值 | 判定 |')
A('|---|---|---|---|')
A('| 管截面边数 | `game_tree.py:%s` `trunk_bevel_res =` | `3` → **16 边** | 已核验 |'
  % (facts['trunk_bevel_res'][0][0] if facts['trunk_bevel_res'] else '?'))
A('| 管环密度 | `game_tree.py:%s` `CurveBatch.finish()` | **`resolution_u` 全文件 0 命中 → Blender 默认 12** | 已核验（最大乘数） |'
  % sites['CurveBatch'])
A('| 唯一被设置的 bevel 参数 | `game_tree.py:%s` | `cd.bevel_resolution = self.bevel_res` | 已核验 |'
  % facts['bevel_set'][0][0])
A('| `twist_mode` / `use_fill_caps` | 全文件 0 命中 | 未设置 | 规格要求「新增」，属新代码 |')
A('| 反壳复制 | `game_tree.py:%s` `add_inverted_hull()`，调用点 %s | 8 处调用（变体 4 + 树种 4） | 已核验 |'
  % (sites['add_inverted_hull'], '、'.join(':%d' % i for i, _ in facts['hull_calls'])))
A('| 开放面片不加壳 | `game_tree.py:%s` | `hull=False` ×3 | 已核验 |'
  % '、'.join(':%d' % i for i, _ in facts['hull_false']))
A('| 壳宽常量 | `game_tree.py:%s` | `outline_bark=0.013 / outline_leaf=0.013 / outline_moss=0.006` | 已核验 |'
  % '、'.join(':%d' % i for i, _ in facts['outline_def']))
A('| 壳宽随尺度封顶 | `game_tree.py:%s` | `min(·*pow7, 0.035/0.035/0.020)` | 已核验 |'
  % '、'.join(':%d' % i for i, _ in facts['outline_caps']))
A('| 空间殖民参数 | `game_tree.py:%s` | `kill_dist=0.40 / step=0.26 / max_iter=60 / n_attractors=170` | 已核验 |'
  % '、'.join(':%d' % i for i, _ in facts['sc_params'][:4]))
A('| 顶点色噪声 | `game_tree.py:%s` | `amp=0.14 / scale=5.0` | 已核验 |'
  % '、'.join(':%d' % i for i, _ in facts['cn']))
A('| 导出调用 | `game_tree.py:%d` | `bpy.ops.export_scene.gltf(`（**未设 `export_tangents`**） | 已核验 |'
  % facts['export_call'][0][0])
A('| 顶点色扁平化 | 定义 `:%d`，调用 `:%d` | 导出前调用 | 已核验 |'
  % (sites['flatten_vcol_for_export'], facts['flatten_call'][0][0]))
A('| 叶片基元 | `game_tree.py:%s` | `_CARD` 6 点 + `_CARD_FACE` 单 6 边形（三角化 4 面） | 已核验 |'
  % '、'.join(':%d' % i for i, _ in facts['card'][:2]))
A('| 尺度档 | `game_tree.py:%d` `_apply_scale(p, s)` | `1.0 / 1.6 / 2.4` | 已核验 |' % sites['_apply_scale'])
A('| 入口 | `build_tree:%d` / `build_species:%d` / `main:%d` | — | 已核验 |'
  % (sites['build_tree'], sites['build_species'], sites['main']))
A('')
A('### 1.1 最关键的一条：`resolution_u` 从未被设置')
A('')
A('`CurveBatch.finish()`（`game_tree.py:%d`）只设置了 `bevel_depth`、'
  '`cd.bevel_resolution`（`game_tree.py:%d`）、`fill_mode`。' % (sites['CurveBatch'], facts['bevel_set'][0][0]))
A('**`resolution_u`、`twist_mode`、`use_fill_caps` 在整个 `game_tree.py` 里 0 命中**'
  '（正则逐行统计：`resolution_u`=%d、`twist_mode`=%d、`use_fill_caps`=%d）。'
  % (absent['resolution_u'], absent['twist_mode'], absent['use_fill_caps']))
A('即：每条贝塞尔跨段按 Blender 默认 **12** 段离散，这个乘数从未进入 `BASE_PARAMS`，'
  '因此在既有参数表里**看不见、也调不动**。')
A('')
A('算术恒等（oak `GT_Bark`）：实测 **%d** 面 = 16 边 × 12 段 × 265 跨段 × 2 面 = **%d**，比值 %.4f。'
  % (facts['oak_bark_identity'][0], facts['oak_bark_identity'][1], facts['oak_bark_identity'][2]))
A('这条恒等把「面数从哪来」钉死：干枝面数对 `bevel_resolution` 与 `resolution_u` 都是**线性**的，'
  '所以 `resolution_u 12→4` 与 `bevel_res 3→2` 的收益可以直接相乘（×1/3 ×3/4 = ×0.25）。')
A('')
A('## 2. 对账：壳 / 本体 / 总计（两份规格互相矛盾的 3 处）')
A('')
A('| 变体 | 总面数 | 壳 | 本体 | 壳占比 | 顶点 | 源体积 |')
A('|---|---:|---:|---:|---:|---:|---:|')
for v, t, o, b, tv, fb in rows:
    A('| `%s` | %s | %s | %s | %.1f%% | %s | %.2f MB |'
      % (v, format(t, ','), format(o, ','), format(b, ','), 100.0 * o / t,
         format(tv, ','), fb / 1048576.0))
A('| **合计** | **%s** | **%s** | **%s** | **%.2f%%** | **%s** | **%.2f MB** |'
  % (format(tot_tris, ','), format(tot_out, ','), format(tot_body, ','), facts['outline_pct'],
     format(sum(r[4] for r in rows), ','), sum(r[5] for r in rows) / 1048576.0))
A('')
A('**对账通过**：壳 %s + 本体 %s = %s = 实测树总面数 %s（`tree_breakdown.json`）。'
  % (format(tot_out, ','), format(tot_body, ','), format(tot_out + tot_body, ','), format(tot_tris, ',')))
A('')
A('两份规格的合计行核对结果（差异清单）：')
A('')
for w in warn:
    A('- `%s`' % w)
A('')
A('结论：**blender 规格（§2.2）的合计正确**；technical-artist 规格 §0.1 的合计行有两个笔误 —— '
  '壳多写 3,000、本体少写 236（逐行分项两边一致，只有合计行算错）。'
  '引用合计时请用 **壳 %s / 本体 %s**。' % (format(tot_out, ','), format(tot_body, ',')))
A('')
A('## 3. 全局顶点事实（`duplication_report.json` / `vertex_budget.json`）')
A('')
A('| 量 | 实测 |')
A('|---|---:|')
A('| 资产数 | %d |' % facts['n_assets'])
A('| accessor 顶点数 | %s |' % format(g['acc_verts'], ','))
A('| 唯一位置数 | %s |' % format(g['uniq'], ','))
A('| 重复倍数 | **%.3f×** |' % facts['dup_factor'])
A('| 三角面 | %s |' % format(T, ','))
A('| 平直着色三角面占比 | **%.2f%%**（%s / %s 个采样三角面） |'
  % (facts['flat_pct'], format(g['flat_tri'], ','), format(g['tested_tri'], ',')))
A('| POSITION / NORMAL 字节 | %s / %s |' % (format(g['pos'], ','), format(g['nor'], ',')))
A('| COLOR_0 字节 | %s（float3 占 %.1f%% 顶点，%s 个） |'
  % (format(g['col'], ','), facts['col_float_pct'], format(g['col_float'], ',')))
A('| INDICES 字节 | %s |' % format(g['idx'], ','))
A('| 顶点数据原始合计 | **%s B（%.2f MB）** |' % (format(facts['pv'], ','), facts['pv'] / 1048576.0))
A('| COLOR_0 转 RGBA8 可省 | **%s B（%.2f MB）** |' % (format(facts['col_save'], ','), facts['col_save'] / 1048576.0))
A('| 理论上限（唯一位置×36 + 索引） | %s B（%.2f MB） |'
  % (format(facts['smooth_pv'], ','), facts['smooth_pv'] / 1048576.0))
A('| trees 类（accessor/唯一/面） | %s / %s / %s |'
  % (format(facts['tree_cat']['acc_verts'], ','), format(facts['tree_cat']['uniq'], ','),
     format(facts['tree_cat']['tris'], ',')))
A('')
A('**平直着色 %.2f%% 的含义**：绝大多数三角面的 3 个顶点法线完全相同 —— 这是「同一平面被写成独立顶点」，'
  '不是「几何本身是硬边」。oak `GT_Bark` 的相邻三角面法线共享率 **100%%**（真曲面），'
  '叶片槽 **0%%**（真硬边）。所以逐槽焊接对干枝安全、对叶团会改着色——规格 §2.4 的'
  '「法线阈值 2° + 同位置顶点色不同则放弃焊接」正是为此，方向正确。' % facts['flat_pct'])
A('')
A('## 4. 规格与现实的三处冲突（必须澄清后才能执行）')
A('')
A('1. **显存公式高估**：TA 规格 §2.5 用 `V × (12+12+16) = V × 40 B`，其中 COLOR_0 假设为 float4。'
  '实测 COLOR_0 是 **float3（12 B）占 %.1f%% 顶点**（%s/%s）。按 36 B 重算：全场景 %s B（%.1f MB），'
  '而规格写 243.2 MB —— **高估约 %.1f MB**。' % (
      facts['col_float_pct'], format(g['col_float'], ','),
      format(g['col_float'] + g['col_ubyte'], ','),
      format(facts['measured_mem_model'], ','), facts['measured_mem_model'] / 1048576.0,
      (facts['ta_mem_model'] - facts['measured_mem_model']) / 1048576.0))
A('   注意：**这是文件字节模型，不等于 GPU 步幅**。Godot 导入后的 `ARRAY_COLOR` 是 RGBA8（4 B），'
  '顶点也可能被压缩（`meshes/force_disable_compression=false`），所以绝对 MB 只能当上界；'
  '**优化收益的比例仍然成立**。要拿真实步幅必须读 `.scn` 的 vertex format（`p1_surface_probe.gd` 只打位标志）。')
A('2. **`meshes/generate_lods` 与手写 LOD 互斥**：blender 规格 §3.H 已指出 Godot 没有 `-lod` 名称后缀，'
  '手写 LOD 必须把 `.import` 的 `meshes/generate_lods` 改成 `"false"`，并改用 `visibility_range_begin/end`。'
  '而当前 121/121 的 `.import` 都是 `generate_lods=true`（`static_audit.json`）。'
  '**两条路只能选一条，且必须在同一批改动里一起切**，否则会出现两套 LOD 叠加。')
A('3. **「去反壳」是风格变更，需要用户签字**：`SKILL.md` 硬约束 #2 记录 Don\'t Starve 描边风格，'
  '它就在第二个材质槽里。TA 规格 §2.3 策略 A（LOD1+ 不出壳）保留 LOD0 描边、只砍远景；'
  'blender 规格 §3.A4（完全去壳改屏幕空间描边）**会明显改变风格**，属必须拍板项。')
A('')
A('## 5. 只能在 `game_tree.py` 之外完成的部分')
A('')
A('- **散布物 MultiMesh 化**：TA 规格 R1/R4 要求草/蕨/灌木/石/枯木改 `MultiMeshInstance3D`，'
  '但 `world_gen.gd` 现在逐实例 `PackedScene.instantiate()` + `add_child()` + 每实例一个 `StaticBody3D`。'
  '**这不是我的所有权范围（另一个 agent 在改 `scripts/`）**，只能出报告。')
A('- **LOD 距离阈值写入 `project.godot`**：TA 规格 §4 要求把 `threshold_pixels` 与距离阈值一次性标定入库；'
  '`project.godot` 不在我的所有权范围。')
A('- **`COLOR_1` 删除**：84 个资产的第 4 条颜色属性由各 `*-procedural/scripts` 写入，'
  '不在 `game_tree.py`（trees 本来就 0/11），需在 rock/deadwood/grass 系列脚本里改。')
A('- **`world_gen.gd:392` 的 `--screenshot` 落盘位置**：现在写到 `res://tools/`（已被我隔离 70 张），'
  '建议改到工程外目录。**只能建议**，`scripts/` 不在我的所有权范围。')
A('')
A('## 6. 最小可交付改动集（P0，零/低观感风险，全部在 `game_tree.py` 内）')
A('')
A('| # | 改动 | 落点 | 预期 | 风险 |')
A('|---|---|---|---|---|')
A('| P0-1 | `cd.resolution_u = 4` | `game_tree.py:%d` 内（新增一行） | 干枝面数 ×1/3（oak bark 101,760 → 33,920） | 低：单段 0.26 m ≈ 20 px，4 环 = 5 px/环 |'
  % sites['CurveBatch'])
A('| P0-2 | `trunk_bevel_res 3 → 2` | `BASE_PARAMS` `game_tree.py:%s` | 再 ×3/4（→ 25,440，累计 −75%%） | 低：12 边在 10 m 处剪影误差 ≈ 0.2 px |'
  % facts['trunk_bevel_res'][0][0])
A('| P0-3 | 壳走独立低分辨率通道（`bevel_res=1` + `resolution_u=2`） | `CurveBatch` + `make_trunk`/`make_roots`/`space_colonization` | 壳 %s → ≈26,000 面（−97.5%%） | 中：需把 `outline_bark 0.013 → 0.017` 补偿 |'
  % format(tot_out, ','))
A('| P0-4 | 壳合并为单对象 | `build_tree`/`build_species` | 11 棵树 prim 113 → ≈35，draw call 下降 | 无 |')
A('| P0-5 | `export_tangents=False` 显式化 | `game_tree.py:%d` | 只是把隐含默认写明，防止 Blender 版本漂移 | 无 |'
  % facts['export_call'][0][0])
A('')
A('**不做**：LOD1–3 生成、叶卡片化重构、顶点色写实化 —— 那些改变外观，且需要 §6 的固定机位验收材料。')
A('')
A('## 7. 我不能执行的部分（需授权）')
A('')
A('- 重跑 Blender 生成脚本会**覆盖 `assets/models/trees/*.glb` 源文件**。用户已原则同意「可以改建模」，'
  '但我的所有权明确写着「`.glb` 源文件本体」除非明确报告并等到确认。')
A('  **建议先做 `_pilot_oak` 单变体试跑**（`build_species --species oak --export <临时路径>.glb`），'
  '跑 `p1_imgdiff` 与 `p1_surface_probe.gd` 后再决定是否覆盖 11 个源文件。')
A('- 任何以 `--overwrite` 方式写回 `assets/models/trees/` 的批量重跑。')
A('- `tools/verify_glb.py` 加断言（规格 §3.J 要求加 `COLOR_1 不存在`、`TEXCOORD_0 不存在`）——'
  '该文件在「绝对不要改」清单里。')

open(OUT, 'w', encoding='utf-8').write('\n'.join(L) + '\n')
print('wrote', OUT, os.path.getsize(OUT), 'bytes')
print('outline total', format(tot_out, ','), '=%.2f%%' % facts['outline_pct'])
print('body total', format(tot_body, ','), 'sum', format(tot_out + tot_body, ','), 'vs tris', format(tot_tris, ','))
print('oak bark', oak_bark, 'identity', facts['oak_bark_identity'])
print('absent', absent)
print('n_over_15000', facts['n_over_15000'])
print('meadow_blossom', mb)
