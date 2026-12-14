import io
p = r"D:\游戏\建模\quad-procedural\scripts\build_quad_set.py"
src = io.open(p, encoding="gbk").read().splitlines()
for i in range(0, 60):
    print(f"{i+1:4d}| {src[i]}")
print("...")
for i in range(700, 760):
    print(f"{i+1:4d}| {src[i]}")
