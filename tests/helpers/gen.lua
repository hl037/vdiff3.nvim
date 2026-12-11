-- Generators and checkers shared by the hyperdiff tests.

local M = {}

-- UTF-8 encoding of code point cp.
function M.encode(cp)
  if cp < 0x80 then return string.char(cp) end
  if cp < 0x800 then
    return string.char(0xC0 + math.floor(cp / 64), 0x80 + cp % 64)
  end
  if cp < 0x10000 then
    return string.char(0xE0 + math.floor(cp / 4096), 0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
  end
  return string.char(0xF0 + math.floor(cp / 262144), 0x80 + math.floor(cp / 4096) % 64,
    0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
end

-- Random code point that is neither a surrogate nor attached to the previous
-- character.
function M.plain_cp(r)
  local utf8 = require("hyperdiff.utf8")
  while true do
    local kind = r.int(1, 4)
    local cp
    if kind == 1 then cp = r.int(0x20, 0x7E)
    elseif kind == 2 then cp = r.int(0xA0, 0x7FF)
    elseif kind == 3 then cp = r.int(0x800, 0xFFFD)
    else cp = r.int(0x10000, 0x10FFFF) end
    local surrogate = cp >= 0xD800 and cp <= 0xDFFF
    local regional = cp >= 0x1F1E6 and cp <= 0x1F1FF
    if not surrogate and not regional and cp ~= 0x200D and not utf8.is_extend(cp) then
      return cp
    end
  end
end

-- Random valid UTF-8 string of n plain code points and their code points.
function M.utf8_string(r, n)
  local parts, cps = {}, {}
  for i = 1, n do
    cps[i] = M.plain_cp(r)
    parts[i] = M.encode(cps[i])
  end
  return table.concat(parts), cps
end

-- Random string over a small alphabet (frequent common parts).
function M.small_string(r, n, alphabet)
  alphabet = alphabet or { "a", "b", "c", " ", "(", ")", "é", "x" }
  local parts = {}
  for i = 1, n do parts[i] = r.pick(alphabet) end
  return table.concat(parts)
end

local VOCAB = {
  "local x = 1", "end", "", "return x", "if a then", "else", "foo()", "bar()",
  "  indented", "}", "{", "-- comment", "x = x + 1", "print(x)",
}

-- Random array of lines over a small vocabulary.
function M.lines(r, n, vocab)
  vocab = vocab or VOCAB
  local out = {}
  for i = 1, n do out[i] = r.pick(vocab) end
  return out
end

-- Copy of lines with random deletions, insertions and replacements.
function M.mutate(r, lines, rate, vocab)
  vocab = vocab or VOCAB
  rate = rate or 0.2
  local out = {}
  for _, l in ipairs(lines) do
    if r.chance(rate / 3) then
      out[#out + 1] = r.pick(vocab) .. " " .. r.int(1, 99)
    end
    if r.chance(rate / 3) then
      -- deleted
    elseif r.chance(rate / 3) then
      out[#out + 1] = l .. "!" .. r.int(1, 9)
    else
      out[#out + 1] = l
    end
  end
  if r.chance(rate) then out[#out + 1] = "tail " .. r.int(1, 99) end
  return out
end

-- Apply an edit script to arrays a and b: checks that it consumes them
-- exactly and that its equal parts match. Returns true or false and a
-- message.
function M.check_script(script, a, b)
  local ia, ib = 1, 1
  local prev
  for i, e in ipairs(script) do
    local op, n = e[1], e[2]
    if n <= 0 then return false, "entry " .. i .. " has count " .. n end
    if prev == op then return false, "entries " .. (i - 1) .. " and " .. i .. " have the same op" end
    if prev == "+" and op == "-" then return false, "\"+\" before \"-\" at entry " .. i end
    if op == "=" then
      for k = 0, n - 1 do
        if a[ia + k] ~= b[ib + k] then
          return false, ("equal entry %d: a[%d] ≠ b[%d]"):format(i, ia + k, ib + k)
        end
      end
      ia, ib = ia + n, ib + n
    elseif op == "-" then
      ia = ia + n
    else
      ib = ib + n
    end
    prev = op
  end
  if ia ~= #a + 1 then return false, ("script consumes %d elements of a out of %d"):format(ia - 1, #a) end
  if ib ~= #b + 1 then return false, ("script consumes %d elements of b out of %d"):format(ib - 1, #b) end
  return true
end

-- Number of common elements of an edit script.
function M.common(script)
  local n = 0
  for _, e in ipairs(script) do
    if e[1] == "=" then n = n + e[2] end
  end
  return n
end

-- Length of the longest common subsequence (dynamic programming).
function M.lcs(a, b)
  local prev = {}
  for j = 0, #b do prev[j] = 0 end
  for i = 1, #a do
    local cur = { [0] = 0 }
    for j = 1, #b do
      if a[i] == b[j] then
        cur[j] = prev[j - 1] + 1
      else
        cur[j] = math.max(prev[j], cur[j - 1])
      end
    end
    prev = cur
  end
  return prev[#b]
end

-- Checks the ranges and rows of blocks against inputs (name → lines).
-- Returns true or false and a message.
function M.check_blocks(blocks, inputs)
  local pos = {}
  for name in pairs(inputs) do pos[name] = 1 end
  for bi, blk in ipairs(blocks) do
    for name, r in pairs(blk.ranges) do
      if r[1] ~= pos[name] then
        return false, ("block %d: range of %s starts at %d, expected %d"):format(bi, name, r[1], pos[name])
      end
      if r[2] < 0 then return false, ("block %d: negative count for %s"):format(bi, name) end
      pos[name] = r[1] + r[2]
    end
    -- Rows: each line of each range once, in order.
    local next_line = {}
    for name, r in pairs(blk.ranges) do next_line[name] = r[1] end
    for ri, row in ipairs(blk.rows) do
      local any = false
      for name, l in pairs(row) do
        any = true
        if l ~= next_line[name] then
          return false, ("block %d row %d: %s line %d, expected %d"):format(bi, ri, name, l, next_line[name])
        end
        next_line[name] = l + 1
      end
      if not any then return false, ("block %d row %d is empty"):format(bi, ri) end
    end
    for name, r in pairs(blk.ranges) do
      if next_line[name] ~= r[1] + r[2] then
        return false, ("block %d: rows cover %s up to %d, range ends at %d"):format(
          bi, name, next_line[name] - 1, r[1] + r[2] - 1)
      end
    end
  end
  for name, t in pairs(inputs) do
    if pos[name] ~= #t + 1 then
      return false, ("ranges of %s cover %d lines out of %d"):format(name, pos[name] - 1, #t)
    end
  end
  return true
end

-- Lines of range r of t.
function M.range(t, r)
  local out = {}
  for i = r[1], r[1] + r[2] - 1 do out[#out + 1] = t[i] end
  return out
end

function M.same(x, y)
  if #x ~= #y then return false end
  for i = 1, #x do
    if x[i] ~= y[i] then return false end
  end
  return true
end

return M
