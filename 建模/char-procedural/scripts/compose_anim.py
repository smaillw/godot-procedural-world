# -*- coding: utf-8 -*-
"""compose_anim.py — Idle / Walk / Run 三态对比图（2.4 px 描边）+ 自检

口径与上一轮一致：
  1. alpha 连通块数（>1 = 造型断开/浮空）；
  2. 描边环（距离变换 2.4 px 外圈）连通性（断弧计数）；
  3. 两腿之间被双侧描边填满的短墨条单独记为「细缝桥」，不算断弧。
再按 Idle / Walk / Run 分组汇总，出 3/4 与侧视两张对比表。
"""
import glob
import os
import re

import numpy as np
from PIL import Image, ImageDraw, ImageFont
from scipy import ndimage

RAW = r"D:\游戏\_shots\char_cute\rig_v4_anim\raw"
OUT = r"D:\游戏\_shots\char_cute\rig_v4_anim"
INK = np.array([30, 24, 19], dtype=np.float64)
FONT = r"C:\Windows\Fonts\msyh.ttc"

PAT = re.compile(r"^(qt_cute_v4_[a-z_]+?)_(idle|walk|run)([123])_(34|side)$")
ASSETS = ["qt_cute_v4_human", "qt_cute_v4_human_dressed",
          "qt_cute_v4_mount", "qt_cute_v4_herb", "qt_cute_v4_carn"]
ASSET_CN = {"qt_cute_v4_human": "人形", "qt_cute_v4_human_dressed": "人形 · 着装",
            "qt_cute_v4_mount": "坐骑", "qt_cute_v4_herb": "草食",
            "qt_cute_v4_carn": "肉食"}
STATES = ["idle", "walk", "run"]
STATE_CN = {"idle": "待机 Idle", "walk": "行走 Walk", "run": "奔跑 Run"}


def alpha(p):
    im = Image.open(p)
    if im.mode != "RGBA":
        im = im.convert("RGBA")
    return np.array(im)[:, :, 3] > 128


def ring(mask, px):
    d = ndimage.distance_transform_edt(~mask)
    return (d <= px) & ~mask


def ring_pad(mask, px, pad=10):
    m = np.pad(mask, pad, constant_values=False)
    return ring(m, px), m


def ncomp(mask, min_px=12):
    lab, n = ndimage.label(mask, structure=np.ones((3, 3)))
    if n == 0:
        return 0
    sizes = ndimage.sum(mask, lab, range(1, n + 1))
    return int((sizes >= min_px).sum())


def nopen(mask, min_px=12):
    """描边环里有几条"断开的弧"。返回 (断弧, 细缝桥, 窄缝毛刺)。
    宽 ≤4 px 的短条 = 两腿之间被双侧 2.4 px 描边填满的墨线（细缝桥）；
    <90 px 且外接框 ≤26 px 的孤立小块 = 窄缝处描边环被挤断的小毛刺，
    实测都出现在两腿/蹄相接的凹角，不是轮廓断裂。
    """
    lab, n = ndimage.label(mask, structure=np.ones((3, 3)))
    bad, bridge, spur = 0, 0, 0
    for i in range(1, n + 1):
        c = lab == i
        s = int(c.sum())
        if s < min_px:
            continue
        if ndimage.binary_fill_holes(c).sum() - s < 8:
            ys, xs = np.where(c)
            if min(ys.ptp(), xs.ptp()) <= 4 and s < 400:
                bridge += 1
            elif s < 90 and max(ys.ptp(), xs.ptp()) <= 26:
                spur += 1
            else:
                bad += 1
    return bad, bridge, spur


def compose(base_p, mask_p, cape_p=None, body_p=None):
    base = np.array(Image.open(base_p).convert("RGB")).astype(np.float64)
    full = alpha(mask_p)
    body = alpha(body_p) if body_p and os.path.exists(body_p) else full
    if cape_p and os.path.exists(cape_p):
        base[ring(alpha(cape_p), 2.4) & ~body] = INK
    base[ring(body, 2.4)] = INK
    return Image.fromarray(np.clip(base, 0, 255).astype(np.uint8)), body


def main():
    files = [p for p in sorted(glob.glob(os.path.join(RAW, "*.png")))
             if not os.path.basename(p).startswith("_")]
    rows, stat = [], {s: [0, 0, 0, 0] for s in STATES}   # 断开张 / 断弧张 / 细缝桥 / 毛刺
    n_img = 0
    for p in files:
        m = PAT.match(os.path.basename(p)[:-4])
        if not m:
            continue
        asset, state, idx, view = m.group(1), m.group(2), m.group(3), m.group(4)
        mask = os.path.join(RAW, "_m_" + os.path.basename(p))
        if not os.path.exists(mask):
            continue
        cape = os.path.join(RAW, "_c_" + os.path.basename(p))
        bodyp = os.path.join(RAW, "_b_" + os.path.basename(p))
        img, body = compose(p, mask, cape, bodyp)
        img.save(os.path.join(OUT, os.path.basename(p)))
        n_img += 1
        rb, _ = ring_pad(body, 2.4)
        nb, nt = ncomp(body), ncomp(rb)
        no, nbridge, nspur = nopen(rb)
        flag = "" if nb == 1 else "  <== 造型断开 %d 块" % nb
        if nb != 1:
            stat[state][0] += 1
        if no:
            stat[state][1] += 1
            flag += "  [描边断弧 %d]" % no
        if nbridge:
            stat[state][2] += nbridge
            flag += "  (细缝桥 %d)" % nbridge
        if nspur:
            stat[state][3] += nspur
            flag += "  (窄缝毛刺 %d)" % nspur
        rows.append((asset, state, int(idx), view, nb, nt, flag))
        if flag:
            print("%-40s %s" % (os.path.basename(p), flag))
    for s in STATES:
        print("[compose] %-4s 断开 %d 张，断弧 %d 张，细缝桥 %d 条，窄缝毛刺 %d 个"
              % (s, stat[s][0], stat[s][1], stat[s][2], stat[s][3]))
    print("[compose] %d 张 -> %s" % (n_img, OUT))
    for view in ("34", "side"):
        sheet(rows, view)


def sheet(rows, view):
    cols = [(s, i) for s in STATES for i in (1, 2, 3)]
    CW, CH, LEFT, HEAD = 250, 250, 200, 152
    CROP = (400, 80, 1200, 880)      # 五件共用同一裁切窗，机位/背景口径不变
    W = LEFT + CW * len(cols)
    H = HEAD + CH * len(ASSETS)
    img = Image.new("RGB", (W, H), (250, 249, 246))
    d = ImageDraw.Draw(img)
    F_T = ImageFont.truetype(FONT, 38)
    F_S = ImageFont.truetype(FONT, 21)
    F_R = ImageFont.truetype(FONT, 28)
    F_C = ImageFont.truetype(FONT, 21)
    view_cn = "3/4 视角" if view == "34" else "侧视"
    d.text((22, 12), "V4 方块组 · 三态对比（%s，2.4 px 描边）" % view_cn,
           font=F_T, fill=(26, 22, 18))
    d.text((24, 60), "同一机位 / 同一背景；每态 3 帧（接触 / 过渡 / 反向接触）；"
                     "脚底逐帧压回地面",
           font=F_S, fill=(110, 110, 110))
    # 状态组标题
    for si, s in enumerate(STATES):
        x0 = LEFT + si * CW * 3
        d.rectangle([x0 + 3, 92, x0 + CW * 3 - 3, H - 6],
                    fill=(243, 242, 238) if si % 2 == 0 else (247, 246, 242))
        d.text((x0 + CW * 3 // 2, 96), STATE_CN[s], font=F_C,
               fill=(70, 70, 70), anchor="ma")
    for c, (s, i) in enumerate(cols):
        d.text((LEFT + c * CW + CW // 2, 126), "帧 %d" % i, font=F_C,
               fill=(120, 120, 120), anchor="ma")
    for r, asset in enumerate(ASSETS):
        y = HEAD + r * CH
        d.text((16, y + CH // 2), ASSET_CN[asset], font=F_R,
               fill=(26, 22, 18), anchor="lm")
        for c, (s, i) in enumerate(cols):
            p = os.path.join(OUT, "%s_%s%d_%s.png" % (asset, s, i, view))
            if not os.path.exists(p):
                continue
            im = Image.open(p).convert("RGB").crop(CROP)
            k = min((CW - 8) / im.width, (CH - 8) / im.height)
            im = im.resize((max(1, int(im.width * k)), max(1, int(im.height * k))),
                           Image.LANCZOS)
            img.paste(im, (LEFT + c * CW + (CW - im.width) // 2,
                           y + (CH - im.height) // 2))
        d.line([0, y, W, y], fill=(226, 224, 218))
    out = os.path.join(OUT, "sheet_anim_%s.png" % view)
    img.save(out)
    print("->", out)


if __name__ == "__main__":
    main()
