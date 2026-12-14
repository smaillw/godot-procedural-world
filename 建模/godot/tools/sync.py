# -*- coding: utf-8 -*-
"""跨窗口同步处理器 — 读取建模窗口的同步请求，执行增量导出+导入+校验。

各建模窗口更新资产脚本后，向 d:\\游戏\\建模\\sync_requests.jsonl 追加一行：
    {"category": "rocks", "note": "改了什么（可选）"}
category 取值：trees / rocks / grass / harvest（houses / props 预留未启用）

本窗口执行：python sync.py
流程：读请求 → 按类别去重 → export_all.py --export --only <类别>
     → Godot 无头导入 → check_imports.gd 校验 → 归档请求到 sync_done.jsonl
"""
import datetime
import json
import os
import subprocess
import sys

ROOT = r"d:\游戏\建模"
GODOT = os.path.join(ROOT, "godot")
GODOT_EXE = r"D:\游戏\tools\godot\Godot_v4.7.2-stable_win64.exe"
SYNC_FILE = os.path.join(ROOT, "sync_requests.jsonl")
DONE_FILE = os.path.join(ROOT, "sync_done.jsonl")

# 已纳入资产库、支持自动同步的类别
SUPPORTED = ["trees", "rocks", "grass", "harvest", "items", "houses",
             "props", "shrubs", "ferns", "deadwood", "water", "carpet"]


def run(cmd, **kw):
    return subprocess.run(cmd, capture_output=True, text=True,
                          encoding="utf-8", errors="replace", **kw)


def resolve_cat(r):
    """请求类别归一：道具窗口早期把 item 线误标为 props，按 note 内容识别。"""
    c = r.get("category")
    note = r.get("note", "")
    if c == "props" and ("game_item" in note or "item-procedural" in note):
        return "items"
    return c


def main():
    if not os.path.isfile(SYNC_FILE):
        print("[sync] 无同步请求文件，无待处理项")
        return 0
    with open(SYNC_FILE, encoding="utf-8-sig") as f:  # 容忍 PowerShell 写入的 BOM
        requests = [json.loads(line) for line in f if line.strip()]
    if not requests:
        print("[sync] 无待处理的同步请求")
        return 0

    print(f"[sync] {len(requests)} 条请求：")
    for r in requests:
        print(f"  - {r.get('category')}  {r.get('note', '')}")

    # 按类别去重（保序），逐类重导
    for r in requests:
        r["_cat"] = resolve_cat(r)
    categories = list(dict.fromkeys(r["_cat"] for r in requests))
    ok = True
    for cat in categories:
        if cat not in SUPPORTED:
            print(f"[sync] 跳过 {cat}（未纳入资产库）")
            continue
        print(f"[sync] ===== 导出类别 {cat} =====")
        p = run([sys.executable, os.path.join(GODOT, "tools", "export_all.py"),
                 "--export", "--only", cat])
        print(p.stdout.strip())
        if p.returncode != 0:
            print(p.stderr.strip())
            ok = False
    if not ok:
        print("[sync] 导出存在失败，请求保留待重试")
        return 1

    # Godot 导入 + 校验
    print("[sync] ===== Godot 导入 =====")
    p = run([GODOT_EXE, "--headless", "--path", GODOT, "--import"])
    if p.returncode != 0:
        print(p.stdout[-2000:], p.stderr[-2000:])
        print("[sync] Godot 导入失败")
        return 1
    p = run([GODOT_EXE, "--headless", "--path", GODOT,
             "-s", "tools/check_imports.gd"])
    tail = [l for l in p.stdout.splitlines()
            if l.startswith(("OK", "FAIL", "DONE"))]
    print("\n".join(tail[-3:]))
    if p.returncode != 0:
        print("[sync] 校验存在失败，请检查上方 FAIL 项")
        return 1

    # 归档已处理请求；未启用类别（houses/props）的请求保留在队列
    processed = [r for r in requests if r["_cat"] in SUPPORTED]
    deferred = [r for r in requests if r["_cat"] not in SUPPORTED]
    with open(DONE_FILE, "a", encoding="utf-8") as f:
        for r in processed:
            r.pop("_cat", None)
            r["synced_at"] = datetime.datetime.now().isoformat(timespec="seconds")
            f.write(json.dumps(r, ensure_ascii=False) + "\n")
    with open(SYNC_FILE, "w", encoding="utf-8") as f:
        for r in deferred:
            r.pop("_cat", None)
            f.write(json.dumps(r, ensure_ascii=False) + "\n")
    print(f"[sync] 完成，归档 {len(processed)} 条 → sync_done.jsonl；"
          f"{len(deferred)} 条（houses/props）保留队列")
    return 0


if __name__ == "__main__":
    sys.exit(main())
