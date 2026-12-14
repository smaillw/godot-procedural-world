---
name: blender-godot-world
description: 用 headless Blender 脚本批量生成开放世界分块场景并在 Godot 里流式加载 —— 植被面片、程序化贴图、glTF 导出的坑、以及"验证优先"的调试纪律。
license: MIT
metadata:
  author: hearthlight / DSH session
  version: "1.0.0"
  domain: blender + godot
  role: pipeline
  triggers: blender, godot, gltf, glb, foliage, leaf card, alpha scissor, chunk streaming, procedural texture, headless, 分块, 植被, 面片, 叶簇
  related-skills: vegetation-artist, godot-export, asset-optimization, qa-review
---

# Blender → Godot 开放世界管线

用 **headless Blender 脚本**（`--background --factory-startup --python`）
批量生成分块场景，导出 glTF 给 Godot 流式加载。

不是"在 Blender GUI 里手动建模"，而是**确定性、可增量、可并行**的代码管线。
下面的每一条都是踩过坑换来的。

## 何时适用

* 大地图分块（几百块 × 上万件物件），手动摆不可能
* 需要**确定性**（固定种子、可复现）与**增量重建**（只重做改动的部分）
* 植被用 **alpha 裁切面片**，贴图**程序化生成**
* 目标引擎是 Godot，走 glTF

## 铁律：三份自检清单

**每一次做素材，逐条过。** 这些是我实际栽过的地方，不是理论。

### 1. 几何清单

| 检查 | 问法 | 栽过的次数 |
|---|---|---|
| **朝向** | 零倾角时，这个面**与哪个轴垂直**？ | **2 次，方向还相反** |
| **尺度** | 这个元素在**世界里实际几米**？（算一遍，不要感觉） | 1 次（84cm 的"叶子"）|
| **层次** | 层与层之间**有空隙**吗？侧看会漏光吗？ | 1 次（像层叠的托盘）|
| **密度** | 单位面积几个？**改完要重新算总开销** | 多次 |

写平面几何时，**两个基向量都必须写成参数**，不能把其中一个直接写成常量轴：

```python
# 错：sy 直接写成竖直 → tilt=0 时得到的是"竖墙"
verts.append((px + sx*ca - sy*sp*sa, py + sx*sa + sy*sp*ca, pz + sy*cp))
# 对：sy 沿"另一个水平方向"再抬 tilt → tilt=0 时是水平铺开
verts.append((px + sx*ca - sy*sa*cp, py + sx*sa + sy*ca*cp, pz + sy*sp))
```

### 2. 材质与贴图清单

| 检查 | 说明 |
|---|---|
| 采样器是 **LINEAR** 吗？ | 用 `Closest` 会在导出后变成 `magFilter=NEAREST`，**运动中剧烈闪烁** |
| 贴图**能无缝平铺**吗？ | 中心团簇贴图重复会出现可见网格 |
| **面片是双面**吗？ | `render_mode cull_disabled` —— 叶簇面片用 `cull_back` 时**仰视全不可见** |
| 自定义 shader **显式传贴图**了吗？ | 自定义 shader 不会自动用材质上的贴图 |
| 有**显式的 `use_tex` 开关**吗？ | 未绑定的 `sampler2D` 返回**透明黑**，不是 `hint_default_white` |
| 导出前有没有函数会**断开 Base Color**？ | 会导致面片变纯色（见 references/pitfalls.md）|
| glTF 的 `alphaMode` 是 `MASK` 吗？ | Blender 4.2+ 设不了，要在 **GLB 文件层改 JSON** |

### 3. 验证清单（最容易忽略，代价最大）

| 规则 | 说明 |
|---|---|
| **最小验证单位是"一个构件"，不是"一个区域"** | 改素材先做 `tree_preview.py` 那样的一次渲染，10 秒；铺区域要几分钟到 100 分钟 |
| **二分只能差一个变量** | 两个 shader 差 4 处时，结论无法解释 |
| **先确认"在不在渲染管线里"，再查材质** | 用平涂 + 无 discard 的调试 shader |
| **诊断要看世界空间量** | 局部 AABB 会让你把相机放错两次 |
| **先改数据看产物，不要先插打印** | 打印容易插错位置（同一字符串在文件里出现多次） |
| **打了日志就要看** | 我有过日志一直是对的，却先怀疑它 |

## 性能铁律

> **完整的实测预算表与优化清单见 `references/performance.md`。**


### 贵的是"对象数"，不是三角面

```python
# 错：7611 次 remove，每次触发一次 depsgraph 更新 → O(n²)
for o in objs:
    bpy.data.objects.remove(o, do_unlink=True)

# 对：一次批量删
bpy.data.objects.batch_remove(objs)
bpy.data.objects.batch_remove([m for m in meshes if m.users == 0])
```

实测：单块 **110 秒 → 8.5 秒**（占单块总耗时 92%）。

### 大量同类小件要合并成一个 mesh

一张面片一个 Blender 对象 → 单块 18607 个对象 → 单区重建 **103 分钟**。
改成"整棵树所有面片一个 mesh" → **单块 171s → 19s**。

**不要用每片一个对象的方式堆面片。**

### `from_pydata` 重建网格必须一并搬 UV

合并/重建网格时只搬顶点和面 → UV 全变 (0,0) → 采样到贴图角落的透明像素
→ alpha 裁切把**每一片都丢掉** → 表现为"只有不透明的东西能看见"。

## 并行与增量

* **分片并行**：`region <id> <limit> shard <i> <n>`，各进程写各自的块目录，无写竞争。4 进程 ≈ 3.5 倍加速
* **哈希增量**：内容按 (区域, 块, 部分, 依赖模块内容哈希) 打戳，未变则跳过
  * 拆成 `terrain.glb` + `content.glb`，改内容不必重建地形
  * **依赖表必须覆盖所有影响产物的模块** —— 漏一个就会出现"改了代码，重建只要 1 秒"
  * 地形模块要同时出现在 terrain 和 content 的依赖里（**内容放在地形上**）

## Godot 侧要点

| 项 | 说明 |
|---|---|
| **`.blend` 文件不能和 glb 同目录** | Godot 会报 "Blender path is invalid" 并**放弃整个目录** |
| 分块顶点已是世界坐标 | 节点放原点即可，这是无接缝的关键 |
| 长条流式加载时**不要在 `_ready()` 第 1 帧做射线检测** | 碰撞体是之后几帧才加载的，射线什么都打不到 |
| 验收相机要**独立于玩家枢轴** | 游戏逻辑会把 pitch 钳制住，仰视做不到 |
| **体积雾 + 高度雾会叠加**，且体积雾**被光源染色** | 暖色晨光下会糊成一块橙幕 |

## 工作流

```
1. 参数化世界数据（L0：大区/村落/河流/道路，带地理自检）
2. 地形高度场（两级：粗的定海岸与山脉，细的只在块内）
3. 分块生成（地表分类 → 内容散布 → 合并 → 导出 glb）
4. 引擎侧流式加载（按半径加载/卸载，碰撞只由地形提供）
```

**散布要有"生态"而不是均匀撒**：镶嵌密度场、竞争排除半径、
自疏幂律（`N ∝ D^(-3/2)`）、林隙动力学。均匀撒一眼就是程序生成的。

## MUST DO

* 改素材先做**单件孤立验证**，再铺区域
* 每做一个新构件，过一遍上面三份清单
* 调用的辅助函数**先看签名**（`fast_box(name, size, loc, rot)` 的 `size` 是元组）
* 依赖表随新增模块**同步更新**

## MUST NOT DO

* ❌ 跳过单件验证直接铺区域
* ❌ 一张面片建一个 Blender 对象
* ❌ 逐个 `bpy.data.objects.remove()`
* ❌ 用最近邻采样"避免边缘问题"（换来的是闪烁）
* ❌ 在同一个文件里用字符串替换插探针（会命中错的那一处）
* ❌ 只看"亮了没有"来判断"透不透"（**亮 ≠ 透**）

## 参考

| 主题 | 文件 |
|---|---|
| **性能：实测预算与优化清单** | **`references/performance.md`** |
| **代码手册：可直接抄用的完整实现** | **`references/code-cookbook.md`** |
| 具体故障：症状 → 根因 → 修法 | `references/pitfalls.md` |
| 调试方法论与案例 | `references/verification.md` |
| 程序化贴图与面片材质 | `references/foliage-material.md` |
| 分块世界管线架构 | `references/pipeline.md` |
