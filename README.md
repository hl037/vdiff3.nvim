# vdiff3.nvim

Two- and three-way diff and merge of files and directories, after kdiff3.

- Aligned input panes (filler lines), changed characters highlighted by
  origin, original line numbers.
- Merge output in a plain editable buffer, block by block: choose sources
  with `<M-a>` `<M-b>` `<M-c>`, in any order and combination; the origin of
  each line is shown in the sign column.
- One tab per session; `:q` closes the whole session. Opening the same
  diff again switches to its tab.
- Directories: tree of the entries of every input with their status.
- git: conflicted files, `git mergetool`, diffs of revisions and ranges.
- The diff engine, [hyperdiff](#hyperdiff), is pure Lua on top of xdiff
  (`vim.text.diff()`).

Reference: `:help vdiff3`.

## Requirements

- Neovim ≥ 0.11 (`vim.text.diff()`, `winfixbuf`)
- [treeasy.nvim](https://github.com/hl037/treeasy.nvim) for directory sessions
- git for the git entry points

## Installation

```vim
Plug 'hl037/treeasy.nvim'
Plug 'hl037/vdiff3.nvim'
```

```lua
require("vdiff3").setup()  -- optional: defaults below
```

## Commands

| Command | Action |
|---|---|
| `:Vdiff3 [base] a b` | diff of files or directories, as `kdiff3 [base] a b` |
| `:Vdiff3 -o output [base] a b` | merge into `output` (a directory for directories) |
| `:Gitvdiff [git diff args]` | tree of the files of `git diff args`, as `git difftool --dir-diff` |
| `:Gitvmerge` | tree of the files of the merge in progress, with their status |

`:Gitvdiff` takes the arguments of `git diff`: none (index → working tree),
`--cached` (HEAD → index), `rev` (rev → working tree), `rev1 rev2`,
`rev1..rev2`, `rev1...rev2` (merge base → rev2), `-- paths`.

`:Gitvmerge` works during a merge, a rebase, a cherry-pick or a revert. Every
file touched by the operation is listed with its status:

| Sign | Status |
|---|---|
| `B` / `C` | changed on one side only (the letter of that side) |
| `≡` | same change on both sides |
| `+` | changed on both sides, merged by git |
| `!` | conflict |
| `✓` | conflict written without unresolved block |

The output of a file is the working tree file. Conflicted files take the
index stages as inputs, the other ones the base, `HEAD` and the incoming
commit.

Renames of either side are detected as git does (`git diff -M` from the
base). Both paths stay in the tree, each with a second line naming the other
one (`(related to C: helpers.lua)`), and both open the same merge: the base
at the old path, the renaming side at the new path, the other side at the old
path, written to the path where git put the result.

## Lua API

```lua
local v = require("vdiff3")

-- Inputs are sources, file / directory paths or buffer numbers.
v.diff({ base = "a.txt", ["local"] = "b.txt", remote = "c.txt" })
v.merge({ ["local"] = "dir1", remote = "dir2", output = "out" }, {
  on_written = function(session, output) end, -- after each :w
})

v.source.file(path, label?)
v.source.buffer(bufnr, label?)
v.source.lines(lines, { label = ?, path = ?, key = ? })
v.source.git_rev(repo, rev, path?, label?)    -- file or directory at a commit
v.source.git_stage(repo, n, path, label?)     -- index stage 1, 2 or 3

local g = require("vdiff3.git")
g.difftool(args, { repo = ? })           -- :Gitvdiff (default repo: the one of the cwd)
g.mergetree()                            -- :Gitvmerge
g.merge_conflict(path?)                  -- merge of one conflicted file (always three panes:
                                         -- without stage 1, the base is the file at the base
                                         -- revision of the operation, or empty)
g.diff_revs(rev1, rev2?, { path = ? })   -- rev2 nil: working tree
g.diff_range("main...feature", { path = ? })
g.mergetool()                            -- see below

v.current()                              -- session of the current tab
```

`v.diff`, `v.merge` and the `vdiff3.git` functions (`mergetool` excepted)
return the session, nil on error (an open session with the same inputs is
reused: its tab gets the focus). The file shown by a directory session can be
changed afterwards; paths are those of the tree, relative to the compared
directories (to the repository for git sessions), or absolute paths below one
of these directories:

```lua
local s = g.difftool({ "HEAD~1", "HEAD" })
s:paths()                 -- paths of the files of the tree
s:current_path()          -- path of the shown file, or nil
s:show_path("lua/x.lua")  -- show it and reveal it in the tree (false if absent)
s:show_path(vim.fn.expand("%:p"))  -- absolute path below an input directory
v.show("lua/x.lua")       -- same, in the session of the current tab
s:add_window(buf, { split = "right", size = 40 })
                          -- window along a side of the session tab, kept by
                          -- the tab guard; closing it leaves the session open
```

The opening functions (`v.diff`, `v.merge`, `g.difftool`, `g.diff_revs`,
`g.diff_range`, `g.merge_conflict`, `g.mergetree`) take `opts.session`: the
new session replaces that one in its tab instead of opening a new tab, and
keeps the windows added with `add_window`. When a session with the same inputs
is already open, the replaced one is closed and the open one gets the focus.

```lua
local s2 = g.difftool({ "HEAD~2", "HEAD~1" }, { session = s })
g.merge_conflict("a.txt", { session = s2 })
```

`base` is optional: without it, a merge makes every difference a conflict.

## Panes and letters

Inputs have a role (`base`, `local`, `remote`); the layout gives each role a
letter and a position. Letters name the panes, the origin signs of the output
and the choice actions: `<M-a>` acts on the pane lettered A whatever its role.

```lua
layout = {
  panes  = { { role = "base", letter = "A" }, { role = "local", letter = "B" }, { role = "remote", letter = "C" } },
  panes2 = { { role = "local", letter = "A" }, { role = "remote", letter = "B" } },  -- two inputs
}
```

Any order and any assignment of the letters A, B, C is accepted.

## Merge

The output is a plain buffer (`:w` writes the target). Each block of the diff
takes the lines of its choice:

- blocks changed on one side, or changed the same way on both, are resolved
  automatically; changes of neighboring lines are separate blocks;
- conflicts start unresolved: an empty line marked `?` with
  `<unresolved conflict>`;
- `<M-x>` toggles the source X in the current block; the order of the toggles
  is the order of the lines (`<M-c>` then `<M-b>` gives C's lines then B's);
  removing every source makes the block a conflict again;
- `<leader><M-x>` chooses X for every difference or for the unresolved
  conflicts (a popup asks);
- the block under the cursor is the current one, in every pane; its bracket
  (`┌│└`, `▶`) is shown in the sign column.

The sign column of the output shows the origin of each line (`A`, `B`, `C`),
`m` for a block edited by hand and `?` for an unresolved conflict. A block
without line (a source with no line chosen, or an unresolved conflict) is an
empty placeholder line with a virtual text: typing on it makes the block
edited, deleting it puts it back, and it is never written.

Editing the output freely makes the touched blocks edited (`m`); choosing a
source on an edited block asks before replacing the edit. Undo and redo
restore the choices together with the text.

`:w` with unresolved conflicts writes nothing and reports an error. `:q` in
any window of the session closes the whole tab without saving.

## Keys

All keys are local to the buffers of the session; each action accepts a key,
a list of keys, or `false`.

| Action | Default |
|---|---|
| `choose_a` / `choose_b` / `choose_c` | `<M-a>` / `<M-b>` / `<M-c>` |
| `choose_x_everywhere` | `<leader><M-a>` / `<leader><M-b>` / `<leader><M-c>` |
| `choose_x_unresolved`, `choose_x_unresolved_ws` | — |
| `auto_resolve` (automatic choice of the unedited one-sided blocks) | — |
| `next_conflict` / `prev_conflict` | `<C-j>` / `<C-k>` |
| `next_diff` / `prev_diff` | `<M-j>` / `<M-k>` |
| `next_unresolved` / `prev_unresolved`, `first_diff` / `last_diff` | — |
| `tree_toggle_equal` (directory tree) | `e` |

The winbar also has clickable buttons for the navigation and the choices.

## Session tab

A session lives in its own tab, which holds only its windows:

- the session windows have `winfixbuf`;
- a window opened in the tab by something else (`:split file`, `:help`,
  `:copen`, a plugin…) is moved to the last tab without session (a new tab
  when there is none); floating windows are left alone;
- closing a window of the session closes the session.

## Directories

When the inputs are directories, a tree (left or right) lists every entry of
every input with a status sign (`=` equal, `≠` different, `!` conflict, `?`
being compared) and the letters of the inputs holding it (`·` when missing).
`<CR>` or a click on a file shows it in the panes; the merge output of a file
is `output/<path>`, and each file keeps its merge state when switching files.

## git

- `:Gitvdiff` and `:Gitvmerge`: see [Commands](#commands). The panes are
  labeled from the operation in progress: merge (`HEAD (main)`,
  `MERGE_HEAD (feature)`), rebase, cherry-pick, revert. With
  `git.stage_on_write`, a file is staged after a `:w` without unresolved
  conflict.
- Mergetool:

  ```sh
  git config mergetool.vdiff3.cmd 'nvim -c "lua require(\"vdiff3.git\").mergetool()" "$BASE" "$LOCAL" "$REMOTE" "$MERGED"'
  git config mergetool.vdiff3.trustExitCode true
  git mergetool -t vdiff3
  ```

  Neovim exits with code 1 until the merge is written.

## Configuration

```lua
require("vdiff3").setup({
  layout = {
    panes = { … }, panes2 = { … },  -- see above
    tree          = "left",         -- "left" or "right"
    tree_width    = 35,
    output        = "below",        -- "below" or "above"
    output_height = 0.5,            -- fraction of the height or lines
  },
  diff = {
    algorithm        = "histogram", -- myers, minimal, patience, histogram
    indent_heuristic = true,
    ignore_whitespace = false, ignore_whitespace_change = false,
    ignore_whitespace_change_at_eol = false, ignore_blank_lines = false,
    linematch        = 60,          -- max size of hunks aligned line by line
    adjacent         = "merge",     -- "conflict": changes of neighboring lines conflict (git)
    reduce_conflicts = true,        -- lines common to both sides leave a conflict
  },
  inline = {
    granularity = "char",           -- "char" or "word"
    cleanup     = true,             -- semantic cleanup of the changed parts
    max_len     = 4000,             -- longer line pairs are changed as a whole
  },
  dim_ws_only = true,               -- changed parts of whitespace-only blocks use Vdiff3WsOnly
  keys = { … },                     -- see Keys
  tree = {
    hide_equal = false,
    icons = { dir_open = "▾ ", dir_closed = "▸ " }, -- prefixes of the directories
  },
  git  = { stage_on_write = false },
})
```

Highlight groups (`Vdiff3A`, `Vdiff3LineA`, `Vdiff3TextA`, … `Vdiff3TextBoth`,
`Vdiff3TextConflict`, `Vdiff3ConflictLine`, `Vdiff3Conflict`,
`Vdiff3ConflictSign`, `Vdiff3Filler`, `Vdiff3Manual`, `Vdiff3Current`,
`Vdiff3WsOnly`, `Vdiff3Tree*`) are defined with `default = true`.

In the input panes, only the changed characters are highlighted, by origin:
`Vdiff3Text<letter>` for a change of the pane of that letter (in the base
pane: the side that changed the characters), `Vdiff3TextBoth` for a change
common to local and remote, `Vdiff3TextConflict` for characters of the base
changed by both sides of a conflict. A changed empty line shows one
highlighted cell. A base line deleted by one side is highlighted whole in the
color of that side, unless the other side changes parts of it: the base then
shows these parts. The lines of conflicts have the `Vdiff3ConflictLine`
background. `Vdiff3Line<letter>` and `Vdiff3Conflict` color the lines
of the output.

## hyperdiff

`lua/hyperdiff/` is the diff engine, independent of vdiff3 and of any UI
(only Lua and `vim.text.diff()`):

```lua
local hd = require("hyperdiff")
hd.diff2(a, b, opts)        -- blocks equal / changed of two line arrays
hd.diff3(o, a, b, opts)     -- blocks equal / a / b / both / conflict, o the ancestor
hd.inline(s1, s2, opts)     -- changed byte ranges of two strings
hd.from_text(text)          -- { lines, eol, crlf, binary }
hd.to_text(input)
```

Each block has the ranges of every input (`{ start, count }`, contiguous and
covering the inputs), the aligned rows of its lines and a `ws_only` flag.
Line diffs come from xdiff; the three-way merge, the alignment, the token diff
(Myers), its semantic cleanup and the UTF-8 handling (combining marks, emoji
sequences and flags stay whole) are written in Lua.

## Tests

```sh
nvim -l tests/run.lua            # every test
nvim -l tests/run.lua hyperdiff  # files whose path contains "hyperdiff"
```

The hyperdiff tests check invariants on seeded random inputs (minimality of
Myers against a brute-force LCS, coverage of the inputs by the blocks and
rows, character boundaries of the inline ranges) and compare the three-way
merges with `git merge-file`.
