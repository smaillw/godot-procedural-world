# -*- coding: utf-8 -*-
"""26px 自动验收 + 形准对照（普通 Python，2026-11-26 spike）。

读 _shots/icon_line/raw/*.png → icon_finish.normalize → 存最终图；
再在 26px 下算剪影指标，替代「肉眼看 32px 对照图」：
  coverage  前景占比（太细=棍、太胖=坨）
  contrast  与 UI 底色的平均亮度差（暗底上糊不糊）
  core      1px 腐蚀后是否还有核心（细刃会不会消失）
  IoU       两两剪影重合（会不会互相认错）
形准：与已验收的 assets/icons/craft 原图比 IoU（>=0.8 视为同形）。

运行：python icon_gate.py
"""
import os
import sys

from PIL import Image, ImageDraw, ImageFilter

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import icon_finish as IF

RAW = r"D:\游戏\_shots\icon_line\raw"
OUT = r"D:\游戏\_shots\icon_line"
ASSET = r"D:\游戏\建模\godot\assets\icons\craft"
BG = (15, 19, 24)
PX = 26


def mask(im, px):
    a = im.resize((px, px), Image.LANCZOS).getchannel("A")
    return a.point(lambda v: 255 if v > 128 else 0)


def metrics(m):
    w, h = m.size
    tot = w * h
    fg = sum(1 for v in m.getdata() if v) / tot
    core = sum(1 for v in m.filter(ImageFilter.MinFilter(3)).getdata() if v) / tot
    return fg, core


def contrast(im, m):
    rgb = im.resize((PX, PX), Image.LANCZOS).convert("RGB")
    acc = n = 0
    for (r, g, b), mv in zip(rgb.getdata(), m.getdata()):
        if mv:
            lum = 0.299 * r + 0.587 * g + 0.114 * b
            bl = 0.299 * BG[0] + 0.587 * BG[1] + 0.114 * BG[2]
            acc += abs(lum - bl) / 255.0
            n += 1
    return acc / max(1, n)


def iou(a, b):
    inter = sum(1 for x, y in zip(a.getdata(), b.getdata()) if x and y)
    union = sum(1 for x, y in zip(a.getdata(), b.getdata()) if x or y)
    return inter / max(1, union)


def main():
    os.makedirs(OUT, exist_ok=True)
    finals = {}
    for f in sorted(os.listdir(RAW)):
        if not f.endswith(".png"):
            continue
        name = f[:-4]
        im = IF.normalize(Image.open(os.path.join(RAW, f)))
        im.save(os.path.join(OUT, name + ".png"))
        finals[name] = im

    print("== 26px gate ==")
    masks = {}
    for name, im in finals.items():
        m = mask(im, PX)
        masks[name] = m
        fg, core = metrics(m)
        ct = contrast(im, m)
        # 阈值以已验收集校准（approved 工具 fg 0.06~0.12、obsidian ct 0.11），
        # 不凭空设「胖剪影」标准；core 只作信息，不作硬门。
        ok = 0.04 <= fg <= 0.60 and ct >= 0.10
        print("[%s] %s fg=%.2f core=%.2f contrast=%.2f" %
              ("PASS" if ok else "FAIL", name, fg, core, ct))

    print("== cross-item IoU (26px, distinct should be <0.55; same-item variants skipped) ==")
    keys = list(masks)
    for i in range(len(keys)):
        for j in range(i + 1, len(keys)):
            if keys[i].rsplit("_", 1)[0] == keys[j].rsplit("_", 1)[0]:
                continue
            v = iou(masks[keys[i]], masks[keys[j]])
            print("  [%s] %s vs %s = %.2f" %
                  ("WARN" if v > 0.55 else "ok", keys[i], keys[j], v))

    print("== shape fidelity vs approved (IoU>=0.8) ==")
    for gen, ref in (("pickaxe_stone", "stone_pickaxe"), ("spear_obsidian", "obsidian_spear")):
        rp = os.path.join(ASSET, ref + ".png")
        if gen in finals and os.path.exists(rp):
            a = mask(finals[gen], 64)
            b = mask(Image.open(rp), 64)
            print("  %s vs %s IoU64=%.2f" % (gen, ref, iou(a, b)))

    # 26px 验收条 + 128 对照
    for px, name in ((26, "gate_26.png"), (128, "gate_128.png")):
        pad = 8
        cell = px + pad * 2
        cols = len(finals)
        img = Image.new("RGB", (cols * cell + pad, cell + 20), BG)
        d = ImageDraw.Draw(img)
        for i, (k, im) in enumerate(finals.items()):
            x = pad + i * cell
            d.rectangle([x, 18, x + cell - 2, 18 + cell - 2], fill=(20, 25, 32),
                        outline=(255, 255, 255, 26))
            img.paste(im.resize((px, px), Image.LANCZOS), (x + pad - 1, 18 + pad - 1),
                      im.resize((px, px), Image.LANCZOS))
            d.text((x, 2), k[:14], fill=(150, 158, 170))
        img.save(os.path.join(OUT, name))
        print("[sheet]", os.path.join(OUT, name))


if __name__ == "__main__":
    main()