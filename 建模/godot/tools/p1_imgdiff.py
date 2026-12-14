#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
P1/T1 截图对照器 —— 只读两张 PNG，量化「观感是否零变化」。

用途：`.import` 参数改动前后，用同一个固定机位跑一次截图，然后量化差异。
本脚本不做「看起来一样」这种判断，只给数字 + 一张差异热力图，由人判定。

用法：
  python tools/p1_imgdiff.py --before A.png --after B.png --out C.png [--json D.json] [--tol 2]

输出（stdout + 可选 json）：
  IMGDIFF pixels=WxH size_match=True mean_abs=0.0000 max_abs=0 differ_gt_tol=N (0.0000%) \
          mean_abs_rgb=(r,g,b) identical=True/False
  identical=True 仅当逐像素完全相同（最大绝对差 = 0）。

退出码：0 完全相同 / 1 存在差异 / 2 参数或读取错误。
"""
import argparse
import json
import sys

try:
	from PIL import Image, ImageChops
except Exception as exc:  # pragma: no cover
	print("IMGDIFF_ERROR 需要 Pillow: %s" % exc)
	sys.exit(2)


def main():
	ap = argparse.ArgumentParser()
	ap.add_argument("--before", required=True)
	ap.add_argument("--after", required=True)
	ap.add_argument("--out", default=None, help="差异热力图输出路径（可选）")
	ap.add_argument("--json", default=None, help="指标 JSON 输出路径（可选）")
	ap.add_argument("--tol", type=int, default=2, help="单通道容差，超过才算「差异像素」（默认 2）")
	args = ap.parse_args()

	try:
		a = Image.open(args.before).convert("RGB")
		b = Image.open(args.after).convert("RGB")
	except Exception as exc:
		print("IMGDIFF_ERROR 无法读取: %s" % exc)
		sys.exit(2)

	size_match = (a.size == b.size)
	note = ""
	if not size_match:
		# 尺寸不同：把 after 缩放到 before 尺寸再比，并明确标注
		note = "size_mismatch(已把 after 缩放对齐)"
		b = b.resize(a.size, Image.LANCZOS)

	diff = ImageChops.difference(a, b)
	gray = diff.convert("L")
	hist = gray.histogram()
	total = a.size[0] * a.size[1]
	mean_abs = sum(i * c for i, c in enumerate(hist)) / float(total)
	max_abs = max(i for i, c in enumerate(hist) if c > 0) if total else 0
	diff_count = sum(c for i, c in enumerate(hist) if i > args.tol)
	r, g, bl = diff.split()
	mean_rgb = tuple(round(sum(i * c for i, c in enumerate(ch.histogram())) / float(total), 4)
	                 for ch in (r, g, bl))
	identical = (max_abs == 0)

	if args.out:
		# 热力图：差异越大越亮
		gray.point(lambda v: min(255, v * 8)).save(args.out)

	metrics = dict(
		before=args.before, after=args.after, size_before=list(a.size),
		size_match=size_match, note=note, tol=args.tol, pixels=total,
		mean_abs=round(mean_abs, 4), max_abs=int(max_abs),
		diff_gt_tol=int(diff_count), diff_gt_tol_pct=round(100.0 * diff_count / total, 4),
		mean_abs_rgb=mean_rgb, identical=bool(identical),
	)
	print("IMGDIFF pixels=%dx%d size_match=%s mean_abs=%.4f max_abs=%d differ_gt_tol=%d (%.4f%%) "
	      "mean_abs_rgb=(%.4f,%.4f,%.4f) identical=%s %s" % (
	          a.size[0], a.size[1], size_match, mean_abs, max_abs, diff_count,
	          100.0 * diff_count / total, mean_rgb[0], mean_rgb[1], mean_rgb[2], identical, note))
	if args.json:
		with open(args.json, "w", encoding="utf-8") as fh:
			json.dump(metrics, fh, ensure_ascii=False, indent=1)
		print("wrote", args.json)
	sys.exit(0 if identical else 1)


if __name__ == "__main__":
	main()
