local hd  = require("hyperdiff")
local t   = require("helpers.t")
local gen = require("helpers.gen")

local function kinds(blocks)
  local out = {}
  for i, b in ipairs(blocks) do out[i] = b.kind end
  return out
end

local function check(a, b, opts)
  local blocks = hd.diff2(a, b, opts)
  local good, msg = gen.check_blocks(blocks, { a = a, b = b })
  ok(good, msg)
  for i, blk in ipairs(blocks) do
    if i > 1 then neq(blk.kind, blocks[i - 1].kind, "kinds alternate") end
    local ta, tb = gen.range(a, blk.ranges.a), gen.range(b, blk.ranges.b)
    local ignoring = opts and (opts.ignore_whitespace or opts.ignore_whitespace_change
      or opts.ignore_whitespace_change_at_eol or opts.ignore_blank_lines)
    if blk.kind == "equal" and not ignoring then
      ok(gen.same(ta, tb), "equal block with equal texts")
    elseif blk.kind == "changed" then
      ok(not gen.same(ta, tb), "changed block with different texts")
    end
  end
  return blocks
end

describe("diff2", function()
  it("handles empty inputs", function()
    eq(check({}, {}), {})
    eq(kinds(check({}, { "a" })), { "changed" })
    eq(kinds(check({ "a" }, {})), { "changed" })
  end)

  it("gives one equal block for equal inputs", function()
    local blocks = check({ "a", "b" }, { "a", "b" })
    eq(#blocks, 1)
    eq(blocks[1].kind, "equal")
    eq(blocks[1].ranges, { a = { 1, 2 }, b = { 1, 2 } })
    eq(blocks[1].rows, { { a = 1, b = 1 }, { a = 2, b = 2 } })
  end)

  it("splits equal and changed parts", function()
    local blocks = check({ "a", "b", "c" }, { "a", "x", "c", "d" })
    eq(kinds(blocks), { "equal", "changed", "equal", "changed" })
    eq(blocks[2].ranges, { a = { 2, 1 }, b = { 2, 1 } })
    eq(blocks[4].ranges, { a = { 4, 0 }, b = { 4, 1 } })
    eq(blocks[4].rows, { { b = 4 } })
  end)

  it("aligns similar lines with linematch", function()
    local blocks = check({ "x", "foo", "bar" }, { "foo2", "bar2" })
    eq(#blocks, 1)
    eq(blocks[1].rows, { { a = 1 }, { a = 2, b = 1 }, { a = 3, b = 2 } })
  end)

  it("flags whitespace-only changes", function()
    local blocks = check({ "a", "b c" }, { "a", "b  c" })
    eq(blocks[2].ws_only, true)
    blocks = check({ "a", "b" }, { "a", "c" })
    eq(blocks[2].ws_only, false)
  end)

  it("respects the whitespace options", function()
    local blocks = check({ "a b" }, { "a  b" }, { ignore_whitespace_change = true })
    eq(kinds(blocks), { "equal" })
  end)

  it("aligns equal blocks of different sizes under the blank line option", function()
    local blocks = check({ "a", "", "b" }, { "a", "b" }, { ignore_blank_lines = true })
    eq(kinds(blocks), { "equal" })
  end)

  it("covers both inputs on random inputs", function()
    local r = t.rng(12)
    for _ = 1, 500 do
      local a = gen.lines(r, r.int(0, 30))
      local b = gen.mutate(r, a, r.pick({ 0.1, 0.3, 0.8 }))
      check(a, b)
      check(a, b, { algorithm = r.pick({ "myers", "patience", "minimal" }) })
    end
  end)

  it("covers both inputs on unrelated inputs", function()
    local r = t.rng(13)
    for _ = 1, 200 do
      check(gen.lines(r, r.int(0, 25)), gen.lines(r, r.int(0, 25)))
    end
  end)
end)
