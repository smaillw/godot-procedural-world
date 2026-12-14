import io, re, time
p = r"D:\游戏\建模\godot\scripts\world_gen.gd"
s = io.open(p, encoding="utf-8").read()
bak = p + ".bak-tone3-" + time.strftime("%Y%m%d-%H%M%S")
io.open(bak, "w", encoding="utf-8", newline="").write(s)

start = s.index("\t# —— 明度分层 v1（2026-11-02）——")
end = s.index("\t# 坡坎（挡土墙）")
new = """\t# —— 明度分层 v3（2026-11-02）——
\t# v1（按台序号分 5 档）失败：近景 11~15 号台全落同一档。
\t# v2（把明度吸附到 0.055 台阶）失败：调色板色值只有 0.33~0.45，跨不过台阶线。
\t# v3 两件事一起做：① 台地明度直接查**显式 5 档表**（0=远景山脊 … 4=近景梯田），跨档硬跳变；
\t#                  ② 台面内叠 28m 级噪声量化成 4 档大色块（够大才看得见，又不会出麻点）。
\tconst BAND_TONE: Array[float] = [1.22, 1.15, 1.08, 1.02, 0.96]
\tvar tone_i: int = clampi(int(roundf(float(bi) * 4.0 / float(maxi(BANDS_Z.size() - 1, 1)))), 0, 4)
\tvar patch: float = _n_big.get_noise_2d(x * 3.2 + 71.0, z * 3.2 - 33.0)
\tvar patch_lv: int = clampi(int(floorf((patch + 1.0) * 2.0)), 0, 3)
\tconst PATCH_TONE: Array[float] = [0.90, 0.96, 1.03, 1.10]
\tvar amp: float = BAND_TONE[tone_i] * PATCH_TONE[patch_lv]
\tcol = Color(clampf(col.r * amp, 0.0, 1.0), clampf(col.g * amp, 0.0, 1.0), clampf(col.b * amp, 0.0, 1.0))
"""
s = s[:start] + new + s[end:]
io.open(p, "w", encoding="utf-8", newline="").write(s)
print("world_gen ok, bak =", bak.split("\\")[-1])

# 描边节点下线（深度纹理在本引擎读不到，见探测结论）
t2 = r"D:\游戏\建模\godot\scenes\world.tscn"
w = io.open(t2, encoding="utf-8").read()
io.open(t2 + ".bak-outlineoff-" + time.strftime("%Y%m%d-%H%M%S"), "w", encoding="utf-8", newline="").write(w)
w = re.sub(r'\[ext_resource type="Script" path="res://scripts/outline_pass\.gd" id="12"\]\n', "", w)
w = re.sub(r'\n\[node name="OutlinePass" type="MeshInstance3D" parent="\."\]\n(?:[^\[]*)', "\n", w)
w = w.replace("load_steps=18", "load_steps=16").replace("load_steps=17", "load_steps=16")
io.open(t2, "w", encoding="utf-8", newline="").write(w)
print("tscn ok, outline left:", w.count("OutlinePass"), "load_steps:", re.search(r"load_steps=(\d+)", w).group(1))
