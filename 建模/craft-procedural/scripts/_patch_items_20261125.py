# -*- coding: utf-8 -*-
"""2026-11-25 材料/食物模型修正：铁锭、生肉、熟肉。

铁锭原来是一整块梯形板 + 一条亮条，32 px 读成「灰砖」；
生肉/熟肉是「粉红方肉 + 一根横穿的骨头」，读成夹心饼干。
"""
import io

P = r"D:\游戏\建模\craft-procedural\scripts\item_icons.py"
s = io.open(P, encoding="utf-8").read()


def cut(start, end, new):
    global s
    i = s.index(start)
    j = s.index(end, i)
    print("  cut %d..%d -> %d" % (i, j, len(new)))
    s = s[:i] + new + s[j:]


INGOT = '''def build_iron_ingot(b):
    """铁锭：两块错开叠放。原来是整块梯形板 + 一条亮条，32 px 读成灰砖；
    叠两块之后剪影自带「锭」的层次，顶面留一块亮钢当受光面。"""
    def ingot(cx, y0, cz, hx, hz, h, col, top, taper=0.86):
        hexa(b, [
            (cx - hx, y0, cz - hz), (cx + hx, y0, cz - hz),
            (cx + hx * taper, y0 + h, cz - hz * taper), (cx - hx * taper, y0 + h, cz - hz * taper),
            (cx - hx, y0, cz + hz), (cx + hx, y0, cz + hz),
            (cx + hx * taper, y0 + h, cz + hz * taper), (cx - hx * taper, y0 + h, cz + hz * taper),
        ], col)
        boxc(b, cx, y0 + h + 0.004, cz, hx * 1.72, 0.011, hz * 1.50, top)
    ingot(-0.055, 0.0, 0.015, 0.175, 0.078, 0.078, CM.C_IRON, CM.C_IRON_L)
    ingot(0.050, 0.072, -0.020, 0.150, 0.068, 0.072, CM.C_IRON, CM.C_IRON_L)
    # 压印：顶面上一道深色短杠，近看不是一块塑料
    boxc(b, 0.052, 0.152, -0.020, 0.070, 0.008, 0.014, CM.C_IRON_D)
    boxc(b, -0.058, 0.086, 0.015, 0.080, 0.008, 0.012, CM.C_IRON_D)
'''

MEAT = '''def _meat_body(b, col, dark, bone, char=None):
    """腿肉：一头厚、朝骨头方向收；骨头斜着伸出并带关节球。"""
    hexa(b, [
        (-0.20, 0.02, -0.09), (0.04, 0.02, -0.11),
        (0.10, 0.03, 0.07), (-0.15, 0.03, 0.09),
        (-0.16, 0.195, -0.06), (0.01, 0.215, -0.08),
        (0.05, 0.185, 0.05), (-0.12, 0.175, 0.07),
    ], col)
    # 上表面一条浅色肥边，让肉块有「切面」而不是纯色方块
    hexa(b, [
        (-0.15, 0.178, -0.05), (0.0, 0.198, -0.07),
        (0.03, 0.176, 0.03), (-0.11, 0.168, 0.06),
        (-0.14, 0.205, -0.04), (0.0, 0.225, -0.06),
        (0.02, 0.192, 0.02), (-0.10, 0.190, 0.05),
    ], dark)
    # 骨头：从肉块右侧斜着出来
    beam(b, (0.02, 0.10, 0.0), (0.30, 0.205, 0.0), 0.021, bone)
    boxc(b, 0.315, 0.215, 0.0, 0.058, 0.058, 0.058, bone)
    boxc(b, 0.058, 0.115, 0.0, 0.050, 0.050, 0.050, bone)
    if char is not None:
        for x in (-0.09, 0.02):
            boxc(b, x, 0.212, 0.0, 0.032, 0.010, 0.14, char)


def build_meat(b):
    _meat_body(b, CM.C_MEAT, CM.C_MEAT_D, CM.C_BONE)


def build_cooked_meat(b):
    _meat_body(b, CM.C_MEAT_COOK, CM.C_MUSH_D, CM.C_BONE, CM.C_SOOT)
'''

cut("def build_iron_ingot(b):", "# ---------------------------------------------------------------- 食物",
    INGOT + "\n\n")
cut("def build_meat(b):", "ITEMS = {", MEAT + "\n\n")

io.open(P, "w", encoding="utf-8", newline="\n").write(s)
print("item_icons.py ->", len(s))
