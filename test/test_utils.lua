---@diagnostic disable: lowercase-global
-- test_utils.lua - Simple testing utilities for LuaTeX-CN tests

local test_utils = {}

-- Add src to package.path
-- We'll try to find the project root by looking for build.lua
local function get_project_root()
    -- Try current directory first
    local fh = io.open("build.lua", "r")
    if fh then
        fh:close()
        return "./"
    end
    -- Try parent directory
    fh = io.open("../build.lua", "r")
    if fh then
        fh:close()
        return "../"
    end
    -- Try grandparent directory (common for test/unit_test/core/...)
    fh = io.open("../../build.lua", "r")
    if fh then
        fh:close()
        return "../../"
    end
    -- Try great-grandparent (common for test/unit_test/subdir/...)
    fh = io.open("../../../build.lua", "r")
    if fh then
        fh:close()
        return "../../../"
    end
    return ""
end

local root = get_project_root()
package.path = root .. "tex/?.lua;"
    .. root .. "tex/core/?.lua;"
    .. root .. "tex/util/?.lua;"
    .. root .. "tex/banxin/?.lua;"
    .. root .. "tex/fonts/?.lua;"
    .. root .. "tex/guji/?.lua;"
    .. root .. "tex/decorate/?.lua;"
    .. root .. "tex/debug/?.lua;"
    .. root .. "tex/?/init.lua;"
    .. package.path

-- Mock TeX/LuaTeX globals (Force override to avoid native object conflicts)
local node_id_map = {
    hlist = 0,
    vlist = 1,
    rule = 2,
    ins = 3,
    mark = 4,
    adjust = 5,
    boundary = 6,
    disc = 7,
    whatsit = 8,
    local_par = 9,
    dir = 10,
    glyph = 29,
    glue = 12,
    kern = 13,
    penalty = 14,
    unset = 15,
}

node = {
    id = function(name) return node_id_map[name] or 99 end,
    subtype = function(name) return 1 end,
    new = function(id, subtype)
        if type(id) == "string" then id = node_id_map[id] or 99 end
        if type(subtype) == "string" then subtype = 0 end
        return {
            id = id,
            subtype = subtype or 0,
            next = nil,
            width = 0,
            height = 0,
            depth = 0,
            xoffset = 0,
            yoffset = 0,
            char = 0,
            font = 0,
            kern = 0,
            attributes = {}
        }
    end,
    copy_list = function(n)
        if not n then return nil end
        -- Shallow copy is enough for mock logic
        local new_head = node.new(n.id, n.subtype)
        local curr = n.next
        local tail = new_head
        while curr do
            local next_n = node.new(curr.id, curr.subtype)
            tail.next = next_n
            tail = next_n
            curr = curr.next
        end
        return new_head
    end,
    flush_node = function(n) end,
    flush_list = function(n) end,
    write = function(n) end,
    set_attribute = function(n, id, val)
        if type(n) == "table" then
            if not n.attributes then n.attributes = {} end
            n.attributes[id] = val
        end
    end,
    get_attribute = function(n, id)
        if type(n) == "table" and n.attributes then return n.attributes[id] end
        return nil
    end,
    setfield = function(n, f, v) if type(n) == "table" then n[f] = v end end,
    getfield = function(n, f)
        if type(n) == "table" then return n[f] end
        return nil
    end,
    direct = {
        new = function(id, subtype)
            local n = { id = id, subtype = subtype, next = nil, attributes = {} }
            return n
        end,
        setfield = function(n, f, v) if type(n) == "table" then n[f] = v end end,
        getfield = function(n, f)
            if type(n) == "table" then return n[f] end
            return nil
        end,
        getid = function(n)
            if type(n) == "table" then return n.id end
            return nil
        end,
        getfont = function(n)
            if type(n) == "table" then return n.font end
            return nil
        end,
        get_attribute = function(n, id)
            if type(n) == "table" and n.attributes then return n.attributes[id] end
            return nil
        end,
        set_attribute = function(n, id, val)
            if type(n) == "table" then
                if not n.attributes then n.attributes = {} end
                n.attributes[id] = val
            end
        end,
        has_attribute = function(n, id)
            if type(n) == "table" and n.attributes then return n.attributes[id] ~= nil end
            return false
        end,
        unset_attribute = function(n, id)
            if type(n) == "table" and n.attributes then n.attributes[id] = nil end
        end,
        getattr = function(n, id)
            if type(n) == "table" and n.attributes then return n.attributes[id] end
            return nil
        end,
        setattr = function(n, id, val)
            if type(n) == "table" then
                if not n.attributes then n.attributes = {} end
                n.attributes[id] = val
            end
        end,
        insert_before = function(head, anchor, n)
            if not n then return head end
            if head == anchor or not head then
                n.next = anchor
                if anchor then anchor.prev = n end
                return n
            end
            -- 中段插入：找到 anchor 的前驱并双向重链
            local curr = head
            while curr and curr.next ~= anchor do curr = curr.next end
            if curr then
                curr.next = n
                n.prev = curr
                n.next = anchor
                if anchor then anchor.prev = n end
            end
            return head
        end,
        insert_after = function(head, anchor, n)
            if not n then return head end
            if anchor then
                n.next = anchor.next
                anchor.next = n
            end
            return head
        end,
        flush_node = function(n) end,
        remove = function(head, n)
            if head == n then return n.next end
            local curr = head
            while curr and curr.next ~= n do curr = curr.next end
            if curr then curr.next = n.next end
            return head
        end,
        copy = function(n)
            if not n then return nil end
            local new_n = {}
            for k, v in pairs(n) do
                if k == "attributes" then
                    new_n.attributes = {}
                    for ak, av in pairs(v) do new_n.attributes[ak] = av end
                elseif k ~= "next" and k ~= "prev" then
                    new_n[k] = v
                end
            end
            return new_n
        end,
        getsubtype = function(n)
            if type(n) == "table" then return n.subtype or 0 end
            return 0
        end,
        todirect = function(n) return n end,
        tonode = function(n) return n end,
        setlink = function(...)
            local arg = { ... }
            for i = 1, #arg - 1 do
                if type(arg[i]) == "table" then arg[i].next = arg[i + 1] end
                if type(arg[i + 1]) == "table" then arg[i + 1].prev = arg[i] end
            end
        end,
        getnext = function(n)
            if type(n) == "table" then return n.next end
            return nil
        end,
        setnext = function(n, next_node)
            if type(n) == "table" then n.next = next_node end
        end,
        getprev = function(n)
            if type(n) == "table" then return n.prev end
            return nil
        end,
        setprev = function(n, prev_node)
            if type(n) == "table" then n.prev = prev_node end
        end,
        getlink = function(n)
            if type(n) == "table" then return n.prev, n.next end
            return nil, nil
        end,
        tail = function(n)
            while type(n) == "table" and n.next do n = n.next end
            return n
        end,
    }
}

texio = {
    write_nl = function(target, s)
        -- silence
    end
}

luatexbase = {
    attributes = {},
    _attr_counter = 100,
    new_attribute = function(name)
        luatexbase._attr_counter = luatexbase._attr_counter + 1
        luatexbase.attributes[name] = luatexbase._attr_counter
        return luatexbase._attr_counter
    end,
    new_whatsit = function(name)
        return 1 -- dummy whatsit subtype
    end
}

tex = {
    sp = function(s)
        if type(s) == "number" then return s end
        local num, unit = s:match("^([%d%.]+)(%a+)$")
        if not num then return 0 end
        num = tonumber(num)
        local factors = { pt = 65536, bp = 65781, mm = 186467, sp = 1, em = 655360 }
        return math.floor(num * (factors[unit] or 65536))
    end,
    current = function() return 0 end,
    box = {},
    toks = setmetatable({}, {
        __index = function() return "" end
    })
}

font = {
    current = function() return 0 end,
    getfont = function(id) return { size = 655360 } end,
    define = function(data) return 1 end
}

-- Mock token interface (used by get_tex_tl, get_tex_bool, get_tex_int)
token = token or {
    get_macro = function() return nil end,
    create = function() return { cmdname = "undefined_cs" } end,
    set_macro = function() end,
}

-- Mock luatexbase.add_to_callback (used by debug grid)
luatexbase.add_to_callback = luatexbase.add_to_callback or function() end
luatexbase.remove_from_callback = luatexbase.remove_from_callback or function() end

if not utf8 then
    utf8 = {
        codepoint = function(s)
            -- Simple UTF-8 to codepoint for common chars
            local b = string.byte(s, 1)
            if b < 128 then return b end
            -- Fallback
            return 65
        end,
        char = function(cp) return string.char(cp) end
    }
end

-- Simple assertion functions
function test_utils.assert_eq(actual, expected, message)
    if actual ~= expected then
        error(string.format("Assertion failed: expected '%s', got '%s'. %s",
            tostring(expected), tostring(actual), message or ""), 2)
    end
end

function test_utils.assert_true(value, message)
    if not value then
        error(string.format("Assertion failed: expected truthy, got '%s'. %s",
            tostring(value), message or ""), 2)
    end
end

function test_utils.assert_false(value, message)
    if value then
        error(string.format("Assertion failed: expected falsy, got '%s'. %s",
            tostring(value), message or ""), 2)
    end
end

function test_utils.assert_not_nil(value, message)
    if value == nil then
        error(string.format("Assertion failed: expected non-nil. %s",
            message or ""), 2)
    end
end

function test_utils.assert_nil(value, message)
    if value ~= nil then
        error(string.format("Assertion failed: expected nil, got '%s'. %s",
            tostring(value), message or ""), 2)
    end
end

function test_utils.assert_type(value, expected_type, message)
    if type(value) ~= expected_type then
        error(string.format("Assertion failed: expected type '%s', got '%s'. %s",
            expected_type, type(value), message or ""), 2)
    end
end

function test_utils.assert_match(actual, pattern, message)
    if not string.match(actual, pattern) then
        error(string.format("Assertion failed: '%s' does not match pattern '%s'. %s",
            tostring(actual), tostring(pattern), message or ""), 2)
    end
end

function test_utils.assert_near(actual, expected, tolerance, message)
    tolerance = tolerance or 0.001
    if math.abs(actual - expected) > tolerance then
        error(string.format("Assertion failed: expected ~%s, got %s (tolerance %s). %s",
            tostring(expected), tostring(actual), tostring(tolerance), message or ""), 2)
    end
end

-- Node creation helpers
function test_utils.make_node(id, fields)
    local n = node.new(id)
    if fields then
        for k, v in pairs(fields) do
            n[k] = v
        end
    end
    return n
end

function test_utils.make_glyph(char, fnt, fields)
    local n = node.new("glyph")
    n.char = char or 0
    n.font = fnt or 0
    if fields then
        for k, v in pairs(fields) do
            n[k] = v
        end
    end
    return n
end

function test_utils.make_direct_node(id, fields)
    local n = node.direct.new(id)
    if fields then
        for k, v in pairs(fields) do
            n[k] = v
        end
    end
    return n
end

-- Link a list of nodes together (sets next/prev)
function test_utils.link_nodes(nodes)
    for i = 1, #nodes - 1 do
        nodes[i].next = nodes[i + 1]
        nodes[i + 1].prev = nodes[i]
    end
    return nodes[1]
end

function test_utils.run_test(name, func)
    print(string.format("[TEST] Running: %s", name))
    local ok, err = pcall(func)
    if ok then
        print(string.format("[OK]   %s", name))
    else
        print(string.format("[FAIL] %s: %s", name, err))
        os.exit(1)
    end
end

return test_utils
