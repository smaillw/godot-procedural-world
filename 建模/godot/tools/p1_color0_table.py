# -*- coding: utf-8 -*-
"""把 p1_color0_ubyte4.py 的 dry-run JSON 渲染成 markdown 表（只读）。

用法:
  python tools/p1_color0_table.py <dryrun.json> [--oob] [--md-out FILE]
分类口径:
  tagged      打了 --tag 的文件（例如 replaced_later），不计入可转/跳过桶
  skip_oob    COLOR_0 有分量越出 [0,1]，按裁定保持 float
  convertible 可无损转成 ubyte VEC4
  already     本来就是 ubyte VEC4（或无可转项）
"""
import json
import sys

MiB = 1048576.0


def classify(rows):
    tagged, skip, conv, already, failed = [], [], [], [], []
    for r in rows:
        if not r.get("ok"):
            failed.append(r)
        elif r.get("tag"):
            tagged.append(r)
        elif r.get("skipped_oob"):
            skip.append(r)
        elif r.get("converted"):
            conv.append(r)
        else:
            already.append(r)
    return tagged, skip, conv, already, failed


def bucket_line(name, rs, note=""):
    before = sum(r.get("bytes_before", 0) for r in rs)
    saved = sum(r.get("saved", 0) for r in rs)
    return "| %s | %d | %s | %s | %s | %s %s|" % (
        name, len(rs), "{:,}".format(before), "{:,}".format(saved),
        "{:,.2f}".format(saved / MiB), note, "")


def main(argv):
    src = argv[1]
    want_oob = "--oob" in argv
    md_out = None
    if "--md-out" in argv:
        md_out = argv[argv.index("--md-out") + 1]
    d = json.load(open(src, encoding="utf-8"))
    rows = d["rows"]
    tagged, skip, conv, already, failed = classify(rows)

    out = []
    out.append("## COLOR_0 float→ubyte（--skip-oob 口径，dry-run）")
    out.append("")
    out.append("| 桶 | 文件数 | 当前字节 | 可省字节 | 可省 MiB | 说明 |")
    out.append("|---|---:|---:|---:|---:|---|")
    out.append(bucket_line("可转 convertible", conv, ""))
    out.append(bucket_line("跳过 skip_oob", skip, "保持 float（有分量 >1.0）"))
    out.append(bucket_line("已具备 already", already, "原就是 ubyte VEC4"))
    out.append(bucket_line("标注 tagged", tagged, "不计入以上任一桶"))
    if failed:
        out.append(bucket_line("失败 failed", failed, "见 error 字段"))
    tot_conv = sum(r.get("bytes_before", 0) for r in conv)
    save_conv = sum(r.get("saved", 0) for r in conv)
    out.append("")
    out.append("可转 %d 件：%s B → %s B，共省 %s B（%.3f MiB）"
               % (len(conv), "{:,}".format(tot_conv),
                  "{:,}".format(tot_conv - save_conv),
                  "{:,}".format(save_conv), save_conv / MiB))

    if want_oob and skip:
        out.append("")
        out.append("### 保留 float 的文件（越界逐个列明）")
        out.append("")
        out.append("| 文件 | 越界分量数 | r/g/b/a | 最大越界值 | 越界量 /255 | 文件字节 |")
        out.append("|---|---:|---|---:|---:|---:|")
        for r in sorted(skip, key=lambda x: -x.get("oob_overshoot", 0.0)):
            ch = r.get("oob_by_channel", [0, 0, 0, 0])
            out.append("| `%s` | %d | %d/%d/%d/%d | %.6f | %.3f | %s |"
                       % (r["file"], r.get("oob_clamped", 0), ch[0], ch[1], ch[2], ch[3],
                          r.get("oob_worst_value", 0.0), r.get("oob_overshoot", 0.0) * 255.0,
                          "{:,}".format(r.get("bytes_before", 0))))

    if tagged:
        out.append("")
        out.append("### 标注文件")
        out.append("")
        for r in tagged:
            out.append("- `%s` — tag=`%s`，%s B（已被转换过；按裁定作废，将由 pilot 新树替换）"
                       % (r["file"], r["tag"], "{:,}".format(r.get("bytes_before", 0))))

    txt = "\n".join(out)
    print(txt)
    if md_out:
        open(md_out, "w", encoding="utf-8").write(txt + "\n")
        print("\n[written] %s" % md_out)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
