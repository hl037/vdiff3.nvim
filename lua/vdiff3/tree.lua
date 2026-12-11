-- Directory tree of a directory session (treeasy).
--
-- An entry is the same relative path in every input:
--   entry = { path, name, is_dir, sources = { role → source }, status, children }
-- status of a file: "pending", "equal", "changed" (two inputs), "local",
-- "remote", "both", "conflict" (three inputs), "merged" (both sides changed,
-- merged by git), "resolved" (conflict written without unresolved block); a
-- directory aggregates its children ("equal" when all are equal, "pending"
-- while one is pending, "conflict" while one is a conflict, "changed"
-- otherwise).
--
-- Entries come from the listing of the root sources (session.spec.sources),
-- or from session.spec.changes: a list of { path, sources, status } (git).

local treeasy = require("treeasy")
local tree_m  = treeasy.tree
local node_m  = treeasy.node
local config  = require("vdiff3.config")

local M = {}

local CLASS = "vdiff3"

local Tree = {}
Tree.__index = Tree

-- Sign of each status; "local" and "remote" show the letter of their pane.
local STATUS_SIGN = {
  pending = "?", equal = "=", changed = "≠", both = "≡", merged = "+",
  conflict = "!", resolved = "✓",
}
local STATUS_COLOR = {
  pending = "pending", equal = "equal", changed = "changed", ["local"] = "changed",
  remote = "changed", both = "changed", merged = "changed", conflict = "conflict",
  resolved = "equal",
}

local function setup_class()
  if not treeasy.get_keymap(CLASS) then
    treeasy.set_keymap(CLASS, {
      toggle_collapse = { "<CR>" },
      click           = { "<LeftRelease>" },
      open_rec        = { "<S-CR>" },
    })
  end
  if not treeasy.get_colors(CLASS) then
    local function hl(name)
      local h = vim.api.nvim_get_hl(0, { name = name, link = false })
      return { fg = h.fg and ("#%06x"):format(h.fg), italic = h.italic }
    end
    treeasy.set_colors(CLASS, {
      pending  = hl("Vdiff3TreePending"),
      equal    = hl("Vdiff3TreeEqual"),
      changed  = hl("Vdiff3TreeChanged"),
      conflict = hl("Vdiff3TreeConflict"),
      missing  = hl("Vdiff3TreeMissing"),
      A        = hl("Vdiff3A"),
      B        = hl("Vdiff3B"),
      C        = hl("Vdiff3C"),
    })
  end
  if not treeasy.get_symbols(CLASS) then
    treeasy.set_symbols(CLASS, { mid = "  ", last = "  ", vert = "  ", space = "  " })
  end
end

-- ── entries ───────────────────────────────────────────────────────────────────

local function sorted_names(set)
  local names = {}
  for name in pairs(set) do names[#names + 1] = name end
  table.sort(names)
  return names
end

-- Child entries of directory entry e from the listings of its sources.
local function list_children(e, roles)
  local types, out = {}, {}
  for _, role in ipairs(roles) do
    local src = e.sources[role]
    if src and src.exists() and src.is_dir() then
      for name, typ in pairs(src.list()) do
        types[name] = types[name] or {}
        types[name][role] = typ
      end
    end
  end
  for _, name in ipairs(sorted_names(types)) do
    if name ~= ".git" then
      local is_dir = false
      for _, typ in pairs(types[name]) do
        if typ == "dir" then is_dir = true end
      end
      local child = {
        name = name, path = e.path == "" and name or (e.path .. "/" .. name),
        is_dir = is_dir, sources = {}, status = "pending",
      }
      for role, typ in pairs(types[name]) do
        if (typ == "dir") == is_dir then child.sources[role] = e.sources[role].child(name) end
      end
      child.ids = {}
      for role in pairs(child.sources) do child.ids[role] = e.sources[role].id(name) end
      out[#out + 1] = child
    end
  end
  return out
end

local function build_listing(root, roles)
  local function rec(e)
    e.children = list_children(e, roles)
    for _, c in ipairs(e.children) do
      c.parent = e
      if c.is_dir then rec(c) end
    end
  end
  rec(root)
end

-- Entries from a list of changes { path, sources, status }.
local function build_changes(root, changes)
  local dirs = { [""] = root }
  root.children = {}
  local function dir_of(path)
    if dirs[path] then return dirs[path] end
    local parent_path, name = path:match("^(.*)/([^/]*)$")
    if not parent_path then parent_path, name = "", path end
    local parent = dir_of(parent_path)
    local d = { name = name, path = path, is_dir = true, sources = {}, children = {}, parent = parent }
    parent.children[#parent.children + 1] = d
    dirs[path] = d
    return d
  end
  for _, c in ipairs(changes) do
    local parent_path, name = c.path:match("^(.*)/([^/]*)$")
    if not parent_path then parent_path, name = "", c.path end
    local parent = dir_of(parent_path)
    parent.children[#parent.children + 1] = {
      name = c.label or name, path = c.path, is_dir = false, sources = c.sources,
      status = c.status or "pending", parent = parent,
      output = c.output, related = c.related, group = c.group,
    }
  end
  local function sort(e)
    table.sort(e.children, function(a, b)
      if a.is_dir ~= b.is_dir then return a.is_dir end
      return a.name < b.name
    end)
    for _, c in ipairs(e.children) do
      if c.is_dir then sort(c) end
    end
  end
  sort(root)
end

-- ── comparison ────────────────────────────────────────────────────────────────

local function content(src)
  if not src or not src.exists() then return nil end
  local input = src.read()
  if not input then return nil end
  return table.concat(input.lines, "\n") .. (input.eol and "\n" or "")
end

-- Status of a file entry.
local function file_status(e, roles, has_base)
  -- Object ids when every present source has one (git), contents otherwise.
  local val, ids = {}, {}
  local ids_known = true
  for _, role in ipairs(roles) do
    local src = e.sources[role]
    if src and src.exists() then
      ids[role] = (e.ids and e.ids[role]) or src.id()
      if not ids[role] then ids_known = false end
    end
  end
  for _, role in ipairs(roles) do
    if ids_known then
      val[role] = ids[role] or false
    else
      val[role] = content(e.sources[role]) or false
    end
  end
  local function eq(x, y) return val[x] == val[y] end
  if not has_base then return eq("local", "remote") and "equal" or "changed" end
  local lb, rb, lr = eq("local", "base"), eq("remote", "base"), eq("local", "remote")
  if lb and rb then return "equal" end
  if rb then return "local" end
  if lb then return "remote" end
  if lr then return "both" end
  return "conflict"
end

local function aggregate(e)
  if not e.is_dir then return e.status end
  local st = "equal"
  for _, c in ipairs(e.children or {}) do
    local cs = aggregate(c)
    if cs == "pending" then
      st = "pending"
    elseif cs == "conflict" and st ~= "pending" then
      st = "conflict"
    elseif cs ~= "equal" and st == "equal" then
      st = "changed"
    end
  end
  e.status = st
  return st
end

-- ── nodes ─────────────────────────────────────────────────────────────────────

function Tree:text(e, is_open)
  local s = self.session
  local parts = {}
  local known = next(e.sources) ~= nil
  for _, p in ipairs(s.panes) do
    if not known then
      parts[#parts + 1] = " "
    elseif e.sources[p.role] and e.sources[p.role].exists() then
      parts[#parts + 1] = "<c:" .. p.letter .. ">" .. p.letter .. "</c>"
    else
      parts[#parts + 1] = "<c:missing>·</c>"
    end
  end
  local st = e.status or "pending"
  local sign
  if (st == "local" or st == "remote") and s.letters[st] then
    sign = "<c:" .. s.letters[st] .. ">" .. s.letters[st] .. "</c>"
  else
    sign = "<c:" .. STATUS_COLOR[st] .. ">" .. STATUS_SIGN[st] .. "</c>"
  end
  local name = e.is_dir and (e.name .. "/") or e.name
  local current = s.entry == e and "▶ " or ""
  local icons = config.options.tree.icons
  local fold = e.is_dir and (is_open and icons.dir_open or icons.dir_closed) or ""
  -- Status and letters form a left column, the tree indentation follows it.
  local lines = { sign .. " " .. table.concat(parts) .. " <indent>" .. current .. fold
    .. "<c:" .. STATUS_COLOR[st] .. ">" .. name .. "</c>" }
  if e.related then
    local letter = s.letters[e.related.role] or "?"
    lines[2] = string.rep(" ", #s.panes + 3) .. "<indent>  <c:pending>(related to " .. letter .. ": "
      .. e.related.path .. ")</c>"
  end
  return lines
end

-- Call fn on every file entry.
function Tree:each_file(fn)
  local function rec(e)
    for _, c in ipairs(e.children or {}) do
      if c.is_dir then rec(c) else fn(c) end
    end
  end
  rec(self.root)
end

function Tree:make_node(e, parent, index)
  local n = node_m.new({ parent = parent, index = index })
  n.entry = e
  e.node = n
  n.key = e.path
  n.open_text = function() return self:text(e, true) end
  n.collapsed_text = function() return self:text(e, false) end
  if e.is_dir then
    n.children = nil
    n.handler["open"] = function(node)
      if node.children ~= nil then return end
      node.children = {}
      for i, c in ipairs(e.children or {}) do node.children[i] = self:make_node(c, node, i) end
    end
    n.handler["click"] = function(node, view, ctx)
      view:_handle_event("toggle_collapse", node, ctx)
    end
  else
    local function show() self.session:show_entry(e); self:redraw_all() end
    n.handler["open"] = function() show() end
    n.handler["collapse"] = function() show() end
    n.handler["click"] = function() show() end
  end
  return n
end

-- File entry whose path is path, or nil.
function Tree:find(path)
  local function rec(e)
    for _, c in ipairs(e.children or {}) do
      local found
      if c.is_dir then found = rec(c) elseif c.path == path then found = c end
      if found then return found end
    end
  end
  return rec(self.root)
end

-- Open the directories holding entry e and move the cursor of the tree to it.
function Tree:reveal(e)
  local chain = {}
  local d = e.parent
  while d and d ~= self.root do
    table.insert(chain, 1, d)
    d = d.parent
  end
  for _, dir in ipairs(chain) do
    if dir.node and not self.view.open[dir.node] then self.view:send_event("open", dir.node) end
  end
  if e.node then self.view:goto_node(e.node) end
end

function Tree:redraw_all()
  local function rec(e)
    if e.node and e.node.parent then tree_m.update_node(e.node) end
    for _, c in ipairs(e.children or {}) do rec(c) end
  end
  rec(self.root)
end

-- Compare the pending files, a few at a time.
function Tree:compare_pending()
  local queue = {}
  local function rec(e)
    for _, c in ipairs(e.children or {}) do
      if c.is_dir then rec(c) elseif c.status == "pending" then queue[#queue + 1] = c end
    end
  end
  rec(self.root)
  local s = self.session
  local roles = {}
  for _, p in ipairs(s.panes) do roles[#roles + 1] = p.role end
  local k = 1
  local function step()
    if s.closed then return end
    local t0 = vim.uv.hrtime()
    while k <= #queue and (vim.uv.hrtime() - t0) < 20e6 do
      local e = queue[k]
      e.status = file_status(e, roles, s.spec.sources.base ~= nil)
      k = k + 1
    end
    aggregate(self.root)
    self:apply_filter()
    self:redraw_all()
    if k <= #queue then vim.defer_fn(step, 1) end
  end
  step()
end

function Tree:apply_filter()
  if not self.view then return end
  if self.hide_equal then
    self.view:set_filter(function(node) return not node.entry or node.entry.status ~= "equal" end)
  else
    self.view:set_filter(function() return true end)
  end
end

function Tree:toggle_equal()
  self.hide_equal = not self.hide_equal
  self:apply_filter()
end

-- After a :w of the output of entry: its status may have changed.
function Tree:refresh_entry(e)
  if not e then return end
  aggregate(self.root)
  self:apply_filter()
  self:redraw_all()
end

function M.new(session, win)
  setup_class()
  local self = setmetatable({ session = session, hide_equal = config.options.tree.hide_equal }, Tree)
  local spec = session.spec
  local root = { name = "", path = "", is_dir = true, sources = spec.sources, status = "pending" }
  self.root = root
  local roles = {}
  for _, p in ipairs(session.panes) do roles[#roles + 1] = p.role end
  if spec.changes then
    build_changes(root, spec.changes)
  else
    build_listing(root, roles)
  end

  local ghost = node_m.new()
  ghost.ghost = true
  ghost.children = {}
  local header = node_m.new({ parent = ghost, index = 1 })
  local title = spec.title
  if not title then
    local names = {}
    for _, p in ipairs(session.panes) do
      names[#names + 1] = p.letter .. " " .. vim.fn.fnamemodify(spec.sources[p.role].path, ":~:.")
    end
    title = table.concat(names, "  ")
  end
  header.text = { "<c:changed>" .. title .. "</c>" }
  ghost.children[1] = header
  for i, c in ipairs(root.children) do ghost.children[i + 1] = self:make_node(c, ghost, i + 1) end
  local t = tree_m.new({ class = CLASS, root = ghost })
  self.view = treeasy.attach_tree(win, t)
  self.buf = self.view.buffer
  session.bufs[self.buf] = true
  session:fix_buffer(win)
  vim.api.nvim_set_option_value("winfixwidth", true, { scope = "local", win = win })
  session:setup_buffer_autocmds(self.buf)
  local key = config.options.keys.tree_toggle_equal
  if key then
    vim.keymap.set("n", key, function() self:toggle_equal() end,
      { buffer = self.buf, nowait = true, desc = "vdiff3: hide / show equal entries" })
  end
  self:compare_pending()
  return self
end

return M
