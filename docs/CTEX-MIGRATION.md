# 从 ctex 迁移到 luatex-cn

写给已经在用 ctex（XeLaTeX 或 LuaLaTeX）排中文文档的人。luatex-cn 自己实现了
ctex 的用户接口：同名的宏包选项、`\ctexset` 键和命令，不依赖 ctex.sty，中文由
luatex-cn 的横排管道按 W3C《中文排版需求》（clreq）排版。

完整示例：[示例/现代横排·ctex迁移/迁移示例.tex](../示例/现代横排·ctex迁移/迁移示例.tex)
（[PDF](../示例/现代横排·ctex迁移/迁移示例.pdf)）。实现细节与测试进度见
[CTEX-COMPAT.md](CTEX-COMPAT.md)。

## 一、两种迁移方式

### 1. 只加一行（推荐）

文档一字不改，在 `\documentclass` 前面加一行，改用 `lualatex` 编译：

```latex
\RequirePackage{luatex-cn}          % 只加这一行
\documentclass[zihao=-4]{ctexart}   % 下面照旧
\ctexset{section/format += \centering}
\begin{document}
……
\end{document}
```

之后文档里的 `ctexart` / `ctexrep` / `ctexbook` / `ctexbeamer`、`\usepackage{ctex}`，
以及论文模板在类文件里载入的 ctex，都改由 luatex-cn 处理。`\@ifclassloaded{ctexart}`、
`\@ifpackageloaded{ctex}` 仍然为真，模板照常走 ctex 分支。已验证 thuthesis、pkuthss、
elegantbook、ustcthesis、fduthesis 五个模板和 lshort-zh-cn（一份不太短的 LaTeX2ε 介绍）可以编译，
后三份与 ctex + XeLaTeX 的结果逐页对照过（`test/ctex_realdoc_test.py`）。

这一行也可以带选项，比如 `\RequirePackage[fontset=fandol]{luatex-cn}`；
文档自己给 ctex 的选项写在后面，同名时以文档的为准。

### 2. 改导入行

愿意改文档的话，也可以直接写 luatex-cn：

| 原来 | 改为 |
|---|---|
| `\usepackage[选项]{ctex}` | `\usepackage[选项]{luatex-cn}` |
| `\documentclass[选项]{ctexart}` | `\documentclass[选项]{article}` + `\usepackage[heading]{luatex-cn}` |
| `\documentclass[选项]{ctexrep}` | `\documentclass[选项]{report}` + `\usepackage[heading]{luatex-cn}` |
| `\documentclass[选项]{ctexbook}` | `\documentclass[选项]{book}` + `\usepackage[heading]{luatex-cn}` |

文档类选项里的 ctex 选项（如 `fontset=fandol`）照写，luatex-cn 会读到。

## 二、需要的宏包与字体

TeX Live / MiKTeX 完整安装都已具备。精简安装时需要：

- `fontspec`、`zhnumber`；
- `ctex` 宏集：只用其中独立的 `ctexheading.sty` 排章节标题，不载入 ctex.sty；
- 字体：`fontset` 不写时按平台选（Windows → windows，macOS → mac，其他 → fandol），
  fandol 需要 `fandol` 字体包。

## 三、兼容性一览

### 直接可用

| 类别 | 内容 |
|---|---|
| 文档类 | ctexart、ctexrep、ctexbook、ctexbeamer（底层为 article / report / book / beamer） |
| 宏包选项 | `fontset`（fandol、windows、mac、macnew、ubuntu、adobe、founder、none）、`zihao`、`linespread`、`heading`、`scheme`（chinese / plain）、`punct`、`space`、`autoindent`、`zhmap`、`today`、`fancyhdr`、`nofonts`、`nopunct`、`nospace`、`winfonts`、`adobefonts`、`GBK` 等 |
| `\ctexset` | 章节标题全部键（经 ctexheading）、名称（`contentsname` 等）、`today`、`punct`、`space`、`autoindent`、`zihao`、`linespread`、`declarecharrange`、`clearalternatefont`、`resetalternatefont` |
| 字体命令 | `\setCJKmainfont` / `sansfont` / `monofont`、`\setCJKfamilyfont`、`\CJKfamily`、`\newCJKfontfamily`、`\songti` `\heiti` `\kaishu` `\fangsong` `\lishu` `\youyuan`、`\defaultCJKfontfeatures`、分区备用字体 `AlternateFont` |
| 其他命令 | `\zihao`、`\ziju`、`\chinese`、`\zhnumber`、`\zhdigits`、`\CTEXnumber`、`\CTEXdigits`、`\today`、`\CTeX` |
| xeCJK 常用接口 | `\xeCJKsetup` 的 CJKspace、CJKglue、CJKecglue、AutoFakeBold、AutoFakeSlant（其余键警告一次）；`\CJK@family` |

ctex 自带的测试集（ctex-kit `ctex/test`）在两种方式下都能全部编译：改导入行
182 / 182，只加一行 185 / 185（含三个论文模板）。

### 近似处理

| 写法 | 实际效果 |
|---|---|
| `punct=CCT` | 按 quanjiao（clreq 全角式）排，警告一次 |
| `punct=hangmobanjiao` | 按 quanjiao 排：clreq 全角式的行末点号本来就缩成半字 |
| 改写 `\CJKglue` / `\CJKecglue` | 宏存在，模板可以改写，但不影响字距；字距请用 `\ltjsetparameter{kanjiskip=…, xkanjiskip=…}` 或 `\ziju{…}` |
| `\ccwd` | 取当前字号的 1em，不按字体实测 |

### 尚不支持

- 文档中途 `\ctexset{fontset=…}` 换字体集（导言区与包选项可用）；
- `\ctexset{linestretch=…}`；
- xeCJKfntef / CJKfntef 与 ctex 的 `fntef` 选项（着重号、专名号请用 luatex-cn
  自己的 `\着重`、`\专名`、`\书名号甲` 等行间标点命令，见 [Wiki 横排页](https://github.com/open-guji/luatex-cn/wiki/Horizontal)）；
- 只有 XeTeX 才有的功能，如 `\XeTeXinterchartoks`。

遇到不支持的写法，欢迎到 [Issues](https://github.com/open-guji/luatex-cn/issues) 报告。

## 四、排版效果与 ctex 的不同

同一份文档，luatex-cn 与 ctex + XeLaTeX 排出来的字形、字号、行距、标题格式相同，
但行内的细节按 clreq 处理，所以断行位置可能不同：

- **标点挤压**：相邻标点（如「。」」）自动从两个字宽缩到一个半；一行排不下时先
  压标点的空白，再压中西文间距，最后才拉开字距。
- **禁则更全**：行首不出现点号与结束括号，行尾不出现开始括号；数字串、单位、
  破折号、省略号不拆开。
- **段末孤字**：段落最后一行至少两个字（可带标点），由前一行借字。
- **中西文间距**：汉字与西文、数字之间留 1/4 字宽，可挤到 1/8、拉到 1/2。
  行内公式（`中$x$中`）、`\mbox` 等盒子按盒内首尾字符、半角括号与西文点号
  （`中(a)中`、`见 Fig.1,中`）同样加这个间距，与 ctex 在 LuaLaTeX 下一致；
  xeCJK 的间距是一个西文空格，略宽一些。
- **断行与分页**：上面几条让一部分段落的断行位置与 ctex 不同，个别段落会多出或
  少一行，分页随之前后错开几行。lshort-zh-cn（138 页）、ustcthesis、fduthesis
  三份文档的总页数与 ctex 相同。
- **默认版式**：与 ctex 相同，`\usepackage{luatex-cn}` 默认五号字、1.3 倍行距；
  文档类给了 10pt / 12pt 时按类的字号。

想更接近 xeCJK 的排法，可以在导言区关掉部分规则：

```latex
\horiSetup{
  adjacent-punct = natural,   % 相邻标点不缩减
  orphan-char    = false,     % 不避免段末孤字
  kinsoku-level  = basic,     % 禁则：basic（默认）、gb、strict、none
}
```

只想要 luatex-cn 横排、完全不要 ctex 的版式（不改字号行距、标题与名称），用
`\usepackage[scheme=plain]{luatex-cn}`，或者直接 `\usepackage{luatex-cn-hori}`。

## 五、luatexja 文档

用 luatexja 排中文的文档同样可以加那一行：`luatexja`、`luatexja-fontspec`、
`luatexja-preset` 会换成 luatex-cn（相当于 `scheme=plain`，不改字号、行距、标题）。
`\setmainjfont`、`\newjfontfamily`、`\jfontspec`、`\ltjsetparameter` 的
kanjiskip / xkanjiskip / autospacing / autoxspacing 等常用接口可以直接用；
JFM、`\jfont` 等日文专有功能不支持，相关设置会被忽略。
