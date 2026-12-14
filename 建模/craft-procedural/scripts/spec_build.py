# -*- coding: utf-8 -*-
"""spec → 模型 → 同一台图标相机（Blender 内运行，2026-11-26 spike）。

只渲染 256 透明底到 _shots/icon_line/raw/；留白/描边/提亮交给
icon_finish.normalize（普通 Python 步），保持单一后处理出口。

运行：
  blender --background --factory-startup --python spec_build.py
"""
import json
import math
import os
import sys

import bpy

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import craft_models as CM
import parts_lib as PL

Q = CM.Q
HERE = os.path.dirname(os.path.abspath(__file__))
OUT = r"D:\游戏\_shots\icon_line\raw"
os.makedirs(OUT, exist_ok=True)

specs = json.load(open(os.path.join(HERE, "icon_specs.json"), encoding="utf-8"))

n = 0
for sid, spec in specs.items():
    for mat in spec["mats"]:
        CM.reset_scene()
        b = Q.QB()
        PL.build_spec(b, spec, mat)
        ob = Q.build("%s_%s" % (sid, mat), b)
        tilt = spec.get("icon_tilt", 0)
        if tilt:
            ob.rotation_euler = (0.0, math.radians(tilt), 0.0)
        CM.icon_render([ob], os.path.join(OUT, "%s_%s.png" % (sid, mat)),
                       pitch=spec.get("pitch", 18.0))
        if tilt:
            ob.rotation_euler = (0.0, 0.0, 0.0)
        n += 1
        print("[spec_build] %s_%s quads=%d" % (sid, mat, len(b.q)))

print("[spec_build] done renders=%d out=%s" % (n, OUT))