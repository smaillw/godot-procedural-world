import re
P = r"D:\游戏\建模\quad-procedural\scripts\build_quad_set.py"
raw = open(P, "rb").read()
print("bytes", len(raw), "bom_utf8", raw[:3] == b"\xef\xbb\xbf")
enc_ok = None
for enc in ("utf-8", "gbk"):
    try:
        s = raw.decode(enc)
        print(enc, "OK", len(s), "head=", repr(s[:40]))
        if enc_ok is None:
            enc_ok = (enc, s)
    except Exception as e:
        print(enc, "FAIL", e)

enc, s = enc_ok
print("=== using", enc)
print("--- color consts ---")
for m in re.finditer(r"^C_[A-Z_]+\s*=\s.*$", s, re.M):
    print(m.group(0))
print("--- defs ---")
print(re.findall(r"def (\w+)\(", s))
print("--- imports/head ---")
print(s[:900])
print("--- lump region ---")
lines = s.splitlines()
for i in range(160, 236):
    if i < len(lines):
        print(i + 1, lines[i])
