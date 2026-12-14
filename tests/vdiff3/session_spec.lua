local ui = require("helpers.ui")
local v  = require("vdiff3")

local function open_merge(prefix, opts)
  local t = ui.triple(prefix)
  t.output = ui.tmp .. "/" .. prefix .. "/out"
  return v.merge(t, opts), t
end

describe("session layout", function()
  it("keeps the changed characters of conflict lines above the line highlights", function()
    ui.reset()
    ui.file("cl/base", { "x = 1" })
    ui.file("cl/local", { "x = 2" })
    ui.file("cl/remote", { "x = 3" })
    local s = v.diff({ base = ui.tmp .. "/cl/base", ["local"] = ui.tmp .. "/cl/local",
      remote = ui.tmp .. "/cl/remote" })
    ui.flush(50)
    local p = s.panes[3]
    local ns = vim.api.nvim_get_namespaces().vdiff3_pane
    local line, text
    for _, m in ipairs(vim.api.nvim_buf_get_extmarks(p.buf, ns, 0, -1, { details = true })) do
      local d = m[4]
      ok(d.line_hl_group == nil, "line_hl_group is drawn over the changed characters")
      if d.hl_group == "Vdiff3ConflictLine" then line = d end
      if d.hl_group == "Vdiff3TextC" then text = d end
    end
    ok(line and line.hl_eol and text and text.priority > line.priority, "conflict line below the changed parts")
    -- A CursorLine with a foreground is drawn over every highlight: the
    -- session windows use Vdiff3CursorLine, a background only.
    ok(vim.wo[p.win].winhighlight:find("CursorLine:Vdiff3CursorLine", 1, true), vim.wo[p.win].winhighlight)
    eq(vim.api.nvim_get_hl(0, { name = "Vdiff3CursorLine" }).fg, nil)
  end)

  it("opens a tab with the panes in the configured order", function()
    ui.reset()
    local s = open_merge("layout")
    eq(#vim.api.nvim_list_tabpages(), 2)
    eq(vim.api.nvim_get_current_tabpage(), s.tab)
    eq(#vim.api.nvim_tabpage_list_wins(s.tab), 4)
    local order = {}
    for _, p in ipairs(s.panes) do order[#order + 1] = p.letter .. p.role end
    eq(order, { "Abase", "Blocal", "Cremote" })
    -- Output below the panes.
    local orow = vim.api.nvim_win_get_position(s.output_win)[1]
    ok(orow > vim.api.nvim_win_get_position(s.panes[1].win)[1], "output below")
  end)

  it("accepts any combination of roles and letters", function()
    ui.reset()
    require("vdiff3.config").setup({ layout = {
      panes = {
        { role = "local", letter = "C" }, { role = "base", letter = "A" }, { role = "remote", letter = "B" },
      },
      output = "above",
    } })
    local s = open_merge("letters")
    local order = {}
    for _, p in ipairs(s.panes) do order[#order + 1] = p.letter .. p.role end
    eq(order, { "Clocal", "Abase", "Bremote" })
    eq(s.letters, { ["local"] = "C", base = "A", remote = "B" })
    local orow = vim.api.nvim_win_get_position(s.output_win)[1]
    ok(orow < vim.api.nvim_win_get_position(s.panes[1].win)[1], "output above")
    -- choose_c acts on the pane lettered C (local).
    s:jump(1, "unresolved")
    s:choose("C")
    eq(s.merge.state[s.current].choice, { "local" })
  end)

  it("rejects an invalid layout", function()
    ok(not pcall(require("vdiff3.config").setup, { layout = { panes = {
      { role = "local", letter = "A" }, { role = "remote", letter = "A" },
    } } }))
    ok(not pcall(require("vdiff3.config").setup, { layout = { panes2 = {
      { role = "local", letter = "D" }, { role = "remote", letter = "A" },
    } } }))
    require("vdiff3.config").setup({})
  end)

  it("aligns the panes with filler lines", function()
    ui.reset()
    local s = v.diff({
      ["local"] = ui.file("fill/l", { "a", "x", "y", "b" }),
      remote    = ui.file("fill/r", { "a", "b" }),
    })
    eq(ui.lines(s.panes[1].buf), { "a", "x", "y", "b" })
    eq(ui.lines(s.panes[2].buf), { "a", "", "", "b" })
    eq(s.panes[1].letter, "A")
    eq(vim.wo[s.panes[1].win].scrollbind, true)
    eq(vim.wo[s.panes[1].win].cursorbind, true)
    eq(vim.wo[s.panes[1].win].winfixbuf, true)
    eq(s.output, nil)
  end)

  it("scrolls the panes together", function()
    ui.reset()
    local a, b = {}, {}
    for i = 1, 300 do
      a[i] = "line " .. i
      b[i] = i % 50 == 0 and ("changed " .. i) or a[i]
    end
    local s = v.diff({ ["local"] = ui.file("scroll/l", a), remote = ui.file("scroll/r", b) })
    local w1, w2 = s.panes[1].win, s.panes[2].win
    local function top(w) return vim.fn.getwininfo(w)[1].topline end
    vim.api.nvim_set_current_win(w1)
    ui.keys("100<C-e>")
    eq(top(w2), top(w1), "second pane follows the first")
    vim.api.nvim_set_current_win(w2)
    ui.keys("30<C-y>")
    eq(top(w1), top(w2), "first pane follows the second")
  end)

  it("shows original line numbers in the status column", function()
    ui.reset()
    local s = v.diff({
      ["local"] = ui.file("stc/l", { "a", "x", "b" }),
      remote    = ui.file("stc/r", { "a", "b" }),
    })
    local render = require("vdiff3.render")
    local function plain(x) return (x:gsub("%%#[%w]+#", ""):gsub("%%%*", "")) end
    eq(plain(render.pane_lnum(s, s.panes[2], 3, 0)), "  2", "line 3 of the display is line 2")
    eq(plain(render.pane_lnum(s, s.panes[2], 2, 0)), "   ", "no number on a filler line")
  end)
end)

describe("session navigation", function()
  it("moves between differences and conflicts", function()
    ui.reset()
    local s = v.diff({
      base      = ui.file("nav/b", { "1", "2", "3", "4", "5", "6" }),
      ["local"] = ui.file("nav/l", { "1x", "2", "3a", "4", "5", "6" }),
      remote    = ui.file("nav/r", { "1", "2", "3b", "4", "5", "6y" }),
    })
    local kinds = {}
    for i, b in ipairs(s.model.blocks) do kinds[i] = b.kind end
    eq(kinds, { "local", "equal", "conflict", "equal", "remote" })
    eq(s.current, 1, "starts on the first difference")
    s:jump(1, "diff");     eq(s.current, 3)
    s:jump(1, "diff");     eq(s.current, 5)
    s:jump(-1, "conflict"); eq(s.current, 3)
    s:goto_edge(false);    eq(s.current, 1)
    s:goto_edge(true);     eq(s.current, 5)
    eq(vim.api.nvim_win_get_cursor(s.panes[1].win)[1], s.model.blocks[5].first)
  end)

  it("follows the cursor of a pane and of the output", function()
    ui.reset()
    local s = open_merge("follow")
    vim.api.nvim_set_current_win(s.panes[2].win)
    vim.api.nvim_win_set_cursor(s.panes[2].win, { 4, 0 })
    s:on_cursor(s.panes[2].win)
    eq(s.current, 3)
    vim.api.nvim_set_current_win(s.output_win)
    vim.api.nvim_win_set_cursor(s.output_win, { 1, 0 })
    s:on_cursor(s.output_win)
    eq(s.current, 1)
    eq(vim.api.nvim_win_get_cursor(s.panes[1].win)[1], 1)
  end)

  it("binds the keys in every session buffer", function()
    ui.reset()
    local s = open_merge("keys")
    for _, buf in ipairs({ s.panes[1].buf, s.output.buf }) do
      local found = false
      for _, m in ipairs(vim.api.nvim_buf_get_keymap(buf, "n")) do
        if m.desc == "vdiff3: next_conflict" then found = true end
      end
      ok(found, "next_conflict mapped in buffer " .. buf)
    end
    vim.api.nvim_set_current_win(s.output_win)
    s.current = 1
    ui.keys("<C-j>")
    eq(s.current, 3)
  end)
end)

describe("session merge", function()
  it("starts with the automatic resolution and the conflicts unresolved", function()
    ui.reset()
    local s = open_merge("auto")
    eq(ui.lines(s.output.buf), { "A", "b", "c", "", "e" })
    eq(ui.state(s), "local/1 local/2 ?/0 local/1")
  end)

  it("chooses sources with the choice keys, in order", function()
    ui.reset()
    local s = open_merge("choose")
    vim.api.nvim_set_current_win(s.panes[1].win)
    s:jump(1, "unresolved")
    ui.keys("<M-c>")
    ui.keys("<M-b>")
    eq(ui.lines(s.output.buf), { "A", "b", "c", "D2", "D1", "e" })
    eq(s.output.origins[3], { "remote", "local" })
    ui.keys("<M-c>")
    eq(ui.lines(s.output.buf), { "A", "b", "c", "D1", "e" })
  end)

  it("chooses a source everywhere through the popup", function()
    ui.reset()
    local s = open_merge("everywhere")
    vim.api.nvim_set_current_win(s.output_win)
    s:choose_everywhere("C")
    ui.flush()
    eq(vim.bo[vim.api.nvim_get_current_buf()].buftype, "nofile", "popup open")
    ui.keys("u")
    eq(ui.state(s), "local/1 local/2 remote/1 local/1", "only the unresolved conflict")
    s:choose_everywhere("C")
    ui.flush()
    ui.keys("a")
    eq(ui.state(s), "remote/1 local/2 remote/1 local/1", "every difference (equal blocks unchanged)")
    eq(ui.lines(s.output.buf), { "a", "b", "c", "D2", "e" })
  end)

  it("restores the automatic choices", function()
    ui.reset()
    local s = open_merge("autoresolve")
    s:choose_scope("C", "all")
    s:auto_resolve()
    eq(ui.state(s), "local/1 local/2 remote/1 local/1")
  end)

  it("refuses to write with unresolved conflicts", function()
    ui.reset()
    local s, t = open_merge("refuse")
    vim.api.nvim_set_current_win(s.output_win)
    pcall(vim.cmd, "write")
    eq(vim.fn.filereadable(t.output), 0)
    s:jump(1, "unresolved")
    s:choose("B")
    vim.cmd("write")
    eq(vim.fn.readfile(t.output), { "A", "b", "c", "D1", "e" })
    eq(vim.bo[s.output.buf].modified, false)
  end)

  it("keeps the final newline state of the target", function()
    ui.reset()
    local t = ui.triple("eol")
    t.output = ui.tmp .. "/eol/out"
    local f = io.open(t.output, "wb"); f:write("x"); f:close()
    local s = v.merge(t)
    s:choose_scope("B", "unresolved")
    vim.api.nvim_set_current_win(s.output_win)
    vim.cmd("write")
    local g = io.open(t.output, "rb"); local text = g:read("*a"); g:close()
    eq(text, "A\nb\nc\nD1\ne")
  end)
end)

describe("output edits", function()
  it("marks edited blocks and restores choices on undo / redo", function()
    ui.reset()
    local s = open_merge("undo")
    vim.api.nvim_set_current_win(s.output_win)
    s:jump(1, "unresolved")
    s:choose("C")
    eq(ui.state(s), "local/1 local/2 remote/1 local/1")
    vim.api.nvim_win_set_cursor(s.output_win, { 4, 0 })
    ui.keys("AX<Esc>")
    eq(ui.state(s), "local/1 local/2 m/1 local/1")
    ui.keys("u")
    eq(ui.state(s), "local/1 local/2 remote/1 local/1")
    ui.keys("u")
    eq(ui.state(s), "local/1 local/2 ?/0 local/1")
    ui.keys("<C-r>")
    eq(ui.state(s), "local/1 local/2 remote/1 local/1")
  end)

  it("resolves an unresolved conflict by typing in it", function()
    ui.reset()
    local s = open_merge("type")
    vim.api.nvim_set_current_win(s.output_win)
    s:jump(1, "unresolved")
    vim.api.nvim_win_set_cursor(s.output_win, { 4, 0 })
    ui.keys("inew<Esc>")
    eq(ui.lines(s.output.buf), { "A", "b", "c", "new", "e" })
    eq(ui.state(s), "local/1 local/2 m/1 local/1")
    eq(s.merge:unresolved_count(), 0)
    ui.keys("dd")
    eq(ui.state(s), "local/1 local/2 ?/0 local/1", "back to the conflict without its text")
  end)

  it("gives a line opened after a block to the current block", function()
    ui.reset()
    local s = open_merge("open")
    vim.api.nvim_set_current_win(s.output_win)
    vim.api.nvim_win_set_cursor(s.output_win, { 1, 0 })
    s:on_cursor(s.output_win)
    ui.keys("oafter<Esc>")
    eq(ui.state(s), "m/2 local/2 ?/0 local/1")
  end)

  it("keeps the blocks consistent when the whole buffer is deleted and restored", function()
    ui.reset()
    local s = open_merge("all")
    vim.api.nvim_set_current_win(s.output_win)
    ui.keys("ggdG")
    eq(s.output:total(), 0)
    eq(ui.lines(s.output.buf), { "", "", "", "" }, "one placeholder per block")
    eq(s.output:lines(), {})
    ui.keys("u")
    eq(ui.state(s), "local/1 local/2 ?/0 local/1")
    eq(ui.lines(s.output.buf), { "A", "b", "c", "", "e" })
  end)

  it("shows a block without line as a placeholder line with a sign", function()
    ui.reset()
    local s = open_merge("holder")
    eq(ui.lines(s.output.buf), { "A", "b", "c", "", "e" })
    eq(s.output.holder[3], true)
    eq(s.output:lines(), { "A", "b", "c", "e" })
    local marks = vim.api.nvim_buf_get_extmarks(s.output.buf, -1, { 3, 0 }, { 3, -1 }, { details = true })
    local found
    for _, m in ipairs(marks) do
      if m[4].sign_text then found = m[4] end
    end
    ok(found and vim.trim(found.sign_text):sub(1, 1) == "?", "? sign")
    eq(found.virt_text[1][1], "<unresolved conflict>")
  end)

  it("puts the placeholder back when it is deleted", function()
    ui.reset()
    local s = open_merge("holderdel")
    vim.api.nvim_set_current_win(s.output_win)
    vim.api.nvim_win_set_cursor(s.output_win, { 4, 0 })
    s:on_cursor(s.output_win)
    ui.keys("dd")
    eq(ui.lines(s.output.buf), { "A", "b", "c", "", "e" })
    eq(ui.state(s), "local/1 local/2 ?/0 local/1")
    ui.keys("u")
    eq(ui.lines(s.output.buf), { "A", "b", "c", "", "e" })
    eq(ui.state(s), "local/1 local/2 ?/0 local/1")
  end)

  it("does not write placeholder lines", function()
    ui.reset()
    local t = {
      base      = ui.file("holderw/base", { "a", "x", "b" }),
      ["local"] = ui.file("holderw/local", { "a", "b" }),
      remote    = ui.file("holderw/remote", { "a", "y", "b" }),
      output    = ui.tmp .. "/holderw/out",
    }
    local s = v.merge(t)
    s:jump(1, "unresolved")
    s:choose("B")
    eq(ui.lines(s.output.buf), { "a", "", "b" })
    eq(s.output.holder[s.current], true)
    vim.api.nvim_set_current_win(s.output_win)
    vim.cmd("write")
    eq(vim.fn.readfile(t.output), { "a", "b" })
  end)

  it("asks before replacing an edited block", function()
    ui.reset()
    local s = open_merge("confirm")
    vim.api.nvim_set_current_win(s.output_win)
    vim.api.nvim_win_set_cursor(s.output_win, { 1, 0 })
    s:on_cursor(s.output_win)
    ui.keys("AX<Esc>")
    s:choose("C")
    ui.flush()
    ui.keys("n")
    eq(ui.lines(s.output.buf)[1], "AX", "edit kept")
    s:choose("C")
    ui.flush()
    ui.keys("y")
    eq(ui.lines(s.output.buf)[1], "a", "edit replaced")
  end)

  it("keeps sizes consistent on random edits", function()
    ui.reset()
    local s = open_merge("random")
    vim.api.nvim_set_current_win(s.output_win)
    local r = require("helpers.t").rng(42)
    local cmds = { "dd", "yyp", "x", "Oline<Esc>", "ix<Esc>", "u", "u", "<C-r>", "J" }
    for _ = 1, 60 do
      local n = vim.api.nvim_buf_line_count(s.output.buf)
      vim.api.nvim_win_set_cursor(s.output_win, { r.int(1, n), 0 })
      s:on_cursor(s.output_win)
      ui.keys(r.pick(cmds))
      local rows = 0
      for _, n in ipairs(s.output.rows) do rows = rows + n end
      eq(rows, vim.api.nvim_buf_line_count(s.output.buf), "rows cover the buffer")
      eq(s.output:total(), #s.output:lines(), "sizes count the real lines")
      for i, n in ipairs(s.output.rows) do
        ok(n >= 1, "block " .. i .. " has a line")
        if s.output.holder[i] then eq(n, 1, "placeholder of block " .. i) end
      end
    end
  end)
end)

describe("session lifecycle", function()
  it("switches to the open session of the same parameters", function()
    ui.reset()
    local t = ui.triple("reentry")
    t.output = ui.tmp .. "/reentry/out"
    local s = v.merge(t)
    vim.cmd("tabprevious")
    local again = v.merge(vim.deepcopy(t))
    ok(again == s, "same session")
    eq(vim.api.nvim_get_current_tabpage(), s.tab)
    eq(#vim.api.nvim_list_tabpages(), 2)
    local other = v.diff({ base = t.base, ["local"] = t["local"], remote = t.remote })
    ok(other ~= s, "diff of the same files is another session")
    eq(#vim.api.nvim_list_tabpages(), 3)
  end)

  it("closes the whole tab on :q without saving", function()
    ui.reset()
    local s, t = open_merge("quit")
    vim.api.nvim_set_current_win(s.output_win)
    s:choose_scope("B", "unresolved")
    ok(vim.bo[s.output.buf].modified, "output modified")
    vim.cmd("quit")
    ui.flush()
    eq(#vim.api.nvim_list_tabpages(), 1)
    eq(s.closed, true)
    eq(vim.fn.filereadable(t.output), 0)
    ok(not vim.api.nvim_buf_is_valid(s.output.buf), "buffers wiped")
  end)

  it("closes the session when a window is closed", function()
    ui.reset()
    local s = open_merge("close")
    vim.api.nvim_set_current_win(s.panes[2].win)
    vim.cmd("close")
    ui.flush()
    eq(s.closed, true)
    eq(#vim.api.nvim_list_tabpages(), 1)
  end)
end)

describe("tab guard", function()
  it("moves new windows to the last tab without session", function()
    ui.reset()
    local first = vim.api.nvim_get_current_tabpage()
    local s = open_merge("guard")
    vim.api.nvim_set_current_win(s.output_win)
    vim.cmd("vsplit " .. ui.file("guard/other", { "x" }))
    ui.flush()
    eq(#vim.api.nvim_tabpage_list_wins(s.tab), 4, "session windows only")
    eq(vim.api.nvim_get_current_tabpage(), first)
    eq(vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ":t"), "other")
    eq(#vim.api.nvim_tabpage_list_wins(first), 2)
  end)

  it("closes a new window showing a session buffer", function()
    ui.reset()
    local s = open_merge("guard2")
    vim.api.nvim_set_current_win(s.panes[1].win)
    vim.cmd("split")
    ui.flush()
    eq(#vim.api.nvim_tabpage_list_wins(s.tab), 4)
    eq(vim.api.nvim_get_current_tabpage(), s.tab)
  end)

  it("creates a tab when there is no other tab", function()
    ui.reset()
    local s = open_merge("guard3")
    vim.cmd("tabonly")
    ui.flush()
    vim.api.nvim_set_current_win(s.output_win)
    vim.cmd("split " .. ui.file("guard3/other", { "x" }))
    ui.flush()
    eq(#vim.api.nvim_list_tabpages(), 2)
    neq(vim.api.nvim_get_current_tabpage(), s.tab)
  end)

  it("refuses to switch the buffer of a session window", function()
    ui.reset()
    local s = open_merge("guard4")
    vim.api.nvim_set_current_win(s.panes[1].win)
    ok(not pcall(vim.cmd, "edit " .. ui.file("guard4/other", { "x" })))
  end)

  it("leaves floating windows alone", function()
    ui.reset()
    local s = open_merge("guard5")
    local buf = vim.api.nvim_create_buf(false, true)
    local win = vim.api.nvim_open_win(buf, false, { relative = "editor", row = 1, col = 1, width = 5, height = 1 })
    ui.flush()
    ok(vim.api.nvim_win_is_valid(win))
    vim.api.nvim_win_close(win, true)
    eq(#vim.api.nvim_tabpage_list_wins(s.tab), 4)
  end)
end)
