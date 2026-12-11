-- Sources: what a pane shows.
--
-- source = {
--   kind   = "file" | "buffer" | "lines" | "git_rev" | "git_stage",
--   key    = identity used by the session registry,
--   label  = short name shown in the winbar,
--   path   = path shown in the winbar and used for the filetype,
--   read() → input (see hyperdiff.lines.from_text), or nil and a message,
--   exists() → boolean,
--   is_dir() → boolean,
--   list() → { name → "file" | "dir" | "link" } (directories),
--   child(name) → source of the entry name (directories),
--   id(name) → object id of the entry when known without reading it (git),
-- }

local hd = require("hyperdiff")

local uv = vim.uv or vim.loop

local M = {}

local function abs(path)
  local p = vim.fn.fnamemodify(path, ":p")
  if #p > 1 then p = p:gsub("/$", "") end
  return p
end

local function read_file(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local text = f:read("*a")
  f:close()
  return text
end

local function join(dir, name)
  if dir == "" then return name end
  return dir .. "/" .. name
end

-- ── file ──────────────────────────────────────────────────────────────────────

function M.file(path, label)
  path = abs(path)
  local self = {
    kind  = "file",
    key   = "file:" .. path,
    path  = path,
    label = label or vim.fn.fnamemodify(path, ":t"),
  }
  function self.exists() return uv.fs_stat(path) ~= nil end
  function self.is_dir()
    local st = uv.fs_stat(path)
    return st ~= nil and st.type == "directory"
  end
  function self.read()
    local text = read_file(path)
    if not text then return nil, "cannot read " .. path end
    return hd.from_text(text)
  end
  function self.list()
    local out = {}
    for name, typ in vim.fs.dir(path) do
      if typ == "link" then
        local st = uv.fs_stat(join(path, name))
        typ = st and st.type == "directory" and "dir" or "file"
      elseif typ == "directory" then
        typ = "dir"
      else
        typ = "file"
      end
      out[name] = typ
    end
    return out
  end
  function self.child(name) return M.file(join(path, name), name) end
  function self.id() return nil end
  function self.size()
    local st = uv.fs_stat(path)
    return st and st.size
  end
  return self
end

-- ── buffer ────────────────────────────────────────────────────────────────────

function M.buffer(buf, label)
  if buf == 0 then buf = vim.api.nvim_get_current_buf() end
  local name = vim.api.nvim_buf_get_name(buf)
  local self = {
    kind  = "buffer",
    key   = "buffer:" .. buf,
    path  = name,
    buf   = buf,
    label = label or (name ~= "" and vim.fn.fnamemodify(name, ":t") or ("buffer " .. buf)),
  }
  function self.exists() return vim.api.nvim_buf_is_valid(buf) end
  function self.is_dir() return false end
  function self.read()
    if not vim.api.nvim_buf_is_valid(buf) then return nil, "invalid buffer " .. buf end
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    -- A buffer always has a line: an unmodified buffer of an empty file has
    -- none.
    if #lines == 1 and lines[1] == "" and not vim.bo[buf].modified
    and name ~= "" and vim.fn.getfsize(name) == 0 then
      lines = {}
    end
    local input = hd.from_lines(lines, vim.bo[buf].eol or vim.bo[buf].fixeol)
    input.crlf = vim.bo[buf].fileformat == "dos"
    return input
  end
  function self.list() return {} end
  function self.child() return nil end
  function self.id() return nil end
  return self
end

-- ── lines ─────────────────────────────────────────────────────────────────────

-- Source holding the given lines. opts: label, path, key, missing (the
-- source stands for a file that does not exist: exists() is false).
function M.lines(lines, opts)
  opts = opts or {}
  local self = {
    kind  = "lines",
    key   = opts.key or ("lines:" .. tostring(lines)),
    path  = opts.path or "",
    label = opts.label or "text",
  }
  function self.exists() return not opts.missing end
  function self.is_dir() return false end
  function self.read() return hd.from_lines(vim.deepcopy(lines), opts.eol ~= false) end
  function self.list() return {} end
  function self.child() return nil end
  function self.id() return nil end
  return self
end

-- ── git ───────────────────────────────────────────────────────────────────────

local function git(repo, args, binary)
  local cmd = { "git", "-C", repo }
  vim.list_extend(cmd, args)
  local res = vim.system(cmd, { text = not binary }):wait()
  if res.code ~= 0 then return nil, vim.trim(res.stderr or "") end
  return res.stdout
end
M.git = git

-- Hash of the commit rev in repo, or nil and a message.
function M.resolve_rev(repo, rev)
  local out, err = git(repo, { "rev-parse", "--verify", "--quiet", rev .. "^{commit}" })
  if not out then return nil, err ~= "" and err or ("unknown revision " .. rev) end
  return vim.trim(out)
end

-- Entries of tree object spec (rev:path) in repo: name → { type, id }.
local function ls_tree(repo, spec)
  local out = git(repo, { "ls-tree", "-z", spec })
  local entries = {}
  if not out then return entries end
  for rec in out:gmatch("[^%z]+") do
    local mode, typ, id, name = rec:match("^(%d+) (%w+) (%x+)\t(.*)$")
    if name then
      if typ == "tree" then
        entries[name] = { type = "dir", id = id }
      elseif typ == "blob" then
        entries[name] = { type = mode == "120000" and "link" or "file", id = id }
      end
    end
  end
  return entries
end

local function object_source(repo, spec_prefix, key_prefix, path, label, short)
  local self = {
    kind  = "git",
    key   = key_prefix .. ":" .. repo .. ":" .. path,
    path  = path,
    repo  = repo,
    label = label,
  }
  local spec = spec_prefix .. path
  local cache
  local function info()
    if cache == nil then
      if path == "" then
        cache = { type = "dir" }
      else
        local parent = path:match("^(.*)/[^/]*$") or ""
        local name = path:match("([^/]*)$")
        cache = ls_tree(repo, spec_prefix .. (parent == "" and "" or parent .. "/"))[name] or false
      end
    end
    return cache
  end
  function self.exists() return info() ~= false end
  function self.is_dir() return info() and info().type == "dir" or false end
  function self.read()
    local out, err = git(repo, { "show", spec }, true)
    if not out then return nil, err end
    return hd.from_text(out)
  end
  local entries
  function self.list()
    entries = entries or ls_tree(repo, spec .. (path == "" and "" or "/"))
    local out = {}
    for name, e in pairs(entries) do out[name] = e.type == "dir" and "dir" or "file" end
    return out
  end
  function self.id(name)
    if name then
      entries = entries or ls_tree(repo, spec .. (path == "" and "" or "/"))
      return entries[name] and entries[name].id
    end
    return info() and info().id
  end
  function self.child(name)
    return object_source(repo, spec_prefix, key_prefix, join(path, name), name, short)
  end
  self.short = short
  return self
end

-- File or directory path (relative to the repository root, "" for the root)
-- at commit rev of repo.
function M.git_rev(repo, rev, path, label)
  repo = abs(repo)
  local hash, err = M.resolve_rev(repo, rev)
  if not hash then error("vdiff3: " .. err) end
  local short = hash:sub(1, 8)
  return object_source(repo, hash .. ":", "git:" .. hash, path or "",
    label or (rev .. " (" .. short .. ")"), short)
end

-- Index stage n (1 base, 2 ours, 3 theirs) of the file path in repo.
function M.git_stage(repo, n, path, label)
  repo = abs(repo)
  local spec = ":" .. n .. ":" .. path
  local self = object_source(repo, ":" .. n .. ":", "stage:" .. n, path, label or (":" .. n .. ":"), nil)
  local id
  function self.id()
    if id == nil then id = git(repo, { "rev-parse", "--verify", "--quiet", spec }) or false end
    return id and vim.trim(id) or nil
  end
  function self.exists() return self.id() ~= nil end
  function self.is_dir() return false end
  return self
end

-- Blob id of repo (a file whose content is known by its object id).
function M.git_blob(repo, id, path, label)
  repo = abs(repo)
  local self = {
    kind  = "git",
    key   = "blob:" .. id .. ":" .. path,
    path  = path,
    repo  = repo,
    label = label or id:sub(1, 8),
  }
  function self.exists() return true end
  function self.is_dir() return false end
  function self.read()
    local out, err = git(repo, { "cat-file", "blob", id }, true)
    if not out then return nil, err end
    return hd.from_text(out)
  end
  function self.list() return {} end
  function self.child() return nil end
  function self.id() return id end
  return self
end

-- Directory without listing: the root of a session whose entries are given
-- as a list of changes. key identifies the session parameters.
function M.virtual_dir(key, label, path)
  local self = { kind = "virtual", key = "virtual:" .. key, path = path or "", label = label }
  function self.exists() return true end
  function self.is_dir() return true end
  function self.read() return nil, "directory" end
  function self.list() return {} end
  function self.child() return nil end
  function self.id() return nil end
  return self
end

-- ── normalization ─────────────────────────────────────────────────────────────

-- Source of x: a source, a file path, or a buffer number.
function M.of(x)
  if type(x) == "table" then return x end
  if type(x) == "number" then return M.buffer(x) end
  if type(x) == "string" then return M.file(x) end
  error("vdiff3: invalid source " .. vim.inspect(x))
end

return M
