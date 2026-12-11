-- Blocks of two inputs a and b.
--
-- block = {
--   kind    = "equal" | "changed",
--   ranges  = { a = { start, count }, b = { start, count } },
--   ws_only = true when a changed block differs only by whitespace,
--   rows    = rows of the block (see hyperdiff.align),
-- }
--
-- The ranges of an input, in block order, are contiguous and cover it.

local lines = require("hyperdiff.lines")
local align = require("hyperdiff.align")

local M = {}

local function make_block(kind, a, as, ac, b, bs, bc, opts)
  local block = {
    kind    = kind,
    ranges  = { a = { as, ac }, b = { bs, bc } },
    ws_only = false,
  }
  if kind == "changed" then
    block.ws_only = lines.ws_only(a, as, ac, b, bs, bc)
    block.rows = align.rows2("a", a, as, ac, "b", b, bs, bc, opts)
  elseif ac == bc then
    block.rows = align.straight(block.ranges)
  else
    block.rows = align.rows2("a", a, as, ac, "b", b, bs, bc, opts)
  end
  return block
end

function M.compute(a, b, opts)
  opts = vim.tbl_extend("force", lines.defaults, opts or {})
  local hunks = lines.diff(a, b, opts)
  local blocks = {}
  local pa, pb = 1, 1
  local function equal_until(ea, eb)
    if ea > pa or eb > pb then
      blocks[#blocks + 1] = make_block("equal", a, pa, ea - pa, b, pb, eb - pb, opts)
    end
  end
  for _, h in ipairs(hunks) do
    equal_until(h[1], h[3])
    blocks[#blocks + 1] = make_block("changed", a, h[1], h[2], b, h[3], h[4], opts)
    pa, pb = h[1] + h[2], h[3] + h[4]
  end
  equal_until(#a + 1, #b + 1)
  return blocks
end

return M
