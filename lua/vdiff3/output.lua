-- Output buffer of a merge session.
--
-- The buffer is the concatenation of the blocks of the model, each made of
-- the lines of its choice (see vdiff3.merge) or of the lines typed in it. A
-- block without line holds one empty placeholder line, which carries the
-- signs and the virtual text of the block and is not written.
--   rows[i]     buffer lines of block i (placeholder included)
--   holder[i]   block i is a placeholder line
--   sizes[i]    real lines of block i (rows[i] - 1 for a placeholder)
--   origins[i]  role of each real line ("m" for an edited block)
-- Edits are mapped to blocks through rows; the merge state is saved per undo
-- sequence number and restored by undo / redo.

local hd = require("hyperdiff")

local Output = {}
Output.__index = Output

local M = {}

local NS = vim.api.nvim_create_namespace("vdiff3_output")

local function same(x, y)
  if #x ~= #y then return false end
  for i = 1, #x do
    if x[i] ~= y[i] then return false end
  end
  return true
end

-- session: owner session (current block, letters); target: path written by
-- :w; meta: { eol, crlf } of the written file.
function M.new(session, target, meta)
  local self = setmetatable({
    session   = session,
    merge     = session.merge,
    target    = target,
    meta      = meta or { eol = true, crlf = false },
    rows      = {},
    holder    = {},
    sizes     = {},
    origins   = {},
    snapshots = {},
    applying  = false,
    dirty     = {},
  }, Output)

  local buf = vim.api.nvim_create_buf(false, true)
  self.buf = buf
  vim.bo[buf].buftype   = "acwrite"
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].swapfile  = false
  vim.api.nvim_buf_set_name(buf, ("vdiff3://%d/output/%s"):format(session.id, vim.fn.fnamemodify(target, ":~:.")))
  local ft = vim.filetype.match({ filename = target })
  if ft then vim.bo[buf].filetype = ft end

  local lines = {}
  for i in ipairs(session.model.blocks) do
    vim.list_extend(lines, self:set_block(i))
  end
  -- The initial content is not undoable.
  local ul = vim.bo[buf].undolevels
  vim.bo[buf].undolevels = -1
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].undolevels = ul
  vim.bo[buf].modified = false

  self.last_seq = vim.fn.undotree(buf).seq_cur
  self:save_snapshot()

  vim.api.nvim_buf_attach(buf, false, {
    on_lines = function(_, _, _, first, last, new_last)
      if self.closed then return true end
      if self.applying then return end
      self:on_edit(first, last, new_last)
      if not self.pending then
        self.pending = true
        vim.schedule(function()
          self.pending = false
          if not self.closed and vim.api.nvim_buf_is_valid(buf) then self:after_change() end
        end)
      end
    end,
  })
  local group = vim.api.nvim_create_augroup("vdiff3_output_" .. buf, { clear = true })
  vim.api.nvim_create_autocmd("BufWriteCmd", {
    group = group, buffer = buf,
    callback = function() self:write() end,
  })
  self:decorate()
  return self
end

-- Bookkeeping of block i for the lines of its choice; returns the buffer
-- lines of the block.
function Output:set_block(i)
  local lines, origins = self.merge:choice_lines(i)
  self.origins[i] = origins
  self.sizes[i] = #lines
  if #lines == 0 then
    self.rows[i], self.holder[i] = 1, true
    return { "" }
  end
  self.rows[i], self.holder[i] = #lines, false
  return lines
end

-- 0-based buffer row of the start of block i.
function Output:start_row(i)
  local r = 0
  for k = 1, i - 1 do r = r + self.rows[k] end
  return r
end

-- Block holding buffer line lnum (1-based).
function Output:block_at_line(lnum)
  local r = 0
  for i, n in ipairs(self.rows) do
    if lnum > r and lnum <= r + n then return i end
    r = r + n
  end
  return #self.rows > 0 and #self.rows or nil
end

-- Buffer lines of block i.
function Output:buffer_lines(i)
  local s = self:start_row(i)
  if self.rows[i] == 0 then return {} end
  return vim.api.nvim_buf_get_lines(self.buf, s, s + self.rows[i], false)
end

-- ── edits ─────────────────────────────────────────────────────────────────────

-- Lines first..last-1 (0-based) replaced by first..new_last-1.
function Output:on_edit(first, last, new_last)
  local n = #self.rows
  if n == 0 then return end
  local touched = {}
  local r = 0
  for i = 1, n do
    local s, e = r, r + self.rows[i]
    if s < last and first < e then
      local ov = math.min(e, last) - math.max(s, first)
      touched[#touched + 1] = i
      self.rows[i] = self.rows[i] - ov
    end
    r = e
  end
  local target = touched[1]
  if not target then
    -- Pure insertion at row first: the current block when it ends or starts
    -- there, otherwise the block starting there (the last one at the end).
    local cands = {}
    r = 0
    for i = 1, n do
      local s, e = r, r + self.rows[i]
      if s == first or e == first then cands[#cands + 1] = i end
      r = e
    end
    for _, i in ipairs(cands) do
      if i == self.session.current then target = i end
    end
    target = target or cands[#cands] or n
    touched[1] = target
  end
  self.rows[target] = self.rows[target] + (new_last - first)
  for _, i in ipairs(touched) do self.dirty[i] = true end
end

-- After changes of the buffer (scheduled by on_lines): restore the state of
-- an undo / redo, or update the edited blocks and save the state.
function Output:after_change()
  local seq = vim.fn.undotree(self.buf).seq_cur
  if seq ~= self.last_seq and self.snapshots[seq] then
    self:restore_snapshot(self.snapshots[seq])
    self.dirty = {}
    self.last_seq = seq
  else
    local restore = {}
    for i in pairs(self.dirty) do
      if self:refresh_block(i) then restore[#restore + 1] = i end
    end
    self.dirty = {}
    -- Blocks left without line get their placeholder back, in the same undo
    -- step as the edit.
    table.sort(restore, function(x, y) return x > y end)
    -- A buffer emptied by a deletion keeps one line that no block holds: the
    -- first block to restore takes it.
    local held = 0
    for _, n in ipairs(self.rows) do held = held + n end
    if held == 0 and #restore > 0 and vim.api.nvim_buf_line_count(self.buf) == 1 then
      local first = table.remove(restore)
      self.rows[first], self.holder[first] = 1, true
    end
    for _, i in ipairs(restore) do
      local s = self:start_row(i)
      self.applying = true
      pcall(vim.cmd, "undojoin")
      vim.api.nvim_buf_set_lines(self.buf, s, s, false, { "" })
      self.applying = false
      self.rows[i], self.holder[i] = 1, true
    end
    self.last_seq = vim.fn.undotree(self.buf).seq_cur
    self:save_snapshot()
  end
  self:decorate()
  self.session:on_output_change()
end

-- Compare block i with the lines of its choice: edited or not. Returns true
-- when the block has no line left and needs its placeholder.
function Output:refresh_block(i)
  local st = self.merge.state[i]
  local text = self:buffer_lines(i)
  local gen, origins = self.merge:choice_lines(i)
  if #text == 0 then
    st.manual = #gen > 0
    self.sizes[i], self.origins[i] = 0, {}
    return true
  end
  -- An empty line is the placeholder of a block without choice line, or of an
  -- emptied block when it is the only line of the buffer (what remains of a
  -- deletion of every line).
  local alone = vim.api.nvim_buf_line_count(self.buf) == 1
  if #text == 1 and text[1] == "" and (#gen == 0 or alone) then
    st.manual = #gen > 0
    self.holder[i], self.sizes[i], self.origins[i] = true, 0, {}
    return false
  end
  self.holder[i] = false
  self.sizes[i] = #text
  if same(text, gen) then
    st.manual = false
    self.origins[i] = origins
  else
    st.manual = true
    local o = {}
    for k = 1, #text do o[k] = "m" end
    self.origins[i] = o
  end
  return false
end

function Output:save_snapshot()
  self.snapshots[vim.fn.undotree(self.buf).seq_cur] = {
    state   = self.merge:snapshot(),
    rows    = vim.deepcopy(self.rows),
    holder  = vim.deepcopy(self.holder),
    sizes   = vim.deepcopy(self.sizes),
    origins = vim.deepcopy(self.origins),
  }
end

function Output:restore_snapshot(snap)
  self.merge:restore(snap.state)
  self.rows    = vim.deepcopy(snap.rows)
  self.holder  = vim.deepcopy(snap.holder)
  self.sizes   = vim.deepcopy(snap.sizes)
  self.origins = vim.deepcopy(snap.origins)
end

-- Replace the lines of the blocks of changes ({ i → true }) by the lines of
-- their choice, as one undoable change.
function Output:apply(changes)
  local list = {}
  for i in pairs(changes) do list[#list + 1] = i end
  table.sort(list, function(x, y) return x > y end)
  self.applying = true
  local ok, err = pcall(function()
    for _, i in ipairs(list) do
      local s = self:start_row(i)
      local old = self.rows[i]
      vim.api.nvim_buf_set_lines(self.buf, s, s + old, false, self:set_block(i))
    end
  end)
  self.applying = false
  if not ok then error(err) end
  self.last_seq = vim.fn.undotree(self.buf).seq_cur
  self:save_snapshot()
  self:decorate()
end

-- ── decoration ────────────────────────────────────────────────────────────────

-- Sign of an output line: origin letter (or m / ?) and bracket of the
-- current block.
local function sign(s, block, origin, offset, count)
  local letter, hl = " ", "Vdiff3NoLine"
  if origin == "m" then
    letter, hl = "m", "Vdiff3Manual"
  elseif origin == "?" then
    letter, hl = "?", "Vdiff3ConflictSign"
  elseif origin and block.kind ~= "equal" then
    letter = s.letters[origin]
    hl = "Vdiff3" .. letter
  end
  local bracket = " "
  if s.current == block.index then
    hl = origin == "?" and hl or (letter == " " and "Vdiff3Current" or hl)
    if count == 1 then bracket = "▶"
    elseif offset == 1 then bracket = "┌"
    elseif offset == count then bracket = "└"
    else bracket = "│" end
  end
  return letter .. bracket, hl
end

function Output:decorate()
  local buf = self.buf
  if not vim.api.nvim_buf_is_valid(buf) then return end
  vim.api.nvim_buf_clear_namespace(buf, NS, 0, -1)
  local s = self.session
  local count = vim.api.nvim_buf_line_count(buf)
  local row = 0
  for i, block in ipairs(s.model.blocks) do
    local n = self.rows[i]
    if self.holder[i] then
      local unresolved = self.merge:is_unresolved(i)
      local text, hl
      if unresolved then
        text, hl = "<unresolved conflict>", "Vdiff3ConflictSign"
      elseif self.merge.state[i].manual then
        text, hl = "<no line>", "Vdiff3NoLine"
      else
        local letters = {}
        for _, role in ipairs(self.merge.state[i].choice) do letters[#letters + 1] = s.letters[role] end
        text, hl = "<no line from " .. table.concat(letters, ", ") .. ">", "Vdiff3NoLine"
      end
      local text_s, sign_hl = sign(s, block, unresolved and "?" or nil, 1, 1)
      if row < count then
        vim.api.nvim_buf_set_extmark(buf, NS, row, 0, {
          sign_text = text_s, sign_hl_group = sign_hl, priority = 100,
          virt_text = { { text, hl } }, virt_text_pos = "overlay",
          line_hl_group = unresolved and "Vdiff3Conflict" or nil,
        })
      end
    else
      for k = 1, n do
        local origin = self.origins[i][k]
        local text_s, sign_hl = sign(s, block, origin, k, n)
        local line_hl
        if origin ~= "m" and block.kind ~= "equal" and origin then
          line_hl = "Vdiff3Line" .. s.letters[origin]
        end
        if row + k - 1 < count then
          vim.api.nvim_buf_set_extmark(buf, NS, row + k - 1, 0, {
            sign_text = text_s, sign_hl_group = sign_hl, priority = 100,
            line_hl_group = line_hl,
          })
        end
      end
    end
    row = row + n
  end
end

-- ── write ─────────────────────────────────────────────────────────────────────

-- Lines of the merge: the buffer lines without the placeholders.
function Output:lines()
  local all = vim.api.nvim_buf_get_lines(self.buf, 0, -1, false)
  local out = {}
  local row = 0
  for i, n in ipairs(self.rows) do
    if not self.holder[i] then
      for k = 1, n do out[#out + 1] = all[row + k] end
    end
    row = row + n
  end
  return out
end

function Output:total()
  local n = 0
  for _, s in ipairs(self.sizes) do n = n + s end
  return n
end

function Output:write()
  local n = self.merge:unresolved_count()
  if n > 0 then
    vim.notify(("vdiff3: %d unresolved conflict(s), nothing written"):format(n), vim.log.levels.ERROR)
    return false
  end
  local lines = self:lines()
  local text = hd.to_text({ lines = lines, eol = self.meta.eol ~= false, crlf = self.meta.crlf })
  vim.fn.mkdir(vim.fn.fnamemodify(self.target, ":h"), "p")
  local f, err = io.open(self.target, "wb")
  if not f then
    vim.notify("vdiff3: cannot write " .. self.target .. ": " .. tostring(err), vim.log.levels.ERROR)
    return false
  end
  f:write(text)
  f:close()
  vim.bo[self.buf].modified = false
  self.written = true
  vim.notify(("vdiff3: written %s (%d lines)"):format(self.target, #lines), vim.log.levels.INFO)
  self.session:on_written(self)
  return true
end

function Output:close()
  self.closed = true
  if vim.api.nvim_buf_is_valid(self.buf) then
    vim.bo[self.buf].modified = false
  end
end

return M
