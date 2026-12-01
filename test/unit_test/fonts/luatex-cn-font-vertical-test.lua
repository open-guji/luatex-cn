---@diagnostic disable: duplicate-set-field
-- Unit tests for fonts.luatex-cn-font-vertical（竖排 PDF 编码 Identity-V，issue #226）
local test_utils = require('test.test_utils')

local D = node.direct
-- test_utils 的 mock 没有这几个访问器，这里补上
D.getchar = D.getchar or function(n) return n.char end
D.getlist = D.getlist or function(n) return n.list end
D.setlist = D.setlist or function(n, l) n.list = l end

local vertical = require('tex.fonts.luatex-cn-font-vertical')
local process_list = vertical._internal.process_list
local font_cache = vertical._internal.font_cache

local GLYPH = node.id("glyph")
local HLIST = node.id("hlist")
local WHATSIT = node.id("whatsit")

local SIZE = 655360 -- 10pt
local fonts = {
    [1] = { identity = "vertical", size = SIZE, characters = { [0x4E00] = { width = SIZE } } },
    [2] = { size = SIZE, characters = { [65] = { width = 327680 } } },
}
local org_getfont = font.getfont
local function with_fonts(fn)
    for k in pairs(font_cache) do font_cache[k] = nil end
    font.getfont = function(id) return fonts[id] end
    local ok, err = pcall(fn)
    font.getfont = org_getfont
    if not ok then error(err, 0) end
end

local function glyph(fid, char)
    local n = D.new(GLYPH, 0)
    n.font, n.char, n.xoffset, n.yoffset = fid, char, 0, 0
    return n
end

local function to_array(head)
    local t = {}
    while head do t[#t + 1] = head; head = head.next end
    return t
end

-- ============================================================================
-- patch
-- ============================================================================

test_utils.run_test("patch: CJK font gets identity=vertical", function()
    local tfm = { characters = { [0x4E00] = {} } }
    test_utils.assert_eq(vertical.patch(tfm), true)
    test_utils.assert_eq(tfm.identity, "vertical")
    test_utils.assert_eq(tfm.writingmode, nil, "must not set writingmode")
end)

test_utils.run_test("patch: Latin-only font untouched", function()
    local tfm = { characters = { [65] = {} } }
    test_utils.assert_eq(vertical.patch(tfm), false)
    test_utils.assert_eq(tfm.identity, nil)
end)

test_utils.run_test("patch: disabled leaves CJK font horizontal", function()
    vertical.enabled = false
    local tfm = { characters = { [0x4E00] = {} } }
    test_utils.assert_eq(vertical.patch(tfm), false)
    test_utils.assert_eq(tfm.identity, nil)
    vertical.enabled = true
end)

-- ============================================================================
-- compensation
-- ============================================================================

test_utils.run_test("compensation: half glyph width and 0.88 em", function()
    local info = { size = SIZE, chars = { [0x4E00] = { width = SIZE }, [0x3002] = { width = SIZE / 2 } } }
    local dx, dy = vertical.compensation(info, 0x4E00)
    test_utils.assert_eq(dx, SIZE / 2)
    test_utils.assert_eq(dy, math.floor(0.88 * SIZE + 0.5))
    dx = vertical.compensation(info, 0x3002)
    test_utils.assert_eq(dx, SIZE / 4, "uses the glyph's own width")
    dx = vertical.compensation(info, 0x9999)
    test_utils.assert_eq(dx, SIZE / 2, "missing glyph falls back to 1 em")
end)

-- ============================================================================
-- process_list
-- ============================================================================

test_utils.run_test("process_list: vertical glyph offset and TJ breaker", function()
    with_fonts(function()
        local g = glyph(1, 0x4E00)
        g.xoffset = 100
        local head = process_list(g)
        local arr = to_array(head)
        test_utils.assert_eq(#arr, 2)
        test_utils.assert_eq(arr[1].id, WHATSIT, "breaker before glyph")
        test_utils.assert_eq(arr[1].mode, 2, "direct mode literal")
        test_utils.assert_eq(arr[1].data, "")
        test_utils.assert_eq(arr[2], g)
        test_utils.assert_eq(g.xoffset, 100 + SIZE / 2)
        test_utils.assert_eq(g.yoffset, math.floor(0.88 * SIZE + 0.5))
    end)
end)

test_utils.run_test("process_list: horizontal-encoded font untouched", function()
    with_fonts(function()
        local g = glyph(2, 65)
        local head = process_list(g)
        test_utils.assert_eq(head, g)
        test_utils.assert_eq(g.next, nil)
        test_utils.assert_eq(g.xoffset, 0)
        test_utils.assert_eq(g.yoffset, 0)
    end)
end)

test_utils.run_test("process_list: recurses into nested boxes", function()
    with_fonts(function()
        local a, b = glyph(1, 0x4E00), glyph(1, 0x4E00)
        D.setlink(a, b)
        local box = D.new(HLIST, 0)
        box.list = a
        local head = process_list(box)
        test_utils.assert_eq(head, box)
        local arr = to_array(box.list)
        test_utils.assert_eq(#arr, 4, "one breaker per glyph")
        test_utils.assert_eq(arr[1].id, WHATSIT)
        test_utils.assert_eq(arr[2], a)
        test_utils.assert_eq(arr[3].id, WHATSIT)
        test_utils.assert_eq(arr[4], b)
    end)
end)

test_utils.run_test("remember: Lua-defined font without getfont still compensated", function()
    with_fonts(function()
        -- 版心缩放字体：font.define 之后 font.getfont 拿不到（LEARNING 3.4）
        vertical._internal.remember(7, { identity = "vertical", size = SIZE,
            characters = { [0x4E00] = { width = SIZE } } })
        local g = glyph(7, 0x4E00)
        process_list(g)
        test_utils.assert_eq(g.xoffset, SIZE / 2)
    end)
end)

test_utils.run_test("remember: horizontal font ignored", function()
    with_fonts(function()
        vertical._internal.remember(8, { size = SIZE, characters = {} })
        test_utils.assert_eq(font_cache[8], nil)
    end)
end)

print("\nAll font-vertical tests passed!")
