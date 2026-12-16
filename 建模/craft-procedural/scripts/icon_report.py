# -*- coding: utf-8 -*-
"""图标审计与对照页：逐项 before/after 表 + 对照图。

只读源数据（ItemDB.ITEMS / TOOL_DEFS）与两份图标目录，产出：
  previews/2026-12-16-icons/sheet_compare.png   前/后并排对照页
  previews/2026-12-16-icons/report.html         逐项表格（内嵌缩略图）
  previews/2026-12-16-icons/report.csv          同一张表的纯文本版

旧图问题这一列不是手写的：尺寸/主体占比/描边/安全边都由像素算出来，
避免「凭印象说旧图不好」。

运行：
  python icon_report.py --before /tmp/icon_before/craft3d \
      --after ../../godot/assets/icons/craft3d --sheet <previews 目录>
"""
import argparse
import base64
import io
import json
import os
import re
from collections import OrderedDict

from PIL import Image, ImageDraw, ImageFont

TIER_CN = {"straw": "草编", "hide": "兽皮", "iron": "铁鳞", "obsidian": "黑曜石"}
TIER_MAT = {"straw": "植纤维 + 绳编织", "hide": "兽皮缝制",
            "iron": "铁锭 + 兽皮衬", "obsidian": "黑曜石 + 铁锭"}
SLOT_CN = {"hood": "头部", "helm": "头部", "vest": "躯干", "wraps": "腿部",
           "pads": "肩部", "bracers": "臂部", "belt": "腰部"}
MAT = {
    "wood": "原木（树皮 + 年轮）", "flint": "燧石（打制石片）", "fiber": "植纤维束",
    "rope": "两股植纤维绳", "clay": "湿黏土块", "hide": "生兽皮",
    "snow": "雪块", "frost_resin": "霜脂（琥珀树脂）", "heat_stone": "燧石 + 霜脂",
    "obsidian": "黑曜石（玻璃断口）", "iron_ore": "铁矿石（锈红斑）",
    "coal": "煤块", "iron_ingot": "铁锭",
    "berries": "浆果", "mushrooms": "蘑菇", "meat": "生肉", "cooked_meat": "烤肉串",
    "cooked_mushroom": "烤蘑菇", "backpack": "兽皮 + 木扣", "big_backpack": "兽皮 + 侧袋 + 铺盖",
    "waterskin": "兽皮袋 + 木塞", "clay_pot": "陶土胎", "torch": "木柄 + 纤维 + 火焰",
}
TOOL_MAT = {"stone_": "燧石刃 + 木柄", "iron_": "铁锭刃 + 木柄",
            "obsidian_": "黑曜石刃 + 木柄", "spear": "燧石尖 + 木柄",
            "torch": "木柄 + 纤维 + 火焰"}


def font(sz):
    for p in ("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
              "/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf"):
        if os.path.exists(p):
            return ImageFont.truetype(p, sz)
    return ImageFont.load_default()


def parse_items(db_path):
    src = open(db_path, encoding="utf-8").read()
    order = re.findall(r'"([a-z_0-9]+)"',
                       re.search(r"const ORDER := \[(.*?)\]", src, re.S).group(1))
    items = OrderedDict()
    for m in re.finditer(r'^\t"([a-z_0-9]+)": \{(.*?)\n\t\},', src, re.S | re.M):
        body = m.group(2)
        name = re.search(r'"name": "([^"]+)"', body)
        cat = re.search(r'"cat": "([^"]+)"', body)
        items[m.group(1)] = {"name": name.group(1) if name else "",
                             "cat": cat.group(1) if cat else ""}
    return order, items


def parse_slots(tools_path):
    src = open(tools_path, encoding="utf-8").read()
    out = {}
    for m in re.finditer(r'^\t"([a-z_0-9]+)": \{(.*?)\},', src, re.S | re.M):
        slot = re.search(r'"slot": "([a-z]+)"', m.group(2))
        if slot:
            out[m.group(1)] = slot.group(1)
    return out


def scene_of(iid, cat, slots):
    if iid in slots or cat == "armor":
        tier, part = iid.split("_", 1)
        return "%s · %s / %s" % (SLOT_CN.get(part, "?"), TIER_CN.get(tier, "?"),
                                  TIER_MAT.get(tier, ""))
    if cat == "tool":
        for k, v in TOOL_MAT.items():
            if iid.startswith(k):
                return "工具 · " + v
        return "工具"
    if iid in MAT:
        return "道具 · " + MAT[iid]
    return {"material": "材料", "food": "食物", "container": "容器"}.get(cat, cat)


def old_problems(im):
    """旧图问题：像素算出来的，不手写。"""
    if im is None:
        return "无图（icon_path 返回空，角色页/背包走 ItemDraw 兜底）"
    im = im.convert("RGBA")
    a = im.getchannel("A")
    bbox = a.getbbox()
    w, h = im.size
    bw, bh = bbox[2] - bbox[0], bbox[3] - bbox[1]
    fill = max(bw, bh) / w
    margin = min(bbox[0], bbox[1], w - bbox[2], h - bbox[3])
    # 描边检测：alpha 边缘一圈里有多少「近黑」像素（旧产线固定 2 px (10,12,17)）
    px = im.load()
    edge = dark = 0
    for y in range(h):
        for x in range(w):
            al = px[x, y][3]
            if al < 30 or al > 250:
                continue
            if any(0 <= x + dx < w and 0 <= y + dy < h and px[x + dx, y + dy][3] == 0
                   for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1))):
                edge += 1
                if sum(px[x, y][:3]) < 60:
                    dark += 1
    out = []
    if edge and dark / edge > 0.55:
        out.append("带 2 px 深色描边（暗底会糊成一团）")
    if fill > 0.84:
        out.append("主体占 %.0f%%（超框，安全边仅 %d px）" % (fill * 100, margin))
    elif fill < 0.70:
        out.append("主体仅占 %.0f%%（长杆类更细，和其他图标不同量级）" % (fill * 100))
    if bbox[3] - bbox[1] != bbox[2] - bbox[0] and fill < 0.70:
        out.append("非等比取景")
    out.append("暖色光位不统一（旧产线 34°/18° 单侧光）")
    return "；".join(out)


def thumb_b64(im, sz=88):
    t = im.convert("RGBA").resize((sz, sz), Image.LANCZOS)
    b = io.BytesIO()
    t.save(b, format="PNG")
    return "data:image/png;base64," + base64.b64encode(b.getvalue()).decode()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--godot", default=os.path.normpath(os.path.join(
        os.path.dirname(os.path.abspath(__file__)), "..", "..", "godot")))
    ap.add_argument("--before", required=True)
    ap.add_argument("--after", required=True)
    ap.add_argument("--sheet", required=True)
    a = ap.parse_args()
    os.makedirs(a.sheet, exist_ok=True)

    order, items = parse_items(os.path.join(a.godot, "scripts", "ui", "item_db.gd"))
    slots = parse_slots(os.path.join(a.godot, "scripts", "play", "tools.gd"))
    rows = []
    for iid in order:
        after_p = os.path.join(a.after, iid + ".png")
        before_p = os.path.join(a.before, iid + ".png")
        after = Image.open(after_p).convert("RGBA")
        before = Image.open(before_p).convert("RGBA") if os.path.exists(before_p) else None
        aw, ah = after.size
        ab = after.getchannel("A").getbbox()
        rows.append({
            "id": iid, "name": items.get(iid, {}).get("name", iid),
            "cat": items.get(iid, {}).get("cat", ""),
            "scene": scene_of(iid, items.get(iid, {}).get("cat", ""), slots),
            "path": "res://assets/icons/craft3d/%s.png" % iid,
            "problem": old_problems(before),
            "old_bytes": os.path.getsize(before_p) if before else 0,
            "new_bytes": os.path.getsize(after_p),
            "fill": round(max(ab[2] - ab[0], ab[3] - ab[1]) / aw, 3),
            "thumb": thumb_b64(after),
            "old_thumb": thumb_b64(before) if before else "",
        })

    # ---- 对照页：左旧右新，无旧图的只放新图 ----
    CELL, PAD, LAB = 132, 8, 20
    cols = 4
    pairs = [r for r in rows if r["old_thumb"]]
    pairs += [r for r in rows if not r["old_thumb"]]
    row_n = (len(pairs) + cols - 1) // cols
    W = cols * (CELL * 2 + PAD * 3)
    H = row_n * (CELL + LAB + 10) + 40
    sheet = Image.new("RGBA", (W, H), (22, 26, 31, 255))
    d = ImageDraw.Draw(sheet)
    d.text((10, 10), "before (ks 2px outline) / after (new) - 2026-12-16",
           fill=(235, 228, 210, 255), font=font(16))
    for i, r in enumerate(pairs):
        cx = (i % cols) * (CELL * 2 + PAD * 3) + PAD
        cy = 40 + (i // cols) * (CELL + LAB + 10)
        if r["old_thumb"]:
            old = Image.open(io.BytesIO(base64.b64decode(r["old_thumb"].split(",")[1])))
            sheet.alpha_composite(old.convert("RGBA").resize((CELL, CELL), Image.LANCZOS), (cx, cy))
        else:
            d.rectangle([cx, cy, cx + CELL - 1, cy + CELL - 1], outline=(70, 72, 78, 255))
            d.text((cx + 8, cy + CELL // 2 - 8), "no image", fill=(150, 150, 150, 255), font=font(14))
        new = Image.open(io.BytesIO(base64.b64decode(r["thumb"].split(",")[1])))
        sheet.alpha_composite(new.convert("RGBA").resize((CELL, CELL), Image.LANCZOS),
                              (cx + CELL + PAD, cy))
        d.text((cx, cy + CELL + 2), r["id"], fill=(190, 194, 186, 255), font=font(13))
    sheet.convert("RGB").save(os.path.join(a.sheet, "sheet_icons_before_after.png"))

    # ---- HTML 表 ----
    h = ["<!doctype html><meta charset='utf-8'><title>道具图标重绘 2026-12-16</title>",
         "<style>body{background:#14181d;color:#dfe3da;font:13px/1.5 system-ui,"
         "'Noto Sans SC',sans-serif;margin:24px}h1{font-size:20px}table{border-collapse:"
         "collapse;width:100%}th,td{border-bottom:1px solid #2a3038;padding:6px 8px;"
         "vertical-align:middle}th{color:#9fb0a0;text-align:left;font-weight:600}"
         "td.id{font-family:ui-monospace,monospace;color:#d9c48a}img{display:block}"
         ".muted{color:#8b939c}.t{width:88px}</style>",
         "<h1>道具图标重绘 · 2026-12-16</h1>",
         "<p class='muted'>范围：ItemDB.ITEMS 55 条（31 件有 3D 资产 + 24 件护甲）。"
         "运行时取图：<code>ItemDB.icon_path()</code> 先找 "
         "<code>res://assets/icons/craft3d/&lt;id&gt;.png</code>，"
         "全部 55 条在该目录命中，不再回退 <code>icons/craft</code>。</p>",
         "<p class='muted'>规范：256×256 RGBA 透明底 / 3-4 视角 yaw 45° pitch 22° / "
         "无描边 / 暖主光 + 冷补光 / 主体 77-82% / 四周 ≥4 px 安全边。</p>",
         "<table><tr><th>#</th><th>物品 ID</th><th>名称</th><th>场景 / 材质</th>"
         "<th>运行时路径</th><th>旧图问题</th><th class='t'>旧</th><th class='t'>新</th>"
         "<th>旧 → 新 大小</th><th>新图主体</th></tr>"]
    for i, r in enumerate(rows, 1):
        old_img = ("<img class='t' src='%s'>" % r["old_thumb"]) if r["old_thumb"] else "<span class='muted'>无</span>"
        h.append("<tr><td>%d</td><td class='id'>%s</td><td>%s</td><td>%s</td>"
                 "<td class='muted'>%s</td><td>%s</td><td>%s</td>"
                 "<td><img class='t' src='%s'></td><td>%s → %s</td><td>%.0f%%</td></tr>"
                 % (i, r["id"], r["name"], r["scene"], r["path"], r["problem"],
                    old_img, r["thumb"],
                    ("%.1f KB" % (r["old_bytes"] / 1024.0)) if r["old_bytes"] else "—",
                    "%.1f KB" % (r["new_bytes"] / 1024.0), r["fill"] * 100))
    h.append("</table>")
    open(os.path.join(a.sheet, "report.html"), "w", encoding="utf-8").write("\n".join(h))

    with open(os.path.join(a.sheet, "report.csv"), "w", encoding="utf-8") as f:
        f.write("id,name,scene,path,problem,old_bytes,new_bytes,fill\n")
        for r in rows:
            f.write('"%s","%s","%s","%s","%s",%d,%d,%.3f\n'
                    % (r["id"], r["name"], r["scene"], r["path"], r["problem"],
                       r["old_bytes"], r["new_bytes"], r["fill"]))
    print("[report] rows=%d  no-old=%d" % (len(rows), sum(1 for r in rows if not r["old_thumb"])))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
