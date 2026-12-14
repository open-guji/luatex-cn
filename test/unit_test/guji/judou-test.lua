-- Unit tests for guji.luatex-cn-guji-judou
local test_utils = require("test.test_utils")
local judou = require("guji.luatex-cn-guji-judou")

-- ============================================================================
-- get_punctuation_type
-- ============================================================================

test_utils.run_test("get_punctuation_type: ju (句) characters", function()
    test_utils.assert_eq(judou.get_punctuation_type(0x3002), "ju") -- 。
    test_utils.assert_eq(judou.get_punctuation_type(0xFF1F), "ju") -- ？
    test_utils.assert_eq(judou.get_punctuation_type(0xFF01), "ju") -- ！
end)

test_utils.run_test("get_punctuation_type: dou (读) characters", function()
    test_utils.assert_eq(judou.get_punctuation_type(0xFF0C), "dou") -- ，
    test_utils.assert_eq(judou.get_punctuation_type(0xFF1B), "dou") -- ；
    test_utils.assert_eq(judou.get_punctuation_type(0xFF1A), "dou") -- ：
    test_utils.assert_eq(judou.get_punctuation_type(0x3001), "dou") -- 、
end)

test_utils.run_test("get_punctuation_type: close brackets", function()
    test_utils.assert_eq(judou.get_punctuation_type(0x300D), "close") -- 」
    test_utils.assert_eq(judou.get_punctuation_type(0x300F), "close") -- 』
    test_utils.assert_eq(judou.get_punctuation_type(0xFF09), "close") -- ）
    test_utils.assert_eq(judou.get_punctuation_type(0x300B), "close") -- 》
end)

test_utils.run_test("get_punctuation_type: open brackets", function()
    test_utils.assert_eq(judou.get_punctuation_type(0x300C), "open") -- 「
    test_utils.assert_eq(judou.get_punctuation_type(0x300E), "open") -- 『
    test_utils.assert_eq(judou.get_punctuation_type(0xFF08), "open") -- （
    test_utils.assert_eq(judou.get_punctuation_type(0x300A), "open") -- 《
end)

test_utils.run_test("get_punctuation_type: non-punctuation returns nil", function()
    test_utils.assert_nil(judou.get_punctuation_type(0x4E00))  -- 一
    test_utils.assert_nil(judou.get_punctuation_type(0x0041))  -- A
    test_utils.assert_nil(judou.get_punctuation_type(0x0020))  -- space
end)

-- ============================================================================
-- setup
-- ============================================================================

test_utils.run_test("setup: sets global judou config", function()
    -- _G.judou is initialized at module load time; setup modifies existing fields
    _G.judou = { punct_mode = "normal", pos = "right-bottom", size = "1em", color = "red" }
    judou.setup({ punct_mode = "judou", pos = "left-top", size = "2em", color = "blue" })
    test_utils.assert_eq(_G.judou.punct_mode, "judou")
    test_utils.assert_eq(_G.judou.pos, "left-top")
    test_utils.assert_eq(_G.judou.size, "2em")
    test_utils.assert_eq(_G.judou.color, "blue")
end)

test_utils.run_test("setup: ignores empty strings", function()
    _G.judou = { punct_mode = "normal", pos = "right-bottom", size = "1em", color = "red" }
    judou.setup({ punct_mode = "", pos = "" })
    test_utils.assert_eq(_G.judou.punct_mode, "normal")
    test_utils.assert_eq(_G.judou.pos, "right-bottom")
end)

-- ============================================================================
-- initialize
-- ============================================================================

test_utils.run_test("initialize: returns full context for judou mode", function()
    _G.judou = { punct_mode = "judou", pos = "left-top", size = "2em", color = "blue" }
    local ctx = judou.initialize({}, {})
    test_utils.assert_type(ctx, "table")
    test_utils.assert_eq(ctx.mode, "judou")
    test_utils.assert_eq(ctx.punct_mode, "judou")
    test_utils.assert_eq(ctx.pos, "left-top")
    test_utils.assert_eq(ctx.size, "2em")
    test_utils.assert_eq(ctx.color, "blue")
end)

test_utils.run_test("initialize: returns full context for none mode", function()
    _G.judou = { punct_mode = "none", pos = "right-bottom", size = "1em", color = "red" }
    local ctx = judou.initialize({}, {})
    test_utils.assert_type(ctx, "table")
    test_utils.assert_eq(ctx.mode, "none")
    test_utils.assert_eq(ctx.punct_mode, "none")
    test_utils.assert_eq(ctx.pos, "right-bottom")
    test_utils.assert_eq(ctx.size, "1em")
    test_utils.assert_eq(ctx.color, "red")
end)

test_utils.run_test("initialize: returns nil for normal mode", function()
    _G.judou = { punct_mode = "normal", pos = "right-bottom", size = "1em", color = "red" }
    local ctx = judou.initialize({}, {})
    test_utils.assert_nil(ctx)
end)

-- ============================================================================
-- create_judou_decorate_marker (Issue #157)
-- ============================================================================

local constants = require("core.luatex-cn-constants")

-- 。 mark = REPLACEMENT_JU
local REPLACEMENT_JU = 0x3002

test_utils.run_test("marker: decorate style uses 句读颜色", function()
    _G.judou = { punct_mode = "judou", pos = "right-bottom", size = "1em", color = "blue" }
    local marker = judou.create_judou_decorate_marker(REPLACEMENT_JU, 1)
    local dec_id = node.direct.get_attribute(marker, constants.ATTR_DECORATE_ID)
    test_utils.assert_eq(_G.decorate_registry[dec_id].color, "blue")
end)

test_utils.run_test("marker: color change re-registers the styles", function()
    _G.judou = { punct_mode = "judou", pos = "right-bottom", size = "1em", color = "blue" }
    local blue_marker = judou.create_judou_decorate_marker(REPLACEMENT_JU, 1)
    local blue_id = node.direct.get_attribute(blue_marker, constants.ATTR_DECORATE_ID)

    _G.judou.color = "green"
    local green_marker = judou.create_judou_decorate_marker(REPLACEMENT_JU, 1)
    local green_id = node.direct.get_attribute(green_marker, constants.ATTR_DECORATE_ID)

    test_utils.assert_eq(_G.decorate_registry[blue_id].color, "blue")
    test_utils.assert_eq(_G.decorate_registry[green_id].color, "green")
end)

test_utils.run_test("marker: claims its own style id, not the ambient one", function()
    -- Issue #157: nodes created with D.new inherit the current TeX attribute
    -- state, so a document-level style (e.g. 四库全书彩色 font-color) would win
    -- over the judou color in decorate.handle_node.
    _G.judou = { punct_mode = "judou", pos = "right-bottom", size = "1em", color = "blue" }
    local marker = judou.create_judou_decorate_marker(REPLACEMENT_JU, 1)
    local dec_id = node.direct.get_attribute(marker, constants.ATTR_DECORATE_ID)
    local style_id = node.direct.get_attribute(marker, constants.ATTR_STYLE_REG_ID)
    test_utils.assert_eq(style_id, _G.decorate_registry[dec_id].style_reg_id)

    local style_registry = require("util.luatex-cn-style-registry")
    test_utils.assert_eq(style_registry.get_font_color(style_id), "blue")
end)

-- ============================================================================
-- PUA 码位还原（#627：vert GSUB 换形后 char 落到私用区）
-- ============================================================================

test_utils.run_test("flatten: PUA vert-substituted 。，recognised via tounicode", function()
    local orig_getfont = font and font.getfont
    font = font or {}
    font.getfont = function(fid)
        if fid == 99001 then
            return { characters = {
                [0xF0003] = { tounicode = "3002" },
                [0xF0005] = { tounicode = "FF0C" },
            } }
        end
        return orig_getfont and orig_getfont(fid)
    end
    local chars = { 0x5929, 0xF0005, 0x5730, 0xF0003 }
    local nodes = {}
    for i, c in ipairs(chars) do nodes[i] = test_utils.make_glyph(c, 99001) end
    for i = 1, #nodes - 1 do nodes[i].next = nodes[i + 1]; nodes[i + 1].prev = nodes[i] end
    local out = judou.flatten(nodes[1], {}, { mode = "none" })
    font.getfont = orig_getfont
    local left = {}
    local n = out
    while n do left[#left + 1] = n.char; n = n.next end
    test_utils.assert_eq(#left, 2) -- 两个 PUA 标点被识别并移除
    test_utils.assert_eq(left[1], 0x5929)
    test_utils.assert_eq(left[2], 0x5730)
end)

-- Issue #251: 背第三椎之傍\夹注{...}，以 — the 「，」 is body text; its mark
-- goes on 傍 (the last body character before the note), not after the note.
local function judou_chain(spec)
    local constants = require("core.luatex-cn-constants")
    local D = node.direct
    local nodes = {}
    for i, it in ipairs(spec) do
        local g = test_utils.make_glyph(it[1], 1)
        if it[2] then D.set_attribute(g, constants.ATTR_JIAZHU, 1) end
        nodes[i] = g
    end
    for i = 1, #nodes - 1 do nodes[i].next = nodes[i + 1]; nodes[i + 1].prev = nodes[i] end
    local out = judou.flatten(nodes[1], {}, { mode = "judou" })
    local seq = {}
    local n = out
    while n do
        local dec = D.get_attribute(n, constants.ATTR_DECORATE_ID) or 0
        seq[#seq + 1] = dec > 0 and "mark" or utf8.char(n.char)
        n = n.next
    end
    return table.concat(seq, " ")
end

test_utils.run_test("flatten: body judou right after 夹注 marks the body char before it (#251)", function()
    local s = judou_chain({ { 0x508D }, { 0x9748, true }, { 0x4F5C, true }, { 0xFF0C }, { 0x4EE5 } })
    test_utils.assert_eq(s, "傍 mark 靈 作 以")
end)

test_utils.run_test("flatten: the note's own judou stays on the note (#251)", function()
    local s = judou_chain({ { 0x508D }, { 0x9748, true }, { 0xFF0C, true }, { 0x4F5C, true }, { 0x4EE5 } })
    test_utils.assert_eq(s, "傍 靈 mark 作 以")
end)

test_utils.run_test("flatten: note with no body char before it keeps the mark after it (#251)", function()
    local s = judou_chain({ { 0x9748, true }, { 0x4F5C, true }, { 0xFF0C }, { 0x4EE5 } })
    test_utils.assert_eq(s, "靈 作 mark 以")
end)

print("\nAll guji/judou-test tests passed!")
