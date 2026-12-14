# 跨窗口资产同步协议

各建模窗口（树木/石材/草/房屋/……）更新资产脚本后，向本文件旁边的
`sync_requests.jsonl` **追加一行 JSON**，整合窗口即可感知并自动重新导出、
导入 Godot、校验。

## 请求格式（JSONL，每行一条）

```json
{"category": "rocks", "note": "rock.py 调整：拱门加宽、新增变体 xxx"}
```

| 字段 | 必填 | 说明 |
|---|---|---|
| category | 是 | 资产类别：`trees` / `rocks` / `grass` / `harvest` / `items`（掉落道具线）；`houses` / `props`（村落道具）预留，暂未纳入资产库 |
| note | 否 | 本次改动的人类可读说明，便于追溯 |

## 规则

- **只追加，不改不删**：整合窗口处理完后会自动清空本文件，并把记录归档到
  `sync_done.jsonl`
- 同一类别被多次请求会自动合并去重，只重导一次
- 同步采用固定种子规则（`seed = 1 + idx×101`），重导结果与预览图一致，
  不需要在请求里指定种子
- 若新增了**变体**（而不只是改参数），除写请求外还需告诉整合窗口更新
  `godot/tools/export_all.py` 的 MANIFEST 清单

## 整合窗口执行的动作

收到请求后在本窗口运行 `python godot/tools/sync.py`，自动完成：
1. `export_all.py --export --only <类别>` 重导该类全部 GLB
2. Godot 无头 `--import`
3. `check_imports.gd` 全量加载校验（任何 FAIL 会保留请求不消费）
