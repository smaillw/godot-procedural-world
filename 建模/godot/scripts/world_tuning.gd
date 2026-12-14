extends RefCounted
## world_gen 的调参 setter / CLI 环境覆盖实现（2026-12-14 从 world_gen.gd 外迁）。
## 字段**不在这里**：autoload（loading_overlay / game_flow / frame_governor / save_system）
## 按字符串成员名读取 world_gen 的 generation_done / seed_value / CHUNK 等字段，所以字段
## 必须留在 world_gen.gd；这里只持有宿主引用 w，通过 w.<字段> / w.<方法> 访问。
## 公开签名、参数默认值、CLI 覆盖顺序与报错行为都与迁移前逐字一致。
## w 故意不标注类型：宿主字段是 world_gen 的私有实现细节，Variant 动态访问可避免
## GDScript 对 Node3D 基类的静态成员检查误报。

var w = null


func _apply_env_overrides() -> void:
	var b := OS.get_environment("WORLD_BATCH")
	if b == "off":
		w._b_enabled = false
	elif b != "":
		# 显式给了类别白名启用批量通道（默认关闭时靠这里开启做对照
		w._b_enabled = true
		w._b_only.clear()
		for k in b.split(",", false):
			w._b_only.append(k.strip_edges())
	if OS.get_environment("WORLD_MM_CHUNK") != "":
		w.mm_chunk = float(OS.get_environment("WORLD_MM_CHUNK"))
	if OS.get_environment("WORLD_MM_MIN") != "":
		w.mm_min = int(OS.get_environment("WORLD_MM_MIN"))
	if OS.get_environment("WORLD_DETAIL_RADIUS") != "":
		w._detail_r = clampi(int(OS.get_environment("WORLD_DETAIL_RADIUS")), 0, w.CHUNK_RADIUS)
	if OS.get_environment("WORLD_NO_WIND") == "1":
		w._wind_mul = 0.0
	if OS.get_environment("WORLD_MM_MI_GI") == "1":
		w._b_mi_gi = true
	if OS.get_environment("WORLD_MM_NONAME") == "1":
		w._b_no_mmi_name = true
	if OS.get_environment("WORLD_NO_VCOLFIX") == "1":
		w._b_no_vcolfix = true
	if OS.get_environment("WORLD_NO_DETAIL_TEX") == "1" \
			or "--no-detail-tex" in OS.get_cmdline_user_args():
		w._no_detail_tex = true
	w._no_patches = "--no-patches" in OS.get_cmdline_user_args()
	w._no_ground_noise = "--no-ground-noise" in OS.get_cmdline_user_args()
	for _a in OS.get_cmdline_user_args():
		if _a.begins_with("--ground-detail="):
			w._ground_detail_mode = clampi(_a.trim_prefix("--ground-detail=").to_int(), 0, 2)
		elif _a.begins_with("--contact-shadow="):
			w._contact_shadow = _a.trim_prefix("--contact-shadow=").to_int() != 0
		elif _a.begins_with("--contact-strength="):
			w._contact_shadow_strength = clampf(
					_a.trim_prefix("--contact-strength=").to_float(), 0.0, 2.5)
		elif _a.begins_with("--snow-soft="):
			w._snow_soft_r = clampf(_a.trim_prefix("--snow-soft=").to_float(), 0.0, 12.0)
		elif _a.begins_with("--ground-layers="):
			w._ground_layers = _a.trim_prefix("--ground-layers=").to_int() != 0
			w._aux_on = w._ground_layers
		elif _a.begins_with("--ground-layer-bits="):
			w._ground_layer_bits = clampi(
					_a.trim_prefix("--ground-layer-bits=").to_int(), 0, 31)
		elif _a.begins_with("--ground-gain="):
			w._ground_gain = clampf(_a.trim_prefix("--ground-gain=").to_float(), 0.2, 2.5)
		elif _a.begins_with("--ground-quant="):
			w._ground_quant = 0 if _a.trim_prefix("--ground-quant=").to_int() <= 0 \
					else clampi(_a.trim_prefix("--ground-quant=").to_int(), 2, 16)
		elif _a.begins_with("--quant-range="):
			var qr := _a.trim_prefix("--quant-range=").split(",")
			if qr.size() == 2:
				w._quant_lo = clampf(qr[0].to_float(), 0.0, 0.98)
				w._quant_hi = clampf(qr[1].to_float(), w._quant_lo + 0.01, 1.0)
		elif _a.begins_with("--bnd-warp="):
			w._bnd_warp = _a.trim_prefix("--bnd-warp=").to_int() != 0
		elif _a.begins_with("--pal-warmc="):
			w._pal_warmc = _a.trim_prefix("--pal-warmc=").to_int() != 0
		elif _a.begins_with("--ground-style="):
			w._ground_style = clampi(_a.trim_prefix("--ground-style=").to_int(), 0, 1)
		elif _a.begins_with("--gstyle-bands="):
			w._ground_style_bands = clampf(
					_a.trim_prefix("--gstyle-bands=").to_float(), 2.0, 8.0)
		elif _a.begins_with("--gstyle-far="):
			w._ground_style_far = clampi(
					_a.trim_prefix("--gstyle-far=").to_int(), 0, 1)
		elif _a.begins_with("--gstyle-seam="):
			w._ground_style_seam = clampf(
					_a.trim_prefix("--gstyle-seam=").to_float(), 0.0, 1.0)
		elif _a.begins_with("--gstyle-seam-w="):
			w._ground_style_seam_w = clampf(
					_a.trim_prefix("--gstyle-seam-w=").to_float(), 0.4, 4.0)
		elif _a.begins_with("--shore="):
			w._shore_band = _a.trim_prefix("--shore=").to_int()
		elif _a.begins_with("--char-pal="):
			w._char_pal = clampi(_a.trim_prefix("--char-pal=").to_int(), 0, 1)
		elif _a.begins_with("--char-outline="):
			w._char_outline = clampi(_a.trim_prefix("--char-outline=").to_int(), 0, 1)
		elif _a.begins_with("--canopy-lum="):
			w._canopy_lum = clampf(_a.trim_prefix("--canopy-lum=").to_float(), 0.5, 1.5)
		elif _a.begins_with("--gstyle-step="):
			w._ground_style_step = clampf(
					_a.trim_prefix("--gstyle-step=").to_float(), 0.005, 0.20)
		elif _a.begins_with("--gstyle-l0="):
			w._ground_style_l0 = clampf(
					_a.trim_prefix("--gstyle-l0=").to_float(), 0.0, 0.90)
		elif _a.begins_with("--gstyle-wob="):
			w._ground_style_wob = clampf(
					_a.trim_prefix("--gstyle-wob=").to_float(), 0.0, 2.0)
		elif _a.begins_with("--gstyle-mix="):
			w._ground_style_mix = clampf(
					_a.trim_prefix("--gstyle-mix=").to_float(), 0.0, 1.0)
		elif _a.begins_with("--gstyle-tex="):
			w._ground_style_tex = clampf(
					_a.trim_prefix("--gstyle-tex=").to_float(), 0.0, 2.0)
		elif _a.begins_with("--gstyle-pal="):
			w._ground_style_pal = clampi(
					_a.trim_prefix("--gstyle-pal=").to_int(), 0, 2)
		elif _a.begins_with("--gstyle-deco="):
			w._ground_style_deco = clampf(
					_a.trim_prefix("--gstyle-deco=").to_float(), 0.0, 2.0)
		elif _a.begins_with("--dbg-tex-fade="):
			w._dbg_tex_fade = clampi(
					_a.trim_prefix("--dbg-tex-fade=").to_int(), 0, 15)
		elif _a.begins_with("--ground-legacy="):
			w._ground_legacy = 1 if _a.trim_prefix("--ground-legacy=").to_int() != 0 else 0
		elif _a.begins_with("--flat-ground-style="):
			w._flat_ground_style = 1 if _a.trim_prefix("--flat-ground-style=").to_int() != 0 else 0
		elif _a.begins_with("--ground-flatcolor="):
			w.set_ground_flatcolor(_a.trim_prefix("--ground-flatcolor=").to_int())
		elif _a.begins_with("--patch="):
			w._patch_on = 1 if _a.trim_prefix("--patch=").to_int() != 0 else 0
			w._apply_ground_zone()
		elif _a.begins_with("--blockjit="):
			w._block_jit_on = 1 if _a.trim_prefix("--blockjit=").to_int() != 0 else 0
			w._apply_ground_zone()
		elif _a.begins_with("--ground-noise="):
			w._ground_noise = 1 if _a.trim_prefix("--ground-noise=").to_int() != 0 else 0
			w._apply_ground_zone()
		elif _a.begins_with("--gn-mid-lam="):
			w._gn_mid_lam = clampf(_a.trim_prefix("--gn-mid-lam=").to_float(), 0.0, 400.0)
			w._apply_ground_zone()
		elif _a.begins_with("--gn-mid-w="):
			w._gn_mid_w = clampf(_a.trim_prefix("--gn-mid-w=").to_float(), 0.0, 8.0)
			w._apply_ground_zone()
		elif _a.begins_with("--gn-mid-mode="):
			w._gn_mid_mode = 1 if _a.trim_prefix("--gn-mid-mode=") == "raw" else 0
			w._apply_ground_zone()
		elif _a.begins_with("--ground-curv="):
			w._ground_curv = 1 if _a.trim_prefix("--ground-curv=").to_int() != 0 else 0
			w._apply_ground_zone()
		elif _a.begins_with("--ground-elev="):
			w._ground_elev = 1 if _a.trim_prefix("--ground-elev=").to_int() != 0 else 0
			w._apply_ground_zone()
		elif _a.begins_with("--curv-dump="):
			w._flat_keep_centers = _a.trim_prefix("--curv-dump=").to_int() != 0
		elif _a.begins_with("--flat-core="):
			w._fc_mode = 0 if _a.trim_prefix("--flat-core=") == "v7" else 1
			w._fc_setup()
		elif _a.begins_with("--fc-ratio="):
			w._fc_ratio1 = clampf(_a.trim_prefix("--fc-ratio=").to_float(), 0.05, 0.95)
			w._fc_setup()
		elif _a.begins_with("--fc-deep="):
			w._fc_ratio2 = clampf(_a.trim_prefix("--fc-deep=").to_float(), 0.05, 1.0)
			w._fc_setup()
		elif _a.begins_with("--fc-n="):
			w._fc_n = clampi(_a.trim_prefix("--fc-n=").to_int(), 2, 4)
			w._fc_setup()
		elif _a.begins_with("--fc-amp="):
			w._fc_amp = clampf(_a.trim_prefix("--fc-amp=").to_float(), 0.0, 0.3)
			w._fc_setup()
		elif _a.begins_with("--fc-k="):
			w._fc_k = clampi(_a.trim_prefix("--fc-k=").to_int(), 2, 3)
			w._fc_setup()
		elif _a.begins_with("--fc-guard="):
			w._fc_guard = 1 if _a.trim_prefix("--fc-guard=").to_int() != 0 else 0
		elif _a.begins_with("--fc-jit="):
			w._fc_jit = clampi(_a.trim_prefix("--fc-jit=").to_int(), 0, 2)
		elif _a.begins_with("--fc-jit-cell="):
			w._fc_jit_cell = maxf(1.0, _a.trim_prefix("--fc-jit-cell=").to_float())
		elif _a.begins_with("--fc-jit-clamp="):
			w._fc_jit_clamp = 1 if _a.trim_prefix("--fc-jit-clamp=").to_int() != 0 else 0
		elif _a.begins_with("--fc-jit-mode="):
			# 0=不抖 1=逐块（默认）2=平滑格 3=格间限步
			var _jm := clampi(_a.trim_prefix("--fc-jit-mode=").to_int(), 0, 3)
			w._fc_jit = 0 if _jm == 0 else (1 if _jm == 1 else 2)
			w._fc_jit_smooth = 1 if _jm == 2 else 0
			w._fc_jit_step = 1 if _jm == 3 else 0
		elif _a.begins_with("--flat-serial="):
			w._flat_serial = _a.trim_prefix("--flat-serial=").to_int() != 0
		elif _a.begins_with("--mfar="):
			w._ground_mfar = clampf(_a.trim_prefix("--mfar=").to_float(), 0.0, 1.0)
		elif _a.begins_with("--mfar-mode="):
			var mm := int(_a.trim_prefix("--mfar-mode="))
			w._ground_mfar_mode = 3.0 if mm == 3 else 1.0
		elif _a.begins_with("--flat="):
			w._ground_flat = _a.trim_prefix("--flat=").to_int() != 0
		elif _a.begins_with("--ground-zone="):
			w._ground_zone = 1 if _a.trim_prefix("--ground-zone=").to_int() != 0 else 0
		elif _a.begins_with("--zone-ink="):
			w._zone_ink = 1 if _a.trim_prefix("--zone-ink=").to_int() != 0 else 0
		elif _a.begins_with("--zone-cell="):
			w._zone_cell = clampf(_a.trim_prefix("--zone-cell=").to_float(), 1.5, 24.0)
		elif _a.begins_with("--zone-warp="):
			w._zone_warp = clampf(_a.trim_prefix("--zone-warp=").to_float(), 0.0, 1.5)
		elif _a.begins_with("--grass-thin="):
			w._grass_thin = _a.trim_prefix("--grass-thin=").to_int() != 0
		elif _a.begins_with("--grass-thin-mul="):
			w._grass_thin_mul = clampf(_a.trim_prefix("--grass-thin-mul=").to_float(), 0.0, 1.5)
		elif _a.begins_with("--grass-tuft-mul="):
			w._grass_tuft_mul = clampf(_a.trim_prefix("--grass-tuft-mul=").to_float(), 0.0, 2.0)
		elif _a.begins_with("--grass-uniform="):
			w._grass_uniform = _a.trim_prefix("--grass-uniform=").to_int() != 0
		elif _a.begins_with("--grass-cnt="):
			w._grass_cnt = clampi(_a.trim_prefix("--grass-cnt=").to_int(), 1, 40)
		elif _a.begins_with("--grass-sparse="):
			w._grass_sparse = clampf(_a.trim_prefix("--grass-sparse=").to_float(), 0.0, 1.0)
		elif _a.begins_with("--grass-spread="):
			w._grass_spread = clampf(_a.trim_prefix("--grass-spread=").to_float(), 0.05, 2.5)
		elif _a.begins_with("--grass-sc="):
			var _scs := _a.trim_prefix("--grass-sc=").split(",")
			if _scs.size() >= 2:
				w._grass_sc_lo = clampf(_scs[0].to_float(), 0.05, 4.0)
				w._grass_sc_hi = clampf(_scs[1].to_float(), 0.05, 4.0)
		elif _a.begins_with("--grass-look="):
			w._grass_look = _a.trim_prefix("--grass-look=").to_int() != 0
		elif _a.begins_with("--grass-lum="):
			w._grass_look_lum = clampf(_a.trim_prefix("--grass-lum=").to_float(), 0.05, 1.30)
		elif _a.begins_with("--grass-sat="):
			w._grass_look_sat = clampf(_a.trim_prefix("--grass-sat=").to_float(), 0.0, 0.60)
		elif _a.begins_with("--ground-lum="):
			w._ground_lum = clampf(_a.trim_prefix("--ground-lum=").to_float(), 0.50, 3.00)
		elif _a.begins_with("--ground-sat="):
			w._ground_sat = clampf(_a.trim_prefix("--ground-sat=").to_float(), 0.30, 1.20)
		elif _a.begins_with("--palette-snap="):
			w._palette_snap = clampf(_a.trim_prefix("--palette-snap=").to_float(), 0.0, 1.0)
		elif _a.begins_with("--pattern="):
			w._pattern_on = 1 if _a.trim_prefix("--pattern=").to_int() != 0 else 0
		elif _a.begins_with("--cover-tex="):
			w._cover_tex = _a.trim_prefix("--cover-tex=").to_int() != 0
		elif _a.begins_with("--grass-low="):
			w._grass_low_frac = clampf(_a.trim_prefix("--grass-low=").to_float(), 0.0, 1.0)
		elif _a.begins_with("--lawn="):
			w._lawn_on = _a.trim_prefix("--lawn=").to_int() != 0
		elif _a.begins_with("--grass-cards="):
			w._grass_cards = _a.trim_prefix("--grass-cards=").to_int() != 0
			w._grass_sdf = false
			w._grass_carpet = false  # 兼容旧参数：只开 16 株/格贴图卡，P1.5
		elif _a.begins_with("--grass-mode="):
			var gm := _a.trim_prefix("--grass-mode=")
			if gm == "p1_6":
				# P1.7：贴合地形的草地层 + 贴图立叶卡（8 株/格）。
				w._grass_sdf = false
				w._sdf_tex = false
				w._grass_cards = true
				w._grass_carpet = true
			elif gm == "p1":
				w._grass_sdf = true
				w._sdf_tex = false
				w._grass_cards = false
				w._grass_carpet = false
			elif gm == "p1_5":
				w._grass_sdf = false
				w._sdf_tex = false
				w._grass_cards = true
				w._grass_carpet = false
			elif gm == "off":
				w._grass_sdf = false
				w._grass_cards = false
				w._grass_carpet = false
		elif _a.begins_with("--clean-ground="):
			w._clean_ground = _a.trim_prefix("--clean-ground=").to_int() != 0
		elif _a.begins_with("--grass-pal="):
			w._grass_pal = _a.trim_prefix("--grass-pal=").to_int() != 0
		elif _a.begins_with("--grass-color="):
			w._grass_color = _a.trim_prefix("--grass-color=").to_int() != 0
		elif _a.begins_with("--grass-root-ink="):
			w._grass_root_ink = clampf(_a.trim_prefix("--grass-root-ink=").to_float(), 0.0, 1.0)
		elif _a.begins_with("--grass-tuft-v2="):
			w._grass_tuft_v2 = _a.trim_prefix("--grass-tuft-v2=").to_int() != 0
		elif _a.begins_with("--birch-lowpoly="):
			w._birch_lowpoly = _a.trim_prefix("--birch-lowpoly=").to_int() != 0
		elif _a.begins_with("--birch-prune="):
			w._birch_prune = _a.trim_prefix("--birch-prune=").to_int() != 0
		elif _a.begins_with("--birch-unify="):
			w._birch_unify = _a.trim_prefix("--birch-unify=").to_int() != 0
		elif _a.begins_with("--grass-ink="):
			if _a.trim_prefix("--grass-ink=").to_int() == 0:
				w._grass_ink_px = 0.0
		elif _a.begins_with("--grass-ink-px="):
			w._grass_ink_px = clampf(_a.trim_prefix("--grass-ink-px=").to_float(), 0.0, 6.0)
		elif _a.begins_with("--grass-ink-str="):
			w._grass_ink_str = clampf(_a.trim_prefix("--grass-ink-str=").to_float(), 0.0, 1.0)
		elif _a.begins_with("--grass-ink-cap="):
			w._grass_ink_cap = clampf(_a.trim_prefix("--grass-ink-cap=").to_float(), 0.0, 0.5)
		elif _a.begins_with("--grass-root-h="):
			w._grass_root_h = clampf(_a.trim_prefix("--grass-root-h=").to_float(), 0.02, 1.60)
		elif _a.begins_with("--grass-root-hard="):
			w._grass_root_hard = clampf(_a.trim_prefix("--grass-root-hard=").to_float(), 0.0, 1.0)
		elif _a.begins_with("--grass-root-mul="):
			w._grass_root_mul = clampf(_a.trim_prefix("--grass-root-mul=").to_float(), 0.0, 1.0)
		elif _a.begins_with("--grass-shadow="):
			w._grass_shadow = _a.trim_prefix("--grass-shadow=").to_int() != 0
		elif _a.begins_with("--grass-shadow-grow="):
			w._grass_shadow_grow = clampf(_a.trim_prefix("--grass-shadow-grow=").to_float(), 0.5, 2.5)
		elif _a.begins_with("--grass-shadow-opacity="):
			w._grass_shadow_opacity = clampf(_a.trim_prefix("--grass-shadow-opacity=").to_float(), 0.0, 1.0)
		elif _a.begins_with("--grass-shadow-core="):
			w._grass_shadow_core = clampf(_a.trim_prefix("--grass-shadow-core=").to_float(), 0.0, 1.0)
		elif _a.begins_with("--grass-seam="):
			w._grass_seam = _a.trim_prefix("--grass-seam=").to_int() != 0
		elif _a.begins_with("--grass-seam-px="):
			w._grass_seam_px = clampf(_a.trim_prefix("--grass-seam-px=").to_float(), 0.5, 5.0)
		elif _a.begins_with("--grass-seam-grow="):
			w._grass_seam_grow = clampf(_a.trim_prefix("--grass-seam-grow=").to_float(), 0.2, 1.5)
		elif _a.begins_with("--grass-seam-r="):
			w._grass_seam_r = clampf(_a.trim_prefix("--grass-seam-r=").to_float(), 0.03, 0.60)
		elif _a.begins_with("--grass-seam-arc="):
			w._grass_seam_arc = clampf(_a.trim_prefix("--grass-seam-arc=").to_float(), 0.0, 0.95)
		elif _a.begins_with("--seam-grass="):
			w._seam_grass = clampi(_a.trim_prefix("--seam-grass=").to_int(), 0, 2)
		elif _a.begins_with("--seam-step="):
			w._seam_step = clampf(_a.trim_prefix("--seam-step=").to_float(), 0.10, 2.0)
		elif _a.begins_with("--seam-dark="):
			w._seam_dark = clampf(_a.trim_prefix("--seam-dark=").to_float(), 0.10, 1.0)
		elif _a.begins_with("--seam-scale="):
			w._seam_scale = clampf(_a.trim_prefix("--seam-scale=").to_float(), 0.3, 2.5)
		elif _a.begins_with("--seam-pink="):
			w._seam_dbg_pink = _a.trim_prefix("--seam-pink=").to_int() != 0
	for _a in OS.get_cmdline_user_args():
		if _a.begins_with("--dbg-mfor="):
			w._dbg_mfor_mul = clampf(_a.trim_prefix("--dbg-mfor=").to_float(), 0.0, 2.0)
		elif _a.begins_with("--dbg-fk="):
			w._dbg_fk_mul = clampf(_a.trim_prefix("--dbg-fk=").to_float(), 0.0, 2.0)
		elif _a.begins_with("--dbg-altk="):
			w._dbg_altk_tint = clampf(_a.trim_prefix("--dbg-altk=").to_float(), 0.0, 1.0)
		elif _a.begins_with("--dbg-wet="):
			w._dbg_wet_tint = clampf(_a.trim_prefix("--dbg-wet=").to_float(), 0.0, 1.0)
		elif _a.begins_with("--dbg-s1="):
			w._dbg_s1_mul = clampf(_a.trim_prefix("--dbg-s1=").to_float(), 0.0, 2.0)
		elif _a.begins_with("--dbg-rock="):
			w._dbg_rock_mul = clampf(_a.trim_prefix("--dbg-rock=").to_float(), 0.0, 2.0)
		elif _a.begins_with("--grass-cover="):
			w._grass_cover_mul = clampf(_a.trim_prefix("--grass-cover=").to_float(), 0.0, 1.0)
		elif _a.begins_with("--dbg-smax="):
			w._dbg_smax = clampf(_a.trim_prefix("--dbg-smax=").to_float(), 0.0, 0.2)
		elif _a.begins_with("--mottle="):
			w._dbg_mottle = clampi(_a.trim_prefix("--mottle=").to_int(), 0, 3)
		elif _a.begins_with("--dbg-mfor-band="):
			var _b := _a.trim_prefix("--dbg-mfor-band=").split(",")
			if _b.size() >= 2:
				w._mfor_lo = _b[0].to_float()
				w._mfor_hi = _b[1].to_float()
		elif _a.begins_with("--dbg-mfor-spine="):
			w._mfor_spine_w = clampf(_a.trim_prefix("--dbg-mfor-spine=").to_float(), 0.0, 1.0)
	if OS.get_environment("WORLD_SYNC_GEN") == "1":
		w._gen_async = false
	if OS.get_environment("WORLD_BUDGET_US") != "":
		w._budget_us = maxi(200, int(OS.get_environment("WORLD_BUDGET_US")))
	if OS.get_environment("WORLD_SPIKE_MS") != "":
		w._spike_ms = maxi(0, int(OS.get_environment("WORLD_SPIKE_MS")))
	# 2026-11-17 生产默认转平色：CLI 全部解析完后按 _zone_flat_color 落一次终态。
	# --ground-flatcolor=0 时走 on=0 回退分支（只恢复 _zone_pal_n=10）。
	w.set_ground_flatcolor(w._zone_flat_color)


func set_ground_detail_mode(m: int) -> void:
	w._ground_detail_mode = clampi(m, 0, 2)
	w._apply_ground_detail()


func set_ground_normal(on: bool) -> void:
	pass


func set_ground_paint(tier: int) -> void:
	w._ground_paint = 0 if tier <= 0 else 6
	w._apply_ground_paint()
	w._apply_ground_detail()


func set_ground_quant(n: int) -> void:
	w._ground_quant = 0 if n <= 0 else clampi(n, 2, 16)
	w._apply_ground_quant()


func set_ground_quant_range(lo: float, hi: float) -> void:
	w._quant_lo = clampf(lo, 0.0, 0.98)
	w._quant_hi = clampf(hi, w._quant_lo + 0.01, 1.0)
	w._apply_ground_quant()


func set_albedo_debug(on: bool) -> void:
	w._albedo_debug = on
	w._apply_ground_quant()


func set_dbg_tex_fade(n: int) -> void:
	w._dbg_tex_fade = clampi(n, 0, 15)
	if w._ground_mat != null:
		w._ground_mat.set_shader_parameter("dbg_tex_fade", float(w._dbg_tex_fade))


func set_ground_style(v: int) -> void:
	w._ground_style = clampi(v, 0, 1)
	w._apply_ground_zone()


func set_ground_style_bands(v: float) -> void:
	w._ground_style_bands = clampf(v, 2.0, 8.0)
	w._apply_ground_zone()


func set_ground_style_step(v: float) -> void:
	w._ground_style_step = clampf(v, 0.005, 0.20)
	w._apply_ground_zone()


func set_ground_style_l0(v: float) -> void:
	w._ground_style_l0 = clampf(v, 0.0, 0.90)
	w._apply_ground_zone()


func set_ground_style_wob(v: float) -> void:
	w._ground_style_wob = clampf(v, 0.0, 2.0)
	w._apply_ground_zone()


func set_ground_style_mix(v: float) -> void:
	w._ground_style_mix = clampf(v, 0.0, 1.0)
	w._apply_ground_zone()


func set_ground_style_tex(v: float) -> void:
	w._ground_style_tex = clampf(v, 0.0, 2.0)
	w._apply_ground_zone()


func set_ground_legacy(v: int) -> void:
	w._ground_legacy = 1 if v != 0 else 0
	w._apply_ground_zone()


func set_ground_style_pal(v: int) -> void:
	w._ground_style_pal = clampi(v, 0, 2)
	w._apply_ground_zone()


func set_ground_style_deco(v: float) -> void:
	w._ground_style_deco = clampf(v, 0.0, 2.0)
	w._apply_ground_zone()


func set_ground_style_far(v: int) -> void:
	w._ground_style_far = clampi(v, 0, 1)
	w._apply_ground_zone()


func set_char_pal(v: int) -> void:
	w._char_pal = clampi(v, 0, 1)


func set_ground_mfar(v: float) -> void:
	w._ground_mfar = clampf(v, 0.0, 1.0)
	w._ground_mat.set_shader_parameter("mfar_mul", w._ground_mfar)


func set_char_outline(on: bool) -> void:
	w._char_outline = 1 if on else 0
	if w._player_outline != null and is_instance_valid(w._player_outline) \
			and w._player_outline.has_method("set_enabled"):
		w._player_outline.call("set_enabled", on)
	# 新素体（cartoon_survivor）自带反壳，没有外部 CharOutline，
	# 开关直接转给 PlayerModel；否则 --char-outline 之后运行时切换会是空操作。
	var pm := w.get_node_or_null("Player/PlayerModel")
	if pm != null and pm.has_method("set_outline_enabled"):
		pm.call("set_outline_enabled", on)


func set_ground_zone(on: bool) -> void:
	w._ground_zone = 1 if on else 0
	w._apply_ground_zone()


func set_ground_zone_ink(on: bool) -> void:
	w._zone_ink = 1 if on else 0
	w._apply_ground_zone()


func set_ground_zone_cell(m: float) -> void:
	w._zone_cell = clampf(m, 1.5, 24.0)
	w._apply_ground_zone()


func set_ground_zone_id_debug(level: int) -> void:
	w._zone_id_debug = clampi(level, 0, 6)
	w._apply_ground_zone()


func set_ground_halftone(on: bool) -> void:
	pass


func set_ground_zone_rect(on: bool) -> void:
	w._zone_rect_on = 1 if on else 0
	w._apply_ground_zone()


func set_ground_zone_rect_params(cell_m: float, split2: float) -> void:
	w._zone_rect_cell = clampf(cell_m, 2.0, 24.0)
	w._zone_rect_split2 = clampf(split2, 0.0, 1.0)
	w._apply_ground_zone()


func set_ground_zone_rect_warp(warp_m: float) -> void:
	w._zone_rect_warp = clampf(warp_m, 0.0, 0.60)
	w._apply_ground_zone()


func set_ground_zone_rect_step(step_m: float, px: float = 2.0) -> void:
	w._zone_rect_step = clampf(step_m, 0.0, 0.50)
	w._zone_rect_step_px = clampf(px, 0.5, 12.0)
	w._apply_ground_zone()


func set_ground_zone_rect_rot(deg: float) -> void:
	w._zone_rect_rot = clampf(deg, -45.0, 45.0) * PI / 180.0
	w._apply_ground_zone()


func set_ground_flatcolor(on: int) -> void:
	w._zone_flat_color = 1 if on != 0 else 0
	if w._zone_flat_color == 0:
		w._zone_pal_n = 10         # 回 T-007 生产色数（平色用的是 13/39 槽，不能留在 13）
		w._apply_ground_zone()
		return
	w._ground_style = 0            # gstyle=1 会把 zone_rect_on 强制置 0，平色必须走 gstyle=0
	w._ground_zone = 0             # Voronoi 关
	w._zone_rect_on = 1
	w._zone_rect_cell = 6.0
	w._zone_rect_split2 = 1.00      # v5.1：每个一级半区必切第二刀（取消未切长条）
	w._zone_rect_warp = 0.0
	w._zone_rect_step = 0.0        # 唯一会把 fp 带回生产路径的项，必须关
	w._zone_rect_step_px = 2.0
	w._zone_rect_rot = deg_to_rad(14.0)
	w._zone_rect_avoid = 0
	w._zone_size = 0.0
	w._zone_elong = 1.0
	w._zone_pnorm = 0.0
	w._zone_jit = 0.0              # 站点 = 大块中心（§2.2），不沿用 Voronoi 抖动站点
	w._zone_cell = 6.0
	w._zone_sem = 1                # 族判定要用语义场
	w._zone_pal_n = 13             # §2.1：13 个阶梯色（族身份走 H/S，槽位 = 族×13 + k）
	w._zone_pal_kind = 0
	w._zone_soil = 0               # f=3 不参与：裸土/旱共用 f=2 段
	w._zone_rad = 0.0              # 块内纯色
	w._zone_ink = 0
	w._zone_bleed = 0
	w._zone_slab = 0
	# 新手排平涂色图：色块不来自块 id，块界倒角/羽化一律关掉，避免 6 m 网格在
	# 法线或亮度上留下痕迹。旧块色平涂（--flat-ground-style=0）保留 20 cm 倒角。
	if w._flat_ground_style != 0:
		w._zone_bevel_w = 0.0
		w._zone_bevel_deg = 0.0
		w._zone_bevel_amt = 0.0
	else:
		w._zone_bevel_w = 0.20        # 成熟版：块界留一圈 20 cm 倒角，让硬边吃到侧光而不是像素台阶
		w._zone_bevel_deg = 32.0
		w._zone_bevel_amt = 1.0
	w._ground_style_seam = 0.0
	w._ground_paint = 0            # 只记录档位；paint 层已从 shader 摘除
	w._ground_detail_mode = 1      # 平涂也需要一层极细颗粒，否则像塑料板
	w._dbg_zone_flat = 0.0         # 否则色板会被 lerp 到均值（9 色全灰）
	# T-008 v5：清空烘焙表（区块装载时会逐块烘进来）
	w._flat_tbl_chunk.clear()
	w._tbl_reset()
	w._flat_tbl_dirty = false
	w._flat_tbl_upload_queued = false
	w._flat_anchor_ready = false
	w._apply_ground_zone()
	w._apply_ground_paint()
	w._apply_ground_detail()


func set_ground_zone_bevel(w_m: float, deg: float, amt: float = 1.0) -> void:
	w._zone_bevel_w = clampf(w_m, 0.0, 0.25)
	w._zone_bevel_deg = clampf(deg, 0.0, 60.0)
	w._zone_bevel_amt = clampf(amt, 0.0, 1.0)
	w._apply_ground_zone()


func set_ground_brush(mul: float, tile: float = 1.35, amt: float = 0.45) -> void:
	pass


func set_ground_brush_fade(a: float, b: float) -> void:
	pass


func set_ground_zone_bleed(mode: int, w_m: float = 0.5, dbg: int = 0,
		var_m: float = 0.40, amt: float = 0.85) -> void:
	w._zone_bleed = clampi(mode, 0, 2)
	w._zone_bleed_w = clampf(w_m, 0.1, 2.0)
	w._zone_bleed_dbg = clampi(dbg, 0, 3)
	w._zone_bleed_var = clampf(var_m, 0.0, 0.9)
	w._zone_bleed_amt = clampf(amt, 0.0, 1.0)
	w._apply_ground_zone()


func set_ground_zone_slab(on: int, w_m: float = 0.5, deg: float = 10.0, dbg: int = 0) -> void:
	w._zone_slab = clampi(on, 0, 1)
	w._zone_slab_w = clampf(w_m, 0.1, 2.0)
	w._zone_slab_deg = clampf(deg, 0.0, 60.0)
	w._zone_slab_dbg = clampi(dbg, 0, 1)
	w._apply_ground_zone()


func set_ground_zone_size(v: float) -> void:
	w._zone_size = clampf(v, 0.0, 1.0)
	w._apply_ground_zone()


func set_ground_zone_jitter(v: float) -> void:
	# K 项修正：原来下限锁 0.5，导致 jit=0.18 与 0.40 都落成 0.5（出图逐像素相同）。
	# 抖动是「块形是否轴对齐」的主控参数，必须能调到 0（= 站点落在格心，块是正方格）。
	# 上限 2.0 不变：>1.01 时搜索窗自动扩到 5×5（见 shader 的 zR）。
	w._zone_jit = clampf(v, 0.0, 2.0)
	w._apply_ground_zone()


func set_ground_zone_elong(v: float) -> void:
	w._zone_elong = clampf(v, 1.0, 4.0)
	w._apply_ground_zone()


func set_ground_zone_semantic(on: bool) -> void:
	w._zone_sem = 1 if on else 0
	w._apply_ground_zone()


func set_ground_zone_palette(n: int) -> void:
	w._zone_pal_n = 10 if n >= 10 else (6 if n <= 6 else 8)
	w._apply_ground_zone()


func set_ground_zone_warp(v: float) -> void:
	w._zone_warp = clampf(v, 0.0, 1.5)
	w._apply_ground_zone()


func set_ground_zone_cmode(v: int) -> void:
	w._zone_cmode = clampi(v, 0, 2)
	w._apply_ground_zone()


func set_ground_zone_pnorm(v: float) -> void:
	# 0 / 2 = 欧氏（旧行为逐位不变）；>2 才是 p-范数。
	w._zone_pnorm = 0.0 if v <= 2.001 else clampf(v, 3.0, 12.0)
	w._apply_ground_zone()


func set_ground_zone_radial(v: float) -> void:
	w._zone_rad = clampf(v, 0.0, 0.25)
	w._apply_ground_zone()


func set_ground_zone_soil(on: bool) -> void:
	w._zone_soil = 1 if on else 0
	w._apply_ground_zone()


func set_ground_zone_palette_kind(k: int) -> void:
	w._zone_pal_kind = 1 if k == 1 else 0
	w._apply_ground_zone()


func set_grass_root_ink(v: float, h: float = -1.0, hard: float = -1.0,
		mul: float = -1.0) -> void:
	w._grass_root_ink = clampf(v, 0.0, 1.0)
	if h >= 0.0:
		w._grass_root_h = clampf(h, 0.02, 1.60)
	if hard >= 0.0:
		w._grass_root_hard = clampf(hard, 0.0, 1.0)
	if mul >= 0.0:
		w._grass_root_mul = clampf(mul, 0.0, 1.0)
	for m in w._grass_mats:
		if m != null:
			(m as ShaderMaterial).set_shader_parameter("root_ink", w._grass_root_ink)
			(m as ShaderMaterial).set_shader_parameter("root_h", w._grass_root_h)
			(m as ShaderMaterial).set_shader_parameter("root_hard", w._grass_root_hard)
			(m as ShaderMaterial).set_shader_parameter("root_mul", w._grass_root_mul)


func set_grass_seam_arc(v: float) -> void:
	w._grass_seam_arc = clampf(v, 0.0, 0.95)
	w._apply_grass_seam_params()


func set_grass_seam(on: bool, mode: float = -1.0, alpha: float = -1.0,
		px: float = -1.0) -> void:
	w._grass_seam = on
	if px > 0.0:
		w._grass_seam_px = clampf(px, 0.5, 5.0)
	w._apply_grass_seam_params()
	var alive: Array = []
	for n in w._grass_seam_nodes:
		if is_instance_valid(n):
			(n as MultiMeshInstance3D).visible = on
			alive.append(n)
	w._grass_seam_nodes = alive


func set_contact_shadow(on: bool) -> void:
	w._contact_shadow = on
	var alive: Array = []
	for n in w._shadow_nodes:
		if is_instance_valid(n):
			(n as Node3D).visible = on
			alive.append(n)
	w._shadow_nodes = alive


func set_contact_shadow_ring(on: bool, shrink: float = 0.28) -> void:
	var m := w._make_contact_shadow_material()
	m.set_shader_parameter("ring_on", 1.0 if on else 0.0)
	m.set_shader_parameter("ring_shrink", clampf(shrink, 0.05, 1.0))


func set_contour_ink(on: bool) -> void:
	pass


func set_ground_layers(on: bool) -> void:
	w._ground_layers = on
	w._aux_on = on
	if w._ground_mat != null:
		w._ground_mat.set_shader_parameter("ground_layers", 1.0 if on else 0.0)


func set_ground_layer_bits(bits: int) -> void:
	w._ground_layer_bits = clampi(bits, 0, 31)
	if w._ground_mat != null:
		w._ground_mat.set_shader_parameter("layer_bits", float(w._ground_layer_bits))


func set_ground_gain(v: float) -> void:
	w._ground_gain = clampf(v, 0.2, 2.5)
	if w._ground_mat != null:
		w._ground_mat.set_shader_parameter("layer_gain", w._ground_gain)


func set_grass_look(on: bool) -> void:
	w._grass_look = on
	var lum := w._grass_look_lum if on else 1.0
	var sat := w._grass_look_sat if on else -1.0
	for m in w._grass_mats:
		var mm := m as ShaderMaterial
		if is_instance_valid(mm):
			mm.set_shader_parameter("grass_lum", lum)
			mm.set_shader_parameter("grass_sat", sat)


func set_grass_thin(on: bool) -> void:
	w._grass_thin = on


func set_grass_color(on: bool) -> void:
	w._grass_color = on
	for m in w._grass_mats:
		if m != null:
			m.set_shader_parameter("grass_hue", 1.0 if on else 0.0)


func set_season_f(v: float) -> void:
	w.season_f = fmod(fmod(v, 4.0) + 4.0, 4.0)
	# 地形是共用 ShaderMaterial：季节写 uniform 即全场生效，
	# 已建好的区块也会立刻换季（顶点色烘焙期不再固化季节）。
	if w._ground_mat != null:
		w._ground_mat.set_shader_parameter("season_f", w.season_f)
	# 草的季节色（E 项）：草材质是每档一份，逐份写 uniform。已建好的草丛当帧换季。
	for m in w._grass_mats:
		if m != null:
			m.set_shader_parameter("season_f", w.season_f)
