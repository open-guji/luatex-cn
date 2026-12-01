#!/usr/bin/env python3
"""PDF 字宽（/W）自校验测试（issue #226 第 2 步）。

版心按字号缩放字体时曾只改 size、不缩放字宽，新字体「12pt 字号、28pt 字宽」
与正文共用同一份嵌入字体，LuaTeX 把 /W 写成 2333（应为 1000）。横排编码下
每字单独定位看不出来，像素回归也测不到；但文字提取按 /W 判断字距，竖排编码
（Identity-V）下阅读器还会按 /W 把字形横移半格。

本测试编译 basic/judou.tex（版心页码用缩放字体），读出每个 Type0 字体的 /W，
断言没有宽于 1.5 em 的字形——测试用的中文字体里不存在这样的字。

用法：
    python3 test/pdf_width_test.py

依赖：lualatex；字体同回归测试（test/fonts/）。仅用标准库。
"""

import os
import re
import shutil
import subprocess
import sys
import tempfile

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FONTS_DIR = os.path.join(REPO_ROOT, "test", "fonts")
BASIC_TEX = os.path.join(REPO_ROOT, "test", "regression_test", "basic", "tex")
CASES = ["judou.tex", "guji.tex"]
MAX_W = 1500

def obj_body(pdf, num):
    m = re.search(rb"(?:^|[\r\n])%d 0 obj(.*?)endobj" % num, pdf, re.DOTALL)
    return m.group(1) if m else b""


def widths(pdf):
    """所有 CIDFont /W 数组里的字宽值。PDF 须以 objcompresslevel=0 编译
    （对象不进对象流），/W 可以是直接数组或间接引用。"""
    vals = []
    for fm in re.finditer(rb"/CIDFontType\d", pdf):
        # 字体字典从 << 到 >>，/W 就在其中
        dict_start = pdf.rfind(b"<<", 0, fm.start())
        body = pdf[dict_start:pdf.find(b"endobj", fm.start())]
        m = re.search(rb"/W\s*(\d+) 0 R", body)
        if m:
            arr = obj_body(pdf, int(m.group(1)))
        else:
            m = re.search(rb"/W\s*\[", body)
            if not m:
                continue
            i, depth = m.end(), 1
            while i < len(body) and depth:
                c = body[i:i + 1]
                depth += (c == b"[") - (c == b"]")
                i += 1
            arr = body[m.start():i]
        for inner in re.findall(rb"\[([^\[\]]*)\]", arr):
            vals += [float(x) for x in inner.split()]
    return vals


def main():
    failures = []
    with tempfile.TemporaryDirectory() as tmp:
        env = dict(os.environ)
        env["OSFONTDIR"] = FONTS_DIR
        env["TEXINPUTS"] = ".:" + BASIC_TEX + "//:" + os.path.join(REPO_ROOT, "tex") + "//:"
        env["LUAINPUTS"] = ".:" + os.path.join(REPO_ROOT, "tex") + "//:"
        for case in CASES:
            shutil.copy(os.path.join(BASIC_TEX, case), tmp)
            # objcompresslevel=0：字体字典与 /W 数组不进压缩对象流，便于直接读
            cmd = "\\directlua{pdf.setobjcompresslevel(0)}\\input{%s}" % case
            subprocess.run(["lualatex", "-interaction=nonstopmode", "-jobname=" + case[:-4], cmd],
                           cwd=tmp, env=env,
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=600)
            pdf_path = os.path.join(tmp, case[:-4] + ".pdf")
            if not os.path.exists(pdf_path):
                failures.append(case + ": 编译失败")
                continue
            with open(pdf_path, "rb") as f:
                ws = widths(f.read())
            if not ws:
                failures.append(case + ": 没读到 /W")
            elif max(ws) > MAX_W:
                failures.append("%s: /W 最大 %.1f（> %d），字宽与字号不符" % (case, max(ws), MAX_W))
            print(("[OK] " if not any(x.startswith(case) for x in failures) else "[FAIL] ")
                  + "%s（%d 个字宽，最大 %.1f）" % (case, len(ws), max(ws) if ws else 0))
    if failures:
        print("\nPDF 字宽测试失败：")
        for x in failures:
            print("  - " + x)
        sys.exit(1)
    print("\nPDF 字宽测试全部通过。")


if __name__ == "__main__":
    main()
