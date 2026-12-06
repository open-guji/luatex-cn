-- Unit tests for hori.luatex-cn-hori-cjkfont（中西文字体分流的字符分类）
-- 只测纯函数 is_cjk：哪些字符换用中文字体。换字体本身由 test/cjkfont_test.py
-- 在真实编译里逐字检查。
local test_utils = require("test.test_utils")
local cjkfont = require("hori.luatex-cn-hori-cjkfont")

local function cp(s) return utf8.codepoint(s) end

test_utils.run_test("is_cjk: 汉字、扩展区、假名、谚文用中文字体", function()
    for _, s in ipairs({ "中", "〇", "㐀", "𠀀", "あ", "ア", "한" }) do
        test_utils.assert_true(cjkfont.is_cjk(cp(s)), s)
    end
end)

test_utils.run_test("is_cjk: 中文标点与全角字符用中文字体", function()
    for _, s in ipairs({ "，", "。", "、", "《", "」", "（", "！", "Ａ", "１" }) do
        test_utils.assert_true(cjkfont.is_cjk(cp(s)), s)
    end
end)

test_utils.run_test("is_cjk: 通用区里的中文标点（“”‘’——……）用中文字体（同 xeCJK）", function()
    for _, s in ipairs({ "“", "”", "‘", "’", "—", "…" }) do
        test_utils.assert_true(cjkfont.is_cjk(cp(s)), s)
    end
end)

test_utils.run_test("is_cjk: 西文字母、数字、ASCII 标点、西文半角字面留在西文字体", function()
    for _, s in ipairs({ "A", "z", "0", ",", ".", "(", "-", "/", "–", "·", "é" }) do
        test_utils.assert_false(cjkfont.is_cjk(cp(s)), s)
    end
end)

test_utils.run_test("is_cjk: 着重号类（•）不换字体，免得列表符号变成中文字体", function()
    test_utils.assert_false(cjkfont.is_cjk(0x2022))
end)

test_utils.run_test("set_class: 用户可改判字符类", function()
    cjkfont.set_class(0x2160, 0x2161, true)   -- Ⅰ Ⅱ
    test_utils.assert_true(cjkfont.is_cjk(0x2160))
    cjkfont.set_class(0x2160, 0x2161, false)
    test_utils.assert_false(cjkfont.is_cjk(0x2161))
end)

print("All hori-cjkfont tests passed.")

test_utils.run_test("register_altmap: 同一张表只登记一次，序号从 1 起", function()
    local a = cjkfont.register_altmap("19968-19968:5;19977-19977:5;")
    local b = cjkfont.register_altmap("19968-19968:5;19977-19977:5;")
    local c = cjkfont.register_altmap("20108-20108:6;")
    test_utils.assert_eq(a, b)
    test_utils.assert_true(c ~= a)
    test_utils.assert_true(a >= 1)
end)
