#!/usr/bin/env python3
"""真实 ctex 文档对照：同一份文档用 ctex + XeLaTeX 与「加一行」的 luatex-cn +
LuaLaTeX 各编一遍，比较错误、缺字、页数、警告，并按页出差异分数。

文档按固定 commit 从 GitHub 浅克隆到 test/ctex_realdoc/（不入库）：
  lshort-zh-cn   CTeX-org/lshort-zh-cn   一份不太短的 LaTeX2ε 介绍（ctex 宏包，138 页）
  ustcthesis     ustctug/ustcthesis      中国科学技术大学学位论文模板（ctexbook）
  fduthesis      stone-zeng/fduthesis    复旦大学学位论文模板（调 ctex 的 expl3 内部接口）

用法：
  python3 test/ctex_realdoc_test.py              # 全部
  python3 test/ctex_realdoc_test.py ustc         # 名字含这些子串的
  python3 test/ctex_realdoc_test.py --pages      # 另出逐页差异（需 pdftoppm、Pillow、poppler-data）

只报告、不失败。需要 latexmk；模板依赖较多宏包（cm-unicode、gbt7714、stix2-otf、
xits、biblatex 等），缺了 XeLaTeX 侧也会报错——先看 XeLaTeX 列是否 0 错误。
"""
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CACHE = ROOT / "test" / "ctex_realdoc"

DOCS = [
    # 名称, 仓库, commit, 文档目录（仓库内）, 主文件
    ("lshort", "CTeX-org/lshort-zh-cn", "3b6fbb2f88f81eb12a405db0988e53702cac10ee",
     "src", "lshort-zh-cn.tex"),
    ("ustc", "ustctug/ustcthesis", "6e442dca24e755aee15d6daa13c10d2ff5067276",
     ".", "main.tex"),
    ("fdu", "stone-zeng/fduthesis", "af18bb38a6d937e9734e9b9cf19daccd45ba4061",
     "docs", "main.tex"),
]

ERROR_RE = re.compile(r"^(?:\S+:\d+: |! )", re.M)


def fetch(name, repo, commit):
    dest = CACHE / "src" / name
    if (dest / ".git").exists():
        head = subprocess.run(["git", "-C", str(dest), "rev-parse", "HEAD"],
                              capture_output=True, text=True).stdout.strip()
        if head == commit:
            return dest
        shutil.rmtree(dest)
    dest.mkdir(parents=True, exist_ok=True)
    run = lambda *a: subprocess.run(["git", "-C", str(dest), *a], check=True,
                                    capture_output=True)
    run("init", "-q")
    run("remote", "add", "origin", f"https://github.com/{repo}.git")
    run("fetch", "-q", "--depth", "1", "origin", commit)
    run("checkout", "-q", "FETCH_HEAD")
    return dest


def preload(main):
    """在第一个 \\documentclass 前插一行 \\RequirePackage{luatex-cn}。"""
    s = main.read_text(encoding="utf-8")
    m = re.search(r"^[ \t]*\\documentclass", s, re.M)
    main.write_text(s[:m.start()] + "\\RequirePackage{luatex-cn}\n" + s[m.start():],
                    encoding="utf-8")


def build(name, src, main, mode):
    work = CACHE / "work" / name / mode
    if work.exists():
        shutil.rmtree(work)
    shutil.copytree(src, work, ignore=shutil.ignore_patterns(".git"))
    env = dict(os.environ)
    if mode == "lua":
        preload(work / main)
        env["TEXINPUTS"] = f"{ROOT}/tex//:"
        env["LUAINPUTS"] = f"{ROOT}/tex//:"
        env["OSFONTDIR"] = f"{ROOT}/test/fonts"
    engine = "-xelatex" if mode == "xe" else "-lualatex"
    subprocess.run(["latexmk", "-norc", engine, "-f", "-interaction=nonstopmode",
                    "-file-line-error", main], cwd=work, env=env,
                   capture_output=True, timeout=1800)
    base = work / Path(main).stem
    log = base.with_suffix(".log").read_text(encoding="utf-8", errors="replace") \
        if base.with_suffix(".log").exists() else ""
    pdf = base.with_suffix(".pdf")
    pages = None
    if pdf.exists():
        info = subprocess.run(["pdfinfo", str(pdf)], capture_output=True, text=True).stdout
        m = re.search(r"^Pages:\s+(\d+)", info, re.M)
        pages = int(m.group(1)) if m else None
    warns = set()
    for w in re.findall(r"^.*Warning: .*$", log, re.M):
        w = re.sub(r"on input line \d+", "", w)
        warns.add(re.sub(r"[\d.]+pt", "", w).strip())
    return {
        "pdf": pdf if pdf.exists() else None,
        "pages": pages,
        "errors": len(ERROR_RE.findall(log)),
        "missing": log.count("Missing character"),
        "overfull": log.count("Overfull"),
        "warnings": warns,
    }


def page_diff(a, b):
    from PIL import Image, ImageChops
    import tempfile
    tmp = Path(tempfile.mkdtemp())
    for tag, pdf in (("a", a), ("b", b)):
        subprocess.run(["pdftoppm", "-r", "50", "-png", str(pdf), str(tmp / tag)],
                       check=True, capture_output=True)
    xs = sorted(tmp.glob("a-*.png"))
    ys = sorted(tmp.glob("b-*.png"))
    out = []
    for i, (x, y) in enumerate(zip(xs, ys), 1):
        A = Image.open(x).convert("L")
        B = Image.open(y).convert("L").resize(A.size)
        d = ImageChops.difference(A, B).point(lambda v: 255 if v > 60 else 0)
        out.append((i, d.histogram()[255] / (A.width * A.height)))
    shutil.rmtree(tmp)
    return out


def main(argv):
    pages = "--pages" in argv
    names = [a for a in argv if not a.startswith("--")]
    rows = []
    for name, repo, commit, sub, mainfile in DOCS:
        if names and not any(n in name for n in names):
            continue
        print(f"… {name}", flush=True)
        src = fetch(name, repo, commit) / sub
        xe = build(name, src, mainfile, "xe")
        lua = build(name, src, mainfile, "lua")
        rows.append((name, xe, lua))
        only_lua = sorted(lua["warnings"] - xe["warnings"])
        if only_lua:
            print("  只在 luatex-cn 出现的警告：")
            for w in only_lua[:10]:
                print("    " + w)
        if pages and xe["pdf"] and lua["pdf"]:
            diffs = page_diff(xe["pdf"], lua["pdf"])
            same = sum(1 for _, s in diffs if s < 0.002)
            top = sorted(diffs, key=lambda t: -t[1])[:8]
            print(f"  逐页：{same}/{len(diffs)} 页基本相同；差异最大："
                  + "，".join(f"p{i} {s * 100:.1f}%" for i, s in top))

    print()
    print("| 文档 | 页数 xe / lua | 错误 xe / lua | 缺字 xe / lua | Overfull xe / lua |")
    print("|---|---|---|---|---|")
    for name, xe, lua in rows:
        print(f"| {name} | {xe['pages']} / {lua['pages']} | {xe['errors']} / {lua['errors']}"
              f" | {xe['missing']} / {lua['missing']} | {xe['overfull']} / {lua['overfull']} |")


if __name__ == "__main__":
    main(sys.argv[1:])
