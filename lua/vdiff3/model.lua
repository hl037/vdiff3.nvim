-- Diff model of a session: blocks of the inputs (by role) and display rows.
--
-- model = {
--   roles   = { "base"?, "local", "remote" },
--   inputs  = { role → input (hyperdiff.lines.from_text) },
--   blocks  = { block… },
--   rows    = { { block = index, row = row of the block } … }, display rows
--   binary  = true when an input is binary (no blocks),
-- }
-- block = {
--   index, kind = "equal" | "local" | "remote" | "both" | "conflict" | "changed",
--   ranges = { role → { start, count } }, rows = { { role → line } … },
--   ws_only, first = first display row, nrows,
-- }

local hd = require("hyperdiff")

local M = {}

local KIND3 = { equal = "equal", a = "local", b = "remote", both = "both", conflict = "conflict" }
local NAME3 = { o = "base", a = "local", b = "remote" }
local NAME2 = { a = "local", b = "remote" }

local function rename(t, names)
  local out = {}
  for k, v in pairs(t) do out[names[k] or k] = v end
  return out
end

function M.build(inputs, diff_opts)
  local model = { inputs = inputs, blocks = {}, rows = {} }
  model.roles = inputs.base and { "base", "local", "remote" } or { "local", "remote" }
  for _, role in ipairs(model.roles) do
    if inputs[role].binary then model.binary = true end
  end
  if model.binary then return model end

  local raw, names
  if inputs.base then
    raw = hd.diff3(inputs.base.lines, inputs["local"].lines, inputs.remote.lines, diff_opts)
    names = NAME3
  else
    raw = hd.diff2(inputs["local"].lines, inputs.remote.lines, diff_opts)
    names = NAME2
  end
  for i, b in ipairs(raw) do
    local rows = {}
    for r, row in ipairs(b.rows) do rows[r] = rename(row, names) end
    local block = {
      index   = i,
      kind    = inputs.base and KIND3[b.kind] or b.kind,
      ranges  = rename(b.ranges, names),
      rows    = rows,
      ws_only = b.ws_only,
      first   = #model.rows + 1,
      nrows   = #rows,
    }
    model.blocks[i] = block
    for r = 1, #rows do model.rows[#model.rows + 1] = { block = i, row = r } end
  end
  return model
end

function M.is_delta(block) return block.kind ~= "equal" end

function M.is_conflict(block) return block.kind == "conflict" or block.kind == "changed" end

-- Roles whose lines are changed in block (highlighted in their pane).
function M.changed_roles(model, block)
  local k = block.kind
  if k == "equal" then return {} end
  if not model.inputs.base then return { ["local"] = true, remote = true } end
  if k == "local" then return { base = true, ["local"] = true } end
  if k == "remote" then return { base = true, remote = true } end
  return { base = true, ["local"] = true, remote = true }
end

-- Ranges are { from, to }: 0-based start byte, exclusive end byte. Range
-- lists are sorted and disjoint.

-- Parts of ranges x inside ranges y, and parts outside.
local function split(x, y)
  local inside, outside = {}, {}
  local j = 1
  for _, r in ipairs(x) do
    local pos = r[1]
    while j <= #y and y[j][2] <= pos do j = j + 1 end
    local k = j
    while pos < r[2] do
      local q = y[k]
      if not q or q[1] >= r[2] then
        outside[#outside + 1] = { pos, r[2] }
        break
      end
      if q[1] > pos then outside[#outside + 1] = { pos, q[1] } end
      local e = math.min(q[2], r[2])
      if e > math.max(pos, q[1]) then inside[#inside + 1] = { math.max(pos, q[1]), e } end
      pos = e
      if q[2] <= r[2] then k = k + 1 end
    end
  end
  return inside, outside
end

local function whole(t) return #t > 0 and { { 0, #t } } or {} end

-- Spans of the ranges with origin src.
local function tag(out, ranges, src)
  for _, r in ipairs(ranges) do out[#out + 1] = { r[1], r[2], src } end
end

-- Changed parts of line t of a pane against reference line ref and other
-- line other (texts or nil): parts differing from ref, with origin own when
-- they also differ from other, shared when they do not. An empty line
-- differing from ref gives a span { 0, 0, src }.
local function changed_spans(t, ref, other, own, shared, inline_opts)
  if ref == t then return {} end
  if t == "" then return { { 0, 0, other == "" and shared or own } } end
  local changed = ref and hd.inline(ref, t, inline_opts).b or whole(t)
  if other == t then
    local out = {}
    tag(out, changed, shared)
    return out
  end
  local diff_other = other and hd.inline(t, other, inline_opts).a or whole(t)
  local mine, common = split(changed, diff_other)
  local out = {}
  tag(out, mine, own)
  tag(out, common, shared)
  table.sort(out, function(p, q) return p[1] < q[1] end)
  return out
end

-- Parts of base line o changed by local (line a) and by remote (line b),
-- sides being considered only when they changed the block (sides[role]). A
-- side without line (deleted) changes the whole line, unless the other side
-- changes parts of it: the base then shows these parts.
local function base_spans(o, a, b, sides, both, inline_opts)
  local function touched(role, t)
    if not sides[role] or t == o then return {} end
    if o == "" then return { { 0, 0 } } end
    return t and hd.inline(o, t, inline_opts).a or whole(o)
  end
  local ta, tb = touched("local", a), touched("remote", b)
  if a == nil and b ~= nil and #tb > 0 then ta = {} end
  if b == nil and a ~= nil and #ta > 0 then tb = {} end
  local out = {}
  if o == "" then
    if #ta > 0 or #tb > 0 then
      out[1] = { 0, 0, (#ta > 0 and #tb > 0) and both or (#ta > 0 and "local" or "remote") }
    end
    return out
  end
  local ab, a_only = split(ta, tb)
  local _, b_only = split(tb, ta)
  tag(out, a_only, "local")
  tag(out, b_only, "remote")
  tag(out, ab, both)
  table.sort(out, function(p, q) return p[1] < q[1] end)
  return out
end

-- Changed parts of each line of a block, with their origin:
-- { [row] = { role → { { from, to, src }, … } } }, computed once per block.
-- src is the role whose change gives the part ("local" or "remote"), "both"
-- for a change common to local and remote, "conflict" for a part of base
-- changed by both sides of a conflict. A span { 0, 0, src } marks a changed
-- empty line.
function M.spans(model, block, inline_opts)
  if block.spans then return block.spans end
  local res = {}
  if block.kind ~= "equal" then
    local sides = M.changed_roles(model, block)
    local both = M.is_conflict(block) and "conflict" or "both"
    for r, row in ipairs(block.rows) do
      local function text(role)
        local l = row[role]
        return l and model.inputs[role].lines[l]
      end
      local o, a, b = text("base"), text("local"), text("remote")
      local out = {}
      if model.inputs.base then
        if o then out.base = base_spans(o, a, b, sides, both, inline_opts) end
        if a and sides["local"] then
          out["local"] = changed_spans(a, o, b, "local", "both", inline_opts)
        end
        if b and sides.remote then
          out.remote = changed_spans(b, o, a, "remote", "both", inline_opts)
        end
      else
        if a then out["local"] = changed_spans(a, b, nil, "local", "local", inline_opts) end
        if b then out.remote = changed_spans(b, a, nil, "remote", "remote", inline_opts) end
      end
      res[r] = out
    end
  end
  block.spans = res
  return res
end

-- Lines of role in block.
function M.block_lines(model, block, role)
  local r = block.ranges[role]
  local lines = model.inputs[role].lines
  local out = {}
  for i = r[1], r[1] + r[2] - 1 do out[#out + 1] = lines[i] end
  return out
end

-- Index of the block holding display row r.
function M.block_at_row(model, r)
  local e = model.rows[r]
  return e and e.block
end

return M
