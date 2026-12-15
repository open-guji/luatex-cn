-- luatex-cn-hori-cjkfont.lua
-- 中西文字体分流（横排）：汉字、假名、全角符号与中文标点用中文字体，其余
-- 用当前（西文）字体。
--
-- 做法同 luatexja / xeCJK：TeX 侧每次 \selectfont 时算出「当前中文字体」
-- 的字体号，记在属性 luatexcn@cjkfont 上；这里在 hyphenate 回调里（早于
-- luaotfload 在 pre_linebreak_filter / hpack_filter 里的字形整形，段落与
-- \hbox 都会经过）把中文类字符的字形改用该字体。之后 luaotfload 按新字体
-- 整形，横排管道按新字体量字宽。
--
-- 兼容旧文档：用户没有显式设置中文字体（\setCJKmainfont、fontset= 等）
-- 而当前字体本身就是中文字体（含「一」）时，不改动——过去横排文档直接
-- \setmainfont 一款中文字体，这样排出的结果保持不变。

local punct_table = require("shared.luatex-cn-punct-table")

local M = {}

local D = node.direct

-- ============================================================================
-- 字符分类
-- ============================================================================

-- 按区段判为中文类（与 xeCJK / ctex 的默认 CJK 字符类大致相同）
local CJK_RANGES = {
    { 0x1100, 0x11FF },   -- 谚文字母
    { 0x2E80, 0x2FDF },   -- CJK 部首补充、康熙部首
    { 0x2FF0, 0x2FFF },   -- 汉字结构描述字符
    { 0x3000, 0x303F },   -- CJK 符号和标点
    { 0x3040, 0x30FF },   -- 平假名、片假名
    { 0x3100, 0x312F },   -- 注音符号
    { 0x3130, 0x318F },   -- 谚文兼容字母
    { 0x3190, 0x31FF },   -- 汉文训读、注音扩展、CJK 笔画、片假名扩展
    { 0x3200, 0x33FF },   -- 带圈 CJK 字母月份、CJK 兼容
    { 0x3400, 0x4DBF },   -- 扩展 A
    { 0x4DC0, 0x4DFF },   -- 易经六十四卦
    { 0x4E00, 0x9FFF },   -- 基本区
    { 0xA960, 0xA97F },   -- 谚文扩展 A
    { 0xAC00, 0xD7FF },   -- 谚文音节、扩展 B
    { 0xF900, 0xFAFF },   -- 兼容汉字
    { 0xFE10, 0xFE1F },   -- 竖排形式
    { 0xFE30, 0xFE4F },   -- CJK 兼容形式
    { 0xFF00, 0xFFEF },   -- 半角及全角形式
    { 0x1F200, 0x1F2FF }, -- 带圈表意文字补充
    { 0x20000, 0x3FFFF }, -- 扩展 B 以后、兼容补充
}

-- 中文标点里码位在通用区的（“”‘’——……等）：按共享标点表判定，
-- 西文自带的半角字面（- / · –）不算；着重号类（•）也不算，免得列表符号换字体
local SKIP_PUNCT_CLASSES = { emphasis = true }

local cache = {}

--- 是否中文类字符（换用中文字体）
function M.is_cjk(c)
    local v = cache[c]
    if v ~= nil then return v end
    v = false
    for i = 1, #CJK_RANGES do
        local r = CJK_RANGES[i]
        if c >= r[1] and c <= r[2] then v = true break end
    end
    if not v and c >= 0x2000 then
        local cls = punct_table.class_of(c)
        if cls and not SKIP_PUNCT_CLASSES[cls]
            and not (punct_table.is_western_form and punct_table.is_western_form(c)) then
            v = true
        end
    end
    cache[c] = v
    return v
end

-- 用户自定义字符类（\ctexset{declarecharrange} 等以后接入）：c → true/false
function M.set_class(first, last, is_cjk)
    for c = first, last do cache[c] = is_cjk end
end

-- ============================================================================
-- 状态
-- ============================================================================

-- 用户是否显式设置过中文字体（TeX 侧 \setCJKmainfont / fontset= 时置真）
M.explicit = false

local ATTR -- 在 register() 里取
local unset = -0x7FFFFFFF

-- 字体是否自带汉字（含「一」）：缓存
local font_has_han = {}
local function is_cjk_font(fid)
    local v = font_has_han[fid]
    if v == nil then
        local f = font.getfont(fid)
        v = (f and f.characters and f.characters[0x4E00]) and true or false
        font_has_han[fid] = v
    end
    return v
end

-- 分区备用字体（luatexja 的 AlternateFont、ctex 的 declarecharrange）：
-- TeX 端按「当前字体族/系列/形状/字号」登记一张表 {{lo, hi, fid}, ...}，
-- 属性里存表的序号。落在区间里的中文字形改用对应字体。
local ALT_ATTR
local alt_maps = {}
local alt_index = {}

--- spec = "lo-hi:fid;lo-hi:fid;..."（同一区间可重复，先登记者优先）
function M.register_altmap(spec)
    local i = alt_index[spec]
    if i then return i end
    local map = {}
    for lo, hi, fid in spec:gmatch("(%d+)%-(%d+):(%d+)") do
        map[#map + 1] = { tonumber(lo), tonumber(hi), tonumber(fid) }
    end
    i = #alt_maps + 1
    alt_maps[i] = map
    alt_index[spec] = i
    return i
end

local function alt_font(n, c)
    if not ALT_ATTR then return nil end
    local v = D.get_attribute(n, ALT_ATTR)
    local map = v and alt_maps[v]
    if not map then return nil end
    for _, r in ipairs(map) do
        if c >= r[1] and c <= r[2] then return r[3] end
    end
    return nil
end

--- 把中文类字形改用属性里的中文字体。返回改动的字形数（测试用）。
function M.apply(head_d)
    local changed = 0
    local explicit = M.explicit
    for n, c, fid in D.traverse_glyph(head_d) do
        if M.is_cjk(c) then
            local af = alt_font(n, c)
            if af and af > 0 then
                if af ~= fid then
                    D.setfont(n, af)
                    changed = changed + 1
                end
                goto next_glyph
            end
            local cf = D.get_attribute(n, ATTR)
            if cf and cf ~= unset and cf > 0 and cf ~= fid then
                if explicit or not is_cjk_font(fid) then
                    D.setfont(n, cf)
                    changed = changed + 1
                end
            end
        end
        ::next_glyph::
    end
    return changed
end

-- ============================================================================
-- 回调
-- ============================================================================

local CALLBACK = "luatexcn.hori.cjkfont"
local registered = false

local function hyphenate(head, tail)
    M.apply(D.todirect(head))
    -- hyphenate 回调一旦注册，TeX 就不再自己断词；只有我们一个时由我们调用
    local list = luatexbase.callback_descriptions("hyphenate")
    if #list == 1 then
        lang.hyphenate(head, tail)
    end
end

function M.register(attr_name, alt_attr_name)
    if alt_attr_name then ALT_ATTR = luatexbase.attributes[alt_attr_name] end
    if registered then return end
    ATTR = luatexbase.attributes[attr_name]
    luatexbase.add_to_callback("hyphenate", hyphenate, CALLBACK)
    registered = true
end

return M
