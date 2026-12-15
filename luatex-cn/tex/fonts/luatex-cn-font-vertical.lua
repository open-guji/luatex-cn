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
-- luatex-cn-font-vertical.lua
-- PDF 竖排编码（Identity-V，WMode 1）——让阅读器知道这是竖排文字（issue #226）
--
-- 为什么：字体默认以横排编码 Identity-H 嵌入，每个字单独用 Tm 定位。阅读器
-- 只能按坐标猜方向：横排字体里下一个字在正下方，就当成换了一行，于是从 PDF
-- 复制一列字得到「每字一行」。改用 Identity-V 后 pdf.js（Firefox、VS Code）、
-- PDFium（Chrome）、poppler 都按列取字。
--
-- 怎么做：
--   1. 字体载入时（luaotfload.patch_font）给中文字体设 identity = "vertical"，
--      LuaTeX 就以 /Encoding /Identity-V 嵌入。不设 writingmode = "vertical"：
--      那会让 LuaTeX 把一列合成一个 TJ，而它的竖向调整量符号是反的，字会叠在一起。
--   2. 竖排编码下阅读器从「竖排原点」画字：横排原点 = 竖排原点 − v，
--      v = (W/2, 0.88 em)（PDF 默认 DW2 [880 −1000]）。为让墨迹仍落在原处，
--      出页前（pre_shipout_filter）给这些字形加 xoffset += 字宽/2、
--      yoffset += 0.88 × 字号。字宽取字体自己的字宽（与 PDF /W 一致，见 #244）。
--   3. LuaTeX 会把同一基线上相邻的字形并进一个 TJ，并按横排字宽推进；在竖排
--      编码下阅读器却按竖向推进，第二个字就画错了位置（夹注同一行左右两小列的
--      字就是这样）。所以在每个竖排编码字形前插一个空的 direct 模式 pdf 字面量，
--      把 TJ 截断，让每个字都有自己的 Tm。
--
-- 只处理含 CJK 字的字体（有 U+4E00「一」）；纯西文字体不动。
-- ============================================================================

local vertical = {}

-- PDF 默认 DW2 的竖排原点 y 分量（以 em 计）
vertical.ORIGIN_Y = 0.88

vertical.enabled = true

local D = node.direct
local GLYPH = node.id("glyph")
local HLIST = node.id("hlist")
local VLIST = node.id("vlist")
local WHATSIT = node.id("whatsit")
local PDF_LITERAL = node.subtype and node.subtype("pdf_literal")

--- 字体是否该用竖排编码：含 CJK 字。
-- @param tfmdata (table) 字体表
-- @return (boolean)
function vertical.is_cjk_font(tfmdata)
    local chars = tfmdata and tfmdata.characters
    return chars ~= nil and chars[0x4E00] ~= nil
end

--- luaotfload.patch_font 回调：给中文字体设 identity = "vertical"。
function vertical.patch(tfmdata)
    if vertical.enabled and type(tfmdata) == "table" and vertical.is_cjk_font(tfmdata) then
        tfmdata.identity = "vertical"
        return true
    end
    return false
end

-- 字体 id → { size = sp, chars = characters } | false
local font_cache = {}

--- 记下一个刚定义的竖排编码字体。Lua 里 font.define 的字体，之后
-- font.getfont 可能拿不到（LEARNING 3.4，版心缩放字体就是这样），所以在
-- 定义时就记下字号与字宽，否则这些字不补偿，画出来会偏半格。
local function remember(fid, tfmdata)
    if type(fid) == "number" and type(tfmdata) == "table" and tfmdata.identity == "vertical" then
        font_cache[fid] = { size = tfmdata.size or 0, chars = tfmdata.characters or {} }
    end
end

local function font_info(fid)
    local info = font_cache[fid]
    if info == nil then
        local f = font.getfont(fid)
        if f and f.identity == "vertical" then
            info = { size = f.size or 0, chars = f.characters or {} }
        else
            info = false
        end
        font_cache[fid] = info
    end
    return info
end

--- 一个竖排编码字形的补偿量（sp）。
-- @param info (table) font_info 结果
-- @param char (number) 字形码位
-- @return dx, dy
function vertical.compensation(info, char)
    local ch = info.chars[char]
    local w = (ch and ch.width) or info.size
    return math.floor(w / 2 + 0.5), math.floor(vertical.ORIGIN_Y * info.size + 0.5)
end

local function new_breaker()
    local n = D.new(WHATSIT, PDF_LITERAL)
    D.setfield(n, "mode", 2) -- direct：截断当前 TJ，但不离开 BT
    D.setfield(n, "data", "")
    return n
end

--- 遍历盒子，补偿竖排编码字形并截断 TJ。
-- @param head (direct node) 列表头
-- @return head
local function process_list(head)
    local n = head
    while n do
        local id = D.getid(n)
        if id == GLYPH then
            local info = font_info(D.getfont(n))
            if info then
                local dx, dy = vertical.compensation(info, D.getchar(n))
                D.setfield(n, "xoffset", (D.getfield(n, "xoffset") or 0) + dx)
                D.setfield(n, "yoffset", (D.getfield(n, "yoffset") or 0) + dy)
                head = D.insert_before(head, n, new_breaker())
            end
        elseif id == HLIST or id == VLIST then
            local list = D.getlist(n)
            if list then
                D.setlist(n, process_list(list))
            end
        end
        n = D.getnext(n)
    end
    return head
end

function vertical.process_box(box)
    local b = D.todirect(box)
    local list = D.getlist(b)
    if list then
        D.setlist(b, process_list(list))
    end
    return true
end

local registered = false

function vertical.register()
    if registered or not vertical.enabled then return end -- 关掉时什么都不挂
    if not (luatexbase and luatexbase.add_to_callback) then return end
    luatexbase.add_to_callback("luaotfload.patch_font", vertical.patch,
        "luatex-cn.vertical-identity")
    luatexbase.add_to_callback("pre_shipout_filter", vertical.process_box,
        "luatex-cn.vertical-identity")
    -- 所有 font.define 都经过这里：luaotfload 载入的字体、版心缩放字体、
    -- 回退链字体。font.define(tbl) 或 font.define(id, tbl) 两种写法都有。
    local define = font.define
    font.define = function(a, ...) -- luacheck: ignore 122
        local fid = define(a, ...)
        if type(a) == "table" then
            remember(fid, a)
        else
            remember(a, (...))
        end
        return fid
    end
    registered = true
end

vertical._internal = { process_list = process_list, font_cache = font_cache, remember = remember }

package.loaded['fonts.luatex-cn-font-vertical'] = vertical

return vertical
