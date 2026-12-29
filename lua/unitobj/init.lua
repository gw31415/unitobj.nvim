-- unitobj.nvim: text objects for the syntactic unit under the cursor.
--
-- A "unit" is the innermost meaningful syntax node around the cursor: a function,
-- an if/else branch, a loop, a block, a table/array, an argument list, a string...
-- "around" selects the whole unit, "inner" selects its contents (the body of a
-- function, the consequence of an if, the inside of brackets or quotes).
--
-- In visual mode:
--   * repeating the same object expands to the next unit that strictly contains
--     the current selection (a count works too);
--   * inner -> around (and around -> inner) switches within the same unit.
-- Injected languages are handled: units are collected from the innermost
-- language tree outwards to its parents.
-- Only built-in vim.treesitter is used; parsers come from 'runtimepath'.
local M = {}


-- Node types treated as units
local UNIT_TYPES = {}
for _, t in ipairs {
    -- functions
    'function_declaration', 'function_definition', 'function_item', 'function_expression',
    'function', 'method_definition', 'method_declaration', 'func_literal',
    'arrow_function', 'closure_expression', 'lambda', 'generator_function_declaration',
    -- branches
    'if_statement', 'if_expression', 'elseif_statement', 'else_statement', 'elif_clause',
    'else_clause', 'match_expression', 'match_arm', 'switch_statement', 'switch_case',
    'switch_default', 'expression_switch_statement', 'type_switch_statement',
    'expression_case', 'type_case', 'default_case', 'case_clause', 'case_statement',
    'try_statement', 'catch_clause', 'finally_clause', 'except_clause', 'with_statement',
    'conditional_expression', 'ternary_expression',
    -- loops
    'for_statement', 'for_in_statement', 'for_expression', 'while_statement',
    'while_expression', 'loop_expression', 'repeat_statement', 'do_statement',
    'for_loop', 'while_loop',
    -- types and modules
    'class_definition', 'class_declaration', 'class', 'struct_item', 'enum_item',
    'union_item', 'impl_item', 'trait_item', 'mod_item', 'interface_declaration',
    'type_spec', 'enum_declaration',
    -- blocks
    'block', 'statement_block', 'compound_statement', 'unsafe_block', 'async_block',
    -- tables and collections
    'table_constructor', 'table', 'table_array_element', 'inline_table', 'array',
    'object', 'dictionary', 'list', 'tuple', 'set', 'composite_literal', 'literal_value',
    'array_expression', 'tuple_expression', 'struct_expression',
    'field_initializer_list', 'list_comprehension', 'dictionary_comprehension',
    'set_comprehension', 'generator_expression', 'object_pattern', 'array_pattern',
    'dictionary_expression', 'list_expression',
    -- arguments and parameters
    'arguments', 'argument_list', 'parameters', 'parameter_list', 'formal_parameters',
    'type_arguments', 'type_parameters', 'lambda_parameters', 'closure_parameters',
    'parenthesized_expression',
    -- strings
    'string', 'string_literal', 'raw_string_literal', 'interpreted_string_literal',
    'template_string', 'quoted_string',
    -- JSX
    'jsx_element', 'jsx_self_closing_element',
} do
    UNIT_TYPES[t] = true
end

-- Not a unit on its own when it is the body of a unit (the parent is selected)
local BODY_TYPES = {}
for _, t in ipairs {
    'block', 'statement_block', 'compound_statement', 'declaration_list',
    'field_declaration_list', 'enum_variant_list', 'class_body', 'match_block',
    'literal_value', 'object_type', 'interface_body', 'body',
} do
    BODY_TYPES[t] = true
end

-- Field names of the body, in order of preference
local BODY_FIELDS = { 'body', 'consequence', 'block', 'content' }

-- Delimiters around the contents (open -> close)
local OPEN = {
    ['('] = ')', ['['] = ']', ['{'] = '}', ['<'] = '>', ['[['] = ']]', ['|'] = '|',
    ['"'] = '"', ["'"] = "'", ['`'] = '`', string_start = 'string_end',
}

local function line_at(buf, row)
    return vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ''
end

-- Trim whitespace (including newlines) from both ends of a range
-- { start_row, start_col, end_row, end_col (exclusive) } (0-based, bytes). nil if empty
local function trim(buf, r)
    local sr, sc, er, ec = r[1], r[2], r[3], r[4]
    while true do
        if sr > er or (sr == er and sc >= ec) then return nil end
        local s = line_at(buf, sr):find('%S', sc + 1)
        if s and (sr < er or s - 1 < ec) then
            sc = s - 1
            break
        end
        if sr >= er then return nil end
        sr, sc = vim.fn.nextnonblank(sr + 2) - 1, 0
        if sr < 0 then return nil end
    end
    while true do
        if er < sr or (er == sr and ec <= sc) then return nil end
        local text = line_at(buf, er)
        if ec > 0 and text:sub(ec, ec):find('%S') then break end
        local e = text:sub(1, ec):find('%S%s*$')
        if e and (er > sr or e > sc) then
            ec = e
            break
        end
        er = vim.fn.prevnonblank(er) - 1
        if er < sr then return nil end
        ec = #line_at(buf, er)
    end
    return { sr, sc, er, ec }
end

local function range_of(node)
    local sr, sc, er, ec = node:range()
    return { sr, sc, er, ec }
end

-- Whether the rest of the line after col is only whitespace or a trailing comment
local function only_trailing(buf, row, col)
    local s = line_at(buf, row):find('%S', col + 1)
    if not s then return true end
    local ok, node = pcall(vim.treesitter.get_node, {
        bufnr = buf, pos = { row, s - 1 }, ignore_injections = false,
    })
    return ok and node ~= nil and node:type():find('comment') ~= nil
end

-- Turn a range into a selection. It is linewise when it spans from the first non-blank
-- to the end of the line (ignoring a trailing comment). "around" stays charwise for a
-- single-line unit so that it can be pasted back within the line.
local function to_selection(buf, r, kind)
    r = r and trim(buf, r)
    if not r then return nil end
    local sr, sc, er, ec = r[1], r[2], r[3], r[4]
    local head = sc == 0 or (line_at(buf, sr):find('%S') or math.huge) > sc
    if head and (kind == 'inner' or sr ~= er) and only_trailing(buf, er, ec) then
        return { sr, 0, er, #line_at(buf, er), mode = 'V' }
    end
    return { sr, sc, er, ec, mode = 'v' }
end

local function body_of(node)
    for _, f in ipairs(BODY_FIELDS) do
        local c = node:field(f)[1]
        if c then return c end
    end
    -- e.g. else_clause: the body has no field name
    local n = node:named_child_count()
    if n > 0 then
        local last = node:named_child(n - 1)
        if last and BODY_TYPES[last:type()] then return last end
    end
    return nil
end

-- The inside of the brackets, if the node is bracketed
local function bracket_inner(node)
    local n = node:child_count()
    local first = node:child(0)
    if n < 2 or not first then return nil end
    local close = OPEN[first:type()]
    if not close then return nil end
    local _, _, fr, fc = first:range()
    local last = node:child(n - 1)
    if last and last:type() == close then
        local lr, lc = last:range()
        return { fr, fc, lr, lc }
    end
    -- A header like TOML [table]: from after the closing bracket to the end
    for i = 1, n - 1 do
        local c = node:child(i)
        if c and c:type() == close then
            local _, _, cr, cc = c:range()
            local _, _, er, ec = node:range()
            return { cr, cc, er, ec }
        end
    end
    return nil
end

local function is_comment(node)
    return node:type():find('comment') ~= nil
end

-- Range of the contents
local function inner_range(buf, node)
    local body = body_of(node)
    if body then
        local r = bracket_inner(body)
        if r then return r end
        -- A body without brackets (Lua, Python, Vim script): between the surrounding
        -- keywords (then/do/:/end/else...). Comments after the body are included
        local r0 = range_of(body)
        local prev = body:prev_sibling()
        if prev then
            local _, _, pr, pc = prev:range()
            r0[1], r0[2] = pr, pc
        end
        local next = body:next_sibling()
        while next and is_comment(next) do next = next:next_sibling() end
        if next then
            r0[3], r0[4] = next:range()
        end
        return r0
    end
    local r = bracket_inner(node)
    if r then return r end
    if node:named_child_count() == 0 and node:type():find('string') then
        -- A string without children (TOML etc.): strip the quotes by text
        local text = vim.treesitter.get_node_text(node, buf)
        local prefix = text:match('^%a*#*[\'"`]+')
        local suffix = text:match('[\'"`]+#*$')
        if prefix and suffix and #prefix + #suffix <= #text then
            local r1 = range_of(node)
            return { r1[1], r1[2] + #prefix, r1[3], r1[4] - #suffix }
        end
    end
    return nil
end

local function is_unit(node)
    local t = node:type()
    if not UNIT_TYPES[t] then return false end
    if BODY_TYPES[t] then
        local parent = node:parent()
        if parent and UNIT_TYPES[parent:type()] then return false end
    end
    return true
end

local function get_parser(buf)
    local ok, parser = pcall(vim.treesitter.get_parser, buf, nil, { error = false })
    return ok and parser or nil
end

local function same_range(a, b)
    local a1, a2, a3, a4 = a:range()
    local b1, b2, b3, b4 = b:range()
    return a1 == b1 and a2 == b2 and a3 == b3 and a4 == b4
end

-- Same idea as get_main_node of David-Kunz/treesitter-unit: climb wrappers with the
-- same range (expression_statement...), and from a leaf (identifier...) climb parents
-- starting at the same position (call expression...). The root is never a unit
local function main_node(ltree, q)
    local node = ltree:named_node_for_range(q, { ignore_injections = true })
    if not node then return nil end
    local function climb_same()
        local parent = node:parent()
        while parent and parent:parent() and same_range(parent, node) do
            node, parent = parent, parent:parent()
        end
    end
    climb_same()
    if node:named_child_count() == 0 then
        local sr, sc = node:start()
        local parent = node:parent()
        while parent and parent:parent() do
            local pr, pc = parent:start()
            if pr ~= sr or pc ~= sc then break end
            node = parent
            climb_same()
            parent = node:parent()
        end
    end
    if not node:parent() then return nil end
    return node
end

-- Visit units from innermost to outermost, stopping as soon as the
-- selection is known. Each enclosing language may contribute more units.
local function visit_units(buf, pos, visit)
    local parser = get_parser(buf)
    if not parser then return end
    local row, col = pos[1], pos[2]
    -- Parse the cursor line including injections (the tree may be stale if no highlighter runs)
    pcall(parser.parse, parser, { row, row + 1 })

    local q = { row, col, row, col }
    local inner = parser:language_for_range(q)
    local ltree, seen = inner, {}
    while ltree do
        local node = ltree:named_node_for_range(q, { ignore_injections = true })
        while node do
            if is_unit(node) then
                local key = table.concat(range_of(node), ',')
                if not seen[key] then
                    seen[key] = true
                    if visit(node) then return end
                end
            end
            node = node:parent()
        end
        ltree = ltree:parent()
    end
    if not next(seen) then
        -- Syntax not covered by the table (CSS rules, Markdown...).
        local main = main_node(inner, q)
        if main then visit(main) end
    end
end

local function cmp(a1, a2, b1, b2)
    if a1 ~= b1 then return a1 < b1 and -1 or 1 end
    if a2 ~= b2 then return a2 < b2 and -1 or 1 end
    return 0
end

-- a contains b and is not equal to it
local function strictly_contains(a, b)
    local s = cmp(a[1], a[2], b[1], b[2])
    local e = cmp(a[3], a[4], b[3], b[4])
    return s <= 0 and e >= 0 and (s ~= 0 or e ~= 0)
end

-- Current visual selection (end column exclusive)
local function current_visual(buf)
    local mode = vim.fn.mode()
    local v, c = vim.fn.getpos 'v', vim.fn.getpos '.'
    local s, e = v, c
    if cmp(v[2], v[3], c[2], c[3]) > 0 then s, e = c, v end
    local sr, sc, er, ec = s[2] - 1, s[3] - 1, e[2] - 1, e[3] - 1
    if mode == 'V' then
        return { sr, 0, er, #line_at(buf, er) }, false
    end
    -- e is inclusive: extend to the end of that character
    local l = line_at(buf, er)
    local len = #l > 0 and vim.str_utf_end(l, math.min(ec + 1, #l)) + 1 or 0
    return { sr, sc, er, math.min(ec + len, #l) }, sr == er and sc == ec
end

local function select(buf, sel)
    local mode = vim.api.nvim_get_mode().mode
    if mode ~= sel.mode then
        vim.cmd.normal { sel.mode, bang = true }
    end
    local er, ec = sel[3], sel[4] - 1
    if sel.mode == 'V' then
        -- Linewise: the column does not matter (also when the last line is empty)
        ec = 0
    elseif ec < 0 then
        -- Range ending at a newline: up to the end of the previous line
        er = math.max(er - 1, sel[1])
        ec = math.max(#line_at(buf, er) - 1, 0)
    else
        local l = line_at(buf, er)
        ec = ec + vim.str_utf_start(l, ec + 1)
    end
    vim.api.nvim_win_set_cursor(0, { sel[1] + 1, sel[2] })
    vim.cmd.normal { 'o', bang = true }
    vim.api.nvim_win_set_cursor(0, { er + 1, ec })
end

-- Vim skips lines containing only spaces and tabs. Check the remaining
-- candidates with Lua's %s as well (e.g. a line with a form feed).
local function nonblank(buf, row, step)
    local find = step == 1 and vim.fn.nextnonblank or vim.fn.prevnonblank
    while true do
        row = find(row + 1) - 1
        if row < 0 then return nil end
        if line_at(buf, row):find('%S') then return row end
        row = row + step
    end
end

-- A linewise "around" includes the following blank lines like `ap`, or the preceding
-- ones if none follow (as treesitter-unit does), so deleting it removes the separator
local function absorb_blank_lines(buf, sel)
    local after = nonblank(buf, sel[3] + 1, 1) or vim.api.nvim_buf_line_count(buf)
    if after > sel[3] + 1 then
        sel[3] = after - 1
        sel[4] = #line_at(buf, sel[3])
    else
        local before = nonblank(buf, sel[1] - 1, -1) or -1
        sel[1] = before + 1
    end
end

-- Last visual selection made by this plugin (to detect repeating the same object)
local last

--- Select the unit at the cursor. Call it from a visual-mode or operator-pending mapping.
---@param kind 'inner'|'around'
function M.select(kind)
    local buf = vim.api.nvim_get_current_buf()
    local count = vim.v.count1
    local visual = vim.fn.mode():match('^[vV\22]') ~= nil

    local base, collapsed
    if visual then
        base, collapsed = current_visual(buf)
    end
    local pos
    if base then
        -- A linewise selection starts with indentation: search from the first non-blank
        local s = line_at(buf, base[1]):find('%S', base[2] + 1)
        pos = { base[1], s and s - 1 or base[2] }
    else
        local c = vim.api.nvim_win_get_cursor(0)
        pos = { c[1] - 1, c[2] }
    end

    local function sel_of(node, k)
        local sel = to_selection(buf, k == 'inner' and inner_range(buf, node) or range_of(node), k)
        if sel and k == 'around' and sel.mode == 'V' then absorb_blank_lines(buf, sel) end
        return sel
    end
    local function same(a, b)
        return a[1] == b[1] and a[2] == b[2] and a[3] == b[3] and a[4] == b[4]
    end

    local chosen
    local repeated = last and last.buf == buf and last.kind == kind and base and same(last.sel, base)
    local switching = base and not collapsed and not repeated
    local other = kind == 'inner' and 'around' or 'inner'
    visit_units(buf, pos, function(node)
        local sel
        if switching then
            -- An exact match of the other object takes priority over expansion.
            local cur = sel_of(node, other)
            if cur and same(cur, base) then
                switching = false
                sel = sel_of(node, kind)
                if sel and not same(sel, base) then
                    chosen = sel
                    return true
                end
            end
        end

        -- Keep the first eligible expansion while looking for an exact match.
        if not chosen then
            sel = sel or sel_of(node, kind)
            if sel and (not base or collapsed or strictly_contains(sel, base)) then
                count = count - 1
                if count == 0 then chosen = sel end
            end
        end
        return chosen and not switching
    end)

    if not chosen then
        if not visual then
            -- Cancel the pending operator
            vim.cmd.normal { vim.keycode '<Esc>', bang = true }
        end
        return
    end
    select(buf, chosen)
    last = visual and { buf = buf, kind = kind, sel = chosen } or nil
end

return M
