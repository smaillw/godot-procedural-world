import io

p = r"D:\游戏\建模\quad-procedural\scripts\build_quad_set.py"
raw = open(p, "rb").read()
print("bytes", len(raw))
print("head40", raw[:40])
for enc in ("utf-8", "utf-8-sig", "gbk", "cp936"):
    try:
        s = raw.decode(enc)
        print(enc, "OK lines", len(s.splitlines()))
    except Exception as e:
        print(enc, "FAIL", type(e).__name__, e)

print("---- color consts ----")
s = raw.decode("utf-8")
for i, ln in enumerate(s.splitlines(), 1):
    t = ln.strip()
    if t.startswith("C_") and "=" in t:
        print(i, t[:110])
    if t.startswith("def arg(") or t.startswith("import ") or t.startswith("from "):
        print(i, t[:110])
