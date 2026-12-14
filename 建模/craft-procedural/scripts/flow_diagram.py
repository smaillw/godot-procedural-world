"""使用流程 改前/改后 步骤图（2026-11-24 UI/视觉资产改造交付物）。

数字来源：tools_scratch/test_flow.gd 在改造前工程与改造后工程各跑一次的实测输出，
不是估的。秒数一栏是「按键次数 × 0.35 s 人类操作节拍」的换算，图上标明是估算。

运行：python flow_diagram.py
"""
import os

from PIL import Image, ImageDraw, ImageFont

OUT = r"D:\游戏\_shots\ui_p3\flow_before_after.png"
BG = (15, 19, 24, 255)
CARD = (20, 25, 32, 255)
LINE = (255, 255, 255, 30)
GOLD = (224, 199, 128, 255)
TXT = (232, 234, 228, 255)
DIM = (150, 158, 170, 255)
RED = (222, 120, 110, 255)
GREEN = (133, 194, 153, 255)

# (场景, 改前步骤, 改前按键, 改后步骤, 改后按键, 结论)
SCENES = [
    ("A  空手起步：做出石斧 → 砍下第一棵树",
     ["G 打开制作", "制作石斧", "（空手自动上手）", "左键 ×2", "树倒 · 木 +3"],
     4,
     ["G 打开制作", "制作石斧", "（空手自动上手）", "左键 ×2", "树倒 · 木 +3"],
     4,
     "持平：空手自动装备改造前就有，这条不是本次的增量"),
    ("B  手上正拿着火把：做出石斧 → 砍下第一棵树",
     ["G 打开制作", "制作石斧", "手上仍是火把", "T ×2 切到石斧", "左键 ×2", "树倒 · 木 +3"],
     7,
     ["G 打开制作", "制作石斧 · 已上手", "左键 ×2", "树倒 · 木 +3"],
     4,
     "7 → 4 次按键，少 3 次；实测 extra_T 2 → 0"),
    ("C  采完矿要照明：石镐 → 火把",
     ["T ×3（火把排在镐后面）"],
     3,
     ["4 一键直达（火把恒为 4）"],
     1,
     "3 → 1 次按键；T 循环变长是为了把火把归到末组，改用数字键即可"),
    ("D  挥动进行中换工具",
     ["左键起手", "按 2 换铁斧", "动作被掐断", "需重新起手"],
     3,
     ["左键起手", "按 2 换铁斧", "剩余挥动补续", "动作不断"],
     2,
     "实测 swing preserved：false → true"),
]

METRICS = [
    ("做完石斧后手上就是它（空手）", "是", "是", "持平"),
    ("做完石斧后手上就是它（手持火把）", "否，仍是火把", "是", "修复"),
    ("上条额外需要的 T 次数", "2", "0", "-2"),
    ("T：石斧 → 石镐", "2", "2", "持平"),
    ("T：石镐 → 火把", "3", "6", "+3（改走 4 键）"),
    ("T：石斧 → 长矛", "6", "5", "-1"),
    ("数字键覆盖", "2 斧 / 3 矛 / 4 火把 / 5 镐", "同左，未改键位", "任一工具 ≤1 键"),
    ("手持模型来源（石镐/火把/黑曜石镐）", "代码拼装", "GLB", "全部换真模型"),
    ("切换打断挥动", "打断", "补续", "修复"),
    ("同一句话连发 5 次的实际播报", "5 次", "1 次", "去重 0.9 s"),
]


def font(sz, bold=False):
    p = os.path.join(r"C:\Windows\Fonts", "msyhbd.ttc" if bold else "msyh.ttc")
    return ImageFont.truetype(p, sz) if os.path.exists(p) else ImageFont.load_default()


def main():
    pad = 24
    W = 1660
    box_w, box_h, gap = 200, 52, 26
    head = 96
    scene_h = 200
    tbl_head = 60
    row_h = 34
    H = head + len(SCENES) * scene_h + tbl_head + len(METRICS) * row_h + pad * 2
    img = Image.new("RGB", (W, H), BG)
    d = ImageDraw.Draw(img)
    d.text((pad, 18), "使用流程：改前 / 改后 步骤图", font=font(26, True), fill=GOLD)
    d.text((pad, 56), "步数与按键次数为 test_flow.gd 在两套工程上的实测值；"
                      "秒数按 0.35 s/次操作节拍换算，属估算。",
           font=font(14), fill=DIM)

    y = head
    for title, sb, kb, sa, ka, note in SCENES:
        d.text((pad, y), title, font=font(18, True), fill=TXT)
        for lane, (steps, keys, col) in enumerate([(sb, kb, RED), (sa, ka, GREEN)]):
            ly = y + 32 + lane * 62
            d.text((pad, ly + 14), "改前" if lane == 0 else "改后",
                   font=font(14, True), fill=col)
            x = pad + 56
            for i, s in enumerate(steps):
                d.rectangle([x, ly, x + box_w, ly + box_h], fill=CARD, outline=LINE)
                f = font(13)
                tw = d.textlength(s, font=f)
                d.text((x + (box_w - tw) / 2, ly + 17), s, font=f, fill=TXT)
                if i < len(steps) - 1:
                    ax = x + box_w + 4
                    d.line([ax, ly + box_h / 2, ax + gap - 10, ly + box_h / 2],
                           fill=DIM, width=2)
                    d.polygon([(ax + gap - 10, ly + box_h / 2 - 4),
                               (ax + gap - 4, ly + box_h / 2),
                               (ax + gap - 10, ly + box_h / 2 + 4)], fill=DIM)
                x += box_w + gap
            d.text((x + 6, ly + 8), "%d 次按键" % keys, font=font(15, True), fill=col)
            d.text((x + 6, ly + 30), "≈ %.1f s" % (keys * 0.35), font=font(12), fill=DIM)
        d.text((pad + 56, y + 32 + 2 * 62 + 4), note, font=font(13), fill=GOLD)
        y += scene_h

    y += 6
    d.text((pad, y), "实测数字对照", font=font(20, True), fill=GOLD)
    y += 36
    cols = [pad, pad + 520, pad + 800, pad + 1120]
    d.text((cols[0], y), "指标", font=font(14, True), fill=DIM)
    d.text((cols[1], y), "改前", font=font(14, True), fill=RED)
    d.text((cols[2], y), "改后", font=font(14, True), fill=GREEN)
    d.text((cols[3], y), "结论", font=font(14, True), fill=DIM)
    y += 26
    for name, b, a, r in METRICS:
        d.line([pad, y - 4, W - pad, y - 4], fill=(255, 255, 255, 18), width=1)
        d.text((cols[0], y + 4), name, font=font(14), fill=TXT)
        d.text((cols[1], y + 4), b, font=font(14), fill=DIM)
        d.text((cols[2], y + 4), a, font=font(14), fill=TXT)
        d.text((cols[3], y + 4), r, font=font(14), fill=GOLD)
        y += row_h

    img.save(OUT)
    print("[flow]", OUT, img.size)


if __name__ == "__main__":
    main()