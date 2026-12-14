# -*- coding: utf-8 -*-
"""把方块四变体的剪影 / 实机图拼成对照表。

输出到 D:/游戏/_shots/char_cute/lab_block_color：
  sheet_blk_<v>_sil.png   每变体：4 物种 × 正/侧/3-4 剪影
  sheet_blk_<v>_color.png 每变体：4 物种 × 近景 2 m / 远景 15 m / 与草石树同框
  sheet_blk_pick.png      四变体人形横排（剪影 3/4 + 近景），用来挑
  sheet_blk_15m.png       15 m 真尺寸条（直接从 15 m 实机图裁，不再缩放）
"""
import os

import numpy as np
from PIL import Image, ImageDraw, ImageFont

SIL = r"D:\游戏\_shots\char_cute\lab_block_sil"
COL = r"D:\游戏\_shots\char_cute\lab_block_color"
FONT = r"C:\Windows\Fonts\msyh.ttc"

VARIANTS = [
    ("v1", "V1 纯正交方块", "zero bevel / axis aligned only"),
    ("v2", "V2 圆角软方块", "big chamfer / still cubic"),
    ("v3", "V3 方块 Q 版", "bigger head / short body / fat limbs"),
    ("v4", "V4 方块动物组", "MC skeleton: long body + 4 pillar legs + box head"),
]
SPECIES = [("human", "人"), ("mount", "坐骑"), ("herb", "草食"), ("carn", "肉食")]
VIEWS = [("front", "正面"), ("side", "侧面"), ("34", "3/4")]
SHOTS = [("near", "近景 2 m"), ("far", "远景 15 m"), ("scene", "与草石树同框")]

F_TITLE = ImageFont.truetype(FONT, 44)
F_SUB = ImageFont.truetype(FONT, 24)
F_ROW = ImageFont.truetype(FONT, 34)
F_COL = ImageFont.truetype(FONT, 26)
F_TAG = ImageFont.truetype(FONT, 22)

BG = (250, 249, 246)
LINE = (226, 224, 218)
INK = (26, 22, 18)


def fit(im, w, h):
    k = min(w / im.width, h / im.height)
    return im.resize((max(1, int(im.width * k)), max(1, int(im.height * k))),
                     Image.LANCZOS).convert("RGB")


def tint_white(im, bg=(255, 255, 255)):
    """把白底剪影贴到统一底色上（lab_block_sil 是纯白底）。"""
    return im.convert("RGB")


def sil_sheet(v, cn, en):
    CW, CH = 250, 330
    LEFT, HEAD, COLH = 250, 104, 44
    W, H = LEFT + CW * 3, HEAD + COLH + CH * 4
    img = Image.new("RGB", (W, H), BG)
    d = ImageDraw.Draw(img)
    d.text((26, 18), cn + " · 剪影", font=F_TITLE, fill=INK)
    d.text((28, 70), en, font=F_SUB, fill=(110, 110, 110))
    for c, (_, vcn) in enumerate(VIEWS):
        d.text((LEFT + c * CW + CW // 2, HEAD + 6), vcn, font=F_COL,
               fill=(90, 90, 90), anchor="ma")
    for r, (sp, rcn) in enumerate(SPECIES):
        y = HEAD + COLH + r * CH
        d.text((20, y + CH // 2), rcn, font=F_ROW, fill=INK, anchor="lm")
        for c, (v2, _) in enumerate(VIEWS):
            p = os.path.join(SIL, "blk_%s_%s_%s.png" % (v, sp, v2))
            if not os.path.exists(p):
                continue
            x = LEFT + c * CW
            d.rectangle([x, y, x + CW - 1, y + CH - 1], outline=LINE)
            s = fit(Image.open(p), CW - 14, CH - 14)
            img.paste(s, (x + (CW - s.width) // 2, y + (CH - s.height) // 2))
        d.line([0, y, W, y], fill=LINE)
    out = os.path.join(COL, "sheet_blk_%s_sil.png" % v)
    img.save(out)
    print("->", out)


def color_sheet(v, cn, en):
    CW, CH = 400, 250
    LEFT, HEAD, COLH = 250, 104, 44
    W, H = LEFT + CW * 3, HEAD + COLH + CH * 4
    img = Image.new("RGB", (W, H), BG)
    d = ImageDraw.Draw(img)
    d.text((26, 18), cn + " · 实机", font=F_TITLE, fill=INK)
    d.text((28, 70), en, font=F_SUB, fill=(110, 110, 110))
    for c, (_, scn) in enumerate(SHOTS):
        d.text((LEFT + c * CW + CW // 2, HEAD + 6), scn, font=F_COL,
               fill=(90, 90, 90), anchor="ma")
    for r, (sp, rcn) in enumerate(SPECIES):
        y = HEAD + COLH + r * CH
        d.text((20, y + CH // 2), rcn, font=F_ROW, fill=INK, anchor="lm")
        for c, (tag, _) in enumerate(SHOTS):
            p = os.path.join(COL, "blk_%s_%s_%s.png" % (v, sp, tag))
            if not os.path.exists(p):
                continue
            x = LEFT + c * CW
            im = Image.open(p).convert("RGB")
            if tag == "far":
                # 15 m 列按 1:1 原像素裁切，不做缩放，看到的就是实机像素尺寸
                m = os.path.join(COL, "raw", "_m_blk_%s_%s_far.png" % (v, sp))
                a = np.array(Image.open(m).convert("RGBA"))[:, :, 3] > 128
                ys, xs = np.where(a)
                cx = (int(xs.min()) + int(xs.max())) // 2
                y1 = min(im.height, int(ys.max()) + 22)
                w0, h0 = CW - 8, CH - 8
                x0 = max(0, min(im.width - w0, cx - w0 // 2))
                y0 = max(0, min(im.height - h0, y1 - h0 + 12))
                s = im.crop((x0, y0, x0 + w0, y0 + h0))
            else:
                s = fit(im, CW - 8, CH - 8)
            img.paste(s, (x + (CW - s.width) // 2, y + (CH - s.height) // 2))
        d.line([0, y, W, y], fill=LINE)
    out = os.path.join(COL, "sheet_blk_%s_color.png" % v)
    img.save(out)
    print("->", out)


def pick_sheet():
    CW, CH = 330, 320
    LEFT, HEAD = 260, 104
    W, H = LEFT + CW * 2, HEAD + CH * 4
    img = Image.new("RGB", (W, H), BG)
    d = ImageDraw.Draw(img)
    d.text((26, 18), "四变体人形（剪影 3/4 vs 近景 2 m）", font=F_TITLE, fill=INK)
    d.text((28, 70), "同一套色板 / 2.4 px 描边 / 只穿内裤", font=F_SUB,
           fill=(110, 110, 110))
    for c, lab in enumerate(("剪影 3/4", "近景 2 m")):
        d.text((LEFT + c * CW + CW // 2, HEAD - 26), lab, font=F_COL,
               fill=(90, 90, 90), anchor="ma")
    for r, (v, cn, _) in enumerate(VARIANTS):
        y = HEAD + r * CH
        d.text((16, y + CH // 2), cn, font=F_ROW, fill=INK, anchor="lm")
        p1 = os.path.join(SIL, "blk_%s_human_34.png" % v)
        p2 = os.path.join(COL, "blk_%s_human_near.png" % v)
        for c, p in enumerate((p1, p2)):
            if not os.path.exists(p):
                continue
            x = LEFT + c * CW
            s = fit(Image.open(p), CW - 10, CH - 10)
            img.paste(s, (x + (CW - s.width) // 2, y + (CH - s.height) // 2))
        d.line([0, y, W, y], fill=LINE)
    out = os.path.join(COL, "sheet_blk_pick.png")
    img.save(out)
    print("->", out)


def strip15():
    """15 m 条：直接从 1600×1000 的 15 m 实机图裁，保持 82.5 px/m 真尺寸。"""
    cell_w, cell_h = 220, 250
    LEFT, HEAD = 250, 96
    W, H = LEFT + cell_w * 4, HEAD + cell_h * 4
    img = Image.new("RGB", (W, H), BG)
    d = ImageDraw.Draw(img)
    d.text((24, 16), "15 m 真尺寸（82.5 px/m，含 2.4 px 描边）", font=F_TITLE, fill=INK)
    d.text((26, 66), "从 1600×1000 实机图原像素裁切，未缩放", font=F_SUB,
           fill=(110, 110, 110))
    for r, (v, cn, _) in enumerate(VARIANTS):
        y = HEAD + r * cell_h
        d.text((16, y + cell_h // 2), cn, font=F_ROW, fill=INK, anchor="lm")
        for c, (sp, rcn) in enumerate(SPECIES):
            p = os.path.join(COL, "blk_%s_%s_far.png" % (v, sp))
            m = os.path.join(COL, "raw", "_m_blk_%s_%s_far.png" % (v, sp))
            if not (os.path.exists(p) and os.path.exists(m)):
                continue
            im = Image.open(p).convert("RGB")
            a = np.array(Image.open(m).convert("RGBA"))[:, :, 3] > 128
            ys, xs = np.where(a)
            x0, x1 = max(0, xs.min() - 60), min(im.width, xs.max() + 60)
            y1 = min(im.height, ys.max() + 14)
            y0 = max(0, y1 - 196)
            crop = im.crop((x0, y0, x1, y1))
            x = LEFT + c * cell_w + (cell_w - crop.width) // 2
            gy = y + cell_h - 32
            img.paste(crop, (x, gy - crop.height))
            d.text((LEFT + c * cell_w + cell_w // 2, gy + 8), rcn, font=F_TAG,
                   fill=(90, 90, 90), anchor="ma")
        d.line([0, y + cell_h - 1, W, y + cell_h - 1], fill=LINE)
    out = os.path.join(COL, "sheet_blk_15m.png")
    img.save(out)
    print("->", out)


for v, cn, en in VARIANTS:
    sil_sheet(v, cn, en)
    color_sheet(v, cn, en)
pick_sheet()
strip15()

