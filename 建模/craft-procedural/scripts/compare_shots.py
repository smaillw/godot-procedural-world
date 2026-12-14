"""before / after 对照拼图（2026-11-24 UI/视觉资产改造交付物）。

单张截图看不出「改了什么」，所以把同一机位、同一光照、同一存档状态的
改造前后两张并排拼一张，上方标出这一对要看的点。

运行：python compare_shots.py
"""
import os

from PIL import Image, ImageDraw, ImageFont

ROOT = r"D:\游戏\_shots\ui_p3"
BG = (12, 15, 20, 255)
GOLD = (224, 199, 128, 255)
TXT = (232, 234, 228, 255)
DIM = (150, 158, 170, 255)
RED = (222, 120, 110, 255)
GREEN = (133, 194, 153, 255)

# (标题, 文件名, 改前看点, 改后看点, 目标宽度)
PAIRS = [
    ("制作页", "page_craft.png",
     "末行「熟肉/烤蘑菇」溢出面板被裁；熟肉·烤蘑菇·热石是灰方块程序图标；无三态角标",
     "滚动区 6 整行不切卡；37 件图标同产线；每卡右下角标未制作/已拥有/已装备", 1200),
    ("背包页 · 工具腰带", "page_bag.png",
     "腰带只有「有/没有」，看不出正拿着哪把；无快捷键提示",
     "九格三态：手上（金）/有（青绿）/未制作（灰），格内右下角标 2/3/4/5", 1200),
    ("HUD · 第三人称", "hud_third.png",
     "左下只有背包负重条，当前工具要靠左上角小字读",
     "左下常驻九格工具腰带，当前件金边，一眼看出有没有、拿的是哪把", 1200),
    ("第一人称 · 石镐", "fp_stone_pickaxe.png",
     "代码拼装的镐：几何与图标不是一套，正对镜头挡住画面中部",
     "craft_stone_pickaxe.glb 与图标同一件；前倾 26° 侧摆 16° 右下挪，让开准星", 1200),
    ("第一人称 · 火把", "fp_torch.png",
     "代码拼装：两只对称圆锥当火焰，与图标火焰不同语言",
     "craft_torch.glb；六棱宽底偏心上段火焰，TorchFlame 独立自发光节点", 1200),
    ("第三人称 · 大行囊挂点", "gear_third_big.png",
     "大行囊挂点偏高，卷铺盖顶到头部，背面看像顶了个箱子",
     "挂点下沉到肩线以下（y 0.64→0.33，scale 0.92→0.88），头部完整可见", 1200),
]


def font(sz, bold=False):
    p = os.path.join(r"C:\Windows\Fonts", "msyhbd.ttc" if bold else "msyh.ttc")
    return ImageFont.truetype(p, sz) if os.path.exists(p) else ImageFont.load_default()


def wrap(d, text, f, max_w):
    lines, cur = [], ""
    for ch in text:
        if d.textlength(cur + ch, font=f) > max_w:
            lines.append(cur)
            cur = ch
        else:
            cur += ch
    if cur:
        lines.append(cur)
    return lines


def build(res, tag):
    bdir = os.path.join(ROOT, "before_%d" % res)
    adir = os.path.join(ROOT, "after_%d" % res)
    outdir = os.path.join(ROOT, "compare_%d" % res)
    os.makedirs(outdir, exist_ok=True)
    for title, fn, nb, na, tw in PAIRS:
        pb, pa = os.path.join(bdir, fn), os.path.join(adir, fn)
        if not (os.path.exists(pb) and os.path.exists(pa)):
            print("[skip]", fn)
            continue
        ib = Image.open(pb).convert("RGB")
        ia = Image.open(pa).convert("RGB")
        th = int(tw * ib.height / ib.width)
        ib = ib.resize((tw, th), Image.LANCZOS)
        ia = ia.resize((tw, th), Image.LANCZOS)
        pad, gap, head = 20, 16, 56
        note_f = font(14)
        W = pad * 2 + tw * 2 + gap
        tmp = ImageDraw.Draw(Image.new("RGB", (10, 10)))
        lb = wrap(tmp, nb, note_f, tw - 8)
        la = wrap(tmp, na, note_f, tw - 8)
        note_h = max(len(lb), len(la)) * 22 + 14
        H = head + note_h + th + pad + 26
        img = Image.new("RGB", (W, H), BG)
        d = ImageDraw.Draw(img)
        d.text((pad, 14), "%s  ·  %d×%d" % (title, res, int(res * 9 / 16)),
               font=font(22, True), fill=GOLD)
        x2 = pad + tw + gap
        d.text((pad, head), "改前", font=font(15, True), fill=RED)
        d.text((x2, head), "改后", font=font(15, True), fill=GREEN)
        for i, s in enumerate(lb):
            d.text((pad + 46, head + i * 22), s, font=note_f, fill=DIM)
        for i, s in enumerate(la):
            d.text((x2 + 46, head + i * 22), s, font=note_f, fill=TXT)
        y = head + note_h
        img.paste(ib, (pad, y))
        img.paste(ia, (x2, y))
        out = os.path.join(outdir, "cmp_" + fn)
        img.save(out)
        print("[cmp]", out, img.size)


if __name__ == "__main__":
    build(1600, "16")
    build(1280, "12")