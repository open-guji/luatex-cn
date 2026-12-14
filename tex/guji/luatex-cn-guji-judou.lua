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
-- judou.lua - 句读 (Judou) 处理模块 (Refactored to use Decorate Mechanism)
-- ============================================================================

local constants = package.loaded['core.luatex-cn-constants'] or
    require('core.luatex-cn-constants')
local D = node.direct
local debug = package.loaded['debug.luatex-cn-debug'] or
    require('debug.luatex-cn-debug')

local dbg = debug.get_debugger('judou')

local judou = {}

-- =============================================================================
-- PUA 码位还原（vert GSUB 换形后的标点）
-- =============================================================================
-- 部分字体（如 Windows 宋体 SimSun）的 vert GSUB 把 ，。 等换成没有标准 Unicode
-- 的竖排字形，luaotfload 给这类字形分配私用区码位（U+F0000+ 等），glyph.char 不再
-- 是 U+FF0C / U+3002，判型会落空，句读标记就退回成正文下方的原标点。
-- 字形的 tounicode 仍指向原始码位，这里据此还原；结果按字体缓存。
local pua_origin_cache = {} -- font_id -> { [pua_char] = original_codepoint }

local function is_pua(c)
    return (c >= 0xE000 and c <= 0xF8FF) or (c >= 0xF0000 and c <= 0xFFFFF) or c >= 0x100000
end

--- Read a glyph's char, mapping PUA vert-substituted glyphs back to their
--- original Unicode codepoint (via the font's tounicode).
-- @param t (direct node) Glyph node
-- @return (number) Original codepoint, or the glyph's own char if not resolvable
local function glyph_char(t)
    local char = D.getfield(t, "char")
    if not is_pua(char) then return char end
    local fid = D.getfield(t, "font")
    local map = pua_origin_cache[fid]
    if not map then
        map = {}
        pua_origin_cache[fid] = map
        local fdata = font.getfont(fid)
        if fdata and fdata.characters then
            for code, ch in pairs(fdata.characters) do
                local tu = ch.tounicode
                if is_pua(code) and tu and #tu == 4 then
                    map[code] = tonumber(tu, 16)
                end
            end
        end
    end
    return map[char] or char
end

-- =============================================================================
-- Global State (全局状态)
-- =============================================================================
-- Initialize global judou table
_G.judou = _G.judou or {}
_G.judou.punct_mode = _G.judou.punct_mode or "normal"
_G.judou.pos = _G.judou.pos or "right-bottom"
_G.judou.size = _G.judou.size or "1em"
_G.judou.color = _G.judou.color or "red"

--- Setup global judou parameters from TeX
-- @param params (table) Parameters from TeX keyvals
local function setup(params)
    params = params or {}
    if params.punct_mode and params.punct_mode ~= "" then
        _G.judou.punct_mode = params.punct_mode
    end
    if params.pos and params.pos ~= "" then
        _G.judou.pos = params.pos
    end
    if params.size and params.size ~= "" then
        _G.judou.size = params.size
    end
    if params.color and params.color ~= "" then
        _G.judou.color = params.color
    end
end

judou.setup = setup

-- =============================================================================
-- Parameter Reading (from _G.judou global)
-- =============================================================================

--- Read judou-related parameters from global state
-- @return table A table containing judou configuration values
local function read_judou_params()
    return {
        punct_mode = _G.judou.punct_mode or "normal",
        judou_pos = _G.judou.pos or "right-bottom",
        judou_size = _G.judou.size or "1em",
        judou_color = _G.judou.color or "red",
    }
end

-- ============================================================================
-- Plugin Standard API
-- ============================================================================

--- Initialize Judou Plugin
-- @param params (table) Parameters from TeX (no longer used for judou settings)
-- @param engine_ctx (table) Shared engine context
-- @return (table|nil) Plugin context or nil if disabled
function judou.initialize(params, engine_ctx)
    -- Read judou parameters directly from TeX variables
    local jp = read_judou_params()

    local mode = jp.punct_mode

    if mode == "normal" then
        return nil -- Plugin disabled for this run
    end

    return {
        mode = mode,
        punct_mode = mode,
        pos = jp.judou_pos,
        size = jp.judou_size,
        color = jp.judou_color,
    }
end

--- Process node list for Punctuation modes (Plugin Interface)
-- @param head (direct node) The node list head
-- @param params (table) Parameters containing punct_mode, etc.
-- @param ctx (table) Plugin context
-- @return (direct node) The modified head
function judou.flatten(head, params, ctx)
    if not ctx or not ctx.mode or ctx.mode == "normal" then
        return head -- Return the node as is
    end

    local mode = ctx.mode
    local d_head = D.todirect(head)
    local t = d_head
    local last_visible = nil

    while t do
        local id = D.getid(t)
        local next_node = D.getnext(t)

        if id == constants.GLYPH then
            local char = glyph_char(t)
            local ptype = judou.get_punctuation_type(char)

            if mode == "none" then
                d_head, next_node, last_visible = judou.handle_none_mode(d_head, t, ptype, last_visible)
            elseif mode == "judou" then
                d_head, next_node, last_visible = judou.handle_judou_mode(d_head, t, ptype, last_visible)
            else
                last_visible = t
            end
        elseif id == constants.HLIST or id == constants.VLIST then
            last_visible = t
        end
        t = next_node
    end

    return D.tonode(d_head)
end

-- Character sets for punctuation processing
local SET_JU = {
    [0x3002] = true, -- 。
    [0xFF01] = true, -- ！
    [0xFF1F] = true, -- ？
    [0x2014] = true, -- — (em dash, usually used as ——)
    [0x2026] = true, -- … (ellipsis, usually used as ……)
}

local SET_DOU = {
    [0xFF0C] = true, -- ，
    [0xFF1A] = true, -- ：
    [0x3001] = true, -- 、
    [0xFF1B] = true, -- ；
    [0x00B7] = true, -- · (middle dot)
    [0x30FB] = true, -- ・ (katakana middle dot)
    [0xFF5E] = true, -- ～ (fullwidth tilde)
}

-- Characters that should merge consecutive duplicates (e.g., —— or ……)
local SET_MERGE_CONSECUTIVE = {
    [0x2014] = true, -- —
    [0x2026] = true, -- …
}

local SET_CLOSE_QUOTE = {
    [0x201D] = true, -- ”
    [0x2019] = true, -- ’
    [0x300D] = true, -- 」
    [0x300F] = true, -- 』
    [0xFF09] = true, -- ）
    [0x3009] = true, -- 〉
    [0x300B] = true, -- 》
    [0x3011] = true, -- 】
    [0x3015] = true, -- 〕
}

local SET_OPEN_QUOTE = {
    [0x201C] = true, -- “
    [0x2018] = true, -- ‘
    [0x300C] = true, -- 「
    [0x300E] = true, -- 『
    [0xFF08] = true, -- （
    [0x3008] = true, -- 〈
    [0x300A] = true, -- 《
    [0x3010] = true, -- 【
    [0x3014] = true, -- 〔
}

local REPLACEMENT_JU = 0x3002  -- 。
local REPLACEMENT_DOU = 0x3001 -- 、

local ju_id = nil
local dou_id = nil
-- Color the registered styles were built with; a later \句读设置{句读颜色=...}
-- must re-register instead of silently keeping the old color.
local registered_color = nil

--- Get the type of punctuation for a given character
-- @param char (number) Unicode character code
-- @return (string|nil) 'ju', 'dou', 'close', 'open', or nil
function judou.get_punctuation_type(char)
    if SET_JU[char] then return "ju" end
    if SET_DOU[char] then return "dou" end
    if SET_CLOSE_QUOTE[char] then return "close" end
    if SET_OPEN_QUOTE[char] then return "open" end
    return nil
end

--- Initialize Judou styles in Decorate Registry
local function ensure_judou_styles()
    local color = (_G.judou and _G.judou.color) or "red"
    if ju_id and dou_id and registered_color == color then return end

    -- Register default styles for Judou
    -- Position is calculated from the character's bottom edge (not grid center)
    -- X offset: positive = move left, negative = move right
    -- Y offset: positive = move down (from character bottom)
    -- Small Y offset since we're starting from character bottom, not grid center
    ju_id = constants.register_decorate("。", "-0.6em", "0.5em", nil, color, nil, 1.2)
    dou_id = constants.register_decorate("、", "-0.6em", "0.5em", nil, color, nil, 1.2)
    registered_color = color
end

--- Create a JUDOU Decorate Marker node (GLYPH with ATTR_DECORATE_ID)
-- replaces the old create_judou_whatsit
-- @param char_code (number) REPLACEMENT_JU or REPLACEMENT_DOU
-- @param font_id (number) Font ID to use for the marker
-- @return (direct node) The created glyph node
function judou.create_judou_decorate_marker(char_code, font_id)
    ensure_judou_styles()

    local dec_id
    if char_code == REPLACEMENT_JU then
        dec_id = ju_id
    elseif char_code == REPLACEMENT_DOU then
        dec_id = dou_id
    else
        return nil
    end

    local g = D.new(constants.GLYPH)
    D.setfield(g, "char", 63)                        -- Dummy char, render_page uses registry char
    D.setfield(g, "font", font_id or font.current()) -- Set valid font
    D.setfield(g, "width", 0)
    D.setfield(g, "height", 0)
    D.setfield(g, "depth", 0)

    if constants.ATTR_DECORATE_ID then
        D.set_attribute(g, constants.ATTR_DECORATE_ID, dec_id)
    end
    if constants.ATTR_DECORATE_FONT and font_id then
        D.set_attribute(g, constants.ATTR_DECORATE_FONT, font_id)
    end
    -- D.new inherits the current TeX attribute state, so the marker would carry
    -- the document-level style (e.g. \documentSetup{font-color=...} from the
    -- 四库全书彩色 template) and that style wins over the decorate registry in
    -- decorate.handle_node — turning the judou marks into the body text color.
    -- Claim the judou style instead so 句读颜色 always decides.
    if constants.ATTR_STYLE_REG_ID then
        local reg = _G.decorate_registry and _G.decorate_registry[dec_id]
        local style_reg_id = reg and reg.style_reg_id
        if style_reg_id then
            D.set_attribute(g, constants.ATTR_STYLE_REG_ID, style_reg_id)
        else
            D.unset_attribute(g, constants.ATTR_STYLE_REG_ID)
        end
    end

    return g
end

--- Handle punctuation removal in 'none' mode
-- @param head (direct node) Node list head
-- @param t (direct node) Current glyph node
-- @param ptype (string) Punctuation type ('ju', 'dou', 'close', 'open')
-- @return (direct node, direct node|nil) New head, and the next node to process
function judou.handle_none_mode(head, t, ptype, last_visible)
    if ptype then
        local next_node = D.getnext(t)
        head = D.remove(head, t)
        node.flush_node(D.tonode(t))
        return head, next_node, last_visible
    end
    return head, D.getnext(t), t -- Return t as last_visible if not ptype
end

--- Body glyph a body-text judou mark right after a 夹注 belongs to.
-- In \夹注{...}，the 「，」 is body punctuation that ends the body phrase
-- before the note, so its mark goes on the last body character before the
-- note, as if written 背第三椎之傍，\夹注{...} (issue #251).
-- @param t (direct node) The punctuation glyph
-- @param last_visible (direct node) The anchor it would otherwise get
-- @return (direct node|nil) The body glyph, or nil to keep last_visible
local function body_anchor_before_note(t, last_visible)
    if not constants.ATTR_JIAZHU then return nil end
    if D.get_attribute(t, constants.ATTR_JIAZHU) == 1 then return nil end
    if D.getid(last_visible) ~= constants.GLYPH
        or D.get_attribute(last_visible, constants.ATTR_JIAZHU) ~= 1 then
        return nil
    end
    local n = D.getprev(last_visible)
    while n do
        local id = D.getid(n)
        if D.get_attribute(n, constants.ATTR_JIAZHU) == 1 then
            -- still inside the note
        elseif id == constants.GLYPH then
            if (D.get_attribute(n, constants.ATTR_DECORATE_ID) or 0) == 0 then
                return n
            end
        elseif id == constants.PENALTY then
            -- A forced break (paragraph / column / page) ends the search: the
            -- note opens its line, there is no body character to attach to.
            if D.getfield(n, "penalty") <= -10000 then return nil end
        elseif id ~= constants.GLUE and id ~= constants.KERN
            and id ~= constants.WHATSIT then
            return nil
        end
        n = D.getprev(n)
    end
    return nil
end

--- Handle punctuation replacement in 'judou' mode
-- @param head (direct node) Node list head
-- @param t (direct node) Current glyph node
-- @param ptype (string) Punctuation type ('ju', 'dou', 'close', 'open')
-- @param last_visible (direct node|nil) Last visible non-punctuation node
-- @return (direct node, direct node|nil, direct node|nil) New head, next node, and updated last_visible
function judou.handle_judou_mode(head, t, ptype, last_visible)
    if not ptype then
        -- Regular character: Update last_visible as the anchor for future marks
        return head, D.getnext(t), t
    end

    -- CRITICAL: If this glyph already has an ATTR_DECORATE_ID,
    -- it's a custom decoration (e.g. from \改 command).
    -- We MUST NOT replace it or override its settings.
    if constants.ATTR_DECORATE_ID and D.get_attribute(t, constants.ATTR_DECORATE_ID) then
        return head, D.getnext(t), t
    end

    local char = glyph_char(t)
    local next_node = D.getnext(t)
    local nodes_to_remove = { t }
    local replacement_code = nil

    if ptype == "ju" then
        replacement_code = REPLACEMENT_JU
        -- Merge consecutive duplicates (e.g., —— or ……)
        if SET_MERGE_CONSECUTIVE[char] and next_node and D.getid(next_node) == constants.GLYPH then
            local next_char = glyph_char(next_node)
            if next_char == char then
                table.insert(nodes_to_remove, next_node)
                next_node = D.getnext(next_node)
            end
        end
        -- Peek next for close quote
        if next_node and D.getid(next_node) == constants.GLYPH then
            local next_char = glyph_char(next_node)
            if SET_CLOSE_QUOTE[next_char] then
                table.insert(nodes_to_remove, next_node)
                next_node = D.getnext(next_node)
            end
        end
    elseif ptype == "dou" then
        replacement_code = REPLACEMENT_DOU
        -- Peek next for open quote if char is ':'
        if char == 0xFF1A and next_node and D.getid(next_node) == constants.GLYPH then
            local next_char = glyph_char(next_node)
            if SET_OPEN_QUOTE[next_char] then
                table.insert(nodes_to_remove, next_node)
                next_node = D.getnext(next_node)
            end
        end
    elseif ptype == "close" or ptype == "open" then
        head = D.remove(head, t)
        node.flush_node(D.tonode(t))
        return head, next_node, last_visible
    end

    if replacement_code then
        if last_visible then
            -- Insert Decorate Marker instead of Judou Whatsit
            local font_id = D.getfield(t, "font")
            local marker = judou.create_judou_decorate_marker(replacement_code, font_id)

            if marker then
                local body_anchor = body_anchor_before_note(t, last_visible)
                if body_anchor then
                    last_visible = body_anchor
                end
                -- The marker belongs to whatever text the punctuation was in,
                -- not to its anchor glyph: a body-text 。 right after \夹注
                -- anchors on the note's last glyph, yet it is body punctuation
                -- and must not be laid out as part of the note (issue #240).
                -- Carry the punctuation's own 夹注 attribute so textflow can
                -- tell the two apart.
                if constants.ATTR_JIAZHU then
                    local jz = D.get_attribute(t, constants.ATTR_JIAZHU)
                    if jz then
                        D.set_attribute(marker, constants.ATTR_JIAZHU, jz)
                    else
                        D.unset_attribute(marker, constants.ATTR_JIAZHU)
                    end
                end
                -- Go past marks already hung on the same glyph, so the
                -- note's own 。 stays before a body 。 that follows it.
                local after = last_visible
                local nxt = D.getnext(after)
                while nxt and nxt ~= t and D.getid(nxt) == constants.GLYPH
                    and (D.get_attribute(nxt, constants.ATTR_DECORATE_ID) or 0) > 0 do
                    after = nxt
                    nxt = D.getnext(after)
                end
                D.insert_after(head, after, marker)
                dbg.log(string.format("Added mark %s after anchor node %s",
                    (replacement_code == REPLACEMENT_JU and "JU" or "DOU"), tostring(last_visible)))
            end

            -- Remove the processed glyphs
            for _, n in ipairs(nodes_to_remove) do
                head = D.remove(head, n)
                node.flush_node(D.tonode(n))
            end
            return head, next_node, last_visible
        else
            -- No visible character before punctuation - keep punctuation to avoid data loss
            dbg.log(string.format("SKIP replacement for char %d: no last_visible anchor", char))
            return head, next_node, t -- Keep t as last_visible
        end
    end

    return head, next_node, t -- Not a replacement candidate, treat as last_visible
end

package.loaded['guji.luatex-cn-guji-judou'] = judou
return judou
