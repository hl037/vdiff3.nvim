-- Semantic cleanup of edit scripts over tokens (see hyperdiff.tokenize).
--
-- 1. An equality lying between two changes is absorbed into them when it is
--    not longer (in characters) than the larger side of the change before it
--    and than the larger side of the change after it. Repeated until stable.
-- 2. A change on one side only (pure insertion or pure deletion) between two
--    equalities is slid to the position whose boundaries fall best on word /
--    whitespace limits, when the slide keeps both texts.

local utf8     = require("hyperdiff.utf8")
local tokenize = require("hyperdiff.tokenize")
local myers    = require("hyperdiff.myers")

local M = {}

-- Regions of a script: { eq = n } or { del = n, ins = n }, with the token
-- index of their start in a (ia) and b (ib).
local function regions(script)
  local out = {}
  local ia, ib = 1, 1
  local cur
  for _, e in ipairs(script) do
    local op, n = e[1], e[2]
    if op == "=" then
      out[#out + 1] = { eq = n, ia = ia, ib = ib }
      cur = nil
      ia, ib = ia + n, ib + n
    else
      if not cur then
        cur = { del = 0, ins = 0, ia = ia, ib = ib }
        out[#out + 1] = cur
      end
      if op == "-" then
        cur.del = cur.del + n
        ia = ia + n
      else
        cur.ins = cur.ins + n
        ib = ib + n
      end
    end
  end
  return out
end

local function to_script(regs)
  local out = {}
  for _, r in ipairs(regs) do
    if r.eq then
      out[#out + 1] = { "=", r.eq }
    else
      out[#out + 1] = { "-", r.del }
      out[#out + 1] = { "+", r.ins }
    end
  end
  local clean = {}
  for _, e in ipairs(out) do
    if e[2] > 0 then clean[#clean + 1] = e end
  end
  return myers.normalize(clean)
end

local function weight(tokens, from, n)
  local w = 0
  for i = from, from + n - 1 do w = w + tokens[i].nchars end
  return w
end

-- Step 1. Returns the new script and whether something was absorbed.
local function eliminate_once(script, ta, tb)
  local regs = regions(script)
  local changed = false
  for k = 2, #regs - 1 do
    local r = regs[k]
    local before, after = regs[k - 1], regs[k + 1]
    if r.eq and not before.eq and not after.eq and not before.absorbed then
      local w = weight(ta, r.ia, r.eq)
      local left = math.max(weight(ta, before.ia, before.del), weight(tb, before.ib, before.ins))
      local right = math.max(weight(ta, after.ia, after.del), weight(tb, after.ib, after.ins))
      if w <= left and w <= right then
        -- The equality joins the change before it; the change after it is
        -- merged by the normalization.
        before.del = before.del + r.eq
        before.ins = before.ins + r.eq
        r.eq = 0
        r.absorbed = true
        after.absorbed = true
        changed = true
      end
    end
  end
  return to_script(regs), changed
end

-- Code points of the first and last characters of a token.
local function first_cp(t)
  local cp = utf8.decode(t.text, 1)
  return cp
end

local function last_cp(t)
  local chars = utf8.chars(t.text)
  return chars[#chars] and chars[#chars].cp
end

-- Score of a boundary between tokens x and y (nil: start / end of text).
local function boundary_score(x, y)
  if not x or not y then return 6 end
  local cx = tokenize.class(last_cp(x))
  local cy = tokenize.class(first_cp(y))
  if cx == "other" and cy == "space" then return 4 end
  if cx == "space" or cy == "space" then return 3 end
  if cx ~= cy then return 2 end
  if cx == "other" or cx == "single" then return 1 end
  return 0
end

-- Step 2.
local function shift_edits(script, ta, tb)
  local regs = regions(script)
  for k = 2, #regs - 1 do
    local L, E, R = regs[k - 1], regs[k], regs[k + 1]
    if L.eq and R.eq and not E.eq and (E.del == 0 or E.ins == 0) then
      local tokens, from, n
      if E.del > 0 then
        tokens, from, n = ta, E.ia, E.del
      else
        tokens, from, n = tb, E.ib, E.ins
      end
      -- Leftmost position.
      local s = 0
      while s > -L.eq and tokens[from + s - 1]
        and tokens[from + s - 1].text == tokens[from + s + n - 1].text do
        s = s - 1
      end
      local best, best_s = -1, 0
      while true do
        local score = boundary_score(tokens[from + s - 1], tokens[from + s])
          + boundary_score(tokens[from + s + n - 1], tokens[from + s + n])
        -- Ties go to the rightmost position.
        if score >= best then best, best_s = score, s end
        if s < R.eq and tokens[from + s + n] and tokens[from + s].text == tokens[from + s + n].text then
          s = s + 1
        else
          break
        end
      end
      -- The script positions follow from the region sizes.
      L.eq = L.eq + best_s
      R.eq = R.eq - best_s
    end
  end
  return to_script(regs)
end

-- Cleaned edit script of token arrays ta and tb.
function M.semantic(script, ta, tb)
  local changed = true
  local guard = 0
  while changed and guard < 1000 do
    script, changed = eliminate_once(script, ta, tb)
    guard = guard + 1
  end
  return shift_edits(script, ta, tb)
end

return M
