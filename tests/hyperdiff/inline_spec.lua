local hd      = require("hyperdiff")
local cleanup = require("hyperdiff.cleanup")
local myers   = require("hyperdiff.myers")
local tok     = require("hyperdiff.tokenize")
local utf8    = require("hyperdiff.utf8")
local t       = require("helpers.t")
local gen     = require("helpers.gen")

local function texts(tokens)
  local out = {}
  for i, tk in ipairs(tokens) do out[i] = tk.text end
  return out
end

-- Text outside the ranges of s.
local function unchanged(s, ranges)
  local parts, pos = {}, 0
  for _, r in ipairs(ranges) do
    parts[#parts + 1] = s:sub(pos + 1, r[1])
    pos = r[2]
  end
  parts[#parts + 1] = s:sub(pos + 1)
  return table.concat(parts)
end

local function check_ranges(s, ranges)
  local prev_end = -1
  for _, r in ipairs(ranges) do
    ok(r[1] < r[2], "non-empty range")
    ok(r[1] > prev_end, "sorted, non-touching ranges")
    ok(r[1] >= 0 and r[2] <= #s, "range inside the string")
    ok(utf8.is_boundary(s, r[1] + 1), ("range start %d on a character boundary of %q"):format(r[1], s))
    ok(utf8.is_boundary(s, r[2] + 1), ("range end %d on a character boundary of %q"):format(r[2], s))
    prev_end = r[2]
  end
end

local function check_inline(a, b, opts)
  local res = hd.inline(a, b, opts)
  check_ranges(a, res.a)
  check_ranges(b, res.b)
  eq(unchanged(a, res.a), unchanged(b, res.b), ("unchanged parts of %q / %q"):format(a, b))
  return res
end

describe("cleanup.semantic", function()
  it("keeps the script valid on random inputs", function()
    local r = t.rng(8)
    for _ = 1, 1000 do
      local a = gen.small_string(r, r.int(0, 25))
      local b = gen.small_string(r, r.int(0, 25))
      for _, split in ipairs({ tok.chars, tok.words }) do
        local ta, tb = split(a), split(b)
        local s = cleanup.semantic(myers.diff(texts(ta), texts(tb)), ta, tb)
        local good, msg = gen.check_script(s, texts(ta), texts(tb))
        ok(good, (msg or "") .. (" (%q / %q)"):format(a, b))
      end
    end
  end)

  it("absorbs a short equality between two larger changes", function()
    local ta, tb = tok.chars("xxxAyyy"), tok.chars("zzzAwww")
    local s = cleanup.semantic(myers.diff(texts(ta), texts(tb)), ta, tb)
    eq(s, { { "-", 7 }, { "+", 7 } })
  end)

  it("keeps an equality longer than the changes around it", function()
    local ta, tb = tok.chars("xABCDy"), tok.chars("zABCDw")
    local s = cleanup.semantic(myers.diff(texts(ta), texts(tb)), ta, tb)
    eq(s, { { "-", 1 }, { "+", 1 }, { "=", 4 }, { "-", 1 }, { "+", 1 } })
  end)

  it("keeps equalities at the start and at the end", function()
    local ta, tb = tok.chars("Axy"), tok.chars("Azw")
    local s = cleanup.semantic(myers.diff(texts(ta), texts(tb)), ta, tb)
    eq(s, { { "=", 1 }, { "-", 2 }, { "+", 2 } })
  end)

  it("slides an insertion to the end of the text", function()
    local ta, tb = tok.chars("a b"), tok.chars("a b b")
    local s = cleanup.semantic(myers.diff(texts(ta), texts(tb)), ta, tb)
    eq(s, { { "=", 3 }, { "+", 2 } })
  end)

  it("slides an insertion onto word boundaries", function()
    local ta, tb = tok.chars("the cat"), tok.chars("the fat cat")
    local s = cleanup.semantic(myers.diff(texts(ta), texts(tb)), ta, tb)
    -- "fat " or " fat" inserted at a word boundary, not "at c" or "t ca".
    local res = hd.inline("the cat", "the fat cat")
    local inserted = ("the fat cat"):sub(res.b[1][1] + 1, res.b[1][2])
    ok(inserted == "fat " or inserted == " fat", "inserted text: " .. inserted)
    eq(#s, 3)
  end)
end)

describe("inline", function()
  it("returns no range for equal strings", function()
    eq(hd.inline("same", "same"), { a = {}, b = {} })
    eq(hd.inline("", ""), { a = {}, b = {} })
  end)

  it("marks a whole string against an empty one", function()
    eq(hd.inline("abc", ""), { a = { { 0, 3 } }, b = {} })
    eq(hd.inline("", "é"), { a = {}, b = { { 0, 2 } } })
  end)

  it("finds a changed character", function()
    eq(hd.inline("abc", "abd"), { a = { { 2, 3 } }, b = { { 2, 3 } } })
  end)

  it("finds an insertion and a deletion", function()
    eq(hd.inline("abc", "abXc"), { a = {}, b = { { 2, 3 } } })
    eq(hd.inline("abXc", "abc"), { a = { { 2, 3 } }, b = {} })
  end)

  it("uses byte offsets of multi-byte characters", function()
    eq(hd.inline("café", "cafe"), { a = { { 3, 5 } }, b = { { 3, 4 } } })
  end)

  it("treats a combining sequence as one character", function()
    eq(hd.inline("cafe\u{0301}", "cafe"), { a = { { 3, 6 } }, b = { { 3, 4 } } })
  end)

  it("merges scattered changes of different words", function()
    eq(hd.inline("function foo(bar)", "function baz(qux)"),
      { a = { { 9, 16 } }, b = { { 9, 16 } } })
  end)

  it("keeps separate changes separated by a long common part", function()
    eq(hd.inline("x = alpha + beta", "x = gamma + beta"), { a = { { 4, 8 } }, b = { { 4, 8 } } })
    eq(hd.inline("first word, second word", "first WORD, second WORD"),
      { a = { { 6, 10 }, { 19, 23 } }, b = { { 6, 10 }, { 19, 23 } } })
  end)

  it("works on words", function()
    eq(hd.inline("the quick fox", "the quack fox", { granularity = "word" }),
      { a = { { 4, 9 } }, b = { { 4, 9 } } })
    eq(hd.inline("a b", "a  b", { granularity = "word" }), { a = { { 1, 2 } }, b = { { 1, 3 } } })
  end)

  it("marks long strings as a whole", function()
    local a, b = ("x"):rep(30), ("x"):rep(29) .. "y"
    eq(hd.inline(a, b, { max_len = 50 }), { a = { { 0, 30 } }, b = { { 0, 30 } } })
  end)

  it("can skip the cleanup", function()
    local res = hd.inline("xxxAyyy", "zzzAwww", { cleanup = false })
    eq(res, { a = { { 0, 3 }, { 4, 7 } }, b = { { 0, 3 }, { 4, 7 } } })
  end)

  it("keeps ranges on character boundaries and the unchanged parts equal", function()
    local r = t.rng(9)
    local alphabet = { "a", "b", " ", "é", "e\u{0301}", "日", "👍\u{1F3FD}", "🇫🇷", "\xFF", "(" }
    for _ = 1, 1000 do
      local a = gen.small_string(r, r.int(0, 20), alphabet)
      local b = gen.small_string(r, r.int(0, 20), alphabet)
      check_inline(a, b)
      check_inline(a, b, { granularity = "word" })
      check_inline(a, b, { cleanup = false })
    end
  end)

  it("handles random valid UTF-8 strings derived from each other", function()
    local r = t.rng(10)
    for _ = 1, 300 do
      local a = gen.utf8_string(r, r.int(0, 30))
      local b = a
      for _ = 1, r.int(0, 3) do
        local chars = utf8.chars(b)
        if #chars > 0 then
          local c = chars[r.int(1, #chars)]
          b = b:sub(1, c.from - 1) .. gen.utf8_string(r, r.int(0, 2)) .. b:sub(c.to + 1)
        end
      end
      check_inline(a, b)
    end
  end)
end)
