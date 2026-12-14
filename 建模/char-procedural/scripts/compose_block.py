# -*- coding: utf-8 -*-
"""把 lab_block_color/raw 的实机渲染合成 2.4 px 角色描边（+ 场景道具 0.9 px）。

角色线宽按已定 CHAR 档 2.4 px（1600×1000 实机口径）；世界道具 0.9 px。
用距离变换取精确到 0.1 px 的外扩环，不用 MaxFilter 的整数近似。
"""
import glob
import os

import numpy as np
from PIL import Image
from scipy import ndimage

RAW = r"D:\游戏\_shots\char_cute\lab_block_color\raw"
OUT = r"D:\游戏\_shots\char_cute\lab_block_color"
INK = np.array([30, 24, 19], dtype=np.float64)


def alpha(p):
    im = Image.open(p)
    if im.mode != "RGBA":
        im = im.convert("RGBA")
    return np.array(im)[:, :, 3] > 128


def ring(mask, px):
    d = ndimage.distance_transform_edt(~mask)
    return (d <= px) & ~mask


def compose(base_p, char_p, prop_p=None):
    base = np.array(Image.open(base_p).convert("RGB")).astype(np.float64)
    cm = alpha(char_p)
    if prop_p and os.path.exists(prop_p):
        pm = alpha(prop_p)
        r = ring(pm, 0.9)
        base[r] = base[r] * 0.25 + INK * 0.75
    base[cm] = np.array(Image.open(base_p).convert("RGB")).astype(np.float64)[cm]
    r = ring(cm, 2.4)
    base[r] = INK
    return Image.fromarray(np.clip(base, 0, 255).astype(np.uint8))


def main():
    n = 0
    for p in sorted(glob.glob(os.path.join(RAW, "*.png"))):
        f = os.path.basename(p)
        if f.startswith("_"):
            continue
        c = os.path.join(RAW, "_m_" + f)
        if not os.path.exists(c):
            continue
        pr = os.path.join(RAW, "_p_" + f)
        img = compose(p, c, pr)
        img.save(os.path.join(OUT, f))
        n += 1
    print("[compose] %d images -> %s" % (n, OUT))


main()
