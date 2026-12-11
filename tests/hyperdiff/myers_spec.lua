local myers = require("hyperdiff.myers")
local t     = require("helpers.t")
local gen   = require("helpers.gen")

local function chars(s)
  local out = {}
  for i = 1, #s do out[i] = s:sub(i, i) end
  return out
end

local function diff(a, b, opts)
  local x, y = chars(a), chars(b)
  local s = myers.diff(x, y, opts)
  local good, msg = gen.check_script(s, x, y)
  ok(good, msg)
  return s
end

describe("myers.diff", function()
  it("handles empty inputs", function()
    eq(diff("", ""), {})
    eq(diff("abc", ""), { { "-", 3 } })
    eq(diff("", "abc"), { { "+", 3 } })
  end)

  it("reports equal inputs as one equality", function()
    eq(diff("abc", "abc"), { { "=", 3 } })
  end)

  it("finds a single change", function()
    eq(diff("abc", "abd"), { { "=", 2 }, { "-", 1 }, { "+", 1 } })
    eq(diff("abc", "xbc"), { { "-", 1 }, { "+", 1 }, { "=", 2 } })
    eq(diff("abc", "abxc"), { { "=", 2 }, { "+", 1 }, { "=", 1 } })
    eq(diff("abxc", "abc"), { { "=", 2 }, { "-", 1 }, { "=", 1 } })
  end)

  it("finds the edit distance of the Myers paper example", function()
    local s = diff("abcabba", "cbabac")
    eq(gen.common(s), 4)
  end)

  it("is minimal on random small inputs (brute-force LCS)", function()
    local r = t.rng(4)
    for _ = 1, 2000 do
      local a = gen.small_string(r, r.int(0, 9), { "x", "y", "z" })
      local b = gen.small_string(r, r.int(0, 9), { "x", "y", "z" })
      local s = diff(a, b)
      eq(gen.common(s), gen.lcs(chars(a), chars(b)), a .. " / " .. b)
    end
  end)

  it("is minimal on random medium inputs", function()
    local r = t.rng(5)
    for _ = 1, 200 do
      local a = gen.small_string(r, r.int(0, 60), { "a", "b", "c", "d" })
      local b = gen.small_string(r, r.int(0, 60), { "a", "b", "c", "d" })
      local s = diff(a, b)
      eq(gen.common(s), gen.lcs(chars(a), chars(b)), a .. " / " .. b)
    end
  end)

  it("compares elements with == (tables by identity)", function()
    local x, y = {}, {}
    local s = myers.diff({ x, y }, { x, {} })
    eq(s, { { "=", 1 }, { "-", 1 }, { "+", 1 } })
  end)

  it("stays valid when the cost limit is reached", function()
    local r = t.rng(6)
    for _ = 1, 200 do
      local a = gen.small_string(r, r.int(0, 40), { "a", "b", "c" })
      local b = gen.small_string(r, r.int(0, 40), { "a", "b", "c" })
      diff(a, b, { max_cost = r.int(0, 3) })
    end
  end)

  it("reports the whole middle as changed with no budget", function()
    eq(diff("xaby", "xbay", { max_cost = 0 }), { { "=", 1 }, { "-", 2 }, { "+", 2 }, { "=", 1 } })
  end)

  it("handles large inputs with few changes quickly", function()
    local r = t.rng(7)
    local a, b = {}, {}
    for i = 1, 20000 do
      a[i] = tostring(r.int(1, 50))
      b[i] = a[i]
    end
    for _ = 1, 20 do b[r.int(1, #b)] = "changed" end
    local start = vim.uv.hrtime()
    local s = myers.diff(a, b)
    local ms = (vim.uv.hrtime() - start) / 1e6
    local good, msg = gen.check_script(s, a, b)
    ok(good, msg)
    ok(gen.common(s) >= 20000 - 20, "at most 20 changes")
    ok(ms < 2000, ("took %d ms"):format(ms))
  end)
end)

describe("myers.normalize", function()
  it("puts deletions before insertions and merges entries", function()
    eq(myers.normalize({ { "+", 1 }, { "-", 2 }, { "+", 1 }, { "=", 1 }, { "=", 2 } }),
      { { "-", 2 }, { "+", 2 }, { "=", 3 } })
  end)

  it("drops empty entries", function()
    eq(myers.normalize({ { "=", 0 }, { "-", 0 }, { "+", 1 } }), { { "+", 1 } })
  end)
end)
