"""图标统一后处理（2026-11-24 并线的第二道工序）。

Blender 出来的 256 图各自按包围盒取景，导致同一排图标里长矛细、木箱胖，
描边也没有。这一步把所有图标压到同一口径：

  1. 按 alpha 裁到内容 → 等比缩放到画布的 86%（长边），居中；
  2. 统一 2 px 深色描边（alpha 膨胀），暗底 UI 上不会糊成一团；
  3. 输出 128 / 48 / 32 三档对照图，32 px 那档就是验收用的「可辨」证据。

运行：
    python icon_finish.py                 # 处理全部 + 出对照图
    python icon_finish.py --sheet-only    # 只重出对照图
"""
import os
import sys

from PIL import Image, ImageDraw, ImageFilter

ICONDIR = r"D:\游戏\建模\godot\assets\icons\craft"
OUTDIR = r"D:\游戏\_shots\ui_p3"
CANVAS = 256
FILL = 0.86           # 内容长边占画布比例
# 2026-11-25「所有物品图标增加亮度」：只提亮内容，不碰描边。
# 先按 gamma 抬暗部（0.2 → 0.26），再乘 1.10 抬中间调；
# 高光 0.85 只到 0.95，不会把石刃、雪块烧成白片。
LIFT_GAMMA = 0.90
LIFT_GAIN = 1.10
OUTLINE_PX = 2
OUTLINE_COL = (10, 12, 17, 235)
UI_BG = (15, 19, 24, 255)   # = UITheme.CARD_BG

ORDER = [
    # 工具（9）
    "stone_axe", "iron_axe", "stone_pickaxe", "iron_pickaxe", "obsidian_pickaxe",
    "spear", "iron_spear", "obsidian_spear", "torch",
    # 容器（4）+ 材料绳
    "backpack", "big_backpack", "waterskin", "clay_pot", "rope",
    # 材料（12）
    "wood", "flint", "fiber", "clay", "hide", "snow",
    "frost_resin", "heat_stone", "obsidian", "iron_ore", "coal", "iron_ingot",
    # 食物（5）
    "berries", "mushrooms", "meat", "cooked_meat", "cooked_mushroom",
    # 建造（6）
    "campfire", "shelter", "chest", "fence", "workbench", "furnace",
]


def lift(im):
    """gamma + 增益提亮，alpha 原样保留。"""
    lut = [min(255, int(round(((i / 255.0) ** LIFT_GAMMA) * 255.0 * LIFT_GAIN)))
           for i in range(256)]
    r, g, b, a = im.split()
    return Image.merge("RGBA", (r.point(lut), g.point(lut), b.point(lut), a))


def normalize(im, do_lift=True):
    """裁到内容 → 统一缩放 → 居中 → 描边。do_lift=False 供浅底（状态栏）用，不提亮。"""
    im = im.convert("RGBA")
    bbox = im.getchannel("A").getbbox()
    if bbox is None:
        return im
    content = im.crop(bbox)
    target = int(CANVAS * FILL)
    w, h = content.size
    k = target / float(max(w, h))
    content = content.resize((max(1, int(w * k)), max(1, int(h * k))), Image.LANCZOS)

    if do_lift:
        content = lift(content)

    canvas = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
    canvas.paste(content, ((CANVAS - content.width) // 2,
                           (CANVAS - content.height) // 2), content)

    # 描边：把 alpha 膨胀 OUTLINE_PX 像素，铺一层深色，再把原图压回去
    a = canvas.getchannel("A")
    grown = a.filter(ImageFilter.MaxFilter(OUTLINE_PX * 2 + 1))
    edge = Image.new("RGBA", canvas.size, OUTLINE_COL)
    edge.putalpha(grown)
    out = Image.alpha_composite(edge, canvas)
    return out


def process_all():
    n = 0
    for key in ORDER:
        p = os.path.join(ICONDIR, key + ".png")
        if not os.path.exists(p):
            print("[miss]", key)
            continue
        normalize(Image.open(p)).save(p)
        n += 1
    print("[finish] normalized", n, "icons")


def sheet(px, cols, name, label=False):
    keys = [k for k in ORDER if os.path.exists(os.path.join(ICONDIR, k + ".png"))]
    pad = 10
    lab = 14 if label else 0
    cell = px + pad * 2
    rows = (len(keys) + cols - 1) // cols
    W = cols * cell + pad
    H = rows * (cell + lab) + pad + (22 if label else 0)
    img = Image.new("RGBA", (W, H), UI_BG)
    d = ImageDraw.Draw(img)
    if label:
        d.text((pad, 4), "%d px  (%d icons)" % (px, len(keys)), fill=(220, 210, 180, 255))
    for i, k in enumerate(keys):
        r, c = divmod(i, cols)
        x = pad + c * cell
        y = pad + (22 if label else 0) + r * (cell + lab)
        d.rectangle([x, y, x + cell - 2, y + cell - 2], fill=(20, 25, 32, 255),
                    outline=(255, 255, 255, 26))
        ic = Image.open(os.path.join(ICONDIR, k + ".png")).convert("RGBA")
        ic = ic.resize((px, px), Image.LANCZOS)
        img.alpha_composite(ic, (x + pad - 1, y + pad - 1))
        if label:
            d.text((x + 2, y + cell + 1), k[:16], fill=(150, 158, 170, 255))
    os.makedirs(OUTDIR, exist_ok=True)
    out = os.path.join(OUTDIR, name)
    img.convert("RGB").save(out)
    print("[sheet]", out, img.size)


if __name__ == "__main__":
    if "--sheet-only" not in sys.argv:
        process_all()
    sheet(128, 8, "icons_128.png")
    sheet(48, 12, "icons_48.png")
    sheet(32, 12, "icons_32_check.png", label=True)