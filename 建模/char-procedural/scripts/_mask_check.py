"""预览 PNG 的定量自检（无视觉模型时的替代验收手段）。

对每张预览图：
  1) 打印四角/中点的像素色与 Top-8 量化色的占比 —— 用于识别背景色与地面色；
  2) 用「非背景且非地面」的掩膜提取角色剪影；
  3) 统计剪影尺寸、填充率、亮度分位（证明不是近黑/爆白）；
  4) 逐行统计剪影「连通段数」(runs)，检测底部是否有左右腿分离、躯干高度处是否有手臂-躯干间隙。
"""
import os
import sys

import numpy as np
from PIL import Image


def runs_of(row):
    r, prev = 0, False
    for v in row:
        if v and not prev:
            r += 1
        prev = v
    return r


def main(d, keys):
    for k in keys:
        p = os.path.join(d, k + "_front.png")
        if not os.path.exists(p):
            continue
        im = Image.open(p).convert("RGB")
        a = np.asarray(im).astype(np.int32)
        h, w, _ = a.shape
        corners = {"tl": a[2, 2], "tr": a[2, w - 3], "bl": a[h - 3, 2],
                   "br": a[h - 3, w - 3], "mid": a[h // 2, w // 2],
                   "topmid": a[2, w // 2]}
        q = (a // 16 * 16).reshape(-1, 3)
        uq, cnt = np.unique(q, axis=0, return_counts=True)
        order = np.argsort(-cnt)[:6]
        tops = [(tuple(int(v) for v in uq[i] / 255.0 * 256), round(cnt[i] / q.shape[0], 3))
                for i in order]
        bg = corners["tl"]
        ground = corners["bl"]
        d1 = np.abs(a - bg).sum(axis=2)
        d2 = np.abs(a - ground).sum(axis=2)
        m = (d1 > 30) & (d2 > 30)
        ys, xs = np.nonzero(m)
        if len(ys) == 0:
            print(f"[{k}] 剪影为空（bg={bg} ground={ground}）")
            continue
        y0, y1, x0, x1 = int(ys.min()), int(ys.max()), int(xs.min()), int(xs.max())
        hh, ww = y1 - y0 + 1, x1 - x0 + 1
        fg = a[m]
        lum = fg.max(axis=1) / 255.0
        rows = {y: runs_of(m[y, x0:x1 + 1]) for y in range(y0, y1 + 1)}
        bot = [rows[y] for y in range(y1 - int(hh * 0.10), y1 + 1)]
        mid = [rows[y] for y in range(y0 + int(hh * 0.28), y0 + int(hh * 0.55))]
        print(f"[{k}] img={w}x{h} corners={corners}")
        print(f"     top tones={tops}")
        print(f"     剪影 {ww}x{hh}px fill={len(fg) / float(hh * ww):.3f} "
              f"lum_mean={lum.mean():.3f} lum_p2={np.percentile(lum, 2):.3f} "
              f"lum_p98={np.percentile(lum, 98):.3f}")
        print(f"     段数 max={max(rows.values())} 底部10%max={max(bot)} "
              f"躯干带max={max(mid)} 底部段数序列={bot[-8:]}")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else ".",
         sys.argv[2:] or ["villager_m", "villager_f", "elder", "child", "boar"])