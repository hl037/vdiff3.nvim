local lines = require("hyperdiff.lines")
local t     = require("helpers.t")

describe("lines.from_text", function()
  it("splits lines and records the final newline", function()
    eq(lines.from_text("a\nb\n"), { lines = { "a", "b" }, eol = true, crlf = false, binary = false })
    eq(lines.from_text("a\nb"), { lines = { "a", "b" }, eol = false, crlf = false, binary = false })
  end)

  it("handles empty texts and empty lines", function()
    eq(lines.from_text("").lines, {})
    eq(lines.from_text("").eol, false)
    eq(lines.from_text("\n").lines, { "" })
    eq(lines.from_text("\n\n").lines, { "", "" })
    eq(lines.from_text("a\n\nb").lines, { "a", "", "b" })
  end)

  it("removes carriage returns and records CRLF", function()
    local input = lines.from_text("a\r\nb\r\n")
    eq(input.lines, { "a", "b" })
    eq(input.crlf, true)
    local mixed = lines.from_text("a\r\nb\nc\n")
    eq(mixed.lines, { "a", "b", "c" })
    eq(mixed.crlf, false)
  end)

  it("detects binary texts", function()
    eq(lines.from_text("a\0b\n").binary, true)
  end)
end)

describe("lines.to_text", function()
  it("gives back the text", function()
    for _, text in ipairs({ "", "\n", "a", "a\n", "a\nb", "a\nb\n", "\n\n", "a\r\nb\r\n", "x\r\n" }) do
      eq(lines.to_text(lines.from_text(text)), text, ("round trip of %q"):format(text))
    end
  end)
end)

describe("lines.from_lines", function()
  it("detects NUL bytes of buffer lines", function()
    eq(lines.from_lines({ "a", "b\nc" }).binary, true)
    eq(lines.from_lines({ "a" }).binary, false)
    eq(lines.from_lines({ "a" }, false).eol, false)
  end)
end)

describe("lines.diff", function()
  it("gives 1-based hunks with empty ranges starting at the next line", function()
    eq(lines.diff({ "a" }, { "a", "b" }), { { 2, 0, 2, 1 } })
    eq(lines.diff({ "a" }, { "b", "a" }), { { 1, 0, 1, 1 } })
    eq(lines.diff({ "a", "b" }, { "a" }), { { 2, 1, 2, 0 } })
    eq(lines.diff({}, { "a" }), { { 1, 0, 1, 1 } })
    eq(lines.diff({ "a" }, {}), { { 1, 1, 1, 0 } })
    eq(lines.diff({}, {}), {})
  end)

  it("compares a missing final newline like any other line", function()
    eq(lines.diff({ "a" }, { "a" }), {})
  end)

  it("handles lines with NUL bytes", function()
    eq(lines.diff({ "a\nb", "c" }, { "a\nb", "d" }), { { 2, 1, 2, 1 } })
  end)

  it("applies the whitespace options", function()
    eq(lines.diff({ "a b" }, { "a  b" }), { { 1, 1, 1, 1 } })
    eq(lines.diff({ "a b" }, { "a  b" }, { ignore_whitespace_change = true }), {})
    eq(lines.diff({ "ab" }, { "a b" }, { ignore_whitespace = true }), {})
  end)

  it("splits hunks with linematch on request", function()
    eq(lines.diff({ "x", "foo", "bar" }, { "foo2", "bar2" }, { use_linematch = true }),
      { { 1, 1, 1, 0 }, { 2, 2, 1, 2 } })
  end)

  it("gives hunks covering consistent ranges", function()
    local r = t.rng(11)
    local gen = require("helpers.gen")
    for _ = 1, 300 do
      local a = gen.lines(r, r.int(0, 20))
      local b = gen.mutate(r, a, 0.4)
      local hunks = lines.diff(a, b)
      local pa, pb = 1, 1
      for _, h in ipairs(hunks) do
        ok(h[1] - pa == h[3] - pb, "same number of equal lines before a hunk")
        for k = 0, h[1] - pa - 1 do eq(a[pa + k], b[pb + k]) end
        pa, pb = h[1] + h[2], h[3] + h[4]
      end
      eq(#a + 1 - pa, #b + 1 - pb, "same number of equal lines at the end")
    end
  end)
end)

describe("lines.same", function()
  it("compares ranges", function()
    eq(lines.same({ "a", "b" }, 1, 2, { "x", "a", "b" }, 2, 2), true)
    eq(lines.same({ "a" }, 1, 1, { "b" }, 1, 1), false)
    eq(lines.same({ "a" }, 1, 1, { "a", "a" }, 1, 2), false)
    eq(lines.same({}, 1, 0, {}, 1, 0), true)
  end)

  it("applies the whitespace options", function()
    eq(lines.same({ "a  b " }, 1, 1, { "a b" }, 1, 1, { ignore_whitespace_change = true }), true)
    eq(lines.same({ " a" }, 1, 1, { "a" }, 1, 1, { ignore_whitespace_change = true }), false)
    eq(lines.same({ " a" }, 1, 1, { "a" }, 1, 1, { ignore_whitespace = true }), true)
    eq(lines.same({ "a " }, 1, 1, { "a" }, 1, 1, { ignore_whitespace_change_at_eol = true }), true)
    eq(lines.same({ "a", "" }, 1, 2, { "a" }, 1, 1, { ignore_blank_lines = true }), true)
  end)
end)

describe("lines.ws_only", function()
  it("is true for whitespace-only differences", function()
    eq(lines.ws_only({ "a b" }, 1, 1, { "ab" }, 1, 1), true)
    eq(lines.ws_only({ "a", "" }, 1, 2, { "a" }, 1, 1), true)
    eq(lines.ws_only({ "a" }, 1, 1, { "b" }, 1, 1), false)
  end)
end)
