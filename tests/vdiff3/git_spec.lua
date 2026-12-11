local ui = require("helpers.ui")
local g  = require("vdiff3.git")

-- Run git in dir; fails the test on error.
local function git(dir, ...)
  local res = vim.system({ "git", "-C", dir, ... }, { text = true }):wait()
  return res.code, vim.trim(res.stdout or "")
end

-- Repository with a conflicted merge of feature into main:
--   src/a.txt  conflict (two / four changed on both sides)
--   b.txt      deleted on main
--   c.txt      added on feature
local function conflict_repo(name)
  local dir = ui.tmp .. "/" .. name
  vim.fn.delete(dir, "rf")
  vim.fn.mkdir(dir .. "/src", "p")
  git(dir, "init", "-q", "-b", "main")
  git(dir, "config", "user.email", "t@t")
  git(dir, "config", "user.name", "t")
  vim.fn.writefile({ "one", "two", "three", "four" }, dir .. "/src/a.txt")
  vim.fn.writefile({ "x" }, dir .. "/b.txt")
  git(dir, "add", ".")
  git(dir, "commit", "-qm", "init")
  git(dir, "checkout", "-qb", "feature")
  vim.fn.writefile({ "one", "TWO-f", "three", "four" }, dir .. "/src/a.txt")
  vim.fn.writefile({ "new" }, dir .. "/c.txt")
  git(dir, "add", ".")
  git(dir, "commit", "-qm", "feat")
  git(dir, "checkout", "-q", "main")
  vim.fn.writefile({ "one", "TWO-m", "three", "four!" }, dir .. "/src/a.txt")
  git(dir, "rm", "-q", "b.txt")
  git(dir, "commit", "-qam", "main")
  git(dir, "merge", "feature")
  return dir
end

local has_git = vim.fn.executable("git") == 1

describe("git state", function()
  if not has_git then return end

  it("labels the sides of a merge", function()
    local dir = conflict_repo("state")
    local st = g.state(dir)
    eq(st.kind, "merge")
    eq(st["local"], "HEAD (main)")
    eq(st.remote, "MERGE_HEAD (feature)")
    ok(st.base:match("^base %(%x+%)$"), st.base)
  end)

  it("labels the sides of a rebase", function()
    local dir = conflict_repo("rebase")
    git(dir, "merge", "--abort")
    git(dir, "checkout", "-q", "feature")
    git(dir, "rebase", "main")
    local st = g.state(dir)
    eq(st.kind, "rebase")
    eq(st["local"], "HEAD (onto main)")
    ok(st.remote:match("^feature %(%x+%)$"), st.remote)
    git(dir, "rebase", "--abort")
  end)

  it("labels the sides of a cherry-pick", function()
    local dir = conflict_repo("pick")
    git(dir, "merge", "--abort")
    git(dir, "cherry-pick", "feature")
    local st = g.state(dir)
    eq(st.kind, "cherry-pick")
    ok(st.remote:match("^picked %(%x+%)$"), st.remote)
  end)

  it("gives paths relative to the repository", function()
    local dir = conflict_repo("rel")
    eq(g.relative(dir, dir .. "/src/a.txt"), "src/a.txt")
    eq(g.relative(dir, dir), "")
    eq(g.relative(dir, "/elsewhere"), nil)
    eq(g.root(dir .. "/src/a.txt"), vim.uv.fs_realpath(dir))
  end)
end)

describe("git merge_conflict", function()
  if not has_git then return end

  it("merges the index stages into the working tree file", function()
    ui.reset()
    local dir = conflict_repo("conflict")
    local s = g.merge_conflict(dir .. "/src/a.txt")
    local labels, contents = {}, {}
    for _, p in ipairs(s.panes) do
      labels[p.role] = p.source.label
      contents[p.role] = s.model.inputs[p.role].lines
    end
    eq(labels["local"], "HEAD (main)")
    eq(labels.remote, "MERGE_HEAD (feature)")
    eq(contents.base, { "one", "two", "three", "four" })
    eq(contents["local"], { "one", "TWO-m", "three", "four!" })
    eq(contents.remote, { "one", "TWO-f", "three", "four" })
    eq(s.merge:unresolved_count(), 1)
    s:choose_scope("C", "unresolved")
    vim.api.nvim_set_current_win(s.output_win)
    vim.cmd("write")
    eq(vim.fn.readfile(dir .. "/src/a.txt"), { "one", "TWO-f", "three", "four!" })
    local _, status = git(dir, "status", "--short", "--", "src/a.txt")
    eq(status, "UU src/a.txt", "not staged by default")
  end)

  it("stages the file after the write with git.stage_on_write", function()
    ui.reset()
    require("vdiff3.config").setup({ git = { stage_on_write = true } })
    local dir = conflict_repo("stage")
    local s = g.merge_conflict(dir .. "/src/a.txt")
    s:choose_scope("B", "unresolved")
    vim.api.nvim_set_current_win(s.output_win)
    vim.cmd("write")
    local _, unmerged = git(dir, "ls-files", "-u", "--", "src/a.txt")
    eq(unmerged, "", "no longer conflicted in the index")
    local _, staged = git(dir, "show", ":0:src/a.txt")
    eq(staged, "one\nTWO-m\nthree\nfour!")
  end)

  it("reports a file without conflict", function()
    ui.reset()
    local dir = conflict_repo("noconflict")
    eq(g.merge_conflict(dir .. "/c.txt"), nil)
    eq(#vim.api.nvim_list_tabpages(), 1)
  end)

  it("uses an empty side for a deleted file", function()
    ui.reset()
    local dir = ui.tmp .. "/modify-delete"
    vim.fn.delete(dir, "rf")
    vim.fn.mkdir(dir, "p")
    git(dir, "init", "-q", "-b", "main")
    git(dir, "config", "user.email", "t@t")
    git(dir, "config", "user.name", "t")
    vim.fn.writefile({ "x" }, dir .. "/f")
    git(dir, "add", ".")
    git(dir, "commit", "-qm", "init")
    git(dir, "checkout", "-qb", "other")
    git(dir, "rm", "-q", "f")
    git(dir, "commit", "-qm", "rm")
    git(dir, "checkout", "-q", "main")
    vim.fn.writefile({ "y" }, dir .. "/f")
    git(dir, "commit", "-qam", "mod")
    git(dir, "merge", "other")
    local s = g.merge_conflict(dir .. "/f")
    eq(s.model.inputs.remote.lines, {})
    ok(s.panes[3].source.label:find("deleted", 1, true), s.panes[3].source.label)
  end)

  it("uses an empty base for a file added on both sides", function()
    ui.reset()
    local dir = ui.tmp .. "/add-add"
    vim.fn.delete(dir, "rf")
    vim.fn.mkdir(dir, "p")
    git(dir, "init", "-q", "-b", "main")
    git(dir, "config", "user.email", "t@t")
    git(dir, "config", "user.name", "t")
    vim.fn.writefile({ "z" }, dir .. "/z")
    git(dir, "add", ".")
    git(dir, "commit", "-qm", "init")
    git(dir, "checkout", "-qb", "other")
    vim.fn.writefile({ "hello world" }, dir .. "/n")
    git(dir, "add", ".")
    git(dir, "commit", "-qm", "other")
    git(dir, "checkout", "-q", "main")
    vim.fn.writefile({ "hello there" }, dir .. "/n")
    git(dir, "add", ".")
    git(dir, "commit", "-qm", "main")
    git(dir, "merge", "other")
    local s = g.merge_conflict(dir .. "/n")
    eq(#s.panes, 3)
    eq(s.model.inputs.base.lines, {})
    ok(s.panes[1].source.label:find("(none)", 1, true), s.panes[1].source.label)
  end)
end)

describe("git diffs", function()
  if not has_git then return end

  it("diffs two revisions as a tree of the changed files", function()
    ui.reset()
    local dir = conflict_repo("revs")
    git(dir, "merge", "--abort")
    vim.cmd("cd " .. dir)
    local s = g.diff_revs("main", "feature")
    ui.flush(100)
    local paths = {}
    local function rec(e)
      for _, c in ipairs(e.children or {}) do
        if c.is_dir then rec(c) else paths[#paths + 1] = c.path end
      end
    end
    rec(s.tree.root)
    table.sort(paths)
    eq(paths, { "b.txt", "c.txt", "src/a.txt" })
    s:show_entry(s.tree.root.children[1].children[1])
    eq(s.model.inputs["local"].lines, { "one", "TWO-m", "three", "four!" })
    eq(s.model.inputs.remote.lines, { "one", "TWO-f", "three", "four" })
    vim.cmd("cd -")
  end)

  it("diffs a revision and the working tree for a file", function()
    ui.reset()
    local dir = conflict_repo("worktree")
    git(dir, "merge", "--abort")
    vim.fn.writefile({ "changed" }, dir .. "/src/a.txt")
    local s = g.diff_revs("HEAD", nil, { path = dir .. "/src/a.txt" })
    eq(s.model.inputs.remote.lines, { "changed" })
    eq(s.tree, nil)
  end)

  it("diffs a range in three ways", function()
    ui.reset()
    local dir = conflict_repo("range")
    git(dir, "merge", "--abort")
    local s = g.diff_range("main...feature", { path = dir .. "/src/a.txt" })
    eq(s.model.inputs.base.lines, { "one", "two", "three", "four" })
    local kinds = {}
    for i, b in ipairs(s.model.blocks) do kinds[i] = b.kind end
    eq(kinds, { "equal", "conflict", "equal", "local" })
  end)
end)

describe("git mergetool", function()
  if not has_git then return end
  local function files(name)
    local d = ui.tmp .. "/" .. name
    vim.fn.mkdir(d, "p")
    vim.fn.writefile({ "a", "b" }, d .. "/B")
    vim.fn.writefile({ "a", "L" }, d .. "/L")
    vim.fn.writefile({ "a", "R" }, d .. "/R")
    vim.fn.writefile({ "markers" }, d .. "/M")
    return d, { d .. "/B", d .. "/L", d .. "/R", d .. "/M" }
  end
  local start = "lua require('vdiff3.git').mergetool()"

  it("exits with 1 on :q and :qa without write", function()
    local d, argv = files("mt1")
    eq(ui.nvim_exit({ start, "q" }, argv, d), 1)
    eq(ui.nvim_exit({ start, "qa" }, argv, d), 1)
    eq(vim.fn.readfile(d .. "/M"), { "markers" })
  end)

  it("exits with 0 after a write", function()
    local d, argv = files("mt2")
    local code = ui.nvim_exit({
      start,
      "lua local s = require('vdiff3').current(); s:choose_scope('C', 'unresolved'); vim.api.nvim_set_current_win(s.output_win)",
      "w", "q",
    }, argv, d)
    eq(code, 0)
    eq(vim.fn.readfile(d .. "/M"), { "a", "R" })
  end)

  it("exits with 1 when the write is refused", function()
    local d, argv = files("mt3")
    local code = ui.nvim_exit({
      start, "lua vim.api.nvim_set_current_win(require('vdiff3').current().output_win)", "silent! w", "q",
    }, argv, d)
    eq(code, 1)
  end)
end)

-- Status of the file entries of the tree of session s: path → status.
local function statuses(s)
  local out = {}
  local function rec(e)
    for _, c in ipairs(e.children or {}) do
      if c.is_dir then rec(c) else out[c.path] = c.status end
    end
  end
  rec(s.tree.root)
  return out
end

describe("git difftool", function()
  if not has_git then return end

  local function repo(name)
    local dir = conflict_repo(name)
    git(dir, "merge", "--abort")
    return dir
  end

  it("diffs the working tree against the index", function()
    ui.reset()
    local dir = repo("dt1")
    vim.fn.writefile({ "changed" }, dir .. "/src/a.txt")
    vim.cmd("cd " .. dir)
    local s = g.difftool({})
    eq(statuses(s), { ["src/a.txt"] = "changed" })
    eq(s.panes[1].source.label, "index")
    eq(s.panes[2].source.label, "working tree")
    s:show_entry(s.tree.root.children[1].children[1])
    eq(s.model.inputs["local"].lines, { "one", "TWO-m", "three", "four!" })
    eq(s.model.inputs.remote.lines, { "changed" })
    vim.cmd("cd -")
  end)

  it("diffs the index against HEAD with --cached", function()
    ui.reset()
    local dir = repo("dt2")
    vim.fn.writefile({ "staged" }, dir .. "/b2.txt")
    git(dir, "add", "b2.txt")
    vim.cmd("cd " .. dir)
    local s = g.difftool({ "--cached" })
    eq(statuses(s), { ["b2.txt"] = "changed" })
    s:show_entry(s.tree.root.children[1])
    eq(s.model.inputs["local"].lines, {})
    eq(s.model.inputs.remote.lines, { "staged" })
    eq(s.panes[2].source.label, "index")
    vim.cmd("cd -")
  end)

  it("diffs two revisions, ranges and paths", function()
    ui.reset()
    local dir = repo("dt3")
    vim.cmd("cd " .. dir)
    local s = g.difftool({ "main", "feature" })
    eq(statuses(s), { ["src/a.txt"] = "changed", ["b.txt"] = "changed", ["c.txt"] = "changed" })
    eq(s.panes[1].source.label, "main")
    ui.reset()
    vim.cmd("cd " .. dir)
    s = g.difftool({ "main...feature" })
    eq(statuses(s), { ["src/a.txt"] = "changed", ["c.txt"] = "changed" }, "from the merge base")
    eq(s.panes[2].source.label, "feature")
    ui.reset()
    vim.cmd("cd " .. dir)
    s = g.difftool({ "main", "feature", "--", "src" })
    eq(statuses(s), { ["src/a.txt"] = "changed" })
    vim.cmd("cd -")
  end)

  it("reports no difference", function()
    ui.reset()
    local dir = repo("dt4")
    vim.cmd("cd " .. dir)
    eq(g.difftool({}), nil)
    eq(#vim.api.nvim_list_tabpages(), 1)
    vim.cmd("cd -")
  end)
end)

describe("git mergetree", function()
  if not has_git then return end

  it("lists the files of the merge with their status", function()
    ui.reset()
    local dir = conflict_repo("mt")
    vim.cmd("cd " .. dir)
    local s = g.mergetree()
    eq(statuses(s), {
      ["src/a.txt"] = "conflict",
      ["b.txt"]     = "local",   -- deleted on main
      ["c.txt"]     = "remote",  -- added on feature
    })
    eq(s.letters["local"], "B")
    vim.cmd("cd -")
  end)

  it("marks a conflict resolved after the write", function()
    ui.reset()
    local dir = conflict_repo("mt2")
    vim.cmd("cd " .. dir)
    local s = g.mergetree()
    local entry = s.tree.root.children[1].children[1]
    eq(entry.path, "src/a.txt")
    s:show_entry(entry)
    eq(s.output.target, vim.uv.fs_realpath(dir) .. "/src/a.txt")
    s:choose_scope("C", "unresolved")
    vim.api.nvim_set_current_win(s.output_win)
    vim.cmd("write")
    eq(entry.status, "resolved")
    eq(vim.fn.readfile(dir .. "/src/a.txt"), { "one", "TWO-f", "three", "four!" })
    vim.cmd("cd -")
  end)

  it("reports the absence of merge", function()
    ui.reset()
    local dir = conflict_repo("mt3")
    git(dir, "merge", "--abort")
    vim.cmd("cd " .. dir)
    eq(g.mergetree(), nil)
    vim.cmd("cd -")
  end)
end)

describe(":Vdiff3 arguments", function()
  it("diffs two or three inputs and merges with -o", function()
    ui.reset()
    local t = ui.triple("cmd")
    local s = require("vdiff3").command({ t["local"], t.remote })
    eq(s.spec.mode, "diff")
    eq(s.spec.sources.base, nil)
    ui.reset()
    s = require("vdiff3").command({ t.base, t["local"], t.remote })
    eq(s.spec.sources.base.path, t.base)
    ui.reset()
    local out = ui.tmp .. "/cmd/out"
    s = require("vdiff3").command({ "-o", out, t.base, t["local"], t.remote })
    eq(s.spec.mode, "merge")
    eq(s.spec.output, out)
    ui.reset()
    eq(require("vdiff3").command({ t.base }), nil, "usage")
  end)
end)

describe("git mergetree renames", function()
  if not has_git then return end

  it("relates both paths of a rename and resolves their sources", function()
    ui.reset()
    local dir = ui.tmp .. "/rename"
    vim.fn.delete(dir, "rf")
    vim.fn.mkdir(dir, "p")
    git(dir, "init", "-q", "-b", "main")
    git(dir, "config", "user.email", "t@t")
    git(dir, "config", "user.name", "t")
    vim.fn.writefile({ "a", "b", "c", "d" }, dir .. "/util.lua")
    vim.fn.writefile({ "x" }, dir .. "/other.txt")
    git(dir, "add", ".")
    git(dir, "commit", "-qm", "init")
    git(dir, "checkout", "-qb", "feature")
    git(dir, "mv", "util.lua", "helpers.lua")
    vim.fn.writefile({ "y" }, dir .. "/other.txt")
    git(dir, "commit", "-qam", "rename")
    git(dir, "checkout", "-q", "main")
    vim.fn.writefile({ "a", "B", "c", "d" }, dir .. "/util.lua")
    vim.fn.writefile({ "z" }, dir .. "/other.txt")
    git(dir, "commit", "-qam", "change")
    git(dir, "merge", "feature")
    vim.cmd("cd " .. dir)
    local s = g.mergetree()
    local entries = {}
    s.tree:each_file(function(e) entries[e.path] = e end)
    eq(entries["util.lua"].status, "merged")
    eq(entries["helpers.lua"].status, "merged")
    eq(entries["util.lua"].related, { role = "remote", path = "helpers.lua" })
    eq(entries["helpers.lua"].related, { role = "remote", path = "util.lua" })
    eq(entries["other.txt"].status, "conflict")
    ui.flush(100)
    local lines = ui.lines(s.tree.buf)
    ok(vim.tbl_contains(lines, "        (related to C: helpers.lua) "), vim.inspect(lines))

    s:show_entry(entries["util.lua"])
    eq(s.model.inputs.base.lines, { "a", "b", "c", "d" })
    eq(s.model.inputs["local"].lines, { "a", "B", "c", "d" })
    eq(s.model.inputs.remote.lines, { "a", "b", "c", "d" })
    eq(s.output.target, vim.uv.fs_realpath(dir) .. "/helpers.lua")
    eq(s.output:lines(), vim.fn.readfile(dir .. "/helpers.lua"), "same merge as git")
    local first = s.output
    s:show_entry(entries["helpers.lua"])
    ok(s.output == first, "both paths share the merge")
    vim.cmd("cd -")
  end)
end)
