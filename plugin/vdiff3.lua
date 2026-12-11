-- Commands of vdiff3. Each command calls one function of the Lua API.

if vim.g.loaded_vdiff3 then return end
vim.g.loaded_vdiff3 = true

-- :Vdiff3 [-o output] [base] a b
--   files or directories, as kdiff3: with -o, merge into output.
vim.api.nvim_create_user_command("Vdiff3", function(a)
  require("vdiff3").command(a.fargs)
end, { nargs = "+", complete = "file", desc = "vdiff3: diff (or merge with -o) of files or directories" })

-- :Gitvdiff [git diff arguments]
--   tree of the changed files, as git difftool --dir-diff.
vim.api.nvim_create_user_command("Gitvdiff", function(a)
  require("vdiff3.git").difftool(a.fargs)
end, { nargs = "*", desc = "vdiff3: directory diff of git diff" })

-- :Gitvmerge
--   tree of the files of the merge in progress, with their status.
vim.api.nvim_create_user_command("Gitvmerge", function()
  require("vdiff3.git").mergetree()
end, { nargs = 0, desc = "vdiff3: merge of the files of the merge in progress" })
