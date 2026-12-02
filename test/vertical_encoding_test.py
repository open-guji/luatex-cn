#!/usr/bin/env python3
"""PDF 竖排编码（Identity-V）自校验测试（issue #226 第 3 步）。

中文字体以 /Identity-V 嵌入后，阅读器从「竖排原点」画字，引擎在出页前给每个
字形加了补偿量（fonts/luatex-cn-font-vertical.lua）。本测试按 PDF 规范算出每个
字形实际的画字原点，断言与关掉竖排编码（pdf-vertical=false）时逐字一致——
不依赖任何阅读器，也不依赖基线图像。另断言：
  * 默认所有中文字体都是 Identity-V；pdf-vertical=false / 竖排编码=否 时是 Identity-H；
  * 版心页码等引擎自己缩放的字体同样补偿（page.tex 的页码曾偏半格）。
若装了 pypdfium2（Chrome 的 PDF 引擎），再断言一列正文复制出来是一行。

用法：
    python3 test/vertical_encoding_test.py

依赖：lualatex；字体同回归测试（test/fonts/）；可选 pypdfium2。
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
# 正文 + 句读、夹注各种格高、版心缩放字体与拆页
CASES = ["judou.tex", "jiazhu-combo.tex", "page.tex"]
TOL = 0.05  # pt；横排编码下同一 TJ 里后续字的位置由 /W 取整推算，有 ~0.03pt 误差
# PDFium 取字：一列正文应连成一行
COLUMN_TEXT = {"judou.tex": "天地玄黄，宇宙洪荒。"}

# ---- PDF 解析（须以 objcompresslevel=0、compresslevel=0 编译）----
# 竖排编码下画字原点 = Tm 原点 − (W/2, 0.88 em)（PDF 默认 DW2 [880 −1000]），
# 再经 Tm 的线性部分变换（旋转的文字也成立）。横排编码下就是 Tm 原点；同一个
# TJ 里的后续字按 /W 与 TJ 调整量推进。

def pdf_objects(data):
    return {int(m.group(1)): m.group(2) for m in
            re.finditer(rb"(?:^|[\r\n])(\d+) 0 obj(.*?)endobj", data, re.S)}


def ref(body, key):
    m = re.search(rb"/" + key + rb"\s*(\d+) 0 R", body)
    return int(m.group(1)) if m else None


def width_array(objs, body):
    """CIDFont 的 /W → {gid: 宽（千分之一 em）}"""
    r = ref(body, b"W")
    if r:
        arr = objs[r]
    else:
        m = re.search(rb"/W\s*(\[.*\])", body, re.S)
        arr = m.group(1) if m else b""
    widths = {}
    toks = re.findall(rb"\[|\]|[-\d.]+", arr)
    i = 1
    while i < len(toks) - 1:
        start = int(toks[i])
        if toks[i + 1] == b"[":
            j = i + 2
            while toks[j] != b"]":
                widths[start + j - i - 2] = float(toks[j])
                j += 1
            i = j + 1
        else:
            for g in range(start, int(toks[i + 1]) + 1):
                widths[g] = float(toks[i + 2])
            i += 3
    return widths


def type0_fonts(objs):
    """字体对象号 → (是否竖排编码, /W)"""
    fonts = {}
    for num, body in objs.items():
        if b"/Type0" in body:
            m = re.search(rb"/DescendantFonts\s*\[\s*(\d+) 0 R", body)
            fonts[num] = (b"Identity-V" in body, width_array(objs, objs[int(m.group(1))]))
    return fonts


def page_streams(objs):
    """每页 (字体资源名 → 对象号, 内容流)"""
    pages = []
    for num, body in sorted(objs.items()):
        if not re.search(rb"/Type\s*/Page[^s]", body):
            continue
        res = {}
        r = ref(body, b"Resources")
        src = body
        if r:
            fm = ref(objs[r], b"Font")
            src = objs[fm] if fm else objs[r]
        for m in re.finditer(rb"/(F\d+)\s+(\d+) 0 R", src):
            res[m.group(1)] = int(m.group(2))
        contents = re.search(rb"/Contents\s*(\[[^\]]*\]|\d+ 0 R)", body).group(1)
        stream = b"".join(
            re.search(rb"stream\r?\n(.*?)endstream", objs[int(c)], re.S).group(1)
            for c in re.findall(rb"(\d+) 0 R", contents))
        pages.append((res, stream))
    return pages


def page_glyphs(res, stream, fonts):
    """[(gid, x, y)]：每个字形实际的画字原点"""
    out = []
    font, size, tm = None, 0.0, None
    for m in re.finditer(rb"/(F\d+)\s+([-\d.]+)\s+Tf|((?:[-\d.]+\s+){6})Tm"
                         rb"|\[([^\]]*)\]\s*TJ|<([0-9A-Fa-f]+)>\s*Tj", stream):
        if m.group(1):
            font, size = fonts.get(res.get(m.group(1))), float(m.group(2))
            continue
        if m.group(3):
            tm = [float(x) for x in m.group(3).split()]
            continue
        body = m.group(4) if m.group(4) is not None else b"<" + m.group(5) + b">"
        a, b, c, d, e, f = tm
        adv = 0.0
        for tok in re.findall(rb"<[0-9A-Fa-f]+>|[-\d.]+", body):
            if not tok.startswith(b"<"):
                adv -= float(tok) / 1000 * size
                continue
            hexs = tok[1:-1].decode()
            for k in range(0, len(hexs), 4):
                gid = int(hexs[k:k + 4], 16)
                w = (font[1].get(gid, 1000) if font else 1000) / 1000 * size
                if font and font[0]:
                    tx, ty = -w / 2, -0.88 * size
                    out.append((gid, e + a * tx + c * ty, f + b * tx + d * ty))
                else:
                    out.append((gid, e + a * adv, f + b * adv))
                    adv += w
    return out


def load(path):
    with open(path, "rb") as fh:
        objs = pdf_objects(fh.read())
    fonts = type0_fonts(objs)
    return [page_glyphs(res, s, fonts) for res, s in page_streams(objs)]


def compile_pdf(tmp, case, job, vertical):
    env = dict(os.environ)
    env["OSFONTDIR"] = FONTS_DIR
    env["TEXINPUTS"] = ".:" + BASIC_TEX + "//:" + os.path.join(REPO_ROOT, "tex") + "//:"
    env["LUAINPUTS"] = ".:" + os.path.join(REPO_ROOT, "tex") + "//:"
    lua = "pdf.setobjcompresslevel(0) pdf.setcompresslevel(0)"
    opt = "" if vertical else \
        "\\PassOptionsToPackage{pdf-vertical=false}{fonts/luatex-cn-font-autodetect}"
    cmd = "\\directlua{%s}%s\\input{%s}" % (lua, opt, case)
    # 编译两遍：第二遍读 .aux 后版心页码等才走到最终路径（page.tex 的页码
    # 用版心缩放字体，第一遍不出现）
    for _ in range(2):
        subprocess.run(["lualatex", "-interaction=nonstopmode", "-jobname=" + job, cmd],
                       cwd=tmp, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                       timeout=600)
    path = os.path.join(tmp, job + ".pdf")
    return path if os.path.exists(path) else None


def encodings(path):
    with open(path, "rb") as f:
        d = f.read()
    return re.findall(rb"/Type0[^>]*?/Encoding\s*/(Identity-[HV])", d) + \
        re.findall(rb"/Encoding\s*/(Identity-[HV])[^>]*?/Type0", d)


def compare(h_path, v_path):
    """返回不一致的描述列表"""
    H, V = load(h_path), load(v_path)
    errs = []
    if len(H) != len(V):
        return ["页数不同：%d vs %d" % (len(H), len(V))]
    for p, (h, v) in enumerate(zip(H, V)):
        if len(h) != len(v):
            errs.append("第 %d 页字形数不同：%d vs %d" % (p + 1, len(h), len(v)))
            continue
        for a, b in zip(h, v):
            if a[0] != b[0] or abs(a[1] - b[1]) > TOL or abs(a[2] - b[2]) > TOL:
                errs.append("第 %d 页字形 %d：横排编码 (%.3f, %.3f)，竖排编码 (%.3f, %.3f)"
                            % (p + 1, a[0], a[1], a[2], b[1], b[2]))
    return errs


def column_text_ok(path, expect):
    try:
        import pypdfium2
    except ImportError:
        return None
    doc = pypdfium2.PdfDocument(path)
    text = "".join(doc[i].get_textpage().get_text_range() for i in range(len(doc)))
    return expect in text


def check_option(tmp):
    """pdf-vertical=false / 竖排编码=否 关掉竖排编码"""
    errs = []
    for opt, want in [("", b"Identity-V"), ("pdf-vertical=false", b"Identity-H"),
                      ("竖排编码=否", b"Identity-H")]:
        src = ("\\documentclass[%s]{ltc-guji}\n\\begin{document}\n\\begin{正文}\n"
               "天地玄黄，宇宙洪荒。\n\\end{正文}\n\\end{document}\n" % opt)
        with open(os.path.join(tmp, "opt.tex"), "w", encoding="utf-8") as f:
            f.write(src)
        env = dict(os.environ)
        env["OSFONTDIR"] = FONTS_DIR
        env["TEXINPUTS"] = ".:" + os.path.join(REPO_ROOT, "tex") + "//:"
        env["LUAINPUTS"] = env["TEXINPUTS"]
        subprocess.run(["lualatex", "-interaction=nonstopmode",
                        "\\directlua{pdf.setobjcompresslevel(0)}\\input{opt.tex}"],
                       cwd=tmp, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                       timeout=600)
        path = os.path.join(tmp, "opt.pdf")
        encs = set(encodings(path)) if os.path.exists(path) else set()
        ok = encs == {want}
        print(("[OK] " if ok else "[FAIL] ") + "选项 [%s]：%s" % (opt or "默认", sorted(e.decode() for e in encs)))
        if not ok:
            errs.append("选项 [%s] 应得 %s，实得 %s" % (opt or "默认", want.decode(), sorted(encs)))
        if os.path.exists(path):
            os.remove(path)
    return errs


def main():
    failures = []
    with tempfile.TemporaryDirectory() as tmp:
        for case in CASES:
            shutil.copy(os.path.join(BASIC_TEX, case), tmp)
            h = compile_pdf(tmp, case, case[:-4] + "-H", vertical=False)
            v = compile_pdf(tmp, case, case[:-4] + "-V", vertical=True)
            if not h or not v:
                failures.append(case + "：编译失败")
                print("[FAIL] " + case + "：编译失败")
                continue
            for path, want in ((v, b"Identity-V"), (h, b"Identity-H")):
                encs = set(encodings(path))
                if encs != {want}:
                    failures.append("%s：中文字体编码应全为 %s，实得 %s"
                                    % (os.path.basename(path), want.decode(), sorted(encs)))
            errs = compare(h, v)
            n = sum(len(pg) for pg in load(v))
            if errs:
                failures += [case + "：" + e for e in errs[:10]]
            print(("[OK] " if not errs else "[FAIL] ")
                  + "%s：%d 个字形，竖排编码下画字位置与横排编码一致" % (case, n))
            if case in COLUMN_TEXT:
                r = column_text_ok(v, COLUMN_TEXT[case])
                if r is None:
                    print("[SKIP] %s：未装 pypdfium2，跳过按列取字检查" % case)
                elif not r:
                    failures.append("%s：PDFium 取字没有得到「%s」" % (case, COLUMN_TEXT[case]))
                    print("[FAIL] %s：PDFium 按列取字" % case)
                else:
                    print("[OK] %s：PDFium 取字得到「%s」" % (case, COLUMN_TEXT[case]))
        failures += check_option(tmp)
    if failures:
        print("\nPDF 竖排编码测试失败：")
        for x in failures:
            print("  - " + x)
        sys.exit(1)
    print("\nPDF 竖排编码测试全部通过。")


if __name__ == "__main__":
    main()
