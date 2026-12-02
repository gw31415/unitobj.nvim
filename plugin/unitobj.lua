if vim.g.loaded_unitobj then return end
vim.g.loaded_unitobj = true

-- No default key mappings. Map the <Plug> mappings yourself, e.g.:
--   vim.keymap.set({ 'x', 'o' }, 'iu', '<Plug>(unitobj-inner)')
--   vim.keymap.set({ 'x', 'o' }, 'au', '<Plug>(unitobj-around)')
vim.keymap.set({ 'x', 'o' }, '<Plug>(unitobj-inner)', function ()
    require 'unitobj'.select 'inner'
end, { desc = 'Inner of the syntactic unit' })
vim.keymap.set({ 'x', 'o' }, '<Plug>(unitobj-around)', function ()
    require 'unitobj'.select 'around'
end, { desc = 'Around the syntactic unit' })
