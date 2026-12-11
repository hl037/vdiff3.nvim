-- Minimal test framework: describe / it / assertions, seeded random numbers.

local M = { root = nil }

local stats = { passed = 0, failed = 0, failures = {} }
local stack = {}
local current_file = "?"

local function out(s) io.stdout:write(s) end

function M.file(name)
  current_file = name
  out("\n" .. name .. "\n")
end

function M.load_error(file, err)
  stats.failed = stats.failed + 1
  stats.failures[#stats.failures + 1] = { name = file .. " (load)", err = tostring(err) }
  out("  LOAD ERROR\n")
end

function _G.describe(name, fn)
  stack[#stack + 1] = name
  fn()
  stack[#stack] = nil
end

function _G.it(name, fn)
  local full = table.concat(stack, " › ") .. (#stack > 0 and " › " or "") .. name
  local ok, err = xpcall(fn, function(e)
    if type(e) == "table" and e.assertion then return e end
    return { msg = tostring(e), trace = debug.traceback("", 2) }
  end)
  if ok then
    stats.passed = stats.passed + 1
    out("  ✓ " .. full .. "\n")
  else
    stats.failed = stats.failed + 1
    local msg = err.msg .. (err.trace and ("\n" .. err.trace) or "")
    stats.failures[#stats.failures + 1] = { name = current_file .. ": " .. full, err = msg }
    out("  ✗ " .. full .. "\n")
  end
end

local function fail(msg, level)
  local info = debug.getinfo((level or 2) + 1, "Sl")
  local where = info and (info.short_src .. ":" .. info.currentline) or "?"
  error({ assertion = true, msg = where .. ": " .. msg }, 0)
end
M.fail = fail

local function show(v)
  return vim.inspect(v, { newline = " ", indent = "" })
end

-- Path of the first difference between two values, or nil.
local function first_diff(a, b, path)
  if type(a) ~= type(b) then return path, a, b end
  if type(a) ~= "table" then
    if a ~= b then return path, a, b end
    return nil
  end
  for k, v in pairs(a) do
    local p, x, y = first_diff(v, b[k], path .. "[" .. show(k) .. "]")
    if p then return p, x, y end
  end
  for k, v in pairs(b) do
    if a[k] == nil then return path .. "[" .. show(k) .. "]", nil, v end
  end
  return nil
end

function _G.eq(actual, expected, msg)
  local p, x, y = first_diff(actual, expected, "")
  if p then
    local s = (msg and (msg .. ": ") or "") .. "values differ"
    if p ~= "" then s = s .. " at " .. p .. ": " .. show(x) .. " ≠ " .. show(y) end
    s = s .. "\n      actual:   " .. show(actual) .. "\n      expected: " .. show(expected)
    fail(s, 2)
  end
end

function _G.ok(cond, msg)
  if not cond then fail(msg or "condition is false", 2) end
end

function _G.neq(a, b, msg)
  if first_diff(a, b, "") == nil then fail((msg or "values are equal") .. ": " .. show(a), 2) end
end

-- Seeded random generator (xorshift32), independent of math.random.
function M.rng(seed)
  local s = seed % 4294967296
  if s == 0 then s = 2463534242 end
  local bit = require("bit")
  local r = {}
  function r.next()
    s = bit.bxor(s, bit.lshift(s, 13)) % 4294967296
    s = bit.bxor(s, bit.rshift(s, 17)) % 4294967296
    s = bit.bxor(s, bit.lshift(s, 5)) % 4294967296
    if s < 0 then s = s + 4294967296 end
    return s
  end
  -- Integer in [lo, hi].
  function r.int(lo, hi) return lo + r.next() % (hi - lo + 1) end
  function r.pick(t) return t[r.int(1, #t)] end
  function r.chance(p) return r.next() / 4294967296 < p end
  return r
end

function M.report()
  out(("\n%d passed, %d failed\n"):format(stats.passed, stats.failed))
  for _, f in ipairs(stats.failures) do
    out("\n✗ " .. f.name .. "\n  " .. f.err:gsub("\n", "\n  ") .. "\n")
  end
  return stats.failed
end

return M
