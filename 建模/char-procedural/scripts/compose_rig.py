# -*- coding: utf-8 -*-
"""compose_rig.py — V4 骨架验证图：2.4 px 描边 + 连通性/描边环自检 + 对照表

角色线宽 2.4 px（纯外扩，不吃造型像素）；披风作为独立件单独描边。
自检：
  1. 角色 alpha 连通块数（>1 即"转动露缝/浮空"）；
  2. 描边环（距离变换 2.4 px 外圈）本身是否连通（断开说明轮廓在关节处裂开）。
"""
import glob
import os
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFont
from scipy import ndimage

RAW = r"D:\游戏\_shots\char_cute\rig_v4\raw"
OUT = r"D:\游戏\_shots\char_cute\rig_v4"
INK = np.array([30, 24, 19], dtype=np.float64)
FONT = r"C:\Windows\Fonts\msyh.ttc"


def alpha(p):
    im = Image.open(p)
    if im.mode != "RGBA":
        im = im.convert("RGBA")
    return np.array(im)[:, :, 3] > 128


def ring(mask, px):
    d = ndimage.distance_transform_edt(~mask)
    return (d <= px) & ~mask


def ring_pad(mask, px, pad=10):
    """先补边再算环：贴画框的剪影不会把环切碎，连通性才有意义。"""
    m = np.pad(mask, pad, constant_values=False)
    return ring(m, px), m


def ncomp(mask, min_px=12):
    lab, n = ndimage.label(mask, structure=np.ones((3, 3)))
    if n == 0:
        return 0
    sizes = ndimage.sum(mask, lab, range(1, n + 1))
    return int((sizes >= min_px).sum())


def nopen(mask, min_px=12):
    """描边环里有几条"断开的弧"。闭合环（绕着剪影或绕着腿缝的洞）都算合格。
    返回 (断弧数, 细缝桥接数)：宽 ≤4 px 的短条是两条腿之间被双侧 2.4 px 描边
    填满的一段墨线（原来是 1~2 px 背景缝），属于正常线宽行为，不是轮廓断裂。
    """
    lab, n = ndimage.label(mask, structure=np.ones((3, 3)))
    bad, bridge = 0, 0
    for i in range(1, n + 1):
        c = lab == i
        s = int(c.sum())
        if s < min_px:
            continue
        if ndimage.binary_fill_holes(c).sum() - s < 8:
            ys, xs = np.where(c)
            if min(ys.ptp(), xs.ptp()) <= 4 and s < 400:
                bridge += 1
            else:
                bad += 1
    return bad, bridge


def compose(base_p, char_p, cape_p=None, body_p=None):
    base = np.array(Image.open(base_p).convert("RGB")).astype(np.float64)
    full = alpha(char_p)
    body = full
    if body_p and os.path.exists(body_p):
        body = alpha(body_p)
    if cape_p and os.path.exists(cape_p):
        cm = alpha(cape_p)
        # 披风挂在身后：被身体挡住的那段不能画线，否则躯干正面会浮出一个黑框
        base[ring(cm, 2.4) & ~body] = INK
    r = ring(body, 2.4)
    base[r] = INK
    return Image.fromarray(np.clip(base, 0, 255).astype(np.uint8)), body, full


def main():
    files = [p for p in sorted(glob.glob(os.path.join(RAW, "*.png")))
             if not os.path.basename(p).startswith("_")]
    rows, n_bad, n_ring, n_bri = [], 0, 0, 0
    for p in files:
        f = os.path.basename(p)
        m = os.path.join(RAW, "_m_" + f)
        if not os.path.exists(m):
            continue
        c = os.path.join(RAW, "_c_" + f)
        bp = os.path.join(RAW, "_b_" + f)
        img, body, full = compose(p, m, c, bp)
        img.save(os.path.join(OUT, f))
        rb, _ = ring_pad(body, 2.4)
        nb, nt = ncomp(body), ncomp(rb)
        no, nbridge = nopen(rb)
        flag = "" if nb == 1 else "  <== 造型断开 %d 块" % nb
        if nb != 1:
            n_bad += 1
        if no:
            n_ring += 1
            flag += "  [描边断弧 %d 条]" % no
        if nbridge:
            n_bri += nbridge
            flag += "  (细缝桥 %d)" % nbridge
        rows.append((f, nb, nt, flag))
    for f, nb, nt, flag in rows:
        print("%-44s body=%d loop=%d%s" % (f, nb, nt, flag))
    print("[compose] %d 张 -> %s；造型断开 %d，描边断弧 %d，细缝桥接 %d"
          % (len(rows), OUT, n_bad, n_ring, n_bri))
    sheet(rows)


def sheet(rows):
    assets = []
    for f, *_ in rows:
        nm = f.split("_stand_")[0].split("_walk")[0]
        if nm not in assets:
            assets.append(nm)
    cols = ["stand_34", "stand_front", "stand_side", "walk1_34", "walk1_side",
            "walk2_34", "walk3_34"]
    CW, CH, LEFT, HEAD = 380, 250, 300, 96
    W, H = LEFT + CW * len(cols), HEAD + CH * len(assets)
    img = Image.new("RGB", (W, H), (250, 249, 246))
    d = ImageDraw.Draw(img)
    F_T = ImageFont.truetype(FONT, 40)
    F_S = ImageFont.truetype(FONT, 22)
    F_R = ImageFont.truetype(FONT, 30)
    F_C = ImageFont.truetype(FONT, 24)
    d.text((22, 14), "V4 方块组 · 硬绑站立 / 行走（2.4 px 描边）", font=F_T,
           fill=(26, 22, 18))
    d.text((24, 62), "权重 1.0 · 一方块一骨 · 髋摆 ±26° / 肩摆 ±20° · 兽对角 ±18~22°",
           font=F_S, fill=(110, 110, 110))
    for c, cd in enumerate(cols):
        lab = cd.replace("stand", "站立").replace("walk", "行走").replace("_34", " 3/4") \
                .replace("_front", " 正").replace("_side", " 侧")
        d.text((LEFT + c * CW + CW // 2, HEAD - 26), lab, font=F_C,
               fill=(90, 90, 90), anchor="ma")
    for r, nm in enumerate(assets):
        y = HEAD + r * CH
        d.text((16, y + CH // 2), nm.replace("qt_cute_v4_", ""), font=F_R,
               fill=(26, 22, 18), anchor="lm")
        for c, cd in enumerate(cols):
            p = os.path.join(OUT, "%s_%s.png" % (nm, cd))
            if not os.path.exists(p):
                continue
            s = Image.open(p).convert("RGB")
            k = min((CW - 8) / s.width, (CH - 8) / s.height)
            s = s.resize((max(1, int(s.width * k)), max(1, int(s.height * k))),
                         Image.LANCZOS)
            img.paste(s, (LEFT + c * CW + (CW - s.width) // 2,
                          y + (CH - s.height) // 2))
        d.line([0, y, W, y], fill=(226, 224, 218))
    out = os.path.join(OUT, "sheet_rig_v4.png")
    img.save(out)
    print("->", out)


if __name__ == "__main__":
    main()
