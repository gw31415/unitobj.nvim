-- Run with nvim --clean --headless -l test/select.lua from the repository root.
vim.opt.runtimepath:prepend(vim.fn.getcwd())
vim.cmd('runtime plugin/unitobj.lua')
vim.keymap.set({ 'x', 'o' }, 'iu', '<Plug>(unitobj-inner)')
vim.keymap.set({ 'x', 'o' }, 'au', '<Plug>(unitobj-around)')

local function key(keys)
    vim.api.nvim_feedkeys(vim.keycode(keys), 'mx', false)
end

local function buffer(lines, row, col)
    key('<Esc>')
    vim.cmd('enew!')
    vim.bo.filetype = 'lua'
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    vim.api.nvim_win_set_cursor(0, { row, col })
end

local function expect(keys, mode, first, last, start_col, end_col)
    key(keys)
    local v, c = vim.fn.getpos('v'), vim.fn.getpos('.')
    local got = { vim.fn.mode(), v[2], c[2], v[3], c[3] }
    local want = { mode, first, last, start_col or 1, end_col or 1 }
    assert(vim.deep_equal(got, want), keys .. ' ' .. vim.inspect(got))
end

local body = { 'local function f(x)', '  if x then', '    print(x) -- note', '  end', 'end', '' }
buffer(body, 3, 4)
expect('viu', 'V', 3, 3)
expect('au', 'V', 2, 4)
expect('au', 'V', 1, 6)
buffer(body, 3, 4)
expect('v2au', 'V', 1, 6)
buffer(body, 2, 2)
expect('vau', 'V', 2, 4)
expect('iu', 'V', 3, 3)

buffer({ 'local a = {{{value}}}' }, 1, 13)
expect('viu', 'v', 1, 1, 14, 18)
expect('iu', 'v', 1, 1, 13, 19)

buffer({ 'local function f()', '\t', '\f', '  print(1)', '', 'end', '\v', ' ', 'return 0' }, 1, 3)
expect('viu', 'V', 4, 4)
buffer({ 'local function f()', '  x()', 'end', '', '\t', '\f', 'return 0' }, 1, 4)
expect('vau', 'V', 1, 6)
buffer({ 'local x = 1', ' ', '\t', 'local function f()', ' x()', 'end' }, 4, 4)
expect('vau', 'V', 2, 6)
buffer({ 'local s = "文字列"' }, 1, 11)
key('yiu')
assert(vim.fn.getreg('"') == '文字列')
buffer(body, 1, 4)
key('dau')
assert(vim.api.nvim_buf_line_count(0) == 1 and vim.api.nvim_get_current_line() == '')
print('unitobj selections passed')
