-- UTF-8 decoding into characters.
--
-- A character is a code point together with the code points attached to it:
-- combining marks, variation selectors, emoji modifiers, a zero-width joiner
-- and the code point following it, and the second regional indicator of a
-- flag. A byte that does not start a valid UTF-8 sequence is a character of
-- its own (code point nil).

local M = {}

local byte = string.byte

-- Code point and length of the sequence starting at byte i of s. Returns nil
-- and 1 when the bytes at i do not form a valid, shortest-form sequence.
function M.decode(s, i)
  local c = byte(s, i)
  if not c then return nil, 0 end
  if c < 0x80 then return c, 1 end
  local len, cp, min
  if c >= 0xC2 and c <= 0xDF then
    len, cp, min = 2, c - 0xC0, 0x80
  elseif c >= 0xE0 and c <= 0xEF then
    len, cp, min = 3, c - 0xE0, 0x800
  elseif c >= 0xF0 and c <= 0xF4 then
    len, cp, min = 4, c - 0xF0, 0x10000
  else
    return nil, 1
  end
  for k = 1, len - 1 do
    local cc = byte(s, i + k)
    if not cc or cc < 0x80 or cc > 0xBF then return nil, 1 end
    cp = cp * 64 + (cc - 0x80)
  end
  if cp < min or cp > 0x10FFFF or (cp >= 0xD800 and cp <= 0xDFFF) then
    return nil, 1
  end
  return cp, len
end

-- Ranges of code points attached to the preceding character.
local EXTEND = {
  { 0x0300, 0x036F }, { 0x0483, 0x0489 }, { 0x0591, 0x05BD }, { 0x0610, 0x061A },
  { 0x064B, 0x065F }, { 0x0E31, 0x0E31 }, { 0x0E34, 0x0E3A }, { 0x0E47, 0x0E4E },
  { 0x1AB0, 0x1AFF }, { 0x1DC0, 0x1DFF }, { 0x200C, 0x200C }, { 0x20D0, 0x20FF },
  { 0x302A, 0x302F }, { 0x3099, 0x309A }, { 0xFE00, 0xFE0F }, { 0xFE20, 0xFE2F },
  { 0x1F3FB, 0x1F3FF }, { 0xE0020, 0xE007F }, { 0xE0100, 0xE01EF },
}

local ZWJ = 0x200D

function M.is_extend(cp)
  if not cp then return false end
  for _, r in ipairs(EXTEND) do
    if cp >= r[1] and cp <= r[2] then return true end
  end
  return false
end

local function is_regional(cp)
  return cp ~= nil and cp >= 0x1F1E6 and cp <= 0x1F1FF
end

-- Characters of s: array of { from, to, cp } where from and to are the
-- 1-based byte positions of the first and last byte, and cp the code point of
-- the first code point (nil for an invalid byte).
function M.chars(s)
  local out = {}
  local n = #s
  local i = 1
  local ri_open = false -- the last character is a lone regional indicator
  while i <= n do
    local cp, len = M.decode(s, i)
    local last = out[#out]
    local attach = false
    if last and cp then
      if M.is_extend(cp) then
        attach = last.cp ~= nil
      elseif last.zwj then
        attach = true
      elseif cp == ZWJ then
        attach = last.cp ~= nil
      elseif is_regional(cp) and ri_open then
        attach = true
      end
    end
    if attach then
      last.to = i + len - 1
      last.zwj = cp == ZWJ
      if is_regional(cp) then ri_open = false end
    else
      out[#out + 1] = { from = i, to = i + len - 1, cp = cp, zwj = false }
      ri_open = is_regional(cp)
    end
    i = i + len
  end
  for _, c in ipairs(out) do c.zwj = nil end
  return out
end

-- True when byte position i of s (1-based, 1..#s+1) is the first byte of a
-- character of M.chars(s), or the end of s.
function M.is_boundary(s, i)
  if i == 1 or i == #s + 1 then return true end
  for _, c in ipairs(M.chars(s)) do
    if c.from == i then return true end
    if c.from > i then return false end
  end
  return false
end

return M
