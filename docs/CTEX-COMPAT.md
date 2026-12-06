# ctex 兼容层

目标：一份现有的 ctex 文档只改导入行，就能用 `lualatex` 编译，由 luatex-cn 的
clreq 横排管道排中文。luatex-cn 不依赖 ctex.sty（也就不载入 luatexja），
自己实现 ctex 的用户接口：同名包选项、同名 `\ctexset` 键、同名命令。

写给用户的迁移指南（兼容性一览、与 ctex 排版效果的差别）见
[CTEX-MIGRATION.md](CTEX-MIGRATION.md)；本文是实现与测试记录。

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

### 加一行（C4）：文档一字不改

```latex
\RequirePackage{luatex-cn}        % 只加这一行，放在 \documentclass 之前
\documentclass[zihao=-4]{ctexart}  % 下面照旧
\usepackage{...}
```

`\documentclass` 之前载入时，luatex-cn 只登记文件替换（LaTeX 的
`\declare@file@substitution`），真正的载入推迟到有人要 ctex 时：

| 文档里写的 | 实际读入 |
|---|---|
| `\usepackage[...]{ctex}` | `luatex-cn-ctex-shim.sty`：以 ctex 的名义登记，选项转交 luatex-cn |
| `\documentclass[...]{ctexart}` | `luatex-cn-ctexart.cls`：选项里 ctex 认识的交给 luatex-cn（加 `heading`），其余交给 article；`zihao=5/-4` 换成 10pt / 12pt（同 ctexart） |
| `ctexrep` / `ctexbook` / `ctexbeamer` | 同上，底层是 report / book / beamer |
| `\usepackage{luatexja}` / `luatexja-fontspec` / `luatexja-preset` | 替身：以 `scheme=plain` 载入 luatex-cn（同 luatexja，不改字号、行距、标题与名称） |
| 都没有 | `\begin{document}` 前自动载入 luatex-cn |

- 预载时的选项（`\RequirePackage[scheme=plain]{luatex-cn}`）与文档自己给 ctex
  的选项合并，文档的在后。
- `\@ifpackageloaded{ctex}`、`\@ifclassloaded{ctexart}` 为真，模板照常走 ctex 分支。
- 只为 XeLaTeX / luatexja 写的模板常直接调 xeCJK、luatexja 的命令：已提供
  `\xeCJKsetup`（CJKspace、CJKglue、CJKecglue、AutoFakeBold、AutoFakeSlant，
  其余键警告一次）、`\CJKglue` / `\CJKecglue`（同名宏，改它们暂不影响字距）、
  `\CJK@family`（当前中文字体的 NFSS 族名，同 ctex 的 LuaTeX 后端）、
  `\ltjdefcharrange` 与 `\ltjsetparameter{jacharrange}`、`\defaultCJKfontfeatures`。
- 测试：`python3 test/ctex_compat_test.py --preload` 用这种方式跑 ctex 测试集
  （只在第一个 `\documentclass` 前插一行，论文模板也跑）；
  `test/ctex_option_test.py` 断言各种写法下选项生效、ctexbook 的章标题是「第一章」。

## 实现

| 文件 | 作用 |
|---|---|
| `tex/luatex-cn.sty` | 入口：登记 ctex 同名包选项，收集后交给兼容层 |
| `tex/ctex/luatex-cn-ctex.sty` | 兼容层：选项、`\ctexset` 键、名称、日期、数字、标题 |
| `tex/ctex/luatex-cn-ctex-fontset.sty` | `fontset` 选项：各字体集的中文字体族，`\songti` 等 |
| `tex/hori/luatex-cn-hori-cjkfont.sty` / `.lua` | 中西文字体分流：`\setCJKmainfont` 系列、`\CJKfamily` |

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

### 中西文字体分流（C2）

- 中文字体族与西文字体族各自独立，命令与 xeCJK / luatexja-fontspec 同名：
  `\setCJKmainfont`、`\setCJKsansfont`、`\setCJKmonofont`、`\setCJKfamilyfont`、
  `\newCJKfontfamily`、`\CJKfamily`、`\CJKfontspec`、`\addCJKfontfeatures`、
  `\defaultCJKfontfeatures`、`\CJKrmdefault` 等。粗体、斜体、字号跟随 NFSS；
  中文字体族跟随 `\rmfamily` / `\sffamily` / `\ttfamily`。
- 做法同 luatexja：每次 `\selectfont` 算出当前中文字体的字体号写进属性；
  `hyphenate` 回调里把中文类字符的字形改用该字体。这一步早于 luaotfload 的
  整形，段落和 `\hbox` 都会经过，所以盒子、标题、页眉、目录里的中文也对。
- 中文类字符：汉字（含各扩展区）、假名、谚文、注音、CJK 符号与全角字符，
  以及共享标点表里的中文标点（含 “”‘’——…… 这些码位在通用区的）。
  西文自带的半角字面（- / · –）和 •（列表符号）不换。
- 字体族在第一次用到时才向 fontspec 申请，没用到的字体不载入。
- `fontset`：fandol、windows、mac（同 macnew）、ubuntu、adobe、founder、none；
  不给时按平台选（Windows → windows，macOS → mac，其余 → fandol），所选字体集
  没装时退回 fandol 并警告。
- **分区备用字体**（同 ctex 在 LuaLaTeX 下的 luatexja AlternateFont）：
  `\ctexset{declarecharrange = { {名}{区间}, ... }}` 声明区间（码位、`` `字 ``、
  `a->b`）；`\setCJKmainfont{字体}[名, 其他选项]` 让整条命令只为该区间定一款
  备用字体（主字体不变）；`名 = {字体}{选项}`、
  `AlternateFont = { {区间}{字体}{选项}, ... }`、`CharRange = {区间}` 同 ctex。
  字体空 = 主字体，`*` 换成主字体名。备用字体也跟随粗体、斜体、字号。
  `\ctexset{clearalternatefont / resetalternatefont = 族名}` 关掉 / 恢复，
  不给值时作用于当前中文字体族。
- **兼容旧的横排文档**：没显式设中文字体（`\setCJKmainfont`、`fontset=`）、而当前
  字体本身就是中文字体（含「一」）时不换字体。过去横排文档直接
  `\setmainfont{某中文字体}`，这样排出的结果不变。

### 汉字之间的空格（space）

- 源码里两个中文字符之间的空格（多是源码换行）默认丢掉，与 ctex 在 XeLaTeX 下
  （xeCJK）和 luatexja 的行为一致；中文与西文之间的空格保留，作西文词距。
- `space` / `space=true`、`\ctexset{space=true}` 保留空格；`space=auto`（默认）
  和 `space=false` 丢掉。对应横排原生选项 `\horiSetup{cjk-space=keep|remove}`
  （中文名 `汉字间空格=保留|删除`）。
- 只删字体空格（interword glue），`\hspace`、`~` 等显式间距不动。
- `test/ctex_option_test.py` 逐项断言 ctex 选项的版面效果。

### 字号与行距（C3）

- `zihao = 5 | -4 | false`：按号数重排 `\normalsize`、`\small` 等各级字号
  （五号 / 小四体系，各级号数与显示公式间距同 ctex 的 c5size / cs4size）。
  不给时中文方案取 5，`scheme=plain` 不动；文档类给了 `10pt`、`12pt` 等字号
  选项时也不动，与 ctex 相同。`c5size`、`cs4size` 是旧写法。
- `linespread = <倍数>`：不给时中文方案取 1.3。
- `\zihao{<号>}`：16 个号数（8 … 0、-0），字号按 word 体系（与 Word 一致，
  单位 bp），基线距 1.2 倍；未定义的号数报错。数学字号同 ctex 声明。
- `\ziju{<倍数>}`：两个中文字符之间加 倍数 × `\ccwd` 的字距，随字号换算、
  守组。横排管道把它加在汉字间的断点 glue 上，行内调整仍可伸缩。
- `\CTEXsetfont`：同 `\selectfont`，刷新 `\ccwd` 与字距。
- **对现有横排文档的影响**：`\usepackage{luatex-cn}` 的横排文档现在默认
  1.3 倍行距（ctex 的中文方案），文档类没给字号选项时正文为五号。要保持
  旧版面，写 `\usepackage[linespread=1]{luatex-cn}`，或直接载入
  `luatex-cn-hori`（不带 ctex 兼容层）。

### luatexja 参数命令（C6 起步）

- `\ltjsetparameter{kanjiskip = <glue>, xkanjiskip = <glue>}`：两个汉字之间、
  中文与西文之间的 glue，守组（同 luatexja）。kanjiskip 不替换标点旁的间距
  （那里由 clreq 标点挤压管，同 luatexja 有 JFM glue 处不插 kanjiskip）；
  xkanjiskip 在 clreq 中西间距开启时生效。其余键接受并警告一次。
- `\ltjgetparameter{kanjiskip | xkanjiskip}`：读回设定值；没设置时给 clreq
  默认（汉字间 0 + 0.05 字宽兜底拉伸，中西间 1/4 字宽、可挤到 1/8、拉到 1/2），
  与 ctex 的默认 ccglue 数值不同，版面也按 clreq 排。
- `\ctexset{experiment/CJKecglue = <glue>}`（旧写法 `CJKecglue`）即 xkanjiskip。
- 实现：TeX 端把 glue 登记到横排管道，属性里存序号，管道在插汉字间 / 中西间
  glue 时换成登记值（`luatex-cn-ctex-ltj.sty`、`pipeline.register_skip`）。

### 标点宽度方案（punct，C5）

| ctex 写法 | luatex-cn 横排键 | 效果 |
|---|---|---|
| `punct=quanjiao`（默认）、`hangmobanjiao` | `punct-width=full` | 全角式：标点占一个字，只在连排、行首行尾收回空白（clreq 原则） |
| `punct=banjiao` | `punct-width=half` | 半角式：所有标点（冒号也是）占半个字 |
| `punct=kaiming` | `punct-width=kaiming` | 开明式：句末点号。．！？全角，其余半角 |
| `punct=CCT` | `punct-width=full` | 按全角式排，警告一次 |
| `punct=plain`、`nopunct` | `style=none` | 不调整：用字体原本的字宽，连排也不缩减 |

- `\ctexset{punct=...}` 可在文档中途切换；从 plain 换回时恢复标点调整。
  未知取值报错，消息同 xeCJK。
- 中文键名 `标点宽度 = 全角 / 半角 / 开明`。规则在 `shared/luatex-cn-punct-squeeze.lua`
  （`width_mode_blank`），横排在 `hori-spacing.lua` 接线。
- 水平盒子（`\hbox`、`\mbox`、表格 l/c/r 单元格等）也走同一套字间规则
  （hpack_filter）：标点宽度、连排缩减、中西间距、汉字间空格。盒子不断行，
  行内调整与段末孤字不适用。ctex 的 punct-width01 用 `\hbox` 量宽度，
  quanjiao / banjiao / kaiming / plain 四项与 ctex（XeLaTeX）数值相同。

### luatexja 用户接口（C6）

用 luatexja 写的中文文档，加一行（见上）后 `luatexja*.sty` 换成替身；也可以
直接 `\usepackage[scheme=plain]{luatex-cn}`。提供的命令（`luatex-cn-ctex-ltj.sty`）：

| luatexja 写法 | 落到 |
|---|---|
| `\setmainjfont` / `\setsansjfont` / `\setmonojfont` | `\setCJKmainfont` 系列 |
| `\newjfontfamily`、`\newjfontface`、`\renewjfontfamily`、`\setjfontfamily`、`\providejfontfamily` | `\newCJKfontfamily` |
| `\jfontspec`、`\addjfontfeature(s)`、`\defaultjfontfeatures` | `\CJKfontspec`、`\addCJKfontfeatures`、`\defaultCJKfontfeatures` |
| `\mcfamily` / `\gtfamily` | 中文衬线（rm）/ 无衬线（sf）字体族 |
| 字体选项 `AltFont = {{Range=..., Font=..., 特性}}` | 分区备用字体（区间写法 `"4E00-"9FFF`） |
| 字体选项 `YokoFeatures` | 直接并入字体特性；`JFM`、`JFMVar`、`TateFeatures`、`TateFont`、`NoEmbed` 忽略 |
| `\ltjsetparameter{kanjiskip, xkanjiskip, autospacing, autoxspacing, jacharrange}` | 横排管道的汉字间 / 中西间 glue（守组）；关掉 autospacing 再打开时恢复先前的设定值 |
| `\ltjgetparameter`、`\ltjdefcharrange` | 同名 |

其余 `\ltjsetparameter` 键接受并警告一次。日文专有的 JFM、假名、竖排机制不在范围内。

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
  比较（有 `.luatex.tlg` 时与它和 XeTeX 的 `.tlg` 都比，任一相同即算：ctex 在
  LuaTeX 下有些功能没做，如 punct）。盒子日志必然不同；名称、中文数字、日期这类与引擎无关的块应当相同。
- **缺字**：日志里 "Missing character" 的个数。C2 之后能编译的用例只剩 punct
  一个有缺字（繁体字，Fandol 字体本来就没有，ctex 用同一款字体也缺）。

CI 里只报告、不失败；达到里程碑后用 `--min-pass N` 防倒退。

## 进度

真实文档对照（`test/ctex_realdoc_test.py`）：lshort-zh-cn、ustcthesis、fduthesis
加一行后与 ctex + XeLaTeX 一样 0 错误、0 缺字、页数相同，只在 luatex-cn 出现的警告
为 0。为此补上：ctex 的 `\CTEX@todayold`；模板直接调用的
`\ctex_ltj_set_family:nnn` / `\ctex_ltj_switch_family:n`（及 xeCJK 同名接口）；
`\ltjdefcharrange` 追加字符并立即生效（ustcthesis 的带圈数字用中文字体）；
kanjiskip / xkanjiskip 支持 fil 级无限伸缩；中文字体缺斜体等形状时不再警告；
全角点号与结束夹注符号后的源码空格同 xeCJK 丢掉（「中文， abc」）。

C7（迁移指南、示例）后：改导入行 182 / 182、加一行 185 / 185，日志块全部相同的 58 个
（空盒子 `\null` 不再挡住中西文边界：`\verb` 前后有了断点与间距）。

C5 punct 后：改导入行 182 / 182、加一行 185 / 185，日志块全部相同的 57 个。

C4「加一行」后：改导入行模式下适用的 182 个全部能编译；加一行模式
（`--preload`，文档不改）下适用的 185 个全部能编译，包括 thuthesis、pkuthss、
elegantbook 三个论文 / 书籍模板（改导入行模式下它们不适用：类文件内部载入 ctex）。

分区备用字体之后：**适用的 182 个全部能编译**。fontset-macnew01（测 ctex 内部的
macOS 判断与 XeTeX 字形度量）、koma-script（测 ctex 内部命令 `\ctex_parse_name:NN`）
改记为不适用，不适用共 15 个。

C6 起步（luatexja 参数命令）后：能编译 181 / 184。

C3（字号版式）完成时：能编译 179 / 184，日志块全部相同的 56 个。余下 5 个
见下表。选项的版面效果由 `test/ctex_option_test.py` 逐项断言。

C2（中西文字体分流）完成时：能编译 162 / 184，日志块全部相同的 43 个；
能编译的用例里只有 1 个有缺字（C1 时绝大多数汉字缺字）。字符级的字体选择由
`test/cjkfont_test.py` 逐字断言。

C0 + C1 完成时（ctex-kit `a296047e27`）：能编译 150 / 184，另有 13 个不适用；
日志块与 ctex 全部相同的 39 个。改动前为 4 / 184。

下表为 C3 完成时的分类结果：

| 类别 | 通过 | 失败 | 不适用 | 失败原因 / 所属阶段 |
|---|---|---|---|---|
| 标题 heading | 54 | 0 | 0 | |
| 基础 basic 与其他常规文档 | 37 | 0 | 0 | |
| 字体 fonts | 12 | 2 | 1 | 分区备用字体 AlternateFont（C2 余项）；ctex 的 macOS 内部判断 |
| 名称、数字、日期 | 9 | 0 | 0 | |
| `\ctexset` | 9 | 0 | 0 | |
| 页眉 header / fancyhdr | 8 | 0 | 0 | |
| 目录 toc | 7 | 0 | 0 | |
| 标点与间距 | 7 | 2 | 0 | `\ltjsetparameter`（C6，已在 C6 起步中解决） |
| hyperref | 6 | 0 | 0 | |
| 第三方宏包 | 4 | 1 | 2 | koma-script 调 ctex 内部命令 |
| beamer | 3 | 0 | 0 | |
| 字号 fontsize / zihao | 22 | 0 | 3 | |
| ctex 内部机制 | 1 | 0 | 4 | 不适用 |
| 论文模板（contrib） | 0 | 0 | 3 | 类文件内部载入 ctex（C5） |


## 尚未实现

| 功能 | 阶段 |
|---|---|
| `\ctexset{fontset=}`（文档中途换字体集） | C2 余项 |
| `\ccwd` 按字体实测（现取 1em）、`\ctexset{linestretch=}` | C3 余项 |
| `\CJKglue` 改写后影响字距、xeCJKfntef | C5 |
| luatexja 的 `\jfont`、JFM、`\ltjsetparameter` 的其余键 | 不计划（日文专有） |
