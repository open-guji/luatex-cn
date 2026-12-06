#!/usr/bin/env python3
"""ctex 兼容性测试：用 ctex 自己的测试集检验 luatex-cn 的 ctex 兼容层。

目标（路线图 C0）：现有 ctex 文档只改导入行就能用 lualatex 编译。
ctex 仓库（CTeX-org/ctex-kit，ctex/test）的每个 l3build 测试 .lvt 都是一份
真实的 ctex 文档，正好当兼容性测试集：

1. 按固定 commit 下载测试文件（LPPL，不拷进本仓库，同测试字体的做法）；
2. 按固定规则改写导入行：
       \\usepackage[...]{ctex}           → \\usepackage[...]{luatex-cn}
       \\documentclass[...]{ctexart}     → \\documentclass[...]{article}
                                           \\usepackage[heading]{luatex-cn}
       ctexrep / ctexbook / ctexbeamer  → report / book / beamer（同上）
3. 用 lualatex 编译，打印通过表。

每个用例的结果分三层：
- 编译：PASS（0 个 TeX 错误）/ FAIL（有错误，给出第一个）/ SKIP（不适用，
  如直接测 ctex 内部宏包 ctexhook、ctexpatch 的用例）。这是主指标。
- 日志：把 l3build 写进日志的 \\TEST 块与 ctex 的期望结果 .tlg 逐块比较，
  给出「相同块数 / 总块数」。有 LuaTeX 专用的 .luatex.tlg 时两份都比，块与
  任一份相同即算（ctex 在 LuaTeX 下有些功能没做，如 punct，XeTeX 的 .tlg
  才是该有的结果）。盒子日志里的胶与罚分必然不同，名称、中文数字、
  日期这类与排版引擎无关的块应当相同。
- 缺字：日志里 "Missing character" 的个数。中西文字体分流（C2）之前，
  横排分支不会自动选中文字体，汉字都会缺字。

另外检查改写后的文档确实没有载入 ctex.sty 或 luatexja（否则就不是在测我们）。

用法：
    python3 test/ctex_compat_test.py                 # 全部用例
    python3 test/ctex_compat_test.py names zhnumber  # 只跑名字含这些子串的
    python3 test/ctex_compat_test.py --json out.json # 另存机读结果
    python3 test/ctex_compat_test.py --min-pass 20   # 通过数低于 20 时返回 1

默认只报告、不失败（CI 先只看进度）；--min-pass 用来在达到里程碑后防倒退。
需要 git（下载测试）、lualatex，以及 TeX Live 里的 ctex（只用其中可单独
载入的 ctexheading.sty 等）、zhnumber、l3build（regression-test.tex）。

仅用标准库。
"""

import argparse
import concurrent.futures
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# ctex-kit 固定版本（2026-12-06 的 master）。升级时改这里，并重跑记录起点。
CTEX_KIT_REPO = "https://github.com/CTeX-org/ctex-kit.git"
CTEX_KIT_COMMIT = "a296047e2770954e9ac7db9c945f8b3970c38a62"
CACHE_DIR = os.path.join(REPO_ROOT, "test", "ctex_compat", "ctex-kit")

# 直接测试 ctex 内部宏包或引擎机制的用例：不是「ctex 文档」，不适用
SKIP_REASONS = {
    "ctexhook": "测 ctex 内部宏包 ctexhook",
    "ctexpatch": "测 ctex 内部宏包 ctexpatch",
    "cjkfntef-luatex02": "测 ctexhook 与 CJKfntef",
    "fontsize04": "测 ctex 内部宏包 ctexsize",
    "fontsize05": "测 ctex 内部宏包 ctexsize",
    "zihao-sizes01": "测 ctex 内部宏包 ctexsize",
    "fontset-macnew01": "测 ctex 内部的 macOS 判断与 XeTeX 字形度量",
    "koma-script": "测 ctex 内部命令 \\ctex_parse_name:NN",
    "engine-option01": "测 ctex 的引擎文件机制（engine=ctextest）",
    "engine-option02": "测 ctex 的引擎文件机制（engine=doesnotexist）",
    # ctex 自己的 build.lua 也排除了这两个（cleveref 与新版 LaTeX 不兼容）
    "cleveref02": "ctex 上游也排除（cleveref 与新版 LaTeX 不兼容）",
    "cleveref03": "ctex 上游也排除（cleveref 与新版 LaTeX 不兼容）",
}
# 第三方文档类在类文件内部载入 ctex，改写文档的导入行无效（C5 再处理）
CONTRIB_REASON = "文档类内部载入 ctex，改导入行无效（路线图 C5）"

CLASS_MAP = {
    "ctexart": "article",
    "ctexrep": "report",
    "ctexbook": "book",
    "ctexbeamer": "beamer",
}

DOCCLASS_RE = re.compile(
    r"\\documentclass(\s*\[[^\]]*\])?\s*\{(ctexart|ctexrep|ctexbook|ctexbeamer)\}"
)
USEPKG_RE = re.compile(r"\\(usepackage|RequirePackage)(\s*\[[^\]]*\])?\s*\{ctex\}")

ERROR_RE = re.compile(r"^! (.*)$", re.MULTILINE)
MISSING_RE = re.compile(r"^Missing character: There is no", re.MULTILINE)
TEST_BLOCK_RE = re.compile(
    r"^={20,}\n(TEST \d+: .*?)\n={20,}\n(.*?)^={20,}$", re.MULTILINE | re.DOTALL
)


def fetch_ctex_tests():
    """按固定 commit 稀疏检出 ctex/test，已检出则直接用。返回 ctex/test 路径。"""
    test_dir = os.path.join(CACHE_DIR, "ctex", "test")
    stamp = os.path.join(CACHE_DIR, ".commit")
    if os.path.isdir(test_dir) and os.path.isfile(stamp):
        with open(stamp) as f:
            if f.read().strip() == CTEX_KIT_COMMIT:
                return test_dir
    shutil.rmtree(CACHE_DIR, ignore_errors=True)
    os.makedirs(CACHE_DIR)

    def git(*args):
        subprocess.run(["git", "-C", CACHE_DIR, *args], check=True,
                       stdout=subprocess.DEVNULL)

    print(f"下载 ctex 测试集 {CTEX_KIT_COMMIT[:10]} …", file=sys.stderr)
    git("init", "-q")
    git("remote", "add", "origin", CTEX_KIT_REPO)
    git("sparse-checkout", "set", "--no-cone", "/ctex/test")
    git("fetch", "-q", "--depth", "1", "--filter=blob:none", "origin",
        CTEX_KIT_COMMIT)
    git("checkout", "-q", "FETCH_HEAD")
    with open(stamp, "w") as f:
        f.write(CTEX_KIT_COMMIT + "\n")
    return test_dir


def rewrite(src):
    """把 ctex 文档改写成 luatex-cn 文档。返回 (新源码, 改写次数)。"""
    count = 0

    def doc_cls(m):
        nonlocal count
        count += 1
        opts = m.group(1) or ""
        return (f"\\documentclass{opts}{{{CLASS_MAP[m.group(2)]}}}"
                "\\usepackage[heading]{luatex-cn}")

    def use_pkg(m):
        nonlocal count
        count += 1
        return f"\\{m.group(1)}{m.group(2) or ''}{{luatex-cn}}"

    src = DOCCLASS_RE.sub(doc_cls, src)
    src = USEPKG_RE.sub(use_pkg, src)
    return src, count


def tlg_blocks(text):
    """取出 l3build 日志 / .tlg 里的 TEST 块：[(标题, 内容)]。"""
    return [(t.strip(), body.strip()) for t, body in TEST_BLOCK_RE.findall(text)]


def normalize_block(body):
    lines = []
    for line in body.splitlines():
        line = line.rstrip()
        # 行号与文件名随改写变化，与兼容性无关
        line = re.sub(r"^l\.\d+", "l. ...", line)
        line = re.sub(r"on line \d+", "on line ...", line)
        lines.append(line)
    return "\n".join(lines)


def expected_errors(errors, tlg_text):
    """我们的每个错误，ctex 在期望日志里也报了同样的消息（不计报错的包名）。"""
    def msg(line):
        return line.split("Error: ", 1)[-1].strip()
    want = {msg(e) for e in ERROR_RE.findall(tlg_text)}
    return bool(want) and all(msg(e) in want for e in errors)


def compare_log(log, tlg_text, alt_tlg_text=None):
    """返回 (相同块数, 期望块数)。块与 tlg_text 或 alt_tlg_text 任一相同即算。"""
    if tlg_text is None:
        return None
    got = dict(tlg_blocks(log))
    want = tlg_blocks(tlg_text)
    alt = dict(tlg_blocks(alt_tlg_text)) if alt_tlg_text else {}

    def same(title, body):
        if title not in got:
            return False
        g = normalize_block(got[title])
        return g == normalize_block(body) or (
            title in alt and g == normalize_block(alt[title]))
    return sum(1 for title, body in want if same(title, body)), len(want)


PRELOAD_RE = re.compile(r"^(\s*)\\documentclass", re.MULTILINE)


def rewrite_preload(src):
    """「加一行」模式：不改文档，只在 \\documentclass 前加 \\RequirePackage{luatex-cn}。"""
    src, n = PRELOAD_RE.subn(r"\\RequirePackage{luatex-cn}\n\1\\documentclass", src, count=1)
    return src, n


def run_one(name, lvt_path, test_dir, workroot, keep, preload=False):
    found = []
    for cand in (name + ".luatex.tlg", name + ".tlg"):
        p = os.path.join(os.path.dirname(lvt_path), cand)
        if os.path.isfile(p):
            with open(p, encoding="utf-8", errors="replace") as f:
                found.append(f.read())
    tlg = found[0] if found else None
    alt_tlg = found[1] if len(found) > 1 else None

    res = {"name": name, "status": None, "detail": "", "log_match": None,
           "missing_chars": 0}
    if name in SKIP_REASONS:
        res.update(status="SKIP", detail=SKIP_REASONS[name])
        return res
    contrib = os.path.basename(os.path.dirname(lvt_path)) == "testfiles-contrib"
    if contrib and not preload:
        res.update(status="SKIP", detail=CONTRIB_REASON)
        return res
    if contrib and not subprocess.run(["kpsewhich", name + ".cls"],
                                      capture_output=True).stdout.strip():
        # 论文模板（及其一长串依赖）不在 CI 的精简 TeX Live 里
        res.update(status="SKIP", detail=f"未安装模板 {name}.cls")
        return res

    # 个别用例是 GBK 编码：按字节原样保留，只改写 ASCII 的导入行
    with open(lvt_path, encoding="utf-8", errors="surrogateescape") as f:
        src, n = (rewrite_preload if preload else rewrite)(f.read())
    if n == 0:
        res.update(status="SKIP", detail="没有 ctex 导入行可改写")
        return res

    work = os.path.join(workroot, name)
    os.makedirs(work)
    support = os.path.join(test_dir, "support")
    for fn in os.listdir(support):
        # ctex 的选项配置（\keys_set:nn { ctex / option }）只对 ctex.sty 有意义
        if fn in ("ctexopts.cfg", "ctex-engine-ctextest.def"):
            continue
        shutil.copy(os.path.join(support, fn), work)
    with open(os.path.join(work, name + ".tex"), "w", encoding="utf-8",
              errors="surrogateescape") as f:
        f.write(src)

    # 与 l3build 相同：日志不折行，才能与 .tlg 逐行比较
    # 日期固定为 2016-05-20（l3build 的 SOURCE_DATE_EPOCH），\today 才可比
    env = dict(os.environ, max_print_line="9999",
               SOURCE_DATE_EPOCH="1463734800", FORCE_SOURCE_DATE="1")
    try:
        subprocess.run(
            ["lualatex", "-interaction=nonstopmode", name + ".tex"],
            cwd=work, env=env, stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL, timeout=300)
    except subprocess.TimeoutExpired:
        res.update(status="FAIL", detail="超时")
        return res
    log_path = os.path.join(work, name + ".log")
    if not os.path.isfile(log_path):
        res.update(status="FAIL", detail="没有生成日志")
        return res
    with open(log_path, encoding="utf-8", errors="replace") as f:
        log = f.read()

    errors = ERROR_RE.findall(log)
    res["missing_chars"] = len(MISSING_RE.findall(log))
    res["log_match"] = compare_log(log, tlg, alt_tlg)
    if re.search(r"[/(]ctex\.sty|luatexja\.sty", log):
        res.update(status="FAIL", detail="仍载入了 ctex.sty / luatexja")
    elif errors and tlg is not None and expected_errors(errors, tlg + (alt_tlg or "")):
        # 测错误处理的用例（如 ctexset-invalid01）：ctex 也报同样的错
        res.update(status="PASS", detail=f"{len(errors)} 个预期中的错误")
    elif errors:
        detail = errors[0]
        # 未定义命令：TeX 的上下文第一行以该命令结尾，取出来（如 \zihao）
        undef = sorted(set(re.findall(
            r"^! Undefined control sequence\.\n[^\n]*?(\\[^\s\\{}]+)\s*$",
            log, re.MULTILINE)))
        if undef:
            detail = "未定义 " + " ".join(undef)
        res.update(status="FAIL", detail=f"{len(errors)} 个错误：{detail}")
    elif "Emergency stop" in log:
        res.update(status="FAIL", detail="编译中断")
    else:
        res["status"] = "PASS"
    if not keep:
        shutil.rmtree(work, ignore_errors=True)
    return res


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("patterns", nargs="*", help="只跑名字含这些子串的用例")
    ap.add_argument("--json", help="把结果另存为 JSON")
    ap.add_argument("--keep", action="store_true",
                    help="保留编译目录（test/ctex_compat/work/）以便查看")
    ap.add_argument("--min-pass", type=int, default=None,
                    help="通过数低于此值时返回 1（防倒退）")
    ap.add_argument("-j", "--jobs", type=int, default=os.cpu_count() or 2)
    ap.add_argument("--preload", action="store_true",
                    help="「加一行」模式：文档不改，只在 \\documentclass 前加 "
                         "\\RequirePackage{luatex-cn}（ctex 文件由替身接管，含论文模板）")
    args = ap.parse_args()

    if shutil.which("lualatex") is None:
        sys.exit("找不到 lualatex")
    test_dir = fetch_ctex_tests()
    cases = []
    for sub in ("testfiles", "testfiles-contrib"):
        d = os.path.join(test_dir, sub)
        for fn in sorted(os.listdir(d)):
            if fn.endswith(".lvt"):
                name = fn[:-4]
                if not args.patterns or any(p in name for p in args.patterns):
                    cases.append((name, os.path.join(d, fn)))

    if args.keep:
        workroot = os.path.join(REPO_ROOT, "test", "ctex_compat", "work")
        shutil.rmtree(workroot, ignore_errors=True)
        os.makedirs(workroot)
    else:
        workroot = tempfile.mkdtemp(prefix="ctex-compat-")

    with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as ex:
        results = list(ex.map(
            lambda c: run_one(c[0], c[1], test_dir, workroot, args.keep,
                              args.preload), cases))
    if not args.keep:
        shutil.rmtree(workroot, ignore_errors=True)

    mode = "加一行模式" if args.preload else "改写导入行"
    print(f"ctex 兼容性测试（ctex-kit {CTEX_KIT_COMMIT[:10]}，lualatex，{mode}）\n")
    print("| 用例 | 编译 | 日志块相同 | 缺字 | 说明 |")
    print("|---|---|---|---|---|")
    for r in results:
        lm = r["log_match"]
        lm_s = f"{lm[0]}/{lm[1]}" if lm else "–"
        mc = str(r["missing_chars"]) if r["status"] != "SKIP" else "–"
        print(f"| {r['name']} | {r['status']} | {lm_s} | {mc} | {r['detail']} |")

    n_pass = sum(r["status"] == "PASS" for r in results)
    n_fail = sum(r["status"] == "FAIL" for r in results)
    n_skip = sum(r["status"] == "SKIP" for r in results)
    n_full = sum(1 for r in results if r["status"] == "PASS" and r["log_match"]
                 and r["log_match"][1] and r["log_match"][0] == r["log_match"][1])
    print(f"\n编译通过 {n_pass} / {n_pass + n_fail}（另有 {n_skip} 个不适用）；"
          f"其中日志块与 ctex 全部相同的 {n_full} 个")

    if args.json:
        with open(args.json, "w", encoding="utf-8") as f:
            json.dump({"commit": CTEX_KIT_COMMIT, "pass": n_pass,
                       "fail": n_fail, "skip": n_skip, "log_full_match": n_full,
                       "results": results}, f, ensure_ascii=False, indent=1)
    if args.min_pass is not None and n_pass < args.min_pass:
        print(f"通过数 {n_pass} 低于 --min-pass {args.min_pass}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
