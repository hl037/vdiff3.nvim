-- git entry points: conflicted files, mergetool, diffs of revisions.

local source = require("vdiff3.source")
local config = require("vdiff3.config")

local M = {}

local function notify(msg, level)
  vim.notify("vdiff3: " .. msg, level or vim.log.levels.INFO)
end

local function git(repo, args)
  local out, err = source.git(repo, args)
  if out then return vim.trim(out) end
  return nil, err
end

-- Root of the repository holding path (a file or directory; default: cwd).
function M.root(path)
  local dir = path and vim.fn.fnamemodify(path, ":p") or vim.fn.getcwd()
  if vim.fn.isdirectory(dir) == 0 then dir = vim.fn.fnamemodify(dir, ":h") end
  return git(dir, { "rev-parse", "--show-toplevel" })
end

-- Path of path relative to the root of repo.
function M.relative(repo, path)
  local abs = vim.fn.fnamemodify(path, ":p"):gsub("/$", "")
  local real_root = vim.uv.fs_realpath(repo) or repo
  local real = vim.uv.fs_realpath(abs) or abs
  for _, r in ipairs({ repo, real_root }) do
    for _, p in ipairs({ abs, real }) do
      if p == r then return "" end
      if p:sub(1, #r + 1) == r .. "/" then return p:sub(#r + 2) end
    end
  end
  return nil
end

local function short(repo, rev)
  return git(repo, { "rev-parse", "--short", rev })
end

-- Name of a commit (branch, tag) or its short hash.
function M.name(repo, rev)
  local n = git(repo, { "name-rev", "--name-only", "--no-undefined", rev })
  if n and n ~= "" then return n end
  return short(repo, rev) or rev
end

function M.head_label(repo)
  local branch = git(repo, { "symbolic-ref", "--short", "-q", "HEAD" })
  if branch and branch ~= "" then return branch end
  return short(repo, "HEAD") or "HEAD"
end

local function read(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local s = vim.trim(f:read("*a"))
  f:close()
  return s
end

-- Operation in progress in repo, the labels of its three sides and the
-- revisions of the base and remote sides (local is HEAD):
-- { kind = "merge" | "cherry-pick" | "revert" | "rebase" | nil,
--   base, ["local"], remote,   labels
--   base_rev, remote_rev }     revisions (nil without operation)
function M.state(repo)
  local gd = git(repo, { "rev-parse", "--absolute-git-dir" })
  local head = M.head_label(repo)
  local st = { base = "base", ["local"] = "HEAD (" .. head .. ")", remote = "theirs" }
  if not gd then return st end
  local function exists(p) return vim.uv.fs_stat(gd .. "/" .. p) ~= nil end
  if exists("rebase-merge") or exists("rebase-apply") then
    local dir = exists("rebase-merge") and "rebase-merge" or "rebase-apply"
    local head_name = (read(gd .. "/" .. dir .. "/head-name") or ""):gsub("^refs/heads/", "")
    local onto = read(gd .. "/" .. dir .. "/onto")
    st.kind = "rebase"
    st["local"] = "HEAD (onto " .. (onto and M.name(repo, onto) or "?") .. ")"
    local replayed = exists("REBASE_HEAD") and short(repo, "REBASE_HEAD") or "?"
    st.remote = (head_name ~= "" and head_name or "rebased") .. " (" .. replayed .. ")"
    if exists("REBASE_HEAD") then
      st.base = "base (" .. (short(repo, "REBASE_HEAD^") or "?") .. ")"
      st.base_rev, st.remote_rev = "REBASE_HEAD^", "REBASE_HEAD"
    end
  elseif exists("MERGE_HEAD") then
    st.kind = "merge"
    st.remote = "MERGE_HEAD (" .. M.name(repo, "MERGE_HEAD") .. ")"
    local mb = git(repo, { "merge-base", "HEAD", "MERGE_HEAD" })
    if mb then st.base = "base (" .. mb:sub(1, 8) .. ")" end
    st.base_rev, st.remote_rev = mb, "MERGE_HEAD"
  elseif exists("CHERRY_PICK_HEAD") then
    st.kind = "cherry-pick"
    st.remote = "picked (" .. (short(repo, "CHERRY_PICK_HEAD") or "?") .. ")"
    st.base = "base (" .. (short(repo, "CHERRY_PICK_HEAD^") or "?") .. ")"
    st.base_rev, st.remote_rev = "CHERRY_PICK_HEAD^", "CHERRY_PICK_HEAD"
  elseif exists("REVERT_HEAD") then
    st.kind = "revert"
    st.remote = "revert of " .. (short(repo, "REVERT_HEAD") or "?")
    st.base = "reverted (" .. (short(repo, "REVERT_HEAD") or "?") .. ")"
    st.base_rev, st.remote_rev = "REVERT_HEAD", "REVERT_HEAD^"
  end
  return st
end

local function stage_after_write(repo, rel)
  return function(session, out)
    vim.cmd("checktime")
    if config.options.git.stage_on_write and session.merge and session.merge:unresolved_count() == 0 then
      local _, err = git(repo, { "add", "--", rel })
      if err then notify("git add failed: " .. err, vim.log.levels.ERROR)
      else notify("staged " .. rel) end
    end
  end
end

-- Merge session of the conflicted file path (default: current buffer):
-- index stages 1, 2, 3 as base, local, remote; the working tree file as
-- output. opts.session: session replaced by the new one in its tab.
function M.merge_conflict(path, opts)
  path = path and path ~= "" and path or vim.api.nvim_buf_get_name(0)
  if path == "" then return notify("no file", vim.log.levels.ERROR) end
  path = vim.fn.fnamemodify(path, ":p")
  local repo = M.root(path)
  if not repo then return notify("not in a git repository", vim.log.levels.ERROR) end
  local rel = M.relative(repo, path)
  local out = git(repo, { "ls-files", "-u", "--", rel })
  if not out or out == "" then return notify(rel .. " is not conflicted", vim.log.levels.WARN) end
  local stages = {}
  for line in out:gmatch("[^\n]+") do
    local n = line:match("^%d+ %x+ (%d)\t")
    if n then stages[tonumber(n)] = true end
  end
  local st = M.state(repo)
  for n in pairs(stages) do
    if not source.git_stage(repo, n, rel).read() then
      return notify(("cannot read stage %d of %s"):format(n, rel), vim.log.levels.ERROR)
    end
  end
  local function stage(n, label)
    if stages[n] then return source.git_stage(repo, n, rel, label) end
    return source.lines({}, { label = label .. " (deleted)", key = "none:" .. n .. ":" .. rel, missing = true })
  end
  -- Base without stage 1 (file added on both sides): the file at the base
  -- revision of the operation when it exists there, an empty base otherwise.
  local base
  if stages[1] then
    base = source.git_stage(repo, 1, rel, st.base)
  else
    local at_base = st.base_rev and source.git_rev(repo, st.base_rev, rel, st.base)
    if at_base and at_base.exists() then
      base = at_base
    else
      base = source.lines({}, { label = st.base .. " (none)", key = "none:1:" .. rel, missing = true })
    end
  end
  return require("vdiff3").merge({
    base     = base,
    ["local"] = stage(2, st["local"]),
    remote   = stage(3, st.remote),
    output   = path,
  }, { on_written = stage_after_write(repo, rel), session = opts and opts.session })
end

-- Entry point of git mergetool:
--   nvim -c "lua require('vdiff3.git').mergetool()" "$BASE" "$LOCAL" "$REMOTE" "$MERGED"
-- Exits with code 1 when the merge is not written.
function M.mergetool()
  local args = vim.fn.argv()
  if #args < 4 then return notify("mergetool needs $BASE $LOCAL $REMOTE $MERGED", vim.log.levels.ERROR) end
  local base, loc, rem, merged = args[1], args[2], args[3], args[4]
  local repo = M.root(merged) or vim.fn.getcwd()
  local st = M.state(repo)
  local name = vim.fn.fnamemodify(merged, ":t")
  local has_base = base ~= "" and vim.uv.fs_stat(base) ~= nil
  require("vdiff3").merge({
    base     = has_base and source.file(base, st.base .. " " .. name) or nil,
    ["local"] = source.file(loc, st["local"] .. " " .. name),
    remote   = source.file(rem, st.remote .. " " .. name),
    output   = merged,
  }, { mergetool = true })
  vim.cmd("silent! tabonly")
end

-- Changed paths between rev1 and rev2 (working tree when nil) under rel:
-- { status letter, old path, new path }.
local function name_status(repo, rev1, rev2, rel, renames)
  local args = { "diff", "--name-status", "-z", renames and "-M" or "--no-renames", rev1 }
  if rev2 then args[#args + 1] = rev2 end
  args[#args + 1] = "--"
  if rel and rel ~= "" then args[#args + 1] = rel end
  local out = source.git(repo, args)
  local res = {}
  if not out then return res end
  local fields = vim.split(out, "\0", { plain = true })
  local i = 1
  while i <= #fields and fields[i] ~= "" do
    local st = fields[i]
    if st:match("^[RC]") then
      res[#res + 1] = { st:sub(1, 1), fields[i + 1], fields[i + 2] }
      i = i + 3
    else
      res[#res + 1] = { st:sub(1, 1), fields[i + 1], fields[i + 1] }
      i = i + 2
    end
  end
  return res
end

-- Diff of revisions rev1 and rev2 (rev2 nil: the working tree), of the file
-- or directory opts.path (default: the whole repository). opts.session:
-- session replaced by the new one in its tab.
function M.diff_revs(rev1, rev2, opts)
  opts = opts or {}
  local repo = M.root(opts.path)
  if not repo then return notify("not in a git repository", vim.log.levels.ERROR) end
  local rel = opts.path and opts.path ~= "" and M.relative(repo, opts.path) or ""
  local label2 = rev2 or "working tree"
  local function side2(path)
    if rev2 then return source.git_rev(repo, rev2, path) end
    return source.file(repo .. (path ~= "" and ("/" .. path) or ""), label2)
  end
  local left = source.git_rev(repo, rev1, rel)
  local right = side2(rel)
  if rel ~= "" and not left.is_dir() and not right.is_dir() then
    return require("vdiff3").diff({ ["local"] = left, remote = right }, { session = opts.session })
  end
  local changes = {}
  for _, c in ipairs(name_status(repo, rev1, rev2, rel, true)) do
    local st, old, new = c[1], c[2], c[3]
    local strip = function(p) return rel ~= "" and p:sub(#rel + 2) or p end
    changes[#changes + 1] = {
      path    = strip(new),
      label   = old ~= new and (vim.fn.fnamemodify(old, ":t") .. " → " .. vim.fn.fnamemodify(new, ":t")) or nil,
      sources = {
        ["local"] = st ~= "A" and source.git_rev(repo, rev1, old) or nil,
        remote    = st ~= "D" and side2(new) or nil,
      },
      status  = "changed",
    }
  end
  if #changes == 0 then return notify("no difference") end
  return require("vdiff3.session").open({
    mode    = "diff",
    sources = { ["local"] = left, remote = right },
    changes = changes,
    title   = rev1 .. " → " .. label2,
    replace = opts.session,
  })
end

-- Three-way diff of a range "a...b": base = merge-base of a and b, local = a,
-- remote = b; of the file or directory opts.path. opts.session: session
-- replaced by the new one in its tab.
function M.diff_range(range, opts)
  opts = opts or {}
  local a, b = range:match("^(.-)%.%.%.(.+)$")
  if not a then return notify("expected a range a...b", vim.log.levels.ERROR) end
  if a == "" then a = "HEAD" end
  local repo = M.root(opts.path)
  if not repo then return notify("not in a git repository", vim.log.levels.ERROR) end
  local mb = git(repo, { "merge-base", a, b })
  if not mb then return notify("no merge base for " .. range, vim.log.levels.ERROR) end
  local rel = opts.path and opts.path ~= "" and M.relative(repo, opts.path) or ""
  local function src(rev, path, label) return source.git_rev(repo, rev, path, label) end
  local bl = "base (" .. mb:sub(1, 8) .. ")"
  local base, left, right = src(mb, rel, bl), src(a, rel), src(b, rel)
  if rel ~= "" and not left.is_dir() then
    return require("vdiff3").diff({ base = base, ["local"] = left, remote = right }, { session = opts.session })
  end
  local seen, changes = {}, {}
  for _, side in ipairs({ a, b }) do
    for _, c in ipairs(name_status(repo, mb, side, rel, false)) do
      local p = c[3]
      if not seen[p] then
        seen[p] = true
        local strip = rel ~= "" and p:sub(#rel + 2) or p
        changes[#changes + 1] = {
          path = strip,
          sources = { base = src(mb, p, bl), ["local"] = src(a, p), remote = src(b, p) },
        }
      end
    end
  end
  if #changes == 0 then return notify("no difference") end
  return require("vdiff3.session").open({
    mode    = "diff",
    sources = { base = base, ["local"] = left, remote = right },
    changes = changes,
    title   = range,
    replace = opts.session,
  })
end

-- ── difftool --dir-diff ───────────────────────────────────────────────────────

local ZERO = string.rep("0", 40)

-- Labels of the two sides of git diff args.
local function diff_labels(args)
  local revs, cached = {}, false
  for _, a in ipairs(args) do
    if a == "--" then break end
    if a == "--cached" or a == "--staged" then
      cached = true
    elseif a:sub(1, 1) ~= "-" then
      revs[#revs + 1] = a
    end
  end
  if #revs == 1 then
    local x, y = revs[1]:match("^(.-)%.%.%.(.*)$")
    if not x then x, y = revs[1]:match("^(.-)%.%.(.*)$") end
    if x then return x ~= "" and x or "HEAD", y ~= "" and y or "HEAD" end
  end
  if cached then return revs[1] or "HEAD", "index" end
  if #revs == 0 then return "index", "working tree" end
  if #revs == 1 then return revs[1], "working tree" end
  return revs[1], revs[2]
end

-- Changes of `git diff --raw` with args: { path, label, old, new, old_id,
-- new_id, status } (new_id nil: working tree file).
local function raw_changes(repo, args)
  local cmd = { "diff", "--raw", "-z", "--no-abbrev", "-M" }
  vim.list_extend(cmd, args)
  local out, err = source.git(repo, cmd)
  if not out then return nil, err end
  local fields = vim.split(out, "\0", { plain = true })
  local res = {}
  local i = 1
  while i <= #fields and fields[i] ~= "" do
    local meta = fields[i]
    local _, _, id1, id2, st = meta:match("^:(%d+) (%d+) (%x+) (%x+) (%a)")
    if not st then break end
    local old, new
    if st == "R" or st == "C" then
      old, new = fields[i + 1], fields[i + 2]
      i = i + 3
    else
      old, new = fields[i + 1], fields[i + 1]
      i = i + 2
    end
    if st ~= "U" then
      res[#res + 1] = {
        status = st, old = old, new = new,
        old_id = id1 ~= ZERO and id1 or false,
        new_id = id2 ~= ZERO and id2 or nil,
      }
    end
  end
  return res
end

-- Directory diff of `git diff args` (like git difftool --dir-diff): a tree of
-- the changed files, the left side and the right side of git diff, in the
-- repository opts.repo (default: the repository of the cwd). opts.session:
-- session replaced by the new one in its tab.
function M.difftool(args, opts)
  args = args or {}
  local repo = opts and opts.repo or M.root()
  if not repo then return notify("not in a git repository", vim.log.levels.ERROR) end
  local changes, err = raw_changes(repo, args)
  if not changes then return notify(err, vim.log.levels.ERROR) end
  if #changes == 0 then return notify("no difference") end
  local left_label, right_label = diff_labels(args)
  local entries = {}
  for _, c in ipairs(changes) do
    local left, right
    if c.old_id then left = source.git_blob(repo, c.old_id, c.old, left_label) end
    if c.status ~= "D" then
      if c.new_id then
        right = source.git_blob(repo, c.new_id, c.new, right_label)
      else
        right = source.file(repo .. "/" .. c.new, right_label)
      end
    end
    entries[#entries + 1] = {
      path    = c.new,
      label   = c.old ~= c.new and (vim.fn.fnamemodify(c.old, ":t") .. " → " .. vim.fn.fnamemodify(c.new, ":t")) or nil,
      sources = { ["local"] = left, remote = right },
      status  = "changed",
    }
  end
  local key = repo .. "|" .. table.concat(args, " ")
  return require("vdiff3.session").open({
    mode    = "diff",
    sources = {
      ["local"] = source.virtual_dir("left|" .. key, left_label, repo),
      remote    = source.virtual_dir("right|" .. key, right_label, repo),
    },
    changes = entries,
    title   = "git diff " .. table.concat(args, " "),
    replace = opts and opts.session,
  })
end

-- ── merge tree ────────────────────────────────────────────────────────────────

-- Status of a file merged by git from the object ids of its three sides:
-- "local", "remote", "both" (same change) or "merged" (both changed).
local function merged_status(base, loc, rem)
  if loc == rem then return "both" end
  if loc == base then return "remote" end
  if rem == base then return "local" end
  return "merged"
end

-- Merge session of the operation in progress (merge, rebase, cherry-pick,
-- revert): a tree of every file it touches, with its status (taken from one
-- side, same change, merged by git, conflict); the output is the working
-- tree. opts.session: session replaced by the new one in its tab.
function M.mergetree(opts)
  local repo = M.root()
  if not repo then return notify("not in a git repository", vim.log.levels.ERROR) end
  local st = M.state(repo)

  -- Unmerged files and their stages.
  local unmerged = {}
  for line in (git(repo, { "ls-files", "-u", "-z" }) or ""):gmatch("[^%z]+") do
    local n, path = line:match("^%d+ %x+ (%d)\t(.*)$")
    if path then
      unmerged[path] = unmerged[path] or {}
      unmerged[path][tonumber(n)] = true
    end
  end
  if not st.remote_rev and not next(unmerged) then
    return notify("no merge in progress", vim.log.levels.WARN)
  end

  local paths, seen = {}, {}
  local function add(p)
    if not seen[p] then seen[p] = true; paths[#paths + 1] = p end
  end
  for p in pairs(unmerged) do add(p) end
  local base_hash = st.base_rev and source.resolve_rev(repo, st.base_rev)
  local remote_hash = st.remote_rev and source.resolve_rev(repo, st.remote_rev)
  local head_hash = source.resolve_rev(repo, "HEAD")
  if base_hash and remote_hash then
    for _, side in ipairs({ head_hash, remote_hash }) do
      for _, c in ipairs(name_status(repo, base_hash, side, "", false)) do add(c[3]) end
    end
  end
  table.sort(paths)

  -- Renames of each side since the base: both paths of a rename map to
  -- { role, old, new }.
  local renames = {}
  local side_hash = { ["local"] = head_hash, remote = remote_hash }
  if base_hash and remote_hash then
    for _, role in ipairs({ "local", "remote" }) do
      for _, c in ipairs(name_status(repo, base_hash, side_hash[role], "", true)) do
        if c[1] == "R" then
          local r = { role = role, old = c[2], new = c[3] }
          renames[c[2]], renames[c[3]] = r, r
        end
      end
    end
  end

  local function stages_sources(p, stages)
    local function stage(n, label)
      if stages[n] then return source.git_stage(repo, n, p, label) end
      return source.lines({}, { label = label .. " (deleted)", key = "none:" .. n .. ":" .. p, missing = true })
    end
    return {
      base      = stages[1] and source.git_stage(repo, 1, p, st.base) or nil,
      ["local"] = stage(2, st["local"]),
      remote    = stage(3, st.remote),
    }
  end
  local function rev(hash, p, label)
    if not hash then return nil end
    local s = source.git_rev(repo, hash, p, label)
    return s.exists() and s or nil
  end
  local function id(s) return s and s.id() or false end
  local function exists(p) return vim.uv.fs_lstat(repo .. "/" .. p) ~= nil end

  local changes = {}
  for _, p in ipairs(paths) do
    local sources, status, output, related, group
    local r = renames[p]
    if r then
      -- Both paths of a rename show the same merge: base at the old path,
      -- the renaming side at the new path, the other side at either path.
      group = "rename:" .. r.old .. "\0" .. r.new
      related = { role = r.role, path = p == r.old and r.new or r.old }
      output = exists(r.new) and r.new or r.old
      if unmerged[r.new] then
        sources, status = stages_sources(r.new, unmerged[r.new]), "conflict"
      elseif unmerged[r.old] then
        sources, status = stages_sources(r.old, unmerged[r.old]), "conflict"
      else
        local other = r.role == "local" and "remote" or "local"
        local labels = { ["local"] = st["local"], remote = st.remote }
        sources = {
          base      = rev(base_hash, r.old, st.base),
          [r.role]  = rev(side_hash[r.role], r.new, labels[r.role]),
          [other]   = rev(side_hash[other], r.old, labels[other]) or rev(side_hash[other], r.new, labels[other]),
        }
        -- The rename is a change of its side: content changed by the other
        -- side means both sides changed the file.
        status = merged_status(id(sources.base), id(sources["local"]), id(sources.remote))
        if status == other then
          status = "merged"
        elseif status == "both" and id(sources.base) == id(sources["local"]) then
          status = r.role
        end
      end
    elseif unmerged[p] then
      sources, status = stages_sources(p, unmerged[p]), "conflict"
    else
      sources = {
        base      = rev(base_hash, p, st.base),
        ["local"] = rev(head_hash, p, st["local"]),
        remote    = rev(remote_hash, p, st.remote),
      }
      status = merged_status(id(sources.base), id(sources["local"]), id(sources.remote))
    end
    changes[#changes + 1] = {
      path = p, sources = sources, status = status,
      output = output, related = related, group = group,
    }
  end
  if #changes == 0 then return notify("no file to merge") end

  local key = repo .. "|" .. (st.kind or "unmerged") .. "|" .. (remote_hash or "")
  return require("vdiff3.session").open({
    mode    = "merge",
    sources = {
      base      = source.virtual_dir("base|" .. key, st.base, repo),
      ["local"] = source.virtual_dir("local|" .. key, st["local"], repo),
      remote    = source.virtual_dir("remote|" .. key, st.remote, repo),
    },
    changes = changes,
    output  = repo,
    replace = opts and opts.session,
    title   = (st.kind or "merge") .. ": " .. st["local"] .. " ← " .. st.remote,
    on_written = function(session, out)
      vim.cmd("checktime")
      local e = session.entry
      if e and session.merge and session.merge:unresolved_count() == 0 then
        e.status = "resolved"
        if e.group and session.tree then
          session.tree:each_file(function(f)
            if f.group == e.group then f.status = "resolved" end
          end)
        end
        if config.options.git.stage_on_write then
          local _, gerr = git(repo, { "add", "--", e.output or e.path })
          if gerr then notify("git add failed: " .. gerr, vim.log.levels.ERROR) end
        end
      end
    end,
  })
end

return M
