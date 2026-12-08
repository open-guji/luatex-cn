-- Unit tests for core.luatex-cn-core-textflow (white-box via _internal)
-- Covers the column-wrap guards around place_textflow_segment:
--   1. Wrap before placing when the column has no room for the first node
--      (glyph would protrude beyond the column bottom border).
--   2. Clear just_wrapped_column once textflow content is placed, and the
--      matching smart-break empty-column guard in layout-grid.
local test_utils = require("test.test_utils")

-- Mock hooks module (required by layout-grid)
_G.core = _G.core or {}
_G.core.hooks = _G.core.hooks or {}
_G.core.hooks.is_reserved_column = function(col, interval)
    return col % (interval + 1) == interval
end
package.loaded['core.luatex-cn-hooks'] = {
    is_reserved_column = _G.core.hooks.is_reserved_column,
    get_plugins = function() return {} end,
}

local textflow = require("core.luatex-cn-core-textflow")
local layout_grid = require("core.luatex-cn-layout-grid")
local constants = require("core.luatex-cn-constants")
local D = node.direct

local GH = 655360  -- 10pt grid height

-- Helper: build a textflow glyph node
local function make_tf_glyph(char)
    local g = D.new(constants.GLYPH)
    D.setfield(g, "char", char or 0x4E00)
    D.set_attribute(g, constants.ATTR_JIAZHU, 1)
    return g
end

-- Helper: minimal ctx/params/callbacks for place_textflow_segment
local function make_env(overrides)
    local line_limit = 20
    local ctx = {
        cur_row = 0,
        cur_y_sp = 0,
        cur_col = 0,
        cur_page = 0,
        cur_band = 0,
        p_cols = 10,
        shift_x = 0,
        shift_y = 0,
        half_thickness = 0,
        col_height_sp = line_limit * GH,
        auto_column_wrap = true,
        just_wrapped_column = false,
        params = { grid_width = GH },
    }
    local params = {
        grid_height = GH,
        grid_width = GH,
        effective_limit = line_limit,
        line_limit = line_limit,
        r_indent = 0,
        base_indent = 0,
        first_indent = -1,
        textflow_mode = 0,
        block_id = nil,
    }
    if overrides then
        for k, v in pairs(overrides) do ctx[k] = v end
    end
    local wrap_count = 0
    local callbacks = {
        wrap = function()
            wrap_count = wrap_count + 1
            ctx.cur_col = ctx.cur_col + 1
            ctx.cur_row = 0
            ctx.cur_y_sp = 0
        end,
        get_indent = function() return 0 end,
    }
    return ctx, params, callbacks, function() return wrap_count end
end

-- ============================================================================
-- _internal exports
-- ============================================================================

test_utils.run_test("textflow: _internal exported", function()
    test_utils.assert_type(textflow._internal, "table")
    test_utils.assert_type(textflow._internal.place_textflow_segment, "function")
end)

test_utils.run_test("get_node_h: falls back to default grid height", function()
    test_utils.assert_eq(textflow._internal.get_node_h(nil, 1, GH), GH)
    test_utils.assert_eq(textflow._internal.get_node_h({ [1] = 2 * GH }, 1, GH), 2 * GH)
    test_utils.assert_eq(textflow._internal.get_node_h({ [1] = 2 * GH }, 2, GH), GH)
end)

-- ============================================================================
-- Fix 1: wrap before placing when column has no room for the first node
-- ============================================================================

test_utils.run_test("place: full column wraps before placing first node", function()
    local ctx, params, callbacks, wraps = make_env({
        cur_row = 20,             -- column completely full
        cur_y_sp = 20 * GH,
    })
    local layout_map = {}
    local g = make_tf_glyph()
    textflow._internal.place_textflow_segment(ctx, { g }, layout_map, params, callbacks, nil)

    test_utils.assert_eq(wraps(), 1)  -- wrapped once before placing
    local entry = layout_map[g]
    test_utils.assert_type(entry, "table")
    test_utils.assert_eq(entry.col, 1)   -- placed in the NEXT column
    test_utils.assert_eq(entry.y_sp, 0)  -- at the top, not beyond the border
end)

test_utils.run_test("place: column with room does not wrap", function()
    local ctx, params, callbacks, wraps = make_env({
        cur_row = 5,
        cur_y_sp = 5 * GH,
    })
    local layout_map = {}
    local g = make_tf_glyph()
    textflow._internal.place_textflow_segment(ctx, { g }, layout_map, params, callbacks, nil)

    test_utils.assert_eq(wraps(), 0)
    local entry = layout_map[g]
    test_utils.assert_eq(entry.col, 0)
    test_utils.assert_eq(entry.y_sp, 5 * GH)
end)

test_utils.run_test("place: no wrap guard when auto_column_wrap disabled", function()
    local ctx, params, callbacks, wraps = make_env({
        cur_row = 20,
        cur_y_sp = 20 * GH,
        auto_column_wrap = false,  -- digital mode: never auto-wrap
    })
    local layout_map = {}
    local g = make_tf_glyph()
    textflow._internal.place_textflow_segment(ctx, { g }, layout_map, params, callbacks, nil)

    test_utils.assert_eq(wraps(), 0)
    test_utils.assert_eq(layout_map[g].col, 0)
end)

-- ============================================================================
-- Fix 2a: just_wrapped_column cleared when textflow places content
-- ============================================================================

test_utils.run_test("place: clears just_wrapped_column after placing", function()
    local ctx, params, callbacks = make_env({
        just_wrapped_column = true,
    })
    local layout_map = {}
    textflow._internal.place_textflow_segment(ctx, { make_tf_glyph() }, layout_map, params, callbacks, nil)
    test_utils.assert_eq(ctx.just_wrapped_column, false)
end)

test_utils.run_test("place: empty node list keeps just_wrapped_column", function()
    local ctx, params, callbacks = make_env({
        just_wrapped_column = true,
    })
    textflow._internal.place_textflow_segment(ctx, {}, {}, params, callbacks, nil)
    test_utils.assert_eq(ctx.just_wrapped_column, true)
end)

-- ============================================================================
-- Fix 2b: smart-break empty-column guard only discards pending state when
-- the column is truly empty (just_wrapped_column still true)
-- ============================================================================

-- Helper: ctx for handle_penalty_node (mirrors layout-grid-test's make_penalty_ctx)
local function make_penalty_ctx(overrides)
    local ctx = {
        cur_row = 0,
        cur_col = 0,
        cur_page = 1,
        cur_y_sp = 0,
        page_has_content = true,
        cur_column_indent = 0,
        occupancy = {},
        just_wrapped_column = false,
        col_widths_sp = {},
        banxin_registry = {},
        p_cols = 10,
        n_bands = 1,
        params = { banxin_on = false },
    }
    if overrides then
        for k, v in pairs(overrides) do ctx[k] = v end
    end
    _G.page = _G.page or {}
    _G.content = _G.content or {}
    return ctx
end

-- Helper: smart-break penalty followed by a normal (non-textflow) glyph
local function make_smart_break()
    local p = D.new(constants.PENALTY)
    D.setfield(p, "penalty", constants.PENALTY_SMART_BREAK)
    local g = D.new(constants.GLYPH)
    D.setfield(g, "char", 0x4E8C)
    D.setlink(p, g)
    return p
end

test_utils.run_test("smart-break: truly empty column discards pending state", function()
    local ctx = make_penalty_ctx({
        cur_row = 0,
        textflow_pending_sub_col = 1,
        textflow_pending_row_used = 2,
        just_wrapped_column = true,  -- nothing placed since the wrap
    })
    layout_grid._internal.handle_penalty_node(make_smart_break(), ctx, GH, 0, 0, 10, function() end)

    test_utils.assert_eq(ctx.textflow_pending_sub_col, nil)
    test_utils.assert_eq(ctx.textflow_pending_row_used, nil)
    test_utils.assert_eq(ctx.cur_row, 0)  -- no advance, no wrap
    test_utils.assert_eq(ctx.cur_col, 0)
end)

test_utils.run_test("smart-break: column with textflow content flushes pending and wraps", function()
    local ctx = make_penalty_ctx({
        cur_row = 0,
        textflow_pending_sub_col = 1,
        textflow_pending_row_used = 2,
        just_wrapped_column = false,  -- textflow HAS placed content here
    })
    layout_grid._internal.handle_penalty_node(make_smart_break(), ctx, GH, 0, 0, 10, function() end)

    -- Pending rows flushed (cur_row advanced) then wrapped to next column
    test_utils.assert_eq(ctx.textflow_pending_sub_col, nil)
    test_utils.assert_eq(ctx.textflow_pending_row_used, nil)
    test_utils.assert_eq(ctx.cur_col, 1)  -- wrap happened
    test_utils.assert_eq(ctx.cur_row, 0)  -- new column starts at top
end)

test_utils.run_test("push_style: n_char is stored for layout-time grid height (issue #82)", function()
    local style_registry = require("util.luatex-cn-style-registry")
    local id = textflow.push_style(nil, "20pt", nil, nil, true, nil, nil, 20)
    test_utils.assert_eq(style_registry.get(id).textflow_n_char, 20)
    test_utils.assert_eq(style_registry.get(id).textflow_grid_height, nil)
    textflow.pop_style()
end)

test_utils.run_test("push_style: explicit grid height wins over n_char", function()
    local style_registry = require("util.luatex-cn-style-registry")
    local id = textflow.push_style(nil, "20pt", nil, nil, true, 655360, nil, 20)
    test_utils.assert_eq(style_registry.get(id).textflow_n_char, nil)
    test_utils.assert_eq(style_registry.get(id).textflow_grid_height, 655360)
    textflow.pop_style()
end)

test_utils.run_test("place: n_char derives grid height from column height (issue #82)", function()
    local style_registry = require("util.luatex-cn-style-registry")
    -- column = 20 body rows; N = 10 per sub-column => note grid height = 2 * GH
    local ctx, params, callbacks = make_env({})
    local id = textflow.push_style(nil, "20pt", nil, nil, true, nil, nil, 10)
    local nodes = {}
    for i = 1, 4 do
        nodes[i] = make_tf_glyph()
        D.set_attribute(nodes[i], constants.ATTR_STYLE_REG_ID, id)
    end
    local layout_map = {}
    textflow._internal.place_textflow_segment(ctx, nodes, layout_map, params, callbacks, nil)
    textflow.pop_style()
    -- 4 nodes balance 2/2: node 2 sits one note-row below node 1
    test_utils.assert_eq(layout_map[nodes[1]].y_sp, 0)
    test_utils.assert_eq(layout_map[nodes[2]].y_sp, 2 * GH)
    test_utils.assert_eq(layout_map[nodes[1]].cell_height, 2 * GH)
    -- the registry style is not mutated by layout
    test_utils.assert_eq(style_registry.get(id).textflow_grid_height, nil)
    test_utils.assert_eq(style_registry.get(id).grid_height, false)
end)

test_utils.run_test("place: inner \\样式[grid-height] inside an n_char note is kept (issue #82)", function()
    local style_registry = require("util.luatex-cn-style-registry")
    local ctx, params, callbacks = make_env({})
    local id = textflow.push_style(nil, "20pt", nil, nil, true, nil, nil, 10)
    local inner = style_registry.push_content_style(nil, nil, nil, { grid_height = 3 * GH })
    local nodes = {}
    for i = 1, 4 do
        nodes[i] = make_tf_glyph()
        D.set_attribute(nodes[i], constants.ATTR_STYLE_REG_ID, i == 1 and inner or id)
    end
    local layout_map = {}
    textflow._internal.place_textflow_segment(ctx, nodes, layout_map, params, callbacks, nil)
    style_registry.pop()
    textflow.pop_style()
    test_utils.assert_eq(layout_map[nodes[1]].cell_height, 3 * GH)  -- inner override
    test_utils.assert_eq(layout_map[nodes[2]].y_sp, 3 * GH)         -- placed below it
    test_utils.assert_eq(layout_map[nodes[2]].cell_height, 2 * GH)  -- derived height
end)

test_utils.run_test("place: n_char without column height warns and falls back", function()
    local msgs = {}
    local orig = texio.write_nl
    texio.write_nl = function(_, m) msgs[#msgs + 1] = m end
    local ctx, params, callbacks = make_env({ col_height_sp = 0 })
    local id = textflow.push_style(nil, "20pt", nil, nil, true, nil, nil, 10)
    local g = make_tf_glyph()
    D.set_attribute(g, constants.ATTR_STYLE_REG_ID, id)
    local layout_map = {}
    textflow._internal.place_textflow_segment(ctx, { g }, layout_map, params, callbacks, nil)
    textflow.pop_style()
    texio.write_nl = orig
    test_utils.assert_eq(#msgs, 1)
    test_utils.assert_true(msgs[1]:find("n%-char%-per%-col ignored") ~= nil)
    test_utils.assert_eq(layout_map[g].cell_height, GH)
end)

test_utils.run_test("place: n_char note in an indented paragraph stays inside the column (issue #212)", function()
    -- column = 20 body rows, paragraph indent = 5 rows; N = 10 => note row = 2 * GH.
    -- Every column (first and wrapped) only has 15 body rows below the indent,
    -- so no note glyph may extend past 20 * GH.
    local ctx, params, callbacks = make_env({ cur_row = 5, cur_y_sp = 5 * GH })
    params.base_indent = 5
    callbacks.get_indent = function() return 5 end
    local id = textflow.push_style(nil, "20pt", nil, nil, true, nil, nil, 10)
    local nodes = {}
    for i = 1, 40 do
        nodes[i] = make_tf_glyph()
        D.set_attribute(nodes[i], constants.ATTR_STYLE_REG_ID, id)
    end
    local layout_map = {}
    textflow._internal.place_textflow_segment(ctx, nodes, layout_map, params, callbacks, nil)
    textflow.pop_style()
    local max_bottom, cols = 0, {}
    for _, n in ipairs(nodes) do
        local p = layout_map[n]
        max_bottom = math.max(max_bottom, p.y_sp + p.cell_height)
        test_utils.assert_true(p.y_sp >= 5 * GH, "note glyph above the indent")
        cols[p.col] = true
    end
    test_utils.assert_true(max_bottom <= 20 * GH,
        "note overflows column bottom: " .. max_bottom / GH .. " rows")
    -- 7 note rows x 2 sub-columns per column => 40 nodes need 3 columns
    test_utils.assert_true(cols[2] == true, "expected the note to wrap into a third column")
end)

test_utils.run_test("place: judou mark in an n_char note carries the note row height (issue #216)", function()
    -- column = 20 body rows; N = 10 => note row = 2 * GH, body row = GH.
    -- The renderer locates the anchor cell as [y_sp - cell_height, y_sp]; if
    -- the mark has no cell_height it falls back to the body grid height and
    -- lands half a note row above its glyph.
    local ctx, params, callbacks = make_env({})
    local id = textflow.push_style(nil, "20pt", nil, nil, true, nil, nil, 10)
    local nodes = {}
    for i = 1, 4 do
        nodes[i] = make_tf_glyph()
        D.set_attribute(nodes[i], constants.ATTR_STYLE_REG_ID, id)
    end
    local mark = D.new(constants.GLYPH)
    local layout_map = {}
    textflow._internal.place_textflow_segment(ctx, nodes, layout_map, params, callbacks,
        { [nodes[2]] = { mark } })
    textflow.pop_style()
    local anchor, m = layout_map[nodes[2]], layout_map[mark]
    test_utils.assert_true(m ~= nil, "judou mark not placed")
    test_utils.assert_eq(m.cell_height, 2 * GH)
    test_utils.assert_eq(m.y_sp, anchor.y_sp + anchor.cell_height)
    test_utils.assert_eq(m.y_sp - m.cell_height, anchor.y_sp)  -- same cell as its glyph
    test_utils.assert_eq(m.sub_col, anchor.sub_col)
end)

-- Issue #240: a judou marker for body punctuation right after the note
-- (no ATTR_JIAZHU) ends the note; the note's own marker stays in it.
local function make_marker(in_note)
    local m = D.new(constants.GLYPH)
    D.set_attribute(m, constants.ATTR_DECORATE_ID, 1)
    if in_note then
        D.set_attribute(m, constants.ATTR_JIAZHU, 1)
    else
        D.unset_attribute(m, constants.ATTR_JIAZHU)
    end
    return m
end

test_utils.run_test("collect_nodes: body judou marker after note ends it (issue #240)", function()
    local a, b = make_tf_glyph(), make_tf_glyph()
    local note_mark, body_mark = make_marker(true), make_marker(false)
    local body = D.new(constants.GLYPH)
    D.unset_attribute(body, constants.ATTR_JIAZHU)
    D.setnext(a, b); D.setnext(b, note_mark); D.setnext(note_mark, body_mark); D.setnext(body_mark, body)
    local nodes, next_t, _, dmap = textflow.collect_nodes(a)
    test_utils.assert_eq(#nodes, 2)
    test_utils.assert_eq(next_t, body_mark, "body marker must be left to the body path")
    test_utils.assert_eq(dmap[b] and #dmap[b], 1)
    test_utils.assert_eq(dmap[b][1], note_mark)
end)

test_utils.run_test("place: records right sub-column tail for a following body mark (issue #240)", function()
    local ctx, params, callbacks = make_env()
    local nodes = {}
    for i = 1, 5 do nodes[i] = make_tf_glyph() end
    local layout_map = {}
    textflow._internal.place_textflow_segment(ctx, nodes, layout_map, params, callbacks, nil)
    local tail = ctx.textflow_tail_anchor
    test_utils.assert_true(tail ~= nil, "tail anchor not recorded")
    test_utils.assert_eq(tail.entry.sub_col, 1)
    for _, n in ipairs(nodes) do
        local e = layout_map[n]
        if e.sub_col == 1 then
            test_utils.assert_true(e.y_sp <= tail.entry.y_sp, "tail must be the lowest right glyph")
        end
    end
end)

-- ============================================================================
-- Centered single-line note (\单行夹注[居中], issue #247)
-- ============================================================================

test_utils.run_test("process_sequence: mode 3 puts every node in one centered line (issue #247)", function()
    local nodes = {}
    for i = 1, 4 do nodes[i] = make_tf_glyph() end
    local chunks = textflow.process_sequence(nodes, 20 * GH, 20 * GH, 3, true, nil, nil, 0, GH, nil)
    test_utils.assert_eq(#chunks, 1)
    test_utils.assert_eq(#chunks[1].nodes, 4)
    for i, info in ipairs(chunks[1].nodes) do
        test_utils.assert_eq(info.sub_col, 0)
        test_utils.assert_eq(info.relative_row, (i - 1) * GH)
    end
    -- one row per character, like a right/left-only note
    test_utils.assert_eq(chunks[1].rows_used, 4)
end)

test_utils.run_test("process_sequence: mode 3 ignores left continuation and auto-balance=false (issue #247)", function()
    local nodes = {}
    for i = 1, 3 do nodes[i] = make_tf_glyph() end
    local chunks, final_sub_col = textflow.process_sequence(nodes, 20 * GH, 20 * GH, 3, false, 2, nil, 0, GH, nil)
    test_utils.assert_eq(chunks[1].nodes[1].sub_col, 0)
    test_utils.assert_eq(chunks[1].rows_used, 3)  -- body text after it must not overlap
    test_utils.assert_eq(final_sub_col, nil)
end)

test_utils.run_test("process_sequence: mode 3 wraps to the next column when full (issue #247)", function()
    local nodes = {}
    for i = 1, 5 do nodes[i] = make_tf_glyph() end
    local chunks = textflow.process_sequence(nodes, 3 * GH, 20 * GH, 3, true, nil, nil, 0, GH, nil)
    test_utils.assert_eq(#chunks, 2)
    test_utils.assert_eq(#chunks[1].nodes, 3)
    test_utils.assert_eq(#chunks[2].nodes, 2)
end)

test_utils.run_test("place: mode 3 advances the cursor and leaves no pending sub-column (issue #247)", function()
    local ctx, params, callbacks = make_env({ cur_row = 2, cur_y_sp = 2 * GH })
    params.textflow_mode = 3
    local nodes = {}
    for i = 1, 4 do nodes[i] = make_tf_glyph() end
    local layout_map = {}
    textflow._internal.place_textflow_segment(ctx, nodes, layout_map, params, callbacks, nil)
    test_utils.assert_eq(layout_map[nodes[1]].sub_col, 0)
    test_utils.assert_eq(layout_map[nodes[1]].y_sp, 2 * GH)
    test_utils.assert_eq(layout_map[nodes[4]].y_sp, 5 * GH)
    test_utils.assert_eq(ctx.cur_row, 6)
    test_utils.assert_eq(ctx.textflow_pending_sub_col, nil)
    -- a body judou mark after the note goes below its last character
    test_utils.assert_eq(ctx.textflow_tail_anchor.node, nodes[4])
end)

print("\nAll textflow tests passed!")
