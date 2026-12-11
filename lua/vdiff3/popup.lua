-- Small floating choice popup.

local M = {}

-- Show title and items ({ key, label, fn }); pressing a key (or <CR> on its
-- line, or clicking it) closes the popup and calls fn. q, <Esc> or leaving
-- the popup cancels.
function M.select(title, items)
  local lines = {}
  local width = vim.fn.strdisplaywidth(title) + 4
  for i, it in ipairs(items) do
    lines[i] = (" [%s] %s "):format(it.key, it.label)
    width = math.max(width, vim.fn.strdisplaywidth(lines[i]))
  end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].bufhidden  = "wipe"
  local win = vim.api.nvim_open_win(buf, true, {
    relative  = "editor",
    row       = math.floor((vim.o.lines - #lines) / 2) - 1,
    col       = math.floor((vim.o.columns - width) / 2),
    width     = width,
    height    = #lines,
    style     = "minimal",
    border    = "rounded",
    title     = " " .. title .. " ",
    title_pos = "center",
  })
  vim.wo[win].cursorline = true
  local closed = false
  local function close()
    if closed then return end
    closed = true
    if vim.api.nvim_win_is_valid(win) then vim.api.nvim_win_close(win, true) end
  end
  local function pick(it)
    close()
    vim.schedule(it.fn)
  end
  local map = function(lhs, fn) vim.keymap.set("n", lhs, fn, { buffer = buf, nowait = true }) end
  for _, it in ipairs(items) do map(it.key, function() pick(it) end) end
  map("<CR>", function() pick(items[vim.api.nvim_win_get_cursor(win)[1]]) end)
  map("<LeftRelease>", function() pick(items[vim.api.nvim_win_get_cursor(win)[1]]) end)
  map("q", close)
  map("<Esc>", close)
  map("<C-c>", close)
  vim.api.nvim_create_autocmd("WinLeave", { buffer = buf, once = true, callback = close })
  return win
end

return M
