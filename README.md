# unitobj.nvim

Text objects for the syntactic *unit* under the cursor, powered by Neovim's built-in
`vim.treesitter`.

A unit is the innermost meaningful node around the cursor: a function, an `if` /
`else` branch, a loop, a block, a table or array, an argument list, a string, and so on.

- **around** selects the whole unit.
- **inner** selects its contents: the body of a function, the `then` part of an `if`,
  the inside of brackets or quotes.

```lua
local function f(x)
    if x then
        print(x) -- cursor here
    end
end
```

With the cursor on `print` and the mappings below, `viu` selects the body of the `if`,
`vau` selects the whole `if ... end`, and pressing `au` once more selects the function.

## Features

- **Expand by repeating.** In visual mode, repeating the same object selects the next
  unit that strictly contains the current selection. A count works too (`v3au`).
- **Switch between inner and around.** On a selection made by inner, around selects
  the whole of the same unit, and vice versa.
- **Injected languages.** Units are collected from the innermost language tree
  outwards, so it works in Lua embedded in TOML, code blocks in Markdown, etc.
- **Linewise when it makes sense.** A unit spanning whole lines is selected linewise.
  A linewise around also takes the following blank lines (or the preceding ones), like
  `ap`, so deleting a function removes the blank line that separated it.
- **Fallback.** For syntax not covered by the unit table, the main node at the cursor
  is used.

## Requirements

- Neovim 0.12+
- Tree-sitter parsers for your languages on `'runtimepath'` (`parser/*.so`). Neovim
  ships some; others can come from any source. `nvim-treesitter` is not required.

## Setup

No default mappings are provided. Map the `<Plug>` mappings to keys you like:

```lua
vim.keymap.set({ 'x', 'o' }, 'iu', '<Plug>(unitobj-inner)')
vim.keymap.set({ 'x', 'o' }, 'au', '<Plug>(unitobj-around)')
```

Then `viu`, `dau`, `yiu`, `cau`, `vauau`, `viuau` and so on.

The Lua API is also available: `require('unitobj').select('inner' | 'around')`, to be
called from a visual-mode or operator-pending mapping.

## Why

This plugin is inspired by [David-Kunz/treesitter-unit](https://github.com/David-Kunz/treesitter-unit),
which introduced the idea of `iu` / `au` text objects. I wanted a few things that it
does not aim to do:

- Work with only the built-in `vim.treesitter` API, independent of where parsers come
  from.
- Pick a *meaningful* unit (a function, a branch, a block) instead of whatever node
  happens to start at the cursor, and give it a real "inner" part.
- Grow the selection step by step and move between inner and around of the same unit.
- Follow injected languages, which are common in configuration files.

The blank-line handling of around and the fallback node selection follow
treesitter-unit.

## License

Apache-2.0
