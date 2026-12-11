local utf8 = require("hyperdiff.utf8")
local t    = require("helpers.t")
local gen  = require("helpers.gen")

local function spans(s)
  local out = {}
  for i, c in ipairs(utf8.chars(s)) do out[i] = s:sub(c.from, c.to) end
  return out
end

describe("utf8.decode", function()
  it("decodes 1 to 4 byte sequences", function()
    eq({ utf8.decode("A", 1) }, { 0x41, 1 })
    eq({ utf8.decode("é", 1) }, { 0xE9, 2 })
    eq({ utf8.decode("€", 1) }, { 0x20AC, 3 })
    eq({ utf8.decode("𝄞", 1) }, { 0x1D11E, 4 })
    eq({ utf8.decode("x€", 2) }, { 0x20AC, 3 })
  end)

  it("decodes the limits of each length", function()
    eq({ utf8.decode("\x7F", 1) }, { 0x7F, 1 })
    eq({ utf8.decode("\xC2\x80", 1) }, { 0x80, 2 })
    eq({ utf8.decode("\xDF\xBF", 1) }, { 0x7FF, 2 })
    eq({ utf8.decode("\xE0\xA0\x80", 1) }, { 0x800, 3 })
    eq({ utf8.decode("\xEF\xBF\xBF", 1) }, { 0xFFFF, 3 })
    eq({ utf8.decode("\xF0\x90\x80\x80", 1) }, { 0x10000, 4 })
    eq({ utf8.decode("\xF4\x8F\xBF\xBF", 1) }, { 0x10FFFF, 4 })
  end)

  it("rejects invalid sequences one byte at a time", function()
    eq({ utf8.decode("\x80", 1) }, { nil, 1 }, "lone continuation byte")
    eq({ utf8.decode("\xC0\x80", 1) }, { nil, 1 }, "invalid lead C0")
    eq({ utf8.decode("\xC1\xBF", 1) }, { nil, 1 }, "invalid lead C1")
    eq({ utf8.decode("\xE0\x80\x80", 1) }, { nil, 1 }, "overlong 3 bytes")
    eq({ utf8.decode("\xF0\x80\x80\x80", 1) }, { nil, 1 }, "overlong 4 bytes")
    eq({ utf8.decode("\xED\xA0\x80", 1) }, { nil, 1 }, "surrogate")
    eq({ utf8.decode("\xF4\x90\x80\x80", 1) }, { nil, 1 }, "beyond U+10FFFF")
    eq({ utf8.decode("\xF5\x80\x80\x80", 1) }, { nil, 1 }, "invalid lead F5")
    eq({ utf8.decode("\xFF", 1) }, { nil, 1 }, "invalid lead FF")
    eq({ utf8.decode("\xE2\x82", 1) }, { nil, 1 }, "truncated")
    eq({ utf8.decode("\xE2\x41\x41", 1) }, { nil, 1 }, "bad continuation")
  end)

  it("returns nil and 0 past the end", function()
    eq({ utf8.decode("a", 2) }, { nil, 0 })
  end)
end)

describe("utf8.chars", function()
  it("splits ASCII into bytes", function()
    eq(spans("abc"), { "a", "b", "c" })
    eq(utf8.chars("ab")[2], { from = 2, to = 2, cp = 0x62 })
  end)

  it("handles the empty string", function()
    eq(utf8.chars(""), {})
  end)

  it("splits multi-byte characters", function()
    eq(spans("aé€𝄞b"), { "a", "é", "€", "𝄞", "b" })
  end)

  it("keeps combining marks with their base", function()
    eq(spans("e\u{0301}a"), { "e\u{0301}", "a" })
    eq(spans("a\u{0323}\u{0302}b"), { "a\u{0323}\u{0302}", "b" })
  end)

  it("keeps a combining mark at the start as a character", function()
    eq(spans("\u{0301}a"), { "\u{0301}", "a" })
  end)

  it("does not attach a combining mark to an invalid byte", function()
    eq(spans("\xFF\u{0301}"), { "\xFF", "\u{0301}" })
  end)

  it("keeps variation selectors and emoji modifiers", function()
    eq(spans("❤\u{FE0F}x"), { "❤\u{FE0F}", "x" })
    eq(spans("👍\u{1F3FD}!"), { "👍\u{1F3FD}", "!" })
  end)

  it("keeps zero-width joiner sequences together", function()
    local family = "👨\u{200D}👩\u{200D}👧"
    eq(spans(family .. "a"), { family, "a" })
  end)

  it("pairs regional indicators into flags", function()
    local fr, de = "🇫🇷", "🇩🇪"
    eq(spans(fr .. de), { fr, de })
    eq(spans(fr .. "🇩"), { fr, "🇩" })
    eq(spans("🇫" .. "x"), { "🇫", "x" })
  end)

  it("makes each invalid byte a character", function()
    eq(spans("a\x80\xFFb"), { "a", "\x80", "\xFF", "b" })
    eq(spans("\xE2\x82"), { "\xE2", "\x82" })
    eq(utf8.chars("\x80")[1].cp, nil)
  end)

  it("covers random byte strings with contiguous ranges", function()
    local r = t.rng(1)
    for _ = 1, 300 do
      local bytes = {}
      for i = 1, r.int(0, 40) do bytes[i] = string.char(r.int(0, 255)) end
      local s = table.concat(bytes)
      local pos = 1
      for _, c in ipairs(utf8.chars(s)) do
        eq(c.from, pos, "contiguous")
        ok(c.to >= c.from, "non-empty character")
        pos = c.to + 1
      end
      eq(pos, #s + 1, "covers the string")
    end
  end)

  it("agrees with vim.str_utf_pos on valid strings without attached code points", function()
    local r = t.rng(2)
    for _ = 1, 300 do
      local s, cps = gen.utf8_string(r, r.int(0, 30))
      local chars = utf8.chars(s)
      eq(#chars, #cps, "number of characters")
      local starts = {}
      for i, c in ipairs(chars) do
        starts[i] = c.from
        eq(c.cp, cps[i], "code point " .. i)
      end
      eq(starts, vim.str_utf_pos(s))
    end
  end)
end)

describe("utf8.is_boundary", function()
  it("is true at character starts and at the end", function()
    local s = "aé€"
    eq(utf8.is_boundary(s, 1), true)
    eq(utf8.is_boundary(s, 2), true)
    eq(utf8.is_boundary(s, 3), false)
    eq(utf8.is_boundary(s, 4), true)
    eq(utf8.is_boundary(s, 5), false)
    eq(utf8.is_boundary(s, 7), true)
  end)

  it("is false inside an attached sequence", function()
    eq(utf8.is_boundary("e\u{0301}x", 2), false)
    eq(utf8.is_boundary("e\u{0301}x", 4), true)
  end)
end)
