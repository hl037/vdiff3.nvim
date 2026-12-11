-- Changed parts of two strings (typically two paired lines).

local tokenize = require("hyperdiff.tokenize")
local myers    = require("hyperdiff.myers")
local cleanup  = require("hyperdiff.cleanup")

local M = {}

M.defaults = {
  granularity = "char", -- "char" or "word"
  cleanup     = true,   -- semantic cleanup
  max_len     = 4000,   -- beyond this total length in bytes, both strings are changed as a whole
  max_cost    = 2000,   -- search steps of the token diff
}

local function add_range(ranges, from, to)
  local last = ranges[#ranges]
  if last and last[2] == from then
    last[2] = to
  else
    ranges[#ranges + 1] = { from, to }
  end
end

local function texts(tokens)
  local out = {}
  for i, t in ipairs(tokens) do out[i] = t.text end
  return out
end

-- Changed byte ranges of a and b: { a = ranges, b = ranges } where a range is
-- { from, to }, 0-based start byte and exclusive end byte, always on character
-- boundaries. Ranges of a side are sorted and do not touch each other.
function M.diff(a, b, opts)
  opts = vim.tbl_extend("force", M.defaults, opts or {})
  local res = { a = {}, b = {} }
  if a == b then return res end
  if #a + #b > opts.max_len then
    if #a > 0 then res.a[1] = { 0, #a } end
    if #b > 0 then res.b[1] = { 0, #b } end
    return res
  end
  local split = opts.granularity == "word" and tokenize.words or tokenize.chars
  local ta, tb = split(a), split(b)
  local script = myers.diff(texts(ta), texts(tb), { max_cost = opts.max_cost })
  if opts.cleanup then script = cleanup.semantic(script, ta, tb) end
  local ia, ib = 1, 1
  for _, e in ipairs(script) do
    local op, n = e[1], e[2]
    if op == "=" then
      ia, ib = ia + n, ib + n
    elseif op == "-" then
      add_range(res.a, ta[ia].from - 1, ta[ia + n - 1].to)
      ia = ia + n
    else
      add_range(res.b, tb[ib].from - 1, tb[ib + n - 1].to)
      ib = ib + n
    end
  end
  return res
end

return M
