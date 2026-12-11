-- Line inputs and line diff (xdiff through vim.text.diff()).
--
-- A hunk is { a_start, a_count, b_start, b_count } with 1-based line
-- numbers. An empty range starts at the line that follows it (#lines + 1 at
-- the end of the input).

local M = {}

M.defaults = {
  algorithm                       = "histogram", -- myers, minimal, patience, histogram
  indent_heuristic                = true,
  ignore_whitespace               = false,
  ignore_whitespace_change        = false,
  ignore_whitespace_change_at_eol = false,
  ignore_blank_lines              = false,
  linematch                       = 60, -- max hunk size (lines) paired by linematch in the alignment
}

local XDIFF_KEYS = {
  "algorithm", "indent_heuristic", "ignore_whitespace", "ignore_whitespace_change",
  "ignore_whitespace_change_at_eol", "ignore_blank_lines",
}

-- Input from a text: { lines, eol, crlf, binary }.
--   eol    the text ends with a newline
--   crlf   most lines ended with "\r\n" ("\r" removed from every line)
--   binary the text contains a NUL byte
function M.from_text(text)
  local lines = {}
  local eol = text:sub(-1) == "\n"
  local pos = 1
  local n = #text
  while pos <= n do
    local nl = text:find("\n", pos, true)
    if not nl then
      lines[#lines + 1] = text:sub(pos)
      break
    end
    lines[#lines + 1] = text:sub(pos, nl - 1)
    pos = nl + 1
  end
  local cr = 0
  for i, l in ipairs(lines) do
    if l:sub(-1) == "\r" then
      lines[i] = l:sub(1, -2)
      cr = cr + 1
    end
  end
  return {
    lines  = lines,
    eol    = eol,
    crlf   = cr > 0 and cr * 2 >= #lines,
    binary = text:find("\0", 1, true) ~= nil,
  }
end

-- Input from lines without newline (a buffer: NUL bytes appear as "\n").
function M.from_lines(lines, eol)
  local binary = false
  for _, l in ipairs(lines) do
    if l:find("[\n%z]") then binary = true; break end
  end
  return { lines = lines, eol = eol ~= false, crlf = false, binary = binary }
end

-- Text of input in: lines joined with "\n" (or "\r\n" when in.crlf), with a
-- final newline when in.eol.
function M.to_text(input)
  local sep = input.crlf and "\r\n" or "\n"
  local text = table.concat(input.lines, sep)
  if input.eol and #input.lines > 0 then text = text .. sep end
  return text
end

local function joined(lines)
  if #lines == 0 then return "" end
  local parts = {}
  for i, l in ipairs(lines) do
    parts[i] = l:find("\n", 1, true) and l:gsub("\n", "\0") or l
  end
  return table.concat(parts, "\n") .. "\n"
end

local function xdiff_opts(opts, extra)
  local o = { result_type = "indices" }
  for _, k in ipairs(XDIFF_KEYS) do
    if opts[k] ~= nil then o[k] = opts[k] end
  end
  for k, v in pairs(extra or {}) do o[k] = v end
  return o
end

-- Hunks of the line arrays a and b. opts: see M.defaults; opts.linematch is
-- applied when opts.use_linematch is true.
function M.diff(a, b, opts)
  opts = vim.tbl_extend("force", M.defaults, opts or {})
  local extra = {}
  if opts.use_linematch and opts.linematch and opts.linematch ~= 0 then
    extra.linematch = opts.linematch
  end
  local raw = vim.text.diff(joined(a), joined(b), xdiff_opts(opts, extra))
  local hunks = {}
  for i, h in ipairs(raw) do
    local as, ac, bs, bc = h[1], h[2], h[3], h[4]
    if ac == 0 then as = as + 1 end
    if bc == 0 then bs = bs + 1 end
    hunks[i] = { as, ac, bs, bc }
  end
  return hunks
end

-- Key of a line for the comparisons made under the whitespace options.
function M.line_key(line, opts)
  if opts.ignore_whitespace then return (line:gsub("%s+", "")) end
  if opts.ignore_whitespace_change then
    return (line:gsub("%s+", " "):gsub(" $", ""))
  end
  if opts.ignore_whitespace_change_at_eol then return (line:gsub("%s+$", "")) end
  return line
end

-- True when the lines a[as .. as+ac-1] and b[bs .. bs+bc-1] are the same
-- under the whitespace options of opts.
function M.same(a, as, ac, b, bs, bc, opts)
  if opts and opts.ignore_blank_lines then
    local function nonblank(t, s, c)
      local out = {}
      for i = s, s + c - 1 do
        if t[i]:find("%S") then out[#out + 1] = M.line_key(t[i], opts) end
      end
      return out
    end
    local x, y = nonblank(a, as, ac), nonblank(b, bs, bc)
    if #x ~= #y then return false end
    for i = 1, #x do
      if x[i] ~= y[i] then return false end
    end
    return true
  end
  if ac ~= bc then return false end
  for i = 0, ac - 1 do
    local x, y = a[as + i], b[bs + i]
    if x ~= y and (not opts or M.line_key(x, opts) ~= M.line_key(y, opts)) then
      return false
    end
  end
  return true
end

-- True when the two line ranges differ only by whitespace.
function M.ws_only(a, as, ac, b, bs, bc)
  return M.same(a, as, ac, b, bs, bc, { ignore_whitespace = true, ignore_blank_lines = true })
end

return M
