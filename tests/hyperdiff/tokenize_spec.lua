local tokenize = require("hyperdiff.tokenize")
local t        = require("helpers.t")
local gen      = require("helpers.gen")

local function texts(tokens)
  local out = {}
  for i, tk in ipairs(tokens) do out[i] = tk.text end
  return out
end

local function check_cover(s, tokens)
  local pos = 1
  for _, tk in ipairs(tokens) do
    eq(tk.from, pos, "contiguous")
    eq(tk.text, s:sub(tk.from, tk.to), "text matches range")
    ok(tk.nchars >= 1, "at least one character")
    pos = tk.to + 1
  end
  eq(pos, #s + 1, "covers the string")
end

describe("tokenize.class", function()
  it("classifies characters", function()
    eq(tokenize.class(("a"):byte()), "word")
    eq(tokenize.class(("Z"):byte()), "word")
    eq(tokenize.class(("7"):byte()), "word")
    eq(tokenize.class(("_"):byte()), "word")
    eq(tokenize.class(0xE9), "word")      -- é
    eq(tokenize.class((" "):byte()), "space")
    eq(tokenize.class(("\t"):byte()), "space")
    eq(tokenize.class(0xA0), "space")     -- no-break space
    eq(tokenize.class(0x3000), "space")   -- ideographic space
    eq(tokenize.class(("("):byte()), "other")
    eq(tokenize.class(0x2014), "other")   -- em dash
    eq(tokenize.class(0x65E5), "single")  -- 日
    eq(tokenize.class(nil), "other")
  end)
end)

describe("tokenize.chars", function()
  it("makes one token per character", function()
    local tokens = tokenize.chars("aé\u{0301}b")
    eq(texts(tokens), { "a", "é\u{0301}", "b" })
    eq(tokens[2], { text = "é\u{0301}", from = 2, to = 5, nchars = 1 })
  end)
end)

describe("tokenize.words", function()
  it("groups words and whitespace, isolates the rest", function()
    eq(texts(tokenize.words("foo_bar  baz,qux")), { "foo_bar", "  ", "baz", ",", "qux" })
    eq(texts(tokenize.words("f(x)==1")), { "f", "(", "x", ")", "=", "=", "1" })
  end)

  it("handles non-ASCII words", function()
    local tokens = tokenize.words("café au lait")
    eq(texts(tokens), { "café", " ", "au", " ", "lait" })
    eq(tokens[1].nchars, 4)
  end)

  it("makes CJK characters single tokens", function()
    eq(texts(tokenize.words("日本語x")), { "日", "本", "語", "x" })
  end)

  it("handles the empty string", function()
    eq(tokenize.words(""), {})
  end)

  it("covers random strings", function()
    local r = t.rng(3)
    for _ = 1, 300 do
      local s = gen.small_string(r, r.int(0, 30), { "a", "b", " ", "\t", "(", "é", "日", "_", "1", "\xFF" })
      check_cover(s, tokenize.words(s))
      check_cover(s, tokenize.chars(s))
    end
  end)
end)
