# ctex 兼容层

目标：一份现有的 ctex 文档只改导入行，就能用 `lualatex` 编译，由 luatex-cn 的
clreq 横排管道排中文。luatex-cn 不依赖 ctex.sty（也就不载入 luatexja），
自己实现 ctex 的用户接口：同名包选项、同名 `\ctexset` 键、同名命令。

## 用法

```latex
% ctex 宏包形式
\usepackage[...]{ctex}         →  \usepackage[...]{luatex-cn}
% ctex 文档类形式（复用 LaTeX 标准类）
\documentclass[...]{ctexart}   →  \documentclass[...]{article}\usepackage[heading]{luatex-cn}
\documentclass[...]{ctexrep}   →  \documentclass[...]{report}\usepackage[heading]{luatex-cn}
\documentclass[...]{ctexbook}  →  \documentclass[...]{book}\usepackage[heading]{luatex-cn}
```

文档类选项里的 ctex 选项（如 `fontset=fandol`）照写即可，luatex-cn 会读到。

## 实现

| 文件 | 作用 |
|---|---|
| `tex/luatex-cn.sty` | 入口：登记 ctex 同名包选项，收集后交给兼容层 |
| `tex/ctex/luatex-cn-ctex.sty` | 兼容层：选项、`\ctexset` 键、名称、日期、数字、标题 |

- **标题**：`heading` 选项时载入 ctex 宏集里可单独使用的 `ctexheading.sty`，
  按 `scheme` 读入 ctex 的中文标题方案。方案文件会用到 ctex.sty 才有的几个
  内核变量（`\g__ctex_encoding_tl`、`\g__ctex_font_size_int`、
  `\l__ctex_line_spread_fp`、`\ctex_if_autoindent_touched:F`、`\ccwd`）和
  `today`、`autoindent` 两个 `\ctexset` 键，由兼容层提供。ctex 升级改了这些
  名字时，测试集的 heading 用例会报错。
- **`\ctexset`**：与 ctexheading 共用 `ctex` 键空间。取值与报错照搬 ctex，
  不加中文取值（`test/zh_value_test.py` 豁免该键空间）。
- **中文数字、日期**：依赖独立宏包 zhnumber（`\chinese`、`\zhnumber`、`\today`）。
- **未实现的选项与键**：接受，发一次警告，不报错。

## 测试：ctex 自己的测试集

```bash
python3 test/ctex_compat_test.py                 # 全部用例
python3 test/ctex_compat_test.py heading names   # 名字含这些子串的
python3 test/ctex_compat_test.py --keep          # 保留编译目录 test/ctex_compat/work/
```

按固定 commit 下载 [ctex-kit](https://github.com/CTeX-org/ctex-kit) 的
`ctex/test`（LPPL，不拷进本仓库），改写导入行后用 lualatex 编译。每个用例给出：

- **编译**：PASS / FAIL / SKIP（直接测 ctex 内部宏包的用例不适用）。主指标。
- **日志块相同**：l3build 写进日志的每个 `\TEST` 块与 ctex 的期望结果 `.tlg`
  比较。盒子日志必然不同；名称、中文数字、日期这类与引擎无关的块应当相同。
- **缺字**：中西文字体分流（C2）之前，横排分支不会自动选中文字体，汉字缺字。
  所以「能编译」暂时不等于「排出来对」。

CI 里只报告、不失败；达到里程碑后用 `--min-pass N` 防倒退。

## 进度

C0 + C1 完成时（ctex-kit `a296047e27`）：**能编译 150 / 184**，另有 13 个不适用；
日志块与 ctex 全部相同的 39 个。改动前为 4 / 184。

| 类别 | 通过 | 失败 | 不适用 | 失败原因 / 所属阶段 |
|---|---|---|---|---|
| 标题 heading | 53 | 1 | 0 | `\zihao`（C3） |
| 基础 basic 与其他常规文档 | 36 | 1 | 0 | `\songti`（C2）、`\zihao`（C3） |
| 名称、数字、日期 | 9 | 0 | 0 | |
| `\ctexset` | 8 | 0 | 0 | |
| 页眉 header / fancyhdr | 8 | 0 | 0 | |
| 目录 toc | 7 | 0 | 0 | |
| hyperref | 6 | 0 | 0 | |
| beamer | 3 | 0 | 0 | |
| 第三方宏包 | 4 | 1 | 2 | koma-script 调 ctex 内部命令 |
| 标点与间距 | 6 | 3 | 0 | `\ltjsetparameter`（C6）、`\setCJKfamilyfont`（C2） |
| 字号 fontsize / zihao | 8 | 14 | 3 | `\zihao`、`\ziju`（C3） |
| 字体 fonts | 1 | 14 | 1 | `\setCJKmainfont`、`\songti` 等（C2） |
| ctex 内部机制 | 1 | 0 | 4 | 不适用 |
| 论文模板（contrib） | 0 | 0 | 3 | 类文件内部载入 ctex（C5） |

能编译的 150 个里，没有缺字的 52 个（不含汉字或汉字只出现在日志里）。

## 尚未实现

| 功能 | 阶段 |
|---|---|
| 中西文字体分流、`fontset`、`\setCJKmainfont`、`\songti` 等 | C2 |
| `zihao`、`\zihao`、`linespread`、`\ziju`、`\ccwd` 实测 | C3 |
| `punct`、`space`、`CJKecglue` | C5 |
| thuthesis、pkuthss、elegantbook 等内部载入 ctex 的模板 | C5 |
| luatexja 用户命令 | C6 |
