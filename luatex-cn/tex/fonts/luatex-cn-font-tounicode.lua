-- Copyright 2026 Open-Guji (https://github.com/open-guji)
--
-- Licensed under the Apache License, Version 2.0 (the "License");
-- you may not use this file except in compliance with the License.
-- You may obtain a copy of the License at
--
--     http://www.apache.org/licenses/LICENSE-2.0
--
-- Unless required by applicable law or agreed to in writing, software
-- distributed under the License is distributed on an "AS IS" BASIS,
-- WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
-- See the License for the specific language governing permissions and
-- limitations under the License.
-- ============================================================================
-- luatex-cn-font-tounicode.lua
-- 竖排标点复制还原（issue #226 第 1 步）
--
-- 竖排时「【，、 等要换成竖排字形：或由字体的 vert/vrt2 换形，或由
-- core-punct 直接把码位换成 Unicode 的「竖排形式」U+FE10–FE4F（﹁ ︻ ︑ …）。
-- 两条路最后字形节点的 char 多半都是竖排形式码位（TW-Kai、思源、京华老宋体、
-- 霞鹜文楷等都在 cmap 里登记了它们），PDF 的 ToUnicode 也照它写——从 PDF
-- 复制出来的便是 ﹁時天下未定﹂、︻一︼，而不是「時天下未定」、【一】。
--
-- 做法：字体载入时（luaotfload.patch_font），把这些竖排形式码位的 tounicode
-- 改指横排原字。只改 PDF 里的文字映射，字形与节点的 char 不变，排版结果不变。
-- 只在竖排引擎（luatex-cn-core，经 font-autodetect.sty）里注册；横排文档
-- 不载入它，那里出现的 ﹁ 是作者有意写的。
-- ============================================================================

local tounicode = {}

--- 竖排形式（Vertical Forms U+FE10–FE19、CJK Compatibility Forms U+FE30–FE4F）
--- → 对应的横排原字。只收竖排字体 vert 实际会换出来的标点。
tounicode.VERT_TO_HORI = {
    [0xFE10] = 0xFF0C, -- ︐ → ，
    [0xFE11] = 0x3001, -- ︑ → 、
    [0xFE12] = 0x3002, -- ︒ → 。
    [0xFE13] = 0xFF1A, -- ︓ → ：
    [0xFE14] = 0xFF1B, -- ︔ → ；
    [0xFE15] = 0xFF01, -- ︕ → ！
    [0xFE16] = 0xFF1F, -- ︖ → ？
    [0xFE17] = 0x3016, -- ︗ → 〖
    [0xFE18] = 0x3017, -- ︘ → 〗
    [0xFE19] = 0x2026, -- ︙ → …
    [0xFE30] = 0x2025, -- ︰ → ‥
    [0xFE31] = 0x2014, -- ︱ → —
    [0xFE32] = 0x2013, -- ︲ → –
    [0xFE35] = 0xFF08, -- ︵ → （
    [0xFE36] = 0xFF09, -- ︶ → ）
    [0xFE37] = 0xFF5B, -- ︷ → ｛
    [0xFE38] = 0xFF5D, -- ︸ → ｝
    [0xFE39] = 0x3014, -- ︹ → 〔
    [0xFE3A] = 0x3015, -- ︺ → 〕
    [0xFE3B] = 0x3010, -- ︻ → 【
    [0xFE3C] = 0x3011, -- ︼ → 】
    [0xFE3D] = 0x300A, -- ︽ → 《
    [0xFE3E] = 0x300B, -- ︾ → 》
    [0xFE3F] = 0x3008, -- ︿ → 〈
    [0xFE40] = 0x3009, -- ﹀ → 〉
    [0xFE41] = 0x300C, -- ﹁ → 「
    [0xFE42] = 0x300D, -- ﹂ → 」
    [0xFE43] = 0x300E, -- ﹃ → 『
    [0xFE44] = 0x300F, -- ﹄ → 』
    [0xFE47] = 0xFF3B, -- ﹇ → ［
    [0xFE48] = 0xFF3D, -- ﹈ → ］
}

--- 把竖排形式码位的 tounicode 改指横排原字。
-- @param tfmdata (table) luaotfload 字体表（就地修改）
-- @return (number) 改了几个字
function tounicode.patch(tfmdata)
    local chars = tfmdata and tfmdata.characters
    if not chars then return 0 end
    local n = 0
    for vcode, hcode in pairs(tounicode.VERT_TO_HORI) do
        local ch = chars[vcode]
        if ch then
            ch.tounicode = string.format("%04X", hcode)
            n = n + 1
        end
    end
    return n
end

local registered = false

--- 挂到 luaotfload.patch_font（每次定义字体实例时调用）。可重复调用。
function tounicode.register()
    if registered then return end
    if not (luatexbase and luatexbase.add_to_callback) then return end
    luatexbase.add_to_callback("luaotfload.patch_font", function(tfmdata)
        if type(tfmdata) == "table" then
            tounicode.patch(tfmdata)
        end
    end, "luatex-cn.vert-tounicode")
    registered = true
end

package.loaded['fonts.luatex-cn-font-tounicode'] = tounicode

return tounicode
