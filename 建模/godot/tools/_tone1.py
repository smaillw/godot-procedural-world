import io,shutil,time
p=r"D:\游戏\建模\godot\scripts\world_gen.gd"
shutil.copy2(p,p+".bak-tone1-"+time.strftime("%Y%m%d-%H%M%S"))
s=io.open(p,encoding="utf-8").read()
anchor = "\t# 坡坎（挡土墙）"
add = (
"\t# —— 明度分层 v1（2026-11-02）——\n"
"\t# 问题：调色板相邻台地只差 0.02~0.04 明度，45° 俯视下完全读不出层，整片塌成一桶纯绿。\n"
"\t# 解法：把明度**量化**成 5 档（跨档硬边、档内平滑）。档位按台地索引分组，\n"
"\t# 不按顶点明度量化——后者会让噪声在台面内打出麻点。\n"
"\tvar tier: int = mini(bi * 5 / BANDS_Z.size(), 4)\n"
"\tvar tier_amp: float = [0.86, 0.94, 1.00, 1.08, 1.17][tier]\n"
"\t# 台面内部再叠一层大尺度色块（4 档量化）。平滑的 ±8% 噪声肉眼看不见（实测），\n"
"\t# 只有量化成 4 档才会被眼睛当成「画出来的色块」。\n"
"\tvar blob: float = _n_big.get_noise_2d(x * 0.55 + 91.0, z * 0.55 - 47.0)\n"
"\tvar blob_lv: int = clampi(int(floorf((blob + 1.0) * 2.0)), 0, 3)\n"
"\tvar blob_amp: float = [0.90, 0.97, 1.03, 1.11][blob_lv]\n"
"\tvar amp: float = tier_amp * blob_amp\n"
"\tcol = Color(clampf(col.r * amp, 0.0, 1.0), clampf(col.g * amp, 0.0, 1.0), clampf(col.b * amp, 0.0, 1.0))\n"
)
n=s.count(anchor)
if n==1:
    s=s.replace(anchor, add+anchor); print("OK insert")
else:
    print("FAIL anchor count=%d"%n)
io.open(p,"w",encoding="utf-8",newline="").write(s)
