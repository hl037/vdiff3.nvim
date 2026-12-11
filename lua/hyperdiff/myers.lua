-- Myers O(ND) diff of two arrays, in linear space (middle snake bisection).
--
-- The result is an edit script: an array of { op, n } where op is "=" (n
-- elements common to both arrays), "-" (n elements of a only) or "+" (n
-- elements of b only). Consecutive entries never have the same op, and in a
-- run of changes "-" comes before "+".

local M = {}

-- Script builder merging consecutive entries.
local function push(out, op, n)
  if n <= 0 then return end
  local last = out[#out]
  if last and last[1] == op then
    last[2] = last[2] + n
  else
    out[#out + 1] = { op, n }
  end
end

local diff_range

-- Middle snake of a[alo..ahi] and b[blo..bhi] (both non-empty, no common
-- prefix or suffix). Returns the split point (x, y) as counts of elements of
-- a and b before it, or nil when budget runs out.
local function bisect(a, alo, n, b, blo, m, budget)
  local max_d = math.floor((n + m + 1) / 2)
  local off = max_d + 1
  local v1, v2 = {}, {}
  for i = 0, 2 * max_d + 2 do v1[i] = -1; v2[i] = -1 end
  v1[off + 1] = 0
  v2[off + 1] = 0
  local delta = n - m
  local front = delta % 2 ~= 0
  local k1start, k1end, k2start, k2end = 0, 0, 0, 0
  for d = 0, max_d - 1 do
    budget.left = budget.left - 1
    if budget.left < 0 then return nil end
    -- Forward path.
    for k1 = -d + k1start, d - k1end, 2 do
      local k1o = off + k1
      local x1
      if k1 == -d or (k1 ~= d and v1[k1o - 1] < v1[k1o + 1]) then
        x1 = v1[k1o + 1]
      else
        x1 = v1[k1o - 1] + 1
      end
      local y1 = x1 - k1
      while x1 < n and y1 < m and a[alo + x1] == b[blo + y1] do
        x1 = x1 + 1
        y1 = y1 + 1
      end
      v1[k1o] = x1
      if x1 > n then
        k1end = k1end + 2
      elseif y1 > m then
        k1start = k1start + 2
      elseif front then
        local k2o = off + delta - k1
        if k2o >= 0 and k2o <= 2 * max_d + 2 and v2[k2o] ~= -1 then
          local x2 = n - v2[k2o]
          if x1 >= x2 then return x1, y1 end
        end
      end
    end
    -- Reverse path.
    for k2 = -d + k2start, d - k2end, 2 do
      local k2o = off + k2
      local x2
      if k2 == -d or (k2 ~= d and v2[k2o - 1] < v2[k2o + 1]) then
        x2 = v2[k2o + 1]
      else
        x2 = v2[k2o - 1] + 1
      end
      local y2 = x2 - k2
      while x2 < n and y2 < m and a[alo + n - x2 - 1] == b[blo + m - y2 - 1] do
        x2 = x2 + 1
        y2 = y2 + 1
      end
      v2[k2o] = x2
      if x2 > n then
        k2end = k2end + 2
      elseif y2 > m then
        k2start = k2start + 2
      elseif not front then
        local k1o = off + delta - k2
        if k1o >= 0 and k1o <= 2 * max_d + 2 and v1[k1o] ~= -1 then
          local x1 = v1[k1o]
          local y1 = off + x1 - k1o
          if x1 >= n - x2 then return x1, y1 end
        end
      end
    end
  end
  return nil
end

-- Edit script of a[alo .. alo+n-1] against b[blo .. blo+m-1], appended to out.
diff_range = function(a, alo, n, b, blo, m, out, budget)
  -- Common prefix.
  local p = 0
  while p < n and p < m and a[alo + p] == b[blo + p] do p = p + 1 end
  push(out, "=", p)
  alo, n, blo, m = alo + p, n - p, blo + p, m - p
  -- Common suffix.
  local s = 0
  while s < n and s < m and a[alo + n - 1 - s] == b[blo + m - 1 - s] do s = s + 1 end
  n, m = n - s, m - s

  if n == 0 or m == 0 then
    push(out, "-", n)
    push(out, "+", m)
  else
    local x, y = bisect(a, alo, n, b, blo, m, budget)
    if x then
      diff_range(a, alo, x, b, blo, y, out, budget)
      diff_range(a, alo + x, n - x, b, blo + y, m - y, out, budget)
    else
      push(out, "-", n)
      push(out, "+", m)
    end
  end
  push(out, "=", s)
end

-- Put "-" before "+" in every run of changes and merge consecutive entries.
function M.normalize(script)
  local out = {}
  local del, ins = 0, 0
  for _, e in ipairs(script) do
    if e[1] == "=" then
      push(out, "-", del)
      push(out, "+", ins)
      del, ins = 0, 0
      push(out, "=", e[2])
    elseif e[1] == "-" then
      del = del + e[2]
    else
      ins = ins + e[2]
    end
  end
  push(out, "-", del)
  push(out, "+", ins)
  return out
end

-- Edit script turning array a into array b (elements compared with ==).
-- opts.max_cost bounds the number of search steps; beyond it, the remaining
-- differing ranges are each reported as one deletion and one insertion.
function M.diff(a, b, opts)
  local budget = { left = (opts and opts.max_cost) or math.huge }
  local out = {}
  diff_range(a, 1, #a, b, 1, #b, out, budget)
  return M.normalize(out)
end

return M
