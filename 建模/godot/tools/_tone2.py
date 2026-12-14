import io
p=r"D:\游戏\建模\godot\scripts\world_gen.gd"
s=io.open(p,encoding="utf-8").read()
old = (
"\tvar tier: int = mini(bi * 5 / BANDS_Z.size(), 4)\n"
"\tvar tier_amp: float = [0.86, 0.94, 1.00, 1.08, 1.17][tier]\n"
"\t# 台面内部再叠一层大尺度色块（4 档量化）。平滑的 ±8% 噪声肉眼看不见（实测），\n"
"\t# 只有量化成 4 档才会被眼睛当成「画出来的色块」。\n"
"\tvar blob: float = _n_big.get_noise_2d(x * 0.55 + 91.0, z * 0.55 - 47.0)\n"
"\tvar blob_lv: int = clampi(int(floorf((blob + 1.0) * 2.0)), 0, 3)\n"
"\tvar blob_amp: float = [0.90, 0.97, 1.03, 1.11][blob_lv]\n"
"\tvar amp: float = tier_amp * blob_amp\n"
)
new = (
"\t# 做法一（按台序号分组）实测失败：近景 11~15 号台全落在同一档，画面照旧一桶绿。\n"
"\t# 改成**把调色板明度吸附到 0.055 为间隔的台阶**——同一台地内恒定（不会出麻点），\n"
"\t# 相邻台地只要原始明度跨过台阶线就会跳到下一档，层与层之间才出现硬边色阶。\n"
"\tvar lum: float = col.get_luminance()\n"
"\tconst LUM_STEP := 0.055\n"
"\tvar snapped: float = maxf(roundf(lum / LUM_STEP) * LUM_STEP, LUM_STEP)\n"
"\tvar band_amp: float = snapped / maxf(lum, 0.001)\n"
"\t# 台面内部 4 档色块：必须用 12m 级噪声。_n_big 频率 0.011（≈90m 波长），\n"
"\t# 整屏只会落在同一档，量化了也看不出来。_n_detail 0.05 × 1.6 ≈ 12m。\n"
"\tvar blob: float = _n_detail.get_noise_2d(x * 1.6 + 91.0, z * 1.6 - 47.0)\n"
"\tvar blob_lv: int = clampi(int(floorf((blob + 1.0) * 2.0)), 0, 3)\n"
"\tvar blob_amp: float = [0.93, 0.98, 1.03, 1.09][blob_lv]\n"
"\tvar amp: float = band_amp * blob_amp\n"
)
n=s.count(old)
if n==1:
    s=s.replace(old,new); print("OK swap")
else:
    print("FAIL count=%d"%n)
io.open(p,"w",encoding="utf-8",newline="").write(s)
