import io
p = r"D:\游戏\建模\quad-procedural\scripts\build_quad_set.py"
src = io.open(p, encoding="gbk").read().splitlines()
for i in range(0, len(src)):
    if src[i].startswith("def build_shrub") or src[i].startswith("def build_flower") or src[i].startswith("def build_bush") or "bush" in src[i].lower():
        print(f"{i+1:4d}| {src[i]}")
