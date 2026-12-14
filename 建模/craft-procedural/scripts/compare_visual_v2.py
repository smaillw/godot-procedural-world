"""第二轮视觉升级对照拼图：第一轮 UI（冷灰卡片）→ 田野手记（暖炭黑纸面）。

用户看的是第一轮 after 图说「AI 味重、太普通」，所以这里的「改前」
取 ui_p3/after_*（第一轮），不是最初的 before 基线。

运行：python compare_visual_v2.py
"""
import os

from PIL import Image, ImageDraw, ImageFont

BEFORE = {1600: r"D:\游戏\_shots\ui_p3\after_1600", 1280: r"D:\游戏\_shots\ui_p3\after_1280"}
AFTER = {1600: r"D:\游戏\_shots\ui_v2", 1280: r"D:\游戏\_shots\ui_v2_1280"}
OUT = r"D:\游戏\_shots\ui_v2_compare"

BG = (18, 16, 13, 255)
GOLD = (200, 164, 75, 255)
TXT = (237, 231, 218, 255)
DIM = (140, 134, 122, 255)
RED = (198, 118, 96, 255)

PAIRS = [
    ("制作页", "page_craft.png",
     "三列同构卡片网格，每卡一个圆角框 + 右下角状态胶囊；蓝灰底；解释性小字铺满",
     "单列索引 + 右侧编辑式版面；零圆角零包框，靠留白与字级差分層；黄铜只给当前与可执行", 1200),
    ("背包页", "page_bag.png",
     "左右两块圆角面板包框；空格子是刺眼纯黑方块；底部两句开发向说明",
     "透明容器 + 一条竖线分栏；空格子退到纸面之下；说明小字全删，只留物品自己的信息", 1200),
    ("图鉴页", "page_catalog.png",
     "31 件排 4 行但网格只留 3 行高，末行压在建造区上；每格一个方框",
     "网格高度按 4 行给足，与建造区彻底分开；格子去描边；详情改大图标 + 字级差的编辑式版面", 1200),
    ("角色页", "page_character.png",
     "装备三张圆角卡；四句开发向注释（没有护甲系统 / 主手只显示 equipped…）；预览冷黑底",
     "装备改无框条目，左侧黄铜短线只表示这一位装着东西；注释全删；预览底色贴齐纸面", 1200),
    ("HUD · 第三人称", "hud_third.png",
     "腰带九个小方框像一排按钮；面板圆角 + 四边包框；冷蓝灰文字",
     "腰带成一条状态带，当前件靠图标下方黄铜短线标出；面板零圆角只留顶边细线；全套暖色", 1200),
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


def build(res):
    bdir, adir = BEFORE[res], AFTER[res]
    outdir = os.path.join(OUT, str(res))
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
        d.text((pad, head), "第一轮", font=font(15, True), fill=RED)
        d.text((x2, head), "田野手记", font=font(15, True), fill=GOLD)
        for i, s in enumerate(lb):
            d.text((pad + 62, head + i * 22), s, font=note_f, fill=DIM)
        for i, s in enumerate(la):
            d.text((x2 + 76, head + i * 22), s, font=note_f, fill=TXT)
        y = head + note_h
        img.paste(ib, (pad, y))
        img.paste(ia, (x2, y))
        out = os.path.join(outdir, "cmp_" + fn)
        img.save(out)
        print("[cmp]", out, img.size)


if __name__ == "__main__":
    build(1600)
    build(1280)