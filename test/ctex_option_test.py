#!/usr/bin/env python3
"""ctex 兼容层选项自校验（ctex 兼容路线 C3 起）。

ctex 自己的测试集（test/ctex_compat_test.py）只能看「能不能编译、日志块是否
一致」，看不出选项有没有真正改变版面。本测试对每个已实现的 ctex 选项 / \\ctexset
键编一份小文档，用 pdftotext 读出文字，或在日志里读出度量，断言效果。

覆盖：
1. space：汉字之间的源码空格（源码换行）默认丢掉，中西文之间的空格保留；
   space / space=true / \\ctexset{space=true} / \\horiSetup{cjk-space=keep} 保留。
2. zihao / linespread（C3）：中文方案默认五号、1.3 倍行距；文档类给了字号
   （12pt）就不按号数重排；zihao=-4、linespread=1.5、scheme=plain；\\zihao{n}
   的字号与基线距；未定义号数报错。数值与 ctex 相同（word 字号体系）。
3. \\ziju（C3）：汉字间距 = 倍数 × 字号，随字号变化，出组恢复。
4. \\ltjsetparameter{kanjiskip / xkanjiskip / autospacing / autoxspacing}、
   \\ctexset{experiment/CJKecglue}（C6）：汉字间、中西文间距按设定值，守组；
   关掉 autospacing 后再打开恢复先前的设定值；\\ltjgetparameter 读回。
6. punct（C5）：quanjiao 全角式（默认）、banjiao 半角式（冒号也半角）、kaiming
   开明式（句末点号全角）、CCT（按全角式）、plain / nopunct（不调整，连排的
   」，也不缩减）、\\ctexset{punct=...}。量「甲，乙」等词的宽度（以字号计）。
5. 「加一行」（C4）：文档不动，只在 \\documentclass 前加
   \\RequirePackage{luatex-cn}。ctexart / ctexbook / \\usepackage{ctex} 换成
   luatex-cn，类选项与预载选项都生效，ctexbook 的章标题是「第一章」；
   luatexja-fontspec 文档同样换成 luatex-cn，且不改字号行距（同 luatexja）。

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


def run_lualatex(src, workdir, name):
    tex = os.path.join(workdir, name + ".tex")
    with open(tex, "w", encoding="utf-8") as f:
        f.write(src)
    env = dict(os.environ)
    env["OSFONTDIR"] = FONTS_DIR + os.pathsep + env.get("OSFONTDIR", "")
    env["TEXINPUTS"] = TEX_DIR + "//" + os.pathsep + env.get("TEXINPUTS", "")
    env["LUAINPUTS"] = TEX_DIR + "//" + os.pathsep + env.get("LUAINPUTS", "")
    return subprocess.run(
        ["lualatex", "-interaction=nonstopmode", name + ".tex"],
        cwd=workdir, env=env, capture_output=True, timeout=300,
    )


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


SIZE_BODY = r"""
\begin{document}
\makeatletter
\typeout{VAL normal=\f@size}
\typeout{VAL spread=\baselinestretch}
{\small\typeout{VAL small=\f@size}}
{\footnotesize\typeout{VAL footnote=\f@size}}
{\Huge\typeout{VAL Huge=\f@size}}
{\zihao{-4}\typeout{VAL zihao-4=\f@size/\f@baselineskip}}
{\zihao{0}\typeout{VAL zihao0=\f@size/\f@baselineskip}}
{\zihao{-0}\typeout{VAL zihao-0=\f@size/\f@baselineskip}}
文字
\end{document}
"""

# 期望值取自 ctex（word 字号体系，bp 换算成 pt）
SIZE_CASES = [
    ("默认：五号、1.3 倍行距", "", r"\usepackage{luatex-cn}",
     {"normal": "10.53937", "small": "9.03374", "footnote": "7.52812",
      "Huge": "26.09749", "spread": "1.3"}),
    ("文档类 12pt：不按号数重排", "12pt", r"\usepackage{luatex-cn}",
     {"normal": "12", "small": "10.95", "spread": "1.3"}),
    ("zihao=-4", "", r"\usepackage[zihao=-4]{luatex-cn}",
     {"normal": "12.045", "small": "10.53937", "footnote": "9.03374",
      "Huge": "26.09749"}),
    ("zihao=false", "", r"\usepackage[zihao=false]{luatex-cn}",
     {"normal": "10", "spread": "1.3"}),
    ("linespread=1.5", "", r"\usepackage[linespread=1.5]{luatex-cn}",
     {"spread": "1.5"}),
    ("scheme=plain：不动字号与行距", "", r"\usepackage[scheme=plain]{luatex-cn}",
     {"normal": "10", "spread": ""}),  # 未调用 \\linespread：\\baselinestretch 保持 LaTeX 初值
    ("heading（经 ctexheading 的方案文件）", "", r"\usepackage[heading]{luatex-cn}",
     {"normal": "10.53937", "spread": "1.3"}),
    ("\\zihao", "", r"\usepackage{luatex-cn}",
     {"zihao-4": "12.045/14.454pt", "zihao0": "42.15749/50.58899pt",
      "zihao-0": "36.135/43.362pt"}),
]


def log_values(log):
    vals = {}
    for m in re.finditer(r"^VAL (\S+?)=(.*)$", log, re.M):
        vals[m.group(1)] = m.group(2).strip()
    return vals


def check_size(workdir):
    fails = 0
    print("zihao / linespread / \\zihao：字号与行距")
    for i, (desc, cls, pre, want) in enumerate(SIZE_CASES):
        src = f"\\documentclass[{cls}]{{article}}\n{pre}\n{SIZE_BODY}"
        r = run_lualatex(src, workdir, f"size{i}")
        log = r.stdout.decode("utf-8", "replace")
        vals = log_values(log)
        err = re.search(r"^! .*$", log, re.M)
        bad = {k: vals.get(k) for k, v in want.items() if vals.get(k) != v}
        ok = not bad and not err
        if err:
            shown = err.group(0)
        elif bad:
            shown = "；".join(f"{k} 得 {g}，应为 {want[k]}" for k, g in bad.items())
        else:
            shown = ", ".join(f"{k}={v}" for k, v in want.items())
        print(f"  [{'OK' if ok else 'FAIL'}]  {desc}：{shown}")
        fails += not ok
    # 未定义号数：报错，信息同 ctex
    r = run_lualatex("\\documentclass{article}\n\\usepackage{luatex-cn}\n"
                     "\\begin{document}\\zihao{9}字\\end{document}\n",
                     workdir, "size-bad")
    log = r.stdout.decode("utf-8", "replace")
    ok = "Undefined Chinese font size `9'" in log
    print(f"  [{'OK' if ok else 'FAIL'}]  \\zihao{{9}} 报错：未定义号数")
    fails += not ok
    return fails


ZIJU_DOC = r"""\documentclass{article}
\usepackage{luatex-cn}
\begin{document}
\noindent 甲乙

\noindent{\ziju{1}丙丁}

\noindent{\ziju{0.5}\Large 戊己}

\noindent 庚辛
\end{document}
"""


def check_ziju(workdir):
    """\\ziju：两字左边缘之差 - 字宽 = 字距。"""
    print("\\ziju：字距")
    r = run_lualatex(ZIJU_DOC, workdir, "ziju")
    pdf = os.path.join(workdir, "ziju.pdf")
    if not os.path.exists(pdf):
        print("  [FAIL]  编译失败")
        return 1
    t = subprocess.run(["pdftotext", "-bbox", pdf, "-"], capture_output=True)
    boxes = {}
    for m in re.finditer(r'<word xMin="([\d.]+)"[^>]*xMax="([\d.]+)"[^>]*>([^<]*)</word>',
                         t.stdout.decode("utf-8", "replace")):
        x0, x1, w = float(m.group(1)), float(m.group(2)), m.group(3)
        # 贴在一起的字落在同一个词里，按字均分
        n = len(w)
        for k, ch in enumerate(w):
            boxes[ch] = (x0 + (x1 - x0) * k / n, x0 + (x1 - x0) * (k + 1) / n)

    def gap(a, b):
        return boxes[b][0] - boxes[a][1] if a in boxes and b in boxes else None

    size = 10.53937 * 72 / 72.27  # 五号，pdftotext 以 bp 计
    cases = [
        ("默认无字距", "甲", "乙", 0.0),
        ("\\ziju{1}：一个字宽", "丙", "丁", size),
        ("\\ziju{0.5} + \\Large：半个 \\Large 字宽", "戊", "己",
         0.5 * 15.05624 * 72 / 72.27),
        ("出组恢复", "庚", "辛", 0.0),
    ]
    fails = 0
    for desc, a, b, want in cases:
        g = gap(a, b)
        ok = g is not None and abs(g - want) < 0.3
        shown = "找不到字" if g is None else f"{g:.2f}bp（应为 {want:.2f}）"
        print(f"  [{'OK' if ok else 'FAIL'}]  {desc}：{shown}")
        fails += not ok
    return fails


LTJ_DOC = r"""\documentclass{article}
\usepackage{luatex-cn}
\begin{document}
\noindent 甲乙English

{\ltjsetparameter{kanjiskip=5pt, xkanjiskip=10pt}%
\typeout{VAL k=\ltjgetparameter{kanjiskip}}%
\typeout{VAL x=\ltjgetparameter{xkanjiskip}}%
\noindent 丙丁Hello\par}

{\ctexset{experiment/CJKecglue=20pt}\noindent 戊World\par}

\typeout{VAL k0=\ltjgetparameter{kanjiskip}}
\noindent 庚辛English

{\ltjsetparameter{kanjiskip=5pt, xkanjiskip=10pt, autospacing=false, autoxspacing=false}%
\noindent 子丑Foo
{\ltjsetparameter{autospacing, autoxspacing}卯辰Bar}\par}
\end{document}
"""


def check_ltj(workdir):
    """kanjiskip / xkanjiskip：用 pdftotext -bbox 量字间距。"""
    print("\\ltjsetparameter / CJKecglue：汉字间与中西文间距")
    r = run_lualatex(LTJ_DOC, workdir, "ltj")
    log = r.stdout.decode("utf-8", "replace")
    pdf = os.path.join(workdir, "ltj.pdf")
    if not os.path.exists(pdf):
        print("  [FAIL]  编译失败")
        return 1
    t = subprocess.run(["pdftotext", "-bbox", pdf, "-"], capture_output=True)
    words = [(float(a), float(b), w) for a, b, w in re.findall(
        r'<word xMin="([\d.]+)"[^>]*xMax="([\d.]+)"[^>]*>([^<]*)</word>',
        t.stdout.decode("utf-8", "replace"))]
    # 汉字逐字拆开；西文词整体（中西之间有间距，pdftotext 必然分成两个词）
    pos = {}
    for x0, x1, w in words:
        if all(ord(ch) > 0x2E80 for ch in w):
            for k, ch in enumerate(w):
                pos[ch] = (x0 + (x1 - x0) * k / len(w), x0 + (x1 - x0) * (k + 1) / len(w))
        else:
            pos[w] = (x0, x1)

    def gap(a, b):
        if a in pos and b in pos:
            return pos[b][0] - pos[a][1]
        # 中西之间没有间距时 pdftotext 把两边连成一个词：间距为 0
        if any(a + b in w for _, _, w in words):
            return 0.0
        return None

    bp = 72 / 72.27
    cases = [
        ("kanjiskip=5pt：汉字间 5pt", "丙", "丁", 5 * bp),
        ("xkanjiskip=10pt：中西间 10pt", "丁", "Hello", 10 * bp),
        ("CJKecglue=20pt：中西间 20pt", "戊", "World", 20 * bp),
        ("autospacing=false：汉字间无 kanjiskip", "子", "丑", 0.0),
        ("autoxspacing=false：中西间无间距", "丑", "Foo", 0.0),
        ("再打开：用先前设的 kanjiskip 5pt", "卯", "辰", 5 * bp),
        ("再打开：用先前设的 xkanjiskip 10pt", "辰", "Bar", 10 * bp),
        ("出组恢复：汉字间无字距", "庚", "辛", 0.0),
    ]
    fails = 0
    for desc, a, b, want in cases:
        g = gap(a, b)
        ok = g is not None and abs(g - want) < 0.4
        shown = "找不到字" if g is None else f"{g:.2f}bp（应为 {want:.2f}）"
        print(f"  [{'OK' if ok else 'FAIL'}]  {desc}：{shown}")
        fails += not ok
    vals = log_values(log)
    for k, want in (("k", "5.0pt"), ("x", "10.0pt"), ("k0", "0.0pt plus 0.527pt")):
        ok = vals.get(k) == want
        print(f"  [{'OK' if ok else 'FAIL'}]  \\ltjgetparameter（{k}）：{vals.get(k)}（应为 {want}）")
        fails += not ok
    return fails


PUNCT_BODY = r"""
\begin{document}
\noindent 甲，乙\qquad 甲。乙\qquad 甲：乙\qquad 甲」，乙\qquad 甲
\end{document}
"""
PUNCT_WORDS = ["甲，乙", "甲。乙", "甲：乙", "甲」，乙"]

# (说明, 导言, 正文前的设置, 期望宽度（字号倍数，依次对应 PUNCT_WORDS）)
PUNCT_CASES = [
    ("默认 quanjiao：标点占一字，」，连排缩到 1.5", r"\usepackage{luatex-cn}", "",
     [3.0, 3.0, 3.0, 3.5]),
    ("punct=banjiao：标点都是半个字（冒号也是）", r"\usepackage[punct=banjiao]{luatex-cn}", "",
     [2.5, 2.5, 2.5, 3.0]),
    ("punct=kaiming：句号全角，其余半角", r"\usepackage[punct=kaiming]{luatex-cn}", "",
     [2.5, 3.0, 2.5, 3.0]),
    ("punct=CCT：按全角式", r"\usepackage[punct=CCT]{luatex-cn}", "",
     [3.0, 3.0, 3.0, 3.5]),
    ("punct=plain：不调整，」，不缩减", r"\usepackage[punct=plain]{luatex-cn}", "",
     [3.0, 3.0, 3.0, 4.0]),
    ("nopunct = punct=plain", r"\usepackage[nopunct]{luatex-cn}", "",
     [3.0, 3.0, 3.0, 4.0]),
    ("\\ctexset{punct=banjiao}", r"\usepackage{luatex-cn}", r"\ctexset{punct=banjiao}",
     [2.5, 2.5, 2.5, 3.0]),
    ("plain 后 \\ctexset{punct=quanjiao} 恢复调整", r"\usepackage[punct=plain]{luatex-cn}",
     r"\ctexset{punct=quanjiao}", [3.0, 3.0, 3.0, 3.5]),
]


def item_widths(pdf, em):
    """每项「甲…乙」的宽度（em）：相邻两项起点之差减去 \\qquad（2em）。
    标点被收回空白时字形会重叠，pdftotext 会把一项切成几个词，故按起点量。"""
    out = subprocess.run(["pdftotext", "-bbox", pdf, "-"], capture_output=True
                         ).stdout.decode("utf-8", "replace")
    starts = [float(m.group(1)) for m in re.finditer(
        r'xMin="([\d.]+)"[^>]*>甲[^<]*</word>', out)]
    return [round((b - a) / em - 2, 2) for a, b in zip(starts, starts[1:])]


def check_punct(workdir):
    fails = 0
    print("punct：标点宽度方案")
    for i, (desc, pre, setup, want) in enumerate(PUNCT_CASES):
        # 五号 10.5bp：用 [zihao=false] 之外的默认值，字号从日志读
        src = ("\\documentclass{article}\n" + pre + "\n"
               + PUNCT_BODY.replace("\\begin{document}",
                                    "\\begin{document}" + setup +
                                    "\\makeatletter\\typeout{VAL size=\\f@size}"))
        r = run_lualatex(src, workdir, f"punct{i}")
        log = r.stdout.decode("utf-8", "replace")
        err = re.search(r"^! .*$", log, re.M)
        size = float(log_values(log).get("size", "0") or 0)
        pdf = os.path.join(workdir, f"punct{i}.pdf")
        got = []
        if not err and size and os.path.exists(pdf):
            # pt → bp（pdftotext 用 bp）
            got = item_widths(pdf, size * 72 / 72.27)
        ok = not err and len(got) == len(want) and all(
            g is not None and abs(g - w) < 0.03 for g, w in zip(got, want))
        shown = err.group(0) if err else " ".join(
            f"{w}={g}" for w, g in zip(PUNCT_WORDS, got)) + (
            "" if ok else f"（应为 {want}）")
        print(f"  [{'OK' if ok else 'FAIL'}]  {desc}：{shown}")
        fails += not ok
    return fails


PRELOAD_BODY = r"""
\begin{document}
\makeatletter
\typeout{VAL normal=\f@size}
\typeout{VAL spread=\baselinestretch}
\typeout{VAL hori=\ifdefined\horiSetup yes\else no\fi}
\typeout{VAL ctexset=\ifdefined\ctexset yes\else no\fi}
\typeout{VAL ctexsty=\@ifpackageloaded{ctex}{yes}{no}}
\typeout{VAL ctexheading=\@ifpackageloaded{ctexheading}{yes}{no}}
HEADING
中文正文。
\end{document}
"""

# (说明, \\documentclass 之前, \\documentclass 行及导言, 标题命令, 期望日志值, 期望文字)
PRELOAD_CASES = [
    ("ctexart", r"\RequirePackage{luatex-cn}", r"\documentclass{ctexart}",
     r"\section{引言}",
     {"normal": "10.53937", "spread": "1.3", "hori": "yes", "ctexset": "yes",
      "ctexheading": "yes"}, "引言"),
    ("ctexbook：章标题「第一章」", r"\RequirePackage{luatex-cn}",
     r"\documentclass{ctexbook}", r"\chapter{绪论}",
     {"normal": "10.53937", "hori": "yes"}, "第一章"),
    ("ctexart 类选项 zihao=-4", r"\RequirePackage{luatex-cn}",
     r"\documentclass[zihao=-4]{ctexart}", "",
     {"normal": "12.045", "spread": "1.3"}, "中文正文"),
    ("预载选项 scheme=plain", r"\RequirePackage[scheme=plain]{luatex-cn}",
     r"\documentclass{ctexart}", "",
     {"normal": "10", "hori": "yes"}, "中文正文"),
    ("article + \\usepackage{ctex}", r"\RequirePackage{luatex-cn}",
     "\\documentclass{article}\n\\usepackage[zihao=-4]{ctex}", "",
     {"normal": "12.045", "hori": "yes", "ctexset": "yes",
      "ctexsty": "yes"}, "中文正文"),
    ("luatexja-fontspec 文档：不改字号行距", r"\RequirePackage{luatex-cn}",
     "\\documentclass{article}\n\\usepackage{luatexja-fontspec}\n\\setmainjfont{FandolSong}", "",
     {"normal": "10", "spread": "", "hori": "yes"}, "中文正文"),
    ("只加一行、没用 ctex：开头时自动载入", r"\RequirePackage{luatex-cn}",
     r"\documentclass{article}", "",
     {"hori": "yes"}, "中文正文"),
]


def check_preload(workdir):
    fails = 0
    print("加一行：\\RequirePackage{luatex-cn} 放在 \\documentclass 之前")
    for i, (desc, pre, cls, heading, want, text) in enumerate(PRELOAD_CASES):
        src = pre + "\n" + cls + "\n" + PRELOAD_BODY.replace("HEADING", heading)
        r = run_lualatex(src, workdir, f"preload{i}")
        log = r.stdout.decode("utf-8", "replace")
        vals = log_values(log)
        err = re.search(r"^! .*$", log, re.M)
        bad = {k: vals.get(k) for k, v in want.items() if vals.get(k) != v}
        pdf = os.path.join(workdir, f"preload{i}.pdf")
        got = ""
        if os.path.exists(pdf):
            got = subprocess.run(["pdftotext", pdf, "-"], capture_output=True
                                 ).stdout.decode("utf-8", "replace")
        has_text = text in got.replace(" ", "")
        ok = not bad and not err and has_text
        if err:
            shown = err.group(0)
        elif bad:
            shown = "；".join(f"{k} 得 {g}，应为 {want[k]}" for k, g in bad.items())
        elif not has_text:
            shown = f"PDF 里没有「{text}」"
        else:
            shown = ", ".join(f"{k}={v}" for k, v in want.items()) + f"，有「{text}」"
        print(f"  [{'OK' if ok else 'FAIL'}]  {desc}：{shown}")
        fails += not ok
    return fails


INDENT_CASES = [
    # (说明, 导言区, 应得的 \parindent)
    ("默认两字", r"\usepackage{luatex-cn}", None),
    ("导言区 \\parindent=0pt 保留（同 ctex）",
     "\\usepackage{luatex-cn}\n\\setlength\\parindent{0pt}", "0.0pt"),
    ("parskip 宏包保留 0", "\\usepackage{luatex-cn}\n\\usepackage{parskip}", "0.0pt"),
    ("autoindent=false 不改", "\\usepackage[autoindent=false]{luatex-cn}", "15.0pt"),
]


def check_indent(workdir):
    """autoindent：导言区已把 \\parindent 设为 0 时不再改（ctex 的
    \\ctex_update_parindent:），其余设为两字。"""
    fails = 0
    print("autoindent：段首缩进")
    for i, (desc, pre, want) in enumerate(INDENT_CASES):
        if "parskip" in pre and subprocess.run(
                ["kpsewhich", "parskip.sty"], capture_output=True).returncode != 0:
            print(f"  [SKIP]  {desc}：没装 parskip 宏包")
            continue
        src = ("\\documentclass{article}\n" + pre + "\n\\begin{document}\n"
               "\\typeout{VAL parindent=\\the\\parindent}"
               "\\typeout{VAL ccwd=\\the\\dimexpr 2\\ccwd\\relax}\n甲乙\n\\end{document}\n")
        r = run_lualatex(src, workdir, f"indent{i}")
        log = r.stdout.decode("utf-8", "replace")
        vals = log_values(log)
        exp = want if want is not None else vals.get("ccwd")
        got = vals.get("parindent")
        ok = got is not None and got == exp
        print(f"  [{'OK' if ok else 'FAIL'}]  {desc}：\\parindent = {got}（应为 {exp}）")
        fails += not ok
    return fails


def main():
    fails = 0
    with tempfile.TemporaryDirectory() as d:
        fails += check_space(d)
        fails += check_size(d)
        fails += check_ziju(d)
        fails += check_ltj(d)
        fails += check_punct(d)
        fails += check_preload(d)
        fails += check_indent(d)
    print()
    if fails:
        print(f"ctex 选项：{fails} 项失败")
        return 1
    print("ctex 选项：全部通过")
    return 0


if __name__ == "__main__":
    sys.exit(main())
