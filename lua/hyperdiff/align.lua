-- Rows: alignment of the lines of a block for a side-by-side display.
--
-- A row is a table mapping input names to line numbers; a missing name is a
-- filler line. The rows of a block list every line of its ranges exactly
-- once, in order.

local lines = require("hyperdiff.lines")

local M = {}

local function slice(t, from, n)
  local out = {}
  for i = 1, n do out[i] = t[from + i - 1] end
  return out
end

-- Rows of ka:a[as .. as+ac-1] against kb:b[bs .. bs+bc-1]. Lines are paired
-- by linematch inside the hunks of their diff, and one to one in their
-- common parts.
function M.rows2(ka, a, as, ac, kb, b, bs, bc, opts)
  local rows = {}
  if ac == 0 or bc == 0 then
    for i = 0, ac - 1 do rows[#rows + 1] = { [ka] = as + i } end
    for i = 0, bc - 1 do rows[#rows + 1] = { [kb] = bs + i } end
    return rows
  end
  local o = vim.tbl_extend("force", opts or {}, { use_linematch = true })
  local hunks = lines.diff(slice(a, as, ac), slice(b, bs, bc), o)
  local ia, ib = 1, 1 -- next relative line of a and b
  local function pair_until(ea, eb)
    while ia < ea and ib < eb do
      rows[#rows + 1] = { [ka] = as + ia - 1, [kb] = bs + ib - 1 }
      ia, ib = ia + 1, ib + 1
    end
    -- Unequal counts only happen under the blank line option.
    while ia < ea do
      rows[#rows + 1] = { [ka] = as + ia - 1 }
      ia = ia + 1
    end
    while ib < eb do
      rows[#rows + 1] = { [kb] = bs + ib - 1 }
      ib = ib + 1
    end
  end
  for _, h in ipairs(hunks) do
    local hs_a, hc_a, hs_b, hc_b = h[1], h[2], h[3], h[4]
    pair_until(hs_a, hs_b)
    for i = 0, math.max(hc_a, hc_b) - 1 do
      local row = {}
      if i < hc_a then row[ka] = as + hs_a + i - 1 end
      if i < hc_b then row[kb] = bs + hs_b + i - 1 end
      rows[#rows + 1] = row
    end
    ia, ib = hs_a + hc_a, hs_b + hc_b
  end
  pair_until(ac + 1, bc + 1)
  return rows
end

-- Rows of a block given as one to one ranges (equal content).
function M.straight(ranges)
  local rows = {}
  local n
  for _, r in pairs(ranges) do n = r[2]; break end
  for i = 0, (n or 0) - 1 do
    local row = {}
    for k, r in pairs(ranges) do row[k] = r[1] + i end
    rows[#rows + 1] = row
  end
  return rows
end

-- For rows of o against x, the x lines paired with each o line (anchor[k]
-- for o line os+k-1) and the x lines placed before each o line (gaps[k],
-- gaps[oc+1] after the last one).
local function split_by_pivot(rows, os, oc, kx)
  local anchor, gaps = {}, {}
  for k = 1, oc + 1 do gaps[k] = {} end
  local k = 1
  for _, r in ipairs(rows) do
    if r.o then
      k = r.o - os + 1
      anchor[k] = r[kx]
      k = k + 1
    else
      local g = gaps[k]
      g[#g + 1] = r[kx]
    end
  end
  return anchor, gaps
end

-- Rows of the inputs o, a and b over a block, with o as pivot: a and b are
-- each aligned on o; lines of a and b placed between the same two lines of o
-- are aligned together.
function M.rows3(o, os, oc, a, as, ac, b, bs, bc, opts)
  local ra = M.rows2("o", o, os, oc, "a", a, as, ac, opts)
  local rb = M.rows2("o", o, os, oc, "b", b, bs, bc, opts)
  local anchor_a, gaps_a = split_by_pivot(ra, os, oc, "a")
  local anchor_b, gaps_b = split_by_pivot(rb, os, oc, "b")
  local rows = {}
  for k = 1, oc + 1 do
    local ga, gb = gaps_a[k], gaps_b[k]
    if #ga > 0 or #gb > 0 then
      local sa = ga[1] or as
      local sb = gb[1] or bs
      for _, r in ipairs(M.rows2("a", a, sa, #ga, "b", b, sb, #gb, opts)) do
        rows[#rows + 1] = r
      end
    end
    if k <= oc then
      rows[#rows + 1] = { o = os + k - 1, a = anchor_a[k], b = anchor_b[k] }
    end
  end
  return rows
end

return M
