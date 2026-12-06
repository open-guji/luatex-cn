% Copyright 2026 Open-Guji (https://github.com/open-guji)
%
% Licensed under the Apache License, Version 2.0 (the "License");
% you may not use this file except in compliance with the License.
% You may obtain a copy of the License at
%
%     http://www.apache.org/licenses/LICENSE-2.0
%
% Unless required by applicable law or agreed to in writing, software
% distributed under the License is distributed on an "AS IS" BASIS,
% WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
% See the License for the specific language governing permissions and
% limitations under the License.
%
% luatex-cn-ctexrep.cls — ctexrep.cls 的替身（report + luatex-cn）。
% 文档在 \documentclass 之前写了 \RequirePackage{luatex-cn} 时由 luatex-cn.sty
% 换入；类名仍是 ctexrep。共用逻辑见 luatex-cn-ctexclass.def。

\NeedsTeXFormat{LaTeX2e}
\RequirePackage{expl3}
\ProvidesExplClass {luatex-cn-ctexrep} {2026/12/06} {0.4.6}
  {luatex-cn substitute for ctexrep}
% 以替身的文件名登记（否则 LaTeX 警告类名与文件名不符），再记一份 ctexrep，
% \@ifclassloaded{ctexrep} 照常为真
\cs_gset_eq:cc { ver@ctexrep.cls } { ver@luatex-cn-ctexrep.cls }
\file_input:n { luatex-cn-ctexclass.def }
% 选项全部在 \luatexcn_ctexclass_load:n 里按名字分拣
\DeclareOption* { }
\ProcessOptions \scan_stop:
\luatexcn_ctexclass_load:n { report }

\endinput
