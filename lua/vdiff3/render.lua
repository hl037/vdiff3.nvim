-- Rendering of the input panes: display buffers (lines and filler lines),
-- highlights, status column and winbar.

local model_m = require("vdiff3.model")
local config  = require("vdiff3.config")

local M = {}

local NS = vim.api.nvim_create_namespace("vdiff3_pane")

local FILLER = string.rep("╱", 400)

-- Lines of the pane of role: one per display row, "" on filler rows.
function M.pane_lines(model, role)
  local out = {}
  local lines = model.inputs[role].lines
  for r, e in ipairs(model.rows) do
    local l = model.blocks[e.block].rows[e.row][role]
    out[r] = l and lines[l] or ""
  end
  return out
end

-- Fill the buffer of pane p ({ role, letter, buf }) for model.
function M.fill_pane(session, p)
  local model = session.model
  local buf = p.buf
  vim.bo[buf].modifiable = true
  if model.binary then
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "binary file" })
  else
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, M.pane_lines(model, p.role))
  end
  vim.bo[buf].modifiable = false
  vim.bo[buf].modified = false
  M.decorate_pane(session, p)
end

-- Highlight group of the changed parts with origin src (see model.spans).
local function span_hl(session, src)
  if src == "both" then return "Vdiff3TextBoth" end
  if src == "conflict" then return "Vdiff3TextConflict" end
  for _, q in ipairs(session.panes) do
    if q.role == src then return "Vdiff3Text" .. q.letter end
  end
  return "Vdiff3TextBoth"
end

-- Highlights of the pane: changed parts of the lines, colored by origin,
-- background of the conflict lines, and filler lines.
function M.decorate_pane(session, p)
  local model, buf, role = session.model, p.buf, p.role
  vim.api.nvim_buf_clear_namespace(buf, NS, 0, -1)
  if model.binary then return end
  local opts = config.options
  for _, block in ipairs(model.blocks) do
    local spans = block.kind ~= "equal" and model_m.spans(model, block, opts.inline) or {}
    local dim = block.ws_only and opts.dim_ws_only
    local conflict = model_m.is_conflict(block)
    for r, row in ipairs(block.rows) do
      local lnum = block.first + r - 2 -- 0-based buffer row
      if conflict then
        -- A range highlight (not line_hl_group, drawn over every other
        -- highlight of the line) below the changed parts.
        vim.api.nvim_buf_set_extmark(buf, NS, lnum, 0, {
          end_row = lnum + 1, end_col = 0, hl_group = "Vdiff3ConflictLine", hl_eol = true, priority = 10,
        })
      end
      if not row[role] then
        vim.api.nvim_buf_set_extmark(buf, NS, lnum, 0, {
          virt_text = { { FILLER, "Vdiff3Filler" } }, virt_text_pos = "overlay", priority = 5,
        })
      else
        for _, sp in ipairs(spans[r] and spans[r][role] or {}) do
          local hl = dim and "Vdiff3WsOnly" or span_hl(session, sp[3])
          if sp[1] == sp[2] then
            vim.api.nvim_buf_set_extmark(buf, NS, lnum, 0, {
              virt_text = { { " ", hl } }, virt_text_pos = "overlay", priority = 20,
            })
          else
            vim.api.nvim_buf_set_extmark(buf, NS, lnum, sp[1], {
              end_col = sp[2], hl_group = hl, priority = 20,
            })
          end
        end
      end
    end
  end
end

-- ── signs and line numbers ───────────────────────────────────────────────────

local NS_SIGN = vim.api.nvim_create_namespace("vdiff3_pane_signs")

-- Signs of the pane: bracket of the current block, bar of the conflicts
-- (unresolved ones in a merge).
function M.pane_signs(session, p)
  local model, buf = session.model, p.buf
  if not vim.api.nvim_buf_is_valid(buf) then return end
  vim.api.nvim_buf_clear_namespace(buf, NS_SIGN, 0, -1)
  if not model or model.binary then return end
  for _, block in ipairs(model.blocks) do
    local current = session.current == block.index
    local conflict = model_m.is_conflict(block)
      and (not session.merge or session.merge:is_unresolved(block.index))
    if current or conflict then
      for r = 1, block.nrows do
        local text, hl
        if current then
          hl = "Vdiff3Current"
          if block.nrows == 1 then text = "▶"
          elseif r == 1 then text = "┌"
          elseif r == block.nrows then text = "└"
          else text = "│" end
        else
          text, hl = "▍", "Vdiff3ConflictSign"
        end
        vim.api.nvim_buf_set_extmark(buf, NS_SIGN, block.first + r - 2, 0, {
          sign_text = text, sign_hl_group = hl, priority = 100,
        })
      end
    end
  end
end

-- Original line number of display row lnum in pane p.
function M.pane_lnum(session, p, lnum, virtnum)
  local model = session.model
  local width = p.numberwidth or 3
  if virtnum ~= 0 or not model or model.binary then return string.rep(" ", width) end
  local e = model.rows[lnum]
  local l = e and model.blocks[e.block].rows[e.row][p.role]
  local num = l and tostring(l) or ""
  return "%#Vdiff3LineNr#" .. string.rep(" ", width - #num) .. num .. "%*"
end

-- While 'statuscolumn' is evaluated, the current window is the drawn one.
function _G.Vdiff3Lnum()
  local win = vim.api.nvim_get_current_win()
  local s = require("vdiff3.session").by_win(win)
  if not s then return "" end
  for _, p in ipairs(s.panes) do
    if p.win == win then return M.pane_lnum(s, p, vim.v.lnum, vim.v.virtnum) end
  end
  return ""
end

M.STATUSCOLUMN = "%s%{%v:lua.Vdiff3Lnum()%} "

-- ── winbar ────────────────────────────────────────────────────────────────────

local actions = {}
local next_action = 1

-- Clickable winbar item calling fn.
function M.button(label, fn, hl)
  local id = next_action
  next_action = next_action + 1
  actions[id] = fn
  return ("%%#%s#%%%d@v:lua.Vdiff3Click@%s%%X%%*"):format(hl or "Vdiff3Button", id, label)
end

function _G.Vdiff3Click(id)
  local fn = actions[id]
  if fn then fn() end
end

local function escape(s) return (s:gsub("%%", "%%%%")) end

function M.pane_winbar(session, p)
  local src = p.source
  local path = src.path ~= "" and src.path or ""
  if src.repo and path ~= "" then path = path end
  local s = ("%%#Vdiff3%s# %s %%* %%#Vdiff3Label#%s%%* %%#Vdiff3Path#%s%%*"):format(
    p.letter, p.letter, escape(src.label or ""), escape(vim.fn.fnamemodify(path, ":~:.")))
  if not src.exists() then s = s .. " %#Vdiff3Path#(missing)%*" end
  return s
end

function M.output_winbar(session)
  local out = session.output
  local n = session.merge:unresolved_count()
  local state = n > 0 and ("%#Vdiff3Unresolved#" .. n .. " unresolved%*") or "%#Vdiff3Resolved#resolved%*"
  local mod = vim.bo[out.buf].modified and " [+]" or ""
  local left = (" %%#Vdiff3Label#Output%%* %%#Vdiff3Path#%s%%*%s  %s"):format(
    escape(vim.fn.fnamemodify(out.target, ":~:.")), mod, state)
  return left .. "%=" .. session:buttons()
end

return M
