#!/usr/bin/env python3
"""中西文字体分流自校验（ctex 兼容路线 C2）。

横排分支里，汉字、假名、全角符号、中文标点要用中文字体，西文字母、数字、
数学公式用西文字体。像素回归看不出「用错了哪款字体」，本测试直接看每个
字形用的字体：编译时在 pre_shipout_filter 里遍历整页，把每个字形的
「字符 → 字体文件名」写进日志，再逐条断言。

覆盖：
1. 正文、\\mbox、标题、页眉里的汉字与中文标点（含 “” 这类通用区标点）用中文字体，
   字母、数字、数学用西文字体；
2. 中文字体族跟随 \\rmfamily / \\sffamily / \\ttfamily、\\bfseries、\\itshape，
   \\songti \\heiti \\kaishu \\fangsong、\\CJKfamily 在组内切换、出组恢复；
3. \\setCJKmainfont、\\newCJKfontfamily、\\CJKfontspec 生效；
4. 兼容旧文档：没显式设中文字体、主字体本身是中文字体时沿用主字体；
   显式给 fontset 时改用字体集。

需要 Fandol 字体（TeX Live 的 fandol 包）与 TW-Kai（scripts/download_test_fonts.sh）。

用法：
    python3 test/cjkfont_test.py
"""

import os
import re
import subprocess
import sys
import tempfile

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FONTS_DIR = os.path.join(REPO_ROOT, "test", "fonts")

# 每页每个字形：GLYPH <码位> <字体文件名>
DUMP_LUA = r"""
local GLYPH, HLIST, VLIST = node.id('glyph'), node.id('hlist'), node.id('vlist')
local function walk(n)
  while n do
    if n.id == GLYPH then
      local f = font.getfont(n.font)
      local name = f and (f.filename or f.name) or '?'
      name = name:gsub('^.*[/\\]', '')
      texio.write_nl('log', string.format('GLYPH %04X %s', n.char, name))
    elseif n.id == HLIST or n.id == VLIST then
      walk(n.head)
    end
    n = n.next
  end
end
luatexbase.add_to_callback('pre_shipout_filter',
  function(b) walk(b.head) return true end, 'cjkfont-test')
"""
DUMP = r"\directlua{dofile('dump.lua')}"

MAIN_DOC = r"""
\documentclass{article}
\usepackage[heading]{luatex-cn}
\newCJKfontfamily\mykai{FandolKai-Regular.otf}
\pagestyle{headings}
DUMP
\begin{document}
\section{标题Ab}
甲A1“乙”，$x$丙。\mbox{丁B}
{\bfseries 戊C}{\itshape 己D}{\sffamily 庚E}{\ttfamily 辛F}
{\songti 子}{\heiti 丑}{\kaishu 寅}{\fangsong 卯}
{\CJKfamily{zhhei}辰}巳 {\mykai 午} {\CJKfontspec{FandolFang-Regular.otf}未}
\clearpage
\end{document}
"""

# (说明, 码位, 期望字体文件名的子串)；每个码位在文档里只出现一次（标题除外）
MAIN_EXPECT = [
    ("正文汉字 → 宋体", "甲", "FandolSong-Regular"),
    ("拉丁字母 → 西文字体", "A", "lmroman"),
    ("数字 → 西文字体", "1", "lmroman"),
    ("“” 通用区中文标点 → 中文字体", "“", "FandolSong-Regular"),
    ("全角逗号 → 中文字体", "，", "FandolSong-Regular"),
    ("数学 → 数学字体", "x", None),  # 下方单独断言：不是 Fandol
    ("\\mbox 里的汉字", "丁", "FandolSong-Regular"),
    ("\\mbox 里的字母", "B", "lmroman"),
    ("\\bfseries → 宋体粗体", "戊", "FandolSong-Bold"),
    ("\\itshape → 楷体（fandol 的 ItalicFont）", "己", "FandolKai-Regular"),
    ("\\sffamily → 黑体", "庚", "FandolHei-Regular"),
    ("\\ttfamily → 仿宋", "辛", "FandolFang-Regular"),
    ("\\songti", "子", "FandolSong-Regular"),
    ("\\heiti", "丑", "FandolHei-Regular"),
    ("\\kaishu", "寅", "FandolKai-Regular"),
    ("\\fangsong", "卯", "FandolFang-Regular"),
    ("\\CJKfamily{zhhei} 组内", "辰", "FandolHei-Regular"),
    ("出组恢复宋体", "巳", "FandolSong-Regular"),
    ("\\newCJKfontfamily", "午", "FandolKai-Regular"),
    ("\\CJKfontspec", "未", "FandolFang-Regular"),
]

# 旧文档：主字体就是中文字体（TW-Kai），没显式设中文字体 → 沿用主字体
LEGACY_DOC = r"""
\documentclass{article}
\usepackage{luatex-cn}
\setmainfont{TW-Kai-98_1.ttf}
DUMP
\begin{document}
甲“乙”，A
\clearpage
\end{document}
"""
LEGACY_EXPECT = [
    ("主字体自带汉字：汉字沿用主字体", "甲", "TW-Kai"),
    ("主字体自带汉字：中文标点沿用主字体", "，", "TW-Kai"),
]

# 显式 fontset：即使主字体自带汉字，也用字体集
EXPLICIT_DOC = LEGACY_DOC.replace(r"\usepackage{luatex-cn}",
                                  r"\usepackage[fontset=fandol]{luatex-cn}")
EXPLICIT_EXPECT = [
    ("显式 fontset=fandol：汉字用字体集", "甲", "FandolSong-Regular"),
    ("显式 fontset=fandol：字母仍用主字体", "A", "TW-Kai"),
]

# \setCJKmainfont 显式指定
SETCJK_DOC = r"""
\documentclass{article}
\usepackage{luatex-cn}
\setCJKmainfont{TW-Kai-98_1.ttf}
DUMP
\begin{document}
甲A
\clearpage
\end{document}
"""
SETCJK_EXPECT = [
    ("\\setCJKmainfont：汉字用指定字体", "甲", "TW-Kai"),
    ("\\setCJKmainfont：字母不受影响", "A", "lmroman10-regular"),
]

# 分区备用字体（luatexja AlternateFont / ctex declarecharrange）
ALT_DOC = r"""
\documentclass{article}
\usepackage[fontset=none]{luatex-cn}
\setCJKmainfont{FandolSong-Regular.otf}[ItalicFont = FandolKai-Regular.otf]
\ctexset{declarecharrange = { {Tian}{`天}, {Di}{`地 -> `地} }}
\setCJKmainfont{FandolHei-Regular.otf}[Tian, ItalicFont = FandolFang-Regular.otf]
\setCJKsansfont{FandolSong-Regular.otf}[
  Di = {FandolKai-Regular.otf},
  AlternateFont = { {`宇, `宙} {FandolHei-Regular.otf} {Color=00FF00} }]
DUMP
\begin{document}
天玄{\itshape 天黄}{\sffamily 地宇宙洪}
{\ctexset{clearalternatefont}天日}
{\ctexset{clearalternatefont}\ctexset{resetalternatefont}天月}
\clearpage
\end{document}
"""
ALT_EXPECT = [
    ("区间名单独出现：该区间用这款字体", "天", None),  # 见下方逐处检查
    ("区间外的字用主字体", "玄", "FandolSong"),
    ("备用字体同样有斜体（ItalicFont）", "黄", "FandolKai"),
    ("区间名 = {字体}", "地", "FandolKai"),
    ("AlternateFont = {{区间}{字体}{选项}}", "宇", "FandolHei"),
    ("AlternateFont 多个码位", "宙", "FandolHei"),
    ("sffamily 区间外", "洪", "FandolSong"),
    ("clearalternatefont 后区间外不受影响", "日", "FandolSong"),
    ("resetalternatefont 后区间外不受影响", "月", "FandolSong"),
]


# luatexja-fontspec 写法的文档，只在 \documentclass 前加一行（C6）
LTJ_DOC = r"""
\RequirePackage{luatex-cn}
\documentclass{article}
\usepackage{luatexja-fontspec}
\setmainjfont[BoldFont=FandolSong-Bold.otf, JFM=ujis, YokoFeatures={Color=0000FF},
  AltFont={{Range={`丁}, Font=FandolKai-Regular.otf}}]{FandolSong-Regular.otf}
\setsansjfont{FandolHei-Regular.otf}
\newjfontfamily\fang{FandolFang-Regular.otf}
DUMP
\begin{document}
甲A丁\textbf{乙}{\gtfamily 丙}{\sffamily 戊}{\gtfamily\mcfamily 己}{\fang 庚}
{\jfontspec{FandolKai-Regular.otf}辛}
\clearpage
\end{document}
"""
LTJ_EXPECT = [
    ("\\setmainjfont：汉字", "甲", "FandolSong-Regular"),
    ("\\setmainjfont：字母仍用西文字体", "A", "lmroman"),
    ("AltFont 的 Range / Font", "丁", "FandolKai"),
    ("BoldFont", "乙", "FandolSong-Bold"),
    ("\\gtfamily → \\setsansjfont 的字体", "丙", "FandolHei"),
    ("\\sffamily 同样跟随", "戊", "FandolHei"),
    ("\\mcfamily 换回", "己", "FandolSong-Regular"),
    ("\\newjfontfamily", "庚", "FandolFang"),
    ("\\jfontspec", "辛", "FandolKai"),
]

def compile_doc(src, workdir, name):
    path = os.path.join(workdir, name + ".tex")
    with open(path, "w", encoding="utf-8") as f:
        f.write(src.replace("DUMP", DUMP))
    with open(os.path.join(workdir, "dump.lua"), "w", encoding="utf-8") as f:
        f.write(DUMP_LUA)
    env = dict(os.environ, OSFONTDIR=FONTS_DIR)
    subprocess.run(["lualatex", "-interaction=nonstopmode", name + ".tex"],
                   cwd=workdir, env=env, stdout=subprocess.DEVNULL,
                   stderr=subprocess.DEVNULL, timeout=300)
    with open(os.path.join(workdir, name + ".log"), encoding="utf-8",
              errors="replace") as f:
        log = f.read()
    errors = re.findall(r"^! (.*)$", log, re.MULTILINE)
    glyphs = {}
    for code, fname in re.findall(r"^GLYPH ([0-9A-F]+) (\S+)", log, re.MULTILINE):
        glyphs.setdefault(chr(int(code, 16)), []).append(fname)
    return errors, glyphs


def check(title, doc, expect, workdir, name):
    errors, glyphs = compile_doc(doc, workdir, name)
    fails = 0
    print(f"\n{title}")
    if errors:
        print(f"  [FAIL] 编译错误：{errors[0]}")
        return 1
    for desc, ch, want in expect:
        got = glyphs.get(ch)
        if not got:
            ok, shown = False, "页面上找不到这个字"
        elif want is None:
            ok = all("andol" not in g for g in got)
            shown = ", ".join(sorted(set(got)))
        else:
            ok = all(want.lower() in g.lower() for g in got)
            shown = ", ".join(sorted(set(got)))
        print(f"  [{'OK' if ok else 'FAIL'}]  {desc}：{ch} → {shown}")
        fails += not ok
    return fails


def main():
    fails = 0
    with tempfile.TemporaryDirectory() as d:
        fails += check("默认（按平台选字体集，Linux = fandol）", MAIN_DOC,
                       MAIN_EXPECT, d, "main")
        # 页眉里的「标题」也要用中文字体（\slshape 下退回直立宋体）
        _, glyphs = compile_doc(MAIN_DOC, d, "main")
        head = glyphs.get("标", [])
        ok = len(head) >= 2 and all("Fandol" in g for g in head)
        print(f"  [{'OK' if ok else 'FAIL'}]  标题与页眉里的汉字：标 → "
              f"{', '.join(sorted(set(head)))}（{len(head)} 处）")
        fails += not ok
        fails += check("旧文档：主字体是中文字体", LEGACY_DOC, LEGACY_EXPECT, d, "legacy")
        fails += check("显式 fontset", EXPLICIT_DOC, EXPLICIT_EXPECT, d, "explicit")
        fails += check("\\setCJKmainfont", SETCJK_DOC, SETCJK_EXPECT, d, "setcjk")
        fails += check("luatexja-fontspec 写法（加一行）", LTJ_DOC, LTJ_EXPECT, d, "ltj")
        fails += check("分区备用字体", ALT_DOC,
                       [e for e in ALT_EXPECT if e[2] is not None], d, "alt")
        # 「天」出现四次，按顺序：正文 / 斜体 / clear 后 / reset 后
        _, glyphs = compile_doc(ALT_DOC, d, "alt")
        got = glyphs.get("天", [])
        want = ["FandolHei", "FandolFang", "FandolSong", "FandolHei"]
        ok = len(got) == 4 and all(w in g for w, g in zip(want, got))
        print(f"  [{'OK' if ok else 'FAIL'}]  天：正文 / 斜体 / clear 后 / reset 后 → "
              f"{', '.join(got)}（应为 {', '.join(want)}）")
        fails += not ok
    print()
    if fails:
        print(f"中西文字体分流：{fails} 项失败")
        return 1
    print("中西文字体分流：全部通过")
    return 0


if __name__ == "__main__":
    sys.exit(main())
