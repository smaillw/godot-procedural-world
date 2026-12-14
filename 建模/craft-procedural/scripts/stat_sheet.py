"""stat_sheet.py — 状态栏四轴图标的「浅底」验收 + 状态条 mock。

状态栏坐在浅色底板上（hud.gd BarPlate.BG ≈ 198,194,186），和深色菜单完全相反：
这里怕的是「浅色图标融进浅底」（饥饿黄），而不是黑曜石沉底。故门控 BG 换浅底。
用法: python stat_sheet.py [raw_dir] [out_dir]
"""
import os
import sys
from PIL import Image, ImageDraw

import icon_finish as IF
import icon_gate as G

RAW = sys.argv[1] if len(sys.argv) > 1 else r"D:\游戏\_shots\icon_line\raw"
OUT = sys.argv[2] if len(sys.argv) > 2 else r"D:\游戏\_shots\icon_line"
os.makedirs(OUT, exist_ok=True)

G.BG = (198, 194, 186)          # 状态栏浅底
NAMES = ["heart", "food", "water", "thermo"]
FILL = {"heart": (199, 74, 69), "food": (204, 153, 64),
        "water": (84, 140, 176), "thermo": (199, 133, 69)}

finals = {}
for n in NAMES:
    src = os.path.join(RAW, "%s_stone.png" % n)
    im = IF.normalize(Image.open(src), do_lift=False)
    im.save(os.path.join(OUT, "stat_%s.png" % n))
    finals[n] = im

print("=== 状态栏门（26px · 浅底 198,194,186）===")
masks = {}
for n in NAMES:
    m = G.mask(finals[n], G.PX)
    fg, core = G.metrics(m)
    ct = G.contrast(finals[n], m)
    masks[n] = m
    ok = 0.04 <= fg <= 0.60 and ct >= 0.10
    print("[%s] %-7s fg=%.2f core=%.2f ct=%.2f" %
          ("PASS" if ok else "FAIL", n, fg, core, ct))

print("\n=== 互混 IoU（<=0.55；HUD 固定顺序+专色也承担识别）===")
worst = 0.0
for i in range(len(NAMES)):
    for j in range(i + 1, len(NAMES)):
        v = G.iou(masks[NAMES[i]], masks[NAMES[j]])
        worst = max(worst, v)
        print("%-7s vs %-7s %.2f %s" % (NAMES[i], NAMES[j], v, "OK" if v <= 0.55 else "!!"))


def sheet(px, path):
    cell = px + 10
    img = Image.new("RGB", (cell * len(NAMES), cell), G.BG)
    for i, n in enumerate(NAMES):
        t = finals[n].resize((px, px), Image.LANCZOS)
        img.paste(t, (i * cell + 5, 5), t)
    img.save(path)


sheet(128, os.path.join(OUT, "stat_128.png"))
sheet(26, os.path.join(OUT, "stat_26.png"))

# 状态条 mock：浅底板 + 四连排（26 图标 + 药丸槽 + 数字），还原 hud 底栏语境
W, H = 4 * 150 + 20, 46
img = Image.new("RGB", (W, H), G.BG)
d = ImageDraw.Draw(img)
d.rectangle([0, H - 3, W, H], fill=(84, 82, 79))          # 2px 深沿
for i, n in enumerate(NAMES):
    x = 10 + i * 150
    t = finals[n].resize((26, 26), Image.LANCZOS)
    img.paste(t, (x, 8), t)
    px = x + 32
    d.rounded_rectangle([px, 16, px + 78, 28], 6, fill=(60, 58, 55))
    d.rounded_rectangle([px + 1, 17, px + 1 + int(76 * 0.8), 27], 5, fill=FILL[n])
    d.text((px + 84, 14), "80", fill=(60, 58, 55))
img.save(os.path.join(OUT, "stat_strip_mock.png"))
print("\nsheets: stat_128 / stat_26 / stat_strip_mock")