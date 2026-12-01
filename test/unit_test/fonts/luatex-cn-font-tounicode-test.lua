-- Unit tests for fonts.luatex-cn-font-tounicode（issue #226：竖排标点复制还原）
local test_utils = require('test.test_utils')
local tu = require('tex.fonts.luatex-cn-font-tounicode')

test_utils.run_test("tounicode: vertical forms map back to horizontal punctuation", function()
    local f = { characters = {
        [0xFE41] = {}, [0xFE42] = {}, [0xFE3B] = {}, [0xFE11] = {}, [0x5929] = {},
    } }
    local n = tu.patch(f)
    test_utils.assert_eq(n, 4)
    test_utils.assert_eq(f.characters[0xFE41].tounicode, "300C") -- ﹁ → 「
    test_utils.assert_eq(f.characters[0xFE42].tounicode, "300D") -- ﹂ → 」
    test_utils.assert_eq(f.characters[0xFE3B].tounicode, "3010") -- ︻ → 【
    test_utils.assert_eq(f.characters[0xFE11].tounicode, "3001") -- ︑ → 、
    -- 正文字不动
    test_utils.assert_eq(f.characters[0x5929].tounicode, nil)
end)

test_utils.run_test("tounicode: overrides an existing self-mapping", function()
    local f = { characters = { [0xFE41] = { tounicode = "FE41" } } }
    tu.patch(f)
    test_utils.assert_eq(f.characters[0xFE41].tounicode, "300C")
end)

test_utils.run_test("tounicode: wavy line ﹏ (drawn as a line mark) is left alone", function()
    local f = { characters = { [0xFE4F] = {} } }
    test_utils.assert_eq(tu.patch(f), 0)
    test_utils.assert_eq(f.characters[0xFE4F].tounicode, nil)
end)

test_utils.run_test("tounicode: every target is a single BMP codepoint", function()
    for v, h in pairs(tu.VERT_TO_HORI) do
        test_utils.assert_true(v >= 0xFE10 and v <= 0xFE4F, "source in vertical forms")
        test_utils.assert_true(h < 0x10000, "target in BMP")
    end
end)

test_utils.run_test("tounicode: fonts without characters are ignored", function()
    test_utils.assert_eq(tu.patch({}), 0)
    test_utils.assert_eq(tu.patch(nil), 0)
end)

print("\nAll font-tounicode tests passed!")
