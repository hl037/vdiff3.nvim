local model_m = require("vdiff3.model")
local merge_m = require("vdiff3.merge")
local hd      = require("hyperdiff")

local function build(base, loc, rem)
  local inputs = {
    ["local"] = hd.from_lines(loc),
    remote    = hd.from_lines(rem),
  }
  if base then inputs.base = hd.from_lines(base) end
  return model_m.build(inputs, {})
end

local function kinds(model)
  local out = {}
  for i, b in ipairs(model.blocks) do out[i] = b.kind end
  return out
end

describe("model", function()
  it("names the blocks after the roles", function()
    local m = build({ "a", "b" }, { "A", "b" }, { "a", "b", "c" })
    eq(kinds(m), { "local", "equal", "remote" })
    eq(m.blocks[1].ranges, { base = { 1, 1 }, ["local"] = { 1, 1 }, remote = { 1, 1 } })
    eq(m.blocks[1].rows, { { base = 1, ["local"] = 1, remote = 1 } })
  end)

  it("numbers the display rows", function()
    local m = build(nil, { "a", "x", "b" }, { "a", "b" })
    eq(#m.rows, 3)
    eq(m.blocks[2].first, 2)
    eq(model_m.block_at_row(m, 2), 2)
    eq(m.blocks[2].rows, { { ["local"] = 2 } })
  end)

  it("marks binary inputs", function()
    local m = model_m.build({ ["local"] = hd.from_text("a\0b"), remote = hd.from_text("c\n") }, {})
    eq(m.binary, true)
    eq(m.blocks, {})
  end)

  it("gives the changed parts of the lines with their origin", function()
    local m = build({ "abc" }, { "abX" }, { "Ybc" })
    local spans = model_m.spans(m, m.blocks[1], {})
    eq(spans[1]["local"], { { 2, 3, "local" } })
    eq(spans[1].remote, { { 0, 1, "remote" } })
    eq(spans[1].base, { { 0, 1, "remote" }, { 2, 3, "local" } })
  end)

  it("marks the changes common to both sides", function()
    local m = build({ "one two three" }, { "one TWO three X" }, { "one TWO three Y" })
    local spans = model_m.spans(m, m.blocks[1], {})
    eq(spans[1]["local"], { { 4, 7, "both" }, { 13, 14, "both" }, { 14, 15, "local" } })
    eq(spans[1].remote, { { 4, 7, "both" }, { 13, 14, "both" }, { 14, 15, "remote" } })
    eq(spans[1].base, { { 4, 7, "conflict" } })
  end)

  it("gives the origin of the parts of a block changed the same way", function()
    local m = build({ "abc" }, { "aXc" }, { "aXc" })
    local spans = model_m.spans(m, m.blocks[1], {})
    eq(spans[1]["local"], { { 1, 2, "both" } })
    eq(spans[1].remote, { { 1, 2, "both" } })
    eq(spans[1].base, { { 1, 2, "both" } })
  end)

  it("leaves the unchanged side of a one-sided block without parts", function()
    local m = build({ "a", "b" }, { "a", "bX" }, { "a", "b" })
    local blk = m.blocks[2]
    local spans = model_m.spans(m, blk, {})
    eq(spans[1]["local"], { { 1, 2, "local" } })
    eq(spans[1].remote, nil)
    eq(spans[1].base, {})
  end)

  it("marks whole added lines and changed empty lines", function()
    local m = build({ "a" }, { "a", "new", "" }, { "a" })
    local spans = model_m.spans(m, m.blocks[2], {})
    eq(spans[1]["local"], { { 0, 3, "local" } })
    eq(spans[2]["local"], { { 0, 0, "local" } })
  end)

  it("gives the changed parts of two-way sessions", function()
    local m = model_m.build({ ["local"] = hd.from_text("abc\n"), remote = hd.from_text("aXc\n") }, {})
    local spans = model_m.spans(m, m.blocks[1], {})
    eq(spans[1]["local"], { { 1, 2, "local" } })
    eq(spans[1].remote, { { 1, 2, "remote" } })
  end)

  it("lists the roles changed in a block", function()
    local m = build({ "a" }, { "b" }, { "a" })
    eq(model_m.changed_roles(m, m.blocks[1]), { base = true, ["local"] = true })
  end)
end)

describe("merge state", function()
  it("resolves the one-sided blocks automatically", function()
    local m = build({ "a", "b", "c" }, { "A", "b", "c" }, { "a", "b", "C" })
    local s = merge_m.new(m)
    eq(s.state[1].choice, { "local" })
    eq(s.state[3].choice, { "remote" })
    eq(s:unresolved_count(), 0)
  end)

  it("leaves conflicts unresolved", function()
    local m = build({ "a" }, { "b" }, { "c" })
    local s = merge_m.new(m)
    eq(s:is_unresolved(1), true)
    eq(s:unresolved_count(), 1)
  end)

  it("makes every difference of two inputs a conflict", function()
    local m = build(nil, { "a", "b" }, { "a", "c" })
    local s = merge_m.new(m)
    eq(s:unresolved_count(), 1)
  end)

  it("toggles sources in the order of the toggles", function()
    local m = build({ "a" }, { "b" }, { "c" })
    local s = merge_m.new(m)
    s:toggle(1, "remote")
    s:toggle(1, "local")
    eq(s:choice_lines(1), { "c", "b" })
    eq(select(2, s:choice_lines(1)), { "remote", "local" })
    s:toggle(1, "remote")
    eq(s.state[1].choice, { "local" })
    s:toggle(1, "local")
    eq(s:is_unresolved(1), true, "no source left: conflict again")
  end)

  it("does not toggle an equal block", function()
    local m = build({ "a" }, { "a" }, { "a" })
    local s = merge_m.new(m)
    eq(s:toggle(1, "remote"), false)
  end)

  it("lists the blocks of a scope", function()
    local m = build({ "a", "x", "b", "y" }, { "A", "x", "b1", "y" }, { "a", "x", "b2", "y" })
    eq(kinds(m), { "local", "equal", "conflict", "equal" })
    local s = merge_m.new(m)
    eq(s:blocks_for("all"), { 1, 3 })
    eq(s:blocks_for("unresolved"), { 3 })
    eq(s:blocks_for("unresolved_ws"), {})
    local w = merge_m.new(build({ "x" }, { "a b" }, { "a  b" }))
    eq(w:blocks_for("unresolved_ws"), { 1 })
  end)

  it("restores the automatic choices of unedited blocks", function()
    local m = build({ "a", "x", "b" }, { "A", "x", "b" }, { "a", "x", "B" })
    local s = merge_m.new(m)
    s:set(1, { "remote" })
    s.state[3].manual = true
    eq(s:auto_blocks(), { { 1, { "local" } } })
  end)

  it("saves and restores its state", function()
    local s = merge_m.new(build({ "a" }, { "b" }, { "c" }))
    local snap = s:snapshot()
    s:toggle(1, "local")
    s:restore(snap)
    eq(s:is_unresolved(1), true)
  end)
end)
