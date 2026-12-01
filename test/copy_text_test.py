#!/usr/bin/env python3
"""复制文字自校验测试（issue #226）。

像素回归测试看不到 PDF 的文字层：竖排标点渲染得再对，从 PDF 复制出来
也可能是 Unicode 的「竖排形式」﹁﹂︻︼︵︶……而不是「」【】（）。
本测试不依赖基线图像：编译几份竖排文档，用 pdftotext 取出文字层，断言

1. 不出现 U+FE10–FE48 的竖排形式标点（﹏ 波浪线是专名号/书名号的线形
   标记，不在此列）；
2. 源文件里的 「」『』【】（）《》〈〉 原样复制得出来（个数不少于源文件）。

用法：
    python3 test/copy_text_test.py

依赖：lualatex、pdftotext（poppler-utils）；字体同回归测试，经 OSFONTDIR
指向 test/fonts/（scripts/download_test_fonts.sh）。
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

# 竖排文档：标点经 core-punct 换成竖排形式码位（cn-vbook / tw-vbook / punctuation）
CASES = ["cn-vbook.tex", "tw-vbook.tex", "punctuation.tex"]

# 竖排形式标点（﹏ 等 FE49–FE4F 线形标记除外）
VERT_FORM_RE = re.compile("[︐-︙︰-﹈]")

BRACKETS = "「」『』【】（）《》〈〉"


def compile_tex(src, workdir):
    name = os.path.basename(src)
    shutil.copy(src, workdir)
    env = dict(os.environ)
    env["OSFONTDIR"] = FONTS_DIR
    env["TEXINPUTS"] = ".:" + BASIC_TEX + "//:" + os.path.join(REPO_ROOT, "tex") + "//:"
    env["LUAINPUTS"] = ".:" + os.path.join(REPO_ROOT, "tex") + "//:"
    subprocess.run(
        ["lualatex", "-interaction=nonstopmode", name],
        cwd=workdir, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        timeout=600,
    )
    pdf = os.path.join(workdir, name[:-4] + ".pdf")
    if not os.path.exists(pdf):
        raise RuntimeError("编译失败：" + name)
    return pdf


def pdf_text(pdf):
    out = subprocess.run(["pdftotext", "-raw", "-enc", "UTF-8", pdf, "-"],
                         check=True, stdout=subprocess.PIPE)
    return out.stdout.decode("utf-8")


def source_text(src):
    """源文件正文部分（去掉 % 注释与导言区），用来数括号个数。"""
    with open(src, encoding="utf-8") as f:
        s = f.read()
    s = s.split("\\begin{document}", 1)[-1]
    return "\n".join(line.split("%", 1)[0] for line in s.splitlines())


def main():
    failures = []
    with tempfile.TemporaryDirectory() as tmp:
        for case in CASES:
            src = os.path.join(BASIC_TEX, case)
            try:
                text = pdf_text(compile_tex(src, tmp))
            except Exception as e:  # noqa: BLE001
                failures.append("%s: %s" % (case, e))
                continue
            bad = sorted(set(VERT_FORM_RE.findall(text)))
            if bad:
                failures.append("%s: 复制出竖排形式标点 %s（应还原为横排原字）"
                                % (case, " ".join("%s(U+%04X)" % (c, ord(c)) for c in bad)))
            src_text = source_text(src)
            for ch in BRACKETS:
                want = src_text.count(ch)
                got = text.count(ch)
                if want and got < want:
                    failures.append("%s: 源文件有 %d 个 %s，PDF 只复制出 %d 个"
                                    % (case, want, ch, got))
            print("[OK] " + case if not any(f.startswith(case) for f in failures)
                  else "[FAIL] " + case)

    if failures:
        print("\n复制文字测试失败：")
        for f in failures:
            print("  - " + f)
        sys.exit(1)
    print("\n复制文字测试全部通过。")


if __name__ == "__main__":
    main()
