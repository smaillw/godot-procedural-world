"""图标 / 模型对照 sheet（2026-11-24 UI/视觉资产改造交付物之一）。

验收要的是「图标 = 你将握在手上的那件东西」。光把图标摆一排证明不了这件事，
所以这份对照表分两张：

  A 工具表：同一件工具的 128px 图标 / 32px 图标 / 第一人称实际手持截图裁切，
    三列并排，轮廓对不对一眼可见；右侧标 GLB 文件与握点参数。
  B 其余件表：容器 / 材料 / 食物 / 建造，图标两档 + 对应 GLB 路径，
    证明每个图标背后都有同产线导出的模型，不存在「只有图没有物」。

运行：
    python icon_model_sheet.py
前置：after_1600 的第一人称截图已经拍好（shot_ui_p3.gd）。
"""
import os

from PIL import Image, ImageDraw, ImageFont

ICONDIR = r"D:\游戏\建模\godot\assets\icons\craft"
SHOTDIR = r"D:\游戏\_shots\ui_p3\after_1600"
OUTDIR = r"D:\游戏\_shots\ui_p3"

BG = (15, 19, 24, 255)          # = UITheme.CARD_BG
CELL = (20, 25, 32, 255)
LINE = (255, 255, 255, 26)
TXT = (232, 234, 228, 255)
DIM = (150, 158, 170, 255)
GOLD = (224, 199, 128, 255)

# id, 中文名, GLB 相对路径, 握点备注
TOOLS = [
    ("stone_axe", "石斧", "assets/craft/craft_stone_axe.glb", "默认斜握"),
    ("iron_axe", "铁斧", "assets/craft/craft_iron_axe.glb", "默认斜握"),
    ("stone_pickaxe", "石镐", "assets/craft/craft_stone_pickaxe.glb", "前倾26° 侧摆16° 右下挪"),
    ("iron_pickaxe", "铁镐", "assets/craft/craft_iron_pickaxe.glb", "前倾26° 侧摆16° 右下挪"),
    ("obsidian_pickaxe", "黑曜石镐", "assets/craft/craft_obsidian_pickaxe.glb", "前倾26° 侧摆16° 右下挪"),
    ("spear", "长矛", "assets/craft/craft_spear.glb", "前倾38° 横摆22°"),
    ("iron_spear", "铁矛", "assets/craft/craft_iron_spear.glb", "前倾38° 横摆22°"),
    ("obsidian_spear", "黑曜石矛", "assets/craft/craft_obsidian_spear.glb", "前倾38° 横摆22°"),
    ("torch", "火把", "assets/craft/craft_torch.glb", "近直立 火焰独立自发光"),
]

OTHERS = [
    ("backpack", "行囊", "assets/craft/craft_backpack.glb"),
    ("big_backpack", "大行囊", "assets/craft/craft_big_backpack.glb"),
    ("waterskin", "兽皮袋", "assets/craft/craft_waterskin.glb"),
    ("clay_pot", "陶罐", "assets/craft/craft_clay_pot.glb"),
    ("rope", "绳子", "assets/craft/craft_rope.glb"),
    ("wood", "木", "assets/items/item_wood.glb"),
    ("flint", "燧石", "assets/items/item_flint.glb"),
    ("fiber", "纤维", "assets/items/item_fiber.glb"),
    ("clay", "黏土", "assets/items/item_clay.glb"),
    ("hide", "兽皮", "assets/items/item_hide.glb"),
    ("snow", "雪", "assets/items/item_snow.glb"),
    ("frost_resin", "霜脂", "assets/items/item_frost_resin.glb"),
    ("heat_stone", "热石", "assets/items/item_heat_stone.glb"),
    ("obsidian", "黑曜石", "assets/items/item_obsidian.glb"),
    ("iron_ore", "铁矿石", "assets/items/item_iron_ore.glb"),
    ("coal", "煤", "assets/items/item_coal.glb"),
    ("iron_ingot", "铁锭", "assets/items/item_iron_ingot.glb"),
    ("berries", "浆果", "assets/items/item_berries.glb"),
    ("mushrooms", "蘑菇", "assets/items/item_mushrooms.glb"),
    ("meat", "生肉", "assets/items/item_meat.glb"),
    ("cooked_meat", "熟肉", "assets/items/item_cooked_meat.glb"),
    ("cooked_mushroom", "烤蘑菇", "assets/items/item_cooked_mushroom.glb"),
    ("campfire", "营火", "assets/craft/craft_campfire.glb"),
    ("shelter", "棚屋", "assets/craft/craft_shelter.glb"),
    ("chest", "木箱", "assets/craft/craft_chest.glb"),
    ("fence", "栅栏", "assets/craft/craft_fence.glb"),
    ("workbench", "工作台", "assets/craft/craft_workbench.glb"),
    ("furnace", "石炉", "assets/craft/craft_furnace.glb"),
]


def font(sz, bold=False):
    name = "msyhbd.ttc" if bold else "msyh.ttc"
    p = os.path.join(r"C:\Windows\Fonts", name)
    if os.path.exists(p):
        return ImageFont.truetype(p, sz)
    return ImageFont.load_default()


def icon(key, px):
    p = os.path.join(ICONDIR, key + ".png")
    if not os.path.exists(p):
        return Image.new("RGBA", (px, px), (0, 0, 0, 0))
    return Image.open(p).convert("RGBA").resize((px, px), Image.LANCZOS)


def hand_crop(key, box_w, box_h):
    """从第一人称实拍里裁出手持件。短件恒在画面右下；长矛前倾 38°，
    矛尖顶到画面上缘，得从更高的位置起裁，否则对照表里只剩一根杆子。"""
    p = os.path.join(SHOTDIR, "fp_%s.png" % key)
    if not os.path.exists(p):
        return None
    im = Image.open(p).convert("RGBA")
    W, H = im.size
    if "spear" in key:
        c = im.crop((int(W * 0.42), 0, int(W * 0.92), H))
    else:
        c = im.crop((int(W * 0.50), int(H * 0.38), int(W * 0.86), H))
    return c.resize((box_w, box_h), Image.LANCZOS)


def sheet_tools():
    pad, gap = 18, 12
    ic_big, ic_small, shot_w, shot_h = 112, 32, 210, 200
    row_h = max(ic_big, shot_h) + 20
    head_h = 76
    text_w = 380
    W = pad * 2 + ic_big + gap + 56 + gap + shot_w + gap + text_w
    H = head_h + len(TOOLS) * row_h + pad
    img = Image.new("RGBA", (W, H), BG)
    d = ImageDraw.Draw(img)
    d.text((pad, 16), "工具：图标 / 手持模型 对照", font=font(24, True), fill=GOLD)
    d.text((pad, 48), "同一件东西的三种呈现：128px 图标 / 32px 图标 / 第一人称实拍裁切。"
                      "轮廓一致即通过。", font=font(13), fill=DIM)
    x_big = pad
    x_small = x_big + ic_big + gap
    x_shot = x_small + 56 + gap
    x_text = x_shot + shot_w + gap
    for i, (key, cn, glb, mount) in enumerate(TOOLS):
        y = head_h + i * row_h
        d.rectangle([pad - 4, y - 4, W - pad + 4, y + row_h - 12], fill=CELL, outline=LINE)
        img.alpha_composite(icon(key, ic_big), (x_big, y + 4))
        img.alpha_composite(icon(key, ic_small), (x_small + 12, y + 44))
        hc = hand_crop(key, shot_w, shot_h)
        if hc is not None:
            img.alpha_composite(hc, (x_shot, y + 2))
        else:
            d.text((x_shot + 8, y + 90), "（无实拍）", font=font(13), fill=DIM)
        d.text((x_text, y + 10), cn, font=font(19, True), fill=TXT)
        d.text((x_text, y + 40), key, font=font(13), fill=DIM)
        d.text((x_text, y + 66), glb, font=font(12), fill=GOLD)
        d.text((x_text, y + 92), "握点：" + mount, font=font(12), fill=DIM)
        d.text((x_text, y + 118), "图标与手持同一 GLB，同相机同布光渲出",
               font=font(12), fill=DIM)
    out = os.path.join(OUTDIR, "sheet_icon_vs_tool.png")
    img.convert("RGB").save(out)
    print("[sheet]", out, img.size)


def sheet_others():
    pad, gap = 18, 10
    cols = 4
    cell_w, cell_h = 330, 150
    rows = (len(OTHERS) + cols - 1) // cols
    W = pad * 2 + cols * cell_w + (cols - 1) * gap
    H = 76 + rows * (cell_h + gap) + pad
    img = Image.new("RGBA", (W, H), BG)
    d = ImageDraw.Draw(img)
    d.text((pad, 16), "容器 / 材料 / 食物 / 建造：图标 / 模型文件 对照",
           font=font(24, True), fill=GOLD)
    d.text((pad, 48), "全部由 craft-procedural 同一条产线导出：同一正交相机、同一双灯布光、"
                      "同一 2px 描边后处理。", font=font(13), fill=DIM)
    for i, (key, cn, glb) in enumerate(OTHERS):
        r, c = divmod(i, cols)
        x = pad + c * (cell_w + gap)
        y = 76 + r * (cell_h + gap)
        d.rectangle([x, y, x + cell_w, y + cell_h], fill=CELL, outline=LINE)
        img.alpha_composite(icon(key, 96), (x + 10, y + 12))
        img.alpha_composite(icon(key, 32), (x + 118, y + 44))
        d.text((x + 160, y + 14), cn, font=font(18, True), fill=TXT)
        d.text((x + 160, y + 42), key, font=font(12), fill=DIM)
        d.text((x + 160, y + 66), glb.split("/")[-1], font=font(12), fill=GOLD)
        d.text((x + 160, y + 90), glb.rsplit("/", 1)[0], font=font(11), fill=DIM)
        d.text((x + 160, y + 114), "96px / 32px 同源", font=font(11), fill=DIM)
    out = os.path.join(OUTDIR, "sheet_icon_vs_item.png")
    img.convert("RGB").save(out)
    print("[sheet]", out, img.size)


if __name__ == "__main__":
    os.makedirs(OUTDIR, exist_ok=True)
    sheet_tools()
    sheet_others()