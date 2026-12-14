-- Sessions: one tab per diff / merge, its windows, buffers, navigation and
-- choices.
--
-- spec = {
--   mode        = "diff" | "merge",
--   sources     = { base = source?, ["local"] = source, remote = source },
--   output      = path written by :w (merge; a directory for directories),
--   mergetool   = true for the git mergetool entry point (exit code),
--   on_written  = function(session, output) called after a successful :w,
--   replace     = session replaced by the new one in its tab (no new tab),
-- }

local config    = require("vdiff3.config")
local model_m   = require("vdiff3.model")
local merge_m   = require("vdiff3.merge")
local output_m  = require("vdiff3.output")
local render    = require("vdiff3.render")
local popup     = require("vdiff3.popup")
local highlight = require("vdiff3.highlight")
local hd        = require("hyperdiff")

local M = { list = {}, by_key = {}, next_id = 1, last_tab = nil }

local Session = {}
Session.__index = Session

local ROLES = { "base", "local", "remote" }

local function notify(msg, level)
  vim.notify("vdiff3: " .. msg, level or vim.log.levels.INFO)
end

local function set_wo(win, name, value)
  vim.api.nvim_set_option_value(name, value, { scope = "local", win = win })
end

local function valid_win(win) return win and vim.api.nvim_win_is_valid(win) end

-- ── registry ──────────────────────────────────────────────────────────────────

function M.key(spec)
  local parts = { spec.mode }
  for _, role in ipairs(ROLES) do
    local s = spec.sources[role]
    parts[#parts + 1] = role .. "=" .. (s and s.key or "")
  end
  parts[#parts + 1] = "out=" .. (spec.output or "")
  return table.concat(parts, "|")
end

function M.by_win(win)
  for _, s in pairs(M.list) do
    if s.wins[win] then return s end
  end
end

function M.by_tab(tab)
  for _, s in pairs(M.list) do
    if s.tab == tab then return s end
  end
end

function M.by_buf(buf)
  for _, s in pairs(M.list) do
    if s.bufs[buf] then return s end
  end
end

-- Open the session of spec, or switch to the tab of the open session with the
-- same parameters. With spec.replace, the new session takes the tab of that
-- session, closed; when an open session has the same parameters, the
-- replaced session is closed and the open one gets the focus.
function M.open(spec)
  highlight.setup()
  M.setup_guard()
  local key = M.key(spec)
  local existing = M.by_key[key]
  if existing and not existing.closed and existing.tab and vim.api.nvim_tabpage_is_valid(existing.tab) then
    vim.api.nvim_set_current_tabpage(existing.tab)
    local old = spec.replace
    if old and old ~= existing and not old.closed then old:close() end
    return existing
  end
  local s = Session.new(spec, key)
  M.list[s.id] = s
  M.by_key[key] = s
  local ok, err = xpcall(function() s:build() end, debug.traceback)
  if not ok then
    s.building = false
    pcall(function() s:close() end)
    error(err)
  end
  return s
end

-- ── construction ──────────────────────────────────────────────────────────────

function Session.new(spec, key)
  local self = setmetatable({}, Session)
  self.id = M.next_id
  M.next_id = M.next_id + 1
  self.spec = spec
  self.key = key
  self.wins = {}
  self.bufs = {}
  self.outputs = {}

  local roles = {}
  for _, role in ipairs(ROLES) do
    if spec.sources[role] then roles[role] = true end
  end
  if not roles["local"] or not roles.remote then
    error("vdiff3: local and remote sources are required")
  end
  self.panes = config.panes_for(roles)
  self.letters, self.roles_by_letter = {}, {}
  for _, p in ipairs(self.panes) do
    self.letters[p.role] = p.letter
    self.roles_by_letter[p.letter] = p.role
    p.source = spec.sources[p.role]
  end
  if #self.panes ~= (roles.base and 3 or 2) then
    error("vdiff3: the layout does not show every input")
  end

  local dir = spec.sources["local"].is_dir()
  for _, role in ipairs(ROLES) do
    local s = spec.sources[role]
    if s and s.exists() and s.is_dir() ~= dir then
      error("vdiff3: the inputs must all be files or all be directories")
    end
  end
  self.is_dir = dir
  return self
end

local function scratch_buf(name)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype   = "nofile"
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].swapfile  = false
  vim.bo[buf].modifiable = false
  pcall(vim.api.nvim_buf_set_name, buf, name)
  return buf
end

function Session:build()
  self.building = true
  local main
  local old = self.spec.replace
  if old and not old.closed and old.tab and vim.api.nvim_tabpage_is_valid(old.tab) then
    vim.api.nvim_set_current_tabpage(old.tab)
    local extra
    main, extra = old:release()
    if main then
      self.tab = old.tab
      self.extra_wins = extra
      vim.api.nvim_set_current_win(main)
    end
  end
  if not main then
    local cur_tab = vim.api.nvim_get_current_tabpage()
    if not M.by_tab(cur_tab) then M.last_tab = cur_tab end
    M.creating = true
    vim.cmd("tabnew")
    self.tab = vim.api.nvim_get_current_tabpage()
    M.creating = false
    main = vim.api.nvim_get_current_win()
  end
  local initial_buf = vim.api.nvim_get_current_buf()

  for _, p in ipairs(self.panes) do
    p.buf = scratch_buf(("vdiff3://%d/%s"):format(self.id, p.letter))
    self.bufs[p.buf] = true
  end
  local merge = self.spec.mode == "merge"
  local placeholder
  if merge and self.is_dir then
    placeholder = scratch_buf(("vdiff3://%d/output"):format(self.id))
    self.bufs[placeholder] = true
    vim.bo[placeholder].modifiable = true
    vim.api.nvim_buf_set_lines(placeholder, 0, -1, false, { "Select a file in the tree." })
    vim.bo[placeholder].modifiable = false
  end
  if not self.is_dir then self:load(self.spec.sources, self.spec.output) end

  -- Layout: tree, output, input panes.
  local lay = config.options.layout
  local first_pane = main
  vim.api.nvim_win_set_buf(main, self.panes[1].buf)
  pcall(vim.api.nvim_buf_delete, initial_buf, { force = true })
  if self.is_dir then
    local tbuf = scratch_buf(("vdiff3://%d/tree"):format(self.id))
    self.tree_win = vim.api.nvim_open_win(tbuf, false, {
      split = lay.tree == "right" and "right" or "left", win = main, width = lay.tree_width,
    })
    set_wo(self.tree_win, "winfixwidth", true)
    self.wins[self.tree_win] = true
  end
  if merge then
    local h = lay.output_height
    if h < 1 then h = math.floor(vim.api.nvim_win_get_height(main) * h) end
    local obuf = self.output and self.output.buf or placeholder
    self.output_win = vim.api.nvim_open_win(obuf, false, {
      split = lay.output == "above" and "above" or "below", win = main, height = h,
    })
    self.wins[self.output_win] = true
    self.bufs[obuf] = true
  end
  self.panes[1].win = first_pane
  self.wins[first_pane] = true
  local prev = first_pane
  for k = 2, #self.panes do
    local p = self.panes[k]
    p.win = vim.api.nvim_open_win(p.buf, false, { split = "right", win = prev })
    self.wins[p.win] = true
    prev = p.win
  end
  self:equalize_panes()

  for _, p in ipairs(self.panes) do self:setup_pane_win(p) end
  if self.output_win then self:setup_output_win() end
  self:setup_autocmds()
  for buf in pairs(self.bufs) do self:setup_keys(buf) end

  if self.is_dir then
    self.tree = require("vdiff3.tree").new(self, self.tree_win)
    self:setup_keys(self.tree.buf)
  else
    self:refresh_all()
    self:goto_first()
  end
  self.building = false
  vim.api.nvim_set_current_win(self.is_dir and self.tree_win or (self.output_win or self.panes[1].win))
end

-- Equal widths for the input panes.
function Session:equalize_panes()
  local total = 0
  for _, p in ipairs(self.panes) do total = total + vim.api.nvim_win_get_width(p.win) end
  for k, p in ipairs(self.panes) do
    if k < #self.panes then vim.api.nvim_win_set_width(p.win, math.floor(total / #self.panes)) end
  end
end

-- Open a window showing buf in the session tab, along a whole side of the
-- tab, outside the layout of the session: the tab guard keeps it and
-- closing it leaves the session open. opts.split: "left", "right" (default),
-- "above" or "below"; opts.size: its width or height. Returns the window.
function Session:add_window(buf, opts)
  opts = opts or {}
  local cur = vim.api.nvim_get_current_tabpage()
  if cur ~= self.tab then vim.api.nvim_set_current_tabpage(self.tab) end
  local split = opts.split or "right"
  local cfg = { split = split, win = -1 }
  if opts.size then
    if split == "left" or split == "right" then cfg.width = opts.size else cfg.height = opts.size end
  end
  self.extra_wins = self.extra_wins or {}
  local win = vim.api.nvim_open_win(buf, false, cfg)
  self.extra_wins[win] = true
  self:equalize_panes()
  if cur ~= self.tab and vim.api.nvim_tabpage_is_valid(cur) then vim.api.nvim_set_current_tabpage(cur) end
  return win
end

-- Read the inputs of sources (role → source) and make them the shown diff;
-- output_path is the target of the merge output.
function Session:load(sources, output_path, entry)
  local inputs = {}
  for _, p in ipairs(self.panes) do
    local src = sources[p.role]
    local input
    if src and src.exists() and not src.is_dir() then
      local res, err = src.read()
      if not res then notify(err, vim.log.levels.ERROR) end
      input = res
    end
    inputs[p.role] = input or { lines = {}, eol = true, crlf = false, binary = false, missing = true }
    p.source = src or require("vdiff3.source").lines({}, { label = "(missing)" })
  end
  local diff_opts = vim.tbl_extend("force", {}, config.options.diff)
  self.model = model_m.build(inputs, diff_opts)
  self.current = nil
  if self.spec.mode == "merge" then
    if self.model.binary then
      notify("binary files: no merge", vim.log.levels.WARN)
      self.merge, self.output = nil, nil
      return
    end
    local cached = self.outputs[output_path]
    if cached and cached.model_sig == self:signature(inputs) then
      self.merge, self.output, self.model = cached.merge, cached, cached.model
      self.current = cached.last_current
    else
      self.merge = merge_m.new(self.model)
      local meta
      local f = io.open(output_path, "rb")
      if f then
        local t = hd.from_text(f:read("*a"))
        f:close()
        meta = { eol = t.eol or #t.lines == 0, crlf = t.crlf }
      else
        meta = { eol = inputs["local"].eol, crlf = inputs["local"].crlf }
      end
      local out = output_m.new(self, output_path, meta)
      out.model = self.model
      out.model_sig = self:signature(inputs)
      self.output = out
      self.outputs[output_path] = out
      self.bufs[out.buf] = true
    end
  end
  self.entry = entry
end

function Session:signature(inputs)
  local parts = {}
  for _, role in ipairs(ROLES) do
    local i = inputs[role]
    if i then parts[#parts + 1] = role .. ":" .. #i.lines .. ":" .. table.concat(i.lines, "\n") end
  end
  return table.concat(parts, "\0")
end

-- Show the file entry of the tree (entry.sources: role → source).
function Session:show_entry(entry)
  if self.output then self.output.last_current = self.current end
  local target = self.spec.output and (self.spec.output .. "/" .. (entry.output or entry.path))
  self:load(entry.sources, target, entry)
  if self.output_win and valid_win(self.output_win) then
    local buf = self.output and self.output.buf
    if buf then
      set_wo(self.output_win, "winfixbuf", false)
      vim.api.nvim_win_set_buf(self.output_win, buf)
      self:setup_output_win()
      self:setup_keys(buf)
      self:setup_buffer_autocmds(buf)
    end
  end
  self:refresh_all()
  if self.current then self:goto_block(self.current) else self:goto_first() end
end

-- Paths of the file entries of a directory session, in tree order (empty for
-- a file session).
function Session:paths()
  local out = {}
  if self.tree then self.tree:each_file(function(e) out[#out + 1] = e.path end) end
  return out
end

-- Path of the shown file entry of a directory session, or nil.
function Session:current_path()
  return self.entry and self.entry.path
end

-- Directories of the inputs of the session (absolute paths): the directory
-- of a file source, the repository directory of a git source.
function Session:roots()
  local out = {}
  for _, role in ipairs(ROLES) do
    local s = self.spec.sources[role]
    if s then
      local root = s.path or ""
      if s.repo then root = root ~= "" and (s.repo .. "/" .. root) or s.repo end
      if root:sub(1, 1) == "/" then out[#out + 1] = root end
    end
  end
  return out
end

-- Path of absolute path below directory root, relative to root, or nil.
-- Paths are also compared once symbolic links are resolved.
local function relative_to(path, root)
  local roots = { root, vim.uv.fs_realpath(root) }
  local paths = { path, vim.uv.fs_realpath(path) }
  for _, r in ipairs(roots) do
    for _, p in ipairs(paths) do
      if p == r then return "" end
      if p:sub(1, #r + 1) == r .. "/" then return p:sub(#r + 2) end
    end
  end
  return nil
end

-- File entry of path: a path as in the tree (relative to the compared
-- directories), or an absolute path below one of the input directories.
function Session:find_entry(path)
  if not self.tree then return nil end
  if path:sub(1, 1) ~= "/" then return self.tree:find(path) end
  path = vim.fs.normalize(path):gsub("/$", "")
  for _, root in ipairs(self:roots()) do
    local rel = relative_to(path, root)
    local e = rel and rel ~= "" and self.tree:find(rel)
    if e then return e end
  end
  return nil
end

-- Show the file entry path of a directory session (see find_entry) and
-- reveal it in the tree. Returns false when the session has no such entry.
function Session:show_path(path)
  local e = self:find_entry(path)
  if not e then return false end
  self.tree:reveal(e)
  self:show_entry(e)
  self.tree:redraw_all()
  return true
end

function Session:setup_pane_win(p)
  local w = p.win
  for name, value in pairs({
    scrollbind = true, cursorbind = true, wrap = false, number = false,
    relativenumber = false, signcolumn = "yes:1", foldcolumn = "0", foldenable = false,
    statuscolumn = render.STATUSCOLUMN, cursorline = true, spell = false, list = false,
    winhighlight = "CursorLine:Vdiff3CursorLine",
  }) do set_wo(w, name, value) end
  self:fix_buffer(w)
end

-- Set 'winfixbuf' on window w. During startup, it is set after VimEnter: a
-- :windo run by a VimEnter autocommand (netrw) splits the windows having it,
-- without WinNew.
function Session:fix_buffer(w)
  if vim.v.vim_did_enter == 1 then
    set_wo(w, "winfixbuf", true)
    return
  end
  self.fix_later = self.fix_later or {}
  self.fix_later[w] = true
  if self.fix_pending then return end
  self.fix_pending = true
  vim.api.nvim_create_autocmd("VimEnter", {
    once = true,
    callback = function()
      vim.schedule(function()
        self.fix_pending = false
        self:sweep()
        for win in pairs(self.fix_later) do
          if valid_win(win) then set_wo(win, "winfixbuf", true) end
        end
        self.fix_later = {}
      end)
    end,
  })
end

-- Close the windows of the session tab that are not session windows but show
-- a session buffer.
function Session:sweep()
  if not self.tab or not vim.api.nvim_tabpage_is_valid(self.tab) then return end
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(self.tab)) do
    if not self.wins[win] and vim.api.nvim_win_get_config(win).relative == ""
    and self:owns_buf(vim.api.nvim_win_get_buf(win)) then
      pcall(vim.api.nvim_win_close, win, true)
    end
  end
end

function Session:setup_output_win()
  local w = self.output_win
  for name, value in pairs({
    signcolumn = "auto:1-2", foldcolumn = "0",
    foldenable = false, cursorline = true, winhighlight = "CursorLine:Vdiff3CursorLine",
    scrollbind = false, cursorbind = false, wrap = false,
  }) do set_wo(w, name, value) end
  self:fix_buffer(w)
end

-- ── refresh ───────────────────────────────────────────────────────────────────

local function digits(n) return math.max(3, #tostring(n)) end

function Session:refresh_all()
  if not self.model then return end
  for _, p in ipairs(self.panes) do
    local src = p.source
    if src and src.path and src.path ~= "" then
      local ft = vim.filetype.match({ filename = src.path })
      if ft and vim.bo[p.buf].filetype ~= ft then vim.bo[p.buf].filetype = ft end
    end
    local input = self.model.inputs[p.role]
    p.numberwidth = digits(input and #input.lines or 0)
    render.fill_pane(self, p)
  end
  for _, p in ipairs(self.panes) do
    if valid_win(p.win) then
      -- Setting the option again recomputes the width of the column.
      set_wo(p.win, "statuscolumn", render.STATUSCOLUMN)
      set_wo(p.win, "winbar", render.pane_winbar(self, p) .. (p == self.panes[#self.panes] and not self.output and ("%=" .. self:buttons()) or ""))
    end
  end
  self:sync_panes()
  self:refresh_output()
end

-- Give every pane the top line of the first one, with 'scrollbind' off while
-- the views are set.
function Session:sync_panes()
  local first = self.panes[1].win
  if not valid_win(first) then return end
  local topline = vim.fn.getwininfo(first)[1].topline
  local wins = {}
  for _, p in ipairs(self.panes) do
    if valid_win(p.win) then wins[#wins + 1] = p.win end
  end
  for _, w in ipairs(wins) do set_wo(w, "scrollbind", false) end
  for _, w in ipairs(wins) do
    vim.api.nvim_win_call(w, function() vim.fn.winrestview({ topline = topline }) end)
  end
  for _, w in ipairs(wins) do set_wo(w, "scrollbind", true) end
end

function Session:refresh_output()
  if self.model then
    for _, p in ipairs(self.panes) do render.pane_signs(self, p) end
  end
  local out = self.output
  if not out then return end
  out:decorate()
  if valid_win(self.output_win) and vim.api.nvim_win_get_buf(self.output_win) == out.buf then
    set_wo(self.output_win, "winbar", render.output_winbar(self))
  end
end

function Session:redraw()
  for win in pairs(self.wins) do
    if valid_win(win) then pcall(vim.api.nvim__redraw, { win = win, valid = false, winbar = true }) end
  end
end

function Session:buttons()
  if self.button_str then return self.button_str end
  local b = render.button
  local parts = {
    b(" ◀ diff ", function() self:jump(-1, "diff") end),
    b(" diff ▶ ", function() self:jump(1, "diff") end),
    b(" ◀ conflict ", function() self:jump(-1, "conflict") end),
    b(" conflict ▶ ", function() self:jump(1, "conflict") end),
  }
  if self.spec.mode == "merge" then
    for _, p in ipairs(self.panes) do
      parts[#parts + 1] = b(" " .. p.letter .. " ", function() self:choose(p.letter) end, "Vdiff3" .. p.letter)
    end
  end
  self.button_str = table.concat(parts, " ")
  return self.button_str
end

function Session:on_output_change()
  self:refresh_output()
  self:redraw()
end

function Session:on_written(out)
  self:refresh_output()
  if self.spec.on_written then self.spec.on_written(self, out) end
  if self.tree then self.tree:refresh_entry(self.entry) end
end

-- ── navigation ────────────────────────────────────────────────────────────────

local PREDICATES = {
  diff = function(s, b) return model_m.is_delta(b) end,
  conflict = function(s, b) return model_m.is_conflict(b) end,
  unresolved = function(s, b)
    if s.merge then return s.merge:is_unresolved(b.index) end
    return model_m.is_conflict(b)
  end,
}

function Session:block_at_cursor()
  local win = vim.api.nvim_get_current_win()
  local lnum = vim.api.nvim_win_get_cursor(win)[1]
  if win == self.output_win and self.output then return self.output:block_at_line(lnum) end
  for _, p in ipairs(self.panes) do
    if win == p.win then return model_m.block_at_row(self.model, lnum) end
  end
  return self.current
end

function Session:jump(dir, what)
  if not self.model or #self.model.blocks == 0 then return end
  local pred = PREDICATES[what]
  local from = self.current or self:block_at_cursor() or (dir > 0 and 0 or #self.model.blocks + 1)
  local i = from + dir
  while i >= 1 and i <= #self.model.blocks do
    if pred(self, self.model.blocks[i]) then return self:goto_block(i) end
    i = i + dir
  end
  notify(("no %s %s"):format(dir > 0 and "next" or "previous", what), vim.log.levels.WARN)
end

function Session:goto_edge(last)
  if not self.model then return end
  local n = #self.model.blocks
  local a, b, step = 1, n, 1
  if last then a, b, step = n, 1, -1 end
  for i = a, b, step do
    if model_m.is_delta(self.model.blocks[i]) then return self:goto_block(i) end
  end
end

function Session:goto_first()
  if not self.model or #self.model.blocks == 0 then return end
  for i, b in ipairs(self.model.blocks) do
    if model_m.is_delta(b) then return self:goto_block(i) end
  end
  self.current = 1
  self:redraw()
end

-- Make block i current and show it in every pane.
function Session:goto_block(i)
  self.current = i
  local block = self.model.blocks[i]
  self.syncing = true
  for _, p in ipairs(self.panes) do
    if valid_win(p.win) and block.first <= vim.api.nvim_buf_line_count(p.buf) then
      vim.api.nvim_win_set_cursor(p.win, { block.first, 0 })
      vim.api.nvim_win_call(p.win, function() vim.cmd("normal! zz") end)
    end
  end
  if self.output and valid_win(self.output_win) then
    vim.api.nvim_win_set_cursor(self.output_win, { self.output:start_row(i) + 1, 0 })
    vim.api.nvim_win_call(self.output_win, function() vim.cmd("normal! zz") end)
  end
  self.syncing = false
  self:refresh_output()
  self:redraw()
end

-- Cursor moved in win: the block under the cursor becomes current, the other
-- side (inputs or output) follows.
function Session:on_cursor(win)
  if self.syncing or not self.model or self.model.binary then return end
  local lnum = vim.api.nvim_win_get_cursor(win)[1]
  local i
  if win == self.output_win then
    if not self.output then return end
    i = self.output:block_at_line(lnum)
  else
    i = model_m.block_at_row(self.model, lnum)
  end
  if not i or i == self.current then return end
  self.current = i
  self.syncing = true
  local block = self.model.blocks[i]
  if win ~= self.output_win and self.output and valid_win(self.output_win) then
    local ocur = vim.api.nvim_win_get_cursor(self.output_win)[1]
    if self.output:block_at_line(ocur) ~= i then
      vim.api.nvim_win_set_cursor(self.output_win, { self.output:start_row(i) + 1, 0 })
    end
  elseif win == self.output_win then
    for _, p in ipairs(self.panes) do
      if valid_win(p.win) then
        local pl = vim.api.nvim_win_get_cursor(p.win)[1]
        if model_m.block_at_row(self.model, pl) ~= i then
          vim.api.nvim_win_set_cursor(p.win, { block.first, 0 })
        end
      end
    end
  end
  self.syncing = false
  self:refresh_output()
  self:redraw()
end

-- ── choices ───────────────────────────────────────────────────────────────────

function Session:merge_role(letter)
  if self.spec.mode ~= "merge" or not self.merge then
    notify("not a merge session", vim.log.levels.WARN)
    return nil
  end
  local role = self.roles_by_letter[letter]
  if not role then notify("no pane " .. letter, vim.log.levels.WARN) end
  return role
end

-- After a choice: the output cursor goes back to the current block.
function Session:after_choice()
  local i = self.current
  if i and self.output and valid_win(self.output_win) then
    local cur = vim.api.nvim_win_get_cursor(self.output_win)[1]
    if self.output:block_at_line(cur) ~= i then
      self.syncing = true
      vim.api.nvim_win_set_cursor(self.output_win, { self.output:start_row(i) + 1, 0 })
      self.syncing = false
    end
  end
  self:refresh_output()
  self:redraw()
end

function Session:choose(letter)
  local role = self:merge_role(letter)
  if not role then return end
  local i = self.current or self:block_at_cursor()
  if not i then return end
  local block = self.model.blocks[i]
  if not model_m.is_delta(block) then
    notify("no difference in the current block", vim.log.levels.WARN)
    return
  end
  local function apply()
    if self.merge.state[i].manual then
      self.merge:set(i, { role })
    else
      self.merge:toggle(i, role)
    end
    self.output:apply({ [i] = true })
    self:after_choice()
  end
  if self.merge.state[i].manual then
    popup.select("Replace the edited block?", {
      { key = "y", label = "replace it with " .. letter, fn = apply },
      { key = "n", label = "keep the edit", fn = function() end },
    })
  else
    apply()
  end
end

function Session:choose_scope(letter, scope)
  local role = self:merge_role(letter)
  if not role then return end
  local changes = {}
  local n = 0
  for _, i in ipairs(self.merge:blocks_for(scope)) do
    self.merge:set(i, { role })
    changes[i] = true
    n = n + 1
  end
  if n > 0 then self.output:apply(changes) end
  self:after_choice()
  notify(("%s chosen for %d block(s)"):format(letter, n))
end

function Session:choose_everywhere(letter)
  if not self:merge_role(letter) then return end
  popup.select("Choose " .. letter .. " for", {
    { key = "a", label = "every difference", fn = function() self:choose_scope(letter, "all") end },
    { key = "u", label = "unresolved conflicts", fn = function() self:choose_scope(letter, "unresolved") end },
  })
end

function Session:auto_resolve()
  if not self:merge_role(self.letters["local"]) then return end
  local changes = {}
  for _, e in ipairs(self.merge:auto_blocks()) do
    self.merge:set(e[1], e[2])
    changes[e[1]] = true
  end
  if next(changes) then self.output:apply(changes) end
  self:after_choice()
end

-- ── keys ──────────────────────────────────────────────────────────────────────

function Session:actions()
  local a = {
    next_conflict   = function() self:jump(1, "conflict") end,
    prev_conflict   = function() self:jump(-1, "conflict") end,
    next_diff       = function() self:jump(1, "diff") end,
    prev_diff       = function() self:jump(-1, "diff") end,
    next_unresolved = function() self:jump(1, "unresolved") end,
    prev_unresolved = function() self:jump(-1, "unresolved") end,
    first_diff      = function() self:goto_edge(false) end,
    last_diff       = function() self:goto_edge(true) end,
    auto_resolve    = function() self:auto_resolve() end,
  }
  for _, l in ipairs({ "a", "b", "c" }) do
    local L = l:upper()
    a["choose_" .. l] = function() self:choose(L) end
    a["choose_" .. l .. "_everywhere"] = function() self:choose_everywhere(L) end
    a["choose_" .. l .. "_unresolved"] = function() self:choose_scope(L, "unresolved") end
    a["choose_" .. l .. "_unresolved_ws"] = function() self:choose_scope(L, "unresolved_ws") end
  end
  return a
end

function Session:setup_keys(buf)
  self.keyed = self.keyed or {}
  if self.keyed[buf] then return end
  self.keyed[buf] = true
  local actions = self:actions()
  for name, lhs in pairs(config.options.keys) do
    local fn = actions[name]
    if fn and lhs then
      for _, k in ipairs(type(lhs) == "table" and lhs or { lhs }) do
        vim.keymap.set("n", k, function()
          -- The block under the cursor is the current one.
          local win = vim.api.nvim_get_current_win()
          if self.wins[win] and win ~= self.tree_win then self:on_cursor(win) end
          fn()
        end, { buffer = buf, nowait = true, silent = true, desc = "vdiff3: " .. name })
      end
    end
  end
end

-- ── lifecycle ─────────────────────────────────────────────────────────────────

function Session:setup_buffer_autocmds(buf)
  self.autocmd_bufs = self.autocmd_bufs or {}
  if self.autocmd_bufs[buf] then return end
  self.autocmd_bufs[buf] = true
  vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI" }, {
    group = self.augroup, buffer = buf,
    callback = function()
      local win = vim.api.nvim_get_current_win()
      if self.wins[win] and win ~= self.tree_win then self:on_cursor(win) end
    end,
  })
  vim.api.nvim_create_autocmd("QuitPre", {
    group = self.augroup, buffer = buf,
    callback = function() self:quit() end,
  })
end

function Session:setup_autocmds()
  self.augroup = vim.api.nvim_create_augroup("vdiff3_session_" .. self.id, { clear = true })
  for buf in pairs(self.bufs) do self:setup_buffer_autocmds(buf) end
  vim.api.nvim_create_autocmd("WinClosed", {
    group = self.augroup,
    callback = function(ev)
      local win = tonumber(ev.match)
      if win and self.wins[win] and not self.closing and not self.building then
        self.closing = true
        vim.schedule(function() self:close() end)
      end
    end,
  })
  vim.api.nvim_create_autocmd("TabClosed", {
    group = self.augroup,
    callback = function()
      if not vim.api.nvim_tabpage_is_valid(self.tab) then self:cleanup() end
    end,
  })
  vim.api.nvim_create_autocmd("ExitPre", {
    group = self.augroup,
    callback = function()
      if self.spec.mergetool and not self:written() then vim.cmd("cquit") end
    end,
  })
end

function Session:written()
  for _, out in pairs(self.outputs) do
    if out.written then return true end
  end
  return false
end

-- :q in a session window: close the session without saving.
function Session:quit()
  if self.closing then return end
  self.closing = true
  for _, out in pairs(self.outputs) do out:close() end
  vim.schedule(function() self:close() end)
end

function Session:close()
  self.closing = true
  for _, out in pairs(self.outputs) do out:close() end
  if not self.tab or not vim.api.nvim_tabpage_is_valid(self.tab) then
    self:cleanup()
    return
  end
  if #vim.api.nvim_list_tabpages() == 1 then
    if self.spec.mergetool then
      vim.cmd(self:written() and "qa!" or "cquit")
    else
      local ok, err = pcall(vim.cmd, "qa")
      if not ok then notify(err, vim.log.levels.ERROR) end
    end
    return
  end
  local nr = vim.api.nvim_tabpage_get_number(self.tab)
  for win in pairs(self.wins) do
    if valid_win(win) then pcall(set_wo, win, "winfixbuf", false) end
  end
  pcall(vim.cmd, "tabclose! " .. nr)
  self:cleanup()
end

-- Hand the tab over to a session replacing this one: the session is closed
-- without closing its tab. Its windows are closed but one, emptied and
-- returned with the windows added by add_window (window → true); nil when
-- no window of the session is left.
function Session:release()
  self.closing = true
  pcall(vim.api.nvim_del_augroup_by_id, self.augroup)
  for _, out in pairs(self.outputs) do out:close() end
  local keep = self.panes[1] and valid_win(self.panes[1].win) and self.panes[1].win or nil
  for win in pairs(self.wins) do
    if valid_win(win) then
      pcall(set_wo, win, "winfixbuf", false)
      keep = keep or win
    end
  end
  local extra = {}
  for win in pairs(self.extra_wins or {}) do
    if valid_win(win) then extra[win] = true end
  end
  if keep then
    local buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].bufhidden = "wipe"
    vim.api.nvim_win_set_buf(keep, buf)
    for win in pairs(self.wins) do
      if win ~= keep and valid_win(win) then pcall(vim.api.nvim_win_close, win, true) end
    end
  end
  self:cleanup()
  return keep, extra
end

function Session:cleanup()
  if self.closed then return end
  self.closed = true
  M.list[self.id] = nil
  if M.by_key[self.key] == self then M.by_key[self.key] = nil end
  pcall(vim.api.nvim_del_augroup_by_id, self.augroup)
  for _, out in pairs(self.outputs) do out:close() end
  for buf in pairs(self.bufs) do
    if vim.api.nvim_buf_is_valid(buf) then pcall(vim.api.nvim_buf_delete, buf, { force = true }) end
  end
  if self.tree and self.tree.buf and vim.api.nvim_buf_is_valid(self.tree.buf) then
    pcall(vim.api.nvim_buf_delete, self.tree.buf, { force = true })
  end
end

function Session:owns_buf(buf)
  return self.bufs[buf] or (self.tree and self.tree.buf == buf)
end

-- ── tab guard ─────────────────────────────────────────────────────────────────

local function split_kind(tab, win)
  local layout = vim.fn.winlayout(vim.api.nvim_tabpage_get_number(tab))
  local function find(node, parent)
    if node[1] == "leaf" then return node[2] == win and parent or nil end
    for _, child in ipairs(node[2]) do
      local r = find(child, node[1])
      if r then return r end
    end
  end
  return find(layout, nil)
end

-- Move window win of a session tab to the last tab without session.
local function relocate(session, win)
  local buf = vim.api.nvim_win_get_buf(win)
  local cursor = vim.api.nvim_win_get_cursor(win)
  local kind = split_kind(session.tab, win)
  local target = M.last_tab
  if not (target and vim.api.nvim_tabpage_is_valid(target) and not M.by_tab(target)) then
    target = nil
  end
  local new
  if target then
    local split
    if kind == "row" then
      split = vim.o.splitright and "right" or "left"
    else
      split = vim.o.splitbelow and "below" or "above"
    end
    new = vim.api.nvim_open_win(buf, false, { split = split, win = vim.api.nvim_tabpage_get_win(target) })
  end
  pcall(vim.api.nvim_win_close, win, true)
  if not new then
    vim.cmd("$tabnew")
    local empty = vim.api.nvim_get_current_buf()
    new = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(new, buf)
    if empty ~= buf then pcall(vim.api.nvim_buf_delete, empty, {}) end
  end
  pcall(vim.api.nvim_win_set_cursor, new, cursor)
  vim.api.nvim_set_current_win(new)
end

local function check_new_window(win)
  if not valid_win(win) then return end
  if vim.api.nvim_win_get_config(win).relative ~= "" then return end
  local tab = vim.api.nvim_win_get_tabpage(win)
  local s = M.by_tab(tab)
  if not s or s.building or s.closing or s.wins[win] or (s.extra_wins and s.extra_wins[win]) then return end
  if s:owns_buf(vim.api.nvim_win_get_buf(win)) then
    pcall(vim.api.nvim_win_close, win, true)
    return
  end
  relocate(s, win)
end

function M.setup_guard()
  if M.guard then return end
  M.guard = vim.api.nvim_create_augroup("vdiff3_guard", { clear = true })
  vim.api.nvim_create_autocmd("WinNew", {
    group = M.guard,
    callback = function()
      local win = vim.api.nvim_get_current_win()
      vim.schedule(function() check_new_window(win) end)
    end,
  })
  vim.api.nvim_create_autocmd("TabEnter", {
    group = M.guard,
    callback = function()
      local tab = vim.api.nvim_get_current_tabpage()
      if not M.creating and not M.by_tab(tab) then M.last_tab = tab end
    end,
  })
end

M.Session = Session
return M
