-- Helpers of the vdiff3 session tests.

local M = {}

vim.o.showmode = false
vim.o.report = 10000
vim.o.shortmess = vim.o.shortmess .. "sW"

M.tmp = vim.fn.tempname()
vim.fn.mkdir(M.tmp, "p")

-- Process pending events (scheduled callbacks, deferred work).
function M.flush(ms)
  vim.wait(ms or 30, function() return false end)
end

-- Write lines to tmp/name and return its path.
function M.file(name, lines)
  local path = M.tmp .. "/" .. name
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  vim.fn.writefile(lines, path)
  return path
end

-- Close every session and every tab but one.
function M.reset()
  local session = require("vdiff3.session")
  for _, s in pairs(session.list) do
    s.closing = true
    for _, out in pairs(s.outputs) do out:close() end
  end
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    pcall(vim.api.nvim_set_option_value, "winfixbuf", false, { scope = "local", win = win })
  end
  vim.cmd("silent! tabonly!")
  vim.cmd("silent! only!")
  vim.cmd("enew!")
  M.flush()
  for _, s in pairs(session.list) do s:cleanup() end
  require("vdiff3.config").setup({})
end

function M.lines(buf)
  return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
end

-- Feed keys and process the scheduled work.
function M.keys(keys)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), "xt", false)
  M.flush()
end

-- "i:choice/size" of each block of the output of session s ("(m)" for an
-- edited block, "?" for an unresolved one).
function M.state(s)
  local parts = {}
  for i, st in ipairs(s.merge.state) do
    local mark = st.manual and "m" or (s.merge:is_unresolved(i) and "?" or table.concat(st.choice, "+"))
    parts[#parts + 1] = mark .. "/" .. s.output.sizes[i]
  end
  return table.concat(parts, " ")
end

-- Three files base / local / remote with a one-sided change on line 1, a
-- conflict on line 4.
function M.triple(prefix)
  prefix = prefix or "t"
  return {
    base     = M.file(prefix .. "/base", { "a", "b", "c", "d", "e" }),
    ["local"] = M.file(prefix .. "/local", { "A", "b", "c", "D1", "e" }),
    remote   = M.file(prefix .. "/remote", { "a", "b", "c", "D2", "e" }),
  }
end

-- Run nvim on argv with commands (list of -c), returns the exit code.
function M.nvim_exit(cmds, argv, cwd)
  local root = require("helpers.t").root
  local cmd = { "nvim", "--headless", "-u", "NONE", "--cmd",
    ("lua vim.opt.rtp:prepend(%q); vim.opt.rtp:append(%q)"):format(root, root .. "/../treeasy.nvim") }
  for _, c in ipairs(cmds) do
    cmd[#cmd + 1] = "-c"
    cmd[#cmd + 1] = c
  end
  vim.list_extend(cmd, argv or {})
  local res = vim.system(cmd, { cwd = cwd, text = true }):wait(20000)
  return res.code
end

return M
