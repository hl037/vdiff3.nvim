-- Blocks of three inputs: o (common ancestor), a and b.
--
-- block = {
--   kind    = "equal"    -- same text in o, a and b
--           | "a"        -- changed in a only
--           | "b"        -- changed in b only
--           | "both"     -- same change in a and b
--           | "conflict",-- different changes in a and b
--   ranges  = { o = { start, count }, a = { … }, b = { … } },
--   ws_only = true when the change (a against b for a conflict, the changed
--             side against o otherwise) is whitespace only,
--   rows    = rows of the block (see hyperdiff.align),
-- }
--
-- The ranges of an input, in block order, are contiguous and cover it.
--
-- Hunks of o→a and o→b are grouped when their ranges of o overlap; two
-- insertions at the same position of o overlap, and an insertion strictly
-- inside a changed range overlaps it. Hunks that only touch stay in separate
-- blocks unless opts.adjacent is "conflict" (git behavior).

local lines = require("hyperdiff.lines")
local align = require("hyperdiff.align")

local M = {}

M.defaults = {
  adjacent         = "merge", -- "merge" or "conflict"
  reduce_conflicts = true,    -- lines common to a and b at the start / end of a conflict leave it
}

local function overlap(h, m, touching)
  local hs, he = h.os, h.os + h.oc
  local ms, me = m.os, m.os + m.oc
  if h.oc > 0 and m.oc > 0 then
    if touching then return hs <= me and ms <= he end
    return hs < me and ms < he
  elseif h.oc == 0 and m.oc == 0 then
    return hs == ms
  end
  local p, s, e
  if h.oc == 0 then p, s, e = hs, ms, me else p, s, e = ms, hs, he end
  if touching then return s <= p and p <= e end
  return s < p and p < e
end

local function sorted_hunks(o, a, b, opts)
  local all = {}
  for _, h in ipairs(lines.diff(o, a, opts)) do
    all[#all + 1] = { side = "a", os = h[1], oc = h[2], xs = h[3], xc = h[4] }
  end
  for _, h in ipairs(lines.diff(o, b, opts)) do
    all[#all + 1] = { side = "b", os = h[1], oc = h[2], xs = h[3], xc = h[4] }
  end
  table.sort(all, function(x, y)
    if x.os ~= y.os then return x.os < y.os end
    if (x.oc == 0) ~= (y.oc == 0) then return x.oc == 0 end
    if x.side ~= y.side then return x.side == "a" end
    return x.oc < y.oc
  end)
  return all
end

local function group(hunks, touching)
  local groups = {}
  local cur
  for _, h in ipairs(hunks) do
    local joins = false
    if cur then
      for _, m in ipairs(cur) do
        if overlap(h, m, touching) then joins = true; break end
      end
    end
    if joins then
      cur[#cur + 1] = h
    else
      cur = { h }
      groups[#groups + 1] = cur
    end
  end
  return groups
end

local function new_block(kind, os, oc, as, ac, bs, bc)
  return { kind = kind, ranges = { o = { os, oc }, a = { as, ac }, b = { bs, bc } } }
end

-- Kind of a block from the texts of its ranges.
local function classify(o, a, b, blk, opts)
  local r = blk.ranges
  local eq_a = lines.same(o, r.o[1], r.o[2], a, r.a[1], r.a[2], opts)
  local eq_b = lines.same(o, r.o[1], r.o[2], b, r.b[1], r.b[2], opts)
  if eq_a and eq_b then return "equal" end
  if eq_a then return "b" end
  if eq_b then return "a" end
  if lines.same(a, r.a[1], r.a[2], b, r.b[1], r.b[2], opts) then return "both" end
  return "conflict"
end

-- Split a conflict block into the lines common to a and b at its start and
-- end (equal when o has them too, both otherwise) and the remaining conflict
-- (both when a and b are left with the same lines).
local function reduce(o, a, b, blk, opts)
  local r = blk.ranges
  local os, oc, as, ac, bs, bc = r.o[1], r.o[2], r.a[1], r.a[2], r.b[1], r.b[2]
  local out = {}

  -- Prefix.
  local pre = 0
  while pre < ac and pre < bc and a[as + pre] == b[bs + pre] do pre = pre + 1 end
  local pre_o = 0
  while pre_o < pre and pre_o < oc and o[os + pre_o] == a[as + pre_o] do pre_o = pre_o + 1 end
  -- Suffix, within what the prefix leaves.
  local suf = 0
  while suf < ac - pre and suf < bc - pre
    and a[as + ac - 1 - suf] == b[bs + bc - 1 - suf] do
    suf = suf + 1
  end
  local suf_o = 0
  while suf_o < suf and suf_o < oc - pre_o
    and o[os + oc - 1 - suf_o] == a[as + ac - 1 - suf_o] do
    suf_o = suf_o + 1
  end

  if pre == 0 and suf == 0 then return { blk } end

  if pre_o > 0 then
    out[#out + 1] = new_block("equal", os, pre_o, as, pre_o, bs, pre_o)
  end
  if pre > pre_o then
    out[#out + 1] = new_block("both", os + pre_o, 0, as + pre_o, pre - pre_o, bs + pre_o, pre - pre_o)
  end
  local mid = new_block("conflict",
    os + pre_o, oc - pre_o - suf_o,
    as + pre, ac - pre - suf,
    bs + pre, bc - pre - suf)
  local m = mid.ranges
  if m.o[2] > 0 or m.a[2] > 0 or m.b[2] > 0 then
    -- The rest stays a conflict, even when one side matches o once trimmed.
    if lines.same(a, m.a[1], m.a[2], b, m.b[1], m.b[2], opts) then mid.kind = "both" end
    out[#out + 1] = mid
  end
  if suf > suf_o then
    out[#out + 1] = new_block("both",
      os + oc - suf_o, 0,
      as + ac - suf, suf - suf_o,
      bs + bc - suf, suf - suf_o)
  end
  if suf_o > 0 then
    out[#out + 1] = new_block("equal", os + oc - suf_o, suf_o,
      as + ac - suf_o, suf_o, bs + bc - suf_o, suf_o)
  end
  return out
end

local function finish(o, a, b, blk, opts)
  local r = blk.ranges
  local os, oc, as, ac, bs, bc = r.o[1], r.o[2], r.a[1], r.a[2], r.b[1], r.b[2]
  local k = blk.kind
  if k == "a" then
    blk.ws_only = lines.ws_only(o, os, oc, a, as, ac)
  elseif k == "b" then
    blk.ws_only = lines.ws_only(o, os, oc, b, bs, bc)
  elseif k == "both" then
    blk.ws_only = lines.ws_only(o, os, oc, a, as, ac)
  elseif k == "conflict" then
    blk.ws_only = lines.ws_only(a, as, ac, b, bs, bc)
  else
    blk.ws_only = false
  end
  if k == "equal" and oc == ac and oc == bc then
    blk.rows = align.straight(r)
  else
    blk.rows = align.rows3(o, os, oc, a, as, ac, b, bs, bc, opts)
  end
  return blk
end

function M.compute(o, a, b, opts)
  opts = vim.tbl_extend("force", lines.defaults, M.defaults, opts or {})
  local touching = opts.adjacent == "conflict"
  local groups = group(sorted_hunks(o, a, b, opts), touching)

  local raw = {}
  local pos, da, db = 1, 0, 0 -- next o line; a line = o line + da, b line = o line + db
  local function equal_until(e)
    if e > pos then
      raw[#raw + 1] = new_block("equal", pos, e - pos, pos + da, e - pos, pos + db, e - pos)
    end
  end
  for _, g in ipairs(groups) do
    local gs, ge = math.huge, -math.huge
    local sa, sb = 0, 0
    for _, h in ipairs(g) do
      gs = math.min(gs, h.os)
      ge = math.max(ge, h.os + h.oc)
      if h.side == "a" then sa = sa + h.xc - h.oc else sb = sb + h.xc - h.oc end
    end
    equal_until(gs)
    local blk = new_block("?", gs, ge - gs, gs + da, ge - gs + sa, gs + db, ge - gs + sb)
    blk.kind = classify(o, a, b, blk, opts)
    raw[#raw + 1] = blk
    da, db = da + sa, db + sb
    pos = ge
  end
  equal_until(#o + 1)

  -- Reduction of conflicts, then merge of consecutive equal blocks.
  local parts = {}
  for _, blk in ipairs(raw) do
    local split = { blk }
    if blk.kind == "conflict" and opts.reduce_conflicts then split = reduce(o, a, b, blk, opts) end
    for _, p in ipairs(split) do
      local last = parts[#parts]
      if last and last.kind == "equal" and p.kind == "equal" then
        for name, r in pairs(last.ranges) do r[2] = r[2] + p.ranges[name][2] end
      else
        parts[#parts + 1] = p
      end
    end
  end
  local blocks = {}
  for i, p in ipairs(parts) do blocks[i] = finish(o, a, b, p, opts) end
  return blocks
end

return M
