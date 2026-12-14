import io, os, shutil
W2 = r"D:\游戏\建模\godot\assets\w2"
QD = r"D:\游戏\建模\godot\assets\quad"
need = ["tree_giant","stairs","hut_round","pot","terrace_l","terrace_s","fall","rack"]
log = []
for n in need:
    src = os.path.join(W2, "w2_"+n+".glb")
    dst = os.path.join(QD, "qt_"+n+".glb")
    if not os.path.exists(src):
        log.append("MISSING SRC "+src); continue
    if os.path.exists(dst):
        log.append("SKIP exists "+os.path.basename(dst)); continue
    shutil.copy2(src, dst)
    log.append("COPY %s -> %s (%d B)" % (os.path.basename(src), os.path.basename(dst), os.path.getsize(dst)))
open(r"D:\游戏\建模\_work\w2\quad_mig1.txt","w",encoding="utf-8").write("\n".join(log))
print("\n".join(log))
