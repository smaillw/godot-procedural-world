# -*- coding: utf-8 -*-
"""参数化零件库（产线探索 spike，2026-11-26）。

只负责「按参数装配零件」；渲染 / 后处理仍走 craft_models.icon_render /
icon_finish.normalize，保证风格只有一个出口。本模块在 Blender 内运行。

零件 = 可复用几何函数；材质 = 一张色板映射（stone/iron/obsidian）。
新物品 = 一条 spec（零件列表 + 材质列表），不再逐张写坐标。
"""
import craft_models as CM

# 材质槽 → 现有色板（与 craft_models / tools.gd 同族）。换材质只换这张表。
MATS = {
    "stone":    dict(body=CM.C_STONE,    edge=CM.C_STONE_L,    socket=CM.C_STONE_D,    handle=CM.C_WOOD),
    "iron":     dict(body=CM.C_IRON,     edge=CM.C_STEEL,      socket=CM.C_IRON_D,     handle=CM.C_WOOD_D),
    "obsidian": dict(body=CM.C_OBSIDIAN, edge=CM.C_GLASS_EDGE, socket=CM.C_OBSIDIAN_D, handle=CM.C_WOOD_D),
}


def p_handle(b, s, M):
    CM.tool_handle(b, s.get("y0", -0.30), s.get("y1", 0.37),
                   s.get("hw", 0.020), M["handle"])


def p_lash(b, s, M):
    CM.tool_lash(b, s.get("y", 0.28))


def p_socket(b, s, M):
    CM.boxc(b, 0.0, s.get("y", 0.336), 0.0,
            s.get("w", 0.076), s.get("h", 0.086), s.get("d", 0.066), M["socket"])


def p_head_pick(b, s, M):
    """镐头 = 一条两端收尖的弧。span/rise/drop/hc/ht 全参数化。"""
    span = s.get("span", 0.258); rise = s.get("rise", 0.350); drop = s.get("drop", 0.112)
    hc = s.get("hc", 0.038); ht = s.get("ht", 0.008)
    xs = [-span, -span * 0.65, 0.0, span * 0.65, span]
    ys = [rise - drop, rise - drop * 0.36, rise, rise - drop * 0.36, rise - drop]
    hs = [ht, hc * 0.63, hc, hc * 0.63, ht]
    ts = [ht, hc * 0.45, hc * 0.68, hc * 0.45, ht]
    pts = list(zip(xs, ys))
    CM.arc_bar(b, pts, hs, ts, M["body"])
    CM.arc_bar(b, pts, [max(0.002, h * 0.42) for h in hs], [0.004] * 5,
               M["edge"], zc=-0.026)


def p_head_spear(b, s, M):
    """矛头 = 矛座 + 绑绳 + 三段叶形刃 + 亮脊。top/w/len/t 参数化。"""
    top = s.get("top", 0.86)
    w = s.get("w", 0.054); L = s.get("len", 0.304); t = s.get("t", 0.014)
    CM.prism(b, top - 0.018, top + 0.058, 0.031, 0.031, 0.024, 0.040, M["socket"])
    CM.boxc(b, 0.0, top - 0.002, 0.0, 0.064, 0.022, 0.064, CM.C_FIBER_D)
    CM.boxc(b, 0.0, top + 0.032, 0.0, 0.060, 0.020, 0.060, CM.C_FIBER)
    y0 = top + 0.058
    CM.prism(b, y0, y0 + L * 0.34, 0.034, 0.011, w, t, M["body"])
    CM.prism(b, y0 + L * 0.34, y0 + L * 0.67, w, t, w * 0.74, t * 0.71, M["body"])
    CM.prism(b, y0 + L * 0.67, y0 + L, w * 0.48, t * 0.64, 0.003, 0.002, M["body"])
    CM.prism(b, y0 + 0.022, y0 + L * 0.93, 0.005, 0.006, 0.003, 0.002, M["edge"])


def p_head_shovel(b, s, M):
    """铲头（新零件）：宽肩 → 收腰 → 尖，前侧一条亮刃。w/len/t 参数化。"""
    y = s.get("y", 0.34)
    w = s.get("w", 0.15); L = s.get("len", 0.26); t = s.get("t", 0.018)
    CM.boxc(b, 0.0, y, 0.0, 0.06, 0.06, 0.05, M["socket"])
    y0 = y + 0.03
    CM.prism(b, y0, y0 + L * 0.5, w * 0.5, t, w * 0.42, t * 0.8, M["body"])
    CM.prism(b, y0 + L * 0.5, y0 + L * 0.85, w * 0.42, t * 0.8, w * 0.18, t * 0.5, M["body"])
    CM.prism(b, y0 + L * 0.85, y0 + L, w * 0.18, t * 0.5, 0.004, 0.003, M["body"])
    CM.boxc(b, 0.0, y0 + L * 0.45, -t * 0.9, 0.012, L * 0.8, 0.004, M["edge"])


# ---- 状态栏四轴（浅底上要压得住：基色比 STAT_SHAPES 更深一档，抵消棚灯提亮）----
S_HP = (0.52, 0.10, 0.09)
S_HP_L = (0.75, 0.25, 0.22)
S_HP_D = (0.32, 0.05, 0.05)
S_FOOD = (0.55, 0.34, 0.08)
S_FOOD_L = (0.75, 0.52, 0.18)
S_FOOD_D = (0.35, 0.20, 0.04)
S_WATER = (0.13, 0.32, 0.47)
S_WATER_L = (0.30, 0.52, 0.68)
S_WATER_D = (0.07, 0.18, 0.28)
S_WARM = (0.60, 0.34, 0.12)
S_WARM_L = (0.80, 0.52, 0.24)
S_BONE = (0.75, 0.70, 0.60)
S_GLASS = (0.65, 0.68, 0.72)


def _diamond(b, cx, cy, d, t, col):
    """x-y 平面旋转 45° 的方柱（菱形截面）：心形两瓣用它，顶部自然出 V 凹口。"""
    CM.hexa(b, [
        (cx - d, cy, -t), (cx, cy - d, -t), (cx + d, cy, -t), (cx, cy + d, -t),
        (cx - d, cy, t), (cx, cy - d, t), (cx + d, cy, t), (cx, cy + d, t),
    ], col)


def p_heart(b, s, M):
    """心形：两菱瓣（浅 V 凹口）+ 连接体 + 短下尖。四枚里最宽最矮。"""
    _diamond(b, -0.10, 0.13, 0.125, 0.05, S_HP)
    _diamond(b, 0.10, 0.13, 0.125, 0.05, S_HP)
    CM.boxc(b, 0.0, 0.05, 0.0, 0.18, 0.18, 0.10, S_HP)
    CM.prism(b, -0.16, 0.04, 0.015, 0.05, 0.21, 0.05, S_HP)
    CM.boxc(b, -0.13, 0.16, -0.05, 0.05, 0.05, 0.02, S_HP_L)


def p_food(b, s, M):
    """肉槌：竖肉柱 + 短斜粗骨 + 骨节——整体窄高，不与心抢宽。"""
    CM.prism(b, -0.06, 0.20, 0.115, 0.10, 0.095, 0.085, S_FOOD)
    CM.boxc(b, 0.0, 0.22, 0.0, 0.13, 0.05, 0.12, S_FOOD_L)
    CM.beam(b, (0.0, -0.04, 0.0), (0.15, -0.21, 0.0), 0.030, S_BONE)
    CM.boxc(b, 0.17, -0.235, 0.0, 0.075, 0.075, 0.075, S_BONE)
    CM.boxc(b, -0.06, 0.06, -0.085, 0.06, 0.09, 0.02, S_FOOD_D)


def p_water(b, s, M):
    """泪滴：胖圆底 + 收尖锥顶，矮胖一档，与细高的温度计拉开。"""
    CM.ngon_frustum(b, 0.0, 0.0, -0.16, 0.02, 0.105, 0.105, S_WATER, 10)
    CM.ngon_frustum(b, 0.0, 0.0, 0.02, 0.21, 0.105, 0.004, S_WATER, 10)
    CM.boxc(b, -0.038, -0.03, -0.084, 0.026, 0.10, 0.02, S_WATER_L)
    CM.ngon_frustum(b, 0.0, 0.0, -0.16, -0.12, 0.105, 0.105, S_WATER_D, 10)


def p_thermo(b, s, M):
    """温度计：细竖管 + 小底球 + 全高汞柱 + 刻度，四枚里最细最长。"""
    CM.beam(b, (0.0, -0.05, 0.0), (0.0, 0.30, 0.0), 0.028, S_GLASS)
    CM.boxc(b, 0.0, -0.12, 0.0, 0.135, 0.13, 0.13, S_WARM)
    CM.boxc(b, 0.0, 0.09, 0.0, 0.034, 0.26, 0.034, S_WARM)
    CM.boxc(b, 0.0, 0.25, 0.0, 0.034, 0.05, 0.034, S_WARM_L)
    CM.boxc(b, 0.056, 0.17, 0.0, 0.026, 0.012, 0.02, S_GLASS)
    CM.boxc(b, 0.056, 0.08, 0.0, 0.026, 0.012, 0.02, S_GLASS)


PARTS = {
    "handle": p_handle, "lash": p_lash, "socket": p_socket,
    "head_pick": p_head_pick, "head_spear": p_head_spear, "head_shovel": p_head_shovel,
    "heart": p_heart, "food": p_food, "water": p_water, "thermo": p_thermo,
}


def build_spec(b, spec, mat):
    M = MATS[mat]
    for name, params in spec["parts"]:
        PARTS[name](b, params, M)