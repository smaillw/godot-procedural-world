"""检查场景装配后每个资产是否落地：v() 写 (x, -z, y)，故高度是 p[2]。"""
import sys, os, math
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import scene2_w2 as S

rec = []
_orig = S.emit
def emit(name, b, objs, weld=1e-4):
    if b.pos:
        ys = [p[2] for p in b.pos]
        rec.append((name, min(ys), max(ys)))
    return _orig(name, b, objs, weld)
S.emit = emit
S.main()

print('=== FLOAT_REPORT ===')
for (n, lo, hi) in rec:
    if n.startswith('w2_terrain') or n.startswith('w2_river'):
        continue
    flag = '  FLOAT' if lo > 0.45 else ('  SUNK' if lo < -1.2 else '')
    print('%-16s lo=%7.3f hi=%7.3f%s' % (n, lo, hi, flag))