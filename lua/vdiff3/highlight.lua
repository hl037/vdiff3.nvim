-- Highlight groups (defined with default = true: a colorscheme or the user
-- can override them).

local M = {}

local GROUPS = {
  -- Letters (pane labels, origin column).
  Vdiff3A          = { fg = "#7aa2f7", bold = true },
  Vdiff3B          = { fg = "#9ece6a", bold = true },
  Vdiff3C          = { fg = "#d183e8", bold = true },
  -- Lines of the output, by origin.
  Vdiff3LineA      = { bg = "#1f2a48" },
  Vdiff3LineB      = { bg = "#203423" },
  Vdiff3LineC      = { bg = "#33213b" },
  -- Changed parts of the input panes, by origin: the change of the pane
  -- of that letter, a change common to both sides, a part of the base
  -- changed by both sides of a conflict.
  Vdiff3TextA      = { bg = "#2f4a82" },
  Vdiff3TextB      = { bg = "#35603c" },
  Vdiff3TextC      = { bg = "#5c3270" },
  Vdiff3TextBoth   = { bg = "#5a4a24" },
  Vdiff3TextConflict = { bg = "#7a2e35" },
  -- Unresolved conflicts of the output.
  Vdiff3Conflict   = { bg = "#43201f" },
  -- Lines of the conflicts of the input panes.
  Vdiff3ConflictLine = { bg = "#2a2b36" },
  Vdiff3ConflictSign = { fg = "#f7768e", bold = true },
  -- Changed parts of whitespace-only blocks.
  Vdiff3WsOnly     = { bg = "#262833" },
  -- Filler lines.
  Vdiff3Filler     = { fg = "#3b4261" },
  -- Edited lines of the output.
  Vdiff3Manual     = { fg = "#e0af68", bold = true },
  -- Cursor line of the session windows ('winhighlight' of CursorLine). A
  -- background without foreground: drawn below the other highlights.
  Vdiff3CursorLine = { bg = "#232433" },
  -- Bracket of the current block.
  Vdiff3Current    = { fg = "#ff9e64", bold = true },
  -- Line numbers.
  Vdiff3LineNr     = { link = "LineNr" },
  -- Virtual lines of the output.
  Vdiff3NoLine     = { link = "Comment" },
  -- Winbar.
  Vdiff3Label      = { link = "Title" },
  Vdiff3Path       = { link = "Comment" },
  Vdiff3Button     = { link = "TabLine" },
  Vdiff3Unresolved = { fg = "#f7768e", bold = true },
  Vdiff3Resolved   = { fg = "#9ece6a", bold = true },
  -- Directory tree.
  Vdiff3TreeEqual   = { link = "Comment" },
  Vdiff3TreeChanged = { fg = "#e0af68" },
  Vdiff3TreeMissing = { fg = "#565f89" },
  Vdiff3TreeConflict = { fg = "#f7768e" },
  Vdiff3TreePending = { fg = "#565f89", italic = true },
}

function M.setup()
  for name, def in pairs(GROUPS) do
    local d = vim.deepcopy(def)
    d.default = true
    vim.api.nvim_set_hl(0, name, d)
  end
end

vim.api.nvim_create_autocmd("ColorScheme", {
  group = vim.api.nvim_create_augroup("vdiff3_highlight", { clear = true }),
  callback = M.setup,
})

return M
