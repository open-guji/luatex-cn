-- luatex-cn-hori-pipeline.lua
-- Node pipeline for the horizontal (clreq) backend.
--
-- pre_linebreak_filter (H1): walks each paragraph and inserts, at every
-- CJK-involved character boundary, the penalty / adjustable glue decided by
-- hori-spacing.lua; Western word spaces get tagged with the western_word
-- adjustment class (clreq 挤压第 2 级 / 拉伸第 1 级). TeX's line breaker then
-- handles break search globally (禁则 = penalty, 可调空间 = glue).
--
-- post_linebreak_filter (H2/H3): re-distributes each line's surplus or
-- shortfall by clreq priority via hori-adjust-line.lua (overriding TeX's
-- proportional distribution, reclaiming the line-final punctuation blank),
-- then draws the inter-line marks (专名号/书名号甲式/着重号) via
-- hori-linemark.lua.
--
-- Standalone: depends only on tex/shared/ and the hori/ siblings (never on
-- the vertical engine's core/).

local spacing = require("hori.luatex-cn-hori-spacing")
local adjust_line = require("hori.luatex-cn-hori-adjust-line")
local linemark = require("hori.luatex-cn-hori-linemark")
local punct_table = require("shared.luatex-cn-punct-table")
local punct_anchors = require("shared.luatex-cn-punct-anchors")
local cjkfont = require("hori.luatex-cn-hori-cjkfont")

local pipeline = {}

local D = node.direct
local GLYPH = node.id("glyph")
local GLUE = node.id("glue")
local KERN = node.id("kern")
local PENALTY = node.id("penalty")
local WHATSIT = node.id("whatsit")
local MATH = node.id("math")
local HLIST = node.id("hlist")

-- Adjustment-class attribute for the H2 redistribution pass
local ATTR_ADJUST_CLASS = luatexbase.attributes.cnhoriadjustclass
    or luatexbase.new_attribute("cnhoriadjustclass")
pipeline.ATTR_ADJUST_CLASS = ATTR_ADJUST_CLASS

-- Runtime options (set via setup)
local opts = {
    style = "mainland",
    level = "basic",
    cjk_latin_space = true,
    inter_cjk_stretch = 0.05,
    line_adjust = true,          -- H2 priority redistribution on/off
    line_end_punct = "compress", -- "compress" | "natural"
    quote_style = "keep",        -- "keep" | "auto" | "curly" | "corner"
    hanging_punct = false,       -- 行尾点号悬挂 (opt-in)
    avoid_orphan_char = true,    -- H5 段末孤字避免 (clreq: 前行借字)
    last_line = "left",          -- H5 段末行对齐: left|center|right|justify
    adjacent_punct = "1.5",      -- 连续标点缩减: "1.5"|"1"|"natural"
    line_start_bracket = "trim", -- 行首开始夹注符号: trim|natural
    cjk_space = "remove",        -- 汉字之间的源码空格: remove|keep（ctex space 选项）
    punct_width = "full",        -- 标点宽度方案: full|half|kaiming（ctex punct 选项）
}

-- Resolved quote conversion target ("curly"/"corner"/nil). clreq 引号体例:
-- 简体横排用弯引号（先双后单），台湾用传统引号（先单后双）。默认 keep
-- （不改动来稿用字，体例转换须用户显式开启）；auto 按 style 选择。
local quote_target = nil

local function resolve_quote_target()
    local q = opts.quote_style
    if q == "curly" or q == "corner" then
        quote_target = q
    elseif q == "keep" then
        quote_target = nil
    else -- auto
        if opts.style == "taiwan" then
            quote_target = "corner"
        elseif opts.style == "mainland" then
            quote_target = "curly"
        else
            quote_target = nil
        end
    end
end

--- Configure the pipeline.
-- @param o (table) { style, level, cjk_latin_space, inter_cjk_stretch,
--   line_adjust, line_end_punct, quote_style, hanging_punct }
function pipeline.setup(o)
    if not o then return end
    if o.style ~= nil then opts.style = o.style end
    if o.level ~= nil then opts.level = o.level end
    if o.cjk_latin_space ~= nil then opts.cjk_latin_space = o.cjk_latin_space end
    if o.inter_cjk_stretch ~= nil then opts.inter_cjk_stretch = o.inter_cjk_stretch end
    if o.line_adjust ~= nil then opts.line_adjust = o.line_adjust end
    if o.line_end_punct ~= nil then opts.line_end_punct = o.line_end_punct end
    if o.quote_style ~= nil then opts.quote_style = o.quote_style end
    if o.hanging_punct ~= nil then opts.hanging_punct = o.hanging_punct end
    if o.avoid_orphan_char ~= nil then opts.avoid_orphan_char = o.avoid_orphan_char end
    if o.last_line ~= nil then opts.last_line = o.last_line end
    if o.adjacent_punct ~= nil then opts.adjacent_punct = o.adjacent_punct end
    if o.line_start_bracket ~= nil then opts.line_start_bracket = o.line_start_bracket end
    if o.cjk_space ~= nil then opts.cjk_space = o.cjk_space end
    if o.punct_width ~= nil then opts.punct_width = o.punct_width end
    resolve_quote_target()
end

-- Interword space glue subtypes (LuaTeX: spaceskip / xspaceskip; ordinary
-- font spaces are emitted as spaceskip)
local SPACE_SUBTYPES = { [13] = true, [14] = true }

local function em_size(glyph_d)
    local fid = D.getfield(glyph_d, "font")
    local f = fid and font.getfont(fid)
    return (f and f.size) or 655360  -- fallback 10pt
end

-- 字距（ctex \ziju）：每个字形带的属性值（sp）加到其后的汉字间 glue 上。
-- 属性由 ctex 兼容层在 \selectfont 时按 \ziju × \ccwd 设置，未设置时为空。
local ziju_attr = nil
local function ziju_of(glyph_d)
    if not ziju_attr then
        ziju_attr = luatexbase.attributes and luatexbase.attributes["luatexcn@ziju@attr"]
        if not ziju_attr then return 0 end
    end
    local v = D.get_attribute(glyph_d, ziju_attr)
    if not v or v == -0x7FFFFFFF then return 0 end
    return v
end
pipeline.ziju_of = ziju_of

-- 用户指定的汉字间 / 中西文间 glue（luatexja 的 kanjiskip / xkanjiskip，
-- ctex 的 CJKecglue）。TeX 端把 {width, stretch, shrink}（sp）登记在这里，
-- 属性里只存序号；没设置时用 clreq 默认（spacing.boundary）。
local skip_specs = {}
local skip_index = {}
-- sto / sho：伸缩的无限阶（fil=1、fill=2、filll=3），缺省 0
function pipeline.register_skip(w, st, sh, sto, sho)
    sto, sho = sto or 0, sho or 0
    local key = w .. "/" .. st .. "/" .. sh .. "/" .. sto .. "/" .. sho
    local i = skip_index[key]
    if not i then
        i = #skip_specs + 1
        skip_specs[i] = { width = w, stretch = st, shrink = sh,
                          stretch_order = sto, shrink_order = sho }
        skip_index[key] = i
    end
    return i
end
local skip_attrs = {}
local function user_skip(glyph_d, name)
    local a = skip_attrs[name]
    if not a then
        a = luatexbase.attributes and luatexbase.attributes[name]
        if not a then return nil end
        skip_attrs[name] = a
    end
    local v = D.get_attribute(glyph_d, a)
    return v and skip_specs[v] or nil
end
pipeline.user_skip = user_skip

local function make_penalty(value)
    local p = D.new(PENALTY)
    D.setfield(p, "penalty", value)
    return p
end

local function make_glue(width_sp, stretch_sp, shrink_sp, class_name)
    local g = D.new(GLUE)
    D.setfield(g, "width", width_sp)
    D.setfield(g, "stretch", stretch_sp)
    D.setfield(g, "shrink", shrink_sp)
    local code = spacing.ADJUST_CLASS_CODES[class_name]
    if code then
        D.set_attribute(g, ATTR_ADJUST_CLASS, code)
    end
    return g
end

-- Nodes transparent when walking for the previous/next glyph
local TRANSPARENT = {
    [KERN] = true, [GLUE] = true, [PENALTY] = true, [WHATSIT] = true,
}

local function prev_glyph_of(n)
    local p = D.getprev(n)
    while p do
        local id = D.getid(p)
        if id == GLYPH then return p end
        if not TRANSPARENT[id] then return nil end
        p = D.getprev(p)
    end
    return nil
end

-- 段末孤字避免（clreq H5: 段落最后一行不宜只剩一个汉字，孤字可带
-- 后随标点）：在段末「内容字」前的断点补 penalty 10000。TeX 的全局
-- 断行随之把前一行的字借到末行（前行借字），末行至少两字。
local function protect_paragraph_end(head_d)
    -- 最后一个字形（跳过段尾的 glue/penalty 等）
    local n = D.tail(head_d)
    while n and D.getid(n) ~= GLYPH do
        if not TRANSPARENT[D.getid(n)] then return end
        n = D.getprev(n)
    end
    if not n then return end
    -- 跳过末尾标点串，得到段末内容字
    local content = n
    while content do
        local c = D.getfield(content, "char")
        if not c or spacing.kind(c) ~= "cjk_punct" then break end
        content = prev_glyph_of(content)
    end
    if not content then return end
    local cc = D.getfield(content, "char")
    if not cc or spacing.kind(cc) ~= "cjk" then return end
    -- 内容字之前最近的断点 glue；其前已有禁断 penalty 则天然受保护
    local g = D.getprev(content)
    while g and (D.getid(g) == KERN or D.getid(g) == WHATSIT) do
        g = D.getprev(g)
    end
    if not g or D.getid(g) ~= GLUE then return end
    local before = D.getprev(g)
    if before and D.getid(before) == PENALTY
        and D.getfield(before, "penalty") >= 10000 then
        return
    end
    -- 须有前字可借
    if not prev_glyph_of(g) then return end
    D.insert_before(head_d, g, make_penalty(10000))
end

--- Process one node list: insert boundary nodes between adjacent glyphs.
-- Boundaries are only considered between glyphs separated by nothing or by
-- font kerns; an existing glue or penalty between two glyphs means the
-- document (or TeX) already decided that boundary — leave it alone. Math is
-- skipped wholesale; boxes/discretionaries reset the boundary context.
--
-- Insertion is done by relinking between the current node's predecessor and
-- the current node; since a boundary always has a preceding glyph, the list
-- head never changes.
-- @param head_d (direct node) list head
-- @return (direct node) list head (unchanged)
-- clreq 字面分布（度量锚定，共享层 punct-anchors）：把点号/中点类的墨迹
-- 挪到本风格的规范位置——中国大陆式靠左下（GB 惯例）、台湾式居中。字体把
-- 墨迹画在哪是字体的设计惯例（TW-Kai 两向居中、思源宋体左下），排版
-- 风格不应随字体漂移：中国大陆式文档用 TW-Kai 时点号也应落到左下，台湾式
-- 文档用思源宋体时也应居中。xoffset/yoffset 只挪字面不动 advance，
-- 对断行、间隙与 H2 二次分配均无影响。style=none / 无 bbox 时不动。
local function apply_ink_anchor(g)
    local c = D.getfield(g, "char")
    if not c then return end
    -- 先查锚点表（一次哈希查找），绝大多数字形（汉字/西文）在此返回，
    -- 不触碰 font.getfont
    if not punct_anchors.anchor(c, opts.style, "horizontal") then return end
    local fid = D.getfield(g, "font")
    local f = fid and font.getfont(fid)
    local desc = f and f.descriptions and f.descriptions[c]
    local bb = desc and desc.boundingbox
    local dx, dy = punct_anchors.offsets(c, opts.style, "horizontal",
        bb, (f and f.units_per_em) or 1000, f and f.size)
    if dx then
        D.setfield(g, "xoffset", dx)   -- 绝对写入：重复处理幂等
        D.setfield(g, "yoffset", dy)
    end
end
pipeline.apply_ink_anchor = apply_ink_anchor

-- 汉字之间的源码空格（多为源码换行）：中文排版里没有词间空格，ctex/xeCJK
-- 与 luatexja 都把它丢掉。只删「两侧紧挨着中文字形」的空格 glue；中西文
-- 之间的空格保留（作西文词距，见下方 western_word）。
-- 全角点号与结束夹注符号（，。；）」』” 等）自带一侧空白，其后的源码空格
-- 同样丢掉，后面接什么都一样（西文、公式、盒子）：「中文， abc」排成
-- 「中文，abc」，同 xeCJK。开始夹注符号前、西文后的空格（abc （中））保留。
local function ends_with_blank(c)
    if not cjkfont.is_cjk(c) then return false end
    return punct_table.is_point(c) or punct_table.class_of(c) == "close"
end

local function is_removable_cjk_space(g, prev_glyph)
    if opts.cjk_space ~= "remove" or not prev_glyph then return false end
    if not SPACE_SUBTYPES[D.getsubtype(g)] then return false end
    local a = D.getfield(prev_glyph, "char")
    if a and ends_with_blank(a) then return true end
    local nxt = D.getnext(g)
    if not nxt or D.getid(nxt) ~= GLYPH then return false end
    local c = D.getfield(nxt, "char")
    return a and c and cjkfont.is_cjk(a) and cjkfont.is_cjk(c) or false
end
pipeline.is_removable_cjk_space = is_removable_cjk_space

-- 在 prev_node 与 curr 之间按边界 a|c 插入 [penalty] glue。ref 是取字号与
-- 用户 kanjiskip / xkanjiskip / 字距属性的字形（通常是前一个字形）。
local function insert_boundary(prev_node, curr, a, c, ref)
    local action = spacing.boundary(a, c, opts)
    if not (action and action.glue) then return end
    local em = em_size(ref)
    local g = make_glue(
        math.floor(action.glue.width * em + 0.5),
        math.floor(action.glue.stretch * em + 0.5),
        math.floor(action.glue.shrink * em + 0.5),
        action.glue.class)
    local both_cjk = action.glue.class == "fallback"
        and cjkfont.is_cjk(a) and cjkfont.is_cjk(c)
    -- kanjiskip 只替换两个非标点中文字符之间的 glue：标点旁的
    -- glue 带着 clreq 的标点挤压量，不能被覆盖（同 luatexja：
    -- 有 JFM glue 处不插 kanjiskip）
    local spec = (both_cjk and not punct_table.class_of(a)
            and not punct_table.class_of(c)
            and user_skip(ref, "luatexcn@kanjiskip@attr"))
        or (action.glue.class == "cjk_western"
            and user_skip(ref, "luatexcn@xkanjiskip@attr"))
    if spec then
        D.setfield(g, "width", spec.width)
        D.setfield(g, "stretch", spec.stretch)
        D.setfield(g, "shrink", spec.shrink)
        if (spec.stretch_order or 0) > 0 then
            D.setfield(g, "stretch_order", spec.stretch_order)
        end
        if (spec.shrink_order or 0) > 0 then
            D.setfield(g, "shrink_order", spec.shrink_order)
        end
    end
    if both_cjk then
        local z = ziju_of(ref)
        if z ~= 0 then
            D.setfield(g, "width", D.getfield(g, "width") + z)
        end
    end
    -- prev_node → [penalty] → glue → curr
    if action.penalty then
        local p = make_penalty(action.penalty)
        D.setlink(prev_node, p)
        D.setlink(p, g)
    else
        D.setlink(prev_node, g)
    end
    D.setlink(g, curr)
end

-- 盒子里第一个 / 最后一个字形（深入嵌套的 hlist；遇到 vlist、rule、glue、
-- 升降过的盒子就算不透明，返回 nil）。\mbox{a}、\textcolor 外包的盒子等与正文之间的
-- 边界按盒内首尾字符处理，同 xeCJK（#998）与 luatexja。
local function edge_glyph(list, from_end)
    local n = from_end and list and D.tail(list) or list
    while n do
        local id = D.getid(n)
        if id == GLYPH then return n end
        if id == HLIST then
            -- 升降过的盒子（上标、脚注标记）不算正文边界
            if (D.getfield(n, "shift") or 0) ~= 0 then return nil end
            local inner = D.getfield(n, "list")
            if inner then return edge_glyph(inner, from_end) end
            if D.getfield(n, "width") ~= 0 then return nil end
        elseif id == GLUE or not TRANSPARENT[id] then
            -- 盒边已有 glue（\mbox{a }、\footnotemark 尾部）：间距由它决定
            return nil
        end
        -- 不能写成 from_end and getprev(n) or getnext(n)：倒着走到表头时
        -- getprev 为 nil，会转去 getnext，来回打转
        if from_end then n = D.getprev(n) else n = D.getnext(n) end
    end
    return nil
end

-- 公式在边界上按西文字母看待（clreq：汉字与西文字母、数字之间加 1/4 em；
-- xeCJK、luatexja 都在汉字与行内公式之间加间距）
local MATH_AS_CHAR = 0x61

function pipeline.process(head_d)
    local prev_glyph = nil
    local prev_node = nil     -- node immediately before curr in the walk
    local blocked = false     -- an intervening glue/penalty blocks insertion
    local virt_char = nil     -- 前面是公式或盒子：按它的末字符（公式按西文）判边界
    local math_level = 0

    local curr = head_d
    while curr do
        local id = D.getid(curr)

        if id == MATH then
            -- subtype 0 = math on, 1 = math off
            if D.getsubtype(curr) == 0 then
                if math_level == 0 and not blocked and prev_glyph then
                    local a = D.getfield(prev_glyph, "char")
                    if a then
                        insert_boundary(prev_node, curr, a, MATH_AS_CHAR, prev_glyph)
                    end
                end
                math_level = math_level + 1
                prev_glyph = nil
                virt_char = nil
            else
                math_level = math_level - 1
                if math_level < 0 then math_level = 0 end
                prev_glyph = nil
                virt_char = (math_level == 0) and MATH_AS_CHAR or nil
                blocked = false
            end
        elseif math_level > 0 then
            -- inside math: ignore everything
        elseif id == GLYPH then
            -- Opt-in quote style conversion (clreq 引号体例). Depth/role are
            -- preserved by the shared 1:1 map, so boundary decisions below
            -- see the converted character.
            if quote_target then
                local c0 = D.getfield(curr, "char")
                local conv = c0 and punct_table.quote_convert(c0, quote_target)
                if conv then D.setfield(curr, "char", conv) end
            end
            apply_ink_anchor(curr)
            if not blocked and (prev_glyph or virt_char) then
                local a = prev_glyph and D.getfield(prev_glyph, "char") or virt_char
                local c = D.getfield(curr, "char")
                if a and c then
                    insert_boundary(prev_node, curr, a, c, prev_glyph or curr)
                end
            end
            prev_glyph = curr
            virt_char = nil
            blocked = false
        elseif id == KERN or id == WHATSIT then
            -- transparent for boundary purposes (font kerns, marks)
        elseif id == HLIST and not D.getfield(curr, "list")
            and D.getfield(curr, "width") == 0 then
            -- 空盒子（\null = \hbox{}；\verb、\leavevmode\null 都会放一个）
            -- 不占位也没有内容，不应挡住边界：否则「，\verb|x|」处没有断点、
            -- 「八\verb|x|」处没有中西间距。保留 prev_glyph，同 kern。
        elseif id == GLUE and not blocked and prev_node == prev_glyph
            and is_removable_cjk_space(curr, prev_glyph) then
            local nxt = D.getnext(curr)
            if nxt and D.getid(nxt) == GLYPH then
                -- 删去后两字直接相邻，下一轮按普通边界处理（断点与挤压）
                D.setlink(prev_node, nxt)
                D.flush_node(curr)
                curr = nxt
                goto continue
            end
            -- 后面是公式、盒子等：留一个零宽 glue 作断点
            D.setfield(curr, "width", 0)
            D.setfield(curr, "stretch", 0)
            D.setfield(curr, "shrink", 0)
            blocked = true
        elseif id == GLUE or id == PENALTY then
            -- The boundary already has spacing/break semantics; skip it.
            -- Word spaces (from source blanks) get the western_word class so
            -- the H2 pass manages them at clreq 挤压第 2 级 / 拉伸第 1 级.
            -- clreq 数值界限按汉字宽夹紧：西文词距最小可挤到 1/4 汉字宽、
            -- 最大可拉到半个汉字宽（字体自身弹性越界时收窄）。
            if id == GLUE and SPACE_SUBTYPES[D.getsubtype(curr)]
                and D.getfield(curr, "width") > 0
                and not D.get_attribute(curr, ATTR_ADJUST_CLASS) then
                D.set_attribute(curr, ATTR_ADJUST_CLASS,
                    spacing.ADJUST_CLASS_CODES.western_word)
                if prev_glyph then
                    local em = em_size(prev_glyph)
                    -- The bounds only narrow the font's own elasticity;
                    -- a space whose natural width already lies outside them
                    -- (Source Sans 3: 0.2 em) keeps its shrink/stretch as
                    -- is — clamping to min(w, floor) would zero it, and a
                    -- line of Western words could then never compress:
                    -- overfull instead of a slightly tighter line.
                    local w = D.getfield(curr, "width")
                    local floor_w = math.floor(0.25 * em)
                    if w >= floor_w and w - D.getfield(curr, "shrink") < floor_w then
                        D.setfield(curr, "shrink", w - floor_w)
                    end
                    local ceil_w = math.floor(0.5 * em)
                    if w <= ceil_w and w + D.getfield(curr, "stretch") > ceil_w then
                        D.setfield(curr, "stretch", ceil_w - w)
                    end
                end
            end
            blocked = true
        elseif id == HLIST and (D.getfield(curr, "shift") or 0) == 0 then
            -- 有内容的盒子：按盒内首尾字符判两侧边界（升降过的盒子走下面的
            -- 「重置」分支）
            local list = D.getfield(curr, "list")
            local first = edge_glyph(list, false)
            local last = edge_glyph(list, true)
            if first and not blocked and prev_glyph then
                insert_boundary(prev_node, curr, D.getfield(prev_glyph, "char"),
                    D.getfield(first, "char"), prev_glyph)
            end
            prev_glyph = nil
            virt_char = last and D.getfield(last, "char") or nil
            blocked = false
        else
            -- vlists, discretionaries, rules, dirs, ...: reset context
            prev_glyph = nil
            virt_char = nil
            blocked = false
        end

        prev_node = curr
        curr = D.getnext(curr)
        ::continue::
    end

    return head_d
end

-- ============================================================================
-- Callback registration
-- ============================================================================

local CALLBACK_NAME = "luatexcn.hori.pre_linebreak"
local POST_CALLBACK_NAME = "luatexcn.hori.post_linebreak"
local HPACK_CALLBACK_NAME = "luatexcn.hori.hpack"
local enabled = false

local function pre_linebreak(head, groupcode)
    local d = D.todirect(head)
    d = pipeline.process(d)
    if opts.avoid_orphan_char then
        protect_paragraph_end(d)
    end
    return D.tonode(d)
end

-- Exposed for unit tests
pipeline.protect_paragraph_end = protect_paragraph_end

-- 水平盒子（\hbox、\mbox、表格的 l/c/r 单元格、ctex 标题里的盒子……）不经
-- 断行，但字与字之间的规则一样：标点宽度与连排缩减、中西间距、汉字间源码
-- 空格（同 xeCJK / luatexja 对盒子也生效）。没有断行，行内调整（H2）与段末
-- 孤字不适用。重复处理是安全的：已插入的 glue / penalty 会挡住同一边界。
local function hpack(head, groupcode)
    local d = D.todirect(head)
    d = pipeline.process(d)
    return D.tonode(d)
end

local function post_linebreak(head, groupcode)
    local d = D.todirect(head)
    if opts.line_adjust then
        d = adjust_line.process_lines(d, ATTR_ADJUST_CLASS, opts)
    end
    d = linemark.decorate(d)
    return D.tonode(d)
end

--- Register the pre/post_linebreak_filter pair (idempotent).
function pipeline.enable()
    if enabled then return end
    luatexbase.add_to_callback("pre_linebreak_filter", pre_linebreak, CALLBACK_NAME)
    luatexbase.add_to_callback("post_linebreak_filter", post_linebreak, POST_CALLBACK_NAME)
    luatexbase.add_to_callback("hpack_filter", hpack, HPACK_CALLBACK_NAME)
    enabled = true
end

--- Remove the callbacks (for tests / package unloading).
function pipeline.disable()
    if not enabled then return end
    luatexbase.remove_from_callback("pre_linebreak_filter", CALLBACK_NAME)
    luatexbase.remove_from_callback("post_linebreak_filter", POST_CALLBACK_NAME)
    luatexbase.remove_from_callback("hpack_filter", HPACK_CALLBACK_NAME)
    enabled = false
end

return pipeline
