#!/usr/bin/env python3
"""ctex 兼容层选项自校验（ctex 兼容路线 C3 起）。

ctex 自己的测试集（test/ctex_compat_test.py）只能看「能不能编译、日志块是否
一致」，看不出选项有没有真正改变版面。本测试对每个已实现的 ctex 选项 / \\ctexset
键编一份小文档，用 pdftotext 读出文字，或在日志里读出度量，断言效果。

覆盖：
1. space：汉字之间的源码空格（源码换行）默认丢掉，中西文之间的空格保留；
   space / space=true / \\ctexset{space=true} / \\horiSetup{cjk-space=keep} 保留。

需要 Fandol 字体（TeX Live 的 fandol 包）。

用法：
    python3 test/ctex_option_test.py
"""

import os
import re
import subprocess
import sys
import tempfile

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FONTS_DIR = os.path.join(REPO_ROOT, "test", "fonts")
TEX_DIR = os.path.join(REPO_ROOT, "tex")

SPACE_BODY = r"""
\begin{document}
甲乙换行
丙丁。
“引号”
English words 和 English 混排。
\end{document}
"""


def doc(preamble, body=SPACE_BODY):
    return "\\documentclass{article}\n" + preamble + "\n" + body


def compile_text(src, workdir, name):
    """编译并返回 (是否成功, pdftotext 文字)。"""
    tex = os.path.join(workdir, name + ".tex")
    with open(tex, "w", encoding="utf-8") as f:
        f.write(src)
    env = dict(os.environ)
    env["OSFONTDIR"] = FONTS_DIR + os.pathsep + env.get("OSFONTDIR", "")
    env["TEXINPUTS"] = TEX_DIR + "//" + os.pathsep + env.get("TEXINPUTS", "")
    env["LUAINPUTS"] = TEX_DIR + "//" + os.pathsep + env.get("LUAINPUTS", "")
    r = subprocess.run(
        ["lualatex", "-interaction=nonstopmode", "-halt-on-error", name + ".tex"],
        cwd=workdir, env=env, capture_output=True, timeout=300,
    )
    pdf = os.path.join(workdir, name + ".pdf")
    if r.returncode != 0 or not os.path.exists(pdf):
        log = r.stdout.decode("utf-8", "replace")
        err = re.search(r"^! .*$", log, re.M)
        return False, err.group(0) if err else "编译失败"
    # -bbox 按字间实际间隙切词：词与词之间用一个空格连起来，
    # 版面上贴在一起的字就落在同一个「词」里
    t = subprocess.run(["pdftotext", "-bbox", pdf, "-"], capture_output=True)
    words = re.findall(r"<word [^>]*>([^<]*)</word>",
                       t.stdout.decode("utf-8", "replace"))
    return True, " ".join(words)


SPACE_CASES = [
    # (说明, 导言区, 汉字间应有空格吗)
    ("默认丢掉", r"\usepackage{luatex-cn}", False),
    ("space=auto 丢掉", r"\usepackage[space=auto]{luatex-cn}", False),
    ("space=false 丢掉", r"\usepackage[space=false]{luatex-cn}", False),
    ("space 保留", r"\usepackage[space]{luatex-cn}", True),
    ("space=true 保留", r"\usepackage[space=true]{luatex-cn}", True),
    ("\\ctexset{space=true} 保留",
     "\\usepackage{luatex-cn}\n\\ctexset{space=true}", True),
    ("\\horiSetup{cjk-space=keep} 保留",
     "\\usepackage{luatex-cn}\n\\horiSetup{cjk-space=keep}", True),
    ("中文取值 汉字间空格=保留",
     "\\usepackage{luatex-cn}\n\\horiSetup{汉字间空格=保留}", True),
]


def check_space(workdir):
    fails = 0
    print("space：汉字之间的源码空格")
    for i, (desc, pre, keep) in enumerate(SPACE_CASES):
        ok, text = compile_text(doc(pre), workdir, f"space{i}")
        if not ok:
            print(f"  [FAIL]  {desc}：{text}")
            fails += 1
            continue
        flat = text
        cjk_kept = "换行 丙丁" in flat and "。 “" in flat
        cjk_gone = "换行丙丁" in flat and "。“" in flat
        latin = "English words 和 English 混排" in flat
        good = (cjk_kept if keep else cjk_gone) and latin
        shown = flat.strip()[:40]
        print(f"  [{'OK' if good else 'FAIL'}]  {desc}：{shown}")
        fails += not good
    return fails


def main():
    fails = 0
    with tempfile.TemporaryDirectory() as d:
        fails += check_space(d)
    print()
    if fails:
        print(f"ctex 选项：{fails} 项失败")
        return 1
    print("ctex 选项：全部通过")
    return 0


if __name__ == "__main__":
    sys.exit(main())
