-- Test runner: nvim -l tests/run.lua [pattern…]
--
-- Runs every tests/**/*_spec.lua file (or those whose path contains one of
-- the patterns) and exits with the number of failed tests (capped at 255).

local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
package.path = table.concat({
  root .. "/lua/?.lua", root .. "/lua/?/init.lua",
  root .. "/tests/?.lua", package.path,
}, ";")
vim.opt.runtimepath:prepend(root)
for _, dep in ipairs({ "treeasy.nvim" }) do
  local dir = vim.fn.fnamemodify(root .. "/../" .. dep, ":p")
  if vim.fn.isdirectory(dir) == 1 then vim.opt.runtimepath:append(dir) end
end

local t = require("helpers.t")
t.root = root

local patterns = _G.arg or {}
local files = vim.fn.globpath(root .. "/tests", "**/*_spec.lua", false, true)
table.sort(files)

local selected = {}
for _, f in ipairs(files) do
  local keep = #patterns == 0
  for _, p in ipairs(patterns) do
    if f:find(p, 1, true) then keep = true end
  end
  if keep then selected[#selected + 1] = f end
end

for _, f in ipairs(selected) do
  t.file(f:sub(#root + 2))
  local chunk, err = loadfile(f)
  if not chunk then
    t.load_error(f, err)
  else
    local ok, e = xpcall(chunk, debug.traceback)
    if not ok then t.load_error(f, e) end
  end
end

local failed = t.report()
io.stdout:flush()
os.exit(math.min(failed, 255))
