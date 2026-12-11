local hd  = require("hyperdiff")
local t   = require("helpers.t")
local gen = require("helpers.gen")

local function kinds(blocks)
  local out = {}
  for i, b in ipairs(blocks) do out[i] = b.kind end
  return out
end

local function check(o, a, b, opts)
  local blocks = hd.diff3(o, a, b, opts)
  local good, msg = gen.check_blocks(blocks, { o = o, a = a, b = b })
  ok(good, msg)
  for i, blk in ipairs(blocks) do
    local r = blk.ranges
    local to, ta, tb = gen.range(o, r.o), gen.range(a, r.a), gen.range(b, r.b)
    local where = ("block %d (%s)"):format(i, blk.kind)
    if blk.kind == "equal" then
      ok(gen.same(to, ta) and gen.same(to, tb), where .. ": equal texts")
    elseif blk.kind == "a" then
      ok(gen.same(to, tb) and not gen.same(to, ta), where .. ": only a changed")
    elseif blk.kind == "b" then
      ok(gen.same(to, ta) and not gen.same(to, tb), where .. ": only b changed")
    elseif blk.kind == "both" then
      ok(gen.same(ta, tb) and not gen.same(to, ta), where .. ": same change")
    elseif blk.kind == "conflict" then
      -- After the reduction of a conflict, one side may match o.
      ok(not gen.same(ta, tb), where .. ": different sides")
      if opts and opts.reduce_conflicts == false then
        ok(not gen.same(to, ta) and not gen.same(to, tb), where .. ": both sides changed")
      end
    else
      t.fail("unknown kind " .. tostring(blk.kind))
    end
    ok(r.o[2] + r.a[2] + r.b[2] > 0, where .. ": not empty")
    if i > 1 and blk.kind == "equal" then
      neq(blocks[i - 1].kind, "equal", "no two consecutive equal blocks")
    end
  end
  return blocks
end

describe("diff3", function()
  it("handles empty inputs", function()
    eq(check({}, {}, {}), {})
    eq(kinds(check({}, { "a" }, {})), { "a" })
    eq(kinds(check({}, {}, { "b" })), { "b" })
    eq(kinds(check({}, { "x" }, { "x" })), { "both" })
    eq(kinds(check({}, { "x" }, { "y" })), { "conflict" })
    eq(kinds(check({ "o" }, {}, {})), { "both" })
  end)

  it("gives one equal block for equal inputs", function()
    local blocks = check({ "a", "b" }, { "a", "b" }, { "a", "b" })
    eq(kinds(blocks), { "equal" })
    eq(blocks[1].rows, { { o = 1, a = 1, b = 1 }, { o = 2, a = 2, b = 2 } })
  end)

  it("resolves changes on one side", function()
    local o = { "a", "b", "c" }
    local blocks = check(o, { "a", "B", "c" }, o)
    eq(kinds(blocks), { "equal", "a", "equal" })
    eq(blocks[2].ranges, { o = { 2, 1 }, a = { 2, 1 }, b = { 2, 1 } })
    blocks = check(o, o, { "a", "b", "c", "d" })
    eq(kinds(blocks), { "equal", "b" })
    eq(blocks[2].ranges, { o = { 4, 0 }, a = { 4, 0 }, b = { 4, 1 } })
  end)

  it("keeps changes of neighboring lines in separate blocks", function()
    local o = { "a", "b", "c", "d" }
    local a = { "A", "b", "c", "d" }
    local b = { "a", "B", "c", "d" }
    local blocks = check(o, a, b)
    eq(kinds(blocks), { "a", "b", "equal" })
    local merged, conflicts = hd.auto_merge(blocks, o, a, b)
    eq(merged, { "A", "B", "c", "d" })
    eq(conflicts, 0)
  end)

  it("makes neighboring changes a conflict with adjacent = conflict", function()
    local o = { "a", "b", "c", "d" }
    local blocks = check(o, { "A", "b", "c", "d" }, { "a", "B", "c", "d" }, { adjacent = "conflict" })
    eq(kinds(blocks), { "conflict", "equal" })
  end)

  it("keeps an insertion next to a change separate", function()
    local o = { "a", "b" }
    local blocks = check(o, { "X", "a", "b" }, { "A", "b" })
    eq(kinds(blocks), { "a", "b", "equal" })
    eq(hd.auto_merge(blocks, o, { "X", "a", "b" }, { "A", "b" }), { "X", "A", "b" })
  end)

  it("makes different insertions at the same place a conflict", function()
    local o = { "a", "b" }
    local blocks = check(o, { "a", "X", "b" }, { "a", "Y", "b" })
    eq(kinds(blocks), { "equal", "conflict", "equal" })
    eq(blocks[2].ranges, { o = { 2, 0 }, a = { 2, 1 }, b = { 2, 1 } })
  end)

  it("resolves the same change on both sides", function()
    local o = { "a", "b" }
    local blocks = check(o, { "a", "B" }, { "a", "B" })
    eq(kinds(blocks), { "equal", "both" })
  end)

  it("makes a deletion against a change a conflict", function()
    local blocks = check({ "a", "b", "c" }, { "a", "c" }, { "a", "B", "c" })
    eq(kinds(blocks), { "equal", "conflict", "equal" })
  end)

  it("groups a change overlapping several changes of the other side", function()
    local o = { "1", "2", "3", "4", "5" }
    local a = { "1", "X", "X", "X", "5" }
    local b = { "1", "Y", "3", "Z", "5" }
    local blocks = check(o, a, b)
    eq(kinds(blocks), { "equal", "conflict", "equal" })
    eq(blocks[2].ranges, { o = { 2, 3 }, a = { 2, 3 }, b = { 2, 3 } })
  end)

  it("takes the lines common to both sides out of a conflict", function()
    local o = { "a", "o", "z" }
    local a = { "a", "same", "A", "end", "z" }
    local b = { "a", "same", "B", "end", "z" }
    local blocks = check(o, a, b)
    eq(kinds(blocks), { "equal", "both", "conflict", "both", "equal" })
    eq(blocks[3].ranges, { o = { 2, 1 }, a = { 3, 1 }, b = { 3, 1 } })
    blocks = check(o, a, b, { reduce_conflicts = false })
    eq(kinds(blocks), { "equal", "conflict", "equal" })
  end)

  it("keeps the rest of a reduced conflict as a conflict", function()
    -- a inserts "foo()" after X, b replaces X with "foo()": once the common
    -- "foo()" leaves the conflict, X against nothing stays a conflict.
    local o = { "1", "X", "2" }
    local a = { "1", "X", "foo()", "2" }
    local b = { "1", "foo()", "2" }
    local blocks = check(o, a, b, { adjacent = "conflict" })
    eq(kinds(blocks), { "equal", "conflict", "both", "equal" })
    eq(blocks[2].ranges, { o = { 2, 1 }, a = { 2, 1 }, b = { 2, 0 } })
  end)

  it("flags whitespace-only conflicts", function()
    local blocks = check({ "x" }, { "a b" }, { "a  b" })
    eq(kinds(blocks), { "conflict" })
    eq(blocks[1].ws_only, true)
    blocks = check({ "x" }, { "a" }, { "b" })
    eq(blocks[1].ws_only, false)
  end)

  it("aligns the rows of a conflict on the base", function()
    local o = { "1", "foo", "2" }
    local a = { "1", "foo!", "new", "2" }
    local b = { "1", "foo?", "2" }
    local blocks = check(o, a, b)
    eq(kinds(blocks), { "equal", "conflict", "equal" })
    eq(blocks[2].rows, { { o = 2, a = 2, b = 2 }, { a = 3 } })
  end)

  it("aligns insertions of both sides at the same place", function()
    local o = { "a", "b" }
    local a = { "a", "x1", "y1", "b" }
    local b = { "a", "y2", "b" }
    local blocks = check(o, a, b)
    eq(blocks[2].rows, { { a = 2 }, { a = 3, b = 2 } })
  end)

  it("covers the inputs on random triples", function()
    local r = t.rng(14)
    for _ = 1, 400 do
      local o = gen.lines(r, r.int(0, 30))
      local a = gen.mutate(r, o, r.pick({ 0.1, 0.3, 0.7 }))
      local b = r.chance(0.2) and gen.mutate(r, a, 0.1) or gen.mutate(r, o, r.pick({ 0.1, 0.3, 0.7 }))
      check(o, a, b)
      check(o, a, b, { adjacent = "conflict" })
      check(o, a, b, { reduce_conflicts = false, algorithm = "myers" })
    end
  end)

  it("covers the inputs on unrelated triples", function()
    local r = t.rng(15)
    for _ = 1, 200 do
      check(gen.lines(r, r.int(0, 15)), gen.lines(r, r.int(0, 15)), gen.lines(r, r.int(0, 15)))
    end
  end)
end)

-- ── comparison with git merge-file ───────────────────────────────────────────

local tmp = vim.fn.tempname()
vim.fn.mkdir(tmp, "p")

local function write(name, lines)
  local path = tmp .. "/" .. name
  local f = assert(io.open(path, "wb"))
  if #lines > 0 then f:write(table.concat(lines, "\n") .. "\n") end
  f:close()
  return path
end

-- Lines merged by git and whether git found a conflict.
local function git_merge(o, a, b, algorithm)
  local res = vim.system({
    "git", "merge-file", "-p", "--diff-algorithm=" .. algorithm,
    write("a", a), write("o", o), write("b", b),
  }, { text = true }):wait()
  local out = res.stdout or ""
  local merged = vim.split(out, "\n", { plain = true })
  if merged[#merged] == "" then merged[#merged] = nil end
  return merged, res.code ~= 0
end

describe("diff3 against git merge-file", function()
  local has_git = vim.fn.executable("git") == 1

  local function compare(seed, count, algorithm)
    if not has_git then return end
    local r = t.rng(seed)
    local clean, conflicting = 0, 0
    for i = 1, count do
      local o = gen.lines(r, r.int(0, 25))
      local a = gen.mutate(r, o, r.pick({ 0.1, 0.25, 0.5 }))
      local b = gen.mutate(r, o, r.pick({ 0.1, 0.25, 0.5 }))
      local merged, git_conflict = git_merge(o, a, b, algorithm)
      local where = ("triple %d (%s)"):format(i, algorithm)

      -- git merge-file does not use the indent heuristic.
      local strict = hd.diff3(o, a, b, { algorithm = algorithm, adjacent = "conflict", indent_heuristic = false })
      local _, strict_conflicts = hd.auto_merge(strict, o, a, b)
      eq(strict_conflicts > 0, git_conflict, where .. ": conflict with adjacent = conflict")

      local blocks = hd.diff3(o, a, b, { algorithm = algorithm, indent_heuristic = false })
      local ours, conflicts = hd.auto_merge(blocks, o, a, b)
      if not git_conflict then
        clean = clean + 1
        eq(conflicts, 0, where .. ": no conflict when git has none")
        eq(ours, merged, where .. ": same merge as git")
      else
        conflicting = conflicting + 1
      end
      ok(conflicts == 0 or strict_conflicts > 0, where .. ": no conflict without strict conflict")
    end
    ok(clean > count / 10 and conflicting > count / 10,
      ("both clean (%d) and conflicting (%d) triples are tested"):format(clean, conflicting))
  end

  it("agrees with git (myers)", function() compare(16, 300, "myers") end)
  it("agrees with git (histogram)", function() compare(17, 300, "histogram") end)
  it("agrees with git (patience)", function() compare(18, 150, "patience") end)
  it("agrees with git (minimal)", function() compare(19, 150, "minimal") end)
end)
