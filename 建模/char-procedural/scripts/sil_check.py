# -*- coding: utf-8 -*-
"""剪影自检：统计每张黑白剪影的黑色连通块数量与面积占比。

一个"完整角色"应该只有 1 块（或明说的 2 块，如飘起的发梢）。
>1 块说明部件之间真的断开了 —— 这在 15 m 外会读成"浮空零件"。
"""
import os
import sys

import numpy as np
from PIL import Image
from scipy import ndimage

SRC = sys.argv[1] if len(sys.argv) > 1 else r"D:\游戏\_shots\char_cute\lab_sil"
PRE = sys.argv[2] if len(sys.argv) > 2 else "lab_"


def check(p):
    a = np.array(Image.open(p).convert("L"))
    m = a < 128
    lab, n = ndimage.label(m, structure=np.ones((3, 3)))
    objs = ndimage.find_objects(lab)
    sizes = ndimage.sum(m, lab, range(1, n + 1))
    items = []
    for i, s in enumerate(sizes):
        if s >= 12:
            sl = objs[i]
            items.append((int(s), (sl[1].start, sl[0].start, sl[1].stop, sl[0].stop)))
    items.sort(reverse=True)
    return len(items), items


for f in sorted(os.listdir(SRC)):
    if not f.startswith(PRE) or not f.endswith(".png"):
        continue
    n, big = check(os.path.join(SRC, f))
    if n > 1:
        print("%-34s blocks=%d %s" % (f, n, big[:5]))
print("done")
