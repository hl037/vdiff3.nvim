-- hyperdiff: line diff of two or three inputs (blocks, aligned rows) and
-- inline diff of strings.
--
-- Only depends on Lua and vim.text.diff() (xdiff).

local M = {}

M.utf8     = require("hyperdiff.utf8")
M.tokenize = require("hyperdiff.tokenize")
M.myers    = require("hyperdiff.myers")
M.cleanup  = require("hyperdiff.cleanup")
M.lines    = require("hyperdiff.lines")
M.align    = require("hyperdiff.align")

-- Input from a text or from lines (see hyperdiff.lines).
M.from_text  = M.lines.from_text
M.from_lines = M.lines.from_lines
M.to_text    = M.lines.to_text

-- Blocks of two line arrays (see hyperdiff.diff2).
function M.diff2(a, b, opts)
  return require("hyperdiff.diff2").compute(a, b, opts)
end

-- Blocks of three line arrays, o being the common ancestor (see
-- hyperdiff.diff3).
function M.diff3(o, a, b, opts)
  return require("hyperdiff.diff3").compute(o, a, b, opts)
end

-- Changed byte ranges of two strings (see hyperdiff.inline).
function M.inline(a, b, opts)
  return require("hyperdiff.inline").diff(a, b, opts)
end

-- Lines of input name (from inputs, a table name → lines) in range r.
function M.range_lines(inputs, name, r)
  local out = {}
  local t = inputs[name]
  for i = r[1], r[1] + r[2] - 1 do out[#out + 1] = t[i] end
  return out
end

-- Result of the automatic merge of diff3 blocks: lines, and the number of
-- conflicts (whose lines are taken from conflict(block), default: none).
function M.auto_merge(blocks, o, a, b, conflict)
  local inputs = { o = o, a = a, b = b }
  local out, conflicts = {}, 0
  local function add(name, r)
    for _, l in ipairs(M.range_lines(inputs, name, r)) do out[#out + 1] = l end
  end
  for _, blk in ipairs(blocks) do
    local k = blk.kind
    if k == "equal" then
      add("a", blk.ranges.a)
    elseif k == "a" or k == "both" then
      add("a", blk.ranges.a)
    elseif k == "b" then
      add("b", blk.ranges.b)
    else
      conflicts = conflicts + 1
      for _, l in ipairs(conflict and conflict(blk) or {}) do out[#out + 1] = l end
    end
  end
  return out, conflicts
end

return M
