-- vdiff3: two- and three-way diff and merge of files and directories.

local config  = require("vdiff3.config")
local session = require("vdiff3.session")

local M = {}

M.source = require("vdiff3.source")

function M.setup(opts)
  config.setup(opts)
  require("vdiff3.highlight").setup()
end

local function sources_of(inputs)
  local out = {}
  for _, role in ipairs({ "base", "local", "remote" }) do
    if inputs[role] ~= nil then out[role] = M.source.of(inputs[role]) end
  end
  return out
end

-- Diff of files or directories: inputs = { base?, local, remote } (sources,
-- paths or buffer numbers). opts.session: session replaced by the new one in
-- its tab. Returns the session.
function M.diff(inputs, opts)
  opts = opts or {}
  return session.open({
    mode       = "diff",
    sources    = sources_of(inputs),
    replace    = opts.session,
  })
end

-- Merge of files or directories into inputs.output (a path, a directory for
-- directories). opts.on_written(session, output) is called after each :w.
-- opts.session: session replaced by the new one in its tab.
function M.merge(inputs, opts)
  opts = opts or {}
  if not inputs.output then error("vdiff3: merge needs an output path") end
  return session.open({
    mode       = "merge",
    sources    = sources_of(inputs),
    output     = vim.fn.fnamemodify(inputs.output, ":p"):gsub("/$", ""),
    on_written = opts.on_written,
    mergetool  = opts.mergetool,
    replace    = opts.session,
  })
end

-- Arguments of :Vdiff3: [-o output] [base] a b (files or directories). Two
-- inputs are local and remote, three are base, local and remote; with -o (or
-- --output) the inputs are merged into output.
function M.command(args)
  local paths, output = {}, nil
  local i = 1
  while i <= #args do
    local a = args[i]
    if a == "-o" or a == "--output" then
      output = args[i + 1]
      i = i + 2
    else
      paths[#paths + 1] = a
      i = i + 1
    end
  end
  if #paths < 2 or #paths > 3 or (args[#args] == "-o") then
    vim.notify("vdiff3: usage: :Vdiff3 [-o output] [base] a b", vim.log.levels.ERROR)
    return nil
  end
  local inputs
  if #paths == 2 then
    inputs = { ["local"] = paths[1], remote = paths[2] }
  else
    inputs = { base = paths[1], ["local"] = paths[2], remote = paths[3] }
  end
  if output then
    inputs.output = output
    return M.merge(inputs)
  end
  return M.diff(inputs)
end

-- Session of the current tab, if any.
function M.current()
  return session.by_tab(vim.api.nvim_get_current_tabpage())
end

-- Show the file path (as in the tree, relative to the compared directories,
-- or absolute below one of them) in directory session s (default: the
-- session of the current tab). Returns false when there is no such session
-- or entry.
function M.show(path, s)
  s = s or M.current()
  return s ~= nil and s:show_path(path)
end

return M
