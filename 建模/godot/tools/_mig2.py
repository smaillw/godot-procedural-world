import io,re,shutil,time
p = r"D:\游戏\建模\godot\scripts\world_gen.gd"
bak = p + ".bak-quad2-" + time.strftime("%Y%m%d-%H%M%S")
shutil.copy2(p, bak)
s = io.open(p, encoding="utf-8").read()
i = s.index("const QUAD_ALIAS := {")
j = s.index("\n}", i) + 2
blk = s[i:j]
n_before = blk.count('"w2_')
blk2 = blk.replace('"w2_', '"qt_')
# props/dryrack 用 quad 原生件（现有 qt_dryrack），props/rack 用迁移来的 qt_rack
blk2 = blk2.replace('"props/dryrack": "qt_rack"', '"props/dryrack": "qt_dryrack"')
s2 = s[:i] + blk2 + s[j:]
s2 = s2.replace('const QUAD_DIR := "res://assets/w2"', 'const QUAD_DIR := "res://assets/quad"')
io.open(p,"w",encoding="utf-8",newline="").write(s2)
rep = ["bak=%s"%bak, "w2_ refs in alias -> qt_: %d"%n_before,
       "QUAD_DIR now: " + [l for l in s2.split("\n") if "const QUAD_DIR" in l][0].strip(),
       "dryrack line: " + [l for l in blk2.split("\n") if "/dryrack" in l][0].strip(),
       "rack line: " + [l for l in blk2.split("\n") if '"props/rack"' in l][0].strip(),
       "file bytes %d -> %d"%(len(s.encode()), len(s2.encode()))]
io.open(r"D:\游戏\建模\_work\w2\quad_mig2.txt","w",encoding="utf-8").write("\n".join(rep))
print("\n".join(rep))
