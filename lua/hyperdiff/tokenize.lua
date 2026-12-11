-- Split a string into tokens for the inline diff.
--
-- A token is { text, from, to, nchars }: its bytes, the 1-based byte
-- positions of its first and last byte, and its number of characters.

local utf8 = require("hyperdiff.utf8")

local M = {}

local function is_space(cp)
  return cp == 0x20 or cp == 0x09 or cp == 0x0B or cp == 0x0C or cp == 0x0D
    or cp == 0xA0 or cp == 0x1680 or (cp >= 0x2000 and cp <= 0x200A)
    or cp == 0x202F or cp == 0x205F or cp == 0x3000
end

local function is_word(cp)
  if cp >= 0x30 and cp <= 0x39 then return true end -- 0-9
  if cp >= 0x41 and cp <= 0x5A then return true end -- A-Z
  if cp >= 0x61 and cp <= 0x7A then return true end -- a-z
  if cp == 0x5F then return true end                -- _
  if cp < 0x80 then return false end
  if is_space(cp) then return false end
  -- General punctuation, CJK symbols and punctuation, fullwidth forms
  -- punctuation.
  if (cp >= 0x2010 and cp <= 0x2027) or (cp >= 0x2030 and cp <= 0x205E)
  or (cp >= 0x3001 and cp <= 0x303F) or (cp >= 0xFF01 and cp <= 0xFF0F)
  or (cp >= 0xFF1A and cp <= 0xFF20) or (cp >= 0xFF3B and cp <= 0xFF40)
  or (cp >= 0xFF5B and cp <= 0xFF65) or cp == 0xA1 or cp == 0xBF
  or cp == 0xAB or cp == 0xBB or cp == 0xB7 then
    return false
  end
  return true
end

-- CJK ideographs, kana and hangul syllables are words of one character.
local function is_single(cp)
  return (cp >= 0x3040 and cp <= 0x30FF) or (cp >= 0x3400 and cp <= 0x4DBF)
    or (cp >= 0x4E00 and cp <= 0x9FFF) or (cp >= 0xAC00 and cp <= 0xD7AF)
    or (cp >= 0xF900 and cp <= 0xFAFF) or (cp >= 0x20000 and cp <= 0x3FFFF)
end

-- Class of a character: "word", "space", "single" or "other".
function M.class(cp)
  if cp == nil then return "other" end
  if is_space(cp) then return "space" end
  if is_single(cp) then return "single" end
  if is_word(cp) then return "word" end
  return "other"
end

-- One token per character.
function M.chars(s)
  local out = {}
  for i, c in ipairs(utf8.chars(s)) do
    out[i] = { text = s:sub(c.from, c.to), from = c.from, to = c.to, nchars = 1 }
  end
  return out
end

-- Runs of word characters, runs of whitespace, any other character alone.
function M.words(s)
  local out = {}
  local cur, cur_class
  for _, c in ipairs(utf8.chars(s)) do
    local cls = M.class(c.cp)
    if cur and cls == cur_class and (cls == "word" or cls == "space") then
      cur.to = c.to
      cur.nchars = cur.nchars + 1
    else
      cur = { from = c.from, to = c.to, nchars = 1 }
      cur_class = cls
      out[#out + 1] = cur
    end
  end
  for _, t in ipairs(out) do t.text = s:sub(t.from, t.to) end
  return out
end

return M
