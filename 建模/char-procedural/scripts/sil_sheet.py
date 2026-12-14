# -*- coding: utf-8 -*-
"""把 build_char_lab.py 出的黑白剪影拼成对照表。

输入：D:/游戏/_shots/char_cute/lab_sil/lab_<style>_<species>_<view>.png
输出：
  sheet_<style>.png   每套一张（4 物种 × 正/侧/3-4）
  sheet_15m.png       15 m 真尺寸条（灰身 + 2.4 px 描边模拟），看远距离辨识
"""
import os
import numpy as np
from PIL import Image, ImageDraw, ImageFont, ImageFilter

SRC = r"D:\游戏\_shots\char_cute\lab_sil"
OUT = SRC
FONT = r"C:\Windows\Fonts\msyh.ttc"

STYLES = [
    ("ds", "A 饥荒剪影", "thin limb / big head / off-balance"),
    ("blob", "B 团子黏土", "seamless round / no corner"),
    ("paper", "C 剪纸纸片", "flat plate / front facing 2.5D"),
    ("puppet", "D 布偶木偶", "exposed joint / stitch / wood bar"),
]
SPECIES = [("human", "人"), ("mount", "坐骑"), ("herb", "草食"), ("carn", "肉食")]
VIEWS = [("front", "正面"), ("side", "侧面"), ("34", "3/4")]

F_TITLE = ImageFont.truetype(FONT, 44)
F_SUB = ImageFont.truetype(FONT, 24)
F_ROW = ImageFont.truetype(FONT, 34)
F_COL = ImageFont.truetype(FONT, 26)
F_TAG = ImageFont.truetype(FONT, 22)

CELL_W, CELL_H = 300, 400
LEFT_W, HEAD_H, COL_H = 150, 110, 46
BG = (255, 255, 255)
LINE = (228, 228, 228)
INK = (26, 22, 18)


def load(style, sp, view):
    p = os.path.join(SRC, "lab_%s_%s_%s.png" % (style, sp, view))
    im = Image.open(p).convert("L")
    return im


def fit(im, w, h):
    k = min(w / im.width, h / im.height)
    return im.resize((max(1, int(im.width * k)), max(1, int(im.height * k))),
                     Image.LANCZOS).convert("RGB")


def style_sheet(style, cn, en):
    W = LEFT_W + CELL_W * 3
    H = HEAD_H + COL_H + CELL_H * 4
    img = Image.new("RGB", (W, H), BG)
    d = ImageDraw.Draw(img)
    d.text((28, 22), cn, font=F_TITLE, fill=INK)
    d.text((30, 74), en, font=F_SUB, fill=(110, 110, 110))
    for c, (_, vcn) in enumerate(VIEWS):
        x = LEFT_W + c * CELL_W
        d.text((x + CELL_W // 2, HEAD_H + 8), vcn, font=F_COL, fill=(90, 90, 90),
               anchor="ma")
    for r, (sp, rcn) in enumerate(SPECIES):
        y = HEAD_H + COL_H + r * CELL_H
        d.text((24, y + CELL_H // 2), rcn, font=F_ROW, fill=INK, anchor="lm")
        for c, (v, _) in enumerate(VIEWS):
            im = load(style, sp, v)
            x = LEFT_W + c * CELL_W
            d.rectangle([x, y, x + CELL_W - 1, y + CELL_H - 1], outline=LINE)
            s = fit(im, CELL_W - 16, CELL_H - 16)
            img.paste(s, (x + (CELL_W - s.width) // 2,
                          y + (CELL_H - s.height) // 2))
        d.line([0, y, W, y], fill=LINE)
    p = os.path.join(OUT, "sheet_%s.png" % style)
    img.save(p)
    print("->", p)


# ── 15 m 条：82.5 px/m（1600×1000、FOV 44 下的换算）────────────────
PPM = 82.5
BAR_H = 210


def outline_mark(im, px):
    """黑剪影 → 灰身 + 黑描边（模拟 2.4 px 反壳：外扩 px，内缘同宽）。"""
    m = im.point(lambda v: 255 if v < 128 else 0)  # 白底上的黑剪影转成 mask 白
    k = int(round(px)) * 2 + 1
    outer = m.filter(ImageFilter.MaxFilter(k))
    core = m.filter(ImageFilter.MinFilter(k))
    out = Image.new("L", im.size, 255)
    out.paste(150, mask=outer)   # 外扩的黑边（中灰先铺）
    out.paste(150, mask=m)
    out.paste(196, mask=core)    # 灰身
    return out


def strip15():
    rows = []
    for style, cn, _ in STYLES:
        cells = []
        for sp, rcn in SPECIES:
            im = load(style, sp, "34")
            # 渲染时 ortho_scale = h*1.22 铺满 880 px 高
            h = {"human": 1.612, "mount": 1.880, "herb": 1.010, "carn": 0.830}
            if style == "blob":
                h = {"human": 1.535, "mount": 1.527, "herb": 1.031, "carn": 0.841}
            elif style == "paper":
                h = {"human": 1.562, "mount": 1.851, "herb": 1.015, "carn": 0.762}
            elif style == "puppet":
                h = {"human": 1.560, "mount": 1.820, "herb": 1.003, "carn": 0.815}
            # 以剪影自身像素高反推比例（每件相机的 ortho 取景范围不同）
            arr = np.array(im.convert("L"))
            ys = np.where(arr < 128)[0]
            bh = float(ys.max() - ys.min() + 1)
            k = (h[sp] * PPM) / bh
            s = im.resize((max(1, int(im.width * k)), max(1, int(im.height * k))),
                          Image.LANCZOS)
            s = outline_mark(s, 2.4).convert("RGB")
            cells.append((s, sp, rcn))
        rows.append((cn, cells))

    gap = 46
    W = 240 + sum(200 for _ in SPECIES) + gap * 3
    H = 90 + len(rows) * BAR_H
    img = Image.new("RGB", (W, H), BG)
    d = ImageDraw.Draw(img)
    d.text((24, 20), "15 m 外真尺寸（82.5 px/m，含 2.4 px 描边模拟）",
           font=ImageFont.truetype(FONT, 38), fill=INK)
    for r, (cn, cells) in enumerate(rows):
        y0 = 90 + r * BAR_H
        d.text((24, y0 + BAR_H // 2), cn, font=F_ROW, fill=INK, anchor="lm")
        x = 240
        for (s, sp, rcn) in cells:
            # 底边对齐同一条地面线
            gy = y0 + BAR_H - 40
            img.paste(s, (x, gy - s.height))
            d.text((x + 90, gy + 6), rcn, font=F_TAG, fill=(90, 90, 90), anchor="ma")
            x += 200
        d.line([240, y0 + BAR_H - 1, W - 20, y0 + BAR_H - 1], fill=LINE)
    p = os.path.join(OUT, "sheet_15m.png")
    img.convert("RGB").save(p)
    print("->", p)


for st, cn, en in STYLES:
    style_sheet(st, cn, en)
strip15()
