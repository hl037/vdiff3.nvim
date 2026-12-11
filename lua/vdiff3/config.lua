-- vdiff3 configuration.

local M = {}

M.defaults = {
  layout = {
    -- Input panes of three-way sessions, in display order. Letters name the
    -- panes, the origin column of the output and the choice actions.
    panes = {
      { role = "base",   letter = "A" },
      { role = "local",  letter = "B" },
      { role = "remote", letter = "C" },
    },
    -- Input panes of two-way sessions.
    panes2 = {
      { role = "local",  letter = "A" },
      { role = "remote", letter = "B" },
    },
    tree          = "left",  -- "left" or "right"
    tree_width    = 35,
    output        = "below", -- "below" or "above"
    output_height = 0.5,     -- fraction of the height (< 1) or number of lines
  },

  -- Line diff (see hyperdiff.lines.defaults and hyperdiff.diff3.defaults).
  diff = {
    algorithm        = "histogram",
    indent_heuristic = true,
    ignore_whitespace               = false,
    ignore_whitespace_change        = false,
    ignore_whitespace_change_at_eol = false,
    ignore_blank_lines              = false,
    linematch        = 60,
    adjacent         = "merge",
    reduce_conflicts = true,
  },

  -- Changed parts of paired lines (see hyperdiff.inline.defaults).
  inline = {
    granularity = "char",
    cleanup     = true,
    max_len     = 4000,
  },

  -- Changed parts of whitespace-only blocks use the Vdiff3WsOnly highlight.
  dim_ws_only = true,

  -- Keys of the session buffers: a key, a list of keys, or false. The
  -- choice actions are named after the letters of the panes.
  keys = {
    choose_a = "<M-a>", choose_b = "<M-b>", choose_c = "<M-c>",
    choose_a_everywhere = "<leader><M-a>",
    choose_b_everywhere = "<leader><M-b>",
    choose_c_everywhere = "<leader><M-c>",
    choose_a_unresolved = false, choose_b_unresolved = false, choose_c_unresolved = false,
    choose_a_unresolved_ws = false, choose_b_unresolved_ws = false, choose_c_unresolved_ws = false,
    auto_resolve    = false,
    next_conflict   = "<C-j>",
    prev_conflict   = "<C-k>",
    next_diff       = "<M-j>",
    prev_diff       = "<M-k>",
    next_unresolved = false,
    prev_unresolved = false,
    first_diff      = false,
    last_diff       = false,
    -- Directory tree.
    tree_toggle_equal = "e",
  },

  tree = {
    hide_equal = false,
    -- Prefixes of the directory names, by fold state.
    icons = { dir_open = "▾ ", dir_closed = "▸ " },
  },

  git = {
    -- git add the file after a :w without unresolved conflicts
    -- (vdiff3.git.merge_conflict and vdiff3.git.mergetree sessions).
    stage_on_write = false,
  },
}

M.options = vim.deepcopy(M.defaults)

function M.setup(opts)
  M.options = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
  -- Lists replace the defaults instead of being merged index by index.
  if opts and opts.layout then
    if opts.layout.panes then M.options.layout.panes = opts.layout.panes end
    if opts.layout.panes2 then M.options.layout.panes2 = opts.layout.panes2 end
  end
  M.validate(M.options)
  return M.options
end

-- Checks the pane layout: each role at most once, distinct letters among A,
-- B and C.
function M.validate(o)
  for _, key in ipairs({ "panes", "panes2" }) do
    local roles, letters = {}, {}
    for _, p in ipairs(o.layout[key]) do
      if roles[p.role] then error(("vdiff3: layout.%s: role %s twice"):format(key, p.role)) end
      if letters[p.letter] then error(("vdiff3: layout.%s: letter %s twice"):format(key, p.letter)) end
      if p.role ~= "base" and p.role ~= "local" and p.role ~= "remote" then
        error(("vdiff3: layout.%s: unknown role %s"):format(key, tostring(p.role)))
      end
      if p.letter ~= "A" and p.letter ~= "B" and p.letter ~= "C" then
        error(("vdiff3: layout.%s: letter %s is not A, B or C"):format(key, tostring(p.letter)))
      end
      roles[p.role], letters[p.letter] = true, true
    end
  end
end

-- Panes of a session with the given roles ({ base = true, ["local"] = true, … }).
function M.panes_for(roles)
  local o = M.options
  local list = roles.base and o.layout.panes or o.layout.panes2
  local out = {}
  for _, p in ipairs(list) do
    if roles[p.role] then out[#out + 1] = { role = p.role, letter = p.letter } end
  end
  return out
end

return M
