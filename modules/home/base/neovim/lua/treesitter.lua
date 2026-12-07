-- ==========================================================================
-- Treesitter Syntax Highlighting & Indentation
-- ==========================================================================

-- nvim-treesitter (main branch) only ships parsers; highlighting and
-- indentation are started per buffer. Parsers come from Nix, so buffers
-- without one keep the regex syntax.
vim.api.nvim_create_autocmd("FileType", {
  group = vim.api.nvim_create_augroup("UserTreesitter", { clear = true }),
  callback = function(ev)
    if not pcall(vim.treesitter.start, ev.buf) then
      return
    end
    vim.bo[ev.buf].indentexpr = "v:lua.require'nvim-treesitter'.indentexpr()"
  end,
})

-- Sticky Headers / Code Context (nvim-treesitter-context)
local context_ok, context = pcall(require, "treesitter-context")
if context_ok then
  context.setup({
    enable = true,
    max_lines = 3,
    min_window_height = 0,
    line_numbers = true,
    multiline_threshold = 20,
    trim_scope = "outer",
    mode = "topline",
    separator = nil,
    zindex = 20,
  })

  vim.keymap.set("n", "[c", function()
    context.go_to_context(vim.v.count1)
  end, { desc = "Jump to Upper Context" })
end
