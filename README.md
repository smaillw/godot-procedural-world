# 游戏项目 · 目录说明

饥荒风、程序化生成的开放世界。主工程是 Godot 4.7.2 项目 `建模\godot`。

## 运行

- 双击根目录 `启动游戏.bat`
- 或命令行：`tools\godot\Godot_v4.7.2-stable_win64.exe --path 建模\godot`

## 文档入口

- [进度总表](建模/docs/进度总表.md)：已完成 / 半成品 / 未做 / 待拍板
- [文档索引](建模/docs/INDEX.md)：全部现行文档导航
- [资产规范](建模/docs/建模管线-2026-11-07/README.md)：块面资产的唯一现行指导
- [世界观](建模/godot/docs/WORLD_SETTING.md)：现行定稿，无主线、无结局

## 目录

| 目录 | 内容 |
| --- | --- |
| `建模\godot` | **主工程**：scenes / scripts / shaders / assets / docs / tools |
| `建模\*-procedural` | Blender 程序化资产源（树、草、房屋、道具、地形、角色、建造、地块、世界） |
| `建模\docs` | 文档入口（`INDEX.md`、`进度总表.md`）与建模管线规范；探索阶段旧稿已删 |
| `建模\tools_scratch` | 建模零散脚本 |
| `docs\style-refs` | 风格参考图 |
| `assets\polyhaven` | 贴图源素材 |
| `2026-11-13` / `15` / `16` | 三份专项试验记录：视觉打磨、地面布局模拟、风格概念（`STYLE_SPEC_DONTSTARVE.md` 引用其中 G_草原） |
| `_shots` | 迭代截图库，只保留 11-17 之后的迭代 + `three_meadow` 对照图 + 全部生成脚本 |
| `_backups` | 2026-11-24 的 7 份 Godot 场景 / 武器 / 遗迹快照 |
| `_retired` | 已退役模型（4 棵树的 GLB） |
| `_archive_docs_2026-11-16` | 11-16 之前的工单、方案与规格归档 |
| `three-meadow` | 旧 three.js 地表方案 demo 源码（依赖已删，重跑需 `npm install`） |
| `tools\godot` | Godot 4.7.2 可执行文件 |
| `skills` | Blender → Godot 管线技能说明 |
| `_cleanup_2026-11-24.md` | 本次清理的删除明细 |

## 2026-11-24 清理

总占用 13.4GB → 2.98GB，共释放约 10.5GB：

1. `_shots` 内 3 个误放的浏览器配置转储（96MB）、1919 个日志（17.6MB）、11-17 之前 79 个旧迭代目录内的位图（约 8.2GB）；脚本、文档、JSON 指标、小 GLB 全部保留。
2. `建模` 下 7 个旧迭代目录：`_work`、`_pilot_oak`、`_backup_model_replace`、`_archive_trees_orig_20261016`、`_archive_2026-10-22`、`_archive_hearthlight_blend`、`_repro`（共 2.28GB）。
3. `tools` 里的 Godot 安装包 zip（82MB，可执行文件已解压）。
4. 根目录 11-04 的一次性逆向脚本与 4.6MB 的 `_asar_header.json`。
5. `three-meadow` 的 `node_modules` / `dist`（95MB）。
6. 主工程 44 个构建日志、3 个空目录。
7. 主工程 `assets` / `scripts` 内的 18 个 `bak` 备份（约 14MB）移出到 `_backups\godot_bak_20261124`，Godot 导入警告从 18 条降为 0。
8. `建模\docs` 探索阶段旧稿 20 份、两个归档目录、191 张调试图（约 75MB）删除；`docs` 从 77MB 降到 262KB，只留现行文档与删除清单。

保留：`_shots` 最近一周迭代图与全部生成脚本、`_backups` 快照、`_retired`、`_archive_docs_2026-11-16`、三份专项试验目录、`建模\docs` 现行文档。

> `建模\_work\w2|quad|art|design|look|perf|tex` 已重建为空目录：`建模\godot\tools` 下的探针脚本会把调试输出写到这些位置。

---

## 在 GitHub 上打开这个工程

本仓库是 Godot 4.7.2 工程 + Blender 程序化资产源的完整副本。`tools\godot\Godot_v4.7.2-stable_win64.exe`（172MB）超过 GitHub 单文件上限，没有入库，需要自己下一份。

1. 装 [Godot 4.7.2 stable](https://godotengine.org/download/archive/)，或把 `Godot_v4.7.2-stable_win64.exe` 放回 `tools\godot\`，`启动游戏.bat` 就能直接用。
2. 用 Godot 打开 `建模\godot\project.godot`。第一次打开会重建 `.godot\` 导入缓存（约 380MB，已 gitignore），需要等导入跑完。
3. 主场景是 `scenes/home.tscn`。

`建模\*-procedural` 是 Blender 程序化生成脚本，产出 `exports\` 里的 `.glb`，再被 Godot 工程 `assets\` 引用。
